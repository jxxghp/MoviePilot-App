import Foundation

/// 完整入库必须以服务端当前缺失清单为准，不能从历史记录或本地分集数推算。
public enum MediaSubscriptionCoverage {
  /// 空清单表示完整；指定季出现在缺失清单中则保留普通订阅，格式或业务失败保持未知。
  public static func isComplete(response: Data, season: Int?) -> Bool? {
    guard let parsed = try? JSONSerialization.jsonObject(with: response) else { return nil }
    let root = parsed as? [String: Any]
    if let success = root?["success"] as? Bool, !success { return nil }
    guard let rows = (root?["data"] ?? parsed) as? [[String: Any]] else { return nil }
    guard let season else { return rows.isEmpty }
    return !rows.contains { row in
      guard let missingSeason = row["season"] as? Int else { return true }
      return missingSeason == season
    }
  }
}
