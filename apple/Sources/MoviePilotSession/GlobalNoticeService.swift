import Foundation
import MoviePilotAPI
import MoviePilotCore

/// 全局设置按键比较和回读，部分成功时仅更新已经确认的基线。
@MainActor
public struct GlobalNoticeService {
  private let session: NativeSession

  /// 绑定进入编辑器时的实例和用户。
  public init(session: NativeSession) { self.session = session }

  /// 业务状态及读写权限由统一会话检查。
  private func read<T: Decodable & Sendable>(_ key: String, as type: T.Type) async throws -> T? {
    try await session.request(
      APIEndpoint(path: ["system", "setting", key]), as: NoticeSetting<T>.self,
      requiring: .init(category: .admin)
    ).value.value
  }

  /// 读取失败时拒绝进入编辑器。
  public func load() async throws -> NoticeSettings {
    let items = try await read("NotificationSwitchs", as: [GlobalNotificationSwitchRecord].self)
    let clock = try await read("NotificationSendTime", as: NoticeSchedule.self)
    return try NoticeSettings(switches: items, time: clock)
  }

  /// 写入前核对原值。上次回执丢失但远端已匹配时不再发送。
  private func update<Value: Codable & Equatable & Sendable>(
    _ key: String, original: Value, next: Value, normalize: (Value?) throws -> Value
  ) async throws {
    let current = try normalize(try await read(key, as: Value.self))
    if current == next { return }
    guard current == original else { throw NoticeFailure.stale }
    let endpoint = try APIEndpoint(
      path: ["system", "setting", key], method: .post, body: JSONEncoder().encode(next))
    try await session.perform(endpoint, requiring: .init(category: .admin))
    let saved = try normalize(try await read(key, as: Value.self))
    guard saved == next else { throw NoticeFailure.unconfirmed }
  }

  /// 逐项提交，第二项失败后仍可保留第一项已经回读的结果。
  public func save(base: NoticeSettings, draft: NoticeSettings, confirmed: (NoticeSettings) -> Void)
    async throws
  {
    guard draft.time.valid, draft.switches.map({ $0.type }) == base.switches.map({ $0.type })
    else { throw NoticeFailure.invalid }
    var latest = base
    if draft.switches != base.switches {
      try await update("NotificationSwitchs", original: base.switches, next: draft.switches) {
        try NoticeSettings(switches: $0, time: nil).switches
      }
      latest.switches = draft.switches
      confirmed(latest)
    }
    if draft.time != base.time {
      try await update("NotificationSendTime", original: base.time, next: draft.time) {
        try NoticeSettings(switches: nil, time: $0).time
      }
      latest.time = draft.time
      confirmed(latest)
    }
  }
}
