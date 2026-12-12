import Foundation

/// 仅记录服务端已证明的会话等价身份，供停止门禁复用；不拥有消息或网络效果。
public struct AgentConversationSessionAliases: Sendable {
  private var aliases: [String: String] = [:]

  /// 每个认证作用域创建独立映射，未知身份保持原值。
  public init() {}

  /// 沿已证明关系解析完整链；环形或重复证明不能让解析无限循环。
  public func canonicalSession(_ id: String) -> String {
    var current = id
    var visited: Set<String> = []
    while visited.insert(current).inserted, let next = aliases[current] {
      current = next
    }
    return current
  }

  /// 采用通过当前请求归属验证的完整详情，错误证明不能改变停止归属。
  @discardableResult
  public mutating func remember(
    _ history: AgentConversationHistory, requestedSessionID: String
  ) -> Bool {
    guard history.resolves(requestedSessionID: requestedSessionID) else { return false }
    rememberProvenAlias(requestedSessionID, sessionID: history.sessionID)
    if let client = history.clientSessionID,
      !client.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      rememberProvenAlias(client, sessionID: history.sessionID)
    }
    return true
  }

  /// 真实 start 已被归约器接受后，记录该请求从客户端身份到规范身份的证明。
  public mutating func rememberAcceptedStart(previousSessionID: String, sessionID: String) {
    rememberProvenAlias(previousSessionID, sessionID: sessionID)
  }

  /// 合并规范身份的根节点，重复及反向证明只确认等价，不产生循环。
  private mutating func rememberProvenAlias(_ alias: String, sessionID: String) {
    let target = canonicalSession(sessionID)
    let source = canonicalSession(alias)
    guard source != target else { return }
    aliases[source] = target
    aliases[alias] = target
  }
}
