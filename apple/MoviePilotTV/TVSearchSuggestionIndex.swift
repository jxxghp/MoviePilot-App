import Foundation

/// 分层本地搜索补全索引：
/// - 将已浏览过的片库作品、热门榜单、搜索历史按权重分层建索引；
/// - 采用 64 位字符位掩码预筛，实现遥控器单键输入的毫秒级零延迟联想补全。
@MainActor
final class TVSearchSuggestionIndex: ObservableObject {
  static let shared = TVSearchSuggestionIndex()

  /// 索引条目来源权重（数值越小排序越靠前）。
  enum Tier: Int, Comparable, Sendable {
    case personal = 0
    case library = 1
    case discovery = 2
    case related = 3

    static func < (lhs: Tier, rhs: Tier) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  /// 单条补全候选项。
  struct Suggestion: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let tier: Tier
    let isInLibrary: Bool
    let card: TVMediaCard?
  }

  private struct IndexedEntry {
    let key: String
    var title: String
    var normalized: String
    var bitmask: UInt64
    var subtitle: String?
    var tier: Tier
    var isInLibrary: Bool
    var card: TVMediaCard?
  }

  private var entriesByKey: [String: IndexedEntry] = [:]
  private let maxEntries = 600

  init() {}

  /// 录入一批媒体卡片到指定权重层级（片库 / 发现 / 关联推荐）。
  func ingest(cards: [TVMediaCard], tier: Tier) {
    for card in cards {
      let cleanTitle = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !cleanTitle.isEmpty else { continue }
      let norm = Self.normalize(cleanTitle)
      guard !norm.isEmpty else { continue }
      let key = "\(norm)|\(card.isInLibrary ? "L" : "D")"
      let sub = [card.year, card.itemType].compactMap { $0 }.filter { !$0.isEmpty }
        .joined(separator: " · ")
      if var existing = entriesByKey[key] {
        if tier < existing.tier { existing.tier = tier }
        if card.isInLibrary { existing.isInLibrary = true }
        if existing.card == nil || card.isInLibrary { existing.card = card }
        if existing.subtitle == nil && !sub.isEmpty { existing.subtitle = sub }
        entriesByKey[key] = existing
      } else {
        entriesByKey[key] = IndexedEntry(
          key: key,
          title: cleanTitle,
          normalized: norm,
          bitmask: Self.charBitmask(norm),
          subtitle: sub.isEmpty ? nil : sub,
          tier: tier,
          isInLibrary: card.isInLibrary,
          card: card
        )
      }
    }
    trimIfNeeded()
  }

  /// 录入用户搜索历史词条作为最高优先级个人建议。
  func ingestHistory(_ terms: [String]) {
    for term in terms {
      let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
      let norm = Self.normalize(clean)
      guard !norm.isEmpty else { continue }
      let key = "hist|\(norm)"
      entriesByKey[key] = IndexedEntry(
        key: key,
        title: clean,
        normalized: norm,
        bitmask: Self.charBitmask(norm),
        subtitle: "最近搜索",
        tier: .personal,
        isInLibrary: false,
        card: nil
      )
    }
    trimIfNeeded()
  }

  /// 切换账号时清空私有片库与历史条目。
  func clearAll() {
    entriesByKey.removeAll()
  }

  /// 返回与输入关键词匹配的联想词列表，按前缀命中、片库优先、层级权重排序。
  func suggestions(for rawQuery: String, limit: Int = 8) -> [Suggestion] {
    let norm = Self.normalize(rawQuery)
    guard !norm.isEmpty, limit > 0 else { return [] }
    let queryMask = Self.charBitmask(norm)
    var scored: [(score: Int, entry: IndexedEntry)] = []
    scored.reserveCapacity(32)

    for entry in entriesByKey.values {
      // 64 位位掩码快速剪枝：所有查询字符必须先在目标掩码中出现
      guard (entry.bitmask & queryMask) == queryMask else { continue }
      let matchRank: Int
      if entry.normalized == norm {
        matchRank = 0
      } else if entry.normalized.hasPrefix(norm) {
        matchRank = 1
      } else if entry.normalized.contains(norm) {
        matchRank = 2
      } else {
        continue
      }
      let score = matchRank * 100 + entry.tier.rawValue * 10 + (entry.isInLibrary ? 0 : 3)
      scored.append((score, entry))
    }

    scored.sort { lhs, rhs in
      if lhs.score != rhs.score { return lhs.score < rhs.score }
      if lhs.entry.title.count != rhs.entry.title.count {
        return lhs.entry.title.count < rhs.entry.title.count
      }
      return lhs.entry.title < rhs.entry.title
    }

    var seenTitles = Set<String>()
    var results: [Suggestion] = []
    for item in scored {
      let dedupeKey = item.entry.normalized
      guard seenTitles.insert(dedupeKey).inserted else { continue }
      results.append(
        Suggestion(
          id: item.entry.key,
          title: item.entry.title,
          subtitle: item.entry.subtitle,
          tier: item.entry.tier,
          isInLibrary: item.entry.isInLibrary,
          card: item.entry.card
        )
      )
      if results.count >= limit { break }
    }
    return results
  }

  /// 规范化文本：去除首尾空白、折叠大小写与全角差异。
  nonisolated static func normalize(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
      .folding(
        options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
  }

  /// 将字符串中的 Unicode 标量散列到 64 位位掩码中，用于 O(1) 字符集预筛。
  nonisolated static func charBitmask(_ normalized: String) -> UInt64 {
    var mask: UInt64 = 0
    for scalar in normalized.unicodeScalars {
      if scalar.properties.isWhitespace { continue }
      let bit = UInt64(scalar.value % 64)
      mask |= (1 << bit)
    }
    return mask
  }

  private func trimIfNeeded() {
    guard entriesByKey.count > maxEntries else { return }
    let removable = entriesByKey.values
      .filter { $0.tier != .personal }
      .sorted { $0.tier > $1.tier }
    let dropCount = entriesByKey.count - maxEntries
    for item in removable.prefix(dropCount) {
      entriesByKey.removeValue(forKey: item.key)
    }
  }
}
