import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 媒体服务器详情页：与 `NativeMediaDetailPage` 视觉风格保持一致，完整支持电影、剧集（Series）、季（Season）、集（Episode）与音乐专辑/单曲多层下钻、播前版本/音轨/字幕选择、分集连续播放、订阅与站点资源搜索。
@MainActor
struct NativeMediaServerDetailPage: View {
  let session: NativeSession
  let server: String?
  let itemID: String
  let fallbackTitle: String?
  let fallbackItemType: String?
  let fallbackPoster: String?

  @State private var detail: MediaServerItemDetailDTO?
  @State private var partDetail: MediaServerItemDetailDTO?
  @State private var multiRatings: [NativeMediaRatingBadge] = []
  @State private var parentSeriesDetail: MediaServerItemDetailDTO?
  @State private var fetchedLogo: MediaServerLogoCacheEntry?
  @State private var enrichedIDs = MediaServerEnrichedIDs()
  @State private var seasons: [MediaServerBrowseItemDTO] = []
  @State private var episodes: [MediaServerBrowseItemDTO] = []
  @State private var isLoadingTracks = false
  @State private var collectionItems: [MediaServerBrowseItemDTO] = []
  @State private var similarItems: [MediaServerSimilarCardItem] = []
  @State private var prePlayState = MediaServerPrePlaySelectionState()
  @State private var selectedSeasonNumber: Int?
  @State private var pendingEpisodeVersionPicker: PendingEpisodeVersionPicker?

  @State private var detailLoadID = UUID()
  @State private var detailAccountGeneration: UUID?
  @State private var loadFailed = false
  @State private var isLaunchingPlayback = false
  @State private var updatingPlayedItemID: String?
  @State private var isFavorited = false
  @State private var isUpdatingFavorite = false
  @State private var isSubscribing = false
  @State private var isSubscribed = false
  @State private var libraryComplete: Bool?
  @State private var subscriptionDraft: NativeSubscribeCreateSeed?
  @State private var subscribedSeasons: Set<Int> = []
  @State private var subscribedRecordIDs: [Int: Int] = [:]
  @State private var pendingCancelSubscribe: MediaServerCancelSubscribeTarget?
  @State private var activeFilesTarget: NativeSubscribeFilesTarget?
  @State private var activeEditorTarget: MediaServerSubscribeEditTarget?
  @State private var synopsisExpanded = false
  @State private var feedbackMessage: (text: String, isError: Bool)?
  @State private var scrollOffset: CGFloat = 0
  @Namespace private var detailZoomNamespace

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  init(
    session: NativeSession,
    server: String?,
    itemID: String,
    fallbackTitle: String? = nil,
    fallbackItemType: String? = nil,
    fallbackPoster: String? = nil
  ) {
    self.session = session
    self.server = server
    self.itemID = itemID
    self.fallbackTitle = fallbackTitle
    self.fallbackItemType = fallbackItemType
    self.fallbackPoster = fallbackPoster
  }

  private struct MediaServerLogoCacheEntry: Sendable {
    let url: String
    let logoLanguage: String?
    let originalLanguage: String?
    let doubanID: String?
    let imdbID: String?
    let tmdbID: String?
    let tvdbID: String?
    let bangumiID: String?
    let voteAverage: Double?

    init(
      url: String,
      logoLanguage: String?,
      originalLanguage: String?,
      doubanID: String? = nil,
      imdbID: String? = nil,
      tmdbID: String? = nil,
      tvdbID: String? = nil,
      bangumiID: String? = nil,
      voteAverage: Double? = nil
    ) {
      self.url = url
      self.logoLanguage = logoLanguage
      self.originalLanguage = originalLanguage
      self.doubanID = doubanID
      self.imdbID = imdbID
      self.tmdbID = tmdbID
      self.tvdbID = tvdbID
      self.bangumiID = bangumiID
      self.voteAverage = voteAverage
    }
  }

  /// 点击多版本分集播放按钮时用于展示版本选择的上下文快照。
  private struct PendingEpisodeVersionPicker: Identifiable {
    let id: String
    let index: Int
    let episode: MediaServerBrowseItemDTO
    let sources: [MediaServerSourceDTO]
    let startFromBeginning: Bool
  }

  /// 一级播放胶囊展示快照（标题、等宽断点时间码、内嵌填充比例与目标条目）。
  private struct PrimaryPlayPresentation {
    let title: String
    let timecode: String?
    let useDotSeparator: Bool
    let progressFraction: Double
    let resumeMs: Int
    let isPlayed: Bool
  }

  private static var mediaLogoCache: [String: MediaServerLogoCacheEntry] = [:]

  private var canSubscribe: Bool {
    let television = detail?.kind.isTelevisionHierarchy == true || detail?.mediaType == "电视剧"
    return session.user.allows(
      .init(category: .subscribe, feature: television ? "subscribe.tv" : "subscribe.movie"))
  }
  private var canSearchResources: Bool {
    session.user.allows(.init(category: .search, feature: "search.resource"))
      && policyStore.isResourceSearchEnabled
  }
  private var resolvedServer: String? { detail?.server ?? server }

  private var effectiveExternalIdentity: (source: String, mediaID: String, type: String)? {
    detail?.resolvedExternalIdentity ?? parentSeriesDetail?.resolvedExternalIdentity
  }

  @AppStorage("nativeV2.playback.preferCompatibleSDR") private var preferCompatibleSDR = false
  private var preferChineseSubtitle: Bool {
    UserDefaults.standard.object(forKey: "nativeV2.playback.preferChineseSub") as? Bool ?? true
  }

  private var activeMediaSources: [MediaServerSourceDTO] {
    prePlayState.activeSources
  }

  private var activeMediaSource: MediaServerSourceDTO? {
    prePlayState.activeSource
  }

  private var trackSelection: MediaPlaybackTrackSelection {
    prePlayState.activeTrackSelection
  }

  private var displayInfoMediaSource: MediaServerSourceDTO? {
    activeMediaSource
  }

  var body: some View {
    presentedDetailView
  }

  private var baseViewportView: some View {
    GeometryReader { viewport in
      viewportContent(viewport)
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { topBarOverflowToolbar }
    .nativeImmersiveHiddenTabBar()
  }

  @ToolbarContentBuilder
  private var topBarOverflowToolbar: some ToolbarContent {
    if let detail {
      let subscribeTarget = effectiveExternalIdentity
      let externalURL = detail.playUrl.flatMap(URL.init(string:))
      let canTogglePlayed =
        !detail.kind.isMusic && detail.kind != .boxSet && !(resolvedServer ?? "").isEmpty
      if subscribeTarget != nil || externalURL != nil || canTogglePlayed {
        ToolbarItem(placement: .topBarTrailing) {
          overflowActionMenu(
            detail: detail,
            external: subscribeTarget,
            externalURL: externalURL
          )
          .tint(.primary)
        }
      }
    }
  }

  @ViewBuilder
  private func viewportBackdropLayer(
    viewportWidth: CGFloat,
    backdropWidth: CGFloat,
    heroHeight: CGFloat,
    topSafeInset: CGFloat,
    hasHorizontalInset: Bool,
    isPortraitPhone: Bool,
    progress: CGFloat,
    eased: CGFloat
  ) -> some View {
    if let detail {
      if hasHorizontalInset {
        Color.clear
          .frame(width: viewportWidth, height: 1)
          .overlay(alignment: .topLeading) {
            heroBackdrop(
              detail,
              width: backdropWidth,
              height: heroHeight,
              topSafeInset: topSafeInset,
              isPortraitPhone: isPortraitPhone,
              progress: progress,
              eased: eased
            )
            .ignoresSafeArea(edges: [.top, .horizontal])
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      } else {
        heroBackdrop(
          detail,
          width: viewportWidth,
          height: heroHeight,
          topSafeInset: topSafeInset,
          isPortraitPhone: isPortraitPhone,
          progress: progress,
          eased: eased
        )
        .ignoresSafeArea(edges: .top)
      }
    } else if !loadFailed {
      if hasHorizontalInset {
        Color.clear
          .frame(width: viewportWidth, height: 1)
          .overlay(alignment: .topLeading) {
            loadingHeroBackdrop(
              width: backdropWidth,
              height: heroHeight,
              progress: progress,
              eased: eased
            )
            .ignoresSafeArea(edges: [.top, .horizontal])
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      } else {
        loadingHeroBackdrop(
          width: viewportWidth,
          height: heroHeight,
          progress: progress,
          eased: eased
        )
        .ignoresSafeArea(edges: .top)
      }
    }
  }

  private func viewportScrollLayer(
    viewportWidth: CGFloat,
    heroHeight: CGFloat,
    margin: CGFloat,
    isWide: Bool,
    isCompactLandscape: Bool,
    eased: CGFloat
  ) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if let detail {
          AnyView(
            heroHeaderOverlay(
              detail,
              height: heroHeight,
              margin: margin,
              isWide: isWide,
              isCompactLandscape: isCompactLandscape
            )
          )
          .frame(maxWidth: 1020, alignment: .center)
          .frame(maxWidth: .infinity)

          VStack(alignment: .leading, spacing: isCompactLandscape ? 16 : 22) {
            detailPrimaryContent(detail, isCompactLandscape: isCompactLandscape)
            detailHierarchyContent(
              detail, viewportWidth: viewportWidth, isWide: isWide)
            detailSecondaryContent(detail)
          }
          .frame(maxWidth: 1020, alignment: .leading)
          .padding(.horizontal, margin)
          .padding(.top, 8)
          .padding(.bottom, 40)
          .frame(maxWidth: .infinity)
        } else if loadFailed {
          AnyView(failureCard)
            .frame(maxWidth: 820)
            .padding(.horizontal, margin)
            .padding(.top, 110)
            .frame(maxWidth: .infinity)
        } else {
          AnyView(
            NativeMediaServerDetailSkeletonView(
              heroHeight: heroHeight,
              viewportWidth: viewportWidth,
              horizontalMargin: margin,
              isWide: isWide,
              isCompactLandscape: isCompactLandscape,
              fallbackTitle: fallbackTitle,
              fallbackItemType: fallbackItemType,
              canSubscribe: canSubscribe,
              canSearchResources: canSearchResources
            )
          )
          .transition(.opacity)
        }
      }
      .frame(maxWidth: .infinity)
      .modifier(MediaServerDetailLegacyScrollProbe())
    }
    .coordinateSpace(name: "native-mediaserver-detail-scroll")
    .scrollIndicators(.hidden)
    .refreshable { await loadAll() }
    .modifier(MediaServerDetailScrollClipping())
    .modifier(NativeSoftTopScrollEdge(isActive: eased > 0.02))
    .ignoresSafeArea(edges: .top)
    .modifier(MediaServerDetailScrollObservation(offset: $scrollOffset))
    .accessibilityIdentifier("native-mediaserver-detail-scroll")
  }

  private func viewportContent(_ viewport: GeometryProxy) -> some View {
    let viewportWidth: CGFloat = viewport.size.width
    let hasHorizontalInset: Bool =
      viewport.safeAreaInsets.leading > 0 || viewport.safeAreaInsets.trailing > 0
    let backdropWidth: CGFloat =
      hasHorizontalInset
      ? viewportWidth + viewport.safeAreaInsets.leading + viewport.safeAreaInsets.trailing
      : viewportWidth
    let margin: CGFloat = NativeDeviceLayout.horizontalMargin(for: viewportWidth)
    let isPortraitPhone: Bool = viewportWidth < viewport.size.height && viewportWidth < 680
    let isCompactLandscape: Bool = viewportWidth > viewport.size.height && viewport.size.height < 500
    let isWide: Bool = viewportWidth >= 680
    let heroHeight: CGFloat = NativeDeviceLayout.detailHeroHeight(
      width: viewportWidth,
      height: viewport.size.height,
      isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
    )
    let denominator: CGFloat = max(heroHeight * 0.62, 1)
    let progress: CGFloat = min(max(-scrollOffset / denominator, 0), 1)
    let eased: CGFloat = progress * progress * (3 - 2 * progress)
    let barTitle: String = detail.map(navigationBarTitle) ?? ""

    return ZStack(alignment: .top) {
      ambientSurface(progress: eased).ignoresSafeArea()
      viewportBackdropLayer(
        viewportWidth: viewportWidth,
        backdropWidth: backdropWidth,
        heroHeight: heroHeight,
        topSafeInset: viewport.safeAreaInsets.top,
        hasHorizontalInset: hasHorizontalInset,
        isPortraitPhone: isPortraitPhone,
        progress: progress,
        eased: eased
      )
      viewportScrollLayer(
        viewportWidth: viewportWidth,
        heroHeight: heroHeight,
        margin: margin,
        isWide: isWide,
        isCompactLandscape: isCompactLandscape,
        eased: eased
      )
    }
    .nativeHeroNavigationBar(scrollProgress: eased, scrolledTitle: barTitle)
  }

  private var lifecycleDetailView: some View {
    let partsTaskKey =
      "parts|\(prePlayState.activeOwnerItemID ?? itemID)|\(activeMediaSource?.id ?? "")|\(detail?.id ?? "")"
    let loadTaskKey = "\(session.scope.generation)|\(server ?? "")|\(itemID)"
    let coverageTaskKey: [String] = [
      session.scope.generation.uuidString, detail?.itemId ?? "",
      String(selectedSeasonNumber ?? detail?.seasonNumber ?? 1),
      effectiveExternalIdentity?.source ?? "", effectiveExternalIdentity?.mediaID ?? "",
    ]
    return baseViewportView
      .task(id: partsTaskKey) {
        await loadSelectedPartDetail()
      }
      .task(id: loadTaskKey) {
        await loadAll()
      }
      .task(id: coverageTaskKey) {
        await refreshSubscriptionCoverage()
      }
      .onDisappear { detailLoadID = UUID() }
      .onReceive(NotificationCenter.default.publisher(for: .moviePilotPlaybackDidStop)) { _ in
        Task { await loadAll() }
      }
      .onReceive(NotificationCenter.default.publisher(for: .moviePilotWatchStateDidChange)) { _ in
        guard updatingPlayedItemID == nil else { return }
        Task { await loadAll() }
      }
  }

  private func refreshSubscriptionCoverage() async {
    libraryComplete = nil
    guard let detail, let external = effectiveExternalIdentity else { return }
    let season =
      external.type == "电视剧" ? (selectedSeasonNumber ?? detail.seasonNumber ?? 1) : nil
    /// 仅查询固定作品和当前季的实时缺失信息。
    struct CoverageRequest: Encodable {
      let title: String
      let type: String
      let mediaSource: String
      let mediaID: String
      let season: Int?
      /// 保持后端字段名，避免编码器策略影响外部媒体标识。
      enum CodingKeys: String, CodingKey {
        case title, type, season
        case mediaSource = "media_source"
        case mediaID = "media_id"
      }
    }
    guard
      let body = try? JSONEncoder().encode(
        CoverageRequest(
          title: subscriptionBaseTitle(detail),
          type: external.type, mediaSource: external.source, mediaID: external.mediaID,
          season: season)),
      let ep = try? APIEndpoint(
        path: ["mediaserver", "notexists"], method: .post, body: body, responseContract: .payload),
      let response = try? await session.requestPayload(ep).value, !Task.isCancelled
    else { return }
    libraryComplete = MediaSubscriptionCoverage.isComplete(response: response, season: season)
  }

  private var presentedDetailView: some View {
    lifecycleDetailView
    .sheet(item: $subscriptionDraft) { seed in
      NativeSubscribeEditorSheet(session: session, creating: seed) { createdSeason in
        isSubscribed = true
        if let season = createdSeason { subscribedSeasons.insert(season) }
        NativePageDataCache.shared.remove("subscriptions|list", session: session)
        Task {
          if let detail, let external = effectiveExternalIdentity,
            let snapshot = await fetchSubscriptionSnapshot(detail, external: external)
          {
            isSubscribed = true
            subscribedSeasons.formUnion(snapshot.seasons)
          }
        }
      }
      .nativeAdaptiveSheetSizing()
    }
    .sheet(item: $activeFilesTarget) { target in
      NativeSubscribeFilesSheet(session: session, target: target)
        .nativeAdaptiveSheetSizing()
    }
    .sheet(item: $activeEditorTarget) { target in
      NativeSubscribeEditorSheet(
        session: session,
        subscribeID: target.subscribeID,
        title: target.title,
        onSaved: {
          NativePageDataCache.shared.remove("subscriptions|list", session: session)
          feedbackMessage = ("订阅规则已更新。", false)
          Task {
            if let detail, let ext = effectiveExternalIdentity,
              let snapshot = await fetchSubscriptionSnapshot(detail, external: ext)
            {
              isSubscribed = snapshot.subscribed
              subscribedSeasons = snapshot.seasons
            }
          }
        },
        onDeleted: {
          NativePageDataCache.shared.remove("subscriptions|list", session: session)
          if let season = target.season {
            subscribedSeasons.remove(season)
            subscribedRecordIDs.removeValue(forKey: season)
            isSubscribed = !subscribedSeasons.isEmpty
          } else {
            subscribedSeasons.removeAll()
            subscribedRecordIDs = subscribedRecordIDs.filter { $0.value != target.subscribeID }
            isSubscribed = false
          }
          feedbackMessage = (
            target.season.map { "已取消第 \($0) 季订阅。" } ?? "已取消订阅。",
            false
          )
        }
      )
      .nativeAdaptiveSheetSizing()
    }
    .alert(
      "取消订阅",
      isPresented: Binding(
        get: { pendingCancelSubscribe != nil },
        set: { if !$0 { pendingCancelSubscribe = nil } }
      ),
      presenting: pendingCancelSubscribe
    ) { target in
      Button("取消订阅", role: .destructive) {
        Task { await performUnsubscribe(target) }
      }
      Button("保留", role: .cancel) {}
    } message: { target in
      Text(target.message)
    }
    .confirmationDialog(
      "选择播放版本",
      isPresented: Binding(
        get: { pendingEpisodeVersionPicker != nil },
        set: { if !$0 { pendingEpisodeVersionPicker = nil } }
      ),
      titleVisibility: .visible,
      presenting: pendingEpisodeVersionPicker
    ) { picker in
      ForEach(picker.sources) { candidate in
        Button(candidate.specSummary) {
          prePlayState.selectSource(
            id: candidate.id,
            for: picker.episode.itemId,
            preferChineseSub: preferChineseSubtitle
          )
          pendingEpisodeVersionPicker = nil
          Task {
            await launchEpisodePlayback(
              index: picker.index,
              startFromBeginning: picker.startFromBeginning
            )
          }
        }
      }
      Button("取消", role: .cancel) {}
    } message: { picker in
      Text(
        picker.episode.episodeCode.map { "\($0) · \(picker.episode.title)" }
          ?? picker.episode.title
      )
    }
  }

  // MARK: - Hero

  @ViewBuilder
  private func ambientSurface(progress: CGFloat) -> some View {
    ZStack {
      CinematicBackground()
      if colorScheme == .dark {
        Color(red: 10 / 255, green: 10 / 255, blue: 22 / 255)
          .opacity(max(0, 1 - Double(progress) * 1.15) * 0.55)
      }
    }
  }

  /// 详情加载期间的全幅背景图：若已携带列表海报/剧照则无缝铺底，否则渲染通透呼吸流光背景。
  @ViewBuilder
  private func loadingHeroBackdrop(
    width: CGFloat, height: CGFloat, progress: CGFloat, eased: CGFloat
  ) -> some View {
    let pullDown = max(scrollOffset, 0)
    let backdropHeight = height * 1.06 + pullDown
    if let fallbackPoster, !fallbackPoster.isEmpty {
      let scrollUp = max(-scrollOffset, 0)
      let parallax = reduceMotion ? 0 : -min(scrollUp, height) * 0.08
      let heroScale = MediaDetailHeroMotion.scrollUpScale(
        scrollOffset: scrollOffset, heroHeight: height, reduceMotion: reduceMotion)
      let visibility = max(0, 1 - Double(eased) * 0.96)
      let isLight = colorScheme == .light
      let fadeBase =
        isLight
        ? NativeTheme.topVeilColor(for: .light, appearance: appearance)
        : Color(red: 10 / 255, green: 10 / 255, blue: 22 / 255)
      ZStack(alignment: .bottom) {
        NativeMediaArtwork(
          session: session, reference: fallbackPoster, role: .backdrop, maximumWidth: 1280
        )
        .frame(width: width, height: backdropHeight)
        .scaleEffect(heroScale, anchor: UnitPoint(x: 0.5, y: 0.38))
        .clipped()

        LinearGradient(
          stops: isLight
            ? [
              .init(color: .clear, location: 0.48),
              .init(color: fadeBase.opacity(0.42), location: 0.68),
              .init(color: fadeBase.opacity(0.88), location: 0.86),
              .init(color: fadeBase, location: 1),
            ]
            : [
              .init(color: .clear, location: 0.48),
              .init(color: fadeBase.opacity(0.38), location: 0.68),
              .init(color: fadeBase.opacity(0.86), location: 0.88),
              .init(color: fadeBase, location: 1),
            ],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(width: width, height: backdropHeight)
      }
      .offset(y: parallax)
      .mask(alignment: .top) {
        LinearGradient(
          stops: [
            .init(color: .white, location: 0),
            .init(color: .white, location: 0.58),
            .init(color: .white.opacity(0.86), location: 0.72),
            .init(color: .white.opacity(0.38), location: 0.86),
            .init(color: .clear, location: 1),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: backdropHeight)
        .offset(y: min(scrollOffset, 0) * 0.85)
      }
      .opacity(progress >= 0.99 ? 0 : visibility)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    } else {
      NativeHeroBackdropSkeletonView(width: width, height: backdropHeight)
    }
  }

  /// 拆分详情主体上半段并擦除泛型嵌套深度，避免 iOS 26 缩放转场构造视图元数据栈溢出。
  private func detailPrimaryContent(
    _ detail: MediaServerItemDetailDTO, isCompactLandscape: Bool
  ) -> AnyView {
    AnyView(
      VStack(alignment: .leading, spacing: isCompactLandscape ? 16 : 22) {
        if let feedbackMessage {
          feedbackBanner(feedbackMessage.text, isError: feedbackMessage.isError)
        }
        if detail.kind == .season
          || (detail.kind == .episode && resolvedSeriesTitle(detail) == nil)
        {
          hierarchyBreadcrumb(detail)
        }
        actionBar(detail, isCompactLandscape: isCompactLandscape)
        if detail.kind != .musicAlbum, let source = activeMediaSource {
          prePlayTrackSelectorCard(sources: activeMediaSources, source: source)
        }
        if let partDetail, !MediaServerMultipart.playableParts(partDetail.parts).isEmpty {
          partSelector(partDetail)
        }
        synopsisSection(detail)
      }
    )
  }

  /// 拆分合集、季、集与专辑曲目列表段，限制单次类型元数据的递归深度。
  private func detailHierarchyContent(
    _ detail: MediaServerItemDetailDTO, viewportWidth: CGFloat, isWide: Bool
  ) -> AnyView {
    AnyView(
      VStack(alignment: .leading, spacing: 22) {
        if detail.kind == .boxSet, !collectionItems.isEmpty {
          collectionItemsSection(detail, containerWidth: viewportWidth)
        }
        if detail.kind == .series, !seasons.isEmpty {
          seasonsSection(detail)
        }
        if detail.kind == .musicAlbum, !episodes.isEmpty || isLoadingTracks {
          episodesSection(detail, isWide: isWide)
        } else if detail.kind == .series || detail.kind == .season, !episodes.isEmpty {
          episodesSection(detail, isWide: isWide)
        }
        if detail.kind == .episode, !episodes.isEmpty {
          adjacentEpisodesStrip(detail)
        }
      }
    )
  }

  /// 拆分演职员、相似推荐、外链、媒体流与元数据信息段，进一步压平泛型签名深度。
  private func detailSecondaryContent(_ detail: MediaServerItemDetailDTO) -> AnyView {
    let links = resolvedExternalLinks(detail)
    return AnyView(
      VStack(alignment: .leading, spacing: 22) {
        if !detail.people.isEmpty {
          castSection(detail.people)
        }
        if !similarItems.isEmpty {
          similarWorksSection(detail)
        }
        if !links.isEmpty {
          externalLinksSection(links)
        }
        if let infoSource = displayInfoMediaSource, !infoSource.streams.isEmpty {
          mediaStreamsInfoSection(infoSource)
        }
        metadataCard(detail)
      }
    )
  }

  /// 沉浸式海报背景：顶部叠加克制护读渐变确保状态栏与返回键清晰可读，竖屏手机优先竖版海报、宽屏/分集优先横版剧照，音乐条目采用柔焦氛围底图避免无封面时出现通用图片图标。
  private func heroBackdrop(
    _ detail: MediaServerItemDetailDTO, width: CGFloat, height: CGFloat,
    topSafeInset: CGFloat = 54,
    isPortraitPhone: Bool, progress: CGFloat, eased: CGFloat
  ) -> some View {
    let ref: String? =
      if detail.kind.isMusic {
        detail.poster ?? detail.thumb ?? detail.backdrop
      } else if detail.kind == .episode {
        detail.thumb ?? detail.backdrop ?? detail.poster
      } else if isPortraitPhone {
        detail.poster ?? detail.backdrop ?? detail.thumb
      } else {
        detail.backdrop ?? detail.poster ?? detail.thumb
      }
    let hasMusicArtwork =
      detail.kind.isMusic && !(ref?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    let scrollUp = max(-scrollOffset, 0)
    let pullDown = max(scrollOffset, 0)
    let backdropHeight = height * 1.06 + pullDown
    let parallax = reduceMotion ? 0 : -min(scrollUp, height) * 0.08
    let heroScale = MediaDetailHeroMotion.scrollUpScale(
      scrollOffset: scrollOffset, heroHeight: height, reduceMotion: reduceMotion)
    let visibility = max(0, 1 - Double(eased) * 0.96)
    let isLight = colorScheme == .light
    let fadeBase =
      isLight
      ? NativeTheme.topVeilColor(for: .light, appearance: appearance)
      : Color(red: 10 / 255, green: 10 / 255, blue: 22 / 255)

    return ZStack(alignment: .bottom) {
      if detail.kind.isMusic {
        if hasMusicArtwork {
          NativeMediaArtwork(
            session: session,
            reference: ref,
            role: .backdrop,
            maximumWidth: 720,
            useCookies: detail.useCookies == true,
            fallbackSymbol: detail.kind.artworkFallbackSymbol
          )
          .frame(width: width, height: backdropHeight)
          .scaleEffect(heroScale * 1.12, anchor: UnitPoint(x: 0.5, y: 0.38))
          .blur(radius: 38)
          .opacity(isLight ? 0.34 : 0.46)
          .clipped()
        } else {
          LinearGradient(
            colors: [
              appearance.accentColor.opacity(isLight ? 0.14 : 0.20),
              fadeBase.opacity(0.0),
            ],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(width: width, height: backdropHeight)
        }
      } else if let ref, !ref.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        NativeMediaArtwork(
          session: session,
          reference: ref,
          role: .backdrop,
          maximumWidth: 1280,
          useCookies: detail.useCookies == true
        )
        .frame(width: width, height: backdropHeight)
        .scaleEffect(heroScale, anchor: UnitPoint(x: 0.5, y: 0.38))
        .clipped()
      } else {
        LinearGradient(
          colors: isLight
            ? [
              appearance.accentColor.opacity(0.18),
              fadeBase.opacity(0.84),
              fadeBase,
            ]
            : [
              appearance.accentColor.opacity(0.24),
              fadeBase,
            ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        .frame(width: width, height: backdropHeight)
      }

      // 仅底部平滑融底托起 Logo 与信息区，顶部保持 100% 纯净无遮挡。
      LinearGradient(
        stops: isLight
          ? [
            .init(color: .clear, location: 0.38),
            .init(color: fadeBase.opacity(0.58), location: 0.62),
            .init(color: fadeBase.opacity(0.94), location: 0.82),
            .init(color: fadeBase, location: 1),
          ]
          : [
            .init(color: .clear, location: 0.48),
            .init(color: fadeBase.opacity(0.38), location: 0.68),
            .init(color: fadeBase.opacity(0.86), location: 0.88),
            .init(color: fadeBase, location: 1),
          ],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(width: width, height: backdropHeight)
    }
    .overlay(alignment: .top) {
      NativeHeroTopScrim(height: topSafeInset + 56, colorScheme: colorScheme)
    }
    .offset(y: parallax)
    .mask(alignment: .top) {
      LinearGradient(
        stops: [
          .init(color: .white, location: 0),
          .init(color: .white, location: 0.58),
          .init(color: .white.opacity(0.86), location: 0.72),
          .init(color: .white.opacity(0.38), location: 0.86),
          .init(color: .clear, location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: backdropHeight)
      .offset(y: min(scrollOffset, 0) * 0.85)
    }
    .opacity(progress >= 0.99 ? 0 : visibility)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func heroHeaderOverlay(
    _ detail: MediaServerItemDetailDTO, height: CGFloat, margin: CGFloat = CinematicStyle.margin,
    isWide: Bool = false, isCompactLandscape: Bool = false
  ) -> some View {
    let isLight = colorScheme == .light
    let titleText = heroDisplayTitle(detail)
    let directLogo = detail.logo?.isEmpty == false ? detail.logo : nil
    let logoRef = directLogo ?? (fetchedLogo?.url.isEmpty == false ? fetchedLogo?.url : nil)
    let logoLanguage = directLogo != nil ? detail.logoLanguage : fetchedLogo?.logoLanguage
    let originalLanguage = fetchedLogo?.originalLanguage
    let musicCoverSize: CGFloat = isCompactLandscape ? 96 : (isWide ? 196 : 168)
    let musicSubtitle: String? =
      if detail.kind == .audio {
        [detail.resolvedArtist, detail.album?.trimmingCharacters(in: .whitespacesAndNewlines)]
          .compactMap { $0 }
          .filter { !$0.isEmpty }
          .joined(separator: " · ")
      } else if detail.kind == .musicAlbum {
        detail.resolvedArtist
      } else {
        nil
      }
    return VStack(alignment: .center, spacing: isCompactLandscape ? 5 : 10) {
      Spacer(minLength: isCompactLandscape ? 44 : 0)

      if detail.kind.isMusic {
        NativeMediaArtwork(
          session: session,
          reference: detail.poster ?? detail.thumb ?? detail.backdrop,
          role: .poster,
          maximumWidth: 512,
          useCookies: detail.useCookies == true,
          fallbackSymbol: detail.kind.artworkFallbackSymbol
        )
        .frame(width: musicCoverSize, height: musicCoverSize)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(.primary.opacity(isLight ? 0.14 : 0.18), lineWidth: 0.7)
        }
        .shadow(color: .black.opacity(isLight ? 0.14 : 0.42), radius: 20, y: 8)
        .padding(.bottom, isCompactLandscape ? 2 : 6)
      }

      if detail.kind == .episode, let seriesTitle = resolvedSeriesTitle(detail) {
        episodeSeriesEyebrow(
          detail,
          seriesTitle: seriesTitle,
          isLight: isLight,
          isCompactLandscape: isCompactLandscape
        )
      }

      if let logoRef, !logoRef.isEmpty {
        NativeDiscoverLogoBanner(
          session: session,
          reference: logoRef,
          fallbackTitle: titleText,
          isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
          logoLanguage: logoLanguage,
          originalLanguage: originalLanguage,
          maxWidth: isCompactLandscape ? 228 : (isWide ? 340 : 284),
          maxHeight: isCompactLandscape ? 48 : (isWide ? 104 : 88),
          isWide: isWide,
          isCompactLandscape: isCompactLandscape,
          textAlignment: .center,
          fallbackColor: isLight ? Color.primary : Color.white
        )
        .accessibilityIdentifier("native-mediaserver-detail-title")
      } else {
        NativeHeroPosterTitleView(
          title: titleText,
          isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
          isWide: isWide,
          isCompactLandscape: isCompactLandscape,
          textAlignment: .center,
          color: isLight ? Color.primary : Color.white
        )
        .accessibilityIdentifier("native-mediaserver-detail-title")
      }

      if let musicSubtitle, !musicSubtitle.isEmpty {
        Text(musicSubtitle)
          .font(isCompactLandscape ? .footnote.weight(.medium) : .subheadline.weight(.medium))
          .foregroundStyle(isLight ? Color.primary.opacity(0.80) : Color.white.opacity(0.78))
          .shadow(color: isLight ? .white.opacity(0.72) : .clear, radius: 6, y: 0)
          .multilineTextAlignment(.center)
          .lineLimit(1)
      }

      if let cert = detail.officialRating?.trimmingCharacters(in: .whitespacesAndNewlines),
        !cert.isEmpty
      {
        CinemaCertificationBadge(text: cert)
      }

      let meta = metadataLineParts(detail)
      if !meta.isEmpty {
        Text(meta.joined(separator: "  "))
          .font(isCompactLandscape ? .caption.weight(.medium) : .footnote.weight(.medium))
          .foregroundStyle(isLight ? Color.primary.opacity(0.84) : Color.white.opacity(0.88))
          .multilineTextAlignment(.center)
          .lineLimit(isCompactLandscape ? 1 : 2)
      }

      if !detail.genres.isEmpty {
        Text(detail.genres.prefix(isWide ? 4 : 3).joined(separator: " · "))
          .font(isCompactLandscape ? .caption.weight(.medium) : .footnote.weight(.medium))
          .foregroundStyle(isLight ? Color.primary.opacity(0.76) : Color.white.opacity(0.80))
          .multilineTextAlignment(.center)
          .lineLimit(1)
      }

      let ratingBadges = displayedRatings(detail)
      if !ratingBadges.isEmpty {
        NativeMediaRatingsRow(
          badges: ratingBadges,
          textColor: isLight ? Color.primary : Color.white,
          compact: isCompactLandscape
        )
      }
    }
    .padding(.horizontal, margin)
    .padding(.bottom, isCompactLandscape ? 8 : 14)
    .frame(maxWidth: .infinity, minHeight: height, alignment: .bottom)
  }

  /// 单集详情 Hero 顶部的所属剧集与所属季入口，确保标题仅显示「第 xx 集」时仍一眼能看出所属剧集。
  private func episodeSeriesEyebrow(
    _ detail: MediaServerItemDetailDTO,
    seriesTitle: String,
    isLight: Bool,
    isCompactLandscape: Bool
  ) -> some View {
    let fg = isLight ? Color.primary.opacity(0.9) : Color.white.opacity(0.92)
    let secondaryFg = isLight ? Color.primary.opacity(0.76) : Color.white.opacity(0.8)
    let font: Font =
      isCompactLandscape ? .footnote.weight(.semibold) : .subheadline.weight(.semibold)
    let seasonLabel = resolvedSeasonContextLabel(detail)
    return HStack(spacing: 5) {
      if let seriesID = detail.seriesId, !seriesID.isEmpty {
        NavigationLink {
          NativeMediaServerDetailPage(
            session: session,
            server: resolvedServer,
            itemID: seriesID,
            fallbackTitle: seriesTitle,
            fallbackItemType: "Series"
          )
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "tv")
              .font(.caption.weight(.semibold))
            Text(seriesTitle)
              .font(font)
              .lineLimit(1)
          }
          .foregroundStyle(fg)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-mediaserver-breadcrumb-series")
      } else {
        HStack(spacing: 4) {
          Image(systemName: "tv")
            .font(.caption.weight(.semibold))
          Text(seriesTitle)
            .font(font)
            .lineLimit(1)
        }
        .foregroundStyle(fg)
      }

      if let seasonLabel {
        Image(systemName: "chevron.right")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(secondaryFg.opacity(0.8))

        if let seasonID = detail.seasonId, !seasonID.isEmpty {
          NavigationLink {
            NativeMediaServerDetailPage(
              session: session,
              server: resolvedServer,
              itemID: seasonID,
              fallbackTitle: seasonLabel,
              fallbackItemType: "Season"
            )
          } label: {
            Text(seasonLabel)
              .font(font)
              .lineLimit(1)
              .foregroundStyle(secondaryFg)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-mediaserver-breadcrumb-season")
        } else {
          Text(seasonLabel)
            .font(font)
            .lineLimit(1)
            .foregroundStyle(secondaryFg)
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, isCompactLandscape ? 4 : 5)
    .background(
      isLight ? Color.white.opacity(0.55) : Color.black.opacity(0.32),
      in: Capsule()
    )
    .overlay(
      Capsule()
        .strokeBorder(
          isLight ? Color.primary.opacity(0.12) : Color.white.opacity(0.16),
          lineWidth: 0.6
        )
    )
  }

  // MARK: - Breadcrumb (3-Tier Navigation)

  private func hierarchyBreadcrumb(_ detail: MediaServerItemDetailDTO) -> some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        if let seriesID = detail.seriesId, !seriesID.isEmpty {
          NavigationLink {
            NativeMediaServerDetailPage(
              session: session,
              server: resolvedServer,
              itemID: seriesID,
              fallbackTitle: detail.seriesName,
              fallbackItemType: "Series"
            )
          } label: {
            breadcrumbPill(
              title: detail.seriesName ?? "返回剧集",
              symbol: "tv"
            )
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-mediaserver-breadcrumb-series")
        }

        if detail.kind == .episode, let seasonID = detail.seasonId, !seasonID.isEmpty {
          Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)

          NavigationLink {
            NativeMediaServerDetailPage(
              session: session,
              server: resolvedServer,
              itemID: seasonID,
              fallbackTitle: detail.seasonName
                ?? detail.seasonNumber.map { $0 == 0 ? "特别篇" : "第 \($0) 季" },
              fallbackItemType: "Season"
            )
          } label: {
            breadcrumbPill(
              title: detail.seasonName
                ?? detail.seasonNumber.map { $0 == 0 ? "特别篇" : "第 \($0) 季" }
                ?? "所属季",
              symbol: "rectangle.stack"
            )
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-mediaserver-breadcrumb-season")
        }
      }
    }
    .scrollIndicators(.hidden)
  }

  private func breadcrumbPill(title: String, symbol: String) -> some View {
    HStack(spacing: 5) {
      Image(systemName: symbol)
        .font(.caption2.weight(.semibold))
      Text(title)
        .font(.caption.weight(.semibold))
        .lineLimit(1)
    }
    .foregroundStyle(.primary.opacity(0.88))
    .padding(.horizontal, 11)
    .padding(.vertical, 6)
    .background {
      Capsule()
        .fill(.primary.opacity(colorScheme == .light ? 0.08 : 0.12))
        .overlay { Capsule().strokeBorder(.primary.opacity(0.16), lineWidth: 0.6) }
    }
  }

  // MARK: - Action Bar (Tier 1 Play Pill + Tier 2 Centered Minimalist Icon Row)

  /// 渲染两层影院式操作区：一级全宽纯白内嵌进度播放胶囊 + 二级居中无边框极简图标行（从头播放 / 已观看 / 收藏 / 订阅 / 搜索资源）。
  private func actionBar(
    _ detail: MediaServerItemDetailDTO, isCompactLandscape: Bool = false
  ) -> some View {
    let hasPlayAction = canInitiatePlayback(detail)
    let subscribeTarget = effectiveExternalIdentity
    let playInfo = primaryPlayPresentation(detail)
    let hasServer = !(resolvedServer ?? "").isEmpty
    let showRestart = hasPlayAction && playInfo.resumeMs > 0 && !playInfo.isPlayed
    let showPlayed =
      hasServer && !detail.kind.isMusic && detail.kind != .boxSet
      && (detail.kind == .movie || detail.kind == .episode || detail.kind == .season
        || detail.kind == .series)
    let showFavorite = hasServer
    let showSubscribe = canSubscribe && !detail.kind.isMusic && subscribeTarget != nil
    let showSearch = canSearchResources
    let hasSecondaryRow = showRestart || showPlayed || showFavorite || showSubscribe || showSearch

    return VStack(spacing: isCompactLandscape ? 8 : 10) {
      if hasPlayAction {
        Button {
          Task { await triggerPrimaryPlay(detail, startFromBeginning: false) }
        } label: {
          CinemaPlayProgressPillLabel(
            title: playInfo.title,
            timecode: playInfo.timecode,
            useDotSeparator: playInfo.useDotSeparator,
            progressFraction: playInfo.progressFraction,
            isLoading: isLaunchingPlayback,
            isCompactLandscape: isCompactLandscape
          )
        }
        .buttonStyle(.plain)
        .disabled(isLaunchingPlayback)
        .accessibilityIdentifier("native-mediaserver-detail-play")
      }

      if hasSecondaryRow {
        HStack(spacing: 22) {
          if showRestart {
            Button {
              Task { await triggerPrimaryPlay(detail, startFromBeginning: true) }
            } label: {
              CinemaReplayPlayIcon()
                .foregroundStyle(.primary.opacity(0.68))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isLaunchingPlayback)
            .accessibilityLabel("从头播放")
            .accessibilityIdentifier("native-mediaserver-detail-restart")
          }

          if showPlayed {
            watchedIconButton(detail)
          }

          if showFavorite {
            favoriteIconButton(detail)
          }

          if showSubscribe, let ext = subscribeTarget {
            subscribeIconButton(detail, external: ext)
          }

          if showSearch {
            NavigationLink {
              resourceSearchDestination(detail)
            } label: {
              Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(.primary.opacity(0.68))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索资源")
            .accessibilityIdentifier("native-mediaserver-detail-search")
          }
        }
        .frame(maxWidth: .infinity)
      }
    }
    .frame(maxWidth: .infinity)
  }

  /// 已观看极简圆钮：已观看高亮翡翠绿实心勾，未观看保持克制浅描边。
  private func watchedIconButton(_ detail: MediaServerItemDetailDTO) -> some View {
    let isPlayed = detail.played == true
    let isMutating = updatingPlayedItemID == detail.itemId
    return Button {
      Task { await setPlayed(itemID: detail.itemId, played: !isPlayed) }
    } label: {
      Group {
        if isMutating {
          ProgressView()
            .controlSize(.small)
            .tint(isPlayed ? NativeTheme.success : .primary)
        } else {
          Image(systemName: isPlayed ? "checkmark.circle.fill" : "checkmark.circle")
            .font(.system(size: 20, weight: .regular))
            .foregroundStyle(isPlayed ? NativeTheme.success : .primary.opacity(0.68))
        }
      }
      .frame(width: 44, height: 44)
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(updatingPlayedItemID != nil || (resolvedServer ?? "").isEmpty)
    .accessibilityLabel(isPlayed ? "取消已观看" : "标记为已观看")
    .accessibilityIdentifier("native-mediaserver-detail-played")
  }

  /// 心形收藏极简图标按钮：已收藏高亮红色实心心形，未收藏展示克制空心轮廓。
  private func favoriteIconButton(_ detail: MediaServerItemDetailDTO) -> some View {
    let redAccent = Color(red: 1.0, green: 0.23, blue: 0.19)
    return Button {
      Task { await toggleFavorite(detail) }
    } label: {
      Group {
        if isUpdatingFavorite {
          ProgressView()
            .controlSize(.small)
            .tint(isFavorited ? redAccent : .primary)
        } else {
          Image(systemName: isFavorited ? "heart.fill" : "heart")
            .font(.system(size: 20, weight: .regular))
            .foregroundStyle(isFavorited ? redAccent : .primary.opacity(0.68))
            .scaleEffect(isFavorited ? 1.08 : 1.0)
        }
      }
      .frame(width: 44, height: 44)
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(isUpdatingFavorite || (resolvedServer ?? "").isEmpty)
    .animation(.spring(response: 0.28, dampingFraction: 0.62), value: isFavorited)
    .accessibilityLabel(isFavorited ? "取消收藏" : "收藏")
    .accessibilityIdentifier("native-mediaserver-detail-favorite")
  }

  /// 订阅/洗版极简图标按钮：长按弹出编辑订阅规则与订阅文件详情。
  private func subscribeIconButton(
    _ detail: MediaServerItemDetailDTO,
    external ext: (source: String, mediaID: String, type: String)
  ) -> some View {
    let subscribedNow = isCurrentlySubscribed(detail, external: ext)
    let knownID = resolvedSubscribeRecordID(detail, external: ext)
    let targetSeason = resolveCancelSeason(detail, external: ext)
    return Button {
      if subscribedNow {
        let titleText = detail.seriesName ?? detail.title
        let message =
          targetSeason.map { "确认取消《\(titleText)》第 \($0) 季的订阅吗？" }
          ?? "确认取消《\(titleText)》的订阅吗？"
        pendingCancelSubscribe = MediaServerCancelSubscribeTarget(
          source: ext.source,
          mediaID: ext.mediaID,
          type: ext.type,
          season: targetSeason,
          message: message
        )
      } else {
        subscriptionDraft = NativeSubscribeCreateSeed(
          name: subscriptionBaseTitle(detail), year: detail.yearText ?? "",
          mediaType: ext.type, mediaSource: ext.source, mediaID: ext.mediaID,
          season: ext.type == "电视剧"
            ? (selectedSeasonNumber ?? detail.seasonNumber ?? 1) : nil,
          upgrade: libraryComplete == true)
      }
    } label: {
      Group {
        if isSubscribing {
          ProgressView()
            .controlSize(.small)
            .tint(subscribedNow ? NativeTheme.success : .primary)
        } else {
          Image(systemName: subscribedNow ? "bookmark.fill" : "bookmark")
            .font(.system(size: 20, weight: .regular))
            .foregroundStyle(subscribedNow ? NativeTheme.success : .primary.opacity(0.68))
        }
      }
      .frame(width: 44, height: 44)
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(isSubscribing)
    .contextMenu {
      if subscribedNow {
        if let knownID, knownID > 0 {
          Button {
            openSubscribeEditor(detail, external: ext, subscribeID: knownID, season: targetSeason)
          } label: {
            Label("编辑订阅规则", systemImage: "slider.horizontal.3")
          }
        }
        Button {
          openSubscribeFiles(detail, external: ext)
        } label: {
          Label("订阅文件详情", systemImage: "doc.text.magnifyingglass")
        }
      }
    }
    .accessibilityLabel(subscribeButtonTitle(detail, subscribed: subscribedNow))
    .accessibilityIdentifier("native-mediaserver-detail-subscribe")
  }

  /// 顶部导航栏右上角圆形「···」更多操作菜单。
  private func overflowActionMenu(
    detail: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String)?,
    externalURL: URL?
  ) -> some View {
    let canTogglePlayed =
      !detail.kind.isMusic && detail.kind != .boxSet && !(resolvedServer ?? "").isEmpty
    return Menu {
      if let ext = external {
        NavigationLink {
          NativeMediaDetailPage(
            session: session,
            identity: NativeMediaIdentity(
              source: ext.source, mediaID: ext.mediaID, type: ext.type)
          )
        } label: {
          Label("查看刮削元数据详情", systemImage: "info.circle")
        }
        if canSubscribe && isCurrentlySubscribed(detail, external: ext) {
          Button {
            openSubscribeFiles(detail, external: ext)
          } label: {
            Label("订阅文件详情", systemImage: "doc.text.magnifyingglass")
          }
          if let subID = resolvedSubscribeRecordID(detail, external: ext), subID > 0 {
            let targetSeason = resolveCancelSeason(detail, external: ext)
            Button {
              openSubscribeEditor(detail, external: ext, subscribeID: subID, season: targetSeason)
            } label: {
              Label("编辑订阅规则", systemImage: "slider.horizontal.3")
            }
          }
        }
      }
      if let url = externalURL {
        Button {
          UIApplication.shared.open(url)
        } label: {
          Label("在外部媒体服务器打开", systemImage: "arrow.up.right.square")
        }
      }
      if canTogglePlayed {
        Button {
          Task { await setPlayed(itemID: detail.itemId, played: detail.played != true) }
        } label: {
          Label(
            detail.played == true ? "取消已观看" : "标记为已观看",
            systemImage: detail.played == true ? "arrow.uturn.backward" : "checkmark.circle"
          )
        }
        .disabled(updatingPlayedItemID != nil)
      }
    } label: {
      CinemaTopBarEllipsisLabel()
    }
    .accessibilityLabel("更多选项")
    .accessibilityIdentifier("native-mediaserver-detail-menu")
  }

  @ViewBuilder
  private func resourceSearchDestination(_ detail: MediaServerItemDetailDTO) -> some View {
    let searchTitle = detail.seriesName ?? detail.title
    if let ext = effectiveExternalIdentity {
      NativeResourceSearchPage(
        session: session,
        target: .media(
          identity: NativeMediaIdentity(source: ext.source, mediaID: ext.mediaID, type: ext.type),
          title: searchTitle,
          season: detail.seasonNumber
        )
      )
    } else {
      NativeResourceSearchPage(
        session: session,
        target: .lastResults,
        initialKeyword: searchTitle
      )
    }
  }

  // MARK: - Pre-Play Version / Audio / Subtitle Selector (Requirement #4)

  /// 随播前版本与分集归属刷新分卷，取消旧请求后不显示过期版本的分段。
  private func loadSelectedPartDetail() async {
    partDetail = nil
    guard let detail else { return }
    let ownerID = prePlayState.activeOwnerItemID ?? detail.itemId
    let targetID = MediaServerMultipart.detailItemID(
      itemID: ownerID, sourceID: activeMediaSource?.id, serverType: detail.serverType)
    if targetID == detail.itemId {
      partDetail = detail
      return
    }
    var query = [URLQueryItem(name: "itemid", value: targetID)]
    if let server = resolvedServer { query.append(URLQueryItem(name: "server", value: server)) }
    guard let endpoint = try? APIEndpoint(path: ["mediaserver", "detail"], query: query),
      let loaded = try? await session.request(
        endpoint, as: MediaServerItemDetailDTO.self,
        requiring: .init(category: .library)
      ).value, !Task.isCancelled
    else { return }
    partDetail = loaded
  }

  /// 展示按后端顺序排列的分段及各段时长，点选后从该段开始顺序连播。
  private func partSelector(_ selected: MediaServerItemDetailDTO) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("选段 · \(selected.partCount ?? selected.parts.count) 段").font(.headline)
      ForEach(Array(selected.parts.enumerated()), id: \.element.id) { index, part in
        Button {
          Task { await playSelectedPart(part.itemId) }
        } label: {
          HStack {
            Label("第 \(index + 1) 段 · \(part.name ?? selected.title)", systemImage: "play.circle")
              .lineLimit(1)
            Spacer()
            if let duration = part.durationMs, duration > 0 {
              Text(Duration.milliseconds(duration).formatted(.time(pattern: .hourMinuteSecond)))
                .font(.caption)
            }
          }
          .padding(.vertical, 6)
        }
        .disabled(isLaunchingPlayback)
        .accessibilityIdentifier("native-mediaserver-part-\(index + 1)")
      }
    }
  }

  /// 仍以原条目和已选版本起播，由统一入口展开该版本自己的分卷并保留同季队列。
  private func playSelectedPart(_ partID: String) async {
    guard let detail else { return }
    let ownerID = prePlayState.activeOwnerItemID ?? detail.itemId
    isLaunchingPlayback = true
    defer { isLaunchingPlayback = false }
    let queue = makeEpisodeQueue()
    let index = queue.firstIndex { $0.itemId == ownerID } ?? 0
    if let error = await NativeMediaPlaybackLauncher.shared.playMediaServerItem(
      session: session, itemID: ownerID, server: resolvedServer,
      title: partDetail?.title ?? detail.title,
      artworkURL: NativeMediaPlaybackLauncher.proxiedArtworkURL(
        session: session, raw: detail.poster),
      queue: queue, queueIndex: index,
      trackSelection: prePlayState.resolvedTrackSelection(
        for: ownerID, preferChineseSub: preferChineseSubtitle),
      partItemID: partID)
    {
      feedbackMessage = (error, true)
    }
  }

  /// 播前版本、音轨与字幕选择卡。
  private func prePlayTrackSelectorCard(
    sources: [MediaServerSourceDTO], source: MediaServerSourceDTO
  ) -> some View {
    CinematicPanel(padding: 0) {
      VStack(spacing: 0) {
        // 1. 版本 / 媒体规格行
        if sources.count > 1 {
          Menu {
            ForEach(sources) { candidate in
              Button {
                prePlayState.selectSource(
                  id: candidate.id, preferChineseSub: preferChineseSubtitle)
              } label: {
                if candidate.id == source.id {
                  Label(candidate.specSummary, systemImage: "checkmark")
                } else {
                  Text(candidate.specSummary)
                }
              }
            }
          } label: {
            selectorRow(label: "版本", value: source.specSummary, showChevron: true)
          }
          .accessibilityIdentifier("native-mediaserver-preplay-source")
        } else {
          selectorRow(
            label: detail?.kind == .audio ? "音频" : "视频",
            value: source.specSummary,
            showChevron: false
          )
        }

        // 2. 音轨选择行
        if !source.audioStreams.isEmpty {
          Divider().overlay(.primary.opacity(0.10)).padding(.leading, 16)
          Menu {
            ForEach(Array(source.audioStreams.enumerated()), id: \.element.id) { idx, stream in
              Button {
                prePlayState.selectAudio(stream)
              } label: {
                let isSelected = trackSelection.audioOrdinal == idx
                if isSelected {
                  Label(stream.resolvedLabel, systemImage: "checkmark")
                } else {
                  Text(stream.resolvedLabel)
                }
              }
            }
          } label: {
            selectorRow(
              label: "音轨",
              value: trackSelection.audioDisplayTitle
                ?? source.audioStreams.first?.resolvedLabel
                ?? "默认音轨",
              showChevron: source.audioStreams.count > 1
            )
          }
          .accessibilityIdentifier("native-mediaserver-preplay-audio")
        }

        // 3. 字幕选择行
        if !source.subtitleStreams.isEmpty {
          Divider().overlay(.primary.opacity(0.10)).padding(.leading, 16)
          Menu {
            Button {
              prePlayState.selectSubtitle(nil)
            } label: {
              if trackSelection.subtitleDisabled {
                Label("关闭字幕", systemImage: "checkmark")
              } else {
                Text("关闭字幕")
              }
            }
            ForEach(source.subtitleStreams) { stream in
              let isSelected = isSubtitleStreamSelected(stream, in: source)
              let tag = stream.isExternal ? "外挂" : "内嵌"
              Button {
                prePlayState.selectSubtitle(stream)
              } label: {
                if isSelected {
                  Label("\(tag) · \(stream.resolvedLabel)", systemImage: "checkmark")
                } else {
                  Text("\(tag) · \(stream.resolvedLabel)")
                }
              }
            }
          } label: {
            selectorRow(
              label: "字幕",
              value: trackSelection.subtitleDisabled
                ? "关闭字幕"
                : (trackSelection.subtitleDisplayTitle ?? "默认字幕"),
              showChevron: true
            )
          }
          .accessibilityIdentifier("native-mediaserver-preplay-subtitle")
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-mediaserver-preplay-selector")
  }

  /// iOS 设置风「左参数名 / 右参数值」选择行，视觉统一克制。
  private func selectorRow(label: String, value: String, showChevron: Bool) -> some View {
    HStack(spacing: 12) {
      Text(label)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary.opacity(0.76))
      Spacer(minLength: 12)
      Text(value)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .lineLimit(1)
        .multilineTextAlignment(.trailing)
      if showChevron {
        Image(systemName: "chevron.up.chevron.down")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.primary.opacity(0.45))
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 13)
    .contentShape(Rectangle())
  }

  private func isSubtitleStreamSelected(
    _ stream: MediaServerStreamDTO, in source: MediaServerSourceDTO
  ) -> Bool {
    guard !trackSelection.subtitleDisabled else { return false }
    if let extID = stream.subtitleId, !extID.isEmpty {
      return trackSelection.subtitleExternalID == extID
    }
    let embedded = source.subtitleStreams.filter { !$0.isExternal && $0.subtitleId == nil }
    guard let ordinal = embedded.firstIndex(where: { $0.id == stream.id }) else { return false }
    return trackSelection.subtitleExternalID == nil && trackSelection.subtitleOrdinal == ordinal
  }

  // MARK: - Collection Items Section (BoxSet -> Child Items)

  private func collectionGridColumns(for width: CGFloat) -> [GridItem] {
    let resolved = NativeDeviceLayout.resolvedContainerWidth(width)
    let count = NativeDeviceLayout.posterGridCount(
      for: min(resolved, 1020), isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
  }

  /// 合集详情页内嵌的子作品海报网格，点击后进入对应电影或剧集的原生媒体库详情页。
  private func collectionItemsSection(
    _ detail: MediaServerItemDetailDTO, containerWidth: CGFloat = 0
  ) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("合集内容")
          .font(.title3.weight(.bold))
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Text("共 \(collectionItems.count) 部")
          .font(.caption.weight(.medium))
          .foregroundStyle(.primary.opacity(0.60))
      }

      LazyVGrid(columns: collectionGridColumns(for: containerWidth), spacing: 16) {
        ForEach(collectionItems) { child in
          let zoomSourceID = "ms-collection|\(child.itemId)"
          NavigationLink {
            NativeMediaServerDetailPage(
              session: session,
              server: child.server ?? resolvedServer,
              itemID: child.itemId,
              fallbackTitle: child.title,
              fallbackItemType: child.itemType,
              fallbackPoster: child.poster ?? child.thumb
            )
            .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
          } label: {
            VStack(alignment: .leading, spacing: 6) {
              Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                  NativeMediaArtwork(
                    session: session,
                    reference: child.poster ?? child.thumb ?? child.backdrop,
                    role: .poster,
                    maximumWidth: 320
                  )
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .topTrailing) {
                  if child.played == true {
                    NativeMediaExistsBadge(size: 20)
                      .accessibilityHidden(true)
                      .padding(6)
                  } else if let rating = child.rating, rating > 0 {
                    Text(String(format: "%.1f", rating))
                      .font(.caption2.weight(.bold).monospacedDigit())
                      .foregroundStyle(.white)
                      .padding(.horizontal, 6)
                      .padding(.vertical, 2.5)
                      .background(.black.opacity(0.62), in: Capsule())
                      .padding(6)
                  }
                }
                .overlay {
                  RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                      .primary.opacity(colorScheme == .light ? 0.12 : 0.16), lineWidth: 0.6)
                }
                .nativeMediaZoomSource(id: zoomSourceID, in: detailZoomNamespace, cornerRadius: 12)

              Text(child.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

              if let year = child.yearText, !year.isEmpty {
                Text(year)
                  .font(.caption2)
                  .foregroundStyle(.primary.opacity(0.60))
                  .lineLimit(1)
              }

              Spacer(minLength: 0)
            }
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-mediaserver-collection-item-\(child.itemId)")
        }
      }
    }
  }

  // MARK: - Seasons Section (Series -> Seasons)

  private func seasonsSection(_ detail: MediaServerItemDetailDTO) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("分季")
          .font(.title3.weight(.bold))
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Text("共 \(seasons.count) 季")
          .font(.caption.weight(.medium))
          .foregroundStyle(.primary.opacity(0.60))
      }

      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 12) {
          ForEach(seasons) { season in
            let zoomSourceID = "ms-season|\(season.itemId)"
            NavigationLink {
              NativeMediaServerDetailPage(
                session: session,
                server: season.server ?? resolvedServer,
                itemID: season.itemId,
                fallbackTitle: season.title,
                fallbackItemType: "Season",
                fallbackPoster: season.poster ?? detail.poster
              )
              .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
            } label: {
              seasonCard(season, fallbackPoster: detail.poster, zoomSourceID: zoomSourceID)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-mediaserver-season-\(season.itemId)")
          }
        }
      }
      .scrollIndicators(.hidden)
    }
  }

  /// 季级海报只展示本季的未看集数，与媒体库和最新入库共用观看状态规则。
  private func seasonCard(
    _ season: MediaServerBrowseItemDTO, fallbackPoster: String?, zoomSourceID: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      NativeMediaArtwork(
        session: session,
        reference: season.poster ?? fallbackPoster,
        role: .poster,
        maximumWidth: 300
      )
      .frame(width: 112, height: 168)
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(alignment: .topTrailing) {
        NativeMediaWatchStateBadge(state: season.watchState)
          .padding(6)
      }
      .overlay {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(.primary.opacity(colorScheme == .light ? 0.12 : 0.16), lineWidth: 0.6)
      }
      .nativeMediaZoomSource(id: zoomSourceID, in: detailZoomNamespace, cornerRadius: 12)

      Text(season.title)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.primary)
        .lineLimit(1)

      if let count = season.childCount, count > 0 {
        Text("\(count) 集")
          .font(.caption2)
          .foregroundStyle(.primary.opacity(0.60))
      }
    }
    .frame(width: 112, alignment: .leading)
    .accessibilityElement(children: .combine)
    .accessibilityValue(season.watchState.accessibilityLabel ?? "")
  }

  // MARK: - Episodes Section (Series & Season 16:9 Horizontal Strip / Music Album Vertical Tracks)

  private func episodesSection(_ detail: MediaServerItemDetailDTO, isWide: Bool = false)
    -> some View
  {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(detail.kind == .musicAlbum ? "曲目列表" : "剧集列表")
          .font(.title3.weight(.bold))
          .accessibilityAddTraits(.isHeader)
        Spacer()
        if detail.kind == .series, seasons.count > 1 {
          Menu {
            ForEach(seasons) { s in
              Button {
                selectedSeasonNumber = s.seasonNumber
                Task { await loadEpisodesForSeason(seriesID: detail.itemId, season: s) }
              } label: {
                if selectedSeasonNumber == s.seasonNumber {
                  Label(s.title, systemImage: "checkmark")
                } else {
                  Text(s.title)
                }
              }
            }
          } label: {
            HStack(spacing: 4) {
              Text(
                seasons.first(where: { $0.seasonNumber == selectedSeasonNumber })?.title
                  ?? seasons.first?.title ?? "选择季"
              )
              .font(.caption.weight(.semibold))
              Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(appearance.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(appearance.accentColor.opacity(0.14), in: Capsule())
          }
          .accessibilityIdentifier("native-mediaserver-series-season-picker")
        } else if !episodes.isEmpty {
          Text("共 \(episodes.count) \(detail.kind == .musicAlbum ? "首" : "集")")
            .font(.caption.weight(.medium))
            .foregroundStyle(.primary.opacity(0.60))
        }
      }

      if detail.kind == .musicAlbum {
        if isLoadingTracks && episodes.isEmpty {
          NativeCardListSkeletonView(count: 6, style: .trackList)
        } else {
          CinematicPanel(padding: 0) {
            VStack(spacing: 0) {
              ForEach(Array(episodes.enumerated()), id: \.element.id) { index, ep in
                if index > 0 {
                  Divider().overlay(.primary.opacity(0.10)).padding(.leading, 54)
                }
                audioTrackRowCard(ep, index: index, parentDetail: detail)
              }
            }
          }
        }
      } else {
        let cardWidth: CGFloat = isWide ? 252 : 224
        let cardHeight: CGFloat = isWide ? 142 : 126
        ScrollViewReader { scrollProxy in
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
              ForEach(Array(episodes.enumerated()), id: \.element.id) { index, ep in
                landscapeEpisodeCard(
                  ep,
                  index: index,
                  parentDetail: detail,
                  cardWidth: cardWidth,
                  thumbHeight: cardHeight
                )
                .id(ep.id)
              }
            }
          }
          .onAppear {
            if let nextIdx = nextPlayableEpisodeIndex(),
              nextIdx > 0,
              episodes.indices.contains(nextIdx)
            {
              scrollProxy.scrollTo(episodes[nextIdx].id, anchor: .leading)
            }
          }
          .onChange(of: episodes.first?.id) { _ in
            if let nextIdx = nextPlayableEpisodeIndex(),
              episodes.indices.contains(nextIdx)
            {
              withAnimation(.easeOut(duration: 0.22)) {
                scrollProxy.scrollTo(episodes[nextIdx].id, anchor: .leading)
              }
            }
          }
        }
      }
    }
  }

  /// 剧集/分季 16:9 横版剧照卡片：优先读取单集横版截图 `thumb` / `backdrop`，左上角集号、右上角已看、底部进度与快速播放。
  private func landscapeEpisodeCard(
    _ ep: MediaServerBrowseItemDTO,
    index: Int,
    parentDetail: MediaServerItemDetailDTO,
    cardWidth: CGFloat,
    thumbHeight: CGFloat
  ) -> some View {
    let artworkRef = ep.thumb ?? ep.backdrop ?? parentDetail.backdrop ?? ep.poster
    let codeLabel = ep.episodeCode ?? String(format: "E%02d", ep.episodeNumber ?? (index + 1))
    let zoomSourceID = "ms-episode|\(ep.itemId)"

    return ZStack(alignment: .topLeading) {
      VStack(alignment: .leading, spacing: 7) {
        NavigationLink {
          NativeMediaServerDetailPage(
            session: session,
            server: ep.server ?? resolvedServer,
            itemID: ep.itemId,
            fallbackTitle: ep.title,
            fallbackItemType: ep.itemType,
            fallbackPoster: artworkRef
          )
          .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
        } label: {
          VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottom) {
              NativeMediaArtwork(
                session: session,
                reference: artworkRef,
                role: .backdrop,
                maximumWidth: 520
              )
              .frame(width: cardWidth, height: thumbHeight)
              .clipped()

              LinearGradient(
                colors: [.clear, .black.opacity(0.62)],
                startPoint: .center,
                endPoint: .bottom
              )
              .frame(height: thumbHeight * 0.52)

              if let progress = ep.progressFraction, progress > 0.01, ep.played != true {
                GeometryReader { bar in
                  ZStack(alignment: .leading) {
                    Rectangle().fill(.black.opacity(0.45))
                    Rectangle()
                      .fill(appearance.accentColor)
                      .frame(width: max(6, bar.size.width * progress))
                  }
                }
                .frame(height: 3)
              }
            }
            .frame(width: cardWidth, height: thumbHeight)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(alignment: .topLeading) {
              Text(codeLabel)
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.black.opacity(0.62), in: Capsule())
                .padding(8)
            }
            .overlay(alignment: .bottomLeading) {
              if let dur = ep.formattedDuration {
                Text(dur)
                  .font(.caption2.weight(.medium))
                  .foregroundStyle(.white.opacity(0.92))
                  .padding(.horizontal, 7)
                  .padding(.vertical, 2.5)
                  .background(.black.opacity(0.55), in: Capsule())
                  .padding(.leading, 8)
                  .padding(.bottom, 8)
              }
            }
            .overlay {
              RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.6)
            }
            .nativeMediaZoomSource(id: zoomSourceID, in: detailZoomNamespace, cornerRadius: 13)

            Text(ep.title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)

            if let overview = ep.overview?.trimmingCharacters(in: .whitespacesAndNewlines),
              !overview.isEmpty
            {
              Text(overview)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.64))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            }
          }
          .frame(width: cardWidth, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-mediaserver-episode-row-\(ep.itemId)")
      }

      Button {
        Task { await playEpisodeAt(index: index) }
      } label: {
        ZStack {
          Circle()
            .fill(.ultraThinMaterial)
            .overlay {
              Circle().strokeBorder(.white.opacity(0.32), lineWidth: 0.7)
            }
          Image(systemName: "play.fill")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .offset(x: 1)
        }
        .frame(width: 34, height: 34)
        .shadow(color: .black.opacity(0.32), radius: 5, y: 2)
      }
      .buttonStyle(.plain)
      .disabled(isLaunchingPlayback)
      .offset(x: cardWidth - 42, y: thumbHeight - 42)
      .accessibilityLabel("\(ep.played == true ? "已播放，再次播放" : "播放") \(ep.title)")
      .accessibilityIdentifier("native-mediaserver-episode-play-\(ep.itemId)")
    }
    .contextMenu {
      Button {
        Task { await setPlayed(itemID: ep.itemId, played: ep.played != true) }
      } label: {
        Label(
          ep.played == true ? "取消已播放" : "标记为已播放",
          systemImage: ep.played == true ? "arrow.uturn.backward" : "checkmark.circle")
      }
      .disabled(updatingPlayedItemID != nil)
    }
  }

  /// 音乐专辑曲目纵向行：对齐 Web `local.vue` 曲目列表，整行点按即可从当前曲目起播整张专辑队列。
  private func audioTrackRowCard(
    _ ep: MediaServerBrowseItemDTO, index: Int, parentDetail: MediaServerItemDetailDTO
  ) -> some View {
    let trackNum = ep.effectiveTrackNumber ?? (index + 1)
    let artistLine: String? = {
      guard let artist = ep.resolvedArtist, !artist.isEmpty else { return nil }
      if let albumArtist = parentDetail.resolvedArtist, albumArtist == artist {
        return nil
      }
      return artist
    }()
    return Button {
      Task { await playEpisodeAt(index: index) }
    } label: {
      HStack(alignment: .center, spacing: 12) {
        Text("\(trackNum)")
          .font(.subheadline.weight(.semibold).monospacedDigit())
          .foregroundStyle(.primary.opacity(0.55))
          .frame(width: 28, alignment: .center)

        VStack(alignment: .leading, spacing: 2) {
          Text(ep.title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
          if let artistLine {
            Text(artistLine)
              .font(.caption)
              .foregroundStyle(.primary.opacity(0.58))
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if let dur = ep.formattedTrackDuration {
          Text(dur)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.primary.opacity(0.58))
        }

        Image(systemName: "play.circle.fill")
          .font(.system(size: 24))
          .foregroundStyle(appearance.accentColor)
          .frame(width: 32, height: 32)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(isLaunchingPlayback)
    .accessibilityLabel("播放 \(ep.title)")
    .accessibilityIdentifier("native-mediaserver-episode-row-\(ep.itemId)")
    .contextMenu {
      Button {
        Task { await playEpisodeAt(index: index) }
      } label: {
        Label("播放", systemImage: "play.fill")
      }
      NavigationLink {
        NativeMediaServerDetailPage(
          session: session,
          server: ep.server ?? resolvedServer,
          itemID: ep.itemId,
          fallbackTitle: ep.title,
          fallbackItemType: ep.itemType,
          fallbackPoster: ep.poster ?? ep.thumb ?? parentDetail.poster
        )
      } label: {
        Label("查看曲目详情", systemImage: "info.circle")
      }
    }
  }

  /// 集详情页下方的本季分集横向速览条，优先使用单集横版截图。
  private func adjacentEpisodesStrip(_ detail: MediaServerItemDetailDTO) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("本季更多剧集")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 10) {
          ForEach(episodes) { ep in
            let isCurrent = ep.itemId == detail.itemId
            let epArtwork = ep.thumb ?? ep.backdrop ?? detail.backdrop ?? ep.poster
            let zoomSourceID = "ms-adjacent-ep|\(ep.itemId)"
            NavigationLink {
              NativeMediaServerDetailPage(
                session: session,
                server: ep.server ?? resolvedServer,
                itemID: ep.itemId,
                fallbackTitle: ep.title,
                fallbackItemType: "Episode",
                fallbackPoster: epArtwork
              )
              .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
            } label: {
              VStack(alignment: .leading, spacing: 5) {
                NativeMediaArtwork(
                  session: session,
                  reference: epArtwork,
                  role: .backdrop,
                  maximumWidth: 320
                )
                .frame(width: 146, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                      isCurrent ? appearance.accentColor : .white.opacity(0.14),
                      lineWidth: isCurrent ? 2 : 0.6
                    )
                }
                .nativeMediaZoomSource(
                  id: isCurrent ? nil : zoomSourceID, in: detailZoomNamespace, cornerRadius: 10)
                Text(ep.episodeCode.map { "\($0) · \(ep.title)" } ?? ep.title)
                  .font(.caption.weight(isCurrent ? .bold : .medium))
                  .foregroundStyle(isCurrent ? appearance.accentColor : .primary)
                  .lineLimit(1)
              }
              .frame(width: 146, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(isCurrent)
          }
        }
      }
    }
  }

  // MARK: - Synopsis / Cast / Metadata

  @ViewBuilder
  private func synopsisSection(_ detail: MediaServerItemDetailDTO) -> some View {
    if let overview = detail.overview?.trimmingCharacters(in: .whitespacesAndNewlines),
      !overview.isEmpty
    {
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .firstTextBaseline) {
          Text("剧情简介")
            .font(.headline.weight(.bold))
            .accessibilityAddTraits(.isHeader)
          Spacer(minLength: 8)
          if overview.count > 120 {
            Button(synopsisExpanded ? "收起" : "展开全部") {
              withAnimation(.easeInOut(duration: 0.2)) { synopsisExpanded.toggle() }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(appearance.accentColor)
            .buttonStyle(.plain)
          }
        }
        Text(overview)
          .font(.subheadline)
          .lineSpacing(5.5)
          .foregroundStyle(.primary.opacity(0.82))
          .lineLimit(synopsisExpanded ? nil : 4)
      }
      .padding(.horizontal, 2)
      .padding(.vertical, 2)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func castSection(_ people: [MediaServerPersonDTO]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("演职员")
        .font(.title3.weight(.bold))
        .accessibilityAddTraits(.isHeader)
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 14) {
          ForEach(people.prefix(18), id: \.stableID) { person in
            VStack(spacing: 6) {
              Group {
                if let image = person.image, !image.isEmpty {
                  NativeMediaArtwork(
                    session: session, reference: image, role: .poster, maximumWidth: 180)
                } else {
                  ZStack {
                    Circle().fill(.primary.opacity(colorScheme == .light ? 0.08 : 0.10))
                    Image(systemName: "person.fill")
                      .font(.title3)
                      .foregroundStyle(.primary.opacity(0.55))
                  }
                }
              }
              .frame(width: 68, height: 68)
              .clipShape(Circle())
              .overlay {
                Circle().strokeBorder(
                  .primary.opacity(colorScheme == .light ? 0.12 : 0.16), lineWidth: 0.6)
              }

              Text(person.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
              if let role = person.role ?? person.type, !role.isEmpty {
                Text(role)
                  .font(.caption2)
                  .foregroundStyle(.primary.opacity(0.58))
                  .lineLimit(1)
              }
            }
            .frame(width: 76)
          }
        }
      }
      .scrollIndicators(.hidden)
    }
  }

  private func metadataCard(_ detail: MediaServerItemDetailDTO) -> some View {
    let rows = metadataRows(detail)
    return Group {
      if !rows.isEmpty {
        CinematicPanel(padding: 0) {
          VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
              if idx > 0 {
                Divider().overlay(.primary.opacity(0.10)).padding(.leading, 16)
              }
              HStack(spacing: 12) {
                Text(row.0)
                  .font(.subheadline)
                  .foregroundStyle(.primary.opacity(0.68))
                Spacer(minLength: 12)
                Text(row.1)
                  .font(.subheadline.weight(.medium))
                  .foregroundStyle(.primary)
                  .multilineTextAlignment(.trailing)
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 11)
            }
          }
        }
      }
    }
  }

  // MARK: - 类似作品 / 链接 / 媒体信息（横向流式卡片）

  /// 类似作品横向竖版海报栏：2:3 海报 + 右下角暗色半透评分胶囊 + 标题 + 年份。
  private func similarWorksSection(_ detail: MediaServerItemDetailDTO) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("类似作品")
        .font(.title3.weight(.bold))
        .accessibilityAddTraits(.isHeader)

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 12) {
          ForEach(similarItems.prefix(16)) { item in
            let zoomSourceID = "ms-similar|\(item.id)"
            switch item.destination {
            case .externalMedia(let identity):
              NavigationLink {
                NativeMediaDetailPage(session: session, identity: identity)
                  .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
              } label: {
                similarWorkPosterTile(item, zoomSourceID: zoomSourceID)
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("native-mediaserver-similar-\(item.id)")

            case .libraryItem(let srv, let targetID, let itemType):
              NavigationLink {
                NativeMediaServerDetailPage(
                  session: session,
                  server: srv ?? resolvedServer,
                  itemID: targetID,
                  fallbackTitle: item.title,
                  fallbackItemType: itemType,
                  fallbackPoster: item.poster
                )
                .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
              } label: {
                similarWorkPosterTile(item, zoomSourceID: zoomSourceID)
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("native-mediaserver-similar-\(item.id)")

            case .none:
              similarWorkPosterTile(item, zoomSourceID: nil)
            }
          }
        }
      }
    }
    .accessibilityIdentifier("native-mediaserver-similar-section")
  }

  private func similarWorkPosterTile(
    _ item: MediaServerSimilarCardItem, zoomSourceID: String?
  ) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      NativeMediaArtwork(
        session: session,
        reference: item.poster,
        role: .poster,
        maximumWidth: 360
      )
      .frame(width: 114, height: 171)
      .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
      .overlay(alignment: .bottomTrailing) {
        if let rating = item.rating, rating > 0 {
          Text(String(format: "%.1f", rating))
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(.black.opacity(0.68), in: Capsule())
            .padding(6)
        }
      }
      .overlay {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
          .strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
      }
      .nativeMediaZoomSource(id: zoomSourceID, in: detailZoomNamespace, cornerRadius: 13)

      Text(item.title)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.primary)
        .lineLimit(1)

      if let year = item.year, !year.isEmpty {
        Text(year)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .frame(width: 114, alignment: .leading)
  }

  /// 外部资料站链接胶囊横栏（豆瓣、IMDb、TheMovieDb、Trakt、TheTVDB 等）。
  private func externalLinksSection(_ links: [MediaServerExternalLinkChip]) -> some View {
    let isLight = colorScheme == .light
    return VStack(alignment: .leading, spacing: 12) {
      Text("链接")
        .font(.title3.weight(.bold))
        .accessibilityAddTraits(.isHeader)

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          ForEach(links) { link in
            Button {
              UIApplication.shared.open(link.url)
            } label: {
              HStack(spacing: 6) {
                Image(systemName: "link")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.secondary)
                Text(link.title)
                  .font(.footnote.weight(.medium))
                  .foregroundStyle(.primary.opacity(0.90))
              }
              .padding(.horizontal, 14)
              .padding(.vertical, 8.5)
              .background {
                Capsule()
                  .fill(isLight ? Color.black.opacity(0.045) : Color.white.opacity(0.055))
                  .overlay {
                    Capsule()
                      .strokeBorder(
                        isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.16),
                        lineWidth: 0.8
                      )
                  }
              }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-mediaserver-link-\(link.id)")
          }
        }
      }
    }
    .accessibilityIdentifier("native-mediaserver-links-section")
  }

  /// 解析当前作品可用的全部外部站点链接。
  private func resolvedExternalLinks(
    _ detail: MediaServerItemDetailDTO
  ) -> [MediaServerExternalLinkChip] {
    let isTV = detail.kind.isTelevisionHierarchy || detail.mediaType == "电视剧"
    let doubanID = Self.cleanExternalID(
      enrichedIDs.doubanID ?? detail.doubanId ?? parentSeriesDetail?.doubanId)
    let imdbID = Self.cleanExternalID(
      enrichedIDs.imdbID ?? detail.imdbId ?? parentSeriesDetail?.imdbId)
    let tmdbID = Self.cleanExternalID(
      enrichedIDs.tmdbID ?? detail.tmdbId ?? parentSeriesDetail?.tmdbId)
    let tvdbID = Self.cleanExternalID(
      enrichedIDs.tvdbID ?? detail.tvdbId ?? parentSeriesDetail?.tvdbId)
    let bangumiID = Self.cleanExternalID(enrichedIDs.bangumiID)

    var items: [MediaServerExternalLinkChip] = []
    if let doubanID, let url = URL(string: "https://movie.douban.com/subject/\(doubanID)/") {
      items.append(MediaServerExternalLinkChip(id: "douban", title: "豆瓣", url: url))
    }
    if let imdbID, let url = URL(string: "https://www.imdb.com/title/\(imdbID)/") {
      items.append(MediaServerExternalLinkChip(id: "imdb", title: "IMDb", url: url))
    }
    if let tmdbID,
      let url = URL(string: "https://www.themoviedb.org/\(isTV ? "tv" : "movie")/\(tmdbID)")
    {
      items.append(MediaServerExternalLinkChip(id: "tmdb", title: "TheMovieDb", url: url))
    }
    if let imdbID,
      let encoded = imdbID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
      let url = URL(string: "https://trakt.tv/search/imdb?query=\(encoded)")
    {
      items.append(MediaServerExternalLinkChip(id: "trakt", title: "Trakt", url: url))
    } else if let tmdbID,
      let encoded = tmdbID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
      let url = URL(
        string: "https://trakt.tv/search/tmdb/\(encoded)?id_type=\(isTV ? "show" : "movie")")
    {
      items.append(MediaServerExternalLinkChip(id: "trakt", title: "Trakt", url: url))
    }
    if let tvdbID,
      let url = URL(
        string: "https://www.thetvdb.com/dereferrer/\(isTV ? "series" : "movie")/\(tvdbID)")
    {
      items.append(MediaServerExternalLinkChip(id: "tvdb", title: "TheTVDB", url: url))
    }
    if let bangumiID, let url = URL(string: "https://bgm.tv/subject/\(bangumiID)") {
      items.append(MediaServerExternalLinkChip(id: "bangumi", title: "Bangumi", url: url))
    }
    if let playURLText = detail.playUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
      !playURLText.isEmpty,
      let webURL = URL(string: playURLText),
      let scheme = webURL.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    {
      items.append(
        MediaServerExternalLinkChip(
          id: "server-web",
          title: resolvedServer ?? "媒体库网页",
          url: webURL
        )
      )
    }
    return items
  }

  /// 媒体信息横向流式轨道参数卡片（视频 / 音频 / 字幕）。
  private func mediaStreamsInfoSection(_ source: MediaServerSourceDTO) -> some View {
    let summaryParts: [String] = {
      var parts: [String] = []
      if let container = source.container?.trimmingCharacters(in: .whitespacesAndNewlines),
        !container.isEmpty
      {
        parts.append(container.uppercased())
      }
      if let size = source.size, size > 0 {
        parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
      }
      return parts
    }()

    return VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Text("媒体信息")
          .font(.title3.weight(.bold))
          .accessibilityAddTraits(.isHeader)
        Spacer()
        if !summaryParts.isEmpty {
          Text(summaryParts.joined(separator: " · "))
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
        }
      }

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 12) {
          ForEach(Array(source.videoStreams.enumerated()), id: \.element.id) { idx, stream in
            mediaStreamInfoCard(
              symbol: "video",
              title: "视频",
              isSelected: source.videoStreams.count > 1 && idx == 0,
              rows: videoStreamRows(stream, sourceBitrate: source.bitrate)
            )
          }

          ForEach(Array(source.audioStreams.enumerated()), id: \.element.id) { idx, stream in
            let selected =
              trackSelection.audioOrdinal != nil
              ? trackSelection.audioOrdinal == idx
              : stream.isDefault
            mediaStreamInfoCard(
              symbol: "speaker.wave.2",
              title: "音频",
              isSelected: selected,
              rows: audioStreamRows(stream)
            )
          }

          ForEach(source.subtitleStreams) { stream in
            let selected =
              isSubtitleStreamSelected(stream, in: source)
              || (trackSelection.subtitleOrdinal == nil
                && trackSelection.subtitleExternalID == nil
                && !trackSelection.subtitleDisabled
                && stream.isDefault)
            mediaStreamInfoCard(
              symbol: "captions.bubble",
              title: "字幕",
              isSelected: selected,
              rows: subtitleStreamRows(stream)
            )
          }
        }
      }
    }
    .accessibilityIdentifier("native-mediaserver-mediainfo-section")
  }

  private func mediaStreamInfoCard(
    symbol: String,
    title: String,
    isSelected: Bool,
    rows: [(String, String)]
  ) -> some View {
    let isLight = colorScheme == .light
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: symbol)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.primary.opacity(0.88))
        Text(title)
          .font(.callout.weight(.semibold))
          .foregroundStyle(.primary)
        if isSelected {
          Image(systemName: "checkmark")
            .font(.footnote.weight(.bold))
            .foregroundStyle(.primary)
        }
        Spacer(minLength: 0)
      }
      .padding(.bottom, 2)

      VStack(alignment: .leading, spacing: 8) {
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(row.0)
              .font(.footnote)
              .foregroundStyle(.primary.opacity(0.84))
            Text(row.1)
              .font(.footnote)
              .foregroundStyle(.secondary)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
          }
        }
      }
    }
    .padding(16)
    .frame(width: 248, alignment: .topLeading)
    .background {
      shape
        .fill(isLight ? Color.black.opacity(0.035) : Color.white.opacity(0.045))
        .overlay {
          shape.strokeBorder(
            isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.14),
            lineWidth: 0.8
          )
        }
    }
  }

  private func videoStreamRows(
    _ stream: MediaServerStreamDTO, sourceBitrate: Int?
  ) -> [(String, String)] {
    var rows: [(String, String)] = []
    func appendIfPresent(_ key: String, _ raw: String?) {
      guard let val = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty else {
        return
      }
      rows.append((key, val))
    }
    appendIfPresent("标题", stream.displayTitle ?? stream.resolvedLabel)
    appendIfPresent("内嵌标题", stream.title)
    appendIfPresent("编码", stream.codec)
    appendIfPresent("分辨率", stream.formattedResolution)
    appendIfPresent("帧率", stream.frameRate)
    let fallbackBitrate: String? = {
      if let formatted = stream.formattedBitrate { return formatted }
      guard let sb = sourceBitrate, sb > 0 else { return nil }
      return sb >= 2_000_000
        ? String(format: "%.1fmbps", Double(sb) / 1_000_000.0)
        : "\(Int((Double(sb) / 1_000.0).rounded()))kbps"
    }()
    appendIfPresent("比特率", fallbackBitrate)
    appendIfPresent("动态范围", stream.videoRange)
    appendIfPresent("配置", stream.profile)
    appendIfPresent("等级", stream.level)
    appendIfPresent("长宽比", stream.inferredAspectRatio)
    if let interlaced = stream.isInterlaced {
      rows.append(("交错", interlaced ? "是" : "否"))
    }
    appendIfPresent("基色", stream.colorPrimaries)
    appendIfPresent("色域", stream.colorSpace)
    if let depth = stream.bitDepth, depth > 0 {
      rows.append(("位深", String(depth)))
    }
    return rows
  }

  private func audioStreamRows(_ stream: MediaServerStreamDTO) -> [(String, String)] {
    var rows: [(String, String)] = []
    func appendIfPresent(_ key: String, _ raw: String?) {
      guard let val = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty else {
        return
      }
      rows.append((key, val))
    }
    appendIfPresent("标题", stream.displayTitle ?? stream.resolvedLabel)
    appendIfPresent("内嵌标题", stream.title)
    appendIfPresent("语言", stream.language)
    appendIfPresent("布局", stream.channelLayout)
    if let ch = stream.channels, ch > 0 {
      rows.append(("声道", String(ch)))
    }
    appendIfPresent("编码", stream.codec)
    appendIfPresent("比特率", stream.formattedBitrate)
    appendIfPresent("采样率", stream.formattedSampleRate)
    rows.append(("外部", stream.isExternal ? "是" : "否"))
    rows.append(("默认", stream.isDefault ? "是" : "否"))
    return rows
  }

  private func subtitleStreamRows(_ stream: MediaServerStreamDTO) -> [(String, String)] {
    var rows: [(String, String)] = []
    func appendIfPresent(_ key: String, _ raw: String?) {
      guard let val = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty else {
        return
      }
      rows.append((key, val))
    }
    appendIfPresent("标题", stream.displayTitle ?? stream.resolvedLabel)
    appendIfPresent("内嵌标题", stream.title)
    appendIfPresent("语言", stream.language)
    appendIfPresent("编码", stream.codec)
    rows.append(("强制", stream.isForced ? "是" : "否"))
    rows.append(("外部", stream.isExternal ? "是" : "否"))
    rows.append(("默认", stream.isDefault ? "是" : "否"))
    return rows
  }

  nonisolated private static func cleanExternalID(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty,
      trimmed != "0",
      trimmed.lowercased() != "none",
      trimmed.lowercased() != "null"
    else { return nil }
    return trimmed
  }

  private func feedbackBanner(_ text: String, isError: Bool) -> some View {
    CinematicPanel(padding: 12) {
      HStack(spacing: 10) {
        Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
          .foregroundStyle(isError ? .orange : NativeTheme.success)
        Text(text)
          .font(.subheadline)
          .foregroundStyle(.primary.opacity(0.92))
        Spacer(minLength: 0)
        Button {
          feedbackMessage = nil
        } label: {
          Image(systemName: "xmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.60))
        }
        .buttonStyle(.plain)
      }
    }
  }

  private var failureCard: some View {
    CinematicPanel {
      VStack(spacing: 12) {
        Image(systemName: "exclamationmark.triangle")
          .font(.title2)
          .foregroundStyle(.orange)
        Text("无法读取媒体详情")
          .font(.headline)
        Button("重试") {
          Task { await loadAll() }
        }
        .buttonStyle(.borderedProminent)
        .tint(appearance.accentColor)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 14)
    }
  }

  // MARK: - Formatting Helpers

  private func resolvedSeriesTitle(_ detail: MediaServerItemDetailDTO) -> String? {
    if let series = detail.seriesName?.trimmingCharacters(in: .whitespacesAndNewlines),
      !series.isEmpty
    {
      return series
    }
    if let parentTitle = parentSeriesDetail?.title.trimmingCharacters(in: .whitespacesAndNewlines),
      !parentTitle.isEmpty,
      detail.kind == .episode || detail.kind == .season
    {
      return parentTitle
    }
    return nil
  }

  private func resolvedSeasonContextLabel(_ detail: MediaServerItemDetailDTO) -> String? {
    guard detail.kind == .episode else { return nil }
    if let seasonName = detail.seasonName?.trimmingCharacters(in: .whitespacesAndNewlines),
      !seasonName.isEmpty,
      seasonName != resolvedSeriesTitle(detail)
    {
      return seasonName
    }
    return detail.seasonNumber.map { $0 == 0 ? "特别篇" : "第 \($0) 季" }
  }

  private func navigationBarTitle(_ detail: MediaServerItemDetailDTO) -> String {
    if detail.kind == .episode,
      let series = resolvedSeriesTitle(detail),
      !detail.title.contains(series)
    {
      return "\(series) · \(detail.title)"
    }
    return heroDisplayTitle(detail)
  }

  private func heroDisplayTitle(_ detail: MediaServerItemDetailDTO) -> String {
    if detail.kind == .season, let series = detail.seriesName, !series.isEmpty {
      return "\(series) · \(detail.title)"
    }
    return detail.title
  }

  private func displayedRatings(_ detail: MediaServerItemDetailDTO) -> [NativeMediaRatingBadge] {
    if !multiRatings.isEmpty {
      return multiRatings
    }
    let inferredSource: String? =
      if let ms = detail.mediaSource, !ms.isEmpty {
        ms
      } else if Self.cleanExternalID(detail.imdbId) != nil {
        "imdb"
      } else if Self.cleanExternalID(detail.tmdbId) != nil {
        "themoviedb"
      } else if Self.cleanExternalID(detail.doubanId) != nil {
        "douban"
      } else {
        nil
      }
    return NativeMediaRatingsStore.seedBadges(
      source: inferredSource,
      voteAverage: detail.rating,
      criticRating: detail.criticRating,
      serverRatings: detail.ratings
    )
  }

  private func metadataLineParts(_ detail: MediaServerItemDetailDTO) -> [String] {
    var parts: [String] = []
    if detail.kind == .episode, let s = detail.seasonNumber, let e = detail.episodeNumber {
      parts.append(String(format: "S%02dE%02d", s, e))
    }
    if detail.kind == .audio {
      if let dur = detail.formattedTrackDuration { parts.append(dur) }
    } else if let dur = detail.formattedDuration {
      parts.append(dur)
    }
    if let dateText = CinemaPlaybackFormatting.formatPremiereDate(
      detail.premiereDate, fallbackYear: detail.yearText)
    {
      parts.append(dateText)
    }
    if detail.kind == .series {
      if let sc = detail.seasonCount, sc > 0 { parts.append("共 \(sc) 季") }
      if let ec = detail.episodeCount, ec > 0 { parts.append("\(ec) 集") }
    } else if detail.kind == .season, let ec = detail.episodeCount ?? detail.childCount, ec > 0 {
      parts.append("共 \(ec) 集")
    } else if detail.kind == .musicAlbum,
      let count = (episodes.isEmpty ? (detail.childCount ?? detail.episodeCount) : episodes.count),
      count > 0
    {
      parts.append("共 \(count) 首")
    } else if detail.kind == .boxSet,
      let count = detail.childCount ?? (collectionItems.isEmpty ? nil : collectionItems.count),
      count > 0
    {
      parts.append("共 \(count) 部")
    }
    if !detail.kind.isMusic && detail.kind != .boxSet, let source = displayInfoMediaSource {
      if let video = source.videoStreams.first {
        if let res = video.resolutionLabel { parts.append(res) }
        if let range = CinemaPlaybackFormatting.formatVideoRange(video.videoRange) {
          parts.append(range)
        }
        if let fps = CinemaPlaybackFormatting.formatFrameRate(video.frameRate) {
          parts.append(fps)
        }
      }
      if let sizeText = CinemaPlaybackFormatting.formatCompactFileSize(source.size) {
        parts.append(sizeText)
      }
    }
    if displayedRatings(detail).isEmpty, let rating = detail.rating, rating > 0 {
      parts.append(String(format: "★ %.1f", rating))
    }
    return parts
  }

  private func metadataRows(_ detail: MediaServerItemDetailDTO) -> [(String, String)] {
    var rows: [(String, String)] = []
    if let orig = detail.originalTitle, !orig.isEmpty, orig != detail.title {
      rows.append(("原名", orig))
    }
    if let premiere = detail.premiereDate, !premiere.isEmpty {
      rows.append(("首播/发行", premiere))
    }
    if !detail.studios.isEmpty {
      rows.append(("制作/发行", detail.studios.prefix(3).joined(separator: "、")))
    }
    if let tmdb = detail.tmdbId, !tmdb.isEmpty { rows.append(("TMDB", tmdb)) }
    if let imdb = detail.imdbId, !imdb.isEmpty { rows.append(("IMDb", imdb)) }
    if let douban = detail.doubanId, !douban.isEmpty { rows.append(("豆瓣", douban)) }
    return rows
  }

  private func canInitiatePlayback(_ detail: MediaServerItemDetailDTO) -> Bool {
    if detail.kind.isDirectlyPlayable || detail.canPlay { return true }
    if detail.kind == .series || detail.kind == .season || detail.kind == .musicAlbum,
      !episodes.isEmpty
    {
      return true
    }
    return false
  }

  /// 解析一级播放胶囊所需的文案、断点时间码与内嵌进度比例。
  private func primaryPlayPresentation(
    _ detail: MediaServerItemDetailDTO
  ) -> PrimaryPlayPresentation {
    if detail.kind.isDirectlyPlayable {
      let played = detail.played == true
      let resumeMs = (!played && (detail.resumePositionMs ?? 0) > 0)
        ? (detail.resumePositionMs ?? 0) : 0
      let durationMs = detail.durationMs ?? activeMediaSource?.durationMs
      let progress = CinemaPlaybackFormatting.progressFraction(
        resumeMs: resumeMs,
        durationMs: durationMs,
        playedPercentage: detail.playedPercentage,
        isPlayed: played
      )
      return PrimaryPlayPresentation(
        title: "播放",
        timecode: resumeMs > 0 ? CinemaPlaybackFormatting.formatTimecode(ms: resumeMs) : nil,
        useDotSeparator: false,
        progressFraction: progress,
        resumeMs: resumeMs,
        isPlayed: played
      )
    }
    if detail.kind == .series || detail.kind == .season {
      if let target = nextPlayableEpisodeIndex(), episodes.indices.contains(target) {
        let ep = episodes[target]
        let epPlayed = ep.played == true
        let epResumeMs = (!epPlayed && (ep.resumePositionMs ?? 0) > 0)
          ? (ep.resumePositionMs ?? 0) : 0
        let progress = CinemaPlaybackFormatting.progressFraction(
          resumeMs: epResumeMs,
          durationMs: ep.durationMs,
          playedPercentage: ep.playedPercentage,
          isPlayed: epPlayed
        )
        let title = ep.episodeCode.map { "播放 \($0)" } ?? "播放"
        return PrimaryPlayPresentation(
          title: title,
          timecode: epResumeMs > 0 ? CinemaPlaybackFormatting.formatTimecode(ms: epResumeMs) : nil,
          useDotSeparator: ep.episodeCode != nil,
          progressFraction: progress,
          resumeMs: epResumeMs,
          isPlayed: epPlayed
        )
      }
      return PrimaryPlayPresentation(
        title: detail.kind == .season ? "播放本季" : "播放",
        timecode: nil,
        useDotSeparator: false,
        progressFraction: 0,
        resumeMs: 0,
        isPlayed: detail.played == true
      )
    }
    if detail.kind == .musicAlbum {
      if let target = nextPlayableEpisodeIndex(), episodes.indices.contains(target) {
        let track = episodes[target]
        let trackPlayed = track.played == true
        let trackResumeMs = (!trackPlayed && (track.resumePositionMs ?? 0) > 0)
          ? (track.resumePositionMs ?? 0) : 0
        if trackResumeMs > 0 {
          let progress = CinemaPlaybackFormatting.progressFraction(
            resumeMs: trackResumeMs,
            durationMs: track.durationMs,
            playedPercentage: track.playedPercentage,
            isPlayed: trackPlayed
          )
          return PrimaryPlayPresentation(
            title: "播放",
            timecode: CinemaPlaybackFormatting.formatTimecode(ms: trackResumeMs),
            useDotSeparator: false,
            progressFraction: progress,
            resumeMs: trackResumeMs,
            isPlayed: trackPlayed
          )
        }
      }
      return PrimaryPlayPresentation(
        title: "播放全部",
        timecode: nil,
        useDotSeparator: false,
        progressFraction: 0,
        resumeMs: 0,
        isPlayed: false
      )
    }
    return PrimaryPlayPresentation(
      title: "播放",
      timecode: nil,
      useDotSeparator: false,
      progressFraction: 0,
      resumeMs: 0,
      isPlayed: detail.played == true
    )
  }

  /// 当前季必须独立匹配，不能因同剧其他季已有订阅而阻止新增。
  private func isCurrentlySubscribed(
    _ detail: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String)
  ) -> Bool {
    if external.type == "电视剧" {
      if let season = selectedSeasonNumber ?? detail.seasonNumber {
        return subscribedSeasons.contains(season) || (subscribedSeasons.isEmpty && isSubscribed)
      }
      return !subscribedSeasons.isEmpty || isSubscribed
    }
    return isSubscribed
  }

  private func resolveCancelSeason(
    _ detail: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String)
  ) -> Int? {
    guard external.type == "电视剧" else { return nil }
    if let season = detail.seasonNumber {
      return season
    }
    if let selectedSeasonNumber, subscribedSeasons.contains(selectedSeasonNumber) {
      return selectedSeasonNumber
    }
    return subscribedSeasons.sorted().first
  }

  /// 剧集以整剧命名，电影在服务器返回空 series_name 时仍使用自身标题。
  private func subscriptionBaseTitle(_ detail: MediaServerItemDetailDTO) -> String {
    if let seriesName = detail.seriesName, !seriesName.isEmpty { return seriesName }
    return detail.title
  }

  /// 完整入库时显示洗版入口，已有订阅仍优先显示其状态。
  private func subscribeButtonTitle(
    _ detail: MediaServerItemDetailDTO, subscribed: Bool
  ) -> String {
    if subscribed {
      if detail.kind == .series, subscribedSeasons.count > 0 {
        return "已订阅 \(subscribedSeasons.count) 季"
      }
      return "已订阅"
    }
    if libraryComplete == true { return "洗版" }
    if detail.kind == .season || detail.kind == .episode { return "订阅本季" }
    return "订阅"
  }

  private func nextPlayableEpisodeIndex() -> Int? {
    if detail?.kind == .musicAlbum {
      if let resumeIdx = episodes.firstIndex(where: {
        $0.played != true && (($0.resumePositionMs ?? 0) > 0 || ($0.playedPercentage ?? 0) > 1)
      }) {
        return resumeIdx
      }
    } else if let resumeIdx = episodes.firstIndex(where: {
      ($0.resumePositionMs ?? 0) > 0 && $0.played != true
    }) {
      return resumeIdx
    }
    if let unplayedIdx = episodes.firstIndex(where: { $0.played != true }) {
      return unplayedIdx
    }
    return episodes.isEmpty ? nil : 0
  }

  // MARK: - Playback & Subscribe Actions

  /// 构造保留服务端顺序的同季或专辑队列。
  private func makeEpisodeQueue() -> [MediaPlaybackQueueItem] {
    let isAlbum = detail?.kind == .musicAlbum
    let albumTitle = isAlbum ? detail?.title : nil
    let albumArtist = isAlbum ? detail?.resolvedArtist : nil
    return episodes.map { ep in
      let rawArt =
        isAlbum ? (ep.poster ?? ep.thumb ?? detail?.poster) : (ep.thumb ?? ep.poster)
      return MediaPlaybackQueueItem(
        itemId: ep.itemId,
        title: ep.title,
        server: ep.server ?? resolvedServer,
        artworkURL: NativeMediaPlaybackLauncher.proxiedArtworkURL(
          session: session, raw: rawArt
        )?.absoluteString,
        artist: isAlbum ? (ep.resolvedArtist ?? albumArtist) : nil,
        album: albumTitle,
        subtitle: isAlbum ? (ep.resolvedArtist ?? albumTitle) : ep.episodeCode,
        durationMs: ep.durationMs
      )
    }
  }

  /// 从主操作入口播放当前作品或其默认分集；`startFromBeginning` 为真时强制从 `00:00:00` 起播。
  private func triggerPrimaryPlay(
    _ detail: MediaServerItemDetailDTO,
    startFromBeginning: Bool = false
  ) async {
    if detail.kind.isDirectlyPlayable {
      isLaunchingPlayback = true
      defer { isLaunchingPlayback = false }
      let queue = detail.kind == .episode ? makeEpisodeQueue() : []
      let queueIndex = queue.firstIndex(where: { $0.itemId == detail.itemId }) ?? 0
      let playTitle: String =
        if detail.kind == .episode, let s = detail.seasonNumber, let e = detail.episodeNumber {
          String(format: "S%02dE%02d · %@", s, e, detail.title)
        } else {
          detail.title
        }
      let artwork = NativeMediaPlaybackLauncher.proxiedArtworkURL(
        session: session, raw: detail.poster ?? detail.thumb)
      let resolvedSelection = prePlayState.resolvedTrackSelection(
        for: detail.itemId, preferChineseSub: preferChineseSubtitle)
      let hasResume = detail.played != true && (detail.resumePositionMs ?? 0) > 0
      if let err = await NativeMediaPlaybackLauncher.shared.playMediaServerItem(
        session: session,
        itemID: detail.itemId,
        server: resolvedServer,
        title: playTitle,
        artworkURL: artwork,
        queue: queue,
        queueIndex: queueIndex,
        trackSelection: resolvedSelection,
        resumeAutomatically: !startFromBeginning && hasResume,
        startFromBeginning: startFromBeginning
      ) {
        feedbackMessage = (err, true)
      }
      return
    }

    if let targetIndex = nextPlayableEpisodeIndex() {
      await playEpisodeAt(index: targetIndex, startFromBeginning: startFromBeginning)
    }
  }

  /// 从分集列表或剧集主播放按钮起播指定分集：若尚未加载该集媒体源则先补拉并缓存；若存在多版本且未由播前卡或用户确认，先弹出版本选择再起播。
  private func playEpisodeAt(index: Int, startFromBeginning: Bool = false) async {
    guard episodes.indices.contains(index), !isLaunchingPlayback else { return }
    let ep = episodes[index]
    if detail?.kind != .musicAlbum {
      let wasActivePreview = prePlayState.activeOwnerItemID == ep.itemId
      let shouldActivatePreview = detail?.mediaSources.isEmpty ?? true
      if prePlayState.cachedSources(for: ep.itemId) == nil {
        isLaunchingPlayback = true
        let fetched = await fetchEpisodeMediaSources(for: ep)
        isLaunchingPlayback = false
        if !fetched.isEmpty {
          prePlayState.applyEpisodeSources(
            fetched,
            for: ep.itemId,
            activate: shouldActivatePreview,
            preferChineseSub: preferChineseSubtitle
          )
        }
      } else if shouldActivatePreview {
        prePlayState.setPreviewedEpisodeID(ep.itemId)
      }
      if prePlayState.shouldPromptVersionPicker(
        for: ep.itemId, wasAlreadyActivePreview: wasActivePreview),
        let sources = prePlayState.cachedSources(for: ep.itemId)
      {
        pendingEpisodeVersionPicker = PendingEpisodeVersionPicker(
          id: ep.itemId,
          index: index,
          episode: ep,
          sources: sources,
          startFromBeginning: startFromBeginning
        )
        return
      }
    }
    await launchEpisodePlayback(index: index, startFromBeginning: startFromBeginning)
  }

  /// 携带当前分集已选版本/音轨/字幕发起原生播放器起播。
  private func launchEpisodePlayback(index: Int, startFromBeginning: Bool = false) async {
    guard episodes.indices.contains(index) else { return }
    isLaunchingPlayback = true
    defer { isLaunchingPlayback = false }
    let ep = episodes[index]
    let queue = makeEpisodeQueue()
    let title = ep.episodeCode.map { "\($0) · \(ep.title)" } ?? ep.title
    let artwork = NativeMediaPlaybackLauncher.proxiedArtworkURL(
      session: session, raw: ep.thumb ?? ep.poster ?? detail?.poster)
    let resolvedSelection: MediaPlaybackTrackSelection? =
      detail?.kind == .musicAlbum
      ? nil
      : prePlayState.resolvedTrackSelection(
        for: ep.itemId, preferChineseSub: preferChineseSubtitle)
    let hasResume = ep.played != true && (ep.resumePositionMs ?? 0) > 0
    if let err = await NativeMediaPlaybackLauncher.shared.playMediaServerItem(
      session: session,
      itemID: ep.itemId,
      server: ep.server ?? resolvedServer,
      title: title,
      artworkURL: artwork,
      queue: queue,
      queueIndex: index,
      trackSelection: resolvedSelection,
      resumeAutomatically: !startFromBeginning && hasResume,
      startFromBeginning: startFromBeginning
    ) {
      feedbackMessage = (err, true)
    }
  }

  /// 解析当前媒体库条目的已知订阅记录 ID（若已通过订阅探测获取）。
  private func resolvedSubscribeRecordID(
    _ detail: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String)
  ) -> Int? {
    let season = resolveCancelSeason(detail, external: external)
    let key = external.type == "电视剧" ? (season ?? -1) : -1
    return subscribedRecordIDs[key] ?? subscribedRecordIDs[-1]
  }

  /// 打开当前媒体库作品的订阅规则编辑弹窗。
  private func openSubscribeEditor(
    _ detail: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String),
    subscribeID: Int,
    season: Int?
  ) {
    let baseTitle = detail.seriesName ?? detail.title
    let displayTitle =
      if let season, external.type == "电视剧" {
        "\(baseTitle) S\(String(format: "%02d", season))"
      } else {
        baseTitle
      }
    activeEditorTarget = MediaServerSubscribeEditTarget(
      subscribeID: subscribeID,
      title: displayTitle,
      season: external.type == "电视剧" ? season : nil
    )
  }

  /// 打开当前媒体库作品的订阅文件详情弹窗。
  private func openSubscribeFiles(
    _ detail: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String)
  ) {
    let season = resolveCancelSeason(detail, external: external)
    let key = external.type == "电视剧" ? (season ?? -1) : -1
    let knownID = subscribedRecordIDs[key] ?? subscribedRecordIDs[-1]
    let baseTitle = detail.seriesName ?? detail.title
    let displayTitle =
      if let season, external.type == "电视剧" {
        "\(baseTitle) S\(String(format: "%02d", season))"
      } else {
        baseTitle
      }
    activeFilesTarget = NativeSubscribeFilesTarget(
      subscribeID: knownID,
      mediaLookup: NativeSubscribeMediaLookup(
        mediaSource: external.source,
        mediaID: external.mediaID,
        type: external.type,
        season: external.type == "电视剧" ? season : nil,
        title: baseTitle,
        year: detail.yearText
      ),
      fallbackTitle: displayTitle
    )
  }

  private func performUnsubscribe(_ target: MediaServerCancelSubscribeTarget) async {
    guard canSubscribe else { return }
    isSubscribing = true
    defer { isSubscribing = false }
    do {
      var query = [URLQueryItem(name: "media_source", value: target.source)]
      if let season = target.season, target.type == "电视剧" {
        query.append(URLQueryItem(name: "season", value: String(season)))
      }
      let endpoint = try APIEndpoint(
        path: ["subscribe", "media", target.mediaID],
        method: .delete,
        query: query
      )
      try await session.perform(endpoint, requiring: .init(category: .subscribe))
      if let season = target.season {
        subscribedSeasons.remove(season)
        subscribedRecordIDs.removeValue(forKey: season)
        isSubscribed = !subscribedSeasons.isEmpty
      } else {
        subscribedSeasons.removeAll()
        subscribedRecordIDs.removeAll()
        isSubscribed = false
      }
      NativePageDataCache.shared.remove("subscriptions|list", session: session)

      if let detail, let ext = effectiveExternalIdentity,
        let snapshot = await fetchSubscriptionSnapshot(detail, external: ext)
      {
        if let season = target.season {
          var remaining = snapshot.seasons
          remaining.remove(season)
          subscribedSeasons = remaining
          isSubscribed = !remaining.isEmpty
        } else {
          subscribedSeasons.removeAll()
          isSubscribed = false
        }
      }
      feedbackMessage = (
        target.season.map { "已取消第 \($0) 季订阅。" } ?? "已取消订阅。",
        false
      )
    } catch {
      feedbackMessage = ("取消订阅失败，请稍后重试。", true)
    }
  }

  /// 查询当前作品在 MoviePilot 中的订阅与分季状态，附带 `GET /api/v1/subscribe/media/{id}` 跨源投影兜底。
  private func loadSubscriptionStatus(
    _ loaded: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String),
    loadID: UUID
  ) async {
    guard let snapshot = await fetchSubscriptionSnapshot(loaded, external: external),
      isCurrentDetailLoad(loadID)
    else { return }
    isSubscribed = snapshot.subscribed
    subscribedSeasons = snapshot.seasons
  }

  private func fetchSubscriptionSnapshot(
    _ loaded: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String)
  ) async -> (subscribed: Bool, seasons: Set<Int>)? {
    struct StatusQueryItem: Encodable {
      let mediaSource: String
      let mediaID: String
      let mtype: String
      let title: String?
      let year: String?

      private enum CodingKeys: String, CodingKey {
        case mtype, title, year
        case mediaSource = "media_source"
        case mediaID = "media_id"
      }
    }
    struct StatusResponseItem: Decodable, Sendable {
      let subscribed: Bool
      let seasons: [Int: String]

      private enum CodingKeys: String, CodingKey {
        case subscribed, seasons
      }

      init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        subscribed = try container.decodeIfPresent(Bool.self, forKey: .subscribed) ?? false
        let rawSeasons =
          try container.decodeIfPresent([String: String].self, forKey: .seasons) ?? [:]
        var parsed: [Int: String] = [:]
        for (key, value) in rawSeasons {
          if let number = Int(key) { parsed[number] = value }
        }
        seasons = parsed
      }
    }
    struct IdentityProbe: Decodable, Sendable {
      let id: Int?
      let season: Int?
    }

    let queryTitle = loaded.seriesName ?? loaded.title
    let queryYear = loaded.yearText ?? parentSeriesDetail?.yearText
    let payload = [
      StatusQueryItem(
        mediaSource: external.source,
        mediaID: external.mediaID,
        mtype: external.type,
        title: queryTitle,
        year: queryYear
      )
    ]
    var subscribedFlag = false
    var seasonSet: Set<Int> = []
    var statusSucceeded = false
    if let body = try? JSONEncoder().encode(payload),
      let endpoint = try? APIEndpoint(path: ["media", "status"], method: .post, body: body),
      let result = try? await session.request(
        endpoint, as: [StatusResponseItem].self, requiring: .init(category: .library)
      ).value
    {
      statusSucceeded = true
      if let snapshot = result.first {
        subscribedFlag = snapshot.subscribed
        seasonSet = Set(snapshot.seasons.keys)
      }
    }

    // 仅当 `/media/status` 请求失败（如旧版后端不支持）时才回退 `GET /subscribe/media/{id}`；
    // `/media/status` 已明确返回未订阅时不再发起重复请求。
    let isTV = external.type == "电视剧"
    if canSubscribe && !statusSucceeded {
      var probeQuery: [URLQueryItem] = [
        URLQueryItem(name: "media_source", value: external.source),
        URLQueryItem(name: "mtype", value: external.type),
      ]
      if !queryTitle.isEmpty {
        probeQuery.append(URLQueryItem(name: "title", value: queryTitle))
      }
      if let queryYear, !queryYear.isEmpty {
        probeQuery.append(URLQueryItem(name: "year", value: queryYear))
      }
      if let endpoint = try? APIEndpoint(
        path: ["subscribe", "media", external.mediaID], query: probeQuery),
        let probe = try? await session.request(
          endpoint, as: IdentityProbe.self, requiring: .init(category: .subscribe)
        ).value,
        let probeID = probe.id, probeID > 0
      {
        subscribedFlag = true
        if isTV, let s = probe.season {
          seasonSet.insert(s)
          subscribedRecordIDs[s] = probeID
        } else {
          subscribedRecordIDs[-1] = probeID
        }
      }
    }
    return (subscribedFlag, seasonSet)
  }

  /// 切换当前条目的用户收藏状态（写入后端独立收藏表），失败时自动回滚图标状态。
  private func toggleFavorite(_ detail: MediaServerItemDetailDTO) async {
    guard !isUpdatingFavorite, let server = resolvedServer, !server.isEmpty else { return }
    let previous = isFavorited
    let target = !previous
    isFavorited = target
    isUpdatingFavorite = true
    defer { isUpdatingFavorite = false }
    do {
      var payload: [String: Any] = [
        "server": server,
        "item_id": detail.itemId,
        "favorite": target,
        "title": detail.title,
        "item_type": detail.itemType,
      ]
      if let serverType = detail.serverType, !serverType.isEmpty {
        payload["server_type"] = serverType
      }
      if let mediaType = detail.mediaType, !mediaType.isEmpty {
        payload["media_type"] = mediaType
      }
      if let year = detail.yearText, !year.isEmpty {
        payload["year"] = year
      }
      if let link = detail.playUrl, !link.isEmpty {
        payload["link"] = link
      }
      if let useCookies = detail.useCookies {
        payload["use_cookies"] = useCookies
      }
      let body = try JSONSerialization.data(withJSONObject: payload)
      let endpoint = try APIEndpoint(path: ["mediaserver", "favorite"], method: .post, body: body)
      let confirmed = try await session.request(
        endpoint, as: Bool.self, requiring: .init(category: .library)
      ).value
      isFavorited = confirmed
      feedbackMessage = (confirmed ? "已收藏" : "已取消收藏", false)
      NotificationCenter.default.post(name: .moviePilotFavoritesDidChange, object: nil)
    } catch {
      isFavorited = previous
      feedbackMessage = ("收藏操作失败", true)
    }
  }

  /// 服务器确认标记后重新读取当前分集和父级计数，失败时保留原展示。
  private func setPlayed(itemID targetID: String, played: Bool) async {
    guard updatingPlayedItemID == nil, let server = resolvedServer, !server.isEmpty else { return }
    updatingPlayedItemID = targetID
    defer { updatingPlayedItemID = nil }
    do {
      let body = try JSONSerialization.data(withJSONObject: [
        "server": server, "item_id": targetID, "played": played,
      ])
      let endpoint = try APIEndpoint(path: ["mediaserver", "played"], method: .post, body: body)
      let confirmed = try await session.request(
        endpoint, as: Bool.self, requiring: .init(category: .library)
      ).value
      guard confirmed == played else { throw URLError(.badServerResponse) }
      await loadAll()
      feedbackMessage = (played ? "已标记为已播放" : "已取消已播放", false)
      NotificationCenter.default.post(name: .moviePilotWatchStateDidChange, object: nil)
    } catch {
      feedbackMessage = ("修改失败，请检查媒体服务器账号绑定和权限后重试。", true)
    }
  }

  // MARK: - Data Loading

  /// 先展示媒体库详情，外部资料、订阅与推荐随后更新。
  private func loadAll() async {
    let loadID = UUID()
    detailLoadID = loadID
    detailAccountGeneration = session.scope.generation
    loadFailed = false
    fetchedLogo = nil
    parentSeriesDetail = nil
    enrichedIDs = MediaServerEnrichedIDs()
    similarItems = []
    var query = [URLQueryItem(name: "itemid", value: itemID)]
    if let server, !server.isEmpty {
      query.append(URLQueryItem(name: "server", value: server))
    }
    do {
      let endpoint = try APIEndpoint(path: ["mediaserver", "detail"], query: query)
      let loaded = try await session.request(
        endpoint, as: MediaServerItemDetailDTO.self, requiring: .init(category: .library)
      ).value
      guard isCurrentDetailLoad(loadID) else { return }
      detail = loaded
      isLoadingTracks = loaded.kind == .musicAlbum
      if let fav = loaded.favorite {
        isFavorited = fav
      }
      enrichedIDs = MediaServerEnrichedIDs(
        doubanID: Self.cleanExternalID(loaded.doubanId),
        imdbID: Self.cleanExternalID(loaded.imdbId),
        tmdbID: Self.cleanExternalID(loaded.tmdbId),
        tvdbID: Self.cleanExternalID(loaded.tvdbId),
        bangumiID: nil
      )
      multiRatings = displayedRatings(loaded)
      prePlayState.preferCompatibleSDR = preferCompatibleSDR
      prePlayState.applyDetail(
        itemID: loaded.itemId,
        mediaSources: loaded.mediaSources,
        preferChineseSub: preferChineseSubtitle
      )
      async let childrenTask: Void = loadHierarchyChildren(for: loaded, loadID: loadID)

      if loaded.kind == .season || loaded.kind == .episode,
        let seriesID = loaded.seriesId, !seriesID.isEmpty,
        loaded.resolvedExternalIdentity == nil
      {
        var seriesQuery = [URLQueryItem(name: "itemid", value: seriesID)]
        if let srv = loaded.server ?? server, !srv.isEmpty {
          seriesQuery.append(URLQueryItem(name: "server", value: srv))
        }
        if let seriesEP = try? APIEndpoint(path: ["mediaserver", "detail"], query: seriesQuery),
          let loadedSeries = try? await session.request(
            seriesEP, as: MediaServerItemDetailDTO.self, requiring: .init(category: .library)
          ).value, isCurrentDetailLoad(loadID)
        {
          parentSeriesDetail = loadedSeries
          enrichedIDs.merge(from: loadedSeries)
        }
      }

      guard isCurrentDetailLoad(loadID) else { return }
      let resolvedExt =
        loaded.resolvedExternalIdentity ?? parentSeriesDetail?.resolvedExternalIdentity
      // 订阅状态、相似作品与「Logo+外部ID→多源评分」全并发，避免等完所有分支才启动评分解析。
      async let subStatusTask: Void = {
        if let ext = resolvedExt {
          await loadSubscriptionStatus(loaded, external: ext, loadID: loadID)
        }
      }()
      async let similarTask: Void = loadSimilarWorks(
        for: loaded, external: resolvedExt, loadID: loadID)
      async let logoAndRatingsTask: Void = loadLogoAndRatings(
        for: loaded, external: resolvedExt, loadID: loadID)
      _ = await (childrenTask, subStatusTask, similarTask, logoAndRatingsTask)
    } catch is CancellationError {
      return
    } catch {
      if isCurrentDetailLoad(loadID) { loadFailed = true }
    }
  }

  /// 在主演员隔离下串行衔接「Logo+外部ID」与「多源评分」，与其他分支并行且避免二次请求 `/api/v1/media/{id}`。
  private func loadLogoAndRatings(
    for loaded: MediaServerItemDetailDTO,
    external resolvedExt: (source: String, mediaID: String, type: String)?,
    loadID: UUID
  ) async {
    let probeOutcome = await loadLogoAndExternalMetadata(
      for: loaded, external: resolvedExt, loadID: loadID)
    guard isCurrentDetailLoad(loadID) else { return }
    if loaded.kind == .movie || loaded.kind.isTelevisionHierarchy {
      let queryTitle =
        (loaded.kind == .season || loaded.kind == .episode)
        ? (loaded.seriesName ?? parentSeriesDetail?.title ?? loaded.title)
        : loaded.title
      let queryYear = loaded.yearText ?? parentSeriesDetail?.yearText
      let resolvedRatings = await NativeMediaRatingsStore.shared.resolveRatings(
        session: session,
        query: NativeMediaRatingsQuery(
          source: resolvedExt?.source ?? loaded.mediaSource,
          mediaID: resolvedExt?.mediaID ?? loaded.mediaId,
          type: resolvedExt?.type ?? (loaded.kind.isTelevisionHierarchy ? "电视剧" : "电影"),
          title: queryTitle,
          year: queryYear,
          tmdbID: enrichedIDs.tmdbID,
          imdbID: enrichedIDs.imdbID,
          doubanID: enrichedIDs.doubanID,
          bangumiID: enrichedIDs.bangumiID,
          seedVote: probeOutcome.voteAverage ?? loaded.rating,
          criticRating: loaded.criticRating ?? parentSeriesDetail?.criticRating,
          serverRatings: loaded.ratings.isEmpty
            ? (parentSeriesDetail?.ratings ?? []) : loaded.ratings,
          genres: loaded.genres.isEmpty ? (parentSeriesDetail?.genres ?? []) : loaded.genres,
          originalLanguage: fetchedLogo?.originalLanguage,
          alreadyLoadedPrimarySource: probeOutcome.loadedPrimarySource
        )
      )
      if isCurrentDetailLoad(loadID), !resolvedRatings.isEmpty {
        multiRatings = resolvedRatings
      }
    }
  }

  /// 页面离开或新一轮加载开始后，旧结果不能回填详情。
  private func isCurrentDetailLoad(_ loadID: UUID) -> Bool {
    !Task.isCancelled && detailLoadID == loadID
      && detailAccountGeneration == session.scope.generation
  }

  /// 拉取透明标题 Logo 并补齐外部站点编号（豆瓣 / IMDb / TMDB / TVDB / Bangumi）：
  /// 优先命中 `mediaLogoCache` 跳过网络探测；拉取成功后向多源评分回传 `alreadyLoadedPrimarySource` 与主源评分，杜绝二次请求 `/api/v1/media/{id}`。
  private func loadLogoAndExternalMetadata(
    for loaded: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String)?,
    loadID: UUID
  ) async -> (loadedPrimarySource: Bool, voteAverage: Double?) {
    guard isCurrentDetailLoad(loadID) else { return (false, nil) }
    if let direct = loaded.logo?.trimmingCharacters(in: .whitespacesAndNewlines), !direct.isEmpty {
      fetchedLogo = MediaServerLogoCacheEntry(
        url: direct, logoLanguage: loaded.logoLanguage, originalLanguage: nil)
    }
    guard let ext = external else { return (false, nil) }
    let cacheKey =
      "\(session.scope.instanceID.uuidString)|\(ext.source)|\(ext.mediaID)|\(ext.type)"
    if let cached = Self.mediaLogoCache[cacheKey] {
      if let v = cached.doubanID, enrichedIDs.doubanID == nil { enrichedIDs.doubanID = v }
      if let v = cached.imdbID, enrichedIDs.imdbID == nil { enrichedIDs.imdbID = v }
      if let v = cached.tmdbID, enrichedIDs.tmdbID == nil { enrichedIDs.tmdbID = v }
      if let v = cached.tvdbID, enrichedIDs.tvdbID == nil { enrichedIDs.tvdbID = v }
      if let v = cached.bangumiID, enrichedIDs.bangumiID == nil { enrichedIDs.bangumiID = v }
      if fetchedLogo == nil, !cached.url.isEmpty {
        fetchedLogo = cached
      }
      return (true, cached.voteAverage)
    }

    struct ExternalMediaProbe: Decodable, Sendable {
      let logoPath: String?
      let logoLanguage: String?
      let originalLanguage: String?
      let doubanID: String?
      let imdbID: String?
      let tmdbID: String?
      let tvdbID: String?
      let bangumiID: String?
      let voteAverage: Double?

      private enum CodingKeys: String, CodingKey {
        case logoPath = "logo_path"
        case logoLanguage = "logo_language"
        case originalLanguage = "original_language"
        case doubanID = "douban_id"
        case imdbID = "imdb_id"
        case tmdbID = "tmdb_id"
        case tvdbID = "tvdb_id"
        case bangumiID = "bangumi_id"
        case voteAverage = "vote_average"
      }

      init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        logoPath = try? c.decodeIfPresent(String.self, forKey: .logoPath)
        logoLanguage = try? c.decodeIfPresent(String.self, forKey: .logoLanguage)
        originalLanguage = try? c.decodeIfPresent(String.self, forKey: .originalLanguage)
        doubanID = try? c.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .doubanID)?.value
        imdbID = try? c.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .imdbID)?.value
        tmdbID = try? c.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .tmdbID)?.value
        tvdbID = try? c.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .tvdbID)?.value
        bangumiID =
          try? c.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .bangumiID)?.value
        if let v = try? c.decodeIfPresent(Double.self, forKey: .voteAverage) {
          voteAverage = v
        } else if let s = try? c.decodeIfPresent(String.self, forKey: .voteAverage) {
          voteAverage = Double(s)
        } else {
          voteAverage = nil
        }
      }
    }

    guard
      let endpoint = try? APIEndpoint(
        path: ["media", ext.mediaID],
        query: [
          URLQueryItem(name: "media_source", value: ext.source),
          URLQueryItem(name: "type_name", value: ext.type),
        ]),
      let probe = try? await session.request(
        endpoint, as: ExternalMediaProbe.self, requiring: .init(category: .library)
      ).value, isCurrentDetailLoad(loadID)
    else { return (false, nil) }

    let cleanDouban = Self.cleanExternalID(probe.doubanID)
    let cleanImdb = Self.cleanExternalID(probe.imdbID)
    let cleanTmdb = Self.cleanExternalID(probe.tmdbID)
    let cleanTvdb = Self.cleanExternalID(probe.tvdbID)
    let cleanBangumi = Self.cleanExternalID(probe.bangumiID)
    if let v = cleanDouban, enrichedIDs.doubanID == nil { enrichedIDs.doubanID = v }
    if let v = cleanImdb, enrichedIDs.imdbID == nil { enrichedIDs.imdbID = v }
    if let v = cleanTmdb, enrichedIDs.tmdbID == nil { enrichedIDs.tmdbID = v }
    if let v = cleanTvdb, enrichedIDs.tvdbID == nil { enrichedIDs.tvdbID = v }
    if let v = cleanBangumi, enrichedIDs.bangumiID == nil { enrichedIDs.bangumiID = v }

    let resolvedLogoURL =
      NativeMediaDetailPage.resolveArtwork(probe.logoPath, source: ext.source, tmdbSize: "w500")
      ?? ""
    let entry = MediaServerLogoCacheEntry(
      url: resolvedLogoURL,
      logoLanguage: probe.logoLanguage,
      originalLanguage: probe.originalLanguage,
      doubanID: cleanDouban,
      imdbID: cleanImdb,
      tmdbID: cleanTmdb,
      tvdbID: cleanTvdb,
      bangumiID: cleanBangumi,
      voteAverage: probe.voteAverage
    )
    Self.mediaLogoCache[cacheKey] = entry
    if fetchedLogo == nil, !resolvedLogoURL.isEmpty {
      fetchedLogo = entry
    }
    return (true, probe.voteAverage)
  }

  /// 加载类似作品：优先按外部身份请求相似/推荐列表，缺省时按首个类型标签回退同媒体库高分作品。
  private func loadSimilarWorks(
    for loaded: MediaServerItemDetailDTO,
    external: (source: String, mediaID: String, type: String)?,
    loadID: UUID
  ) async {
    guard isCurrentDetailLoad(loadID),
      loaded.kind == .movie || loaded.kind.isTelevisionHierarchy
    else { return }
    if let ext = external {
      var candidateEndpoints: [APIEndpoint] = []
      let normalizedType = ext.type
      switch ext.source.lowercased() {
      case "themoviedb", "tmdb":
        if let sim = try? APIEndpoint(
          path: ["tmdb", "similar", ext.mediaID, normalizedType],
          query: [URLQueryItem(name: "page", value: "1")])
        {
          candidateEndpoints.append(sim)
        }
        if let rec = try? APIEndpoint(
          path: ["tmdb", "recommend", ext.mediaID, normalizedType],
          query: [URLQueryItem(name: "page", value: "1")])
        {
          candidateEndpoints.append(rec)
        }
      case "douban":
        if let rec = try? APIEndpoint(
          path: ["douban", "recommend", ext.mediaID, normalizedType],
          query: [URLQueryItem(name: "page", value: "1")])
        {
          candidateEndpoints.append(rec)
        }
      case "bangumi":
        if let rec = try? APIEndpoint(
          path: ["bangumi", "recommend", ext.mediaID],
          query: [URLQueryItem(name: "page", value: "1")])
        {
          candidateEndpoints.append(rec)
        }
      case "anilist":
        if let rec = try? APIEndpoint(
          path: ["anilist", "recommend", ext.mediaID],
          query: [URLQueryItem(name: "page", value: "1")])
        {
          candidateEndpoints.append(rec)
        }
      default:
        break
      }

      for endpoint in candidateEndpoints {
        guard isCurrentDetailLoad(loadID) else { return }
        if let list = try? await session.request(
          endpoint, as: [MediaSummaryItem].self, requiring: .init(category: .library)
        ).value, isCurrentDetailLoad(loadID), !list.isEmpty {
          let cards: [MediaServerSimilarCardItem] = list.compactMap { item in
            guard let title = item.title, !title.isEmpty else { return nil }
            let resolved = item.resolvedIdentity(fallbackSource: ext.source)
            let poster = NativeMediaDetailPage.resolveArtwork(
              item.posterPath,
              source: resolved?.source ?? item.mediaSource ?? ext.source
            )
            let dest: MediaServerSimilarCardItem.Destination =
              if let resolved {
                .externalMedia(
                  NativeMediaIdentity(
                    source: resolved.source, mediaID: resolved.mediaID, type: resolved.type))
              } else {
                .none
              }
            return MediaServerSimilarCardItem(
              id: resolved.map { "\($0.source)|\($0.mediaID)" } ?? item.id,
              title: title,
              year: item.year,
              rating: item.voteAverage,
              poster: poster,
              destination: dest
            )
          }
          if !cards.isEmpty {
            similarItems = cards
            return
          }
        }
      }
    }

    // 媒体库同流派高分回退
    let genres = loaded.genres.isEmpty ? (parentSeriesDetail?.genres ?? []) : loaded.genres
    guard isCurrentDetailLoad(loadID), let primaryGenre = genres.first,
      let srv = loaded.server ?? server, !srv.isEmpty,
      let browseEP = try? APIEndpoint(
        path: ["mediaserver", "browse"],
        query: [
          URLQueryItem(name: "server", value: srv),
          URLQueryItem(name: "genre", value: primaryGenre),
          URLQueryItem(name: "sort_by", value: "rating"),
          URLQueryItem(name: "sort_order", value: "desc"),
          URLQueryItem(name: "limit", value: "18"),
        ]),
      let page = try? await session.request(
        browseEP, as: MediaServerBrowsePageDTO.self, requiring: .init(category: .library)
      ).value, isCurrentDetailLoad(loadID)
    else { return }

    let excludedIDs: Set<String> = Set([loaded.itemId, loaded.seriesId].compactMap { $0 })
    similarItems = page.items
      .filter { !excludedIDs.contains($0.itemId) }
      .map { child in
        MediaServerSimilarCardItem(
          id: "ms|\(child.id)",
          title: child.title,
          year: child.yearText,
          rating: child.rating,
          poster: child.poster ?? child.thumb ?? child.backdrop,
          destination: .libraryItem(
            server: child.server ?? srv,
            itemID: child.itemId,
            itemType: child.itemType
          )
        )
      }
  }

  /// 拉取单集完整 `mediaSources` 列表，失败时静默返回空数组。
  private func fetchEpisodeMediaSources(
    for episode: MediaServerBrowseItemDTO
  ) async -> [MediaServerSourceDTO] {
    var query = [URLQueryItem(name: "itemid", value: episode.itemId)]
    if let srv = episode.server ?? resolvedServer, !srv.isEmpty {
      query.append(URLQueryItem(name: "server", value: srv))
    }
    guard let epEndpoint = try? APIEndpoint(path: ["mediaserver", "detail"], query: query),
      let epDetail = try? await session.request(
        epEndpoint, as: MediaServerItemDetailDTO.self, requiring: .init(category: .library)
      ).value
    else { return [] }
    return epDetail.mediaSources
  }

  /// 当剧集/分季容器自身无 `mediaSources` 时，静默拉取待播集的完整媒体源列表以驱动播前选择卡与「媒体信息」。
  private func loadSampleEpisodeMediaSourceIfNeeded(
    parentDetail: MediaServerItemDetailDTO,
    episodeList: [MediaServerBrowseItemDTO],
    loadID: UUID
  ) async {
    guard isCurrentDetailLoad(loadID), parentDetail.mediaSources.isEmpty, !episodeList.isEmpty
    else {
      return
    }
    let season = selectedSeasonNumber
    let targetIdx = nextPlayableEpisodeIndex() ?? 0
    guard episodeList.indices.contains(targetIdx) else { return }
    let sampleEp = episodeList[targetIdx]
    // 切换分季或刷新待播集时立即同步预览归属，避免短暂残留上一季的版本信息。
    prePlayState.setPreviewedEpisodeID(sampleEp.itemId)
    let sources = await fetchEpisodeMediaSources(for: sampleEp)
    guard isCurrentDetailLoad(loadID), selectedSeasonNumber == season,
      prePlayState.previewedEpisodeID == sampleEp.itemId, !sources.isEmpty
    else { return }
    prePlayState.applyEpisodeSources(
      sources,
      for: sampleEp.itemId,
      activate: true,
      preferChineseSub: preferChineseSubtitle
    )
  }

  /// 分季、分集和合集使用媒体库原始身份，与外部资料并行。
  private func loadHierarchyChildren(for loaded: MediaServerItemDetailDTO, loadID: UUID) async {
    guard isCurrentDetailLoad(loadID), let srv = loaded.server ?? server, !srv.isEmpty else {
      return
    }
    switch loaded.kind {
    case .series:
      if let endpoint = try? APIEndpoint(
        path: ["mediaserver", "seasons"],
        query: [
          URLQueryItem(name: "itemid", value: loaded.itemId),
          URLQueryItem(name: "server", value: srv),
        ]
      ),
        let seasonList = try? await session.request(
          endpoint, as: [MediaServerBrowseItemDTO].self, requiring: .init(category: .library)
        ).value, isCurrentDetailLoad(loadID)
      {
        seasons = seasonList
        let defaultSeason =
          seasonList.first(where: { ($0.seasonNumber ?? 0) >= 1 }) ?? seasonList.first
        if let defaultSeason {
          selectedSeasonNumber = defaultSeason.seasonNumber
          await loadEpisodesForSeason(seriesID: loaded.itemId, season: defaultSeason)
        }
      }

    case .season:
      let targetSeriesID = loaded.seriesId ?? loaded.parentId ?? loaded.itemId
      var query = [
        URLQueryItem(name: "itemid", value: targetSeriesID),
        URLQueryItem(name: "server", value: srv),
        URLQueryItem(name: "season_id", value: loaded.itemId),
      ]
      if let seasonNum = loaded.seasonNumber {
        query.append(URLQueryItem(name: "season", value: String(seasonNum)))
      }
      if let endpoint = try? APIEndpoint(path: ["mediaserver", "season-episodes"], query: query),
        let epList = try? await session.request(
          endpoint, as: [MediaServerBrowseItemDTO].self, requiring: .init(category: .library)
        ).value, isCurrentDetailLoad(loadID)
      {
        episodes = epList
        await loadSampleEpisodeMediaSourceIfNeeded(
          parentDetail: loaded, episodeList: epList, loadID: loadID)
      }

    case .episode:
      guard let seriesID = loaded.seriesId, !seriesID.isEmpty else { return }
      var query = [
        URLQueryItem(name: "itemid", value: seriesID),
        URLQueryItem(name: "server", value: srv),
      ]
      if let seasonID = loaded.seasonId, !seasonID.isEmpty {
        query.append(URLQueryItem(name: "season_id", value: seasonID))
      } else if let seasonNum = loaded.seasonNumber {
        query.append(URLQueryItem(name: "season", value: String(seasonNum)))
      }
      if let endpoint = try? APIEndpoint(path: ["mediaserver", "season-episodes"], query: query),
        let epList = try? await session.request(
          endpoint, as: [MediaServerBrowseItemDTO].self, requiring: .init(category: .library)
        ).value, isCurrentDetailLoad(loadID)
      {
        episodes = epList
        await loadSampleEpisodeMediaSourceIfNeeded(
          parentDetail: loaded, episodeList: epList, loadID: loadID)
      }

    case .musicAlbum:
      await loadMusicAlbumTracks(for: loaded, server: srv, loadID: loadID)

    case .boxSet:
      if let endpoint = try? APIEndpoint(
        path: ["mediaserver", "browse"],
        query: [
          URLQueryItem(name: "server", value: srv),
          URLQueryItem(name: "parent_id", value: loaded.itemId),
          URLQueryItem(name: "limit", value: "100"),
        ]
      ),
        let page = try? await session.request(
          endpoint, as: MediaServerBrowsePageDTO.self, requiring: .init(category: .library)
        ).value, isCurrentDetailLoad(loadID)
      {
        collectionItems = page.items
      }

    default:
      break
    }
  }

  /// 读取音乐专辑下的全部曲目：本地库与 Emby/Jellyfin 按 `parent_id` 分页浏览 `Audio` 子项（对齐 Web），Navidrome 走 `/mediaserver/season-episodes` 并在浏览为空时自动兜底。
  private func loadMusicAlbumTracks(
    for album: MediaServerItemDetailDTO,
    server srv: String,
    loadID: UUID
  ) async {
    defer {
      if isCurrentDetailLoad(loadID) {
        isLoadingTracks = false
      }
    }
    if MediaServerAlbumTrackLoader.prefersSeasonEpisodesEndpoint(serverType: album.serverType) {
      if let endpoint = try? APIEndpoint(
        path: ["mediaserver", "season-episodes"],
        query: [
          URLQueryItem(name: "itemid", value: album.itemId),
          URLQueryItem(name: "server", value: srv),
        ]
      ),
        let tracks = try? await session.request(
          endpoint, as: [MediaServerBrowseItemDTO].self, requiring: .init(category: .library)
        ).value, isCurrentDetailLoad(loadID)
      {
        episodes = MediaServerAlbumTrackLoader.filterAndSortTracks(tracks)
      }
      return
    }

    var collected: [MediaServerBrowseItemDTO] = []
    var startIndex = 0
    for _ in 0..<20 {
      guard isCurrentDetailLoad(loadID) else { return }
      let query = MediaServerAlbumTrackLoader.browseQueryItems(
        server: srv, albumID: album.itemId, startIndex: startIndex, limit: 100
      )
      guard let endpoint = try? APIEndpoint(path: ["mediaserver", "browse"], query: query),
        let page = try? await session.request(
          endpoint, as: MediaServerBrowsePageDTO.self, requiring: .init(category: .library)
        ).value, isCurrentDetailLoad(loadID)
      else { break }
      collected.append(contentsOf: page.items)
      guard page.hasMore, page.nextStartIndex > startIndex else { break }
      startIndex = page.nextStartIndex
    }

    var resolved = MediaServerAlbumTrackLoader.filterAndSortTracks(collected)
    if resolved.isEmpty, isCurrentDetailLoad(loadID),
      let fallbackEP = try? APIEndpoint(
        path: ["mediaserver", "season-episodes"],
        query: [
          URLQueryItem(name: "itemid", value: album.itemId),
          URLQueryItem(name: "server", value: srv),
        ]
      ),
      let fallbackTracks = try? await session.request(
        fallbackEP, as: [MediaServerBrowseItemDTO].self, requiring: .init(category: .library)
      ).value, isCurrentDetailLoad(loadID)
    {
      resolved = MediaServerAlbumTrackLoader.filterAndSortTracks(fallbackTracks)
    }
    if isCurrentDetailLoad(loadID) {
      episodes = resolved
    }
  }

  /// 载入所选分季，旧详情或已切换的分季不能覆盖当前分集。
  private func loadEpisodesForSeason(seriesID: String, season: MediaServerBrowseItemDTO) async {
    let loadID = detailLoadID
    guard let srv = resolvedServer, !srv.isEmpty else { return }
    var query = [
      URLQueryItem(name: "itemid", value: seriesID),
      URLQueryItem(name: "server", value: srv),
      URLQueryItem(name: "season_id", value: season.itemId),
    ]
    if let seasonNum = season.seasonNumber {
      query.append(URLQueryItem(name: "season", value: String(seasonNum)))
    }
    if let endpoint = try? APIEndpoint(path: ["mediaserver", "season-episodes"], query: query),
      let epList = try? await session.request(
        endpoint, as: [MediaServerBrowseItemDTO].self, requiring: .init(category: .library)
      ).value, isCurrentDetailLoad(loadID), selectedSeasonNumber == season.seasonNumber
    {
      episodes = epList
      if let detail {
        await loadSampleEpisodeMediaSourceIfNeeded(
          parentDetail: detail, episodeList: epList, loadID: loadID)
      }
    }
  }
}

/// 媒体库详情页聚合的多来源外部编号。
private struct MediaServerEnrichedIDs: Sendable {
  var doubanID: String?
  var imdbID: String?
  var tmdbID: String?
  var tvdbID: String?
  var bangumiID: String?

  mutating func merge(from other: MediaServerItemDetailDTO) {
    if doubanID == nil, let v = other.doubanId, !v.isEmpty, v != "0" { doubanID = v }
    if imdbID == nil, let v = other.imdbId, !v.isEmpty, v != "0" { imdbID = v }
    if tmdbID == nil, let v = other.tmdbId, !v.isEmpty, v != "0" { tmdbID = v }
    if tvdbID == nil, let v = other.tvdbId, !v.isEmpty, v != "0" { tvdbID = v }
  }
}

/// 媒体库详情页「类似作品」卡片数据。
private struct MediaServerSimilarCardItem: Identifiable, Sendable {
  enum Destination: Sendable {
    case externalMedia(NativeMediaIdentity)
    case libraryItem(server: String?, itemID: String, itemType: String)
    case none
  }

  let id: String
  let title: String
  let year: String?
  let rating: Double?
  let poster: String?
  let destination: Destination
}

/// 媒体库详情页「链接」胶囊项。
private struct MediaServerExternalLinkChip: Identifiable, Sendable {
  let id: String
  let title: String
  let url: URL
}

/// 待确认取消订阅的目标参数。
private struct MediaServerCancelSubscribeTarget: Identifiable {
  let id = UUID()
  let source: String
  let mediaID: String
  let type: String
  let season: Int?
  let message: String
}

/// 媒体库详情页直达订阅规则编辑器的目标载体。
private struct MediaServerSubscribeEditTarget: Identifiable {
  let subscribeID: Int
  let title: String
  var season: Int? = nil
  var id: Int { subscribeID }
}

private struct MediaServerDetailScrollOffsetKey: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct MediaServerDetailScrollClipping: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 17, *) {
      content.scrollClipDisabled()
    } else {
      content
    }
  }
}

/// iOS 18+ 原生滚动偏移观察器（用于详情页 Hero 视差、模糊与标题渐显）。
private struct MediaServerDetailScrollObservation: ViewModifier {
  @Binding var offset: CGFloat

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 18, *) {
      content.onScrollGeometryChange(for: CGFloat.self) { geometry in
        let raw = -(geometry.contentOffset.y + geometry.contentInsets.top)
        let clamped = max(min(raw, 240), -720)
        return (clamped * 2).rounded() / 2
      } action: { _, value in
        if abs(offset - value) >= 0.5 { offset = value }
      }
    } else {
      content.onPreferenceChange(MediaServerDetailScrollOffsetKey.self) { raw in
        let clamped = max(min(raw, 240), -720)
        if abs(offset - clamped) >= 0.5 { offset = clamped }
      }
    }
  }
}

private struct MediaServerDetailLegacyScrollProbe: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 18, *) {
      content
    } else {
      content.background(alignment: .top) {
        GeometryReader { proxy in
          Color.clear.preference(
            key: MediaServerDetailScrollOffsetKey.self,
            value: proxy.frame(in: .named("native-mediaserver-detail-scroll")).minY
          )
        }
        .frame(height: 0)
      }
    }
  }
}

/// 媒体服务器详情页专属占位骨架布局：按 `fallbackItemType` 1:1 匹配电影/剧集/季/集/合集/音乐专辑的头图信息区、双行或紧凑单行操作栏、播前轨道选择器、16:9 横版分集剧照、简介、演职员、类似作品、外部链接、媒体流信息与元数据面板。
@MainActor
struct NativeMediaServerDetailSkeletonView: View {
  let heroHeight: CGFloat
  let viewportWidth: CGFloat
  let horizontalMargin: CGFloat
  let isWide: Bool
  let isCompactLandscape: Bool
  let fallbackTitle: String?
  let fallbackItemType: String?
  let canSubscribe: Bool
  let canSearchResources: Bool

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private var kind: MediaServerItemKind {
    let parsed = MediaServerItemKind(rawItemType: fallbackItemType)
    if case .other(let raw) = parsed, raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return .movie
    }
    return parsed
  }

  var body: some View {
    let isLight = colorScheme == .light
    let supportsExternalActions =
      (kind == .movie || kind.isTelevisionHierarchy) && (canSubscribe || canSearchResources)

    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .center, spacing: isCompactLandscape ? 5 : 10) {
        Spacer(minLength: isCompactLandscape ? 44 : 0)

        if kind.isMusic {
          let coverSize: CGFloat = isCompactLandscape ? 96 : (isWide ? 196 : 168)
          NativeSkeletonBlock(width: coverSize, height: coverSize, cornerRadius: 20)
            .padding(.bottom, isCompactLandscape ? 2 : 6)
        }

        if let fallbackTitle,
          !fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          NativeHeroPosterTitleView(
            title: fallbackTitle,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
            isWide: isWide,
            isCompactLandscape: isCompactLandscape,
            textAlignment: .center,
            color: isLight ? Color.primary : Color.white
          )
        } else {
          NativeSkeletonBlock(
            width: isCompactLandscape ? 180 : 220,
            height: isCompactLandscape ? 32 : 46,
            cornerRadius: 10
          )
        }

        NativeSkeletonBlock(width: 44, height: 16, cornerRadius: 4)
        NativeSkeletonBlock(width: 224, height: 13, cornerRadius: 5)
        NativeSkeletonBlock(width: 132, height: 12, cornerRadius: 5)
      }
      .padding(.horizontal, horizontalMargin)
      .padding(.bottom, isCompactLandscape ? 8 : 16)
      .frame(maxWidth: 1020, minHeight: heroHeight, alignment: .bottom)
      .frame(maxWidth: .infinity)

      VStack(alignment: .leading, spacing: isCompactLandscape ? 16 : 22) {
        if kind == .season || kind == .episode {
          HStack(spacing: 8) {
            NativeSkeletonBlock(width: 96, height: 28, cornerRadius: 14)
            if kind == .episode {
              NativeSkeletonBlock(width: 8, height: 12, cornerRadius: 4)
              NativeSkeletonBlock(width: 78, height: 28, cornerRadius: 14)
            }
          }
        }

        VStack(spacing: isCompactLandscape ? 8 : 10) {
          NativeSkeletonBlock(height: isCompactLandscape ? 44 : 50, cornerRadius: 25)
            .frame(maxWidth: 460)
          HStack(spacing: 22) {
            NativeSkeletonBlock(width: 28, height: 28, cornerRadius: 14)
            NativeSkeletonBlock(width: 28, height: 28, cornerRadius: 14)
            if supportsExternalActions {
              if canSubscribe {
                NativeSkeletonBlock(width: 28, height: 28, cornerRadius: 14)
              }
              if canSearchResources {
                NativeSkeletonBlock(width: 28, height: 28, cornerRadius: 14)
              }
            }
          }
        }
        .frame(maxWidth: .infinity)

        if kind.isDirectlyPlayable {
          prePlaySelectorSkeleton
        }

        middleKindSection

        VStack(alignment: .leading, spacing: 8) {
          NativeSkeletonBlock(width: 76, height: 16, cornerRadius: 5)
          NativeSkeletonBlock(height: 13, cornerRadius: 5)
          NativeSkeletonBlock(height: 13, cornerRadius: 5)
          NativeSkeletonBlock(width: 210, height: 13, cornerRadius: 5)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)

        if kind != .audio {
          castSectionSkeleton
        }

        if kind == .movie || kind == .series {
          similarWorksSkeleton
        }

        externalLinksSkeleton

        if kind != .boxSet && kind != .folder {
          mediaStreamsSkeleton
        }

        metadataCardSkeleton
      }
      .frame(maxWidth: 1020, alignment: .leading)
      .padding(.horizontal, horizontalMargin)
      .padding(.top, 8)
      .padding(.bottom, 40)
      .frame(maxWidth: .infinity)
    }
    .nativeSkeletonShimmer()
  }

  private var prePlaySelectorSkeleton: some View {
    let rowLabels = kind == .audio ? ["音频", "音轨"] : ["视频", "音轨", "字幕"]
    return CinematicPanel(padding: 0) {
      VStack(spacing: 0) {
        ForEach(Array(rowLabels.enumerated()), id: \.offset) { idx, label in
          if idx > 0 {
            Divider().overlay(.primary.opacity(0.10)).padding(.leading, 16)
          }
          HStack(spacing: 12) {
            Text(label)
              .font(.subheadline.weight(.medium))
              .foregroundStyle(.primary.opacity(0.76))
            Spacer(minLength: 12)
            NativeSkeletonBlock(width: idx == 0 ? 156 : 112, height: 14, cornerRadius: 5)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 13)
        }
      }
    }
  }

  @ViewBuilder
  private var middleKindSection: some View {
    switch kind {
    case .series:
      seasonsStripSkeleton
      landscapeEpisodesSkeleton
    case .season:
      landscapeEpisodesSkeleton
    case .episode:
      adjacentEpisodesSkeleton
    case .boxSet:
      let cols = NativeDeviceLayout.posterGridCount(
        for: min(max(viewportWidth, 320), 1020),
        isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
      )
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("合集内容")
            .font(.title3.weight(.bold))
          Spacer()
          NativeSkeletonBlock(width: 48, height: 12, cornerRadius: 5)
        }
        NativePosterGridSkeletonView(
          columns: cols,
          count: cols * 2,
          cornerRadius: 12
        )
      }
    case .musicAlbum:
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("曲目列表")
            .font(.title3.weight(.bold))
          Spacer()
          NativeSkeletonBlock(width: 48, height: 12, cornerRadius: 5)
        }
        NativeCardListSkeletonView(count: 6, style: .trackList)
      }
    default:
      EmptyView()
    }
  }

  private var seasonsStripSkeleton: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("分季")
          .font(.title3.weight(.bold))
        Spacer()
        NativeSkeletonBlock(width: 48, height: 12, cornerRadius: 5)
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 12) {
          ForEach(0..<4, id: \.self) { _ in
            VStack(alignment: .leading, spacing: 6) {
              NativeSkeletonBlock(width: 112, height: 168, cornerRadius: 12)
              NativeSkeletonBlock(width: 72, height: 12, cornerRadius: 5)
              NativeSkeletonBlock(width: 38, height: 10, cornerRadius: 4)
            }
            .frame(width: 112, alignment: .leading)
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  private var landscapeEpisodesSkeleton: some View {
    let cardWidth: CGFloat = isWide ? 252 : 224
    let thumbHeight: CGFloat = isWide ? 142 : 126
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("剧集列表")
          .font(.title3.weight(.bold))
        Spacer()
        NativeSkeletonBlock(width: 58, height: 22, cornerRadius: 11)
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 12) {
          ForEach(0..<4, id: \.self) { _ in
            VStack(alignment: .leading, spacing: 7) {
              NativeSkeletonBlock(width: cardWidth, height: thumbHeight, cornerRadius: 13)
              NativeSkeletonBlock(width: cardWidth * 0.64, height: 14, cornerRadius: 5)
              NativeSkeletonBlock(width: cardWidth * 0.90, height: 11, cornerRadius: 4)
              NativeSkeletonBlock(width: cardWidth * 0.70, height: 11, cornerRadius: 4)
            }
            .frame(width: cardWidth, alignment: .leading)
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  private var adjacentEpisodesSkeleton: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("本季更多剧集")
        .font(.headline)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 10) {
          ForEach(0..<5, id: \.self) { _ in
            VStack(alignment: .leading, spacing: 5) {
              NativeSkeletonBlock(width: 146, height: 82, cornerRadius: 10)
              NativeSkeletonBlock(width: 110, height: 12, cornerRadius: 5)
            }
            .frame(width: 146, alignment: .leading)
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  private var castSectionSkeleton: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("演职员")
        .font(.title3.weight(.bold))
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 14) {
          ForEach(0..<8, id: \.self) { _ in
            VStack(spacing: 6) {
              NativeSkeletonBlock(width: 68, height: 68, cornerRadius: 34)
              NativeSkeletonBlock(width: 54, height: 11, cornerRadius: 5)
              NativeSkeletonBlock(width: 40, height: 10, cornerRadius: 4)
            }
            .frame(width: 76)
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  private var similarWorksSkeleton: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("类似作品")
        .font(.title3.weight(.bold))
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 12) {
          ForEach(0..<7, id: \.self) { _ in
            VStack(alignment: .leading, spacing: 6) {
              NativeSkeletonBlock(width: 114, height: 171, cornerRadius: 13)
              NativeSkeletonBlock(width: 84, height: 12, cornerRadius: 5)
              NativeSkeletonBlock(width: 42, height: 10, cornerRadius: 4)
            }
            .frame(width: 114, alignment: .leading)
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  private var externalLinksSkeleton: some View {
    let widths: [CGFloat] = [74, 78, 108, 82]
    return VStack(alignment: .leading, spacing: 12) {
      Text("链接")
        .font(.title3.weight(.bold))
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          ForEach(Array(widths.enumerated()), id: \.offset) { _, width in
            NativeSkeletonBlock(width: width, height: 35, cornerRadius: 17.5)
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  private var mediaStreamsSkeleton: some View {
    let cards: [(symbol: String, title: String)] = [
      ("video", "视频"),
      ("speaker.wave.2", "音频"),
      ("captions.bubble", "字幕"),
    ]
    let isLight = colorScheme == .light
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    return VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Text("媒体信息")
          .font(.title3.weight(.bold))
        Spacer()
        NativeSkeletonBlock(width: 84, height: 12, cornerRadius: 5)
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 12) {
          ForEach(Array(cards.enumerated()), id: \.offset) { _, item in
            VStack(alignment: .leading, spacing: 10) {
              HStack(spacing: 8) {
                Image(systemName: item.symbol)
                  .font(.subheadline.weight(.medium))
                  .foregroundStyle(.primary.opacity(0.75))
                Text(item.title)
                  .font(.callout.weight(.semibold))
                  .foregroundStyle(.primary)
                Spacer(minLength: 0)
              }
              .padding(.bottom, 2)

              VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<4, id: \.self) { row in
                  HStack(spacing: 10) {
                    NativeSkeletonBlock(width: 44, height: 12, cornerRadius: 4)
                    NativeSkeletonBlock(width: row == 0 ? 128 : 96, height: 12, cornerRadius: 4)
                  }
                }
              }
            }
            .padding(16)
            .frame(width: 248, alignment: .topLeading)
            .background {
              shape
                .fill(isLight ? Color.black.opacity(0.035) : Color.white.opacity(0.045))
                .overlay {
                  shape.strokeBorder(
                    isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.14),
                    lineWidth: 0.8
                  )
                }
            }
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  private var metadataCardSkeleton: some View {
    CinematicPanel(padding: 0) {
      VStack(spacing: 0) {
        ForEach(0..<4, id: \.self) { idx in
          if idx > 0 {
            Divider().overlay(.primary.opacity(0.10)).padding(.leading, 16)
          }
          HStack(spacing: 12) {
            NativeSkeletonBlock(width: 68, height: 14, cornerRadius: 5)
            Spacer(minLength: 12)
            NativeSkeletonBlock(width: idx == 0 ? 132 : 96, height: 14, cornerRadius: 5)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 11)
        }
      }
    }
  }
}
