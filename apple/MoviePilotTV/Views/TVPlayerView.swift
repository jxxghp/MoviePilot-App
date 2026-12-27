import AetherEngine
import Combine
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 只累计连续播放的媒体时间。缓冲、暂停和跳转均不能算作黑屏。
struct TVFirstFrameMonitor {
  private var previous: Double?
  private var elapsed: Double = 0

  /// 一次起播只触发一次。切换引擎时由控制器创建新的监测器。
  mutating func timedOut(at time: Double, playing: Bool, rendered: Bool) -> Bool {
    guard !rendered, playing, time.isFinite else {
      previous = nil
      elapsed = 0
      return false
    }
    defer { previous = time }
    guard let previous else { return false }
    let delta = time - previous
    guard delta >= 0, delta <= 1 else {
      elapsed = 0
      return false
    }
    elapsed += delta
    return elapsed >= 2 && elapsed - delta < 2
  }
}

/// TV 全屏视频播放器控制器：
/// - 底层复用 `AetherEngine` + `AetherPlayerView` + `AetherSubtitleOverlayView` + `LoopbackAuthProxy`；
/// - 路由复用 `PlaybackRouteResolver`（STRM 直链 → 局域网直连 → 外网直连 → 后台中转）；
/// - 弹幕复用 `DanmakuOverlayView`（独立透明叠加层，不拦截遥控器焦点）。
@MainActor
final class TVVideoPlayerController: ObservableObject {
  @Published private(set) var title: String = ""
  @Published private(set) var subtitle: String?
  @Published private(set) var routeLabel: String = "解析路由…"
  @Published private(set) var isPlaying = false
  @Published private(set) var isBuffering = true
  @Published private(set) var errorMessage: String?
  @Published private(set) var currentTimeSec: Double = 0
  @Published private(set) var durationSec: Double = 0
  @Published private(set) var chapters: [TVPlaybackChapter] = []
  @Published private(set) var audioTracks: [EngineTrack] = []
  @Published private(set) var subtitleTracks: [EngineTrack] = []
  @Published private(set) var videoSpecSummary: String = ""
  @Published private(set) var danmakuCount: Int = 0
  @Published private(set) var danmakuAvailable = false
  @Published var danmakuVisible = true
  @Published var aspectFill = false
  @Published var upNextSecondsLeft: Int?

  private(set) var engine: AetherEngine?
  private var proxy: LoopbackAuthProxy?
  private weak var videoView: AetherPlayerView?
  private var subtitleOverlay: AetherSubtitleOverlayView?
  private var danmakuOverlay: DanmakuOverlayView?
  private var subscriptions: Set<AnyCancellable> = []
  private var clockTimer: Timer?
  private var progressReportTimer: Timer?
  private var loadTask: Task<Void, Never>?
  private var progressReportTask: Task<Void, Never>?

  private var currentRequest: TVPlaybackRequest?
  private var currentStreamInfo: TVStreamInfoDTO?
  private var currentRoutePlan: PlaybackRoutePlan?
  private var fallbackIndex = 0
  private var firstFrame = TVFirstFrameMonitor()
  private var hasReportedStart = false
  private var didStop = false
  private var lastReportedEvent: String = ""
  private var progressSequence = 0
  var onRequestNextEpisode: (() -> Void)?

  var currentChapterTitle: String? {
    let ms = Int(currentTimeSec * 1000)
    var found: String?
    for ch in chapters {
      if ch.startMs <= ms { found = ch.title } else { break }
    }
    return found
  }

  /// 切集前结束旧会话并清理时间轴，避免沿用上集的断点和轨道。
  func start(request: TVPlaybackRequest) {
    stop()
    didStop = false
    currentRequest = request
    currentStreamInfo = nil
    videoSpecSummary = ""
    danmakuCount = 0
    danmakuAvailable = false
    currentTimeSec = 0
    durationSec = 0
    audioTracks = []
    subtitleTracks = []
    chapters = []
    lastReportedEvent = ""
    title = request.title
    subtitle = request.subtitle
    danmakuVisible = TVPreferencesStore.shared.danmakuEnabled
    isBuffering = true
    errorMessage = nil
    upNextSecondsLeft = nil
    hasReportedStart = false
    fallbackIndex = 0
    firstFrame = TVFirstFrameMonitor()
    progressSequence = 0

    loadTask = Task { await resolveAndLoad(request: request) }
  }

  /// 关联画面、字幕和弹幕视图，并在重建视图时恢复渲染。
  func attachOverlays(
    container: UIView,
    videoView: AetherPlayerView,
    subtitles: AetherSubtitleOverlayView,
    danmaku: DanmakuOverlayView
  ) {
    self.videoView = videoView
    self.subtitleOverlay = subtitles
    self.danmakuOverlay = danmaku
    if let engine {
      engine.bind(view: videoView)
    }
    danmaku.applyPreferences(makeDanmakuPrefs())
  }

  /// 把当前播放引擎绑定到电视画面。
  func bindView(_ view: AetherPlayerView) {
    engine?.bind(view: view)
  }

  /// 同步遥控器的播放状态与进度上报。
  func togglePlayPause() {
    guard let engine else { return }
    if isPlaying {
      engine.pause()
      isPlaying = false
      reportProgress(event: "paused")
    } else {
      engine.play()
      isPlaying = true
      reportProgress(event: "resumed")
    }
  }

  /// 按遥控器步长调整进度。
  func seek(by seconds: Double) {
    guard let engine, durationSec > 0 else { return }
    let target = max(0, min(durationSec, currentTimeSec + seconds))
    currentTimeSec = target
    Task {
      await engine.seek(to: target)
      danmakuOverlay?.syncPlayback(
        positionMs: Int(target * 1000), isPlaying: isPlaying, playbackRate: 1.0)
    }
  }

  /// 跳至指定章节或进度。
  func seek(toSeconds target: Double) {
    guard let engine, durationSec > 0 else { return }
    let clamped = max(0, min(durationSec, target))
    currentTimeSec = clamped
    Task {
      await engine.seek(to: clamped)
      danmakuOverlay?.syncPlayback(
        positionMs: Int(clamped * 1000), isPlaying: isPlaying, playbackRate: 1.0)
    }
  }

  /// 切换引擎内的音轨。
  func selectAudioTrack(id: String) {
    guard let idx = Int(id), let engine else { return }
    engine.selectAudioTrack(index: idx)
    refreshTracks()
  }

  /// 切换字幕，空标识表示关闭。
  func selectSubtitleTrack(id: String?) {
    guard let engine else { return }
    if let id, let idx = Int(id) {
      engine.selectSubtitleTrack(index: idx)
    } else {
      engine.clearSubtitle()
    }
    refreshTracks()
  }

  /// 切换适应屏幕和铺满屏幕。
  func toggleAspectFill() {
    aspectFill.toggle()
    engine?.videoGravity = aspectFill ? .resizeAspectFill : .resizeAspect
  }

  /// 切换弹幕并持久化选择。
  func toggleDanmaku() {
    danmakuVisible.toggle()
    TVPreferencesStore.shared.danmakuEnabled = danmakuVisible
    danmakuOverlay?.applyPreferences(makeDanmakuPrefs())
  }

  /// 退出、换集时先保留停止位置，再关闭视频和环回代理。
  func stop() {
    guard !didStop else { return }
    didStop = true
    loadTask?.cancel()
    loadTask = nil
    clockTimer?.invalidate()
    clockTimer = nil
    progressReportTimer?.invalidate()
    progressReportTimer = nil
    if hasReportedStart {
      reportProgress(event: "stopped")
      NotificationCenter.default.post(name: .moviePilotPlaybackDidStop, object: nil)
    }
    subscriptions.removeAll()
    danmakuOverlay?.stopAndClear()
    subtitleOverlay?.releaseFonts()
    engine?.stop()
    engine = nil
    proxy?.close()
    proxy = nil
    isPlaying = false
  }

  /// 获取播放会话并依次尝试直连与中转。
  private func resolveAndLoad(request: TVPlaybackRequest) async {
    guard let api = TVMediaAPI.current() else {
      errorMessage = "未连接到 MoviePilot 实例"
      isBuffering = false
      return
    }
    do {
      let info = try await api.fetchStreamInfo(itemID: request.itemID, server: request.server)
      guard !Task.isCancelled else { return }
      currentStreamInfo = info
      chapters = info.chapters ?? []
      if let d = info.durationMs, d > 0 {
        durationSec = Double(d) / 1000.0
      }

      // 构建路由候选并通过 PlaybackRouteResolver 并发探测
      var candidates = info.playbackRoutes ?? []
      if candidates.isEmpty {
        if let strm = info.strmURL, !strm.isEmpty {
          candidates.append(
            PlaybackRouteCandidate(
              kind: .strmDirect, url: strm, probeUrl: nil, headers: [:], priority: 10,
              requiresSameOriginAuth: false))
        }
        if let content = info.contentURL, !content.isEmpty {
          candidates.append(
            PlaybackRouteCandidate(
              kind: .mpProxy, url: content, probeUrl: nil, headers: [:], priority: 100,
              requiresSameOriginAuth: true))
        }
      }

      let prefs = TVPreferencesStore.shared
      let plan = await PlaybackRouteResolver.shared.resolve(
        server: info.server ?? request.server,
        routes: candidates,
        preferStrmDirect: prefs.preferStrmDirect,
        preferServerDirect: prefs.preferServerDirect
      )
      guard !Task.isCancelled else { return }
      currentRoutePlan = plan
      let startSec = info.resumeSeconds(fallbackMs: request.startPositionMs)
      currentTimeSec = startSec

      // 并行异步拉取弹幕，绝不阻塞视频首帧起播
      if info.danmakuEnabled == true {
        Task { [weak self] in
          guard let timeline = await api.fetchDanmakuTimeline(for: info),
            let self, !Task.isCancelled, !self.didStop, self.currentRequest?.id == request.id
          else { return }
          self.danmakuAvailable = !timeline.items.isEmpty
          self.danmakuCount = timeline.items.count
          self.danmakuOverlay?.load(
            timeline: timeline, currentPositionMs: Int(self.currentTimeSec * 1000))
        }
      }

      let orderedRoutes: [PlaybackRouteCandidate]
      if let plan {
        orderedRoutes = [plan.active] + plan.fallbacks
      } else {
        orderedRoutes = candidates
      }
      guard !orderedRoutes.isEmpty else {
        errorMessage = "未找到可用的播放流地址"
        isBuffering = false
        return
      }
      await openRoute(orderedRoutes[0], startSec: startSec, allRoutes: orderedRoutes)
    } catch {
      guard !Task.isCancelled else { return }
      errorMessage = "无法解析播放流：\(error.localizedDescription)"
      isBuffering = false
    }
  }

  /// 只向当前 MoviePilot 实例传递资源凭据，字幕文件格式从后端标识推断。
  private func externalSubtitles() -> [ExternalSubtitleTrack] {
    guard let base = TVSessionManager.shared.activeServerAddress?.url,
      let origin = TVSessionManager.shared.activeOrigin else { return [] }
    return (currentStreamInfo?.subtitles ?? []).compactMap { sub in
      guard let raw = sub.url, !raw.isEmpty, let url = URL(string: raw, relativeTo: base)?.absoluteURL,
        WebOrigin(url: url) == origin else { return nil }
      var headers: [String: String] = [:]
      if let token = TVSessionManager.shared.activeToken { headers["Authorization"] = "Bearer \(token)" }
      if let cookie = TVSessionManager.shared.currentResourceCookieHeader(for: url) { headers["Cookie"] = cookie }
      let ext = (sub.id as NSString).pathExtension
      return ExternalSubtitleTrack(url: url, name: sub.label, language: sub.language,
        httpHeaders: headers, formatHint: ext.isEmpty ? nil : ext)
    }
  }

  /// 按候选顺序起播，每次只保留当前路由的解码器和代理；硬解失败时先在当前路由自动回退软解重试一次。
  private func openRoute(
    _ route: PlaybackRouteCandidate,
    startSec: Double,
    allRoutes: [PlaybackRouteCandidate],
    forceSoftware: Bool = false
  ) async {
    guard !didStop, !Task.isCancelled else { return }
    let attempt = fallbackIndex
    let prepared = await PlaybackRouteResolver.shared.preparePlayableTarget(
      for: route, server: currentStreamInfo?.server ?? currentRequest?.server)
    guard !didStop, !Task.isCancelled, attempt == fallbackIndex else { return }
    guard let prepared else {
      tryFallback(allRoutes: allRoutes, startSec: startSec)
      return
    }
    let useSoftware = forceSoftware || TVPreferencesStore.shared.forceSoftwareDecoding
    let url = prepared.url
    routeLabel = route.kind.labelKey

    var headers = prepared.headers
    let needsInstanceAuth =
      route.requiresSameOriginAuth || route.kind == .mpProxy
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
    }

    do {
      proxy?.close()
      proxy = nil
      let playbackURL: URL
      if !url.isFileURL && !headers.isEmpty {
        let lp = try LoopbackAuthProxy(
          target: url,
          headers: headers,
          isoImage: false,
          allowSelfSignedTLS: TVSessionManager.shared.allowsPlaybackTrust(for: url)
        )
        proxy = lp
        playbackURL = try await Task.detached { try lp.start() }.value
      } else {
        playbackURL = url
      }

      guard !didStop, !Task.isCancelled, attempt == fallbackIndex else { return }
      let eng = try AetherEngine()
      eng.videoGravity = aspectFill ? .resizeAspectFill : .resizeAspect
      self.engine = eng
      if let videoView {
        eng.bind(view: videoView)
      }
      bindEngineEvents(eng, allRoutes: allRoutes, startSec: startSec, software: useSoftware)

      // LoopbackAuthProxy 已负责同源头注入，仅直连非代理地址时再透传 options.httpHeaders
      var options = LoadOptions(audioOnly: false)
      options.autoplay = true
      options.preferredDecodePath = useSoftware ? .software : .automatic
      options.prepareNativeSubtitles = true
      options.externalSubtitles = externalSubtitles()
      if proxy == nil {
        options.httpHeaders = headers
      }
      options.forwardBufferSegments = TVPreferencesStore.shared.useLargeBuffer ? 25 : nil
      let targetForEngine = (proxy != nil) ? playbackURL : url
      try await eng.load(url: targetForEngine, startPosition: startSec > 1 ? startSec : nil, options: options)
      guard !Task.isCancelled, engine === eng, !didStop else { return }
      eng.play()
      isBuffering = false
      refreshTracks()
      startTimers(allRoutes: allRoutes, startSec: startSec, software: useSoftware)
      if !hasReportedStart {
        hasReportedStart = true
        reportProgress(event: "started")
      }
    } catch {
      guard !Task.isCancelled, attempt == fallbackIndex, !didStop else { return }
      // 网络和代理准备失败时更换线路，只有进入解码器后才允许同路软解重试。
      let canRetry = engine != nil && !(error is URLError) && !useSoftware
      tryFallback(allRoutes: allRoutes, startSec: startSec, retrySoftware: canRetry)
    }
  }

  /// 先取消旧任务、订阅和定时器，避免状态回调与 load 抛错同时推进候选。
  private func tryFallback(
    allRoutes: [PlaybackRouteCandidate], startSec: Double, retrySoftware: Bool = false
  ) {
    guard !didStop, allRoutes.indices.contains(fallbackIndex) else { return }
    loadTask?.cancel()
    clockTimer?.invalidate()
    progressReportTimer?.invalidate()
    subscriptions.removeAll()
    engine?.stop()
    engine = nil
    proxy?.close()
    proxy = nil
    firstFrame = TVFirstFrameMonitor()
    isPlaying = false
    isBuffering = true
    if !retrySoftware {
      let failedURL = allRoutes[fallbackIndex].url
      if let server = currentStreamInfo?.server ?? currentRequest?.server {
        Task { await PlaybackRouteResolver.shared.markRouteFailed(server: server, url: failedURL) }
      }
      fallbackIndex += 1
    }
    guard fallbackIndex < allRoutes.count else {
      errorMessage = "无法加载视频，请检查播放线路和片源格式"
      isBuffering = false
      return
    }
    let next = allRoutes[fallbackIndex]
    loadTask = Task {
      await openRoute(next, startSec: startSec, allRoutes: allRoutes, forceSoftware: retrySoftware)
    }
  }

  /// 只响应当前引擎的事件，防止切集后迟到的错误改变新会话。
  private func bindEngineEvents(
    _ eng: AetherEngine,
    allRoutes: [PlaybackRouteCandidate],
    startSec: Double,
    software: Bool
  ) {
    subscriptions.removeAll()
    eng.$state
      .receive(on: DispatchQueue.main)
      .sink { [weak self, weak eng] st in
        guard let self, let eng, self.engine === eng, !self.didStop else { return }
        switch st {
        case .playing:
          self.isPlaying = true
          self.isBuffering = false
          self.refreshSpecSummary()
        case .paused:
          self.isPlaying = false
          self.isBuffering = false
        case .loading, .seeking:
          self.isBuffering = true
        case .ended:
          self.isPlaying = false
          if self.durationSec > 0 { self.currentTimeSec = self.durationSec }
          self.reportProgress(event: "stopped")
          self.hasReportedStart = false
          if TVPreferencesStore.shared.autoPlayNextEpisode {
            self.onRequestNextEpisode?()
          }
        case .error:
          let starting = !eng.hasFirstFrameReadyForDisplay || !self.hasReportedStart
            || self.currentTimeSec <= startSec + 2
          if starting || !software {
            let resume = self.hasReportedStart ? self.currentTimeSec : startSec
            self.tryFallback(allRoutes: allRoutes, startSec: resume, retrySoftware: !software)
          } else {
            self.errorMessage = "播放中断，请重试"
            self.isPlaying = false
            self.isBuffering = false
          }
        default:
          break
        }
      }
      .store(in: &subscriptions)

    eng.$audioTracks.combineLatest(eng.$subtitleTracks)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _, _ in self?.refreshTracks() }
      .store(in: &subscriptions)

    Publishers.CombineLatest3(eng.$subtitleCues, eng.clock.$sourceTime, eng.clock.$currentTime)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] cues, sourceTime, currentTime in
        guard let self, let overlay = self.subtitleOverlay else { return }
        let isSidecar = eng.subtitleTracks.contains {
          $0.isExternal && $0.id == eng.activeSubtitleTrackIndex
        }
        let t = isSidecar ? currentTime : sourceTime
        overlay.render(cues.filter { $0.startTime <= t && t < $0.endTime })
      }
      .store(in: &subscriptions)
  }

  /// 将引擎轨道映射到遥控器菜单。
  private func refreshTracks() {
    guard let eng = engine else { return }
    audioTracks = eng.audioTracks.map {
      EngineTrack(
        id: String($0.id), label: $0.name, language: $0.language,
        isSelected: $0.id == eng.activeAudioTrackIndex)
    }
    subtitleTracks = eng.subtitleTracks.map {
      EngineTrack(
        id: String($0.id), label: $0.name, language: $0.language,
        isSelected: $0.id == eng.activeSubtitleTrackIndex)
    }
  }

  /// 根据实际解码信息更新画质标识。
  private func refreshSpecSummary() {
    guard let eng = engine else { return }
    var parts: [String] = []
    if eng.sourceVideoWidth > 0 && eng.sourceVideoHeight > 0 {
      parts.append("\(eng.sourceVideoWidth)×\(eng.sourceVideoHeight)")
    }
    if let codec = eng.sourceVideoCodecName { parts.append(codec.uppercased()) }
    switch eng.sourceVideoFormat {
    case .dolbyVision: parts.append("Dolby Vision")
    case .hdr10: parts.append("HDR10")
    case .hdr10Plus: parts.append("HDR10+")
    case .hlg: parts.append("HLG")
    case .sdr: break
    }
    videoSpecSummary = parts.joined(separator: " · ")
  }

  /// 路由内重试复用同一个播放会话，不重复发送 started。
  private func startTimers(allRoutes: [PlaybackRouteCandidate], startSec: Double, software: Bool) {
    clockTimer?.invalidate()
    clockTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self, weak engine] _ in
      Task { @MainActor in
        guard let self, let eng = engine, self.engine === eng, !self.didStop else { return }
        if self.firstFrame.timedOut(
          at: eng.currentTime, playing: self.isPlaying && !self.isBuffering,
          rendered: eng.hasFirstFrameReadyForDisplay)
        {
          self.tryFallback(allRoutes: allRoutes, startSec: startSec, retrySoftware: !software)
          return
        }
        self.currentTimeSec = eng.currentTime
        if eng.duration > 0 { self.durationSec = eng.duration }
        self.danmakuOverlay?.syncPlayback(
          positionMs: Int(self.currentTimeSec * 1000),
          isPlaying: self.isPlaying,
          playbackRate: 1.0
        )
        // 片尾 30 秒倒计时连播提示
        if let req = self.currentRequest, req.currentIndex + 1 < req.queue.count,
          self.durationSec > 60
        {
          let remain = Int((self.durationSec - self.currentTimeSec).rounded())
          if remain > 0 && remain <= 30 && TVPreferencesStore.shared.autoPlayNextEpisode {
            self.upNextSecondsLeft = remain
          } else {
            self.upNextSecondsLeft = nil
          }
        }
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

  /// 在当前账号和媒体会话中串行上报，切集后仍保留上一集的停止位置。
  private func reportProgress(event: String) {
    guard hasReportedStart, let req = currentRequest, let api = TVMediaAPI.current() else { return }
    guard let server = currentStreamInfo?.server ?? req.server else { return }
    guard event != lastReportedEvent || event == "playing" else { return }
    lastReportedEvent = event
    progressSequence += 1
    let sequence = progressSequence
    let itemID = currentStreamInfo?.itemID ?? req.itemID
    let sessionID = currentStreamInfo?.playSessionID
    let mediaSourceID = currentStreamInfo?.mediaSourceID
    let positionMs = max(0, Int(currentTimeSec * 1000))
    let durationMs = max(0, Int(durationSec * 1000))
    let previous = progressReportTask
    let task = Task { @MainActor in
      await previous?.value
      await api.reportPlaybackProgress(
        event: event,
        itemID: itemID,
        server: server,
        playSessionID: sessionID,
        mediaSourceID: mediaSourceID,
        positionMs: positionMs,
        durationMs: durationMs,
        isPaused: event == "paused",
        seq: sequence
      )
    }
    progressReportTask = task
  }

  /// 读取当前账号的弹幕显示偏好。
  private func makeDanmakuPrefs() -> DanmakuPreferencesStore {
    let store = DanmakuPreferencesStore.shared
    store.enabled = danmakuVisible
    return store
  }
}

/// 将 AetherEngine 渲染视图、字幕叠加层和弹幕叠加层整合到 SwiftUI。
private struct TVPlayerSurfaceContainer: UIViewRepresentable {
  let controller: TVVideoPlayerController

  func makeUIView(context: Context) -> UIView {
    let container = UIView(frame: .zero)
    container.backgroundColor = .black

    let videoView = AetherPlayerView(frame: container.bounds)
    videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    videoView.isUserInteractionEnabled = false
    container.addSubview(videoView)

    let subtitles = AetherSubtitleOverlayView(frame: container.bounds)
    subtitles.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    container.addSubview(subtitles)

    let danmaku = DanmakuOverlayView(frame: container.bounds)
    danmaku.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    container.addSubview(danmaku)

    controller.attachOverlays(
      container: container,
      videoView: videoView,
      subtitles: subtitles,
      danmaku: danmaku
    )
    return container
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    if let videoView = uiView.subviews.first as? AetherPlayerView {
      controller.bindView(videoView)
    }
  }
}

/// TV 全屏播放器界面：纯净无框顶部信息条 + 章节进度轨 + tvOS Info Shelf 抽屉。
struct TVPlayerView: View {
  enum ShelfTab: String, CaseIterable, Identifiable {
    case info = "信息"
    case tracks = "音轨与字幕"
    case episodes = "选集"
    case danmaku = "弹幕"
    var id: String { rawValue }
  }

  @State private var request: TVPlaybackRequest
  let onClose: () -> Void

  @StateObject private var controller = TVVideoPlayerController()
  @State private var showHUD = true
  @State private var showShelf = false
  @State private var activeShelfTab: ShelfTab = .info
  @State private var hudHideTask: Task<Void, Never>?

  init(request: TVPlaybackRequest, onClose: @escaping () -> Void) {
    _request = State(initialValue: request)
    self.onClose = onClose
  }

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()

      TVPlayerSurfaceContainer(controller: controller)
        .ignoresSafeArea()

      if controller.isBuffering && controller.errorMessage == nil {
        ProgressView()
          .scaleEffect(1.4)
          .tint(.white)
      }

      if let error = controller.errorMessage {
        TVEmptyStateView(
          icon: "play.slash",
          title: "播放出错",
          message: error,
          actionTitle: "返回",
          actionVariant: .glass
        ) {
          controller.stop()
          onClose()
        }
        .background(Color.black.opacity(0.75))
      }

      if showHUD {
        hudOverlay
          .transition(.opacity)
      }

      // 片尾自动连播倒计时提示卡
      if let left = controller.upNextSecondsLeft,
        request.currentIndex + 1 < request.queue.count
      {
        let nextItem = request.queue[request.currentIndex + 1]
        VStack {
          Spacer()
          HStack {
            Spacer()
            Button {
              playQueueItem(at: request.currentIndex + 1)
            } label: {
              HStack(spacing: 16) {
                Image(systemName: "play.fill")
                  .font(.system(size: 20, weight: .bold))
                VStack(alignment: .leading, spacing: 3) {
                  Text("下一集 · \(left) 秒后")
                    .font(.system(size: 15, weight: .medium))
                    .opacity(0.72)
                  Text(nextItem.title)
                    .font(.system(size: 20, weight: .semibold))
                    .lineLimit(1)
                }
              }
              .padding(.horizontal, 26)
              .padding(.vertical, 18)
            }
            .buttonStyle(TVGlassRowButtonStyle(cornerRadius: 22, focusScale: 1.04))
          }
          .padding(.trailing, 80)
          .padding(.bottom, showShelf ? 360 : 180)
        }
      }
    }
    .onAppear {
      controller.onRequestNextEpisode = {
        if request.currentIndex + 1 < request.queue.count {
          playQueueItem(at: request.currentIndex + 1)
        }
      }
      controller.start(request: request)
      scheduleHUDHide()
    }
    .onDisappear {
      hudHideTask?.cancel()
      controller.stop()
    }
    .onPlayPauseCommand {
      controller.togglePlayPause()
      revealHUD()
    }
    .onExitCommand {
      if showShelf {
        withAnimation { showShelf = false }
      } else {
        controller.stop()
        onClose()
      }
    }
    .onMoveCommand { direction in
      revealHUD()
      switch direction {
      case .left:
        if !showShelf { controller.seek(by: -10) }
      case .right:
        if !showShelf { controller.seek(by: 10) }
      case .down, .up:
        if !showShelf {
          withAnimation(.easeInOut(duration: 0.22)) { showShelf = true }
        }
      @unknown default:
        break
      }
    }
  }

  private var hudOverlay: some View {
    VStack {
      // 顶部纯净无框标题 + 路由角标 + 预计结束时间
      HStack(alignment: .top) {
        HStack(spacing: 18) {
          Button {
            controller.stop()
            onClose()
          } label: {
            Image(systemName: "chevron.left")
              .font(.system(size: 24, weight: .semibold))
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 12))

          VStack(alignment: .leading, spacing: 6) {
            Text(controller.title)
              .font(.system(size: 30, weight: .bold))
              .foregroundStyle(.white)
              .lineLimit(1)
            HStack(spacing: 12) {
              HStack(spacing: 6) {
                Circle()
                  .fill(Color(hex: 0x75E6A3))
                  .frame(width: 7, height: 7)
                Text(controller.routeLabel)
                  .font(.system(size: 16, weight: .semibold))
                  .foregroundStyle(Color(hex: 0xC6F6D8))
              }
              if !controller.videoSpecSummary.isEmpty {
                Text("·")
                  .foregroundStyle(Color.white.opacity(0.36))
                Text(controller.videoSpecSummary)
                  .font(.system(size: 16, weight: .medium))
                  .foregroundStyle(Color.white.opacity(0.76))
              }
            }
          }
        }
        Spacer()
        VStack(alignment: .trailing, spacing: 4) {
          Text(TVFormatters.clockTime())
            .font(.system(size: 26, weight: .semibold))
            .foregroundStyle(.white)
            .monospacedDigit()
          if controller.durationSec > controller.currentTimeSec {
            let remain = Int(controller.durationSec - controller.currentTimeSec)
            Text("预计 \(TVFormatters.clockTime(addingSeconds: remain)) 结束")
              .font(.system(size: 16))
              .foregroundStyle(Color.white.opacity(0.68))
              .monospacedDigit()
          }
        }
      }
      .padding(.horizontal, 80)
      .padding(.top, 50)
      .padding(.bottom, 30)
      .background(
        LinearGradient(
          stops: [
            .init(color: Color.black.opacity(0.76), location: 0.0),
            .init(color: Color.black.opacity(0.42), location: 0.52),
            .init(color: .clear, location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
      )

      Spacer()

      // 底部章节进度条 + Info Shelf
      VStack(alignment: .leading, spacing: 20) {
        progressBarWithChapters

        if showShelf {
          infoShelf
        } else {
          HStack {
            Text("按遥控器 ↑/↓ 展开信息、音轨字幕、选集与弹幕")
              .font(.system(size: 17))
              .foregroundStyle(Color.white.opacity(0.60))
            Spacer()
            Button {
              withAnimation { showShelf = true }
            } label: {
              Label("展开信息面板", systemImage: "chevron.up")
            }
            .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 10))
          }
        }
      }
      .padding(.horizontal, 80)
      .padding(.bottom, 50)
      .padding(.top, 48)
      .background(
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0.0),
            .init(color: Color.black.opacity(0.44), location: 0.48),
            .init(color: Color.black.opacity(0.80), location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
      )
    }
  }

  private var progressBarWithChapters: some View {
    VStack(spacing: 8) {
      HStack {
        Text(TVFormatters.duration(seconds: Int(controller.currentTimeSec)))
          .font(.system(size: 20, weight: .medium, design: .monospaced))
          .foregroundStyle(.white)
        if let ch = controller.currentChapterTitle {
          Text("· \(ch)")
            .font(.system(size: 18))
            .foregroundStyle(Color.white.opacity(0.72))
        }
        Spacer()
        Text(TVFormatters.duration(seconds: Int(controller.durationSec)))
          .font(.system(size: 20, weight: .medium, design: .monospaced))
          .foregroundStyle(Color.white.opacity(0.78))
      }

      GeometryReader { geo in
        let ratio = controller.durationSec > 0 ? min(1, controller.currentTimeSec / controller.durationSec) : 0
        ZStack(alignment: .leading) {
          Capsule().fill(Color.white.opacity(0.24)).frame(height: 8)
          Capsule().fill(Color.white).frame(width: max(8, geo.size.width * ratio), height: 8)
          if controller.durationSec > 0 {
            ForEach(controller.chapters, id: \.startMs) { ch in
              let pos = min(1, max(0, Double(ch.startMs) / 1000.0 / controller.durationSec))
              Circle()
                .fill(Color.white.opacity(0.9))
                .frame(width: 8, height: 8)
                .offset(x: geo.size.width * pos - 4)
            }
          }
        }
      }
      .frame(height: 10)
    }
  }

  private var infoShelf: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(spacing: 12) {
        HStack(spacing: 4) {
          ForEach(ShelfTab.allCases) { tab in
            if tab == .episodes && request.queue.count <= 1 { EmptyView() }
            else if tab == .danmaku && !controller.danmakuAvailable { EmptyView() }
            else {
              Button(tab.rawValue) { activeShelfTab = tab }
                .buttonStyle(
                  TVTabItemButtonStyle(
                    isSelected: activeShelfTab == tab,
                    horizontalPadding: 20,
                    verticalPadding: 9
                  )
                )
            }
          }
        }
        .padding(4)
        .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.08, rimOpacity: 0.22, shadowOpacity: 0.22)
        Spacer()
        Button("收起") {
          withAnimation { showShelf = false }
        }
        .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 10))
      }

      switch activeShelfTab {
      case .info:
        HStack(spacing: 24) {
          VStack(alignment: .leading, spacing: 8) {
            Text(controller.title)
              .font(.system(size: 24, weight: .bold))
              .foregroundStyle(.white)
            if let sub = controller.subtitle, !sub.isEmpty {
              Text(sub)
                .font(.system(size: 19))
                .foregroundStyle(Color.white.opacity(0.72))
            }
          }
          Spacer()
          Button(controller.aspectFill ? "画面：铺满裁剪" : "画面：等比适应") {
            controller.toggleAspectFill()
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 10))
          Button(controller.isPlaying ? "暂停" : "播放") {
            controller.togglePlayPause()
          }
          .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 26, verticalPadding: 10))
        }

      case .tracks:
        HStack(alignment: .top, spacing: 36) {
          VStack(alignment: .leading, spacing: 10) {
            Text("音轨")
              .font(.system(size: 18, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.65))
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 10) {
                ForEach(controller.audioTracks) { t in
                  Button(t.label) { controller.selectAudioTrack(id: t.id) }
                    .buttonStyle(
                      TVPillButtonStyle(
                        variant: t.isSelected ? .selected : .glass,
                        horizontalPadding: 20,
                        verticalPadding: 9
                      )
                    )
                }
              }
            }
          }
          VStack(alignment: .leading, spacing: 10) {
            Text("字幕")
              .font(.system(size: 18, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.65))
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 10) {
                Button("关闭") { controller.selectSubtitleTrack(id: nil) }
                  .buttonStyle(
                    TVPillButtonStyle(
                      variant: controller.subtitleTracks.contains(where: \.isSelected) ? .glass : .selected,
                      horizontalPadding: 20,
                      verticalPadding: 9
                    )
                  )
                ForEach(controller.subtitleTracks) { t in
                  Button(t.label) { controller.selectSubtitleTrack(id: t.id) }
                    .buttonStyle(
                      TVPillButtonStyle(
                        variant: t.isSelected ? .selected : .glass,
                        horizontalPadding: 20,
                        verticalPadding: 9
                      )
                    )
                }
              }
            }
          }
        }

      case .episodes:
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 16) {
            ForEach(Array(request.queue.enumerated()), id: \.element.id) { idx, item in
              Button(item.subtitle ?? item.title) {
                playQueueItem(at: idx)
              }
              .buttonStyle(
                TVPillButtonStyle(
                  variant: idx == request.currentIndex ? .selected : .glass,
                  horizontalPadding: 22,
                  verticalPadding: 11
                )
              )
            }
          }
        }

      case .danmaku:
        HStack(spacing: 16) {
          Button(controller.danmakuVisible ? "弹幕：已开启" : "弹幕：已关闭") {
            controller.toggleDanmaku()
          }
          .buttonStyle(
            TVPillButtonStyle(
              variant: controller.danmakuVisible ? .selected : .glass,
              horizontalPadding: 24,
              verticalPadding: 10
            )
          )
          TVBadge(text: "已匹配 \(TVFormatters.count(controller.danmakuCount)) 条弹幕", tone: .info)
        }
      }
    }
    .padding(28)
    .tvLiquidGlass(cornerRadius: 28, tintOpacity: 0.14, rimOpacity: 0.28, shadowOpacity: 0.50)
  }

  private func playQueueItem(at idx: Int) {
    guard request.queue.indices.contains(idx) else { return }
    let next = request.queue[idx]
    let updated = TVPlaybackRequest(
      itemID: next.itemID,
      server: next.server,
      title: next.title,
      subtitle: next.subtitle,
      artworkURL: next.artworkURL,
      queue: request.queue,
      currentIndex: idx,
      startPositionMs: 0
    )
    request = updated
    controller.start(request: updated)
    showShelf = false
  }

  private func revealHUD() {
    withAnimation(.easeInOut(duration: 0.18)) { showHUD = true }
    scheduleHUDHide()
  }

  private func scheduleHUDHide() {
    if ProcessInfo.processInfo.environment["MP_TV_KEEP_PLAYER_HUD"] == "1" { return }
    hudHideTask?.cancel()
    hudHideTask = Task {
      try? await Task.sleep(for: .seconds(5.0))
      guard !Task.isCancelled else { return }
      if !showShelf && controller.isPlaying && controller.errorMessage == nil {
        withAnimation(.easeOut(duration: 0.35)) { showHUD = false }
      }
    }
  }
}
