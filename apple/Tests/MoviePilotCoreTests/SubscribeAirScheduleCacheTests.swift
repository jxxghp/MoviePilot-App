import Foundation
import Testing

@testable import MoviePilotCore

/// 验证同键合并、失效代次与整个列表的三路并发上限。
@MainActor
@Suite("订阅排期缓存与并发")
struct SubscribeAirScheduleCacheTests {
  /// 同一身份只请求一次，并缓存成功结果。
  @Test func coalescesAndCaches() async {
    let cache = SubscribeAirScheduleCache<String>()
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    var calls = 0
    let first = Task {
      await cache.load("same") {
        calls += 1
        started.continuation.yield()
        for await _ in release.stream { break }
        return "value"
      }
    }
    var iterator = started.stream.makeAsyncIterator()
    await iterator.next()
    let second = Task {
      await cache.load("same") {
        calls += 1
        return "duplicate"
      }
    }
    await Task.yield()
    release.continuation.yield()
    #expect(await first.value == "value")
    #expect(await second.value == "value")
    #expect(cache.cached("same") == "value")
    #expect(calls == 1)
  }

  /// 刷新后旧请求晚到也不能覆盖新结果。
  @Test func rejectsStaleResults() async {
    let cache = SubscribeAirScheduleCache<String>()
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let old = Task {
      await cache.load("same") {
        started.continuation.yield()
        for await _ in release.stream { break }
        return "old"
      }
    }
    var iterator = started.stream.makeAsyncIterator()
    await iterator.next()
    cache.invalidate()
    #expect(await cache.load("same") { "new" } == "new")
    release.continuation.yield()
    #expect(await old.value == nil)
    #expect(cache.cached("same") == "new")
  }

  /// 多个不同媒体同时出现时最多三路进行，失败不能永久占用槽位。
  @Test func limitsConcurrencyAndRetriesFailure() async {
    let cache = SubscribeAirScheduleCache<String>()
    var running = 0
    var peak = 0
    var tasks: [Task<String?, Never>] = []
    for index in 1...8 {
      tasks.append(
        Task {
          await cache.load(String(index)) {
            running += 1
            peak = max(peak, running)
            try? await Task.sleep(for: .milliseconds(20))
            running -= 1
            return "value"
          }
        })
    }
    for task in tasks { #expect(await task.value == "value") }
    #expect(peak == 3)
    #expect(running == 0)
    #expect(await cache.load("failed") { nil } == nil)
    #expect(await cache.load("failed") { "retry" } == "retry")
  }
}
