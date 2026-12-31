import Foundation
import MoviePilotCore
import Testing

/// 模拟宿主终态和无网络，不连接真实实例。
private final class PlaybackTestProtocol: URLProtocol, @unchecked Sendable {
  /// 只接管测试实例。
  override class func canInit(with request: URLRequest) -> Bool { true }

  /// 请求不需改写。
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  /// 断网时不发送回执，撤销场景下立即推送停止。
  override func startLoading() {
    guard let url = request.url, url.path == "/revoke",
      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
    else {
      client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
      return
    }
    let json = #"{"success":true,"data":{"state":"stopped","remaining_ms":0,"reason":"撤销"}}"#
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(json.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  /// 回复同步完成，无后台请求。
  override func stopLoading() {}
}

/// 直接驱动 iOS 和 tvOS 共用控制器。
@MainActor
struct LocalPlaybackControlTests {
  /// 两套清单解码约定下均应在失联或撤销时停止且不再允许恢复。
  @Test(arguments: ["offline", "revoke"])
  func stopsOnce(_ mode: String) async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [PlaybackTestProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let url = try #require(URL(string: "https://example.invalid/" + mode))
    var reasons: [String] = []
    let control = LocalPlaybackControl(
      request: URLRequest(url: url), session: session, position: { 500 },
      terminate: { reasons.append($0 ?? "") }
    )
    let decoder = JSONDecoder()
    if mode == "offline" { decoder.keyDecodingStrategy = .convertFromSnakeCase }
    let json = #"{"state":"ready","remaining_ms":200,"reason":"截止"}"#
    let lease = try decoder.decode(LocalPlaybackLease.self, from: Data(json.utf8))
    #expect(control.start(lease))
    try await Task.sleep(for: .milliseconds(350))
    control.resume { Issue.record("终态被恢复") }
    #expect(!control.validate())
    #expect(reasons == [mode == "offline" ? "截止" : "撤销"])
  }
}
