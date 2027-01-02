import AVFoundation
import AetherEngine
import Foundation
import MoviePilotCore
import UIKit

/// 播放页面使用的会话状态。
enum PlaybackEngineState: Equatable {
  case idle
  case opening
  case playing
  case paused
  case ended
  case error
}

/// 供播放菜单展示的音轨或字幕轨。
struct EngineTrack: Equatable, Sendable, Identifiable {
  let id: String
  let label: String
  let language: String?
  let isSelected: Bool
  var commentary = false
  var forced = false
  var hearingImpaired = false
  var isAtmos = false
  var isDTSX = false
  var isExternal = false
  var codec: String = ""
  var channels: Int = 0
}

/// 已校验的播放地址、来源认证与可选的本地蓝光标题。
struct EngineMediaSource: Sendable {
  let url: URL
  var headers: [String: String] = [:]
  var isoImage = false
  var probeDisc = false
  var bluRayPlaylistID: UInt32?
  var bluRayDurationMs: Int?
}

/// 网络预读缓冲档位：从默认自动到整片预读，兼顾起播速度与高码率容错。
enum PlaybackReadAheadProfile: String, CaseIterable, Identifiable, Sendable {
  case automatic = "auto"
  case oneMinute = "1m"
  case fiveMinutes = "5m"
  case tenMinutes = "10m"
  case maximum = "max"

  var id: String { rawValue }

  /// 从历史或当前持久化键值解析档位，兼容旧版 `standard` / `large`。
  static func fromStored(_ raw: String?) -> Self {
    switch raw {
    case "1m": return .oneMinute
    case "5m", "large": return .fiveMinutes
    case "10m": return .tenMinutes
    case "max": return .maximum
    default: return .automatic
    }
  }

  /// 展示文案。
  var title: String {
    switch self {
    case .automatic: return "自动（约 40 秒）"
    case .oneMinute: return "1 分钟"
    case .fiveMinutes: return "5 分钟"
    case .tenMinutes: return "10 分钟"
    case .maximum: return "最大化"
    }
  }

  /// 映射到内核前向分片窗口（每片约 4 秒）。
  var forwardBufferSegments: Int? {
    switch self {
    case .automatic: return nil
    case .oneMinute: return 15
    case .fiveMinutes: return 75
    case .tenMinutes: return 150
    case .maximum: return .max
    }
  }
}

/// 动漫线稿超分模式，映射到内核 Metal 线稿增强网络。
enum PlaybackUpscaleLineArtMode: String, CaseIterable, Identifiable, Sendable {
  case off
  case restore
  case restoreSoft
  case denoise
  case upscaleOnly

  var id: String { rawValue }

  /// 展示名称。
  var title: String {
    switch self {
    case .off: return "关闭"
    case .restore: return "模式 A · 锐化修复"
    case .restoreSoft: return "模式 B · 柔和修复"
    case .denoise: return "模式 C · 降噪增强"
    case .upscaleOnly: return "仅超分放大"
    }
  }

  /// 简洁说明，供设置页与播放器菜单展示。
  var summary: String {
    switch self {
    case .off: return "使用常规视频缩放"
    case .restore: return "适合 1080p 与早期 720p 动漫，重建清晰线条"
    case .restoreSoft: return "减轻振铃与伪影，保留更多原始画面质感"
    case .denoise: return "适合较干净片源，在放大同时抑制噪点"
    case .upscaleOnly: return "保留颗粒与笔触纹理，GPU 负载最低"
    }
  }
}

/// 线稿超分网络规模（负载超出帧预算时内核会自动降档，不造成卡顿）。
enum PlaybackUpscaleModelSize: String, CaseIterable, Identifiable, Sendable {
  case small
  case medium
  case large

  var id: String { rawValue }

  /// 展示名称。
  var title: String {
    switch self {
    case .small: return "标准（S）"
    case .medium: return "高画质（M）"
    case .large: return "极高画质（L）"
    }
  }
}

/// 字幕样式渲染模式：内封富样式与系统辅助功能字幕外观二选一。
enum PlaybackSubtitleRenderMode: String, CaseIterable, Identifiable, Sendable {
  case embedded
  case system

  var id: String { rawValue }

  /// 展示名称。
  var title: String {
    switch self {
    case .embedded: return "内封与字体样式"
    case .system: return "跟随系统字幕样式"
    }
  }
}

/// 片头/片尾跳过策略，支持按剧集独立覆盖全局默认设置。
enum PlaybackIntroSkipPolicy: String, CaseIterable, Identifiable, Sendable {
  case afterFirst
  case alwaysAuto
  case manual
  case off

  var id: String { rawValue }

  /// 展示名称。
  var title: String {
    switch self {
    case .afterFirst: return "首集后自动跳过"
    case .alwaysAuto: return "始终自动跳过"
    case .manual: return "仅显示跳过提示"
    case .off: return "关闭跳过"
    }
  }
}

/// App 两种构建共用的播放偏好。
enum PlaybackEnginePreferences {
  /// 用户主动要求以软件路径解码。
  static var forcesSoftwareDecoding: Bool {
    UserDefaults.standard.string(forKey: "nativeV2.playback.decodeMode") == "sw_force"
  }

  /// 当前网络预读缓冲档位。
  static var readAheadProfile: PlaybackReadAheadProfile {
    PlaybackReadAheadProfile.fromStored(
      UserDefaults.standard.string(forKey: "nativeV2.playback.bufferProfile"))
  }

  /// 兼容旧开关：非自动档位即视为扩大缓冲。
  static var usesLargeBuffer: Bool {
    readAheadProfile != .automatic
  }

  /// 忽略字幕附带的样式并使用系统文字属性。
  static var ignoreAssStyle: Bool {
    if let raw = UserDefaults.standard.string(forKey: "nativeV2.playback.subtitleRenderMode"),
      let mode = PlaybackSubtitleRenderMode(rawValue: raw)
    {
      return mode == .system
    }
    return UserDefaults.standard.bool(forKey: "nativeV2.playback.ignoreAssStyle")
  }

  /// 当前字幕渲染模式（兼容历史 `ignoreAssStyle` 键）。
  static var subtitleRenderMode: PlaybackSubtitleRenderMode {
    if let raw = UserDefaults.standard.string(forKey: "nativeV2.playback.subtitleRenderMode"),
      let mode = PlaybackSubtitleRenderMode(rawValue: raw)
    {
      return mode
    }
    return UserDefaults.standard.bool(forKey: "nativeV2.playback.ignoreAssStyle")
      ? .system : .embedded
  }

  /// 保留升级前设置的字号倍率。
  static var subtitleScale: Double {
    let scale = UserDefaults.standard.double(forKey: "nativeV2.playback.subtitleScale")
    return scale.isFinite && (0.5...2).contains(scale) ? scale : 1
  }

  /// SDR 常规超分（将 1080p 及以下 SDR 内容通过 Metal / VideoToolbox 高质量缩放至 4K 显示）。
  static var upscalingEnabled: Bool {
    UserDefaults.standard.bool(forKey: "nativeV2.playback.upscalingEnabled")
  }

  /// 动漫线稿超分默认模式。
  static var upscaleLineArtMode: PlaybackUpscaleLineArtMode {
    PlaybackUpscaleLineArtMode(
      rawValue: UserDefaults.standard.string(forKey: "nativeV2.playback.upscaleLineArtMode") ?? "")
      ?? .off
  }

  /// 动漫线稿超分网络规模。
  static var upscaleLineArtSize: PlaybackUpscaleModelSize {
    PlaybackUpscaleModelSize(
      rawValue: UserDefaults.standard.string(forKey: "nativeV2.playback.upscaleLineArtSize") ?? "")
      ?? .small
  }

  /// 起播音轨包含 Dolby Atmos (E-AC-3 JOC) 时优先保留全景声并让出超分路径。
  static var upscaleYieldsToAtmos: Bool {
    UserDefaults.standard.object(forKey: "nativeV2.playback.upscaleYieldsToAtmos") as? Bool ?? true
  }

  /// 将 HDR10+ 动态元数据实时转换为杜比视界 Profile 8.1 输出到支持 DV 的电视。
  static var convertsHDR10PlusToDolbyVision: Bool {
    UserDefaults.standard.bool(forKey: "nativeV2.playback.hdr10PlusToDV")
  }

  /// 将杜比视界 Profile 7 FEL 增强层亮度曲线逐场景折叠至 8.1 RPU。
  static var foldsDolbyVisionFEL: Bool {
    UserDefaults.standard.object(forKey: "nativeV2.playback.foldsDolbyVisionFEL") as? Bool ?? true
  }

  /// 对需要桥接的环绕声音轨（TrueHD / DTS-HD MA / DTS）使用无损 FLAC 7.1 输出（需 eARC/功放）。
  static var losslessSurroundAudio: Bool {
    UserDefaults.standard.bool(forKey: "nativeV2.playback.losslessSurroundAudio")
  }

  /// 快速起播与续播首包界限优化，减少首帧等待。
  static var fastStart: Bool {
    UserDefaults.standard.object(forKey: "nativeV2.playback.fastStart") as? Bool ?? true
  }

  /// 启用原生 SDR 画面卡顿自动修复。
  static var nativeVideoFrameRecovery: Bool {
    UserDefaults.standard.object(forKey: "nativeV2.playback.nativeVideoFrameRecovery") as? Bool
      ?? true
  }

  /// 全局默认片头/片尾跳过策略。
  static var defaultIntroSkipPolicy: PlaybackIntroSkipPolicy {
    PlaybackIntroSkipPolicy(
      rawValue: UserDefaults.standard.string(forKey: "nativeV2.playback.introSkipPolicy") ?? "")
      ?? .afterFirst
  }

  /// 外部播放器仍使用独立的 URL 模板。
  static var externalPlayerTemplate: String {
    (UserDefaults.standard.string(forKey: "nativeV2.playback.externalPlayerTemplate") ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// 同源的用户配置请求一律拒绝跳转，防止网关把账号凭据带到其它站点。
private final class TrackPreferenceRequestDelegate: NSObject, URLSessionTaskDelegate, Sendable {
  /// 配置接口不接受重定向后的替代响应。
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

/// 用户选择按实例和账号隔离，离线先保存本地，恢复联网后再同步。
@MainActor
final class PlaybackTrackMemory {
  private let scope: String
  private let session: URLSession
  private let request: URLRequest
  private var saveTask: Task<Void, Never>?
  private var sequence = 0
  private(set) var preference: PlaybackTrackPreference

  /// 绑定当前会话快照，写入尚未结束时不再读取全局用户。
  init(scope: String, request: URLRequest, session: URLSession) {
    self.scope = PlaybackTrackPreference.key + "." + scope
    self.session = session
    self.request = request
    let local = UserDefaults.standard.data(forKey: self.scope)
    preference =
      local.flatMap { try? JSONDecoder().decode(PlaybackTrackPreference.self, from: $0) }
      ?? PlaybackTrackPreference()
  }

  /// 旧服务端不支持时继续用缓存。请求进行期间的手动操作优先。
  func refresh() async {
    guard UserDefaults.standard.bool(forKey: scope + ".pending") == false else {
      persist()
      return
    }
    let start = sequence
    guard
      let (data, response) = try? await session.data(
        for: request, delegate: TrackPreferenceRequestDelegate()),
      (response as? HTTPURLResponse)?.statusCode == 200, !Task.isCancelled, start == sequence,
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let payload = root["data"] as? [String: Any], let raw = payload["value"] as? [String: Any],
      let bytes = try? JSONSerialization.data(withJSONObject: raw),
      let remote = try? JSONDecoder().decode(PlaybackTrackPreference.self, from: bytes)
    else { return }
    preference = remote
    UserDefaults.standard.set(bytes, forKey: scope)
  }

  /// 只上传可识别语言、用途和显式关闭指令，不上传音轨标题与外部字幕路径。
  func remember(_ track: PlaybackTrackPreference.Track?, audio: Bool) {
    if audio {
      guard let track, let language = track.language else { return }
      preference.audioLanguage = language
      preference.audioCommentary = track.commentary
    } else {
      if let track, track.language == nil { return }
      preference.subtitleLanguage = track?.language ?? "off"
      preference.subtitleForced = track?.forced ?? false
    }
    persist()
  }

  /// 串行提交同一播放页面中的选择，最后一次成功写入后再清除待同步状态。
  private func persist() {
    guard let data = try? JSONEncoder().encode(preference) else { return }
    sequence += 1
    let revision = sequence
    let previous = saveTask
    UserDefaults.standard.set(data, forKey: scope)
    UserDefaults.standard.set(true, forKey: scope + ".pending")
    saveTask = Task { [self] in
      await previous?.value
      guard revision == self.sequence else { return }
      var write = request
      write.httpMethod = "POST"
      write.httpBody = data
      write.setValue("application/json", forHTTPHeaderField: "Content-Type")
      guard
        let (reply, response) = try? await session.data(
          for: write, delegate: TrackPreferenceRequestDelegate()),
        (response as? HTTPURLResponse)?.statusCode == 200,
        let result = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
        result["success"] as? Bool == true,
        UserDefaults.standard.data(forKey: scope) == data
      else { return }
      UserDefaults.standard.removeObject(forKey: scope + ".pending")
    }
  }
}

extension EngineTrack {
  /// 安全映射内核轨道，兼容版通过标题补足用途。
  init(track: TrackInfo, selected: Bool) {
    self.init(
      id: String(track.id), label: track.name, language: track.language, isSelected: selected)
    #if !AETHER_ENGINE_LEGACY
      commentary = track.isCommentary
      forced = track.isForced
      hearingImpaired = track.isHearingImpaired
      isAtmos = track.isAtmos
      isDTSX = track.isDTSX
      isExternal = track.isExternal
      codec = track.codec
      channels = track.channels
    #endif
  }

  /// 识别显示标签包含的语言及用途，兼容 6.x 未提供具体标记的轨道。
  var semantic: PlaybackTrackPreference.Track {
    PlaybackTrackPreference.Track(
      code: language, label: label, commentary: commentary, forced: forced)
  }
}

#if !AETHER_ENGINE_LEGACY
  extension PlaybackUpscaleLineArtMode {
    /// 转换为内核线稿增强参数；关闭时返回 `nil`。
    func engineSettings(size: PlaybackUpscaleModelSize) -> LineArtSettings? {
      let engineSize: LineArtSettings.Size
      switch size {
      case .small: engineSize = .small
      case .medium: engineSize = .medium
      case .large: engineSize = .large
      }
      switch self {
      case .off: return nil
      case .restore: return LineArtSettings(mode: .restore, size: engineSize)
      case .restoreSoft: return LineArtSettings(mode: .restoreSoft, size: engineSize)
      case .denoise: return LineArtSettings(mode: .denoise, size: engineSize)
      case .upscaleOnly: return LineArtSettings(mode: .upscaleOnly, size: engineSize)
      }
    }
  }
#endif

extension PlaybackEnginePreferences {
  /// 当前系统是否支持 Metal / VideoToolbox 高质量超分与线稿增强（iOS / tvOS 26+）。
  static var supportsVideoUpscaling: Bool {
    if #available(iOS 26.0, tvOS 26.0, *) {
      return true
    }
    return false
  }

  /// 标准版使用内核的显示匹配与最新 8.x 解码特性；高负载特性均由用户显式开启或受系统版本门控。
  @MainActor
  static func applyCinemaOptions(
    _ options: inout LoadOptions,
    matchContentEnabled: Bool = true,
    lineArtOverride: PlaybackUpscaleLineArtMode? = nil,
    lineArtSizeOverride: PlaybackUpscaleModelSize? = nil,
    upscalingOverride: Bool? = nil
  ) {
    #if !AETHER_ENGINE_LEGACY
      options.displayCriteriaOwner = .engine
      options.matchContentEnabled = matchContentEnabled
      options.preferDualLayerDolbyVision = UserDefaults.standard.bool(
        forKey: "nativeV2.playback.dualLayer")
      options.foldsDolbyVisionFEL = foldsDolbyVisionFEL
      options.convertsHDR10PlusToDolbyVision = convertsHDR10PlusToDolbyVision
      options.audioBridgeMode = losslessSurroundAudio ? .lossless : .surroundCompat
      if UserDefaults.standard.bool(forKey: "nativeV2.playback.objectAudio") {
        options.objectAudioRendering = .render(.l714)
      }

      // 起播速度、字节缓存共享与帧恢复
      let promptStart = fastStart
      options.vodStartsPromptly = promptStart
      options.boundsResumedHeadFetch = promptStart
      options.sharesSourceBytes = true
      options.sourceByteStoreMemoryBytes = 32 << 20
      options.forwardBufferSegments = readAheadProfile.forwardBufferSegments
      options.nativeVideoFrameRecovery = nativeVideoFrameRecovery
      options.generatesBackgroundScrubPreviews = false

      // 字幕附件与辅助功能位图识别
      if subtitleRenderMode == .system {
        options.skipsContainerAttachments = true
      } else {
        options.skipsContainerAttachments = false
        options.readsContainerAttachmentsAtFirstFrame = true
      }
      options.recognizesBitmapSubtitleText = UIAccessibility.isVoiceOverRunning

      // SDR 超分与动漫线稿增强（iOS / tvOS 26+）
      if supportsVideoUpscaling {
        let effectiveLineArt = lineArtOverride ?? upscaleLineArtMode
        let effectiveSize = lineArtSizeOverride ?? upscaleLineArtSize
        let effectiveUpscale = upscalingOverride ?? upscalingEnabled
        if let settings = effectiveLineArt.engineSettings(size: effectiveSize) {
          options.upscalesLowResolutionVideo = true
          options.upscalesFullHDVideo = true
          options.upscaleScaler = .lineArt
          options.lineArt = settings
          options.upscaleYieldsToAtmos = upscaleYieldsToAtmos
        } else if effectiveUpscale {
          options.upscalesLowResolutionVideo = true
          options.upscalesFullHDVideo = true
          options.upscaleScaler = .automatic
          options.ewaLanczos = EWALanczosSettings(filter: .ewaLanczosSharp)
          options.upscaleYieldsToAtmos = upscaleYieldsToAtmos
        }
      }
    #endif
  }
}

/// 诊断采用字段白名单，只包含运行时指标，不包含地址、片名、媒体库路径、凭据或设备名称。
@MainActor
enum PlaybackDiagnostic {
  /// 只接受有限数值，未知项明确显示不可用。
  private static func value(_ number: Double?, unit: String) -> String {
    guard let number, number.isFinite else { return "—" }
    return String(format: "%.1f", number) + unit
  }

  /// 将字节数格式化为 MB。
  private static func megabytes(_ bytes: Int64?) -> String {
    guard let bytes, bytes > 0 else { return "—" }
    return String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
  }

  /// 只提取内核公开解码器标签中的固定名称，禁止原样复制来源文本。
  private static func decoder(_ name: String?) -> String {
    guard let name else { return "—" }
    if name.contains("VideoToolbox") { return "VideoToolbox" }
    if name.contains("dav1d") { return "dav1d" }
    if name.contains("libavcodec") { return "libavcodec" }
    if name.contains("AVPlayer") { return "AVPlayer" }
    if name.contains("Stream-copy") { return "Stream-copy" }
    if name.contains("CoreAudio") { return "CoreAudio" }
    if name.contains("FLAC") { return "FLAC" }
    return "其他"
  }

  #if !AETHER_ENGINE_LEGACY
    /// 将视频动态范围枚举格式化为可读标签。
    private static func formatLabel(_ format: VideoFormat) -> String {
      switch format {
      case .dolbyVision: return "Dolby Vision"
      case .hdr10: return "HDR10"
      case .hdr10Plus: return "HDR10+"
      case .hlg: return "HLG"
      case .sdr: return "SDR"
      }
    }

    /// 格式化当前显示输出动态范围及转换/折叠状态。
    private static func dynamicRangeDescription(player: AetherEngine) -> String {
      var parts: [String] = []
      switch player.dynamicRangeState {
      case .confirmed(let fmt):
        parts.append("\(formatLabel(fmt))（已确认）")
      case .unconfirmedSent(let fmt):
        parts.append("\(formatLabel(fmt))（待面板确认）")
      }
      if let conversion = player.dolbyVisionConversion {
        switch conversion {
        case .profile7ToProfile81: parts.append("DV P7→P8.1")
        case .hdr10PlusToProfile81: parts.append("HDR10+→DV")
        }
      }
      if let fold = player.dolbyVisionFoldState {
        switch fold {
        case .active: parts.append("FEL 曲线折叠中")
        case .paused(.displayWithoutDolbyVision): parts.append("FEL 折叠已暂停（非 DV 面板）")
        case .failed: parts.append("FEL 折叠回退")
        case .notBuilt, .notApplicable, .off: break
        }
      }
      return parts.joined(separator: " · ")
    }

    /// 格式化当前超分与线稿增强状态。
    private static func upscaleDescription(player: AetherEngine) -> String? {
      guard let upscale = player.activeUpscale else { return nil }
      let target = "\(Int(upscale.targetSize.width))×\(Int(upscale.targetSize.height))"
      var label: String
      switch upscale.scaler {
      case .automatic:
        label = upscale.mlScale != nil ? "VideoToolbox 超分" : "自动超分"
      case .lineArt:
        if let la = upscale.lineArt {
          label = "线稿增强 \(la.mode.rawValue)/\(la.size)"
        } else {
          label = "线稿增强"
        }
      case .lanczos:
        label = upscale.ewaLanczos != nil ? "EWA Lanczos" : "Lanczos-3"
      }
      if upscale.degraded { label += "（已降档）" }
      if let disabled = upscale.disabledReason, !disabled.isEmpty {
        return "\(label) → 已停用"
      }
      return "\(label) → \(target)"
    }
  #endif

  /// 获取标准版引擎的音画输出路径与实时性能；兼容版输出基础会话状态。
  static func summary(player: AetherEngine, route: PlaybackRouteKind?, software: Bool) -> String {
    let output = AVAudioSession.sharedInstance()
    let ports = output.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
    var rows = [
      "线路 · " + (route?.rawValue ?? "本地或直接播放"),
      "解码偏好 · " + (software ? "软件" : "自动"),
      "首帧 · " + (player.hasFirstFrameReadyForDisplay ? "已显示" : "等待中"),
      "音频出口 · \(ports) · \(output.outputNumberOfChannels) 声道 · "
        + value(output.sampleRate, unit: " Hz"),
    ]
    #if !AETHER_ENGINE_LEGACY
      let stats = player.liveTelemetry
      let codecs: Set<String> = [
        "h264", "hevc", "h265", "av1", "vp9", "vc1", "mpeg2video", "mpeg4",
      ]
      let src = player.sourceVideoCodecName?.lowercased() ?? ""
      let codec = codecs.contains(src) ? src.uppercased() : "其他"
      let format = formatLabel(player.sourceVideoFormat)
      let decoderLabel = player.activeVideoDecoder ?? ""
      let path = decoderLabel.contains("(HW)") ? "硬解" : decoderLabel.contains("(SW)") ? "软解" : ""
      rows += [
        "片源 · \(codec) \(format) \(player.sourceVideoWidth)×\(player.sourceVideoHeight) · "
          + value(player.sourceVideoFrameRate, unit: " fps"),
        "动态范围 · \(dynamicRangeDescription(player: player))",
        "视频路径 · \(player.videoRoute.rawValue) · \(player.playbackBackend.rawValue)",
        "解码器 · \(decoder(decoderLabel)) \(path) · \(decoder(player.activeAudioDecoder))",
        "音频处理 · \(player.audioDelivery.rawValue)",
      ]
      if let upscale = upscaleDescription(player: player) {
        rows.append("画质超分 · \(upscale)")
      }
      rows += [
        "输出 · " + value(stats?.observedFps, unit: " fps") + " · 丢帧 "
          + (stats?.droppedFrameCount.map(String.init) ?? "—"),
        "缓存 · " + value(stats?.forwardBufferSeconds, unit: " 秒") + " · 音画差 "
          + value(stats?.avSyncGapMs, unit: " ms"),
        "吞吐 · " + value(stats?.networkThroughputMbps, unit: " Mbps") + " · 码率 "
          + value(stats?.instantBitrateMbps, unit: " Mbps"),
      ]
      if let stats {
        rows.append(
          "已拉取 · \(megabytes(stats.demuxerBytesFetched)) · 内存 \(stats.rssMb) MB")
      }
      if let objects = stats?.objectAudio {
        rows.append("对象音频 · \(objects.activeObjects)/\(objects.objects) 活跃")
      }
    #endif
    return rows.joined(separator: "\n")
  }
}
