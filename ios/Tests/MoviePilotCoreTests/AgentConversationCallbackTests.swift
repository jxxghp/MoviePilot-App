import Foundation
import Testing

@testable import MoviePilotCore

/// 严格服务端回执、过期事务和单次续发效果的生产边界回归。
@Suite("Agent 选择回调事务")
struct AgentConversationCallbackTests {
  /// 回调明确清空按钮后，只有选值和文案仍匹配的原卡片可复查，已领取时不再续发。
  @Test(arguments: ["resume", "claimed", "changed", "missing", "different-label"])
  func interruptedChoiceWithClearedButtons(_ variant: String) throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let pending = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    var value = valid()
    var fields = feedback()
    fields["buttons"] = .array([])
    fields["button_rows"] = .array([])
    value["feedback"] = .object(fields)
    let outcome = try adapter.applyCallback(
      callback(value), transaction: #require(pending), messages: &messages)
    guard case .followUp(let command) = outcome else {
      Issue.record("没有领取选择续流")
      return
    }
    let request = adapter.registerFollowUp(command, assistantUIID: "reply", messages: &messages)
    let context = try #require(request)
    let duplicate = adapter.registerFollowUp(
      command, assistantUIID: "duplicate", messages: &messages)
    #expect(duplicate == nil)
    _ = adapter.finishRequest(context: context, messages: &messages)
    #expect(messages[0].choices[0].buttons.isEmpty)
    if variant == "changed" { messages[0].choices[0].selectedValue = "another" }
    if variant == "missing" { messages[0].choices[0].selectedValue = nil }
    if variant == "different-label" { messages[0].choices[0].selectedLabel = "B" }
    let action = adapter.choiceRecovery(choiceID: "c", messageUIID: "wire", messages: messages)
    let check = adapter.beginChoiceRecheck(choiceID: "c", messageUIID: "wire", messages: messages)
    if variant != "resume" && variant != "claimed" {
      #expect(action == .readOnly)
      #expect(check == nil)
      return
    }
    #expect(action == .recheck)
    let transaction = try #require(check)
    #expect(transaction.callbackData == "select-a")
    #expect(transaction.id != command.effectID)
    let doubleTap = adapter.beginChoiceRecheck(
      choiceID: "c", messageUIID: "wire", messages: messages)
    #expect(doubleTap == nil)
    value["already_selected"] = .bool(variant == "claimed")
    let result = try adapter.applyCallback(
      callback(value), transaction: transaction, messages: &messages)
    if variant == "claimed" {
      #expect(result == .feedbackOnly)
    } else if case .followUp(let resumed) = result {
      #expect(resumed.payload == command.payload)
    } else {
      Issue.record("未领取的选择无法继续")
    }
    #expect(!adapter.hasRecoverableChoice)
  }

  /// 完整反馈保存到选择卡，续发使用 false echo 和原 wire 来源。
  @Test func selectedReceiptAndFollowUpConsumedOnce() throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let pendingTransaction = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pendingTransaction)
    #expect(
      adapter.beginCallback(choiceID: "c", messageUIID: "wire", callbackData: "select-a") == nil)
    let response = try callback(valid())
    let outcome = try adapter.applyCallback(response, transaction: transaction, messages: &messages)
    guard case .followUp(let command) = outcome else {
      Issue.record("没有领取首次续发")
      return
    }
    #expect(command.effectID == transaction.id)
    #expect(command.payload["echo_user"] == .bool(false))
    #expect(command.payload["text"] == .string("value-a"))
    #expect(command.payload["original_message_id"] == .string("wire"))
    #expect(command.payload["choice_selection"] == .object(selection()))
    #expect(messages[0].choices[0].selectedLabel == "A")
    #expect(messages[0].choices[0].selectedValue == "value-a")
    #expect(messages[0].choices[0].selectedDescription == "description")
    #expect(messages[0].choices[0].status == "selected")
    #expect(
      try adapter.applyCallback(response, transaction: transaction, messages: &messages)
        == .rejected)
    #expect(
      adapter.beginCallback(choiceID: "c", messageUIID: "wire", callbackData: "select-a") == nil)
  }

  /// 服务端已领取执行时只恢复卡片反馈，不创建续发命令。
  @Test func alreadySelectedRestoresFeedbackOnly() throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let pendingTransaction = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pendingTransaction)
    var value = valid()
    value["already_selected"] = .bool(true)
    #expect(
      try adapter.applyCallback(callback(value), transaction: transaction, messages: &messages)
        == .feedbackOnly)
    #expect(messages[0].choices[0].selectedValue == "value-a")
  }

  /// 非法布尔、缺失必需值、坏来源 ID 与内部选择字段类型必须导致解码失败。
  @Test(arguments: ["bool", "empty", "source", "feedback", "selection"])
  func malformedReceiptNeverDefaultsToSuccess(_ variant: String) throws {
    var value = valid()
    switch variant {
    case "bool": value["already_selected"] = .string("true")
    case "empty": value = [:]
    case "source": value["original_chat_id"] = .array([])
    case "feedback":
      value["feedback"] = .object([
        "request_id": .string("c"), "selected_label": .number(1), "selected_value": .string("v"),
      ])
    default:
      value["choice_selection"] = .object(["choice_id": .string("c"), "selected_label": .number(1)])
    }
    #expect(throws: (any Error).self) { try callback(value) }
  }

  /// 归属、选项和反馈不一致时原卡片不变，事务可明确释放后重试。
  @Test(arguments: ["session", "choice", "feedback", "empty", "mismatch"])
  func invalidReceiptDoesNotPartiallySelect(_ variant: String) throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let original = messages
    let pendingTransaction = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pendingTransaction)
    var value = valid()
    switch variant {
    case "session": value["session_id"] = .string("other")
    case "choice":
      var s = selection()
      s["choice_id"] = .string("other")
      value["choice_selection"] = .object(s)
    case "feedback": value["feedback"] = .null
    case "empty": value["message"] = .string("")
    default:
      var f = feedback()
      f["selected_value"] = .string("wrong")
      value["feedback"] = .object(f)
    }
    #expect(throws: AgentConversationError.self) {
      try adapter.applyCallback(callback(value), transaction: transaction, messages: &messages)
    }
    #expect(messages == original)
    adapter.cancelCallback(transaction: transaction)
    #expect(
      adapter.beginCallback(choiceID: "c", messageUIID: "wire", callbackData: "select-a") != nil)
  }

  /// 换会话或取消后，迟到成功回执也不能把新会话标成已选。
  @Test func lateCallbackCannotMutateNewSession() throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let pendingTransaction = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pendingTransaction)
    adapter.invalidate(sessionID: "other")
    let original = messages
    #expect(
      try adapter.applyCallback(callback(valid()), transaction: transaction, messages: &messages)
        == .rejected)
    #expect(messages == original)
  }

  /// 传统回调保留字符串和整数渠道来源，缺少 Agent 反馈不妨碍合法传统选择。
  @Test(arguments: [JSONValue.string("chat"), .number(42)])
  func traditionalSourceIsRetained(_ chatID: JSONValue) throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let pendingTransaction = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pendingTransaction)
    let value: [String: JSONValue] = [
      "message": .string("CALLBACK:select-a"), "already_selected": .bool(false),
      "traditional": .bool(true), "display_message": .string("select-a"),
      "original_message_id": .number(123), "original_chat_id": chatID,
    ]
    let result = try adapter.applyCallback(
      callback(value), transaction: transaction, messages: &messages)
    guard case .followUp(let command) = result else {
      Issue.record("传统回调没有续发")
      return
    }
    #expect(command.payload["original_message_id"] == .number(123))
    #expect(command.payload["original_chat_id"] == chatID)
    #expect(command.payload["echo_user"] == .bool(false))
    #expect(messages[0].choices[0].selectedLabel == "A")
  }

  /// 可空反馈优先于选择快照，明确 null 清除旧标题并保留续发快照中的空值。
  @Test(arguments: ["feedback", "selection"])
  func explicitNullTitleUsesPresenceInsteadOfNilFallback(_ source: String) throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let pending = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pending)
    var selected = selection()
    var acknowledged = feedback()
    if source == "feedback" {
      acknowledged["title"] = .null
      selected["title"] = .string("selection title")
    } else {
      acknowledged.removeValue(forKey: "title")
      selected["title"] = .null
    }
    var value = valid()
    value["choice_selection"] = .object(selected)
    value["feedback"] = .object(acknowledged)
    let outcome = try adapter.applyCallback(
      callback(value), transaction: transaction, messages: &messages)
    #expect(messages[0].choices[0].title == nil)
    guard case .followUp(let command) = outcome else {
      Issue.record("合法空标题回执没有续发")
      return
    }
    #expect(command.payload["choice_selection"] == .object(selected))
  }

  /// 传统回执都省略的字段保留旧值，不把缺省误判成清空或覆盖已有选择标签。
  @Test func omittedTraditionalFieldsPreserveExistingChoiceValues() throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    messages[0].choices[0].selectedLabel = "old label"
    messages[0].choices[0].selectedValue = "old value"
    messages[0].choices[0].selectedDescription = "old description"
    let old = messages[0].choices[0]
    let pending = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pending)
    _ = try adapter.applyCallback(
      callback(traditional()), transaction: transaction, messages: &messages)
    let updated = messages[0].choices[0]
    #expect(updated.title == old.title)
    #expect(updated.prompt == old.prompt)
    #expect(updated.buttons == old.buttons)
    #expect(updated.buttonRows == old.buttonRows)
    #expect(updated.selectedLabel == old.selectedLabel)
    #expect(updated.selectedValue == old.selectedValue)
    #expect(updated.selectedDescription == old.selectedDescription)
    #expect(updated.status == "selected")
  }

  /// 传统选择快照允许 null 值清除旧字段，空标签仍按实际点击按钮补显示文字。
  @Test func traditionalSelectionNullClearsValuesAndPreservesWirePresence() throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    messages[0].choices[0].selectedLabel = "old label"
    messages[0].choices[0].selectedValue = "old value"
    messages[0].choices[0].selectedDescription = "old description"
    let pending = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pending)
    let selected: [String: JSONValue] = [
      "choice_id": .string("c"), "title": .null, "selected_label": .null,
      "selected_value": .null, "selected_description": .null,
    ]
    var value = traditional()
    value["choice_selection"] = .object(selected)
    let outcome = try adapter.applyCallback(
      callback(value), transaction: transaction, messages: &messages)
    let updated = messages[0].choices[0]
    #expect(updated.title == nil)
    #expect(updated.selectedLabel == "A")
    #expect(updated.selectedValue == nil)
    #expect(updated.selectedDescription == nil)
    guard case .followUp(let command) = outcome else {
      Issue.record("传统明确空值回执没有续发")
      return
    }
    #expect(command.payload["choice_selection"] == .object(selected))
  }

  /// 明确空字符串和空集合覆盖旧卡片，而不是触发缺省回退恢复原布局。
  @Test func emptyPromptAndCollectionsReplaceOldChoiceFields() throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let pending = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pending)
    var selected = selection()
    var acknowledged = feedback()
    for key in ["buttons", "button_rows"] {
      selected[key] = .array([])
      acknowledged[key] = .array([])
    }
    selected["prompt"] = .string("")
    acknowledged["prompt"] = .string("")
    selected["selected_description"] = .null
    acknowledged["selected_description"] = .null
    var value = valid()
    value["choice_selection"] = .object(selected)
    value["feedback"] = .object(acknowledged)
    _ = try adapter.applyCallback(
      callback(value), transaction: transaction, messages: &messages)
    #expect(messages[0].choices[0].prompt.isEmpty)
    #expect(messages[0].choices[0].buttons.isEmpty)
    #expect(messages[0].choices[0].buttonRows.isEmpty)
    #expect(messages[0].choices[0].selectedDescription == nil)
  }

  /// 来源字段只有缺省时才能回退，显式 null 必须穿过解码和续发负载保持为空。
  @Test(arguments: [false, true])
  func explicitNullOriginsRemainDifferentFromAbsentFields(_ explicitNull: Bool) throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let pending = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pending)
    var value = traditional()
    if explicitNull {
      value["original_message_id"] = .null
      value["original_chat_id"] = .null
    }
    let receipt = try callback(value)
    #expect(receipt.originalMessageID == (explicitNull ? JSONValue.null : nil))
    #expect(receipt.originalChatID == (explicitNull ? JSONValue.null : nil))
    let outcome = try adapter.applyCallback(
      receipt, transaction: transaction, messages: &messages)
    guard case .followUp(let command) = outcome else {
      Issue.record("来源回执没有续发")
      return
    }
    #expect(command.payload["original_message_id"] == (explicitNull ? .null : .string("wire")))
    #expect(command.payload["original_chat_id"] == (explicitNull ? JSONValue.null : nil))
  }

  /// 选择快照重新编码必须保留原来的缺省、明确 null 和空集合，不补字段也不丢空值。
  @Test func selectionReencodingPreservesAbsentNullAndEmptyCollections() throws {
    let minimal: [String: JSONValue] = ["choice_id": .string("c")]
    let nullable: [String: JSONValue] = [
      "choice_id": .string("c"), "title": .null, "selected_label": .null,
      "selected_value": .null, "selected_description": .null, "prompt": .string(""),
      "buttons": .array([]), "button_rows": .array([]),
    ]
    let absentDescription: JSONValue = .object([
      "label": .string("A"), "callback_data": .string("select-a"),
    ])
    let nullDescription: JSONValue = .object([
      "label": .string("B"), "callback_data": .string("select-b"), "description": .null,
    ])
    let nested: [String: JSONValue] = [
      "choice_id": .string("c"),
      "buttons": .array([absentDescription, nullDescription]),
      "button_rows": .array([.array([nullDescription, absentDescription])]),
    ]
    for value in [minimal, nullable, nested] {
      let decoded = try JSONDecoder().decode(
        AgentConversationSelection.self, from: JSONEncoder().encode(value))
      let encoded = try JSONDecoder().decode(
        JSONValue.self, from: JSONEncoder().encode(decoded))
      #expect(encoded == .object(value))
    }
  }

  /// 非空类型字段的 null 是非法回执，拒绝后卡片与事务都保持原状且仍可领取合法结果。
  @Test(arguments: [
    "selection-prompt", "selection-buttons", "selection-button_rows",
    "feedback-prompt", "feedback-buttons", "feedback-button_rows",
  ])
  func nullForRequiredValueTypesRejectsAtomically(_ variant: String) throws {
    var adapter = makeAdapter()
    var messages = try initialMessages()
    let original = messages
    let pending = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pending)
    var value = valid()
    let parts = variant.split(separator: "-", maxSplits: 1).map(String.init)
    let key = parts[0] == "selection" ? "choice_selection" : "feedback"
    var fields = parts[0] == "selection" ? selection() : feedback()
    fields[parts[1]] = .null
    value[key] = .object(fields)
    #expect(throws: (any Error).self) {
      _ = try adapter.applyCallback(
        callback(value), transaction: transaction, messages: &messages)
    }
    #expect(messages == original)
    let outcome = try adapter.applyCallback(
      callback(valid()), transaction: transaction, messages: &messages)
    guard case .followUp = outcome else {
      Issue.record("拒绝非法空值后事务已被提前消费")
      return
    }
  }

  /// 构造受同一认证作用域约束的归约器。
  private func makeAdapter() -> AgentConversationAdapter {
    .init(scopeID: "scope", sessionID: "session")
  }

  /// 从规范历史格式读取真实卡片模型，测试不复制生产选择逻辑。
  private func initialMessages() throws -> [AgentConversationMessage] {
    try JSONDecoder().decode(
      [AgentConversationMessage].self,
      from: Data(
        #"[{"id":"wire","role":"assistant","createdAt":1000,"content":"","choices":[{"id":"c","title":"title","prompt":"prompt","buttons":[{"label":"A","callback_data":"select-a","description":"description"}],"button_rows":[],"status":"pending"}]}]"#
          .utf8))
  }

  /// 提供独立的服务端成功数据，所有字段均来自真实合同。
  private func valid() -> [String: JSONValue] {
    [
      "message": .string("value-a"), "already_selected": .bool(false),
      "display_message": .string("description"), "session_id": .string("session"),
      "traditional": .bool(false), "choice_selection": .object(selection()),
      "feedback": .object(feedback()),
    ]
  }

  /// 构造不强制携带 Agent 选择收据的合法传统回调，便于验证字段缺省语义。
  private func traditional() -> [String: JSONValue] {
    [
      "message": .string("CALLBACK:select-a"), "already_selected": .bool(false),
      "display_message": .string("select-a"), "traditional": .bool(true),
    ]
  }

  /// 独立填写预期选择快照，包含完整显示反馈。
  private func selection() -> [String: JSONValue] {
    [
      "choice_id": .string("c"), "title": .string("title"), "prompt": .string("prompt"),
      "selected_label": .string("A"), "selected_value": .string("value-a"),
      "selected_description": .string("description"),
    ]
  }

  /// 反馈与快照使用不同身份字段，必须相互匹配。
  private func feedback() -> [String: JSONValue] {
    [
      "request_id": .string("c"), "title": .string("title"), "prompt": .string("prompt"),
      "selected_label": .string("A"), "selected_value": .string("value-a"),
      "selected_description": .string("description"),
    ]
  }

  /// 实际 Codable 解码严格数据，坏类型不能在测试中预处理。
  private func callback(_ value: [String: JSONValue]) throws -> AgentConversationCallbackData {
    try JSONDecoder().decode(AgentConversationCallbackData.self, from: JSONEncoder().encode(value))
  }
}
