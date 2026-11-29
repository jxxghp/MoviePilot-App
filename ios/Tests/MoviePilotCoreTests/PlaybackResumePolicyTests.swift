import MoviePilotCore
import Testing

/// 验证起播前的断点选择，覆盖本地/远端冲突、未知时长与已看完的历史。
struct PlaybackResumePolicyTests {
  /// 续播直接使用较新的真实进度，不因另一来源缺失而从零起播。
  @Test func choosesLatestSavedPositionBeforeLoading() {
    #expect(
      PlaybackResumePolicy.position(localMs: 90_000, serverMs: 120_000, durationMs: 600_000)
        == 120_000)
    #expect(
      PlaybackResumePolicy.position(localMs: 180_000, serverMs: 120_000, durationMs: 600_000)
        == 180_000)
    #expect(
      PlaybackResumePolicy.position(localMs: 90_000, serverMs: nil, durationMs: nil) == 90_000)
    #expect(PlaybackResumePolicy.position(localMs: 0, serverMs: 120_000, durationMs: 0) == 120_000)
  }

  /// 短片头、无效负数以及已到片尾的历史不作为初始定位。
  @Test func ignoresShortInvalidAndCompletedHistory() {
    #expect(PlaybackResumePolicy.position(localMs: -1, serverMs: -10, durationMs: nil) == nil)
    #expect(PlaybackResumePolicy.position(localMs: 30_000, serverMs: nil, durationMs: nil) == nil)
    #expect(
      PlaybackResumePolicy.position(localMs: 570_000, serverMs: nil, durationMs: 600_000) == nil)
    #expect(
      PlaybackResumePolicy.position(localMs: 700_000, serverMs: nil, durationMs: 600_000) == nil)
  }
}
