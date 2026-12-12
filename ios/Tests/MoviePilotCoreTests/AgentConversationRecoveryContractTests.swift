import Foundation
import Testing

@testable import MoviePilotCore

/// 只验证权威历史与真实通道的纯合同；页面恢复调度必须另由实际 Store 验收。
@Suite("Agent 后台恢复身份合同")
struct AgentConversationRecoveryContractTests {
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
}
