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

  /// ACK 的 start 仅确认控制通道，后续显式终态无需普通助手行且不影响主流与历史。
  @Test(arguments: ["done", "error"])
  func explicitAcknowledgementStartClosesWithoutOrdinaryAssistant(_ type: String) throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    var messages: [AgentConversationMessage] = []
    let main = try seedAcknowledgementMain(adapter: &adapter, messages: &messages)
    let original = messages
    let ack = adapter.registerRequest(
      runID: "ack", assistantUIID: "ack-ui", messages: &messages)
    let started = try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "ack-wire"],
      adapter: &adapter, request: ack, messages: &messages, header: "StEeRiNg")
    #expect(started == .applied)
    #expect(messages == original)
    let result = try apply(
      ["type": type, "assistant_message_id": "ack-wire", "message": "合成控制结果"],
      adapter: &adapter, request: ack, messages: &messages)
    #expect(result == (type == "done" ? .applied : .feedback("合成控制结果", isError: true)))
    #expect(!adapter.isRequestOpen(ack))
    #expect(adapter.isRequestOpen(main))
    #expect(messages == original)
    #expect(!messages.contains { $0.id == "ack-ui" || $0.wireID == "ack-wire" })
    try assertMainContinuesAfterAcknowledgement(
      adapter: &adapter, main: main, messages: &messages, history: original[0])
  }

  /// 首帧直接显式 ACK 终态只结束控制请求，不借不存在的助手身份制造气泡。
  @Test(arguments: ["done", "error"])
  func directPendingExplicitAcknowledgementClosesOnlyControlRequest(_ type: String) throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    var messages: [AgentConversationMessage] = []
    let main = try seedAcknowledgementMain(adapter: &adapter, messages: &messages)
    let original = messages
    let ack = adapter.registerRequest(
      runID: "ack", assistantUIID: "ack-ui", messages: &messages)
    let result = try apply(
      ["type": type, "assistant_message_id": "ack-wire", "message": "合成控制结果"],
      adapter: &adapter, request: ack, messages: &messages, header: "steering")
    #expect(result == (type == "done" ? .applied : .feedback("合成控制结果", isError: true)))
    #expect(!adapter.isRequestOpen(ack))
    #expect(adapter.isRequestOpen(main))
    #expect(messages == original)
    #expect(!messages.contains { $0.id == "ack-ui" || $0.wireID == "ack-wire" })
    try assertMainContinuesAfterAcknowledgement(
      adapter: &adapter, main: main, messages: &messages, history: original[0])
  }

  /// pending 已有普通助手不能假冒直接 ACK，外来 steering 终态拒绝后仍可消费自有后续。
  @Test(arguments: ["done", "error"])
  func pendingInitialAssistantRejectsForeignSteeringTerminal(_ type: String) throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    var messages: [AgentConversationMessage] = []
    let parallel = try seedAcknowledgementMain(adapter: &adapter, messages: &messages)
    var initial = localMessage()
    initial.wireID = "own-wire"
    initial.tools = [
      try decode(
        AgentConversationTool.self,
        ["id": "owned-tool", "message": "运行工具", "tool_name": "search", "status": "running"])
    ]
    messages.append(initial)
    let pending = adapter.registerRequest(
      runID: "pending", assistantUIID: initial.id, messages: &messages)
    let original = messages
    let result = try apply(
      ["type": type, "assistant_message_id": "main-wire", "message": "外来终态"],
      adapter: &adapter, request: pending, messages: &messages, header: "steering")
    #expect(result == .recoveryRequired)
    #expect(messages == original)
    #expect(adapter.isRequestOpen(pending))
    #expect(adapter.isRequestOpen(parallel))
    #expect(adapter.requests[pending.runID]?.channel == "pending")
    #expect(adapter.requests[pending.runID]?.ownedAssistantIDs.isEmpty == true)
    _ = try apply(
      ["type": "delta", "assistant_message_id": "own-wire", "content": "继续"],
      adapter: &adapter, request: pending, messages: &messages)
    let owned = try #require(messages.first { $0.id == initial.id })
    #expect(owned.content == "old继续")
    #expect(owned.tools.count == 1)
    #expect(owned.tools.first?.status == "running")
    #expect(Array(messages.prefix(2)) == Array(original.prefix(2)))
    _ = try apply(
      ["type": "done", "assistant_message_id": "own-wire"],
      adapter: &adapter, request: pending, messages: &messages)
    #expect(!adapter.isRequestOpen(pending))
    #expect(adapter.isRequestOpen(parallel))
    #expect(messages.last?.status == "done")
    #expect(messages.last?.tools.first?.status == "error")
    #expect(Array(messages.prefix(2)) == Array(original.prefix(2)))
  }

  /// 显式空正文终态仍认领初始助手并收口展示；已有正文、已结束工具与其他请求保持原样。
  @Test(
    arguments: ["absent", "empty-message", "blank-message", "empty-content", "blank-content"],
    ["streaming", "done", "error"])
  func explicitDoneWithoutBodyClosesPreexistingAssistant(_ variant: String, _ status: String)
    throws
  {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    var messages: [AgentConversationMessage] = []
    let parallel = try seedAcknowledgementMain(adapter: &adapter, messages: &messages)
    var initial = localMessage()
    initial.wireID = "own-wire"
    initial.status = status
    initial.thinking = true
    initial.tools = [
      .init(
        id: "structured", toolName: "search", message: "结构化运行", structured: true, status: "running"),
      .init(id: "legacy", toolName: nil, message: "传统运行", structured: false, status: "running"),
      .init(id: "complete", toolName: "search", message: "已完成", structured: true, status: "done"),
      .init(id: "failed", toolName: nil, message: "已失败", structured: false, status: "error"),
    ]
    messages.append(initial)
    let pending = adapter.registerRequest(
      runID: "pending", assistantUIID: initial.id, messages: &messages)
    #expect(adapter.requests[pending.runID]?.ownedAssistantIDs.isEmpty == true)
    #expect(adapter.requests[pending.runID]?.channel == "pending")
    let original = messages
    var event = emptyDoneEvent(variant)
    event["assistant_message_id"] = "own-wire"
    let result = try apply(event, adapter: &adapter, request: pending, messages: &messages)
    #expect(result == .applied)
    #expect(!adapter.isRequestOpen(pending))
    #expect(adapter.isRequestOpen(parallel))
    #expect(Array(messages.prefix(2)) == Array(original.prefix(2)))
    let current = try #require(messages.last)
    #expect(current.id == initial.id)
    #expect(current.wireID == "own-wire")
    #expect(current.content == initial.content)
    #expect(current.segments == initial.segments)
    #expect(current.status == (status == "streaming" ? "done" : status))
    #expect(current.thinking == false)
    #expect(current.tools.map(\.status) == ["error", "done", "done", "error"])
    #expect(current.tools.map(\.message) == initial.tools.map(\.message))
    let completed = messages
    #expect(adapter.finishRequest(context: pending, messages: &messages) == .ignored)
    #expect(messages == completed)
  }

  /// 旧协议省略身份且无有效正文时只结束请求，不创建或认领普通助手占位。
  @Test(arguments: ["absent", "empty-message", "blank-message", "empty-content", "blank-content"])
  func emptyDoneWithoutIdentityKeepsPlaceholderAbsent(_ variant: String) throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    var messages: [AgentConversationMessage] = []
    let pending = adapter.registerRequest(
      runID: "pending", assistantUIID: "unused", messages: &messages)
    let result = try apply(
      emptyDoneEvent(variant), adapter: &adapter, request: pending, messages: &messages)
    #expect(result == .applied)
    #expect(!adapter.isRequestOpen(pending))
    #expect(messages.isEmpty)
    #expect(adapter.requests[pending.runID]?.ownedAssistantIDs.isEmpty == true)
  }

  /// 构造两种正文键的缺省、空串与空白原始事件，不预先替生产归约器归一化正文。
  private func emptyDoneEvent(_ variant: String) -> [String: Any] {
    var event: [String: Any] = ["type": "done"]
    if variant.hasSuffix("message") {
      event["message"] = variant.hasPrefix("empty") ? "" : " \t\n "
    } else if variant.hasSuffix("content") {
      event["content"] = variant.hasPrefix("empty") ? "" : " \t\n "
    }
    return event
  }

  /// 普通请求即使 UI 身份相同也不能把用户行当作助手终态目标，拒绝不提交通道或归属。
  @Test(arguments: ["done", "error"])
  func ordinaryExplicitTerminalRequiresAssistantRole(_ type: String) throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    let user = try decode(
      AgentConversationMessage.self,
      ["id": "user", "role": "user", "createdAt": 1, "content": "用户输入"])
    var messages = [user]
    let pending = adapter.registerRequest(
      runID: "main", assistantUIID: user.id, messages: &messages)
    let result = try apply(
      ["type": type, "assistant_message_id": "user", "message": "错误目标"],
      adapter: &adapter, request: pending, messages: &messages)
    #expect(result == .recoveryRequired)
    #expect(messages == [user])
    #expect(adapter.isRequestOpen(pending))
    #expect(adapter.requests[pending.runID]?.channel == "pending")
    #expect(adapter.requests[pending.runID]?.ownedAssistantIDs.isEmpty == true)
  }

  /// 建立独立历史与真实主流，控制请求的任何终态都不应修改这两份消息。
  private func seedAcknowledgementMain(
    adapter: inout AgentConversationAdapter, messages: inout [AgentConversationMessage]
  ) throws -> AgentConversationRunContext {
    messages.append(
      try decode(
        AgentConversationMessage.self,
        ["id": "history", "role": "assistant", "createdAt": 1, "content": "独立历史"]))
    let main = adapter.registerRequest(
      runID: "main", assistantUIID: "main-ui", messages: &messages)
    _ = try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "main-wire"],
      adapter: &adapter, request: main, messages: &messages)
    _ = try apply(
      ["type": "delta", "assistant_message_id": "main-wire", "content": "主文"],
      adapter: &adapter, request: main, messages: &messages)
    return main
  }

  /// 验证 ACK 完成后主流仍能使用自己的精确 wire ID 继续并正常结束，历史保持原样。
  private func assertMainContinuesAfterAcknowledgement(
    adapter: inout AgentConversationAdapter, main: AgentConversationRunContext,
    messages: inout [AgentConversationMessage], history: AgentConversationMessage
  ) throws {
    _ = try apply(
      ["type": "delta", "assistant_message_id": "main-wire", "content": "继续"],
      adapter: &adapter, request: main, messages: &messages)
    #expect(messages.first { $0.id == "main-ui" }?.content == "主文继续")
    #expect(messages[0] == history)
    _ = try apply(
      ["type": "done", "assistant_message_id": "main-wire"],
      adapter: &adapter, request: main, messages: &messages)
    #expect(!adapter.isRequestOpen(main))
    #expect(messages.first { $0.id == "main-ui" }?.status == "done")
    #expect(messages[0] == history)
  }

  /// 对真实生产入口投递完整对象，控制头独立于事件内容，保留归约结果供断言。
  private func apply(
    _ value: [String: Any], adapter: inout AgentConversationAdapter,
    request: AgentConversationRunContext, messages: inout [AgentConversationMessage],
    header: String? = nil
  ) throws -> AgentConversationApplyResult {
    try adapter.apply(
      eventName: "message", data: JSONSerialization.data(withJSONObject: value),
      controlHeader: header, context: request, messages: &messages)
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
