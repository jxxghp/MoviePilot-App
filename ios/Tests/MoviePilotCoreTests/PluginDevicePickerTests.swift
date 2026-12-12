import Foundation
import MoviePilotCore
import Testing
import UniformTypeIdentifiers

/// 真实系统驱动使用的选择参数、读取器与代次协调器回归。
@Suite("插件文件与媒体选择")
struct PluginDevicePickerTests {
  /// 三端相同黄金不改写预期；字节、元数据、系统失败均经过真实生产 helper。
  @Test func executesTenSharedGoldenSequences() throws {
    let fixture = try sharedFixture()
    let sequences = try #require(fixture["sequences"] as? [[String: Any]])
    let names = [
      "cancelled", "metadata-large", "count-prefix", "exact-mime", "extension", "zero-byte",
      "oversize", "short-read", "partial-read", "startup-failure",
    ]
    for name in names {
      let id = "device-picker-\(name)-ios"
      let sequence = try #require(sequences.first { $0["id"] as? String == id })
      let action = try #require((sequence["actions"] as? [[String: Any]])?.first)
      let request = try #require(action["request"] as? [String: Any])
      let method = try #require(request["method"] as? String)
      let options = try PluginDevicePickerOptions(
        payload: request["params"] as? [String: Any] ?? [:], requestID: id,
        isMedia: method == "device.pickMedia")
      let driver = try #require(action["driverOutcome"] as? [String: Any])
      let expected = try #require(sequence["expected"] as? [String: Any])
      let coordinator = PluginDevicePickerCoordinator()
      let token = try coordinator.begin(requestID: id, options: options)
      #expect(coordinator.beginLoading(token))
      var readIndices: [Int] = []
      var actual: [String: Any]?
      var actualError: PluginDevicePickerFailure?
      do {
        var files: [PluginDevicePickedFile] = []
        let cancelled = driver["state"] as? String == "cancelled"
        if driver["state"] as? String == "failed" {
          _ = try PluginDevicePickerReader.completion(
            files: [],
            failure: PluginDevicePickerFailure(
              driver["errorCode"] as? String ?? "PICKER_FAILED", 500, "系统启动失败"))
        }
        for (index, file) in options.selectedPrefix(driver["files"] as? [[String: Any]] ?? [])
          .enumerated()
        {
          let data = Data(base64Encoded: file["base64"] as? String ?? "") ?? Data()
          let stream = ReadProbe(data)
          files.append(
            try PluginDevicePickerReader.read(
              name: try #require(file["name"] as? String),
              mimeType: try #require(file["mimeType"] as? String),
              sizeBytes: try #require(file["sizeBytes"] as? Int), options: options,
              open: {
                readIndices.append(index)
                if driver["readFailureIndex"] as? Int == index {
                  throw PluginDevicePickerFailure("READ_FAILED", 500, "提供者读取失败")
                }
                return (read: { try stream.read($0) }, close: { stream.close() })
              }))
          #expect(stream.closeCount == (options.includeBase64 ? 1 : 0))
        }
        actual = try PluginDevicePickerReader.completion(files: files, cancelled: cancelled)
      } catch let error as PluginDevicePickerFailure { actualError = error }
      #expect(coordinator.finish(token))
      #expect(!coordinator.finish(token))
      if let expectedError = (expected["errors"] as? [[String: Any]])?.first {
        #expect(actual == nil)
        #expect(actualError?.code == expectedError["code"] as? String)
      } else {
        #expect(actualError == nil)
        let expectedPayload = try #require(
          ((expected["results"] as? [[String: Any]])?.first)?["result"] as? [String: Any])
        try expectJSON(try #require(actual), expectedPayload)
      }
      if name == "metadata-large" { #expect(readIndices.isEmpty) }
      if name == "count-prefix" { #expect(readIndices == [0, 1]) }
    }
  }

  /// 既有读取失败黄金也通过真实结算器，不能把原生失败折叠为取消。
  @Test func executesExistingFailureGolden() throws {
    let sequences = try #require(try sharedFixture()["sequences"] as? [[String: Any]])
    let sequence = try #require(
      sequences.first { $0["id"] as? String == "device-picker-failure-not-cancel" })
    let action = try #require((sequence["actions"] as? [[String: Any]])?.first)
    let driver = try #require(action["driverOutcome"] as? [String: Any])
    let expected = try #require(sequence["expected"] as? [String: Any])
    let code = try #require(((expected["errors"] as? [[String: Any]])?.first)?["code"] as? String)
    do {
      _ = try PluginDevicePickerReader.completion(
        files: [],
        failure: PluginDevicePickerFailure(
          try #require(driver["errorCode"] as? String), 500, "提供者失败"))
      Issue.record("读取失败不能成功或取消")
    } catch let error as PluginDevicePickerFailure { #expect(error.code == code) }
  }

  /// 既有 iOS 权限黄金的真实请求进入相机授权边界，不打开系统选择器。
  @MainActor
  @Test func executesExistingPermissionGolden() async throws {
    let sequences = try #require(try sharedFixture()["sequences"] as? [[String: Any]])
    let sequence = try #require(
      sequences.first { $0["id"] as? String == "device-permission-denied-runtime" })
    let action = try #require((sequence["actions"] as? [[String: Any]])?.first)
    let request = try #require(action["request"] as? [String: Any])
    let environment = try #require(sequence["environment"] as? [String: Any])
    let permission = try #require((environment["permissions"] as? [String: String])?["camera"])
    let options = try PluginDevicePickerOptions(
      payload: try #require(request["params"] as? [String: Any]), requestID: "permission",
      isMedia: true)
    #expect(options.source == "camera")
    let expected = try #require(sequence["expected"] as? [String: Any])
    let expectedCode = try #require(
      ((expected["errors"] as? [[String: Any]])?.first)?["code"] as? String)
    do {
      try await PluginDevicePickerReader.requireCamera(available: true) { permission == "granted" }
      Issue.record("权限拒绝不能启动选择器")
    } catch let error as PluginDevicePickerFailure { #expect(error.code == expectedCode) }
    let report = PluginDevicePickerReader.capabilityReport(
      isMedia: true, cameraAvailable: true, cameraPermission: permission)
    #expect(report["permission"] as? String == "denied")
    #expect((report["parameters"] as? [String: String])?["source.camera"] == "supported")
  }

  /// 错误布尔、枚举、数量及传输标识均在 UI 副作用前拒绝。
  @Test func strictlyValidatesEveryOption() throws {
    let invalid: [[String: Any]] = [
      ["source": "CAMERA"], ["source": "other"], ["source": NSNull()],
      ["mediaType": "audio"], ["multiple": 1], ["includeBase64": 0],
      ["maxCount": true], ["maxCount": 0], ["maxCount": 21], ["maxCount": 1.5],
      ["maxCount": Double.nan], ["maxCount": "2"], ["unknown": true],
      ["requestId": "another"], ["requestId": ""], ["requestId": 1],
    ]
    for payload in invalid {
      #expect(throws: PluginDevicePickerFailure.self) {
        try PluginDevicePickerOptions(payload: payload, requestID: "request", isMedia: true)
      }
    }
    for metadata in ["has space", "中文", "control\n", String(repeating: "x", count: 129)] {
      #expect(throws: PluginDevicePickerFailure.self) {
        try PluginDevicePickerOptions(
          payload: ["requestId": metadata], requestID: metadata, isMedia: false)
      }
    }
    #expect(
      try PluginDevicePickerOptions(
        payload: ["requestId": "request"], requestID: "request", isMedia: true
      ).maxCount == 1)
    #expect(
      try PluginDevicePickerOptions(
        payload: ["multiple": true], requestID: "request", isMedia: true
      ).maxCount == 9)
    #expect(
      try PluginDevicePickerOptions(
        payload: ["multiple": true], requestID: "request", isMedia: false
      ).maxCount == nil)
    #expect(try options(["multiple": true]).selectedPrefix(Array(0..<25)).count == 25)
    let single = try PluginDevicePickerOptions(
      payload: ["maxCount": 20], requestID: "r", isMedia: true)
    #expect(Array(single.selectedPrefix([1, 2, 3])) == [1])
  }

  /// accept 语法与共享合同一致，具体 MIME 不放宽、扩展名去空白且多值为 OR。
  @Test func filtersWithoutWideningOrDroppingEntries() throws {
    let png = try options(["accept": ["image/png"]])
    #expect(try png.documentTypes() == [.png])
    #expect(throws: PluginDevicePickerFailure.self) {
      try png.validate(name: "a.jpg", mimeType: "image/jpeg")
    }
    let mixed = try options(["accept": [" .PdF ", "image/*", "application/vnd.example+json"]])
    try mixed.validate(name: "a.PDF", mimeType: "application/pdf")
    try mixed.validate(name: "a.jpg", mimeType: "image/jpeg")
    try options(["accept": [".tar.gz"]]).validate(
      name: "archive.tar.gz", mimeType: "application/gzip")
    #expect(throws: PluginDevicePickerFailure.self) {
      try mixed.validate(name: "a.mov", mimeType: "video/quicktime")
    }
    #expect(throws: PluginDevicePickerFailure.self) {
      try options(["accept": ["image/*"]]).validate(name: "wrong.png", mimeType: "image/jpeg")
    }
    for accept: Any in [
      [1], "image/png", [""], ["image"], ["image/*+xml"], ["text/plain;charset=utf-8"],
      [".bad ext"], ["image/png", "bad"],
    ] {
      #expect(throws: PluginDevicePickerFailure.self) { try options(["accept": accept]) }
    }
    let tokenMIME = try options(["accept": ["APPLICATION/VND.EXAMPLE%FOO"]])
    #expect(tokenMIME.accept == ["application/vnd.example%foo"])
    try options(["accept": []]).validate(name: "blob", mimeType: "application/octet-stream")
    #expect(throws: PluginDevicePickerFailure.self) {
      try options(["accept": ["application/x-unknown-12345"]]).documentTypes()
    }
  }

  /// 相机模式在生产 options 中决定；any 同时可选图片和视频，数量为单次拍摄。
  @Test func cameraAndLibraryModesRemainDistinct() throws {
    let available = [UTType.image.identifier, UTType.movie.identifier]
    for (mode, expected) in [
      ("image", [UTType.image.identifier]), ("video", [UTType.movie.identifier]),
      ("any", available),
    ] {
      let request = try PluginDevicePickerOptions(
        payload: ["source": "camera", "mediaType": mode, "multiple": true, "maxCount": 20],
        requestID: "r", isMedia: true)
      #expect(try request.cameraTypes(available: available) == expected)
      #expect(Array(request.selectedPrefix([1, 2])) == [1])
    }
    let any = try PluginDevicePickerOptions(
      payload: ["mediaType": "any"], requestID: "r", isMedia: true)
    #expect(throws: PluginDevicePickerFailure.self) {
      try any.cameraTypes(available: [UTType.image.identifier])
    }
    try any.validate(name: "clip.mov", mimeType: "video/quicktime")
    let image = try PluginDevicePickerOptions(payload: [:], requestID: "r", isMedia: true)
    #expect(throws: PluginDevicePickerFailure.self) {
      try image.validate(name: "clip.mov", mimeType: "video/quicktime")
    }
  }

  /// 不存在的相机与用户拒绝分别返回错误，后者不会被报告为硬件不支持。
  @MainActor
  @Test func checksCameraAvailabilityAndPermissionSeparately() async throws {
    var permissionRequests = 0
    do {
      try await PluginDevicePickerReader.requireCamera(available: false) {
        permissionRequests += 1
        return true
      }
      Issue.record("硬件不可用不应成功")
    } catch let error as PluginDevicePickerFailure { #expect(error.code == "UNSUPPORTED") }
    #expect(permissionRequests == 0)
    do {
      try await PluginDevicePickerReader.requireCamera(available: true) {
        permissionRequests += 1
        return false
      }
      Issue.record("拒绝权限不应成功")
    } catch let error as PluginDevicePickerFailure { #expect(error.code == "PERMISSION_DENIED") }
    #expect(permissionRequests == 1)
    let report = PluginDevicePickerReader.capabilityReport(isMedia: true, cameraAvailable: true)
    #expect((report["parameters"] as? [String: String])?["source.camera"] == "supported")
    let absent = PluginDevicePickerReader.capabilityReport(isMedia: true, cameraAvailable: false)
    #expect((absent["parameters"] as? [String: String])?["source.camera"] == "unavailable")
    #expect(report["resultObservation"] as? String == "direct")
  }

  /// 内容流分段读取并精确比对 stat；短读、读取异常和关闭异常均不能成功。
  @Test func boundedReadsCloseOnEveryPath() throws {
    let request = try options()
    let stream = ReadProbe(Data("abcdef".utf8), chunkSize: 2)
    let file = try read(stream, size: 6, options: request)
    #expect(Data(base64Encoded: try #require(file.base64)) == Data("abcdef".utf8))
    #expect(stream.closeCount == 1)
    #expect(stream.requests.allSatisfy { $0 <= 64 * 1024 })
    let short = ReadProbe(Data("abc".utf8))
    #expect(throws: PluginDevicePickerFailure.self) { try read(short, size: 4, options: request) }
    #expect(short.closeCount == 1)
    let failure = ReadProbe(Data("abc".utf8))
    failure.failRead = true
    #expect(throws: PluginDevicePickerFailure.self) { try read(failure, size: 3, options: request) }
    #expect(failure.closeCount == 1)
    var closeCount = 0
    #expect(throws: PluginDevicePickerFailure.self) {
      try PluginDevicePickerReader.read(
        name: "empty.bin", mimeType: "application/octet-stream", sizeBytes: 0, options: request,
        open: {
          (
            read: { _ in Data() },
            close: {
              closeCount += 1
              throw CocoaError(.fileReadUnknown)
            }
          )
        })
    }
    #expect(closeCount == 1)
  }

  /// 超限 stat 在打开内容前拒绝；真实流在 15 MiB+1 停止，元数据大文件不打开流。
  @Test func sizeBoundaryAndMetadataDoNotLoadUnboundedContent() throws {
    let request = try options()
    let limit = PluginDevicePickerReader.maxBase64Bytes
    let exact = ReadProbe(Data(repeating: 1, count: limit))
    #expect(try read(exact, size: limit, options: request).sizeBytes == limit)
    let growing = ReadProbe(Data(repeating: 1, count: limit + 100))
    do {
      _ = try read(growing, size: 0, options: request)
      Issue.record("增长超过限额应拒绝")
    } catch let error as PluginDevicePickerFailure { #expect(error.code == "FILE_TOO_LARGE") }
    #expect(growing.offset == limit + 1)
    #expect(growing.closeCount == 1)
    var opened = false
    #expect(throws: PluginDevicePickerFailure.self) {
      try PluginDevicePickerReader.read(
        name: "large.bin", mimeType: "application/octet-stream", sizeBytes: limit + 1,
        options: request,
        open: {
          opened = true
          throw CocoaError(.fileReadUnknown)
        })
    }
    #expect(!opened)
    let metadata = try options(["includeBase64": false])
    let result = try PluginDevicePickerReader.read(
      name: "large.bin", mimeType: "application/octet-stream", sizeBytes: limit * 4,
      options: metadata,
      open: {
        opened = true
        throw CocoaError(.fileReadUnknown)
      })
    #expect(!opened)
    #expect(result.base64 == nil)
  }

  /// 真实文件路径也走元数据/有界流，不用只测试注入版读取器。
  @Test func actualFileURLPreservesMOVAndZeroBytes() throws {
    // 本机优先外置卷，CI 使用运行器临时目录，不要求运行器具备本机磁盘挂载。
    let external = URL(fileURLWithPath: "/Volumes/DISK/TmpBuild", isDirectory: true)
    let environment = ProcessInfo.processInfo.environment
    let temporaryRoot =
      FileManager.default.fileExists(atPath: external.path)
      ? external
      : environment["RUNNER_TEMP"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.temporaryDirectory
    let directory = temporaryRoot.appendingPathComponent(
      "moviepilot-picker-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("camera.mov")
    try Data("actual".utf8).write(to: url)
    let file = try PluginDevicePickerReader.read(
      url: url, options: options(), providerType: UTType.quickTimeMovie.identifier)
    #expect(file.mimeType == "video/quicktime")
    #expect(file.name == "camera.mov")
    #expect(file.sizeBytes == 6)
    let zero = directory.appendingPathComponent("empty.pdf")
    try Data().write(to: zero)
    #expect(try PluginDevicePickerReader.read(url: zero, options: options()).base64 == "")
    #expect(
      try PluginDevicePickerReader.read(
        url: zero, options: options(), providerType: UTType.data.identifier
      ).mimeType == "application/pdf")
  }

  /// A 正在加载时卸载并复用 B，A 的迟到/重复回调永远不能结算 B。
  @Test func pooledLifecycleCannotConsumeTheNextRequest() throws {
    let coordinator = PluginDevicePickerCoordinator()
    let request = try options()
    let first = try coordinator.begin(requestID: "A", options: request)
    #expect(throws: PluginDevicePickerFailure.self) {
      try coordinator.begin(requestID: "busy", options: request)
    }
    #expect(coordinator.beginLoading(first))
    #expect(!coordinator.beginLoading(first))
    #expect(coordinator.dispose() == first)
    let next = try coordinator.begin(requestID: "B", options: request)
    #expect(!coordinator.isCurrent(first))
    #expect(!coordinator.beginLoading(first))
    #expect(!coordinator.finish(first))
    #expect(coordinator.isCurrent(next))
    #expect(coordinator.beginLoading(next))
    #expect(coordinator.finish(next))
    #expect(!coordinator.finish(next))
  }

  /// 取消、成功与失败是不同结局，空成功不得进入桥协议。
  @Test func explicitCancellationDoesNotHideFailure() throws {
    #expect(throws: PluginDevicePickerFailure.self) {
      try PluginDevicePickerReader.completion(files: [])
    }
    #expect(throws: PluginDevicePickerFailure.self) {
      try PluginDevicePickerReader.completion(
        files: [], cancelled: true, failure: PluginDevicePickerFailure("READ_FAILED", 500, "失败"))
    }
    try expectJSON(
      PluginDevicePickerReader.completion(files: [], cancelled: true),
      ["cancelled": true, "files": []])
  }

  /// 构造严格文件请求供读取器测试复用。
  private func options(_ payload: [String: Any] = [:]) throws -> PluginDevicePickerOptions {
    try PluginDevicePickerOptions(payload: payload, requestID: "r", isMedia: false)
  }

  /// 通过真实流接口执行生产读取策略。
  private func read(_ stream: ReadProbe, size: Int, options: PluginDevicePickerOptions) throws
    -> PluginDevicePickedFile
  {
    try PluginDevicePickerReader.read(
      name: "data.bin", mimeType: "application/octet-stream", sizeBytes: size, options: options,
      open: { (read: { try stream.read($0) }, close: { stream.close() }) })
  }

  /// 读取仓库同步的共享合同黄金，不在测试中复制预期。
  private func sharedFixture() throws -> [String: Any] {
    let url = try #require(
      Bundle.module.url(
        forResource: "device", withExtension: "json", subdirectory: "Fixtures/Contracts"))
    return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
  }

  /// 精确比较全部返回字段，避免弱断言放过丢失字节或错误 MIME。
  private func expectJSON(_ actual: [String: Any], _ expected: [String: Any]) throws {
    #expect(
      try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
        == JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys]))
  }
}

/// 注入文件流，记录分段大小和关闭次数；不替代生产读取策略。
private final class ReadProbe {
  let data: Data
  let chunkSize: Int
  var offset = 0
  var closeCount = 0
  var requests: [Int] = []
  var failRead = false

  /// 用固定内容和可控分段创建提供者流。
  init(_ data: Data, chunkSize: Int = Int.max) {
    self.data = data
    self.chunkSize = chunkSize
  }

  /// 模拟合法分段读取与可观察 I/O 错误。
  func read(_ maximum: Int) throws -> Data {
    requests.append(maximum)
    if failRead { throw CocoaError(.fileReadUnknown) }
    let count = min(maximum, chunkSize, data.count - offset)
    defer { offset += count }
    return data.subdata(in: offset..<(offset + count))
  }

  /// 记录关闭以证明所有失败路径均释放句柄。
  func close() { closeCount += 1 }
}
