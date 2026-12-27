import Foundation

/// 本地 HLS 转换档位。字幕烧录还带有仅对当前源有效的字幕标识。
public enum LocalPlaybackProfile: Equatable, Sendable {
  case adaptive, remux, aac, hd720, burnedSubtitle

  /// 只识别已约定的源标识和转换后缀，避免把普通媒体源误认为转换版。
  public init?(sourceID: String?) {
    guard let sourceID else { return nil }
    let parts = sourceID.split(separator: "_", omittingEmptySubsequences: false)
    guard parts.count == 2, Self.isIdentifier(parts[0], count: 32) else { return nil }
    switch parts[1] {
    case "auto": self = .adaptive
    case "720": self = .hd720
    case "aac": self = .aac
    case "remux": self = .remux
    default:
      guard parts[1].hasPrefix("burn"), Self.isIdentifier(parts[1].dropFirst(4), count: 12)
      else { return nil }
      self = .burnedSubtitle
    }
  }

  /// 标识只允许指定长度的小写十六进制 ASCII 字符。
  private static func isIdentifier(_ value: Substring, count: Int) -> Bool {
    value.utf8.count == count && value.allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase }
  }
}

/// 跨集只保留画质和编码偏好，媒体源 ID 的有效范围限于原来的服务器条目。
public struct PlaybackEdition: Hashable, Sendable {
  private let itemID: String
  private let server: String?
  private let sourceID: String
  private let height: Int?
  private let codec: String?
  private let range: String?
  private let container: String?

  /// 版本偏好不包含本地路径、媒体名称或服务凭据。
  public init(itemID: String, server: String?, source: MediaServerSourceDTO) {
    self.itemID = itemID
    self.server = server
    sourceID = source.id
    height = source.videoStreams.first?.height
    codec = source.videoStreams.first?.codec?.lowercased()
    range = source.videoStreams.first?.videoRange?.lowercased()
    container = source.container?.lowercased()
  }

  /// 同条目只允许使用当前版本，不能把整季预览用的第一集 ID 传给别集。
  public func explicitSourceID(for item: String, server: String?) -> String? {
    guard !sourceID.isEmpty, itemID == item, self.server == server else { return nil }
    return sourceID
  }

  /// 本地媒体库的转换版本可能没有轨道表，先根据容器和档位匹配。
  private static func localProfile(sourceID: String, container: String?) -> LocalPlaybackProfile? {
    guard container?.lowercased() == "hls" else { return nil }
    return LocalPlaybackProfile(sourceID: sourceID)
  }

  /// 跨集只从目标集的版本里选择。先匹配转换档位，再匹配原画动态范围、画面尺寸与编码。
  public func match(_ sources: [MediaServerSourceDTO]) -> MediaServerSourceDTO? {
    if let profile = Self.localProfile(sourceID: sourceID, container: container) {
      // 烧录字幕属于当前视频文件。其他集必须重新选择，不能凭档位猜测字幕。
      guard profile != .burnedSubtitle else { return nil }
      return sources.first {
        Self.localProfile(sourceID: $0.id, container: $0.container) == profile
      }
    }
    var selected: MediaServerSourceDTO?
    var best = 0
    for source in sources where !source.id.isEmpty {
      guard Self.localProfile(sourceID: source.id, container: source.container) != .burnedSubtitle,
        let video = source.videoStreams.first
      else { continue }
      var score = 0
      if let range, !range.isEmpty, range == video.videoRange?.lowercased() { score += 8 }
      if let height, height == video.height { score += 4 }
      if let codec, !codec.isEmpty, codec == video.codec?.lowercased() { score += 2 }
      guard score > 0 else { continue }
      if let container, container == source.container?.lowercased() { score += 1 }
      if score > best {
        best = score
        selected = source
      }
    }
    return selected
  }

  /// 只在存在明确较轻的 SDR 版本时提供降级候选，不把缺失的格式信息视为 SDR。
  public static func compatibleSource(
    from sources: [MediaServerSourceDTO], excluding currentID: String? = nil
  ) -> MediaServerSourceDTO? {
    let eligible = sources.filter { source in
      guard !source.id.isEmpty, currentID != source.id,
        Self.localProfile(sourceID: source.id, container: source.container) != .burnedSubtitle,
        let video = source.videoStreams.first,
        let height = video.height, (1...1080).contains(height),
        video.videoRange?.uppercased() == "SDR",
        let codec = video.codec?.lowercased()
      else { return false }
      return ["h264", "avc", "avc1", "hevc", "h265"].contains(codec)
    }
    return eligible.max { lhs, rhs in
      let a = lhs.videoStreams.first
      let b = rhs.videoStreams.first
      let avc = ["h264", "avc", "avc1"]
      let scoreA = (a?.height ?? 0) + (avc.contains(a?.codec?.lowercased() ?? "") ? 2048 : 0)
      let scoreB = (b?.height ?? 0) + (avc.contains(b?.codec?.lowercased() ?? "") ? 2048 : 0)
      return scoreA < scoreB
    }
  }
}

/// 仅保存语言和用途，避免跨版本、跨设备复用音轨序号或字幕地址。
public struct PlaybackTrackPreference: Codable, Equatable, Sendable {
  public static let key = "PlaybackTrackPreference.v1"
  public var audioLanguage: String?
  public var subtitleLanguage: String?
  public var audioCommentary: Bool?
  public var subtitleForced: Bool?

  /// 与后端用户配置及其它平台保持一致。
  private enum CodingKeys: String, CodingKey {
    case audioLanguage = "audio_language"
    case subtitleLanguage = "subtitle_language"
    case audioCommentary = "audio_commentary"
    case subtitleForced = "subtitle_forced"
  }

  /// 空偏好沿用播放端原有默认选择。
  public init(
    audioLanguage: String? = nil, subtitleLanguage: String? = nil,
    audioCommentary: Bool? = nil, subtitleForced: Bool? = nil
  ) {
    self.audioLanguage = audioLanguage
    self.subtitleLanguage = subtitleLanguage
    self.audioCommentary = audioCommentary
    self.subtitleForced = subtitleForced
  }

  /// 语言字段优先于名称推断，中文简繁及常见 ISO 639-2 别名统一处理。
  public static func language(code: String?, label: String) -> String? {
    let aliases = [
      "chi": "zh", "zho": "zh", "cmn": "zh", "chs": "zh", "cht": "zh", "yue": "yue",
      "eng": "en", "jpn": "ja", "kor": "ko", "fra": "fr", "fre": "fr", "spa": "es",
      "deu": "de", "ger": "de", "ita": "it", "por": "pt", "rus": "ru", "tha": "th",
    ]
    let raw = (code ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    let primary = raw.prefix { $0 != "-" && $0 != "_" }
    let title = label.lowercased()
    if ["粤语", "粵語", "cantonese"].contains(where: title.contains) { return "yue" }
    if let mapped = aliases[String(primary)] { return mapped }
    if primary.count == 2, primary.allSatisfy({ $0.isASCII && $0.isLetter }) {
      return String(primary)
    }
    let names: [(String, [String])] = [
      ("zh", ["中文", "简体", "簡體", "繁体", "繁體", "中字", "普通话", "国语", "國語", "mandarin", "chinese"]),
      ("ja", ["日语", "日文", "日本語", "japanese"]), ("ko", ["韩语", "韩文", "korean"]),
      ("en", ["英语", "英文", "english"]),
    ]
    for (language, labels) in names where labels.contains(where: title.contains) { return language }
    for word in title.split(whereSeparator: { !$0.isLetter }) {
      if let mapped = aliases[String(word)] { return mapped }
      if ["zh", "en", "ja", "ko"].contains(String(word)) { return String(word) }
    }
    return nil
  }

  /// 供不同引擎提供轨道语义，序号只用于当前轨道表内定位。
  public struct Track: Equatable, Sendable {
    public let language: String?
    public let commentary: Bool
    public let forced: Bool
    public let simplified: Bool

    /// 兼容老内核缺少轨道 disposition 的场景。
    public init(code: String?, label: String, commentary: Bool = false, forced: Bool = false) {
      language = PlaybackTrackPreference.language(code: code, label: label)
      let title = label.lowercased()
      self.commentary =
        commentary || ["commentary", "评论音轨", "评论", "导评", "講評"].contains(where: title.contains)
      self.forced = forced || title.contains("forced") || title.contains("强制")
      simplified =
        ["简体", "簡體", "简中", "簡中", "chs", "hans", "simplified"].contains(where: title.contains)
        || ["chs", "zh-hans", "zh-cn"].contains(code?.lowercased() ?? "")
    }
  }

  /// 优先同语言、同用途。没有普通音轨时不把导演评论误选成正片音轨。
  public func audioIndex(in tracks: [Track]) -> Int? {
    guard let language = audioLanguage else { return nil }
    return tracks.firstIndex {
      $0.language == language && $0.commentary == (audioCommentary ?? false)
    }
  }

  /// 关闭字幕属于明确偏好，语言缺失时由使用方保留原轨道或显示提示。
  public func subtitleIndex(in tracks: [Track], preferChinese: Bool) -> Int? {
    guard let language = subtitleLanguage ?? (preferChinese ? "zh" : nil), language != "off" else {
      return nil
    }
    let choices = tracks.indices.filter {
      tracks[$0].language == language && !tracks[$0].commentary
        && tracks[$0].forced == (subtitleForced ?? false)
    }
    if language == "zh", let index = choices.first(where: { tracks[$0].simplified }) {
      return index
    }
    return choices.first
  }
}

/// 区分真实章节与自有库为拖动预览生成的缩略图时间点。
public enum PlaybackChapterPolicy {
  /// 优先采用服务端标记。旧清单按后端向下取整的分钟数匹配，保留其他服务器的同名章节。
  public static func isPreview(
    serverType: String?, startMs: Int, title: String?, previewOnly: Bool? = nil
  ) -> Bool {
    if let previewOnly { return previewOnly }
    return serverType == "local" && startMs >= 0 && title == "预览 \(startMs / 60_000) 分钟"
  }
}

/// 单张原盘内的标题切换状态。以本次打开的标题为基准，花絮不覆盖其断点或触发连播。
public struct PlaybackDiscSelection: Sendable {
  private var initialID: Int?
  private var resumeMs = 0
  public private(set) var selectedID: Int?
  public var isExtra: Bool { selectedID != initialID }
  /// 只在播放附加标题时提供返回入口，初始标题可能由用户手动选择。
  public var returnTitleID: Int? { isExtra ? initialID : nil }

  /// 区分正片与用户手动指定的初始标题，两个播放器共用返回提示。
  public func titleLabel(id: Int, name: String) -> String {
    if id == returnTitleID { return id == 0 ? "返回正片" : "返回起始标题" }
    return id == 0 ? "正片" : name
  }

  /// 每次切换媒体条目都重新建立原盘状态。
  public init() {}

  /// 返回新标题的起播位置。忽略重复选择或来自旧菜单的操作。
  public mutating func select(
    _ target: Int, from current: Int, positionMs: Int, durationMs: Int
  ) -> Int? {
    guard target >= 0, current >= 0, target != current, selectedID == nil || selectedID == current
    else { return nil }
    if initialID == nil { initialID = current }
    if current == initialID {
      resumeMs = durationMs > 0 && positionMs >= durationMs ? 0 : max(0, positionMs)
    }
    selectedID = target
    return isExtra ? 0 : resumeMs
  }
}

/// 片头与片尾只在存在明确边界时提示，保留下一个章节的正片或彩蛋。
public struct PlaybackSkipWindow: Equatable, Sendable {
  public let label: String
  public let endMs: Int

  /// 从有名称的章节识别可跳过片段，末章没有后继标记时不猜测结束点。
  public static func current(
    positionMs: Int, chapters: [(startMs: Int, title: String)]
  ) -> PlaybackSkipWindow? {
    guard let index = chapters.lastIndex(where: { $0.startMs <= positionMs }),
      chapters.indices.contains(index + 1)
    else { return nil }
    let current = chapters[index]
    let end = chapters[index + 1].startMs
    guard current.startMs >= 0, end > current.startMs, end - current.startMs >= 5_000,
      end - current.startMs <= 600_000,
      end - positionMs > 1000
    else { return nil }
    let name = current.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if ["片头", "片头曲", "片頭", "opening", "opening credits", "intro", "op"].contains(name) {
      return PlaybackSkipWindow(label: "跳过片头", endMs: end)
    }
    if ["片尾", "片尾曲", "片尾字幕", "ending", "ending credits", "end credits", "credits", "outro", "ed"]
      .contains(name)
    {
      return PlaybackSkipWindow(label: "跳过片尾", endMs: end)
    }
    return nil
  }
}

/// 按后端表单编码校验播放与字幕地址，不改变被验证请求的原始路径或凭据。
public enum PlaybackResourceQuery {
  /// 将未转义的加号按空格解析，保留编码为 %2B 的字面量加号，拒绝重复字段和越界版本。
  public static func matches(
    _ url: URL, itemID: String, server: String?, mediaSourceID: String?, subtitle: Bool
  ) -> Bool {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let raw = components.percentEncodedQuery
    else { return false }
    components.percentEncodedQuery = raw.replacingOccurrences(of: "+", with: "%20")
    guard let items = components.queryItems else { return false }
    let allowed: Set<String> = [
      "itemid", "server", "media_source_id", subtitle ? "subtitle_id" : "play_session_id",
    ]
    guard items.allSatisfy({ allowed.contains($0.name) && $0.value != nil }),
      Set(items.map(\.name)).count == items.count
    else { return false }
    let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    guard query["itemid"] == itemID, server == nil || query["server"] == server else {
      return false
    }
    if subtitle {
      guard let track = query["subtitle_id"], !track.isEmpty else { return false }
      guard let supplied = query["media_source_id"] else { return true }
      return !supplied.isEmpty && supplied == mediaSourceID
    }
    return mediaSourceID == nil || query["media_source_id"] == mediaSourceID
  }
}
