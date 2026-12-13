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
}
