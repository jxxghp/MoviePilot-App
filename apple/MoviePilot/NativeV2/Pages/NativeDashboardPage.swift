import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 与认证会话绑定的后台服务状态；主壳负责触发请求，保留中的仪表盘页面观察结果。
@MainActor
final class NativeDashboardScheduleRefreshCoordinator: ObservableObject {
  /// 仅解码组件身份与显隐，让主壳尊重用户关闭后台服务卡片的设置。
  private struct StoredWidgetVisibility: Decodable {
    let id: String
    let enabled: Bool
  }

  private static var current: NativeDashboardScheduleRefreshCoordinator?

  /// 返回当前实例与账号作用域对应的协调器，切换会话时撤销旧请求。
  static func shared(for session: NativeSession) -> NativeDashboardScheduleRefreshCoordinator {
    if let existing = current, existing.session.scope == session.scope {
      return existing
    }
    current?.cancelPendingRefresh()
    let created = NativeDashboardScheduleRefreshCoordinator(session: session)
    current = created
    return created
  }

  let session: NativeSession
  @Published private(set) var schedules: [NativeDashboardSchedule]?
  @Published private(set) var refreshFailed = false
  @Published private(set) var hasLoadedOnce = false
  @Published private(set) var isActive = false
  @Published private(set) var scheduleRefreshVersion = 0
  private var requestID = UUID()
  private var inFlightTask: Task<Void, Never>?
  private var lastCompletedAt: Date = .distantPast

  /// 从当前会话缓存恢复列表，避免页面首次显示前丢失旧数据。
  private init(session: NativeSession) {
    self.session = session
    if let cached: NativeDashboardCacheSnapshot = NativePageDataCache.shared.get(
      "dashboard|overview.v3", session: session)
    {
      schedules = cached.schedules
      hasLoadedOnce = true
    }
  }

  /// 使离开「我的」或认证切换前启动的请求失效，避免迟到响应更新卡片。
  func cancelPendingRefresh() {
    requestID = UUID()
    inFlightTask?.cancel()
    inFlightTask = nil
  }

  /// 由主壳统一传入标签与前台状态，保留页面观察同一对象以启动或取消遥测轮询。
  func setActive(_ active: Bool) {
    guard isActive != active else { return }
    isActive = active
    if active {
      Task {
        guard isActive else { return }
        await refresh()
      }
    } else {
      cancelPendingRefresh()
    }
  }

  /// 选中「我的」、恢复前台或周期更新时读取后台服务，合并并发请求并节流 2 秒内重复首次拉取。
  func refresh(force: Bool = false) async {
    guard force || (isActive && hasLoadedOnce), session.user.isSuperuser, scheduleWidgetIsEnabled,
      (try? session.checkActive()) != nil
    else { return }
    if let running = inFlightTask {
      await running.value
      return
    }
    if !force && Date().timeIntervalSince(lastCompletedAt) < 2 {
      return
    }
    let currentRequestID = UUID()
    requestID = currentRequestID
    let task = Task<Void, Never> { @MainActor in
      defer {
        if self.requestID == currentRequestID {
          self.inFlightTask = nil
        }
      }
      let latest: [NativeDashboardSchedule]?
      do {
        let endpoint = try APIEndpoint(path: ["dashboard", "schedule"])
        latest = try await session.request(
          endpoint, as: [NativeDashboardSchedule].self, requiring: .init(category: .admin)
        ).value
      } catch {
        latest = nil
      }
      guard requestID == currentRequestID, !Task.isCancelled,
        (try? session.checkActive()) != nil
      else { return }
      hasLoadedOnce = true
      lastCompletedAt = Date()
      if let latest {
        schedules = latest
        scheduleRefreshVersion += 1
        saveScheduleCache(latest)
      }
      refreshFailed = latest == nil
    }
    inFlightTask = task
    await task.value
  }

  /// 后台服务卡片关闭时跳过请求，未保存组件配置时采用默认开启状态。
  private var scheduleWidgetIsEnabled: Bool {
    guard let raw = UserDefaults.standard.string(forKey: "nativeV2.dashboardWidgets.v2"),
      let data = raw.data(using: .utf8),
      let widgets = try? JSONDecoder().decode([StoredWidgetVisibility].self, from: data)
    else { return true }
    return widgets.first(where: { $0.id == "schedules" })?.enabled ?? true
  }

  /// 仅替换页面快照中的服务列表，保留其余已缓存数据。
  private func saveScheduleCache(_ latest: [NativeDashboardSchedule]) {
    guard
      let cached: NativeDashboardCacheSnapshot = NativePageDataCache.shared.get(
        "dashboard|overview.v3", session: session)
    else { return }
    NativePageDataCache.shared.set(
      NativeDashboardCacheSnapshot(
        statistics: cached.statistics, storage: cached.storage, recentImports: cached.recentImports,
        downloader: cached.downloader, activeDownloads: cached.activeDownloads,
        cpuSamples: cached.cpuSamples, memory: cached.memory, networkSamples: cached.networkSamples,
        transferTrend: cached.transferTrend, schedules: latest, systemInfo: cached.systemInfo,
        pluginWidgets: cached.pluginWidgets, pluginWidgetsLoaded: cached.pluginWidgetsLoaded,
        communityProfile: cached.communityProfile),
      for: "dashboard|overview.v3", session: session)
  }
}

/// 登录后的原生「我的」枢纽与「系统监控与诊断」二级页面：
/// - `.mineHub` 模式聚合个人身份、精简片库概览、「媒体流转」状态即入口卡片、「运营与扩展」精简列表与「系统监控与诊断」摘要条，并按权限动态保持均衡布局；
/// - `.systemMonitor` 模式提供完整的 6 项排障工具箱与全量主机遥测仪表盘（含组件自定义）。
@MainActor
struct NativeDashboardPage: View {
  /// 展示形态：主标签「我的」枢纽，或二级「系统监控与诊断」工作台。
  enum PresentationMode: Hashable {
    case mineHub
    case systemMonitor
  }

  /// 「媒体流转」单张极简 Bento 状态入口卡片描述（大图标 + 标题 + 状态圆点与单行摘要）。
  private struct PipelineCardItem: Identifiable {
    let id: String
    let title: String
    let statusText: String
    let statusDot: Color
    let symbol: String
    let iconColors: [Color]
    let destination: NativeWorkspaceDestination
  }

  /// 分组菜单行描述。
  private struct HubRowItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let accentSubtitle: Bool
    let action: () -> Void
  }

  /// 排障工具磁贴描述。
  private struct DiagnosticTileItem: Identifiable {
    let id: String
    let title: String
    let summary: String
    let symbol: String
    let tool: NativeDiagnosticsToolsPage.Tool
  }

  let session: NativeSession
  let snapshot: NativeSessionSnapshot
  let currentLanguage: AppLanguage
  @ObservedObject var scheduleCoordinator: NativeDashboardScheduleRefreshCoordinator
  let presentation: PresentationMode
  let onOpenMessages: (() -> Void)?
  let onOpenSettings: (() -> Void)?
  let onOpenLibraryTab: (() -> Void)?
  let onNavigate: ((NativeWorkspaceDestination) -> Void)?
  let scrollToTopToken: Int

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @ObservedObject private var policyStore: NativeGlobalUserPolicyStore
  @AppStorage("nativeV2.dashboardWidgets.v2") private var storedWidgetsJSON = ""
  @State private var reloadID = UUID()
  @State private var statistics: NativeDashboardStatistics?
  @State private var storage: NativeDashboardStorage?
  @State private var recentImports: [NativeDashboardRecentImport] = []
  @State private var activeDownloads: [NativeDashboardDownloadTask] = []
  @State private var siteCount: Int?
  @State private var userCount: Int?
  @State private var pendingAuthCount: Int = 0
  /// 实时遥测独立存放：页面只持有引用而不订阅，轮询结果不会让整页重算。
  @State private var realtime: NativeDashboardRealtimeModel
  @State private var realtimePresence = NativeDashboardRealtimePresence()
  @State private var showsAllSchedules = false
  @State private var transferTrend: [Int] = []
  @State private var systemInfo: NativeDashboardSystemInfo?
  @State private var pluginWidgets: [NativeDashboardPluginWidget] = []
  @State private var pluginWidgetsLoaded = false
  @State private var communityProfile: CommunityProfile?
  @State private var presentedMedalKey: PresentedCommunityMedalKey?
  @State private var widgetItems: [NativeDashboardWidgetConfig] =
    NativeDashboardWidgetConfig.defaults
  @State private var showsWidgetEditor = false
  @State private var loading = false
  @State private var hasLoadedOnce = false
  @State private var failedSections: [String] = []
  @State private var isPageVisible = false
  @State private var containerWidth: CGFloat = 0
  @Namespace private var detailZoomNamespace

  /// 优先从会话级缓存同步恢复数据，避免切换标签时闪烁加载态。
  init(
    session: NativeSession,
    snapshot: NativeSessionSnapshot,
    currentLanguage: AppLanguage = .current,
    scheduleCoordinator: NativeDashboardScheduleRefreshCoordinator,
    presentation: PresentationMode = .mineHub,
    onOpenMessages: (() -> Void)? = nil,
    onOpenSettings: (() -> Void)? = nil,
    onOpenLibraryTab: (() -> Void)? = nil,
    onNavigate: ((NativeWorkspaceDestination) -> Void)? = nil,
    scrollToTopToken: Int = 0
  ) {
    self.session = session
    self.snapshot = snapshot
    self.currentLanguage = currentLanguage
    self.scheduleCoordinator = scheduleCoordinator
    self.presentation = presentation
    self.onOpenMessages = onOpenMessages
    self.onOpenSettings = onOpenSettings
    self.onOpenLibraryTab = onOpenLibraryTab
    self.onNavigate = onNavigate
    self.scrollToTopToken = scrollToTopToken
    _policyStore = ObservedObject(wrappedValue: NativeGlobalUserPolicyStore.shared(for: session))
    let realtimeModel = NativeDashboardRealtimeModel()
    if let cached: NativeDashboardCacheSnapshot = NativePageDataCache.shared.get(
      "dashboard|overview.v3", session: session)
    {
      _statistics = State(initialValue: cached.statistics)
      _storage = State(initialValue: cached.storage)
      _recentImports = State(initialValue: cached.recentImports)
      _activeDownloads = State(initialValue: cached.activeDownloads)
      realtimeModel.restore(
        cpuSamples: cached.cpuSamples, memory: cached.memory,
        networkSamples: cached.networkSamples, downloader: cached.downloader)
      _realtimePresence = State(initialValue: realtimeModel.presence)
      _transferTrend = State(initialValue: cached.transferTrend)
      _systemInfo = State(initialValue: cached.systemInfo)
      _pluginWidgets = State(initialValue: cached.pluginWidgets)
      _communityProfile = State(initialValue: cached.communityProfile)
      _hasLoadedOnce = State(initialValue: true)
    }
    if snapshot.user.isSuperuser,
      let overview: NativeSettingsHubOverviewCache = NativePageDataCache.shared.get(
        NativeSettingsHubOverviewCache.cacheKey, session: session)
    {
      _siteCount = State(initialValue: overview.siteCount)
      _userCount = State(initialValue: overview.userCount)
      _pendingAuthCount = State(initialValue: overview.pendingAuthCount)
    }
    _realtime = State(initialValue: realtimeModel)
  }

  private func t(_ key: String) -> String {
    L10n.text(key, language: currentLanguage)
  }

  private func formatted(_ key: String, _ arguments: CVarArg...) -> String {
    String(
      format: t(key),
      locale: Locale(identifier: currentLanguage.rawValue),
      arguments: arguments
    )
  }

  private var canLibrary: Bool {
    snapshot.user.allows(.init(category: .library))
  }

  private var canSearchResources: Bool {
    snapshot.user.allows(.init(category: .search, feature: "search.resource"))
      && policyStore.isResourceSearchEnabled
  }

  private var canManageDownloads: Bool {
    snapshot.user.isSuperuser || snapshot.user.allows(.init(category: .manage))
  }

  private var canViewHistory: Bool {
    snapshot.user.isSuperuser
      || snapshot.user.allows(.init(category: .manage, feature: "manage.history"))
  }

  private var canManageSites: Bool {
    policyStore.isResourceSearchEnabled
      && (snapshot.user.isSuperuser || snapshot.user.allows(siteManagement))
  }

  /// 「媒体流转」状态即入口卡片列表：按当前用户权限和全局开关动态装配。
  private var pipelineCards: [PipelineCardItem] {
    var list: [PipelineCardItem] = []
    let neutralDot = Color.secondary.opacity(0.55)
    if canManageDownloads && policyStore.isResourceSearchEnabled {
      let activeCount = activeDownloads.count
      let speed = realtime.downloader?.downloadSpeedValue ?? 0
      let statusText: String = {
        if speed > 0 {
          return "↓ \(Self.speedText(speed))"
        }
        if activeCount > 0 {
          return formatted("%d 个任务", activeCount)
        }
        return t("空闲")
      }()
      let isActive = activeCount > 0 || speed > 0
      list.append(
        PipelineCardItem(
          id: "native-workspace-downloads",
          title: t("下载管理"),
          statusText: statusText,
          statusDot: isActive ? NativeTheme.success : neutralDot,
          symbol: "arrow.down.circle.fill",
          iconColors: [
            Color(red: 0.36, green: 0.78, blue: 0.99),
            Color(red: 0.08, green: 0.52, blue: 0.99),
          ],
          destination: .downloads
        )
      )
    }
    if canViewHistory {
      let visibleImports = recentImports.filter { policyStore.policy.allowsMediaType($0.type) }
      let statusText =
        visibleImports.isEmpty
        ? t("暂无记录")
        : formatted("近期 %d 条", visibleImports.count)
      list.append(
        PipelineCardItem(
          id: "native-workspace-history",
          title: t("整理历史"),
          statusText: statusText,
          statusDot: visibleImports.isEmpty ? neutralDot : NativeTheme.success,
          symbol: "clock.fill",
          iconColors: [
            Color(red: 0.25, green: 0.85, blue: 0.62),
            Color(red: 0.06, green: 0.66, blue: 0.46),
          ],
          destination: .history
        )
      )
    }
    if canManageDownloads {
      let statusText: String = {
        guard let storage else { return t("浏览存储") }
        return formatted(
          "剩 %@", Self.storageSize(max(0, storage.totalStorage - storage.usedStorage)))
      }()
      let dotColor: Color = {
        guard let storage else { return neutralDot }
        return storage.usage >= 0.9 ? NativeTheme.warning : NativeTheme.success
      }()
      list.append(
        PipelineCardItem(
          id: "native-workspace-files",
          title: t("文件管理"),
          statusText: statusText,
          statusDot: dotColor,
          symbol: "folder.fill",
          iconColors: [
            Color(red: 1.0, green: 0.79, blue: 0.26),
            Color(red: 0.96, green: 0.56, blue: 0.11),
          ],
          destination: .files
        )
      )
    }
    if canSearchResources {
      let hasSites = (siteCount ?? 0) > 0
      let statusText = hasSites ? formatted("%d 站可用", siteCount ?? 0) : t("多站检索")
      list.append(
        PipelineCardItem(
          id: "native-workspace-resources",
          title: t("站点资源"),
          statusText: statusText,
          statusDot: hasSites ? NativeTheme.success : neutralDot,
          symbol: "magnifyingglass.circle.fill",
          iconColors: [
            Color(red: 0.76, green: 0.50, blue: 0.99),
            Color(red: 0.52, green: 0.30, blue: 0.96),
          ],
          destination: .resources
        )
      )
    }
    return list
  }

  /// 「运营与扩展」精简菜单列表（最多 4 项），按权限动态过滤。
  private var operationsRows: [HubRowItem] {
    var list: [HubRowItem] = []
    if canManageSites {
      list.append(
        HubRowItem(
          id: "native-workspace-sites",
          title: t("站点管理"),
          subtitle: siteCount.map { formatted("%d 启用", $0) } ?? t("索引与流量"),
          symbol: "globe",
          accentSubtitle: false
        ) { onNavigate?(.sites) }
      )
    }
    if snapshot.user.isSuperuser {
      list.append(
        HubRowItem(
          id: "native-overflow-plugin-market",
          title: t("插件中心"),
          subtitle: t("已安装 · 市场"),
          symbol: "puzzlepiece.extension",
          accentSubtitle: false
        ) { onNavigate?(.pluginMarket) }
      )
    }
    if canManageDownloads {
      list.append(
        HubRowItem(
          id: "native-workspace-workflows",
          title: t("工作流"),
          subtitle: t("节点自动化"),
          symbol: "flowchart",
          accentSubtitle: false
        ) { onNavigate?(.workflows) }
      )
    }
    if snapshot.user.isSuperuser {
      list.append(
        HubRowItem(
          id: "native-workspace-words-rules",
          title: t("词表与识别"),
          subtitle: t("词表 · 规则验证"),
          symbol: "text.book.closed",
          accentSubtitle: false
        ) { onNavigate?(.diagnostics(.words)) }
      )
      let membersSubtitle: String = {
        if pendingAuthCount > 0 {
          return formatted("%d 待审批", pendingAuthCount)
        }
        if let userCount, userCount > 0 {
          return formatted("%d 位成员", userCount)
        }
        return t("用户与渠道授权")
      }()
      list.append(
        HubRowItem(
          id: "native-workspace-members-auth",
          title: t("成员与授权"),
          subtitle: membersSubtitle,
          symbol: "person.2",
          accentSubtitle: pendingAuthCount > 0
        ) { onNavigate?(.membersAndAuth(.members)) }
      )
    } else {
      list.append(
        HubRowItem(
          id: "native-workspace-channel-auth",
          title: t("渠道授权"),
          subtitle: t("个人渠道绑定码"),
          symbol: "person.badge.key",
          accentSubtitle: false
        ) { onNavigate?(.membersAndAuth(.channelAuth)) }
      )
    }
    return list
  }

  /// 4 项系统诊断快捷磁贴（收纳于「系统监控与诊断」可编排模块中，4 个一行）。
  private var diagnosticTiles: [DiagnosticTileItem] {
    [
      DiagnosticTileItem(
        id: "native-shortcut-系统检查", title: t("系统检查"),
        summary: t("组件健康与运行状态"), symbol: "checkmark.shield", tool: .health),
      DiagnosticTileItem(
        id: "native-shortcut-网络测试", title: t("网络测试"),
        summary: t("自动测速与连通检测"), symbol: "network", tool: .nettest),
      DiagnosticTileItem(
        id: "native-shortcut-实时日志", title: t("实时日志"),
        summary: t("结构化查看与级别过滤"), symbol: "terminal", tool: .liveLog),
      DiagnosticTileItem(
        id: "native-shortcut-定时服务", title: t("定时服务"),
        summary: t("后台任务与执行状态"), symbol: "clock.arrow.2.circlepath", tool: .scheduler),
    ]
  }

  /// 判断某项仪表盘组件在当前全局用户策略下是否允许展示。
  private func isWidgetAllowed(_ item: NativeDashboardWidgetConfig) -> Bool {
    switch item.id {
    case "statistics": return session.user.allows(.init(category: .library))
    case "recentImports", "transferTrend":
      return session.user.allows(.init(category: .manage, feature: "manage.history"))
    case "downloader": return downloaderEnabledByPolicy
    default: return session.user.isSuperuser
    }
  }

  /// 是否已有任意已载入的仪表盘数据块。
  private var hasAnyContent: Bool {
    let hasDownloaderContent =
      policyStore.isResourceSearchEnabled
      && (realtimePresence.hasDownloader || !activeDownloads.isEmpty)
    return statistics != nil || storage != nil || !recentImports.isEmpty
      || hasDownloaderContent
      || realtimePresence.hasCPU || realtimePresence.hasMemory
      || realtimePresence.hasNetwork || !transferTrend.isEmpty
      || scheduleCoordinator.schedules != nil
      || systemInfo != nil || !pluginWidgets.isEmpty
      || (communityProfile?.hasEarnedMedals == true)
  }

  /// 首次进入且尚未完成初次载入时展示仪表盘骨架，顶部用户卡片保持首帧直出。
  private var isInitialLoading: Bool {
    !hasLoadedOnce && !hasAnyContent
  }

  /// 当前已获得的已知社区勋章枚数。
  private var earnedMedalCount: Int {
    guard let profile = communityProfile, profile.hasEarnedMedals else { return 0 }
    return profile.orderedKnownMedals.count
  }

  /// 按展示形态渲染主标签「我的」精简枢纽或二级「系统监控与诊断」工作台。
  var body: some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let margin = NativeDeviceLayout.horizontalMargin(for: resolvedWidth)
    let useTwoColumns = resolvedWidth >= 820 && !dynamicTypeSize.isAccessibilitySize
    ZStack {
      CinematicBackground()
      ScrollViewReader { scrollProxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            Color.clear.frame(height: 0).id("native-dashboard-scroll-top")
            if presentation == .mineHub {
              mineHubContent(resolvedWidth: resolvedWidth, useTwoColumns: useTwoColumns)
            } else {
              systemMonitorContent(
                resolvedWidth: resolvedWidth, margin: margin, useTwoColumns: useTwoColumns)
            }
          }
          .frame(
            maxWidth: presentation == .mineHub
              ? (useTwoColumns ? 960 : 760)
              : (useTwoColumns ? 1160 : 820),
            alignment: .leading
          )
          .padding(.horizontal, margin)
          .padding(.top, 10)
          .padding(.bottom, 40)
          .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .modifier(NativeSoftTopScrollEdge())
        .refreshable {
          _ = await policyStore.fetchLatestPolicy()
          await load(forceRefresh: true)
        }
        .onChange(of: scrollToTopToken) { _ in
          if reduceMotion {
            scrollProxy.scrollTo("native-dashboard-scroll-top", anchor: .top)
          } else {
            withAnimation(.easeOut(duration: 0.28)) {
              scrollProxy.scrollTo("native-dashboard-scroll-top", anchor: .top)
            }
          }
        }
        .accessibilityIdentifier(
          presentation == .mineHub ? "native-dashboard-scroll" : "native-system-monitor-scroll"
        )
      }
    }
    .nativeTrackContainerWidth($containerWidth)
    .navigationTitle(
      presentation == .mineHub
        ? L10n.text("我的", language: currentLanguage)
        : L10n.text("系统监控与诊断", language: currentLanguage)
    )
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .onAppear {
      isPageVisible = true
      syncWidgetsFromStorage()
    }
    .onDisappear { isPageVisible = false }
    .task(id: reloadID) { await load(forceRefresh: false) }
    .task(id: "\(scheduleCoordinator.isActive)|\(isPageVisible)") {
      let shouldPoll =
        isPageVisible && (scheduleCoordinator.isActive || presentation == .systemMonitor)
      guard shouldPoll else {
        realtime.invalidateRates()
        return
      }
      var tick = 0
      while !Task.isCancelled && isPageVisible
        && (scheduleCoordinator.isActive || presentation == .systemMonitor)
      {
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        guard !Task.isCancelled && isPageVisible else { break }
        tick += 1
        await pollRealtimeMetrics(includeMemory: tick % 2 == 0)
        if tick % 2 == 0, !Task.isCancelled {
          await scheduleCoordinator.refresh()
        }
      }
    }
    .onChange(of: downloaderEnabled) { enabled in
      if !enabled { realtime.invalidateRates() }
      if enabled, isPageVisible, hasLoadedOnce {
        Task { await loadDownloaderTelemetryIfNeeded() }
      }
    }
    .sheet(isPresented: $showsWidgetEditor) {
      let isMinePluginMode = presentation == .mineHub
      NativeDashboardWidgetsSheet(
        initialItems: widgetItems,
        hiddenIDs: Set(
          widgetItems.filter { item in
            if isMinePluginMode {
              return !item.id.hasPrefix("plugin:") || !isWidgetAllowed(item)
                || !hasRenderableWidgetContent(for: item)
            }
            return !isWidgetAllowed(item) || item.id == "communityMedals"
              || item.id == "statistics" || item.id == "recentImports"
              || item.id == "transferTrend" || item.id.hasPrefix("plugin:")
          }.map(\.id)),
        title: isMinePluginMode ? t("自定义插件卡片") : t("自定义监控模块"),
        footerText: isMinePluginMode
          ? t("开关显隐并调整插件卡片展示顺序")
          : t("隐藏的组件不会在系统监控中显示，可随时重新开启。")
      ) { updated in
        widgetItems = updated
        saveWidgetsToStorage(updated)
      }
      .nativeAdaptiveSheetSizing()
    }
    .fullScreenCover(item: $presentedMedalKey) { selected in
      if let binding = Binding($communityProfile) {
        NativeCommunityMedalShowcaseView(
          profile: binding,
          initialKey: selected.key,
          session: session
        )
      }
    }
    .toolbar {
      if presentation == .mineHub {
        ToolbarItemGroup(placement: .topBarTrailing) {
          if let onOpenMessages {
            Button(action: onOpenMessages) {
              Image(systemName: "bell")
            }
            .tint(.primary)
            .accessibilityLabel(t("消息中心"))
            .accessibilityIdentifier("native-dashboard-messages-btn")
          }
          if let onOpenSettings {
            Button(action: onOpenSettings) {
              Image(systemName: "gearshape")
            }
            .tint(.primary)
            .accessibilityLabel(t("设置"))
            .accessibilityIdentifier("native-mine-settings-btn")
          }
        }
      }
    }
  }

  // MARK: - 主标签「我的」精简枢纽布局

  @ViewBuilder
  private func mineHubContent(resolvedWidth: CGFloat, useTwoColumns: Bool) -> some View {
    NativeDashboardUserProfileCard(
      session: session,
      user: snapshot.user,
      earnedMedalCount: earnedMedalCount,
      currentLanguage: currentLanguage,
      onOpenMedals: communityProfile?.hasEarnedMedals == true
        ? {
          if let firstKey = communityProfile?.orderedKnownMedals.first?.key {
            presentedMedalKey = PresentedCommunityMedalKey(key: firstKey)
          }
        } : nil
    )

    if canLibrary, let statistics {
      compactLibraryStatsStrip(statistics)
    }

    let cards = pipelineCards
    if !cards.isEmpty {
      pipelineSection(cards: cards, resolvedWidth: resolvedWidth)
    }

    let ops = operationsRows
    let hasMonitor = snapshot.user.isSuperuser
    if useTwoColumns && !ops.isEmpty && hasMonitor {
      HStack(alignment: .top, spacing: 18) {
        operationsGroupView(ops)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        systemMonitorEntryCard
          .frame(maxWidth: .infinity, alignment: .topLeading)
      }
    } else {
      if !ops.isEmpty {
        operationsGroupView(ops)
      }
      if hasMonitor {
        systemMonitorEntryCard
      }
    }

    // 插件自动注册的仪表板组件统一呈现于「我的」主页面，不在监控子页重复加载或渲染。
    let minePluginWidgets = widgetItems.filter {
      $0.enabled && $0.id.hasPrefix("plugin:") && isWidgetAllowed($0)
        && hasRenderableWidgetContent(for: $0)
    }
    if !minePluginWidgets.isEmpty {
      if useTwoColumns && minePluginWidgets.count > 1 {
        let split = Self.splitBentoColumns(minePluginWidgets)
        HStack(alignment: .top, spacing: 18) {
          VStack(alignment: .leading, spacing: 18) {
            ForEach(split.left) { item in
              dashboardWidgetView(for: item)
            }
          }
          .frame(maxWidth: .infinity, alignment: .topLeading)

          VStack(alignment: .leading, spacing: 18) {
            ForEach(split.right) { item in
              dashboardWidgetView(for: item)
            }
          }
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
      } else {
        ForEach(minePluginWidgets) { item in
          dashboardWidgetView(for: item)
        }
      }
    }

    // 只要存在已注册的插件仪表盘卡片，即在「我的」底部保留显隐与排序入口，关闭全部后仍可重新开启。
    if snapshot.user.isSuperuser && !pluginWidgets.isEmpty {
      HStack {
        Spacer()
        Button {
          showsWidgetEditor = true
        } label: {
          Label(t("自定义插件卡片"), systemImage: "slider.horizontal.3")
            .font(.footnote.weight(.medium))
            .foregroundStyle(NativeTheme.chipText)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
              Capsule()
                .fill(NativeTheme.chipFill)
                .overlay {
                  Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-mine-edit-plugin-widgets")
        Spacer()
      }
      .padding(.top, 2)
    }
  }

  /// 精简单行片库统计条：点击直接切往「片库」标签，取代原 4 张高占位大卡。
  private func compactLibraryStatsStrip(_ values: NativeDashboardStatistics) -> some View {
    let entries: [(label: String, count: Int?, added: Int, tint: Color)] = {
      var list: [(String, Int?, Int, Color)] = [
        (t("电影"), values.movieCount, values.movieCountMonth, NativeTheme.warning),
        (t("剧集"), values.tvCount, values.tvCountMonth, appearance.accentColor),
        (t("单集"), values.episodeCount, values.episodeCountMonth, NativeTheme.cyan),
      ]
      if policyStore.isMusicEnabled {
        list.append((t("音乐"), values.musicCount, values.musicCountMonth, NativeTheme.pink))
      }
      return list
    }()
    return Button {
      onOpenLibraryTab?()
    } label: {
      CinematicPanel(padding: 14, cornerRadius: 20, style: .subtle, showsShadow: false) {
        HStack(spacing: 0) {
          ForEach(Array(entries.enumerated()), id: \.offset) { index, item in
            if index > 0 {
              Rectangle()
                .fill(NativeTheme.divider)
                .frame(width: 0.6, height: 32)
            }
            VStack(spacing: 3) {
              Text(item.count.map { $0.formatted(.number) } ?? "—")
                .font(.system(.headline, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
              HStack(spacing: 3) {
                Text(item.label)
                  .font(.caption2.weight(.medium))
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                if item.added > 0 {
                  Text("+\(item.added)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(item.tint)
                    .lineLimit(1)
                }
              }
            }
            .frame(maxWidth: .infinity)
          }
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("native-dashboard-library")
  }

  /// 「媒体流转」自适应布局：按实际权限数量 N = 1/2/3/4 自动切换通栏 / 双列 / 1+2 / 2×2 / 1×4，绝不产生空洞或孤卡。
  private func pipelineSection(cards: [PipelineCardItem], resolvedWidth: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(t("资源整理"))
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .accessibilityAddTraits(.isHeader)

      if cards.count == 1, let only = cards.first {
        pipelineHorizontalCard(only)
      } else if cards.count == 2 {
        HStack(spacing: 10) {
          pipelineGridCard(cards[0])
          pipelineGridCard(cards[1])
        }
      } else if cards.count == 3 {
        if resolvedWidth >= 680 && !dynamicTypeSize.isAccessibilitySize {
          HStack(spacing: 10) {
            pipelineGridCard(cards[0])
            pipelineGridCard(cards[1])
            pipelineGridCard(cards[2])
          }
        } else {
          VStack(spacing: 10) {
            pipelineHorizontalCard(cards[0])
            HStack(spacing: 10) {
              pipelineGridCard(cards[1])
              pipelineGridCard(cards[2])
            }
          }
        }
      } else {
        if resolvedWidth >= 820 && !dynamicTypeSize.isAccessibilitySize {
          HStack(spacing: 10) {
            ForEach(cards) { card in
              pipelineGridCard(card)
            }
          }
        } else {
          VStack(spacing: 10) {
            HStack(spacing: 10) {
              pipelineGridCard(cards[0])
              pipelineGridCard(cards[1])
            }
            HStack(spacing: 10) {
              pipelineGridCard(cards[2])
              pipelineGridCard(cards[3])
            }
          }
        }
      }
    }
  }

  /// 紧凑精炼的 Bento 状态磁贴：左上渐变成形图标 + 紧凑间距 + 左下粗标题与圆点单行状态。
  private func pipelineGridCard(_ card: PipelineCardItem) -> some View {
    Button {
      onNavigate?(card.destination)
    } label: {
      CinematicPanel(padding: 14, cornerRadius: 20, style: .subtle, showsShadow: false) {
        VStack(alignment: .leading, spacing: 10) {
          Image(systemName: card.symbol)
            .font(.system(size: 26, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(
              LinearGradient(
                colors: card.iconColors,
                startPoint: .top,
                endPoint: .bottom
              )
            )
            .frame(height: 28, alignment: .leading)
            .accessibilityHidden(true)

          VStack(alignment: .leading, spacing: 4) {
            Text(card.title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
            HStack(spacing: 6) {
              Circle()
                .fill(card.statusDot)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
              Text(card.statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .monospacedDigit()
            }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
      }
      .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(card.title)，\(card.statusText)")
    .accessibilityIdentifier(card.id)
  }

  /// 单卡全宽或 3 卡首行使用的紧凑横版 Bento 状态卡片，保持与网格卡一致的视觉比例。
  private func pipelineHorizontalCard(_ card: PipelineCardItem) -> some View {
    Button {
      onNavigate?(card.destination)
    } label: {
      CinematicPanel(padding: 14, cornerRadius: 20, style: .subtle, showsShadow: false) {
        HStack(spacing: 12) {
          Image(systemName: card.symbol)
            .font(.system(size: 26, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(
              LinearGradient(
                colors: card.iconColors,
                startPoint: .top,
                endPoint: .bottom
              )
            )
            .frame(width: 30, height: 30)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 4) {
            Text(card.title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
            HStack(spacing: 6) {
              Circle()
                .fill(card.statusDot)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
              Text(card.statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .monospacedDigit()
            }
          }
          Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      }
      .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(card.title)，\(card.statusText)")
    .accessibilityIdentifier(card.id)
  }

  private func operationsGroupView(_ rows: [HubRowItem]) -> some View {
    hubMenuGroup(title: t("管理与扩展"), rows: rows)
  }

  private func hubMenuGroup(title: String, rows: [HubRowItem]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .accessibilityAddTraits(.isHeader)

      CinematicPanel(padding: 0, cornerRadius: 22, showsShadow: false) {
        VStack(spacing: 0) {
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            if index > 0 {
              Divider()
                .overlay(NativeTheme.divider)
                .padding(.leading, 52)
            }
            Button(action: row.action) {
              HStack(spacing: 14) {
                Image(systemName: row.symbol)
                  .font(.system(size: 18, weight: .regular))
                  .foregroundStyle(.primary.opacity(0.92))
                  .frame(width: 24, height: 24)
                  .accessibilityHidden(true)

                Text(row.title)
                  .font(.body)
                  .foregroundStyle(.primary)
                  .lineLimit(1)

                Spacer(minLength: 8)

                if !row.subtitle.isEmpty {
                  if row.accentSubtitle {
                    NativeAdaptiveBadge(row.subtitle, tint: NativeTheme.warning)
                  } else {
                    Text(row.subtitle)
                      .font(.subheadline)
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                  }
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
            .accessibilityIdentifier(row.id)
          }
        }
      }
    }
  }

  /// 「系统监控」紧凑实时摘要入口：点击进入二级「系统监控与诊断」完整页面。
  private var systemMonitorEntryCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(t("系统监控"))
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .accessibilityAddTraits(.isHeader)

      Button {
        onNavigate?(.systemMonitor)
      } label: {
        CinematicPanel(padding: 15, cornerRadius: 22, showsShadow: false) {
          HStack(spacing: 14) {
            Image(systemName: "cpu")
              .font(.system(size: 19, weight: .medium))
              .foregroundStyle(appearance.accentColor)
              .frame(width: 36, height: 36)
              .background(
                appearance.accentColor.opacity(colorScheme == .light ? 0.12 : 0.16),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
              )
              .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
              Text(t("系统监控与诊断"))
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
              NativeSystemMonitorLiveSubtitle(
                model: realtime,
                scheduleCount: scheduleCoordinator.schedules?.count,
                currentLanguage: currentLanguage
              )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.secondary.opacity(0.55))
              .accessibilityHidden(true)
          }
          .frame(minHeight: 44)
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("native-workspace-system-monitor")
    }
  }

  // MARK: - 二级「系统监控与诊断」完整工作台

  /// 4 个一行的「系统诊断」玻璃磁贴区块，并作为可编排组件参与自定义显隐与排序。
  private var systemDiagnosticsSection: some View {
    let toolColumnCount: Int = dynamicTypeSize.isAccessibilitySize ? 2 : 4
    let toolColumns = Array(
      repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
      count: toolColumnCount
    )
    return VStack(alignment: .leading, spacing: 10) {
      sectionTitle(t("系统诊断"), detail: "")

      LazyVGrid(columns: toolColumns, alignment: .center, spacing: 10) {
        ForEach(diagnosticTiles) { item in
          Button {
            onNavigate?(.diagnostics(item.tool))
          } label: {
            CinematicPanel(padding: 10, cornerRadius: 18, style: .subtle, showsShadow: false) {
              VStack(spacing: 8) {
                Image(systemName: item.symbol)
                  .font(.system(size: 22, weight: .regular))
                  .foregroundStyle(.primary.opacity(0.92))
                  .frame(height: 26)
                  .accessibilityHidden(true)
                Text(item.title)
                  .font(.caption.weight(.medium))
                  .foregroundStyle(.primary.opacity(0.88))
                  .lineLimit(1)
                  .minimumScaleFactor(0.82)
              }
              .frame(maxWidth: .infinity, minHeight: 62)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
          }
          .buttonStyle(.plain)
          .accessibilityElement(children: .combine)
          .accessibilityLabel("\(item.title)，\(item.summary)")
          .accessibilityIdentifier(item.id)
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-dashboard-diagnostics")
  }

  @ViewBuilder
  private func systemMonitorContent(
    resolvedWidth: CGFloat, margin: CGFloat, useTwoColumns: Bool
  ) -> some View {
    if isInitialLoading {
      if widgetItems.first(where: { $0.id == "diagnostics" })?.enabled ?? true {
        systemDiagnosticsSection
      }
      NativeDashboardSkeletonView(
        containerWidth: resolvedWidth,
        horizontalMargin: margin,
        showsUserCard: false,
        isEmbeddedInScroll: true
      )
      .transition(.opacity)
      .accessibilityIdentifier("native-dashboard-loading")
    } else {
      if loading && !hasAnyContent { loadingIndicator }
      if !failedSections.isEmpty { errorPanel }

      let monitorWidgets = widgetItems.filter {
        $0.enabled && isWidgetAllowed($0)
          && $0.id != "communityMedals" && $0.id != "statistics"
          && $0.id != "recentImports" && $0.id != "transferTrend"
          && !$0.id.hasPrefix("plugin:")
          && hasRenderableWidgetContent(for: $0)
      }
      if !monitorWidgets.isEmpty {
        if useTwoColumns && monitorWidgets.count > 1 {
          let chunks = Self.groupDashboardBentoChunks(
            monitorWidgets, fullWidthIDs: ["diagnostics"])
          ForEach(chunks) { chunk in
            if chunk.isFullWidth, let only = chunk.items.first {
              dashboardWidgetView(for: only)
            } else if chunk.items.count == 1, let only = chunk.items.first {
              dashboardWidgetView(for: only)
            } else {
              let split = Self.splitBentoColumns(chunk.items)
              HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 18) {
                  ForEach(split.left) { item in
                    dashboardWidgetView(for: item)
                  }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)

                VStack(alignment: .leading, spacing: 18) {
                  ForEach(split.right) { item in
                    dashboardWidgetView(for: item)
                  }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
              }
            }
          }
        } else {
          ForEach(monitorWidgets) { item in
            dashboardWidgetView(for: item)
          }
        }
      }

      HStack {
        Spacer()
        Button {
          showsWidgetEditor = true
        } label: {
          Label(t("自定义监控模块"), systemImage: "slider.horizontal.3")
            .font(.footnote.weight(.medium))
            .foregroundStyle(NativeTheme.chipText)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
              Capsule()
                .fill(NativeTheme.chipFill)
                .overlay {
                  Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-dashboard-edit-widgets")
        Spacer()
      }
      .padding(.top, 4)
    }
  }

  /// 判断某个仪表盘组件当前是否拥有可渲染内容，用于宽屏 Bento 双列排布时避免产生空白占位。
  private func hasRenderableWidgetContent(for item: NativeDashboardWidgetConfig) -> Bool {
    switch item.id {
    case "communityMedals":
      return communityProfile?.hasEarnedMedals == true
    case "statistics":
      return statistics != nil
    case "diagnostics":
      return true
    case "storage":
      return storage != nil
    case "recentImports":
      return true
    case "downloader":
      return policyStore.isResourceSearchEnabled
        && (realtimePresence.hasDownloader || !activeDownloads.isEmpty)
    case "cpu":
      return realtimePresence.hasCPU
    case "memory":
      return realtimePresence.hasMemory
    case "network":
      return realtimePresence.hasNetwork
    case "transferTrend":
      return !transferTrend.isEmpty
    case "schedules":
      return scheduleCoordinator.schedules != nil || scheduleCoordinator.refreshFailed
    case "systemInfo":
      return systemInfo != nil
    default:
      return pluginWidgets.contains(where: { "plugin:\($0.id)" == item.id })
    }
  }

  /// 宽屏 iPad 仪表盘 Bento 排布：社区徽章与媒体库统计独占通栏，其余模块拆分为双列独立 `VStack` 流式排布，彻底消除 `LazyVGrid` 锁行高产生的留白黑洞。
  @ViewBuilder
  private var dashboardAdaptiveBentoContent: some View {
    let visibleItems = widgetItems.filter {
      $0.enabled && isWidgetAllowed($0) && hasRenderableWidgetContent(for: $0)
    }
    let fullWidthIDs: Set<String> = ["communityMedals", "statistics"]
    let chunks = Self.groupDashboardBentoChunks(visibleItems, fullWidthIDs: fullWidthIDs)
    ForEach(chunks) { chunk in
      if chunk.isFullWidth, let only = chunk.items.first {
        dashboardWidgetView(for: only)
      } else if chunk.items.count == 1, let only = chunk.items.first {
        dashboardWidgetView(for: only)
      } else {
        let split = Self.splitBentoColumns(chunk.items)
        HStack(alignment: .top, spacing: 18) {
          VStack(alignment: .leading, spacing: 18) {
            ForEach(split.left) { item in
              dashboardWidgetView(for: item)
            }
          }
          .frame(maxWidth: .infinity, alignment: .topLeading)

          VStack(alignment: .leading, spacing: 18) {
            ForEach(split.right) { item in
              dashboardWidgetView(for: item)
            }
          }
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
      }
    }
  }

  /// 按模块预估高度权重将双列组均衡分配至左右两列独立 `VStack`，避免高卡片锁死相邻短卡片行高。
  private static func splitBentoColumns(
    _ items: [NativeDashboardWidgetConfig]
  ) -> (left: [NativeDashboardWidgetConfig], right: [NativeDashboardWidgetConfig]) {
    var left: [NativeDashboardWidgetConfig] = []
    var right: [NativeDashboardWidgetConfig] = []
    var leftWeight = 0
    var rightWeight = 0
    for item in items {
      let weight = estimatedBentoWeight(for: item.id)
      if leftWeight <= rightWeight {
        left.append(item)
        leftWeight += weight
      } else {
        right.append(item)
        rightWeight += weight
      }
    }
    return (left, right)
  }

  /// 估算不同仪表盘模块在双列中的视觉高度权重，辅助左右列平衡。
  private static func estimatedBentoWeight(for widgetID: String) -> Int {
    switch widgetID {
    case "schedules", "recentImports":
      return 3
    case "transferTrend", "downloader", "cpuMemory":
      return 2
    default:
      return 1
    }
  }

  /// 将仪表盘可见组件按通栏项与连续双列组切分，保持用户排序的同时实现均衡双列排布。
  private struct DashboardBentoChunk: Identifiable {
    let id: String
    let isFullWidth: Bool
    let items: [NativeDashboardWidgetConfig]
  }

  private static func groupDashboardBentoChunks(
    _ items: [NativeDashboardWidgetConfig], fullWidthIDs: Set<String>
  ) -> [DashboardBentoChunk] {
    var result: [DashboardBentoChunk] = []
    var buffer: [NativeDashboardWidgetConfig] = []
    for item in items {
      if fullWidthIDs.contains(item.id) {
        if !buffer.isEmpty {
          result.append(
            DashboardBentoChunk(
              id: "grid-\(buffer.map(\.id).joined(separator: "-"))",
              isFullWidth: false, items: buffer))
          buffer = []
        }
        result.append(DashboardBentoChunk(id: "full-\(item.id)", isFullWidth: true, items: [item]))
      } else {
        buffer.append(item)
      }
    }
    if !buffer.isEmpty {
      result.append(
        DashboardBentoChunk(
          id: "grid-\(buffer.map(\.id).joined(separator: "-"))",
          isFullWidth: false, items: buffer))
    }
    return result
  }

  /// 按当前已启用的组件配置顺序渲染对应仪表盘卡片。
  @ViewBuilder
  private func dashboardWidgetView(for item: NativeDashboardWidgetConfig) -> some View {
    switch item.id {
    case "communityMedals":
      if let profile = communityProfile, profile.hasEarnedMedals {
        NativeCommunityMedalsWidget(
          profile: profile,
          containerWidth: NativeDeviceLayout.resolvedContainerWidth(containerWidth)
        ) { record in
          presentedMedalKey = PresentedCommunityMedalKey(key: record.key)
        }
      }
    case "statistics":
      if let statistics { librarySummary(statistics) }
    case "diagnostics":
      systemDiagnosticsSection
    case "storage":
      if let storage { storageSummary(storage) }
    case "recentImports":
      recentImportsSummary
    case "downloader":
      if policyStore.isResourceSearchEnabled
        && (realtimePresence.hasDownloader || !activeDownloads.isEmpty)
      {
        downloaderSummary
      }
    case "cpu":
      if realtimePresence.hasCPU { cpuSummary }
    case "memory":
      if realtimePresence.hasMemory { memorySummary }
    case "network":
      if realtimePresence.hasNetwork { networkSummary }
    case "transferTrend":
      if !transferTrend.isEmpty { transferTrendSummary }
    case "schedules":
      if let schedules = scheduleCoordinator.schedules {
        serviceSummary(schedules)
      } else if scheduleCoordinator.refreshFailed {
        serviceUnavailableSummary
      }
    case "systemInfo":
      if let systemInfo { systemInfoSummary(systemInfo) }
    default:
      if let widget = pluginWidgets.first(where: { "plugin:\($0.id)" == item.id }) {
        pluginDashboardCard(widget)
      }
    }
  }

  /// 从本地配置恢复组件顺序与显隐，并与最新加载的插件仪表板组件合并。
  private func syncWidgetsFromStorage() {
    var decoded: [NativeDashboardWidgetConfig] = []
    if let data = storedWidgetsJSON.data(using: .utf8),
      let list = try? JSONDecoder().decode([NativeDashboardWidgetConfig].self, from: data)
    {
      decoded = list
    }
    widgetItems = NativeDashboardWidgetConfig.merged(saved: decoded, plugins: pluginWidgets)
  }

  /// 持久化仪表盘组件显隐与排序。
  private func saveWidgetsToStorage(_ items: [NativeDashboardWidgetConfig]) {
    guard let data = try? JSONEncoder().encode(items),
      let raw = String(data: data, encoding: .utf8)
    else { return }
    storedWidgetsJSON = raw
  }

  // MARK: - 1. 媒体库统计

  private func librarySummary(_ values: NativeDashboardStatistics) -> some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let metricColumnsCount: Int =
      dynamicTypeSize.isAccessibilitySize ? 1 : (resolvedWidth >= 740 ? 4 : 2)
    let columns = Array(
      repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
      count: metricColumnsCount)
    return VStack(alignment: .leading, spacing: 10) {
      sectionTitle("媒体库统计", detail: "本月入库")
      LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
        metricCard(
          title: "电影", count: values.movieCount, added: values.movieCountMonth,
          symbol: "film", tint: NativeTheme.warning,
          accessibilityIdentifier: "native-dashboard-metric-movies")
        metricCard(
          title: "剧集", count: values.tvCount, added: values.tvCountMonth, symbol: "tv",
          tint: NativeTheme.brand,
          accessibilityIdentifier: "native-dashboard-metric-tv")
        metricCard(
          title: "剧集单集", count: values.episodeCount, added: values.episodeCountMonth,
          symbol: "rectangle.stack", tint: NativeTheme.cyan,
          accessibilityIdentifier: "native-dashboard-metric-episodes")
        if policyStore.isMusicEnabled {
          metricCard(
            title: "音乐", count: values.musicCount, added: values.musicCountMonth,
            symbol: "music.note", tint: NativeTheme.pink,
            accessibilityIdentifier: "native-dashboard-metric-music")
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-dashboard-library")
  }

  private func metricCard(
    title: String, count: Int?, added: Int, symbol: String, tint: Color,
    accessibilityIdentifier: String
  ) -> some View {
    CinematicPanel(padding: 15, cornerRadius: 20, style: .subtle) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .top) {
          VStack(alignment: .leading, spacing: 3) {
            Text(count.map { $0.formatted(.number) } ?? "未获取")
              .font(
                count == nil
                  ? .system(.title3, design: .rounded).weight(.semibold)
                  : .system(.title, design: .rounded).weight(.bold)
              )
              .minimumScaleFactor(0.72)
              .lineLimit(1)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
          }
          Spacer(minLength: 6)
          Image(systemName: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(tint.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
        }
        Spacer(minLength: 0)
        if added > 0 {
          NativeAdaptiveBadge("本月 +\(added.formatted(.number))", tint: tint)
        } else {
          Text("本月无新增")
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary.opacity(0.68))
            .padding(.vertical, 3)
        }
      }
      .frame(maxWidth: .infinity, minHeight: 106, alignment: .leading)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityValue(
      count.map { "共 \($0.formatted(.number))，本月新增 \(added.formatted(.number))" }
        ?? "总量暂未获取，本月新增 \(added.formatted(.number))"
    )
    .accessibilityIdentifier(accessibilityIdentifier)
  }

  // MARK: - 2. 存储空间

  private func storageSummary(_ value: NativeDashboardStorage) -> some View {
    let percentage = value.usage.formatted(.percent.precision(.fractionLength(0...1)))
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
      : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
    return VStack(alignment: .leading, spacing: 10) {
      sectionTitle("存储空间", detail: "服务器")
      CinematicPanel(padding: 16) {
        layout {
          ZStack {
            Circle().stroke(NativeTheme.divider, lineWidth: 8)
            Circle()
              .trim(from: 0, to: value.usage)
              .stroke(
                AngularGradient(
                  colors: [appearance.accentColor, NativeTheme.pink],
                  center: .center),
                style: StrokeStyle(lineWidth: 8, lineCap: .round)
              )
              .rotationEffect(.degrees(-90))
            if !dynamicTypeSize.isAccessibilitySize {
              Text(percentage)
                .font(.system(.footnote, design: .rounded, weight: .bold))
                .padding(.horizontal, 5)
                .minimumScaleFactor(0.8)
            }
          }
          .frame(width: 70, height: 70)
          .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 5) {
            Text(Self.storageSize(value.usedStorage) + " / " + Self.storageSize(value.totalStorage))
              .font(.headline.monospacedDigit())
            Text("已用 / 总容量").font(.caption).foregroundStyle(.secondary)
            Text("剩余 \(Self.storageSize(max(0, value.totalStorage - value.usedStorage)))")
              .font(.caption.weight(.medium)).foregroundStyle(NativeTheme.success)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .accessibilityElement(children: .combine)
      .accessibilityValue("已使用 \(percentage)")
      .accessibilityIdentifier("native-dashboard-storage")
    }
  }

  // MARK: - 3. 最近入库

  private var recentImportsSummary: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle("最近入库", detail: recentImports.isEmpty ? "暂无记录" : "\(recentImports.count) 条")
      if recentImports.isEmpty {
        CinematicPanel(padding: 14) {
          Label("近期暂无整理入库记录", systemImage: "tray")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        CinematicPanel(padding: 0) {
          VStack(spacing: 0) {
            ForEach(
              Array(
                recentImports.filter { policyStore.policy.allowsMediaType($0.type) }.prefix(6)
                  .enumerated()), id: \.element.id
            ) { index, item in
              if index > 0 { CinematicFormDivider() }
              Group {
                if let identity = item.mediaIdentity {
                  let zoomSourceID = "dashboard-import|\(item.id)"
                  NavigationLink {
                    NativeMediaDetailPage(session: session, identity: identity)
                      .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
                  } label: {
                    recentImportRow(item, showChevron: true, zoomSourceID: zoomSourceID)
                  }
                  .buttonStyle(.plain)
                } else {
                  recentImportRow(item, showChevron: false, zoomSourceID: nil)
                }
              }
            }
          }
        }
      }
    }
    .accessibilityIdentifier("native-dashboard-recent-imports")
  }

  private func recentImportRow(
    _ item: NativeDashboardRecentImport, showChevron: Bool, zoomSourceID: String?
  ) -> some View {
    HStack(spacing: 12) {
      NativeMediaArtwork(
        session: session, reference: item.image, role: .poster, maximumWidth: 160
      )
      .frame(width: 36, height: 50)
      .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
      .nativeMediaZoomSource(id: zoomSourceID, in: detailZoomNamespace, cornerRadius: 7)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(item.displayTitle)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
          if !item.seasonEpisodeText.isEmpty {
            NativeAdaptiveBadge(item.seasonEpisodeText, tint: NativeTheme.brand)
          }
        }
        HStack(spacing: 8) {
          if let mode = item.modeLabel {
            Text(mode)
              .font(.caption2.weight(.medium))
              .foregroundStyle(NativeTheme.info)
          }
          if let date = item.date, !date.isEmpty {
            Text(date)
              .font(.caption2.monospacedDigit())
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
      }
      Spacer(minLength: 4)
      NativeAdaptiveBadge(
        item.status == false ? "失败" : "已入库",
        tint: item.status == false ? NativeTheme.danger : NativeTheme.success
      )
      if showChevron {
        Image(systemName: "chevron.right")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .contentShape(Rectangle())
  }

  // MARK: - 4. 下载器速率与活跃任务

  private var downloaderSummary: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle(
        "下载器",
        detail: activeDownloads.isEmpty ? "" : "\(activeDownloads.count) 个任务"
      )
      CinematicPanel(padding: 15) {
        VStack(alignment: .leading, spacing: 12) {
          NativeDashboardDownloaderRates(model: realtime)
          if !activeDownloads.isEmpty {
            Divider().overlay(NativeTheme.divider)
            VStack(alignment: .leading, spacing: 9) {
              ForEach(activeDownloads.prefix(4)) { task in
                VStack(alignment: .leading, spacing: 4) {
                  HStack(spacing: 6) {
                    Text(task.displayTitle)
                      .font(.caption.weight(.semibold))
                      .foregroundStyle(.primary)
                      .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(Int(task.normalizedProgress * 100))%")
                      .font(.caption2.monospacedDigit().weight(.semibold))
                      .foregroundStyle(appearance.accentColor)
                  }
                  ProgressView(value: task.normalizedProgress)
                    .tint(appearance.accentColor)
                  HStack(spacing: 8) {
                    if let speed = task.dlspeed, !speed.isEmpty {
                      Text("↓ \(speed)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(NativeTheme.success)
                    }
                    if let left = task.leftTime, !left.isEmpty {
                      Text("剩余 \(left)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let stateLabel = task.localizedState, !stateLabel.isEmpty {
                      Text(stateLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    .accessibilityIdentifier("native-dashboard-downloader")
  }

  // MARK: - 6. CPU 占用（实时折线 + 1m/5m/15m 均值）

  private var cpuSummary: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle("CPU 占用", detail: "每 5 秒刷新")
      CinematicPanel(padding: 15) {
        NativeDashboardCPUContent(model: realtime)
      }
    }
    .accessibilityIdentifier("native-dashboard-cpu")
  }

  // MARK: - 7. 内存占用

  private var memorySummary: some View {
    VStack(alignment: .leading, spacing: 10) {
      NativeDashboardMemoryTitle(model: realtime)
      CinematicPanel(padding: 15) {
        NativeDashboardMemoryContent(model: realtime)
      }
    }
    .accessibilityIdentifier("native-dashboard-memory")
  }

  // MARK: - 8. 实时网络

  private var networkSummary: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle("实时网络", detail: "主机吞吐")
      CinematicPanel(padding: 15) {
        NativeDashboardNetworkContent(model: realtime)
      }
    }
    .accessibilityIdentifier("native-dashboard-network")
  }

  // MARK: - 9. 7 天整理趋势

  private var transferTrendSummary: some View {
    let total = transferTrend.reduce(0, +)
    let peak = max(transferTrend.max() ?? 1, 1)
    let labels = Self.lastDayLabels(count: transferTrend.count)
    return VStack(alignment: .leading, spacing: 10) {
      sectionTitle("整理趋势", detail: "近 \(transferTrend.count) 天共 \(total) 项")
      CinematicPanel(padding: 15) {
        HStack(alignment: .bottom, spacing: 8) {
          ForEach(Array(transferTrend.enumerated()), id: \.offset) { idx, count in
            VStack(spacing: 5) {
              Text("\(count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(count > 0 ? .primary : .secondary)
              GeometryReader { geo in
                let ratio = CGFloat(count) / CGFloat(peak)
                let h = max(geo.size.height * ratio, count > 0 ? 8 : 3)
                VStack {
                  Spacer(minLength: 0)
                  RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                      count > 0
                        ? LinearGradient(
                          colors: [appearance.accentColor, NativeTheme.pink.opacity(0.85)],
                          startPoint: .top, endPoint: .bottom)
                        : LinearGradient(
                          colors: [NativeTheme.chipFill, NativeTheme.chipFill],
                          startPoint: .top, endPoint: .bottom)
                    )
                    .frame(height: h)
                }
              }
              .frame(height: 68)
              Text(labels.indices.contains(idx) ? labels[idx] : "")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
          }
        }
      }
    }
    .accessibilityIdentifier("native-dashboard-transfer-trend")
  }

  // MARK: - 10. 后台服务

  /// 展示最近一次后台服务结果，并在缓存失效时标明状态、提供单卡片重试。
  private func serviceSummary(_ values: [NativeDashboardSchedule]) -> some View {
    let ordered = values.filter(\.isRunning) + values.filter { !$0.isRunning }
    let collapsedLimit = 4
    let isCollapsible = ordered.count > collapsedLimit
    let visible = showsAllSchedules ? ordered : Array(ordered.prefix(collapsedLimit))
    return VStack(alignment: .leading, spacing: 10) {
      sectionTitle(
        "后台服务",
        detail: scheduleCoordinator.refreshFailed
          ? "\(values.count) 项 · 更新失败，显示缓存" : "\(values.count) 项")
      if values.isEmpty {
        CinematicPanel(padding: 14) {
          VStack(alignment: .leading, spacing: 8) {
            Label("暂时没有后台服务", systemImage: "checkmark.circle")
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            if scheduleCoordinator.refreshFailed { scheduleRefreshRetryButton }
          }
        }
      } else {
        // 超过 4 项时默认折叠并提供展开入口，不再在页面内嵌套一个竖向滚动区，避免与整页滚动抢手势。
        CinematicPanel(padding: 0) {
          VStack(spacing: 0) {
            ForEach(Array(visible.enumerated()), id: \.offset) { index, service in
              if index > 0 { CinematicFormDivider() }
              serviceRow(service)
            }
            if isCollapsible {
              CinematicFormDivider()
              Button {
                withAnimation(.easeInOut(duration: 0.2)) { showsAllSchedules.toggle() }
              } label: {
                HStack(spacing: 6) {
                  Text(showsAllSchedules ? "收起" : "展开全部 \(ordered.count) 项")
                  Image(systemName: showsAllSchedules ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.semibold))
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(appearance.accentColor)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("native-dashboard-services-toggle")
            }
            if scheduleCoordinator.refreshFailed {
              CinematicFormDivider()
              scheduleRefreshRetryButton.padding(.horizontal, 14)
            }
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-dashboard-services")
    .accessibilityValue(serviceAccessibilityValue)
  }

  /// 没有可保留列表时仍显示后台服务卡片，并给出明确重试入口。
  private var serviceUnavailableSummary: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle("后台服务", detail: "更新失败")
      CinematicPanel(padding: 14) {
        VStack(alignment: .leading, spacing: 8) {
          Label("暂时无法获取后台服务", systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(NativeTheme.warning)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
          scheduleRefreshRetryButton
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-dashboard-services")
    .accessibilityValue(serviceAccessibilityValue)
  }

  /// 正常读屏只播报服务状态；显式启用的调试 UI 验收才暴露不含业务内容的刷新计数。
  private var serviceAccessibilityValue: String {
    #if DEBUG
      if ProcessInfo.processInfo.environment["MOVIEPILOT_DASHBOARD_REFRESH_PROBE"] == "1" {
        return String(scheduleCoordinator.scheduleRefreshVersion)
      }
    #endif
    if scheduleCoordinator.refreshFailed {
      return scheduleCoordinator.schedules == nil ? "更新失败" : "更新失败，显示缓存"
    }
    return "已更新"
  }

  /// 后台服务请求失败时允许只重试该卡片，不重新加载整页数据。
  private var scheduleRefreshRetryButton: some View {
    Button {
      Task { await scheduleCoordinator.refresh(force: true) }
    } label: {
      Label("重试更新后台服务", systemImage: "arrow.clockwise")
        .font(.caption.weight(.medium))
        .frame(minHeight: 34)
    }
    .buttonStyle(.borderless)
    .accessibilityIdentifier("native-dashboard-services-retry")
  }

  /// 每项服务展示最近一次状态、运行进度与下次执行时间，保留服务端本地化文案。
  private func serviceRow(_ service: NativeDashboardSchedule) -> some View {
    let visual = NativeSchedulerVisualResolver.resolve(
      id: service.id ?? "", name: service.name ?? "", provider: service.provider ?? "")
    return HStack(spacing: 12) {
      Image(systemName: service.isRunning ? "arrow.triangle.2.circlepath" : visual.symbol)
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(service.isRunning ? NativeTheme.success : visual.tint)
        .frame(width: 26, height: 26)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text(service.nameI18n ?? service.name ?? "后台服务")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
          if let providerLabel = visual.providerBadge {
            NativeAdaptiveBadge(providerLabel, tint: visual.tint)
          }
        }
        Text(service.summary)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        if let fraction = service.runningFraction {
          ProgressView(value: fraction)
            .tint(appearance.accentColor)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .accessibilityElement(children: .combine)
  }

  // MARK: - 11. 系统信息

  private func systemInfoSummary(_ info: NativeDashboardSystemInfo) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle("系统信息", detail: info.version)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          infoRow("主机名称", value: info.hostname, symbol: "desktopcomputer")
          CinematicFormDivider()
          infoRow("操作系统", value: info.operatingSystem, symbol: "cpu")
          CinematicFormDivider()
          infoRow("运行时间", value: Self.formatRuntime(info.runtime), symbol: "timer")
          CinematicFormDivider()
          infoRow("后端版本", value: info.version, symbol: "tag")
        }
      }
    }
    .accessibilityIdentifier("native-dashboard-system-info")
  }

  private func infoRow(_ label: String, value: String, symbol: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: symbol)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(width: 22)
      Text(label)
        .font(.subheadline)
        .foregroundStyle(.secondary)
      Spacer(minLength: 8)
      Text(value)
        .font(.subheadline.weight(.medium).monospacedDigit())
        .foregroundStyle(.primary)
        .lineLimit(1)
    }
    .padding(.horizontal, 15)
    .padding(.vertical, 11)
  }

  // MARK: - 12. 插件 JSON 动态仪表盘卡片

  /// 只接收已解析的原生卡片；标题沿用「我的」页面统一分组标题样式，不附加冗余角标文案。
  private func pluginDashboardCard(_ widget: NativeDashboardPluginWidget) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if widget.showBorder {
        Text(widget.displayTitle)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 6)
          .accessibilityAddTraits(.isHeader)
        CinematicPanel(padding: 14, cornerRadius: 22, showsShadow: false) {
          NativePluginJSONRenderer(session: session, nodes: widget.nodes)
        }
      } else {
        NativePluginJSONRenderer(session: session, nodes: widget.nodes)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-dashboard-plugin-\(widget.pluginID)")
  }

  // MARK: - 辅助组件

  private var errorPanel: some View {
    CinematicPanel(padding: 14) {
      VStack(alignment: .leading, spacing: 8) {
        Label("部分仪表盘数据无法更新", systemImage: "exclamationmark.triangle.fill")
          .font(.headline)
          .foregroundStyle(NativeTheme.warning)
        Text(failedSections.formatted(.list(type: .and)))
          .font(.caption)
          .foregroundStyle(.secondary)
        Button(action: refresh) {
          Label("重新载入", systemImage: "arrow.clockwise").frame(minHeight: 38)
        }
        .buttonStyle(.borderless)
        .disabled(loading)
        .accessibilityIdentifier("native-dashboard-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-dashboard-error")
  }

  private func sectionTitle(_ title: String, detail: String) -> some View {
    NativeDashboardSectionTitle(title: title, detail: detail)
  }

  private var loadingIndicator: some View {
    HStack(spacing: 10) {
      ProgressView().tint(.primary)
      Text("正在更新仪表盘…").font(.caption).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .center)
    .padding(.vertical, 10)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("native-dashboard-loading")
  }

  // MARK: - 网络请求与实时轮询

  /// 载入仪表盘数据；命中缓存时立即恢复旧列表，网络刷新失败则保留旧数据并标记状态。
  private func load(forceRefresh: Bool = false) async {
    guard !loading, !Task.isCancelled else { return }

    let cacheKey = "dashboard|overview.v3"
    if !forceRefresh,
      let cached: NativeDashboardCacheSnapshot = NativePageDataCache.shared.get(
        cacheKey, session: session)
    {
      statistics = cached.statistics
      storage = cached.storage
      recentImports = cached.recentImports
      activeDownloads = cached.activeDownloads
      realtime.restore(
        cpuSamples: cached.cpuSamples, memory: cached.memory,
        networkSamples: cached.networkSamples, downloader: cached.downloader)
      syncRealtimePresence()
      transferTrend = cached.transferTrend
      systemInfo = cached.systemInfo
      pluginWidgets = cached.pluginWidgets
      pluginWidgetsLoaded = cached.pluginWidgetsLoaded
      communityProfile = cached.communityProfile
      hasLoadedOnce = true
      syncWidgetsFromStorage()
      await scheduleCoordinator.refresh(force: forceRefresh)
      await pollRealtimeMetrics(includeMemory: true)
      if presentation == .mineHub && snapshot.user.isSuperuser && !pluginWidgetsLoaded {
        if let loadedWidgets = await loadPluginWidgets() {
          pluginWidgets = loadedWidgets
          pluginWidgetsLoaded = true
          syncWidgetsFromStorage()
          saveCache(cacheKey)
        }
      }
      if communityProfile == nil {
        if let loadedMedals = await loadCommunityProfile() {
          communityProfile = loadedMedals
          saveCache(cacheKey)
        }
      }
      await loadAdminCounts(forceRefresh: false)
      return
    }
    let hadContent = hasAnyContent
    loading = true
    defer { loading = false }

    let allowDownloaderFetch = downloaderEnabled
    let rateRequest = allowDownloaderFetch ? realtime.beginRates() : nil
    async let statsTask = readDashboard("statistic", as: NativeDashboardStatistics.self)
    async let storageTask = readDashboard("storage", as: NativeDashboardStorage.self)
    async let recentTask = loadRecentImports()
    async let downloaderTask: DashboardDownloaderInfo? =
      allowDownloaderFetch
      ? readDashboard("downloader", as: DashboardDownloaderInfo.self) : nil
    async let downloadsTask: [NativeDashboardDownloadTask]? =
      allowDownloaderFetch ? loadActiveDownloads() : nil
    async let cpuTask = readDashboard("cpu", as: Double.self)
    async let memTask = readDashboard("memory", as: NativeDashboardMemoryInfo.self)
    async let netTask = readDashboard("network", as: [Double].self)
    async let trendTask = loadTransferTrend()
    async let schedulesTask: Void = scheduleCoordinator.refresh(force: forceRefresh)
    async let sysTask = readDashboard("system", as: NativeDashboardSystemInfo.self)
    let shouldFetchPlugins = presentation == .mineHub && snapshot.user.isSuperuser
    async let widgetsTask: [NativeDashboardPluginWidget]? =
      shouldFetchPlugins ? loadPluginWidgets() : nil
    async let medalsTask = loadCommunityProfile()

    // 先等待核心系统统计与遥测，立即渲染仪表盘主体，避免被慢速插件仪表板与社区勋章阻塞整页骨架。
    let (
      newStats, newStorage, newRecent, newDownloader, newDownloads,
      newCPU, newMem, newNet, newTrend, _, newSys
    ) = await (
      statsTask, storageTask, recentTask, downloaderTask, downloadsTask,
      cpuTask, memTask, netTask, trendTask, schedulesTask, sysTask
    )

    guard !Task.isCancelled else { return }
    guard (try? session.checkActive()) != nil else { return }

    failedSections = []
    if let newStats {
      statistics = newStats
    } else if !hadContent && session.user.allows(.init(category: .library)) {
      failedSections.append("媒体库统计")
    }
    if let newStorage {
      storage = newStorage
    } else if !hadContent && session.user.isSuperuser {
      failedSections.append("存储空间")
    }
    if let newRecent { recentImports = newRecent }
    if let newDownloads { activeDownloads = newDownloads }
    realtime.apply(
      cpu: newCPU, network: newNet, downloader: newDownloader, memory: newMem,
      rateRequest: rateRequest)
    syncRealtimePresence()
    if let newTrend { transferTrend = newTrend }
    if let newSys { systemInfo = newSys }
    hasLoadedOnce = true
    syncWidgetsFromStorage()
    saveCache(cacheKey)

    // 渐进补齐插件仪表板（仅「我的」主页面加载）与社区勋章。
    let (newWidgets, newMedals) = await (widgetsTask, medalsTask)
    guard !Task.isCancelled else { return }
    guard (try? session.checkActive()) != nil else { return }
    if let newWidgets {
      pluginWidgets = newWidgets
      pluginWidgetsLoaded = true
    }
    if let newMedals { communityProfile = newMedals }
    syncWidgetsFromStorage()
    saveCache(cacheKey)
    await loadAdminCounts(forceRefresh: forceRefresh)
  }

  /// 轻量读取站点数、成员数与待审渠道数，供「我的」枢纽卡片摘要展示。
  private func loadAdminCounts(forceRefresh: Bool) async {
    guard snapshot.user.isSuperuser, !Task.isCancelled else { return }
    let overviewKey = NativeSettingsHubOverviewCache.cacheKey
    if !forceRefresh,
      let cached: NativeSettingsHubOverviewCache = NativePageDataCache.shared.get(
        overviewKey, session: session),
      cached.siteCount != nil || cached.userCount != nil
    {
      siteCount = cached.siteCount
      userCount = cached.userCount
      pendingAuthCount = cached.pendingAuthCount
      return
    }
    let allowSites = policyStore.isResourceSearchEnabled
    async let sitesTask: [NativeSettingsSiteBrief]? = {
      guard allowSites else { return nil }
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
      overviewKey, session: session)
    if let previous { pendingAuthCount = previous.pendingAuthCount }
    NativePageDataCache.shared.set(
      NativeSettingsHubOverviewCache(
        storage: previous?.storage,
        siteCount: siteCount,
        userCount: userCount,
        pendingAuthCount: pendingAuthCount,
        approvedAuthCount: previous?.approvedAuthCount ?? 0,
        downloaderCount: previous?.downloaderCount,
        mediaServerCount: previous?.mediaServerCount),
      for: overviewKey, session: session)
  }

  /// 只有允许资源搜索且启用了下载器组件时才加载下载器统计。
  private var downloaderEnabledByPolicy: Bool {
    policyStore.isResourceSearchEnabled
      && session.user.allows(.init(category: .manage, feature: "manage.downloading"))
  }

  private var downloaderEnabled: Bool {
    downloaderEnabledByPolicy
      && widgetItems.contains { $0.enabled && $0.id == "downloader" }
  }

  /// 策略重新开启时补拉下载器遥测与活跃任务，确保卡片即时恢复而无需等待下轮全量刷新。
  private func loadDownloaderTelemetryIfNeeded() async {
    guard scheduleCoordinator.isActive,
      downloaderEnabled, !Task.isCancelled, (try? session.checkActive()) != nil
    else {
      return
    }
    let rateRequest = realtime.beginRates()
    async let downloaderTask = readDashboard("downloader", as: DashboardDownloaderInfo.self)
    async let downloadsTask = loadActiveDownloads()
    let (newDownloader, newDownloads) = await (downloaderTask, downloadsTask)
    guard scheduleCoordinator.isActive,
      downloaderEnabled, !Task.isCancelled, (try? session.checkActive()) != nil
    else {
      return
    }
    if let newDownloads { activeDownloads = newDownloads }
    realtime.apply(
      cpu: nil, network: nil, downloader: newDownloader, memory: nil, rateRequest: rateRequest)
    syncRealtimePresence()
  }

  /// 轻量轮询实时遥测（仅对当前启用的组件发起请求，节省电量与流量）。
  private func pollRealtimeMetrics(includeMemory: Bool) async {
    guard scheduleCoordinator.isActive, !Task.isCancelled else { return }
    let enabledIDs = Set(widgetItems.filter { $0.enabled && isWidgetAllowed($0) }.map(\.id))
    let needCPU = enabledIDs.contains("cpu")
    let needNet = enabledIDs.contains("network")
    let needDL = enabledIDs.contains("downloader") && policyStore.isResourceSearchEnabled
    let needMem = includeMemory && enabledIDs.contains("memory")
    guard needCPU || needNet || needDL || needMem else { return }

    async let cpuVal: Double? = needCPU ? readDashboard("cpu", as: Double.self) : nil
    async let netVal: [Double]? = needNet ? readDashboard("network", as: [Double].self) : nil
    let rateRequest = needDL ? realtime.beginRates() : nil
    async let dlVal: DashboardDownloaderInfo? =
      needDL ? readDashboard("downloader", as: DashboardDownloaderInfo.self) : nil
    async let memVal: NativeDashboardMemoryInfo? =
      needMem ? readDashboard("memory", as: NativeDashboardMemoryInfo.self) : nil

    let (cpu, net, dl, mem) = await (cpuVal, netVal, dlVal, memVal)
    guard scheduleCoordinator.isActive, !Task.isCancelled, (try? session.checkActive()) != nil
    else { return }
    realtime.apply(cpu: cpu, network: net, downloader: dl, memory: mem, rateRequest: rateRequest)
    syncRealtimePresence()
  }

  /// 仅在某张实时卡片从无数据变为有数据（或相反）时才写入页面状态，数值刷新不触发整页重算。
  private func syncRealtimePresence() {
    let latest = realtime.presence
    if latest != realtimePresence { realtimePresence = latest }
  }

  /// 保存当前页面与协调器的同代数据，返回标签时可以先恢复内容再更新后台服务。
  private func saveCache(_ cacheKey: String) {
    guard statistics != nil || storage != nil || scheduleCoordinator.schedules != nil else {
      return
    }
    let existing: NativeDashboardCacheSnapshot? = NativePageDataCache.shared.get(
      cacheKey, session: session)
    let savedPluginWidgets =
      pluginWidgetsLoaded ? pluginWidgets : (existing?.pluginWidgets ?? pluginWidgets)
    let savedPluginLoaded = pluginWidgetsLoaded || (existing?.pluginWidgetsLoaded ?? false)
    NativePageDataCache.shared.set(
      NativeDashboardCacheSnapshot(
        statistics: statistics, storage: storage, recentImports: recentImports,
        downloader: realtime.downloader, activeDownloads: activeDownloads,
        cpuSamples: realtime.cpuSamples, memory: realtime.memory,
        networkSamples: realtime.networkSamples,
        transferTrend: transferTrend, schedules: scheduleCoordinator.schedules,
        systemInfo: systemInfo,
        pluginWidgets: savedPluginWidgets, pluginWidgetsLoaded: savedPluginLoaded,
        communityProfile: communityProfile),
      for: cacheKey, session: session)
  }

  /// 拉取超级管理员关联的 GitHub 社区勋章档案（兼容旧版后端与未启用场景，静默回退不报错）。
  private func loadCommunityProfile() async -> CommunityProfile? {
    guard session.user.isSuperuser, !Task.isCancelled else { return nil }
    do {
      let endpoint = try APIEndpoint(path: ["github", "community"])
      return try await session.request(
        endpoint, as: CommunityProfile.self,
        requiring: .init(category: .admin)
      ).value
    } catch {
      return nil
    }
  }

  /// 按数据类型读取有权访问的仪表盘统计，保留失败与合法零值的区别。
  private func readDashboard<Value: Decodable & Sendable>(
    _ path: String, as type: Value.Type
  ) async -> Value? {
    let required: PermissionRequirement
    switch path {
    case "statistic": required = .init(category: .library)
    case "downloader": required = .init(category: .manage, feature: "manage.downloading")
    default: required = .init(category: .admin)
    }
    guard session.user.allows(required), !Task.isCancelled else { return nil }
    do {
      return try await session.request(
        try APIEndpoint(path: ["dashboard", path]), as: type, requiring: required
      ).value
    } catch {
      return nil
    }
  }

  private func loadTransferTrend() async -> [Int]? {
    guard session.user.allows(.init(category: .manage, feature: "manage.history")),
      !Task.isCancelled
    else { return nil }
    do {
      let ep = try APIEndpoint(
        path: ["dashboard", "transfer"], query: [URLQueryItem(name: "days", value: "7")])
      return try await session.request(
        ep, as: [Int].self, requiring: .init(category: .manage, feature: "manage.history")
      ).value
    } catch {
      return nil
    }
  }

  private func loadRecentImports() async -> [NativeDashboardRecentImport]? {
    guard session.user.allows(.init(category: .manage, feature: "manage.history")),
      !Task.isCancelled
    else { return nil }
    do {
      let ep = try APIEndpoint(
        path: ["history", "transfer"],
        query: [
          URLQueryItem(name: "page", value: "1"),
          URLQueryItem(name: "count", value: "8"),
          URLQueryItem(name: "status", value: "true"),
        ])
      let wrapper = try await session.request(
        ep, as: NativeDashboardRecentImportsResponse.self,
        requiring: .init(category: .manage, feature: "manage.history")
      ).value
      return wrapper.list ?? []
    } catch {
      return nil
    }
  }

  private func loadActiveDownloads() async -> [NativeDashboardDownloadTask]? {
    guard session.user.allows(.init(category: .manage, feature: "manage.downloading")),
      policyStore.isResourceSearchEnabled, !Task.isCancelled
    else {
      return nil
    }
    do {
      let ep = try APIEndpoint(path: ["download"], trailingSlash: true)
      return try await session.request(
        ep, as: [NativeDashboardDownloadTask].self,
        requiring: .init(category: .manage, feature: "manage.downloading")
      ).value
    } catch {
      return nil
    }
  }

  /// 读取全部插件仪表板元信息并以有界并发（最多 4 路）解析 JSON 节点与 `attrs`（border/title/subtitle），保留原有顺序。
  private func loadPluginWidgets() async -> [NativeDashboardPluginWidget]? {
    guard session.user.isSuperuser, !Task.isCancelled else { return nil }
    do {
      let metaEndpoint = try APIEndpoint(path: ["plugin", "dashboard", "meta"])
      let metas = try await session.request(
        metaEndpoint, as: [NativeDashboardPluginMeta].self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      let candidates = Array(metas.filter { !$0.id.isEmpty }.prefix(16))
      guard !candidates.isEmpty else { return [] }
      let maxConcurrency = 4
      let currentSession = session
      let indexed: [(Int, NativeDashboardPluginWidget)] = await withTaskGroup(
        of: (Int, NativeDashboardPluginWidget?).self
      ) { group in
        var nextIndex = 0
        while nextIndex < min(maxConcurrency, candidates.count) {
          let index = nextIndex
          let meta = candidates[index]
          group.addTask {
            await Self.fetchPluginWidget(at: index, meta: meta, session: currentSession)
          }
          nextIndex += 1
        }
        var results: [(Int, NativeDashboardPluginWidget)] = []
        for await (idx, widget) in group {
          if let widget { results.append((idx, widget)) }
          if nextIndex < candidates.count, !Task.isCancelled {
            let index = nextIndex
            let meta = candidates[index]
            group.addTask {
              await Self.fetchPluginWidget(at: index, meta: meta, session: currentSession)
            }
            nextIndex += 1
          }
        }
        return results
      }
      return indexed.sorted { $0.0 < $1.0 }.map(\.1)
    } catch {
      return nil
    }
  }

  /// 拉取并解析单个原生插件仪表板卡片；Vue 远程卡片由外层跳过。
  private static func fetchPluginWidget(
    at index: Int,
    meta: NativeDashboardPluginMeta,
    session: NativeSession
  ) async -> (Int, NativeDashboardPluginWidget?) {
    guard !Task.isCancelled else { return (index, nil) }
    let path: [String] =
      if let key = meta.key, !key.isEmpty {
        ["plugin", "dashboard", meta.id, key]
      } else {
        ["plugin", "dashboard", meta.id]
      }
    guard let endpoint = try? APIEndpoint(path: path),
      let payload = try? await session.request(
        endpoint, as: NativeDashboardPluginPayload.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
    else { return (index, nil) }
    // 「我的」只渲染原生节点，Vue 的 elements 可能包含远程组件参数。
    let mode = payload.renderMode?.trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    guard mode != "vue" else { return (index, nil) }
    var budget = 1200
    let nodes = NativePluginJSONNode.parseArray(
      payload.elements ?? [], depth: 0, budget: &budget)
    guard !nodes.isEmpty else { return (index, nil) }
    let title =
      if let name = payload.name, !name.isEmpty {
        name
      } else if let metaName = meta.name, !metaName.isEmpty {
        metaName
      } else {
        meta.id
      }
    let widget = NativeDashboardPluginWidget(
      id: "\(meta.id)-\(meta.key ?? "")",
      pluginID: meta.id,
      title: title,
      attrTitle: payload.attrs?.title,
      subtitle: payload.attrs?.subtitle,
      showBorder: payload.attrs?.border ?? true,
      nodes: nodes
    )
    return (index, widget)
  }

  /// 手动刷新仪表盘，避免重复触发在途任务。
  private func refresh() {
    guard !loading else { return }
    reloadID = UUID()
  }

  fileprivate static func average<C: Collection>(_ values: C) -> Double where C.Element == Double {
    guard !values.isEmpty else { return 0 }
    return values.reduce(0, +) / Double(values.count)
  }

  fileprivate static func storageSize(_ bytes: Double) -> String {
    let value = Int64(exactly: max(0, bytes).rounded(.towardZero)) ?? .max
    return ByteCountFormatter.string(fromByteCount: value, countStyle: .binary)
  }

  /// 统一使用按秒的字节单位显示速率。
  fileprivate static func speedText(_ bytesPerSecond: Double) -> String {
    let clamped = max(0, bytesPerSecond)
    if clamped < 1024 { return String(format: "%.0f B/s", clamped) }
    if clamped < 1024 * 1024 { return String(format: "%.1f KB/s", clamped / 1024) }
    if clamped < 1024 * 1024 * 1024 { return String(format: "%.1f MB/s", clamped / (1024 * 1024)) }
    return String(format: "%.2f GB/s", clamped / (1024 * 1024 * 1024))
  }

  private static func formatRuntime(_ seconds: Int) -> String {
    let s = max(0, seconds)
    let days = s / 86400
    let hours = (s % 86400) / 3600
    let minutes = (s % 3600) / 60
    if days > 0 { return "\(days) 天 \(hours) 小时 \(minutes) 分" }
    if hours > 0 { return "\(hours) 小时 \(minutes) 分" }
    return "\(max(1, minutes)) 分钟"
  }

  private static func lastDayLabels(count: Int) -> [String] {
    let cal = Calendar.current
    let formatter = DateFormatter()
    formatter.dateFormat = "M/d"
    return (0..<count).map { offset in
      let daysAgo = count - 1 - offset
      let date = cal.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
      return daysAgo == 0 ? "今天" : formatter.string(from: date)
    }
  }
}

// MARK: - 实时遥测模型与卡片内容

/// 实时卡片是否已有数据；整页只依赖这组布尔值决定卡片显隐，数值刷新不会使页面失效。
private struct NativeDashboardRealtimePresence: Equatable {
  var hasCPU = false
  var hasMemory = false
  var hasNetwork = false
  var hasDownloader = false
}

/// 仪表盘实时遥测数据源：CPU、内存、网络与下载器速率约每 5 秒刷新一次。
/// 只由对应卡片的内容子视图订阅，轮询结果不再触发整页重算与整页图层重绘。
@MainActor
private final class NativeDashboardRealtimeModel: ObservableObject {
  @Published private(set) var cpuSamples: [Double] = []
  @Published private(set) var memory: NativeDashboardMemoryInfo?
  @Published private(set) var networkSamples: [(up: Double, down: Double)] = []
  @Published private(set) var downloader: DashboardDownloaderInfo?
  @Published private(set) var down = DownloaderReading()
  @Published private(set) var up = DownloaderReading()
  private var rateRevision = 0

  /// 全量刷新、手动重试和轮询并发时以最近发起的一次为准。
  func beginRates() -> Int {
    rateRevision += 1
    return rateRevision
  }

  /// 离页或关闭策略后撤销尚未返回的采样，旧值不再显示为实时值。
  func invalidateRates() {
    rateRevision += 1
    down = DownloaderReading(cached: down.value)
    up = DownloaderReading(cached: up.value)
  }

  /// 当前各实时卡片是否已有可展示的数据。
  var presence: NativeDashboardRealtimePresence {
    NativeDashboardRealtimePresence(
      hasCPU: !cpuSamples.isEmpty, hasMemory: memory != nil,
      hasNetwork: !networkSamples.isEmpty, hasDownloader: downloader != nil)
  }

  /// 从会话级缓存整体恢复，切换标签返回时直接沿用上次的曲线。
  func restore(
    cpuSamples: [Double], memory: NativeDashboardMemoryInfo?,
    networkSamples: [(up: Double, down: Double)], downloader: DashboardDownloaderInfo?
  ) {
    self.cpuSamples = cpuSamples
    self.memory = memory
    self.networkSamples = networkSamples
    self.downloader = downloader
    rateRevision += 1
    down = DownloaderReading(cached: downloader?.downloadSpeedValue)
    up = DownloaderReading(cached: downloader?.uploadSpeedValue)
  }

  /// 更新图表和同一轮下载器读数。失败时保留旧值并标记对应方向。
  func apply(
    cpu: Double?, network: [Double]?, downloader: DashboardDownloaderInfo?,
    memory: NativeDashboardMemoryInfo?, rateRequest: Int?
  ) {
    if let cpu {
      var samples = cpuSamples
      samples.append(min(max(cpu, 0), 100))
      if samples.count > 30 { samples.removeFirst(samples.count - 30) }
      cpuSamples = samples
    }
    if let network, network.count >= 2 {
      var samples = networkSamples
      samples.append((max(network[0], 0), max(network[1], 0)))
      if samples.count > 24 { samples.removeFirst(samples.count - 24) }
      networkSamples = samples
    }
    if let rateRequest, rateRequest == rateRevision {
      down.accept(downloader?.downloadSpeedValue)
      up.accept(downloader?.uploadSpeedValue)
      self.downloader = DashboardDownloaderInfo(latest: downloader, previous: self.downloader)
    }
    if let memory { self.memory = memory }
  }
}

/// 仪表盘分区标题：标题与右侧说明在无障碍大字号下改为上下排列。
private struct NativeDashboardSectionTitle: View {
  let title: String
  let detail: String

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
    layout {
      Text(title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
      if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
      Text(detail).font(.caption).foregroundStyle(.secondary)
    }
    .padding(.horizontal, 2)
  }
}

/// 速率小方块：下载器与实时网络卡片共用。
private struct NativeDashboardSpeedTile: View {
  let title: String
  let value: String
  let symbol: String
  let tint: Color
  var status: String? = nil

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: symbol)
        .font(.title3)
        .foregroundStyle(tint)
      VStack(alignment: .leading, spacing: 2) {
        Text(value)
          .font(.subheadline.monospacedDigit().weight(.bold))
          .foregroundStyle(.primary)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
        Text(title)
          .font(.caption2)
          .foregroundStyle(.secondary)
        if let status {
          Text(status).font(.caption2).foregroundStyle(.orange)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(10)
    .background(NativeTheme.chipFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

/// 下载器卡片的实时速率与累计量；订阅实时模型，尚无数据时不占位。
@MainActor
private struct NativeDashboardDownloaderRates: View {
  @ObservedObject var model: NativeDashboardRealtimeModel

  var body: some View {
    if let dl = model.downloader {
      HStack(spacing: 12) {
        NativeDashboardSpeedTile(
          title: "实时下载", value: model.down.value.map(NativeDashboardPage.speedText) ?? "—",
          symbol: "arrow.down.circle.fill", tint: NativeTheme.success, status: model.down.status)
        NativeDashboardSpeedTile(
          title: "实时上传", value: model.up.value.map(NativeDashboardPage.speedText) ?? "—",
          symbol: "arrow.up.circle.fill", tint: NativeTheme.info, status: model.up.status)
      }
      if dl.downloadSizeValue != nil || dl.uploadSizeValue != nil || dl.freeSpace > 0 {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 3) {
            if dl.downloadSizeValue != nil {
              Text("累计下载 \(NativeDashboardPage.storageSize(dl.downloadSize))")
            }
            if dl.uploadSizeValue != nil {
              Text("累计上传 \(NativeDashboardPage.storageSize(dl.uploadSize))")
            }
          }
          .font(.caption2.monospacedDigit())
          .foregroundStyle(.secondary)
          Spacer(minLength: 6)
          if dl.freeSpace > 0 {
            Text("可用 \(NativeDashboardPage.storageSize(dl.freeSpace))")
              .font(.caption2.monospacedDigit().weight(.medium))
              .foregroundStyle(NativeTheme.brand)
          }
        }
      }
    }
  }
}

/// CPU 卡片内容：当前占用、1m/5m/15m 均值与实时折线；订阅实时模型。
@MainActor
private struct NativeDashboardCPUContent: View {
  @ObservedObject var model: NativeDashboardRealtimeModel

  var body: some View {
    let samples = model.cpuSamples
    let current = samples.last ?? 0
    let avg1m = NativeDashboardPage.average(samples.suffix(12))
    let avg5m = NativeDashboardPage.average(samples.suffix(60))
    let avg15m = NativeDashboardPage.average(samples)
    let cpuColor =
      current >= 85 ? NativeTheme.danger : (current >= 60 ? NativeTheme.warning : NativeTheme.info)
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text(String(format: "%.1f%%", current))
          .font(.system(.title, design: .rounded).weight(.bold).monospacedDigit())
          .foregroundStyle(cpuColor)
        Spacer()
        HStack(spacing: 10) {
          miniStat("1m", value: String(format: "%.0f%%", avg1m))
          miniStat("5m", value: String(format: "%.0f%%", avg5m))
          miniStat("15m", value: String(format: "%.0f%%", avg15m))
        }
      }
      NativeSparklineChart(
        values: samples, maxScale: 100, lineColor: cpuColor
      )
      .frame(height: 54)
    }
  }

  private func miniStat(_ label: String, value: String) -> some View {
    VStack(alignment: .trailing, spacing: 1) {
      Text(label).font(.caption2).foregroundStyle(.secondary)
      Text(value).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.primary)
    }
  }
}

/// 内存卡片标题：右侧总量随实时数据变化，单独订阅以免连带重建卡片外壳。
@MainActor
private struct NativeDashboardMemoryTitle: View {
  @ObservedObject var model: NativeDashboardRealtimeModel

  var body: some View {
    NativeDashboardSectionTitle(
      title: "内存占用",
      detail: "总计 \(NativeDashboardPage.storageSize(Double(model.memory?.total ?? 0)))")
  }
}

/// 内存卡片内容：占用比例、已用与缓存分段条及图例；订阅实时模型。
@MainActor
private struct NativeDashboardMemoryContent: View {
  @ObservedObject var model: NativeDashboardRealtimeModel

  var body: some View {
    if let mem = model.memory {
      let ratio = mem.usageRatio
      let cacheRatio =
        mem.total > 0 ? min(max(Double(mem.cached) / Double(mem.total), 0), 1 - ratio) : 0
      let memColor =
        ratio >= 0.85
        ? NativeTheme.danger : (ratio >= 0.65 ? NativeTheme.warning : NativeTheme.brand)
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline) {
          Text(String(format: "%.1f%%", ratio * 100))
            .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
            .foregroundStyle(memColor)
          Spacer()
          Text("进程 \(NativeDashboardPage.storageSize(Double(mem.used)))")
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.primary)
        }
        GeometryReader { bar in
          let w = max(bar.size.width, 1)
          ZStack(alignment: .leading) {
            Capsule().fill(NativeTheme.chipFill)
            HStack(spacing: 0) {
              Rectangle().fill(memColor).frame(width: w * ratio)
              if cacheRatio > 0.005 {
                Rectangle().fill(NativeTheme.cyan.opacity(0.65)).frame(width: w * cacheRatio)
              }
            }
            .clipShape(Capsule())
          }
        }
        .frame(height: 9)
        HStack(spacing: 12) {
          legendItem(
            "已用 \(NativeDashboardPage.storageSize(Double(mem.used)))", color: memColor)
          if mem.cached > 0 {
            legendItem(
              "缓存 \(NativeDashboardPage.storageSize(Double(mem.cached)))",
              color: NativeTheme.cyan)
          }
          Spacer()
          Text("可用 \(NativeDashboardPage.storageSize(Double(mem.available)))")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
    }
  }

  private func legendItem(_ text: String, color: Color) -> some View {
    HStack(spacing: 4) {
      Circle().fill(color).frame(width: 6, height: 6)
      Text(text).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
    }
  }
}

/// 实时网络卡片内容：上下行速率与双折线；订阅实时模型。
@MainActor
private struct NativeDashboardNetworkContent: View {
  @ObservedObject var model: NativeDashboardRealtimeModel

  var body: some View {
    let samples = model.networkSamples
    let latest = samples.last ?? (0, 0)
    let peak = max(
      samples.map { max($0.up, $0.down) }.max() ?? 1024,
      1024
    )
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        NativeDashboardSpeedTile(
          title: "下行速率", value: NativeDashboardPage.speedText(latest.down),
          symbol: "arrow.down.circle.fill", tint: NativeTheme.success)
        NativeDashboardSpeedTile(
          title: "上行速率", value: NativeDashboardPage.speedText(latest.up),
          symbol: "arrow.up.circle.fill", tint: NativeTheme.info)
      }
      ZStack {
        NativeSparklineChart(
          values: samples.map(\.down), maxScale: peak, lineColor: NativeTheme.success)
        NativeSparklineChart(
          values: samples.map(\.up), maxScale: peak, lineColor: NativeTheme.info,
          showFill: false)
      }
      .frame(height: 50)
    }
  }
}

// MARK: - 实时折线微图

private struct NativeSparklineChart: View {
  let values: [Double]
  let maxScale: Double
  let lineColor: Color
  var showFill: Bool = true

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      let safeMax = max(maxScale, 1)
      let pts: [CGPoint] =
        if values.count <= 1 {
          [
            CGPoint(x: 0, y: h - CGFloat((values.first ?? 0) / safeMax) * h),
            CGPoint(x: w, y: h - CGFloat((values.first ?? 0) / safeMax) * h),
          ]
        } else {
          values.enumerated().map { idx, val in
            let x = w * CGFloat(idx) / CGFloat(values.count - 1)
            let y = h - CGFloat(min(max(val / safeMax, 0), 1)) * (h - 6) - 3
            return CGPoint(x: x, y: y)
          }
        }
      ZStack {
        if showFill, let first = pts.first, let last = pts.last {
          Path { path in
            path.move(to: CGPoint(x: first.x, y: h))
            for pt in pts { path.addLine(to: pt) }
            path.addLine(to: CGPoint(x: last.x, y: h))
            path.closeSubpath()
          }
          .fill(
            LinearGradient(
              colors: [lineColor.opacity(0.28), lineColor.opacity(0.02)],
              startPoint: .top, endPoint: .bottom)
          )
        }
        Path { path in
          for (idx, pt) in pts.enumerated() {
            if idx == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
          }
        }
        .stroke(lineColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      }
    }
  }
}

// MARK: - 定时任务视觉映射（对齐 Web schedulerVisual.ts，供仪表盘与捷径定时服务共享）

struct NativeSchedulerVisual {
  let symbol: String
  let tint: Color
  let category: Category
  let providerBadge: String?

  enum Category: String {
    case system = "系统任务"
    case agent = "智能助手"
    case workflow = "工作流"
    case plugin = "插件任务"
  }
}

enum NativeSchedulerVisualResolver {
  static func resolve(id: String, name: String, provider: String) -> NativeSchedulerVisual {
    let rawID = id.lowercased()
    let rawName = name.lowercased()
    let rawProvider = provider.trimmingCharacters(in: .whitespacesAndNewlines)

    let category: NativeSchedulerVisual.Category
    let badge: String?
    if rawProvider.contains("系统") || rawProvider.isEmpty {
      category = .system
      badge = "系统"
    } else if rawProvider.lowercased().contains("agent") || rawProvider.contains("助手") {
      category = .agent
      badge = "Agent"
    } else if rawProvider.contains("工作流") || rawProvider.lowercased().contains("workflow") {
      category = .workflow
      badge = "工作流"
    } else {
      category = .plugin
      badge = rawProvider.replacingOccurrences(of: "[", with: "").replacingOccurrences(
        of: "]", with: "")
    }

    let key = "\(rawID) \(rawName)"
    if key.contains("cookiecloud") || key.contains("cookie") {
      return .init(
        symbol: "icloud.and.arrow.down", tint: NativeTheme.info, category: category,
        providerBadge: badge)
    }
    if key.contains("mediaserver") || key.contains("媒体服务器") || key.contains("媒体库") {
      return .init(
        symbol: "server.rack", tint: NativeTheme.brand, category: category, providerBadge: badge)
    }
    if key.contains("subscribe_calendar") || key.contains("日历") {
      return .init(
        symbol: "calendar", tint: NativeTheme.pink, category: category, providerBadge: badge)
    }
    if key.contains("subscribe_search") || key.contains("订阅搜索") {
      return .init(
        symbol: "magnifyingglass.circle", tint: NativeTheme.info, category: category,
        providerBadge: badge)
    }
    if key.contains("subscribe") || key.contains("订阅") {
      return .init(
        symbol: "bookmark.fill", tint: NativeTheme.warning, category: category, providerBadge: badge
      )
    }
    if key.contains("transfer") || key.contains("整理") {
      return .init(
        symbol: "folder.badge.gearshape", tint: NativeTheme.success, category: category,
        providerBadge: badge)
    }
    if key.contains("wallpager") || key.contains("wallpaper") || key.contains("壁纸") {
      return .init(
        symbol: "photo.on.rectangle", tint: NativeTheme.pink, category: category,
        providerBadge: badge)
    }
    if key.contains("clear_cache") || key.contains("cleanup") || key.contains("清理")
      || key.contains("gc")
    {
      return .init(
        symbol: "trash", tint: NativeTheme.cyan, category: category, providerBadge: badge)
    }
    if key.contains("sitedata") || key.contains("站点") {
      return .init(
        symbol: "globe", tint: NativeTheme.info, category: category, providerBadge: badge)
    }
    if key.contains("recommend") || key.contains("推荐") {
      return .init(
        symbol: "flame.fill", tint: NativeTheme.warning, category: category, providerBadge: badge)
    }
    if key.contains("plugin") || key.contains("插件") {
      return .init(
        symbol: "puzzlepiece.extension.fill", tint: NativeTheme.brand, category: category,
        providerBadge: badge)
    }
    if key.contains("user_auth") || key.contains("认证") {
      return .init(
        symbol: "person.badge.shield.checkmark", tint: NativeTheme.success, category: category,
        providerBadge: badge)
    }
    if category == .agent || key.contains("agent") {
      return .init(
        symbol: "brain.head.profile", tint: NativeTheme.brand, category: category,
        providerBadge: badge)
    }
    if category == .workflow || key.contains("workflow") {
      return .init(
        symbol: "flowchart", tint: NativeTheme.cyan, category: category, providerBadge: badge)
    }
    if category == .plugin {
      return .init(
        symbol: "puzzlepiece.extension", tint: NativeTheme.brand, category: category,
        providerBadge: badge)
    }
    return .init(
      symbol: "clock.arrow.2.circlepath", tint: NativeTheme.info, category: category,
      providerBadge: badge)
  }
}

// MARK: - 解码模型

private struct NativeDashboardStatistics: Decodable, Sendable {
  let movieCountValue: Int?
  let tvCountValue: Int?
  let episodeCountValue: Int?
  let musicCountValue: Int?
  let movieCountMonthValue: Int?
  let tvCountMonthValue: Int?
  let episodeCountMonthValue: Int?
  let musicCountMonthValue: Int?

  private enum CodingKeys: String, CodingKey {
    case movieCountValue = "movie_count"
    case tvCountValue = "tv_count"
    case episodeCountValue = "episode_count"
    case musicCountValue = "music_count"
    case movieCountMonthValue = "movie_count_month"
    case tvCountMonthValue = "tv_count_month"
    case episodeCountMonthValue = "episode_count_month"
    case musicCountMonthValue = "music_count_month"
  }

  var movieCount: Int { max(0, movieCountValue ?? 0) }
  var tvCount: Int { max(0, tvCountValue ?? 0) }
  var episodeCount: Int? { episodeCountValue.map { max(0, $0) } }
  var musicCount: Int { max(0, musicCountValue ?? 0) }
  var movieCountMonth: Int { max(0, movieCountMonthValue ?? 0) }
  var tvCountMonth: Int { max(0, tvCountMonthValue ?? 0) }
  var episodeCountMonth: Int { max(0, episodeCountMonthValue ?? 0) }
  var musicCountMonth: Int { max(0, musicCountMonthValue ?? 0) }
}

private struct NativeDashboardStorage: Decodable, Sendable {
  let totalStorageValue: Double?
  let usedStorageValue: Double?

  private enum CodingKeys: String, CodingKey {
    case totalStorageValue = "total_storage"
    case usedStorageValue = "used_storage"
  }

  var totalStorage: Double { max(0, totalStorageValue ?? 0) }
  var usedStorage: Double { max(0, usedStorageValue ?? 0) }
  var usage: Double {
    guard totalStorage > 0, usedStorage.isFinite else { return 0 }
    return min(1, max(0, usedStorage / totalStorage))
  }
}

private struct NativeDashboardRecentImportsResponse: Decodable, Sendable {
  let list: [NativeDashboardRecentImport]?
}

private struct NativeDashboardRecentImport: Decodable, Sendable, Identifiable {
  let id: Int
  let title: String?
  let type: String?
  let mediaSource: String?
  let mediaID: String?
  let seasons: String?
  let episodes: String?
  let mode: String?
  let status: Bool?
  let date: String?
  let image: String?

  private enum CodingKeys: String, CodingKey {
    case id, title, type, seasons, episodes, mode, status, date, image
    case mediaSource = "media_source"
    case mediaID = "media_id"
  }

  var displayTitle: String {
    if let title, !title.isEmpty { return title }
    return "记录 #\(id)"
  }

  var mediaIdentity: NativeMediaIdentity? {
    guard let source = mediaSource?.trimmingCharacters(in: .whitespacesAndNewlines),
      !source.isEmpty,
      let mid = mediaID?.trimmingCharacters(in: .whitespacesAndNewlines),
      !mid.isEmpty, mid != "0"
    else { return nil }
    let mediaType = (type?.isEmpty == false ? type! : "电影")
    guard mediaType == "电影" || mediaType == "电视剧" else { return nil }
    return NativeMediaIdentity(source: source, mediaID: mid, type: mediaType)
  }

  var seasonEpisodeText: String {
    [seasons, episodes].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
  }

  var modeLabel: String? {
    switch (mode ?? "").lowercased() {
    case "link": "硬链接"
    case "softlink": "软链接"
    case "copy": "复制"
    case "move": "移动"
    case "rclone_copy": "Rclone 复制"
    case "rclone_move": "Rclone 移动"
    case "": nil
    default: mode
    }
  }
}

/// 下载任务的名称、进度和状态。
private struct NativeDashboardDownloadTask: Decodable, Sendable, Identifiable {
  let hash: String?
  let title: String?
  let name: String?
  let progress: Double?
  let state: String?
  let dlspeed: String?
  let leftTime: String?

  var id: String { hash ?? title ?? name ?? UUID().uuidString }
  var displayTitle: String {
    if let title, !title.isEmpty { return title }
    if let name, !name.isEmpty { return name }
    return "下载任务"
  }
  var normalizedProgress: Double {
    let raw = progress ?? 0
    if raw > 1 { return min(max(raw / 100.0, 0), 1) }
    return min(max(raw, 0), 1)
  }

  /// 将下载器原始英文状态翻译为中文展示文案。
  var localizedState: String? {
    guard let raw = state?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return nil
    }
    let lower = raw.lowercased()
    switch lower {
    case "downloading", "forceddl", "metadl", "allocating":
      return "下载中"
    case "paused", "pauseddl", "pausedup", "stopped", "stoppeddl", "stoppedup":
      return "已暂停"
    case "completed", "complete", "finished":
      return "已完成"
    case "seeding", "uploading", "forcedup", "stalledup":
      return "做种中"
    case "stalleddl", "stalled":
      return "等待中"
    case "queueddl", "queuedup", "queued", "waiting", "check_wait", "download_wait", "seed_wait":
      return "排队中"
    case "checkingdl", "checkingup", "checkingresumedata", "checking", "check":
      return "校验中"
    case "moving":
      return "移动中"
    case "error", "missingfiles":
      return "出错"
    case "unknown":
      return "未知"
    default:
      if lower.contains("pause") || lower.contains("stop") { return "已暂停" }
      if lower.contains("download") { return "下载中" }
      if lower.contains("seed") || lower.contains("upload") { return "做种中" }
      if lower.contains("check") { return "校验中" }
      if lower.contains("queue") || lower.contains("wait") { return "排队中" }
      if lower.contains("complete") || lower.contains("finish") { return "已完成" }
      if lower.contains("error") || lower.contains("fail") { return "出错" }
      return raw
    }
  }

  private enum CodingKeys: String, CodingKey {
    case hash, title, name, progress, state, dlspeed
    case leftTime = "left_time"
  }
}

private struct NativeDashboardMemoryInfo: Decodable, Sendable {
  let total: Int64
  let used: Int64
  let cached: Int64
  let available: Int64
  let usage: Double?

  var usageRatio: Double {
    if let usage, usage.isFinite {
      return min(max(usage > 1 ? usage / 100.0 : usage, 0), 1)
    }
    guard total > 0 else { return 0 }
    return min(max(Double(used) / Double(total), 0), 1)
  }

  private enum CodingKeys: String, CodingKey {
    case total, used, cached, available, usage
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    total = (try? c.decode(Int64.self, forKey: .total)) ?? 0
    used = (try? c.decode(Int64.self, forKey: .used)) ?? 0
    cached = (try? c.decode(Int64.self, forKey: .cached)) ?? 0
    available = (try? c.decode(Int64.self, forKey: .available)) ?? 0
    usage = try? c.decode(Double.self, forKey: .usage)
  }
}

private struct NativeDashboardSystemInfo: Decodable, Sendable {
  let hostname: String
  let operatingSystem: String
  let runtime: Int
  let version: String

  private enum CodingKeys: String, CodingKey {
    case hostname, runtime, version
    case operatingSystem = "operating_system"
  }
}

/// 后台服务接口回传的计划任务、运行状态与进度信息。
struct NativeDashboardSchedule: Decodable, Sendable {
  let id: String?
  let name: String?
  let nameI18n: String?
  let provider: String?
  let status: String?
  let statusI18n: String?
  let nextRun: String?
  let nextRunI18n: String?
  let progress: Double?
  let progressText: String?
  let progressTextI18n: String?
  let progressEnable: Bool?
  let progressDetail: ProgressDetail?

  private enum CodingKeys: String, CodingKey {
    case id, name, provider, status, progress
    case nameI18n = "name_i18n"
    case statusI18n = "status_i18n"
    case nextRun = "next_run"
    case nextRunI18n = "next_run_i18n"
    case progressText = "progress_text"
    case progressTextI18n = "progress_text_i18n"
    case progressEnable = "progress_enable"
    case progressDetail = "progress_detail"
  }

  var isRunning: Bool {
    status == "正在运行" || progressEnable == true
      || progressDetail?.enable == true || progressDetail?.status == "running"
      || status?.localizedCaseInsensitiveContains("running") == true
      || statusI18n?.localizedCaseInsensitiveContains("running") == true
  }

  var runningFraction: Double? {
    guard isRunning, let value = progressDetail?.value ?? progress, value.isFinite else {
      return nil
    }
    return min(100, max(0, value)) / 100
  }

  var summary: String {
    if isRunning {
      return progressDetail?.textI18n ?? progressDetail?.text ?? progressTextI18n ?? progressText
        ?? statusI18n ?? status ?? "正在运行"
    }
    return nextRunI18n ?? nextRun ?? statusI18n ?? status ?? "等待下次运行"
  }

  struct ProgressDetail: Decodable, Sendable {
    let enable: Bool?
    let status: String?
    let value: Double?
    let text: String?
    let textI18n: String?
    let startedAt: String?
    let finishedAt: String?
    let success: Bool?
    let error: String?
    let errorI18n: String?

    private enum CodingKeys: String, CodingKey {
      case enable, status, value, text, success, error
      case textI18n = "text_i18n"
      case startedAt = "started_at"
      case finishedAt = "finished_at"
      case errorI18n = "error_i18n"
    }
  }
}

/// 仪表板目录只提供插件身份和分区，渲染模式需读取详情。
private struct NativeDashboardPluginMeta: Decodable, Sendable {
  let id: String
  let name: String?
  let key: String?
}

/// 仪表板详情，旧版服务可省略渲染模式。
private struct NativeDashboardPluginPayload: Decodable, Sendable {
  /// 插件声明的仪表板展示参数。
  struct Attrs: Decodable, Sendable {
    let border: Bool?
    let title: String?
    let subtitle: String?
    let refresh: Int?
  }

  let name: String?
  let renderMode: String?
  let attrs: Attrs?
  let elements: [JSONValue]?

  private enum CodingKeys: String, CodingKey {
    case name, attrs, elements
    case renderMode = "render_mode"
  }
}

/// 仅缓存可在「我的」和组件编排页使用的原生仪表板。
private struct NativeDashboardPluginWidget: Identifiable, Sendable {
  let id: String
  let pluginID: String
  let title: String
  let attrTitle: String?
  let subtitle: String?
  let showBorder: Bool
  let nodes: [NativePluginJSONNode]

  var displayTitle: String {
    if let attrTitle, !attrTitle.isEmpty { return attrTitle }
    return title
  }
}

/// 可编排的仪表盘组件配置（全量覆盖内置监控组件及所有插件注册的 JSON 仪表板组件）。
private struct NativeDashboardWidgetConfig: Identifiable, Codable, Equatable, Sendable {
  let id: String
  var title: String
  var symbol: String
  var enabled: Bool

  static let defaults: [NativeDashboardWidgetConfig] = [
    NativeDashboardWidgetConfig(
      id: "communityMedals", title: "社区勋章", symbol: "medal.fill", enabled: true),
    NativeDashboardWidgetConfig(
      id: "statistics", title: "媒体库统计", symbol: "film.stack", enabled: true),
    NativeDashboardWidgetConfig(
      id: "diagnostics", title: "系统诊断", symbol: "stethoscope", enabled: true),
    NativeDashboardWidgetConfig(
      id: "storage", title: "存储空间", symbol: "externaldrive", enabled: true),
    NativeDashboardWidgetConfig(
      id: "downloader", title: "下载器", symbol: "arrow.down.circle", enabled: true),
    NativeDashboardWidgetConfig(
      id: "recentImports", title: "最近入库", symbol: "tray.and.arrow.down", enabled: true),
    NativeDashboardWidgetConfig(
      id: "cpu", title: "CPU 占用", symbol: "cpu", enabled: true),
    NativeDashboardWidgetConfig(
      id: "memory", title: "内存占用", symbol: "memorychip", enabled: true),
    NativeDashboardWidgetConfig(
      id: "network", title: "实时网络", symbol: "network", enabled: true),
    NativeDashboardWidgetConfig(
      id: "transferTrend", title: "整理趋势", symbol: "chart.bar.fill", enabled: true),
    NativeDashboardWidgetConfig(
      id: "schedules", title: "后台服务", symbol: "clock.arrow.2.circlepath", enabled: true),
    NativeDashboardWidgetConfig(
      id: "systemInfo", title: "系统信息", symbol: "info.circle", enabled: false),
  ]

  /// 仅恢复本次可用的组件，避免旧编排重新引入无法渲染的卡片。
  static func merged(
    saved: [NativeDashboardWidgetConfig], plugins: [NativeDashboardPluginWidget]
  ) -> [NativeDashboardWidgetConfig] {
    var available: [String: NativeDashboardWidgetConfig] = Dictionary(
      uniqueKeysWithValues: defaults.map { ($0.id, $0) })
    for plugin in plugins {
      let key = "plugin:\(plugin.id)"
      available[key] = NativeDashboardWidgetConfig(
        id: key, title: plugin.displayTitle, symbol: "puzzlepiece.extension", enabled: true)
    }
    var seen: Set<String> = []
    var result: [NativeDashboardWidgetConfig] = []
    for item in saved {
      if var latest = available[item.id], seen.insert(item.id).inserted {
        latest.enabled = item.enabled
        result.append(latest)
      }
    }
    for base in defaults where seen.insert(base.id).inserted {
      if base.id == "communityMedals" {
        result.insert(base, at: 0)
      } else if base.id == "diagnostics" {
        if let storageIndex = result.firstIndex(where: { $0.id == "storage" }) {
          result.insert(base, at: storageIndex)
        } else {
          result.append(base)
        }
      } else {
        result.append(base)
      }
    }
    for plugin in plugins {
      let key = "plugin:\(plugin.id)"
      if let item = available[key], seen.insert(key).inserted {
        result.append(item)
      }
    }
    return result
  }
}

/// 仪表盘组件编排弹层：支持开关显隐与拖拽排序；受策略隐藏的组件不在列表中展示，但保存时保留其原始开关与顺序。
@MainActor
private struct NativeDashboardWidgetsSheet: View {
  let initialItems: [NativeDashboardWidgetConfig]
  let hiddenIDs: Set<String>
  let title: String
  let footerText: String
  let onSave: ([NativeDashboardWidgetConfig]) -> Void

  @State private var items: [NativeDashboardWidgetConfig]
  @State private var editMode: EditMode = .active
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  init(
    initialItems: [NativeDashboardWidgetConfig],
    hiddenIDs: Set<String> = [],
    title: String = "编辑仪表盘组件",
    footerText: String = "隐藏的组件不会在「我的」仪表盘中显示，可随时重新开启。",
    onSave: @escaping ([NativeDashboardWidgetConfig]) -> Void
  ) {
    self.initialItems = initialItems
    self.hiddenIDs = hiddenIDs
    self.title = title
    self.footerText = footerText
    self.onSave = onSave
    _items = State(initialValue: initialItems.filter { !hiddenIDs.contains($0.id) })
  }

  /// 将被策略隐藏的组件按原始位置回填至保存结果中，确保策略恢复后沿用用户原有设置。
  private static func mergePreservingHidden(
    editedVisible: [NativeDashboardWidgetConfig],
    initialItems: [NativeDashboardWidgetConfig],
    hiddenIDs: Set<String>
  ) -> [NativeDashboardWidgetConfig] {
    guard !hiddenIDs.isEmpty else { return editedVisible }
    var merged = editedVisible
    for (originalIndex, item) in initialItems.enumerated() where hiddenIDs.contains(item.id) {
      let insertionIndex = min(originalIndex, merged.count)
      merged.insert(item, at: insertionIndex)
    }
    return merged
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        List {
          Section {
            ForEach($items) { $item in
              HStack(spacing: 12) {
                Image(systemName: item.symbol)
                  .font(.body.weight(.medium))
                  .foregroundStyle(appearance.accentColor)
                  .frame(width: 24)
                Text(item.title)
                  .font(.subheadline.weight(.medium))
                  .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Toggle("", isOn: $item.enabled)
                  .labelsHidden()
                  .tint(appearance.accentColor)
              }
              .listRowBackground(Color.clear)
              .deleteDisabled(true)
            }
            .onMove { source, destination in
              items.move(fromOffsets: source, toOffset: destination)
            }
          } header: {
            Text("开启或拖动调整组件顺序")
              .font(.footnote)
              .foregroundStyle(.secondary)
          } footer: {
            Text(footerText)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, $editMode)
      }
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }
            .tint(.primary)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("保存") {
            onSave(
              Self.mergePreservingHidden(
                editedVisible: items, initialItems: initialItems, hiddenIDs: hiddenIDs))
            dismiss()
          }
          .fontWeight(.semibold)
          .tint(.primary)
          .accessibilityIdentifier("native-dashboard-widgets-save")
        }
      }
    }
    .nativeGlassSheet()
  }
}

private struct PresentedCommunityMedalKey: Identifiable {
  let key: String
  var id: String { key }
}

private struct NativeDashboardCacheSnapshot {
  let statistics: NativeDashboardStatistics?
  let storage: NativeDashboardStorage?
  let recentImports: [NativeDashboardRecentImport]
  let downloader: DashboardDownloaderInfo?
  let activeDownloads: [NativeDashboardDownloadTask]
  let cpuSamples: [Double]
  let memory: NativeDashboardMemoryInfo?
  let networkSamples: [(up: Double, down: Double)]
  let transferTrend: [Int]
  let schedules: [NativeDashboardSchedule]?
  let systemInfo: NativeDashboardSystemInfo?
  let pluginWidgets: [NativeDashboardPluginWidget]
  let pluginWidgetsLoaded: Bool
  let communityProfile: CommunityProfile?
}

/// 「系统与排障」实时摘要副标题：单独观察实时模型，避免 5 秒遥测轮询引起「我的」整页重绘。
@MainActor
private struct NativeSystemMonitorLiveSubtitle: View {
  @ObservedObject var model: NativeDashboardRealtimeModel
  let scheduleCount: Int?
  let currentLanguage: AppLanguage

  private func t(_ key: String) -> String {
    L10n.text(key, language: currentLanguage)
  }

  var body: some View {
    let parts: [String] = {
      var list: [String] = []
      if let cpu = model.cpuSamples.last, let mem = model.memory {
        list.append(
          String(
            format: t("CPU %d%% · 内存 %d%%"),
            locale: Locale(identifier: currentLanguage.rawValue),
            Int(cpu.rounded()),
            Int((mem.usageRatio * 100).rounded())
          )
        )
      } else if let cpu = model.cpuSamples.last {
        list.append("CPU \(Int(cpu.rounded()))%")
      } else if let mem = model.memory {
        list.append("内存 \(Int((mem.usageRatio * 100).rounded()))%")
      }
      if let scheduleCount, scheduleCount > 0 {
        list.append(
          String(
            format: t("%d 项服务"),
            locale: Locale(identifier: currentLanguage.rawValue),
            scheduleCount
          )
        )
      }
      return list
    }()
    Text(parts.isEmpty ? t("主机遥测与排障工具") : parts.joined(separator: " · "))
      .font(.caption.monospacedDigit())
      .foregroundStyle(.secondary)
      .lineLimit(1)
  }
}

/// 「我的」页顶部用户身份概览卡片：统一供管理员与普通成员置顶展示紧凑头像、角色与认证状态、当前实例地址及可点击的 3D 社区勋章入口。
@MainActor
struct NativeDashboardUserProfileCard: View {
  let session: NativeSession
  let user: SessionUser
  var earnedMedalCount: Int = 0
  var currentLanguage: AppLanguage = .current
  var onOpenMedals: (() -> Void)? = nil

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @Environment(\.colorScheme) private var colorScheme

  /// 按当前界面语言解析文案。
  private func t(_ key: String) -> String {
    L10n.text(key, language: currentLanguage)
  }

  /// 服务器主机名或完整连接地址。
  private var serverHostText: String {
    session.instance.address.url.host ?? session.instance.address.url.absoluteString
  }

  var body: some View {
    let accent = appearance.accentColor
    CinematicPanel(padding: 16) {
      HStack(alignment: .center, spacing: 14) {
        ZStack(alignment: .bottomTrailing) {
          NativeUserAvatarView(
            session: session,
            avatar: user.avatar,
            name: user.name,
            isSuperuser: user.isSuperuser,
            size: 60
          )
          .overlay {
            Circle()
              .strokeBorder(accent.opacity(colorScheme == .light ? 0.36 : 0.52), lineWidth: 1.5)
          }

          Circle()
            .fill(Color(red: 0.22, green: 0.86, blue: 0.48))
            .frame(width: 13, height: 13)
            .overlay {
              Circle()
                .strokeBorder(
                  colorScheme == .light ? Color.white : Color(red: 0.14, green: 0.12, blue: 0.20),
                  lineWidth: 2
                )
            }
            .offset(x: 1, y: 1)
            .accessibilityHidden(true)
        }

        VStack(alignment: .leading, spacing: 6) {
          Text(user.name)
            .font(.title3.weight(.bold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .accessibilityIdentifier("native-v2-account")

          ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
              profileBadges
            }
            VStack(alignment: .leading, spacing: 5) {
              HStack(spacing: 6) {
                roleBadge
                levelBadge
              }
              if earnedMedalCount > 0 {
                medalBadge
              }
            }
          }

          HStack(spacing: 5) {
            Image(systemName: "server.rack")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            Text(serverHostText)
              .font(.caption.monospaced())
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-dashboard-user-card")
  }

  @ViewBuilder
  private var profileBadges: some View {
    roleBadge
    levelBadge
    if earnedMedalCount > 0 {
      medalBadge
    }
  }

  private var roleBadge: some View {
    NativeAdaptiveBadge(
      user.isSuperuser ? t("超级管理员") : t("普通成员"),
      tint: user.isSuperuser ? appearance.accentColor : NativeTheme.info
    )
  }

  private var levelBadge: some View {
    let isVerified = user.level >= 2
    return NativeAdaptiveBadge(
      isVerified ? t("已认证") : t("未认证"),
      tint: isVerified ? NativeTheme.success : NativeTheme.warning
    )
  }

  private var medalBadge: some View {
    let champagne = Color(red: 0.90, green: 0.76, blue: 0.44)
    let ink =
      colorScheme == .light
      ? Color(red: 0.62, green: 0.44, blue: 0.12)
      : Color(red: 0.96, green: 0.85, blue: 0.56)
    let pill = HStack(spacing: 4) {
      Image(systemName: "rosette")
        .font(.system(size: 10, weight: .semibold))
      Text(
        String(
          format: t("%d 枚勋章"),
          locale: Locale(identifier: currentLanguage.rawValue),
          earnedMedalCount
        )
      )
      .font(.caption2.monospacedDigit().weight(.semibold))
      if onOpenMedals != nil {
        Image(systemName: "chevron.right")
          .font(.system(size: 8, weight: .bold))
      }
    }
    .foregroundStyle(ink)
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background {
      Capsule()
        .fill(champagne.opacity(colorScheme == .light ? 0.14 : 0.16))
        .overlay {
          Capsule().strokeBorder(champagne.opacity(0.36), lineWidth: 0.6)
        }
    }
    return Group {
      if let onOpenMedals {
        Button(action: onOpenMedals) {
          pill
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-dashboard-open-medals")
      } else {
        pill
      }
    }
  }
}
