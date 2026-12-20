import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生「更多」工作台：统一采用与「设置」一致的毛玻璃卡片与单色线性图标语言。
/// 顶部承载实时存储空间概览、双列管理状态卡（用户管理 / 渠道授权）与 3×2 常用功能（系统诊断工具）；
/// 下方严格对齐 Web 端菜单分类（开始 / 订阅 / 整理 / 系统）收纳全部功能与管理入口，无重复入口。
@MainActor
struct NativeMoreHubPage: View {
  let session: NativeSession
  let snapshot: NativeSessionSnapshot
  let currentLanguage: AppLanguage
  let onNavigate: (NativeWorkspaceDestination) -> Void
  let onOpenSettings: () -> Void

  @State private var storage: NativeSettingsStorageBrief?
  @State private var siteCount: Int?
  @State private var userCount: Int?
  @State private var pendingAuthCount: Int = 0
  @State private var approvedAuthCount: Int = 0
  @State private var isOverviewLoading: Bool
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
      _storage = State(initialValue: cached.storage)
      _siteCount = State(initialValue: cached.siteCount)
      _userCount = State(initialValue: cached.userCount)
      _pendingAuthCount = State(initialValue: cached.pendingAuthCount)
      _approvedAuthCount = State(initialValue: cached.approvedAuthCount)
      _isOverviewLoading = State(initialValue: false)
    } else {
      _isOverviewLoading = State(initialValue: snapshot.user.isSuperuser)
    }
  }

  /// 使用当前实例语言读取固定文案和动态计数。
  private func t(_ key: String, _ arguments: CVarArg...) -> String {
    let text = L10n.text(key, language: currentLanguage)
    guard !arguments.isEmpty else { return text }
    return String(
      format: text, locale: Locale(identifier: currentLanguage.rawValue), arguments: arguments)
  }

  private var canDiscover: Bool {
    snapshot.user.allows(.init(category: .discovery))
  }

  private var canSearchResources: Bool {
    snapshot.user.allows(.init(category: .search)) && policyStore.isResourceSearchEnabled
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
          id: "native-shortcut-系统检查",
          title: t("系统检查"),
          accessibilitySummary: t("组件健康与运行状态"),
          symbol: "checkmark.shield"
        ) { onNavigate(.diagnostics(.health)) }
      )
      list.append(
        QuickToolItem(
          id: "native-shortcut-定时服务",
          title: t("定时服务"),
          accessibilitySummary: t("后台任务查看与触发"),
          symbol: "clock.arrow.2.circlepath"
        ) { onNavigate(.diagnostics(.scheduler)) }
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
    if canDiscover || snapshot.user.isSuperuser {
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

  private var startEntries: [MenuEntryItem] {
    guard canSearchResources else { return [] }
    return [
      MenuEntryItem(
        id: "native-workspace-resources",
        title: t("站点资源"),
        subtitle: t("多站检索"),
        symbol: "magnifyingglass"
      ) { onNavigate(.resources) }
    ]
  }

  private var subscribeEntries: [MenuEntryItem] {
    guard canManageDownloads else { return [] }
    return [
      MenuEntryItem(
        id: "native-workspace-workflows",
        title: t("工作流"),
        subtitle: t("节点自动化"),
        symbol: "flowchart"
      ) { onNavigate(.workflows) }
    ]
  }

  private var organizeEntries: [MenuEntryItem] {
    guard canManageDownloads else { return [] }
    var list: [MenuEntryItem] = []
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
    return list
  }

  private var systemEntries: [MenuEntryItem] {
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
          if snapshot.user.isSuperuser {
            if let storage, storage.total > 0 {
              storageTelemetryCard(storage)
            } else if isOverviewLoading && storage == nil {
              storageTelemetrySkeletonCard
            }
          }

          managementStatusGrid

          if !quickToolItems.isEmpty {
            quickToolsSection(columns: toolColumns)
          }

          if !startEntries.isEmpty {
            menuGroup(t("开始"), items: startEntries)
          }
          if !subscribeEntries.isEmpty {
            menuGroup(t("订阅"), items: subscribeEntries)
          }
          if !organizeEntries.isEmpty {
            menuGroup(t("整理"), items: organizeEntries)
          }
          if !systemEntries.isEmpty {
            menuGroup(t("系统"), items: systemEntries)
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

  // MARK: - 1. 顶部存储空间概览卡（仅管理员）

  private var storageTelemetrySkeletonCard: some View {
    let host = session.instance.address.url.host ?? session.instance.address.url.absoluteString
    return CinematicPanel(padding: 16, cornerRadius: 22) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
          Circle().fill(NativeTheme.success).frame(width: 7, height: 7)
          Text(host)
            .font(.footnote.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer(minLength: 8)
          NativeSkeletonBlock(width: 108, height: 13, cornerRadius: 5)
        }
        NativeSkeletonBlock(height: 8, cornerRadius: 4)
        HStack {
          NativeSkeletonBlock(width: 76, height: 12, cornerRadius: 5)
          Spacer()
          NativeSkeletonBlock(width: 86, height: 12, cornerRadius: 5)
        }
      }
      .frame(minHeight: 64)
    }
    .nativeSkeletonShimmer()
  }

  private func storageTelemetryCard(_ storage: NativeSettingsStorageBrief) -> some View {
    let host = session.instance.address.url.host ?? session.instance.address.url.absoluteString
    let ratio = storage.usedRatio
    let percentText = "\(Int((ratio * 100).rounded()))%"
    let freeBytes = max(storage.total - storage.used, 0)
    return CinematicPanel(padding: 16, cornerRadius: 22) {
      VStack(alignment: .leading, spacing: 11) {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
          Circle().fill(NativeTheme.success).frame(width: 7, height: 7)
          Text(host)
            .font(.footnote.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer(minLength: 8)
          Text(
            "\(NativeSettingsHubPage.formatBytes(storage.used)) / \(NativeSettingsHubPage.formatBytes(storage.total))"
          )
          .font(.footnote.monospacedDigit().weight(.medium))
          .foregroundStyle(.primary.opacity(0.92))
        }
        GeometryReader { bar in
          let w = max(bar.size.width, 1)
          let usedW = max(w * min(max(ratio, 0.04), 1.0), 8)
          ZStack(alignment: .leading) {
            Capsule().fill(NativeTheme.chipFill)
            Capsule()
              .fill(
                LinearGradient(
                  colors: [appearance.accentColor, NativeTheme.pink],
                  startPoint: .leading, endPoint: .trailing)
              )
              .frame(width: usedW)
          }
        }
        .frame(height: 8)
        HStack {
          HStack(spacing: 5) {
            Circle().fill(appearance.accentColor).frame(width: 6, height: 6)
            Text(t("已用 %@", percentText))
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Spacer()
          Text(t("可用 %@", NativeSettingsHubPage.formatBytes(freeBytes)))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
    }
  }

  // MARK: - 2. 顶部双列状态卡（用户管理 / 渠道授权）

  @ViewBuilder
  private var managementStatusGrid: some View {
    if snapshot.user.isSuperuser {
      let columns =
        dynamicTypeSize.isAccessibilitySize
        ? [GridItem(.flexible())]
        : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
      LazyVGrid(columns: columns, spacing: 12) {
        compactStatusCard(
          title: t("用户管理"),
          statusText: userCount.map { t("%d 位成员", $0) } ?? t("权限角色"),
          symbol: "person.2",
          iconTint: NativeTheme.info,
          statusTint: NativeTheme.success,
          id: "native-workspace-users"
        ) { onNavigate(.users) }

        compactStatusCard(
          title: t("渠道授权"),
          statusText: pendingAuthCount > 0
            ? t("%d 待审批", pendingAuthCount) : t("已授 %d", approvedAuthCount),
          symbol: "person.badge.key",
          iconTint: appearance.accentColor,
          statusTint: pendingAuthCount > 0 ? NativeTheme.warning : NativeTheme.success,
          id: "native-workspace-channel-auth"
        ) { onNavigate(.channelAuth) }
      }
    } else {
      compactStatusCard(
        title: t("渠道授权与绑定"),
        statusText: t("生成 5 分钟渠道关联绑定码"),
        symbol: "person.badge.key",
        iconTint: appearance.accentColor,
        statusTint: NativeTheme.success,
        id: "native-workspace-channel-auth"
      ) { onNavigate(.channelAuth) }
    }
  }

  private func compactStatusCard(
    title: String,
    statusText: String,
    symbol: String,
    iconTint: Color,
    statusTint: Color,
    id: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      CinematicPanel(padding: 15, cornerRadius: 22) {
        VStack(alignment: .leading, spacing: 16) {
          Image(systemName: symbol)
            .font(.system(size: 21, weight: .medium))
            .foregroundStyle(iconTint)
            .frame(width: 26, height: 26, alignment: .leading)
          VStack(alignment: .leading, spacing: 4) {
            Text(title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
            HStack(spacing: 5) {
              Circle().fill(statusTint).frame(width: 6, height: 6)
              Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
      }
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(title)，\(statusText)")
    .accessibilityIdentifier(id)
  }

  // MARK: - 3. 常用功能（原系统工具，统一 3×2 单色玻璃方块）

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
      isOverviewLoading = false
      return
    }
    let cacheKey = NativeSettingsHubOverviewCache.cacheKey
    if !forceRefresh,
      let cached: NativeSettingsHubOverviewCache = NativePageDataCache.shared.get(
        cacheKey, session: session)
    {
      storage = cached.storage
      siteCount = cached.siteCount
      userCount = cached.userCount
      pendingAuthCount = cached.pendingAuthCount
      approvedAuthCount = cached.approvedAuthCount
      isOverviewLoading = false
      return
    }
    if storage == nil {
      isOverviewLoading = true
    }
    defer { isOverviewLoading = false }

    let allowResourceSearchFetch = policyStore.isResourceSearchEnabled
    async let storageTask: NativeSettingsStorageBrief? = {
      guard let ep = try? APIEndpoint(path: ["dashboard", "storage"]) else { return nil }
      return try? await session.request(
        ep, as: NativeSettingsStorageBrief.self, requiring: .init(category: .admin)
      ).value
    }()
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
    async let authTask: NativeChannelAuthListData? = {
      guard let ep = try? APIEndpoint(path: ["authorization"], trailingSlash: true) else {
        return nil
      }
      return try? await session.request(
        ep, as: NativeChannelAuthListData.self, requiring: .init(category: .admin)
      ).value
    }()

    let (s, sites, users, auth) = await (storageTask, sitesTask, usersTask, authTask)
    guard !Task.isCancelled else { return }
    if let s, s.total > 0 { storage = s }
    if let sites { siteCount = sites.filter(\.isActive).count }
    if let users { userCount = users.count }
    if let auth {
      pendingAuthCount = auth.members.filter { $0.status == "pending" }.count
      approvedAuthCount = auth.members.filter { $0.status == "approved" }.count
    }

    let previous: NativeSettingsHubOverviewCache? = NativePageDataCache.shared.get(
      cacheKey, session: session)
    NativePageDataCache.shared.set(
      NativeSettingsHubOverviewCache(
        storage: storage,
        siteCount: siteCount,
        userCount: userCount,
        pendingAuthCount: pendingAuthCount,
        approvedAuthCount: approvedAuthCount,
        downloaderCount: previous?.downloaderCount,
        mediaServerCount: previous?.mediaServerCount),
      for: cacheKey, session: session)
  }
}
