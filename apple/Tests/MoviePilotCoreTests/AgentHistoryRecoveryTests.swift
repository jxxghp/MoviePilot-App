import Foundation
import Testing

@testable import MoviePilotCore

/// 将跨平台版本 2 合同直接交给生产解码器与会话归约器。
@Suite("Agent 历史版本与提交回执")
struct AgentHistoryRecoveryTests {
  private typealias Object = [String: Any]
  private let epoch = "00000000-0000-4000-8000-000000000001"
  private let client = "00000000-0000-4000-8000-000000000002"
  private let session = "session-fixture"

  /// 从 SSOT 同步的夹具中按字段读取共享案例。
  private func fixtures(_ group: String) throws -> [Object] {
    let url = try #require(
      Bundle.module.url(
        forResource: "agent-conversation-v2", withExtension: "json",
        subdirectory: "Fixtures/Contracts"))
    let root = try #require(
      try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? Object)
    return try #require(root[group] as? [Object])
  }

  /// 提取一条共享消息原文，保持界面与服务端身份独立。
  private func row(_ fields: Object) throws -> AgentConversationMessage {
    var message = try JSONDecoder().decode(
      AgentConversationMessage.self, from: bytes(fields["message"]))
    message.retainUIIdentity(try #require(fields["ui_id"] as? String))
    return message
  }

  /// 仅序列化夹具对象，禁止默认空数组掩盖必填字段缺失。
  private func bytes(_ value: Any?) throws -> Data {
    try JSONSerialization.data(withJSONObject: #require(value))
  }

  /// 创建真实成功信封，通过与网络层相同的边界解码。
  private func envelope(_ value: Object) throws -> Data {
    try bytes(["success": true, "message": "", "data": value])
  }

  /// 附加从未收到过提交回执的初始权威历史。
  private func initialSnapshot(
    _ messages: [AgentConversationMessage] = [], revision: String = "10", alias: String? = nil
  ) throws -> AgentHistorySnapshot {
    let rows = try JSONSerialization.jsonObject(with: JSONEncoder().encode(messages))
    var detail: Object = [
      "session_id": session, "messages": rows, "is_processing": false,
      "history_meta": [
        "version": 2, "display_revision": revision, "display_epoch": epoch, "turn_receipts": [],
      ] as Object,
    ]
    if let alias { detail["client_session_id"] = alias }
    return try AgentHistorySnapshot(response: envelope(detail), requested: [])
  }

  /// 逐步比较消息全文、UI 身份、回执归属、版本及冲突提示。
  @Test(arguments: [
    "pending-nonempty-true", "pending-nonempty-false", "done-before-commit", "stale-revision",
    "same-revision-conflict", "epoch-conflict", "unknown-receipt", "same-text-distinct-turns",
    "committed-then-deleted", "full-empty-replacement", "legacy-unconfirmed",
    "choice-follow-up-receipts",
  ])
  func sharedRecovery(_ scenario: String) throws {
    let sequences = try fixtures("sequences")
    #expect(sequences.count == 12)
    let sequence = try #require(sequences.first { $0["id"] as? String == "agent-v2-" + scenario })
    let initial = try #require(sequence["initial"] as? Object)
    let revision = try #require(initial["display_revision"] as? String)
    let steps = try #require(sequence["actions"] as? [Object])
    let turns = try #require(initial["pending_turns"] as? [Object])
    let input = try #require(initial["messages"] as? [Object]).map(row)
    let legacy = steps.first?["kind"] as? String == "legacy_history"
    let pending = Set(try turns.flatMap { try #require($0["message_ui_ids"] as? [String]) })
    let saved = input.filter { !pending.contains($0.id) }
    var rows = saved
    var adapter = AgentConversationAdapter(scopeID: "scope-fixture", sessionID: session)
    if !legacy {
      let first = try initialSnapshot(saved, revision: revision)
      let result = adapter.restoreSnapshot(first, requestedSessionID: session, messages: &rows)
      try #require(result == .applied)
    }
    var locals: [AgentConversationMessage] = []
    for turn in turns {
      let ids = try #require(turn["message_ui_ids"] as? [String])
      let id = try #require(turn["client_turn_id"] as? String)
      let run = adapter.registerRequest(
        assistantUIID: try #require(ids.last), userUIID: ids.first, messages: &rows)
      rows += input.filter { ids.contains($0.id) }
      if !legacy {
        _ = try adapter.beginHistoryTurn([:], context: run, messages: &rows, clientID: id)
      }
      for var message in input where ids.contains(message.id) {
        message.localTurnID = id
        locals.append(message)
      }
      _ = adapter.failRequest(message: "连接中断", context: run, messages: &rows)
    }
    adapter.resumePending(locals, messages: &rows)
    rows.insert(contentsOf: saved, at: 0)
    for step in steps {
      let detail = try #require(step["value"] as? Object)
      let expected = try #require(step["expected"] as? Object)
      let snapshot: AgentHistorySnapshot
      if legacy {
        snapshot = AgentHistorySnapshot(
          legacy: try JSONDecoder().decode(AgentConversationHistory.self, from: bytes(detail)))
      } else {
        let query = try #require(step["requested_client_turn_ids"] as? [String])
        let outstanding = adapter.nextHistoryQuery()
        if scenario == "committed-then-deleted" || scenario == "choice-follow-up-receipts" {
          // 主动复查已经完成的轮次时，客户端待查队列为空。
          #expect(outstanding.isEmpty)
          #expect(
            query
              == (scenario == "committed-then-deleted"
                ? [client] : [client, "00000000-0000-4000-8000-000000000004"]))
        } else {
          #expect(outstanding == query)
        }
        snapshot = try AgentHistorySnapshot(response: envelope(detail), requested: query)
      }
      let result = adapter.restoreSnapshot(snapshot, requestedSessionID: session, messages: &rows)
      let ids =
        legacy
        ? adapter.pendingRows(in: rows).filter(\.isUser).compactMap(\.localTurnID)
        : adapter.nextHistoryQuery()
      let outcome: String
      switch result {
      case .ignored: outcome = "ignored_stale"
      case .recoveryRequired: outcome = "conflict"
      case .applied:
        outcome = ids.isEmpty ? "applied" : (legacy ? "legacy_unconfirmed" : "unconfirmed")
      default: outcome = "unexpected"
      }
      #expect(outcome == expected["outcome"] as? String)
      #expect((adapter.historyFeedback?.rawValue ?? "none") == expected["feedback_code"] as? String)
      #expect(ids == expected["pending_client_turn_ids"] as? [String])
      #expect((adapter.displayRevision ?? revision) == expected["display_revision"] as? String)
      #expect((adapter.displayEpoch ?? epoch) == expected["display_epoch"] as? String)
      let expectedRows = try #require(expected["messages"] as? [Object]).map(row)
      #expect(rows.map(\.id) == expectedRows.map(\.id))
      var displayed = rows
      for index in displayed.indices { displayed[index].localTurnID = nil }
      #expect(displayed == expectedRows)
    }
  }

  /// 建立已准备的临时会话并按真实选择事务提交回调。
  private func callback(_ value: Object) throws -> (
    AgentConversationAdapter, [AgentConversationMessage], AgentConversationCallbackOutcome
  ) {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "seed")
    var rows = try JSONDecoder().decode(
      [AgentConversationMessage].self,
      from: Data(
        #"[{"id":"wire","role":"assistant","createdAt":1,"choices":[{"id":"choice-fixture","buttons":[{"label":"保留","callback_data":"cb"}]}]}]"#
          .utf8))
    let initial = try initialSnapshot(rows, alias: "seed")
    let restored = adapter.restoreSnapshot(initial, requestedSessionID: "seed", messages: &rows)
    try #require(restored == .applied)
    let transaction = adapter.beginCallback(
      choiceID: "choice-fixture", messageUIID: "wire", callbackData: "cb")
    let payload = try adapter.beginHistoryTurn(
      ["callback_data": .string("cb")], messages: &rows, clientID: client)
    #expect(payload["session_id"] == .string(session))
    #expect(payload["expected_display_epoch"] == .string(epoch))
    let result = try adapter.applyVersionedCallback(
      bytes(value), clientID: client, transaction: #require(transaction), messages: &rows)
    return (adapter, rows, result)
  }

  /// 仅从共享输入读取回执顺序，生产校验负责拒绝重复或错误身份。
  private func requestedIDs(_ value: Object?) throws -> [String] {
    guard let value else { return [] }
    return try #require(value["turn_receipts"] as? [Object]).map {
      try #require($0["client_turn_id"] as? String)
    }
  }

  /// 用实际回调和流请求登记制造首次发送中断，保留可逐字段核对的原请求。
  private func interrupted(_ kind: String) throws -> (
    AgentConversationAdapter, [AgentConversationMessage], [String: JSONValue], Object
  ) {
    let cases = try fixtures("cases")
    let response = try #require(
      cases.first {
        $0["id"] as? String == "agent-v2-callback-" + kind + "-response"
      }?["instance"] as? Object)
    var (adapter, rows, result) = try callback(response)
    guard case .followUp(let effect) = result else { throw AgentConversationError.invalidCallback }
    let registered = adapter.registerFollowUp(effect, assistantUIID: "first", messages: &rows)
    let context = try #require(registered)
    let body = try adapter.beginHistoryTurn(effect.payload, context: context, messages: &rows)
    _ = adapter.finishRequest(context: context, messages: &rows)
    return (adapter, rows, body, response)
  }

  /// 同一选择复查必须另建反馈轮次，续流则只允许沿用首次请求完整内容与轮次。
  @Test(arguments: ["resume", "claimed", "altered", "otherSelection", "signOut", "cancelled"])
  func recheckModern(_ variant: String) throws {
    var (adapter, rows, body, response) = try interrupted("modern")
    let choice = "choice-fixture"
    let originalQuery = adapter.nextHistoryQuery()
    #expect(originalQuery.count == 1)
    let check = adapter.beginChoiceRecheck(choiceID: choice, messageUIID: "wire", messages: rows)
    let transaction = try #require(check)
    let clientID = UUID().uuidString.lowercased()
    _ = try adapter.beginHistoryTurn(
      ["callback_data": .string("cb")], messages: &rows, clientID: clientID)
    #expect(originalQuery != [clientID])
    let selection = variant == "otherSelection" ? "other" : "choice-selection-choice-fixture"
    var fields = try #require(response["data"] as? Object)
    fields["selection_message_id"] = selection
    fields["already_selected"] = variant == "claimed"
    if variant == "altered" { fields["display_message"] = "changed" }
    let receipt: Object = [
      "client_turn_id": clientID, "display_state": "committed",
      "server_turn_id": UUID().uuidString.lowercased(), "message_ids": [selection],
      "commit_revision": "13",
    ]
    fields["history_meta"] =
      [
        "version": 2, "display_epoch": epoch, "display_revision": "13",
        "turn_receipts": [receipt],
      ] as Object
    let data = try envelope(fields)
    if variant == "signOut" { adapter.invalidate() }
    if variant == "cancelled" { adapter.cancelCallback(transaction: transaction) }
    let previous = rows
    if variant == "altered" || variant == "otherSelection" {
      #expect(throws: AgentConversationError.invalidCallback) {
        _ = try adapter.applyVersionedCallback(
          data, clientID: clientID, transaction: transaction, messages: &rows)
      }
      #expect(rows == previous)
      #expect(adapter.hasRecoverableChoice)
      return
    }
    let result = try adapter.applyVersionedCallback(
      data, clientID: clientID, transaction: transaction, messages: &rows)
    if variant == "signOut" || variant == "cancelled" {
      #expect(result == .rejected)
      #expect(rows == previous)
      #expect(adapter.hasRecoverableChoice == (variant == "cancelled"))
      return
    }
    if variant == "claimed" {
      #expect(result == .feedbackOnly)
      #expect(!adapter.hasRecoverableChoice)
    } else {
      guard case .followUp(let command) = result else {
        throw AgentConversationError.invalidCallback
      }
      let next = adapter.registerFollowUp(command, assistantUIID: "next", messages: &rows)
      let repeated = try adapter.beginHistoryTurn(
        command.payload, context: #require(next), messages: &rows)
      #expect(repeated == body)
    }
    let pending = adapter.nextHistoryQuery()
    #expect(pending == originalQuery)
  }

  /// 传统命令不重复翻译，只有读到原轮次仍未知、未忙且卡片未变化时才能继续。
  @Test(arguments: ["unknown", "accepted", "committed", "busy", "stale", "replaced", "deleted"])
  func verifyTraditionalTurn(_ variant: String) throws {
    var (adapter, rows, body, _) = try interrupted("traditional")
    let query = adapter.nextHistoryQuery()
    let turn = try #require(query.first)
    let choice = "choice-fixture"
    #expect(
      adapter.choiceRecovery(choiceID: choice, messageUIID: "wire", messages: rows)
        == .verifyTurn(turn))
    var receipt: Object = ["client_turn_id": turn, "display_state": "unknown"]
    if variant == "accepted" || variant == "committed" {
      receipt["display_state"] = variant
      receipt["server_turn_id"] = UUID().uuidString.lowercased()
      receipt["message_ids"] = variant == "accepted" ? [] : ["answer"]
      receipt["commit_revision"] = variant == "accepted" ? NSNull() as Any : "11"
    }
    var incoming = try #require(
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(rows)) as? [Object])
    if variant == "replaced" {
      incoming[0]["choices"] = [
        ["id": choice, "buttons": [["label": "改选", "callback_data": "other"]]] as Object
      ]
    }
    if variant == "deleted" { incoming = [] }
    if variant == "committed" {
      incoming.append(["id": "answer", "role": "assistant", "createdAt": 2, "content": "ok"])
    }
    let snapshot = try AgentHistorySnapshot(
      response: envelope([
        "session_id": session, "messages": incoming, "is_processing": variant == "busy",
        "history_meta": [
          "version": 2, "display_revision": variant == "stale" ? "9" : "11",
          "display_epoch": epoch, "turn_receipts": [receipt],
        ] as Object,
      ]), requested: query)
    let outcome = adapter.restoreSnapshot(snapshot, requestedSessionID: session, messages: &rows)
    #expect(outcome == (variant == "stale" ? .ignored : .applied))
    let resumed = adapter.resumeTraditionalChoice(
      choiceID: choice, turnID: turn, snapshot: snapshot, messages: rows)
    guard variant == "unknown" else {
      #expect(resumed == nil)
      if variant == "accepted" {
        #expect(
          adapter.choiceRecovery(choiceID: choice, messageUIID: "wire", messages: rows) == .readOnly
        )
      }
      if variant == "committed" {
        #expect(!adapter.hasRecoverableChoice && !adapter.hasPendingTurns)
      }
      return
    }
    let effect = try #require(resumed)
    let duplicate = adapter.resumeTraditionalChoice(
      choiceID: choice, turnID: turn, snapshot: snapshot, messages: rows)
    #expect(duplicate == nil)
    let next = adapter.registerFollowUp(effect, assistantUIID: "next", messages: &rows)
    let repeated = try adapter.beginHistoryTurn(
      effect.payload, context: #require(next), messages: &rows)
    #expect(repeated == body)
    let pending = adapter.nextHistoryQuery()
    #expect(pending == [turn])
  }

  /// 三端共享的接收端样例，涵盖缺失、非法版本、身份重用及私有字段。
  @Test func sharedWireCases() throws {
    var count = 0
    for fixture in try fixtures("cases") {
      let schema = try #require(fixture["schema"] as? String)
      let name = try #require(fixture["id"] as? String)
      let modern = schema.hasPrefix("agent-conversation-v2")
      let kind = try #require(schema.split(separator: "/").last)
      guard let value = fixture["instance"] as? Object else { continue }
      let valid: Bool
      do {
        switch kind {
        case "Capabilities":
          let response =
            name == "agent-v2-capability-float-version"
            ? Data(#"{"success":true,"message":"","data":{"history_versions":[2.0]}}"#.utf8)
            : try envelope(value)
          _ = try AgentHistoryProtocol.supported(response: response)
        case "HistoryQuery":
          try AgentHistoryProtocol.checkQuery(value["client_turn_id"] as? [String] ?? [])
        case "TurnReceipt": _ = try AgentHistoryReceipt(value, revision: "12")
        case "HistoryMeta": _ = try AgentHistoryMetadata(value, requested: requestedIDs(value))
        case "SessionDetail":
          if modern {
            _ = try AgentHistorySnapshot(
              response: envelope(value), requested: requestedIDs(value["history_meta"] as? Object))
          } else {
            _ = try JSONDecoder().decode(AgentConversationHistory.self, from: bytes(value))
          }
        case "Turn", "CommittedTurn": _ = try AgentHistoryTurn(value, steering: false)
        case "Event", "SSEFrame":
          let event = value["data"] as? Object ?? value
          let type = try #require((event["type"] ?? value["event"]) as? String)
          _ = try AgentConversationEventValidation.validate(type, object: event, versioned: modern)
        case "CallbackResponse":
          do { _ = try callback(value) } catch AgentHistoryFailure.refused {
            #expect(value["success"] as? Bool == false)
          }
        default: continue
        }
        valid = true
      } catch { valid = false }
      count += 1
      #expect(valid == fixture["valid"] as? Bool, "\(name)")
    }
    #expect(count == 60)
  }

  /// 回调反馈和续流各自使用独立轮次，只有已确认的选择消息可复用，清空后也不复活它。
  @Test(arguments: ["choice-selection-choice-fixture", "foreign", "deleted"])
  func followUpInput(_ wire: String) throws {
    let cases = try fixtures("cases")
    let response = try #require(
      cases.first { $0["id"] as? String == "agent-v2-callback-modern-response" }?["instance"]
        as? Object)
    var (adapter, rows, result) = try callback(response)
    guard case .followUp(let effect) = result else {
      Issue.record("首次选择缺少续流")
      return
    }
    #expect(!adapter.hasPendingTurns)
    let context = adapter.registerRequest(assistantUIID: "reply", messages: &rows)
    let payload = try adapter.beginHistoryTurn(effect.payload, context: context, messages: &rows)
    guard case .string(let next) = payload["client_turn_id"] else {
      Issue.record("缺少续流身份")
      return
    }
    #expect(next != client)
    var turn: Object = [
      "client_turn_id": next, "server_turn_id": UUID().uuidString.lowercased(),
      "display_epoch": epoch, "display_revision": "12", "replayed": false,
      "commit_revision": NSNull(), "display_state": "accepted", "message_ids": [],
    ]
    if wire != "deleted" { turn["input_message_id"] = wire }
    let start: Object = [
      "type": "start", "session_id": session, "assistant_message_id": "answer", "turn": turn,
    ]
    let applied = try adapter.apply(
      eventName: "message", data: bytes(start), context: context, messages: &rows)
    #expect(applied == (wire == "foreign" ? .recoveryRequired : .applied))
    #expect(rows.filter(\.isUser).isEmpty)
    #expect(rows.count == (wire == "foreign" ? 1 : 2))
    let query = adapter.nextHistoryQuery()
    #expect(query == [next])
  }

  /// 服务端在准入前明确拒绝输入时，不应留下永远等不到提交回执的本地轮次。
  @Test(arguments: [
    "智能助手未启用，请先在系统设置中开启。", "智能助手服务尚未就绪，请稍后重试。",
    "未知命令", "语音识别失败，请稍后重试。",
  ])
  func rejectionBeforeAdmissionDoesNotWaitForReceipt(_ reason: String) throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: session)
    var rows: [AgentConversationMessage] = []
    let initial = try initialSnapshot()
    try #require(
      adapter.restoreSnapshot(initial, requestedSessionID: session, messages: &rows) == .applied)
    rows.append(
      .init(
        id: "input", isUser: true, content: "你好", tools: [], segments: [.text("你好")],
        attachments: [], choices: [], isProtected: false))
    let run = adapter.registerRequest(assistantUIID: "reply", userUIID: "input", messages: &rows)
    _ = try adapter.beginHistoryTurn(
      ["text": .string("你好")], context: run, messages: &rows, clientID: client)
    let result = try adapter.apply(
      eventName: "message", data: bytes(["type": "error", "message": reason]),
      context: run, messages: &rows)
    #expect(result == .rejected(reason, draft: "你好"))
    #expect(!adapter.isRequestOpen(run))
    #expect(!adapter.hasPendingTurns)
    #expect(adapter.nextHistoryQuery().isEmpty)
    #expect(adapter.pendingRows(in: rows).isEmpty)
    #expect(rows.isEmpty)
  }

  /// 撤销被拒绝的轮次不影响并行未知输入，附件引用和正文也不能丢失。
  @Test func rejectedAttachmentPreservesOtherPendingInput() throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: session)
    var rows: [AgentConversationMessage] = []
    let initial = try initialSnapshot()
    try #require(
      adapter.restoreSnapshot(initial, requestedSessionID: session, messages: &rows) == .applied)
    rows.append(
      .init(
        id: "earlier", isUser: true, content: "上一条", tools: [], segments: [],
        attachments: [], choices: [], isProtected: false))
    let earlier = adapter.registerRequest(
      assistantUIID: "earlier-reply", userUIID: "earlier", messages: &rows)
    _ = try adapter.beginHistoryTurn([:], context: earlier, messages: &rows, clientID: client)
    let attachment = AgentConversationAttachment(
      kind: "file", url: "message/agent/file/fixture", downloadURL: nil,
      name: "合成附件.txt", mimeType: "text/plain", size: 12, sha256: nil, ref: "fixture-ref")
    rows.append(
      .init(
        id: "rejected", isUser: true, content: "保留附件", tools: [], segments: [],
        attachments: [attachment], choices: [], isProtected: false))
    let run = adapter.registerRequest(
      assistantUIID: "reply", userUIID: "rejected", messages: &rows)
    _ = try adapter.beginHistoryTurn([:], context: run, messages: &rows)
    let result = try adapter.apply(
      eventName: "message", data: bytes(["type": "error", "message": "拒绝"]),
      context: run, messages: &rows)
    #expect(result == .rejected("拒绝", draft: nil))
    #expect(adapter.nextHistoryQuery() == [client])
    #expect(adapter.isRequestOpen(earlier))
    #expect(rows.map { $0.id } == ["earlier", "rejected"])
    #expect(rows.last?.content == "保留附件")
    #expect(rows.last?.attachments == [attachment])
    #expect(rows.last?.status == "error")
    #expect(rows.last?.localTurnID == nil)
    #expect(adapter.rejectRequest(message: "重复", context: run, messages: &rows) == nil)
  }

  /// 已准入后报错和准入前网络断开仍属结果未知，不能据此撤销输入或重发。
  @Test(arguments: [true, false])
  func ambiguousOrAdmittedFailureKeepsPendingTurn(_ admitted: Bool) throws {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: session)
    var rows: [AgentConversationMessage] = []
    let initial = try initialSnapshot()
    try #require(
      adapter.restoreSnapshot(initial, requestedSessionID: session, messages: &rows) == .applied)
    rows.append(
      .init(
        id: "input", isUser: true, content: "你好", tools: [], segments: [],
        attachments: [], choices: [], isProtected: false))
    let run = adapter.registerRequest(assistantUIID: "reply", userUIID: "input", messages: &rows)
    _ = try adapter.beginHistoryTurn([:], context: run, messages: &rows, clientID: client)
    if admitted {
      _ = try adapter.apply(
        eventName: "message",
        data: bytes([
          "type": "start", "session_id": session, "assistant_message_id": "reply",
          "turn": [
            "client_turn_id": client, "display_state": "accepted",
            "server_turn_id": "00000000-0000-4000-8000-000000000003",
            "message_ids": [], "commit_revision": NSNull(),
            "display_epoch": epoch, "display_revision": "10", "replayed": false,
          ],
        ]), context: run, messages: &rows)
      #expect(adapter.rejectRequest(message: "HTTP 拒绝", context: run, messages: &rows) == nil)
      _ = try adapter.apply(
        eventName: "message", data: bytes(["type": "error", "message": "执行失败"]),
        context: run, messages: &rows)
    } else {
      _ = adapter.finishRequest(context: run, messages: &rows)
    }
    #expect(adapter.hasPendingTurns)
    #expect(adapter.nextHistoryQuery() == [client])
    #expect(adapter.pendingRows(in: rows).contains { $0.id == "input" })
  }

  /// 准备阶段失败且尚未分配轮次身份时撤回纯文本消息并返回草稿，不误标为服务端未确认。
  @Test func rollbackUnsentRequestRestoresPlainDraftAndPreservesEarlierPendingOrAttachments()
    throws
  {
    var adapter = AgentConversationAdapter(scopeID: "scope", sessionID: "seed")
    var rows: [AgentConversationMessage] = [
      .init(
        id: "earlier", isUser: true, content: "上一条未确认", tools: [], segments: [.text("上一条未确认")],
        attachments: [], choices: [], isProtected: false, createdAt: 1, status: "done"),
      .init(
        id: "unsent", isUser: true, content: "在嘛", tools: [], segments: [.text("在嘛")],
        attachments: [], choices: [], isProtected: false, createdAt: 2, status: "done"),
    ]
    let earlier = adapter.registerRequest(assistantUIID: "a1", userUIID: "earlier", messages: &rows)
    _ = adapter.failRequest(message: "中断", context: earlier, messages: &rows)
    let unsent = adapter.registerRequest(assistantUIID: "a2", userUIID: "unsent", messages: &rows)
    let draft = adapter.rollbackUnsentRequest(context: unsent, messages: &rows)
    #expect(draft == "在嘛")
    #expect(rows.map(\.id) == ["earlier"])
    #expect(adapter.pendingRows(in: rows).map(\.id) == ["earlier"])

    // 带附件的未发送消息保留气泡，不静默丢失附件。
    let attachment = AgentConversationAttachment(
      kind: "image", url: "/tmp/a.png", downloadURL: nil, name: "a.png", mimeType: "image/png",
      size: 12, sha256: nil, ref: "ref-1", localPath: nil)
    rows.append(
      .init(
        id: "with-att", isUser: true, content: "看图", tools: [], segments: [.text("看图")],
        attachments: [attachment], choices: [], isProtected: false, createdAt: 3, status: "done"))
    let withAtt = adapter.registerRequest(
      assistantUIID: "a3", userUIID: "with-att", messages: &rows)
    #expect(adapter.rollbackUnsentRequest(context: withAtt, messages: &rows) == nil)
    #expect(rows.map(\.id) == ["earlier", "with-att"])

    // 已分配 client_turn_id 后禁止撤回，交由版本回执恢复。
    let initial = try initialSnapshot([], alias: "seed")
    #expect(
      adapter.restoreSnapshot(initial, requestedSessionID: "seed", messages: &rows) == .applied)
    rows.append(
      .init(
        id: "bound", isUser: true, content: "已绑定", tools: [], segments: [.text("已绑定")],
        attachments: [], choices: [], isProtected: false, createdAt: 4, status: "done"))
    let bound = adapter.registerRequest(assistantUIID: "a4", userUIID: "bound", messages: &rows)
    _ = try adapter.beginHistoryTurn(
      ["text": .string("已绑定")], context: bound, messages: &rows)
    #expect(adapter.rollbackUnsentRequest(context: bound, messages: &rows) == nil)
    #expect(rows.contains { $0.id == "bound" })
  }
}
