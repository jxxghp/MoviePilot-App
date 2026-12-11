import Foundation
import Testing

@testable import MoviePilotCore

/// 严格服务端回执、过期事务和单次续发效果的生产边界回归。
@Suite("Agent 选择回调事务")
struct AgentConversationCallbackTests {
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
