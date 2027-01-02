import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生「订阅」旗舰主页面：顶部呈现追剧全景英雄卡、分类筛选胶囊、离散胶片刻度进度及上映/播出时间条（操作统一收纳于长按菜单），下拉展开搜索框及右侧筛选排序按钮，左上角提供追剧日历与订阅广场入口，右上角提供订阅历史入口。
@MainActor
struct NativeSubscriptionsPage: View {
  /// 订阅列表的分类筛选维度。
  enum Filter: String, CaseIterable, Identifiable, Hashable {
    case all = "全部"
    case movie = "电影"
    case tv = "电视剧"
    case music = "音乐"

    /// 使用固定中文标签作为标识。
    var id: String { rawValue }
  }

  /// 订阅状态过滤。
  private enum StateFilter: String, CaseIterable, Identifiable {
    case all = "全部状态"
    case running = "仅启用"
    case paused = "仅暂停"
    case washing = "仅洗版"
    var id: String { rawValue }
  }

  let session: NativeSession
  let isRootTab: Bool
  @Binding private var requestedFilter: Filter?
  let scrollToTopToken: Int
  let onOpenGlobalSearch: (() -> Void)?

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @State private var containerWidth: CGFloat = 0
  @State private var viewportHeight: CGFloat = 0
  @State private var items: [NativeSubscribeItem] = []
  @State private var filter: Filter
  @State private var stateFilter: StateFilter = .all
  @State private var sortMode: SubscribeSortOption = .dateDesc
  @State private var searchText = ""
  @State private var committedSearch = ""
  @State private var searchDebounceTask: Task<Void, Never>?
  @State private var pullSearchState = SubscribePullSearchState()
  @State private var isScrollIdle = true
  @FocusState private var isSearchFocused: Bool
  @State private var isLoading = true
  @State private var isLoadingMore = false
  @State private var loadFailed = false
  @State private var loadMoreFailed = false
  /// 当前载入失败的固定安全说明，仅在尚无缓存列表时随失败卡片展示。
  @State private var failureReason: String?
  @State private var attempt = 0
  @State private var currentPage = 1
  @State private var hasMore = false
  @State private var totalMatchedCount = 0
  @State private var typeCounts = NativeSubscribeTypeCountsDTO()
  @State private var queryGeneration = UUID()
  @State private var isBatchMode = false
  @State private var selectedIDs: Set<Int> = []
  @State private var isBatchMutating = false
  @State private var confirmBatchDelete = false
  @State private var isSortMode = false
  @State private var customOrderIDs: [Int] = []
  @State private var isSavingOrder = false
  @State private var mutatingID: Int?
  @State private var viewingFilesItem: NativeSubscribeItem?
  /// 文件详情弹窗内点击摘要卡后待跳转的订阅，等弹窗收起后再推入影片详情页。
  @State private var pendingFilesDetailItem: NativeSubscribeItem?
  /// 文件详情弹窗内请求编辑规则的订阅，等弹窗收起后再弹出规则编辑器。
  @State private var pendingFilesEditItem: NativeSubscribeItem?
  @State private var detailDestination: NativeMediaIdentity?
  @State private var detailZoomSourceID: String?
  @State private var editingItem: NativeSubscribeItem?
  @State private var pendingDelete: NativeSubscribeItem?
  @State private var feedback: NativeSubscribeFeedback?
  /// 下拉刷新时递增，驱动卡片上映/播出时间条丢弃缓存重新拉取。
  @State private var airRefreshToken = 0
  @Namespace private var detailZoomNamespace

  /// 每页拉取 20 条，首屏未满或滚至底部时自动续载下一页。
  private let pageSize = 20
  private static let scrollCoordinateSpace = "native-subscriptions-scroll-space"

  /// 初始化订阅主页面，支持作为主标签挂载或按指定初始分类推入，并响应外部深链切换与重复点击标签回顶请求。
  init(
    session: NativeSession,
    initialFilter: Filter = .all,
    isRootTab: Bool = true,
    requestedFilter: Binding<Filter?> = .constant(nil),
    scrollToTopToken: Int = 0,
    onOpenGlobalSearch: (() -> Void)? = nil
  ) {
    self.session = session
    self.isRootTab = isRootTab
    _requestedFilter = requestedFilter
    self.scrollToTopToken = scrollToTopToken
    self.onOpenGlobalSearch = onOpenGlobalSearch
    _filter = State(initialValue: initialFilter)
    if let cached: [NativeSubscribeItem] = NativePageDataCache.shared.get(
      "subscriptions|list", session: session)
    {
      _items = State(initialValue: cached)
      _isLoading = State(initialValue: false)
    }
  }

  private var canShare: Bool {
    session.user.allows(.init(category: .subscribe, feature: "subscribe.share"))
  }
  private var canCalendar: Bool {
    session.user.allows(.init(category: .subscribe, feature: "subscribe.calendar"))
  }

  /// 主体使用连续渐变底色，直接呈现我的订阅全景列表，左上角通过图标进入追剧日历与订阅广场，右上角进入订阅历史。
  var body: some View {
    subscriptionsTrackedContent
      .navigationDestination(
        isPresented: Binding(
          get: { detailDestination != nil },
          set: {
            if !$0 {
              detailDestination = nil
              detailZoomSourceID = nil
            }
          }
        )
      ) {
        if let identity = detailDestination {
          NativeMediaDetailPage(session: session, identity: identity)
            .nativeMediaZoomDestination(sourceID: detailZoomSourceID, in: detailZoomNamespace)
        }
      }
      .sheet(item: $viewingFilesItem, onDismiss: openPendingFilesActions) { item in
        NativeSubscribeFilesSheet(
          session: session,
          subscribeID: item.id,
          fallbackTitle: item.displayTitle,
          seedPoster: item.poster,
          seedBackdrop: item.backdrop,
          seedMediaSource: item.mediaSource,
          onOpenMediaDetail: item.detailIdentity == nil
            ? nil
            : {
              pendingFilesDetailItem = item
              viewingFilesItem = nil
            },
          onEditRule: {
            pendingFilesEditItem = item
            viewingFilesItem = nil
          },
          onSearchNow: policyStore.isResourceSearchEnabled
            ? { () -> Void in
              _ = Task {
                await searchSubscribe(item)
              }
            } : nil
        )
        .nativeAdaptiveSheetSizing()
      }
      .sheet(item: $editingItem) { item in
        NativeSubscribeEditorSheet(session: session, subscribeID: item.id, title: item.displayTitle)
        {
          feedback = NativeSubscribeFeedback(isError: false, message: "订阅规则已更新。")
          NativePageDataCache.shared.remove("subscriptions|list", session: session)
          attempt += 1
        }
        .nativeAdaptiveSheetSizing()
      }
      .alert(
        "取消订阅",
        isPresented: Binding(
          get: { pendingDelete != nil },
          set: { if !$0 { pendingDelete = nil } }
        ),
        presenting: pendingDelete
      ) { item in
        Button("取消订阅", role: .destructive) {
          Task { await deleteSubscribe(item) }
        }
        Button("保留", role: .cancel) {}
      } message: { item in
        Text("确认删除「\(item.displayTitle)」订阅吗？")
      }
      .alert("批量取消订阅", isPresented: $confirmBatchDelete) {
        Button("删除所选（\(selectedIDs.count)）", role: .destructive) {
          Task { await performBatchDelete() }
        }
        Button("取消", role: .cancel) {}
      } message: {
        Text("确认取消选中的 \(selectedIDs.count) 项订阅吗？")
      }
  }

  /// 主画布、导航工具栏与筛选状态监听组合（拆分修饰链以加速 SwiftUI 类型检查）。
  private var subscriptionsTrackedContent: some View {
    subscriptionsBaseSurface
      .onAppear {
        consumeExternalRequestsIfNeeded()
      }
      .onChange(of: policyStore.isMusicEnabled) { enabled in
        if !enabled {
          if filter == .music { filter = .all }
          if editingItem?.type == "音乐" { editingItem = nil }
        }
      }
      .onChange(of: requestedFilter) { _ in
        consumeExternalRequestsIfNeeded()
      }
      .onChange(of: items.isEmpty) { _ in
        syncPullSearchAvailability()
      }
      .onChange(of: isSearchFocused) { _ in
        syncPullSearchAvailability()
      }
      .onChange(of: searchText) { newValue in
        handleSearchTextChange(newValue)
      }
      .onChange(of: filter) { _ in
        if !canEnterSortMode { isSortMode = false }
        selectedIDs.removeAll()
      }
      .onChange(of: stateFilter) { _ in
        if !canEnterSortMode { isSortMode = false }
        selectedIDs.removeAll()
      }
      .onChange(of: committedSearch) { _ in
        if !canEnterSortMode { isSortMode = false }
        selectedIDs.removeAll()
      }
      .onChange(of: sortMode) { _ in
        if effectiveSortMode != .custom { isSortMode = false }
      }
      .task(id: serverQueryKey) {
        await load(forceRefresh: true)
      }
  }

  /// 订阅页基础画布、导航栏按钮与多选底栏。
  private var subscriptionsBaseSurface: some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let margin = NativeDeviceLayout.horizontalMargin(for: resolvedWidth)
    return ZStack {
      CinematicBackground()
      mineSubscriptionsScroll(resolvedWidth: resolvedWidth, margin: margin)
    }
    .nativeTrackContainerWidth($containerWidth)
    .navigationTitle(isRootTab ? L10n.text("订阅") : L10n.text("我的订阅"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItemGroup(placement: .topBarLeading) {
        leadingToolbarItems
      }
      ToolbarItemGroup(placement: .topBarTrailing) {
        trailingToolbarItems
      }
    }
    .safeAreaInset(edge: .bottom) {
      if isBatchMode {
        batchActionBar
      }
    }
  }

  /// 顶栏左侧入口：追剧日历与订阅广场。
  @ViewBuilder
  private var leadingToolbarItems: some View {
    if canCalendar {
      NavigationLink {
        NativeCalendarPage(session: session)
      } label: {
        Image(systemName: "calendar")
      }
      .tint(.primary)
      .accessibilityLabel(L10n.text("追剧日历"))
      .accessibilityIdentifier("native-subscriptions-calendar")
    }

    if canShare {
      NavigationLink {
        NativeSubscribeCommunityPage(
          session: session,
          onSubscribed: {
            NativePageDataCache.shared.remove("subscriptions|list", session: session)
            attempt += 1
          }
        )
      } label: {
        Image(systemName: "flame.fill")
      }
      .tint(.primary)
      .accessibilityLabel(L10n.text("订阅广场"))
      .accessibilityIdentifier("native-subscriptions-community")
    }
  }

  /// 顶栏右侧入口：搜索与筛选切换、自定义排序、多选管理与订阅历史。
  @ViewBuilder
  private var trailingToolbarItems: some View {
    if canRevealPullSearch {
      let hasFilterActive =
        showsPullSearchBar || stateFilter != .all || effectiveSortMode != .dateDesc
        || !committedSearch.isEmpty
      Button {
        toggleSearchAndFilterBar()
      } label: {
        Image(
          systemName: stateFilter != .all || effectiveSortMode != .dateDesc
            ? "line.3.horizontal.decrease.circle.fill"
            : "magnifyingglass"
        )
      }
      .tint(hasFilterActive ? appearance.accentColor : .primary)
      .accessibilityLabel(L10n.text("搜索与筛选"))
      .accessibilityIdentifier("native-subscriptions-search-toggle")
    }

    if canEnterSortMode || isSortMode {
      Button {
        toggleSortMode()
      } label: {
        Image(systemName: isSortMode ? "checkmark.circle.fill" : "arrow.up.arrow.down")
      }
      .tint(isSortMode ? appearance.accentColor : .primary)
      .accessibilityLabel(isSortMode ? L10n.text("退出排序模式") : L10n.text("排序模式"))
      .accessibilityIdentifier("native-subscriptions-sort-mode")
    }

    Button {
      toggleBatchMode()
    } label: {
      Image(systemName: isBatchMode ? "checklist.checked" : "checklist")
    }
    .tint(isBatchMode ? appearance.accentColor : .primary)
    .accessibilityLabel(isBatchMode ? L10n.text("退出多选模式") : L10n.text("多选模式"))
    .accessibilityIdentifier("native-subscriptions-batch-mode")

    NavigationLink {
      NativeSubscribeHistoryPage(
        session: session,
        initialType: historyInitialType,
        onReSubscribed: {
          NativePageDataCache.shared.remove("subscriptions|list", session: session)
          attempt += 1
        }
      )
    } label: {
      Image(systemName: "clock.arrow.circlepath")
    }
    .tint(.primary)
    .accessibilityLabel(L10n.text("订阅历史"))
    .accessibilityIdentifier("native-subscriptions-history")
  }

  /// 对订阅搜索输入执行防抖提交，避免每次键入立即触发分页查询。
  private func handleSearchTextChange(_ newValue: String) {
    syncPullSearchAvailability()
    searchDebounceTask?.cancel()
    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == committedSearch { return }
    if trimmed.isEmpty {
      committedSearch = ""
      return
    }
    searchDebounceTask = Task {
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled else { return }
      committedSearch = trimmed
    }
  }

  /// 文件详情弹窗收起后，承接摘要区请求的影片详情跳转或订阅规则编辑。
  private func openPendingFilesActions() {
    if let editTarget = pendingFilesEditItem {
      pendingFilesEditItem = nil
      editingItem = editTarget
      return
    }
    guard let item = pendingFilesDetailItem else { return }
    pendingFilesDetailItem = nil
    guard let identity = item.detailIdentity else { return }
    detailZoomSourceID = "sub-card|\(item.id)"
    detailDestination = identity
  }

  /// 顶栏显式切换顶部搜索与筛选栏的展开状态，避免必须下拉才能发现筛选入口。
  private func toggleSearchAndFilterBar() {
    if showsPullSearchBar && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      isSearchFocused = false
      withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
        pullSearchState = SubscribePullSearchState()
      }
    } else {
      withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
        pullSearchState = SubscribePullSearchState(isRevealed: true, awaitingRevealSettle: false)
      }
      isSearchFocused = true
    }
  }

  /// 消费来自深链或小组件的分类筛选请求。
  private func consumeExternalRequestsIfNeeded() {
    if let targetFilter = requestedFilter {
      filter = !policyStore.isMusicEnabled && targetFilter == .music ? .all : targetFilter
      requestedFilter = nil
    }
  }

  /// 根据当前分类筛选推导订阅历史默认选中的媒体类型。
  private var historyInitialType: NativeSubscribeHistoryPage.MediaType {
    switch filter {
    case .tv: .tv
    case .music: .music
    case .all, .movie: .movie
    }
  }

  // MARK: - 「我的订阅」主视图与全景总览卡

  /// 是否有可筛选的订阅条目（分页或有条件筛选时仍允许展开搜索与排序栏）。
  private var canRevealPullSearch: Bool {
    !items.isEmpty || typeCounts.all > 0 || !committedSearch.isEmpty || stateFilter != .all
  }

  /// 是否具备进入自定义排序模式的条件（单一分类、无搜索词、全部状态、非多选模式）。
  private var canEnterSortMode: Bool {
    filter != .all && committedSearch.isEmpty && stateFilter == .all && !isBatchMode
  }

  /// 服务端查询复合键，任一查询条件变化或手动刷新时自动重置并重新请求第 1 页。
  private var serverQueryKey: String {
    "\(attempt)|\(filter.rawValue)|\(stateFilter.rawValue)|\(effectiveSortMode.serverSortBy)|\(committedSearch)|\(policyStore.isMusicEnabled)"
  }

  /// 搜索框处于输入焦点或存在非空筛选关键词时始终保持展开。
  private var isSearchActive: Bool {
    isSearchFocused || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  /// 当前是否展示顶部下拉搜索框及右侧筛选按钮。
  private var showsPullSearchBar: Bool {
    canRevealPullSearch && (pullSearchState.isRevealed || isSearchActive)
  }

  /// 展示自适应订阅网格，并在手动下拉时同步重载订阅数据和卡片排期。
  private func mineSubscriptionsScroll(resolvedWidth: CGFloat, margin: CGFloat) -> some View {
    let columnCount = NativeDeviceLayout.cardGridCount(
      for: resolvedWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    let contentMaxWidth: CGFloat = resolvedWidth >= 740 ? 1180 : 860
    return ScrollViewReader { scrollProxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 15) {
          Color.clear.frame(height: 0).id("native-subscriptions-scroll-top")
          if showsPullSearchBar {
            searchAndSortRow
              .transition(.move(edge: .top).combined(with: .opacity))
          }
          if isSortMode {
            sortModeBanner
          }
          if let feedback {
            feedbackBanner(feedback)
          }
          if isLoading && items.isEmpty {
            NativeSubscriptionsHubSkeletonView(columns: columnCount)
              .transition(.opacity)
          } else if loadFailed && items.isEmpty {
            failureCard
          } else if items.isEmpty && typeCounts.all == 0 && committedSearch.isEmpty
            && stateFilter == .all
          {
            welcomingEmptyCard
          } else {
            subscriptionHeroCard
            filterBar
            if filteredItems.isEmpty {
              filteredEmptyCard
            } else {
              let gridColumns = Array(
                repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columnCount)
              LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                  subscribeCard(item, index: index, totalVisible: filteredItems.count)
                    .onAppear {
                      if hasMore, !isLoading, !isLoadingMore, !loadMoreFailed,
                        index >= max(filteredItems.count - 4, 0)
                      {
                        Task { await loadNextPage() }
                      }
                    }
                }
              }
              if isLoadingMore {
                ProgressView()
                  .tint(.primary)
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 14)
              } else if loadMoreFailed && hasMore {
                Button("加载下一页失败，点击重试") {
                  Task { await loadNextPage() }
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
              }
            }
          }
        }
        .frame(maxWidth: contentMaxWidth, alignment: .leading)
        .padding(.horizontal, margin)
        .padding(.top, 8)
        .padding(.bottom, isBatchMode ? 92 : 34)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) { subscriptionsPaginationTrigger }
        .modifier(NativeSubscriptionsLegacyScrollProbe())
      }
      .coordinateSpace(name: Self.scrollCoordinateSpace)
      .onGeometryChange(for: CGFloat.self) { geometry in
        geometry.size.height
      } action: { height in
        viewportHeight = height
      }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)
      .modifier(NativeSubscriptionsVerticalBounce())
      .refreshable {
        NativeSubscribeAirScheduleLoader.shared.invalidateAll()
        airRefreshToken += 1
        await load(forceRefresh: true)
      }
      .modifier(
        NativeSubscriptionsScrollObservation(
          onPullOffsetChanged: handlePullOffsetChanged,
          onScrollPhaseIdleChanged: handleScrollPhaseIdleChanged
        )
      )
      .modifier(NativeSoftTopScrollEdge())
      .onChange(of: scrollToTopToken) { _ in
        if reduceMotion {
          scrollProxy.scrollTo("native-subscriptions-scroll-top", anchor: .top)
        } else {
          withAnimation(.easeOut(duration: 0.28)) {
            scrollProxy.scrollTo("native-subscriptions-scroll-top", anchor: .top)
          }
        }
      }
      .accessibilityIdentifier("native-subscriptions-scroll")
    }
  }

  /// 响应主列表滚动偏移，在顶部向下拉时展开搜索框与筛选按钮，浏览上滑时顺滑收起。
  private func handlePullOffsetChanged(_ pullOffset: CGFloat) {
    let isIdleParam: Bool?
    if #available(iOS 18, *) {
      isIdleParam = isScrollIdle
    } else {
      isIdleParam = nil
    }
    var next = pullSearchState
    let changed = next.update(
      pullOffset: Double(pullOffset),
      isIdle: isIdleParam,
      canReveal: canRevealPullSearch,
      isSearchActive: isSearchActive
    )
    guard next != pullSearchState else { return }
    if changed {
      withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
        pullSearchState = next
      }
    } else {
      pullSearchState = next
    }
  }

  /// 响应系统滚动阶段变化，静止后解除刚展开时的回弹保护期。
  private func handleScrollPhaseIdleChanged(_ idle: Bool) {
    isScrollIdle = idle
    if idle {
      pullSearchState.markScrollIdle()
    }
  }

  /// 在列表变空或输入焦点变化时同步下拉搜索栏显隐状态。
  private func syncPullSearchAvailability() {
    var next = pullSearchState
    let changed = next.syncAvailability(
      canReveal: canRevealPullSearch,
      isSearchActive: isSearchActive
    )
    guard next != pullSearchState else { return }
    if changed {
      withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
        pullSearchState = next
      }
    } else {
      pullSearchState = next
    }
  }

  /// 真实订阅统计指标汇总：优先结合服务端分页 `total` / `typeCounts` 计算总在追数，避免仅统计首屏已加载的 20 条。
  private var overviewStats:
    (
      activeCount: Int, pausedCount: Int, washingCount: Int,
      totalEpisodes: Int, completedEpisodes: Int, lackEpisodes: Int
    )
  {
    let visible = filteredItems
    let loadedActive = visible.filter { !$0.isPaused }.count
    let loadedPaused = visible.filter(\.isPaused).count
    let loadedWashing = visible.filter { !$0.isPaused && $0.bestVersion == 1 }.count
    let serverTotal: Int = {
      if filter == .all && stateFilter == .all && committedSearch.isEmpty {
        return max(totalMatchedCount, countFor(.all), visible.count)
      }
      if stateFilter == .all && committedSearch.isEmpty {
        return max(totalMatchedCount, countFor(filter), visible.count)
      }
      return max(totalMatchedCount, visible.count)
    }()

    let activeCount: Int
    let pausedCount: Int
    let washingCount: Int
    switch stateFilter {
    case .all:
      pausedCount = loadedPaused
      activeCount = hasMore ? max(serverTotal - loadedPaused, loadedActive) : loadedActive
      washingCount = loadedWashing
    case .running:
      activeCount = max(serverTotal, loadedActive)
      pausedCount = 0
      washingCount = loadedWashing
    case .paused:
      activeCount = 0
      pausedCount = max(serverTotal, loadedPaused)
      washingCount = 0
    case .washing:
      activeCount = loadedActive
      pausedCount = loadedPaused
      washingCount = visible.count
    }

    let episodeProjections = visible.compactMap(\.progressProjection).filter { $0.unit == .episode }
    let totalEpisodes = episodeProjections.reduce(0) { $0 + $1.total }
    let completedEpisodes = episodeProjections.reduce(0) { $0 + $1.completed }
    let lackEpisodes = max(totalEpisodes - completedEpisodes, 0)
    return (activeCount, pausedCount, washingCount, totalEpisodes, completedEpisodes, lackEpisodes)
  }

  /// 追剧总览英雄玻璃卡：基于真实订阅数据展示在追部数与总体集数完成进度（分类筛选由下方筛选栏承载，追剧日历与订阅广场由右上角导航图标进入）。
  private var subscriptionHeroCard: some View {
    let stats = overviewStats
    let accent = appearance.accentColor
    let episodeFraction: Double =
      stats.totalEpisodes > 0
      ? min(max(Double(stats.completedEpisodes) / Double(stats.totalEpisodes), 0), 1)
      : 0
    let completionPercent = Int((episodeFraction * 100).rounded())

    return CinematicPanel(padding: 16) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top, spacing: 12) {
          VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Text("\(stats.activeCount)")
                .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
              Text("部在追")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
              if stats.pausedCount > 0 {
                NativeAdaptiveBadge("已暂停 \(stats.pausedCount)", tint: NativeTheme.badgeMutedText)
              }
              if stats.washingCount > 0 {
                NativeAdaptiveBadge("洗版 \(stats.washingCount) 部", tint: NativeTheme.warning)
              }
              if stateFilter != .all || effectiveSortMode != .dateDesc {
                NativeAdaptiveBadge(
                  stateFilter != .all ? stateFilter.rawValue : effectiveSortMode.rawValue,
                  tint: NativeTheme.info
                )
              }
            }

            if stats.totalEpisodes > 0 {
              Text(
                "已完成 \(stats.completedEpisodes)/\(stats.totalEpisodes) 集 · 待更 \(stats.lackEpisodes) 集"
              )
              .font(.caption.monospacedDigit().weight(.medium))
              .foregroundStyle(.secondary)
            } else {
              Text(
                policyStore.isResourceSearchEnabled
                  ? "自动追踪站点更新并匹配最佳资源" : "自动追踪追剧与媒体订阅状态"
              )
              .font(.caption)
              .foregroundStyle(.secondary)
            }
          }

          Spacer(minLength: 6)

          if stats.totalEpisodes > 0 {
            VStack(alignment: .trailing, spacing: 2) {
              Text("\(completionPercent)%")
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(accent)
              Text("集数进度")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
          }
        }

        if stats.totalEpisodes > 0 {
          GeometryReader { proxy in
            let fullWidth = max(proxy.size.width, 1)
            let filledWidth =
              stats.completedEpisodes > 0
              ? max(fullWidth * episodeFraction, 8)
              : 0
            ZStack(alignment: .leading) {
              Capsule()
                .fill(NativeTheme.chipFill)
              if filledWidth > 0 {
                Capsule()
                  .fill(
                    LinearGradient(
                      colors: [accent, NativeTheme.pink],
                      startPoint: .leading,
                      endPoint: .trailing
                    )
                  )
                  .frame(width: filledWidth)
              }
            }
          }
          .frame(height: 6.5)
          .accessibilityHidden(true)
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-subscriptions-overview")
  }

  /// 下拉后显示的顶部搜索框 + 右侧状态与排序下拉圆形按钮（对齐插件页默认隐藏、下拉呼出交互）。
  private var searchAndSortRow: some View {
    HStack(spacing: 8) {
      inlineSearchField
      Menu {
        Section("订阅状态") {
          ForEach(StateFilter.allCases) { option in
            Button {
              stateFilter = option
            } label: {
              if stateFilter == option {
                Label(option.rawValue, systemImage: "checkmark")
              } else {
                Text(option.rawValue)
              }
            }
          }
        }
        Section("排序方式") {
          ForEach(availableSortOptions) { option in
            Button {
              sortMode = option
            } label: {
              if effectiveSortMode == option {
                Label(option.rawValue, systemImage: "checkmark")
              } else {
                Text(option.rawValue)
              }
            }
          }
        }
      } label: {
        let hasActiveSortOrState = stateFilter != .all || effectiveSortMode != .dateDesc
        filterMenuButtonFace(hasActiveSortOrState: hasActiveSortOrState)
      }
      .accessibilityLabel("筛选与排序")
      .accessibilityIdentifier("native-subscriptions-filter-menu")
    }
  }

  /// 右侧筛选按钮表面：iOS 26 使用液态玻璃圆形交互材质，旧系统回退高透毛玻璃描边圆。
  @ViewBuilder
  private func filterMenuButtonFace(hasActiveSortOrState: Bool) -> some View {
    let icon = Image(systemName: "line.3.horizontal.decrease")
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(hasActiveSortOrState ? appearance.accentColor : .primary.opacity(0.86))
      .frame(width: 38, height: 38)
    if #available(iOS 26, *), !reduceTransparency {
      icon
        .background {
          if hasActiveSortOrState {
            Circle()
              .fill(appearance.accentColor.opacity(colorScheme == .light ? 0.14 : 0.22))
          }
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .overlay {
          if hasActiveSortOrState {
            Circle().strokeBorder(appearance.accentColor.opacity(0.40), lineWidth: 0.8)
          }
        }
    } else {
      icon
        .background {
          Circle()
            .fill(.ultraThinMaterial)
            .overlay {
              Circle()
                .fill(
                  hasActiveSortOrState
                    ? appearance.accentColor.opacity(colorScheme == .light ? 0.14 : 0.20)
                    : NativeTheme.fieldFill
                )
            }
            .overlay {
              Circle()
                .strokeBorder(
                  hasActiveSortOrState
                    ? appearance.accentColor.opacity(0.36)
                    : NativeTheme.fieldBorder,
                  lineWidth: 0.7
                )
            }
        }
    }
  }

  /// 下拉展开的紧凑片名搜索胶囊（支持实时过滤、焦点保持与一键清空）。
  private var inlineSearchField: some View {
    let fieldContent = HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      TextField("筛选已订阅片名…", text: $searchText)
        .font(.subheadline)
        .focused($isSearchFocused)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.search)
        .accessibilityIdentifier("native-subscriptions-search")
      if !searchText.isEmpty {
        Button {
          searchText = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("清除筛选关键词")
      }
    }
    .padding(.horizontal, 12)
    .frame(height: 38)

    return Group {
      if #available(iOS 26, *), !reduceTransparency {
        fieldContent
          .glassEffect(.regular.interactive(), in: .capsule)
      } else {
        fieldContent
          .background {
            Capsule()
              .fill(.ultraThinMaterial)
              .overlay {
                Capsule().fill(NativeTheme.fieldFill)
              }
              .overlay {
                Capsule().strokeBorder(NativeTheme.fieldBorder, lineWidth: 0.7)
              }
          }
      }
    }
  }

  /// 当前分类是否允许按缺失集数排序（电影、音乐不适用，对齐 Web 规则）。
  private var allowsLackEpisodeSort: Bool {
    filter == .all || filter == .tv
  }

  /// 当前分类下可见的排序选项。
  private var availableSortOptions: [SubscribeSortOption] {
    SubscribeSortModel.availableOptions(allowsLackEpisode: allowsLackEpisodeSort)
  }

  /// 当前实际生效的排序方式。
  private var effectiveSortMode: SubscribeSortOption {
    SubscribeSortModel.normalizeOption(sortMode, allowsLackEpisode: allowsLackEpisodeSort)
  }

  /// 服务端已完成基础筛选与排序，此处补充音乐策略开关与「仅洗版」筛选。
  private var filteredItems: [NativeSubscribeItem] {
    items.filter { item in
      guard policyStore.isMusicEnabled || item.type != "音乐" else { return false }
      if stateFilter == .washing {
        return item.bestVersion == 1
      }
      return true
    }
  }

  /// 顶部分类胶囊筛选栏，同时展示各分类真实条数。
  private var filterBar: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(Filter.allCases.filter { policyStore.isMusicEnabled || $0 != .music }) { option in
          let count = countFor(option)
          let selected = filter == option
          Button {
            withAnimation(.easeOut(duration: 0.18)) {
              filter = option
            }
          } label: {
            Text(count > 0 ? "\(option.rawValue) \(count)" : option.rawValue)
              .font(.subheadline.weight(selected ? .semibold : .regular))
              .foregroundStyle(.primary.opacity(selected ? 0.98 : 0.78))
              .padding(.horizontal, 13)
              .padding(.vertical, 7)
              .background {
                Capsule()
                  .fill(
                    selected
                      ? appearance.accentColor.opacity(colorScheme == .light ? 0.16 : 0.22)
                      : NativeTheme.chipFill
                  )
                  .overlay {
                    Capsule()
                      .strokeBorder(
                        selected ? appearance.accentColor.opacity(0.42) : NativeTheme.chipBorder,
                        lineWidth: 0.7
                      )
                  }
              }
              .frame(minHeight: 36)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-subscriptions-filter-\(option.rawValue)")
        }
      }
    }
  }

  /// 统计单个分类下的真实订阅条目数（优先使用服务端返回的完整分类统计）。
  private func countFor(_ option: Filter) -> Int {
    if typeCounts.all > 0 {
      switch option {
      case .all:
        return policyStore.isMusicEnabled
          ? typeCounts.all : max(0, typeCounts.all - typeCounts.music)
      case .movie: return typeCounts.movie
      case .tv: return typeCounts.tv
      case .music: return typeCounts.music
      }
    }
    switch option {
    case .all: return items.count
    case .movie: return items.filter { $0.type == "电影" }.count
    case .tv: return items.filter { $0.type == "电视剧" }.count
    case .music: return items.filter { $0.type == "音乐" }.count
    }
  }

  /// 检测底部是否位于视口内，确保订阅数据足够时自动续载至满屏。
  @ViewBuilder
  private var subscriptionsPaginationTrigger: some View {
    if hasMore, !isLoading, !isLoadingMore, !loadFailed, !loadMoreFailed, !filteredItems.isEmpty {
      let height = viewportHeight
      Color.clear
        .frame(height: 1)
        .accessibilityHidden(true)
        .onGeometryChange(for: Bool.self) { geometry in
          let bottom = geometry.frame(in: .named(Self.scrollCoordinateSpace)).maxY
          return height > 0 && bottom >= 0 && bottom <= height + 240
        } action: { reachedEnd in
          if reachedEnd {
            Task { await loadNextPage() }
          }
        }
        .id("\(queryGeneration.uuidString)-\(currentPage)")
    }
  }

  /// 排序模式提示条，提供保存状态和退出入口。
  private var sortModeBanner: some View {
    CinematicPanel(padding: 12) {
      HStack(spacing: 10) {
        Image(systemName: "arrow.up.arrow.down.circle.fill")
          .foregroundStyle(appearance.accentColor)
        Text(isSavingOrder ? "正在保存自定义顺序…" : "排序模式：点击卡片右侧上下按钮调整顺序")
          .font(.footnote.weight(.medium))
          .foregroundStyle(.primary)
        Spacer()
        Button("完成") {
          isSortMode = false
        }
        .font(.footnote.weight(.semibold))
        .buttonStyle(.bordered)
      }
    }
  }

  /// 多选批量操作悬浮底栏，支持全选、批量启用、批量暂停与批量删除。
  private var batchActionBar: some View {
    let loadedIDs = Set(filteredItems.map(\.id))
    let allSelected = !loadedIDs.isEmpty && loadedIDs.isSubset(of: selectedIDs)
    return HStack(spacing: 10) {
      Button(allSelected ? "取消全选" : "全选") {
        if allSelected {
          selectedIDs.subtract(loadedIDs)
        } else {
          selectedIDs.formUnion(loadedIDs)
        }
      }
      .font(.footnote.weight(.semibold))
      .disabled(filteredItems.isEmpty || isBatchMutating)

      Text("已选 \(selectedIDs.count)")
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)

      Spacer(minLength: 4)

      Button("启用") {
        Task { await performBatchStatus(state: "R") }
      }
      .font(.footnote.weight(.semibold))
      .disabled(selectedIDs.isEmpty || isBatchMutating)

      Button("暂停") {
        Task { await performBatchStatus(state: "S") }
      }
      .font(.footnote.weight(.semibold))
      .disabled(selectedIDs.isEmpty || isBatchMutating)

      Button("删除", role: .destructive) {
        confirmBatchDelete = true
      }
      .font(.footnote.weight(.semibold))
      .disabled(selectedIDs.isEmpty || isBatchMutating)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(.ultraThinMaterial)
    .overlay(alignment: .top) {
      Divider()
    }
  }

  // MARK: - 单条订阅卡片

  /// 单条订阅影院暗卡：支持普通浏览、多选勾选以及自定义排序模式上下调序。
  private func subscribeCard(_ item: NativeSubscribeItem, index: Int, totalVisible: Int)
    -> some View
  {
    let poster = NativeMediaDetailPage.resolveArtwork(
      item.poster, source: item.mediaSource ?? "themoviedb")
    let backdrop = NativeMediaDetailPage.resolveArtwork(
      item.backdrop, source: item.mediaSource ?? "themoviedb")
    let isMutating = mutatingID == item.id
    let isSelected = selectedIDs.contains(item.id)
    return NativeSubscribeRowCardContainer(
      session: session,
      posterReference: poster,
      backdropReference: backdrop,
      mediaType: item.type,
      isPaused: item.isPaused,
      colorScheme: colorScheme
    ) { onPosterResolved in
      HStack(alignment: .top, spacing: 13) {
        posterView(poster, vote: item.vote, onImageResolved: onPosterResolved)
          .nativeMediaZoomSource(
            id: item.detailIdentity != nil ? "sub-card|\(item.id)" : nil,
            in: detailZoomNamespace, cornerRadius: 12)

        VStack(alignment: .leading, spacing: 7) {
          HStack(alignment: .top, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Text(item.name)
                .font(.headline)
                .foregroundStyle(Color(red: 0.973, green: 0.980, blue: 0.988))
                .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

              if let seasonTag = item.seasonTag {
                seasonTagBadge(seasonTag)
              }
            }

            Spacer(minLength: 4)
            if isMutating {
              // 菜单触发的暂停/恢复/搜索仍在进行时，在状态角标旁给出轻量进度反馈。
              ProgressView()
                .tint(.white.opacity(0.85))
                .controlSize(.mini)
            }
            if isBatchMode {
              Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3.weight(.semibold))
                .foregroundStyle(isSelected ? appearance.accentColor : Color.white.opacity(0.75))
            } else if isSortMode {
              HStack(spacing: 4) {
                Button {
                  Task { await moveSubscribeItem(at: index, offset: -1) }
                } label: {
                  Image(systemName: "arrow.up.circle.fill")
                    .font(.title3)
                    .foregroundStyle(
                      index > 0 ? Color.white.opacity(0.92) : Color.white.opacity(0.32))
                }
                .buttonStyle(.plain)
                .disabled(index <= 0 || isSavingOrder)

                Button {
                  Task { await moveSubscribeItem(at: index, offset: 1) }
                } label: {
                  Image(systemName: "arrow.down.circle.fill")
                    .font(.title3)
                    .foregroundStyle(
                      index + 1 < totalVisible
                        ? Color.white.opacity(0.92) : Color.white.opacity(0.32)
                    )
                }
                .buttonStyle(.plain)
                .disabled(index + 1 >= totalVisible || isSavingOrder)
              }
            } else {
              HStack(spacing: 2) {
                stateBadge(item)
                Menu {
                  cardMenuActions(for: item)
                } label: {
                  Image(systemName: "ellipsis")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .frame(width: 28, height: 28)
                    .background {
                      Circle()
                        .fill(Color.black.opacity(0.32))
                        .overlay {
                          Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                        }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -10)
                .padding(.trailing, -8)
                .accessibilityLabel(L10n.text("更多操作"))
                .accessibilityIdentifier("native-subscribe-card-menu-\(item.id)")
              }
            }
          }

          HStack(spacing: 8) {
            if let year = item.year, !year.isEmpty {
              Text(year)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.80))
            }
            if let type = item.type, !type.isEmpty {
              Text(type)
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.80))
            }
            if item.type == "电影" && policyStore.isResourceSearchEnabled {
              Text(item.bestVersion == 1 ? "持续匹配更优洗版资源" : "等待高优先级资源命中")
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.74))
                .lineLimit(1)
            }
          }
          .shadow(color: .black.opacity(0.45), radius: 1.5, y: 1)

          if let projection = item.progressProjection {
            subscribeTickStrip(projection, item: item)
              .padding(.top, 1)
          } else if item.airScheduleRequest != nil {
            // 电影或无刻度条卡片将时间条轻锚定在海报底部，避免右侧下半区留白偏空。
            Spacer(minLength: 4)
          }

          if let request = item.airScheduleRequest {
            NativeSubscribeAirTimeLine(
              session: session,
              request: request,
              refreshToken: airRefreshToken,
              tint: item.isPaused
                ? Color.white.opacity(0.68)
                : NativeSubscribeOnMediaPalette.luminousAccent(appearance.accentColor),
              onDarkMedia: true
            )
            .padding(.top, 2)
            .accessibilityIdentifier("native-subscribe-airtime-\(item.id)")
          }
        }
        .frame(minHeight: 114, alignment: .top)
      }
    }
    .overlay {
      if isBatchMode && isSelected {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .strokeBorder(appearance.accentColor, lineWidth: 2)
      }
    }
    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .onTapGesture {
      if isBatchMode {
        if selectedIDs.contains(item.id) {
          selectedIDs.remove(item.id)
        } else {
          selectedIDs.insert(item.id)
        }
      } else if !isSortMode {
        viewingFilesItem = item
      }
    }
    .contextMenu {
      if !isBatchMode && !isSortMode {
        cardMenuActions(for: item)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isButton)
    .accessibilityIdentifier("native-subscribe-card-\(item.id)")
  }

  /// 画上季号微胶囊：深色高遮蔽底配高对比白字，不随浅色模式丢失层次。
  private func seasonTagBadge(_ text: String) -> some View {
    Text(text)
      .font(.caption2.weight(.semibold).monospacedDigit())
      .foregroundStyle(Color.white.opacity(0.92))
      .padding(.horizontal, 6.5)
      .padding(.vertical, 2.5)
      .background {
        Capsule()
          .fill(Color.white.opacity(0.16))
          .overlay { Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5) }
      }
  }

  /// 订阅卡片长按菜单操作项（对齐 Web `SubscribeCard.vue`）。
  @ViewBuilder
  private func cardMenuActions(for item: NativeSubscribeItem) -> some View {
    if policyStore.isResourceSearchEnabled {
      Button {
        Task { await searchSubscribe(item) }
      } label: {
        Label("立即搜索", systemImage: "magnifyingglass")
      }
      .disabled(mutatingID != nil)
    }

    Button {
      viewingFilesItem = item
    } label: {
      Label("文件详情", systemImage: "doc.text.magnifyingglass")
    }
    if let identity = item.detailIdentity {
      Button {
        detailZoomSourceID = "sub-card|\(item.id)"
        detailDestination = identity
      } label: {
        Label("媒体详情", systemImage: "film")
      }
    }
    Button {
      editingItem = item
    } label: {
      Label("编辑订阅规则", systemImage: "slider.horizontal.3")
    }
    Button {
      Task { await toggleStatus(item) }
    } label: {
      Label(
        item.isPaused ? "恢复订阅" : "暂停订阅",
        systemImage: item.isPaused ? "play.fill" : "pause.fill"
      )
    }
    .disabled(mutatingID != nil)

    Button(role: .destructive) {
      pendingDelete = item
    } label: {
      Label("取消订阅", systemImage: "trash")
    }
  }

  /// 离散剧集/曲目胶片刻度格：在剧照背景上强化空槽暗底与高对比浅色文字，支持逐集缺口与洗版三态清晰呈现。
  private func subscribeTickStrip(
    _ projection: SubscribeProgressProjection,
    item: NativeSubscribeItem
  ) -> some View {
    let activeTint: Color =
      item.isPaused
      ? Color.white.opacity(0.62)
      : (projection.isBestVersion
        ? Color(red: 1.00, green: 0.82, blue: 0.44)
        : NativeSubscribeOnMediaPalette.luminousAccent(appearance.accentColor))
    let tickCount = projection.ticks.count
    let spacing: CGFloat = tickCount <= 10 ? 4 : (tickCount <= 18 ? 3.5 : 2.5)
    let compactFixedWidth = tickCount <= 10

    return VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(projection.summaryText)
          .font(.caption.weight(.medium).monospacedDigit())
          .foregroundStyle(
            Color.white.opacity(projection.completed > 0 || projection.acquired > 0 ? 0.92 : 0.78)
          )
          .shadow(color: .black.opacity(0.50), radius: 1.5, y: 1)
          .lineLimit(1)
        Spacer(minLength: 4)
        if let detail = projection.detailText {
          Text(detail)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(
              projection.missingNumbers.isEmpty
                ? Color.white.opacity(0.76)
                : activeTint
            )
            .shadow(color: .black.opacity(0.55), radius: 1.5, y: 1)
            .lineLimit(1)
            .truncationMode(.tail)
        }
      }
      HStack(spacing: spacing) {
        ForEach(Array(projection.ticks.enumerated()), id: \.offset) { _, state in
          subscribeTickCell(state: state, tint: activeTint, fixedCompactWidth: compactFixedWidth)
        }
        if compactFixedWidth {
          Spacer(minLength: 0)
        }
      }
      .frame(height: 8)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(projection.accessibilitySummary)
    .accessibilityIdentifier("native-subscribe-ticks-\(item.id)")
  }

  /// 单个胶片刻度格：已收齐为发光实格、部分/初版为暗底半透描边格、未获取为深色凹陷空槽，在任何剧照之上均清晰可辨。
  private func subscribeTickCell(
    state: SubscribeTickState,
    tint: Color,
    fixedCompactWidth: Bool
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 2.5, style: .continuous)
    return Group {
      switch state {
      case .complete:
        shape
          .fill(
            LinearGradient(
              colors: [tint, tint.opacity(0.80)],
              startPoint: .top,
              endPoint: .bottom
            )
          )
          .overlay {
            shape.strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5)
          }
      case .partial:
        shape
          .fill(Color(red: 10 / 255, green: 15 / 255, blue: 24 / 255).opacity(0.45))
          .overlay { shape.fill(tint.opacity(0.38)) }
          .overlay {
            shape.strokeBorder(tint.opacity(0.88), lineWidth: 0.85)
          }
      case .empty:
        shape
          .fill(Color(red: 10 / 255, green: 15 / 255, blue: 24 / 255).opacity(0.50))
          .overlay {
            shape.strokeBorder(Color.white.opacity(0.26), lineWidth: 0.65)
          }
      }
    }
    .frame(width: fixedCompactWidth ? 16 : nil, height: 8)
    .frame(maxWidth: fixedCompactWidth ? nil : .infinity)
  }

  /// `76×114pt` 2:3 竖版海报，带微光细描边、托底阴影与左下角评分徽标，并在加载完成后触发主色采样回调。
  private func posterView(
    _ reference: String?,
    vote: Double?,
    onImageResolved: ((UIImage) -> Void)? = nil
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return NativeMediaArtwork(
      session: session,
      reference: reference,
      role: .poster,
      maximumWidth: 420,
      onImageResolved: onImageResolved
    )
    .frame(width: 76, height: 114)
    .clipShape(shape)
    .overlay {
      shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
    }
    .shadow(color: .black.opacity(0.45), radius: 7, y: 4)
    .overlay(alignment: .bottomLeading) {
      if let vote, vote > 0 {
        HStack(spacing: 2.5) {
          Image(systemName: "star.fill")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(.yellow)
          Text(String(format: "%.1f", vote))
            .font(.system(size: 10, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2.5)
        .background {
          Capsule().fill(.black.opacity(0.72))
        }
        .padding(5)
      }
    }
  }

  /// 压图高对比订阅运行状态徽标：深色高遮蔽胶囊底 + 高亮语义色字与细描边，在明亮特效剧照上同样锐利。
  private func stateBadge(_ item: NativeSubscribeItem) -> some View {
    let text = item.isPaused ? "已暂停" : (item.bestVersion == 1 ? "洗版" : "订阅中")
    let tint: Color =
      item.isPaused
      ? Color(red: 0.886, green: 0.910, blue: 0.941).opacity(0.84)
      : (item.bestVersion == 1
        ? Color(red: 1.00, green: 0.816, blue: 0.439)
        : Color(red: 0.431, green: 0.906, blue: 0.659))
    return Text(text)
      .font(.caption2.weight(.semibold))
      .foregroundStyle(tint)
      .padding(.horizontal, 8.5)
      .padding(.vertical, 4)
      .background {
        Capsule()
          .fill(Color(red: 10 / 255, green: 15 / 255, blue: 24 / 255).opacity(0.62))
          .overlay { Capsule().strokeBorder(tint.opacity(0.48), lineWidth: 0.7) }
      }
  }

  // MARK: - 提示条与空/错态

  /// 轻量反馈提示条。
  private func feedbackBanner(_ feedback: NativeSubscribeFeedback) -> some View {
    CinematicPanel(padding: 11) {
      HStack(spacing: 10) {
        Image(
          systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        )
        .foregroundStyle(feedback.isError ? .orange : NativeTheme.success)
        Text(feedback.message).font(.subheadline).foregroundStyle(.primary.opacity(0.92))
        Spacer(minLength: 0)
        Button {
          self.feedback = nil
        } label: {
          Image(systemName: "xmark").font(.caption.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.65)).frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.plain)
      }
    }
    .accessibilityIdentifier("native-subscriptions-feedback")
  }

  /// 尚无任何订阅时的引导空态卡片：一键前往订阅广场或打开全局搜索。
  private var welcomingEmptyCard: some View {
    let accent = appearance.accentColor
    return CinematicPanel(padding: 24) {
      VStack(spacing: 14) {
        ZStack {
          Circle()
            .fill(accent.opacity(colorScheme == .light ? 0.12 : 0.18))
            .frame(width: 60, height: 60)
          Image(systemName: "bookmark.fill")
            .font(.title2.weight(.semibold))
            .foregroundStyle(accent)
        }
        VStack(spacing: 6) {
          Text("还没有正在追踪的订阅")
            .font(.title3.weight(.bold))
            .foregroundStyle(.primary)
          if canShare {
            Text("去订阅广场发现热门榜单与社区规则，或直接搜索想看的电影与剧集。")
              .font(.footnote)
              .foregroundStyle(.secondary)
              .multilineTextAlignment(.center)
          }
        }

        HStack(spacing: 10) {
          if canShare {
            NavigationLink {
              NativeSubscribeCommunityPage(
                session: session,
                onSubscribed: {
                  NativePageDataCache.shared.remove("subscriptions|list", session: session)
                  attempt += 1
                }
              )
            } label: {
              Label("逛逛订阅广场", systemImage: "flame.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
                .background {
                  Capsule().fill(accent)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-subscriptions-empty-community")
          }

          if let onOpenGlobalSearch {
            Button(action: onOpenGlobalSearch) {
              Label("全局搜索", systemImage: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
                .background {
                  Capsule()
                    .fill(NativeTheme.chipFill)
                    .overlay {
                      Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-subscriptions-empty-search")
          }
        }
        .padding(.top, 2)
      }
      .frame(maxWidth: .infinity, minHeight: 200)
    }
    .accessibilityIdentifier("native-subscriptions-empty")
  }

  /// 当前筛选条件下无匹配项的空态卡片。
  private var filteredEmptyCard: some View {
    CinematicPanel(padding: 20) {
      VStack(spacing: 10) {
        Image(systemName: "line.3.horizontal.decrease.circle")
          .font(.title)
          .foregroundStyle(.secondary)
        Text("暂无匹配的订阅")
          .font(.headline)
        Text("尝试切换上方分类、状态过滤或清空搜索关键词。")
          .font(.footnote)
          .foregroundStyle(.secondary)
        if filter != .all || stateFilter != .all || !searchText.isEmpty {
          Button {
            withAnimation(.easeOut(duration: 0.18)) {
              filter = .all
              stateFilter = .all
              searchText = ""
            }
          } label: {
            Text("重置筛选条件")
              .font(.caption.weight(.semibold))
              .foregroundStyle(appearance.accentColor)
              .padding(.horizontal, 14)
              .frame(minHeight: 34)
              .background {
                Capsule()
                  .fill(appearance.accentColor.opacity(0.14))
              }
          }
          .buttonStyle(.plain)
        }
      }
      .frame(maxWidth: .infinity, minHeight: 140)
    }
  }

  /// 载入失败重试卡片：明确展示网络、权限、响应过大或服务不可用等固定原因。
  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label("暂时无法载入订阅列表", systemImage: "exclamationmark.triangle").font(.headline)
        if let failureReason {
          Text(failureReason)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("native-subscriptions-failure-reason")
        }
        Button("重试") { attempt += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-subscriptions-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  // MARK: - 数据请求与状态变更

  /// 订阅列表需一次提供完整的统计、分类计数、搜索与排序数据；大订阅实例展开后可能超过默认 4 MB
  /// 响应上限，因此仅对该已认证端点放宽至 APIEndpoint 允许的上限，同时保留通用传输保护。
  private static let subscriptionsResponseLimit = 32 * 1024 * 1024

  /// 当前筛选条件对应的服务端 `type` 参数。
  private var serverTypeParam: String? {
    switch filter {
    case .all: nil
    case .movie: "电影"
    case .tv: "电视剧"
    case .music: "音乐"
    }
  }

  /// 当前状态过滤对应的服务端 `status` 参数。
  private var serverStatusParam: String? {
    switch stateFilter {
    case .all, .washing: nil
    case .running: "active"
    case .paused: "paused"
    }
  }

  /// 从 `GET /api/v1/subscribe/page` 分页加载第 1 页；连接旧版后端时自动回退至 `GET /api/v1/subscribe/` 本地筛选排序切片。
  private func load(forceRefresh: Bool = false) async {
    let gen = UUID()
    queryGeneration = gen
    if items.isEmpty { isLoading = true }
    isLoadingMore = false
    loadFailed = false
    loadMoreFailed = false
    failureReason = nil
    currentPage = 1
    hasMore = false
    defer { if queryGeneration == gen { isLoading = false } }
    do {
      let page = try await fetchSubscribePage(page: 1)
      guard !Task.isCancelled, queryGeneration == gen else { return }
      items = page.items
      totalMatchedCount = page.total
      typeCounts = page.typeCounts
      hasMore = page.hasMore
      currentPage = 1
      let visibleIDs = Set(items.map(\.id))
      selectedIDs = selectedIDs.intersection(visibleIDs)
    } catch is CancellationError {
      return
    } catch {
      guard queryGeneration == gen else { return }
      if items.isEmpty {
        loadFailed = true
        failureReason = Self.loadFailureMessage(error)
      }
    }
  }

  /// 滚动触底或首屏未满时继续加载下一页，按 ID 去重追加并保留当前多选状态。
  private func loadNextPage() async {
    guard !isLoading, !isLoadingMore, hasMore else { return }
    let gen = queryGeneration
    let nextPage = currentPage + 1
    isLoadingMore = true
    loadMoreFailed = false
    defer { if queryGeneration == gen { isLoadingMore = false } }
    do {
      let page = try await fetchSubscribePage(page: nextPage)
      guard !Task.isCancelled, queryGeneration == gen else { return }
      var seen = Set(items.map(\.id))
      let additions = page.items.filter { seen.insert($0.id).inserted }
      items.append(contentsOf: additions)
      totalMatchedCount = page.total
      typeCounts = page.typeCounts
      currentPage = nextPage
      hasMore = page.hasMore && !page.items.isEmpty
    } catch is CancellationError {
      return
    } catch {
      guard queryGeneration == gen else { return }
      loadMoreFailed = true
    }
  }

  /// 请求指定页的服务端订阅数据，兼容旧版后端自动回退。
  private func fetchSubscribePage(page: Int) async throws -> NativeSubscribePageDTO {
    var query: [URLQueryItem] = [
      URLQueryItem(name: "page", value: String(max(1, page))),
      URLQueryItem(name: "count", value: String(pageSize)),
      URLQueryItem(name: "sort_by", value: effectiveSortMode.serverSortBy),
      URLQueryItem(name: "sort_order", value: effectiveSortMode.serverSortOrder),
    ]
    if let typeParam = serverTypeParam {
      query.append(URLQueryItem(name: "type", value: typeParam))
    }
    if let statusParam = serverStatusParam {
      query.append(URLQueryItem(name: "status", value: statusParam))
    }
    if !committedSearch.isEmpty {
      query.append(URLQueryItem(name: "keyword", value: committedSearch))
    }
    do {
      let endpoint = try APIEndpoint(path: ["subscribe", "page"], query: query)
      return try await session.request(
        endpoint, as: NativeSubscribePageDTO.self, requiring: .init(category: .subscribe)
      ).value
    } catch {
      // 仅对旧服务端缺失端点（404/422）回退至全量列表，避免吞掉鉴权或网络错误。
      guard Self.shouldFallbackLegacySubscribeList(error) else { throw error }
      let endpoint = try APIEndpoint(
        path: ["subscribe"],
        maximumResponseBytes: Self.subscriptionsResponseLimit,
        trailingSlash: true
      )
      let all = try await session.request(
        endpoint, as: [NativeSubscribeItem].self, requiring: .init(category: .subscribe)
      ).value
      return buildLegacySubscribePage(from: all, page: page)
    }
  }

  /// 判断错误是否来自旧服务端尚未提供 `/subscribe/page`。
  private static func shouldFallbackLegacySubscribeList(_ error: any Error) -> Bool {
    if case NativeSessionFailure.api(let apiError) = error {
      return shouldFallbackLegacySubscribeList(apiError)
    }
    if let apiError = error as? APIError {
      switch apiError {
      case .notFound: return true
      case .httpStatus(let code): return code == 404 || code == 422
      default: return false
      }
    }
    return false
  }

  /// 连接旧服务端时在本地按同一条件筛选、排序并切片，保证降级可用。
  private func buildLegacySubscribePage(from all: [NativeSubscribeItem], page: Int)
    -> NativeSubscribePageDTO
  {
    let counts = NativeSubscribeTypeCountsDTO(
      all: all.count,
      movie: all.filter { $0.type == "电影" }.count,
      tv: all.filter { $0.type == "电视剧" }.count,
      music: all.filter { $0.type == "音乐" }.count
    )
    let lowered = committedSearch.lowercased()
    let matched = all.filter { item in
      guard policyStore.isMusicEnabled || item.type != "音乐" else { return false }
      if let typeParam = serverTypeParam, item.type != typeParam { return false }
      switch stateFilter {
      case .all: break
      case .running: if item.isPaused { return false }
      case .paused: if !item.isPaused { return false }
      case .washing: if item.bestVersion != 1 { return false }
      }
      if !lowered.isEmpty && !item.displayTitle.lowercased().contains(lowered) { return false }
      return true
    }
    let orderMap = Dictionary(uniqueKeysWithValues: customOrderIDs.enumerated().map { ($1, $0) })
    let sorted = matched.sorted { lhs, rhs in
      SubscribeSortModel.isOrderedBefore(
        mode: effectiveSortMode,
        lhsID: lhs.id,
        lhsTitle: lhs.displayTitle,
        lhsDate: lhs.date,
        lhsLastUpdate: lhs.lastUpdate,
        lhsLackEpisode: lhs.lackEpisode,
        lhsProgress: lhs.progressProjection?.fraction ?? 0,
        rhsID: rhs.id,
        rhsTitle: rhs.displayTitle,
        rhsDate: rhs.date,
        rhsLastUpdate: rhs.lastUpdate,
        rhsLackEpisode: rhs.lackEpisode,
        rhsProgress: rhs.progressProjection?.fraction ?? 0,
        customOrderMap: orderMap
      )
    }
    let start = max(0, (page - 1) * pageSize)
    let slice =
      start < sorted.count ? Array(sorted[start..<min(start + pageSize, sorted.count)]) : []
    return NativeSubscribePageDTO(
      items: slice,
      total: sorted.count,
      page: page,
      count: pageSize,
      hasMore: start + slice.count < sorted.count,
      typeCounts: counts
    )
  }

  /// 切换多选模式，与排序模式互斥。
  private func toggleBatchMode() {
    if isBatchMode {
      isBatchMode = false
      selectedIDs.removeAll()
    } else {
      isSortMode = false
      isBatchMode = true
    }
  }

  /// 切换自定义排序模式，与多选模式互斥；进入时加载完整顺序配置以保护未加载页顺序。
  private func toggleSortMode() {
    if isSortMode {
      isSortMode = false
      return
    }
    guard canEnterSortMode else { return }
    isBatchMode = false
    selectedIDs.removeAll()
    sortMode = .custom
    isSortMode = true
    Task { await loadCustomOrderConfig() }
  }

  /// 读取当前分类的用户自定义排序配置，供翻页场景合并保存。
  private func loadCustomOrderConfig() async {
    guard let key = SubscribeOrderMerger.configKey(forMediaType: serverTypeParam) else { return }
    guard let endpoint = try? APIEndpoint(path: ["user", "config", key]) else { return }
    if let dto = try? await session.request(
      endpoint, as: NativeUserOrderValueDTO.self, requiring: .init(category: .subscribe)
    ).value {
      customOrderIDs = (dto.value ?? []).compactMap(\.id)
    }
  }

  /// 在排序模式下移动已加载订阅并把合并后的完整顺序提交到服务端。
  private func moveSubscribeItem(at index: Int, offset: Int) async {
    let target = index + offset
    guard items.indices.contains(index), items.indices.contains(target), !isSavingOrder else {
      return
    }
    guard let key = SubscribeOrderMerger.configKey(forMediaType: serverTypeParam) else { return }
    let previousItems = items
    let previousOrder = customOrderIDs
    items.swapAt(index, target)
    let merged = SubscribeOrderMerger.merge(
      loadedIDs: items.map(\.id),
      existingOrderIDs: customOrderIDs
    )
    customOrderIDs = merged
    isSavingOrder = true
    defer { isSavingOrder = false }
    do {
      let body = try JSONEncoder().encode(merged.map { NativeUserOrderEntryDTO(id: $0) })
      let endpoint = try APIEndpoint(path: ["user", "config", key], method: .post, body: body)
      try await session.perform(endpoint, requiring: .init(category: .subscribe))
    } catch {
      items = previousItems
      customOrderIDs = previousOrder
      feedback = NativeSubscribeFeedback(isError: true, message: "保存订阅排序失败，已恢复原顺序。")
    }
  }

  /// 批量启用或暂停所选订阅。
  private func performBatchStatus(state: String) async {
    let targets = Array(selectedIDs)
    guard !targets.isEmpty, !isBatchMutating else { return }
    isBatchMutating = true
    defer { isBatchMutating = false }
    var succeeded = 0
    var failed = 0
    for id in targets {
      do {
        let endpoint = try APIEndpoint(
          path: ["subscribe", "status", String(id)],
          method: .put,
          query: [URLQueryItem(name: "state", value: state)]
        )
        try await session.perform(endpoint, requiring: .init(category: .subscribe))
        succeeded += 1
      } catch {
        failed += 1
      }
    }
    let actionText = state == "S" ? "暂停" : "启用"
    feedback = NativeSubscribeFeedback(
      isError: failed > 0 && succeeded == 0,
      message: failed == 0
        ? "已\(actionText) \(succeeded) 项订阅。"
        : "已\(actionText) \(succeeded) 项，失败 \(failed) 项。"
    )
    isBatchMode = false
    selectedIDs.removeAll()
    attempt += 1
  }

  /// 批量取消所选订阅，删除失败的条目保留选中便于重试。
  private func performBatchDelete() async {
    let targets = Array(selectedIDs)
    guard !targets.isEmpty, !isBatchMutating else { return }
    isBatchMutating = true
    defer { isBatchMutating = false }
    var succeeded = 0
    var failedIDs = Set<Int>()
    for id in targets {
      do {
        let endpoint = try APIEndpoint(path: ["subscribe", String(id)], method: .delete)
        try await session.perform(endpoint, requiring: .init(category: .subscribe))
        succeeded += 1
      } catch {
        failedIDs.insert(id)
      }
    }
    selectedIDs = failedIDs
    if failedIDs.isEmpty {
      isBatchMode = false
      feedback = NativeSubscribeFeedback(isError: false, message: "已删除 \(succeeded) 项订阅。")
    } else {
      feedback = NativeSubscribeFeedback(
        isError: true,
        message: "已删除 \(succeeded) 项，\(failedIDs.count) 项失败并保留选中。"
      )
    }
    attempt += 1
  }

  /// 将订阅列表载入失败转换为固定安全说明，不暴露服务端正文、地址、凭据或底层错误信息。
  private static func loadFailureMessage(_ error: any Error) -> String {
    if let failure = error as? NativeSessionFailure {
      switch failure {
      case .api(let apiError):
        return loadFailureMessage(apiError)
      case .permissionDenied:
        return "当前账号没有查看订阅的权限。"
      case .notAuthenticated, .invalidated:
        return "登录已过期，请重新登录。"
      default:
        return "请检查网络连接或服务状态后重试。"
      }
    }
    if let apiError = error as? APIError {
      return loadFailureMessage(apiError)
    }
    return "请检查网络连接或服务状态后重试。"
  }

  /// 按 `APIError` 稳定分类给出可操作的失败原因，避免所有异常都只显示同一句话。
  private static func loadFailureMessage(_ error: APIError) -> String {
    switch error {
    case .responseTooLarge:
      return "订阅列表响应数据过大，超出客户端载入上限，请减少订阅数量后重试。"
    case .timedOut:
      return "请求超时，请检查网络连接后重试。"
    case .unauthorized:
      return "登录已过期，请重新登录。"
    case .forbidden:
      return "当前账号没有查看订阅的权限。"
    case .rateLimited:
      return "请求过于频繁，请稍后再试。"
    case .invalidResponse:
      return "服务响应格式异常，请确认服务端版本后重试。"
    case .invalidEndpoint:
      return "无法构造订阅请求，请检查服务地址。"
    case .cloudflareAccessRequired:
      return "需要先完成 Cloudflare Access 验证。"
    case .notFound:
      return "服务端未提供订阅列表接口，请确认服务端版本。"
    case .redirectRefused:
      return "服务重定向被拒绝，请检查服务地址。"
    case .unavailable, .httpStatus:
      return "服务暂时不可用，请稍后重试。"
    case .businessFailure:
      return "服务端未能返回订阅列表，请稍后重试。"
    default:
      return "请检查网络连接或服务状态后重试。"
    }
  }

  /// 触发单条订阅立即搜索（对齐 Web `POST /api/v1/subscribe/search/{id}`），防连点并按排队/进行中状态提示。
  private func searchSubscribe(_ item: NativeSubscribeItem) async {
    guard mutatingID == nil else { return }
    mutatingID = item.id
    defer { mutatingID = nil }
    do {
      let endpoint = try APIEndpoint(
        path: ["subscribe", "search", String(item.id)],
        method: .post,
        responseContract: .payload
      )
      let raw = try await session.requestPayload(
        endpoint, requiring: .init(category: .subscribe)
      ).value
      try Task.checkCancellation()
      let envelope = try? JSONDecoder().decode(NativeSubscribeSearchEnvelope.self, from: raw)
      if envelope?.success == false {
        let errMsg = envelope?.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        feedback = NativeSubscribeFeedback(
          isError: true,
          message: (errMsg?.isEmpty == false ? errMsg! : "触发订阅搜索失败，请稍后重试。")
        )
        return
      }
      let alreadyRunning =
        envelope?.data?.queuedCount == 0 && (envelope?.data?.ongoingCount ?? 0) > 0
      feedback = NativeSubscribeFeedback(
        isError: false,
        message: alreadyRunning
          ? "\(item.name) 已经在搜索中，请稍候"
          : "\(item.name) 已安排搜索，很快开始"
      )
      await load(forceRefresh: true)
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeSubscribeFeedback(isError: true, message: "触发订阅搜索失败，请稍后重试。")
    }
  }

  /// 单次切换订阅暂停/恢复状态（`PUT /api/v1/subscribe/status/{id}?state=S|R`）。
  private func toggleStatus(_ item: NativeSubscribeItem) async {
    mutatingID = item.id
    defer { mutatingID = nil }
    let nextState = item.isPaused ? "R" : "S"
    do {
      let endpoint = try APIEndpoint(
        path: ["subscribe", "status", String(item.id)],
        method: .put,
        query: [URLQueryItem(name: "state", value: nextState)])
      try await session.perform(endpoint, requiring: .init(category: .subscribe))
      try Task.checkCancellation()
      if let index = items.firstIndex(where: { $0.id == item.id }) {
        items[index].state = nextState
        NativePageDataCache.shared.set(items, for: "subscriptions|list", session: session)
      }
      feedback = NativeSubscribeFeedback(
        isError: false, message: nextState == "S" ? "已暂停订阅。" : "已恢复订阅。")
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeSubscribeFeedback(isError: true, message: "更新订阅状态失败，请稍后重试。")
    }
  }

  /// 二次确认后单次删除订阅（`DELETE /api/v1/subscribe/{id}`）。
  private func deleteSubscribe(_ item: NativeSubscribeItem) async {
    mutatingID = item.id
    defer { mutatingID = nil }
    do {
      let endpoint = try APIEndpoint(
        path: ["subscribe", String(item.id)], method: .delete)
      try await session.perform(endpoint, requiring: .init(category: .subscribe))
      try Task.checkCancellation()
      items.removeAll { $0.id == item.id }
      NativePageDataCache.shared.set(items, for: "subscriptions|list", session: session)
      feedback = NativeSubscribeFeedback(isError: false, message: "已取消订阅。")
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeSubscribeFeedback(isError: true, message: "取消订阅失败，请稍后重试。")
    }
  }
}

/// 订阅操作结果提示。
private struct NativeSubscribeFeedback {
  let isError: Bool
  let message: String
}

/// 订阅分页接口返回的各媒体类型计数。
private struct NativeSubscribeTypeCountsDTO: Decodable, Sendable, Equatable {
  let all: Int
  let movie: Int
  let tv: Int
  let music: Int

  init(all: Int = 0, movie: Int = 0, tv: Int = 0, music: Int = 0) {
    self.all = all
    self.movie = movie
    self.tv = tv
    self.music = music
  }
}

/// `GET /api/v1/subscribe/page` 服务端分页响应。
private struct NativeSubscribePageDTO: Decodable, Sendable {
  let items: [NativeSubscribeItem]
  let total: Int
  let page: Int
  let count: Int
  let hasMore: Bool
  let typeCounts: NativeSubscribeTypeCountsDTO

  enum CodingKeys: String, CodingKey {
    case items, total, page, count
    case hasMore = "has_more"
    case typeCounts = "type_counts"
  }
}

/// 用户订阅自定义排序项。
private struct NativeUserOrderEntryDTO: Codable, Sendable {
  let id: Int?
}

/// `GET /api/v1/user/config/{key}` 排序配置值解包。
private struct NativeUserOrderValueDTO: Decodable, Sendable {
  let value: [NativeUserOrderEntryDTO]?
}

/// 单条订阅搜索接口 `POST /api/v1/subscribe/search/{id}` 响应包装。
private struct NativeSubscribeSearchEnvelope: Decodable, Sendable {
  let success: Bool?
  let message: String?
  let data: NativeSubscribeSearchSubmission?
}

/// 用户主动发起单订阅搜索后的安排结果（对齐 Web `SubscriptionSearchSubmission`）。
private struct NativeSubscribeSearchSubmission: Decodable, Sendable {
  let queuedCount: Int?
  let ongoingCount: Int?

  enum CodingKeys: String, CodingKey {
    case queuedCount = "queued_count"
    case ongoingCount = "ongoing_count"
  }
}

/// `GET /api/v1/subscribe/` 单条订阅投影。
private struct NativeSubscribeItem: Decodable, Sendable, Identifiable {
  let id: Int
  let name: String
  let year: String?
  let type: String?
  let musicType: String?
  let season: Int?
  let poster: String?
  let backdrop: String?
  let mediaSource: String?
  let mediaID: String?
  var state: String?
  let vote: Double?
  let totalEpisode: Int?
  let startEpisode: Int?
  let lackEpisode: Int?
  let completedEpisode: Int?
  let note: [Int]?
  let bestVersion: Int?
  let bestVersionFull: Int?
  let currentPriority: Int?
  let episodePriority: [String: Int]?
  let totalTracks: Int?
  let completedTracks: Int?
  let episodeGroup: String?
  let date: String?
  let lastUpdate: String?

  /// 标题附带季号（供搜索过滤与编辑弹窗标题使用）。
  var displayTitle: String {
    if let seasonTag {
      return "\(name) \(seasonTag)"
    }
    return name
  }

  /// 电视剧季号标签（如 `S01`）。
  var seasonTag: String? {
    guard type == "电视剧", let season else { return nil }
    return "S\(String(format: "%02d", season))"
  }

  /// `S` 表示暂停。
  var isPaused: Bool { (state ?? "R").uppercased() == "S" }

  /// 剧集与音乐专辑的离散胶片刻度投影。
  var progressProjection: SubscribeProgressProjection? {
    SubscribeProgressProjection.make(
      type: type,
      musicType: musicType,
      totalEpisode: totalEpisode,
      startEpisode: startEpisode,
      lackEpisode: lackEpisode,
      completedEpisode: completedEpisode,
      note: note,
      bestVersion: bestVersion,
      bestVersionFull: bestVersionFull,
      currentPriority: currentPriority,
      episodePriority: episodePriority,
      totalTracks: totalTracks,
      completedTracks: completedTracks
    )
  }

  /// 具备规范影视身份时允许直接进入原生详情页。
  var detailIdentity: NativeMediaIdentity? {
    guard let type, ["电影", "电视剧"].contains(type),
      let source = mediaSource, !source.isEmpty,
      let mediaID, !mediaID.isEmpty
    else { return nil }
    return NativeMediaIdentity(
      source: source,
      mediaID: mediaID,
      type: type,
      seedTitle: name,
      seedPoster: poster
    )
  }

  /// 卡片「上线时间条」请求：电影取上映日期，电视剧取第一集缺集的播出日期；
  /// 音乐、缺少媒体身份或剧集已无缺集时返回 `nil`（不显示该行）。
  var airScheduleRequest: NativeSubscribeAirScheduleRequest? {
    guard let type, ["电影", "电视剧"].contains(type),
      let source = mediaSource, !source.isEmpty,
      let mediaID, !mediaID.isEmpty
    else { return nil }
    if type == "电影" {
      return NativeSubscribeAirScheduleRequest(
        source: source, mediaID: mediaID, type: type, season: nil, episodeGroup: nil,
        targetEpisode: nil)
    }
    guard let season,
      let episode = SubscribeAirSchedule.targetEpisode(
        totalEpisode: totalEpisode,
        startEpisode: startEpisode,
        lackEpisode: lackEpisode,
        completedEpisode: completedEpisode,
        note: note,
        bestVersion: bestVersion,
        bestVersionFull: bestVersionFull,
        currentPriority: currentPriority,
        episodePriority: episodePriority
      )
    else { return nil }
    return NativeSubscribeAirScheduleRequest(
      source: source, mediaID: mediaID, type: type, season: season,
      episodeGroup: episodeGroup?.isEmpty == false ? episodeGroup : nil,
      targetEpisode: episode)
  }

  /// 容错解码后端扩展字段（如历史字符串型 `note` 或不同版本缺失字段）。
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(Int.self, forKey: .id)
    name = try container.decode(String.self, forKey: .name)
    year = try? container.decodeIfPresent(String.self, forKey: .year)
    type = try? container.decodeIfPresent(String.self, forKey: .type)
    musicType = try? container.decodeIfPresent(String.self, forKey: .musicType)
    season = try? container.decodeIfPresent(Int.self, forKey: .season)
    poster = try? container.decodeIfPresent(String.self, forKey: .poster)
    backdrop = try? container.decodeIfPresent(String.self, forKey: .backdrop)
    mediaSource = try? container.decodeIfPresent(String.self, forKey: .mediaSource)
    mediaID = try? container.decodeIfPresent(String.self, forKey: .mediaID)
    state = try? container.decodeIfPresent(String.self, forKey: .state)
    vote = try? container.decodeIfPresent(Double.self, forKey: .vote)
    totalEpisode = try? container.decodeIfPresent(Int.self, forKey: .totalEpisode)
    startEpisode = try? container.decodeIfPresent(Int.self, forKey: .startEpisode)
    lackEpisode = try? container.decodeIfPresent(Int.self, forKey: .lackEpisode)
    completedEpisode = try? container.decodeIfPresent(Int.self, forKey: .completedEpisode)
    if let values = try? container.decodeIfPresent([Int].self, forKey: .note) {
      note = values
    } else if let raw = try? container.decodeIfPresent(String.self, forKey: .note),
      let data = raw.data(using: .utf8)
    {
      note = try? JSONDecoder().decode([Int].self, from: data)
    } else {
      note = nil
    }
    bestVersion = try? container.decodeIfPresent(Int.self, forKey: .bestVersion)
    bestVersionFull = try? container.decodeIfPresent(Int.self, forKey: .bestVersionFull)
    currentPriority = try? container.decodeIfPresent(Int.self, forKey: .currentPriority)
    episodePriority = try? container.decodeIfPresent([String: Int].self, forKey: .episodePriority)
    totalTracks = try? container.decodeIfPresent(Int.self, forKey: .totalTracks)
    completedTracks = try? container.decodeIfPresent(Int.self, forKey: .completedTracks)
    episodeGroup = try? container.decodeIfPresent(String.self, forKey: .episodeGroup)
    date = try? container.decodeIfPresent(String.self, forKey: .date)
    lastUpdate = try? container.decodeIfPresent(String.self, forKey: .lastUpdate)
  }

  /// 对应 `_SchemaSubscribe` 字段。
  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case year
    case type
    case musicType = "music_type"
    case season
    case poster
    case backdrop
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case state
    case vote
    case totalEpisode = "total_episode"
    case startEpisode = "start_episode"
    case lackEpisode = "lack_episode"
    case completedEpisode = "completed_episode"
    case note
    case bestVersion = "best_version"
    case bestVersionFull = "best_version_full"
    case currentPriority = "current_priority"
    case episodePriority = "episode_priority"
    case totalTracks = "total_tracks"
    case completedTracks = "completed_tracks"
    case episodeGroup = "episode_group"
    case date
    case lastUpdate = "last_update"
  }
}

// MARK: - 订阅卡片「上线时间条」

/// 卡片上线时间查询参数：同一媒体身份（来源/ID/类型/季/剧集组）共享一份排期缓存。
struct NativeSubscribeAirScheduleRequest: Hashable, Sendable {
  let source: String
  let mediaID: String
  let type: String
  let season: Int?
  let episodeGroup: String?
  /// 剧集目标集号；电影为 `nil`。
  let targetEpisode: Int?

  /// 排期缓存键（不含目标集号，目标集变化时直接复用已拉取的整季排期）。
  var scheduleKey: String {
    "\(source)|\(mediaID)|\(type)|\(season.map(String.init) ?? "-")|\(episodeGroup ?? "-")"
  }

  /// 电影查询上映日期，电视剧查询整季分集日期。
  var isMovie: Bool { type == "电影" }
}

/// 单个媒体身份的上线排期：电影只有上映日期，电视剧为整季「集号 → 播出日期」。
struct NativeSubscribeAirScheduleSnapshot: Sendable {
  let releaseDate: String?
  let episodeAirDates: [Int: String]
}

/// 订阅卡片上线排期加载器：会话作用域内存缓存、同键请求合并、最多 3 路并发，
/// 避免长列表首屏同时触发大量媒体详情查询。
@MainActor
final class NativeSubscribeAirScheduleLoader {
  static let shared = NativeSubscribeAirScheduleLoader()

  private let store = SubscribeAirScheduleCache<NativeSubscribeAirScheduleSnapshot>()
  private var owner: String?

  /// 所有订阅卡片复用同一实例，避免每张卡独立创建并发闸门。
  private init() {}

  /// 下拉刷新时清空排期缓存，下次出现的卡片重新拉取。
  func invalidateAll() {
    store.invalidate()
  }

  /// 读取已缓存的排期（不发起请求），用于卡片首帧直出。
  func cached(_ request: NativeSubscribeAirScheduleRequest, session: NativeSession)
    -> NativeSubscribeAirScheduleSnapshot?
  {
    ensureOwner(session)
    return store.cached(request.scheduleKey)
  }

  /// 读取或拉取排期；失败返回 `nil`，由界面静默隐藏该行。
  func load(_ request: NativeSubscribeAirScheduleRequest, session: NativeSession) async
    -> NativeSubscribeAirScheduleSnapshot?
  {
    ensureOwner(session)
    return await store.load(request.scheduleKey) {
      await Self.fetch(request, session: session)
    }
  }

  /// 切换实例或账号时丢弃旧会话的排期缓存。
  private func ensureOwner(_ session: NativeSession) {
    let current =
      "\(session.scope.instanceID.uuidString)|\(session.scope.userID)|\(session.scope.generation)"
    if owner != current {
      invalidateAll()
      owner = current
    }
  }

  /// 电影：`GET media/{id}` 取 `release_date`；
  /// 电视剧：TMDB 来源直接 `GET tmdb/{id}/{season}`，其它来源先经媒体详情换取 `tmdb_id`。
  private static func fetch(
    _ request: NativeSubscribeAirScheduleRequest, session: NativeSession
  ) async -> NativeSubscribeAirScheduleSnapshot? {
    if request.isMovie {
      guard let media = await fetchMedia(request, session: session) else { return nil }
      return NativeSubscribeAirScheduleSnapshot(
        releaseDate: media.releaseDate, episodeAirDates: [:])
    }
    guard let season = request.season else { return nil }
    let tmdbID: String
    let normalizedSource = request.source
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    if normalizedSource == "themoviedb" || normalizedSource == "tmdb" {
      tmdbID = request.mediaID.split(separator: ":").last.map(String.init) ?? request.mediaID
    } else {
      guard let media = await fetchMedia(request, session: session), let id = media.tmdbID
      else { return nil }
      tmdbID = String(id)
    }
    var query: [URLQueryItem] = []
    if let group = request.episodeGroup {
      query.append(URLQueryItem(name: "episode_group", value: group))
    }
    guard
      let endpoint = try? APIEndpoint(
        path: ["tmdb", tmdbID, String(season)], query: query, timeout: 20),
      let episodes = try? await session.request(
        endpoint, as: [NativeSubscribeAirEpisodeDTO].self,
        requiring: .init(category: .subscribe)
      ).value
    else { return nil }
    var dates: [Int: String] = [:]
    for episode in episodes {
      guard let number = episode.episodeNumber else { continue }
      if let air = episode.airDate, !air.isEmpty { dates[number] = air }
    }
    return NativeSubscribeAirScheduleSnapshot(
      releaseDate: nil, episodeAirDates: dates)
  }

  /// 通过当前会话的原生鉴权请求读取媒体详情，不另建网络或权限通道。
  private static func fetchMedia(
    _ request: NativeSubscribeAirScheduleRequest, session: NativeSession
  ) async -> NativeSubscribeAirMediaDTO? {
    guard
      let endpoint = try? APIEndpoint(
        path: ["media", request.mediaID],
        query: [
          URLQueryItem(name: "media_source", value: request.source),
          URLQueryItem(name: "type_name", value: request.type),
        ],
        timeout: 20)
    else { return nil }
    return try? await session.request(
      endpoint, as: NativeSubscribeAirMediaDTO.self, requiring: .init(category: .subscribe)
    ).value
  }
}

/// 媒体详情中上线时间相关字段。
private struct NativeSubscribeAirMediaDTO: Decodable, Sendable {
  let releaseDate: String?
  let tmdbID: Int?

  /// 上映日期与来源转换使用后端媒体字段名。
  private enum CodingKeys: String, CodingKey {
    case releaseDate = "release_date"
    case tmdbID = "tmdb_id"
  }

  /// 兼容元数据提供方返回字符串或数字型 TMDB 身份。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    releaseDate = try? c.decodeIfPresent(String.self, forKey: .releaseDate)
    if let number = try? c.decodeIfPresent(Int.self, forKey: .tmdbID) {
      tmdbID = number
    } else {
      tmdbID = (try? c.decodeIfPresent(String.self, forKey: .tmdbID)).flatMap(Int.init)
    }
  }
}

/// TMDB 季分集中上线时间相关字段。
private struct NativeSubscribeAirEpisodeDTO: Decodable, Sendable {
  let episodeNumber: Int?
  let airDate: String?

  /// 后端单集字段映射。
  private enum CodingKeys: String, CodingKey {
    case episodeNumber = "episode_number"
    case airDate = "air_date"
  }

  /// 日期可为空，保留目标集以展示待定状态。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    episodeNumber = try? c.decodeIfPresent(Int.self, forKey: .episodeNumber)
    airDate = try? c.decodeIfPresent(String.self, forKey: .airDate)
  }
}

/// 订阅卡片「上线时间条」：即将上线为强调色胶囊 + 内嵌倒计时标签，今天上线更醒目，
/// 已过弱化为极淡无边框中性标签，无日期时为虚线待定胶囊；加载中显示小骨架，失败静默隐藏。
struct NativeSubscribeAirTimeLine: View {
  let session: NativeSession
  let request: NativeSubscribeAirScheduleRequest
  let refreshToken: Int
  /// 强调色；暂停订阅时由调用方传入中性弱化色。
  let tint: Color
  /// 是否绘制在影院暗卡剧照之上；为 `true` 时使用深色高遮蔽胶囊与固定浅色字。
  var onDarkMedia: Bool = false

  @Environment(\.colorScheme) private var colorScheme
  @State private var snapshot: NativeSubscribeAirScheduleSnapshot?
  @State private var failed = false
  @State private var loadedKey: String?

  var body: some View {
    Group {
      if let snapshot, loadedKey == request.scheduleKey {
        content(projection(from: snapshot))
      } else if !failed {
        Capsule()
          .fill(
            onDarkMedia
              ? Color.white.opacity(0.14)
              : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06)
          )
          .frame(width: 128, height: 24)
          .nativeSkeletonShimmer()
          .accessibilityHidden(true)
      }
    }
    .task(id: "\(request.scheduleKey)|\(refreshToken)") {
      let loader = NativeSubscribeAirScheduleLoader.shared
      if let hit = loader.cached(request, session: session) {
        snapshot = hit
        loadedKey = request.scheduleKey
        failed = false
        return
      }
      snapshot = nil
      failed = false
      let result = await loader.load(request, session: session)
      guard !Task.isCancelled else { return }
      snapshot = result
      loadedKey = result == nil ? nil : request.scheduleKey
      failed = result == nil
    }
  }

  /// 从整季缓存选择当前首个缺集；进度变化无需重复请求排期。
  private func projection(from snapshot: NativeSubscribeAirScheduleSnapshot)
    -> SubscribeAirProjection
  {
    let date =
      request.targetEpisode.map { snapshot.episodeAirDates[$0] } ?? snapshot.releaseDate
    return SubscribeAirSchedule.project(episode: request.targetEpisode, dateString: date)
  }

  /// 合并朗读整条排期，长标题单行截断且保护右侧倒计时不被压缩换行。
  @ViewBuilder
  private func content(_ projection: SubscribeAirProjection) -> some View {
    let phase = projection.phase
    let hasUpcomingPill = phase == .upcoming && projection.relativeText != nil
    HStack(spacing: 5) {
      Image(systemName: symbol(for: phase))
        .font(.caption2.weight(.semibold))
        .foregroundStyle(iconColor(for: phase))
      Text(projection.title)
        .font(.caption.weight(titleWeight(for: phase)).monospacedDigit())
        .foregroundStyle(titleColor(for: phase))
        .lineLimit(1)
        .truncationMode(.tail)
      if let relative = projection.relativeText {
        relativeBadge(relative, phase: phase)
      }
    }
    .padding(.leading, 8)
    .padding(.trailing, hasUpcomingPill ? 4 : 9)
    .padding(.vertical, 3)
    .frame(minHeight: 24)
    .background { background(for: phase) }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(projection.accessibilityText)
  }

  /// 阶段对应的原生符号：已过采用时间回溯图标，避免与「已入库」勾选语义混淆。
  private func symbol(for phase: SubscribeAirPhase) -> String {
    switch phase {
    case .upcoming: "calendar.badge.clock"
    case .today: "sparkles"
    case .passed: "clock.arrow.circlepath"
    case .pending: "calendar.badge.exclamationmark"
    }
  }

  /// 暂停状态由调用方注入中性色，仅未上线与今天使用强调色。
  private func iconColor(for phase: SubscribeAirPhase) -> Color {
    switch phase {
    case .upcoming, .today: tint
    case .passed, .pending: onDarkMedia ? Color.white.opacity(0.76) : .secondary
    }
  }

  /// 已过与待定弱化，今天采用强调色。
  private func titleColor(for phase: SubscribeAirPhase) -> Color {
    switch phase {
    case .upcoming:
      onDarkMedia
        ? Color(red: 0.973, green: 0.980, blue: 0.988).opacity(0.94) : .primary.opacity(0.88)
    case .today: tint
    case .passed, .pending:
      onDarkMedia ? Color(red: 0.973, green: 0.980, blue: 0.988).opacity(0.78) : .secondary
    }
  }

  /// 今天上线提高文字字重。
  private func titleWeight(for phase: SubscribeAirPhase) -> Font.Weight {
    switch phase {
    case .upcoming: .medium
    case .today: .semibold
    case .passed, .pending: .regular
    }
  }

  /// 即将上线的倒计时使用高对比柔和底色标签（兼顾暂停态与浅强调色），已过的相对日期轻量分隔。
  @ViewBuilder
  private func relativeBadge(_ text: String, phase: SubscribeAirPhase) -> some View {
    if phase == .upcoming {
      Text(text)
        .font(.caption2.weight(.semibold).monospacedDigit())
        .foregroundStyle(onDarkMedia ? Color.white.opacity(0.96) : tint)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background {
          Capsule().fill(
            onDarkMedia ? tint.opacity(0.28) : tint.opacity(colorScheme == .dark ? 0.24 : 0.16)
          )
        }
    } else {
      Text("· \(text)")
        .font(.caption2.monospacedDigit())
        .foregroundStyle(onDarkMedia ? Color.white.opacity(0.64) : Color.secondary.opacity(0.82))
        .lineLimit(1)
        .fixedSize()
    }
  }

  /// 即将上线与今天使用强调描边胶囊，待定采用虚线描边，已过使用极淡无边框中性底色与正文区分。
  @ViewBuilder
  private func background(for phase: SubscribeAirPhase) -> some View {
    if onDarkMedia {
      let darkPill = Color(red: 10 / 255, green: 15 / 255, blue: 24 / 255)
      switch phase {
      case .upcoming:
        Capsule()
          .fill(darkPill.opacity(0.58))
          .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7) }
      case .today:
        Capsule()
          .fill(darkPill.opacity(0.66))
          .overlay { Capsule().fill(tint.opacity(0.20)) }
          .overlay { Capsule().strokeBorder(tint.opacity(0.68), lineWidth: 0.85) }
      case .pending:
        Capsule()
          .fill(darkPill.opacity(0.36))
          .overlay {
            Capsule().strokeBorder(
              Color.white.opacity(0.34),
              style: StrokeStyle(lineWidth: 0.8, dash: [3, 2.5]))
          }
      case .passed:
        Capsule()
          .fill(darkPill.opacity(0.48))
          .overlay { Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6) }
      }
    } else {
      switch phase {
      case .upcoming:
        Capsule()
          .fill(tint.opacity(colorScheme == .dark ? 0.14 : 0.10))
          .overlay { Capsule().strokeBorder(tint.opacity(0.30), lineWidth: 0.6) }
      case .today:
        Capsule()
          .fill(tint.opacity(colorScheme == .dark ? 0.24 : 0.18))
          .overlay { Capsule().strokeBorder(tint.opacity(0.50), lineWidth: 0.8) }
      case .pending:
        Capsule()
          .strokeBorder(
            Color.secondary.opacity(0.4),
            style: StrokeStyle(lineWidth: 0.8, dash: [3, 2.5]))
      case .passed:
        Capsule()
          .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04))
      }
    }
  }
}

// MARK: - 订阅卡片影院暗卡画窗与海报主色采样缓存

/// 压图高对比强调色辅助工具：将用户主题强调色向白混合，避免深蓝/深紫主题色在暗卡剧照上对比不足。
private enum NativeSubscribeOnMediaPalette {
  /// 返回适合在影院暗卡剧照上呈现的明亮强调色。
  static func luminousAccent(_ color: Color) -> Color {
    let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 1
    guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else {
      return Color(red: 0.56, green: 0.78, blue: 1.0)
    }
    let blend: CGFloat = 0.36
    return Color(
      red: Double(r + (1 - r) * blend),
      green: Double(g + (1 - g) * blend),
      blue: Double(b + (1 - b) * blend)
    )
  }
}

/// 进程内订阅海报主色缓存与后台 `24×36` 采样器：复用已解码的海报图像，列表滚动零额外网络请求。
@MainActor
private final class NativeSubscribePosterToneCache {
  static let shared = NativeSubscribePosterToneCache()
  private static let maxEntries = 256
  private var cache: [String: SubscribePosterTone] = [:]
  private var order: [String] = []

  /// 读取已缓存的海报主色调。
  func cachedTone(for key: String) -> SubscribePosterTone? {
    cache[key]
  }

  /// 在后台线程将海报缩放到 `24×36` 非预乘 RGBA8888 后提取主色并写入内存缓存。
  func extractIfNeeded(for key: String, image: UIImage) async -> SubscribePosterTone? {
    if let hit = cache[key] {
      return hit
    }
    guard let cgImage = image.cgImage else { return nil }
    let tone = await Task.detached(priority: .utility) {
      Self.sampleTone(from: cgImage)
    }.value
    if let tone {
      store(tone, for: key)
    }
    return tone
  }

  private func store(_ tone: SubscribePosterTone, for key: String) {
    if cache[key] == nil {
      order.append(key)
      if order.count > Self.maxEntries, let oldest = order.first {
        order.removeFirst()
        cache.removeValue(forKey: oldest)
      }
    }
    cache[key] = tone
  }

  nonisolated private static func sampleTone(from cgImage: CGImage) -> SubscribePosterTone? {
    let width = 24
    let height = 36
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard
      let context = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else { return nil }
    context.interpolationQuality = .low
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

    // 将预乘 RGBA 还原为非预乘通道，与 Web Canvas / Android ARGB 采样严格对齐。
    for index in stride(from: 0, to: pixels.count, by: 4) {
      let alpha = Int(pixels[index + 3])
      if alpha > 0 && alpha < 255 {
        pixels[index] = UInt8(min(255, Int(pixels[index]) * 255 / alpha))
        pixels[index + 1] = UInt8(min(255, Int(pixels[index + 1]) * 255 / alpha))
        pixels[index + 2] = UInt8(min(255, Int(pixels[index + 2]) * 255 / alpha))
      }
    }
    return SubscribePosterToneExtractor.extract(
      rgbaPixels: pixels, width: width, height: height, bytesPerRow: bytesPerRow)
  }
}

/// 订阅行卡影院暗卡容器：独立持有单卡的海报主色采样状态与右侧画窗淡入状态，避免单卡取色触发整表重绘。
@MainActor
private struct NativeSubscribeRowCardContainer<Content: View>: View {
  let session: NativeSession
  let posterReference: String?
  let backdropReference: String?
  let mediaType: String?
  let isPaused: Bool
  let colorScheme: ColorScheme
  @ViewBuilder let content: (@escaping (UIImage) -> Void) -> Content

  @State private var posterTone: SubscribePosterTone?
  @State private var backdropReady = false

  private var effectiveBackdropRef: String? {
    SubscribeCardBackdropSpec.preferredBackdropReference(
      backdrop: backdropReference, poster: posterReference)
  }

  private var toneCacheKey: String? {
    SubscribeCardBackdropSpec.preferredToneReference(
      backdrop: backdropReference, poster: posterReference)
  }

  private var isPosterFallback: Bool {
    SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(
      backdrop: backdropReference, poster: posterReference)
  }

  private var resolvedToneColor: Color {
    let fallback = Color(red: 23 / 255, green: 24 / 255, blue: 28 / 255)
    guard let tone = posterTone else { return fallback }
    let satScale = isPaused ? SubscribeCardBackdropSpec.pausedToneSaturationFactor : 1.0
    let rgb = tone.srgbComponents(
      lightness: SubscribeCardBackdropSpec.toneLightness,
      saturationScale: satScale
    )
    return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    let currentTone =
      backdropReady ? resolvedToneColor : Color(red: 23 / 255, green: 24 / 255, blue: 28 / 255)
    return content { resolvedPoster in
      handleToneImage(resolvedPoster)
    }
    .padding(13)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      backdropLayers(toneColor: currentTone)
    }
    .petCardEdge()
    .clipShape(shape)
    .overlay {
      shape.strokeBorder(
        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.14),
        lineWidth: 0.75
      )
    }
    .shadow(
      color: colorScheme == .light ? Color.black.opacity(0.14) : Color.clear,
      radius: colorScheme == .light ? 10 : 0,
      y: colorScheme == .light ? 4 : 0
    )
    .onAppear {
      if let key = toneCacheKey,
        let cached = NativeSubscribePosterToneCache.shared.cachedTone(for: key)
      {
        posterTone = cached
      }
    }
    .onChange(of: toneCacheKey) { nextKey in
      if let nextKey, let cached = NativeSubscribePosterToneCache.shared.cachedTone(for: nextKey) {
        posterTone = cached
      } else {
        posterTone = nil
      }
    }
    .onChange(of: effectiveBackdropRef) { _ in
      backdropReady = false
    }
  }

  /// 接收已解码的海报或剧照图像并在后台采样主色；已命中内存缓存时直接复用。
  private func handleToneImage(_ image: UIImage) {
    guard let key = toneCacheKey else { return }
    if let cached = NativeSubscribePosterToneCache.shared.cachedTone(for: key) {
      if posterTone != cached {
        withAnimation(.easeOut(duration: SubscribeCardBackdropSpec.fadeDuration)) {
          posterTone = cached
        }
      }
      return
    }
    Task {
      let extracted = await NativeSubscribePosterToneCache.shared.extractIfNeeded(
        for: key, image: image)
      guard !Task.isCancelled, toneCacheKey == key, let extracted else { return }
      withAnimation(.easeOut(duration: SubscribeCardBackdropSpec.fadeDuration)) {
        posterTone = extracted
      }
    }
  }

  /// 绘制三端一致的影院暗底、右侧 82% 软边画窗、增强同色调暗影、底部暗渐变与右上角椭圆暗角。
  @ViewBuilder
  private func backdropLayers(toneColor: Color) -> some View {
    GeometryReader { proxy in
      let width = max(proxy.size.width, 1)
      let height = max(proxy.size.height, 1)
      let windowWidth = width * (1.0 - SubscribeCardBackdropSpec.windowStart)
      ZStack(alignment: .trailing) {
        toneColor
          .animation(.easeOut(duration: SubscribeCardBackdropSpec.fadeDuration), value: toneColor)

        if let backdropRef = effectiveBackdropRef {
          ZStack {
            NativeMediaArtwork(
              session: session,
              reference: backdropRef,
              role: .backdrop,
              maximumWidth: 780,
              contentMode: .fill,
              alignment: .top
            ) { resolvedBackdrop in
              if !backdropReady {
                withAnimation(.easeOut(duration: SubscribeCardBackdropSpec.fadeDuration)) {
                  backdropReady = true
                }
              }
              // 仅无独立竖版海报时回退采样横版剧照主色。
              if SubscribeCardBackdropSpec.normalizedArtworkReference(posterReference) == nil {
                handleToneImage(resolvedBackdrop)
              }
            }
            .saturation(
              isPaused
                ? SubscribeCardBackdropSpec.rowPausedSaturation
                : SubscribeCardBackdropSpec.rowImageSaturation
            )
            .brightness(
              isPaused
                ? SubscribeCardBackdropSpec.rowPausedBrightnessDelta
                : SubscribeCardBackdropSpec.rowImageBrightnessDelta
            )
            .scaleEffect(isPosterFallback ? SubscribeCardBackdropSpec.rowFallbackScale : 1.0)
            .blur(radius: isPosterFallback ? SubscribeCardBackdropSpec.rowFallbackBlurRadius : 0)

            if isPosterFallback {
              toneColor.opacity(SubscribeCardBackdropSpec.rowFallbackExtraShadeOpacity)
            }

            LinearGradient(
              stops: SubscribeCardBackdropSpec.rowWindowShadeStops.map {
                Gradient.Stop(color: toneColor.opacity($0.opacity), location: $0.location)
              },
              startPoint: .leading,
              endPoint: .trailing
            )
          }
          .frame(width: windowWidth, height: height)
          .clipped()
          .mask {
            LinearGradient(
              stops: SubscribeCardBackdropSpec.windowMaskStops.map {
                Gradient.Stop(color: Color.black.opacity($0.opacity), location: $0.location)
              },
              startPoint: .leading,
              endPoint: .trailing
            )
          }
          .opacity(backdropReady ? 1 : 0)

          // 底部暗渐变托住胶片刻度与上线时间条，右上角椭圆暗角完整护住状态胶囊。
          LinearGradient(
            stops: SubscribeCardBackdropSpec.rowWindowBottomStops.map {
              Gradient.Stop(color: Color.black.opacity($0.opacity), location: $0.location)
            },
            startPoint: .top,
            endPoint: .bottom
          )
          .opacity(backdropReady ? 1 : 0)

          RadialGradient(
            colors: [
              Color.black.opacity(SubscribeCardBackdropSpec.rowCornerAlpha),
              Color.clear,
            ],
            center: .center,
            startRadius: 0,
            endRadius: 1
          )
          .frame(width: 2, height: 2)
          .scaleEffect(
            x: SubscribeCardBackdropSpec.rowCornerRadiusX,
            y: SubscribeCardBackdropSpec.rowCornerRadiusY
          )
          .position(x: width, y: 0)
          .opacity(backdropReady ? 1 : 0)
        } else {
          // 既无横图也无竖图时使用中性深石板占位，保证文字与控件对比度稳定。
          LinearGradient(
            colors: [
              Color(red: 31 / 255, green: 41 / 255, blue: 55 / 255).opacity(0.65),
              Color(red: 23 / 255, green: 24 / 255, blue: 28 / 255),
            ],
            startPoint: .top,
            endPoint: .bottom
          )
        }
      }
      .frame(width: width, height: height)
      .clipped()
    }
    .allowsHitTesting(false)
  }
}

// MARK: - 原生「订阅历史」页面

/// 原生「订阅历史」页面：对齐 Web `SubscribeHistoryDialog`，按「电影 / 电视剧 / 音乐」分页浏览已完成订阅记录，支持查看详情、重新订阅与删除记录。
@MainActor
struct NativeSubscribeHistoryPage: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  /// 后端 `GET /api/v1/subscribe/history/{mtype}` 支持的媒体类型分类。
  enum MediaType: String, CaseIterable, Identifiable, Hashable {
    case movie = "电影"
    case tv = "电视剧"
    case music = "音乐"

    var id: String { rawValue }
  }

  let session: NativeSession
  let onReSubscribed: (() -> Void)?

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  @State private var containerWidth: CGFloat = 0
  @State private var selectedType: MediaType
  @State private var items: [NativeSubscribeHistoryItem] = []
  @State private var currentPage = 1
  @State private var hasMore = false
  @State private var isLoading = true
  @State private var isLoadingMore = false
  @State private var loadFailed = false
  @State private var reloadToken = 0
  @State private var loadGeneration = 0
  @State private var reSubscribingID: Int?
  @State private var deletingID: Int?
  @State private var pendingDelete: NativeSubscribeHistoryItem?
  @State private var detailDestination: NativeMediaIdentity?
  @State private var detailZoomSourceID: String?
  @State private var feedback: NativeSubscribeFeedback?
  @Namespace private var detailZoomNamespace

  private let pageSize = 30

  init(
    session: NativeSession,
    initialType: MediaType = .movie,
    onReSubscribed: (() -> Void)? = nil
  ) {
    self.session = session
    self.onReSubscribed = onReSubscribed
    _selectedType = State(initialValue: initialType)
  }

  var body: some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let margin = NativeDeviceLayout.horizontalMargin(for: resolvedWidth)
    let columnCount = NativeDeviceLayout.cardGridCount(
      for: resolvedWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          typeSwitcher
          if let feedback {
            historyFeedbackBanner(feedback)
          }
          if isLoading && items.isEmpty {
            NativeSubscriptionsHubSkeletonView(
              columns: columnCount,
              includesOverviewHeader: false
            )
            .transition(.opacity)
          } else if loadFailed && items.isEmpty {
            failureCard
          } else if items.isEmpty {
            emptyCard
          } else {
            let gridColumns = Array(
              repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columnCount)
            LazyVGrid(columns: gridColumns, spacing: 12) {
              ForEach(items) { item in
                historyCard(item)
                  .onAppear {
                    if item.id == items.last?.id {
                      Task { await loadMoreIfNeeded() }
                    }
                  }
              }
            }
            if isLoadingMore {
              HStack {
                Spacer()
                ProgressView()
                  .controlSize(.small)
                  .padding(.vertical, 8)
                Spacer()
              }
            }
          }
        }
        .frame(maxWidth: resolvedWidth >= 740 ? 1180 : 860, alignment: .leading)
        .padding(.horizontal, margin)
        .padding(.top, 8)
        .padding(.bottom, 34)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { await reloadFromFirstPage() }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-subscribe-history-scroll")
    }
    .nativeTrackContainerWidth($containerWidth)
    .navigationTitle(L10n.text("订阅历史"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .onChange(of: policyStore.isMusicEnabled) { enabled in
      if !enabled && selectedType == .music { selectedType = .movie }
    }
    .task(id: "\(selectedType.rawValue)|\(reloadToken)") {
      await reloadFromFirstPage()
    }
    .navigationDestination(
      isPresented: Binding(
        get: { detailDestination != nil },
        set: {
          if !$0 {
            detailDestination = nil
            detailZoomSourceID = nil
          }
        }
      )
    ) {
      if let identity = detailDestination {
        NativeMediaDetailPage(session: session, identity: identity)
          .nativeMediaZoomDestination(sourceID: detailZoomSourceID, in: detailZoomNamespace)
      }
    }
    .alert(
      L10n.text("删除订阅历史"),
      isPresented: Binding(
        get: { pendingDelete != nil },
        set: { if !$0 { pendingDelete = nil } }
      ),
      presenting: pendingDelete
    ) { item in
      Button(L10n.text("删除"), role: .destructive) {
        Task { await deleteHistoryItem(item) }
      }
      Button(L10n.text("取消"), role: .cancel) {}
    } message: { item in
      Text("确认删除「\(item.displayTitle)」的订阅历史记录吗？")
    }
  }

  /// 顶部媒体类型胶囊切换栏（电影 / 电视剧 / 音乐）。
  private var typeSwitcher: some View {
    HStack(spacing: 8) {
      ForEach(MediaType.allCases.filter { policyStore.isMusicEnabled || $0 != .music }) { option in
        let selected = selectedType == option
        Button {
          guard selectedType != option else { return }
          withAnimation(.easeOut(duration: 0.18)) {
            selectedType = option
          }
        } label: {
          Text(L10n.text(option.rawValue))
            .font(.subheadline.weight(selected ? .semibold : .medium))
            .foregroundStyle(.primary.opacity(selected ? 0.98 : 0.78))
            .frame(maxWidth: .infinity, minHeight: 38)
            .background {
              Capsule()
                .fill(
                  selected
                    ? appearance.accentColor.opacity(colorScheme == .light ? 0.16 : 0.24)
                    : NativeTheme.chipFill
                )
                .overlay {
                  Capsule()
                    .strokeBorder(
                      selected ? appearance.accentColor.opacity(0.45) : NativeTheme.chipBorder,
                      lineWidth: 0.7
                    )
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .accessibilityIdentifier("native-subscribe-history-tab-\(option.rawValue)")
      }
    }
  }

  /// 单条订阅历史卡片：海报（音乐 1:1 / 影视 2:3）、标题与季号、完成时间、简介及「重新订阅 / 删除」动作。
  private func historyCard(_ item: NativeSubscribeHistoryItem) -> some View {
    let poster = NativeMediaDetailPage.resolveArtwork(
      item.poster, source: item.mediaSource ?? "themoviedb")
    let isReSubscribing = reSubscribingID == item.id
    let isDeleting = deletingID == item.id
    let isBusy = reSubscribingID != nil || deletingID != nil

    return CinematicPanel(padding: 13) {
      HStack(alignment: .top, spacing: 13) {
        historyArtwork(poster, isMusic: item.isMusic, vote: item.vote)
          .nativeMediaZoomSource(
            id: item.detailIdentity != nil ? "sub-history|\(item.id)" : nil,
            in: detailZoomNamespace, cornerRadius: 11)

        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(item.name)
              .font(.headline)
              .foregroundStyle(.primary)
              .lineLimit(2)
              .multilineTextAlignment(.leading)

            if let seasonLabel = item.seasonLabel {
              NativeAdaptiveBadge(seasonLabel, tint: appearance.accentColor)
            }
            Spacer(minLength: 0)
          }

          let metaLine = item.metadataSummary
          if !metaLine.isEmpty {
            Text(metaLine)
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }

          if let desc = item.description?.trimmingCharacters(in: .whitespacesAndNewlines),
            !desc.isEmpty
          {
            Text(desc)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
          }

          HStack(spacing: 8) {
            Button {
              Task { await reSubscribe(item) }
            } label: {
              HStack(spacing: 5) {
                if isReSubscribing {
                  ProgressView().controlSize(.mini).tint(.primary)
                } else {
                  Image(systemName: "arrow.clockwise")
                    .font(.caption2.weight(.semibold))
                }
                Text(L10n.text("重新订阅"))
                  .font(.caption.weight(.semibold))
                  .lineLimit(1)
              }
              .foregroundStyle(.primary.opacity(0.94))
              .padding(.horizontal, 12)
              .frame(minHeight: 34)
              .background {
                Capsule()
                  .fill(appearance.accentColor.opacity(colorScheme == .light ? 0.16 : 0.22))
                  .overlay {
                    Capsule()
                      .strokeBorder(appearance.accentColor.opacity(0.42), lineWidth: 0.65)
                  }
              }
              .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            .disabled(isBusy)
            .accessibilityLabel("\(L10n.text("重新订阅")) \(item.displayTitle)")
            .accessibilityIdentifier("native-subscribe-history-resubscribe-\(item.id)")

            Spacer(minLength: 4)

            if isDeleting {
              ProgressView()
                .controlSize(.small)
                .tint(NativeTheme.danger)
            }
          }
          .padding(.top, 2)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .onTapGesture {
        if let identity = item.detailIdentity {
          detailZoomSourceID = "sub-history|\(item.id)"
          detailDestination = identity
        }
      }
    }
    .contextMenu {
      Button(role: .destructive) {
        pendingDelete = item
      } label: {
        Label(L10n.text("删除订阅历史"), systemImage: "trash")
      }
      .disabled(isBusy)
    }
    .accessibilityIdentifier("native-subscribe-history-card-\(item.id)")
  }

  /// 历史封面（音乐 68×68pt 正方形，电影/电视剧 68×102pt 竖版海报）。
  private func historyArtwork(_ reference: String?, isMusic: Bool, vote: Double?) -> some View {
    let width: CGFloat = 68
    let height: CGFloat = isMusic ? 68 : 102
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    return NativeMediaArtwork(
      session: session, reference: reference, role: .poster, maximumWidth: 360
    )
    .frame(width: width, height: height)
    .clipShape(shape)
    .overlay {
      shape.strokeBorder(.primary.opacity(0.14), lineWidth: 0.6)
    }
    .overlay(alignment: .bottomLeading) {
      if let vote, vote > 0 {
        HStack(spacing: 2) {
          Image(systemName: "star.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.yellow)
          Text(String(format: "%.1f", vote))
            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background { Capsule().fill(.black.opacity(0.68)) }
        .padding(4)
      }
    }
  }

  private func historyFeedbackBanner(_ feedback: NativeSubscribeFeedback) -> some View {
    CinematicPanel(padding: 11) {
      HStack(spacing: 10) {
        Image(
          systemName: feedback.isError
            ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        )
        .foregroundStyle(feedback.isError ? .orange : NativeTheme.success)
        Text(feedback.message)
          .font(.subheadline)
          .foregroundStyle(.primary.opacity(0.92))
        Spacer(minLength: 0)
        Button {
          self.feedback = nil
        } label: {
          Image(systemName: "xmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.65))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("关闭"))
      }
    }
    .accessibilityIdentifier("native-subscribe-history-feedback")
  }

  private var emptyCard: some View {
    CinematicPanel(padding: 28) {
      VStack(spacing: 12) {
        Image(systemName: "clock.arrow.circlepath")
          .font(.system(size: 32, weight: .medium))
          .foregroundStyle(.secondary)
        Text(L10n.text("没有已完成的订阅"))
          .font(.headline)
          .foregroundStyle(.primary)
        Text(L10n.text("完成的订阅会显示在这里"))
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      .frame(maxWidth: .infinity, minHeight: 170)
    }
    .accessibilityIdentifier("native-subscribe-history-empty")
  }

  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label("暂时无法载入订阅历史", systemImage: "exclamationmark.triangle")
          .font(.headline)
        Button(L10n.text("重试")) { reloadToken += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-subscribe-history-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  // MARK: - 订阅历史 API 请求

  /// 音乐关闭时切换到电影历史，避免冷启动或保留页签请求音乐分支。
  private func reloadFromFirstPage() async {
    await policyStore.ensureLoaded()
    if !policyStore.isMusicEnabled && selectedType == .music {
      selectedType = .movie
      return
    }
    loadGeneration += 1
    let generation = loadGeneration
    let targetType = selectedType
    isLoading = true
    isLoadingMore = false
    loadFailed = false
    currentPage = 1
    do {
      let endpoint = try APIEndpoint(
        path: ["subscribe", "history", targetType.rawValue],
        query: [
          URLQueryItem(name: "page", value: "1"),
          URLQueryItem(name: "count", value: String(pageSize)),
        ]
      )
      let result = try await session.request(
        endpoint,
        as: [NativeSubscribeHistoryItem].self,
        requiring: .init(category: .subscribe)
      )
      try Task.checkCancellation()
      guard generation == loadGeneration else { return }
      items = result.value
      currentPage = 2
      if let total = result.collection.totalCount {
        hasMore = items.count < total && !result.value.isEmpty
      } else {
        hasMore = result.value.count >= pageSize
      }
      isLoading = false
    } catch is CancellationError {
      return
    } catch {
      guard generation == loadGeneration else { return }
      items = []
      hasMore = false
      loadFailed = true
      isLoading = false
    }
  }

  private func loadMoreIfNeeded() async {
    guard hasMore, !isLoading, !isLoadingMore else { return }
    let generation = loadGeneration
    let targetType = selectedType
    let nextPage = currentPage
    isLoadingMore = true
    defer {
      if generation == loadGeneration { isLoadingMore = false }
    }
    do {
      let endpoint = try APIEndpoint(
        path: ["subscribe", "history", targetType.rawValue],
        query: [
          URLQueryItem(name: "page", value: String(nextPage)),
          URLQueryItem(name: "count", value: String(pageSize)),
        ]
      )
      let result = try await session.request(
        endpoint,
        as: [NativeSubscribeHistoryItem].self,
        requiring: .init(category: .subscribe)
      )
      try Task.checkCancellation()
      guard generation == loadGeneration else { return }
      if result.value.isEmpty {
        hasMore = false
        return
      }
      let existingIDs = Set(items.map(\.id))
      let appended = result.value.filter { !existingIDs.contains($0.id) }
      items.append(contentsOf: appended)
      currentPage = nextPage + 1
      if let total = result.collection.totalCount {
        hasMore = items.count < total && !appended.isEmpty
      } else {
        hasMore = result.value.count >= pageSize
      }
    } catch {
      // 加载下一页失败时保留已展示数据，上滑或下拉可继续重试。
    }
  }

  /// 对齐 Web `reSubscribe`：将历史订阅配置提交至 `POST /api/v1/subscribe/`。
  private func reSubscribe(_ item: NativeSubscribeHistoryItem) async {
    reSubscribingID = item.id
    defer { reSubscribingID = nil }
    do {
      let payload = item.reSubscribeWritePayload(fallbackType: selectedType.rawValue)
      let body = try JSONSerialization.data(withJSONObject: payload)
      let endpoint = try APIEndpoint(
        path: ["subscribe"], method: .post, body: body, trailingSlash: true)
      try await session.perform(endpoint, requiring: .init(category: .subscribe))
      try Task.checkCancellation()
      NativePageDataCache.shared.remove("subscriptions|list", session: session)
      onReSubscribed?()
      feedback = NativeSubscribeFeedback(
        isError: false, message: "已重新订阅「\(item.displayTitle)」。")
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeSubscribeFeedback(
        isError: true, message: "重新订阅失败，请稍后重试。")
    }
  }

  /// 删除单条订阅历史（`DELETE /api/v1/subscribe/history/{history_id}`）。
  private func deleteHistoryItem(_ item: NativeSubscribeHistoryItem) async {
    deletingID = item.id
    defer { deletingID = nil }
    do {
      let endpoint = try APIEndpoint(
        path: ["subscribe", "history", String(item.id)], method: .delete)
      try await session.perform(endpoint, requiring: .init(category: .subscribe))
      try Task.checkCancellation()
      items.removeAll { $0.id == item.id }
      loadGeneration += 1
      currentPage = (items.count / pageSize) + 1
      feedback = NativeSubscribeFeedback(
        isError: false, message: "已删除「\(item.displayTitle)」的订阅历史记录。")
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeSubscribeFeedback(
        isError: true, message: "删除订阅历史失败，请稍后重试。")
    }
  }
}

/// `GET /api/v1/subscribe/history/{mtype}` 单条订阅历史模型（保留重订阅所需规则字段）。
private struct NativeSubscribeHistoryItem: Decodable, Sendable, Identifiable {
  let id: Int
  let name: String
  let year: String?
  let type: String?
  let musicType: String?
  let totalTracks: Int?
  let season: Int?
  let poster: String?
  let vote: Double?
  let description: String?
  let date: String?
  let mediaSource: String?
  let mediaID: String?
  let tmdbID: Int?
  let doubanID: String?
  let bangumiID: Int?
  let totalEpisode: Int?
  let startEpisode: Int?
  let quality: String?
  let resolution: String?
  let effect: String?
  let audioQuality: String?
  let audioFormat: String?
  let minBitrate: Int?
  let minBitDepth: Int?
  let minSampleRate: Int?
  let bestVersion: Int?
  let bestVersionFull: Int?
  let sites: [Int]?
  let filterGroups: [String]?
  let downloader: String?
  let savePath: String?
  let keyword: String?
  let filter: String?
  let include: String?
  let exclude: String?
  let customWords: String?
  let episodeGroup: String?
  let mediaCategory: String?
  let mediaCategoryID: String?
  let searchImdbID: Int?
  let searchInterval: Int?

  var isMusic: Bool { type == "音乐" }

  /// 历史记录的特别篇保留第零季，未指定季号不显示标签。
  var seasonLabel: String? {
    guard type == "电视剧", let season, season >= 0 else { return nil }
    return "第 \(season) 季"
  }

  var displayTitle: String {
    if let seasonLabel {
      return "\(name) \(seasonLabel)"
    }
    return name
  }

  var metadataSummary: String {
    var parts: [String] = []
    if let date = date?.trimmingCharacters(in: .whitespacesAndNewlines), !date.isEmpty {
      parts.append(date)
    }
    if let year = year?.trimmingCharacters(in: .whitespacesAndNewlines), !year.isEmpty {
      parts.append(year)
    }
    return parts.joined(separator: " · ")
  }

  var detailIdentity: NativeMediaIdentity? {
    let resolvedType = type ?? "电影"
    guard ["电影", "电视剧"].contains(resolvedType) else { return nil }
    if let source = mediaSource, !source.isEmpty, let mediaID, !mediaID.isEmpty {
      return NativeMediaIdentity(
        source: source,
        mediaID: mediaID,
        type: resolvedType,
        seedTitle: name,
        seedPoster: poster
      )
    }
    if let tmdbID, tmdbID > 0 {
      return NativeMediaIdentity(
        source: "themoviedb",
        mediaID: String(tmdbID),
        type: resolvedType,
        seedTitle: name,
        seedPoster: poster
      )
    }
    if let doubanID, !doubanID.isEmpty {
      return NativeMediaIdentity(
        source: "douban",
        mediaID: doubanID,
        type: resolvedType,
        seedTitle: name,
        seedPoster: poster
      )
    }
    return nil
  }

  /// 构造 `POST /api/v1/subscribe/` 重订阅写入字典，剔除只读运行字段并完整保留原订阅规则。
  func reSubscribeWritePayload(fallbackType: String) -> [String: Any] {
    let resolvedType =
      (type?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
        $0.isEmpty ? nil : $0
      } ?? fallbackType
    var payload: [String: Any] = [
      "name": name,
      "type": resolvedType,
    ]
    if let year = year?.trimmingCharacters(in: .whitespacesAndNewlines), !year.isEmpty {
      payload["year"] = year
    }
    if let source = mediaSource?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty,
      let mid = mediaID?.trimmingCharacters(in: .whitespacesAndNewlines), !mid.isEmpty
    {
      payload["media_source"] = source
      payload["media_id"] = mid
    } else if let tmdbID, tmdbID > 0 {
      payload["media_source"] = "themoviedb"
      payload["media_id"] = String(tmdbID)
    } else if let doubanID = doubanID?.trimmingCharacters(in: .whitespacesAndNewlines),
      !doubanID.isEmpty
    {
      payload["media_source"] = "douban"
      payload["media_id"] = doubanID
    } else if let bangumiID, bangumiID > 0 {
      payload["media_source"] = "bangumi"
      payload["media_id"] = String(bangumiID)
    }
    if resolvedType == "电视剧", let season, season >= 0 {
      payload["season"] = season
    }
    if let musicType, !musicType.isEmpty { payload["music_type"] = musicType }
    if let totalTracks, totalTracks > 0 { payload["total_tracks"] = totalTracks }
    if let totalEpisode, totalEpisode > 0 { payload["total_episode"] = totalEpisode }
    if let startEpisode, startEpisode > 0 { payload["start_episode"] = startEpisode }
    if let quality, !quality.isEmpty { payload["quality"] = quality }
    if let resolution, !resolution.isEmpty { payload["resolution"] = resolution }
    if let effect, !effect.isEmpty { payload["effect"] = effect }
    if let audioQuality, !audioQuality.isEmpty { payload["audio_quality"] = audioQuality }
    if let audioFormat, !audioFormat.isEmpty { payload["audio_format"] = audioFormat }
    if let minBitrate, minBitrate > 0 { payload["min_bitrate"] = minBitrate }
    if let minBitDepth, minBitDepth > 0 { payload["min_bit_depth"] = minBitDepth }
    if let minSampleRate, minSampleRate > 0 { payload["min_sample_rate"] = minSampleRate }
    if let bestVersion { payload["best_version"] = bestVersion }
    if let bestVersionFull { payload["best_version_full"] = bestVersionFull }
    if let sites, !sites.isEmpty { payload["sites"] = sites }
    if let filterGroups, !filterGroups.isEmpty { payload["filter_groups"] = filterGroups }
    if let downloader, !downloader.isEmpty { payload["downloader"] = downloader }
    if let savePath, !savePath.isEmpty { payload["save_path"] = savePath }
    if let keyword, !keyword.isEmpty { payload["keyword"] = keyword }
    if let filter, !filter.isEmpty { payload["filter"] = filter }
    if let include, !include.isEmpty { payload["include"] = include }
    if let exclude, !exclude.isEmpty { payload["exclude"] = exclude }
    if let customWords, !customWords.isEmpty { payload["custom_words"] = customWords }
    if let episodeGroup, !episodeGroup.isEmpty { payload["episode_group"] = episodeGroup }
    if let mediaCategory, !mediaCategory.isEmpty { payload["media_category"] = mediaCategory }
    if let mediaCategoryID, !mediaCategoryID.isEmpty {
      payload["media_category_id"] = mediaCategoryID
    }
    if let searchImdbID { payload["search_imdbid"] = searchImdbID }
    if let searchInterval, searchInterval > 0 { payload["search_interval"] = searchInterval }
    return payload
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, year, type, season, poster, vote, description, date, sites, downloader
    case quality, resolution, effect, keyword, filter, include, exclude
    case musicType = "music_type"
    case totalTracks = "total_tracks"
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case tmdbID = "tmdbid"
    case doubanID = "doubanid"
    case bangumiID = "bangumiid"
    case totalEpisode = "total_episode"
    case startEpisode = "start_episode"
    case audioQuality = "audio_quality"
    case audioFormat = "audio_format"
    case minBitrate = "min_bitrate"
    case minBitDepth = "min_bit_depth"
    case minSampleRate = "min_sample_rate"
    case bestVersion = "best_version"
    case bestVersionFull = "best_version_full"
    case filterGroups = "filter_groups"
    case savePath = "save_path"
    case customWords = "custom_words"
    case episodeGroup = "episode_group"
    case mediaCategory = "media_category"
    case mediaCategoryID = "media_category_id"
    case searchImdbID = "search_imdbid"
    case searchInterval = "search_interval"
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(Int.self, forKey: .id)
    name = (try? c.decode(String.self, forKey: .name)) ?? ""
    year = try? c.decodeIfPresent(String.self, forKey: .year)
    type = try? c.decodeIfPresent(String.self, forKey: .type)
    musicType = try? c.decodeIfPresent(String.self, forKey: .musicType)
    totalTracks = try? c.decodeIfPresent(Int.self, forKey: .totalTracks)
    season = try? c.decodeIfPresent(Int.self, forKey: .season)
    poster = try? c.decodeIfPresent(String.self, forKey: .poster)
    vote = try? c.decodeIfPresent(Double.self, forKey: .vote)
    description = try? c.decodeIfPresent(String.self, forKey: .description)
    date = try? c.decodeIfPresent(String.self, forKey: .date)
    mediaSource = try? c.decodeIfPresent(String.self, forKey: .mediaSource)
    mediaID = try? c.decodeIfPresent(String.self, forKey: .mediaID)
    tmdbID = try? c.decodeIfPresent(Int.self, forKey: .tmdbID)
    doubanID = try? c.decodeIfPresent(String.self, forKey: .doubanID)
    bangumiID = try? c.decodeIfPresent(Int.self, forKey: .bangumiID)
    totalEpisode = try? c.decodeIfPresent(Int.self, forKey: .totalEpisode)
    startEpisode = try? c.decodeIfPresent(Int.self, forKey: .startEpisode)
    quality = try? c.decodeIfPresent(String.self, forKey: .quality)
    resolution = try? c.decodeIfPresent(String.self, forKey: .resolution)
    effect = try? c.decodeIfPresent(String.self, forKey: .effect)
    audioQuality = try? c.decodeIfPresent(String.self, forKey: .audioQuality)
    audioFormat = try? c.decodeIfPresent(String.self, forKey: .audioFormat)
    minBitrate = try? c.decodeIfPresent(Int.self, forKey: .minBitrate)
    minBitDepth = try? c.decodeIfPresent(Int.self, forKey: .minBitDepth)
    minSampleRate = try? c.decodeIfPresent(Int.self, forKey: .minSampleRate)
    bestVersion =
      (try? c.decodeIfPresent(Int.self, forKey: .bestVersion))
      ?? ((try? c.decodeIfPresent(Bool.self, forKey: .bestVersion)).map { $0 ? 1 : 0 })
    bestVersionFull =
      (try? c.decodeIfPresent(Int.self, forKey: .bestVersionFull))
      ?? ((try? c.decodeIfPresent(Bool.self, forKey: .bestVersionFull)).map { $0 ? 1 : 0 })
    sites = try? c.decodeIfPresent([Int].self, forKey: .sites)
    filterGroups = try? c.decodeIfPresent([String].self, forKey: .filterGroups)
    downloader = try? c.decodeIfPresent(String.self, forKey: .downloader)
    savePath = try? c.decodeIfPresent(String.self, forKey: .savePath)
    keyword = try? c.decodeIfPresent(String.self, forKey: .keyword)
    filter = try? c.decodeIfPresent(String.self, forKey: .filter)
    include = try? c.decodeIfPresent(String.self, forKey: .include)
    exclude = try? c.decodeIfPresent(String.self, forKey: .exclude)
    customWords = try? c.decodeIfPresent(String.self, forKey: .customWords)
    episodeGroup = try? c.decodeIfPresent(String.self, forKey: .episodeGroup)
    mediaCategory = try? c.decodeIfPresent(String.self, forKey: .mediaCategory)
    mediaCategoryID = try? c.decodeIfPresent(String.self, forKey: .mediaCategoryID)
    searchImdbID =
      (try? c.decodeIfPresent(Int.self, forKey: .searchImdbID))
      ?? ((try? c.decodeIfPresent(Bool.self, forKey: .searchImdbID)).map { $0 ? 1 : 0 })
    searchInterval = try? c.decodeIfPresent(Int.self, forKey: .searchInterval)
  }
}

// MARK: - 订阅列表滚动位置观察（驱动下拉展开搜索框与筛选按钮）

/// iOS 16–17 下回退使用的订阅列表顶部滚动偏移偏好键。
private struct NativeSubscriptionsScrollOffsetKey: PreferenceKey {
  static let defaultValue: CGFloat = 0

  /// 订阅主页面只有一条主滚动轴，取最新上报偏移即可。
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// 监听订阅主列表顶部拉动偏移与滚动阶段：iOS 18+ 使用系统 `onScrollGeometryChange` / `onScrollPhaseChange`，旧系统回退命名坐标空间偏好。
private struct NativeSubscriptionsScrollObservation: ViewModifier {
  let onPullOffsetChanged: (CGFloat) -> Void
  let onScrollPhaseIdleChanged: (Bool) -> Void

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 18, *) {
      content
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
          let raw = -(geometry.contentOffset.y + geometry.contentInsets.top)
          let clamped = max(min(raw, 180), -200)
          return (clamped * 2).rounded() / 2
        } action: { _, value in
          onPullOffsetChanged(value)
        }
        .onScrollPhaseChange { _, newPhase in
          onScrollPhaseIdleChanged(newPhase == .idle)
        }
    } else {
      content.onPreferenceChange(NativeSubscriptionsScrollOffsetKey.self) { raw in
        let clamped = max(min(raw, 180), -200)
        onPullOffsetChanged((clamped * 2).rounded() / 2)
      }
    }
  }
}

/// 仅在 iOS 18 以下附加偏好探测，避免新系统下出现布局反馈环。
private struct NativeSubscriptionsLegacyScrollProbe: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 18, *) {
      content
    } else {
      content.background {
        GeometryReader { geometry in
          Color.clear.preference(
            key: NativeSubscriptionsScrollOffsetKey.self,
            value: geometry.frame(in: .named("native-subscriptions-scroll-space")).minY)
        }
      }
    }
  }
}

/// 即使订阅条数较少未占满一屏，也允许纵向轻拉以呼出搜索框及右侧筛选按钮。
private struct NativeSubscriptionsVerticalBounce: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 16.4, *) {
      content.scrollBounceBehavior(.always, axes: .vertical)
    } else {
      content
    }
  }
}
