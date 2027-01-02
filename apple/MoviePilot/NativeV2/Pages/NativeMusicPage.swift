import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生音乐探索页：支持热门专辑、近期新发、豆瓣音乐与本周榜单多来源浏览，直达专辑曲目与艺术家详情。
@MainActor
struct NativeMusicPage: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  /// 音乐探索分区来源。
  enum Feed: String, CaseIterable, Identifiable {
    case douban = "豆瓣音乐"
    case weekly = "本周榜单"
    case chartAlbums = "热门专辑"
    case freshReleases = "近期新发"

    /// 稳定分区键。
    var id: String { rawValue }
  }

  let session: NativeSession
  @State private var searchText = ""
  @State private var reloadToken = 0

  /// 深色紫玫瑰渐变背景与可复用音乐探索内容视图。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        NativeMusicExploreSection(
          session: session,
          searchText: searchText,
          reloadToken: reloadToken
        )
        .frame(maxWidth: 1200)
        .padding(.horizontal, NativeDeviceLayout.isIPad ? 24 : CinematicStyle.margin)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { reloadToken += 1 }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-music-scroll")
    }
    .navigationTitle("音乐探索")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .searchable(text: $searchText, prompt: "筛选专辑或艺人名称")
  }
}

/// 可嵌入「探索」页或独立「音乐探索」页的音乐榜单与专辑网格组件。
@MainActor
struct NativeMusicExploreSection: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @Environment(\.colorScheme) private var colorScheme
  let session: NativeSession
  var searchText: String = ""
  var reloadToken: Int = 0

  @State private var selectedFeed: NativeMusicPage.Feed = .douban
  @State private var items: [NativeMusicCardItem] = []
  @State private var isLoading = true
  @State private var isLoadingMore = false
  @State private var currentPage = 1
  @State private var hasMore = true
  @State private var loadFailed = false
  @State private var localReloadToken = 0
  @State private var containerWidth: CGFloat = 0

  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      feedBar
      if isLoading && items.isEmpty {
        NativePosterGridSkeletonView(
          columns: columns.count,
          count: columns.count * 3,
          aspectRatio: 1.0,
          cornerRadius: 12,
          horizontalSpacing: 13,
          inPanel: true
        )
        .transition(.opacity)
      } else if loadFailed && items.isEmpty {
        failureCard
      } else if filteredItems.isEmpty {
        emptyCard
      } else {
        LazyVGrid(columns: columns, spacing: 14) {
          ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
            NavigationLink {
              NativeMusicAlbumDetailPage(session: session, seed: item)
            } label: {
              albumCard(item)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-music-card-\(item.id)")
            .onAppear {
              if hasMore, !isLoading, !isLoadingMore,
                searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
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
            .padding(.vertical, 12)
        }
      }
    }
    .nativeTrackContainerWidth($containerWidth)
    .task(id: "\(selectedFeed.rawValue)|\(reloadToken)|\(localReloadToken)") {
      await load(forceRefresh: reloadToken > 0 || localReloadToken > 0)
    }
  }

  /// 随实时容器宽度自适应 2~5 列方形封面网格。
  private var columns: [GridItem] {
    let resolved = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let count = NativeDeviceLayout.squareGridCount(
      for: min(resolved, 1200), isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    return Array(repeating: GridItem(.flexible(), spacing: 13, alignment: .top), count: count)
  }

  /// 按关键字过滤后的音乐条目。
  private var filteredItems: [NativeMusicCardItem] {
    let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return items }
    return items.filter {
      $0.title.lowercased().contains(trimmed)
        || ($0.artist ?? "").lowercased().contains(trimmed)
    }
  }

  /// 顶部音乐来源胶囊切换栏。
  private var feedBar: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        ForEach(NativeMusicPage.Feed.allCases) { feed in
          let active = selectedFeed == feed
          Button {
            selectedFeed = feed
          } label: {
            NativeAdaptivePill(feed.rawValue, isSelected: active)
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(active ? .isSelected : [])
          .accessibilityIdentifier("native-music-feed-\(feed.rawValue)")
        }
      }
    }
    .scrollIndicators(.hidden)
  }

  /// 1:1 方形封面玻璃专辑卡。
  private func albumCard(_ item: NativeMusicCardItem) -> some View {
    CinematicPanel(padding: 10) {
      VStack(alignment: .leading, spacing: 8) {
        Color.clear
          .aspectRatio(1.0, contentMode: .fit)
          .overlay {
            NativeMediaArtwork(
              session: session, reference: item.coverReference, role: .poster, maximumWidth: 420,
              fallbackSymbol: "opticaldisc"
            )
          }
          .clipped()
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
          }
          .overlay(alignment: .topTrailing) {
            if let rating = item.ratingText {
              Text(rating)
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background { Capsule().fill(.black.opacity(0.64)) }
                .padding(6)
            }
          }
        Text(item.title)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)
        HStack(spacing: 6) {
          if let artist = item.artist, !artist.isEmpty {
            Text(artist)
              .font(.caption)
              .foregroundStyle(.primary.opacity(0.68))
              .lineLimit(1)
          }
          Spacer(minLength: 0)
          if let year = item.yearText {
            Text(year)
              .font(.caption2.monospacedDigit())
              .foregroundStyle(.primary.opacity(0.50))
          }
        }
      }
    }
  }

  /// 空态卡。
  private var emptyCard: some View {
    CinematicPanel {
      VStack(spacing: 10) {
        Image(systemName: "music.note.list")
          .font(.largeTitle)
          .foregroundStyle(.primary.opacity(0.55))
        Text("暂无音乐条目").font(.headline)
        Text("可切换其他音乐榜单或下拉刷新。").font(.footnote).foregroundStyle(.primary.opacity(0.65))
      }
      .frame(maxWidth: .infinity, minHeight: 150)
    }
  }

  /// 载入失败卡。
  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label("暂时无法载入音乐榜单", systemImage: "exclamationmark.triangle").font(.headline)
        Button("重试") { localReloadToken += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-music-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 构造指定音乐分区与页码的服务端端点。
  private func endpoint(for feed: NativeMusicPage.Feed, page: Int) throws -> APIEndpoint {
    let safePage = String(max(1, page))
    switch feed {
    case .douban:
      return try APIEndpoint(
        path: ["recommend", "music_douban"], query: [URLQueryItem(name: "page", value: safePage)])
    case .weekly:
      return try APIEndpoint(
        path: ["recommend", "music_weekly"], query: [URLQueryItem(name: "page", value: safePage)])
    case .chartAlbums:
      return try APIEndpoint(
        path: ["music", "explore"],
        query: [
          URLQueryItem(name: "mode", value: "chart"),
          URLQueryItem(name: "entity", value: "album"),
          URLQueryItem(name: "range_name", value: "this_month"),
          URLQueryItem(name: "media_source", value: "musicbrainz"),
          URLQueryItem(name: "count", value: "30"),
          URLQueryItem(name: "page", value: safePage),
        ])
    case .freshReleases:
      return try APIEndpoint(
        path: ["music", "explore"],
        query: [
          URLQueryItem(name: "mode", value: "fresh"),
          URLQueryItem(name: "days", value: "30"),
          URLQueryItem(name: "media_source", value: "musicbrainz"),
          URLQueryItem(name: "count", value: "30"),
          URLQueryItem(name: "page", value: safePage),
        ])
    }
  }

  /// 拉取当前所选音乐榜单首页；命中页面缓存时静默复用，下拉刷新强制重拉。
  private func load(forceRefresh: Bool = false) async {
    await policyStore.ensureLoaded()
    guard policyStore.isMusicEnabled else { return }
    let feed = selectedFeed
    let cacheKey = "music|\(feed.rawValue)"
    currentPage = 1
    isLoadingMore = false
    if !forceRefresh,
      let cached: [NativeMusicCardItem] = NativePageDataCache.shared.get(cacheKey, session: session)
    {
      items = cached
      hasMore = !cached.isEmpty
      isLoading = false
      loadFailed = false
      return
    }
    if items.isEmpty { isLoading = true }
    loadFailed = false
    defer { isLoading = false }
    do {
      let rows = try await session.request(
        try endpoint(for: feed, page: 1),
        as: [NativeMusicInfoRaw].self,
        requiring: .init(category: .discovery)
      ).value
      try Task.checkCancellation()
      guard selectedFeed == feed else { return }
      var seen: Set<String> = []
      let projected = rows.compactMap { $0.toCardItem() }.filter { seen.insert($0.id).inserted }
      items = projected
      currentPage = 1
      hasMore = !projected.isEmpty
      NativePageDataCache.shared.set(projected, for: cacheKey, session: session)
    } catch is CancellationError {
      return
    } catch {
      if items.isEmpty { loadFailed = true }
    }
  }

  /// 滚动至底部时自动翻页续载下一页音乐专辑并去重追加。
  private func loadNextPage() async {
    guard !isLoading, !isLoadingMore, hasMore else { return }
    let feed = selectedFeed
    let nextPage = currentPage + 1
    isLoadingMore = true
    defer { isLoadingMore = false }
    do {
      let rows = try await session.request(
        try endpoint(for: feed, page: nextPage),
        as: [NativeMusicInfoRaw].self,
        requiring: .init(category: .discovery)
      ).value
      try Task.checkCancellation()
      guard selectedFeed == feed else { return }
      var seen = Set(items.map(\.id))
      let additions = rows.compactMap { $0.toCardItem() }.filter { seen.insert($0.id).inserted }
      if additions.isEmpty {
        hasMore = false
      } else {
        items.append(contentsOf: additions)
        currentPage = nextPage
        hasMore = true
      }
    } catch is CancellationError {
      return
    } catch {
      return
    }
  }
}

/// 原生音乐专辑详情页：呈现 1:1 封面、艺人跳转、流派标签、音乐订阅操作与完整曲目列表。
@MainActor
struct NativeMusicAlbumDetailPage: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @Environment(\.colorScheme) private var colorScheme
  let session: NativeSession
  let seed: NativeMusicCardItem

  @State private var detail: NativeMusicAlbumRaw?
  @State private var isLoading = true
  @State private var isSubscribed = false
  @State private var isMutatingSubscribe = false
  @State private var showsCancelConfirm = false
  @State private var activeEditorTarget: NativeMusicSubscribeEditTarget?
  @State private var feedback: NativeMusicFeedback?

  /// 是否允许订阅。
  private var canSubscribe: Bool { session.user.allows(.init(category: .subscribe)) }

  /// 连续深色渐变、居中专辑封面、艺人入口、订阅/搜索操作与曲目玻璃面板。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          headerBlock
          actionBar
          if let feedback {
            feedbackBanner(feedback)
          }
          if isLoading && detail == nil {
            VStack(alignment: .leading, spacing: 10) {
              Text("曲目列表").font(.headline).accessibilityAddTraits(.isHeader)
              NativeCardListSkeletonView(count: 6, style: .trackList)
            }
            .transition(.opacity)
          } else {
            if let overview = resolvedOverview, !overview.isEmpty {
              CinematicPanel {
                VStack(alignment: .leading, spacing: 8) {
                  Text("简介").font(.headline)
                  Text(overview)
                    .font(.subheadline)
                    .foregroundStyle(.primary.opacity(0.82))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            if let tracks = detail?.tracks, !tracks.isEmpty {
              tracksSection(tracks)
            }
          }
        }
        .frame(maxWidth: 760)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-music-album-scroll")
    }
    .navigationTitle("专辑详情")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .nativeImmersiveHiddenTabBar()
    .task { await load() }
    .alert("取消音乐订阅", isPresented: $showsCancelConfirm) {
      Button("取消订阅", role: .destructive) { Task { await cancelSubscribe() } }
      Button("保留", role: .cancel) {}
    } message: {
      Text("确认取消订阅专辑「\(resolvedTitle)」吗？")
    }
    .sheet(item: $activeEditorTarget) { target in
      NativeSubscribeEditorSheet(
        session: session,
        subscribeID: target.subscribeID,
        title: target.title,
        onSaved: {
          NativePageDataCache.shared.remove("subscriptions|list", session: session)
          feedback = NativeMusicFeedback(isError: false, message: "专辑订阅规则已更新。")
        },
        onDeleted: {
          isSubscribed = false
          NativePageDataCache.shared.remove("subscriptions|list", session: session)
          feedback = NativeMusicFeedback(isError: false, message: "已取消专辑订阅。")
        }
      )
      .nativeAdaptiveSheetSizing()
    }
  }

  /// 专辑标题。
  private var resolvedTitle: String { detail?.title ?? seed.title }

  /// 艺人显示名。
  private var resolvedArtist: String? {
    detail?.artist ?? detail?.artists?.first ?? seed.artist
  }

  /// 首位艺术家 ID。
  private var primaryArtistID: String? {
    detail?.artistIDs?.first ?? seed.artistID
  }

  /// 封面 URL。
  private var resolvedCover: String? {
    detail?.coverURL ?? detail?.posterPath ?? seed.coverReference
  }

  /// 简介文本。
  private var resolvedOverview: String? { detail?.overview }

  /// 顶部居中封面、标题、可点击艺人入口与元信息胶囊。
  private var headerBlock: some View {
    VStack(spacing: 14) {
      NativeMediaArtwork(
        session: session, reference: resolvedCover, role: .poster, maximumWidth: 420,
        fallbackSymbol: "opticaldisc"
      )
      .frame(width: 210, height: 210)
      .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .strokeBorder(.primary.opacity(0.18), lineWidth: 0.7)
      }
      .shadow(color: .black.opacity(0.45), radius: 22, y: 10)

      VStack(spacing: 6) {
        Text(resolvedTitle)
          .font(.title2.bold())
          .foregroundStyle(.primary)
          .multilineTextAlignment(.center)
          .accessibilityIdentifier("native-music-album-title")
        if let artist = resolvedArtist, !artist.isEmpty {
          if let artistID = primaryArtistID, !artistID.isEmpty {
            NavigationLink {
              NativeMusicArtistDetailPage(
                session: session, artistID: artistID, artistName: artist, source: seed.mediaSource)
            } label: {
              HStack(spacing: 5) {
                Text(artist).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
              }
              .foregroundStyle(NativeTheme.brand)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-music-album-artist")
          } else {
            Text(artist)
              .font(.subheadline.weight(.medium))
              .foregroundStyle(.primary.opacity(0.76))
          }
        }
        HStack(spacing: 8) {
          if let year = detail?.year.map(String.init) ?? seed.yearText {
            metaChip(year)
          }
          if let kind = detail?.albumType, !kind.isEmpty {
            metaChip(kind)
          } else if isLoading && detail == nil {
            NativeSkeletonBlock(width: 56, height: 22, cornerRadius: 11)
              .nativeSkeletonShimmer()
          }
          if let trackCount = detail?.totalTracks ?? detail?.tracks?.count, trackCount > 0 {
            metaChip("\(trackCount) 首曲目")
          } else if isLoading && detail == nil {
            NativeSkeletonBlock(width: 72, height: 22, cornerRadius: 11)
              .nativeSkeletonShimmer()
          }
        }
        .frame(minHeight: 24)
      }
    }
    .frame(maxWidth: .infinity)
  }

  /// 专辑播放队列投影（供「播放全部」与单曲点击共用）。
  private func buildMusicQueue(from tracks: [NativeMusicInfoRaw]) -> (
    artworkProxy: URL?, queue: [MediaPlaybackQueueItem]
  ) {
    let artworkProxy = NativeMediaPlaybackLauncher.proxiedArtworkURL(
      session: session, raw: resolvedCover)
    let queue: [MediaPlaybackQueueItem] = tracks.map { item in
      MediaPlaybackQueueItem(
        itemId: "",
        title: item.title ?? L10n.text("未命名曲目"),
        server: nil,
        artworkURL: artworkProxy?.absoluteString,
        artist: item.artist ?? resolvedArtist,
        album: resolvedTitle
      )
    }
    return (artworkProxy, queue)
  }

  /// 从指定下标启动专辑曲目播放并在失败时反馈原因。
  private func playAlbumTracks(_ tracks: [NativeMusicInfoRaw], startingAt index: Int) {
    guard tracks.indices.contains(index) else { return }
    let track = tracks[index]
    let (artworkProxy, queue) = buildMusicQueue(from: tracks)
    Task {
      let err = await NativeMediaPlaybackLauncher.shared.playMusicTrack(
        session: session,
        title: track.title ?? L10n.text("未命名曲目"),
        artist: track.artist ?? resolvedArtist,
        album: resolvedTitle,
        artworkURL: artworkProxy,
        queue: queue,
        queueIndex: index)
      if let err {
        feedback = NativeMusicFeedback(isError: true, message: err)
      }
    }
  }

  /// 播放全部与订阅操作条（与影视详情页主按钮风格对齐，按底色亮度自动派生高对比前景）。
  @ViewBuilder
  private var actionBar: some View {
    let playableTracks = detail?.tracks ?? []
    let hasPlayableTracks = !playableTracks.isEmpty
    let showsSubscribe = canSubscribe && !seed.mediaID.isEmpty
    if hasPlayableTracks || showsSubscribe {
      let playForeground = NativeTheme.onAccentForeground(
        for: appearance.accentColor, colorScheme: colorScheme)
      let subscribeBackground =
        isSubscribed
        ? NativeTheme.success
        : (hasPlayableTracks ? NativeTheme.chipFill : appearance.accentColor)
      let subscribeForeground =
        (hasPlayableTracks && !isSubscribed)
        ? Color.primary
        : NativeTheme.onAccentForeground(for: subscribeBackground, colorScheme: colorScheme)
      HStack(spacing: 12) {
        if hasPlayableTracks {
          Button {
            playAlbumTracks(playableTracks, startingAt: 0)
          } label: {
            HStack(spacing: 8) {
              Image(systemName: "play.fill")
              Text(L10n.text("播放全部")).font(.headline)
            }
            .foregroundStyle(playForeground)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background {
              Capsule()
                .fill(appearance.accentColor)
                .overlay { Capsule().strokeBorder(playForeground.opacity(0.20), lineWidth: 0.7) }
            }
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-music-album-play-all")
        }

        if showsSubscribe {
          Button {
            if isSubscribed {
              showsCancelConfirm = true
            } else {
              Task { await subscribeAlbum() }
            }
          } label: {
            HStack(spacing: 8) {
              if isMutatingSubscribe {
                ProgressView().controlSize(.small).tint(subscribeForeground)
              } else {
                Image(systemName: isSubscribed ? "checkmark.circle.fill" : "plus.circle.fill")
              }
              Text(isSubscribed ? L10n.text("已订阅专辑") : L10n.text("订阅专辑")).font(.headline)
            }
            .foregroundStyle(subscribeForeground)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background {
              Capsule()
                .fill(subscribeBackground)
                .overlay {
                  Capsule().strokeBorder(
                    hasPlayableTracks && !isSubscribed
                      ? NativeTheme.chipBorder : subscribeForeground.opacity(0.20),
                    lineWidth: 0.7
                  )
                }
            }
          }
          .buttonStyle(.plain)
          .disabled(isMutatingSubscribe)
          .accessibilityIdentifier("native-music-album-subscribe")
        }
      }
    }
  }

  /// 按碟号对曲目分组；仅存在多张碟片时渲染 `Disc N` 分组头。
  private func groupedTrackDiscs(_ tracks: [NativeMusicInfoRaw]) -> [(
    discNumber: Int?, entries: [(globalIndex: Int, track: NativeMusicInfoRaw)]
  )] {
    let enumerated = Array(tracks.enumerated()).map { (globalIndex: $0.offset, track: $0.element) }
    let distinctDiscs = Set(tracks.compactMap(\.discNumber).filter { $0 > 0 })
    guard distinctDiscs.count > 1 else {
      return [(discNumber: nil, entries: enumerated)]
    }
    var groups: [(discNumber: Int, entries: [(globalIndex: Int, track: NativeMusicInfoRaw)])] = []
    for entry in enumerated {
      let disc = max(entry.track.discNumber ?? 1, 1)
      if let lastIndex = groups.indices.last, groups[lastIndex].discNumber == disc {
        groups[lastIndex].entries.append(entry)
      } else {
        groups.append((discNumber: disc, entries: [entry]))
      }
    }
    return groups.map { (discNumber: $0.discNumber, entries: $0.entries) }
  }

  /// 专辑曲目清单卡片（多碟专辑自动按 `Disc N` 分组展示）。
  private func tracksSection(_ tracks: [NativeMusicInfoRaw]) -> some View {
    let discGroups = groupedTrackDiscs(tracks)
    return VStack(alignment: .leading, spacing: 12) {
      Text(L10n.text("曲目列表")).font(.headline).accessibilityAddTraits(.isHeader)
      ForEach(Array(discGroups.enumerated()), id: \.offset) { _, group in
        VStack(alignment: .leading, spacing: 8) {
          if let discNumber = group.discNumber {
            HStack(spacing: 6) {
              Image(systemName: "opticaldisc")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.accentColor)
              Text("Disc \(discNumber)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
          }
          CinematicPanel(padding: 0) {
            VStack(spacing: 0) {
              ForEach(Array(group.entries.enumerated()), id: \.element.globalIndex) {
                localIdx, entry in
                let track = entry.track
                Button {
                  playAlbumTracks(tracks, startingAt: entry.globalIndex)
                } label: {
                  HStack(spacing: 12) {
                    Text("\(track.trackNumber ?? (localIdx + 1))")
                      .font(.caption.monospacedDigit().weight(.semibold))
                      .foregroundStyle(.primary.opacity(0.48))
                      .frame(width: 24, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                      Text(track.title ?? L10n.text("未命名曲目"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                      if let artist = track.artist, !artist.isEmpty, artist != resolvedArtist {
                        Text(artist)
                          .font(.caption)
                          .foregroundStyle(.primary.opacity(0.58))
                          .lineLimit(1)
                      }
                    }
                    Spacer(minLength: 8)
                    if let duration = track.duration, duration > 0 {
                      Text(formatDuration(duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.56))
                    }
                    Image(systemName: "play.circle")
                      .font(.subheadline)
                      .foregroundStyle(appearance.accentColor)
                  }
                  .padding(.horizontal, 14)
                  .padding(.vertical, 11)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if localIdx < group.entries.count - 1 {
                  Divider().overlay(.primary.opacity(0.08)).padding(.leading, 48)
                }
              }
            }
          }
        }
      }
    }
  }

  /// 元信息胶囊。
  private func metaChip(_ text: String) -> some View {
    Text(text)
      .font(.caption.weight(.medium))
      .foregroundStyle(.primary.opacity(0.82))
      .padding(.horizontal, 9)
      .padding(.vertical, 3.5)
      .background {
        Capsule()
          .fill(.primary.opacity(0.10))
          .overlay { Capsule().strokeBorder(.primary.opacity(0.14), lineWidth: 0.6) }
      }
  }

  /// 反馈提示条。
  private func feedbackBanner(_ feedback: NativeMusicFeedback) -> some View {
    CinematicPanel(padding: 11) {
      HStack(spacing: 8) {
        Image(
          systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        )
        .foregroundStyle(feedback.isError ? .orange : NativeTheme.success)
        Text(feedback.message).font(.subheadline).foregroundStyle(.primary.opacity(0.92))
        Spacer(minLength: 0)
      }
    }
    .accessibilityIdentifier("native-music-album-feedback")
  }

  /// 将秒数格式化为 `m:ss`。
  private func formatDuration(_ seconds: Int) -> String {
    let mins = seconds / 60
    let secs = seconds % 60
    return String(format: "%d:%02d", mins, secs)
  }

  /// 拉取专辑详情并同步当前订阅状态。
  private func load() async {
    await policyStore.ensureLoaded()
    guard policyStore.isMusicEnabled else { return }
    isLoading = true
    defer { isLoading = false }
    guard !seed.albumLookupID.isEmpty else { return }
    var query = [URLQueryItem(name: "media_source", value: seed.mediaSource)]
    if let releaseID = seed.releaseID, !releaseID.isEmpty {
      query.append(URLQueryItem(name: "musicbrainz_release_id", value: releaseID))
    }
    do {
      let endpoint = try APIEndpoint(path: ["music", "album", seed.albumLookupID], query: query)
      detail = try await session.request(
        endpoint, as: NativeMusicAlbumRaw.self, requiring: .init(category: .discovery)
      ).value
    } catch {
      detail = nil
    }
    if canSubscribe && !seed.mediaID.isEmpty {
      await refreshSubscribeStatus()
    }
  }

  /// 查询当前专辑是否已在订阅列表中。
  private func refreshSubscribeStatus() async {
    do {
      let payload: [[String: Any]] = [
        [
          "media_source": seed.mediaSource,
          "media_id": seed.mediaID,
          "mtype": "音乐",
        ]
      ]
      let body = try JSONSerialization.data(withJSONObject: payload)
      let endpoint = try APIEndpoint(path: ["media", "status"], method: .post, body: body)
      let statuses = try await session.request(
        endpoint, as: [NativeMusicMediaStatus].self, requiring: .init(category: .discovery)
      ).value
      isSubscribed = statuses.first?.subscribed ?? false
    } catch {
      return
    }
  }

  /// 单次提交专辑订阅至 `POST /api/v1/subscribe/`。
  private func subscribeAlbum() async {
    isMutatingSubscribe = true
    defer { isMutatingSubscribe = false }
    var payload: [String: Any] = [
      "name": resolvedTitle,
      "type": "音乐",
      "music_type": "album",
      "media_source": seed.mediaSource,
      "media_id": seed.mediaID,
    ]
    if let year = detail?.year.map(String.init) ?? seed.yearText { payload["year"] = year }
    if let total = detail?.totalTracks ?? detail?.tracks?.count, total > 0 {
      payload["total_tracks"] = total
    }
    do {
      let body = try JSONSerialization.data(withJSONObject: payload)
      let endpoint = try APIEndpoint(
        path: ["subscribe"], method: .post, body: body, trailingSlash: true)
      let created = try await session.request(
        endpoint, as: NativeMusicSubscribeCreatedPayload?.self,
        requiring: .init(category: .subscribe)
      ).value
      try Task.checkCancellation()
      isSubscribed = true
      NativePageDataCache.shared.remove("subscriptions|list", session: session)
      feedback = NativeMusicFeedback(isError: false, message: "已添加专辑订阅。")
      if let createdID = created?.id, createdID > 0,
        await NativeSubscribeEditorSheet.shouldPresentAfterSubscribe(
          session: session, mediaType: "音乐"),
        !Task.isCancelled
      {
        activeEditorTarget = NativeMusicSubscribeEditTarget(
          subscribeID: createdID, title: resolvedTitle)
      }
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeMusicFeedback(isError: true, message: "添加音乐订阅失败，请稍后重试。")
    }
  }

  /// 确认后单次取消专辑订阅。
  private func cancelSubscribe() async {
    isMutatingSubscribe = true
    defer { isMutatingSubscribe = false }
    do {
      let endpoint = try APIEndpoint(
        path: ["subscribe", "media", seed.mediaID],
        method: .delete,
        query: [
          URLQueryItem(name: "media_source", value: seed.mediaSource),
          URLQueryItem(name: "mtype", value: "音乐"),
        ])
      try await session.perform(endpoint, requiring: .init(category: .subscribe))
      isSubscribed = false
      feedback = NativeMusicFeedback(isError: false, message: "已取消专辑订阅。")
    } catch {
      feedback = NativeMusicFeedback(isError: true, message: "取消音乐订阅失败，请稍后重试。")
    }
  }
}

/// 原生音乐艺术家详情页：展示圆形头像、地区与活跃年代、简介及专辑作品网格。
@MainActor
struct NativeMusicArtistDetailPage: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @Environment(\.colorScheme) private var colorScheme
  let session: NativeSession
  let artistID: String
  let artistName: String
  let source: String

  @State private var artist: NativeMusicArtistRaw?
  @State private var albums: [NativeMusicCardItem] = []
  @State private var isLoading = true
  @State private var containerWidth: CGFloat = 0

  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// 统一深色紫玫瑰渐变、艺术家头图区与作品专辑网格。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          header
          if isLoading && artist == nil && albums.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
              CinematicPanel {
                VStack(alignment: .leading, spacing: 8) {
                  Text("艺人简介").font(.headline)
                  NativeSkeletonBlock(height: 13, cornerRadius: 5)
                  NativeSkeletonBlock(height: 13, cornerRadius: 5)
                  NativeSkeletonBlock(width: 196, height: 13, cornerRadius: 5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
              .nativeSkeletonShimmer()

              VStack(alignment: .leading, spacing: 10) {
                Text("专辑作品").font(.headline).accessibilityAddTraits(.isHeader)
                NativePosterGridSkeletonView(
                  columns: columns.count,
                  count: columns.count * 2,
                  aspectRatio: 1.0,
                  cornerRadius: 12,
                  horizontalSpacing: 12,
                  verticalSpacing: 12
                )
              }
            }
            .transition(.opacity)
          } else {
            if let overview = artist?.overview, !overview.isEmpty {
              CinematicPanel {
                VStack(alignment: .leading, spacing: 8) {
                  Text("艺人简介").font(.headline)
                  Text(overview).font(.subheadline).foregroundStyle(.primary.opacity(0.82))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            if !albums.isEmpty {
              VStack(alignment: .leading, spacing: 10) {
                Text("专辑作品 (\(albums.count))").font(.headline).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: columns, spacing: 12) {
                  ForEach(albums) { item in
                    NavigationLink {
                      NativeMusicAlbumDetailPage(session: session, seed: item)
                    } label: {
                      VStack(alignment: .leading, spacing: 6) {
                        Color.clear
                          .aspectRatio(1.0, contentMode: .fit)
                          .overlay {
                            NativeMediaArtwork(
                              session: session, reference: item.coverReference, role: .poster,
                              maximumWidth: 420, fallbackSymbol: "opticaldisc"
                            )
                          }
                          .clipped()
                          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text(item.title)
                          .font(.footnote.weight(.semibold))
                          .foregroundStyle(.primary)
                          .lineLimit(1)
                        if let year = item.yearText {
                          Text(year).font(.caption2).foregroundStyle(.primary.opacity(0.56))
                        }
                      }
                      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    .buttonStyle(.plain)
                  }
                }
              }
            }
          }
        }
        .frame(maxWidth: 1120)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
      }
      .nativeTrackContainerWidth($containerWidth)
      .scrollIndicators(.hidden)
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-music-artist-scroll")
    }
    .navigationTitle(artist?.displayName ?? artistName)
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .nativeImmersiveHiddenTabBar()
    .task { await load() }
  }

  /// 随实时容器宽度自适应 2~5 列方形专辑网格。
  private var columns: [GridItem] {
    let resolved = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let count = NativeDeviceLayout.squareGridCount(
      for: min(resolved, 1120), isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
  }

  /// 圆形艺人头像与摘要信息。
  private var header: some View {
    VStack(spacing: 12) {
      NativeMediaArtwork(
        session: session, reference: artist?.imageURL ?? artist?.posterPath, role: .poster,
        maximumWidth: 420, fallbackSymbol: "person.fill"
      )
      .frame(width: 112, height: 112)
      .clipShape(Circle())
      .overlay { Circle().strokeBorder(.primary.opacity(0.22), lineWidth: 1) }

      Text(artist?.displayName ?? artistName)
        .font(.title2.bold())
        .foregroundStyle(.primary)
        .accessibilityIdentifier("native-music-artist-name")

      let meta = [artist?.area ?? artist?.country, artist?.lifeSpan]
        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
      if !meta.isEmpty {
        Text(meta).font(.caption).foregroundStyle(.primary.opacity(0.68))
      } else if isLoading && artist == nil {
        NativeSkeletonBlock(width: 110, height: 12, cornerRadius: 5)
          .nativeSkeletonShimmer()
      }
    }
    .frame(maxWidth: .infinity)
  }

  /// 并发拉取艺术家资料与其专辑作品列表。
  private func load() async {
    await policyStore.ensureLoaded()
    guard policyStore.isMusicEnabled else { return }
    isLoading = true
    defer { isLoading = false }
    let query = [URLQueryItem(name: "media_source", value: source)]
    do {
      let infoEndpoint = try APIEndpoint(path: ["music", "artist", artistID], query: query)
      let albumsEndpoint = try APIEndpoint(
        path: ["music", "artist", artistID, "albums"], query: query)
      async let infoTask = try? session.request(
        infoEndpoint, as: NativeMusicArtistRaw.self, requiring: .init(category: .discovery)
      ).value
      async let albumsTask = try? session.request(
        albumsEndpoint, as: [NativeMusicInfoRaw].self, requiring: .init(category: .discovery)
      ).value
      let (loadedArtist, loadedAlbums) = await (infoTask, albumsTask)
      artist = loadedArtist
      var seen: Set<String> = []
      albums = (loadedAlbums ?? []).compactMap { $0.toCardItem() }.filter {
        seen.insert($0.id).inserted
      }
    } catch {
      return
    }
  }
}

/// 音乐详情操作提示。
private struct NativeMusicFeedback {
  let isError: Bool
  let message: String
}

/// 媒体入库/订阅状态精简解码项。
private struct NativeMusicMediaStatus: Decodable, Sendable {
  let subscribed: Bool?
}

/// 跨音乐列表/详情/艺人页传递的轻量专辑种子模型。
struct NativeMusicCardItem: Identifiable, Hashable, Sendable {
  let id: String
  let mediaSource: String
  let mediaID: String
  let albumLookupID: String
  let releaseID: String?
  let title: String
  let artist: String?
  let artistID: String?
  let yearText: String?
  let coverReference: String?
  let ratingText: String?
}

/// 兼容字符串或整型的年份解码器。
private struct NativeMusicYearValue: Decodable, Sendable {
  let text: String

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let number = try? container.decode(Int.self) {
      text = String(number)
    } else {
      text = try container.decode(String.self)
    }
  }
}

/// `MusicInfo` 精简解码结构。
private struct NativeMusicInfoRaw: Decodable, Sendable {
  let mediaSource: String?
  let mediaID: String?
  let albumID: String?
  let releaseID: String?
  let title: String?
  let artist: String?
  let artists: [String]?
  let artistIDs: [String]?
  let year: NativeMusicYearValue?
  let coverURL: String?
  let posterPath: String?
  let rating: Double?
  let voteAverage: Double?
  let discNumber: Int?
  let trackNumber: Int?
  let duration: Int?

  /// 投影为音乐探索卡片模型。
  func toCardItem() -> NativeMusicCardItem? {
    guard let title, !title.isEmpty else { return nil }
    let source = mediaSource?.isEmpty == false ? mediaSource! : "musicbrainz"
    let primaryID = mediaID?.isEmpty == false ? mediaID! : (albumID ?? "")
    let lookupID = albumID?.isEmpty == false ? albumID! : primaryID
    let resolvedID = primaryID.isEmpty ? "\(source)|\(title)" : "\(source)|\(primaryID)"
    let score = (rating ?? 0) > 0 ? rating : voteAverage
    let ratingText = score.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
    return NativeMusicCardItem(
      id: resolvedID,
      mediaSource: source,
      mediaID: primaryID,
      albumLookupID: lookupID,
      releaseID: releaseID,
      title: title,
      artist: artist ?? artists?.first,
      artistID: artistIDs?.first,
      yearText: year?.text,
      coverReference: coverURL ?? posterPath,
      ratingText: ratingText
    )
  }

  private enum CodingKeys: String, CodingKey {
    case title, artist, artists, year, rating, duration
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case albumID = "album_id"
    case releaseID = "musicbrainz_release_id"
    case artistIDs = "artist_ids"
    case coverURL = "cover_url"
    case posterPath = "poster_path"
    case voteAverage = "vote_average"
    case discNumber = "disc_number"
    case trackNumber = "track_number"
  }
}

/// `GET /api/v1/music/album/{id}` 解码结构。
private struct NativeMusicAlbumRaw: Decodable, Sendable {
  let title: String?
  let artist: String?
  let artists: [String]?
  let artistIDs: [String]?
  let albumType: String?
  let year: Int?
  let totalTracks: Int?
  let coverURL: String?
  let posterPath: String?
  let overview: String?
  let tracks: [NativeMusicInfoRaw]?

  private enum CodingKeys: String, CodingKey {
    case title, artist, artists, year, overview, tracks
    case artistIDs = "artist_ids"
    case albumType = "album_type"
    case totalTracks = "total_tracks"
    case coverURL = "cover_url"
    case posterPath = "poster_path"
  }
}

/// `GET /api/v1/music/artist/{id}` 解码结构。
private struct NativeMusicArtistRaw: Decodable, Sendable {
  let name: String?
  let title: String?
  let country: String?
  let area: String?
  let lifeSpan: String?
  let imageURL: String?
  let posterPath: String?
  let overview: String?

  /// 优先显示规范艺人名称。
  var displayName: String? { name ?? title }

  private enum CodingKeys: String, CodingKey {
    case name, title, country, area, overview
    case lifeSpan = "life_span"
    case imageURL = "image_url"
    case posterPath = "poster_path"
  }
}

/// 专辑订阅新增成功返回的订阅主键载荷。
private struct NativeMusicSubscribeCreatedPayload: Decodable, Sendable {
  let id: Int?
}

/// 专辑详情页打开订阅规则编辑器的目标载体。
private struct NativeMusicSubscribeEditTarget: Identifiable {
  let subscribeID: Int
  let title: String
  var id: Int { subscribeID }
}
