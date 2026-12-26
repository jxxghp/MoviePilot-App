import Foundation
import XCTest

@testable import MoviePilot

/// 从媒体服务器响应、发现页快照与旧版滚动处理验证原生页面行为。
@MainActor
final class NativeDiscoveryTests: XCTestCase {
  /// 不同实例重复编号可以独立打开，低百分比不能按比例放大。
  func testContinueWatchingPreservesServerAndPercent() throws {
    for percent in [0, 0.5, 1, 15, 100, 120] {
      let json =
        #"{"item_id":7,"title":"片名","server":"emby","favorite":true,"played":false,"percent":\#(percent)}"#
      let row = try JSONDecoder().decode(NativeMediaServerPlayItem.self, from: Data(json.utf8))
      let home = try XCTUnwrap(row.continueWatching(on: "家庭"))
      let other = try XCTUnwrap(row.continueWatching(on: "客厅"))
      XCTAssertNotEqual(home.id, other.id)
      XCTAssertTrue(home.media.isFavorited)
      XCTAssertFalse(home.media.watchState?.showsWatchedBadge == true)
      XCTAssertEqual(home.media.mediaServerItemID, "7")
      XCTAssertEqual(home.media.mediaServerName, "家庭")
      XCTAssertEqual(home.normalizedProgress, min(1, percent / 100), accuracy: 0.0001)
    }
  }

  /// 横栏已请求前两页后，完整网格应从第三页开始，重复整页不会无限重试。
  func testGridContinuesFromLoadedRail() {
    let rows = (1...60).map { NativeDiscoverMedia(id: String($0), title: "影片 \($0)") }
    let first = NativeDiscoverRail(
      id: "favorites", title: "我的收藏", items: Array(rows.prefix(20)), hasMore: true)
    let rail = first.appendingPage((Array(rows[20..<40]), true))
    XCTAssertEqual(rail.nextPage, 3)
    let grid = rail.appendingPage((Array(rows[39..<60]), true))
    XCTAssertEqual(grid.items, rows)
    XCTAssertFalse(grid.appendingPage((Array(rows.suffix(20)), true)).hasMore)
  }

  /// 主界面可以自行展开底栏，再次向下滚动不必先回滚。底部回弹不产生折叠指令。
  func testScrollCollapsesAgainAfterManualExpansion() {
    var scroll = NativeLegacyTabScroll(offset: 0)
    XCTAssertEqual(scroll.update(offset: 30, maximum: 300, dragging: true), true)
    XCTAssertNil(scroll.update(offset: 40, maximum: 300, dragging: true))
    XCTAssertEqual(scroll.update(offset: 60, maximum: 300, dragging: true), true)
    XCTAssertEqual(scroll.update(offset: 41, maximum: 300, dragging: true), false)
    XCTAssertNil(scroll.update(offset: 302, maximum: 300, dragging: true))
    XCTAssertEqual(scroll.update(offset: 0, maximum: 300, dragging: false), false)
  }
}
