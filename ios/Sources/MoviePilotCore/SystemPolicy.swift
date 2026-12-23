import Foundation

/// 高级设置字段及其条件，不携带实例环境配置的真实值。
public struct SystemField: Sendable {
  public let group: String
  public let key: String
  public let title: String
  public let kind: String
  public let minimum: Int
  public let maximum: Int
  public let options: [String]
  public let labels: [String]
  let parents: [String]
  let expected: [String]

  /// 由共享表或后端模块目录创建一项。
  init(
    _ group: String, _ key: String, _ title: String, _ kind: String, _ minimum: Int,
    _ maximum: Int, _ options: [String], _ labels: [String], _ parents: [String],
    _ expected: [String]
  ) {
    self.group = group
    self.key = key
    self.title = title
    self.kind = kind
    self.minimum = minimum
    self.maximum = maximum
    self.options = options
    self.labels = labels
    self.parents = parents
    self.expected = expected
  }

  /// 资源搜索关闭时不展示该项，联动隐藏值保留在配置基线中。
  public func visible(in draft: [String: String], search: Bool) -> Bool {
    if !search {
      if [
        "AUTO_UPDATE_RESOURCE", "DATA_CLEANUP_DOWNLOAD_HISTORY_DAYS",
        "DATA_CLEANUP_SITE_USERDATA_DAYS", "DATA_CLEANUP_DOWNLOAD_FAILURE_DAYS",
        "MUSIC_SITE_ACCESS_ENABLE",
      ].contains(key) {
        return false
      }
      if key.hasPrefix("module:"),
        !GlobalUserPolicy(isResourceSearchEnabled: false).allowsHealthModule(
          id: String(key.dropFirst("module:".count)))
      {
        return false
      }
    }
    return draft[key] != nil && zip(parents, expected).allSatisfy { draft[$0] == $1 }
  }

  /// 严格转换读取的 JSON 类型，部署配置中的旧升级模式兼容为已启用。
  func decode(_ raw: JSONValue) throws -> String {
    switch (kind, raw) {
    case ("toggle", .bool(let flag)): return String(flag)
    case ("toggle", .string(let text)):
      if ["1", "true"].contains(text) { return "true" }
      if ["0", "false"].contains(text) { return "false" }
      if key == "MOVIEPILOT_AUTO_UPDATE", ["release", "dev"].contains(text) { return "true" }
    case ("integer", .number(let number)):
      if let value = Int32(exactly: number) { return String(value) }
    case ("integer", .string(let value)):
      if let number = Int32(value) { return String(number) }
    case ("decimal", .number(let value)) where value.isFinite: return String(value)
    case ("list", .array(let values)):
      return try values.map { item in
        guard case .string(let text) = item else { throw SystemPolicy.Failure.invalid }
        return text
      }.joined(separator: ",")
    case ("text", .string(let text)), ("optional", .string(let text)),
      ("secret", .string(let text)):
      if key == "LLM_THINKING_LEVEL" {
        return Self.normalizeThinkingLevel(text)
      }
      return text
    case ("secret", .null), ("optional", .null), ("decimal", .null):
      if key == "LLM_THINKING_LEVEL" { return "off" }
      return ""
    default: break
    }
    throw SystemPolicy.Failure.invalid
  }

  /// 将历史思考等级别名统一为当前配置值（对齐 Web `normalizeThinkingLevelValue`）。
  private static func normalizeThinkingLevel(_ raw: String) -> String {
    let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch normalized {
    case "", "none", "disabled", "disable": return "off"
    case "enabled", "enable", "default", "dynamic": return "auto"
    default: return normalized
    }
  }

  /// 仅编码用户改动的合法值，支持零、可空路径和逗号分隔列表。
  func encode(_ value: String) throws -> JSONValue {
    guard options.isEmpty || options.contains(value) else { throw SystemPolicy.Failure.invalid }
    if key == "API_TOKEN" && value.trimmingCharacters(in: .whitespacesAndNewlines).count < 16 {
      throw SystemPolicy.Failure.invalid
    }
    if [
      "TMDB_API_DOMAIN", "TMDB_IMAGE_DOMAIN", "TMDB_API_KEY", "ACOUSTID_API_KEY",
      "CUSTOMIZE_WALLPAPER_API_URL", "WALLPAPER_IMAGE_URL", "LOG_FILE_FORMAT",
    ].contains(key),
      value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      throw SystemPolicy.Failure.invalid
    }
    switch kind {
    case "toggle":
      guard let flag = Bool(value) else { throw SystemPolicy.Failure.invalid }
      return .bool(flag)
    case "integer":
      guard value.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int(value),
        (minimum...maximum).contains(number)
      else { throw SystemPolicy.Failure.invalid }
      return .number(Double(number))
    case "decimal":
      if value.isEmpty { return .null }
      guard let number = Double(value), (0...2).contains(number) else {
        throw SystemPolicy.Failure.invalid
      }
      return .number(number)
    case "list":
      let parts =
        value.isEmpty
        ? []
        : value.split(separator: ",", omittingEmptySubsequences: false).map {
          $0.trimmingCharacters(in: .whitespaces)
        }
      guard parts.allSatisfy({ !$0.isEmpty }), Set(parts).count == parts.count else {
        throw SystemPolicy.Failure.invalid
      }
      return .array(parts.map(JSONValue.string))
    case "optional" where value.isEmpty: return .null
    default:
      return .string(value)
    }
  }
}

/// 后端公布的可切换模块，不维护另一份模块标识清单。
public struct SystemModuleOption: Decodable, Sendable {
  public let id: String
  public let name: String
  public let enabled: Bool
}

/// 受控高级设置基线，仅在管理员页面生命周期内持有。
public struct SystemPolicy: Sendable {
  /// 区分坏数据和多端并发修改。
  public enum Failure: Error { case invalid, conflict }
  public let fields: [SystemField]
  public let initial: [String: String]
  private let modules: [String: JSONValue]

  /// 缺失普通设置不可编辑；动态模块默认启用并保留未知模块项。
  public init(environment: [String: JSONValue], catalog: [SystemModuleOption] = []) throws {
    guard case .string(let version) = environment["VERSION"], !version.isEmpty else {
      throw Failure.invalid
    }
    var values = ["VERSION": version]
    for key in ["TZ", "DB_TYPE"] {
      if case .string(let value) = environment[key] { values[key] = value }
    }
    var schema: [SystemField] = []
    for field in SystemForm.fields {
      guard let value = environment[field.key] else { continue }
      values[field.key] = try field.decode(value)
      schema.append(field)
    }
    guard !schema.isEmpty else { throw Failure.invalid }
    if case .object(let raw) = environment["MODULE_ENABLE"] {
      modules = raw
      for item in catalog {
        let key = "module:" + item.id
        guard !item.id.isEmpty, values[key] == nil else { throw Failure.invalid }
        if let configured = raw[item.id], configured != .bool(item.enabled) {
          throw Failure.invalid
        }
        values[key] = String(item.enabled)
        schema.append(SystemField("内置模块", key, item.name, "toggle", 0, 1, [], [], [], []))
      }
    } else {
      guard environment["MODULE_ENABLE"] == nil else { throw Failure.invalid }
      modules = [:]
    }
    fields = schema
    initial = values
  }

  /// 保存前对照新快照，只提交仍未写入且没有冲突的改动，合并模块未知项。
  public func patch(_ draft: [String: String], latest: SystemPolicy, search: Bool) throws
    -> [String: JSONValue]
  {
    guard initial.keys == draft.keys else { throw Failure.invalid }
    var patch: [String: JSONValue] = [:]
    var updated = latest.modules
    for field in fields where field.visible(in: draft, search: search) {
      let key = field.key
      guard let value = draft[key], value != initial[key] else { continue }
      let encoded = try field.encode(value)
      if try field.decode(encoded) == latest.initial[key] { continue }
      guard latest.initial[key] == initial[key],
        field.parents.allSatisfy({
          latest.initial[$0] == initial[$0] || latest.initial[$0] == draft[$0]
        })
      else { throw Failure.conflict }
      if key.hasPrefix("module:") {
        updated[String(key.dropFirst(7))] = encoded
      } else {
        patch[key] = encoded
      }
    }
    if updated != latest.modules { patch["MODULE_ENABLE"] = .object(updated) }
    return patch
  }
}
