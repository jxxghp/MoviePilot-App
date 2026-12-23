import Foundation

/// 站点表单保留空数字与零的区别，认证内容只随当前编辑器存活。
public struct SiteDraft: Sendable, Equatable {
  public var name = ""
  public var url = ""
  public var priority = "0"
  public var timeout = "15"
  public var rss = ""
  public var cookie = ""
  public var ua = ""
  public var apiKey = ""
  public var token = ""
  public var downloader = ""
  public var filter = ""
  public var proxy = false
  public var render = false
  public var active = true
  public var limited = false
  public var interval = ""
  public var count = ""
  public var seconds = ""

  /// 新增站点根据地址识别名称和域名。
  public init() {}

  /// 每个数字字段接受非负整数，不把非法输入静默改为零。
  public func validationError(creating: Bool) -> String? {
    if url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请填写站点地址" }
    if !creating && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return "请填写站点名称"
    }
    for (label, value) in [("优先级", priority), ("超时时间", timeout)]
      + (limited ? [("单位周期", interval), ("周期内访问次数", count), ("访问间隔", seconds)] : [])
    {
      let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
      if text.isEmpty && label != "优先级" { continue }
      if Int32(text) == nil || !text.utf8.allSatisfy({ (48...57).contains($0) }) {
        return label + "应为非负整数"
      }
    }
    return nil
  }
}

/// 快照保留原始 JSON 的整数，整行更新时只覆盖表单中确实改动的属性。
public struct SiteEditor: Sendable {
  /// 详情不完整或编辑期间已经变化时阻止整行写入。
  public enum Failure: Error { case invalid, conflict }
  public let initial: SiteDraft
  public let id: Int?
  private let source: Data?

  /// 新建不依赖已有站点或下载器的设置。
  public init() {
    id = nil
    source = nil
    initial = SiteDraft()
  }

  /// 校验后端包装与站点身份。缺少详情字段时不允许以空值覆盖。
  public init(response: Data, expectedID: Int) throws {
    guard expectedID > 0,
      let root = try JSONSerialization.jsonObject(with: response) as? [String: Any]
    else { throw Failure.invalid }
    let row: [String: Any]
    if root["success"] != nil {
      guard let success = root["success"] as? NSNumber,
        CFGetTypeID(success) == CFBooleanGetTypeID(), success.boolValue,
        let payload = root["data"] as? [String: Any]
      else { throw Failure.invalid }
      row = payload
    } else {
      row = root
    }
    let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
    let fields = try JSONDecoder().decode([String: JSONValue].self, from: data)
    guard fields["id"] == .number(Double(expectedID)), fields["domain"] != nil,
      fields["note"] != nil, fields["public"] != nil
    else { throw Failure.invalid }
    /// 文本字段只有显式 null 才能展示为空。
    func text(_ key: String) throws -> String {
      switch fields[key] {
      case .string(let value): return value
      case .null: return ""
      default: throw Failure.invalid
      }
    }
    /// 旧站点的空优先级显示为零，未编辑时仍保留原值。
    func number(_ key: String, fallback: String = "") throws -> String {
      if fields[key] == .null { return fallback }
      guard case .number(let value) = fields[key], let integer = Int32(exactly: value), integer >= 0
      else { throw Failure.invalid }
      return String(integer)
    }
    /// 兼容站点模型的整数开关和旧版布尔值。
    func flag(_ key: String, fallback: Bool = false) throws -> Bool {
      switch fields[key] {
      case .bool(true), .number(1): return true
      case .bool(false), .number(0): return false
      case .null: return fallback
      default: throw Failure.invalid
      }
    }
    var form = SiteDraft()
    form.name = try text("name")
    form.url = try text("url")
    form.priority = try number("pri", fallback: "0")
    form.timeout = try number("timeout")
    form.rss = try text("rss")
    form.cookie = try text("cookie")
    form.ua = try text("ua")
    form.apiKey = try text("apikey")
    form.token = try text("token")
    form.downloader = try text("downloader")
    form.filter = try text("filter")
    form.proxy = try flag("proxy")
    form.render = try flag("render")
    form.active = try flag("is_active", fallback: true)
    form.interval = try number("limit_interval")
    form.count = try number("limit_count")
    form.seconds = try number("limit_seconds")
    form.limited = [form.interval, form.count, form.seconds].contains { (Int($0) ?? 0) > 0 }
    guard form.validationError(creating: false) == nil else { throw Failure.invalid }
    id = expectedID
    source = data
    initial = form
  }

  /// 须先读取同一站点确认未发生变化。切换限流开关时三个字段同时生效。
  public func payload(_ draft: SiteDraft, latest: SiteEditor?, isLite: Bool = false) throws -> Data {
    guard draft.validationError(creating: id == nil) == nil else { throw Failure.invalid }
    guard source == latest?.source, id == latest?.id else { throw Failure.conflict }
    var row: [String: Any] = [:]
    if let source {
      guard let original = try JSONSerialization.jsonObject(with: source) as? [String: Any] else {
        throw Failure.invalid
      }
      row = original
    }
    let textFields: [String: KeyPath<SiteDraft, String>] = [
      "name": \.name, "url": \.url, "rss": \.rss, "cookie": \.cookie, "ua": \.ua,
      "apikey": \.apiKey,
      "token": \.token, "downloader": \.downloader, "filter": \.filter,
    ]
    for (key, path) in textFields
    where source == nil || draft[keyPath: path] != initial[keyPath: path] {
      if key == "name" && id == nil { continue }
      row[key] = draft[keyPath: path].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if source == nil || draft.active != initial.active { row["is_active"] = draft.active }
    if source == nil || draft.proxy != initial.proxy { row["proxy"] = draft.proxy ? 1 : 0 }
    if isLite {
      row.removeValue(forKey: "render")
    } else if source == nil || draft.render != initial.render {
      row["render"] = draft.render ? 1 : 0
    }
    let numbers: [String: KeyPath<SiteDraft, String>] = [
      "pri": \.priority, "timeout": \.timeout, "limit_interval": \.interval, "limit_count": \.count,
      "limit_seconds": \.seconds,
    ]
    for (key, path) in numbers {
      if key.hasPrefix("limit_") && !draft.limited {
        if initial.limited || source == nil { row[key] = 0 }
      } else if source == nil || draft[keyPath: path] != initial[keyPath: path] {
        if let n = Int(draft[keyPath: path].trimmingCharacters(in: .whitespacesAndNewlines)) {
          row[key] = n
        } else {
          row[key] = NSNull()
        }
      }
    }
    return try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
  }
}
