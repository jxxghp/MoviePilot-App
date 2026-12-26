import Testing

@testable import MoviePilotCore

/// 保证没有展示在排序页中的插件在更新和筛选后仍能回到原位置。
struct InstalledPluginOrderTests {
  @Test("更新期间保留缺席项，新安装的插件排在末尾")
  func appendsNewAndKeepsMissing() {
    let refreshed = InstalledPluginOrder.merge(
      saved: ["a", "temporarily-missing", "b", "a"],
      installed: ["b", "new", "a"])
    #expect(refreshed == ["a", "temporarily-missing", "b", "new"])
  }

  @Test("只重排可见槽位，错误身份或过时顺序不覆盖有效偏好")
  func reordersVisibleSlots() {
    let order = ["a", "hidden", "b", "missing", "c"]
    #expect(
      InstalledPluginOrder.replacingVisible(
        in: order, visible: ["a", "b", "c"], edited: ["c", "a", "b"])
        == ["c", "hidden", "a", "missing", "b"])
    #expect(
      InstalledPluginOrder.replacingVisible(
        in: order, visible: ["b", "a"], edited: ["a", "b"]) == order)
    #expect(
      InstalledPluginOrder.replacingVisible(
        in: order, visible: ["a", "b"], edited: ["a", "a"]) == order)
  }
}
