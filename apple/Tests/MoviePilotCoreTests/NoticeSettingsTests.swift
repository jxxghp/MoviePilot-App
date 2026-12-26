import Foundation
import MoviePilotCore
import Testing

/// 验证全局通知配置的完整性和发送时段编解码。
struct NoticeSettingsTests {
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
}
