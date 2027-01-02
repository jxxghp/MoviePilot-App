import CryptoKit
import Foundation
import MoviePilotCore
import Security
import UIKit

#if canImport(TVServices)
  import TVServices
#endif

/// 将「继续观看」与「最近入库」写入 App Group，并异步将前 10 条海报/剧照缓存至共享容器，
/// 供 `MoviePilotTVTopShelf` 扩展在系统桌面可靠渲染（支持需鉴权与自签名 HTTPS 的 NAS 实例）。
enum TVTopShelfStore {
  static let appGroupID = "group.com.moviepilot.app.tv"
  static let snapshotKey = "moviepilot.tv.topshelf.v1"
  static let contentModeKey = "moviepilot.tv.topshelf.contentMode.v1"
  static let refreshConfigKey = "moviepilot.tv.topshelf.refreshConfig.v1"
  static let imageCacheDirectoryName = "topshelf-images"
  static let maxCachedImageCount = 10

  /// 读取或写入共享 Top Shelf 内容模式，主应用与扩展共享同一配置。
  nonisolated static var contentMode: TVTopShelfContentMode {
    get {
      let raw = UserDefaults(suiteName: appGroupID)?.string(forKey: contentModeKey)
      return TVTopShelfContentMode(rawValue: raw ?? "") ?? .continueAndLatest
    }
    set {
      UserDefaults(suiteName: appGroupID)?.set(newValue.rawValue, forKey: contentModeKey)
      #if canImport(TVServices)
        Task { @MainActor in
          TVTopShelfContentProvider.topShelfContentDidChange()
        }
      #endif
    }
  }

  /// 单个待缓存的 Top Shelf 图片条目（跨并发边界安全传递）。
  private struct ImageCacheTarget: Sendable {
    let remoteURL: URL
    let stem: String
  }

  /// 写入快照前的认证上下文快照，避免后台任务直接读取 `@MainActor` 状态。
  private struct DownloadAuthContext: Sendable {
    let instanceOrigin: WebOrigin?
    let bearerToken: String?
    let cookieHeader: String?
    let cfAccessToken: String?
  }

  @MainActor
  private static var imageSyncTask: Task<Void, Never>?

  /// 返回 App Group 共享容器内的 `topshelf-images/` 目录；未签名或容器不可用时返回 `nil`。
  nonisolated static func imageCacheDirectory(
    containerURL: URL? = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroupID)
  ) -> URL? {
    containerURL?.appendingPathComponent(imageCacheDirectoryName, isDirectory: true)
  }

  /// 基于远程图片地址生成稳定且无路径冲突的哈希文件名主干。
  nonisolated static func imageStem(for remoteURL: URL) -> String {
    let digest = SHA256.hash(data: Data(remoteURL.absoluteString.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
  }

  /// 查询指定远程地址是否已在共享缓存目录中落盘，命中则返回 `file://` 地址。
  nonisolated static func existingLocalImageURL(for remoteURL: URL, in directory: URL?) -> URL? {
    guard let directory else { return nil }
    let stem = imageStem(for: remoteURL)
    for ext in ["jpg", "png"] {
      let candidate = directory.appendingPathComponent("\(stem).\(ext)")
      if FileManager.default.fileExists(atPath: candidate.path) {
        return candidate
      }
    }
    return nil
  }

  /// 根据图片字节魔数判断推荐扩展名与标准化写入数据（确保 PineBoard 可直接解码 JPEG / PNG）。
  nonisolated static func normalizedImagePayload(from data: Data) -> (data: Data, ext: String)? {
    guard data.count > 16 else { return nil }
    let bytes = [UInt8](data.prefix(8))
    // JPEG: FF D8 FF
    if bytes.count >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
      return (data, "jpg")
    }
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if bytes.count >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E
      && bytes[3] == 0x47
    {
      return (data, "png")
    }
    // WebP / HEIC 等其它格式统一转码为 JPEG，防止扩展宿主无法解码
    guard let image = UIImage(data: data),
      let jpeg = image.jpegData(compressionQuality: 0.86)
    else { return nil }
    return (jpeg, "jpg")
  }

  /// 清理 `topshelf-images/` 目录中不再被当前前 10 项引用的过期图片文件。
  nonisolated static func pruneStaleImages(in directory: URL, keeping keptFileNames: Set<String>) {
    guard
      let files = try? FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
      )
    else { return }
    for fileURL in files {
      if !keptFileNames.contains(fileURL.lastPathComponent) {
        try? FileManager.default.removeItem(at: fileURL)
      }
    }
  }

  /// 构造优先引用本地缓存文件、缺失时回退远程地址的 Top Shelf 快照。
  nonisolated static func buildSnapshot(
    continueWatching: [TVTopShelfItemSnapshot],
    latest: [TVTopShelfItemSnapshot],
    localURLByRemoteString: [String: URL],
    updatedAt: Date = Date()
  ) -> TVTopShelfSnapshot {
    func applyLocal(_ items: [TVTopShelfItemSnapshot]) -> [TVTopShelfItemSnapshot] {
      items.map { item in
        let resolvedImage: String?
        if let raw = item.imageURL, let localURL = localURLByRemoteString[raw] {
          resolvedImage = localURL.absoluteString
        } else {
          resolvedImage = item.imageURL
        }
        return TVTopShelfItemSnapshot(
          id: item.id,
          title: item.title,
          subtitle: item.subtitle,
          imageURL: resolvedImage,
          server: item.server,
          itemID: item.itemID,
          progressPercent: item.progressPercent
        )
      }
    }
    return TVTopShelfSnapshot(
      updatedAt: updatedAt,
      continueWatching: applyLocal(continueWatching),
      latest: applyLocal(latest)
    )
  }

  /// 保存 Top Shelf 快照并在后台下载前 10 项海报到 App Group 共享目录。
  @MainActor
  static func save(continueWatching: [TVMediaCard], latest: [TVMediaCard]) {
    guard let defaults = UserDefaults(suiteName: appGroupID) else { return }
    let cacheDir = imageCacheDirectory()
    let address = TVSessionManager.shared.activeServerAddress
    let settings = TVSessionManager.shared.imageSettings
    let authContext = DownloadAuthContext(
      instanceOrigin: address?.origin,
      bearerToken: TVSessionManager.shared.activeToken,
      cookieHeader: address.flatMap { TVSessionManager.shared.currentResourceCookieHeader(for: $0.url) },
      cfAccessToken: address.flatMap { CloudflareAccessCredentialRegistry.shared.accessToken(for: $0) }
    )

    func resolveRemoteURL(for raw: String?) -> URL? {
      guard let address else {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
          let url = URL(string: trimmed),
          let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme)
        else { return nil }
        return url
      }
      return TVMediaAPI.imageURL(raw: raw, maxWidth: 1280, address: address, settings: settings)
    }

    var localURLByRemote: [String: URL] = [:]
    var downloadTargets: [ImageCacheTarget] = []
    var seenStems = Set<String>()

    func makeItem(_ card: TVMediaCard, subtitle: String?, progress: Double?) -> TVTopShelfItemSnapshot? {
      guard case .mediaServer(let server, let itemID) = card.source else { return nil }
      let remoteURL = resolveRemoteURL(for: card.backdropURL ?? card.posterURL)
      if let remoteURL {
        if let cached = existingLocalImageURL(for: remoteURL, in: cacheDir) {
          localURLByRemote[remoteURL.absoluteString] = cached
        }
        let stem = imageStem(for: remoteURL)
        if downloadTargets.count < maxCachedImageCount && seenStems.insert(stem).inserted {
          downloadTargets.append(ImageCacheTarget(remoteURL: remoteURL, stem: stem))
        }
      }
      return TVTopShelfItemSnapshot(
        id: card.id,
        title: card.title,
        subtitle: subtitle,
        imageURL: remoteURL?.absoluteString,
        server: server,
        itemID: itemID,
        progressPercent: progress
      )
    }

    let cw = continueWatching.prefix(8).compactMap { card in
      makeItem(card, subtitle: card.subtitle, progress: card.progressPercent)
    }
    let recents = latest.prefix(8).compactMap { card in
      makeItem(card, subtitle: card.subtitle ?? card.year, progress: nil)
    }

    let initialSnapshot = buildSnapshot(
      continueWatching: cw,
      latest: recents,
      localURLByRemoteString: localURLByRemote
    )
    if let data = try? JSONEncoder().encode(initialSnapshot) {
      defaults.set(data, forKey: snapshotKey)
    }

    guard let cacheDir, !downloadTargets.isEmpty else { return }
    let suiteID = appGroupID
    let key = snapshotKey
    let initialLocalMap = localURLByRemote
    let pendingTargets = downloadTargets

    imageSyncTask?.cancel()
    imageSyncTask = Task.detached(priority: .utility) {
      try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
      var resolvedLocalMap = initialLocalMap
      var keptFiles = Set<String>()

      for target in pendingTargets {
        if Task.isCancelled { return }
        if let existing = existingLocalImageURL(for: target.remoteURL, in: cacheDir) {
          resolvedLocalMap[target.remoteURL.absoluteString] = existing
          keptFiles.insert(existing.lastPathComponent)
          continue
        }
        if let saved = await downloadImage(target, into: cacheDir, auth: authContext) {
          resolvedLocalMap[target.remoteURL.absoluteString] = saved
          keptFiles.insert(saved.lastPathComponent)
        }
      }

      if Task.isCancelled { return }
      pruneStaleImages(in: cacheDir, keeping: keptFiles)

      let refreshed = buildSnapshot(
        continueWatching: cw,
        latest: recents,
        localURLByRemoteString: resolvedLocalMap
      )
      if let data = try? JSONEncoder().encode(refreshed),
        let sharedDefaults = UserDefaults(suiteName: suiteID)
      {
        sharedDefaults.set(data, forKey: key)
        #if canImport(TVServices)
          await MainActor.run {
            TVTopShelfContentProvider.topShelfContentDidChange()
          }
        #endif
      }
    }
  }

  /// 通过受信任的 TV 图片会话下载单张 Top Shelf 图片并写入共享容器。
  nonisolated private static func downloadImage(
    _ target: ImageCacheTarget,
    into directory: URL,
    auth: DownloadAuthContext
  ) async -> URL? {
    var req = URLRequest(url: target.remoteURL)
    req.timeoutInterval = 12
    if let origin = auth.instanceOrigin, WebOrigin(url: target.remoteURL) == origin {
      if let token = auth.bearerToken, !token.isEmpty {
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      }
      if let cookie = auth.cookieHeader, !cookie.isEmpty {
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
      }
      if let cfToken = auth.cfAccessToken, !cfToken.isEmpty {
        req.setValue(cfToken, forHTTPHeaderField: "cf-access-token")
      }
    }
    guard let (data, response) = try? await TVNetworkSession.imageSession.data(for: req),
      let http = response as? HTTPURLResponse,
      (200...299).contains(http.statusCode),
      let payload = normalizedImagePayload(from: data)
    else { return nil }

    let fileURL = directory.appendingPathComponent("\(target.stem).\(payload.ext)")
    do {
      try payload.data.write(to: fileURL, options: .atomic)
      return fileURL
    } catch {
      return nil
    }
  }

  /// Top Shelf 后台自刷新的非敏感服务器配置（仅存地址与服务器名，绝不含令牌）。
  struct RefreshDescriptor: Codable, Sendable {
    let serverURL: String
    let mediaServerName: String
  }

  private static let sharedKeychainService = "com.moviepilot.app.tv.topshelf.token"
  private static let sharedKeychainAccount = "active-session"

  /// 将当前会话的访问令牌写入 App Group 共享 Keychain（仅签名构建可用，模拟器自动静默降级）。
  nonisolated static func syncSharedCredentials(
    serverURL: String?,
    mediaServerName: String?,
    token: String?
  ) {
    guard let defaults = UserDefaults(suiteName: appGroupID) else { return }
    guard let serverURL, !serverURL.isEmpty,
      let mediaServerName, !mediaServerName.isEmpty,
      let token, !token.isEmpty
    else {
      defaults.removeObject(forKey: refreshConfigKey)
      deleteSharedToken()
      return
    }
    let desc = RefreshDescriptor(serverURL: serverURL, mediaServerName: mediaServerName)
    if let data = try? JSONEncoder().encode(desc) {
      defaults.set(data, forKey: refreshConfigKey)
    }
    saveSharedToken(token)
  }

  nonisolated private static func saveSharedToken(_ token: String) {
    let baseQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: sharedKeychainService,
      kSecAttrAccount as String: sharedKeychainAccount,
      kSecAttrAccessGroup as String: appGroupID,
    ]
    SecItemDelete(baseQuery as CFDictionary)
    var addQuery = baseQuery
    addQuery[kSecValueData as String] = Data(token.utf8)
    addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    _ = SecItemAdd(addQuery as CFDictionary, nil)
  }

  nonisolated private static func deleteSharedToken() {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: sharedKeychainService,
      kSecAttrAccount as String: sharedKeychainAccount,
      kSecAttrAccessGroup as String: appGroupID,
    ]
    SecItemDelete(query as CFDictionary)
  }

  static func load() -> TVTopShelfSnapshot? {
    guard let defaults = UserDefaults(suiteName: appGroupID),
      let data = defaults.data(forKey: snapshotKey)
    else { return nil }
    return try? JSONDecoder().decode(TVTopShelfSnapshot.self, from: data)
  }
}
