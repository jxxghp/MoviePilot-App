import Foundation
import MoviePilotCore
import Testing

@testable import MoviePilotAPI

/// 共享黄金动作经过真实 URLSession、API 包装和 SSE 分帧后执行生产归约器。
@Suite("Agent 真实传输与共享动作序列", .serialized)
struct AgentConversationSequenceTests {
  private static let sequenceIDs = [
    "agent-order-and-replacement", "agent-callback-replay", "agent-protected-output",
    "agent-transport-heartbeat-and-malformed", "agent-steering-ack-keeps-main-open",
    "agent-steering-applied-timeline-boundary", "agent-order-without-replacement",
    "agent-protected-mixed-content", "agent-callback-double-unclaimed",
    "agent-callback-business-rejection",
  ]

  /// 重复查询参数必须逐个编码，缺少服务端确认时绝不按旧服务再发一遍。
  @Test(arguments: ["2", "1", "missing"])
  func versionedRead(_ acknowledgement: String) async throws {
    let client = try client()
    defer { client.cancel() }
    let state = AgentSequenceURLProtocol.state
    state.reset()
    let ids = [UUID().uuidString.lowercased(), UUID().uuidString.lowercased()]
    let endpoint = try APIEndpoint.agentHistory(sessionID: "session:1", turnIDs: ids)
    var headers = ["Content-Type": "application/json"]
    if acknowledgement != "missing" { headers["X-MoviePilot-Agent-History"] = acknowledgement }
    state.prepare(body: Data("{}".utf8), headers: headers)
    do {
      _ = try await client.requestPayload(endpoint)
      #expect(acknowledgement == "2")
    } catch APIError.invalidResponse { #expect(acknowledgement != "2") }
    let requests = state.requests()
    try #require(requests.count == 1)
    let request = requests[0]
    #expect(request.value(forHTTPHeaderField: "X-MoviePilot-Agent-History") == "2")
    #expect(request.httpMethod == "GET")
    let url = try #require(request.url)
    #expect(url.path == "/api/v1/message/agent/sessions/session:1")
    #expect(
      URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        == ids.map { URLQueryItem(name: "client_turn_id", value: $0) })
  }

  /// SSE 缺失版本头时只终止本次请求，不消费正文，不自动重发。
  @Test(arguments: [true, false])
  func versionedSSE(_ confirmed: Bool) async throws {
    let client = try client()
    defer { client.cancel() }
    let state = AgentSequenceURLProtocol.state
    state.reset()
    let body = try JSONEncoder().encode([
      "session_id": "s", "expected_display_epoch": UUID().uuidString.lowercased(),
      "client_turn_id": UUID().uuidString.lowercased(),
    ])
    let endpoint = try APIEndpoint(
      path: ["message", "agent", "stream"], method: .post, body: body,
      responseContract: .eventStream, agentHistoryV2: true)
    var headers = ["Content-Type": "text/event-stream", "X-MoviePilot-Agent-Control": "steering"]
    if confirmed { headers["X-MoviePilot-Agent-History"] = "2" }
    state.prepare(body: Data("data: {\"type\":\"done\"}\n\n".utf8), headers: headers)
    var events: [APISSEEvent] = []
    do {
      for try await event in client.streamEvents(
        endpoint, extraHeaders: ["X-MoviePilot-Agent-Interaction": "1"])
      { events.append(event) }
      #expect(confirmed)
    } catch APIError.invalidResponse { #expect(!confirmed) }
    #expect(events.count == (confirmed ? 1 : 0))
    if confirmed { #expect(events.first?.controlHeader == "steering") }
    #expect(state.bodies() == [body])
    let request = try #require(state.requests().first)
    #expect(request.value(forHTTPHeaderField: "X-MoviePilot-Agent-History") == "2")
    #expect(request.value(forHTTPHeaderField: "X-MoviePilot-Agent-Interaction") == "1")
    #expect(request.httpMethod == "POST")
  }

  /// 新增非身份序列必须接入此生产边界，不能因固定参数表而悄悄遗漏。
  @Test func coversEveryFullEventSequence() throws {
    let actual = try fixtures().sequences.filter { $0.phase != "identity-history" }.map(\.id)
    #expect(Set(actual) == Set(Self.sequenceIDs))
    #expect(actual.count == Self.sequenceIDs.count)
  }

  /// 实际 API 解包、类型解码、卡片更新和续发写入均保留 null、缺省与空值，不经黄金序列归一化。
  @Test(arguments: ["null", "absent", "empty"])
  func callbackFieldPresenceSurvivesTransportAndFollowUp(_ variant: String) async throws {
    let client = try client()
    defer { client.cancel() }
    AgentSequenceURLProtocol.state.reset()
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    var messages = try JSONDecoder().decode(
      [AgentConversationMessage].self,
      from: Data(
        #"[{"id":"wire","role":"assistant","createdAt":1000,"content":"","choices":[{"id":"c","title":"old title","prompt":"old prompt","buttons":[{"label":"A","callback_data":"select-a"}],"button_rows":[],"status":"pending","selected_value":"old value","selected_description":"old description"}]}]"#
          .utf8))
    let pending = adapter.beginCallback(
      choiceID: "c", messageUIID: "wire", callbackData: "select-a")
    let transaction = try #require(pending)
    var selection: [String: JSONValue] = ["choice_id": .string("c")]
    var data: [String: JSONValue] = [
      "message": .string("continue"), "already_selected": .bool(false),
      "display_message": .string("selected"), "traditional": .bool(true),
      "session_id": .string("session"),
    ]
    if variant != "absent" {
      for field in ["title", "selected_label", "selected_value", "selected_description"] {
        selection[field] = variant == "null" ? .null : .string("")
      }
      selection["prompt"] = .string("")
      selection["buttons"] = .array([])
      selection["button_rows"] = .array([])
      data["original_message_id"] = .null
      data["original_chat_id"] = .null
    }
    data["choice_selection"] = .object(selection)
    let response: [String: JSONValue] = [
      "success": .bool(true), "message": .string(""), "data": .object(data),
    ]
    AgentSequenceURLProtocol.state.prepare(
      body: try JSONEncoder().encode(response), headers: ["Content-Type": "application/json"])
    let callbackEndpoint = try APIEndpoint(
      path: ["message", "agent", "callback"], method: .post,
      body: JSONEncoder().encode(["callback_data": "select-a", "session_id": "session"]))
    let received = try await client.request(
      callbackEndpoint, as: AgentConversationCallbackData.self)
    let outcome = try adapter.applyCallback(
      received.value, transaction: transaction, messages: &messages)
    guard case .followUp(let command) = outcome else {
      Issue.record("合法传统回执没有生成续发")
      return
    }
    let card = try #require(messages.first?.choices.first)
    switch variant {
    case "null":
      #expect(card.title == nil)
      #expect(card.selectedValue == nil)
      #expect(card.selectedDescription == nil)
      #expect(card.selectedLabel == "A")
    case "empty":
      #expect(card.title == "")
      #expect(card.selectedValue == "")
      #expect(card.selectedDescription == "")
      #expect(card.selectedLabel == "")
    default:
      #expect(card.title == "old title")
      #expect(card.selectedValue == "old value")
      #expect(card.selectedDescription == "old description")
    }
    #expect(card.prompt == (variant == "absent" ? "old prompt" : ""))
    #expect(card.buttons.count == (variant == "absent" ? 1 : 0))
    #expect(command.payload["choice_selection"] == .object(selection))
    #expect(
      command.payload["original_message_id"] == (variant == "absent" ? .string("wire") : .null))
    #expect(command.payload["original_chat_id"] == (variant == "absent" ? nil : .null))
    AgentSequenceURLProtocol.state.prepare(
      body: Data("data: [DONE]\n\n".utf8),
      headers: ["Content-Type": "text/event-stream; charset=utf-8"])
    let followUp = try APIEndpoint(
      path: ["message", "agent", "stream"], method: .post,
      body: JSONEncoder().encode(command.payload), responseContract: .eventStream)
    var frameCount = 0
    for try await frame in client.streamEvents(
      followUp, extraHeaders: ["X-MoviePilot-Agent-Interaction": "1"])
    {
      #expect(frame.data == "[DONE]")
      frameCount += 1
    }
    #expect(frameCount == 1)
    let sent = try #require(AgentSequenceURLProtocol.state.bodies().last)
    #expect(try JSONDecoder().decode([String: JSONValue].self, from: sent) == command.payload)
    let replay = try adapter.applyCallback(
      received.value, transaction: transaction, messages: &messages)
    #expect(replay == .rejected)
    #expect(AgentSequenceURLProtocol.state.requests().count == 2)
  }

  /// 显式 ACK 身份经过真实响应头与逐字节 SSE 后正常收口，主流及历史快照不被控制请求改写。
  @Test(arguments: ["start", "direct"], ["done", "error"])
  func explicitAcknowledgementIdentitySurvivesActualTransport(_ path: String, _ type: String)
    async throws
  {
    let client = try client()
    defer { client.cancel() }
    AgentSequenceURLProtocol.state.reset()
    var messages = try JSONDecoder().decode(
      [AgentConversationMessage].self,
      from: Data(
        #"[{"id":"history","role":"assistant","createdAt":1,"content":"独立历史","status":"done"}]"#
          .utf8))
    let history = messages[0]
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session", clock: { 1000 })
    let main = adapter.registerRequest(
      runID: "main", assistantUIID: "main-ui", messages: &messages)
    let ack = adapter.registerRequest(
      runID: "ack", assistantUIID: "ack-ui", messages: &messages)
    var original: [AgentConversationMessage] = []
    var snapshotBeforeAcknowledgement: JSONValue?
    for stage in 0..<3 {
      var events: [[String: String]]
      let context: AgentConversationRunContext
      var headers = ["Content-Type": "text/event-stream; charset=utf-8"]
      switch stage {
      case 0:
        context = main
        events = [
          ["type": "start", "session_id": "session", "assistant_message_id": "main-wire"],
          ["type": "delta", "assistant_message_id": "main-wire", "content": "主文"],
        ]
      case 1:
        context = ack
        headers["X-MoviePilot-Agent-Control"] = "StEeRiNg"
        events =
          path == "start"
          ? [["type": "start", "session_id": "session", "assistant_message_id": "ack-wire"]]
          : []
        events.append([
          "type": type, "assistant_message_id": "ack-wire", "message": "合成控制结果",
        ])
      default:
        context = main
        events = [
          ["type": "delta", "assistant_message_id": "main-wire", "content": "继续"],
          ["type": "done", "assistant_message_id": "main-wire"],
        ]
      }
      AgentSequenceURLProtocol.state.prepare(
        body: try acknowledgementWireBytes(events), headers: headers)
      let endpoint = try APIEndpoint(
        path: ["message", "agent", "stream"], method: .post,
        body: JSONEncoder().encode(["text": "合成请求-\(stage)", "session_id": "session"]),
        responseContract: .eventStream)
      var frameCount = 0
      for try await frame in client.streamEvents(
        endpoint, extraHeaders: ["X-MoviePilot-Agent-Interaction": "1"])
      {
        frameCount += 1
        #expect(frame.controlHeader == (stage == 1 ? "StEeRiNg" : nil))
        let result = try adapter.apply(
          eventName: frame.event, data: Data(frame.data.utf8), controlHeader: frame.controlHeader,
          context: context, messages: &messages)
        #expect(result != .recoveryRequired)
        if stage == 1, frameCount == events.count {
          #expect(result == (type == "done" ? .applied : .feedback("合成控制结果", isError: true)))
        }
      }
      #expect(frameCount == events.count)
      switch stage {
      case 0:
        original = messages
        let snapshot = try #require(try adapter.snapshot(messages: messages, context: main))
        snapshotBeforeAcknowledgement = try JSONDecoder().decode(JSONValue.self, from: snapshot)
        #expect(adapter.isRequestOpen(main))
      case 1:
        #expect(!adapter.isRequestOpen(ack))
        #expect(adapter.isRequestOpen(main))
        #expect(messages == original)
        #expect(!messages.contains { $0.id == "ack-ui" || $0.wireID == "ack-wire" })
        let snapshot = try #require(try adapter.snapshot(messages: messages, context: main))
        #expect(snapshotBeforeAcknowledgement != nil)
        #expect(
          try JSONDecoder().decode(JSONValue.self, from: snapshot) == snapshotBeforeAcknowledgement)
      default:
        #expect(!adapter.isRequestOpen(main))
        #expect(!adapter.hasOpenRequests)
        #expect(messages.first { $0.id == "main-ui" }?.content == "主文继续")
        #expect(messages.first { $0.id == "main-ui" }?.status == "done")
      }
      #expect(messages[0] == history)
    }
    let requests = AgentSequenceURLProtocol.state.requests()
    #expect(requests.count == 3)
    #expect(
      requests.allSatisfy {
        $0.httpMethod == "POST" && $0.url?.host == "agent-contract.example"
          && $0.value(forHTTPHeaderField: "X-MoviePilot-Agent-Interaction") == "1"
      })
  }

  /// 首帧显式空正文 done 经实际 URLSession 与 SSE 后收口初始助手，自然 EOF 不再产生连接错误。
  @Test(arguments: ["absent", "empty-message", "blank-message", "empty-content", "blank-content"])
  func explicitDoneWithoutBodyClosesInitialAssistantThroughTransport(_ variant: String)
    async throws
  {
    let client = try client()
    defer { client.cancel() }
    AgentSequenceURLProtocol.state.reset()
    var messages = try JSONDecoder().decode(
      [AgentConversationMessage].self,
      from: Data(
        #"[{"id":"history","role":"assistant","createdAt":1,"content":"独立历史","status":"error","thinking":true,"tools":[{"id":"history-tool","message":"历史工具","status":"running"}]},{"id":"parallel-wire","role":"assistant","createdAt":2,"content":"并行正文","status":"streaming","thinking":true,"tools":[{"id":"parallel-tool","tool_name":"search","message":"并行工具","status":"running"}]},{"id":"own-wire","role":"assistant","createdAt":3,"content":"保留正文","status":"streaming","thinking":true,"tools":[{"id":"structured","tool_name":"search","message":"结构化运行","status":"running"},{"id":"legacy","message":"传统运行","status":"running"},{"id":"complete","tool_name":"search","message":"已完成","status":"done"},{"id":"failed","message":"已失败","status":"error"}]}]"#
          .utf8))
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "session")
    let parallel = adapter.registerRequest(
      runID: "parallel", assistantUIID: "parallel-wire", messages: &messages)
    let pending = adapter.registerRequest(
      runID: "pending", assistantUIID: "own-wire", messages: &messages)
    let original = messages
    var done = ["type": "done", "assistant_message_id": "own-wire"]
    if variant.hasSuffix("message") {
      done["message"] = variant.hasPrefix("empty") ? "" : " \t\n "
    } else if variant.hasSuffix("content") {
      done["content"] = variant.hasPrefix("empty") ? "" : " \t\n "
    }
    let endpoint = try APIEndpoint(
      path: ["message", "agent", "stream"], method: .post,
      body: Data(#"{"text":"合成请求","session_id":"session"}"#.utf8),
      responseContract: .eventStream)
    AgentSequenceURLProtocol.state.prepare(
      body: try acknowledgementWireBytes([done]),
      headers: ["Content-Type": "text/event-stream; charset=utf-8"])
    var received = 0
    for try await frame in client.streamEvents(
      endpoint, extraHeaders: ["X-MoviePilot-Agent-Interaction": "1"])
    {
      let result = try adapter.apply(
        eventName: frame.event, data: Data(frame.data.utf8), controlHeader: frame.controlHeader,
        context: pending, messages: &messages)
      #expect(result == .applied)
      received += 1
    }
    #expect(received == 1)
    #expect(!adapter.isRequestOpen(pending))
    #expect(adapter.isRequestOpen(parallel))
    #expect(Array(messages.prefix(2)) == Array(original.prefix(2)))
    let current = try #require(messages.last)
    #expect(current.content == "保留正文")
    #expect(current.segments == original.last?.segments)
    #expect(current.status == "done")
    #expect(current.thinking == false)
    #expect(current.tools.map(\.status) == ["error", "done", "done", "error"])
    #expect(current.tools.map(\.message) == original.last?.tools.map(\.message))
    let completed = messages
    let eof = adapter.finishRequest(context: pending, messages: &messages)
    #expect(eof == .ignored)
    #expect(messages == completed)

    AgentSequenceURLProtocol.state.prepare(
      body: try acknowledgementWireBytes([
        ["type": "delta", "assistant_message_id": "parallel-wire", "content": "继续"],
        ["type": "done", "assistant_message_id": "parallel-wire"],
      ]),
      headers: ["Content-Type": "text/event-stream; charset=utf-8"])
    for try await frame in client.streamEvents(
      endpoint, extraHeaders: ["X-MoviePilot-Agent-Interaction": "1"])
    {
      let result = try adapter.apply(
        eventName: frame.event, data: Data(frame.data.utf8), controlHeader: frame.controlHeader,
        context: parallel, messages: &messages)
      #expect(result == .applied)
    }
    #expect(!adapter.isRequestOpen(parallel))
    #expect(messages[0] == original[0])
    #expect(messages[1].content == "并行正文继续")
    #expect(messages[1].status == "done")
    #expect(messages[2] == current)
    let parallelEOF = adapter.finishRequest(context: parallel, messages: &messages)
    #expect(parallelEOF == .ignored)
    let requests = AgentSequenceURLProtocol.state.requests()
    #expect(requests.count == 2)
    #expect(
      requests.allSatisfy {
        $0.httpMethod == "POST" && $0.url?.host == "agent-contract.example"
          && $0.value(forHTTPHeaderField: "X-MoviePilot-Agent-Interaction") == "1"
      })
  }

  /// 只编码普通事件的原始 SSE 字节，HTTP 头、UTF-8 与分帧仍由实际 URLSession/APIClient 处理。
  private func acknowledgementWireBytes(_ events: [[String: String]]) throws -> Data {
    var body = Data()
    for event in events {
      let encoded = try JSONEncoder().encode(event)
      body.append(Data("data: \(String(decoding: encoded, as: UTF8.self))\n\n".utf8))
    }
    return body
  }

  /// 十条独立预期逐字段验证；控制头只取 HTTP 响应，不以夹具 channel 代替真实分类。
  @Test(arguments: sequenceIDs)
  func sharedProductionSequence(_ id: String) async throws {
    let sequence = try #require(fixtures().sequences.first { $0.id == id })
    let environment = sequence.environment
    var messages = sequence.initial
    var adapter = AgentConversationAdapter(
      scopeID: "fixture-scope", sessionID: environment.sessionID,
      clock: { environment.clockMs })
    adapter.setProtectedPresentationActive(true)
    let main = adapter.registerRequest(
      runID: environment.mainRunID, assistantUIID: environment.localAssistantID, messages: &messages
    )
    var contexts = [main.runID: main]
    var transaction: AgentConversationCallbackTransaction?
    var followUps: [AgentConversationFollowUp] = []
    var malformedEventCount = 0
    var businessFailureCount = 0
    let client = try client()
    AgentSequenceURLProtocol.state.reset()
    defer { client.cancel() }

    var offset = 0
    while offset < sequence.actions.count {
      let action = sequence.actions[offset]
      #expect(action.context.sessionID == environment.sessionID)
      if action.kind == "callback" {
        let source = try #require(messages.first { !$0.choices.isEmpty })
        let card = try #require(source.choices.first)
        let button = try #require(card.buttons.first ?? card.buttonRows.first?.first)
        if transaction == nil {
          transaction = adapter.beginCallback(
            choiceID: card.id, messageUIID: source.id, callbackData: button.callbackData)
        }
        let submitted = try #require(transaction)
        AgentSequenceURLProtocol.state.prepare(
          body: try JSONEncoder().encode(#require(action.value)),
          headers: ["Content-Type": "application/json"])
        let requestBody: [String: JSONValue] = [
          "session_id": .string(environment.sessionID),
          "callback_data": .string(button.callbackData),
          "original_message_id": .string(source.wireID),
        ]
        let endpoint = try APIEndpoint(
          path: ["message", "agent", "callback"], method: .post,
          body: JSONEncoder().encode(requestBody))
        do {
          let response = try await client.request(endpoint, as: AgentConversationCallbackData.self)
          #expect(response.statusCode == 200)
          switch try adapter.applyCallback(
            response.value, transaction: submitted, messages: &messages)
          {
          case .followUp(let command):
            followUps.append(command)
            #expect(command.payload["echo_user"] == .bool(false))
            #expect(command.payload["session_id"] == .string(environment.sessionID))
            #expect(command.payload["original_message_id"] == .string(source.wireID))
            let updated = try #require(messages.first { $0.id == source.id }?.choices.first)
            #expect(updated.status == "selected")
            #expect(updated.selectedLabel == response.value.choiceSelection?.selectedLabel)
            #expect(updated.selectedValue == response.value.choiceSelection?.selectedValue)
            #expect(
              updated.selectedDescription == response.value.choiceSelection?.selectedDescription)
            #expect(updated.buttons == card.buttons)
            #expect(updated.buttonRows == card.buttonRows)
          case .feedbackOnly, .rejected: break
          }
        } catch APIError.businessFailure {
          #expect(try object(#require(action.value))["success"] == .bool(false))
          businessFailureCount += 1
          adapter.cancelCallback(transaction: submitted)
          transaction = nil
        }
        offset += 1
        continue
      }

      // 同一请求的相邻帧共享一次实际 HTTP 响应；跨请求切换仍复用已登记的运行身份。
      var end = offset
      var body = Data()
      while end < sequence.actions.count {
        let candidate = sequence.actions[end]
        guard candidate.kind != "callback", candidate.context.runID == action.context.runID,
          candidate.controlHeader == action.controlHeader
        else { break }
        body.append(try wireBytes(candidate))
        end += 1
      }
      let context: AgentConversationRunContext
      if let existing = contexts[action.context.runID] {
        context = existing
      } else {
        context = adapter.registerRequest(
          runID: action.context.runID, assistantUIID: "local-\(action.context.runID)",
          messages: &messages)
        contexts[action.context.runID] = context
      }
      var headers = ["Content-Type": "text/event-stream; charset=utf-8"]
      if let control = action.controlHeader { headers["X-MoviePilot-Agent-Control"] = control }
      AgentSequenceURLProtocol.state.prepare(body: body, headers: headers)
      let endpoint = try APIEndpoint(
        path: ["message", "agent", "stream"], method: .post,
        body: Data(#"{"text":"合成请求","session_id":"session-fixture"}"#.utf8),
        responseContract: .eventStream)
      var receivedFrameCount = 0
      for try await frame in client.streamEvents(
        endpoint, extraHeaders: ["X-MoviePilot-Agent-Interaction": "1"])
      {
        receivedFrameCount += 1
        #expect(frame.controlHeader == action.controlHeader)
        do {
          let result = try adapter.apply(
            eventName: frame.event, data: Data(frame.data.utf8), controlHeader: frame.controlHeader,
            context: context, messages: &messages)
          #expect(result != .recoveryRequired)
          #expect(result != .unhandled)
        } catch {
          // 此序列继续送入结束哨兵以独立验收运输合同；页面遇坏帧的终止行为另由实际 UI 验收。
          guard frame.data == "{broken}" else { throw error }
          malformedEventCount += 1
        }
      }
      let commentCount = sequence.actions[offset..<end].filter {
        $0.kind == "transport" && $0.raw?.hasPrefix(":") == true
      }.count
      #expect(receivedFrameCount == end - offset - commentCount)
      if action.context.channel == "steeringAck" {
        #expect(!adapter.isRequestOpen(context))
      }
      offset = end
    }

    let snapshot = try #require(try adapter.snapshot(messages: messages, context: main))
    let encoded = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(messages))
    let persisted = try #require(
      object(JSONDecoder().decode(JSONValue.self, from: snapshot))["messages"])
    let current = adapter.messageIndex(assistantWireID: nil, context: main, messages: messages)
      .map { messages[$0] }
    let currentValue = try current.map {
      try object(JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode($0)))
    }
    for (key, expected) in sequence.expected {
      switch key {
      case "timeline": #expect(normalized(encoded) == normalized(expected))
      case "history": #expect(normalized(persisted) == normalized(expected))
      case "content", "tools", "segments", "choices", "attachments":
        #expect(normalized(try #require(currentValue?[key])) == normalized(expected))
      case "followUpCount": #expect(expected == .number(Double(followUps.count)))
      case "choiceSelection":
        #expect(
          normalized(try #require(followUps.last?.payload["choice_selection"]))
            == normalized(expected))
      case "protectedOutput":
        #expect(
          expected == .string(adapter.protectedDeliveries.map(\.content).joined(separator: "\n")))
      case "copyText":
        #expect(
          expected
            == .string(messages.filter { !$0.isProtected }.map(\.content).joined(separator: "\n")))
      case "exportText":
        let restored = try JSONDecoder().decode(
          [AgentConversationMessage].self, from: JSONEncoder().encode(persisted))
        #expect(expected == .string(restored.map(\.content).joined(separator: "\n")))
      case "mainStreamOpen": #expect(expected == .bool(adapter.isRequestOpen(main)))
      case "activeAssistantId": #expect(expected == current.map { .string($0.wireID) })
      case "malformedEventCount": #expect(expected == .number(Double(malformedEventCount)))
      default: Issue.record("共享序列预期字段未接入：\(key)")
      }
    }
    #expect(malformedEventCount == (sequence.expected["malformedEventCount"] == .number(1) ? 1 : 0))
    #expect(businessFailureCount == (id == "agent-callback-business-rejection" ? 1 : 0))
    for secret in adapter.protectedDeliveries {
      #expect(!String(decoding: snapshot, as: UTF8.self).contains(secret.content))
      #expect(!messages.contains { $0.content.contains(secret.content) })
    }
    let requests = AgentSequenceURLProtocol.state.requests()
    #expect(!requests.isEmpty)
    #expect(
      requests.allSatisfy { $0.url?.host == "agent-contract.example" && $0.httpMethod == "POST" })
    #expect(
      requests.allSatisfy {
        $0.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic.token"
      })
  }

  /// 仓库共享 JSON 是唯一黄金输入，与既有 API 测试相同按源码路径寻找资源。
  private func fixtures() throws -> AgentSequenceFixture {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    return try JSONDecoder().decode(
      AgentSequenceFixture.self,
      from: Data(
        contentsOf: root.appendingPathComponent("shared/fixtures/contracts/agent-conversation.json")
      ))
  }

  /// 只构造生产者发送的原始字节；全部行解析仍由 APIClient 执行。
  private func wireBytes(_ action: AgentSequenceAction) throws -> Data {
    switch action.kind {
    case "transport": return Data(try #require(action.raw).utf8)
    case "event":
      let data = try JSONEncoder().encode(#require(action.value))
      return Data("data: \(String(decoding: data, as: UTF8.self))\n\n".utf8)
    case "frame":
      let frame = try object(#require(action.value))
      guard case .string(let event) = frame["event"] else {
        throw AgentSequenceFixtureError.invalidShape
      }
      let data = try JSONEncoder().encode(#require(frame["data"]))
      return Data("event: \(event)\ndata: \(String(decoding: data, as: UTF8.self))\n\n".utf8)
    default: throw AgentSequenceFixtureError.invalidShape
    }
  }

  /// 专用临时 session 拦截所有网络，不复用本机账号、Cookie 或其它测试的静态协议状态。
  private func client() throws -> APIClient {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [AgentSequenceURLProtocol.self]
    return try APIClient(
      address: ServerAddress("https://agent-contract.example/"), token: "synthetic.token",
      configuration: configuration)
  }

  /// 字段形状不符即失败，不能把错误夹具静默转为空对象。
  private func object(_ value: JSONValue) throws -> [String: JSONValue] {
    guard case .object(let object) = value else { throw AgentSequenceFixtureError.invalidShape }
    return object
  }

  /// 可空字段省略与后端 exclude_none 等价；不删除空串、空集合或业务数值。
  private func normalized(_ value: JSONValue) -> JSONValue {
    switch value {
    case .object(let object):
      return .object(object.filter { $0.value != .null }.mapValues(normalized))
    case .array(let array): return .array(array.map(normalized))
    default: return value
    }
  }
}

/// 只解码序列使用的合同字段，正反例仍由标准 Schema 门禁单独验证。
private struct AgentSequenceFixture: Decodable, Sendable {
  let sequences: [AgentGoldenSequence]
}

/// 预期结果保持独立 JSON，不从生产归约器重建黄金输出。
private struct AgentGoldenSequence: Decodable, Sendable {
  let id: String
  let phase: String?
  let environment: AgentSequenceEnvironment
  let initial: [AgentConversationMessage]
  let actions: [AgentSequenceAction]
  let expected: [String: JSONValue]
}

/// 固定时钟及消息身份使创建 continuation 的完整时间线可以逐字段比较。
private struct AgentSequenceEnvironment: Decodable, Sendable {
  let clockMs: Double
  let mainRunID: String
  let sessionID: String
  let localAssistantID: String

  /// 与共享环境键保持一致，不依赖平台命名风格。
  private enum CodingKeys: String, CodingKey {
    case clockMs
    case mainRunID = "mainRunId"
    case sessionID = "sessionId"
    case localAssistantID = "localAssistantId"
  }
}

/// 运输字节和响应控制头分开保存，不能预先把 ACK 解释成某个业务事件。
private struct AgentSequenceAction: Decodable, Sendable {
  let kind: String
  let value: JSONValue?
  let raw: String?
  let context: AgentSequenceOwnership
  let controlHeader: String?
}

/// 此处 channel 只读取来校验夹具，实际响应身份完全由 HTTP 控制头决定。
private struct AgentSequenceOwnership: Decodable, Sendable {
  let channel: String
  let runID: String
  let sessionID: String

  /// 共享序列使用跨平台键名。
  private enum CodingKeys: String, CodingKey {
    case channel
    case runID = "runId"
    case sessionID = "sessionId"
  }
}

/// 夹具结构错误必须明确失败，不能表现为成功的空消息。
private enum AgentSequenceFixtureError: Error { case invalidShape }

/// 同步 URLProtocol 工作线程与串行测试共享的合成响应，所有访问受锁保护。
private final class AgentSequenceURLState: @unchecked Sendable {
  private let lock = NSLock()
  private var responseBody = Data()
  private var responseHeaders: [String: String] = [:]
  private var captured: [URLRequest] = []
  private var capturedBodies: [Data] = []

  /// 每条黄金序列从空捕获开始，不跨序列保存请求或结果。
  func reset() {
    lock.withLock {
      captured = []
      capturedBodies = []
      responseBody = Data()
      responseHeaders = [:]
    }
  }

  /// 每个真实 HTTP 请求只取得一份合成响应，测试不接管任何 SSE 行解析。
  func prepare(body: Data, headers: [String: String]) {
    lock.withLock {
      responseBody = body
      responseHeaders = headers
    }
  }

  /// 捕获真实生产请求并返回不可变响应快照。
  func answer(_ request: URLRequest) -> (Data, [String: String]) {
    lock.withLock {
      captured.append(request)
      capturedBodies.append(bodyBytes(request))
      return (responseBody, responseHeaders)
    }
  }

  /// 只向断言返回内存副本，不把合成认证头或请求写入日志。
  func requests() -> [URLRequest] { lock.withLock { captured } }

  /// 返回已发送请求的原始 JSON 字节，精确核对显式 null，避免归一化丢失证据。
  func bodies() -> [Data] { lock.withLock { capturedBodies } }

  /// URLSession 可将 body 转换为流；只在合成协议边界完整捕获，不替业务编码器修改内容。
  private func bodyBytes(_ request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
      let count = stream.read(&buffer, maxLength: buffer.count)
      if count <= 0 { break }
      data.append(contentsOf: buffer.prefix(count))
    }
    return data
  }
}

/// 逐字节返回原始 SSE，真实 APIClient 必须自行处理 UTF-8、空行、命名事件与控制头。
private final class AgentSequenceURLProtocol: URLProtocol, @unchecked Sendable {
  static let state = AgentSequenceURLState()

  /// 拦截所有来源，错误实现也不能触达外部或本机真实服务。
  override class func canInit(with request: URLRequest) -> Bool { true }

  /// 保留生产构造的 URL 与头，不替被测代码修正路由。
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  /// 使用标准 URLSession 回调发送 HTTP 头和字节，不在夹具内归约业务事件。
  override func startLoading() {
    let (body, headers) = Self.state.answer(request)
    guard let url = request.url,
      let response = HTTPURLResponse(
        url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)
    else {
      client?.urlProtocol(self, didFailWithError: APIError.invalidResponse)
      return
    }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    for byte in body { client?.urlProtocol(self, didLoad: Data([byte])) }
    client?.urlProtocolDidFinishLoading(self)
  }

  /// 同步合成响应没有额外任务或计时器需要撤销。
  override func stopLoading() {}
}
