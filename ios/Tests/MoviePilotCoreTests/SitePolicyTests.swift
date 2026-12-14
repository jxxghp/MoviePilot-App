import Foundation
import Testing

@testable import MoviePilotCore

/// 对照站点系统设置目录，验证数值、联动、凭据保留和部分保存后的冲突处理。
struct SitePolicyTests {
  private let env: [String: JSONValue] = [
    "COOKIECLOUD_HOST": .string("remote"), "COOKIECLOUD_PASSWORD": .string("fixture"),
    "COOKIECLOUD_KEY": .null, "COOKIECLOUD_INTERVAL": .number(1440),
    "COOKIECLOUD_ENABLE_LOCAL": .bool(false),
    "COOKIECLOUD_BLACKLIST": .null, "COOKIECLOUD_AUTH_HEADER": .string("keep"),
    "SITEDATA_REFRESH_INTERVAL": .number(6), "SITE_MESSAGE": .bool(true),
    "SEARCH_RESOURCE_PAGES": .number(3),
    "BROWSER_EMULATION": .string("legacy"), "SITE_USER_AGENT": .null, "OCR_HOST": .string(""),
    "FLARESOLVERR_URL": .null, "IGNORED": .string("ignore"),
  ]

  /// 省略未改动、已完成、无关和被联动隐藏的字段。
  @Test func retryAfterPartialWrite() throws {
    let policy = try SitePolicy(environment: env)
    var draft = policy.initial
    #expect(draft.count == 14)
    draft["COOKIECLOUD_ENABLE_LOCAL"] = "true"
    draft["COOKIECLOUD_HOST"] = "hidden"
    draft["FLARESOLVERR_URL"] = "hidden"
    draft["COOKIECLOUD_PASSWORD"] = ""
    draft["COOKIECLOUD_INTERVAL"] = "0"
    draft["SEARCH_RESOURCE_PAGES"] = "7"
    var remote = env
    remote["COOKIECLOUD_PASSWORD"] = .string("")
    remote["SITE_MESSAGE"] = .bool(false)
    let latest = try SitePolicy(environment: remote)
    let patch = try policy.patch(draft, latest: latest)
    #expect(
      patch == [
        "COOKIECLOUD_ENABLE_LOCAL": .bool(true), "COOKIECLOUD_INTERVAL": .number(0),
        "SEARCH_RESOURCE_PAGES": .number(7),
      ])
    remote["SEARCH_RESOURCE_PAGES"] = .number(6)
    #expect(throws: SitePolicy.Failure.conflict) {
      try policy.patch(draft, latest: SitePolicy(environment: remote))
    }
  }

  /// 错误类型与超出范围的页数不能提交。
  @Test func rejectInvalidSettings() throws {
    let policy = try SitePolicy(environment: env)
    var remote = env
    remote["SITE_MESSAGE"] = .number(1)
    #expect(throws: SitePolicy.Failure.invalid) { try SitePolicy(environment: remote) }
    #expect(throws: SitePolicy.Failure.invalid) { try SitePolicy(environment: [:]) }
    for value in ["0", "", "-1", "1.5", "2147483648"] {
      var draft = policy.initial
      draft["SEARCH_RESOURCE_PAGES"] = value
      #expect(throws: SitePolicy.Failure.invalid) { try policy.patch(draft, latest: policy) }
    }
  }
}
