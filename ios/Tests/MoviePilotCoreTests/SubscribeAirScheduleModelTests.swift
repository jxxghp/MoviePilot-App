import Foundation
import Testing

@testable import MoviePilotCore

@Suite("SubscribeAirSchedule 订阅上线时间条测试")
/// 固定本地日历验收四种时间阶段及普通、洗版缺集定位。
struct SubscribeAirScheduleModelTests {
  /// 固定东八区公历，避免测试机时区影响日界判断。
  private static var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar
  }

  /// 2026-12-05 08:00（周六）东八区。
  private static var now: Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 8))!
  }

  /// 固定日期生成投影，避免测试随时间变化。
  private func project(_ episode: Int?, _ date: String?) -> SubscribeAirProjection {
    SubscribeAirSchedule.project(
      episode: episode, dateString: date, now: Self.now, calendar: Self.calendar)
  }

  @Test("电影即将上映显示星期与倒计时")
  /// 未来电影上映日期与剩余天数。
  func movieUpcoming() {
    let p = project(nil, "2026-12-08")
    #expect(p.phase == .upcoming)
    #expect(p.title == "12月8日 周二 上映")
    #expect(p.relativeText == "3天后")
  }

  @Test("明天与超过倒计时阈值的远期日期")
  /// 明天使用相对词，跨年显示年份且隐藏超远倒计时。
  func upcomingThresholds() {
    #expect(project(nil, "2026-12-06").relativeText == "明天")
    let far = project(nil, "2027-06-01")
    #expect(far.phase == .upcoming)
    #expect(far.title == "2027年6月1日 上映")
    #expect(far.relativeText == nil)
  }

  @Test("今天上线使用醒目阶段且兼容带时间的日期字符串")
  /// 日期字符串的时间后缀不改变本地日历当天分类。
  func today() {
    let p = project(5, "2026-12-05 20:00:00")
    #expect(p.phase == .today)
    #expect(p.title == "E05 · 今天播出")
    #expect(project(nil, "2026-12-05").title == "今天上映")
  }

  @Test("已过日期弱化并在 30 天内显示相对时间")
  /// 已过日期使用完成文案和有限的相对时间。
  func passed() {
    let movie = project(nil, "2026-12-01")
    #expect(movie.phase == .passed)
    #expect(movie.title == "已上映 · 12月1日 周二")
    #expect(movie.relativeText == "4天前")
    #expect(project(4, "2026-12-04").relativeText == "昨天")
    let old = project(4, "2025-03-02")
    #expect(old.title == "E04 · 2025年3月2日 已播出")
    #expect(old.relativeText == nil)
  }

  @Test("缺少日期时进入待定阶段")
  /// 无日期保留媒体目标及三位集号。
  func pending() {
    #expect(project(nil, nil).title == "上映时间待定")
    let p = project(108, "")
    #expect(p.phase == .pending)
    #expect(p.title == "E108 · 播出时间待定")
  }

  @Test("普通模式精确 note 定位第一处跳集缺口")
  /// 精确已收集合可定位中间缺口。
  func ordinaryGap() {
    let ep = SubscribeAirSchedule.targetEpisode(
      totalEpisode: 12, lackEpisode: 2, completedEpisode: 10,
      note: [1, 2, 3, 5, 6, 7, 8, 9, 10, 11])
    #expect(ep == 4)
  }

  @Test("note 不精确时按顺序假设已有前 N 集")
  /// 后端缺少逐集事实时使用进度统计补足。
  func ordinarySequential() {
    let ep = SubscribeAirSchedule.targetEpisode(
      totalEpisode: 10, lackEpisode: 4, completedEpisode: 6, note: [])
    #expect(ep == 7)
  }

  @Test("起始集之前的集不作为目标")
  /// 首个目标不能落在订阅起始集之前。
  func respectsStartEpisode() {
    let ep = SubscribeAirSchedule.targetEpisode(
      totalEpisode: 12, startEpisode: 5, lackEpisode: 8, completedEpisode: 4, note: [])
    #expect(ep == 5)
  }

  @Test("洗版模式取首个尚未获取的集，全部已获取时不显示")
  /// 已有初版也属于已获取，洗版目标只选择空槽。
  func bestVersion() {
    let ep = SubscribeAirSchedule.targetEpisode(
      totalEpisode: 8, lackEpisode: 3, completedEpisode: 2, note: [], bestVersion: 1)
    #expect(ep == 6)
    let none = SubscribeAirSchedule.targetEpisode(
      totalEpisode: 8, lackEpisode: 0, completedEpisode: 2, note: [], bestVersion: 1)
    #expect(none == nil)
  }

  @Test("全部已有或缺少总集数时不显示")
  /// 没有缺集时不产生排期请求。
  func noTarget() {
    #expect(
      SubscribeAirSchedule.targetEpisode(totalEpisode: 6, lackEpisode: 0, completedEpisode: 6)
        == nil)
    #expect(SubscribeAirSchedule.targetEpisode(totalEpisode: 0) == nil)
    #expect(SubscribeAirSchedule.targetEpisode(totalEpisode: nil) == nil)
  }

  /// 验证倒计时边界、非法日历日期以及带时间后缀的日期。
  @Test("日期严格解析与倒计时阈值")
  func dateBoundaries() {
    let calendar = Self.calendar
    for (offset, expected) in [(99, "99天后"), (100, nil), (-30, "30天前"), (-31, nil)] {
      let day = calendar.date(byAdding: .day, value: offset, to: Self.now)!
      let projection = SubscribeAirSchedule.project(
        episode: nil, dateString: ISO8601DateFormatter().string(from: day), now: Self.now,
        calendar: calendar)
      #expect(projection.relativeText == expected)
    }
    #expect(project(nil, "2026-02-29").phase == .pending)
    #expect(project(nil, "2026-04-31").phase == .pending)
    #expect(project(5, "2026-12-08T00:00:00Z").title == "E05 · 12月8日 周二 播出")
  }

  /// 普通及洗版模式优先保留有效非连续事实，忽略重复与越界集号。
  @Test("稀疏逐集事实与超出起订范围")
  func sparseFacts() {
    #expect(
      SubscribeAirSchedule.targetEpisode(totalEpisode: 10, completedEpisode: 3, note: [7]) == 3)
    #expect(
      SubscribeAirSchedule.targetEpisode(
        totalEpisode: 10, completedEpisode: 3, note: [0, 7, 7, 99]) == 3)
    #expect(
      SubscribeAirSchedule.targetEpisode(
        totalEpisode: 8, lackEpisode: 4, completedEpisode: 2, note: [6, 7], bestVersion: 1,
        episodePriority: ["1": 100, "4": 100, "6": 50]) == 2)
    #expect(
      SubscribeAirSchedule.targetEpisode(totalEpisode: 8, startEpisode: 9, lackEpisode: 8) == nil)
  }
}
