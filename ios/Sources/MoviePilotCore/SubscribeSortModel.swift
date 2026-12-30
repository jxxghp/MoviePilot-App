import Foundation

/// 订阅列表排序条件（对齐 Web `SubscribeListView` 规则并保留移动端常用选项）。
public enum SubscribeSortOption: String, CaseIterable, Identifiable, Sendable {
  /// 按用户拖拽配置的自定义顺序排序，未配置项按添加时间倒序补齐。
  case custom = "自定义排序"
  /// 按添加时间倒序（与 Web 默认一致，最新订阅排在最前）。
  case dateDesc = "添加时间"
  /// 按最后更新时间倒序。
  case lastUpdateDesc = "最后更新时间"
  /// 按缺失集数倒序（仅「全部 / 电视剧」展示与生效）。
  case lackEpisodeDesc = "缺失集数"
  /// 按完成进度倒序。
  case progressDesc = "完成进度"
  /// 按名称升序。
  case titleAsc = "名称排序"

  /// 使用固定中文标签作为标识。
  public var id: String { rawValue }

  /// 对应的服务端 `sort_by` 查询字段名。
  public var serverSortBy: String {
    switch self {
    case .custom: "custom"
    case .dateDesc: "date"
    case .lastUpdateDesc: "last_update"
    case .lackEpisodeDesc: "lack_episode"
    case .progressDesc: "progress"
    case .titleAsc: "name"
    }
  }

  /// 对应的服务端 `sort_order` 查询方向。
  public var serverSortOrder: String {
    switch self {
    case .custom, .titleAsc: "asc"
    case .dateDesc, .lastUpdateDesc, .lackEpisodeDesc, .progressDesc: "desc"
    }
  }
}

/// 翻页状态下合并订阅自定义顺序的工具，确保拖拽调整当前已加载页时保留未加载页的原顺序。
public enum SubscribeOrderMerger {
  /// 根据当前已加载条目的新顺序与既有完整顺序配置生成待提交的去重 ID 列表。
  public static func merge(loadedIDs: [Int], existingOrderIDs: [Int]) -> [Int] {
    var result: [Int] = []
    var seen = Set<Int>()
    for id in loadedIDs where seen.insert(id).inserted {
      result.append(id)
    }
    for id in existingOrderIDs where seen.insert(id).inserted {
      result.append(id)
    }
    return result
  }

  /// 根据媒体类型返回对应的用户配置键名；全部视图不对应单一配置键。
  public static func configKey(forMediaType type: String?) -> String? {
    switch type {
    case "电影": "SubscribeMovieOrder"
    case "电视剧": "SubscribeTvOrder"
    case "音乐": "SubscribeMusicOrder"
    default: nil
    }
  }
}

/// 跨端对齐的订阅时间解析与排序工具，与 UI 解耦以便单元测试。
public enum SubscribeSortModel {
  /// 后端常见无时区日期时间格式（按 UTC 解析以保证跨时区与无夏令时抖动的一致顺序）。
  private static let naiveDatePattern: NSRegularExpression? = try? NSRegularExpression(
    pattern: #"^(\d{4})[-/](\d{2})[-/](\d{2})(?:[ T](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?)?$"#
  )

  /// 根据当前分类筛选返回可选的排序项：非剧集/全部分类隐藏「缺失集数」。
  public static func availableOptions(allowsLackEpisode: Bool) -> [SubscribeSortOption] {
    if allowsLackEpisode {
      return SubscribeSortOption.allCases
    }
    return SubscribeSortOption.allCases.filter { $0 != .lackEpisodeDesc }
  }

  /// 归一化当前排序方式：电影或音乐分类下若选中「缺失集数」则回退为「添加时间」。
  public static func normalizeOption(
    _ option: SubscribeSortOption,
    allowsLackEpisode: Bool
  ) -> SubscribeSortOption {
    if !allowsLackEpisode && option == .lackEpisodeDesc {
      return .dateDesc
    }
    return option
  }

  /// 将订阅时间字符串解析为可比较的毫秒时间戳；空值或非法日期返回 `0`。
  ///
  /// 支持带时区的 ISO-8601（`Z` / `±HH:MM`）、无时区 ISO-8601、后端空格分隔日期时间、
  /// 斜杠日期以及纯日期 `yyyy-MM-dd`。
  public static func timestamp(from raw: String?) -> Int64 {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else {
      return 0
    }
    // 优先匹配无时区常见格式，避免系统本地时区与纯日期解析口径差异。
    if let parsed = parseNaiveDate(trimmed) {
      return parsed
    }
    // 含显式时区时交给 ISO8601DateFormatter 解析（兼容小数秒）。
    let normalizedISO = trimmed.replacingOccurrences(of: " ", with: "T")
    if let date = parseISO8601(normalizedISO) {
      return Int64((date.timeIntervalSince1970 * 1000.0).rounded())
    }
    return 0
  }

  /// 按添加时间倒序比较两条订阅（时间戳相同或缺失时按 `id` 倒序稳定兜底）。
  public static func isOrderedBeforeByDateDesc(
    lhsID: Int, lhsDate: String?,
    rhsID: Int, rhsDate: String?
  ) -> Bool {
    let lhsTime = timestamp(from: lhsDate)
    let rhsTime = timestamp(from: rhsDate)
    if lhsTime != rhsTime { return lhsTime > rhsTime }
    return lhsID > rhsID
  }

  /// 按指定条件比较两条订阅，用于 `sorted(by:)`（连接旧后端回退本地排序时使用）。
  public static func isOrderedBefore(
    mode: SubscribeSortOption,
    lhsID: Int, lhsTitle: String, lhsDate: String?, lhsLastUpdate: String?,
    lhsLackEpisode: Int?, lhsProgress: Double,
    rhsID: Int, rhsTitle: String, rhsDate: String?, rhsLastUpdate: String?,
    rhsLackEpisode: Int?, rhsProgress: Double,
    customOrderMap: [Int: Int] = [:]
  ) -> Bool {
    switch mode {
    case .custom:
      let lhsRank = customOrderMap[lhsID] ?? Int.max
      let rhsRank = customOrderMap[rhsID] ?? Int.max
      if lhsRank != rhsRank { return lhsRank < rhsRank }
      return isOrderedBeforeByDateDesc(
        lhsID: lhsID, lhsDate: lhsDate, rhsID: rhsID, rhsDate: rhsDate)
    case .dateDesc:
      return isOrderedBeforeByDateDesc(
        lhsID: lhsID, lhsDate: lhsDate, rhsID: rhsID, rhsDate: rhsDate)
    case .lastUpdateDesc:
      let lhsUpdate = timestamp(from: lhsLastUpdate)
      let rhsUpdate = timestamp(from: rhsLastUpdate)
      if lhsUpdate != rhsUpdate { return lhsUpdate > rhsUpdate }
      return isOrderedBeforeByDateDesc(
        lhsID: lhsID, lhsDate: lhsDate, rhsID: rhsID, rhsDate: rhsDate)
    case .lackEpisodeDesc:
      let lhsLack = max(0, lhsLackEpisode ?? 0)
      let rhsLack = max(0, rhsLackEpisode ?? 0)
      if lhsLack != rhsLack { return lhsLack > rhsLack }
      return isOrderedBeforeByDateDesc(
        lhsID: lhsID, lhsDate: lhsDate, rhsID: rhsID, rhsDate: rhsDate)
    case .progressDesc:
      if lhsProgress != rhsProgress { return lhsProgress > rhsProgress }
      return isOrderedBeforeByDateDesc(
        lhsID: lhsID, lhsDate: lhsDate, rhsID: rhsID, rhsDate: rhsDate)
    case .titleAsc:
      let order = lhsTitle.localizedStandardCompare(rhsTitle)
      if order != .orderedSame { return order == .orderedAscending }
      return lhsID > rhsID
    }
  }

  /// 严格校验年月日时分秒后按 UTC 计算毫秒时间戳。
  private static func parseNaiveDate(_ text: String) -> Int64? {
    guard let regex = naiveDatePattern else { return nil }
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    guard let match = regex.firstMatch(in: text, range: range),
      let year = intGroup(match, 1, in: text),
      let month = intGroup(match, 2, in: text),
      let day = intGroup(match, 3, in: text),
      (1...12).contains(month),
      (1...31).contains(day)
    else { return nil }

    let hour = intGroup(match, 4, in: text) ?? 0
    let minute = intGroup(match, 5, in: text) ?? 0
    let second = intGroup(match, 6, in: text) ?? 0
    guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else {
      return nil
    }

    var millis = 0
    if let fracRange = Range(match.range(at: 7), in: text) {
      let digits = String(text[fracRange].prefix(3)).padding(
        toLength: 3, withPad: "0", startingAt: 0)
      millis = Int(digits) ?? 0
    }

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    components.second = second
    components.nanosecond = millis * 1_000_000
    guard let date = calendar.date(from: components) else { return nil }
    // 防止 2 月 30 日等非法日期被 Calendar 静默进位。
    let resolved = calendar.dateComponents([.year, .month, .day], from: date)
    guard resolved.year == year, resolved.month == month, resolved.day == day else { return nil }
    return Int64((date.timeIntervalSince1970 * 1000.0).rounded())
  }

  /// 提取正则捕获组整数值。
  private static func intGroup(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> Int?
  {
    guard let range = Range(match.range(at: index), in: text) else { return nil }
    return Int(text[range])
  }

  /// 使用独立无状态实例解析带时区的 ISO-8601 字符串，满足 Swift 6 严格并发。
  private static func parseISO8601(_ text: String) -> Date? {
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: text) { return date }
    let standard = ISO8601DateFormatter()
    standard.formatOptions = [.withInternetDateTime]
    return standard.date(from: text)
  }
}
