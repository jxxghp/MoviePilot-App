import Foundation
import Testing

@testable import MoviePilotSession

/// 环回代理测试用的合成上游响应。
private struct LoopbackUpstreamReply: Sendable {
  var status = 200
  var headers: [String: String] = [:]
  var body = Data()
  var redirect: URL?
}

/// 按完整 URL 路由的合成上游；所有状态受锁保护，仅服务本测试套件。
private final class LoopbackUpstreamState: @unchecked Sendable {
  private let lock = NSLock()
  private var replies: [String: LoopbackUpstreamReply] = [:]
  private var captured: [URLRequest] = []

  func reset(_ replies: [String: LoopbackUpstreamReply]) {
    lock.withLock {
      self.replies = replies
      captured = []
    }
  }

  func answer(_ request: URLRequest) -> LoopbackUpstreamReply? {
    lock.withLock {
      captured.append(request)
      return replies[request.url?.absoluteString ?? ""]
    }
  }

  func requests(to url: String) -> [URLRequest] {
    lock.withLock { captured.filter { $0.url?.absoluteString == url } }
  }

  func allRequests() -> [URLRequest] { lock.withLock { captured } }
}

/// 拦截代理的全部上游请求，保证测试不访问外网。
private final class LoopbackUpstreamProtocol: URLProtocol, @unchecked Sendable {
  static let state = LoopbackUpstreamState()

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url, let reply = Self.state.answer(request) else {
      client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
      return
    }
    if let redirect = reply.redirect,
      let response = HTTPURLResponse(
        url: url, statusCode: 302, httpVersion: "HTTP/1.1",
        headerFields: ["Location": redirect.absoluteString])
    {
      var target = request
      target.url = redirect
      client?.urlProtocol(self, wasRedirectedTo: target, redirectResponse: response)
      return
    }
    guard
      let response = HTTPURLResponse(
        url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)
    else { return }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: reply.body)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

@Suite(.serialized)
struct LoopbackAuthProxyTests {
  private static let credentialHeaders = [
    "Cookie": "synthetic-resource=1",
    "Authorization": "Bearer synthetic.session.token",
    "User-Agent": "SyntheticPlayer/1.0",
  ]

  /// 用内存上游驱动真实环回代理。
  private func makeProxy(target: String) throws -> (LoopbackAuthProxy, URL) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [LoopbackUpstreamProtocol.self]
    let proxy = try LoopbackAuthProxy(
      target: try #require(URL(string: target)), headers: Self.credentialHeaders,
      configuration: configuration)
    return (proxy, try proxy.start())
  }

  /// 通过系统网络栈请求代理地址。
  private func fetch(_ url: URL, headers: [String: String] = [:], method: String = "GET")
    async throws -> (Data, HTTPURLResponse)
  {
    var request = URLRequest(url: url)
    request.httpMethod = method
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
    return (data, try #require(response as? HTTPURLResponse))
  }

  /// 本地转码使用相对分片 URI、无扩展名接口和同源授权，播放端需要能看到真实的格式。
  @Test func rewritesLocalLibraryHLS() async throws {
    for mode in ["aac", "720", "remux", "burn0123456789ab"] {
      let id = String(repeating: "b", count: 32)
      let query = "itemid=\(id)&server=MoviePilot+Local&media_source_id=\(id)_\(mode)"
      let stream = "https://example.test/mp/api/v1/mediaserver/stream?\(query)"
      let segment = "\(stream)&segment=10.ts"
      let playlist = "#EXTM3U\n#EXTINF:6.0,\nstream?\(query)&segment=10.ts\n#EXT-X-ENDLIST\n"
      LoopbackUpstreamProtocol.state.reset([
        stream: LoopbackUpstreamReply(
          headers: ["Content-Type": "application/vnd.apple.mpegurl"], body: Data(playlist.utf8)),
        segment: LoopbackUpstreamReply(
          headers: ["Content-Type": "video/mp2t"], body: Data("part".utf8)),
      ])
      let (proxy, local) = try makeProxy(target: stream)
      defer { proxy.close() }
      #expect(local.pathExtension == "m3u8")
      let (body, _) = try await fetch(local, headers: ["Range": "bytes=0-1"])
      let lines = String(decoding: body, as: UTF8.self).components(separatedBy: "\n")
      let line = try #require(lines.first { $0.hasPrefix("http://127.0.0.1:") })
      let url = try #require(URL(string: line))
      #expect(url.pathExtension == "ts")
      #expect(url.query == nil)
      let (part, _) = try await fetch(url)
      #expect(part == Data("part".utf8))
      let request = try #require(LoopbackUpstreamProtocol.state.requests(to: segment).first)
      #expect(
        request.value(forHTTPHeaderField: "Authorization")
          == Self.credentialHeaders["Authorization"])
      let original = try #require(LoopbackUpstreamProtocol.state.requests(to: stream).first)
      #expect(original.value(forHTTPHeaderField: "Range") == nil)
    }
  }

  /// 通过真实环回请求读取自适应主清单、两档子清单及对应分片，验证逐层授权与范围请求。
  @Test func followsLocalAdaptivePlaylists() async throws {
    let id = String(repeating: "c", count: 32)
    let query = "itemid=\(id)&server=MoviePilot+Local&media_source_id=\(id)_auto"
    let master = "https://example.test/mp/api/v1/mediaserver/stream?\(query)"
    let variants = ["720.m3u8", "480.m3u8"]
    var replies: [String: LoopbackUpstreamReply] = [:]
    var playlist = "#EXTM3U\n"
    for quality in variants {
      let child = master + "&quality=" + quality
      playlist += "#EXT-X-STREAM-INF:BANDWIDTH=500000\nstream?\(query)&quality=\(quality)\n"
      let part =
        "#EXTM3U\n#EXTINF:5,\nstream?\(query)&quality=\(quality)&segment=0.ts\n#EXT-X-ENDLIST\n"
      replies[child] = LoopbackUpstreamReply(body: Data(part.utf8))
      replies[child + "&segment=0.ts"] = LoopbackUpstreamReply(body: Data(quality.utf8))
    }
    replies[master] = LoopbackUpstreamReply(body: Data(playlist.utf8))
    LoopbackUpstreamProtocol.state.reset(replies)
    let (proxy, local) = try makeProxy(target: master)
    defer { proxy.close() }
    #expect(local.pathExtension == "m3u8")
    let range = ["Range": "bytes=0-1"]
    let (data, _) = try await fetch(local, headers: range)
    let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").filter {
      !$0.hasPrefix("#")
    }
    #expect(lines.count == 2)
    for (line, quality) in zip(lines, variants) {
      let childURL = try #require(URL(string: String(line)))
      #expect(
        childURL.host == "127.0.0.1" && childURL.pathExtension == "m3u8" && childURL.query == nil)
      let (child, _) = try await fetch(childURL, headers: range)
      let path = try #require(
        String(decoding: child, as: UTF8.self).split(separator: "\n").first { !$0.hasPrefix("#") })
      let segmentURL = try #require(URL(string: String(path)))
      #expect(
        segmentURL.host == "127.0.0.1" && segmentURL.pathExtension == "ts"
          && segmentURL.query == nil)
      let (body, _) = try await fetch(segmentURL, headers: range)
      #expect(body == Data(quality.utf8))
    }
    for url in replies.keys {
      let request = try #require(LoopbackUpstreamProtocol.state.requests(to: url).first)
      #expect(
        request.value(forHTTPHeaderField: "Authorization")
          == Self.credentialHeaders["Authorization"])
      #expect(
        request.value(forHTTPHeaderField: "Range") == (url.hasSuffix(".ts") ? "bytes=0-1" : nil))
    }
  }

  /// 恶意清单不能让播放器离开实例、读取另一条目或混用不同码率的分片。
  @Test func rejectsUnexpectedLocalPlaylistChildren() async throws {
    let id = String(repeating: "d", count: 32)
    let query = "itemid=\(id)&server=MoviePilot+Local&media_source_id=\(id)_auto"
    let master = "https://example.test/mp/api/v1/mediaserver/stream?\(query)"
    let invalid = [
      "https://other.test/mp/api/v1/mediaserver/stream?\(query)&quality=720.m3u8",
      "/other/api/v1/mediaserver/stream?\(query)&quality=720.m3u8",
      "stream?\(query)&quality=1080.m3u8", "stream?\(query)&quality=480.m3u8&quality=720.m3u8",
      "stream?\(query)&segment=2.ts", "stream?\(query)&quality=720.m3u8&segment=0.ts",
      "stream?\(query.replacingOccurrences(of: id, with: String(repeating: "e", count: 32)))&quality=720.m3u8",
      "stream?\(query)&quality=480.m3u8&token=other",
    ]
    let playlist = "#EXTM3U\n" + invalid.joined(separator: "\n")
    LoopbackUpstreamProtocol.state.reset([master: LoopbackUpstreamReply(body: Data(playlist.utf8))])
    let (proxy, local) = try makeProxy(target: master)
    defer { proxy.close() }
    let (body, _) = try await fetch(local)
    let lines = String(decoding: body, as: UTF8.self).split(separator: "\n").dropFirst()
    #expect(lines.count == invalid.count)
    for line in lines {
      let url = try #require(URL(string: String(line)))
      try #require(url.host == "127.0.0.1" && url.query == nil)
      let (_, response) = try await fetch(url)
      #expect(response.statusCode == 403)
    }
  }

  /// 非法或不完整的本地清单不能原样交由播放器解释。
  @Test func invalidLocalHLSFailsClosed() async throws {
    let id = String(repeating: "d", count: 32)
    let master =
      "https://example.test/mp/api/v1/mediaserver/stream?itemid=\(id)&server=MoviePilot+Local&media_source_id=\(id)_auto"
    let raw = Data("https://other.test/stream\n".utf8)
    for status in [200, 206] {
      LoopbackUpstreamProtocol.state.reset([
        master: LoopbackUpstreamReply(
          status: status, headers: ["Content-Range": "bytes 0-25/500"], body: raw)
      ])
      let (proxy, local) = try makeProxy(target: master)
      defer { proxy.close() }
      let (body, response) = try await fetch(local)
      #expect(body.isEmpty)
      #expect(response.statusCode == 502)
    }
  }

  /// 无后缀的 STRM 通过对齐的 UDF 描述符确认格式，普通数据不触发镜像播放。
  @Test func identifiesDiscOnlyAtAlignedVolumeDescriptors() async throws {
    let target = "https://example.test/opaque?ticket=range"
    let (proxy, local) = try makeProxy(target: target)
    defer { proxy.close() }
    for offset in [2049, 2060] {
      var body = Data(repeating: 0, count: 32768)
      body.replaceSubrange(offset..<(offset + 5), with: "NSR03".utf8)
      LoopbackUpstreamProtocol.state.reset([
        target: LoopbackUpstreamReply(
          status: 206, headers: ["Content-Range": "bytes 32768-65535/90470000000"], body: body)
      ])
      let isDisc = await LoopbackAuthProxy.hasUDFVolume(at: local)
      #expect(isDisc == (offset == 2049))
      let request = try #require(LoopbackUpstreamProtocol.state.requests(to: target).first)
      #expect(request.value(forHTTPHeaderField: "Range") == "bytes=32768-65535")
    }
  }

  /// 代理只向解码器提供扩展名，不改变上游签名或区间。
  @Test func isoHintPreservesOpaqueRangeRequest() async throws {
    let target = "https://example.test/stream?ticket=signed"
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [LoopbackUpstreamProtocol.self]
    LoopbackUpstreamProtocol.state.reset([
      target: LoopbackUpstreamReply(
        status: 206, headers: ["Content-Range": "bytes 2-3/4"], body: Data([2, 3]))
    ])
    let proxy = try LoopbackAuthProxy(
      target: #require(URL(string: target)), isoImage: true, configuration: configuration)
    defer { proxy.close() }
    let local = try proxy.start()
    #expect(local.pathExtension == "iso")
    #expect(local.query == nil)
    let (data, response) = try await fetch(local, headers: ["Range": "bytes=2-3"])
    #expect(response.statusCode == 206)
    #expect(data == Data([2, 3]))
    let request = try #require(LoopbackUpstreamProtocol.state.requests(to: target).first)
    #expect(request.value(forHTTPHeaderField: "Range") == "bytes=2-3")
  }

  @Test func rejectsUnsupportedTargetScheme() {
    #expect(throws: LoopbackAuthProxyError.unsupportedTarget) {
      _ = try LoopbackAuthProxy(target: URL(fileURLWithPath: "/tmp/synthetic.mkv"))
    }
  }

  @Test func exposesLoopbackAddressWithoutCredentials() throws {
    LoopbackUpstreamProtocol.state.reset([:])
    let (proxy, local) = try makeProxy(target: "https://example.test/api/stream.mkv?token=secret")
    defer { proxy.close() }
    #expect(local.scheme == "http")
    #expect(local.host == "127.0.0.1")
    #expect(local.pathExtension == "mkv")
    #expect(local.query == nil)
    #expect(!local.absoluteString.contains("secret"))
  }

  @Test func rejectsRequestsWithoutSessionToken() async throws {
    LoopbackUpstreamProtocol.state.reset([:])
    let (proxy, local) = try makeProxy(target: "https://example.test/stream")
    defer { proxy.close() }
    let port = try #require(local.port)
    let forged = try #require(URL(string: "http://127.0.0.1:\(port)/deadbeef/stream"))
    let (_, response) = try await fetch(forged)
    #expect(response.statusCode == 403)
    let (_, post) = try await fetch(local, method: "POST")
    #expect(post.statusCode == 405)
    #expect(LoopbackUpstreamProtocol.state.allRequests().isEmpty)
  }

  @Test func forwardsRangeAndSameOriginCredentials() async throws {
    let target = "https://example.test/stream"
    LoopbackUpstreamProtocol.state.reset([
      target: LoopbackUpstreamReply(
        status: 206,
        headers: [
          "Content-Type": "video/x-matroska", "Content-Length": "4",
          "Content-Range": "bytes 2-5/10",
        ],
        body: Data("2345".utf8))
    ])
    let (proxy, local) = try makeProxy(target: target)
    defer { proxy.close() }
    let (data, response) = try await fetch(local, headers: ["Range": "bytes=2-5"])
    #expect(response.statusCode == 206)
    #expect(String(decoding: data, as: UTF8.self) == "2345")
    #expect(response.value(forHTTPHeaderField: "Content-Range") == "bytes 2-5/10")
    #expect(response.value(forHTTPHeaderField: "Accept-Ranges") == "bytes")
    #expect(response.value(forHTTPHeaderField: "Content-Type") == "video/x-matroska")

    let upstream = try #require(LoopbackUpstreamProtocol.state.requests(to: target).first)
    #expect(upstream.value(forHTTPHeaderField: "Range") == "bytes=2-5")
    #expect(upstream.value(forHTTPHeaderField: "Cookie") == "synthetic-resource=1")
    #expect(
      upstream.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic.session.token")
    #expect(upstream.value(forHTTPHeaderField: "Accept-Encoding") == "identity")
  }

  @Test func stripsCredentialsOnCrossOriginRedirect() async throws {
    let target = "https://example.test/stream"
    let cdn = "https://cdn.test/media/file.mkv"
    LoopbackUpstreamProtocol.state.reset([
      target: LoopbackUpstreamReply(redirect: URL(string: cdn)),
      cdn: LoopbackUpstreamReply(headers: ["Content-Length": "2"], body: Data("ok".utf8)),
    ])
    let (proxy, local) = try makeProxy(target: target)
    defer { proxy.close() }
    let (data, response) = try await fetch(local)
    #expect(response.statusCode == 200)
    #expect(String(decoding: data, as: UTF8.self) == "ok")

    let redirected = try #require(LoopbackUpstreamProtocol.state.requests(to: cdn).first)
    #expect(redirected.value(forHTTPHeaderField: "Cookie") == nil)
    #expect(redirected.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(redirected.value(forHTTPHeaderField: "User-Agent") == "SyntheticPlayer/1.0")
  }

  @Test func rewritesPlaylistAndRoutesSegmentsThroughProxy() async throws {
    let target = "https://example.test/hls/master.m3u8"
    let sameOriginSegment = "https://example.test/hls/seg1.ts"
    let crossOriginSegment = "https://cdn.test/seg2.ts"
    let key = "https://example.test/hls/key.bin"
    let playlist = [
      "#EXTM3U",
      "#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\",IV=0x1",
      "#EXTINF:4.0,",
      "seg1.ts",
      "#EXTINF:4.0,",
      crossOriginSegment,
      "#EXT-X-ENDLIST",
    ].joined(separator: "\n")
    LoopbackUpstreamProtocol.state.reset([
      target: LoopbackUpstreamReply(
        headers: ["Content-Type": "application/vnd.apple.mpegurl"], body: Data(playlist.utf8)),
      sameOriginSegment: LoopbackUpstreamReply(body: Data("one".utf8)),
      crossOriginSegment: LoopbackUpstreamReply(body: Data("two".utf8)),
      key: LoopbackUpstreamReply(body: Data("key".utf8)),
    ])
    let (proxy, local) = try makeProxy(target: target)
    defer { proxy.close() }
    let (data, response) = try await fetch(local)
    #expect(response.statusCode == 200)
    let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
    #expect(lines.count == 7)
    #expect(response.value(forHTTPHeaderField: "Content-Length") == String(data.count))

    let prefix = "http://127.0.0.1:\(try #require(local.port))/"
    let segmentOne = try #require(URL(string: lines[3]))
    let segmentTwo = try #require(URL(string: lines[5]))
    #expect(lines[3].hasPrefix(prefix) && lines[3].hasSuffix(".ts"))
    #expect(lines[5].hasPrefix(prefix) && lines[5].hasSuffix(".ts"))
    let keyLine = lines[1]
    #expect(keyLine.hasPrefix("#EXT-X-KEY:METHOD=AES-128,URI=\"\(prefix)"))
    #expect(keyLine.hasSuffix(".bin\",IV=0x1"))
    #expect(!String(decoding: data, as: UTF8.self).contains("cdn.test"))

    let (one, _) = try await fetch(segmentOne)
    let (two, _) = try await fetch(segmentTwo)
    #expect(String(decoding: one, as: UTF8.self) == "one")
    #expect(String(decoding: two, as: UTF8.self) == "two")

    let sameOrigin = try #require(
      LoopbackUpstreamProtocol.state.requests(to: sameOriginSegment).first)
    #expect(sameOrigin.value(forHTTPHeaderField: "Cookie") == "synthetic-resource=1")
    let crossOrigin = try #require(
      LoopbackUpstreamProtocol.state.requests(to: crossOriginSegment).first)
    #expect(crossOrigin.value(forHTTPHeaderField: "Cookie") == nil)
    #expect(crossOrigin.value(forHTTPHeaderField: "Authorization") == nil)
  }

  @Test func stopsServingAfterClose() async throws {
    LoopbackUpstreamProtocol.state.reset([
      "https://example.test/stream": LoopbackUpstreamReply(body: Data("ok".utf8))
    ])
    let (proxy, local) = try makeProxy(target: "https://example.test/stream")
    proxy.close()
    try await Task.sleep(nanoseconds: 200_000_000)
    await #expect(throws: (any Error).self) {
      _ = try await fetch(local)
    }
  }
}
