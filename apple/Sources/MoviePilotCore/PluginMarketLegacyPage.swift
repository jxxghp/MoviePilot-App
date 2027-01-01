import Foundation

/// 旧版服务端插件市场查询条件，兼容 `/api/v1/plugin/market/page` 的全部筛选、排序与刷新参数。
public struct PluginMarketLegacyQuery: Equatable, Sendable {
  public let page: Int
  public let count: Int
  public let view: String
  public let keyword: String
  public let sortBy: String
  public let authors: Set<String>
  public let labels: Set<String>
  public let repos: Set<String>
  public let refresh: Bool
  public let force: Bool

  /// 从分页查询参数构造旧版市场本地筛选模型。
  public init(queryItems: [URLQueryItem], force: Bool = false) {
    var parsedPage = 1
    var parsedCount = 20
    var parsedView = "all"
    var parsedKeyword = ""
    var parsedSortBy = "default"
    var parsedAuthors: Set<String> = []
    var parsedLabels: Set<String> = []
    var parsedRepos: Set<String> = []
    var parsedRefresh = false
    var parsedForce = force

    for item in queryItems {
      let value = item.value ?? ""
      switch item.name {
      case "page":
        if let num = Int(value), num >= 1 { parsedPage = num }
      case "count":
        if let num = Int(value), num >= 1 { parsedCount = num }
      case "view":
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty { parsedView = cleaned }
      case "keyword":
        parsedKeyword = value.trimmingCharacters(in: .whitespacesAndNewlines)
      case "sort_by":
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty { parsedSortBy = cleaned }
      case "author":
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty { parsedAuthors.insert(cleaned) }
      case "label":
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty { parsedLabels.insert(cleaned) }
      case "repo":
        let normalized = PluginMarketFacetOptions.normalizedRepositoryKey(value)
        if !normalized.isEmpty { parsedRepos.insert(normalized) }
      case "refresh":
        parsedRefresh = parsedRefresh || value.caseInsensitiveCompare("true") == .orderedSame
      case "force":
        parsedForce = parsedForce || value.caseInsensitiveCompare("true") == .orderedSame
      default:
        break
      }
    }

    self.page = parsedPage
    self.count = parsedCount
    self.view = parsedView
    self.keyword = parsedKeyword
    self.sortBy = parsedSortBy
    self.authors = parsedAuthors
    self.labels = parsedLabels
    self.repos = parsedRepos
    self.refresh = parsedRefresh
    self.force = parsedForce
  }
}

/// 旧版市场清单的纯值条目，供平台无关的筛选、排序与首屏选项聚合使用。
public struct PluginMarketLegacyEntry: Equatable, Sendable {
  public let id: String
  public let name: String
  public let summary: String
  public let author: String
  public let labels: [String]
  public let repositoryURL: String?
  public let version: String
  public let installed: Bool
  public let hasUpdate: Bool
  public let installCount: Int
  public let addTime: Int
  public let averageRating: Double

  /// 创建纯值条目，保留全部用于过滤与排序的元数据字段。
  public init(
    id: String,
    name: String,
    summary: String = "",
    author: String = "",
    labels: [String] = [],
    repositoryURL: String? = nil,
    version: String = "",
    installed: Bool = false,
    hasUpdate: Bool = false,
    installCount: Int = 0,
    addTime: Int = 0,
    averageRating: Double = 0
  ) {
    self.id = id
    self.name = name
    self.summary = summary
    self.author = author
    self.labels = labels
    self.repositoryURL = repositoryURL
    self.version = version
    self.installed = installed
    self.hasUpdate = hasUpdate
    self.installCount = installCount
    self.addTime = addTime
    self.averageRating = averageRating
  }
}

/// 旧版市场本地组装的首屏索引与全量选项结果。
public struct PluginMarketLegacyPageResult: Equatable, Sendable {
  public let itemIndices: [Int]
  public let total: Int
  public let revision: String
  public let updateIndices: [Int]
  public let authors: [String]
  public let labels: [String]
  public let repos: [String]
}

/// 旧版服务端（缺少 `/api/v1/plugin/market/page`）的本地市场分页与回退判定器。
public enum PluginMarketLegacyPageBuilder {
  /// 仅在服务端明确缺少分页接口（404 / 405）时触发旧清单回退，避免掩盖鉴权或网络故障。
  public static func shouldFallback(statusCode: Int) -> Bool {
    statusCode == 404 || statusCode == 405
  }

  /// 对旧版完整市场清单执行与服务端等价的视图、关键词、三维筛选项过滤与排序。
  public static func build(
    query: PluginMarketLegacyQuery,
    entries: [PluginMarketLegacyEntry]
  ) -> PluginMarketLegacyPageResult {
    let keyword = query.keyword.lowercased()
    let facetItems = entries.map {
      PluginMarketFacetItem(
        id: $0.id, author: $0.author, labels: $0.labels, repositoryURL: $0.repositoryURL)
    }
    let options = PluginMarketFacetOptions.make(from: facetItems)
    let matchedFacets = PluginMarketFacetOptions.matchingIndices(
      in: facetItems,
      authors: query.authors,
      labels: query.labels,
      repositories: query.repos
    )

    var filteredIndices = entries.indices.filter { idx in
      guard matchedFacets.contains(idx) else { return false }
      let entry = entries[idx]
      switch query.view {
      case "updates":
        guard entry.hasUpdate else { return false }
      case "available":
        guard !entry.installed else { return false }
      default:
        break
      }
      guard !keyword.isEmpty else { return true }
      let expandedLabels = entry.labels.flatMap(PluginMarketFacetOptions.splitLabels)
      return entry.id.lowercased().contains(keyword)
        || entry.name.lowercased().contains(keyword)
        || entry.summary.lowercased().contains(keyword)
        || entry.author.lowercased().contains(keyword)
        || expandedLabels.contains { $0.lowercased().contains(keyword) }
    }

    switch query.sortBy {
    case "latest":
      filteredIndices.sort { lhsIdx, rhsIdx in
        let lhs = entries[lhsIdx]
        let rhs = entries[rhsIdx]
        let a = lhs.addTime > 0 ? lhs.addTime : Int.max
        let b = rhs.addTime > 0 ? rhs.addTime : Int.max
        if a != b { return a < b }
        let nameOrder = lhs.name.localizedStandardCompare(rhs.name)
        return nameOrder == .orderedSame ? lhsIdx < rhsIdx : nameOrder == .orderedAscending
      }
    case "count":
      filteredIndices.sort { lhsIdx, rhsIdx in
        let lhs = entries[lhsIdx]
        let rhs = entries[rhsIdx]
        if lhs.installCount != rhs.installCount { return lhs.installCount > rhs.installCount }
        return lhsIdx < rhsIdx
      }
    case "average_rating":
      filteredIndices.sort { lhsIdx, rhsIdx in
        let lhs = entries[lhsIdx]
        let rhs = entries[rhsIdx]
        if lhs.averageRating != rhs.averageRating { return lhs.averageRating > rhs.averageRating }
        return lhsIdx < rhsIdx
      }
    case "plugin_name":
      filteredIndices.sort { lhsIdx, rhsIdx in
        let nameOrder = entries[lhsIdx].name.localizedStandardCompare(entries[rhsIdx].name)
        return nameOrder == .orderedSame ? lhsIdx < rhsIdx : nameOrder == .orderedAscending
      }
    default:
      break
    }

    let updateIndices = entries.indices.filter { entries[$0].hasUpdate }
    let digest = stableRevision(for: entries)
    return PluginMarketLegacyPageResult(
      itemIndices: filteredIndices,
      total: filteredIndices.count,
      revision: "legacy:\(entries.count):\(digest)",
      updateIndices: updateIndices,
      authors: options.authors,
      labels: options.labels,
      repos: options.repositories
    )
  }

  /// 生成与进程无关的稳定 FNV-1a 64 位摘要，保证旧版清单变动时 revision 确定变化。
  private static func stableRevision(for entries: [PluginMarketLegacyEntry]) -> String {
    var hash: UInt64 = 14_695_981_039_346_656_037
    let prime: UInt64 = 1_099_511_628_211
    for entry in entries {
      let installedFlag = entry.installed ? 1 : 0
      let updateFlag = entry.hasUpdate ? 1 : 0
      let piece = "\(entry.id)@\(entry.version)@\(installedFlag)@\(updateFlag)|"
      for byte in piece.utf8 {
        hash ^= UInt64(byte)
        hash &*= prime
      }
    }
    return String(hash, radix: 16)
  }
}
