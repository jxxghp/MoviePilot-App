import Foundation
import Testing

@testable import MoviePilotCore

/// 使用独立共享黄金序列验证实际生产适配器，完整事件迁移另行验收。
@Suite("Agent 会话身份与历史保真")
struct AgentConversationAdapterTests {
  /// 只声明本阶段明确交付的六条序列，不能把六条完整 Agent 序列当作已执行。
  @Test(arguments: [
    "agent-identity-target-replacement", "agent-replacement-legacy-segments",
    "agent-history-full-roundtrip", "agent-replacement-target-missing",
    "agent-identity-stale-context", "agent-processing-empty-history",
  ])
  func sharedIdentityHistorySequence(_ id: String) throws {
    let fixtureURL = try #require(
      Bundle.module.url(
        forResource: "agent-conversation", withExtension: "json", subdirectory: "Fixtures/Contracts"
      ))
    let root = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as? [String: Any])
    let sequences = try #require(root["sequences"] as? [[String: Any]])
    let sequence = try #require(sequences.first { $0["id"] as? String == id })
    #expect(sequence["phase"] as? String == "identity-history")
    let environment = try #require(sequence["environment"] as? [String: Any])
    let sessionID = try #require(environment["sessionId"] as? String)
    let runID = try #require(environment["mainRunId"] as? String)
    let assistantID = try #require(environment["localAssistantId"] as? String)
    var messages = try decode([AgentConversationMessage].self, sequence["initial"])
    var adapter = AgentConversationAdapter(scopeID: "fixture-scope", sessionID: sessionID)
    let context = adapter.beginRun(runID: runID, assistantUIID: assistantID, messages: &messages)
    var recoveryRequired = false
    var isProcessing = false
    for action in try #require(sequence["actions"] as? [[String: Any]]) {
      let ownership = try #require(action["context"] as? [String: Any])
      let actionContext = AgentConversationRunContext(
        scopeID: context.scopeID, runID: try #require(ownership["runId"] as? String),
        sessionID: try #require(ownership["sessionId"] as? String), assistantUIID: assistantID,
        channel: try #require(ownership["channel"] as? String))
      let value = try #require(action["value"])
      if action["kind"] as? String == "history" {
        let history = try decode(AgentConversationHistory.self, value)
        messages = AgentConversationAdapter.restoredMessages(from: history, preserving: messages)
        isProcessing = history.isProcessing
      } else {
        let result = try adapter.apply(
          eventName: "message", data: JSONSerialization.data(withJSONObject: value),
          context: actionContext, messages: &messages)
        recoveryRequired = recoveryRequired || result == .recoveryRequired
      }
    }
    let expected = try #require(sequence["expected"] as? [String: Any])
    if let timeline = expected["timeline"] ?? expected["history"] {
      #expect(try wireValue(messages) == normalized(try decode(JSONValue.self, timeline)))
    }
    if let ids = expected["uiMessageIds"] as? [String] { #expect(messages.map(\.id) == ids) }
    if let activeID = expected["activeAssistantId"] as? String {
      #expect(messages.first { $0.id == assistantID }?.wireID == activeID)
    }
    if let expectedRecovery = expected["recoveryRequired"] as? Bool {
      #expect(recoveryRequired == expectedRecovery)
    }
    if let processing = expected["isProcessing"] as? Bool { #expect(isProcessing == processing) }
    if let roundTrip = expected["roundTripMessages"] {
      let body = try #require(try adapter.snapshot(messages: messages, context: context))
      let snapshot = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
      #expect(
        try normalized(decode(JSONValue.self, snapshot["messages"]))
          == normalized(decode(JSONValue.self, roundTrip)))
    }
  }

  /// 规范化 session 名称后继续接受原请求，但换运行、换作用域和取消均拒绝旧写入及保存。
  @Test func runOwnershipAndSnapshotBoundary() throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "local-session")
    var messages = [localMessage()]
    let old = adapter.beginRun(runID: "run-one", assistantUIID: "local", messages: &messages)
    #expect(
      try adapter.apply(
        eventName: "start",
        data: Data(#"{"session_id":"server-session","assistant_message_id":"wire"}"#.utf8),
        context: old, messages: &messages) == .applied)
    #expect(adapter.isCurrent(old))
    #expect(adapter.sessionID == "server-session")
    #expect(messages[0].id == "local")
    #expect(messages[0].wireID == "wire")
    let fresh = adapter.beginRun(runID: "run-two", assistantUIID: "local", messages: &messages)
    #expect(!adapter.isCurrent(old))
    #expect(try adapter.snapshot(messages: messages, context: old) == nil)
    let wrongScope = AgentConversationRunContext(
      scopeID: "other", runID: fresh.runID, sessionID: fresh.sessionID,
      assistantUIID: fresh.assistantUIID)
    #expect(!adapter.isCurrent(wrongScope))
    adapter.invalidate(sessionID: "next-session")
    #expect(try adapter.snapshot(messages: messages, context: fresh) == nil)
    #expect(
      try adapter.apply(
        eventName: "start", data: Data(#"{"session_id":"late"}"#.utf8), context: fresh,
        messages: &messages) == .ignored)
    #expect(adapter.sessionID == "next-session")
  }

  /// 替换不采纳目标携带的历史元数据；空正文和空集合确实清除旧内容。
  @Test func replacementPreservesIdentityAndMetadata() throws {
    var messages = [
      try decode(
        AgentConversationMessage.self,
        [
          "id": "local", "role": "system", "createdAt": 1.25, "content": "old",
          "status": "streaming",
          "choice_selection": ["selected_label": "keep"], "steering_message_id": "steering",
          "thinking": true, "thinking_started_at": 1.5, "thinking_elapsed_ms": 2.5,
        ])
    ]
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    let context = adapter.beginRun(assistantUIID: "local", messages: &messages)
    let event = Data(
      #"{"type":"message_update","target_message":{"id":"local","role":"user","createdAt":999,"content":"","tools":[],"segments":[],"attachments":[],"choices":[],"status":"done","choice_selection":null,"steering_message_id":"wrong"}}"#
        .utf8)
    #expect(
      try adapter.apply(eventName: "message", data: event, context: context, messages: &messages)
        == .applied)
    #expect(messages[0].role == "system")
    #expect(messages[0].createdAt == 1.25)
    #expect(messages[0].choiceSelection == .object(["selected_label": .string("keep")]))
    #expect(messages[0].steeringMessageID == "steering")
    #expect(messages[0].segments.isEmpty)
    #expect(messages[0].content.isEmpty)
    #expect(messages[0].thinkingElapsedMs == 2.5)
  }

  /// 后端非数组 segments 使用兼容重建；空工具正文不得使片段下标移位。
  @Test func replacementLegacySegmentsAndEmptyTools() throws {
    var messages = [localMessage()]
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    let context = adapter.beginRun(assistantUIID: "local", messages: &messages)
    let event = Data(
      #"{"type":"message_update","target_message":{"id":"local","content":"new","tools":[{"id":"a","message":""},{"id":"b","message":"B"}],"segments":{},"attachments":[],"choices":[],"status":"done"}}"#
        .utf8)
    #expect(
      try adapter.apply(eventName: "message", data: event, context: context, messages: &messages)
        == .applied)
    #expect(messages[0].tools.count == 2)
    #expect(messages[0].segments.map(\.kind) == [.tool(0), .tool(1), .text("new")])
  }

  /// 非法历史不能静默变成空会话；合法空历史无需伪造消息。
  @Test func historyFailureIsNotEmptyHistory() throws {
    let empty = try JSONDecoder().decode(
      AgentConversationHistory.self,
      from: Data(#"{"session_id":"session","messages":[],"is_processing":false}"#.utf8))
    #expect(empty.messages.isEmpty)
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(
        AgentConversationHistory.self,
        from: Data(
          #"{"session_id":"session","messages":[{"id":"broken","role":"assistant","createdAt":"bad"}],"is_processing":false}"#
            .utf8))
    }
  }

  /// 路由只接受真实 wire ID，绑定后不能再使用 UI ID 猜测服务端目标。
  @Test func wireRoutingAndProtectedSnapshot() throws {
    var messages = [localMessage()]
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    let context = adapter.beginRun(assistantUIID: "local", messages: &messages)
    _ = try adapter.apply(
      eventName: "start",
      data: Data(#"{"session_id":"session","assistant_message_id":"wire"}"#.utf8), context: context,
      messages: &messages)
    #expect(
      adapter.messageIndex(assistantWireID: "wire", context: context, messages: messages) == 0)
    #expect(
      adapter.messageIndex(assistantWireID: "local", context: context, messages: messages) == nil)
    #expect(adapter.messageIndex(assistantWireID: nil, context: context, messages: messages) == 0)
    messages[0].isProtected = true
    let body = try #require(try adapter.snapshot(messages: messages, context: context))
    let snapshot = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect((snapshot["messages"] as? [Any])?.isEmpty == true)
  }

  /// 处理中空历史保留同会话消息，完成后的空历史才清除；恢复策略本身没有网络写入。
  @Test func processingEmptyHistoryPreservesLocalMessages() throws {
    let processing = try JSONDecoder().decode(
      AgentConversationHistory.self,
      from: Data(#"{"session_id":"session","messages":[],"is_processing":true}"#.utf8))
    let local = [localMessage()]
    #expect(AgentConversationAdapter.restoredMessages(from: processing, preserving: local) == local)
    let completed = try JSONDecoder().decode(
      AgentConversationHistory.self,
      from: Data(#"{"session_id":"session","messages":[],"is_processing":false}"#.utf8))
    #expect(AgentConversationAdapter.restoredMessages(from: completed, preserving: local).isEmpty)
    #expect(AgentConversationAdapter.restoredMessages(from: processing, preserving: []).isEmpty)
  }

  /// 传统 SSE 完成哨兵属于运输层，不会触发恢复错误或更改正文。
  @Test func transportDoneSentinelDoesNotMutateMessages() throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    var messages = [localMessage()]
    let context = adapter.beginRun(assistantUIID: "local", messages: &messages)
    let original = messages
    #expect(
      try adapter.apply(
        eventName: "message", data: Data("[DONE]".utf8), context: context, messages: &messages)
        == .ignored)
    #expect(messages == original)
  }

  /// 同会话重读和轮询沿用已绑定行身份，同时采用后端正文与原时间。
  @Test func restoredHistoryKeepsStableUIIdentity() throws {
    var local = localMessage()
    local.wireID = "wire"
    let history = try JSONDecoder().decode(
      AgentConversationHistory.self,
      from: Data(
        #"{"session_id":"session","messages":[{"id":"wire","role":"assistant","createdAt":100.25,"content":"server","status":"done","tools":[],"segments":[],"attachments":[],"choices":[]}],"is_processing":false}"#
          .utf8))
    let restored = AgentConversationAdapter.restoredMessages(from: history, preserving: [local])
    #expect(restored[0].id == "local")
    #expect(restored[0].wireID == "wire")
    #expect(restored[0].content == "server")
    #expect(restored[0].createdAt == 100.25)
    #expect(restored[0].segments.isEmpty)
  }

  /// 创建带稳定本地身份的流占位消息。
  private func localMessage() -> AgentConversationMessage {
    AgentConversationMessage(
      id: "local", isUser: false, content: "old", tools: [], segments: [.text("old")],
      attachments: [], choices: [], isProtected: false, createdAt: 12.25, status: "streaming")
  }

  /// 从共享 JSON 对象读取真正的生产 Codable 类型。
  private func decode<T: Decodable>(_ type: T.Type, _ value: Any?) throws -> T {
    try JSONDecoder().decode(
      type,
      from: JSONSerialization.data(withJSONObject: #require(value), options: [.fragmentsAllowed]))
  }

  /// 编码后与黄金预期逐字段比较，不从生产模型生成预期结果。
  private func wireValue(_ messages: [AgentConversationMessage]) throws -> JSONValue {
    normalized(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(messages)))
  }

  /// 可空对象字段省略等价于服务端 exclude_none，空字符串、空数组及数值不做归一化。
  private func normalized(_ value: JSONValue) -> JSONValue {
    switch value {
    case .object(let object):
      return .object(object.filter { $0.value != .null }.mapValues(normalized))
    case .array(let values): return .array(values.map(normalized))
    default: return value
    }
  }
}
