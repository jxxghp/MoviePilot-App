import SwiftUI

/// TV 端主导航外壳：Liquid Glass 悬浮顶栏（首页 / 媒体库 / 订阅 / 日历 / 合集 / 音乐 + 搜索 / 设置 / 账号头像）。
struct TVMainShellView: View {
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
    static let primaryTabs: [Tab] = [.home, .library, .subscribe, .calendar, .collections, .music]
  }

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore
  @ObservedObject private var musicPlayer = TVMusicPlayerController.shared

  @State private var selectedTab: Tab = .home
  @State private var subscribeInitialTab: TVSubscribeView.Tab = .all
  @State private var pendingLibrary: TVMediaLibrary?
  @State private var activeDetailCard: TVMediaCard?
  @State private var activePlaybackRequest: TVPlaybackRequest?

  var body: some View {
    ZStack(alignment: .top) {
      TVAmbientBackground()

      // 页面内容区
      Group {
        switch selectedTab {
        case .home:
          TVHomeView(
            onOpenDetail: { activeDetailCard = $0 },
            onPlayItem: { activePlaybackRequest = $0 },
            onOpenLibrary: { lib in
              pendingLibrary = lib
              selectedTab = .library
            }
          )
        case .library:
          TVLibraryView(
            initialLibrary: pendingLibrary,
            onOpenDetail: { activeDetailCard = $0 }
          )
        case .subscribe:
          TVSubscribeView(
            initialTab: subscribeInitialTab,
            onOpenDetail: { activeDetailCard = $0 }
          )
        case .calendar:
          TVCalendarView(onOpenDetail: { activeDetailCard = $0 })
        case .collections:
          TVCollectionsView(onOpenDetail: { activeDetailCard = $0 })
        case .music:
          TVMusicView()
        case .search:
          TVSearchView(onOpenDetail: { activeDetailCard = $0 })
        case .settings:
          TVSettingsView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      // 悬浮 Liquid Glass 顶栏
      floatingTopBar
        .padding(.top, 36)
        .padding(.horizontal, 80)
    }
    .fullScreenCover(item: $activeDetailCard) { card in
      TVMediaDetailView(
        card: card,
        onPlayItem: { req in
          activeDetailCard = nil
          Task {
            try? await Task.sleep(for: .milliseconds(120))
            activePlaybackRequest = req
          }
        },
        onOpenDetail: { next in
          activeDetailCard = next
        }
      )
      .environmentObject(session)
      .environmentObject(prefs)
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
    .task {
      if let rawTab = ProcessInfo.processInfo.environment["MP_TV_INITIAL_TAB"], !rawTab.isEmpty {
        applyRoute(name: rawTab)
      }
    }
  }

  private var floatingTopBar: some View {
    HStack(spacing: 16) {
      // 品牌胶囊
      HStack(spacing: 12) {
        TVBrandLogoMark(size: 34)
        Text("MoviePilot")
          .font(.system(size: 22, weight: .bold))
          .foregroundStyle(.white)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 10)
      .tvGlassCard(cornerRadius: 999, opacity: 0.16)

      Spacer()

      // 主导航胶囊组
      HStack(spacing: 6) {
        ForEach(Tab.primaryTabs) { tab in
          Button(tab.rawValue) {
            selectedTab = tab
          }
          .buttonStyle(
            TVPillButtonStyle(
              variant: selectedTab == tab ? .selected : .glass,
              horizontalPadding: 22,
              verticalPadding: 10
            )
          )
          .overlay {
            if selectedTab == tab {
              Capsule()
                .strokeBorder(prefs.accentColor.opacity(0.92), lineWidth: 2.5)
            }
          }
        }
      }
      .padding(6)
      .tvGlassCard(cornerRadius: 999, opacity: 0.14)

      Spacer()

      // 右侧快捷工具：搜索 / 设置 / 账号头像
      HStack(spacing: 10) {
        Button {
          selectedTab = .search
        } label: {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 20, weight: .semibold))
        }
        .buttonStyle(
          TVPillButtonStyle(
            variant: selectedTab == .search ? .selected : .glass,
            horizontalPadding: 18,
            verticalPadding: 12
          )
        )

        Button {
          selectedTab = .settings
        } label: {
          Image(systemName: "gearshape.fill")
            .font(.system(size: 20, weight: .semibold))
        }
        .buttonStyle(
          TVPillButtonStyle(
            variant: selectedTab == .settings ? .selected : .glass,
            horizontalPadding: 18,
            verticalPadding: 12
          )
        )

        Button {
          session.openProfileSwitcher()
        } label: {
          HStack(spacing: 8) {
            Text(session.activeAccount?.initials ?? "M")
              .font(.system(size: 16, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: 30, height: 30)
              .background(Circle().fill(prefs.accentColor))
            Text(session.activeAccount?.displayName ?? "账号")
              .font(.system(size: 18, weight: .semibold))
              .lineLimit(1)
          }
        }
        .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 16, verticalPadding: 9))
      }
    }
  }

  /// 支持 Top Shelf 唤起的 `moviepilottv://play` 与 `moviepilottv://detail` 深链。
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

  private func applyRoute(name: String) {
      activeDetailCard = nil
      activePlaybackRequest = nil
      musicPlayer.dismissPlayer()
      if session.isShowingProfileSwitcher { session.closeProfileSwitcher() }
      switch name {
      case "home": selectedTab = .home
      case "library": selectedTab = .library
      case "subscribe":
        subscribeInitialTab = .all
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
          activeDetailCard = first
        }
      case "music-player":
        let demo = TVMusicTrack(
          id: "preview",
          title: "夜航星（Lyrics Preview）",
          artist: "MoviePilot 音乐厅",
          album: "TV 全屏歌词预览",
          coverURL: nil,
          durationSec: 256,
          streamServer: nil,
          isPlayable: false
        )
        musicPlayer.play(track: demo, in: [demo], index: 0)
      case "play-first":
        Task {
          guard let api = TVMediaAPI.current(),
            let srv = try? await api.fetchMediaServerClients().first?.name,
            let list = try? await api.fetchPlaying(server: srv),
            let first = list.first(where: { $0.isDirectlyPlayable }),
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
