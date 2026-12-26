import Foundation

/// 媒体服务器设置保留原始行和未知扩展，只改写本次编辑的实例。
public struct NativeMediaServerConf: Codable, Sendable, Equatable {
  /// 解析失败、编辑校验和并发冲突均不能回写整表。
  public enum Failure: Error { case invalid, conflict }
  private var raw: [String: JSONValue]
  public let name: String
  public let type: String
  public let enabled: Bool
  public let config: [String: JSONValue]
  public let libraries: [String]
  public let interval: String
  public var hostSummary: String { configString("host").isEmpty ? "未配置地址" : configString("host") }
  public static let accounts = ["trimemedia", "ugreen", "navidrome", "zspace"]
  public static let keys = ["emby", "jellyfin", "mediavault"]
  private static let fields = [
    "host", "play_host", "username", "password", "apikey", "token", "access_code",
  ]

  /// 解析绿联旧数字覆盖和扫描别名，未更改时保留原始值。
  public var scanMode: String {
    let priority = (try? Self.numericText(config["scan_type"], fallback: "")) ?? ""
    let mode = (try? Self.numericText(config["scan_mode"], fallback: "")) ?? ""
    switch ["1", "2", "3"].contains(priority) ? priority : mode.lowercased() {
    case "1", "new_and_modified", "new_modified", "add", "added", "new", "scan_new_modified":
      return "new_and_modified"
    case "3", "full_override", "override", "cover", "replace", "scan_override":
      return "full_override"
    default: return "supplement_missing"
    }
  }

  /// 数字输入只接受整数或可更正的历史文本，留空保留继承语义。
  public static func numericText(_ value: JSONValue?, fallback: String) throws -> String {
    switch value {
    case .none, .null: return fallback
    case .number(let n):
      guard let number = Int(exactly: n) else { throw Failure.invalid }
      return String(number)
    case .string(let text):
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? fallback : trimmed
    default: throw Failure.invalid
    }
  }

  /// 读取时区分服务器身份缺失和未配置的可选项。
  public init(from decoder: Decoder) throws {
    let row = try [String: JSONValue](from: decoder)
    guard case .string(let name) = row["name"],
      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      case .string(let type) = row["type"], !type.isEmpty,
      case .bool(let enabled) = row["enabled"] ?? .bool(false),
      case .object(let config) = row["config"] ?? .object([:])
    else { throw Failure.invalid }
    for key in Self.fields where config[key] != .null {
      guard case .string = config[key] ?? .string("") else { throw Failure.invalid }
    }
    if type == "ugreen" {
      guard case .bool = config["verify_ssl"] ?? .bool(true),
        case .string = config["mode"] ?? .string("")
      else { throw Failure.invalid }
    }
    if type == "ugreen" { _ = try Self.numericText(config["scan_mode"], fallback: "") }
    if type == "plex" { _ = try Self.numericText(config["timeout"], fallback: "30") }
    var ids: [String] = []
    if let value = row["sync_libraries"], value != .null {
      guard case .array(let items) = value else { throw Failure.invalid }
      for item in items {
        guard case .string(let id) = item, !id.isEmpty else { throw Failure.invalid }
        if !ids.contains(id) { ids.append(id) }
      }
    }
    libraries = ids.isEmpty || ids.contains("all") ? ["all"] : ids
    interval = try Self.numericText(row["sync_interval"], fallback: "")
    self.raw = row
    self.name = name
    self.type = type.lowercased()
    self.enabled = enabled
    self.config = config
  }

  /// 只传输后端配置，不发送界面辅助属性。
  public func encode(to encoder: Encoder) throws { try raw.encode(to: encoder) }

  /// 由配置初始化指定字段，未配置显示空串。
  public func configString(_ key: String) -> String {
    if case .string(let value) = config[key] { return value }
    return ""
  }

  /// 类型变化移除旧类型字段，并允许用户清空播放地址和同步周期。
  public init(
    original: Self?, name: String, type: String, enabled: Bool, interval: String,
    libraries: [String], fields: [String: JSONValue]
  ) throws {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let interval = interval.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, case .string(let host) = fields["host"], !host.isEmpty,
      Self.keys.contains(type) || Self.accounts.contains(type) || type == "plex",
      interval.isEmpty || (Int32(interval) ?? -1) >= 0, !libraries.isEmpty,
      !libraries.contains("") && (!libraries.contains("all") || libraries.count == 1)
    else { throw Failure.invalid }
    var raw = original?.raw ?? [:]
    var config = original?.config ?? [:]
    if original?.type != type {
      for key in Self.fields + ["timeout", "verify_ssl", "mode", "scan_mode", "scan_type"] {
        config[key] = nil
      }
    }
    var keys = ["host", "play_host"]
    if Self.keys.contains(type) { keys.append("apikey") }
    if type == "emby" || Self.accounts.contains(type) { keys.append("username") }
    if Self.accounts.contains(type) { keys.append("password") }
    if type == "trimemedia" { keys.append("access_code") }
    if type == "plex" {
      guard case .number(let timeout) = fields["timeout"], let seconds = Int32(exactly: timeout),
        seconds > 0
      else { throw Failure.invalid }
      keys += ["timeout", "token"]
    }
    if type == "ugreen" {
      keys += ["verify_ssl", "mode"]
      if fields["mode"] != .string("media_service"), case .string(let next) = fields["scan_mode"],
        original?.type != type || original?.scanMode != next || config["scan_mode"] == nil
      {
        if original?.scanMode != next { config["scan_type"] = nil }
        keys.append("scan_mode")
      }
    }
    for key in keys where fields[key] != nil { config[key] = fields[key] }
    raw["name"] = .string(name)
    raw["type"] = .string(type)
    raw["enabled"] = .bool(enabled)
    raw["config"] = .object(config)
    raw["sync_interval"] = Int(interval).map { .number(Double($0)) }
    if original?.type != type || original?.libraries != libraries {
      raw["sync_libraries"] = .array(libraries.map(JSONValue.string))
    }
    self.raw = raw
    self.name = name
    self.type = type
    self.enabled = enabled
    self.config = config
    self.libraries = libraries
    self.interval = interval
  }

  /// 全部与具体库互斥，取消最后一项时明确显示全部。
  public static func toggled(_ ids: [String], id: String) -> [String] {
    if id == "all" { return ["all"] }
    if ids.contains(id) { return ids.count == 1 ? ["all"] : ids.filter { $0 != id } }
    return ids.filter { $0 != "all" } + [id]
  }

  /// 比较完整原始行，保留其他服务的并发修改，拒绝重名和过期删除。
  public static func updating(_ rows: [Self], original: Self?, draft: Self?) throws -> [Self] {
    var next = rows
    if let original {
      guard let idx = rows.firstIndex(of: original) else { throw Failure.conflict }
      if let draft { next[idx] = draft } else { next.remove(at: idx) }
    } else if let draft {
      next.append(draft)
    }
    for values in [rows, next] {
      guard
        Set(values.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }).count
          == values.count
      else { throw Failure.conflict }
    }
    return next
  }
}
