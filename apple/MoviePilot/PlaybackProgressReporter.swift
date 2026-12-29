import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import UIKit

extension Notification.Name {
  /// 播放器成功向后端发送 `stopped` 终态后广播，用于触发详情页和继续观看栏静默刷新。
  static let moviePilotPlaybackDidStop = Notification.Name("MoviePilot.PlaybackDidStop")
  /// 手动已播放状态获服务端确认后通知所有媒体页面刷新。
  static let moviePilotWatchStateDidChange = Notification.Name("MoviePilot.WatchStateDidChange")
  /// 媒体库收藏状态变更后通知发现页及详情页同步刷新。
  static let moviePilotFavoritesDidChange = Notification.Name("MoviePilot.FavoritesDidChange")
  /// 媒体服务器条目确认删除后通知媒体库与发现页立即移除卡片。
  static let moviePilotMediaServerItemDidDelete = Notification.Name(
    "MoviePilot.MediaServerItemDidDelete")
}

/// 媒体库卡片通用快捷操作客户端：封装收藏、观看状态与媒体服务器同步删除请求。
@MainActor
enum NativeMediaServerCardActions {
  /// 设置或取消当前用户的媒体库条目收藏，成功后广播收藏刷新通知。
  static func setFavorite(
    session: NativeSession,
    server: String,
    itemID: String,
    favorite: Bool,
    title: String? = nil,
    serverType: String? = nil,
    itemType: String? = nil,
    mediaType: String? = nil,
    year: String? = nil,
    link: String? = nil,
    useCookies: Bool? = nil
  ) async throws -> Bool {
    var payload: [String: Any] = [
      "server": server,
      "item_id": itemID,
      "favorite": favorite,
    ]
    if let title, !title.isEmpty { payload["title"] = title }
    if let serverType, !serverType.isEmpty { payload["server_type"] = serverType }
    if let itemType, !itemType.isEmpty { payload["item_type"] = itemType }
    if let mediaType, !mediaType.isEmpty { payload["media_type"] = mediaType }
    if let year, !year.isEmpty { payload["year"] = year }
    if let link, !link.isEmpty { payload["link"] = link }
    if let useCookies { payload["use_cookies"] = useCookies }
    let body = try JSONSerialization.data(withJSONObject: payload)
    let endpoint = try APIEndpoint(path: ["mediaserver", "favorite"], method: .post, body: body)
    let confirmed = try await session.request(
      endpoint, as: Bool.self, requiring: .init(category: .discovery)
    ).value
    NotificationCenter.default.post(name: .moviePilotFavoritesDidChange, object: nil)
    return confirmed
  }

  /// 同步修改媒体服务器中的已观看/未观看状态，确认写入后广播观看状态刷新通知。
  static func setPlayed(
    session: NativeSession,
    server: String,
    itemID: String,
    played: Bool
  ) async throws -> Bool {
    let body = try JSONSerialization.data(withJSONObject: [
      "server": server,
      "item_id": itemID,
      "played": played,
    ])
    let endpoint = try APIEndpoint(path: ["mediaserver", "played"], method: .post, body: body)
    let confirmed = try await session.request(
      endpoint, as: Bool.self, requiring: .init(category: .discovery)
    ).value
    guard confirmed == played else { throw URLError(.badServerResponse) }
    NotificationCenter.default.post(name: .moviePilotWatchStateDidChange, object: nil)
    return confirmed
  }

  /// 同步删除媒体服务器中的指定条目，确认删除后广播删除与收藏刷新通知。
  static func deleteItem(
    session: NativeSession,
    server: String,
    itemID: String
  ) async throws {
    let body = try JSONSerialization.data(withJSONObject: [
      "server": server,
      "item_id": itemID,
    ])
    let endpoint = try APIEndpoint(path: ["mediaserver", "delete"], method: .post, body: body)
    let confirmed = try await session.request(
      endpoint, as: Bool.self, requiring: .init(category: .discovery)
    ).value
    guard confirmed else { throw URLError(.badServerResponse) }
    NotificationCenter.default.post(
      name: .moviePilotMediaServerItemDidDelete,
      object: nil,
      userInfo: ["server": server, "item_id": itemID]
    )
    NotificationCenter.default.post(name: .moviePilotFavoritesDidChange, object: nil)
  }

  /// 从错误中提取服务端可读中文提示，缺失时回退默认文案。
  static func errorMessage(from error: Error, fallback: String) -> String {
    let raw = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    if !raw.isEmpty, !raw.hasPrefix("The operation couldn’t be completed"),
      !raw.hasPrefix("The operation couldn't be completed")
    {
      return raw
    }
    return fallback
  }
}

/// 主线程托管的短时后台任务租约，确保播放器关闭后终态 `stopped` 请求能发出且满足 Swift 6 严格并发校验。
@MainActor
private final class PlaybackBackgroundTaskLease {
  private var taskID: UIBackgroundTaskIdentifier = .invalid

  init(name: String) {
    taskID = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
      Task { @MainActor in
        self?.end()
      }
    }
  }

  func end() {
    guard taskID != .invalid else { return }
    let id = taskID
    taskID = .invalid
    UIApplication.shared.endBackgroundTask(id)
  }
}

/// App 级播放进度与会话上报器：生命周期独立于播放器视图，保证 `stopped` 终态不被页面关闭取消并支持离线补报。
@MainActor
final class PlaybackProgressReporter {
  static let shared = PlaybackProgressReporter()

  private static let clientIDKey = "nativeV2.playback.clientId"
  // v1 没有记录归属，不能将旧记录猜测归入当前账号。
  private static let legacyPendingStopsKey = "nativeV2.playback.pendingStops"

  private var serialTailTask: Task<Void, Never>?

  private init() {}

  /// 当前设备匿名稳定的安装标识，用于隔离多台设备在媒体服务器上的并发播放会话。
  var clientID: String {
    if let existing = UserDefaults.standard.string(forKey: Self.clientIDKey), !existing.isEmpty {
      return existing
    }
    let generated = UUID().uuidString.lowercased()
    UserDefaults.standard.set(generated, forKey: Self.clientIDKey)
    return generated
  }

  /// 当前设备展示名称，供 Emby / Jellyfin / Plex 仪表盘展示。
  var deviceName: String {
    let model = UIDevice.current.model.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
    if !name.isEmpty { return name }
    return model.isEmpty ? "iPhone" : model
  }

  /// 当前 App 版本号。
  var appVersion: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "2.0.3"
  }

  /// 请求 `/stream-info` 时附加的客户端设备上下文请求头。
  func clientHeaders() -> [String: String] {
    [
      "X-MP-Client-Id": clientID,
      "X-MP-Device-Name": deviceName,
      "X-MP-Platform": "iOS",
      "X-MP-App-Version": appVersion,
    ]
  }

  /// 按串行队列提交一条播放进度或会话状态，不取消已在途的暂停/停止请求。
  func enqueueReport(
    client: MediaPlaybackClient,
    itemId: String,
    server: String,
    mediaSourceId: String?,
    decision: PlaybackSyncDecision,
    playSessionId: String?,
    durationMs: Int?,
    playMethod: String = "DirectPlay",
    audioStreamIndex: Int? = nil,
    subtitleStreamIndex: Int? = nil
  ) {
    guard !server.isEmpty, !itemId.isEmpty, !itemId.hasPrefix("file."), !itemId.hasPrefix("file:")
    else {
      return
    }
    if server == LocalPlaybackOutbox.server {
      guard let queue = client.localProgress,
        queue.stage(
          itemID: itemId, sourceID: mediaSourceId, sessionID: playSessionId,
          seq: decision.seq, positionMs: decision.positionMs,
          durationMs: durationMs.map(Int64.init), state: decision.state)
      else { return }
      let stop = decision.state == "stopped"
      let lease = stop ? PlaybackBackgroundTaskLease(name: "MoviePilot.LocalPlaybackStop") : nil
      Task {
        defer { lease?.end() }
        if await queue.flush(itemID: itemId), stop {
          NotificationCenter.default.post(
            name: .moviePilotPlaybackDidStop, object: nil,
            userInfo: ["server": server, "itemId": itemId])
        }
      }
      return
    }
    let storageKey = client.progressStorageKey
    let cid = clientID
    let dev = deviceName
    let ver = appVersion
    let isStop = decision.state == "stopped"
    let backgroundLease =
      isStop ? PlaybackBackgroundTaskLease(name: "MoviePilot.PlaybackStop") : nil

    let previous = serialTailTask
    let task = Task { [weak self] in
      await previous?.value
      let ok = await client.reportProgress(
        itemId: itemId,
        server: server,
        mediaSourceId: mediaSourceId,
        positionMs: Int(decision.positionMs),
        durationMs: durationMs,
        isPaused: decision.isPaused,
        state: decision.state,
        eventName: decision.eventName,
        playSessionId: playSessionId,
        clientId: cid,
        deviceName: dev,
        platform: "iOS",
        appVersion: ver,
        playMethod: playMethod,
        playbackTimeMs: Int(decision.playbackTimeMs),
        audioStreamIndex: audioStreamIndex,
        subtitleStreamIndex: subtitleStreamIndex,
        seq: Int(decision.seq)
      )
      await MainActor.run {
        if isStop {
          if ok {
            NotificationCenter.default.post(
              name: .moviePilotPlaybackDidStop,
              object: nil,
              userInfo: ["server": server, "itemId": itemId]
            )
          } else {
            self?.recordPendingStop(
              PendingPlaybackStop(
                server: server,
                itemId: itemId,
                mediaSourceId: mediaSourceId,
                positionMs: decision.positionMs,
                durationMs: durationMs.map(Int64.init),
                playSessionId: playSessionId,
                playbackTimeMs: decision.playbackTimeMs,
                seq: decision.seq,
                updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
              ), storageKey: storageKey
            )
          }
          backgroundLease?.end()
        }
      }
    }
    serialTailTask = task
  }

  /// 在启动和网络恢复时只用当前活跃成员的凭证补报本机进度。
  func restoreLocalProgress(using session: NativeSession) {
    _ = PlaybackRouteResolver.shared
    guard let auth = try? session.playbackAuthorization() else { return }
    let client = MediaPlaybackClient(
      address: auth.address, accessToken: auth.accessToken, accountID: session.user.id)
    Task {
      if await client.localProgress?.flush() == true {
        NotificationCenter.default.post(name: .moviePilotPlaybackDidStop, object: nil)
      }
    }
  }

  /// 在网络恢复或下次起播时补报此前离线失败的终态 `stopped` 进度记录。
  func flushPendingStops(using client: MediaPlaybackClient) {
    Task { await client.localProgress?.flush() }
    let storageKey = client.progressStorageKey
    let cid = clientID
    let dev = deviceName
    let ver = appVersion
    let previous = serialTailTask
    let task = Task { [weak self] in
      await previous?.value
      // 等前一个写入任务完成后重新读取，避免用旧快照覆盖新入队记录。
      guard let self else { return }
      let pending = self.loadPendingStops(storageKey: storageKey)
      var remaining: [PendingPlaybackStop] = []
      var flushedAny = false
      for entry in pending {
        let ok = await client.reportProgress(
          itemId: entry.itemId,
          server: entry.server,
          mediaSourceId: entry.mediaSourceId,
          positionMs: Int(entry.positionMs),
          durationMs: entry.durationMs.map(Int.init),
          isPaused: true,
          state: "stopped",
          eventName: nil,
          playSessionId: entry.playSessionId,
          clientId: cid,
          deviceName: dev,
          platform: "iOS",
          appVersion: ver,
          playMethod: "DirectPlay",
          playbackTimeMs: entry.playbackTimeMs.map(Int.init),
          audioStreamIndex: nil,
          subtitleStreamIndex: nil,
          seq: entry.seq.map(Int.init)
        )
        if ok {
          flushedAny = true
        } else {
          remaining.append(entry)
        }
      }
      await MainActor.run {
        self.savePendingStops(remaining, storageKey: storageKey)
        if flushedAny {
          NotificationCenter.default.post(name: .moviePilotPlaybackDidStop, object: nil)
        }
      }
    }
    serialTailTask = task
  }

  /// 只读取调用方的实例账号队列；旧版无归属记录不参与补报。
  private func loadPendingStops(storageKey: String) -> [PendingPlaybackStop] {
    UserDefaults.standard.removeObject(forKey: Self.legacyPendingStopsKey)
    guard let data = UserDefaults.standard.data(forKey: storageKey),
      let decoded = try? JSONDecoder().decode([PendingPlaybackStop].self, from: data)
    else { return [] }
    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
    return PlaybackProgressPlanner.normalizePendingStops(decoded, nowEpochMs: nowMs)
      .filter { $0.server != LocalPlaybackOutbox.server }
  }

  /// 保存指定归属的队列，跨账号任务不会覆盖彼此。
  private func savePendingStops(_ entries: [PendingPlaybackStop], storageKey: String) {
    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
    let normalized = PlaybackProgressPlanner.normalizePendingStops(entries, nowEpochMs: nowMs)
    if normalized.isEmpty {
      UserDefaults.standard.removeObject(forKey: storageKey)
    } else if let data = try? JSONEncoder().encode(normalized) {
      UserDefaults.standard.set(data, forKey: storageKey)
    }
  }

  /// 在播放开始时固定的账号桶中追加失败终态。
  private func recordPendingStop(_ stop: PendingPlaybackStop, storageKey: String) {
    var existing = loadPendingStops(storageKey: storageKey)
    existing.append(stop)
    savePendingStops(existing, storageKey: storageKey)
  }
}

/// 媒体服务器账号绑定请求错误。
enum MediaServerAccountBindingError: LocalizedError {
  case unauthorized
  case message(String)

  var errorDescription: String? {
    switch self {
    case .unauthorized:
      return "登录已过期，请重新登录。"
    case .message(let text):
      return text
    }
  }
}

/// 媒体服务器账号绑定专用客户端：支持任意服务器名称（含中文/空格）安全编码，绝不本地持久化密码或令牌。
@MainActor
enum MediaServerAccountBindingClient {
  private struct Envelope<Value: Decodable & Sendable>: Decodable, Sendable {
    let success: Bool
    let message: String?
    let data: Value?
  }

  private struct DetailErrorBody: Decodable, Sendable {
    let detail: String?
    let message: String?
  }

  /// 共享无 Cookie 隔离会话，避免每次进入发现页重复创建并泄漏 `URLSession`。
  private static let sharedSession: URLSession = {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.httpCookieStorage = nil
    cfg.httpShouldSetCookies = false
    cfg.urlCache = nil
    cfg.httpMaximumConnectionsPerHost = 8
    cfg.timeoutIntervalForRequest = 20
    cfg.waitsForConnectivity = false
    return URLSession(configuration: cfg)
  }()

  private struct BindingCacheEntry {
    let scope: NativeSessionScope
    let bindings: [MediaServerAccountBindingDTO]
    let storedAt: Date
  }

  private static var cachedBindings: BindingCacheEntry?
  private static var inFlightList:
    (scope: NativeSessionScope, task: Task<[MediaServerAccountBindingDTO], Error>)?
  private static let cacheTTL: TimeInterval = 30

  /// 清除账号绑定短时缓存（绑定、解绑、切服或强制刷新时调用）。
  static func invalidateCache() {
    cachedBindings = nil
    inFlightList?.task.cancel()
    inFlightList = nil
  }

  private static func buildURL(address: ServerAddress, segments: [String]) throws -> URL {
    var url = address.url.appendingPathComponent("api", isDirectory: true)
      .appendingPathComponent("v1", isDirectory: true)
    for segment in segments {
      guard !segment.isEmpty, segment != ".", segment != "..", !segment.contains("/"),
        !segment.contains("\\")
      else {
        throw MediaServerAccountBindingError.message("媒体服务器名称格式无效")
      }
      url.appendPathComponent(segment, isDirectory: false)
    }
    guard address.contains(url) else {
      throw MediaServerAccountBindingError.message("目标地址超出当前服务范围")
    }
    return url
  }

  private static func parseErrorMessage(from data: Data, fallback: String) -> String {
    if let parsed = try? JSONDecoder().decode(DetailErrorBody.self, from: data) {
      if let detail = parsed.detail?.trimmingCharacters(in: .whitespacesAndNewlines),
        !detail.isEmpty
      {
        return detail
      }
      if let message = parsed.message?.trimmingCharacters(in: .whitespacesAndNewlines),
        !message.isEmpty
      {
        return message
      }
    }
    return fallback
  }

  static func listBindings(
    session: NativeSession, forceRefresh: Bool = false
  ) async throws -> [MediaServerAccountBindingDTO] {
    let scope = session.scope
    if !forceRefresh,
      let entry = cachedBindings,
      entry.scope == scope,
      Date().timeIntervalSince(entry.storedAt) < cacheTTL
    {
      return entry.bindings
    }
    if !forceRefresh, let running = inFlightList, running.scope == scope {
      return try await running.task.value
    }
    let task = Task<[MediaServerAccountBindingDTO], Error> { @MainActor in
      defer {
        if inFlightList?.scope == scope {
          inFlightList = nil
        }
      }
      let auth = try session.playbackAuthorization()
      let url = try buildURL(address: auth.address, segments: ["mediaserver", "account-bindings"])
      var request = URLRequest(url: url)
      request.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
      request.setValue("application/json", forHTTPHeaderField: "Accept")
      let (data, response) = try await sharedSession.data(for: request)
      guard let http = response as? HTTPURLResponse else {
        throw MediaServerAccountBindingError.message("无法连接服务器")
      }
      if http.statusCode == 401
        || (http.statusCode == 403 && APIClient.isTokenInvalidForbiddenBody(data))
      {
        session.handleExternalUnauthorized()
        throw MediaServerAccountBindingError.unauthorized
      }
      guard (200..<300).contains(http.statusCode) else {
        throw MediaServerAccountBindingError.message(
          parseErrorMessage(from: data, fallback: "加载媒体服务器账号绑定失败"))
      }
      let decoder = JSONDecoder()
      let resolved: [MediaServerAccountBindingDTO]
      if let envelope = try? decoder.decode(
        Envelope<[MediaServerAccountBindingDTO]>.self, from: data),
        envelope.success
      {
        resolved = envelope.data ?? []
      } else if let direct = try? decoder.decode([MediaServerAccountBindingDTO].self, from: data) {
        resolved = direct
      } else {
        throw MediaServerAccountBindingError.message("媒体服务器绑定响应格式异常")
      }
      cachedBindings = BindingCacheEntry(scope: scope, bindings: resolved, storedAt: Date())
      return resolved
    }
    inFlightList = (scope, task)
    return try await task.value
  }

  static func bind(
    session: NativeSession,
    server: String,
    username: String?,
    password: String?,
    token: String?
  ) async throws -> MediaServerAccountBindingDTO {
    let auth = try session.playbackAuthorization()
    let url = try buildURL(address: auth.address, segments: ["mediaserver", "account-bindings"])
    var payload: [String: String] = ["server": server]
    if let token = token?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
      payload["token"] = token
    } else {
      if let username = username?.trimmingCharacters(in: .whitespacesAndNewlines), !username.isEmpty
      {
        payload["username"] = username
      }
      if let password, !password.isEmpty {
        payload["password"] = password
      }
    }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.httpBody = try JSONSerialization.data(withJSONObject: payload)
    let (data, response) = try await sharedSession.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw MediaServerAccountBindingError.message("无法连接服务器")
    }
    if http.statusCode == 401
      || (http.statusCode == 403 && APIClient.isTokenInvalidForbiddenBody(data))
    {
      session.handleExternalUnauthorized()
      throw MediaServerAccountBindingError.unauthorized
    }
    guard (200..<300).contains(http.statusCode) else {
      throw MediaServerAccountBindingError.message(
        parseErrorMessage(from: data, fallback: "媒体服务器账号验证失败，请检查凭据"))
    }
    let envelope = try JSONDecoder().decode(Envelope<MediaServerAccountBindingDTO>.self, from: data)
    guard envelope.success, let updated = envelope.data else {
      throw MediaServerAccountBindingError.message(envelope.message ?? "绑定媒体服务器账号失败")
    }
    invalidateCache()
    return updated
  }

  static func unbind(session: NativeSession, server: String) async throws {
    let auth = try session.playbackAuthorization()
    let url = try buildURL(
      address: auth.address, segments: ["mediaserver", "account-bindings", server])
    var request = URLRequest(url: url)
    request.httpMethod = "DELETE"
    request.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let (data, response) = try await sharedSession.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw MediaServerAccountBindingError.message("无法连接服务器")
    }
    if http.statusCode == 401
      || (http.statusCode == 403 && APIClient.isTokenInvalidForbiddenBody(data))
    {
      session.handleExternalUnauthorized()
      throw MediaServerAccountBindingError.unauthorized
    }
    guard (200..<300).contains(http.statusCode) else {
      throw MediaServerAccountBindingError.message(
        parseErrorMessage(from: data, fallback: "解绑媒体服务器账号失败"))
    }
    invalidateCache()
  }
}
