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

  /// 映射选择反馈合同。
  private enum CodingKeys: String, CodingKey {
    case title, prompt, buttons
    case requestID = "request_id"
    case selectedLabel = "selected_label"
    case selectedValue = "selected_value"
    case selectedDescription = "selected_description"
    case buttonRows = "button_rows"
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

  /// 映射后端选择快照合同。
  private enum CodingKeys: String, CodingKey {
    case title, prompt, buttons
    case choiceID = "choice_id"
    case selectedLabel = "selected_label"
    case selectedValue = "selected_value"
    case selectedDescription = "selected_description"
    case buttonRows = "button_rows"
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
  private enum CodingKeys: String, CodingKey {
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
    let c = try decoder.container(keyedBy: CodingKeys.self)
    message = try c.decode(String.self, forKey: .message)
    alreadySelected = try c.decode(Bool.self, forKey: .alreadySelected)
    displayMessage = try c.decode(String.self, forKey: .displayMessage)
    traditional = try c.decode(Bool.self, forKey: .traditional)
    sessionID = try c.decodeIfPresent(String.self, forKey: .sessionID)
    originalMessageID = try c.decodeIfPresent(JSONValue.self, forKey: .originalMessageID)
    originalChatID = try c.decodeIfPresent(JSONValue.self, forKey: .originalChatID)
    choiceSelection = try c.decodeIfPresent(
      AgentConversationSelection.self, forKey: .choiceSelection)
    feedback = try c.decodeIfPresent(AgentConversationChoiceFeedback.self, forKey: .feedback)
    for id in [originalMessageID, originalChatID].compactMap({ $0 }) {
      switch id {
      case .string: break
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
}

/// 已领取的续发命令；字段由真实回执与原选择来源构造。
public struct AgentConversationFollowUp: Equatable, Sendable {
  public let effectID: String
  public let payload: [String: JSONValue]
}

/// 只领取网络效果，Store 不再根据多个布尔分支重建选择状态。
public enum AgentConversationCallbackOutcome: Equatable, Sendable {
  case followUp(AgentConversationFollowUp)
  case feedbackOnly, rejected
}

extension AgentConversationAdapter {
  /// 同一会话同一选择只允许一个在途或已消费事务，避免双击重复执行。
  public mutating func beginCallback(
    choiceID: String, messageUIID: String, callbackData: String
  ) -> AgentConversationCallbackTransaction? {
    guard !choiceID.isEmpty, !callbackData.isEmpty,
      callbackTransactions[choiceID] == nil, !consumedChoices.contains(choiceID)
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
    messages: inout [AgentConversationMessage]
  ) throws -> AgentConversationCallbackOutcome {
    guard callbackTransactions[transaction.choiceID] == transaction,
      transaction.scopeID == scopeID, transaction.sessionID == sessionID,
      !consumedChoices.contains(transaction.choiceID)
    else { return .rejected }
    guard let message = messages.firstIndex(where: { $0.id == transaction.messageUIID }),
      let choice = messages[message].choices.firstIndex(where: { $0.id == transaction.choiceID }),
      messages[message].choices[choice].buttons.contains(where: {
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
    messages[message].choices[choice] = AgentConversationChoice(
      id: old.id, title: data.feedback?.title ?? data.choiceSelection?.title ?? old.title,
      prompt: data.feedback?.prompt ?? data.choiceSelection?.prompt ?? old.prompt,
      buttons: data.feedback?.buttons ?? data.choiceSelection?.buttons ?? old.buttons,
      buttonRows: data.feedback?.buttonRows ?? data.choiceSelection?.buttonRows ?? old.buttonRows,
      status: "selected",
      selectedLabel: data.feedback?.selectedLabel ?? data.choiceSelection?.selectedLabel
        ?? fallback?.label,
      selectedValue: data.feedback?.selectedValue ?? data.choiceSelection?.selectedValue,
      selectedDescription: data.feedback?.selectedDescription
        ?? data.choiceSelection?.selectedDescription)
    consumedChoices.insert(transaction.choiceID)
    callbackTransactions.removeValue(forKey: transaction.choiceID)
    if data.alreadySelected { return .feedbackOnly }
    var payload: [String: JSONValue] = [
      "text": .string(data.message), "display_text": .string(data.displayMessage),
      "session_id": .string(sessionID), "echo_user": .bool(false),
      "original_message_id": data.originalMessageID ?? .string(messages[message].wireID),
    ]
    if let originalChatID = data.originalChatID { payload["original_chat_id"] = originalChatID }
    if let selection = data.choiceSelection {
      payload["choice_selection"] = try JSONDecoder().decode(
        JSONValue.self, from: JSONEncoder().encode(selection))
    }
    return .followUp(.init(effectID: transaction.id, payload: payload))
  }
}
