import Foundation
import Testing

@testable import MoviePilotCore

/// 保护未知设置、部分保存和显式空配置的写回边界。
@Suite("设置读取与保存保护")
struct NativeSettingsWriteStateTests {
  /// 服务端明确返回 null 时，允许用户从未配置状态开始编辑。
  @Test func explicitNullIsUnconfigured() throws {
    let box = try JSONDecoder().decode(
      NativeSettingValue<[Int]>.self, from: Data(#"{"value":null}"#.utf8))
    #expect(box.value == nil)
    var state = NativeSettingsWriteState()
    state.load(["RssSites": .array([])])
    #expect(state.pendingChanges(in: ["RssSites": .array([])]).isEmpty)
    #expect(state.pendingChanges(in: ["RssSites": .array([.number(3)])]).count == 1)
  }

  /// 缺少 value、错误类型和损坏 JSON 必须失败，不能生成空数组基线。
  @Test(arguments: [#"{}"#, #"{"value":"wrong"}"#, #"{"value":[3,"wrong"]}"#, "{"])
  func malformedResponseRemainsUnknown(body: String) {
    #expect(throws: (any Error).self) {
      try JSONDecoder().decode(NativeSettingValue<[Int]>.self, from: Data(body.utf8))
    }
    let state = NativeSettingsWriteState()
    #expect(!state.isLoaded)
    #expect(state.pendingChanges(in: ["RssSites": .array([])]).isEmpty)
  }

  /// 只提交实际改动且读到过的字段，不为其它默认值产生写请求。
  @Test func writesOnlyKnownChangedFields() {
    var state = NativeSettingsWriteState()
    state.load(["RssSites": .array([.number(3)]), "SUBSCRIBE_MODE": .string("spider")])
    let changes = state.pendingChanges(in: [
      "RssSites": .array([]), "SUBSCRIBE_MODE": .string("spider"), "unknown": .array([]),
    ])
    #expect(changes == ["RssSites": .array([])])
  }

  /// 首项成功、后项失败后，重试只包含剩余修改，成功项不再重复提交。
  @Test func partialSuccessAdvancesOnlyConfirmedBaseline() {
    var state = NativeSettingsWriteState()
    state.load(["RssSites": .array([.number(3)]), "IndexerSites": .array([.number(3)])])
    let draft: [String: JSONValue] = ["RssSites": .array([]), "IndexerSites": .array([])]
    #expect(state.pendingChanges(in: draft).count == 2)
    state.confirmSaved(key: "RssSites", value: .array([]))
    #expect(state.pendingChanges(in: draft) == ["IndexerSites": .array([])])
    state.confirmSaved(key: "IndexerSites", value: .array([]))
    #expect(state.pendingChanges(in: draft).isEmpty)
  }

  /// 单项失败没有成功确认，不得标记已保存或清除用户选择。
  @Test func failedSaveKeepsMediaSourceDraftDirty() {
    var state = NativeSettingsWriteState()
    state.load(["SEARCH_SOURCE": .string("themoviedb,musicbrainz,douban")])
    let draft: [String: JSONValue] = ["SEARCH_SOURCE": .string("douban,musicbrainz,themoviedb")]
    #expect(state.pendingChanges(in: draft) == draft)
    #expect(
      state.pendingChanges(in: ["SEARCH_SOURCE": .string("themoviedb,musicbrainz,douban")]).isEmpty)
    state.confirmSaved(key: "SEARCH_SOURCE", value: draft["SEARCH_SOURCE"]!)
    #expect(state.pendingChanges(in: draft).isEmpty)
  }

  /// 成功确认以实际提交值为准，不误吞提交期间追加的修改。
  @Test func preservesEditsMadeAfterSubmission() {
    var state = NativeSettingsWriteState()
    state.load(["SEARCH_SOURCE": .string("themoviedb")])
    state.confirmSaved(key: "SEARCH_SOURCE", value: .string("douban"))
    #expect(
      state.pendingChanges(in: ["SEARCH_SOURCE": .string("bangumi")])
        == ["SEARCH_SOURCE": .string("bangumi")])
  }
}
