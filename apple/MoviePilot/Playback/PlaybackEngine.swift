import AVFoundation
import AetherEngine
import Foundation
import MoviePilotCore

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

/// App 两种构建共用的播放偏好。
enum PlaybackEnginePreferences {
  /// 用户主动要求以软件路径解码。
  static var forcesSoftwareDecoding: Bool {
    UserDefaults.standard.string(forKey: "nativeV2.playback.decodeMode") == "sw_force"
  }

  /// 大缓冲给高码率流更长的预读窗口。
  static var usesLargeBuffer: Bool {
    UserDefaults.standard.string(forKey: "nativeV2.playback.bufferProfile") == "large"
  }

  /// 忽略字幕附带的样式并使用系统文字属性。
  static var ignoreAssStyle: Bool {
    UserDefaults.standard.bool(forKey: "nativeV2.playback.ignoreAssStyle")
  }

  /// 保留升级前设置的字号倍率。
  static var subtitleScale: Double {
    let scale = UserDefaults.standard.double(forKey: "nativeV2.playback.subtitleScale")
    return scale.isFinite && (0.5...2).contains(scale) ? scale : 1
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
    #endif
  }

  /// 识别显示标签包含的语言及用途，兼容 6.x 未提供具体标记的轨道。
  var semantic: PlaybackTrackPreference.Track {
    PlaybackTrackPreference.Track(
      code: language, label: label, commentary: commentary, forced: forced)
  }
}

extension PlaybackEnginePreferences {
  /// 标准版使用内核的显示匹配；对象音频和双层合成由用户显式开启。
  static func applyCinemaOptions(_ options: inout LoadOptions) {
    #if !AETHER_ENGINE_LEGACY
      options.displayCriteriaOwner = .engine
      options.preferDualLayerDolbyVision = UserDefaults.standard.bool(
        forKey: "nativeV2.playback.dualLayer")
      if UserDefaults.standard.bool(forKey: "nativeV2.playback.objectAudio") {
        options.objectAudioRendering = .render(.l714)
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
      let format: String
      switch player.sourceVideoFormat {
      case .dolbyVision: format = "Dolby Vision"
      case .hdr10: format = "HDR10"
      case .hdr10Plus: format = "HDR10+"
      case .hlg: format = "HLG"
      case .sdr: format = "SDR"
      }
      let decoderLabel = player.activeVideoDecoder ?? ""
      let path = decoderLabel.contains("(HW)") ? "硬解" : decoderLabel.contains("(SW)") ? "软解" : ""
      rows += [
        "片源 · \(codec) \(format) \(player.sourceVideoWidth)×\(player.sourceVideoHeight) · "
          + value(player.sourceVideoFrameRate, unit: " fps"),
        "视频路径 · \(player.videoRoute.rawValue) · \(player.playbackBackend.rawValue)",
        "解码器 · \(decoder(decoderLabel)) \(path) · \(decoder(player.activeAudioDecoder))",
        "音频处理 · \(player.audioDelivery.rawValue)",
        "输出 · " + value(stats?.observedFps, unit: " fps") + " · 丢帧 "
          + (stats?.droppedFrameCount.map(String.init) ?? "—"),
        "缓存 · " + value(stats?.forwardBufferSeconds, unit: " 秒") + " · 音画差 "
          + value(stats?.avSyncGapMs, unit: " ms"),
        "吞吐 · " + value(stats?.networkThroughputMbps, unit: " Mbps") + " · 码率 "
          + value(stats?.instantBitrateMbps, unit: " Mbps"),
      ]
      if let objects = stats?.objectAudio {
        rows.append("对象音频 · \(objects.activeObjects)/\(objects.objects) 活跃")
      }
    #endif
    return rows.joined(separator: "\n")
  }
}
