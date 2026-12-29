import SwiftUI

/// TV 影院首页：100% 全幅沉浸式动态背景（无分割边界线）+ 极简影院 Hero + 悬浮液态玻璃货架。
struct TVHomeView: View {
  let onOpenDetail: (TVMediaCard) -> Void
  let onPlayItem: (TVPlaybackRequest) -> Void
  let onOpenLibrary: (TVMediaLibrary?) -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var activeServer: String = ""
  @State private var loadedServers: [String] = []
  @State private var libraries: [TVMediaLibrary] = []
  @State private var continueWatching: [TVMediaCard] = []
  @State private var latest: [TVMediaCard] = []
  @State private var favorites: [TVMediaCard] = []
  @State private var discoverHot: [TVMediaCard] = []
  @State private var heroIndex: Int = 0
  @State private var focusedBackdropURL: String?
  @State private var isLoading = true
  @State private var errorMessage: String?

  private var heroItems: [TVMediaCard] {
    let pool = latest.isEmpty ? discoverHot : latest
    return Array(pool.prefix(6))
  }

  private var currentHero: TVMediaCard? {
    guard !heroItems.isEmpty else { return nil }
    return heroItems[min(heroIndex, heroItems.count - 1)]
  }

  private var activeBackdropURL: String? {
    focusedBackdropURL ?? currentHero?.backdropURL ?? currentHero?.posterURL
  }

  var body: some View {
    ZStack {
      // 全屏 1920×1080 沉浸式动态背景，自然羽化进底部画布，彻底消除边界线
      TVCinematicBackdrop(
        imageURL: activeBackdropURL,
        blurRadius: 0,
        dimAmount: 0.16,
        bottomFeatherStart: 0.36
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 50) {
          if let hero = currentHero {
            heroStage(hero)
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
            .padding(.top, 180)
          }

          if !continueWatching.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
              TVSectionHeader(title: "继续观看", trailingText: "按播放进度同步")
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 30) {
                  ForEach(continueWatching) { card in
                    TVWideCardView(
                      title: card.title,
                      subtitle: card.subtitle ?? card.year,
                      imageURL: card.backdropURL ?? card.posterURL,
                      badgeText: card.progressPercent.map { "看到 \(Int($0.rounded()))%" },
                      progressPercent: card.progressPercent,
                      width: 410,
                      onFocusChanged: { focused in
                        if focused {
                          focusedBackdropURL = card.backdropURL ?? card.posterURL
                        }
                      }
                    ) {
                      if case .mediaServer(let srv, let id) = card.source {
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
                                subtitle: card.subtitle,
                                artworkURL: card.backdropURL ?? card.posterURL)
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
                .padding(.horizontal, 84)
                .padding(.vertical, 22)
              }
            }
          }

          if !libraries.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
              let distinctServers = Set(libraries.compactMap(\.server).filter { !$0.isEmpty })
              let trailingLabel =
                distinctServers.count > 1
                ? "全部服务器"
                : TVMediaAPI.displayServer(activeServer)
              TVSectionHeader(title: "我的媒体库", trailingText: trailingLabel)
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 24) {
                  ForEach(Array(libraries.enumerated()), id: \.offset) { idx, lib in
                    libraryGlassCard(lib, index: idx)
                  }
                }
                .padding(.horizontal, 84)
                .padding(.vertical, 18)
              }
            }
          }

          if !latest.isEmpty {
            posterRail(
              title: "最近入库",
              trailing: "\(TVFormatters.count(latest.count)) 部",
              cards: latest
            )
          }

          if !favorites.isEmpty {
            posterRail(
              title: "我的收藏",
              trailing: "\(TVFormatters.count(favorites.count)) 项",
              cards: favorites
            )
          }

          if !discoverHot.isEmpty {
            posterRail(title: "热门可订阅", trailing: "精选榜单", cards: discoverHot)
          }
        }
        .padding(.bottom, 100)
      }
      .ignoresSafeArea(edges: .top)
    }
    .task(id: session.activeAccount?.id) {
      await loadData()
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotPlaybackDidStop)) { _ in
      Task { await refreshContinueWatchingOnly() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotFavoritesDidChange)) { _ in
      Task { await refreshFavoritesOnly() }
    }
  }

  private func heroStage(_ card: TVMediaCard) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Spacer(minLength: 230)

      HStack(alignment: .bottom, spacing: 40) {
        VStack(alignment: .leading, spacing: 16) {
          // 极简克制的单行影院元数据（拒绝花哨彩色标签堆砌与悬空分隔点）
          let heroScore = TVFormatters.rating(card.rating)
          let heroYear = card.year?.trimmingCharacters(in: .whitespacesAndNewlines)
          let heroType = card.itemType?.trimmingCharacters(in: .whitespacesAndNewlines)
          let hasScore = heroScore != nil
          let hasYear = !(heroYear ?? "").isEmpty
          let hasType = !(heroType ?? "").isEmpty
          HStack(spacing: 14) {
            if let score = heroScore {
              HStack(spacing: 5) {
                Image(systemName: "star.fill")
                  .font(.system(size: 16, weight: .bold))
                  .foregroundStyle(Color(hex: 0xFFD98A))
                Text(score)
                  .font(.system(size: 19, weight: .bold))
                  .foregroundStyle(.white)
                  .monospacedDigit()
              }
            }
            if let y = heroYear, !y.isEmpty {
              if hasScore { metaDivider }
              Text(y)
            }
            if let type = heroType, !type.isEmpty {
              if hasScore || hasYear { metaDivider }
              Text(type)
            }
            if card.isInLibrary {
              if hasScore || hasYear || hasType { metaDivider }
              HStack(spacing: 6) {
                Circle()
                  .fill(Color(hex: 0x75E6A3))
                  .frame(width: 7, height: 7)
                Text("已入库")
                  .foregroundStyle(Color(hex: 0xC6F6D8))
              }
            }
          }
          .font(.system(size: 19, weight: .medium))
          .foregroundStyle(Color.white.opacity(0.78))

          Text(card.title)
            .font(.system(size: 66, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .shadow(color: .black.opacity(0.45), radius: 18, y: 6)

          if let overview = card.overview, !overview.isEmpty {
            Text(overview)
              .font(.system(size: 21, weight: .regular))
              .foregroundStyle(Color.white.opacity(0.78))
              .lineSpacing(5)
              .lineLimit(2)
              .frame(maxWidth: 780, alignment: .leading)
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
              Label(
                card.isDirectlyPlayable ? "立即播放" : "查看详情",
                systemImage: card.isDirectlyPlayable ? "play.fill" : "info.circle"
              )
            }
            .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 34, verticalPadding: 15))
            .onAppear {
              focusedBackdropURL = nil
            }

            if card.isDirectlyPlayable {
              Button {
                onOpenDetail(card)
              } label: {
                Text("详情")
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 28, verticalPadding: 15))
            }

            if heroItems.count > 1 {
              Button {
                withAnimation(.easeInOut(duration: 0.4)) {
                  heroIndex = (heroIndex + 1) % heroItems.count
                  focusedBackdropURL = nil
                }
              } label: {
                Image(systemName: "chevron.right")
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 15))
            }
          }
          .padding(.top, 10)
        }

        Spacer()

        // 右下角极简轮播指示线
        if heroItems.count > 1 {
          HStack(spacing: 8) {
            ForEach(0..<heroItems.count, id: \.self) { idx in
              Capsule()
                .fill(idx == heroIndex ? Color.white : Color.white.opacity(0.28))
                .frame(width: idx == heroIndex ? 28 : 8, height: 6)
                .animation(.easeInOut(duration: 0.25), value: heroIndex)
            }
          }
          .padding(.bottom, 14)
        }
      }
      .padding(.horizontal, 84)
      .padding(.bottom, 24)
    }
    .frame(minHeight: 610, alignment: .bottomLeading)
  }

  private var metaDivider: some View {
    Text("·")
      .foregroundStyle(Color.white.opacity(0.38))
  }

  private var skeletonHero: some View {
    VStack(alignment: .leading, spacing: 18) {
      Spacer(minLength: 360)
      HStack(spacing: 14) {
        ProgressView().tint(.white)
        Text("正在连接媒体库…")
          .font(.system(size: 26, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.76))
      }
    }
    .padding(.horizontal, 84)
    .frame(minHeight: 540, alignment: .bottomLeading)
  }

  /// 极简通透 Liquid Glass 媒体库快捷入口（无厚重实心彩块与生硬外框）。
  private func libraryGlassCard(_ lib: TVMediaLibrary, index: Int) -> some View {
    let iconAndTint: (String, Color) = {
      let lower = (lib.type ?? lib.displayName).lowercased()
      if lower.contains("tv") || lower.contains("series") || lib.displayName.contains("剧") {
        return ("tv.fill", Color(hex: 0x75C7FF))
      }
      if lower.contains("movie") || lib.displayName.contains("电影") {
        return ("film.fill", Color(hex: 0xB892FF))
      }
      if lower.contains("boxset") || lib.displayName.contains("合集") {
        return ("square.stack.3d.up.fill", Color(hex: 0xFFCC6B))
      }
      if lower.contains("music") || lib.displayName.contains("音乐") {
        return ("music.note.list", Color(hex: 0xF58FBD))
      }
      let fallbacks = [
        ("play.rectangle.fill", Color(hex: 0x75E6A3)),
        ("sparkles.tv.fill", Color(hex: 0x75C7FF)),
      ]
      return fallbacks[index % fallbacks.count]
    }()

    return Button {
      onOpenLibrary(lib)
    } label: {
      HStack(spacing: 18) {
        if lib.serverType == "local", let url = TVMediaAPI.imageURL(raw: lib.image) {
          TVRemoteImage(
            url: url, authToken: session.activeToken, instanceOrigin: session.activeOrigin,
            fallbackIcon: iconAndTint.0
          )
          .frame(width: 81, height: 54).clipShape(RoundedRectangle(cornerRadius: 10))
        } else {
          ZStack {
            Circle()
              .fill(iconAndTint.1.opacity(0.22))
              .frame(width: 54, height: 54)
            Image(systemName: iconAndTint.0)
              .font(.system(size: 22, weight: .semibold))
              .foregroundStyle(iconAndTint.1)
          }
        }
        VStack(alignment: .leading, spacing: 4) {
          Text(lib.displayName)
            .font(.system(size: 23, weight: .bold))
            .lineLimit(1)
          Text(lib.itemCount.map { "\(TVFormatters.count($0)) 项" } ?? (lib.type ?? "媒体库"))
            .font(.system(size: 16, weight: .medium))
            .opacity(0.68)
            .monospacedDigit()
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 24)
      .frame(width: 296, height: 102, alignment: .leading)
    }
    .buttonStyle(TVGlassRowButtonStyle(cornerRadius: 22, focusScale: 1.05))
  }

  private func posterRail(title: String, trailing: String?, cards: [TVMediaCard]) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(title: title, trailingText: trailing)
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 30) {
          ForEach(cards) { card in
            TVPosterCardView(
              card: card,
              width: 236,
              onFocusChanged: { focused in
                if focused {
                  focusedBackdropURL = card.backdropURL ?? card.posterURL
                }
              }
            ) {
              onOpenDetail(card)
            }
          }
        }
        .padding(.horizontal, 84)
        .padding(.vertical, 24)
      }
    }
  }

  /// 并发拉取多台媒体服务器货架并在完成后即刻渲染首屏，发现热门榜单异步回填不阻塞主界面。
  private func loadData() async {
    guard let api = TVMediaAPI.current() else { return }
    if latest.isEmpty && discoverHot.isEmpty {
      isLoading = true
    }
    errorMessage = nil
    defer { isLoading = false }

    do {
      let clients = try await api.fetchMediaServerClients()
      let serverNames = clients.map(\.name).filter { !$0.isEmpty }
      activeServer = serverNames.first ?? ""
      loadedServers = serverNames

      async let discoverMoviesTask = (try? api.fetchDiscoverMovies(page: 1)) ?? []
      if !serverNames.isEmpty {
        struct ServerSnapshot: Sendable {
          let index: Int
          let libraries: [TVMediaLibrary]
          let playing: [TVMediaCard]
          let latest: [TVMediaCard]
          let favorites: [TVMediaCard]
        }
        let serverTasks: [Task<ServerSnapshot, Never>] = serverNames.enumerated().map { idx, srv in
          Task { @MainActor in
            async let libsTask = (try? api.fetchLibraries(server: srv)) ?? []
            async let playingTask = (try? api.fetchPlaying(server: srv)) ?? []
            async let latestTask = (try? api.fetchLatest(server: srv)) ?? []
            async let favsTask = (try? api.fetchFavorites(server: srv)) ?? []
            let (libs, playing, recents, favs) = await (
              libsTask, playingTask, latestTask, favsTask
            )
            return ServerSnapshot(
              index: idx, libraries: libs, playing: playing, latest: recents, favorites: favs)
          }
        }
        let snapshots: [ServerSnapshot] = await withTaskCancellationHandler {
          var collected: [ServerSnapshot] = []
          collected.reserveCapacity(serverTasks.count)
          for task in serverTasks {
            collected.append(await task.value)
          }
          return collected
        } onCancel: {
          for task in serverTasks { task.cancel() }
        }
        guard !Task.isCancelled else { return }

        var allLibs: [TVMediaLibrary] = []
        var allPlaying: [TVMediaCard] = []
        var latestBuckets: [[TVMediaCard]] = []
        var allFavs: [TVMediaCard] = []
        for snap in snapshots {
          allLibs.append(contentsOf: snap.libraries)
          allPlaying.append(contentsOf: snap.playing)
          if !snap.latest.isEmpty { latestBuckets.append(snap.latest) }
          allFavs.append(contentsOf: snap.favorites)
        }

        // 多服务器最近入库采用轮询交错合并，确保本地媒体库与外部服务器均能呈现在首屏。
        var mergedLatest: [TVMediaCard] = []
        var round = 0
        while mergedLatest.count < 30 {
          var appended = false
          for bucket in latestBuckets where round < bucket.count {
            mergedLatest.append(bucket[round])
            appended = true
            if mergedLatest.count >= 30 { break }
          }
          if !appended { break }
          round += 1
        }

        libraries = allLibs
        continueWatching = allPlaying
        latest = mergedLatest
        favorites = allFavs
        isLoading = false
        TVTopShelfStore.save(continueWatching: allPlaying, latest: mergedLatest)
        discoverHot = await discoverMoviesTask
      } else {
        discoverHot = await discoverMoviesTask
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// 播放结束后仅局部刷新「继续观看」货架与 Top Shelf，避免重拉全部媒体库与发现榜单。
  private func refreshContinueWatchingOnly() async {
    guard let api = TVMediaAPI.current() else { return }
    let servers = loadedServers.isEmpty
      ? ((try? await api.fetchMediaServerClients().map(\.name).filter { !$0.isEmpty }) ?? [])
      : loadedServers
    guard !servers.isEmpty else { return }
    let playingTasks: [Task<[TVMediaCard], Never>] = servers.map { srv in
      Task { @MainActor in (try? await api.fetchPlaying(server: srv)) ?? [] }
    }
    let playing: [TVMediaCard] = await withTaskCancellationHandler {
      var collected: [TVMediaCard] = []
      for task in playingTasks { collected.append(contentsOf: await task.value) }
      return collected
    } onCancel: {
      for task in playingTasks { task.cancel() }
    }
    guard !Task.isCancelled else { return }
    continueWatching = playing
    TVTopShelfStore.save(continueWatching: playing, latest: latest)
  }

  /// 收藏状态变更后仅局部刷新「我的收藏」货架，避免整页重拉。
  private func refreshFavoritesOnly() async {
    guard let api = TVMediaAPI.current() else { return }
    let servers = loadedServers.isEmpty
      ? ((try? await api.fetchMediaServerClients().map(\.name).filter { !$0.isEmpty }) ?? [])
      : loadedServers
    guard !servers.isEmpty else { return }
    let favTasks: [Task<[TVMediaCard], Never>] = servers.map { srv in
      Task { @MainActor in (try? await api.fetchFavorites(server: srv)) ?? [] }
    }
    let favs: [TVMediaCard] = await withTaskCancellationHandler {
      var collected: [TVMediaCard] = []
      for task in favTasks { collected.append(contentsOf: await task.value) }
      return collected
    } onCancel: {
      for task in favTasks { task.cancel() }
    }
    guard !Task.isCancelled else { return }
    favorites = favs
  }
}
