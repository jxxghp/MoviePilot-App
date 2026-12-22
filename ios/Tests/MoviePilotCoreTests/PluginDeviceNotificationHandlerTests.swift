import Foundation
import MoviePilotCore
import Testing

/// 通过真实生产通知处理器验证共享合同、系统边界和取消行为。
@MainActor
@Suite("插件本地通知处理")
struct PluginDeviceNotificationHandlerTests {
  /// 能力报告描述系统接纳与参数支持，不冒充用户授权或已经显示。
  @Test func exposesSystemSchedulingCapabilityBeforeRequest() throws {
    let report = PluginDeviceNotificationHandler.capabilityReport
    #expect(report["support"] as? String == "supported")
    #expect(report["resultObservation"] as? String == "scheduled")
    #expect((report["parameters"] as? [String: String])?["delaySec"] == "supported")
    #expect(report["permission"] == nil)
    #expect(report["limitations"] as? [String] == [])
  }

  /// 共享黄金动作必须经过参数、授权及提交处理，不能只检查回执构造器。
  @Test func executesSharedSystemScheduleSequence() async throws {
    let sequence = try sharedSequence("device-notify-ios-system-scheduled")
    let action = try #require((sequence["actions"] as? [[String: Any]])?.first)
    let request = try #require(action["request"] as? [String: Any])
    let params = try #require(request["params"] as? [String: Any])
    let outcome = try #require(action["driverOutcome"] as? [String: Any])
    let expected = try #require(sequence["expected"] as? [String: Any])
    let result = try #require((expected["results"] as? [[String: Any]])?.first)
    let expectedPayload = try #require(result["result"] as? [String: Any])
    let probe = SystemProbe()

    #expect(request["method"] as? String == "device.notify")
    let receipt = try await probe.handle(params)

    try expectJSON(receipt.bridgePayload, equals: expectedPayload)
    #expect(probe.authorizationRequests == 1)
    #expect(probe.submitted.count == 1)
    #expect(probe.submitted.first?.delaySec == 12)
    #expect(probe.submitted.first?.id == params["id"] as? String)
    #expect(outcome["mechanism"] as? String == "system")
    #expect(outcome["persistent"] as? Bool == true)
    #expect(expected["effects"] as? [String] == ["notificationScheduled"])
  }

  /// SDK 实际把 requestId 放在 payload 中，传输标识不能被当成未知业务参数拒绝。
  @Test func acceptsWirePayloadWithTransportRequestIdentifier() async throws {
    let probe = SystemProbe()
    let receipt = try await probe.handle([
      "requestId": "wire-request", "title": "真实封套", "body": "测试", "id": "notice-id",
      "delaySec": 12,
    ])
    #expect(receipt.id == "notice-id")
    #expect(probe.authorizationRequests == 1)
    #expect(probe.submitted.single?.id == "notice-id")
    #expect(probe.submitted.single?.delaySec == 12)
    #expect(receipt.bridgePayload["requestId"] == nil)
  }

  /// 只剥离协议声明的 requestId；未知字段与损坏的传输标识仍在副作用前拒绝。
  @Test func validatesTransportMetadataWithoutWeakeningBusinessParameters() async throws {
    for payload: [String: Any] in [
      ["requestId": "wire-request", "title": "通知", "unknown_parameter": true],
      ["requestId": 1, "title": "通知"],
      ["requestId": "", "title": "通知"],
    ] {
      let probe = SystemProbe()
      let failure = try await rejected(probe, payload: payload)
      #expect(failure.status == 400)
      #expect(probe.authorizationRequests == 0)
      #expect(probe.submitted.isEmpty)
    }
  }

  /// 缺省或显式零延迟必须交给系统立即提交，不隐式改成 0.2 秒。
  @Test func zeroAndDefaultDelayRemainImmediate() async throws {
    for params: [String: Any] in [["title": "即时通知"], ["title": "即时通知", "delaySec": 0]] {
      let probe = SystemProbe()
      _ = try await probe.handle(params)
      #expect(probe.submitted.single?.delaySec == 0)
    }
  }

  /// 系统允许的正小数延迟不得被处理器偷偷截断或夹为旧默认值。
  @Test func preservesPositiveFractionalDelayAndBody() async throws {
    let probe = SystemProbe()
    _ = try await probe.handle(["title": " 短延迟 ", "body": " 内容 \n", "delaySec": 0.01])
    #expect(probe.submitted.single?.delaySec == 0.01)
    #expect(probe.submitted.single?.title == "短延迟")
    #expect(probe.submitted.single?.body == " 内容 \n")
  }

  /// 未知字段在授权或系统提交前明确拒绝，避免成功响应掩盖被忽略参数。
  @Test func rejectsUnknownParametersBeforeSystemEffects() async throws {
    let probe = SystemProbe()
    let failure = try await rejected(probe, payload: ["title": "通知", "ignored": true])
    #expect(failure.code == "UNSUPPORTED_PARAMETER")
    #expect(failure.status == 400)
    #expect(probe.authorizationRequests == 0)
    #expect(probe.submitted.isEmpty)
  }

  /// 无效标题、字段类型、非有限或负延迟都不能触发授权或发布。
  @Test func rejectsInvalidParametersBeforeSystemEffects() async throws {
    let payloads: [[String: Any]] = [
      [:], ["body": "只有内容"], ["title": ""], ["title": " \n"], ["title": 1],
      ["title": "通知", "body": NSNull()], ["title": "通知", "body": true],
      ["title": "通知", "id": ""], ["title": "通知", "id": " \n"],
      ["title": "通知", "id": 1], ["title": "通知", "delaySec": -0.01],
      ["title": "通知", "delaySec": Double.nan],
      ["title": "通知", "delaySec": Double.infinity],
      ["title": "通知", "delaySec": true], ["title": "通知", "delaySec": "12"],
      ["title": "通知", "delaySec": NSNull()],
    ]
    for payload in payloads {
      let probe = SystemProbe()
      let failure = try await rejected(probe, payload: payload)
      #expect(failure.code == "INVALID_NOTIFICATION")
      #expect(failure.status == 400)
      #expect(probe.authorizationRequests == 0)
      #expect(probe.submitted.isEmpty)
    }
  }

  /// 同一公开 ID 的系统标识按插件隔离，分隔符与中文组合也没有歧义。
  @Test func isolatesSystemIdentifierByPluginWithoutHashCollisions() async throws {
    let left = SystemProbe()
    let right = SystemProbe()
    _ = try await left.handle(["title": "通知", "id": "c"], pluginID: "a:b")
    _ = try await right.handle(["title": "通知", "id": "b:c"], pluginID: "a")
    #expect(left.submitted.single?.systemIdentifier != right.submitted.single?.systemIdentifier)

    let first = SystemProbe()
    let second = SystemProbe()
    _ = try await first.handle(["title": "通知", "id": "Aa"], pluginID: "中文")
    _ = try await second.handle(["title": "通知", "id": "BB"], pluginID: "中文")
    #expect(first.submitted.single?.systemIdentifier != second.submitted.single?.systemIdentifier)
  }

  /// 同插件的重复 ID 保持相同系统标识，由通知中心执行替换。
  @Test func keepsSystemIdentifierStableForReplacement() async throws {
    let probe = SystemProbe()
    let first = try await probe.handle(["title": "旧标题", "id": "replace-me"])
    let second = try await probe.handle(["title": "新标题", "id": "replace-me"])
    #expect(first.id == second.id)
    #expect(probe.submitted.count == 2)
    #expect(probe.submitted[0].systemIdentifier == probe.submitted[1].systemIdentifier)
    #expect(probe.submitted[1].title == "新标题")
  }

  /// 调用方省略 ID 时使用已注入生成器，回执仍保留同一个公开标识。
  @Test func generatesAnIdentifierOnlyWhenOmitted() async throws {
    let probe = SystemProbe()
    let receipt = try await probe.handle(["title": "通知"])
    #expect(receipt.id == "generated-notice")
    #expect(probe.submitted.single?.id == receipt.id)
    #expect(probe.generatedIDs == 1)
  }

  /// 授权拒绝必须保留权限错误，系统提交次数为零。
  @Test func permissionDenialDoesNotSubmitNotification() async throws {
    let probe = SystemProbe()
    probe.granted = false
    let failure = try await rejected(probe, payload: ["title": "通知"])
    #expect(failure.code == "PERMISSION_DENIED")
    #expect(failure.status == 403)
    #expect(probe.authorizationRequests == 1)
    #expect(probe.submitted.isEmpty)
  }

  /// 授权调用异常与用户拒绝分别反馈，不伪装成成功回执。
  @Test func authorizationFailureIsNotPermissionDenial() async throws {
    let probe = SystemProbe()
    probe.authorizationError = NSError(domain: "notify-test", code: 1)
    let failure = try await rejected(probe, payload: ["title": "通知"])
    #expect(failure.code == "NOTIFY_FAILED")
    #expect(failure.status == 500)
    #expect(probe.submitted.isEmpty)
  }

  /// 系统提交失败保持可观察错误，不能先返回 scheduled 成功。
  @Test func systemSubmissionFailureDoesNotReturnReceipt() async throws {
    let probe = SystemProbe()
    probe.submitError = NSError(
      domain: "notify-test", code: 2, userInfo: [NSLocalizedDescriptionKey: "系统拒绝提交"])
    let failure = try await rejected(probe, payload: ["title": "通知"])
    #expect(failure.code == "NOTIFY_FAILED")
    #expect(failure.status == 500)
    #expect(failure.message == "系统拒绝提交")
    #expect(probe.submitted.count == 1)
  }

  /// 授权期间卸载插件会取消任务，迟到允许结果也不能继续向系统提交。
  @Test func cancellationDuringAuthorizationPreventsSubmission() async throws {
    let probe = SystemProbe()
    let task = Task { @MainActor in
      try await PluginDeviceNotificationHandler.handle(
        payload: ["title": "通知"], pluginID: "fixture-plugin",
        requestAuthorization: {
          await withCheckedContinuation { continuation in
            probe.authorizationContinuation = continuation
          }
        },
        submit: { probe.submitted.append($0) })
    }
    for _ in 0..<1000 {
      if probe.authorizationContinuation != nil { break }
      await Task.yield()
    }
    let continuation = try #require(probe.authorizationContinuation)
    task.cancel()
    continuation.resume(returning: true)
    do {
      _ = try await task.value
      Issue.record("已取消的通知请求不应返回回执")
    } catch {
      #expect(error is CancellationError)
    }
    #expect(probe.submitted.isEmpty)
  }

  /// 正在系统提交期间被撤销的请求也不能对调用者回传成功。
  @Test func cancellationDuringSubmissionDoesNotReturnReceipt() async throws {
    let task = Task { @MainActor in
      try await PluginDeviceNotificationHandler.handle(
        payload: ["title": "通知"], pluginID: "fixture-plugin",
        requestAuthorization: { true },
        submit: { _ in throw CancellationError() })
    }
    do {
      _ = try await task.value
      Issue.record("系统提交取消不应返回回执")
    } catch {
      #expect(error is CancellationError)
    }
  }

  /// 取得业务失败，同时防止测试把意外成功当作可接受结果。
  private func rejected(_ probe: SystemProbe, payload: [String: Any]) async throws
    -> PluginDeviceNotificationFailure
  {
    do {
      _ = try await probe.handle(payload)
      Issue.record("无效或失败通知请求不应返回成功")
      throw NSError(domain: "notify-test", code: 3)
    } catch let failure as PluginDeviceNotificationFailure {
      return failure
    }
  }

  /// 读取已同步的共享通知序列，预期结果独立于生产实现。
  private func sharedSequence(_ id: String) throws -> [String: Any] {
    let url = try #require(
      Bundle.module.url(
        forResource: "device", withExtension: "json", subdirectory: "Fixtures/Contracts"))
    let fixture = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let sequences = try #require(fixture["sequences"] as? [[String: Any]])
    return try #require(sequences.first { $0["id"] as? String == id })
  }

  /// 逐字段精确比对桥接 payload，防止额外字段或丢失字段被局部断言掩盖。
  private func expectJSON(_ actual: [String: Any], equals expected: [String: Any]) throws {
    let actualData = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
    let expectedData = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])
    #expect(actualData == expectedData)
  }
}

/// 保存系统调用边界的行为，所有测试均经过同一个生产处理器。
@MainActor
private final class SystemProbe {
  var authorizationRequests = 0
  var generatedIDs = 0
  var granted = true
  var authorizationError: (any Error)?
  var submitError: (any Error)?
  var submitted: [PluginDeviceNotificationRequest] = []
  var authorizationContinuation: CheckedContinuation<Bool, Never>?

  /// 使用可观察授权与提交边界运行生产 handler。
  func handle(_ payload: [String: Any], pluginID: String = "fixture-plugin") async throws
    -> PluginDeviceNotificationReceipt
  {
    try await PluginDeviceNotificationHandler.handle(
      payload: payload, pluginID: pluginID,
      makeID: {
        self.generatedIDs += 1
        return "generated-notice"
      },
      requestAuthorization: {
        self.authorizationRequests += 1
        if let error = self.authorizationError { throw error }
        return self.granted
      },
      submit: { request in
        self.submitted.append(request)
        if let error = self.submitError { throw error }
      })
  }
}

/// 为只应发生一次的系统提交提供不隐藏次数错误的读取方式。
extension Array {
  fileprivate var single: Element? { count == 1 ? first : nil }
}
