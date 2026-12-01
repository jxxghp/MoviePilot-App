import Foundation
import MoviePilotAPI
import MoviePilotCore

/// 当前实例当前用户的凭据摘要，不包含公钥、凭据 ID 或事务令牌。
public struct NativePasskeyInfo: Decodable, Identifiable, Sendable {
  public let id: Int
  public let name: String?
  public let client: String?
  public let platform: String?

  /// 老服务端没有 client 字段时按网页凭据显示，不能自动当成原生凭据。
  public var isNative: Bool { client == "native" }
}

/// 原生通行密钥注册不可用时的诊断原因，用于向用户展示明确指引。
public enum NativePasskeyUnavailableReason: String, Equatable, Sendable {
  case platformNotConfigured = "platform_not_configured"
  case instanceURLNotConfigured = "instance_url_not_configured"
  case instanceURLMismatch = "instance_url_mismatch"
  case backendOutdated = "backend_outdated"
  case unknown = "unknown"
}

/// 服务端返回的原生通行密钥可用状态与不可用原因。
public struct NativePasskeyAvailability: Equatable, Sendable {
  public let available: Bool
  public let reason: NativePasskeyUnavailableReason?

  /// 保存单次探测结果，缺少原因时不臆测服务端配置。
  public init(available: Bool, reason: NativePasskeyUnavailableReason? = nil) {
    self.available = available
    self.reason = reason
  }
}

/// 已登录会话内的原生通行密钥管理；每次系统交互后重新检查会话代次。
@MainActor
public enum NativePasskeyManagement {
  /// 获取当前用户已有的网页/原生凭据，保留旧凭据的可辨认管理入口。
  public static func list(session: NativeSession) async throws -> [NativePasskeyInfo] {
    try await session.request(
      APIEndpoint(path: ["mfa", "passkey", "list"]), as: [NativePasskeyInfo].self
    ).value
  }

  /// 查询当前实例和连接地址是否具备原生注册条件，并返回不可用原因。
  public static func availability(
    session: NativeSession, platform: String
  ) async -> NativePasskeyAvailability {
    /// 后端平台配置探测不等同于最终安装包的系统能力验收。
    struct Status: Decodable, Sendable {
      let available: Bool
      let reason: String?
    }
    do {
      let status = try await session.request(
        APIEndpoint(
          path: ["mfa", "passkey", "native", "status"],
          query: [
            URLQueryItem(name: "platform", value: platform),
            URLQueryItem(name: "instance_url", value: session.instance.address.url.absoluteString),
          ]
        ), as: Status.self
      ).value
      if status.available {
        return NativePasskeyAvailability(available: true, reason: nil)
      }
      let reason = status.reason.flatMap(NativePasskeyUnavailableReason.init(rawValue:)) ?? .unknown
      return NativePasskeyAvailability(available: false, reason: reason)
    } catch APIError.notFound {
      return NativePasskeyAvailability(available: false, reason: .backendOutdated)
    } catch {
      return NativePasskeyAvailability(available: false, reason: .unknown)
    }
  }

  /// 允许先注册第一把原生密钥，不能以登录 enabled 状态作为注册前提。
  public static func available(session: NativeSession, platform: String) async -> Bool {
    await availability(session: session, platform: platform).available
  }

  /// 管理员明确确认后添加当前实例入口；会话切换或过期时不向新实例写配置。
  public static func confirmInstance(session: NativeSession, platform: String) async throws {
    try session.checkActive()
    guard session.user.isSuperuser else { throw PasskeyFailure.invalid }
    let body = try JSONSerialization.data(withJSONObject: [
      "platform": platform, "instance_url": session.instance.address.url.absoluteString,
    ])
    try await session.perform(
      APIEndpoint(path: ["mfa", "passkey", "native", "instance"], method: .post, body: body))
  }

  /// 注册事务在当前会话中开始和完成，取消、退出或切换实例后不提交旧系统结果。
  public static func register(
    session: NativeSession, platform: String, name: String,
    authenticate: @MainActor (NativePasskeyRequest) async throws -> Data
  ) async throws {
    let body = try JSONSerialization.data(withJSONObject: [
      "platform": platform, "instance_url": session.instance.address.url.absoluteString,
      "name": String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)),
    ])
    let start = try await session.requestPayload(
      APIEndpoint(
        path: ["mfa", "passkey", "native", "register", "start"], method: .post,
        body: body, responseContract: .payload, maximumResponseBytes: 262_144)
    ).value
    let request = try NativePasskeyRequest(
      startData: start, address: session.instance.address, registration: true)
    let credential = try await authenticate(request)
    try session.checkActive()
    try await session.perform(
      APIEndpoint(
        path: ["mfa", "passkey", "native", "register", "finish"], method: .post,
        body: request.finishBody(credential: credential)))
  }

  /// 删除沿用后端密码确认，当前用户不能删除其它用户的凭据。
  public static func delete(session: NativeSession, id: Int, password: String) async throws {
    let body = try JSONSerialization.data(withJSONObject: ["passkey_id": id, "password": password])
    try await session.perform(
      APIEndpoint(path: ["mfa", "passkey", "delete"], method: .post, body: body))
  }
}
