import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 片库顶栏切换菜单中的媒体服务器候选项（含本地媒体库）。
struct NativeLibraryServerOption: Identifiable, Hashable {
  var id: String { name }
  let name: String
  let type: String?
}

/// 单个媒体库对应的最新入库横栏投影：记录来源分库元信息，供点击「全部」直达该分库浏览页。
struct NativeLibraryLatestShelf: Identifiable {
  let id: String
  let provider: NativeDiscoverProvider
  let rail: NativeDiscoverRail
}

/// 片库首页只消费媒体服务器投影数据，不耦合公网发现与榜单状态。
struct NativeLibraryHomeContent {
  let servers: [NativeLibraryServerOption]
  let continueWatching: [NativeDiscoverProgress]
  let providers: [NativeDiscoverProvider]
  let libraryLatestShelves: [NativeLibraryLatestShelf]
  let fallbackLatestRail: NativeDiscoverRail?
  let favoritesRail: NativeDiscoverRail?
  let isLoading: Bool
  let loadFailed: Bool

  init(
    servers: [NativeLibraryServerOption] = [],
    continueWatching: [NativeDiscoverProgress] = [],
    providers: [NativeDiscoverProvider] = [],
    libraryLatestShelves: [NativeLibraryLatestShelf] = [],
    fallbackLatestRail: NativeDiscoverRail? = nil,
    favoritesRail: NativeDiscoverRail? = nil,
    isLoading: Bool = false,
    loadFailed: Bool = false
  ) {
    self.servers = servers
    self.continueWatching = continueWatching
    self.providers = providers
    self.libraryLatestShelves = libraryLatestShelves
    self.fallbackLatestRail = fallbackLatestRail
    self.favoritesRail = favoritesRail
    self.isLoading = isLoading
    self.loadFailed = loadFailed
  }
}

/// 原生「片库」影院主页面：按「继续观看 → 我的收藏 → 我的媒体库 → 各分库最新入库」层级排布，
/// 顶栏右上角显示当前媒体服务器图标并支持在所有已启用服务器（含本地媒体库）间无缝切换。
@MainActor
struct NativeLibraryHomePage: View {
  let session: NativeSession
  let snapshot: NativeSessionSnapshot
  let content: NativeLibraryHomeContent
  let selectedServer: String
  let currentLanguage: AppLanguage
  let artwork: (String?, NativeDiscoverArtworkRole, Bool, String?) -> AnyView
  let onSelectServer: (String) -> Void
  let onOpenProvider: (NativeDiscoverProvider) -> Void
  let onOpenAllLibraries: (String) -> Void
  let onOpenMedia: (NativeDiscoverMedia, String?) -> Void
  let onOpenRail: (NativeDiscoverRail) -> Void
  let onPlayContinueWatching: (NativeDiscoverProgress) -> Void
  let onOpenContinueWatchingDetail: (NativeDiscoverProgress, String?) -> Void
  let onToggleFavorite: (NativeDiscoverMedia) -> Void
  let onTogglePlayed: (NativeDiscoverMedia, Bool) -> Void
  let onDeleteItem: (NativeDiscoverMedia) -> Void
  let onOpenMediaServersManage: (() -> Void)?
  let onLoadMoreRail: (String) -> Void
  let loadingRailIDs: Set<String>
  let zoomNamespace: Namespace.ID?
  var scrollToTopToken: Int = 0
  let onRefresh: () async -> Void
  let onRetry: () -> Void

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var containerWidth: CGFloat = 0

  private func t(_ key: String) -> String {
    L10n.text(key, language: currentLanguage)
  }

  private func formatted(_ key: String, _ arguments: CVarArg...) -> String {
    String(
      format: t(key),
      locale: Locale(identifier: currentLanguage.rawValue),
      arguments: arguments
    )
  }

  /// 汇总所有可切换媒体服务器（优先使用后端 `/mediaserver/clients` 顺序，含本地媒体库；缺失时从分库/在看兜底推导）。
  private var serverOptions: [NativeLibraryServerOption] {
    var seen = Set<String>()
    var list: [NativeLibraryServerOption] = []
    for option in content.servers {
      guard !option.name.isEmpty, seen.insert(option.name).inserted else { continue }
      list.append(option)
    }
    for provider in content.providers {
      if let server = provider.server, !server.isEmpty, seen.insert(server).inserted {
        list.append(NativeLibraryServerOption(name: server, type: provider.serverType))
      }
    }
    for progress in content.continueWatching {
      let server = progress.server ?? progress.media.mediaServerName
      if let server, !server.isEmpty, seen.insert(server).inserted {
        list.append(NativeLibraryServerOption(name: server, type: nil))
      }
    }
    return list
  }

  private var activeServerOption: NativeLibraryServerOption? {
    serverOptions.first(where: { $0.name == selectedServer }) ?? serverOptions.first
  }

  private var activeServer: String {
    activeServerOption?.name ?? ""
  }

  private var resolvedActiveServerType: String {
    guard let option = activeServerOption else { return "mediaserver" }
    if option.name == LocalPlaybackOutbox.server { return "local" }
    if let type = option.type, !type.isEmpty { return type }
    return serverType(for: option.name)
  }

  private var filteredContinueWatching: [NativeDiscoverProgress] {
    guard !activeServer.isEmpty else { return content.continueWatching }
    return content.continueWatching.filter {
      ($0.server ?? $0.media.mediaServerName) == activeServer
    }
  }

  private var filteredProviders: [NativeDiscoverProvider] {
    guard !activeServer.isEmpty else { return content.providers }
    return content.providers.filter { $0.server == activeServer }
  }

  private var filteredLatestShelves: [NativeLibraryLatestShelf] {
    let candidates = content.libraryLatestShelves.filter { !$0.rail.items.isEmpty }
    guard !activeServer.isEmpty else { return candidates }
    return candidates.filter { $0.provider.server == activeServer }
  }

  private var filteredFallbackLatest: NativeDiscoverRail? {
    guard filteredLatestShelves.isEmpty, let rail = content.fallbackLatestRail else { return nil }
    let items =
      activeServer.isEmpty
      ? rail.items
      : rail.items.filter { $0.mediaServerName == activeServer }
    guard !items.isEmpty else { return nil }
    return NativeDiscoverRail(
      id: rail.id,
      title: rail.title,
      items: items,
      hasMore: rail.hasMore && activeServer.isEmpty,
      style: rail.style,
      nextPage: rail.nextPage
    )
  }

  private var filteredFavorites: NativeDiscoverRail? {
    guard let rail = content.favoritesRail else { return nil }
    let items =
      activeServer.isEmpty
      ? rail.items
      : rail.items.filter { $0.mediaServerName == activeServer }
    guard !items.isEmpty else { return nil }
    return NativeDiscoverRail(
      id: rail.id,
      title: rail.title,
      items: items,
      hasMore: rail.hasMore && activeServer.isEmpty,
      style: rail.style,
      nextPage: rail.nextPage
    )
  }

  private var hasAnyVisibleContent: Bool {
    !filteredContinueWatching.isEmpty
      || !filteredProviders.isEmpty
      || !filteredLatestShelves.isEmpty
      || filteredFallbackLatest != nil
      || filteredFavorites != nil
  }

  private var effectiveWidth: CGFloat {
    NativeDeviceLayout.resolvedContainerWidth(containerWidth)
  }

  private var horizontalMargin: CGFloat {
    NativeDeviceLayout.horizontalMargin(for: effectiveWidth)
  }

  private var posterWidth: CGFloat {
    NativeDeviceLayout.discoverPosterWidth(
      for: effectiveWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
  }

  private var cardWidth: CGFloat {
    NativeDeviceLayout.discoverCardWidth(
      for: effectiveWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
  }

  private var cardHeight: CGFloat {
    (cardWidth * 9 / 16).rounded()
  }

  private var compactCardWidth: CGFloat {
    NativeDeviceLayout.discoverCompactCardWidth(
      for: effectiveWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
  }

  private var compactCardHeight: CGFloat {
    NativeDeviceLayout.discoverCompactCardHeight(
      for: effectiveWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
  }

  private var legacyHorizontalPadding: CGFloat {
    if #available(iOS 17, *) { return 0 }
    return horizontalMargin
  }

  private func serverType(for server: String) -> String {
    if let match = content.providers.first(where: { $0.server == server })?.serverType,
      !match.isEmpty
    {
      return match
    }
    return server == LocalPlaybackOutbox.server ? "local" : server
  }

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollViewReader { scrollProxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 26) {
            Color.clear.frame(height: 0).id("native-library-scroll-top")
            if !hasAnyVisibleContent && content.isLoading {
              librarySkeletonView
                .transition(.opacity)
            } else if !hasAnyVisibleContent {
              emptyStateCard
                .padding(.horizontal, horizontalMargin)
                .padding(.top, 20)
            } else {
              if !filteredContinueWatching.isEmpty {
                continueWatchingSection
              }
              if let favorites = filteredFavorites {
                compactFavoritesRail(favorites) {
                  onOpenRail(favorites)
                }
              }
              if !filteredProviders.isEmpty {
                myLibrariesSection
              }
              if !filteredLatestShelves.isEmpty {
                ForEach(filteredLatestShelves) { shelf in
                  latestLibraryRail(shelf)
                }
              } else if let fallback = filteredFallbackLatest {
                posterRail(fallback, titleOverride: t("最新入库")) {
                  onOpenRail(fallback)
                }
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.top, 10)
          .padding(.bottom, 36)
        }
        .nativeTrackContainerWidth($containerWidth)
        .scrollIndicators(.hidden)
        .refreshable {
          await Task { @MainActor in
            await onRefresh()
          }.value
        }
        .modifier(NativeSoftTopScrollEdge())
        .onChange(of: scrollToTopToken) { _ in
          if reduceMotion {
            scrollProxy.scrollTo("native-library-scroll-top", anchor: .top)
          } else {
            withAnimation(.easeOut(duration: 0.28)) {
              scrollProxy.scrollTo("native-library-scroll-top", anchor: .top)
            }
          }
        }
        .accessibilityIdentifier("native-library-home-page")
      }
    }
    .navigationTitle(t("片库"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      if !serverOptions.isEmpty {
        ToolbarItem(placement: .topBarTrailing) {
          serverSwitcherMenu
        }
      }
    }
  }

  // MARK: - 顶部服务器切换菜单（图标直接标识当前媒体服务器，含本地媒体库）

  private var serverSwitcherMenu: some View {
    Menu {
      ForEach(serverOptions) { client in
        let label = client.name == LocalPlaybackOutbox.server ? t("本地") : client.name
        Button {
          guard client.name != activeServer else { return }
          onSelectServer(client.name)
        } label: {
          if client.name == activeServer {
            Label(label, systemImage: "checkmark")
          } else {
            Text(label)
          }
        }
      }
    } label: {
      NativeBrandIcon(
        kind: .mediaServer,
        type: resolvedActiveServerType,
        size: 22,
        cornerRadius: 5.5
      )
    }
    .accessibilityLabel(t("切换媒体服务器"))
    .accessibilityIdentifier("native-library-server-switcher")
  }

  // MARK: - 1. 继续观看

  private var continueWatchingSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      sectionHeader(t("继续观看"), action: nil)
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 13) {
          ForEach(filteredContinueWatching) { item in
            let zoomSourceID = "library-cw|\(item.id)"
            Button {
              onPlayContinueWatching(item)
            } label: {
              VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomLeading) {
                  artwork(item.media.posterReference, .continueWatching, item.media.useCookies, nil)
                    .aspectRatio(16.0 / 9.0, contentMode: .fill)
                    .frame(width: cardWidth, height: cardHeight)
                    .clipped()
                  LinearGradient(
                    colors: [.clear, .black.opacity(0.72)],
                    startPoint: .center,
                    endPoint: .bottom
                  )
                  VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .bottom, spacing: 8) {
                      Text(item.progressLabel(language: currentLanguage))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                      Spacer(minLength: 4)
                      Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: 0.6)
                        .frame(width: 24, height: 24)
                        .background {
                          Circle()
                            .fill(.ultraThinMaterial)
                            .overlay { Circle().fill(Color.black.opacity(0.28)) }
                            .overlay { Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.6) }
                        }
                        .accessibilityHidden(true)
                    }
                    GeometryReader { bar in
                      ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.26))
                        Capsule().fill(.white.opacity(0.94))
                          .frame(width: bar.size.width * item.normalizedProgress)
                      }
                    }
                    .frame(height: 3)
                  }
                  .padding(.horizontal, 11)
                  .padding(.bottom, 10)
                }
                .frame(width: cardWidth, height: cardHeight)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay {
                  RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
                }
                .nativeMediaZoomSource(id: zoomSourceID, in: zoomNamespace, cornerRadius: 15)
                Text(item.media.title)
                  .font(.subheadline.weight(.medium))
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                if let detail = item.media.detail, !detail.isEmpty {
                  Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
              }
              .frame(width: cardWidth, alignment: .leading)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
              Button {
                onOpenContinueWatchingDetail(item, zoomSourceID)
              } label: {
                Label(t("查看详情"), systemImage: "info.circle")
              }
              mediaContextMenuItems(for: item.media)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
              formatted(
                "继续观看，%@，%@",
                item.media.title,
                item.progressLabel(language: currentLanguage)
              )
            )
            .accessibilityIdentifier("native-library-continue-\(item.id)")
          }
        }
        .padding(.horizontal, legacyHorizontalPadding)
      }
      .modifier(NativeLibraryHorizontalMargins(horizontal: horizontalMargin))
      .scrollIndicators(.hidden)
    }
  }

  // MARK: - 2. 我的收藏（紧凑 16:9 横向卡片）

  private func compactFavoritesRail(
    _ rail: NativeDiscoverRail,
    onSeeAll: @escaping () -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      sectionHeader(t("我的收藏"), action: onSeeAll)
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 11) {
          ForEach(Array(rail.items.enumerated()), id: \.element.id) { index, item in
            let zoomSourceID = "library-rail|\(rail.id)|\(item.id)"
            Button {
              onOpenMedia(item, zoomSourceID)
            } label: {
              compactLandscapeFavoriteCard(item, zoomSourceID: zoomSourceID)
            }
            .buttonStyle(.plain)
            .contextMenu {
              mediaContextMenuItems(for: item)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("native-library-item-\(rail.id)-\(item.id)")
            .onAppear {
              if rail.hasMore && !loadingRailIDs.contains(rail.id)
                && index >= max(rail.items.count - 3, 0)
              {
                onLoadMoreRail(rail.id)
              }
            }
          }
          if loadingRailIDs.contains(rail.id) {
            ProgressView()
              .tint(.primary)
              .frame(width: 48, height: compactCardHeight)
          }
        }
        .padding(.horizontal, legacyHorizontalPadding)
      }
      .modifier(NativeLibraryHorizontalMargins(horizontal: horizontalMargin))
      .scrollIndicators(.hidden)
    }
  }

  private func compactLandscapeFavoriteCard(
    _ item: NativeDiscoverMedia, zoomSourceID: String
  ) -> some View {
    let fallbackSymbol = Self.artworkFallbackSymbol(for: item, forceMusic: false)
    let artworkRef =
      (item.backdropReference?.isEmpty == false ? item.backdropReference : nil)
      ?? item.posterReference
    return VStack(alignment: .leading, spacing: 6) {
      artwork(artworkRef, .continueWatching, item.useCookies, fallbackSymbol)
        .aspectRatio(16.0 / 9.0, contentMode: .fill)
        .frame(width: compactCardWidth, height: compactCardHeight)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.primary.opacity(0.10), lineWidth: 0.6)
        }
        .nativeMediaZoomSource(id: zoomSourceID, in: zoomNamespace, cornerRadius: 12)
      Text(item.title)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary.opacity(0.95))
        .lineLimit(1)
      if let caption = favoriteCaption(for: item) {
        Text(caption)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .frame(width: compactCardWidth, alignment: .leading)
    .contentShape(Rectangle())
  }

  private func favoriteCaption(for item: NativeDiscoverMedia) -> String? {
    let yearText = item.year?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let detailText = item.detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let fallbackType: String = {
      let raw = (item.mediaServerItemType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
      if raw == "series" || raw == "tv" || raw == "电视剧" { return t("电视剧") }
      if raw == "movie" || raw == "电影" { return t("电影") }
      if Self.isMusicMedia(item) { return t("音乐") }
      return ""
    }()
    let second = !detailText.isEmpty && detailText != yearText ? detailText : fallbackType
    let parts = [yearText, second].filter { !$0.isEmpty }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  // MARK: - 3. 我的媒体库（分库横滑入口）

  private var myLibrariesSection: some View {
    let showServerBadge = false
    return VStack(alignment: .leading, spacing: 12) {
      sectionHeader(t("我的媒体库")) {
        onOpenAllLibraries(activeServer)
      }
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 12) {
          ForEach(filteredProviders) { provider in
            Button {
              onOpenProvider(provider)
            } label: {
              providerCard(provider, showServerBadge: showServerBadge)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("native-library-provider-\(provider.id)")
          }
        }
        .padding(.horizontal, legacyHorizontalPadding)
      }
      .modifier(NativeLibraryHorizontalMargins(horizontal: horizontalMargin))
      .scrollIndicators(.hidden)
    }
  }

  private func providerCard(
    _ provider: NativeDiscoverProvider, showServerBadge: Bool
  ) -> some View {
    let isLocal = provider.server == LocalPlaybackOutbox.server
    let serverLabel =
      provider.server.map { $0 == LocalPlaybackOutbox.server ? t("本地") : $0 } ?? ""
    let showBottomTitle = isLocal || provider.artworkReference == nil
    let fallbackSymbol = Self.libraryFallbackSymbol(for: provider)
    return VStack(alignment: .leading, spacing: 7) {
      ZStack {
        artwork(provider.artworkReference, .provider, provider.useCookies, fallbackSymbol)
          .frame(width: cardWidth, height: cardHeight)
          .clipped()

        if showBottomTitle {
          VStack(spacing: 0) {
            Spacer(minLength: 0)
            LinearGradient(
              colors: [.clear, Color.black.opacity(0.76)],
              startPoint: .top,
              endPoint: .bottom
            )
            .frame(height: 54)
          }
          .allowsHitTesting(false)
        }

        VStack {
          HStack(alignment: .top) {
            if showServerBadge, !serverLabel.isEmpty {
              HStack(spacing: 4) {
                NativeBrandIcon(
                  kind: .mediaServer,
                  type: isLocal
                    ? "local" : (provider.serverType ?? provider.server ?? "mediaserver"),
                  size: 14,
                  cornerRadius: 4
                )
                Text(serverLabel)
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(.white)
                  .lineLimit(1)
              }
              .padding(.horizontal, 7)
              .padding(.vertical, 3.5)
              .background {
                Capsule()
                  .fill(.ultraThinMaterial)
                  .overlay { Capsule().fill(Color.black.opacity(0.42)) }
                  .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.6) }
              }
            }
            Spacer(minLength: 4)
            if let count = provider.itemCount {
              Text(count.formatted(.number))
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background {
                  Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay { Capsule().fill(Color.black.opacity(0.36)) }
                    .overlay { Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.6) }
                }
            }
          }
          .padding(8)
          Spacer(minLength: 0)
          if showBottomTitle {
            HStack {
              Text(provider.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.bottom, 9)
          }
        }
      }
      .frame(width: cardWidth, height: cardHeight)
      .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
          .strokeBorder(.primary.opacity(0.12), lineWidth: 0.6)
      }

      if !showBottomTitle {
        Text(provider.name)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.primary.opacity(0.94))
          .lineLimit(1)
      }
    }
    .frame(width: cardWidth, alignment: .leading)
    .contentShape(Rectangle())
  }

  // MARK: - 3. 按分库拆行展示最新入库（Emby 风格）

  private func latestLibraryRail(_ shelf: NativeLibraryLatestShelf) -> some View {
    let title = formatted("最新 · %@", shelf.provider.name)
    return posterRail(shelf.rail, titleOverride: title) {
      onOpenProvider(shelf.provider)
    }
  }

  // MARK: - 通用海报/专辑横栏

  private func posterRail(
    _ rail: NativeDiscoverRail,
    titleOverride: String,
    onSeeAll: @escaping () -> Void
  ) -> some View {
    let musicCount = rail.items.filter(Self.isMusicMedia).count
    let isSquareRail =
      rail.style == .square || (!rail.items.isEmpty && musicCount * 2 >= rail.items.count)
    return VStack(alignment: .leading, spacing: 12) {
      sectionHeader(titleOverride, action: onSeeAll)
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 11) {
          ForEach(Array(rail.items.enumerated()), id: \.element.id) { index, item in
            let zoomSourceID = "library-rail|\(rail.id)|\(item.id)"
            Button {
              onOpenMedia(item, zoomSourceID)
            } label: {
              if isSquareRail {
                squarePosterCard(item, zoomSourceID: zoomSourceID)
              } else {
                verticalPosterCard(item, zoomSourceID: zoomSourceID)
              }
            }
            .buttonStyle(.plain)
            .contextMenu {
              mediaContextMenuItems(for: item)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("native-library-item-\(rail.id)-\(item.id)")
            .onAppear {
              if rail.hasMore && !loadingRailIDs.contains(rail.id)
                && index >= max(rail.items.count - 3, 0)
              {
                onLoadMoreRail(rail.id)
              }
            }
          }
          if loadingRailIDs.contains(rail.id) {
            ProgressView()
              .tint(.primary)
              .frame(width: 48, height: 156)
          }
        }
        .padding(.horizontal, legacyHorizontalPadding)
      }
      .modifier(NativeLibraryHorizontalMargins(horizontal: horizontalMargin))
      .scrollIndicators(.hidden)
    }
  }

  private func verticalPosterCard(
    _ item: NativeDiscoverMedia, zoomSourceID: String
  ) -> some View {
    let fallbackSymbol = Self.artworkFallbackSymbol(for: item, forceMusic: false)
    return VStack(alignment: .center, spacing: 6) {
      artwork(item.posterReference, .poster, item.useCookies, fallbackSymbol)
        .frame(width: posterWidth, height: posterWidth * 1.5)
        .clipped()
        .clipShape(.rect(cornerRadius: 13))
        .overlay {
          RoundedRectangle(cornerRadius: 13, style: .continuous)
            .strokeBorder(.primary.opacity(0.10), lineWidth: 0.5)
        }
        .overlay(alignment: .topTrailing) {
          if let state = item.watchState {
            NativeMediaWatchStateBadge(state: state)
              .id(state)
              .padding(6)
          }
        }
        .nativeMediaZoomSource(id: zoomSourceID, in: zoomNamespace, cornerRadius: 13)
      Text(item.title)
        .font(.footnote.weight(.medium))
        .foregroundStyle(.primary.opacity(0.95))
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        .frame(maxWidth: .infinity, alignment: .center)
      if let caption = posterCaption(for: item) {
        Text(caption)
          .font(.caption)
          .foregroundStyle(.primary.opacity(0.58))
          .lineLimit(1)
      }
    }
    .multilineTextAlignment(.center)
    .frame(width: posterWidth, alignment: .center)
    .contentShape(Rectangle())
  }

  private func squarePosterCard(
    _ item: NativeDiscoverMedia, zoomSourceID: String
  ) -> some View {
    let side = max(posterWidth + 14, 122)
    let fallbackSymbol = Self.artworkFallbackSymbol(for: item, forceMusic: true)
    return VStack(alignment: .leading, spacing: 6) {
      artwork(item.posterReference, .poster, item.useCookies, fallbackSymbol)
        .frame(width: side, height: side)
        .clipped()
        .clipShape(.rect(cornerRadius: 14))
        .overlay {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(.primary.opacity(0.10), lineWidth: 0.5)
        }
        .nativeMediaZoomSource(id: zoomSourceID, in: zoomNamespace, cornerRadius: 14)
      Text(item.title)
        .font(.footnote.weight(.medium))
        .foregroundStyle(.primary.opacity(0.95))
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
      let captionParts = [item.detail, item.year]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      let caption = captionParts.reduce(into: [String]()) { acc, part in
        if !acc.contains(part) { acc.append(part) }
      }.joined(separator: " · ")
      if !caption.isEmpty {
        Text(caption)
          .font(.caption)
          .foregroundStyle(.primary.opacity(0.58))
          .lineLimit(1)
      }
    }
    .frame(width: side, alignment: .leading)
    .contentShape(Rectangle())
  }

  private func posterCaption(for item: NativeDiscoverMedia) -> String? {
    if let year = item.year, !year.isEmpty { return year }
    if let detail = item.detail, !detail.isEmpty { return detail }
    return nil
  }

  /// 判断媒体条目是否属于音乐专辑、曲目或艺人，用于决定 1:1 封面卡片与音乐占位图标。
  private static func isMusicMedia(_ item: NativeDiscoverMedia) -> Bool {
    let raw = (item.mediaServerItemType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    if MediaServerItemKind(rawItemType: raw).isMusic { return true }
    return [
      "music", "音乐", "audio", "musicalbum", "music_album", "album", "track", "song",
      "musicartist", "artist", "musicvideo", "playlist", "音频", "音乐专辑",
    ].contains(raw)
  }

  /// 按媒体库类型与名称语义返回清晰的缺图占位图标，避免音乐/剧集/电影统一退回服务器机架图标。
  private static func libraryFallbackSymbol(for provider: NativeDiscoverProvider) -> String {
    let rawType = (provider.libraryType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let rawName = provider.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let combined = "\(rawType) \(rawName)"
    if ["music", "audio", "musicvideos", "songs", "albums"].contains(rawType)
      || combined.contains("music") || combined.contains("audio")
      || combined.contains("音乐") || combined.contains("音频")
      || combined.contains("歌曲") || combined.contains("专辑")
    {
      return "music.note"
    }
    if ["movie", "movies", "film"].contains(rawType)
      || combined.contains("movie") || combined.contains("电影")
      || combined.contains("影片") || combined.contains("院线")
    {
      return "film"
    }
    if ["tv", "tvshows", "series", "show", "shows", "episode", "anime", "animation"].contains(
      rawType)
      || combined.contains("tvshow") || combined.contains("series")
      || combined.contains("电视剧") || combined.contains("剧集")
      || combined.contains("动漫") || combined.contains("动画")
      || combined.contains("番剧") || combined.contains("综艺")
      || combined.contains("纪录片") || rawName.hasSuffix("剧")
    {
      return "tv"
    }
    if ["photo", "photos", "homevideos", "picture"].contains(rawType)
      || combined.contains("photo") || combined.contains("照片")
      || combined.contains("相册") || combined.contains("摄影")
    {
      return "photo.on.rectangle.angled"
    }
    if ["book", "books", "audiobook", "audiobooks"].contains(rawType)
      || combined.contains("book") || combined.contains("电子书")
      || combined.contains("图书") || combined.contains("有声书")
    {
      return "book.closed"
    }
    return "play.rectangle.on.rectangle"
  }

  /// 按媒体类型提供精准缺图占位图标（音乐专辑用唱片、单曲用音符、剧集用电视），避免音乐显示电影胶片。
  private static func artworkFallbackSymbol(
    for item: NativeDiscoverMedia, forceMusic: Bool
  ) -> String? {
    let kind = MediaServerItemKind(rawItemType: item.mediaServerItemType)
    if kind.isMusic { return kind.artworkFallbackSymbol }
    if forceMusic || isMusicMedia(item) { return "opticaldisc" }
    if let raw = item.mediaServerItemType,
      !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return kind.artworkFallbackSymbol
    }
    return nil
  }

  @ViewBuilder
  private func mediaContextMenuItems(for item: NativeDiscoverMedia) -> some View {
    if item.mediaServerItemID != nil {
      Button {
        onToggleFavorite(item)
      } label: {
        Label(
          t(item.isFavorited ? "取消收藏" : "添加收藏"),
          systemImage: item.isFavorited ? "heart.slash" : "heart"
        )
      }
      let isWatched = item.watchState?.showsWatchedBadge == true
      Button {
        onTogglePlayed(item, !isWatched)
      } label: {
        Label(
          t(isWatched ? "标记为未观看" : "标记为已观看"),
          systemImage: isWatched ? "circle" : "checkmark.circle"
        )
      }
      if item.mediaServerName != LocalPlaybackOutbox.server {
        Divider()
        Button(role: .destructive) {
          onDeleteItem(item)
        } label: {
          Label(t("删除"), systemImage: "trash")
        }
      }
    }
  }

  private func sectionHeader(_ title: String, action: (() -> Void)?) -> some View {
    HStack(alignment: .center, spacing: 10) {
      Text(title)
        .font(.title3.weight(.bold))
        .foregroundStyle(.primary)
        .lineLimit(1)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 8)
      if let action {
        Button(action: action) {
          HStack(spacing: 3) {
            Text(t("全部"))
              .font(.subheadline.weight(.medium))
            Image(systemName: "chevron.right")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(.secondary)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, horizontalMargin)
  }

  // MARK: - 骨架与空态

  private var librarySkeletonView: some View {
    VStack(alignment: .leading, spacing: 24) {
      VStack(alignment: .leading, spacing: 12) {
        NativeSkeletonBlock(width: 96, height: 20, cornerRadius: 6)
          .padding(.horizontal, horizontalMargin)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 12) {
            ForEach(0..<3, id: \.self) { _ in
              VStack(alignment: .leading, spacing: 7) {
                NativeSkeletonBlock(width: cardWidth, height: cardHeight, cornerRadius: 15)
                NativeSkeletonBlock(width: cardWidth * 0.65, height: 14, cornerRadius: 5)
              }
            }
          }
          .padding(.horizontal, horizontalMargin)
        }
        .allowsHitTesting(false)
      }

      ForEach(0..<2, id: \.self) { _ in
        VStack(alignment: .leading, spacing: 12) {
          NativeSkeletonBlock(width: 112, height: 20, cornerRadius: 6)
            .padding(.horizontal, horizontalMargin)
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 11) {
              ForEach(0..<4, id: \.self) { _ in
                VStack(spacing: 6) {
                  NativeSkeletonBlock(
                    width: posterWidth, height: posterWidth * 1.5, cornerRadius: 13)
                  NativeSkeletonBlock(width: posterWidth * 0.72, height: 12, cornerRadius: 5)
                }
              }
            }
            .padding(.horizontal, horizontalMargin)
          }
          .allowsHitTesting(false)
        }
      }
    }
    .nativeSkeletonShimmer()
  }

  private var emptyStateCard: some View {
    CinematicPanel(padding: 24, cornerRadius: 22) {
      VStack(spacing: 14) {
        Image(systemName: "play.rectangle.on.rectangle")
          .font(.system(size: 36, weight: .light))
          .foregroundStyle(appearance.accentColor)
          .accessibilityHidden(true)

        Text(
          t(
            content.loadFailed
              ? "无法加载片库内容"
              : (serverOptions.isEmpty ? "尚未连接媒体服务器" : "暂无可用媒体库")
          )
        )
        .font(.headline)
        .foregroundStyle(.primary)
        .multilineTextAlignment(.center)

        Text(t("请确认已连接媒体服务器并完成片库同步，或下拉重试。"))
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)

        HStack(spacing: 10) {
          Button(action: onRetry) {
            Label(t(content.loadFailed ? "重试" : "重新加载"), systemImage: "arrow.clockwise")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(
                NativeTheme.onAccentForeground(
                  for: appearance.accentColor, colorScheme: colorScheme)
              )
              .padding(.horizontal, 18)
              .frame(minHeight: 44)
              .background(appearance.accentColor, in: Capsule())
          }
          .buttonStyle(.plain)

          if snapshot.user.isSuperuser, let onOpenMediaServersManage {
            Button(action: onOpenMediaServersManage) {
              Label(t("媒体服务器"), systemImage: "server.rack")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(NativeTheme.chipFill, in: Capsule())
                .overlay {
                  Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
                }
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.top, 4)
      }
      .frame(maxWidth: .infinity)
    }
    .frame(maxWidth: 560)
    .frame(maxWidth: .infinity)
  }
}

/// 横向轨道边缘出画：iOS 17+ 优先使用系统 contentMargins，低版本保留内部边距。
private struct NativeLibraryHorizontalMargins: ViewModifier {
  let horizontal: CGFloat

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 17, *) {
      content.contentMargins(.horizontal, horizontal, for: .scrollContent)
    } else {
      content
    }
  }
}
