import Foundation
import Testing

@testable import MoviePilotCore

/// 发布发现使用公开元数据夹具，覆盖平台产物、稳定版本与旧数据边界。
struct ClientReleaseTests {
  /// 只有确切的 iOS 产物能产生发行页地址，版本比较按数字进行。
  @Test func acceptsStableIosAsset() throws {
    let release = try ClientRelease.fromMetadata(
      metadata(asset: "MoviePilot-2.1.10-ios-unsigned.ipa"))
    #expect(release.version == "2.1.10")
    #expect(
      release.page.absoluteString == "https://github.com/jxxghp/MoviePilot-App/releases/tag/v2.1.10"
    )
    #expect(release.isNewer(than: "2.1.9"))
    #expect(!release.isNewer(than: "2.1.10"))
    #expect(!release.isNewer(than: "2.1.11"))
  }

  /// 旧系统只接受明确包含兼容包的发行。
  @Test func requiresLegacyAssetOnOlderIOS() throws {
    let release = try ClientRelease.fromMetadata(
      metadata(asset: "MoviePilot-2.1.10-ios-legacy-unsigned.ipa"), needsLegacyPackage: true)
    #expect(release.version == "2.1.10")
    #expect(throws: URLError.self) {
      try ClientRelease.fromMetadata(
        metadata(asset: "MoviePilot-2.1.10-ios-unsigned.ipa"), needsLegacyPackage: true)
    }
  }

  /// 末尾版本不一致、只有其他端产物或预发布时不给出升级结果。
  @Test func rejectsUnusableReleases() throws {
    for asset in ["MoviePilot-2.1.9-ios-unsigned.ipa", "MoviePilot-2.1.10-harmony-unsigned.hap"] {
      #expect(throws: URLError.self) { try ClientRelease.fromMetadata(metadata(asset: asset)) }
    }
    #expect(throws: URLError.self) {
      try ClientRelease.fromMetadata(
        metadata(asset: "MoviePilot-2.1.10-ios-unsigned.ipa", prerelease: true))
    }
  }

  /// 构造最小协议内容，不依赖网络、发布状态或任何凭据。
  private func metadata(asset: String, prerelease: Bool = false) -> Data {
    Data(
      """
      {"tag_name":"v2.1.10","draft":false,"prerelease":\(prerelease),"assets":[{"name":"\(asset)"}]}
      """.utf8)
  }
}
