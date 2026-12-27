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

  /// 上一台设备已看或拖回较早位置时，本机旧缓存不能恢复更大的进度。
  @Test func localLibraryRespectsExplicitServerPosition() {
    #expect(
      PlaybackResumePolicy.position(
        localMs: 180_000, serverMs: 0, durationMs: 600_000, serverType: "local") == nil)
    #expect(
      PlaybackResumePolicy.position(
        localMs: 180_000, serverMs: 60_000, durationMs: 600_000, serverType: "local") == 60_000)
    #expect(
      PlaybackResumePolicy.position(
        localMs: 180_000, serverMs: nil, durationMs: 600_000, serverType: "local") == 180_000)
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

  /// 入场转场未完成、尚未挂入窗口或已有弹窗时不得暂停播放器并弹续播提示。
  @Test func defersResumePromptUntilPlayerPresentationCompletes() {
    #expect(
      !PlaybackResumePolicy.canPresentResumePrompt(
        hasAppeared: false, hasWindow: true, isTransitioning: false, hasPresentedChild: false))
    #expect(
      !PlaybackResumePolicy.canPresentResumePrompt(
        hasAppeared: true, hasWindow: false, isTransitioning: false, hasPresentedChild: false))
    #expect(
      !PlaybackResumePolicy.canPresentResumePrompt(
        hasAppeared: true, hasWindow: true, isTransitioning: true, hasPresentedChild: false))
    #expect(
      !PlaybackResumePolicy.canPresentResumePrompt(
        hasAppeared: true, hasWindow: true, isTransitioning: false, hasPresentedChild: true))
    #expect(
      PlaybackResumePolicy.canPresentResumePrompt(
        hasAppeared: true, hasWindow: true, isTransitioning: false, hasPresentedChild: false))
  }

  /// 只有在播放态下位置真实超过起播基准后才算起播成功，防止停在 00:00 被误判为正常播放。
  @Test func detectsRealStartupPlaybackProgress() {
    #expect(
      !PlaybackResumePolicy.hasAdvancedPastStartup(
        currentPositionMs: 0, initialPositionMs: 0, isPlaying: true))
    #expect(
      !PlaybackResumePolicy.hasAdvancedPastStartup(
        currentPositionMs: 250, initialPositionMs: 0, isPlaying: true))
    #expect(
      !PlaybackResumePolicy.hasAdvancedPastStartup(
        currentPositionMs: 500, initialPositionMs: 0, isPlaying: false))
    #expect(
      PlaybackResumePolicy.hasAdvancedPastStartup(
        currentPositionMs: 350, initialPositionMs: 0, isPlaying: true))
    #expect(
      !PlaybackResumePolicy.hasAdvancedPastStartup(
        currentPositionMs: 120_100, initialPositionMs: 120_000, isPlaying: true))
    #expect(
      PlaybackResumePolicy.hasAdvancedPastStartup(
        currentPositionMs: 120_400, initialPositionMs: 120_000, isPlaying: true))
    #expect(
      PlaybackResumePolicy.hasAdvancedPastStartup(
        currentPositionMs: 100, initialPositionMs: 0, isPlaying: true, durationMs: 200))
  }
}
