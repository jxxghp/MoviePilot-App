import MoviePilotCore
import SwiftUI

/// TV 统一媒体详情页：100% 全幅沉浸式背景（无水平裁切接缝）+ Liquid Glass 操作区与选集货架。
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
  @State private var focusedEpisodeBackdrop: String?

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
    focusedEpisodeBackdrop
      ?? msDetail?.backdrop
      ?? msDetail?.poster
      ?? discoverDetail?.backdropPath
      ?? discoverDetail?.posterPath
      ?? card.backdropURL
      ?? card.posterURL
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
    return raw.contains("series") || raw.contains("tv") || raw.contains("电视") || raw.contains("剧")
  }

  private var activeMediaSource: MediaServerSourceDTO? {
    let sources = msDetail?.mediaSources ?? []
    guard !sources.isEmpty else { return nil }
    return sources[min(selectedSourceIndex, sources.count - 1)]
  }

  var body: some View {
    ZStack {
      // 全屏 1920×1080 沉浸式动态背景，自然羽化进底部画布，彻底告别 690pt 硬裁切缝
      TVCinematicBackdrop(
        imageURL: backdropRaw,
        blurRadius: 0,
        dimAmount: 0.18,
        bottomFeatherStart: 0.34
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 46) {
          heroStage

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
        .padding(.bottom, 100)
      }
      .ignoresSafeArea(edges: .top)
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
    .task(id: card.id) {
      await loadDetail()
    }
  }

  private var heroStage: some View {
    VStack(alignment: .leading, spacing: 20) {
      // 顶部极简返回条 + 来源轻量指示
      HStack {
        Button {
          dismiss()
        } label: {
          Label("返回", systemImage: "chevron.left")
        }
        .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))

        Spacer()

        HStack(spacing: 8) {
          Circle()
            .fill(isMediaServerEntry || isSubscribed ? Color(hex: 0x75E6A3) : Color(hex: 0x75C7FF))
            .frame(width: 8, height: 8)
          Text(
            isMediaServerEntry
              ? (msDetail?.server ?? "媒体库")
              : (isSubscribed ? "已订阅" : "未入库 · 可订阅")
          )
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.88))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.22, shadowOpacity: 0.24)
      }
      .padding(.top, 46)

      Spacer(minLength: 140)

      // 克制单行影院元数据（拒绝彩色方框堆积）
      HStack(spacing: 14) {
        if let score = TVFormatters.rating(ratingValue) {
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
        if let year = msDetail?.yearText ?? discoverDetail?.year?.value ?? card.year, !year.isEmpty {
          metaDivider
          Text(year)
        }
        let genreList = (msDetail?.genres ?? discoverDetail?.genres?.compactMap(\.name) ?? [])
          .prefix(3)
          .joined(separator: " / ")
        if !genreList.isEmpty {
          metaDivider
          Text(genreList)
        }
        if let runtimeText = msDetail?.formattedDuration
          ?? discoverDetail?.runtime.flatMap({ $0 > 0 ? "\($0) 分钟" : nil }),
          !runtimeText.isEmpty
        {
          metaDivider
          Text(runtimeText)
        }
        if let container = activeMediaSource?.container?.uppercased(), !container.isEmpty {
          metaDivider
          Text(container)
        }
        if isMediaServerEntry {
          metaDivider
          Text(isPlayed ? "已观看" : "未观看")
            .foregroundStyle(isPlayed ? Color(hex: 0x8CF0B4) : Color.white.opacity(0.65))
        }
      }
      .font(.system(size: 19, weight: .medium))
      .foregroundStyle(Color.white.opacity(0.78))

      Text(titleText)
        .font(.system(size: 62, weight: .bold))
        .foregroundStyle(.white)
        .lineLimit(2)
        .shadow(color: .black.opacity(0.45), radius: 16, y: 6)

      Text(overviewText)
        .font(.system(size: 21))
        .foregroundStyle(Color.white.opacity(0.78))
        .lineSpacing(5)
        .lineLimit(3)
        .frame(maxWidth: 880, alignment: .leading)

      // 影院主操作栏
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
            Text("版本 · \(activeMediaSource?.name ?? "切换")")
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 26, verticalPadding: 15))
        }

        if isSubscribed {
          Button {
            confirmCancelSubscribe = true
          } label: {
            Label("取消订阅", systemImage: "bookmark.slash")
          }
          .buttonStyle(TVPillButtonStyle(variant: .destructive, horizontalPadding: 26, verticalPadding: 15))
          .disabled(isMutating)
        } else {
          Button {
            Task { await performAddSubscribe() }
          } label: {
            Label("添加订阅", systemImage: "plus")
          }
          .buttonStyle(
            TVPillButtonStyle(
              variant: isMediaServerEntry ? .glass : .primary,
              horizontalPadding: 28,
              verticalPadding: 15
            )
          )
          .disabled(isMutating)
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

          Button {
            Task { await togglePlayed() }
          } label: {
            Label(
              isPlayed ? "已看" : "标为已看",
              systemImage: isPlayed ? "checkmark.circle.fill" : "checkmark.circle"
            )
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 24, verticalPadding: 15))
        }
      }
      .padding(.top, 10)
    }
    .padding(.horizontal, 84)
    .padding(.bottom, 16)
    .frame(minHeight: 620, alignment: .bottomLeading)
  }

  private var metaDivider: some View {
    Text("·")
      .foregroundStyle(Color.white.opacity(0.36))
  }

  private var seasonsAndEpisodesSection: some View {
    VStack(alignment: .leading, spacing: 22) {
      HStack {
        HStack(spacing: 4) {
          ForEach(seasons, id: \.itemId) { s in
            Button(s.title) {
              selectedSeason = s
              Task { await loadEpisodes(for: s) }
            }
            .buttonStyle(
              TVTabItemButtonStyle(
                isSelected: selectedSeason?.itemId == s.itemId,
                horizontalPadding: 22,
                verticalPadding: 9
              )
            )
          }
        }
        .padding(5)
        .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.24)
        Spacer()
        Text("\(TVFormatters.count(episodes.count)) 集")
          .font(.system(size: 17, weight: .medium))
          .foregroundStyle(Color.white.opacity(0.48))
          .monospacedDigit()
      }
      .padding(.horizontal, 84)

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 28) {
          ForEach(Array(episodes.enumerated()), id: \.element.itemId) { idx, ep in
            TVWideCardView(
              title: ep.episodeNumber.map { "E\(String(format: "%02d", $0)) · \(ep.title)" } ?? ep.title,
              subtitle: ep.overview,
              imageURL: ep.thumb ?? ep.backdrop ?? ep.poster ?? backdropRaw,
              badgeText: ep.played == true ? "已看" : nil,
              progressPercent: ep.playedPercentage,
              width: 390,
              fallbackIcon: "play.rectangle",
              onFocusChanged: { focused in
                if focused {
                  focusedEpisodeBackdrop = ep.backdrop ?? ep.thumb ?? ep.poster
                }
              }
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
        .padding(.horizontal, 84)
        .padding(.vertical, 20)
      }
    }
  }

  private func castSection(_ actors: [MediaServerPersonDTO]) -> some View {
    VStack(alignment: .leading, spacing: 20) {
      TVSectionHeader(title: "演职人员")
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 28) {
          ForEach(actors.prefix(12), id: \.name) { person in
            VStack(spacing: 12) {
              TVRemoteImage(
                url: TVMediaAPI.imageURL(raw: person.image, maxWidth: 240),
                authToken: session.activeToken,
                instanceOrigin: session.activeOrigin,
                fallbackIcon: "person.fill"
              )
              .frame(width: 122, height: 122)
              .clipShape(Circle())
              .shadow(color: .black.opacity(0.40), radius: 14, y: 6)

              VStack(spacing: 3) {
                Text(person.name)
                  .font(.system(size: 18, weight: .semibold))
                  .foregroundStyle(Color.white.opacity(0.92))
                  .lineLimit(1)
                if let role = person.role, !role.isEmpty {
                  Text(role)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.50))
                    .lineLimit(1)
                }
              }
            }
            .frame(width: 142)
          }
        }
        .padding(.horizontal, 84)
      }
    }
  }

  private func techSpecsSection(_ source: MediaServerSourceDTO) -> some View {
    var items: [(String, String)] = [("版本", source.name ?? "默认")]
    if let br = source.bitrate, br > 0 {
      items.append(("码率", String(format: "%.1f Mbps", Double(br) / 1_000_000.0)))
    }
    items.append(("容器", source.container?.uppercased() ?? "未知"))
    if let size = source.size, size > 0 {
      items.append(("体积", String(format: "%.1f GB", Double(size) / 1_073_741_824.0)))
    }

    return VStack(alignment: .leading, spacing: 18) {
      TVSectionHeader(title: "媒体规格")
      HStack(spacing: 0) {
        ForEach(Array(items.enumerated()), id: \.offset) { idx, spec in
          if idx > 0 {
            Rectangle()
              .fill(Color.white.opacity(0.12))
              .frame(width: 1, height: 42)
          }
          VStack(alignment: .leading, spacing: 5) {
            Text(spec.0)
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.50))
            Text(spec.1)
              .font(.system(size: 20, weight: .semibold, design: .monospaced))
              .foregroundStyle(.white)
              .lineLimit(1)
          }
          .padding(.horizontal, 30)
          .padding(.vertical, 20)
        }
      }
      .tvLiquidGlass(cornerRadius: 22, tintOpacity: 0.06, rimOpacity: 0.18, shadowOpacity: 0.24)
      .padding(.horizontal, 84)
    }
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
