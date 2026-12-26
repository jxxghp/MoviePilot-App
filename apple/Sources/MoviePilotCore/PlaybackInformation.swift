import Foundation

/// 播放信息的本机偏好。单项校验避免一次异常值重置其余设置。
public struct PlaybackInfoOptions: Equatable, Sendable {
  public static let storageKey = "nativeV2.playback.info"
  public static let sections = ["video", "hdr", "audio", "realtime", "bluray", "system", "file"]
  public static let choices = [
    "size": ["standard", "compact", "wide"], "density": ["standard", "small", "large"],
    "badge": ["image", "text", "off"], "opacity": ["75", "0", "25", "50", "100"],
    "autoHide": ["0", "5", "10"], "highlightMs": ["1000", "500", "2000"],
    "position": ["bottom_end", "bottom_start", "top_end", "top_start"],
    "color": ["theme", "white", "cyan", "gold"], "seconds": ["4", "3", "6"],
  ]
  private var values: [String: String] = [:]

  /// 仅持久化非默认选项，缺失键沿用本端首次启动行为。
  public init(_ raw: String = "") {
    guard let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
    else { return }
    for (key, value) in object {
      if let value = value as? String { self[key] = value }
    }
  }

  /// 维持固定顺序，供设置页与播放器共享和比较。
  public var encoded: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    guard let data = try? encoder.encode(values) else { return "{}" }
    return String(decoding: data, as: UTF8.self)
  }

  /// 每个选项的首值为默认值；开关只允许显式开和关。
  public subscript(_ key: String) -> String {
    get { values[key] ?? Self.choices[key]?.first ?? "on" }
    set {
      let allowed = Self.choices[key] ?? ["on", "off"]
      guard
        Self.choices[key] != nil || Self.sections.contains(key)
          || ["menu", "splash", "highlight"].contains(key)
      else { return }
      values[key] = allowed.contains(newValue) && newValue != allowed.first ? newValue : nil
    }
  }

  /// HDR 随视频区隐藏，开关原始值保留，恢复视频时不改变选择。
  public func enabled(_ key: String) -> Bool {
    self[key] == "on" && (key != "hdr" || self["video"] == "on")
  }

  public var width: Double {
    self["size"] == "compact" ? 0.60 : self["size"] == "wide" ? 0.90 : 0.84
  }
  public var density: Double {
    self["density"] == "small" ? 0.92 : self["density"] == "large" ? 1.08 : 1
  }
  public var opacity: Double { (Double(self["opacity"]) ?? 75) / 100 }
  public var splashEnabled: Bool {
    enabled("splash") && self["badge"] != "off" && (enabled("video") || enabled("audio"))
  }
}

/// 仅包含可展示的技术字段，不携带请求地址、请求头或授权信息。
public struct PlaybackInformation: Equatable, Sendable {
  /// 行键同时确定显示顺序、所在分区和允许用作开播徽章的值。
  public enum Field: String, CaseIterable, Sendable {
    case resolution = "分辨率"
    case videoCodec = "视频编码"
    case depth = "位深"
    case fps = "帧率"
    case videoRate = "视频码率"
    case decoder = "解码器"
    case hdr = "动态范围"
    case color = "色彩空间"
    case audioCodec = "音频编码"
    case channels = "声道"
    case sampleRate = "采样率"
    case audioRate = "音频码率"
    case language = "语言"
    case dropped = "丢帧"
    case buffer = "缓冲"
    case transfer = "实时码率"
    case sync = "音画同步"
    case speed = "播放速度"
    case playlist = "播放列表"
    case chapters = "章节"
    case audioCount = "音轨"
    case subtitleCount = "字幕"
    case heat = "热状态"
    case memory = "进程内存"
    case display = "屏幕 HDR"
    case file = "文件名"

    /// 使用与偏好一致的分组键。
    public var section: String {
      switch self {
      case .resolution, .videoCodec, .depth, .fps, .videoRate, .decoder: "video"
      case .hdr, .color: "hdr"
      case .audioCodec, .channels, .sampleRate, .audioRate, .language: "audio"
      case .dropped, .buffer, .transfer, .sync, .speed: "realtime"
      case .playlist, .chapters, .audioCount, .subtitleCount: "bluray"
      case .heat, .memory, .display: "system"
      case .file: "file"
      }
    }
  }
  private var values: [Field: String] = [:]

  /// 初始化空快照或显式预览样本，播放器不会自动填充示例值。
  public init(_ entries: [Field: String] = [:]) {
    for (field, value) in entries { self[field] = value }
  }

  /// 只允许展示独立文件名，地址、查询串和控制字符不参与显示。
  public subscript(_ field: Field) -> String? {
    get { values[field] }
    set {
      var text = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if field == .file {
        text = text.components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? ""
        text =
          text.replacingOccurrences(of: "\\", with: "/").components(separatedBy: "/").last ?? ""
      }
      let invalid =
        text.isEmpty || (field == .language && text.lowercased() == "und") || text.contains("://")
        || text.contains("@") || text.contains("?")
        || text.contains("=") || text.rangeOfCharacter(from: .controlCharacters) != nil
      values[field] = invalid ? nil : String(text.prefix(180))
    }
  }

  /// 按轨道真实参数格式化帧率、缓冲与码率。
  public mutating func measure(
    _ field: Field, _ value: Double?, scale: Double = 1, unit: String, digits: Int = 1,
    signed: Bool = false
  ) {
    guard let value, value.isFinite, value > 0 || signed, (value * scale).isFinite else {
      self[field] = nil
      return
    }
    let measured = value * scale
    if unit == "Mbps" && measured < 1 {
      self[field] = String(format: "%.3g kbps", measured * 1000)
    } else {
      self[field] = String(format: "%.*f", min(6, max(0, digits)), measured) + " " + unit
    }
  }

  /// 丢弃无效尺寸，避免显示渲染器的默认占位画幅。
  public mutating func setResolution(width: Double, height: Double) {
    guard (1...65536).contains(width), (1...65536).contains(height) else {
      self[.resolution] = nil
      return
    }
    self[.resolution] = "\(Int(width)) × \(Int(height))"
  }

  /// 实际存在且没有被用户隐藏的字段。
  public func fields(_ options: PlaybackInfoOptions) -> [Field] {
    Field.allCases.filter { values[$0] != nil && options.enabled($0.section) }
  }

  /// 徽章只来自本次采样，关闭样式时完全移除开播浮层。
  public func badges(_ options: PlaybackInfoOptions) -> [Field] {
    guard options["badge"] != "off" else { return [] }
    return fields(options).filter {
      [.resolution, .videoCodec, .hdr, .audioCodec, .channels].contains($0)
    }
  }
}
