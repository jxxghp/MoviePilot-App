import Foundation
import MoviePilotCore
import Testing

/// 正式扫码处理器的严格请求、系统结局和资源归属回归。
@Suite("插件原生扫码")
@MainActor
struct PluginDeviceScanTests {
  /// 九份共享黄金驱动正式 handler，独立预期不是测试边界直接透传的结果。
  @Test func executesSharedScannerGoldens() async throws {
    let url = try #require(
      Bundle.module.url(
        forResource: "device", withExtension: "json", subdirectory: "Fixtures/Contracts"))
    let fixture = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let sequences = try #require(fixture["sequences"] as? [[String: Any]])
    let names = [
      "decoded", "linear", "cancelled", "permission-denied", "unavailable", "startup-failure",
      "runtime-failure", "empty-result", "unknown-format",
    ]
    for name in names {
      let id = "device-scan-\(name)-ios"
      let sequence = try #require(sequences.first { $0["id"] as? String == id })
      let action = try #require((sequence["actions"] as? [[String: Any]])?.first)
      let request = try #require(action["request"] as? [String: Any])
      let input = try #require(action["driverOutcome"] as? [String: Any])
      let expected = try #require(sequence["expected"] as? [String: Any])
      let environment = try #require(sequence["environment"] as? [String: Any])
      let permission = (environment["permissions"] as? [String: String])?["camera"]
      var replies: [PluginDeviceScanOutcome] = []
      var opened = false
      let handler = PluginDeviceScanHandler(
        environment: .init(
          available: { input["state"] as? String != "unavailable" },
          authorize: { permission == "granted" },
          present: { _, _, callback in
            if input["failureStage"] as? String == "startup" {
              throw PluginDeviceScanFailure("SCAN_FAILED", 500, "系统启动失败")
            }
            opened = true
            switch input["state"] as? String {
            case "cancelled": callback(.result(.cancelled))
            case "failed": callback(.failure(.init("SCAN_FAILED", 500, "系统运行失败")))
            default:
              do {
                callback(
                  .result(
                    try .completed(
                      value: input["value"] as? String ?? "",
                      format: input["format"] as? String ?? "")))
              } catch let failure as PluginDeviceScanFailure { callback(.failure(failure)) }
            }
          }, close: { _, completion in completion() }),
        interactions: PluginDeviceInteractionCoordinator(),
        reply: { _, outcome in replies.append(outcome) })
      handler.start(requestID: id, payload: request["params"] as? [String: Any] ?? [:])
      for _ in 0..<100 where replies.isEmpty { await Task.yield() }
      #expect(replies.count == 1)
      let result = try #require(replies.first)
      if let failure = (expected["errors"] as? [[String: Any]])?.first {
        guard case .failure(let actual) = result else {
          Issue.record("应返回错误")
          continue
        }
        #expect(actual.code == failure["code"] as? String)
      } else {
        guard case .result(let actual) = result else {
          Issue.record("应返回结果")
          continue
        }
        let payload = try #require(((expected["results"] as? [[String: Any]])?.first)?["result"])
        #expect(
          try JSONSerialization.data(withJSONObject: actual.bridgePayload, options: [.sortedKeys])
            == JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
      }
      #expect((expected["effects"] as? [String]) == [opened ? "scannerOpened" : "noSideEffect"])
    }
  }

  /// 按 codepoint 计算并保留原文，非法字段在系统调用前拒绝。
  @Test func strictUnicodeOptions() throws {
    let text = "  MoviePilot 😀\n"
    #expect(try PluginDeviceScanOptions(payload: ["prompt": text], requestID: "r").prompt == text)
    #expect(try PluginDeviceScanOptions(payload: [:], requestID: "r").prompt == nil)
    for payload: [String: Any] in [
      ["prompt": ""], ["prompt": "\u{FEFF}\u{85}\u{3000}\t"], ["prompt": NSNull()],
      ["prompt": 1], ["extra": true], ["requestId": "wrong"], ["requestId": NSNull()],
      ["prompt": String(repeating: "😀", count: 201)],
      ["prompt": String(repeating: "e\u{301}", count: 101)],
    ] {
      #expect(throws: PluginDeviceScanFailure.self) {
        try PluginDeviceScanOptions(payload: payload, requestID: "r")
      }
    }
    #expect(
      try PluginDeviceScanOptions(
        payload: ["prompt": String(repeating: "😀", count: 200)], requestID: "r"
      )
      .prompt?.unicodeScalars.count == 200)
    for id in ["", "尾", "bad\n", String(repeating: "a", count: 129)] {
      #expect(throws: PluginDeviceScanFailure.self) {
        try PluginDeviceScanOptions(payload: [:], requestID: id)
      }
    }
  }

  /// 固定八格式及原文严格回传，未知或空终态不是取消。
  @Test func resultAndCapabilitiesStayAccurate() throws {
    #expect(PluginDeviceScanFormat.allCases.count == 8)
    for format in PluginDeviceScanFormat.allCases {
      let result = try PluginDeviceScanResult.completed(value: " 001 😀 ", format: format.rawValue)
      #expect(result.bridgePayload["value"] as? String == " 001 😀 ")
      #expect(result.bridgePayload["format"] as? String == format.rawValue)
    }
    #expect(PluginDeviceScanResult.cancelled.bridgePayload.keys.sorted() == ["cancelled"])
    #expect(throws: PluginDeviceScanFailure.self) {
      try PluginDeviceScanResult.completed(value: "", format: "QR_CODE")
    }
    #expect(throws: PluginDeviceScanFailure.self) {
      try PluginDeviceScanResult.completed(value: "x", format: "native.raw")
    }
    let none = PluginDeviceScanHandler.capabilityReport(available: false, permission: "denied")
    #expect(none["permission"] as? String == "unsupported")
    #expect(Set((none["formats"] as? [String: String] ?? [:]).values) == ["unavailable"])
    let unknown = PluginDeviceScanHandler.capabilityReport(available: true, permission: "denied")
    #expect(Set((unknown["formats"] as? [String: String] ?? [:]).values) == ["conditional"])
    let probed = PluginDeviceScanHandler.capabilityReport(
      available: true, permission: "granted", probedFormats: [.qr])
    #expect((probed["formats"] as? [String: String])?["QR_CODE"] == "supported")
    #expect((probed["formats"] as? [String: String])?["CODE_128"] == "unsupported")
  }

  /// 权限等待前占位，宿主失效与晚授权不呈现，也不解锁新请求。
  @Test func latePermissionAndCloseCannotEscapeOwner() async throws {
    let system = ScanSystemProbe()
    system.delayPermission = true
    let gate = PluginDeviceInteractionCoordinator()
    let handler = system.handler(gate)
    handler.start(requestID: "A", payload: [:])
    await system.waitForPermission()
    handler.start(requestID: "busy", payload: [:])
    #expect(system.replies.last?.1 == .failure(.init("SCAN_BUSY", 409, "已有打开或正在关闭的相机或选择器")))
    handler.cleanup()
    #expect(system.replies.last?.1 == .failure(.init("HOST_DISPOSED", 410, "插件宿主已释放扫码请求")))
    #expect(gate.acquire(owner: UUID(), kind: "picker") == nil)
    system.closeCompletion?()
    #expect(gate.acquire(owner: UUID(), kind: "picker") == nil)
    system.permission?.resume(returning: true)
    system.permission = nil
    await Task.yield()
    #expect(system.presentCount == 0)
    system.closeCompletion?()
    let lease = try #require(gate.acquire(owner: UUID(), kind: "picker"))
    system.closeCompletion?()
    #expect(gate.owns(lease))
    gate.release(lease)
  }

  /// 成功等待物理关闭时 cleanup 撤销原成功回包，重复帧只结算一次。
  @Test func cleanupWhileClosingRevokesPendingSuccess() async {
    let system = ScanSystemProbe()
    let gate = PluginDeviceInteractionCoordinator()
    let handler = system.handler(gate)
    handler.start(requestID: "A", payload: [:])
    await system.waitForPresentation()
    system.event?(.result(.scanned(value: "001", format: .code128)))
    system.event?(.result(.cancelled))
    #expect(system.replies.isEmpty)
    handler.cleanup()
    system.closeCompletion?()
    #expect(system.replies.count == 1)
    #expect(system.replies.first?.1 == .failure(.init("HOST_DISPOSED", 410, "插件宿主已释放扫码请求")))
    #expect(system.closeCount == 1)
  }

  /// 相机/相册/文件同一租约互斥，旧释放不能释放新身份。
  @Test func pickerAndScanShareLease() async throws {
    let gate = PluginDeviceInteractionCoordinator()
    let picker = try #require(gate.acquire(owner: UUID(), kind: "picker"))
    let system = ScanSystemProbe()
    let handler = system.handler(gate)
    handler.start(requestID: "busy", payload: [:])
    #expect(system.replies.first?.1 == .failure(.init("SCAN_BUSY", 409, "已有打开或正在关闭的相机或选择器")))
    #expect(system.permissionCalls == 0)
    gate.release(picker)
    handler.start(requestID: "scan", payload: [:])
    await system.waitForPresentation()
    gate.release(picker)
    #expect(gate.acquire(owner: UUID(), kind: "picker") == nil)
    system.event?(.result(.cancelled))
    #expect(gate.acquire(owner: UUID(), kind: "picker") == nil)
    system.closeCompletion?()
    #expect(system.replies.last?.1 == .result(.cancelled))
    #expect(gate.acquire(owner: UUID(), kind: "picker") != nil)
  }
}

/// 系统边界只控制时机并记录调用，真实处理器仍负责全部请求状态。
@MainActor
private final class ScanSystemProbe {
  var delayPermission = false
  var permission: CheckedContinuation<Bool, Never>?
  var event: ((PluginDeviceScanOutcome) -> Void)?
  var closeCompletion: (() -> Void)?
  var replies: [(String, PluginDeviceScanOutcome)] = []
  var permissionCalls = 0
  var presentCount = 0
  var closeCount = 0

  /// 为每个测试建立独立正式处理器，不复制其状态规则。
  func handler(_ gate: PluginDeviceInteractionCoordinator) -> PluginDeviceScanHandler {
    PluginDeviceScanHandler(
      environment: .init(
        available: { true },
        authorize: { [self] in
          permissionCalls += 1
          if delayPermission { return await withCheckedContinuation { permission = $0 } }
          return true
        },
        present: { [self] _, _, callback in
          presentCount += 1
          event = callback
        },
        close: { [self] _, completion in
          closeCount += 1
          closeCompletion = completion
        }), interactions: gate, reply: { [self] in replies.append(($0, $1)) })
  }

  /// 让出主执行器直到正式 handler 进入权限边界，失败不会被计为跳过。
  func waitForPermission() async {
    for _ in 0..<100 where permissionCalls == 0 { await Task.yield() }
    #expect(permissionCalls == 1)
  }

  /// 等待实际 present 回调，不通过任意 sleep 猜测调度时序。
  func waitForPresentation() async {
    for _ in 0..<100 where presentCount == 0 { await Task.yield() }
    #expect(presentCount == 1)
  }
}
