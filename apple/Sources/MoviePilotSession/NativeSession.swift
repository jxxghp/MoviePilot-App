import Foundation
import MoviePilotAPI
import MoviePilotCore

/// 单次已认证原生会话；所有请求和确认操作都受同一个不可复用的代次约束。
@MainActor
public final class NativeSession {
  public let instance: NativeInstance
  public let scope: NativeSessionScope
  public private(set) var user: SessionUser
  private let api: APIClient
  private let authentication: any NativeAuthenticating
  private let accessToken: String
  private let tokenExpiresAt: Date?
  private let onInvalidated: (NativeSessionScope, NativeSessionFailure) -> Void
  private let onUserChanged: (NativeSessionScope) -> Void
  private var active = true
  private var latestUserRefresh: UUID?

  /// 只能由协调器在地址/身份/持久化全部通过后交付，测试可注入隔离的真实 API 客户端。
  init(
    instance: NativeInstance, identity: SessionIdentity, generation: UUID, api: APIClient,
    authentication: any NativeAuthenticating,
    onInvalidated: @escaping (NativeSessionScope, NativeSessionFailure) -> Void,
    onUserChanged: @escaping (NativeSessionScope) -> Void
  ) {
    self.instance = instance
    scope = NativeSessionScope(
      instanceID: instance.id, userID: identity.user.id, generation: generation)
    user = identity.user
    accessToken = identity.accessToken
    tokenExpiresAt = Self.parseTokenExpiration(identity.accessToken)
    self.api = api
    self.authentication = authentication
    self.onInvalidated = onInvalidated
    self.onUserChanged = onUserChanged
  }

  /// 释放未交付的候选会话也要结束自己的网络，不影响其它实例。
  deinit {
    api.cancel()
    authentication.cancel()
  }

  /// 快照不暴露 credential，已取得的快照不能代替后续动作的存活检查。
  public var snapshot: NativeSessionSnapshot {
    NativeSessionSnapshot(instance: instance, scope: scope, user: user)
  }

  /// 仅在活跃会话存活校验通过后，为原生本地播放器提供当前实例同源流授权信息。
  public func playbackAuthorization() throws -> (address: ServerAddress, accessToken: String) {
    try checkActive()
    return (instance.address, accessToken)
  }

  /// 向局域网内经用户明确确认的 Apple TV 配对端点发送当前实例地址与访问令牌，实现免密登录。
  /// 严禁跟随重定向，严禁向公网主机发送令牌。
  public func authorizeTVPairing(
    _ target: TVPairingTarget,
    session customSession: URLSession? = nil
  ) async throws {
    try checkActive()
    guard TVPairingTarget.isLocalNetworkHost(target.host) else {
      throw TVPairingAuthorizationError.untrustedHost
    }

    var request = URLRequest(url: target.submitURL)
    request.httpMethod = "POST"
    request.timeoutInterval = 10
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")

    let normalizedServer = instance.address.url.absoluteString.trimmingCharacters(
      in: CharacterSet(charactersIn: "/")
    )
    let payload: [String: String] = [
      "token": target.token,
      "server": normalizedServer,
      "access_token": accessToken,
    ]
    request.httpBody = try JSONSerialization.data(withJSONObject: payload)

    let httpSession: URLSession
    let shouldInvalidate: Bool
    if let customSession {
      httpSession = customSession
      shouldInvalidate = false
    } else {
      let config = URLSessionConfiguration.ephemeral
      config.timeoutIntervalForRequest = 10
      config.timeoutIntervalForResource = 12
      config.httpCookieStorage = nil
      config.httpShouldSetCookies = false
      httpSession = URLSession(
        configuration: config,
        delegate: TVPairingNoRedirectDelegate(),
        delegateQueue: nil
      )
      shouldInvalidate = true
    }
    defer {
      if shouldInvalidate {
        httpSession.finishTasksAndInvalidate()
      }
    }

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await httpSession.data(for: request)
    } catch {
      throw TVPairingAuthorizationError.unreachable
    }

    guard let http = response as? HTTPURLResponse else {
      throw TVPairingAuthorizationError.unreachable
    }

    struct PairingResponse: Decodable {
      let ok: Bool?
      let message: String?
    }
    let decoded = try? JSONDecoder().decode(PairingResponse.self, from: data)
    if (200...299).contains(http.statusCode), decoded?.ok == true {
      return
    }
    if http.statusCode == 403 {
      throw TVPairingAuthorizationError.expired
    }
    let msg = decoded?.message?.trimmingCharacters(in: .whitespacesAndNewlines)
    throw TVPairingAuthorizationError.rejected(
      (msg?.isEmpty == false) ? msg! : "Apple TV 验证失败，请刷新电视二维码后重试"
    )
  }

  /// 运行时同步最新界面语言至底层网络客户端，使后续 API 与 SSE 请求立即生效。
  public func updateLanguage(_ value: AppLanguage) {
    api.updateLanguage(value)
  }

  /// 当前会话生效的全局图片缓存与图源域名配置。
  public var imageSettings: APIImageSettings {
    api.imageSettings
  }

  /// 同步更新当前实例的全局图片缓存开关与自定义图源域名，使后续图片请求立即生效。
  public func updateImageSettings(_ value: APIImageSettings) {
    api.updateImageSettings(value)
  }

  /// 清空外部图源主机的直连熔断状态（供手动刷新或网络恢复后重新探测直连）。
  public func resetDirectImageHostCircuitBreaker() {
    api.resetDirectImageHostCircuitBreaker()
  }

  /// 本地检查 JWT 访问令牌是否已超过 `exp` 声明时间；初始化时已一次性解析 `exp`，避免每次请求重复 Base64 与 JSON 解码。
  public func isTokenExpired(now: Date = Date()) -> Bool {
    guard let tokenExpiresAt else { return false }
    return tokenExpiresAt <= now
  }

  /// 从标准三段 JWT 负载中一次性提取 `exp` 过期时间；非标准 JWT（如测试占位符）返回 `nil` 不误判。
  private static func parseTokenExpiration(_ token: String) -> Date? {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    var payload = parts[1].replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    payload += String(repeating: "=", count: (4 - payload.utf8.count % 4) % 4)
    guard let data = Data(base64Encoded: payload),
      let claims = try? JSONDecoder().decode(JWTAccessClaims.self, from: data),
      claims.exp.isFinite
    else { return nil }
    return Date(timeIntervalSince1970: claims.exp)
  }

  /// 弹窗确认后及异步回写前都可显式调用；旧实例句柄或已过期令牌不能继续操作新会话。
  public func checkActive(requiring permission: PermissionRequirement? = nil) throws {
    guard active else { throw NativeSessionFailure.invalidated }
    if isTokenExpired() {
      onInvalidated(scope, .api(.unauthorized))
      throw NativeSessionFailure.invalidated
    }
    try Task.checkCancellation()
    if let permission, !user.allows(permission) { throw NativeSessionFailure.permissionDenied }
  }

  /// 读取前后都验证存活和权限，API 层负责真实后端授权；本地判断不替代服务器。
  public func request<Value: Decodable & Sendable>(
    _ endpoint: APIEndpoint, as type: Value.Type = Value.self,
    requiring permission: PermissionRequirement? = nil
  ) async throws -> APIResult<Value> {
    try checkActive(requiring: permission)
    do {
      let value = try await api.request(endpoint, as: type)
      try checkActive(requiring: permission)
      return value
    } catch {
      try fail(error)
    }
  }

  /// 保真 payload 也必须通过同一会话的前后权限/存活检查与 401 失效处理。
  public func requestPayload(
    _ endpoint: APIEndpoint, requiring permission: PermissionRequirement? = nil
  ) async throws -> APIResult<Data> {
    try checkActive(requiring: permission)
    do {
      let value = try await api.requestPayload(endpoint)
      try checkActive(requiring: permission)
      return value
    } catch {
      try fail(error)
    }
  }

  /// 图片权限失败只影响图片；JSON 业务请求或账号刷新仍负责确认登录过期。
  public func requestImage(
    _ sourceURL: URL,
    maximumWidth: Int? = nil,
    useCookies: Bool = false,
    proxy: Bool? = nil
  ) async throws -> APIImage {
    try checkActive()
    do {
      let image = try await api.requestImage(
        sourceURL, maximumWidth: maximumWidth, useCookies: useCookies, proxy: proxy)
      try checkActive()
      return image
    } catch {
      try checkActive()
      throw error
    }
  }

  /// 按后端全局图片缓存与图源代理策略获取展示图片；图片失败不触发主登录会话退出。
  public func requestDisplayImage(
    _ sourceURL: URL,
    maximumWidth: Int? = nil,
    useCookies: Bool = false
  ) async throws -> APIImage {
    try checkActive()
    do {
      let image = try await api.requestDisplayImage(
        sourceURL, maximumWidth: maximumWidth, useCookies: useCookies)
      try checkActive()
      return image
    } catch {
      try checkActive()
      throw error
    }
  }

  /// 资源 Cookie 鉴权读取（如实时日志），资源令牌失效只影响当前读取，绝不触发主登录会话强制退出。
  public func requestResourcePayload(
    _ endpoint: APIEndpoint, requiring permission: PermissionRequirement? = nil
  ) async throws -> APIResult<Data> {
    try checkActive(requiring: permission)
    do {
      let value = try await api.requestResourcePayload(endpoint)
      try checkActive(requiring: permission)
      return value
    } catch {
      try checkActive(requiring: permission)
      throw error
    }
  }

  /// 真流式 SSE 订阅（如智能助手对话），在发起前验证活跃会话与权限，收到 401 时立即触发会话失效。
  public func streamEvents(
    _ endpoint: APIEndpoint,
    extraHeaders: [String: String] = [:],
    requiring permission: PermissionRequirement? = nil
  ) throws -> AsyncThrowingStream<APISSEEvent, Error> {
    try checkActive(requiring: permission)
    let upstream = api.streamEvents(endpoint, extraHeaders: extraHeaders)
    return AsyncThrowingStream { continuation in
      let forwarding = Task {
        do {
          for try await event in upstream {
            try Task.checkCancellation()
            continuation.yield(event)
          }
          continuation.finish()
        } catch is CancellationError {
          continuation.finish()
        } catch {
          if (error as? APIError) == .unauthorized {
            await MainActor.run { [weak self] in
              self?.handleExternalUnauthorized()
            }
          }
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in
        forwarding.cancel()
      }
    }
  }

  /// 资源 Cookie 鉴权的真流式 SSE 订阅（如站点资源搜索流），资源令牌失效只影响当前流，绝不触发主登录会话强制退出。
  public func streamResourceEvents(
    _ endpoint: APIEndpoint,
    extraHeaders: [String: String] = [:],
    requiring permission: PermissionRequirement? = nil
  ) throws -> AsyncThrowingStream<APISSEEvent, Error> {
    try checkActive(requiring: permission)
    let upstream = api.streamResourceEvents(endpoint, extraHeaders: extraHeaders)
    return AsyncThrowingStream { continuation in
      let forwarding = Task {
        do {
          for try await event in upstream {
            try Task.checkCancellation()
            continuation.yield(event)
          }
          continuation.finish()
        } catch is CancellationError {
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in
        forwarding.cancel()
      }
    }
  }

  /// 供外部同源会话客户端（如媒体播放清单接口）在收到 401/令牌校验失败时立即通知当前会话过期。
  public func handleExternalUnauthorized() {
    guard active else { return }
    onInvalidated(scope, .api(.unauthorized))
  }

  /// 标准 multipart 文件上传（用于智能助手图片/语音/文档附件），受同一会话活跃检查约束。
  public func uploadMultipart<Value: Decodable & Sendable>(
    _ endpoint: APIEndpoint,
    fieldName: String = "file",
    fileName: String,
    mimeType: String,
    fileData: Data,
    formFields: [String: String] = [:],
    as type: Value.Type = Value.self,
    requiring permission: PermissionRequirement? = nil
  ) async throws -> APIResult<Value> {
    try checkActive(requiring: permission)
    do {
      let value = try await api.uploadMultipart(
        endpoint, fieldName: fieldName, fileName: fileName, mimeType: mimeType,
        fileData: fileData, formFields: formFields, as: type)
      try checkActive(requiring: permission)
      return value
    } catch {
      try fail(error)
    }
  }

  /// 导出当前同源短效资源 Cookie（供 Vue 远程插件容器加载受保护 ESM 脚本）。
  public func resolveResourceCookie() async throws -> APIExportedResourceCookie? {
    try checkActive()
    do {
      let cookie = try await api.resolveResourceCookie()
      try checkActive()
      return cookie
    } catch {
      try fail(error)
    }
  }

  /// 写入只发一次；返回只说明端点接受动作，不能自动重试或推断后台任务已结束。
  public func perform(
    _ endpoint: APIEndpoint, requiring permission: PermissionRequirement? = nil
  ) async throws {
    try checkActive(requiring: permission)
    do {
      try await api.perform(endpoint)
      try checkActive(requiring: permission)
    } catch {
      try fail(error)
    }
  }

  /// 服务器权限更新覆盖当前快照，账号或来源不符则关闭原会话，不悄悄换成另一个人。
  public func refreshUser() async throws -> SessionUser {
    try checkActive()
    let refresh = UUID()
    latestUserRefresh = refresh
    do {
      let identity = try await authentication.restore(accessToken: accessToken)
      try checkUserRefresh(refresh)
      guard identity.address == instance.address, identity.user.id == scope.userID,
        identity.accessToken == accessToken
      else {
        onInvalidated(scope, .identityMismatch)
        throw NativeSessionFailure.identityMismatch
      }
      user = identity.user
      onUserChanged(scope)
      return user
    } catch {
      if !(error is NativeSessionFailure) { try checkUserRefresh(refresh) }
      try fail(error)
    }
  }

  /// 协调器先使内存句柄失效再取消网络，保证迟到回调不能在新账号下继续提交。
  func invalidate() {
    guard active else { return }
    active = false
    latestUserRefresh = nil
    api.cancel()
    authentication.cancel()
  }

  /// 同代次的较旧刷新也不能覆盖最后发起的确认；旧 401 同样不再清理当前记录。
  private func checkUserRefresh(_ refresh: UUID) throws {
    try checkActive()
    guard latestUserRefresh == refresh else { throw NativeSessionFailure.superseded }
  }

  /// 401 只通知本代次过期；失效后的迟到错误和 403 不清理新会话的安全存储。
  private func fail(_ error: any Error) throws -> Never {
    if let failure = error as? NativeSessionFailure { throw failure }
    try checkActive()
    if (error as? APIError) == .unauthorized
      || (error as? NativeAuthenticationError) == .inactiveAccount
    {
      onInvalidated(scope, .api(.unauthorized))
    }
    throw error
  }
}

/// Apple TV 局域网免密配对错误类型。
public enum TVPairingAuthorizationError: LocalizedError, Equatable, Sendable {
  case untrustedHost
  case unreachable
  case expired
  case rejected(String)

  public var errorDescription: String? {
    switch self {
    case .untrustedHost:
      return "仅允许向同一局域网内的 Apple TV 发起免密配对"
    case .unreachable:
      return "无法连接到 Apple TV，请确认手机与电视位于同一局域网"
    case .expired:
      return "配对二维码已过期，请在 Apple TV 上刷新二维码后重新扫描"
    case .rejected(let message):
      return message
    }
  }
}

private final class TVPairingNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

/// 仅提取 JWT 访问令牌的 `exp` 过期时间戳用于本地前置过期检查。
private struct JWTAccessClaims: Decodable {
  let exp: Double
}
