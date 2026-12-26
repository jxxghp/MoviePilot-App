import Foundation
import MoviePilotCore
import Testing

@testable import MoviePilotAPI

/// 使用同哈希跨实例样本验证任务编辑与目录预览的真实请求和响应。
struct DownloadTaskSettingsTests {
  private let hash = String(repeating: "a", count: 40)

  /// 构造两个下载器上的同名任务，只有第二项属于编辑对象。
  private func settings(_ type: String = "qbittorrent") throws -> DownloadTaskSettings {
    let target = try #require(DownloadTaskTarget(downloader: "A + B", hash: hash))
    return try DownloadTaskSettings(
      target: target, clients: [["name": .string(target.downloader), "type": .string(type)]],
      tasks: [
        ["hash": .string(hash), "downloader": .string("B"), "download_limit": .number(4)],
        [
          "hash": .string(hash), "downloader": .string(target.downloader),
          "download_limit": .number(16), "ratio_limit": .number(-2), "save_path": .string("/old"),
          "tags": .string("old"),
        ],
      ])
  }

  /// 解码最终发送的 JSON，检查键的类型、单位和缺省值。
  private func body(_ endpoint: APIEndpoint) throws -> [String: JSONValue] {
    try JSONDecoder().decode([String: JSONValue].self, from: #require(endpoint.body))
  }

  /// 服务端的逐项回执独立于外层状态。
  private func receipt(_ results: String, owner: String = "A + B", success: Bool = false) throws
    -> DownloadTaskSettings.Receipt
  {
    try JSONDecoder().decode(
      DownloadTaskSettings.Receipt.self,
      from: Data(
        """
        {"success":\(success),"data":{"hash":"\(hash)","downloader":"\(owner)","results":[\(results)]}}
        """.utf8))
  }

  /// 协议拒绝展示用假哈希、缺失或重复的记录和字符串限速。
  @Test func identityAndSnapshot() throws {
    #expect(DownloadTaskTarget(downloader: " ", hash: hash) == nil)
    #expect(DownloadTaskTarget(downloader: "A", hash: "../folder") == nil)
    let model = try settings()
    #expect(try model.target.listEndpoint().query.first?.value == "A + B")
    #expect(try model.target.listEndpoint().trailingSlash)
    #expect(model.draft[.download] == "16")
    #expect(try model.submission() == nil)
    let client: [String: JSONValue] = ["name": .string("A + B"), "type": .string("qbittorrent")]
    let row: [String: JSONValue] = ["downloader": .string("A + B"), "hash": .string(hash)]
    let complete = row.merging(["upload_limit": .number(1)]) { $1 }
    for tasks in [
      [], [row], [complete, complete], [row.merging(["download_limit": .string("4")]) { $1 }],
    ] {
      #expect(throws: APIError.invalidResponse) {
        try DownloadTaskSettings(target: model.target, clients: [client], tasks: tasks)
      }
    }
    #expect(throws: APIError.invalidResponse) {
      try DownloadTaskSettings(target: model.target, clients: [client, client], tasks: [complete])
    }
  }

  /// 不重发已成功的增量标签，未回执字段继续保留，确认时保留晚到的输入。
  @Test func partialAcceptance() throws {
    var model = try settings()
    model.draft = [
      .tags: "HD，HD, Wide Screen",
      .trackers: "udp://test.invalid:90/a,b\nhttps://example.invalid/a", .path: " /new ",
      .download: "0", .upload: "32.5", .ratio: "-1", .minutes: "-2", .category: "TV",
    ]
    let patch = try #require(try model.submission())
    let sent = try body(patch.endpoint)
    #expect(patch.endpoint.method == .patch)
    #expect(patch.endpoint.path == ["download", hash])
    #expect(sent["upload_limit"] == .number(32.5))
    #expect(sent["download_limit"] == .number(0))
    #expect(sent["ratio_limit"] == .number(-1))
    #expect(sent["seeding_time_limit"] == .number(-2))
    #expect(sent["tags"] == .array([.string("HD"), .string("Wide Screen")]))
    #expect(
      sent["trackers"]
        == .array([.string("udp://test.invalid:90/a,b"), .string("https://example.invalid/a")]))
    model.draft[.tags] = "HD,Extra"
    model.draft[.upload] = "64"
    let response = try receipt(
      #"{"operation":"tags","success":true},{"operation":"category","success":false},{"operation":"limits","success":true},{"operation":"trackers","success":true}"#
    )
    let missing = try model.accept(response, for: patch)
    #expect(missing == ["category", "save_path"])
    let retry = try #require(try model.submission())
    #expect(
      try body(retry.endpoint) == [
        "downloader": .string("A + B"), "tags": .array([.string("Extra")]),
        "upload_limit": .number(64), "category": .string("TV"), "save_path": .string("/new"),
      ])
    #expect(throws: APIError.invalidResponse) { try model.accept(response, for: patch) }
  }

  /// 目标错位、重复回执和额外操作不能部分更改表单。
  @Test func rejectBadReceipts() throws {
    var model = try settings()
    model.draft[.tags] = "one"
    let patch = try #require(try model.submission())
    let row = #"{"operation":"tags","success":true}"#
    for rejected in try [
      receipt(row, owner: "B"), receipt(row + "," + row), receipt(row),
      receipt(#"{"operation":"limits","success":true}"#),
    ] {
      #expect(throws: APIError.invalidResponse) { try model.accept(rejected, for: patch) }
      #expect(model.draft[.tags] == "one")
    }
    let missing = try model.accept(receipt(row, success: true), for: patch)
    #expect(missing.isEmpty)
    #expect(try model.submission() == nil)
  }

  /// 校验输入与下载器支持的字段，不改写留白、数值等价项或隐藏值。
  @Test func validationAndCapabilities() throws {
    var model = try settings("transmission")
    model.draft = [.category: "tv", .ratio: "-2.0", .download: "16.0", .upload: " "]
    #expect(try model.submission() == nil)
    for (field, value) in [
      (DownloadTaskSettings.Field.trackers, "file:///tmp"), (.trackers, "http://"),
      (.minutes, "1.4"), (.minutes, "4294967296"), (.upload, "-1"), (.ratio, "NaN"),
      (.download, "1e800"),
    ] {
      model.draft = [field: value]
      #expect(model.problem(field) != nil)
      #expect(throws: APIError.invalidEndpoint) { try model.submission() }
    }
    for type in ["rtorrent", "unknown"] {
      var other = try settings(type)
      other.draft = [.category: "tv", .ratio: "1", .minutes: "2", .trackers: "bad"]
      #expect(try other.submission() == nil)
    }
  }

  /// 预览和执行的条件严格绑定，回读后不会把原路径作为未完成修改再次提交。
  @Test func classification() throws {
    var model = try settings()
    let target = model.target
    let preview = try body(
      DownloadSourcePlan.endpoint(target: target, category: "作品", rename: false))
    #expect(preview["execute"] == .bool(false))
    #expect(preview["smart_rename"] == .bool(false))
    let report = DownloadSourcePlan.Report(
      downloader: target.downloader, hash: hash, category: "作品", currentSavePath: "/old",
      targetSavePath: "/new", currentContentPath: "/old/movie", proposedRootName: nil,
      changed: true, executed: false)
    let plan = try DownloadSourcePlan(target: target, category: "作品", rename: false, report: report)
    let execute = try body(
      DownloadSourcePlan.endpoint(target: target, category: "作品", rename: false, confirming: plan))
    #expect(execute["expected_current_path"] == .string("/old"))
    #expect(execute["expected_target_path"] == .string("/new"))
    #expect(execute["expected_content_path"] == .string("/old/movie"))
    #expect(execute["expected_root_name"] == .null)
    #expect(execute["execute"] == .bool(true))
    #expect(throws: APIError.invalidEndpoint) {
      try DownloadSourcePlan.endpoint(
        target: target, category: "其它", rename: false, confirming: plan)
    }
    #expect(throws: APIError.invalidEndpoint) {
      try DownloadSourcePlan.endpoint(
        target: target, category: "作品", rename: true, confirming: plan)
    }
    #expect(throws: APIError.invalidResponse) { try model.accept(report, for: plan) }
    model.draft[.tags] = "new"
    let result = DownloadSourcePlan.Report(
      downloader: target.downloader, hash: hash, category: "作品", currentSavePath: "/old",
      targetSavePath: "/new", currentContentPath: "/old/movie", proposedRootName: nil,
      changed: true, executed: true)
    try model.accept(result, for: plan)
    #expect(model.draft[.path] == "/new")
    #expect(
      try body(#require(try model.submission()).endpoint) == [
        "downloader": .string(target.downloader), "tags": .array([.string("new")]),
      ])
  }
}
