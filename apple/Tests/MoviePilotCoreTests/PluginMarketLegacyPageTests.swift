import Foundation
import MoviePilotCore
import Testing

/// 验证旧版服务端市场清单回退时的视图、关键词、三维筛选、排序与本地仓库语义。
struct PluginMarketLegacyPageTests {
  @Test func appliesFiltersViewsSortingAndLocalRepoOrdering() {
    let entries = [
      PluginMarketLegacyEntry(
        id: "a", name: "Bravo", summary: "整理插件", author: "Alice，Bob",
        labels: ["电影"], repositoryURL: "https://github.com/acme/one/",
        version: "1.0.0", installed: false, hasUpdate: false, installCount: 30, addTime: 0,
        averageRating: 4.2),
      PluginMarketLegacyEntry(
        id: "b", name: "Alpha", summary: "剧集订阅", author: "Bob",
        labels: ["剧集"], repositoryURL: "https://github.com/acme/two",
        version: "1.2.0", installed: true, hasUpdate: true, installCount: 100, addTime: 5,
        averageRating: 4.9),
      PluginMarketLegacyEntry(
        id: "c", name: "Charlie", summary: "工具集", author: "Alice",
        labels: ["电影 工具"], repositoryURL: "local://",
        version: "2.0.0", installed: false, hasUpdate: false, installCount: 50, addTime: 20,
        averageRating: 3.5),
      PluginMarketLegacyEntry(
        id: "d", name: "Delta", summary: "本地扩展", author: "Alice",
        labels: ["工具"], repositoryURL: "local://custom/repo",
        version: "0.9.0", installed: false, hasUpdate: false, installCount: 10, addTime: 0,
        averageRating: 5.0),
    ]

    let query = PluginMarketLegacyQuery(
      queryItems: [
        URLQueryItem(name: "view", value: "all"),
        URLQueryItem(name: "keyword", value: "alpha"),
        URLQueryItem(name: "sort_by", value: "plugin_name"),
        URLQueryItem(name: "author", value: "Bob"),
        URLQueryItem(name: "label", value: "剧集"),
        URLQueryItem(name: "repo", value: "https://github.com/acme/two/"),
      ])
    let filtered = PluginMarketLegacyPageBuilder.build(query: query, entries: entries)
    #expect(filtered.itemIndices == [1])
    #expect(filtered.total == 1)
    #expect(filtered.updateIndices == [1])
    #expect(filtered.authors == ["Alice", "Bob"])
    #expect(Set(filtered.labels) == ["剧集", "工具", "电影"])
    // 本地仓库统一归并为 local:// 并置顶，不被去尾斜杠破坏。
    #expect(
      filtered.repos == [
        "local://", "https://github.com/acme/one", "https://github.com/acme/two",
      ])

    // latest 排序将正数 addTime（值越小越新）排在 0/缺失之前。
    let latest = PluginMarketLegacyPageBuilder.build(
      query: PluginMarketLegacyQuery(queryItems: [URLQueryItem(name: "sort_by", value: "latest")]),
      entries: entries)
    #expect(latest.itemIndices.map { entries[$0].id } == ["b", "c", "a", "d"])

    // 视图筛选：updates 仅返回可更新项，available 仅返回未安装项。
    let updatesView = PluginMarketLegacyPageBuilder.build(
      query: PluginMarketLegacyQuery(queryItems: [URLQueryItem(name: "view", value: "updates")]),
      entries: entries)
    #expect(updatesView.itemIndices.map { entries[$0].id } == ["b"])

    let availableView = PluginMarketLegacyPageBuilder.build(
      query: PluginMarketLegacyQuery(queryItems: [URLQueryItem(name: "view", value: "available")]),
      entries: entries)
    #expect(availableView.itemIndices.map { entries[$0].id } == ["a", "c", "d"])

    // 按 local:// 筛选同时命中 local:// 与 local://子路径。
    let localOnly = PluginMarketLegacyPageBuilder.build(
      query: PluginMarketLegacyQuery(queryItems: [URLQueryItem(name: "repo", value: "local://")]),
      entries: entries)
    #expect(localOnly.itemIndices.map { entries[$0].id } == ["c", "d"])
  }

  @Test func onlyFallsBackOnMissingEndpointStatusCodes() {
    #expect(PluginMarketLegacyPageBuilder.shouldFallback(statusCode: 404))
    #expect(PluginMarketLegacyPageBuilder.shouldFallback(statusCode: 405))
    #expect(!PluginMarketLegacyPageBuilder.shouldFallback(statusCode: 401))
    #expect(!PluginMarketLegacyPageBuilder.shouldFallback(statusCode: 403))
    #expect(!PluginMarketLegacyPageBuilder.shouldFallback(statusCode: 500))
  }
}
