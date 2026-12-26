import SwiftUI

/// TV 影院首页：全幅 Hero 轮播 + 继续观看 + 我的媒体库 + 最近入库 + 我的收藏 + 热门可订阅。
struct TVHomeView: View {
  let onOpenDetail: (TVMediaCard) -> Void
  let onPlayItem: (TVPlaybackRequest) -> Void
  let onOpenLibrary: (TVMediaLibrary?) -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var activeServer: String = ""
  @State private var libraries: [TVMediaLibrary] = []
  @State private var continueWatching: [TVMediaCard] = []
  @State private var latest: [TVMediaCard] = []
  @State private var favorites: [TVMediaCard] = []
  @State private var discoverHot: [TVMediaCard] = []
  @State private var heroIndex: Int = 0
  @State private var isLoading = true
  @State private var errorMessage: String?

  private var heroItems: [TVMediaCard] {
    let pool = latest.isEmpty ? discoverHot : latest
    return Array(pool.prefix(5))
  }

  private var currentHero: TVMediaCard? {
    guard !heroItems.isEmpty else { return nil }
    return heroItems[min(heroIndex, heroItems.count - 1)]
  }

  var body: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 46) {
        if let hero = currentHero {
          heroBanner(hero)
        } else if isLoading {
          skeletonHero
        } else if let errorMessage {
          TVEmptyStateView(
            icon: "wifi.exclamationmark",
            title: "未能加载首页内容",
            message: errorMessage,
            actionTitle: "重试"
          ) {
            Task { await loadData() }
          }
          .padding(.top, 140)
        }

        if !continueWatching.isEmpty {
          VStack(alignment: .leading, spacing: 18) {
            TVSectionHeader(title: "继续观看", trailingText: "按播放进度同步")
            ScrollView(.horizontal, showsIndicators: false) {
              LazyHStack(spacing: 28) {
                ForEach(continueWatching) { card in
                  TVWideCardView(
                    title: card.title,
                    subtitle: card.subtitle ?? card.year,
                    imageURL: card.backdropURL ?? card.posterURL,
                    badgeText: card.progressPercent.map { "看到 \(Int($0.rounded()))%" },
                    progressPercent: card.progressPercent,
                    width: 420
                  ) {
                    if card.isDirectlyPlayable, case .mediaServer(let srv, let id) = card.source {
                      onPlayItem(
                        TVPlaybackRequest(
                          itemID: id,
                          server: srv,
                          title: card.title,
                          subtitle: card.subtitle,
                          artworkURL: card.backdropURL ?? card.posterURL,
                          queue: [
                            TVPlaybackQueueItem(
                              id: card.id, itemID: id, server: srv, title: card.title,
                              subtitle: card.subtitle, artworkURL: card.backdropURL ?? card.posterURL)
                          ],
                          currentIndex: 0,
                          startPositionMs: 0
                        )
                      )
                    } else {
                      onOpenDetail(card)
                    }
                  }
                }
              }
              .padding(.horizontal, 80)
              .padding(.vertical, 16)
            }
          }
        }

        if !libraries.isEmpty {
          VStack(alignment: .leading, spacing: 18) {
            TVSectionHeader(title: "我的媒体库", trailingText: activeServer)
            ScrollView(.horizontal, showsIndicators: false) {
              LazyHStack(spacing: 24) {
                ForEach(Array(libraries.enumerated()), id: \.element.id) { idx, lib in
                  libraryShortcutCard(lib, index: idx)
                }
              }
              .padding(.horizontal, 80)
              .padding(.vertical, 14)
            }
          }
        }

        if !latest.isEmpty {
          posterRail(title: "最近入库", trailing: "\(TVFormatters.count(latest.count)) 部", cards: latest)
        }

        if !favorites.isEmpty {
          posterRail(title: "我的收藏", trailing: "\(TVFormatters.count(favorites.count)) 项", cards: favorites)
        }

        if !discoverHot.isEmpty {
          posterRail(title: "热门可订阅", trailing: "TMDB 榜单", cards: discoverHot)
        }
      }
      .padding(.bottom, 96)
    }
    .ignoresSafeArea(edges: .top)
    .task(id: session.activeAccount?.id) {
      await loadData()
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotPlaybackDidStop)) { _ in
      Task { await loadData() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotFavoritesDidChange)) { _ in
      Task { await loadData() }
    }
  }

  private func heroBanner(_ card: TVMediaCard) -> some View {
    ZStack(alignment: .bottomLeading) {
      TVRemoteImage(
        url: TVMediaAPI.imageURL(raw: card.backdropURL ?? card.posterURL, maxWidth: 1600),
        authToken: session.activeToken,
        instanceOrigin: session.activeOrigin,
        fallbackIcon: "sparkles.tv"
      )
      .frame(maxWidth: .infinity)
      .frame(height: 670)
      .clipped()

      // 顶部与底部双层可读性保护渐变（遵守 aesthetic-optimization-spec.md T13）
      LinearGradient(
        colors: [Color.black.opacity(0.62), .clear],
        startPoint: .top,
        endPoint: UnitPoint(x: 0.5, y: 0.28)
      )
      LinearGradient(
        stops: [
          .init(color: .clear, location: 0.18),
          .init(color: prefs.primaryCanvasColor.opacity(0.62), location: 0.58),
          .init(color: prefs.primaryCanvasColor, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      LinearGradient(
        colors: [prefs.primaryCanvasColor.opacity(0.88), .clear],
        startPoint: .leading,
        endPoint: UnitPoint(x: 0.62, y: 0.5)
      )

      HStack(alignment: .bottom) {
        VStack(alignment: .leading, spacing: 18) {
          HStack(spacing: 12) {
            if let score = TVFormatters.rating(card.rating) {
              TVBadge(text: "★ \(score)", tone: .warning)
            }
            if let type = card.itemType, !type.isEmpty {
              TVBadge(text: type, tone: .info)
            }
            if card.isInLibrary {
              TVBadge(text: "已入库", systemImage: "checkmark", tone: .success)
            } else {
              TVBadge(text: "可订阅", tone: .neutral)
            }
          }

          Text(card.title)
            .font(.system(size: 62, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .shadow(color: .black.opacity(0.5), radius: 14, y: 4)

          let meta = [card.year, card.subtitle].compactMap { v -> String? in
            guard let v = v?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else {
              return nil
            }
            return v
          }.joined(separator: " · ")
          if !meta.isEmpty {
            Text(meta)
              .font(.system(size: 24, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.82))
          }

          if let overview = card.overview, !overview.isEmpty {
            Text(overview)
              .font(.system(size: 21))
              .foregroundStyle(Color.white.opacity(0.76))
              .lineLimit(2)
              .frame(maxWidth: 820, alignment: .leading)
          }

          HStack(spacing: 18) {
            Button {
              if card.isDirectlyPlayable, case .mediaServer(let srv, let id) = card.source {
                onPlayItem(
                  TVPlaybackRequest(
                    itemID: id, server: srv, title: card.title, subtitle: card.subtitle,
                    artworkURL: card.backdropURL ?? card.posterURL,
                    queue: [
                      TVPlaybackQueueItem(
                        id: card.id, itemID: id, server: srv, title: card.title,
                        subtitle: card.subtitle, artworkURL: card.backdropURL ?? card.posterURL)
                    ],
                    currentIndex: 0, startPositionMs: 0
                  )
                )
              } else {
                onOpenDetail(card)
              }
            } label: {
              Label(card.isDirectlyPlayable ? "立即播放" : "查看详情", systemImage: card.isDirectlyPlayable ? "play.fill" : "info.circle")
            }
            .buttonStyle(TVPillButtonStyle(variant: .primary))

            if card.isDirectlyPlayable {
              Button {
                onOpenDetail(card)
              } label: {
                Text("详情")
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass))
            }

            if heroItems.count > 1 {
              Button {
                withAnimation(.easeInOut(duration: 0.3)) {
                  heroIndex = (heroIndex + 1) % heroItems.count
                }
              } label: {
                Image(systemName: "chevron.right")
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 14))
            }
          }
          .padding(.top, 6)
        }

        Spacer()

        // 轮播指示点
        if heroItems.count > 1 {
          HStack(spacing: 10) {
            ForEach(0..<heroItems.count, id: \.self) { idx in
              Capsule()
                .fill(idx == heroIndex ? Color.white : Color.white.opacity(0.32))
                .frame(width: idx == heroIndex ? 32 : 10, height: 8)
            }
          }
          .padding(.bottom, 16)
        }
      }
      .padding(.horizontal, 80)
      .padding(.bottom, 42)
    }
    .frame(height: 670)
    .clipped()
  }

  private var skeletonHero: some View {
    ZStack(alignment: .bottomLeading) {
      Rectangle()
        .fill(Color.white.opacity(0.05))
        .frame(height: 640)
      VStack(alignment: .leading, spacing: 18) {
        ProgressView()
          .tint(.white)
        Text("正在连接媒体库…")
          .font(.system(size: 28, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.75))
      }
      .padding(.horizontal, 80)
      .padding(.bottom, 80)
    }
  }

  private func libraryShortcutCard(_ lib: TVMediaLibrary, index: Int) -> some View {
    let palettes: [[Color]] = [
      [Color(hex: 0x262944), Color(hex: 0x49386B)],
      [Color(hex: 0x153447), Color(hex: 0x1E5B73)],
      [Color(hex: 0x3F2238), Color(hex: 0x7C3556)],
      [Color(hex: 0x1A3731), Color(hex: 0x285949)],
      [Color(hex: 0x3D2C20), Color(hex: 0x6A4427)],
    ]
    let colors = palettes[index % palettes.count]
    return Button {
      onOpenLibrary(lib)
    } label: {
      VStack(alignment: .leading, spacing: 8) {
        Text(lib.displayName)
          .font(.system(size: 26, weight: .bold))
          .foregroundStyle(.white)
        Text(lib.itemCount.map { "\(TVFormatters.count($0)) 项" } ?? (lib.type ?? "媒体库"))
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(Color.white.opacity(0.78))
          .monospacedDigit()
      }
      .frame(width: 280, height: 120, alignment: .leading)
      .padding(.horizontal, 26)
      .background(
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
      )
    }
    .buttonStyle(TVFocusCardStyle(cornerRadius: 20, focusScale: 1.05))
  }

  private func posterRail(title: String, trailing: String?, cards: [TVMediaCard]) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      TVSectionHeader(title: title, trailingText: trailing)
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 28) {
          ForEach(cards) { card in
            TVPosterCardView(card: card, width: 232) {
              onOpenDetail(card)
            }
          }
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 18)
      }
    }
  }

  private func loadData() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }

    do {
      let clients = try await api.fetchMediaServerClients()
      let srv = clients.first?.name ?? ""
      activeServer = srv

      async let discoverMoviesTask = (try? api.fetchDiscoverMovies(page: 1)) ?? []
      if !srv.isEmpty {
        async let libsTask = (try? api.fetchLibraries(server: srv)) ?? []
        async let playingTask = (try? api.fetchPlaying(server: srv)) ?? []
        async let latestTask = (try? api.fetchLatest(server: srv)) ?? []
        async let favsTask = (try? api.fetchFavorites(server: srv)) ?? []

        let (libs, playing, recents, favs, hot) = await (
          libsTask, playingTask, latestTask, favsTask, discoverMoviesTask
        )
        libraries = libs
        continueWatching = playing
        latest = recents
        favorites = favs
        discoverHot = hot
        TVTopShelfStore.save(continueWatching: playing, latest: recents)
      } else {
        discoverHot = await discoverMoviesTask
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
