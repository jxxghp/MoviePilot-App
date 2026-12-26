import Foundation
import MoviePilotCore
import Testing

@testable import MoviePilotAPI

private struct TestTorrentRecord: Decodable, Equatable, Sendable {
  let id: String
  let title: String
}

/// 隔离测试资源搜索 SSE 传输的 URLProtocol，按序回放预置响应并记录请求头与路径。
private final class ResourceSearchStreamURLProtocol: URLProtocol, @unchecked Sendable {
  struct StubResponse: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let chunks: [Data]
  }

  final class State: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [StubResponse] = []
    private var recorded: [URLRequest] = []

    func reset(_ queue: [StubResponse]) {
      lock.lock()
      defer { lock.unlock() }
      responses = queue
      recorded = []
    }

    func nextResponse(for request: URLRequest) -> StubResponse {
      lock.lock()
      defer { lock.unlock() }
      recorded.append(request)
      guard !responses.isEmpty else {
        return StubResponse(statusCode: 500, headers: [:], chunks: [])
      }
      return responses.removeFirst()
    }

    func requests() -> [URLRequest] {
      lock.lock()
      defer { lock.unlock() }
      return recorded
    }
  }

  static let state = State()

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let stub = Self.state.nextResponse(for: request)
    let response = HTTPURLResponse(
      url: request.url!,
      statusCode: stub.statusCode,
      httpVersion: "HTTP/1.1",
      headerFields: stub.headers
    )!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    for chunk in stub.chunks {
      client?.urlProtocol(self, didLoad: chunk)
    }
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

@Suite("站点资源流式搜索归约与资源 Cookie SSE 传输", .serialized)
struct ResourceSearchStreamTests {

  private func makeClient() throws -> APIClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ResourceSearchStreamURLProtocol.self]
    let address = try ServerAddress("https://mp.example.test")
    return try APIClient(address: address, token: "jwt-token-test", configuration: config)
  }

  /// 构造符合后端资源 Cookie 传输结构的合成 JWT（仅用于单测，不含真实签名）。
  private func makeResourceCookie(expiration: Int) throws -> String {
    let payload = try JSONEncoder().encode([
      "purpose": JSONValue.string("resource"),
      "exp": .number(Double(expiration)),
    ])
    .base64EncodedString()
    .replacingOccurrences(of: "=", with: "")
    .replacingOccurrences(of: "+", with: "-")
    .replacingOccurrences(of: "/", with: "_")
    return "MoviePilot=test.\(payload).signature"
  }

  @Test func appendProgressReplaceBatchAndDoneFollowWebContract() throws {
    var reducer = ResourceSearchStreamReducer<TestTorrentRecord>(itemKey: \.id)

    let s1 = try reducer.apply(
      jsonData: Data(
        """
        {"type":"append","stage":"searching","value":35,"text_i18n":"正在搜索 站点A (1/3)","total_items":2,"items":[{"id":"1","title":"Movie 4K"},{"id":"2","title":"Movie 1080p"}]}
        """.utf8))
    #expect(s1.items.map(\.id) == ["1", "2"])
    #expect(s1.progressText == "正在搜索 站点A (1/3)")
    #expect(s1.progressValue == 35)
    #expect(s1.totalItems == 2)
    #expect(!s1.isCompleted)

    // 重复 id 在增量阶段去重，heartbeat 保持原状态不变
    let s2 = try reducer.apply(
      jsonData: Data(
        """
        {"type":"append","stage":"searching","value":70,"text":"正在搜索 站点B","total_items":3,"items":[{"id":"2","title":"Movie 1080p"},{"id":"3","title":"Movie Remux"}]}
        """.utf8))
    #expect(s2.items.map(\.id) == ["1", "2", "3"])
    let hb = try reducer.apply(jsonData: Data(#"{"type":"heartbeat"}"#.utf8))
    #expect(hb.items.map(\.id) == ["1", "2", "3"])

    // 分批 replace_batch 未收齐前保留当前预览结果，收齐后原子替换
    let b0 = try reducer.apply(
      jsonData: Data(
        """
        {"type":"replace","stage":"filtered","value":100,"replace_batch":true,"batch_index":0,"batch_count":2,"total_items":2,"items":[{"id":"3","title":"Movie Remux"}]}
        """.utf8))
    #expect(b0.items.map(\.id) == ["1", "2", "3"])
    #expect(!b0.finalResultApplied)

    let b1 = try reducer.apply(
      jsonData: Data(
        """
        {"type":"append","stage":"filtered","value":100,"replace_batch":true,"batch_index":1,"batch_count":2,"total_items":2,"items":[{"id":"1","title":"Movie 4K"}]}
        """.utf8))
    #expect(b1.items.map(\.id) == ["3", "1"])
    #expect(b1.finalResultApplied)

    // 后端在 replace 之后的 done 省略 items，不能清空已提交的最终结果
    let done = try reducer.apply(
      jsonData: Data(
        """
        {"type":"done","stage":"done","text":"搜索完成，共 2 个资源","total_items":2}
        """.utf8))
    #expect(done.isCompleted)
    #expect(done.items.map(\.id) == ["3", "1"])
    let finished = try reducer.finish()
    #expect(finished.items.count == 2)
  }

  @Test func titleStreamDoneAppliesFinalListAndFilteredEmptyHint() throws {
    var reducer = ResourceSearchStreamReducer<TestTorrentRecord>(itemKey: \.id)
    _ = try reducer.apply(
      jsonData: Data(
        """
        {"type":"progress","stage":"filtering","value":98,"candidate_items":14,"match_counts":{"filter_rules":14,"filter_params":0}}
        """.utf8))
    let done = try reducer.apply(
      jsonData: Data(
        """
        {"type":"done","stage":"done","items":[],"total_items":0,"candidate_items":14}
        """.utf8))
    #expect(done.isCompleted)
    #expect(done.items.isEmpty)
    #expect(done.filteredEmptyMessage == "已搜索到 14 个候选资源，但均未命中当前过滤规则")
  }

  @Test func outOfOrderReplaceBatchAndIncompleteStreamThrow() throws {
    var reducer = ResourceSearchStreamReducer<TestTorrentRecord>(itemKey: \.id)
    #expect(throws: ResourceSearchStreamError.invalidReplaceBatch("搜索结果批次顺序不连续")) {
      _ = try reducer.apply(
        jsonData: Data(
          """
          {"type":"append","replace_batch":true,"batch_index":1,"batch_count":2,"total_items":2,"items":[{"id":"1","title":"A"}]}
          """.utf8))
    }

    var incomplete = ResourceSearchStreamReducer<TestTorrentRecord>(itemKey: \.id)
    _ = try incomplete.apply(
      jsonData: Data(#"{"type":"append","items":[{"id":"1","title":"A"}]}"#.utf8))
    #expect(throws: ResourceSearchStreamError.incompleteStream) {
      _ = try incomplete.finish()
    }
  }

  @Test func businessErrorStopsStreamWithLocalizedMessage() throws {
    var reducer = ResourceSearchStreamReducer<TestTorrentRecord>(itemKey: \.id)
    let state = try reducer.apply(
      jsonData: Data(
        """
        {"type":"error","success":false,"message":"raw","message_i18n":"媒体信息识别失败"}
        """.utf8))
    #expect(state.isCompleted)
    #expect(state.businessError == "媒体信息识别失败")
    #expect(try reducer.finish().businessError == "媒体信息识别失败")
  }

  @Test func streamResourceEventsPrimesCookieAndRetriesOnceOn401() async throws {
    let client = try makeClient()
    defer { client.cancel() }
    let firstCookie = try makeResourceCookie(expiration: 4_102_444_800)
    let secondCookie = try makeResourceCookie(expiration: 4_102_445_800)

    ResourceSearchStreamURLProtocol.state.reset([
      // 1. 预热资源 Cookie
      .init(
        statusCode: 200,
        headers: [
          "Content-Type": "application/json",
          "Set-Cookie": "\(firstCookie); Path=/; HttpOnly; SameSite=Lax",
        ],
        chunks: [Data(#"{"success":true,"message":"","data":[]}"#.utf8)]
      ),
      // 2. 首次 SSE 收到 401（模拟旧资源 Cookie 失效）
      .init(
        statusCode: 401,
        headers: ["Content-Type": "application/json"],
        chunks: [Data(#"{"detail":"Not authenticated"}"#.utf8)]
      ),
      // 3. 自动续签资源 Cookie
      .init(
        statusCode: 200,
        headers: [
          "Content-Type": "application/json",
          "Set-Cookie": "\(secondCookie); Path=/; HttpOnly; SameSite=Lax",
        ],
        chunks: [Data(#"{"success":true,"message":"","data":[]}"#.utf8)]
      ),
      // 4. 使用新资源 Cookie 收到真实多帧 SSE
      .init(
        statusCode: 200,
        headers: ["Content-Type": "text/event-stream; charset=utf-8"],
        chunks: [
          Data("data: {\"type\":\"append\",\"value\":50,\"items\":[{\"id\":\"a\",\"title\":\"Alpha\"}]}\n\n".utf8),
          Data("data: {\"type\":\"done\",\"total_items\":1}\n\n".utf8),
        ]
      ),
    ])

    let endpoint = try APIEndpoint(
      path: ["search", "title", "stream"],
      query: [URLQueryItem(name: "keyword", value: "Dune")],
      responseContract: .eventStream,
      timeout: 120)
    var frames: [APISSEEvent] = []
    for try await event in client.streamResourceEvents(endpoint) {
      frames.append(event)
    }

    #expect(frames.count == 2)
    let requests = ResourceSearchStreamURLProtocol.state.requests()
    try #require(requests.count == 4)
    #expect(requests[0].url?.path == "/api/v1/media/source")
    #expect(requests[1].url?.path == "/api/v1/search/title/stream")
    #expect(requests[1].value(forHTTPHeaderField: "Cookie") == firstCookie)
    #expect(requests[2].url?.path == "/api/v1/media/source")
    #expect(requests[3].value(forHTTPHeaderField: "Cookie") == secondCookie)
  }

  @Test func streamResourceEventsRejectsNonEventStreamSoCallerFallsBack() async throws {
    let client = try makeClient()
    defer { client.cancel() }
    let cookie = try makeResourceCookie(expiration: 4_102_444_800)

    ResourceSearchStreamURLProtocol.state.reset([
      .init(
        statusCode: 200,
        headers: [
          "Content-Type": "application/json",
          "Set-Cookie": "\(cookie); Path=/; HttpOnly",
        ],
        chunks: [Data(#"{"success":true,"message":"","data":[]}"#.utf8)]
      ),
      .init(
        statusCode: 200,
        headers: ["Content-Type": "application/json"],
        chunks: [Data(#"{"success":true,"message":"","data":[]}"#.utf8)]
      ),
    ])

    let endpoint = try APIEndpoint(
      path: ["search", "title", "stream"],
      query: [URLQueryItem(name: "keyword", value: "Dune")],
      responseContract: .eventStream)
    await #expect(throws: APIError.invalidResponse) {
      for try await _ in client.streamResourceEvents(endpoint) {}
    }
    let requests = ResourceSearchStreamURLProtocol.state.requests()
    try #require(requests.count == 2)
    #expect(requests[0].url?.path == "/api/v1/media/source")
    #expect(requests[1].url?.path == "/api/v1/search/title/stream")
    #expect(requests[1].value(forHTTPHeaderField: "Cookie") == cookie)
  }
}
