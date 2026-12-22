import Foundation
import Testing

@testable import MoviePilotCore

/// 已知坏帧应在任何消息修改前失败，不能静默默认或留下半次 steering 更新。
@Suite("Agent 事件原子校验")
struct AgentConversationEventValidationTests {
  /// 每个坏帧分别作用于空状态及已有活动助手，确认既不创建假消息也不修改旧消息。
  @Test(arguments: [
    "delta-number", "delta-null", "delta-missing", "delta-bad-alias", "tool-status", "tool-message",
    "tool-empty-id", "thinking-negative", "thinking-boolean", "thinking-status",
    "thinking-missing-status",
    "start-missing-session", "start-bad-session", "attachment-negative", "attachment-boolean-size",
    "attachment-digest",
    "attachment-missing", "choice-bad-prompt", "choice-empty-button", "replacement-bad-content",
    "replacement-bad-tool",
    "steering-bad-created-at", "steering-bad-attachment", "steering-wrong-role",
    "protected-bad-content", "done-bad-content",
    "error-bad-message", "wrong-type", "unknown-known-field", "tool-blank-id", "choice-blank-id",
    "replacement-blank-id", "replacement-blank-tool-id", "replacement-blank-choice-id",
    "replacement-blank-selection-id", "steering-blank-message-id", "steering-blank-continuation-id",
    "steering-blank-display-id", "steering-blank-steering-id",
  ])
  func malformedKnownEventDoesNotMutateMessages(_ variant: String) throws {
    for populated in [false, true] {
      var adapter = AgentConversationAdapter(
        scopeID: "scope", sessionID: "session", clock: { 1000 })
      adapter.setProtectedPresentationActive(true)
      var messages: [AgentConversationMessage] = populated ? [activeAssistant()] : []
      let request = adapter.registerRequest(runID: "main", assistantUIID: "a", messages: &messages)
      let original = messages
      let frame = try badFrame(variant)
      #expect(throws: (any Error).self) {
        try adapter.apply(
          eventName: "message", data: data(frame), context: request, messages: &messages)
      }
      #expect(messages == original)
      #expect(adapter.isRequestOpen(request))
      #expect(adapter.protectedDeliveries.isEmpty)
    }
  }

  /// 旧协议显式兼容项继续有效，未知事件不校验其未来字段或创建消息。
  @Test func documentedLegacyAliasesAndUnknownEventAreAccepted() throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session", clock: { 1000 })
    var messages: [AgentConversationMessage] = []
    let request = adapter.registerRequest(runID: "main", assistantUIID: "a", messages: &messages)
    _ = try adapter.apply(
      eventName: "delta", data: data(["delta": "old-"]), context: request, messages: &messages)
    _ = try adapter.apply(
      eventName: "message", data: data(["type": "delta", "text": "alias"]), context: request,
      messages: &messages)
    _ = try adapter.apply(
      eventName: "tool", data: data(["id": "old-tool", "message": "old-tool", "status": "done"]),
      context: request, messages: &messages)
    _ = try adapter.apply(
      eventName: "attachment", data: data(["kind": "file", "url": "file-url"]), context: request,
      messages: &messages)
    _ = try adapter.apply(
      eventName: "choice", data: data(["id": "choice", "button_rows": []]), context: request,
      messages: &messages)
    let original = messages
    #expect(
      try adapter.apply(
        eventName: "message",
        data: data(["type": "future-event", "assistant_message_id": false, "content": [1, 2]]),
        context: request, messages: &messages) == .ignored)
    #expect(messages == original)
    #expect(messages[0].content == "old-alias")
    #expect(messages[0].tools[0].status == "done")
    #expect(messages[0].attachments[0].url == "file-url")
    #expect(messages[0].choices[0].id == "choice")
  }

  /// named protected 的坏内容也必须在内存展示区发生任何变化前拒绝。
  @Test func malformedNamedProtectedFrameCannotCreateDelivery() throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    adapter.setProtectedPresentationActive(true)
    var messages: [AgentConversationMessage] = []
    let request = adapter.registerRequest(runID: "main", assistantUIID: "a", messages: &messages)
    #expect(throws: (any Error).self) {
      try adapter.apply(
        eventName: "interaction-protected", data: data(["content": 123]), context: request,
        messages: &messages)
    }
    #expect(messages.isEmpty)
    #expect(adapter.protectedDeliveries.isEmpty)
  }

  /// 坏帧独立列举，不通过生产实现生成反例或期待输出。
  private func badFrame(_ variant: String) throws -> [String: Any] {
    switch variant {
    case "delta-number": return ["type": "delta", "content": 123]
    case "delta-null": return ["type": "delta", "content": NSNull()]
    case "delta-missing": return ["type": "delta"]
    case "delta-bad-alias": return ["type": "delta", "content": false, "delta": "valid-fallback"]
    case "tool-status": return ["type": "tool", "tool_id": "t", "status": "not-a-state"]
    case "tool-message": return ["type": "tool", "message": false]
    case "tool-empty-id": return ["type": "tool", "tool_id": "", "status": "running"]
    case "tool-blank-id": return ["type": "tool", "tool_id": " \t\n", "status": "running"]
    case "thinking-negative": return ["type": "thinking", "status": "done", "elapsed_ms": -1]
    case "thinking-boolean": return ["type": "thinking", "status": "running", "started_at": true]
    case "thinking-status": return ["type": "thinking", "status": "error"]
    case "thinking-missing-status": return ["type": "thinking", "elapsed_ms": 1]
    case "start-missing-session": return ["type": "start", "assistant_message_id": "wire"]
    case "start-bad-session":
      return ["type": "start", "session_id": 5, "assistant_message_id": "wire"]
    case "attachment-negative":
      return ["type": "attachment", "attachment": ["kind": "file", "url": "url", "size": -1]]
    case "attachment-boolean-size":
      return ["type": "attachment", "attachment": ["kind": "file", "url": "url", "size": true]]
    case "attachment-digest":
      return [
        "type": "attachment", "attachment": ["kind": "file", "url": "url", "sha256": "wrong"],
      ]
    case "attachment-missing": return ["type": "attachment"]
    case "choice-bad-prompt": return ["type": "choice", "choice": ["id": "c", "prompt": 7]]
    case "choice-empty-button":
      return [
        "type": "choice",
        "choice": ["id": "c", "buttons": [["label": "", "callback_data": "data"]]],
      ]
    case "choice-blank-id": return ["type": "choice", "choice": ["id": " \t\n"]]
    case "replacement-blank-id":
      var target = replacement()
      target["id"] = " \t\n"
      return ["type": "message_update", "target_message": target]
    case "replacement-blank-tool-id":
      var target = replacement()
      target["tools"] = [["id": " \t\n", "message": "tool"]]
      return ["type": "message_update", "target_message": target]
    case "replacement-blank-choice-id":
      var target = replacement()
      target["choices"] = [["id": " \t\n"]]
      return ["type": "message_update", "target_message": target]
    case "replacement-blank-selection-id":
      var target = replacement()
      target["choice_selection"] = ["choice_id": " \t\n"]
      return ["type": "message_update", "target_message": target]
    case "replacement-bad-content":
      var target = replacement()
      target["content"] = 123
      return ["type": "message_update", "target_message": target]
    case "replacement-bad-tool":
      var target = replacement()
      target["tools"] = [["id": "t", "message": false]]
      return ["type": "message_update", "target_message": target]
    case "steering-bad-created-at":
      var event = steering()
      var message = try #require(event["display_message"] as? [String: Any])
      message["createdAt"] = "bad"
      event["display_message"] = message
      return event
    case "steering-bad-attachment":
      var event = steering()
      var message = try #require(event["display_message"] as? [String: Any])
      message["attachments"] = [["kind": "file", "url": ""]]
      event["display_message"] = message
      return event
    case "steering-wrong-role":
      var event = steering()
      var message = try #require(event["display_message"] as? [String: Any])
      message["role"] = "assistant"
      event["display_message"] = message
      return event
    case "steering-blank-message-id":
      var event = steering()
      event["message_id"] = " \t\n"
      return event
    case "steering-blank-continuation-id":
      var event = steering()
      event["continuation_message_id"] = " \t\n"
      return event
    case "steering-blank-display-id":
      var event = steering()
      var message = try #require(event["display_message"] as? [String: Any])
      message["id"] = " \t\n"
      event["display_message"] = message
      return event
    case "steering-blank-steering-id":
      var event = steering()
      var message = try #require(event["display_message"] as? [String: Any])
      message["steering_message_id"] = " \t\n"
      event["display_message"] = message
      return event
    case "protected-bad-content": return ["type": "interaction-protected", "content": 123]
    case "done-bad-content": return ["type": "done", "content": false]
    case "error-bad-message": return ["type": "error", "message": false]
    case "wrong-type": return ["type": 123, "content": "text"]
    default: return ["type": "delta", "content": "text", "unrecognized": true]
    }
  }

  /// 含活动工具和思考状态的助手，可检测任何部分状态推进。
  private func activeAssistant() -> AgentConversationMessage {
    var message = AgentConversationMessage(
      id: "a", isUser: false, content: "old",
      tools: [
        .init(id: "t", toolName: "search", message: "tool", structured: true, status: "running")
      ], segments: [.text("old"), .tool(0)], attachments: [], choices: [], isProtected: false,
      createdAt: 1, status: "streaming")
    message.thinking = true
    return message
  }

  /// 完整替换默认值独立符合服务端合同，仅按测试变体破坏指定字段。
  private func replacement() -> [String: Any] {
    [
      "id": "a", "content": "new", "status": "done", "tools": [], "attachments": [], "choices": [],
      "segments": [],
    ]
  }

  /// 合法 applied 事件供坏嵌套消息变体使用，旧助手必须仍保持 streaming。
  private func steering() -> [String: Any] {
    [
      "type": "steering", "status": "applied", "message_id": "stable", "assistant_message_id": "a",
      "continuation_message_id": "after",
      "display_message": ["id": "user", "role": "user", "createdAt": 500, "content": "input"],
    ]
  }

  /// 通过真实 JSON 字节边界执行生产校验。
  private func data(_ value: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: value)
  }
}
