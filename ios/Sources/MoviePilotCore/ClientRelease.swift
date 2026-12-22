import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// 官方 iOS 客户端稳定版信息，版本与发行页都来自已发布的 IPA。
public struct ClientRelease: Sendable {
  public let version: String
  public let page: URL

  public static let releasesPage = URL(string: "https://github.com/jxxghp/MoviePilot-App/releases")!
  private static let releaseAPI = URL(
    string: "https://api.github.com/repos/jxxghp/MoviePilot-App/releases/latest")!

  /// 使用独立会话读取公开发布信息，不带 MoviePilot 实例的 Cookie 或访问令牌。
  public static func latest() async throws -> Self {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 15
    configuration.timeoutIntervalForResource = 20
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: releaseAPI, cachePolicy: .reloadIgnoringLocalCacheData)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    let (data, response) = try await session.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2 * 1024 * 1024 else {
      throw URLError(.badServerResponse)
    }
    let needsLegacyPackage: Bool
    if #available(iOS 17.4, *) {
      needsLegacyPackage = false
    } else {
      needsLegacyPackage = true
    }
    return try fromMetadata(data, needsLegacyPackage: needsLegacyPackage)
  }

  /// 稳定标签必须与当前平台文件匹配。固定仓库生成发行页地址，避免将远端字段用作跳转目标。
  static func fromMetadata(_ data: Data, needsLegacyPackage: Bool = false) throws -> Self {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let release = try decoder.decode(PublishedRelease.self, from: data)
    guard !release.draft, !release.prerelease, release.tagName.hasPrefix("v")
    else { throw URLError(.cannotParseResponse) }
    let version = String(release.tagName.dropFirst())
    let suffix = needsLegacyPackage ? "ios-legacy-unsigned.ipa" : "ios-unsigned.ipa"
    guard versionParts(version) != nil,
      release.assets.contains(where: { $0.name == "MoviePilot-\(version)-\(suffix)" })
    else { throw URLError(.cannotParseResponse) }
    return Self(
      version: version, page: releasesPage.appendingPathComponent("tag/\(release.tagName)"))
  }

  /// 依据发布版本比较，保留同版本重构的发行页入口供用户查看。
  public func isNewer(than installedVersion: String) -> Bool {
    guard let latest = Self.versionParts(version),
      let installed = Self.versionParts(installedVersion)
    else { return false }
    return installed.lexicographicallyPrecedes(latest)
  }

  /// 稳定发行的三段版本必须为非负十进制整数。
  private static func versionParts(_ version: String) -> [Int]? {
    let parts = version.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    let values = parts.compactMap { part -> Int? in
      guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
      return Int(part)
    }
    return values.count == parts.count ? values : nil
  }

  /// GitHub 元数据只读取稳定状态、标签和平台产物名。
  private struct PublishedRelease: Decodable {
    let tagName: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    /// 平台产物名用于校验该版本确实提供 iOS IPA。
    struct Asset: Decodable {
      let name: String
    }
  }
}
