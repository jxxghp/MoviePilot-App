import Foundation

/// 媒体服务器浏览支持的标准排序方式（与后端 `/api/v1/mediaserver/browse` 协议一致）。
public enum MediaServerBrowseSort: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
  case dateCreated = "date_created"
  case premiereDate = "premiere_date"
  case rating = "rating"
  case name = "name"
  case random = "random"

  public var id: String { rawValue }

  /// 排序菜单展示文案。
  public var title: String {
    switch self {
    case .dateCreated: "最近添加"
    case .premiereDate: "发行日期"
    case .rating: "评分最高"
    case .name: "名称排序"
    case .random: "随机探索"
    }
  }

  /// 各排序方式的默认方向。
  public var defaultOrder: String {
    self == .name ? "asc" : "desc"
  }
}

/// 媒体服务器浏览的观看状态筛选条件。
public enum MediaServerPlayedFilter: String, CaseIterable, Codable, Identifiable, Hashable, Sendable
{
  case all = ""
  case unplayed = "unplayed"
  case played = "played"

  public var id: String { rawValue }

  /// 筛选条展示文案。
  public var title: String {
    switch self {
    case .all: "全部"
    case .unplayed: "未看"
    case .played: "已看"
    }
  }
}

/// 媒体服务器条目的结构维度，区分电影、剧集、季、集、音乐与目录。
public enum MediaServerItemKind: Hashable, Sendable {
  case movie
  case series
  case season
  case episode
  case musicAlbum
  case audio
  case boxSet
  case folder
  case other(String)

  /// 从后端 `item_type` 字段归一化维度枚举。
  public init(rawItemType: String?) {
    switch (rawItemType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "movie", "电影": self = .movie
    case "series", "show", "tv", "电视剧": self = .series
    case "season": self = .season
    case "episode": self = .episode
    case "musicalbum", "album": self = .musicAlbum
    case "audio", "track", "song", "music", "音乐": self = .audio
    case "boxset", "boxsets", "collection", "collections", "合集", "系列": self = .boxSet
    case "folder", "directory": self = .folder
    default: self = .other(rawItemType ?? "")
    }
  }

  /// 媒体库首屏和续页显式限定内容类型，普通分库不混入合集卡片。
  public static func libraryBrowseItemType(for rawLibraryType: String?) -> String {
    switch (rawLibraryType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "movie", "movies", "电影": "Movie"
    case "tv", "tvshows", "series", "show", "电视剧": "Series"
    case "music", "audio", "musicalbum", "音乐": "MusicAlbum"
    case "boxset", "boxsets", "collection", "collections", "合集", "系列": "BoxSet"
    default: "Movie,Series,MusicAlbum"
    }
  }

  /// 该维度是否可直接发起播放（而非仅作为目录或合集容器）。
  public var isDirectlyPlayable: Bool {
    switch self {
    case .movie, .episode, .audio: true
    default: false
    }
  }

  /// 该维度是否属于剧集三层体系（剧 / 季 / 集）。
  public var isTelevisionHierarchy: Bool {
    switch self {
    case .series, .season, .episode: true
    default: false
    }
  }

  /// 该维度是否属于音乐专辑或单曲（无影视观看语义，使用 1:1 方形封面）。
  public var isMusic: Bool {
    switch self {
    case .musicAlbum, .audio: true
    default: false
    }
  }

  /// 无封面或封面加载失败时的语义占位 SF Symbol（与 Web `MediaArtworkPlaceholder` 对齐）。
  public var artworkFallbackSymbol: String {
    switch self {
    case .movie: "film"
    case .series: "tv"
    case .season: "rectangle.stack"
    case .episode: "play.rectangle"
    case .musicAlbum: "opticaldisc"
    case .audio: "music.note"
    case .boxSet: "square.stack.3d.up"
    case .folder: "folder"
    case .other: "film"
    }
  }
}

/// 媒体服务器专辑曲目加载与格式化策略（统一本地库、Emby/Jellyfin 与 Navidrome 的曲目读取契约）。
public enum MediaServerAlbumTrackLoader {
  /// Navidrome 的 `browse` 忽略 `parent_id`，需直接走 `/mediaserver/season-episodes` 读取专辑曲目。
  public static func prefersSeasonEpisodesEndpoint(serverType: String?) -> Bool {
    (serverType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "navidrome"
  }

  /// 构造按 `parent_id` 分页浏览专辑下 `Audio` 子曲目的查询参数（与 Web `local.vue` 保持一致）。
  public static func browseQueryItems(
    server: String,
    albumID: String,
    startIndex: Int = 0,
    limit: Int = 100
  ) -> [URLQueryItem] {
    [
      URLQueryItem(name: "server", value: server),
      URLQueryItem(name: "parent_id", value: albumID),
      URLQueryItem(name: "item_type", value: "Audio"),
      URLQueryItem(name: "start_index", value: String(max(0, startIndex))),
      URLQueryItem(name: "limit", value: String(max(1, min(limit, 100)))),
    ]
  }

  /// 仅保留去重后的 `Audio` 曲目；服务端带曲号时按碟号与曲号稳定排序，否则保留服务端原始顺序。
  public static func filterAndSortTracks(
    _ items: [MediaServerBrowseItemDTO]
  ) -> [MediaServerBrowseItemDTO] {
    var seen = Set<String>()
    let audioOnly = items.filter { item in
      item.kind == .audio && seen.insert(item.itemId).inserted
    }
    let hasTrackNumbers = audioOnly.contains { $0.effectiveTrackNumber != nil }
    guard hasTrackNumbers else { return audioOnly }
    return audioOnly.enumerated()
      .sorted { lhs, rhs in
        let lDisc = lhs.element.effectiveDiscNumber ?? 0
        let rDisc = rhs.element.effectiveDiscNumber ?? 0
        if lDisc != rDisc { return lDisc < rDisc }
        let lTrack = lhs.element.effectiveTrackNumber ?? Int.max
        let rTrack = rhs.element.effectiveTrackNumber ?? Int.max
        if lTrack != rTrack { return lTrack < rTrack }
        return lhs.offset < rhs.offset
      }
      .map(\.element)
  }

  /// 将音乐曲目时长格式化为 `m:ss` 或 `h:mm:ss`（对齐 Web `formatTrackDuration`）。
  public static func formatTrackDuration(_ durationMs: Int?) -> String? {
    guard let durationMs, durationMs >= 1_000 else { return nil }
    let totalSec = durationMs / 1_000
    let hours = totalSec / 3_600
    let minutes = (totalSec % 3_600) / 60
    let seconds = totalSec % 60
    if hours > 0 {
      return String(format: "%d:%02d:%02d", hours, minutes, seconds)
    }
    return String(format: "%d:%02d", minutes, seconds)
  }
}

/// 兼容字符串或整数年份的受限 JSON 标量解码器。
public struct MediaServerFlexibleScalar: Decodable, Hashable, Sendable {
  public let value: String

  public init(_ value: String) {
    self.value = value
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let text = try? container.decode(String.self) {
      value = text
    } else if let number = try? container.decode(Int64.self) {
      value = String(number)
    } else if let double = try? container.decode(Double.self) {
      value = String(Int64(double))
    } else {
      value = ""
    }
  }
}

/// 媒体服务器单个媒体源中的视频、音频或字幕轨道信息。
public struct MediaServerStreamDTO: Decodable, Identifiable, Hashable, Sendable {
  public let index: Int?
  public let type: String
  public let codec: String?
  public let language: String?
  public let title: String?
  public let displayTitle: String?
  public let isDefault: Bool
  public let isForced: Bool
  public let isExternal: Bool
  public let subtitleId: String?
  public let channels: Int?
  public let channelLayout: String?
  public let bitrate: Int?
  public let width: Int?
  public let height: Int?
  public let videoRange: String?
  public let profile: String?
  public let level: String?
  public let frameRate: String?
  public let aspectRatio: String?
  public let isInterlaced: Bool?
  public let colorPrimaries: String?
  public let colorSpace: String?
  public let bitDepth: Int?
  public let sampleRate: Int?

  public var id: String {
    "\(type):\(index ?? -1):\(subtitleId ?? displayTitle ?? title ?? codec ?? "")"
  }

  private enum CodingKeys: String, CodingKey {
    case index, type, codec, language, title, channels, bitrate, width, height, profile, level
    case displayTitle = "display_title"
    case isDefault = "is_default"
    case isForced = "is_forced"
    case isExternal = "is_external"
    case subtitleId = "subtitle_id"
    case channelLayout = "channel_layout"
    case videoRange = "video_range"
    case frameRate = "frame_rate"
    case aspectRatio = "aspect_ratio"
    case isInterlaced = "is_interlaced"
    case colorPrimaries = "color_primaries"
    case colorSpace = "color_space"
    case bitDepth = "bit_depth"
    case sampleRate = "sample_rate"
  }

  public init(
    index: Int? = nil,
    type: String,
    codec: String? = nil,
    language: String? = nil,
    title: String? = nil,
    displayTitle: String? = nil,
    isDefault: Bool = false,
    isForced: Bool = false,
    isExternal: Bool = false,
    subtitleId: String? = nil,
    channels: Int? = nil,
    channelLayout: String? = nil,
    bitrate: Int? = nil,
    width: Int? = nil,
    height: Int? = nil,
    videoRange: String? = nil,
    profile: String? = nil,
    level: String? = nil,
    frameRate: String? = nil,
    aspectRatio: String? = nil,
    isInterlaced: Bool? = nil,
    colorPrimaries: String? = nil,
    colorSpace: String? = nil,
    bitDepth: Int? = nil,
    sampleRate: Int? = nil
  ) {
    self.index = index
    self.type = type
    self.codec = codec
    self.language = language
    self.title = title
    self.displayTitle = displayTitle
    self.isDefault = isDefault
    self.isForced = isForced
    self.isExternal = isExternal
    self.subtitleId = subtitleId
    self.channels = channels
    self.channelLayout = channelLayout
    self.bitrate = bitrate
    self.width = width
    self.height = height
    self.videoRange = videoRange
    self.profile = profile
    self.level = level
    self.frameRate = frameRate
    self.aspectRatio = aspectRatio
    self.isInterlaced = isInterlaced
    self.colorPrimaries = colorPrimaries
    self.colorSpace = colorSpace
    self.bitDepth = bitDepth
    self.sampleRate = sampleRate
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    index = try container.decodeIfPresent(Int.self, forKey: .index)
    type = try container.decodeIfPresent(String.self, forKey: .type) ?? "unknown"
    codec = try container.decodeIfPresent(String.self, forKey: .codec)
    language = try container.decodeIfPresent(String.self, forKey: .language)
    title = try container.decodeIfPresent(String.self, forKey: .title)
    displayTitle = try container.decodeIfPresent(String.self, forKey: .displayTitle)
    isDefault = try container.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
    isForced = try container.decodeIfPresent(Bool.self, forKey: .isForced) ?? false
    isExternal = try container.decodeIfPresent(Bool.self, forKey: .isExternal) ?? false
    subtitleId = try container.decodeIfPresent(String.self, forKey: .subtitleId)
    channels = try container.decodeIfPresent(Int.self, forKey: .channels)
    channelLayout = try container.decodeIfPresent(String.self, forKey: .channelLayout)
    bitrate = try container.decodeIfPresent(Int.self, forKey: .bitrate)
    width = try container.decodeIfPresent(Int.self, forKey: .width)
    height = try container.decodeIfPresent(Int.self, forKey: .height)
    videoRange = try container.decodeIfPresent(String.self, forKey: .videoRange)
    profile = try? container.decodeIfPresent(String.self, forKey: .profile)
    level = Self.decodeLevelText(container)
    frameRate = Self.decodeFrameRateText(container)
    aspectRatio = try? container.decodeIfPresent(String.self, forKey: .aspectRatio)
    isInterlaced = try? container.decodeIfPresent(Bool.self, forKey: .isInterlaced)
    colorPrimaries = try? container.decodeIfPresent(String.self, forKey: .colorPrimaries)
    colorSpace = try? container.decodeIfPresent(String.self, forKey: .colorSpace)
    bitDepth = try? container.decodeIfPresent(Int.self, forKey: .bitDepth)
    sampleRate = try? container.decodeIfPresent(Int.self, forKey: .sampleRate)
  }

  private static func decodeLevelText(_ container: KeyedDecodingContainer<CodingKeys>) -> String? {
    if let text = try? container.decodeIfPresent(String.self, forKey: .level) {
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    if let number = try? container.decodeIfPresent(Double.self, forKey: .level), number > 0 {
      if number.truncatingRemainder(dividingBy: 1) == 0 {
        return String(format: "%.1f", number)
      }
      return Self.trimTrailingZeros(String(format: "%.2f", number))
    }
    return nil
  }

  private static func decodeFrameRateText(
    _ container: KeyedDecodingContainer<CodingKeys>
  ) -> String? {
    if let text = try? container.decodeIfPresent(String.self, forKey: .frameRate) {
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    if let number = try? container.decodeIfPresent(Double.self, forKey: .frameRate), number > 0 {
      return Self.trimTrailingZeros(String(format: "%.6f", number))
    }
    return nil
  }

  private static func trimTrailingZeros(_ value: String) -> String {
    guard value.contains(".") else { return value }
    var trimmed = value
    while trimmed.last == "0" {
      trimmed.removeLast()
    }
    if trimmed.last == "." {
      trimmed.removeLast()
    }
    return trimmed
  }

  private static func gcd(_ a: Int, _ b: Int) -> Int {
    var x = abs(a)
    var y = abs(b)
    while y != 0 {
      let r = x % y
      x = y
      y = r
    }
    return max(x, 1)
  }

  /// 视频像素分辨率展示文本（如 `1920x1080`）。
  public var formattedResolution: String? {
    guard let w = width, let h = height, w > 0, h > 0 else { return nil }
    return "\(w)x\(h)"
  }

  /// 视频画面长宽比（优先读取服务端 `aspect_ratio`，缺省时通过宽高最大公约数推导如 `16:9`）。
  public var inferredAspectRatio: String? {
    if let raw = aspectRatio?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      return raw
    }
    guard let w = width, let h = height, w > 0, h > 0 else { return nil }
    let divisor = Self.gcd(w, h)
    let rw = w / divisor
    let rh = h / divisor
    if rw <= 32 && rh <= 32 {
      return "\(rw):\(rh)"
    }
    return String(format: "%.2f:1", Double(w) / Double(h))
  }

  /// 轨道比特率格式化文本（如 `14.3mbps` 或 `1000kbps`）。
  public var formattedBitrate: String? {
    guard let bitrate, bitrate > 0 else { return nil }
    if bitrate >= 2_000_000 {
      return String(format: "%.1fmbps", Double(bitrate) / 1_000_000.0)
    }
    if bitrate >= 1_000 {
      return "\(Int((Double(bitrate) / 1_000.0).rounded()))kbps"
    }
    return "\(bitrate)bps"
  }

  /// 音频采样率格式化文本（如 `48000Hz`）。
  public var formattedSampleRate: String? {
    guard let sampleRate, sampleRate > 0 else { return nil }
    return "\(sampleRate)Hz"
  }

  /// 供播前选择器和规格区展示的简洁轨道名称。
  public var resolvedLabel: String {
    if let displayTitle, !displayTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return displayTitle
    }
    var parts: [String] = []
    if let title, !title.isEmpty { parts.append(title) }
    if let language, !language.isEmpty, !parts.contains(language) {
      parts.append(language.uppercased())
    }
    if let codec, !codec.isEmpty { parts.append(codec.uppercased()) }
    if let channelLayout, !channelLayout.isEmpty { parts.append(channelLayout) }
    if parts.isEmpty {
      return type == "audio" ? "默认音轨" : (type == "subtitle" ? "字幕" : "轨道")
    }
    return parts.joined(separator: " · ")
  }

  /// 视频分辨率标签（如 4K / 1080P / 720P）。
  public var resolutionLabel: String? {
    guard type == "video" else { return nil }
    let w = width ?? 0
    let h = height ?? 0
    if w >= 3800 || h >= 2100 { return "4K" }
    if w >= 1900 || h >= 1000 { return "1080P" }
    if w >= 1200 || h >= 700 { return "720P" }
    if h > 0 { return "\(h)P" }
    return nil
  }

  /// 判断该字幕轨道是否为中文（简体/繁体/zh/chi/cmn）。
  public var isChineseTrack: Bool {
    let haystack = [language, title, displayTitle]
      .compactMap { $0?.lowercased() }
      .joined(separator: " ")
    let keywords = [
      "zh", "chi", "zho", "cmn", "chs", "cht", "中文", "简体", "繁体", "国语", "中字", "chinese",
    ]
    return keywords.contains { haystack.contains($0) }
  }
}

/// 媒体服务器条目的单个文件版本（多版本支持）。
public struct MediaServerSourceDTO: Decodable, Identifiable, Hashable, Sendable {
  public let id: String
  public let name: String?
  public let container: String?
  public let size: Int64?
  public let bitrate: Int?
  public let durationMs: Int?
  public let streams: [MediaServerStreamDTO]

  private enum CodingKeys: String, CodingKey {
    case id, name, container, size, bitrate, streams
    case durationMs = "duration_ms"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .id))?.value ?? ""
    name = try container.decodeIfPresent(String.self, forKey: .name)
    self.container = try container.decodeIfPresent(String.self, forKey: .container)
    size = try container.decodeIfPresent(Int64.self, forKey: .size)
    bitrate = try container.decodeIfPresent(Int.self, forKey: .bitrate)
    durationMs = try container.decodeIfPresent(Int.self, forKey: .durationMs)
    streams = (try? container.decodeIfPresent([MediaServerStreamDTO].self, forKey: .streams)) ?? []
  }

  public init(
    id: String,
    name: String? = nil,
    container: String? = nil,
    size: Int64? = nil,
    bitrate: Int? = nil,
    durationMs: Int? = nil,
    streams: [MediaServerStreamDTO] = []
  ) {
    self.id = id
    self.name = name
    self.container = container
    self.size = size
    self.bitrate = bitrate
    self.durationMs = durationMs
    self.streams = streams
  }

  public var videoStreams: [MediaServerStreamDTO] {
    streams.filter { $0.type.lowercased() == "video" }
  }
  public var audioStreams: [MediaServerStreamDTO] { streams.filter { $0.type == "audio" } }
  public var subtitleStreams: [MediaServerStreamDTO] { streams.filter { $0.type == "subtitle" } }

  /// 简洁的媒体规格摘要（分辨率 / HDR / 编码 / 容器 / 文件大小）。
  public var specSummary: String {
    var parts: [String] = []
    if let video = videoStreams.first {
      if let res = video.resolutionLabel { parts.append(res) }
      if let range = video.videoRange, !range.isEmpty, range.uppercased() != "SDR" {
        parts.append(range)
      }
      if let codec = video.codec, !codec.isEmpty { parts.append(codec.uppercased()) }
    } else if let audio = audioStreams.first {
      let containerName = container?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
      if let codec = audio.codec?.trimmingCharacters(in: .whitespacesAndNewlines),
        !codec.isEmpty,
        codec.uppercased() != containerName
      {
        parts.append(codec.uppercased())
      }
      if let layout = audio.channelLayout, !layout.isEmpty {
        parts.append(layout)
      } else if let ch = audio.channels, ch > 0 {
        parts.append("\(ch)ch")
      }
    }
    if let container, !container.isEmpty { parts.append(container.uppercased()) }
    if let size, size > 0 {
      parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
    }
    return parts.isEmpty ? (name ?? id) : parts.joined(separator: " · ")
  }
}

/// 媒体服务器演职员 DTO。
public struct MediaServerPersonDTO: Decodable, Identifiable, Hashable, Sendable {
  public let id: String?
  public let name: String
  public let role: String?
  public let type: String?
  public let image: String?

  public var stableID: String { id ?? "\(name):\(role ?? type ?? "")" }
}

/// 媒体服务器条目附带的单来源评分项（如 IMDb / TMDB / 豆瓣 / 烂番茄影评新鲜度）。
public struct MediaServerRatingDTO: Decodable, Hashable, Sendable {
  public let source: String
  public let value: Double
  public let scale: String

  public init(source: String, value: Double, scale: String = "ten") {
    self.source = source
    self.value = value
    self.scale = scale
  }

  private enum CodingKeys: String, CodingKey {
    case source, value, scale
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    source = (try? container.decodeIfPresent(String.self, forKey: .source)) ?? "community"
    value = (try? container.decodeIfPresent(Double.self, forKey: .value)) ?? 0
    scale = (try? container.decodeIfPresent(String.self, forKey: .scale)) ?? "ten"
  }
}

/// 媒体服务器浏览、季列表与分集列表共用的轻量卡片 DTO。
public struct MediaServerBrowseItemDTO: Decodable, Identifiable, Hashable, Sendable {
  public let itemId: String
  public let server: String?
  public let serverType: String?
  public let itemType: String
  public let mediaType: String?
  public let title: String
  public let originalTitle: String?
  public let subtitle: String?
  public let artist: String?
  public let album: String?
  public let overview: String?
  public let yearScalar: MediaServerFlexibleScalar?
  public let premiereDate: String?
  public let rating: Double?
  public let criticRating: Double?
  public let durationMs: Int?
  public let poster: String?
  public let backdrop: String?
  public let thumb: String?
  public let seriesId: String?
  public let seriesName: String?
  public let seasonId: String?
  public let seasonNumber: Int?
  public let episodeNumber: Int?
  public let discNumber: Int?
  public let trackNumber: Int?
  public let childCount: Int?
  public let played: Bool?
  /// 当前查询用户在本剧或本季内已有且未看的集数，缺失时保持未知。
  public let unplayedCount: Int?
  public let playedPercentage: Double?
  public let resumePositionMs: Int?
  public let useCookies: Bool?
  public let favorite: Bool?

  public var id: String { "\(server ?? "srv"):\(itemId)" }
  public var kind: MediaServerItemKind { MediaServerItemKind(rawItemType: itemType) }

  /// 媒体库浏览与最新入库复用同一观看状态规则，正数计数优先于勾选。
  public var watchState: MediaServerWatchState {
    MediaServerWatchState(itemType: itemType, played: played, unplayedCount: unplayedCount)
  }

  /// 年份展示文本（自动回退 premiereDate 前四位）。
  public var yearText: String? {
    if let val = yearScalar?.value.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
      return val
    }
    if let premiereDate, premiereDate.count >= 4 {
      return String(premiereDate.prefix(4))
    }
    return nil
  }

  /// 分集标准编号（例如 `S01E05` 或 `第 5 集`）。
  public var episodeCode: String? {
    guard kind == .episode else { return nil }
    if let s = seasonNumber, let e = episodeNumber {
      return String(format: "S%02dE%02d", s, e)
    }
    if let e = episodeNumber {
      return "第 \(e) 集"
    }
    return nil
  }

  /// 观看进度归一化比例（0...1），无有效进度时为 nil。
  public var progressFraction: Double? {
    if let playedPercentage, playedPercentage > 0 {
      return min(max(playedPercentage / 100.0, 0), 1)
    }
    if let resumePositionMs, let durationMs, resumePositionMs > 0, durationMs > 0 {
      return min(max(Double(resumePositionMs) / Double(durationMs), 0), 1)
    }
    return nil
  }

  /// 人类可读的时长展示（例如 `1 小时 42 分` 或 `46 分钟`）。
  public var formattedDuration: String? {
    guard let durationMs, durationMs > 0 else { return nil }
    let totalMinutes = max(1, durationMs / 60_000)
    let hours = totalMinutes / 60
    let minutes = totalMinutes % 60
    if hours > 0 {
      return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时"
    }
    return "\(minutes) 分钟"
  }

  /// 音乐曲目时长展示（例如 `3:45` 或 `1:02:15`）。
  public var formattedTrackDuration: String? {
    MediaServerAlbumTrackLoader.formatTrackDuration(durationMs)
  }

  /// 优先读取显式 `artist`，缺失时回退 `subtitle`。
  public var resolvedArtist: String? {
    if let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty {
      return artist
    }
    if let subtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !subtitle.isEmpty {
      return subtitle
    }
    return nil
  }

  /// 曲目所属碟号（优先 `disc_number`，兼容 Navidrome/Emby 的 `season_number`）。
  public var effectiveDiscNumber: Int? {
    discNumber ?? seasonNumber
  }

  /// 曲目序号（优先 `track_number`，兼容 Navidrome/Emby 的 `episode_number`）。
  public var effectiveTrackNumber: Int? {
    trackNumber ?? episodeNumber
  }

  private enum CodingKeys: String, CodingKey {
    case server, title, subtitle, artist, album, overview, rating, poster, backdrop, thumb, played,
      favorite
    case criticRating = "critic_rating"
    case itemId = "item_id"
    case serverType = "server_type"
    case itemType = "item_type"
    case mediaType = "media_type"
    case originalTitle = "original_title"
    case yearScalar = "year"
    case premiereDate = "premiere_date"
    case durationMs = "duration_ms"
    case seriesId = "series_id"
    case seriesName = "series_name"
    case seasonId = "season_id"
    case seasonNumber = "season_number"
    case episodeNumber = "episode_number"
    case discNumber = "disc_number"
    case trackNumber = "track_number"
    case childCount = "child_count"
    case unplayedCount = "unplayed_count"
    case playedPercentage = "played_percentage"
    case resumePositionMs = "resume_position_ms"
    case useCookies = "use_cookies"
  }

  /// 构造当前条目的浏览快照，不从子条目总数或进度推断观看状态。
  public init(
    itemId: String,
    server: String? = nil,
    serverType: String? = nil,
    itemType: String = "Movie",
    mediaType: String? = nil,
    title: String,
    originalTitle: String? = nil,
    subtitle: String? = nil,
    artist: String? = nil,
    album: String? = nil,
    overview: String? = nil,
    year: String? = nil,
    premiereDate: String? = nil,
    rating: Double? = nil,
    criticRating: Double? = nil,
    durationMs: Int? = nil,
    poster: String? = nil,
    backdrop: String? = nil,
    thumb: String? = nil,
    seriesId: String? = nil,
    seriesName: String? = nil,
    seasonId: String? = nil,
    seasonNumber: Int? = nil,
    episodeNumber: Int? = nil,
    discNumber: Int? = nil,
    trackNumber: Int? = nil,
    childCount: Int? = nil,
    played: Bool? = nil,
    unplayedCount: Int? = nil,
    playedPercentage: Double? = nil,
    resumePositionMs: Int? = nil,
    useCookies: Bool? = nil,
    favorite: Bool? = nil
  ) {
    self.itemId = itemId
    self.server = server
    self.serverType = serverType
    self.itemType = itemType
    self.mediaType = mediaType
    self.title = title
    self.originalTitle = originalTitle
    self.subtitle = subtitle
    self.artist = artist
    self.album = album
    self.overview = overview
    self.yearScalar = year.map(MediaServerFlexibleScalar.init)
    self.premiereDate = premiereDate
    self.rating = rating
    self.criticRating = criticRating
    self.durationMs = durationMs
    self.poster = poster
    self.backdrop = backdrop
    self.thumb = thumb
    self.seriesId = seriesId
    self.seriesName = seriesName
    self.seasonId = seasonId
    self.seasonNumber = seasonNumber
    self.episodeNumber = episodeNumber
    self.discNumber = discNumber
    self.trackNumber = trackNumber
    self.childCount = childCount
    self.played = played
    self.unplayedCount = unplayedCount.flatMap { $0 >= 0 ? $0 : nil }
    self.playedPercentage = playedPercentage
    self.resumePositionMs = resumePositionMs
    self.useCookies = useCookies
    self.favorite = favorite
  }

  /// 解码当前条目的观看数据；旧后端未返回计数或给出非法值时保持未知。
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    itemId = try container.decode(MediaServerFlexibleScalar.self, forKey: .itemId).value
    server = try container.decodeIfPresent(String.self, forKey: .server)
    serverType = try container.decodeIfPresent(String.self, forKey: .serverType)
    itemType = try container.decodeIfPresent(String.self, forKey: .itemType) ?? "Movie"
    mediaType = try container.decodeIfPresent(String.self, forKey: .mediaType)
    title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
    originalTitle = try container.decodeIfPresent(String.self, forKey: .originalTitle)
    subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
    artist = try? container.decodeIfPresent(String.self, forKey: .artist)
    album = try? container.decodeIfPresent(String.self, forKey: .album)
    overview = try container.decodeIfPresent(String.self, forKey: .overview)
    yearScalar = try container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .yearScalar)
    premiereDate = try container.decodeIfPresent(String.self, forKey: .premiereDate)
    rating = try container.decodeIfPresent(Double.self, forKey: .rating)
    criticRating = try? container.decodeIfPresent(Double.self, forKey: .criticRating)
    durationMs = try container.decodeIfPresent(Int.self, forKey: .durationMs)
    poster = try container.decodeIfPresent(String.self, forKey: .poster)
    backdrop = try container.decodeIfPresent(String.self, forKey: .backdrop)
    thumb = try container.decodeIfPresent(String.self, forKey: .thumb)
    seriesId = try container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .seriesId)?
      .value
    seriesName = try container.decodeIfPresent(String.self, forKey: .seriesName)
    seasonId = try container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .seasonId)?
      .value
    seasonNumber = try container.decodeIfPresent(Int.self, forKey: .seasonNumber)
    episodeNumber = try container.decodeIfPresent(Int.self, forKey: .episodeNumber)
    discNumber = try? container.decodeIfPresent(Int.self, forKey: .discNumber)
    trackNumber = try? container.decodeIfPresent(Int.self, forKey: .trackNumber)
    childCount = try container.decodeIfPresent(Int.self, forKey: .childCount)
    played = try? container.decodeIfPresent(Bool.self, forKey: .played)
    let count = try? container.decodeIfPresent(Int.self, forKey: .unplayedCount)
    unplayedCount = count.flatMap { $0 >= 0 ? $0 : nil }
    playedPercentage = try container.decodeIfPresent(Double.self, forKey: .playedPercentage)
    resumePositionMs = try container.decodeIfPresent(Int.self, forKey: .resumePositionMs)
    useCookies = try container.decodeIfPresent(Bool.self, forKey: .useCookies)
    favorite = try? container.decodeIfPresent(Bool.self, forKey: .favorite)
  }

  /// 生成仅更新观看或收藏状态的副本，保留其余元数据供卡片立即刷新。
  public func updatingCardState(
    played: Bool? = nil,
    updatePlayed: Bool = false,
    unplayedCount: Int? = nil,
    updateUnplayedCount: Bool = false,
    favorite: Bool? = nil,
    updateFavorite: Bool = false
  ) -> MediaServerBrowseItemDTO {
    MediaServerBrowseItemDTO(
      itemId: itemId,
      server: server,
      serverType: serverType,
      itemType: itemType,
      mediaType: mediaType,
      title: title,
      originalTitle: originalTitle,
      subtitle: subtitle,
      artist: artist,
      album: album,
      overview: overview,
      year: yearScalar?.value,
      premiereDate: premiereDate,
      rating: rating,
      criticRating: criticRating,
      durationMs: durationMs,
      poster: poster,
      backdrop: backdrop,
      thumb: thumb,
      seriesId: seriesId,
      seriesName: seriesName,
      seasonId: seasonId,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      discNumber: discNumber,
      trackNumber: trackNumber,
      childCount: childCount,
      played: updatePlayed ? played : self.played,
      unplayedCount: updateUnplayedCount ? unplayedCount : self.unplayedCount,
      playedPercentage: updatePlayed ? (played == true ? 100 : 0) : playedPercentage,
      resumePositionMs: updatePlayed ? 0 : resumePositionMs,
      useCookies: useCookies,
      favorite: updateFavorite ? favorite : self.favorite
    )
  }
}

/// 媒体服务器分页浏览响应模型。
public struct MediaServerBrowsePageDTO: Decodable, Sendable {
  public let items: [MediaServerBrowseItemDTO]
  public let totalCount: Int
  public let startIndex: Int
  public let limit: Int
  public let hasMore: Bool
  public let nextStartIndex: Int

  private enum CodingKeys: String, CodingKey {
    case items, limit
    case totalCount = "total_count"
    case startIndex = "start_index"
    case hasMore = "has_more"
    case nextStartIndex = "next_start_index"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    items = (try? container.decodeIfPresent([MediaServerBrowseItemDTO].self, forKey: .items)) ?? []
    totalCount = (try? container.decodeIfPresent(Int.self, forKey: .totalCount)) ?? items.count
    startIndex = (try? container.decodeIfPresent(Int.self, forKey: .startIndex)) ?? 0
    limit = (try? container.decodeIfPresent(Int.self, forKey: .limit)) ?? 30
    hasMore = (try? container.decodeIfPresent(Bool.self, forKey: .hasMore)) ?? false
    nextStartIndex =
      (try? container.decodeIfPresent(Int.self, forKey: .nextStartIndex))
      ?? (startIndex + items.count)
  }
}

/// 当前媒体库全部排序结果中某个字母的首条匹配位置。
public struct MediaServerBrowseIndexEntry: Decodable, Equatable, Sendable {
  public let letter: String
  public let offset: Int
  public let itemID: String

  private enum CodingKeys: String, CodingKey {
    case letter, offset
    case itemID = "item_id"
  }
}

/// 服务端索引只包含有实际条目的字母。
public struct MediaServerBrowseIndex: Decodable, Sendable {
  public let entries: [MediaServerBrowseIndexEntry]
}

/// 媒体库可用筛选项与排序键。
public struct MediaServerFilterOptionsDTO: Decodable, Sendable {
  public let genres: [String]
  public let years: [Int]
  public let itemTypes: [String]
  public let sortOptions: [String]

  private enum CodingKeys: String, CodingKey {
    case genres, years
    case itemTypes = "item_types"
    case sortOptions = "sort_options"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    genres = (try? container.decodeIfPresent([String].self, forKey: .genres)) ?? []
    years = (try? container.decodeIfPresent([Int].self, forKey: .years)) ?? []
    itemTypes = (try? container.decodeIfPresent([String].self, forKey: .itemTypes)) ?? []
    sortOptions =
      (try? container.decodeIfPresent([String].self, forKey: .sortOptions))
      ?? MediaServerBrowseSort.allCases.map(\.rawValue)
  }

  public init(
    genres: [String] = [],
    years: [Int] = [],
    itemTypes: [String] = [],
    sortOptions: [String] = MediaServerBrowseSort.allCases.map(\.rawValue)
  ) {
    self.genres = genres
    self.years = years
    self.itemTypes = itemTypes
    self.sortOptions = sortOptions
  }
}

/// 媒体服务器单个条目的完整详情 DTO（覆盖 Movie / Series / Season / Episode / Music）。
public struct MediaServerItemDetailDTO: Decodable, Identifiable, Hashable, Sendable {
  public let itemId: String
  public let server: String?
  public let serverType: String?
  public let itemType: String
  public let mediaType: String?
  public let title: String
  public let originalTitle: String?
  public let subtitle: String?
  public let artist: String?
  public let album: String?
  public let overview: String?
  public let tagline: String?
  public let yearScalar: MediaServerFlexibleScalar?
  public let premiereDate: String?
  public let officialRating: String?
  public let rating: Double?
  public let criticRating: Double?
  public let ratings: [MediaServerRatingDTO]
  public let durationMs: Int?
  public let poster: String?
  public let backdrop: String?
  public let thumb: String?
  public let logo: String?
  public let logoLanguage: String?
  public let genres: [String]
  public let studios: [String]
  public let people: [MediaServerPersonDTO]
  public let mediaSource: String?
  public let mediaId: String?
  public let imdbId: String?
  public let tmdbId: String?
  public let tvdbId: String?
  public let doubanId: String?
  public let parentId: String?
  public let seriesId: String?
  public let seriesName: String?
  public let seasonId: String?
  public let seasonName: String?
  public let seasonNumber: Int?
  public let episodeNumber: Int?
  public let discNumber: Int?
  public let trackNumber: Int?
  public let seasonCount: Int?
  public let episodeCount: Int?
  public let childCount: Int?
  public let played: Bool?
  public let playedPercentage: Double?
  public let resumePositionMs: Int?
  public let useCookies: Bool?
  public let mediaSources: [MediaServerSourceDTO]
  public let partCount: Int?
  public let parts: [MediaServerPartDTO]
  public let playUrl: String?
  public let canPlay: Bool
  public let favorite: Bool?

  public var id: String { "\(server ?? "srv"):\(itemId)" }
  public var kind: MediaServerItemKind { MediaServerItemKind(rawItemType: itemType) }

  /// 年份展示文本。
  public var yearText: String? {
    if let val = yearScalar?.value.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
      return val
    }
    if let premiereDate, premiereDate.count >= 4 {
      return String(premiereDate.prefix(4))
    }
    return nil
  }

  /// 时长展示文本。
  public var formattedDuration: String? {
    guard let durationMs, durationMs > 0 else { return nil }
    let totalMinutes = max(1, durationMs / 60_000)
    let hours = totalMinutes / 60
    let minutes = totalMinutes % 60
    if hours > 0 {
      return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时"
    }
    return "\(minutes) 分钟"
  }

  /// 音乐曲目时长展示（例如 `3:45` 或 `1:02:15`）。
  public var formattedTrackDuration: String? {
    MediaServerAlbumTrackLoader.formatTrackDuration(durationMs)
  }

  /// 优先读取显式 `artist`，缺失时回退 `subtitle`。
  public var resolvedArtist: String? {
    if let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty {
      return artist
    }
    if let subtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !subtitle.isEmpty {
      return subtitle
    }
    return nil
  }

  /// 解析用于订阅或跳转 MoviePilot 外部元数据详情页的身份（优先 TMDB / 豆瓣）；合集、目录与音频无对应的影视媒体源编号，统一返回 nil。
  public var resolvedExternalIdentity: (source: String, mediaID: String, type: String)? {
    guard kind == .movie || kind.isTelevisionHierarchy else { return nil }
    let businessType = (mediaType == "电视剧" || kind.isTelevisionHierarchy) ? "电视剧" : "电影"
    if let mediaSource, !mediaSource.isEmpty, let mediaId, !mediaId.isEmpty, mediaId != "0" {
      return (mediaSource.lowercased(), mediaId, businessType)
    }
    if let tmdbId, !tmdbId.isEmpty, tmdbId != "0" {
      return ("themoviedb", tmdbId, businessType)
    }
    if let doubanId, !doubanId.isEmpty, doubanId != "0" {
      return ("douban", doubanId, businessType)
    }
    return nil
  }

  private enum CodingKeys: String, CodingKey {
    case server, title, subtitle, artist, album, overview, tagline, rating, ratings, poster,
      backdrop, thumb, logo
    case criticRating = "critic_rating"
    case logoPath = "logo_path"
    case logoLanguage = "logo_language"
    case genres, studios, people, played
    case itemId = "item_id"
    case serverType = "server_type"
    case itemType = "item_type"
    case mediaType = "media_type"
    case originalTitle = "original_title"
    case yearScalar = "year"
    case premiereDate = "premiere_date"
    case officialRating = "official_rating"
    case durationMs = "duration_ms"
    case mediaSource = "media_source"
    case mediaId = "media_id"
    case imdbId = "imdb_id"
    case tmdbId = "tmdb_id"
    case tvdbId = "tvdb_id"
    case doubanId = "douban_id"
    case parentId = "parent_id"
    case seriesId = "series_id"
    case seriesName = "series_name"
    case seasonId = "season_id"
    case seasonName = "season_name"
    case seasonNumber = "season_number"
    case episodeNumber = "episode_number"
    case discNumber = "disc_number"
    case trackNumber = "track_number"
    case seasonCount = "season_count"
    case episodeCount = "episode_count"
    case childCount = "child_count"
    case playedPercentage = "played_percentage"
    case resumePositionMs = "resume_position_ms"
    case useCookies = "use_cookies"
    case mediaSources = "media_sources"
    case partCount = "part_count"
    case parts
    case playUrl = "play_url"
    case canPlay = "can_play"
    case favorite
  }

  /// 兼容旧后端缺少分卷字段的详情响应。
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    itemId =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .itemId))?.value ?? ""
    server = try container.decodeIfPresent(String.self, forKey: .server)
    serverType = try container.decodeIfPresent(String.self, forKey: .serverType)
    itemType = (try? container.decodeIfPresent(String.self, forKey: .itemType)) ?? "Movie"
    mediaType = try container.decodeIfPresent(String.self, forKey: .mediaType)
    title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
    originalTitle = try container.decodeIfPresent(String.self, forKey: .originalTitle)
    subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
    artist = try? container.decodeIfPresent(String.self, forKey: .artist)
    album = try? container.decodeIfPresent(String.self, forKey: .album)
    overview = try container.decodeIfPresent(String.self, forKey: .overview)
    tagline = try container.decodeIfPresent(String.self, forKey: .tagline)
    yearScalar = try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .yearScalar)
    premiereDate = try container.decodeIfPresent(String.self, forKey: .premiereDate)
    officialRating = try container.decodeIfPresent(String.self, forKey: .officialRating)
    rating = try container.decodeIfPresent(Double.self, forKey: .rating)
    criticRating = try? container.decodeIfPresent(Double.self, forKey: .criticRating)
    ratings =
      (try? container.decodeIfPresent([MediaServerRatingDTO].self, forKey: .ratings)) ?? []
    durationMs = try container.decodeIfPresent(Int.self, forKey: .durationMs)
    poster = try container.decodeIfPresent(String.self, forKey: .poster)
    backdrop = try container.decodeIfPresent(String.self, forKey: .backdrop)
    thumb = try container.decodeIfPresent(String.self, forKey: .thumb)
    let rawLogo = try? container.decodeIfPresent(String.self, forKey: .logo)
    let rawLogoPath = try? container.decodeIfPresent(String.self, forKey: .logoPath)
    logo =
      (rawLogo?.isEmpty == false ? rawLogo : nil)
      ?? (rawLogoPath?.isEmpty == false ? rawLogoPath : nil)
    logoLanguage = try? container.decodeIfPresent(String.self, forKey: .logoLanguage)
    genres = (try? container.decodeIfPresent([String].self, forKey: .genres)) ?? []
    studios = (try? container.decodeIfPresent([String].self, forKey: .studios)) ?? []
    people = (try? container.decodeIfPresent([MediaServerPersonDTO].self, forKey: .people)) ?? []
    mediaSource = try container.decodeIfPresent(String.self, forKey: .mediaSource)
    mediaId =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .mediaId))?.value
    imdbId =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .imdbId))?.value
    tmdbId =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .tmdbId))?.value
    tvdbId =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .tvdbId))?.value
    doubanId =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .doubanId))?.value
    parentId =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .parentId))?.value
    seriesId =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .seriesId))?.value
    seriesName = try container.decodeIfPresent(String.self, forKey: .seriesName)
    seasonId =
      (try? container.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .seasonId))?.value
    seasonName = try container.decodeIfPresent(String.self, forKey: .seasonName)
    seasonNumber = try container.decodeIfPresent(Int.self, forKey: .seasonNumber)
    episodeNumber = try container.decodeIfPresent(Int.self, forKey: .episodeNumber)
    discNumber = try? container.decodeIfPresent(Int.self, forKey: .discNumber)
    trackNumber = try? container.decodeIfPresent(Int.self, forKey: .trackNumber)
    seasonCount = try container.decodeIfPresent(Int.self, forKey: .seasonCount)
    episodeCount = try container.decodeIfPresent(Int.self, forKey: .episodeCount)
    childCount = try container.decodeIfPresent(Int.self, forKey: .childCount)
    played = try container.decodeIfPresent(Bool.self, forKey: .played)
    playedPercentage = try container.decodeIfPresent(Double.self, forKey: .playedPercentage)
    resumePositionMs = try container.decodeIfPresent(Int.self, forKey: .resumePositionMs)
    useCookies = try container.decodeIfPresent(Bool.self, forKey: .useCookies)
    mediaSources =
      (try? container.decodeIfPresent([MediaServerSourceDTO].self, forKey: .mediaSources)) ?? []
    partCount = try? container.decodeIfPresent(Int.self, forKey: .partCount)
    parts = (try? container.decodeIfPresent([MediaServerPartDTO].self, forKey: .parts)) ?? []
    playUrl = try container.decodeIfPresent(String.self, forKey: .playUrl)
    canPlay = (try? container.decodeIfPresent(Bool.self, forKey: .canPlay)) ?? true
    favorite = try? container.decodeIfPresent(Bool.self, forKey: .favorite)
  }
}

/// 播前用户选择的版本、音轨与字幕配置，由详情页透传至本地播放器自动生效。
public struct MediaPlaybackTrackSelection: Hashable, Sendable {
  public var manualAudio = false
  public var manualSubtitle = false
  public var subtitleForced = false
  public var edition: PlaybackEdition?
  public var mediaSourceID: String?
  public var audioOrdinal: Int?
  public var audioLanguage: String?
  public var audioDisplayTitle: String?
  public var subtitleDisabled: Bool
  public var subtitleOrdinal: Int?
  public var subtitleExternalID: String?
  public var subtitleLanguage: String?
  public var subtitleDisplayTitle: String?

  /// 创建只在当前播放条目内有效的轨道选择。
  public init(
    mediaSourceID: String? = nil,
    audioOrdinal: Int? = nil,
    audioLanguage: String? = nil,
    audioDisplayTitle: String? = nil,
    subtitleDisabled: Bool = false,
    subtitleOrdinal: Int? = nil,
    subtitleExternalID: String? = nil,
    subtitleLanguage: String? = nil,
    subtitleDisplayTitle: String? = nil
  ) {
    self.mediaSourceID = mediaSourceID
    self.audioOrdinal = audioOrdinal
    self.audioLanguage = audioLanguage
    self.audioDisplayTitle = audioDisplayTitle
    self.subtitleDisabled = subtitleDisabled
    self.subtitleOrdinal = subtitleOrdinal
    self.subtitleExternalID = subtitleExternalID
    self.subtitleLanguage = subtitleLanguage
    self.subtitleDisplayTitle = subtitleDisplayTitle
  }

  /// 基于当前媒体源轨道与用户「优先中文字幕」偏好生成合理的默认播前选择。
  public static func defaultSelection(
    for source: MediaServerSourceDTO?,
    preferChineseSub: Bool = true
  ) -> MediaPlaybackTrackSelection {
    guard let source else { return MediaPlaybackTrackSelection() }

    let audioStreams = source.audioStreams
    let audioIndex =
      audioStreams.firstIndex(where: \.isDefault)
      ?? (audioStreams.isEmpty ? nil : 0)
    let chosenAudio = audioIndex.map { audioStreams[$0] }

    let subtitleStreams = source.subtitleStreams
    let embeddedSubs = subtitleStreams.filter { !$0.isExternal && $0.subtitleId == nil }
    var subDisabled = subtitleStreams.isEmpty
    var chosenSubOrdinal: Int?
    var chosenExternalID: String?
    var chosenSubLang: String?
    var chosenSubTitle: String?

    if !subtitleStreams.isEmpty {
      let chosenSub: MediaServerStreamDTO?
      if preferChineseSub, let zh = subtitleStreams.first(where: \.isChineseTrack) {
        chosenSub = zh
      } else {
        chosenSub = subtitleStreams.first(where: \.isDefault) ?? subtitleStreams.first
      }
      if let chosenSub {
        subDisabled = false
        chosenSubLang = chosenSub.language
        chosenSubTitle = chosenSub.resolvedLabel
        if let extID = chosenSub.subtitleId, !extID.isEmpty {
          chosenExternalID = extID
        } else if let ordinal = embeddedSubs.firstIndex(where: { $0.id == chosenSub.id }) {
          chosenSubOrdinal = ordinal
        }
      }
    }

    return MediaPlaybackTrackSelection(
      mediaSourceID: source.id,
      audioOrdinal: audioIndex,
      audioLanguage: chosenAudio?.language,
      audioDisplayTitle: chosenAudio?.resolvedLabel,
      subtitleDisabled: subDisabled,
      subtitleOrdinal: chosenSubOrdinal,
      subtitleExternalID: chosenExternalID,
      subtitleLanguage: chosenSubLang,
      subtitleDisplayTitle: chosenSubTitle
    )
  }

  /// 构造选择特定字幕轨道后的新选择状态（自动区分外挂字幕与内嵌字幕序号）。
  public func selectingSubtitle(
    _ stream: MediaServerStreamDTO?,
    in source: MediaServerSourceDTO?
  ) -> MediaPlaybackTrackSelection {
    var copy = self
    copy.manualSubtitle = true
    copy.subtitleForced = stream?.isForced ?? false
    guard let stream else {
      copy.subtitleDisabled = true
      copy.subtitleOrdinal = nil
      copy.subtitleExternalID = nil
      copy.subtitleLanguage = nil
      copy.subtitleDisplayTitle = "关闭字幕"
      return copy
    }
    copy.subtitleDisabled = false
    copy.subtitleLanguage = stream.language
    copy.subtitleDisplayTitle = stream.resolvedLabel
    if let extID = stream.subtitleId, !extID.isEmpty {
      copy.subtitleExternalID = extID
      copy.subtitleOrdinal = nil
    } else {
      let embedded = (source?.subtitleStreams ?? []).filter {
        !$0.isExternal && $0.subtitleId == nil
      }
      copy.subtitleExternalID = nil
      copy.subtitleOrdinal = embedded.firstIndex(where: { $0.id == stream.id })
    }
    return copy
  }

  /// 构造选择特定音轨后的新选择状态。
  public func selectingAudio(
    _ stream: MediaServerStreamDTO,
    in source: MediaServerSourceDTO?
  ) -> MediaPlaybackTrackSelection {
    var copy = self
    copy.manualAudio = true
    let audios = source?.audioStreams ?? []
    copy.audioOrdinal = audios.firstIndex(where: { $0.id == stream.id })
    copy.audioLanguage = stream.language
    copy.audioDisplayTitle = stream.resolvedLabel
    return copy
  }
}

/// 媒体服务器详情页播前版本/音轨/字幕选择状态：
/// 按条目 `itemID` 独立缓存媒体源列表与已选轨道，既支持电影/单集自带 `mediaSources`，
/// 也支持剧集/分季容器页预加载分集多版本，确保绝不会将条目 A 的 `media_source_id` 串传给条目 B。
public struct MediaServerPrePlaySelectionState: Equatable, Sendable {
  public var preferCompatibleSDR = false
  public private(set) var ownItemID: String?
  public private(set) var ownSources: [MediaServerSourceDTO] = []
  public private(set) var previewedEpisodeID: String?
  public private(set) var episodeSourcesByID: [String: [MediaServerSourceDTO]] = [:]
  public private(set) var selectionsByItemID: [String: MediaPlaybackTrackSelection] = [:]
  /// 记录用户在当前详情页明确确认过版本的条目 ID，避免多版本分集重复弹窗打扰。
  public private(set) var userConfirmedVersionItemIDs: Set<String> = []

  /// 初始化空的详情页选版状态。
  public init() {}

  /// 当前播前选择器卡归属的条目 ID（条目自带媒体源时为条目自身，否则为当前预览分集）。
  public var activeOwnerItemID: String? {
    if !ownSources.isEmpty { return ownItemID }
    return previewedEpisodeID
  }

  /// 当前播前选择器卡可展示的媒体源列表。
  public var activeSources: [MediaServerSourceDTO] {
    if !ownSources.isEmpty { return ownSources }
    guard let previewedEpisodeID else { return [] }
    return episodeSourcesByID[previewedEpisodeID] ?? []
  }

  /// 当前播前选择器卡选中的媒体源。
  public var activeSource: MediaServerSourceDTO? {
    guard let ownerID = activeOwnerItemID else { return nil }
    return resolvedSource(for: ownerID)
  }

  /// 当前播前选择器卡对应的轨道选择快照。
  public var activeTrackSelection: MediaPlaybackTrackSelection {
    guard let ownerID = activeOwnerItemID,
      let selection = selectionsByItemID[ownerID]
    else {
      return MediaPlaybackTrackSelection()
    }
    return selection
  }

  /// 返回指定条目已缓存的媒体源列表。
  public func cachedSources(for itemID: String) -> [MediaServerSourceDTO]? {
    if !ownSources.isEmpty, itemID == ownItemID {
      return ownSources
    }
    return episodeSourcesByID[itemID]
  }

  /// 应用主详情页加载结果；若已有同条目有效版本选择则保留，否则按偏好初始化默认轨。
  public mutating func applyDetail(
    itemID: String,
    mediaSources: [MediaServerSourceDTO],
    preferChineseSub: Bool
  ) {
    ownItemID = itemID
    ownSources = mediaSources
    if !mediaSources.isEmpty {
      reconcileSelection(
        for: itemID, sources: mediaSources, preferChineseSub: preferChineseSub)
    }
  }

  /// 切换当前活跃预览分集（例如切换季或定位新分集），不清除其他分集已缓存的版本选择。
  public mutating func setPreviewedEpisodeID(_ episodeID: String?) {
    previewedEpisodeID = episodeID
  }

  /// 写入指定分集的完整媒体源列表并按需激活为当前预览分集；保留仍然有效的已选版本，不无故回落首版。
  public mutating func applyEpisodeSources(
    _ sources: [MediaServerSourceDTO],
    for episodeID: String,
    activate: Bool = true,
    preferChineseSub: Bool
  ) {
    episodeSourcesByID[episodeID] = sources
    if activate {
      previewedEpisodeID = episodeID
    }
    if !sources.isEmpty {
      reconcileSelection(
        for: episodeID, sources: sources, preferChineseSub: preferChineseSub)
    } else {
      selectionsByItemID.removeValue(forKey: episodeID)
    }
  }

  /// 为指定条目（默认当前活跃条目）切换版本，并基于新媒体源重算音轨与字幕默认选择。
  @discardableResult
  public mutating func selectSource(
    id sourceID: String,
    for targetItemID: String? = nil,
    preferChineseSub: Bool
  ) -> MediaPlaybackTrackSelection? {
    guard let ownerID = targetItemID ?? activeOwnerItemID,
      let sources = cachedSources(for: ownerID),
      let candidate = sources.first(where: { $0.id == sourceID })
    else { return nil }
    let updated = MediaPlaybackTrackSelection.defaultSelection(
      for: candidate, preferChineseSub: preferChineseSub)
    selectionsByItemID[ownerID] = updated
    userConfirmedVersionItemIDs.insert(ownerID)
    return updated
  }

  /// 为当前活跃条目切换音轨。
  public mutating func selectAudio(_ stream: MediaServerStreamDTO) {
    guard let ownerID = activeOwnerItemID,
      let source = resolvedSource(for: ownerID)
    else { return }
    var current =
      selectionsByItemID[ownerID]
      ?? MediaPlaybackTrackSelection.defaultSelection(for: source)
    current.mediaSourceID = source.id
    selectionsByItemID[ownerID] = current.selectingAudio(stream, in: source)
  }

  /// 为当前活跃条目切换字幕（传入 nil 表示关闭字幕）。
  public mutating func selectSubtitle(_ stream: MediaServerStreamDTO?) {
    guard let ownerID = activeOwnerItemID,
      let source = resolvedSource(for: ownerID)
    else { return }
    var current =
      selectionsByItemID[ownerID]
      ?? MediaPlaybackTrackSelection.defaultSelection(for: source)
    current.mediaSourceID = source.id
    selectionsByItemID[ownerID] = current.selectingSubtitle(stream, in: source)
  }

  /// 判断点击某分集起播前是否应弹出多版本选择器：仅当该集存在多个版本，且既不是当前播前卡已展示条目、用户也未曾为该集确认过版本时触发。
  public func shouldPromptVersionPicker(
    for episodeID: String,
    wasAlreadyActivePreview: Bool
  ) -> Bool {
    guard let sources = cachedSources(for: episodeID), sources.count > 1 else {
      return false
    }
    if wasAlreadyActivePreview || userConfirmedVersionItemIDs.contains(episodeID) {
      return false
    }
    return true
  }

  /// 解析指定起播条目的有效播前轨道选择；若条目暂无已缓存媒体源则返回 nil，避免误传其他条目的 `media_source_id`。
  public func resolvedTrackSelection(
    for targetItemID: String,
    preferChineseSub: Bool
  ) -> MediaPlaybackTrackSelection? {
    guard let sources = cachedSources(for: targetItemID), !sources.isEmpty else {
      return nil
    }
    if var existing = selectionsByItemID[targetItemID],
      let sid = existing.mediaSourceID,
      let source = sources.first(where: { $0.id == sid })
    {
      existing.edition = PlaybackEdition(itemID: targetItemID, server: nil, source: source)
      return existing
    }
    return MediaPlaybackTrackSelection.defaultSelection(
      for: sources.first, preferChineseSub: preferChineseSub)
  }

  /// 每个条目只允许选择属于该条目的媒体源。
  private func resolvedSource(for itemID: String) -> MediaServerSourceDTO? {
    guard let sources = cachedSources(for: itemID), !sources.isEmpty else {
      return nil
    }
    if let selectedID = selectionsByItemID[itemID]?.mediaSourceID,
      let matched = sources.first(where: { $0.id == selectedID })
    {
      return matched
    }
    return sources.first
  }

  /// 第一次进入采用兼容性偏好，已有明确选择时保留。
  private mutating func reconcileSelection(
    for itemID: String,
    sources: [MediaServerSourceDTO],
    preferChineseSub: Bool
  ) {
    guard let first = sources.first else {
      selectionsByItemID.removeValue(forKey: itemID)
      return
    }
    if let existing = selectionsByItemID[itemID],
      let selectedID = existing.mediaSourceID,
      sources.contains(where: { $0.id == selectedID })
    {
      return
    }
    let compatible = preferCompatibleSDR ? PlaybackEdition.compatibleSource(from: sources) : nil
    selectionsByItemID[itemID] = MediaPlaybackTrackSelection.defaultSelection(
      for: compatible ?? first, preferChineseSub: preferChineseSub)
  }
}

/// 媒体服务器模块内部统一导航目标（支持从发现、搜索、浏览与三层详情间任意下钻）。
public enum MediaServerNavigationTarget: Hashable, Sendable {
  case library(
    server: String,
    serverType: String?,
    libraryID: String?,
    libraryName: String,
    libraryType: String?,
    externalLink: String?,
    serverID: String?
  )
  case detail(
    server: String?,
    itemID: String,
    fallbackTitle: String?,
    fallbackItemType: String?,
    fallbackPoster: String?
  )
}

/// 媒体服务器分集队列解析器：用于「继续观看」等单集直播入口补全同季分集列表与当前索引。
public enum MediaServerEpisodeQueueResolver {
  /// 单集对应的同季分集查询参数；非单集或缺少剧集 ID 时返回 nil。
  public struct SeasonQuery: Equatable, Sendable {
    public let seriesID: String
    public let server: String?
    public let seasonID: String?
    public let seasonNumber: Int?
  }

  /// 从单集详情推导同季分集查询条件。
  public static func seasonQuery(
    for detail: MediaServerItemDetailDTO,
    fallbackServer: String?
  ) -> SeasonQuery? {
    guard detail.kind == .episode,
      let seriesID = detail.seriesId?.trimmingCharacters(in: .whitespacesAndNewlines),
      !seriesID.isEmpty
    else {
      return nil
    }
    let resolvedServer =
      detail.server?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
      ?? fallbackServer?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
    let resolvedSeasonID = detail.seasonId?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .nilIfBlank
    return SeasonQuery(
      seriesID: seriesID,
      server: resolvedServer,
      seasonID: resolvedSeasonID,
      seasonNumber: detail.seasonNumber
    )
  }

  /// 在同季分集列表中定位当前条目索引；列表不足两集或未命中当前条目时返回 nil。
  public static func matchedIndex(
    in episodes: [MediaServerBrowseItemDTO],
    itemIDs: [String]
  ) -> Int? {
    guard episodes.count > 1 else { return nil }
    let normalizedTargets = Set(
      itemIDs
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    )
    guard !normalizedTargets.isEmpty else { return nil }
    return episodes.firstIndex { ep in
      normalizedTargets.contains(ep.itemId.trimmingCharacters(in: .whitespacesAndNewlines))
    }
  }
}

extension String {
  fileprivate var nilIfBlank: String? {
    isEmpty ? nil : self
  }
}

/// 详情页播放按钮与元数据行共用的时间码、续播进度及精简规格格式化工具。
public enum CinemaPlaybackFormatting {
  /// 将毫秒播放断点格式化为固定等宽 `HH:MM:SS` 时间码（例如 `00:15:15`）。
  public static func formatTimecode(ms: Int) -> String {
    let totalSeconds = max(0, ms / 1000)
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    let seconds = totalSeconds % 60
    return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
  }

  /// 计算播放胶囊内嵌续播填充比例（`0...1`）；存在未看完断点时限制在 `0.08...0.95` 以保证胶囊左侧进度可见。
  public static func progressFraction(
    resumeMs: Int?,
    durationMs: Int?,
    playedPercentage: Double?,
    isPlayed: Bool
  ) -> Double {
    guard !isPlayed, let resumeMs, resumeMs > 0 else { return 0 }
    let raw: Double
    if let durationMs, durationMs > 0 {
      raw = Double(resumeMs) / Double(durationMs)
    } else if let playedPercentage, playedPercentage > 0 {
      raw = playedPercentage / 100.0
    } else {
      return 0.12
    }
    guard raw.isFinite, raw > 0 else { return 0 }
    return min(max(raw, 0.08), 0.95)
  }

  /// 将 `YYYY-MM-DD` 首播/上映日期格式化为 `YYYY年M月D日`，无法解析时回退年份或原文本。
  public static func formatPremiereDate(_ raw: String?, fallbackYear: String?) -> String? {
    if let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
      let datePart = String(trimmed.prefix(10))
      let components = datePart.split(separator: "-")
      if components.count == 3,
        let year = Int(components[0]),
        let month = Int(components[1]),
        let day = Int(components[2]),
        (1...12).contains(month),
        (1...31).contains(day)
      {
        return "\(year)年\(month)月\(day)日"
      }
    }
    if let year = fallbackYear?.trimmingCharacters(in: .whitespacesAndNewlines), !year.isEmpty {
      return year
    }
    return nil
  }

  /// 将视频轨道帧率文本规范化为简洁大写标识（如 `24.0` / `23.976` -> `24FPS`）。
  public static func formatFrameRate(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else { return nil }
    let upper = trimmed.uppercased()
    if upper.hasSuffix("FPS") { return upper }
    let numericText = upper.replacingOccurrences(of: " ", with: "")
    if let value = Double(numericText), value.isFinite, value > 0 {
      let rounded = Int(value.rounded())
      if rounded > 0 {
        return "\(rounded)FPS"
      }
    }
    return nil
  }

  /// 将视频动态范围规范化为简短规格标记（`SDR` / `HDR` / `HDR10` / `DV`）。
  public static func formatVideoRange(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else { return nil }
    let lower = trimmed.lowercased()
    if lower == "unknown" || lower == "none" { return nil }
    if lower.contains("dolby") || lower == "dovi" || lower == "dv" { return "DV" }
    return trimmed.uppercased()
  }

  /// 将字节数格式化为紧凑单行文件体积（如 `30.26G` 或 `845M`）。
  public static func formatCompactFileSize(_ bytes: Int64?) -> String? {
    guard let bytes, bytes > 0 else { return nil }
    let gb = Double(bytes) / 1_073_741_824.0
    if gb >= 1.0 {
      return String(format: "%.2fG", gb)
    }
    let mb = Double(bytes) / 1_048_576.0
    if mb >= 1.0 {
      return String(format: "%.0fM", mb)
    }
    return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
  }
}
