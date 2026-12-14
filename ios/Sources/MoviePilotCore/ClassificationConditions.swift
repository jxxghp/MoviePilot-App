import Foundation

/// 条件编辑器直接使用当前实例的字段能力、选项及限制。
public struct PolicyCatalog: Decodable, Sendable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case fields
    case retiredFields = "retired_fields"
    case limits
  }
  /// 服务端的条件结构及分类路径限制。
  public struct Limits: Decodable, Sendable {
    /// 映射后端字段名称，保持策略原始协议。
    private enum CodingKeys: String, CodingKey {
      case maxCategoryDepth = "max_category_depth"
      case maxCategorySegmentLength = "max_category_segment_length"
      case maxCategoryPathLength = "max_category_path_length"
      case maxConditionDepth = "max_condition_depth"
      case maxConditionsPerRule = "max_conditions_per_rule"
      case maxRules = "max_rules"
      case maxTotalConditions = "max_total_conditions"
    }
    public let maxCategoryDepth: Int
    public let maxCategorySegmentLength: Int
    public let maxCategoryPathLength: Int
    public let maxConditionDepth: Int
    public let maxConditionsPerRule: Int
    public let maxRules: Int
    public let maxTotalConditions: Int
  }
  public let fields: [PolicyField]
  public let retiredFields: [PolicyField]?
  public let limits: Limits

  /// 新建条件只使用适用于所有选中媒体类型的活动字段。
  public func choices(for types: [String]) -> [PolicyField] {
    fields.filter { field in
      field.selectable != false && !field.operators.isEmpty
        && types.allSatisfy(field.mediaTypes.contains)
    }
  }
}

/// 字段值的可选项保留后端标量类型，不通过本地化文本反查。
public struct PolicyField: Decodable, Sendable, Identifiable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case id
    case label
    case group
    case valueType = "value_type"
    case operators
    case mediaTypes = "media_types"
    case options
    case sourceOptions = "source_options"
    case sourceSupport = "source_support"
    case allowCustomValues = "allow_custom_values"
    case selectable
    case replacementField = "replacement_field"
  }
  /// 选项的稳定值及显示名称。
  public struct Option: Decodable, Sendable {
    public let value: DirectoryValue
    public let label: String
  }
  public let id: String
  public let label: String
  public let group: String
  public let valueType: String
  public let operators: [String]
  public let mediaTypes: [String]
  public let options: [Option]
  public let sourceOptions: [String: [Option]]?
  public let sourceSupport: [String: String]
  public let allowCustomValues: Bool
  public let selectable: Bool?
  public let replacementField: String?

  /// 合并规则所选的数据来源，剔除重复枚举值。
  public func options(for sources: [String]) -> [Option] {
    var result = options
    let groups = sourceOptions ?? [:]
    for key in sources.isEmpty ? groups.keys.sorted() : sources {
      for option in groups[key] ?? [] where !result.contains(where: { $0.value == option.value }) {
        result.append(option)
      }
    }
    return result
  }

  /// 依据字段类型解码输入，拒绝非法数字、空项、反向区间和未知枚举。
  public func condition(operation: String, entries: [String], sources: [String]) throws
    -> DirectoryRow
  {
    guard selectable != false, operators.contains(operation) else {
      throw ClassificationFailure.invalid
    }
    var row: DirectoryRow = ["field": .text(id), "operator": .text(operation)]
    if PolicyCondition.unary.contains(operation) {
      row["value"] = .null
      return row
    }
    let choices = options(for: sources)
    let values: [DirectoryValue] = try entries.map { entry in
      let raw = entry.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !raw.isEmpty else { throw ClassificationFailure.invalid }
      if let option = choices.first(where: { $0.value.policyText == raw }) { return option.value }
      guard allowCustomValues || choices.isEmpty else { throw ClassificationFailure.invalid }
      switch valueType {
      case "integer", "year":
        guard let integer = Int(raw) else { throw ClassificationFailure.invalid }
        return .number(Decimal(integer))
      case "number":
        guard let decimal = try? JSONDecoder().decode(Decimal.self, from: Data(raw.utf8)),
          !decimal.isNaN
        else { throw ClassificationFailure.invalid }
        return .number(decimal)
      case "boolean":
        guard let flag = Bool(raw) else { throw ClassificationFailure.invalid }
        return .flag(flag)
      case "enum" where !choices.isEmpty: throw ClassificationFailure.invalid
      case "enum", "string", "string_list": return .text(raw)
      default: throw ClassificationFailure.invalid
      }
    }
    guard !values.isEmpty else { throw ClassificationFailure.invalid }
    if operation == "between" {
      guard values.count == 2, case .number(let lower) = values[0],
        case .number(let upper) = values[1], lower <= upper
      else { throw ClassificationFailure.invalid }
    }
    if PolicyCondition.multiple.contains(operation) {
      row["value"] = .array(values)
    } else if values.count == 1 {
      row["value"] = values[0]
    } else {
      throw ClassificationFailure.invalid
    }
    return row
  }
}

extension DirectoryValue {
  /// 显示单个字段值或验证路径，数字按十进制保留精度。
  public var policyText: String {
    switch self {
    case .text(let value): return value
    case .number(let value): return NSDecimalNumber(decimal: value).stringValue
    case .flag(let value): return String(value)
    case .array(let values): return values.map(\.policyText).joined(separator: "、")
    case .null, .object: return ""
    }
  }
}

/// 条件树的纯值操作。仅改动选定的节点，未经编辑的旧条件原样保留。
public enum PolicyCondition {
  public static let unary: Set<String> = ["is_true", "is_false", "exists", "not_exists"]
  public static let multiple: Set<String> = [
    "between", "in", "not_in", "contains_any", "contains_all", "contains_none",
  ]
  public static let titles = [
    "equals": "等于", "not_equals": "不等于", "in": "属于", "not_in": "不属于", "contains": "包含",
    "starts_with": "开头为", "ends_with": "结尾为", "gt": "大于", "gte": "大于等于", "lt": "小于", "lte": "小于等于",
    "between": "介于", "contains_any": "包含任一", "contains_all": "包含全部", "contains_none": "都不包含",
    "is_true": "为真", "is_false": "为假", "exists": "存在", "not_exists": "不存在", "all": "全部满足",
    "any": "任一满足", "not": "取反",
  ]

  /// 区分服务端返回的空分组键与实际配置的分组。
  public static func kind(_ row: DirectoryRow) -> String {
    for key in ["all", "any", "not"] where row[key] != nil && row[key] != .null { return key }
    return "field"
  }

  /// 读取分组中的有序直接子项，取反分组只含一个条件。
  public static func children(_ row: DirectoryRow) throws -> [DirectoryRow] {
    let key = kind(row)
    if key == "field" {
      guard case .text = row["field"], case .text = row["operator"] else {
        throw ClassificationFailure.invalid
      }
      return []
    }
    if key == "not", case .object(let child) = row[key] { return [child] }
    guard key != "not", case .array(let items) = row[key], !items.isEmpty else {
      throw ClassificationFailure.invalid
    }
    return try items.map { entry in
      guard case .object(let child) = entry else { throw ClassificationFailure.invalid }
      return child
    }
  }

  /// 组装完整条件组，显式填充其他空键以匹配后端回读形态。
  public static func group(_ key: String, _ children: [DirectoryRow]) throws -> DirectoryRow {
    guard ["all", "any", "not"].contains(key), !children.isEmpty,
      key != "not" || children.count == 1
    else { throw ClassificationFailure.invalid }
    var row: DirectoryRow = ["all": .null, "any": .null, "not": .null]
    row[key] = key == "not" ? .object(children[0]) : .array(children.map(DirectoryValue.object))
    return row
  }

  /// 对整个草稿计算叶子数和嵌套深度，所有分组共享服务端上限。
  public static func count(_ row: DirectoryRow, depth: Int = 1, limit: Int) throws -> Int {
    let nodes = try children(row)
    if nodes.isEmpty { return 1 }
    guard depth <= limit else { throw ClassificationFailure.invalid }
    return try nodes.reduce(0) { try $0 + count($1, depth: depth + 1, limit: limit) }
  }
}
