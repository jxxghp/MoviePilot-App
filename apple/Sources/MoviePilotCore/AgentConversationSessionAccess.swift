import Foundation

/// 历史目录和详情共用的归属提示；管理员的查看权限不代表可以替其他渠道身份继续对话。
public struct AgentConversationSessionAccess: Codable, Equatable, Sendable {
  public let userID: String?
  public let channel: String?
  private let hasOwnerMetadata: Bool

  /// 与后端公开的会话归属字段保持一致。
  private enum CodingKeys: String, CodingKey {
    case userID = "user_id"
    case channel
  }

  /// 区分旧服务缺省归属与明确无主的只读记录，不根据渠道名猜测用户身份。
  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    hasOwnerMetadata = fields.contains(.userID)
    userID = try fields.decodeIfPresent(String.self, forKey: .userID)
    channel = try fields.decodeIfPresent(String.self, forKey: .channel)
  }

  /// 原样保留归属缺省与显式 null 的区别，避免往返后把只读记录变成可继续。
  public func encode(to encoder: Encoder) throws {
    var fields = encoder.container(keyedBy: CodingKeys.self)
    if hasOwnerMetadata { try fields.encode(userID, forKey: .userID) }
    try fields.encodeIfPresent(channel, forKey: .channel)
  }

  /// 新协议只有精确所有者可以提交输入；缺省元数据的旧服务仍由服务端校验写入权限。
  public func canContinue(as userID: String) -> Bool {
    if let channel, !channel.isEmpty, channel != "WebAgent" { return false }
    return !hasOwnerMetadata || self.userID == userID
  }
}
