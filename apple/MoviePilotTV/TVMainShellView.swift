import MoviePilotCore
import SwiftUI

/// TV 端主导航外壳：原生 Apple TV 悬浮光学 Liquid Glass 顶栏（5 主页签：片库 / 发现 / 订阅 / 日历 / 音乐）+ 动态全屏路由。
struct TVMainShellView: View {
  /// 电视主导航优先呈现片库；无任何可见媒体服务器时自动隐藏片库并回退至发现。
  enum Tab: String, CaseIterable, Identifiable {
    case library = "片库"
    case discover = "发现"
    case subscribe = "订阅"
    case calendar = "日历"
    case music = "音乐"
    case search = "搜索"
    case settings = "设置"

    var id: String { rawValue }

    /// 本地化后的页签展示文案（保持 `rawValue` 稳定以兼容深链与单测）。
    var localizedTitle: String { L10n.text(rawValue) }

    /// 本地与外部媒体库共享片库入口，无可用服务时隐藏片库。
    static func primaryTabs(hasMediaServer: Bool) -> [Tab] {
      let tabs: [Tab] = [.library, .discover, .subscribe, .calendar, .music]
      return tabs.filter { $0 != .library || hasMediaServer }
    }

    /// 默认落地页：有可用媒体服务器时直达片库，否则回退至发现。
    static func defaultTab(hasMediaServer: Bool) -> Tab {
      hasMediaServer ? .library : .discover
    }
  }

  @Environment(\.scenePhase) private var scenePhase
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore
  @ObservedObject private var musicPlayer = TVMusicPlayerController.shared

  @State private var selectedTab: Tab = .library
  @State private var visitedTabs: Set<Tab> = [.library]
  @State private var visibleServers: Set<String> = []
  @State private var hasCheckedMediaServers: Bool = false
  @State private var subscribeInitialTab: TVSubscribeView.Tab = .all
  @State private var subscribeAutoOpenSheet: Bool = false
  @State private var isSubscribeOverlayPresented: Bool = false
  @State private var isLibrarySubViewPresented: Bool = false
  @State private var pendingLibrarySubRoute: TVLibrarySubRoute?
  @State private var detailStack: [TVMediaCard] = []
  @State private var activePlaybackRequest: TVPlaybackRequest?

  private var showsLibraryTab: Bool {
    !hasCheckedMediaServers || !visibleServers.isEmpty
  }

  private var hidesFloatingTopBar: Bool {
    isSubscribeOverlayPresented || (selectedTab == .library && isLibrarySubViewPresented)
  }

  /// 详情页退回时清空已有栈。
  private var isShowingDetailCover: Binding<Bool> {
    Binding(
      get: { !detailStack.isEmpty },
      set: { if !$0 { detailStack.removeAll() } }
    )
  }

  var body: some View {
    ZStack(alignment: .top) {
      TVAmbientBackground()

      // 页面内容区（已访问标签保活于 ZStack，切换标签或退出详情不销毁重拉；隐藏标签禁用交互与焦点）
      ZStack {
        if visitedTabs.contains(.library) && showsLibraryTab {
          TVLibraryView(
            pendingSubRoute: $pendingLibrarySubRoute,
            isSubViewPresented: $isLibrarySubViewPresented,
            onOpenDetail: { detailStack = [$0] },
            onPlayItem: { activePlaybackRequest = $0 }
          )
          .opacity(selectedTab == .library ? 1 : 0)
          .allowsHitTesting(selectedTab == .library)
          .disabled(selectedTab != .library)
          .accessibilityHidden(selectedTab != .library)
          .zIndex(selectedTab == .library ? 1 : 0)
        }
        if visitedTabs.contains(.discover) {
          TVHomeView(
            onOpenDetail: { detailStack = [$0] },
            onOpenMusicTab: {
              visitedTabs.insert(.music)
              selectedTab = .music
            }
          )
          .opacity(selectedTab == .discover ? 1 : 0)
          .allowsHitTesting(selectedTab == .discover)
          .disabled(selectedTab != .discover)
          .accessibilityHidden(selectedTab != .discover)
          .zIndex(selectedTab == .discover ? 1 : 0)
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
      .zIndex(hidesFloatingTopBar ? 25 : 0)

      // 悬浮 Apple TV Liquid Glass 顶栏 + 顶部渐变遮罩（防止滚动时下方海报标题与面部穿透干扰可读性）
      if !hidesFloatingTopBar {
        ZStack(alignment: .top) {
          LinearGradient(
            stops: [
              .init(color: prefs.primaryCanvasColor.opacity(0.92), location: 0.0),
              .init(color: prefs.primaryCanvasColor.opacity(0.68), location: 0.45),
              .init(color: prefs.primaryCanvasColor.opacity(0.24), location: 0.78),
              .init(color: .clear, location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: 156)
          .ignoresSafeArea(edges: .top)
          .allowsHitTesting(false)

          floatingTopBar
            .padding(.top, 28)
            .padding(.horizontal, 84)
            .focusSection()
        }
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
          onPlayMusic: { tracks, idx in
            guard tracks.indices.contains(idx) else { return }
            detailStack.removeAll()
            Task {
              try? await Task.sleep(for: .milliseconds(120))
              musicPlayer.play(track: tracks[idx], in: tracks, index: idx)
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
      TVPlaybackPrewarmStore.shared.clearAll()
      TVSearchSuggestionIndex.shared.clearAll()
      hasCheckedMediaServers = false
      visibleServers = []
      isLibrarySubViewPresented = false
      pendingLibrarySubRoute = nil
      visitedTabs = [.library]
      selectedTab = .library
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

  /// 从服务端读取当前成员可见的媒体服务器清单，无可用服务时自动隐藏片库并回退至发现页。
  private func refreshMediaServers() async {
    guard let account = session.activeAccount?.id, let api = TVMediaAPI.current() else { return }
    guard let clients = try? await api.fetchMediaServerClients(),
      !Task.isCancelled, session.activeAccount?.id == account
    else { return }
    visibleServers = Set(clients.map(\.name).filter { !$0.isEmpty })
    hasCheckedMediaServers = true
    if let firstServer = clients.first?.name, !firstServer.isEmpty {
      TVTopShelfStore.syncSharedCredentials(
        serverURL: session.activeAccount?.serverURL,
        mediaServerName: firstServer,
        token: session.activeToken
      )
    }
    if visibleServers.isEmpty && selectedTab == .library {
      isLibrarySubViewPresented = false
      pendingLibrarySubRoute = nil
      visitedTabs.insert(.discover)
      selectedTab = .discover
    }
  }

  private var floatingTopBar: some View {
    HStack(spacing: 20) {
      HStack(spacing: 12) {
        TVBrandLogoMark(size: 32)
        Text("MoviePilot")
          .font(.system(size: 22, weight: .bold))
          .foregroundStyle(.white)
          .shadow(color: .black.opacity(0.42), radius: 8, y: 2)
      }

      Spacer()

      // 中央精简 5 Tab Liquid Glass 导航胶囊（片库 / 发现 / 订阅 / 日历 / 音乐）
      HStack(spacing: 4) {
        ForEach(Tab.primaryTabs(hasMediaServer: showsLibraryTab)) { tab in
          Button(tab.localizedTitle) {
            subscribeAutoOpenSheet = false
            selectedTab = tab
          }
          .buttonStyle(
            TVTabItemButtonStyle(
              isSelected: selectedTab == tab,
              horizontalPadding: 24,
              verticalPadding: 10
            )
          )
        }
      }
      .padding(6)
      .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.24, shadowOpacity: 0.38)

      Spacer()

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
        .accessibilityLabel(L10n.text("搜索"))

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
        .accessibilityLabel(L10n.text("设置"))

        Button {
          session.openProfileSwitcher()
        } label: {
          HStack(spacing: 8) {
            Text(session.activeAccount?.initials ?? "M")
              .font(.system(size: 14, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: 28, height: 28)
              .background(Circle().fill(prefs.accentColor))
            Text(session.activeAccount?.displayName ?? L10n.text("账号"))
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

  /// 将电视端深链和调试入口映射到当前可用页面与片库二级视图。
  private func applyRoute(name: String) {
    detailStack.removeAll()
    activePlaybackRequest = nil
    musicPlayer.dismissPlayer()
    subscribeAutoOpenSheet = false
    if session.isShowingProfileSwitcher { session.closeProfileSwitcher() }
    switch name {
    case "discover", "发现":
      isLibrarySubViewPresented = false
      selectedTab = .discover
    case "home":
      Task {
        await refreshMediaServers()
        isLibrarySubViewPresented = false
        selectedTab = Tab.defaultTab(hasMediaServer: !visibleServers.isEmpty)
      }
    case "library", "片库":
      Task {
        await refreshMediaServers()
        isLibrarySubViewPresented = false
        selectedTab = visibleServers.isEmpty ? .discover : .library
      }
    case "library-browser":
      Task {
        await refreshMediaServers()
        if !visibleServers.isEmpty {
          visitedTabs.insert(.library)
          selectedTab = .library
          pendingLibrarySubRoute = .browser(nil)
        } else {
          selectedTab = .discover
        }
      }
    case "collections":
      Task {
        await refreshMediaServers()
        if !visibleServers.isEmpty {
          visitedTabs.insert(.library)
          selectedTab = .library
          pendingLibrarySubRoute = .collections
        } else {
          selectedTab = .discover
        }
      }
    case "favorites":
      Task {
        await refreshMediaServers()
        if !visibleServers.isEmpty {
          visitedTabs.insert(.library)
          selectedTab = .library
          pendingLibrarySubRoute = .favorites
        } else {
          selectedTab = .discover
        }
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
