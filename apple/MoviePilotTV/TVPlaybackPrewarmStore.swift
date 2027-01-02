import Foundation
import MoviePilotCore

/// 焦点停留预热缓存：当遥控器焦点在「继续观看」或卡片上停留满 300ms 时，
/// 静默合并预取该条目的详情与多版本元数据（绝不触发播放会话或上报开始播放），大幅缩短确认键后的等待时间。
@MainActor
final class TVPlaybackPrewarmStore {
  static let shared = TVPlaybackPrewarmStore()

  private struct CachedEntry {
    let detail: MediaServerItemDetailDTO
    let fetchedAt: Date
  }

  private let dwellNanoseconds: UInt64 = 300_000_000
  private let ttlSeconds: TimeInterval = 45
  private var cache: [String: CachedEntry] = [:]
  private var inFlight: [String: Task<MediaServerItemDetailDTO?, Never>] = [:]
  private var dwellTasks: [String: Task<Void, Never>] = [:]

  private init() {}

  /// 构造缓存键。
  static func cacheKey(server: String?, itemID: String) -> String {
    "\(server ?? "")|\(itemID)"
  }

  /// 焦点落到卡片时调度 300ms 延迟预热；焦点快速划过时立即取消，不浪费网络请求。
  func schedulePrewarm(for card: TVMediaCard) {
    guard case .mediaServer(let server, let itemID) = card.source, !card.isMusic else { return }
    let key = Self.cacheKey(server: server, itemID: itemID)
    if let cached = cache[key], Date().timeIntervalSince(cached.fetchedAt) < ttlSeconds {
      return
    }
    dwellTasks[key]?.cancel()
    dwellTasks[key] = Task { [weak self] in
      try? await Task.sleep(nanoseconds: self?.dwellNanoseconds ?? 300_000_000)
      guard !Task.isCancelled, let self else { return }
      self.dwellTasks.removeValue(forKey: key)
      _ = await self.fetchDetailCoalesced(server: server, itemID: itemID)
    }
  }

  /// 焦点离开卡片时取消尚未触发的停留预热。
  func cancelPendingDwell(for card: TVMediaCard) {
    guard case .mediaServer(let server, let itemID) = card.source else { return }
    let key = Self.cacheKey(server: server, itemID: itemID)
    dwellTasks[key]?.cancel()
    dwellTasks.removeValue(forKey: key)
  }

  /// 读取未过期的已预热详情；若已有在途请求则复用结果。
  func cachedDetail(server: String?, itemID: String) -> MediaServerItemDetailDTO? {
    let key = Self.cacheKey(server: server, itemID: itemID)
    guard let entry = cache[key], Date().timeIntervalSince(entry.fetchedAt) < ttlSeconds else {
      return nil
    }
    return entry.detail
  }

  /// 获取或复用在途详情请求。
  func fetchDetailCoalesced(server: String?, itemID: String) async -> MediaServerItemDetailDTO? {
    let key = Self.cacheKey(server: server, itemID: itemID)
    if let cached = cachedDetail(server: server, itemID: itemID) {
      return cached
    }
    if let running = inFlight[key] {
      return await running.value
    }
    guard let api = TVMediaAPI.current() else { return nil }
    let task = Task<MediaServerItemDetailDTO?, Never> { @MainActor [weak self] in
      defer { self?.inFlight.removeValue(forKey: key) }
      guard let detail = try? await api.fetchMediaServerDetail(server: server, itemID: itemID)
      else { return nil }
      self?.store(detail, forKey: key)
      return detail
    }
    inFlight[key] = task
    return await task.value
  }

  /// 清空全部缓存（切换账号或退出登录时调用）。
  func clearAll() {
    for task in dwellTasks.values { task.cancel() }
    dwellTasks.removeAll()
    for task in inFlight.values { task.cancel() }
    inFlight.removeAll()
    cache.removeAll()
  }

  private func store(_ detail: MediaServerItemDetailDTO, forKey key: String) {
    cache[key] = CachedEntry(detail: detail, fetchedAt: Date())
    if cache.count > 48 {
      let oldest = cache.sorted { $0.value.fetchedAt < $1.value.fetchedAt }.prefix(16)
      for entry in oldest {
        cache.removeValue(forKey: entry.key)
      }
    }
  }
}
