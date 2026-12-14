import Foundation
import MoviePilotCore
import Testing

/// 验证管理员复核的草稿与当前发布对象一一对应。
struct ClassificationPolicyTests {
  /// 解析原始服务端 JSON，保留递归条件和大整数。
  private func decode<T: Decodable>(_ json: String) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(json.utf8))
  }

  /// 构造带有兜底、停用规则及嵌套条件的活动策略。
  private func policy() throws -> ClassificationPolicy {
    let value: ClassificationPolicy = try decode(
      #"""
      {"schema_version":2,"revision":4,"mode":"first_match","enrichment_mode":"primary_only",
      "categories":[{"id":"a","name":"院线","path":["华语","院线"],"media_type":"电影","labels":[],"enabled":true},
      {"id":"b","name":"外语","path":["外语"],"media_type":"电影","labels":[],"enabled":true}],
      "rules":[{"id":"r1","kind":"category","enabled":false,"name":"影片","priority":0,"media_types":["电影"],"sources":[],
      "when":{"all":[{"not":{"field":"ext.local.id","operator":"equals","value":9007199254740993}}]},
      "target":{"category_id":"a","labels":["新片"]}}],"fallbacks":{"电影":"a"},"field_aliases":{"name":{"x":"y"}}}
      """#)
    return try value.checked()
  }

  /// 从独立的校验和历史分析响应创建复核记录。
  private func review(_ draft: ClassificationPolicy, revision: Int = 4, valid: Bool = true) throws
    -> PolicyReview
  {
    try PolicyReview(
      draft: draft,
      validation: decode(#"{"valid":\#(valid),"issues":[]}"#),
      impact: decode(
        #"{"estimated":true,"baseline_revision":\#(revision),"candidate_revision":5,"sample_count":0,"changed_count":0,"skipped_count":0,"unresolved_count":0,"degraded_count":0,"changes":[],"warnings":[]}"#
      ))
  }

  /// 冲突后只允许保留不影响音乐的草稿，优先级投影按相对顺序比较。
  @Test func hiddenMusicProtection() throws {
    var active = try policy()
    active.rules[0].mediaTypes = ["电影", "音乐"]
    active.rules[0].kind = "label"
    active.rules[0].target.categoryID = nil
    active.categories[1].mediaType = "音乐"
    active.fallbacks["音乐"] = "b"
    var draft = active
    draft.categories[0].name = "首映"
    draft.rules[0].priority = 4
    #expect(draft.preservesMusic(of: active))
    var latest = active
    latest.rules[0].target.labels = ["新标签"]
    #expect(!draft.preservesMusic(of: latest))
    latest = active
    latest.categories[1].path = ["新专辑"]
    #expect(!draft.preservesMusic(of: latest))
    latest = active
    latest.fallbacks.removeValue(forKey: "音乐")
    #expect(!draft.preservesMusic(of: latest))
  }

  /// 稳定 ID 可改名，旧路径不可被另一个同名 ID 取代。
  @Test func protectReferences() throws {
    let active = try policy()
    var draft = active
    let directory: PolicyDirectory = try decode(
      #"{"name":"影片库","media_type":"电影","media_category_id":"a"}"#)
    let legacy: PolicyDirectory = try decode(
      #"{"name":"旧库","media_type":"电影","media_category":"华语/院线"}"#)
    #expect(active.references("a", directories: [directory]).count == 3)
    draft.categories[0].path = ["首映"]
    try draft.checkReferences(active: active, directories: [directory])
    draft.categories[1].path = ["华语", "院线"]
    #expect(throws: ClassificationFailure.referenced("旧库")) {
      try draft.checkReferences(active: active, directories: [legacy])
    }
    draft.categories[0].enabled = false
    #expect(throws: ClassificationFailure.referenced("电影")) {
      try draft.checkReferences(active: active, directories: [])
    }
    draft.fallbacks = [:]
    #expect(throws: ClassificationFailure.referenced("影片")) {
      try draft.checkReferences(active: active, directories: [])
    }
  }

  /// 审核后若补充了目录引用，或草稿已编辑，不能借用旧确认。
  @Test func recheckAtPublication() throws {
    let active = try policy()
    var draft = active
    draft.categories.removeLast()
    let snapshot = try review(draft)
    let directory: PolicyDirectory = try decode(#"{"name":"新增目录","media_category_id":"b"}"#)
    #expect(throws: ClassificationFailure.referenced("新增目录")) {
      try snapshot.publication(active: active, current: draft, directories: [directory])
    }
    let request = try snapshot.publication(active: active, current: draft, directories: [])
    #expect(request.expectedRevision == 4)
    let encoded = try JSONEncoder().encode(request)
    #expect(String(decoding: encoded, as: UTF8.self).contains("9007199254740993"))
    draft.rules[0].name = "改名"
    #expect(throws: ClassificationFailure.stale) {
      try snapshot.publication(active: active, current: draft, directories: [])
    }
    #expect(throws: ClassificationFailure.stale) { try review(draft, revision: 3) }
    #expect(throws: ClassificationFailure.stale) { try review(draft, valid: false) }
  }

  /// 仅接受新版本且与已审核草稿内容一致的发布和回读。
  @Test func readbackAndConflict() throws {
    var draft = try policy()
    draft.enrichmentMode = "enrich_missing"
    let snapshot = try review(draft)
    var receipt = draft
    receipt.revision += 1
    receipt.updatedAt = "2026-12-15T00:00:00Z"
    try snapshot.confirm(receipt: receipt, readback: receipt)
    #expect(throws: ClassificationFailure.unconfirmed) {
      try snapshot.confirm(receipt: receipt, readback: draft)
    }
    receipt.rules[0].enabled.toggle()
    #expect(throws: ClassificationFailure.unconfirmed) {
      try snapshot.confirm(receipt: receipt, readback: receipt)
    }
    draft.categories.append(draft.categories[0])
    #expect(throws: ClassificationFailure.invalid) { try draft.checked() }
  }
}

extension ClassificationPolicyTests {
  /// 数字、区间、存在判断使用不同值类型，不接收不完整数字。
  @Test func fieldValues() throws {
    let field: PolicyField = try decode(
      #"{"id":"media.year","label":"年份","group":"通用","value_type":"year","operators":["between","in","exists"],"media_types":["电影"],"options":[],"source_support":{},"allow_custom_values":true}"#
    )
    let match = try field.condition(operation: "between", entries: ["1990", "2011"], sources: [])
    #expect(match["value"] == .array([.number(1990), .number(2011)]))
    #expect(
      try field.condition(operation: "exists", entries: ["2011"], sources: [])["value"] == .null)
    #expect(throws: ClassificationFailure.invalid) {
      try field.condition(operation: "between", entries: ["2000", "1990"], sources: [])
    }
    #expect(throws: ClassificationFailure.invalid) {
      try field.condition(operation: "in", entries: ["2000x"], sources: [])
    }
  }

  /// 只更新当前子条件，不改未展开的嵌套分组及退役字段。
  @Test func nestedConditions() throws {
    let saved = try policy().rules[0].when
    let group = try PolicyCondition.group(
      "any", [saved, ["field": .text("media.title"), "operator": .text("exists")]])
    #expect(try PolicyCondition.count(group, limit: 3) == 2)
    #expect(throws: ClassificationFailure.invalid) { try PolicyCondition.count(group, limit: 2) }
    var children = try PolicyCondition.children(group)
    children[1]["operator"] = .text("not_exists")
    let changed = try PolicyCondition.group("all", children)
    #expect(try PolicyCondition.children(changed).first == saved)
    #expect(throws: ClassificationFailure.invalid) { try PolicyCondition.group("not", children) }
  }
}
