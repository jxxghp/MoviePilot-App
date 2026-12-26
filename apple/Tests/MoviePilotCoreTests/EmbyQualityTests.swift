import Foundation
import MoviePilotCore
import Testing

/// 与 Android、鸿蒙使用一致的反代、片源、旧会话和清理范围边界。
struct EmbyQualityTests {
  /// 仅使用合成的媒体信息。
  private func sample(
    _ session: String = "one", host: String = "media.test", item: String = "123",
    source: String = "v1", extra: String = "", kind: PlaybackRouteKind = .serverLan,
    redirected: Bool = false, audio: Bool = false
  ) -> EmbyDirectSession? {
    let url =
      "https://\(host)/edge/emby/Videos/\(item)/stream?static=true&MediaSourceId=\(source)&PlaySessionId=\(session)\(extra)"
    let route = PlaybackRouteCandidate(
      kind: kind, url: url, headers: ["X-Emby-Token": "synthetic", "Other": "ignored"])
    return EmbyDirectSession(
      route: route, preparedURL: URL(string: redirected ? "https://cdn.test/video" : url)!,
      serverType: "Emby", isAudio: audio, sourceID: source, sessionID: session)
  }

  /// 三档转码均重建查询，原画保持独立路由。
  @Test func levels() throws {
    let route = try #require(sample())
    #expect(route.headers.count == 1)
    #expect(route.playlist(.original, deviceID: "device") == nil)
    for (quality, height, rate) in [(EmbyQuality.fullHD, 1080, 8), (.hd, 720, 4), (.sd, 480, 2)] {
      let url = try #require(route.playlist(quality, deviceID: "device"))
      #expect(url.path == "/edge/emby/Videos/123/master.m3u8")
      let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
      #expect(query.contains(.init(name: "MaxHeight", value: String(height))))
      #expect(query.contains(.init(name: "VideoBitrate", value: String(rate * 1_000_000))))
      #expect(!query.contains { $0.name == "static" })
    }
    #expect(
      route.stopURL(deviceID: "device")?.absoluteString
        == "https://media.test/edge/emby/Videos/ActiveEncodings?DeviceId=device&PlaySessionId=one")
    #expect(route.stopURL(deviceID: " ") == nil)
  }

  /// 转码仅接受同一版本的新会话，拒绝代理、跨站、错位和重复身份。
  @Test func continuity() throws {
    let first = try #require(sample())
    #expect(sample("two")?.canReplace(first) == true)
    #expect(!first.canReplace(first))
    #expect(sample("two", host: "different.test")?.canReplace(first) == false)
    #expect(sample("two", item: "456")?.canReplace(first) == false)
    #expect(sample("two", source: "v2")?.canReplace(first) == false)
    #expect(sample(extra: "&PlaySessionId=one") == nil)
    #expect(sample(redirected: true) == nil)
    #expect(sample(kind: .mpProxy) == nil)
    #expect(sample(audio: true) == nil)
  }
}
