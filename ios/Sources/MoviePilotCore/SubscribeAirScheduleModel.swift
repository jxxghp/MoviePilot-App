import Foundation

/// 订阅卡片「上线时间条」所处的时间阶段。
public enum SubscribeAirPhase: String, Equatable, Sendable {
  /// 上线日期晚于今天。
  case upcoming
  /// 今天上线。
  case today
  /// 上线日期已过。
  case passed
  /// 已确定目标（电影或某一集），但元数据暂未给出上线日期。
  case pending
}

/// 订阅卡片「上线时间条」投影：电影展示上映日期，剧集展示第一集缺集的播出日期。
public struct SubscribeAirProjection: Equatable, Sendable {
  /// 时间阶段，决定视觉样式（强调 / 醒目 / 弱化 / 虚线待定）。
  public let phase: SubscribeAirPhase
  /// 目标集号；电影为 `nil`。
  public let episode: Int?
  /// 主文案（如 `"12月8日 周二 上映"`、`"E05 · 今天播出"`、`"E04 · 12月1日 已播出"`）。
  public let title: String
  /// 右侧相对时间（如 `"3天后"`、`"明天"`、`"4天前"`）；超出阈值或待定时为 `nil`。
  public let relativeText: String?
  /// 合并朗读文案。
  public let accessibilityText: String
}

/// 订阅上线时间计算：目标集定位、日期解析、阶段分类与中文文案生成，均与 UI 无关以便单测。
public enum SubscribeAirSchedule {
  /// 即将上线倒计时显示的最大天数。
  public static let maxCountdownDays = 99
  /// 已过日期显示「N天前」的最大天数。
  public static let maxElapsedDays = 30

  /// 计算剧集订阅范围内第一集「当前还没有」的集号（1-based）；全部已有或缺少总集数时返回 `nil`。
  ///
  /// 复用 ``SubscribeProgressProjection/episodeStates(totalEpisode:startEpisode:lackEpisode:completedEpisode:note:bestVersion:bestVersionFull:currentPriority:episodePriority:)``，
  /// 普通模式取首个未收齐的空槽，洗版模式取首个尚未获取任何版本的空槽。
  public static func targetEpisode(
    totalEpisode: Int?,
    startEpisode: Int? = nil,
    lackEpisode: Int? = nil,
    completedEpisode: Int? = nil,
    note: [Int]? = nil,
    bestVersion: Int? = nil,
    bestVersionFull: Int? = nil,
    currentPriority: Int? = nil,
    episodePriority: [String: Int]? = nil
  ) -> Int? {
    let states = SubscribeProgressProjection.episodeStates(
      totalEpisode: totalEpisode,
      startEpisode: startEpisode,
      lackEpisode: lackEpisode,
      completedEpisode: completedEpisode,
      note: note,
      bestVersion: bestVersion,
      bestVersionFull: bestVersionFull,
      currentPriority: currentPriority,
      episodePriority: episodePriority
    )
    let start = max(startEpisode ?? 1, 1)
    for (index, state) in states.enumerated() where index + 1 >= start && state == .empty {
      return index + 1
    }
    return nil
  }

  /// 解析后端 `yyyy-MM-dd`（可带时间后缀）日期为指定日历下当天零点；无法解析时返回 `nil`。
  public static func parseDay(_ raw: String?, calendar: Calendar) -> Date? {
    guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count >= 10 else {
      return nil
    }
    let parts = raw.prefix(10).split(separator: "-")
    guard parts.count == 3,
      parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
      let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
      year > 1800, (1...12).contains(month), (1...31).contains(day)
    else { return nil }
    guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
      calendar.component(.year, from: date) == year,
      calendar.component(.month, from: date) == month,
      calendar.component(.day, from: date) == day
    else { return nil }
    return date
  }

  /// 生成上线时间条投影。
  ///
  /// - Parameters:
  ///   - episode: 剧集目标集号；电影传 `nil`。
  ///   - dateString: 电影 `release_date` 或该集 `air_date`。
  ///   - now: 当前时刻，按 `calendar` 的本地日界比较。
  public static func project(
    episode: Int?,
    dateString: String?,
    now: Date = Date(),
    calendar: Calendar = .current
  ) -> SubscribeAirProjection {
    let isMovie = episode == nil
    let prefix = episode.map { "\(episodeCode($0)) · " } ?? ""
    let spokenPrefix = episode.map { "第\($0)集，" } ?? ""
    guard let day = parseDay(dateString, calendar: calendar) else {
      let title = prefix + (isMovie ? "上映时间待定" : "播出时间待定")
      return SubscribeAirProjection(
        phase: .pending, episode: episode, title: title, relativeText: nil,
        accessibilityText: spokenPrefix + (isMovie ? "上映时间待定" : "播出时间待定"))
    }
    let today = calendar.startOfDay(for: now)
    let delta = calendar.dateComponents([.day], from: today, to: day).day ?? 0
    let dateText = formatDay(day, now: now, calendar: calendar)

    if delta == 0 {
      let verb = isMovie ? "今天上映" : "今天播出"
      return SubscribeAirProjection(
        phase: .today, episode: episode, title: prefix + verb, relativeText: nil,
        accessibilityText: spokenPrefix + verb)
    }
    if delta > 0 {
      let verb = isMovie ? "上映" : "播出"
      let relative: String? =
        delta == 1 ? "明天" : (delta <= maxCountdownDays ? "\(delta)天后" : nil)
      let title = "\(prefix)\(dateText) \(verb)"
      return SubscribeAirProjection(
        phase: .upcoming, episode: episode, title: title, relativeText: relative,
        accessibilityText: spokenPrefix + "\(dateText)\(verb)" + (relative.map { "，\($0)" } ?? ""))
    }
    let elapsed = -delta
    let relative: String? =
      elapsed == 1 ? "昨天" : (elapsed <= maxElapsedDays ? "\(elapsed)天前" : nil)
    let title = isMovie ? "已上映 · \(dateText)" : "\(prefix)\(dateText) 已播出"
    let spoken = isMovie ? "已上映，\(dateText)" : "\(spokenPrefix)\(dateText)已播出"
    return SubscribeAirProjection(
      phase: .passed, episode: episode, title: title, relativeText: relative,
      accessibilityText: spoken + (relative.map { "，\($0)" } ?? ""))
  }

  /// 同年格式化为 `M月d日 周X`，跨年为 `yyyy年M月d日`。
  public static func formatDay(_ day: Date, now: Date, calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
    let currentYear = calendar.component(.year, from: now)
    let year = parts.year ?? currentYear
    let month = parts.month ?? 1
    let dayOfMonth = parts.day ?? 1
    if year != currentYear {
      return "\(year)年\(month)月\(dayOfMonth)日"
    }
    return "\(month)月\(dayOfMonth)日 \(weekdayText(parts.weekday ?? 1))"
  }

  /// 集号短码（`E05` / `E108`）。
  public static func episodeCode(_ episode: Int) -> String {
    episode < 100 ? String(format: "E%02d", episode) : "E\(episode)"
  }

  /// 公历星期序号（1 = 周日）转中文。
  private static func weekdayText(_ weekday: Int) -> String {
    ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][max(0, min(6, weekday - 1))]
  }
}
