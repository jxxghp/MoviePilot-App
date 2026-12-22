import XCTest

@testable import MoviePilotCore

/// 验证上游插件市场刷新任务状态机在快速完成、首次运行、空时间戳与失败/超时场景下的收敛规则。
final class PluginMarketRefreshStateTests: XCTestCase {
  func testClearedFinishedAtWhileRunningNeverTriggersEarlyCompletion() {
    let baseline = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      startedAt: "2026-12-20 10:00:00",
      finishedAt: "2026-12-20 10:00:12",
      success: true
    )
    var tracker = PluginMarketRefreshTracker(baseline: baseline)

    let running = PluginMarketRefreshScheduleSnapshot(
      isRunning: true,
      startedAt: "2026-12-21 08:00:00",
      finishedAt: nil,
      success: nil,
      progressStatus: "running"
    )
    XCTAssertEqual(tracker.observe(running), .pending)
    XCTAssertTrue(tracker.sawRunning)

    let staleWaiting = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      startedAt: "2026-12-21 08:00:00",
      finishedAt: "2026-12-21 08:00:05",
      success: true,
      progressStatus: "success"
    )
    XCTAssertEqual(tracker.observe(staleWaiting), .succeeded)
  }

  func testBlankStringFinishedAtIsNormalizedAndIgnored() {
    let baseline = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      startedAt: "2026-12-20 10:00:00",
      finishedAt: "2026-12-20 10:00:12",
      success: true
    )
    var tracker = PluginMarketRefreshTracker(baseline: baseline)

    let cleared = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      startedAt: "2026-12-20 10:00:00",
      finishedAt: "   ",
      success: nil
    )
    XCTAssertEqual(tracker.observe(cleared), .pending)
  }

  func testMissingBaselineFastCompletionSucceeds() {
    var tracker = PluginMarketRefreshTracker(baseline: nil)

    let fastFinished = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      startedAt: "2026-12-21 08:00:00",
      finishedAt: "2026-12-21 08:00:00",
      success: true,
      progressStatus: "success"
    )
    XCTAssertEqual(tracker.observe(fastFinished), .succeeded)
  }

  func testFailurePropagatesBackendErrorOrDefaultMessage() {
    let baseline = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      finishedAt: "2026-12-20 10:00:00",
      success: true
    )
    var tracker = PluginMarketRefreshTracker(baseline: baseline)

    let failedWithError = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      finishedAt: "2026-12-21 08:00:02",
      success: false,
      progressStatus: "failed",
      errorMessage: "GitHub 连接超时"
    )
    XCTAssertEqual(tracker.observe(failedWithError), .failed(message: "GitHub 连接超时"))

    var fallbackTracker = PluginMarketRefreshTracker(baseline: baseline)
    let failedWithoutError = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      finishedAt: "2026-12-21 08:00:03",
      success: nil,
      progressStatus: "failed",
      errorMessage: "   "
    )
    XCTAssertEqual(
      fallbackTracker.observe(failedWithoutError),
      .failed(message: PluginMarketRefreshTracker.defaultFailureMessage)
    )
  }

  func testSameSecondNewStartWithoutRunningTransitionCompletes() {
    let baseline = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      startedAt: "2026-12-21 08:00:00",
      finishedAt: "2026-12-21 08:00:01",
      success: true
    )
    var tracker = PluginMarketRefreshTracker(baseline: baseline)

    let updated = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      startedAt: "2026-12-21 08:00:01",
      finishedAt: "2026-12-21 08:00:01",
      success: true,
      progressStatus: "success"
    )
    XCTAssertEqual(tracker.observe(updated), .succeeded)
  }

  func testUnchangedIdleSnapshotRemainsPending() {
    let baseline = PluginMarketRefreshScheduleSnapshot(
      isRunning: false,
      startedAt: "2026-12-20 10:00:00",
      finishedAt: "2026-12-20 10:00:12",
      success: true
    )
    var tracker = PluginMarketRefreshTracker(baseline: baseline)
    XCTAssertEqual(tracker.observe(baseline), .pending)
    XCTAssertEqual(tracker.observe(nil), .pending)
  }
}
