import Foundation
import MoviePilotAPI
import MoviePilotCore

/// 只为当前管理员提供模板接口，预览许可随编辑会话销毁。
@MainActor
public final class NoticeService {
  private let session: NativeSession
  private let root = ["system", "notification", "template"]
  private var reviewed: NoticeInput?

  /// 绑定原始实例，切换实例后不再复用。
  public init(session: NativeSession) { self.session = session }

  /// 每次请求前后检查权限与会话有效性。
  private func request<T: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> T {
    do {
      return try await session.request(endpoint, as: T.self, requiring: .init(category: .admin))
        .value
    } catch APIError.httpStatus(409) { throw NoticeFailure.stale }
  }

  /// 从同一次读取取得完整配置和该场景的默认值。
  public func load(_ scene: NoticeScene) async throws -> NoticeContext {
    reviewed = nil
    let context: NoticeContext = try await request(
      APIEndpoint(path: root + [scene.rawValue, "context"]))
    return try context.checked(for: scene)
  }

  /// 分页查找真实业务记录，不把媒体类型为空解释为已选过滤条件。
  public func options(_ scene: NoticeScene, query: String, media: String, page: Int) async throws
    -> NoticeOptions
  {
    guard page > 0, query.unicodeScalars.count <= 100, ["", "电影", "电视剧", "音乐"].contains(media)
    else { throw NoticeFailure.invalid }
    var items = [
      URLQueryItem(name: "query", value: query), .init(name: "page", value: String(page)),
      .init(name: "count", value: "20"),
    ]
    if !media.isEmpty { items.append(.init(name: "media_type", value: media)) }
    let list: NoticeOptions = try await request(
      APIEndpoint(path: root + [scene.rawValue, "context", "options"], query: items))
    guard list.page == page, list.count == 20, list.total >= list.items.count,
      list.items.count <= 20,
      Set(list.items.map(\.id)).count == list.items.count, list.items.allSatisfy({ !$0.id.isEmpty })
    else { throw NoticeFailure.invalid }
    return list
  }

  /// 保存无需预览，回执前后版本、完整场景和值都必须符合本次提交。
  public func save(_ scene: NoticeScene, draft: NoticeDraft, base: NoticeConfiguration) async throws
    -> NoticeContext
  {
    reviewed = nil
    let sent = try base.updating(scene, draft: draft)
    let receipt: NoticeReceipt = try await request(
      APIEndpoint(
        path: ["system", "setting", "NotificationTemplates"], method: .post,
        query: [.init(name: "expected_revision", value: base.revision)],
        body: JSONEncoder().encode(sent)))
    do {
      let latest = try await load(scene)
      try receipt.confirm(base: base, sent: sent, readback: latest.configuration)
      return latest
    } catch { throw NoticeFailure.unconfirmed }
  }

  /// 只缓存本轮有效的输入，修改后重新预览。
  public func preview(_ input: NoticeInput) async throws -> NoticePreview {
    reviewed = nil
    let result: NoticePreview = try await request(
      APIEndpoint(path: root + ["preview"], method: .post, body: input.body(test: false)))
    _ = try result.checked()
    if result.valid { reviewed = input }
    return result
  }

  /// 消耗一次明确确认的试发，网络超时或响应矛盾都不自动重发。
  public func test(_ input: NoticeInput) async throws -> NoticeTestResult {
    let allowed = reviewed
    reviewed = nil
    guard input == allowed else { throw NoticeFailure.invalid }
    let result: NoticeTestResult = try await request(
      APIEndpoint(path: root + ["test"], method: .post, body: input.body(test: true)))
    _ = try result.preview.checked()
    guard !result.accepted || result.preview.valid else { throw NoticeFailure.invalid }
    return result
  }
}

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
