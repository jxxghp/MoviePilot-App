import Foundation

/// 最新入库与媒体库海报的观看状态；仅使用媒体服务器返回的当前用户、当前条目数据。
public struct MediaServerWatchState: Hashable, Sendable {
  public let itemType: String?
  public let played: Bool?
  public let unplayedCount: Int?

  /// 缺失与非法集数保持未知，不从入库标记、总集数或播放百分比推算。
  public init(itemType: String?, played: Bool?, unplayedCount: Int?) {
    self.itemType = itemType
    self.played = played
    self.unplayedCount = unplayedCount.flatMap { $0 >= 0 ? $0 : nil }
  }

  /// 只对整部剧或季显示已有未看集数，电影和单集不使用数字角标。
  public var unplayedEpisodeCount: Int? {
    guard ["series", "season"].contains(itemType?.lowercased() ?? "") else { return nil }
    return unplayedCount
  }

  /// 未看数字优先；只有明确看完且没有相反计数时才显示勾选。
  public var showsWatchedBadge: Bool {
    played == true && (unplayedEpisodeCount ?? 0) == 0
  }

  /// 无障碍阅读保留未知状态，不把入库与看完混用。
  public var accessibilityLabel: String? {
    accessibilityLabel(language: .simplifiedChinese)
  }

  /// 随显式选择的界面语言阅读同样的观看状态。
  public func accessibilityLabel(language: AppLanguage) -> String? {
    if let count = unplayedEpisodeCount, count > 0 {
      return String(format: L10n.text("还有 %d 集未看", language: language), count)
    }
    return showsWatchedBadge ? L10n.text("已看完", language: language) : nil
  }
}
