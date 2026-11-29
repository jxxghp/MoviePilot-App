/// 播前选择本地与服务端断点，排除过短或已接近结束的历史进度。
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
}
