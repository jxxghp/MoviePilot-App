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
  var onPlayMusic: (([TVMusicTrack], Int) -> Void)? = nil
  let onOpenDetail: (TVMediaCard) -> Void

  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var msDetail: MediaServerItemDetailDTO?
  @State private var partDetail: MediaServerItemDetailDTO?
  @State private var parentSeriesDetail: MediaServerItemDetailDTO?
  @State private var libraryMatch: TVMediaCard?
  @State private var discoverDetail: TVDiscoverDetailDTO?
  @State private var seasons: [MediaServerBrowseItemDTO] = []
  @State private var episodes: [MediaServerBrowseItemDTO] = []
  @State private var collectionItems: [TVMediaCard] = []
  @State private var similarItems: [TVMediaCard] = []
  @State private var sampleMediaSources: [MediaServerSourceDTO] = []
  @State private var selectedSourceIndex: Int?
  /// 使用稳定非空标识封装被点击的演职员，避免无服务端 ID 时重复展示弹窗失效。
  private struct SelectedCastTarget: Identifiable {
    let person: MediaServerPersonDTO
    var id: String { person.stableID }
  }

  @State private var selectedCastTarget: SelectedCastTarget?
  @AppStorage("nativeV2.playback.preferCompatibleSDR") private var preferCompatibleSDR = false
  @State private var focusedArtworkBackdrop: String?

  /// 区分详情页首屏的播放、订阅和导航焦点。
  @State private var isFavorited = false
  @State private var isPlayed = false
  @State private var isSubscribed = false
  @State private var subscribeRecordID: Int?
  @State private var confirmCancelSubscribe = false
  @State private var isReadingOverview = false
  @State private var isMutating = false
  /// 首要操作优先定位已入库作品，未入库时定位订阅。
  private enum HeroFocus: Hashable {
    case primary
    case secondary
    case overview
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
    if raw == "musicalbum" || raw == "album" || raw == "音乐专辑" { return .musicAlbum }
    if raw == "audio" || raw == "track" || raw == "song" || raw == "音乐" { return .audio }
    if raw.contains("series") || raw.contains("tv") || raw.contains("电视") || raw.contains("剧") {
      return .series
    }
    return .movie
  }

  /// 当前已选版本或主详情中包含的可顺序播放多段分卷列表。
  private var playableParts: [MediaServerPartDTO] {
    MediaServerMultipart.playableParts((partDetail ?? msDetail)?.parts ?? [])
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
      (($0.resumePositionMs ?? 0) > 0 || ($0.playedPercentage ?? 0) > 1) && ($0.played != true)
    }) {
      return idx
    }
    if let idx = episodes.firstIndex(where: { $0.played != true }) {
      return idx
    }
    return 0
  }

  /// 主播放按钮的影院文案、断点时间码与内嵌进度比例快照。
  private struct TVPrimaryPlayPresentation {
    let title: String
    let timecode: String?
    let useDotSeparator: Bool
    let progressFraction: Double
    let resumeMs: Int
    let isPlayed: Bool
  }

  private var primaryPlayPresentation: TVPrimaryPlayPresentation {
    switch resolvedKind {
    case .musicAlbum:
      if episodes.indices.contains(nextUpEpisodeIndex) {
        let track = episodes[nextUpEpisodeIndex]
        let trackPlayed = track.played == true
        let trackResumeMs = (!trackPlayed && (track.resumePositionMs ?? 0) > 0)
          ? (track.resumePositionMs ?? 0) : 0
        if trackResumeMs > 0 {
          return TVPrimaryPlayPresentation(
            title: L10n.text("播放"),
            timecode: CinemaPlaybackFormatting.formatTimecode(ms: trackResumeMs),
            useDotSeparator: false,
            progressFraction: CinemaPlaybackFormatting.progressFraction(
              resumeMs: trackResumeMs,
              durationMs: track.durationMs,
              playedPercentage: track.playedPercentage,
              isPlayed: trackPlayed
            ),
            resumeMs: trackResumeMs,
            isPlayed: trackPlayed
          )
        }
      }
      return TVPrimaryPlayPresentation(
        title: L10n.text("播放全部"),
        timecode: nil,
        useDotSeparator: false,
        progressFraction: 0,
        resumeMs: 0,
        isPlayed: false
      )
    case .series, .season:
      guard episodes.indices.contains(nextUpEpisodeIndex) else {
        return TVPrimaryPlayPresentation(
          title: L10n.text("播放"),
          timecode: nil,
          useDotSeparator: false,
          progressFraction: 0,
          resumeMs: 0,
          isPlayed: isPlayed
        )
      }
      let ep = episodes[nextUpEpisodeIndex]
      let epPlayed = ep.played == true
      let epResumeMs = (!epPlayed && (ep.resumePositionMs ?? 0) > 0)
        ? (ep.resumePositionMs ?? 0) : 0
      let code = ep.episodeCode ?? ep.episodeNumber.map { "第 \($0) 集" }
      let title = code.map { "\(L10n.text("播放")) \($0)" } ?? L10n.text("播放")
      return TVPrimaryPlayPresentation(
        title: title,
        timecode: epResumeMs > 0 ? CinemaPlaybackFormatting.formatTimecode(ms: epResumeMs) : nil,
        useDotSeparator: code != nil,
        progressFraction: CinemaPlaybackFormatting.progressFraction(
          resumeMs: epResumeMs,
          durationMs: ep.durationMs,
          playedPercentage: ep.playedPercentage,
          isPlayed: epPlayed
        ),
        resumeMs: epResumeMs,
        isPlayed: epPlayed
      )
    default:
      let resumeMs = (!isPlayed && (msDetail?.resumePositionMs ?? 0) > 0)
        ? (msDetail?.resumePositionMs ?? 0) : 0
      let durationMs = msDetail?.durationMs ?? activeMediaSource?.durationMs
      return TVPrimaryPlayPresentation(
        title: L10n.text("播放"),
        timecode: resumeMs > 0 ? CinemaPlaybackFormatting.formatTimecode(ms: resumeMs) : nil,
        useDotSeparator: false,
        progressFraction: CinemaPlaybackFormatting.progressFraction(
          resumeMs: resumeMs,
          durationMs: durationMs,
          playedPercentage: msDetail?.playedPercentage,
          isPlayed: isPlayed
        ),
        resumeMs: resumeMs,
        isPlayed: isPlayed
      )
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

          // 多段分卷影片（CD1 / CD2 等）选段横栏
          if !playableParts.isEmpty {
            partsShelfSection
          }

          // 音乐专辑（MusicAlbum）曲目列表
          if resolvedKind == .musicAlbum && !episodes.isEmpty {
            albumTracksSection
          }

          // 合集（BoxSet）内含影片海报墙
          if resolvedKind == .boxSet && !collectionItems.isEmpty {
            posterShelfSection(
              title: L10n.text("合集影片"),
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
              title: L10n.text("你可能喜欢"),
              trailing: "\(TVFormatters.count(similarItems.count)) 部推荐",
              cards: similarItems
            )
          }

          // 精简媒体规格条（分辨率 / 编码 / 码率 / 容器 / 体积）
          if isMediaServerEntry && resolvedKind != .musicAlbum, let source = activeMediaSource {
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
    .alert(L10n.text("取消订阅确认"), isPresented: $confirmCancelSubscribe) {
      Button(L10n.text("确认取消订阅"), role: .destructive) {
        Task { await performCancelSubscribe() }
      }
      Button(L10n.text("保留"), role: .cancel) {}
    } message: {
      Text("确定取消订阅《\(titleText)》吗？")
    }
    .tvRestoreFocus(afterAlert: confirmCancelSubscribe, to: $heroFocus)
    .fullScreenCover(isPresented: $isReadingOverview) {
      TVReadingSheet(
        title: titleText,
        subtitle: [
          msDetail?.yearText ?? parentSeriesDetail?.yearText ?? discoverDetail?.year?.value ?? card.year,
          effectiveGenres.prefix(3).joined(separator: " / "),
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
        bodyText: overviewText
      ) {
        isReadingOverview = false
      }
      .environmentObject(prefs)
    }
    .sheet(item: $selectedCastTarget) { target in
      TVActorWorksSheet(person: target.person) { selectedWork in
        selectedCastTarget = nil
        onOpenDetail(selectedWork)
      }
      .environmentObject(session)
      .environmentObject(prefs)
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
    .task(id: "\(msDetail?.itemId ?? "")|\(activeMediaSource?.id ?? "")") {
      await loadSelectedPartDetail()
    }
  }

  // MARK: - Hero & 3-Level Breadcrumb

  /// 提炼详情页 Hero 右侧紧凑展示的导演与主演名单。
  private var heroCreditsSummary: (directors: String?, actors: String?) {
    let people = effectivePeople
    guard !people.isEmpty else { return (nil, nil) }
    let directors = people
      .filter {
        let role = ($0.type ?? $0.role ?? "").lowercased()
        return role.contains("director") || role.contains("导演")
      }
      .map(\.name)
      .filter { !$0.isEmpty }
    let actors = people
      .filter {
        let role = ($0.type ?? $0.role ?? "").lowercased()
        return role.isEmpty || role.contains("actor") || role.contains("演员") || role.contains("主演")
      }
      .map(\.name)
      .filter { !$0.isEmpty }
    return (
      directors.isEmpty ? nil : directors.prefix(2).joined(separator: "、"),
      actors.isEmpty ? nil : actors.prefix(3).joined(separator: "、")
    )
  }

  private var heroStage: some View {
    let credits = heroCreditsSummary
    let isDrillDown = canPopBack || resolvedKind == .season || resolvedKind == .episode

    return VStack(alignment: .leading, spacing: 20) {
      // 顶部栏：根详情页移除冗余「返回」按钮（遵循 tvOS 原生 Menu 返回），仅在季/集下钻页展示精简层级面包屑
      HStack(spacing: 14) {
        if isDrillDown {
          if resolvedKind == .season || resolvedKind == .episode,
            let seriesID = msDetail?.seriesId, !seriesID.isEmpty
          {
            let seriesTitle =
              msDetail?.seriesName ?? parentSeriesDetail?.title ?? card.seriesName ?? "返回剧集"
            Button {
              openParentSeries(seriesID: seriesID, title: seriesTitle)
            } label: {
              Label(seriesTitle, systemImage: "chevron.left")
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 10))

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
                TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 10))
            }
          } else if canPopBack {
            Button {
              handleBackNavigation()
            } label: {
              Label(L10n.text("上一级"), systemImage: "chevron.left")
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 10))
          }
        }

        Spacer()

        HStack(spacing: 8) {
          Circle()
            .fill(isMediaServerEntry || isSubscribed ? Color(hex: 0x75E6A3) : Color(hex: 0x75C7FF))
            .frame(width: 8, height: 8)
          Text(
            isMediaServerEntry
              ? (resolvedServer.map(TVMediaAPI.displayServer) ?? L10n.text("媒体库"))
              : (isSubscribed ? L10n.text("已订阅") : L10n.text("未入库 · 可订阅"))
          )
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.88))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.22, shadowOpacity: 0.24)
      }
      .padding(.top, 56)

      Spacer(minLength: 44)

      // Apple TV+ 双栏 Hero：左侧标题/元数据/可展开简介，右侧底部对齐导演与主演信息
      HStack(alignment: .bottom, spacing: 56) {
        VStack(alignment: .leading, spacing: 18) {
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
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.90))
                .lineLimit(1)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
            }
          }

          Text(titleText)
            .font(.system(size: 56, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .shadow(color: .black.opacity(0.48), radius: 18, y: 6)

          // 可点击展开的剧情简介：短简介正常展示，较长简介聚焦可直达全屏分段阅读页
          if overviewText.count > 70 {
            Button {
              isReadingOverview = true
            } label: {
              HStack(alignment: .bottom, spacing: 12) {
                Text(overviewText)
                  .font(.system(size: 20))
                  .lineSpacing(4)
                  .lineLimit(3)
                  .multilineTextAlignment(.leading)
                Text("全文")
                  .font(.system(size: 16, weight: .bold))
                  .opacity(0.75)
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 12)
              .frame(maxWidth: 880, alignment: .leading)
            }
            .buttonStyle(TVOverviewReadButtonStyle())
            .focused($heroFocus, equals: .overview)
          } else {
            Text(overviewText)
              .font(.system(size: 20))
              .foregroundStyle(Color.white.opacity(0.84))
              .lineSpacing(4)
              .lineLimit(3)
              .frame(maxWidth: 880, alignment: .leading)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if credits.directors != nil || credits.actors != nil {
          VStack(alignment: .leading, spacing: 14) {
            if let directors = credits.directors {
              VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text("导演"))
                  .font(.system(size: 15, weight: .semibold))
                  .foregroundStyle(Color.white.opacity(0.56))
                Text(directors)
                  .font(.system(size: 19, weight: .medium))
                  .foregroundStyle(Color.white.opacity(0.90))
                  .lineLimit(2)
              }
            }
            if let actors = credits.actors {
              VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text("主演"))
                  .font(.system(size: 15, weight: .semibold))
                  .foregroundStyle(Color.white.opacity(0.56))
                Text(actors)
                  .font(.system(size: 19, weight: .medium))
                  .foregroundStyle(Color.white.opacity(0.90))
                  .lineLimit(3)
              }
            }
          }
          .frame(width: 340, alignment: .leading)
          .padding(.bottom, 6)
        }
      }

      // 影院操作栏（单行克制布局，含播放/从头播放/版本/订阅/已看/收藏）
      let playState = primaryPlayPresentation
      let canShowPrimaryPlay =
        isMediaServerEntry && resolvedKind != .boxSet
        && ((!isTVHierarchy && resolvedKind != .musicAlbum) || resolvedKind == .episode
          || !episodes.isEmpty)
      HStack(spacing: 16) {
        if canShowPrimaryPlay {
          Button {
            launchPrimaryPlayback(startFromBeginning: false)
          } label: {
            HStack(spacing: 10) {
              Image(systemName: "play.fill")
              Text(playState.title)
              if let tc = playState.timecode {
                if playState.useDotSeparator {
                  Text("·")
                    .opacity(0.55)
                }
                Text(tc)
                  .monospacedDigit()
                  .opacity(0.78)
              }
            }
          }
          .buttonStyle(
            TVPillButtonStyle(
              variant: .primary,
              horizontalPadding: 34,
              verticalPadding: 15,
              progressFraction: playState.progressFraction
            )
          )
          .focused($heroFocus, equals: .primary)

          if playState.resumeMs > 0 && !playState.isPlayed {
            Button {
              launchPrimaryPlayback(startFromBeginning: true)
            } label: {
              ZStack {
                Image(systemName: "arrow.counterclockwise")
                  .font(.system(size: 22, weight: .semibold))
                Image(systemName: "play.fill")
                  .font(.system(size: 8.5, weight: .bold))
                  .offset(x: 0.8, y: 1.4)
              }
            }
            .buttonStyle(TVIconCircleButtonStyle())
            .accessibilityLabel(L10n.text("从头播放"))
          }
        }

        if !isMediaServerEntry, let libraryMatch {
          Button {
            onOpenDetail(libraryMatch)
          } label: {
            Label(L10n.text("打开媒体库"), systemImage: "play.rectangle.fill")
          }
          .buttonStyle(
            TVPillButtonStyle(variant: .primary, horizontalPadding: 34, verticalPadding: 15)
          )
          .focused($heroFocus, equals: .primary)
        }

        if effectiveMediaSources.count > 1 && resolvedKind != .musicAlbum {
          Button {
            let index = effectiveMediaSources.firstIndex { $0.id == activeMediaSource?.id } ?? 0
            selectedSourceIndex = (index + 1) % effectiveMediaSources.count
            showToast("已切换版本：\(activeMediaSource?.name ?? L10n.text("默认版本"))")
          } label: {
            Label(
              activeMediaSource?.name ?? L10n.text("切换版本"),
              systemImage: "square.stack"
            )
          }
          .buttonStyle(
            TVPillButtonStyle(variant: .glass, horizontalPadding: 24, verticalPadding: 15))
        }

        if resolvedKind != .boxSet {
          if isSubscribed {
            Button {
              confirmCancelSubscribe = true
            } label: {
              Label(L10n.text("取消订阅"), systemImage: "bookmark.slash")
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
              Label(
                resolvedKind == .season ? L10n.text("订阅本季") : L10n.text("添加订阅"),
                systemImage: "plus"
              )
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
          if resolvedKind != .boxSet && !resolvedKind.isMusic {
            Button {
              Task { await togglePlayed() }
            } label: {
              Image(systemName: isPlayed ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .buttonStyle(
              TVIconCircleButtonStyle(
                activeTint: isPlayed ? Color(hex: 0x45DF84) : nil,
                focusedActiveTint: isPlayed ? Color(hex: 0x168A4A) : nil
              )
            )
            .accessibilityLabel(isPlayed ? L10n.text("取消已观看") : L10n.text("标记为已观看"))
          }

          Button {
            Task { await toggleFavorite() }
          } label: {
            Image(systemName: isFavorited ? "heart.fill" : "heart")
          }
          .buttonStyle(
            TVIconCircleButtonStyle(
              activeTint: isFavorited ? Color(hex: 0xFF5A68) : nil,
              focusedActiveTint: isFavorited ? Color(hex: 0xE0313F) : nil
            )
          )
          .accessibilityLabel(isFavorited ? L10n.text("取消收藏") : L10n.text("收藏"))
        }
      }
      .padding(.top, 10)
    }
    .padding(.horizontal, 84)
    .padding(.bottom, 16)
    .frame(minHeight: 490, alignment: .bottomLeading)
  }

  private var heroMetadataRow: some View {
    let score = TVFormatters.rating(ratingValue)
    let year =
      msDetail?.yearText ?? parentSeriesDetail?.yearText ?? discoverDetail?.year?.value ?? card.year
    let genreLine = effectiveGenres.prefix(3).joined(separator: " / ")
    let countOrRuntime: String? = {
      if resolvedKind == .musicAlbum, !episodes.isEmpty {
        return "共 \(episodes.count) 首"
      }
      if resolvedKind == .series, !seasons.isEmpty {
        return "共 \(seasons.count) 季"
      }
      if resolvedKind == .season, !episodes.isEmpty {
        return "共 \(episodes.count) 集"
      }
      return msDetail?.formattedDuration
        ?? discoverDetail?.runtime.flatMap { $0 > 0 ? "\($0) 分钟" : nil }
    }()
    let container = resolvedKind == .musicAlbum ? nil : activeMediaSource?.container?.uppercased()

    var plainParts: [String] = []
    if resolvedKind.isMusic, let artist = msDetail?.resolvedArtist, !artist.isEmpty {
      plainParts.append(artist)
    }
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

      if isMediaServerEntry && resolvedKind != .boxSet && !resolvedKind.isMusic {
        if score != nil || !plainParts.isEmpty { metaDivider }
        Text(isPlayed ? L10n.text("已观看") : L10n.text("未观看"))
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

  /// 复用媒体卡片显示类似作品或合集内容，支持分区标题随焦点避让。
  private func posterShelfSection(title: String, trailing: String?, cards: [TVMediaCard])
    -> some View
  {
    TVFocusLiftSection { lifted in
      TVSectionHeader(title: title, trailingText: trailing, isLifted: lifted)
    } content: {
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

  // MARK: - Multi-Part Segments & Music Album Tracklist

  /// 展示按后端顺序排列的分卷片段，点击任意分段即可从该段开始顺序连播。
  private var partsShelfSection: some View {
    let parts = playableParts
    return VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(
        title: L10n.text("选段"),
        trailingText: "共 \(TVFormatters.count(parts.count)) 段 · 顺序连播"
      )
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 22) {
          ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
            let cleanName = part.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let partLabel = (cleanName?.isEmpty == false) ? cleanName! : titleText
            let durationText = part.durationMs.flatMap { $0 > 0 ? TVFormatters.duration(seconds: $0 / 1000) : nil }
            Button {
              launchMultipartPlayback(startingAt: index)
            } label: {
              HStack(spacing: 16) {
                Image(systemName: "play.circle.fill")
                  .font(.system(size: 26, weight: .semibold))
                VStack(alignment: .leading, spacing: 4) {
                  Text("第 \(index + 1) 段")
                    .font(.system(size: 16, weight: .semibold))
                    .opacity(0.72)
                  Text(partLabel)
                    .font(.system(size: 21, weight: .bold))
                    .lineLimit(1)
                }
                if let durationText {
                  Spacer(minLength: 12)
                  Text(durationText)
                    .font(.system(size: 17, weight: .medium, design: .monospaced))
                    .opacity(0.72)
                }
              }
              .padding(.horizontal, 26)
              .padding(.vertical, 18)
              .frame(minWidth: 300, alignment: .leading)
            }
            .buttonStyle(TVGlassRowButtonStyle(cornerRadius: 20, focusScale: 1.04))
          }
        }
        .padding(.horizontal, 84)
        .padding(.vertical, 16)
      }
    }
  }

  /// 10 英尺大屏音乐专辑曲目列表，点击任意曲目直接载入整张专辑队列并唤醒全屏 LRC 音乐播放器。
  private var albumTracksSection: some View {
    let albumArtist = msDetail?.resolvedArtist ?? card.subtitle ?? ""
    return VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(
        title: L10n.text("曲目列表"),
        trailingText: "共 \(TVFormatters.count(episodes.count)) 首"
      )
      LazyVStack(spacing: 14) {
        ForEach(Array(episodes.enumerated()), id: \.element.itemId) { idx, track in
          let trackNum = track.effectiveTrackNumber ?? (idx + 1)
          let trackArtist = track.resolvedArtist
          let showTrackArtist =
            trackArtist != nil && !trackArtist!.isEmpty
            && trackArtist!.caseInsensitiveCompare(albumArtist) != .orderedSame
          Button {
            playAlbumTrack(at: idx)
          } label: {
            HStack(spacing: 22) {
              Text(String(format: "%02d", trackNum))
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .opacity(0.65)
                .frame(width: 44, alignment: .trailing)

              VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                  .font(.system(size: 22, weight: .semibold))
                  .lineLimit(1)
                if showTrackArtist, let trackArtist {
                  Text(trackArtist)
                    .font(.system(size: 17, weight: .medium))
                    .opacity(0.68)
                    .lineLimit(1)
                }
              }

              Spacer(minLength: 16)

              if let duration = track.formattedTrackDuration {
                Text(duration)
                  .font(.system(size: 18, weight: .medium, design: .monospaced))
                  .opacity(0.70)
              }

              Image(systemName: "play.fill")
                .font(.system(size: 18, weight: .semibold))
                .opacity(0.82)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
          }
          .buttonStyle(TVGlassRowButtonStyle(cornerRadius: 18, focusScale: 1.02))
        }
      }
      .padding(.horizontal, 84)
    }
  }

  // MARK: - Cast & Tech Specs

  /// 呈现当前作品的演职人员，点击任意演职员可展开其作品检索面板。
  private func castSection(_ actors: [MediaServerPersonDTO]) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(title: L10n.text("演职人员"))
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 28) {
          ForEach(actors.prefix(12), id: \.stableID) { person in
            TVCastPersonCard(
              person: person,
              authToken: session.activeToken,
              instanceOrigin: session.activeOrigin
            ) {
              selectedCastTarget = SelectedCastTarget(person: person)
            }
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
      TVSectionHeader(title: L10n.text("媒体规格"))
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

  /// 选集使用该集断点，并将播放页选版传给会话解析器；`startFromBeginning` 为真时强制从零起播。
  private func playEpisode(at idx: Int, startFromBeginning: Bool = false) {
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
        startPositionMs: startFromBeginning ? 0 : (ep.resumePositionMs ?? 0),
        startFromBeginning: startFromBeginning,
        edition: playbackEdition
      )
    )
  }

  /// 播放专辑曲目队列，并按当前路由无缝呈现全屏歌词音乐播放器。
  private func playAlbumTrack(at idx: Int) {
    guard episodes.indices.contains(idx) else { return }
    let tracks = TVMusicTrackMapper.mapAlbumTracks(
      episodes,
      albumTitle: msDetail?.album ?? titleText,
      fallbackArtist: msDetail?.resolvedArtist ?? card.subtitle ?? "",
      fallbackCoverURL: msDetail?.poster ?? card.posterURL ?? backdropRaw,
      fallbackServer: resolvedServer
    )
    guard tracks.indices.contains(idx) else { return }
    if let onPlayMusic {
      onPlayMusic(tracks, idx)
    } else {
      TVMusicPlayerController.shared.play(track: tracks[idx], in: tracks, index: idx)
    }
  }

  /// 播放单个音频条目，直接进入全屏 LRC 音乐播放器。
  private func playSingleAudioItem() {
    guard case .mediaServer(let srv, let id) = card.source else { return }
    let track = TVMusicTrack(
      id: id,
      title: titleText,
      artist: msDetail?.resolvedArtist ?? card.subtitle ?? "",
      album: msDetail?.album ?? titleText,
      coverURL: msDetail?.poster ?? card.posterURL ?? backdropRaw,
      durationSec: msDetail?.durationMs.map { $0 / 1000 },
      streamServer: msDetail?.server ?? srv,
      isPlayable: true
    )
    if let onPlayMusic {
      onPlayMusic([track], 0)
    } else {
      TVMusicPlayerController.shared.play(track: track, in: [track], index: 0)
    }
  }

  /// 按分卷队列从指定分段起播，并保留后续分段自动衔接。
  private func launchMultipartPlayback(startingAt index: Int, startFromBeginning: Bool = false) {
    guard let detail = partDetail ?? msDetail else { return }
    let queue = TVPlaybackQueueItem.multipartQueue(
      from: detail,
      title: titleText,
      fallbackServer: resolvedServer,
      artworkURL: backdropRaw
    )
    guard queue.indices.contains(index) else { return }
    let current = queue[index]
    onPlayItem(
      TVPlaybackRequest(
        itemID: current.itemID,
        server: current.server,
        title: current.title,
        subtitle: current.subtitle,
        artworkURL: current.artworkURL,
        queue: queue,
        currentIndex: index,
        startPositionMs: startFromBeginning ? 0 : current.startPositionMs,
        startFromBeginning: startFromBeginning,
        edition: playbackEdition,
        mediaSourceID: current.mediaSourceID
      )
    )
  }

  /// 主播放按钮和直接选集共用选版逻辑；音乐专辑与多段分卷自动进入各自专用播放队列。
  private func launchPrimaryPlayback(startFromBeginning: Bool = false) {
    if resolvedKind == .musicAlbum, !episodes.isEmpty {
      playAlbumTrack(at: 0)
      return
    }
    if resolvedKind == .audio {
      playSingleAudioItem()
      return
    }
    if !playableParts.isEmpty {
      launchMultipartPlayback(startingAt: 0, startFromBeginning: startFromBeginning)
      return
    }
    if resolvedKind == .series || resolvedKind == .season, !episodes.isEmpty {
      playEpisode(at: nextUpEpisodeIndex, startFromBeginning: startFromBeginning)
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
        startPositionMs: startFromBeginning ? 0 : (msDetail?.resumePositionMs ?? 0),
        startFromBeginning: startFromBeginning,
        edition: playbackEdition
      )
    )
  }

  /// 随已选版本刷新对应条目的分卷详情，避免将主版本分卷误接到其他版本之后。
  private func loadSelectedPartDetail() async {
    guard let detail = msDetail else {
      partDetail = nil
      return
    }
    let targetID = MediaServerMultipart.detailItemID(
      itemID: detail.itemId, sourceID: activeMediaSource?.id, serverType: detail.serverType)
    if targetID == detail.itemId {
      partDetail = detail
      return
    }
    guard let api = TVMediaAPI.current(),
      let loaded = try? await api.fetchMediaServerDetail(server: resolvedServer, itemID: targetID),
      !Task.isCancelled
    else { return }
    partDetail = loaded
  }

  // MARK: - Data Loading (Aligned with iOS NativeMediaServerDetailPage)

  /// 区分发现和媒体库入口，按当前账号解析可访问条目与订阅状态。
  private func loadDetail() async {
    guard !Task.isCancelled else { return }
    msDetail = nil
    partDetail = nil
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
      let loadedDetail: MediaServerItemDetailDTO?
      if let cached = TVPlaybackPrewarmStore.shared.cachedDetail(server: srv, itemID: itemID) {
        loadedDetail = cached
      } else {
        loadedDetail = try? await api.fetchMediaServerDetail(server: srv, itemID: itemID)
      }
      guard let detail = loadedDetail, !Task.isCancelled else { return }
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
        mediaType: resolvedKind.isMusic ? "音乐" : (isTVHierarchy ? "电视剧" : "电影"),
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

/// 演职员头像卡片专用焦点按钮样式：聚焦时圆环高亮并缩放（自动遵循系统减弱动态效果偏好）。
private struct TVCastPersonButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    Wrapper(configuration: configuration)
  }

  private struct Wrapper: View {
    let configuration: Configuration
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      configuration.label
        .scaleEffect(
          configuration.isPressed
            ? (reduceMotion ? 1.0 : 0.96)
            : (isFocused && !reduceMotion ? 1.08 : 1.0)
        )
        .animation(
          reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 0.80),
          value: isFocused
        )
    }
  }
}

/// 可遥控器聚焦并点击检索相关作品的演职人员卡片。
private struct TVCastPersonCard: View {
  let person: MediaServerPersonDTO
  let authToken: String?
  let instanceOrigin: WebOrigin?
  let action: () -> Void
  @FocusState private var isFocused: Bool

  var body: some View {
    Button(action: action) {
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
    }
    .buttonStyle(TVCastPersonButtonStyle())
    .focused($isFocused)
  }
}

/// 演职人员相关作品检索浮层：并发检索媒体库与可订阅发现源，点击任意作品可继续深入详情。
private struct TVActorWorksSheet: View {
  let person: MediaServerPersonDTO
  let onOpenDetail: (TVMediaCard) -> Void

  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var libraryWorks: [TVMediaCard] = []
  @State private var discoverWorks: [TVMediaCard] = []
  @State private var isLoading = true

  private let columns = Array(
    repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: 5)

  private var mergedWorks: [TVMediaCard] {
    var seen = Set<String>()
    var combined: [TVMediaCard] = []
    for card in libraryWorks + discoverWorks {
      if seen.insert(card.id).inserted {
        combined.append(card)
      }
    }
    return combined
  }

  var body: some View {
    ZStack {
      TVAmbientBackground()

      VStack(alignment: .leading, spacing: 28) {
        HStack(spacing: 22) {
          TVRemoteImage(
            url: TVMediaAPI.imageURL(raw: person.image, maxWidth: 240),
            authToken: session.activeToken,
            instanceOrigin: session.activeOrigin,
            fallbackIcon: "person.fill"
          )
          .frame(width: 88, height: 88)
          .clipShape(Circle())

          VStack(alignment: .leading, spacing: 6) {
            Text(person.name)
              .font(.system(size: 38, weight: .bold))
              .foregroundStyle(.white)
            if let role = person.role, !role.isEmpty {
              Text(role)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.72))
            }
          }

          Spacer()

          Button(L10n.text("关闭")) {
            dismiss()
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 26, verticalPadding: 12))
        }

        if isLoading {
          HStack(spacing: 14) {
            ProgressView().tint(.white)
            Text(L10n.text("正在检索相关作品…"))
              .font(.system(size: 22))
              .foregroundStyle(Color.white.opacity(0.72))
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if mergedWorks.isEmpty {
          TVEmptyStateView(
            icon: "person.crop.rectangle.stack",
            title: L10n.text("未找到相关作品"),
            message: "媒体库与发现源中暂未检索到与「\(person.name)」匹配的作品。"
          )
        } else {
          ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: columns, spacing: 36) {
              ForEach(mergedWorks) { item in
                TVPosterCardView(
                  card: item,
                  width: 248,
                  badgeOverride: item.isInLibrary ? (L10n.text("媒体库"), .success) : nil
                ) {
                  onOpenDetail(item)
                }
              }
            }
            .padding(.vertical, 16)
          }
        }
      }
      .padding(.horizontal, 84)
      .padding(.vertical, 54)
    }
    .task(id: person.stableID) {
      await loadWorks()
    }
  }

  /// 并发检索媒体库与在线发现中与演职员姓名匹配的作品。
  private func loadWorks() async {
    isLoading = true
    defer { isLoading = false }
    guard let api = TVMediaAPI.current() else { return }
    async let lib = (try? api.searchMediaServer(title: person.name)) ?? []
    async let disc = (try? api.searchDiscoverMedia(title: person.name)) ?? []
    let (l, d) = await (lib, disc)
    guard !Task.isCancelled else { return }
    libraryWorks = l
    discoverWorks = d
  }
}

/// 详情页可展开简介按钮样式：未聚焦透明融入影院背景，聚焦时浮起柔和毛玻璃底并点亮全文提示。
private struct TVOverviewReadButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    Wrapper(configuration: configuration)
  }

  private struct Wrapper: View {
    let configuration: Configuration
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
      configuration.label
        .foregroundStyle(isFocused ? .white : Color.white.opacity(0.84))
        .background {
          shape
            .fill(Color.white.opacity(isFocused ? 0.14 : 0.0))
            .overlay {
              shape.strokeBorder(
                Color.white.opacity(isFocused ? 0.34 : 0.0), lineWidth: 1.0)
            }
        }
        .scaleEffect(isFocused && !reduceMotion ? 1.015 : 1.0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isFocused)
    }
  }
}
