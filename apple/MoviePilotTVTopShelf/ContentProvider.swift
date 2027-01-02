import Foundation
import Security
import TVServices

/// tvOS Top Shelf 扩展：在系统桌面聚焦 MoviePilot 图标时轮播「继续观看」与「最近入库」，
/// 并在缓存快照陈旧且存在 App Group 共享 Keychain 凭据时后台静默刷新。
final class ContentProvider: TVTopShelfContentProvider {
  private static let appGroupID = "group.com.moviepilot.app.tv"
  private static let snapshotKey = "moviepilot.tv.topshelf.v1"
  private static let contentModeKey = "moviepilot.tv.topshelf.contentMode.v1"
  private static let refreshConfigKey = "moviepilot.tv.topshelf.refreshConfig.v1"
  private static let sharedKeychainService = "com.moviepilot.app.tv.topshelf.token"
  private static let sharedKeychainAccount = "active-session"
  private static let staleInterval: TimeInterval = 30 * 60

  private struct ItemSnapshot: Codable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let imageURL: String?
    let server: String?
    let itemID: String
    let progressPercent: Double?
  }

  private struct Snapshot: Codable, Sendable {
    let updatedAt: Date
    let continueWatching: [ItemSnapshot]
    let latest: [ItemSnapshot]
  }

  private struct RefreshDescriptor: Codable, Sendable {
    let serverURL: String
    let mediaServerName: String
  }

  private struct RemoteHomeItem: Decodable, Sendable {
    let itemId: String?
    let id: String?
    let title: String?
    let subtitle: String?
    let backdrop: String?
    let poster: String?
    let image: String?
    let percent: Double?

    enum CodingKeys: String, CodingKey {
      case id, title, subtitle, backdrop, poster, image, percent
      case itemId = "item_id"
    }
  }

  /// 将不可标记 `@Sendable` 的系统回调封装为单次调用盒子，适配 Swift 6 严格并发检查。
  private final class CompletionBox: @unchecked Sendable {
    private let handler: (TVTopShelfContent?) -> Void

    init(_ handler: @escaping (TVTopShelfContent?) -> Void) {
      self.handler = handler
    }

    func finish(_ content: TVTopShelfContent?) {
      handler(content)
    }
  }

  override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
    guard let defaults = UserDefaults(suiteName: Self.appGroupID) else {
      completionHandler(nil)
      return
    }

    let mode = defaults.string(forKey: Self.contentModeKey) ?? "mixed"
    let cached: Snapshot? = defaults.data(forKey: Self.snapshotKey).flatMap {
      try? JSONDecoder().decode(Snapshot.self, from: $0)
    }

    let isStale = cached.map { Date().timeIntervalSince($0.updatedAt) > Self.staleInterval } ?? true
    if isStale,
      let descData = defaults.data(forKey: Self.refreshConfigKey),
      let desc = try? JSONDecoder().decode(RefreshDescriptor.self, from: descData),
      let token = Self.readSharedToken(), !token.isEmpty
    {
      let box = CompletionBox(completionHandler)
      Task {
        let refreshed = await Self.fetchFreshSnapshot(
          descriptor: desc, token: token, fallback: cached)
        if let refreshed, let encoded = try? JSONEncoder().encode(refreshed) {
          UserDefaults(suiteName: Self.appGroupID)?.set(encoded, forKey: Self.snapshotKey)
        }
        let chosen = refreshed ?? cached
        box.finish(chosen.flatMap { Self.buildContent(from: $0, mode: mode) })
      }
      return
    }

    completionHandler(cached.flatMap { Self.buildContent(from: $0, mode: mode) })
  }

  /// 使用共享 Keychain 令牌向实例拉取最新播放与入库快照，超时 5 秒自动回退本地缓存。
  private static func fetchFreshSnapshot(
    descriptor: RefreshDescriptor,
    token: String,
    fallback: Snapshot?
  ) async -> Snapshot? {
    guard let baseURL = URL(string: descriptor.serverURL) else { return nil }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 5
    config.timeoutIntervalForResource = 6
    let session = URLSession(configuration: config)
    defer { session.finishTasksAndInvalidate() }

    let fallbackImages: [String: String] = Dictionary(
      uniqueKeysWithValues: ((fallback?.continueWatching ?? []) + (fallback?.latest ?? []))
        .compactMap { item in item.imageURL.map { (item.itemID, $0) } }
    )

    async let playing = fetchList(
      path: "api/v1/mediaserver/playing", server: descriptor.mediaServerName,
      baseURL: baseURL, token: token, session: session, fallbackImages: fallbackImages)
    async let latest = fetchList(
      path: "api/v1/mediaserver/latest", server: descriptor.mediaServerName,
      baseURL: baseURL, token: token, session: session, fallbackImages: fallbackImages)

    let (cw, recents) = await (playing, latest)
    guard !cw.isEmpty || !recents.isEmpty else { return nil }
    return Snapshot(updatedAt: Date(), continueWatching: cw, latest: recents)
  }

  private static func fetchList(
    path: String,
    server: String,
    baseURL: URL,
    token: String,
    session: URLSession,
    fallbackImages: [String: String]
  ) async -> [ItemSnapshot] {
    var comps = URLComponents(
      url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
    comps?.queryItems = [URLQueryItem(name: "server", value: server)]
    guard let url = comps?.url else { return [] }
    var req = URLRequest(url: url)
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    guard let (data, response) = try? await session.data(for: req),
      let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode)
    else { return [] }

    struct Envelope: Decodable { let data: [RemoteHomeItem]? }
    let decoder = JSONDecoder()
    let items =
      (try? decoder.decode([RemoteHomeItem].self, from: data))
      ?? (try? decoder.decode(Envelope.self, from: data))?.data
      ?? []

    return items.prefix(8).compactMap { entry in
      let rawID = entry.itemId ?? entry.id ?? ""
      guard !rawID.isEmpty else { return nil }
      let cachedLocal = fallbackImages[rawID]
      let remoteImg = entry.backdrop ?? entry.poster ?? entry.image
      return ItemSnapshot(
        id: "ms:\(server):\(rawID)",
        title: entry.title ?? "MoviePilot",
        subtitle: entry.subtitle,
        imageURL: cachedLocal ?? remoteImg,
        server: server,
        itemID: rawID,
        progressPercent: entry.percent
      )
    }
  }

  private static func buildContent(from snapshot: Snapshot, mode: String) -> TVTopShelfContent? {
    let sourceItems: [ItemSnapshot]
    switch mode {
    case "continue":
      sourceItems = snapshot.continueWatching
    case "latest":
      sourceItems = snapshot.latest
    default:
      sourceItems = snapshot.continueWatching + snapshot.latest
    }
    guard !sourceItems.isEmpty else { return nil }

    let items = sourceItems.prefix(10).map { entry -> TVTopShelfCarouselItem in
      let item = TVTopShelfCarouselItem(identifier: entry.id)
      item.title = entry.title
      if let pct = entry.progressPercent, pct > 0 {
        item.contextTitle = "\(entry.subtitle ?? "继续观看") · 已看 \(Int(pct.rounded()))%"
      } else {
        item.contextTitle = entry.subtitle ?? "MoviePilot"
      }
      if let rawImageURL = entry.imageURL, let imageURL = resolvedImageURL(from: rawImageURL) {
        item.setImageURL(imageURL, for: .screenScale1x)
        item.setImageURL(imageURL, for: .screenScale2x)
      }
      var comps = URLComponents()
      comps.scheme = "moviepilottv"
      comps.host = "play"
      var query = [
        URLQueryItem(name: "itemid", value: entry.itemID),
        URLQueryItem(name: "title", value: entry.title),
      ]
      if let srv = entry.server { query.append(URLQueryItem(name: "server", value: srv)) }
      comps.queryItems = query
      if let url = comps.url {
        item.playAction = TVTopShelfAction(url: url)
        item.displayAction = TVTopShelfAction(url: url)
      }
      return item
    }

    return TVTopShelfCarouselContent(style: .actions, items: Array(items))
  }

  private static func readSharedToken() -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: sharedKeychainService,
      kSecAttrAccount as String: sharedKeychainAccount,
      kSecAttrAccessGroup as String: appGroupID,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  /// 校验 Top Shelf 图片地址：本地 App Group 缓存文件确认存在后直接返回，远程地址仅接受 http/https。
  private static func resolvedImageURL(from raw: String) -> URL? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return nil }
    if url.isFileURL {
      return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
      url.host != nil
    else { return nil }
    return url
  }
}
