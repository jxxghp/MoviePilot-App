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

  /// 两条共享序列驱动订阅设置使用的真实写入逻辑，记录每轮实际提交项。
  @MainActor
  @Test func followsSharedSettingsOutcomes() async throws {
    let url = try #require(
      Bundle.module.url(
        forResource: "settings-outcomes", withExtension: "json", subdirectory: "Fixtures/Contracts")
    )
    let data = try Data(contentsOf: url)
    let fixture = try JSONDecoder().decode(SettingsOutcomesFixture.self, from: data)
    #expect(fixture.contractVersion == 1)
    let nullCase = try #require(fixture.cases.first { $0.id == "settings-explicit-null" })
    let read = try JSONDecoder().decode(
      NativeSettingValue<JSONValue>.self, from: JSONEncoder().encode(nullCase.instance))
    #expect(nullCase.valid && read.value == nil)

    for sequence in fixture.sequences {
      var state = NativeSettingsWriteState()
      var draft = sequence.initial.baseline ?? [:]
      if sequence.initial.loaded { state.load(draft) }
      var writes: [[String: JSONValue]] = []
      var failed = false
      for action in sequence.actions {
        switch action.kind {
        case "readFailure":
          let details = try #require(action.value)
          #expect(details != .null)
          state = NativeSettingsWriteState()
        case "edit":
          let key = try #require(action.key)
          let value = try #require(action.value)
          draft[key] = value
        case "save":
          let snapshot = state
          var batch: [String: JSONValue] = [:]
          failed = false
          do {
            try await snapshot.save(
              draft: draft, fields: ["SubscribeSearchStrategy", "SUBSCRIBE_MODE"]
            ) { key, value in
              batch[key] = value
              let accepted = try #require(action.outcomes?[key])
              if !accepted { throw CocoaError(.fileWriteUnknown) }
            } confirm: { key, value in
              state.confirmSaved(key: key, value: value)
            }
          } catch let error as CocoaError {
            #expect(error.code == .fileWriteUnknown)
            failed = true
          }
          if !batch.isEmpty { writes.append(batch) }
          #expect(failed == (action.outcomes?.values.contains(false) ?? false))
        default:
          Issue.record("未知设置动作：\(action.kind)")
        }
      }
      #expect(writes == sequence.expected.writes)
      if let loaded = sequence.expected.loaded { #expect(state.isLoaded == loaded) }
      if let baseline = sequence.expected.baseline {
        #expect(state.pendingChanges(in: baseline).isEmpty)
        let original = try #require(sequence.initial.baseline)
        #expect(
          state.pendingChanges(in: original)
            == original.filter { key, value in
              baseline[key] != value
            })
      }
    }
  }
}

/// 共享设置验收夹具只解码运行序列所需的字段，业务写入仍由生产类型完成。
private struct SettingsOutcomesFixture: Decodable {
  let contractVersion: Int
  let cases: [Case]
  let sequences: [Sequence]

  /// 用于调用真实解码器的设置响应。
  struct Case: Decodable {
    let id: String
    let instance: JSONValue
    let valid: Bool
  }

  /// 每个序列同时保留初始值、操作和独立期望。
  struct Sequence: Decodable {
    let initial: Initial
    let actions: [Action]
    let expected: Expected
  }

  /// 读取完成前的草稿不能建立写入基线。
  struct Initial: Decodable {
    let loaded: Bool
    let baseline: [String: JSONValue]?
  }

  /// 用户修改和服务端回执都由夹具提供。
  struct Action: Decodable {
    let kind: String
    let key: String?
    let value: JSONValue?
    let outcomes: [String: Bool]?
  }

  /// 核对实际请求分组及最终可写状态。
  struct Expected: Decodable {
    let writes: [[String: JSONValue]]
    let loaded: Bool?
    let baseline: [String: JSONValue]?
  }
}
