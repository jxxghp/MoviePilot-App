import Foundation

/// 分卷作品中使用独立条目和媒体源播放的一段；数组顺序由后端决定。
public struct MediaServerPartDTO: Decodable, Hashable, Sendable, Identifiable {
  public let itemId: String
  public let index: Int
  public let name: String?
  public let durationMs: Int?
  public let path: String?
  public let mediaSourceId: String?
  public var id: String { itemId }

  private enum CodingKeys: String, CodingKey {
    case itemId = "item_id"
    case index, name, path
    case durationMs = "duration_ms"
    case mediaSourceId = "media_source_id"
  }
}

/// 分卷发现规则；版本条目标识只适用于以独立条目保存版本的服务器。
public enum MediaServerMultipart {
  /// 选择另一版本时重新读取该版本详情，避免把主版本的分卷接到所选版本之后。
  public static func detailItemID(itemID: String, sourceID: String?, serverType: String?) -> String
  {
    let source = sourceID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return ["emby", "jellyfin"].contains(serverType?.lowercased() ?? "") && !source.isEmpty
      ? source : itemID
  }

  /// 仅完整且无重复条目的多段队列启用选段；旧后端和不可用分卷保持单文件行为。
  public static func playableParts(_ parts: [MediaServerPartDTO]) -> [MediaServerPartDTO] {
    guard parts.count > 1, parts.allSatisfy({ !$0.itemId.isEmpty }),
      Set(parts.map(\.itemId)).count == parts.count
    else { return [] }
    return parts
  }
}

/// 把同一作品的分段时间转换成展示时间；解码、续播与服务端上报始终使用段内时间。
public struct MultipartPlaybackTimeline: Sendable {
  public let durations: [Int]
  public let index: Int
  public var offsetMs: Int { durations.prefix(index).reduce(0, +) }
  public var durationMs: Int { durations.reduce(0, +) }

  /// 只有各段时长均已知时才展示完整时间轴，避免用缺失时长误导用户。
  public init?(durations: [Int?], index: Int, currentDurationMs: Int) {
    guard durations.count > 1, durations.indices.contains(index) else { return nil }
    var resolved = durations.map { $0 ?? 0 }
    if currentDurationMs > 0 { resolved[index] = currentDurationMs }
    guard resolved.allSatisfy({ $0 > 0 }) else { return nil }
    self.durations = resolved
    self.index = index
  }

  /// 将累计拖动位置映射到目标分段及其段内时间，边界归下一段。
  public func target(at positionMs: Int) -> (index: Int, positionMs: Int) {
    var remaining = max(0, min(positionMs, durationMs))
    for (index, duration) in durations.enumerated() {
      if remaining < duration || index == durations.count - 1 { return (index, remaining) }
      remaining -= duration
    }
    return (0, 0)
  }
}
