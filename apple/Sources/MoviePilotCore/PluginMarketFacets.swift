import Foundation

/// 一个插件在市场快照中的筛选字段；作者与仓库保留服务器原始值。
public struct PluginMarketFacetItem: Equatable, Sendable {
  public let id: String
  public let author: String
  public let labels: [String]
  public let repositoryURL: String?

  /// 创建纯值筛选记录，供原生页面与 SwiftPM 测试共用。
  public init(id: String, author: String, labels: [String], repositoryURL: String?) {
    self.id = id
    self.author = author
    self.labels = labels
    self.repositoryURL = repositoryURL
  }
}

/// 从完整市场快照生成的可选筛选值。
public struct PluginMarketFacetOptions: Equatable, Sendable {
  public let authors: [String]
  public let labels: [String]
  public let repositories: [String]

  /// 保留服务端提供的仓库标识，避免分页后仅显示当前页的筛选选项。
  public init(authors: [String], labels: [String], repositories: [String]) {
    self.authors = authors
    self.labels = labels
    self.repositories = repositories
  }

  /// 根据快照提取并稳定排序作者、标签与原始仓库地址。
  public static func make(from items: [PluginMarketFacetItem]) -> Self {
    let authors = Set(items.flatMap { splitAuthors($0.author) })
    let labels = Set(items.flatMap(\.labels).flatMap(Self.splitLabels).filter { !$0.isEmpty })
    let repositories = Set(
      items.compactMap { item -> String? in
        guard let value = item.repositoryURL else { return nil }
        let normalized = normalizedRepositoryKey(value)
        return normalized.isEmpty ? nil : normalized
      })
    return Self(
      authors: authors.sorted(by: facetValuePrecedes),
      labels: labels.sorted(by: facetValuePrecedes),
      repositories: repositories.sorted(by: repositoryPrecedes))
  }

  /// 过滤时同维度使用 OR，不同维度使用 AND；返回快照中的逐条索引，避免同 ID 记录互相串扰。
  public static func matchingIndices(
    in items: [PluginMarketFacetItem],
    authors selectedAuthors: Set<String>,
    labels selectedLabels: Set<String>,
    repositories selectedRepositories: Set<String>
  ) -> Set<Int> {
    Set(
      items.enumerated().compactMap { index, item in
        let itemAuthors = Set(splitAuthors(item.author))
        let itemLabels = Set(item.labels.flatMap(Self.splitLabels).filter { !$0.isEmpty })
        let authorMatches =
          selectedAuthors.isEmpty || !selectedAuthors.isDisjoint(with: itemAuthors)
        let labelMatches = selectedLabels.isEmpty || !selectedLabels.isDisjoint(with: itemLabels)
        let repositoryKey = item.repositoryURL.map(normalizedRepositoryKey)
        let repositoryMatches =
          selectedRepositories.isEmpty
          || repositoryKey.map(selectedRepositories.contains) == true
        return authorMatches && labelMatches && repositoryMatches ? index : nil
      })
  }

  /// 兼容调用方按插件 ID 获取匹配结果；页面筛选应优先使用 `matchingIndices`。
  public static func matchingIDs(
    in items: [PluginMarketFacetItem],
    authors selectedAuthors: Set<String>,
    labels selectedLabels: Set<String>,
    repositories selectedRepositories: Set<String>
  ) -> Set<String> {
    let indices = matchingIndices(
      in: items, authors: selectedAuthors, labels: selectedLabels,
      repositories: selectedRepositories)
    return Set(indices.map { items[$0].id })
  }

  /// 刷新后只保留仍在新快照中的选择。
  public func retainingSelections(
    authors selectedAuthors: Set<String>,
    labels selectedLabels: Set<String>,
    repositories selectedRepositories: Set<String>
  ) -> (authors: Set<String>, labels: Set<String>, repositories: Set<String>) {
    (
      selectedAuthors.intersection(Set(authors)),
      selectedLabels.intersection(Set(labels)),
      selectedRepositories.intersection(Set(repositories))
    )
  }

  /// 将仓库地址显示为来源域名与完整路径，保留分支及查询信息以区分来源。
  public static func repositoryTitle(for rawValue: String) -> String {
    let value = cleanFacetValue(rawValue)
    if value == "local://" { return "本地插件" }
    if value.lowercased().hasPrefix("github:") {
      return String(value.dropFirst("github:".count))
    }
    guard let url = URL(string: value), let host = url.host else { return value }
    let authority = url.port.map { "\(host):\($0)" } ?? host
    var title = "\(url.scheme ?? "repo")://\(authority)\(url.path)"
    if let query = url.query, !query.isEmpty { title += "?\(query)" }
    if let fragment = url.fragment, !fragment.isEmpty { title += "#\(fragment)" }
    return title
  }

  /// 仅按英文或中文逗号拆分多人署名，保留作者名内部空格并去重。
  public static func splitAuthors(_ rawValue: String) -> [String] {
    uniqueValues(rawValue.split(whereSeparator: { $0 == "," || $0 == "，" }).map(String.init))
  }

  /// 标签按逗号、中文逗号及空白拆分并去重。
  public static func splitLabels(_ rawValue: String) -> [String] {
    uniqueValues(
      rawValue.split(whereSeparator: { $0 == "," || $0 == "，" || $0.isWhitespace }).map(String.init)
    )
  }

  private static func uniqueValues(_ values: [String]) -> [String] {
    var seen = Set<String>()
    return values.compactMap { value in
      let cleaned = cleanFacetValue(value)
      guard !cleaned.isEmpty, seen.insert(cleaned).inserted else { return nil }
      return cleaned
    }
  }

  /// 规范化仓库标识：本地仓库统一归并至 `local://`，其余仓库去除多余尾斜杠。
  public static func normalizedRepositoryKey(_ value: String) -> String {
    var normalized = cleanFacetValue(value)
    if normalized.lowercased().hasPrefix("local://") {
      return "local://"
    }
    while normalized.count > 1 && normalized.hasSuffix("/") {
      normalized.removeLast()
    }
    return normalized
  }

  private static func cleanFacetValue(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func repositoryPrecedes(_ lhs: String, _ rhs: String) -> Bool {
    if lhs == "local://" && rhs != "local://" { return true }
    if lhs != "local://" && rhs == "local://" { return false }
    return facetValuePrecedes(lhs, rhs)
  }

  private static func facetValuePrecedes(_ lhs: String, _ rhs: String) -> Bool {
    let order = lhs.localizedStandardCompare(rhs)
    return order == .orderedSame ? lhs < rhs : order == .orderedAscending
  }
}
