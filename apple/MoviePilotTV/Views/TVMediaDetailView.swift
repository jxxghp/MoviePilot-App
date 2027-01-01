import MoviePilotCore
import SwiftUI

/// TV 统一媒体详情页（对标 iOS 媒体库三层详情架构并面向遥控器精简）：
/// - 剧集（Series）：全幅 Hero + 分季海报横栏（点击下钻至每季详情页）+ 快捷选集 + 演职人员 + 你可能喜欢 + 媒体规格；
/// - 单季（Season）：层级面包屑返回剧集 + 本季 Hero + 本季全部剧集（点击直接起播并载入整季队列）+ 演职人员 + 媒体规格 + 你可能喜欢；
/// - 单集（Episode）：面包屑返回剧集/季 + 单集播放 + 同季其它集数 + 演职人员 + 媒体规格 + 你可能喜欢；
/// - 合集（BoxSet）：合集内影片海报墙；
/// - 电影 / 发现作品：全幅 Hero + 播放/订阅 + 演职人员 + 你可能喜欢 + 媒体规格。
struct TVMediaDetailView: View {
  let card: TVMediaCard
  var canPopBack: Bool = false
  var onPopBack: (() -> Void)? = nil
  let onPlayItem: (TVPlaybackRequest) -> Void
  let onOpenDetail: (TVMediaCard) -> Void

  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var msDetail: MediaServerItemDetailDTO?
  @State private var parentSeriesDetail: MediaServerItemDetailDTO?
  @State private var libraryMatch: TVMediaCard?
  @State private var discoverDetail: TVDiscoverDetailDTO?
  @State private var seasons: [MediaServerBrowseItemDTO] = []
  @State private var episodes: [MediaServerBrowseItemDTO] = []
  @State private var collectionItems: [TVMediaCard] = []
  @State private var similarItems: [TVMediaCard] = []
  @State private var sampleMediaSources: [MediaServerSourceDTO] = []
  @State private var selectedSourceIndex: Int?
  @AppStorage("nativeV2.playback.preferCompatibleSDR") private var preferCompatibleSDR = false
  @State private var focusedArtworkBackdrop: String?

  /// 区分详情页首屏的播放、订阅和导航焦点。
  @State private var isFavorited = false
  @State private var isPlayed = false
  @State private var isSubscribed = false
  @State private var subscribeRecordID: Int?
  @State private var confirmCancelSubscribe = false
  @State private var isMutating = false
  /// 首要操作优先定位已入库作品，未入库时定位订阅。
  private enum HeroFocus: Hashable {
    case primary
    case secondary
  }

  @State private var toastMessage: String?
  @State private var toastIsError = false
  @FocusState private var heroFocus: HeroFocus?

  // MARK: - Derived Identity & Presentation

  private var resolvedKind: MediaServerItemKind {
    if let msDetail { return msDetail.kind }
    let raw = (card.itemType ?? "").lowercased()
    if raw == "season" || raw == "季" { return .season }
    if raw == "episode" || raw == "单集" { return .episode }
    if raw == "boxset" || raw == "合集" { return .boxSet }
    if raw.contains("series") || raw.contains("tv") || raw.contains("电视") || raw.contains("剧") {
      return .series
    }
    return .movie
  }

  private var resolvedServer: String? {
    if let s = msDetail?.server, !s.isEmpty { return s }
    if case .mediaServer(let srv, _) = card.source { return srv }
    return nil
  }

  private var isMediaServerEntry: Bool {
    if case .mediaServer = card.source { return true }
    return false
  }

  private var isTVHierarchy: Bool {
    resolvedKind == .series || resolvedKind == .season || resolvedKind == .episode
  }

  private var titleText: String {
    if let d = msDetail {
      if d.kind == .season, let sName = d.seriesName ?? parentSeriesDetail?.title, !sName.isEmpty,
        !d.title.contains(sName)
      {
        return "\(sName) · \(d.title)"
      }
      return d.title
    }
    if resolvedKind == .season, let sName = card.seriesName, !sName.isEmpty,
      !card.title.contains(sName)
    {
      return "\(sName) · \(card.title)"
    }
    return discoverDetail?.title ?? card.title
  }

  private var overviewText: String {
    let candidates: [String?] = [
      msDetail?.overview,
      parentSeriesDetail?.overview,
      discoverDetail?.overview,
      card.overview,
    ]
    for text in candidates {
      if let clean = text?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty {
        return clean
      }
    }
    return "暂无剧情简介。"
  }

  private var backdropRaw: String? {
    focusedArtworkBackdrop
      ?? (resolvedKind == .episode ? msDetail?.thumb : nil)
      ?? msDetail?.backdrop
      ?? parentSeriesDetail?.backdrop
      ?? msDetail?.poster
      ?? parentSeriesDetail?.poster
      ?? discoverDetail?.backdropPath
      ?? discoverDetail?.posterPath
      ?? card.backdropURL
      ?? card.posterURL
  }

  private var ratingValue: Double? {
    msDetail?.rating ?? parentSeriesDetail?.rating ?? discoverDetail?.voteAverage ?? card.rating
  }

  private var effectiveGenres: [String] {
    if let g = msDetail?.genres, !g.isEmpty { return g }
    if let g = parentSeriesDetail?.genres, !g.isEmpty { return g }
    return discoverDetail?.genres?.compactMap(\.name) ?? []
  }

  private var effectivePeople: [MediaServerPersonDTO] {
    if let p = msDetail?.people, !p.isEmpty { return p }
    return parentSeriesDetail?.people ?? []
  }

  private var effectiveMediaSources: [MediaServerSourceDTO] {
    if let s = msDetail?.mediaSources, !s.isEmpty { return s }
    return sampleMediaSources
  }

  private var activeMediaSource: MediaServerSourceDTO? {
    let sources = effectiveMediaSources
    guard !sources.isEmpty else { return nil }
    if let selectedSourceIndex, sources.indices.contains(selectedSourceIndex) {
      return sources[selectedSourceIndex]
    }
    if preferCompatibleSDR, let compatible = PlaybackEdition.compatibleSource(from: sources) {
      return compatible
    }
    return sources.first
  }

  /// 详情页可能展示第一集的规格，跨集只能用画质匹配，不能直接沿用版本 ID。
  private var playbackEdition: PlaybackEdition? {
    guard let source = activeMediaSource, let detail = msDetail else { return nil }
    if detail.mediaSources.isEmpty, let sample = episodes.first {
      return PlaybackEdition(
        itemID: sample.itemId, server: sample.server ?? resolvedServer, source: source)
    }
    return PlaybackEdition(itemID: detail.itemId, server: resolvedServer, source: source)
  }

  private var nextUpEpisodeIndex: Int {
    if let idx = episodes.firstIndex(where: {
      ($0.playedPercentage ?? 0) > 1 && ($0.played != true)
    }) {
      return idx
    }
    if let idx = episodes.firstIndex(where: { $0.played != true }) {
      return idx
    }
    return 0
  }

  private var primaryPlayTitle: String {
    switch resolvedKind {
    case .series, .season:
      guard episodes.indices.contains(nextUpEpisodeIndex) else { return "立即播放" }
      let ep = episodes[nextUpEpisodeIndex]
      if let pct = ep.playedPercentage, pct > 1, ep.played != true {
        return ep.episodeNumber.map { "继续播放 第 \($0) 集" } ?? "继续播放"
      }
      if let num = ep.episodeNumber {
        return "播放第 \(num) 集"
      }
      return "立即播放"
    case .episode:
      if let pct = msDetail?.playedPercentage, pct > 1, msDetail?.played != true {
        return "继续播放"
      }
      return "立即播放"
    default:
      if let pct = msDetail?.playedPercentage, pct > 1, msDetail?.played != true {
        return "继续播放"
      }
      return "立即播放"
    }
  }

  // MARK: - Body

  var body: some View {
    ZStack {
      // 全屏 1920×1080 沉浸式动态背景，自然羽化进底部画布，彻底无裁切缝
      TVCinematicBackdrop(
        imageURL: backdropRaw,
        blurRadius: 0,
        dimAmount: 0.18,
        bottomFeatherStart: 0.34
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 34) {
          heroStage

          // 合集（BoxSet）内含影片海报墙
          if resolvedKind == .boxSet && !collectionItems.isEmpty {
            posterShelfSection(
              title: "合集影片",
              trailing: "共 \(TVFormatters.count(collectionItems.count)) 部",
              cards: collectionItems
            )
          }

          // 剧集（Series）：先展示「分季」2:3 竖版海报横栏（点击每季进入单季详情页查看本季全集）
          if resolvedKind == .series && !seasons.isEmpty {
            seasonsShelfSection
          }

          // 单季（Season）：展示本季全部剧集（清晰 3 列网格，方便大屏遥控器浏览与直达播放）
          if resolvedKind == .season && !episodes.isEmpty {
            seasonEpisodesGridSection
          }

          // 剧集快捷选集 / 单集同季其它集数横栏
          if (resolvedKind == .series || resolvedKind == .episode) && !episodes.isEmpty {
            quickEpisodesRailSection
          }

          // 演职人员
          if !effectivePeople.isEmpty {
            castSection(effectivePeople)
          }

          // 你可能喜欢（类似作品关联推荐）
          if !similarItems.isEmpty {
            posterShelfSection(
              title: "你可能喜欢",
              trailing: "\(TVFormatters.count(similarItems.count)) 部推荐",
              cards: similarItems
            )
          }

          // 精简媒体规格条（分辨率 / 编码 / 码率 / 容器 / 体积）
          if isMediaServerEntry, let source = activeMediaSource {
            techSpecsSection(source)
          }
        }
        .padding(.bottom, 100)
      }
      .ignoresSafeArea(edges: .top)
    }
    .onExitCommand {
      handleBackNavigation()
    }
    .alert("取消订阅确认", isPresented: $confirmCancelSubscribe) {
      Button("确认取消订阅", role: .destructive) {
        Task { await performCancelSubscribe() }
      }
      Button("保留", role: .cancel) {}
    } message: {
      Text("确定取消订阅《\(titleText)》吗？")
    }
    .overlay(alignment: .bottom) {
      if let toastMessage {
        TVToastBanner(message: toastMessage, isError: toastIsError)
          .padding(.bottom, 48)
      }
    }
    .defaultFocus($heroFocus, .primary)
    .task(id: [card.id, session.activeAccount?.id.uuidString ?? ""]) {
      await loadDetail()
    }
  }

  // MARK: - Hero & 3-Level Breadcrumb

  private var heroStage: some View {
    VStack(alignment: .leading, spacing: 20) {
      // 顶部返回 + 剧集/季层级面包屑 + 来源指示
      HStack(spacing: 14) {
        Button {
          handleBackNavigation()
        } label: {
          Label("返回", systemImage: "chevron.left")
        }
        .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))

        // 单季或单集页展示返回父级剧集的 Liquid Glass 面包屑
        if resolvedKind == .season || resolvedKind == .episode,
          let seriesID = msDetail?.seriesId, !seriesID.isEmpty
        {
          let seriesTitle =
            msDetail?.seriesName ?? parentSeriesDetail?.title ?? card.seriesName ?? "返回剧集"
          Button {
            openParentSeries(seriesID: seriesID, title: seriesTitle)
          } label: {
            Label(seriesTitle, systemImage: "tv")
          }
          .buttonStyle(
            TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 11))

          if resolvedKind == .episode,
            let seasonID = msDetail?.seasonId, !seasonID.isEmpty
          {
            let sTitle =
              msDetail?.seasonName
              ?? msDetail?.seasonNumber.map { $0 == 0 ? "特别篇" : "第 \($0) 季" }
              ?? "所属季"
            Button {
              openParentSeason(seasonID: seasonID, title: sTitle)
            } label: {
              Label(sTitle, systemImage: "rectangle.stack")
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 11))
          }
        }

        Spacer()

        HStack(spacing: 8) {
          Circle()
            .fill(isMediaServerEntry || isSubscribed ? Color(hex: 0x75E6A3) : Color(hex: 0x75C7FF))
            .frame(width: 8, height: 8)
          Text(
            isMediaServerEntry
              ? (resolvedServer.map(TVMediaAPI.displayServer) ?? "媒体库")
              : (isSubscribed ? "已订阅" : "未入库 · 可订阅")
          )
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.88))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.22, shadowOpacity: 0.24)
      }
      .padding(.top, 64)

      Spacer(minLength: 28)

      // 单行克制元数据（自动防悬空分隔符）
      heroMetadataRow

      if resolvedKind == .episode,
        let rawSeries = msDetail?.seriesName ?? parentSeriesDetail?.title ?? card.seriesName
      {
        let cleanSeries = rawSeries.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanSeries.isEmpty && !titleText.contains(cleanSeries) {
          let seasonLabel: String? = {
            if let named = msDetail?.seasonName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !named.isEmpty, named != cleanSeries
            {
              return named
            }
            return msDetail?.seasonNumber.map { $0 == 0 ? "特别篇" : "第 \($0) 季" }
          }()
          let eyebrow = seasonLabel.map { "\(cleanSeries) · \($0)" } ?? cleanSeries
          Label(eyebrow, systemImage: "tv")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.9))
            .lineLimit(1)
            .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
        }
      }

      Text(titleText)
        .font(.system(size: 52, weight: .bold))
        .foregroundStyle(.white)
        .lineLimit(2)
        .shadow(color: .black.opacity(0.45), radius: 16, y: 6)

      Text(overviewText)
        .font(.system(size: 20))
        .foregroundStyle(Color.white.opacity(0.82))
        .lineSpacing(4)
        .lineLimit(2)
        .frame(maxWidth: 880, alignment: .leading)

      // 影院操作栏
      HStack(spacing: 16) {
        if isMediaServerEntry && resolvedKind != .boxSet
          && ((!isTVHierarchy) || resolvedKind == .episode || !episodes.isEmpty)
        {
          Button {
            launchPrimaryPlayback()
          } label: {
            Label(primaryPlayTitle, systemImage: "play.fill")
          }
          .buttonStyle(
            TVPillButtonStyle(variant: .primary, horizontalPadding: 34, verticalPadding: 15)
          )
          .focused($heroFocus, equals: .primary)
        }

        if !isMediaServerEntry, let libraryMatch {
          Button {
            onOpenDetail(libraryMatch)
          } label: {
            Label("打开媒体库", systemImage: "play.rectangle.fill")
          }
          .buttonStyle(
            TVPillButtonStyle(variant: .primary, horizontalPadding: 34, verticalPadding: 15)
          )
          .focused($heroFocus, equals: .primary)
        }

        if effectiveMediaSources.count > 1 {
          Button {
            let index = effectiveMediaSources.firstIndex { $0.id == activeMediaSource?.id } ?? 0
            selectedSourceIndex = (index + 1) % effectiveMediaSources.count
            showToast("已切换版本：\(activeMediaSource?.name ?? "默认版本")")
          } label: {
            Text("版本 · \(activeMediaSource?.name ?? "切换")")
          }
          .buttonStyle(
            TVPillButtonStyle(variant: .glass, horizontalPadding: 26, verticalPadding: 15))
        }

        if resolvedKind != .boxSet {
          if isSubscribed {
            Button {
              confirmCancelSubscribe = true
            } label: {
              Label("取消订阅", systemImage: "bookmark.slash")
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .destructive, horizontalPadding: 26, verticalPadding: 15)
            )
            .focused(
              $heroFocus, equals: isMediaServerEntry || libraryMatch != nil ? .secondary : .primary
            )
            .disabled(isMutating)
          } else {
            Button {
              Task { await performAddSubscribe() }
            } label: {
              Label(resolvedKind == .season ? "订阅本季" : "添加订阅", systemImage: "plus")
            }
            .buttonStyle(
              TVPillButtonStyle(
                variant: isMediaServerEntry || libraryMatch != nil ? .glass : .primary,
                horizontalPadding: 28,
                verticalPadding: 15
              )
            )
            .focused(
              $heroFocus, equals: isMediaServerEntry || libraryMatch != nil ? .secondary : .primary
            )
            .disabled(isMutating)
          }
        }

        if isMediaServerEntry {
          Button {
            Task { await toggleFavorite() }
          } label: {
            Image(systemName: isFavorited ? "heart.fill" : "heart")
              .foregroundStyle(isFavorited ? Color(hex: 0xF58FBD) : .primary)
          }
          .buttonStyle(
            TVPillButtonStyle(
              variant: isFavorited ? .selected : .glass,
              horizontalPadding: 20,
              verticalPadding: 15
            )
          )

          if resolvedKind != .boxSet {
            Button {
              Task { await togglePlayed() }
            } label: {
              Label(
                isPlayed ? "已看" : "标为已看",
                systemImage: isPlayed ? "checkmark.circle.fill" : "checkmark.circle"
              )
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 24, verticalPadding: 15))
          }
        }
      }
      .padding(.top, 10)
    }
    .padding(.horizontal, 84)
    .padding(.bottom, 12)
    .frame(minHeight: 450, alignment: .bottomLeading)
  }

  private var heroMetadataRow: some View {
    let score = TVFormatters.rating(ratingValue)
    let year =
      msDetail?.yearText ?? parentSeriesDetail?.yearText ?? discoverDetail?.year?.value ?? card.year
    let genreLine = effectiveGenres.prefix(3).joined(separator: " / ")
    let countOrRuntime: String? = {
      if resolvedKind == .series, !seasons.isEmpty {
        return "共 \(seasons.count) 季"
      }
      if resolvedKind == .season, !episodes.isEmpty {
        return "共 \(episodes.count) 集"
      }
      return msDetail?.formattedDuration
        ?? discoverDetail?.runtime.flatMap { $0 > 0 ? "\($0) 分钟" : nil }
    }()
    let container = activeMediaSource?.container?.uppercased()

    var plainParts: [String] = []
    if let year, !year.isEmpty { plainParts.append(year) }
    if !genreLine.isEmpty { plainParts.append(genreLine) }
    if let countOrRuntime, !countOrRuntime.isEmpty { plainParts.append(countOrRuntime) }
    if let container, !container.isEmpty { plainParts.append(container) }

    return HStack(spacing: 14) {
      if let score {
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

      ForEach(Array(plainParts.enumerated()), id: \.offset) { idx, part in
        if score != nil || idx > 0 { metaDivider }
        Text(part)
      }

      if isMediaServerEntry && resolvedKind != .boxSet {
        if score != nil || !plainParts.isEmpty { metaDivider }
        Text(isPlayed ? "已观看" : "未观看")
          .foregroundStyle(isPlayed ? Color(hex: 0x8CF0B4) : Color.white.opacity(0.65))
      }
    }
    .font(.system(size: 19, weight: .medium))
    .foregroundStyle(Color.white.opacity(0.78))
  }

  private var metaDivider: some View {
    Text("·")
      .foregroundStyle(Color.white.opacity(0.36))
  }

  // MARK: - Series → Seasons Shelf (2:3 Poster Cards, Tap Opens Season Detail)

  private var seasonsShelfSection: some View {
    VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(
        title: "分季",
        trailingText: "共 \(TVFormatters.count(seasons.count)) 季 · 点击查看本季全集"
      )
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 28) {
          ForEach(seasons, id: \.itemId) { season in
            let seasonCard = makeSeasonCard(season)
            let badge: (String, TVBadgeTone)? = {
              if let unplayed = season.unplayedCount, unplayed > 0 {
                return ("未看 \(unplayed)", .info)
              }
              if season.played == true {
                return ("已看完", .success)
              }
              return nil
            }()
            TVPosterCardView(
              card: seasonCard,
              width: 236,
              badgeOverride: badge,
              onFocusChanged: { focused in
                if focused {
                  focusedArtworkBackdrop = season.backdrop ?? msDetail?.backdrop ?? season.poster
                }
              }
            ) {
              onOpenDetail(seasonCard)
            }
          }
        }
        .padding(.horizontal, 84)
        .padding(.vertical, 22)
      }
    }
  }

  // MARK: - Season Detail → Full Episodes Grid (3-Column 16:9 Cinema Stills)

  private var seasonEpisodesGridSection: some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 30, alignment: .top), count: 3)
    return VStack(alignment: .leading, spacing: 22) {
      TVSectionHeader(
        title: "全部剧集",
        trailingText: "共 \(TVFormatters.count(episodes.count)) 集"
      )
      LazyVGrid(columns: columns, spacing: 38) {
        ForEach(Array(episodes.enumerated()), id: \.element.itemId) { idx, ep in
          TVWideCardView(
            title: ep.episodeNumber.map { "E\(String(format: "%02d", $0)) · \(ep.title)" }
              ?? ep.title,
            subtitle: ep.overview,
            imageURL: ep.thumb ?? ep.backdrop ?? ep.poster ?? backdropRaw,
            badgeText: ep.played == true
              ? "已看" : ep.playedPercentage.flatMap { $0 > 1 ? "看到 \(Int($0.rounded()))%" : nil },
            progressPercent: ep.playedPercentage,
            width: 556,
            fallbackIcon: "play.rectangle",
            onFocusChanged: { focused in
              if focused {
                focusedArtworkBackdrop = ep.backdrop ?? ep.thumb ?? ep.poster
              }
            }
          ) {
            playEpisode(at: idx)
          }
        }
      }
      .padding(.horizontal, 84)
    }
  }

  // MARK: - Series Quick-Play Episodes / Episode Adjacent Strip

  private var quickEpisodesRailSection: some View {
    let sectionTitle: String = {
      if resolvedKind == .episode { return "同季剧集" }
      if let firstSeason = seasons.first(where: { ($0.seasonNumber ?? 0) >= 1 }) ?? seasons.first {
        return "\(firstSeason.title) · 快捷选集"
      }
      return "剧集列表"
    }()

    return VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(
        title: sectionTitle,
        trailingText: "\(TVFormatters.count(episodes.count)) 集"
      )
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 28) {
          ForEach(Array(episodes.enumerated()), id: \.element.itemId) { idx, ep in
            TVWideCardView(
              title: ep.episodeNumber.map { "E\(String(format: "%02d", $0)) · \(ep.title)" }
                ?? ep.title,
              subtitle: ep.overview,
              imageURL: ep.thumb ?? ep.backdrop ?? ep.poster ?? backdropRaw,
              badgeText: ep.played == true ? "已看" : nil,
              progressPercent: ep.playedPercentage,
              width: 396,
              fallbackIcon: "play.rectangle",
              onFocusChanged: { focused in
                if focused {
                  focusedArtworkBackdrop = ep.backdrop ?? ep.thumb ?? ep.poster
                }
              }
            ) {
              playEpisode(at: idx)
            }
          }
        }
        .padding(.horizontal, 84)
        .padding(.vertical, 20)
      }
    }
  }

  // MARK: - Generic Poster Shelf (Similar Works / Collection Movies)

  /// 复用媒体卡片显示类似作品或合集内容。
  private func posterShelfSection(title: String, trailing: String?, cards: [TVMediaCard])
    -> some View
  {
    VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(title: title, trailingText: trailing)
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 28) {
          ForEach(cards) { item in
            TVPosterCardView(
              card: item,
              width: 236,
              onFocusChanged: { focused in
                if focused {
                  focusedArtworkBackdrop = item.backdropURL ?? item.posterURL
                }
              }
            ) {
              onOpenDetail(item)
            }
          }
        }
        .padding(.horizontal, 84)
        .padding(.vertical, 22)
      }
    }
  }

  // MARK: - Cast & Tech Specs

  /// 呈现当前作品的演职人员。
  private func castSection(_ actors: [MediaServerPersonDTO]) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(title: "演职人员")
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 28) {
          ForEach(actors.prefix(12), id: \.name) { person in
            TVCastPersonCard(
              person: person,
              authToken: session.activeToken,
              instanceOrigin: session.activeOrigin
            )
          }
        }
        .padding(.horizontal, 84)
        .padding(.vertical, 22)
      }
    }
  }

  /// 以当前版本展示媒体规格。
  private func techSpecsSection(_ source: MediaServerSourceDTO) -> some View {
    var items: [(String, String)] = []
    if let videoStream = source.streams.first(where: { $0.type.lowercased() == "video" }) {
      let res = [
        videoStream.width.flatMap { w in videoStream.height.map { "\(w)×\($0)" } },
        videoStream.codec?.uppercased(),
      ].compactMap { $0 }.joined(separator: " ")
      if !res.isEmpty { items.append(("视频", res)) }
    }
    let audioCount = source.streams.filter { $0.type.lowercased() == "audio" }.count
    if audioCount > 0 {
      items.append(("音轨", "\(audioCount) 路"))
    }
    let subCount = source.streams.filter { $0.type.lowercased() == "subtitle" }.count
    if subCount > 0 {
      items.append(("字幕", "\(subCount) 路"))
    }
    if let br = source.bitrate, br > 0 {
      items.append(("码率", String(format: "%.1f Mbps", Double(br) / 1_000_000.0)))
    }
    if let container = source.container?.uppercased(), !container.isEmpty {
      items.append(("容器", container))
    }
    if let size = source.size, size > 0 {
      items.append(("体积", String(format: "%.1f GB", Double(size) / 1_073_741_824.0)))
    }
    if items.isEmpty {
      items.append(("版本", source.name ?? "默认"))
    }

    return VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(title: "媒体规格")
      HStack(spacing: 0) {
        ForEach(Array(items.prefix(6).enumerated()), id: \.offset) { idx, spec in
          if idx > 0 {
            Rectangle()
              .fill(Color.white.opacity(0.12))
              .frame(width: 1, height: 42)
          }
          VStack(alignment: .leading, spacing: 5) {
            Text(spec.0)
              .font(.system(size: 16, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.68))
            Text(spec.1)
              .font(.system(size: 20, weight: .semibold, design: .monospaced))
              .foregroundStyle(.white)
              .lineLimit(1)
          }
          .padding(.horizontal, 28)
          .padding(.vertical, 20)
        }
      }
      .tvLiquidGlass(cornerRadius: 22, tintOpacity: 0.06, rimOpacity: 0.18, shadowOpacity: 0.24)
      .padding(.horizontal, 84)
    }
  }

  // MARK: - Navigation & Playback Helpers

  /// 优先返回上层详情，否则退出当前页面。
  private func handleBackNavigation() {
    if let onPopBack {
      onPopBack()
    } else {
      dismiss()
    }
  }

  /// 保留父剧与所属服务器生成分季导航卡片。
  private func makeSeasonCard(_ season: MediaServerBrowseItemDTO) -> TVMediaCard {
    let srv = season.server ?? resolvedServer
    let seriesTitle = msDetail?.title ?? card.title
    let countSub = season.childCount.flatMap { $0 > 0 ? "共 \($0) 集" : nil }
    return TVMediaCard(
      id: "ms:\(srv ?? ""):\(season.itemId)",
      title: season.title,
      subtitle: countSub,
      overview: season.overview ?? msDetail?.overview,
      year: season.yearText ?? msDetail?.yearText ?? card.year,
      rating: season.rating ?? msDetail?.rating,
      posterURL: season.poster ?? msDetail?.poster ?? card.posterURL,
      backdropURL: season.backdrop ?? msDetail?.backdrop ?? season.poster ?? card.backdropURL,
      itemType: "Season",
      progressPercent: season.playedPercentage,
      isPlayed: season.played ?? false,
      isFavorite: season.favorite ?? false,
      isInLibrary: true,
      source: .mediaServer(server: srv, itemID: season.itemId),
      tmdbID: msDetail?.tmdbId.flatMap(Int.init) ?? card.tmdbID,
      seasonNumber: season.seasonNumber,
      episodeNumber: nil,
      seriesName: seriesTitle
    )
  }

  /// 通过剧集标识返回整剧详情。
  private func openParentSeries(seriesID: String, title: String) {
    let srv = resolvedServer
    let parentCard = TVMediaCard(
      id: "ms:\(srv ?? ""):\(seriesID)",
      title: title,
      subtitle: nil,
      overview: parentSeriesDetail?.overview,
      year: parentSeriesDetail?.yearText ?? card.year,
      rating: parentSeriesDetail?.rating ?? card.rating,
      posterURL: parentSeriesDetail?.poster ?? card.posterURL,
      backdropURL: parentSeriesDetail?.backdrop ?? card.backdropURL,
      itemType: "Series",
      progressPercent: nil,
      isPlayed: parentSeriesDetail?.played ?? false,
      isFavorite: parentSeriesDetail?.favorite ?? false,
      isInLibrary: true,
      source: .mediaServer(server: srv, itemID: seriesID),
      tmdbID: parentSeriesDetail?.tmdbId.flatMap(Int.init) ?? card.tmdbID,
      seasonNumber: nil,
      episodeNumber: nil,
      seriesName: title
    )
    onOpenDetail(parentCard)
  }

  /// 从单集返回所属分季。
  private func openParentSeason(seasonID: String, title: String) {
    let srv = resolvedServer
    let seasonCard = TVMediaCard(
      id: "ms:\(srv ?? ""):\(seasonID)",
      title: title,
      subtitle: nil,
      overview: nil,
      year: msDetail?.yearText ?? card.year,
      rating: msDetail?.rating ?? card.rating,
      posterURL: msDetail?.poster ?? card.posterURL,
      backdropURL: msDetail?.backdrop ?? card.backdropURL,
      itemType: "Season",
      progressPercent: nil,
      isPlayed: false,
      isFavorite: false,
      isInLibrary: true,
      source: .mediaServer(server: srv, itemID: seasonID),
      tmdbID: card.tmdbID,
      seasonNumber: msDetail?.seasonNumber ?? card.seasonNumber,
      episodeNumber: nil,
      seriesName: msDetail?.seriesName ?? card.seriesName
    )
    onOpenDetail(seasonCard)
  }

  /// 选集使用该集断点，并将播放页选版传给会话解析器。
  private func playEpisode(at idx: Int) {
    guard episodes.indices.contains(idx) else { return }
    let ep = episodes[idx]
    let showName =
      msDetail?.seriesName ?? parentSeriesDetail?.title ?? msDetail?.title ?? card.title
    let queue = episodes.map { e in
      TVPlaybackQueueItem(
        id: e.itemId,
        itemID: e.itemId,
        server: e.server ?? resolvedServer,
        title: "\(showName) · \(e.title)",
        subtitle: e.episodeNumber.map { "第 \($0) 集" },
        artworkURL: e.thumb ?? e.poster ?? backdropRaw,
        startPositionMs: e.resumePositionMs ?? 0
      )
    }
    onPlayItem(
      TVPlaybackRequest(
        itemID: ep.itemId,
        server: ep.server ?? resolvedServer,
        title: "\(showName) · \(ep.title)",
        subtitle: ep.episodeNumber.map { "第 \($0) 集" },
        artworkURL: ep.thumb ?? ep.poster ?? backdropRaw,
        queue: queue,
        currentIndex: idx,
        startPositionMs: ep.resumePositionMs ?? 0,
        edition: playbackEdition
      )
    )
  }

  /// 主播放按钮和直接选集共用选版逻辑。
  private func launchPrimaryPlayback() {
    if resolvedKind == .series || resolvedKind == .season, !episodes.isEmpty {
      playEpisode(at: nextUpEpisodeIndex)
      return
    }
    guard case .mediaServer(let srv, let id) = card.source else { return }
    onPlayItem(
      TVPlaybackRequest(
        itemID: id,
        server: msDetail?.server ?? srv,
        title: titleText,
        subtitle: msDetail?.episodeNumber.map { "第 \($0) 集" },
        artworkURL: backdropRaw,
        queue: [
          TVPlaybackQueueItem(
            id: card.id,
            itemID: id,
            server: msDetail?.server ?? srv,
            title: titleText,
            subtitle: msDetail?.episodeNumber.map { "第 \($0) 集" },
            artworkURL: backdropRaw
          )
        ],
        currentIndex: 0,
        startPositionMs: msDetail?.resumePositionMs ?? 0,
        edition: playbackEdition
      )
    )
  }

  // MARK: - Data Loading (Aligned with iOS NativeMediaServerDetailPage)

  /// 区分发现和媒体库入口，按当前账号解析可访问条目与订阅状态。
  private func loadDetail() async {
    guard !Task.isCancelled else { return }
    msDetail = nil
    parentSeriesDetail = nil
    libraryMatch = nil
    discoverDetail = nil
    seasons = []
    episodes = []
    collectionItems = []
    similarItems = []
    sampleMediaSources = []
    selectedSourceIndex = nil
    focusedArtworkBackdrop = nil
    isFavorited = card.isFavorite
    isPlayed = card.isPlayed
    isSubscribed = false
    subscribeRecordID = nil
    guard let api = TVMediaAPI.current() else { return }

    switch card.source {
    case .mediaServer(let srv, let itemID):
      guard let detail = try? await api.fetchMediaServerDetail(server: srv, itemID: itemID),
        !Task.isCancelled
      else { return }
      msDetail = detail
      isFavorited = detail.favorite ?? card.isFavorite
      isPlayed = detail.played ?? card.isPlayed
      let activeServer = detail.server ?? srv
      async let children: Void = loadLibraryChildren(for: detail, server: activeServer, api: api)
      async let metadata: Void = loadLibraryMetadata(for: detail, server: activeServer, api: api)
      _ = await (children, metadata)

    case .discover(let mediaSource, let mediaID, let mediaType):
      let loaded = try? await api.fetchDiscoverDetail(
        mediaSource: mediaSource, mediaID: mediaID, mediaType: mediaType)
      guard !Task.isCancelled else { return }
      discoverDetail = loaded
      async let statusTask = try? await api.checkSubscribeStatus(
        mediaSource: mediaSource, mediaID: mediaID, mediaType: mediaType)
      async let similarTask = api.fetchSimilarWorks(
        externalSource: mediaSource,
        externalID: mediaID,
        mediaType: mediaType,
        server: nil,
        primaryGenre: nil
      )
      let status = await statusTask
      guard !Task.isCancelled else { return }
      libraryMatch = status?.libraryCard(for: card)
      isSubscribed = status?.subscribed ?? false
      subscribeRecordID = status?.subscribeID
      let related = await similarTask
      if !Task.isCancelled { similarItems = related }
    }
  }

  /// 用媒体库身份加载季集或合集，播放入口随可播放分集更新。
  private func loadLibraryChildren(
    for d: MediaServerItemDetailDTO, server activeSrv: String?, api: TVMediaAPI
  ) async {
    let itemID = d.itemId
    switch d.kind {
    case .series:
      let loadedSeasons = (try? await api.fetchSeasons(server: activeSrv, itemID: itemID)) ?? []
      guard !Task.isCancelled else { return }
      seasons = loadedSeasons
      if let defaultSeason =
        loadedSeasons.first(where: { ($0.seasonNumber ?? 0) >= 1 }) ?? loadedSeasons.first
      {
        let loadedEps =
          (try? await api.fetchSeasonEpisodes(
            server: activeSrv,
            seriesID: itemID,
            seasonID: defaultSeason.itemId,
            seasonNumber: defaultSeason.seasonNumber
          )) ?? []
        guard !Task.isCancelled else { return }
        episodes = loadedEps
        await loadSampleMediaSourcesIfNeeded(for: d, episodes: loadedEps, api: api)
      }

    case .season:
      let targetSeriesID = d.seriesId ?? d.parentId ?? itemID
      let loadedEps =
        (try? await api.fetchSeasonEpisodes(
          server: activeSrv,
          seriesID: targetSeriesID,
          seasonID: d.itemId,
          seasonNumber: d.seasonNumber
        )) ?? []
      guard !Task.isCancelled else { return }
      episodes = loadedEps
      await loadSampleMediaSourcesIfNeeded(for: d, episodes: loadedEps, api: api)

    case .episode:
      if let seriesID = d.seriesId, !seriesID.isEmpty {
        let loadedEps =
          (try? await api.fetchSeasonEpisodes(
            server: activeSrv,
            seriesID: seriesID,
            seasonID: d.seasonId,
            seasonNumber: d.seasonNumber
          )) ?? []
        guard !Task.isCancelled else { return }
        episodes = loadedEps
      }

    case .musicAlbum:
      if let activeSrv, !activeSrv.isEmpty,
        let loadedTracks = try? await api.fetchAlbumTracks(
          server: activeSrv, albumID: d.itemId, serverType: d.serverType
        ), !Task.isCancelled
      {
        episodes = loadedTracks
      }

    case .boxSet:
      if let activeSrv, !activeSrv.isEmpty,
        let res = try? await api.browseMediaServer(
          server: activeSrv,
          parentID: d.itemId,
          sort: .premiereDate,
          order: "asc",
          limit: 40
        ), !Task.isCancelled
      {
        collectionItems = res.items
      }

    default:
      break
    }
  }

  /// 补齐父剧集、订阅状态和推荐，子层级与播放操作可独立显示。
  private func loadLibraryMetadata(
    for d: MediaServerItemDetailDTO, server activeSrv: String?, api: TVMediaAPI
  ) async {
    // 单季/单集向上补齐父剧集信息（评分、流派、演职员、外部 TMDB/豆瓣 ID）
    if d.kind == .season || d.kind == .episode,
      let seriesID = d.seriesId, !seriesID.isEmpty, seriesID != d.itemId
    {
      let parent = try? await api.fetchMediaServerDetail(server: activeSrv, itemID: seriesID)
      guard !Task.isCancelled else { return }
      parentSeriesDetail = parent
    }

    // 并发查询订阅状态 + 你可能喜欢（类似作品）
    let ext = d.resolvedExternalIdentity ?? parentSeriesDetail?.resolvedExternalIdentity
    let fallbackSource = ext?.source ?? (card.tmdbID != nil ? "themoviedb" : nil)
    let fallbackID = ext?.mediaID ?? card.tmdbID.map(String.init)
    let fallbackType = ext?.type ?? (isTVHierarchy ? "电视剧" : "电影")

    async let subTask: TVMediaStatusDTO? = {
      guard let src = fallbackSource, let mid = fallbackID else { return nil }
      return try? await api.checkSubscribeStatus(
        mediaSource: src, mediaID: mid, mediaType: fallbackType)
    }()

    let excludeIDs = Set([d.itemId, d.seriesId].compactMap { $0 })
    async let similarTask: [TVMediaCard] = {
      guard d.kind != .boxSet else { return [] }
      return await api.fetchSimilarWorks(
        externalSource: fallbackSource,
        externalID: fallbackID,
        mediaType: fallbackType,
        server: activeSrv,
        primaryGenre: effectiveGenres.first,
        excludeItemIDs: excludeIDs
      )
    }()

    let subStatus = await subTask
    guard !Task.isCancelled else { return }
    isSubscribed = subStatus?.subscribed ?? false
    subscribeRecordID = subStatus?.subscribeID
    let loadedSimilar = await similarTask
    if !Task.isCancelled { similarItems = loadedSimilar }
  }

  /// 从可播放分集读取整季选版参考。
  private func loadSampleMediaSourcesIfNeeded(
    for detail: MediaServerItemDetailDTO,
    episodes: [MediaServerBrowseItemDTO],
    api: TVMediaAPI
  ) async {
    guard detail.mediaSources.isEmpty, let sample = episodes.first else { return }
    if let epDetail = try? await api.fetchMediaServerDetail(
      server: sample.server ?? detail.server, itemID: sample.itemId), !Task.isCancelled
    {
      sampleMediaSources = epDetail.mediaSources
    }
  }

  // MARK: - Mutations

  /// 向当前来源写入收藏，成功后通知其它页面。
  private func toggleFavorite() async {
    guard let api = TVMediaAPI.current(),
      case .mediaServer(let srv, let id) = card.source,
      let server = msDetail?.server ?? srv
    else { return }
    let next = !isFavorited
    do {
      _ = try await api.setFavorite(server: server, itemID: id, favorite: next, title: titleText)
      isFavorited = next
      NotificationCenter.default.post(name: .moviePilotFavoritesDidChange, object: nil)
      showToast(next ? "已加入收藏" : "已取消收藏")
    } catch {
      showToast("操作失败：\(error.localizedDescription)", isError: true)
    }
  }

  /// 按条目和来源更新已看状态。
  private func togglePlayed() async {
    guard let api = TVMediaAPI.current(),
      case .mediaServer(let srv, let id) = card.source,
      let server = msDetail?.server ?? srv
    else { return }
    let next = !isPlayed
    do {
      _ = try await api.setPlayed(server: server, itemID: id, played: next)
      isPlayed = next
      showToast(next ? "已标记为已观看" : "已标记为未观看")
    } catch {
      showToast("操作失败：\(error.localizedDescription)", isError: true)
    }
  }

  /// 保留作品原始元数据身份发起订阅。
  private func performAddSubscribe() async {
    guard let api = TVMediaAPI.current() else { return }
    isMutating = true
    defer { isMutating = false }
    let ext = msDetail?.resolvedExternalIdentity ?? parentSeriesDetail?.resolvedExternalIdentity
    var mSource = ext?.source
    var mID = ext?.mediaID
    if case .discover(let s, let id, _) = card.source {
      mSource = s
      mID = id
    }
    let baseTitle =
      (resolvedKind == .season || resolvedKind == .episode)
      ? (msDetail?.seriesName ?? parentSeriesDetail?.title ?? card.seriesName ?? titleText)
      : titleText
    do {
      let createdID = try await api.addSubscription(
        name: baseTitle,
        mediaType: isTVHierarchy ? "电视剧" : "电影",
        year: msDetail?.yearText ?? parentSeriesDetail?.yearText ?? discoverDetail?.year?.value
          ?? card.year,
        season: msDetail?.seasonNumber ?? card.seasonNumber ?? (isTVHierarchy ? 1 : nil),
        tmdbID: Int(msDetail?.tmdbId ?? parentSeriesDetail?.tmdbId ?? "") ?? discoverDetail?.tmdbID
          ?? card.tmdbID,
        doubanID: msDetail?.doubanId ?? parentSeriesDetail?.doubanId ?? discoverDetail?.doubanID,
        mediaSource: mSource,
        mediaID: mID
      )
      isSubscribed = true
      subscribeRecordID = createdID
      showToast("已添加《\(baseTitle)》订阅")
    } catch {
      showToast("添加订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

  /// 按当前订阅记录取消订阅。
  private func performCancelSubscribe() async {
    guard let api = TVMediaAPI.current() else { return }
    isMutating = true
    defer { isMutating = false }
    let baseTitle =
      (resolvedKind == .season || resolvedKind == .episode)
      ? (msDetail?.seriesName ?? parentSeriesDetail?.title ?? card.seriesName ?? titleText)
      : titleText
    do {
      if let id = subscribeRecordID {
        try await api.cancelSubscription(id: id)
      } else {
        let list = try await api.fetchSubscriptions()
        if let matched = list.first(where: {
          (card.tmdbID != nil && $0.tmdbID == card.tmdbID) || $0.name == baseTitle
        }) {
          try await api.cancelSubscription(id: matched.id)
        }
      }
      isSubscribed = false
      subscribeRecordID = nil
      showToast("已取消《\(baseTitle)》订阅")
    } catch {
      showToast("取消订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

  /// 显示有时限的操作结果提示。
  private func showToast(_ text: String, isError: Bool = false) {
    toastIsError = isError
    withAnimation { toastMessage = text }
    Task {
      try? await Task.sleep(for: .seconds(2.0))
      withAnimation {
        if toastMessage == text { toastMessage = nil }
      }
    }
  }
}

/// 可遥控器聚焦的演职人员卡片：确保演职人员横栏支持 D-pad 浏览并在聚焦时提供光学缩放高亮。
/// 适配电视焦点导航的演职员卡片。
private struct TVCastPersonCard: View {
  let person: MediaServerPersonDTO
  let authToken: String?
  let instanceOrigin: WebOrigin?
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(spacing: 12) {
      TVRemoteImage(
        url: TVMediaAPI.imageURL(raw: person.image, maxWidth: 240),
        authToken: authToken,
        instanceOrigin: instanceOrigin,
        fallbackIcon: "person.fill"
      )
      .frame(width: 122, height: 122)
      .clipShape(Circle())
      .overlay {
        Circle()
          .strokeBorder(
            isFocused ? Color.white.opacity(0.95) : Color.white.opacity(0.16),
            lineWidth: isFocused ? 3.0 : 0.75
          )
      }
      .shadow(
        color: Color.black.opacity(isFocused ? 0.62 : 0.40),
        radius: isFocused ? 22 : 14,
        y: isFocused ? 10 : 6
      )

      VStack(spacing: 4) {
        Text(person.name)
          .font(.system(size: 18, weight: isFocused ? .bold : .semibold))
          .foregroundStyle(isFocused ? .white : Color.white.opacity(0.92))
          .lineLimit(1)
        if let role = person.role, !role.isEmpty {
          Text(role)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(isFocused ? Color.white.opacity(0.86) : Color.white.opacity(0.70))
            .lineLimit(1)
        }
      }
    }
    .frame(width: 148)
    .padding(.vertical, 8)
    .scaleEffect(isFocused ? 1.08 : 1.0)
    .animation(.spring(response: 0.24, dampingFraction: 0.80), value: isFocused)
    .focusable(true)
    .focused($isFocused)
  }
}
