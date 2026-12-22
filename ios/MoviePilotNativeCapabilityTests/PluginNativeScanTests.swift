@preconcurrency import AVFoundation
import MediaPlayer
import MoviePilotCore
import UIKit
import XCTest

@testable import MoviePilot

/// 实际 service 和 serial driver 的接线回归，不启动系统相机或权限弹窗。
@MainActor
final class PluginNativeScanTests: XCTestCase {
  /// SDK 文件 picker 刚开始呈现就被撤销时仍占租约，真实关闭后同一服务可以再选。
  func testTransientRevokeWaitsForActualDocumentPickerAndAllowsNewRequest() async throws {
    let harness = try NativePickerTestWindow()
    let gate = PluginDeviceInteractionCoordinator()
    var replies: [(id: String, ok: Bool, code: String?, cancelled: Bool?)] = []
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { id, ok, data, error in
        replies.append((id, ok, error?.code, data?["cancelled"] as? Bool))
      }, sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil },
      nativeSessionProvider: { nil }, interactionCoordinator: gate,
      presentationSource: { harness.presenter })
    addTeardownBlock {
      await MainActor.run { service.cleanup() }
      try await harness.dispose(gate: gate)
    }
    service.bindActivePlugin(id: "picker-owner", name: "本次选择器")
    XCTAssertTrue(service.handle(type: "device.pickFile", requestId: "first-file", payload: [:]))
    let first = try XCTUnwrap(
      harness.presenter.startedController as? UIDocumentPickerViewController)
    service.revokeTransientInteractions()
    service.revokeTransientInteractions()
    XCTAssertEqual(replies.map(\.id), ["first-file"])
    XCTAssertEqual(replies.first?.code, "HOST_DISPOSED")
    assertBusy(gate)
    try await harness.waitForClosedPicker(first, gate: gate)
    XCTAssertEqual(service.activePluginID, "picker-owner")
    XCTAssertEqual(service.activePluginName, "本次选择器")

    let presented = expectation(description: "second-sdk-document-picker-presented")
    harness.presenter.onPresented = { _ in presented.fulfill() }
    XCTAssertTrue(service.handle(type: "device.pickFile", requestId: "second-file", payload: [:]))
    await fulfillment(of: [presented], timeout: 5)
    harness.presenter.onPresented = nil
    let second = try XCTUnwrap(
      harness.presenter.startedController as? UIDocumentPickerViewController)
    XCTAssertFalse(second === first)
    // 注入旧系统回调验证生产 delegate 的归属保护，不声称实际用户选择了文件。
    service.documentPickerWasCancelled(first)
    await Task.yield()
    XCTAssertEqual(replies.map(\.id), ["first-file"])
    assertBusy(gate)
    service.documentPickerWasCancelled(second)
    try await harness.waitForClosedPicker(second, gate: gate)
    XCTAssertEqual(replies.map(\.id), ["first-file", "second-file"])
    XCTAssertEqual(replies.last?.ok, true)
    XCTAssertEqual(replies.last?.cancelled, true)
  }

  /// 系统已开始动画关闭时再撤销请求，加入原转场并在真实拆除前持续占用租约。
  func testTransientRevokeJoinsActualExternalPickerDismissal() async throws {
    let harness = try NativePickerTestWindow()
    let gate = PluginDeviceInteractionCoordinator()
    var replies: [String] = []
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { _, _, _, error in replies.append(error?.code ?? "success") },
      sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil }, nativeSessionProvider: { nil },
      interactionCoordinator: gate, presentationSource: { harness.presenter })
    addTeardownBlock {
      await MainActor.run { service.cleanup() }
      try await harness.dispose(gate: gate)
    }
    let presented = expectation(description: "sdk-picker-before-external-dismissal")
    harness.presenter.onPresented = { _ in presented.fulfill() }
    _ = service.handle(type: "device.pickFile", requestId: "externally-dismissing", payload: [:])
    await fulfillment(of: [presented], timeout: 5)
    harness.presenter.onPresented = nil
    let picker = try XCTUnwrap(
      harness.presenter.startedController as? UIDocumentPickerViewController)
    let externalClose = expectation(description: "actual-sdk-picker-external-dismissal-ended")
    picker.dismiss(animated: true) { externalClose.fulfill() }
    XCTAssertTrue(picker.isBeingDismissed)
    XCTAssertNotNil(picker.viewIfLoaded?.window)
    service.revokeTransientInteractions()
    service.revokeTransientInteractions()
    XCTAssertEqual(replies, ["HOST_DISPOSED"])
    assertBusy(gate)
    await fulfillment(of: [externalClose], timeout: 5)
    try await harness.waitForClosedPicker(picker, gate: gate)
    // 已撤销 token 后再收到原系统完成通知仍不得重复结算或抢走新租约。
    let next = try XCTUnwrap(gate.acquire(owner: UUID(), kind: "after-external-dismissal"))
    defer { gate.release(next) }
    if let presentation = picker.presentationController {
      service.presentationControllerDidDismiss(presentation)
      await Task.yield()
    }
    XCTAssertTrue(gate.owns(next))
    XCTAssertEqual(replies, ["HOST_DISPOSED"])
  }

  /// 窄撤销保留真实授权占用和插件身份，迟到授权不呈现或重复结算，之后还能新开扫码。
  func testTransientRevokeDuringPickerAuthorizationPreservesService() async throws {
    let gate = PluginDeviceInteractionCoordinator()
    let permissionStarted = expectation(description: "transient-picker-authorization-started")
    let scanPresented = expectation(description: "new-scan-after-transient-picker-revoke")
    var permission: CheckedContinuation<Void, Never>?
    var replies: [(String, String?)] = []
    let originalIdleTimer = UIApplication.shared.isIdleTimerDisabled
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { id, _, _, error in replies.append((id, error?.code)) },
      sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil }, nativeSessionProvider: { nil },
      interactionCoordinator: gate,
      scanEnvironment: .init(
        available: { true }, authorize: { true },
        present: { _, _, _ in scanPresented.fulfill() }, close: { _, completion in completion() }),
      pickerCameraAuthorization: {
        await withCheckedContinuation { continuation in
          permission = continuation
          permissionStarted.fulfill()
        }
      })
    defer {
      permission?.resume()
      service.cleanup()
      UIApplication.shared.isIdleTimerDisabled = originalIdleTimer
    }
    service.bindActivePlugin(id: "camera-owner", name: "原相机插件")
    _ = service.handle(type: "device.keepAwake", requestId: "awake", payload: ["enabled": true])
    _ = service.handle(
      type: "device.pickMedia", requestId: "camera-waiting", payload: ["source": "camera"])
    await fulfillment(of: [permissionStarted], timeout: 2)
    service.revokeTransientInteractions()
    service.revokeTransientInteractions()
    XCTAssertEqual(replies.filter { $0.0 == "camera-waiting" }.map { $0.1 }, ["HOST_DISPOSED"])
    XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
    XCTAssertEqual(service.activePluginID, "camera-owner")
    XCTAssertEqual(service.activePluginName, "原相机插件")
    assertBusy(gate)
    permission?.resume()
    permission = nil
    for _ in 0..<100 { await Task.yield() }
    let released = try XCTUnwrap(gate.acquire(owner: UUID(), kind: "after-permission"))
    gate.release(released)
    XCTAssertEqual(replies.filter { $0.0 == "camera-waiting" }.count, 1)
    _ = service.handle(type: "device.scanCode", requestId: "new-scan", payload: [:])
    await fulfillment(of: [scanPresented], timeout: 2)
    service.revokeTransientInteractions()
    XCTAssertEqual(replies.filter { $0.0 == "new-scan" }.map { $0.1 }, ["HOST_DISPOSED"])
  }

  /// 成功正等待关闭时窄撤销必须覆盖待发结果，重复旧 ACK/帧不能释放同服务的新请求。
  func testTransientRevokeRevokesClosingScanSuccessAndProtectsNextLease() async throws {
    let gate = PluginDeviceInteractionCoordinator()
    var presentation = expectation(description: "transient-first-scan-presented")
    var events: [@MainActor @Sendable (PluginDeviceScanOutcome) -> Void] = []
    var closes: [@MainActor @Sendable () -> Void] = []
    var replies: [(id: String, ok: Bool, code: String?, cancelled: Bool?)] = []
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { id, ok, data, error in
        replies.append((id, ok, error?.code, data?["cancelled"] as? Bool))
      }, sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil },
      nativeSessionProvider: { nil }, interactionCoordinator: gate,
      scanEnvironment: .init(
        available: { true }, authorize: { true },
        present: { _, _, callback in
          events.append(callback)
          presentation.fulfill()
        }, close: { _, callback in closes.append(callback) }))
    defer {
      service.cleanup()
      for close in closes { close() }
    }
    _ = service.handle(type: "device.scanCode", requestId: "closing-success", payload: [:])
    await fulfillment(of: [presentation], timeout: 2)
    let oldEvent = try XCTUnwrap(events.first)
    oldEvent(.result(.scanned(value: "old-result", format: .qr)))
    XCTAssertTrue(replies.isEmpty)
    service.revokeTransientInteractions()
    service.revokeTransientInteractions()
    XCTAssertEqual(replies.map(\.id), ["closing-success"])
    XCTAssertEqual(replies.first?.code, "HOST_DISPOSED")
    XCTAssertEqual(closes.count, 1)
    assertBusy(gate)
    let oldClose = try XCTUnwrap(closes.first)
    oldClose()

    presentation = expectation(description: "transient-second-scan-presented")
    _ = service.handle(type: "device.scanCode", requestId: "next-scan", payload: [:])
    await fulfillment(of: [presentation], timeout: 2)
    XCTAssertEqual(events.count, 2)
    oldClose()
    oldEvent(.result(.cancelled))
    assertBusy(gate)
    XCTAssertEqual(replies.map(\.id), ["closing-success"])
    events[1](.result(.cancelled))
    XCTAssertEqual(closes.count, 2)
    closes[1]()
    XCTAssertEqual(replies.map(\.id), ["closing-success", "next-scan"])
    XCTAssertEqual(replies.last?.ok, true)
    XCTAssertEqual(replies.last?.cancelled, true)
    let released = try XCTUnwrap(gate.acquire(owner: UUID(), kind: "after-next-scan"))
    gate.release(released)
  }

  /// 真正的静音循环播放器和 Now Playing 不因临时交互撤销而重置，另一个服务绑定不串身份。
  func testTransientRevokePreservesActualAudioAndPluginIdentity() throws {
    var responses: [String: [String: Any]] = [:]
    var failures: [String] = []
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { id, ok, data, error in
        if ok { responses[id] = data ?? [:] } else { failures.append(error?.code ?? "unknown") }
      }, sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil },
      nativeSessionProvider: { nil }, interactionCoordinator: PluginDeviceInteractionCoordinator())
    let other = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral), sendResponse: { _, _, _, _ in },
      sendDeviceEvent: { _, _ in }, sessionContextProvider: { nil },
      nativeSessionProvider: { nil }, interactionCoordinator: PluginDeviceInteractionCoordinator())
    defer {
      service.cleanup()
      other.cleanup()
    }
    service.bindActivePlugin(id: "audio-A", name: "测试播放器 A")
    _ = service.handle(
      type: "audio.play", requestId: "play",
      payload: ["base64": silentWAV().base64EncodedString(), "loop": true, "volume": 0.0])
    XCTAssertTrue(failures.isEmpty)
    let playbackID = try XCTUnwrap(responses["play"]?["playbackId"] as? String)
    _ = service.handle(
      type: "audio.setNowPlaying", requestId: "now-playing",
      payload: ["title": "临时交互保活测试", "artist": "模拟器夹具", "isPlaying": true])
    other.bindActivePlugin(id: "plugin-B", name: "另一个插件 B")
    service.revokeTransientInteractions()
    service.revokeTransientInteractions()
    _ = service.handle(type: "audio.status", requestId: "after-revoke", payload: [:])
    XCTAssertTrue(failures.isEmpty)
    XCTAssertEqual(responses["after-revoke"]?["playbackId"] as? String, playbackID)
    XCTAssertEqual(responses["after-revoke"]?["state"] as? String, "playing")
    XCTAssertEqual(
      MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String,
      "临时交互保活测试")
    XCTAssertEqual(service.activePluginID, "audio-A")
    XCTAssertEqual(service.activePluginName, "测试播放器 A")
    XCTAssertEqual(other.activePluginID, "plugin-B")
    XCTAssertEqual(other.activePluginName, "另一个插件 B")
  }

  /// 生成 200ms 静音 PCM WAV，仅使用本测试内存，不读取用户媒体。
  private func silentWAV() -> Data {
    let payloadBytes: UInt32 = 3200
    var bytes = Data()
    /// WAV 固定小端字段按明确宽度写入，与实际音频生产编码无关。
    func appendInteger(_ value: UInt32, width: Int = 4) {
      for index in 0..<width { bytes.append(UInt8(truncatingIfNeeded: value >> (index * 8))) }
    }
    bytes.append(contentsOf: "RIFF".utf8)
    appendInteger(36 + payloadBytes)
    bytes.append(contentsOf: "WAVEfmt ".utf8)
    appendInteger(16)
    appendInteger(1, width: 2)
    appendInteger(1, width: 2)
    appendInteger(8000)
    appendInteger(16000)
    appendInteger(2, width: 2)
    appendInteger(16, width: 2)
    bytes.append(contentsOf: "data".utf8)
    appendInteger(payloadBytes)
    bytes.append(Data(count: Int(payloadBytes)))
    return bytes
  }

  /// 测试断言失败也归还意外拿到的资源，避免污染后续回归。
  private func assertBusy(
    _ gate: PluginDeviceInteractionCoordinator, file: StaticString = #filePath, line: UInt = #line
  ) {
    let unexpected = gate.acquire(owner: UUID(), kind: "must-be-busy")
    XCTAssertNil(unexpected, file: file, line: line)
    if let unexpected { gate.release(unexpected) }
  }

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

/// 仅为 SDK picker 生命周期建立前台窗口，真实系统控制器仍由生产 service 呈现和关闭。
@MainActor
private final class NativePickerTestWindow {
  let window: UIWindow
  let presenter: NativePickerPresentationProbe
  private weak var previousKeyWindow: UIWindow?

  /// 在全新验收模拟器中借用前台 scene，不改变实例或登录数据。
  init() throws {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first {
        $0.activationState == .foregroundActive
      })
    previousKeyWindow = scene.windows.first { $0.isKeyWindow }
    window = UIWindow(windowScene: scene)
    presenter = NativePickerPresentationProbe()
    window.rootViewController = presenter
    window.windowLevel = .alert + 1
    window.makeKeyAndVisible()
    presenter.view.layoutIfNeeded()
  }

  /// 租约归还时核对原控制器的真实 UIKit 关联，测试计时不参与生产资源释放。
  func waitForClosedPicker(
    _ picker: UIDocumentPickerViewController, gate: PluginDeviceInteractionCoordinator,
    file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline {
      if let lease = gate.acquire(owner: UUID(), kind: "picker-closed-probe") {
        defer { gate.release(lease) }
        XCTAssertNil(presenter.presentedViewController, file: file, line: line)
        XCTAssertNil(picker.presentingViewController, file: file, line: line)
        XCTAssertNil(picker.viewIfLoaded?.window, file: file, line: line)
        XCTAssertFalse(picker.isBeingPresented, file: file, line: line)
        XCTAssertFalse(picker.isBeingDismissed, file: file, line: line)
        return
      }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("SDK picker 撤销未等到真实关闭和租约归还", file: file, line: line)
    throw NativePickerWindowFailure.closeTimedOut
  }

  /// 无论用例成功或失败，实际关闭及租约归还前不拆窗口，避免残留 UI 污染下一用例。
  func dispose(
    gate: PluginDeviceInteractionCoordinator, file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    presenter.onPresented = nil
    let failureDeadline = Date().addingTimeInterval(10)
    var reportedFailure = false
    while true {
      if presenter.allPresentationsClosed,
        let lease = gate.acquire(owner: UUID(), kind: "sdk-picker-teardown")
      {
        gate.release(lease)
        break
      }
      if !reportedFailure, Date() >= failureDeadline {
        XCTFail("SDK picker 的窗口或租约尚未结束，保留本测试窗口继续等待真实关闭", file: file, line: line)
        reportedFailure = true
      }
      // runner 的单项超时会报告未能收尾，不强制清 gate 或移除仍在关闭的控制器。
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    window.isHidden = true
    window.rootViewController = nil
    if let previousKeyWindow, !previousKeyWindow.isHidden { previousKeyWindow.makeKey() }
  }
}

/// SDK 生命周期测试专用超时类型，不包含文件内容或认证信息。
private enum NativePickerWindowFailure: Error {
  case closeTimedOut
}

/// 观察原始 UIKit present，不模拟文件面板、不制造选择结果或替换 completion。
@MainActor
private final class NativePickerPresentationProbe: UIViewController {
  private(set) var startedController: UIViewController?
  var onPresented: ((UIViewController) -> Void)?
  private var pendingPresentations = 0
  private var ownedPresentations: [UIViewController] = []

  /// UIKit 完成呈现且本窗口全部控制器物理脱离后，才能开始下一用例。
  var allPresentationsClosed: Bool {
    pendingPresentations == 0 && presentedViewController == nil
      && ownedPresentations.allSatisfy {
        $0.presentingViewController == nil && $0.viewIfLoaded?.window == nil
          && !$0.isBeingPresented && !$0.isBeingDismissed
      }
  }

  /// 捕获原控制器以验证最终拆除，系统呈现仍完整透传给 UIViewController。
  override func present(
    _ viewControllerToPresent: UIViewController, animated flag: Bool,
    completion: (() -> Void)? = nil
  ) {
    startedController = viewControllerToPresent
    pendingPresentations += 1
    ownedPresentations.append(viewControllerToPresent)
    super.present(viewControllerToPresent, animated: flag) { [weak self] in
      self?.pendingPresentations -= 1
      completion?()
      self?.onPresented?(viewControllerToPresent)
    }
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
