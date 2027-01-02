import AVFoundation
import AetherEngine
import Combine
import MoviePilotCore
import MoviePilotSession
import UIKit

/// 将 AetherEngine 的异步会话与原生播放器控件、音轨和画中画连接。
@MainActor
final class AetherPlaybackEngine {
  /// 当前加载上下文，供硬解抛错、首帧前报错或无帧黑屏时在同一环回地址上自动回退软解。
  private struct ActiveLoadContext {
    let source: EngineMediaSource
    let playableURL: URL
    let isAudio: Bool
    let startPositionMs: Int
    let initialSubtitle: URL?
  }

  private(set) var audioDelayMs = 0
  private(set) var subtitleDelayMs = 0
  private let player: AetherEngine
  private var surface: AetherPlayerView?
  private var subtitles: AetherSubtitleOverlayView?
  private var subscriptions: Set<AnyCancellable> = []
  private var loadTask: Task<Void, Never>?
  private var seekTask: Task<Void, Never>?
  private var proxy: LoopbackAuthProxy?
  private var pendingSubtitle: URL?
  private var externalSubtitleIDs: [URL: Int] = [:]
  private var discDurationMs: Int?
  private var aspectFill = false
  private var hasFailed = false
  private var currentRate: Float = 1
  private var activeLoadContext: ActiveLoadContext?
  private var didAttemptSoftwareFallback = false
  private var isRetryingSoftwareDecode = false
  private var restoringVideo = false
  private(set) var isUsingSoftwareDecode = false
  private(set) var isReady = false
  private(set) var wantsPlayback = false

  var onStateChanged: ((PlaybackEngineState) -> Void)?
  var onTracksChanged: (() -> Void)?

  /// 初始化引擎。系统锁屏控件和播放进度由 App 驱动。
  convenience init() throws {
    #if AETHER_ENGINE_LEGACY
      self.init(player: try AetherEngine())
    #else
      self.init(player: AetherEngine())
    #endif
  }

  /// 绑定独立会话，允许用真实的引擎事件验证中断与画面恢复。
  init(player: AetherEngine) {
    self.player = player
    #if !AETHER_ENGINE_LEGACY
      player.rendererAudioSessionActivationEnabled = false
      player.deactivatesAudioSessionOnStop = true
      player.maximumSubtitleAdvanceSeconds = 0
    #endif
    bindEvents()
  }

  var nativePlayerLayer: AVPlayerLayer? { surface == nil ? nil : player.nativePlayerLayer }
  var softwarePiPSource: SoftwarePiPSource? { surface == nil ? nil : player.softwarePiPSource }
  var isPlaying: Bool { player.state == .playing }
  var isEnded: Bool { player.state == .ended || reachedDiscEnd }
  private var reachedDiscEnd = false
  /// 6.x 通过有限的媒体时长区分可定位内容与直播。
  var isSeekable: Bool {
    #if AETHER_ENGINE_LEGACY
      isReady && !isEnded && player.duration > 0
    #else
      isReady && !isEnded && player.canSeek
    #endif
  }
  var currentTimeMs: Int { Self.milliseconds(player.currentTime) }
  /// 兼容引擎可能上报完整容器时长，标题自身声明的出点优先。
  var durationMs: Int {
    if let discDurationMs, discDurationMs > 0 { return discDurationMs }
    if let title = player.selectedDiscTitle, title.durationSeconds > 0 {
      return Self.milliseconds(title.durationSeconds)
    }
    return Self.milliseconds(player.duration)
  }
  var maxRate: Float { player.maxSupportedRate }
  var hasRenderedFrame: Bool { player.hasFirstFrameReadyForDisplay }

  /// 后台回收会保留播放位置和轨道，但已没有可播放的视频管线。6.x 此时后端为空。
  var needsVideoRestore: Bool {
    guard isReady, !hasFailed, !isEnded, surface != nil, activeLoadContext?.isAudio == false
    else { return false }
    #if AETHER_ENGINE_LEGACY
      return player.state == .paused && player.playbackBackend == .none
    #else
      return player.needsForegroundVideoRestore
    #endif
  }

  /// 目录原盘的其他标题在实际载入时才取得章节。
  var discChapters: [PlaybackChapter] {
    var markers = player.discChapters
    if markers.isEmpty { markers = player.mediaChapters }
    return markers.map {
      PlaybackChapter(startMs: Self.milliseconds($0.startSeconds), title: $0.name, imageUrl: nil)
    }
  }

  var rate: Float {
    get { currentRate }
    set {
      currentRate = min(max(0.5, newValue), maxRate)
      // 兼容内核会把非零倍速直接写入 AVPlayer，暂停时只记录选择。
      if isReady && wantsPlayback { player.setRate(currentRate) }
    }
  }

  var audioTracks: [EngineTrack] {
    player.audioTracks.map { track in
      EngineTrack(track: track, selected: track.id == player.activeAudioTrackIndex)
    }
  }

  var subtitleTracks: [EngineTrack] {
    player.subtitleTracks.filter { !$0.isExternal }.map { track in
      EngineTrack(track: track, selected: track.id == player.activeSubtitleTrackIndex)
    }
  }

  /// 诊断使用实时内核状态，不读播放 URL、标题或请求头。
  func diagnostics(route: PlaybackRouteKind?) -> String {
    PlaybackDiagnostic.summary(player: player, route: route, software: isUsingSoftwareDecode)
  }

  /// 仅在支持独立抓帧的引擎中生成拖动缩略图。
  func preview(at positionMs: Int) async -> UIImage? {
    #if !AETHER_ENGINE_LEGACY
      if let frame = await player.scrubThumbnail(atSeconds: Double(positionMs) / 1000) {
        return UIImage(cgImage: frame)
      }
    #endif
    return nil
  }

  /// 偏移以本次播放为单位设置，切换线路后重新应用。
  func adjustDelay(audio: Bool, delta: Int) {
    if audio {
      #if !AETHER_ENGINE_LEGACY
        audioDelayMs = min(2000, max(-2000, audioDelayMs + delta))
        player.setAudioDelay(Double(audioDelayMs) / 1000)
      #endif
    } else {
      subtitleDelayMs = min(10000, max(-10000, subtitleDelayMs + delta))
      #if !AETHER_ENGINE_LEGACY
        // 仅在用户实际调负偏移时启用提前预读窗口，避免平白占用解码预算。
        player.maximumSubtitleAdvanceSeconds = subtitleDelayMs < 0 ? 10 : 0
        player.setSoftwareSubtitleDelay(Double(subtitleDelayMs) / 1000)
      #endif
    }
  }

  #if !AETHER_ENGINE_LEGACY
    var secondarySubtitleID: String? { player.activeSecondarySubtitleTrackIndex.map(String.init) }

    /// 第二轨和主轨必须不同，关闭时立即释放对应字幕。
    func selectSecondary(_ id: String?) {
      if let id, let index = Int(id), index != player.activeSubtitleTrackIndex {
        player.selectSecondarySubtitleTrack(index: index)
      } else {
        player.clearSecondarySubtitle()
      }
    }
  #endif

  var discTitles: [TitleInfo] { player.discTitles }
  var selectedDiscTitleID: Int? { player.selectedDiscTitle?.id }

  /// 把引擎的渲染表面挂在原有的控件与弹幕下方。
  func attachVideoContainer(_ container: UIView) {
    let video = AetherPlayerView(frame: container.bounds)
    video.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    video.isUserInteractionEnabled = false
    container.addSubview(video)
    player.bind(view: video)
    surface = video

    let overlay = AetherSubtitleOverlayView(frame: container.bounds)
    overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    container.addSubview(overlay)
    subtitles = overlay
    observeSubtitles()
    Task { [weak overlay] in
      let fonts = await Task.detached { try? SubtitleFontLibrary.shared.preparePlayback() }.value
      guard let overlay, overlay.superview != nil, let fonts else { return }
      overlay.installFonts(fonts)
    }
  }

  /// 从片源起始位置加载。凭据经已有环回代理按原始同源边界发送。
  func load(
    source: EngineMediaSource, isAudio: Bool, startPositionMs: Int,
    autoPlay: Bool, aspectFill: Bool, rate: Float, subtitle: URL?
  ) {
    wantsPlayback = autoPlay
    pendingSubtitle = subtitle
    reachedDiscEnd = false
    discDurationMs = source.bluRayDurationMs
    currentRate = rate
    hasFailed = false
    isReady = false
    didAttemptSoftwareFallback = false
    isRetryingSoftwareDecode = false
    activeLoadContext = nil
    let initialForceSoftware = isAudio || PlaybackEnginePreferences.forcesSoftwareDecoding
    isUsingSoftwareDecode = initialForceSoftware
    setAspectFill(aspectFill)
    loadTask = Task { [weak self] in
      guard let self else { return }
      do {
        let url = try await self.playableURL(for: source)
        try Task.checkCancellation()
        let context = ActiveLoadContext(
          source: source,
          playableURL: url,
          isAudio: isAudio,
          startPositionMs: startPositionMs,
          initialSubtitle: self.pendingSubtitle
        )
        self.activeLoadContext = context
        try await self.performLoad(context: context, forceSoftware: initialForceSoftware)
      } catch {
        guard !Task.isCancelled else { return }
        if self.retryWithSoftwareDecode(fromPositionMs: startPositionMs) {
          return
        }
        self.publishFailure()
      }
    }
  }

  /// 硬解在加载期报错、首帧前报错或播后黑屏无帧时，在同一代理地址上自动切软解重试一次。
  @discardableResult
  func retryWithSoftwareDecode(fromPositionMs positionMs: Int? = nil) -> Bool {
    guard !hasFailed, !isUsingSoftwareDecode, !didAttemptSoftwareFallback,
      let context = activeLoadContext, !context.isAudio
    else { return false }
    didAttemptSoftwareFallback = true
    isUsingSoftwareDecode = true
    isRetryingSoftwareDecode = true
    isReady = false
    loadTask?.cancel()
    player.stop()
    onStateChanged?(.opening)
    let resumeMs = positionMs ?? context.startPositionMs
    loadTask = Task { [weak self] in
      guard let self else { return }
      defer { self.isRetryingSoftwareDecode = false }
      do {
        try Task.checkCancellation()
        try await self.performLoad(
          context: context, forceSoftware: true, overrideStartMs: resumeMs)
      } catch {
        guard !Task.isCancelled else { return }
        self.publishFailure()
      }
    }
    return true
  }

  /// 按指定解码路径执行底层媒体加载并在就绪后同步字幕、倍速与播放状态。
  private func performLoad(
    context: ActiveLoadContext, forceSoftware: Bool, overrideStartMs: Int? = nil
  ) async throws {
    var options = LoadOptions(audioOnly: context.isAudio)
    if !context.isAudio { PlaybackEnginePreferences.applyCinemaOptions(&options) }
    // 内核在后台释放视频后会重用首次加载的选项。视频始终由宿主在加载完成后决定是否播放。
    options.autoplay = context.isAudio && wantsPlayback
    options.preferredDecodePath = forceSoftware ? .software : .automatic
    options.forwardBufferSegments = PlaybackEnginePreferences.readAheadProfile.forwardBufferSegments
    options.prepareNativeSubtitles = !context.isAudio
    #if !AETHER_ENGINE_LEGACY
      if UserDefaults.standard.bool(forKey: "nativeV2.playback.audioNightMode") {
        options.audioShaping = AudioShaping(dialogueGainDB: 3, compressor: .night)
      }
    #endif
    let initialSubtitle = pendingSubtitle ?? context.initialSubtitle
    if let initialSubtitle {
      options.externalSubtitles = [
        ExternalSubtitleTrack(url: initialSubtitle, httpHeaders: [:])
      ]
    }
    let effectiveStartMs = overrideStartMs ?? context.startPositionMs
    let start = effectiveStartMs > 0 ? Double(effectiveStartMs) / 1_000 : nil
    let title = context.source.bluRayPlaylistID.map(Int.init)
    #if !AETHER_ENGINE_LEGACY
      if title != nil, context.playableURL.isFileURL,
        (try? context.playableURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
      {
        let directory = try await Task.detached {
          try LocalBluRayDirectory(context.playableURL)
        }.value
        try Task.checkCancellation()
        try await player.load(
          source: .custom(directory), startPosition: start, options: options, discTitleID: title
        )
      } else {
        try await player.load(
          url: context.playableURL, startPosition: start, options: options, discTitleID: title)
      }
    #else
      try await player.load(
        url: context.playableURL, startPosition: start, options: options, discTitleID: title)
    #endif
    try Task.checkCancellation()
    if let title, player.selectedDiscTitle?.id != title {
      throw URLError(.cannotDecodeContentData)
    }
    if let initialSubtitle,
      let track = player.subtitleTracks.first(where: \.isExternal)
    {
      externalSubtitleIDs[initialSubtitle] = track.id
    }
    finishLoading()
  }

  /// 首次载入和后台重建共用最新的字幕、延迟、倍速和播放意图。
  private func finishLoading() {
    isReady = true
    adjustDelay(audio: true, delta: 0)
    adjustDelay(audio: false, delta: 0)
    if let subtitle = pendingSubtitle {
      addExternalSubtitle(fileURL: subtitle)
    }
    if wantsPlayback {
      startReadyPlayback()
    } else {
      player.pause()
    }
    publishState()
  }

  /// 通过 App 管理的代理转发带自定义请求头的流和 HLS 子资源。
  private func playableURL(for source: EngineMediaSource) async throws -> URL {
    let needsSuffix = source.isoImage && source.url.pathExtension.lowercased() != "iso"
    let probe =
      source.probeDisc && !source.isoImage
      && !["mp4", "mkv", "ts", "m2ts", "webm", "m3u8", "iso"].contains(
        source.url.pathExtension.lowercased())
    guard !source.url.isFileURL, !source.headers.isEmpty || needsSuffix || probe else {
      return source.url
    }
    let proxy = try LoopbackAuthProxy(
      target: source.url, headers: source.headers, isoImage: needsSuffix)
    self.proxy = proxy
    let local = try await Task.detached { try proxy.start() }.value
    if probe, await LoopbackAuthProxy.hasUDFVolume(at: local) {
      return local.deletingPathExtension().appendingPathExtension("iso")
    }
    return local
  }

  /// 从主控、锁屏或加载过程记录播放意图。
  func play() {
    wantsPlayback = true
    if needsVideoRestore {
      restoreVideoIfNeeded()
    } else if isReady {
      startReadyPlayback()
    }
  }

  /// 显式开始播放后再应用倍速，避免载入时的速率回调覆盖暂停状态。
  private func startReadyPlayback() {
    player.play()
    rate = currentRate
  }

  /// 旋转后只接续意外暂停的同一视频，不对正常播放、缓冲或用户暂停的会话发出命令。
  func resumeVideoAfterTransition() {
    guard wantsPlayback, isReady, !hasFailed, !isEnded, surface != nil, !needsVideoRestore,
      player.state == .paused
        || (player.state == .playing && nativePlayerLayer?.player?.timeControlStatus == .paused)
    else { return }
    player.play()
  }

  /// 复用内核保留的播放点、标题及音字幕选择，重建期间收到的暂停或关闭优先。
  func restoreVideoIfNeeded() {
    guard needsVideoRestore else { return }
    isReady = false
    restoringVideo = true
    seekTask?.cancel()
    seekTask = nil
    onStateChanged?(.opening)
    loadTask = Task { [weak self] in
      guard let self, !Task.isCancelled else { return }
      defer { self.restoringVideo = false }
      do {
        try await self.player.reloadAtCurrentPosition()
        try Task.checkCancellation()
        self.finishLoading()
      } catch {
        guard !Task.isCancelled else { return }
        self.publishFailure()
      }
    }
  }

  /// 加载完成时也要尊重用户在加载期间按下的暂停。
  func pause() {
    wantsPlayback = false
    player.pause()
  }

  /// 按播放时间轴跳转，原盘章节也是相对时间，不能再叠加容器起始 PTS。
  func seek(toMs position: Int) {
    seekTask?.cancel()
    let seconds = Double(max(0, position)) / 1_000
    seekTask = Task { [weak self] in
      guard !Task.isCancelled, let self else { return }
      await self.player.seek(to: seconds)
      if !Task.isCancelled && !self.wantsPlayback { self.player.pause() }
    }
  }

  /// 系统画中画使用引擎的帧时钟确定可播放区间。
  func seekFromPictureInPicture(by seconds: Double, completion: @escaping () -> Void) {
    Task { [weak self] in
      defer { completion() }
      guard let self, seconds.isFinite, self.isSeekable else { return }
      let position = min(self.player.duration, max(0, self.player.currentTime + seconds))
      await self.player.seek(to: position)
    }
  }

  /// 保持画面缩放和字幕对齐。
  func setAspectFill(_ fill: Bool) {
    aspectFill = fill
    player.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    updateSubtitleGeometry()
  }

  /// 实时更新当前字幕叠加层的字号缩放倍率。
  func setSubtitleScale(_ scale: Double) {
    subtitles?.fontScale = CGFloat(scale)
  }

  /// 音轨 ID 使用实际容器流的索引。
  func selectAudioTrack(id: String) {
    if let index = Int(id) { player.selectAudioTrack(index: index) }
  }

  /// 手动切换内嵌字幕时清除之前的外挂选择。
  func selectSubtitleTrack(id: String) {
    pendingSubtitle = nil
    if let index = Int(id) { player.selectSubtitleTrack(index: index) }
  }

  /// 关闭字幕并阻止未完成的加载重新选回外挂。
  func deselectAllSubtitles() {
    pendingSubtitle = nil
    player.clearSubtitle()
  }

  /// 本地字幕作为引擎轨道注册并选择。同一字幕只注册一次。
  func addExternalSubtitle(fileURL: URL) {
    pendingSubtitle = fileURL
    guard isReady else { return }
    let id: Int
    if let registered = externalSubtitleIDs[fileURL] {
      id = registered
    } else {
      let track = player.addExternalSubtitleTrack(
        ExternalSubtitleTrack(url: fileURL, httpHeaders: [:]))
      id = track.id
      externalSubtitleIDs[fileURL] = id
    }
    player.selectSubtitleTrack(index: id)
  }

  /// 保留引擎后台解码，原生路径交给系统小窗显示字幕。
  func setPictureInPictureActive(_ active: Bool) {
    player.pictureInPictureActive = active
    player.setNativeSubtitleRendering(active)
  }

  /// 从已建立会话采集诊断字段，忽略地址和所有认证信息。
  func samplePlaybackInfo() -> PlaybackInformation {
    var info = PlaybackInformation()
    let width = player.sourceVideoWidth
    let height = player.sourceVideoHeight
    if width > 0 && height > 0 { info[.resolution] = "\(width) × \(height)" }
    if let codec = player.sourceVideoCodecName { info[.videoCodec] = codec.uppercased() }
    if let fps = player.sourceVideoFrameRate, fps > 0 {
      info[.fps] = String(format: "%.3g fps", fps)
    }
    if player.sourceVideoBitrate > 0 {
      info[.videoRate] = String(format: "%.2f Mbps", Double(player.sourceVideoBitrate) / 1_000_000)
    }
    info[.decoder] = player.activeVideoDecoder
    switch player.sourceVideoFormat {
    case .sdr: break
    case .hdr10: info[.hdr] = "HDR10"
    case .hdr10Plus: info[.hdr] = "HDR10+"
    case .dolbyVision: info[.hdr] = "Dolby Vision"
    case .hlg: info[.hdr] = "HLG"
    }
    if let audio = player.audioTracks.first(where: { $0.id == player.activeAudioTrackIndex }) {
      info[.audioCodec] = audio.isAtmos ? "Dolby Atmos" : audio.codec.uppercased()
      if audio.channels > 0 { info[.channels] = String(audio.channels) }
      if audio.bitrate > 0 { info[.audioRate] = "\(audio.bitrate / 1_000) kbps" }
    }
    let buffered = player.bufferedPosition - player.currentTime
    if buffered.isFinite && buffered > 0 { info[.buffer] = String(format: "%.1f s", buffered) }
    return info
  }

  /// 停止出图和网络请求，返回等待打开任务释放文件权限的句柄。
  @discardableResult
  func stop() -> Task<Void, Never>? {
    let opening = loadTask
    opening?.cancel()
    loadTask = nil
    seekTask?.cancel()
    seekTask = nil
    subscriptions.removeAll()
    if let surface {
      player.unbind(view: surface)
      surface.removeFromSuperview()
    }
    surface = nil
    subtitles?.releaseFonts()
    subtitles?.removeFromSuperview()
    subtitles = nil
    player.stop()
    proxy?.close()
    proxy = nil
    activeLoadContext = nil
    didAttemptSoftwareFallback = false
    isRetryingSoftwareDecode = false
    isUsingSoftwareDecode = false
    isReady = false
    wantsPlayback = false
    return opening
  }

  /// 合并引擎事件，并在 Combine 属性写入完成后读取快照。
  private func bindEvents() {
    player.clock.$currentTime
      .receive(on: DispatchQueue.main)
      .sink { [weak self] time in
        guard let self, self.isReady, self.isPlaying, !self.reachedDiscEnd,
          let title = self.player.selectedDiscTitle, title.durationSeconds > 0,
          self.player.duration > title.durationSeconds + 0.1,
          time >= title.durationSeconds
        else { return }
        self.reachedDiscEnd = true
        self.pause()
        self.onStateChanged?(.ended)
      }
      .store(in: &subscriptions)
    player.$state.removeDuplicates()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.publishState() }
      .store(in: &subscriptions)
    player.$audioTracks.combineLatest(player.$subtitleTracks)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _, _ in self?.onTracksChanged?() }
      .store(in: &subscriptions)
  }

  /// 仅在底层完成打开后发布就绪态，避免提前切轨或显示控制条。
  private func publishState() {
    switch player.state {
    case .idle:
      onStateChanged?(.idle)
    case .loading, .seeking:
      onStateChanged?(.opening)
    case .playing, .paused:
      guard isReady else { return }
      onStateChanged?(player.state == .playing && wantsPlayback ? .playing : .paused)
    case .ended:
      wantsPlayback = false
      onStateChanged?(.ended)
    case .error:
      guard !isRetryingSoftwareDecode, !restoringVideo else { return }
      if !hasRenderedFrame,
        retryWithSoftwareDecode(fromPositionMs: currentTimeMs > 0 ? currentTimeMs : nil)
      {
        return
      }
      publishFailure()
    }
  }

  /// 加载抛错和状态回调可能同时到达，只通知一次失败。
  private func publishFailure() {
    guard !hasFailed else { return }
    hasFailed = true
    wantsPlayback = false
    onStateChanged?(.error)
  }

  /// 容器内字幕使用源时间戳，独立字幕文件按播放器的媒体时间轴计时。
  private func observeSubtitles() {
    #if !AETHER_ENGINE_LEGACY
      player.$fontAttachments
        .receive(on: DispatchQueue.main)
        .sink { [weak self] attachments in
          guard let self, !attachments.isEmpty else { return }
          self.subtitles?.installEmbeddedFontAttachments(attachments)
        }
        .store(in: &subscriptions)
    #endif
    Publishers.CombineLatest3(
      player.$subtitleCues, player.clock.$sourceTime, player.clock.$currentTime
    )
    .receive(on: DispatchQueue.main)
    .sink { [weak self] cues, sourceTime, currentTime in
      guard let self, let subtitles = self.subtitles else { return }
      let isSidecar = self.player.subtitleTracks.contains {
        $0.isExternal && $0.id == self.player.activeSubtitleTrackIndex
      }
      let delay = Double(self.subtitleDelayMs) / 1000
      let time = (isSidecar ? currentTime : sourceTime) - delay
      var visible = cues.filter { $0.startTime <= time && time < $0.endTime }
      #if !AETHER_ENGINE_LEGACY
        let secondTime = sourceTime - delay
        visible += self.player.secondarySubtitleCues.filter {
          $0.startTime <= secondTime && secondTime < $0.endTime
        }
      #endif
      self.updateSubtitleGeometry()
      subtitles.render(visible)
    }
    .store(in: &subscriptions)
  }

  /// 一并处理横竖屏、裁切和不同视频像素宽高比。
  private func updateSubtitleGeometry() {
    guard surface != nil, let subtitles else { return }
    let size = CGSize(
      width: Double(player.sourceVideoWidth) * player.sourceVideoPixelAspectRatio,
      height: Double(player.sourceVideoHeight))
    let native = player.nativePlayerLayer?.videoRect ?? .zero
    subtitles.updateVideoRect(native, pictureSize: size, fill: aspectFill)
  }

  /// 将有效的秒数转为播放界面所用的毫秒。
  private static func milliseconds(_ seconds: Double) -> Int {
    guard seconds.isFinite, seconds > 0 else { return 0 }
    return Int(exactly: (seconds * 1_000).rounded()) ?? 0
  }
}
