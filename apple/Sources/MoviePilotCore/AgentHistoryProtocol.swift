import CoreFoundation
import Foundation

/// 只描述已公开的展示回执。准入本身不代表展示已提交。
struct AgentHistoryReceipt: Sendable, Equatable {
  let clientID: String
  let serverID: String?
  let messageIDs: [String]
  let commitRevision: String?

  /// 验证状态专属字段以及提交水位。未知输入不能携带任何服务端映射。
  init(_ fields: [String: Any], revision: String) throws {
    guard let id = fields["client_turn_id"] as? String, AgentHistoryProtocol.isUUID(id),
      let state = fields["display_state"] as? String
    else { throw AgentConversationError.invalidEvent }
    clientID = id
    if state == "unknown" {
      guard fields.count == 2 else { throw AgentConversationError.invalidEvent }
      serverID = nil
      messageIDs = []
      commitRevision = nil
      return
    }
    guard fields.count == 5, let server = fields["server_turn_id"] as? String,
      AgentHistoryProtocol.isUUID(server), let ids = fields["message_ids"] as? [String]
    else { throw AgentConversationError.invalidEvent }
    serverID = server
    messageIDs = ids
    switch state {
    case "accepted":
      guard ids.isEmpty, fields["commit_revision"] is NSNull else {
        throw AgentConversationError.invalidEvent
      }
      commitRevision = nil
    case "committed":
      guard let committed = fields["commit_revision"] as? String,
        AgentHistoryProtocol.isRevision(committed),
        !AgentHistoryProtocol.older(revision, than: committed),
        !ids.isEmpty, ids.allSatisfy({ !$0.isEmpty }), Set(ids).count == ids.count
      else { throw AgentConversationError.invalidEvent }
      commitRevision = committed
    default: throw AgentConversationError.invalidEvent
    }
  }
}

/// 同次 GET 所见的会话实例、展示版本和有序回执。
struct AgentHistoryMetadata: Sendable, Equatable {
  let epoch: String
  let revision: String
  let receipts: [AgentHistoryReceipt]

  /// 拒绝遗漏、乱序和重复映射，不能用额外回执替别的本地输入销账。
  init(_ value: Any?, requested: [String]) throws {
    try AgentHistoryProtocol.checkQuery(requested)
    guard let fields = value as? [String: Any], fields.count == 4,
      AgentHistoryProtocol.isVersionTwo(fields["version"]),
      let epoch = fields["display_epoch"] as? String, AgentHistoryProtocol.isUUID(epoch),
      let revision = fields["display_revision"] as? String,
      AgentHistoryProtocol.isRevision(revision),
      let raw = fields["turn_receipts"] as? [[String: Any]], raw.count == requested.count
    else { throw AgentConversationError.invalidEvent }
    self.epoch = epoch
    self.revision = revision
    receipts = try raw.map { try AgentHistoryReceipt($0, revision: revision) }
    let servers = receipts.compactMap(\.serverID)
    guard receipts.map(\.clientID) == requested, Set(servers).count == servers.count
    else { throw AgentConversationError.invalidEvent }
    // 选择反馈和续流分开提交，可以引用同一条回显。同一次提交内的归属必须唯一。
    var assigned: [String: Set<String>] = [:]
    for receipt in receipts {
      guard let commit = receipt.commitRevision else { continue }
      for id in receipt.messageIDs {
        guard assigned[commit, default: []].insert(id).inserted else {
          throw AgentConversationError.invalidEvent
        }
      }
    }
  }
}

/// 版本 2 流中的轮次提示仅绑定身份和水位，最终以历史查询确认。
struct AgentHistoryTurn: Sendable {
  let epoch: String
  let revision: String
  let receipt: AgentHistoryReceipt
  let inputID: String?

  /// 只有明确的重放可以携带已提交回执，补充事件必须是原始准入。
  init(_ value: Any?, steering: Bool) throws {
    guard var raw = value as? [String: Any],
      let epoch = raw.removeValue(forKey: "display_epoch") as? String,
      AgentHistoryProtocol.isUUID(epoch),
      let revision = raw.removeValue(forKey: "display_revision") as? String,
      AgentHistoryProtocol.isRevision(revision),
      let replay = raw.removeValue(forKey: "replayed") as? NSNumber,
      CFGetTypeID(replay) == CFBooleanGetTypeID(), !steering || !replay.boolValue
    else { throw AgentConversationError.invalidEvent }
    self.epoch = epoch
    self.revision = revision
    if let input = raw.removeValue(forKey: "input_message_id") {
      guard let id = input as? String, !id.isEmpty else {
        throw AgentConversationError.invalidEvent
      }
      inputID = id
    } else {
      inputID = nil
    }
    receipt = try AgentHistoryReceipt(raw, revision: revision)
    guard receipt.serverID != nil, receipt.commitRevision == nil || replay.boolValue,
      receipt.commitRevision == nil || inputID.map(receipt.messageIDs.contains) != false
    else { throw AgentConversationError.invalidEvent }
  }
}

/// 会话详情与同次读取的元数据始终作为整体提交给归约器。
public struct AgentHistorySnapshot: Sendable {
  public let detail: AgentConversationHistory
  let metadata: AgentHistoryMetadata?
  public let allowsContinuation: Bool
  private let hasReplyAddress: Bool

  /// 仅接受本次新建的当前账号 Web 副本，拒绝旧会话、空会话和携带原渠道回复地址的结果。
  public func isContinuation(seed: String, userID: String, sourceEpoch: String) -> Bool {
    guard let metadata, metadata.epoch != sourceEpoch else { return false }
    return detail.clientSessionID == seed && detail.sessionID.hasPrefix("web-agent:\(userID):")
      && detail.access.userID == userID && detail.access.channel == "WebAgent"
      && !hasReplyAddress && !detail.isProcessing && !detail.messages.isEmpty
  }

  /// 无记录只提示用户重新读取，不自动重发。
  public var hasUnknownReceipt: Bool { metadata?.receipts.contains { $0.serverID == nil } == true }

  /// 保留旧服务的解码结果，未协商时不能推断版本或模拟回执。
  public init(legacy detail: AgentConversationHistory) {
    self.detail = detail
    metadata = nil
    allowsContinuation = false
    hasReplyAddress = false
  }

  /// 校验完整会话后再解析普通消息，禁止未知字段绕过敏感输出隔离。
  public init(response: Data, requested: [String], allowsContinuation: Bool = false) throws {
    var fields = try AgentHistoryProtocol.data(response)
    let strings: Set<String> = [
      "client_session_id", "title", "channel", "source", "user_id", "username", "original_chat_id",
      "created_at", "updated_at",
    ]
    guard
      Set(fields.keys).isSubset(
        of: strings.union([
          "id", "message_count", "session_id", "messages", "is_processing", "history_meta",
        ])),
      let rows = fields["messages"] as? [[String: Any]]
    else { throw AgentConversationError.invalidEvent }
    for key in strings where fields[key] != nil && !(fields[key] is NSNull) {
      guard fields[key] is String else { throw AgentConversationError.invalidEvent }
    }
    for key in ["id", "message_count"] where fields[key] != nil {
      if key == "id", fields[key] is NSNull { continue }
      guard let value = fields[key] as? NSNumber, AgentHistoryProtocol.isInteger(value),
        key != "message_count" || value.int64Value >= 0
      else { throw AgentConversationError.invalidEvent }
    }
    metadata = try AgentHistoryMetadata(
      fields.removeValue(forKey: "history_meta"), requested: requested)
    self.allowsContinuation = allowsContinuation
    hasReplyAddress = fields["original_chat_id"] is String
    for row in rows { try AgentConversationEventValidation.message(row) }
    detail = try JSONDecoder().decode(
      AgentConversationHistory.self, from: JSONSerialization.data(withJSONObject: fields))
    guard !detail.sessionID.isEmpty, Set(detail.messages.map(\.wireID)).count == rows.count
    else { throw AgentConversationError.invalidEvent }
  }
}

/// 固定协议的能力、请求和反馈校验，不读取账号或触发网络副作用。
public enum AgentHistoryProtocol {
  /// 保留原始 JSON 数值类型，避免布尔或浮点版本号被宽松转换为整数。
  static func isInteger(_ number: NSNumber) -> Bool {
    CFGetTypeID(number) != CFBooleanGetTypeID()
      && !["f", "d"].contains(String(cString: number.objCType))
  }

  /// 仅接受 JSON 整数 2。
  static func isVersionTwo(_ value: Any?) -> Bool {
    guard let number = value as? NSNumber else { return false }
    return isInteger(number) && number.stringValue == "2"
  }

  /// UUID 必须已经是规范小写形式。
  static func isUUID(_ value: String) -> Bool {
    UUID(uuidString: value)?.uuidString.lowercased() == value
  }

  /// 水位允许任意位数的非负十进制整数，不接受前导零。
  static func isRevision(_ value: String) -> Bool {
    value == "0"
      || (!value.isEmpty && !value.hasPrefix("0")
        && value.utf8.allSatisfy { (48...57).contains($0) })
  }

  /// 以长度及字典序比较已校验的水位，避免大整数截断。
  static func older(_ lhs: String, than rhs: String) -> Bool {
    lhs.utf8.count == rhs.utf8.count ? lhs < rhs : lhs.utf8.count < rhs.utf8.count
  }

  /// 在发出 GET 前拒绝重复或过量的轮次参数。
  public static func checkQuery(_ ids: [String]) throws {
    guard ids.count <= 100, Set(ids).count == ids.count, ids.allSatisfy(isUUID) else {
      throw AgentConversationError.invalidEvent
    }
  }

  /// 版本字段需要按原始 JSON 类型验证，先显式拆解成功信封再处理其数据。
  static func data(_ response: Data) throws -> [String: Any] {
    guard let envelope = try JSONSerialization.jsonObject(with: response) as? [String: Any],
      let success = envelope["success"] as? NSNumber, CFGetTypeID(success) == CFBooleanGetTypeID(),
      envelope["message"] is String
    else { throw AgentConversationError.invalidEvent }
    if !success.boolValue { throw AgentHistoryFailure.refused }
    guard let data = envelope["data"] as? [String: Any] else {
      throw AgentConversationError.invalidEvent
    }
    return data
  }

  /// 只有明确空数组才选择旧协议，能力端点不存在由网络层单独辨认。
  public static func supported(response: Data) throws -> Bool {
    let data = try data(response)
    guard data.count == 1, let versions = data["history_versions"] as? [Any],
      versions.isEmpty || (versions.count == 1 && isVersionTwo(versions.first))
    else { throw AgentConversationError.invalidEvent }
    return !versions.isEmpty
  }
}

/// 业务明确拒绝和传输中断分别处理，均不重放已提交的输入。
public enum AgentHistoryFailure: Error, Sendable {
  case refused
}
