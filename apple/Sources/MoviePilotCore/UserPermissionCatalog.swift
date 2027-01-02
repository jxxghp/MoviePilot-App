import Foundation

/// 权限分类的语义配色角色，供原生端映射各自主题色板。
public enum UserPermissionTintRole: String, Sendable, Hashable {
  case info
  case cyan
  case brand
  case warning
  case success
  case pink
}

/// 单个用户权限大类的展示元数据。
public struct UserPermissionCategoryMeta: Sendable, Hashable, Identifiable {
  public let key: String
  public let title: String
  public let summary: String
  public let symbol: String
  public let tintRole: UserPermissionTintRole

  public var id: String { key }

  /// 构造权限大类元数据。
  public init(
    key: String,
    title: String,
    summary: String,
    symbol: String,
    tintRole: UserPermissionTintRole
  ) {
    self.key = key
    self.title = title
    self.summary = summary
    self.symbol = symbol
    self.tintRole = tintRole
  }
}

/// 单个细粒度功能权限的展示元数据。
public struct UserPermissionFeatureMeta: Sendable, Hashable, Identifiable {
  public let key: String
  public let title: String
  public let summary: String
  public let symbol: String

  public var id: String { key }

  /// 构造细粒度功能权限元数据。
  public init(key: String, title: String, summary: String, symbol: String) {
    self.key = key
    self.title = title
    self.summary = summary
    self.symbol = symbol
  }
}

/// 常用普通成员权限快捷方案，仅在管理员主动点选时套用。
public enum UserPermissionPreset: String, CaseIterable, Sendable, Identifiable {
  case libraryOnly
  case standard
  case full

  public var id: String { rawValue }

  /// 方案显示名称。
  public var title: String {
    switch self {
    case .libraryOnly: "仅媒体库"
    case .standard: "标准成员"
    case .full: "全部常用"
    }
  }

  /// 方案简短说明。
  public var summary: String {
    switch self {
    case .libraryOnly: "仅观影与片库浏览"
    case .standard: "发现、订阅与媒体库"
    case .full: "开放全部非管理模块"
    }
  }

  /// 方案对应的 SF Symbol 图标名。
  public var symbol: String {
    switch self {
    case .libraryOnly: "play.square.stack"
    case .standard: "person.crop.circle.badge.checkmark"
    case .full: "sparkles.rectangle.stack"
    }
  }
}

/// 用户当前有效权限的实时计数摘要。
public struct UserPermissionSummary: Sendable, Equatable {
  public let enabledCategories: Int
  public let totalCategories: Int
  public let enabledFeatures: Int
  public let totalFeatures: Int

  /// 构造权限计数摘要。
  public init(
    enabledCategories: Int,
    totalCategories: Int,
    enabledFeatures: Int,
    totalFeatures: Int
  ) {
    self.enabledCategories = enabledCategories
    self.totalCategories = totalCategories
    self.enabledFeatures = enabledFeatures
    self.totalFeatures = totalFeatures
  }
}

/// 用户权限配置目录：集中维护大类/子功能说明、快捷预设、可见性过滤与计数逻辑。
public enum UserPermissionCatalog {
  /// 返回当前实例可见的权限分类列表（按共享表单顺序排列）。
  public static func visibleCategories(searchEnabled: Bool) -> [UserPermissionCategoryMeta] {
    UserFormOptions.categories.compactMap { option in
      guard option.key != "search" || searchEnabled else { return nil }
      return categoryMeta(for: option.key, fallbackTitle: option.title)
    }
  }

  /// 返回指定分类下当前实例允许编辑的细粒度功能列表。
  public static func visibleFeatures(
    for category: String,
    musicEnabled: Bool,
    searchEnabled: Bool
  ) -> [UserPermissionFeatureMeta] {
    UserFormOptions.features.compactMap { option in
      guard option.key.hasPrefix(category + ".") else { return nil }
      if option.key == "subscribe.music" && !musicEnabled { return nil }
      if option.key == "search.resource" && !searchEnabled { return nil }
      return featureMeta(for: option.key, fallbackTitle: option.title)
    }
  }

  /// 查询单个分类的语义图标、配色与说明。
  public static func categoryMeta(
    for key: String,
    fallbackTitle: String? = nil
  ) -> UserPermissionCategoryMeta {
    let title =
      fallbackTitle
      ?? UserFormOptions.categories.first { $0.key == key }?.title
      ?? key
    switch key {
    case "discovery":
      return UserPermissionCategoryMeta(
        key: key, title: title, summary: "访问推荐榜单与探索片库",
        symbol: "safari", tintRole: .info)
    case "search":
      return UserPermissionCategoryMeta(
        key: key, title: title, summary: "检索站点资源并添加下载",
        symbol: "magnifyingglass", tintRole: .cyan)
    case "subscribe":
      return UserPermissionCategoryMeta(
        key: key, title: title, summary: "管理影视、音乐订阅与日历",
        symbol: "antenna.radiowaves.left.and.right", tintRole: .brand)
    case "manage":
      return UserPermissionCategoryMeta(
        key: key, title: title, summary: "工作流、下载、整理、文件与站点",
        symbol: "slider.horizontal.3", tintRole: .warning)
    case "library":
      return UserPermissionCategoryMeta(
        key: key, title: title, summary: "浏览媒体库、收藏与播放",
        symbol: "play.square.stack", tintRole: .success)
    case "agent":
      return UserPermissionCategoryMeta(
        key: key, title: title, summary: "使用智能助手对话与任务",
        symbol: "sparkles", tintRole: .pink)
    default:
      return UserPermissionCategoryMeta(
        key: key, title: title, summary: "控制该模块下的访问能力",
        symbol: "checkmark.shield", tintRole: .brand)
    }
  }

  /// 查询单个细粒度功能的说明与图标。
  public static func featureMeta(
    for key: String,
    fallbackTitle: String? = nil
  ) -> UserPermissionFeatureMeta {
    let title =
      fallbackTitle
      ?? UserFormOptions.features.first { $0.key == key }?.title
      ?? key
    switch key {
    case "discovery.recommend":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "推荐页与榜单内容入口", symbol: "rectangle.stack")
    case "discovery.explore":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "探索页、媒体发现与详情浏览", symbol: "safari")
    case "search.resource":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "站点资源搜索与资源结果页", symbol: "magnifyingglass")
    case "subscribe.movie":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "电影订阅列表与热门电影", symbol: "film")
    case "subscribe.tv":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "电视剧订阅列表与热门剧集", symbol: "tv")
    case "subscribe.music":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "音乐订阅列表与自动资源搜索", symbol: "music.note")
    case "subscribe.calendar":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "订阅排期与追剧日历视图", symbol: "calendar")
    case "subscribe.share":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "订阅分享列表访问", symbol: "square.and.arrow.up")
    case "manage.workflow":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "工作流列表与分享入口",
        symbol: "point.3.connected.trianglepath.dotted")
    case "manage.downloading":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "当前下载任务查看与控制", symbol: "arrow.down.circle")
    case "manage.history":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "整理历史与入库记录", symbol: "clock.arrow.circlepath")
    case "manage.filemanager":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "目录浏览与文件整理管理", symbol: "folder")
    case "manage.site":
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "站点列表、状态与维护", symbol: "globe")
    default:
      return UserPermissionFeatureMeta(
        key: key, title: title, summary: "控制该子功能的访问权限", symbol: "switch.2")
    }
  }

  /// 生成指定快捷方案对应的可见分类目标状态。
  public static func presetCategories(
    for preset: UserPermissionPreset,
    searchEnabled: Bool
  ) -> [String: Bool] {
    var result: [String: Bool] = [:]
    for category in visibleCategories(searchEnabled: searchEnabled) {
      switch preset {
      case .libraryOnly:
        result[category.key] = category.key == "library"
      case .standard:
        result[category.key] = ["discovery", "search", "subscribe", "library"].contains(
          category.key)
      case .full:
        result[category.key] = true
      }
    }
    return result
  }

  /// 生成指定快捷方案需要显式开启的可见子功能集合（仅对方案启用的分类生效）。
  public static func presetFeatureValues(
    for preset: UserPermissionPreset,
    musicEnabled: Bool,
    searchEnabled: Bool
  ) -> [String: Bool] {
    let categories = presetCategories(for: preset, searchEnabled: searchEnabled)
    var updates: [String: Bool] = [:]
    for (categoryKey, enabled) in categories where enabled {
      for feature in visibleFeatures(
        for: categoryKey, musicEnabled: musicEnabled, searchEnabled: searchEnabled)
      {
        updates[feature.key] = true
      }
    }
    return updates
  }

  /// 判断当前开关状态是否精确匹配某个快捷方案。
  public static func matchingPreset(
    categories: [String: Bool],
    featureState: (String) -> Bool,
    musicEnabled: Bool,
    searchEnabled: Bool
  ) -> UserPermissionPreset? {
    for preset in UserPermissionPreset.allCases {
      let expected = presetCategories(for: preset, searchEnabled: searchEnabled)
      let categoriesMatch = expected.allSatisfy { key, value in
        (categories[key] ?? false) == value
      }
      guard categoriesMatch else { continue }
      let featuresMatch = expected.allSatisfy { key, enabled in
        guard enabled else { return true }
        return visibleFeatures(
          for: key, musicEnabled: musicEnabled, searchEnabled: searchEnabled
        ).allSatisfy { featureState($0.key) }
      }
      if featuresMatch { return preset }
    }
    return nil
  }

  /// 汇总当前可见分类与细粒度功能的启用数量。
  public static func summaryCounts(
    categories: [String: Bool],
    featureState: (String) -> Bool,
    musicEnabled: Bool,
    searchEnabled: Bool
  ) -> UserPermissionSummary {
    let visible = visibleCategories(searchEnabled: searchEnabled)
    var enabledCategories = 0
    var enabledFeatures = 0
    var totalFeatures = 0
    for category in visible {
      let isCategoryEnabled = categories[category.key] ?? false
      if isCategoryEnabled { enabledCategories += 1 }
      let features = visibleFeatures(
        for: category.key, musicEnabled: musicEnabled, searchEnabled: searchEnabled)
      totalFeatures += features.count
      if isCategoryEnabled {
        enabledFeatures += features.filter { featureState($0.key) }.count
      }
    }
    return UserPermissionSummary(
      enabledCategories: enabledCategories,
      totalCategories: visible.count,
      enabledFeatures: enabledFeatures,
      totalFeatures: totalFeatures)
  }

  /// 生成渠道绑定摘要文案，用于折叠态一眼识别已填渠道。
  public static func boundChannelSummary(valueForKey: (String) -> String) -> String {
    let boundTitles = UserFormOptions.channels.compactMap { channel -> String? in
      valueForKey(channel.key).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? nil : channel.title
    }
    guard !boundTitles.isEmpty else {
      return "可选 · 关联消息渠道账号"
    }
    let preview = boundTitles.prefix(2).joined(separator: "、")
    if boundTitles.count > 2 {
      return "已绑定 \(boundTitles.count) 项 · \(preview) 等"
    }
    return "已绑定 \(boundTitles.count) 项 · \(preview)"
  }
}
