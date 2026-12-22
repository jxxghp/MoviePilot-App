import Foundation

/// 服务端停止回执的严格合同；合法 false 表示没有活动任务，不能将 HTTP 成功直接解释为已停止。
public struct AgentConversationStopResult: Decodable, Equatable, Sendable {
  public let stopped: Bool

  /// 必需的 stopped 仅接受布尔值；不解释未来附加元数据，缺省、空值和数值不能伪造确认。
  public init(from decoder: Decoder) throws {
    let value = try JSONValue(from: decoder)
    guard case .object(let fields) = value,
      case .bool(let stopped) = fields["stopped"]
    else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "停止会话任务回执格式错误"))
    }
    self.stopped = stopped
  }
}
