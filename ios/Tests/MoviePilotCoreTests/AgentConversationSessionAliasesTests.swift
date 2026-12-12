import Foundation
import Testing

@testable import MoviePilotCore

/// 停止门禁消费同一生产别名值；精确请求和规范请求都必须证明同一个后台任务。
@Suite("Agent 停止会话别名")
struct AgentConversationSessionAliasesTests {
  /// 直接请求规范身份时仍须采用明确客户端别名，防止切换入口绕过在途停止。
  @Test(arguments: ["client", "canonical"])
  func canonicalAndClientRequestsProveSameStop(_ requested: String) throws {
    var aliases = AgentConversationSessionAliases()
    let history = try detail(session: "canonical", client: .string("client"))
    let remembered = aliases.remember(history, requestedSessionID: requested)
    #expect(remembered)
    #expect(aliases.canonicalSession("client") == aliases.canonicalSession("canonical"))
    #expect(aliases.canonicalSession("other") == "other")
  }

  /// 多次规范化后最早的客户端身份仍属于最终后台会话，不能只解析一跳。
  @Test(arguments: [false, true])
  func canonicalChainsKeepEarlierStopIdentity(_ canonicalRead: Bool) throws {
    var aliases = AgentConversationSessionAliases()
    let first = aliases.remember(
      try detail(session: "middle", client: .string("client")), requestedSessionID: "client")
    #expect(first)
    let next = aliases.remember(
      try detail(session: "canonical", client: .string("middle")),
      requestedSessionID: canonicalRead ? "canonical" : "middle")
    #expect(next)
    #expect(aliases.canonicalSession("client") == "canonical")
    #expect(aliases.canonicalSession("middle") == "canonical")
  }

  /// 请求归属不符时不能利用返回的别名把另一任务合并到当前停止门禁。
  @Test func foreignDetailCannotProveAnyAlias() throws {
    var aliases = AgentConversationSessionAliases()
    let remembered = aliases.remember(
      try detail(session: "foreign", client: .string("other")), requestedSessionID: "requested")
    #expect(!remembered)
    #expect(aliases.canonicalSession("requested") == "requested")
    #expect(aliases.canonicalSession("other") == "other")
  }

  /// 缺省、空值与空白别名不制造身份；规范会话本身仍可读取。
  @Test(arguments: [JSONValue.null, .string(""), .string(" \n ")])
  func unusableClientAliasDoesNotCreateIdentity(_ client: JSONValue) throws {
    var aliases = AgentConversationSessionAliases()
    let remembered = aliases.remember(
      try detail(session: "canonical", client: client), requestedSessionID: "canonical")
    #expect(remembered)
    #expect(aliases.canonicalSession("canonical") == "canonical")
    #expect(aliases.canonicalSession(" \n ") == " \n ")
  }

  /// 已接受 start 的规范化与后续详情共用同一映射，早先停止身份不能失联。
  @Test func acceptedStartAndHistoryShareCanonicalChain() throws {
    var aliases = AgentConversationSessionAliases()
    aliases.rememberAcceptedStart(previousSessionID: "client", sessionID: "middle")
    let remembered = aliases.remember(
      try detail(session: "canonical", client: .string("middle")), requestedSessionID: "middle")
    #expect(remembered)
    #expect(aliases.canonicalSession("client") == "canonical")
  }

  /// 重复或反向等价证明不能产生循环，已知客户端身份仍解析到同一任务。
  @Test func repeatedReverseProofCannotCreateCycle() throws {
    var aliases = AgentConversationSessionAliases()
    aliases.rememberAcceptedStart(previousSessionID: "client", sessionID: "canonical")
    let first = aliases.remember(
      try detail(session: "canonical", client: .string("client")), requestedSessionID: "canonical")
    #expect(first)
    aliases.rememberAcceptedStart(previousSessionID: "canonical", sessionID: "client")
    #expect(aliases.canonicalSession("client") == "canonical")
    #expect(aliases.canonicalSession("canonical") == "canonical")
  }

  /// 构造正式详情数据，身份合同继续由生产 History 解码与 resolves 执行。
  private func detail(session: String, client: JSONValue) throws -> AgentConversationHistory {
    try JSONDecoder().decode(
      AgentConversationHistory.self,
      from: JSONEncoder().encode([
        "session_id": JSONValue.string(session), "client_session_id": client,
        "messages": .array([]), "is_processing": .bool(false),
      ]))
  }
}
