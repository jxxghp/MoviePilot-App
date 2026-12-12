@preconcurrency import AVFoundation
import MoviePilotCore
import XCTest

@testable import MoviePilot

/// 实际 service 和 serial driver 的接线回归，不启动系统相机或权限弹窗。
@MainActor
final class PluginNativeScanTests: XCTestCase {
  /// App 默认 service 与测试模块必须共享同一租约，cleanup 也须等待实际关闭确认。
  func testDefaultServicesShareLeaseUntilCloseAcknowledgement() async throws {
    let presented = expectation(description: "default-shared-service-presented")
    var close: (() -> Void)?
    var closeCalls = 0
    var firstReplies: [String] = []
    var secondReplies: [String] = []
    let first = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { _, _, _, error in firstReplies.append(error?.code ?? "success") },
      sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil }, nativeSessionProvider: { nil },
      scanEnvironment: .init(
        available: { true }, authorize: { true },
        present: { _, _, _ in presented.fulfill() },
        close: { _, completion in
          closeCalls += 1
          close = completion
        }))
    let second = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { _, _, _, error in secondReplies.append(error?.code ?? "success") },
      sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil }, nativeSessionProvider: { nil },
      scanEnvironment: .init(
        available: { true },
        authorize: {
          XCTFail("默认共享租约被占用时不能再次申请权限")
          return true
        }, present: { _, _, _ in XCTFail("默认共享租约被占用时不能呈现第二个扫码界面") },
        close: { _, completion in completion() }))
    defer {
      first.cleanup()
      second.cleanup()
      close?()
    }

    XCTAssertTrue(first.handle(type: "device.scanCode", requestId: "shared-A", payload: [:]))
    await fulfillment(of: [presented], timeout: 2)
    XCTAssertTrue(second.handle(type: "device.scanCode", requestId: "shared-B", payload: [:]))
    XCTAssertEqual(secondReplies, ["SCAN_BUSY"])
    let duringPresentation = PluginDeviceInteractionCoordinator.shared.acquire(
      owner: UUID(), kind: "test-shared")
    XCTAssertNil(duringPresentation)
    if let duringPresentation {
      PluginDeviceInteractionCoordinator.shared.release(duringPresentation)
    }

    first.cleanup()
    XCTAssertEqual(firstReplies, ["HOST_DISPOSED"])
    XCTAssertEqual(closeCalls, 1)
    XCTAssertTrue(second.handle(type: "device.scanCode", requestId: "shared-C", payload: [:]))
    XCTAssertEqual(secondReplies, ["SCAN_BUSY", "SCAN_BUSY"])
    let duringClose = PluginDeviceInteractionCoordinator.shared.acquire(
      owner: UUID(), kind: "test-shared")
    XCTAssertNil(duringClose)
    if let duringClose { PluginDeviceInteractionCoordinator.shared.release(duringClose) }

    let acknowledgeClose = try XCTUnwrap(close)
    acknowledgeClose()
    let next = try XCTUnwrap(
      PluginDeviceInteractionCoordinator.shared.acquire(owner: UUID(), kind: "test-shared"))
    defer { PluginDeviceInteractionCoordinator.shared.release(next) }
    acknowledgeClose()
    XCTAssertTrue(PluginDeviceInteractionCoordinator.shared.owns(next))
    XCTAssertEqual(firstReplies, ["HOST_DISPOSED"])
    XCTAssertEqual(closeCalls, 1)
  }

  /// camera picker 复用共享租约后也必须等待系统授权结束，不能在 cleanup 提前放锁。
  func testCameraPickerRetainsLeaseUntilLateGrantReturns() async throws {
    let gate = PluginDeviceInteractionCoordinator()
    var permission: CheckedContinuation<Void, Never>?
    let requested = expectation(description: "picker-permission")
    var replies: [String] = []
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { _, _, _, error in replies.append(error?.code ?? "success") },
      sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil }, nativeSessionProvider: { nil },
      interactionCoordinator: gate,
      pickerCameraAuthorization: {
        await withCheckedContinuation { continuation in
          permission = continuation
          requested.fulfill()
        }
      })
    _ = service.handle(type: "device.pickMedia", requestId: "camera", payload: ["source": "camera"])
    await fulfillment(of: [requested], timeout: 2)
    service.cleanup()
    XCTAssertEqual(replies, ["HOST_DISPOSED"])
    XCTAssertNil(gate.acquire(owner: UUID(), kind: "scan"))
    permission?.resume()
    permission = nil
    for _ in 0..<100 { await Task.yield() }
    let lease = try XCTUnwrap(gate.acquire(owner: UUID(), kind: "scan"))
    XCTAssertEqual(replies, ["HOST_DISPOSED"])
    gate.release(lease)
  }

  /// 实际 service cleanup 不能在系统授权仍显示时释放全局交互租约。
  func testServiceRetainsLeaseUntilAuthorizationReturns() async throws {
    let gate = PluginDeviceInteractionCoordinator()
    var permission: CheckedContinuation<Bool, Never>?
    let requested = expectation(description: "permission-requested")
    var presentations = 0
    var replies: [String] = []
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { _, _, _, error in replies.append(error?.code ?? "success") },
      sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil }, nativeSessionProvider: { nil },
      interactionCoordinator: gate,
      scanEnvironment: .init(
        available: { true },
        authorize: {
          await withCheckedContinuation { continuation in
            permission = continuation
            requested.fulfill()
          }
        }, present: { _, _, _ in presentations += 1 }, close: { _, completion in completion() }))
    _ = service.handle(type: "device.scanCode", requestId: "late", payload: [:])
    await fulfillment(of: [requested], timeout: 2)
    service.cleanup()
    XCTAssertEqual(replies, ["HOST_DISPOSED"])
    XCTAssertNil(gate.acquire(owner: UUID(), kind: "picker"))
    permission?.resume(returning: true)
    permission = nil
    for _ in 0..<100 { await Task.yield() }
    XCTAssertEqual(presentations, 0)
    let lease = try XCTUnwrap(gate.acquire(owner: UUID(), kind: "picker"))
    XCTAssertEqual(replies, ["HOST_DISPOSED"])
    gate.release(lease)
  }

  /// 同一调用链从正式 service 经 Core 到真实 serial driver，只有 AV 硬件被注入。
  func testActualServiceRunsSerialDriver() async throws {
    let backend = CaptureProbe()
    let driver = PluginScanCameraDriver(backend: backend)
    let response = expectation(description: "actual-service-driver")
    var actual: [String: Any]?
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { _, ok, data, error in
        XCTAssertTrue(ok)
        XCTAssertNil(error)
        actual = data
        response.fulfill()
      }, sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil },
      nativeSessionProvider: { nil },
      interactionCoordinator: PluginDeviceInteractionCoordinator(),
      scanEnvironment: .init(
        available: { true }, authorize: { true },
        present: { _, _, callback in
          driver.prepare(
            ready: { _, _ in driver.start() },
            event: { outcome in Task { @MainActor in callback(outcome) } })
        }, close: { _, completion in driver.close(completion: completion) }))
    defer { service.cleanup() }
    XCTAssertTrue(service.handle(type: "device.scanCode", requestId: "scan", payload: [:]))
    await fulfillment(of: [response], timeout: 2)
    XCTAssertEqual(actual?["value"] as? String, "001234")
    XCTAssertEqual(actual?["format"] as? String, "CODE_128")
    XCTAssertEqual(backend.operations, ["configure", "start", "stop", "teardown"])
  }

  /// 正式入口执行严格参数、独占资源和去重，关闭确认前不回复成功。
  func testActualServiceUsesHandlerAndCloseOwnership() async throws {
    var event: ((PluginDeviceScanOutcome) -> Void)?
    var closed: (() -> Void)?
    var presented = 0
    var replies: [(String, Bool, String?)] = []
    let gate = PluginDeviceInteractionCoordinator()
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { id, ok, _, error in replies.append((id, ok, error?.code)) },
      sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil }, nativeSessionProvider: { nil },
      interactionCoordinator: gate,
      scanEnvironment: .init(
        available: { true }, authorize: { true },
        present: { _, _, callback in
          presented += 1
          event = callback
        },
        close: { _, callback in closed = callback }))
    defer { service.cleanup() }
    XCTAssertTrue(service.handle(type: "device.scanCode", requestId: "bad", payload: ["prompt": 5]))
    XCTAssertEqual(replies.last?.2, "INVALID_REQUEST")
    XCTAssertTrue(service.handle(type: "device.scanCode", requestId: "A", payload: [:]))
    for _ in 0..<100 where presented == 0 { await Task.yield() }
    XCTAssertEqual(presented, 1)
    _ = service.handle(type: "device.pickMedia", requestId: "picker", payload: [:])
    XCTAssertEqual(replies.last?.2, "PICKER_BUSY")
    event?(.result(.scanned(value: "001", format: .code128)))
    event?(.result(.cancelled))
    XCTAssertEqual(replies.count, 2)
    XCTAssertNil(gate.acquire(owner: UUID(), kind: "picker"))
    closed?()
    XCTAssertEqual(replies.last?.0, "A")
    XCTAssertEqual(replies.last?.1, true)
    XCTAssertEqual(replies.count, 3)
    let next = try XCTUnwrap(gate.acquire(owner: UUID(), kind: "picker"))
    closed?()
    XCTAssertTrue(gate.owns(next))
    gate.release(next)
  }

  /// 真正 driver 消费注入的 AV 边界，回调和 stop/teardown 严格在同一队列。
  func testSerialDriverMapsAndClosesExactlyOnce() async throws {
    let backend = CaptureProbe()
    let driver = PluginScanCameraDriver(backend: backend)
    let ready = expectation(description: "configured")
    let result = expectation(description: "decoded")
    let finished = expectation(description: "closed")
    let outcomes = OutcomeProbe()
    driver.prepare(
      ready: { _, formats in
        XCTAssertEqual(formats, [.qr, .code128])
        ready.fulfill()
        driver.start()
      },
      event: { value in
        outcomes.append(value)
        result.fulfill()
      })
    await fulfillment(of: [ready, result], timeout: 2)
    driver.close { finished.fulfill() }
    await fulfillment(of: [finished], timeout: 2)
    XCTAssertEqual(outcomes.values, [.result(.scanned(value: "001234", format: .code128))])
    XCTAssertEqual(backend.operations, ["configure", "start", "stop", "teardown"])
  }

  /// 配置和 runtime 失败不能变取消，未知或空解码结果必须显式失败。
  func testDriverErrorBoundariesAndNativeFormats() async throws {
    let formats = PluginAVCaptureScanBackend.types
    XCTAssertEqual(formats.count, 8)
    for (native, expected) in formats {
      XCTAssertEqual(PluginAVCaptureScanBackend.format(native.rawValue), expected)
    }
    XCTAssertEqual(PluginAVCaptureScanBackend.enabledTypes([.qr, .face, .ean13]), [.qr, .ean13])
    for mode in ["configure", "runtime", "empty", "unknown", "interrupt"] {
      let backend = CaptureProbe(mode: mode)
      let driver = PluginScanCameraDriver(backend: backend)
      let received = expectation(description: mode)
      let closed = expectation(description: "close-\(mode)")
      let values = OutcomeProbe()
      driver.prepare(
        ready: { _, _ in driver.start() },
        event: {
          values.append($0)
          received.fulfill()
        })
      await fulfillment(of: [received], timeout: 2)
      driver.close { closed.fulfill() }
      await fulfillment(of: [closed], timeout: 2)
      guard case .failure(let failure) = try XCTUnwrap(values.values.first) else {
        XCTFail("系统失败不能变取消或成功")
        continue
      }
      XCTAssertEqual(failure.code, mode == "interrupt" ? "SCAN_INTERRUPTED" : "SCAN_FAILED")
      XCTAssertEqual(backend.operations.suffix(2), ["stop", "teardown"])
    }
  }

  /// 真实 AV adapter 的输入创建失败也必须上报，不能像旧实现留下黑屏。
  func testRealAVAdapterReportsInputCreationFailure() async throws {
    let backend = PluginAVCaptureScanBackend(makeInput: {
      throw NSError(domain: "SyntheticCapture", code: 1)
    })
    let driver = PluginScanCameraDriver(backend: backend)
    let failed = expectation(description: "real-adapter-input-failure")
    let closed = expectation(description: "real-adapter-closed")
    let values = OutcomeProbe()
    driver.prepare(
      ready: { _, _ in XCTFail("输入创建失败不得进入预览") },
      event: {
        values.append($0)
        failed.fulfill()
      })
    await fulfillment(of: [failed], timeout: 2)
    driver.close { closed.fulfill() }
    await fulfillment(of: [closed], timeout: 2)
    guard case .failure(let failure) = try XCTUnwrap(values.values.first) else {
      return XCTFail("实际 adapter 必须明确返回失败")
    }
    XCTAssertEqual(failure.code, "SCAN_FAILED")
  }
}

/// 线程安全记录 Sendable 结局，测试不读取 camera queue 内部状态。
private final class OutcomeProbe: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: [PluginDeviceScanOutcome] = []

  /// 返回独立快照，避免测试断言与相机队列并发访问数组。
  var values: [PluginDeviceScanOutcome] {
    lock.lock()
    defer { lock.unlock() }
    return stored
  }

  /// 记录正式 driver 已映射的结局，不替它实现映射。
  func append(_ value: PluginDeviceScanOutcome) {
    lock.lock()
    defer { lock.unlock() }
    stored.append(value)
  }
}

/// 仅替代 AVFoundation 硬件边界，正式 driver 仍负责串行调度、错误与去重。
private final class CaptureProbe: PluginScanCaptureBackend, @unchecked Sendable {
  private let mode: String
  private let lock = NSLock()
  private var stored: [String] = []
  private var queue: DispatchQueue?
  private var event: (@Sendable (PluginScanCaptureEvent) -> Void)?

  /// 指定可控系统失败，不计算公共协议预期。
  init(mode: String = "decoded") { self.mode = mode }

  /// 返回独立操作快照给主线程断言。
  var operations: [String] {
    lock.lock()
    defer { lock.unlock() }
    return stored
  }

  /// 配置必须在 driver 的同一串行队列执行。
  func configure(
    queue: DispatchQueue, event: @escaping @Sendable (PluginScanCaptureEvent) -> Void
  ) throws -> [PluginDeviceScanFormat] {
    self.queue = queue
    self.event = event
    record("configure")
    if mode == "configure" { throw PluginDeviceScanFailure("SCAN_FAILED", 500, "配置失败") }
    return [.qr, .code128]
  }

  /// 不启动相机的预览来源，仍走实际 ready/start 握手。
  var previewSource: PluginScanPreviewSource { PluginScanPreviewSource(session: nil) }

  /// 原始系统事件由正式 driver 映射，重复帧验证单次完成。
  func start() throws {
    record("start")
    switch mode {
    case "runtime": event?(.failed(.init("SCAN_FAILED", 500, "运行失败")))
    case "interrupt": event?(.interrupted)
    case "empty":
      event?(.completed(value: "", nativeFormat: AVMetadataObject.ObjectType.qr.rawValue))
    case "unknown": event?(.completed(value: "x", nativeFormat: "native.unknown"))
    default:
      event?(
        .completed(value: "001234", nativeFormat: AVMetadataObject.ObjectType.code128.rawValue))
      event?(.completed(value: "duplicate", nativeFormat: AVMetadataObject.ObjectType.qr.rawValue))
    }
  }

  /// 同步 stop 作为正式 driver 的关闭确认边界。
  func stop() { record("stop") }

  /// driver 必须撤销底层资源后才提供主线程关闭 ACK。
  func teardown() {
    record("teardown")
    event = nil
  }

  /// 记录每个调用，同时核对实际 queue identity。
  private func record(_ operation: String) {
    if let queue { dispatchPrecondition(condition: .onQueue(queue)) }
    lock.lock()
    defer { lock.unlock() }
    stored.append(operation)
  }
}
