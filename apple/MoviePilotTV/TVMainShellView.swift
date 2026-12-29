import SwiftUI

/// TV 端主导航外壳：原生 Apple TV 悬浮光学 Liquid Glass 顶栏（无嵌套内框）+ 动态全屏路由。
struct TVMainShellView: View {
  /// 电视主导航按当前成员可见的媒体服务展示媒体库。
  enum Tab: String, CaseIterable, Identifiable {
    case home = "首页"
    case library = "媒体库"
    case subscribe = "订阅"
    case calendar = "日历"
    case collections = "合集"
    case music = "音乐"
    case search = "搜索"
    case settings = "设置"

    var id: String { rawValue }

    /// 本地与外部媒体库使用同一个入口，无任何可见服务时隐藏。
    static func primaryTabs(hasMediaServer: Bool) -> [Tab] {
      let tabs: [Tab] = [.home, .library, .subscribe, .calendar, .collections, .music]
      return tabs.filter { $0 != .library || hasMediaServer }
    }
  }

  @Environment(\.scenePhase) private var scenePhase
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore
  @ObservedObject private var musicPlayer = TVMusicPlayerController.shared

  @State private var selectedTab: Tab = .home
  @State private var visitedTabs: Set<Tab> = [.home]
  @State private var visibleServers: Set<String> = []
  @State private var subscribeInitialTab: TVSubscribeView.Tab = .all
  @State private var subscribeAutoOpenSheet: Bool = false
  @State private var isSubscribeOverlayPresented: Bool = false
  @State private var pendingLibrary: TVMediaLibrary?
  @State private var detailStack: [TVMediaCard] = []
  @State private var activePlaybackRequest: TVPlaybackRequest?

  /// 详情页退回时清空已有栈。
  private var isShowingDetailCover: Binding<Bool> {
    Binding(
      get: { !detailStack.isEmpty },
      set: { if !$0 { detailStack.removeAll() } }
    )
  }

  /// 按当前账号的授权结果组装页面和遥控器导航。
  var body: some View {
    ZStack(alignment: .top) {
      TVAmbientBackground()

      // 页面内容区（保留已访问标签存活于 ZStack 中，避免切换标签或退出详情页时销毁重拉；隐藏标签禁用交互与焦点）
      ZStack {
        if visitedTabs.contains(.home) {
          TVHomeView(
            onOpenDetail: { detailStack = [$0] },
            onPlayItem: { activePlaybackRequest = $0 },
            onOpenLibrary: { lib in
              guard !visibleServers.isEmpty else { return }
              if let server = lib?.server, !visibleServers.contains(server) { return }
              pendingLibrary = lib
              visitedTabs.insert(.library)
              selectedTab = .library
            }
          )
          .opacity(selectedTab == .home ? 1 : 0)
          .allowsHitTesting(selectedTab == .home)
          .disabled(selectedTab != .home)
          .accessibilityHidden(selectedTab != .home)
          .zIndex(selectedTab == .home ? 1 : 0)
        }
        if visitedTabs.contains(.library) {
          TVLibraryView(
            initialLibrary: pendingLibrary,
            onOpenDetail: { detailStack = [$0] }
          )
          .opacity(selectedTab == .library ? 1 : 0)
          .allowsHitTesting(selectedTab == .library)
          .disabled(selectedTab != .library)
          .accessibilityHidden(selectedTab != .library)
          .zIndex(selectedTab == .library ? 1 : 0)
        }
        if visitedTabs.contains(.subscribe) {
          TVSubscribeView(
            initialTab: subscribeInitialTab,
            autoOpenFirstSheet: subscribeAutoOpenSheet,
            isOverlayPresented: $isSubscribeOverlayPresented,
            onOpenDetail: { detailStack = [$0] }
          )
          .opacity(selectedTab == .subscribe ? 1 : 0)
          .allowsHitTesting(selectedTab == .subscribe)
          .disabled(selectedTab != .subscribe)
          .accessibilityHidden(selectedTab != .subscribe)
          .zIndex(selectedTab == .subscribe ? 1 : 0)
        }
        if visitedTabs.contains(.calendar) {
          TVCalendarView(onOpenDetail: { detailStack = [$0] })
            .opacity(selectedTab == .calendar ? 1 : 0)
            .allowsHitTesting(selectedTab == .calendar)
            .disabled(selectedTab != .calendar)
            .accessibilityHidden(selectedTab != .calendar)
            .zIndex(selectedTab == .calendar ? 1 : 0)
        }
        if visitedTabs.contains(.collections) {
          TVCollectionsView(onOpenDetail: { detailStack = [$0] })
            .opacity(selectedTab == .collections ? 1 : 0)
            .allowsHitTesting(selectedTab == .collections)
            .disabled(selectedTab != .collections)
            .accessibilityHidden(selectedTab != .collections)
            .zIndex(selectedTab == .collections ? 1 : 0)
        }
        if visitedTabs.contains(.music) {
          TVMusicView()
            .opacity(selectedTab == .music ? 1 : 0)
            .allowsHitTesting(selectedTab == .music)
            .disabled(selectedTab != .music)
            .accessibilityHidden(selectedTab != .music)
            .zIndex(selectedTab == .music ? 1 : 0)
        }
        if visitedTabs.contains(.search) {
          TVSearchView(onOpenDetail: { detailStack = [$0] })
            .opacity(selectedTab == .search ? 1 : 0)
            .allowsHitTesting(selectedTab == .search)
            .disabled(selectedTab != .search)
            .accessibilityHidden(selectedTab != .search)
            .zIndex(selectedTab == .search ? 1 : 0)
        }
        if visitedTabs.contains(.settings) {
          TVSettingsView()
            .opacity(selectedTab == .settings ? 1 : 0)
            .allowsHitTesting(selectedTab == .settings)
            .disabled(selectedTab != .settings)
            .accessibilityHidden(selectedTab != .settings)
            .zIndex(selectedTab == .settings ? 1 : 0)
        }
      }
      .id(session.activeAccount?.id)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .focusSection()
      .zIndex(isSubscribeOverlayPresented ? 25 : 0)

      // 悬浮 Apple TV Liquid Glass 顶栏（订阅操作浮层弹出时锁定顶栏焦点，彻底杜绝聚焦泄漏）
      if !isSubscribeOverlayPresented {
        floatingTopBar
          .padding(.top, 14)
          .padding(.horizontal, 84)
          .focusSection()
          .zIndex(10)
      }
    }
    .fullScreenCover(isPresented: isShowingDetailCover) {
      if let topCard = detailStack.last {
        TVMediaDetailView(
          card: topCard,
          canPopBack: detailStack.count > 1,
          onPopBack: {
            if detailStack.count > 1 {
              detailStack.removeLast()
            } else {
              detailStack.removeAll()
            }
          },
          onPlayItem: { req in
            detailStack.removeAll()
            Task {
              try? await Task.sleep(for: .milliseconds(120))
              activePlaybackRequest = req
            }
          },
          onOpenDetail: { next in
            if let existingIdx = detailStack.lastIndex(where: { $0.id == next.id }) {
              detailStack = Array(detailStack.prefix(existingIdx + 1))
            } else {
              detailStack.append(next)
            }
          }
        )
        .id(topCard.id)
        .environmentObject(session)
        .environmentObject(prefs)
      }
    }
    .fullScreenCover(item: $activePlaybackRequest) { req in
      TVPlayerView(request: req) {
        activePlaybackRequest = nil
      }
      .environmentObject(session)
      .environmentObject(prefs)
    }
    .fullScreenCover(isPresented: $musicPlayer.isPresented) {
      TVFullScreenMusicPlayerView()
        .environmentObject(session)
        .environmentObject(prefs)
    }
    .onOpenURL { url in
      handleDeepLink(url)
    }
    .onChange(of: selectedTab) { _, next in
      visitedTabs.insert(next)
    }
    .onChange(of: session.activeAccount?.id) { _, _ in
      visitedTabs = [.home]
      selectedTab = .home
      pendingLibrary = nil
    }
    .task(id: scenePhase) {
      if scenePhase == .active {
        async let _ = session.ensureImageSettingsLoaded()
        async let _ = session.ensureResourceCookieLoaded()
        await refreshMediaServers()
      }
    }
    .task {
      if let rawTab = ProcessInfo.processInfo.environment["MP_TV_INITIAL_TAB"], !rawTab.isEmpty {
        applyRoute(name: rawTab)
      }
    }
  }

  /// 只从服务清单读取当前账号可见的入口。服务撤销时放弃已失效的分库选择。
  private func refreshMediaServers() async {
    guard let account = session.activeAccount?.id, let api = TVMediaAPI.current() else { return }
    guard let clients = try? await api.fetchMediaServerClients(),
      !Task.isCancelled, session.activeAccount?.id == account
    else { return }
    visibleServers = Set(clients.map(\.name).filter { !$0.isEmpty })
    if let server = pendingLibrary?.server, !visibleServers.contains(server) {
      pendingLibrary = nil
    }
    if visibleServers.isEmpty && selectedTab == .library { selectedTab = .home }
  }

  /// 保留原生悬浮导航样式，只过滤无可用服务的媒体库标签。
  private var floatingTopBar: some View {
    HStack(spacing: 20) {
      // 左侧极简品牌标识（无多余底框，自然悬浮于画面左上）
      HStack(spacing: 12) {
        TVBrandLogoMark(size: 32)
        Text("MoviePilot")
          .font(.system(size: 22, weight: .bold))
          .foregroundStyle(.white)
          .shadow(color: .black.opacity(0.42), radius: 8, y: 2)
      }

      Spacer()

      // 中央单一 Liquid Glass 导航胶囊（内部标签完全无边框）
      HStack(spacing: 4) {
        ForEach(Tab.primaryTabs(hasMediaServer: !visibleServers.isEmpty)) { tab in
          Button(tab.rawValue) {
            subscribeAutoOpenSheet = false
            selectedTab = tab
          }
          .buttonStyle(
            TVTabItemButtonStyle(
              isSelected: selectedTab == tab,
              horizontalPadding: 22,
              verticalPadding: 10
            )
          )
        }
      }
      .padding(6)
      .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.24, shadowOpacity: 0.38)

      Spacer()

      // 右侧一体化 Liquid Glass 工具胶囊（搜索 / 设置 / 账号）
      HStack(spacing: 4) {
        Button {
          selectedTab = .search
        } label: {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 19, weight: .semibold))
        }
        .buttonStyle(
          TVTabItemButtonStyle(
            isSelected: selectedTab == .search,
            horizontalPadding: 16,
            verticalPadding: 10
          )
        )

        Button {
          selectedTab = .settings
        } label: {
          Image(systemName: "gearshape.fill")
            .font(.system(size: 19, weight: .semibold))
        }
        .buttonStyle(
          TVTabItemButtonStyle(
            isSelected: selectedTab == .settings,
            horizontalPadding: 16,
            verticalPadding: 10
          )
        )

        Button {
          session.openProfileSwitcher()
        } label: {
          HStack(spacing: 8) {
            Text(session.activeAccount?.initials ?? "M")
              .font(.system(size: 14, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: 28, height: 28)
              .background(Circle().fill(prefs.accentColor))
            Text(session.activeAccount?.displayName ?? "账号")
              .font(.system(size: 18, weight: .semibold))
              .lineLimit(1)
          }
        }
        .buttonStyle(
          TVTabItemButtonStyle(
            isSelected: false,
            horizontalPadding: 14,
            verticalPadding: 7
          )
        )
      }
      .padding(6)
      .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.24, shadowOpacity: 0.38)
    }
  }

  /// 支持 Top Shelf 唤起的 `moviepilottv://play` 与 `moviepilottv://tab` 深链。
  private func handleDeepLink(_ url: URL) {
    guard url.scheme == "moviepilottv",
      let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return }
    let query = Dictionary(
      uniqueKeysWithValues: (comps.queryItems ?? []).compactMap { item in
        item.value.map { (item.name, $0) }
      }
    )
    if url.host == "play", let itemID = query["itemid"] {
      activePlaybackRequest = TVPlaybackRequest(
        itemID: itemID,
        server: query["server"],
        title: query["title"] ?? "正在播放",
        subtitle: nil,
        artworkURL: nil,
        queue: [
          TVPlaybackQueueItem(
            id: itemID, itemID: itemID, server: query["server"],
            title: query["title"] ?? "正在播放", subtitle: nil, artworkURL: nil)
        ],
        currentIndex: 0,
        startPositionMs: 0
      )
    } else if url.host == "tab", let name = query["name"] {
      applyRoute(name: name)
    }
  }

  /// 将电视端链接和调试入口映射到成员可用的页面。
  private func applyRoute(name: String) {
    detailStack.removeAll()
    activePlaybackRequest = nil
    musicPlayer.dismissPlayer()
    subscribeAutoOpenSheet = false
    if session.isShowingProfileSwitcher { session.closeProfileSwitcher() }
    switch name {
    case "home": selectedTab = .home
    case "library":
      Task {
        await refreshMediaServers()
        selectedTab = visibleServers.isEmpty ? .home : .library
      }
    case "subscribe":
      subscribeInitialTab = .all
      selectedTab = .subscribe
    case "subscribe-sheet":
      subscribeInitialTab = .all
      subscribeAutoOpenSheet = true
      selectedTab = .subscribe
    case "subscribe-add":
      subscribeInitialTab = .discover
      selectedTab = .subscribe
    case "calendar": selectedTab = .calendar
    case "collections": selectedTab = .collections
    case "music": selectedTab = .music
    case "search": selectedTab = .search
    case "settings": selectedTab = .settings
    case "profile": session.openProfileSwitcher()
    case "detail-first":
      Task {
        guard let api = TVMediaAPI.current(),
          let srv = try? await api.fetchMediaServerClients().first?.name,
          let first = try? await api.fetchLatest(server: srv).first
        else { return }
        detailStack = [first]
      }
    case "detail-season":
      Task {
        guard let api = TVMediaAPI.current(),
          let srv = try? await api.fetchMediaServerClients().first?.name,
          let series = try? await api.fetchLatest(server: srv).first,
          case .mediaServer(let s, let seriesID) = series.source,
          let seasons = try? await api.fetchSeasons(server: s ?? srv, itemID: seriesID),
          let firstSeason = seasons.first(where: { ($0.seasonNumber ?? 0) >= 1 }) ?? seasons.first
        else { return }
        let seasonCard = TVMediaCard(
          id: "ms:\(firstSeason.server ?? s ?? srv):\(firstSeason.itemId)",
          title: firstSeason.title,
          subtitle: firstSeason.childCount.map { "共 \($0) 集" },
          overview: firstSeason.overview,
          year: firstSeason.yearText ?? series.year,
          rating: firstSeason.rating ?? series.rating,
          posterURL: firstSeason.poster ?? series.posterURL,
          backdropURL: firstSeason.backdrop ?? series.backdropURL ?? firstSeason.poster,
          itemType: "Season",
          progressPercent: firstSeason.playedPercentage,
          isPlayed: firstSeason.played ?? false,
          isFavorite: firstSeason.favorite ?? false,
          isInLibrary: true,
          source: .mediaServer(server: firstSeason.server ?? s ?? srv, itemID: firstSeason.itemId),
          tmdbID: series.tmdbID,
          seasonNumber: firstSeason.seasonNumber,
          episodeNumber: nil,
          seriesName: series.title
        )
        detailStack = [series, seasonCard]
      }
    case "music-player":
      Task {
        var cover: String? = nil
        var title = "夜航星（Lyrics Preview）"
        var artist = "MoviePilot 音乐厅"
        var album = "精选无损专辑"
        if let api = TVMediaAPI.current(),
          let albums = try? await api.fetchMusicExplore(feed: "douban"),
          let first = albums.first
        {
          cover = first.coverURL
          title = first.title
          artist = first.artist
          album = first.year.map { "\($0) · 豆瓣音乐" } ?? album
        }
        let demo = TVMusicTrack(
          id: "preview",
          title: title,
          artist: artist,
          album: album,
          coverURL: cover,
          durationSec: 256,
          streamServer: nil,
          isPlayable: false
        )
        musicPlayer.play(track: demo, in: [demo], index: 0)
      }
    case "play-first":
      Task {
        guard let api = TVMediaAPI.current(),
          let srv = try? await api.fetchMediaServerClients().first?.name,
          let list = try? await api.fetchPlaying(server: srv),
          let first = list.first,
          case .mediaServer(let s, let id) = first.source
        else { return }
        activePlaybackRequest = TVPlaybackRequest(
          itemID: id, server: s, title: first.title, subtitle: first.subtitle,
          artworkURL: first.backdropURL ?? first.posterURL,
          queue: [
            TVPlaybackQueueItem(
              id: first.id, itemID: id, server: s, title: first.title,
              subtitle: first.subtitle, artworkURL: first.backdropURL ?? first.posterURL)
          ],
          currentIndex: 0, startPositionMs: 0
        )
      }
    default:
      if let tab = Tab.allCases.first(where: { "\($0)" == name }) {
        selectedTab = tab
      }
    }
  }
}
