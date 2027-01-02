import CryptoKit
import ImageIO
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 主导航各入口只保存构建闭包，避免标签和分支同时展开多棵导航树，耗尽真机约 1 MB 的主线程栈。
@MainActor
private struct NativeMainTabRoot: View {
  private let makeContent: () -> AnyView

  /// 只保存页面构建闭包，待标签根视图求值时再构建业务导航栈，释放 TabView / TabSection 的构建栈帧。
  init<Content: View>(@ViewBuilder content: @escaping () -> Content) {
    makeContent = { AnyView(content()) }
  }

  /// 在标签自己的更新阶段构建页面，并截断庞大导航树向 TabContent 泛型类型的传播。
  var body: some View {
    makeContent()
  }
}

/// 已认证 MoviePilot 的原生主导航：统一 4+1 主架构（发现 / 片库 / 订阅 / 我的 + 右侧独立动态或全局搜索按钮），跨 iPhone、iPad 与 iPhone Duo 自适应呈现。
@MainActor
struct NativeV2MainShell: View {
  /// 主导航目的地：iPhone 为 4+1 底部架构，iPad 额外扩展侧栏工作台直达入口，iPhone Duo 通过系统竖向侧边操作区切换。
  private enum Page: Hashable {
    case discover
    case library
    case subscriptions
    case mine
    case search
    case sidebarWorkspace(NativeWorkspaceDestination)
  }

  let session: NativeSession
  let snapshot: NativeSessionSnapshot
  let currentLanguage: AppLanguage
  let onSelectLanguage: (AppLanguage) -> Void
  let onSwitchServer: () -> Void
  let onLogout: () -> Void

  @StateObject private var dynamicActionCenter = NativeDynamicActionCenter()
  @ObservedObject private var routeHub = NativeSystemRouteHub.shared
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @ObservedObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var petStore: NativeAgentPetStore
  @ObservedObject private var dashboardScheduleCoordinator:
    NativeDashboardScheduleRefreshCoordinator
  @ObservedObject private var playbackLauncher = NativeMediaPlaybackLauncher.shared
  @ObservedObject private var pluginCapsuleManager = PluginCapsuleManager.shared
  @ObservedObject private var immersiveTabBarRegistry = NativeImmersiveTabBarRegistry.shared
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  @Environment(\.nativeVerticalBarEdge) private var verticalBarEdge
  @State private var selectedTab: Page = .discover
  @State private var discovery = NativeDiscoverContent(
    featured: nil, rails: [], continueWatching: [], providers: [], categories: [], isLoading: true)
  @State private var discoveryGeneration = UUID()
  @State private var discoveryAttempt = 0
  @State private var mediaIdentities: [String: NativeMediaIdentity] = [:]
  @State private var musicSeeds: [String: NativeMusicCardItem] = [:]
  @State private var mediaServerItems: [String: MediaServerNavigationTarget] = [:]
  @State private var pendingSearchQuery: String?
  @State private var pendingSearchKind: String?
  @State private var pendingSubscriptionFilter: NativeSubscriptionsPage.Filter?
  @State private var pendingAgentPrompt = ""
  @State private var discoverPath: [NativeMediaDestination] = []
  @State private var libraryPath: [NativeMediaDestination] = []
  @State private var subscriptionsPath: [NativeWorkspaceDestination] = []
  @State private var minePath: [NativeWorkspaceDestination] = []
  @State private var searchPath: [NativeSearchMediaRoute] = []
  @State private var libraryHome = NativeLibraryHomeContent(isLoading: true)
  @State private var selectedLibraryServer = ""
  @State private var libraryShelvesByServer: [String: [NativeLibraryLatestShelf]] = [:]
  @State private var libraryGeneration = UUID()
  @State private var libraryShelfGeneration = UUID()
  @State private var libraryAttempt = 0
  @State private var hasLoadedLibraryOnce = false
  @Namespace private var discoverZoomNamespace
  @Namespace private var libraryZoomNamespace
  @Namespace private var searchZoomNamespace
  private struct DeepLinkPluginTarget: Identifiable {
    let id = UUID()
    let pluginID: String
    let surface: String?
  }

  @State private var showsAgentSheet = false
  @State private var showsPetPickerSheet = false
  @State private var showsMessagesSheet = false
  @State private var restoredCapsuleSheetTarget: MinimizedPluginSession?
  @State private var deepLinkPluginTarget: DeepLinkPluginTarget?
  @State private var quickSubscribeEditorTarget: NativeQuickSubscribeEditorTarget?
  @State private var pendingDeleteDiscoverMedia: NativeDiscoverMedia?
  @State private var userTabAvatar: UIImage?
  @State private var userTabAvatarInactive: UIImage?
  @AppStorage("nativeV2.showFloatingAssistant") private var showFloatingAssistant = true
  @State private var discoverModules = NativeDiscoverModuleItem.defaults
  @State private var extraRecommendSources: [RecommendSource] = []
  @State private var showsModuleSheet = false
  @State private var pendingModuleRefetch = false
  @State private var latestServerName: String?
  /// 当前发现页的授权来源顺序，翻页时保持与首屏一致。
  @State private var latestServers: [String] = []
  @State private var loadingRailIDs: Set<String> = []
  @State private var lastTrailingActionAt: Date = .distantPast
  @State private var hasLoadedDiscoveryOnce = false
  @State private var enrichedHeroIDs: Set<String> = []
  @State private var inFlightHeroIDs: Set<String> = []
  @State private var cachedMediaServerClients:
    (scope: NativeSessionScope, clients: [NativeMediaServerClient], storedAt: Date)?
  @State private var inFlightClientsTask:
    (scope: NativeSessionScope, task: Task<[NativeMediaServerClient]?, Never>)?
  @State private var launchSplashTimedOut = false
  @State private var isLegacyTabBarCollapsed = false
  @State private var legacyTabScrollResetToken = 0
  @State private var legacyTabManualExpandToken = 0
  @State private var discoverScrollToTopToken = 0
  @State private var libraryScrollToTopToken = 0
  @State private var subscriptionsScrollToTopToken = 0
  @State private var mineScrollToTopToken = 0

  /// 首次进入发现页前保持与系统 LaunchScreen 一致的居中 Logo 启动屏，彻底消除首屏加载空窗与浮动控件闪烁。
  private var showsLaunchSplash: Bool {
    canDiscover && !hasLoadedDiscoveryOnce && !launchSplashTimedOut
  }

  /// 按当前界面语言实时解析文案。
  private func t(_ key: String) -> String {
    L10n.text(key, language: currentLanguage)
  }

  /// 保留 root 原有账号动作与插件路由，主导航由系统 TabView 承载各标签独立栈。
  init(
    session: NativeSession, snapshot: NativeSessionSnapshot,
    currentLanguage: AppLanguage,
    onSelectLanguage: @escaping (AppLanguage) -> Void,
    onSwitchServer: @escaping () -> Void,
    onLogout: @escaping () -> Void
  ) {
    self.session = session
    self.snapshot = snapshot
    self.currentLanguage = currentLanguage
    self.onSelectLanguage = onSelectLanguage
    self.onSwitchServer = onSwitchServer
    self.onLogout = onLogout
    _policyStore = ObservedObject(wrappedValue: NativeGlobalUserPolicyStore.shared(for: session))
    _petStore = ObservedObject(wrappedValue: NativeAgentPetStore.shared(for: session))
    _dashboardScheduleCoordinator = ObservedObject(
      wrappedValue: NativeDashboardScheduleRefreshCoordinator.shared(for: session))
    let initialTab: Page =
      if snapshot.user.allows(.init(category: .discovery)) {
        .discover
      } else if snapshot.user.allows(.init(category: .library)) {
        .library
      } else if snapshot.user.allows(.init(category: .subscribe)) {
        .subscriptions
      } else {
        .mine
      }
    _selectedTab = State(initialValue: initialTab)
  }

  /// 主导航交给系统 TabView 和每页独立 NavigationStack，并注入跨栈动态主按钮中心与浮动智能助手形象。
  var body: some View {
    ZStack {
      if showsLaunchSplash {
        NativeLaunchSplashView()
          .transition(.opacity)
          .zIndex(100)
      } else {
        page
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .transition(.opacity)
        if shouldShowLegacyFloatingTabBar {
          legacyFloatingTabBarOverlay
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .zIndex(40)
        }
        if isMiniMusicBarVisible, let miniMusic = playbackLauncher.miniMusicState {
          floatingMiniMusicBar(miniMusic)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .zIndex(45)
        }
        if pluginCapsuleManager.currentSession != nil && restoredCapsuleSheetTarget == nil {
          NativePluginFloatingCapsuleOverlay(manager: pluginCapsuleManager) { sessionToRestore in
            restoredCapsuleSheetTarget = sessionToRestore
          }
          .zIndex(46)
        }
        // 全界面 Agent 助手形象宿主（独立穿透 UIWindow 覆盖主 Tab 与全部二级子页面；仅后端启用 Agent 且未隐藏入口时挂载）
        if snapshot.user.allows(.init(category: .agent)) && petStore.canShowFloatingAssistant
          && showFloatingAssistant && !usesDuoSideOperationBar
          && !playbackLauncher.hasActivePlayer
        {
          NativeAgentPetOverlayHost(
            session: session,
            petStore: petStore,
            isVisible: !showsMessagesSheet && !showsPetPickerSheet && !showsModuleSheet
              && restoredCapsuleSheetTarget == nil && deepLinkPluginTarget == nil
              && quickSubscribeEditorTarget == nil && !isMascotHiddenForCurrentRoute,
            panelOpen: showsAgentSheet,
            dockVisible: isMascotDockVisible,
            miniMusicVisible: isMiniMusicBarVisible,
            thinking: NativeAgentChatStore.shared(for: session).isSending,
            onOpenAgent: { draft in
              guard snapshot.user.allows(.init(category: .agent)), petStore.isAgentEnabled else {
                return
              }
              if let draft, !draft.isEmpty {
                pendingAgentPrompt = draft
              }
              showsAgentSheet = true
            },
            onCloseAgent: {
              showsAgentSheet = false
            },
            onOpenPetPicker: {
              guard petStore.canShowFloatingAssistant else { return }
              showsPetPickerSheet = true
            },
            onHideFloating: {
              showFloatingAssistant = false
            }
          )
          .zIndex(48)
        }
        if let banner = routeHub.bannerMessage {
          systemBannerOverlay(banner)
        }
      }
    }
    .animation(.easeOut(duration: 0.24), value: showsLaunchSplash)
    .animation(.spring(response: 0.30, dampingFraction: 0.86), value: shouldShowLegacyFloatingTabBar)
    .task {
      guard canDiscover else { return }
      try? await Task.sleep(for: .seconds(8))
      if !Task.isCancelled {
        launchSplashTimedOut = true
      }
    }
    .onChange(of: currentLanguage) { _ in
      if canDiscover {
        discoveryAttempt += 1
      }
    }
    .environmentObject(dynamicActionCenter)
    .onAppear {
      consumeSystemRouteIfNeeded()
      dashboardScheduleCoordinator.setActive(
        selectedTab == .mine && UIApplication.shared.applicationState == .active)
    }
    .onDisappear { dashboardScheduleCoordinator.setActive(false) }
    .onChange(of: routeHub.pendingTarget) { _ in consumeSystemRouteIfNeeded() }
    .onChange(of: pluginCapsuleManager.restoreRequestNonce) { _ in
      if let target = pluginCapsuleManager.currentSession {
        restoredCapsuleSheetTarget = target
      }
    }
    .task(id: snapshot.scope) {
      policyStore.bootstrapIfNeeded()
      petStore.bootstrapIfNeeded()
      Task { _ = await NativeGlobalImageSettingsStore.shared.ensureLoaded(using: session) }
    }
    .onChange(of: scenePhase) { phase in
      if phase == .active {
        policyStore.refresh()
      }
    }
    .onChange(of: selectedTab) { next in
      resetLegacyTabBarCollapse()
      dashboardScheduleCoordinator.setActive(
        next == .mine && UIApplication.shared.applicationState == .active)
    }
    .onChange(of: currentTabSubpageDepth) { _ in
      resetLegacyTabBarCollapse()
    }
    .onChange(of: currentTabHidesBottomBar) { _ in
      resetLegacyTabBarCollapse()
    }
    .onChange(of: appearance.collapseBottomNavOnSubpageScroll) { _ in
      resetLegacyTabBarCollapse()
    }
    .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) { _ in
      policyStore.refresh()
      dashboardScheduleCoordinator.setActive(selectedTab == .mine)
    }
    .onReceive(
      NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
    ) {
      _ in
      dashboardScheduleCoordinator.setActive(false)
    }
    .onChange(of: policyStore.isAppAgentEnabled) { enabled in
      if !enabled {
        minePath.removeAll { $0 == .agent }
        subscriptionsPath.removeAll { $0 == .agent }
        discoverPath.removeAll {
          if case .workspace(let destination) = $0 {
            return destination == .agent
          }
          return false
        }
        if case .sidebarWorkspace(let destination) = selectedTab,
          destination == .agent
        {
          selectedTab = .mine
        }
        showsAgentSheet = false
        showsPetPickerSheet = false
      }
    }
    .onChange(of: policyStore.isResourceSearchEnabled) { enabled in
      if !enabled {
        purgeResourceSearchGatedRoutes()
      }
    }
    .onChange(of: policyStore.isMusicEnabled) { enabled in
      if !enabled {
        minePath.removeAll { Self.isMusicDestination($0) }
        subscriptionsPath.removeAll { Self.isMusicDestination($0) }
        discoverPath = []
        libraryPath = []
        searchPath = []
        if case .sidebarWorkspace(let destination) = selectedTab,
          Self.isMusicDestination(destination)
        {
          selectedTab = .mine
        }
        playbackLauncher.dismissSessionBoundMusic()
        let musicRailIDs = Set(
          discoverModules.filter {
            $0.id == .doubanMusic
              || ["音乐", "music"].contains($0.customCategory?.lowercased() ?? "")
          }.map { $0.id.rawValue })
        discovery = NativeDiscoverContent(
          featuredItems: discovery.featuredItems,
          rails: discovery.rails.filter { !musicRailIDs.contains($0.id) },
          continueWatching: [],
          providers: [],
          categories: discovery.categories.filter { $0.id != "music" },
          moduleOrder: discovery.moduleOrder.filter { !musicRailIDs.contains($0.rawValue) },
          isLoading: discovery.isLoading, loadFailed: discovery.loadFailed)
        libraryHome = NativeLibraryHomeContent(
          servers: libraryHome.servers.filter {
            $0.type?.lowercased() != "navidrome"
          },
          continueWatching: libraryHome.continueWatching.filter {
            policyStore.policy.allowsMediaType($0.media.mediaServerItemType)
          },
          providers: libraryHome.providers.filter {
            policyStore.policy.allowsMediaType($0.libraryType)
              && $0.serverType?.lowercased() != "navidrome"
          },
          libraryLatestShelves: libraryHome.libraryLatestShelves.filter {
            policyStore.policy.allowsMediaType($0.provider.libraryType)
              && $0.provider.serverType?.lowercased() != "navidrome"
          },
          fallbackLatestRail: libraryHome.fallbackLatestRail.map { rail in
            NativeDiscoverRail(
              id: rail.id, title: rail.title,
              items: rail.items.filter { policyStore.policy.allowsMediaType($0.mediaServerItemType) },
              hasMore: rail.hasMore, style: rail.style, nextPage: rail.nextPage)
          },
          favoritesRail: libraryHome.favoritesRail.map { rail in
            NativeDiscoverRail(
              id: rail.id, title: rail.title,
              items: rail.items.filter { policyStore.policy.allowsMediaType($0.mediaServerItemType) },
              hasMore: rail.hasMore, style: rail.style, nextPage: rail.nextPage)
          },
          isLoading: libraryHome.isLoading,
          loadFailed: libraryHome.loadFailed
        )
        musicSeeds = [:]
      } else {
        if hasLoadedDiscoveryOnce,
          !discovery.categories.contains(where: { $0.id == NativeExploreSourceKind.music.rawValue })
        {
          discoveryAttempt += 1
        }
        if hasLoadedLibraryOnce {
          libraryAttempt += 1
        }
      }
    }
    .onChange(of: petStore.canShowFloatingAssistant) { allowed in
      if !allowed {
        showsPetPickerSheet = false
      }
    }
    .onChange(of: petStore.isAgentEnabled) { enabled in
      if !enabled {
        showsAgentSheet = false
        showsPetPickerSheet = false
      }
    }
    .sheet(
      isPresented: $showsPetPickerSheet,
      onDismiss: {
        showsPetPickerSheet = false
        NativeAgentPetWindowCoordinator.shared.refreshAfterModalDismissal()
      }
    ) {
      NativeAgentPetPickerSheet(
        session: session,
        petStore: petStore
      )
    }
    .sheet(item: $restoredCapsuleSheetTarget) { restored in
      NativeVuePluginSheet(
        session: session,
        pluginID: restored.pluginID,
        pluginName: restored.pluginName,
        surface: restored.surface,
        pluginHasPage: restored.pluginHasPage
      )
    }
    .sheet(item: $deepLinkPluginTarget) { target in
      if target.surface?.lowercased() == "config" {
        NativeVuePluginSheet(
          session: session,
          pluginID: target.pluginID,
          pluginName: target.pluginID,
          surface: .config,
          pluginHasPage: true
        )
      } else {
        NavigationStack {
          NativePluginDataPageView(
            session: session,
            pluginID: target.pluginID,
            pluginName: target.pluginID
          )
        }
      }
    }
    .task(id: "\(snapshot.scope)|\(snapshot.user.avatar)") {
      let pair = await NativeUserAvatarRenderer.loadTabAvatarPair(
        session: session, avatar: snapshot.user.avatar)
      userTabAvatar = pair?.active
      userTabAvatarInactive = pair?.inactive
    }
    .sheet(item: $quickSubscribeEditorTarget) { target in
      NativeSubscribeEditorSheet(
        session: session,
        subscribeID: target.subscribeID,
        title: target.title,
        onSaved: {
          NativePageDataCache.shared.remove("subscriptions|list", session: session)
          routeHub.postBanner("订阅规则已更新。")
        },
        onDeleted: {
          NativePageDataCache.shared.remove("subscriptions|list", session: session)
          routeHub.postBanner("已取消订阅「\(target.title)」。")
        }
      )
      .nativeAdaptiveSheetSizing()
      .environmentObject(policyStore)
    }
    .sheet(isPresented: $showsMessagesSheet) {
      NavigationStack {
        NativeMessagesPage(session: session)
          .toolbar {
            ToolbarItem(placement: .topBarLeading) {
              Button {
                showsMessagesSheet = false
              } label: {
                Image(systemName: "xmark")
              }
              .tint(.primary)
              .accessibilityLabel("关闭")
              .accessibilityIdentifier("native-messages-sheet-close")
            }
          }
      }
      .presentationDetents([.large])
      .presentationDragIndicator(.visible)
      .nativeAdaptiveSheetSizing()
      .nativeGlassSheet()
    }
    .sheet(
      isPresented: $showsAgentSheet,
      onDismiss: {
        showsAgentSheet = false
        pendingAgentPrompt = ""
        NativeAgentPetWindowCoordinator.shared.refreshAfterModalDismissal()
      }
    ) {
      NavigationStack {
        NativeAgentChatPage(session: session, initialPrompt: pendingAgentPrompt)
          .toolbar {
            ToolbarItem(placement: .topBarLeading) {
              Button {
                showsAgentSheet = false
              } label: {
                Image(systemName: "xmark")
              }
              .tint(.primary)
              .accessibilityLabel("关闭")
              .accessibilityIdentifier("native-agent-sheet-close")
            }
          }
      }
      .presentationDetents([.large])
      .presentationDragIndicator(.visible)
      .nativeAdaptiveSheetSizing()
      .nativeGlassSheet()
      .environmentObject(policyStore)
    }
    .sheet(
      isPresented: $showsModuleSheet,
      onDismiss: {
        if pendingModuleRefetch {
          pendingModuleRefetch = false
          discoveryAttempt += 1
        }
      }
    ) {
      NativeDiscoverModulesSheet(
        initialModules: discoverModules, currentLanguage: currentLanguage
      ) { updated in
        await saveDiscoverModules(updated)
      }
      .nativeAdaptiveSheetSizing()
    }
    .task(id: canDiscover ? discoveryAttempt : nil) {
      if canDiscover {
        await loadDiscovery(forceRefresh: discoveryAttempt > 0)
      }
    }
    .task(id: canLibrary ? libraryAttempt : nil) {
      if canLibrary {
        await loadLibraryHome(forceRefresh: libraryAttempt > 0)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotLocalLibrariesDidChange)) { _ in
      hasLoadedLibraryOnce = false
      libraryAttempt += 1
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotPlaybackDidStop)) { _ in
      guard canLibrary, hasLoadedLibraryOnce else { return }
      Task {
        await refreshLibraryHomeShelves(
          includePlaying: true, includeFavorites: true, includeLatest: true)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotWatchStateDidChange)) { _ in
      guard canLibrary, hasLoadedLibraryOnce else { return }
      Task {
        await refreshLibraryHomeShelves(
          includePlaying: true, includeFavorites: true, includeLatest: true)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotFavoritesDidChange)) { _ in
      guard canLibrary, hasLoadedLibraryOnce else { return }
      Task {
        await refreshLibraryHomeShelves(
          includePlaying: false, includeFavorites: true, includeLatest: false)
      }
    }
    .onReceive(
      NotificationCenter.default.publisher(for: .moviePilotMediaServerItemDidDelete)
    ) { _ in
      guard canLibrary, hasLoadedLibraryOnce else { return }
      Task {
        await refreshLibraryHomeShelves(
          includePlaying: true, includeFavorites: true, includeLatest: true)
      }
    }
    .alert(
      t("删除媒体"),
      isPresented: Binding(
        get: { pendingDeleteDiscoverMedia != nil },
        set: { if !$0 { pendingDeleteDiscoverMedia = nil } }
      ),
      presenting: pendingDeleteDiscoverMedia
    ) { target in
      Button(t("取消"), role: .cancel) {
        pendingDeleteDiscoverMedia = nil
      }
      Button(t("确认删除"), role: .destructive) {
        pendingDeleteDiscoverMedia = nil
        Task { await deleteMediaServerFromDiscover(target) }
      }
    } message: { target in
      Text(
        String(
          format: t(
            "确定要从媒体服务器删除「%@」吗？此操作会同步删除媒体服务器中的对应条目及媒体文件，且无法恢复。"
          ), target.title)
      )
    }
    .onChange(of: snapshot.user.permissions) { _ in
      if !canLibrary {
        playbackLauncher.dismissSessionBoundPlayer()
        playbackLauncher.dismissSessionBoundMusic()
        libraryHome = NativeLibraryHomeContent()
        libraryPath = []
        minePath.removeAll { $0 == .mediaLibrary || $0 == .playbackSettings }
        discoverPath.removeAll {
          if case .mediaServer = $0 { return true }
          return false
        }
        if selectedTab == .library {
          selectedTab = defaultHomeTab
        }
        if !canSearchTab { searchPath = [] }
      }
      if !canCalendar { subscriptionsPath.removeAll { $0 == .calendar } }
      if !snapshot.user.allows(.init(category: .subscribe, feature: "subscribe.share")) {
        subscriptionsPath.removeAll { $0 == .subscribeCommunity }
      }
      petStore.refresh()
      if !canDiscover {
        discovery = NativeDiscoverContent(
          featured: nil, rails: [], continueWatching: [], providers: [], categories: [])
        mediaIdentities = [:]
        discoverPath = []
        if selectedTab == .discover {
          selectedTab = defaultHomeTab
        }
      }
      if !canSearchTab {
        searchPath = []
        if selectedTab == .search {
          selectedTab = defaultHomeTab
        }
      }
      if !canSubscribe {
        subscriptionsPath = []
        if selectedTab == .subscriptions {
          selectedTab = defaultHomeTab
        }
      }
    }
    .environmentObject(policyStore)
  }

  /// 当前「我的」底栏显示头像：未选中态轻度降饱和融入单色图标群，选中态呈现全彩高亮。
  private var displayedMineTabAvatar: UIImage? {
    selectedTab == .mine ? userTabAvatar : (userTabAvatarInactive ?? userTabAvatar)
  }

  /// 影视发现、探索、媒体搜索与详情沿用现有发现权限，PT 资源搜索属于单独的权限。
  private var canDiscover: Bool { snapshot.user.allows(.init(category: .discovery)) }

  /// 媒体库浏览与播放权限门禁。
  private var canLibrary: Bool { snapshot.user.allows(.init(category: .library)) }
  private var canCalendar: Bool {
    snapshot.user.allows(.init(category: .subscribe, feature: "subscribe.calendar"))
  }
  private var canManageSites: Bool {
    policyStore.isResourceSearchEnabled
      && (snapshot.user.isSuperuser || snapshot.user.allows(siteManagement))
  }
  private var canSearchTab: Bool {
    canDiscover || canLibrary || canSearchResources
  }
  private var defaultHomeTab: Page {
    if canDiscover { return .discover }
    if canLibrary { return .library }
    if canSubscribe { return .subscriptions }
    return .mine
  }

  private var canSubscribe: Bool { snapshot.user.allows(.init(category: .subscribe)) }

  /// PT 站点资源搜索遵循独立搜索权限门禁与后端 `APP_RESOURCE_SEARCH_ENABLE` 开关。
  private var canSearchResources: Bool {
    snapshot.user.allows(.init(category: .search, feature: "search.resource"))
      && policyStore.isResourceSearchEnabled
  }

  /// 下载任务管理遵循管理员或管理权限门禁。
  private var canManageDownloads: Bool {
    snapshot.user.isSuperuser || snapshot.user.allows(.init(category: .manage))
  }

  /// 当前右下角独立按钮是否被页面动态动作接管（无动态动作时固定为全局搜索按钮）。
  private var hasTrailingCustomAction: Bool {
    dynamicActionCenter.current != nil
  }

  /// 执行右下角自定义动作（内置 180ms 防抖，防止 UIKit 代理拦截与 SwiftUI 绑定重复触发）。
  private func triggerTrailingCustomAction() {
    let now = Date()
    guard now.timeIntervalSince(lastTrailingActionAt) > 0.18 else { return }
    lastTrailingActionAt = now
    if let dynamic = dynamicActionCenter.current {
      dynamic.handler()
    }
  }

  /// 是否启用 iPhone Duo 系统竖向侧边操作区（替代传统底部导航栏，并在硬件折叠或退出竖向模式时自动平滑回退）。
  private var usesDuoSideOperationBar: Bool {
    NativeDeviceLayout.isIPhoneDuoHardware && verticalBarEdge.isActive
  }

  /// iPhone 在 iOS 26 以下使用自定义 4+1 悬浮毛玻璃胶囊底部栏替代扁平系统标签栏。
  private var usesLegacyFloatingTabBar: Bool {
    if #available(iOS 26, *) {
      return false
    }
    return !NativeDeviceLayout.isIPad && !usesDuoSideOperationBar
  }

  /// 当前激活主标签内的二级页面栈深度（为 0 表示停留在主页面）。
  private var currentTabSubpageDepth: Int {
    switch selectedTab {
    case .discover: discoverPath.count
    case .library: libraryPath.count
    case .subscriptions: subscriptionsPath.count
    case .mine: minePath.count
    case .search: searchPath.count
    case .sidebarWorkspace: 1
    }
  }

  /// 当前是否停留在二级页面。
  private var currentTabHasSubpage: Bool {
    currentTabSubpageDepth > 0
  }

  /// 当前页面是否属于沉浸、详情、画布或对话类路由（应统一隐藏底栏）。
  private var currentTabHidesBottomBar: Bool {
    if immersiveTabBarRegistry.hidesBottomTabBar {
      return true
    }
    switch selectedTab {
    case .discover:
      guard let top = discoverPath.last else { return false }
      switch top {
      case .media, .music:
        return true
      case .mediaServer(let target, _):
        if case .detail = target { return true }
        return false
      case .workspace(.agent):
        return true
      case .rail, .explore, .workspace:
        return false
      }
    case .library:
      guard let top = libraryPath.last else { return false }
      switch top {
      case .media, .music:
        return true
      case .mediaServer(let target, _):
        if case .detail = target { return true }
        return false
      case .workspace(.agent):
        return true
      case .rail, .explore, .workspace:
        return false
      }
    case .subscriptions:
      return subscriptionsPath.last == .agent
    case .mine:
      return minePath.last == .agent
    case .search:
      return !searchPath.isEmpty
    case .sidebarWorkspace:
      return false
    }
  }

  /// iOS 26 以下当前是否展示自定义悬浮底栏（沉浸/详情/画布/对话页隐藏）。
  private var shouldShowLegacyFloatingTabBar: Bool {
    usesLegacyFloatingTabBar && !currentTabHidesBottomBar
  }

  /// iOS 26 以下是否允许当前页面响应滚动折叠（主页面永不折叠，仅保留底栏的二级页且开关开启时允许）。
  private var canCollapseLegacyTabBar: Bool {
    shouldShowLegacyFloatingTabBar
      && appearance.collapseBottomNavOnSubpageScroll
      && currentTabHasSubpage
  }

  /// 复位旧版底栏折叠状态，并通知当前滚动观察器重新同步基准位置。
  private func resetLegacyTabBarCollapse() {
    legacyTabScrollResetToken &+= 1
    guard isLegacyTabBarCollapsed else { return }
    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
      isLegacyTabBarCollapsed = false
    }
  }

  /// 统一以弹性动画更新 iOS 26 以下自定义底栏折叠态，避免重复触发重绘。
  private func setLegacyTabBarCollapsed(_ collapsed: Bool) {
    let target = canCollapseLegacyTabBar ? collapsed : false
    guard usesLegacyFloatingTabBar, isLegacyTabBarCollapsed != target else { return }
    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
      isLegacyTabBarCollapsed = target
    }
  }

  /// 自定义悬浮胶囊底栏为滚动内容预留的底部安全余量。
  private var legacyTabBarReservedHeight: CGFloat {
    isCompactPhoneLandscape ? 58 : 72
  }

  /// 构造 iOS 26 以下 iPhone 的 4+1 悬浮毛玻璃胶囊底部栏覆盖层（发现 / 片库 / 订阅 / 我的 + 搜索）。
  private var legacyFloatingTabBarOverlay: some View {
    var items: [NativeLegacyFloatingTabItem] = []
    if canDiscover {
      items.append(
        NativeLegacyFloatingTabItem(
          id: "discover",
          title: t("发现"),
          symbol: "DiscoverCardsOutline",
          activeSymbol: "DiscoverCards",
          isAssetImage: true,
          isAvatar: false,
          accessibilityID: "native-v2-tab-发现",
          isSelected: selectedTab == .discover,
          action: {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
              tabSelection.wrappedValue = .discover
            }
          }
        )
      )
    }
    if canLibrary {
      items.append(
        NativeLegacyFloatingTabItem(
          id: "library",
          title: t("片库"),
          symbol: "play.rectangle.on.rectangle",
          activeSymbol: "play.rectangle.on.rectangle.fill",
          isAvatar: false,
          accessibilityID: "native-v2-tab-片库",
          isSelected: selectedTab == .library,
          action: {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
              tabSelection.wrappedValue = .library
            }
          }
        )
      )
    }
    if canSubscribe {
      items.append(
        NativeLegacyFloatingTabItem(
          id: "subscriptions",
          title: t("订阅"),
          symbol: "bookmark",
          activeSymbol: "bookmark.fill",
          isAvatar: false,
          accessibilityID: "native-v2-tab-订阅",
          isSelected: selectedTab == .subscriptions,
          action: {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
              tabSelection.wrappedValue = .subscriptions
            }
          }
        )
      )
    }
    items.append(
      NativeLegacyFloatingTabItem(
        id: "mine",
        title: t("我的"),
        symbol: "person.crop.circle",
        activeSymbol: "person.crop.circle.fill",
        isAvatar: true,
        accessibilityID: "native-v2-tab-我的",
        isSelected: selectedTab == .mine,
        action: {
          withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            tabSelection.wrappedValue = .mine
          }
        }
      )
    )
    return NativeLegacyFloatingTabBar(
      items: items,
      userTabAvatar: displayedMineTabAvatar,
      showsTrailingButton: canSearchTab || hasTrailingCustomAction,
      trailingTitle: hasTrailingCustomAction ? trailingButtonTitle : t("搜索"),
      trailingSymbol: trailingButtonSymbol,
      isTrailingActive: selectedTab == .search || hasTrailingCustomAction,
      isCompactLandscape: isCompactPhoneLandscape,
      isCollapsed: isLegacyTabBarCollapsed && canCollapseLegacyTabBar,
      onExpand: {
        legacyTabManualExpandToken &+= 1
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
          isLegacyTabBarCollapsed = false
        }
      },
      onTrailingAction: {
        if hasTrailingCustomAction {
          triggerTrailingCustomAction()
        } else {
          withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            tabSelection.wrappedValue = .search
          }
        }
      }
    )
  }

  /// 当前是否显示悬浮迷你音乐控制条。
  private var isMiniMusicBarVisible: Bool {
    canLibrary && policyStore.isMusicEnabled && playbackLauncher.miniMusicState != nil
  }

  /// 当前悬浮智能助手是否需要避让底部标签栏。
  private var isMascotDockVisible: Bool {
    !NativeDeviceLayout.isIPad && !usesDuoSideOperationBar && !currentTabHidesBottomBar
  }

  /// 当前顶层工作台路由是否属于智能对话、消息或全屏交互页（自动隐藏悬浮助手以免遮挡输入与画布）。
  private var isMascotHiddenForCurrentRoute: Bool {
    let topWorkspace: NativeWorkspaceDestination? = {
      switch selectedTab {
      case .discover:
        if case .workspace(let dest) = discoverPath.last { return dest }
        return nil
      case .library:
        if case .workspace(let dest) = libraryPath.last { return dest }
        return nil
      case .subscriptions:
        return subscriptionsPath.last
      case .mine:
        return minePath.last
      case .search:
        return nil
      case .sidebarWorkspace(let dest):
        return dest
      }
    }()
    switch topWorkspace {
    case .agent, .messages:
      return true
    default:
      return false
    }
  }

  /// 悬浮迷你音乐条可见时为列表与详情底部注入安全区避让高度，防止末行内容被遮挡。
  @ViewBuilder
  private var miniMusicSafeAreaSpacer: some View {
    if isMiniMusicBarVisible {
      Color.clear
        .frame(height: 68)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  /// 响应重复点击当前激活根标签：存在二级栈时退回栈根，已在栈根时平滑滚回顶部。
  private func handleRootTabReselect(_ tab: Page) {
    dynamicActionCenter.reset()
    switch tab {
    case .discover:
      if !discoverPath.isEmpty {
        discoverPath = []
      } else {
        discoverScrollToTopToken &+= 1
      }
    case .library:
      if !libraryPath.isEmpty {
        libraryPath = []
      } else {
        libraryScrollToTopToken &+= 1
      }
    case .subscriptions:
      if !subscriptionsPath.isEmpty {
        subscriptionsPath = []
      } else {
        subscriptionsScrollToTopToken &+= 1
      }
    case .mine:
      if !minePath.isEmpty {
        minePath = []
      } else {
        mineScrollToTopToken &+= 1
      }
    case .search:
      searchPath = []
    case .sidebarWorkspace:
      break
    }
  }

  /// 主标签选择绑定：切换主标签时重置跨栈动态主按钮，二次点击当前标签退回栈根或平滑滚回顶部。
  private var tabSelection: Binding<Page> {
    Binding(
      get: { selectedTab },
      set: { next in
        if next == .search, hasTrailingCustomAction {
          triggerTrailingCustomAction()
          return
        }
        if next == selectedTab {
          handleRootTabReselect(next)
        } else {
          dynamicActionCenter.reset()
          selectedTab = next
        }
      })
  }

  /// 拦截 iPhone 上重复点击当前主标签（回栈根/滚回顶部）与右下角动态自定义按钮的点击；iOS 26 以下同步隐藏系统灰底标签栏。
  @ViewBuilder
  private var tabReselectInterceptor: some View {
    if !usesDuoSideOperationBar && !NativeDeviceLayout.isIPad {
      NativeTabBarReselectInterceptor(
        hidesSystemTabBar: usesLegacyFloatingTabBar,
        shouldInterceptReselect: { true },
        onReselect: { handleRootTabReselect(selectedTab) },
        shouldInterceptTrailingTab: { hasTrailingCustomAction },
        onSelectTrailingTab: { triggerTrailingCustomAction() }
      )
      .frame(width: 0, height: 0)
      .allowsHitTesting(false)
    }
  }

  /// 右侧 +1 圆形按钮标题：页面动态动作 > 全局搜索。
  private var trailingButtonTitle: String {
    if let dynamic = dynamicActionCenter.current { return dynamic.title }
    return "搜索"
  }

  /// 右侧 +1 圆形按钮图标：页面动态动作 > 放大镜。
  private var trailingButtonSymbol: String {
    if let dynamic = dynamicActionCenter.current { return dynamic.symbol }
    return "magnifyingglass"
  }

  /// 右侧独立圆形按钮角色：Xcode 27+（Swift 6.4+ / iOS 27+）使用 `.prominent` 确保始终与主导航胶囊分离成独立圆形玻璃键，旧 SDK 与 iOS 18-26 沿用 `.search`。
  @available(iOS 18, *)
  private var trailingTabRole: TabRole {
    #if compiler(>=6.4)
      if #available(iOS 27.0, *) {
        return .prominent
      }
    #endif
    return .search
  }

  /// 跨形态主导航：iPhone Duo 使用系统竖向侧边操作区壳层；iPad 使用 iPadOS 18+ `sidebarAdaptable` 顶部浮动栏 + 可展开侧边工作台；iPhone 保持 4+1 底部玻璃胶囊架构。
  @ViewBuilder private var page: some View {
    if usesDuoSideOperationBar {
      duoSideOperationShell
    } else if #available(iOS 18, *), NativeDeviceLayout.isIPad {
      iPadSidebarAdaptableShell
    } else if #available(iOS 18, *) {
      iPhoneModernTabShell
    } else {
      legacyTabShell
    }
  }

  /// iPhone Duo 专属壳层：移除底部/顶部标签栏，由各根页面的系统竖向侧边操作区直接承载 4+1 主导航、智能助手与上下文动态主动作。
  @ViewBuilder private var duoSideOperationShell: some View {
    switch selectedTab {
    case .discover:
      if canDiscover {
        NativeMainTabRoot { discoveryTab }
      } else {
        NativeMainTabRoot { mineTab }
      }
    case .library:
      if canLibrary {
        NativeMainTabRoot { libraryTab }
      } else {
        NativeMainTabRoot { mineTab }
      }
    case .subscriptions:
      if canSubscribe {
        NativeMainTabRoot { subscriptionsTab }
      } else {
        NativeMainTabRoot { mineTab }
      }
    case .mine:
      NativeMainTabRoot { mineTab }
    case .search:
      if canSearchTab {
        NativeMainTabRoot { searchTab }
      } else {
        NativeMainTabRoot { mineTab }
      }
    case .sidebarWorkspace(let destination):
      NativeMainTabRoot { sidebarWorkspaceTab(destination) }
    }
  }

  /// iPhone Duo 根页面竖向侧边操作栏：充分利用侧边纵向空间集中放置发现、片库、订阅、我的、智能助手与底部动态动作/全局搜索。
  @ToolbarContentBuilder
  private var duoSideOperationToolbar: some ToolbarContent {
    ToolbarItemGroup(placement: .bottomBar) {
      if canDiscover {
        Button {
          selectDuoRootTab(.discover)
        } label: {
          Label(t("发现"), image: selectedTab == .discover ? "DiscoverCards" : "DiscoverCardsOutline")
        }
        .tint(selectedTab == .discover ? appearance.accentColor : .primary)
        .accessibilityLabel(t("发现"))
        .accessibilityAddTraits(selectedTab == .discover ? .isSelected : [])
        .accessibilityIdentifier("native-v2-tab-发现")
      }
      if canLibrary {
        duoNavToolbarButton(
          title: t("片库"),
          symbol: selectedTab == .library
            ? "play.rectangle.on.rectangle.fill" : "play.rectangle.on.rectangle",
          isSelected: selectedTab == .library,
          id: "native-v2-tab-片库"
        ) {
          selectDuoRootTab(.library)
        }
      }
      if canSubscribe {
        duoNavToolbarButton(
          title: t("订阅"),
          symbol: selectedTab == .subscriptions ? "bookmark.fill" : "bookmark",
          isSelected: selectedTab == .subscriptions,
          id: "native-v2-tab-订阅"
        ) {
          selectDuoRootTab(.subscriptions)
        }
      }
      Button {
        selectDuoRootTab(.mine)
      } label: {
        if let avatar = displayedMineTabAvatar {
          Label {
            Text(t("我的"))
          } icon: {
            Image(uiImage: avatar)
          }
        } else {
          Label(
            t("我的"),
            systemImage: selectedTab == .mine ? "person.crop.circle.fill" : "person.crop.circle")
        }
      }
      .tint(selectedTab == .mine ? appearance.accentColor : .primary)
      .accessibilityLabel(t("我的"))
      .accessibilityAddTraits(selectedTab == .mine ? .isSelected : [])
      .accessibilityIdentifier("native-v2-tab-我的")

      if snapshot.user.allows(.init(category: .agent)), petStore.isAgentEnabled {
        duoNavToolbarButton(
          title: t("助手"),
          symbol: "text.bubble",
          isSelected: showsAgentSheet,
          id: "native-duo-agent"
        ) {
          showsAgentSheet = true
        }
      }

      if canSearchTab || hasTrailingCustomAction {
        Spacer()
        duoNavToolbarButton(
          title: hasTrailingCustomAction ? trailingButtonTitle : t("搜索"),
          symbol: trailingButtonSymbol,
          isSelected: hasTrailingCustomAction || selectedTab == .search,
          id: "native-v2-search-tab-item"
        ) {
          if hasTrailingCustomAction {
            triggerTrailingCustomAction()
          } else {
            selectDuoRootTab(.search)
          }
        }
      }
    }
    .nativeDuoVerticalPreferred()
  }

  /// iPhone Duo 侧边操作区单个导航/工具按钮：选中态自动以主题强调色高亮，提供完整可访问性标签与标识。
  private func duoNavToolbarButton(
    title: String,
    symbol: String,
    isSelected: Bool,
    id: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Label(title, systemImage: symbol)
    }
    .tint(isSelected ? appearance.accentColor : .primary)
    .accessibilityLabel(title)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier(id)
  }

  /// iPhone Duo 侧边操作区切换根入口：再次点击当前已激活入口时重置其导航栈或滚回顶部，不弹出任何溢出菜单。
  private func selectDuoRootTab(_ target: Page) {
    if target == selectedTab {
      handleRootTabReselect(target)
      return
    }
    dynamicActionCenter.reset()
    selectedTab = target
  }

  /// iPhone Duo 子页面底部动态动作栏：当推入的子页面注册了动态主动作（如新增、搜索）时，将其直接呈现在侧边操作区中。
  @ToolbarContentBuilder
  private var duoPushedDynamicActionToolbar: some ToolbarContent {
    if let dynamic = dynamicActionCenter.current {
      ToolbarItemGroup(placement: .bottomBar) {
        Spacer()
        duoNavToolbarButton(
          title: dynamic.title,
          symbol: dynamic.symbol,
          isSelected: true,
          id: "native-v2-search-tab-item"
        ) {
          triggerTrailingCustomAction()
        }
      }
      .nativeDuoVerticalPreferred()
    }
  }

  /// iPadOS 18+ 原生自适应侧边栏壳层：顶部浮动胶囊统一呈现「发现 / 片库 / 订阅 / 我的 + 搜索」，展开左侧边栏可一键直达工作台与系统工具。
  @available(iOS 18, *)
  private var iPadSidebarAdaptableShell: some View {
    TabView(selection: tabSelection) {
      if canDiscover {
        Tab(t("发现"), image: "DiscoverCards", value: Page.discover) {
          NativeMainTabRoot { discoveryTab }
        }
        .accessibilityIdentifier("native-v2-tab-发现")
      }
      if canLibrary {
        Tab(t("片库"), systemImage: "play.rectangle.on.rectangle", value: Page.library) {
          NativeMainTabRoot { libraryTab }
        }
        .accessibilityIdentifier("native-v2-tab-片库")
      }
      if canSubscribe {
        Tab(t("订阅"), systemImage: "bookmark", value: Page.subscriptions) {
          NativeMainTabRoot { subscriptionsTab }
        }
        .accessibilityIdentifier("native-v2-tab-订阅")
      }
      Tab(value: Page.mine) {
        NativeMainTabRoot { mineTab }
      } label: {
        if let avatar = displayedMineTabAvatar {
          Label {
            Text(t("我的"))
          } icon: {
            Image(uiImage: avatar)
          }
        } else {
          Label(t("我的"), systemImage: "person.crop.circle")
        }
      }
      .accessibilityIdentifier("native-v2-tab-我的")

      if canSearchTab || hasTrailingCustomAction {
        Tab(
          hasTrailingCustomAction ? trailingButtonTitle : t("搜索"),
          systemImage: trailingButtonSymbol,
          value: Page.search,
          role: trailingTabRole
        ) {
          NativeMainTabRoot { searchTab }
        }
        .accessibilityIdentifier("native-v2-search-tab-item")
      }

      if canCalendar || canSearchResources || canManageDownloads || canManageSites
        || snapshot.user.isSuperuser
      {
        TabSection(t("工作台")) {
          if canCalendar {
            Tab(
              t("订阅日历"), systemImage: "calendar",
              value: Page.sidebarWorkspace(.calendar)
            ) {
              NativeMainTabRoot { sidebarWorkspaceTab(.calendar) }
            }
            .accessibilityIdentifier("native-sidebar-calendar")
          }
          if canSearchResources {
            Tab(
              t("站点资源"), systemImage: "magnifyingglass.circle.fill",
              value: Page.sidebarWorkspace(.resources)
            ) {
              NativeMainTabRoot { sidebarWorkspaceTab(.resources) }
            }
            .accessibilityIdentifier("native-sidebar-resources")
          }
          if canManageDownloads {
            if policyStore.isResourceSearchEnabled {
              Tab(
                t("下载管理"), systemImage: "arrow.down.circle.fill",
                value: Page.sidebarWorkspace(.downloads)
              ) {
                NativeMainTabRoot { sidebarWorkspaceTab(.downloads) }
              }
              .accessibilityIdentifier("native-sidebar-downloads")
            }

            Tab(
              t("整理历史"), systemImage: "clock.arrow.circlepath",
              value: Page.sidebarWorkspace(.history)
            ) {
              NativeMainTabRoot { sidebarWorkspaceTab(.history) }
            }
            .accessibilityIdentifier("native-sidebar-history")

            Tab(
              t("文件管理"), systemImage: "folder.fill",
              value: Page.sidebarWorkspace(.files)
            ) {
              NativeMainTabRoot { sidebarWorkspaceTab(.files) }
            }
            .accessibilityIdentifier("native-sidebar-files")
          }
          if canManageSites {
            Tab(
              t("站点管理"), systemImage: "globe",
              value: Page.sidebarWorkspace(.sites)
            ) {
              NativeMainTabRoot { sidebarWorkspaceTab(.sites) }
            }
            .accessibilityIdentifier("native-sidebar-sites")
          }
          if snapshot.user.isSuperuser {
            Tab(
              t("插件中心"), systemImage: "puzzlepiece.extension",
              value: Page.sidebarWorkspace(.pluginMarket)
            ) {
              NativeMainTabRoot { sidebarWorkspaceTab(.pluginMarket) }
            }
            .accessibilityIdentifier("native-sidebar-plugins")
          }
          if canManageDownloads {
            Tab(
              t("工作流"), systemImage: "flowchart",
              value: Page.sidebarWorkspace(.workflows)
            ) {
              NativeMainTabRoot { sidebarWorkspaceTab(.workflows) }
            }
            .accessibilityIdentifier("native-sidebar-workflows")
          }
          if snapshot.user.isSuperuser {
            Tab(
              t("成员与授权"), systemImage: "person.2",
              value: Page.sidebarWorkspace(.membersAndAuth(.members))
            ) {
              NativeMainTabRoot { sidebarWorkspaceTab(.membersAndAuth(.members)) }
            }
            .accessibilityIdentifier("native-sidebar-members")

            Tab(
              t("系统监控与诊断"), systemImage: "cpu",
              value: Page.sidebarWorkspace(.systemMonitor)
            ) {
              NativeMainTabRoot { sidebarWorkspaceTab(.systemMonitor) }
            }
            .accessibilityIdentifier("native-sidebar-monitor")
          }
          Tab(
            t("设置"), systemImage: "gearshape",
            value: Page.sidebarWorkspace(.settingsHub)
          ) {
            NativeMainTabRoot { sidebarWorkspaceTab(.settingsHub) }
          }
          .accessibilityIdentifier("native-sidebar-settings")
        }
        .tabPlacement(.sidebarOnly)
      }
    }
    .tabViewStyle(.sidebarAdaptable)
  }

  /// iPad 侧栏工作台项独立导航栈容器。
  private func sidebarWorkspaceTab(_ destination: NativeWorkspaceDestination) -> some View {
    NavigationStack {
      workspaceDestinationView(destination)
        .navigationDestination(for: NativeWorkspaceDestination.self) { next in
          workspaceDestinationView(next)
        }
    }
  }

  /// iPhone iOS 18+ 原生 4+1 TabView：前 4 项为发现、片库、订阅、我的，第 +1 项为右侧动态主按钮/全局搜索。
  /// iOS 26+ 启用系统原生 `.tabBarMinimizeBehavior(.onScrollDown)`：向下浏览内容时左侧胶囊原生折叠为左下角单圆形按钮，向上回滚或轻点后弹性展开。
  @available(iOS 18, *)
  @ViewBuilder
  private var iPhoneModernTabShell: some View {
    let tabView = TabView(selection: tabSelection) {
      if canDiscover {
        Tab(t("发现"), image: "DiscoverCards", value: Page.discover) {
          NativeMainTabRoot { discoveryTab }
        }
        .accessibilityIdentifier("native-v2-tab-发现")
      }
      if canLibrary {
        Tab(t("片库"), systemImage: "play.rectangle.on.rectangle", value: Page.library) {
          NativeMainTabRoot { libraryTab }
        }
        .accessibilityIdentifier("native-v2-tab-片库")
      }
      if canSubscribe {
        Tab(t("订阅"), systemImage: "bookmark", value: Page.subscriptions) {
          NativeMainTabRoot { subscriptionsTab }
        }
        .accessibilityIdentifier("native-v2-tab-订阅")
      }
      Tab(value: Page.mine) {
        NativeMainTabRoot { mineTab }
      } label: {
        if let avatar = displayedMineTabAvatar {
          Label {
            Text(t("我的"))
          } icon: {
            Image(uiImage: avatar)
          }
        } else {
          Label(t("我的"), systemImage: "person.crop.circle")
        }
      }
      .accessibilityIdentifier("native-v2-tab-我的")

      if canSearchTab || hasTrailingCustomAction {
        Tab(
          hasTrailingCustomAction ? trailingButtonTitle : t("搜索"),
          systemImage: trailingButtonSymbol,
          value: Page.search,
          role: trailingTabRole
        ) {
          NativeMainTabRoot { searchTab }
        }
        .accessibilityIdentifier("native-v2-search-tab-item")
      }
    }
    if #available(iOS 26.0, *) {
      let shouldMinimize =
        appearance.collapseBottomNavOnSubpageScroll
        && currentTabHasSubpage
        && !currentTabHidesBottomBar
      tabView.tabBarMinimizeBehavior(shouldMinimize ? .onScrollDown : .never)
    } else {
      tabView
    }
  }

  /// iOS 16–17 兼容 TabView 壳层。
  private var legacyTabShell: some View {
    TabView(selection: tabSelection) {
      if canDiscover {
        NativeMainTabRoot { discoveryTab }
          .tag(Page.discover)
          .tabItem {
            Label(t("发现"), image: "DiscoverCards")
              .accessibilityIdentifier("native-v2-tab-发现")
          }
      }
      if canLibrary {
        NativeMainTabRoot { libraryTab }
          .tag(Page.library)
          .tabItem {
            Label(t("片库"), systemImage: "play.rectangle.on.rectangle")
              .accessibilityIdentifier("native-v2-tab-片库")
          }
      }
      if canSubscribe {
        NativeMainTabRoot { subscriptionsTab }
          .tag(Page.subscriptions)
          .tabItem {
            Label(t("订阅"), systemImage: "bookmark")
              .accessibilityIdentifier("native-v2-tab-订阅")
          }
      }
      NativeMainTabRoot { mineTab }
        .tag(Page.mine)
        .tabItem {
          if let avatar = displayedMineTabAvatar {
            Label {
              Text(t("我的"))
            } icon: {
              Image(uiImage: avatar)
            }
            .accessibilityIdentifier("native-v2-tab-我的")
          } else {
            Label(t("我的"), systemImage: "person.crop.circle")
              .accessibilityIdentifier("native-v2-tab-我的")
          }
        }
      if canSearchTab || hasTrailingCustomAction {
        NativeMainTabRoot { searchTab }
          .tag(Page.search)
          .tabItem {
            Label(
              hasTrailingCustomAction ? trailingButtonTitle : t("搜索"),
              systemImage: trailingButtonSymbol)
          }
      }
    }
  }

  /// 让媒体库自身解析可见服务器和默认分库，复用现有浏览、筛选和索引状态。
  private var libraryRoot: some View {
    NativeMediaServerLibraryPage(session: session, server: "", libraryName: t("媒体库"))
  }

  /// 片库主标签：独立承载继续观看、我的媒体库、按分库最新入库与我的收藏，点选任意分库平滑下钻浏览页。
  private var libraryTab: some View {
    NavigationStack(path: $libraryPath) {
      NativeLibraryHomePage(
        session: session,
        snapshot: snapshot,
        content: libraryHome,
        selectedServer: selectedLibraryServer,
        currentLanguage: currentLanguage,
        artwork: { reference, role, useCookies, fallbackSymbol in
          AnyView(
            NativeMediaArtwork(
              session: session, reference: reference, role: role,
              maximumWidth: role == .backdrop
                ? 1280 : (role == .continueWatching || role == .provider ? 720 : 420),
              useCookies: useCookies,
              fallbackSymbol: fallbackSymbol))
        },
        onSelectServer: { server in
          switchLibraryHomeServer(server)
        },
        onOpenProvider: { provider in
          let serverName = provider.server ?? latestServerName ?? ""
          if !serverName.isEmpty {
            libraryPath.append(
              .mediaServer(
                .library(
                  server: serverName,
                  serverType: provider.serverType,
                  libraryID: provider.itemID,
                  libraryName: provider.name,
                  libraryType: provider.libraryType,
                  externalLink: provider.link,
                  serverID: provider.serverID
                )
              )
            )
          } else {
            NativeMediaServerAppLauncher.openLibrary(provider)
          }
        },
        onOpenAllLibraries: { server in
          libraryPath.append(
            .mediaServer(
              .library(
                server: server,
                serverType: nil,
                libraryID: nil,
                libraryName: t("媒体库"),
                libraryType: nil,
                externalLink: nil,
                serverID: nil
              )
            )
          )
        },
        onOpenMedia: { media, zoomSourceID in
          if let msItemID = media.mediaServerItemID, !msItemID.isEmpty {
            libraryPath.append(
              .mediaServer(
                .detail(
                  server: media.mediaServerName ?? latestServerName,
                  itemID: msItemID,
                  fallbackTitle: media.title,
                  fallbackItemType: media.mediaServerItemType,
                  fallbackPoster: media.posterReference
                ),
                zoomSourceID: zoomSourceID
              )
            )
          } else if let identity = media.identity {
            libraryPath.append(.media(identity, zoomSourceID: zoomSourceID))
          }
        },
        onOpenRail: { rail in
          libraryPath.append(.rail(rail))
        },
        onPlayContinueWatching: { item in
          guard let itemID = item.itemID else {
            if let identity = item.media.identity {
              libraryPath.append(.media(identity, zoomSourceID: "library-cw|\(item.id)"))
            }
            return
          }
          let artworkURL = NativeMediaPlaybackLauncher.proxiedArtworkURL(
            session: session, raw: item.media.posterReference)
          Task {
            _ = await NativeMediaPlaybackLauncher.shared.playMediaServerItem(
              session: session,
              itemID: itemID,
              server: item.server,
              title: item.media.title,
              artworkURL: artworkURL,
              resumeAutomatically: true
            )
          }
        },
        onOpenContinueWatchingDetail: { item, zoomSourceID in
          if let itemID = item.itemID, !itemID.isEmpty {
            libraryPath.append(
              .mediaServer(
                .detail(
                  server: item.server ?? latestServerName,
                  itemID: itemID,
                  fallbackTitle: item.media.title,
                  fallbackItemType: item.media.mediaServerItemType,
                  fallbackPoster: item.media.posterReference
                ),
                zoomSourceID: zoomSourceID
              )
            )
          } else if let identity = item.media.identity {
            libraryPath.append(.media(identity, zoomSourceID: zoomSourceID))
          }
        },
        onToggleFavorite: { media in
          Task { await toggleMediaServerFavoriteFromDiscover(media) }
        },
        onTogglePlayed: { media, targetPlayed in
          Task { await toggleMediaServerPlayedFromDiscover(media, played: targetPlayed) }
        },
        onDeleteItem: { media in
          pendingDeleteDiscoverMedia = media
        },
        onOpenMediaServersManage: snapshot.user.isSuperuser
          ? {
            selectedTab = .mine
            minePath = [.settingsHub, .mediaServersManage]
          } : nil,
        onLoadMoreRail: { railID in
          Task { await loadMoreLibraryRail(railID) }
        },
        loadingRailIDs: loadingRailIDs,
        zoomNamespace: libraryZoomNamespace,
        scrollToTopToken: libraryScrollToTopToken,
        onRefresh: { await loadLibraryHome(forceRefresh: true) },
        onRetry: { libraryAttempt += 1 }
      )
      .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
      .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
      .nativeDuoPrefersToolbarItems()
      .toolbar {
        if usesDuoSideOperationBar {
          duoSideOperationToolbar
        }
      }
      .navigationDestination(for: NativeMediaDestination.self) { destination in
        mediaDestinationView(destination, preferMusicSeeds: false)
          .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
          .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
          .nativeMediaZoomDestination(sourceID: destination.zoomSourceID, in: libraryZoomNamespace)
      }
    }
    .modifier(
      NativeLegacyBottomClearanceModifier(
        enabled: shouldShowLegacyFloatingTabBar,
        height: legacyTabBarReservedHeight,
        collapseEnabled: canCollapseLegacyTabBar && selectedTab == .library,
        resetToken: legacyTabScrollResetToken,
        manualExpandToken: legacyTabManualExpandToken,
        onCollapseChange: setLegacyTabBarCollapsed)
    )
    .background(tabReselectInterceptor)
  }

  /// 订阅主标签：呈现「我的订阅」全景卡片与列表，顶栏通过图标直达追剧日历与订阅广场。
  private var subscriptionsTab: some View {
    NavigationStack(path: $subscriptionsPath) {
      NativeSubscriptionsPage(
        session: session,
        isRootTab: true,
        requestedFilter: $pendingSubscriptionFilter,
        scrollToTopToken: subscriptionsScrollToTopToken,
        onOpenGlobalSearch: canSearchTab ? { selectedTab = .search } : nil
      )
      .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
      .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
      .nativeDuoPrefersToolbarItems()
      .toolbar {
        if usesDuoSideOperationBar {
          duoSideOperationToolbar
        }
      }
      .navigationDestination(for: NativeWorkspaceDestination.self) { destination in
        workspaceDestinationView(destination)
          .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
          .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
          .toolbar {
            if usesDuoSideOperationBar {
              duoPushedDynamicActionToolbar
            }
          }
      }
    }
    .modifier(
      NativeLegacyBottomClearanceModifier(
        enabled: shouldShowLegacyFloatingTabBar,
        height: legacyTabBarReservedHeight,
        collapseEnabled: canCollapseLegacyTabBar && selectedTab == .subscriptions,
        resetToken: legacyTabScrollResetToken,
        manualExpandToken: legacyTabManualExpandToken,
        onCollapseChange: setLegacyTabBarCollapsed)
    )
    .background(tabReselectInterceptor)
  }

  /// 我的主标签：统一承接个人身份、精简片库概览、媒体流转状态入口、运营与扩展、系统监控与诊断及设置中心。
  private var mineTab: some View {
    NavigationStack(path: $minePath) {
      NativeDashboardPage(
        session: session,
        snapshot: snapshot,
        currentLanguage: currentLanguage,
        scheduleCoordinator: dashboardScheduleCoordinator,
        presentation: .mineHub,
        onOpenMessages: { showsMessagesSheet = true },
        onOpenSettings: {
          if minePath.last != .settingsHub {
            minePath.append(.settingsHub)
          }
        },
        onOpenLibraryTab: canLibrary ? { selectedTab = .library } : nil,
        onNavigate: { destination in
          if minePath.last != destination {
            minePath.append(destination)
          }
        },
        scrollToTopToken: mineScrollToTopToken
      )
      .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
      .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
      .nativeDuoPrefersToolbarItems()
      .toolbar {
        if usesDuoSideOperationBar {
          duoSideOperationToolbar
        }
      }
      .navigationDestination(for: NativeWorkspaceDestination.self) { destination in
        workspaceDestinationView(destination)
          .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
          .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
          .toolbar {
            if usesDuoSideOperationBar {
              duoPushedDynamicActionToolbar
            }
          }
      }
    }
    .modifier(
      NativeLegacyBottomClearanceModifier(
        enabled: shouldShowLegacyFloatingTabBar,
        height: legacyTabBarReservedHeight,
        collapseEnabled: canCollapseLegacyTabBar && selectedTab == .mine,
        resetToken: legacyTabScrollResetToken,
        manualExpandToken: legacyTabManualExpandToken,
        onCollapseChange: setLegacyTabBarCollapsed)
    )
    .background(tabReselectInterceptor)
  }

  /// 媒体搜索在自身导航栈内推入详情页，并支持在具备资源搜索权限时一键切入多站资源检索。
  private var searchTab: some View {
    NavigationStack(path: $searchPath) {
      NativeMediaSearchPage(
        session: session,
        isRootTab: true,
        externalSearchQuery: $pendingSearchQuery,
        externalSearchKind: $pendingSearchKind,
        zoomNamespace: searchZoomNamespace,
        onSelect: { source, id, type in
          guard let id, let type else { return }
          searchPath.append(
            NativeSearchMediaRoute(
              identity: NativeMediaIdentity(source: source, mediaID: id, type: type),
              zoomSourceID: nil
            )
          )
        },
        onSelectMedia: { identity, zoomSourceID in
          searchPath.append(
            NativeSearchMediaRoute(identity: identity, zoomSourceID: zoomSourceID)
          )
        },
        onOpenResourceSearch: canSearchResources
          ? { keyword in
            let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            selectedTab = .mine
            minePath = [trimmed.isEmpty ? .resources : .resourcesQuery(keyword: trimmed)]
          } : nil
      )
      .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
      .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
      .nativeDuoPrefersToolbarItems()
      .toolbar {
        if usesDuoSideOperationBar {
          duoSideOperationToolbar
        }
      }
      .navigationDestination(for: NativeSearchMediaRoute.self) { route in
        NativeMediaDetailPage(session: session, identity: route.identity)
          .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
          .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
          .nativeMediaZoomDestination(sourceID: route.zoomSourceID, in: searchZoomNamespace)
      }
    }
    .modifier(
      NativeLegacyBottomClearanceModifier(
        enabled: shouldShowLegacyFloatingTabBar,
        height: legacyTabBarReservedHeight,
        collapseEnabled: canCollapseLegacyTabBar && selectedTab == .search,
        resetToken: legacyTabScrollResetToken,
        manualExpandToken: legacyTabManualExpandToken,
        onCollapseChange: setLegacyTabBarCollapsed)
    )
    .background(tabReselectInterceptor)
  }

  /// 发现页用原生导航推入全部海报网格与媒体详情，主视觉顶部无多余遮挡按钮。
  private var discoveryTab: some View {
    NavigationStack(path: $discoverPath) {
      NativeDiscoverPage(
        session: session,
        content: discovery,
        currentLanguage: currentLanguage,
        artwork: { reference, role, useCookies in
          AnyView(
            NativeMediaArtwork(
              session: session, reference: reference, role: role,
              maximumWidth: role == .backdrop
                ? 1280 : (role == .continueWatching || role == .provider ? 720 : 420),
              useCookies: useCookies))
        },
        onOpenSearch: { selectedTab = .search },
        onSearchMedia: { media in
          pendingSearchQuery = media.title
          searchPath = []
          selectedTab = .search
        },
        onSubscribeMedia: { media in
          Task { await quickSubscribeFromDiscover(media) }
        },
        onOpenMedia: { id, zoomSourceID in
          if let msTarget = mediaServerItems[id] {
            discoverPath.append(.mediaServer(msTarget, zoomSourceID: zoomSourceID))
          } else if let seed = musicSeeds[id] {
            discoverPath.append(.music(seed))
          } else if let identity = mediaIdentities[id] {
            discoverPath.append(.media(identity, zoomSourceID: zoomSourceID))
          }
        },
        onOpenRail: { id in
          if let rail = discovery.rails.first(where: { $0.id == id }) {
            discoverPath.append(.rail(rail))
          }
        },
        onOpenProvider: { providerID in
          if let provider = discovery.providers.first(where: { $0.id == providerID }) {
            let serverName = provider.server ?? latestServerName ?? ""
            if !serverName.isEmpty {
              discoverPath.append(
                .mediaServer(
                  .library(
                    server: serverName,
                    serverType: provider.serverType,
                    libraryID: provider.itemID,
                    libraryName: provider.name,
                    libraryType: provider.libraryType,
                    externalLink: provider.link,
                    serverID: provider.serverID
                  )
                )
              )
            } else {
              NativeMediaServerAppLauncher.openLibrary(provider)
            }
          }
        },
        onOpenCategory: { categoryID in
          let source = NativeExploreSourceKind(rawValue: categoryID) ?? .tmdbMovies
          guard policyStore.isMusicEnabled || source != .music else { return }
          discoverPath.append(.explore(source))
        },
        onPlayContinueWatching: { item in
          guard let itemID = item.itemID else {
            if let identity = mediaIdentities[item.media.id] {
              discoverPath.append(.media(identity, zoomSourceID: "discover-cw|\(item.id)"))
            }
            return
          }
          let artworkURL = NativeMediaPlaybackLauncher.proxiedArtworkURL(
            session: session, raw: item.media.posterReference)
          Task {
            _ = await NativeMediaPlaybackLauncher.shared.playMediaServerItem(
              session: session,
              itemID: itemID,
              server: item.server,
              title: item.media.title,
              artworkURL: artworkURL,
              resumeAutomatically: true
            )
          }
        },
        onOpenContinueWatchingDetail: { item, zoomSourceID in
          if let itemID = item.itemID, !itemID.isEmpty {
            discoverPath.append(
              .mediaServer(
                .detail(
                  server: item.server ?? latestServerName,
                  itemID: itemID,
                  fallbackTitle: item.media.title,
                  fallbackItemType: item.media.mediaServerItemType,
                  fallbackPoster: item.media.posterReference
                ),
                zoomSourceID: zoomSourceID
              )
            )
          } else if let identity = mediaIdentities[item.media.id] {
            discoverPath.append(.media(identity, zoomSourceID: zoomSourceID))
          }
        },
        onToggleMediaServerFavorite: { media in
          Task { await toggleMediaServerFavoriteFromDiscover(media) }
        },
        onToggleMediaServerPlayed: { media, targetPlayed in
          Task { await toggleMediaServerPlayedFromDiscover(media, played: targetPlayed) }
        },
        onDeleteMediaServerItem: { media in
          pendingDeleteDiscoverMedia = media
        },
        onManageModules: { showsModuleSheet = true },
        onLoadMoreRail: { railID in
          Task { await loadMoreDiscoverRail(railID) }
        },
        loadingRailIDs: loadingRailIDs,
        zoomNamespace: discoverZoomNamespace,
        onHeroIndexChanged: { index in
          let generation = discoveryGeneration
          Task {
            await enrichFeaturedHero(at: index, generation: generation)
          }
        },
        scrollToTopToken: discoverScrollToTopToken,
        onRefresh: { await loadDiscovery(forceRefresh: true) },
        onRetry: { discoveryAttempt += 1 }
      )
      .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
      .toolbarBackground(.hidden, for: .navigationBar)
      .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
      .nativeDuoPrefersToolbarItems()
      .toolbar {
        if usesDuoSideOperationBar {
          duoSideOperationToolbar
        }
      }
      .navigationDestination(for: NativeMediaDestination.self) { destination in
        mediaDestinationView(destination, preferMusicSeeds: true)
          .safeAreaInset(edge: .bottom, spacing: 0) { miniMusicSafeAreaSpacer }
          .modifier(NativeLegacyHideSystemTabBarModifier(isHidden: usesLegacyFloatingTabBar))
          .nativeMediaZoomDestination(sourceID: destination.zoomSourceID, in: discoverZoomNamespace)
      }
    }
    .modifier(
      NativeLegacyBottomClearanceModifier(
        enabled: shouldShowLegacyFloatingTabBar,
        height: legacyTabBarReservedHeight,
        collapseEnabled: canCollapseLegacyTabBar && selectedTab == .discover,
        resetToken: legacyTabScrollResetToken,
        manualExpandToken: legacyTabManualExpandToken,
        onCollapseChange: setLegacyTabBarCollapsed)
    )
    .background(tabReselectInterceptor)
  }

  /// 统一将媒体与片库导航路由映射为类型擦除后的目标页，避免多分支泛型叠加导致缩放转场栈溢出。
  private func mediaDestinationView(
    _ destination: NativeMediaDestination, preferMusicSeeds: Bool
  ) -> AnyView {
    switch destination {
    case .media(let identity, _):
      return AnyView(NativeMediaDetailPage(session: session, identity: identity))
    case .music(let seed):
      return AnyView(NativeMusicAlbumDetailPage(session: session, seed: seed))
    case .rail(let rail):
      return AnyView(
        NativeDiscoverRailGrid(
          session: session, rail: rail, currentLanguage: currentLanguage
        ) { page in
          try await loadRailPage(rail.id, page: page)
        } destination: { identity in
          if preferMusicSeeds, identity.type == "音乐",
            let seed = musicSeeds["\(identity.source)|\(identity.mediaID)"]
          {
            NativeMusicAlbumDetailPage(session: session, seed: seed)
          } else {
            NativeMediaDetailPage(session: session, identity: identity)
          }
        }
      )
    case .workspace(let dest):
      if preferMusicSeeds {
        return AnyView(
          workspaceDestinationView(dest)
            .toolbar {
              if usesDuoSideOperationBar {
                duoPushedDynamicActionToolbar
              }
            }
        )
      }
      return AnyView(workspaceDestinationView(dest))
    case .explore(let source):
      return AnyView(NativeExplorePage(session: session, initialSource: source))
    case .mediaServer(let target, _):
      switch target {
      case .library(
        let server, let serverType, let libraryID, let libraryName, let libraryType,
        let externalLink, let serverID):
        return AnyView(
          NativeMediaServerLibraryPage(
            session: session,
            server: server,
            serverType: serverType,
            libraryID: libraryID,
            libraryName: libraryName,
            libraryType: libraryType,
            externalLink: externalLink,
            serverID: serverID
          )
        )
      case .detail(
        let server, let itemID, let fallbackTitle, let fallbackItemType, let fallbackPoster):
        return AnyView(
          NativeMediaServerDetailPage(
            session: session,
            server: server,
            itemID: itemID,
            fallbackTitle: fallbackTitle,
            fallbackItemType: fallbackItemType,
            fallbackPoster: fallbackPoster
          )
        )
      }
    }
  }

  /// 统一将工作台路由映射到对应原生业务页面，供全部主标签与侧边工作台复用。
  @ViewBuilder
  private func workspaceDestinationView(_ destination: NativeWorkspaceDestination) -> some View {
    switch destination {
    case .explore(let source):
      NativeExplorePage(session: session, initialSource: source)
    case .music:
      if policyStore.isMusicEnabled { NativeMusicPage(session: session) }
    case .subscriptions:
      NativeSubscriptionsPage(
        session: session,
        isRootTab: false,
        onOpenGlobalSearch: canDiscover ? { selectedTab = .search } : nil
      )
    case .subscriptionsFiltered(let filter):
      NativeSubscriptionsPage(
        session: session,
        initialFilter: filter,
        isRootTab: false,
        onOpenGlobalSearch: canDiscover ? { selectedTab = .search } : nil
      )
    case .mediaLibrary:
      if canLibrary { libraryRoot }
    case .subscribeCommunity:
      if snapshot.user.allows(.init(category: .subscribe, feature: "subscribe.share")) {
        NativeSubscribeCommunityPage(session: session)
      }
    case .downloads:
      NativeDownloadsPage(session: session, currentLanguage: currentLanguage)
    case .calendar:
      if canCalendar { NativeCalendarPage(session: session) }
    case .resources:
      NativeResourceSearchPage(session: session, target: .lastResults)
    case .resourcesQuery(let keyword):
      NativeResourceSearchPage(
        session: session, target: .lastResults, initialKeyword: keyword)
    case .history:
      NativeTransferHistoryPage(session: session, currentLanguage: currentLanguage)
    case .historyQuery(let search):
      NativeTransferHistoryPage(
        session: session, currentLanguage: currentLanguage, initialSearch: search)
    case .sites:
      NativeSitesPage(session: session)
    case .messages:
      NativeMessagesPage(session: session)
    case .agent:
      if policyStore.isAppAgentEnabled {
        NativeAgentChatPage(session: session)
      }
    case .files:
      NativeFileManagerPage(session: session, currentLanguage: currentLanguage)
    case .filesTarget(let storage, let path):
      NativeFileManagerPage(
        session: session, currentLanguage: currentLanguage, initialStorage: storage,
        initialPath: path)
    case .workflows:
      NativeWorkflowsPage(session: session)
    case .settingsHub:
      NativeSettingsHubPage(
        session: session,
        snapshot: snapshot,
        currentLanguage: currentLanguage,
        onNavigate: { next in
          guard policyStore.isMusicEnabled || !Self.isMusicDestination(next) else { return }
          guard policyStore.isResourceSearchEnabled || !Self.isResourceSearchGated(next) else {
            return
          }
          if selectedTab != .mine {
            selectedTab = .mine
            minePath = [.settingsHub, next]
          } else if minePath.last != next {
            minePath.append(next)
          }
        },
        onSelectLanguage: onSelectLanguage,
        onSwitchServer: onSwitchServer,
        onLogout: onLogout
      )
    case .systemMonitor:
      if snapshot.user.isSuperuser {
        NativeDashboardPage(
          session: session,
          snapshot: snapshot,
          currentLanguage: currentLanguage,
          scheduleCoordinator: dashboardScheduleCoordinator,
          presentation: .systemMonitor,
          onNavigate: { next in
            if selectedTab != .mine {
              selectedTab = .mine
              minePath = [.systemMonitor, next]
            } else if minePath.last != next {
              minePath.append(next)
            }
          }
        )
      }
    case .membersAndAuth(let tab):
      NativeMembersAndAuthPage(
        session: session,
        isSuperuser: snapshot.user.isSuperuser,
        currentLanguage: currentLanguage,
        initialTab: tab
      )
    case .systemModule(let domain):
      NativeSystemModulesPage(session: session, initialDomain: domain)
    case .diagnostics(let tool):
      if snapshot.user.isSuperuser {
        NativeDiagnosticsToolsPage(session: session, initialTool: tool)
      }
    case .users:
      NativeMembersAndAuthPage(
        session: session,
        isSuperuser: snapshot.user.isSuperuser,
        currentLanguage: currentLanguage,
        initialTab: .members
      )
    case .pluginMarket:
      NativePluginMarketPage(session: session)
    case .appearance:
      NativeAppearanceSettingsPage()
    case .channelAuth:
      NativeMembersAndAuthPage(
        session: session,
        isSuperuser: snapshot.user.isSuperuser,
        currentLanguage: currentLanguage,
        initialTab: .channelAuth
      )
    case .subscribeSearchSettings:
      NativeSubscribeSearchSettingsPage(session: session)
    case .mediaSourceSettings:
      NativeMediaSourceSettingsPage(session: session)
    case .downloadersManage:
      NativeDownloadersManagePage(session: session)
    case .mediaServersManage:
      NativeMediaServersManagePage(session: session)
    case .playbackSettings:
      if canLibrary { NativePlaybackPreferencesPage(session: session) }
    }
  }

  /// 在「我的 → 设置中心」导航栈下打开专项设置子页面。
  private func openSettingsDestination(_ destination: NativeWorkspaceDestination) {
    selectedTab = .mine
    minePath = [.settingsHub, destination]
  }

  /// 判断目标路由是否需要在宿主根控制器上弹出模态面板。
  private static func requiresRootSheetPresentation(_ target: AppDeepLink) -> Bool {
    switch target {
    case .messages, .agent:
      true
    default:
      false
    }
  }

  /// 查找当前前台窗口中仍挂载着模态控制器的根视图控制器，避免新模态弹出被 UIKit 拒绝丢弃。
  private static func activeRootViewControllerWithPresentedModal(
    dismissAllForSheetTarget: Bool
  ) -> UIViewController? {
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows where !window.isHidden {
        guard let rootVC = window.rootViewController,
          let presented = rootVC.presentedViewController
        else { continue }
        if !dismissAllForSheetTarget,
          let player = presented as? MediaPlaybackViewController,
          !player.isSessionBound
        {
          continue
        }
        return rootVC
      }
    }
    return nil
  }

  /// 若顶层已打开子页面弹窗（如推送设置页、订阅编辑页等），先无动画收起待窗口空闲后再执行目标路由；无弹窗时零延迟同步执行。
  private func runAfterModalDismissal(
    for target: AppDeepLink,
    action: @escaping @MainActor () -> Void
  ) {
    let needsSheet = Self.requiresRootSheetPresentation(target)
    guard
      let rootVC = Self.activeRootViewControllerWithPresentedModal(
        dismissAllForSheetTarget: needsSheet)
    else {
      action()
      return
    }
    if let presented = rootVC.presentedViewController, !presented.isBeingDismissed {
      rootVC.dismiss(animated: false) {
        Task { @MainActor in
          await waitUntilRootModalCleared(dismissAllForSheetTarget: needsSheet, attemptsLeft: 15)
          action()
        }
      }
    } else {
      Task { @MainActor in
        await waitUntilRootModalCleared(dismissAllForSheetTarget: needsSheet, attemptsLeft: 15)
        action()
      }
    }
  }

  /// 等待根控制器上正在退场的 UIKit 模态完全释放。
  private func waitUntilRootModalCleared(
    dismissAllForSheetTarget: Bool,
    attemptsLeft: Int
  ) async {
    var remaining = attemptsLeft
    while remaining > 0 {
      guard
        let rootVC = Self.activeRootViewControllerWithPresentedModal(
          dismissAllForSheetTarget: dismissAllForSheetTarget)
      else { return }
      if let presented = rootVC.presentedViewController, !presented.isBeingDismissed {
        rootVC.dismiss(animated: false)
      }
      remaining -= 1
      try? await Task.sleep(for: .milliseconds(25))
    }
  }

  /// 消费来自 APNs 通知、桌面小组件、主屏幕快捷方式与 `moviepilot://` 联动链接的受限路由意图，严格遵循当前账号权限门禁。
  private func consumeSystemRouteIfNeeded() {
    guard let target = routeHub.consumeTarget() else { return }
    if target != .discover {
      launchSplashTimedOut = true
    }
    if target == .messages {
      NativePageDataCache.shared.remove("messages|list", session: session)
      if showsMessagesSheet {
        NativeMediaPlaybackLauncher.shared.dismissFullScreenPlayerIfNeeded(animated: false)
        for scene in UIApplication.shared.connectedScenes {
          guard let windowScene = scene as? UIWindowScene else { continue }
          for window in windowScene.windows where !window.isHidden {
            if let messagesSheetVC = window.rootViewController?.presentedViewController,
              messagesSheetVC.presentedViewController != nil
            {
              messagesSheetVC.dismiss(animated: false)
            }
          }
        }
        return
      }
    }
    showsMessagesSheet = false
    showsAgentSheet = false
    showsModuleSheet = false
    switch target {
    case .playMediaServerItem, .playStorageFile, .playExternalURL, .playLocalFile:
      break
    default:
      NativeMediaPlaybackLauncher.shared.dismissFullScreenPlayerIfNeeded(animated: false)
    }
    runAfterModalDismissal(for: target) {
      if !policyStore.hasLoadedOnce {
        Task { @MainActor in
          _ = await policyStore.ensureLoaded()
          applySystemRouteTarget(target)
        }
      } else {
        applySystemRouteTarget(target)
      }
    }
  }

  /// 识别全局音乐开关约束的工作台页面与分类订阅。
  private static func isMusicDestination(_ destination: NativeWorkspaceDestination) -> Bool {
    switch destination {
    case .music, .explore(.music), .subscriptionsFiltered(.music): true
    default: false
    }
  }

  /// 判断某项工作台路由是否受后端 `APP_RESOURCE_SEARCH_ENABLE` 开关门控。
  private static func isResourceSearchGated(_ destination: NativeWorkspaceDestination) -> Bool {
    switch destination {
    case .resources, .resourcesQuery, .sites, .downloads, .subscribeSearchSettings,
      .mediaSourceSettings, .downloadersManage, .systemModule(.siteScope):
      true
    default:
      false
    }
  }

  /// 后端关闭 APP 资源搜索后，立即清理各导航栈和侧栏中已打开的受控页面。
  private func purgeResourceSearchGatedRoutes() {
    minePath.removeAll { Self.isResourceSearchGated($0) }
    subscriptionsPath.removeAll { Self.isResourceSearchGated($0) }
    discoverPath.removeAll { item in
      if case .workspace(let dest) = item {
        return Self.isResourceSearchGated(dest)
      }
      return false
    }
    if case .sidebarWorkspace(let dest) = selectedTab, Self.isResourceSearchGated(dest) {
      selectedTab = .mine
    }
  }

  /// 在窗口无遮挡模态后应用具体的原生标签、导航栈或模态路由。
  private func applySystemRouteTarget(_ target: AppDeepLink) {
    switch target {
    case .discover:
      guard canDiscover else {
        routeHub.postBanner(t("当前账号没有访问发现页的权限。"))
        return
      }
      discoverPath = []
      selectedTab = .discover

    case .explore(let rawSource):
      guard canDiscover else {
        routeHub.postBanner(t("当前账号没有访问探索页的权限。"))
        return
      }
      let source = rawSource.flatMap(NativeExploreSourceKind.init(rawValue:)) ?? .tmdbMovies
      guard policyStore.isMusicEnabled || source != .music else { return }
      selectedTab = .discover
      discoverPath = [.explore(source)]

    case .dashboard:
      minePath = []
      selectedTab = .mine

    case .settings:
      selectedTab = .mine
      minePath = [.settingsHub]

    case .search(let query, let kind):
      guard canSearchTab else {
        routeHub.postBanner(t("当前账号没有访问搜索页的权限。"))
        return
      }
      searchPath = []
      pendingSearchQuery = query
      pendingSearchKind = !policyStore.isMusicEnabled && kind == "music" ? nil : kind
      selectedTab = .search

    case .mediaDetail(let source, let mediaID, let mediaType):
      guard canDiscover else {
        routeHub.postBanner(t("当前账号没有访问影视详情的权限。"))
        return
      }
      selectedTab = .discover
      discoverPath = [
        .media(NativeMediaIdentity(source: source, mediaID: mediaID, type: mediaType))
      ]

    case .subscriptions(let category):
      guard canSubscribe else {
        routeHub.postBanner(t("当前账号没有访问订阅中心的权限。"))
        return
      }
      let filter: NativeSubscriptionsPage.Filter =
        switch category {
        case "movie": .movie
        case "tv": .tv
        case "music": .music
        default: .all
        }
      pendingSubscriptionFilter = filter
      subscriptionsPath = []
      selectedTab = .subscriptions

    case .subscribeCommunity:
      guard snapshot.user.allows(.init(category: .subscribe, feature: "subscribe.share")) else {
        routeHub.postBanner(t("当前账号没有访问订阅分享的权限。"))
        return
      }
      selectedTab = .subscriptions
      subscriptionsPath = [.subscribeCommunity]

    case .calendar:
      guard canCalendar else {
        routeHub.postBanner(t("当前账号没有访问订阅日历的权限。"))
        return
      }
      selectedTab = .subscriptions
      subscriptionsPath = [.calendar]

    case .resources(let keyword, _):
      guard policyStore.isResourceSearchEnabled else {
        routeHub.postBanner(t("当前服务器已关闭 APP 资源搜索功能。"))
        return
      }
      guard canSearchResources else {
        routeHub.postBanner(t("当前账号没有搜索站点资源的权限。"))
        return
      }
      selectedTab = .mine
      if keyword == nil {
        minePath = [.resources]
      } else {
        minePath = [.resourcesQuery(keyword: keyword)]
      }

    case .downloads:
      guard policyStore.isResourceSearchEnabled else {
        routeHub.postBanner(t("当前服务器已关闭 APP 资源搜索功能。"))
        return
      }
      guard canManageDownloads else {
        routeHub.postBanner(t("当前账号没有访问下载管理的权限。"))
        return
      }
      selectedTab = .mine
      minePath = [.downloads]

    case .files(let storage, let path):
      guard canManageDownloads else {
        routeHub.postBanner(t("当前账号没有访问文件管理的权限。"))
        return
      }
      selectedTab = .mine
      if storage == nil && path == nil {
        minePath = [.files]
      } else {
        minePath = [.filesTarget(storage: storage, path: path)]
      }

    case .history(let search):
      guard canManageDownloads else {
        routeHub.postBanner(t("当前账号没有访问整理历史的权限。"))
        return
      }
      selectedTab = .mine
      if let search, !search.isEmpty {
        minePath = [.historyQuery(search)]
      } else {
        minePath = [.history]
      }

    case .workflows:
      guard canManageDownloads else {
        routeHub.postBanner(t("当前账号没有访问工作流的权限。"))
        return
      }
      selectedTab = .mine
      minePath = [.workflows]

    case .sites:
      guard policyStore.isResourceSearchEnabled else {
        routeHub.postBanner(t("当前服务器已关闭 APP 资源搜索功能。"))
        return
      }
      guard snapshot.user.allows(siteManagement) else {
        routeHub.postBanner(t("当前账号没有访问站点管理的权限。"))
        return
      }
      selectedTab = .mine
      minePath = [.sites]

    case .messages:
      showsMessagesSheet = true

    case .plugins:
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问插件中心。"))
        return
      }
      selectedTab = .mine
      minePath = [.pluginMarket]

    case .pluginDetail(let pluginID, let surface):
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问插件中心。"))
        return
      }
      deepLinkPluginTarget = DeepLinkPluginTarget(pluginID: pluginID, surface: surface)

    case .agent(let prompt):
      guard snapshot.user.allows(.init(category: .agent)), petStore.isAgentEnabled else {
        routeHub.postBanner(t("服务端未启用智能助手。"))
        return
      }
      pendingAgentPrompt = prompt ?? ""
      showsAgentSheet = true

    case .music:
      guard canDiscover && policyStore.isMusicEnabled else {
        routeHub.postBanner(t("当前账号没有访问音乐中心的权限。"))
        return
      }
      selectedTab = .discover
      discoverPath = [.workspace(.music)]

    case .shortcuts:
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问系统诊断工具。"))
        return
      }
      selectedTab = .mine
      minePath = [.systemMonitor]

    case .users:
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问用户管理。"))
        return
      }
      selectedTab = .mine
      minePath = [.membersAndAuth(.members)]

    case .appearance:
      openSettingsDestination(.appearance)

    case .systemSettings:
      selectedTab = .mine
      minePath = [.settingsHub]

    case .systemModule(let rawDomain):
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问系统模块设置。"))
        return
      }
      guard let domain = Self.systemModuleDomain(for: rawDomain) else { return }
      switch domain {
      case .siteScope, .rules:
        if domain == .siteScope, !policyStore.isResourceSearchEnabled {
          routeHub.postBanner(t("当前服务器已关闭 APP 资源搜索功能。"))
          return
        }
        openSettingsDestination(.subscribeSearchSettings)
      case .nettest:
        selectedTab = .mine
        minePath = [.systemMonitor, .diagnostics(.nettest)]
      default:
        openSettingsDestination(.systemModule(domain))
      }

    case .diagnostics(let rawTool):
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问系统诊断工具。"))
        return
      }
      guard let tool = Self.diagnosticsTool(for: rawTool) else { return }
      selectedTab = .mine
      if tool == .words || tool == .ruleTest {
        minePath = [.diagnostics(tool)]
      } else {
        minePath = [.systemMonitor, .diagnostics(tool)]
      }

    case .channelAuth:
      selectedTab = .mine
      minePath = [.membersAndAuth(.channelAuth)]

    case .subscribeSearchSettings:
      guard policyStore.isResourceSearchEnabled else {
        routeHub.postBanner(t("当前服务器已关闭 APP 资源搜索功能。"))
        return
      }
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问订阅与搜索设置。"))
        return
      }
      openSettingsDestination(.subscribeSearchSettings)

    case .mediaSourceSettings:
      guard policyStore.isResourceSearchEnabled else {
        routeHub.postBanner(t("当前服务器已关闭 APP 资源搜索功能。"))
        return
      }
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问媒体源设置。"))
        return
      }
      openSettingsDestination(.mediaSourceSettings)

    case .downloadersManage:
      guard policyStore.isResourceSearchEnabled else {
        routeHub.postBanner(t("当前服务器已关闭 APP 资源搜索功能。"))
        return
      }
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问下载器管理。"))
        return
      }
      openSettingsDestination(.downloadersManage)

    case .mediaServersManage:
      guard snapshot.user.isSuperuser else {
        routeHub.postBanner(t("仅管理员可访问媒体服务器管理。"))
        return
      }
      openSettingsDestination(.mediaServersManage)

    case .playbackSettings:
      guard canLibrary else { return }
      openSettingsDestination(.playbackSettings)

    case .playMediaServerItem(let itemID, let server, let title):
      guard canLibrary else {
        routeHub.postBanner(t("当前账号没有播放媒体库条目的权限。"))
        return
      }
      Task {
        if let err = await NativeMediaPlaybackLauncher.shared.playMediaServerItem(
          session: session, itemID: itemID, server: server, title: title ?? "")
        {
          routeHub.postBanner(err)
        }
      }

    case .playStorageFile(let storage, let path, let fileName):
      guard canLibrary && canManageDownloads else {
        routeHub.postBanner(t("当前账号没有播放存储文件的权限。"))
        return
      }
      let resolvedName =
        fileName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        ? fileName!
        : (path as NSString).lastPathComponent
      Task {
        if let err = await NativeMediaPlaybackLauncher.shared.playStorageFile(
          session: session, storage: storage, path: path, fileName: resolvedName)
        {
          routeHub.postBanner(err)
        }
      }

    case .playExternalURL(let url, let title, let kind):
      NativeMediaPlaybackLauncher.shared.enqueueOrPlayExternalURL(
        url: url, title: title, kind: kind)

    case .playLocalFile:
      break
    }
  }

  /// 将深度链接系统模块标识映射为原生设置模块枚举。
  private static func systemModuleDomain(for raw: String) -> NativeSystemModulesPage.Domain? {
    switch raw {
    case "site_scope": .siteScope
    case "directories": .directories
    case "services": .services
    case "notifications": .notifications
    case "rules": .rules
    case "nettest": .nettest
    default: nil
    }
  }

  /// 将深度链接诊断工具标识映射为原生工具枚举。
  private static func diagnosticsTool(for raw: String) -> NativeDiagnosticsToolsPage.Tool? {
    switch raw {
    case "health": .health
    case "nettest": .nettest
    case "rule_test": .ruleTest
    case "words": .words
    case "live_log": .liveLog
    case "scheduler": .scheduler
    default: nil
    }
  }

  /// 最小化音乐悬浮迷你播放条：悬浮于底部导航栏上方，支持封面展示、实时进度线、播放/暂停、下一首、关闭与点按还原全屏播放页。
  private func floatingMiniMusicBar(_ state: NativeMiniMusicState) -> some View {
    let accent = appearance.accentColor
    return VStack {
      Spacer(minLength: 0)
      VStack(spacing: 0) {
        HStack(spacing: 11) {
          Group {
            if let artwork = state.artwork {
              Image(uiImage: artwork)
                .resizable()
                .scaledToFill()
            } else {
              ZStack {
                LinearGradient(
                  colors: [accent.opacity(0.68), accent.opacity(0.32)],
                  startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.white)
              }
            }
          }
          .frame(width: 40, height: 40)
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

          VStack(alignment: .leading, spacing: 2) {
            Text(state.title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
            if !state.subtitle.isEmpty {
              Text(state.subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          HStack(spacing: 2) {
            Button {
              playbackLauncher.toggleMinimizedPlayPause()
            } label: {
              Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isPlaying ? "暂停" : "播放")
            .accessibilityIdentifier("native-mini-music-playpause")

            if state.hasNext {
              Button {
                playbackLauncher.skipNextMinimizedTrack()
              } label: {
                Image(systemName: "forward.fill")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.primary.opacity(0.85))
                  .frame(minWidth: 44, minHeight: 44)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("下一首")
              .accessibilityIdentifier("native-mini-music-next")
            }

            Button {
              withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                playbackLauncher.stopMinimizedAudio()
              }
            } label: {
              Image(systemName: "xmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 8)
            .accessibilityLabel("关闭音乐播放")
            .accessibilityIdentifier("native-mini-music-close")
          }
          .padding(.vertical, -4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
          playbackLauncher.expandMinimizedAudio()
        }

        GeometryReader { bar in
          let width = max(bar.size.width * min(max(state.progress, 0), 1), 0)
          ZStack(alignment: .leading) {
            Rectangle().fill(.primary.opacity(0.08))
            Rectangle().fill(accent).frame(width: width)
          }
        }
        .frame(height: 2.2)
      }
      .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
      .modifier(NativeLiquidGlassPopoverSurface(cornerRadius: 18))
      .frame(maxWidth: 520)
      .padding(.horizontal, 14)
      .padding(.bottom, floatingMiniMusicBottomPadding)
      .animation(.spring(response: 0.30, dampingFraction: 0.86), value: currentTabHidesBottomBar)
    }
    .frame(maxWidth: .infinity)
    .accessibilityIdentifier("native-mini-music-bar")
  }

  /// 悬浮迷你音乐条距底边偏移：iPhone 隐藏底栏（如推入详情页）时回落至安全区上方 12pt，避免悬浮于半空。
  private var floatingMiniMusicBottomPadding: CGFloat {
    if usesDuoSideOperationBar { return 16 }
    if NativeDeviceLayout.isIPad { return 24 }
    if currentTabHidesBottomBar { return 12 }
    if verticalSizeClass == .compact { return 56 }
    return 86
  }

  /// 跨账号或失效小组件触发时展示顶部安全提示条（不自动切换实例或账号）。
  private func systemBannerOverlay(_ message: String) -> some View {
    VStack {
      CinematicPanel(padding: 12) {
        HStack(spacing: 10) {
          Image(systemName: "info.circle.fill")
            .foregroundStyle(NativeTheme.brand)
          Text(message)
            .font(.caption.weight(.medium))
            .foregroundStyle(.primary.opacity(0.92))
            .frame(maxWidth: .infinity, alignment: .leading)
          Button {
            routeHub.bannerMessage = nil
          } label: {
            Image(systemName: "xmark")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.primary.opacity(0.70))
              .frame(width: 28, height: 28)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("关闭提示")
        }
      }
      .padding(.horizontal, CinematicStyle.margin)
      .padding(.top, 12)
      Spacer()
    }
    .transition(.move(edge: .top).combined(with: .opacity))
    .accessibilityIdentifier("native-system-route-banner")
  }

  /// 当前是否处于普通 iPhone 横屏紧凑高度形态（底部标签栏压缩、垂直可用高度约 354–393pt）。
  private var isCompactPhoneLandscape: Bool {
    verticalSizeClass == .compact && !NativeDeviceLayout.isIPad && !usesDuoSideOperationBar
  }

  /// 从 MoviePilot 发现、推荐与媒体服务器端点渐进读取真实海报与进度：
  /// 第一波核心发现数据到位后立即呈现首屏并解除启动屏遮罩，媒体服务器货架与次级推荐栏随后并发异步补齐。
  private func loadDiscovery(forceRefresh: Bool = false) async {
    guard !Task.isCancelled else { return }
    if !forceRefresh && hasLoadedDiscoveryOnce && !discovery.rails.isEmpty {
      _ = await policyStore.ensureLoaded()
      return
    }
    if forceRefresh {
      session.resetDirectImageHostCircuitBreaker()
    }
    let generation = UUID()
    discoveryGeneration = generation
    enrichedHeroIDs = []
    inFlightHeroIDs = []
    let showLoading = discovery.rails.isEmpty && discovery.featuredItems.isEmpty
    if showLoading {
      discovery = NativeDiscoverContent(
        featuredItems: discovery.featuredItems, rails: discovery.rails,
        continueWatching: discovery.continueWatching, providers: discovery.providers,
        categories: discovery.categories,
        moduleOrder: discoverModules.filter(\.enabled).map(\.id),
        isLoading: true, loadFailed: discovery.loadFailed
      )
    }

    // 第一波完全并发：策略、全局图片配置、发现模块布局与公网推荐榜单同时发出（不再阻塞于媒体服务器接口）。
    async let policyTask = policyStore.ensureLoaded()
    async let imageSettingsTask = NativeGlobalImageSettingsStore.shared.ensureLoaded(
      using: session, force: forceRefresh)
    async let modulesTask = try? requestDiscoverModules()
    async let extraSourcesTask = requestRecommendSources()
    async let moviesTask = try? requestDiscoverMedia("tmdb_movies", page: 1)
    async let tvTask = try? requestDiscoverMedia("tmdb_tvs", page: 1)
    async let trendingTask = try? requestRecommendMedia("tmdb_trending", page: 1)

    let (
      _, _, loadedModules, loadedExtraSources, movies, television, trending
    ) = await (
      policyTask, imageSettingsTask, modulesTask, extraSourcesTask,
      moviesTask, tvTask, trendingTask
    )
    guard !Task.isCancelled, discoveryGeneration == generation else { return }

    extraRecommendSources = loadedExtraSources
    let resolvedModules = NativeDiscoverModuleItem.merged(
      saved: loadedModules ?? discoverModules,
      extraSources: loadedExtraSources, musicEnabled: policyStore.isMusicEnabled
    )
    discoverModules = resolvedModules
    let enabledSet = Set(resolvedModules.filter(\.enabled).map(\.id))

    var coreRails: [NativeDiscoverRail] = []
    var identities: [String: NativeMediaIdentity] = [:]
    let projectedMovies = movies.map {
      projectPage($0, fallbackType: "电影", identities: &identities)
    }
    let projectedTVs = television.map {
      projectPage($0, fallbackType: "电视剧", identities: &identities)
    }
    if let projectedMovies {
      coreRails.append(
        NativeDiscoverRail(
          id: "movies", title: "热门电影",
          items: projectedMovies,
          hasMore: !projectedMovies.isEmpty))
    }
    if let projectedTVs {
      coreRails.append(
        NativeDiscoverRail(
          id: "television", title: "热门剧集",
          items: projectedTVs,
          hasMore: !projectedTVs.isEmpty))
    }
    if let trending, !trending.isEmpty {
      coreRails.append(
        NativeDiscoverRail(
          id: "trending", title: "本周趋势",
          items: projectPage(trending, fallbackType: "电影", identities: &identities),
          hasMore: true, style: .backdrop))
    }

    let exploreCategories: [NativeDiscoverCategory] = [
      NativeDiscoverCategory(
        id: NativeExploreSourceKind.tmdbMovies.rawValue, title: "TheMovieDB 电影",
        posterReference: projectedMovies?.first?.posterReference),
      NativeDiscoverCategory(
        id: NativeExploreSourceKind.tmdbTVs.rawValue, title: "TheMovieDB 剧集",
        posterReference: projectedTVs?.first?.posterReference),
      NativeDiscoverCategory(
        id: NativeExploreSourceKind.doubanMovies.rawValue, title: "豆瓣电影",
        posterReference: projectedMovies?.dropFirst().first?.posterReference),
      NativeDiscoverCategory(
        id: NativeExploreSourceKind.doubanTVs.rawValue, title: "豆瓣剧集",
        posterReference: projectedTVs?.dropFirst().first?.posterReference),
      NativeDiscoverCategory(
        id: NativeExploreSourceKind.bangumi.rawValue, title: "Bangumi 番剧",
        posterReference: projectedTVs?.dropFirst(2).first?.posterReference),
      NativeDiscoverCategory(
        id: NativeExploreSourceKind.music.rawValue, title: "音乐探索",
        posterReference: projectedMovies?.dropFirst(2).first?.posterReference),
    ].filter { policyStore.isMusicEnabled || $0.id != NativeExploreSourceKind.music.rawValue }

    let heroPool: [(NativeDiscoverAPIItem, String)] =
      (trending?.isEmpty == false
        ? (trending ?? []).prefix(6).map { ($0, $0.type ?? "电影") }
        : (movies ?? []).prefix(4).map { ($0, "电影") }
          + (television ?? []).prefix(2).map { ($0, "电视剧") })
    var featuredSeen: Set<String> = []
    let featuredItems: [NativeDiscoverFeature] = heroPool.compactMap { item, fallback in
      guard let media = project(item, fallbackType: fallback),
        featuredSeen.insert(media.id).inserted
      else { return nil }
      if let identity = media.identity { identities[media.id] = identity }
      let genreText = item.genreNames.prefix(3).joined(separator: " ")
      let dateText = item.releaseDate?.isEmpty == false ? item.releaseDate : media.year
      let subtitle = [
        genreText.isEmpty ? media.identity?.type : genreText,
        dateText,
      ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
      let seedRatings = NativeMediaRatingsStore.seedBadges(
        source: item.mediaSource ?? media.identity?.source ?? "themoviedb",
        voteAverage: item.voteAverage
      )
      return NativeDiscoverFeature(
        id: media.id,
        title: media.title,
        subtitle: subtitle,
        synopsis: item.overview ?? "",
        rating: item.voteAverage.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil },
        ratings: seedRatings,
        backdropReference: item.backdropPath ?? item.posterPath,
        logoReference: item.logoPath,
        logoLanguage: item.logoLanguage,
        originalLanguage: item.originalLanguage
      )
    }

    // 首波发现结果即刻交付，立即结束 Launch Splash 阻塞；媒体服务器货架完全由独立「片库」标签管理。
    loadingRailIDs = []
    mediaIdentities = identities
    discovery = NativeDiscoverContent(
      featuredItems: featuredItems,
      rails: coreRails,
      continueWatching: [],
      providers: [],
      categories: exploreCategories,
      moduleOrder: resolvedModules.filter(\.enabled).map(\.id),
      loadFailed: movies == nil || television == nil
    )
    hasLoadedDiscoveryOnce = true

    let enabledPluginSources: [(NativeDiscoverModuleID, RecommendSource)] =
      loadedExtraSources.filter {
        policyStore.isMusicEnabled || !["音乐", "music"].contains($0.type.lowercased())
      }
      .compactMap { src in
        let modID = NativeDiscoverModuleID.pluginRecommend(src.apiPath)
        return enabledSet.contains(modID) ? (modID, src) : nil
      }

    // 第二波：次级豆瓣/音乐/插件扩展推荐轨道异步回填。
    Task {
      await loadSecondaryDiscoveryWave(
        generation: generation,
        enabledSet: enabledSet,
        enabledPluginSources: enabledPluginSources
      )
    }

    // 仅延迟补拉当前可见首屏 Hero（索引 0），其余轮播页在用户滑动或轮换时按需补拉，消除启动期 18–24 次请求风暴。
    Task {
      await NativeMediaLanguageStore.shared.refresh(using: session, force: forceRefresh)
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled, discoveryGeneration == generation else { return }
      await enrichFeaturedHero(at: 0, generation: generation)
    }
  }

  /// 加载独立「片库」影院主页数据：并发拉取继续观看、媒体库分库、各分库最新入库（支持兜底聚合最新）及我的收藏。
  private func loadLibraryHome(forceRefresh: Bool = false) async {
    guard canLibrary, !Task.isCancelled else { return }
    if !forceRefresh && hasLoadedLibraryOnce
      && (!libraryHome.providers.isEmpty || !libraryHome.continueWatching.isEmpty
        || libraryHome.fallbackLatestRail != nil)
    {
      _ = await policyStore.ensureLoaded()
      return
    }
    let generation = UUID()
    libraryGeneration = generation
    let isEmpty =
      libraryHome.providers.isEmpty && libraryHome.continueWatching.isEmpty
      && libraryHome.libraryLatestShelves.isEmpty && libraryHome.fallbackLatestRail == nil
      && libraryHome.favoritesRail == nil
    if isEmpty {
      libraryHome = NativeLibraryHomeContent(isLoading: true)
    }

    async let policyTask = policyStore.ensureLoaded()
    async let clientsTask = requestMediaServerClientsCached(forceRefresh: forceRefresh)
    async let bindingsTask =
      (try? await MediaServerAccountBindingClient.listBindings(
        session: session, forceRefresh: forceRefresh)) ?? []
    async let favoritesTask: [NativeMediaServerPlayItem]? =
      try? await requestMediaServerFavorites(count: 20, page: 1)

    let (_, clients, bindings) = await (policyTask, clientsTask, bindingsTask)
    guard !Task.isCancelled, libraryGeneration == generation else { return }

    let boundServerNames = Set(bindings.filter(\.bound).map(\.server))
    let orderedClients: [NativeMediaServerClient] = (clients ?? [])
      .filter { policyStore.isMusicEnabled || $0.type?.lowercased() != "navidrome" }
      .enumerated()
      .sorted { lhs, rhs in
        let lhsBound = lhs.element.name.map { boundServerNames.contains($0) } ?? false
        let rhsBound = rhs.element.name.map { boundServerNames.contains($0) } ?? false
        if lhsBound != rhsBound { return lhsBound }
        return lhs.offset < rhs.offset
      }
      .map(\.element)
    let serverOptions: [NativeLibraryServerOption] = orderedClients.compactMap { client in
      guard let name = client.name, !name.isEmpty else { return nil }
      return NativeLibraryServerOption(name: name, type: client.type)
    }
    let sources = serverOptions.map(\.name)
    let storedServer =
      selectedLibraryServer.isEmpty
      ? (UserDefaults.standard.string(forKey: libraryServerPreferenceKey) ?? "")
      : selectedLibraryServer
    let activeServer =
      sources.contains(storedServer) ? storedServer : (sources.first ?? "")
    selectedLibraryServer = activeServer
    let primaryServer = activeServer.isEmpty ? (sources.first ?? "") : activeServer
    latestServerName = sources.first
    latestServers = sources

    var continueWatching: [NativeDiscoverProgress] = []
    var providers: [NativeDiscoverProvider] = []
    var fallbackLatestRail: NativeDiscoverRail?
    var libraryLatestShelves: [NativeLibraryLatestShelf] = []

    if !sources.isEmpty {
      async let allPlayingTask: [(String, [NativeMediaServerPlayItem])] =
        withTaskGroup(of: (Int, String, [NativeMediaServerPlayItem]).self) { group in
          for (index, client) in orderedClients.enumerated() {
            guard let clientName = client.name, !clientName.isEmpty else { continue }
            group.addTask {
              let rows = (try? await self.requestMediaServerPlaying(server: clientName)) ?? []
              return (index, clientName, rows)
            }
          }
          var collected: [(Int, String, [NativeMediaServerPlayItem])] = []
          for await entry in group { collected.append(entry) }
          return collected.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        }
      async let latestTask = requestLatestPage(servers: sources, page: 1)
      async let allLibrariesTask: [(String, String?, [NativeMediaServerLibrary])] =
        withTaskGroup(of: (Int, String, String?, [NativeMediaServerLibrary]).self) { group in
          for (index, client) in orderedClients.enumerated() {
            guard let clientName = client.name, !clientName.isEmpty else { continue }
            let clientType = client.type
            group.addTask {
              let rows = (try? await self.requestMediaServerLibraries(server: clientName)) ?? []
              return (index, clientName, clientType, rows)
            }
          }
          var collected: [(Int, String, String?, [NativeMediaServerLibrary])] = []
          for await entry in group { collected.append(entry) }
          return collected.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2, $0.3) }
        }

      let (playingByServer, latestRows, librariesByServer) = await (
        allPlayingTask, latestTask, allLibrariesTask
      )
      guard !Task.isCancelled, libraryGeneration == generation else { return }

      var seenPlayingKeys: Set<String> = []
      for (clientName, rows) in playingByServer {
        for row in rows {
          guard policyStore.policy.allowsMediaType(row.type),
            let progress = row.continueWatching(on: clientName)
          else { continue }
          if seenPlayingKeys.insert(progress.id).inserted {
            continueWatching.append(progress)
          }
        }
      }

      if !latestRows.items.isEmpty {
        fallbackLatestRail = NativeDiscoverRail(
          id: "latest", title: "最新入库", items: latestRows.items, hasMore: latestRows.hasMore)
      }

      var seenProviderKeys: Set<String> = []
      for (clientName, clientType, rows) in librariesByServer {
        for row in rows {
          guard
            let provider = projectLibraryProvider(
              row, server: clientName, defaultServerType: clientType)
          else { continue }
          let key = "\(provider.server ?? clientName)|\(provider.itemID ?? provider.id)"
          if seenProviderKeys.insert(key).inserted {
            providers.append(provider)
          }
        }
      }

      // 首次冷启动先展示继续观看 + 我的媒体库 + 兜底最新入库，随后回填各分库最新入库；
      // 主动下拉刷新时等待最新入库分库全部返回后再整体提交，避免先回写旧未看集数缓存或被刷新手势中途取消。
      let initialFavorites = (await favoritesTask ?? []).compactMap {
        projectLatestItem($0, server: $0.server ?? primaryServer, idPrefix: "favorite")
      }
      let initialFavoritesRail =
        initialFavorites.isEmpty
        ? nil
        : NativeDiscoverRail(
          id: "favorites", title: "我的收藏", items: initialFavorites,
          hasMore: initialFavorites.count >= 20)

      if !forceRefresh {
        libraryHome = NativeLibraryHomeContent(
          servers: serverOptions,
          continueWatching: continueWatching,
          providers: providers,
          libraryLatestShelves: libraryShelvesByServer[activeServer] ?? [],
          fallbackLatestRail: fallbackLatestRail,
          favoritesRail: initialFavoritesRail,
          isLoading: false,
          loadFailed: false
        )
        hasLoadedLibraryOnce = true
      }

      // 按当前选中服务器拆行拉取最新入库（最多前 4 个分库并发请求，避免过多请求风暴）。
      let shelfTargets = Array(
        providers.filter { activeServer.isEmpty || $0.server == activeServer }.prefix(4)
      )
      libraryLatestShelves = await fetchPerLibraryLatestShelves(shelfTargets)
      guard !Task.isCancelled, libraryGeneration == generation else { return }
      if forceRefresh {
        libraryShelvesByServer = [activeServer: libraryLatestShelves]
      } else {
        libraryShelvesByServer[activeServer] = libraryLatestShelves
      }

      libraryHome = NativeLibraryHomeContent(
        servers: serverOptions,
        continueWatching: continueWatching,
        providers: providers,
        libraryLatestShelves: libraryLatestShelves,
        fallbackLatestRail: fallbackLatestRail,
        favoritesRail: initialFavoritesRail,
        isLoading: false,
        loadFailed: false
      )
      hasLoadedLibraryOnce = true
      return
    }

    let favoriteRows = await favoritesTask
    guard !Task.isCancelled, libraryGeneration == generation else { return }
    let favoriteItems = (favoriteRows ?? []).compactMap {
      projectLatestItem($0, server: $0.server ?? primaryServer, idPrefix: "favorite")
    }
    let favoritesRail =
      favoriteItems.isEmpty
      ? nil
      : NativeDiscoverRail(
        id: "favorites", title: "我的收藏", items: favoriteItems,
        hasMore: (favoriteRows?.count ?? 0) >= 20)
    libraryHome = NativeLibraryHomeContent(
      servers: serverOptions,
      continueWatching: [],
      providers: [],
      libraryLatestShelves: [],
      fallbackLatestRail: nil,
      favoritesRail: favoritesRail,
      isLoading: false,
      loadFailed: clients == nil
    )
    hasLoadedLibraryOnce = true
  }

  /// 按实例与账号隔离片库页当前选中的媒体服务器偏好键。
  private var libraryServerPreferenceKey: String {
    "moviepilot.library.home.server.\(session.scope.instanceID).\(session.scope.userID)"
  }

  /// 切换片库顶栏选中的媒体服务器（含本地媒体库），并按该服务器补拉各分库最新入库轨道。
  private func switchLibraryHomeServer(_ server: String) {
    guard server != selectedLibraryServer else { return }
    selectedLibraryServer = server
    UserDefaults.standard.set(server, forKey: libraryServerPreferenceKey)
    let cachedShelves = libraryShelvesByServer[server] ?? []
    libraryHome = NativeLibraryHomeContent(
      servers: libraryHome.servers,
      continueWatching: libraryHome.continueWatching,
      providers: libraryHome.providers,
      libraryLatestShelves: cachedShelves,
      fallbackLatestRail: libraryHome.fallbackLatestRail,
      favoritesRail: libraryHome.favoritesRail,
      isLoading: false,
      loadFailed: libraryHome.loadFailed
    )
    let shelfTargets = Array(libraryHome.providers.filter { $0.server == server }.prefix(4))
    let shelfGen = UUID()
    libraryShelfGeneration = shelfGen
    guard !shelfTargets.isEmpty else {
      libraryShelvesByServer[server] = []
      return
    }
    Task {
      let fetched = await fetchPerLibraryLatestShelves(shelfTargets)
      guard !Task.isCancelled, libraryShelfGeneration == shelfGen else { return }
      libraryShelvesByServer[server] = fetched
      if selectedLibraryServer == server {
        libraryHome = NativeLibraryHomeContent(
          servers: libraryHome.servers,
          continueWatching: libraryHome.continueWatching,
          providers: libraryHome.providers,
          libraryLatestShelves: fetched,
          fallbackLatestRail: libraryHome.fallbackLatestRail,
          favoritesRail: libraryHome.favoritesRail,
          isLoading: false,
          loadFailed: libraryHome.loadFailed
        )
      }
    }
  }

  /// 并发为每个精选媒体分库请求最新入库条目（`GET /api/v1/mediaserver/browse?sort_by=date_created&sort_order=desc`）。
  private func fetchPerLibraryLatestShelves(
    _ providers: [NativeDiscoverProvider]
  ) async -> [NativeLibraryLatestShelf] {
    guard !providers.isEmpty else { return [] }
    return await withTaskGroup(of: (Int, NativeLibraryLatestShelf?).self) { group in
      for (index, provider) in providers.enumerated() {
        guard let server = provider.server, !server.isEmpty else { continue }
        group.addTask {
          let shelf = await self.requestLibraryLatestShelf(provider: provider, server: server)
          return (index, shelf)
        }
      }
      var collected: [(Int, NativeLibraryLatestShelf)] = []
      for await (idx, shelf) in group {
        if let shelf { collected.append((idx, shelf)) }
      }
      return collected.sorted { $0.0 < $1.0 }.map(\.1)
    }
  }

  /// 请求单个媒体库按入库时间倒序的前 12 条条目，并映射为片库横向海报或音乐方卡轨道。
  private func requestLibraryLatestShelf(
    provider: NativeDiscoverProvider, server: String
  ) async -> NativeLibraryLatestShelf? {
    var query = [
      URLQueryItem(name: "server", value: server),
      URLQueryItem(name: "sort_by", value: MediaServerBrowseSort.dateCreated.rawValue),
      URLQueryItem(name: "sort_order", value: "desc"),
      URLQueryItem(
        name: "item_type",
        value: MediaServerItemKind.libraryBrowseItemType(for: provider.libraryType)
      ),
      URLQueryItem(name: "start_index", value: "0"),
      URLQueryItem(name: "limit", value: "12"),
    ]
    if let libraryID = provider.itemID, !libraryID.isEmpty {
      query.append(URLQueryItem(name: "library_id", value: libraryID))
    }
    guard let endpoint = try? APIEndpoint(path: ["mediaserver", "browse"], query: query),
      let page = try? await session.request(
        endpoint, as: MediaServerBrowsePageDTO.self, requiring: .init(category: .library)
      ).value
    else { return nil }

    let normalizedLibraryType =
      (provider.libraryType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let normalizedLibraryName =
      provider.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let isExplicitMusicType = [
      "音乐", "music", "audio", "musicalbum", "music_album", "musicvideos", "音频", "音乐专辑",
    ].contains(normalizedLibraryType)
    let isUntypedOrMixedLibrary =
      normalizedLibraryType.isEmpty
      || ["mixed", "未知", "unknown", "other", "folder"].contains(normalizedLibraryType)
    let looksLikeMusicName = [
      "音乐", "music", "无损", "歌曲", "唱片", "专辑", "flac", "hi-res", "hires", "audio", "ost",
    ].contains { normalizedLibraryName.contains($0) }
    let hasExplicitVideoItem = page.items.contains { row in
      row.kind == .movie || row.kind == .series || row.kind == .season || row.kind == .episode
    }
    let isMusicProvider =
      isExplicitMusicType
      || provider.serverType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        == "navidrome"
      || (isUntypedOrMixedLibrary && looksLikeMusicName && !hasExplicitVideoItem)
    let musicItemCount = page.items.filter { row in
      let rawItemType = row.itemType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      let rawMediaType = (row.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
      return row.kind.isMusic
        || [
          "musicalbum", "music_album", "album", "audio", "track", "song",
          "musicartist", "artist", "musicvideo", "playlist", "music", "音乐", "音频", "音乐专辑",
        ].contains(rawItemType)
        || ["音乐", "music", "audio", "音频", "音乐专辑"].contains(rawMediaType)
    }.count
    let isMusicItems = !page.items.isEmpty && musicItemCount * 2 >= page.items.count
    let isMusic = isMusicProvider || isMusicItems
    var seen = Set<String>()
    let items: [NativeDiscoverMedia] = page.items.compactMap { row in
      guard policyStore.policy.allowsMediaType(row.itemType) else { return nil }
      let srv = row.server?.isEmpty == false ? row.server! : server
      let uniqueID = "lib-latest|\(provider.id)|\(srv)|\(row.itemId)"
      guard seen.insert(uniqueID).inserted else { return nil }
      return NativeDiscoverMedia(
        id: uniqueID,
        title: row.title,
        year: row.yearText,
        detail: row.artist ?? row.subtitle,
        posterReference: row.poster ?? row.thumb ?? row.backdrop,
        backdropReference: row.backdrop ?? row.thumb,
        useCookies: row.useCookies ?? provider.useCookies,
        identity: nil,
        mediaServerItemID: row.itemId,
        mediaServerName: srv,
        mediaServerItemType: row.itemType,
        watchState: (isMusic || row.kind.isMusic) ? nil : row.watchState,
        isFavorited: row.favorite ?? false
      )
    }
    guard !items.isEmpty else { return nil }
    let rail = NativeDiscoverRail(
      id: "library_latest:\(provider.id)",
      title: provider.name,
      items: items,
      hasMore: false,
      style: isMusic ? .square : .poster
    )
    return NativeLibraryLatestShelf(id: provider.id, provider: provider, rail: rail)
  }

  /// 片库横向轨道分页续载（兜底最新入库与我的收藏）。
  private func loadMoreLibraryRail(_ railID: String) async {
    guard !loadingRailIDs.contains(railID) else { return }
    let targetRail: NativeDiscoverRail? =
      railID == "latest"
      ? libraryHome.fallbackLatestRail
      : (railID == "favorites" ? libraryHome.favoritesRail : nil)
    guard let old = targetRail, old.hasMore else { return }
    let generation = libraryGeneration
    loadingRailIDs.insert(railID)
    defer { loadingRailIDs.remove(railID) }
    do {
      let result = try await loadRailPage(railID, page: old.nextPage)
      guard !Task.isCancelled, libraryGeneration == generation else { return }
      let updated = old.appendingPage(result)
      libraryHome = NativeLibraryHomeContent(
        servers: libraryHome.servers,
        continueWatching: libraryHome.continueWatching,
        providers: libraryHome.providers,
        libraryLatestShelves: libraryHome.libraryLatestShelves,
        fallbackLatestRail: railID == "latest" ? updated : libraryHome.fallbackLatestRail,
        favoritesRail: railID == "favorites" ? updated : libraryHome.favoritesRail,
        isLoading: libraryHome.isLoading,
        loadFailed: libraryHome.loadFailed
      )
    } catch {
      return
    }
  }

  /// 仅按事件影响范围局部刷新片库货架（继续观看 / 收藏 / 最新入库），避免播放停止或收藏切换触发全量重拉。
  private func refreshLibraryHomeShelves(
    includePlaying: Bool,
    includeFavorites: Bool,
    includeLatest: Bool
  ) async {
    let generation = libraryGeneration
    guard canLibrary, !Task.isCancelled else { return }
    let sources = latestServers
    let primaryServer = latestServerName ?? sources.first ?? ""

    async let playingTask: [(String, [NativeMediaServerPlayItem])]? =
      includePlaying && !sources.isEmpty
      ? await withTaskGroup(of: (Int, String, [NativeMediaServerPlayItem]).self) { group in
        for (index, name) in sources.enumerated() {
          group.addTask {
            let rows = (try? await self.requestMediaServerPlaying(server: name)) ?? []
            return (index, name, rows)
          }
        }
        var collected: [(Int, String, [NativeMediaServerPlayItem])] = []
        for await entry in group { collected.append(entry) }
        return collected.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
      }
      : nil

    async let latestTask: (items: [NativeDiscoverMedia], hasMore: Bool)? =
      includeLatest && !sources.isEmpty
      ? await requestLatestPage(servers: sources, page: 1) : nil

    let activeServer = selectedLibraryServer
    let currentProviders = libraryHome.providers.filter {
      activeServer.isEmpty || $0.server == activeServer
    }
    async let perLibraryTask: [NativeLibraryLatestShelf]? =
      includeLatest && !currentProviders.isEmpty
      ? await fetchPerLibraryLatestShelves(Array(currentProviders.prefix(4))) : nil

    async let favoritesTask: [NativeMediaServerPlayItem]? =
      includeFavorites ? (try? await requestMediaServerFavorites(count: 20, page: 1)) : nil

    let (playingByServer, latestRows, refreshedShelves, favoriteRows) = await (
      playingTask, latestTask, perLibraryTask, favoritesTask
    )
    guard !Task.isCancelled, libraryGeneration == generation else { return }

    var nextContinueWatching = libraryHome.continueWatching
    var nextFallbackLatest = libraryHome.fallbackLatestRail
    var nextShelves = libraryHome.libraryLatestShelves
    var nextFavorites = libraryHome.favoritesRail

    if let playingByServer {
      var seenPlayingKeys: Set<String> = []
      var merged: [NativeDiscoverProgress] = []
      for (clientName, rows) in playingByServer {
        for row in rows {
          guard policyStore.policy.allowsMediaType(row.type),
            let progress = row.continueWatching(on: clientName)
          else { continue }
          if seenPlayingKeys.insert(progress.id).inserted {
            merged.append(progress)
          }
        }
      }
      nextContinueWatching = merged
    }

    if let latestRows {
      nextFallbackLatest =
        latestRows.items.isEmpty
        ? nil
        : NativeDiscoverRail(
          id: "latest", title: "最新入库", items: latestRows.items, hasMore: latestRows.hasMore)
    }

    if let refreshedShelves {
      nextShelves = refreshedShelves
      if !activeServer.isEmpty {
        libraryShelvesByServer[activeServer] = refreshedShelves
      }
    }

    if includeFavorites, let favoriteRows {
      let favItems = favoriteRows.compactMap {
        projectLatestItem($0, server: $0.server ?? primaryServer, idPrefix: "favorite")
      }
      nextFavorites =
        favItems.isEmpty
        ? nil
        : NativeDiscoverRail(
          id: "favorites", title: "我的收藏", items: favItems,
          hasMore: favoriteRows.count >= 20)
    }

    libraryHome = NativeLibraryHomeContent(
      servers: libraryHome.servers,
      continueWatching: nextContinueWatching,
      providers: libraryHome.providers,
      libraryLatestShelves: nextShelves,
      fallbackLatestRail: nextFallbackLatest,
      favoritesRail: nextFavorites,
      isLoading: false,
      loadFailed: false
    )
  }

  /// 第二波异步加载豆瓣/音乐/插件扩展推荐轨道并渐进合入发现页。
  private func loadSecondaryDiscoveryWave(
    generation: UUID,
    enabledSet: Set<NativeDiscoverModuleID>,
    enabledPluginSources: [(NativeDiscoverModuleID, RecommendSource)]
  ) async {
    guard !Task.isCancelled, discoveryGeneration == generation else { return }
    async let pluginRailsTask = fetchEnabledPluginRecommendRails(enabledPluginSources)
    async let doubanMusicTask: [NativeDiscoverMusicItem]? =
      policyStore.isMusicEnabled && enabledSet.contains(.doubanMusic)
      ? (try? requestRecommendMusic("music_douban", page: 1)) : nil
    async let doubanShowingTask: [NativeDiscoverAPIItem]? =
      enabledSet.contains(.doubanShowing)
      ? (try? requestRecommendMedia("douban_showing", page: 1)) : nil
    async let doubanTopTask: [NativeDiscoverAPIItem]? =
      enabledSet.contains(.doubanTop250)
      ? (try? requestRecommendMedia("douban_movie_top250", page: 1)) : nil

    let (doubanMusic, doubanShowing, doubanTop, loadedPluginRails) = await (
      doubanMusicTask, doubanShowingTask, doubanTopTask, pluginRailsTask
    )
    guard !Task.isCancelled, discoveryGeneration == generation else { return }

    var identities = mediaIdentities
    var nextMusicSeeds = musicSeeds
    var secondaryIDs: Set<String> = ["doubanMusic", "doubanShowing", "doubanTop250"]
    for entry in loadedPluginRails { secondaryIDs.insert(entry.rail.id) }
    var mergedRails = discovery.rails.filter { !secondaryIDs.contains($0.id) }

    if let doubanMusic, !doubanMusic.isEmpty {
      let projectedMusic = projectMusicPage(
        doubanMusic, identities: &identities, seeds: &nextMusicSeeds)
      if !projectedMusic.isEmpty {
        mergedRails.append(
          NativeDiscoverRail(
            id: "doubanMusic", title: "热门音乐",
            items: projectedMusic,
            hasMore: true, style: .square))
      }
    }
    if let doubanShowing, !doubanShowing.isEmpty {
      mergedRails.append(
        NativeDiscoverRail(
          id: "doubanShowing", title: "豆瓣热映",
          items: projectPage(doubanShowing, fallbackType: "电影", identities: &identities),
          hasMore: true))
    }
    if let doubanTop, !doubanTop.isEmpty {
      mergedRails.append(
        NativeDiscoverRail(
          id: "doubanTop250", title: "豆瓣 Top250",
          items: projectPage(doubanTop, fallbackType: "电影", identities: &identities),
          hasMore: true))
    }
    for entry in loadedPluginRails where !entry.rail.items.isEmpty {
      mergedRails.append(entry.rail)
      for (k, v) in entry.identities { identities[k] = v }
      for (k, v) in entry.musicSeeds { nextMusicSeeds[k] = v }
    }

    var updatedCategories = discovery.categories
    if let poster = doubanShowing?.first?.posterPath, !poster.isEmpty,
      let idx = updatedCategories.firstIndex(where: {
        $0.id == NativeExploreSourceKind.doubanMovies.rawValue
      })
    {
      updatedCategories[idx] = NativeDiscoverCategory(
        id: updatedCategories[idx].id, title: updatedCategories[idx].title, posterReference: poster)
    }
    if let poster = doubanMusic?.first?.coverURL ?? doubanMusic?.first?.posterPath, !poster.isEmpty,
      let idx = updatedCategories.firstIndex(where: {
        $0.id == NativeExploreSourceKind.music.rawValue
      })
    {
      updatedCategories[idx] = NativeDiscoverCategory(
        id: updatedCategories[idx].id, title: updatedCategories[idx].title, posterReference: poster)
    }

    mediaIdentities = identities
    musicSeeds = nextMusicSeeds
    discovery = NativeDiscoverContent(
      featuredItems: discovery.featuredItems,
      rails: mergedRails,
      continueWatching: discovery.continueWatching,
      providers: discovery.providers,
      categories: updatedCategories,
      moduleOrder: discovery.moduleOrder,
      isLoading: discovery.isLoading,
      loadFailed: discovery.loadFailed
    )
  }

  /// 仅保留事件刷新桥接，内部统一委托片库首页刷新逻辑。
  private func refreshMediaServerShelves(
    includePlaying: Bool,
    includeFavorites: Bool,
    includeLatest: Bool
  ) async {
    await refreshLibraryHomeShelves(
      includePlaying: includePlaying,
      includeFavorites: includeFavorites,
      includeLatest: includeLatest
    )
  }

  /// 按需为单个可见主视觉条目补拉 `GET /api/v1/media/{id}` 透明标题 Logo 与免配置多元评分，并记录已完成/在途集合防止重复请求。
  private func enrichFeaturedHero(at index: Int, generation: UUID) async {
    guard !Task.isCancelled, discoveryGeneration == generation else { return }
    guard discovery.featuredItems.indices.contains(index) else { return }
    let current = discovery.featuredItems[index]
    guard !enrichedHeroIDs.contains(current.id),
      !inFlightHeroIDs.contains(current.id),
      let identity = mediaIdentities[current.id]
    else { return }
    inFlightHeroIDs.insert(current.id)
    defer { inFlightHeroIDs.remove(current.id) }

    do {
      let endpoint = try APIEndpoint(
        path: ["media", identity.mediaID],
        query: [
          URLQueryItem(name: "media_source", value: identity.source),
          URLQueryItem(name: "type_name", value: identity.type),
        ])
      let detail = try await session.request(
        endpoint, as: NativeDiscoverAPIItem.self, requiring: .init(category: .discovery)
      ).value
      guard !Task.isCancelled, discoveryGeneration == generation else { return }
      let preferredMediaLanguage = NativeMediaLanguageStore.shared.preferredMediaLanguage(
        for: session)
      let acceptedLogo: String?
      if let existingLogo = current.logoReference, !existingLogo.isEmpty {
        acceptedLogo = existingLogo
      } else {
        let logoDecision = NativeMediaLogoLanguagePolicy.metadataDecision(
          logoLanguage: detail.logoLanguage,
          preferredMediaLanguage: preferredMediaLanguage
        )
        if let logo = detail.logoPath, !logo.isEmpty, logoDecision != .confirmedMismatch {
          acceptedLogo = logo
        } else {
          acceptedLogo = nil
        }
      }
      let enrichedRatings = await NativeMediaRatingsStore.shared.resolveRatings(
        session: session,
        query: NativeMediaRatingsQuery(
          source: detail.mediaSource ?? identity.source,
          mediaID: detail.mediaID ?? identity.mediaID,
          type: detail.type ?? identity.type,
          title: detail.title ?? current.title,
          year: detail.year,
          tmdbID: detail.tmdbID.map(String.init),
          imdbID: detail.imdbID,
          doubanID: detail.doubanID,
          bangumiID: detail.bangumiID.map(String.init),
          anilistID: detail.anilistID.map(String.init),
          seedVote: detail.voteAverage,
          genres: detail.genreNames,
          originalLanguage: detail.originalLanguage ?? current.originalLanguage,
          alreadyLoadedPrimarySource: true
        )
      )
      guard !Task.isCancelled, discoveryGeneration == generation else { return }
      enrichedHeroIDs.insert(current.id)
      let genreText = detail.genreNames.prefix(3).joined(separator: " ")
      let dateText = detail.releaseDate?.isEmpty == false ? detail.releaseDate : detail.year
      let richSubtitle = [genreText, dateText].compactMap { $0 }.filter { !$0.isEmpty }
        .joined(separator: " · ")
      let nextFeature = NativeDiscoverFeature(
        id: current.id,
        title: current.title,
        subtitle: richSubtitle.isEmpty ? current.subtitle : richSubtitle,
        synopsis: current.synopsis.isEmpty ? (detail.overview ?? "") : current.synopsis,
        rating: current.rating,
        ratings: enrichedRatings.isEmpty ? current.ratings : enrichedRatings,
        backdropReference: current.backdropReference ?? detail.backdropPath,
        logoReference: acceptedLogo,
        logoLanguage: acceptedLogo != nil ? (current.logoLanguage ?? detail.logoLanguage) : nil,
        originalLanguage: detail.originalLanguage ?? current.originalLanguage
      )
      guard nextFeature != current,
        let targetIndex = discovery.featuredItems.firstIndex(where: { $0.id == current.id })
      else { return }
      var updated = discovery.featuredItems
      updated[targetIndex] = nextFeature
      discovery = NativeDiscoverContent(
        featuredItems: updated,
        rails: discovery.rails,
        continueWatching: discovery.continueWatching,
        providers: discovery.providers,
        categories: discovery.categories,
        moduleOrder: discovery.moduleOrder,
        isLoading: discovery.isLoading,
        loadFailed: discovery.loadFailed
      )
    } catch {
      return
    }
  }

  /// 读取当前用户持久化的发现模块显隐与顺序配置。
  private func requestDiscoverModules() async throws -> [NativeDiscoverModuleItem]? {
    let endpoint = try APIEndpoint(path: ["user", "config", "NativeDiscoverModules"])
    let wrapper = try await session.request(
      endpoint, as: NativeUserConfigValue<[NativeDiscoverModuleItem]>.self
    ).value
    return wrapper.value
  }

  /// 兼容裸数组 `[T]` 与 `{"success": true, "message": String?, "data": [T]}` 的弹性解码器。
  private struct FlexibleRecommendEnvelope<Element: Decodable>: Decodable {
    let items: [Element]

    private enum CodingKeys: String, CodingKey {
      case success, data
    }

    init(from decoder: Decoder) throws {
      if let direct = try? [Element](from: decoder) {
        self.items = direct
        return
      }
      let container = try decoder.container(keyedBy: CodingKeys.self)
      if let ok = try container.decodeIfPresent(Bool.self, forKey: .success), !ok {
        self.items = []
        return
      }
      self.items = (try? container.decode([Element].self, forKey: .data)) ?? []
    }
  }

  private struct LoadedPluginRecommendRail {
    let rail: NativeDiscoverRail
    let identities: [String: NativeMediaIdentity]
    let musicSeeds: [String: NativeMusicCardItem]
  }

  /// 读取插件通过 `ChainEventType.RecommendSource` 动态注册的发现页推荐榜单（`GET /api/v1/recommend/source`）。
  private func requestRecommendSources() async -> [RecommendSource] {
    guard let endpoint = try? RecommendSourceEndpoint.list(),
      let raw = try? await session.requestPayload(
        endpoint, requiring: .init(category: .discovery)
      ).value,
      let decoded = try? JSONDecoder().decode(
        FlexibleRecommendEnvelope<RecommendSource>.self, from: raw)
    else { return [] }
    var seen: Set<String> = []
    return decoded.items.filter { src in
      let cleanName = src.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !cleanName.isEmpty,
        (try? RecommendSourceEndpoint.media(apiPath: src.apiPath)) != nil
      else { return false }
      return seen.insert(src.apiPath).inserted
    }
  }

  /// 并发拉取所有已启用的插件动态推荐榜单首页内容，单条失败互不影响。
  private func fetchEnabledPluginRecommendRails(
    _ sources: [(NativeDiscoverModuleID, RecommendSource)]
  ) async -> [LoadedPluginRecommendRail] {
    guard !sources.isEmpty else { return [] }
    return await withTaskGroup(of: (Int, LoadedPluginRecommendRail?).self) { group in
      for (index, pair) in sources.enumerated() {
        let (modID, source) = pair
        group.addTask {
          guard let pageResult = try? await self.requestPluginRecommendPage(source, page: 1),
            !pageResult.items.isEmpty
          else {
            return (index, nil)
          }
          let rail = NativeDiscoverRail(
            id: modID.rawValue,
            title: source.name,
            items: pageResult.items,
            hasMore: pageResult.hasMore,
            style: pageResult.style
          )
          return (
            index,
            LoadedPluginRecommendRail(
              rail: rail,
              identities: pageResult.identities,
              musicSeeds: pageResult.musicSeeds
            )
          )
        }
      }
      var ordered: [(Int, LoadedPluginRecommendRail)] = []
      for await (idx, loaded) in group {
        if let loaded { ordered.append((idx, loaded)) }
      }
      return ordered.sorted { $0.0 < $1.0 }.map(\.1)
    }
  }

  /// 按插件声明的受控相对 `api_path` 请求单页推荐数据，自动兼容影视海报与音乐专辑两种载荷。
  private func requestPluginRecommendPage(_ source: RecommendSource, page: Int) async throws -> (
    items: [NativeDiscoverMedia],
    hasMore: Bool,
    style: NativeDiscoverRail.Style,
    identities: [String: NativeMediaIdentity],
    musicSeeds: [String: NativeMusicCardItem]
  ) {
    let endpoint = try RecommendSourceEndpoint.media(
      apiPath: source.apiPath, page: page > 1 ? page : nil)
    let raw = try await session.requestPayload(
      endpoint, requiring: .init(category: .discovery)
    ).value
    let lowerType = source.type.lowercased()
    let prefersMusic = lowerType.contains("music") || source.type.contains("音乐")
    if prefersMusic,
      let musicEnv = try? JSONDecoder().decode(
        FlexibleRecommendEnvelope<NativeDiscoverMusicItem>.self, from: raw),
      !musicEnv.items.isEmpty
    {
      var identities: [String: NativeMediaIdentity] = [:]
      var seeds: [String: NativeMusicCardItem] = [:]
      let projected = projectMusicPage(musicEnv.items, identities: &identities, seeds: &seeds)
      return (projected, !musicEnv.items.isEmpty, .square, identities, seeds)
    }
    let decoded = try JSONDecoder().decode(
      FlexibleRecommendEnvelope<NativeDiscoverAPIItem>.self, from: raw)
    let fallbackType: String =
      if lowerType.contains("tv") || source.type.contains("剧")
        || lowerType.contains("anime") || source.type.contains("番")
      {
        "电视剧"
      } else {
        "电影"
      }
    var identities: [String: NativeMediaIdentity] = [:]
    let projected = projectPage(
      decoded.items, fallbackType: fallbackType, identities: &identities)
    return (projected, !decoded.items.isEmpty, .poster, identities, [:])
  }

  /// 单次持久化发现模块显隐与排序，并在需要时重新拉取新启用的豆瓣榜单。
  private func saveDiscoverModules(_ updated: [NativeDiscoverModuleItem]) async -> Bool {
    do {
      let body = try JSONEncoder().encode(updated)
      let endpoint = try APIEndpoint(
        path: ["user", "config", "NativeDiscoverModules"], method: .post, body: body)
      try await session.perform(endpoint)
      let needsRefetch = updated.contains { item in
        item.enabled
          && (item.id == .doubanShowing || item.id == .doubanTop250 || item.id.isPluginRecommend)
          && !discovery.rails.contains(where: { $0.id == item.id.rawValue })
      }
      discoverModules = updated
      if needsRefetch {
        pendingModuleRefetch = true
      } else {
        discovery = NativeDiscoverContent(
          featuredItems: discovery.featuredItems, rails: discovery.rails,
          continueWatching: discovery.continueWatching, providers: discovery.providers,
          categories: discovery.categories,
          moduleOrder: updated.filter(\.enabled).map(\.id),
          isLoading: discovery.isLoading, loadFailed: discovery.loadFailed)
      }
      return true
    } catch {
      return false
    }
  }

  /// 后端发现没有总页数，以空页结束，单条失败不会阻止另一条轨道展示。
  private func requestDiscoverMedia(_ name: String, page: Int) async throws
    -> [NativeDiscoverAPIItem]
  {
    let endpoint = try APIEndpoint(
      path: ["discover", name], query: [URLQueryItem(name: "page", value: String(page))])
    return try await session.request(
      endpoint, as: [NativeDiscoverAPIItem].self, requiring: .init(category: .discovery)
    ).value
  }

  /// 推荐榜单接口用于本周趋势与主视觉轮播，缺省失败不阻断核心发现栏。
  private func requestRecommendMedia(_ name: String, page: Int) async throws
    -> [NativeDiscoverAPIItem]
  {
    let endpoint = try APIEndpoint(
      path: ["recommend", name], query: [URLQueryItem(name: "page", value: String(page))])
    return try await session.request(
      endpoint, as: [NativeDiscoverAPIItem].self, requiring: .init(category: .discovery)
    ).value
  }

  /// 查询当前实例已启用的媒体服务器（带 30 秒 TTL 与在途请求去重），避免短时间内重复命中 `/mediaserver/clients`。
  private func requestMediaServerClientsCached(forceRefresh: Bool) async
    -> [NativeMediaServerClient]?
  {
    let scope = session.scope
    if !forceRefresh,
      let cached = cachedMediaServerClients,
      cached.scope == scope,
      Date().timeIntervalSince(cached.storedAt) < 30
    {
      return cached.clients
    }
    if !forceRefresh, let running = inFlightClientsTask, running.scope == scope {
      return await running.task.value
    }
    let task = Task<[NativeMediaServerClient]?, Never> { @MainActor in
      defer {
        if inFlightClientsTask?.scope == scope {
          inFlightClientsTask = nil
        }
      }
      guard let clients = try? await requestMediaServerClients() else { return nil }
      cachedMediaServerClients = (scope: scope, clients: clients, storedAt: Date())
      return clients
    }
    inFlightClientsTask = (scope, task)
    return await task.value
  }

  /// 查询当前实例已启用的媒体服务器，用于在发现页呈现真实在看与媒体库。
  private func requestMediaServerClients() async throws -> [NativeMediaServerClient] {
    let endpoint = try APIEndpoint(path: ["mediaserver", "clients"])
    return try await session.request(
      endpoint, as: [NativeMediaServerClient].self, requiring: .init(category: .library)
    ).value
  }

  /// 读取媒体服务器正在观看列表，映射为发现页横向继续观看卡片。
  private func requestMediaServerPlaying(server: String) async throws
    -> [NativeMediaServerPlayItem]
  {
    let endpoint = try APIEndpoint(
      path: ["mediaserver", "playing"],
      query: [
        URLQueryItem(name: "server", value: server),
        URLQueryItem(name: "count", value: "12"),
      ])
    return try await session.request(
      endpoint, as: [NativeMediaServerPlayItem].self, requiring: .init(category: .library)
    ).value
  }

  /// 按绑定优先顺序交错各来源的同页条目，单台离线不影响其他库。
  private func requestLatestPage(servers: [String], page: Int) async -> (
    items: [NativeDiscoverMedia], hasMore: Bool
  ) {
    let batches = await withTaskGroup(of: (Int, [NativeMediaServerPlayItem]).self) { group in
      for (index, name) in servers.enumerated() {
        group.addTask {
          let rows = try? await self.requestMediaServerLatest(server: name, count: 20, page: page)
          return (index, rows ?? [])
        }
      }
      var rows = Array(repeating: [NativeMediaServerPlayItem](), count: servers.count)
      for await (index, batch) in group { rows[index] = batch }
      return rows
    }
    var items: [NativeDiscoverMedia] = []
    for position in 0..<(batches.map(\.count).max() ?? 0) {
      for index in batches.indices where batches[index].indices.contains(position) {
        if let item = projectLatestItem(batches[index][position], server: servers[index]) {
          items.append(item)
        }
      }
    }
    return (items, batches.contains { $0.count >= 20 })
  }

  /// 读取媒体服务器最新入库条目，支持 `page` 与 `count` 分页滚动加载。
  private func requestMediaServerLatest(
    server: String, count: Int = 20, page: Int? = nil
  ) async throws -> [NativeMediaServerPlayItem] {
    var query = [
      URLQueryItem(name: "server", value: server),
      URLQueryItem(name: "count", value: String(count)),
    ]
    if let page {
      query.append(URLQueryItem(name: "page", value: String(page)))
    }
    let endpoint = try APIEndpoint(path: ["mediaserver", "latest"], query: query)
    return try await session.request(
      endpoint, as: [NativeMediaServerPlayItem].self, requiring: .init(category: .library)
    ).value
  }

  /// 读取当前用户收藏的媒体库条目列表（`GET /api/v1/mediaserver/favorites`）。
  private func requestMediaServerFavorites(
    count: Int = 20, page: Int = 1
  ) async throws -> [NativeMediaServerPlayItem] {
    let query = [
      URLQueryItem(name: "count", value: String(count)),
      URLQueryItem(name: "page", value: String(page)),
    ]
    let endpoint = try APIEndpoint(path: ["mediaserver", "favorites"], query: query)
    return try await session.request(
      endpoint, as: [NativeMediaServerPlayItem].self, requiring: .init(category: .library)
    ).value
  }

  /// 读取服务端同步范围内的媒体库，供发现页展示库名、数量与封面。
  private func requestMediaServerLibraries(server: String) async throws
    -> [NativeMediaServerLibrary]
  {
    let endpoint = try APIEndpoint(
      path: ["mediaserver", "library"],
      query: [
        URLQueryItem(name: "server", value: server),
        URLQueryItem(name: "hidden", value: "true"),
      ])
    return try await session.request(
      endpoint, as: [NativeMediaServerLibrary].self, requiring: .init(category: .library)
    ).value
  }

  /// 发现页横向轨道滑到末尾时静默追加下一页，支持最新入库与各推荐栏无限横滑。
  private func loadMoreDiscoverRail(_ railID: String) async {
    guard !loadingRailIDs.contains(railID),
      let railIndex = discovery.rails.firstIndex(where: { $0.id == railID }),
      discovery.rails[railIndex].hasMore
    else { return }
    let nextPage = discovery.rails[railIndex].nextPage
    let generation = discoveryGeneration
    loadingRailIDs.insert(railID)
    defer { loadingRailIDs.remove(railID) }
    do {
      let result = try await loadRailPage(railID, page: nextPage)
      guard !Task.isCancelled, discoveryGeneration == generation,
        let idx = discovery.rails.firstIndex(where: { $0.id == railID })
      else { return }
      let old = discovery.rails[idx]
      let updated = old.appendingPage(result)
      for item in updated.items.dropFirst(old.items.count) {
        if let identity = item.identity {
          mediaIdentities[item.id] = identity
        }
        if let msItemID = item.mediaServerItemID, !msItemID.isEmpty {
          mediaServerItems[item.id] = .detail(
            server: item.mediaServerName ?? latestServerName,
            itemID: msItemID,
            fallbackTitle: item.title,
            fallbackItemType: item.mediaServerItemType,
            fallbackPoster: item.posterReference
          )
        }
      }
      var updatedRails = discovery.rails
      updatedRails[idx] = updated
      discovery = NativeDiscoverContent(
        featuredItems: discovery.featuredItems,
        rails: updatedRails,
        continueWatching: discovery.continueWatching,
        providers: discovery.providers,
        categories: discovery.categories,
        moduleOrder: discovery.moduleOrder,
        isLoading: discovery.isLoading,
        loadFailed: discovery.loadFailed)
    } catch {
      return
    }
  }

  /// 从发现页媒体服务器卡片快捷切换收藏状态。
  private func toggleMediaServerFavoriteFromDiscover(_ media: NativeDiscoverMedia) async {
    guard let itemID = media.mediaServerItemID, !itemID.isEmpty else { return }
    let srv = media.mediaServerName ?? latestServerName ?? ""
    guard !srv.isEmpty else { return }
    do {
      let confirmed = try await NativeMediaServerCardActions.setFavorite(
        session: session,
        server: srv,
        itemID: itemID,
        favorite: !media.isFavorited,
        title: media.title,
        itemType: media.mediaServerItemType,
        year: media.year,
        useCookies: media.useCookies
      )
      routeHub.postBanner(t(confirmed ? "已收藏" : "已取消收藏"))
    } catch {
      routeHub.postBanner(
        NativeMediaServerCardActions.errorMessage(from: error, fallback: t("收藏操作失败"))
      )
    }
  }

  /// 从发现页媒体服务器卡片快捷修改观看状态并同步到媒体服务器。
  private func toggleMediaServerPlayedFromDiscover(
    _ media: NativeDiscoverMedia, played: Bool
  ) async {
    guard let itemID = media.mediaServerItemID, !itemID.isEmpty else { return }
    let srv = media.mediaServerName ?? latestServerName ?? ""
    guard !srv.isEmpty else { return }
    do {
      let confirmed = try await NativeMediaServerCardActions.setPlayed(
        session: session,
        server: srv,
        itemID: itemID,
        played: played
      )
      routeHub.postBanner(t(confirmed ? "已标记为已观看" : "已标记为未观看"))
    } catch {
      routeHub.postBanner(
        NativeMediaServerCardActions.errorMessage(from: error, fallback: t("修改观看状态失败"))
      )
    }
  }

  /// 从发现页媒体服务器卡片确认删除条目并同步到媒体服务器。
  private func deleteMediaServerFromDiscover(_ media: NativeDiscoverMedia) async {
    guard let itemID = media.mediaServerItemID, !itemID.isEmpty else { return }
    let srv = media.mediaServerName ?? latestServerName ?? ""
    guard !srv.isEmpty else { return }
    do {
      try await NativeMediaServerCardActions.deleteItem(
        session: session,
        server: srv,
        itemID: itemID
      )
      routeHub.postBanner(t("已从媒体服务器删除"))
    } catch {
      routeHub.postBanner(
        NativeMediaServerCardActions.errorMessage(from: error, fallback: t("删除失败"))
      )
    }
  }

  /// 从发现卡片右键快捷订阅媒体（自动兼容影视与音乐类型）。
  private func quickSubscribeFromDiscover(_ media: NativeDiscoverMedia) async {
    guard canSubscribe else {
      routeHub.postBanner("当前账号无订阅权限。")
      return
    }
    guard let identity = media.identity else { return }
    var payload: [String: Any] = [
      "name": media.title,
      "type": identity.type,
      "media_source": identity.source,
      "media_id": identity.mediaID,
    ]
    if let year = media.year, !year.isEmpty {
      payload["year"] = year
    }
    if identity.source == "themoviedb", let tmdbID = Int(identity.mediaID) {
      payload["tmdbid"] = tmdbID
    } else if identity.source == "douban" || identity.source == "doubanmusic" {
      payload["doubanid"] = identity.mediaID
    }
    if identity.type == "电视剧" {
      payload["season"] = 1
    }
    do {
      let body = try JSONSerialization.data(withJSONObject: payload)
      let endpoint = try APIEndpoint(
        path: ["subscribe"], method: .post, body: body, trailingSlash: true)
      let created = try await session.request(
        endpoint, as: NativeQuickSubscribeCreatedPayload?.self,
        requiring: .init(category: .subscribe)
      ).value
      NativePageDataCache.shared.remove("subscriptions|list", session: session)
      routeHub.postBanner("已添加订阅「\(media.title)」。")
      if let createdID = created?.id, createdID > 0,
        await NativeSubscribeEditorSheet.shouldPresentAfterSubscribe(
          session: session, mediaType: identity.type)
      {
        let editorTitle =
          identity.type == "电视剧" ? "\(media.title) S01" : media.title
        quickSubscribeEditorTarget = NativeQuickSubscribeEditorTarget(
          subscribeID: createdID, title: editorTitle)
      }
    } catch {
      routeHub.postBanner("添加订阅「\(media.title)」失败，请稍后重试。")
    }
  }

  /// 拉取豆瓣等推荐音乐榜单（`GET /api/v1/recommend/{source}?page={page}`）。
  private func requestRecommendMusic(
    _ source: String, page: Int
  ) async throws -> [NativeDiscoverMusicItem] {
    guard policyStore.isMusicEnabled else { return [] }
    let endpoint = try APIEndpoint(
      path: ["recommend", source], query: [URLQueryItem(name: "page", value: String(page))])
    return try await session.request(
      endpoint, as: [NativeDiscoverMusicItem].self, requiring: .init(category: .discovery)
    ).value
  }

  /// 将豆瓣音乐条目投影为 1:1 发现方卡并同步注册详情种子。
  private func projectMusicPage(
    _ items: [NativeDiscoverMusicItem],
    identities: inout [String: NativeMediaIdentity],
    seeds: inout [String: NativeMusicCardItem]
  ) -> [NativeDiscoverMedia] {
    var seen: Set<String> = []
    return items.compactMap { row in
      guard let card = row.toMusicCardItem(), seen.insert(card.id).inserted else { return nil }
      let identity = NativeMediaIdentity(
        source: card.mediaSource, mediaID: card.mediaID, type: "音乐")
      identities[card.id] = identity
      seeds[card.id] = card
      return NativeDiscoverMedia(
        id: card.id,
        title: card.title,
        year: card.yearText,
        detail: card.artist,
        posterReference: card.coverReference,
        backdropReference: nil,
        identity: identity
      )
    }
  }

  /// 分区只允许映射到已声明的后端接口，未呈现的接口不能从界面任意构造。
  private func loadRailPage(_ railID: String, page: Int) async throws
    -> (items: [NativeDiscoverMedia], hasMore: Bool)
  {
    if railID == "latest" {
      return await requestLatestPage(servers: latestServers, page: page)
    }
    if railID == "favorites" {
      let rows = try await requestMediaServerFavorites(count: 20, page: page)
      let projected = rows.compactMap {
        projectLatestItem($0, server: $0.server ?? latestServerName ?? "", idPrefix: "favorite")
      }
      for media in projected {
        if let itemID = media.mediaServerItemID, !itemID.isEmpty {
          mediaServerItems[media.id] = .detail(
            server: media.mediaServerName ?? latestServerName ?? "",
            itemID: itemID,
            fallbackTitle: media.title,
            fallbackItemType: media.mediaServerItemType,
            fallbackPoster: media.posterReference
          )
        }
      }
      return (projected, rows.count >= 20)
    }
    if railID == "doubanMusic" {
      let rows = try await requestRecommendMusic("music_douban", page: page)
      var identities: [String: NativeMediaIdentity] = [:]
      var seeds: [String: NativeMusicCardItem] = [:]
      let projected = projectMusicPage(rows, identities: &identities, seeds: &seeds)
      for (k, v) in identities { mediaIdentities[k] = v }
      for (k, v) in seeds { musicSeeds[k] = v }
      return (projected, !rows.isEmpty)
    }
    if let apiPath = NativeDiscoverModuleID(rawValue: railID).pluginAPIPath {
      let source =
        extraRecommendSources.first(where: { $0.apiPath == apiPath })
        ?? RecommendSource(name: apiPath, apiPath: apiPath, type: "")
      let loaded = try await requestPluginRecommendPage(source, page: page)
      for (k, v) in loaded.identities { mediaIdentities[k] = v }
      for (k, v) in loaded.musicSeeds { musicSeeds[k] = v }
      return (loaded.items, loaded.hasMore)
    }
    let rows: [NativeDiscoverAPIItem]
    let fallbackType: String
    switch railID {
    case "movies":
      rows = try await requestDiscoverMedia("tmdb_movies", page: page)
      fallbackType = "电影"
    case "television":
      rows = try await requestDiscoverMedia("tmdb_tvs", page: page)
      fallbackType = "电视剧"
    case "trending":
      rows = try await requestRecommendMedia("tmdb_trending", page: page)
      fallbackType = "电影"
    case "doubanShowing":
      rows = try await requestRecommendMedia("douban_showing", page: page)
      fallbackType = "电影"
    case "doubanTop250":
      rows = try await requestRecommendMedia("douban_movie_top250", page: page)
      fallbackType = "电影"
    default: throw APIError.invalidEndpoint
    }
    var identities: [String: NativeMediaIdentity] = [:]
    return (projectPage(rows, fallbackType: fallbackType, identities: &identities), !rows.isEmpty)
  }

  /// 媒体服务器最新入库条目保留真实海报、年份/副标与媒体服务器条目标识，点击进入原生媒体服务器详情页。
  private func projectLatestItem(
    _ item: NativeMediaServerPlayItem, server: String, idPrefix: String = "latest"
  )
    -> NativeDiscoverMedia?
  {
    guard policyStore.policy.allowsMediaType(item.type), let title = item.title, !title.isEmpty
    else { return nil }
    let rawItemID = item.itemID?.value ?? item.id?.value
    let identifier = rawItemID ?? title
    let resolvedServer = !server.isEmpty ? server : (item.server ?? server)
    let genreDetail = (item.genres ?? [])
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .prefix(2)
      .joined(separator: " / ")
    let resolvedDetail = (item.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
      $0.isEmpty ? nil : $0
    } ?? (genreDetail.isEmpty ? nil : genreDetail)
    let resolvedBackdrop = [item.backdrop, item.thumb]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .first { !$0.isEmpty }
    return NativeDiscoverMedia(
      id: "\(idPrefix)|\(resolvedServer)|\(identifier)",
      title: title,
      year: item.year?.value ?? item.subtitle,
      detail: resolvedDetail,
      posterReference: item.image,
      backdropReference: resolvedBackdrop,
      useCookies: item.useCookies ?? false,
      mediaServerItemID: rawItemID,
      mediaServerName: resolvedServer,
      mediaServerItemType: item.itemType ?? item.type,
      watchState: MediaServerWatchState(
        itemType: item.itemType ?? item.type, played: item.played, unplayedCount: item.unplayedCount
      ),
      isFavorited: item.favorite ?? (idPrefix == "favorite")
    )
  }

  /// 媒体库卡片按服务端库名、数量与主图投影，点击进入应用内原生媒体库浏览页；始终使用已配置的真实服务器实例名而非模块返回的小写类型名。
  private func projectLibraryProvider(
    _ item: NativeMediaServerLibrary, server: String, defaultServerType: String?
  ) -> NativeDiscoverProvider? {
    guard let name = item.name, !name.isEmpty else { return nil }
    let identifier = item.itemID?.value ?? item.id?.value ?? name
    return NativeDiscoverProvider(
      id: "library|\(server.utf8.count):\(server)|\(identifier)",
      name: name,
      itemCount: item.itemCount,
      artworkReference: item.image ?? item.imageList?.first,
      useCookies: item.useCookies ?? false,
      server: !server.isEmpty ? server : (item.server ?? server),
      serverType: item.serverType ?? defaultServerType,
      serverID: item.serverID?.value,
      itemID: item.itemID?.value ?? item.id?.value,
      libraryType: item.type,
      link: item.link
    )
  }

  /// 同页重复身份只保留第一条，SwiftUI 海报键与详情路由保持一一对应。
  private func projectPage(
    _ items: [NativeDiscoverAPIItem], fallbackType: String,
    identities: inout [String: NativeMediaIdentity]
  ) -> [NativeDiscoverMedia] {
    var seen: Set<String> = []
    return items.compactMap { item in
      guard let media = project(item, fallbackType: fallbackType),
        let identity = media.identity, seen.insert(identity.id).inserted
      else { return nil }
      identities[media.id] = identity
      return media
    }
  }

  /// 卡片须有真实原生 ID（兼容 TMDB / 豆瓣 / Bangumi / AniList），缺失身份时不把标题当作后端 ID 提交。
  private func project(_ item: NativeDiscoverAPIItem, fallbackType: String) -> NativeDiscoverMedia?
  {
    let resolvedSource: String
    let resolvedID: String?
    if let explicitSource = item.mediaSource, !explicitSource.isEmpty,
      let explicitID = item.mediaID, !explicitID.isEmpty, explicitID != "0"
    {
      resolvedSource = explicitSource
      resolvedID = explicitID
    } else if let tmdbID = item.tmdbID, tmdbID > 0 {
      resolvedSource = "themoviedb"
      resolvedID = String(tmdbID)
    } else if let doubanID = item.doubanID, !doubanID.isEmpty, doubanID != "0" {
      resolvedSource = "douban"
      resolvedID = doubanID
    } else if let bangumiID = item.bangumiID, bangumiID > 0 {
      resolvedSource = "bangumi"
      resolvedID = String(bangumiID)
    } else if let anilistID = item.anilistID, anilistID > 0 {
      resolvedSource = "anilist"
      resolvedID = String(anilistID)
    } else {
      return nil
    }
    guard let mediaID = resolvedID else { return nil }
    let resolvedType = MediaSummaryItem.normalizeMediaType(item.type) ?? fallbackType
    let identity = NativeMediaIdentity(
      source: resolvedSource,
      mediaID: mediaID,
      type: resolvedType,
      seedTitle: item.title,
      seedPoster: item.posterPath,
      seedBackdrop: item.backdropPath
    )
    let genresSummary = item.genreNames.prefix(2).joined(separator: " / ")
    return NativeDiscoverMedia(
      id: identity.id,
      title: item.title ?? "未命名作品",
      year: item.year,
      detail: genresSummary.isEmpty
        ? item.voteAverage.flatMap { $0 > 0 ? "评分 \(String(format: "%.1f", $0))" : nil }
        : genresSummary,
      posterReference: item.posterPath,
      backdropReference: item.backdropPath,
      identity: identity
    )
  }
}

/// 媒体详情的受控来源、后端 ID 与影视类型，可选携带首帧过渡标题与海报种子，不包含任意详情 URL。
struct NativeMediaIdentity: Identifiable, Hashable, Sendable {
  let source: String
  let mediaID: String
  let type: String
  var seedTitle: String? = nil
  var seedPoster: String? = nil
  var seedBackdrop: String? = nil

  /// 路由身份覆盖主来源、媒体原生 ID 和媒体类别，避免跨轨道出现错误复用。
  var id: String { [source, mediaID, type].joined(separator: "|") }

  static func == (lhs: NativeMediaIdentity, rhs: NativeMediaIdentity) -> Bool {
    lhs.source == rhs.source && lhs.mediaID == rhs.mediaID && lhs.type == rhs.type
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(source)
    hasher.combine(mediaID)
    hasher.combine(type)
  }
}

/// 跨标签与侧边工作台可推入的受控业务路由。
enum NativeWorkspaceDestination: Hashable {
  case explore(NativeExploreSourceKind)
  case music
  case subscriptions
  case mediaLibrary
  case subscriptionsFiltered(NativeSubscriptionsPage.Filter)
  case subscribeCommunity
  case downloads
  case calendar
  case resources
  case resourcesQuery(keyword: String?)
  case history
  case historyQuery(String)
  case sites
  case messages
  case agent
  case files
  case filesTarget(storage: String?, path: String?)
  case workflows
  case settingsHub
  case systemMonitor
  case membersAndAuth(NativeMembersAndAuthPage.Tab)
  case systemModule(NativeSystemModulesPage.Domain)
  case diagnostics(NativeDiagnosticsToolsPage.Tool)
  case users
  case pluginMarket
  case appearance
  case channelAuth
  case subscribeSearchSettings
  case mediaSourceSettings
  case downloadersManage
  case mediaServersManage
  case playbackSettings
}

/// 发现导航栈只接收已加载的分区、可验证媒体身份、媒体服务器目标或受控业务页面。
/// 搜索页媒体详情路由载荷：携带海报卡片缩放转场源标识。
private struct NativeSearchMediaRoute: Hashable {
  let identity: NativeMediaIdentity
  let zoomSourceID: String?
}

private enum NativeMediaDestination: Identifiable, Hashable {
  case rail(NativeDiscoverRail)
  case media(NativeMediaIdentity, zoomSourceID: String? = nil)
  case music(NativeMusicCardItem)
  case explore(NativeExploreSourceKind)
  case workspace(NativeWorkspaceDestination)
  case mediaServer(MediaServerNavigationTarget, zoomSourceID: String? = nil)

  /// 仅当点击海报/媒体卡片打开详情页时携带对应的缩放源标识。
  var zoomSourceID: String? {
    switch self {
    case .media(_, let zoomSourceID):
      return zoomSourceID
    case .mediaServer(let target, let zoomSourceID):
      if case .detail = target { return zoomSourceID }
      return nil
    default:
      return nil
    }
  }

  /// 区分分区网格、详情、媒体服务器浏览与工作台页面路由。
  var id: String {
    switch self {
    case .rail(let rail): "rail:" + rail.id
    case .media(let identity, _): "media:" + identity.id
    case .music(let seed): "music:" + seed.id
    case .explore(let source): "explore:" + source.rawValue
    case .workspace(let dest): "workspace:\(dest.hashValue)"
    case .mediaServer(let target, _): "mediaserver:\(target.hashValue)"
    }
  }
}

/// `GET /api/v1/user/config/{key}` 统一返回值解码包装。
private struct NativeUserConfigValue<Value: Decodable & Sendable>: Decodable, Sendable {
  let value: Value?
}

/// 按实例同步并持久化后端 `/api/v1/system/global?token=moviepilot` 中的全局图片缓存开关与自定义图源域名。
@MainActor
final class NativeGlobalImageSettingsStore {
  static let shared = NativeGlobalImageSettingsStore()

  private var loadedGenerations: Set<UUID> = []
  private var inFlightTasks: [UUID: Task<APIImageSettings, Never>] = [:]
  private var cachedByInstance: [UUID: APIImageSettings] = [:]

  private init() {}

  private func defaultsKey(for instanceID: UUID) -> String {
    "mp.native.globalImageSettings.\(instanceID.uuidString)"
  }

  /// 读取当前实例已知的图片配置（优先内存，其次本地持久化快照）。
  func currentSettings(for session: NativeSession) -> APIImageSettings {
    let instanceID = session.scope.instanceID
    if let cached = cachedByInstance[instanceID] {
      if session.imageSettings != cached {
        session.updateImageSettings(cached)
      }
      return cached
    }
    if let data = UserDefaults.standard.data(forKey: defaultsKey(for: instanceID)),
      let decoded = try? JSONDecoder().decode(APIImageSettings.self, from: data)
    {
      cachedByInstance[instanceID] = decoded
      session.updateImageSettings(decoded)
      return decoded
    }
    return session.imageSettings
  }

  private func persist(_ settings: APIImageSettings, for session: NativeSession) {
    let instanceID = session.scope.instanceID
    cachedByInstance[instanceID] = settings
    session.updateImageSettings(settings)
    if let data = try? JSONEncoder().encode(settings) {
      UserDefaults.standard.set(data, forKey: defaultsKey(for: instanceID))
    }
  }

  /// 确保当前会话代次至少向后端同步一次全局图片配置；并发图片请求自动合并等待同一次查询。
  @discardableResult
  func ensureLoaded(using session: NativeSession, force: Bool = false) async -> APIImageSettings {
    let baseline = currentSettings(for: session)
    let generation = session.scope.generation
    if !force && loadedGenerations.contains(generation) {
      return baseline
    }
    if !force, let running = inFlightTasks[generation] {
      return await running.value
    }
    let task = Task<APIImageSettings, Never> { @MainActor in
      defer { self.inFlightTasks.removeValue(forKey: generation) }
      guard
        let endpoint = try? APIEndpoint(
          path: ["system", "global"],
          query: [URLQueryItem(name: "token", value: "moviepilot")]
        )
      else {
        return baseline
      }
      struct GlobalPayload: Decodable, Sendable {
        let globalImageCache: Bool?
        let tmdbImageDomain: String?
        let bangumiProxyEnable: Bool?
        let bangumiImageDomain: String?

        private enum CodingKeys: String, CodingKey {
          case globalImageCache = "GLOBAL_IMAGE_CACHE"
          case tmdbImageDomain = "TMDB_IMAGE_DOMAIN"
          case bangumiProxyEnable = "BANGUMI_PROXY_ENABLE"
          case bangumiImageDomain = "BANGUMI_IMAGE_DOMAIN"
        }
      }
      do {
        let payload = try await session.request(endpoint, as: GlobalPayload.self).value
        let updated = APIImageSettings(
          globalImageCache: payload.globalImageCache ?? baseline.globalImageCache,
          tmdbImageDomain: payload.tmdbImageDomain ?? baseline.tmdbImageDomain,
          bangumiProxyEnable: payload.bangumiProxyEnable ?? baseline.bangumiProxyEnable,
          bangumiImageDomain: payload.bangumiImageDomain ?? baseline.bangumiImageDomain
        )
        self.loadedGenerations.insert(generation)
        self.persist(updated, for: session)
        return updated
      } catch {
        // 旧版后端或管理员实例可回退读取 `/system/env`
        if session.user.isSuperuser,
          let envEndpoint = try? APIEndpoint(path: ["system", "env"]),
          let payload = try? await session.request(envEndpoint, as: GlobalPayload.self).value
        {
          let updated = APIImageSettings(
            globalImageCache: payload.globalImageCache ?? baseline.globalImageCache,
            tmdbImageDomain: payload.tmdbImageDomain ?? baseline.tmdbImageDomain,
            bangumiProxyEnable: payload.bangumiProxyEnable ?? baseline.bangumiProxyEnable,
            bangumiImageDomain: payload.bangumiImageDomain ?? baseline.bangumiImageDomain
          )
          self.loadedGenerations.insert(generation)
          self.persist(updated, for: session)
          return updated
        }
        self.loadedGenerations.insert(generation)
        return baseline
      }
    }
    inFlightTasks[generation] = task
    return await task.value
  }

  /// 在系统设置页保存成功后立即同步最新全局图片缓存开关与图源域名，并后台刷新一次 `/system/global`。
  func applySystemEnvUpdate(
    globalImageCache: Bool,
    tmdbImageDomain: String,
    bangumiProxyEnable: Bool,
    for session: NativeSession
  ) {
    var next = currentSettings(for: session)
    next.globalImageCache = globalImageCache
    next.tmdbImageDomain = APIImageSettings.normalizeTMDBDomain(tmdbImageDomain)
    next.bangumiProxyEnable = bangumiProxyEnable
    persist(next, for: session)
    Task { @MainActor in
      _ = await self.ensureLoaded(using: session, force: true)
    }
  }
}

/// 搜索结果和发现海报显示后端提供的 HTTPS 图片，优先命中同步内存缓存与本地磁盘缓存，无闪烁回显。
@MainActor
struct NativeMediaArtwork: View {
  let session: NativeSession
  let reference: String?
  let role: NativeDiscoverArtworkRole
  let maximumWidth: Int
  var useCookies: Bool = false
  var fallbackSymbol: String? = nil
  var contentMode: ContentMode = .fill
  var alignment: Alignment = .center
  var onImageResolved: ((UIImage) -> Void)? = nil
  @Environment(\.colorScheme) private var colorScheme
  @State private var image: NativeImageAsset?
  @State private var loadedKey: String?
  @State private var failedKey: String?

  /// 首帧同步读取内存缓存，命中时直接呈现海报，避免返回页面或切换标签时闪烁占位图。
  var body: some View {
    let key = cacheKey
    let resolvedImage: NativeImageAsset? =
      if loadedKey == key, let image {
        image
      } else {
        NativeMediaArtworkCache.shared.memoryImage(for: key)
      }
    let hasReference = !(reference?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    let isMissing = !hasReference || failedKey == key
    return GeometryReader { bounds in
      Group {
        if let resolvedImage {
          NativeImageView(asset: resolvedImage, contentMode: contentMode)
        } else if isMissing {
          missingPlaceholder(in: bounds.size)
        } else {
          loadingPlaceholder
        }
      }
      .frame(width: bounds.size.width, height: bounds.size.height, alignment: alignment)
      .clipped()
    }
    .petCardEdge(role == .poster || role == .continueWatching)
    .task(id: key) { await load(for: key) }
    .accessibilityHidden(true)
  }

  /// 只接受当前实例的本地库海报、背景图、剧照与分库封面路径，重建受限端点，不转发任意查询或登录凭据。
  private var localPoster: APIEndpoint? {
    Self.localArtworkEndpoint(reference, maximumWidth: maximumWidth)
  }

  /// 在已校验的本地库地址上选择足够清晰的卡片尺寸，保留原图入口。
  static func localArtworkEndpoint(_ reference: String?, maximumWidth: Int) -> APIEndpoint? {
    guard let raw = reference?.trimmingCharacters(in: .whitespacesAndNewlines),
      raw.hasPrefix("/api/v1/mediaserver/chapter-image?"),
      let parts = URLComponents(string: raw.replacingOccurrences(of: "+", with: "%20")),
      let query = parts.queryItems, query.count == 3,
      query.contains(URLQueryItem(name: "server", value: "MoviePilot Local")),
      let indexVal = query.first(where: { $0.name == "index" })?.value,
      ["-1", "-2", "-3", "-4"].contains(indexVal),
      let id = query.first(where: { $0.name == "itemid" })?.value,
      id.utf8.count == 32, id.allSatisfy({ $0.isASCII && $0.isHexDigit })
    else { return nil }
    // 先校验原始三项契约，再由当前视图选择档位。分库封面和超大预览保留原图。
    var requestQuery = query
    if indexVal != "-4", maximumWidth > 0, maximumWidth <= 1280 {
      let width = maximumWidth <= 512 ? 512 : (maximumWidth <= 768 ? 768 : 1280)
      requestQuery.append(URLQueryItem(name: "poster_width", value: String(width)))
    }
    return try? APIEndpoint(
      path: ["mediaserver", "chapter-image"], query: requestQuery, responseContract: .payload,
      maximumResponseBytes: 16 * 1024 * 1024)
  }

  /// 规范化图片地址并构造持久化缓存键（按服务器实例、用户与尺寸隔离）。
  private func normalizedURL(using settings: APIImageSettings) -> URL? {
    guard let raw = reference?.trimmingCharacters(in: .whitespacesAndNewlines),
      !raw.isEmpty, raw.utf8.count <= 16_384
    else { return nil }
    if raw.hasPrefix("/"), !raw.hasPrefix("/api/"), !raw.contains(".."), !raw.contains(" ") {
      let bucket = maximumWidth <= 500 ? "w500" : (maximumWidth <= 800 ? "w780" : "w1280")
      let domain = APIImageSettings.normalizeTMDBDomain(settings.tmdbImageDomain)
      return URL(string: "https://\(domain)/t/p/\(bucket)\(raw)")
    }
    guard var components = URLComponents(string: raw),
      let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
      components.host?.isEmpty == false,
      components.user == nil, components.password == nil
    else { return nil }
    components.fragment = nil
    if components.path.hasPrefix("/t/p/original/") {
      let bucket = maximumWidth <= 500 ? "w500" : (maximumWidth <= 800 ? "w780" : "w1280")
      components.path =
        "/t/p/\(bucket)/" + components.path.dropFirst("/t/p/original/".count)
    }
    return components.url
  }

  /// 二级缓存加载：L1 内存命中直出 → L2 本地磁盘后台解码 → 按全局图片缓存策略拉取并落盘。
  private func load(for key: String) async {
    guard (try? session.checkActive()) != nil else { return }
    if let cached = NativeMediaArtworkCache.shared.memoryImage(for: key) {
      image = cached
      loadedKey = key
      failedKey = nil
      onImageResolved?(cached.firstFrame)
      return
    }
    if loadedKey != key {
      image = nil
    }
    if failedKey == key {
      failedKey = nil
    }
    let scopeDir = NativeMediaArtworkCache.scopeDirectoryName(for: session)
    let limit = maximumWidth
    if let diskImage = await NativeMediaArtworkCache.shared.diskImage(
      for: key, scopeDir: scopeDir, limit: limit)
    {
      guard !Task.isCancelled else { return }
      image = diskImage
      loadedKey = key
      failedKey = nil
      onImageResolved?(diskImage.firstFrame)
      return
    }
    let settings = await NativeGlobalImageSettingsStore.shared.ensureLoaded(using: session)
    guard !Task.isCancelled else { return }
    let poster = localPoster
    let url = normalizedURL(using: settings)
    guard poster != nil || url != nil else {
      failedKey = key
      return
    }
    let cookiesFlag = useCookies
    let decoded = await NativeMediaArtworkCache.shared.fetchAndCache(
      key: key, scopeDir: scopeDir, limit: limit
    ) {
      if let poster {
        return try await session.requestResourcePayload(poster).value
      }
      guard let url else { throw APIError.invalidEndpoint }
      let response = try await session.requestDisplayImage(
        url, maximumWidth: limit, useCookies: cookiesFlag)
      return response.data
    }
    guard !Task.isCancelled else { return }
    guard let decoded else {
      failedKey = key
      return
    }
    image = decoded
    loadedKey = key
    failedKey = nil
    onImageResolved?(decoded.firstFrame)
  }

  /// 缓存键覆盖实例、用户、尺寸、Cookie 代理需求与图片 URL，鉴权需求改变时重新加载。
  private var cacheKey: String {
    let settings = NativeGlobalImageSettingsStore.shared.currentSettings(for: session)
    return [
      session.scope.instanceID.uuidString,
      String(session.scope.userID),
      String(maximumWidth),
      useCookies ? "cookies" : "public",
      normalizedURL(using: settings)?.absoluteString ?? reference ?? "",
    ].joined(separator: "|")
  }

  /// 图片加载中的透光骨架占位面。
  @ViewBuilder
  private var loadingPlaceholder: some View {
    if role == .logo {
      Color.clear
    } else {
      placeholderSurface
        .nativeSkeletonShimmer()
    }
  }

  /// 无图片地址或加载失败时的语义图标占位面，避免与加载中骨架混淆。
  @ViewBuilder
  private func missingPlaceholder(in size: CGSize) -> some View {
    if role == .logo {
      Color.clear
    } else {
      let iconSize: CGFloat = role == .provider
        ? min(max(min(size.width, size.height) * 0.36, 28), 44)
        : min(max(min(size.width, size.height) * 0.28, 16), 30)
      ZStack {
        placeholderSurface
        Image(systemName: missingSymbolName)
          .font(.system(size: iconSize, weight: .medium))
          .foregroundStyle(
            colorScheme == .light ? Color.primary.opacity(0.28) : Color.white.opacity(0.26))
      }
    }
  }

  /// 按图片角色返回语义缺图图标名；调用方显式指定时优先使用自定义语义图标。
  private var missingSymbolName: String {
    if let fallbackSymbol, !fallbackSymbol.isEmpty {
      return fallbackSymbol
    }
    switch role {
    case .poster: return "film"
    case .backdrop: return "photo"
    case .continueWatching: return "play.tv"
    case .provider: return "play.rectangle.on.rectangle"
    case .logo: return "sparkles"
    }
  }

  /// 中性微光玻璃底面。
  private var placeholderSurface: some View {
    let isLight = colorScheme == .light
    return Rectangle()
      .fill(
        LinearGradient(
          colors: isLight
            ? [Color.white.opacity(0.32), Color.white.opacity(0.10), Color.white.opacity(0.20)]
            : [Color.white.opacity(0.08), Color.white.opacity(0.018), Color.white.opacity(0.045)],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
      )
  }
}

/// 二级图片缓存（L1 128MB 内存 + L2 250MB 本地 Caches 磁盘 + 并发请求合并），按实例与用户隔离存储。
@MainActor
final class NativeMediaArtworkCache {
  static let shared = NativeMediaArtworkCache()

  private let images = NSCache<NSString, NativeImageAsset>()
  private var inFlight: [String: Task<NativeImageAsset?, Never>] = [:]
  private var writesSincePrune = 0
  nonisolated private static let maxDiskBytes: Int64 = 250 * 1024 * 1024
  nonisolated private static let targetDiskBytes: Int64 = 180 * 1024 * 1024

  /// 将首帧和压缩动画数据纳入统一的内存上限。
  private init() {
    images.totalCostLimit = 128 * 1024 * 1024
    images.countLimit = 600
  }

  /// 按当前实例与用户生成隔离的磁盘缓存子目录名。
  static func scopeDirectoryName(for session: NativeSession) -> String {
    "\(session.scope.instanceID.uuidString)_\(session.scope.userID)"
  }

  /// 同步读取 L1 内存缓存。
  func memoryImage(for key: String) -> NativeImageAsset? {
    images.object(forKey: key as NSString)
  }

  /// 写入 L1 内存缓存。
  func storeMemory(_ image: NativeImageAsset, for key: String) {
    let cost = image.cost
    images.setObject(image, forKey: key as NSString, cost: max(cost, 4096))
  }

  /// 后台线程读取 L2 磁盘缓存并解码缩略图，命中后同步回填 L1 内存缓存。
  func diskImage(for key: String, scopeDir: String, limit: Int) async -> NativeImageAsset? {
    let decoded: NativeImageAsset? = await Task.detached(priority: .userInitiated) {
      guard let fileURL = Self.diskFileURL(for: key, scopeDir: scopeDir),
        let data = try? Data(contentsOf: fileURL), !data.isEmpty
      else { return nil }
      // 节流 LRU 访问时间写盘：6 小时内已更新过 mtime 时跳过额外磁盘元数据写入，减少主界面滚动 I/O。
      let now = Date()
      let mtime =
        (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?
        .contentModificationDate
      if mtime == nil || now.timeIntervalSince(mtime ?? .distantPast) > 21_600 {
        try? FileManager.default.setAttributes(
          [.modificationDate: now], ofItemAtPath: fileURL.path)
      }
      return Self.decodeThumbnail(data, limit: limit)
    }.value
    if let decoded {
      storeMemory(decoded, for: key)
    }
    return decoded
  }

  /// 合并同一缓存键的并发网络请求，成功后后台落盘并写入 L1 内存缓存。
  func fetchAndCache(
    key: String,
    scopeDir: String,
    limit: Int,
    fetcher: @escaping @Sendable () async throws -> Data
  ) async -> NativeImageAsset? {
    if let cached = memoryImage(for: key) { return cached }
    if let existing = inFlight[key] {
      return await existing.value
    }
    let task = Task<NativeImageAsset?, Never> {
      do {
        let data = try await fetcher()
        guard !Task.isCancelled, !data.isEmpty else { return nil }
        let decoded: NativeImageAsset? = await Task.detached(priority: .userInitiated) {
          if let fileURL = Self.diskFileURL(for: key, scopeDir: scopeDir) {
            let dir = fileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
          }
          return Self.decodeThumbnail(data, limit: limit)
        }.value
        guard !Task.isCancelled else { return nil }
        if let decoded {
          self.storeMemory(decoded, for: key)
          self.schedulePruneIfNeeded(scopeDir: scopeDir)
        }
        return decoded
      } catch {
        return nil
      }
    }
    inFlight[key] = task
    let result = await task.value
    inFlight.removeValue(forKey: key)
    return result
  }

  /// 仅清空内存缓存（切换服务器时使用）。
  func clearMemory() {
    images.removeAllObjects()
    for task in inFlight.values { task.cancel() }
    inFlight.removeAll()
  }

  /// 退出登录或手动清理时移除当前用户对应的内存与本地磁盘图片缓存。
  func clearSession(_ session: NativeSession) {
    clearMemory()
    let scopeDir = Self.scopeDirectoryName(for: session)
    Task.detached(priority: .utility) {
      if let dir = Self.cacheDirectory(scopeDir: scopeDir) {
        try? FileManager.default.removeItem(at: dir)
      }
    }
  }

  /// 统计当前用户本地磁盘图片缓存占用字节数，供设置页「本地缓存清理」展示。
  func diskCacheSizeBytes(for session: NativeSession) async -> Int64 {
    let scopeDir = Self.scopeDirectoryName(for: session)
    return await Task.detached(priority: .utility) {
      guard let dir = Self.cacheDirectory(scopeDir: scopeDir),
        let urls = try? FileManager.default.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: [.fileSizeKey], options: .skipsHiddenFiles)
      else { return 0 }
      var total: Int64 = 0
      for url in urls {
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
          total += Int64(size)
        }
      }
      return total
    }.value
  }

  /// 定期在后台裁剪超出 250MB 上限的旧磁盘图片缓存。
  private func schedulePruneIfNeeded(scopeDir: String) {
    writesSincePrune += 1
    guard writesSincePrune >= 40 else { return }
    writesSincePrune = 0
    Task.detached(priority: .utility) {
      Self.pruneDiskCache(scopeDir: scopeDir)
    }
  }

  /// 按实例与用户隔离持久化图片目录。
  nonisolated private static func cacheDirectory(scopeDir: String) -> URL? {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent("MoviePilotImageCache", isDirectory: true)
      .appendingPathComponent(scopeDir, isDirectory: true)
  }

  /// 对包含 URL 的缓存键散列后落盘。
  nonisolated private static func diskFileURL(for key: String, scopeDir: String) -> URL? {
    guard let dir = cacheDirectory(scopeDir: scopeDir) else { return nil }
    let digest = SHA256.hash(data: Data(key.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return dir.appendingPathComponent("\(hex).img")
  }

  /// 保留动画字节及首帧，后续帧由可见组件按需解码。
  nonisolated static func decodeThumbnail(_ data: Data, limit: Int) -> NativeImageAsset? {
    NativeImageAsset(data: data, limit: limit)
  }

  /// 根据最后访问时间回收旧缓存，保留近期图片。
  nonisolated private static func pruneDiskCache(scopeDir: String) {
    guard let dir = cacheDirectory(scopeDir: scopeDir),
      let urls = try? FileManager.default.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
        options: .skipsHiddenFiles)
    else { return }
    var totalSize: Int64 = 0
    var records: [(url: URL, date: Date, size: Int64)] = []
    for url in urls {
      guard
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
      else { continue }
      let size = Int64(values.fileSize ?? 0)
      totalSize += size
      records.append((url, values.contentModificationDate ?? .distantPast, size))
    }
    guard totalSize > maxDiskBytes else { return }
    records.sort { $0.date < $1.date }
    for item in records {
      try? FileManager.default.removeItem(at: item.url)
      totalSize -= item.size
      if totalSize <= targetDiskBytes { break }
    }
  }
}

/// 会话级页面数据缓存：页面切换与再次进入时首帧直出缓存并静默跳过加载过程，下拉刷新可强制重拉。
@MainActor
final class NativePageDataCache {
  static let shared = NativePageDataCache()

  private struct Entry {
    let value: Any
    let storedAt: Date
  }

  private var entries: [String: Entry] = [:]
  private var activeOwner: String?

  private init() {}

  private func ensureOwner(for session: NativeSession) {
    let owner = "\(session.scope.instanceID.uuidString)|\(session.scope.userID)"
    if activeOwner != owner {
      entries.removeAll()
      activeOwner = owner
    }
  }

  /// 读取当前实例与账号作用域内的缓存快照。
  func get<T>(_ key: String, session: NativeSession) -> T? {
    ensureOwner(for: session)
    return entries[key]?.value as? T
  }

  /// 缓存是否存在且仍在保鲜窗口内（默认 5 分钟）。
  func isFresh(_ key: String, session: NativeSession, maxAge: TimeInterval = 300) -> Bool {
    ensureOwner(for: session)
    guard let entry = entries[key] else { return false }
    return Date().timeIntervalSince(entry.storedAt) < maxAge
  }

  /// 写入当前实例与账号作用域内的缓存快照。
  func set<T>(_ value: T, for key: String, session: NativeSession) {
    ensureOwner(for: session)
    entries[key] = Entry(value: value, storedAt: Date())
  }

  /// 移除指定缓存键。
  func remove(_ key: String, session: NativeSession) {
    ensureOwner(for: session)
    entries.removeValue(forKey: key)
  }

  /// 按前缀批量移除当前实例与账号作用域内的缓存条目（例如媒体服务器切换后失效所有详情与库缓存）。
  func removeAll(withPrefix prefix: String, session: NativeSession) {
    ensureOwner(for: session)
    entries = entries.filter { !$0.key.hasPrefix(prefix) }
  }

  /// 切换服务器或退出登录时清空全部页面缓存。
  func clearAll() {
    entries.removeAll()
    activeOwner = nil
    NativeSourceCatalogCache.shared.clearAll()
  }
}

/// 媒体源目录（`/api/v1/media/source`）与扩展发现源（`/api/v1/discover/source`）的 60 秒短时缓存与并发去重中心，
/// 避免在搜索与探索页面间来回切换时反复请求相同目录。
@MainActor
final class NativeSourceCatalogCache {
  static let shared = NativeSourceCatalogCache()

  private struct Entry {
    let scope: NativeSessionScope
    let data: Data
    let storedAt: Date
  }

  private var entries: [String: Entry] = [:]
  private var inFlight: [String: Task<Data?, Never>] = [:]
  private static let ttl: TimeInterval = 60

  private init() {}

  /// 读取并解码 `/api/v1/media/source`（60 秒保鲜窗口 + 并发合并）。
  func mediaSources<Value: Decodable & Sendable>(
    session: NativeSession,
    as type: Value.Type,
    requiring permission: PermissionRequirement? = nil,
    forceRefresh: Bool = false
  ) async -> Value? {
    await fetchDecoded(
      path: ["media", "source"],
      session: session,
      as: type,
      requiring: permission,
      forceRefresh: forceRefresh
    )
  }

  /// 读取并解码 `/api/v1/discover/source`（60 秒保鲜窗口 + 并发合并）。
  func discoverSources<Value: Decodable & Sendable>(
    session: NativeSession,
    as type: Value.Type,
    requiring permission: PermissionRequirement? = nil,
    forceRefresh: Bool = false
  ) async -> Value? {
    await fetchDecoded(
      path: ["discover", "source"],
      session: session,
      as: type,
      requiring: permission,
      forceRefresh: forceRefresh
    )
  }

  /// 登出或切换实例时立即清空目录缓存与在途请求。
  func clearAll() {
    entries.removeAll()
    for task in inFlight.values { task.cancel() }
    inFlight.removeAll()
  }

  private func fetchDecoded<Value: Decodable & Sendable>(
    path: [String],
    session: NativeSession,
    as type: Value.Type,
    requiring permission: PermissionRequirement?,
    forceRefresh: Bool
  ) async -> Value? {
    let scope = session.scope
    let key =
      "\(scope.instanceID.uuidString)|\(scope.generation.uuidString)|\(path.joined(separator: "/"))"
    if !forceRefresh,
      let cached = entries[key],
      cached.scope == scope,
      Date().timeIntervalSince(cached.storedAt) < Self.ttl,
      let decoded = Self.decodeEnvelopeOrDirect(type, from: cached.data)
    {
      return decoded
    }
    let data: Data?
    if !forceRefresh, let running = inFlight[key] {
      data = await running.value
    } else {
      let task = Task<Data?, Never> { @MainActor in
        defer { self.inFlight.removeValue(forKey: key) }
        guard
          let endpoint = try? APIEndpoint(path: path, responseContract: .payload),
          let raw = try? await session.requestPayload(endpoint, requiring: permission).value
        else { return nil }
        self.entries[key] = Entry(scope: scope, data: raw, storedAt: Date())
        return raw
      }
      inFlight[key] = task
      data = await task.value
    }
    guard let data else { return nil }
    return Self.decodeEnvelopeOrDirect(type, from: data)
  }

  private struct ResponseEnvelope<Value: Decodable>: Decodable {
    let success: Bool
    let data: Value
  }

  private static func decodeEnvelopeOrDirect<Value: Decodable>(
    _ type: Value.Type, from data: Data
  ) -> Value? {
    let decoder = JSONDecoder()
    if let env = try? decoder.decode(ResponseEnvelope<Value>.self, from: data), env.success {
      return env.data
    }
    return try? decoder.decode(type, from: data)
  }
}

/// 通过代理包装底层 UITabBarController，在重复点击已激活标签或点击右下角动态自定义按钮时返回 `false`，并在 iOS 26 以下 iPhone 彻底隐藏系统灰底 `UITabBar`。
private struct NativeTabBarReselectInterceptor: UIViewControllerRepresentable {
  let hidesSystemTabBar: Bool
  let shouldInterceptReselect: () -> Bool
  let onReselect: () -> Void
  let shouldInterceptTrailingTab: () -> Bool
  let onSelectTrailingTab: () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(
      hidesSystemTabBar: hidesSystemTabBar,
      shouldInterceptReselect: shouldInterceptReselect,
      onReselect: onReselect,
      shouldInterceptTrailingTab: shouldInterceptTrailingTab,
      onSelectTrailingTab: onSelectTrailingTab
    )
  }

  func makeUIViewController(context: Context) -> InterceptorHostController {
    let controller = InterceptorHostController()
    controller.onAttach = { [weak coordinator = context.coordinator] tabBarController in
      coordinator?.attach(to: tabBarController)
    }
    return controller
  }

  func updateUIViewController(_ uiViewController: InterceptorHostController, context: Context) {
    context.coordinator.hidesSystemTabBar = hidesSystemTabBar
    context.coordinator.shouldInterceptReselect = shouldInterceptReselect
    context.coordinator.onReselect = onReselect
    context.coordinator.shouldInterceptTrailingTab = shouldInterceptTrailingTab
    context.coordinator.onSelectTrailingTab = onSelectTrailingTab
    if let tabBarController = uiViewController.findTabBarController() {
      context.coordinator.attach(to: tabBarController)
    }
  }

  final class InterceptorHostController: UIViewController {
    var onAttach: ((UITabBarController) -> Void)?

    override func viewWillAppear(_ animated: Bool) {
      super.viewWillAppear(animated)
      attachIfPossible()
    }

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      attachIfPossible()
    }

    override func viewWillLayoutSubviews() {
      super.viewWillLayoutSubviews()
      attachIfPossible()
    }

    override func didMove(toParent parent: UIViewController?) {
      super.didMove(toParent: parent)
      attachIfPossible()
    }

    func findTabBarController() -> UITabBarController? {
      if let direct = tabBarController { return direct }
      var cursor: UIViewController? = parent
      while let current = cursor {
        if let tab = current as? UITabBarController { return tab }
        if let tab = current.tabBarController { return tab }
        cursor = current.parent
      }
      return nil
    }

    private func attachIfPossible() {
      if let tabBarController = findTabBarController() {
        onAttach?(tabBarController)
      }
    }
  }

  @MainActor
  final class Coordinator: NSObject, UITabBarControllerDelegate {
    var hidesSystemTabBar: Bool
    var shouldInterceptReselect: () -> Bool
    var onReselect: () -> Void
    var shouldInterceptTrailingTab: () -> Bool
    var onSelectTrailingTab: () -> Void
    private weak var observedTabBarController: UITabBarController?
    private weak var originalDelegate: (any UITabBarControllerDelegate)?
    private var hiddenObservation: NSKeyValueObservation?

    init(
      hidesSystemTabBar: Bool,
      shouldInterceptReselect: @escaping () -> Bool,
      onReselect: @escaping () -> Void,
      shouldInterceptTrailingTab: @escaping () -> Bool,
      onSelectTrailingTab: @escaping () -> Void
    ) {
      self.hidesSystemTabBar = hidesSystemTabBar
      self.shouldInterceptReselect = shouldInterceptReselect
      self.onReselect = onReselect
      self.shouldInterceptTrailingTab = shouldInterceptTrailingTab
      self.onSelectTrailingTab = onSelectTrailingTab
    }

    private static func enforceHiddenTabBar(_ tabBar: UITabBar) {
      if !tabBar.isHidden { tabBar.isHidden = true }
      if tabBar.alpha != 0 { tabBar.alpha = 0 }
      if tabBar.isUserInteractionEnabled { tabBar.isUserInteractionEnabled = false }
      if !tabBar.accessibilityElementsHidden { tabBar.accessibilityElementsHidden = true }
    }

    func attach(to tabBarController: UITabBarController) {
      if hidesSystemTabBar {
        Self.enforceHiddenTabBar(tabBarController.tabBar)
        if observedTabBarController !== tabBarController || hiddenObservation == nil {
          hiddenObservation = tabBarController.tabBar.observe(\.isHidden, options: [.new]) {
            tabBar, _ in
            MainActor.assumeIsolated {
              if !tabBar.isHidden {
                Self.enforceHiddenTabBar(tabBar)
              }
            }
          }
        }
      } else {
        hiddenObservation = nil
      }

      if let existing = tabBarController.delegate as? Coordinator {
        // 复用已挂载的代理实例并就地刷新回调，绝不在多标签切换期间反复改写 delegate，彻底杜绝 iPad sidebarAdaptable 下的重布局乒乓死循环。
        existing.hidesSystemTabBar = hidesSystemTabBar
        existing.shouldInterceptReselect = shouldInterceptReselect
        existing.onReselect = onReselect
        existing.shouldInterceptTrailingTab = shouldInterceptTrailingTab
        existing.onSelectTrailingTab = onSelectTrailingTab
        observedTabBarController = tabBarController
        return
      }
      if let existing = tabBarController.delegate {
        originalDelegate = existing
      }
      observedTabBarController = tabBarController
      tabBarController.delegate = self
    }

    func tabBarController(
      _ tabBarController: UITabBarController,
      shouldSelect viewController: UIViewController
    ) -> Bool {
      if viewController === tabBarController.selectedViewController,
        shouldInterceptReselect()
      {
        onReselect()
        return false
      }
      if shouldInterceptTrailingTab() {
        let isSearchTrailingItem =
          viewController.tabBarItem.accessibilityIdentifier == "native-v2-search-tab-item"
          || (!NativeDeviceLayout.isIPad
            && viewController === tabBarController.viewControllers?.last)
        if isSearchTrailingItem {
          onSelectTrailingTab()
          return false
        }
      }
      return originalDelegate?.tabBarController?(tabBarController, shouldSelect: viewController)
        ?? true
    }

    override func responds(to aSelector: Selector!) -> Bool {
      if super.responds(to: aSelector) { return true }
      return originalDelegate?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
      if let originalDelegate, originalDelegate.responds(to: aSelector) {
        return originalDelegate
      }
      return super.forwardingTarget(for: aSelector)
    }
  }
}

/// 发现页豆瓣热门音乐推荐解码投影。
private struct NativeDiscoverMusicItem: Decodable, Sendable {
  let mediaSource: String?
  let mediaID: String?
  let albumID: String?
  let releaseID: String?
  let title: String?
  let artist: String?
  let artists: [String]?
  let artistIDs: [String]?
  let year: NativeMediaServerScalar?
  let coverURL: String?
  let posterPath: String?
  let rating: Double?
  let voteAverage: Double?

  func toMusicCardItem() -> NativeMusicCardItem? {
    guard let title, !title.isEmpty else { return nil }
    let source = mediaSource?.isEmpty == false ? mediaSource! : "doubanmusic"
    let primaryID = mediaID?.isEmpty == false ? mediaID! : (albumID ?? "")
    let lookupID = albumID?.isEmpty == false ? albumID! : primaryID
    guard !primaryID.isEmpty else { return nil }
    let score = (rating ?? 0) > 0 ? rating : voteAverage
    return NativeMusicCardItem(
      id: "\(source)|\(primaryID)",
      mediaSource: source,
      mediaID: primaryID,
      albumLookupID: lookupID,
      releaseID: releaseID,
      title: title,
      artist: artist ?? artists?.first,
      artistID: artistIDs?.first,
      yearText: year?.value,
      coverReference: coverURL ?? posterPath,
      ratingText: score.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
    )
  }

  private enum CodingKeys: String, CodingKey {
    case title, artist, artists, year, rating
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case albumID = "album_id"
    case releaseID = "musicbrainz_release_id"
    case artistIDs = "artist_ids"
    case coverURL = "cover_url"
    case posterPath = "poster_path"
    case voteAverage = "vote_average"
  }
}

/// 发现接口只反序列化详情首屏需要的字段，不将完整外部 JSON 塞进 SwiftUI。
private struct NativeDiscoverAPIItem: Decodable, Sendable {
  let mediaSource: String?
  let mediaID: String?
  let tmdbID: Int?
  let imdbID: String?
  let doubanID: String?
  let bangumiID: Int?
  let anilistID: Int?
  let type: String?
  let title: String?
  let year: String?
  let releaseDate: String?
  let posterPath: String?
  let backdropPath: String?
  let logoPath: String?
  let logoLanguage: String?
  let originalLanguage: String?
  let overview: String?
  let voteAverage: Double?
  let genres: [MediaNamedTag]?

  /// 提取可读风格名称用于主视觉与趋势横卡副标。
  var genreNames: [String] {
    (genres ?? []).compactMap(\.name).filter { !$0.isEmpty }
  }

  /// 映射 MoviePilot MediaInfo 的稳定后端字段。
  private enum CodingKeys: String, CodingKey {
    case type, title, year, overview, genres
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case tmdbID = "tmdb_id"
    case imdbID = "imdb_id"
    case doubanID = "douban_id"
    case bangumiID = "bangumi_id"
    case anilistID = "anilist_id"
    case releaseDate = "release_date"
    case posterPath = "poster_path"
    case backdropPath = "backdrop_path"
    case logoPath = "logo_path"
    case logoLanguage = "logo_language"
    case originalLanguage = "original_language"
    case voteAverage = "vote_average"
  }
}

/// 媒体服务器标量兼容字符串与整数 ID，避免不同服务器类型解码失败。
struct NativeMediaServerScalar: Decodable, Sendable {
  let value: String

  /// 仅接受字符串或整数标量，拒绝嵌套结构。
  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let text = try? container.decode(String.self) {
      value = text
    } else {
      value = try String(container.decode(Int64.self))
    }
  }
}

/// 媒体服务器名称与类型摘要。
private struct NativeMediaServerClient: Decodable, Sendable {
  let name: String?
  let type: String?
}

/// 媒体服务器继续观看与最新入库条目的精简投影。
struct NativeMediaServerPlayItem: Decodable, Sendable {
  let id: NativeMediaServerScalar?
  let itemID: NativeMediaServerScalar?
  let server: String?
  let serverType: String?
  let type: String?
  let title: String?
  let subtitle: String?
  let year: NativeMediaServerScalar?
  let image: String?
  let backdrop: String?
  let thumb: String?
  let genres: [String]?
  /// 不在客户端保存媒体服务器凭据，仅把鉴权需求传给同源图片代理。
  let useCookies: Bool?
  let percent: Double?
  let itemType: String?
  let played: Bool?
  let unplayedCount: Int?
  let favorite: Bool?

  /// 判断条目是否属于音乐或音频内容（继续观看栏目仅展示影视条目）。
  var isMusicItem: Bool {
    let musicTypes: Set<String> = [
      "音乐", "音频", "music", "audio", "musicalbum", "musicartist", "track",
    ]
    let candidates = [type, itemType].compactMap {
      $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    if candidates.contains(where: { musicTypes.contains($0) }) {
      return true
    }
    return serverType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "navidrome"
  }

  /// 多服同号时以配置的实例名区分卡片。接口返回的 0.5 和 1 分别表示 0.5% 和 1%。
  func continueWatching(on client: String) -> NativeDiscoverProgress? {
    guard !isMusicItem, let title, !title.isEmpty else { return nil }
    let rawID = itemID?.value ?? id?.value
    let source = client.isEmpty ? (server ?? client) : client
    let media = NativeDiscoverMedia(
      id: "playing|\(source.utf8.count):\(source)|\(rawID ?? title)",
      title: title, year: year?.value, detail: subtitle, posterReference: image,
      useCookies: useCookies ?? false, mediaServerItemID: rawID,
      mediaServerName: source, mediaServerItemType: type,
      watchState: MediaServerWatchState(
        itemType: itemType ?? type, played: played, unplayedCount: unplayedCount),
      isFavorited: favorite == true)
    return NativeDiscoverProgress(
      media: media, progress: (percent ?? 0) / 100, itemID: rawID, server: source)
  }

  /// 映射 MediaServerPlayItem 的稳定字段。
  private enum CodingKeys: String, CodingKey {
    case id, server, type, title, subtitle, year, image, backdrop, thumb, genres, percent, played, favorite
    case itemID = "item_id"
    case serverType = "server_type"
    case useCookies = "use_cookies"
    case itemType = "item_type"
    case unplayedCount = "unplayed_count"
  }
}

/// 媒体服务器媒体库摘要投影。
private struct NativeMediaServerLibrary: Decodable, Sendable {
  let id: NativeMediaServerScalar?
  let itemID: NativeMediaServerScalar?
  let server: String?
  let name: String?
  let type: String?
  let itemCount: Int?
  let image: String?
  let imageList: [String]?
  /// 主封面与封面列表共用后端提供的图片鉴权标记。
  let useCookies: Bool?
  let link: String?
  let serverType: String?
  let serverID: NativeMediaServerScalar?

  /// 映射 MediaServerLibrary 的稳定字段。
  private enum CodingKeys: String, CodingKey {
    case id, server, name, type, image, link
    case itemID = "item_id"
    case itemCount = "item_count"
    case imageList = "image_list"
    case useCookies = "use_cookies"
    case serverType = "server_type"
    case serverID = "server_id"
  }
}

/// 发现页媒体库深度链接跳转器（对标 Web `appDeepLink.ts`：优先拉起 Emby / Jellyfin / Plex / 飞牛影视等 iOS 客户端 App，未安装时自动回退网页链接）。
@MainActor
private enum NativeMediaServerAppLauncher {
  static func openLibrary(_ provider: NativeDiscoverProvider) {
    let playURLString = normalizedPlayURL(for: provider)
    let detectedType = detectServerType(serverType: provider.serverType, playURL: playURLString)
    let deepLinkString = buildDeepLink(
      serverType: detectedType, playURL: playURLString, provider: provider)

    if let deepLinkString, let deepLinkURL = URL(string: deepLinkString) {
      UIApplication.shared.open(deepLinkURL, options: [:]) { opened in
        if !opened, let playURLString, let webURL = URL(string: playURLString) {
          UIApplication.shared.open(webURL, options: [:], completionHandler: nil)
        }
      }
      return
    }
    if let playURLString, let webURL = URL(string: playURLString) {
      UIApplication.shared.open(webURL, options: [:], completionHandler: nil)
    }
  }

  private static func validValue(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else { return nil }
    let lower = trimmed.lowercased()
    if ["none", "null", "undefined"].contains(lower) { return nil }
    return trimmed
  }

  private static func detectServerType(serverType: String?, playURL: String?) -> String? {
    if let raw = validValue(serverType)?.lowercased() {
      if ["plex", "jellyfin", "emby", "zspace", "trimemedia"].contains(raw) {
        return raw
      }
    }
    guard let lower = playURL?.lowercased() else { return nil }
    if lower.contains("plex") || lower.contains("plex.tv") { return "plex" }
    if lower.contains("jellyfin") { return "jellyfin" }
    if lower.contains("emby") { return "emby" }
    if lower.contains("zspace") { return "zspace" }
    if lower.contains("trimemedia") { return "trimemedia" }
    return nil
  }

  private static func normalizedPlayURL(for provider: NativeDiscoverProvider) -> String? {
    guard let rawLink = validValue(provider.link) else { return nil }
    let lowerType = validValue(provider.serverType)?.lowercased()
    guard lowerType == "emby" || lowerType == "zspace" else { return rawLink }
    guard let hashIdx = rawLink.firstIndex(of: "#") else { return rawLink }
    let basePart = String(rawLink[..<hashIdx])
    let hashPart = String(rawLink[rawLink.index(after: hashIdx)...])
    guard let qIdx = hashPart.firstIndex(of: "?") else { return rawLink }
    let hashPath = String(hashPart[..<qIdx])
    let queryString = String(hashPart[hashPart.index(after: qIdx)...])
    var components = URLComponents()
    components.percentEncodedQuery = queryString
    var items = components.queryItems ?? []

    func setParam(_ name: String, _ value: String) {
      if let i = items.firstIndex(where: { $0.name == name }) {
        items[i].value = value
      } else {
        items.append(URLQueryItem(name: name, value: value))
      }
    }

    if let itemID = validValue(provider.itemID) {
      if hashPath.contains("/item") || items.contains(where: { $0.name == "id" }) {
        setParam("id", itemID)
      }
      if hashPath.contains("/videos") || items.contains(where: { $0.name == "parentId" }) {
        setParam("parentId", itemID)
      }
    }
    if let serverID = validValue(provider.serverID) {
      setParam("serverId", serverID)
    } else {
      items.removeAll { $0.name == "serverId" && validValue($0.value) == nil }
    }
    components.queryItems = items
    let updatedQuery = components.percentEncodedQuery ?? queryString
    return "\(basePart)#\(hashPath)?\(updatedQuery)"
  }

  private static func buildDeepLink(
    serverType: String?, playURL: String?, provider: NativeDiscoverProvider
  ) -> String? {
    guard let serverType else { return nil }
    switch serverType {
    case "emby", "zspace":
      return buildEmbyDeepLink(playURL: playURL, provider: provider)
    case "jellyfin":
      return buildJellyfinDeepLink(playURL: playURL, provider: provider)
    case "plex":
      return buildPlexDeepLink(playURL: playURL)
    case "trimemedia":
      return buildTrimemediaDeepLink(playURL: playURL, provider: provider)
    default:
      return nil
    }
  }

  private static func hostPort(from playURL: String?) -> String? {
    guard let playURL, let url = URL(string: playURL), let host = url.host else { return nil }
    if let port = url.port { return "\(host):\(port)" }
    return host
  }

  private static func firstCapture(_ pattern: String, in text: String) -> String? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let ns = text as NSString
    guard
      let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
      match.numberOfRanges >= 2
    else { return nil }
    let r = match.range(at: 1)
    guard r.location != NSNotFound else { return nil }
    return validValue(ns.substring(with: r))
  }

  /// iOS Emby 官方深度链接格式：`emby://items?serverId={SERVER_ID}&itemId={ITEM_ID}`
  private static func buildEmbyDeepLink(
    playURL: String?, provider: NativeDiscoverProvider
  ) -> String {
    var mediaID = validValue(provider.itemID)
    var serverID = validValue(provider.serverID)
    if let playURL {
      if mediaID == nil {
        mediaID =
          firstCapture(#"[?&]parentId=([^&#]+)"#, in: playURL)
          ?? firstCapture(#"[?&]id=([^&#]+)"#, in: playURL)
          ?? firstCapture(#"/items?/([^/?#]+)"#, in: playURL)
      }
      if serverID == nil {
        serverID = firstCapture(#"[?&]serverId=([^&#]+)"#, in: playURL)
      }
    }
    if let mediaID {
      let encodedMedia =
        mediaID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? mediaID
      if let serverID {
        let encodedServer =
          serverID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? serverID
        return "emby://items?serverId=\(encodedServer)&itemId=\(encodedMedia)"
      }
      return "emby://items?itemId=\(encodedMedia)"
    }
    if let host = hostPort(from: playURL) { return "emby://\(host)" }
    return "emby://"
  }

  /// Jellyfin 深度链接格式：`jellyfin://{host}/library/{libraryId}` 或 `jellyfin://{host}/item/{mediaId}`
  private static func buildJellyfinDeepLink(
    playURL: String?, provider: NativeDiscoverProvider
  ) -> String {
    let host = hostPort(from: playURL) ?? ""
    var libraryID = validValue(provider.itemID)
    var mediaID: String?
    var serverID = validValue(provider.serverID)
    if let playURL {
      if let libMatch = firstCapture(#"[?&]topParentId=([^&#]+)"#, in: playURL) {
        libraryID = libMatch
      }
      if let detailID = firstCapture(#"/details\?id=([^&#]+)"#, in: playURL) {
        mediaID = detailID
      }
      if serverID == nil {
        serverID = firstCapture(#"[?&]serverId=([^&#]+)"#, in: playURL)
      }
    }
    if let mediaID, !host.isEmpty {
      var link = "jellyfin://\(host)/item/\(mediaID)"
      if let serverID { link += "?serverId=\(serverID)" }
      return link
    }
    if let libraryID, !host.isEmpty {
      return "jellyfin://\(host)/library/\(libraryID)"
    }
    return host.isEmpty ? "jellyfin://" : "jellyfin://\(host)"
  }

  /// Plex 深度链接格式：`plex://library/sections/{sectionId}/all` 或 `plex://play/?metadataKey=...`
  private static func buildPlexDeepLink(playURL: String?) -> String {
    guard let playURL else { return "plex://" }
    let token = firstCapture(#"X-Plex-Token=([^&#]+)"#, in: playURL)
    if let sectionMatch = firstCapture(#"source=[^&#]*section%2F(\d+)"#, in: playURL)
      ?? firstCapture(#"source=[^&#]*section/(\d+)"#, in: playURL)
      ?? firstCapture(#"source=(\d+)"#, in: playURL)
    {
      var link = "plex://library/sections/\(sectionMatch)/all"
      if let token { link += "?X-Plex-Token=\(token)" }
      return link
    }
    if let serverID = firstCapture(#"/server/([^/]+)/details"#, in: playURL),
      let keyVal = firstCapture(#"[?&]key=([^&#]+)"#, in: playURL)
    {
      let mediaID = firstCapture(#"/library/metadata/(\d+)"#, in: keyVal) ?? keyVal
      var link = "plex://play/?metadataKey=/library/metadata/\(mediaID)&server=\(serverID)"
      if let token { link += "&X-Plex-Token=\(token)" }
      return link
    }
    var fallback = "plex://library/sections"
    if let token { fallback += "?X-Plex-Token=\(token)" }
    return fallback
  }

  /// 飞牛影视深度链接格式：`trimemedia://{host}/item/{mediaId}` 或 `trimemedia://{host}`
  private static func buildTrimemediaDeepLink(
    playURL: String?, provider: NativeDiscoverProvider
  ) -> String {
    let host = hostPort(from: playURL) ?? ""
    let mediaID =
      playURL.flatMap {
        firstCapture(#"/item/([^/?#]+)"#, in: $0) ?? firstCapture(#"[?&]id=([^&#]+)"#, in: $0)
      } ?? validValue(provider.itemID)
    if let mediaID, !host.isEmpty {
      return "trimemedia://\(host)/item/\(mediaID)"
    }
    return host.isEmpty ? "trimemedia://" : "trimemedia://\(host)"
  }
}

// MARK: - 媒体库入库状态批量查询与绿色对勾角标（对齐 Web `POST /api/v1/media/status` + `ExistIcon.vue`）

/// 已启用媒体服务器客户端条目（含外部服务器与内置本地媒体库）。
struct NativeActiveMediaServerClient: Decodable, Sendable {
  let name: String
  let type: String

  var isLocal: Bool {
    name == LocalPlaybackOutbox.server || type.lowercased() == "local"
  }
}

/// 本地媒体库入库状态批量查询与缓存中心：将同一屏可见海报卡片在 30ms 窗口内自动合并为最多 50 项的单次 `POST /api/v1/media/status` 请求。
@MainActor
final class NativeMediaLibraryStatusStore {
  static let shared = NativeMediaLibraryStatusStore()

  private struct QueryPayload: Encodable, Sendable {
    let mediaSource: String?
    let mediaID: String?
    let title: String?
    let year: String?
    let mtype: String?

    private enum CodingKeys: String, CodingKey {
      case title, year, mtype
      case mediaSource = "media_source"
      case mediaID = "media_id"
    }
  }

  private struct StatusResult: Decodable, Sendable {
    let itemID: String?
    let server: String?
    private enum CodingKeys: String, CodingKey {
      case itemID = "item_id"
      case server
    }
  }

  private struct LocalSearchItem: Decodable, Sendable {
    let id: String?
    let itemID: String?
    let title: String?
    let year: String?
    let type: String?
    let server: String?

    private enum CodingKeys: String, CodingKey {
      case id, title, year, type, server
      case itemID = "item_id"
    }

    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      func lossy(_ key: CodingKeys) -> String? {
        if let str = try? container.decode(String.self, forKey: key) { return str }
        if let num = try? container.decode(Int.self, forKey: key) { return String(num) }
        return nil
      }
      id = lossy(.id)
      itemID = lossy(.itemID)
      title = lossy(.title)
      year = lossy(.year)
      type = lossy(.type)
      server = lossy(.server)
    }
  }

  private struct LocalSearchEnvelope: Decodable, Sendable {
    let items: [LocalSearchItem]
    private enum CodingKeys: String, CodingKey { case data }
    init(from decoder: Decoder) throws {
      if let direct = try? [LocalSearchItem](from: decoder) {
        items = direct
        return
      }
      let container = try decoder.container(keyedBy: CodingKeys.self)
      items = (try? container.decode([LocalSearchItem].self, forKey: .data)) ?? []
    }
  }

  private struct CacheEntry {
    let exists: Bool
    let expiresAt: Date
  }

  private struct ActiveClientsEntry {
    let scopeKey: String
    let clients: [NativeActiveMediaServerClient]
    let expiresAt: Date
  }

  private struct PendingItem {
    let key: String
    let payload: QueryPayload
    let continuation: CheckedContinuation<Bool, Never>
  }

  private var cache: [String: CacheEntry] = [:]
  private var activeClientsCache: ActiveClientsEntry?
  private var pendingByScope: [String: (session: NativeSession, items: [PendingItem])] = [:]
  private var flushTasks: [String: Task<Void, Never>] = [:]

  private init() {}

  /// 同步读取未过期的本地入库状态缓存（避免卡片滑动复用闪烁）。
  func cachedExists(
    session: NativeSession,
    source: String?,
    mediaID: String?,
    title: String?,
    year: String?,
    type: String?
  ) -> Bool? {
    let normalized = Self.normalizeQuery(
      source: source, mediaID: mediaID, title: title, year: year, type: type)
    guard let key = Self.cacheKey(session: session, payload: normalized) else { return false }
    guard let entry = cache[key], entry.expiresAt > Date() else { return nil }
    return entry.exists
  }

  /// 查询单张媒体卡片是否已存在于本地媒体库（自动合并同帧卡片并按会话缓存 3 分钟）。
  func checkExists(
    session: NativeSession,
    source: String?,
    mediaID: String?,
    title: String?,
    year: String?,
    type: String?
  ) async -> Bool {
    let rawType = (type ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if rawType == "音乐" || rawType.lowercased() == "music" { return false }
    let payload = Self.normalizeQuery(
      source: source, mediaID: mediaID, title: title, year: year, type: type)
    guard let key = Self.cacheKey(session: session, payload: payload) else { return false }
    if let entry = cache[key], entry.expiresAt > Date() {
      return entry.exists
    }
    let scopeKey = "\(session.scope.instanceID.uuidString)|\(session.scope.userID)"
    return await withCheckedContinuation { continuation in
      var bucket = pendingByScope[scopeKey] ?? (session: session, items: [])
      bucket.items.append(PendingItem(key: key, payload: payload, continuation: continuation))
      pendingByScope[scopeKey] = bucket
      if flushTasks[scopeKey] == nil {
        flushTasks[scopeKey] = Task { @MainActor [weak self] in
          try? await Task.sleep(for: .milliseconds(35))
          await self?.flush(scopeKey: scopeKey)
        }
      }
    }
  }

  /// 清空入库状态与已启用媒体服务器客户端缓存（切换实例、退出登录、保存媒体服务器或刷新数据后调用）。
  func clearAll() {
    cache.removeAll()
    activeClientsCache = nil
  }

  /// 读取当前实例已启用的媒体服务器客户端列表（含内置本地媒体库，20 秒短时缓存）。
  func activeMediaServerClients(
    session: NativeSession,
    forceRefresh: Bool = false
  ) async -> [NativeActiveMediaServerClient]? {
    let scopeKey = "\(session.scope.instanceID.uuidString)|\(session.scope.userID)"
    if !forceRefresh,
      let entry = activeClientsCache,
      entry.scopeKey == scopeKey,
      entry.expiresAt > Date()
    {
      return entry.clients
    }
    guard let endpoint = try? APIEndpoint(path: ["mediaserver", "clients"]),
      let clients = try? await session.request(
        endpoint,
        as: [NativeActiveMediaServerClient].self,
        requiring: .init(category: .library)
      ).value
    else { return nil }
    activeClientsCache = ActiveClientsEntry(
      scopeKey: scopeKey,
      clients: clients,
      expiresAt: Date().addingTimeInterval(20)
    )
    return clients
  }

  /// 当后端状态仍返回已停用外部服务器缓存时，按片名、年份和类型在内置本地媒体库中精确回查唯一条目。
  func resolveLocalLibraryMatch(
    session: NativeSession,
    title: String?,
    originalTitle: String?,
    year: String?,
    mediaType: String,
    localServerName: String
  ) async -> (itemID: String, server: String)? {
    let cleanTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleanTitle.isEmpty else { return nil }
    let keyword = String(cleanTitle.prefix(120))
    var queryItems = [
      URLQueryItem(name: "keyword", value: keyword),
      URLQueryItem(name: "server", value: localServerName),
      URLQueryItem(name: "limit", value: "10"),
    ]
    if mediaType == "电影" || mediaType == "电视剧" {
      queryItems.append(URLQueryItem(name: "type", value: mediaType))
    }
    guard let endpoint = try? APIEndpoint(path: ["mediaserver", "search"], query: queryItems),
      let envelope = try? await session.request(
        endpoint, as: LocalSearchEnvelope.self, requiring: .init(category: .library)
      ).value
    else { return nil }

    let targetTitles = Set(
      [title, originalTitle]
        .compactMap { Self.normalizeMatchTitle($0) }
        .filter { !$0.isEmpty }
    )
    let targetYear = (year ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let matched = envelope.items.filter { item in
      let resolvedID = (item.itemID ?? item.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !resolvedID.isEmpty else { return false }
      if let itemType = item.type?.trimmingCharacters(in: .whitespacesAndNewlines),
        !itemType.isEmpty,
        itemType != mediaType
      {
        return false
      }
      guard let itemTitle = Self.normalizeMatchTitle(item.title), targetTitles.contains(itemTitle) else {
        return false
      }
      if !targetYear.isEmpty,
        let itemYear = item.year?.trimmingCharacters(in: .whitespacesAndNewlines),
        !itemYear.isEmpty,
        itemYear != targetYear
      {
        return false
      }
      return true
    }
    guard matched.count == 1, let hit = matched.first else { return nil }
    let hitID = (hit.itemID ?? hit.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let hitServer = hit.server?.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !hitID.isEmpty else { return nil }
    return (itemID: hitID, server: (hitServer?.isEmpty == false ? hitServer! : localServerName))
  }

  private static func normalizeMatchTitle(_ value: String?) -> String? {
    guard let value else { return nil }
    let lowered = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lowered.isEmpty else { return nil }
    let scalars = lowered.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
    return String(String.UnicodeScalarView(scalars))
  }

  private func flush(scopeKey: String) async {
    flushTasks.removeValue(forKey: scopeKey)
    while let bucket = pendingByScope.removeValue(forKey: scopeKey), !bucket.items.isEmpty {
      var groupedByKey:
        [String: (payload: QueryPayload, continuations: [CheckedContinuation<Bool, Never>])] = [:]
      var orderedKeys: [String] = []
      for item in bucket.items {
        if var existing = groupedByKey[item.key] {
          existing.continuations.append(item.continuation)
          groupedByKey[item.key] = existing
        } else {
          orderedKeys.append(item.key)
          groupedByKey[item.key] = (item.payload, [item.continuation])
        }
      }

      let activeClientNames: Set<String>? = await activeMediaServerClients(session: bucket.session)
        .map { Set($0.map { $0.name.lowercased() }) }

      var cursor = 0
      while cursor < orderedKeys.count {
        let end = min(cursor + 50, orderedKeys.count)
        let sliceKeys = Array(orderedKeys[cursor..<end])
        cursor = end
        let payloads = sliceKeys.compactMap { groupedByKey[$0]?.payload }
        var resolved: [String: Bool] = [:]
        if let body = try? JSONEncoder().encode(payloads),
          let endpoint = try? APIEndpoint(path: ["media", "status"], method: .post, body: body)
        {
          if let results = try? await bucket.session.request(endpoint, as: [StatusResult].self)
            .value,
            results.count == sliceKeys.count
          {
            let expires = Date().addingTimeInterval(180)
            for (idx, key) in sliceKeys.enumerated() {
              let result = results[idx]
              let hasID = !(result.itemID ?? "").isEmpty
              let reportedServer = result.server?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
              let serverEnabled: Bool
              if let activeClientNames, !reportedServer.isEmpty {
                serverEnabled = activeClientNames.contains(reportedServer.lowercased())
              } else {
                serverEnabled = true
              }
              let exists = hasID && serverEnabled
              resolved[key] = exists
              cache[key] = CacheEntry(exists: exists, expiresAt: expires)
            }
          }
        }
        for key in sliceKeys {
          let exists = resolved[key] ?? false
          for cont in groupedByKey[key]?.continuations ?? [] {
            cont.resume(returning: exists)
          }
        }
      }
    }
  }

  private static func normalizeQuery(
    source: String?, mediaID: String?, title: String?, year: String?, type: String?
  ) -> QueryPayload {
    let trimmedSource = source?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    let trimmedID = mediaID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let hasPair = !trimmedSource.isEmpty && !trimmedID.isEmpty && trimmedID != "0"
    let normalizedType: String?
    switch (type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "电影", "movie": normalizedType = "电影"
    case "电视剧", "tv": normalizedType = "电视剧"
    default: normalizedType = nil
    }
    let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanYear = year?.trimmingCharacters(in: .whitespacesAndNewlines)
    return QueryPayload(
      mediaSource: hasPair ? trimmedSource : nil,
      mediaID: hasPair ? trimmedID : nil,
      title: cleanTitle?.isEmpty == false ? cleanTitle : nil,
      year: cleanYear?.isEmpty == false ? cleanYear : nil,
      mtype: normalizedType
    )
  }

  private static func cacheKey(session: NativeSession, payload: QueryPayload) -> String? {
    if payload.mediaSource == nil && payload.title == nil { return nil }
    return [
      session.scope.instanceID.uuidString,
      String(session.scope.userID),
      payload.mediaSource ?? "",
      payload.mediaID ?? "",
      payload.title ?? "",
      payload.year ?? "",
      payload.mtype ?? "",
    ].joined(separator: "|")
  }
}

/// 媒体库已存在绿色对勾徽标（与 Web `ExistIcon.vue` 视觉语义一致）。
@MainActor
struct NativeMediaExistsBadge: View {
  static let fillColor = Color(red: 0.13, green: 0.77, blue: 0.37).opacity(0.92)
  static let borderColor = Color(red: 0.52, green: 0.94, blue: 0.67)
  static let shadowColor = Color.black.opacity(0.32)

  var size: CGFloat = 20

  var body: some View {
    ZStack {
      Circle()
        .fill(Self.fillColor)
        .overlay {
          Circle().strokeBorder(Self.borderColor, lineWidth: 1)
        }
        .shadow(color: Self.shadowColor, radius: 3, y: 1)
      Image(systemName: "checkmark")
        .font(.system(size: size * 0.52, weight: .bold))
        .foregroundStyle(.white)
    }
    .frame(width: size, height: size)
    .accessibilityLabel("媒体库已存在")
  }
}

/// 媒体库观看状态徽标：与已入库徽标共用绿色圆底、亮绿描边、阴影和白前景，仅将对勾替换为未看集数。
@MainActor
struct NativeMediaWatchStateBadge: View {
  let state: MediaServerWatchState
  var size: CGFloat = 20

  var body: some View {
    if let count = state.unplayedEpisodeCount, count > 0 {
      Text(String(count))
        .font(.system(size: size * 0.55, weight: .bold))
        .monospacedDigit()
        .foregroundStyle(.white)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 4.5)
        .frame(minWidth: size, minHeight: size)
        .background {
          Capsule()
            .fill(NativeMediaExistsBadge.fillColor)
            .overlay {
              Capsule().strokeBorder(NativeMediaExistsBadge.borderColor, lineWidth: 1)
            }
            .shadow(color: NativeMediaExistsBadge.shadowColor, radius: 3, y: 1)
        }
        .accessibilityHidden(true)
    } else if state.showsWatchedBadge {
      NativeMediaExistsBadge(size: size)
        .accessibilityHidden(true)
    }
  }
}

/// 海报卡片右上角媒体库已存在徽标修饰器，按需批量查询入库状态。
private struct NativeMediaExistsOverlayModifier: ViewModifier {
  let session: NativeSession
  let source: String?
  let mediaID: String?
  let title: String?
  let year: String?
  let type: String?
  let enabled: Bool
  let badgeSize: CGFloat
  let inset: CGFloat

  @State private var exists = false

  private var taskKey: String {
    "\(enabled)|\(source ?? "")|\(mediaID ?? "")|\(title ?? "")|\(year ?? "")|\(type ?? "")"
  }

  func body(content: Content) -> some View {
    let displayExists =
      enabled
      && (exists
        || (NativeMediaLibraryStatusStore.shared.cachedExists(
          session: session, source: source, mediaID: mediaID, title: title, year: year, type: type)
          == true))
    return
      content
      .overlay(alignment: .topTrailing) {
        if displayExists {
          NativeMediaExistsBadge(size: badgeSize)
            .padding(inset)
        }
      }
      .task(id: taskKey) {
        guard enabled else {
          exists = false
          return
        }
        if let cached = NativeMediaLibraryStatusStore.shared.cachedExists(
          session: session, source: source, mediaID: mediaID, title: title, year: year, type: type)
        {
          exists = cached
          return
        }
        let result = await NativeMediaLibraryStatusStore.shared.checkExists(
          session: session, source: source, mediaID: mediaID, title: title, year: year, type: type)
        if !Task.isCancelled {
          exists = result
        }
      }
  }
}

extension View {
  func nativeMediaExistsOverlay(
    session: NativeSession,
    source: String?,
    mediaID: String?,
    title: String?,
    year: String?,
    type: String?,
    enabled: Bool = true,
    badgeSize: CGFloat = 20,
    inset: CGFloat = 6
  ) -> some View {
    modifier(
      NativeMediaExistsOverlayModifier(
        session: session,
        source: source,
        mediaID: mediaID,
        title: title,
        year: year,
        type: type,
        enabled: enabled,
        badgeSize: badgeSize,
        inset: inset
      ))
  }
}

/// iOS 26 以下 iPhone 隐藏系统底栏修饰器。
private struct NativeLegacyHideSystemTabBarModifier: ViewModifier {
  let isHidden: Bool

  @ViewBuilder
  func body(content: Content) -> some View {
    if isHidden {
      content.toolbar(.hidden, for: .tabBar)
    } else {
      content
    }
  }
}

/// iOS 26 以下 iPhone 为自定义悬浮胶囊底栏预留页面滚动安全高度，并仅在二级页面开启折叠时监听顶层纵向滚动视图。
private struct NativeLegacyBottomClearanceModifier: ViewModifier {
  let enabled: Bool
  let height: CGFloat
  let collapseEnabled: Bool
  let resetToken: Int
  let manualExpandToken: Int
  var onCollapseChange: ((Bool) -> Void)? = nil

  /// 仅为旧版自定义导航预留底部空间。
  @ViewBuilder
  func body(content: Content) -> some View {
    if enabled {
      content
        .safeAreaInset(edge: .bottom, spacing: 0) {
          Color.clear
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .background {
          if let onCollapseChange {
            NativeLegacyScrollCollapseObserver(
              collapseEnabled: collapseEnabled,
              resetToken: resetToken,
              manualExpandToken: manualExpandToken,
              onCollapseChange: onCollapseChange
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
          }
        }
    } else {
      content
    }
  }
}

/// 仅在 iOS 26 以下自定义悬浮底栏启用：仅在二级页面且用户开启开关时监听当前最顶层可见纵向 `UIScrollView`，
/// 复用 `BottomNavScrollCollapseState` 实现慢折叠、快展开、惯性上滑放行、顶底边界必展开与手动展开冷却。
private struct NativeLegacyScrollCollapseObserver: UIViewControllerRepresentable {
  let collapseEnabled: Bool
  let resetToken: Int
  let manualExpandToken: Int
  let onCollapseChange: (Bool) -> Void

  /// 为当前标签创建滚动监听器。
  func makeCoordinator() -> Coordinator {
    Coordinator(onCollapseChange: onCollapseChange)
  }

  /// 通过布局回调查找 SwiftUI 持有的顶层滚动容器。
  func makeUIViewController(context: Context) -> ObserverHostController {
    let controller = ObserverHostController()
    controller.onLayout = { [weak coordinator = context.coordinator] vc in
      coordinator?.attachIfNeeded(from: vc)
    }
    return controller
  }

  /// 页面、路由深度或开关变化时同步状态并重新匹配当前顶层滚动容器。
  func updateUIViewController(_ uiViewController: ObserverHostController, context: Context) {
    let coordinator = context.coordinator
    coordinator.onCollapseChange = onCollapseChange
    coordinator.updateConfiguration(
      collapseEnabled: collapseEnabled,
      resetToken: resetToken,
      manualExpandToken: manualExpandToken,
      host: uiViewController
    )
  }

  /// 监听页面显示及布局变化，避免依赖固定的视图层级。
  final class ObserverHostController: UIViewController {
    var onLayout: ((UIViewController) -> Void)?

    /// 标签显示后重新选择可见列表。
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      onLayout?(self)
    }

    /// 内容布局刷新后寻找主滚动容器。
    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      onLayout?(self)
    }
  }

  /// 追踪当前顶层滚动容器的纵向位移，并把慢折叠/快展开状态回传主界面。
  @MainActor
  final class Coordinator {
    var onCollapseChange: (Bool) -> Void
    private var collapseEnabled = false
    private var lastResetToken = -1
    private var lastManualExpandToken = -1
    private weak var observedScrollView: UIScrollView?
    private var offsetObservation: NSKeyValueObservation?
    private var scroll = BottomNavScrollCollapseState(offset: 0)

    /// 保留主界面的折叠回调。
    init(onCollapseChange: @escaping (Bool) -> Void) {
      self.onCollapseChange = onCollapseChange
    }

    /// 路由切换、开关变更或手动展开时同步监听策略与冷却状态。
    func updateConfiguration(
      collapseEnabled: Bool,
      resetToken: Int,
      manualExpandToken: Int,
      host: UIViewController
    ) {
      let enabledChanged = self.collapseEnabled != collapseEnabled
      self.collapseEnabled = collapseEnabled

      if !collapseEnabled {
        offsetObservation = nil
        observedScrollView = nil
        scroll.reset(offset: 0, applyCooldown: false, now: ProcessInfo.processInfo.systemUptime)
        return
      }

      let didReset = resetToken != lastResetToken
      if didReset {
        lastResetToken = resetToken
        offsetObservation = nil
        observedScrollView = nil
      }

      attachIfNeeded(from: host, forceRescan: enabledChanged || didReset)

      if manualExpandToken != lastManualExpandToken {
        lastManualExpandToken = manualExpandToken
        let currentOffset =
          observedScrollView.map {
            Double($0.contentOffset.y + $0.adjustedContentInset.top)
          } ?? 0
        scroll.reset(
          offset: currentOffset,
          applyCooldown: true,
          now: ProcessInfo.processInfo.systemUptime
        )
      }
    }

    /// 滚动容器切换时重置偏移量并替换监听。
    func attachIfNeeded(from host: UIViewController, forceRescan: Bool = false) {
      guard collapseEnabled else { return }
      guard let rootView = host.parent?.view ?? host.view.superview else { return }
      guard let candidate = Self.findPrimaryVerticalScrollView(in: rootView) else { return }
      guard forceRescan || candidate !== observedScrollView else { return }
      observedScrollView = candidate
      let initialOffset = Double(candidate.contentOffset.y + candidate.adjustedContentInset.top)
      scroll = BottomNavScrollCollapseState(offset: initialOffset)
      offsetObservation = candidate.observe(\.contentOffset, options: [.new]) {
        [weak self] scrollView, _ in
        Task { @MainActor [weak self] in
          self?.handleScrollOffsetChange(scrollView)
        }
      }
    }

    /// 实时检查内容高度与滚动偏移，执行慢折叠、快展开与顶底边界展开。
    private func handleScrollOffsetChange(_ scrollView: UIScrollView) {
      guard collapseEnabled, scrollView === observedScrollView else { return }
      let maxOffsetY = max(
        0,
        scrollView.contentSize.height + scrollView.adjustedContentInset.top
          + scrollView.adjustedContentInset.bottom - scrollView.bounds.height)
      let offsetY = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
      if let collapsed = scroll.update(
        offset: Double(offsetY),
        maximum: Double(maxOffsetY),
        dragging: scrollView.isTracking || scrollView.isDragging,
        now: ProcessInfo.processInfo.systemUptime)
      {
        onCollapseChange(collapsed)
      }
    }

    /// 从当前可见视图子树中优先选择最顶层、可纵向滚动的大尺寸主列表，避免被下层旧栈或横向栏干扰。
    private static func findPrimaryVerticalScrollView(in root: UIView) -> UIScrollView? {
      var best: UIScrollView?
      var bestScore: CGFloat = -1
      var stack: [(UIView, Int)] = [(root, 0)]
      while !stack.isEmpty {
        let (view, depth) = stack.removeLast()
        if view.isHidden || view.alpha < 0.05 { continue }
        if let scroll = view as? UIScrollView,
          scroll.bounds.width >= 200,
          scroll.bounds.height >= 200,
          scroll.contentSize.width <= scroll.bounds.width + 20 || scroll.alwaysBounceVertical
        {
          let area = scroll.bounds.width * scroll.bounds.height
          let scrollableBonus: CGFloat =
            scroll.contentSize.height > scroll.bounds.height + 40 ? 1_000_000 : 0
          let score = scrollableBonus + CGFloat(depth) * 10_000 + area
          if score > bestScore {
            bestScore = score
            best = scroll
          }
        }
        for subview in view.subviews {
          stack.append((subview, depth + 1))
        }
      }
      return best
    }
  }
}

/// 自定义 4+1 悬浮胶囊底栏的单个主标签描述。
private struct NativeLegacyFloatingTabItem: Identifiable {
  let id: String
  let title: String
  let symbol: String
  let activeSymbol: String
  /// 为 true 时按素材目录模板图名称渲染（如 DiscoverCards），否则按 SF Symbols 名称渲染。
  var isAssetImage: Bool = false
  let isAvatar: Bool
  let accessibilityID: String
  let isSelected: Bool
  let action: () -> Void
}

/// iOS 26 以下 iPhone 专属 4+1 悬浮毛玻璃胶囊导航栏：左侧 4 项通透毛玻璃胶囊 + 弹性滑动高亮底座，右侧独立圆形搜索/上下文动作按钮；
/// 向下浏览滚动时左侧胶囊收缩为左下角单一圆形按钮（显示当前激活页图标），回滚或轻点后弹性展开。
@MainActor
private struct NativeLegacyFloatingTabBar: View {
  let items: [NativeLegacyFloatingTabItem]
  let userTabAvatar: UIImage?
  let showsTrailingButton: Bool
  let trailingTitle: String
  let trailingSymbol: String
  let isTrailingActive: Bool
  let isCompactLandscape: Bool
  let isCollapsed: Bool
  let onExpand: () -> Void
  let onTrailingAction: () -> Void

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var activePillNamespace

  /// 当前激活的主标签项，供折叠态左下角单按钮复用对应图标或头像。
  private var selectedItem: NativeLegacyFloatingTabItem? {
    items.first(where: \.isSelected) ?? items.first
  }

  var body: some View {
    let isLight = colorScheme == .light
    let barHeight: CGFloat = isCompactLandscape ? 48 : 58
    let accent = appearance.accentColor
    let morphAnimation: Animation =
      reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.34, dampingFraction: 0.84)
    HStack(spacing: isCompactLandscape ? 10 : 12) {
      Group {
        if isCollapsed, let activeItem = selectedItem {
          Button {
            onExpand()
          } label: {
            tabGlyph(for: activeItem, isCompact: isCompactLandscape)
              .foregroundStyle(accent)
              .frame(width: barHeight, height: barHeight)
              .background {
                circleGlassSurface(isLight: isLight, accent: accent, active: true)
              }
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("展开导航栏，当前：\(activeItem.title)")
          .accessibilityIdentifier("native-v2-tab-collapsed-expand")
          .transition(.scale(scale: 0.86).combined(with: .opacity))
        } else {
          HStack(spacing: 2) {
            ForEach(items) { item in
              Button(action: item.action) {
                VStack(spacing: isCompactLandscape ? 1.5 : 3) {
                  tabGlyph(for: item, isCompact: isCompactLandscape)
                  Text(item.title)
                    .font(.system(size: 10, weight: item.isSelected ? .semibold : .medium))
                    .lineLimit(1)
                }
                .foregroundStyle(
                  item.isSelected
                    ? accent
                    : Color.primary.opacity(isLight ? 0.72 : 0.78)
                )
                .frame(maxWidth: .infinity)
                .frame(height: barHeight - 8)
                .background {
                  if item.isSelected {
                    Capsule()
                      .fill(accent.opacity(isLight ? 0.15 : 0.22))
                      .overlay {
                        Capsule()
                          .strokeBorder(accent.opacity(isLight ? 0.28 : 0.36), lineWidth: 0.6)
                      }
                      .matchedGeometryEffect(
                        id: "legacy-floating-tab-pill", in: activePillNamespace)
                  }
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel(item.title)
              .accessibilityAddTraits(item.isSelected ? .isSelected : [])
              .accessibilityIdentifier(item.accessibilityID)
            }
          }
          .padding(.horizontal, 5)
          .frame(maxWidth: .infinity)
          .frame(height: barHeight)
          .background {
            capsuleGlassSurface(isLight: isLight, accent: accent)
          }
          .transition(.scale(scale: 0.94, anchor: .leading).combined(with: .opacity))
        }
      }

      if isCollapsed && showsTrailingButton {
        Spacer(minLength: 0)
      }

      if showsTrailingButton {
        Button(action: onTrailingAction) {
          Image(systemName: trailingSymbol)
            .font(.system(size: isCompactLandscape ? 17 : 19, weight: .semibold))
            .foregroundStyle(
              isTrailingActive
                ? accent
                : Color.primary.opacity(isLight ? 0.84 : 0.88)
            )
            .frame(width: barHeight, height: barHeight)
            .background {
              circleGlassSurface(isLight: isLight, accent: accent, active: isTrailingActive)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(trailingTitle)
        .accessibilityAddTraits(isTrailingActive ? .isSelected : [])
        .accessibilityIdentifier("native-v2-search-tab-item")
      }
    }
    .frame(maxWidth: 460)
    .padding(.horizontal, isCompactLandscape ? 20 : 18)
    .padding(.bottom, isCompactLandscape ? 4 : 6)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    .animation(morphAnimation, value: isCollapsed)
  }

  /// 渲染单个标签图标或「我的」头像，供展开态与折叠态左下角圆钮共用。
  @ViewBuilder
  private func tabGlyph(for item: NativeLegacyFloatingTabItem, isCompact: Bool) -> some View {
    if item.isAvatar, let avatar = userTabAvatar {
      Image(uiImage: avatar)
        .resizable()
        .scaledToFill()
        .frame(width: isCompact ? 19 : 22, height: isCompact ? 19 : 22)
        .clipShape(Circle())
        .overlay {
          Circle()
            .strokeBorder(
              item.isSelected ? appearance.accentColor : Color.primary.opacity(0.22),
              lineWidth: item.isSelected ? 1.5 : 0.7
            )
        }
    } else if item.isAssetImage {
      Image(item.isSelected ? item.activeSymbol : item.symbol)
        .resizable()
        .scaledToFit()
        .frame(width: isCompact ? 18 : 20, height: isCompact ? 18 : 20)
        .frame(height: isCompact ? 19 : 22)
    } else {
      Image(systemName: item.isSelected ? item.activeSymbol : item.symbol)
        .font(
          .system(
            size: isCompact ? 15.5 : 18,
            weight: item.isSelected ? .semibold : .medium
          )
        )
        .frame(height: isCompact ? 19 : 22)
    }
  }

  @ViewBuilder
  private func capsuleGlassSurface(isLight: Bool, accent: Color) -> some View {
    if reduceTransparency {
      Capsule()
        .fill(isLight ? Color.white.opacity(0.96) : CinematicStyle.solidSurface)
        .overlay {
          Capsule()
            .strokeBorder(
              isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.18), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(isLight ? 0.10 : 0.28), radius: 12, y: 6)
    } else {
      Capsule()
        .fill(.ultraThinMaterial)
        .overlay {
          Capsule()
            .fill(
              LinearGradient(
                colors: [
                  Color.white.opacity(isLight ? 0.48 : 0.14),
                  Color.white.opacity(isLight ? 0.14 : 0.03),
                  .clear,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
        }
        .overlay {
          Capsule()
            .strokeBorder(
              LinearGradient(
                colors: [
                  Color.white.opacity(isLight ? 0.78 : 0.32),
                  Color.white.opacity(isLight ? 0.22 : 0.08),
                  accent.opacity(isLight ? 0.16 : 0.20),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              ),
              lineWidth: 0.8
            )
        }
        .shadow(color: .black.opacity(isLight ? 0.12 : 0.34), radius: 16, y: 8)
    }
  }

  @ViewBuilder
  private func circleGlassSurface(isLight: Bool, accent: Color, active: Bool) -> some View {
    if reduceTransparency {
      Circle()
        .fill(isLight ? Color.white.opacity(0.96) : CinematicStyle.solidSurface)
        .overlay {
          Circle()
            .strokeBorder(
              active
                ? accent.opacity(0.45)
                : (isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.18)),
              lineWidth: 0.8
            )
        }
        .shadow(color: .black.opacity(isLight ? 0.10 : 0.28), radius: 12, y: 6)
    } else {
      Circle()
        .fill(.ultraThinMaterial)
        .overlay {
          if active {
            Circle().fill(accent.opacity(isLight ? 0.15 : 0.24))
          }
        }
        .overlay {
          Circle()
            .fill(
              LinearGradient(
                colors: [
                  Color.white.opacity(isLight ? 0.48 : 0.15),
                  Color.white.opacity(isLight ? 0.12 : 0.03),
                  .clear,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
        }
        .overlay {
          Circle()
            .strokeBorder(
              LinearGradient(
                colors: [
                  active ? accent.opacity(0.55) : Color.white.opacity(isLight ? 0.78 : 0.34),
                  Color.white.opacity(isLight ? 0.22 : 0.08),
                  accent.opacity(active ? 0.32 : 0.16),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              ),
              lineWidth: 0.8
            )
        }
        .shadow(color: .black.opacity(isLight ? 0.12 : 0.34), radius: 16, y: 8)
    }
  }
}

/// 与 `LaunchScreen.storyboard` 像素级一致的启动屏覆层：深色主题下采用纯黑 `#000000` 背景，冷启动自动连接与发现首屏加载完成前持续展示居中 Logo，加载完成后柔和淡出。
@MainActor
struct NativeLaunchSplashView: View {
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    ZStack {
      (colorScheme == .dark ? Color.black : Color("LaunchBackground"))
        .ignoresSafeArea()
      Image("LaunchMark")
        .resizable()
        .scaledToFit()
        .frame(width: 128, height: 128)
        .accessibilityHidden(true)
    }
    .ignoresSafeArea()
    .accessibilityIdentifier("native-launch-splash")
  }
}

/// 发现卡片快捷订阅新增成功返回的订阅主键载荷。
private struct NativeQuickSubscribeCreatedPayload: Decodable, Sendable {
  let id: Int?
}

/// 发现卡片快捷订阅后打开规则编辑器的目标载体。
private struct NativeQuickSubscribeEditorTarget: Identifiable {
  let subscribeID: Int
  let title: String
  var id: Int { subscribeID }
}
