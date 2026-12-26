import Foundation

/// 服务端回执的完整选择反馈；字段类型错误不能被降为“尚未选择”。
public struct AgentConversationChoiceFeedback: Codable, Equatable, Sendable {
  public let requestID: String
  public let title: String?
  public let prompt: String?
  public let selectedLabel: String
  public let selectedValue: String
  public let selectedDescription: String?
  public let buttons: [AgentConversationChoiceButton]?
  public let buttonRows: [[AgentConversationChoiceButton]]?
  fileprivate let fields: [String: JSONValue]

  /// 映射选择反馈合同。
  private enum CodingKeys: String, CodingKey, CaseIterable {
    case title, prompt, buttons
    case requestID = "request_id"
    case selectedLabel = "selected_label"
    case selectedValue = "selected_value"
    case selectedDescription = "selected_description"
    case buttonRows = "button_rows"
  }

  /// 严格验证反馈值并保留字段存在性；明确 null 与省略不能在合并时互相替代。
  public init(from decoder: Decoder) throws {
    fields = try AgentConversationCallbackFields.object(
      decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)))
    let c = try decoder.container(keyedBy: CodingKeys.self)
    requestID = try c.decode(String.self, forKey: .requestID)
    guard !requestID.isEmpty else { throw AgentConversationError.invalidCallback }
    title = try c.decodeIfPresent(String.self, forKey: .title)
    prompt = try AgentConversationCallbackFields.optional(String.self, in: c, key: .prompt)
    selectedLabel = try c.decode(String.self, forKey: .selectedLabel)
    selectedValue = try c.decode(String.self, forKey: .selectedValue)
    selectedDescription = try c.decodeIfPresent(String.self, forKey: .selectedDescription)
    buttons = try AgentConversationCallbackFields.optional(
      [AgentConversationChoiceButton].self, in: c, key: .buttons)
    buttonRows = try AgentConversationCallbackFields.optional(
      [[AgentConversationChoiceButton]].self, in: c, key: .buttonRows)
    try AgentConversationCallbackFields.validateButtons(fields)
  }

  /// 反馈只读快照按已验证原字段编码，保留嵌套按钮的合法 null 和缺省。
  public func encode(to encoder: Encoder) throws {
    try fields.encode(to: encoder)
  }
}

/// 选择快照使用独立类型校验，不把任意 JSON 当成已提交选择。
public struct AgentConversationSelection: Codable, Equatable, Sendable {
  public let choiceID: String
  public let title: String?
  public let prompt: String?
  public let buttons: [AgentConversationChoiceButton]?
  public let buttonRows: [[AgentConversationChoiceButton]]?
  public let selectedLabel: String?
  public let selectedValue: String?
  public let selectedDescription: String?
  fileprivate let fields: [String: JSONValue]

  /// 映射后端选择快照合同。
  private enum CodingKeys: String, CodingKey, CaseIterable {
    case title, prompt, buttons
    case choiceID = "choice_id"
    case selectedLabel = "selected_label"
    case selectedValue = "selected_value"
    case selectedDescription = "selected_description"
    case buttonRows = "button_rows"
  }

  /// 可空选择字段保留原存在性，非空类型的 prompt 和布局字段出现 null 时直接拒绝。
  public init(from decoder: Decoder) throws {
    fields = try AgentConversationCallbackFields.object(
      decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)))
    let c = try decoder.container(keyedBy: CodingKeys.self)
    choiceID = try c.decode(String.self, forKey: .choiceID)
    guard !choiceID.isEmpty else { throw AgentConversationError.invalidCallback }
    title = try c.decodeIfPresent(String.self, forKey: .title)
    prompt = try AgentConversationCallbackFields.optional(String.self, in: c, key: .prompt)
    buttons = try AgentConversationCallbackFields.optional(
      [AgentConversationChoiceButton].self, in: c, key: .buttons)
    buttonRows = try AgentConversationCallbackFields.optional(
      [[AgentConversationChoiceButton]].self, in: c, key: .buttonRows)
    selectedLabel = try c.decodeIfPresent(String.self, forKey: .selectedLabel)
    selectedValue = try c.decodeIfPresent(String.self, forKey: .selectedValue)
    selectedDescription = try c.decodeIfPresent(String.self, forKey: .selectedDescription)
    try AgentConversationCallbackFields.validateButtons(fields)
  }

  /// 续发选择快照保持原字段边界，不能把明确 null 降成省略或补出默认空集合。
  public func encode(to encoder: Encoder) throws {
    try fields.encode(to: encoder)
  }
}

/// 选择回执只读字段校验，避免类型化投影丢失缺省语义或接纳 Schema 禁止的 null。
private enum AgentConversationCallbackFields {
  /// 完整对象先拒绝未知字段，原 JSON 仅用于保留已校验值的存在性和精确续发。
  static func object(_ decoder: Decoder, allowed: Set<String>) throws -> [String: JSONValue] {
    let fields = try decoder.singleValueContainer().decode([String: JSONValue].self)
    guard Set(fields.keys).isSubset(of: allowed) else {
      throw AgentConversationError.invalidCallback
    }
    return fields
  }

  /// 只有字段缺省才返回 nil，字段存在时按非空类型解码，拒绝明确 null。
  static func optional<Value: Decodable, Key: CodingKey>(
    _ type: Value.Type, in container: KeyedDecodingContainer<Key>, key: Key
  ) throws -> Value? {
    guard container.contains(key) else { return nil }
    return try container.decode(type, forKey: key)
  }

  /// 两种按钮布局复用相同 Schema，空集合合法，坏行和按钮字段不得被类型化解码忽略。
  static func validateButtons(_ fields: [String: JSONValue]) throws {
    if let buttons = fields["buttons"] {
      guard case .array(let values) = buttons else {
        throw AgentConversationError.invalidCallback
      }
      for value in values { try validateButton(value) }
    }
    if let rows = fields["button_rows"] {
      guard case .array(let values) = rows else { throw AgentConversationError.invalidCallback }
      for row in values {
        guard case .array(let buttons) = row else { throw AgentConversationError.invalidCallback }
        for value in buttons { try validateButton(value) }
      }
    }
  }

  /// 按钮标签和回调编码必须是非空字符串，描述可缺省或明确 null，其余字段不接纳。
  private static func validateButton(_ value: JSONValue) throws {
    guard case .object(let fields) = value,
      Set(fields.keys).isSubset(of: ["label", "callback_data", "description"]),
      case .string(let label)? = fields["label"], !label.isEmpty,
      case .string(let callback)? = fields["callback_data"], !callback.isEmpty
    else { throw AgentConversationError.invalidCallback }
    if let description = fields["description"] {
      switch description {
      case .string, .null: break
      default: throw AgentConversationError.invalidCallback
      }
    }
  }
}

/// 严格解码 callback 数据；业务 success 由网络层的 APIEnvelope 先验证。
public struct AgentConversationCallbackData: Decodable, Equatable, Sendable {
  public let message: String
  public let alreadySelected: Bool
  public let displayMessage: String
  public let sessionID: String?
  public let traditional: Bool
  public let originalMessageID: JSONValue?
  public let originalChatID: JSONValue?
  public let choiceSelection: AgentConversationSelection?
  public let feedback: AgentConversationChoiceFeedback?

  /// 映射后端数据字段，必需字段不得用容错默认值掩盖畸形回执。
  private enum CodingKeys: String, CodingKey, CaseIterable {
    case message, traditional, feedback
    case alreadySelected = "already_selected"
    case displayMessage = "display_message"
    case sessionID = "session_id"
    case originalMessageID = "original_message_id"
    case originalChatID = "original_chat_id"
    case choiceSelection = "choice_selection"
  }

  /// 保留合法字符串或整数来源身份，同时拒绝布尔、容器和小数 ID。
  public init(from decoder: Decoder) throws {
    let fields = try AgentConversationCallbackFields.object(
      decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)))
    let c = try decoder.container(keyedBy: CodingKeys.self)
    message = try c.decode(String.self, forKey: .message)
    alreadySelected = try c.decode(Bool.self, forKey: .alreadySelected)
    displayMessage = try c.decode(String.self, forKey: .displayMessage)
    traditional = try c.decode(Bool.self, forKey: .traditional)
    sessionID = try c.decodeIfPresent(String.self, forKey: .sessionID)
    originalMessageID = fields[CodingKeys.originalMessageID.rawValue]
    originalChatID = fields[CodingKeys.originalChatID.rawValue]
    choiceSelection = try c.decodeIfPresent(
      AgentConversationSelection.self, forKey: .choiceSelection)
    feedback = try c.decodeIfPresent(AgentConversationChoiceFeedback.self, forKey: .feedback)
    for id in [originalMessageID, originalChatID].compactMap({ $0 }) {
      switch id {
      case .string, .null: break
      case .number(let value) where value.isFinite && value.rounded() == value: break
      default: throw AgentConversationError.invalidCallback
      }
    }
  }
}

/// 一次按钮提交的不可变身份；失败可释放，成功效果只能消费一次。
public struct AgentConversationCallbackTransaction: Equatable, Sendable {
  public let id: String
  public let sessionID: String
  public let choiceID: String
  public let messageUIID: String
  public let callbackData: String
  let scopeID: String
  var recoveryID: String?
}

/// 已领取的续发命令；字段由真实回执与原选择来源构造。
public struct AgentConversationFollowUp: Equatable, Sendable {
  public let effectID: String
  public let payload: [String: JSONValue]
  let transaction: AgentConversationCallbackTransaction
  let wireID: String
  let epoch: String?
  let traditional: Bool
  let selectionID: String?
  var turnID: String?
}

/// 卡片只允许用户主动核对。传统命令须先读取原轮次，已经准入的命令只能查记录。
public enum AgentChoiceRecovery: Sendable, Equatable {
  case recheck
  case verifyTurn(String)
  case readOnly
}

/// 只领取网络效果，Store 不再根据多个布尔分支重建选择状态。
public enum AgentConversationCallbackOutcome: Equatable, Sendable {
  case followUp(AgentConversationFollowUp)
  case feedbackOnly, rejected
}

extension AgentConversationAdapter {
  /// 结束本次请求的选择归属，只有未获成功终态的操作才留在本账号内存中。
  mutating func finishChoice(_ state: inout RequestState, interrupted: Bool) {
    guard let command = state.choice else { return }
    state.choice = nil
    guard interrupted, command.transaction.sessionID == sessionID,
      command.transaction.scopeID == scopeID, command.epoch == displayEpoch
    else { return }
    interruptedChoices[sessionID, default: [:]][command.transaction.choiceID] = command
  }

  /// 离开会话前也计入尚未取得轮次的请求，使旧服务的中断选择仍有返回入口。
  public var hasRecoverableChoice: Bool {
    interruptedChoices[sessionID]?.isEmpty == false
      || requests.values.contains { $0.open && $0.choice != nil }
  }

  /// 只有当前实例中仍未绑定服务端身份的已登记轮次可复查。
  func isUnboundChoiceTurn(_ id: String) -> Bool {
    guard let history = histories[sessionID] else { return false }
    return history.pending.contains(id) && history.servers[id] == nil
  }

  /// 核对服务端消息身份及当前卡片，防止旧按钮在被替换的消息上续发。
  public func choiceRecovery(
    choiceID: String, messageUIID: String, messages: [AgentConversationMessage]
  ) -> AgentChoiceRecovery? {
    guard let command = interruptedChoices[sessionID]?[choiceID], command.epoch == displayEpoch,
      command.transaction.scopeID == scopeID, command.transaction.sessionID == sessionID,
      let row = messages.first(where: {
        $0.id == messageUIID && $0.wireID == command.wireID && $0.role == "assistant"
      }),
      let card = row.choices.first(where: { $0.id == choiceID })
    else { return nil }
    let buttons = card.buttons + card.buttonRows.flatMap { $0 }
    let hasOriginal = buttons.contains { $0.callbackData == command.transaction.callbackData }
    guard row.choices.filter({ $0.id == choiceID }).count == 1,
      command.turnID.map(isUnboundChoiceTurn) ?? true
    else { return .readOnly }
    if command.traditional {
      guard hasOriginal else { return .readOnly }
      return command.turnID.map(AgentChoiceRecovery.verifyTurn) ?? .readOnly
    }
    guard case .object(let selection) = command.payload["choice_selection"],
      card.selectedValue == nil
        || card.selectedValue.map(JSONValue.string) == selection["selected_value"],
      card.selectedLabel == nil
        || card.selectedLabel.map(JSONValue.string) == selection["selected_label"]
    else { return .readOnly }
    // 回执可以移除全部按钮。仅在原选值和文案仍明确匹配时复查已保存的选择。
    if !hasOriginal {
      guard buttons.isEmpty, card.status == "selected", card.selectedValue?.isEmpty == false,
        card.selectedLabel?.isEmpty == false
      else { return .readOnly }
    }
    return .recheck
  }

  /// 现代选择只复查原回调，新事务不解除普通按钮的消费标记。
  public mutating func beginChoiceRecheck(
    choiceID: String, messageUIID: String, messages: [AgentConversationMessage]
  ) -> AgentConversationCallbackTransaction? {
    guard callbackTransactions[choiceID] == nil,
      choiceRecovery(choiceID: choiceID, messageUIID: messageUIID, messages: messages) == .recheck,
      let command = interruptedChoices[sessionID]?[choiceID]
    else { return nil }
    let transaction = AgentConversationCallbackTransaction(
      id: UUID().uuidString, sessionID: sessionID,
      choiceID: choiceID, messageUIID: messageUIID, callbackData: command.transaction.callbackData,
      scopeID: scopeID, recoveryID: command.effectID)
    callbackTransactions[choiceID] = transaction
    return transaction
  }

  /// 将已核准的续发效果绑定至唯一请求，防止并发任务重用同一效果。
  public mutating func registerFollowUp(
    _ command: AgentConversationFollowUp, assistantUIID: String,
    messages: inout [AgentConversationMessage]
  ) -> AgentConversationRunContext? {
    guard readyChoices[command.effectID] == command, command.transaction.sessionID == sessionID,
      command.transaction.scopeID == scopeID, command.epoch == displayEpoch,
      command.turnID.map(isUnboundChoiceTurn) ?? true
    else { return nil }
    readyChoices.removeValue(forKey: command.effectID)
    let context = registerRequest(assistantUIID: assistantUIID, messages: &messages)
    requests[context.runID]?.choice = command
    return context
  }

  /// 只接受刚完成合并、只查询原轮次的空闲快照。传统命令不再通过回调翻译。
  public mutating func resumeTraditionalChoice(
    choiceID: String, turnID: String, snapshot: AgentHistorySnapshot,
    messages: [AgentConversationMessage]
  ) -> AgentConversationFollowUp? {
    guard let original = interruptedChoices[sessionID]?[choiceID], original.traditional,
      let metadata = snapshot.metadata, metadata.epoch == displayEpoch,
      metadata.revision == displayRevision, metadata.receipts.count == 1,
      metadata.receipts.first?.clientID == turnID, snapshot.hasUnknownReceipt,
      snapshot.detail.sessionID == sessionID, !snapshot.detail.isProcessing,
      let row = snapshot.detail.messages.first(where: { $0.wireID == original.wireID }),
      let current = messages.first(where: { $0.wireID == original.wireID }),
      current.choices == row.choices, !hasOpenRequests, callbackTransactions.isEmpty,
      choiceRecovery(choiceID: choiceID, messageUIID: current.id, messages: messages)
        == .verifyTurn(turnID)
    else { return nil }
    let command = AgentConversationFollowUp(
      effectID: UUID().uuidString, payload: original.payload,
      transaction: original.transaction, wireID: original.wireID, epoch: original.epoch,
      traditional: true, selectionID: nil, turnID: turnID)
    interruptedChoices[sessionID]?.removeValue(forKey: choiceID)
    readyChoices[command.effectID] = command
    return command
  }

  /// 同一会话同一选择只允许一个在途或已消费事务，避免双击重复执行。
  public mutating func beginCallback(
    choiceID: String, messageUIID: String, callbackData: String
  ) -> AgentConversationCallbackTransaction? {
    guard !choiceID.isEmpty, !callbackData.isEmpty,
      callbackTransactions[choiceID] == nil, !consumedChoices.contains(choiceID),
      interruptedChoices[sessionID]?[choiceID] == nil
    else { return nil }
    let transaction = AgentConversationCallbackTransaction(
      id: UUID().uuidString, sessionID: sessionID, choiceID: choiceID,
      messageUIID: messageUIID, callbackData: callbackData, scopeID: scopeID)
    callbackTransactions[choiceID] = transaction
    return transaction
  }

  /// 网络拒绝、取消或解码失败后释放仍属当前会话的事务，允许用户明确重试。
  public mutating func cancelCallback(transaction: AgentConversationCallbackTransaction) {
    if callbackTransactions[transaction.choiceID] == transaction {
      callbackTransactions.removeValue(forKey: transaction.choiceID)
    }
  }

  /// 验证回执归属后一次性推进卡片状态及续发效果；旧会话或重复结果不修改消息。
  public mutating func applyCallback(
    _ data: AgentConversationCallbackData, transaction: AgentConversationCallbackTransaction,
    messages: inout [AgentConversationMessage], selectionID: String? = nil
  ) throws -> AgentConversationCallbackOutcome {
    let prior = interruptedChoices[sessionID]?[transaction.choiceID]
    guard callbackTransactions[transaction.choiceID] == transaction,
      transaction.scopeID == scopeID, transaction.sessionID == sessionID,
      transaction.recoveryID == prior?.effectID,
      prior != nil || !consumedChoices.contains(transaction.choiceID)
    else { return .rejected }
    guard let message = messages.firstIndex(where: { $0.id == transaction.messageUIID }),
      let choice = messages[message].choices.firstIndex(where: { $0.id == transaction.choiceID }),
      prior != nil
        || messages[message].choices[choice].buttons.contains(where: {
          $0.callbackData == transaction.callbackData
        })
        || messages[message].choices[choice].buttonRows.flatMap({ $0 }).contains(where: {
          $0.callbackData == transaction.callbackData
        })
    else { throw AgentConversationError.invalidCallback }
    if let session = data.sessionID, session != sessionID {
      throw AgentConversationError.invalidCallback
    }
    if let feedback = data.feedback, feedback.requestID != transaction.choiceID {
      throw AgentConversationError.invalidCallback
    }
    if let selection = data.choiceSelection, selection.choiceID != transaction.choiceID {
      throw AgentConversationError.invalidCallback
    }
    // Agent 回调必须带完整归属和选择收据；传统回调则由来源消息/会话维持上下文。
    if !data.traditional
      && (data.sessionID != sessionID || data.feedback == nil || data.choiceSelection == nil)
    {
      throw AgentConversationError.invalidCallback
    }
    guard
      data.alreadySelected || !data.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      throw AgentConversationError.invalidCallback
    }
    if let feedback = data.feedback, let selection = data.choiceSelection {
      guard feedback.selectedLabel == selection.selectedLabel,
        feedback.selectedValue == selection.selectedValue,
        feedback.selectedDescription == selection.selectedDescription
      else { throw AgentConversationError.invalidCallback }
    }
    let fallback =
      messages[message].choices[choice].buttons.first(where: {
        $0.callbackData == transaction.callbackData
      })
      ?? messages[message].choices[choice].buttonRows.flatMap({ $0 }).first(where: {
        $0.callbackData == transaction.callbackData
      })
    let old = messages[message].choices[choice]
    var merged = try JSONDecoder().decode(
      [String: JSONValue].self, from: JSONEncoder().encode(old))
    for key in [
      "title", "prompt", "buttons", "button_rows", "selected_label", "selected_value",
      "selected_description",
    ] {
      // Dictionary 的 .null 是真实值，只有键缺省时才向后回退。
      if let value = data.feedback?.fields[key] ?? data.choiceSelection?.fields[key] {
        merged[key] = value
      }
    }
    if merged["selected_label"] == nil || merged["selected_label"] == .null,
      let fallback
    {
      merged["selected_label"] = .string(fallback.label)
    }
    merged["status"] = .string("selected")
    let proposedChoice = try JSONDecoder().decode(
      AgentConversationChoice.self, from: JSONEncoder().encode(merged))
    var payload: [String: JSONValue] = [
      "text": .string(data.message), "display_text": .string(data.displayMessage),
      "session_id": .string(sessionID), "echo_user": .bool(false),
      "original_message_id": data.originalMessageID ?? .string(messages[message].wireID),
    ]
    if let originalChatID = data.originalChatID { payload["original_chat_id"] = originalChatID }
    if let selection = data.choiceSelection {
      payload["choice_selection"] = .object(selection.fields)
    }
    if let prior {
      guard !data.traditional, prior.selectionID == selectionID,
        choiceRecovery(
          choiceID: transaction.choiceID, messageUIID: transaction.messageUIID, messages: messages)
          == .recheck,
        case .object(let previous) = prior.payload["choice_selection"],
        let selection = data.choiceSelection,
        previous["selected_value"] == selection.fields["selected_value"],
        previous["selected_label"] == selection.fields["selected_label"],
        data.alreadySelected || prior.payload == payload
      else { throw AgentConversationError.invalidCallback }
    }
    // 所有可能失败的解码和最终卡片构造都已完成，再一次性提交状态及效果资格。
    messages[message].choices[choice] = proposedChoice
    consumedChoices.insert(transaction.choiceID)
    callbackTransactions.removeValue(forKey: transaction.choiceID)
    interruptedChoices[sessionID]?.removeValue(forKey: transaction.choiceID)
    if data.alreadySelected { return .feedbackOnly }
    let command = AgentConversationFollowUp(
      effectID: transaction.id, payload: payload,
      transaction: transaction, wireID: messages[message].wireID, epoch: displayEpoch,
      traditional: data.traditional, selectionID: selectionID, turnID: prior?.turnID)
    readyChoices[command.effectID] = command
    return .followUp(command)
  }
}
