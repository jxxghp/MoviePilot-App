import Testing

@testable import MoviePilotCore

/// 校验订阅时间解析与多条件排序规则与 Web 端一致。
struct SubscribeSortModelTests {
  private struct Sample {
    let id: Int
    let title: String
    let date: String?
    let lastUpdate: String?
    let lack: Int?
    let progress: Double
  }

  private func sort(_ items: [Sample], by mode: SubscribeSortOption) -> [Int] {
    items.sorted { lhs, rhs in
      SubscribeSortModel.isOrderedBefore(
        mode: mode,
        lhsID: lhs.id, lhsTitle: lhs.title, lhsDate: lhs.date, lhsLastUpdate: lhs.lastUpdate,
        lhsLackEpisode: lhs.lack, lhsProgress: lhs.progress,
        rhsID: rhs.id, rhsTitle: rhs.title, rhsDate: rhs.date, rhsLastUpdate: rhs.lastUpdate,
        rhsLackEpisode: rhs.lack, rhsProgress: rhs.progress
      )
    }.map(\.id)
  }

  @Test func parsesSupportedFormatsAndRejectsInvalidDates() {
    let base = SubscribeSortModel.timestamp(from: "2026-12-30 15:30:00")
    #expect(base > 0)
    #expect(SubscribeSortModel.timestamp(from: "2026-12-30T15:30:00") == base)
    #expect(SubscribeSortModel.timestamp(from: "2026-12-30T15:30:00Z") == base)
    #expect(SubscribeSortModel.timestamp(from: "2026-12-30T23:30:00+08:00") == base)
    #expect(SubscribeSortModel.timestamp(from: "2026/12/30 15:30:00") == base)
    #expect(SubscribeSortModel.timestamp(from: "2026-12-30 15:30:00.250") == base + 250)
    #expect(SubscribeSortModel.timestamp(from: "2026-12-30") < base)
    #expect(SubscribeSortModel.timestamp(from: "") == 0)
    #expect(SubscribeSortModel.timestamp(from: nil) == 0)
    #expect(SubscribeSortModel.timestamp(from: "invalid") == 0)
    #expect(SubscribeSortModel.timestamp(from: "2026-02-30 00:00:00") == 0)
  }

  @Test func sortsByDateDescWithIdFallback() {
    let items = [
      Sample(
        id: 1, title: "旧片", date: "2026-01-01 10:00:00", lastUpdate: nil, lack: 0, progress: 0),
      Sample(id: 2, title: "缺时间旧", date: nil, lastUpdate: nil, lack: 0, progress: 0),
      Sample(
        id: 3, title: "新片", date: "2026-12-20 12:00:00", lastUpdate: nil, lack: 0, progress: 0),
      Sample(id: 4, title: "缺时间新", date: "invalid", lastUpdate: nil, lack: 0, progress: 0),
      Sample(
        id: 5, title: "同时间更大ID", date: "2026-12-20 12:00:00", lastUpdate: nil, lack: 0, progress: 0),
    ]
    #expect(sort(items, by: .dateDesc) == [5, 3, 1, 4, 2])
  }

  @Test func sortsByLastUpdateLackEpisodeProgressAndTitle() {
    let items = [
      Sample(
        id: 10, title: "Beta", date: "2026-01-01 00:00:00",
        lastUpdate: "2026-12-28 08:00:00", lack: 2, progress: 0.8),
      Sample(
        id: 11, title: "Alpha", date: "2026-05-01 00:00:00",
        lastUpdate: "2026-12-10 08:00:00", lack: 5, progress: 0.2),
      Sample(
        id: 12, title: "Gamma", date: "2026-06-01 00:00:00",
        lastUpdate: "2026-12-10 08:00:00", lack: 5, progress: 0.5),
    ]
    #expect(sort(items, by: .lastUpdateDesc) == [10, 12, 11])
    #expect(sort(items, by: .lackEpisodeDesc) == [12, 11, 10])
    #expect(sort(items, by: .progressDesc) == [10, 12, 11])
    #expect(sort(items, by: .titleAsc) == [11, 10, 12])
  }

  @Test func normalizesLackEpisodeOnlyForTvOrAll() {
    #expect(SubscribeSortModel.availableOptions(allowsLackEpisode: true).contains(.lackEpisodeDesc))
    #expect(
      !SubscribeSortModel.availableOptions(allowsLackEpisode: false).contains(.lackEpisodeDesc))
    #expect(
      SubscribeSortModel.normalizeOption(.lackEpisodeDesc, allowsLackEpisode: false) == .dateDesc)
    #expect(
      SubscribeSortModel.normalizeOption(.lastUpdateDesc, allowsLackEpisode: false)
        == .lastUpdateDesc)
    #expect(SubscribeSortOption.custom.serverSortBy == "custom")
    #expect(SubscribeSortOption.titleAsc.serverSortBy == "name")
    #expect(SubscribeSortOption.titleAsc.serverSortOrder == "asc")
    #expect(SubscribeSortOption.dateDesc.serverSortOrder == "desc")
  }

  @Test func mergesCustomOrderPreservingUnloadedTrailingIDs() {
    let merged = SubscribeOrderMerger.merge(
      loadedIDs: [3, 1, 2],
      existingOrderIDs: [1, 2, 3, 4, 5, 6]
    )
    #expect(merged == [3, 1, 2, 4, 5, 6])
    #expect(SubscribeOrderMerger.configKey(forMediaType: "电影") == "SubscribeMovieOrder")
    #expect(SubscribeOrderMerger.configKey(forMediaType: "电视剧") == "SubscribeTvOrder")
    #expect(SubscribeOrderMerger.configKey(forMediaType: "音乐") == "SubscribeMusicOrder")
    #expect(SubscribeOrderMerger.configKey(forMediaType: nil) == nil)
  }
}
