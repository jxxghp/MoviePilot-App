import MoviePilotCore
import SwiftUI

/// TV 订阅中心：纯海报墙浏览 + 遥控器点击弹出 Apple TV Liquid Glass 操作浮层，卡片零冗余按钮。
struct TVSubscribeView: View {
  enum Tab: String, CaseIterable, Identifiable {
    case all = "全部"
    case tv = "电视剧"
    case movie = "电影"
    case music = "音乐"
    case discover = "发现订阅"

    var id: String { rawValue }
    /// 本地化展示文案。
    var localizedTitle: String { L10n.text(rawValue) }
  }

  /// 弹窗操作目标：已订阅项或发现页待订阅卡片。
  private enum ActionTarget: Identifiable {
    case subscribed(TVSubscribeItem)
    case discover(TVMediaCard, existing: TVSubscribeItem?)

    var id: String {
      switch self {
      case .subscribed(let item): "sub:\(item.id)"
      case .discover(let card, _): "disc:\(card.id)"
      }
    }
  }

  var initialTab: Tab = .all
  var autoOpenFirstSheet: Bool = false
  @Binding var isOverlayPresented: Bool
  let onOpenDetail: (TVMediaCard) -> Void

  init(
    initialTab: Tab = .all,
    autoOpenFirstSheet: Bool = false,
    isOverlayPresented: Binding<Bool> = .constant(false),
    onOpenDetail: @escaping (TVMediaCard) -> Void
  ) {
    self.initialTab = initialTab
    self.autoOpenFirstSheet = autoOpenFirstSheet
    _isOverlayPresented = isOverlayPresented
    self.onOpenDetail = onOpenDetail
  }

  /// 为订阅浮层分配独立的遥控器焦点。
  private enum SheetFocus: Hashable {
    case firstAction
    case secondaryAction
  }

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore
  @FocusState private var sheetFocus: SheetFocus?

  @State private var activeTab: Tab = .all
  @State private var subscriptions: [TVSubscribeItem] = []
  @State private var discoverPool: [TVMediaCard] = []
  @State private var focusedBackdropURL: String?
  @State private var activeActionTarget: ActionTarget?
  @State private var pendingCancel: TVSubscribeItem?
  @State private var isLoading = true
  @State private var isLoadingMore = false
  @State private var loadMoreFailed = false
  @State private var currentPage = 1
  @State private var hasMore = false
  @State private var totalCount = 0
  @State private var typeCounts = TVSubscribeTypeCountsDTO()
  @State private var queryGeneration = UUID()
  @State private var viewportHeight: CGFloat = 0
  @State private var sortOption: SubscribeSortOption = .dateDesc
  @State private var searchText = ""
  @State private var committedSearch = ""
  @State private var searchDebounceTask: Task<Void, Never>?
  @State private var isBatchMode = false
  @State private var selectedIDs: Set<Int> = []
  @State private var isBatchMutating = false
  @State private var confirmBatchDelete = false
  @State private var isSortMode = false
  @State private var customOrderIDs: [Int] = []
  @State private var isSavingOrder = false
  @State private var errorMessage: String?
  @State private var busyID: String?
  @State private var toastMessage: String?
  @State private var toastIsError = false
  @State private var didAutoOpenSheet = false

  /// 6 列海报墙按 24 条分页加载，首屏未满或滚至底部时自动续载下一页。
  private let pageSize = 24
  private static let scrollCoordinateSpace = "tv-subscribe-scroll-space"

  private var serverTypeParam: String? {
    switch activeTab {
    case .all, .discover: nil
    case .tv: "电视剧"
    case .movie: "电影"
    case .music: "音乐"
    }
  }

  private var allowsLackEpisodeSort: Bool {
    activeTab == .all || activeTab == .tv
  }

  private var availableSortOptions: [SubscribeSortOption] {
    SubscribeSortModel.availableOptions(allowsLackEpisode: allowsLackEpisodeSort)
  }

  private var effectiveSortOption: SubscribeSortOption {
    SubscribeSortModel.normalizeOption(sortOption, allowsLackEpisode: allowsLackEpisodeSort)
  }

  private var canEnterSortMode: Bool {
    activeTab != .all && activeTab != .discover && committedSearch.isEmpty && !isBatchMode
  }

  private var filteredSubscriptions: [TVSubscribeItem] {
    subscriptions
  }

  private var totalCompletedEpisodes: Int {
    subscriptions.reduce(0) { $0 + $1.completedEpisodes }
  }

  private var totalEpisodes: Int {
    subscriptions.reduce(0) { $0 + max(0, $1.totalEpisode ?? 0) }
  }

  private var overallPercent: Int {
    guard totalEpisodes > 0 else { return 0 }
    return Int((Double(totalCompletedEpisodes) / Double(totalEpisodes) * 100).rounded())
  }

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: 6)

  var body: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: focusedBackdropURL
          ?? (activeTab == .discover
            ? (discoverPool.first?.backdropURL ?? discoverPool.first?.posterURL)
            : (filteredSubscriptions.first?.backdrop ?? filteredSubscriptions.first?.poster)),
        blurRadius: 48,
        dimAmount: 0.48,
        bottomFeatherStart: 0.14
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 34) {
          // 顶部一体化 Liquid Glass 分段条 + 精简内联统计
          HStack(spacing: 18) {
            HStack(spacing: 4) {
              ForEach(Tab.allCases) { tab in
                Button {
                  activeTab = tab
                  if tab == .discover {
                    isBatchMode = false
                    isSortMode = false
                    selectedIDs.removeAll()
                    if discoverPool.isEmpty {
                      Task { await loadDiscover() }
                    }
                  } else {
                    if !canEnterSortMode { isSortMode = false }
                    selectedIDs.removeAll()
                    Task { await loadSubscriptions(reset: true) }
                  }
                } label: {
                  HStack(spacing: 6) {
                    if tab == .discover {
                      Image(systemName: "plus")
                        .font(.system(size: 16, weight: .bold))
                    }
                    Text(tab.localizedTitle)
                  }
                }
                .buttonStyle(
                  TVTabItemButtonStyle(
                    isSelected: activeTab == tab,
                    horizontalPadding: 22,
                    verticalPadding: 9
                  )
                )
              }
            }
            .padding(5)
            .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26)

            Spacer()

            HStack(spacing: 14) {
              if activeTab != .discover {
                HStack(spacing: 8) {
                  Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.65))
                  TextField(L10n.text("搜索订阅…"), text: $searchText)
                    .font(.system(size: 18))
                    .frame(width: 220)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.18, shadowOpacity: 0.2)

                Button {
                  let all = availableSortOptions
                  let nextIdx = ((all.firstIndex(of: effectiveSortOption) ?? 0) + 1) % all.count
                  sortOption = all[nextIdx]
                  if sortOption != .custom { isSortMode = false }
                  Task { await loadSubscriptions(reset: true) }
                } label: {
                  Text("\(L10n.text("排序")) · \(L10n.text(effectiveSortOption.rawValue))")
                }
                .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 16, verticalPadding: 10))

                if canEnterSortMode || isSortMode {
                  Button {
                    toggleSortMode()
                  } label: {
                    Text(isSortMode ? L10n.text("完成排序") : L10n.text("排序模式"))
                  }
                  .buttonStyle(
                    TVTabItemButtonStyle(isSelected: isSortMode, horizontalPadding: 16, verticalPadding: 9))
                }

                Button {
                  toggleBatchMode()
                } label: {
                  Text(isBatchMode ? L10n.text("退出多选") : L10n.text("多选"))
                }
                .buttonStyle(
                  TVTabItemButtonStyle(isSelected: isBatchMode, horizontalPadding: 16, verticalPadding: 9))
              }

              HStack(spacing: 8) {
                Text("\(TVFormatters.count(totalCount > 0 ? totalCount : subscriptions.count))")
                  .font(.system(size: 22, weight: .bold))
                  .foregroundStyle(.white)
                  .monospacedDigit()
                Text(L10n.text("项订阅"))
                  .font(.system(size: 17, weight: .medium))
                  .foregroundStyle(Color.white.opacity(0.54))
              }

              Button {
                Task {
                  if activeTab == .discover {
                    await loadDiscover()
                  } else {
                    await loadSubscriptions(reset: true)
                  }
                }
              } label: {
                Image(systemName: "arrow.clockwise")
                  .font(.system(size: 18, weight: .semibold))
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 16, verticalPadding: 10))
              .accessibilityLabel(L10n.text("刷新"))
            }
          }

          if activeTab != .discover && isBatchMode {
            tvBatchActionBar
          } else if activeTab != .discover && isSortMode {
            tvSortModeBar
          }

          if activeTab == .discover {
            discoverPosterWall
          } else {
            subscriptionPosterWall
          }
        }
        .padding(.horizontal, 84)
        .padding(.top, 178)
        .padding(.bottom, 100)
        .background(alignment: .bottom) { tvSubscribePaginationTrigger }
      }
      .coordinateSpace(name: Self.scrollCoordinateSpace)
      .onGeometryChange(for: CGFloat.self) { geometry in
        geometry.size.height
      } action: { height in
        viewportHeight = height
      }
      .ignoresSafeArea(edges: .top)
      .disabled(activeActionTarget != nil)

      // 遥控器点击海报后弹出的 Apple TV 光学 Liquid Glass 订阅操作面板
      if let target = activeActionTarget {
        actionSheetOverlay(for: target)
          .transition(.opacity.combined(with: .scale(scale: 0.96)))
          .zIndex(30)
      }
    }
    .animation(.spring(response: 0.28, dampingFraction: 0.86), value: activeActionTarget?.id)
    .onChange(of: activeActionTarget?.id) { _, newID in
      isOverlayPresented = (newID != nil)
      if newID != nil {
        Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(60))
          sheetFocus = .firstAction
        }
      } else {
        sheetFocus = nil
      }
    }
    .onDisappear {
      isOverlayPresented = false
    }
    .onExitCommand {
      if activeActionTarget != nil {
        activeActionTarget = nil
      }
    }
    .alert(
      L10n.text("取消订阅确认"),
      isPresented: Binding(
        get: { pendingCancel != nil },
        set: { if !$0 { pendingCancel = nil } }
      )
    ) {
      Button(L10n.text("确认取消订阅"), role: .destructive) {
        if let target = pendingCancel {
          Task { await cancelSubscription(target) }
        }
      }
      Button(L10n.text("保留"), role: .cancel) { pendingCancel = nil }
    } message: {
      Text("确定要取消订阅《\(pendingCancel?.name ?? "")》吗？已入库的本地影片不会被删除。")
    }
    .alert(L10n.text("批量取消订阅确认"), isPresented: $confirmBatchDelete) {
      Button("\(L10n.text("确认删除"))（\(selectedIDs.count)）", role: .destructive) {
        Task { await performBatchDelete() }
      }
      Button(L10n.text("取消"), role: .cancel) {}
    } message: {
      Text("确定要取消选中的 \(selectedIDs.count) 项订阅吗？已入库的本地影片不会被删除。")
    }
    .onChange(of: searchText) { _, newValue in
      searchDebounceTask?.cancel()
      let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed == committedSearch { return }
      if trimmed.isEmpty {
        committedSearch = ""
        if activeTab != .discover { Task { await loadSubscriptions(reset: true) } }
        return
      }
      searchDebounceTask = Task {
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }
        committedSearch = trimmed
        isSortMode = false
        if activeTab != .discover { await loadSubscriptions(reset: true) }
      }
    }
    .overlay(alignment: .bottom) {
      if let toastMessage {
        TVToastBanner(message: toastMessage, isError: toastIsError)
          .padding(.bottom, 48)
      }
    }
    .task(id: session.activeAccount?.id) {
      activeTab = initialTab
      await loadSubscriptions()
      if activeTab == .discover && discoverPool.isEmpty {
        await loadDiscover()
      }
      if autoOpenFirstSheet, !didAutoOpenSheet, let first = filteredSubscriptions.first {
        didAutoOpenSheet = true
        activeActionTarget = .subscribed(first)
      }
    }
    .onChange(of: initialTab) { _, next in
      activeTab = next
      if next == .discover && discoverPool.isEmpty {
        Task { await loadDiscover() }
      }
    }
  }

  // MARK: - 纯净 6 列订阅海报墙（零卡片内按钮）

  private var subscriptionPosterWall: some View {
    Group {
      if isLoading && subscriptions.isEmpty {
        VStack(spacing: 16) {
          ProgressView().tint(.white)
          Text("正在加载订阅列表…")
            .font(.system(size: 22))
            .foregroundStyle(Color.white.opacity(0.68))
        }
        .frame(maxWidth: .infinity, minHeight: 420)
      } else if let errorMessage, subscriptions.isEmpty {
        TVEmptyStateView(
          icon: "bookmark.slash",
          title: "订阅加载失败",
          message: errorMessage,
          actionTitle: "重试"
        ) {
          Task { await loadSubscriptions() }
        }
      } else if filteredSubscriptions.isEmpty {
        TVEmptyStateView(
          icon: "bookmark",
          title: "暂无\(activeTab == .all ? "" : activeTab.rawValue)订阅",
          message: "切换到「发现订阅」即可从热门影视一键加入追更列表。",
          actionTitle: "浏览发现订阅"
        ) {
          activeTab = .discover
          Task { await loadDiscover() }
        }
      } else {
        LazyVGrid(columns: columns, spacing: 38) {
          ForEach(Array(filteredSubscriptions.enumerated()), id: \.element.id) { index, item in
            let card = makeCard(from: item)
            let isSelected = selectedIDs.contains(item.id)
            let badge: (String, TVBadgeTone)? =
              isBatchMode
              ? (isSelected ? ("已选", .success) : ("选择", .neutral))
              : (isSortMode ? ("#\(index + 1)", .neutral) : makeStatusBadge(for: item))
            VStack(spacing: 10) {
              TVPosterCardView(
                card: card,
                width: 262,
                badgeOverride: badge,
                onFocusChanged: { focused in
                  if focused {
                    focusedBackdropURL = item.backdrop ?? item.poster
                  }
                }
              ) {
                if isBatchMode {
                  if selectedIDs.contains(item.id) {
                    selectedIDs.remove(item.id)
                  } else {
                    selectedIDs.insert(item.id)
                  }
                } else if !isSortMode {
                  activeActionTarget = .subscribed(item)
                }
              }
              .onAppear {
                if hasMore, !isLoading, !isLoadingMore, !loadMoreFailed,
                  index >= max(filteredSubscriptions.count - 12, 0)
                {
                  Task { await loadSubscriptions(reset: false) }
                }
              }

              if isSortMode {
                HStack(spacing: 10) {
                  Button("前移") {
                    Task { await moveSubscription(at: index, offset: -1) }
                  }
                  .disabled(index <= 0 || isSavingOrder)
                  .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 14, verticalPadding: 6))

                  Button("后移") {
                    Task { await moveSubscription(at: index, offset: 1) }
                  }
                  .disabled(index + 1 >= filteredSubscriptions.count || isSavingOrder)
                  .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 14, verticalPadding: 6))
                }
              }
            }
          }
        }
        .padding(.top, 8)
        if isLoadingMore {
          HStack {
            Spacer()
            ProgressView().tint(.white)
            Spacer()
          }
          .padding(.vertical, 24)
        } else if loadMoreFailed && hasMore {
          HStack {
            Spacer()
            Button("加载失败，重试下一页") {
              Task { await loadSubscriptions(reset: false) }
            }
            .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 24, verticalPadding: 12))
            Spacer()
          }
          .padding(.vertical, 16)
        }
      }
    }
  }

  /// 多选批量操作条（遥控器友好）。
  private var tvBatchActionBar: some View {
    let loadedIDs = Set(filteredSubscriptions.map(\.id))
    let allSelected = !loadedIDs.isEmpty && loadedIDs.isSubset(of: selectedIDs)
    return HStack(spacing: 16) {
      Text("已选择 \(selectedIDs.count) / \(filteredSubscriptions.count) 项")
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(.white)
      Spacer()
      Button(allSelected ? L10n.text("取消全选") : L10n.text("全选当前")) {
        if allSelected {
          selectedIDs.subtract(loadedIDs)
        } else {
          selectedIDs.formUnion(loadedIDs)
        }
      }
      .disabled(filteredSubscriptions.isEmpty || isBatchMutating)
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 8))

      Button(L10n.text("批量启用")) {
        Task { await performBatchStatus(state: "R") }
      }
      .disabled(selectedIDs.isEmpty || isBatchMutating)
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 8))

      Button(L10n.text("批量暂停")) {
        Task { await performBatchStatus(state: "S") }
      }
      .disabled(selectedIDs.isEmpty || isBatchMutating)
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 8))

      Button(L10n.text("批量取消订阅")) {
        confirmBatchDelete = true
      }
      .disabled(selectedIDs.isEmpty || isBatchMutating)
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 8))
    }
    .padding(.horizontal, 24)
    .padding(.vertical, 14)
    .tvLiquidGlass(cornerRadius: 24, tintOpacity: 0.08, rimOpacity: 0.22, shadowOpacity: 0.28)
  }

  /// 排序模式提示条。
  private var tvSortModeBar: some View {
    HStack(spacing: 16) {
      Text(isSavingOrder ? "正在保存自定义排序…" : "排序模式：使用每张海报下方的「前移 / 后移」调整顺序并自动保存")
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(Color.white.opacity(0.9))
      Spacer()
      Button("完成排序") {
        isSortMode = false
      }
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 8))
    }
    .padding(.horizontal, 24)
    .padding(.vertical, 14)
    .tvLiquidGlass(cornerRadius: 24, tintOpacity: 0.08, rimOpacity: 0.22, shadowOpacity: 0.28)
  }

  /// 检测订阅墙底部是否处于视口内，确保大屏首屏未满或滚至底部时自动加载下一页。
  @ViewBuilder
  private var tvSubscribePaginationTrigger: some View {
    if activeTab != .discover, hasMore, !isLoading, !isLoadingMore, !loadMoreFailed, !filteredSubscriptions.isEmpty {
      let height = viewportHeight
      Color.clear
        .frame(height: 1)
        .accessibilityHidden(true)
        .onGeometryChange(for: Bool.self) { geometry in
          let bottom = geometry.frame(in: .named(Self.scrollCoordinateSpace)).maxY
          return height > 0 && bottom >= 0 && bottom <= height + 320
        } action: { reachedEnd in
          if reachedEnd {
            Task { await loadSubscriptions(reset: false) }
          }
        }
        .id("\(queryGeneration.uuidString)-\(currentPage)")
    }
  }

  // MARK: - 纯净 6 列发现订阅海报墙（点击弹出添加订阅浮层）

  private var discoverPosterWall: some View {
    Group {
      if discoverPool.isEmpty {
        VStack(spacing: 16) {
          ProgressView().tint(.white)
          Text("正在加载热门影视…")
            .font(.system(size: 22))
            .foregroundStyle(Color.white.opacity(0.68))
        }
        .frame(maxWidth: .infinity, minHeight: 420)
      } else {
        LazyVGrid(columns: columns, spacing: 38) {
          ForEach(discoverPool) { card in
            let existing = matchingSubscription(for: card)
            TVPosterCardView(
              card: card,
              width: 262,
              badgeOverride: existing != nil ? ("已订阅", .success) : nil,
              onFocusChanged: { focused in
                if focused {
                  focusedBackdropURL = card.backdropURL ?? card.posterURL
                }
              }
            ) {
              activeActionTarget = .discover(card, existing: existing)
            }
          }
        }
        .padding(.top, 8)
      }
    }
  }

  // MARK: - Apple TV Liquid Glass 订阅操作浮层

  @ViewBuilder
  private func actionSheetOverlay(for target: ActionTarget) -> some View {
    ZStack {
      // 全屏半透明光学压暗层（点击 Menu 或关闭按钮退出）
      Color.black.opacity(0.62)
        .ignoresSafeArea()

      HStack(alignment: .center, spacing: 46) {
        // 左侧无边框海报艺术图
        TVRemoteImage(
          url: TVMediaAPI.imageURL(raw: posterURL(for: target), maxWidth: 600),
          authToken: session.activeToken,
          instanceOrigin: session.activeOrigin,
          fallbackIcon: "bookmark"
        )
        .frame(width: 250, height: 375)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.55), radius: 30, y: 16)

        // 右侧信息摘要 + 遥控器单列直觉选项
        VStack(alignment: .leading, spacing: 20) {
          VStack(alignment: .leading, spacing: 10) {
            Text(title(for: target))
              .font(.system(size: 38, weight: .bold))
              .foregroundStyle(.white)
              .lineLimit(2)

            let meta = metadataLine(for: target)
            if !meta.isEmpty {
              Text(meta)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.68))
            }
          }

          if case .subscribed(let item) = target, let total = item.totalEpisode, total > 0 {
            VStack(alignment: .leading, spacing: 8) {
              GeometryReader { geo in
                ZStack(alignment: .leading) {
                  Capsule().fill(Color.white.opacity(0.14))
                  Capsule().fill(prefs.accentColor)
                    .frame(width: geo.size.width * item.progressFraction)
                }
              }
              .frame(height: 6)

              HStack {
                Text(
                  "已获取 \(TVFormatters.count(item.completedEpisodes)) / \(TVFormatters.count(total)) 集"
                )
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.76))
                .monospacedDigit()
                Spacer()
                let cd = TVFormatters.futureAirDateCountdown(from: item.nextAirDate)
                Text(item.isPaused ? "订阅已暂停" : (cd?.text ?? "持续追更中"))
                  .font(.system(size: 17, weight: .semibold))
                  .foregroundStyle(
                    item.isPaused
                      ? Color.white.opacity(0.68)
                      : (cd?.tone.foreground ?? Color.white.opacity(0.76))
                  )
              }
            }
            .padding(.top, 2)
          } else if let desc = overview(for: target), !desc.isEmpty {
            Text(desc)
              .font(.system(size: 18))
              .foregroundStyle(Color.white.opacity(0.76))
              .lineSpacing(4)
              .lineLimit(3)
          }

          // 遥控器直觉操作选项列表（弹出时自动聚焦首项）
          VStack(spacing: 12) {
            switch target {
            case .subscribed(let item):
              let isItemBusy = busyID == "sub:\(item.id)" || busyID == "sub-status:\(item.id)"
              if let card = item.targetMediaCard {
                sheetActionRow(title: L10n.text("查看影片详情"), icon: "info.circle.fill") {
                  activeActionTarget = nil
                  onOpenDetail(card)
                }
                .focused($sheetFocus, equals: .firstAction)
              }

              sheetActionRow(
                title: busyID == "sub-status:\(item.id)"
                  ? L10n.text("处理中…")
                  : (item.isPaused ? L10n.text("恢复订阅") : L10n.text("暂停订阅")),
                icon: item.isPaused ? "play.circle.fill" : "pause.circle.fill"
              ) {
                Task { await toggleSubscriptionStatus(item) }
              }
              .focused(
                $sheetFocus, equals: item.targetMediaCard == nil ? .firstAction : .secondaryAction
              )
              .disabled(isItemBusy)

              sheetActionRow(
                title: busyID == "sub:\(item.id)" ? L10n.text("正在取消…") : L10n.text("取消订阅"),
                icon: "bookmark.slash.fill",
                isDestructive: true
              ) {
                activeActionTarget = nil
                pendingCancel = item
              }
              .disabled(isItemBusy)

              sheetActionRow(title: L10n.text("关闭"), icon: "xmark") {
                activeActionTarget = nil
              }

            case .discover(let card, let existing):
              if let existing {
                sheetActionRow(title: L10n.text("查看影片详情"), icon: "info.circle.fill") {
                  activeActionTarget = nil
                  onOpenDetail(card)
                }
                .focused($sheetFocus, equals: .firstAction)

                sheetActionRow(
                  title: existing.isPaused ? L10n.text("恢复订阅") : L10n.text("暂停订阅"),
                  icon: existing.isPaused ? "play.circle.fill" : "pause.circle.fill"
                ) {
                  Task { await toggleSubscriptionStatus(existing) }
                }
                .disabled(busyID == "sub-status:\(existing.id)")

                sheetActionRow(
                  title: L10n.text("取消订阅"),
                  icon: "bookmark.slash.fill",
                  isDestructive: true
                ) {
                  activeActionTarget = nil
                  pendingCancel = existing
                }
              } else {
                sheetActionRow(
                  title: busyID == card.id ? L10n.text("正在添加订阅…") : L10n.text("一键添加订阅"),
                  icon: "plus.circle.fill",
                  isProminent: true
                ) {
                  Task {
                    await quickAddSubscription(card)
                    activeActionTarget = nil
                  }
                }
                .focused($sheetFocus, equals: .firstAction)
                .disabled(busyID == card.id)

                sheetActionRow(title: L10n.text("查看影片详情"), icon: "info.circle.fill") {
                  activeActionTarget = nil
                  onOpenDetail(card)
                }
              }

              sheetActionRow(title: L10n.text("关闭"), icon: "xmark") {
                activeActionTarget = nil
              }
            }
          }
          .padding(.top, 8)
        }
        .frame(width: 540, alignment: .leading)
      }
      .padding(44)
      .tvLiquidGlass(cornerRadius: 34, tintOpacity: 0.12, rimOpacity: 0.30, shadowOpacity: 0.56)
      .focusSection()
    }
  }

  private func sheetActionRow(
    title: String,
    icon: String,
    isProminent: Bool = false,
    isDestructive: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 14) {
        Image(systemName: icon)
          .font(.system(size: 20, weight: .semibold))
          .foregroundStyle(isDestructive ? Color(hex: 0xFFA3AB) : .primary)
        Text(title)
          .font(.system(size: 21, weight: .semibold))
        Spacer()
        Image(systemName: "chevron.right")
          .font(.system(size: 16, weight: .semibold))
          .opacity(0.45)
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 16)
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(
      TVGlassRowButtonStyle(
        cornerRadius: 18,
        isSelected: isProminent,
        focusScale: 1.03
      )
    )
  }

  // MARK: - Data Mapping Helpers

  private func makeCard(from item: TVSubscribeItem) -> TVMediaCard {
    let progressPct: Double? = {
      guard let total = item.totalEpisode, total > 0 else { return nil }
      return item.progressFraction * 100.0
    }()
    let epSummary: String? = {
      var parts: [String] = []
      if let season = item.season { parts.append("第 \(season) 季") }
      if let total = item.totalEpisode, total > 0 {
        parts.append("\(TVFormatters.count(item.completedEpisodes))/\(TVFormatters.count(total)) 集")
      }
      if parts.isEmpty { parts.append(item.displayType) }
      return parts.joined(separator: " · ")
    }()
    return TVMediaCard(
      id: "subcard:\(item.id)",
      title: item.name,
      subtitle: epSummary,
      overview: item.overview,
      year: item.year?.value,
      rating: item.vote,
      posterURL: item.poster ?? item.backdrop,
      backdropURL: item.backdrop ?? item.poster,
      itemType: item.displayType,
      progressPercent: progressPct,
      isPlayed: false,
      isFavorite: false,
      isInLibrary: false,
      source: item.targetMediaCard?.source
        ?? .discover(
          mediaSource: item.mediaSource ?? "themoviedb",
          mediaID: item.mediaID?.value ?? item.tmdbID.map(String.init) ?? "\(item.id)",
          mediaType: item.displayType
        ),
      tmdbID: item.tmdbID,
      seasonNumber: item.season,
      episodeNumber: nil,
      seriesName: item.name
    )
  }

  /// 仅在暂停、已追齐或具备真实未来播出倒计时时展示角标，绝不将订阅创建日期误标在海报左上角。
  private func makeStatusBadge(for item: TVSubscribeItem) -> (String, TVBadgeTone)? {
    if item.isPaused { return ("已暂停", .neutral) }
    if let total = item.totalEpisode, total > 0, item.completedEpisodes >= total {
      return ("已追齐", .success)
    }
    guard let cd = TVFormatters.futureAirDateCountdown(from: item.nextAirDate) else {
      return nil
    }
    return (cd.text, cd.tone)
  }

  private func posterURL(for target: ActionTarget) -> String? {
    switch target {
    case .subscribed(let item): item.poster ?? item.backdrop
    case .discover(let card, _): card.posterURL ?? card.backdropURL
    }
  }

  private func title(for target: ActionTarget) -> String {
    switch target {
    case .subscribed(let item): item.name
    case .discover(let card, _): card.title
    }
  }

  private func overview(for target: ActionTarget) -> String? {
    switch target {
    case .subscribed(let item): item.overview
    case .discover(let card, _): card.overview
    }
  }

  private func metadataLine(for target: ActionTarget) -> String {
    var parts: [String] = []
    switch target {
    case .subscribed(let item):
      parts.append(item.displayType)
      if let y = item.year?.value, !y.isEmpty { parts.append(y) }
      if let s = item.season { parts.append("第 \(s) 季") }
      if let r = TVFormatters.rating(item.vote) { parts.append("★ \(r)") }
    case .discover(let card, let existing):
      if let t = card.itemType, !t.isEmpty { parts.append(t) }
      if let y = card.year, !y.isEmpty { parts.append(y) }
      if let r = TVFormatters.rating(card.rating) { parts.append("★ \(r)") }
      if existing != nil { parts.append("已在订阅列表") }
    }
    return parts.joined(separator: " · ")
  }

  private func matchingSubscription(for card: TVMediaCard) -> TVSubscribeItem? {
    subscriptions.first { sub in
      if let t = card.tmdbID, let st = sub.tmdbID, t == st { return true }
      return sub.name == card.title && (sub.year?.value == card.year || card.year == nil)
    }
  }

  // MARK: - API

  private func loadSubscriptions(reset: Bool = true) async {
    guard let api = TVMediaAPI.current() else { return }
    let targetPage: Int
    if reset {
      queryGeneration = UUID()
      targetPage = 1
      currentPage = 1
      hasMore = false
      isLoading = true
      isLoadingMore = false
      loadMoreFailed = false
      errorMessage = nil
    } else {
      guard !isLoading, !isLoadingMore, hasMore else { return }
      targetPage = currentPage + 1
      isLoadingMore = true
      loadMoreFailed = false
    }
    let gen = queryGeneration
    defer {
      if queryGeneration == gen {
        isLoading = false
        isLoadingMore = false
      }
    }
    do {
      let page = try await api.fetchSubscriptionsPage(
        page: targetPage,
        count: pageSize,
        type: serverTypeParam,
        keyword: committedSearch,
        sort: effectiveSortOption
      )
      guard !Task.isCancelled, queryGeneration == gen else { return }
      if reset {
        subscriptions = page.items
      } else {
        var seen = Set(subscriptions.map(\.id))
        subscriptions.append(contentsOf: page.items.filter { seen.insert($0.id).inserted })
      }
      currentPage = targetPage
      totalCount = page.total
      typeCounts = page.typeCounts
      hasMore = page.hasMore && !page.items.isEmpty
    } catch {
      guard !Task.isCancelled, queryGeneration == gen else { return }
      if reset {
        errorMessage = error.localizedDescription
      } else {
        loadMoreFailed = true
      }
    }
  }

  private func toggleBatchMode() {
    if isBatchMode {
      isBatchMode = false
      selectedIDs.removeAll()
    } else {
      isSortMode = false
      isBatchMode = true
    }
  }

  private func toggleSortMode() {
    if isSortMode {
      isSortMode = false
      return
    }
    guard canEnterSortMode else { return }
    isBatchMode = false
    selectedIDs.removeAll()
    sortOption = .custom
    isSortMode = true
    Task {
      if let api = TVMediaAPI.current(),
        let key = SubscribeOrderMerger.configKey(forMediaType: serverTypeParam)
      {
        customOrderIDs = await api.fetchUserConfigOrder(key: key)
      }
      await loadSubscriptions(reset: true)
    }
  }

  private func moveSubscription(at index: Int, offset: Int) async {
    let target = index + offset
    guard let api = TVMediaAPI.current(),
      subscriptions.indices.contains(index),
      subscriptions.indices.contains(target),
      let key = SubscribeOrderMerger.configKey(forMediaType: serverTypeParam),
      !isSavingOrder
    else { return }
    let previous = subscriptions
    let previousOrder = customOrderIDs
    subscriptions.swapAt(index, target)
    let merged = SubscribeOrderMerger.merge(
      loadedIDs: subscriptions.map(\.id),
      existingOrderIDs: customOrderIDs
    )
    customOrderIDs = merged
    isSavingOrder = true
    defer { isSavingOrder = false }
    do {
      try await api.saveUserConfigOrder(key: key, ids: merged)
      showToast("已保存自定义排序")
    } catch {
      subscriptions = previous
      customOrderIDs = previousOrder
      showToast("保存排序失败：\(error.localizedDescription)", isError: true)
    }
  }

  private func performBatchStatus(state: String) async {
    guard let api = TVMediaAPI.current(), !selectedIDs.isEmpty, !isBatchMutating else { return }
    isBatchMutating = true
    defer { isBatchMutating = false }
    var succeeded = 0
    var failed = 0
    for id in selectedIDs {
      do {
        try await api.updateSubscriptionStatus(id: id, state: state)
        succeeded += 1
      } catch {
        failed += 1
      }
    }
    let label = state == "S" ? "暂停" : "启用"
    showToast(
      failed == 0 ? "已\(label) \(succeeded) 项订阅" : "已\(label) \(succeeded) 项，失败 \(failed) 项",
      isError: failed > 0 && succeeded == 0
    )
    isBatchMode = false
    selectedIDs.removeAll()
    await loadSubscriptions(reset: true)
  }

  private func performBatchDelete() async {
    guard let api = TVMediaAPI.current(), !selectedIDs.isEmpty, !isBatchMutating else { return }
    isBatchMutating = true
    defer { isBatchMutating = false }
    var succeeded = 0
    var failedIDs = Set<Int>()
    for id in selectedIDs {
      do {
        try await api.cancelSubscription(id: id)
        succeeded += 1
      } catch {
        failedIDs.insert(id)
      }
    }
    selectedIDs = failedIDs
    if failedIDs.isEmpty {
      isBatchMode = false
      showToast("已取消 \(succeeded) 项订阅")
    } else {
      showToast("已取消 \(succeeded) 项，\(failedIDs.count) 项失败", isError: true)
    }
    await loadSubscriptions(reset: true)
  }

  private func loadDiscover() async {
    guard let api = TVMediaAPI.current() else { return }
    async let movies = (try? api.fetchDiscoverMovies(page: 1)) ?? []
    async let tvs = (try? api.fetchDiscoverTVs(page: 1)) ?? []
    let (m, t) = await (movies, tvs)
    discoverPool = m + t
  }

  private func quickAddSubscription(_ card: TVMediaCard) async {
    guard let api = TVMediaAPI.current() else { return }
    busyID = card.id
    defer { busyID = nil }
    do {
      var mSource: String?
      var mID: String?
      if case .discover(let s, let id, _) = card.source {
        mSource = s
        mID = id
      }
      _ = try await api.addSubscription(
        name: card.title,
        mediaType: card.itemType ?? "电影",
        year: card.year,
        tmdbID: card.tmdbID,
        mediaSource: mSource,
        mediaID: mID
      )
      showToast("已添加《\(card.title)》订阅")
      await loadSubscriptions()
    } catch {
      showToast("添加订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

  /// 切换单条订阅的暂停/运行状态并刷新列表。
  private func toggleSubscriptionStatus(_ item: TVSubscribeItem) async {
    guard let api = TVMediaAPI.current() else { return }
    let nextState = item.isPaused ? "R" : "S"
    busyID = "sub-status:\(item.id)"
    defer { busyID = nil }
    do {
      try await api.updateSubscriptionStatus(id: item.id, state: nextState)
      activeActionTarget = nil
      showToast(item.isPaused ? "已恢复订阅《\(item.name)》" : "已暂停订阅《\(item.name)》")
      await loadSubscriptions(reset: true)
    } catch {
      showToast(
        "\(item.isPaused ? "恢复" : "暂停")订阅失败：\(error.localizedDescription)",
        isError: true
      )
    }
  }

  private func cancelSubscription(_ item: TVSubscribeItem) async {
    guard let api = TVMediaAPI.current() else { return }
    busyID = "sub:\(item.id)"
    defer {
      busyID = nil
      pendingCancel = nil
    }
    do {
      try await api.cancelSubscription(id: item.id)
      subscriptions.removeAll { $0.id == item.id }
      showToast("已取消订阅《\(item.name)》")
    } catch {
      showToast("取消订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

  private func showToast(_ msg: String, isError: Bool = false) {
    toastIsError = isError
    withAnimation { toastMessage = msg }
    Task {
      try? await Task.sleep(for: .seconds(2.2))
      withAnimation {
        if toastMessage == msg { toastMessage = nil }
      }
    }
  }
}
