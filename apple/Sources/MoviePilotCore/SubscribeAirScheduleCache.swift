import Foundation

/// 排期的内存缓存与请求合并器：最多三路查询，刷新后旧回执不能回填新一代数据。
@MainActor
public final class SubscribeAirScheduleCache<Value: Sendable> {
  private var cache: [String: Value] = [:]
  private var inFlight: [String: Task<Value?, Never>] = [:]
  private var generation = 0
  private var running = 0
  private var waiters: [CheckedContinuation<Void, Never>] = []

  /// 创建与一个会话加载器共用的排期缓存。
  public init() {}

  /// 使已缓存及在途查询失效；旧任务释放原有槽位后才允许新查询继续。
  public func invalidate() {
    generation += 1
    cache.removeAll()
    for task in inFlight.values { task.cancel() }
    inFlight.removeAll()
  }

  /// 不发起请求读取已有排期。
  public func cached(_ key: String) -> Value? { cache[key] }

  /// 读取或合并同键查询，并拦截刷新前完成的旧回执。
  public func load(_ key: String, fetch: @escaping @MainActor () async -> Value?) async -> Value? {
    if let value = cache[key] { return value }
    if let task = inFlight[key] { return await task.value }
    let startedGeneration = generation
    let task = Task { @MainActor in
      await self.acquire()
      defer { self.release() }
      guard !Task.isCancelled, self.generation == startedGeneration else { return nil as Value? }
      let value = await fetch()
      guard !Task.isCancelled, self.generation == startedGeneration else { return nil }
      return value
    }
    inFlight[key] = task
    let value = await task.value
    guard generation == startedGeneration else { return nil }
    if inFlight[key] == task {
      inFlight[key] = nil
      if let value { cache[key] = value }
    }
    return value
  }

  /// 取得查询槽位，排队任务沿用同一并发上限。
  private func acquire() async {
    if running < 3 {
      running += 1
      return
    }
    await withCheckedContinuation { waiters.append($0) }
  }

  /// 将槽位直接交给下一位等待者，或归还空闲槽位。
  private func release() {
    if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
  }
}
