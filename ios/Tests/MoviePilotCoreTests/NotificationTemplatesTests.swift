import Foundation
import MoviePilotCore
import Testing

/// 直接验证完整配置和真实请求 JSON，预览记录不参与保存。
struct NotificationTemplatesTests {
  /// 不完整设置、重复类型和非法时间不能成为可写基线。
  @Test func globalSettingsRequireCompleteValues() throws {
    let decoder = JSONDecoder()
    typealias Setting = NoticeSetting<[GlobalNotificationSwitchRecord]>
    #expect(throws: (any Error).self) { try decoder.decode(Setting.self, from: Data("{}".utf8)) }
    #expect(throws: (any Error).self) {
      try decoder.decode(
        Setting.self, from: Data(#"{"value":[{"type":"订阅","action":false}]}"#.utf8))
    }
    let unset = try decoder.decode(Setting.self, from: Data(#"{"value":null}"#.utf8))
    #expect(try NoticeSettings(switches: unset.value, time: nil).switches.count == 9)
    let raw = #"{"value":[{"type":"订阅","action":"user,admin","missing_user":"skip"}]}"#
    let items = try #require(decoder.decode(Setting.self, from: Data(raw.utf8)).value)
    let night = try NoticeSettings(
      switches: items, time: .init([.init(start: "20:00", end: "07:00")]))
    #expect(night.switches.first?.missingUser == "skip")
    #expect(throws: NoticeFailure.invalid) {
      try NoticeSettings(switches: items + items, time: nil)
    }
    #expect(throws: NoticeFailure.invalid) {
      try NoticeSettings(switches: items, time: .init([.init(start: "24:00")]))
    }
  }

  /// 按分钟执行的旧时间含秒数，保存其他窗口时保留原文。
  @Test func schedulesRoundTrip() throws {
    let raw = #"[{"start":"22:00","end":"07:00"},{"start":"12:00:01","end":"12:30:30"}]"#
    let schedule = try JSONDecoder().decode(NoticeSchedule.self, from: Data(raw.utf8))
    #expect(schedule.windows.count == 2)
    #expect(schedule.windows[1].end == "12:30:30")
    #expect(
      try JSONDecoder().decode(NoticeSchedule.self, from: JSONEncoder().encode(schedule))
        == schedule)
    #expect(
      try JSONDecoder().decode(NoticeSchedule.self, from: Data("[]".utf8)) == NoticeSchedule())
    #expect(throws: (any Error).self) {
      try JSONDecoder().decode(
        NoticeSchedule.self,
        from: Data(raw.replacingOccurrences(of: "12:30:30", with: "12:30:60").utf8))
    }
  }

  /// 从服务端格式恢复实例快照。
  private func snapshot(_ json: String) throws -> NoticeConfiguration {
    try JSONDecoder().decode(NoticeConfiguration.self, from: Data(json.utf8))
  }

  /// 四个场景均区分继承、显式清空与暂存的输入。
  @Test func independentDrafts() throws {
    let base = try snapshot(#"{"value":null,"revision":"r0"}"#)
    for scene in NoticeScene.allCases {
      var draft = NoticeDraft(["text": "内容", "title": ""])
      draft.custom.remove("text")
      let sent = try JSONEncoder().encode(base.updating(scene, draft: draft))
      let body = try JSONDecoder().decode(NoticeConfiguration.Templates.self, from: sent)
      #expect(body == [scene.rawValue: ["title": ""]])
      draft.custom.removeAll()
      #expect(try base.updating(scene, draft: draft) == [scene.rawValue: [:]])
      draft.custom.insert("text")
      #expect(draft.fields == ["text": "内容"])
    }
  }

  /// 丢失配置键、未知场景及显式 null 都不能形成可写快照。
  @Test func malformed() {
    for raw in [
      #"{"revision":"r0"}"#, #"{"value":{},"revision":" "}"#,
      #"{"value":{"other":{}},"revision":"a"}"#,
      #"{"value":{"downloadAdded":{"other":""}},"revision":"a"}"#,
      #"{"value":{"subscribeAdded":{"text":null}},"revision":"a"}"#,
    ] {
      #expect(throws: (any Error).self) { try snapshot(raw) }
    }
  }

  /// 回读时其他场景丢失、回执过期或写后修订变化都不能报成功。
  @Test func confirmCompleteSnapshot() throws {
    let base = try snapshot(#"{"value":{"downloadAdded":{"title":"原"}},"revision":"a"}"#)
    let sent = try base.updating(.subscribeAdded, draft: NoticeDraft(["text": ""]))
    let receipt = try JSONDecoder().decode(
      NoticeReceipt.self,
      from: Data(
        #"{"previous_revision":"a","revision":"b","changed":true,"values_redacted":false,"saved_value":{"downloadAdded":{"title":"原"},"subscribeAdded":{"text":""}}}"#
          .utf8))
    let good = try snapshot(
      #"{"value":{"downloadAdded":{"title":"原"},"subscribeAdded":{"text":""}},"revision":"b"}"#)
    try receipt.confirm(base: base, sent: sent, readback: good)
    let missing = try snapshot(#"{"value":{"subscribeAdded":{"text":""}},"revision":"b"}"#)
    for bad in [missing, base] {
      #expect(throws: NoticeFailure.self) {
        try receipt.confirm(base: base, sent: sent, readback: bad)
      }
    }
    #expect(throws: NoticeFailure.self) {
      try receipt.confirm(base: good, sent: sent, readback: good)
    }
  }
}
