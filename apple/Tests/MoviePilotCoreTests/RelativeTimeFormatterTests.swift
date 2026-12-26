import Foundation
import MoviePilotCore
import Testing

/// 整理历史相对时间覆盖旧版简体表现与当前实例的其他语言。
struct RelativeTimeFormatterTests {
  /// 保留原有时间分段和未来时间的「刚刚」回退。
  @Test func formatsSecondsMinutesHoursDaysMonthsAndYearsAgo() throws {
    let tz = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let now = try #require(RelativeTimeFormatter.parse("2026-11-22 12:00:00", timeZone: tz))

    #expect(RelativeTimeFormatter.format("2026-11-22 12:00:00", now: now, timeZone: tz) == "刚刚")
    #expect(RelativeTimeFormatter.format("2026-11-22 12:01:00", now: now, timeZone: tz) == "刚刚")
    #expect(RelativeTimeFormatter.format("2026-11-22 11:59:25", now: now, timeZone: tz) == "35秒前")
    #expect(RelativeTimeFormatter.format("2026-11-22 11:48:00", now: now, timeZone: tz) == "12分钟前")
    #expect(RelativeTimeFormatter.format("2026-11-22 09:00:00", now: now, timeZone: tz) == "3小时前")
    #expect(RelativeTimeFormatter.format("2026-11-17 12:00:00", now: now, timeZone: tz) == "5天前")
    #expect(RelativeTimeFormatter.format("2026-10-24 12:00:00", now: now, timeZone: tz) == "29天前")
    #expect(RelativeTimeFormatter.format("2026-10-23 12:00:00", now: now, timeZone: tz) == "1个月前")
    #expect(RelativeTimeFormatter.format("2026-09-20 12:00:00", now: now, timeZone: tz) == "2个月前")
    #expect(RelativeTimeFormatter.format("2025-12-01 12:00:00", now: now, timeZone: tz) == "11个月前")
    #expect(RelativeTimeFormatter.format("2025-11-22 12:00:00", now: now, timeZone: tz) == "1年前")
    #expect(RelativeTimeFormatter.format("2024-05-01 12:00:00", now: now, timeZone: tz) == "2年前")
  }

  /// 解析 ISO 格式和旧记录原始时间文本。
  @Test func parsesISO8601AndFallsBackGracefullyOnUnparseableText() throws {
    let tz = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let now = try #require(RelativeTimeFormatter.parse("2026-11-22 12:00:00", timeZone: tz))

    #expect(
      RelativeTimeFormatter.format("2026-11-22T11:55:00+08:00", now: now, timeZone: tz) == "5分钟前")
    #expect(
      RelativeTimeFormatter.format("2026-11-22 11:54:59.123456", now: now, timeZone: tz) == "5分钟前")
    #expect(RelativeTimeFormatter.format("未知时间", now: now, timeZone: tz) == "未知时间")
    #expect(RelativeTimeFormatter.format("   ", now: now, timeZone: tz) == nil)
  }

  /// 同一时间戳按实例语言呈现，无法解析的服务端值保持原样。
  @Test func formatsRelativeTimeForInstanceLanguage() throws {
    let now = try #require(RelativeTimeFormatter.parse("2026-11-22T12:00:00+08:00"))
    let timestamp = "2026-11-22T11:55:00+08:00"
    #expect(
      RelativeTimeFormatter.format(timestamp, now: now, language: .english) == "5 minutes ago")
    #expect(
      RelativeTimeFormatter.format(timestamp, now: now, language: .traditionalChinese)?
        .contains("分鐘前") == true)
    #expect(
      RelativeTimeFormatter.format("2026-11-22T12:01:00+08:00", now: now, language: .english)
        == "Just now")
    #expect(
      RelativeTimeFormatter.format("legacy value", now: now, language: .english) == "legacy value")
  }
}
