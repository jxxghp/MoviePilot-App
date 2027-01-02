import Testing

@testable import MoviePilotCore

/// 用户权限配置目录单元测试：验证快捷方案、实例开关过滤、匹配判定与计数汇总。
struct UserPermissionCatalogTests {
  /// 仅媒体库方案应只开启媒体库并关闭其余可见分类。
  @Test func libraryOnlyPresetIsolatesLibraryAccess() {
    let categories = UserPermissionCatalog.presetCategories(
      for: .libraryOnly, searchEnabled: true)
    #expect(categories["library"] == true)
    #expect(categories["discovery"] == false)
    #expect(categories["search"] == false)
    #expect(categories["subscribe"] == false)
    #expect(categories["manage"] == false)
    #expect(categories["agent"] == false)
    #expect(
      UserPermissionCatalog.presetFeatureValues(
        for: .libraryOnly, musicEnabled: true, searchEnabled: true
      ).isEmpty)
    #expect(
      UserPermissionCatalog.matchingPreset(
        categories: categories,
        featureState: { _ in true },
        musicEnabled: true,
        searchEnabled: true
      ) == .libraryOnly)
  }

  /// 标准成员方案开启发现、搜索、订阅与媒体库，不开启管理与智能助手。
  @Test func standardPresetRespectsDisabledSearchAndMusic() {
    let categories = UserPermissionCatalog.presetCategories(
      for: .standard, searchEnabled: false)
    #expect(categories["search"] == nil)
    #expect(categories["discovery"] == true)
    #expect(categories["subscribe"] == true)
    #expect(categories["library"] == true)
    #expect(categories["manage"] == false)
    #expect(categories["agent"] == false)

    let features = UserPermissionCatalog.presetFeatureValues(
      for: .standard, musicEnabled: false, searchEnabled: false)
    #expect(features["discovery.recommend"] == true)
    #expect(features["subscribe.movie"] == true)
    #expect(features["subscribe.music"] == nil)
    #expect(features["search.resource"] == nil)
    #expect(features["manage.site"] == nil)

    // 关闭某项子功能后应变为自定义状态，不再匹配标准成员预设。
    #expect(
      UserPermissionCatalog.matchingPreset(
        categories: categories,
        featureState: { $0 != "subscribe.tv" },
        musicEnabled: false,
        searchEnabled: false
      ) == nil)
  }

  /// 权限汇总计数只统计已启用大类下的可见细粒度功能。
  @Test func summaryCountsReflectCategoryAndFeatureStates() {
    let categories = [
      "discovery": true,
      "search": false,
      "subscribe": true,
      "manage": false,
      "library": true,
      "agent": false,
    ]
    let summary = UserPermissionCatalog.summaryCounts(
      categories: categories,
      featureState: { $0 != "subscribe.share" },
      musicEnabled: false,
      searchEnabled: true)
    #expect(summary.enabledCategories == 3)
    #expect(summary.totalCategories == 6)
    // discovery(2) + subscribe(4 visible, 3 enabled) = 5 enabled / 12 total visible
    #expect(summary.enabledFeatures == 5)
    #expect(summary.totalFeatures == 12)
  }

  /// 渠道绑定摘要应展示已填渠道名称并在超过 2 项时截断汇总。
  @Test func boundChannelSummaryFormatsEmptyAndPopulatedStates() {
    #expect(
      UserPermissionCatalog.boundChannelSummary { _ in "" } == "可选 · 关联消息渠道账号")
    #expect(
      UserPermissionCatalog.boundChannelSummary {
        $0 == "telegram_userid" ? "12345" : ""
      } == "已绑定 1 项 · Telegram")
    #expect(
      UserPermissionCatalog.boundChannelSummary { key in
        ["wechat_userid", "telegram_userid", "douban_userid"].contains(key) ? "ok" : ""
      } == "已绑定 3 项 · 企业微信、Telegram 等")
  }
}
