import AetherEngine
import Combine
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// TV 全屏音乐播放控制器（基于 AetherEngine 音频解码 + 实时 LRC 歌词同步 + 专辑队列）。
@MainActor
final class TVMusicPlayerController: ObservableObject {
  static let shared = TVMusicPlayerController()

  @Published var isPresented = false
  @Published private(set) var currentTrack: TVMusicTrack?
  @Published private(set) var queue: [TVMusicTrack] = []
  @Published private(set) var currentIndex: Int = 0
  @Published private(set) var isPlaying = false
  @Published private(set) var currentTimeSec: Double = 0
  @Published private(set) var durationSec: Double = 0
  @Published private(set) var lyrics: [TVLyricLine] = []
  @Published private(set) var routeLabel: String = "直连音频"
  @Published var repeatEnabled = false
  @Published var statusText: String?

  private var engine: AetherEngine?
  private var subscriptions: Set<AnyCancellable> = []
  private var clockTimer: Timer?
  private var progressReportTimer: Timer?
  private var streamInfo: TVStreamInfoDTO?
  private var progressAPI: TVMediaAPI?
  private var loopbackProxy: LoopbackAuthProxy?
  private var hasReportedStart = false
  private var lastReportedEvent = ""
  private var progressSequence = 0
  private var streamingTask: Task<Void, Never>?
  private var playbackGeneration: UInt64 = 0

  private init() {}

  func play(track: TVMusicTrack, in tracks: [TVMusicTrack], index: Int) {
    playbackGeneration &+= 1
    let generation = playbackGeneration
    streamingTask?.cancel()
    streamingTask = nil
    finishCurrentTrack(dismiss: false)
    queue = tracks
    currentIndex = max(0, min(index, tracks.count - 1))
    currentTrack = track
    isPresented = true
    statusText = "正在解析音频流…"
    lyrics = []
    currentTimeSec = 0
    durationSec = Double(track.durationSec ?? 0)
    streamInfo = nil
    progressAPI = nil
    hasReportedStart = false
    lastReportedEvent = ""
    progressSequence = 0

    streamingTask = Task { [weak self] in
      await self?.startStreaming(track, generation: generation)
    }
  }

  private var playbackControl: LocalPlaybackControl?

  /// 遥控器恢复播放须先获取新授权。
  func togglePlayPause() {
    guard let engine else { return }
    if isPlaying {
      engine.pause()
      playbackControl?.pause()
      isPlaying = false
      reportProgress(event: "paused")
    } else {
      let play = { [weak self, weak engine] in
        guard let self, let engine, self.engine === engine else { return }
        engine.play()
        self.isPlaying = true
        self.reportProgress(event: "resumed")
      }
      if let playbackControl { playbackControl.resume(play) } else { play() }
    }
  }

  func seek(by delta: Double) {
    guard let engine, durationSec > 0 else { return }
    let next = max(0, min(durationSec, currentTimeSec + delta))
    Task { await engine.seek(to: next) }
    currentTimeSec = next
    reportProgress(event: isPlaying ? "playing" : "paused")
  }

  func nextTrack() {
    guard !queue.isEmpty else { return }
    let nextIdx = (currentIndex + 1) % queue.count
    play(track: queue[nextIdx], in: queue, index: nextIdx)
  }

  func previousTrack() {
    guard !queue.isEmpty else { return }
    let prevIdx = (currentIndex - 1 + queue.count) % queue.count
    play(track: queue[prevIdx], in: queue, index: prevIdx)
  }

  func dismissPlayer() {
    isPresented = false
  }

  func stop() {
    playbackGeneration &+= 1
    streamingTask?.cancel()
    streamingTask = nil
    finishCurrentTrack(dismiss: true)
  }

  /// 结束当前曲目资源，切歌时保留全屏播放器，退出时关闭播放器。
  private func finishCurrentTrack(dismiss: Bool) {
    playbackControl?.close()
    playbackControl = nil
    if hasReportedStart {
      reportProgress(event: "stopped")
    }
    clockTimer?.invalidate()
    clockTimer = nil
    progressReportTimer?.invalidate()
    progressReportTimer = nil
    subscriptions.removeAll()
    engine?.stop()
    engine = nil
    loopbackProxy?.close()
    loopbackProxy = nil
    isPlaying = false
    if dismiss {
      currentTrack = nil
      isPresented = false
    }
    streamInfo = nil
    progressAPI = nil
    hasReportedStart = false
    lastReportedEvent = ""
  }

  /// 解析播放清单、鉴权路由并启动音乐流。
  private func startStreaming(_ track: TVMusicTrack, generation: UInt64) async {
    guard generation == playbackGeneration, !Task.isCancelled else { return }
    guard let api = TVMediaAPI.current() else {
      statusText = "未连接服务"
      return
    }
    guard track.isPlayable else {
      statusText = "探索榜单预览 · 关联本地音乐库可无损直连"
      lyrics = [
        TVLyricLine(id: 0, timeSec: 0, text: track.title),
        TVLyricLine(id: 1, timeSec: 4, text: "\(track.artist) · \(track.album)"),
        TVLyricLine(id: 2, timeSec: 8, text: "连接 Emby / Navidrome 音乐库即可直连无损音轨"),
        TVLyricLine(id: 3, timeSec: 14, text: "支持同步 LRC 逐行歌词滚动与高清专辑氛围背景"),
      ]
      return
    }

    do {
      let info = try await api.fetchMusicStreamInfo(itemID: track.id, server: track.streamServer)
      guard generation == playbackGeneration, !Task.isCancelled else { return }
      streamInfo = info
      progressAPI = api
      playbackControl = try api.control(info, position: { [weak self] in
        Int((self?.currentTimeSec ?? 0) * 1000)
      }, terminate: { [weak self] reason in
        guard let self else { return }
        self.stop()
        self.statusText = reason ?? "播放授权已结束"
      })
      if let lease = info.playbackLease, playbackControl?.start(lease) != true { return }
      if let durationMs = info.durationMs, durationMs > 0 {
        durationSec = Double(durationMs) / 1000.0
      }
      var routes = info.playbackRoutes ?? []
      if routes.isEmpty {
        if let strm = info.strmURL, !strm.isEmpty {
          routes.append(PlaybackRouteCandidate(kind: .strmDirect, url: strm, probeUrl: nil, headers: [:], priority: 10, requiresSameOriginAuth: false))
        }
        if let content = info.contentURL, !content.isEmpty {
          routes.append(PlaybackRouteCandidate(kind: .mpProxy, url: content, probeUrl: nil, headers: [:], priority: 100, requiresSameOriginAuth: true))
        }
      }
      let routePlan = await PlaybackRouteResolver.shared.resolve(
        server: info.server ?? track.streamServer,
        routes: routes,
        preferStrmDirect: TVPreferencesStore.shared.preferStrmDirect,
        preferServerDirect: TVPreferencesStore.shared.preferServerDirect
      )
      let orderedRoutes = routePlan.map { [$0.active] + $0.fallbacks } ?? routes
      guard generation == playbackGeneration, !Task.isCancelled else { return }
      guard !orderedRoutes.isEmpty else {
        statusText = "未获取到音频播放地址"
        return
      }
      if let lyr = info.lyricsURL, let lyrURL = URL(string: lyr) {
        lyrics = await api.fetchLyrics(from: lyrURL)
      }
      guard generation == playbackGeneration, !Task.isCancelled else { return }

      if engine == nil {
        let created = AetherEngine()
        created.deactivatesAudioSessionOnStop = true
        engine = created
      }
      guard let engine else { return }
      subscriptions.removeAll()
      engine.$state
        .receive(on: DispatchQueue.main)
        .sink { [weak self] st in
          guard let self else { return }
          self.isPlaying = (st == .playing)
          if st == .paused {
            self.reportProgress(event: "paused")
          }
          if st == .ended {
            self.isPlaying = false
            if self.repeatEnabled {
              self.play(track: track, in: self.queue, index: self.currentIndex)
            } else if self.queue.count > 1 {
              self.nextTrack()
            } else {
              self.reportProgress(event: "stopped")
            }
          }
        }
        .store(in: &subscriptions)

      let resumeSec = info.resumePositionMs.map { Double($0) / 1000.0 }
        ?? info.positionTicks.map { Double($0) / 10_000_000.0 }
        ?? 0
      var loaded = false
      var lastRouteError: Error?
      for route in orderedRoutes {
        guard generation == playbackGeneration, !Task.isCancelled else { return }
        do {
          try await loadMusicRoute(route, engine: engine, resumeSec: resumeSec)
          loaded = true
          break
        } catch {
          lastRouteError = error
          await PlaybackRouteResolver.shared.markRouteFailed(server: info.server, url: route.url)
        }
      }
      guard loaded else {
        throw lastRouteError ?? URLError(.cannotConnectToHost)
      }
      engine.play()
      guard generation == playbackGeneration, !Task.isCancelled else {
        engine.stop()
        loopbackProxy?.close()
        loopbackProxy = nil
        return
      }
      hasReportedStart = true
      reportProgress(event: "started")
      statusText = nil
      startClock()
    } catch {
      guard generation == playbackGeneration, !Task.isCancelled else { return }
      statusText = "播放失败：\(error.localizedDescription)"
    }
  }

  /// 按单条候选路由加载音乐，并为后台中转注入同源鉴权头。
  private func loadMusicRoute(
    _ route: PlaybackRouteCandidate,
    engine: AetherEngine,
    resumeSec: Double
  ) async throws {
    guard let prepared = await PlaybackRouteResolver.shared.preparePlayableTarget(
      for: route, server: streamInfo?.server ?? currentTrack?.streamServer)
    else { throw URLError(.cannotConnectToHost) }
    try Task.checkCancellation()
    let url = prepared.url
    routeLabel = route.kind.labelKey
    var headers = prepared.headers
    let needsInstanceAuth = route.requiresSameOriginAuth || route.kind == .mpProxy
    if needsInstanceAuth,
      let token = TVSessionManager.shared.activeToken,
      let origin = TVSessionManager.shared.activeOrigin,
      let targetOrigin = WebOrigin(url: url),
      targetOrigin == origin
    {
      headers["Authorization"] = "Bearer \(token)"
      if let cookie = TVSessionManager.shared.currentResourceCookieHeader(for: url), !cookie.isEmpty {
        headers["Cookie"] = cookie
      }
      if let cfToken = TVSessionManager.shared.activeCloudflareAccessToken(for: url) {
        headers["cf-access-token"] = cfToken
      }
    }
    loopbackProxy?.close()
    loopbackProxy = nil
    let playbackURL: URL
    if !url.isFileURL && !headers.isEmpty {
      let proxy = try LoopbackAuthProxy(
        target: url,
        headers: headers,
        isoImage: false,
        allowSelfSignedTLS: TVSessionManager.shared.allowsPlaybackTrust(for: url)
      )
      loopbackProxy = proxy
      playbackURL = try await Task.detached { try proxy.start() }.value
    } else {
      playbackURL = url
    }
    var opts = LoadOptions(audioOnly: true)
    opts.autoplay = true
    if loopbackProxy == nil {
      opts.httpHeaders = headers
    }
    do {
      try await engine.load(url: playbackURL, startPosition: resumeSec > 1 ? resumeSec : nil, options: opts)
    } catch {
      loopbackProxy?.close()
      loopbackProxy = nil
      throw error
    }
  }

  private func startClock() {
    clockTimer?.invalidate()
    clockTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self, let engine = self.engine else { return }
        self.currentTimeSec = engine.currentTime
        if engine.duration > 0 { self.durationSec = engine.duration }
      }
    }
    progressReportTimer?.invalidate()
    progressReportTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.hasReportedStart else { return }
        self.reportProgress(event: self.isPlaying ? "playing" : "paused")
      }
    }
  }

  /// 将音乐播放事件和当前位置同步到 MoviePilot 当前播放会话。
  private func reportProgress(event: String) {
    guard let api = progressAPI, let info = streamInfo,
      let itemID = info.itemID, !itemID.isEmpty,
      let server = info.server, !server.isEmpty
    else { return }
    guard event != lastReportedEvent || event == "playing" else { return }
    lastReportedEvent = event
    progressSequence += 1
    let sequence = progressSequence
    if server == LocalPlaybackOutbox.server {
      api.reportLocalProgress(
        event: event, itemID: itemID, sessionID: info.playSessionID, sourceID: info.mediaSourceID,
        positionMs: max(0, Int(currentTimeSec * 1000)), durationMs: max(0, Int(durationSec * 1000)),
        seq: sequence)
      return
    }
    Task {
      await api.reportPlaybackProgress(
        event: event,
        itemID: itemID,
        server: server,
        playSessionID: info.playSessionID,
        mediaSourceID: info.mediaSourceID,
        positionMs: max(0, Int(currentTimeSec * 1000)),
        durationMs: max(0, Int(durationSec * 1000)),
        isPaused: event == "paused",
        seq: sequence
      )
    }
  }
}

/// 无边框 1:1 音乐专辑卡片（聚焦时艺术封面浮起，文字在封面下方同步点亮）。
private struct TVMusicAlbumTileView: View {
  let album: TVMusicAlbumCard
  let onFocusChanged: (Bool) -> Void
  let action: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var session: TVSessionManager
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Button(action: action) {
        TVRemoteImage(
          url: TVMediaAPI.imageURL(raw: album.coverURL, maxWidth: 540),
          authToken: session.activeToken,
          instanceOrigin: session.activeOrigin,
          fallbackIcon: "music.note"
        )
        .frame(width: 316, height: 316)
      }
      .buttonStyle(TVArtworkFocusStyle(cornerRadius: 20, focusScale: 1.07))
      .focused($isFocused)
      .onChange(of: isFocused) { _, focused in
        onFocusChanged(focused)
      }

      VStack(alignment: .leading, spacing: 4) {
        Text(album.title)
          .font(.system(size: 20, weight: isFocused ? .bold : .semibold))
          .foregroundStyle(isFocused ? .white : Color.white.opacity(0.86))
          .lineLimit(1)
        Text(album.artist)
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(isFocused ? Color.white.opacity(0.75) : Color.white.opacity(0.48))
          .lineLimit(1)
      }
      .padding(.horizontal, 4)
      .offset(y: (isFocused && !reduceMotion) ? 8 : 0)
      .animation(
        reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: isFocused
      )
    }
    .frame(width: 316, alignment: .leading)
  }
}

/// TV 音乐探索与专辑浏览页：动态柔焦封面氛围背景 + 一体化 Liquid Glass 榜单切换 + 5 列无边框方形专辑墙。
struct TVMusicView: View {
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore
  @ObservedObject private var musicPlayer = TVMusicPlayerController.shared

  @State private var selectedFeed = "douban"
  @State private var albums: [TVMusicAlbumCard] = []
  @State private var focusedCoverURL: String?
  @State private var isLoading = true
  @State private var errorMessage: String?
  @State private var playbackError: String?

  private let feeds: [(id: String, label: String)] = [
    ("douban", "豆瓣音乐"),
    ("weekly", "本周榜单"),
    ("hot", "热门专辑"),
  ]
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 30, alignment: .top), count: 5)

  var body: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: focusedCoverURL ?? albums.first?.coverURL,
        blurRadius: 56,
        dimAmount: 0.44,
        bottomFeatherStart: 0.14
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 34) {
          HStack(spacing: 18) {
            HStack(spacing: 4) {
              ForEach(feeds, id: \.id) { f in
                Button(L10n.text(f.label)) {
                  selectedFeed = f.id
                  Task { await loadAlbums() }
                }
                .buttonStyle(
                  TVTabItemButtonStyle(
                    isSelected: selectedFeed == f.id,
                    horizontalPadding: 22,
                    verticalPadding: 9
                  )
                )
              }
            }
            .padding(5)
            .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26)

            Spacer()

            if musicPlayer.currentTrack != nil {
              Button {
                musicPlayer.isPresented = true
              } label: {
                Label(L10n.text("正在播放"), systemImage: "waveform")
              }
              .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 24, verticalPadding: 11))
            }
          }

          if isLoading && albums.isEmpty {
            HStack(spacing: 14) {
              ProgressView().tint(.white)
              Text(L10n.text("正在加载音乐专辑…"))
                .font(.system(size: 22))
                .foregroundStyle(Color.white.opacity(0.68))
            }
            .frame(maxWidth: .infinity, minHeight: 420)
          } else if let errorMessage, albums.isEmpty {
            TVEmptyStateView(
              icon: "music.note.list",
              title: L10n.text("音乐榜单加载失败"),
              message: errorMessage,
              actionTitle: L10n.text("重试")
            ) {
              Task { await loadAlbums() }
            }
          } else if albums.isEmpty {
            TVEmptyStateView(
              icon: "music.quarternote.3",
              title: L10n.text("暂无专辑"),
              message: L10n.text("切换其他榜单或连接 Navidrome / Emby 音乐库后即可浏览。")
            )
          } else {
            LazyVGrid(columns: columns, spacing: 38) {
              ForEach(albums) { album in
                TVMusicAlbumTileView(
                  album: album,
                  onFocusChanged: { focused in
                    if focused { focusedCoverURL = album.coverURL }
                  }
                ) {
                  Task { await playAlbum(album) }
                }
              }
            }
            .padding(.top, 8)
          }
        }
        .padding(.horizontal, 84)
        .padding(.top, 178)
        .padding(.bottom, 100)
      }
      .ignoresSafeArea(edges: .top)
    }
    .alert(L10n.text("无法播放"), isPresented: Binding(
      get: { playbackError != nil }, set: { if !$0 { playbackError = nil } }
    )) {
      Button(L10n.text("好"), role: .cancel) { playbackError = nil }
    } message: {
      Text(playbackError ?? "")
    }
    .task(id: "\(session.activeAccount?.id.uuidString ?? "")|\(selectedFeed)") {
      await loadAlbums()
    }
  }

  /// 媒体库专辑按子条目起播，推荐卡只有在匹配到同歌手的库内专辑时才起播。
  private func playAlbum(_ album: TVMusicAlbumCard) async {
    guard let api = TVMediaAPI.current() else { return }
    let owner = session.activeAccount?.id
    do {
      var items: [MediaServerBrowseItemDTO] = []
      if album.isMediaServerItem, let server = album.serverName {
        items = try await api.fetchAlbumTracks(server: server, albumID: album.mediaID)
      } else if let local = albums.first(where: { $0.isMediaServerItem &&
        $0.title.caseInsensitiveCompare(album.title) == .orderedSame &&
        $0.artist.components(separatedBy: " · ").first?.caseInsensitiveCompare(album.artist) == .orderedSame
      }), let server = local.serverName {
        items = try await api.fetchAlbumTracks(server: server, albumID: local.mediaID)
      }
      guard session.activeAccount?.id == owner else { return }
      let tracks = items.map {
        TVMusicTrack(id: $0.itemId, title: $0.title, artist: $0.subtitle ?? album.artist,
          album: album.title, coverURL: $0.poster ?? album.coverURL,
          durationSec: $0.durationMs.map { $0 / 1000 }, streamServer: $0.server ?? album.serverName, isPlayable: true)
      }
      guard let first = tracks.first else { playbackError = "该专辑没有可播放的音源"; return }
      musicPlayer.play(track: first, in: tracks, index: 0)
    } catch {
      if session.activeAccount?.id == owner { playbackError = "曲目加载失败，请重试" }
    }
  }

  /// 合并已连接媒体服务器的专辑和当前推荐榜单。
  private func loadAlbums() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }
    var list: [TVMusicAlbumCard] = []
    let clients = (try? await api.fetchMediaServerClients()) ?? []
    for client in clients {
      guard let local = try? await api.browseMediaServer(server: client.name, itemType: "MusicAlbum", limit: 30) else { continue }
      list += local.items.compactMap { card -> TVMusicAlbumCard? in
        guard case .mediaServer(let server, let id) = card.source else { return nil }
        return TVMusicAlbumCard(
          id: card.id, title: card.title, artist: card.subtitle ?? "媒体库音乐",
          year: card.year, coverURL: card.posterURL, mediaSource: "mediaserver",
          mediaID: id, serverName: server ?? client.name, isMediaServerItem: true
        )
      }
    }
    let remote = (try? await api.fetchMusicExplore(feed: selectedFeed)) ?? []
    list.append(contentsOf: remote)
    albums = list
  }
}

/// TV 全屏音乐播放器与同步滚动 LRC 歌词界面（Liquid Glass 沉浸式流光舞台）。
struct TVFullScreenMusicPlayerView: View {
  @ObservedObject private var controller = TVMusicPlayerController.shared
  @FocusState private var playPauseFocused: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  var body: some View {
    let track = controller.currentTrack
    let activeLyricIdx = TVLyricsParser.activeIndex(in: controller.lyrics, at: controller.currentTimeSec)

    ZStack {
      // 高饱和柔焦专辑流光全屏底幕
      TVAmbientBackground()
      if let cover = track?.coverURL, !cover.isEmpty {
        TVRemoteImage(
          url: TVMediaAPI.imageURL(raw: cover, maxWidth: 960),
          authToken: session.activeToken,
          instanceOrigin: session.activeOrigin,
          fallbackIcon: ""
        )
        .ignoresSafeArea()
        .scaleEffect(1.18)
        .blur(radius: 86)
        .saturation(1.55)
        .opacity(0.62)
      }

      LinearGradient(
        colors: [Color.black.opacity(0.32), Color.black.opacity(0.56)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      .ignoresSafeArea()

      VStack(spacing: 30) {
        // 顶部极简返回 + 路由轻标签
        HStack {
          Button {
            controller.dismissPlayer()
          } label: {
            Label(L10n.text("收起"), systemImage: "chevron.down")
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))

          Spacer()

          HStack(spacing: 8) {
            Image(systemName: "waveform")
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(prefs.accentColor)
            Text(controller.routeLabel)
              .font(.system(size: 16, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.86))
          }
          .padding(.horizontal, 18)
          .padding(.vertical, 9)
          .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.22, shadowOpacity: 0.24)
        }

        // 主体左右分栏：左侧浮雕专辑与玻璃播控坞，右侧上下羽化同步歌词
        HStack(alignment: .center, spacing: 96) {
          VStack(spacing: 28) {
            TVRemoteImage(
              url: TVMediaAPI.imageURL(raw: track?.coverURL, maxWidth: 720),
              authToken: session.activeToken,
              instanceOrigin: session.activeOrigin,
              fallbackIcon: "music.note"
            )
            .frame(width: 450, height: 450)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(
                  LinearGradient(
                    colors: [Color.white.opacity(0.30), Color.white.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                  ),
                  lineWidth: 0.75
                )
            }
            .shadow(color: .black.opacity(0.58), radius: 46, y: 24)
            .scaleEffect(reduceMotion ? 1.0 : (controller.isPlaying ? 1.0 : 0.94))
            .animation(
              reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.78),
              value: controller.isPlaying
            )

            VStack(spacing: 6) {
              Text(track?.title ?? L10n.text("未在播放"))
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
              Text("\(track?.artist ?? "") · \(track?.album ?? "")")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.68))
                .lineLimit(1)
            }

            // 极简进度条
            VStack(spacing: 8) {
              GeometryReader { geo in
                let ratio =
                  controller.durationSec > 0 ? min(1, controller.currentTimeSec / controller.durationSec) : 0
                ZStack(alignment: .leading) {
                  Capsule().fill(Color.white.opacity(0.20))
                  Capsule().fill(Color.white.opacity(0.95))
                    .frame(width: max(6, geo.size.width * ratio))
                }
              }
              .frame(height: 5)

              HStack {
                Text(TVFormatters.duration(seconds: Int(controller.currentTimeSec)))
                Spacer()
                Text(TVFormatters.duration(seconds: Int(controller.durationSec)))
              }
              .font(.system(size: 16, design: .monospaced))
              .foregroundStyle(Color.white.opacity(0.62))
            }
            .frame(width: 450)

            // 一体化 Liquid Glass 播控坞
            HStack(spacing: 12) {
              Button {
                controller.previousTrack()
              } label: {
                Image(systemName: "backward.fill")
                  .font(.system(size: 20, weight: .semibold))
              }
              .buttonStyle(TVTabItemButtonStyle(isSelected: false, horizontalPadding: 20, verticalPadding: 14))
              .accessibilityLabel(L10n.text("上一首"))

              Button {
                controller.togglePlayPause()
              } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                  .font(.system(size: 26, weight: .bold))
              }
              .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 34, verticalPadding: 16))
              .focused($playPauseFocused)
              .accessibilityLabel(controller.isPlaying ? L10n.text("暂停") : L10n.text("播放"))

              Button {
                controller.nextTrack()
              } label: {
                Image(systemName: "forward.fill")
                  .font(.system(size: 20, weight: .semibold))
              }
              .buttonStyle(TVTabItemButtonStyle(isSelected: false, horizontalPadding: 20, verticalPadding: 14))
              .accessibilityLabel(L10n.text("下一首"))

              Button {
                controller.repeatEnabled.toggle()
              } label: {
                Image(systemName: controller.repeatEnabled ? "repeat.1" : "repeat")
                  .font(.system(size: 19, weight: .semibold))
              }
              .buttonStyle(
                TVTabItemButtonStyle(
                  isSelected: controller.repeatEnabled,
                  horizontalPadding: 18,
                  verticalPadding: 14
                )
              )
              .accessibilityLabel(
                controller.repeatEnabled ? L10n.text("关闭单曲循环") : L10n.text("单曲循环")
              )
            }
            .padding(8)
            .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.24, shadowOpacity: 0.34)
          }
          .frame(width: 490)

          // 右侧同步滚动 LRC 歌词（上下边缘渐隐羽化）
          VStack(alignment: .leading, spacing: 18) {
            if let statusText = controller.statusText {
              Text(statusText)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(hex: 0xFFD98A))
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.18, shadowOpacity: 0.2)
            }
            if controller.lyrics.isEmpty {
              VStack(alignment: .leading, spacing: 12) {
                Text(L10n.text("暂无同步歌词"))
                  .font(.system(size: 38, weight: .bold))
                  .foregroundStyle(Color.white.opacity(0.76))
                Text(L10n.text("正在享受纯净无损音频体验"))
                  .font(.system(size: 22))
                  .foregroundStyle(Color.white.opacity(0.45))
              }
            } else {
              ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                  VStack(alignment: .leading, spacing: 30) {
                    ForEach(Array(controller.lyrics.enumerated()), id: \.element.id) { idx, line in
                      let isActive = idx == activeLyricIdx
                      Text(line.text)
                        .font(.system(size: isActive ? 42 : 30, weight: isActive ? .bold : .semibold))
                        .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.36))
                        .lineSpacing(6)
                        .lineLimit(3)
                        .id(line.id)
                        .animation(.easeOut(duration: 0.25), value: activeLyricIdx)
                    }
                  }
                  .padding(.vertical, 130)
                }
                .mask(
                  LinearGradient(
                    stops: [
                      .init(color: .clear, location: 0.0),
                      .init(color: .black, location: 0.14),
                      .init(color: .black, location: 0.86),
                      .init(color: .clear, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                  )
                )
                .onChange(of: activeLyricIdx) { _, newIdx in
                  if let newIdx, controller.lyrics.indices.contains(newIdx) {
                    withAnimation(.easeInOut(duration: 0.35)) {
                      proxy.scrollTo(controller.lyrics[newIdx].id, anchor: .center)
                    }
                  }
                }
              }
            }
          }
          .frame(maxWidth: .infinity, maxHeight: 680, alignment: .leading)
        }
      }
      .padding(.horizontal, 92)
      .padding(.vertical, 54)
    }
    .onPlayPauseCommand {
      controller.togglePlayPause()
    }
    .onExitCommand {
      controller.dismissPlayer()
    }
    .onAppear {
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(80))
        playPauseFocused = true
      }
    }
  }
}
