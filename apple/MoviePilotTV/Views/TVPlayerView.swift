import AetherEngine
import Combine
import MoviePilotCore
import MoviePilotSession
import QuartzCore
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

/// 驱动字幕连续帧刷新的主线程 DisplayLink 桥接对象，确保播放中字幕切换与画面帧同步。
@MainActor
private final class TVSubtitleDisplayLinkDriver: NSObject {
  private var displayLink: CADisplayLink?
  private let onTick: () -> Void

  init(onTick: @escaping () -> Void) {
    self.onTick = onTick
    super.init()
  }

  func start() {
    guard displayLink == nil else { return }
    let link = CADisplayLink(target: self, selector: #selector(handleFrame))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
    link.add(to: .main, forMode: .common)
    displayLink = link
  }

  func stop() {
    displayLink?.invalidate()
    displayLink = nil
  }

  @objc private func handleFrame() {
    onTick()
  }

  nonisolated deinit {}
}

/// TV 全屏视频播放器控制器：
/// - 底层集成 `AetherEngine 8.1`（HDR10+→DV、P7 FEL 曲线折叠、SDR/线稿超分、无损 FLAC 7.1、起播阶段进度、精准定位与无缝切集）；
/// - 路由复用 `PlaybackRouteResolver`（STRM 直链 → 局域网直连 → 外网直连 → 后台中转），并支持首帧前多版本自动回退；
/// - 弹幕复用 `DanmakuOverlayView`，字幕支持内封 ASS 字体动态加载与系统辅助功能样式切换。
@MainActor
final class TVVideoPlayerController: ObservableObject {
  @Published private(set) var title: String = ""
  @Published private(set) var subtitle: String?
  @Published private(set) var routeLabel: String = "解析路由…"
  @Published private(set) var startupStageText: String = "正在连接片源…"
  @Published private(set) var startupFraction: Double = 0
  @Published private(set) var isPlaying = false
  @Published private(set) var isBuffering = true
  @Published private(set) var isReconnecting = false
  @Published private(set) var isVideoRevealed = false
  @Published private(set) var errorMessage: String?
  @Published private(set) var currentTimeSec: Double = 0
  @Published private(set) var durationSec: Double = 0
  @Published private(set) var chapters: [TVPlaybackChapter] = []
  @Published private(set) var audioTracks: [EngineTrack] = []
  @Published private(set) var subtitleTracks: [EngineTrack] = []
  @Published private(set) var availableVersions: [MediaServerSourceDTO] = []
  @Published private(set) var activeMediaSourceID: String?
  @Published private(set) var videoSpecSummary: String = ""
  @Published private(set) var dynamicRangeBadge: String?
  @Published private(set) var upscaleBadge: String?
  @Published private(set) var danmakuCount: Int = 0
  @Published private(set) var danmakuAvailable = false
  @Published var danmakuVisible = true
  @Published var aspectFill = false
  @Published private(set) var seekTarget: Double?
  @Published private(set) var scanMultiplier: Int = 0
  @Published private(set) var preview: UIImage?
  @Published private(set) var previewImageURL: URL?
  @Published private(set) var subtitleDelay = 0
  @Published private(set) var audioDelay = 0
  @Published private(set) var playbackSpeed: Float = 1
  @Published private(set) var secondary: Int?
  @Published private(set) var subtitleRenderMode: PlaybackSubtitleRenderMode =
    TVPreferencesStore.shared.subtitleRenderMode
  @Published private(set) var forcedSubtitlesOnly = false
  @Published private(set) var lineArtMode: PlaybackUpscaleLineArtMode =
    TVPreferencesStore.shared.upscaleLineArtMode
  @Published private(set) var lineArtSize: PlaybackUpscaleModelSize =
    TVPreferencesStore.shared.upscaleLineArtSize
  @Published private(set) var upscalingEnabled: Bool =
    TVPreferencesStore.shared.upscalingEnabled
  @Published private(set) var slowSourceAlertVisible = false
  @Published private(set) var transientNotice: String?
  @Published private(set) var activeSkipHint: PlaybackSkipWindow?
  @Published private(set) var seriesSkipPolicyOverride: PlaybackIntroSkipPolicy?
  @Published var upNextSecondsLeft: Int?

  private var seekTask: Task<Void, Never>?
  private var scanTask: Task<Void, Never>?
  private var previewTask: Task<Void, Never>?
  private var noticeTask: Task<Void, Never>?
  private var trackMemory: PlaybackTrackMemory?
  private var pickedAudio = false
  private var pickedSubtitle = false
  private var appliedAudio = false
  private var appliedSubtitle = false
  private var attemptedAudioFallbackIDs: Set<Int> = []
  private var routeKind: PlaybackRouteKind?
  private var softwareDecode = false
  private var discSelection = PlaybackDiscSelection()
  private var playingExtra: Bool { discSelection.isExtra }

  private(set) var engine: AetherEngine?
  private var proxy: LoopbackAuthProxy?
  private weak var videoView: AetherPlayerView?
  private var subtitleOverlay: AetherSubtitleOverlayView?
  private var danmakuOverlay: DanmakuOverlayView?
  private var subtitleDisplayLink: TVSubtitleDisplayLinkDriver?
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
  private var fallbackVersionQueue: [MediaServerSourceDTO] = []
  private var fallbackVersionCursor = 0
  private var firstFrame = TVFirstFrameMonitor()
  private var slowSourceMonitor = TVSlowSourceMonitor()
  private var skipDoublePress = TVPlayPauseDoublePressWindow()
  private var autoSkippedWindowKeys: Set<String> = []
  private var lastPromptedWindowKey: String?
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

  /// 当前剧集所属的账号范围键与剧集键，用于按剧集记忆跳过策略。
  var seriesSkipIdentity: (accountScope: String, seriesKey: String) {
    let accountScope = TVSessionManager.shared.activeAccount?.id.uuidString ?? "default"
    let rawSeries =
      currentStreamInfo?.seriesName?.trimmingCharacters(in: .whitespacesAndNewlines)
      ?? currentRequest?.title.components(separatedBy: " · ").first
      ?? ""
    return (accountScope, rawSeries)
  }

  /// 当前生效的片头/片尾跳过策略（优先剧集覆盖，其次全局默认）。
  var effectiveSkipPolicy: PlaybackIntroSkipPolicy {
    seriesSkipPolicyOverride ?? TVPreferencesStore.shared.defaultIntroSkipPolicy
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

  /// 新建空会话，也可接管已载入的电视视频内核。
  init(engine: AetherEngine? = nil) {
    self.engine = engine
    isPlaying = engine?.state == .playing
    isVideoRevealed = engine?.hasFirstFrameReadyForDisplay ?? false
  }

  /// 切集或首次进入起播：`preserveDisplayCriteria` 为 `true` 时复用引擎并保持电视 HDMI 模式不黑屏闪烁。
  func start(request: TVPlaybackRequest, preserveDisplayCriteria: Bool = false) {
    if preserveDisplayCriteria, let existing = engine {
      softPrepareForNextEpisode(existingEngine: existing)
    } else {
      stop(resetDisplayCriteria: true)
    }

    didStop = false
    currentRequest = request
    pickedAudio = false
    pickedSubtitle = false
    appliedAudio = false
    appliedSubtitle = false
    attemptedAudioFallbackIDs.removeAll()
    discSelection = PlaybackDiscSelection()
    orderedRoutes = []
    fallbackVersionQueue = []
    fallbackVersionCursor = 0
    availableVersions = []
    activeMediaSourceID = request.mediaSourceID
    subtitleDelay = 0
    audioDelay = 0
    secondary = nil
    forcedSubtitlesOnly = false
    subtitleRenderMode = TVPreferencesStore.shared.subtitleRenderMode
    lineArtMode = TVPreferencesStore.shared.upscaleLineArtMode
    lineArtSize = TVPreferencesStore.shared.upscaleLineArtSize
    upscalingEnabled = TVPreferencesStore.shared.upscalingEnabled
    currentStreamInfo = nil
    progressAPI = nil
    videoSpecSummary = ""
    dynamicRangeBadge = nil
    upscaleBadge = nil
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
    isReconnecting = false
    isVideoRevealed = false
    startupStageText = "正在解析播放路由…"
    startupFraction = 0.05
    errorMessage = nil
    upNextSecondsLeft = nil
    slowSourceAlertVisible = false
    activeSkipHint = nil
    autoSkippedWindowKeys.removeAll()
    lastPromptedWindowKey = nil
    skipDoublePress.dismiss()
    slowSourceMonitor.reset()
    hasReportedStart = false
    fallbackIndex = 0
    firstFrame = TVFirstFrameMonitor()
    progressSequence = 0

    let identity = seriesSkipIdentity
    seriesSkipPolicyOverride = TVSeriesSkipStore.shared.overridePolicy(
      accountScope: identity.accountScope, seriesKey: identity.seriesKey)

    subtitleOverlay?.renderMode = subtitleRenderMode
    subtitleOverlay?.forcedOnly = false

    TVPlaybackLogStore.shared.ensureEngineLoggingInstalled()
    TVPlaybackLogStore.shared.markPlaybackStart(label: request.title)

    loadTask = Task { await resolveAndLoad(request: request) }
  }

  /// 切集复用当前内核实例，调用 `prepareForItemReplacement()` 避免退出再重建导致电视黑屏重握手。
  private func softPrepareForNextEpisode(existingEngine: AetherEngine) {
    playbackControl?.close()
    playbackControl = nil
    suspendedVideo = nil
    restoringVideo = false
    cancelPreview()
    stopScanning()
    trackMemory = nil
    loadTask?.cancel()
    loadTask = nil
    clockTimer?.invalidate()
    clockTimer = nil
    progressReportTimer?.invalidate()
    progressReportTimer = nil
    subtitleDisplayLink?.stop()
    if hasReportedStart {
      reportProgress(event: "stopped")
      NotificationCenter.default.post(name: .moviePilotPlaybackDidStop, object: nil)
    }
    subscriptions.removeAll()
    danmakuOverlay?.stopAndClear()
    subtitleOverlay?.releaseFonts()
    #if !AETHER_ENGINE_LEGACY
      existingEngine.prepareForItemReplacement()
      existingEngine.stop(resetDisplayCriteria: false)
    #else
      existingEngine.stop()
    #endif
    proxy?.close()
    proxy = nil
    isPlaying = false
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
    subtitles.renderMode = subtitleRenderMode
    subtitles.forcedOnly = forcedSubtitlesOnly
    if let engine {
      engine.bind(view: videoView)
    }
    danmaku.applyPreferences(makeDanmakuPrefs())
    if subtitleDisplayLink == nil {
      subtitleDisplayLink = TVSubtitleDisplayLinkDriver { [weak self] in
        self?.refreshSubtitlesOnFrame()
      }
    }
  }

  /// 调整字幕底部避让高度，使控制栏展开时字幕自动上移不与进度条重叠。
  func setSubtitleBottomClearance(_ clearance: CGFloat) {
    subtitleOverlay?.bottomClearance = clearance
  }

  /// 把当前播放引擎绑定到电视画面。
  func bindView(_ view: AetherPlayerView) {
    engine?.bind(view: view)
  }

  /// 同步遥控器的播放状态与进度上报。
  private var playbackControl: LocalPlaybackControl?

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

  /// 响应遥控器 ⏯ 键：若当前处于双击跳过片头/片尾有效窗口内，二次按键直接跳过且不中断播放。
  func handlePlayPauseCommand() -> Bool {
    let now = Date().timeIntervalSinceReferenceDate
    if activeSkipHint != nil || skipDoublePress.isArmed(at: now) {
      if skipDoublePress.registerPress(at: now), let skip = skipWindow ?? activeSkipHint {
        activeSkipHint = nil
        seek(toSeconds: Double(skip.endMs) / 1000)
        showNotice("已\(skip.label)")
        return true
      }
    }
    togglePlayPause()
    return false
  }

  /// 遥控器恢复播放须先获取新授权。
  func togglePlayPause() {
    stopScanning()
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

  /// 连续按左右键步进跳转并按需提取驻留字节抓帧缩略图（绝不额外抢占源连接）。
  func seek(by seconds: Double) {
    stopScanning()
    guard let engine, durationSec > 0 else { return }
    let target = max(0, min(durationSec, (seekTarget ?? currentTimeSec) + seconds))
    cancelPreview()
    seekTarget = target
    previewTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(75))
      guard !Task.isCancelled, let self, self.engine === engine else { return }
      #if !AETHER_ENGINE_LEGACY
        let frame = await engine.scrubPreviewFrame(
          atSeconds: target, refined: false, maxWidth: 360
        ) {
          Task.isCancelled
        }
        if let cg = frame?.image {
          guard !Task.isCancelled, self.engine === engine, self.seekTarget == target else { return }
          self.preview = UIImage(cgImage: cg)
          return
        }
      #endif
      guard !Task.isCancelled, self.engine === engine, self.seekTarget == target,
        !self.playingExtra, let positionMs = Int(exactly: (target * 1000).rounded()),
        let address = TVSessionManager.shared.activeServerAddress
      else { return }
      self.previewImageURL = self.currentStreamInfo?.previewImageURL(
        at: positionMs, address: address)
    }
    seekTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(420))
      guard !Task.isCancelled, let self, self.engine === engine else { return }
      self.seek(toSeconds: target)
    }
  }

  /// 多倍速快进/快退扫描（2× / 4× / 8× / 16×），再次触发或按播放键确认落点。
  func stepMultiSpeedScan(forward: Bool) {
    guard durationSec > 0 else { return }
    let ladder = [2, 4, 8, 16]
    let direction = forward ? 1 : -1
    if scanMultiplier == 0 || (scanMultiplier > 0) != forward {
      scanMultiplier = direction * ladder[0]
    } else if let idx = ladder.firstIndex(of: abs(scanMultiplier)), idx + 1 < ladder.count {
      scanMultiplier = direction * ladder[idx + 1]
    } else {
      scanMultiplier = direction * ladder[0]
    }
    if seekTarget == nil { seekTarget = currentTimeSec }
    scanTask?.cancel()
    scanTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, let self, self.scanMultiplier != 0 else { break }
        let step = Double(self.scanMultiplier) * 0.65
        let next = max(0, min(self.durationSec, (self.seekTarget ?? self.currentTimeSec) + step))
        self.seekTarget = next
        if next <= 0 || next >= self.durationSec {
          self.commitScanAndResume()
          break
        }
      }
    }
  }

  /// 确认当前多倍速扫描位置并精确跳转。
  func commitScanAndResume() {
    guard scanMultiplier != 0 else { return }
    let target = seekTarget ?? currentTimeSec
    stopScanning()
    seek(toSeconds: target)
  }

  /// 停止多倍速扫描状态。
  func stopScanning() {
    scanTask?.cancel()
    scanTask = nil
    scanMultiplier = 0
  }

  /// 停止和切集必须同时撤销预览和待提交的跳转。
  private func cancelPreview() {
    seekTask?.cancel()
    previewTask?.cancel()
    preview = nil
    previewImageURL = nil
    seekTarget = nil
  }

  /// 精准跳至指定章节或进度，并通知慢源监控进入跳转保护期。
  func seek(toSeconds target: Double) {
    cancelPreview()
    stopScanning()
    guard let engine, durationSec > 0 else { return }
    let clamped = max(0, min(durationSec, target))
    currentTimeSec = clamped
    slowSourceMonitor.noteUserSeek(at: Date().timeIntervalSinceReferenceDate)
    seekTask = Task { [weak self] in
      #if !AETHER_ENGINE_LEGACY
        await engine.seek(to: clamped, exact: true)
      #else
        await engine.seek(to: clamped)
      #endif
      guard let self, !Task.isCancelled, self.engine === engine else { return }
      self.danmakuOverlay?.syncPlayback(
        positionMs: Int(clamped * 1000), isPlaying: self.isPlaying,
        playbackRate: Double(self.playbackSpeed))
      self.refreshSubtitlesOnFrame()
    }
  }

  /// 章节时间相对当前标题，直接使用播放器时钟，避免重复叠加原盘起始 PTS。
  func seekToChapter(_ chapter: TVPlaybackChapter) {
    guard chapters.contains(chapter) else { return }
    seek(toSeconds: Double(chapter.startMs) / 1000)
  }

  /// 立即跳过当前片头/片尾窗口。
  func skipCurrentWindow() {
    guard let skip = skipWindow ?? activeSkipHint else { return }
    activeSkipHint = nil
    skipDoublePress.dismiss()
    seek(toSeconds: Double(skip.endMs) / 1000)
    showNotice("已\(skip.label)")
  }

  /// 为当前剧集设置独立片头/片尾跳过策略（传 `nil` 恢复全局默认）。
  func setSeriesSkipPolicy(_ policy: PlaybackIntroSkipPolicy?) {
    let identity = seriesSkipIdentity
    seriesSkipPolicyOverride = policy
    TVSeriesSkipStore.shared.setOverridePolicy(
      policy, accountScope: identity.accountScope, seriesKey: identity.seriesKey)
    showNotice(policy.map { "本剧跳过策略：\($0.title)" } ?? "已恢复跟随全局跳过策略")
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

  /// 以毫秒调整字幕或音频，保留每个播放会话独立的校准值；仅在负字幕偏移时才启用内核提前预读。
  func adjustDelay(audio: Bool, milliseconds: Int) {
    if audio {
      #if !AETHER_ENGINE_LEGACY
        audioDelay = min(2000, max(-2000, audioDelay + milliseconds))
        engine?.setAudioDelay(Double(audioDelay) / 1000)
      #endif
    } else {
      subtitleDelay = min(10000, max(-10000, subtitleDelay + milliseconds))
      #if !AETHER_ENGINE_LEGACY
        engine?.maximumSubtitleAdvanceSeconds = subtitleDelay < 0 ? 10 : 0
        engine?.setSoftwareSubtitleDelay(Double(subtitleDelay) / 1000)
      #endif
      refreshSubtitlesOnFrame()
    }
  }

  /// 实时切换字幕渲染风格（内封富样式与字体 vs Apple 系统字幕样式）。
  func setSubtitleRenderMode(_ mode: PlaybackSubtitleRenderMode) {
    subtitleRenderMode = mode
    TVPreferencesStore.shared.subtitleRenderMode = mode
    subtitleOverlay?.renderMode = mode
    showNotice("字幕风格：\(mode.title)")
  }

  /// 切换仅显示强制位图字幕（PGS/DVD 路牌与外语对白）。
  func toggleForcedSubtitlesOnly() {
    forcedSubtitlesOnly.toggle()
    subtitleOverlay?.forcedOnly = forcedSubtitlesOnly
    refreshSubtitlesOnFrame()
    showNotice(forcedSubtitlesOnly ? "仅显示强制位图字幕" : "已显示全部字幕")
  }

  /// 实时调整线稿超分模式（已处于线稿超分管线时零重载即时切换，否则原地无缝重载）。
  func setLineArtMode(_ mode: PlaybackUpscaleLineArtMode) {
    guard PlaybackEnginePreferences.supportsVideoUpscaling else {
      showNotice("画质超分需要 tvOS 26 及以上系统")
      return
    }
    let previous = lineArtMode
    lineArtMode = mode
    TVPreferencesStore.shared.upscaleLineArtMode = mode
    #if !AETHER_ENGINE_LEGACY
      if let engine, previous != .off,
        let settings = mode.engineSettings(size: lineArtSize),
        engine.setLineArt(settings)
      {
        refreshSpecSummary()
        showNotice("线稿超分：\(mode.title)")
        return
      }
    #endif
    reloadCurrentRouteAtCurrentPosition()
    showNotice("线稿超分：\(mode.title)")
  }

  /// 实时调整线稿超分网络规模。
  func setLineArtSize(_ size: PlaybackUpscaleModelSize) {
    lineArtSize = size
    TVPreferencesStore.shared.upscaleLineArtSize = size
    #if !AETHER_ENGINE_LEGACY
      if let engine, let settings = lineArtMode.engineSettings(size: size),
        engine.setLineArt(settings)
      {
        refreshSpecSummary()
        showNotice("超分模型规模：\(size.title)")
        return
      }
    #endif
    if lineArtMode != .off {
      reloadCurrentRouteAtCurrentPosition()
    }
  }

  /// 切换 SDR 常规超分。
  func toggleUpscaling() {
    guard PlaybackEnginePreferences.supportsVideoUpscaling else {
      showNotice("画质超分需要 tvOS 26 及以上系统")
      return
    }
    upscalingEnabled.toggle()
    TVPreferencesStore.shared.upscalingEnabled = upscalingEnabled
    reloadCurrentRouteAtCurrentPosition()
    showNotice(upscalingEnabled ? "已开启 SDR 超分增强" : "已关闭 SDR 超分增强")
  }

  /// 手动切换到同一影片的另一媒体源版本（保留当前进度）。
  func switchMediaSource(to source: MediaServerSourceDTO) {
    guard let req = currentRequest, source.id != activeMediaSourceID else { return }
    let resumeMs = Int((currentTimeSec * 1000).rounded())
    let updated = TVPlaybackRequest(
      id: req.id,
      itemID: req.itemID,
      server: req.server,
      title: req.title,
      subtitle: req.subtitle,
      artworkURL: req.artworkURL,
      queue: req.queue,
      currentIndex: req.currentIndex,
      startPositionMs: resumeMs,
      startFromBeginning: false,
      edition: nil,
      mediaSourceID: source.id
    )
    showNotice("切换版本：\(source.name ?? "备用版本")")
    start(request: updated, preserveDisplayCriteria: true)
  }

  /// 切换到下一条可用播放线路（用于慢源提示手动切换）。
  func switchToNextRoute() {
    guard orderedRoutes.count > 1 else {
      showNotice("当前无其他可用线路")
      return
    }
    slowSourceAlertVisible = false
    let nextIdx = (fallbackIndex + 1) % orderedRoutes.count
    fallbackIndex = nextIdx
    let resume = currentTimeSec
    prepareForReload(resetDisplayCriteria: false)
    let route = orderedRoutes[nextIdx]
    showNotice("已切换至：\(route.kind.labelKey)")
    loadTask = Task {
      await openRoute(
        route, startSec: resume, allRoutes: orderedRoutes, forceSoftware: softwareDecode)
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
      refreshSubtitlesOnFrame()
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
    prepareForReload(resetDisplayCriteria: false)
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
    refreshSubtitlesOnFrame()
  }

  /// 切换适应屏幕和铺满屏幕。
  func toggleAspectFill() {
    aspectFill.toggle()
    engine?.videoGravity = aspectFill ? .resizeAspectFill : .resizeAspect
    updateSubtitleGeometry()
    showNotice(aspectFill ? "画面：铺满裁剪" : "画面：等比适应")
  }

  /// 切换弹幕并持久化选择。
  func toggleDanmaku() {
    danmakuVisible.toggle()
    TVPreferencesStore.shared.danmakuEnabled = danmakuVisible
    danmakuOverlay?.applyPreferences(makeDanmakuPrefs())
  }

  /// 退出播放器时彻底释放解码器、抓帧缓存、字体与环回代理，并恢复显示模式。
  func stop(resetDisplayCriteria: Bool = true) {
    playbackControl?.close()
    playbackControl = nil
    guard !didStop else { return }
    didStop = true
    suspendedVideo = nil
    restoringVideo = false
    cancelPreview()
    stopScanning()
    noticeTask?.cancel()
    noticeTask = nil
    trackMemory = nil
    loadTask?.cancel()
    loadTask = nil
    clockTimer?.invalidate()
    clockTimer = nil
    progressReportTimer?.invalidate()
    progressReportTimer = nil
    subtitleDisplayLink?.stop()
    if hasReportedStart {
      reportProgress(event: "stopped")
      NotificationCenter.default.post(name: .moviePilotPlaybackDidStop, object: nil)
    }
    subscriptions.removeAll()
    danmakuOverlay?.stopAndClear()
    subtitleOverlay?.releaseFonts()
    if let eng = engine {
      #if !AETHER_ENGINE_LEGACY
        Task { await eng.releaseScrubPreviewDecoders() }
        eng.stop(resetDisplayCriteria: resetDisplayCriteria)
      #else
        eng.stop()
      #endif
    }
    engine = nil
    proxy?.close()
    proxy = nil
    isPlaying = false
  }

  /// 原地保留当前播放点重载（用于切换超分选项）。
  private func reloadCurrentRouteAtCurrentPosition() {
    guard !didStop, orderedRoutes.indices.contains(fallbackIndex) else { return }
    let resume = currentTimeSec
    let routes = orderedRoutes
    let route = routes[fallbackIndex]
    prepareForReload(resetDisplayCriteria: false)
    loadTask = Task {
      await openRoute(route, startSec: resume, allRoutes: routes, forceSoftware: softwareDecode)
    }
  }

  /// 展示短暂非阻塞提示胶囊。
  func showNotice(_ text: String) {
    noticeTask?.cancel()
    withAnimation(.easeInOut(duration: 0.18)) {
      transientNotice = text
    }
    noticeTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(2.4))
      guard !Task.isCancelled, let self else { return }
      withAnimation(.easeOut(duration: 0.25)) {
        if self.transientNotice == text { self.transientNotice = nil }
      }
    }
  }

  /// 获取播放会话并依次尝试直连与中转；同步采集多版本列表供切换与首帧前自动回退。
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

      // 优先命中 300ms 焦点预热详情，零等待拿到多版本清单与分卷信息
      let prewarmedDetail = TVPlaybackPrewarmStore.shared.cachedDetail(
        server: request.server, itemID: request.itemID)
      if let prewarmedDetail {
        if !prewarmedDetail.mediaSources.isEmpty {
          availableVersions = prewarmedDetail.mediaSources
          fallbackVersionQueue = TVPlaybackVersionPolicy.fallbackOrder(
            sources: prewarmedDetail.mediaSources, primaryID: source)
          if source == nil, let edition = request.edition {
            source = edition.match(prewarmedDetail.mediaSources)?.id
          }
        }
      } else if source == nil, let edition = request.edition,
        let detail = try? await api.fetchMediaServerDetail(
          server: request.server, itemID: request.itemID)
      {
        availableVersions = detail.mediaSources
        fallbackVersionQueue = TVPlaybackVersionPolicy.fallbackOrder(
          sources: detail.mediaSources, primaryID: edition.match(detail.mediaSources)?.id)
        source = edition.match(detail.mediaSources)?.id
      }

      // 异步补全多版本清单与多段分卷队列，不阻塞首帧起播
      let reqID = request.id
      let itemID = request.itemID
      let server = request.server
      let reqTitle = request.title
      let artworkURL = request.artworkURL
      let selectedSourceID = source
      let needsMultipartExpand = request.queue.count <= 1
      let needsVersionsFetch = availableVersions.isEmpty
      if needsMultipartExpand || needsVersionsFetch {
        Task { [weak self] in
          guard
            let detail = await TVPlaybackPrewarmStore.shared.fetchDetailCoalesced(
              server: server, itemID: itemID)
          else { return }
          guard let self, !Task.isCancelled, !self.didStop, self.currentRequest?.id == reqID
          else { return }
          if self.availableVersions.isEmpty && !detail.mediaSources.isEmpty {
            self.availableVersions = detail.mediaSources
            self.fallbackVersionQueue = TVPlaybackVersionPolicy.fallbackOrder(
              sources: detail.mediaSources, primaryID: self.activeMediaSourceID ?? selectedSourceID)
          }
          guard needsMultipartExpand else { return }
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
            title: reqTitle,
            fallbackServer: server,
            artworkURL: artworkURL
          )
          guard expanded.count > 1, !Task.isCancelled, !self.didStop,
            self.currentRequest?.id == reqID
          else { return }
          let currentIdx = expanded.firstIndex(where: { $0.itemID == itemID }) ?? 0
          self.onExpandMultipartQueue?(expanded, currentIdx)
        }
      }

      try Task.checkCancellation()
      try await loadStreamForSource(request: request, sourceID: source, api: api)
    } catch {
      guard !Task.isCancelled else { return }
      errorMessage = "无法解析播放流，请检查所选版本和媒体服务器连接"
      isBuffering = false
    }
  }

  /// 拉取指定版本的播放清单、探测最优路线并启动底层引擎。
  private func loadStreamForSource(
    request: TVPlaybackRequest,
    sourceID: String?,
    api: TVMediaAPI
  ) async throws {
    let info = try await api.fetchStreamInfo(
      itemID: request.itemID, server: request.server, mediaSourceID: sourceID)
    guard !Task.isCancelled else { return }
    if let sourceID, let delivered = info.mediaSourceID, !delivered.isEmpty, sourceID != delivered {
      errorMessage = "所选版本不可用，请返回详情切换版本"
      isBuffering = false
      return
    }
    guard !Task.isCancelled else { return }
    currentStreamInfo = info
    activeMediaSourceID = info.mediaSourceID ?? sourceID
    progressAPI = api

    let identity = seriesSkipIdentity
    seriesSkipPolicyOverride = TVSeriesSkipStore.shared.overridePolicy(
      accountScope: identity.accountScope, seriesKey: identity.seriesKey)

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
    fallbackIndex = 0
    TVPlaybackLogStore.shared.recordMilestone("路由解析完成（\(orderedRoutes[0].kind.labelKey)）")
    await openRoute(orderedRoutes[0], startSec: startSec, allRoutes: orderedRoutes)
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
      let eng: AetherEngine
      if let existing = self.engine {
        eng = existing
      } else {
        #if AETHER_ENGINE_LEGACY
          eng = try AetherEngine()
        #else
          eng = AetherEngine()
        #endif
      }
      #if !AETHER_ENGINE_LEGACY
        eng.deactivatesAudioSessionOnStop = true
        eng.nativeAudioSessionActivationEnabled = true
        eng.maximumSubtitleAdvanceSeconds = subtitleDelay < 0 ? 10 : 0
      #endif
      eng.videoGravity = aspectFill ? .resizeAspectFill : .resizeAspect
      self.engine = eng
      if let videoView {
        eng.bind(view: videoView)
      }
      bindEngineEvents(eng, allRoutes: allRoutes, startSec: startSec, software: useSoftware)

      var options = LoadOptions(audioOnly: false)
      PlaybackEnginePreferences.applyCinemaOptions(
        &options,
        matchContentEnabled: TVDisplayModeGate.isDisplayCriteriaMatchingEnabled,
        lineArtOverride: lineArtMode,
        lineArtSizeOverride: lineArtSize,
        upscalingOverride: upscalingEnabled
      )
      options.autoplay = false
      options.preferredDecodePath = useSoftware ? .software : .automatic
      options.prepareNativeSubtitles = true
      options.externalSubtitles = playingExtra ? [] : externalSubtitles()
      if proxy == nil {
        options.httpHeaders = headers
      }
      let targetForEngine = (proxy != nil) ? playbackURL : url
      try await eng.load(
        url: targetForEngine, startPosition: startSec > 0 ? startSec : nil, options: options,
        discTitleID: discSelection.selectedID)
      guard !Task.isCancelled, engine === eng, !didStop else { return }
      if let id = discSelection.selectedID, eng.selectedDiscTitle?.id != id {
        throw URLError(.cannotDecodeContentData)
      }

      // 蓝光多集原盘：首次自动匹配非 Play-All 且与本集时长最吻合的标题
      #if !AETHER_ENGINE_LEGACY
        if discSelection.selectedID == nil, eng.discTitles.count > 1,
          let expectedMs = currentStreamInfo?.durationMs, expectedMs > 60_000,
          let currentTitle = eng.selectedDiscTitle
        {
          let candidates = TVBluRayEpisodeMatcher.candidates(from: eng.discTitles)
          let playAllIDs = TVBluRayEpisodeMatcher.playAllTitleIDs(in: candidates)
          if playAllIDs.contains(currentTitle.id),
            let betterID = TVBluRayEpisodeMatcher.bestTitleID(
              in: candidates,
              targetDurationSeconds: Double(expectedMs) / 1000.0,
              episodeIndexHint: currentStreamInfo?.episodeNumber.map { max(0, $0 - 1) }
            ),
            betterID != currentTitle.id
          {
            TVPlaybackLogStore.shared.record(
              category: "BluRay",
              message: "避开 Play-All 标题 \(currentTitle.id)，自动切换至单集标题 \(betterID)")
            selectDiscTitle(betterID)
            return
          }
        }
      #endif

      eng.play()
      setSpeed(playbackSpeed)
      adjustDelay(audio: true, milliseconds: 0)
      adjustDelay(audio: false, milliseconds: 0)
      isBuffering = false
      refreshTracks()
      refreshSpecSummary()
      updateVideoRevealState(for: eng)
      subtitleDisplayLink?.start()
      startTimers(allRoutes: allRoutes, startSec: startSec, software: useSoftware)
      if !hasReportedStart && !playingExtra {
        hasReportedStart = true
        reportProgress(event: "started")
      }
    } catch {
      guard !Task.isCancelled, attempt == fallbackIndex, !didStop else { return }
      let canRetry = engine != nil && !(error is URLError) && !useSoftware
      tryFallback(allRoutes: allRoutes, startSec: startSec, retrySoftware: canRetry)
    }
  }

  /// 标题切换和线路重试都先取消旧任务，避免迟到的事件推进新会话。
  private func prepareForReload(resetDisplayCriteria: Bool = false) {
    suspendedVideo = nil
    restoringVideo = false
    cancelPreview()
    stopScanning()
    loadTask?.cancel()
    clockTimer?.invalidate()
    progressReportTimer?.invalidate()
    subtitleDisplayLink?.stop()
    subscriptions.removeAll()
    #if !AETHER_ENGINE_LEGACY
      engine?.stop(resetDisplayCriteria: resetDisplayCriteria)
    #else
      engine?.stop()
    #endif
    engine = nil
    proxy?.close()
    proxy = nil
    firstFrame = TVFirstFrameMonitor()
    isPlaying = false
    isBuffering = true
    isVideoRevealed = false
  }

  /// 软解在当前线路重试，其他错误切换下一线路；若所有线路首帧前均失败且存在备用版本，则自动回退下一正片版本。
  private func tryFallback(
    allRoutes: [PlaybackRouteCandidate], startSec: Double, retrySoftware: Bool = false
  ) {
    guard !didStop, allRoutes.indices.contains(fallbackIndex) else { return }
    let hadFirstFrame = engine?.hasFirstFrameReadyForDisplay ?? false
    prepareForReload(resetDisplayCriteria: false)
    if !retrySoftware {
      let failedURL = allRoutes[fallbackIndex].url
      if let server = currentStreamInfo?.server ?? currentRequest?.server {
        Task { await PlaybackRouteResolver.shared.markRouteFailed(server: server, url: failedURL) }
      }
      fallbackIndex += 1
    }
    if fallbackIndex < allRoutes.count {
      let next = allRoutes[fallbackIndex]
      loadTask = Task {
        await openRoute(
          next, startSec: startSec, allRoutes: allRoutes, forceSoftware: retrySoftware)
      }
      return
    }

    // 首帧尚未渲染且存在备用媒体源版本时，自动无缝回退到下一版本
    if !hadFirstFrame, let req = currentRequest, let api = progressAPI {
      while fallbackVersionCursor + 1 < fallbackVersionQueue.count {
        fallbackVersionCursor += 1
        let candidate = fallbackVersionQueue[fallbackVersionCursor]
        if candidate.id != activeMediaSourceID {
          TVPlaybackLogStore.shared.record(
            category: "Fallback",
            message: "首帧前自动回退至备用版本 \(candidate.name ?? candidate.id)")
          showNotice("原版本解码失败，自动切换：\(candidate.name ?? "备用版本")")
          loadTask = Task { [weak self] in
            guard let self else { return }
            do {
              try await self.loadStreamForSource(request: req, sourceID: candidate.id, api: api)
            } catch {
              self.errorMessage = "无法加载视频，请检查播放线路和片源格式"
              self.isBuffering = false
            }
          }
          return
        }
      }
    }

    errorMessage = "无法加载视频，请检查播放线路和片源格式"
    isBuffering = false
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
          let identity = self.seriesSkipIdentity
          if !identity.seriesKey.isEmpty {
            TVSeriesSkipStore.shared.markCompletedFirstEpisode(
              accountScope: identity.accountScope, seriesKey: identity.seriesKey)
          }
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

    #if !AETHER_ENGINE_LEGACY
      eng.$startupProgress
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak eng] progress in
          guard let self, let eng, self.engine === eng, let progress else { return }
          self.startupFraction = progress.fraction
          self.startupStageText = TVPlaybackLogStore.startupStageLabel(progress.stage)
          if progress.isComplete {
            TVPlaybackLogStore.shared.recordMilestone("首帧上屏")
          }
        }
        .store(in: &subscriptions)

      eng.$playbackPhase
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak eng] phase in
          guard let self, let eng, self.engine === eng, !self.didStop else { return }
          switch phase {
          case .stalled(let reconnecting):
            self.isReconnecting = true
            self.isBuffering = true
            self.startupStageText = reconnecting ? "网络波动，正在自动重连…" : "连接中断，正在尝试恢复…"
          case .rebuffering:
            self.isReconnecting = false
            self.isBuffering = true
            self.startupStageText = "正在缓冲…"
          case .playing:
            self.isReconnecting = false
            self.isBuffering = false
          default:
            self.isReconnecting = false
          }
        }
        .store(in: &subscriptions)

      eng.$hasFirstFrameReadyForDisplay
        .combineLatest(eng.$isAwaitingDisplaySwitch)
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak eng] _, _ in
          guard let self, let eng, self.engine === eng else { return }
          self.updateVideoRevealState(for: eng)
        }
        .store(in: &subscriptions)

      eng.$dynamicRangeState
        .combineLatest(eng.$activeUpscale)
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak eng] _, _ in
          guard let self, let eng, self.engine === eng else { return }
          self.refreshSpecSummary()
        }
        .store(in: &subscriptions)

      // 音频管线无声降级时自动尝试切换下一条兼容音轨，避免静默无声播完
      eng.$audioDelivery
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak eng] delivery in
          guard let self, let eng, self.engine === eng, !self.didStop,
            delivery == .droppedNoPipeline, !self.pickedAudio
          else { return }
          if let active = eng.activeAudioTrackIndex {
            self.attemptedAudioFallbackIDs.insert(active)
          }
          if let alt = eng.audioTracks.first(where: {
            !self.attemptedAudioFallbackIDs.contains($0.id)
          }) {
            self.attemptedAudioFallbackIDs.insert(alt.id)
            TVPlaybackLogStore.shared.record(
              category: "AudioFallback", message: "当前音轨无可用管线，自动切至音轨 \(alt.id)")
            eng.selectAudioTrack(index: alt.id)
            self.showNotice("已自动切换兼容音轨：\(alt.name)")
          }
        }
        .store(in: &subscriptions)

      // 容器内封字体到达后增量注册（字幕层会在下一台词边界无闪烁生效）
      eng.$fontAttachments
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak eng] attachments in
          guard let self, let eng, self.engine === eng, !attachments.isEmpty else { return }
          self.subtitleOverlay?.installEmbeddedFontAttachments(attachments)
        }
        .store(in: &subscriptions)
    #endif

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

    eng.$subtitleCues
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.refreshSubtitlesOnFrame() }
      .store(in: &subscriptions)
  }

  /// 同步当前字幕与视频画幅，供 DisplayLink 和字幕轨变化共同驱动。
  private func refreshSubtitlesOnFrame() {
    guard let eng = engine, let overlay = subtitleOverlay else { return }
    let isSidecar = eng.subtitleTracks.contains {
      $0.isExternal && $0.id == eng.activeSubtitleTrackIndex
    }
    let delay = Double(subtitleDelay) / 1000
    let t = (isSidecar ? eng.clock.currentTime : eng.clock.sourceTime) - delay
    var visible = eng.subtitleCues.filter { $0.startTime <= t && t < $0.endTime }
    #if !AETHER_ENGINE_LEGACY
      let external = eng.subtitleTracks.contains {
        $0.isExternal && $0.id == eng.activeSecondarySubtitleTrackIndex
      }
      let second = (external ? eng.clock.currentTime : eng.clock.sourceTime) - delay
      visible += eng.secondarySubtitleCues.filter {
        $0.startTime <= second && second < $0.endTime
      }
    #endif
    updateSubtitleGeometry()
    overlay.render(visible)
  }

  /// 同步字幕叠加层的视频可见区域。
  private func updateSubtitleGeometry() {
    guard let eng = engine, let overlay = subtitleOverlay else { return }
    let size = CGSize(
      width: Double(eng.sourceVideoWidth) * eng.sourceVideoPixelAspectRatio,
      height: Double(eng.sourceVideoHeight))
    let native = eng.nativePlayerLayer?.videoRect ?? .zero
    overlay.updateVideoRect(native, pictureSize: size, fill: aspectFill)
  }

  /// 仅当首帧就绪且显示模式切换完毕时揭开画面，避免 HDMI 切换期闪烁。
  private func updateVideoRevealState(for eng: AetherEngine) {
    #if !AETHER_ENGINE_LEGACY
      let reveal = TVDisplayModeGate.canRevealVideo(
        hasFirstFrame: eng.hasFirstFrameReadyForDisplay,
        isAwaitingDisplaySwitch: eng.isAwaitingDisplaySwitch)
    #else
      let reveal = eng.hasFirstFrameReadyForDisplay
    #endif
    if reveal && !isVideoRevealed {
      withAnimation(.easeIn(duration: 0.22)) {
        isVideoRevealed = true
      }
    }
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

  /// 根据实际解码、动态范围转换与超分信息更新画质标识。
  private func refreshSpecSummary() {
    guard let eng = engine else { return }
    var parts: [String] = []
    if eng.sourceVideoWidth > 0 && eng.sourceVideoHeight > 0 {
      parts.append(eng.sourceVideoWidth >= 3800 ? "4K" : "\(eng.sourceVideoHeight)p")
    }
    if let codec = eng.sourceVideoCodecName { parts.append(codec.uppercased()) }

    #if !AETHER_ENGINE_LEGACY
      let outFormat = eng.dynamicRangeState.videoFormat
      switch outFormat {
      case .dolbyVision:
        dynamicRangeBadge =
          eng.dolbyVisionConversion == .hdr10PlusToProfile81 ? "HDR10+→DV" : "Dolby Vision"
      case .hdr10: dynamicRangeBadge = "HDR10"
      case .hdr10Plus: dynamicRangeBadge = "HDR10+"
      case .hlg: dynamicRangeBadge = "HLG"
      case .sdr: dynamicRangeBadge = nil
      }
      if let badge = dynamicRangeBadge { parts.append(badge) }
      if let up = eng.activeUpscale, up.disabledReason == nil {
        switch up.scaler {
        case .lineArt: upscaleBadge = "线稿超分"
        case .automatic: upscaleBadge = "AI 超分"
        case .lanczos: upscaleBadge = up.ewaLanczos != nil ? "EWA 超分" : "Lanczos 超分"
        }
        if let ub = upscaleBadge { parts.append(ub) }
      } else {
        upscaleBadge = nil
      }
    #else
      switch eng.sourceVideoFormat {
      case .dolbyVision: parts.append("Dolby Vision")
      case .hdr10: parts.append("HDR10")
      case .hdr10Plus: parts.append("HDR10+")
      case .hlg: parts.append("HLG")
      case .sdr: break
      }
    #endif
    if let activeAudio = audioTracks.first(where: \.isSelected) {
      if activeAudio.isAtmos {
        parts.append("Atmos")
      } else if activeAudio.isDTSX {
        parts.append("DTS:X")
      }
    }
    videoSpecSummary = parts.joined(separator: " · ")
  }

  /// 路由内重试复用同一个播放会话，不重复发送 started；同时驱动慢源监控与片头自动/双击跳过策略。
  private func startTimers(allRoutes: [PlaybackRouteCandidate], startSec: Double, software: Bool) {
    clockTimer?.invalidate()
    clockTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) {
      [weak self, weak engine] _ in
      Task { @MainActor in
        guard let self, let eng = engine, self.engine === eng, !self.didStop else { return }
        let now = Date().timeIntervalSinceReferenceDate
        if self.firstFrame.timedOut(
          at: eng.currentTime, playing: self.isPlaying && !self.isBuffering,
          rendered: eng.hasFirstFrameReadyForDisplay)
        {
          self.tryFallback(allRoutes: allRoutes, startSec: startSec, retrySoftware: !software)
          return
        }

        // 慢源卡顿检测（60 秒内 3 次卡顿或累计 20 秒缺水触发温和建议）
        #if !AETHER_ENGINE_LEGACY
          let phase = eng.playbackPhase
          let rebuf = (phase == .rebuffering)
          let reconnecting: Bool
          if case .stalled = phase { reconnecting = true } else { reconnecting = false }
          let seeking = (phase == .seeking)
        #else
          let rebuf = self.isBuffering && self.isPlaying
          let reconnecting = false
          let seeking = eng.state == .seeking
        #endif
        if self.slowSourceMonitor.record(
          now: now,
          hasFirstFrame: eng.hasFirstFrameReadyForDisplay,
          isRebuffering: rebuf,
          isReconnecting: reconnecting,
          isSeeking: seeking
        ) {
          withAnimation(.easeInOut(duration: 0.2)) {
            self.slowSourceAlertVisible = true
          }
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

        self.evaluateIntroOutroSkip(now: now)

        // 片尾 30 秒倒计时连播提示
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

  /// 评估当前片头/片尾窗口：执行按剧集自动跳过或拉起 5 秒非聚焦双击 ⏯ 提示。
  private func evaluateIntroOutroSkip(now: TimeInterval) {
    guard isPlaying, !playingExtra else {
      if activeSkipHint != nil { activeSkipHint = nil }
      return
    }
    guard let skip = skipWindow else {
      if activeSkipHint != nil && !skipDoublePress.isArmed(at: now) {
        activeSkipHint = nil
      }
      return
    }
    let key = "\(skip.endMs)-\(skip.label)"
    let isOutro = skip.label.contains("片尾") || skip.label.contains("尾")
    let identity = seriesSkipIdentity
    let hasSeenFirst = TVSeriesSkipStore.shared.hasCompletedFirstEpisode(
      accountScope: identity.accountScope, seriesKey: identity.seriesKey)
    let decision = TVSeriesSkipStore.evaluate(
      policy: effectiveSkipPolicy,
      hasCompletedFirstEpisode: hasSeenFirst,
      isOutro: isOutro
    )

    switch decision {
    case .ignore:
      activeSkipHint = nil
    case .autoSkip:
      guard !autoSkippedWindowKeys.contains(key) else { return }
      autoSkippedWindowKeys.insert(key)
      seek(toSeconds: Double(skip.endMs) / 1000)
      showNotice("已自动\(skip.label)")
    case .promptManual:
      if lastPromptedWindowKey != key {
        lastPromptedWindowKey = key
        skipDoublePress.show(at: now)
        withAnimation(.easeInOut(duration: 0.2)) {
          activeSkipHint = skip
        }
      } else if !skipDoublePress.isVisible(at: now) && activeSkipHint != nil {
        withAnimation(.easeOut(duration: 0.25)) {
          activeSkipHint = nil
        }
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

/// 播放器进度条专用聚焦样式：禁止 tvOS 默认 `.plain` 按钮在聚焦时铺满整块白底，
/// 仅通过轨道加粗、播放头高亮与白色时间胶囊清晰表达当前焦点。
private struct TVTimelineScrubButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .contentShape(Rectangle())
      .opacity(configuration.isPressed ? 0.92 : 1.0)
  }
}

/// 播放器快捷圆形玻璃按钮样式（自适应 tvOS 26 原生 Liquid Glass 与亮/暗场景）。
private struct TVPlayerActionCircleStyle: ButtonStyle {
  var isActive: Bool = false
  var diameter: CGFloat = 54

  func makeBody(configuration: Configuration) -> some View {
    Wrapper(configuration: configuration, isActive: isActive, diameter: diameter)
  }

  private struct Wrapper: View {
    let configuration: Configuration
    let isActive: Bool
    let diameter: CGFloat
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      configuration.label
        .font(.system(size: 21, weight: .semibold))
        .frame(width: diameter, height: diameter)
        .tvPlayerGlass(in: Circle(), isFocused: isFocused)
        .overlay {
          if isActive && !isFocused {
            Circle()
              .strokeBorder(Color.white.opacity(0.62), lineWidth: 1.5)
          }
        }
        .scaleEffect(
          configuration.isPressed && isFocused
            ? (reduceMotion ? 1.0 : 0.94)
            : (isFocused && !reduceMotion ? 1.12 : 1.0)
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isFocused)
    }
  }
}

/// TV 全屏播放器界面：Apple TV 原生底部锚定影院 HUD（无顶部栏遮挡）+ 圆形 Liquid Glass 快捷按钮 +
/// 浮动时间胶囊章节进度轨 + 底部补充标签抽屉（简介 / 选集 / 章节与标题 / 音轨与字幕 / 画质与超分 / 弹幕 / 诊断与扫码日志）。
struct TVPlayerView: View {
  enum ShelfTab: String, CaseIterable, Identifiable {
    case info = "简介"
    case episodes = "选集"
    case tracks = "音轨与字幕"
    case adjustments = "画质与音画"
    case chapters = "章节与标题"
    case danmaku = "弹幕"
    case diagnostics = "诊断与日志"
    var id: String { rawValue }
  }

  private enum HUDFocus: Hashable {
    case timeline
    case quickAction(String)
    case shelfTab(ShelfTab)
  }

  @State private var request: TVPlaybackRequest
  let onClose: () -> Void

  @StateObject private var controller = TVVideoPlayerController()
  @StateObject private var logExportServer = TVLogExportServer()
  @Environment(\.scenePhase) private var scenePhase
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var showHUD = true
  @State private var showShelf = false
  @State private var activeShelfTab: ShelfTab = .tracks
  @FocusState private var hudFocus: HUDFocus?
  @FocusState private var navigationFocus: TVDiscNavigationFocus?
  @State private var hudHideTask: Task<Void, Never>?

  @State private var diagnosticText = ""
  @State private var diagnosticImage: UIImage?

  init(request: TVPlaybackRequest, onClose: @escaping () -> Void) {
    _request = State(initialValue: request)
    self.onClose = onClose
  }

  private var visibleShelfTabs: [ShelfTab] {
    ShelfTab.allCases.filter { tab in
      if tab == .episodes && request.queue.count <= 1 { return false }
      if tab == .danmaku && !controller.danmakuAvailable { return false }
      return true
    }
  }

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()

      TVPlayerSurfaceContainer(controller: controller)
        .opacity(controller.isVideoRevealed || !controller.isBuffering ? 1 : 0.01)
        .ignoresSafeArea()

      // 起播 / 重连阶段进度反馈
      if (controller.isBuffering || !controller.isVideoRevealed) && controller.errorMessage == nil {
        VStack(spacing: 16) {
          ProgressView()
            .scaleEffect(1.35)
            .tint(.white)
          Text(controller.startupStageText)
            .font(.system(size: 21, weight: .semibold))
            .foregroundStyle(.white)
          if controller.startupFraction > 0 && controller.startupFraction < 1
            && !controller.isReconnecting
          {
            ProgressView(value: controller.startupFraction)
              .progressViewStyle(.linear)
              .tint(prefs.accentColor)
              .frame(width: 280)
          }
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 24)
        .tvPlayerGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .transition(.opacity)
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
        .background(Color.black.opacity(0.78))
      }

      // 底部锚定原生影院 HUD（顶部无遮挡）
      if showHUD && controller.errorMessage == nil {
        hudOverlay
          .transition(.opacity)
      }

      // 非聚焦双击 ⏯ 跳过片头/片尾悬浮胶囊（仅在隐藏控制栏全屏观影时弹出，避免与底部 HUD 重叠）
      if !showHUD, !showShelf, let skip = controller.activeSkipHint {
        VStack {
          Spacer()
          HStack {
            TVPlayPauseDoublePressHint(
              actionLabel: skip.label,
              secondaryLabel: controller.effectiveSkipPolicy == .afterFirst
                ? "下一集起将自动跳过" : nil
            )
            Spacer()
          }
          .padding(.leading, 84)
        }
        .padding(.bottom, 76)
        .transition(.opacity)
      }

      // 慢源卡顿温和建议浮层（不打断播放）
      if controller.slowSourceAlertVisible && controller.errorMessage == nil {
        VStack {
          HStack(spacing: 16) {
            Image(systemName: "tortoise.fill")
              .font(.system(size: 20, weight: .semibold))
              .foregroundStyle(Color(hex: 0xFFD98A))
            Text("当前片源缓冲较慢，建议切换备用线路或兼容版本")
              .font(.system(size: 19, weight: .semibold))
              .foregroundStyle(.white)
            if controller.availableVersions.count > 1 {
              Button("切换版本") {
                activeShelfTab = .info
                showHUD = true
                showShelf = true
              }
              .buttonStyle(
                TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 8))
            }
            Button("切换线路") {
              controller.switchToNextRoute()
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 8))
          }
          .padding(.horizontal, 26)
          .padding(.vertical, 14)
          .tvPlayerGlass(in: Capsule())
          .padding(.top, 46)
          Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
      }

      // 轻量操作反馈 Toast
      if let notice = controller.transientNotice {
        VStack {
          TVToastBanner(message: notice)
            .padding(.top, controller.slowSourceAlertVisible ? 120 : 48)
          Spacer()
        }
        .allowsHitTesting(false)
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
          .padding(.trailing, 84)
          .padding(.bottom, showShelf ? 410 : 230)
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
      controller.setSubtitleBottomClearance(showHUD ? 310 : 0)
      hudFocus = .timeline
      scheduleHUDHide()
    }
    .onChange(of: showHUD) { _, visible in
      controller.setSubtitleBottomClearance(visible ? (showShelf ? 520 : 310) : 0)
      if visible && !showShelf {
        hudFocus = .timeline
      }
    }
    .onChange(of: showShelf) { _, open in
      controller.setSubtitleBottomClearance(showHUD ? (open ? 520 : 310) : 0)
      if !open {
        logExportServer.stop()
        hudFocus = .timeline
        scheduleHUDHide()
      }
    }
    .onChange(of: scenePhase) { previous, phase in
      if previous == .active { controller.rememberVideoForBackground() }
      if phase == .active { controller.restoreVideoOnActivation() }
    }
    .onDisappear {
      hudHideTask?.cancel()
      logExportServer.stop()
      controller.onRequestNextEpisode = nil
      controller.onExpandMultipartQueue = nil
      controller.stop(resetDisplayCriteria: true)
    }
    .onPlayPauseCommand {
      if controller.scanMultiplier != 0 {
        controller.commitScanAndResume()
        revealHUD()
        return
      }
      let didSkip = controller.handlePlayPauseCommand()
      if !didSkip {
        revealHUD()
      }
    }
    .onExitCommand {
      if controller.scanMultiplier != 0 {
        controller.stopScanning()
        revealHUD()
      } else if showShelf {
        withAnimation(.easeInOut(duration: 0.2)) { showShelf = false }
      } else if showHUD && controller.isPlaying
        && ProcessInfo.processInfo.environment["MP_TV_KEEP_PLAYER_HUD"] != "1"
      {
        withAnimation(.easeOut(duration: 0.22)) { showHUD = false }
      } else {
        controller.stop(resetDisplayCriteria: true)
        onClose()
      }
    }
    .onMoveCommand { direction in
      revealHUD()
      switch direction {
      case .left:
        if !showShelf && (hudFocus == .timeline || hudFocus == nil) {
          controller.seek(by: -10)
        }
      case .right:
        if !showShelf && (hudFocus == .timeline || hudFocus == nil) {
          controller.seek(by: 10)
        }
      case .down:
        if !showShelf {
          withAnimation(.easeInOut(duration: 0.22)) { showShelf = true }
        }
      case .up:
        if !showShelf && controller.engine?.selectedDiscTitle != nil {
          activeShelfTab = .chapters
          withAnimation(.easeInOut(duration: 0.22)) { showShelf = true }
        }
      @unknown default:
        break
      }
    }
  }

  // MARK: - Native Apple TV Bottom-Anchored HUD

  private var hudOverlay: some View {
    VStack {
      Spacer()

      VStack(alignment: .leading, spacing: 18) {
        // 拖动抓帧预览浮窗
        if let target = controller.seekTarget {
          scrubPreviewBanner(target: target)
        }

        // 底部标题区（左）+ 圆形 Liquid Glass 快捷按钮组（右），顶部 80% 画面完全纯净无遮挡
        HStack(alignment: .bottom, spacing: 24) {
          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
              if let sub = controller.subtitle, !sub.isEmpty {
                Text(sub)
                  .font(.system(size: 19, weight: .semibold))
                  .foregroundStyle(Color.white.opacity(0.84))
              }
              if !controller.videoSpecSummary.isEmpty {
                if let sub = controller.subtitle, !sub.isEmpty {
                  Text("·").foregroundStyle(Color.white.opacity(0.38))
                }
                Text(controller.videoSpecSummary)
                  .font(.system(size: 17, weight: .semibold))
                  .foregroundStyle(Color.white.opacity(0.76))
              }
              Text("·").foregroundStyle(Color.white.opacity(0.38))
              HStack(spacing: 6) {
                Circle()
                  .fill(controller.isReconnecting ? Color(hex: 0xFFD98A) : Color(hex: 0x75E6A3))
                  .frame(width: 7, height: 7)
                Text(controller.routeLabel)
                  .font(.system(size: 16, weight: .semibold))
                  .foregroundStyle(Color(hex: 0xC6F6D8))
              }
            }

            Text(controller.title)
              .font(.system(size: 36, weight: .bold))
              .foregroundStyle(.white)
              .lineLimit(1)
              .shadow(color: .black.opacity(0.55), radius: 10, y: 4)
          }

          Spacer(minLength: 20)

          // 右上圆形 Liquid Glass 快捷操作栏（上一集 / 下一集 / 字幕 / 音轨 / 超分 / 弹幕 / 更多）
          quickActionBar
        }

        // 聚焦进度条（默认焦点）+ 浮动白色时间胶囊 + 章节节点 + 剩余时间
        progressBarWithChapters

        // 底部补充胶囊标签行（原生 Apple TV 信息抽屉入口）
        HStack(spacing: 14) {
          HStack(spacing: 4) {
            ForEach(visibleShelfTabs) { tab in
              let isMultipartQueue = request.queue.allSatisfy { $0.partGroupID != nil }
              let tabTitle =
                (tab == .episodes && isMultipartQueue) ? L10n.text("选段") : L10n.text(tab.rawValue)
              Button(tabTitle) {
                if showShelf && activeShelfTab == tab {
                  withAnimation(.easeInOut(duration: 0.2)) { showShelf = false }
                } else {
                  activeShelfTab = tab
                  if tab == .diagnostics { refreshDiagnostics() }
                  withAnimation(.easeInOut(duration: 0.2)) { showShelf = true }
                }
              }
              .buttonStyle(
                TVTabItemButtonStyle(
                  isSelected: showShelf && activeShelfTab == tab,
                  horizontalPadding: 20,
                  verticalPadding: 9
                )
              )
              .focused($hudFocus, equals: .shelfTab(tab))
            }
          }
          .padding(4)
          .tvPlayerGlass(in: Capsule())

          Spacer()

          // 右下简洁时间与预计结束
          HStack(spacing: 12) {
            if let skip = controller.skipWindow {
              Button(skip.label) {
                controller.skipCurrentWindow()
              }
              .buttonStyle(
                TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 9))
            }
            if controller.durationSec > controller.currentTimeSec {
              let remain = Int(controller.durationSec - controller.currentTimeSec)
              Text("预计 \(TVFormatters.clockTime(addingSeconds: remain)) 结束")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.74))
                .monospacedDigit()
            }
            Text(TVFormatters.clockTime())
              .font(.system(size: 19, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.90))
              .monospacedDigit()
          }
        }
        .focusSection()

        if showShelf {
          infoShelfTray
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .padding(.horizontal, 84)
      .padding(.bottom, 48)
      .padding(.top, 90)
      .background(
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0.0),
            .init(color: Color.black.opacity(0.36), location: 0.28),
            .init(color: Color.black.opacity(0.76), location: 0.72),
            .init(color: Color.black.opacity(0.88), location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
        .ignoresSafeArea(edges: .bottom)
      )
    }
  }

  /// 进度条右上方的圆形 Liquid Glass 快捷按钮组。
  private var quickActionBar: some View {
    HStack(spacing: 12) {
      if request.currentIndex > 0 {
        Button {
          playQueueItem(at: request.currentIndex - 1)
        } label: {
          Image(systemName: "backward.end.fill")
        }
        .buttonStyle(TVPlayerActionCircleStyle())
        .focused($hudFocus, equals: .quickAction("prev"))
        .accessibilityLabel("上一集")
      }

      if request.currentIndex + 1 < request.queue.count {
        Button {
          playQueueItem(at: request.currentIndex + 1)
        } label: {
          Image(systemName: "forward.end.fill")
        }
        .buttonStyle(TVPlayerActionCircleStyle())
        .focused($hudFocus, equals: .quickAction("next"))
        .accessibilityLabel("下一集")
      }

      Button {
        openShelf(.tracks)
      } label: {
        Image(systemName: "captions.bubble")
      }
      .buttonStyle(
        TVPlayerActionCircleStyle(
          isActive: controller.subtitleTracks.contains(where: \.isSelected))
      )
      .focused($hudFocus, equals: .quickAction("subtitles"))
      .accessibilityLabel("字幕与音轨")

      Button {
        openShelf(.adjustments)
      } label: {
        Image(systemName: "sparkles.tv")
      }
      .buttonStyle(
        TVPlayerActionCircleStyle(
          isActive: controller.lineArtMode != .off || controller.upscalingEnabled)
      )
      .focused($hudFocus, equals: .quickAction("upscale"))
      .accessibilityLabel("画质与超分")

      if controller.danmakuAvailable {
        Button {
          controller.toggleDanmaku()
        } label: {
          Image(systemName: controller.danmakuVisible ? "text.bubble.fill" : "text.bubble")
        }
        .buttonStyle(TVPlayerActionCircleStyle(isActive: controller.danmakuVisible))
        .focused($hudFocus, equals: .quickAction("danmaku"))
        .accessibilityLabel("开关弹幕")
      }

      Button {
        if showShelf {
          withAnimation(.easeInOut(duration: 0.2)) { showShelf = false }
        } else {
          openShelf(.diagnostics)
        }
      } label: {
        Image(systemName: "ellipsis")
      }
      .buttonStyle(TVPlayerActionCircleStyle(isActive: showShelf))
      .focused($hudFocus, equals: .quickAction("more"))
      .accessibilityLabel("更多选项与诊断")
    }
    .focusSection()
  }

  /// 浮动抓帧缩略图与扫描倍速指示。
  private func scrubPreviewBanner(target: Double) -> some View {
    HStack(spacing: 16) {
      if let preview = controller.preview {
        Image(uiImage: preview)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .frame(width: 300, height: 168)
          .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
          }
      } else if let url = controller.previewImageURL {
        TVRemoteImage(
          url: url, authToken: TVSessionManager.shared.activeToken,
          instanceOrigin: TVSessionManager.shared.activeServerAddress?.origin,
          contentMode: .fit, fallbackIcon: ""
        )
        .frame(width: 300, height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      }
      VStack(alignment: .leading, spacing: 6) {
        if controller.scanMultiplier != 0 {
          Text(
            controller.scanMultiplier > 0
              ? "快进 \(controller.scanMultiplier)×" : "快退 \(abs(controller.scanMultiplier))×"
          )
          .font(.system(size: 18, weight: .bold))
          .foregroundStyle(Color(hex: 0xFFD98A))
        }
        Text(TVFormatters.duration(seconds: Int(target)))
          .font(.system(size: 28, weight: .bold, design: .monospaced))
          .foregroundStyle(.white)
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 10)
      .tvPlayerGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
  }

  /// 带白色浮动时间胶囊、章节圆点与剩余时间的影院进度轨。
  private var progressBarWithChapters: some View {
    let displayTime = controller.seekTarget ?? controller.currentTimeSec
    let remainingSec = max(0, Int((controller.durationSec - displayTime).rounded()))
    let isTimelineFocused = hudFocus == .timeline

    return Button {
      if controller.scanMultiplier != 0 {
        controller.commitScanAndResume()
      } else {
        controller.togglePlayPause()
      }
      revealHUD()
    } label: {
      VStack(spacing: 10) {
        GeometryReader { geo in
          let ratio =
            controller.durationSec > 0
            ? min(1, max(0, displayTime / controller.durationSec))
            : 0
          let trackHeight: CGFloat = isTimelineFocused ? 10 : 7
          let knobX = geo.size.width * ratio

          ZStack(alignment: .leading) {
            Capsule()
              .fill(Color.white.opacity(0.24))
              .frame(height: trackHeight)
            Capsule()
              .fill(Color.white)
              .frame(width: max(trackHeight, knobX), height: trackHeight)

            if controller.durationSec > 0 {
              ForEach(Array(controller.chapters.enumerated()), id: \.offset) { _, ch in
                let pos = min(1, max(0, Double(ch.startMs) / 1000.0 / controller.durationSec))
                Circle()
                  .fill(Color.white.opacity(0.88))
                  .frame(width: 7, height: 7)
                  .offset(x: geo.size.width * pos - 3.5)
              }
            }

            // 白色播放头圆珠
            Circle()
              .fill(Color.white)
              .frame(width: isTimelineFocused ? 20 : 14, height: isTimelineFocused ? 20 : 14)
              .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
              .offset(x: max(0, min(geo.size.width - 14, knobX - (isTimelineFocused ? 10 : 7))))
          }
          .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 22)

        HStack(alignment: .center) {
          // 左侧当前时间白色胶囊 + 当前章节名
          HStack(spacing: 12) {
            Text(TVFormatters.duration(seconds: Int(displayTime)))
              .font(.system(size: 18, weight: .bold, design: .monospaced))
              .foregroundStyle(isTimelineFocused ? Color(hex: 0x0A0C12) : .white)
              .padding(.horizontal, 12)
              .padding(.vertical, 4)
              .background(
                Capsule()
                  .fill(isTimelineFocused ? Color.white : Color.white.opacity(0.18))
              )
            if let ch = controller.currentChapterTitle, !ch.isEmpty {
              Text(ch)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.76))
                .lineLimit(1)
            }
          }
          Spacer()
          HStack(spacing: 12) {
            Text("左右键 ±10s · 确认键暂停/播放")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(Color.white.opacity(isTimelineFocused ? 0.64 : 0.40))
            Text("-\(TVFormatters.duration(seconds: remainingSec))")
              .font(.system(size: 19, weight: .semibold, design: .monospaced))
              .foregroundStyle(Color.white.opacity(0.86))
          }
        }
      }
      .padding(.vertical, 6)
    }
    .buttonStyle(TVTimelineScrubButtonStyle())
    .focused($hudFocus, equals: .timeline)
    .focusSection()
  }

  // MARK: - Expandable Info Shelf Tray

  private var infoShelfTray: some View {
    VStack(alignment: .leading, spacing: 18) {
      switch activeShelfTab {
      case .info:
        infoTabContent
      case .episodes:
        episodesTabContent
      case .tracks:
        tracksTabContent
      case .adjustments:
        adjustmentsShelf
      case .chapters:
        chaptersShelf
      case .danmaku:
        danmakuTabContent
      case .diagnostics:
        diagnosticsTabContent
      }
    }
    .padding(26)
    .tvLiquidGlass(cornerRadius: 28, tintOpacity: 0.14, rimOpacity: 0.28, shadowOpacity: 0.50)
    .focusSection()
  }

  private var infoTabContent: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 24) {
        VStack(alignment: .leading, spacing: 6) {
          Text(controller.title)
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(.white)
          if let sub = controller.subtitle, !sub.isEmpty {
            Text(sub)
              .font(.system(size: 18))
              .foregroundStyle(Color.white.opacity(0.74))
          }
        }
        Spacer()
        Button(controller.aspectFill ? "画面：铺满裁剪" : "画面：等比适应") {
          controller.toggleAspectFill()
        }
        .buttonStyle(
          TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 9))
        Button("快退扫描") {
          controller.stepMultiSpeedScan(forward: false)
        }
        .buttonStyle(
          TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 9))
        Button("快进扫描") {
          controller.stepMultiSpeedScan(forward: true)
        }
        .buttonStyle(
          TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 9))
        Button(controller.isPlaying ? "暂停" : "播放") {
          controller.togglePlayPause()
        }
        .buttonStyle(
          TVPillButtonStyle(variant: .primary, horizontalPadding: 24, verticalPadding: 9))
      }

      if controller.availableVersions.count > 1 {
        HStack(spacing: 12) {
          Text("片源版本")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.68))
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
              ForEach(controller.availableVersions, id: \.id) { source in
                Button(source.name ?? source.container?.uppercased() ?? "默认版本") {
                  controller.switchMediaSource(to: source)
                }
                .buttonStyle(
                  TVPillButtonStyle(
                    variant: source.id == controller.activeMediaSourceID ? .selected : .glass,
                    horizontalPadding: 18,
                    verticalPadding: 8
                  )
                )
              }
            }
          }
        }
      }
    }
  }

  private var episodesTabContent: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 14) {
        ForEach(Array(request.queue.enumerated()), id: \.element.id) { idx, item in
          Button(item.subtitle ?? item.title) {
            playQueueItem(at: idx)
          }
          .buttonStyle(
            TVPillButtonStyle(
              variant: idx == request.currentIndex ? .selected : .glass,
              horizontalPadding: 22,
              verticalPadding: 10
            )
          )
        }
      }
    }
  }

  private var tracksTabContent: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(alignment: .top, spacing: 36) {
        VStack(alignment: .leading, spacing: 10) {
          Text("音轨")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.68))
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
              ForEach(controller.audioTracks) { t in
                let badge = t.isAtmos ? " · Atmos" : (t.isDTSX ? " · DTS:X" : "")
                Button(t.label + badge) { controller.selectAudioTrack(id: t.id) }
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
            .foregroundStyle(Color.white.opacity(0.68))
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

      // 字幕样式风格 + 仅强制字幕 + 第二字幕
      HStack(spacing: 14) {
        Text("字幕样式")
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.66))
        ForEach(PlaybackSubtitleRenderMode.allCases) { mode in
          Button(mode.title) {
            controller.setSubtitleRenderMode(mode)
          }
          .buttonStyle(
            TVPillButtonStyle(
              variant: controller.subtitleRenderMode == mode ? .selected : .glass,
              horizontalPadding: 18,
              verticalPadding: 8
            )
          )
        }
        Button(controller.forcedSubtitlesOnly ? "强制字幕：仅强制" : "强制字幕：全部") {
          controller.toggleForcedSubtitlesOnly()
        }
        .buttonStyle(
          TVPillButtonStyle(
            variant: controller.forcedSubtitlesOnly ? .selected : .glass,
            horizontalPadding: 18,
            verticalPadding: 8
          )
        )
      }

      #if !AETHER_ENGINE_LEGACY
        if controller.subtitleTracks.count > 1 {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
              Text("第二字幕")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.66))
              Button("关闭") { controller.selectSecondary(nil) }
                .buttonStyle(
                  TVPillButtonStyle(
                    variant: controller.secondary == nil ? .selected : .glass,
                    horizontalPadding: 18, verticalPadding: 8))
              ForEach(controller.subtitleTracks.filter { !$0.isSelected }) { track in
                Button(track.label) { controller.selectSecondary(Int(track.id)) }
                  .buttonStyle(
                    TVPillButtonStyle(
                      variant: controller.secondary == Int(track.id) ? .selected : .glass,
                      horizontalPadding: 18, verticalPadding: 8))
              }
            }
          }
        }
      #endif
    }
  }

  private var adjustmentsShelf: some View {
    VStack(alignment: .leading, spacing: 16) {
      // 倍速与音画偏移
      HStack(spacing: 14) {
        Text("倍速")
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.68))
        ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { rate in
          Button("\(String(format: "%g", rate))×") { controller.setSpeed(rate) }
            .buttonStyle(
              TVPillButtonStyle(
                variant: rate == controller.playbackSpeed ? .selected : .glass,
                horizontalPadding: 18, verticalPadding: 8))
        }
        Spacer(minLength: 16)
        HStack(spacing: 10) {
          Button("字幕 −") { controller.adjustDelay(audio: false, milliseconds: -100) }
          Text("\(controller.subtitleDelay) ms")
            .font(.system(size: 17, weight: .medium, design: .monospaced))
            .foregroundStyle(.white)
          Button("字幕 +") { controller.adjustDelay(audio: false, milliseconds: 100) }
          #if !AETHER_ENGINE_LEGACY
            Button("音频 −") { controller.adjustDelay(audio: true, milliseconds: -100) }
            Text("\(controller.audioDelay) ms")
              .font(.system(size: 17, weight: .medium, design: .monospaced))
              .foregroundStyle(.white)
            Button("音频 +") { controller.adjustDelay(audio: true, milliseconds: 100) }
          #endif
        }
        .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 16, verticalPadding: 8))
      }

      // 超分与动漫线稿增强（tvOS 26+）
      if PlaybackEnginePreferences.supportsVideoUpscaling {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 10) {
            Text("画质超分")
              .font(.system(size: 17, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.68))
            Button(controller.upscalingEnabled ? "SDR 超分：开" : "SDR 超分：关") {
              controller.toggleUpscaling()
            }
            .buttonStyle(
              TVPillButtonStyle(
                variant: controller.upscalingEnabled ? .selected : .glass,
                horizontalPadding: 18, verticalPadding: 8))
            ForEach(PlaybackUpscaleLineArtMode.allCases) { mode in
              Button(mode == .off ? "线稿：关" : mode.title) {
                controller.setLineArtMode(mode)
              }
              .buttonStyle(
                TVPillButtonStyle(
                  variant: controller.lineArtMode == mode ? .selected : .glass,
                  horizontalPadding: 16, verticalPadding: 8))
            }
            if controller.lineArtMode != .off {
              ForEach(PlaybackUpscaleModelSize.allCases) { size in
                Button(size.title) { controller.setLineArtSize(size) }
                  .buttonStyle(
                    TVPillButtonStyle(
                      variant: controller.lineArtSize == size ? .selected : .glass,
                      horizontalPadding: 14, verticalPadding: 8))
              }
            }
          }
        }
      }

      // 本剧片头跳过策略
      HStack(spacing: 10) {
        Text("本剧跳过策略")
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.68))
        Button("跟随全局") { controller.setSeriesSkipPolicy(nil) }
          .buttonStyle(
            TVPillButtonStyle(
              variant: controller.seriesSkipPolicyOverride == nil ? .selected : .glass,
              horizontalPadding: 16, verticalPadding: 8))
        ForEach(PlaybackIntroSkipPolicy.allCases) { policy in
          Button(policy.title) { controller.setSeriesSkipPolicy(policy) }
            .buttonStyle(
              TVPillButtonStyle(
                variant: controller.seriesSkipPolicyOverride == policy ? .selected : .glass,
                horizontalPadding: 16, verticalPadding: 8))
        }
      }
    }
  }

  /// 标题和章节分成上下两行，左右选择、确认后收起，返回键仅关闭面板。
  private var chaptersShelf: some View {
    let titles = controller.engine?.discTitles ?? []
    let selected = controller.engine?.selectedDiscTitle?.id
    return VStack(alignment: .leading, spacing: 18) {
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
          .font(.system(size: 19))
          .foregroundStyle(Color.white.opacity(0.68))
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

  private var danmakuTabContent: some View {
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

  private var diagnosticsTabContent: some View {
    HStack(alignment: .top, spacing: 30) {
      VStack(alignment: .leading, spacing: 10) {
        Text(diagnosticText)
          .font(.system(size: 17, design: .monospaced))
          .foregroundStyle(.white)
          .lineSpacing(3)
        HStack(spacing: 12) {
          Button("刷新数据") { refreshDiagnostics() }
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 9))
          Button(logExportServer.exportURLString == nil ? "开启局域网日志导出" : "关闭导出服务") {
            if logExportServer.exportURLString != nil {
              logExportServer.stop()
            } else {
              refreshDiagnostics()
              let fullText = TVPlaybackLogStore.shared.exportText(
                diagnosticSnapshot: diagnosticText)
              logExportServer.start(logText: fullText)
            }
          }
          .buttonStyle(
            TVPillButtonStyle(
              variant: logExportServer.exportURLString != nil ? .selected : .primary,
              horizontalPadding: 20, verticalPadding: 9))
        }
        if let err = logExportServer.errorMessage {
          Text(err)
            .font(.system(size: 16))
            .foregroundStyle(Color(hex: 0xFFA3AB))
        }
      }
      Spacer()
      if let exportQR = logExportServer.qrImage {
        VStack(spacing: 8) {
          Image(uiImage: exportQR)
            .interpolation(.none)
            .resizable()
            .frame(width: 210, height: 210)
            .padding(12)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
          Text("手机扫码下载完整日志（\(logExportServer.secondsRemaining)s）")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.white)
            .monospacedDigit()
        }
      } else if let diagnosticImage {
        VStack(spacing: 8) {
          Image(uiImage: diagnosticImage)
            .interpolation(.none)
            .resizable()
            .frame(width: 210, height: 210)
            .padding(12)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
          Text("扫码复制实时脱敏诊断")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.84))
        }
      }
    }
  }

  /// 打开指定的底部补充抽屉并保持 HUD 可见。
  private func openShelf(_ tab: ShelfTab) {
    activeShelfTab = tab
    if tab == .diagnostics { refreshDiagnostics() }
    withAnimation(.easeInOut(duration: 0.2)) {
      showHUD = true
      showShelf = true
    }
  }

  /// 扫码内容与展示内容保持同一时间快照，不包含会话信息和片源地址。
  private func refreshDiagnostics() {
    diagnosticText = controller.diagnostics
    diagnosticImage = TVSessionManager.generateQRCode(from: diagnosticText)
  }

  /// 确认选择后恢复播放画面的遥控器控制。
  private func closeNavigation() {
    navigationFocus = nil
    showShelf = false
    scheduleHUDHide()
  }

  /// 切集保留显示模式与画质偏好，不复用上一集的断点，避免 HDMI 黑屏重握手。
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
    controller.start(request: updated, preserveDisplayCriteria: true)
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
