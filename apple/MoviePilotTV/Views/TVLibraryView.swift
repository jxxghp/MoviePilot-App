import MoviePilotCore
import SwiftUI

/// 片库二级页面路由：全屏分库浏览墙、全部收藏或系列合集。
enum TVLibrarySubRoute: Equatable, Sendable {
  case browser(TVMediaLibrary?)
  case favorites
  case collections
}

/// 单个分库的最新入库货架模型。
private struct TVLibraryLatestShelf: Identifiable, Sendable {
  let library: TVMediaLibrary
  let items: [TVMediaCard]
  let isMusic: Bool

  var id: String { library.id }
}

/// TV 独立片库中枢（遥控器优先的客厅双层设计）：
/// - Layer 1（片库首页）：全屏动态 Hero + 内联服务器切换 + 继续观看 → 我的收藏（16:9 紧凑横卡）→ 我的媒体库（暗色大图标/封面）→ 系列合集 → 最新 · 各分库；
/// - Layer 2（二级浏览页）：点击分库卡 / 浏览全部 / 全部收藏 / 系列合集顺滑推入，按遥控器返回键无缝回到片库首页。
struct TVLibraryView: View {
  @Binding var pendingSubRoute: TVLibrarySubRoute?
  @Binding var isSubViewPresented: Bool
  let onOpenDetail: (TVMediaCard) -> Void
  let onPlayItem: (TVPlaybackRequest) -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var servers: [TVMediaServerClient] = []
  @State private var activeServer: String = ""
  @State private var libraries: [TVMediaLibrary] = []
  @State private var continueWatching: [TVMediaCard] = []
  @State private var favorites: [TVMediaCard] = []
  @State private var collections: [TVMediaCard] = []
  @State private var perLibraryShelves: [TVLibraryLatestShelf] = []
  @State private var fallbackLatest: [TVMediaCard] = []

  @State private var activeSubRoute: TVLibrarySubRoute?
  @State private var focusedHeroCard: TVMediaCard?
  @State private var focusedBackdropURL: String?
  @State private var isLoading = true
  @State private var errorMessage: String?
  @State private var loadNonce = UUID()

  private var preferredServerStorageKey: String {
    "mp.tv.library.activeServer.\(session.activeAccount?.id.uuidString ?? "default")"
  }

  private var heroCard: TVMediaCard? {
    focusedHeroCard
      ?? continueWatching.first
      ?? perLibraryShelves.first(where: { !$0.isMusic })?.items.first
      ?? fallbackLatest.first
      ?? favorites.first
  }

  private var activeBackdropURL: String? {
    focusedBackdropURL ?? heroCard?.backdropURL ?? heroCard?.posterURL
  }

  var body: some View {
    ZStack {
      // Layer 1：片库首页（保活于 ZStack，进入二级页时禁用焦点防止遥控器穿透）
      libraryHubBody
        .opacity(activeSubRoute == nil ? 1 : 0)
        .allowsHitTesting(activeSubRoute == nil)
        .disabled(activeSubRoute != nil)
        .accessibilityHidden(activeSubRoute != nil)
        .zIndex(activeSubRoute == nil ? 1 : 0)

      // Layer 2：分库浏览墙 / 全部收藏 / 系列合集
      if let subRoute = activeSubRoute {
        Group {
          switch subRoute {
          case .browser(let initialLib):
            TVLibraryBrowserView(
              servers: servers,
              initialServer: initialLib?.server ?? activeServer,
              initialLibrary: initialLib,
              onBack: { closeSubRoute() },
              onOpenDetail: onOpenDetail
            )
          case .favorites:
            TVCollectionsView(
              initialMode: .favorites,
              server: activeServer,
              onBack: { closeSubRoute() },
              onOpenDetail: onOpenDetail
            )
          case .collections:
            TVCollectionsView(
              initialMode: .collections,
              server: activeServer,
              onBack: { closeSubRoute() },
              onOpenDetail: onOpenDetail
            )
          }
        }
        .zIndex(2)
        .transition(.opacity)
      }
    }
    .task(id: session.activeAccount?.id) {
      activeSubRoute = nil
      isSubViewPresented = false
      await bootstrap()
    }
    .onChange(of: pendingSubRoute) { _, next in
      guard let next else { return }
      openSubRoute(next)
      pendingSubRoute = nil
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotPlaybackDidStop)) { _ in
      Task { await refreshContinueWatchingOnly() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotFavoritesDidChange)) { _ in
      Task { await refreshFavoritesOnly() }
    }
  }

  private func openSubRoute(_ route: TVLibrarySubRoute) {
    withAnimation(.easeInOut(duration: 0.2)) {
      activeSubRoute = route
      isSubViewPresented = true
    }
  }

  private func closeSubRoute() {
    withAnimation(.easeInOut(duration: 0.2)) {
      activeSubRoute = nil
      isSubViewPresented = false
    }
  }

  // MARK: - Layer 1: 片库首页

  private var libraryHubBody: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: activeBackdropURL,
        blurRadius: 0,
        dimAmount: 0.18,
        bottomFeatherStart: 0.36
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 48) {
          if let hero = heroCard {
            libraryHeroStage(hero)
          } else if isLoading {
            skeletonHero
          } else if let errorMessage {
            TVEmptyStateView(
              icon: "externaldrive.badge.xmark",
              title: L10n.text("未能加载片库"),
              message: errorMessage,
              actionTitle: L10n.text("重试")
            ) {
              Task { await bootstrap() }
            }
            .padding(.top, 180)
          } else {
            emptyLibraryHeader
          }

          // 1. 继续观看（16:9 宽卡，支持遥控器直达续播、300ms 停留预热与长按快捷操作）
          if !continueWatching.isEmpty {
            TVFocusLiftSection { lifted in
              TVSectionHeader(
                title: L10n.text("继续观看"),
                trailingText: L10n.text("按播放进度同步"),
                isLifted: lifted
              )
            } content: {
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 28) {
                  ForEach(continueWatching) { card in
                    TVWideCardView(
                      title: card.title,
                      subtitle: card.subtitle ?? card.year,
                      imageURL: card.backdropURL ?? card.posterURL,
                      badgeText: card.progressPercent.flatMap { pct in
                        let rounded = Int(pct.rounded())
                        return rounded > 0 && rounded < 100 ? "看到 \(rounded)%" : nil
                      },
                      progressPercent: card.progressPercent,
                      width: 410,
                      contextActions: quickContextActions(for: card),
                      onFocusChanged: { focused in
                        if focused {
                          focusedHeroCard = card
                          focusedBackdropURL = card.backdropURL ?? card.posterURL
                          TVPlaybackPrewarmStore.shared.schedulePrewarm(for: card)
                        } else {
                          TVPlaybackPrewarmStore.shared.cancelPendingDwell(for: card)
                        }
                      }
                    ) {
                      playOrOpenDetail(card)
                    }
                  }
                }
                .padding(.horizontal, 84)
                .padding(.vertical, 22)
              }
            }
          }

          // 2. 我的收藏（16:9 紧凑横卡 + 尾部「全部收藏」遥控器入口）
          if !favorites.isEmpty {
            TVFocusLiftSection { lifted in
              TVSectionHeader(
                title: L10n.text("我的收藏"),
                trailingText: "\(TVFormatters.count(favorites.count)) 项",
                isLifted: lifted
              )
            } content: {
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 26) {
                  ForEach(favorites.prefix(16)) { card in
                    TVWideCardView(
                      title: card.title,
                      subtitle: [card.year, card.itemType].compactMap { $0 }.filter { !$0.isEmpty }
                        .joined(separator: " · "),
                      imageURL: card.backdropURL ?? card.posterURL,
                      width: 348,
                      fallbackIcon: card.isMusic ? "music.note" : "heart.fill",
                      contextActions: quickContextActions(for: card),
                      onFocusChanged: { focused in
                        if focused {
                          focusedHeroCard = card
                          focusedBackdropURL = card.backdropURL ?? card.posterURL
                        }
                      }
                    ) {
                      onOpenDetail(card)
                    }
                  }
                  TVMoreActionCard(
                    title: L10n.text("全部收藏"),
                    subtitle: L10n.text("按类型筛选"),
                    icon: "heart.circle",
                    width: 220,
                    height: 196
                  ) {
                    openSubRoute(.favorites)
                  }
                }
                .padding(.horizontal, 84)
                .padding(.vertical, 22)
              }
            }
          }

          // 3. 我的媒体库（16:9 暗色渐变大图标/封面分库卡，含音乐分库）
          if !libraries.isEmpty {
            TVFocusLiftSection { lifted in
              TVSectionHeader(
                title: L10n.text("我的媒体库"),
                trailingText: TVMediaAPI.displayServer(activeServer),
                isLifted: lifted
              )
            } content: {
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 26) {
                  ForEach(libraries) { lib in
                    TVLibraryTileCard(
                      library: lib,
                      width: 348,
                      onFocusChanged: { focused in
                        if focused, let img = lib.image, !img.isEmpty {
                          focusedBackdropURL = img
                        }
                      }
                    ) {
                      openSubRoute(.browser(lib))
                    }
                  }
                }
                .padding(.horizontal, 84)
                .padding(.vertical, 20)
              }
            }
          }

          // 4. 系列合集（归入片库，仅非空时展示）
          if !collections.isEmpty {
            TVFocusLiftSection { lifted in
              TVSectionHeader(
                title: L10n.text("系列合集"),
                trailingText: "\(TVFormatters.count(collections.count)) 个合集",
                isLifted: lifted
              )
            } content: {
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 26) {
                  ForEach(collections.prefix(12)) { col in
                    TVWideCardView(
                      title: col.title,
                      subtitle: col.subtitle ?? "系列合集",
                      imageURL: col.backdropURL ?? col.posterURL,
                      width: 372,
                      fallbackIcon: "square.stack.3d.up",
                      onFocusChanged: { focused in
                        if focused {
                          focusedBackdropURL = col.backdropURL ?? col.posterURL
                        }
                      }
                    ) {
                      onOpenDetail(col)
                    }
                  }
                  TVMoreActionCard(
                    title: L10n.text("全部合集"),
                    subtitle: "\(TVFormatters.count(collections.count)) 个",
                    icon: "square.stack.3d.up",
                    width: 220,
                    height: 209
                  ) {
                    openSubRoute(.collections)
                  }
                }
                .padding(.horizontal, 84)
                .padding(.vertical, 22)
              }
            }
          }

          // 5. 最新 · 各分库（音乐 1:1 专辑方卡、电影/剧集 2:3 海报卡，每行末带直达分库卡）
          if !perLibraryShelves.isEmpty {
            ForEach(perLibraryShelves) { shelf in
              perLibraryShelfView(shelf)
            }
          } else if !fallbackLatest.isEmpty {
            TVFocusLiftSection { lifted in
              TVSectionHeader(
                title: L10n.text("最近入库"),
                trailingText: "\(TVFormatters.count(fallbackLatest.count)) 项",
                isLifted: lifted
              )
            } content: {
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 30) {
                  ForEach(fallbackLatest) { card in
                    TVPosterCardView(
                      card: card,
                      width: 236,
                      contextActions: quickContextActions(for: card),
                      onFocusChanged: { focused in
                        if focused {
                          focusedHeroCard = card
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
        }
        .padding(.bottom, 100)
      }
      .ignoresSafeArea(edges: .top)
    }
  }

  private var serverSwitcherBar: some View {
    HStack(spacing: 12) {
      if servers.count > 1 {
        HStack(spacing: 4) {
          ForEach(servers) { srv in
            Button {
              selectServer(srv.name)
            } label: {
              HStack(spacing: 8) {
                Image(
                  systemName: srv.name == LocalPlaybackOutbox.server
                    ? "folder.fill" : "play.tv.fill"
                )
                .font(.system(size: 16, weight: .semibold))
                Text(TVMediaAPI.displayServer(srv.name))
              }
            }
            .buttonStyle(
              TVTabItemButtonStyle(
                isSelected: activeServer == srv.name,
                horizontalPadding: 20,
                verticalPadding: 9
              )
            )
          }
        }
        .padding(5)
        .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.10, rimOpacity: 0.24, shadowOpacity: 0.30)
      } else if !activeServer.isEmpty {
        HStack(spacing: 8) {
          Circle()
            .fill(Color(hex: 0x75E6A3))
            .frame(width: 8, height: 8)
          Text(TVMediaAPI.displayServer(activeServer))
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.90))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.20, shadowOpacity: 0.22)
      }
    }
  }

  private func libraryHeroStage(_ card: TVMediaCard) -> some View {
    let isContinueItem = continueWatching.contains(where: { $0.id == card.id })
    let canDirectPlay = card.isDirectlyPlayable || isContinueItem
    return VStack(alignment: .leading, spacing: 0) {
      Spacer(minLength: 190)

      VStack(alignment: .leading, spacing: 18) {
        serverSwitcherBar

        let heroScore = TVFormatters.rating(card.rating)
        let heroYear = card.year?.trimmingCharacters(in: .whitespacesAndNewlines)
        let heroType = card.itemType?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasScore = heroScore != nil
        let hasYear = !(heroYear ?? "").isEmpty

        HStack(spacing: 14) {
          if let pct = card.progressPercent, pct > 0 {
            HStack(spacing: 6) {
              Circle().fill(Color(hex: 0x75E6A3)).frame(width: 7, height: 7)
              Text("已看 \(Int(pct.rounded()))%")
                .foregroundStyle(Color(hex: 0xC6F6D8))
            }
          } else if let score = heroScore {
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
            if (card.progressPercent ?? 0) > 0 || hasScore { metaDivider }
            Text(y)
          }
          if let type = heroType, !type.isEmpty {
            if (card.progressPercent ?? 0) > 0 || hasScore || hasYear { metaDivider }
            Text(type)
          }
        }
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(Color.white.opacity(0.80))

        Text(card.title)
          .font(.system(size: 62, weight: .bold))
          .foregroundStyle(.white)
          .lineLimit(2)
          .shadow(color: .black.opacity(0.45), radius: 18, y: 6)

        if let sub = card.subtitle ?? card.overview, !sub.isEmpty {
          Text(sub)
            .font(.system(size: 21, weight: .regular))
            .foregroundStyle(Color.white.opacity(0.78))
            .lineSpacing(5)
            .lineLimit(2)
            .frame(maxWidth: 780, alignment: .leading)
        }

        // 遥控器直达主操作 + 片库快捷入口
        HStack(spacing: 16) {
          Button {
            if canDirectPlay {
              playOrOpenDetail(card)
            } else {
              onOpenDetail(card)
            }
          } label: {
            Label(
              isContinueItem
                ? L10n.text("继续播放")
                : (canDirectPlay ? L10n.text("立即播放") : L10n.text("查看详情")),
              systemImage: canDirectPlay ? "play.fill" : "info.circle"
            )
          }
          .buttonStyle(
            TVPillButtonStyle(variant: .primary, horizontalPadding: 34, verticalPadding: 15))

          if canDirectPlay {
            Button {
              onOpenDetail(card)
            } label: {
              Text(L10n.text("详情"))
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 26, verticalPadding: 15))
          }

          if !libraries.isEmpty {
            Button {
              openSubRoute(.browser(libraries.first))
            } label: {
              Label(L10n.text("浏览片库"), systemImage: "square.grid.2x2")
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 24, verticalPadding: 15))
          }

          if !collections.isEmpty {
            Button {
              openSubRoute(.collections)
            } label: {
              Label(L10n.text("合集"), systemImage: "square.stack.3d.up")
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 15))
          }

          if !favorites.isEmpty {
            Button {
              openSubRoute(.favorites)
            } label: {
              Label(L10n.text("收藏"), systemImage: "heart")
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 15))
          }
        }
        .padding(.top, 8)
      }
      .padding(.horizontal, 84)
      .padding(.bottom, 22)
    }
    .frame(minHeight: 590, alignment: .bottomLeading)
  }

  private var emptyLibraryHeader: some View {
    VStack(alignment: .leading, spacing: 26) {
      serverSwitcherBar
        .padding(.horizontal, 84)
        .padding(.top, 178)
      TVEmptyStateView(
        icon: "film.stack",
        title: L10n.text("当前媒体库暂无可展示内容"),
        message: L10n.text("可以切换上方媒体服务器，或在发现页添加订阅等待入库。"),
        actionTitle: L10n.text("刷新片库")
      ) {
        Task { await loadServerContent(activeServer) }
      }
    }
  }

  private var skeletonHero: some View {
    VStack(alignment: .leading, spacing: 18) {
      Spacer(minLength: 360)
      HStack(spacing: 14) {
        ProgressView().tint(.white)
        Text(L10n.text("正在连接媒体库…"))
          .font(.system(size: 26, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.76))
      }
    }
    .padding(.horizontal, 84)
    .frame(minHeight: 540, alignment: .bottomLeading)
  }

  private var metaDivider: some View {
    Text("·")
      .foregroundStyle(Color.white.opacity(0.38))
  }

  @ViewBuilder
  private func perLibraryShelfView(_ shelf: TVLibraryLatestShelf) -> some View {
    TVFocusLiftSection { lifted in
      TVSectionHeader(
        title: "最新 · \(shelf.library.displayName)",
        trailingText: shelf.library.itemCount.map { "共 \(TVFormatters.count($0)) 项" },
        isLifted: lifted
      )
    } content: {
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: shelf.isMusic ? 28 : 30) {
          ForEach(shelf.items) { card in
            if shelf.isMusic {
              TVSquareCardView(
                title: card.title,
                subtitle: card.subtitle ?? card.year,
                imageURL: card.posterURL ?? card.backdropURL,
                size: 240,
                onFocusChanged: { focused in
                  if focused {
                    focusedHeroCard = card
                    focusedBackdropURL = card.backdropURL ?? card.posterURL
                  }
                }
              ) {
                onOpenDetail(card)
              }
            } else {
              TVPosterCardView(
                card: card,
                width: 236,
                contextActions: quickContextActions(for: card),
                onFocusChanged: { focused in
                  if focused {
                    focusedHeroCard = card
                    focusedBackdropURL = card.backdropURL ?? card.posterURL
                  }
                }
              ) {
                onOpenDetail(card)
              }
            }
          }
          TVMoreActionCard(
            title: "进入分库",
            subtitle: shelf.library.displayName,
            icon: "arrow.right.circle",
            width: shelf.isMusic ? 220 : 210,
            height: shelf.isMusic ? 240 : 354
          ) {
            openSubRoute(.browser(shelf.library))
          }
        }
        .padding(.horizontal, 84)
        .padding(.vertical, 24)
      }
    }
  }

  /// 为片库卡片提供遥控器长按快捷操作（播放 / 查看详情 / 收藏 / 已观看状态）。
  private func quickContextActions(for card: TVMediaCard) -> [TVCardContextAction] {
    var actions: [TVCardContextAction] = []
    if card.isDirectlyPlayable && !card.isMusic {
      actions.append(
        TVCardContextAction(id: "play", title: L10n.text("立即播放"), systemImage: "play.fill") {
          playOrOpenDetail(card)
        })
    }
    actions.append(
      TVCardContextAction(id: "detail", title: L10n.text("查看详情"), systemImage: "info.circle") {
        onOpenDetail(card)
      })
    if case .mediaServer(let srv, let itemID) = card.source {
      let targetServer = srv ?? activeServer
      if !targetServer.isEmpty {
        actions.append(
          TVCardContextAction(
            id: "fav",
            title: card.isFavorite ? L10n.text("取消收藏") : L10n.text("加入收藏"),
            systemImage: card.isFavorite ? "heart.slash" : "heart"
          ) {
            Task {
              guard let api = TVMediaAPI.current() else { return }
              _ = try? await api.setFavorite(
                server: targetServer, itemID: itemID, favorite: !card.isFavorite, title: card.title)
              NotificationCenter.default.post(name: .moviePilotFavoritesDidChange, object: nil)
            }
          })
        if !card.isMusic {
          actions.append(
            TVCardContextAction(
              id: "played",
              title: card.isPlayed ? L10n.text("标记为未观看") : L10n.text("标记为已观看"),
              systemImage: card.isPlayed ? "checkmark.circle.badge.xmark" : "checkmark.circle"
            ) {
              Task {
                guard let api = TVMediaAPI.current() else { return }
                _ = try? await api.setPlayed(
                  server: targetServer, itemID: itemID, played: !card.isPlayed)
                await refreshContinueWatchingOnly()
              }
            })
        }
      }
    }
    return actions
  }

  private func playOrOpenDetail(_ card: TVMediaCard) {
    if case .mediaServer(let srv, let id) = card.source, !card.isMusic {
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

  // MARK: - 数据加载与服务器切换

  private func selectServer(_ serverName: String) {
    guard serverName != activeServer else { return }
    activeServer = serverName
    UserDefaults.standard.set(serverName, forKey: preferredServerStorageKey)
    focusedHeroCard = nil
    focusedBackdropURL = nil
    Task { await loadServerContent(serverName) }
  }

  private func bootstrap() async {
    guard let api = TVMediaAPI.current() else { return }
    if libraries.isEmpty && continueWatching.isEmpty && fallbackLatest.isEmpty {
      isLoading = true
    }
    errorMessage = nil
    do {
      let clients = try await api.fetchMediaServerClients()
      guard !Task.isCancelled else { return }
      servers = clients
      let saved = UserDefaults.standard.string(forKey: preferredServerStorageKey) ?? ""
      let resolved: String
      if !saved.isEmpty, clients.contains(where: { $0.name == saved }) {
        resolved = saved
      } else {
        resolved = clients.first?.name ?? ""
      }
      activeServer = resolved
      guard !resolved.isEmpty else {
        isLoading = false
        return
      }
      await loadServerContent(resolved)
    } catch {
      errorMessage = error.localizedDescription
      isLoading = false
    }
  }

  private func loadServerContent(_ server: String) async {
    guard let api = TVMediaAPI.current(), !server.isEmpty else {
      isLoading = false
      return
    }
    let token = UUID()
    loadNonce = token
    isLoading = true
    errorMessage = nil
    defer {
      if loadNonce == token { isLoading = false }
    }

    let isLocal = server == LocalPlaybackOutbox.server
    async let libsTask = (try? api.fetchLibraries(server: server)) ?? []
    async let playingTask = (try? api.fetchPlaying(server: server)) ?? []
    async let favsTask = (try? api.fetchFavorites(server: server)) ?? []
    async let latestTask = (try? api.fetchLatest(server: server)) ?? []
    async let boxSetsTask: [TVMediaCard] =
      isLocal
      ? []
      : ((try? api.browseMediaServer(server: server, itemType: "BoxSet", limit: 20).items) ?? [])

    let (libs, playing, favs, recents, boxSets) = await (
      libsTask, playingTask, favsTask, latestTask, boxSetsTask
    )
    guard !Task.isCancelled, loadNonce == token else { return }

    libraries = libs
    continueWatching = playing
    favorites = favs
    collections = boxSets
    fallbackLatest = recents
    TVTopShelfStore.save(continueWatching: playing, latest: recents)
    TVSearchSuggestionIndex.shared.ingest(cards: playing + favs + recents, tier: .library)

    // 并发拉取最多 4 个分库的最新入库（按分库类型自动区分电影/剧集与音乐专辑）
    let shelfLibs = Array(libs.prefix(4))
    let shelfTasks: [Task<TVLibraryLatestShelf?, Never>] = shelfLibs.map { lib in
      Task { @MainActor in
        let isMusic = TVLibraryVisuals.isMusicLibrary(lib)
        let res = try? await api.browseMediaServer(
          server: server,
          libraryID: lib.libraryID,
          itemType: MediaServerItemKind.libraryBrowseItemType(for: lib.type),
          sort: .dateCreated,
          order: "desc",
          played: .all,
          startIndex: 0,
          limit: 12
        )
        let items = res?.items ?? []
        guard !items.isEmpty else { return nil }
        return TVLibraryLatestShelf(library: lib, items: items, isMusic: isMusic)
      }
    }
    var shelves: [TVLibraryLatestShelf] = []
    for t in shelfTasks {
      if let s = await t.value {
        shelves.append(s)
      }
    }
    guard !Task.isCancelled, loadNonce == token else { return }
    perLibraryShelves = shelves
    TVSearchSuggestionIndex.shared.ingest(cards: shelves.flatMap(\.items), tier: .library)
  }

  private func refreshContinueWatchingOnly() async {
    guard let api = TVMediaAPI.current(), !activeServer.isEmpty else { return }
    let playing = (try? await api.fetchPlaying(server: activeServer)) ?? []
    guard !Task.isCancelled else { return }
    continueWatching = playing
    TVTopShelfStore.save(continueWatching: playing, latest: fallbackLatest)
  }

  private func refreshFavoritesOnly() async {
    guard let api = TVMediaAPI.current(), !activeServer.isEmpty else { return }
    let favs = (try? await api.fetchFavorites(server: activeServer)) ?? []
    guard !Task.isCancelled else { return }
    favorites = favs
  }
}

// MARK: - Layer 2: 分库全屏 6 列/5 列浏览墙

/// 片库二级分库浏览页：支持多服务器切换、分库横条、状态/排序筛选、无限续载与遥控器一键返回片库首页。
struct TVLibraryBrowserView: View {
  let servers: [TVMediaServerClient]
  let initialServer: String
  let initialLibrary: TVMediaLibrary?
  let onBack: () -> Void
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager

  @State private var availableServers: [TVMediaServerClient] = []
  @State private var selectedServer: String = ""
  @State private var libraries: [TVMediaLibrary] = []
  @State private var selectedLibrary: TVMediaLibrary?
  @State private var selectedSort: MediaServerBrowseSort = .dateCreated
  @State private var selectedPlayed: MediaServerPlayedFilter = .all

  @State private var items: [TVMediaCard] = []
  @State private var totalCount: Int = 0
  @State private var nextOffset: Int?
  @State private var currentOffset = 0
  @State private var requestID = UUID()
  @State private var focusedBackdropURL: String?
  @State private var isLoading: Bool = true
  @State private var isLoadingMore: Bool = false
  @State private var loadMoreFailed: Bool = false
  @State private var errorMessage: String?
  @State private var viewportHeight: CGFloat = 0

  private let pageSize = 24
  private static let scrollCoordinateSpace = "tv-library-browser-scroll"

  private let posterColumns = Array(
    repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: 6)
  private let musicColumns = Array(
    repeating: GridItem(.flexible(), spacing: 30, alignment: .top), count: 5)

  private var isMusicMode: Bool {
    selectedLibrary.map { TVLibraryVisuals.isMusicLibrary($0) } ?? false
  }

  var body: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: focusedBackdropURL ?? items.first?.backdropURL ?? items.first?.posterURL,
        blurRadius: 48,
        dimAmount: 0.48,
        bottomFeatherStart: 0.14
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 34) {
          // 顶部一体化 Liquid Glass 遥控器筛选条
          HStack(spacing: 14) {
            Button(action: onBack) {
              Label(L10n.text("片库"), systemImage: "chevron.left")
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 10))

            if availableServers.count > 1 {
              Menu {
                ForEach(availableServers) { srv in
                  Button(TVMediaAPI.displayServer(srv.name)) {
                    selectedServer = srv.name
                    selectedLibrary = nil
                    Task { await loadLibrariesAndFirstPage() }
                  }
                }
              } label: {
                Label(
                  selectedServer.isEmpty ? "服务器" : TVMediaAPI.displayServer(selectedServer),
                  systemImage: selectedServer == LocalPlaybackOutbox.server
                    ? "folder.fill" : "play.tv.fill"
                )
              }
              .buttonStyle(
                TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 10))
            } else if !selectedServer.isEmpty {
              HStack(spacing: 8) {
                Circle()
                  .fill(Color(hex: 0x75E6A3))
                  .frame(width: 8, height: 8)
                Text(TVMediaAPI.displayServer(selectedServer))
                  .font(.system(size: 18, weight: .semibold))
                  .foregroundStyle(Color.white.opacity(0.86))
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 10)
              .tvLiquidGlass(
                cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.18, shadowOpacity: 0.2)
            }

            if !libraries.isEmpty {
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                  ForEach(libraries) { lib in
                    Button(lib.displayName) {
                      selectedLibrary = lib
                      Task { await loadPage(reset: true) }
                    }
                    .buttonStyle(
                      TVTabItemButtonStyle(
                        isSelected: selectedLibrary?.id == lib.id,
                        horizontalPadding: 20,
                        verticalPadding: 9
                      )
                    )
                  }
                }
                .padding(5)
              }
              .tvLiquidGlass(
                cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26
              )
              .frame(maxWidth: .infinity, alignment: .leading)
            } else {
              Spacer()
            }

            HStack(spacing: 4) {
              if !isMusicMode {
                Button {
                  let all = MediaServerPlayedFilter.allCases
                  let nextIdx = ((all.firstIndex(of: selectedPlayed) ?? 0) + 1) % all.count
                  selectedPlayed = all[nextIdx]
                  Task { await loadPage(reset: true) }
                } label: {
                  Text("状态 · \(selectedPlayed.title)")
                }
                .buttonStyle(
                  TVTabItemButtonStyle(
                    isSelected: selectedPlayed != .all, horizontalPadding: 18, verticalPadding: 9))
              }

              Button {
                let all = MediaServerBrowseSort.allCases
                let nextIdx = ((all.firstIndex(of: selectedSort) ?? 0) + 1) % all.count
                selectedSort = all[nextIdx]
                Task { await loadPage(reset: true) }
              } label: {
                Text("排序 · \(selectedSort.title)")
              }
              .buttonStyle(
                TVTabItemButtonStyle(isSelected: false, horizontalPadding: 18, verticalPadding: 9))
            }
            .padding(5)
            .tvLiquidGlass(
              cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26)

            Text("\(TVFormatters.count(totalCount)) 项")
              .font(.system(size: 18, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.54))
              .monospacedDigit()
          }

          if isLoading && items.isEmpty {
            VStack(spacing: 16) {
              ProgressView().tint(.white)
              Text("正在加载分库内容…")
                .font(.system(size: 22))
                .foregroundStyle(Color.white.opacity(0.68))
            }
            .frame(maxWidth: .infinity, minHeight: 460)
          } else if let errorMessage, items.isEmpty {
            TVEmptyStateView(
              icon: "externaldrive.badge.xmark",
              title: "分库加载失败",
              message: errorMessage,
              actionTitle: "重试"
            ) {
              Task { await loadLibrariesAndFirstPage() }
            }
          } else if items.isEmpty && nextOffset == nil && currentOffset == 0 {
            TVEmptyStateView(
              icon: "film.stack",
              title: "当前筛选下暂无内容",
              message: "尝试切换分库或将观看状态改回「全部」。"
            )
          } else {
            LazyVGrid(columns: isMusicMode ? musicColumns : posterColumns, spacing: 38) {
              ForEach(Array(items.enumerated()), id: \.element.id) { index, card in
                Group {
                  if isMusicMode || card.isMusic {
                    TVSquareCardView(
                      title: card.title,
                      subtitle: card.subtitle ?? card.year,
                      imageURL: card.posterURL ?? card.backdropURL,
                      size: isMusicMode ? 316 : 262,
                      onFocusChanged: { focused in
                        if focused {
                          focusedBackdropURL = card.backdropURL ?? card.posterURL
                        }
                      }
                    ) {
                      onOpenDetail(card)
                    }
                  } else {
                    TVPosterCardView(
                      card: card,
                      width: 262,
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
                .onAppear {
                  if nextOffset != nil, !isLoading, !isLoadingMore, !loadMoreFailed,
                    index >= max(items.count - 12, 0)
                  {
                    Task { await loadPage(reset: false) }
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
            } else if loadMoreFailed && nextOffset != nil {
              HStack {
                Spacer()
                Button("加载失败，重试下一页") { Task { await loadPage(reset: false) } }
                  .buttonStyle(
                    TVPillButtonStyle(variant: .glass, horizontalPadding: 24, verticalPadding: 12))
                Spacer()
              }
              .padding(.vertical, 16)
            }
          }
        }
        .padding(.horizontal, 84)
        .padding(.top, 64)
        .padding(.bottom, 100)
        .background(alignment: .bottom) { tvLibraryPaginationTrigger }
      }
      .coordinateSpace(name: Self.scrollCoordinateSpace)
      .onGeometryChange(for: CGFloat.self) { geometry in
        geometry.size.height
      } action: { height in
        viewportHeight = height
      }
      .ignoresSafeArea(edges: .top)
    }
    .onExitCommand {
      onBack()
    }
    .task {
      await bootstrap()
    }
  }

  private func bootstrap() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    errorMessage = nil
    do {
      let clients = servers.isEmpty ? try await api.fetchMediaServerClients() : servers
      availableServers = clients
      if selectedServer.isEmpty {
        selectedServer = !initialServer.isEmpty ? initialServer : (clients.first?.name ?? "")
      }
      await loadLibrariesAndFirstPage()
    } catch {
      errorMessage = error.localizedDescription
      isLoading = false
    }
  }

  private func loadLibrariesAndFirstPage() async {
    guard let api = TVMediaAPI.current(), !selectedServer.isEmpty else {
      isLoading = false
      return
    }
    do {
      let libs = try await api.fetchLibraries(server: selectedServer)
      libraries = libs
      if let initialLibrary,
        let matched = libs.first(where: { $0.libraryID == initialLibrary.libraryID })
      {
        selectedLibrary = matched
      } else if selectedLibrary == nil || !libs.contains(where: { $0.id == selectedLibrary?.id }) {
        selectedLibrary = libs.first
      }
      await loadPage(reset: true)
    } catch {
      errorMessage = error.localizedDescription
      isLoading = false
    }
  }

  private func loadPage(reset: Bool, offset: Int? = nil) async {
    guard let api = TVMediaAPI.current(), !selectedServer.isEmpty else { return }
    let start: Int
    if reset {
      requestID = UUID()
      start = 0
      currentOffset = 0
      nextOffset = nil
      isLoading = true
      isLoadingMore = false
      loadMoreFailed = false
      errorMessage = nil
    } else {
      guard !isLoading, !isLoadingMore, let target = offset ?? nextOffset else { return }
      start = target
      isLoadingMore = true
      loadMoreFailed = false
    }
    let id = requestID
    let server = selectedServer
    let library = selectedLibrary
    let sort = selectedSort
    let played = isMusicMode ? .all : selectedPlayed
    defer {
      if requestID == id {
        isLoading = false
        isLoadingMore = false
      }
    }
    do {
      let res = try await api.browseMediaServer(
        server: server,
        libraryID: library?.libraryID,
        itemType: MediaServerItemKind.libraryBrowseItemType(for: library?.type),
        sort: sort,
        played: played,
        startIndex: start,
        limit: pageSize
      )
      guard !Task.isCancelled, requestID == id, selectedServer == server,
        selectedLibrary?.id == library?.id, selectedSort == sort
      else { return }
      if reset { items = [] }
      var seen = Set(items.map(\.id))
      items.append(contentsOf: res.items.filter { seen.insert($0.id).inserted })
      currentOffset = start
      nextOffset = res.nextOffset
      totalCount = res.total
    } catch {
      if requestID == id, !Task.isCancelled {
        if reset {
          errorMessage = error.localizedDescription
        } else {
          loadMoreFailed = true
        }
      }
    }
  }

  @ViewBuilder
  private var tvLibraryPaginationTrigger: some View {
    if let next = nextOffset, !isLoading, !isLoadingMore, !loadMoreFailed, !items.isEmpty {
      let height = viewportHeight
      Color.clear
        .frame(height: 1)
        .accessibilityHidden(true)
        .onGeometryChange(for: Bool.self) { geometry in
          let bottom = geometry.frame(in: .named(Self.scrollCoordinateSpace)).maxY
          return height > 0 && bottom >= 0 && bottom <= height + 320
        } action: { reachedEnd in
          if reachedEnd {
            Task { await loadPage(reset: false) }
          }
        }
        .id("\(requestID.uuidString)-\(next)")
    }
  }
}
