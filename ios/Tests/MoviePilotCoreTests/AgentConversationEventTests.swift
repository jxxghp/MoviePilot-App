import Foundation
import Testing

@testable import MoviePilotCore

/// 真实生产事件归约的时序、请求归属和保护内存边界。
@Suite("Agent 完整事件归约")
struct AgentConversationEventTests {
  /// 工具穿插正文后保持时间线；完成先到也可展示，重复 running 不得复活终态。
  @Test func textToolsThinkingAndTerminalOrder() throws {
    var adapter = makeAdapter()
    var messages: [AgentConversationMessage] = []
    let request = adapter.registerRequest(runID: "r", assistantUIID: "local", messages: &messages)
    try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "wire"], adapter: &adapter,
      request: request,
      messages: &messages)
    try apply(
      ["type": "thinking", "status": "running", "started_at": 90], adapter: &adapter,
      request: request, messages: &messages)
    #expect(messages[0].thinkingStartedAt == 90)
    #expect(messages[0].thinking == true)
    try apply(
      ["type": "delta", "content": "前文"], adapter: &adapter, request: request, messages: &messages)
    try apply(
      [
        "type": "tool", "tool_id": "t", "tool_name": "search", "message": "=> 查询", "status": "done",
      ], adapter: &adapter, request: request, messages: &messages)
    try apply(
      ["type": "tool", "tool_id": "t", "status": "running"], adapter: &adapter, request: request,
      messages: &messages)
    try apply(
      ["type": "delta", "content": "后文"], adapter: &adapter, request: request, messages: &messages)
    try apply(
      ["type": "thinking", "status": "done", "elapsed_ms": 32.5], adapter: &adapter,
      request: request, messages: &messages)
    try apply(["type": "done"], adapter: &adapter, request: request, messages: &messages)
    #expect(messages[0].createdAt == 1000)
    #expect(messages[0].content == "前文后文")
    #expect(messages[0].segments.map(\.kind) == [.text("前文"), .tool(0), .text("后文")])
    #expect(messages[0].tools[0].status == "done")
    #expect(messages[0].tools[0].message == "查询")
    #expect(messages[0].thinking == false)
    #expect(messages[0].thinkingElapsedMs == 32.5)
    #expect(messages[0].status == "done")
    #expect(!adapter.hasOpenRequests)
  }

  /// 两条主流可交错收尾，旧流终态不能修改新流的工具和忙碌状态。
  @Test func simultaneousMainFallbackKeepsBothRuns() throws {
    var adapter = makeAdapter()
    var messages: [AgentConversationMessage] = []
    let old = adapter.registerRequest(runID: "old", assistantUIID: "a", messages: &messages)
    try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "a-wire"],
      adapter: &adapter, request: old,
      messages: &messages)
    let fresh = adapter.registerRequest(runID: "new", assistantUIID: "b", messages: &messages)
    try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "b-wire"],
      adapter: &adapter, request: fresh,
      messages: &messages)
    try apply(
      ["type": "tool", "tool_id": "same", "status": "running", "assistant_message_id": "b-wire"],
      adapter: &adapter, request: fresh, messages: &messages)
    try apply(
      ["type": "delta", "content": "旧流尾部"], adapter: &adapter, request: old, messages: &messages)
    try apply(["type": "done"], adapter: &adapter, request: old, messages: &messages)
    #expect(adapter.isRequestOpen(fresh))
    #expect(adapter.hasOpenRequests)
    #expect(messages[1].tools[0].status == "running")
    try apply(
      ["type": "delta", "content": "新流"], adapter: &adapter, request: fresh, messages: &messages)
    try apply(["type": "done"], adapter: &adapter, request: fresh, messages: &messages)
    #expect(messages.map(\.content) == ["旧流尾部", "新流"])
    #expect(messages[1].tools[0].status == "error")
  }

  /// ACK 头是分类依据，queued 和 done 全部消费，主流仍开放且不生成额外助手。
  @Test func steeringAckConsumesStableIdentityAndPreservesMain() throws {
    var adapter = makeAdapter()
    var messages = [user("pending", content: "补充")]
    let main = adapter.registerRequest(
      runID: "main", assistantUIID: "assistant", messages: &messages)
    try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "wire"], adapter: &adapter,
      request: main,
      messages: &messages)
    let ack = adapter.registerRequest(
      runID: "ack", assistantUIID: "ack-assistant", userUIID: "pending", messages: &messages)
    for frame: [String: Any] in [
      ["type": "start", "session_id": "session"],
      ["type": "steering", "status": "queued", "message_id": "stable", "content": "补充"],
      ["type": "done"],
    ] {
      _ = try adapter.apply(
        eventName: "message", data: data(frame), controlHeader: "steering", context: ack,
        messages: &messages)
    }
    #expect(adapter.isRequestOpen(main))
    #expect(!adapter.isRequestOpen(ack))
    #expect(messages.filter { !$0.isUser }.count == 1)
    #expect(messages[0].steeringMessageID == "stable")
    try apply(
      ["type": "delta", "content": "继续"], adapter: &adapter, request: main, messages: &messages)
    #expect(messages[1].content == "继续")
  }

  /// applied 前后均可收到 ACK：本地回显只占一行，后续正文和迟到工具各归原段。
  @Test(arguments: [true, false])
  func steeringBoundaryMergesEchoAndKeepsLateTool(ackFirst: Bool) throws {
    var adapter = makeAdapter()
    var messages = [user("initial", content: "补充")]
    let main = adapter.registerRequest(
      runID: "main", assistantUIID: "a", userUIID: "initial", messages: &messages)
    try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "a-wire"],
      adapter: &adapter, request: main,
      messages: &messages)
    try apply(
      ["type": "tool", "tool_id": "same", "tool_name": "search", "status": "running"],
      adapter: &adapter, request: main, messages: &messages)
    messages.append(user("pending", content: "补充"))
    let ack = adapter.registerRequest(
      runID: "ack", assistantUIID: "ack-a", userUIID: "pending", messages: &messages)
    let queued: [String: Any] = [
      "type": "steering", "status": "queued", "message_id": "stable", "content": "补充",
    ]
    if ackFirst {
      _ = try adapter.apply(
        eventName: "message", data: data(queued), controlHeader: "steering", context: ack,
        messages: &messages)
    }
    try apply(steering(), adapter: &adapter, request: main, messages: &messages)
    if !ackFirst {
      _ = try adapter.apply(
        eventName: "message", data: data(queued), controlHeader: "steering", context: ack,
        messages: &messages)
    }
    try apply(
      ["type": "tool", "tool_id": "same", "status": "done"], adapter: &adapter, request: main,
      messages: &messages)
    try apply(
      ["type": "delta", "content": "后文", "assistant_message_id": "after"], adapter: &adapter,
      request: main, messages: &messages)
    try apply(["type": "done"], adapter: &adapter, request: main, messages: &messages)
    #expect(messages.map(\.wireID) == ["initial", "a-wire", "server-user", "after"])
    #expect(messages.map(\.id) == ["initial", "a", "pending", "after"])
    #expect(messages[1].tools[0].status == "done")
    #expect(messages[3].tools.isEmpty)
    #expect(messages[3].content == "后文")
    #expect(messages[3].createdAt == 1000)
    #expect(messages[2].steeringMessageID == "stable")
  }

  /// 历史与不同助手可使用相同 tool ID，显式助手 ID 的归属优先。
  @Test func explicitToolOwnerNeverUsesHistoricalFirstMatch() throws {
    var adapter = makeAdapter()
    var messages = [assistant("history", toolID: "same", status: "running")]
    let main = adapter.registerRequest(runID: "main", assistantUIID: "a", messages: &messages)
    try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "a-wire"],
      adapter: &adapter, request: main,
      messages: &messages)
    try apply(
      ["type": "tool", "tool_id": "same", "status": "done", "assistant_message_id": "a-wire"],
      adapter: &adapter, request: main, messages: &messages)
    #expect(messages[0].tools[0].status == "running")
    #expect(messages[1].tools[0].status == "done")
    #expect(
      try adapter.apply(
        eventName: "message",
        data: data(["type": "delta", "assistant_message_id": "history", "content": "wrong"]),
        context: main, messages: &messages) == .recoveryRequired)
    #expect(messages[0].content.isEmpty)
  }

  /// 命名保护帧不需要助手 ID，混合正文不丢失，离页后新旧秘密均不得回显。
  @Test func protectedIsIndependentAndRevokedOnExit() throws {
    var adapter = makeAdapter()
    adapter.setProtectedPresentationActive(true)
    var messages: [AgentConversationMessage] = []
    let main = adapter.registerRequest(runID: "main", assistantUIID: "a", messages: &messages)
    try apply(
      ["type": "delta", "content": "普通前文"], adapter: &adapter, request: main, messages: &messages)
    _ = try adapter.apply(
      eventName: "interaction-protected", data: data(["content": "secret-one"]), context: main,
      messages: &messages)
    try apply(
      ["type": "delta", "content": "普通后文"], adapter: &adapter, request: main, messages: &messages)
    #expect(adapter.protectedDeliveries.map(\.content) == ["secret-one"])
    let snapshot = try #require(try adapter.snapshot(messages: messages, context: main))
    #expect(!String(decoding: snapshot, as: UTF8.self).contains("secret-one"))
    #expect(messages[0].content == "普通前文普通后文")
    #expect(messages[0].isProtected == false)
    adapter.setProtectedPresentationActive(false)
    adapter.setProtectedPresentationActive(true)
    try apply(
      ["type": "interaction-protected", "content": "secret-late"], adapter: &adapter, request: main,
      messages: &messages)
    #expect(adapter.protectedDeliveries.isEmpty)
    try apply(
      ["type": "delta", "content": "继续普通"], adapter: &adapter, request: main, messages: &messages)
    #expect(messages[0].content.hasSuffix("继续普通"))
    let fresh = adapter.registerRequest(runID: "fresh", assistantUIID: "b", messages: &messages)
    try apply(
      ["type": "interaction-protected", "content": "secret-fresh"], adapter: &adapter,
      request: fresh, messages: &messages)
    #expect(adapter.protectedDeliveries.map(\.content) == ["secret-fresh"])
  }

  /// 意外 EOF 是失败，明确终态是成功；坏 JSON 与未知事件不会创建假助手。
  @Test func malformedHeartbeatUnknownEOFAndDone() throws {
    var adapter = makeAdapter()
    var messages: [AgentConversationMessage] = []
    let main = adapter.registerRequest(runID: "main", assistantUIID: "a", messages: &messages)
    try apply(["type": "ping"], adapter: &adapter, request: main, messages: &messages)
    try apply(
      ["type": "future-event", "content": "ignored"], adapter: &adapter, request: main,
      messages: &messages)
    #expect(messages.isEmpty)
    #expect(throws: (any Error).self) {
      try adapter.apply(
        eventName: "message", data: Data("{".utf8), context: main, messages: &messages)
    }
    #expect(adapter.isRequestOpen(main))
    try apply(
      ["type": "delta", "content": "partial"], adapter: &adapter, request: main, messages: &messages
    )
    #expect(
      adapter.finishRequest(context: main, messages: &messages)
        == .feedback("智能助手连接中断，请重新打开会话记录。", isError: true))
    #expect(messages[0].status == "error")
    let fresh = adapter.registerRequest(runID: "new", assistantUIID: "b", messages: &messages)
    try apply(
      ["type": "delta", "content": "complete"], adapter: &adapter, request: fresh,
      messages: &messages)
    _ = try adapter.apply(
      eventName: "message", data: Data("[DONE]".utf8), context: fresh, messages: &messages)
    #expect(!adapter.isRequestOpen(fresh))
    #expect(messages[1].status == "done")
    #expect(adapter.finishRequest(context: fresh, messages: &messages) == .ignored)
  }

  /// 取消后即使复用相同显式运行名，旧上下文也不能更新新请求。
  @Test func registrationGenerationRejectsSameIDReuse() throws {
    var adapter = makeAdapter()
    var messages: [AgentConversationMessage] = []
    let old = adapter.registerRequest(runID: "same", assistantUIID: "a", messages: &messages)
    adapter.invalidate()
    let fresh = adapter.registerRequest(runID: "same", assistantUIID: "a", messages: &messages)
    #expect(!adapter.isCurrent(old))
    #expect(adapter.isCurrent(fresh))
    #expect(
      try adapter.apply(
        eventName: "message", data: data(["type": "delta", "content": "late"]), context: old,
        messages: &messages) == .ignored)
    #expect(messages.isEmpty)
  }

  /// 同名请求替换必须退役原流拥有的展示，独立并行流及历史工具保持原状态。
  @Test func replacingRegisteredRunRetiresOnlyItsOwnedDisplay() throws {
    var adapter = makeAdapter()
    var messages = [assistant("history", toolID: "historical", status: "running")]
    let old = adapter.registerRequest(runID: "same", assistantUIID: "old", messages: &messages)
    try seedRunningDisplay(adapter: &adapter, request: old, messages: &messages)
    let parallel = adapter.registerRequest(
      runID: "parallel", assistantUIID: "parallel", messages: &messages)
    try seedRunningDisplay(adapter: &adapter, request: parallel, messages: &messages)
    let replacement = adapter.registerRequest(
      runID: "same", assistantUIID: "replacement", messages: &messages)
    #expect(!adapter.isCurrent(old))
    #expect(adapter.isRequestOpen(replacement))
    #expect(adapter.isRequestOpen(parallel))
    let retired = try #require(messages.first { $0.id == "old" })
    #expect(retired.status == "cancelled")
    #expect(retired.thinking == false)
    #expect(retired.content == "retained-old")
    #expect(retired.tools.map(\.status) == ["cancelled", "done", "error"])
    let active = try #require(messages.first { $0.id == "parallel" })
    #expect(active.status == "streaming")
    #expect(active.thinking == true)
    #expect(active.tools.map(\.status) == ["running", "done", "error"])
    #expect(messages[0].tools[0].status == "running")
    #expect(
      try adapter.apply(
        eventName: "message", data: data(["type": "delta", "content": "late"]), context: old,
        messages: &messages) == .ignored)
    #expect(messages.first { $0.id == "old" }?.content == "retained-old")
  }

  /// 明确开始新主流时，所有被替换请求的活动展示退出忙碌，历史和已结束工具不重写。
  @Test func beginningRunRetiresEveryReplacedOwnedDisplay() throws {
    var adapter = makeAdapter()
    var messages = [assistant("history", toolID: "historical", status: "running")]
    let first = adapter.registerRequest(runID: "one", assistantUIID: "one", messages: &messages)
    try seedRunningDisplay(adapter: &adapter, request: first, messages: &messages)
    let second = adapter.registerRequest(runID: "two", assistantUIID: "two", messages: &messages)
    try seedRunningDisplay(adapter: &adapter, request: second, messages: &messages)
    let fresh = adapter.beginRun(runID: "fresh", assistantUIID: "fresh", messages: &messages)
    #expect(!adapter.isCurrent(first))
    #expect(!adapter.isCurrent(second))
    #expect(adapter.isRequestOpen(fresh))
    for message in messages.dropFirst() {
      #expect(message.status == "cancelled")
      #expect(message.thinking == false)
      #expect(message.tools.map(\.status) == ["cancelled", "done", "error"])
    }
    #expect(messages[0].tools[0].status == "running")
  }

  /// 替换运行只结束请求，不撤销独立按钮事务、已收到秘密或当前页面的秘密展示资格。
  @Test func beginningRunPreservesCallbackAndProtectedPresentation() throws {
    var adapter = makeAdapter()
    adapter.setProtectedPresentationActive(true)
    var messages: [AgentConversationMessage] = []
    let original = adapter.registerRequest(runID: "old", assistantUIID: "old", messages: &messages)
    let pending = adapter.beginCallback(
      choiceID: "choice", messageUIID: "card", callbackData: "answer")
    let transaction = try #require(pending)
    try apply(
      ["type": "interaction-protected", "content": "secret-before"], adapter: &adapter,
      request: original, messages: &messages)
    let qualification = try #require(adapter.requests[original.runID]?.protectedGeneration)
    let fresh = adapter.beginRun(runID: "fresh", assistantUIID: "fresh", messages: &messages)
    #expect(adapter.callbackTransactions[transaction.choiceID] == transaction)
    #expect(adapter.protectedDeliveries.map(\.content) == ["secret-before"])
    #expect(adapter.requests[fresh.runID]?.protectedGeneration == qualification)
    try apply(
      ["type": "interaction-protected", "content": "secret-after"], adapter: &adapter,
      request: fresh, messages: &messages)
    #expect(adapter.protectedDeliveries.map(\.content) == ["secret-before", "secret-after"])
  }

  /// 显式终态身份不属于本请求时，有无正文都不能收口当前请求或并行助手。
  @Test(
    arguments: ["done-empty", "done-content", "error-empty", "error-content"],
    ["history", "parallel", "user", "missing", "main-ui"])
  func foreignTerminalCannotCloseCurrentRequest(_ variant: String, _ target: String) throws {
    var adapter = makeAdapter()
    var messages = [
      assistant("history", toolID: "historical", status: "running"),
      user("user", content: "question"),
    ]
    let main = adapter.registerRequest(runID: "main", assistantUIID: "main-ui", messages: &messages)
    try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "main-wire"],
      adapter: &adapter, request: main, messages: &messages)
    try seedRunningDisplay(adapter: &adapter, request: main, messages: &messages)
    let parallel = adapter.registerRequest(
      runID: "parallel", assistantUIID: "parallel", messages: &messages)
    try seedRunningDisplay(adapter: &adapter, request: parallel, messages: &messages)
    let original = messages
    var frame: [String: Any] = [
      "type": variant.hasPrefix("done") ? "done" : "error",
      "assistant_message_id": target,
    ]
    if variant.hasPrefix("error") { frame["message"] = variant.hasSuffix("empty") ? "" : "failure" }
    if variant == "done-content" { frame["content"] = "foreign terminal content" }
    #expect(
      try adapter.apply(
        eventName: "message", data: data(frame), context: main, messages: &messages)
        == .recoveryRequired)
    #expect(adapter.isRequestOpen(main))
    #expect(adapter.isRequestOpen(parallel))
    #expect(messages == original)
    #expect(adapter.sessionID == "session")
    #expect(adapter.requests[main.runID]?.channel == "main")
    try apply(
      ["type": "delta", "content": "-continued"], adapter: &adapter, request: main,
      messages: &messages)
    #expect(messages.first { $0.id == "main-ui" }?.content == "retained-main-ui-continued")
  }

  /// 本请求的精确 wire 身份和缺省身份都可结束本流，并保留并行请求的活动状态。
  @Test(arguments: ["done", "error"], [true, false])
  func ownedOrImplicitTerminalClosesOnlyCurrentRequest(_ type: String, _ explicit: Bool) throws {
    var adapter = makeAdapter()
    var messages: [AgentConversationMessage] = []
    let main = adapter.registerRequest(runID: "main", assistantUIID: "main-ui", messages: &messages)
    try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "main-wire"],
      adapter: &adapter, request: main, messages: &messages)
    try seedRunningDisplay(adapter: &adapter, request: main, messages: &messages)
    let parallel = adapter.registerRequest(
      runID: "parallel", assistantUIID: "parallel", messages: &messages)
    try seedRunningDisplay(adapter: &adapter, request: parallel, messages: &messages)
    let parallelMessage = try #require(messages.first { $0.id == "parallel" })
    var frame: [String: Any] = ["type": type]
    if explicit { frame["assistant_message_id"] = "main-wire" }
    if type == "error" { frame["message"] = "failed" }
    let result = try adapter.apply(
      eventName: "message", data: data(frame), context: main, messages: &messages)
    #expect(result == (type == "done" ? .applied : .feedback("failed", isError: true)))
    #expect(!adapter.isRequestOpen(main))
    #expect(adapter.isRequestOpen(parallel))
    let finished = try #require(messages.first { $0.id == "main-ui" })
    #expect(finished.status == type)
    #expect(finished.thinking == false)
    #expect(finished.tools.map(\.status) == ["error", "done", "error"])
    #expect(finished.content == "retained-main-ui")
    #expect(messages.first { $0.id == "parallel" } == parallelMessage)
  }

  /// 被占用助手身份的 start 整帧拒绝，不能先提交新 session 或新通道分类。
  @Test func rejectedStartKeepsSessionAndRequestStateAtomic() throws {
    var adapter = makeAdapter()
    var messages = [assistant("foreign", toolID: "historical", status: "running")]
    let request = adapter.registerRequest(
      runID: "main", assistantUIID: "local", messages: &messages)
    let original = messages
    #expect(
      try adapter.apply(
        eventName: "start",
        data: data(["session_id": "rejected-session", "assistant_message_id": "foreign"]),
        context: request, messages: &messages) == .recoveryRequired)
    #expect(adapter.sessionID == "session")
    #expect(adapter.requests[request.runID]?.channel == "pending")
    #expect(adapter.requests[request.runID]?.ownedAssistantIDs.isEmpty == true)
    #expect(messages == original)
    try apply(
      ["type": "start", "session_id": "accepted-session", "assistant_message_id": "wire"],
      adapter: &adapter, request: request, messages: &messages)
    #expect(adapter.sessionID == "accepted-session")
    #expect(messages.last?.id == "local")
    #expect(messages.last?.wireID == "wire")
  }

  /// 空白助手和会话身份必须在路由前拒绝，不能被当作缺省身份回退当前助手。
  @Test(arguments: [
    "assistant-start", "session-start", "assistant-delta", "assistant-done", "assistant-error",
  ])
  func whitespaceWireIdentityIsInvalidAndAtomic(_ variant: String) throws {
    var adapter = makeAdapter()
    var messages: [AgentConversationMessage] = []
    let request = adapter.registerRequest(runID: "main", assistantUIID: "main", messages: &messages)
    try seedRunningDisplay(adapter: &adapter, request: request, messages: &messages)
    let original = messages
    let whitespace = " \t\n"
    let frame: [String: Any]
    switch variant {
    case "assistant-start":
      frame = ["type": "start", "session_id": "changed", "assistant_message_id": whitespace]
    case "session-start":
      frame = ["type": "start", "session_id": whitespace, "assistant_message_id": "main"]
    case "assistant-delta":
      frame = ["type": "delta", "assistant_message_id": whitespace, "content": "wrong"]
    case "assistant-done": frame = ["type": "done", "assistant_message_id": whitespace]
    default: frame = ["type": "error", "assistant_message_id": whitespace, "message": "wrong"]
    }
    #expect(throws: AgentConversationError.self) {
      try adapter.apply(
        eventName: "message", data: data(frame), context: request, messages: &messages)
    }
    #expect(messages == original)
    #expect(adapter.sessionID == "session")
    #expect(adapter.isRequestOpen(request))
  }

  /// 合法身份保留边缘空白的精确值，不能将裁剪后的别名用于终止；按钮显示文本仍按原合同保留。
  @Test func identityWhitespaceEdgesArePreservedExactly() throws {
    var adapter = makeAdapter()
    var messages: [AgentConversationMessage] = []
    let request = adapter.registerRequest(
      runID: "main", assistantUIID: "local", messages: &messages)
    let wireID = " wire \t"
    let sessionID = " session \n"
    try apply(
      ["type": "start", "session_id": sessionID, "assistant_message_id": wireID],
      adapter: &adapter, request: request, messages: &messages)
    try apply(
      ["type": "tool", "tool_id": " tool \t", "status": "done"],
      adapter: &adapter, request: request, messages: &messages)
    try apply(
      [
        "type": "choice",
        "choice": [
          "id": " choice \n", "buttons": [["label": " ", "callback_data": " "]],
        ],
      ], adapter: &adapter, request: request, messages: &messages)
    #expect(adapter.sessionID == sessionID)
    #expect(messages[0].wireID == wireID)
    #expect(messages[0].tools[0].id == " tool \t")
    #expect(messages[0].choices[0].id == " choice \n")
    #expect(messages[0].choices[0].buttons[0].label == " ")
    #expect(messages[0].choices[0].buttons[0].callbackData == " ")
    let original = messages
    #expect(
      try adapter.apply(
        eventName: "done", data: data(["assistant_message_id": "wire"]),
        context: request, messages: &messages) == .recoveryRequired)
    #expect(adapter.isRequestOpen(request))
    #expect(messages == original)
    try apply(
      ["type": "done", "assistant_message_id": wireID], adapter: &adapter,
      request: request, messages: &messages)
    #expect(!adapter.isRequestOpen(request))
    #expect(messages[0].status == "done")
  }

  /// 附件完整元数据只更新本请求消息，重复 URL 刷新完整条目。
  @Test func attachmentMetadataAndChoiceRows() throws {
    var adapter = makeAdapter()
    var messages: [AgentConversationMessage] = []
    let request = adapter.registerRequest(runID: "r", assistantUIID: "a", messages: &messages)
    let attachment: [String: Any] = [
      "kind": "file", "url": "/api/v1/message/agent/file/id",
      "download_url": "/api/v1/message/agent/file/id", "name": "file", "mime_type": "text/plain",
      "size": 45_000_000, "sha256": String(repeating: "a", count: 64), "ref": "ref",
      "local_path": "local", "status": "ready",
    ]
    try apply(
      ["type": "attachment", "attachment": attachment], adapter: &adapter, request: request,
      messages: &messages)
    try apply(
      ["type": "attachment", "attachment": attachment], adapter: &adapter, request: request,
      messages: &messages)
    #expect(messages[0].attachments.count == 1)
    #expect(messages[0].attachments[0].size == 45_000_000)
    #expect(messages[0].attachments[0].localPath == "local")
    try apply(
      [
        "type": "choice",
        "choice": [
          "id": "c", "prompt": "prompt",
          "button_rows": [[["label": "A", "callback_data": "a", "description": "desc"]]],
        ],
      ], adapter: &adapter, request: request, messages: &messages)
    #expect(messages[0].choices[0].buttonRows[0][0].description == "desc")
    #expect(messages[0].choices[0].status == "pending")
  }

  /// 相同正文也不能猜关联；两个 ACK 乱序仍只合并各自稳定 ID 的本地行。
  @Test func identicalPendingUsersRequireExactQueuedIdentity() throws {
    var adapter = makeAdapter()
    var messages = [user("initial", content: "补充")]
    let main = adapter.registerRequest(
      runID: "main", assistantUIID: "a", userUIID: "initial", messages: &messages)
    try apply(
      ["type": "start", "session_id": "session", "assistant_message_id": "a-wire"],
      adapter: &adapter, request: main,
      messages: &messages)
    messages.append(user("pending-one", content: "补充"))
    let one = adapter.registerRequest(
      runID: "one", assistantUIID: "ack-one", userUIID: "pending-one", messages: &messages)
    messages.append(user("pending-two", content: "补充"))
    let two = adapter.registerRequest(
      runID: "two", assistantUIID: "ack-two", userUIID: "pending-two", messages: &messages)
    try apply(steering(), adapter: &adapter, request: main, messages: &messages)
    // 未获得 queued 身份前，所有本地用户仍在，不能因为正文相同而消失。
    #expect(messages.contains { $0.id == "initial" })
    #expect(messages.contains { $0.id == "pending-one" })
    #expect(messages.contains { $0.id == "pending-two" })
    _ = try adapter.apply(
      eventName: "message",
      data: data(["type": "steering", "status": "queued", "message_id": "stable", "content": "补充"]),
      controlHeader: "steering", context: two, messages: &messages)
    #expect(messages.first { $0.wireID == "server-user" }?.id == "pending-two")
    #expect(messages.contains { $0.id == "pending-one" })
    _ = try adapter.apply(
      eventName: "message",
      data: data([
        "type": "steering", "status": "queued", "message_id": "stable-one", "content": "补充",
      ]), controlHeader: "steering", context: one, messages: &messages)
    #expect(messages.first { $0.id == "pending-one" }?.steeringMessageID == "stable-one")
    #expect(messages.first { $0.id == "initial" }?.steeringMessageID == nil)
  }

  /// 停止保留正文和既有工具终态；仅开放工具明确取消，迟到事件不能再写入。
  @Test func explicitCancellationClosesOnlyOpenOwnedItems() throws {
    var adapter = makeAdapter()
    var messages = [assistant("history", toolID: "old", status: "running")]
    let main = adapter.registerRequest(runID: "main", assistantUIID: "a", messages: &messages)
    try apply(
      ["type": "thinking", "status": "running"], adapter: &adapter, request: main,
      messages: &messages)
    try apply(
      ["type": "delta", "content": "partial"], adapter: &adapter, request: main, messages: &messages
    )
    try apply(
      ["type": "tool", "tool_id": "running", "status": "running"], adapter: &adapter, request: main,
      messages: &messages)
    try apply(
      ["type": "tool", "tool_id": "finished", "status": "done"], adapter: &adapter, request: main,
      messages: &messages)
    try apply(
      ["type": "tool", "tool_id": "failed", "status": "error"], adapter: &adapter, request: main,
      messages: &messages)
    adapter.cancelRequests(messages: &messages)
    #expect(!adapter.hasOpenRequests)
    #expect(messages[0].tools[0].status == "running")
    #expect(messages[1].status == "cancelled")
    #expect(messages[1].content == "partial")
    #expect(messages[1].thinking == false)
    #expect(messages[1].tools.map(\.status) == ["cancelled", "done", "error"])
    #expect(
      try adapter.apply(
        eventName: "message", data: data(["type": "delta", "content": "late"]), context: main,
        messages: &messages) == .ignored)
    #expect(adapter.finishRequest(context: main, messages: &messages) == .ignored)
    adapter.invalidate()
    #expect(!adapter.isCurrent(main))
  }

  /// 生成所有运行使用的确定性时钟。
  private func makeAdapter() -> AgentConversationAdapter {
    .init(scopeID: "scope", sessionID: "session", clock: { 1000 })
  }

  /// 通过真实事件建立拥有正文、思考和三种工具状态的活动助手，供退役与终态隔离回归。
  private func seedRunningDisplay(
    adapter: inout AgentConversationAdapter, request: AgentConversationRunContext,
    messages: inout [AgentConversationMessage]
  ) throws {
    try apply(
      ["type": "delta", "content": "retained-\(request.assistantUIID)"], adapter: &adapter,
      request: request, messages: &messages)
    try apply(
      ["type": "thinking", "status": "running"], adapter: &adapter,
      request: request, messages: &messages)
    for status in ["running", "done", "error"] {
      try apply(
        ["type": "tool", "tool_id": status, "status": status], adapter: &adapter,
        request: request, messages: &messages)
    }
  }

  /// 通过实际生产入口消费一个对象。
  private func apply(
    _ value: [String: Any], adapter: inout AgentConversationAdapter,
    request: AgentConversationRunContext, messages: inout [AgentConversationMessage]
  ) throws {
    _ = try adapter.apply(
      eventName: "message", data: data(value), context: request, messages: &messages)
  }

  /// 按真实事件序列提供服务端 applied 消息。
  private func steering() -> [String: Any] {
    [
      "type": "steering", "status": "applied", "message_id": "stable",
      "assistant_message_id": "a-wire", "continuation_message_id": "after",
      "display_message": [
        "id": "server-user", "role": "user", "createdAt": 500, "content": "补充",
        "steering_message_id": "stable", "segments": [["type": "text", "content": "补充"]],
      ],
    ]
  }

  /// 生成用户回显，区别 UI 身份和服务端应用后的身份。
  private func user(_ id: String, content: String) -> AgentConversationMessage {
    .init(
      id: id, isUser: true, content: content, tools: [], segments: [.text(content)],
      attachments: [], choices: [], isProtected: false, createdAt: 1000)
  }

  /// 构造历史工具，验证全局同 ID 搜索不会污染旧条目。
  private func assistant(_ id: String, toolID: String, status: String) -> AgentConversationMessage {
    .init(
      id: id, isUser: false, content: "",
      tools: [
        .init(id: toolID, toolName: "search", message: "old", structured: true, status: status)
      ], segments: [.tool(0)], attachments: [], choices: [], isProtected: false, createdAt: 100)
  }

  /// 使用 JSON 编码经过真实生产对象边界。
  private func data(_ value: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: value)
  }
}
