import Foundation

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
