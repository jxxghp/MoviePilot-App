import Foundation
import MoviePilotCore

/// 单帧服务器推送事件（SSE），携带事件类型、原始 data 文本与可选控制头。
public struct APISSEEvent: Sendable, Equatable {
  public let event: String
  public let data: String
  public let controlHeader: String?

  /// 保留响应声明的控制通道，避免把回执误当作正文。
  public init(event: String, data: String, controlHeader: String? = nil) {
    self.event = event
    self.data = data
    self.controlHeader = controlHeader
  }
}

/// 实时资源 Cookie 投影，供同源 WKWebView 注入 HttpOnly 资源令牌加载受保护插件模块。
public struct APIExportedResourceCookie: Sendable, Equatable {
  public let name: String
  public let value: String
  public let domain: String
  public let path: String
  public let expires: Date
  public let isSecure: Bool

  public init(
    name: String, value: String, domain: String, path: String, expires: Date, isSecure: Bool
  ) {
    self.name = name
    self.value = value
    self.domain = domain
    self.path = path
    self.expires = expires
    self.isSecure = isSecure
  }
}

/// 后端全局图片缓存与自定义图源域名快照（对齐 `/api/v1/system/global?token=moviepilot` 与 Web `imageUtils.ts`）。
public struct APIImageSettings: Sendable, Equatable, Codable {
  public var globalImageCache: Bool
  public var tmdbImageDomain: String
  public var bangumiProxyEnable: Bool
  public var bangumiImageDomain: String

  public init(
    globalImageCache: Bool = false,
    tmdbImageDomain: String = "image.tmdb.org",
    bangumiProxyEnable: Bool = false,
    bangumiImageDomain: String = ""
  ) {
    self.globalImageCache = globalImageCache
    self.tmdbImageDomain = Self.normalizeTMDBDomain(tmdbImageDomain)
    self.bangumiProxyEnable = bangumiProxyEnable
    self.bangumiImageDomain = bangumiImageDomain.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 归一化 TMDB 图片域名，剥离误填协议头与末尾斜杠，留空时回退官方默认域名。
  public static func normalizeTMDBDomain(_ raw: String?) -> String {
    var trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.lowercased().hasPrefix("https://") {
      trimmed = String(trimmed.dropFirst("https://".count))
    } else if trimmed.lowercased().hasPrefix("http://") {
      trimmed = String(trimmed.dropFirst("http://".count))
    }
    while trimmed.hasSuffix("/") {
      trimmed.removeLast()
    }
    if let slashIndex = trimmed.firstIndex(of: "/") {
      trimmed = String(trimmed[..<slashIndex])
    }
    return trimmed.isEmpty ? "image.tmdb.org" : trimmed
  }

  private static let bangumiHosts: Set<String> = ["bgm.tv", "bangumi.tv", "bangumi.lol"]
  private static let bangumiHostSuffixes: [String] = [".bgm.tv", ".bangumi.tv", ".bangumi.lol"]

  /// 判断是否为 Bangumi 图片源地址（与 Web `isBangumiImageUrl` 一致）。
  public static func isBangumiImageURL(_ url: URL) -> Bool {
    guard var host = url.host?.lowercased(), !host.isEmpty else { return false }
    while host.hasSuffix(".") { host.removeLast() }
    if bangumiHosts.contains(host) { return true }
    return bangumiHostSuffixes.contains { host.hasSuffix($0) }
  }

  /// 判断是否为豆瓣图片源地址（需后端补充 Referer 且不走外部代理）。
  public static func isDoubanImageURL(_ url: URL) -> Bool {
    guard var host = url.host?.lowercased(), !host.isEmpty else { return false }
    while host.hasSuffix(".") { host.removeLast() }
    return host == "doubanio.com" || host.hasSuffix(".doubanio.com")
  }

  /// 判断是否为 Emby / Jellyfin / Plex 等媒体服务器图片路径。
  public static func isMediaServerImageURL(_ url: URL) -> Bool {
    let path = url.path
    if path.range(
      of: #"/Items/[^/]+/Images/(?:Primary|Backdrop|Thumb)(?:/\d+)?$"#,
      options: [.regularExpression, .caseInsensitive]
    ) != nil {
      return true
    }
    let lowered = path.lowercased()
    return lowered.contains("/library/metadata/") || lowered.contains("/photo/:/transcode")
  }

  /// 判断是否为内网、回环或与当前 MoviePilot 实例同主机的地址（避免误走后端外部代理）。
  public static func isInternalOrSameHost(_ url: URL, serverHost: String?) -> Bool {
    guard let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return false }
    if let serverHost = serverHost?.lowercased(), rawHost == serverHost {
      return true
    }
    if rawHost == "localhost" || rawHost == "::1" || rawHost == "[::1]"
      || rawHost.hasSuffix(".local") || rawHost.hasSuffix(".lan")
    {
      return true
    }
    let octets = rawHost.split(separator: ".").compactMap { Int($0) }
    if octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) {
      if octets[0] == 10 || octets[0] == 127 { return true }
      if octets[0] == 192 && octets[1] == 168 { return true }
      if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
      if octets[0] == 169 && octets[1] == 254 { return true }
    }
    return false
  }

  /// 按 Web `buildBangumiImageProxyUrl` 的 query / host / path 三种模式改写 Bangumi 图片代理地址。
  public static func buildBangumiImageProxyURL(_ imageURL: URL, baseURL: String) -> URL {
    guard isBangumiImageURL(imageURL) else { return imageURL }
    let rawBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !rawBase.isEmpty else { return imageURL }
    let candidate = rawBase.contains("://") ? rawBase : "https://\(rawBase)"
    guard let parsed = URLComponents(string: candidate),
      let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
      let proxyHost = parsed.host, !proxyHost.isEmpty,
      parsed.fragment == nil
    else { return imageURL }

    if let query = parsed.percentEncodedQuery, !query.isEmpty {
      var allowed = CharacterSet.alphanumerics
      allowed.insert(charactersIn: "-_.!~*'()")
      let encoded =
        imageURL.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed)
        ?? imageURL.absoluteString
      return URL(string: "\(candidate)\(encoded)") ?? imageURL
    }

    var normalizedBase = candidate
    while normalizedBase.hasSuffix("/") { normalizedBase.removeLast() }
    if rawBase.hasSuffix("/") {
      if imageURL.host?.lowercased() == proxyHost.lowercased() {
        return imageURL
      }
      guard let sourceComp = URLComponents(url: imageURL, resolvingAgainstBaseURL: false) else {
        return imageURL
      }
      let queryPart =
        sourceComp.percentEncodedQuery.map { $0.isEmpty ? "" : "?\($0)" } ?? ""
      return URL(string: "\(normalizedBase)\(sourceComp.percentEncodedPath)\(queryPart)")
        ?? imageURL
    }
    return URL(string: "\(normalizedBase)/\(imageURL.absoluteString)") ?? imageURL
  }

  /// 应用 TMDB 自定义图片域名、原图尺寸降档以及 Bangumi 图片代理改写。
  public static func rewriteImageSourceURL(
    _ sourceURL: URL,
    settings: APIImageSettings,
    maximumWidth: Int? = nil
  ) -> URL {
    guard var components = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false) else {
      return sourceURL
    }
    components.fragment = nil
    let configuredDomain = normalizeTMDBDomain(settings.tmdbImageDomain)
    if let host = components.host?.lowercased(),
      host == "image.tmdb.org" || host == configuredDomain.lowercased()
    {
      if configuredDomain.contains(":") {
        let parts = configuredDomain.split(separator: ":", maxSplits: 1)
        components.host = String(parts[0])
        components.port = Int(parts[1])
      } else {
        components.host = configuredDomain
        components.port = nil
      }
      if components.path.hasPrefix("/t/p/original/") {
        let limit = maximumWidth ?? 780
        let bucket = limit <= 500 ? "w500" : (limit <= 800 ? "w780" : "w1280")
        components.path =
          "/t/p/\(bucket)/" + components.path.dropFirst("/t/p/original/".count)
      }
    }
    let intermediate = components.url ?? sourceURL
    if settings.bangumiProxyEnable && isBangumiImageURL(intermediate) {
      return buildBangumiImageProxyURL(intermediate, baseURL: settings.bangumiImageDomain)
    }
    return intermediate
  }

  /// 判断图片是否应直接由 MoviePilot 后端获取（对齐 Web `getDisplayImageUrl` 及媒体服务器代理策略）。
  public static func shouldLoadViaBackendFirst(
    _ sourceURL: URL,
    settings: APIImageSettings,
    useCookies: Bool = false,
    serverHost: String? = nil
  ) -> Bool {
    if settings.globalImageCache || useCookies { return true }
    if sourceURL.scheme?.lowercased() != "https" { return true }
    if isDoubanImageURL(sourceURL) { return true }
    if isBangumiImageURL(sourceURL) && settings.bangumiProxyEnable { return true }
    if isMediaServerImageURL(sourceURL) || isInternalOrSameHost(sourceURL, serverHost: serverHost) {
      return true
    }
    return false
  }
}

/// 线程安全图片配置持有盒，支持会话连接后或保存系统设置后即时更新图片缓存与代理策略。
private final class APIImageSettingsBox: @unchecked Sendable {
  private let lock = NSLock()
  private var value: APIImageSettings

  init(_ initial: APIImageSettings) {
    self.value = initial
  }

  func get() -> APIImageSettings {
    lock.lock()
    defer { lock.unlock() }
    return value
  }

  func set(_ next: APIImageSettings) {
    lock.lock()
    value = next
    lock.unlock()
  }
}

/// 线程安全语言持有盒，允许运行时切换界面语言时立刻更新同一活跃会话后续请求的 `X-MoviePilot-Locale`。
private final class APILanguageBox: @unchecked Sendable {
  private let lock = NSLock()
  private var value: AppLanguage

  init(_ initial: AppLanguage) {
    self.value = initial
  }

  func get() -> AppLanguage {
    lock.lock()
    defer { lock.unlock() }
    return value
  }

  func set(_ next: AppLanguage) {
    lock.lock()
    value = next
    lock.unlock()
  }
}

/// 按外部图片主机名隔离的直连快速熔断器：同一主机连续网络/超时失败达到阈值后，在冷却窗口内跳过直连探测并直接走后端代理。
public final class ExternalImageHostCircuitBreaker: @unchecked Sendable {
  private struct HostState {
    var consecutiveFailures: Int = 0
    var blockedUntil: Date?
  }

  private let lock = NSLock()
  private let failureThreshold: Int
  private let cooldownSeconds: TimeInterval
  private var states: [String: HostState] = [:]

  /// 创建按主机隔离的直连熔断器（默认连续失败 2 次熔断 5 分钟）。
  public init(failureThreshold: Int = 2, cooldownSeconds: TimeInterval = 300) {
    self.failureThreshold = max(1, failureThreshold)
    self.cooldownSeconds = max(1, cooldownSeconds)
  }

  /// 查询指定主机当前是否处于直连熔断冷却窗口内；冷却到期自动清理并恢复直连探测。
  public func shouldBypassDirect(for host: String, now: Date = Date()) -> Bool {
    let key = Self.normalizeHost(host)
    guard !key.isEmpty else { return false }
    return lock.withLock {
      guard let entry = states[key], let blockedUntil = entry.blockedUntil else { return false }
      if blockedUntil > now {
        return true
      }
      states.removeValue(forKey: key)
      return false
    }
  }

  /// 记录一次直连网络/超时失败；连续失败次数达到阈值时开启冷却熔断窗口。
  public func recordFailure(for host: String, now: Date = Date()) {
    let key = Self.normalizeHost(host)
    guard !key.isEmpty else { return }
    lock.withLock {
      var entry = states[key] ?? HostState()
      if let blockedUntil = entry.blockedUntil, blockedUntil <= now {
        entry = HostState()
      }
      entry.consecutiveFailures += 1
      if entry.consecutiveFailures >= failureThreshold {
        entry.consecutiveFailures = 0
        entry.blockedUntil = now.addingTimeInterval(cooldownSeconds)
      }
      states[key] = entry
    }
  }

  /// 直连成功后立即清除该主机的失败计数与熔断标记。
  public func recordSuccess(for host: String) {
    let key = Self.normalizeHost(host)
    guard !key.isEmpty else { return }
    lock.withLock {
      _ = states.removeValue(forKey: key)
    }
  }

  /// 清空全部主机的熔断状态（登出、切服或用户主动刷新时调用）。
  public func reset() {
    lock.withLock {
      states.removeAll()
    }
  }

  private static func normalizeHost(_ raw: String) -> String {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    while trimmed.hasSuffix(".") { trimmed.removeLast() }
    return trimmed
  }
}

/// 原生主体的私有 JSON 客户端；一个实例/身份会话拥有一个客户端，不依赖网页状态。
public final class APIClient: Sendable {
  private let address: ServerAddress
  private let token: String?
  private let clientHeaders: [String: String]
  private let languageBox: APILanguageBox
  private let imageSettingsBox: APIImageSettingsBox
  private let session: URLSession
  private let imageSession: URLSession
  private let directExternalImageSession: URLSession
  private let resourceCookies = APIResourceCookieStore()
  private let directHostBreaker = ExternalImageHostCircuitBreaker()

  private var currentLanguage: AppLanguage { languageBox.get() }

  /// 当前生效的全局图片缓存与图源域名配置。
  public var imageSettings: APIImageSettings { imageSettingsBox.get() }

  /// 运行时切换界面语言，后续 API 与 SSE 请求立刻携带最新 `X-MoviePilot-Locale`。
  public func updateLanguage(_ value: AppLanguage) {
    languageBox.set(value)
  }

  /// 同步更新当前实例的全局图片缓存开关与自定义图源域名，后续图片请求立即生效。
  public func updateImageSettings(_ value: APIImageSettings) {
    imageSettingsBox.set(value)
    directHostBreaker.reset()
  }

  /// 清除外部图源主机的直连熔断状态（供手动刷新或网络恢复后重新探测直连）。
  public func resetDirectImageHostCircuitBreaker() {
    directHostBreaker.reset()
  }

  /// 生产使用独立临时会话；未登录端点可省略令牌，不从全局 Cookie 或 Keychain 猜测身份。
  public convenience init(
    address: ServerAddress, token: String? = nil, language: AppLanguage = .simplifiedChinese,
    imageSettings: APIImageSettings = APIImageSettings(),
    clientHeaders: [String: String] = [:]
  ) throws {
    try self.init(
      address: address, token: token, language: language, imageSettings: imageSettings,
      clientHeaders: clientHeaders, configuration: .ephemeral)
  }

  /// 测试仅注入 URLProtocol，仍执行真实请求构造和流式边界；清理配置中的共享身份。
  init(
    address: ServerAddress, token: String?, language: AppLanguage = .simplifiedChinese,
    imageSettings: APIImageSettings = APIImageSettings(),
    clientHeaders: [String: String] = [:],
    configuration: URLSessionConfiguration
  ) throws {
    if let token {
      guard !token.isEmpty, token.utf8.count <= 16_384,
        token.utf8.allSatisfy({ (33...126).contains($0) })
      else { throw APIError.invalidCredential }
    }
    self.address = address
    self.token = token
    self.clientHeaders = clientHeaders
    self.languageBox = APILanguageBox(language)
    self.imageSettingsBox = APIImageSettingsBox(imageSettings)
    configuration.httpShouldSetCookies = false
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.urlCache = nil
    configuration.httpAdditionalHeaders = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    configuration.httpMaximumConnectionsPerHost = 12
    configuration.timeoutIntervalForRequest = 20
    configuration.timeoutIntervalForResource = 180
    configuration.waitsForConnectivity = false
    session = URLSession(
      configuration: configuration, delegate: APIRedirectGuard(), delegateQueue: nil)
    let imageConfiguration = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
    imageConfiguration.httpMaximumConnectionsPerHost = 12
    imageSession = URLSession(
      configuration: imageConfiguration, delegate: APIRedirectGuard(), delegateQueue: nil)
    let directConfiguration = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
    directConfiguration.httpShouldSetCookies = false
    directConfiguration.httpCookieStorage = nil
    directConfiguration.urlCredentialStorage = nil
    directConfiguration.httpMaximumConnectionsPerHost = 12
    directConfiguration.timeoutIntervalForRequest = 5
    directConfiguration.timeoutIntervalForResource = 12
    directExternalImageSession = URLSession(configuration: directConfiguration)
  }

  /// 释放当前客户端拥有的任务，不影响其它实例、Widget 或插件容器的网络。
  deinit {
    resourceCookies.cancel()
    directHostBreaker.reset()
    session.invalidateAndCancel()
    imageSession.invalidateAndCancel()
    directExternalImageSession.invalidateAndCancel()
  }

  /// 结束会话时取消所有未完成任务；后续登录必须创建新客户端。
  public func cancel() {
    resourceCookies.cancel()
    directHostBreaker.reset()
    session.invalidateAndCancel()
    imageSession.invalidateAndCancel()
    directExternalImageSession.invalidateAndCancel()
  }

  /// 真流式消费同源 SSE 事件流（如智能助手对话），逐帧即时推送给调用方，支持自定义交互头与控制头回传。
  public func streamEvents(
    _ endpoint: APIEndpoint,
    extraHeaders: [String: String] = [:]
  ) -> AsyncThrowingStream<APISSEEvent, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          try Task.checkCancellation()
          let url = try endpoint.url(for: address)
          var request = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: max(endpoint.timeout, 120))
          request.httpMethod = endpoint.method.rawValue
          request.httpBody = endpoint.body
          request.httpShouldHandleCookies = false
          request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
          request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
          request.setValue(currentLanguage.rawValue, forHTTPHeaderField: "X-MoviePilot-Locale")
          if endpoint.body != nil {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
          }
          if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
          for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
          }
          self.applyAuthenticatedClientHeaders(to: &request)
          if endpoint.agentHistoryV2 {
            request.setValue("2", forHTTPHeaderField: "X-MoviePilot-Agent-History")
          }
          CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)

          let opened = try await BoundedHTTPTransfer.openChunkStream(
            session: session,
            request: request,
            refuseRedirects: true
          ) { http in
            guard http.url == url else { return .reject(APIError.invalidResponse) }
            if http.statusCode == 403 {
              return .collectPrefix(maxBytes: 4_096)
            }
            do {
              try Self.checkStatus(http)
            } catch {
              return .reject(error)
            }
            if endpoint.agentHistoryV2 {
              guard http.value(forHTTPHeaderField: "X-MoviePilot-Agent-History") == "2",
                http.mimeType?.lowercased() == "text/event-stream"
              else { return .reject(APIError.invalidResponse) }
            }
            return .allow
          }
          switch opened {
          case .prefix(let http, let prefix):
            try Self.checkStatus(http, body: prefix)
            throw APIError.invalidResponse
          case .stream(let http, let chunks):
            let controlHeader = http.value(forHTTPHeaderField: "X-MoviePilot-Agent-Control")
            if token != nil, let cookie = APIResourceCookie(response: http) {
              resourceCookies.capture(cookie)
            }
            try await Self.consumeSSEChunks(chunks, controlHeader: controlHeader) { event in
              continuation.yield(event)
            }
            continuation.finish()
          }
        } catch is CancellationError {
          continuation.finish()
        } catch let error as APIError {
          continuation.finish(throwing: error)
        } catch BoundedHTTPError.invalidResponse {
          continuation.finish(throwing: APIError.invalidResponse)
        } catch let error as URLError {
          if error.code == .cancelled {
            continuation.finish()
          } else {
            continuation.finish(
              throwing: error.code == .timedOut ? APIError.timedOut : APIError.unavailable)
          }
        } catch {
          continuation.finish(throwing: APIError.unavailable)
        }
      }
      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  /// 通过同源短效资源 Cookie 真流式消费受 `verify_resource_token` 保护的 SSE 事件流（如站点资源搜索流）。
  /// 首次收到 401 且尚未产出帧时自动续签一次资源 Cookie 重试，不污染主登录态；非 `text/event-stream` 响应直接拒绝以供调用方回退。
  public func streamResourceEvents(
    _ endpoint: APIEndpoint,
    extraHeaders: [String: String] = [:]
  ) -> AsyncThrowingStream<APISSEEvent, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          try Task.checkCancellation()
          guard token != nil else { throw APIError.invalidCredential }
          guard endpoint.responseContract == .eventStream else { throw APIError.invalidEndpoint }
          let target = try endpoint.url(for: address)

          let cookie = try await resourceCookies.resolve(for: target) {
            let refreshEndpoint = try APIEndpoint(path: ["media", "source"])
            _ = try await self.request(refreshEndpoint, as: [JSONValue].self)
          }

          var yieldedAny = false
          do {
            try await openResourceSSE(
              endpoint, url: target, cookie: cookie, extraHeaders: extraHeaders
            ) { event in
              yieldedAny = true
              continuation.yield(event)
            }
          } catch APIError.unauthorized where !yieldedAny {
            resourceCookies.remove(cookie)
            let renewed = try await resourceCookies.resolve(for: target) {
              let refreshEndpoint = try APIEndpoint(path: ["media", "source"])
              _ = try await self.request(refreshEndpoint, as: [JSONValue].self)
            }
            try await openResourceSSE(
              endpoint, url: target, cookie: renewed, extraHeaders: extraHeaders
            ) { event in
              continuation.yield(event)
            }
          }
          continuation.finish()
        } catch is CancellationError {
          continuation.finish()
        } catch let error as APIError {
          continuation.finish(throwing: error)
        } catch let error as URLError {
          if error.code == .cancelled {
            continuation.finish()
          } else {
            continuation.finish(
              throwing: error.code == .timedOut ? APIError.timedOut : APIError.unavailable)
          }
        } catch {
          continuation.finish(throwing: APIError.unavailable)
        }
      }
      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  /// 以资源 Cookie 发起单次同源 SSE 请求并校验 `text/event-stream` 响应类型。
  private func openResourceSSE(
    _ endpoint: APIEndpoint,
    url: URL,
    cookie: APIResourceCookie,
    extraHeaders: [String: String],
    yield: (APISSEEvent) -> Void
  ) async throws {
    try Task.checkCancellation()
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
      timeoutInterval: max(endpoint.timeout, 120))
    request.httpMethod = endpoint.method.rawValue
    request.httpBody = endpoint.body
    request.httpShouldHandleCookies = false
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    request.setValue(currentLanguage.rawValue, forHTTPHeaderField: "X-MoviePilot-Locale")
    request.setValue(cookie.header, forHTTPHeaderField: "Cookie")
    for (key, value) in extraHeaders {
      request.setValue(value, forHTTPHeaderField: key)
    }
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)

    let opened = try await BoundedHTTPTransfer.openChunkStream(
      session: session,
      request: request,
      refuseRedirects: true
    ) { http in
      guard http.url == url else { return .reject(APIError.invalidResponse) }
      if http.statusCode == 403 {
        return .collectPrefix(maxBytes: 4_096)
      }
      do {
        try Self.checkStatus(http)
      } catch {
        return .reject(error)
      }
      guard http.mimeType?.lowercased() == "text/event-stream" else {
        return .reject(APIError.invalidResponse)
      }
      return .allow
    }
    switch opened {
    case .prefix(let http, let prefix):
      try Self.checkStatus(http, body: prefix)
      throw APIError.invalidResponse
    case .stream(let http, let chunks):
      if token != nil, let refreshedCookie = APIResourceCookie(response: http) {
        resourceCookies.capture(refreshedCookie)
      }
      let controlHeader = http.value(forHTTPHeaderField: "X-MoviePilot-Agent-Control")
      try await Self.consumeSSEChunks(chunks, controlHeader: controlHeader, yield: yield)
    }
  }

  /// 以原生分块切行消费 SSE 事件流，避免逐字节异步挂起并完整保留空行帧边界、CRLF 与跨块 UTF-8 多字节字符。
  private static func consumeSSEChunks(
    _ chunks: AsyncThrowingStream<Data, any Error>,
    controlHeader: String?,
    yield: (APISSEEvent) -> Void
  ) async throws {
    var currentEvent = "message"
    var dataLines: [String] = []
    var lineBuffer: [UInt8] = []
    lineBuffer.reserveCapacity(512)

    func flushFrame() {
      guard !dataLines.isEmpty else { return }
      let joined = dataLines.joined(separator: "\n")
      yield(APISSEEvent(event: currentEvent, data: joined, controlHeader: controlHeader))
      currentEvent = "message"
      dataLines.removeAll(keepingCapacity: true)
    }

    func processLineBytes(_ rawBytes: [UInt8]) {
      var bytesSlice = rawBytes[...]
      if bytesSlice.last == 0x0D {  // '\r'
        bytesSlice = bytesSlice.dropLast()
      }
      if bytesSlice.isEmpty {
        flushFrame()
        return
      }
      let line = String(decoding: bytesSlice, as: UTF8.self)
      if line.hasPrefix(":") {
        return
      } else if line.hasPrefix("event:") {
        currentEvent = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
      } else if line.hasPrefix("data:") {
        let value = String(line.dropFirst(5))
        dataLines.append(value.hasPrefix(" ") ? String(value.dropFirst()) : value)
      }
    }

    // 同步扫描每个原生网络分块中的换行符，彻底消除逐字节 await 开销同时保留全部 SSE 空行分隔符。
    for try await chunk in chunks {
      try Task.checkCancellation()
      var sliceStart = chunk.startIndex
      while let newlineIndex = chunk[sliceStart...].firstIndex(of: 0x0A) {
        if sliceStart < newlineIndex {
          lineBuffer.append(contentsOf: chunk[sliceStart..<newlineIndex])
        }
        processLineBytes(lineBuffer)
        lineBuffer.removeAll(keepingCapacity: true)
        sliceStart = chunk.index(after: newlineIndex)
      }
      if sliceStart < chunk.endIndex {
        lineBuffer.append(contentsOf: chunk[sliceStart..<chunk.endIndex])
      }
    }
    if !lineBuffer.isEmpty {
      processLineBytes(lineBuffer)
    }
    flushFrame()
  }

  /// 通过标准 `multipart/form-data` 上传文件/图片/音频至同源接口并解码标准响应包装。
  public func uploadMultipart<Value: Decodable & Sendable>(
    _ endpoint: APIEndpoint,
    fieldName: String = "file",
    fileName: String,
    mimeType: String,
    fileData: Data,
    formFields: [String: String] = [:],
    as type: Value.Type = Value.self
  ) async throws -> APIResult<Value> {
    try Task.checkCancellation()
    guard fileData.count <= AgentAttachmentContract.maximumBytes else {
      throw APIError.invalidEndpoint
    }
    let url = try endpoint.url(for: address)
    let boundary = "Boundary-\(UUID().uuidString)"
    var body = Data()
    for (k, v) in formFields {
      body.append(Data("--\(boundary)\r\n".utf8))
      body.append(Data("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n".utf8))
      body.append(Data("\(v)\r\n".utf8))
    }
    let safeFileName = fileName.replacingOccurrences(of: "\"", with: "_")
    body.append(Data("--\(boundary)\r\n".utf8))
    body.append(
      Data(
        "Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(safeFileName)\"\r\n"
          .utf8))
    body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
    body.append(fileData)
    body.append(Data("\r\n--\(boundary)--\r\n".utf8))

    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
      timeoutInterval: max(endpoint.timeout, 60))
    request.httpMethod = APIMethod.post.rawValue
    request.httpBody = body
    request.httpShouldHandleCookies = false
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue(
      "multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    request.setValue(currentLanguage.rawValue, forHTTPHeaderField: "X-MoviePilot-Locale")
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    applyAuthenticatedClientHeaders(to: &request)
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)

    do {
      let (data, raw) = try await session.data(for: request)
      try Task.checkCancellation()
      guard let http = raw as? HTTPURLResponse, http.url == url else {
        throw APIError.invalidResponse
      }
      try Self.checkStatus(http, body: data)
      let collection = try APICollectionMetadata(response: http)
      let value: Value
      switch endpoint.responseContract {
      case .envelope:
        value = try JSONDecoder().decode(APIEnvelope<Value>.self, from: data).value
      case .payload:
        value = try JSONDecoder().decode(type, from: data)
      case .eventStream, .plainText:
        throw APIError.invalidEndpoint
      }
      return APIResult(value: value, statusCode: http.statusCode, collection: collection)
    } catch let error as APIError {
      throw error
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as URLError {
      if error.code == .cancelled { throw CancellationError() }
      throw error.code == .timedOut ? APIError.timedOut : APIError.unavailable
    } catch {
      throw APIError.invalidResponse
    }
  }

  /// 获取或自动续签当前同源短效资源 Cookie（用于 WKWebView 加载 Vue 远程插件 ESM 模块时避免 401）。
  public func resolveResourceCookie() async throws -> APIExportedResourceCookie? {
    guard token != nil else { throw APIError.invalidCredential }
    let probe = try APIEndpoint(path: ["media", "source"])
    let target = try probe.url(for: address)
    let cookie = try await resourceCookies.resolve(for: target) {
      let refresh = try APIEndpoint(path: ["media", "source"])
      _ = try await self.request(refresh, as: [JSONValue].self)
    }
    guard let host = target.host, !host.isEmpty else { return nil }
    let parts = cookie.header.split(separator: "=", maxSplits: 1)
    guard parts.count == 2 else { return nil }
    return APIExportedResourceCookie(
      name: String(parts[0]),
      value: String(parts[1]),
      domain: host,
      path: cookie.path,
      expires: cookie.expires,
      isSecure: cookie.secure)
  }

  /// 供保真 JSON 解析器消费原始 payload；HTTP 边界与 typed API 相同，不猜测或跳过标准包装。
  public func requestPayload(_ endpoint: APIEndpoint) async throws -> APIResult<Data> {
    guard
      endpoint.responseContract == .payload || endpoint.responseContract == .eventStream
        || endpoint.responseContract == .plainText
    else {
      throw APIError.invalidEndpoint
    }
    let response = try await receive(endpoint)
    try Task.checkCancellation()
    return APIResult(
      value: response.data, statusCode: response.statusCode, collection: response.collection,
      canContinueAgentHistory: response.canContinueAgentHistory)
  }

  /// 图片代理只读取短效资源 Cookie；主令牌只用于先前的同源 JSON 请求或固定的续签读取。
  /// 当开启后端 `GLOBAL_IMAGE_CACHE` 时，公开外部图片直接路由至 `/api/v1/system/cache/image`（自动复用后端代理与磁盘缓存）。
  public func requestImage(
    _ sourceURL: URL,
    maximumWidth: Int? = nil,
    useCookies: Bool = false,
    proxy: Bool? = nil
  ) async throws -> APIImage {
    guard token != nil, Self.isValidImageSource(sourceURL),
      maximumWidth.map({ (1...2048).contains($0) }) ?? true
    else { throw token == nil ? APIError.invalidCredential : APIError.invalidEndpoint }
    let settings = imageSettings
    let rewrittenURL = APIImageSettings.rewriteImageSourceURL(
      sourceURL, settings: settings, maximumWidth: maximumWidth)
    guard Self.isValidImageSource(rewrittenURL) else { throw APIError.invalidEndpoint }
    let isBangumiProxied =
      settings.bangumiProxyEnable && APIImageSettings.isBangumiImageURL(sourceURL)
    let endpoint: APIEndpoint
    if settings.globalImageCache && !useCookies && proxy == nil && !isBangumiProxied
      && !APIImageSettings.isMediaServerImageURL(rewrittenURL)
    {
      endpoint = try APIEndpoint(
        path: ["system", "cache", "image"],
        query: [URLQueryItem(name: "url", value: rewrittenURL.absoluteString)],
        responseContract: .payload,
        maximumResponseBytes: APIImage.maximumBytes)
    } else {
      let useProxy: Bool
      if let proxy {
        useProxy = proxy
      } else if useCookies || APIImageSettings.isDoubanImageURL(rewrittenURL)
        || APIImageSettings.isInternalOrSameHost(rewrittenURL, serverHost: address.url.host)
      {
        useProxy = false
      } else if isBangumiProxied {
        useProxy = true
      } else {
        useProxy = settings.globalImageCache
      }
      var query = [
        URLQueryItem(name: "imgurl", value: rewrittenURL.absoluteString),
        URLQueryItem(name: "cache", value: settings.globalImageCache ? "true" : "false"),
      ]
      if useCookies {
        query.append(URLQueryItem(name: "use_cookies", value: "true"))
      }
      if let maximumWidth {
        query.append(URLQueryItem(name: "maxWidth", value: String(maximumWidth)))
      }
      endpoint = try APIEndpoint(
        path: ["system", "img", useProxy ? "1" : "0"],
        query: query,
        responseContract: .payload,
        maximumResponseBytes: APIImage.maximumBytes)
    }
    let target = try endpoint.url(for: address)
    try Task.checkCancellation()
    let refresh = try await resourceCookies.resolve(for: target) {
      let endpoint = try APIEndpoint(path: ["media", "source"])
      _ = try await self.request(endpoint, as: [JSONValue].self)
    }
    do {
      return try await receiveImage(endpoint, cookie: refresh)
    } catch APIError.unauthorized {
      resourceCookies.remove(refresh)
      throw APIError.unauthorized
    }
  }

  /// 按 Web `getDisplayImageUrl` 策略展示远程图片：
  /// - 开启 `GLOBAL_IMAGE_CACHE`（或豆瓣 / Bangumi 代理 / 媒体服务器 / 内网源）时直接从后端拉取；
  /// - 未开启 `GLOBAL_IMAGE_CACHE` 时，公开 HTTPS 图源优先由无凭据客户端直连加载，直连失败时回退至后端代理（`proxy=1, cache=false`）。
  public func requestDisplayImage(
    _ sourceURL: URL,
    maximumWidth: Int? = nil,
    useCookies: Bool = false
  ) async throws -> APIImage {
    guard token != nil, Self.isValidImageSource(sourceURL),
      maximumWidth.map({ (1...2048).contains($0) }) ?? true
    else { throw token == nil ? APIError.invalidCredential : APIError.invalidEndpoint }
    let settings = imageSettings
    if APIImageSettings.shouldLoadViaBackendFirst(
      sourceURL, settings: settings, useCookies: useCookies, serverHost: address.url.host)
    {
      do {
        return try await requestImage(
          sourceURL, maximumWidth: maximumWidth, useCookies: useCookies)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        // 插件页面等公开 HTTPS 外链图源在后端开启 GLOBAL_IMAGE_CACHE 但未加入 SECURITY_IMAGE_DOMAINS 时，
        // 后端代理会拒绝该域名；此处仅对无凭据公开 HTTPS 源回退至隔离直连会话加载。
        guard !useCookies,
          !APIImageSettings.isDoubanImageURL(sourceURL),
          !APIImageSettings.isInternalOrSameHost(sourceURL, serverHost: address.url.host),
          sourceURL.scheme?.lowercased() == "https"
        else { throw error }
        let fallbackURL = APIImageSettings.rewriteImageSourceURL(
          sourceURL, settings: settings, maximumWidth: maximumWidth)
        guard Self.isValidImageSource(fallbackURL) else { throw error }
        return try await receiveDirectExternalImage(fallbackURL, timeout: 10)
      }
    }
    let rewrittenURL = APIImageSettings.rewriteImageSourceURL(
      sourceURL, settings: settings, maximumWidth: maximumWidth)
    guard Self.isValidImageSource(rewrittenURL) else { throw APIError.invalidEndpoint }
    let fallbackProxy =
      !APIImageSettings.isDoubanImageURL(rewrittenURL)
      && !APIImageSettings.isInternalOrSameHost(rewrittenURL, serverHost: address.url.host)
    let directHost = rewrittenURL.host?.lowercased()
    if let directHost, directHostBreaker.shouldBypassDirect(for: directHost) {
      return try await requestImage(
        sourceURL, maximumWidth: maximumWidth, useCookies: false, proxy: fallbackProxy)
    }
    do {
      let image = try await receiveDirectExternalImage(rewrittenURL, timeout: 5)
      if let directHost { directHostBreaker.recordSuccess(for: directHost) }
      return image
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as APIError {
      if let directHost, error == .timedOut || error == .unavailable {
        directHostBreaker.recordFailure(for: directHost)
      }
      return try await requestImage(
        sourceURL, maximumWidth: maximumWidth, useCookies: false, proxy: fallbackProxy)
    } catch {
      if let directHost { directHostBreaker.recordFailure(for: directHost) }
      return try await requestImage(
        sourceURL, maximumWidth: maximumWidth, useCookies: false, proxy: fallbackProxy)
    }
  }

  /// 通过同源资源 Cookie 访问实时日志等受资源令牌保护的文本/流式端点；若资源 Cookie 过期则自动续签一次，不污染主登录态。
  public func requestResourcePayload(_ endpoint: APIEndpoint) async throws -> APIResult<Data> {
    guard token != nil,
      endpoint.responseContract == .payload || endpoint.responseContract == .plainText
        || endpoint.responseContract == .eventStream
    else { throw token == nil ? APIError.invalidCredential : APIError.invalidEndpoint }
    let target = try endpoint.url(for: address)
    try Task.checkCancellation()
    let cookie = try await resourceCookies.resolve(for: target) {
      let refreshEndpoint = try APIEndpoint(path: ["media", "source"])
      _ = try await self.request(refreshEndpoint, as: [JSONValue].self)
    }
    do {
      let response = try await receiveResourcePayload(endpoint, cookie: cookie)
      return APIResult(
        value: response.data, statusCode: response.statusCode, collection: response.collection)
    } catch APIError.unauthorized {
      resourceCookies.remove(cookie)
      let renewed = try await resourceCookies.resolve(for: target) {
        let refreshEndpoint = try APIEndpoint(path: ["media", "source"])
        _ = try await self.request(refreshEndpoint, as: [JSONValue].self)
      }
      let response = try await receiveResourcePayload(endpoint, cookie: renewed)
      return APIResult(
        value: response.data, statusCode: response.statusCode, collection: response.collection)
    }
  }

  /// 端点必须显式选择标准 envelope 或原始 payload；保留分页头而不修改列表。
  public func request<Value: Decodable & Sendable>(
    _ endpoint: APIEndpoint, as type: Value.Type = Value.self
  ) async throws -> APIResult<Value> {
    let response = try await receive(endpoint)
    let value: Value
    do {
      switch endpoint.responseContract {
      case .envelope:
        value = try JSONDecoder().decode(APIEnvelope<Value>.self, from: response.data).value
      case .payload:
        value = try JSONDecoder().decode(type, from: response.data)
      case .eventStream, .plainText:
        throw APIError.invalidEndpoint
      }
    } catch let error as APIError {
      throw error
    } catch {
      throw APIError.invalidResponse
    }
    try Task.checkCancellation()
    return APIResult(
      value: value, statusCode: response.statusCode, collection: response.collection)
  }

  /// 只验证无返回值的动作已被接受；不把异步任务的 HTTP 成功视为业务执行结束。
  public func perform(_ endpoint: APIEndpoint) async throws {
    let response = try await receive(endpoint)
    try Task.checkCancellation()
    if response.statusCode == 204 || endpoint.method == .head { return }
    do {
      switch endpoint.responseContract {
      case .envelope:
        _ = try JSONDecoder().decode(APIEnvelope<JSONValue>.self, from: response.data)
      case .payload:
        _ = try JSONDecoder().decode(JSONValue.self, from: response.data)
      case .eventStream, .plainText:
        break
      }
    } catch let error as APIError {
      throw error
    } catch {
      throw APIError.invalidResponse
    }
    try Task.checkCancellation()
  }

  /// 读取时限制大小；任何状态都不重试，任何重定向都不继续发送身份。
  private func receive(_ endpoint: APIEndpoint) async throws -> APIHTTPResponse {
    try Task.checkCancellation()
    let url = try endpoint.url(for: address)
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
      timeoutInterval: endpoint.timeout)
    request.httpMethod = endpoint.method.rawValue
    request.httpBody = endpoint.body
    request.httpShouldHandleCookies = false
    let acceptHeader: String =
      switch endpoint.responseContract {
      case .eventStream: "text/event-stream"
      case .plainText: "text/plain"
      case .envelope, .payload: "application/json"
      }
    request.setValue(acceptHeader, forHTTPHeaderField: "Accept")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    request.setValue(currentLanguage.rawValue, forHTTPHeaderField: "X-MoviePilot-Locale")
    if endpoint.body != nil {
      request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    }
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    applyAuthenticatedClientHeaders(to: &request)
    if endpoint.agentHistoryV2 {
      request.setValue("2", forHTTPHeaderField: "X-MoviePilot-Agent-History")
    }
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    do {
      let fetched = try await BoundedHTTPTransfer.fetch(
        session: session,
        request: request,
        refuseRedirects: true
      ) { http in
        guard http.url == url else { return .reject(APIError.invalidResponse) }
        if http.statusCode == 403 {
          return .allowPrefix(maxBytes: 4_096)
        }
        do {
          try Self.checkStatus(http)
        } catch {
          return .reject(error)
        }
        if endpoint.agentHistoryV2 {
          guard http.value(forHTTPHeaderField: "X-MoviePilot-Agent-History") == "2" else {
            return .reject(APIError.invalidResponse)
          }
        }
        let hasBody = http.statusCode != 204 && endpoint.method != .head
        if hasBody {
          guard let mime = http.mimeType?.lowercased() else {
            return .reject(APIError.invalidResponse)
          }
          if !Self.mimeMatches(mime, contract: endpoint.responseContract) {
            if mime == "text/html" {
              return .allowPrefix(maxBytes: 4_096)
            }
            return .reject(APIError.invalidResponse)
          }
        }
        return .allow(maxBytes: endpoint.maximumResponseBytes)
      }
      let http = fetched.response
      let data = fetched.data
      if http.statusCode == 403 {
        try Self.checkStatus(http, body: data)
      }
      let hasBody = http.statusCode != 204 && endpoint.method != .head
      if hasBody, let mime = http.mimeType?.lowercased(),
        !Self.mimeMatches(mime, contract: endpoint.responseContract)
      {
        if mime == "text/html",
          CloudflareAccessProtocol.detectChallenge(
            response: http, bodyData: data, requestURL: url
          ).isChallenge
        {
          throw APIError.cloudflareAccessRequired
        }
        throw APIError.invalidResponse
      }
      try Task.checkCancellation()
      let collection = try APICollectionMetadata(response: http)
      if token != nil, endpoint.method == .get, let cookie = APIResourceCookie(response: http) {
        resourceCookies.capture(cookie)
      }
      return APIHTTPResponse(
        data: data, statusCode: http.statusCode, collection: collection,
        canContinueAgentHistory: http.value(forHTTPHeaderField: "X-MoviePilot-Agent-Continue")
          == "1")
    } catch let error as APIError {
      throw error
    } catch BoundedHTTPError.responseTooLarge {
      throw APIError.responseTooLarge
    } catch BoundedHTTPError.invalidResponse {
      throw APIError.invalidResponse
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as URLError {
      if error.code == .cancelled { throw CancellationError() }
      throw error.code == .timedOut ? APIError.timedOut : APIError.unavailable
    } catch {
      throw APIError.unavailable
    }
  }

  /// 全部已认证 API 请求附带客户端设备上下文头，供服务端向媒体服务器声明真实设备身份；不覆盖调用方已设同名头。
  private func applyAuthenticatedClientHeaders(to request: inout URLRequest) {
    guard token != nil, !clientHeaders.isEmpty else { return }
    for (key, value) in clientHeaders where request.value(forHTTPHeaderField: key) == nil {
      request.setValue(value, forHTTPHeaderField: key)
    }
  }

  /// 校验响应 MIME 类型是否符合端点声明的契约。
  private static func mimeMatches(_ mime: String, contract: APIResponseContract) -> Bool {
    switch contract {
    case .eventStream: mime == "text/event-stream"
    case .plainText: mime == "text/plain"
    case .envelope, .payload:
      mime == "application/json" || (mime.hasPrefix("application/") && mime.hasSuffix("+json"))
    }
  }

  /// 只向已校验的 MoviePilot API 地址发请求，并以流式方式限制资源文本响应大小。
  private func receiveResourcePayload(
    _ endpoint: APIEndpoint, cookie: APIResourceCookie
  ) async throws -> APIHTTPResponse {
    try Task.checkCancellation()
    let url = try endpoint.url(for: address)
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
      timeoutInterval: endpoint.timeout)
    request.httpMethod = endpoint.method.rawValue
    request.httpShouldHandleCookies = false
    let acceptHeader: String =
      switch endpoint.responseContract {
      case .eventStream: "text/event-stream"
      case .plainText: "text/plain"
      case .envelope, .payload: "*/*"
      }
    request.setValue(acceptHeader, forHTTPHeaderField: "Accept")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    request.setValue(currentLanguage.rawValue, forHTTPHeaderField: "X-MoviePilot-Locale")
    request.setValue(cookie.header, forHTTPHeaderField: "Cookie")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    do {
      let fetched = try await BoundedHTTPTransfer.fetch(
        session: session,
        request: request,
        refuseRedirects: true
      ) { http in
        guard http.url == url else { return .reject(APIError.invalidResponse) }
        if http.statusCode == 403 {
          return .allowPrefix(maxBytes: 4_096)
        }
        do {
          try Self.checkStatus(http)
        } catch {
          return .reject(error)
        }
        return .allow(maxBytes: endpoint.maximumResponseBytes)
      }
      let http = fetched.response
      if http.statusCode == 403 {
        try Self.checkStatus(http, body: fetched.data)
      }
      try Task.checkCancellation()
      let collection = try APICollectionMetadata(response: http)
      return APIHTTPResponse(
        data: fetched.data, statusCode: http.statusCode, collection: collection,
        canContinueAgentHistory: http.value(forHTTPHeaderField: "X-MoviePilot-Agent-Continue")
          == "1")
    } catch let error as APIError {
      throw error
    } catch BoundedHTTPError.responseTooLarge {
      throw APIError.responseTooLarge
    } catch BoundedHTTPError.invalidResponse {
      throw APIError.invalidResponse
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as URLError {
      if error.code == .cancelled { throw CancellationError() }
      throw error.code == .timedOut ? APIError.timedOut : APIError.unavailable
    } catch {
      throw APIError.unavailable
    }
  }

  /// 只向已校验的 MoviePilot API 地址发请求，并以流式方式限制图片响应大小。
  private func receiveImage(_ endpoint: APIEndpoint, cookie: APIResourceCookie) async throws
    -> APIImage
  {
    try Task.checkCancellation()
    let url = try endpoint.url(for: address)
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
      timeoutInterval: endpoint.timeout)
    request.httpMethod = APIMethod.get.rawValue
    request.httpShouldHandleCookies = false
    request.setValue(
      "image/avif, image/webp, image/apng, image/jpeg, image/png, image/*;q=0.8",
      forHTTPHeaderField: "Accept")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    request.setValue(currentLanguage.rawValue, forHTTPHeaderField: "X-MoviePilot-Locale")
    request.setValue(cookie.header, forHTTPHeaderField: "Cookie")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    do {
      let fetched = try await BoundedHTTPTransfer.fetch(
        session: imageSession,
        request: request,
        refuseRedirects: true
      ) { http in
        guard http.url == url else { return .reject(APIError.invalidResponse) }
        if http.statusCode == 403 {
          return .allowPrefix(maxBytes: 4_096)
        }
        do {
          try Self.checkStatus(http)
        } catch {
          return .reject(error)
        }
        let rawContentType = http.value(forHTTPHeaderField: "Content-Type") ?? http.mimeType ?? ""
        guard APIImage.isSupportedMIMEType(rawContentType) else {
          return .reject(APIError.invalidResponse)
        }
        return .allow(maxBytes: endpoint.maximumResponseBytes)
      }
      let http = fetched.response
      if http.statusCode == 403 {
        try Self.checkStatus(http, body: fetched.data)
      }
      let rawContentType = http.value(forHTTPHeaderField: "Content-Type") ?? http.mimeType ?? ""
      let mimeType = APIImage.normalizedMIMEType(rawContentType)
      try Task.checkCancellation()
      return try APIImage(data: fetched.data, mimeType: mimeType)
    } catch let error as APIError {
      throw error
    } catch BoundedHTTPError.responseTooLarge {
      throw APIError.responseTooLarge
    } catch BoundedHTTPError.invalidResponse {
      throw APIError.invalidResponse
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as URLError {
      if error.code == .cancelled { throw CancellationError() }
      throw error.code == .timedOut ? APIError.timedOut : APIError.unavailable
    } catch {
      throw APIError.unavailable
    }
  }

  /// 使用无 Cookie、无身份头的隔离临时会话分块直连获取公开 HTTPS 图源，严格校验图片 MIME 与 8 MiB 上限。
  private func receiveDirectExternalImage(_ url: URL, timeout: TimeInterval = 5) async throws
    -> APIImage
  {
    try Task.checkCancellation()
    guard url.scheme?.lowercased() == "https" else { throw APIError.invalidEndpoint }
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    request.httpMethod = APIMethod.get.rawValue
    request.httpShouldHandleCookies = false
    request.setValue(
      "image/avif, image/webp, image/apng, image/jpeg, image/png, image/*;q=0.8",
      forHTTPHeaderField: "Accept")
    do {
      let fetched = try await BoundedHTTPTransfer.fetch(
        session: directExternalImageSession,
        request: request,
        refuseRedirects: false
      ) { http in
        guard (200..<300).contains(http.statusCode) else {
          return .reject(APIError.invalidResponse)
        }
        let rawContentType = http.value(forHTTPHeaderField: "Content-Type") ?? http.mimeType ?? ""
        guard APIImage.isSupportedMIMEType(rawContentType) else {
          return .reject(APIError.invalidResponse)
        }
        return .allow(maxBytes: APIImage.maximumBytes)
      }
      let rawContentType =
        fetched.response.value(forHTTPHeaderField: "Content-Type") ?? fetched.response.mimeType
        ?? ""
      let mimeType = APIImage.normalizedMIMEType(rawContentType)
      try Task.checkCancellation()
      return try APIImage(data: fetched.data, mimeType: mimeType)
    } catch let error as APIError {
      throw error
    } catch BoundedHTTPError.responseTooLarge {
      throw APIError.responseTooLarge
    } catch BoundedHTTPError.invalidResponse {
      throw APIError.invalidResponse
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as URLError {
      if error.code == .cancelled { throw CancellationError() }
      throw error.code == .timedOut ? APIError.timedOut : APIError.unavailable
    } catch {
      throw APIError.unavailable
    }
  }

  /// 图片源仅作为后端代理的输入，拒绝非 HTTP(S)、凭据、片段和超长 URL。
  private static func isValidImageSource(_ url: URL) -> Bool {
    guard url.absoluteString.utf8.count <= 16_384,
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
      let host = components.host, !host.isEmpty,
      components.user == nil, components.password == nil, components.fragment == nil
    else { return false }
    return true
  }

  /// 判断 HTTP 403 错误体是否属于 MoviePilot 旧版/重启后返回的 JWT 令牌校验失败；绝不向上层暴露原始正文。
  public static func isTokenInvalidForbiddenBody(_ data: Data) -> Bool {
    guard !data.isEmpty, data.count <= 8_192,
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return false }
    let candidates = [object["detail"] as? String, object["message"] as? String].compactMap { $0 }
    guard !candidates.isEmpty else { return false }
    let markers = [
      "token校验不通过",
      "token not found",
      "could not validate credentials",
      "invalid token",
      "token expired",
      "signature verification failed",
      "not authenticated",
      "令牌无效",
      "无效令牌",
      "令牌已过期",
    ]
    return candidates.contains { raw in
      let lowered = raw.lowercased()
      return markers.contains { lowered.contains($0) }
    }
  }

  /// 只投影状态码，不保留可能含有敏感数据的错误正文或 Location；兼容识别 Cloudflare Access 拦截与 403 令牌失效载荷。
  private static func checkStatus(_ response: HTTPURLResponse, body: Data? = nil) throws {
    if let url = response.url,
      CloudflareAccessProtocol.detectChallenge(response: response, bodyData: body, requestURL: url)
        .isChallenge
    {
      throw APIError.cloudflareAccessRequired
    }
    switch response.statusCode {
    case 200..<300: break
    case 300..<400: throw APIError.redirectRefused
    case 401: throw APIError.unauthorized
    case 403:
      if let body, isTokenInvalidForbiddenBody(body) {
        throw APIError.unauthorized
      }
      throw APIError.forbidden
    case 404: throw APIError.notFound
    case 429:
      throw APIError.rateLimited(
        retryAfter: retryAfter(response.value(forHTTPHeaderField: "Retry-After")))
    default: throw APIError.httpStatus(response.statusCode)
    }
  }

  /// 接受标准秒数或 HTTP 日期；只供 UI 展示等待提示，客户端从不据此自动重发。
  public static func retryAfter(_ value: String?, now: Date = Date()) -> TimeInterval? {
    guard let value else { return nil }
    if !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
      let seconds = Double(value), seconds.isFinite
    {
      return seconds
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
    formatter.isLenient = false
    guard let date = formatter.date(from: value) else { return nil }
    return max(0, date.timeIntervalSince(now))
  }
}

/// 资源 Cookie 只从本客户端同源响应提取，只供固定图片端点使用；服务器仍验证签名。
private struct APIResourceCookie: Equatable, Sendable {
  let header: String
  let path: String
  let expires: Date
  let secure: Bool

  /// MoviePilot 以配置的项目名签发 host-only、HttpOnly JWT；只接收唯一的资源 Cookie。
  init?(response: HTTPURLResponse) {
    guard let url = response.url, let host = url.host?.lowercased(),
      let raw = response.value(forHTTPHeaderField: "Set-Cookie"), raw.utf8.count <= 16_384
    else { return nil }
    let candidates = Self.cookieFields(raw).filter { field in
      field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first?
        .trimmingCharacters(in: .whitespaces) == "MoviePilot"
    }
    guard candidates.count == 1, let candidate = candidates.first,
      !candidate.split(separator: ";").dropFirst().contains(where: {
        $0.split(separator: "=", maxSplits: 1).first?
          .trimmingCharacters(in: .whitespaces).lowercased() == "domain"
      })
    else { return nil }
    let cookies = HTTPCookie.cookies(
      withResponseHeaderFields: ["Set-Cookie": String(candidate)], for: url)
    guard cookies.count == 1, let cookie = cookies.first, cookie.isHTTPOnly,
      cookie.domain.lowercased() == host,
      cookie.name == "MoviePilot",
      cookie.name.utf8.allSatisfy({ Self.tokenByte($0) }),
      let expiration = Self.expiration(cookie.value), expiration > Date()
    else { return nil }
    header = "\(cookie.name)=\(cookie.value)"
    path = cookie.path
    expires = min(expiration, cookie.expiresDate ?? expiration)
    secure = cookie.isSecure
  }

  /// Foundation 可能合并多行 Set-Cookie；仅在引号外、下一个 cookie-pair 之前分隔。
  /// Expires 的星期后逗号不是分隔符，不要让其他 Cookie 的属性影响资源凭据。
  private static func cookieFields(_ raw: String) -> [Substring] {
    let boundary = #/"[^"]*"|,(?=[ \t]*[!#$%&'*+\-.^_`|~0-9A-Za-z]+[ \t]*=)/#
    var start = raw.startIndex
    var fields: [Substring] = []
    for match in raw.matches(of: boundary) where raw[match.range.lowerBound] == "," {
      fields.append(raw[start..<match.range.lowerBound])
      start = match.range.upperBound
    }
    fields.append(raw[start...])
    return fields
  }

  /// 暂存的作用域不能超过 Set-Cookie 声明，即使反向代理重写了 Path。
  func isValid(for url: URL) -> Bool {
    expires > Date() && (!secure || url.scheme == "https")
      && (url.path == path || url.path.hasPrefix(path.hasSuffix("/") ? path : path + "/"))
  }

  /// Base64URL 字节集同时用于限制项目名与 JWT，不能把任何控制字符拼入请求头。
  private static func tokenByte(_ byte: UInt8) -> Bool {
    (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
      || byte == 45 || byte == 95
  }

  /// 用声明区分资源/登录令牌并限制缓存寿命；这里不把 JWT 当作已验证的用户身份。
  private static func expiration(_ value: String) -> Date? {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy(tokenByte) })
    else { return nil }
    var payload = parts[1].replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    payload += String(repeating: "=", count: (4 - payload.utf8.count % 4) % 4)
    guard let data = Data(base64Encoded: payload),
      let claims = try? JSONDecoder().decode(Claims.self, from: data), claims.purpose == "resource",
      claims.exp.isFinite
    else { return nil }
    return Date(timeIntervalSince1970: claims.exp)
  }

  /// 只读取期限和用途，不消费服务的身份、角色或权限声明。
  private struct Claims: Decodable {
    let purpose: String
    let exp: Double
  }
}

/// 每个 APIClient 独占的内存凭据；同一时间最多一个资源 Cookie 刷新请求。
private final class APIResourceCookieStore: @unchecked Sendable {
  private let lock = NSLock()
  private var cookie: APIResourceCookie?
  private var refresh: Task<Void, any Error>?
  private var active = true

  /// 只接受仍有效的新响应，避免并行旧响应缩短缓存寿命。
  func capture(_ value: APIResourceCookie) {
    lock.withLock {
      guard active, value.expires >= (cookie?.expires ?? .distantPast) else { return }
      cookie = value
    }
  }

  /// 资源 401 只清除实际使用的 Cookie；并行新响应已经签发的 Cookie 保留。
  func remove(_ value: APIResourceCookie) {
    lock.withLock { if cookie == value { cookie = nil } }
  }

  /// 会话取消同步销毁资源 Cookie 并阻止在途响应再次写入。
  func cancel() {
    lock.withLock {
      active = false
      cookie = nil
      refresh?.cancel()
      refresh = nil
    }
  }

  /// 优先复用被动取得的 Cookie；无可用 Cookie 时合并并行图片的续签读取。
  func resolve(for url: URL, refresh operation: @escaping @Sendable () async throws -> Void)
    async throws -> APIResourceCookie
  {
    let pending = try lock.withLock { () throws -> (APIResourceCookie?, Task<Void, any Error>?) in
      guard active else { throw CancellationError() }
      if let cookie, cookie.isValid(for: url) { return (cookie, nil) }
      if let refresh { return (nil, refresh) }
      let task = Task {
        defer { finishRefresh() }
        try await operation()
      }
      refresh = task
      return (nil, task)
    }
    if let cookie = pending.0 { return cookie }
    try await pending.1?.value
    try Task.checkCancellation()
    return try lock.withLock {
      guard active else { throw CancellationError() }
      guard let cookie, cookie.isValid(for: url) else { throw APIError.unauthorized }
      return cookie
    }
  }

  /// 无论续签结果如何都释放共享任务，后续请求可按当前会话状态重新获取。
  private func finishRefresh() { lock.withLock { refresh = nil } }
}

/// 内部响应不包含 URL、认证头或所有响应头，避免错误路径意外记录身份。
private struct APIHTTPResponse {
  let data: Data
  let statusCode: Int
  let collection: APICollectionMetadata
  let canContinueAgentHistory: Bool
}

/// 通用 JSON API 不需要跟随重定向；媒体流等特例由专用客户端明确处理。
private final class APIRedirectGuard: NSObject, URLSessionTaskDelegate {
  /// 同源重定向也拒绝，避免把主令牌发送到未声明的端点路径。
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
