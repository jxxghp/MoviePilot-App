import Foundation
import MoviePilotAPI
import MoviePilotCore

/// Apple TV 端统一数据访问层：封装媒体库、探索、订阅、日历、收藏、音乐、弹幕与播放会话接口。
@MainActor
final class TVMediaAPI {
  private let address: ServerAddress
  private let accessToken: String
  private let session: URLSession
  private let accountID: Int

  /// 固定请求的实例与用户身份。
  init(address: ServerAddress, accessToken: String, accountID: Int = 0) {
    self.accountID = accountID
    self.address = address
    self.accessToken = accessToken
    self.session = TVNetworkSession.shared
  }

  /// 只使用已经登录的电视账号。
  static func current() -> TVMediaAPI? {
    guard let addr = TVSessionManager.shared.activeServerAddress,
      let token = TVSessionManager.shared.activeToken, !token.isEmpty
    else { return nil }
    return TVMediaAPI(
      address: addr, accessToken: token,
      accountID: TVSessionManager.shared.activeAccount?.userID ?? 0)
  }

  /// 仅以获取清单时的身份提交，不在换成员后重新取全局令牌。
  var localProgress: LocalPlaybackOutbox? {
    guard !accessToken.isEmpty, let url = try? buildURL(["mediaserver", "progress"]) else {
      return nil
    }
    var request = URLRequest(url: url)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    return LocalPlaybackOutbox(
      address: address, accountID: accountID, request: request, session: session)
  }

  /// 启动、切换成员或网络恢复后补报当前账号的待确认进度。
  static func restoreLocalProgress() async {
    _ = PlaybackRouteResolver.shared
    if await current()?.localProgress?.flush() == true {
      NotificationCenter.default.post(name: .moviePilotPlaybackDidStop, object: nil)
    }
  }

  /// 在播放器关闭前同步暂存进度，异步保留原会话和序号提交。
  func reportLocalProgress(
    event: String, itemID: String, sessionID: String?, sourceID: String?,
    positionMs: Int, durationMs: Int, seq: Int
  ) {
    guard let queue = localProgress, let sequence = UInt64(exactly: seq),
      queue.stage(
        itemID: itemID, sourceID: sourceID, sessionID: sessionID, seq: sequence,
        positionMs: Int64(positionMs), durationMs: Int64(durationMs),
        state: TVPlaybackProgressState.state(for: event))
    else { return }
    Task {
      if await queue.flush(itemID: itemID), event == "stopped" {
        NotificationCenter.default.post(name: .moviePilotPlaybackDidStop, object: nil)
      }
    }
  }

  /// 音轨和字幕偏好按登录实例、用户隔离，沿用现有 TLS 和 Cookie 策略。
  func makeTrackMemory() -> PlaybackTrackMemory? {
    guard let account = TVSessionManager.shared.activeAccount, account.userID > 0,
      let url = try? buildURL(["user", "config", PlaybackTrackPreference.key])
    else { return nil }
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    return PlaybackTrackMemory(
      scope: PlaybackQueueScope.storageKey(address: address, accountID: account.userID),
      request: request, session: session)
  }

  // MARK: - 通用同源请求与响应解包

  private struct ResponseEnvelope<T: Decodable>: Decodable {
    let success: Bool?
    let message: String?
    let data: T?
  }

  /// 独立编码查询参数中的加号，避免服务端将其还原为空格。
  func buildURL(_ pathSegments: [String], query: [URLQueryItem] = [], trailingSlash: Bool = false)
    throws -> URL
  {
    var url = address.url
    url.appendPathComponent("api/v1")
    for seg in pathSegments {
      url.appendPathComponent(seg, isDirectory: false)
    }
    if trailingSlash, !url.path.hasSuffix("/") {
      var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
      comps?.path += "/"
      if let u = comps?.url { url = u }
    }
    if !query.isEmpty, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
      comps.queryItems = query
      comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(
        of: "+", with: "%2B")
      if let u = comps.url { url = u }
    }
    return url
  }

  private func requestData(
    method: String = "GET",
    path: [String],
    query: [URLQueryItem] = [],
    body: Data? = nil,
    trailingSlash: Bool = false
  ) async throws -> Data {
    let url = try buildURL(path, query: query, trailingSlash: trailingSlash)
    var req = URLRequest(url: url)
    req.httpMethod = method
    req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    if let body {
      req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
      req.httpBody = body
    }
    let (data, response) = try await session.data(for: req)
    guard let http = response as? HTTPURLResponse else {
      throw URLError(.badServerResponse)
    }
    guard (200...299).contains(http.statusCode) else {
      throw NSError(
        domain: "MoviePilotTV.API",
        code: http.statusCode,
        userInfo: [NSLocalizedDescriptionKey: "请求失败（HTTP \(http.statusCode)）"]
      )
    }
    return data
  }

  private func requestDecoded<T: Decodable>(
    _ type: T.Type,
    method: String = "GET",
    path: [String],
    query: [URLQueryItem] = [],
    body: Data? = nil,
    trailingSlash: Bool = false
  ) async throws -> T {
    let data = try await requestData(
      method: method, path: path, query: query, body: body, trailingSlash: trailingSlash)
    let decoder = JSONDecoder()
    if let envelope = try? decoder.decode(ResponseEnvelope<T>.self, from: data),
      let inner = envelope.data
    {
      return inner
    }
    return try decoder.decode(T.self, from: data)
  }

  /// 将内部保留的本地媒体库名称映射为大屏友好展示名。
  static func displayServer(_ server: String) -> String {
    server == LocalPlaybackOutbox.server ? "本地" : server
  }

  /// 生成受当前实例代理/缓存保护的图片地址，供 `TVRemoteImage` 安全加载。
  static func imageURL(raw: String?, maxWidth: Int = 720) -> URL? {
    guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
      let address = TVSessionManager.shared.activeServerAddress
    else { return nil }
    // 本地媒体库及本实例相对 API 路径优先解析为同源地址，避免误拼到 TMDB 域名。
    if raw.hasPrefix("/api/"), !raw.contains("..") {
      guard let resolved = URL(string: raw, relativeTo: address.url)?.absoluteURL,
        let resolvedOrigin = WebOrigin(url: resolved), resolvedOrigin == address.origin
      else { return nil }
      return address.rebasingInstanceAPIURL(resolved)
    }
    // TMDB 相对路径自动补全
    let resolvedRaw: String
    if raw.hasPrefix("/") {
      resolvedRaw = "https://image.tmdb.org/t/p/w\(maxWidth > 900 ? "1280" : "500")\(raw)"
    } else {
      resolvedRaw = raw
    }
    guard let source = URL(string: resolvedRaw),
      let scheme = source.scheme?.lowercased(), ["http", "https"].contains(scheme),
      source.host != nil
    else { return nil }

    // 同源地址或 Emby/Jellyfin 局域网直连图片直接返回
    if let sourceOrigin = WebOrigin(url: source), sourceOrigin == address.origin {
      return source
    }
    if APIImageSettings.isMediaServerImageURL(source) {
      return source
    }
    let useProxy = !APIImageSettings.isDoubanImageURL(source)
    var comps = URLComponents(
      url: address.url.appendingPathComponent(
        useProxy ? "api/v1/system/img/1" : "api/v1/system/img/0"),
      resolvingAgainstBaseURL: false
    )
    comps?.queryItems = [
      URLQueryItem(name: "imgurl", value: source.absoluteString),
      URLQueryItem(name: "cache", value: "true"),
    ]
    return comps?.url
  }

  // MARK: - 媒体服务器

  /// 获取当前账号有权访问的媒体服务器。
  func fetchMediaServerClients() async throws -> [TVMediaServerClient] {
    try await requestDecoded([TVMediaServerClient].self, path: ["mediaserver", "clients"])
  }

  /// 读取指定服务器的媒体库（遵循隐藏分库配置）。
  func fetchLibraries(server: String) async throws -> [TVMediaLibrary] {
    try await requestDecoded(
      [TVMediaLibrary].self,
      path: ["mediaserver", "library"],
      query: [
        URLQueryItem(name: "server", value: server),
        URLQueryItem(name: "hidden", value: "true"),
      ]
    )
  }

  /// 获取最近入库的媒体卡片。
  func fetchLatest(server: String) async throws -> [TVMediaCard] {
    let dtos = try await requestDecoded(
      [TVMediaServerHomeItemDTO].self,
      path: ["mediaserver", "latest"],
      query: [URLQueryItem(name: "server", value: server)]
    )
    return dtos.map { $0.toCard(fallbackServer: server) }
  }

  /// 获取账号的继续观看队列。
  func fetchPlaying(server: String) async throws -> [TVMediaCard] {
    let dtos = try await requestDecoded(
      [TVMediaServerHomeItemDTO].self,
      path: ["mediaserver", "playing"],
      query: [URLQueryItem(name: "server", value: server)]
    )
    return dtos.map { $0.toCard(fallbackServer: server) }
  }

  /// 读取当前成员的收藏列表。
  func fetchFavorites(server: String) async throws -> [TVMediaCard] {
    let dtos = try await requestDecoded(
      [TVMediaServerHomeItemDTO].self,
      path: ["mediaserver", "favorites"],
      query: [URLQueryItem(name: "server", value: server)]
    )
    return dtos.map { $0.toCard(fallbackServer: server) }
  }

  /// 与 V3 媒体库分页接口使用相同的排序、方向及已看筛选字段。
  static func browseQuery(
    server: String,
    libraryID: String? = nil,
    parentID: String? = nil,
    itemType: String? = nil,
    sort: MediaServerBrowseSort = .dateCreated,
    order: String? = nil,
    genre: String? = nil,
    year: Int? = nil,
    played: MediaServerPlayedFilter = .all,
    startIndex: Int = 0,
    limit: Int = 42
  ) -> [URLQueryItem] {
    var query: [URLQueryItem] = [
      URLQueryItem(name: "server", value: server),
      URLQueryItem(name: "sort_by", value: sort.rawValue),
      URLQueryItem(name: "sort_order", value: order ?? sort.defaultOrder),
      URLQueryItem(name: "start_index", value: String(startIndex)),
      URLQueryItem(name: "limit", value: String(limit)),
    ]
    if let libraryID, !libraryID.isEmpty {
      query.append(URLQueryItem(name: "library_id", value: libraryID))
    }
    if let parentID, !parentID.isEmpty {
      query.append(URLQueryItem(name: "parent_id", value: parentID))
    }
    if let itemType, !itemType.isEmpty {
      query.append(URLQueryItem(name: "item_type", value: itemType))
    }
    if let genre, !genre.isEmpty {
      query.append(URLQueryItem(name: "genre", value: genre))
    }
    if let year {
      query.append(URLQueryItem(name: "year", value: String(year)))
    }
    if played != .all {
      query.append(URLQueryItem(name: "played_filter", value: played.rawValue))
    }

    return query
  }

  /// 使用指定库和筛选条件请求一页卡片。
  func browseMediaServer(
    server: String,
    libraryID: String? = nil,
    parentID: String? = nil,
    itemType: String? = nil,
    sort: MediaServerBrowseSort = .dateCreated,
    order: String? = nil,
    genre: String? = nil,
    year: Int? = nil,
    played: MediaServerPlayedFilter = .all,
    startIndex: Int = 0,
    limit: Int = 42
  ) async throws -> (items: [TVMediaCard], total: Int, hasMore: Bool) {
    let query = Self.browseQuery(
      server: server, libraryID: libraryID, parentID: parentID, itemType: itemType,
      sort: sort, order: order, genre: genre, year: year, played: played,
      startIndex: startIndex, limit: limit)
    let payload = try await requestDecoded(
      TVMediaServerBrowsePayloadDTO.self,
      path: ["mediaserver", "browse"],
      query: query
    )
    let cards = payload.items.map { item in
      let cleanSub =
        (item.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) == item.yearText)
        ? nil : item.subtitle
      return TVMediaCard(
        id: "ms:\(item.server ?? server):\(item.itemId)",
        title: item.title,
        subtitle: cleanSub,
        overview: item.overview,
        year: item.yearText,
        rating: item.rating,
        posterURL: item.poster ?? item.thumb,
        backdropURL: item.backdrop ?? item.thumb ?? item.poster,
        itemType: TVFormatters.mediaTypeLabel(item.itemType),
        progressPercent: item.playedPercentage,
        isPlayed: item.played ?? false,
        isFavorite: item.favorite ?? false,
        isInLibrary: true,
        source: .mediaServer(server: item.server ?? server, itemID: item.itemId),
        tmdbID: nil,
        seasonNumber: item.seasonNumber,
        episodeNumber: item.episodeNumber,
        seriesName: item.seriesName
      )
    }
    let total = payload.totalCount ?? payload.total ?? cards.count
    let hasMore = payload.hasMore ?? (startIndex + cards.count < total)
    return (cards, total, hasMore)
  }

  func fetchFilterOptions(server: String, libraryID: String? = nil) async throws
    -> MediaServerFilterOptionsDTO
  {
    var query = [URLQueryItem(name: "server", value: server)]
    if let libraryID, !libraryID.isEmpty {
      query.append(URLQueryItem(name: "library_id", value: libraryID))
    }
    return try await requestDecoded(
      MediaServerFilterOptionsDTO.self, path: ["mediaserver", "filters"], query: query)
  }

  func fetchMediaServerDetail(server: String?, itemID: String) async throws
    -> MediaServerItemDetailDTO
  {
    var query = [URLQueryItem(name: "itemid", value: itemID)]
    if let server, !server.isEmpty {
      query.append(URLQueryItem(name: "server", value: server))
    }
    return try await requestDecoded(
      MediaServerItemDetailDTO.self, path: ["mediaserver", "detail"], query: query)
  }

  func fetchSeasons(server: String?, itemID: String) async throws -> [MediaServerBrowseItemDTO] {
    var query = [URLQueryItem(name: "itemid", value: itemID)]
    if let server, !server.isEmpty {
      query.append(URLQueryItem(name: "server", value: server))
    }
    return try await requestDecoded(
      [MediaServerBrowseItemDTO].self, path: ["mediaserver", "seasons"], query: query)
  }

  func fetchSeasonEpisodes(
    server: String?,
    seriesID: String,
    seasonID: String? = nil,
    seasonNumber: Int? = nil
  ) async throws -> [MediaServerBrowseItemDTO] {
    var query = [URLQueryItem(name: "itemid", value: seriesID)]
    if let server, !server.isEmpty {
      query.append(URLQueryItem(name: "server", value: server))
    }
    if let seasonID, !seasonID.isEmpty {
      query.append(URLQueryItem(name: "season_id", value: seasonID))
    } else if let seasonNumber {
      query.append(URLQueryItem(name: "season", value: String(seasonNumber)))
    }
    return try await requestDecoded(
      [MediaServerBrowseItemDTO].self, path: ["mediaserver", "season-episodes"], query: query)
  }

  /// Emby 的分集接口只支持剧集；专辑通过父条目标识浏览 Audio 子项。
  func fetchAlbumTracks(server: String, albumID: String) async throws -> [MediaServerBrowseItemDTO]
  {
    let query = [
      URLQueryItem(name: "server", value: server), URLQueryItem(name: "parent_id", value: albumID),
      URLQueryItem(name: "item_type", value: "Audio"), URLQueryItem(name: "sort_by", value: "name"),
      URLQueryItem(name: "sort_order", value: "asc"), URLQueryItem(name: "limit", value: "100"),
    ]
    let page = try await requestDecoded(
      TVMediaServerBrowsePayloadDTO.self, path: ["mediaserver", "browse"], query: query)
    return page.items.filter { MediaServerItemKind(rawItemType: $0.itemType) == .audio }
  }

  /// 检索媒体服务器中已入库内容（关键词去空白并截断至 120 字符防止后端 422）。
  func searchMediaServer(
    title: String, server: String? = nil, types: [String] = []
  ) async throws -> [TVMediaCard] {
    let normalized = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
    guard !normalized.isEmpty else { return [] }
    var query = [URLQueryItem(name: "keyword", value: normalized)]
    if let server, !server.isEmpty {
      query.append(URLQueryItem(name: "server", value: server))
    }
    for type in types {
      query.append(URLQueryItem(name: "type", value: type))
    }
    let dtos = try await requestDecoded(
      [TVMediaServerHomeItemDTO].self, path: ["mediaserver", "search"], query: query)
    return dtos.map { $0.toCard(fallbackServer: server) }
  }

  func setFavorite(server: String, itemID: String, favorite: Bool, title: String? = nil)
    async throws -> Bool
  {
    var payload: [String: Any] = ["server": server, "item_id": itemID, "favorite": favorite]
    if let title { payload["title"] = title }
    let body = try JSONSerialization.data(withJSONObject: payload)
    return try await requestDecoded(
      Bool.self, method: "POST", path: ["mediaserver", "favorite"], body: body)
  }

  func setPlayed(server: String, itemID: String, played: Bool) async throws -> Bool {
    let body = try JSONSerialization.data(withJSONObject: [
      "server": server, "item_id": itemID, "played": played,
    ])
    return try await requestDecoded(
      Bool.self, method: "POST", path: ["mediaserver", "played"], body: body)
  }

  // MARK: - 发现 / 订阅 / 日历

  func fetchDiscoverMovies(page: Int = 1) async throws -> [TVMediaCard] {
    let dtos = try await requestDecoded(
      [TVDiscoverMediaDTO].self,
      path: ["discover", "tmdb_movies"],
      query: [URLQueryItem(name: "page", value: String(page))]
    )
    return dtos.compactMap { $0.toCard() }
  }

  func fetchDiscoverTVs(page: Int = 1) async throws -> [TVMediaCard] {
    let dtos = try await requestDecoded(
      [TVDiscoverMediaDTO].self,
      path: ["discover", "tmdb_tvs"],
      query: [URLQueryItem(name: "page", value: String(page))]
    )
    return dtos.compactMap { $0.toCard() }
  }

  /// 按影视标题检索可进入详情的发现卡片。
  func searchDiscoverMedia(title: String) async throws -> [TVMediaCard] {
    let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return [] }
    let dtos = try await requestDecoded(
      [TVDiscoverMediaDTO].self,
      path: ["media", "search"],
      query: [URLQueryItem(name: "title", value: normalized)]
    )
    return dtos.compactMap { $0.toCard() }
  }

  /// 搜索音乐专辑与艺人结果（调用 `/api/v1/media/search?type=music`）。
  func searchDiscoverMusic(title: String) async throws -> [TVMediaCard] {
    let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return [] }
    /// 音乐检索接口的轻量卡片字段。
    struct MusicSearchDTO: Decodable {
      let id: TVFlexibleString?
      let title: String?
      let name: String?
      let artist: String?
      let artists: [String]?
      let year: TVFlexibleString?
      let voteAverage: Double?
      let coverUrl: String?
      let posterPath: String?
      let image: String?
      let mediaSource: String?
      let mediaID: TVFlexibleString?
      /// 音乐条目的原生标识和封面字段映射。
      enum CodingKeys: String, CodingKey {
        case id, title, name, artist, artists, year, image
        case voteAverage = "vote_average"
        case coverUrl = "cover_url"
        case posterPath = "poster_path"
        case mediaSource = "media_source"
        case mediaID = "media_id"
      }
    }
    let dtos = try await requestDecoded(
      [MusicSearchDTO].self,
      path: ["media", "search"],
      query: [
        URLQueryItem(name: "title", value: normalized),
        URLQueryItem(name: "type", value: "music"),
      ]
    )
    return dtos.compactMap { item in
      let displayTitle = item.title ?? item.name ?? ""
      guard !displayTitle.isEmpty else { return nil }
      guard let lookupID = item.mediaID?.value ?? item.id?.value, !lookupID.isEmpty,
        let source = item.mediaSource, !source.isEmpty
      else { return nil }
      let artistText = item.artist ?? item.artists?.joined(separator: " / ")
      let artwork = item.coverUrl ?? item.posterPath ?? item.image
      return TVMediaCard(
        id: "disc-music:\(source):\(lookupID)",
        title: displayTitle,
        subtitle: artistText ?? "音乐",
        overview: nil,
        year: item.year?.value,
        rating: item.voteAverage,
        posterURL: artwork,
        backdropURL: artwork,
        itemType: "音乐",
        progressPercent: nil,
        isPlayed: false,
        isFavorite: false,
        isInLibrary: false,
        source: .discover(mediaSource: source, mediaID: lookupID, mediaType: "音乐"),
        tmdbID: nil,
        seasonNumber: nil,
        episodeNumber: nil,
        seriesName: nil
      )
    }
  }

  /// 用原生媒体 ID 和独立的来源参数加载详情，兼容插件来源。
  func fetchDiscoverDetail(mediaSource: String, mediaID: String, mediaType: String) async throws
    -> TVDiscoverDetailDTO
  {
    return try await requestDecoded(
      TVDiscoverDetailDTO.self,
      path: ["media", mediaID],
      query: [
        URLQueryItem(name: "media_source", value: mediaSource),
        URLQueryItem(name: "type_name", value: mediaType),
      ]
    )
  }

  /// 拉取「你可能喜欢」关联推荐列表：优先按外部身份请求相似/推荐接口，缺省时按同流派回退媒体库高分作品。
  func fetchSimilarWorks(
    externalSource: String?,
    externalID: String?,
    mediaType: String?,
    server: String?,
    primaryGenre: String?,
    excludeItemIDs: Set<String> = []
  ) async -> [TVMediaCard] {
    if let source = externalSource?.lowercased(), !source.isEmpty,
      let mediaID = externalID, !mediaID.isEmpty, mediaID != "0"
    {
      let normalizedType = (mediaType == "电视剧" || mediaType?.lowercased() == "tv") ? "电视剧" : "电影"
      var candidatePaths: [[String]] = []
      switch source {
      case "themoviedb", "tmdb":
        candidatePaths.append(["tmdb", "similar", mediaID, normalizedType])
        candidatePaths.append(["tmdb", "recommend", mediaID, normalizedType])
      case "douban":
        candidatePaths.append(["douban", "recommend", mediaID, normalizedType])
      case "bangumi":
        candidatePaths.append(["bangumi", "recommend", mediaID])
      case "anilist":
        candidatePaths.append(["anilist", "recommend", mediaID])
      default:
        break
      }

      for path in candidatePaths {
        if let dtos = try? await requestDecoded(
          [TVDiscoverMediaDTO].self,
          path: path,
          query: [URLQueryItem(name: "page", value: "1")]
        ) {
          let cards = dtos.compactMap { $0.toCard() }
          if !cards.isEmpty {
            return Array(cards.prefix(16))
          }
        }
      }
    }

    // 媒体库同流派高分作品回退（对齐 iOS NativeMediaServerDetailPage.loadSimilarWorks）
    if let server, !server.isEmpty {
      if let primaryGenre, !primaryGenre.isEmpty,
        let res = try? await browseMediaServer(
          server: server,
          sort: .rating,
          order: "desc",
          genre: primaryGenre,
          limit: 18
        )
      {
        let filtered = res.items.filter { card in
          guard case .mediaServer(_, let id) = card.source else { return true }
          return !excludeItemIDs.contains(id)
        }
        if !filtered.isEmpty { return Array(filtered.prefix(16)) }
      }
      if let res = try? await browseMediaServer(
        server: server,
        itemType: (mediaType == "电视剧") ? "Series" : "Movie",
        sort: .rating,
        order: "desc",
        limit: 18
      ) {
        let filtered = res.items.filter { card in
          guard case .mediaServer(_, let id) = card.source else { return true }
          return !excludeItemIDs.contains(id)
        }
        if !filtered.isEmpty { return Array(filtered.prefix(16)) }
      }
    }
    return []
  }

  func fetchSubscriptions() async throws -> [TVSubscribeItem] {
    try await requestDecoded([TVSubscribeItem].self, path: ["subscribe"], trailingSlash: true)
  }

  func checkSubscribeStatus(mediaSource: String, mediaID: String, mediaType: String) async throws
    -> TVMediaStatusDTO?
  {
    let payload: [[String: Any]] = [
      [
        "media_source": mediaSource,
        "media_id": mediaID,
        "mtype": mediaType,
      ]
    ]
    let body = try JSONSerialization.data(withJSONObject: payload)
    let list = try await requestDecoded(
      [TVMediaStatusDTO].self, method: "POST", path: ["media", "status"], body: body)
    return list.first
  }

  func addSubscription(
    name: String,
    mediaType: String,
    year: String?,
    season: Int? = nil,
    tmdbID: Int? = nil,
    doubanID: String? = nil,
    mediaSource: String? = nil,
    mediaID: String? = nil
  ) async throws -> Int? {
    var payload: [String: Any] = [
      "name": name,
      "type": mediaType,
    ]
    if let year, !year.isEmpty { payload["year"] = year }
    if let season { payload["season"] = season }
    if let tmdbID { payload["tmdbid"] = tmdbID }
    if let doubanID, !doubanID.isEmpty { payload["doubanid"] = doubanID }
    if let mediaSource, !mediaSource.isEmpty { payload["media_source"] = mediaSource }
    if let mediaID, !mediaID.isEmpty { payload["media_id"] = mediaID }
    let body = try JSONSerialization.data(withJSONObject: payload)
    struct CreatedDTO: Decodable { let id: Int? }
    let data = try await requestData(
      method: "POST", path: ["subscribe"], body: body, trailingSlash: true)
    if let env = try? JSONDecoder().decode(ResponseEnvelope<CreatedDTO>.self, from: data) {
      return env.data?.id
    }
    return try? JSONDecoder().decode(CreatedDTO.self, from: data).id
  }

  func cancelSubscription(id: Int) async throws {
    _ = try await requestData(method: "DELETE", path: ["subscribe", String(id)])
  }

  func fetchCalendar(start: Date, days: Int = 7) async throws -> [TVCalendarEntry] {
    let cal = Calendar(identifier: .gregorian)
    let end = cal.date(byAdding: .day, value: days, to: start) ?? start
    let fmt = DateFormatter()
    fmt.calendar = cal
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "yyyy-MM-dd"
    let payload = try await requestDecoded(
      TVCalendarPagePayload.self,
      path: ["subscribe", "calendar"],
      query: [
        URLQueryItem(name: "start", value: fmt.string(from: start)),
        URLQueryItem(name: "end", value: fmt.string(from: end)),
        URLQueryItem(name: "page", value: "1"),
        URLQueryItem(name: "count", value: "150"),
      ]
    )
    return payload.items
  }

  // MARK: - 音乐与歌词

  func fetchMusicExplore(feed: String = "douban") async throws -> [TVMusicAlbumCard] {
    struct MusicItemDTO: Decodable {
      let id: TVFlexibleString?
      let title: String?
      let name: String?
      let artist: String?
      let artists: [String]?
      let year: TVFlexibleString?
      let cover: String?
      let coverUrl: String?
      let poster: String?
      let posterPath: String?
      let image: String?
      let mediaSource: String?
      let mediaID: TVFlexibleString?
      /// 音乐条目的原生标识和封面字段映射。
      enum CodingKeys: String, CodingKey {
        case id, title, name, artist, artists, year, cover, poster, image
        case coverUrl = "cover_url"
        case posterPath = "poster_path"
        case mediaSource = "media_source"
        case mediaID = "media_id"
      }
    }
    let path: [String]
    let query: [URLQueryItem]
    switch feed {
    case "weekly":
      path = ["recommend", "music_weekly"]
      query = [URLQueryItem(name: "page", value: "1")]
    case "hot":
      path = ["music", "explore"]
      query = [
        URLQueryItem(name: "type", value: "album"), URLQueryItem(name: "sort", value: "hot"),
      ]
    default:
      path = ["recommend", "music_douban"]
      query = [URLQueryItem(name: "page", value: "1")]
    }
    let list = try await requestDecoded([MusicItemDTO].self, path: path, query: query)
    return list.enumerated().map { idx, item in
      let lookupID = item.mediaID?.value ?? item.id?.value ?? "album-\(idx)"
      let artistText = item.artist ?? item.artists?.joined(separator: " / ") ?? "群星"
      return TVMusicAlbumCard(
        id: "music:\(lookupID)",
        title: item.title ?? item.name ?? "未知专辑",
        artist: artistText,
        year: item.year?.value,
        coverURL: item.coverUrl ?? item.posterPath ?? item.cover ?? item.poster ?? item.image,
        mediaSource: item.mediaSource ?? "douban",
        mediaID: lookupID,
        serverName: nil,
        isMediaServerItem: false
      )
    }
  }

  func fetchLyrics(from lyricsURL: URL?) async -> [TVLyricLine] {
    guard let lyricsURL else { return [] }
    var req = URLRequest(url: lyricsURL)
    req.timeoutInterval = 10
    if let origin = WebOrigin(url: lyricsURL), origin == address.origin {
      req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    }
    do {
      let (data, resp) = try await session.data(for: req)
      guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
        let text = String(data: data, encoding: .utf8)
      else { return [] }
      return TVLyricsParser.parse(text)
    } catch {
      return []
    }
  }

  // MARK: - 播放流清单与进度上报

  /// 将当前条目的选版 ID 传给播放会话。
  func fetchStreamInfo(
    itemID: String,
    server: String?,
    mediaSourceID: String? = nil
  ) async throws -> TVStreamInfoDTO {
    var query = [URLQueryItem(name: "itemid", value: itemID)]
    if let server, !server.isEmpty { query.append(URLQueryItem(name: "server", value: server)) }
    if let mediaSourceID, !mediaSourceID.isEmpty {
      query.append(URLQueryItem(name: "media_source_id", value: mediaSourceID))
    }
    if server == LocalPlaybackOutbox.server || server == nil {
      await localProgress?.flush(itemID: itemID)
      try Task.checkCancellation()
    }
    async let cookie: Void? = try? refreshPlaybackCookie()
    let url = try buildURL(["mediaserver", "stream-info"], query: query)
    var req = URLRequest(url: url)
    req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    let (data, response) = try await session.data(for: req)
    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
      throw URLError(.badServerResponse)
    }
    _ = await cookie
    try Task.checkCancellation()
    let decoder = JSONDecoder()
    if let env = try? decoder.decode(ResponseEnvelope<TVStreamInfoDTO>.self, from: data),
      let inner = env.data
    {
      return inner
    }
    return try decoder.decode(TVStreamInfoDTO.self, from: data)
  }

  /// 同源代理与字幕依赖资源 Cookie，已保存账号冷启动时也要主动换取。
  private func refreshPlaybackCookie() async throws {
    let url = try buildURL(["media", "source"])
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    let (_, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
      TVSessionManager.shared.activeToken == accessToken
    else { return }
    TVSessionManager.shared.updateResourceCookie(from: http, url: url)
  }

  /// 已知媒体库单曲 ID 使用通用清单，音乐匹配接口只接受元数据来源与录音身份。
  func fetchMusicStreamInfo(itemID: String, server: String?) async throws -> TVStreamInfoDTO {
    try await fetchStreamInfo(itemID: itemID, server: server)
  }

  /// 第三方媒体服务器延用原有会话和上报字段。
  func reportPlaybackProgress(
    event: String,
    itemID: String,
    server: String,
    playSessionID: String?,
    mediaSourceID: String?,
    positionMs: Int,
    durationMs: Int,
    isPaused: Bool,
    seq: Int
  ) async {
    guard !server.isEmpty, !itemID.isEmpty else { return }
    var payload: [String: Any] = [
      "state": TVPlaybackProgressState.state(for: event),
      "event_name": TVPlaybackProgressState.eventName(for: event),
      "item_id": itemID,
      "server": server,
      "position_ms": max(0, positionMs),
      "duration_ms": max(0, durationMs),
      "is_paused": isPaused,
      "platform": "iOS",
      "device_name": "Apple TV",
      "play_method": "DirectPlay",
      "seq": max(0, seq),
    ]
    if let mediaSourceID, !mediaSourceID.isEmpty {
      payload["media_source_id"] = mediaSourceID
    }
    if let playSessionID, !playSessionID.isEmpty { payload["play_session_id"] = playSessionID }
    guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
    _ = try? await requestData(
      method: "POST", path: ["mediaserver", "progress"], body: body)
  }

  // MARK: - 弹幕匹配与拉取

  func fetchDanmakuTimeline(for info: TVStreamInfoDTO) async -> PreparedDanmakuTimeline? {
    guard info.danmakuEnabled == true else { return nil }
    var matchPayload: [String: Any] = [:]
    if let v = info.itemID { matchPayload["item_id"] = v }
    if let v = info.server { matchPayload["server"] = v }
    if let v = info.title { matchPayload["title"] = v }
    if let v = info.seriesName { matchPayload["series_name"] = v }
    if let v = info.seasonNumber { matchPayload["season_number"] = v }
    if let v = info.episodeNumber { matchPayload["episode_number"] = v }
    if let v = info.year { matchPayload["year"] = v }
    if let v = info.tmdbID { matchPayload["tmdb_id"] = v }
    if let v = info.fileName { matchPayload["file_name"] = v }
    if let v = info.durationMs { matchPayload["duration_ms"] = v }
    guard let body = try? JSONSerialization.data(withJSONObject: matchPayload) else { return nil }

    struct MatchDTO: Decodable {
      let matched: Bool?
      let shiftMs: Int?
      let episode: EpDTO?
      struct EpDTO: Decodable { let episodeId: Int? }
      enum CodingKeys: String, CodingKey {
        case matched, episode
        case shiftMs = "shift_ms"
      }
    }

    guard
      let matchData = try? await requestData(
        method: "POST", path: ["danmaku", "match"], body: body),
      let env = try? JSONDecoder().decode(ResponseEnvelope<MatchDTO>.self, from: matchData),
      env.data?.matched == true,
      let epID = env.data?.episode?.episodeId,
      let commentsData = try? await requestData(
        path: ["danmaku", "comments", String(epID)]),
      let rawJSON = String(data: commentsData, encoding: .utf8)
    else { return nil }

    let opts = DanmakuFilterOptions(
      allowScroll: true,
      allowTop: true,
      allowBottom: true,
      allowColor: true,
      mergeDuplicates: true,
      mergeWindowMs: 3000,
      maxPerSecond: 12,
      blockKeywords: [],
      offsetMs: Int64(env.data?.shiftMs ?? 0)
    )
    return DanmakuTimelineProcessor.prepare(rawPayload: rawJSON, options: opts)
  }
}
