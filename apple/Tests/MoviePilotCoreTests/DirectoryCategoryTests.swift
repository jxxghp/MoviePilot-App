import Foundation
import MoviePilotCore
import Testing

/// 目录分类不允许跨媒体类型推断，也不能覆盖扩展字段。
struct DirectoryCategoryTests {
  /// 绑定精确稳定 ID，只有唯一的旧路径可以自动迁移。
  @Test func matchStableCategory() throws {
    let row = #"{"id":"Movie.A","media_type":"电影","path":["华语","院线"],"enabled":true,"name":"院线"}"#
    /// 用实际响应结构测试重复、禁用和同路径数据。
    func catalog(_ rows: String) throws -> DirectoryCatalog {
      try JSONDecoder().decode(
        DirectoryCatalog.self, from: Data(#"{"schema_version":2,"categories":[\#(rows)]}"#.utf8))
    }
    let one = try catalog(row)
    #expect(one.resolve(type: "电影", id: "", path: "华语/院线")?.id == "Movie.A")
    #expect(one.resolve(type: "电影", id: "", path: "院线") == nil)
    #expect(one.resolve(type: "电影", id: "movie.a", path: "华语/院线") == nil)
    #expect(one.resolve(type: "电视剧", id: "Movie.A", path: "") == nil)
    #expect(throws: DirectoryCatalogError.invalid) { try catalog(row + "," + row) }
    let two = try catalog(row + "," + row.replacingOccurrences(of: "Movie.A", with: "Movie.B"))
    #expect(two.resolve(type: "电影", id: "", path: "华语/院线") == nil)
    let disabled = try catalog(row.replacingOccurrences(of: "true", with: "false"))
    #expect(disabled.resolve(type: "电影", id: "Movie.A", path: "") == nil)
  }

  /// 删除旧分类仅移除已编辑键，嵌套扩展和 64 位整数在序列化后保持不变。
  @Test func preserveExtensionsAndCheckReadback() throws {
    let row = try JSONDecoder().decode(
      DirectoryRow.self,
      from: Data(
        #"{"media_category_id":"id","media_category":"院线","extra":{"size":9007199254740993}}"#.utf8)
    )
    let cleared = DirectoryWrite.replacing(
      row, known: ["media_category_id", "media_category"], with: [:])
    #expect(
      String(decoding: try JSONEncoder().encode(cleared), as: UTF8.self).contains(
        "9007199254740993"))
    #expect(!DirectoryWrite.confirmed([cleared], by: [row]))
    var normalized = cleared
    normalized["media_category_id"] = .null
    #expect(DirectoryWrite.confirmed([cleared], by: [normalized]))
    var updated = row
    updated["media_category"] = .text("电影/院线")
    #expect(DirectoryWrite.confirmed([row], by: [updated]))
    updated["media_category_id"] = .text("other")
    #expect(!DirectoryWrite.confirmed([row], by: [updated]))
  }

  /// 两端都支持硬链接时仍须按实例 ID 区分，不得借品牌名跨账号链接。
  @Test func transferIntersection() throws {
    /// 使用实际管理接口的业务数据。
    func modes(_ json: String) throws -> DirectoryTransfers {
      try JSONDecoder().decode(DirectoryTransfers.self, from: Data(json.utf8))
    }
    let source = try modes(#"{"transtype":{"copy":"复制","link":"硬链接","move":"移动"}}"#)
    let target = try modes(#"{"transtype":{"copy":"复制","link":"硬链接"}}"#)
    #expect(try source.options(to: target, sameInstance: false).map(\.0) == ["", "copy"])
    #expect(
      try source.options(to: source, sameInstance: true).map(\.0) == ["", "copy", "link", "move"])
    #expect(throws: DirectoryCatalogError.invalid) {
      try source.options(to: modes(#"{"transtype":{"copy":" "}}"#), sameInstance: false)
    }
  }
}
