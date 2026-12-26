import CryptoKit
import Foundation

/// 恢复结果中的提示原因，只有用户明确放弃才允许跨实例切换。
public enum AgentHistoryFeedback: String, Sendable {
  case legacy = "legacy_confirmation_unavailable"
  case epochConflict = "epoch_conflict"
  case revisionConflict = "revision_conflict"
  case unknown = "receipt_unknown"
}

/// 每个会话只保存版本下界、展示摘要和待确认身份，消息正文仍由原会话持有。
struct AgentHistoryState: Sendable {
  let epoch: String
  var revision: String
  private var digest: Data?
  var pending: [String] = []
  var servers: [String: String] = [:]
  var selections: [String: String] = [:]
  private var cursor = 0

  /// 绑定首次已验证的会话实例。
  init(epoch: String, revision: String) {
    self.epoch = epoch
    self.revision = revision
  }

  /// 超过一百条时轮转查询，避免前方的未知回执阻塞后续输入。
  mutating func nextQuery() -> [String] {
    guard !pending.isEmpty else { return [] }
    let start = cursor % pending.count
    let result = Array((pending.dropFirst(start) + pending.prefix(start)).prefix(100))
    cursor = (start + result.count) % pending.count
    return result
  }

  /// SSE 或回调的版本仅抬高下界，不代表已取得完整展示。
  mutating func observe(_ value: String) {
    if AgentHistoryProtocol.older(revision, than: value) {
      revision = value
      digest = nil
    }
  }

  /// 同一输入不能改绑服务端轮次，不同输入也不能冒领同一回执。
  mutating func bind(_ receipt: AgentHistoryReceipt) -> Bool {
    let id = receipt.clientID
    guard let server = receipt.serverID else { return servers[id] == nil }
    guard servers[id] == nil || servers[id] == server,
      !servers.contains(where: { $0.key != id && $0.value == server })
    else { return false }
    servers[id] = server
    return true
  }

  /// 对完整公开消息做稳定摘要，避免同一水位静默出现不同正文。
  static func fingerprint(_ messages: [AgentConversationMessage]) -> Data? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return (try? encoder.encode(messages)).map { Data(SHA256.hash(data: $0)) }
  }

  /// 只与同一实例同一版本的完整快照比较，局部事件没有正文摘要。
  func conflicts(with incoming: [AgentConversationMessage], revision: String) -> Bool {
    guard self.revision == revision, let digest else { return false }
    return Self.fingerprint(incoming) != digest
  }

  /// 只对临时状态执行合并，调用方确认成功后才发布。缺席的已提交消息允许被更高版本显式删除。
  mutating func merge(
    _ incoming: [AgentConversationMessage], metadata: AgentHistoryMetadata,
    previous: [AgentConversationMessage], local: [AgentConversationMessage], serverOnly: Bool
  ) -> (rows: [AgentConversationMessage], pending: Set<String>)? {
    guard let hash = Self.fingerprint(incoming),
      Set(previous.map(\.id)).count == previous.count,
      Set(previous.map(\.wireID)).count == previous.count,
      Set(incoming.map(\.wireID)).count == incoming.count
    else { return nil }
    let old = Dictionary(uniqueKeysWithValues: previous.map { ($0.wireID, $0) })
    let visible = Dictionary(uniqueKeysWithValues: incoming.map { ($0.wireID, $0) })
    var mapped: [String: AgentConversationMessage] = [:]
    var retired: Set<String> = []
    if serverOnly {
      pending.removeAll()
      servers.removeAll()
      selections.removeAll()
    } else {
      for receipt in metadata.receipts {
        let id = receipt.clientID
        guard pending.contains(id) || receipt.commitRevision != nil, bind(receipt) else {
          return nil
        }
        guard let committed = receipt.commitRevision else { continue }
        let owned = local.filter { $0.localTurnID == id }
        let current = receipt.messageIDs.compactMap { visible[$0] }
        guard committed != metadata.revision || current.count == receipt.messageIDs.count else {
          return nil
        }
        for (index, wireID) in receipt.messageIDs.enumerated() {
          guard let row = visible[wireID] else { continue }
          let exact = old[wireID]
          if let other = exact?.localTurnID, other != id { return nil }
          if owned.count == receipt.messageIDs.count {
            let match = owned[index]
            guard exact == nil || exact?.id == match.id else { return nil }
            mapped[wireID] = match
          } else if exact == nil, current.filter({ $0.role == row.role }).count == 1 {
            let matching = owned.filter { $0.role == row.role }
            if matching.count == 1 { mapped[wireID] = matching.first }
          }
        }
        retired.insert(id)
      }
    }
    let retained = local.filter { row in row.localTurnID.map { !retired.contains($0) } ?? true }
    let localIDs = Set(retained.map(\.wireID))
    var restored: [AgentConversationMessage] = []
    for var row in incoming {
      let existing = mapped[row.wireID] ?? old[row.wireID]
      if let existing {
        guard existing.role == row.role else { return nil }
        if localIDs.contains(row.wireID) {
          guard existing.localTurnID != nil else { return nil }
          continue
        }
        row.retainUIIdentity(existing.id)
      }
      row.localTurnID = nil
      restored.append(row)
    }
    restored.append(contentsOf: retained)
    guard Set(restored.map(\.id)).count == restored.count else { return nil }
    pending.removeAll { retired.contains($0) }
    for id in retired { servers.removeValue(forKey: id) }
    revision = metadata.revision
    digest = hash
    return (restored, Set(retained.map(\.id)))
  }
}

extension AgentConversationAdapter {
  /// 当前通过完整校验的会话实例，作为后续写入的前置条件。
  public var displayEpoch: String? { histories[sessionID]?.epoch }
  /// 展示版本下界可能由最新回调或开始事件提供。
  public var displayRevision: String? { histories[sessionID]?.revision }
  /// 也包含没有本地气泡的选择反馈和续流。
  public var hasPendingTurns: Bool { histories[sessionID]?.pending.isEmpty == false }

  /// 删除仅限指定会话，切换会话时保留待确认身份。
  public mutating func forgetHistory(_ id: String) {
    histories.removeValue(forKey: id)
    interruptedChoices.removeValue(forKey: id)
    if id == sessionID {
      readyChoices.removeAll()
      for key in Array(requests.keys) { requests[key]?.choice = nil }
    }
  }

  /// 查询只读回执，保留创建顺序。
  public mutating func nextHistoryQuery() -> [String] { histories[sessionID]?.nextQuery() ?? [] }

  /// 为选择或流式请求创建一次性输入身份及匹配的展示实例前置条件。
  public mutating func beginHistoryTurn(
    _ payload: [String: JSONValue], context: AgentConversationRunContext? = nil,
    messages: inout [AgentConversationMessage],
    clientID suppliedID: String = UUID().uuidString.lowercased()
  ) throws -> [String: JSONValue] {
    let prior = context.flatMap { requests[$0.runID]?.choice?.turnID }
    let clientID = prior ?? suppliedID
    guard var history = histories[sessionID],
      prior == nil ? !history.pending.contains(clientID) : isUnboundChoiceTurn(clientID),
      AgentHistoryProtocol.isUUID(clientID)
    else { throw AgentConversationError.invalidEvent }
    if let context {
      guard isRequestOpen(context), var request = requests[context.runID], request.clientID == nil
      else { throw AgentConversationError.invalidEvent }
      if var command = request.choice {
        guard command.epoch == history.epoch, command.transaction.sessionID == sessionID,
          request.userUIID == nil, command.payload == payload
        else { throw AgentConversationError.invalidEvent }
        command.turnID = clientID
        request.choice = command
        request.confirmedSelectionID = command.selectionID
      }
      if let userID = request.userUIID {
        guard let index = messages.firstIndex(where: { $0.id == userID && $0.isUser }) else {
          throw AgentConversationError.invalidEvent
        }
        messages[index].localTurnID = clientID
      }
      if request.userUIID == nil, case .object(let selection) = payload["choice_selection"],
        case .string(let choiceID) = selection["choice_id"]
      {
        let confirmed = history.selections.removeValue(forKey: choiceID)
        if request.choice == nil { request.confirmedSelectionID = confirmed }
      }
      request.clientID = clientID
      request.controlCandidate =
        request.choice == nil
        && (payload["text"] == .string("确认") || payload["text"] == .string("取消"))
        && ["images", "audio_refs", "files"].allSatisfy {
          payload[$0] == nil || payload[$0] == .array([])
        }
      requests[context.runID] = request
    }
    if prior == nil { history.pending.append(clientID) }
    histories[sessionID] = history
    var result = payload
    result["session_id"] = .string(sessionID)
    result["client_turn_id"] = .string(clientID)
    result["expected_display_epoch"] = .string(history.epoch)
    return result
  }

  /// 只释放当前请求已明确结束的回调或控制输入，不结束同会话其他轮次。
  public mutating func finishHistoryTurn(_ id: String) {
    histories[sessionID]?.pending.removeAll { $0 == id }
    histories[sessionID]?.servers.removeValue(forKey: id)
  }

  /// 归属必须与当前请求一致。主流中的 applied 按独立补充轮次处理，允许早于 queued 抵达。
  mutating func bindEvent(
    _ turn: AgentHistoryTurn, object: [String: Any], state: RequestState,
    steering: AgentConversationMessage?, messages: inout [AgentConversationMessage]
  ) -> Bool {
    let receipt = turn.receipt
    let id = receipt.clientID
    let applied = object["status"] as? String == "applied"
    guard var history = histories[sessionID], history.epoch == turn.epoch,
      history.pending.contains(id), history.bind(receipt),
      applied ? state.clientID != id : state.clientID == id
    else { return false }
    let user = messages.firstIndex { $0.isUser && $0.localTurnID == id }
    if let key = object["message_id"] as? String {
      guard applied != (state.channel == "steering"), let user,
        steeringUsers[key] == nil || steeringUsers[key] == messages[user].id,
        messages[user].steeringMessageID == nil || messages[user].steeringMessageID == key
      else { return false }
    }
    if let input = turn.inputID {
      guard input != (object["assistant_message_id"] as? String) else { return false }
      if let user {
        guard !messages.contains(where: { $0.wireID == input && $0.id != messages[user].id }) else {
          return false
        }
      } else {
        // 已提交的选择在续流中可再次被引用，本地无需创建额外用户气泡。
        guard !applied, input == state.confirmedSelectionID,
          !messages.contains(where: { $0.wireID == input && !$0.isUser })
        else { return false }
      }
    }
    if applied {
      guard let user, let steering, let next = object["continuation_message_id"] as? String,
        turn.inputID == nil || turn.inputID == steering.wireID, next != steering.wireID,
        !messages.contains(where: {
          $0.wireID == next || $0.id == next
            || ($0.wireID == steering.wireID && $0.id != messages[user].id)
        })
      else { return false }
      if let assistant = object["assistant_message_id"] as? String,
        !messages.contains(where: {
          $0.id == state.currentAssistantID && $0.wireID == assistant && $0.role == "assistant"
        })
      {
        return false
      }
    } else if let user, let input = turn.inputID {
      messages[user].wireID = input
    }
    history.observe(turn.revision)
    histories[sessionID] = history
    return true
  }

  /// 现代选择须附有同一次提交生成的反馈消息。传统选择只转换命令，不伪造回执。
  public mutating func applyVersionedCallback(
    _ response: Data, clientID: String, transaction: AgentConversationCallbackTransaction,
    messages: inout [AgentConversationMessage]
  ) throws -> AgentConversationCallbackOutcome {
    guard let state = histories[sessionID], state.pending.contains(clientID) else {
      return .rejected
    }
    var fields = try AgentHistoryProtocol.data(response)
    var version: String?
    var selectionID: String?
    guard let traditional = fields["traditional"] as? NSNumber,
      CFGetTypeID(traditional) == CFBooleanGetTypeID()
    else { throw AgentConversationError.invalidCallback }
    if traditional.boolValue {
      guard
        Set(fields.keys).isSubset(of: [
          "traditional", "message", "display_message", "original_message_id", "original_chat_id",
        ])
      else { throw AgentConversationError.invalidCallback }
      fields["already_selected"] = false
      if fields["display_message"] == nil || fields["display_message"] is NSNull {
        fields["display_message"] = ""
      }
    } else {
      let meta = try AgentHistoryMetadata(
        fields.removeValue(forKey: "history_meta"), requested: [clientID])
      guard let id = fields.removeValue(forKey: "selection_message_id") as? String,
        let receipt = meta.receipts.first, receipt.commitRevision != nil,
        receipt.messageIDs.contains(id),
        meta.epoch == state.epoch, !AgentHistoryProtocol.older(meta.revision, than: state.revision),
        !state.servers.values.contains(where: { $0 == receipt.serverID })
      else { throw AgentConversationError.invalidCallback }
      version = meta.revision
      selectionID = id
    }
    let data = try JSONDecoder().decode(
      AgentConversationCallbackData.self, from: JSONSerialization.data(withJSONObject: fields))
    let result = try applyCallback(
      data, transaction: transaction, messages: &messages, selectionID: selectionID)
    if case .rejected = result { return result }
    if let version { histories[sessionID]?.observe(version) }
    if case .followUp = result, let selectionID {
      histories[sessionID]?.selections[transaction.choiceID] = selectionID
    }
    finishHistoryTurn(clientID)
    return result
  }
}
