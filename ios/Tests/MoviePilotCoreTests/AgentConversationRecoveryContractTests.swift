import Foundation
import Testing

@testable import MoviePilotCore

/// 只验证权威历史与真实通道的纯合同；页面恢复调度必须另由实际 Store 验收。
@Suite("Agent 后台恢复身份合同")
struct AgentConversationRecoveryContractTests {
  /// 管理员读到的其他渠道、其他账号和无主历史仅可查看；精确所有者与缺省字段的旧服务保持兼容。
  @Test(arguments: [
    (#"{"user_id":"10","channel":"WebAgent"}"#, true),
    (#"{"user_id":"10","channel":"Telegram"}"#, false),
    (#"{"user_id":"telegram-user","channel":"Telegram"}"#, false),
    (#"{"user_id":"20","channel":"WebAgent"}"#, false),
    (#"{"user_id":null,"channel":"Telegram"}"#, false),
    (#"{"user_id":""}"#, false),
    (#"{}"#, true),
  ])
  func sessionOwnershipSurvivesHistoryRoundTrip(_ json: String, _ expected: Bool) throws {
    var fields = try #require(
      try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    fields.merge(["session_id": "history", "messages": [], "is_processing": false]) { value, _ in
      value
    }
    let data = try JSONSerialization.data(withJSONObject: fields)
    let access = try JSONDecoder().decode(AgentConversationSessionAccess.self, from: data)
    #expect(access.canContinue(as: "10") == expected)
    let history = try JSONDecoder().decode(AgentConversationHistory.self, from: data)
    #expect(history.access == access)
    let restored = try JSONDecoder().decode(
      AgentConversationHistory.self, from: JSONEncoder().encode(history))
    #expect(restored.access == access)
    #expect(restored.access.canContinue(as: "10") == expected)
  }

  /// 精确身份或精确客户端别名可被采用，缺失和错误证明不能将外来会话变成当前会话。
  @Test(arguments: ["exact", "alias", "absent", "wrong", "null", "blank"])
  func historyRequiresExactOrProvenAlias(_ variant: String) throws {
    var fields: [String: JSONValue] = [
      "session_id": .string(variant == "exact" ? "requested" : "canonical"),
      "messages": .array([]), "is_processing": .bool(true),
    ]
    switch variant {
    case "alias": fields["client_session_id"] = .string("requested")
    case "wrong": fields["client_session_id"] = .string("other")
    case "null": fields["client_session_id"] = .null
    case "blank":
      fields["session_id"] = .string(" \n ")
      fields["client_session_id"] = .string("requested")
    default: break
    }
    let history = try JSONDecoder().decode(
      AgentConversationHistory.self, from: JSONEncoder().encode(fields))
    let expected = variant == "exact" || variant == "alias"
    #expect(history.resolves(requestedSessionID: "requested") == expected)
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "requested")
    let adopted = adapter.adoptHistorySession(history, requestedSessionID: "requested")
    #expect(adopted == expected)
    #expect(adapter.sessionID == (expected ? history.sessionID : "requested"))
    let encoded = try JSONDecoder().decode(
      [String: JSONValue].self, from: JSONEncoder().encode(history))
    if variant == "alias" { #expect(encoded["client_session_id"] == .string("requested")) }
  }

  /// 旧会话的别名证明不能改写已经切换的适配器，合法身份原字节也不被裁剪。
  @Test func lateAliasCannotAdoptDifferentCurrentSession() throws {
    let history = try JSONDecoder().decode(
      AgentConversationHistory.self,
      from: Data(
        #"{"session_id":" canonical ","client_session_id":"requested","messages":[],"is_processing":false}"#
          .utf8))
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "new-session")
    let rejected = adapter.adoptHistorySession(history, requestedSessionID: "requested")
    #expect(!rejected)
    #expect(adapter.sessionID == "new-session")
    adapter.invalidate(sessionID: "requested")
    let accepted = adapter.adoptHistorySession(history, requestedSessionID: "requested")
    #expect(accepted)
    #expect(adapter.sessionID == " canonical ")
  }

  /// 恢复需要明确布尔事实，缺省或错误 processing 与非法别名类型必须解码失败。
  @Test(arguments: [
    #"{"session_id":"s","messages":[]}"#,
    #"{"session_id":"s","messages":[],"is_processing":null}"#,
    #"{"session_id":"s","messages":[],"is_processing":"false"}"#,
    #"{"session_id":"s","messages":[],"is_processing":0}"#,
    #"{"session_id":"s","messages":[],"is_processing":false,"client_session_id":1}"#,
  ])
  func malformedRecoveryFactsCannotBecomeIdle(_ json: String) throws {
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(AgentConversationHistory.self, from: Data(json.utf8))
    }
  }

  /// 通道查询只采用已提交身份；拒绝外来 steering 终态后仍返回原普通通道。
  @Test func steeringClassificationUsesCommittedRequestState() throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    var messages: [AgentConversationMessage] = []
    let main = adapter.registerRequest(
      runID: "main", assistantUIID: "main-ui", messages: &messages)
    _ = try adapter.apply(
      eventName: "start",
      data: Data(#"{"session_id":"session","assistant_message_id":"main-wire"}"#.utf8),
      context: main, messages: &messages)
    #expect(!adapter.isSteeringRequest(main))
    let foreign = try adapter.apply(
      eventName: "done", data: Data(#"{"assistant_message_id":"foreign"}"#.utf8),
      controlHeader: "steering", context: main, messages: &messages)
    #expect(foreign == .recoveryRequired)
    #expect(!adapter.isSteeringRequest(main))
    let ack = adapter.registerRequest(
      runID: "ack", assistantUIID: "ack-ui", messages: &messages)
    _ = try adapter.apply(
      eventName: "start",
      data: Data(#"{"session_id":"session","assistant_message_id":"ack-wire"}"#.utf8),
      controlHeader: "StEeRiNg", context: ack, messages: &messages)
    #expect(adapter.isSteeringRequest(ack))
    adapter.invalidate()
    #expect(!adapter.isSteeringRequest(ack))
  }

  /// 旧服务历史滞后时按精确 ID 替换并保留未确认本地行，相同正文绝不合并，显式放弃只清除未确认行。
  @Test func laggingHistoryRetainsUnconfirmedAndNeverDeduplicatesByText() throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session", clock: { 1000 })
    var messages: [AgentConversationMessage] = []
    let saved = try decodeHistory(
      #"{"session_id":"session","is_processing":false,"messages":[{"id":"saved","role":"assistant","createdAt":1.0,"content":"已保存","status":"done"}]}"#
    )
    #expect(
      adapter.restoreHistory(saved, requestedSessionID: "session", messages: &messages) == .applied)
    #expect(adapter.pendingRows(in: messages).isEmpty)

    let localUser = AgentConversationMessage(
      id: "local-user", isUser: true, content: "重复正文", tools: [], segments: [.text("重复正文")],
      attachments: [], choices: [], isProtected: false, createdAt: 2.0)
    messages.append(localUser)
    let run = adapter.registerRequest(
      runID: "r1", assistantUIID: "local-assistant", userUIID: localUser.id, messages: &messages)
    #expect(
      try adapter.apply(
        eventName: "start",
        data: Data(#"{"session_id":"session","assistant_message_id":"answer"}"#.utf8),
        context: run, messages: &messages) == .applied)
    #expect(
      try adapter.apply(
        eventName: "delta", data: Data(#"{"content":"流式内容"}"#.utf8),
        context: run, messages: &messages) == .applied)
    #expect(
      try adapter.apply(
        eventName: "done", data: Data(#"{}"#.utf8), context: run, messages: &messages) == .applied)
    #expect(adapter.pendingRows(in: messages).map(\.id) == ["local-user", "local-assistant"])

    // 滞后历史只包含 saved：保留本地两行未确认消息。
    #expect(
      adapter.restoreHistory(saved, requestedSessionID: "session", messages: &messages) == .applied)
    #expect(messages.map(\.content) == ["已保存", "重复正文", "流式内容"])
    #expect(adapter.pendingRows(in: messages).map(\.id) == ["local-user", "local-assistant"])

    // 服务端落盘相同正文的另一 ID 与精确匹配 answer：仅 answer 被替换并保持原 UI ID，同正文用户行继续保留。
    let partial = try decodeHistory(
      #"{"session_id":"session","is_processing":false,"messages":[{"id":"saved","role":"assistant","createdAt":1.0,"content":"已保存","status":"done"},{"id":"different","role":"user","createdAt":2.0,"content":"重复正文","status":"done"},{"id":"answer","role":"assistant","createdAt":3.0,"content":"完整答复","status":"done"}]}"#
    )
    #expect(
      adapter.restoreHistory(partial, requestedSessionID: "session", messages: &messages)
        == .applied)
    #expect(messages.map(\.content) == ["已保存", "重复正文", "完整答复", "重复正文"])
    #expect(messages[2].id == "local-assistant")
    #expect(adapter.pendingRows(in: messages).map(\.id) == ["local-user"])

    // 显式 serverOnly 才放弃未确认行。
    #expect(
      adapter.restoreHistory(
        partial, requestedSessionID: "session", serverOnly: true, messages: &messages) == .applied)
    #expect(messages.map(\.wireID) == ["saved", "different", "answer"])
    #expect(adapter.pendingRows(in: messages).isEmpty)
  }

  /// 临时会话切换正式 ID 前必须通过完整历史校验；重复 ID 和角色冲突整次拒绝且保持原身份。
  @Test func aliasRestoreRejectsMalformedHistoryAtomicallyBeforeSwitchingSession() throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "local-temp", clock: { 10 })
    let localUser = AgentConversationMessage(
      id: "local-user", isUser: true, content: "草稿", tools: [], segments: [.text("草稿")],
      attachments: [], choices: [], isProtected: false, createdAt: 1.0)
    var messages = [localUser]
    let run = adapter.registerRequest(
      runID: "r1", assistantUIID: "local-assistant", userUIID: localUser.id, messages: &messages)
    _ = try adapter.apply(
      eventName: "delta", data: Data(#"{"content":"本地回复"}"#.utf8),
      context: run, messages: &messages)
    _ = try adapter.apply(
      eventName: "done", data: Data(#"{}"#.utf8), context: run, messages: &messages)
    let before = messages

    let duplicate = try decodeHistory(
      #"{"session_id":"canonical","client_session_id":"local-temp","is_processing":false,"messages":[{"id":"dup","role":"assistant","createdAt":1.0,"content":"a"},{"id":"dup","role":"assistant","createdAt":2.0,"content":"b"}]}"#
    )
    let roleConflict = try decodeHistory(
      #"{"session_id":"canonical","client_session_id":"local-temp","is_processing":false,"messages":[{"id":"local-user","role":"assistant","createdAt":1.0,"content":"冲突"}]}"#
    )
    for bad in [duplicate, roleConflict] {
      #expect(
        adapter.restoreHistory(
          bad, requestedSessionID: "local-temp", serverOnly: true, messages: &messages)
          == .recoveryRequired)
      #expect(adapter.sessionID == "local-temp")
      #expect(messages == before)
      #expect(adapter.pendingRows(in: messages).map(\.id) == ["local-user", "local-assistant"])
    }

    let valid = try decodeHistory(
      #"{"session_id":"canonical","client_session_id":"local-temp","is_processing":false,"messages":[{"id":"srv-1","role":"assistant","createdAt":1.0,"content":"服务端历史"}]}"#
    )
    #expect(
      adapter.restoreHistory(valid, requestedSessionID: "local-temp", messages: &messages)
        == .applied)
    #expect(adapter.sessionID == "canonical")
    #expect(messages.map(\.content) == ["服务端历史", "草稿", "本地回复"])
    #expect(adapter.pendingRows(in: messages).map(\.id) == ["local-user", "local-assistant"])
  }

  /// 切会话暂存与恢复保持未确认身份，invalidate 清空后不再保留旧分支。
  @Test func parkAndResumePendingRowsPreservesIdentityUntilInvalidated() throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "s1", clock: { 10 })
    let localUser = AgentConversationMessage(
      id: "u1", isUser: true, content: "待确认", tools: [], segments: [.text("待确认")],
      attachments: [], choices: [], isProtected: false, createdAt: 1.0)
    var messages = [localUser]
    _ = adapter.registerRequest(
      runID: "r1", assistantUIID: "a1", userUIID: localUser.id, messages: &messages)
    let parked = adapter.pendingRows(in: messages)
    #expect(parked.map(\.id) == ["u1"])

    adapter.invalidate(sessionID: "s2")
    messages = []
    #expect(adapter.pendingRows(in: messages).isEmpty)

    adapter.invalidate(sessionID: "s1")
    adapter.resumePending(parked, messages: &messages)
    #expect(messages == parked)
    #expect(adapter.pendingRows(in: messages).map(\.id) == ["u1"])

    let empty = try decodeHistory(
      #"{"session_id":"s1","is_processing":false,"messages":[]}"#)
    #expect(
      adapter.restoreHistory(empty, requestedSessionID: "s1", messages: &messages) == .applied)
    #expect(messages == parked)
    #expect(adapter.pendingRows(in: messages).map(\.id) == ["u1"])
  }

  /// 解码测试历史夹具。
  private func decodeHistory(_ json: String) throws -> AgentConversationHistory {
    try JSONDecoder().decode(AgentConversationHistory.self, from: Data(json.utf8))
  }
}
