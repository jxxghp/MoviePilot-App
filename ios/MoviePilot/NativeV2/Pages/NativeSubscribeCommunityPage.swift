import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生订阅广场提供热门推荐的筛选和续页，以及社区分享的关键词搜索与确认复用。
@MainActor
struct NativeSubscribeCommunityPage: View {
  /// 订阅广场三大分区。
  enum Tab: String, CaseIterable, Identifiable {
    case popularMovies = "热门电影"
    case popularTVs = "热门剧集"
    case shares = "社区分享"

    /// 稳定分区键。
    var id: String { rawValue }
  }

  let session: NativeSession
  let isEmbedded: Bool
  let onSubscribed: (() -> Void)?

  @State private var selectedTab: Tab = .popularMovies
  @State private var popularItems: [NativePopularSubscribeItem] = []
  @State private var popularFilters: [Tab: NativePopularSubscribeFilters] = [:]
  @State private var loadedPopularQuery: NativePopularSubscribeQuery?
  @State private var nextPopularPage = 2
  @State private var popularHasMore = false
  @State private var repeatedPopularIDs: Set<Set<String>> = []
  @State private var isLoadingMorePopular = false
  @State private var loadMorePopularFailed = false
  @State private var shareItems: [NativeSubscribeShareItem] = []
  @State private var searchText = ""
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var reloadToken = 0
  private static let sharePageSize = 30
  @State private var shareLookup = ""
  @State private var shareOwner: UUID?
  @State private var nextSharePage = 2
  @State private var sharesHaveMore = false
  @State private var repeatedShareIDs: Set<Set<Int>> = []
  @State private var isLoadingMoreShares = false
  @State private var loadMoreSharesFailed = false
  @State private var activeLoadKey: String?
  @State private var nextPageTask: Task<Void, Never>?
  @State private var loadGeneration = 0
  @State private var pendingFork: NativeSubscribeShareItem?
  @State private var forkingID: Int?
  @State private var feedback: NativeCommunityFeedback?

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var containerWidth: CGFloat = 0
  @State private var viewportHeight: CGFloat = 0
  private static let scrollCoordinateSpace = "subscribe-community"
  @Namespace private var detailZoomNamespace
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// 初始化订阅广场，支持独立二级页面与「订阅」主页内嵌两种形态。
  init(
    session: NativeSession,
    isEmbedded: Bool = false,
    onSubscribed: (() -> Void)? = nil
  ) {
    self.session = session
    self.isEmbedded = isEmbedded
    self.onSubscribed = onSubscribed
  }

  /// 连续深色紫玫瑰渐变、分区切换胶囊、热门海报网格与分享订阅卡片列表。
  var body: some View {
    Group {
      if isEmbedded {
        scrollContent
      } else {
        Group {
          if selectedTab == .shares {
            standaloneContent
              .searchable(text: $searchText, prompt: L10n.text("搜索社区分享"))
              .onSubmit(of: .search) { reloadToken += 1 }
          } else {
            standaloneContent
          }
        }
        .navigationTitle(L10n.text("订阅广场"))
        .navigationBarTitleDisplayMode(.inline)
        .nativeTopNavigationBar()
      }
    }
    .task(id: loadKey) { await load() }
    .onChange(of: searchText) { value in
      if selectedTab == .shares,
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !shareLookup.isEmpty
      {
        reloadToken += 1
      }
    }
    .onDisappear {
      loadGeneration += 1
      nextPageTask?.cancel()
      nextPageTask = nil
    }
    .alert(
      L10n.text("复用订阅"),
      isPresented: Binding(
        get: { pendingFork != nil },
        set: { if !$0 { pendingFork = nil } }
      ),
      presenting: pendingFork
    ) { item in
      Button(L10n.text("确认复用")) {
        Task { await forkShare(item) }
      }
      Button(L10n.text("取消"), role: .cancel) {}
    } message: { item in
      Text(L10n.format("将「%@」的过滤规则添加到我的订阅列表吗？", item.displayTitle))
    }
  }

  /// 账号、分区或条件变化时同时重建滚动位置和首批数据。
  private var loadKey: String {
    "\(session.scope.generation)|\(selectedTab.rawValue)|\(reloadToken)"
  }

  /// 二级页面沿用订阅广场原有的全局渐变背景。
  private var standaloneContent: some View {
    ZStack {
      CinematicBackground()
      scrollContent
    }
  }

  /// 主体可滚动内容：内嵌模式下提供紧凑内联搜索框，避免叠加二级导航栏。
  private var scrollContent: some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if isEmbedded && selectedTab == .shares {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
              tabSelector
              embeddedSearchField
                .frame(maxWidth: 260)
            }
            VStack(alignment: .leading, spacing: 10) {
              tabSelector
              embeddedSearchField
            }
          }
        } else {
          tabSelector
        }
        if selectedTab != .shares {
          popularFilterBar
        }
        if let feedback {
          feedbackBanner(feedback)
        }
        if (isLoading || waitingForPopularQuery || waitingForShareOwner) && isCurrentEmpty {
          if selectedTab == .shares {
            sharesSkeleton
              .transition(.opacity)
          } else {
            NativePosterGridSkeletonView(
              columns: columns.count,
              count: columns.count * 3,
              horizontalSpacing: 11,
              centeredCaption: true
            )
            .transition(.opacity)
          }
        } else if loadFailed && isCurrentEmpty {
          failureCard
        } else if selectedTab == .shares {
          if loadFailed { failureCard }
          sharesContent
        } else {
          if loadFailed { failureCard }
          popularGrid
        }
      }
      .frame(maxWidth: 1200)
      .padding(.horizontal, NativeDeviceLayout.horizontalMargin(for: resolvedWidth))
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity)
      .background(alignment: .bottom) { paginationTrigger }
    }
    .coordinateSpace(name: Self.scrollCoordinateSpace)
    .onGeometryChange(for: CGFloat.self) { geometry in
      geometry.size.height
    } action: { height in
      viewportHeight = height
    }
    .nativeTrackContainerWidth($containerWidth)
    .scrollIndicators(.hidden)
    .refreshable { await load() }
    .modifier(NativeSoftTopScrollEdge())
    .accessibilityIdentifier("native-community-scroll")
    .id(loadKey)
  }

  /// 内嵌在「订阅」主页时展示的紧凑毛玻璃搜索框。
  private var embeddedSearchField: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      TextField(L10n.text("搜索社区分享…"), text: $searchText)
        .font(.subheadline)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.search)
        .onSubmit { reloadToken += 1 }
        .accessibilityIdentifier("native-community-search")
      if !searchText.isEmpty {
        Button {
          searchText = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("清除筛选"))
      }
    }
    .padding(.horizontal, 12)
    .frame(height: 36)
    .background {
      Capsule()
        .fill(NativeTheme.fieldFill)
        .overlay {
          Capsule().strokeBorder(NativeTheme.fieldBorder, lineWidth: 0.7)
        }
    }
  }

  /// 当前分区是否为空。
  private var isCurrentEmpty: Bool {
    if selectedTab == .shares { return waitingForShareOwner || shareItems.isEmpty }
    return visiblePopularItems.isEmpty
  }

  /// 换账号后等待当前会话的分享页。
  private var waitingForShareOwner: Bool {
    selectedTab == .shares && shareOwner != session.scope.generation
  }

  /// 热门结果属于当前账号、媒体分区和已提交的筛选。
  private var popularQuery: NativePopularSubscribeQuery {
    NativePopularSubscribeQuery(
      type: selectedTab == .popularTVs ? "电视剧" : "电影",
      filters: popularFilters[selectedTab] ?? NativePopularSubscribeFilters(),
      owner: session.scope.generation)
  }

  /// 条件变化后先隐藏旧榜单，再等待新的首批数据。
  private var waitingForPopularQuery: Bool {
    selectedTab != .shares && loadedPopularQuery != popularQuery
  }

  /// 只在服务端返回的查询和当前筛选一致时展示热门卡片。
  private var visiblePopularItems: [NativePopularSubscribeItem] {
    waitingForPopularQuery ? [] : popularItems
  }

  /// 使用现有胶囊材质展开原生排序、类型和评分菜单。
  private var popularFilterBar: some View {
    let filters = popularQuery.filters
    return ScrollView(.horizontal) {
      HStack(spacing: 8) {
        popularMenu(
          options: NativePopularSubscribeFilters.sorts, selection: filters.sort,
          identifier: "native-community-popular-sort"
        ) { value in changePopularFilters { $0.sort = value } }
        popularMenu(
          options: NativePopularSubscribeFilters.genres(television: selectedTab == .popularTVs),
          selection: filters.genre, identifier: "native-community-popular-genre"
        ) { value in changePopularFilters { $0.genre = value } }
        popularMenu(
          options: NativePopularSubscribeFilters.ratings, selection: String(filters.minRating),
          identifier: "native-community-popular-rating"
        ) { value in changePopularFilters { $0.minRating = Int(value) ?? 0 } }
      }
    }
    .scrollIndicators(.hidden)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// 把当前所选值作为按钮文字，其余选项交给系统菜单显示。
  private func popularMenu(
    options: [(String, String)], selection: String, identifier: String,
    select: @escaping (String) -> Void
  ) -> some View {
    Menu {
      ForEach(options, id: \.0) { option in
        let (value, key) = option
        let label = popularOptionTitle(key, value: value)
        Button {
          select(value)
        } label: {
          if selection == value { Label(label, systemImage: "checkmark") } else { Text(label) }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(
          popularOptionTitle(options.first(where: { $0.0 == selection })?.1 ?? "", value: selection)
        ).font(.subheadline)
        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
      }
      .lineLimit(1)
      .foregroundStyle(.primary)
      .padding(.horizontal, 12)
      .frame(minHeight: 36)
      .background {
        Capsule().fill(NativeTheme.chipFill).overlay {
          Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
        }
      }
    }
    .accessibilityIdentifier(identifier)
  }

  /// 评分保留数值并使用共享格式，其他菜单选项使用固定词条。
  private func popularOptionTitle(_ key: String, value: String) -> String {
    if key == "评分 ≥ %d", let rating = Int(value) { return L10n.format(key, rating) }
    return L10n.text(key)
  }

  /// 各媒体分区保留自己的筛选，修改后从第一页开始。
  private func changePopularFilters(_ edit: (inout NativePopularSubscribeFilters) -> Void) {
    var updated = popularQuery.filters
    edit(&updated)
    guard updated != popularQuery.filters else { return }
    popularFilters[selectedTab] = updated
    reloadToken += 1
  }

  /// 随实时容器宽度自适应 3~6 列海报网格。
  private var columns: [GridItem] {
    let resolved = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let count = NativeDeviceLayout.posterGridCount(
      for: min(resolved, 1200), isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    return Array(repeating: GridItem(.flexible(), spacing: 11, alignment: .top), count: count)
  }

  /// 社区分享卡片专属占位骨架：对齐 `66×99` 海报、分享者/备注、过滤标签胶囊与底部 `32pt` 复用按钮（总高 ~142pt）。
  private var sharesSkeleton: some View {
    VStack(spacing: 12) {
      ForEach(0..<4, id: \.self) { _ in
        CinematicPanel(padding: 12) {
          HStack(alignment: .top, spacing: 12) {
            NativeSkeletonBlock(width: 66, height: 99, cornerRadius: 11)
            VStack(alignment: .leading, spacing: 6) {
              HStack(alignment: .top, spacing: 8) {
                NativeSkeletonBlock(height: 16, cornerRadius: 6)
                Spacer(minLength: 4)
                NativeSkeletonBlock(width: 48, height: 18, cornerRadius: 9)
              }
              NativeSkeletonBlock(width: 108, height: 12, cornerRadius: 5)
              NativeSkeletonBlock(height: 12, cornerRadius: 5)
              HStack(spacing: 6) {
                NativeSkeletonBlock(width: 46, height: 18, cornerRadius: 9)
                NativeSkeletonBlock(width: 54, height: 18, cornerRadius: 9)
                NativeSkeletonBlock(width: 42, height: 18, cornerRadius: 9)
              }
              HStack(spacing: 10) {
                NativeSkeletonBlock(width: 88, height: 32, cornerRadius: 16)
                Spacer()
              }
              .padding(.top, 2)
            }
          }
        }
      }
    }
    .nativeSkeletonShimmer()
  }

  /// 顶部分区切换胶囊栏（1:1 对齐「订阅历史」等宽较大选项切换风格）。
  private var tabSelector: some View {
    HStack(spacing: 8) {
      ForEach(Tab.allCases) { tab in
        let selected = selectedTab == tab
        Button {
          guard selectedTab != tab else { return }
          withAnimation(.easeOut(duration: 0.18)) {
            selectedTab = tab
          }
        } label: {
          Text(L10n.text(tab.rawValue))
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
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-community-tab-\(tab.rawValue)")
      }
    }
  }

  /// 热门订阅三列海报网格，带热度人数徽标与详情跳转。
  @ViewBuilder
  private var popularGrid: some View {
    let items = visiblePopularItems
    if items.isEmpty {
      emptyCard(title: "暂无热门订阅数据", subtitle: "稍后下拉刷新或切换其他分区查看。")
    } else {
      LazyVGrid(columns: columns, spacing: 16) {
        ForEach(items) { item in
          let zoomSourceID = "community-popular|\(item.id)"
          Group {
            if let identity = item.identity {
              NavigationLink {
                NativeMediaDetailPage(session: session, identity: identity)
                  .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
              } label: {
                popularPosterCard(item, zoomSourceID: zoomSourceID)
              }
              .buttonStyle(.plain)
            } else {
              popularPosterCard(item, zoomSourceID: nil)
            }
          }
          .accessibilityIdentifier("native-community-popular-\(item.id)")
        }
      }
    }
    if popularHasMore && activeLoadKey == loadKey && !isLoading && !loadFailed {
      paginationFooter(
        isLoading: isLoadingMorePopular, failed: loadMorePopularFailed,
        page: nextPopularPage,
        retryID: "native-community-popular-retry")
    }
  }

  /// 单张热门订阅海报卡。
  private func popularPosterCard(_ item: NativePopularSubscribeItem, zoomSourceID: String?)
    -> some View
  {
    VStack(alignment: .center, spacing: 6) {
      Color.clear
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .overlay {
          NativeMediaArtwork(
            session: session, reference: item.posterReference, role: .poster, maximumWidth: 420
          )
        }
        .clipped()
        .clipShape(.rect(cornerRadius: 13))
        .overlay {
          RoundedRectangle(cornerRadius: 13, style: .continuous)
            .strokeBorder(.primary.opacity(0.10), lineWidth: 0.5)
        }
        .overlay(alignment: .bottomLeading) {
          if let hotText = item.hotLabel {
            HStack(spacing: 3) {
              Image(systemName: "flame.fill").font(.system(size: 9))
              Text(hotText).font(.caption2.weight(.bold).monospacedDigit())
            }
            .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.48))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background { Capsule().fill(.black.opacity(0.68)) }
            .padding(6)
          }
        }
        .nativeMediaExistsOverlay(
          session: session,
          source: item.identity?.source,
          mediaID: item.identity?.mediaID,
          title: item.title,
          year: item.year,
          type: item.identity?.type,
          badgeSize: 18,
          inset: 5
        )
        .nativeMediaZoomSource(id: zoomSourceID, in: detailZoomNamespace, cornerRadius: 13)
      Text(item.title)
        .font(.footnote.weight(.medium))
        .foregroundStyle(.primary.opacity(0.95))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .center)
      if let year = item.year, !year.isEmpty {
        Text(year)
          .font(.caption)
          .foregroundStyle(.primary.opacity(0.54))
          .lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .multilineTextAlignment(.center)
    .contentShape(Rectangle())
  }

  /// 社区分享订阅卡片清单，展示分享者、复用次数、过滤标签与一键复用动作。
  @ViewBuilder
  private var sharesContent: some View {
    if shareItems.isEmpty {
      emptyCard(title: "暂无匹配的订阅分享", subtitle: "尝试修改搜索关键词或下拉刷新。")
    } else {
      LazyVStack(spacing: 12) {
        ForEach(shareItems) { share in
          shareCard(share)
        }
        if sharesHaveMore && activeLoadKey == loadKey && !isLoading && !loadFailed {
          paginationFooter(
            isLoading: isLoadingMoreShares, failed: loadMoreSharesFailed,
            page: nextSharePage,
            retryID: "native-community-share-retry")
        }
      }
    }
  }

  /// 用滚动视口检测末尾位置，避免懒容器预布局时提前读取下一页。
  @ViewBuilder
  private var paginationTrigger: some View {
    let tab = selectedTab
    let shares = tab == .shares
    let hasMore = shares ? sharesHaveMore : popularHasMore
    let failed = shares ? loadMoreSharesFailed : loadMorePopularFailed
    if activeLoadKey == loadKey, hasMore, !isLoading, !loadFailed, !failed {
      let page = shares ? nextSharePage : nextPopularPage
      let generation = loadGeneration
      let height = viewportHeight
      Color.clear
        .frame(height: 1)
        .accessibilityHidden(true)
        .onGeometryChange(for: Bool.self) { geometry in
          let bottom = geometry.frame(in: .named(Self.scrollCoordinateSpace)).maxY
          return height > 0 && bottom >= 0 && bottom <= height + 24
        } action: { reachedEnd in
          if reachedEnd {
            requestNextPage(page, for: tab, generation: generation, retry: false)
          }
        }
        .id(page)
    }
  }

  /// 续页中显示进度，失败后保留原页的重试按钮。
  @ViewBuilder
  private func paginationFooter(
    isLoading: Bool, failed: Bool, page: Int, retryID: String
  ) -> some View {
    let generation = loadGeneration
    let tab = selectedTab
    if failed {
      Button(L10n.text("读取失败，重试")) {
        requestNextPage(page, for: tab, generation: generation, retry: true)
      }
      .frame(minHeight: 44)
      .frame(maxWidth: .infinity)
      .accessibilityIdentifier(retryID)
    } else if isLoading {
      ProgressView()
        .tint(.primary)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
    }
  }

  /// 页面持有续页任务，末尾滚出视口后继续读取，换查询或离开页面时取消。
  private func requestNextPage(_ page: Int, for tab: Tab, generation: Int, retry: Bool) {
    let shares = tab == .shares
    guard activeLoadKey == loadKey, generation == loadGeneration, tab == selectedTab,
      page == (shares ? nextSharePage : nextPopularPage),
      retry == (shares ? loadMoreSharesFailed : loadMorePopularFailed),
      !isLoading, nextPageTask == nil
    else { return }
    nextPageTask = Task {
      defer { if generation == loadGeneration { nextPageTask = nil } }
      if shares {
        await loadMoreShares()
      } else {
        await loadMorePopular()
      }
    }
  }

  /// 单条分享订阅透色玻璃卡片。
  private func shareCard(_ item: NativeSubscribeShareItem) -> some View {
    let poster = NativeMediaDetailPage.resolveArtwork(
      item.poster, source: item.mediaSource ?? "themoviedb")
    let isForking = forkingID == item.id
    return CinematicPanel(padding: 12) {
      HStack(alignment: .top, spacing: 12) {
        NativeMediaArtwork(session: session, reference: poster, role: .poster, maximumWidth: 420)
          .frame(width: 66, height: 99)
          .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
              .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
          }
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 8) {
            Text(item.displayTitle)
              .font(.headline)
              .foregroundStyle(.primary)
              .lineLimit(2)
            Spacer(minLength: 4)
            if let count = item.count, count > 0 {
              HStack(spacing: 3) {
                Image(systemName: "flame.fill")
                  .font(.system(size: 10, weight: .semibold))
                Text("\(count)")
                  .font(.caption2.weight(.semibold).monospacedDigit())
              }
              .foregroundStyle(NativeTheme.warning)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background {
                Capsule()
                  .fill(.primary.opacity(0.10))
                  .overlay {
                    Capsule().strokeBorder(.primary.opacity(0.16), lineWidth: 0.6)
                  }
              }
              .accessibilityLabel(L10n.format("复用 %@ 次", String(count)))
            }
          }
          if let user = item.shareUser, !user.isEmpty {
            Text(L10n.format("分享者：%@", user))
              .font(.caption)
              .foregroundStyle(.primary.opacity(0.64))
          }
          if let comment = item.shareComment, !comment.isEmpty {
            Text(comment)
              .font(.caption)
              .foregroundStyle(.primary.opacity(0.78))
              .lineLimit(2)
          }
          let ruleChips = item.ruleSummaryChips
          if !ruleChips.isEmpty {
            HStack(spacing: 6) {
              ForEach(ruleChips, id: \.self) { chip in
                Text(chip)
                  .font(.caption2.weight(.medium))
                  .foregroundStyle(.primary.opacity(0.86))
                  .padding(.horizontal, 7)
                  .padding(.vertical, 2.5)
                  .background {
                    Capsule().fill(.primary.opacity(0.10))
                  }
              }
            }
          }
          HStack(spacing: 10) {
            Button {
              pendingFork = item
            } label: {
              HStack(spacing: 5) {
                if isForking {
                  ProgressView().controlSize(.mini).tint(.primary)
                } else {
                  Image(systemName: "arrow.triangle.branch").font(.caption2.weight(.semibold))
                }
                Text(L10n.text("复用订阅")).font(.caption.weight(.semibold))
              }
              .foregroundStyle(.primary)
              .padding(.horizontal, 12)
              .padding(.vertical, 6)
              .background {
                Capsule()
                  .fill(Color(red: 0.56, green: 0.40, blue: 0.86).opacity(0.70))
                  .overlay { Capsule().strokeBorder(.primary.opacity(0.24), lineWidth: 0.6) }
              }
              .frame(minHeight: 32)
            }
            .buttonStyle(.plain)
            .disabled(forkingID != nil)
            .accessibilityIdentifier("native-share-fork-\(item.id)")
            Spacer()
          }
          .padding(.top, 2)
        }
      }
    }
    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .onTapGesture {
      guard forkingID == nil else { return }
      pendingFork = item
    }
  }

  /// 操作结果横幅。
  private func feedbackBanner(_ feedback: NativeCommunityFeedback) -> some View {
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
    .accessibilityIdentifier("native-community-feedback")
  }

  /// 空态卡。
  private func emptyCard(title: String, subtitle: String) -> some View {
    CinematicPanel {
      VStack(spacing: 10) {
        Image(systemName: "rectangle.stack")
          .font(.largeTitle)
          .foregroundStyle(.primary.opacity(0.55))
        Text(L10n.text(title)).font(.headline)
        Text(L10n.text(subtitle)).font(.footnote).foregroundStyle(.primary.opacity(0.65))
      }
      .frame(maxWidth: .infinity, minHeight: 150)
    }
  }

  /// 失败重试卡。
  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label(L10n.text("暂时无法载入订阅广场"), systemImage: "exclamationmark.triangle").font(.headline)
        Button("重试") { reloadToken += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-community-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 从第一页刷新当前分区，拒绝旧账号、分区或筛选的响应。
  private func load() async {
    let key = loadKey
    activeLoadKey = key
    loadGeneration += 1
    nextPageTask?.cancel()
    nextPageTask = nil
    let generation = loadGeneration
    let tab = selectedTab
    isLoading = true
    loadFailed = false
    isLoadingMoreShares = false
    loadMoreSharesFailed = false
    repeatedShareIDs.removeAll()
    isLoadingMorePopular = false
    loadMorePopularFailed = false
    repeatedPopularIDs.removeAll()
    defer {
      if generation == loadGeneration { isLoading = false }
    }
    do {
      if tab == .shares {
        let name = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let owner = session.scope.generation
        if name != shareLookup || shareOwner != owner {
          shareLookup = name
          shareOwner = owner
          shareItems = []
          sharesHaveMore = false
        }
        let loaded = try await fetchShares(page: 1, name: name)
        try Task.checkCancellation()
        guard generation == loadGeneration, key == loadKey, owner == session.scope.generation
        else {
          return
        }
        var known = Set<Int>()
        shareItems = loaded.filter { known.insert($0.id).inserted }
        nextSharePage = 2
        sharesHaveMore = loaded.count >= Self.sharePageSize
      } else {
        let query = popularQuery
        if loadedPopularQuery != query {
          loadedPopularQuery = query
          popularItems = []
          popularHasMore = false
        }
        let loaded = try await fetchPopular(page: 1, query: query)
        try Task.checkCancellation()
        guard generation == loadGeneration, key == loadKey, popularQuery == query else {
          return
        }
        var seen = Set<String>()
        popularItems = loaded.compactMap { $0.project(fallbackType: query.type) }
          .filter { seen.insert($0.id).inserted }
        nextPopularPage = 2
        popularHasMore = !loaded.isEmpty
      }
    } catch is CancellationError {
      return
    } catch {
      if generation == loadGeneration && key == loadKey { loadFailed = true }
    }
  }

  /// 续页失败保留现有卡片与页码，以媒体和分季身份去重。
  private func loadMorePopular() async {
    guard activeLoadKey == loadKey, selectedTab != .shares, !waitingForPopularQuery,
      popularHasMore, !isLoading,
      !isLoadingMorePopular, !loadFailed
    else { return }
    let tab = selectedTab
    let query = popularQuery
    let generation = loadGeneration
    let page = nextPopularPage
    isLoadingMorePopular = true
    loadMorePopularFailed = false
    defer {
      if generation == loadGeneration { isLoadingMorePopular = false }
    }
    do {
      let loaded = try await fetchPopular(page: page, query: query)
      try Task.checkCancellation()
      guard generation == loadGeneration, activeLoadKey == loadKey, selectedTab == tab,
        popularQuery == query
      else { return }
      var seen = Set(popularItems.map(\.id))
      let items = loaded.compactMap { $0.project(fallbackType: query.type) }
      let unique = items.filter { seen.insert($0.id).inserted }
      if !unique.isEmpty { popularItems += unique }
      nextPopularPage = page + 1
      // 允许重叠页；没有新增卡片时，整页再次出现才终止。
      if !unique.isEmpty { repeatedPopularIDs.removeAll() }
      popularHasMore =
        !loaded.isEmpty
        && (!unique.isEmpty || repeatedPopularIDs.insert(Set(items.map(\.id))).inserted)
    } catch is CancellationError {
      return
    } catch {
      if generation == loadGeneration, activeLoadKey == loadKey, selectedTab == tab,
        popularQuery == query
      {
        loadMorePopularFailed = true
      }
    }
  }

  /// 热门推荐使用后端的排序、类型、最低评分和页码。
  private func fetchPopular(page: Int, query: NativePopularSubscribeQuery) async throws
    -> [NativePopularSubscribeRaw]
  {
    let filters = query.filters
    var params = [
      URLQueryItem(name: "stype", value: query.type),
      URLQueryItem(name: "page", value: String(page)),
      URLQueryItem(name: "count", value: "30"),
      URLQueryItem(name: "sort_type", value: filters.sort),
    ]
    if !filters.genre.isEmpty {
      params.append(URLQueryItem(name: "genre_id", value: filters.genre))
    }
    if filters.minRating > 0 {
      params.append(URLQueryItem(name: "min_rating", value: String(filters.minRating)))
    }
    let endpoint = try APIEndpoint(path: ["subscribe", "popular"], query: params)
    return try await session.request(
      endpoint, as: [NativePopularSubscribeRaw].self, requiring: .init(category: .subscribe)
    ).value
  }

  /// 续读同一服务端搜索，追加按分享 ID 去重，失败时维持原页码。
  private func loadMoreShares() async {
    guard activeLoadKey == loadKey, selectedTab == .shares, !waitingForShareOwner,
      sharesHaveMore, !isLoading,
      !isLoadingMoreShares, !loadFailed
    else { return }
    let generation = loadGeneration
    let owner = session.scope.generation
    let name = shareLookup
    let page = nextSharePage
    isLoadingMoreShares = true
    loadMoreSharesFailed = false
    defer {
      if generation == loadGeneration { isLoadingMoreShares = false }
    }
    do {
      let loaded = try await fetchShares(page: page, name: name)
      try Task.checkCancellation()
      guard generation == loadGeneration, activeLoadKey == loadKey, selectedTab == .shares,
        owner == session.scope.generation, name == shareLookup
      else { return }
      var known = Set(shareItems.map(\.id))
      let unique = loaded.filter { known.insert($0.id).inserted }
      if !unique.isEmpty { shareItems += unique }
      nextSharePage = page + 1
      if !unique.isEmpty { repeatedShareIDs.removeAll() }
      sharesHaveMore =
        loaded.count >= Self.sharePageSize
        && (!unique.isEmpty || repeatedShareIDs.insert(Set(loaded.map(\.id))).inserted)
    } catch is CancellationError {
      return
    } catch {
      if generation == loadGeneration, activeLoadKey == loadKey, selectedTab == .shares,
        owner == session.scope.generation, name == shareLookup
      {
        loadMoreSharesFailed = true
      }
    }
  }

  /// 使用后端共享目录提供的关键词和页码契约。
  private func fetchShares(page: Int, name: String) async throws -> [NativeSubscribeShareItem] {
    var query = [
      URLQueryItem(name: "page", value: String(page)),
      URLQueryItem(name: "count", value: String(Self.sharePageSize)),
    ]
    if !name.isEmpty { query.append(URLQueryItem(name: "name", value: name)) }
    let endpoint = try APIEndpoint(path: ["subscribe", "shares"], query: query)
    return try await session.request(
      endpoint, as: [NativeSubscribeShareItem].self, requiring: .init(category: .subscribe)
    ).value
  }

  /// 显式二次确认后单次提交复用分享订阅（`POST /api/v1/subscribe/fork`）。
  private func forkShare(_ item: NativeSubscribeShareItem) async {
    forkingID = item.id
    defer { forkingID = nil }
    do {
      let body = try JSONEncoder().encode(item)
      let endpoint = try APIEndpoint(path: ["subscribe", "fork"], method: .post, body: body)
      try await session.perform(endpoint, requiring: .init(category: .subscribe))
      try Task.checkCancellation()
      NativePageDataCache.shared.remove("subscriptions|list", session: session)
      onSubscribed?()
      feedback = NativeCommunityFeedback(isError: false, message: "已复用「\(item.displayTitle)」到我的订阅。")
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeCommunityFeedback(isError: true, message: "复用订阅失败，可能已存在相同订阅或网络异常。")
    }
  }
}

/// 社区操作提示载体。
private struct NativeCommunityFeedback {
  let isError: Bool
  let message: String
}

/// 热门推荐默认按订阅人次排序，类型与评分保持与网页筛选一致。
private struct NativePopularSubscribeFilters: Equatable {
  var sort = "count"
  var genre = ""
  var minRating = 0

  static let sorts: [(String, String)] = [("count", "热度"), ("time", "最新"), ("rating", "评分")]
  static let ratings: [(String, String)] =
    [("0", "不限评分")]
    + (1...10).map {
      (String($0), "评分 ≥ %d")
    }

  /// 电影和剧集使用后端认可的不同类型编号。
  static func genres(television: Bool) -> [(String, String)] {
    if television {
      return [
        ("", "全部类型"), ("10759", "动作冒险"), ("16", "动画"), ("35", "喜剧"), ("80", "犯罪"),
        ("99", "纪录"), ("18", "剧情"), ("10751", "家庭"), ("10762", "儿童"), ("9648", "悬疑"),
        ("10763", "新闻"), ("10764", "真人秀"), ("10765", "科幻奇幻"), ("10766", "肥皂剧"),
        ("10767", "脱口秀"), ("10768", "战争政治"), ("37", "西部"),
      ]
    }
    return [
      ("", "全部类型"), ("28", "动作"), ("12", "冒险"), ("16", "动画"), ("35", "喜剧"),
      ("80", "犯罪"), ("99", "纪录"), ("18", "剧情"), ("10751", "家庭"), ("14", "奇幻"),
      ("36", "历史"), ("27", "恐怖"), ("10402", "音乐"), ("9648", "悬疑"), ("10749", "爱情"),
      ("878", "科幻"), ("10770", "电视电影"), ("53", "惊悚"), ("10752", "战争"), ("37", "西部"),
    ]
  }
}

/// 记录当前榜单结果所属的媒体类别、筛选与认证会话。
private struct NativePopularSubscribeQuery: Equatable {
  let type: String
  let filters: NativePopularSubscribeFilters
  let owner: UUID
}

/// 热门订阅展示模型。
private struct NativePopularSubscribeItem: Identifiable, Hashable {
  let id: String
  let title: String
  let year: String?
  let posterReference: String?
  let hotLabel: String?
  let identity: NativeMediaIdentity?
}

/// `GET /api/v1/subscribe/popular` 解码结构。
private struct NativePopularSubscribeRaw: Decodable, Sendable {
  let mediaSource: String?
  let mediaID: String?
  let tmdbID: Int?
  let doubanID: String?
  let type: String?
  let title: String?
  let year: String?
  let season: Int?
  let posterPath: String?
  let voteAverage: Double?
  let popularity: Double?

  /// 投影为网格海报项。
  @MainActor
  func project(fallbackType: String) -> NativePopularSubscribeItem? {
    guard let title, !title.isEmpty else { return nil }
    let source: String
    let resolvedID: String?
    if let explicitSource = mediaSource, !explicitSource.isEmpty,
      let explicitID = mediaID, !explicitID.isEmpty
    {
      source = explicitSource
      resolvedID = explicitID
    } else if let tmdbID {
      source = "themoviedb"
      resolvedID = String(tmdbID)
    } else if let doubanID, !doubanID.isEmpty {
      source = "douban"
      resolvedID = doubanID
    } else {
      source = "themoviedb"
      resolvedID = nil
    }
    let identity = resolvedID.map {
      NativeMediaIdentity(source: source, mediaID: $0, type: type ?? fallbackType)
    }
    let hotLabel: String? =
      popularity.flatMap { value in
        let count = Int(value.rounded())
        guard count > 0 else { return nil }
        return count >= 1000 ? String(format: "%.1fk", Double(count) / 1000.0) : "\(count)"
      } ?? voteAverage.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
    let mediaKey = identity?.id ?? "\(fallbackType)|\(title)|\(year ?? "")"
    let id = season.map { "\(mediaKey)|\($0)" } ?? mediaKey
    return NativePopularSubscribeItem(
      id: id,
      title: title,
      year: year,
      posterReference: NativeMediaDetailPage.resolveArtwork(posterPath, source: source),
      hotLabel: hotLabel,
      identity: identity
    )
  }

  private enum CodingKeys: String, CodingKey {
    case type, title, year, season, popularity
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case tmdbID = "tmdb_id"
    case doubanID = "douban_id"
    case posterPath = "poster_path"
    case voteAverage = "vote_average"
  }
}

/// `GET /api/v1/subscribe/shares` 与 `POST /api/v1/subscribe/fork` 双向编解码模型。
private struct NativeSubscribeShareItem: Codable, Sendable, Identifiable {
  let id: Int
  let subscribeID: Int?
  let shareTitle: String?
  let shareComment: String?
  let shareUser: String?
  let shareUID: String?
  let name: String?
  let year: String?
  let type: String?
  let keyword: String?
  let mediaSource: String?
  let mediaID: String?
  let season: Int?
  let poster: String?
  let vote: Double?
  let include: String?
  let exclude: String?
  let quality: String?
  let resolution: String?
  let effect: String?
  let totalEpisode: Int?
  let customWords: String?
  let count: Int?

  /// 优先展示分享标题，缺省回退片名与季号。
  var displayTitle: String {
    if let shareTitle, !shareTitle.isEmpty { return shareTitle }
    let base = name ?? "未命名分享"
    if let season, type == "电视剧" {
      return "\(base) S\(String(format: "%02d", season))"
    }
    return base
  }

  /// 规则摘要胶囊（画质/分辨率/特效/过滤）。
  var ruleSummaryChips: [String] {
    [quality, resolution, effect]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, year, type, keyword, season, poster, vote, include, exclude
    case quality, resolution, effect, count
    case subscribeID = "subscribe_id"
    case shareTitle = "share_title"
    case shareComment = "share_comment"
    case shareUser = "share_user"
    case shareUID = "share_uid"
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case totalEpisode = "total_episode"
    case customWords = "custom_words"
  }
}
