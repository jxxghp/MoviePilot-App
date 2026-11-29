import Testing

@testable import MoviePilotCore

/// 验证最新入库的未知状态、真实未看集数与看完标记相互独立。
@Suite("最新入库观看状态")
struct MediaServerWatchStateTests {
  /// 数字来自剧集或季范围，不能将缺失值或非法值默认成零。
  @Test func preservesCountsAndUnknown() {
    for kind in ["Series", "Season", "series"] {
      let state = MediaServerWatchState(itemType: kind, played: false, unplayedCount: 8)
      #expect(state.unplayedEpisodeCount == 8)
      #expect(!state.showsWatchedBadge)
      #expect(state.accessibilityLabel == "还有 8 集未看")
    }
    for count in [nil, -1] as [Int?] {
      let state = MediaServerWatchState(itemType: "Series", played: nil, unplayedCount: count)
      #expect(state.unplayedEpisodeCount == nil)
      #expect(!state.showsWatchedBadge)
      #expect(state.accessibilityLabel == nil)
    }
  }

  /// 明确看完才显示勾选；矛盾响应优先显示尚未看的集数。
  @Test func distinguishesWatchedFromUnknownAndEmptyLibrary() {
    let watched = MediaServerWatchState(itemType: "Season", played: true, unplayedCount: 0)
    #expect(watched.showsWatchedBadge)
    #expect(watched.accessibilityLabel == "已看完")
    #expect(
      !MediaServerWatchState(itemType: "Series", played: nil, unplayedCount: 0).showsWatchedBadge)
    #expect(
      !MediaServerWatchState(itemType: "Series", played: true, unplayedCount: 8).showsWatchedBadge)
  }

  /// 电影和单集没有“未看集数”，仍可使用明确返回的观看状态。
  @Test func moviesDoNotDisplayEpisodeCounts() {
    let movie = MediaServerWatchState(itemType: "Movie", played: true, unplayedCount: 8)
    #expect(movie.unplayedEpisodeCount == nil)
    #expect(movie.showsWatchedBadge)
    #expect(
      MediaServerWatchState(itemType: nil, played: nil, unplayedCount: nil).accessibilityLabel
        == nil)
  }
}
