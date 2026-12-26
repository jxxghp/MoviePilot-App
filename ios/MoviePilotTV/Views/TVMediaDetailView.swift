import MoviePilotCore
import SwiftUI

/// TV 统一媒体详情页：同时支持已入库电影/剧集/合集（直接播放、选季选集、收藏、标记已看）
/// 与未入库发现/订阅作品（一键添加订阅 / 取消订阅）。
struct TVMediaDetailView: View {
  let card: TVMediaCard
  let onPlayItem: (TVPlaybackRequest) -> Void
  let onOpenDetail: (TVMediaCard) -> Void

  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var msDetail: MediaServerItemDetailDTO?
  @State private var discoverDetail: TVDiscoverDetailDTO?
  @State private var seasons: [MediaServerBrowseItemDTO] = []
  @State private var episodes: [MediaServerBrowseItemDTO] = []
  @State private var selectedSeason: MediaServerBrowseItemDTO?
  @State private var selectedSourceIndex: Int = 0

  @State private var isFavorited = false
  @State private var isPlayed = false
  @State private var isSubscribed = false
  @State private var subscribeRecordID: Int?
  @State private var confirmCancelSubscribe = false
  @State private var isMutating = false
  @State private var isLoading = true
  @State private var toastMessage: String?
  @State private var toastIsError = false

  private var titleText: String {
    msDetail?.title ?? discoverDetail?.title ?? card.title
  }

  private var overviewText: String {
    msDetail?.overview ?? discoverDetail?.overview ?? card.overview ?? "暂无剧情简介。"
  }

  private var backdropRaw: String? {
    msDetail?.backdrop ?? msDetail?.poster ?? discoverDetail?.backdropPath ?? discoverDetail?.posterPath ?? card.backdropURL ?? card.posterURL
  }

  private var ratingValue: Double? {
    msDetail?.rating ?? discoverDetail?.voteAverage ?? card.rating
  }

  private var isMediaServerEntry: Bool {
    if case .mediaServer = card.source { return true }
    return false
  }

  private var isSeries: Bool {
    let raw = (msDetail?.itemType ?? discoverDetail?.type ?? card.itemType ?? "").lowercased()
    return raw.contains("series") || raw.contains("tv") || raw.contains("电视")
  }

  private var activeMediaSource: MediaServerSourceDTO? {
    let sources = msDetail?.mediaSources ?? []
    guard !sources.isEmpty else { return nil }
    return sources[min(selectedSourceIndex, sources.count - 1)]
  }

  var body: some View {
    ZStack {
      TVAmbientBackground()

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 40) {
          heroSection

          if isSeries && !seasons.isEmpty {
            seasonsAndEpisodesSection
          }

          if !msDetailPeople.isEmpty {
            castSection(msDetailPeople)
          }

          if isMediaServerEntry, let source = activeMediaSource {
            techSpecsSection(source)
          }
        }
        .padding(.bottom, 96)
      }
      .ignoresSafeArea(edges: .top)
    }
    .alert("取消订阅确认", isPresented: $confirmCancelSubscribe) {
      Button("取消订阅", role: .destructive) {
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
    .task(id: card.id) {
      await loadDetail()
    }
  }

  private var heroSection: some View {
    ZStack(alignment: .bottomLeading) {
      TVRemoteImage(
        url: TVMediaAPI.imageURL(raw: backdropRaw, maxWidth: 1600),
        authToken: session.activeToken,
        instanceOrigin: session.activeOrigin,
        fallbackIcon: isSeries ? "tv" : "film"
      )
      .frame(maxWidth: .infinity)
      .frame(height: 690)

      // 顶/底/左三层暗色保护渐变
      LinearGradient(
        colors: [Color.black.opacity(0.62), .clear],
        startPoint: .top,
        endPoint: UnitPoint(x: 0.5, y: 0.25)
      )
      LinearGradient(
        stops: [
          .init(color: .clear, location: 0.16),
          .init(color: prefs.primaryCanvasColor.opacity(0.68), location: 0.56),
          .init(color: prefs.primaryCanvasColor, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      LinearGradient(
        colors: [prefs.primaryCanvasColor.opacity(0.92), .clear],
        startPoint: .leading,
        endPoint: UnitPoint(x: 0.65, y: 0.5)
      )

      VStack(alignment: .leading, spacing: 20) {
        // 顶部返回 + 来源徽标
        HStack {
          Button {
            dismiss()
          } label: {
            Label("返回", systemImage: "chevron.left")
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))

          Spacer()

          if isMediaServerEntry {
            TVBadge(text: msDetail?.server ?? "媒体库", systemImage: "externaldrive.connected.to.line.below", tone: .success)
          } else {
            TVBadge(text: isSubscribed ? "已订阅" : "未入库 · 可订阅", tone: isSubscribed ? .success : .info)
          }
        }
        .padding(.bottom, 120)

        // 徽标（严格 ≤ 4 枚）
        HStack(spacing: 12) {
          if let score = TVFormatters.rating(ratingValue) {
            TVBadge(text: "★ \(score)", tone: .warning)
          }
          if let year = msDetail?.yearText ?? discoverDetail?.year?.value ?? card.year, !year.isEmpty {
            TVBadge(text: year, tone: .neutral)
          }
          if let container = activeMediaSource?.container?.uppercased(), !container.isEmpty {
            TVBadge(text: container, tone: .info)
          }
          if isMediaServerEntry {
            TVBadge(text: isPlayed ? "已观看" : "未观看", tone: isPlayed ? .success : .neutral)
          }
        }

        Text(titleText)
          .font(.system(size: 58, weight: .bold))
          .foregroundStyle(.white)
          .lineLimit(2)

        let genreList = (msDetail?.genres ?? discoverDetail?.genres?.compactMap(\.name) ?? [])
          .prefix(4)
          .joined(separator: " / ")
        let runtimeText = msDetail?.formattedDuration ?? discoverDetail?.runtime.flatMap { $0 > 0 ? "\($0) 分钟" : nil }
        let metaLine = [genreList, runtimeText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        if !metaLine.isEmpty {
          Text(metaLine)
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.78))
        }

        Text(overviewText)
          .font(.system(size: 21))
          .foregroundStyle(Color.white.opacity(0.78))
          .lineLimit(3)
          .frame(maxWidth: 920, alignment: .leading)

        // 主操作按钮栏
        HStack(spacing: 16) {
          if isMediaServerEntry && (!isSeries || !episodes.isEmpty) {
            Button {
              launchPrimaryPlayback()
            } label: {
              Label(isSeries ? "播放第 1 集" : "立即播放", systemImage: "play.fill")
            }
            .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 34, verticalPadding: 15))
          }

          if let sources = msDetail?.mediaSources, sources.count > 1 {
            Button {
              selectedSourceIndex = (selectedSourceIndex + 1) % sources.count
              showToast("已切换版本：\(activeMediaSource?.name ?? "默认版本")")
            } label: {
              Text("版本：\(activeMediaSource?.name ?? "切换")")
            }
            .buttonStyle(TVPillButtonStyle(variant: .glass))
          }

          if isSubscribed {
            Button {
              confirmCancelSubscribe = true
            } label: {
              Label("取消订阅", systemImage: "bookmark.slash")
            }
            .buttonStyle(TVPillButtonStyle(variant: .destructive))
            .disabled(isMutating)
          } else {
            Button {
              Task { await performAddSubscribe() }
            } label: {
              Label("添加订阅", systemImage: "plus.circle")
            }
            .buttonStyle(TVPillButtonStyle(variant: isMediaServerEntry ? .glass : .primary))
            .disabled(isMutating)
          }

          if isMediaServerEntry {
            Button {
              Task { await toggleFavorite() }
            } label: {
              Image(systemName: isFavorited ? "heart.fill" : "heart")
            }
            .buttonStyle(TVPillButtonStyle(variant: isFavorited ? .selected : .glass, horizontalPadding: 20, verticalPadding: 15))

            Button {
              Task { await togglePlayed() }
            } label: {
              Label(isPlayed ? "标记未看" : "标记已看", systemImage: isPlayed ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .buttonStyle(TVPillButtonStyle(variant: .glass))
          }
        }
        .padding(.top, 8)
      }
      .padding(.horizontal, 80)
      .padding(.bottom, 44)
      .padding(.top, 44)
    }
    .frame(height: 690)
    .clipped()
  }

  private var seasonsAndEpisodesSection: some View {
    VStack(alignment: .leading, spacing: 22) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 14) {
          ForEach(seasons, id: \.itemId) { s in
            Button(s.title) {
              selectedSeason = s
              Task { await loadEpisodes(for: s) }
            }
            .buttonStyle(
              TVPillButtonStyle(
                variant: selectedSeason?.itemId == s.itemId ? .selected : .glass,
                horizontalPadding: 26,
                verticalPadding: 12
              )
            )
          }
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 8)
      }

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 24) {
          ForEach(Array(episodes.enumerated()), id: \.element.itemId) { idx, ep in
            TVWideCardView(
              title: ep.episodeNumber.map { "E\(String(format: "%02d", $0)) · \(ep.title)" } ?? ep.title,
              subtitle: ep.overview,
              imageURL: ep.thumb ?? ep.backdrop ?? ep.poster ?? backdropRaw,
              badgeText: ep.played == true ? "已看" : nil,
              progressPercent: ep.playedPercentage,
              width: 380,
              fallbackIcon: "play.rectangle"
            ) {
              let queue = episodes.map { e in
                TVPlaybackQueueItem(
                  id: e.itemId,
                  itemID: e.itemId,
                  server: e.server ?? msDetail?.server,
                  title: "\(titleText) · \(e.title)",
                  subtitle: e.episodeNumber.map { "第 \($0) 集" },
                  artworkURL: e.thumb ?? e.poster ?? backdropRaw
                )
              }
              onPlayItem(
                TVPlaybackRequest(
                  itemID: ep.itemId,
                  server: ep.server ?? msDetail?.server,
                  title: "\(titleText) · \(ep.title)",
                  subtitle: ep.episodeNumber.map { "第 \($0) 集" },
                  artworkURL: ep.thumb ?? ep.poster ?? backdropRaw,
                  queue: queue,
                  currentIndex: idx,
                  startPositionMs: 0
                )
              )
            }
          }
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 14)
      }
    }
  }

  private func castSection(_ actors: [MediaServerPersonDTO]) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(title: "演职人员")
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 22) {
          ForEach(actors.prefix(12), id: \.name) { person in
            VStack(spacing: 10) {
              TVRemoteImage(
                url: TVMediaAPI.imageURL(raw: person.image, maxWidth: 240),
                authToken: session.activeToken,
                instanceOrigin: session.activeOrigin,
                fallbackIcon: "person.fill"
              )
              .frame(width: 118, height: 118)
              .clipShape(Circle())
              Text(person.name)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
              if let role = person.role, !role.isEmpty {
                Text(role)
                  .font(.system(size: 15))
                  .foregroundStyle(Color.white.opacity(0.60))
                  .lineLimit(1)
              }
            }
            .frame(width: 140)
          }
        }
        .padding(.horizontal, 80)
      }
    }
  }

  private func techSpecsSection(_ source: MediaServerSourceDTO) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      TVSectionHeader(title: "媒体规格与版本信息")
      HStack(spacing: 24) {
        specChip("版本", source.name ?? "默认")
        if let br = source.bitrate, br > 0 {
          specChip("码率", String(format: "%.1f Mbps", Double(br) / 1_000_000.0))
        }
        specChip("容器", source.container?.uppercased() ?? "未知")
        if let size = source.size, size > 0 {
          specChip("体积", String(format: "%.1f GB", Double(size) / 1_073_741_824.0))
        }
      }
      .padding(.horizontal, 80)
    }
  }

  private func specChip(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label)
        .font(.system(size: 16))
        .foregroundStyle(Color.white.opacity(0.55))
      Text(value)
        .font(.system(size: 22, weight: .semibold, design: .monospaced))
        .foregroundStyle(.white)
    }
    .padding(.horizontal, 26)
    .padding(.vertical, 18)
    .tvGlassCard(cornerRadius: 18, opacity: 0.08)
  }

  private func launchPrimaryPlayback() {
    if isSeries, let first = episodes.first {
      let queue = episodes.map { e in
        TVPlaybackQueueItem(
          id: e.itemId, itemID: e.itemId, server: e.server ?? msDetail?.server,
          title: "\(titleText) · \(e.title)", subtitle: e.episodeNumber.map { "第 \($0) 集" },
          artworkURL: e.thumb ?? backdropRaw)
      }
      onPlayItem(
        TVPlaybackRequest(
          itemID: first.itemId, server: first.server ?? msDetail?.server,
          title: "\(titleText) · \(first.title)", subtitle: first.episodeNumber.map { "第 \($0) 集" },
          artworkURL: first.thumb ?? backdropRaw, queue: queue, currentIndex: 0, startPositionMs: 0
        )
      )
      return
    }
    guard case .mediaServer(let srv, let id) = card.source else { return }
    onPlayItem(
      TVPlaybackRequest(
        itemID: id,
        server: msDetail?.server ?? srv,
        title: titleText,
        subtitle: nil,
        artworkURL: backdropRaw,
        queue: [
          TVPlaybackQueueItem(
            id: card.id, itemID: id, server: msDetail?.server ?? srv,
            title: titleText, subtitle: nil, artworkURL: backdropRaw)
        ],
        currentIndex: 0,
        startPositionMs: 0
      )
    )
  }

  private var msDetailPeople: [MediaServerPersonDTO] {
    msDetail?.people ?? []
  }

  private func loadDetail() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    defer { isLoading = false }

    switch card.source {
    case .mediaServer(let srv, let itemID):
      if let d = try? await api.fetchMediaServerDetail(server: srv, itemID: itemID) {
        msDetail = d
        isFavorited = d.favorite ?? card.isFavorite
        isPlayed = d.played ?? card.isPlayed
        if isSeries {
          let loadedSeasons = (try? await api.fetchSeasons(server: d.server ?? srv, itemID: itemID)) ?? []
          seasons = loadedSeasons
          if let first = loadedSeasons.first {
            selectedSeason = first
            await loadEpisodes(for: first)
          }
        }
      }
      if let tmdb = msDetail?.tmdbId ?? card.tmdbID.map(String.init), !tmdb.isEmpty {
        let status = try? await api.checkSubscribeStatus(
          mediaSource: "themoviedb", mediaID: tmdb, mediaType: isSeries ? "电视剧" : "电影")
        isSubscribed = status?.subscribed ?? false
        subscribeRecordID = status?.subscribeID
      }

    case .discover(let mediaSource, let mediaID, let mediaType):
      discoverDetail = try? await api.fetchDiscoverDetail(
        mediaSource: mediaSource, mediaID: mediaID, mediaType: mediaType)
      let status = try? await api.checkSubscribeStatus(
        mediaSource: mediaSource, mediaID: mediaID, mediaType: mediaType)
      isSubscribed = status?.subscribed ?? false
      subscribeRecordID = status?.subscribeID
    }
  }

  private func loadEpisodes(for season: MediaServerBrowseItemDTO) async {
    guard let api = TVMediaAPI.current(),
      case .mediaServer(let srv, let seriesID) = card.source
    else { return }
    episodes =
      (try? await api.fetchSeasonEpisodes(
        server: msDetail?.server ?? srv,
        seriesID: seriesID,
        seasonID: season.itemId,
        seasonNumber: season.seasonNumber
      )) ?? []
  }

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

  private func performAddSubscribe() async {
    guard let api = TVMediaAPI.current() else { return }
    isMutating = true
    defer { isMutating = false }
    var mSource: String?
    var mID: String?
    if case .discover(let s, let id, _) = card.source {
      mSource = s
      mID = id
    }
    do {
      let createdID = try await api.addSubscription(
        name: titleText,
        mediaType: isSeries ? "电视剧" : "电影",
        year: msDetail?.yearText ?? discoverDetail?.year?.value ?? card.year,
        season: card.seasonNumber ?? (isSeries ? 1 : nil),
        tmdbID: discoverDetail?.tmdbID ?? card.tmdbID,
        doubanID: discoverDetail?.doubanID,
        mediaSource: mSource,
        mediaID: mID
      )
      isSubscribed = true
      subscribeRecordID = createdID
      showToast("已添加《\(titleText)》订阅")
    } catch {
      showToast("添加订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

  private func performCancelSubscribe() async {
    guard let api = TVMediaAPI.current() else { return }
    isMutating = true
    defer { isMutating = false }
    do {
      if let id = subscribeRecordID {
        try await api.cancelSubscription(id: id)
      } else {
        // 回退按名称/TMDB匹配当前订阅 ID
        let list = try await api.fetchSubscriptions()
        if let matched = list.first(where: {
          (card.tmdbID != nil && $0.tmdbID == card.tmdbID) || $0.name == titleText
        }) {
          try await api.cancelSubscription(id: matched.id)
        }
      }
      isSubscribed = false
      subscribeRecordID = nil
      showToast("已取消《\(titleText)》订阅")
    } catch {
      showToast("取消订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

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
