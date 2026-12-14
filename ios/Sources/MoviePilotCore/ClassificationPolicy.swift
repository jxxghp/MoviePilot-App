import Foundation

/// 分类策略中的稳定分类。显示名称与分层目录独立，引用始终使用 id。
public struct PolicyCategory: Codable, Equatable, Sendable, Identifiable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case id
    case mediaType = "media_type"
    case name
    case path
    case enabled
    case labels
  }
  public let id: String
  public var mediaType: String
  public var name: String
  public var path: [String]
  public var enabled: Bool
  public var labels: [String]
  public var fullPath: String { path.joined(separator: "/") }

  /// 新分类在本地分配一次稳定标识，后续修改名称、移动路径均不更换。
  public init(type: String, parent: [String] = []) {
    id = "category." + UUID().uuidString.lowercased()
    mediaType = type
    name = ""
    path = parent
    enabled = true
    labels = []
  }
}

/// 规则的主分类与标签输出。
public struct PolicyTarget: Codable, Equatable, Sendable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case categoryID = "category_id"
    case labels
  }
  public var categoryID: String?
  public var labels: [String] = []
}

/// 规则条件树使用原始十进制 JSON 值，保留扩展字段和未展开分支。
public struct PolicyRule: Codable, Equatable, Sendable, Identifiable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case kind
    case enabled
    case priority
    case mediaTypes = "media_types"
    case sources
    case when
    case target
  }
  public let id: String
  public var name: String
  public var kind: String
  public var enabled: Bool
  public var priority: Int
  public var mediaTypes: [String]
  public var sources: [String]
  public var when: DirectoryRow
  public var target: PolicyTarget

  /// 新建分类规则，初始条件来自服务端字段目录。
  public init(type: String, condition: DirectoryRow, category: String?) {
    id = "rule." + UUID().uuidString.lowercased()
    name = ""
    kind = "category"
    enabled = true
    priority = 0
    mediaTypes = [type]
    sources = []
    when = condition
    target = PolicyTarget(categoryID: category)
  }
}

/// 活动策略、模板和历史快照共用同一份完整模型。
public struct ClassificationPolicy: Codable, Equatable, Sendable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case schemaVersion = "schema_version"
    case revision
    case mode
    case enrichmentMode = "enrichment_mode"
    case categories
    case rules
    case fallbacks
    case fieldAliases = "field_aliases"
    case updatedAt = "updated_at"
  }
  public let schemaVersion: Int
  public var revision: Int
  public let mode: String
  public var enrichmentMode: String
  public var categories: [PolicyCategory]
  public var rules: [PolicyRule]
  public var fallbacks: [String: String]
  public let fieldAliases: [String: [String: String]]
  public var updatedAt: String?

  /// 拒绝不认识的模式、重复身份与不完整的目录，模板允许版本号为零。
  public func checked(template: Bool = false) throws -> Self {
    guard schemaVersion == 2, mode == "first_match", revision >= (template ? 0 : 1),
      revision < Int.max, ["primary_only", "enrich_missing"].contains(enrichmentMode),
      Set(categories.map(\.id)).count == categories.count,
      Set(rules.map(\.id)).count == rules.count,
      categories.allSatisfy({ !$0.id.isEmpty && !$0.name.isEmpty && !$0.path.isEmpty }),
      rules.allSatisfy({ !$0.id.isEmpty && ["category", "label"].contains($0.kind) })
    else { throw ClassificationFailure.invalid }
    return self
  }

  /// 只比较音乐规则的相对顺序，影视规则的增删可以改变全局序号。
  private var musicRules: [PolicyRule] {
    rules.filter { $0.mediaTypes.contains("音乐") }.map { rule in
      var item = rule
      item.priority = 0
      return item
    }
  }

  /// 未开放音乐编辑时，混合规则、分类和默认值必须与实际发布基线一致。
  public func preservesMusic(of active: Self) -> Bool {
    fallbacks["音乐"] == active.fallbacks["音乐"] && musicRules == active.musicRules
      && categories.filter { $0.mediaType == "音乐" } == active.categories.filter { $0.mediaType == "音乐" }
  }

  /// 以活动版本为基线装载模板或冲突草稿，保留服务端发布元数据。
  public func based(on active: Self) -> Self {
    var result = self
    result.revision = active.revision
    result.updatedAt = active.updatedAt
    return result
  }

  /// 规则按列表顺序求值，移动时同步优先级投影。
  public mutating func orderRules() {
    for index in rules.indices { rules[index].priority = index }
  }

  /// 汇总禁用、删除前必须解除的引用，包含已停用规则。
  public func references(_ id: String, directories: [PolicyDirectory]) -> [String] {
    var labels = rules.filter { $0.target.categoryID == id }.map { "规则 · " + $0.name }
    labels += fallbacks.filter { $0.value == id }.map { "默认分类 · " + $0.key }
    if let category = categories.first(where: { $0.id == id }) {
      labels += directories.filter { item in
        if let stable = item.mediaCategoryID, !stable.isEmpty { return stable == id }
        return item.mediaCategory == category.fullPath
          && ((item.mediaType ?? "").isEmpty || item.mediaType == category.mediaType)
      }.map { "目录 · " + $0.name }
    }
    return labels.sorted()
  }

  /// 发布、模板替换和回滚共用引用检查，包含无稳定 ID 的旧目录。
  public func checkReferences(active: Self, directories: [PolicyDirectory]) throws {
    for directory in directories {
      let id = directory.mediaCategoryID ?? ""
      let path = directory.mediaCategory ?? ""
      if id.isEmpty && path.isEmpty { continue }
      let type = directory.mediaType ?? ""
      let matches = categories.filter {
        $0.enabled && (type.isEmpty || $0.mediaType == type)
          && (id.isEmpty ? $0.fullPath == path : $0.id == id)
      }
      guard matches.count == 1, let match = matches.first else {
        throw ClassificationFailure.referenced(directory.name)
      }
      if id.isEmpty {
        let originals = active.categories.filter {
          $0.enabled && (type.isEmpty || $0.mediaType == type) && $0.fullPath == path
        }
        guard originals.count == 1, originals.first?.id == match.id else {
          throw ClassificationFailure.referenced(directory.name)
        }
      }
    }
    for (type, id) in fallbacks
    where !categories.contains(where: {
      $0.id == id && $0.mediaType == type && $0.enabled
    }) { throw ClassificationFailure.referenced(type) }
    for rule in rules where rule.kind == "category" {
      guard let target = categories.first(where: { $0.id == rule.target.categoryID }),
        target.enabled && rule.mediaTypes == [target.mediaType]
      else { throw ClassificationFailure.referenced(rule.name) }
    }
  }
}

/// 只读目录引用，不持有文件路径或存储凭据。
public struct PolicyDirectory: Decodable, Sendable {
  public var name: String { title?.isEmpty == false ? title ?? "媒体目录" : "媒体目录" }
  private let title: String?
  /// 旧目录允许缺少名称，引用信息仍需完整校验。
  private enum CodingKeys: String, CodingKey {
    case title = "name"
    case mediaType = "media_type"
    case mediaCategory = "media_category"
    case mediaCategoryID = "media_category_id"
  }
  public let mediaType: String?
  public let mediaCategory: String?
  public let mediaCategoryID: String?
}

/// 分类策略本地门禁错误。
public enum ClassificationFailure: Error, Equatable {
  case invalid, stale, unconfirmed
  case referenced(String)
}

/// 影响分析中单条历史记录的分类变化。
public struct PolicyImpactChange: Decodable, Sendable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case title
    case mediaType = "media_type"
    case changedFields = "changed_fields"
  }
  public let title: String?
  public let mediaType: String
  public let changedFields: [String]
}

/// 复核时必须展示样本数量、跳过项和变化明细，不能把无样本误报为无影响。
public struct PolicyImpact: Decodable, Sendable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case estimated
    case baselineRevision = "baseline_revision"
    case candidateRevision = "candidate_revision"
    case sampleCount = "sample_count"
    case changedCount = "changed_count"
    case skippedCount = "skipped_count"
    case unresolvedCount = "unresolved_count"
    case degradedCount = "degraded_count"
    case changes
    case warnings
  }
  public let estimated: Bool
  public let baselineRevision: Int
  public let candidateRevision: Int
  public let sampleCount: Int
  public let changedCount: Int
  public let skippedCount: Int
  public let unresolvedCount: Int
  public let degradedCount: Int
  public let changes: [PolicyImpactChange]
  public let warnings: [String]
}

/// 校验返回的结构化字段问题。
public struct PolicyValidation: Decodable, Sendable {
  /// 一项规则或分类的错误路径与消息。
  public struct Issue: Decodable, Sendable {
    public let severity: String
    public let message: String
    public let path: [DirectoryValue]
  }
  public let valid: Bool
  public let issues: [Issue]
  public var passed: Bool { valid && issues.allSatisfy { $0.severity == "warning" } }
}

/// 完整策略发布请求，基线版本与候选策略一起提交。
public struct PolicyPublication: Encodable, Sendable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case expectedRevision = "expected_revision"
    case policy
  }
  public let expectedRevision: Int
  public let policy: ClassificationPolicy

  /// 提交前绑定经过检查的同一份草稿。
  public init(_ draft: ClassificationPolicy) {
    expectedRevision = draft.revision
    policy = draft
  }
}

/// 仅为已校验、已分析且与当前版本一致的草稿签发一次人工复核机会。
public struct PolicyReview: Sendable {
  public let draft: ClassificationPolicy
  public let impact: PolicyImpact
  public let validation: PolicyValidation

  /// 核对分析基线与候选修订号，拒绝矛盾的服务端回执。
  public init(draft: ClassificationPolicy, validation: PolicyValidation, impact: PolicyImpact)
    throws
  {
    self.draft = try draft.checked()
    guard validation.passed, impact.estimated, impact.baselineRevision == draft.revision,
      impact.candidateRevision == draft.revision + 1,
      (0...200).contains(impact.sampleCount),
      (0...impact.sampleCount).contains(impact.changedCount),
      impact.changes.count <= impact.changedCount, impact.degradedCount >= 0,
      impact.skippedCount >= 0, impact.unresolvedCount >= 0
    else { throw ClassificationFailure.stale }
    self.validation = validation
    self.impact = impact
  }

  /// 人工确认后再读目录，禁止复用旧检查或覆盖外部新增引用。
  public func publication(
    active: ClassificationPolicy, current: ClassificationPolicy, directories: [PolicyDirectory]
  ) throws -> PolicyPublication {
    guard current == draft, active.revision == draft.revision, active != current else {
      throw ClassificationFailure.stale
    }
    try current.checkReferences(active: active, directories: directories)
    return PolicyPublication(draft)
  }

  /// 要求服务端只更改发布元数据，且写后回读与回执一致。
  public func confirm(receipt: ClassificationPolicy, readback: ClassificationPolicy) throws {
    guard receipt.revision == draft.revision + 1, receipt == draft.based(on: receipt),
      receipt == readback
    else { throw ClassificationFailure.unconfirmed }
  }
}

extension ClassificationPolicy {
  /// 校验路径和整棵规则树，使用实例的实时上限。
  public func checkLimits(_ limits: PolicyCatalog.Limits) throws {
    guard rules.count <= limits.maxRules else { throw ClassificationFailure.invalid }
    for category in categories {
      guard category.path.count <= limits.maxCategoryDepth,
        category.fullPath.unicodeScalars.count <= limits.maxCategoryPathLength,
        category.path.allSatisfy({
          !$0.isEmpty && $0.unicodeScalars.count <= limits.maxCategorySegmentLength
            && ![".", ".."].contains($0) && !$0.contains("/") && !$0.contains("\\")
        })
      else { throw ClassificationFailure.invalid }
    }
    var count = 0
    for rule in rules {
      let leaves = try PolicyCondition.count(rule.when, limit: limits.maxConditionDepth)
      count += leaves
      guard leaves <= limits.maxConditionsPerRule, count <= limits.maxTotalConditions else {
        throw ClassificationFailure.invalid
      }
    }
  }

  /// 仅重排当前可见规则的槽位，不把隐藏媒体的规则挪到最前或最后。
  public mutating func moveRule(id: String, by offset: Int, visible: [String]) {
    guard let position = visible.firstIndex(of: id), [-1, 1].contains(offset),
      visible.indices.contains(position + offset),
      let source = rules.firstIndex(where: { $0.id == id }),
      let target = rules.firstIndex(where: { $0.id == visible[position + offset] })
    else { return }
    rules.swapAt(source, target)
    orderRules()
  }
}

/// 历史必须与界面基线属于同一个单调递增的修订序列。
public struct PolicyHistory: Decodable, Sendable {
  /// 映射后端字段名称，保持策略原始协议。
  private enum CodingKeys: String, CodingKey {
    case activeRevision = "active_revision"
    case items
  }
  public let activeRevision: Int
  public let items: [ClassificationPolicy]

  /// 校验历史项目的版本顺序，禁止把旧列表中的快照套用到新基线。
  public func checked(for active: ClassificationPolicy) throws -> [ClassificationPolicy] {
    guard activeRevision == active.revision, items.count <= 10 else {
      throw ClassificationFailure.stale
    }
    var previous = activeRevision
    for item in items {
      guard item.revision < previous else { throw ClassificationFailure.invalid }
      previous = try item.checked().revision
    }
    return items
  }
}

/// 分类预览只承认类型及来源均有效的搜索结果，保留媒体的完整原始字段。
public struct PolicyPreview: Encodable, Sendable {
  /// 与标准事实预览区分的媒体输入。
  public struct Input: Encodable, Sendable {
    public let kind = "media"
    public let media: DirectoryRow
  }
  public let input: Input
  public let policy: ClassificationPolicy?

  /// 构造活动版本或草稿的只读请求。
  public init(media: DirectoryRow, type: String, policy: ClassificationPolicy?) throws {
    guard Self.accepts(media, type: type) else { throw ClassificationFailure.invalid }
    input = Input(media: media)
    self.policy = policy
  }

  /// 无身份的结果不能送往分类引擎。
  public static func accepts(_ item: DirectoryRow, type: String) -> Bool {
    guard ["电影", "电视剧", "音乐"].contains(type), item["type"] == .text(type),
      case .text(let source) = item["media_source"],
      !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return false }
    switch item["media_id"] {
    case .text(let value): return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .number(let value): return value > 0
    default: return false
    }
  }
}

/// 活动策略和草稿共用的预览回执。
public struct PolicyEvaluation: Decodable, Sendable {
  /// 推荐或最终生效的路径及命中的规则。
  public struct Selection: Decodable, Sendable {
    /// 映射后端字段名称，保持策略原始协议。
    private enum CodingKeys: String, CodingKey {
      case categoryPath = "category_path"
      case ruleID = "rule_id"
      case source
    }
    public let categoryPath: [String]
    public let ruleID: String?
    public let source: String?
  }
  /// 当前样本的实际分类结果。
  public struct Result: Decodable, Sendable {
    /// 映射后端字段名称，保持策略原始协议。
    private enum CodingKeys: String, CodingKey {
      case recommended
      case effective
      case labels
      case state
      case policyRevision = "policy_revision"
    }
    public let recommended: Selection?
    public let effective: Selection?
    public let labels: [String]
    public let state: String
    public let policyRevision: Int
  }
  /// 规则的求值轨迹及叶子实际值。
  public struct Trace: Decodable, Sendable {
    /// 映射后端字段名称，保持策略原始协议。
    private enum CodingKeys: String, CodingKey {
      case ruleID = "rule_id"
      case matched
      case conditions
    }
    public let ruleID: String
    public let matched: Bool
    public let conditions: [DirectoryRow]
  }
  public let result: Result
  public let trace: [Trace]
  public let warnings: [DirectoryRow]
}
