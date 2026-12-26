import Foundation

/// 全局通知设置的校验、冲突和确认错误。
public enum NoticeFailure: Error, Sendable {
  case invalid, unconfirmed, stale
}

/// 只允许明确的 null 使用默认值，错误或缺项时禁止保存。
public struct NoticeSetting<Value: Decodable & Sendable>: Decodable, Sendable {
  public let value: Value?

  /// 设置读取响应必须包含 value。
  private enum CodingKeys: CodingKey { case value }

  /// 对比服务端未配置与错误响应。
  public init(from decoder: Decoder) throws {
    let box = try decoder.container(keyedBy: CodingKeys.self)
    value = try box.decode(Value?.self, forKey: .value)
  }
}

/// 兼容单个对象和多个发送时段，空列表表示全天允许发送。
public struct NoticeSchedule: Codable, Equatable, Sendable {
  public var windows: [ChannelNotificationSendTime]

  /// 未配置时在表单中展示一个全天窗口。
  public init(_ windows: [ChannelNotificationSendTime] = [.init()]) {
    self.windows = windows.isEmpty ? [.init()] : windows
  }

  /// 保留历史配置的秒数，运行时按分钟匹配，不允许非法时钟。
  public var valid: Bool {
    !windows.isEmpty
      && windows.allSatisfy { window in
        [window.start, window.end].allSatisfy {
          $0.wholeMatch(of: /(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?/) != nil
        }
      }
  }

  /// 任一时段损坏时拒绝整个快照，防止后续保存丢失窗口。
  public init(from decoder: Decoder) throws {
    let box = try decoder.singleValueContainer()
    if let item = try? box.decode(ChannelNotificationSendTime.self) {
      self.init([item])
    } else {
      self.init(try box.decode([ChannelNotificationSendTime].self))
    }
    guard valid else { throw NoticeFailure.invalid }
  }

  /// 单时段按 Web 常用格式发送，多时段保留次序。
  public func encode(to encoder: Encoder) throws {
    guard valid else { throw NoticeFailure.invalid }
    var box = encoder.singleValueContainer()
    if windows.count == 1 { try box.encode(windows[0]) } else { try box.encode(windows) }
  }
}

/// 全局设置只有两项读取、校验都通过才能进入编辑。
public struct NoticeSettings: Equatable, Sendable {
  public var switches: [GlobalNotificationSwitchRecord]
  public var time: NoticeSchedule

  /// 拒绝重复消息类型，保留所有已配置项及其顺序。
  public init(switches: [GlobalNotificationSwitchRecord]?, time: NoticeSchedule?) throws {
    let all = GlobalNotificationSwitchRecord.mergeWithDefaults(switches)
    let clock = time ?? NoticeSchedule()
    guard Set(all.map(\.type)).count == all.count, clock.valid else { throw NoticeFailure.invalid }
    self.switches = all
    self.time = clock
  }
}
