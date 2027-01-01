import Foundation
import MoviePilotCore
import XCTest

@testable import MoviePilot

/// 从媒体服务器响应、发现页快照与旧版滚动处理验证原生页面行为。
@MainActor
final class NativeDiscoveryTests: XCTestCase {
  /// 本地封面按渲染尺寸取图，外部参数、分库封面和大图不能被改写。
  func testLocalArtworkRequest() throws {
    let path =
      "/api/v1/mediaserver/chapter-image?server=MoviePilot+Local&itemid="
      + String(repeating: "a", count: 32) + "&index="
    for (size, expected) in [(400, "512"), (650, "768"), (980, "1280"), (1600, nil)] {
      let endpoint = try XCTUnwrap(
        NativeMediaArtwork.localArtworkEndpoint(path + "-1", maximumWidth: size))
      XCTAssertEqual(endpoint.query.first { $0.name == "poster_width" }?.value, expected)
    }
    let cover = try XCTUnwrap(
      NativeMediaArtwork.localArtworkEndpoint(path + "-4", maximumWidth: 500))
    XCTAssertEqual(cover.query.count, 3)
    XCTAssertNil(
      NativeMediaArtwork.localArtworkEndpoint(path + "-1&poster_width=50", maximumWidth: 512))
    XCTAssertNil(NativeMediaArtwork.localArtworkEndpoint(path + "0", maximumWidth: 512))
  }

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

  /// 音乐、音频或 Navidrome 播放条目不得进入发现页「继续观看」栏目。
  func testContinueWatchingExcludesMusicItems() throws {
    let musicPayloads = [
      #"{"item_id":"t1","title":"晴天","type":"音乐","item_type":"Audio","percent":40}"#,
      #"{"item_id":"a1","title":"叶惠美","item_type":"MusicAlbum","percent":20}"#,
      #"{"item_id":"n1","title":"七里香","server_type":"navidrome","percent":50}"#,
    ]
    for json in musicPayloads {
      let row = try JSONDecoder().decode(NativeMediaServerPlayItem.self, from: Data(json.utf8))
      XCTAssertNil(row.continueWatching(on: "MoviePilot Local"))
    }
    let movieJSON = #"{"item_id":"m1","title":"星际穿越","type":"电影","item_type":"Movie","percent":35}"#
    let movieRow = try JSONDecoder().decode(
      NativeMediaServerPlayItem.self, from: Data(movieJSON.utf8))
    let card = try XCTUnwrap(movieRow.continueWatching(on: "MoviePilot Local"))
    XCTAssertEqual(card.media.title, "星际穿越")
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

  /// 主界面手动展开后过冷却期仍可再次慢折叠，向上轻滑或惯性上滑快速展开，顶底边界强制展开。
  func testScrollCollapsesAgainAfterManualExpansion() {
    var scroll = BottomNavScrollCollapseState(offset: 0)
    // 低于 56pt 慢折叠阈值保持展开，越过阈值后折叠
    XCTAssertNil(scroll.update(offset: 40, maximum: 500, dragging: true, now: 1.0))
    XCTAssertEqual(scroll.update(offset: 60, maximum: 500, dragging: true, now: 1.1), true)

    // 手动展开后在冷却期内不立即吸回，过冷却期可再次慢折叠
    scroll.reset(offset: 60, applyCooldown: true, now: 2.0)
    XCTAssertNil(scroll.update(offset: 130, maximum: 500, dragging: true, now: 2.1))
    XCTAssertEqual(scroll.update(offset: 200, maximum: 500, dragging: true, now: 2.5), true)

    // 向上轻滑（含惯性）达到 12pt 快速展开
    XCTAssertEqual(scroll.update(offset: 186, maximum: 500, dragging: false, now: 2.6), false)

    // 底部边界与回弹不产生折叠指令，且折叠态触底与触顶强制展开
    XCTAssertEqual(scroll.update(offset: 250, maximum: 500, dragging: true, now: 3.0), true)
    XCTAssertEqual(scroll.update(offset: 502, maximum: 500, dragging: true, now: 3.1), false)
    XCTAssertEqual(scroll.update(offset: 0, maximum: 500, dragging: false, now: 3.2), false)
  }
}
