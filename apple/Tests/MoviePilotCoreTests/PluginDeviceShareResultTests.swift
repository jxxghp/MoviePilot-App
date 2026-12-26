import Foundation
import MoviePilotCore
import Testing

/// 使用共享设备动作序列验证 iOS 分享结果适配器。
@Suite("插件设备分享结果")
struct PluginDeviceShareResultTests {
  /// 系统分享完成回调应生成共享夹具定义的完成结果。
  @Test func mapsCompletedActivityFromSharedSequence() throws {
    try assertResult(sequenceID: "device-share-ios-completed", expectedDriverState: "completed")
  }

  /// 系统分享取消回调不能错误报告为完成。
  @Test func mapsCancelledActivityFromSharedSequence() throws {
    try assertResult(sequenceID: "device-share-ios-cancelled", expectedDriverState: "cancelled")
  }

  /// 生产分享回调适配器必须与共享动作序列的独立预期相符。
  private func assertResult(sequenceID: String, expectedDriverState: String) throws {
    let fixtureURL = try #require(
      Bundle.module.url(
        forResource: "device", withExtension: "json", subdirectory: "Fixtures/Contracts"))
    let fixture = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as? [String: Any])
    let sequences = try #require(fixture["sequences"] as? [[String: Any]])
    let sequence = try #require(sequences.first { $0["id"] as? String == sequenceID })
    let actions = try #require(sequence["actions"] as? [[String: Any]])
    let action = try #require(actions.first)
    let request = try #require(action["request"] as? [String: Any])
    #expect(request["method"] as? String == "device.share")
    #expect(request["params"] is [String: Any])

    let driverOutcome = try #require(action["driverOutcome"] as? [String: Any])
    let driverState = try #require(driverOutcome["state"] as? String)
    #expect(driverState == expectedDriverState)
    let expected = try #require(sequence["expected"] as? [String: Any])
    let results = try #require(expected["results"] as? [[String: Any]])
    let expectedResult = try #require(results.first?["result"] as? [String: Any])

    let result = PluginDeviceShareResult(activityCompleted: driverState == "completed")
    let actualData = try JSONSerialization.data(
      withJSONObject: result.bridgePayload, options: [.sortedKeys])
    let expectedData = try JSONSerialization.data(
      withJSONObject: expectedResult, options: [.sortedKeys])
    #expect(actualData == expectedData)
  }
}
