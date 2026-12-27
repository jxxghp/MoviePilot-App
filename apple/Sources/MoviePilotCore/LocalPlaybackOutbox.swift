import Foundation

/// 自有库进度只保留重放必需的标识、时间与顺序。凭证和实例地址仅在请求期间使用。
@MainActor
public final class LocalPlaybackOutbox {
  nonisolated public static let server = "MoviePilot Local"
  private let defaults: UserDefaults
  private let key: String
  private let post: @MainActor (Data) async -> (Int, Data)?
  private static var deliveries: [String: Task<Bool, Never>] = [:]

  /// 单条待确认报告，保留原会话与序号，禁止重新申请会话覆盖别的设备。
  private struct Entry: Codable, Equatable {
    let itemID: String
    let sourceID: String
    let sessionID: String
    let seq: UInt64
    let positionMs: Int64
    let durationMs: Int64?
    let state: String
    let updatedAt: Date

    /// 自有库只使用内部生成的标识，不允许文件地址、授权参数或外部路径落盘。
    var valid: Bool {
      [itemID, sourceID, sessionID].allSatisfy {
        !$0.isEmpty && $0.utf8.count <= 128
          && $0.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
              || $0 == 95 || $0 == 45
          }
      } && ["started", "playing", "paused", "stopped"].contains(state)
        && positionMs >= 0 && (durationMs ?? 0) >= 0
    }

    /// 按 V3 已有进度协议编码，客户端更新时间只用于本机过期判断。
    var body: Data? {
      var fields: [String: Any] = [
        "server": LocalPlaybackOutbox.server, "item_id": itemID, "media_source_id": sourceID,
        "play_session_id": sessionID, "seq": seq, "position_ms": positionMs, "state": state,
        "is_paused": state == "paused" || state == "stopped",
      ]
      if let durationMs, durationMs > 0 { fields["duration_ms"] = durationMs }
      return try? JSONSerialization.data(withJSONObject: fields)
    }
  }

  /// 固定实例和成员，传输函数由当前平台注入。未登录或无归属的记录不得补发。
  public init?(
    address: ServerAddress, accountID: Int, defaults: UserDefaults = .standard,
    post: @escaping @MainActor (Data) async -> (Int, Data)?
  ) {
    guard accountID > 0 else { return nil }
    self.defaults = defaults
    self.key = PlaybackQueueScope.storageKey(address: address, accountID: accountID) + ".local"
    self.post = post
    migrateStops(from: PlaybackQueueScope.storageKey(address: address, accountID: accountID))
  }

  /// 只迁移旧版同一成员的自有库停止记录，第三方记录仍由原上报器维护。
  private func migrateStops(from legacy: String) {
    guard let data = defaults.data(forKey: legacy),
      let entries = try? JSONDecoder().decode([PendingPlaybackStop].self, from: data),
      entries.contains(where: { $0.server == Self.server })
    else { return }
    for stop in entries where stop.server == Self.server {
      guard let seq = stop.seq, !pending().contains(where: { $0.itemID == stop.itemId }) else {
        continue
      }
      stage(
        itemID: stop.itemId, sourceID: stop.mediaSourceId, sessionID: stop.playSessionId,
        seq: seq, positionMs: stop.positionMs, durationMs: stop.durationMs, state: "stopped",
        now: Date(timeIntervalSince1970: Double(stop.updatedAtMs) / 1000))
    }
    let others = entries.filter { $0.server != Self.server }
    if others.isEmpty {
      defaults.removeObject(forKey: legacy)
    } else if let data = try? JSONEncoder().encode(others) {
      defaults.set(data, forKey: legacy)
    }
  }

  /// 同源提交一条进度。短超时防止下次打开影片时被离线报告长期阻塞。
  public convenience init?(
    address: ServerAddress, accountID: Int, request: URLRequest, session: URLSession
  ) {
    guard let url = request.url, address.contains(url),
      url.path == address.url.appendingPathComponent("api/v1/mediaserver/progress").path
    else { return nil }
    self.init(address: address, accountID: accountID) { body in
      var upload = request
      upload.timeoutInterval = 2
      upload.httpMethod = "POST"
      upload.setValue("application/json", forHTTPHeaderField: "Content-Type")
      upload.httpBody = body
      guard let (data, response) = try? await session.data(for: upload),
        let http = response as? HTTPURLResponse
      else { return nil }
      return (http.statusCode, data)
    }
  }

  /// 在启动网络任务之前落盘。仅同会话内比较序号，停止事件之后不接受迟到的心跳。
  @discardableResult
  public func stage(
    itemID: String, sourceID: String?, sessionID: String?, seq: UInt64, positionMs: Int64,
    durationMs: Int64?, state: String, now: Date = Date()
  ) -> Bool {
    guard let sourceID, let sessionID else { return false }
    let entry = Entry(
      itemID: itemID, sourceID: sourceID, sessionID: sessionID, seq: seq, positionMs: positionMs,
      durationMs: durationMs, state: state, updatedAt: now)
    guard entry.valid else { return false }
    var queue = pending()
    if let old = queue.first(where: { $0.itemID == itemID && $0.sessionID == sessionID }) {
      guard old.sourceID == sourceID, old.state != "stopped", old.seq < seq else { return false }
    }
    queue.removeAll { $0.itemID == itemID && $0.sessionID == sessionID }
    queue.insert(entry, at: 0)
    save(Array(queue.prefix(PlaybackProgressPlanner.maxPendingStops)))
    return true
  }

  /// 请求新清单前仅尝试当前条目，后台每批最多补发四条。返回是否存在服务端确认的写入。
  @discardableResult
  public func flush(itemID: String? = nil) async -> Bool {
    let batch = pending().filter { itemID == nil || itemID == $0.itemID }.prefix(
      itemID == nil ? 4 : 1)
    var accepted = false
    for entry in batch {
      guard !Task.isCancelled else { break }
      guard pending().contains(entry) else { continue }
      let id = "\(key).\(entry.sessionID).\(entry.seq)"
      if let existing = Self.deliveries[id] {
        if await existing.value { accepted = true }
        continue
      }
      let task = Task { await deliver(entry) }
      Self.deliveries[id] = task
      if await task.value { accepted = true }
      Self.deliveries[id] = nil
    }
    return accepted
  }

  /// 过期会话返回 success=true、reported=false，不能重复提交，也不能删除在途期间的新事件。
  private func deliver(_ entry: Entry) async -> Bool {
    guard pending().contains(entry), let body = entry.body,
      let (status, data) = await post(body)
    else { return false }
    let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    let reported = (response?["data"] as? [String: Any])?["reported"] as? Bool
    let accepted =
      (200...299).contains(status) && response?["success"] as? Bool == true
      && reported == true
    if accepted || reported == false || [400, 404, 409, 410, 422].contains(status) {
      save(pending().filter { $0 != entry })
    }
    return accepted
  }

  /// 清理失效或过期记录，跨账号和实例的进度永远不会从当前队列读出。
  private func pending() -> [Entry] {
    guard let data = defaults.data(forKey: key),
      let entries = try? JSONDecoder().decode([Entry].self, from: data)
    else { return [] }
    let cutoff = Date().addingTimeInterval(-Double(PlaybackProgressPlanner.pendingStopTtlMs) / 1000)
    let valid = entries.filter { $0.valid && $0.updatedAt >= cutoff }
    if entries.count != valid.count { save(valid) }
    return valid
  }

  /// 没有待确认记录时彻底移除该成员的队列。
  private func save(_ entries: [Entry]) {
    if entries.isEmpty {
      defaults.removeObject(forKey: key)
    } else if let data = try? JSONEncoder().encode(entries) {
      defaults.set(data, forKey: key)
    }
  }
}
