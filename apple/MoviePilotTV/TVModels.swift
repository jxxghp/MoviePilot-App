import Foundation
import MoviePilotCore

// MARK: - 连接与账号模型

/// TV 端保存的单个 MoviePilot 实例与账号档案，令牌仅保存于 Keychain。
struct TVSavedAccount: Codable, Identifiable, Equatable, Sendable {
  let id: UUID
  let serverURL: String
  let serverName: String
  let userID: Int
  let username: String
  let avatarURL: String?
  let isSuperUser: Bool
  let lastUsedAt: Date

  var displayName: String {
    username.isEmpty ? "MoviePilot 用户" : username
  }

  var initials: String {
    String(displayName.prefix(1)).uppercased()
  }
}

/// 局域网发现的候选 MoviePilot 实例。
struct TVDiscoveredInstance: Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  let url: String
  let latencyMs: Int?
}

/// 手机扫码配对提交的凭据载荷（仅在内存中瞬时传递，绝不写入源码或日志）。
struct TVPairingSubmission: Sendable {
  let serverURL: String
  let username: String?
  let password: String?
  let accessToken: String?
  var cfAccessToken: String? = nil
}

// MARK: - 媒体服务器与浏览 DTO

struct TVFlexibleString: Decodable, Sendable, Hashable {
  let value: String

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let str = try? container.decode(String.self) {
      value = str
    } else if let intVal = try? container.decode(Int64.self) {
      value = String(intVal)
    } else if let doubleVal = try? container.decode(Double.self) {
      value =
        doubleVal.truncatingRemainder(dividingBy: 1) == 0
        ? String(Int64(doubleVal))
        : String(doubleVal)
    } else {
      value = ""
    }
  }
}

struct TVMediaServerClient: Decodable, Identifiable, Hashable, Sendable {
  let name: String
  let type: String?

  var id: String { name }
}

struct TVMediaLibrary: Decodable, Identifiable, Hashable, Sendable {
  let idValue: TVFlexibleString?
  let itemIDValue: TVFlexibleString?
  let name: String?
  let type: String?
  let itemCount: Int?
  let image: String?
  let server: String?
  let serverType: String?

  enum CodingKeys: String, CodingKey {
    case name, type, image, server
    case idValue = "id"
    case itemIDValue = "item_id"
    case itemCount = "item_count"
    case serverType = "server_type"
  }

  var libraryID: String {
    let primary = itemIDValue?.value ?? ""
    if !primary.isEmpty { return primary }
    return idValue?.value ?? ""
  }

  var displayName: String {
    let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return n.isEmpty ? "媒体库" : n
  }

  var id: String { "\(server ?? ""):\(libraryID):\(displayName)" }
}

/// 电视端展示卡片，发现身份与服务器条目身份分别用于订阅和播放。
struct TVMediaCard: Identifiable, Hashable, Sendable {
  /// 导航目的地必须保留条目的来源服务。
  enum Source: Hashable, Sendable {
    case mediaServer(server: String?, itemID: String)
    case discover(mediaSource: String, mediaID: String, mediaType: String)
  }

  let id: String
  let title: String
  let subtitle: String?
  let overview: String?
  let year: String?
  let rating: Double?
  let posterURL: String?
  let backdropURL: String?
  let itemType: String?
  let progressPercent: Double?
  let isPlayed: Bool
  let isFavorite: Bool
  let isInLibrary: Bool
  let source: Source
  let tmdbID: Int?
  let seasonNumber: Int?
  let episodeNumber: Int?
  let seriesName: String?

  var isDirectlyPlayable: Bool {
    guard case .mediaServer = source else { return false }
    if MediaServerItemKind(rawItemType: itemType).isDirectlyPlayable {
      return true
    }
    let localized = (itemType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return localized == "电影" || localized == "单集" || localized == "视频"
  }

  var isMusic: Bool {
    let raw = (itemType ?? "").lowercased()
    return raw.contains("music") || raw.contains("audio") || raw == "音乐"
  }
}

/// 最近入库、继续观看和收藏共用的轻量条目。
struct TVMediaServerHomeItemDTO: Decodable, Sendable {
  let itemID: TVFlexibleString?
  let idScalar: TVFlexibleString?
  let title: String?
  let subtitle: String?
  let type: String?
  let itemType: String?
  let image: String?
  let poster: String?
  let backdrop: String?
  let thumb: String?
  let server: String?
  let serverType: String?
  let year: TVFlexibleString?
  let vote: Double?
  let percent: Double?
  let played: Bool?
  let isFavorite: Bool?
  let favorite: Bool?
  let tmdbID: TVFlexibleString?
  let overview: String?

  enum CodingKeys: String, CodingKey {
    case title, subtitle, type, image, poster, backdrop, thumb, server, year, vote, percent, played,
      overview
    case itemID = "item_id"
    case idScalar = "id"
    case itemType = "item_type"
    case serverType = "server_type"
    case isFavorite = "is_favorite"
    case favorite
    case tmdbID = "tmdbid"
  }

  /// 判断条目是否属于音乐或音频内容（继续观看栏目仅展示影视条目）。
  var isMusicItem: Bool {
    let musicTypes: Set<String> = [
      "音乐", "音频", "music", "audio", "musicalbum", "musicartist", "track",
    ]
    let candidates = [type, itemType].compactMap {
      $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    if candidates.contains(where: { musicTypes.contains($0) }) {
      return true
    }
    return serverType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "navidrome"
  }

  /// 优先使用标准收藏字段和响应中的来源，兼容旧响应。
  func toCard(fallbackServer: String?) -> TVMediaCard {
    let resolvedID =
      (itemID?.value.isEmpty == false ? itemID?.value : idScalar?.value) ?? UUID().uuidString
    let resolvedServer = (server?.isEmpty == false) ? server : fallbackServer
    return TVMediaCard(
      id: "ms:\(resolvedServer ?? ""):\(resolvedID)",
      title: title?.isEmpty == false ? title! : "未命名作品",
      subtitle: subtitle,
      overview: overview,
      year: year?.value,
      rating: vote,
      posterURL: poster ?? image ?? thumb,
      backdropURL: backdrop ?? thumb ?? image ?? poster,
      itemType: TVFormatters.mediaTypeLabel(type ?? itemType),
      progressPercent: percent,
      isPlayed: played ?? false,
      isFavorite: favorite ?? isFavorite ?? false,
      isInLibrary: true,
      source: .mediaServer(server: resolvedServer, itemID: resolvedID),
      tmdbID: tmdbID.flatMap { Int($0.value) },
      seasonNumber: nil,
      episodeNumber: nil,
      seriesName: nil
    )
  }
}

/// 媒体库分页元数据，原始服务端偏移不受卡片去重影响。
struct TVMediaServerBrowsePayloadDTO: Decodable, Sendable {
  let items: [MediaServerBrowseItemDTO]
  let totalCount: Int?
  let total: Int?
  let nextStartIndex: Int?
  let hasMore: Bool?

  /// 旧后端使用响应的原始条数推进，服务端游标优先，并拒绝没有前进的游标。
  func nextOffset(after start: Int) -> Int? {
    let next = nextStartIndex ?? (start + items.count)
    let total = totalCount ?? total ?? items.count
    return (hasMore ?? (next < total)) && next > start ? next : nil
  }

  enum CodingKeys: String, CodingKey {
    case items, total
    case totalCount = "total_count"
    case nextStartIndex = "next_start_index"
    case hasMore = "has_more"
  }
}

// MARK: - 发现 / TMDB / 订阅 DTO

/// 发现和搜索共享的媒体标识，优先使用后端指定的原生来源。
struct TVDiscoverMediaDTO: Decodable, Sendable {
  let type: String?
  let title: String?
  let enTitle: String?
  let year: TVFlexibleString?
  let tmdbID: TVFlexibleString?
  let doubanID: TVFlexibleString?
  let mediaID: TVFlexibleString?
  let mediaSource: String?
  let source: String?
  let voteAverage: Double?
  let overview: String?
  let posterPath: String?
  let backdropPath: String?

  enum CodingKeys: String, CodingKey {
    case type, title, year, source, overview
    case enTitle = "en_title"
    case tmdbID = "tmdb_id"
    case doubanID = "douban_id"
    case mediaID = "media_id"
    case mediaSource = "media_source"
    case voteAverage = "vote_average"
    case posterPath = "poster_path"
    case backdropPath = "backdrop_path"
  }

  /// 旧接口未返回原生标识时再尝试 TMDB 或豆瓣字段。
  func toCard() -> TVMediaCard? {
    let rawTMDB = tmdbID?.value ?? ""
    let rawDouban = doubanID?.value ?? ""
    let resolvedSource: String
    let resolvedID: String
    if let origin = mediaSource ?? source, !origin.isEmpty, let id = mediaID?.value, !id.isEmpty {
      resolvedSource = origin
      resolvedID = id
    } else {
      resolvedSource = rawTMDB.isEmpty ? "douban" : "themoviedb"
      resolvedID = rawTMDB.isEmpty ? rawDouban : rawTMDB
    }
    guard !resolvedID.isEmpty else { return nil }
    let mType = (type?.isEmpty == false) ? type! : "电影"
    return TVMediaCard(
      id: "disc:\(resolvedSource):\(resolvedID)",
      title: title?.isEmpty == false ? title! : (enTitle ?? "未知作品"),
      subtitle: nil,
      overview: overview,
      year: year?.value,
      rating: voteAverage,
      posterURL: posterPath,
      backdropURL: backdropPath ?? posterPath,
      itemType: TVFormatters.mediaTypeLabel(mType),
      progressPercent: nil,
      isPlayed: false,
      isFavorite: false,
      isInLibrary: false,
      source: .discover(mediaSource: resolvedSource, mediaID: resolvedID, mediaType: mType),
      tmdbID: Int(rawTMDB),
      seasonNumber: nil,
      episodeNumber: nil,
      seriesName: nil
    )
  }
}

struct TVDiscoverDetailDTO: Decodable, Sendable {
  let type: String?
  let title: String?
  let year: TVFlexibleString?
  let tmdbID: Int?
  let doubanID: String?
  let source: String?
  let voteAverage: Double?
  let overview: String?
  let posterPath: String?
  let backdropPath: String?
  let runtime: Int?
  let genres: [TVGenreDTO]?
  let numberOfSeasons: Int?

  enum CodingKeys: String, CodingKey {
    case type, title, year, source, overview, runtime, genres
    case tmdbID = "tmdb_id"
    case doubanID = "douban_id"
    case voteAverage = "vote_average"
    case posterPath = "poster_path"
    case backdropPath = "backdrop_path"
    case numberOfSeasons = "number_of_seasons"
  }
}

struct TVGenreDTO: Decodable, Sendable, Hashable {
  let name: String?
}

struct TVSubscribeItem: Decodable, Identifiable, Hashable, Sendable {
  let id: Int
  let name: String
  let year: TVFlexibleString?
  let type: String?
  let season: Int?
  let tmdbID: Int?
  let doubanID: String?
  let mediaSource: String?
  let mediaID: TVFlexibleString?
  let poster: String?
  let backdrop: String?
  let state: String?
  let vote: Double?
  let overview: String?
  let totalEpisode: Int?
  let lackEpisode: Int?
  let nextAirDate: String?
  let date: String?
  let lastUpdate: String?

  enum CodingKeys: String, CodingKey {
    case id, name, year, type, season, poster, backdrop, state, vote, overview, date
    case tmdbID = "tmdbid"
    case doubanID = "doubanid"
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case totalEpisode = "total_episode"
    case lackEpisode = "lack_episode"
    case nextAirDate = "next_air_date"
    case lastUpdate = "last_update"
  }

  var completedEpisodes: Int {
    guard let total = totalEpisode, total > 0 else { return 0 }
    return max(0, total - (lackEpisode ?? 0))
  }

  var progressFraction: Double {
    guard let total = totalEpisode, total > 0 else { return 0 }
    return min(1.0, Double(completedEpisodes) / Double(total))
  }

  var isPaused: Bool {
    (state ?? "").uppercased() == "S"
  }

  var displayType: String {
    let raw = type ?? ""
    if raw.isEmpty { return "剧集" }
    return raw
  }
}

/// 订阅分页接口返回的各媒体类型计数。
struct TVSubscribeTypeCountsDTO: Decodable, Sendable, Equatable {
  let all: Int
  let movie: Int
  let tv: Int
  let music: Int

  init(all: Int = 0, movie: Int = 0, tv: Int = 0, music: Int = 0) {
    self.all = all
    self.movie = movie
    self.tv = tv
    self.music = music
  }
}

/// `GET /api/v1/subscribe/page` 服务端分页响应。
struct TVSubscribePagePayloadDTO: Decodable, Sendable {
  let items: [TVSubscribeItem]
  let total: Int
  let page: Int
  let count: Int
  let hasMore: Bool
  let typeCounts: TVSubscribeTypeCountsDTO

  enum CodingKeys: String, CodingKey {
    case items, total, page, count
    case hasMore = "has_more"
    case typeCounts = "type_counts"
  }

  init(
    items: [TVSubscribeItem],
    total: Int,
    page: Int,
    count: Int,
    hasMore: Bool,
    typeCounts: TVSubscribeTypeCountsDTO = TVSubscribeTypeCountsDTO()
  ) {
    self.items = items
    self.total = total
    self.page = page
    self.count = count
    self.hasMore = hasMore
    self.typeCounts = typeCounts
  }
}

extension TVSubscribeItem {

  var targetMediaCard: TVMediaCard? {
    let mSource =
      mediaSource ?? (tmdbID != nil ? "themoviedb" : (doubanID != nil ? "douban" : "themoviedb"))
    let mID =
      mediaID?.value.isEmpty == false
      ? mediaID!.value
      : (tmdbID.map(String.init) ?? doubanID ?? "")
    guard !mID.isEmpty else { return nil }
    return TVMediaCard(
      id: "sub:\(id):\(mSource):\(mID)",
      title: name,
      subtitle: season.map { "第 \($0) 季" },
      overview: overview,
      year: year?.value,
      rating: vote,
      posterURL: poster,
      backdropURL: backdrop ?? poster,
      itemType: displayType,
      progressPercent: totalEpisode.flatMap { $0 > 0 ? progressFraction * 100 : nil },
      isPlayed: false,
      isFavorite: false,
      isInLibrary: false,
      source: .discover(mediaSource: mSource, mediaID: mID, mediaType: displayType),
      tmdbID: tmdbID,
      seasonNumber: season,
      episodeNumber: nil,
      seriesName: name
    )
  }
}

struct TVCalendarPagePayload: Decodable, Sendable {
  let items: [TVCalendarEntry]
  let total: Int?
}

struct TVCalendarEntry: Decodable, Identifiable, Sendable {
  struct EpisodeSummary: Decodable, Sendable {
    let episodeNumber: Int?
    let name: String?

    enum CodingKeys: String, CodingKey {
      case episodeNumber = "episode_number"
      case name
    }
  }

  struct SubscribeSummary: Decodable, Sendable {
    let id: Int?
    let name: String?
    let type: String?
    let season: Int?
    let poster: String?
    let mediaSource: String?
    let mediaID: TVFlexibleString?
    let tmdbID: Int?
    let doubanID: String?
    let totalEpisode: Int?
    let completedEpisode: Int?

    enum CodingKeys: String, CodingKey {
      case id, name, type, season, poster
      case tmdbID = "tmdbid"
      case doubanID = "doubanid"
      case mediaSource = "media_source"
      case mediaID = "media_id"
      case totalEpisode = "total_episode"
      case completedEpisode = "completed_episode"
    }
  }

  let date: String
  let subscribe: SubscribeSummary?
  let episode: EpisodeSummary?

  var id: String {
    "\(date):\(subscribe?.id ?? 0):\(episode?.episodeNumber ?? 0):\(subscribe?.name ?? "")"
  }
}

/// 当前登录成员的入库命中和订阅状态，旧版响应可能没有配对的条目来源。
struct TVMediaStatusDTO: Decodable, Sendable {
  let server: String?
  let itemID: TVFlexibleString?
  let subscribed: Bool?
  let subscribeID: Int?
  let exists: Bool?

  enum CodingKeys: String, CodingKey {
    case subscribed, exists, server
    case itemID = "item_id"
    case subscribeID = "subscribe_id"
  }

  /// 使用已验证的服务器和编号打开媒体库详情，不从发现编号或标题猜测播放目标。
  func libraryCard(for card: TVMediaCard) -> TVMediaCard? {
    guard case .discover = card.source,
      let server, !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      let id = itemID?.value, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return TVMediaCard(
      id: "ms:\(server):\(id)", title: card.title, subtitle: card.subtitle, overview: card.overview,
      year: card.year, rating: card.rating, posterURL: card.posterURL,
      backdropURL: card.backdropURL,
      itemType: card.itemType, progressPercent: nil, isPlayed: false, isFavorite: false,
      isInLibrary: true, source: .mediaServer(server: server, itemID: id), tmdbID: card.tmdbID,
      seasonNumber: nil, episodeNumber: nil, seriesName: nil)
  }
}

// MARK: - 音乐与歌词模型

struct TVMusicAlbumCard: Identifiable, Hashable, Sendable {
  let id: String
  let title: String
  let artist: String
  let year: String?
  let coverURL: String?
  let mediaSource: String
  let mediaID: String
  let serverName: String?
  let isMediaServerItem: Bool
}

struct TVMusicTrack: Identifiable, Hashable, Sendable {
  let id: String
  let title: String
  let artist: String
  let album: String
  let coverURL: String?
  let durationSec: Int?
  let streamServer: String?
  let isPlayable: Bool
}

struct TVLyricLine: Identifiable, Equatable, Sendable {
  let id: Int
  let timeSec: Double
  let text: String
}

/// 标准 LRC 歌词时间戳解析器（兼容 `[mm:ss.xx]` 与 `[mm:ss]`，自动排序并过滤元数据行）。
enum TVLyricsParser {
  static func parse(_ raw: String) -> [TVLyricLine] {
    guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
    let pattern = #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    var parsed: [(Double, String)] = []

    for line in raw.components(separatedBy: .newlines) {
      let nsLine = line as NSString
      let matches = regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
      guard !matches.isEmpty else { continue }
      let lastEnd = matches.last!.range.location + matches.last!.range.length
      let text = nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { continue }

      for m in matches {
        let minVal = Double(nsLine.substring(with: m.range(at: 1))) ?? 0
        let secVal = Double(nsLine.substring(with: m.range(at: 2))) ?? 0
        var frac = 0.0
        if m.range(at: 3).location != NSNotFound {
          let fracStr = nsLine.substring(with: m.range(at: 3))
          if let f = Double(fracStr) {
            frac = f / pow(10.0, Double(fracStr.count))
          }
        }
        parsed.append((minVal * 60 + secVal + frac, text))
      }
    }

    parsed.sort { $0.0 < $1.0 }
    return parsed.enumerated().map { idx, entry in
      TVLyricLine(id: idx, timeSec: entry.0, text: entry.1)
    }
  }

  static func activeIndex(in lines: [TVLyricLine], at seconds: Double) -> Int? {
    guard !lines.isEmpty else { return nil }
    var result: Int?
    for (idx, line) in lines.enumerated() {
      if line.timeSec <= seconds + 0.15 {
        result = idx
      } else {
        break
      }
    }
    return result
  }
}

// MARK: - 播放会话模型

struct TVPlaybackChapter: Codable, Hashable, Sendable {
  let startMs: Int
  let title: String?
  let imageUrl: String?
  /// V3 的拖动采样标记，兼容旧版省略或返回空值。
  var previewOnly: Bool?

  enum CodingKeys: String, CodingKey {
    case title
    case previewOnly = "preview_only"
    case startMs = "start_ms"
    case imageUrl = "image_url"
  }
}

/// 将后端的下划线字段映射到手机端共用的播放路由结构。
private struct TVPlaybackRouteDTO: Decodable, Sendable {
  let kind: PlaybackRouteKind
  let url: String
  let probeURL: String?
  let headers: [String: String]?
  let priority: Int?
  let requiresSameOriginAuth: Bool?

  /// 同时接受当前后端及旧版客户端夹具中的字段。
  private enum CodingKeys: String, CodingKey {
    case kind, url, headers, priority
    case probeURL = "probe_url"
    case oldProbeURL = "probeUrl"
    case requiresSameOriginAuth = "requires_same_origin_auth"
    case oldRequiresSameOriginAuth = "requiresSameOriginAuth"
  }

  /// 不改写后端路由地址和鉴权头，只归一化字段命名。
  init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    kind = try fields.decode(PlaybackRouteKind.self, forKey: .kind)
    url = try fields.decode(String.self, forKey: .url)
    probeURL =
      try fields.decodeIfPresent(String.self, forKey: .probeURL)
      ?? fields.decodeIfPresent(String.self, forKey: .oldProbeURL)
    headers = try fields.decodeIfPresent([String: String].self, forKey: .headers)
    priority = try fields.decodeIfPresent(Int.self, forKey: .priority)
    requiresSameOriginAuth =
      try fields.decodeIfPresent(Bool.self, forKey: .requiresSameOriginAuth)
      ?? fields.decodeIfPresent(Bool.self, forKey: .oldRequiresSameOriginAuth)
  }

  /// 为 TV 的视频和音乐播放器生成统一候选对象。
  var candidate: PlaybackRouteCandidate {
    PlaybackRouteCandidate(
      kind: kind, url: url, probeUrl: probeURL, headers: headers ?? [:],
      priority: priority ?? 100, requiresSameOriginAuth: requiresSameOriginAuth ?? false)
  }
}

/// 媒体服务器清单，兼容旧版以 ticks 表示的位置。
struct TVStreamInfoDTO: Decodable, Sendable {
  let itemID: String?
  let server: String?
  let serverType: String?
  let title: String?
  let contentURL: String?
  let strmURL: String?
  let lyricsURL: String?
  let playSessionID: String?
  var playbackLease: LocalPlaybackLease?
  let mediaSourceID: String?
  let progressSyncMode: String?
  let resumePositionMs: Int?
  let positionTicks: Int64?

  /// 使用清单的实时断点，旧服务缺少断点时回退到详情卡片。明确的零表示已清除断点。
  func resumeSeconds(fallbackMs: Int = 0) -> Double {
    if let resumePositionMs { return Double(max(0, resumePositionMs)) / 1000 }
    if let positionTicks { return Double(max(0, positionTicks)) / 10_000_000 }
    return Double(max(0, fallbackMs)) / 1000
  }

  let durationMs: Int?
  private let wirePlaybackRoutes: [TVPlaybackRouteDTO]?
  var playbackRoutes: [PlaybackRouteCandidate]? { wirePlaybackRoutes?.map(\.candidate) }
  let chapters: [TVPlaybackChapter]?
  let subtitles: [TVSubtitleOptionDTO]?
  let danmakuEnabled: Bool?
  let seriesName: String?
  let seasonNumber: Int?
  let episodeNumber: Int?
  let year: Int?
  let tmdbID: String?
  let fileName: String?

  /// 只把真实章节交给遥控器、章节栏和片头片尾识别，空列表允许播放器接管。
  var navigationChapters: [TVPlaybackChapter] {
    (chapters ?? []).filter {
      $0.startMs >= 0
        && !PlaybackChapterPolicy.isPreview(
          serverType: serverType, startMs: $0.startMs, title: $0.title, previewOnly: $0.previewOnly)
    }.sorted { $0.startMs < $1.startMs }
  }

  /// 本地取帧失败时，只向已登录实例的章节图接口请求当前拖动位置的预览。
  func previewImageURL(at positionMs: Int, address: ServerAddress) -> URL? {
    guard serverType == "local",
      let point = chapters?.filter({ $0.startMs >= 0 && $0.startMs <= positionMs })
        .max(by: { $0.startMs < $1.startMs }),
      let raw = point.imageUrl,
      let candidate = URL(string: raw, relativeTo: address.url)?.absoluteURL,
      candidate.user == nil, candidate.password == nil, candidate.fragment == nil
    else { return nil }
    let url = address.rebasingInstanceAPIURL(candidate)
    guard address.contains(url),
      url.path == address.url.appendingPathComponent("api/v1/mediaserver/chapter-image").path
    else { return nil }
    return url
  }

  enum CodingKeys: String, CodingKey {
    case server, title, chapters, subtitles, year
    case itemID = "item_id"
    case serverType = "server_type"
    case contentURL = "content_url"
    case strmURL = "strm_url"
    case lyricsURL = "lyrics_url"
    case playSessionID = "play_session_id"
    case playbackLease = "playback_lease"
    case mediaSourceID = "media_source_id"
    case progressSyncMode = "progress_sync_mode"
    case resumePositionMs = "resume_position_ms"
    case positionTicks = "position_ticks"
    case durationMs = "duration_ms"
    case wirePlaybackRoutes = "playback_routes"
    case danmakuEnabled = "danmaku_enabled"
    case seriesName = "series_name"
    case seasonNumber = "season_number"
    case episodeNumber = "episode_number"
    case tmdbID = "tmdb_id"
    case fileName = "file_name"
  }
}

/// 将 TV 播放器生命周期事件映射为 `/mediaserver/progress` 接口接受的状态与媒体服务器事件名。
enum TVPlaybackProgressState {
  /// 返回后端进度接口要求的播放状态。
  static func state(for event: String) -> String {
    switch event {
    case "started": return "started"
    case "paused": return "paused"
    case "stopped": return "stopped"
    default: return "playing"
    }
  }

  /// 返回 Emby/Jellyfin 会话更新使用的标准事件名。
  static func eventName(for event: String) -> String {
    switch event {
    case "started": return "Start"
    case "paused": return "Pause"
    case "stopped": return "Stop"
    case "resumed": return "Unpause"
    default: return "TimeUpdate"
    }
  }
}

/// 兼容媒体服务器的字幕标识及旧版字段。
struct TVSubtitleOptionDTO: Decodable, Identifiable, Sendable {
  let id: String
  let label: String?
  let language: String?
  let url: String?

  /// 同时支持当前媒体服务器接口和旧版字幕选项。
  private enum CodingKeys: String, CodingKey {
    case id, label, title, language, url
    case subtitleID = "subtitle_id"
  }

  /// 单条字幕元数据不全时不影响主视频清单解码。
  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    url = try values.decodeIfPresent(String.self, forKey: .url)
    id =
      try values.decodeIfPresent(String.self, forKey: .subtitleID)
      ?? values.decodeIfPresent(String.self, forKey: .id) ?? url ?? ""
    label =
      try values.decodeIfPresent(String.self, forKey: .title)
      ?? values.decodeIfPresent(String.self, forKey: .label)
    language = try values.decodeIfPresent(String.self, forKey: .language)
  }
}

/// 保存本次播放请求、跨集的画质选择与分卷媒体源标识。
struct TVPlaybackRequest: Identifiable, Sendable {
  let id: UUID
  let itemID: String
  let server: String?
  let title: String
  let subtitle: String?
  let artworkURL: String?
  let queue: [TVPlaybackQueueItem]
  let currentIndex: Int
  let startPositionMs: Int
  var startFromBeginning: Bool = false
  var edition: PlaybackEdition? = nil
  var mediaSourceID: String? = nil

  /// 构造新的播放请求（支持在展开分卷队列时复用既有请求 ID，避免影响异步弹幕归属校验）。
  init(
    id: UUID = UUID(),
    itemID: String,
    server: String?,
    title: String,
    subtitle: String?,
    artworkURL: String?,
    queue: [TVPlaybackQueueItem],
    currentIndex: Int,
    startPositionMs: Int,
    startFromBeginning: Bool = false,
    edition: PlaybackEdition? = nil,
    mediaSourceID: String? = nil
  ) {
    self.id = id
    self.itemID = itemID
    self.server = server
    self.title = title
    self.subtitle = subtitle
    self.artworkURL = artworkURL
    self.queue = queue
    self.currentIndex = currentIndex
    self.startPositionMs = startPositionMs
    self.startFromBeginning = startFromBeginning
    self.edition = edition
    self.mediaSourceID = mediaSourceID
  }
}

/// 续播时间属于单个条目，换集或切换分卷时保留各自独立的媒体源与断点。
struct TVPlaybackQueueItem: Identifiable, Hashable, Sendable {
  let id: String
  let itemID: String
  let server: String?
  let title: String
  let subtitle: String?
  let artworkURL: String?
  var startPositionMs: Int = 0
  var mediaSourceID: String? = nil
  var partGroupID: String? = nil
  var durationMs: Int? = nil

  /// 展开分卷作品的顺序播放队列；旧版后端或单段文件返回空数组以保持单文件播放行为。
  static func multipartQueue(
    from detail: MediaServerItemDetailDTO,
    title: String,
    fallbackServer: String?,
    artworkURL: String?
  ) -> [TVPlaybackQueueItem] {
    let parts = MediaServerMultipart.playableParts(detail.parts)
    guard !parts.isEmpty else { return [] }
    let resolvedServer = detail.server ?? fallbackServer
    return parts.enumerated().map { offset, part in
      let cleanName = part.name?.trimmingCharacters(in: .whitespacesAndNewlines)
      let label: String
      if let cleanName, !cleanName.isEmpty {
        label = "第 \(offset + 1) 段 · \(cleanName)"
      } else {
        label = "第 \(offset + 1) 段"
      }
      return TVPlaybackQueueItem(
        id: "\(detail.id):part:\(part.itemId)",
        itemID: part.itemId,
        server: resolvedServer,
        title: title,
        subtitle: label,
        artworkURL: artworkURL,
        startPositionMs: offset == 0 ? (detail.resumePositionMs ?? 0) : 0,
        mediaSourceID: part.mediaSourceId,
        partGroupID: detail.id,
        durationMs: part.durationMs
      )
    }
  }
}

/// 音乐专辑曲目转音乐播放器队列的纯转换工具（便于详情页与单测复用）。
enum TVMusicTrackMapper {
  /// 将媒体服务器专辑下属的 `Audio` 条目映射为可播放的 `TVMusicTrack` 队列。
  static func mapAlbumTracks(
    _ items: [MediaServerBrowseItemDTO],
    albumTitle: String,
    fallbackArtist: String,
    fallbackCoverURL: String?,
    fallbackServer: String?
  ) -> [TVMusicTrack] {
    items.map { item in
      TVMusicTrack(
        id: item.itemId,
        title: item.title,
        artist: item.resolvedArtist ?? fallbackArtist,
        album: item.album ?? albumTitle,
        coverURL: item.poster ?? item.thumb ?? fallbackCoverURL,
        durationSec: item.durationMs.map { $0 / 1000 },
        streamServer: item.server ?? fallbackServer,
        isPlayable: true
      )
    }
  }
}

// MARK: - Top Shelf 共享快照模型

struct TVTopShelfItemSnapshot: Codable, Identifiable, Sendable {
  let id: String
  let title: String
  let subtitle: String?
  let imageURL: String?
  let server: String?
  let itemID: String
  let progressPercent: Double?
}

struct TVTopShelfSnapshot: Codable, Sendable {
  let updatedAt: Date
  let continueWatching: [TVTopShelfItemSnapshot]
  let latest: [TVTopShelfItemSnapshot]
}
