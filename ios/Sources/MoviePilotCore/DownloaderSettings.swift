import Foundation

/// 分离存储实例和路径，保留 Windows 盘符、未知实例以及路径内的冒号。
public struct DownloaderMapping: Equatable, Sendable {
  public var prefix: String
  public var path: String
  public var destination: String
  public var reference: String { prefix.isEmpty ? "local" : String(prefix.dropLast()) }
  public var source: String { prefix + path }
  public var valid: Bool {
    (path.hasPrefix("/") || (reference == "local" && Self.drive(path)))
      && (destination.hasPrefix("/") || Self.drive(destination))
  }

  /// 初始化新映射或解析原有的存储 URI。
  public init(_ source: String = "", _ destination: String = "") {
    var prefix = ""
    if let match = source.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9_.-]*:"#, options: .regularExpression),
      source.range(of: #"^[a-zA-Z]:"#, options: .regularExpression) == nil
    {
      prefix = String(source[match])
    }
    self.prefix = prefix
    path = String(source.dropFirst(prefix.count))
    self.destination = destination
  }

  /// 盘符后必须存在目录分隔符。
  private static func drive(_ value: String) -> Bool {
    value.range(of: #"^[A-Za-z]:[/\\]"#, options: .regularExpression) != nil
  }
}

/// 一份下载器的原始记录，只在编辑当前实例时覆盖可写字段。
public struct NativeDownloaderConf: Codable, Sendable, Equatable {
  private var raw: [String: JSONValue]
  public let name: String
  public let type: String
  public let enabled: Bool
  public let config: [String: JSONValue]
  public let mappings: [DownloaderMapping]
  public var isDefault: Bool { raw["default"] == .bool(true) }
  public var hostSummary: String { configString("host").isEmpty ? "未配置地址" : configString("host") }
  private static let qbKeys = [
    "category", "sequentail", "force_resume", "first_last_piece", "incomplete_files_ext",
  ]

  /// 非法快照不能作为可保存的空草稿。
  public enum Failure: Error { case invalid, conflict }

  /// 初始化时拒绝不完整身份、类型错误及损坏的映射行。
  public init(from decoder: Decoder) throws {
    let row = try [String: JSONValue](from: decoder)
    guard case .string(let name) = row["name"],
      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      case .string(let type) = row["type"], !type.isEmpty,
      case .object(let config) = row["config"] ?? .object([:]),
      case .bool(let enabled) = row["enabled"] ?? .bool(false),
      case .bool = row["default"] ?? .bool(false)
    else { throw Failure.invalid }
    for key in ["host", "username", "password", "apikey"] {
      guard case .string = config[key] ?? .string("") else { throw Failure.invalid }
    }
    for key in Self.qbKeys + ["rename_partial_files"] {
      guard case .bool = config[key] ?? .bool(false) else { throw Failure.invalid }
    }
    var mappings: [DownloaderMapping] = []
    if let paths = row["path_mapping"], paths != .null {
      guard case .array(let rows) = paths else { throw Failure.invalid }
      for item in rows {
        guard case .array(let pair) = item, pair.count == 2, case .string(let source) = pair[0],
          case .string(let target) = pair[1]
        else { throw Failure.invalid }
        mappings.append(DownloaderMapping(source, target))
      }
    }
    raw = row
    self.name = name
    self.type = type
    self.enabled = enabled
    self.config = config
    self.mappings = mappings
  }

  /// 仅序列化原始合同，不向后端发送视图属性。
  public func encode(to encoder: Encoder) throws { try raw.encode(to: encoder) }

  /// 缺省连接信息按空串显示。
  public func configString(_ key: String) -> String {
    if case .string(let value) = config[key] { return value }
    return ""
  }

  /// 后缀同步缺省启用，其他下载选项缺省关闭。
  public func configBool(_ key: String) -> Bool {
    if case .bool(let value) = config[key] { return value }
    return key == "incomplete_files_ext" || key == "rename_partial_files"
  }

  /// 从原记录生成草稿，切换类型只移除原类型专用字段。
  public init(
    original: Self?, name: String, type: String, enabled: Bool, isDefault: Bool,
    fields: [String: JSONValue], mappings: [DownloaderMapping]
  ) throws {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, mappings.allSatisfy(\.valid), case .string(let host) = fields["host"],
      !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw Failure.invalid }
    var raw = original?.raw ?? [:]
    var config = original?.config ?? [:]
    if original?.type == "qbittorrent", type != "qbittorrent" {
      for key in Self.qbKeys + ["apikey"] { config[key] = nil }
    }
    if original?.type == "transmission", type != "transmission" {
      config["rename_partial_files"] = nil
    }
    let options =
      type == "qbittorrent"
      ? Self.qbKeys + ["apikey"] : type == "transmission" ? ["rename_partial_files"] : []
    for key in options + ["host", "username", "password"] where fields[key] != nil {
      config[key] = fields[key]
    }
    raw["name"] = .string(trimmed)
    raw["type"] = .string(type)
    raw["enabled"] = .bool(enabled)
    raw["default"] = .bool(enabled && isDefault)
    raw["config"] = .object(config)
    raw["path_mapping"] = .array(
      mappings.map { .array([.string($0.source), .string($0.destination)]) })
    self.raw = raw
    self.name = trimmed
    self.type = type
    self.enabled = enabled
    self.config = config
    self.mappings = mappings
  }

  /// 只处理同一条未变化的快照，禁止重名和误新增，并为启用项选出唯一默认值。
  public static func updating(_ rows: [Self], original: Self?, draft: Self?) throws -> [Self] {
    var next = rows
    if let original {
      guard let index = rows.firstIndex(of: original) else { throw Failure.conflict }
      if let draft { next[index] = draft } else { next.remove(at: index) }
    } else if let draft {
      next.append(draft)
    } else {
      throw Failure.invalid
    }
    guard unique(rows), unique(next) else { throw Failure.conflict }
    let selected =
      draft?.isDefault == true
      ? draft?.name
      : next.first { $0.enabled && $0.isDefault }?.name ?? next.first(where: \.enabled)?.name
    for i in next.indices where next[i].isDefault != (next[i].name == selected) {
      next[i].raw["default"] = .bool(next[i].name == selected)
    }
    return next
  }

  /// 服务名称为后端引用标识，空白差异不允许产生歧义。
  public static func unique(_ rows: [Self]) -> Bool {
    Set(rows.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }).count == rows.count
  }
}
