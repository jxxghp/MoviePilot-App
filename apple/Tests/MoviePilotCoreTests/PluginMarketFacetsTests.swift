import MoviePilotCore
import Testing

struct PluginMarketFacetsTests {
  @Test func authorsSplitOnlyOnCommasAndKeepInternalSpaces() {
    #expect(PluginMarketFacetOptions.splitAuthors(" Alice Smith,张 三，Alice Smith,, Bob ") == [
      "Alice Smith", "张 三", "Bob",
    ])
  }

  @Test func labelsSplitOnCommasAndWhitespaceAndDeduplicate() {
    #expect(PluginMarketFacetOptions.splitLabels("电影, 动画，4K 电影") == ["电影", "动画", "4K"])
  }

  @Test func optionsComeFromWholeSnapshotAndRepositoriesKeepDistinctRawValues() {
    let items = [
      PluginMarketFacetItem(
        id: "a", author: "Alice, Bob", labels: ["电影, HDR"],
        repositoryURL: " https://github.com/owner/repo/tree/main "),
      PluginMarketFacetItem(
        id: "b", author: "Alice", labels: ["动漫"],
        repositoryURL: "https://github.com/owner/repo/tree/stable"),
    ]

    let options = PluginMarketFacetOptions.make(from: items)
    #expect(options.authors == ["Alice", "Bob"])
    #expect(Set(options.labels) == ["电影", "HDR", "动漫"])
    #expect(options.repositories == [
      "https://github.com/owner/repo/tree/main",
      "https://github.com/owner/repo/tree/stable",
    ])
    #expect(
      PluginMarketFacetOptions.repositoryTitle(for: options.repositories[0])
        == "https://github.com/owner/repo/tree/main")
  }

  @Test func matchingUsesOrWithinFacetAndAndAcrossFacets() {
    let items = [
      PluginMarketFacetItem(
        id: "one", author: "Alice, Bob", labels: ["电影, HDR"],
        repositoryURL: "https://example.com/one"),
      PluginMarketFacetItem(
        id: "two", author: "Carol", labels: ["动画"],
        repositoryURL: "https://example.com/two"),
      PluginMarketFacetItem(
        id: "three", author: "Bob", labels: ["动画"],
        repositoryURL: "https://example.com/three"),
    ]

    let matching = PluginMarketFacetOptions.matchingIDs(
      in: items, authors: ["Alice", "Carol"], labels: ["电影", "动画"],
      repositories: ["https://example.com/two", "https://example.com/three"])
    #expect(matching == ["two"])
    #expect(
      PluginMarketFacetOptions.matchingIDs(
        in: items, authors: ["Alice", "Carol"], labels: [], repositories: [])
        == ["one", "two"])
  }

  @Test func duplicateIDsRemainSeparatedBySnapshotRecordIndex() {
    let items = [
      PluginMarketFacetItem(
        id: "same", author: "Alice", labels: ["电影"], repositoryURL: "https://example.com/one"),
      PluginMarketFacetItem(
        id: "same", author: "Bob", labels: ["音乐"], repositoryURL: "https://example.com/two"),
    ]

    #expect(
      PluginMarketFacetOptions.matchingIndices(
        in: items, authors: [], labels: [], repositories: ["https://example.com/two"])
        == [1])
  }
  @Test func refreshedOptionsPruneInvalidSelectionsAndKeepValidOnes() {
    let options = PluginMarketFacetOptions.make(from: [
      PluginMarketFacetItem(
        id: "current", author: "Alice", labels: ["电影"], repositoryURL: "https://example.com/current"),
    ])
    let retained = options.retainingSelections(
      authors: ["Alice", "Gone"], labels: ["电影", "Old"],
      repositories: ["https://example.com/current", "https://example.com/old"])
    #expect(retained.authors == ["Alice"])
    #expect(retained.labels == ["电影"])
    #expect(retained.repositories == ["https://example.com/current"])
  }
}
