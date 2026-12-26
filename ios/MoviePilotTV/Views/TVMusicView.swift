import AetherEngine
import Combine
import MoviePilotCore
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

  private init() {}

  func play(track: TVMusicTrack, in tracks: [TVMusicTrack], index: Int) {
    queue = tracks
    currentIndex = max(0, min(index, tracks.count - 1))
    currentTrack = track
    isPresented = true
    statusText = "正在解析音频流…"
    lyrics = []
    currentTimeSec = 0
    durationSec = Double(track.durationSec ?? 0)

    Task { await startStreaming(track) }
  }

  func togglePlayPause() {
    guard let engine else { return }
    if isPlaying {
      engine.pause()
      isPlaying = false
    } else {
      engine.play()
      isPlaying = true
    }
  }

  func seek(by delta: Double) {
    guard let engine, durationSec > 0 else { return }
    let next = max(0, min(durationSec, currentTimeSec + delta))
    Task { await engine.seek(to: next) }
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
    clockTimer?.invalidate()
    clockTimer = nil
    subscriptions.removeAll()
    engine?.stop()
    engine = nil
    isPlaying = false
    currentTrack = nil
    isPresented = false
  }

  private func startStreaming(_ track: TVMusicTrack) async {
    guard let api = TVMediaAPI.current() else {
      statusText = "未连接服务"
      return
    }
    guard track.isPlayable else {
      // 音乐探索专辑暂无本地音频源时，展示全屏氛围与示例提示歌词，避免白屏报错
      statusText = "该探索曲目尚未在媒体服务器入库"
      lyrics = [
        TVLyricLine(id: 0, timeSec: 0, text: track.title),
        TVLyricLine(id: 1, timeSec: 4, text: "\(track.artist) · \(track.album)"),
        TVLyricLine(id: 2, timeSec: 8, text: "关联 Emby / Navidrome 音乐库后即可无损直连播放并同步 LRC 歌词"),
      ]
      return
    }

    do {
      let info = try await api.fetchMusicStreamInfo(itemID: track.id, server: track.streamServer)
      let urlStr = info.strmURL ?? info.contentURL
      guard let urlStr, let url = URL(string: urlStr) else {
        statusText = "未获取到音频播放地址"
        return
      }
      routeLabel = info.strmURL != nil ? "STRM 直链" : "后台中转"
      if let lyr = info.lyricsURL, let lyrURL = URL(string: lyr) {
        lyrics = await api.fetchLyrics(from: lyrURL)
      }

      if engine == nil {
        engine = try AetherEngine()
      }
      guard let engine else { return }
      subscriptions.removeAll()
      engine.$state
        .receive(on: DispatchQueue.main)
        .sink { [weak self] st in
          guard let self else { return }
          self.isPlaying = (st == .playing)
          if st == .ended {
            if self.repeatEnabled {
              self.play(track: track, in: self.queue, index: self.currentIndex)
            } else if self.queue.count > 1 {
              self.nextTrack()
            }
          }
        }
        .store(in: &subscriptions)

      var opts = LoadOptions(audioOnly: true)
      opts.autoplay = true
      try await engine.load(url: url, startPosition: nil, options: opts)
      engine.play()
      statusText = nil
      startClock()
    } catch {
      statusText = "播放失败：\(error.localizedDescription)"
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
  }
}

/// TV 音乐探索与专辑浏览页（包含进入全屏音乐播放器与歌词视图）。
struct TVMusicView: View {
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore
  @ObservedObject private var musicPlayer = TVMusicPlayerController.shared

  @State private var selectedFeed = "douban"
  @State private var albums: [TVMusicAlbumCard] = []
  @State private var isLoading = true
  @State private var errorMessage: String?

  private let feeds: [(id: String, label: String)] = [
    ("douban", "豆瓣音乐"),
    ("weekly", "本周榜单"),
    ("hot", "热门专辑"),
  ]
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: 5)

  var body: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 30) {
        HStack(spacing: 18) {
          VStack(alignment: .leading, spacing: 4) {
            Text("音乐")
              .font(.system(size: 40, weight: .bold))
              .foregroundStyle(.white)
            Text("专辑浏览与全屏歌词播放（基于 AetherEngine 音频流）")
              .font(.system(size: 19))
              .foregroundStyle(Color.white.opacity(0.60))
          }
          Spacer()
          ForEach(feeds, id: \.id) { f in
            Button(f.label) {
              selectedFeed = f.id
              Task { await loadAlbums() }
            }
            .buttonStyle(
              TVPillButtonStyle(
                variant: selectedFeed == f.id ? .selected : .glass,
                horizontalPadding: 24,
                verticalPadding: 11
              )
            )
          }
          if musicPlayer.currentTrack != nil {
            Button {
              musicPlayer.isPresented = true
            } label: {
              Label("正在播放", systemImage: "waveform")
            }
            .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 24, verticalPadding: 11))
          }
        }

        if isLoading && albums.isEmpty {
          HStack(spacing: 14) {
            ProgressView().tint(.white)
            Text("正在加载音乐专辑…")
              .font(.system(size: 22))
              .foregroundStyle(Color.white.opacity(0.68))
          }
          .frame(maxWidth: .infinity, minHeight: 380)
        } else if let errorMessage, albums.isEmpty {
          TVEmptyStateView(
            icon: "music.note.list",
            title: "音乐榜单加载失败",
            message: errorMessage,
            actionTitle: "重试"
          ) {
            Task { await loadAlbums() }
          }
        } else if albums.isEmpty {
          TVEmptyStateView(
            icon: "music.quarternote.3",
            title: "暂无专辑",
            message: "切换其他榜单或连接 Navidrome / Emby 音乐库后即可浏览。"
          )
        } else {
          LazyVGrid(columns: columns, spacing: 32) {
            ForEach(Array(albums.enumerated()), id: \.element.id) { idx, album in
              Button {
                let tracks = albums.map {
                  TVMusicTrack(
                    id: $0.mediaID,
                    title: $0.title,
                    artist: $0.artist,
                    album: $0.title,
                    coverURL: $0.coverURL,
                    durationSec: 240,
                    streamServer: $0.serverName,
                    isPlayable: $0.isMediaServerItem
                  )
                }
                musicPlayer.play(track: tracks[idx], in: tracks, index: idx)
              } label: {
                VStack(alignment: .leading, spacing: 12) {
                  TVRemoteImage(
                    url: TVMediaAPI.imageURL(raw: album.coverURL, maxWidth: 500),
                    authToken: session.activeToken,
                    instanceOrigin: session.activeOrigin,
                    fallbackIcon: "music.note"
                  )
                  .frame(width: 318, height: 318)
                  .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                  VStack(alignment: .leading, spacing: 4) {
                    Text(album.title)
                      .font(.system(size: 21, weight: .semibold))
                      .foregroundStyle(.white)
                      .lineLimit(1)
                    Text(album.artist)
                      .font(.system(size: 17))
                      .foregroundStyle(Color.white.opacity(0.66))
                      .lineLimit(1)
                  }
                  .padding(.horizontal, 4)
                  .padding(.bottom, 6)
                }
              }
              .buttonStyle(TVFocusCardStyle(cornerRadius: 20, focusScale: 1.05))
            }
          }
        }
      }
      .padding(.horizontal, 80)
      .padding(.top, 130)
      .padding(.bottom, 96)
    }
    .task(id: "\(session.activeAccount?.id.uuidString ?? "")|\(selectedFeed)") {
      await loadAlbums()
    }
  }

  private func loadAlbums() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }
    do {
      var list: [TVMusicAlbumCard] = []
      // 优先读取媒体服务器已入库音乐专辑
      if let clients = try? await api.fetchMediaServerClients(),
        let srv = clients.first?.name,
        let local = try? await api.browseMediaServer(server: srv, itemType: "MusicAlbum", limit: 30)
      {
        list.append(
          contentsOf: local.items.compactMap { card -> TVMusicAlbumCard? in
            guard case .mediaServer(let s, let id) = card.source else { return nil }
            return TVMusicAlbumCard(
              id: card.id, title: card.title, artist: card.subtitle ?? "媒体库音乐",
              year: card.year, coverURL: card.posterURL, mediaSource: "mediaserver",
              mediaID: id, serverName: s, isMediaServerItem: true
            )
          }
        )
      }
      let remote = (try? await api.fetchMusicExplore(feed: selectedFeed)) ?? []
      list.append(contentsOf: remote)
      albums = list
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

/// TV 全屏音乐播放器与同步滚动 LRC 歌词界面。
struct TVFullScreenMusicPlayerView: View {
  @ObservedObject private var controller = TVMusicPlayerController.shared
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var vinylRotation: Double = 0

  var body: some View {
    let track = controller.currentTrack
    let activeLyricIdx = TVLyricsParser.activeIndex(in: controller.lyrics, at: controller.currentTimeSec)

    ZStack {
      // 动态模糊封面氛围背景
      TVRemoteImage(
        url: TVMediaAPI.imageURL(raw: track?.coverURL, maxWidth: 960),
        authToken: session.activeToken,
        instanceOrigin: session.activeOrigin,
        fallbackIcon: "music.note"
      )
      .ignoresSafeArea()
      .blur(radius: 68)
      .overlay(Color.black.opacity(0.62).ignoresSafeArea())

      VStack(spacing: 36) {
        // 顶部返回与音频路由徽标
        HStack {
          Button {
            controller.dismissPlayer()
          } label: {
            Label("收起", systemImage: "chevron.down")
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))

          Spacer()
          TVBadge(text: controller.routeLabel, systemImage: "waveform", tone: .info)
        }

        // 主体左右分栏：左侧封面 + 播控，右侧同步歌词
        HStack(alignment: .center, spacing: 84) {
          VStack(spacing: 30) {
            ZStack {
              RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(Color.black.opacity(0.35))
                .shadow(color: .black.opacity(0.55), radius: 42, y: 20)
              TVRemoteImage(
                url: TVMediaAPI.imageURL(raw: track?.coverURL, maxWidth: 720),
                authToken: session.activeToken,
                instanceOrigin: session.activeOrigin,
                fallbackIcon: "music.note"
              )
              .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            }
            .frame(width: 470, height: 470)
            .scaleEffect(controller.isPlaying ? 1.0 : 0.94)
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: controller.isPlaying)

            VStack(spacing: 8) {
              Text(track?.title ?? "未在播放")
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
              Text("\(track?.artist ?? "") · \(track?.album ?? "")")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.72))
                .lineLimit(1)
            }

            // 进度条
            VStack(spacing: 8) {
              GeometryReader { geo in
                let ratio = controller.durationSec > 0 ? min(1, controller.currentTimeSec / controller.durationSec) : 0
                ZStack(alignment: .leading) {
                  Capsule().fill(Color.white.opacity(0.22))
                  Capsule().fill(Color.white)
                    .frame(width: max(8, geo.size.width * ratio))
                }
              }
              .frame(height: 6)

              HStack {
                Text(TVFormatters.duration(seconds: Int(controller.currentTimeSec)))
                Spacer()
                Text(TVFormatters.duration(seconds: Int(controller.durationSec)))
              }
              .font(.system(size: 17, design: .monospaced))
              .foregroundStyle(Color.white.opacity(0.68))
            }
            .frame(width: 470)

            // 播控按钮
            HStack(spacing: 24) {
              Button {
                controller.previousTrack()
              } label: {
                Image(systemName: "backward.fill")
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 14))

              Button {
                controller.togglePlayPause()
              } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                  .font(.system(size: 28, weight: .bold))
              }
              .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 34, verticalPadding: 18))

              Button {
                controller.nextTrack()
              } label: {
                Image(systemName: "forward.fill")
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 14))

              Button {
                controller.repeatEnabled.toggle()
              } label: {
                Image(systemName: controller.repeatEnabled ? "repeat.1" : "repeat")
              }
              .buttonStyle(
                TVPillButtonStyle(
                  variant: controller.repeatEnabled ? .selected : .glass,
                  horizontalPadding: 20,
                  verticalPadding: 14
                )
              )
            }
          }
          .frame(width: 500)

          // 右侧同步滚动 LRC 歌词
          VStack(alignment: .leading, spacing: 18) {
            if let statusText = controller.statusText {
              TVBadge(text: statusText, tone: .warning)
            }
            if controller.lyrics.isEmpty {
              VStack(alignment: .leading, spacing: 12) {
                Text("暂无同步歌词")
                  .font(.system(size: 36, weight: .bold))
                  .foregroundStyle(Color.white.opacity(0.70))
                Text("正在享受纯净无损音频体验")
                  .font(.system(size: 22))
                  .foregroundStyle(Color.white.opacity(0.45))
              }
            } else {
              ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                  VStack(alignment: .leading, spacing: 26) {
                    ForEach(Array(controller.lyrics.enumerated()), id: \.element.id) { idx, line in
                      let isActive = idx == activeLyricIdx
                      Text(line.text)
                        .font(.system(size: isActive ? 38 : 28, weight: isActive ? .bold : .medium))
                        .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.38))
                        .lineLimit(2)
                        .id(line.id)
                        .animation(.easeOut(duration: 0.25), value: activeLyricIdx)
                    }
                  }
                  .padding(.vertical, 140)
                }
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
      .padding(.horizontal, 90)
      .padding(.vertical, 54)
    }
    .onExitCommand {
      controller.dismissPlayer()
    }
  }
}
