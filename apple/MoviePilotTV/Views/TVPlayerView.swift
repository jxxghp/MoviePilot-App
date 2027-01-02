import AetherEngine
import Combine
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 进入标题与章节面板时优先聚焦当前标题，单标题则定位到正在播放的章节。
enum TVDiscNavigationFocus: Hashable {
  case title(Int)
  case chapter(Int)

  /// 空面板不抢占焦点，标题信息尚未就绪时保留第一个可用选择。
  static func initial(
    titles: [Int], selected: Int?, chapters: [TVPlaybackChapter], positionMs: Int
  ) -> Self? {
    if titles.count > 1 {
      if let selected, titles.contains(selected) { return .title(selected) }
      return .title(titles[0])
    }
    guard !chapters.isEmpty else { return nil }
    return .chapter(chapters.lastIndex(where: { $0.startMs <= positionMs }) ?? 0)
  }
}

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
  @Published private(set) var seekTarget: Double?
  @Published private(set) var preview: UIImage?
  @Published private(set) var previewImageURL: URL?
  @Published private(set) var subtitleDelay = 0
  @Published private(set) var audioDelay = 0
  @Published private(set) var playbackSpeed: Float = 1
  @Published private(set) var secondary: Int?
  private var seekTask: Task<Void, Never>?
  private var previewTask: Task<Void, Never>?
  private var trackMemory: PlaybackTrackMemory?
  private var pickedAudio = false
  private var pickedSubtitle = false
  private var appliedAudio = false
  private var appliedSubtitle = false
  private var routeKind: PlaybackRouteKind?
  private var softwareDecode = false
  private var discSelection = PlaybackDiscSelection()
  private var playingExtra: Bool { discSelection.isExtra }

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
  private weak var suspendedVideo: AetherEngine?
  private var resumeOnActivation = false
  private var restoringVideo = false
  private var progressReportTask: Task<Void, Never>?

  private var currentRequest: TVPlaybackRequest?
  private var currentStreamInfo: TVStreamInfoDTO?
  private var progressAPI: TVMediaAPI?
  private var orderedRoutes: [PlaybackRouteCandidate] = []
  private var fallbackIndex = 0
  private var firstFrame = TVFirstFrameMonitor()
  private var hasReportedStart = false
  private var didStop = false
  private var lastReportedEvent: String = ""
  private var progressSequence = 0
  var onRequestNextEpisode: (() -> Void)?
  /// 单条目直播发现多段分卷时回调，自动补全后续分段队列而不中断当前播放。
  var onExpandMultipartQueue: (([TVPlaybackQueueItem], Int) -> Void)?

  /// 同步外部更新后的分卷队列上下文，保证自动连播倒计时与结束衔接感知到扩展后的队列。
  func updateCurrentRequest(_ updated: TVPlaybackRequest) {
    currentRequest = updated
    if let sub = updated.subtitle, !sub.isEmpty {
      subtitle = sub
    }
  }

  /// 当前播放项与队列下一项是否属于同一作品的分卷，用于自动无感衔接。
  var isNextItemSameMultipartWork: Bool {
    guard let req = currentRequest,
      req.queue.indices.contains(req.currentIndex),
      req.currentIndex + 1 < req.queue.count,
      let groupID = req.queue[req.currentIndex].partGroupID,
      !groupID.isEmpty
    else { return false }
    return req.queue[req.currentIndex + 1].partGroupID == groupID
  }

  var skipWindow: PlaybackSkipWindow? {
    PlaybackSkipWindow.current(
      positionMs: Int(currentTimeSec * 1000),
      chapters: chapters.map { ($0.startMs, $0.title ?? "") })
  }

  var diagnostics: String {
    guard let engine else { return "等待播放引擎" }
    return PlaybackDiagnostic.summary(player: engine, route: routeKind, software: softwareDecode)
  }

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
    pickedAudio = false
    pickedSubtitle = false
    discSelection = PlaybackDiscSelection()
    orderedRoutes = []
    subtitleDelay = 0
    audioDelay = 0
    secondary = nil
    currentStreamInfo = nil
    progressAPI = nil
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
  private var playbackControl: LocalPlaybackControl?

  /// 新建空会话，也可接管已载入的电视视频内核。
  init(engine: AetherEngine? = nil) {
    self.engine = engine
    isPlaying = engine?.state == .playing
  }

  /// 在电视进入后台、内核清空解码器之前保存当前会话的播放意图。
  func rememberVideoForBackground() {
    suspendedVideo = engine
    if !restoringVideo { resumeOnActivation = isPlaying }
  }

  /// tvOS 会在后台释放视频管线，回到前台时先复核授权，再由原引擎恢复进度和选轨。
  func restoreVideoOnActivation() {
    guard !didStop, let engine, playbackControl?.validate() != false else { return }
    defer { suspendedVideo = nil }
    guard engine.needsForegroundVideoRestore, !restoringVideo else { return }
    let resume = suspendedVideo === engine && resumeOnActivation
    restoringVideo = true
    isBuffering = true
    loadTask = Task { [weak self, weak engine] in
      guard let self, let engine, !Task.isCancelled, self.engine === engine else { return }
      defer { if self.engine === engine { self.restoringVideo = false } }
      do {
        try await engine.reloadAtCurrentPosition()
        guard !Task.isCancelled, self.engine === engine, !self.didStop,
          self.playbackControl?.validate() != false
        else { return }
        self.adjustDelay(audio: true, milliseconds: 0)
        self.adjustDelay(audio: false, milliseconds: 0)
        if resume {
          engine.play()
          self.setSpeed(self.playbackSpeed)
        } else {
          engine.pause()
        }
        self.isBuffering = false
        self.refreshTracks()
      } catch {
        guard !Task.isCancelled, self.engine === engine, !self.didStop else { return }
        self.isPlaying = false
        self.isBuffering = false
        self.errorMessage = "播放中断，请重试"
      }
    }
  }

  /// 遥控器恢复播放须先获取新授权。
  func togglePlayPause() {
    guard let engine, !restoringVideo else { return }
    if isPlaying {
      engine.pause()
      playbackControl?.pause()
      isPlaying = false
      reportProgress(event: "paused")
    } else {
      let play = { [weak self, weak engine] in
        guard let self, let engine, self.engine === engine else { return }
        engine.play()
        self.setSpeed(self.playbackSpeed)
        self.isPlaying = true
        self.reportProgress(event: "resumed")
      }
      if let playbackControl { playbackControl.resume(play) } else { play() }
    }
  }

  /// 连续按左右键只提交最后一次跳转，预览任务不阻塞正片播放。
  func seek(by seconds: Double) {
    guard let engine, durationSec > 0 else { return }
    let target = max(0, min(durationSec, (seekTarget ?? currentTimeSec) + seconds))
    cancelPreview()
    seekTarget = target
    previewTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(85))
      guard !Task.isCancelled, self?.engine === engine else { return }
      #if !AETHER_ENGINE_LEGACY
        if let frame = await engine.scrubThumbnail(atSeconds: target) {
          guard !Task.isCancelled, self?.engine === engine, self?.seekTarget == target else {
            return
          }
          self?.preview = UIImage(cgImage: frame)
          return
        }
      #endif
      guard let self, !Task.isCancelled, self.engine === engine, self.seekTarget == target,
        !self.playingExtra, let positionMs = Int(exactly: (target * 1000).rounded()),
        let address = TVSessionManager.shared.activeServerAddress
      else { return }
      self.previewImageURL = self.currentStreamInfo?.previewImageURL(
        at: positionMs, address: address)
    }
    seekTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(450))
      guard !Task.isCancelled, self?.engine === engine else { return }
      self?.seek(toSeconds: target)
    }
  }

  /// 停止和切集必须同时撤销预览和待提交的跳转。
  private func cancelPreview() {
    seekTask?.cancel()
    previewTask?.cancel()
    preview = nil
    previewImageURL = nil
    seekTarget = nil
  }

  /// 跳至指定章节或进度。
  func seek(toSeconds target: Double) {
    cancelPreview()
    guard let engine, durationSec > 0 else { return }
    let clamped = max(0, min(durationSec, target))
    currentTimeSec = clamped
    seekTask = Task { [weak self] in
      await engine.seek(to: clamped)
      guard let self, !Task.isCancelled, self.engine === engine else { return }
      self.danmakuOverlay?.syncPlayback(
        positionMs: Int(clamped * 1000), isPlaying: self.isPlaying,
        playbackRate: Double(self.playbackSpeed))
    }
  }

  /// 章节时间相对当前标题，直接使用播放器时钟，避免重复叠加原盘起始 PTS。
  func seekToChapter(_ chapter: TVPlaybackChapter) {
    guard chapters.contains(chapter) else { return }
    seek(toSeconds: Double(chapter.startMs) / 1000)
  }

  /// 用标题原始身份区分正片、附加标题与返回入口。
  func titleLabel(_ title: TitleInfo) -> String {
    discSelection.titleLabel(id: title.id, name: title.name)
  }

  /// 倍速不超过当前播放路径的上限。
  func setSpeed(_ rate: Float) {
    guard let engine else { return }
    playbackSpeed = min(rate, engine.maxSupportedRate)
    engine.setRate(playbackSpeed)
  }

  /// 以毫秒调整字幕或音频，保留每个播放会话独立的校准值。
  func adjustDelay(audio: Bool, milliseconds: Int) {
    if audio {
      #if !AETHER_ENGINE_LEGACY
        audioDelay = min(2000, max(-2000, audioDelay + milliseconds))
        engine?.setAudioDelay(Double(audioDelay) / 1000)
      #endif
    } else {
      subtitleDelay = min(10000, max(-10000, subtitleDelay + milliseconds))
      #if !AETHER_ENGINE_LEGACY
        engine?.setSoftwareSubtitleDelay(Double(subtitleDelay) / 1000)
      #endif
    }
  }

  /// 第二字幕仅用于本次播放，不会改变用户的主字幕偏好。
  func selectSecondary(_ index: Int?) {
    #if !AETHER_ENGINE_LEGACY
      guard let engine else { return }
      if let index, index != engine.activeSubtitleTrackIndex {
        engine.selectSecondarySubtitleTrack(index: index)
        secondary = index
      } else {
        engine.clearSecondarySubtitle()
        secondary = nil
      }
    #endif
  }

  /// 切换原盘标题时沿用当前线路，回到初始标题时恢复断点、章节、连播和进度同步。
  func selectDiscTitle(_ id: Int) {
    var selection = discSelection
    guard !didStop, let engine, let current = engine.selectedDiscTitle?.id,
      orderedRoutes.indices.contains(fallbackIndex),
      engine.discTitles.contains(where: { $0.id == id }),
      let position = Int(exactly: (engine.currentTime * 1000).rounded()),
      let duration = Int(exactly: (engine.duration * 1000).rounded()),
      let start = selection.select(id, from: current, positionMs: position, durationMs: duration)
    else { return }
    currentTimeSec = engine.currentTime
    if hasReportedStart {
      let local = currentStreamInfo?.server == LocalPlaybackOutbox.server
      reportProgress(event: local ? "paused" : "stopped")
    }
    hasReportedStart = false
    discSelection = selection
    upNextSecondsLeft = nil
    chapters = playingExtra ? [] : currentStreamInfo?.navigationChapters ?? []
    currentTimeSec = Double(start) / 1000
    durationSec = 0
    pickedAudio = false
    pickedSubtitle = false
    secondary = nil
    prepareForReload()
    let routes = orderedRoutes
    let route = routes[fallbackIndex]
    let startSec = currentTimeSec
    loadTask = Task {
      await openRoute(route, startSec: startSec, allRoutes: routes, forceSoftware: softwareDecode)
    }
  }

  /// 切换引擎内的音轨。
  func selectAudioTrack(id: String) {
    guard let idx = Int(id), let engine else { return }
    pickedAudio = true
    if let track = audioTracks.first(where: { $0.id == id }) {
      trackMemory?.remember(track.semantic, audio: true)
    }
    engine.selectAudioTrack(index: idx)
    refreshTracks()
  }

  /// 切换字幕，空标识表示关闭。
  func selectSubtitleTrack(id: String?) {
    guard let engine else { return }
    pickedSubtitle = true
    if let id, let idx = Int(id) {
      if secondary == idx { selectSecondary(nil) }
      if let track = subtitleTracks.first(where: { $0.id == id }) {
        trackMemory?.remember(track.semantic, audio: false)
      }
      engine.selectSubtitleTrack(index: idx)
    } else {
      trackMemory?.remember(nil, audio: false)
      selectSecondary(nil)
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
    playbackControl?.close()
    playbackControl = nil
    guard !didStop else { return }
    didStop = true
    suspendedVideo = nil
    restoringVideo = false
    cancelPreview()
    trackMemory = nil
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
    trackMemory = api.makeTrackMemory()
    if let memory = trackMemory {
      Task { [weak self] in
        let original = memory.preference
        await memory.refresh()
        guard let self, self.trackMemory === memory, !self.didStop,
          original != memory.preference
        else { return }
        self.appliedAudio = false
        self.appliedSubtitle = false
        self.refreshTracks()
      }
    }
    do {
      var source =
        request.mediaSourceID
        ?? request.edition?.explicitSourceID(for: request.itemID, server: request.server)
      if source == nil, let edition = request.edition,
        let detail = try? await api.fetchMediaServerDetail(
          server: request.server, itemID: request.itemID)
      {
        source = edition.match(detail.mediaSources)?.id
      }
      // 单条目直播（如「继续观看」或 Top Shelf）异步探测是否存在多段分卷，不阻塞首帧起播。
      if request.queue.count <= 1 {
        let reqID = request.id
        let itemID = request.itemID
        let server = request.server
        let title = request.title
        let artworkURL = request.artworkURL
        let selectedSourceID = source
        Task { [weak self] in
          guard let detail = try? await api.fetchMediaServerDetail(server: server, itemID: itemID)
          else { return }
          let detailID = MediaServerMultipart.detailItemID(
            itemID: detail.itemId, sourceID: selectedSourceID, serverType: detail.serverType)
          let targetDetail: MediaServerItemDetailDTO
          if detailID != detail.itemId,
            let alt = try? await api.fetchMediaServerDetail(server: server, itemID: detailID)
          {
            targetDetail = alt
          } else {
            targetDetail = detail
          }
          let expanded = TVPlaybackQueueItem.multipartQueue(
            from: targetDetail,
            title: title,
            fallbackServer: server,
            artworkURL: artworkURL
          )
          guard expanded.count > 1,
            let self, !Task.isCancelled, !self.didStop, self.currentRequest?.id == reqID
          else { return }
          let currentIdx = expanded.firstIndex(where: { $0.itemID == itemID }) ?? 0
          self.onExpandMultipartQueue?(expanded, currentIdx)
        }
      }
      try Task.checkCancellation()
      let info = try await api.fetchStreamInfo(
        itemID: request.itemID, server: request.server, mediaSourceID: source)
      guard !Task.isCancelled else { return }
      if let source, let delivered = info.mediaSourceID, !delivered.isEmpty, source != delivered {
        errorMessage = "所选版本不可用，请返回详情切换版本"
        isBuffering = false
        return
      }
      guard !Task.isCancelled else { return }
      currentStreamInfo = info
      progressAPI = api
      playbackControl = try api.control(
        info,
        position: { [weak self] in
          Int((self?.currentTimeSec ?? 0) * 1000)
        },
        terminate: { [weak self] reason in
          guard let self else { return }
          self.stop()
          self.upNextSecondsLeft = nil
          self.isBuffering = false
          self.errorMessage = reason ?? "播放授权已结束"
        })
      if let lease = info.playbackLease, playbackControl?.start(lease) != true { return }
      chapters = info.navigationChapters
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
      let startSec =
        request.startFromBeginning ? 0 : info.resumeSeconds(fallbackMs: request.startPositionMs)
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
      errorMessage = "无法解析播放流，请检查所选版本和媒体服务器连接"
      isBuffering = false
    }
  }

  /// 只向当前 MoviePilot 实例传递资源凭据，字幕文件格式从后端标识推断。
  private func externalSubtitles() -> [ExternalSubtitleTrack] {
    guard let base = TVSessionManager.shared.activeServerAddress?.url,
      let origin = TVSessionManager.shared.activeOrigin
    else { return [] }
    return (currentStreamInfo?.subtitles ?? []).compactMap { sub in
      guard let raw = sub.url, !raw.isEmpty,
        let url = URL(string: raw, relativeTo: base)?.absoluteURL,
        WebOrigin(url: url) == origin
      else { return nil }
      var headers: [String: String] = [:]
      if let token = TVSessionManager.shared.activeToken {
        headers["Authorization"] = "Bearer \(token)"
      }
      if let cookie = TVSessionManager.shared.currentResourceCookieHeader(for: url) {
        headers["Cookie"] = cookie
      }
      if let cfToken = TVSessionManager.shared.activeCloudflareAccessToken(for: url) {
        headers["cf-access-token"] = cfToken
      }
      let ext = (sub.id as NSString).pathExtension
      return ExternalSubtitleTrack(
        url: url, name: sub.label, language: sub.language,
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
    routeKind = route.kind
    softwareDecode = useSoftware
    appliedAudio = false
    appliedSubtitle = false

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
      if let cookie = TVSessionManager.shared.currentResourceCookieHeader(for: url), !cookie.isEmpty
      {
        headers["Cookie"] = cookie
      }
      if let cfToken = TVSessionManager.shared.activeCloudflareAccessToken(for: url) {
        headers["cf-access-token"] = cfToken
      }
    }

    do {
      proxy?.close()
      proxy = nil
      let playbackURL: URL
      let suffix = url.pathExtension.lowercased()
      let iso =
        currentStreamInfo?.fileName?.lowercased().hasSuffix(".iso") == true || suffix == "iso"
      let probe =
        !iso && currentStreamInfo?.fileName?.lowercased().hasSuffix(".strm") == true
        && !["mp4", "mkv", "ts", "m2ts", "webm", "m3u8"].contains(suffix)
      if !url.isFileURL && (!headers.isEmpty || (iso && suffix != "iso") || probe) {
        let lp = try LoopbackAuthProxy(
          target: url,
          headers: headers,
          isoImage: iso,
          allowSelfSignedTLS: TVSessionManager.shared.allowsPlaybackTrust(for: url)
        )
        proxy = lp
        let local = try await Task.detached { try lp.start() }.value
        if probe, await LoopbackAuthProxy.hasUDFVolume(at: local) {
          playbackURL = local.deletingPathExtension().appendingPathExtension("iso")
        } else {
          playbackURL = local
        }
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
      PlaybackEnginePreferences.applyCinemaOptions(&options)
      // 后台重建会沿用该选项，电视首次播放和恢复播放都由控制器显式启动。
      options.autoplay = false
      options.preferredDecodePath = useSoftware ? .software : .automatic
      options.prepareNativeSubtitles = true
      options.externalSubtitles = playingExtra ? [] : externalSubtitles()
      if proxy == nil {
        options.httpHeaders = headers
      }
      options.forwardBufferSegments = TVPreferencesStore.shared.useLargeBuffer ? 25 : nil
      let targetForEngine = (proxy != nil) ? playbackURL : url
      try await eng.load(
        url: targetForEngine, startPosition: startSec > 0 ? startSec : nil, options: options,
        discTitleID: discSelection.selectedID)
      guard !Task.isCancelled, engine === eng, !didStop else { return }
      if let id = discSelection.selectedID, eng.selectedDiscTitle?.id != id {
        throw URLError(.cannotDecodeContentData)
      }
      eng.play()
      setSpeed(playbackSpeed)
      adjustDelay(audio: true, milliseconds: 0)
      adjustDelay(audio: false, milliseconds: 0)
      isBuffering = false
      refreshTracks()
      startTimers(allRoutes: allRoutes, startSec: startSec, software: useSoftware)
      if !hasReportedStart && !playingExtra {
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

  /// 标题切换和线路重试都先取消旧任务，避免迟到的事件推进新会话。
  private func prepareForReload() {
    suspendedVideo = nil
    restoringVideo = false
    cancelPreview()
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
  }

  /// 软解在当前线路重试，其他错误改用下一条线路。
  private func tryFallback(
    allRoutes: [PlaybackRouteCandidate], startSec: Double, retrySoftware: Bool = false
  ) {
    guard !didStop, allRoutes.indices.contains(fallbackIndex) else { return }
    prepareForReload()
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
          self.refreshTracks()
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
          if !self.playingExtra
            && (self.isNextItemSameMultipartWork || TVPreferencesStore.shared.autoPlayNextEpisode)
          {
            self.onRequestNextEpisode?()
          }
        case .error:
          guard !self.restoringVideo else { return }
          let starting =
            !eng.hasFirstFrameReadyForDisplay || !self.hasReportedStart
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

    eng.$discChapters.combineLatest(eng.$mediaChapters)
      .receive(on: DispatchQueue.main)
      .sink { [weak self, weak eng] disc, media in
        guard let self, self.engine === eng,
          self.playingExtra || self.currentStreamInfo?.navigationChapters.isEmpty != false
        else { return }
        self.chapters = (disc.isEmpty ? media : disc).compactMap { chapter in
          guard chapter.startSeconds.isFinite, (0...31_536_000).contains(chapter.startSeconds)
          else { return nil }
          return TVPlaybackChapter(
            startMs: Int((chapter.startSeconds * 1000).rounded()), title: chapter.name,
            imageUrl: nil)
        }
      }
      .store(in: &subscriptions)

    Publishers.CombineLatest3(eng.$subtitleCues, eng.clock.$sourceTime, eng.clock.$currentTime)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] cues, sourceTime, currentTime in
        guard let self, let overlay = self.subtitleOverlay else { return }
        let isSidecar = eng.subtitleTracks.contains {
          $0.isExternal && $0.id == eng.activeSubtitleTrackIndex
        }
        let delay = Double(self.subtitleDelay) / 1000
        let t = (isSidecar ? currentTime : sourceTime) - delay
        var visible = cues.filter { $0.startTime <= t && t < $0.endTime }
        #if !AETHER_ENGINE_LEGACY
          let external = eng.subtitleTracks.contains {
            $0.isExternal && $0.id == eng.activeSecondarySubtitleTrackIndex
          }
          let second = (external ? currentTime : sourceTime) - delay
          visible += eng.secondarySubtitleCues.filter {
            $0.startTime <= second && second < $0.endTime
          }
        #endif
        overlay.render(visible)
      }
      .store(in: &subscriptions)
  }

  /// 将引擎轨道映射到遥控器菜单。
  private func refreshTracks() {
    guard let eng = engine else { return }
    audioTracks = eng.audioTracks.map {
      EngineTrack(track: $0, selected: $0.id == eng.activeAudioTrackIndex)
    }
    subtitleTracks = eng.subtitleTracks.map {
      EngineTrack(track: $0, selected: $0.id == eng.activeSubtitleTrackIndex)
    }
    guard !isBuffering else { return }
    let prefs = trackMemory?.preference ?? PlaybackTrackPreference()
    if !pickedAudio, !appliedAudio, let index = prefs.audioIndex(in: audioTracks.map(\.semantic)) {
      appliedAudio = true
      if !audioTracks[index].isSelected { eng.selectAudioTrack(index: eng.audioTracks[index].id) }
    }
    guard !pickedSubtitle, !appliedSubtitle, !subtitleTracks.isEmpty else { return }
    // 播放明确选中的烧录版时，禁止再自动叠加内封或外挂字幕。
    let burnedIn =
      currentStreamInfo?.serverType == "local"
      && LocalPlaybackProfile(sourceID: currentStreamInfo?.mediaSourceID) == .burnedSubtitle
    if burnedIn || prefs.subtitleLanguage == "off" {
      appliedSubtitle = true
      eng.clearSubtitle()
    } else if let index = prefs.subtitleIndex(
      in: subtitleTracks.map(\.semantic),
      preferChinese: TVPreferencesStore.shared.preferChineseSubtitle)
    {
      appliedSubtitle = true
      if !subtitleTracks[index].isSelected {
        eng.selectSubtitleTrack(index: eng.subtitleTracks[index].id)
      }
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
    clockTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) {
      [weak self, weak engine] _ in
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
        if let title = eng.selectedDiscTitle, title.durationSeconds > 0 {
          self.durationSec = title.durationSeconds
          if self.currentTimeSec >= self.durationSec, eng.duration > self.durationSec + 0.1,
            self.isPlaying
          {
            self.currentTimeSec = self.durationSec
            eng.pause()
          }
        } else if eng.duration > 0 {
          self.durationSec = eng.duration
        }
        self.danmakuOverlay?.syncPlayback(
          positionMs: Int(self.currentTimeSec * 1000),
          isPlaying: self.isPlaying,
          playbackRate: Double(self.playbackSpeed)
        )
        // 片尾 30 秒倒计时连播提示（多段分卷始终衔接，剧集遵循自动连播偏好）
        if !self.playingExtra, let req = self.currentRequest,
          req.currentIndex + 1 < req.queue.count,
          self.durationSec > 60
        {
          let remain = Int((self.durationSec - self.currentTimeSec).rounded())
          let shouldAutoNext =
            self.isNextItemSameMultipartWork || TVPreferencesStore.shared.autoPlayNextEpisode
          if remain > 0 && remain <= 30 && shouldAutoNext {
            self.upNextSecondsLeft = remain
          } else {
            self.upNextSecondsLeft = nil
          }
        }
      }
    }

    progressReportTimer?.invalidate()
    progressReportTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) {
      [weak self] _ in
      Task { @MainActor in
        guard let self, self.hasReportedStart else { return }
        self.reportProgress(event: self.isPlaying ? "playing" : "paused")
      }
    }
  }

  /// 在当前账号和媒体会话中串行上报，切集后仍保留上一集的停止位置。
  private func reportProgress(event: String) {
    guard hasReportedStart, let req = currentRequest, let api = progressAPI else { return }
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
    if server == LocalPlaybackOutbox.server {
      api.reportLocalProgress(
        event: event, itemID: itemID, sessionID: sessionID, sourceID: mediaSourceID,
        positionMs: positionMs, durationMs: durationMs, seq: sequence)
      return
    }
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

  /// 组合图像、字幕和弹幕渲染图层。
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

  /// 刷新界面时复用视频引擎。
  func updateUIView(_ uiView: UIView, context: Context) {
    if let videoView = uiView.subviews.first as? AetherPlayerView {
      controller.bindView(videoView)
    }
  }
}

/// TV 全屏播放器界面：纯净无框顶部信息条 + 章节进度轨 + tvOS Info Shelf 抽屉。
struct TVPlayerView: View {
  /// 遥控器信息栏。
  enum ShelfTab: String, CaseIterable, Identifiable {
    case info = "信息"
    case tracks = "音轨与字幕"
    case adjustments = "音画"
    case chapters = "章节与标题"
    case diagnostics = "诊断"
    case episodes = "选集"
    case danmaku = "弹幕"
    var id: String { rawValue }
  }

  @State private var request: TVPlaybackRequest
  let onClose: () -> Void

  @StateObject private var controller = TVVideoPlayerController()
  @Environment(\.scenePhase) private var scenePhase
  @State private var showHUD = true
  @State private var showShelf = false
  @State private var activeShelfTab: ShelfTab = .info
  @FocusState private var navigationFocus: TVDiscNavigationFocus?
  @State private var hudHideTask: Task<Void, Never>?

  @State private var diagnosticText = ""
  @State private var diagnosticImage: UIImage?

  /// 固定队列和关闭回调。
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

      if !showShelf, let skip = controller.skipWindow {
        VStack {
          Spacer()
          HStack {
            Button(skip.label) { controller.seek(toSeconds: Double(skip.endMs) / 1000) }
              .buttonStyle(
                TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 10))
            Spacer()
          }
          .padding(.leading, 80)
        }
        .padding(.bottom, 204)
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
                  Text(
                    controller.isNextItemSameMultipartWork
                      ? "下一段 · \(left) 秒后" : "下一集 · \(left) 秒后"
                  )
                    .font(.system(size: 15, weight: .medium))
                    .opacity(0.72)
                  Text(
                    controller.isNextItemSameMultipartWork
                      ? (nextItem.subtitle ?? nextItem.title) : nextItem.title
                  )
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
      controller.onExpandMultipartQueue = { expandedQueue, currentIdx in
        guard expandedQueue.indices.contains(currentIdx) else { return }
        let current = expandedQueue[currentIdx]
        let updated = TVPlaybackRequest(
          id: request.id,
          itemID: request.itemID,
          server: request.server,
          title: request.title,
          subtitle: current.subtitle ?? request.subtitle,
          artworkURL: request.artworkURL,
          queue: expandedQueue,
          currentIndex: currentIdx,
          startPositionMs: request.startPositionMs,
          startFromBeginning: request.startFromBeginning,
          edition: request.edition,
          mediaSourceID: current.mediaSourceID ?? request.mediaSourceID
        )
        request = updated
        controller.updateCurrentRequest(updated)
      }
      controller.start(request: request)
      scheduleHUDHide()
    }
    .onChange(of: scenePhase) { previous, phase in
      if previous == .active { controller.rememberVideoForBackground() }
      if phase == .active { controller.restoreVideoOnActivation() }
    }
    .onDisappear {
      hudHideTask?.cancel()
      controller.onRequestNextEpisode = nil
      controller.onExpandMultipartQueue = nil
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
          if direction == .up, controller.engine?.selectedDiscTitle != nil {
            activeShelfTab = .chapters
          }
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
          .buttonStyle(
            TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 12))
          .accessibilityLabel(L10n.text("返回"))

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
        if let target = controller.seekTarget {
          HStack {
            if let preview = controller.preview {
              Image(uiImage: preview).resizable().aspectRatio(contentMode: .fit).frame(
                width: 290, height: 162)
            } else if let url = controller.previewImageURL {
              TVRemoteImage(
                url: url, authToken: TVSessionManager.shared.activeToken,
                instanceOrigin: TVSessionManager.shared.activeServerAddress?.origin,
                contentMode: .fit, fallbackIcon: ""
              ).frame(width: 290, height: 162)
            }
            Text(TVFormatters.duration(seconds: Int(target))).monospacedDigit()
          }
        }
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
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 10))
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
        let ratio =
          controller.durationSec > 0
          ? min(1, (controller.seekTarget ?? controller.currentTimeSec) / controller.durationSec)
          : 0
        ZStack(alignment: .leading) {
          Capsule().fill(Color.white.opacity(0.24)).frame(height: 8)
          Capsule().fill(Color.white).frame(width: max(8, geo.size.width * ratio), height: 8)
          if controller.durationSec > 0 {
            ForEach(Array(controller.chapters.enumerated()), id: \.offset) { _, ch in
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
            if tab == .episodes && request.queue.count <= 1 {
              EmptyView()
            } else if tab == .danmaku && !controller.danmakuAvailable {
              EmptyView()
            } else {
              let isMultipartQueue = request.queue.allSatisfy { $0.partGroupID != nil }
              let tabTitle =
                (tab == .episodes && isMultipartQueue) ? L10n.text("选段") : L10n.text(tab.rawValue)
              Button(tabTitle) {
                activeShelfTab = tab
                if tab == .diagnostics { refreshDiagnostics() }
              }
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
          .buttonStyle(
            TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 10))
          Button(controller.isPlaying ? "暂停" : "播放") {
            controller.togglePlayPause()
          }
          .buttonStyle(
            TVPillButtonStyle(variant: .primary, horizontalPadding: 26, verticalPadding: 10))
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
                      variant: controller.subtitleTracks.contains(where: \.isSelected)
                        ? .glass : .selected,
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

      case .adjustments:
        adjustmentsShelf
      case .chapters:
        chaptersShelf
      case .diagnostics:
        HStack(spacing: 30) {
          Text(diagnosticText).font(.system(size: 19, design: .monospaced))
          Spacer()
          Button("刷新数据") { refreshDiagnostics() }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 10))
          if let diagnosticImage {
            VStack {
              Image(uiImage: diagnosticImage).interpolation(.none).resizable().frame(
                width: 256, height: 256
              )
              .padding(14).background(.white)
              Text("扫码复制脱敏诊断").font(.system(size: 18))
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

  /// 扫码内容与展示内容保持同一时间快照，不包含会话信息和片源地址。
  private func refreshDiagnostics() {
    diagnosticText = controller.diagnostics
    diagnosticImage = TVSessionManager.generateQRCode(from: diagnosticText)
  }

  private var adjustmentsShelf: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 14) {
        ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { rate in
          Button("\(String(format: "%g", rate))×") { controller.setSpeed(rate) }
            .buttonStyle(
              TVPillButtonStyle(
                variant: rate == controller.playbackSpeed ? .selected : .glass,
                horizontalPadding: 20, verticalPadding: 9))
        }
      }
      HStack(spacing: 18) {
        Button("字幕 −") { controller.adjustDelay(audio: false, milliseconds: -100) }
        Text("\(controller.subtitleDelay) ms").monospacedDigit()
        Button("字幕 +") { controller.adjustDelay(audio: false, milliseconds: 100) }
        #if !AETHER_ENGINE_LEGACY
          Button("音频 −") { controller.adjustDelay(audio: true, milliseconds: -100) }
          Text("\(controller.audioDelay) ms").monospacedDigit()
          Button("音频 +") { controller.adjustDelay(audio: true, milliseconds: 100) }
        #endif
      }
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 9))
      #if !AETHER_ENGINE_LEGACY
        if controller.subtitleTracks.count > 1 {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack {
              Text("第二字幕")
              Button("关闭") { controller.selectSecondary(nil) }
              ForEach(controller.subtitleTracks.filter { !$0.isSelected }) { track in
                Button(track.label) { controller.selectSecondary(Int(track.id)) }
                  .buttonStyle(
                    TVPillButtonStyle(
                      variant: controller.secondary == Int(track.id) ? .selected : .glass,
                      horizontalPadding: 20, verticalPadding: 9))
              }
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 9))
          }
        }
      #endif
    }
  }

  /// 标题和章节分成上下两行，左右选择、确认后收起，返回键仅关闭面板。
  private var chaptersShelf: some View {
    let titles = controller.engine?.discTitles ?? []
    let selected = controller.engine?.selectedDiscTitle?.id
    return VStack(alignment: .leading, spacing: 20) {
      if titles.count > 1 {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack {
            ForEach(titles) { title in
              let label = controller.titleLabel(title)
              let duration = Int(exactly: title.durationSeconds.rounded(.down)) ?? 0
              Button {
                if title.id != selected { controller.selectDiscTitle(title.id) }
                closeNavigation()
              } label: {
                HStack {
                  if selected == title.id { Image(systemName: "checkmark") }
                  Text("\(label) · \(TVFormatters.duration(seconds: max(0, duration)))")
                }
              }
              .focused($navigationFocus, equals: .title(title.id))
            }
          }
        }
        .focusSection()
      }
      if controller.chapters.isEmpty {
        Text("当前片源没有章节")
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack {
            ForEach(Array(controller.chapters.enumerated()), id: \.offset) { index, chapter in
              let title = chapter.title.flatMap { $0.isEmpty ? nil : $0 } ?? "第 \(index + 1) 章"
              Button(title) {
                controller.seekToChapter(chapter)
                closeNavigation()
              }
              .focused($navigationFocus, equals: .chapter(index))
            }
          }
        }
        .focusSection()
      }
    }
    .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 9))
    .onAppear {
      navigationFocus = TVDiscNavigationFocus.initial(
        titles: titles.map(\.id), selected: selected, chapters: controller.chapters,
        positionMs: Int(exactly: (controller.currentTimeSec * 1000).rounded()) ?? 0)
    }
  }

  /// 确认选择后恢复播放画面的遥控器控制。
  private func closeNavigation() {
    navigationFocus = nil
    showShelf = false
    scheduleHUDHide()
  }

  /// 切集保留画质偏好，不复用上一集的断点。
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
      startPositionMs: next.startPositionMs,
      edition: request.edition,
      mediaSourceID: next.mediaSourceID
    )
    request = updated
    controller.start(request: updated)
    showShelf = false
  }

  /// 用户操作时展示控制栏。
  private func revealHUD() {
    withAnimation(.easeInOut(duration: 0.18)) { showHUD = true }
    scheduleHUDHide()
  }

  /// 播放中无操作时隐藏控制栏。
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
