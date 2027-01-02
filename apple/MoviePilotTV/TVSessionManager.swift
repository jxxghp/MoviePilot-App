import CoreImage
import CoreImage.CIFilterBuiltins
import Darwin
import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import Network
import SwiftUI
import UIKit

/// TV 端会话、多账号管理、局域网实例发现与手机扫码配对中心。
/// 安全边界：
/// - 登录令牌只写入 Keychain（复用 `TokenStore`），绝不写入 `UserDefaults` 或日志；
/// - 局域网扫码配对服务仅监听随机临时端口并使用一次性 6 位配对码 + 令牌，配对成功或离页立即关闭。
@MainActor
final class TVSessionManager: ObservableObject {
  static let shared = TVSessionManager()

  private let accountsKey = "moviepilot.tv.accounts.v1"
  private let activeAccountKey = "moviepilot.tv.activeAccount.v1"
  private let tokenStore = TokenStore()

  @Published private(set) var accounts: [TVSavedAccount] = []
  @Published private(set) var activeAccount: TVSavedAccount?
  @Published private(set) var activeToken: String?
  @Published private(set) var imageSettings: APIImageSettings = APIImageSettings()
  private(set) var resourceCookieHeader: String?
  private var loadedImageSettingsServers: Set<String> = []
  private var inFlightImageSettingsTasks: [String: Task<APIImageSettings, Never>] = [:]
  private var inFlightResourceCookieTask: Task<String?, Never>?
  @Published private(set) var isShowingProfileSwitcher = false
  @Published private(set) var isLoggingIn = false
  @Published var loginError: String?

  // 局域网发现
  @Published private(set) var discoveredInstances: [TVDiscoveredInstance] = []
  @Published private(set) var isScanningLAN = false
  private var bonjourBrowser: NWBrowser?
  private var bonjourConnections: [NWEndpoint: NWConnection] = [:]
  private var scanTask: Task<Void, Never>?

  // 扫码配对
  @Published private(set) var pairingURLString: String?
  @Published private(set) var pairingCode: String = ""
  @Published private(set) var pairingQRImage: UIImage?
  @Published private(set) var pairingSecondsLeft: Int = 300
  @Published private(set) var pairingStatusMessage: String?
  private var pairingListener: NWListener?
  private var pairingToken: String = ""
  private var pairingTimer: Timer?

  var activeServerAddress: ServerAddress? {
    guard let url = activeAccount?.serverURL else { return nil }
    return try? ServerAddress(url)
  }

  var activeOrigin: WebOrigin? {
    activeServerAddress?.origin
  }

  /// 实例的证书偏好只适用于同源代理，第三方 STRM 和媒体服务器仍使用系统校验。
  func allowsPlaybackTrust(for url: URL) -> Bool {
    guard let origin = activeOrigin, WebOrigin(url: url) == origin else { return false }
    return TVPreferencesStore.shared.allowSelfSignedTLS
  }

  var isAuthenticated: Bool {
    activeAccount != nil && activeToken?.isEmpty == false && activeServerAddress != nil
  }

  /// 当前活跃实例的全局图片配置是否已完成至少一次后端同步，供 `TVRemoteImage` 同步命中内存缓存。
  var hasLoadedImageSettingsForActiveServer: Bool {
    guard let serverURL = activeAccount?.serverURL, !serverURL.isEmpty else { return false }
    return loadedImageSettingsServers.contains(serverURL)
  }

  /// 启动或登录切换后预热当前实例的同源短效资源 Cookie，避免首屏全部图片首次请求齐撞 401。
  @discardableResult
  func ensureResourceCookieLoaded() async -> String? {
    guard let address = activeServerAddress, let token = activeToken, !token.isEmpty else {
      return nil
    }
    if let existing = currentResourceCookieHeader(for: address.url), !existing.isEmpty {
      return existing
    }
    return await refreshResourceCookie(for: address, token: token)
  }

  private init() {
    restoreAccounts()
  }

  private func restoreAccounts() {
    if let data = UserDefaults.standard.data(forKey: accountsKey),
      let decoded = try? JSONDecoder().decode([TVSavedAccount].self, from: data)
    {
      accounts = decoded.sorted { $0.lastUsedAt > $1.lastUsedAt }
    }
    if let rawID = UserDefaults.standard.string(forKey: activeAccountKey),
      let uuid = UUID(uuidString: rawID),
      let matched = accounts.first(where: { $0.id == uuid }),
      let token = tokenStore.read(uuid), !token.isEmpty
    {
      activeAccount = matched
      activeToken = token
      imageSettings = loadPersistedImageSettings(for: matched.serverURL)
    }
  }

  private func persistAccounts() {
    if let data = try? JSONEncoder().encode(accounts) {
      UserDefaults.standard.set(data, forKey: accountsKey)
    }
    if let id = activeAccount?.id {
      UserDefaults.standard.set(id.uuidString, forKey: activeAccountKey)
    } else {
      UserDefaults.standard.removeObject(forKey: activeAccountKey)
    }
  }

  // MARK: - 规范化地址 & 登录

  /// 标准化用户输入的服务地址（支持裸主机名、局域网 IP 和部署子路径）。
  static func normalizeServerURL(_ raw: String) -> String {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.hasSuffix("/") { trimmed.removeLast() }
    if trimmed.isEmpty { return "" }
    if !trimmed.contains("://") {
      if trimmed.hasPrefix("127.") || trimmed.hasPrefix("192.168.") || trimmed.hasPrefix("10.")
        || trimmed.hasPrefix("172.") || trimmed.hasPrefix("localhost")
        || trimmed.lowercased().contains(".local")
      {
        trimmed = "http://" + trimmed
      } else {
        trimmed = "https://" + trimmed
      }
    }
    return trimmed
  }

  func updateResourceCookie(from response: HTTPURLResponse, url: URL) {
    if let raw = response.value(forHTTPHeaderField: "Set-Cookie"), !raw.isEmpty {
      let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": raw], for: url)
      if !cookies.isEmpty {
        resourceCookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        for c in cookies { HTTPCookieStorage.shared.setCookie(c) }
        return
      }
      let firstPair = raw.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
      if firstPair.contains("=") {
        resourceCookieHeader = firstPair.trimmingCharacters(in: .whitespacesAndNewlines)
        return
      }
    }
    if let stored = HTTPCookieStorage.shared.cookies(for: url), !stored.isEmpty {
      resourceCookieHeader = stored.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }
  }

  func currentResourceCookieHeader(for url: URL) -> String? {
    if let cached = resourceCookieHeader, !cached.isEmpty { return cached }
    if let stored = HTTPCookieStorage.shared.cookies(for: url), !stored.isEmpty {
      let header = stored.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
      resourceCookieHeader = header
      return header
    }
    return nil
  }

  /// 按当前实例刷新并去重资源 Cookie，供同源图片代理与缓存接口在 401 时自动续签。
  @discardableResult
  func refreshResourceCookie(for address: ServerAddress, token: String) async -> String? {
    guard !token.isEmpty, activeToken == token, activeOrigin == address.origin else {
      return nil
    }
    if let running = inFlightResourceCookieTask {
      return await running.value
    }
    let expectedOrigin = address.origin
    let task = Task<String?, Never> { @MainActor in
      defer { self.inFlightResourceCookieTask = nil }
      let url = address.url.appendingPathComponent("api/v1/media/source")
      var req = URLRequest(
        url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
      req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &req, for: address)
      guard let (_, response) = try? await TVNetworkSession.shared.data(for: req),
        let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
        self.activeToken == token, self.activeOrigin == expectedOrigin
      else {
        return nil
      }
      self.updateResourceCookie(from: http, url: url)
      return self.currentResourceCookieHeader(for: url)
    }
    inFlightResourceCookieTask = task
    return await task.value
  }

  // MARK: - 全局图片缓存与自定义图源域名同步

  private func imageSettingsDefaultsKey(for serverURL: String) -> String {
    let encoded =
      serverURL.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? serverURL
    return "moviepilot.tv.globalImageSettings.v1.\(encoded)"
  }

  private func loadPersistedImageSettings(for serverURL: String) -> APIImageSettings {
    guard let data = UserDefaults.standard.data(forKey: imageSettingsDefaultsKey(for: serverURL)),
      let decoded = try? JSONDecoder().decode(APIImageSettings.self, from: data)
    else {
      return APIImageSettings()
    }
    return decoded
  }

  private func persistImageSettings(_ settings: APIImageSettings, for serverURL: String) {
    if let data = try? JSONEncoder().encode(settings) {
      UserDefaults.standard.set(data, forKey: imageSettingsDefaultsKey(for: serverURL))
    }
  }

  /// 解析 `/api/v1/system/global` 返回的全局图片配置，兼容 `{"data": {...}}` 外层封装与扁平对象。
  static func parseImageSettings(from data: Data, fallback: APIImageSettings) -> APIImageSettings {
    struct Payload: Decodable {
      let globalImageCache: Bool?
      let tmdbImageDomain: String?
      let bangumiProxyEnable: Bool?
      let bangumiImageDomain: String?

      enum CodingKeys: String, CodingKey {
        case globalImageCache = "GLOBAL_IMAGE_CACHE"
        case tmdbImageDomain = "TMDB_IMAGE_DOMAIN"
        case bangumiProxyEnable = "BANGUMI_PROXY_ENABLE"
        case bangumiImageDomain = "BANGUMI_IMAGE_DOMAIN"
      }
    }
    struct Envelope: Decodable {
      let data: Payload?
    }
    let decoder = JSONDecoder()
    let payload: Payload?
    if let envelope = try? decoder.decode(Envelope.self, from: data), let inner = envelope.data {
      payload = inner
    } else {
      payload = try? decoder.decode(Payload.self, from: data)
    }
    guard let payload else { return fallback }
    return APIImageSettings(
      globalImageCache: payload.globalImageCache ?? fallback.globalImageCache,
      tmdbImageDomain: payload.tmdbImageDomain ?? fallback.tmdbImageDomain,
      bangumiProxyEnable: payload.bangumiProxyEnable ?? fallback.bangumiProxyEnable,
      bangumiImageDomain: payload.bangumiImageDomain ?? fallback.bangumiImageDomain
    )
  }

  /// 确保当前实例至少同步一次 `/api/v1/system/global?token=moviepilot` 中的全局图片配置，并发请求自动合并等待。
  @discardableResult
  func ensureImageSettingsLoaded(force: Bool = false) async -> APIImageSettings {
    guard let serverURL = activeAccount?.serverURL, !serverURL.isEmpty,
      let address = activeServerAddress
    else {
      return imageSettings
    }
    if !force && loadedImageSettingsServers.contains(serverURL) {
      return imageSettings
    }
    if !force, let running = inFlightImageSettingsTasks[serverURL] {
      return await running.value
    }
    let baseline = imageSettings
    let task = Task<APIImageSettings, Never> { @MainActor in
      defer { self.inFlightImageSettingsTasks.removeValue(forKey: serverURL) }
      var comps = URLComponents(
        url: address.url.appendingPathComponent("api/v1/system/global"),
        resolvingAgainstBaseURL: false
      )
      comps?.queryItems = [URLQueryItem(name: "token", value: "moviepilot")]
      guard let url = comps?.url else { return baseline }
      var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
      req.setValue("application/json", forHTTPHeaderField: "Accept")
      CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &req, for: address)
      guard let (data, response) = try? await TVNetworkSession.shared.data(for: req),
        let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
        self.activeAccount?.serverURL == serverURL
      else {
        return baseline
      }
      let resolved = Self.parseImageSettings(from: data, fallback: baseline)
      self.loadedImageSettingsServers.insert(serverURL)
      if self.imageSettings != resolved {
        self.imageSettings = resolved
        TVImageCache.shared.removeAll()
      }
      self.persistImageSettings(resolved, for: serverURL)
      return resolved
    }
    inFlightImageSettingsTasks[serverURL] = task
    return await task.value
  }

  /// 从手机配对 JSON 载荷中解析可选的 Cloudflare Access 令牌（兼容 `cf_access_token` 与 `cf-access-token` 字段）。
  nonisolated static func parsePairingCloudflareToken(from payload: [String: Any]) -> String? {
    let candidates = [
      payload["cf-access-token"] as? String,
      payload["cf_access_token"] as? String,
      payload["cfAccessToken"] as? String,
    ]
    for raw in candidates {
      if let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty {
        return clean
      }
    }
    return nil
  }

  /// 将配对收到的 Cloudflare Access 令牌按规范化源键持久化到 Keychain 注册表。
  func storeCloudflareAccessToken(_ token: String?, for address: ServerAddress) {
    guard let clean = token?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty else {
      return
    }
    let origin = CloudflareAccessProtocol.normalizedOriginKey(for: address)
    let session = CloudflareAccessSession(
      serverOrigin: origin,
      accessToken: clean,
      clientId: "tv-paired",
      tokenEndpoint: ""
    )
    CloudflareAccessCredentialRegistry.shared.store(session, persist: true)
  }

  /// 读取当前活跃实例对应的 Cloudflare Access 令牌，供播放器代理与外挂字幕同源透传。
  func activeCloudflareAccessToken(for targetURL: URL) -> String? {
    guard let address = activeServerAddress, address.contains(targetURL) else { return nil }
    return CloudflareAccessCredentialRegistry.shared.accessToken(for: address)
  }

  /// 使用账号密码直连 `POST /api/v1/login/access-token` 登录并保存到 Keychain。
  @discardableResult
  func login(
    serverURL: String,
    username: String,
    password: String,
    cfAccessToken: String? = nil
  ) async -> Bool {
    let normalized = Self.normalizeServerURL(serverURL)
    let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty, let address = try? ServerAddress(normalized) else {
      loginError = "请输入有效的 MoviePilot 服务地址（如 http://192.168.1.20:3000）"
      return false
    }
    guard !cleanUser.isEmpty, !password.isEmpty else {
      loginError = "请输入用户名和密码"
      return false
    }

    isLoggingIn = true
    loginError = nil
    defer { isLoggingIn = false }

    do {
      let tokenURL = address.url.appendingPathComponent("api/v1/login/access-token")
      var req = URLRequest(url: tokenURL)
      req.httpMethod = "POST"
      req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
      if let cleanCF = cfAccessToken?.trimmingCharacters(in: .whitespacesAndNewlines),
        !cleanCF.isEmpty
      {
        req.setValue(cleanCF, forHTTPHeaderField: "cf-access-token")
      } else {
        CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &req, for: address)
      }
      let formItems = [
        URLQueryItem(name: "username", value: cleanUser),
        URLQueryItem(name: "password", value: password),
      ]
      var comps = URLComponents()
      comps.queryItems = formItems
      req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

      let httpSession = TVNetworkSession.makeEphemeral()
      defer { httpSession.finishTasksAndInvalidate() }
      let (data, response) = try await httpSession.data(for: req)
      guard let http = response as? HTTPURLResponse else {
        loginError = "无法连接到服务器"
        return false
      }
      if http.statusCode == 401 || http.statusCode == 403 {
        loginError = "用户名或密码不正确"
        return false
      }
      guard (200...299).contains(http.statusCode) else {
        loginError = "登录失败（HTTP \(http.statusCode)）"
        return false
      }
      updateResourceCookie(from: http, url: tokenURL)

      struct LoginDTO: Decodable {
        let accessToken: String
        let userId: Int?
        let userName: String?
        let avatar: String?
        let superUser: Bool?

        enum CodingKeys: String, CodingKey {
          case avatar
          case accessToken = "access_token"
          case userId = "user_id"
          case userName = "user_name"
          case superUser = "super_user"
        }
      }

      let dto = try JSONDecoder().decode(LoginDTO.self, from: data)
      guard !dto.accessToken.isEmpty else {
        loginError = "服务器未返回有效令牌"
        return false
      }

      storeCloudflareAccessToken(cfAccessToken, for: address)
      try installSession(
        serverURL: address.url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
        userID: dto.userId ?? 0,
        username: dto.userName ?? cleanUser,
        avatarURL: dto.avatar,
        isSuperUser: dto.superUser ?? false,
        accessToken: dto.accessToken
      )
      stopPairingServer()
      stopLANDiscovery()
      return true
    } catch {
      loginError = "连接失败：\(error.localizedDescription)"
      return false
    }
  }

  /// 使用手机扫码传递的已有 Bearer Token（及可选 Cloudflare Access 令牌）验证身份并直接配对登录。
  @discardableResult
  func loginWithToken(
    serverURL: String,
    accessToken: String,
    cfAccessToken: String? = nil
  ) async -> Bool {
    let normalized = Self.normalizeServerURL(serverURL)
    guard let address = try? ServerAddress(normalized), !accessToken.isEmpty else {
      loginError = "配对信息不完整"
      return false
    }
    isLoggingIn = true
    loginError = nil
    defer { isLoggingIn = false }

    do {
      let currentURL = address.url.appendingPathComponent("api/v1/user/current")
      var req = URLRequest(url: currentURL)
      req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
      if let cleanCF = cfAccessToken?.trimmingCharacters(in: .whitespacesAndNewlines),
        !cleanCF.isEmpty
      {
        req.setValue(cleanCF, forHTTPHeaderField: "cf-access-token")
      } else {
        CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &req, for: address)
      }
      let httpSession = TVNetworkSession.makeEphemeral()
      defer { httpSession.finishTasksAndInvalidate() }
      let (data, response) = try await httpSession.data(for: req)
      guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
        loginError = "配对令牌验证失败"
        return false
      }
      struct UserDTO: Decodable {
        let id: Int?
        let name: String?
        let avatar: String?
        let isSuperuser: Bool?
        enum CodingKeys: String, CodingKey {
          case id, name, avatar
          case isSuperuser = "is_superuser"
        }
      }
      let user = (try? JSONDecoder().decode(UserDTO.self, from: data))
      storeCloudflareAccessToken(cfAccessToken, for: address)
      try installSession(
        serverURL: address.url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
        userID: user?.id ?? 0,
        username: user?.name ?? "配对用户",
        avatarURL: user?.avatar,
        isSuperUser: user?.isSuperuser ?? false,
        accessToken: accessToken
      )
      stopPairingServer()
      stopLANDiscovery()
      return true
    } catch {
      loginError = "配对验证失败：\(error.localizedDescription)"
      return false
    }
  }

  private func installSession(
    serverURL: String,
    userID: Int,
    username: String,
    avatarURL: String?,
    isSuperUser: Bool,
    accessToken: String
  ) throws {
    let hostLabel = URL(string: serverURL)?.host ?? "MoviePilot"
    let existing = accounts.first { $0.serverURL == serverURL && $0.username == username }
    let accountID = existing?.id ?? UUID()
    try tokenStore.save(accessToken, for: accountID)
    let account = TVSavedAccount(
      id: accountID,
      serverURL: serverURL,
      serverName: hostLabel,
      userID: userID,
      username: username,
      avatarURL: avatarURL,
      isSuperUser: isSuperUser,
      lastUsedAt: Date()
    )
    accounts.removeAll { $0.id == accountID }
    accounts.insert(account, at: 0)
    activeAccount = account
    activeToken = accessToken
    imageSettings = loadPersistedImageSettings(for: serverURL)
    loadedImageSettingsServers.remove(serverURL)
    TVMediaAPI.invalidateClientsCache()
    TVImageCache.shared.resetCircuitBreaker()
    isShowingProfileSwitcher = false
    persistAccounts()
    Task { @MainActor in
      async let _ = self.ensureImageSettingsLoaded()
      async let _ = self.ensureResourceCookieLoaded()
    }
  }

  func switchToAccount(_ account: TVSavedAccount) {
    guard let token = tokenStore.read(account.id), !token.isEmpty else {
      loginError = "该账号令牌已过期，请重新登录"
      activeAccount = nil
      activeToken = nil
      isShowingProfileSwitcher = false
      return
    }
    var updated = account
    updated = TVSavedAccount(
      id: account.id,
      serverURL: account.serverURL,
      serverName: account.serverName,
      userID: account.userID,
      username: account.username,
      avatarURL: account.avatarURL,
      isSuperUser: account.isSuperUser,
      lastUsedAt: Date()
    )
    accounts.removeAll { $0.id == account.id }
    accounts.insert(updated, at: 0)
    activeAccount = updated
    activeToken = token
    resourceCookieHeader = nil
    imageSettings = loadPersistedImageSettings(for: account.serverURL)
    loadedImageSettingsServers.remove(account.serverURL)
    TVMediaAPI.invalidateClientsCache()
    TVImageCache.shared.removeAll()
    isShowingProfileSwitcher = false
    persistAccounts()
    Task { @MainActor in
      async let _ = self.ensureImageSettingsLoaded()
      async let _ = self.ensureResourceCookieLoaded()
    }
  }

  func openProfileSwitcher() {
    isShowingProfileSwitcher = true
  }

  func closeProfileSwitcher() {
    isShowingProfileSwitcher = false
  }

  func signOutCurrent() {
    if let current = activeAccount {
      tokenStore.remove(current.id)
      accounts.removeAll { $0.id == current.id }
      if let addr = try? ServerAddress(current.serverURL),
        !accounts.contains(where: { (try? ServerAddress($0.serverURL))?.origin == addr.origin })
      {
        CloudflareAccessCredentialRegistry.shared.clear(for: addr, persist: true)
      }
    }
    activeAccount = nil
    activeToken = nil
    resourceCookieHeader = nil
    imageSettings = APIImageSettings()
    loadedImageSettingsServers.removeAll()
    for task in inFlightImageSettingsTasks.values { task.cancel() }
    inFlightImageSettingsTasks.removeAll()
    inFlightResourceCookieTask?.cancel()
    inFlightResourceCookieTask = nil
    TVMediaAPI.invalidateClientsCache()
    TVImageCache.shared.removeAll()
    isShowingProfileSwitcher = false
    persistAccounts()
  }

  func beginAddAccount() {
    activeAccount = nil
    activeToken = nil
    resourceCookieHeader = nil
    imageSettings = APIImageSettings()
    loadedImageSettingsServers.removeAll()
    for task in inFlightImageSettingsTasks.values { task.cancel() }
    inFlightImageSettingsTasks.removeAll()
    inFlightResourceCookieTask?.cancel()
    inFlightResourceCookieTask = nil
    TVMediaAPI.invalidateClientsCache()
    TVImageCache.shared.resetCircuitBreaker()
    isShowingProfileSwitcher = false
  }

  /// 处理来自启动参数/环境变量的自动化测试登录（不将任何凭据写入代码仓库）。
  func attemptEnvironmentAutoLoginIfRequested() async {
    let env = ProcessInfo.processInfo.environment
    if env["MP_TV_FORCE_CONNECT"] == "1" {
      activeAccount = nil
      activeToken = nil
      return
    }
    guard let server = env["MP_TV_SERVER"], !server.isEmpty,
      let user = env["MP_TV_USER"], !user.isEmpty,
      let password = env["MP_TV_PASSWORD"], !password.isEmpty
    else { return }
    await login(serverURL: server, username: user, password: password)
  }

  // MARK: - 局域网实例自动发现（Bonjour + 常见端口探测）

  /// 启动新一轮服务发现，并保留手动配置环境的兼容探测。
  func startLANDiscovery() {
    stopLANDiscovery()
    isScanningLAN = true
    discoveredInstances = []

    // 1. Bonjour 服务发现（_moviepilot._tcp）
    let descriptor = NWBrowser.Descriptor.bonjour(type: "_moviepilot._tcp", domain: nil)
    let browser = NWBrowser(for: descriptor, using: .tcp)
    browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
      Task { @MainActor in
        guard let self, let browser, self.bonjourBrowser === browser else { return }
        self.handleBonjourResults(results)
      }
    }
    browser.start(queue: .main)
    bonjourBrowser = browser

    // 2. 并行轻量探测本机/常见局域网端口（兼容未广播 mDNS 的 Docker/NAS 实例）
    scanTask = Task { [weak self] in
      let candidates = Self.buildLANProbeCandidates()
      await withTaskGroup(of: TVDiscoveredInstance?.self) { group in
        for candidate in candidates {
          group.addTask {
            await Self.probeMoviePilotInstance(baseURL: candidate.url, fallbackName: candidate.name)
          }
        }
        for await result in group {
          guard !Task.isCancelled else { return }
          if let found = result {
            self?.mergeDiscoveredInstance(found)
          }
        }
      }
      if !Task.isCancelled {
        self?.isScanningLAN = false
      }
    }
  }

  /// 页面离开或重新扫描时取消浏览、解析和兼容探测。
  func stopLANDiscovery() {
    bonjourBrowser?.cancel()
    bonjourBrowser = nil
    for connection in bonjourConnections.values { connection.cancel() }
    bonjourConnections.removeAll()
    scanTask?.cancel()
    scanTask = nil
    isScanningLAN = false
  }

  /// 让系统解析服务记录并确认 TCP 可达，避免把显示名当作 DNS 主机名。
  private func handleBonjourResults(_ results: Set<NWBrowser.Result>) {
    let endpoints = Set(results.map(\.endpoint))
    for (endpoint, connection) in bonjourConnections where !endpoints.contains(endpoint) {
      bonjourConnections.removeValue(forKey: endpoint)
      connection.cancel()
    }
    for endpoint in endpoints where bonjourConnections[endpoint] == nil {
      guard case .service(let name, _, _, _) = endpoint else { continue }
      let connection = NWConnection(to: endpoint, using: .tcp)
      bonjourConnections[endpoint] = connection
      connection.stateUpdateHandler = { [weak self, weak connection] state in
        Task { @MainActor in
          guard let self, let connection, self.bonjourConnections[endpoint] === connection else {
            return
          }
          switch state {
          case .ready:
            if let instance = Self.bonjourInstance(
              name: name, endpoint: connection.currentPath?.remoteEndpoint)
            {
              self.mergeDiscoveredInstance(instance)
            }
            connection.cancel()
          case .failed, .cancelled:
            self.bonjourConnections.removeValue(forKey: endpoint)
          default:
            break
          }
        }
      }
      connection.start(queue: .main)
      DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak connection] in
        connection?.cancel()
      }
    }
  }

  /// 使用解析出的地址和端口构造登录入口，忽略未解析的服务和无效端口。
  static func bonjourInstance(name: String, endpoint: NWEndpoint?) -> TVDiscoveredInstance? {
    guard case .hostPort(let host, let port) = endpoint, port.rawValue > 0 else { return nil }
    let address: String
    switch host {
    case .ipv4(let ip):
      address = ip.rawValue.map(String.init).joined(separator: ".")
    case .ipv6(let ip):
      guard let literal = IPv6Address(ip.rawValue), !literal.isLinkLocal else { return nil }
      address = "[\(literal)]"
    default:
      return nil
    }
    let url = "http://\(address):\(port.rawValue)"
    return TVDiscoveredInstance(id: url, name: name, url: url, latencyMs: nil)
  }

  /// 合并同一地址的发现结果并优先展示延迟较低的实例。
  private func mergeDiscoveredInstance(_ instance: TVDiscoveredInstance) {
    if let idx = discoveredInstances.firstIndex(where: { $0.url == instance.url }) {
      discoveredInstances[idx] = instance
    } else {
      discoveredInstances.append(instance)
      discoveredInstances.sort { ($0.latencyMs ?? 9999) < ($1.latencyMs ?? 9999) }
    }
  }

  private static func buildLANProbeCandidates() -> [(name: String, url: String)] {
    var list: [(String, String)] = []
    #if targetEnvironment(simulator)
      list.append(("本机实例 (3001)", "http://127.0.0.1:3001"))
      list.append(("本机实例 (3000)", "http://127.0.0.1:3000"))
    #endif
    list.append(("moviepilot.local", "http://moviepilot.local:3000"))
    if let ip = localWiFiIPv4(), let prefix = subnetPrefix(ip) {
      // 探测常见路由器/NAS 末段，控制在 18 个地址内，秒级完成
      let hosts = [1, 2, 10, 20, 50, 88, 100, 101, 200, 250]
      for h in hosts {
        let addr = "\(prefix).\(h)"
        guard addr != ip else { continue }
        list.append(("局域网 \(addr)", "http://\(addr):3000"))
      }
    }
    return list
  }

  private static func probeMoviePilotInstance(
    baseURL: String, fallbackName: String
  ) async -> TVDiscoveredInstance? {
    guard let url = URL(string: "\(baseURL)/api/v1/system/global") else { return nil }
    var req = URLRequest(url: url)
    req.timeoutInterval = 0.9
    let started = CFAbsoluteTimeGetCurrent()
    do {
      let (data, response) = try await TVNetworkSession.ephemeral.data(for: req)
      guard let http = response as? HTTPURLResponse,
        (http.statusCode == 200 || http.statusCode == 401 || http.statusCode == 422),
        let body = String(data: data, encoding: .utf8),
        body.contains("success") || body.contains("MoviePilot") || body.contains("detail")
      else { return nil }
      let ms = max(1, Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded()))
      return TVDiscoveredInstance(id: baseURL, name: fallbackName, url: baseURL, latencyMs: ms)
    } catch {
      return nil
    }
  }

  // MARK: - 局域网手机扫码配对服务（随机端口 + 一次性 6 位配对码）

  func startPairingServer() {
    stopPairingServer()
    let codeNum = Int.random(in: 100_000...999_999)
    pairingCode = "\(codeNum / 1000) - \(String(format: "%03d", codeNum % 1000))"
    pairingToken = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    pairingSecondsLeft = 300
    pairingStatusMessage = "等待手机扫码…"

    do {
      let params = NWParameters.tcp
      params.allowLocalEndpointReuse = true
      let listener = try NWListener(using: params, on: .any)
      listener.stateUpdateHandler = { [weak self, weak listener] newState in
        Task { @MainActor in
          guard let self, let listener else { return }
          if case .ready = newState, let port = listener.port?.rawValue {
            let host = Self.localWiFiIPv4() ?? "127.0.0.1"
            let compactCode = self.pairingCode.replacingOccurrences(of: " ", with: "")
            let urlStr = "http://\(host):\(port)/pair?t=\(self.pairingToken)&code=\(compactCode)"
            self.pairingURLString = urlStr
            self.pairingQRImage = Self.generateQRCode(from: urlStr)
            self.pairingStatusMessage = "打开手机相机或 MoviePilot App 扫一扫"
          } else if case .failed = newState {
            self.pairingStatusMessage = "局域网配对服务启动失败，请使用手动登录"
          }
        }
      }
      listener.newConnectionHandler = { [weak self] conn in
        Task { @MainActor in
          self?.handlePairingConnection(conn)
        }
      }
      listener.start(queue: .main)
      pairingListener = listener
    } catch {
      pairingStatusMessage = "无法创建局域网配对通道"
    }

    pairingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        if self.pairingSecondsLeft > 1 {
          self.pairingSecondsLeft -= 1
        } else {
          self.startPairingServer()
        }
      }
    }
  }

  func stopPairingServer() {
    pairingTimer?.invalidate()
    pairingTimer = nil
    pairingListener?.cancel()
    pairingListener = nil
  }

  private func handlePairingConnection(_ connection: NWConnection) {
    connection.start(queue: .main)
    connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
      guard let self, let data, let raw = String(data: data, encoding: .utf8) else {
        connection.cancel()
        return
      }
      Task { @MainActor in
        await self.processPairingHTTP(raw, on: connection)
      }
    }
  }

  private func processPairingHTTP(_ rawRequest: String, on connection: NWConnection) async {
    let lines = rawRequest.components(separatedBy: "\r\n")
    guard let requestLine = lines.first else {
      connection.cancel()
      return
    }
    let parts = requestLine.split(separator: " ")
    guard parts.count >= 2 else {
      connection.cancel()
      return
    }
    let method = String(parts[0])
    let target = String(parts[1])

    if method == "GET", target.hasPrefix("/pair"), target.contains("t=\(pairingToken)") {
      let html = Self.pairingWebPageHTML(code: pairingCode, token: pairingToken)
      sendHTTP(connection: connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: html)
      return
    }

    if method == "POST", target.hasPrefix("/pair/submit") {
      guard let bodyStart = rawRequest.range(of: "\r\n\r\n") else {
        sendHTTP(connection: connection, status: "400 Bad Request", contentType: "application/json", body: "{\"ok\":false}")
        return
      }
      let bodyStr = String(rawRequest[bodyStart.upperBound...])
      guard let jsonData = bodyStr.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
        let submittedToken = obj["token"] as? String,
        submittedToken == pairingToken,
        let serverURL = obj["server"] as? String
      else {
        sendHTTP(connection: connection, status: "403 Forbidden", contentType: "application/json", body: "{\"ok\":false,\"message\":\"配对码已过期\"}")
        return
      }

      pairingStatusMessage = "正在验证手机提交的连接…"
      let cfToken = Self.parsePairingCloudflareToken(from: obj)
      let ok: Bool
      if let accessToken = obj["access_token"] as? String, !accessToken.isEmpty {
        ok = await loginWithToken(
          serverURL: serverURL, accessToken: accessToken, cfAccessToken: cfToken)
      } else {
        let user = obj["username"] as? String ?? ""
        let pass = obj["password"] as? String ?? ""
        ok = await login(
          serverURL: serverURL, username: user, password: pass, cfAccessToken: cfToken)
      }
      if ok {
        pairingToken = ""
        sendHTTP(connection: connection, status: "200 OK", contentType: "application/json", body: "{\"ok\":true}")
      } else {
        let msg = (loginError ?? "验证失败").replacingOccurrences(of: "\"", with: "'")
        sendHTTP(connection: connection, status: "401 Unauthorized", contentType: "application/json", body: "{\"ok\":false,\"message\":\"\(msg)\"}")
        pairingStatusMessage = "手机配对失败，请重试"
      }
      return
    }

    sendHTTP(connection: connection, status: "404 Not Found", contentType: "text/plain", body: "Not Found")
  }

  private func sendHTTP(connection: NWConnection, status: String, contentType: String, body: String) {
    let bodyData = Data(body.utf8)
    let header =
      "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
    var response = Data(header.utf8)
    response.append(bodyData)
    connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
  }

  static func pairingWebPageHTML(code: String, token: String) -> String {
    let safeCode = code.replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    let safeToken = token.replacingOccurrences(of: "\"", with: "")
    return """
    <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>MoviePilot TV 配对</title>
    <style>
      body{margin:0;padding:24px;background:#101218;color:#f4f5f8;font-family:-apple-system,BlinkMacSystemFont,sans-serif}
      .card{max-width:420px;margin:20px auto;padding:22px;border-radius:20px;background:#1a1e29;border:1px solid rgba(255,255,255,.12)}
      h1{font-size:20px;margin:0 0 6px} p{color:#a1a8b8;font-size:13px;margin:0 0 18px}
      input{width:100%;box-sizing:border-box;padding:12px 14px;border-radius:12px;border:1px solid rgba(255,255,255,.16);background:#0f1219;color:#fff;font-size:15px;margin-bottom:12px}
      button{width:100%;padding:13px;border-radius:999px;border:0;background:#9e7af5;color:#fff;font-size:16px;font-weight:600}
      #msg{margin-top:12px;font-size:13px;color:#8cf0b4;min-height:18px}
    </style></head><body><div class="card">
      <h1>连接 Apple TV</h1>
      <p>配对码：<strong>\(safeCode)</strong> · 凭据仅通过当前局域网直传给电视</p>
      <input id="s" placeholder="MoviePilot 服务地址（如 http://192.168.1.20:3000）" autocomplete="url">
      <input id="u" placeholder="用户名" autocomplete="username">
      <input id="p" type="password" placeholder="密码" autocomplete="current-password">
      <button onclick="go()">配对并登录 TV</button>
      <div id="msg"></div>
    </div><script>
      async function go(){
        const msg=document.getElementById('msg');msg.style.color='#8fd3ff';msg.textContent='正在配对…';
        try{
          const r=await fetch('/pair/submit',{method:'POST',headers:{'Content-Type':'application/json'},
            body:JSON.stringify({token:'\(safeToken)',server:document.getElementById('s').value,
              username:document.getElementById('u').value,password:document.getElementById('p').value})});
          const j=await r.json();
          if(j.ok){msg.style.color='#8cf0b4';msg.textContent='配对成功！请看电视屏幕。';}
          else{msg.style.color='#ffa3ab';msg.textContent=j.message||'配对失败';}
        }catch(e){msg.style.color='#ffa3ab';msg.textContent='网络错误，请确认与电视在同一局域网';}
      }
    </script></body></html>
    """
  }

  static func generateQRCode(from text: String) -> UIImage? {
    let context = CIContext()
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
    guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
    return UIImage(cgImage: cgImage)
  }

  static func localWiFiIPv4() -> String? {
    var address: String?
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
    defer { freeifaddrs(ifaddr) }
    var ptr: UnsafeMutablePointer<ifaddrs>? = first
    while let current = ptr {
      let flags = Int32(current.pointee.ifa_flags)
      if (flags & (IFF_UP | IFF_RUNNING | IFF_LOOPBACK)) == (IFF_UP | IFF_RUNNING),
        let addr = current.pointee.ifa_addr,
        addr.pointee.sa_family == UInt8(AF_INET)
      {
        let name = String(cString: current.pointee.ifa_name)
        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        getnameinfo(
          addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count),
          nil, 0, NI_NUMERICHOST)
        let bytes = hostname.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let ip = String(decoding: bytes, as: UTF8.self)
        if name == "en0" || name == "en1" {
          return ip
        }
        address = ip
      }
      ptr = current.pointee.ifa_next
    }
    return address
  }

  private static func subnetPrefix(_ ip: String) -> String? {
    let parts = ip.split(separator: ".")
    guard parts.count == 4 else { return nil }
    return parts.prefix(3).joined(separator: ".")
  }
}
