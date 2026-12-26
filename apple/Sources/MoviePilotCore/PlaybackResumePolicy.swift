/// 播前选择本地与服务端断点，排除过短或已接近结束的历史进度，并约束续播弹窗与起播推进判定。
public enum PlaybackResumePolicy {
  /// 取两个账号隔离的历史位置中较新的断点；未知时长不把有效进度清零。
  public static func position(localMs: Int, serverMs: Int?, durationMs: Int?) -> Int? {
    let saved = max(0, localMs, serverMs ?? 0)
    guard saved > 30_000 else { return nil }
    if let durationMs, durationMs > 0, Double(saved) >= Double(durationMs) * 0.95 {
      return nil
    }
    return saved
  }

  /// 仅当播放器已结束入场转场且窗口可见、无其他模态遮挡时才允许暂停并弹出续播确认框，避免弹窗被系统丢弃导致静默卡在开头。
  public static func canPresentResumePrompt(
    hasAppeared: Bool,
    hasWindow: Bool,
    isTransitioning: Bool,
    hasPresentedChild: Bool
  ) -> Bool {
    hasAppeared && hasWindow && !isTransitioning && !hasPresentedChild
  }

  /// 判断播放进度是否已真正推进离开起播点，供原生引擎起播卡顿兜底判定使用。
  public static func hasAdvancedPastStartup(
    currentPositionMs: Int,
    initialPositionMs: Int,
    isPlaying: Bool,
    durationMs: Int = 0,
    minimumAdvanceMs: Int = 300
  ) -> Bool {
    guard isPlaying else { return false }
    let clampedCurrent = max(0, currentPositionMs)
    let clampedInitial = max(0, initialPositionMs)
    let threshold = max(1, minimumAdvanceMs)
    if durationMs > 0, durationMs <= clampedInitial + threshold {
      return clampedCurrent > clampedInitial
    }
    return clampedCurrent >= clampedInitial + threshold
  }
}
