import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生「更多」工作台：统一采用与「设置」一致的毛玻璃卡片与单色线性图标语言。
/// 顶部承载 3×2 常用功能磁贴（管理员含渠道授权，风格完全一致且无额外备注）；
/// 下方合并为均衡的两组菜单（资源与整理 / 系统与扩展，用户管理置末），避免单项孤立分组且零重复入口。
@MainActor
struct NativeMoreHubPage: View {
  let session: NativeSession
  let snapshot: NativeSessionSnapshot
  let currentLanguage: AppLanguage
  let onNavigate: (NativeWorkspaceDestination) -> Void
  let onOpenSettings: () -> Void

  @State private var siteCount: Int?
  @State private var userCount: Int?
  @State private var containerWidth: CGFloat = 0

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  /// 常用功能（系统工具）磁贴描述。
  private struct QuickToolItem: Identifiable {
    let id: String
    let title: String
    let accessibilitySummary: String
    let symbol: String
    let action: () -> Void
  }

  /// 分组菜单行描述。
  private struct MenuEntryItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let symbol: String
    let action: () -> Void
  }

  init(
    session: NativeSession,
    snapshot: NativeSessionSnapshot,
    currentLanguage: AppLanguage,
    onNavigate: @escaping (NativeWorkspaceDestination) -> Void,
    onOpenSettings: @escaping () -> Void
  ) {
    self.session = session
    self.snapshot = snapshot
    self.currentLanguage = currentLanguage
    self.onNavigate = onNavigate
    self.onOpenSettings = onOpenSettings
    if snapshot.user.isSuperuser,
      let cached: NativeSettingsHubOverviewCache = NativePageDataCache.shared.get(
        NativeSettingsHubOverviewCache.cacheKey, session: session)
    {
      _siteCount = State(initialValue: cached.siteCount)
      _userCount = State(initialValue: cached.userCount)
    }
  }

  /// 使用当前实例语言读取固定文案和动态计数。
  private func t(_ key: String, _ arguments: CVarArg...) -> String {
    let text = L10n.text(key, language: currentLanguage)
    guard !arguments.isEmpty else { return text }
    return String(
      format: text, locale: Locale(identifier: currentLanguage.rawValue), arguments: arguments)
  }

  private var canSearchResources: Bool {
    snapshot.user.allows(.init(category: .search, feature: "search.resource"))
      && policyStore.isResourceSearchEnabled
  }

  private var canManageDownloads: Bool {
    snapshot.user.isSuperuser || snapshot.user.allows(.init(category: .manage))
  }

  private var canManageSites: Bool {
    policyStore.isResourceSearchEnabled
      && (snapshot.user.isSuperuser || snapshot.user.allows(siteManagement))
  }

  private var quickToolItems: [QuickToolItem] {
    var list: [QuickToolItem] = []
    if snapshot.user.isSuperuser {
      list.append(
        QuickToolItem(
          id: "native-workspace-channel-auth",
          title: t("渠道授权"),
          accessibilitySummary: t("渠道授权"),
          symbol: "person.badge.key"
        ) { onNavigate(.channelAuth) }
      )
      list.append(
        QuickToolItem(
          id: "native-shortcut-系统检查",
          title: t("系统检查"),
          accessibilitySummary: t("组件健康与运行状态"),
          symbol: "checkmark.shield"
        ) { onNavigate(.diagnostics(.health)) }
      )
      list.append(
        QuickToolItem(
          id: "native-shortcut-实时日志",
          title: t("实时日志"),
          accessibilitySummary: t("结构化查看与级别过滤"),
          symbol: "terminal"
        ) { onNavigate(.diagnostics(.liveLog)) }
      )
      list.append(
        QuickToolItem(
          id: "native-shortcut-词表",
          title: t("词表管理"),
          accessibilitySummary: t("识别词、屏蔽词与规则"),
          symbol: "character.book.closed"
        ) { onNavigate(.diagnostics(.words)) }
      )
    }
    if snapshot.user.isSuperuser {
      list.append(
        QuickToolItem(
          id: "native-shortcut-识别与规则",
          title: t("识别规则"),
          accessibilitySummary: t("名称识别与规则验证"),
          symbol: "text.magnifyingglass"
        ) { onNavigate(.diagnostics(.ruleTest)) }
      )
    }
    if snapshot.user.isSuperuser {
      list.append(
        QuickToolItem(
          id: "native-shortcut-网络测试",
          title: t("网络测试"),
          accessibilitySummary: t("自动测速与连通检测"),
          symbol: "network"
        ) { onNavigate(.diagnostics(.nettest)) }
      )
    }
    return list
  }

  private var mediaEntries: [MenuEntryItem] {
    var list: [MenuEntryItem] = []
    if snapshot.user.allows(.init(category: .library)),
      snapshot.user.allows(.init(category: .subscribe))
    {
      list.append(
        MenuEntryItem(
          id: "native-workspace-library", title: t("媒体库"), subtitle: nil, symbol: "play.rectangle"
        ) { onNavigate(.mediaLibrary) }
      )
    }
    if canSearchResources {
      list.append(
        MenuEntryItem(
          id: "native-workspace-resources",
          title: t("站点资源"),
          subtitle: t("多站检索"),
          symbol: "magnifyingglass"
        ) { onNavigate(.resources) }
      )
    }
    if canManageDownloads {
      if policyStore.isResourceSearchEnabled {
        list.append(
          MenuEntryItem(
            id: "native-workspace-downloads",
            title: t("下载管理"),
            subtitle: t("任务与传输"),
            symbol: "arrow.down.circle"
          ) { onNavigate(.downloads) }
        )
      }
      list.append(
        MenuEntryItem(
          id: "native-workspace-history",
          title: t("整理历史"),
          subtitle: t("入库与重整理"),
          symbol: "clock.arrow.circlepath"
        ) { onNavigate(.history) }
      )
      list.append(
        MenuEntryItem(
          id: "native-workspace-files",
          title: t("文件管理"),
          subtitle: t("目录与文件"),
          symbol: "folder"
        ) { onNavigate(.files) }
      )
    }
    return list
  }

  private var systemExtensionEntries: [MenuEntryItem] {
    var list: [MenuEntryItem] = []
    if snapshot.user.isSuperuser {
      list.append(
        MenuEntryItem(
          id: "native-overflow-plugin-market",
          title: t("插件中心"),
          subtitle: t("已安装 · 市场"),
          symbol: "puzzlepiece.extension"
        ) { onNavigate(.pluginMarket) }
      )
    }
    if canManageDownloads {
      list.append(
        MenuEntryItem(
          id: "native-workspace-workflows",
          title: t("工作流"),
          subtitle: t("节点自动化"),
          symbol: "flowchart"
        ) { onNavigate(.workflows) }
      )
    }
    if canManageSites {
      list.append(
        MenuEntryItem(
          id: "native-workspace-sites",
          title: t("站点管理"),
          subtitle: siteCount.map { t("%d 启用", $0) } ?? t("索引与流量"),
          symbol: "globe"
        ) { onNavigate(.sites) }
      )
    }
    if snapshot.user.isSuperuser {
      list.append(
        MenuEntryItem(
          id: "native-workspace-users",
          title: t("用户管理"),
          subtitle: userCount.map { t("%d 位成员", $0) } ?? t("权限角色"),
          symbol: "person.2"
        ) { onNavigate(.users) }
      )
    }
    return list
  }

  var body: some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let maxCanvasWidth: CGFloat =
      resolvedWidth >= 980 ? 960 : (resolvedWidth >= 680 ? 820 : 740)
    let toolColumnCount: Int =
      dynamicTypeSize.isAccessibilitySize ? 2 : (resolvedWidth >= 820 ? 6 : 3)
    let toolColumns = Array(
      repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
      count: toolColumnCount
    )

    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if !quickToolItems.isEmpty {
            quickToolsSection(columns: toolColumns)
          }

          if !mediaEntries.isEmpty {
            menuGroup(t("资源与整理"), items: mediaEntries)
          }
          if !systemExtensionEntries.isEmpty {
            menuGroup(t("系统与扩展"), items: systemExtensionEntries)
          }
        }
        .frame(maxWidth: maxCanvasWidth, alignment: .leading)
        .padding(.horizontal, NativeDeviceLayout.horizontalMargin(for: resolvedWidth))
        .padding(.top, 12)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity)
      }
      .nativeTrackContainerWidth($containerWidth)
      .scrollIndicators(.hidden)
      .refreshable {
        _ = await policyStore.fetchLatestPolicy()
        await loadOverview(forceRefresh: true)
      }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-more-scroll")
    }
    .navigationTitle(t("更多"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button(action: onOpenSettings) {
          Image(systemName: "gearshape")
        }
        .tint(.primary)
        .accessibilityLabel(t("设置"))
        .accessibilityIdentifier("native-more-settings-btn")
      }
    }
    .task(id: snapshot.scope) {
      await loadOverview(forceRefresh: false)
    }
  }

  // MARK: - 1. 常用功能（含超级管理员专属渠道授权，统一 3×2 单色玻璃方块）

  private func quickToolsSection(columns: [GridItem]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(t("常用功能"))
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .accessibilityAddTraits(.isHeader)

      LazyVGrid(columns: columns, alignment: .center, spacing: 10) {
        ForEach(quickToolItems) { item in
          quickToolTile(item)
        }
      }
    }
  }

  private func quickToolTile(_ item: QuickToolItem) -> some View {
    Button(action: item.action) {
      CinematicPanel(padding: 12, cornerRadius: 18, style: .subtle, showsShadow: false) {
        VStack(spacing: 8) {
          Image(systemName: item.symbol)
            .font(.system(size: 20, weight: .regular))
            .foregroundStyle(.primary.opacity(0.92))
            .frame(height: 24)
            .accessibilityHidden(true)

          Text(item.title)
            .font(.caption.weight(.medium))
            .foregroundStyle(.primary.opacity(0.94))
            .lineLimit(1)
            .minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity, minHeight: 54)
      }
      .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(item.title)，\(item.accessibilitySummary)")
    .accessibilityIdentifier(item.id)
  }

  // MARK: - 4. Web 分类分组列表（开始 / 订阅 / 整理 / 系统）

  private func menuGroup(_ title: String, items: [MenuEntryItem]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .accessibilityAddTraits(.isHeader)

      CinematicPanel(padding: 0, cornerRadius: 22, showsShadow: false) {
        VStack(spacing: 0) {
          ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            if index > 0 {
              Divider()
                .overlay(NativeTheme.divider)
                .padding(.leading, 52)
            }
            menuRow(item)
          }
        }
      }
    }
  }

  private func menuRow(_ item: MenuEntryItem) -> some View {
    Button(action: item.action) {
      HStack(spacing: 14) {
        Image(systemName: item.symbol)
          .font(.system(size: 18, weight: .regular))
          .foregroundStyle(.primary.opacity(0.92))
          .frame(width: 24, height: 24)
          .accessibilityHidden(true)

        Text(item.title)
          .font(.body)
          .foregroundStyle(.primary)
          .lineLimit(1)

        Spacer(minLength: 8)

        if let subtitle = item.subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        Image(systemName: "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.secondary.opacity(0.55))
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .frame(minHeight: 54)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(item.id)
  }

  // MARK: - 概览数据加载（复用设置中心缓存键）

  private func loadOverview(forceRefresh: Bool) async {
    guard snapshot.user.isSuperuser else {
      return
    }
    let cacheKey = NativeSettingsHubOverviewCache.cacheKey
    if !forceRefresh,
      let cached: NativeSettingsHubOverviewCache = NativePageDataCache.shared.get(
        cacheKey, session: session)
    {
      siteCount = cached.siteCount
      userCount = cached.userCount
      return
    }

    let allowResourceSearchFetch = policyStore.isResourceSearchEnabled
    async let sitesTask: [NativeSettingsSiteBrief]? = {
      guard allowResourceSearchFetch else { return nil }
      guard let ep = try? APIEndpoint(path: ["site"], trailingSlash: true) else { return nil }
      return try? await session.request(
        ep, as: [NativeSettingsSiteBrief].self, requiring: .init(category: .admin)
      ).value
    }()
    async let usersTask: [NativeSettingsIDBrief]? = {
      guard let ep = try? APIEndpoint(path: ["user"], trailingSlash: true) else { return nil }
      return try? await session.request(
        ep, as: [NativeSettingsIDBrief].self, requiring: .init(category: .admin)
      ).value
    }()

    let (sites, users) = await (sitesTask, usersTask)
    guard !Task.isCancelled else { return }
    if let sites { siteCount = sites.filter(\.isActive).count }
    if let users { userCount = users.count }

    let previous: NativeSettingsHubOverviewCache? = NativePageDataCache.shared.get(
      cacheKey, session: session)
    NativePageDataCache.shared.set(
      NativeSettingsHubOverviewCache(
        storage: previous?.storage,
        siteCount: siteCount,
        userCount: userCount,
        pendingAuthCount: previous?.pendingAuthCount ?? 0,
        approvedAuthCount: previous?.approvedAuthCount ?? 0,
        downloaderCount: previous?.downloaderCount,
        mediaServerCount: previous?.mediaServerCount),
      for: cacheKey, session: session)
  }
}
