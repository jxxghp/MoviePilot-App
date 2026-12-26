import CoreGraphics

/// 媒体与媒体库详情页顶部海报随滚动缩放的纯数学计算（跨页复用，便于单元测试）。
public enum MediaDetailHeroMotion: Sendable {
  /// 上滑内容时头图达到的最大跟随放大增量（1.0 -> 1.09，克制顺滑且不过度裁切）。
  public static let maxScrollUpScaleDelta: Double = 0.09
  /// 完成放大过渡所需的上滑距离占头图高度的比例。
  public static let scrollUpZoomSpanRatio: Double = 0.68

  /// 计算详情页头图在当前滚动偏移下的跟随缩放倍率：
  /// - `scrollOffset < 0`（向上滑动内容）时按 ease-out 曲线从 `1.0` 平滑放大至 `1.09`；
  /// - `scrollOffset >= 0`（静止或下拉回弹）或开启“减弱动态效果”时保持 `1.0`（下拉延展由高度拉伸负责）。
  public static func scrollUpScale(
    scrollOffset: Double,
    heroHeight: Double,
    reduceMotion: Bool
  ) -> Double {
    guard !reduceMotion, scrollOffset < 0, heroHeight > 1, scrollOffset.isFinite,
      heroHeight.isFinite
    else {
      return 1.0
    }
    let scrollUp = -scrollOffset
    let span = max(heroHeight * scrollUpZoomSpanRatio, 1.0)
    let progress = min(max(scrollUp / span, 0.0), 1.0)
    let easedOut = 1.0 - (1.0 - progress) * (1.0 - progress)
    return 1.0 + maxScrollUpScaleDelta * easedOut
  }
}
