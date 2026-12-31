import UIKit
import XCTest

/// API-only 服务通过真实按钮验收原生入口，不启动前端或借用网页登录结果。
@MainActor
final class NativeV2EntryTests: XCTestCase {
  private let base =
    ProcessInfo.processInfo.environment["MOVIEPILOT_NATIVE_V2_BASE"] ?? "http://127.0.0.1:5330/"
  private let arguments = [
    "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
    "-nativeV2.appearance.animateBackground", "NO",
  ]

  /// 显式交互运行时才从一次性回环通道取得凭据；App 自己连接真实后端执行只读浏览。
  func testLiveBackendReadOnlyMediaScreens() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard let port = environment["MOVIEPILOT_NATIVE_V2_LIVE_INPUT_PORT"],
      let number = Int(port), (1024...65535).contains(number),
      let nonce = environment["MOVIEPILOT_NATIVE_V2_LIVE_NONCE"], nonce.count >= 32
    else { throw XCTSkip("仅由交互式本机验收脚本运行，不从文件或测试源码获取真实凭据。") }
    continueAfterFailure = false
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(number)/session-input")!)
    request.setValue(nonce, forHTTPHeaderField: "X-MoviePilot-Live-Test")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      return XCTFail("一次性本机输入通道不可用。")
    }
    var input: LiveBackendInput? = try JSONDecoder().decode(LiveBackendInput.self, from: data)
    let isIPadGallery = environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "ipad-gallery"
    if isIPadGallery {
      XCUIDevice.shared.orientation = .portrait
    }
    let app = XCUIApplication()
    defer {
      input = nil
      if isIPadGallery {
        XCUIDevice.shared.orientation = .portrait
      }
      app.terminate()
    }
    app.launchArguments = arguments + ["-moviepilot.instance.selected.v1", ""]
    app.launch()
    let address = app.textFields["native-v2-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    tap(address, app: app)
    let clear = app.buttons["native-v2-clear-address"]
    if clear.exists { clear.tap() }
    address.typeText(try XCTUnwrap(input?.backendURL) + "\n")
    let nextPageIdentities = try XCTUnwrap(input?.nextPageIdentities)
    let discoverTab = tabButton("发现", app: app)
    let username = app.textFields["native-v2-username"]
    if !discoverTab.waitForExistence(timeout: 5) {
      XCTAssertTrue(username.waitForExistence(timeout: 15))
      tap(username, app: app)
      username.typeText(try XCTUnwrap(input?.username) + "\n")
      app.secureTextFields["native-v2-password"].typeText(try XCTUnwrap(input?.password) + "\n")
      input = nil
      dismissKeyboard(app)
      if app.switches["native-v2-remember-session"].value as? String == "1" {
        toggle("native-v2-remember-session", to: false, app: app)
      }
      tap(app.buttons["native-v2-login"], app: app)
      XCTAssertTrue(tabButton("发现", app: app).waitForExistence(timeout: 20))
    } else {
      input = nil
    }
    let more = app.buttons["native-discover-more-热门电影"]
    XCTAssertTrue(more.waitForExistence(timeout: 40))
    if environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "app-policy-check" {
      verifyDisabledAppPolicyEntries(
        app: app, administrator: environment["MOVIEPILOT_NATIVE_V2_POLICY_ADMIN"] == "1")
      return
    }
    if environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "medals" {
      tap(tabButton("我的", app: app), app: app)
      let medalsWidget = app.descendants(matching: .any)["native-dashboard-community-medals"]
        .firstMatch
      XCTAssertTrue(medalsWidget.waitForExistence(timeout: 20))
      try await Task.sleep(nanoseconds: 1_500_000_000)
      capture("native-v2-live-medals-widget")

      let codeMedal = app.buttons["native-community-medal-code"]
      XCTAssertTrue(codeMedal.waitForExistence(timeout: 10))
      tap(codeMedal, app: app)
      let stage = app.descendants(matching: .any)["native-medal-3d-stage"].firstMatch
      XCTAssertTrue(stage.waitForExistence(timeout: 10))
      try await Task.sleep(nanoseconds: 2_000_000_000)
      capture("native-v2-live-medal-3d-front")

      // 轻点 3D 舞台翻面查看背面凹雕铭文
      stage.tap()
      try await Task.sleep(nanoseconds: 1_500_000_000)
      capture("native-v2-live-medal-3d-back")

      // 切换到主创勋章并打开详情弹窗
      let maintainerSwitch = app.buttons["native-medal-switch-maintainer"]
      if maintainerSwitch.waitForExistence(timeout: 6) {
        tap(maintainerSwitch, app: app)
        try await Task.sleep(nanoseconds: 1_800_000_000)
        capture("native-v2-live-medal-3d-maintainer")
      }
      let menuBtn = app.buttons["native-medal-showcase-menu"]
      if menuBtn.waitForExistence(timeout: 6) {
        menuBtn.tap()
        let detailsItem = app.buttons["勋章详情"]
        if detailsItem.waitForExistence(timeout: 6) {
          detailsItem.tap()
          try await Task.sleep(nanoseconds: 1_200_000_000)
          capture("native-v2-live-medal-detail-sheet")
        }
      }
      XCTAssertEqual(app.webViews.count, 0)
      return
    }
    if environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "playback" {
      let libraryCard = app.descendants(matching: .any).matching(
        NSPredicate(format: "identifier BEGINSWITH 'native-discover-provider-library|'")
      ).firstMatch
      reveal(libraryCard, app: app)
      XCTAssertTrue(libraryCard.waitForExistence(timeout: 20))
      tap(libraryCard, app: app)

      let mediaItem = app.descendants(matching: .any).matching(
        NSPredicate(format: "identifier BEGINSWITH 'native-mediaserver-item-'")
      ).firstMatch
      XCTAssertTrue(mediaItem.waitForExistence(timeout: 20))
      tap(mediaItem, app: app)

      let playBtn = app.buttons["native-mediaserver-detail-play"].firstMatch
      if !playBtn.waitForExistence(timeout: 6) {
        let seasonCard = app.descendants(matching: .any).matching(
          NSPredicate(format: "identifier BEGINSWITH 'native-mediaserver-season-'")
        ).firstMatch
        reveal(seasonCard, app: app)
        XCTAssertTrue(seasonCard.waitForExistence(timeout: 15))
        tap(seasonCard, app: app)

        let epRow = app.descendants(matching: .any).matching(
          NSPredicate(format: "identifier BEGINSWITH 'native-mediaserver-episode-row-'")
        ).firstMatch
        reveal(epRow, app: app)
        XCTAssertTrue(epRow.waitForExistence(timeout: 15))
        tap(epRow, app: app)
      }
      XCTAssertTrue(playBtn.waitForExistence(timeout: 15))
      tap(playBtn, app: app)

      // 验证内置播放器起播与直连路由。
      let moreBtn = app.buttons["video-playback-more"].firstMatch
      XCTAssertTrue(moreBtn.waitForExistence(timeout: 20))
      XCTAssertFalse(app.staticTexts["playback-engine-badge"].exists)
      XCTAssertFalse(app.staticTexts["playback-route-badge"].exists)
      try await Task.sleep(nanoseconds: 4_000_000_000)
      let resumeAlert = app.alerts["继续观看？"]
      if resumeAlert.exists {
        resumeAlert.buttons["继续播放"].tap()
        try await Task.sleep(nanoseconds: 500_000_000)
      }
      XCTAssertEqual(app.alerts.count, 0)

      let centerCoord = app.windows.firstMatch.coordinate(
        withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      if !moreBtn.isHittable {
        centerCoord.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      moreBtn.tap()
      XCTAssertTrue(
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "播放方式")).firstMatch
          .waitForExistence(timeout: 6))
      let switchMenu = app.buttons.matching(
        NSPredicate(format: "label BEGINSWITH %@", "切换播放内核")
      ).firstMatch
      XCTAssertFalse(switchMenu.exists)
      centerCoord.tap()

      let closeBtn = app.buttons["video-playback-close"].firstMatch
      if !closeBtn.isHittable {
        centerCoord.tap()
        try await Task.sleep(nanoseconds: 250_000_000)
      }
      XCTAssertTrue(closeBtn.waitForExistence(timeout: 6))
      closeBtn.tap()
      XCTAssertTrue(playBtn.waitForExistence(timeout: 12))
      XCTAssertEqual(app.webViews.count, 0)
      return
    }
    if environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "subscribe_files" {
      tap(tabButton("订阅", app: app), app: app)
      let subScroll = app.scrollViews["native-subscriptions-scroll"]
      XCTAssertTrue(subScroll.waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_000_000_000)
      let queries = (environment["MOVIEPILOT_NATIVE_V2_LIVE_SUBSCRIBE_QUERIES"] ?? "")
        .split(separator: "|")
        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      let targets = queries.isEmpty ? [""] : queries
      for (index, query) in targets.enumerated() {
        if !query.isEmpty {
          let searchField = app.textFields["native-subscriptions-search"]
          if !searchField.exists {
            subScroll.swipeDown()
            try await Task.sleep(nanoseconds: 700_000_000)
          }
          XCTAssertTrue(searchField.waitForExistence(timeout: 8))
          tap(searchField, app: app)
          if let existing = searchField.value as? String, !existing.isEmpty,
            existing != "搜索订阅名称"
          {
            let clearBtn = searchField.buttons.firstMatch
            if clearBtn.exists {
              clearBtn.tap()
            } else {
              searchField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 32))
            }
          }
          searchField.typeText(query + "\n")
          dismissKeyboard(app)
          try await Task.sleep(nanoseconds: 1_200_000_000)
        }
        let firstCard = app.descendants(matching: .any).matching(
          NSPredicate(format: "identifier BEGINSWITH 'native-subscribe-card-'")
        ).firstMatch
        XCTAssertTrue(firstCard.waitForExistence(timeout: 12))
        tap(firstCard, app: app)
        let filesScroll = app.scrollViews["native-subscribe-files-scroll"]
        XCTAssertTrue(filesScroll.waitForExistence(timeout: 15))
        try await Task.sleep(nanoseconds: 3_000_000_000)
        capture("native-v2-live-subfiles-\(index)-top")

        let libBtn = app.buttons["native-subscribe-files-mode-library"]
        if libBtn.waitForExistence(timeout: 4), !libBtn.label.contains("(0)") {
          tap(libBtn, app: app)
          try await Task.sleep(nanoseconds: 1_000_000_000)
          capture("native-v2-live-subfiles-\(index)-library")
          let dlBtn = app.buttons["native-subscribe-files-mode-download"]
          if dlBtn.exists {
            tap(dlBtn, app: app)
            try await Task.sleep(nanoseconds: 600_000_000)
          }
        }

        filesScroll.swipeUp()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        capture("native-v2-live-subfiles-\(index)-scrolled")

        let closeBtn = app.buttons["native-subscribe-files-close"]
        XCTAssertTrue(closeBtn.waitForExistence(timeout: 6))
        tap(closeBtn, app: app)
        try await Task.sleep(nanoseconds: 800_000_000)
      }
      XCTAssertEqual(app.webViews.count, 0)
      return
    }
    if environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "subscriptions" {
      tap(tabButton("订阅", app: app), app: app)
      let subScroll = app.scrollViews["native-subscriptions-scroll"]
      XCTAssertTrue(subScroll.waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_500_000_000)
      capture("native-v2-live-subscriptions-all")
      let tvFilter = app.buttons["native-subscriptions-filter-电视剧"]
      if tvFilter.waitForExistence(timeout: 8) {
        tap(tvFilter, app: app)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        capture("native-v2-live-subscriptions-tv-top")
        // 默认不显示搜索框与筛选按钮，向下拉后展开搜索框及右侧筛选菜单
        XCTAssertFalse(app.textFields["native-subscriptions-search"].exists)
        let filterMenu = app.buttons["native-subscriptions-filter-menu"]
        XCTAssertFalse(filterMenu.exists)
        subScroll.swipeDown()
        try await Task.sleep(nanoseconds: 800_000_000)
        // 按完成进度排序，直接展示不同集数刻度（部分进度、缺集漏集、大集数聚合等）
        if filterMenu.waitForExistence(timeout: 6) {
          tap(filterMenu, app: app)
          let progressSort = app.buttons["完成进度"]
          if progressSort.waitForExistence(timeout: 6) {
            progressSort.tap()
            try await Task.sleep(nanoseconds: 1_500_000_000)
            capture("native-v2-live-subscriptions-tv-progress")
            subScroll.swipeUp()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            capture("native-v2-live-subscriptions-tv-gaps")
          }
        }
      }
      openOverflowItem("native-workspace-downloads", app: app)
      if app.scrollViews["native-downloads-scroll"].waitForExistence(timeout: 12) {
        try await Task.sleep(nanoseconds: 2_000_000_000)
        capture("native-v2-live-downloads-card")
      }
      XCTAssertEqual(app.webViews.count, 0)
      return
    }
    if environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "ipad-gallery" {
      // 竖屏：发现首页 + 我的仪表盘
      try await Task.sleep(nanoseconds: 4_000_000_000)
      capture("09-portrait-discover")

      tap(sidebarOrTabElement("我的", app: app), app: app)
      XCTAssertTrue(app.scrollViews["native-dashboard-scroll"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_500_000_000)
      capture("10-portrait-dashboard")

      // 切换横屏：iPadOS 侧栏工作台全套实测画面
      tap(sidebarOrTabElement("发现", app: app), app: app)
      XCTAssertTrue(more.waitForExistence(timeout: 12))
      XCUIDevice.shared.orientation = .landscapeLeft
      try await Task.sleep(nanoseconds: 2_200_000_000)
      capture("01-landscape-discover")

      // 在发现正文滚动容器中滚动至分类浏览，进入横屏多列探索页，并直接点开首部作品采集沉浸详情
      let discoverScroll = app.scrollViews["native-discover-page"].firstMatch
      let tmdbCat = app.buttons["native-discover-category-tmdb_movies"].firstMatch
      for _ in 0..<8 where !tmdbCat.isHittable {
        discoverScroll.swipeUp()
        try await Task.sleep(nanoseconds: 450_000_000)
      }
      if tmdbCat.waitForExistence(timeout: 5) && tmdbCat.isHittable {
        tmdbCat.tap()
        if app.scrollViews["native-explore-scroll"].waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 3_500_000_000)
          capture("02-landscape-explore")
          let firstExplorePoster = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'native-explore-poster-'")
          ).firstMatch
          if firstExplorePoster.waitForExistence(timeout: 10) && firstExplorePoster.isHittable {
            firstExplorePoster.tap()
            if app.staticTexts["native-media-detail-title"].waitForExistence(timeout: 15) {
              try await Task.sleep(nanoseconds: 3_500_000_000)
              capture("03-landscape-detail")
            }
          }
        }
      }

      // 侧栏「订阅」双列卡片
      let subsSidebar = sidebarOrTabElement("订阅", app: app)
      if subsSidebar.waitForExistence(timeout: 8) {
        subsSidebar.tap()
        if app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 2_500_000_000)
          capture("04-landscape-subscriptions")
        }
      }

      // 侧栏「我的」Bento 双列仪表盘 + 社区勋章
      let mineSidebar = sidebarOrTabElement("我的", app: app)
      if mineSidebar.waitForExistence(timeout: 8) {
        mineSidebar.tap()
        if app.scrollViews["native-dashboard-scroll"].waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 2_500_000_000)
          capture("05-landscape-dashboard")
        }
      }

      // 侧栏「更多」总枢纽与设置中心
      let moreSidebar = sidebarOrTabElement("更多", app: app)
      if moreSidebar.waitForExistence(timeout: 8) {
        moreSidebar.tap()
        if app.scrollViews["native-more-scroll"].waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 1_500_000_000)
          capture("06-landscape-more")
        }
        let settingsGear = app.buttons["native-more-settings-btn"].firstMatch
        if settingsGear.waitForExistence(timeout: 8) && settingsGear.isHittable {
          settingsGear.tap()
          if app.scrollViews["native-settings-scroll"].waitForExistence(timeout: 12) {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            capture("07-landscape-settings")
          }
        }
      }

      // 侧栏「工作台」：订阅日历 + 站点资源
      let calCell = app.cells.staticTexts["订阅日历"].firstMatch
      if calCell.waitForExistence(timeout: 6) && calCell.isHittable {
        calCell.tap()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        capture("08-landscape-calendar")
      }
      let searchSidebar = sidebarOrTabElement("搜索", app: app)
      if searchSidebar.waitForExistence(timeout: 6) && searchSidebar.isHittable {
        searchSidebar.tap()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        capture("08b-landscape-search")
      }
      XCTAssertEqual(app.webViews.count, 0)
      return
    }
    if environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] != "search" {
      // 等待实际后端图片代理完成首屏解码，不用合成海报代替线上媒体素材。
      try await Task.sleep(nanoseconds: 4_000_000_000)
      try await Task.sleep(nanoseconds: 2_500_000_000)
      let discoverScroll = app.scrollViews["native-discover-page"]
      let win = app.windows.firstMatch.frame
      let winOrigin = app.coordinate(withNormalizedOffset: .zero)
      capture("native-v2-live-discover-phase-1")
      winOrigin.withOffset(CGVector(dx: win.midX, dy: win.height * 0.78)).press(
        forDuration: 0.05,
        thenDragTo: winOrigin.withOffset(CGVector(dx: win.midX, dy: win.height * 0.18)),
        withVelocity: .slow, thenHoldForDuration: 0.25)
      try await Task.sleep(nanoseconds: 1_500_000_000)
      capture("native-v2-live-discover-phase-2")

      for _ in 0..<2 {
        winOrigin.withOffset(CGVector(dx: win.midX, dy: win.height * 0.78)).press(
          forDuration: 0.05,
          thenDragTo: winOrigin.withOffset(CGVector(dx: win.midX, dy: win.height * 0.20)),
          withVelocity: .slow, thenHoldForDuration: 0.2)
      }
      try await Task.sleep(nanoseconds: 2_000_000_000)
      capture("native-v2-live-discover-phase-3")

      let manageModulesBtn = app.buttons["native-discover-manage-modules"]
      for _ in 0..<8
      where !manageModulesBtn.exists || !visible(manageModulesBtn, app: app, scroll: discoverScroll)
      {
        discoverScroll.swipeUp()
      }
      try await Task.sleep(nanoseconds: 2_000_000_000)
      capture("native-v2-live-discover-phase-4")
      if manageModulesBtn.waitForExistence(timeout: 5) {
        tap(manageModulesBtn, app: app)
        if app.buttons["native-modules-cancel"].waitForExistence(timeout: 8) {
          try await Task.sleep(nanoseconds: 600_000_000)
          capture("native-v2-live-modules")
          app.buttons["native-modules-cancel"].tap()
        }
      }
      for _ in 0..<10 where !more.isHittable {
        discoverScroll.swipeDown()
      }
      tap(more, app: app)
      let grid = app.scrollViews["native-discover-grid"]
      XCTAssertTrue(grid.waitForExistence(timeout: 8))
      capture("native-v2-live-grid-before-pagination")
      let expected = NSPredicate(
        format: "identifier IN %@",
        nextPageIdentities.map {
          "native-discover-grid-poster-" + $0
        })
      let nextPage = app.buttons.matching(expected).firstMatch
      for _ in 0..<10 where !nextPage.exists {
        grid.swipeUp()
        try await Task.sleep(nanoseconds: 500_000_000)
      }
      capture("native-v2-live-grid-pagination-state")
      XCTAssertTrue(nextPage.waitForExistence(timeout: 20))
      XCTAssertFalse(app.buttons["native-discover-grid-load-more"].exists)
      try await Task.sleep(nanoseconds: 1_000_000_000)
      capture("native-v2-live-grid-automatic-page")
      // 采集真实媒体详情、演职员/人物页、剧集分季、下载/订阅/日历工作台、仪表盘与媒体搜索画面（全程只读）。
      tap(nextPage, app: app)
      XCTAssertTrue(app.staticTexts["native-media-detail-title"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_000_000_000)
      capture("native-v2-live-detail")
      let detailScroll = app.scrollViews["native-media-detail-scroll"]
      if detailScroll.exists {
        detailScroll.swipeUp()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        capture("native-v2-live-detail-cast")
      }
      let firstCast = app.buttons.matching(
        NSPredicate(format: "identifier BEGINSWITH 'native-media-detail-cast-'")
      ).firstMatch
      if firstCast.exists {
        tap(firstCast, app: app)
        if app.staticTexts["native-person-detail-name"].waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 2_000_000_000)
          capture("native-v2-live-person")
        }
      }
      // 返回「发现」根页面，通过「分类浏览」卡片进入多来源片库探索
      tap(tabButton("发现", app: app), app: app)
      for _ in 0..<4 where !app.scrollViews["native-discover-page"].exists {
        if app.navigationBars.buttons.firstMatch.exists {
          app.navigationBars.buttons.firstMatch.tap()
        }
      }
      let tmdbCategory = app.buttons["native-discover-category-tmdb_movies"]
      reveal(tmdbCategory, app: app)
      XCTAssertTrue(tmdbCategory.waitForExistence(timeout: 10))
      tap(tmdbCategory, app: app)
      XCTAssertTrue(app.scrollViews["native-explore-scroll"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_500_000_000)
      capture("native-v2-live-explore")
      let doubanTab = app.buttons["native-explore-source-douban_movies"]
      if doubanTab.exists {
        tap(doubanTab, app: app)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        capture("native-v2-live-explore-douban")
        let firstDoubanPoster = app.buttons.matching(
          NSPredicate(format: "identifier BEGINSWITH 'native-explore-poster-douban|'")
        ).firstMatch
        if firstDoubanPoster.waitForExistence(timeout: 8) {
          tap(firstDoubanPoster, app: app)
          if app.staticTexts["native-media-detail-title"].waitForExistence(timeout: 15) {
            try await Task.sleep(nanoseconds: 2_500_000_000)
            capture("native-v2-live-douban-detail")
            let doubanDetailScroll = app.scrollViews["native-media-detail-scroll"]
            if doubanDetailScroll.exists {
              doubanDetailScroll.swipeUp()
              try await Task.sleep(nanoseconds: 1_200_000_000)
              capture("native-v2-live-douban-detail-cast")
            }
          }
          app.navigationBars.buttons.firstMatch.tap()
          try await Task.sleep(nanoseconds: 600_000_000)
        }
      }
      // 从「探索」来源栏横向滚动并切换到「音乐」并进入专辑详情
      let sourceBar = app.scrollViews["native-explore-source-bar"]
      let musicTab = app.buttons["native-explore-source-music"]
      if sourceBar.exists, musicTab.exists {
        for _ in 0..<5 where musicTab.frame.midX > app.frame.width - 24 {
          sourceBar.swipeLeft()
          try await Task.sleep(nanoseconds: 350_000_000)
        }
      }
      if musicTab.exists, !musicTab.frame.isEmpty,
        musicTab.frame.midX >= 16, musicTab.frame.midX <= app.frame.width - 16
      {
        tap(musicTab, app: app)
        let firstAlbum = app.buttons.matching(
          NSPredicate(format: "identifier BEGINSWITH 'native-music-card-'")
        ).firstMatch
        if firstAlbum.waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 2_500_000_000)
          capture("native-v2-live-music")
          if !firstAlbum.frame.isEmpty {
            tap(firstAlbum, app: app)
            if app.scrollViews["native-music-album-scroll"].waitForExistence(timeout: 12) {
              try await Task.sleep(nanoseconds: 2_000_000_000)
              capture("native-v2-live-music-album")
              app.navigationBars.buttons.firstMatch.tap()
              try await Task.sleep(nanoseconds: 500_000_000)
            }
          }
        }
        let tmdbTab = app.buttons["native-explore-source-tmdb_movies"]
        if sourceBar.exists, tmdbTab.exists {
          for _ in 0..<5 where tmdbTab.frame.midX < 24 {
            sourceBar.swipeRight()
            try await Task.sleep(nanoseconds: 350_000_000)
          }
        }
        if tmdbTab.exists, !tmdbTab.frame.isEmpty,
          tmdbTab.frame.midX >= 16, tmdbTab.frame.midX <= app.frame.width - 16
        {
          tap(tmdbTab, app: app)
        }
      }
      // 切换到「更多」主标签验证四大分组全功能枢纽，并采集更多页顶部与底部截图
      tap(tabButton("更多", app: app), app: app)
      let moreScroll = app.scrollViews["native-more-scroll"]
      if moreScroll.waitForExistence(timeout: 8) {
        try await Task.sleep(nanoseconds: 800_000_000)
        capture("native-v2-live-more")
        moreScroll.swipeUp()
        try await Task.sleep(nanoseconds: 800_000_000)
        capture("native-v2-live-more-bottom")
      }

      // 切换到「订阅」旗舰主标签验收追剧全景卡、规则编辑与内联订阅广场
      tap(tabButton("订阅", app: app), app: app)
      XCTAssertTrue(app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_500_000_000)
      capture("native-v2-live-subscriptions")
      let subscriptionCard = app.descendants(matching: .any).matching(
        NSPredicate(format: "identifier BEGINSWITH 'native-subscribe-card-'")
      ).firstMatch
      if subscriptionCard.waitForExistence(timeout: 5) {
        subscriptionCard.press(forDuration: 1.0)
        let editRule = app.buttons["编辑订阅规则"]
        XCTAssertTrue(editRule.waitForExistence(timeout: 5))
        editRule.tap()
        if app.scrollViews["native-subscribe-editor-scroll"].waitForExistence(timeout: 10) {
          try await Task.sleep(nanoseconds: 1_000_000_000)
          capture("native-v2-live-subscribe-editor")
          app.buttons["native-subscribe-editor-cancel"].tap()
        }
      }
      let communityBtn = app.buttons["native-subscriptions-community"]
      if communityBtn.waitForExistence(timeout: 5) {
        tap(communityBtn, app: app)
        if app.scrollViews["native-community-scroll"].waitForExistence(timeout: 12) {
          try await Task.sleep(nanoseconds: 2_500_000_000)
          capture("native-v2-live-community-popular")
          let sharesTab = app.buttons["native-community-tab-社区分享"]
          if sharesTab.exists {
            tap(sharesTab, app: app)
            try await Task.sleep(nanoseconds: 2_000_000_000)
            capture("native-v2-live-community-shares")
          }
          app.navigationBars.buttons.firstMatch.tap()
        }
      }

      openOverflowItem("native-workspace-resources", app: app)
      XCTAssertTrue(app.scrollViews["native-resource-search-scroll"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_000_000_000)
      capture("native-v2-live-resources")
      app.navigationBars.buttons.firstMatch.tap()

      openOverflowItem("native-workspace-downloads", app: app)
      XCTAssertTrue(app.scrollViews["native-downloads-scroll"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_000_000_000)
      capture("native-v2-live-downloads")
      app.navigationBars.buttons.firstMatch.tap()

      openOverflowItem("native-workspace-calendar", app: app)
      XCTAssertTrue(app.scrollViews["native-calendar-scroll"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_000_000_000)
      capture("native-v2-live-calendar")
      app.navigationBars.buttons.firstMatch.tap()

      openOverflowItem("native-workspace-history", app: app)
      XCTAssertTrue(app.scrollViews["native-history-scroll"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 2_000_000_000)
      capture("native-v2-live-history")
      let queueBtn = app.buttons["native-history-queue"]
      if queueBtn.waitForExistence(timeout: 6) {
        queueBtn.tap()
        if app.scrollViews["native-transfer-queue-scroll"].waitForExistence(timeout: 10) {
          try await Task.sleep(nanoseconds: 1_000_000_000)
          capture("native-v2-live-transfer-queue")
          app.buttons["native-transfer-queue-close"].tap()
        }
      }
      app.navigationBars.buttons.firstMatch.tap()

      openOverflowItem("native-workspace-files", app: app)
      XCTAssertTrue(app.scrollViews["native-files-scroll"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 1_500_000_000)
      capture("native-v2-live-files")
      app.navigationBars.buttons.firstMatch.tap()

      openOverflowItem("native-workspace-workflows", app: app)
      XCTAssertTrue(app.scrollViews["native-workflows-scroll"].waitForExistence(timeout: 15))
      try await Task.sleep(nanoseconds: 1_500_000_000)
      capture("native-v2-live-workflows")
      let firstWorkflowCard = app.descendants(matching: .any).matching(
        NSPredicate(format: "identifier BEGINSWITH 'native-workflow-card-'")
      ).firstMatch
      if firstWorkflowCard.waitForExistence(timeout: 5) {
        firstWorkflowCard.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).tap()
        if app.descendants(matching: .any)["native-workflow-canvas-area"].firstMatch
          .waitForExistence(timeout: 15)
        {
          try await Task.sleep(nanoseconds: 1_500_000_000)
          capture("native-v2-live-workflow-canvas")
          app.navigationBars.buttons.firstMatch.tap()
          try await Task.sleep(nanoseconds: 500_000_000)
        }
      }
      let switchWorkflowMode = app.buttons["native-workflows-switch-mode"]
      if switchWorkflowMode.waitForExistence(timeout: 5) {
        switchWorkflowMode.tap()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        capture("native-v2-live-workflow-shares")
      }
      app.navigationBars.buttons.firstMatch.tap()

      openOverflowItem("native-overflow-plugin-market", app: app)
      if app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 15) {
        try await Task.sleep(nanoseconds: 1_800_000_000)
        capture("native-v2-live-plugin-installed")
        let statCard = app.descendants(matching: .any)["native-installed-card-SiteStatistic"]
          .firstMatch
        if statCard.waitForExistence(timeout: 5) {
          reveal(statCard, app: app)
          if !statCard.frame.isEmpty, app.frame.intersects(statCard.frame) {
            tap(statCard, app: app)
            if app.scrollViews["native-plugin-page-scroll"].waitForExistence(timeout: 15) {
              try await Task.sleep(nanoseconds: 2_000_000_000)
              capture("native-v2-live-plugin-page-statistic")
              app.navigationBars.buttons.firstMatch.tap()
              try await Task.sleep(nanoseconds: 500_000_000)
            }
          }
        }
        let maoyanCard = app.descendants(matching: .any)["native-installed-card-MaoyanRank"]
          .firstMatch
        if maoyanCard.waitForExistence(timeout: 5) {
          reveal(maoyanCard, app: app)
          if !maoyanCard.frame.isEmpty, app.frame.intersects(maoyanCard.frame) {
            tap(maoyanCard, app: app)
            if app.scrollViews["native-plugin-page-scroll"].waitForExistence(timeout: 15) {
              try await Task.sleep(nanoseconds: 2_000_000_000)
              capture("native-v2-live-plugin-page-maoyan")
              app.navigationBars.buttons.firstMatch.tap()
              try await Task.sleep(nanoseconds: 500_000_000)
            }
          }
        }
        let openStoreBtn = app.buttons["native-plugin-open-store"]
        if openStoreBtn.waitForExistence(timeout: 5) {
          openStoreBtn.tap()
          let firstMarketCard = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'native-market-card-'")
          ).firstMatch
          _ = firstMarketCard.waitForExistence(timeout: 12)
          try await Task.sleep(nanoseconds: 800_000_000)
          capture("native-v2-live-plugin-market")
          app.navigationBars.buttons.firstMatch.tap()
          try await Task.sleep(nanoseconds: 500_000_000)
        }
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 500_000_000)
      }

      // 「我的」对应仪表盘（顶部用户身份卡 + 插件扩展图表），右上角仅保留消息中心入口
      tap(tabButton("我的", app: app), app: app)
      XCTAssertTrue(
        app.descendants(matching: .any)["native-dashboard-storage"].firstMatch.waitForExistence(
          timeout: 15))
      try await Task.sleep(nanoseconds: 1_500_000_000)
      capture("native-v2-live-dashboard")
      let dashScroll = app.scrollViews["native-dashboard-scroll"]
      if dashScroll.exists {
        dashScroll.swipeUp()
        dashScroll.swipeUp()
        try await Task.sleep(nanoseconds: 1_200_000_000)
        capture("native-v2-live-dashboard-plugins")
        dashScroll.swipeDown()
        dashScroll.swipeDown()
        try await Task.sleep(nanoseconds: 400_000_000)
      }

      let messagesBtn = app.buttons["native-dashboard-messages-btn"]
      if messagesBtn.waitForExistence(timeout: 8) {
        messagesBtn.tap()
        if app.scrollViews["native-messages-scroll"].waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 2_000_000_000)
          capture("native-v2-live-messages")
        }
        let closeMsg = app.buttons["native-messages-sheet-close"]
        if closeMsg.exists { closeMsg.tap() }
        try await Task.sleep(nanoseconds: 500_000_000)
      }

      // 从「更多」页快捷工具与系统诊断分组进入各诊断工具
      for (shortcutID, snapName) in [
        ("native-shortcut-词表", "native-v2-live-diag-words"),
        ("native-shortcut-实时日志", "native-v2-live-diag-logs"),
      ] {
        openOverflowItem(shortcutID, app: app)
        if app.scrollViews["native-diag-scroll"].waitForExistence(timeout: 12) {
          try await Task.sleep(nanoseconds: 1_200_000_000)
          capture(snapName)
          app.navigationBars.buttons.firstMatch.tap()
          try await Task.sleep(nanoseconds: 400_000_000)
        }
      }

      let mascotBtn = app.buttons["native-agent-floating-mascot"]
      if mascotBtn.waitForExistence(timeout: 6) {
        mascotBtn.tap()
        if app.scrollViews["native-agent-scroll"].waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 1_500_000_000)
          capture("native-v2-live-agent")
        }
        let closeAgent = app.buttons["native-agent-sheet-close"]
        if closeAgent.exists { closeAgent.tap() }
        try await Task.sleep(nanoseconds: 500_000_000)
      }

      // 切到「更多」总枢纽（存储概览 + 用户/渠道双卡 + 常用功能 3×2 + Web 分类分组）
      tap(tabButton("更多", app: app), app: app)
      XCTAssertTrue(app.scrollViews["native-more-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 1_000_000_000)
      capture("native-v2-live-more-hub")

      let sitesCard = app.buttons["native-workspace-sites"]
      reveal(sitesCard, app: app)
      if sitesCard.waitForExistence(timeout: 6) {
        tap(sitesCard, app: app)
        XCTAssertTrue(app.scrollViews["native-sites-scroll"].waitForExistence(timeout: 15))
        try await Task.sleep(nanoseconds: 2_000_000_000)
        capture("native-v2-live-sites")
        let firstSiteCard = app.descendants(matching: .any).matching(
          NSPredicate(format: "identifier BEGINSWITH 'native-site-card-'")
        ).firstMatch
        if firstSiteCard.waitForExistence(timeout: 6) {
          firstSiteCard.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.5)).tap()
          if app.scrollViews["native-site-data-scroll"].waitForExistence(timeout: 12) {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            capture("native-v2-live-site-data")
            let closeSiteData = app.buttons["native-site-data-close"]
            if closeSiteData.exists { closeSiteData.tap() }
            try await Task.sleep(nanoseconds: 400_000_000)
          }
        }
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 500_000_000)
      }
      let usersEntry = app.buttons["native-workspace-users"]
      reveal(usersEntry, app: app)
      if usersEntry.waitForExistence(timeout: 8) {
        tap(usersEntry, app: app)
        XCTAssertTrue(app.scrollViews["native-users-scroll"].waitForExistence(timeout: 15))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        capture("native-v2-live-users")
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      let channelAuthEntry = app.buttons["native-workspace-channel-auth"]
      reveal(channelAuthEntry, app: app)
      if channelAuthEntry.waitForExistence(timeout: 8) {
        tap(channelAuthEntry, app: app)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        capture("native-v2-live-channel-auth")
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      // 通过「更多 -> 右上角设置」进入纯设置中心
      openSettingsHub(app: app)
      XCTAssertTrue(app.scrollViews["native-settings-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 1_000_000_000)
      capture("native-v2-live-settings-hub")
      let subSearchEntry = app.buttons["native-settings-subscribe-search"]
      reveal(subSearchEntry, app: app)
      if subSearchEntry.waitForExistence(timeout: 6) {
        tap(subSearchEntry, app: app)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        capture("native-v2-live-sysmod-site-scope")
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      let mediaSourcesEntry = app.buttons["native-settings-media-sources"]
      reveal(mediaSourcesEntry, app: app)
      if mediaSourcesEntry.waitForExistence(timeout: 6) {
        tap(mediaSourcesEntry, app: app)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        capture("native-v2-live-settings")
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      let downloadersEntry = app.buttons["native-settings-downloaders"]
      reveal(downloadersEntry, app: app)
      if downloadersEntry.waitForExistence(timeout: 6) {
        tap(downloadersEntry, app: app)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        capture("native-v2-live-sysmod-services")
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      let mediaServersEntry = app.buttons["native-settings-mediaservers"]
      reveal(mediaServersEntry, app: app)
      if mediaServersEntry.waitForExistence(timeout: 6) {
        tap(mediaServersEntry, app: app)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        capture("native-v2-live-mediaservers")
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      let dirsTile = app.buttons["native-settings-hub-directories"]
      reveal(dirsTile, app: app)
      if dirsTile.waitForExistence(timeout: 6) {
        tap(dirsTile, app: app)
        if app.scrollViews["native-sysmod-scroll"].waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 1_500_000_000)
          capture("native-v2-live-sysmod-directories")
        }
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      let notifyTile = app.buttons["native-settings-hub-notifications"]
      reveal(notifyTile, app: app)
      if notifyTile.waitForExistence(timeout: 6) {
        tap(notifyTile, app: app)
        if app.scrollViews["native-sysmod-scroll"].waitForExistence(timeout: 15) {
          try await Task.sleep(nanoseconds: 1_500_000_000)
          capture("native-v2-live-sysmod-notifications")
        }
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      let appearanceTile = app.buttons["native-settings-hub-appearance"]
      reveal(appearanceTile, app: app)
      if appearanceTile.waitForExistence(timeout: 6) {
        tap(appearanceTile, app: app)
        if app.scrollViews["native-appearance-scroll"].waitForExistence(timeout: 12) {
          try await Task.sleep(nanoseconds: 1_200_000_000)
          capture("native-v2-live-appearance")
        }
        app.navigationBars.buttons.firstMatch.tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
    }
    tap(tabButton("搜索", app: app), app: app)
    let query = app.textFields["native-media-search-query"]
    XCTAssertTrue(query.waitForExistence(timeout: 8))
    query.tap()
    query.typeText("超感神探\n")
    try await Task.sleep(nanoseconds: 3_500_000_000)
    capture("native-v2-live-search")
    let firstResult = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH 'native-media-search-result-'")
    ).firstMatch
    // 专项验收必须实际进入搜索详情；不能把无结果或详情未加载的条件分支视为通过。
    if environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "search" {
      XCTAssertTrue(firstResult.waitForExistence(timeout: 30), "真实服务必须提供可进入详情的搜索结果")
    }
    if firstResult.waitForExistence(timeout: 8) {
      let resultIdentifier = firstResult.identifier
      tap(firstResult, app: app)
      // 真实媒体可用图片 Logo 呈现标题，和无 Logo 的合成夹具共用同一语义标识。
      let detailTitle = app.descendants(matching: .any)["native-media-detail-title"].firstMatch
      if environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "search" {
        XCTAssertTrue(
          detailTitle.waitForExistence(timeout: 30),
          "必须打开真实搜索详情后再验收返回")
      }
      if detailTitle.waitForExistence(timeout: 15) {
        try await Task.sleep(nanoseconds: 1_500_000_000)
        capture("native-v2-live-tv-detail")
        let tvScroll = app.scrollViews["native-media-detail-scroll"]
        if tvScroll.exists {
          tvScroll.swipeUp()
          try await Task.sleep(nanoseconds: 900_000_000)
          capture("native-v2-live-tv-seasons")
        }
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        tap(back, app: app)
        XCTAssertTrue(app.scrollViews["native-media-search-scroll"].waitForExistence(timeout: 8))
        XCTAssertEqual(query.value as? String, "超感神探")
        XCTAssertTrue(app.buttons[resultIdentifier].waitForExistence(timeout: 8))
        capture("native-v2-live-search-return")
      }
    }
    XCTAssertEqual(app.webViews.count, 0)
    // 退出后内存身份销毁，测试脚本会清理含登录活动的原始结果包。
  }

  /// 在真实后台只读验收后台服务卡片：验证停留、离页、后台与恢复时刷新版本的变化。
  func testLiveBackendDashboardRefreshesWhileVisible() async throws {
    continueAfterFailure = false
    let input = try await readLiveBackendInput()
    let backend = try XCTUnwrap(URLComponents(string: input.backendURL))
    XCTAssertEqual(backend.scheme, "http")
    XCTAssertEqual(backend.host, "127.0.0.1")
    XCTAssertEqual(backend.port, 3001)
    let app = XCUIApplication()
    defer { app.terminate() }
    app.launchEnvironment["MOVIEPILOT_DASHBOARD_REFRESH_PROBE"] = "1"
    app.launchArguments = arguments + ["-moviepilot.instance.selected.v1", ""]
    app.launch()
    let address = app.textFields["native-v2-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    tap(address, app: app)
    let clear = app.buttons["native-v2-clear-address"]
    if clear.exists { clear.tap() }
    address.typeText(input.backendURL + "\n")
    let username = app.textFields["native-v2-username"]
    XCTAssertTrue(username.waitForExistence(timeout: 15))
    tap(username, app: app)
    username.typeText(input.username + "\n")
    app.secureTextFields["native-v2-password"].typeText(input.password + "\n")
    dismissKeyboard(app)
    if app.switches["native-v2-remember-session"].value as? String == "1" {
      toggle("native-v2-remember-session", to: false, app: app)
    }
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("我的", app: app).waitForExistence(timeout: 25))
    dismissSystemPasswordSavePrompt(app)
    tap(tabButton("我的", app: app), app: app)
    let card = app.descendants(matching: .any)["native-dashboard-services"].firstMatch
    reveal(card, app: app)
    XCTAssertTrue(card.waitForExistence(timeout: 20))
    let initialVersion = try liveDashboardRefreshVersion(card)
    let periodicVersion = try await waitForLiveDashboardRefresh(after: initialVersion, card: card)
    XCTAssertGreaterThan(periodicVersion, initialVersion)

    tap(tabButton("发现", app: app), app: app)
    try await Task.sleep(nanoseconds: 12_000_000_000)
    tap(tabButton("我的", app: app), app: app)
    let tabReturnVersion = try await waitForLiveDashboardRefresh(after: periodicVersion, card: card)
    XCTAssertGreaterThan(tabReturnVersion, periodicVersion)

    XCUIDevice.shared.press(.home)
    let background = XCTNSPredicateExpectation(
      predicate: NSPredicate(
        format: "state == %d OR state == %d",
        XCUIApplication.State.runningBackground.rawValue,
        XCUIApplication.State.runningBackgroundSuspended.rawValue), object: app)
    XCTAssertEqual(XCTWaiter.wait(for: [background], timeout: 8), .completed)
    try await Task.sleep(nanoseconds: 12_000_000_000)
    app.activate()
    let foregroundVersion = try await waitForLiveDashboardRefresh(
      after: tabReturnVersion, card: card)
    XCTAssertGreaterThan(foregroundVersion, tabReturnVersion)
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 读取原生后台服务卡片最近一次成功刷新版本，不读取或保存任何真实服务名称与内容。
  private func liveDashboardRefreshVersion(_ card: XCUIElement) throws -> Int {
    let raw = try XCTUnwrap(card.value as? String)
    return try XCTUnwrap(Int(raw))
  }

  /// 等待真实后台的下一次成功服务刷新，并返回卡片暴露的只增版本。
  private func waitForLiveDashboardRefresh(after previous: Int, card: XCUIElement) async throws
    -> Int
  {
    for _ in 0..<72 {
      try await Task.sleep(nanoseconds: 250_000_000)
      let current = try liveDashboardRefreshVersion(card)
      if current > previous { return current }
    }
    XCTFail("等待真实后台服务列表刷新超时。")
    return previous
  }

  /// 只存在于测试运行器内存中的输入，不保存主 Token、真实资料或服务端响应正文。
  private struct LiveBackendInput: Decodable {
    let username: String
    let password: String
    let nextPageIdentities: [String]
    let backendURL: String
    let workflowID: Int?
    let agentSessionID: String?
    let agentMessageID: String?
    let recognitionDirectory: String?
    let recognitionFileName: String?
    let recognitionTitle: String?
    let recognitionSeasonEpisode: String?
  }

  /// 真实文件识别只读取脚本创建的隔离文件，实际标题由同一后端预检结果提供。
  func testLiveBackendFileRecognitionDisplaysMedia() async throws {
    continueAfterFailure = false
    var input: LiveBackendInput? = try await readLiveBackendInput()
    let backend = try XCTUnwrap(URLComponents(string: try XCTUnwrap(input?.backendURL)))
    XCTAssertEqual(backend.scheme, "http")
    XCTAssertEqual(backend.host, "127.0.0.1")
    XCTAssertEqual(backend.port, 3001)
    let directory = try XCTUnwrap(input?.recognitionDirectory)
    let fileName = try XCTUnwrap(input?.recognitionFileName)
    let title = try XCTUnwrap(input?.recognitionTitle)
    let seasonEpisode = input?.recognitionSeasonEpisode ?? "S01E08"
    XCTAssertTrue(directory.hasPrefix("/Volumes/DISK/TmpBuild/moviepilot-u01-file-recognition/"))
    XCTAssertFalse(title.isEmpty)
    let app = XCUIApplication()
    defer {
      input = nil
      app.terminate()
    }
    app.launchArguments = arguments + ["-moviepilot.instance.selected.v1", ""]
    app.launch()
    let address = app.textFields["native-v2-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    tap(address, app: app)
    let clear = app.buttons["native-v2-clear-address"]
    if clear.exists { clear.tap() }
    address.typeText(try XCTUnwrap(input?.backendURL) + "\n")
    let username = app.textFields["native-v2-username"]
    XCTAssertTrue(username.waitForExistence(timeout: 15))
    tap(username, app: app)
    username.typeText(try XCTUnwrap(input?.username) + "\n")
    app.secureTextFields["native-v2-password"].typeText(try XCTUnwrap(input?.password) + "\n")
    input = nil
    dismissKeyboard(app)
    if app.switches["native-v2-remember-session"].value as? String == "1" {
      toggle("native-v2-remember-session", to: false, app: app)
    }
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("发现", app: app).waitForExistence(timeout: 30))
    dismissSystemPasswordSavePrompt(app)
    openLiveFileRecognitionDirectory(app, directory: directory)
    openFileRecognition(app, fileName: fileName)
    XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 30))
    XCTAssertTrue(app.staticTexts[seasonEpisode].waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["未识别到媒体信息，请检查文件命名或稍后重试。"].exists)
    XCTAssertEqual(app.webViews.count, 0)
    capture("native-file-recognition-live-result")
  }

  /// 从真实文件管理入口逐级进入外置隔离目录，先揭示惰性列表项再等待，不经深链冷重连。
  private func openLiveFileRecognitionDirectory(_ app: XCUIApplication, directory: String) {
    openOverflowItem("native-workspace-files", app: app)
    XCTAssertTrue(app.scrollViews["native-files-scroll"].waitForExistence(timeout: 15))
    tap(app.buttons["native-files-sort-menu"], app: app)
    tap(app.buttons["修改时间（最新优先）"], app: app)
    for segment in directory.split(separator: "/") {
      let clean = segment.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.prefix(
        24)
      let identifier = clean.isEmpty ? "item" : String(String.UnicodeScalarView(clean))
      let row = app.buttons["native-file-open-\(identifier)"]
      reveal(row, app: app)
      XCTAssertTrue(row.waitForExistence(timeout: 15))
      tap(row, app: app)
    }
  }

  /// 只编辑本次脚本创建的暂停手动工作流，脚本负责复读版本与图并删除临时记录。
  func testLiveBackendWorkflowBasicEdit() async throws {
    continueAfterFailure = false
    let input = try await readLiveBackendInput()
    let backend = try XCTUnwrap(URLComponents(string: input.backendURL))
    XCTAssertEqual(backend.scheme, "http")
    XCTAssertEqual(backend.host, "127.0.0.1")
    let workflowID = try XCTUnwrap(input.workflowID)
    let app = XCUIApplication()
    defer { app.terminate() }
    app.launchArguments = arguments + ["-moviepilot.instance.selected.v1", ""]
    app.launch()
    let address = app.textFields["native-v2-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    tap(address, app: app)
    let clear = app.buttons["native-v2-clear-address"]
    if clear.exists { clear.tap() }
    address.typeText(input.backendURL + "\n")
    let username = app.textFields["native-v2-username"]
    XCTAssertTrue(username.waitForExistence(timeout: 15))
    tap(username, app: app)
    username.typeText(input.username + "\n")
    app.secureTextFields["native-v2-password"].typeText(input.password + "\n")
    dismissKeyboard(app)
    if app.switches["native-v2-remember-session"].value as? String == "1" {
      toggle("native-v2-remember-session", to: false, app: app)
    }
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("更多", app: app).waitForExistence(timeout: 25))
    dismissSystemPasswordSavePrompt(app)
    openOverflowItem("native-workspace-workflows", viaTab: "发现", app: app)
    let card = app.descendants(matching: .any)["native-workflow-card-\(workflowID)"].firstMatch
    reveal(card, app: app)
    XCTAssertTrue(card.waitForExistence(timeout: 15))
    card.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.3)).press(forDuration: 1.1)
    tap(app.buttons["编辑工作流"], app: app)
    let description = app.textFields["native-workflow-editor-description"]
    XCTAssertTrue(description.waitForExistence(timeout: 20))
    let loaded = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: description)
    XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 20), .completed)
    replacePlainText(description, with: "MoviePilot native workflow edit accepted.", app: app)
    dismissKeyboard(app)
    tap(app.buttons["native-workflow-editor-save"], app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-workflows-feedback"].firstMatch.waitForExistence(
        timeout: 20))
    XCTAssertFalse(app.buttons["native-workflow-editor-save"].exists)
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 用真实服务验收设置读取与明确修改后的保存；运行脚本在内存备份并恢复原配置。
  func testLiveBackendSettingsLoadAndSave() async throws {
    continueAfterFailure = false
    let input = try await readLiveBackendInput()
    let backend = try XCTUnwrap(URLComponents(string: input.backendURL))
    XCTAssertEqual(backend.host, "127.0.0.1")
    let app = XCUIApplication()
    defer { app.terminate() }
    app.launchArguments = arguments + ["-moviepilot.instance.selected.v1", ""]
    app.launch()
    let address = app.textFields["native-v2-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    tap(address, app: app)
    let clear = app.buttons["native-v2-clear-address"]
    if clear.exists { clear.tap() }
    address.typeText(input.backendURL + "\n")
    let username = app.textFields["native-v2-username"]
    XCTAssertTrue(username.waitForExistence(timeout: 15))
    tap(username, app: app)
    username.typeText(input.username + "\n")
    app.secureTextFields["native-v2-password"].typeText(input.password + "\n")
    dismissKeyboard(app)
    if app.switches["native-v2-remember-session"].value as? String == "1" {
      toggle("native-v2-remember-session", to: false, app: app)
    }
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("更多", app: app).waitForExistence(timeout: 25))
    dismissSystemPasswordSavePrompt(app)
    openSettingsHub(app: app)

    let subscription = app.buttons["native-settings-subscribe-search"]
    if subscription.exists {
      tap(subscription, app: app)
      let rss = app.buttons["native-settings-rss-sites"]
      XCTAssertTrue(rss.waitForExistence(timeout: 25), "真实订阅设置必须完整读取成功")
      let save = app.buttons["native-settings-subscribe-save"]
      XCTAssertFalse(save.isEnabled)
      tap(rss, app: app)
      let site = app.buttons.matching(
        NSPredicate(format: "identifier BEGINSWITH %@", "native-settings-site-")
      ).firstMatch
      if site.waitForExistence(timeout: 8) {
        tap(site, app: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(save.isEnabled)
        tap(save, app: app)
        XCTAssertTrue(app.staticTexts["已保存订阅与搜索设置。"].waitForExistence(timeout: 20))
        XCTAssertFalse(save.isEnabled)
        attachLiveSettingsOutcome("订阅站点范围已通过真实页面修改并保存。")
      } else {
        app.navigationBars.buttons.firstMatch.tap()
        attachLiveSettingsOutcome("真实服务没有启用站点，订阅站点保存未执行；继续验收媒体源。")
      }
      app.navigationBars.buttons.firstMatch.tap()
    } else {
      attachLiveSettingsOutcome("真实服务策略未显示订阅搜索入口；继续验收媒体源。")
    }

    let mediaSources = app.buttons["native-settings-media-sources"]
    reveal(mediaSources, app: app)
    XCTAssertTrue(mediaSources.waitForExistence(timeout: 10))
    tap(mediaSources, app: app)
    let candidates = app.buttons.matching(
      NSPredicate(
        format: "label BEGINSWITH[c] %@ OR label BEGINSWITH[c] %@ OR label BEGINSWITH[c] %@",
        "TMDB", "TheMovieDb", "豆瓣"))
    let choice = candidates.firstMatch
    XCTAssertTrue(choice.waitForExistence(timeout: 25), "真实媒体源必须完整读取成功")
    let save = app.buttons["native-settings-media-source-save"]
    XCTAssertFalse(save.isEnabled)
    tap(choice, app: app)
    XCTAssertTrue(save.isEnabled)
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["已保存媒体数据源设置。"].waitForExistence(timeout: 20))
    XCTAssertFalse(save.isEnabled)
    XCTAssertEqual(app.webViews.count, 0)
    attachLiveSettingsOutcome("媒体源已通过真实页面修改并保存；原配置由验收脚本恢复并复读验证。")
  }

  /// 只记录操作是否执行，不把真实站点名、媒体偏好或账号资料写入附件。
  private func attachLiveSettingsOutcome(_ text: String) {
    let attachment = XCTAttachment(string: text)
    attachment.name = "settings-live-outcome"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// 用真实 UIKit 导航加载两个原生配置和 Vue 联邦插件，并避免保存用户数据截图。
  func testLivePluginFormsAndVueSheetTakeover() async throws {
    let input = try await readLiveBackendInput()
    let backend = try XCTUnwrap(URLComponents(string: input.backendURL))
    XCTAssertEqual(backend.scheme, "http")
    XCTAssertEqual(backend.host, "127.0.0.1")
    XCTAssertEqual(backend.path, "/")
    XCTAssertNil(backend.user)
    XCTAssertNil(backend.password)

    let app = XCUIApplication()
    defer { app.terminate() }
    app.launchArguments = arguments + ["-moviepilot.instance.selected.v1", ""]
    app.launch()
    let address = app.textFields["native-v2-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    tap(address, app: app)
    let clear = app.buttons["native-v2-clear-address"]
    if clear.exists { clear.tap() }
    address.typeText(input.backendURL + "\n")

    let username = app.textFields["native-v2-username"]
    XCTAssertTrue(username.waitForExistence(timeout: 15))
    tap(username, app: app)
    username.typeText(input.username + "\n")
    app.secureTextFields["native-v2-password"].typeText(input.password + "\n")
    dismissKeyboard(app)
    if app.switches["native-v2-remember-session"].value as? String == "1" {
      toggle("native-v2-remember-session", to: false, app: app)
    }
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("更多", app: app).waitForExistence(timeout: 20))
    XCTAssertEqual(app.webViews.count, 0)

    openOverflowItem("native-overflow-plugin-market", app: app)
    XCTAssertTrue(app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 15))

    if ProcessInfo.processInfo.environment["MOVIEPILOT_NATIVE_V2_LIVE_SCOPE"] == "dropdowns" {
      try await verifyLiveVuePluginDropdowns(app)
      return
    }

    let signInCard = app.descendants(matching: .any)[
      "native-installed-card-AutoSignIn"
    ].firstMatch
    reveal(signInCard, app: app)
    XCTAssertTrue(signInCard.waitForExistence(timeout: 12))
    tap(signInCard, app: app)
    XCTAssertTrue(app.scrollViews["native-plugin-page-scroll"].waitForExistence(timeout: 15))
    let tables = app.descendants(matching: .any).matching(identifier: "native-plugin-json-table")
    XCTAssertTrue(tables.firstMatch.waitForExistence(timeout: 20))
    XCTAssertEqual(tables.count, 2, "自动签到页应完整呈现后端两张站点状态表。")
    XCTAssertEqual(app.webViews.count, 0)
    app.navigationBars.buttons.firstMatch.tap()

    // 打开原生表单后核对实际 Cron 与多选站点控件；不写入服务端配置。
    reveal(signInCard, app: app)
    signInCard.press(forDuration: 1)
    let signInSettings = app.buttons["设置"].firstMatch
    XCTAssertTrue(signInSettings.waitForExistence(timeout: 8))
    tap(signInSettings, app: app)
    XCTAssertTrue(app.textFields["native-plugin-field-cron"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["native-plugin-cron-edit-cron"].exists)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-plugin-field-sign_sites"].exists)
    // 登录站点字段位于表单下方，需先滚动到可见区域再断言。
    let loginSites = app.descendants(matching: .any)["native-plugin-field-login_sites"]
    reveal(loginSites, app: app)
    XCTAssertTrue(loginSites.exists)
    XCTAssertTrue(app.buttons["native-plugin-form-save"].isEnabled)
    XCTAssertEqual(app.webViews.count, 0)
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 10))

    let refreshCard = app.descendants(matching: .any)[
      "native-installed-card-MediaServerRefresh"
    ].firstMatch
    reveal(refreshCard, app: app)
    XCTAssertTrue(refreshCard.waitForExistence(timeout: 12))
    tap(refreshCard, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-plugin-field-enabled"].firstMatch
        .waitForExistence(timeout: 12))
    XCTAssertTrue(app.textFields["native-plugin-field-delay"].exists)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-plugin-field-mediaservers"].exists)
    XCTAssertTrue(app.buttons["native-plugin-form-save"].isEnabled)
    app.navigationBars.buttons.firstMatch.tap()

    // 联邦插件默认通过本地预热运行时直接拉取远程分片并挂载，不依赖 3000 前端端口。
    let vuePlugin = app.descendants(matching: .any)[
      "native-installed-card-SubscribeAssistantEnhanced"
    ].firstMatch
    reveal(vuePlugin, app: app)
    XCTAssertTrue(vuePlugin.waitForExistence(timeout: 12))
    tap(vuePlugin, app: app)
    XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 25))
    XCTAssertTrue(
      app.descendants(matching: .any)["native-vue-local-runtime-ready"].waitForExistence(
        timeout: 25),
      "Vue 联邦插件本地预热运行时必须完成远程分片加载并挂载。")
    XCTAssertFalse(
      app.buttons["native-vue-plugin-sheet-close"].exists,
      "模块联邦插件自带退出按钮，App 不应重复渲染顶部关闭按钮。")
    let webView = app.webViews.firstMatch
    XCTAssertTrue(webView.exists)
    let pluginCloseBtn = webView.buttons.matching(
      NSPredicate(format: "label CONTAINS[c] %@ OR label == '×' OR label == '✕'", "关闭")
    ).firstMatch
    if pluginCloseBtn.waitForExistence(timeout: 5) {
      pluginCloseBtn.tap()
    } else {
      webView.swipeDown(velocity: .fast)
    }
    XCTAssertTrue(app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 12))
  }

  /// 在真实订阅助手中展开多选及单选菜单并取图，不选择选项或保存服务端配置。
  private func verifyLiveVuePluginDropdowns(_ app: XCUIApplication) async throws {
    continueAfterFailure = false
    let plugin = app.descendants(matching: .any)[
      "native-installed-card-SubscribeAssistantEnhanced"
    ].firstMatch
    reveal(plugin, app: app)
    XCTAssertTrue(plugin.waitForExistence(timeout: 12))
    tap(plugin, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-vue-local-runtime-ready"].waitForExistence(
        timeout: 30))
    // iOS 将图标分组入口映射为 Other，而不是浏览器中的 button。
    let groups = app.otherElements["选择配置分组"].firstMatch
    XCTAssertTrue(groups.waitForExistence(timeout: 10))
    tap(groups, app: app)
    let completion = app.staticTexts["订阅补全"].firstMatch
    XCTAssertTrue(completion.waitForExistence(timeout: 8))
    tap(completion, app: app)

    try tapLivePluginDropdown("暂停订阅补搜场景", app: app)
    // iOS 未向 XCTest 暴露 Teleport 选项；等待动画结束后通过实际画面验收菜单内容和材质。
    try await Task.sleep(nanoseconds: 800_000_000)
    capture("native-v2-live-plugin-dropdown-multiselect")

    tap(app.staticTexts["2. 暂停订阅补搜"], app: app)
    try tapLivePluginDropdown("补搜间隔（小时）", app: app)
    try await Task.sleep(nanoseconds: 800_000_000)
    capture("native-v2-live-plugin-dropdown-select")

    tap(app.staticTexts["2. 暂停订阅补搜"], app: app)
    // 关闭入口属于 WebView 页头，不使用后台原生列表的滚动视口判断其可见性。
    let close = app.webViews.firstMatch.buttons["关闭"].firstMatch
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    XCTAssertTrue(close.isHittable)
    close.tap()
    XCTAssertTrue(app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 10))
  }

  /// WKWebView 将只读选择框暴露为带 value 的 Other；按同一行标签与实际命中区域关联控件。
  private func tapLivePluginDropdown(_ title: String, app: XCUIApplication) throws {
    let label = app.staticTexts[title].firstMatch
    XCTAssertTrue(label.waitForExistence(timeout: 8))
    reveal(label, app: app)
    let labelFrame = label.frame
    let candidates = app.otherElements.matching(NSPredicate(format: "value != nil AND value != ''"))
      .allElementsBoundByIndex
    let control = try XCTUnwrap(
      candidates.first { element in
        let frame = element.frame
        return frame.minX >= labelFrame.maxX - 4
          && abs(frame.midY - labelFrame.midY) < 12
          && frame.height <= 44 && element.isHittable
      })
    tap(control, app: app)
  }

  /// 从隔离的一次性输入通道接收真实凭据，只保存在当前 UI 测试进程的内存。
  private func readLiveBackendInput() async throws -> LiveBackendInput {
    let environment = ProcessInfo.processInfo.environment
    guard let port = environment["MOVIEPILOT_NATIVE_V2_LIVE_INPUT_PORT"],
      let number = Int(port), (1024...65535).contains(number),
      let nonce = environment["MOVIEPILOT_NATIVE_V2_LIVE_NONCE"], nonce.count >= 32
    else { throw XCTSkip("仅由交互式本机验收脚本运行，不从文件或测试源码获取真实凭据。") }
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(number)/session-input")!)
    request.setValue(nonce, forHTTPHeaderField: "X-MoviePilot-Live-Test")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw XCTSkip("一次性本机输入已由另一项验收消费。")
    }
    return try JSONDecoder().decode(LiveBackendInput.self, from: data)
  }

  /// 通过真实登录和历史入口读取已有消息，不发送提问或修改服务端历史。
  func testLiveBackendAgentHistoryRestoresCanonicalMessages() async throws {
    continueAfterFailure = false
    let input = try await readLiveBackendInput()
    let sessionID = try XCTUnwrap(input.agentSessionID)
    let messageID = try XCTUnwrap(input.agentMessageID)
    let app = XCUIApplication()
    defer { app.terminate() }
    app.launchArguments =
      arguments + [
        "-moviepilot.instance.selected.v1", "", "-nativeV2.showFloatingAssistant", "YES",
      ]
    app.launch()
    let address = app.textFields["native-v2-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    tap(address, app: app)
    let clear = app.buttons["native-v2-clear-address"]
    if clear.exists { clear.tap() }
    address.typeText(input.backendURL + "\n")
    let username = app.textFields["native-v2-username"]
    XCTAssertTrue(username.waitForExistence(timeout: 15))
    tap(username, app: app)
    username.typeText(input.username + "\n")
    app.secureTextFields["native-v2-password"].typeText(input.password + "\n")
    dismissKeyboard(app)
    if app.switches["native-v2-remember-session"].value as? String == "1" {
      toggle("native-v2-remember-session", to: false, app: app)
    }
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("发现", app: app).waitForExistence(timeout: 30))
    dismissSystemPasswordSavePrompt(app)
    try await openAgentConversation(app)
    tap(app.buttons["native-agent-sessions"], app: app)
    let history = app.buttons["native-agent-session-\(sessionID)"]
    XCTAssertTrue(history.waitForExistence(timeout: 15))
    tap(history, app: app)
    let restored = app.descendants(matching: .any)["native-agent-message-\(messageID)"].firstMatch
    XCTAssertTrue(restored.waitForExistence(timeout: 20))
    XCTAssertFalse(app.staticTexts["读取会话记录失败。"].exists)
    XCTAssertTrue(app.textFields["native-agent-input"].isEnabled)
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 真实服务已有空会话可读为合法空闲；不伪造可见历史，也不发送消息或停止请求。
  func testLiveBackendAgentEmptyHistoryConfirmsIdle() async throws {
    continueAfterFailure = false
    let input = try await readLiveBackendInput()
    let sessionID = try XCTUnwrap(input.agentSessionID)
    let app = XCUIApplication()
    defer { app.terminate() }
    app.launchArguments =
      arguments + [
        "-moviepilot.instance.selected.v1", "", "-nativeV2.showFloatingAssistant", "YES",
      ]
    app.launch()
    let address = app.textFields["native-v2-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    tap(address, app: app)
    let clear = app.buttons["native-v2-clear-address"]
    if clear.exists { clear.tap() }
    address.typeText(input.backendURL + "\n")
    let username = app.textFields["native-v2-username"]
    XCTAssertTrue(username.waitForExistence(timeout: 15))
    tap(username, app: app)
    username.typeText(input.username + "\n")
    app.secureTextFields["native-v2-password"].typeText(input.password + "\n")
    dismissKeyboard(app)
    if app.switches["native-v2-remember-session"].value as? String == "1" {
      toggle("native-v2-remember-session", to: false, app: app)
    }
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("发现", app: app).waitForExistence(timeout: 30))
    dismissSystemPasswordSavePrompt(app)
    try await openAgentConversation(app)
    XCTAssertTrue(app.staticTexts["MoviePilot 智能助手"].waitForExistence(timeout: 20))
    try await selectAgentFixtureSession(sessionID, app: app)
    XCTAssertTrue(app.buttons["native-agent-sessions-close"].waitForNonExistence(timeout: 8))
    // 空历史没有消息节点可作为完成信号，给实际 GET 续体时间并由脚本核对真实只读响应。
    try await Task.sleep(for: .seconds(2))
    XCTAssertTrue(app.staticTexts["MoviePilot 智能助手"].exists)
    XCTAssertFalse(app.staticTexts["读取会话记录失败。"].exists)
    XCTAssertFalse(app.staticTexts["读取会话列表失败。"].exists)
    XCTAssertFalse(app.buttons["native-agent-stop"].exists)
    XCTAssertFalse(app.staticTexts["native-agent-processing-status"].exists)
    XCTAssertEqual(
      app.descendants(matching: .any).matching(
        NSPredicate(format: "identifier BEGINSWITH %@", "native-agent-message-")
      ).count, 0)
    XCTAssertTrue(app.textFields["native-agent-input"].isEnabled)
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 用真实 AgentPets 的舞台与渲染器验证弹窗往返；运行脚本负责恢复原有服务端选择。
  func testLiveAgentPetRestoresAfterDialogs() async throws {
    let input = try await readLiveBackendInput()
    let backend = try XCTUnwrap(URLComponents(string: input.backendURL))
    XCTAssertEqual(backend.scheme, "http")
    XCTAssertEqual(backend.host, "127.0.0.1")
    let app = XCUIApplication()
    defer { app.terminate() }
    app.launchArguments =
      arguments + [
        "-moviepilot.instance.selected.v1", "", "-nativeV2.showFloatingAssistant", "YES",
      ]
    app.launch()
    let address = app.textFields["native-v2-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    address.tap()
    let clear = app.buttons["native-v2-clear-address"]
    if clear.exists { clear.tap() }
    address.typeText(input.backendURL + "\n")
    let username = app.textFields["native-v2-username"]
    XCTAssertTrue(username.waitForExistence(timeout: 15))
    username.tap()
    username.typeText(input.username + "\n")
    app.secureTextFields["native-v2-password"].typeText(input.password + "\n")
    dismissKeyboard(app)
    if app.switches["native-v2-remember-session"].value as? String == "1" {
      toggle("native-v2-remember-session", to: false, app: app)
    }
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("发现", app: app).waitForExistence(timeout: 30))

    for name in ["放映猫", "小映"] {
      let current = app.buttons["native-agent-plugin-pet-stage"]
      let renderer = app.buttons["native-agent-plugin-pet-renderer"]
      if renderer.exists {
        renderer.tap()
      } else {
        XCTAssertTrue(current.waitForExistence(timeout: 25), "真实助手必须挂载完成")
        current.tap()
      }
      let picker = app.buttons["native-agent-pet-picker"]
      XCTAssertTrue(picker.waitForExistence(timeout: 10))
      picker.tap()
      let option = app.buttons["native-agent-pet-option-\(name)"]
      XCTAssertTrue(option.waitForExistence(timeout: 10))
      tap(option, app: app)
      app.buttons["保存"].tap()
      let close = app.buttons["native-agent-sheet-close"]
      XCTAssertTrue(close.waitForExistence(timeout: 10))
      close.tap()
      for _ in 0..<2 {
        let avatar = name == "放映猫" ? renderer : app.buttons["native-agent-plugin-pet-stage"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 20))
        let restored = XCTNSPredicateExpectation(
          predicate: NSPredicate(format: "hittable == true"), object: avatar)
        let result = await XCTWaiter.fulfillment(of: [restored], timeout: 10)
        XCTAssertEqual(result, .completed, "真实助手关闭弹窗后应恢复显示和点击：\(avatar.value ?? "")")
        XCTAssertFalse(app.buttons["native-agent-floating-mascot"].exists)
        avatar.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
      }
    }
  }

  /// 在受限主线程栈上验证 iPhone 登录和恢复会话时能构建底部标签及发现页。
  func testIPhoneLoginAndColdLaunchWithTabs() async throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else {
      throw XCTSkip("仅在 iPhone 模拟器验证底部标签。")
    }
    try await verifyLoginAndColdLaunchWithTabs()
  }

  /// 全权限 iPad 登录后与横竖屏冷启动均能构建完整侧栏。
  func testIPadLoginAndColdLaunchWithSidebarTabs() async throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else {
      throw XCTSkip("仅在 iPad 模拟器验证完整自适应侧栏。")
    }
    try await verifyLoginAndColdLaunchWithTabs()
  }

  /// 首次登录后用持久会话横竖屏冷启动，验证发现与我的能切换且无需重复登录。
  private func verifyLoginAndColdLaunchWithTabs() async throws {
    let app = try await signInToNativeBusiness()
    defer {
      XCUIDevice.shared.orientation = .portrait
      app.terminate()
    }
    XCTAssertTrue(app.buttons["native-discover-more-热门电影"].waitForExistence(timeout: 15))
    for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
      app.terminate()
      XCUIDevice.shared.orientation = orientation
      // 移除实例选择器的启动覆盖，让 App 通过持久化的会话完成真实冷启动恢复。
      app.launchArguments = arguments
      app.launch()
      XCTAssertTrue(app.buttons["native-discover-more-热门电影"].waitForExistence(timeout: 15))
      let mine = sidebarOrTabElement("我的", app: app)
      XCTAssertTrue(mine.waitForExistence(timeout: 8))
      mine.tap()
      XCTAssertTrue(app.scrollViews["native-dashboard-scroll"].waitForExistence(timeout: 12))
      let discover = sidebarOrTabElement("发现", app: app)
      XCTAssertTrue(discover.waitForExistence(timeout: 8))
      discover.tap()
      XCTAssertTrue(app.buttons["native-discover-more-热门电影"].waitForExistence(timeout: 12))
      XCTAssertEqual(app.webViews.count, 0)
    }
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/login/access-token"], 1)
  }

  /// 从发现栏打开全部、加载下一页并进入选中作品；图片只由当前服务代理。
  func testNativeDiscoverLoadsArtworkAndPaginatedDetail() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    let more = app.buttons["native-discover-more-热门电影"]
    XCTAssertTrue(more.waitForExistence(timeout: 12))
    try await waitForArtwork("a", minimum: 4)
    captureDiscoverScrollPhases(app, prefix: "native-v2-discover")
    // iPad 宽屏缓冲区可能已为首页横向栏目预取第二页；单独核验进入网格后的分页请求。
    let beforeGrid = try await stats()
    let previousSecondPageCount = beforeGrid["a"]?["discover:tmdb_movies:2"] ?? 0
    tap(more, app: app)
    let added = app.buttons["native-discover-grid-poster-themoviedb|113|电影"]
    for _ in 0..<6 where !added.exists { app.swipeUp() }
    XCTAssertTrue(added.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-discover-grid-load-more"].exists)
    capture("native-v2-discover-grid")
    tap(added, app: app)
    let title = app.staticTexts["native-media-detail-title"]
    XCTAssertTrue(title.waitForExistence(timeout: 10))
    XCTAssertEqual(title.label, "合成电影 113")
    capture("native-v2-discover-detail")
    XCTAssertEqual(app.webViews.count, 0)
    let counts = try await stats()
    XCTAssertEqual((counts["a"]?["discover:tmdb_movies:2"] ?? 0) - previousSecondPageCount, 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/media/113"], 1)
    XCTAssertGreaterThan(counts["a"]?["image-served"] ?? 0, 0)
    XCTAssertNil(counts["a"]?["image-auth-rejected"])
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// P3.4 完整媒体详情：验证入库徽标、显式订阅与二次确认取消、演职员推入人物页以及剧集分季订阅。
  func testNativeMediaDetailSubscribesAndNavigatesToPerson() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    let more = app.buttons["native-discover-more-热门电影"]
    XCTAssertTrue(more.waitForExistence(timeout: 12))
    tap(more, app: app)
    let movie113 = app.buttons["native-discover-grid-poster-themoviedb|113|电影"]
    for _ in 0..<6 where !movie113.exists { app.swipeUp() }
    XCTAssertTrue(movie113.waitForExistence(timeout: 10))
    tap(movie113, app: app)
    XCTAssertTrue(app.staticTexts["native-media-detail-title"].waitForExistence(timeout: 10))
    XCTAssertTrue(
      app.descendants(matching: .any)["native-media-detail-library-badge"].firstMatch
        .waitForExistence(timeout: 8))
    let subscribe = app.buttons["native-media-detail-subscribe"]
    XCTAssertTrue(subscribe.waitForExistence(timeout: 8))
    tap(subscribe, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-media-detail-feedback"].firstMatch
        .waitForExistence(timeout: 8))
    tap(subscribe, app: app)
    let confirmCancel = app.alerts["取消订阅"].buttons["取消订阅"]
    XCTAssertTrue(confirmCancel.waitForExistence(timeout: 8))
    confirmCancel.tap()
    let castButton = app.buttons["native-media-detail-cast-501"]
    reveal(castButton, app: app)
    XCTAssertTrue(castButton.waitForExistence(timeout: 8))
    tap(castButton, app: app)
    let personName = app.staticTexts["native-person-detail-name"]
    XCTAssertTrue(personName.waitForExistence(timeout: 10))
    XCTAssertEqual(personName.label, "合成主演")
    let tvWork = app.buttons["native-person-work-themoviedb|111|电视剧"]
    reveal(tvWork, app: app)
    XCTAssertTrue(tvWork.waitForExistence(timeout: 8))
    tap(tvWork, app: app)
    let seasonOne = app.buttons["native-media-detail-season-subscribe-1"]
    reveal(seasonOne, app: app)
    XCTAssertTrue(seasonOne.waitForExistence(timeout: 10))
    tap(seasonOne, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-media-detail-feedback"].firstMatch
        .waitForExistence(timeout: 8))
    XCTAssertEqual(app.webViews.count, 0)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/subscribe/"], 2)
    XCTAssertEqual(counts["a"]?["DELETE api/v1/subscribe/media/113"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/tmdb/person/501"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/tmdb/person/credits/501"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 真实编辑器首轮分类成功限速失败，第二轮只重试限速，预览确认后重新进入核对路径。
  func testNativeDownloadSettingsPartialRetryAndClassification() async throws {
    let app = try await signInToNativeBusiness(mode: "task-settings")
    defer { app.terminate() }
    openOverflowItem("native-workspace-downloads", app: app)
    let settings = app.buttons["native-download-settings-" + String(repeating: "a", count: 40)]
    let save = app.buttons["native-task-save"]
    let editor = app.scrollViews["native-task-editor"]
    let upload = app.textFields["native-task-upload_limit"]
    let category = app.textFields["native-task-category"]
    XCTAssertTrue(settings.waitForExistence(timeout: 12))
    tap(settings, app: app)
    XCTAssertTrue(upload.waitForExistence(timeout: 10))
    XCTAssertFalse(save.isEnabled)
    replacePlainText(upload, with: "48", app: app)
    dismissKeyboard(app)
    replacePlainText(category, with: "Drama", app: app)
    dismissKeyboard(app)
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["native-task-feedback"].waitForExistence(timeout: 8))
    XCTAssertEqual(upload.value as? String, "48")
    XCTAssertEqual(category.value as? String, "Drama")
    capture("task-partial-retry")
    tap(save, app: app)
    XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
    tap(settings, app: app)
    XCTAssertTrue(upload.waitForExistence(timeout: 10))
    XCTAssertEqual(upload.value as? String, "48")
    XCTAssertEqual(category.value as? String, "Drama")
    tap(app.buttons["native-task-preview"], app: app)
    let execute = app.buttons["native-task-execute"]
    XCTAssertTrue(execute.waitForExistence(timeout: 8))
    reveal(execute, app: app)
    let before = try await stats()
    XCTAssertNil(before["a"]?["task.execute"])
    capture("task-source-preview")
    execute.tap()
    XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
    tap(settings, app: app)
    let path = app.textFields["native-task-save_path"]
    XCTAssertTrue(path.waitForExistence(timeout: 10))
    XCTAssertEqual(path.value as? String, "/tv")
    XCTAssertFalse(save.isEnabled)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["task.patch"], 2)
    XCTAssertEqual(counts["a"]?["task.preview"], 1)
    XCTAssertEqual(counts["a"]?["task.execute"], 1)
    XCTAssertNil(counts["a"]?["task.invalid"])
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 通过正常界面切换实例语言，核对下载列表、设置弹窗和长按删除确认的文案。
  func testNativeDownloadsUsesInstanceLanguage() async throws {
    let app = try await signInToNativeBusiness(mode: "task-settings")
    defer { app.terminate() }
    openSettingsHub(app: app)
    let languageMenu = app.buttons["native-v2-language"]
    reveal(languageMenu, app: app)
    tap(languageMenu, app: app)
    tap(app.buttons["English"], app: app)

    let more = tabButton("More", app: app)
    XCTAssertTrue(more.waitForExistence(timeout: 10))
    tap(more, app: app)
    if !app.scrollViews["native-more-scroll"].waitForExistence(timeout: 2.5) {
      tap(more, app: app)
    }
    let entry = app.buttons["native-workspace-downloads"]
    reveal(entry, app: app)
    tap(entry, app: app)
    XCTAssertTrue(app.navigationBars["Downloading"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.buttons["native-downloads-filter-menu"].label, "Filter and sort")

    let hash = String(repeating: "a", count: 40)
    let settings = app.buttons["native-download-settings-" + hash]
    tap(settings, app: app)
    XCTAssertTrue(app.navigationBars["Task settings"].waitForExistence(timeout: 8))
    let upload = app.textFields["native-task-upload_limit"]
    XCTAssertTrue(upload.waitForExistence(timeout: 8))
    XCTAssertEqual(upload.label, "Upload limit")
    XCTAssertEqual(app.buttons["native-task-save"].label, "Save")
    capture("downloads-english-editor")
    tap(app.buttons["native-task-close"], app: app)

    let card = app.descendants(matching: .any)["native-download-card-" + hash].firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    card.press(forDuration: 0.8)
    tap(app.buttons["Delete task"], app: app)
    let dialog = app.alerts["Delete download task"]
    XCTAssertTrue(dialog.waitForExistence(timeout: 8))
    XCTAssertTrue(dialog.buttons["Delete task and files"].exists)
    XCTAssertTrue(dialog.buttons["Cancel"].exists)
    dialog.buttons["Cancel"].tap()
    let counts = try await stats()
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// P5.1 / P4.1 / P4.4：验证原生下载启停/确认删除、订阅筛选/暂停/确认删除与追剧日历切周，零 WebView。
  func testNativeDownloadsSubscriptionsAndCalendarFlows() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    openOverflowItem("native-workspace-subscriptions", viaTab: "发现", app: app)
    XCTAssertTrue(app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 10))
    let subTicks = app.descendants(matching: .any)["native-subscribe-ticks-702"].firstMatch
    XCTAssertTrue(subTicks.waitForExistence(timeout: 10))
    let tvCard = app.descendants(matching: .any)["native-subscribe-card-702"].firstMatch
    XCTAssertTrue(tvCard.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-subscribe-toggle-702"].exists)
    tvCard.press(forDuration: 1.0)
    let subToggle = app.buttons["暂停订阅"]
    XCTAssertTrue(subToggle.waitForExistence(timeout: 8))
    subToggle.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-subscriptions-feedback"].firstMatch
        .waitForExistence(timeout: 8))
    let subCard = app.descendants(matching: .any)["native-subscribe-card-701"].firstMatch
    XCTAssertTrue(subCard.waitForExistence(timeout: 8))
    subCard.press(forDuration: 1.0)
    let subDeleteMenu = app.buttons["取消订阅"]
    XCTAssertTrue(subDeleteMenu.waitForExistence(timeout: 8))
    subDeleteMenu.tap()
    let confirmSubDelete = app.alerts["取消订阅"].buttons["取消订阅"]
    XCTAssertTrue(confirmSubDelete.waitForExistence(timeout: 8))
    confirmSubDelete.tap()

    openOverflowItem("native-workspace-downloads", app: app)
    XCTAssertTrue(app.scrollViews["native-downloads-scroll"].waitForExistence(timeout: 10))
    let dlToggle = app.buttons["native-download-toggle-abc123def456"]
    XCTAssertTrue(dlToggle.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-download-delete-abc123def456"].exists)
    capture("native-v2-fixture-downloads")
    tap(dlToggle, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-downloads-feedback"].firstMatch
        .waitForExistence(timeout: 8))
    let dlCard = app.descendants(matching: .any)["native-download-card-abc123def456"].firstMatch
    XCTAssertTrue(dlCard.waitForExistence(timeout: 8))
    dlCard.press(forDuration: 1.0)
    let dlDeleteMenu = app.buttons["删除任务"]
    XCTAssertTrue(dlDeleteMenu.waitForExistence(timeout: 8))
    dlDeleteMenu.tap()
    let confirmDlDelete = app.alerts["删除下载任务"].buttons["删除任务与文件"]
    XCTAssertTrue(confirmDlDelete.waitForExistence(timeout: 8))
    confirmDlDelete.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-downloads-empty"].firstMatch
        .waitForExistence(timeout: 10))
    app.navigationBars.buttons.firstMatch.tap()

    openOverflowItem("native-workspace-calendar", viaTab: "发现", app: app)
    XCTAssertTrue(app.scrollViews["native-calendar-scroll"].waitForExistence(timeout: 10))
    let nextWeek = app.buttons["native-calendar-next-week"]
    XCTAssertTrue(nextWeek.waitForExistence(timeout: 8))
    tap(nextWeek, app: app)
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["PUT api/v1/subscribe/status/702"], 1)
    XCTAssertEqual(counts["a"]?["DELETE api/v1/subscribe/701"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/download/stop/abc123def456"], 1)
    XCTAssertEqual(counts["a"]?["DELETE api/v1/download/abc123def456"], 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/subscribe/calendar"] ?? 0, 2)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 验证周窗口内完整读取，续页失败后重试，并在切换到下一周时选择新周周日。
  func testNativeCalendarCompletesWeekPaginationAfterRetry() async throws {
    let app = try await signInToNativeBusiness(mode: "calendar-week-pages")
    defer { app.terminate() }
    openOverflowItem("native-workspace-calendar", app: app)
    let retry = app.buttons["native-calendar-retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    let before = try await stats()
    XCTAssertEqual(before["a"]?["calendar-week:page:1"], 1)
    XCTAssertEqual(before["a"]?["calendar-week:page:2"], 1)
    tap(retry, app: app)

    let days = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "native-calendar-day-"))
    let firstDay = days.firstMatch
    XCTAssertTrue(firstDay.waitForExistence(timeout: 8))
    let firstDate = firstDay.identifier.replacingOccurrences(of: "native-calendar-day-", with: "")
    tap(firstDay, app: app)
    let finalTitle = "合成日历第 101 条"
    let finalRow = app.descendants(matching: .any)[
      "native-calendar-entry-\(firstDate)|9801|\(finalTitle)"
    ].firstMatch
    XCTAssertTrue(finalRow.waitForExistence(timeout: 10))
    XCTAssertFalse(retry.exists)
    let afterRetry = try await stats()
    XCTAssertEqual(afterRetry["a"]?["calendar-week:page:1"], 2)
    XCTAssertEqual(afterRetry["a"]?["calendar-week:page:2"], 2)

    tap(app.buttons["native-calendar-next-week"], app: app)
    let changed = NSPredicate { _, _ in
      firstDay.exists && firstDay.identifier != "native-calendar-day-\(firstDate)"
    }
    await fulfillment(of: [expectation(for: changed, evaluatedWith: nil)], timeout: 10)
    let nextDate = firstDay.identifier.replacingOccurrences(of: "native-calendar-day-", with: "")
    let nextRow = app.descendants(matching: .any)[
      "native-calendar-entry-\(nextDate)|9801|\(finalTitle)"
    ].firstMatch
    XCTAssertTrue(nextRow.waitForExistence(timeout: 10))
    XCTAssertFalse(finalRow.exists)
    let afterNextWeek = try await stats()
    XCTAssertEqual(afterNextWeek["a"]?["calendar-week:page:1"], 3)
    XCTAssertEqual(afterNextWeek["a"]?["calendar-week:page:2"], 3)
    XCTAssertEqual(afterNextWeek["unexpected"], [:])
    capture("native-calendar-week-page-101")
  }

  /// 验证卡片真实排期、下拉刷新及完整长按菜单，并通过菜单打开规则编辑页。
  func testNativeSubscriptionAirTimeAndLongPressMenu() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    tap(tabButton("订阅", app: app), app: app)
    let scroll = app.scrollViews["native-subscriptions-scroll"]
    XCTAssertTrue(scroll.waitForExistence(timeout: 10))
    let movieTime = app.descendants(matching: .any)["native-subscribe-airtime-701"].firstMatch
    let tvTime = app.descendants(matching: .any)["native-subscribe-airtime-702"].firstMatch
    XCTAssertTrue(movieTime.waitForExistence(timeout: 10))
    XCTAssertTrue(tvTime.waitForExistence(timeout: 10))
    let loaded = NSPredicate { _, _ in
      movieTime.label.contains("已上映") && tvTime.label.contains("第10集")
    }
    let loadedExpectation = expectation(for: loaded, evaluatedWith: nil)
    await fulfillment(of: [loadedExpectation], timeout: 15)
    XCTAssertTrue(tvTime.label.contains("3天后"))
    for kind in ["toggle", "edit", "files"] {
      XCTAssertFalse(app.buttons["native-subscribe-\(kind)-702"].exists)
    }
    capture("native-subscribe-airtime-passed-upcoming")
    let beforeRefresh = try await stats()
    // 明确从正文内部慢拉并停留，避免系统快捷 swipe 在短列表上只产生轻微回弹。
    let pullStart = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.35))
    let pullEnd = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.85))
    pullStart.press(
      forDuration: 0.05, thenDragTo: pullEnd, withVelocity: .slow, thenHoldForDuration: 0.5)
    let previousTVCount = beforeRefresh["a"]?["GET api/v1/tmdb/111/1"] ?? 0
    let previousMovieCount = beforeRefresh["a"]?["GET api/v1/media/101"] ?? 0
    let deadline = Date().addingTimeInterval(12)
    var counts = try await stats()
    while ((counts["a"]?["GET api/v1/tmdb/111/1"] ?? 0) <= previousTVCount
      || (counts["a"]?["GET api/v1/media/101"] ?? 0) <= previousMovieCount)
      && Date() < deadline
    {
      try await Task.sleep(for: .milliseconds(300))
      counts = try await stats()
    }
    XCTAssertGreaterThan(counts["a"]?["GET api/v1/tmdb/111/1"] ?? 0, previousTVCount)
    XCTAssertGreaterThan(counts["a"]?["GET api/v1/media/101"] ?? 0, previousMovieCount)
    let card = app.descendants(matching: .any)["native-subscribe-card-702"].firstMatch
    card.press(forDuration: 1.0)
    for title in ["立即搜索", "文件详情", "媒体详情", "编辑订阅规则", "暂停订阅", "取消订阅"] {
      XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5), title)
    }
    capture("native-subscribe-airtime-menu")
    app.buttons["编辑订阅规则"].tap()
    XCTAssertTrue(app.scrollViews["native-subscribe-editor-scroll"].waitForExistence(timeout: 10))
    let finalCounts = try await stats()
    XCTAssertEqual(finalCounts["unexpected"], [:])
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 验证订阅页默认隐藏搜索框与筛选按钮，向下拉后同时展开搜索框及右侧筛选菜单。
  func testNativeSubscriptionsPullDownSearchAndFilterBar() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    tap(tabButton("订阅", app: app), app: app)
    let subScroll = app.scrollViews["native-subscriptions-scroll"]
    XCTAssertTrue(subScroll.waitForExistence(timeout: 10))
    let firstCard = app.descendants(matching: .any)["native-subscribe-card-701"].firstMatch
    XCTAssertTrue(firstCard.waitForExistence(timeout: 10))

    // 默认状态不显示搜索框与右侧筛选按钮
    let searchField = app.textFields["native-subscriptions-search"]
    let filterMenu = app.buttons["native-subscriptions-filter-menu"]
    XCTAssertFalse(searchField.exists)
    XCTAssertFalse(filterMenu.exists)
    capture("native-subscriptions-pull-search-default")

    // 向下轻拉后同时出现搜索框及右侧筛选按钮
    let start = subScroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
    let end = subScroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
    start.press(forDuration: 0.05, thenDragTo: end)

    XCTAssertTrue(searchField.waitForExistence(timeout: 6))
    XCTAssertTrue(filterMenu.waitForExistence(timeout: 6))
    capture("native-subscriptions-pull-search-revealed")

    // 右侧筛选按钮正常展开状态过滤与排序菜单
    tap(filterMenu, app: app)
    let progressSort = app.buttons["完成进度"]
    XCTAssertTrue(progressSort.waitForExistence(timeout: 6))
    progressSort.tap()
    XCTAssertTrue(searchField.waitForExistence(timeout: 6))
    XCTAssertTrue(filterMenu.waitForExistence(timeout: 6))
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 订阅列表失败展示明确安全原因，重试后接受超过旧版 4 MB 上限的有效响应。
  func testNativeSubscriptionsFailureReasonAndLargePayload() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "subscribe-failed")
    defer { app.terminate() }

    openOverflowItem("native-workspace-subscriptions", app: app)
    XCTAssertTrue(app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 10))
    let reason = app.descendants(matching: .any)["native-subscriptions-failure-reason"]
      .firstMatch
    XCTAssertTrue(reason.waitForExistence(timeout: 10))
    XCTAssertEqual(reason.label, "服务暂时不可用，请稍后重试。")
    let retry = app.buttons["native-subscriptions-retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 5))

    try await configure("a", mode: "subscribe-large-body")
    tap(retry, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-subscribe-card-702"].firstMatch
        .waitForExistence(timeout: 20))
    XCTAssertFalse(reason.exists)
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/subscribe"] ?? 0, 2)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// P3.3b：验证详情页直达资源搜索、免费/画质过滤、确认弹窗取消及显式单次提交下载，零 WebView。
  func testNativeResourceSearchAndDownloadConfirmation() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    let more = app.buttons["native-discover-more-热门电影"]
    XCTAssertTrue(more.waitForExistence(timeout: 12))
    tap(more, app: app)
    let movie113 = app.buttons["native-discover-grid-poster-themoviedb|113|电影"]
    for _ in 0..<6 where !movie113.exists { app.swipeUp() }
    XCTAssertTrue(movie113.waitForExistence(timeout: 10))
    tap(movie113, app: app)
    let searchBtn = app.buttons["native-media-detail-search-resources"]
    XCTAssertTrue(searchBtn.waitForExistence(timeout: 12))
    tap(searchBtn, app: app)
    XCTAssertTrue(app.scrollViews["native-resource-search-scroll"].waitForExistence(timeout: 10))
    let freeFilter = app.buttons["native-resource-filter-免费"]
    XCTAssertTrue(freeFilter.waitForExistence(timeout: 10))
    tap(freeFilter, app: app)
    let dlBtn = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH 'native-resource-download-'")
    ).firstMatch
    XCTAssertTrue(dlBtn.waitForExistence(timeout: 10))
    tap(dlBtn, app: app)
    let cancelBtn = app.buttons["native-download-confirm-cancel"]
    XCTAssertTrue(cancelBtn.waitForExistence(timeout: 8))
    cancelBtn.tap()
    tap(dlBtn, app: app)
    let submitBtn = app.buttons["native-download-confirm-submit"]
    XCTAssertTrue(submitBtn.waitForExistence(timeout: 8))
    submitBtn.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-resource-feedback"].firstMatch
        .waitForExistence(timeout: 10))
    XCTAssertEqual(app.webViews.count, 0)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/search/media/113/stream"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/download/add"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 验证资源搜索页多选菜单勾选后保持展开可连续勾选且全部勾选项同时保留，互斥项与清空项仍点选即收起，零 WebView。
  func testNativeResourceMultiSelectMenusStayOpen() async throws {
    guard #available(iOS 16.4, *) else {
      throw XCTSkip("iOS 16.4 以下系统菜单不支持点选后保持展开，沿用点选即收起")
    }
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openOverflowItem("native-workspace-resources", app: app)
    XCTAssertTrue(app.scrollViews["native-resource-search-scroll"].waitForExistence(timeout: 15))
    let outsideMenu = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))

    let sitesMenu = app.buttons["native-resource-search-sites"]
    XCTAssertTrue(sitesMenu.waitForExistence(timeout: 10))
    sitesMenu.tap()
    let siteOptions = try tapEveryMenuOption(prefix: "native-resource-search-site-", app: app)
    let expectedScope =
      siteOptions.count == 1 ? String(siteOptions[0].label.prefix(6)) : "\(siteOptions.count)站"
    capture("native-v2-fixture-resource-site-menu-multi-select")
    outsideMenu.tap()
    XCTAssertTrue(siteOptions[0].waitForNonExistence(timeout: 5), "点选菜单外应收起菜单")
    XCTAssertTrue(sitesMenu.label.contains(expectedScope), "全部勾选站点应同时保留")
    sitesMenu.tap()
    XCTAssertTrue(siteOptions[0].waitForExistence(timeout: 5))
    app.buttons["全部站点"].tap()
    XCTAssertTrue(siteOptions[0].waitForNonExistence(timeout: 5), "互斥项点选后菜单应收起")

    let resolutionMenu = app.buttons["native-resource-facet-分辨率"]
    XCTAssertTrue(resolutionMenu.waitForExistence(timeout: 10))
    // 大字号窄屏下胶囊可能位于横向筛选条屏外，先横向滑入可视区域再点选。
    for _ in 0..<4 where !resolutionMenu.isHittable {
      app.scrollViews["native-resource-facet-bar"].swipeLeft()
    }
    resolutionMenu.tap()
    let facetOptions = try tapEveryMenuOption(prefix: "native-resource-facet-分辨率-", app: app)
    capture("native-v2-fixture-resource-facet-menu-multi-select")
    XCTAssertTrue(resolutionMenu.label.contains("\(facetOptions.count)"), "全部勾选项应同时保留")
    app.buttons["清空分辨率"].tap()
    XCTAssertTrue(facetOptions[0].waitForNonExistence(timeout: 5), "清空项点选后菜单应收起")
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 依次点选已展开菜单内全部多选项，每次点选后菜单都必须保持展开；返回这些菜单项供后续断言。
  private func tapEveryMenuOption(prefix: String, app: XCUIApplication) throws -> [XCUIElement] {
    let query = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    XCTAssertTrue(query.firstMatch.waitForExistence(timeout: 5))
    let options = query.allElementsBoundByIndex.map { app.buttons[$0.identifier] }
    for option in try XCTUnwrap(options.isEmpty ? nil : options) {
      option.tap()
      let dismissed = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "exists == false"), object: option)
      XCTAssertEqual(
        XCTWaiter.wait(for: [dismissed], timeout: 1.5), .timedOut, "多选项点选后菜单应保持展开")
    }
    return options
  }

  /// P5.3 / P6.1 / P6.4：验证原生整理历史展开/确认删除、站点连通测试与消息中心分类过滤，零 WebView。
  func testNativeHistorySitesAndMessagesFlows() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    openOverflowItem("native-workspace-history", viaTab: "发现", app: app)
    XCTAssertTrue(app.scrollViews["native-history-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.textFields["native-history-search-field"].waitForExistence(timeout: 8))
    let queueBtn = app.buttons["native-history-queue"]
    XCTAssertTrue(queueBtn.waitForExistence(timeout: 8))
    queueBtn.tap()
    XCTAssertTrue(app.scrollViews["native-transfer-queue-scroll"].waitForExistence(timeout: 10))
    app.buttons["native-transfer-queue-close"].tap()
    let expandBtn = app.buttons["native-history-expand-801"]
    XCTAssertTrue(expandBtn.waitForExistence(timeout: 10))
    tap(expandBtn, app: app)
    XCTAssertFalse(app.buttons["native-history-delete-801"].exists)
    expandBtn.press(forDuration: 1.0)
    let deleteMenu = app.buttons["删除整理记录"]
    XCTAssertTrue(deleteMenu.waitForExistence(timeout: 8))
    deleteMenu.tap()
    let confirmDelete = app.alerts["删除整理记录"].buttons["仅删除记录"]
    XCTAssertTrue(confirmDelete.waitForExistence(timeout: 8))
    confirmDelete.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-history-feedback"].firstMatch
        .waitForExistence(timeout: 8))
    app.navigationBars.buttons.firstMatch.tap()

    // 站点管理已迁入「更多 -> 系统」分组
    tap(tabButton("更多", app: app), app: app)
    let sitesEntry = app.buttons["native-workspace-sites"]
    reveal(sitesEntry, app: app)
    XCTAssertTrue(sitesEntry.waitForExistence(timeout: 10))
    tap(sitesEntry, app: app)
    XCTAssertTrue(app.scrollViews["native-sites-scroll"].waitForExistence(timeout: 10))
    let testSiteBtn = app.buttons["native-site-test-3"]
    XCTAssertTrue(testSiteBtn.waitForExistence(timeout: 10))
    tap(testSiteBtn, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-site-test-passed"].firstMatch
        .waitForExistence(timeout: 10))
    app.navigationBars.buttons.firstMatch.tap()

    // 消息中心位于「我的」仪表盘右上角
    tap(tabButton("我的", app: app), app: app)
    let msgEntry = app.buttons["native-dashboard-messages-btn"]
    XCTAssertTrue(msgEntry.waitForExistence(timeout: 10))
    msgEntry.tap()
    XCTAssertTrue(app.scrollViews["native-messages-scroll"].waitForExistence(timeout: 10))
    let subFilter = app.buttons["native-messages-filter-订阅"]
    XCTAssertTrue(subFilter.waitForExistence(timeout: 10))
    tap(subFilter, app: app)
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["DELETE api/v1/history/transfer"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/site/test/3"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/message/web"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 首批没有订阅时能继续查找，失败按原页重试，重复批次仍可进入第三页。
  func testNativeMessageCategoryCanReadOlderPages() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "message-pages")
    defer { app.terminate() }
    tap(tabButton("我的", app: app), app: app)
    tap(app.buttons["native-dashboard-messages-btn"], app: app)
    tap(app.buttons["native-messages-filter-订阅"], app: app)
    let more = app.buttons["native-messages-next-page"]
    let partialEmpty = app.staticTexts["已载入的消息中暂无匹配"]
    XCTAssertTrue(partialEmpty.waitForExistence(timeout: 10))
    XCTAssertTrue(more.exists)
    capture("messages-filter-load-older")
    tap(more, app: app)
    let retry = app.buttons.matching(identifier: "native-messages-next-page")
      .matching(NSPredicate(format: "label == %@", "读取失败，重试")).firstMatch
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    tap(retry, app: app)
    let older = app.buttons.matching(identifier: "native-messages-next-page")
      .matching(NSPredicate(format: "label == %@", "查看更早消息")).firstMatch
    XCTAssertTrue(older.waitForExistence(timeout: 10))
    XCTAssertTrue(partialEmpty.exists)
    tap(older, app: app)
    let result = app.staticTexts["第三页的合成订阅"]
    XCTAssertTrue(result.waitForExistence(timeout: 10))
    XCTAssertFalse(more.exists)
    capture("messages-filter-third-page")
    tap(app.buttons["native-messages-filter-下载"], app: app)
    XCTAssertTrue(app.staticTexts["暂无通知消息"].waitForExistence(timeout: 5))
    XCTAssertFalse(more.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["messages:page:1"], 1)
    XCTAssertEqual(counts["a"]?["messages:page:2"], 2)
    XCTAssertEqual(counts["a"]?["messages:page:3"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 同类型双实例通过真实控件切换，旧深链取首项且保留路径，删除不跨大小写不同的账号 ID。
  func testNativeStorageInstancesAndLegacyDeepLink() async throws {
    guard #available(iOS 16.4, *) else {
      throw XCTSkip("URL 自动化入口需要 iOS 16.4；产品文件管理仍支持 iOS 16.0。")
    }
    let app = try await signInToNativeBusiness(mode: "storage-instances")
    defer { app.terminate() }
    // 与现有深链验收一致，URL 重连时不再注入清空当前服务的启动参数。
    app.launchArguments = arguments
    app.open(URL(string: "moviepilot://files?storage=smb&path=/media/")!)
    XCTAssertTrue(app.buttons["native-file-open-clipmkv"].waitForExistence(timeout: 15))
    let storageMenu = app.buttons["native-files-storage-menu"]
    XCTAssertTrue(storageMenu.label.contains("家庭 SMB"))
    tap(app.buttons["native-files-up"], app: app)
    XCTAssertTrue(app.buttons["native-file-open-samplemkv"].waitForExistence(timeout: 10))
    tap(storageMenu, app: app)
    tap(app.buttons["工作 SMB"], app: app)
    let sample = app.buttons["native-file-open-samplemkv"]
    XCTAssertTrue(sample.waitForExistence(timeout: 10))
    XCTAssertTrue(storageMenu.label.contains("工作 SMB"))
    sample.press(forDuration: 1)
    tap(app.buttons["删除"], app: app)
    tap(app.alerts["删除项目"].buttons["确认删除"], app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-files-feedback"].firstMatch.waitForExistence(
        timeout: 8))
    capture("native-storage-work-deleted")
    tap(storageMenu, app: app)
    tap(app.buttons["家庭 SMB"], app: app)
    XCTAssertTrue(sample.waitForExistence(timeout: 10))
    XCTAssertFalse(app.descendants(matching: .any)["native-files-feedback"].firstMatch.exists)
    capture("native-storage-home-preserved")
    XCTAssertEqual(app.webViews.count, 0)
    let counts = try await stats()
    XCTAssertGreaterThanOrEqual(counts["a"]?["STORAGE PATH account-SMB-a /media/"] ?? 0, 1)
    XCTAssertEqual(counts["a"]?["STORAGE api/v1/storage/delete account-SMB-A"], 1)
    XCTAssertNil(counts["a"]?["STORAGE api/v1/storage/delete account-SMB-a"])
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 真实目录菜单按完整路径识别旧分类，切换类型后保存新 ID，重开后明确清空。
  func testNativeDirectoryClassificationReadback() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    let directories = app.buttons["native-settings-hub-directories"]
    reveal(directories, app: app)
    tap(directories, app: app)
    let row = app.buttons["native-directory-row-0"]
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-directory-options"].exists)
    XCTAssertFalse(app.buttons["native-directory-classification"].exists)
    XCTAssertTrue(app.buttons["native-directory-scraping"].exists)
    tap(row, app: app)
    let type = app.buttons["directory-media-type"]
    let category = app.buttons["directory-media-category"]
    XCTAssertTrue(category.waitForExistence(timeout: 10))
    XCTAssertTrue(category.label.contains("院线"))
    tap(type, app: app)
    app.buttons["电视剧"].tap()
    XCTAssertTrue(category.label.contains("全部"))
    tap(category, app: app)
    XCTAssertFalse(app.buttons["院线"].exists)
    XCTAssertFalse(app.buttons["已停用"].exists)
    app.buttons["国产剧"].tap()
    capture("directory-category")
    let save = app.navigationBars.buttons["保存"]
    tap(save, app: app)
    XCTAssertTrue(category.waitForNonExistence(timeout: 10))
    var snapshot = try await settingsWriteSnapshot()
    let updated = try XCTUnwrap((snapshot.values["Directories"] as? [[String: Any]])?.first)
    XCTAssertEqual(updated["media_category_id"] as? String, "TV.Chinese")
    XCTAssertEqual(updated["media_category"] as? String, "国产剧")
    XCTAssertEqual(updated["media_type"] as? String, "电视剧")
    XCTAssertEqual((updated["extension"] as? [String: Any])?["size"] as? Int, 9_007_199_254_740_993)
    tap(row, app: app)
    XCTAssertTrue(category.waitForExistence(timeout: 10))
    XCTAssertTrue(category.label.contains("国产剧"))
    tap(category, app: app)
    app.buttons["全部"].tap()
    tap(save, app: app)
    XCTAssertTrue(category.waitForNonExistence(timeout: 10))
    snapshot = try await settingsWriteSnapshot()
    let cleared = try XCTUnwrap((snapshot.values["Directories"] as? [[String: Any]])?.first)
    XCTAssertNil(cleared["media_category_id"] as? String)
    XCTAssertNil(cleared["media_category"] as? String)
    XCTAssertEqual(snapshot.writes.count, 2)
    let counts = try await stats()
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 原生目录编辑使用精确大小写身份，跨账号时不会继续提交链接方式。
  func testNativeStorageDirectoryInstances() async throws {
    let app = try await signInToNativeBusiness(mode: "storage-instances")
    defer { app.terminate() }
    openSettingsHub(app: app)
    let directories = app.buttons["native-settings-hub-directories"]
    reveal(directories, app: app)
    tap(directories, app: app)
    let add = app.buttons["native-sysmod-directory-add"]
    XCTAssertTrue(add.waitForExistence(timeout: 10))
    tap(add, app: app)
    let createDirectory = app.buttons["新增目录"]
    XCTAssertTrue(createDirectory.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["新增存储"].exists)
    // 菜单已在前台，滚动底层目录页会关闭菜单。
    XCTAssertTrue(createDirectory.isHittable)
    createDirectory.tap()
    let name = app.textFields["例如：电影主目录"]
    XCTAssertTrue(name.waitForExistence(timeout: 8))
    tap(name, app: app)
    name.typeText("Storage instances directory\n")
    dismissKeyboard(app)
    tap(app.buttons["native-directory-source-account-SMB-A"], app: app)
    let target = app.buttons["native-directory-target-account-SMB-a"]
    let editor = app.scrollViews["native-directory-editor-scroll"]
    XCTAssertTrue(editor.waitForExistence(timeout: 8))
    for _ in 0..<8 {
      if target.exists && target.isHittable { break }
      editor.swipeUp()
    }
    XCTAssertTrue(target.exists && target.isHittable)
    tap(target, app: app)
    let transfer = app.buttons["directory-transfer-mode"]
    XCTAssertTrue(transfer.waitForExistence(timeout: 8))
    XCTAssertTrue(transfer.label.contains("复制"))
    tap(transfer, app: app)
    XCTAssertTrue(app.buttons["不整理"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["移动"].exists)
    XCTAssertFalse(app.buttons["硬链接"].exists)
    app.buttons["复制"].tap()
    capture("native-storage-directory-accounts")
    tap(app.navigationBars.buttons["保存"], app: app)
    XCTAssertTrue(app.staticTexts["Storage instances directory"].waitForExistence(timeout: 10))
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["DIRECTORY account-SMB-A|account-SMB-a|copy"], 1)
    XCTAssertGreaterThan(counts["a"]?["TRANSFERS account-SMB-A"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["TRANSFERS account-SMB-a"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 正式统一信封必须经真实文件菜单展示媒体名与当前季集，不能静默变成未识别。
  func testNativeFileRecognitionDisplaysEnvelopeMedia() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "file-recognition")
    defer { app.terminate() }
    openOverflowItem("native-workspace-files", viaTab: "发现", app: app)
    openFileRecognition(app, fileName: "sample.mkv")
    XCTAssertTrue(app.staticTexts["合成识别剧集"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.staticTexts["S01E08"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["2160p"].exists)
    XCTAssertFalse(app.staticTexts["未识别到媒体信息，请检查文件命名或稍后重试。"].exists)
    capture("native-file-recognition-envelope-success")
    try await assertFileRecognitionRequest(app)
  }

  /// 合法空 Context 保持明确未识别反馈，不伪造文件名为识别成功的媒体标题。
  func testNativeFileRecognitionEmptyContextShowsNoMatch() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "file-recognition-empty")
    defer { app.terminate() }
    openOverflowItem("native-workspace-files", viaTab: "发现", app: app)
    openFileRecognition(app, fileName: "sample.mkv")
    XCTAssertTrue(
      app.staticTexts["未识别到媒体信息，请检查文件命名或稍后重试。"].waitForExistence(timeout: 15))
    XCTAssertFalse(app.staticTexts["合成识别剧集"].exists)
    capture("native-file-recognition-empty")
    try await assertFileRecognitionRequest(app)
  }

  /// HTTP 200 的业务拒绝必须展示脱敏失败提示，与合法未匹配结果区分。
  func testNativeFileRecognitionBusinessFailureShowsFailure() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "file-recognition-rejected")
    defer { app.terminate() }
    openOverflowItem("native-workspace-files", viaTab: "发现", app: app)
    openFileRecognition(app, fileName: "sample.mkv")
    let failure = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "识别失败：")
    ).firstMatch
    XCTAssertTrue(failure.waitForExistence(timeout: 15))
    XCTAssertFalse(app.staticTexts["未识别到媒体信息，请检查文件命名或稍后重试。"].exists)
    XCTAssertFalse(app.staticTexts["合成识别剧集"].exists)
    capture("native-file-recognition-business-failure")
    try await assertFileRecognitionRequest(app)
  }

  /// 通过该行原生更多操作菜单触发识别，保持单文件路径且不触发播放。
  private func openFileRecognition(_ app: XCUIApplication, fileName: String) {
    XCTAssertTrue(app.scrollViews["native-files-scroll"].waitForExistence(timeout: 15))
    let scalars = fileName.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.prefix(
      24)
    let identifier = String(String.UnicodeScalarView(scalars))
    let row = app.buttons["native-file-open-\(identifier)"]
    XCTAssertTrue(row.waitForExistence(timeout: 15))
    reveal(row, app: app)
    tap(app.buttons["native-file-actions-\(identifier)"], app: app)
    tap(app.buttons["识别"], app: app)
    XCTAssertTrue(app.navigationBars["识别媒体信息"].waitForExistence(timeout: 15))
  }

  /// 单次点击只读取一次后端识别，不发生前端兜底或其它意外请求。
  private func assertFileRecognitionRequest(_ app: XCUIApplication) async throws {
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/media/recognize_file"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 从系统 Files 读取有效原盘并跳转到光盘章节，再验证无效镜像反馈。
  func testNativeBluRayDiscFromFiles() async throws {
    guard ProcessInfo.processInfo.environment["MOVIEPILOT_BLURAY_FIXTURE"] == "1" else {
      throw XCTSkip("需要安装 Disc Fixture 的专用模拟器。")
    }
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    openOverflowItem("native-workspace-files", viaTab: "发现", app: app)
    tap(app.buttons["native-files-storage-menu"], app: app)
    tap(app.buttons["蓝光光盘"].firstMatch, app: app)
    let pickerButton = app.buttons["native-bluray-select-iso"]
    XCTAssertTrue(pickerButton.waitForExistence(timeout: 10))

    pickTestFile("Native-Disc.iso", pickerButton: pickerButton, app: app)
    let playlist = app.buttons["native-bluray-playlist-0"]
    XCTAssertTrue(playlist.waitForExistence(timeout: 10), app.debugDescription)
    capture("disc-playlists")
    tap(playlist, app: app)
    let close = app.buttons["video-playback-close"].firstMatch
    XCTAssertTrue(close.waitForExistence(timeout: 12))
    let pause = app.buttons["暂停"].firstMatch
    XCTAssertTrue(pause.waitForExistence(timeout: 8))
    pause.tap()
    XCTAssertTrue(app.buttons["播放"].firstMatch.waitForExistence(timeout: 5))
    let duration = app.descendants(matching: .any)["playback-duration"].firstMatch
    XCTAssertTrue(duration.waitForExistence(timeout: 6), app.debugDescription)
    XCTAssertEqual(duration.label, "00:12")
    let chapter = app.buttons["playback-chapter-8000"]
    let chapterReady = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == true AND enabled == true AND hittable == true"),
      object: chapter)
    let chapterAvailability = await XCTWaiter.fulfillment(of: [chapterReady], timeout: 8)
    XCTAssertEqual(chapterAvailability, .completed, app.debugDescription)
    chapter.tap()
    let elapsed = app.staticTexts["playback-elapsed"].firstMatch
    let chapterTime = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label IN %@", ["00:07", "00:08", "00:09"]), object: elapsed)
    let chapterResult = await XCTWaiter.fulfillment(of: [chapterTime], timeout: 5)
    XCTAssertEqual(chapterResult, .completed, app.debugDescription)
    capture("disc-chapter-8s")
    close.tap()

    XCTAssertTrue(pickerButton.waitForExistence(timeout: 10))
    pickTestFile("Native-Broken-Disc.iso", pickerButton: pickerButton, app: app)
    XCTAssertTrue(
      app.staticTexts["无法读取蓝光光盘，请检查文件或文件夹。"].waitForExistence(timeout: 10))
    XCTAssertFalse(playlist.exists)
  }

  /// 经系统文件选择为 ISO 关联外挂字幕，并在实际播放器中核对当前字幕轨道。
  func testNativeBluRayDiscOpensExplicitSubtitle() async throws {
    guard ProcessInfo.processInfo.environment["MOVIEPILOT_BLURAY_FIXTURE"] == "1" else {
      throw XCTSkip("需要安装含字幕的 Disc Fixture 专用模拟器。")
    }
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openOverflowItem("native-workspace-files", viaTab: "发现", app: app)
    tap(app.buttons["native-files-storage-menu"], app: app)
    tap(app.buttons["蓝光光盘"].firstMatch, app: app)
    let isoPicker = app.buttons["native-bluray-select-iso"]
    XCTAssertTrue(isoPicker.waitForExistence(timeout: 10))
    pickTestFile("Native-Disc.iso", pickerButton: isoPicker, app: app)
    let subtitlePicker = app.buttons["native-bluray-select-subtitles"]
    XCTAssertTrue(subtitlePicker.waitForExistence(timeout: 10))
    pickTestFile(
      "Native-Disc-字幕.srt", pickerButton: subtitlePicker, app: app, confirmSelection: true)
    let selected = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label CONTAINS %@", "Native-Disc-字幕.srt"),
      object: subtitlePicker)
    let selectionResult = await XCTWaiter.fulfillment(of: [selected], timeout: 10)
    XCTAssertEqual(selectionResult, .completed, app.debugDescription)
    capture("disc-sidecar-selected")
    let playlist = app.buttons["native-bluray-playlist-0"]
    tap(playlist, app: app)
    let close = app.buttons["video-playback-close"].firstMatch
    XCTAssertTrue(close.waitForExistence(timeout: 12))
    let backdrop = app.windows.firstMatch.coordinate(
      withNormalizedOffset: CGVector(dx: 0.46, dy: 0.35))
    let elapsed = app.staticTexts["playback-elapsed"].firstMatch
    let advances = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label MATCHES %@", "00:(0[1-9]|1[01])"), object: elapsed)
    let clockResult = await XCTWaiter.fulfillment(of: [advances], timeout: 35)
    XCTAssertEqual(clockResult, .completed, app.debugDescription)
    let subtitles = app.buttons["video-playback-subtitles"].firstMatch
    if !subtitles.isHittable { backdrop.tap() }
    tap(subtitles, app: app)
    let track = app.buttons.matching(
      NSPredicate(
        format: "label BEGINSWITH %@ AND label CONTAINS %@", "外挂", "Native-Disc-字幕.srt")
    ).firstMatch
    XCTAssertTrue(track.waitForExistence(timeout: 10), app.debugDescription)
    XCTAssertFalse(
      app.buttons.matching(
        NSPredicate(
          format: "label BEGINSWITH %@ AND label CONTAINS %@", "内嵌", "Native-Disc-字幕.srt")
      ).firstMatch.exists)
    capture("disc-sidecar-playback")
  }

  /// 通过系统文件选择器打开夹具 App 公开的原始文件。
  private func pickTestFile(
    _ name: String, pickerButton: XCUIElement, app: XCUIApplication,
    confirmSelection: Bool = false
  ) {
    pickerButton.tap()
    let file = app.cells.matching(
      NSPredicate(format: "identifier == %@ OR identifier BEGINSWITH %@", name, name + ",")
    ).firstMatch
    if !file.waitForExistence(timeout: 2) {
      let fixture = app.cells.matching(
        NSPredicate(format: "label BEGINSWITH 'Disc Fixture'")
      ).firstMatch
      if !fixture.exists {
        let local = app.cells.matching(
          NSPredicate(
            format: "identifier BEGINSWITH 'DOC.sidebar.item.' AND label CONTAINS 'iPhone'")
        ).firstMatch
        if !local.exists && !fixture.exists {
          let browse = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["浏览", "Browse"])
          ).firstMatch
          if browse.waitForExistence(timeout: 3) && !fixture.exists { browse.tap() }
        }
        if !fixture.exists {
          XCTAssertTrue(local.waitForExistence(timeout: 8), app.debugDescription)
          local.tap()
        }
      }
      XCTAssertTrue(fixture.waitForExistence(timeout: 8), app.debugDescription)
      fixture.tap()
    }
    XCTAssertTrue(file.waitForExistence(timeout: 8), app.debugDescription)
    XCTAssertTrue(file.isEnabled, file.debugDescription)
    file.tap()
    if confirmSelection {
      let open = app.buttons.matching(NSPredicate(format: "label IN %@", ["打开", "Open"])).firstMatch
      if open.waitForExistence(timeout: 3) { open.tap() }
    }
  }

  /// 经设置切换实例语言，验证文件操作译文和服务端原始文件名。
  func testNativeFileManagerUsesInstanceLanguage() async throws {
    let app = try await signInToNativeBusiness(mode: "file-recognition")
    defer { app.terminate() }
    openSettingsHub(app: app)
    let languageMenu = app.buttons["native-v2-language"]
    reveal(languageMenu, app: app)
    tap(languageMenu, app: app)
    tap(app.buttons["English"], app: app)

    let more = tabButton("More", app: app)
    XCTAssertTrue(more.waitForExistence(timeout: 10))
    tap(more, app: app)
    if !app.scrollViews["native-more-scroll"].waitForExistence(timeout: 2.5) {
      tap(more, app: app)
    }
    let entry = app.buttons["native-workspace-files"]
    reveal(entry, app: app)
    tap(entry, app: app)
    XCTAssertTrue(app.navigationBars["File Manager"].waitForExistence(timeout: 10))

    let sort = app.buttons["native-files-sort-menu"]
    XCTAssertEqual(sort.label, "File sort order, Name (A to Z)")
    tap(sort, app: app)
    let foldersOnly = app.buttons["Folders only"]
    tap(foldersOnly, app: app)
    let sample = app.buttons["native-file-open-samplemkv"]
    XCTAssertFalse(sample.exists)
    tap(sort, app: app)
    tap(app.buttons["All items"], app: app)
    XCTAssertTrue(sample.waitForExistence(timeout: 8))

    tap(app.buttons["native-files-add-folder"], app: app)
    let newFolder = app.alerts["New folder"]
    XCTAssertTrue(newFolder.waitForExistence(timeout: 8))
    XCTAssertEqual(newFolder.textFields.firstMatch.placeholderValue, "Folder name")
    tap(newFolder.buttons["Cancel"], app: app)

    let actions = app.buttons["native-file-actions-samplemkv"]
    tap(actions, app: app)
    tap(app.buttons["Identify"], app: app)
    let identification = app.navigationBars["Identify media"]
    XCTAssertTrue(identification.waitForExistence(timeout: 15))
    XCTAssertTrue(app.staticTexts["Current episode"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["S01E08"].exists)
    XCTAssertTrue(app.staticTexts["Resolution"].exists)
    XCTAssertTrue(app.staticTexts["2160p"].exists)
    let closeIdentification = identification.buttons["Close"]
    XCTAssertTrue(closeIdentification.waitForExistence(timeout: 8))
    closeIdentification.tap()

    tap(actions, app: app)
    tap(app.buttons["Rename"], app: app)
    XCTAssertTrue(app.navigationBars["Rename"].waitForExistence(timeout: 8))
    let name = app.textFields["native-files-rename-name"]
    XCTAssertEqual(name.value as? String, "sample.mkv")
    XCTAssertTrue(app.staticTexts["New name"].exists)
    capture("files-english-rename")

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/media/recognize_file"], 1)
    XCTAssertNil(counts["a"]?["POST api/v1/storage/rename"])
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 验证原有文件和工作流操作在不带实例 ID 的旧响应下继续可用。
  func testNativeFileManagerAndWorkflowFlows() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    openOverflowItem("native-workspace-files", viaTab: "发现", app: app)
    XCTAssertTrue(app.scrollViews["native-files-scroll"].waitForExistence(timeout: 10))
    let mediaFolder = app.buttons["native-file-open-media"]
    XCTAssertTrue(mediaFolder.waitForExistence(timeout: 10))
    tap(mediaFolder, app: app)
    XCTAssertTrue(app.buttons["native-file-open-clipmkv"].waitForExistence(timeout: 10))
    let upBtn = app.buttons["native-files-up"]
    XCTAssertTrue(upBtn.waitForExistence(timeout: 10))
    tap(upBtn, app: app)
    let sampleFile = app.buttons["native-file-open-samplemkv"]
    XCTAssertTrue(sampleFile.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-file-delete-samplemkv"].exists)
    tap(app.buttons["native-file-actions-samplemkv"], app: app)
    let delMenu = app.buttons["删除"]
    XCTAssertTrue(delMenu.waitForExistence(timeout: 8))
    delMenu.tap()
    let confirmDel = app.alerts["删除项目"].buttons["确认删除"]
    XCTAssertTrue(confirmDel.waitForExistence(timeout: 8))
    confirmDel.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-files-feedback"].firstMatch
        .waitForExistence(timeout: 8))
    app.navigationBars.buttons.firstMatch.tap()

    openOverflowItem("native-workspace-workflows", viaTab: "发现", app: app)
    XCTAssertTrue(app.scrollViews["native-workflows-scroll"].waitForExistence(timeout: 10))
    // 卡片的标识会继承到子按钮，按真实层级同时限定卡片身份与动作文本。
    let runBtn = app.buttons.matching(
      NSPredicate(format: "identifier == %@ AND label == %@", "native-workflow-card-31", "运行")
    ).firstMatch
    XCTAssertTrue(runBtn.waitForExistence(timeout: 10))
    tap(runBtn, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-workflows-feedback"].firstMatch
        .waitForExistence(timeout: 8))
    let toggleBtn = app.buttons.matching(
      NSPredicate(format: "identifier == %@ AND label == %@", "native-workflow-card-31", "停用")
    ).firstMatch
    XCTAssertTrue(toggleBtn.waitForExistence(timeout: 8))
    tap(toggleBtn, app: app)
    let enableBtn = app.buttons.matching(
      NSPredicate(format: "identifier == %@ AND label == %@", "native-workflow-card-31", "启用")
    ).firstMatch
    XCTAssertTrue(enableBtn.waitForExistence(timeout: 8))
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    // 根目录与子目录各请求一次；返回根目录复用同账号缓存，不要求重复网络请求。
    XCTAssertEqual(counts["a"]?["POST api/v1/storage/list"], 2)
    XCTAssertEqual(counts["a"]?["STORAGE PATH local /"], 1)
    XCTAssertEqual(counts["a"]?["STORAGE PATH local /media/"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/storage/delete"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/workflow/31/run"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/workflow/31/pause"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 用合成管理员走完设备授权、手动填写和确认撤销。
  func testNativeGitHubAuthorizationSettings() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    let entry = app.buttons["native-github-authorization"]
    tap(entry, app: app)
    XCTAssertTrue(app.staticTexts["未授权"].waitForExistence(timeout: 10))
    tap(app.buttons["开始 GitHub 授权"], app: app)
    XCTAssertTrue(app.staticTexts["TEST-CODE"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["打开 GitHub"].exists)
    XCTAssertTrue(app.staticTexts["fixture-github-user"].waitForExistence(timeout: 10))
    tap(app.buttons["手动输入令牌"], app: app)
    let input = app.secureTextFields["native-github-token"]
    tap(input, app: app)
    input.typeText("synthetic-github-input")
    tap(app.buttons["保存令牌"], app: app)
    XCTAssertTrue(app.staticTexts["fixture-github-user"].exists)
    XCTAssertFalse(input.exists)
    tap(app.buttons["native-github-disconnect"], app: app)
    let confirmation = app.buttons.matching(identifier: "native-github-disconnect-confirm")
      .firstMatch
    XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
    confirmation.tap()
    XCTAssertTrue(app.staticTexts["未授权"].waitForExistence(timeout: 10))
    let counts = try await stats()["a"]
    XCTAssertEqual(counts?["POST api/v1/github/auth/start"], 1)
    XCTAssertEqual(counts?["POST api/v1/github/auth/poll"], 2)
    XCTAssertEqual(counts?["POST api/v1/github/auth/manual"], 1)
    XCTAssertEqual(counts?["DELETE api/v1/github/auth/token"], 1)
  }

  /// 切换实例语言后检查设置入口、动态更新状态和登出确认文案。
  func testNativeSettingsHomeUsesInstanceLanguage() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    let languageMenu = app.buttons["native-v2-language"]
    let advanced = app.buttons["native-workspace-settings"]
    let update = app.buttons["native-settings-hub-server-update"]
    let cases = [
      (option: "English", title: "Advanced settings", version: "Up to date", signOut: "Sign Out"),
      (option: "繁體中文", title: "進階設定", version: "已是最新", signOut: "登出"),
    ]
    for language in cases {
      reveal(languageMenu, app: app)
      tap(languageMenu, app: app)
      tap(app.buttons[language.option], app: app)
      reveal(advanced, app: app)
      XCTAssertTrue(advanced.label.contains(language.title), advanced.label)

      reveal(update, app: app)
      XCTAssertTrue(update.label.contains(language.version), update.label)
      let signOut = app.buttons["native-v2-logout"]
      tap(signOut, app: app)
      let dialog = app.alerts[language.signOut]
      XCTAssertTrue(dialog.waitForExistence(timeout: 5))
      dialog.buttons[language.option == "English" ? "Cancel" : "取消"].tap()
    }
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 验证高级设置增量保存、独立的智能助手设置入口与用户权限清单。
  func testNativeSystemSettingsAndUsersFlows() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)

    let settingsEntry = app.buttons["native-workspace-settings"]
    reveal(settingsEntry, app: app)
    XCTAssertTrue(settingsEntry.waitForExistence(timeout: 10))
    tap(settingsEntry, app: app)
    XCTAssertTrue(app.scrollViews["native-system-settings-scroll"].waitForExistence(timeout: 10))
    let saveBtn = app.buttons["native-settings-save"]
    XCTAssertTrue(saveBtn.waitForExistence(timeout: 10))
    XCTAssertFalse(saveBtn.isEnabled)
    XCTAssertTrue(app.switches["native-settings-image-cache"].waitForExistence(timeout: 12))
    let agentEnabled = app.switches["native-settings-ai-agent-enable"]
    let modelField = app.textFields["native-settings-llm-model"]
    let floatingAssistant = "native-settings-hub-floating-assistant"
    XCTAssertFalse(agentEnabled.exists)
    XCTAssertFalse(modelField.exists)
    XCTAssertFalse(app.staticTexts["v3.0.0-synthetic · postgresql · Asia/Shanghai"].exists)
    XCTAssertFalse(app.buttons["native-settings-server-update"].exists)
    XCTAssertFalse(app.switches["native-settings-db-wal-enable"].exists)
    XCTAssertTrue(app.switches["native-settings-module:test"].exists)
    capture("advanced-system-admin")
    toggle("native-settings-image-cache", to: false, app: app)
    XCTAssertTrue(saveBtn.isEnabled)
    tap(saveBtn, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-settings-feedback"].firstMatch
        .waitForExistence(timeout: 10))
    XCTAssertFalse(saveBtn.isEnabled)
    app.navigationBars.buttons.firstMatch.tap()

    let assistantEntry = app.buttons["native-settings-hub-assistant"]
    reveal(assistantEntry, app: app)
    XCTAssertFalse(app.switches[floatingAssistant].exists)
    tap(assistantEntry, app: app)
    XCTAssertTrue(app.scrollViews["native-assistant-settings-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(agentEnabled.waitForExistence(timeout: 10))
    toggle(floatingAssistant, to: false, app: app)
    toggle(floatingAssistant, to: true, app: app)
    reveal(modelField, app: app)
    XCTAssertEqual(modelField.value as? String, "synthetic-assistant-model")
    XCTAssertFalse(app.switches["native-settings-image-cache"].exists)
    capture("assistant-settings-admin")
    app.navigationBars.buttons.firstMatch.tap()

    // 返回「更多」打开用户管理
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(app.scrollViews["native-more-scroll"].waitForExistence(timeout: 10))
    let usersEntry = app.buttons["native-workspace-users"]
    reveal(usersEntry, app: app)
    XCTAssertTrue(usersEntry.waitForExistence(timeout: 10))
    tap(usersEntry, app: app)
    let usersScroll = app.scrollViews["native-users-scroll"]
    XCTAssertTrue(usersScroll.waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["native-a"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["native-b"].exists)
    XCTAssertTrue(app.buttons["native-users-add"].exists)
    usersScroll.swipeDown()
    XCTAssertEqual(app.webViews.count, 0)

    if #available(iOS 16.4, *) {
      app.launchArguments = arguments
      app.open(URL(string: "moviepilot://system-settings")!)
      XCTAssertTrue(app.scrollViews["native-system-settings-scroll"].waitForExistence(timeout: 15))
      let imageCache = app.switches["native-settings-image-cache"]
      XCTAssertTrue(imageCache.waitForExistence(timeout: 10))
      XCTAssertEqual(imageCache.value as? String, "0")
      XCTAssertFalse(saveBtn.isEnabled)
    }
    let counts = try await stats()
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/system/env"] ?? 0, 3)
    if #available(iOS 16.4, *) {
      XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/system/module-settings"] ?? 0, 4)
    } else {
      XCTAssertEqual(counts["a"]?["GET api/v1/system/module-settings"], 3)
    }
    XCTAssertEqual(counts["a"]?["POST api/v1/system/env"], 1)
    XCTAssertEqual(counts["a"]?["ENV GLOBAL_IMAGE_CACHE"], 1)
    XCTAssertNil(counts["a"]?["ENV MODULE_ENABLE"])
    XCTAssertNil(counts["a"]?["ENV SEARCH_SOURCE"])
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/user"] ?? 0, 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 只编辑邮箱时，真实完整更新请求仍需保留 OTP、资料和细粒度权限。
  func testUserEditorPreservesUneditedFields() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    tap(tabButton("更多", app: app), app: app)
    let usersEntry = app.buttons["native-workspace-users"]
    reveal(usersEntry, app: app)
    tap(usersEntry, app: app)
    let member = app.buttons["native-user-card-20"]
    XCTAssertTrue(member.waitForExistence(timeout: 10))
    tap(member, app: app)
    let email = app.textFields["native-user-editor-email"]
    XCTAssertTrue(email.waitForExistence(timeout: 10))
    email.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
    let existingEmailLength = (email.value as? String)?.count ?? 0
    email.typeText(
      String(repeating: XCUIKeyboardKey.delete.rawValue, count: existingEmailLength * 2)
        + "edited@example.test")
    dismissKeyboard(app)
    tap(app.buttons["native-user-editor-save"], app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-users-feedback"].firstMatch.waitForExistence(
        timeout: 10))
    var request = URLRequest(url: URL(string: base + "a/api/v1/user/")!)
    request.setValue("Bearer synthetic-native-a", forHTTPHeaderField: "Authorization")
    let (data, _) = try await URLSession.shared.data(for: request)
    let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let users = try XCTUnwrap(root["data"] as? [[String: Any]])
    let saved = try XCTUnwrap(users.first { $0["id"] as? Int == 20 })
    XCTAssertEqual(saved["email"] as? String, "edited@example.test")
    XCTAssertEqual(saved["is_otp"] as? Bool, true)
    XCTAssertEqual(saved["avatar"] as? String, "synthetic-avatar")
    let settings = try XCTUnwrap(saved["settings"] as? [String: Any])
    XCTAssertEqual(settings["theme"] as? String, "dark")
    XCTAssertEqual(settings["telegram_userid"] as? Int, 123)
    let permissions = saved["permissions"] as? [String: Any]
    XCTAssertEqual(permissions?["features"] as? [String: Bool], ["plugin.demo.main": false])
    XCTAssertTrue(member.waitForExistence(timeout: 10))
    tap(member, app: app)
    XCTAssertTrue(email.waitForExistence(timeout: 10))
    XCTAssertEqual(email.value as? String, "edited@example.test")
    capture("native-users-profile")
    let nickname = app.textFields["native-user-profile-nickname"]
    reveal(nickname, app: app)
    tap(nickname, app: app)
    nickname.typeText("Nickname")
    dismissKeyboard(app)
    let feature = app.switches["native-user-feature-subscribe.tv"]
    reveal(feature, app: app)
    XCTAssertTrue(feature.isHittable)
    XCTAssertFalse(app.keyboards.firstMatch.exists)
    capture("native-users-permissions")
    feature.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    tap(app.buttons["native-user-editor-save"], app: app)
    XCTAssertTrue(member.waitForExistence(timeout: 10))
    let (updated, _) = try await URLSession.shared.data(for: request)
    let response = try XCTUnwrap(JSONSerialization.jsonObject(with: updated) as? [String: Any])
    let rows = try XCTUnwrap(response["data"] as? [[String: Any]])
    let edited = try XCTUnwrap(rows.first { $0["id"] as? Int == 20 })
    let profile = try XCTUnwrap(edited["settings"] as? [String: Any])
    XCTAssertEqual(profile["nickname"] as? String, "Nickname")
    XCTAssertEqual(profile["telegram_userid"] as? Int, 123)
    let roles = try XCTUnwrap(edited["permissions"] as? [String: Any])
    XCTAssertEqual(
      roles["features"] as? [String: Bool], ["plugin.demo.main": false, "subscribe.tv": false])
  }

  /// P3.2b：验证多来源片库探索筛选切换与发现页模块编排开关持久化，零 WebView。
  func testNativeExploreSourcesAndModuleArrangement() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    let manageBtn = app.buttons["native-discover-manage-modules"]
    let discoverScroll = app.scrollViews["native-discover-page"]
    XCTAssertTrue(discoverScroll.waitForExistence(timeout: 12))
    for _ in 0..<8 where !manageBtn.exists { discoverScroll.swipeUp() }
    XCTAssertTrue(manageBtn.waitForExistence(timeout: 8))
    tap(manageBtn, app: app)
    XCTAssertTrue(app.buttons["native-modules-save"].waitForExistence(timeout: 8))
    toggle("native-module-toggle-doubanShowing", to: true, app: app)
    tap(app.buttons["native-modules-save"], app: app)
    XCTAssertTrue(app.buttons["native-discover-more-豆瓣热映"].waitForExistence(timeout: 12))

    let tmdbCategory = app.buttons["native-discover-category-tmdb_movies"]
    reveal(tmdbCategory, app: app)
    XCTAssertTrue(tmdbCategory.waitForExistence(timeout: 10))
    tap(tmdbCategory, app: app)
    XCTAssertTrue(app.scrollViews["native-explore-scroll"].waitForExistence(timeout: 10))
    let doubanBtn = app.buttons["native-explore-source-douban_movies"]
    XCTAssertTrue(doubanBtn.waitForExistence(timeout: 10))
    tap(doubanBtn, app: app)
    XCTAssertTrue(
      app.buttons["native-explore-poster-themoviedb|131|电影"].waitForExistence(timeout: 10))
    let sourceBar = app.scrollViews["native-explore-source-bar"]
    let bgmBtn = app.buttons["native-explore-source-bangumi"]
    XCTAssertTrue(bgmBtn.waitForExistence(timeout: 8))
    if sourceBar.exists && bgmBtn.frame.maxX > app.windows.firstMatch.frame.maxX - 8 {
      sourceBar.swipeLeft()
    }
    bgmBtn.tap()
    XCTAssertTrue(
      app.buttons["native-explore-poster-themoviedb|141|电视剧"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/user/config/NativeDiscoverModules"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/recommend/douban_showing"], 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/discover/douban_movies"] ?? 0, 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/discover/bangumi"] ?? 0, 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// P4.2 / P4.3：验证订阅高级规则编辑单次 PUT、热门订阅浏览与社区分享确认复用，零 WebView。
  func testNativeSubscribeEditorAndCommunityForkFlows() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    openOverflowItem("native-workspace-subscriptions", app: app)
    XCTAssertTrue(app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(
      app.descendants(matching: .any)["native-subscriptions-overview"].firstMatch
        .waitForExistence(timeout: 8))

    let editCard = app.descendants(matching: .any)["native-subscribe-card-702"].firstMatch
    XCTAssertTrue(editCard.waitForExistence(timeout: 10))
    editCard.press(forDuration: 1.0)
    let editMenu = app.buttons["编辑订阅规则"]
    XCTAssertTrue(editMenu.waitForExistence(timeout: 8))
    editMenu.tap()
    XCTAssertTrue(app.scrollViews["native-subscribe-editor-scroll"].waitForExistence(timeout: 10))
    let saveBtn = app.buttons["native-subscribe-editor-save"]
    XCTAssertTrue(saveBtn.waitForExistence(timeout: 8))
    XCTAssertFalse(saveBtn.isEnabled)
    toggle("native-subscribe-editor-best-version", to: true, app: app)
    XCTAssertTrue(saveBtn.isEnabled)
    tap(saveBtn, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-subscriptions-feedback"].firstMatch
        .waitForExistence(timeout: 10))

    let communityBtn = app.buttons["native-subscriptions-community"]
    XCTAssertTrue(communityBtn.waitForExistence(timeout: 8))
    tap(communityBtn, app: app)
    XCTAssertTrue(app.scrollViews["native-community-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(
      app.buttons["native-community-popular-themoviedb|101|电影"].waitForExistence(timeout: 10))
    let sharesTab = app.buttons["native-community-tab-社区分享"]
    tap(sharesTab, app: app)
    let forkBtn = app.buttons["native-share-fork-601"]
    XCTAssertTrue(forkBtn.waitForExistence(timeout: 10))
    tap(forkBtn, app: app)
    let confirmFork = app.alerts["复用订阅"].buttons["确认复用"]
    XCTAssertTrue(confirmFork.waitForExistence(timeout: 8))
    confirmFork.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-community-feedback"].firstMatch
        .waitForExistence(timeout: 10))
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/subscribe/702"], 1)
    XCTAssertEqual(counts["a"]?["PUT api/v1/subscribe/"], 1)
    XCTAssertTrue((1...2).contains(counts["a"]?["GET api/v1/subscribe/popular"] ?? 0))
    XCTAssertEqual(counts["a"]?["GET api/v1/subscribe/shares"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/subscribe/fork"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 社区分享触底自动续读，失败停在原页，重叠页后可继续读取。
  func testNativeSubscribeCommunitySearchPages() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "subscribe-share-pages")
    defer { app.terminate() }
    openOverflowItem("native-workspace-subscriptions", app: app)
    tap(app.buttons["native-subscriptions-community"], app: app)
    tap(app.buttons["native-community-tab-社区分享"], app: app)
    XCTAssertTrue(app.buttons["native-share-fork-601"].waitForExistence(timeout: 10))
    let content = app.scrollViews["native-community-scroll"]
    let inlineSearch = app.textFields["native-community-search"]
    let nativeSearch = app.searchFields.firstMatch
    if !inlineSearch.isHittable && !nativeSearch.isHittable {
      content.swipeDown()
    }
    let field = inlineSearch.exists ? inlineSearch : nativeSearch
    XCTAssertTrue(field.waitForExistence(timeout: 8))
    XCTAssertTrue(field.isHittable)
    // 系统搜索栏位于导航区，正文滚动助手只适用于导航区下方的控件。
    field.tap()
    field.typeText("galaxy\n")
    XCTAssertTrue(app.staticTexts["合成分享规则 01"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-share-fork-601"].exists)
    let beforeScroll = try await stats()
    XCTAssertNil(beforeScroll["a"]?["share-search:page:2"])
    XCTAssertFalse(app.buttons["加载更多"].exists)
    let retry = app.buttons["native-community-share-retry"]
    scrollCommunity(content, until: retry)
    XCTAssertEqual(retry.label, "读取失败，重试")
    let failed = try await stats()
    XCTAssertEqual(failed["a"]?["share-search:page:2"], 1)
    retry.tap()
    let older = app.buttons["native-share-fork-1061"]
    scrollCommunity(content, until: older)
    XCTAssertFalse(retry.exists)
    capture("subscribe-community-search-page-three")
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["share-search:page:1"], 1)
    XCTAssertEqual(counts["a"]?["share-search:page:2"], 2)
    XCTAssertEqual(counts["a"]?["share-search:page:3"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 热门订阅滚动续读并按原页重试，保留筛选、短页和同一剧集的不同季。
  func testNativePopularSubscriptionsFilterAndPage() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "subscribe-popular-pages")
    defer { app.terminate() }
    openOverflowItem("native-workspace-subscriptions", app: app)
    tap(app.buttons["native-subscriptions-community"], app: app)

    /// 根据海报卡片的可访问标题匹配测试数据。
    func poster(_ title: String) -> XCUIElementQuery {
      app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title))
    }

    /// 展开现有原生筛选菜单并选择目标项目。
    func select(_ label: String, in menu: String) {
      tap(app.buttons["native-community-popular-\(menu)"], app: app)
      let option = app.buttons[label].firstMatch
      XCTAssertTrue(option.waitForExistence(timeout: 5))
      option.tap()
    }

    XCTAssertTrue(poster("合成热门电影").firstMatch.waitForExistence(timeout: 10))
    select("最新", in: "sort")
    XCTAssertTrue(poster("合成最新电影").firstMatch.waitForExistence(timeout: 10))
    XCTAssertFalse(poster("合成热门电影").firstMatch.exists)
    let television = app.buttons["native-community-tab-热门剧集"]
    tap(television, app: app)
    XCTAssertTrue(poster("合成热门剧集").firstMatch.waitForExistence(timeout: 10))
    select("评分", in: "sort")
    XCTAssertTrue(poster("合成高分剧集").firstMatch.waitForExistence(timeout: 10))
    select("动画", in: "genre")
    XCTAssertTrue(poster("合成动画剧集").firstMatch.waitForExistence(timeout: 10))
    select("评分 ≥ 8", in: "rating")

    let first = poster("合成榜单第 1 季")
    XCTAssertTrue(first.firstMatch.waitForExistence(timeout: 10))
    let content = app.scrollViews["native-community-scroll"]
    let beforeScroll = try await stats()
    XCTAssertNil(beforeScroll["a"]?["popular:tv-filtered:page:2"])
    XCTAssertFalse(app.buttons["加载更多"].exists)
    let retry = app.buttons["native-community-popular-retry"]
    scrollCommunity(content, until: retry)
    XCTAssertEqual(retry.label, "读取失败，重试")
    let failed = try await stats()
    XCTAssertEqual(failed["a"]?["popular:tv-filtered:page:2"], 1)
    retry.tap()
    scrollCommunity(content, until: poster("合成榜单第 2 季").firstMatch)
    scrollCommunity(content, until: poster("合成榜单第三页").firstMatch)
    capture("subscribe-popular-filtered-page-three")
    content.swipeUp()
    let reachedEnd = try await stats()
    XCTAssertEqual(reachedEnd["a"]?["popular:tv-filtered:page:4"], 1)
    XCTAssertFalse(retry.exists)

    // 筛选栏随页面滚动，返回顶部后再检查分区保留的筛选。
    let movies = app.buttons["native-community-tab-热门电影"]
    for _ in 0..<16 {
      if movies.isHittable { break }
      content.swipeDown(velocity: .fast)
    }
    XCTAssertTrue(movies.isHittable)
    movies.tap()
    XCTAssertTrue(poster("合成最新电影").firstMatch.waitForExistence(timeout: 10))
    tap(television, app: app)
    XCTAssertTrue(first.firstMatch.waitForExistence(timeout: 10))
    XCTAssertFalse(poster("合成榜单第三页").firstMatch.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["popular:movie-default:page:1"], 1)
    XCTAssertEqual(counts["a"]?["popular:movie-latest:page:1"], 2)
    XCTAssertEqual(counts["a"]?["popular:tv-filtered:page:1"], 2)
    XCTAssertEqual(counts["a"]?["popular:tv-filtered:page:2"], 2)
    XCTAssertEqual(counts["a"]?["popular:tv-filtered:page:3"], 1)
    XCTAssertEqual(counts["a"]?["popular:tv-filtered:page:4"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 只通过滑动抵达续页内容或失败入口，不点击正常分页。
  private func scrollCommunity(_ content: XCUIElement, until item: XCUIElement) {
    for _ in 0..<20 {
      if item.isHittable { return }
      content.swipeUp(velocity: .fast)
    }
    XCTAssertTrue(item.isHittable, content.debugDescription)
  }

  /// 后端 AI 保持开启但 APP 助手关闭，管理员仍不可进入助手或资源设置，检查页也不得发送站点检测请求。
  func testNativeDisabledAppPoliciesHideAdministrativeEntries() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "app-policies-disabled")
    defer { app.terminate() }
    verifyDisabledAppPolicyEntries(app: app, administrator: true)
    let counts = try await stats()
    for path in ["IndexerModule", "SubtitleModule", "QbittorrentModule"] {
      XCTAssertNil(counts["a"]?["GET api/v1/system/moduletest/" + path])
    }
    XCTAssertEqual(counts["a"]?["GET api/v1/system/moduletest/TheMovieDbModule"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 对合成及真实 demo 共用只读 UI 验收，普通用户与管理员均按服务端策略隐藏入口。
  private func verifyDisabledAppPolicyEntries(app: XCUIApplication, administrator: Bool) {
    let more = tabButton("更多", app: app)
    tap(more, app: app)
    let scroll = app.scrollViews["native-more-scroll"]
    XCTAssertTrue(scroll.waitForExistence(timeout: 12))
    for _ in 0..<5 { scroll.swipeUp(velocity: .fast) }
    for identifier in [
      "native-workspace-resources", "native-workspace-sites", "native-workspace-downloads",
    ] {
      XCTAssertFalse(app.buttons[identifier].exists)
    }
    capture("app-policy-disabled-more")
    openSettingsHub(app: app)
    let settings = app.scrollViews["native-settings-scroll"]
    XCTAssertTrue(settings.waitForExistence(timeout: 12))
    for _ in 0..<5 { settings.swipeUp(velocity: .fast) }
    for identifier in [
      "native-settings-hub-assistant", "native-settings-hub-floating-assistant",
      "native-settings-subscribe-search", "native-settings-downloaders",
    ] {
      XCTAssertFalse(app.buttons[identifier].exists)
    }
    capture("app-policy-disabled-settings")
    if administrator {
      openOverflowItem("native-shortcut-系统检查", app: app)
      XCTAssertTrue(
        app.descendants(matching: .any)["native-health-module-TheMovieDbModule"].firstMatch
          .waitForExistence(timeout: 35))
      let health = app.scrollViews["native-diag-scroll"]
      for _ in 0..<10 { health.swipeUp(velocity: .fast) }
      for title in ["站点索引", "站点字幕", "Qbittorrent 下载器"] {
        XCTAssertFalse(app.staticTexts[title].exists)
      }
      for identifier in ["IndexerModule", "SubtitleModule", "QbittorrentModule"] {
        XCTAssertFalse(
          app.descendants(matching: .any)["native-health-module-" + identifier].firstMatch.exists)
      }
      capture("app-policy-disabled-health")
    }
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 冷启动读取音乐关闭策略后仍显示影视推荐，只隐藏音乐入口且不发起音乐请求。
  func testNativeMusicDisabledHidesDiscoverySearchAndSettings() async throws {
    let app = try await signInToNativeBusiness(mode: "music-disabled")
    defer { app.terminate() }

    tap(tabButton("发现", app: app), app: app)
    XCTAssertTrue(app.buttons["native-discover-more-热门电影"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["native-discover-more-热门剧集"].waitForExistence(timeout: 10))
    try await waitForArtwork("a", minimum: 4)
    capture("native-v2-music-disabled-discovery")
    let movieCategory = app.buttons["native-discover-category-tmdb_movies"]
    reveal(movieCategory, app: app)
    XCTAssertTrue(movieCategory.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-discover-category-music"].exists)

    tap(tabButton("搜索", app: app), app: app)
    XCTAssertTrue(app.textFields["native-media-search-query"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-media-search-kind-music"].exists)

    openOverflowItem("native-workspace-subscriptions", app: app)
    XCTAssertFalse(app.buttons["native-subscriptions-default-rules"].exists)

    openSettingsHub(app: app)
    let subscribeSettings = app.buttons["native-settings-subscribe-search"]
    reveal(subscribeSettings, app: app)
    XCTAssertTrue(subscribeSettings.waitForExistence(timeout: 10))
    tap(subscribeSettings, app: app)
    let movieRule = app.buttons["native-settings-default-rule-movie"]
    reveal(movieRule, app: app)
    XCTAssertTrue(movieRule.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-settings-default-rule-music"].exists)
    capture("native-v2-music-disabled-settings")

    let counts = try await stats()
    let musicRequests = counts["a", default: [:]].filter { key, _ in
      key.contains("api/v1/music/") || key.contains("api/v1/recommend/music_")
    }
    XCTAssertTrue(musicRequests.isEmpty)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 已加载音乐后从后台刷新关闭策略，影视发现取得新数据且可进入全部海报网格。
  func testNativeMusicDisabledAfterRefreshKeepsMovieDiscovery() async throws {
    let app = try await signInToNativeBusiness(mode: "music-ready")
    defer { app.terminate() }
    let movies = app.buttons["native-discover-more-热门电影"]
    XCTAssertTrue(movies.waitForExistence(timeout: 15))
    let before = try await stats()
    XCUIDevice.shared.press(.home)
    try await configure("a", mode: "music-disabled-refreshed")
    app.activate()
    XCTAssertTrue(tabButton("发现", app: app).waitForExistence(timeout: 10))
    XCTAssertTrue(movies.waitForExistence(timeout: 15))
    let refreshedMovie = app.buttons["native-discover-poster-themoviedb|121|电影"]
    reveal(refreshedMovie, app: app)
    XCTAssertTrue(refreshedMovie.waitForExistence(timeout: 15))
    let movieCategory = app.buttons["native-discover-category-tmdb_movies"]
    reveal(movieCategory, app: app)
    XCTAssertTrue(movieCategory.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-discover-category-music"].exists)
    capture("native-v2-music-disabled-refreshed-discovery")
    reveal(movies, app: app)
    tap(movies, app: app)
    XCTAssertTrue(
      app.buttons["native-discover-grid-poster-themoviedb|121|电影"].waitForExistence(timeout: 10))
    let counts = try await stats()
    XCTAssertGreaterThan(
      counts["a"]?["GET api/v1/system/global/user"] ?? 0,
      before["a"]?["GET api/v1/system/global/user"] ?? 0)
    XCTAssertGreaterThan(
      counts["a"]?["discover:tmdb_movies:1"] ?? 0,
      before["a"]?["discover:tmdb_movies:1"] ?? 0)
    XCTAssertEqual(counts["unexpected"], [:])
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 缺省音乐策略保持开启，并通过统一探索页验证专辑曲目、订阅与艺术家详情，零 WebView。
  func testNativeMusicDiscoveryAlbumArtistAndSubscribe() async throws {
    let app = try await signInToNativeBusiness(mode: "music-ready")
    defer { app.terminate() }

    tap(tabButton("发现", app: app), app: app)
    let musicCategory = app.buttons["native-discover-category-music"]
    reveal(musicCategory, app: app)
    XCTAssertTrue(musicCategory.waitForExistence(timeout: 10))
    tap(musicCategory, app: app)
    XCTAssertTrue(app.scrollViews["native-explore-scroll"].waitForExistence(timeout: 10))

    let chartTab = app.buttons["native-music-feed-热门专辑"]
    XCTAssertTrue(chartTab.waitForExistence(timeout: 10))
    tap(chartTab, app: app)
    let albumCard = app.buttons["native-music-card-musicbrainz|alb-201"]
    XCTAssertTrue(albumCard.waitForExistence(timeout: 10))
    tap(albumCard, app: app)
    XCTAssertTrue(app.scrollViews["native-music-album-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["序曲：星尘启航"].waitForExistence(timeout: 10))

    let subBtn = app.buttons["native-music-album-subscribe"]
    XCTAssertTrue(subBtn.waitForExistence(timeout: 8))
    tap(subBtn, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-music-album-feedback"].firstMatch
        .waitForExistence(timeout: 10))

    let artistBtn = app.buttons["native-music-album-artist"]
    XCTAssertTrue(artistBtn.waitForExistence(timeout: 8))
    tap(artistBtn, app: app)
    XCTAssertTrue(app.scrollViews["native-music-artist-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["native-music-artist-name"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    // 发现推荐和统一探索页分别加载豆瓣榜单；详情、榜单切换及订阅写入仍要求单次请求。
    XCTAssertGreaterThan(counts["a"]?["GET api/v1/recommend/music_douban"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["GET api/v1/music/explore"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/music/album/alb-201"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/subscribe/"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/music/artist/art-301"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/music/artist/art-301/albums"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 通过设置切换实例语言，核对列表、搜索、筛选、队列和原标题。
  func testNativeTransferHistoryUsesInstanceLanguage() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "history-pages")
    defer { app.terminate() }
    openSettingsHub(app: app)
    let languageMenu = app.buttons["native-v2-language"]
    reveal(languageMenu, app: app)
    tap(languageMenu, app: app)
    tap(app.buttons["English"], app: app)

    let more = tabButton("More", app: app)
    XCTAssertTrue(more.waitForExistence(timeout: 10))
    tap(more, app: app)
    if !app.scrollViews["native-more-scroll"].waitForExistence(timeout: 2.5) {
      tap(more, app: app)
    }
    let entry = app.buttons["native-workspace-history"]
    reveal(entry, app: app)
    XCTAssertTrue(entry.label.contains("Transfer History"))
    tap(entry, app: app)
    XCTAssertTrue(app.navigationBars["Transfer History (121)"].waitForExistence(timeout: 10))
    let search = app.textFields["native-history-search-field"]
    XCTAssertEqual(search.placeholderValue, "Search titles or paths")
    XCTAssertTrue(app.staticTexts["分页整理记录 001"].waitForExistence(timeout: 8))

    let failed = app.buttons["native-history-filter-失败"]
    XCTAssertEqual(failed.label, "Failed")
    tap(failed, app: app)
    XCTAssertTrue(app.staticTexts["分页整理记录 091"].waitForExistence(timeout: 8))
    let queue = app.buttons["native-history-queue"]
    XCTAssertEqual(queue.label, "Organization queue")
    tap(queue, app: app)
    XCTAssertTrue(app.navigationBars["Organization queue"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["ep01.mkv"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["Waiting"].exists)
  }

  /// 整理历史入口的英语表单预览保留原始标题，并显示真实的逐项失败。
  func testNativeManualTransferUsesInstanceLanguage() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "history-pages")
    defer { app.terminate() }
    openSettingsHub(app: app)
    let languageMenu = app.buttons["native-v2-language"]
    reveal(languageMenu, app: app)
    tap(languageMenu, app: app)
    tap(app.buttons["English"], app: app)

    let more = tabButton("More", app: app)
    XCTAssertTrue(more.waitForExistence(timeout: 10))
    tap(more, app: app)
    if !app.scrollViews["native-more-scroll"].waitForExistence(timeout: 2.5) {
      tap(more, app: app)
    }
    let entry = app.buttons["native-workspace-history"]
    reveal(entry, app: app)
    tap(entry, app: app)

    let title = app.staticTexts["分页整理记录 001"]
    XCTAssertTrue(title.waitForExistence(timeout: 10))
    title.press(forDuration: 1)
    tap(app.buttons["Reorganize"], app: app)
    XCTAssertTrue(app.navigationBars["Reorganize"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["Destination and method"].exists)
    XCTAssertFalse(app.staticTexts["Overwrite mode"].exists)
    XCTAssertTrue(app.staticTexts["/downloads/dummy.mkv"].exists)
    capture("manual-transfer-english")
    let preview = app.buttons["Preview"]
    reveal(preview, app: app)
    XCTAssertTrue(preview.isEnabled)
    tap(preview, app: app)
    let originalTitle = app.staticTexts["原始预览标题"]
    reveal(originalTitle, app: app)
    XCTAssertTrue(originalTitle.waitForExistence(timeout: 8))
    let error = app.staticTexts["Synthetic source is unavailable"]
    reveal(error, app: app)
    XCTAssertTrue(error.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/transfer/manual"], 1)
  }

  /// 超过三页的合成历史中，服务端可直接找到旧失败记录和独有路径。
  func testNativeTransferHistoryServerPaging() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "history-pages")
    defer { app.terminate() }
    openOverflowItem("native-workspace-history", viaTab: "发现", app: app)
    let scroll = app.scrollViews["native-history-scroll"]
    XCTAssertTrue(scroll.waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["分页整理记录 001"].waitForExistence(timeout: 8))

    let failed = app.buttons["native-history-filter-失败"]
    XCTAssertTrue(failed.waitForExistence(timeout: 6))
    failed.tap()
    XCTAssertTrue(app.staticTexts["分页整理记录 091"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["分页整理记录 001"].exists)
    capture("history-failed-filter")

    let retry = app.buttons["native-history-next-page"]
    for _ in 0..<14 {
      if retry.isHittable, retry.label.contains("重试") { break }
      scroll.swipeUp(velocity: .fast)
    }
    XCTAssertTrue(retry.isHittable)
    XCTAssertTrue(retry.label.contains("重试"))
    retry.tap()
    XCTAssertTrue(app.staticTexts["分页整理记录 121"].waitForExistence(timeout: 10))
    scroll.swipeDown(velocity: .fast)
    for _ in 0..<14 {
      if app.textFields["native-history-search-field"].isHittable { break }
      scroll.swipeDown(velocity: .fast)
    }

    let field = app.textFields["native-history-search-field"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    field.typeText("unique-tail")
    dismissKeyboard(app)
    XCTAssertTrue(app.staticTexts["分页整理记录 121"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["分页整理记录 091"].exists)

    let counts = try await stats()
    XCTAssertGreaterThan(counts["a"]?["history-page:all:1"] ?? 0, 0)
    XCTAssertGreaterThan(counts["a"]?["history-page:false:1"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["history-page:false:2"], 2)
    XCTAssertGreaterThan(counts["a"]?["history-page:search"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 原生排序用拖动手柄，保存后强制刷新并重开时仍保持新顺序。
  func testNativeInstalledPluginManualOrder() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openOverflowItem("native-overflow-plugin-market", app: app)
    XCTAssertTrue(app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 10))
    let menu = app.buttons["native-plugin-market-filter-menu"].firstMatch
    XCTAssertTrue(menu.waitForExistence(timeout: 8))
    let editor = app.buttons["native-plugin-order-menu"].firstMatch
    menu.tap()
    XCTAssertTrue(editor.waitForExistence(timeout: 5))
    editor.tap()

    let demo = app.staticTexts["native-plugin-order-DemoPlugin"].firstMatch
    let vue = app.staticTexts["native-plugin-order-VueCompatDemo"].firstMatch
    XCTAssertTrue(demo.waitForExistence(timeout: 8))
    XCTAssertTrue(vue.waitForExistence(timeout: 8))
    let demoFirst = demo.frame.midY < vue.frame.midY
    let first = demoFirst ? demo : vue
    let second = demoFirst ? vue : demo
    let x = app.frame.width - 38
    let windowOrigin = app.coordinate(withNormalizedOffset: .zero)
    let grip = windowOrigin.withOffset(CGVector(dx: x, dy: first.frame.midY))
    let target = windowOrigin.withOffset(CGVector(dx: x, dy: second.frame.maxY + 8))
    grip.press(forDuration: 0.65, thenDragTo: target)
    XCTAssertLessThan(second.frame.midY, first.frame.midY)
    capture("plugin-installed-order")
    app.buttons["native-plugin-order-save"].firstMatch.tap()
    XCTAssertTrue(menu.waitForExistence(timeout: 6))

    menu.tap()
    let refresh = app.buttons["刷新列表"].firstMatch
    XCTAssertTrue(refresh.waitForExistence(timeout: 5))
    refresh.tap()
    XCTAssertTrue(menu.waitForExistence(timeout: 6))
    menu.tap()
    XCTAssertTrue(editor.waitForExistence(timeout: 5))
    editor.tap()
    XCTAssertTrue(demo.waitForExistence(timeout: 8))
    XCTAssertTrue(vue.waitForExistence(timeout: 8))
    XCTAssertEqual(demo.frame.midY < vue.frame.midY, !demoFirst)
  }

  /// P7.1：验证管理员插件市场安装确认、已安装管理重置与卸载确认单次提交，零 WebView。
  func testNativePluginMarketInstallResetAndUninstall() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openOverflowItem("native-overflow-plugin-market", app: app)
    XCTAssertTrue(app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 10))

    let openStoreBtn = app.buttons["native-plugin-open-store"]
    XCTAssertTrue(openStoreBtn.waitForExistence(timeout: 8))
    openStoreBtn.tap()

    let marketCard = app.descendants(matching: .any)["native-market-card-AutoSignIn"].firstMatch
    XCTAssertTrue(marketCard.waitForExistence(timeout: 10))
    tap(marketCard, app: app)
    let confirmInstall = app.alerts["安装插件"].buttons["确认安装"]
    XCTAssertTrue(confirmInstall.waitForExistence(timeout: 8))
    confirmInstall.tap()
    app.navigationBars.buttons.firstMatch.tap()

    let demoCard = app.descendants(matching: .any)["native-installed-card-DemoPlugin"].firstMatch
    XCTAssertTrue(demoCard.waitForExistence(timeout: 10))
    demoCard.press(forDuration: 1.0)
    let resetMenu = app.buttons["重置插件"]
    XCTAssertTrue(resetMenu.waitForExistence(timeout: 8))
    resetMenu.tap()
    let confirmReset = app.alerts["重置插件"].buttons["确认重置"]
    XCTAssertTrue(confirmReset.waitForExistence(timeout: 8))
    confirmReset.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-plugin-market-feedback"].firstMatch
        .waitForExistence(timeout: 10))

    XCTAssertTrue(demoCard.waitForExistence(timeout: 8))
    demoCard.press(forDuration: 1.0)
    let uninstallMenu = app.buttons["卸载插件"]
    XCTAssertTrue(uninstallMenu.waitForExistence(timeout: 8))
    uninstallMenu.tap()
    let confirmUninstall = app.alerts["卸载插件"].buttons["确认卸载"]
    XCTAssertTrue(confirmUninstall.waitForExistence(timeout: 8))
    confirmUninstall.tap()
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/plugin/install/AutoSignIn"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/plugin/reset/DemoPlugin"], 1)
    XCTAssertEqual(counts["a"]?["DELETE api/v1/plugin/DemoPlugin"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 插件日志复用实时日志的解析卡片、级别筛选、跟随与刷新，并覆盖空日志和错误恢复。
  func testPluginLogSnapshotLoadsRefreshesAndRetries() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openOverflowItem("native-overflow-plugin-market", app: app)
    let card = app.descendants(matching: .any)["native-installed-card-DemoPlugin"].firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    card.press(forDuration: 1.0)
    let logs = app.buttons["查看日志"]
    XCTAssertTrue(logs.waitForExistence(timeout: 8))
    logs.tap()

    let output = app.descendants(matching: .any)["native-diag-log-output"].firstMatch
    let refresh = app.buttons["native-diag-log-refresh"]
    let newest = app.staticTexts["合成插件日志 450"]
    XCTAssertTrue(output.waitForExistence(timeout: 10))
    XCTAssertTrue(newest.waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["demoplugin.py"].firstMatch.exists)
    XCTAssertTrue(app.textFields["native-diag-log-filter"].exists)
    let beforeFollow = try await stats()["a"]?["log-snapshot"] ?? 0
    try await Task.sleep(nanoseconds: 4_000_000_000)
    let afterFollow = try await stats()["a"]?["log-snapshot"] ?? 0
    XCTAssertGreaterThan(afterFollow, beforeFollow)
    let follow = app.buttons["native-diag-log-follow"]
    tap(follow, app: app)
    XCTAssertEqual(follow.label, "恢复实时跟随")

    tap(app.buttons["native-diag-log-level-ERROR"], app: app)
    XCTAssertTrue(app.staticTexts["合成插件日志 448"].waitForExistence(timeout: 5))
    XCTAssertFalse(newest.exists)
    tap(app.buttons["native-diag-log-level-WARNING"], app: app)
    XCTAssertTrue(app.staticTexts["合成插件日志 449"].waitForExistence(timeout: 5))
    tap(app.buttons["native-diag-log-level-DEBUG"], app: app)
    XCTAssertTrue(app.staticTexts["合成插件日志 447"].waitForExistence(timeout: 5))
    tap(app.buttons["native-diag-log-level-全部"], app: app)
    XCTAssertTrue(newest.waitForExistence(timeout: 5))
    capture("native-v2-plugin-log-snapshot")

    try await configure("a", mode: "logs-empty")
    tap(refresh, app: app)
    XCTAssertTrue(app.staticTexts["暂无匹配的日志记录"].waitForExistence(timeout: 10))

    try await configure("a", mode: "logs-failed")
    tap(refresh, app: app)
    let feedback = app.descendants(matching: .any)["native-diag-feedback"].firstMatch
    XCTAssertTrue(feedback.waitForExistence(timeout: 10))

    try await configure("a", mode: "ready")
    tap(refresh, app: app)
    XCTAssertTrue(output.waitForExistence(timeout: 10))
    XCTAssertTrue(newest.waitForExistence(timeout: 5))
    XCTAssertFalse(feedback.exists)
    tap(app.buttons["native-plugin-log-close"], app: app)
    XCTAssertTrue(card.waitForExistence(timeout: 8))
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/system/logging"] ?? 0, 5)
    XCTAssertGreaterThanOrEqual(counts["a"]?["log-snapshot"] ?? 0, 4)
    XCTAssertEqual(counts["a"]?["log-stream"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 验证内置助手闲置时实际移到屏幕边缘，关闭聊天后仍能再次贴边并响应点击。
  func testBuiltinAgentPetDocksAndRestoresAfterDialogs() async throws {
    let app = try await signInToNativeBusiness(extra: [
      "-nativeV2.showFloatingAssistant", "YES", "-nativeV2.mascot.x", "0.98",
    ])
    defer { app.terminate() }
    let mascot = app.buttons["native-agent-floating-mascot"]
    XCTAssertTrue(mascot.waitForExistence(timeout: 10))
    for _ in 0..<2 {
      let deadline = Date().addingTimeInterval(10)
      while Date() < deadline {
        if mascot.frame.midX > app.frame.maxX - 32 { break }
        try await Task.sleep(for: .milliseconds(300))
      }
      XCTAssertGreaterThan(
        mascot.frame.midX, app.frame.maxX - 32,
        "主场景活跃时应启动贴边计时，将部分身体移到屏幕外")
      XCTAssertTrue(mascot.isHittable, "贴边后露出的部分仍应可点击")
      mascot.tap()
      let close = app.buttons["native-agent-sheet-close"]
      XCTAssertTrue(close.waitForExistence(timeout: 8))
      close.tap()
      XCTAssertTrue(mascot.waitForExistence(timeout: 8))
    }
  }

  /// 验证真实插件渲染器与全屏舞台在选择、聊天弹窗和主标签往返后恢复显示及交互。
  func testAgentPetRestoresAfterPickerDismissal() async throws {
    let app = try await signInToNativeBusiness(extra: ["-nativeV2.showFloatingAssistant", "YES"])
    defer { app.terminate() }
    try await configure("a", mode: "pet-cookie-refresh-once")
    let sourceRequestsBefore = try await stats()["a"]?["GET api/v1/media/source"] ?? 0
    let mascot = app.buttons["native-agent-floating-mascot"]
    XCTAssertTrue(mascot.waitForExistence(timeout: 10))
    openMascotPetPicker(mascot, app: app)
    app.buttons["取消"].tap()
    XCTAssertTrue(mascot.waitForExistence(timeout: 10))
    XCTAssertTrue(mascot.isHittable, "取消形象弹窗后，助手应恢复显示和交互")

    openMascotPetPicker(mascot, app: app)
    tap(app.buttons["native-agent-pet-option-测试渲染助手"], app: app)
    app.buttons["保存"].tap()
    let renderer = app.buttons["native-agent-plugin-pet-renderer"]
    XCTAssertTrue(renderer.waitForExistence(timeout: 15))
    let initialReady = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "hittable == true"), object: renderer)
    let initialResult = await XCTWaiter.fulfillment(of: [initialReady], timeout: 10)
    XCTAssertEqual(
      initialResult, .completed,
      "保存形象后应恢复交互：\(renderer.value ?? "无状态")")
    XCTAssertFalse(mascot.exists, "有效的插件入口应实际挂载，不能回退到内置形象冒充成功")
    for _ in 0..<2 {
      renderer.tap()
      XCTAssertTrue(app.buttons["native-agent-sheet-close"].waitForExistence(timeout: 8))
      app.buttons["native-agent-sheet-close"].tap()
      XCTAssertTrue(renderer.waitForExistence(timeout: 8))
      let restored = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "hittable == true"), object: renderer)
      let result = await XCTWaiter.fulfillment(of: [restored], timeout: 8)
      if result != .completed {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
      }
      XCTAssertEqual(
        result, .completed,
        "关闭聊天弹窗后，插件形象应恢复交互：\(renderer.value ?? "无状态") frame=\(renderer.frame)")
    }

    tap(tabButton("我的", app: app), app: app)
    XCTAssertTrue(renderer.waitForExistence(timeout: 8))
    tap(tabButton("发现", app: app), app: app)
    XCTAssertTrue(renderer.waitForExistence(timeout: 8))

    tap(renderer, app: app)
    XCTAssertTrue(app.buttons["native-agent-pet-picker"].waitForExistence(timeout: 8))
    app.buttons["native-agent-pet-picker"].tap()
    tap(app.buttons["native-agent-pet-option-测试舞台助手"], app: app)
    app.buttons["保存"].tap()
    XCTAssertTrue(app.buttons["native-agent-sheet-close"].waitForExistence(timeout: 8))
    app.buttons["native-agent-sheet-close"].tap()
    let stage = app.buttons["native-agent-plugin-pet-stage"]
    for _ in 0..<2 {
      XCTAssertTrue(stage.waitForExistence(timeout: 15))
      XCTAssertTrue(stage.isHittable, "关闭形象选择或聊天弹窗后，全屏舞台应恢复显示")
      tap(stage, app: app)
      XCTAssertTrue(app.buttons["native-agent-sheet-close"].waitForExistence(timeout: 8))
      app.buttons["native-agent-sheet-close"].tap()
    }
    XCTAssertTrue(stage.waitForExistence(timeout: 8))
    XCTAssertTrue(stage.isHittable)
    XCTAssertFalse(mascot.exists)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/user/config/AgentPet"], 2)
    XCTAssertEqual(counts["a"]?["pet-resource-first-401"], 1)
    XCTAssertEqual(
      counts["a"]?["GET api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js"], 2)
    XCTAssertGreaterThan(counts["a"]?["GET api/v1/media/source"] ?? 0, sourceRequestsBefore)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 系统密码保存提示可能晚于长按出现；关闭该提示后重新展开菜单，避免滚动不存在的菜单项。
  private func openMascotPetPicker(_ mascot: XCUIElement, app: XCUIApplication) {
    _ = dismissSystemPasswordSavePromptIfPresent(app)
    mascot.press(forDuration: 1)
    if dismissSystemPasswordSavePromptIfPresent(app) {
      mascot.press(forDuration: 1)
    }
    let action = app.buttons["更换助手形象"]
    XCTAssertTrue(action.waitForExistence(timeout: 8))
    guard action.exists else { return }
    action.tap()
    XCTAssertTrue(app.navigationBars["更换助手形象"].waitForExistence(timeout: 8))
  }

  /// Telegram 记录排在首位时自动恢复当前账号会话，手动查看其他身份历史禁止发送，并可直接新建。
  func testNativeAgentForeignChannelHistoryIsReadOnly() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-v2-foreign-first")
    defer { app.terminate() }
    try await openAgentConversation(app)
    XCTAssertTrue(app.staticTexts["推荐一部科幻片"].waitForExistence(timeout: 12))
    XCTAssertFalse(app.staticTexts["Telegram 中已完成的任务"].exists)
    tap(app.buttons["native-agent-sessions"], app: app)
    let foreign = app.buttons["native-agent-session-telegram-history"]
    XCTAssertTrue(foreign.waitForExistence(timeout: 10))
    tap(foreign, app: app)
    let readOnly = app.buttons["native-agent-new-writable-session"]
    XCTAssertTrue(readOnly.waitForExistence(timeout: 12))
    XCTAssertTrue(app.staticTexts["Telegram 中已完成的任务"].exists)
    XCTAssertFalse(app.textFields["native-agent-input"].isEnabled)
    tap(readOnly, app: app)
    XCTAssertTrue(app.textFields["native-agent-input"].isEnabled)
    XCTAssertFalse(app.staticTexts["Telegram 中已完成的任务"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/sessions/prepare"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/sessions/telegram-history"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 仅在详情明确授权后允许接续，追问只写入本次新会话并能按新实例恢复回执。
  func testNativeAgentContinueChannel() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-v2-continue")
    defer { app.terminate() }
    try await openAgentConversation(app)
    XCTAssertTrue(app.staticTexts["推荐一部科幻片"].waitForExistence(timeout: 12))
    tap(app.buttons["native-agent-sessions"], app: app)
    let foreign = app.buttons["native-agent-session-telegram-history"]
    XCTAssertTrue(foreign.waitForExistence(timeout: 10))
    tap(foreign, app: app)
    let action = app.buttons["native-agent-continue-channel"]
    XCTAssertTrue(action.waitForExistence(timeout: 12))
    XCTAssertFalse(app.textFields["native-agent-input"].isEnabled)
    tap(action, app: app)
    XCTAssertTrue(action.waitForNonExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["Telegram 中已完成的任务"].exists)
    try await sendAgentFixtureText("history-test", app: app)
    XCTAssertTrue(app.staticTexts["版本回执已确认"].waitForExistence(timeout: 20))
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/sessions/prepare"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/sessions/telegram-history"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 明确业务拒绝退回草稿并展示原始原因，不以未知回执覆盖它或自动重发。
  func testNativeAgentRejectedInputReturnsDraft() async throws {
    try await verifyRejectedAgentInput(mode: "agent-v2-rejected", reason: "合成服务明确拒绝本次输入")
  }

  /// HTTP 校验拒绝也不留下永久未确认的输入。
  func testNativeAgentHTTPRejectedInputReturnsDraft() async throws {
    try await verifyRejectedAgentInput(
      mode: "agent-v2-http-rejected", reason: "当前会话不存在或不属于当前账号，请新建对话后重试。")
  }

  /// 通过真实输入按钮触发一次发送，等待读取与状态收敛后检查无轮询、无重发、无内容丢失。
  private func verifyRejectedAgentInput(mode: String, reason: String) async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: mode)
    defer { app.terminate() }
    try await openAgentConversation(app)
    XCTAssertTrue(app.staticTexts["已检索 TMDB 评分"].waitForExistence(timeout: 10))
    try await sendAgentFixtureText("history-test", app: app)
    let feedback = app.staticTexts["native-agent-feedback"]
    XCTAssertTrue(feedback.waitForExistence(timeout: 12))
    XCTAssertEqual(feedback.label, reason)
    XCTAssertEqual(app.textFields["native-agent-input"].value as? String, "history-test")
    XCTAssertFalse(app.buttons["native-agent-reload-history"].exists)
    XCTAssertFalse(app.descendants(matching: .any)["native-agent-unconfirmed-divider"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/sessions/sess-1"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 新会话首帧前中断后自动核对回执，保留输入且不弹出保存状态。
  func testNativeAgentNewHistoryReceipt() async throws {
    try await verifyHistoryRecovery(newSession: true)
  }

  /// 已有会话断流只读查询，服务端明确提交后才以完整答复替换流式片段。
  func testNativeAgentExistingHistoryReceipt() async throws {
    try await verifyHistoryRecovery(newSession: false)
  }

  /// 目录首批以外的老会话可打开，续页失败只重试原页，重复条目不停止分页。
  func testNativeAgentDirectoryOpensOlderSession() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-directory-pages")
    defer { app.terminate() }
    try await openAgentConversation(app)
    XCTAssertTrue(app.staticTexts["已检索 TMDB 评分"].waitForExistence(timeout: 10))
    tap(app.buttons["native-agent-sessions"], app: app)
    let content = app.scrollViews["native-agent-sessions-scroll"]
    XCTAssertTrue(content.waitForExistence(timeout: 10))
    let more = app.buttons["native-agent-sessions-next-page"]
    XCTAssertTrue(more.waitForExistence(timeout: 10))
    for _ in 0..<10 where !more.isHittable { content.swipeUp() }
    XCTAssertTrue(more.isHittable)
    more.tap()
    let retry = app.buttons.matching(identifier: "native-agent-sessions-next-page")
      .matching(NSPredicate(format: "label == %@", "目录读取失败，重试")).firstMatch
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    retry.tap()
    let older = app.buttons.matching(identifier: "native-agent-sessions-next-page")
      .matching(NSPredicate(format: "label == %@", "查看更早会话")).firstMatch
    XCTAssertTrue(older.waitForExistence(timeout: 10))
    older.tap()
    let target = app.buttons["native-agent-session-sess-61"]
    XCTAssertTrue(target.waitForExistence(timeout: 10))
    if !target.isHittable { content.swipeUp() }
    XCTAssertFalse(more.exists)
    capture("agent-older-session-list")
    target.tap()
    XCTAssertTrue(app.staticTexts["助手旧会话正文 61"].waitForExistence(timeout: 12))
    XCTAssertFalse(content.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["agent-directory:page:2"], 2)
    XCTAssertEqual(counts["a"]?["agent-directory:page:3"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/sessions/sess-61"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 切出慢任务后从历史列表重开，连续失败计数只在相邻故障间累积，最终回执解除忙碌。
  func testNativeAgentReopenedTaskRecoversAfterIntermittentFailures() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-v2-reopen")
    defer { app.terminate() }
    try await openAgentConversation(app)
    XCTAssertTrue(app.staticTexts["已检索 TMDB 评分"].waitForExistence(timeout: 10))
    try await sendAgentFixtureText("history-test", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    XCTAssertTrue(app.staticTexts["断流前的正文"].waitForExistence(timeout: 10))
    tap(app.buttons["native-agent-new"], app: app)
    XCTAssertTrue(app.staticTexts["MoviePilot 智能助手"].waitForExistence(timeout: 8))
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-main-released")
    XCTAssertFalse(app.staticTexts["断流前的正文"].exists)
    let before = try await stats()
    XCTAssertEqual(before["a"]?["agent-history-queries"] ?? 0, 0)
    tap(app.buttons["native-agent-sessions"], app: app)
    let history = app.buttons["native-agent-session-sess-1"]
    XCTAssertTrue(history.waitForExistence(timeout: 10))
    tap(history, app: app)
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["断流前的正文"].exists)
    XCTAssertTrue(app.staticTexts["版本回执已确认"].waitForExistence(timeout: 35))
    XCTAssertFalse(app.staticTexts["断流前的正文"].exists)
    XCTAssertFalse(app.buttons["native-agent-stop"].exists)
    XCTAssertFalse(app.staticTexts["native-agent-processing-status"].exists)
    XCTAssertTrue(app.buttons["native-agent-send"].exists)
    XCTAssertEqual(
      app.staticTexts.matching(NSPredicate(format: "label == %@", "history-test")).count, 1)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["agent-history-queries"], 9)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["agent-main-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 从助手消息点击受保护语音，朗读动作应停止附件，并在离开会话后撤销操作。
  func testNativeAgentAudioAndSpeech() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-v2-audio")
    defer { app.terminate() }
    try await openAgentConversation(app)
    let audio = app.buttons["native-agent-audio-示例语音.wav"]
    let speech = app.buttons["native-agent-speak-m2"]
    XCTAssertTrue(audio.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-agent-speak-m1"].exists)
    tap(audio, app: app)
    let playing = audio.wait(for: \.label, toEqual: "示例语音.wav, 播放中…", timeout: 8)
    let started = try await stats()
    XCTAssertEqual(started["a"]?["GET api/v1/message/agent/file/sample"], 1)
    XCTAssertTrue(playing, audio.label)
    capture("agent-audio-playing")
    tap(speech, app: app)
    XCTAssertTrue(speech.wait(for: \.label, toEqual: "停止朗读", timeout: 5))
    XCTAssertTrue(audio.label.contains("点击播放语音"))
    tap(app.buttons["native-agent-new"], app: app)
    XCTAssertTrue(app.staticTexts["MoviePilot 智能助手"].waitForExistence(timeout: 10))
    XCTAssertFalse(speech.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/file/sample"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 图片完成校验后可进入预览，文件使用系统分享并且各自只取回一次。
  func testNativeAgentImageAndFile() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-v2-documents")
    defer { app.terminate() }
    try await openAgentConversation(app)
    let image = app.buttons["native-agent-image-示例图片.png"].firstMatch
    XCTAssertTrue(image.waitForExistence(timeout: 12))
    tap(image, app: app)
    XCTAssertTrue(app.navigationBars["示例图片.png"].waitForExistence(timeout: 8))
    capture("agent-image-preview")
    let closePreview = app.buttons["native-agent-image-close"].firstMatch
    XCTAssertTrue(closePreview.waitForExistence(timeout: 5))
    closePreview.tap()

    let file = app.buttons["native-agent-file-示例文档.txt"]
    XCTAssertTrue(file.waitForExistence(timeout: 8))
    tap(file, app: app)
    let shareContents = app.descendants(matching: .any).matching(
      NSPredicate(format: "label IN %@", ["Copy", "复制", "拷贝", "Text Document", "文本文档"])
    ).firstMatch
    XCTAssertTrue(shareContents.waitForExistence(timeout: 12))
    capture("agent-document-share")
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/file/picture"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/file/document"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 智能助手在 sheet 内通过「+」菜单打开系统相册与文件选择器后，悬浮助手窗口应隐藏且选择器均可正常响应取消并返回对话页。
  func testNativeAgentPhotoAndFilePickersInteractive() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(
      extra: ["-nativeV2.showFloatingAssistant", "YES", "-nativeV2.mascot.x", "0.5"])
    defer { app.terminate() }
    try await openAgentConversation(app)

    let mascot = app.buttons["native-agent-floating-mascot"]
    let sheetClose = app.buttons["native-agent-sheet-close"]
    let addButton = app.buttons["添加图片或文件"]
    XCTAssertTrue(addButton.waitForExistence(timeout: 12))
    XCTAssertFalse(mascot.exists, "打开智能助手弹窗后悬浮助手窗口应隐藏")

    // 通过「+」打开「发送图片」，验证菜单退场后相册选择器可正常取消返回且悬浮窗隐藏。
    addButton.tap()
    let sendPhoto = app.buttons["发送图片"]
    XCTAssertTrue(sendPhoto.waitForExistence(timeout: 8))
    sendPhoto.tap()

    let photoCancel = app.buttons.matching(
      NSPredicate(
        format: "identifier != 'native-agent-sheet-close' AND label IN %@",
        ["取消", "Cancel"])
    ).firstMatch
    XCTAssertTrue(photoCancel.waitForExistence(timeout: 15), "系统相册选择器应显示可点击的取消按钮")
    XCTAssertFalse(mascot.exists, "系统相册选择器显示期间悬浮助手窗口不应挂载在上层")
    XCTAssertTrue(photoCancel.isHittable, "系统相册取消按钮应可点击")
    photoCancel.tap()
    XCTAssertTrue(
      sheetClose.waitForExistence(timeout: 10),
      "取消相册选择器后应返回智能助手对话页")
    XCTAssertTrue(sheetClose.isHittable, "取消相册选择器后对话页应恢复可交互")

    // 再次通过「+」打开「发送文件」，验证文件选择器可正常取消返回，且可连续打开。
    XCTAssertTrue(addButton.waitForExistence(timeout: 8))
    addButton.tap()
    let sendFile = app.buttons["发送文件"]
    XCTAssertTrue(sendFile.waitForExistence(timeout: 8))
    sendFile.tap()

    let fileCancel = app.buttons.matching(
      NSPredicate(
        format: "identifier != 'native-agent-sheet-close' AND label IN %@",
        ["取消", "Cancel"])
    ).firstMatch
    XCTAssertTrue(fileCancel.waitForExistence(timeout: 15), "系统文件选择器应显示可点击的取消按钮")
    XCTAssertFalse(mascot.exists, "系统文件选择器显示期间悬浮助手窗口不应挂载在上层")
    XCTAssertTrue(fileCancel.isHittable, "系统文件取消按钮应可点击")
    fileCancel.tap()
    XCTAssertTrue(
      sheetClose.waitForExistence(timeout: 10),
      "取消文件选择器后应返回智能助手对话页")
    XCTAssertTrue(sheetClose.isHittable, "取消文件选择器后对话页应恢复可交互")

    // 关闭智能助手弹窗后悬浮助手窗口应自动恢复显示并可再次点击打开对话页。
    sheetClose.tap()
    XCTAssertTrue(mascot.waitForExistence(timeout: 10), "关闭弹窗后悬浮助手应恢复显示")
    try await openAgentConversation(app)
    XCTAssertTrue(sheetClose.waitForExistence(timeout: 10), "恢复显示的悬浮助手应可再次点击打开对话页")
  }

  /// 仅有服务端历史时仍可在连续四次失败后手动重读，且不提供放弃本地内容的按钮。
  func testNativeAgentManualReadAfterRepeatedFailures() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-v2-manual")
    defer { app.terminate() }
    try await openAgentConversation(app)
    let reload = app.buttons["native-agent-reload-history"]
    XCTAssertTrue(reload.waitForExistence(timeout: 25))
    XCTAssertTrue(app.staticTexts["已检索 TMDB 评分"].exists)
    XCTAssertFalse(app.buttons["native-agent-discard-unconfirmed"].exists)
    XCTAssertFalse(app.buttons["native-agent-stop"].exists)
    let before = try await stats()
    XCTAssertEqual(before["a"]?["agent-history-queries"], 5)
    tap(reload, app: app)
    XCTAssertTrue(app.staticTexts["会话已恢复"].waitForExistence(timeout: 10))
    XCTAssertFalse(reload.exists)
    XCTAssertFalse(app.staticTexts["已检索 TMDB 评分"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["agent-history-queries"], 6)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 通过页面输入和真实回环 HTTP 验证协商、会话身份与无重放约束。
  private func verifyHistoryRecovery(newSession: Bool) async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(
      mode: newSession ? "agent-v2-new" : "agent-v2-existing")
    defer { app.terminate() }
    try await openAgentConversation(app)
    if newSession {
      XCTAssertTrue(app.staticTexts["MoviePilot 智能助手"].waitForExistence(timeout: 10))
    } else {
      XCTAssertTrue(app.staticTexts["已检索 TMDB 评分"].waitForExistence(timeout: 10))
    }
    try await sendAgentFixtureText("history-test", app: app)
    if newSession {
      XCTAssertTrue(app.staticTexts["history-test"].waitForExistence(timeout: 10))
      XCTAssertFalse(app.descendants(matching: .any)["native-agent-unconfirmed-divider"].exists)
      XCTAssertFalse(app.buttons["native-agent-discard-unconfirmed"].exists)
      XCTAssertFalse(app.buttons["native-agent-reload-history"].exists)
    }
    XCTAssertTrue(app.staticTexts["版本回执已确认"].waitForExistence(timeout: 15))
    XCTAssertFalse(app.staticTexts["断流前的正文"].exists)
    XCTAssertEqual(
      app.staticTexts.matching(NSPredicate(format: "label == %@", "history-test")).count, 1)
    XCTAssertFalse(app.buttons["native-agent-reload-history"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/history-capabilities"], 1)
    XCTAssertEqual(
      counts["a"]?["POST api/v1/message/agent/sessions/prepare"] ?? 0, newSession ? 1 : 0)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["agent-history-queries"], 2)
    XCTAssertTrue(
      counts["a"]?.keys.filter { $0.hasPrefix("PUT api/v1/message/agent/") }.isEmpty == true)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// P6.5：验证原生智能助手 SSE 流式回复解析、工具调用摘要与历史会话读取，零 WebView。
  func testNativeAgentChatStreamAndSessionHistory() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    try await openAgentConversation(app)

    let input = app.textFields["native-agent-input"]
    XCTAssertTrue(input.waitForExistence(timeout: 10))
    input.tap()
    input.typeText("推荐电影")
    let sendBtn = app.buttons["native-agent-send"]
    XCTAssertTrue(sendBtn.waitForExistence(timeout: 8))
    sendBtn.tap()
    XCTAssertTrue(app.staticTexts["已检索本地媒体库与订阅"].waitForExistence(timeout: 10))

    let sessionsBtn = app.buttons["native-agent-sessions"]
    XCTAssertTrue(sessionsBtn.waitForExistence(timeout: 8))
    tap(sessionsBtn, app: app)
    let firstSession = app.buttons["native-agent-session-sess-1"]
    XCTAssertTrue(firstSession.waitForExistence(timeout: 10))
    // 启动恢复可能已读取最近会话；只要求本次手动打开新增一次读取。
    let beforeOpen = try await stats()["a"]?["GET api/v1/message/agent/sessions/sess-1"] ?? 0
    firstSession.tap()
    XCTAssertTrue(app.staticTexts["已检索 TMDB 评分"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/sessions/sess-1"], beforeOpen + 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 历史替换必须更新指定旧卡片，当前回复仍继续；客户端不能整段回写与后台落库竞争。
  func testNativeAgentHistoricalReplacementKeepsCurrentReply() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-message-replacement")
    defer { app.terminate() }
    try await openAgentConversation(app)

    tap(app.buttons["native-agent-sessions"], app: app)
    let history = app.buttons["native-agent-session-sess-1"]
    XCTAssertTrue(history.waitForExistence(timeout: 10))
    tap(history, app: app)
    XCTAssertTrue(app.staticTexts["已检索 TMDB 评分"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["旧附件.txt"].exists)

    let input = app.textFields["native-agent-input"]
    tap(input, app: app)
    input.typeText("更新历史卡片")
    tap(app.buttons["native-agent-send"], app: app)
    XCTAssertTrue(app.staticTexts["当前回复保留"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["已更新的合成选择"].exists)
    XCTAssertFalse(app.staticTexts["已检索 TMDB 评分"].exists)
    XCTAssertFalse(app.staticTexts["旧附件.txt"].exists)
    XCTAssertFalse(app.staticTexts["推荐观看《合成电影 101》，评分 8.4。"].exists)

    // 实时断言完成后才重读，不能由后端历史掩盖客户端错误的 message_update 路由。
    tap(app.buttons["native-agent-sessions"], app: app)
    XCTAssertTrue(history.waitForExistence(timeout: 10))
    tap(history, app: app)
    XCTAssertTrue(app.staticTexts["当前回复保留"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["已更新的合成选择"].exists)
    XCTAssertFalse(app.staticTexts["已检索 TMDB 评分"].exists)
    XCTAssertEqual(app.webViews.count, 0)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertFalse((counts["a"] ?? [:]).keys.contains { $0.hasPrefix("PUT api/v1/message/agent/") })
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 启动目录读取期间新建会话，迟到目录只能更新列表，不能再打开原历史。
  func testNativeAgentNewConversationRejectsLateBootstrap() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-bootstrap-delayed")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await waitForAgentFixtureCount("agent-bootstrap-delayed-waiting")
    let newConversation = app.buttons["native-agent-new"]
    XCTAssertTrue(newConversation.waitForExistence(timeout: 5))
    tap(newConversation, app: app)
    try await configure("a", mode: "ready")
    try await waitForAgentFixtureCount("agent-bootstrap-delayed-released")
    XCTAssertTrue(app.staticTexts["MoviePilot 智能助手"].waitForExistence(timeout: 8))
    // 放行目录后给生产 Store 完成 MainActor 续体；没有请求详情是拒绝迟到恢复的直接证据。
    try await Task.sleep(for: .seconds(1))
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/message/agent/sessions/sess-1"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["agent-bootstrap-delayed-timeout"] ?? 0, 0)
    XCTAssertFalse(app.staticTexts["已检索 TMDB 评分"].exists)
    XCTAssertFalse(app.staticTexts["推荐观看《合成电影 101》，评分 8.4。"].exists)
    XCTAssertTrue(app.textFields["native-agent-input"].isEnabled)
    XCTAssertEqual(app.webViews.count, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// HTTP200 的业务拒绝沿用真实 APIEnvelope 拦截，不选中卡片，也不发送后续流。
  func testNativeAgentCallbackBusinessFailureDoesNotContinue() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-callback-rejected")
    defer { app.terminate() }
    let choice = try await openAgentFixtureChoice(app)
    tap(choice, app: app)
    try await waitForAgentFixtureCount("POST api/v1/message/agent/callback")
    XCTAssertTrue(app.staticTexts["提交选择项失败，请稍后重试。"].waitForExistence(timeout: 8))
    XCTAssertTrue(choice.exists)
    XCTAssertFalse(app.staticTexts["已选择：合成选项"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 畸形 already_selected 不能降为 false 后执行，也不能把卡片标为已选择。
  func testNativeAgentMalformedCallbackDoesNotSelectOrContinue() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-callback-malformed")
    defer { app.terminate() }
    let choice = try await openAgentFixtureChoice(app)
    tap(choice, app: app)
    try await waitForAgentFixtureCount("POST api/v1/message/agent/callback")
    XCTAssertTrue(app.staticTexts["提交选择项失败，请稍后重试。"].waitForExistence(timeout: 8))
    XCTAssertTrue(choice.exists)
    XCTAssertFalse(app.staticTexts["已选择：合成选项"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 快速双击返回未领取的成功回执，实际 Store 仍只提交一次并以 false echo 与完整选择续发。
  func testNativeAgentCallbackDoubleTapContinuesOnceWithCompletePayload() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-callback-success")
    defer { app.terminate() }
    let choice = try await openAgentFixtureChoice(app)
    choice.doubleTap()
    XCTAssertTrue(app.staticTexts["已选择：合成选项"].waitForExistence(timeout: 8))
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "已收到「合成后续命令」"))
        .firstMatch.waitForExistence(timeout: 10))
    try await waitForAgentFixtureCount("agent-followup-selection-complete")
    // 选择被消费后没有第二个按钮可点击，给已排队的双击任务机会返回再核对网络次数。
    try await Task.sleep(for: .milliseconds(300))
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/callback"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    for key in [
      "agent-followup-echo-false", "agent-followup-original-m2",
      "agent-followup-session-sess-1", "agent-followup-selection-complete",
    ] {
      XCTAssertEqual(counts["a"]?[key], 1)
    }
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 首帧前断开，原卡片去除按钮后仍可主动核对未领取选择。
  func testNativeAgentInterruptedChoiceResumesOnce() async throws {
    try await verifyInterruptedChoice(claimed: false)
  }

  /// 已领取的执行只恢复记录，不能第二次提交同一命令。
  func testNativeAgentClaimedChoiceDoesNotResume() async throws {
    try await verifyInterruptedChoice(claimed: true)
  }

  /// 通过实际选择按钮和复查入口核对两次回调与每次续流的完整载荷。
  private func verifyInterruptedChoice(claimed: Bool) async throws {
    let app = try await signInToNativeBusiness(
      mode: claimed ? "agent-callback-claimed" : "agent-callback-resume")
    defer { app.terminate() }
    let choice = try await openAgentFixtureChoice(app)
    choice.tap()
    let recovery = app.buttons["native-agent-recover-agent-choice-fixture"]
    XCTAssertTrue(recovery.waitForExistence(timeout: 10))
    XCTAssertTrue(recovery.wait(for: \.isEnabled, toEqual: true, timeout: 10))
    XCTAssertTrue(app.staticTexts["已选择：合成选项"].exists)
    let initial = try await stats()
    XCTAssertEqual(initial["a"]?["POST api/v1/message/agent/callback"], 1)
    XCTAssertEqual(initial["a"]?["POST api/v1/message/agent/stream"], 1)
    recovery.doubleTap()
    try await waitForAgentFixtureCount("agent-rechecked")
    XCTAssertTrue(recovery.waitForNonExistence(timeout: 8))
    if !claimed {
      XCTAssertTrue(
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "已收到「合成后续命令」"))
          .firstMatch.waitForExistence(timeout: 10))
    }
    try await Task.sleep(for: .milliseconds(300))
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/callback"], 2)
    XCTAssertEqual(counts["a"]?["agent-rechecked"], 1)
    for key in [
      "POST api/v1/message/agent/stream", "agent-followup-selection-complete",
      "agent-followup-echo-false", "agent-followup-original-m2", "agent-followup-session-sess-1",
    ] {
      XCTAssertEqual(counts["a"]?[key], claimed ? 1 : 2)
    }
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 传统回调保留回执返回的原聊天字段；不代表当前页面已从真实历史取得该来源。
  func testNativeAgentTraditionalCallbackKeepsOriginalChat() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-callback-traditional")
    defer { app.terminate() }
    let choice = try await openAgentFixtureChoice(app)
    tap(choice, app: app)
    try await waitForAgentFixtureCount("agent-followup-original-chat")
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/callback"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["agent-followup-original-chat"], 1)
    XCTAssertEqual(counts["a"]?["agent-followup-original-m2"], 1)
    XCTAssertEqual(counts["a"]?["agent-followup-echo-false"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 传统回执的明确 null 清除旧标题和来源；真实续发必须原样保留选择 null，双击只消费一次。
  func testNativeAgentTraditionalCallbackNullClearsOldCardAndContinuesOnce() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-callback-traditional-null")
    defer { app.terminate() }
    let choice = try await openAgentFixtureChoice(app)
    XCTAssertTrue(app.staticTexts["待清除旧标题"].exists)
    XCTAssertTrue(app.staticTexts["待清除旧提示"].exists)
    choice.doubleTap()
    XCTAssertTrue(app.staticTexts["已选择：合成选项"].waitForExistence(timeout: 8))
    try await waitForAgentFixtureCount("agent-followup-selection-null-exact")
    XCTAssertTrue(app.staticTexts["待清除旧标题"].waitForNonExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["待清除旧提示"].exists)
    XCTAssertFalse(choice.exists)
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "已收到「CALLBACK:synthetic-traditional」")
      )
      .firstMatch.waitForExistence(timeout: 8))
    // 给已排队的双击回调机会返回；精确 null 计数来自真实 POST 载荷，未由夹具补齐。
    try await Task.sleep(for: .milliseconds(300))
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/callback"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    for key in [
      "agent-followup-original-message-null", "agent-followup-original-chat-null",
      "agent-followup-selection-null-exact", "agent-followup-echo-false",
      "agent-followup-session-sess-1",
    ] {
      XCTAssertEqual(counts["a"]?[key], 1)
    }
    XCTAssertEqual(app.webViews.count, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 回调等待期间新建会话，放行旧成功回执不能选中新卡片或发起旧会话续流。
  func testNativeAgentLateCallbackCannotWriteNewConversation() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-callback-delayed")
    defer { app.terminate() }
    let choice = try await openAgentFixtureChoice(app)
    tap(choice, app: app)
    try await waitForAgentFixtureCount("agent-callback-waiting")
    tap(app.buttons["native-agent-new"], app: app)
    XCTAssertTrue(app.staticTexts["MoviePilot 智能助手"].waitForExistence(timeout: 8))
    try await releaseAgentFixturePhase("callback")
    try await waitForAgentFixtureCount("agent-callback-released")
    try await Task.sleep(for: .milliseconds(500))
    XCTAssertFalse(app.staticTexts["已选择：合成选项"].exists)
    XCTAssertFalse(app.staticTexts["合成选择卡"].exists)
    XCTAssertTrue(app.staticTexts["MoviePilot 智能助手"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["agent-callback-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 同会话刷新历史不撤销在途选择事务；迟到合法回执仍产生唯一续发。
  func testNativeAgentSameSessionRefreshRetainsPendingCallback() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-callback-delayed")
    defer { app.terminate() }
    let choice = try await openAgentFixtureChoice(app)
    tap(choice, app: app)
    try await waitForAgentFixtureCount("agent-callback-waiting")
    let before = try await stats()["a"]?["GET api/v1/message/agent/sessions/sess-1"] ?? 0
    tap(app.buttons["native-agent-sessions"], app: app)
    let history = app.buttons["native-agent-session-sess-1"]
    XCTAssertTrue(history.waitForExistence(timeout: 8))
    tap(history, app: app)
    try await waitForAgentFixtureValue(
      "GET api/v1/message/agent/sessions/sess-1", equals: before + 1)
    XCTAssertTrue(choice.waitForExistence(timeout: 8))
    try await releaseAgentFixturePhase("callback")
    XCTAssertTrue(app.staticTexts["已选择：合成选项"].waitForExistence(timeout: 8))
    try await waitForAgentFixtureCount("agent-followup-selection-complete")
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/callback"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["agent-followup-echo-false"], 1)
    XCTAssertEqual(counts["a"]?["agent-callback-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 显式停止把运行工具收为取消并保留既有终态，旧连接放行的尾帧不能再推进消息。
  func testNativeAgentStopClosesRunningToolsAndRejectsLateTail() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-steering-fallback")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("开始任务", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    let pending = app.descendants(matching: .any)["native-agent-tool-tool-pending-running"]
    let finished = app.descendants(matching: .any)["native-agent-tool-tool-finished-done"]
    XCTAssertTrue(pending.waitForExistence(timeout: 8))
    XCTAssertTrue(finished.exists)
    tap(app.buttons["native-agent-stop"], app: app)
    try await waitForAgentFixtureCount("POST api/v1/message/agent/sessions/sess-1/stop")
    XCTAssertTrue(
      app.descendants(matching: .any)["native-agent-tool-tool-pending-cancelled"]
        .waitForExistence(timeout: 8))
    XCTAssertTrue(finished.exists)
    XCTAssertFalse(pending.exists)
    XCTAssertFalse(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-controlled-tail-attempted")
    try await Task.sleep(for: .milliseconds(500))
    XCTAssertFalse(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "主流后段")).firstMatch.exists)
    XCTAssertTrue(app.staticTexts["主流前段"].exists)
    XCTAssertTrue(finished.exists)
    XCTAssertFalse(pending.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["agent-main-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 没有 message/content 的外来 done 不能提前关闭当前请求或把运行工具改成错误。
  func testNativeAgentForeignDoneWithoutBodyKeepsCurrentRequestOpen() async throws {
    try await verifyNativeAgentForeignTerminal(mode: "agent-foreign-done")
  }

  /// 外来 error 只触发明确恢复提示，当前主流仍能接收自己的后续正文和终态。
  func testNativeAgentForeignErrorKeepsCurrentRequestOpen() async throws {
    try await verifyNativeAgentForeignTerminal(mode: "agent-foreign-error")
  }

  /// 外来终态已被实际 Store 消费后观察 Stop 和工具，再由网络屏障放行自有尾帧。
  private func verifyNativeAgentForeignTerminal(mode: String) async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: mode)
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证外来终态", app: app)
    try await waitForAgentFixtureCount("agent-foreign-terminal-sent")
    try await waitForAgentFixtureCount("agent-main-waiting")
    XCTAssertTrue(
      app.staticTexts["会话消息已变化，请重新打开会话记录。"].waitForExistence(timeout: 8))
    let running = app.descendants(matching: .any)["native-agent-tool-tool-foreign-pending-running"]
    XCTAssertTrue(running.waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    XCTAssertTrue(app.staticTexts["主流前段"].exists)
    XCTAssertFalse(app.staticTexts["不应显示的外来错误"].exists)
    XCTAssertFalse(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "自有终态前的后段")).firstMatch
        .exists)

    try await releaseAgentFixturePhase("main")
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "自有终态前的后段"))
        .firstMatch.waitForExistence(timeout: 8))
    XCTAssertTrue(
      app.descendants(matching: .any)["native-agent-tool-tool-foreign-pending-done"]
        .waitForExistence(timeout: 8))
    XCTAssertFalse(running.exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["不应显示的外来错误"].exists)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-agent-message-assistant-server-1"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["agent-foreign-terminal-sent"], 1)
    XCTAssertEqual(counts["a"]?["agent-main-released"], 1)
    XCTAssertEqual(counts["a"]?["agent-main-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/sessions/sess-1/stop"] ?? 0, 0)
    XCTAssertEqual(app.webViews.count, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 已知事件的嵌套字段错误只报告失败，保留旧正文；不允许半插入用户、continuation 或继续处理尾帧。
  func testNativeAgentMalformedKnownEventDoesNotPartiallyChangeTimeline() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-malformed-event")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证畸形事件", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    XCTAssertTrue(app.staticTexts["主流前段"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-controlled-tail-attempted")
    XCTAssertTrue(
      app.staticTexts["会话消息读取失败，请重新打开会话记录。"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["主流前段"].exists)
    XCTAssertFalse(app.staticTexts["不应插入的用户"].exists)
    XCTAssertFalse(app.staticTexts["不应接收的尾帧"].exists)
    XCTAssertFalse(
      app.descendants(matching: .any)["native-agent-message-malformed-user"].exists)
    XCTAssertFalse(
      app.descendants(matching: .any)["native-agent-message-malformed-continuation"].exists)
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("processing-done")
    try await releaseAgentFixturePhase("processing-check")
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    XCTAssertEqual(app.webViews.count, 0)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["agent-main-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 实际 HTTP ACK 必须读到 queued/done，主流保持打开；applied 后只保留一条本地追问并创建 continuation。
  func testNativeAgentSteeringAckKeepsMainAndMergesAppliedUser() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-steering-ack")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("开始任务", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    XCTAssertTrue(app.staticTexts["主流前段"].waitForExistence(timeout: 8))
    try await sendAgentFixtureText("实时补充", app: app)
    try await waitForAgentFixtureValue("POST api/v1/message/agent/stream", equals: 2)
    XCTAssertTrue(
      app.staticTexts["已将追问补充传达给正在执行的智能助手。"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForExistence(timeout: 8))
    XCTAssertFalse(
      app.descendants(matching: .any)["native-agent-message-assistant-server-2"].exists)
    try await releaseAgentFixturePhase("main")
    XCTAssertTrue(app.staticTexts["主流后段"].waitForExistence(timeout: 8))
    XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "实时补充")).count, 1)
    XCTAssertTrue(app.descendants(matching: .any)["native-agent-message-user-steering"].exists)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-agent-message-assistant-continuation"].exists)
    XCTAssertFalse(app.buttons["native-agent-stop"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["agent-main-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 初始详情 false 不能成为 SSE 意外 EOF 后后台任务已结束的依据。
  func testNativeAgentInitialFalseEOFConfirmsBackgroundProcessing() async throws {
    try await verifyAgentProcessingRecovery(mode: "agent-processing-false-eof")
  }

  /// 初始详情 true 的未完成流断开后保留正文，持续确认到服务端明确结束。
  func testNativeAgentInitialTrueEOFConfirmsBackgroundProcessing() async throws {
    try await verifyAgentProcessingRecovery(mode: "agent-processing-true-eof")
  }

  /// 初始 false 的畸形事件只能报告读取失败，不能把后台处理状态置为完成。
  func testNativeAgentInitialFalseMalformedConfirmsBackgroundProcessing() async throws {
    try await verifyAgentProcessingRecovery(mode: "agent-processing-false-malformed")
  }

  /// 初始 true 的畸形事件保留原始错误反馈，并由权威详情结束后台占用。
  func testNativeAgentInitialTrueMalformedConfirmsBackgroundProcessing() async throws {
    try await verifyAgentProcessingRecovery(mode: "agent-processing-true-malformed")
  }

  /// 正常 false 历史后的真实运输失败仍需查询后台，不能只清本地忙碌。
  func testNativeAgentInitialFalseNetworkFailureConfirmsBackgroundProcessing() async throws {
    try await verifyAgentProcessingRecovery(mode: "agent-processing-false-network")
  }

  /// 后台已知 true 的运输失败保留 last known，重试详情直到权威完成。
  func testNativeAgentInitialTrueNetworkFailureConfirmsBackgroundProcessing() async throws {
    try await verifyAgentProcessingRecovery(mode: "agent-processing-true-network")
  }

  /// 真实 Store 与 HTTP 屏障区分未知、仍在运行、权威完成，期间不重放业务动作。
  private func verifyAgentProcessingRecovery(mode: String) async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: mode)
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证后台状态恢复", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    XCTAssertTrue(app.staticTexts["断流前保留正文"].waitForExistence(timeout: 8))
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-recovery-read")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    let status = app.staticTexts["native-agent-processing-status"]
    XCTAssertTrue(status.waitForExistence(timeout: 8))
    XCTAssertEqual(status.label, "正在确认后台任务状态。")
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
    if mode.hasSuffix("-network") {
      // URLSession 的本地化运输错误因运行时而异；原反馈必须独立保留，不能被 quiet 状态覆盖。
      let feedback = app.staticTexts["native-agent-feedback"]
      XCTAssertTrue(feedback.exists)
      XCTAssertEqual(feedback.label, "智能助手服务暂不可用，请检查大模型配置或网络连接。")
      XCTAssertFalse(app.staticTexts["智能助手连接中断，请重新打开会话记录。"].exists)
      XCTAssertFalse(app.staticTexts["会话消息读取失败，请重新打开会话记录。"].exists)
    } else {
      let failure =
        mode.hasSuffix("-malformed")
        ? "会话消息读取失败，请重新打开会话记录。" : "智能助手连接中断，请重新打开会话记录。"
      XCTAssertTrue(app.staticTexts[failure].exists)
    }
    try await releaseAgentFixturePhase("processing-check")
    let running = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@", "后台任务仍在运行。"), object: status)
    XCTAssertEqual(XCTWaiter.wait(for: [running], timeout: 8), .completed)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
    try await releaseAgentFixturePhase("processing-done")
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    XCTAssertFalse(status.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["agent-processing-recovery-read"] ?? 0, 2)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/sessions/sess-1/stop"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["PUT api/v1/message/agent/sessions/sess-1/display"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["agent-main-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["agent-processing-check-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// HTTP 错误不能被当成后台已结束，恢复查询仍须重试到合法权威。
  func testNativeAgentProcessingHTTPFailureRetries() async throws {
    try await verifyAgentProcessingQueryFailure(kind: "http")
  }

  /// HTTP 200 业务拒绝保留后台未知，不得以空 data 解除忙碌。
  func testNativeAgentProcessingBusinessFailureRetries() async throws {
    try await verifyAgentProcessingQueryFailure(kind: "business")
  }

  /// 详情 JSON 截断必须显示确认失败并重试，不能补造 false。
  func testNativeAgentProcessingInvalidJSONRetries() async throws {
    try await verifyAgentProcessingQueryFailure(kind: "json")
  }

  /// 字符串 processing 不符合 Bool 合同，必须等待后续合法详情。
  func testNativeAgentProcessingInvalidDTORetries() async throws {
    try await verifyAgentProcessingQueryFailure(kind: "dto")
  }

  /// 独立屏障让失败反馈可观察，再由第二次真实 GET 给出 true 和最终 false。
  private func verifyAgentProcessingQueryFailure(kind: String) async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof-bad-\(kind)")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证确认失败重试", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    try await releaseAgentFixturePhase("processing-check")
    try await waitForAgentFixtureCount("agent-processing-retry-waiting")
    let status = app.staticTexts["native-agent-processing-status"]
    XCTAssertEqual(status.label, "后台任务状态确认失败，正在重试。")
    XCTAssertTrue(app.staticTexts["智能助手连接中断，请重新打开会话记录。"].exists)
    XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    capture("native-agent-processing-query-failed-\(kind)")
    try await releaseAgentFixturePhase("processing-retry")
    let running = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@", "后台任务仍在运行。"), object: status)
    XCTAssertEqual(XCTWaiter.wait(for: [running], timeout: 8), .completed)
    try await releaseAgentFixturePhase("processing-done")
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    XCTAssertFalse(status.exists)
    let counts = try await stats()
    XCTAssertGreaterThanOrEqual(counts["a"]?["agent-processing-recovery-read"] ?? 0, 3)
    try await assertAgentProcessingReadOnlyEffects(counts, streams: 1, stops: 0)
  }

  /// 停止 HTTP 失败保留原任务状态，并自动确认真正的后台结果。
  func testNativeAgentStopFailureConfirmsBackgroundProcessing() async throws {
    try await verifyAgentProcessingStop(outcome: "failed")
  }

  /// 坏 stopped DTO 不能当停止成功，必须显示失败并重新确认。
  func testNativeAgentStopMalformedReceiptConfirmsBackgroundProcessing() async throws {
    try await verifyAgentProcessingStop(outcome: "malformed")
  }

  /// stopped=false 不含最终历史；必须等详情 GET 确认并同步已完成消息后才能解除忙碌。
  func testNativeAgentStopFalseReceiptShowsNoRunningTask() async throws {
    try await verifyAgentProcessingStop(outcome: "false")
  }

  /// 合法 stopped=true 显示明确停止反馈，额外 metadata 不影响解码。
  func testNativeAgentStopTrueReceiptShowsStoppedTask() async throws {
    try await verifyAgentProcessingStop(outcome: "true")
  }

  /// 停止回执扣住时仍是忙碌；只有合法回执或新的详情权威能够解除。
  private func verifyAgentProcessingStop(outcome: String) async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-true-stop-\(outcome)")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证停止回执", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    XCTAssertTrue(app.staticTexts["断流前保留正文"].waitForExistence(timeout: 8))
    tap(app.buttons["native-agent-stop"], app: app)
    try await waitForAgentFixtureCount("agent-processing-stop-waiting")
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("main")
    try await releaseAgentFixturePhase("processing-stop")
    if outcome == "failed" || outcome == "malformed" {
      XCTAssertTrue(app.staticTexts["停止后台任务失败，正在确认任务状态。"].waitForExistence(timeout: 8))
      try await waitForAgentFixtureCount("agent-processing-check-waiting")
      XCTAssertTrue(app.buttons["native-agent-stop"].exists)
      XCTAssertEqual(app.staticTexts["native-agent-processing-status"].label, "正在确认后台任务状态。")
      XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
      try await releaseAgentFixturePhase("processing-done")
      try await releaseAgentFixturePhase("processing-check")
      XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 10))
    } else {
      if outcome == "true" {
        XCTAssertTrue(app.staticTexts["已停止后台任务。"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
      } else {
        XCTAssertTrue(
          app.staticTexts["当前没有可停止的后台任务，正在确认最新会话记录。"]
            .waitForExistence(timeout: 8))
        try await waitForAgentFixtureCount("agent-processing-check-waiting")
        XCTAssertEqual(app.staticTexts["native-agent-processing-status"].label, "正在确认后台任务状态。")
        XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
        XCTAssertTrue(app.buttons["native-agent-stop"].exists)
        // stop=false 不作最终内容回执；只有真实详情给出 processing=false 才提交完成历史。
        try await releaseAgentFixturePhase("processing-done")
        try await releaseAgentFixturePhase("processing-check")
        XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 10))
      }
    }
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["native-agent-processing-status"].exists)
    let counts = try await stats()
    if outcome == "true" {
      XCTAssertEqual(counts["a"]?["agent-processing-recovery-read"] ?? 0, 0)
    } else if outcome == "false" {
      XCTAssertEqual(counts["a"]?["agent-processing-recovery-read"], 1)
    }
    try await assertAgentProcessingReadOnlyEffects(counts, streams: 1, stops: 1)
  }

  /// 旧 A 停止成功不能跨 A→B→A 代次清除新 A 后台待确认状态。
  func testNativeAgentLateStopTrueRequiresFreshAuthority() async throws {
    try await verifyAgentLateStop(outcome: "true")
  }

  /// 旧 A 的无任务回执也不能成为新 A 的后台状态权威。
  func testNativeAgentLateStopFalseRequiresFreshAuthority() async throws {
    try await verifyAgentLateStop(outcome: "false")
  }

  /// 旧 A 的停止失败不把旧错误反馈写入新 A，仍需独立确认。
  func testNativeAgentLateStopFailureRequiresFreshAuthority() async throws {
    try await verifyAgentLateStop(outcome: "failed")
  }

  /// 会话切回后先读 true，再放旧停止回执；新 quiet GET 才能证明最终完成。
  private func verifyAgentLateStop(outcome: String) async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-true-stop-late-\(outcome)")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证迟到停止", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    tap(app.buttons["native-agent-stop"], app: app)
    try await waitForAgentFixtureCount("agent-processing-stop-waiting")
    try await releaseAgentFixturePhase("main")
    try await selectAgentFixtureSession("sess-2", app: app)
    try await selectAgentFixtureSession("sess-1", app: app)
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    try await releaseAgentFixturePhase("processing-check")
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForExistence(timeout: 8))
    let before = try await stats()["a"]?["agent-processing-recovery-read"] ?? 0
    try await releaseAgentFixturePhase("processing-stop")
    for _ in 0..<60 {
      if try await stats()["a"]?["agent-processing-recovery-read"] ?? 0 > before { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    let after = try await stats()["a"]?["agent-processing-recovery-read"] ?? 0
    XCTAssertGreaterThan(after, before)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    XCTAssertFalse(app.staticTexts["已停止后台任务。"].exists)
    XCTAssertFalse(app.staticTexts["当前没有可停止的后台任务。"].exists)
    XCTAssertFalse(app.staticTexts["停止后台任务失败，正在确认任务状态。"].exists)
    try await releaseAgentFixturePhase("processing-done")
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    try await assertAgentProcessingReadOnlyEffects(stats(), streams: 1, stops: 1)
  }

  /// 离页暂停 quiet 查询，重新展示同一 Store 才恢复，并采用最终权威历史。
  func testNativeAgentProcessingPausesWhileDismissedAndResumes() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证离页恢复", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    try await releaseAgentFixturePhase("processing-check")
    let status = app.staticTexts["native-agent-processing-status"]
    let running = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@", "后台任务仍在运行。"), object: status)
    XCTAssertEqual(XCTWaiter.wait(for: [running], timeout: 8), .completed)
    tap(app.buttons["native-agent-sheet-close"], app: app)
    XCTAssertTrue(app.scrollViews["native-agent-scroll"].waitForNonExistence(timeout: 8))
    let before = try await stats()["a"]?["agent-processing-recovery-read"] ?? 0
    try await Task.sleep(for: .milliseconds(2300))
    let dismissedCounts = try await stats()
    XCTAssertEqual(dismissedCounts["a"]?["agent-processing-recovery-read"] ?? 0, before)
    try await releaseAgentFixturePhase("processing-done")
    try await openAgentConversation(app)
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    let counts = try await stats()
    XCTAssertGreaterThan(counts["a"]?["agent-processing-recovery-read"] ?? 0, before)
    try await assertAgentProcessingReadOnlyEffects(counts, streams: 1, stops: 0)
  }

  /// 等待间隔内快速关闭并重展多次，取消旧等待任务的 finally 不能永久阻止新查询。
  func testNativeAgentProcessingRapidReopenKeepsPolling() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证快速重展轮询", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    try await releaseAgentFixturePhase("processing-check")
    for _ in 0..<3 {
      let status = app.staticTexts["native-agent-processing-status"]
      let running = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "label == %@", "后台任务仍在运行。"), object: status)
      XCTAssertEqual(XCTWaiter.wait(for: [running], timeout: 8), .completed)
      let before = try await stats()["a"]?["agent-processing-recovery-read"] ?? 0
      tap(app.buttons["native-agent-sheet-close"], app: app)
      try await openAgentConversation(app)
      for _ in 0..<60 {
        if try await stats()["a"]?["agent-processing-recovery-read"] ?? 0 > before { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      let after = try await stats()["a"]?["agent-processing-recovery-read"] ?? 0
      XCTAssertGreaterThan(after, before)
      XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    }
    try await releaseAgentFixturePhase("processing-done")
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    try await assertAgentProcessingReadOnlyEffects(stats(), streams: 1, stops: 0)
  }

  /// 旧 quiet GET 跨新主流完成后迟到，必须由内容代次拒绝，再读新权威。
  func testNativeAgentStaleProcessingGETCannotReplaceNewReply() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof-stale")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("产生旧状态读取", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    try await sendAgentFixtureText("新的主请求", app: app)
    XCTAssertTrue(app.staticTexts["新的请求已完成"].waitForExistence(timeout: 8))
    try await releaseAgentFixturePhase("processing-check")
    try await waitForAgentFixtureCount("agent-processing-retry-waiting")
    XCTAssertTrue(app.staticTexts["新的请求已完成"].exists)
    XCTAssertFalse(app.staticTexts["过期状态快照不能覆盖新回复"].exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("processing-retry")
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["新的请求已完成"].exists)
    XCTAssertFalse(app.staticTexts["过期状态快照不能覆盖新回复"].exists)
    try await assertAgentProcessingReadOnlyEffects(stats(), streams: 2, stops: 0)
  }

  /// 从实际目录按钮切换会话，不直接构造 Store 私有代次。
  private func selectAgentFixtureSession(_ session: String, app: XCUIApplication) async throws {
    tap(app.buttons["native-agent-sessions"], app: app)
    let entry = app.buttons["native-agent-session-\(session)"]
    XCTAssertTrue(entry.waitForExistence(timeout: 8))
    tap(entry, app: app)
  }

  /// canonical 详情携带 client_session_id 证明时，仍须拦住该客户端会话尚在途的停止。
  func testNativeAgentCanonicalAliasCannotBypassPendingStop() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-true-stop-alias")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证已证明别名停止", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    tap(app.buttons["native-agent-stop"], app: app)
    try await waitForAgentFixtureCount("agent-processing-stop-waiting")
    try await releaseAgentFixturePhase("main")
    try await selectAgentFixtureSession("sess-2", app: app)
    try await selectAgentFixtureSession("sess-canonical", app: app)
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    try await releaseAgentFixturePhase("processing-check")
    try await sendAgentFixtureText("停止期间禁止经别名发送", app: app)
    XCTAssertTrue(app.staticTexts["正在停止后台任务，请稍后发送。"].waitForExistence(timeout: 8))
    let pending = try await stats()
    XCTAssertEqual(pending["a"]?["POST api/v1/message/agent/stream"], 1)
    let input = app.textFields["native-agent-input"]
    XCTAssertEqual(input.value as? String, "停止期间禁止经别名发送")
    // 清空被正确拒绝而保留的草稿后，主输入控件才显示停止/发送切换的真实状态。
    replacePlainText(input, with: "", app: app)
    dismissKeyboard(app)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("processing-stop")
    try await releaseAgentFixturePhase("processing-done")
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    let counts = try await stats()
    try await assertAgentProcessingReadOnlyEffects(counts, streams: 1, stops: 1)
  }

  /// 回调提交期间旧 quiet GET 不得替换选择或续流正文，续流结束后再读独立权威。
  func testNativeAgentProcessingGETCannotReplacePendingCallback() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof-callback")
    defer { app.terminate() }
    let choice = try await openAgentFixtureChoice(app)
    try await sendAgentFixtureText("验证后台查询与选择并发", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    reveal(choice, app: app)
    tap(choice, app: app)
    try await waitForAgentFixtureCount("agent-callback-waiting")
    try await releaseAgentFixturePhase("processing-check")
    try await waitForAgentFixtureCount("agent-processing-check-released")
    XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
    XCTAssertFalse(app.staticTexts["已选择：合成选项"].exists)
    let pending = try await stats()
    XCTAssertEqual(pending["a"]?["agent-processing-recovery-read"], 1)
    try await releaseAgentFixturePhase("callback")
    try await waitForAgentFixtureCount("agent-followup-selection-complete")
    try await waitForAgentFixtureCount("agent-processing-retry-waiting")
    let reply = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "已收到「合成后续命令」"))
      .firstMatch
    XCTAssertTrue(reply.waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["已选择：合成选项"].exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("processing-retry")
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 10))
    XCTAssertTrue(reply.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/callback"], 1)
    for key in [
      "agent-followup-echo-false", "agent-followup-original-m2",
      "agent-followup-session-sess-1", "agent-followup-selection-complete",
    ] {
      XCTAssertEqual(counts["a"]?[key], 1, key)
    }
    XCTAssertEqual(counts["a"]?["agent-callback-timeout"] ?? 0, 0)
    try await assertAgentProcessingReadOnlyEffects(counts, streams: 2, stops: 0)
  }

  /// 手动同会话读取优先于在途 quiet GET；旧 false 不能覆盖较新的 true 历史。
  func testNativeAgentProcessingGETCannotReplaceManualHistory() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof-manual")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证手动刷新优先", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    try await selectAgentFixtureSession("sess-1", app: app)
    try await waitForAgentFixtureCount("agent-processing-retry-waiting")
    try await releaseAgentFixturePhase("processing-retry")
    XCTAssertTrue(app.staticTexts["手动读取仍在运行"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("processing-check")
    try await waitForAgentFixtureCount("agent-processing-final-waiting")
    XCTAssertTrue(app.staticTexts["手动读取仍在运行"].exists)
    XCTAssertFalse(app.staticTexts["旧quiet状态快照不能覆盖手动读取"].exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("processing-final")
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["旧quiet状态快照不能覆盖手动读取"].exists)
    try await assertAgentProcessingReadOnlyEffects(stats(), streams: 1, stops: 0)
  }

  /// processing=true 的安全非空快照可展示中间结果，仍须等待 false 才解除后台忙碌。
  func testNativeAgentProcessingTrueHistoryShowsIntermediateResult() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof-nonempty")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证后台中间结果", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    try await releaseAgentFixturePhase("processing-check")
    XCTAssertTrue(app.staticTexts["后台已保存的中间结果"].waitForExistence(timeout: 8))
    XCTAssertEqual(app.staticTexts["native-agent-processing-status"].label, "后台任务仍在运行。")
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    XCTAssertTrue(app.staticTexts["智能助手连接中断，请重新打开会话记录。"].exists)
    capture("native-agent-processing-intermediate-result")
    try await releaseAgentFixturePhase("processing-done")
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["native-agent-processing-status"].exists)
    try await assertAgentProcessingReadOnlyEffects(stats(), streams: 1, stops: 0)
  }

  /// 真实退出后用同值合成令牌重新登录；取消或迟到返回的旧认证 GET 均不能写入新 Store。
  func testNativeAgentProcessingGETCannotCrossReauthentication() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof-auth")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("验证重新认证隔离", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    tap(app.buttons["native-agent-sheet-close"], app: app)
    openSettingsHub(app: app)
    tap(app.buttons["native-v2-logout"], app: app)
    let confirm = app.alerts["退出登录"].buttons["退出登录"]
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    confirm.tap()
    let username = app.textFields["native-v2-username"]
    XCTAssertTrue(username.waitForExistence(timeout: 10))
    replacePlainText(username, with: "native-a", app: app)
    let password = app.secureTextFields["native-v2-password"]
    focusTextField(password, app: app)
    password.typeText("fixture-a123")
    dismissKeyboard(app)
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("发现", app: app).waitForExistence(timeout: 15))
    try await openAgentConversation(app)
    XCTAssertTrue(app.staticTexts["新认证会话独立历史"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("processing-check")
    try await waitForAgentFixtureCount("agent-processing-check-released")
    var delivered = 0
    var disconnected = 0
    for _ in 0..<100 {
      let counts = try await stats()["a"] ?? [:]
      delivered = counts["agent-processing-auth-response-written"] ?? 0
      disconnected = counts["agent-processing-auth-response-disconnected"] ?? 0
      if delivered + disconnected > 0 { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    // 登出会使旧 APIClient.invalidateAndCancel；服务端应明确观察到完整响应写出或旧连接撤销。
    XCTAssertEqual(delivered + disconnected, 1)
    // 服务端已确认旧响应成功写入仍在途的 socket；给 MainActor 消费一个短调度窗口后检查新认证。
    try await Task.sleep(for: .milliseconds(500))
    XCTAssertTrue(app.staticTexts["新认证会话独立历史"].exists)
    XCTAssertFalse(app.staticTexts["旧认证状态快照不能覆盖新会话"].exists)
    XCTAssertFalse(app.staticTexts["native-agent-processing-status"].exists)
    XCTAssertFalse(app.buttons["native-agent-stop"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["agent-processing-auth-login"], 2)
    XCTAssertEqual(counts["a"]?["agent-processing-recovery-read"], 1)
    XCTAssertEqual(counts["a"]?["agent-processing-auth-response-written"] ?? 0, delivered)
    XCTAssertEqual(counts["a"]?["agent-processing-auth-response-disconnected"] ?? 0, disconnected)
    try await assertAgentProcessingReadOnlyEffects(counts, streams: 1, stops: 0)
  }

  /// 第一条流断开而另一条流仍开放时不查询历史，第二条流完成后才确认后台状态。
  func testNativeAgentProcessingWaitsForAllParallelStreams() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof-parallel")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("先发起第一条任务", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await sendAgentFixtureText("再发起并行任务", app: app)
    try await waitForAgentFixtureCount("agent-parallel-waiting")
    XCTAssertTrue(app.staticTexts["并行流前段"].waitForExistence(timeout: 8))
    try await releaseAgentFixturePhase("main")
    XCTAssertTrue(app.staticTexts["智能助手连接中断，请重新打开会话记录。"].waitForExistence(timeout: 8))
    let open = try await stats()
    XCTAssertEqual(open["a"]?["agent-processing-recovery-read"] ?? 0, 0)
    XCTAssertTrue(app.staticTexts["并行流前段"].exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("parallel")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "并行流后段"))
        .firstMatch.waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("processing-check")
    let status = app.staticTexts["native-agent-processing-status"]
    let running = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@", "后台任务仍在运行。"), object: status)
    XCTAssertEqual(XCTWaiter.wait(for: [running], timeout: 8), .completed)
    try await releaseAgentFixturePhase("processing-done")
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 12))
    XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
    XCTAssertTrue(app.staticTexts["并行流前段并行流后段"].exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["agent-parallel-timeout"] ?? 0, 0)
    try await assertAgentProcessingReadOnlyEffects(counts, streams: 2, stops: 0)
  }

  /// start 后合法 ACK done 只结束追问，后台恢复需求仍须新的权威 GET。
  func testNativeAgentProcessingExplicitAckDoneKeepsRecovery() async throws {
    try await verifyAgentProcessingAck(variant: "explicit-done")
  }

  /// start 后合法 ACK error 只报告追问失败，不能解除后台恢复需求。
  func testNativeAgentProcessingExplicitAckErrorKeepsRecovery() async throws {
    try await verifyAgentProcessingAck(variant: "explicit-error")
  }

  /// 没有 start 的直接 ACK done 也不能把待确认后台状态清为空闲。
  func testNativeAgentProcessingDirectAckDoneKeepsRecovery() async throws {
    try await verifyAgentProcessingAck(variant: "direct-done")
  }

  /// 没有 start 的直接 ACK error 后仍须确认原后台任务。
  func testNativeAgentProcessingDirectAckErrorKeepsRecovery() async throws {
    try await verifyAgentProcessingAck(variant: "direct-error")
  }

  /// 真实 steering 响应在终态前扣住，旧 GET 被拒绝，终态后新的 false 才能结束恢复。
  private func verifyAgentProcessingAck(variant: String) async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "agent-processing-false-eof-ack-\(variant)")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("先产生后台恢复需求", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    try await releaseAgentFixturePhase("main")
    try await waitForAgentFixtureCount("agent-processing-check-waiting")
    try await sendAgentFixtureText("恢复期间补充要求", app: app)
    try await waitForAgentFixtureCount("agent-ack-waiting")
    try await releaseAgentFixturePhase("processing-check")
    try await waitForAgentFixtureCount("agent-processing-check-released")
    try await Task.sleep(for: .milliseconds(500))
    let pending = try await stats()
    XCTAssertEqual(pending["a"]?["agent-processing-recovery-read"], 1)
    XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("ack")
    try await waitForAgentFixtureCount("agent-processing-retry-waiting")
    XCTAssertEqual(app.staticTexts["native-agent-processing-status"].label, "正在确认后台任务状态。")
    XCTAssertTrue(app.staticTexts["断流前保留正文"].exists)
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    if variant.hasSuffix("-error") {
      let error = app.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", "合成补充指令未被接受，后台状态仍需确认。")
      )
      .firstMatch
      XCTAssertTrue(error.waitForExistence(timeout: 5))
    }
    try await releaseAgentFixturePhase("processing-retry")
    XCTAssertTrue(app.staticTexts["后台任务已完成并保存结果"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["native-agent-stop"].waitForNonExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["native-agent-processing-status"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["agent-ack-terminal-sent"], 1)
    XCTAssertEqual(counts["a"]?["agent-ack-timeout"] ?? 0, 0)
    try await assertAgentProcessingReadOnlyEffects(counts, streams: 2, stops: 0)
  }

  /// 集中断言恢复只读，不重放业务 POST、写 display 或自动停止。
  private func assertAgentProcessingReadOnlyEffects(
    _ counts: [String: [String: Int]], streams: Int, stops: Int
  ) async throws {
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], streams)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/sessions/sess-1/stop"] ?? 0, stops)
    XCTAssertFalse((counts["a"] ?? [:]).keys.contains { $0.hasPrefix("PUT api/v1/message/agent/") })
    XCTAssertFalse((counts["a"] ?? [:]).keys.contains { $0.contains("/display") })
    for key in [
      "agent-main-timeout", "agent-processing-check-timeout", "agent-processing-stop-timeout",
      "agent-processing-retry-timeout", "agent-processing-final-timeout",
    ] {
      XCTAssertEqual(counts["a"]?[key] ?? 0, 0, key)
    }
    XCTAssertEqual(counts["unexpected"], [:])
    XCTAssertEqual(XCUIApplication().webViews.count, 0)
  }

  /// 显式 ACK start 和 done 仅结束补充请求，主流仍能应用补充并完成。
  func testNativeAgentExplicitAckDoneKeepsMainOpen() async throws {
    try await verifyExplicitAgentAck(mode: "agent-steering-ack-explicit-done")
  }

  /// 显式 ACK error 准确显示补充失败，不能误报身份恢复或终止主任务。
  func testNativeAgentExplicitAckErrorKeepsMainOpen() async throws {
    try await verifyExplicitAgentAck(mode: "agent-steering-ack-explicit-error")
  }

  /// 首帧直接显式 ACK done 不创建空助手，也不能因缺少 start 拒绝终态。
  func testNativeAgentDirectExplicitAckDoneKeepsMainOpen() async throws {
    try await verifyExplicitAgentAck(mode: "agent-steering-ack-direct-done")
  }

  /// 首帧直接显式 ACK error 只反馈当前补充错误，保持并行主流可继续。
  func testNativeAgentDirectExplicitAckErrorKeepsMainOpen() async throws {
    try await verifyExplicitAgentAck(mode: "agent-steering-ack-direct-error")
  }

  /// 经实际 Store、URLSession 和原生页面验证 ACK 终态及随后主流，保留省略 ID 的独立旧用例。
  private func verifyExplicitAgentAck(mode: String) async throws {
    let app = try await signInToNativeBusiness(mode: mode)
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("开始任务", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    XCTAssertTrue(app.staticTexts["主流前段"].waitForExistence(timeout: 8))
    let sessionsBeforeAck = try await stats()["a"]?["GET api/v1/message/agent/sessions"] ?? 0
    try await sendAgentFixtureText("实时补充", app: app)
    try await waitForAgentFixtureCount("agent-ack-terminal-sent")
    try await waitForAgentFixtureCount("agent-ack-waiting")
    // ACK 的 HTTP 尾和运输哨兵仍被扣住；只有消费显式终态后的 Store 才会重新读目录。
    try await waitForAgentFixtureValue(
      "GET api/v1/message/agent/sessions", equals: sessionsBeforeAck + 1)
    let held = try await stats()
    XCTAssertEqual(held["a"]?["agent-ack-released"] ?? 0, 0)
    XCTAssertEqual(held["a"]?["agent-ack-timeout"] ?? 0, 0)
    let isError = mode.hasSuffix("-error")
    if isError {
      XCTAssertTrue(
        app.staticTexts["合成补充指令未被接受，主任务继续。"].waitForExistence(timeout: 8))
    } else if mode == "agent-steering-ack-explicit-done" {
      XCTAssertTrue(
        app.staticTexts["已将追问补充传达给正在执行的智能助手。"].waitForExistence(timeout: 8))
    }
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    XCTAssertFalse(
      app.descendants(matching: .any)["native-agent-message-assistant-server-2"].exists)
    try await releaseAgentFixturePhase("ack")
    try await releaseAgentFixturePhase("main")
    let tail = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "主流后段"))
      .firstMatch
    XCTAssertTrue(tail.waitForExistence(timeout: 8))
    let stopped = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"), object: app.buttons["native-agent-stop"])
    XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 8), .completed)
    XCTAssertFalse(app.staticTexts["会话消息已变化，请重新打开会话记录。"].exists)
    XCTAssertFalse(app.staticTexts["智能助手连接中断，请重新打开会话记录。"].exists)
    XCTAssertFalse(app.staticTexts["会话消息读取失败，请重新打开会话记录。"].exists)
    XCTAssertFalse(
      app.descendants(matching: .any)["native-agent-message-assistant-server-2"].exists)
    if isError {
      XCTAssertTrue(app.staticTexts["合成补充指令未被接受，主任务继续。"].exists)
    }
    if mode == "agent-steering-ack-explicit-done" {
      XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "实时补充")).count, 1)
      XCTAssertTrue(
        app.descendants(matching: .any)["native-agent-message-assistant-continuation"].exists)
    }
    XCTAssertEqual(app.webViews.count, 0)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 2)
    XCTAssertEqual(counts["a"]?["agent-ack-terminal-sent"], 1)
    XCTAssertEqual(counts["a"]?["agent-main-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["agent-ack-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/sessions/sess-1/stop"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 服务端未接受排队而返回完整流时，新旧主请求均消费到底，先结束的新请求不取消旧流尾段。
  func testNativeAgentSteeringFallbackConsumesBothMainStreams() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-steering-fallback")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("开始任务", app: app)
    try await waitForAgentFixtureCount("agent-main-waiting")
    XCTAssertTrue(app.staticTexts["主流前段"].waitForExistence(timeout: 8))
    try await sendAgentFixtureText("实时补充", app: app)
    XCTAssertTrue(app.staticTexts["回退完整回复"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["native-agent-stop"].exists)
    try await releaseAgentFixturePhase("main")
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "主流后段"))
        .firstMatch.waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["回退完整回复"].exists)
    XCTAssertTrue(app.descendants(matching: .any)["native-agent-message-assistant-server-1"].exists)
    XCTAssertTrue(app.descendants(matching: .any)["native-agent-message-assistant-server-2"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 2)
    XCTAssertEqual(counts["a"]?["agent-main-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 敏感交付独立于普通正文，离页清空；关闭期间迟到的敏感帧不重现，普通流仍继续。
  func testNativeAgentProtectedDeliveryClearsOnDismissalAndRejectsLateSecret() async throws {
    let app = try await signInToNativeBusiness(mode: "agent-protected")
    defer { app.terminate() }
    try await openAgentConversation(app)
    try await sendAgentFixtureText("查看合成结果", app: app)
    try await waitForAgentFixtureCount("agent-protected-waiting")
    XCTAssertTrue(app.staticTexts["合成敏感凭据"].waitForExistence(timeout: 8))
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "普通正文前段普通正文后段"))
        .firstMatch.exists)
    XCTAssertFalse(app.buttons["复制"].exists)
    let close = app.buttons["native-agent-sheet-close"]
    XCTAssertTrue(close.exists)
    tap(close, app: app)
    try await releaseAgentFixturePhase("protected")
    try await waitForAgentFixtureCount("agent-protected-released")
    try await openAgentConversation(app)
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "普通正文尾段"))
        .firstMatch.waitForExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["合成敏感凭据"].exists)
    XCTAssertFalse(app.staticTexts["迟到合成敏感凭据"].exists)
    XCTAssertEqual(
      app.descendants(matching: .any).matching(
        NSPredicate(format: "identifier BEGINSWITH %@", "native-agent-protected-")
      ).count, 0)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/message/agent/stream"], 1)
    XCTAssertEqual(counts["a"]?["agent-protected-timeout"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 等待真实历史卡片恢复后返回可点击按钮，避免把未加载的初始消息误当失败。
  private func openAgentFixtureChoice(_ app: XCUIApplication) async throws -> XCUIElement {
    try await openAgentConversation(app)
    let choice = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "native-agent-choice-agent-choice-fixture-")
    ).firstMatch
    XCTAssertTrue(choice.waitForExistence(timeout: 10))
    return choice
  }

  /// 从实际输入控件提交消息，空草稿时的停止按钮不会被当作发送按钮点击。
  private func sendAgentFixtureText(_ value: String, app: XCUIApplication) async throws {
    let input = app.textFields["native-agent-input"]
    XCTAssertTrue(input.waitForExistence(timeout: 8))
    focusTextField(input, app: app)
    input.typeText(value)
    tap(app.buttons["native-agent-send"], app: app)
    dismissKeyboard(app)
  }

  /// 控制端只释放单个网络阶段，不改变运行模式或替客户端创建任何消息。
  private func releaseAgentFixturePhase(_ phase: String) async throws {
    var request = URLRequest(url: URL(string: base + "__native/agent/release")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: ["profile": "a", "phase": phase])
    let (_, response) = try await URLSession.shared.data(for: request)
    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
  }

  /// 以实际请求次数等待第二条并发流，不依赖固定延时推测任务是否已发出。
  private func waitForAgentFixtureValue(_ key: String, equals expected: Int) async throws {
    for _ in 0..<50 {
      if try await stats()["a"]?[key] ?? 0 == expected { return }
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTFail("Agent 夹具计数未达到预期：\(key) = \(expected)")
  }

  /// 助手休眠后有一部分贴到屏幕外；只点击实际可见热区，不依赖屏幕外的按钮中心。
  private func openAgentConversation(_ app: XCUIApplication) async throws {
    let petIDs = [
      "native-agent-plugin-pet-renderer", "native-agent-plugin-pet-stage",
      "native-agent-floating-mascot",
    ]
    let scroll = app.scrollViews["native-agent-scroll"]
    for _ in 0..<30 {
      _ = dismissSystemPasswordSavePromptIfPresent(app)
      if scroll.exists { return }
      for id in petIDs {
        let pet = app.buttons[id]
        guard pet.exists else { continue }
        let visible = pet.frame.intersection(app.frame)
        guard !visible.isNull, visible.width > 4, visible.height > 4 else { continue }
        if pet.isHittable {
          pet.tap()
        } else {
          app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: visible.midX - app.frame.minX, dy: visible.midY - app.frame.minY)
          ).tap()
        }
        if scroll.waitForExistence(timeout: 3) { return }
      }
      try await Task.sleep(for: .milliseconds(200))
    }
    XCTFail("助手入口未能打开对话面板")
  }

  /// 等待夹具的实际请求屏障，避免依赖主机速度制造启动竞态。
  private func waitForAgentFixtureCount(_ key: String) async throws {
    for _ in 0..<50 {
      if try await stats()["a"]?[key] ?? 0 > 0 { return }
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTFail("Agent 夹具请求未到达屏障：\(key)")
  }

  /// 从真实首页取图，媒体库主图、封面组、最新入库和继续观看均保留 Cookie 代理要求。
  func testNativeMediaServerCookieArtwork() async throws {
    let app = try await signInToNativeBusiness(mode: "cookie-artwork")
    defer { app.terminate() }
    for identifier in [
      "native-discover-provider-library|main",
      "native-discover-provider-library|list",
      "native-discover-poster-latest|飞牛|latest",
    ] {
      let card = app.descendants(matching: .any)[identifier].firstMatch
      reveal(card, app: app)
      XCTAssertTrue(card.waitForExistence(timeout: 12))
    }
    let expected = ["library-main.png", "library-list.png", "latest.png", "playing.png"]
    var counts: [String: [String: Int]] = [:]
    for _ in 0..<40 {
      counts = try await stats()
      if expected.allSatisfy({ (counts["a"]?["cookie-artwork:\($0)"] ?? 0) > 0 }) { break }
      try await Task.sleep(for: .milliseconds(250))
    }
    for name in expected {
      XCTAssertGreaterThan(counts["a"]?["cookie-artwork:\(name)"] ?? 0, 0, name)
    }
    XCTAssertEqual(counts["a"]?["cookie-artwork-rejected"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["image-auth-rejected"] ?? 0, 0)
    XCTAssertEqual(counts["unexpected"], [:])
    XCTAssertEqual(app.webViews.count, 0)
    capture("native-mediaserver-cookie-artwork")
  }

  /// 最新入库真实未看集数、已看完与未知各自显示，刷新后采用新的用户状态。
  func testNativeLatestWatchBadgesRefresh() async throws {
    let app = try await signInToNativeBusiness(mode: "watch-state")
    defer { app.terminate() }
    let pending = app.descendants(matching: .any)["native-discover-poster-latest|Emby|series-100"]
      .firstMatch
    reveal(pending, app: app)
    XCTAssertTrue(pending.waitForExistence(timeout: 12))
    XCTAssertEqual(pending.value as? String, "还有 8 集未看")
    let done = app.descendants(matching: .any)["native-discover-poster-latest|Emby|done"].firstMatch
    XCTAssertTrue(done.exists)
    XCTAssertEqual(done.value as? String, "已看完")
    let unknown = app.descendants(matching: .any)["native-discover-poster-latest|Emby|unknown"]
      .firstMatch
    XCTAssertTrue(unknown.exists)
    XCTAssertEqual(unknown.value as? String ?? "", "")
    capture("native-latest-watch-badges")
    let latestMore = app.buttons["native-discover-more-最新入库"].firstMatch
    reveal(latestMore, app: app)
    XCTAssertTrue(latestMore.waitForExistence(timeout: 8))
    tap(latestMore, app: app)
    let grid = app.scrollViews["native-discover-grid"].firstMatch
    XCTAssertTrue(grid.waitForExistence(timeout: 8))
    let gridPending = app.descendants(matching: .any)[
      "native-discover-grid-poster-latest|Emby|series-100"
    ].firstMatch
    XCTAssertTrue(gridPending.waitForExistence(timeout: 8))
    XCTAssertEqual(gridPending.value as? String, "还有 8 集未看")
    let gridDone = app.descendants(matching: .any)[
      "native-discover-grid-poster-latest|Emby|done"
    ].firstMatch
    XCTAssertTrue(gridDone.exists)
    XCTAssertEqual(gridDone.value as? String, "已看完")
    let gridUnknown = app.descendants(matching: .any)[
      "native-discover-grid-poster-latest|Emby|unknown"
    ].firstMatch
    XCTAssertTrue(gridUnknown.exists)
    XCTAssertEqual(gridUnknown.value as? String ?? "", "")
    capture("native-latest-watch-badges-grid")
    let back = app.navigationBars.buttons.element(boundBy: 0)
    XCTAssertTrue(back.waitForExistence(timeout: 5))
    tap(back, app: app)
    XCTAssertTrue(pending.waitForExistence(timeout: 8))
    let before = try await stats()["a"]?["GET api/v1/mediaserver/latest"] ?? 0
    try await configure("a", mode: "watch-state-refreshed")
    // 通过现有模块保存流程强制刷新同一发现页，验证已有卡片的状态替换与实际网络请求。
    let manage = app.buttons["native-discover-manage-modules"]
    reveal(manage, app: app)
    tap(manage, app: app)
    XCTAssertTrue(app.buttons["native-modules-save"].waitForExistence(timeout: 8))
    toggle("native-module-toggle-doubanShowing", to: true, app: app)
    tap(app.buttons["native-modules-save"], app: app)
    XCTAssertTrue(app.buttons["native-discover-more-豆瓣热映"].waitForExistence(timeout: 12))
    reveal(pending, app: app)
    let updated = NSPredicate(format: "value == %@", "还有 7 集未看")
    await fulfillment(of: [expectation(for: updated, evaluatedWith: pending)], timeout: 12)
    let after = try await stats()
    XCTAssertGreaterThan(after["a"]?["GET api/v1/mediaserver/latest"] ?? 0, before)
    XCTAssertEqual(after["unexpected"], [:])
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 从发现页进入媒体库，验证整剧、单季、已看完与未知角标，并通过下拉刷新采用新计数。
  func testNativeLibraryWatchBadgesRefresh() async throws {
    let app = try await signInToNativeBusiness(mode: "watch-state")
    defer { app.terminate() }
    let library = app.descendants(matching: .any)["native-discover-provider-library|lib-tv"]
      .firstMatch
    reveal(library, app: app)
    XCTAssertTrue(library.waitForExistence(timeout: 12))
    tap(library, app: app)
    let pending = app.descendants(matching: .any)["native-mediaserver-item-series-100"].firstMatch
    XCTAssertTrue(pending.waitForExistence(timeout: 12))
    XCTAssertEqual(pending.value as? String, "还有 8 集未看")
    let season = app.descendants(matching: .any)["native-mediaserver-item-season-pending"]
      .firstMatch
    XCTAssertEqual(season.value as? String, "还有 3 集未看")
    let done = app.descendants(matching: .any)["native-mediaserver-item-done"].firstMatch
    XCTAssertEqual(done.value as? String, "已看完")
    let unknown = app.descendants(matching: .any)["native-mediaserver-item-unknown"].firstMatch
    XCTAssertEqual(unknown.value as? String ?? "", "")
    capture("native-library-watch-badges")
    let before = try await stats()["a"]?["GET api/v1/mediaserver/browse"] ?? 0
    let filters = try await stats()["a"]?["GET api/v1/mediaserver/filters"] ?? 0
    try await configure("a", mode: "watch-state-refreshed")
    // 搜索栏折叠时，系统会先用一次下拉展开搜索，再拉动正文触发刷新。
    let scroll = app.scrollViews["native-mediaserver-library-scroll"].firstMatch
    XCTAssertTrue(scroll.waitForExistence(timeout: 5))
    if !app.searchFields.firstMatch.exists || !app.searchFields.firstMatch.isHittable {
      scroll.swipeDown()
    }
    let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.38))
    let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.85))
    start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    // 系统回弹结束和异步请求并非同一时刻，先等实际请求完成。
    for _ in 0..<40 {
      let refreshed = try await stats()["a"] ?? [:]
      if (refreshed["GET api/v1/mediaserver/filters"] ?? 0) > filters,
        (refreshed["GET api/v1/mediaserver/browse"] ?? 0) > before
      {
        break
      }
      try await Task.sleep(for: .milliseconds(200))
    }
    let refreshed = try await stats()["a"] ?? [:]
    XCTAssertGreaterThan(
      refreshed["GET api/v1/mediaserver/filters"] ?? 0, filters,
      "浏览请求增量 \((refreshed["GET api/v1/mediaserver/browse"] ?? 0) - before)")
    XCTAssertGreaterThan(refreshed["GET api/v1/mediaserver/browse"] ?? 0, before)
    let updated = NSPredicate(format: "value == %@", "还有 7 集未看")
    await fulfillment(of: [expectation(for: updated, evaluatedWith: pending)], timeout: 12)
    capture("native-library-watch-badges-refreshed")
    let after = try await stats()
    XCTAssertEqual(after["unexpected"], [:])
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 从真实登录和插件页验证图片按钮、富文本、轮播、表格与图片代理，不触发外部服务。
  func testNativePluginDashboardImages() async throws {
    let app = try await signInToNativeBusiness(mode: "plugin-images")
    defer { app.terminate() }
    openOverflowItem("native-overflow-plugin-market", app: app)
    let plugin = app.descendants(matching: .any)["native-installed-card-DemoPlugin"].firstMatch
    XCTAssertTrue(plugin.waitForExistence(timeout: 12))
    tap(plugin, app: app)
    let logo = app.descendants(matching: .any)["native-plugin-image-阿里云"].firstMatch
    XCTAssertTrue(logo.waitForExistence(timeout: 10))
    XCTAssertEqual(logo.frame.width, 120, accuracy: 1)
    XCTAssertEqual(logo.frame.height, 33, accuracy: 1)
    try await assertPluginImagePixels(logo)
    XCTAssertFalse(app.staticTexts["在新标签页打开插件详情"].exists)
    let link = app.descendants(matching: .any)["native-plugin-image-链接图片"].firstMatch
    XCTAssertTrue(link.waitForExistence(timeout: 10))
    try await assertPluginImagePixels(link)
    XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "富文本说明")).count, 1)
    capture("native-plugin-images-buttons-links")

    let first = app.descendants(matching: .any)["native-plugin-image-轮播一"].firstMatch
    reveal(first, app: app)
    // SwiftUI 无障碍返回 contain 后的可见图像边界，宽幅 PNG 在 280×80 容器内约高 77 点。
    XCTAssertEqual(first.frame.width, 280, accuracy: 1)
    XCTAssertEqual(first.frame.height, min(80, first.frame.width * 33 / 120), accuracy: 1)
    first.swipeLeft()
    let second = app.descendants(matching: .any)["native-plugin-image-轮播二"].firstMatch
    XCTAssertTrue(second.waitForExistence(timeout: 10))
    XCTAssertEqual(second.frame.width, 280, accuracy: 1)
    XCTAssertEqual(second.frame.height, min(80, second.frame.width * 33 / 120), accuracy: 1)
    try await assertPluginImagePixels(second)
    capture("native-plugin-images-carousel")

    let tableImage = app.descendants(matching: .any)["native-plugin-image-表格图片"].firstMatch
    reveal(tableImage, app: app)
    try await assertPluginImagePixels(tableImage)
    XCTAssertEqual(app.staticTexts["名称"].frame.minX, app.staticTexts["图片行"].frame.minX, accuracy: 1)
    XCTAssertEqual(app.staticTexts["名称"].frame.minX, app.staticTexts["文字行"].frame.minX, accuracy: 1)
    let actionImage = app.descendants(matching: .any)["native-plugin-image-动作图片"].firstMatch
    reveal(actionImage, app: app)
    let before = try await stats()
    XCTAssertNil(before["a"]?["GET api/v1/plugin/reset/DemoPlugin"])
    tap(actionImage, app: app)
    try await Task.sleep(for: .milliseconds(500))
    let after = try await stats()
    XCTAssertEqual(after["a"]?["GET api/v1/plugin/reset/DemoPlugin"], 1)
    XCTAssertGreaterThan(after["a"]?["image-served"] ?? 0, 0)
    XCTAssertNil(after["a"]?["image-auth-rejected"])
    XCTAssertEqual(after["unexpected"], [:])
    XCTAssertEqual(app.webViews.count, 0)
    capture("native-plugin-images-table-action")
  }

  /// 检查实际截图中的橙色与白色条纹，失败占位或透明背景无法通过。
  private func assertPluginImagePixels(_ element: XCUIElement) async throws {
    for _ in 0..<30 {
      let image = element.screenshot().image
      if let cgImage = image.cgImage {
        var pixels = [UInt8](repeating: 0, count: 64 * 18 * 4)
        let found = pixels.withUnsafeMutableBytes { buffer -> Bool in
          guard
            let context = CGContext(
              data: buffer.baseAddress, width: 64, height: 18, bitsPerComponent: 8,
              bytesPerRow: 64 * 4,
              space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
          else { return false }
          context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 64, height: 18))
          let values = buffer.bindMemory(to: UInt8.self)
          var orange = 0
          var white = 0
          for index in stride(from: 0, to: values.count, by: 4) {
            if values[index] > 220 && values[index + 1] > 60 && values[index + 1] < 170
              && values[index + 2] < 60
            {
              orange += 1
            }
            if values[index] > 220 && values[index + 1] > 220 && values[index + 2] > 220 {
              white += 1
            }
          }
          return orange > 20 && white > 20
        }
        if found { return }
      }
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTFail("插件图片未呈现合成 PNG 的实际像素")
  }

  /// 从真实插件页读取 GIF/APNG/WebP 像素变化，离开并返回后保持播放且不重复请求。
  func testNativeAnimatedImagesKeepPlayingAfterReturn() async throws {
    let app = try await signInToNativeBusiness(mode: "animated-images")
    defer { app.terminate() }
    openOverflowItem("native-overflow-plugin-market", app: app)
    let plugin = app.descendants(matching: .any)["native-installed-card-DemoPlugin"].firstMatch
    XCTAssertTrue(plugin.waitForExistence(timeout: 12))
    tap(plugin, app: app)
    for label in ["GIF", "APNG", "WebP"] {
      let tile = app.descendants(matching: .any)["native-plugin-image-\(label)"].firstMatch
      reveal(tile, app: app)
      XCTAssertTrue(tile.waitForExistence(timeout: 10))
      try await assertAnimatedPixels(tile)
    }
    let png = app.descendants(matching: .any)["native-plugin-image-PNG"].firstMatch
    reveal(png, app: app)
    XCTAssertTrue(png.waitForExistence(timeout: 10))
    XCTAssertEqual(try imageColor(png.screenshot().image), "red")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(plugin.waitForExistence(timeout: 10))
    tap(plugin, app: app)
    let gif = app.descendants(matching: .any)["native-plugin-image-GIF"].firstMatch
    reveal(gif, app: app)
    try await assertAnimatedPixels(gif)
    let counts = try await stats()
    for name in ["two-frames.gif", "two-frames.png", "two-frames.webp", "static.png"] {
      XCTAssertEqual(counts["a"]?["image:\(name)"], 1)
    }
    XCTAssertNil(counts["a"]?["image-auth-rejected"])
  }

  /// 比较显示像素而非播放器内部状态，确保图片确实呈现了两帧。
  private func assertAnimatedPixels(_ tile: XCUIElement) async throws {
    var colors = Set<String>()
    for _ in 0..<16 {
      colors.insert(try imageColor(tile.screenshot().image))
      if colors.contains("red") && colors.contains("blue") { return }
      try await Task.sleep(for: .milliseconds(83))
    }
    XCTFail("动图没有显示两种帧颜色：\(colors)")
  }

  /// 在独立 RGBA 上下文采样图片中心，避免截图编码或屏幕缩放影响比较。
  private func imageColor(_ image: UIImage) throws -> String {
    let cgImage = try XCTUnwrap(image.cgImage)
    var pixel = [UInt8](repeating: 0, count: 4)
    let color = try pixel.withUnsafeMutableBytes { bytes -> String in
      let context = try XCTUnwrap(
        CGContext(
          data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      let channels = bytes.bindMemory(to: UInt8.self)
      if channels[0] > 140 && channels[2] < 100 { return "red" }
      if channels[2] > 140 && channels[0] < 100 { return "blue" }
      return "other"
    }
    return color
  }

  /// 验证告警子组件中的百分比、属性别名和重叠进度条在原生数据页完整呈现。
  func testNativePluginNestedProgressBars() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openOverflowItem("native-overflow-plugin-market", app: app)
    let plugin = app.descendants(matching: .any)["native-installed-card-DemoPlugin"].firstMatch
    XCTAssertTrue(plugin.waitForExistence(timeout: 10))
    tap(plugin, app: app)
    XCTAssertTrue(app.staticTexts["进度适配回归"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["嵌套进度条"].exists)
    let bars = app.otherElements.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "native-plugin-progress-"))
    XCTAssertTrue(bars.firstMatch.waitForExistence(timeout: 8))
    XCTAssertEqual(bars.count, 3)
    let values = bars.allElementsBoundByIndex.compactMap { $0.value as? String }.sorted()
    XCTAssertEqual(values, ["1%", "100%", "42%"])
    let overlaid = bars.allElementsBoundByIndex.filter { ($0.value as? String) != "1%" }
    XCTAssertEqual(overlaid.count, 2)
    if overlaid.count == 2 {
      XCTAssertEqual(overlaid[0].frame.minY, overlaid[1].frame.minY, accuracy: 1)
      XCTAssertEqual(overlaid[0].frame.height, 10, accuracy: 1)
    }
    XCTAssertEqual(app.webViews.count, 0)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/plugin/page/DemoPlugin"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 混合目录只展示原生仪表板，Vue 空卡和带参数的分区均不占用组件编排位置。
  func testNativeDashboardHidesUnsupportedVueWidgets() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "dashboard-mixed")
    defer { app.terminate() }
    tap(tabButton("我的", app: app), app: app)
    let chart = app.staticTexts["近 7 日任务分布"]
    XCTAssertTrue(chart.waitForExistence(timeout: 15))
    reveal(chart, app: app)
    XCTAssertFalse(app.descendants(matching: .any)["native-dashboard-plugin-VueCompatDemo"].exists)
    XCTAssertEqual(app.webViews.count, 0)
    capture("dashboard-native-only")
    tap(app.buttons["native-dashboard-edit-widgets"], app: app)
    XCTAssertTrue(app.buttons["native-dashboard-widgets-save"].waitForExistence(timeout: 8))
    let row = app.staticTexts["合成插件统计"].firstMatch
    let list = app.collectionViews.firstMatch
    for _ in 0..<4 where !row.isHittable { list.swipeUp() }
    XCTAssertTrue(row.isHittable)
    XCTAssertFalse(app.staticTexts["远程空卡"].exists)
    XCTAssertFalse(app.staticTexts["远程参数卡"].exists)
    capture("dashboard-editor-native-only")
    tap(app.buttons["native-dashboard-widgets-save"], app: app)
    XCTAssertTrue(chart.waitForExistence(timeout: 8))
    let counts = try await stats()
    for path in ["VueCompatDemo", "VueCompatDemo/extra", "DemoPlugin"] {
      XCTAssertEqual(counts["a"]?["GET api/v1/plugin/dashboard/\(path)"], 1)
    }
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// P2.3/P2.4：验证插件 Vuetify JSON 数据页原生图表/表格、Vue 远程插件门禁与仪表板插件卡片零 WebView。
  func testNativePluginDataPageChartsAndVueCompatGate() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    tap(tabButton("我的", app: app), app: app)
    XCTAssertTrue(app.staticTexts["近 7 日任务分布"].waitForExistence(timeout: 12))
    XCTAssertEqual(app.webViews.count, 0)

    openOverflowItem("native-overflow-plugin-market", app: app)
    XCTAssertTrue(app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 10))

    let demoPageBtn = app.descendants(matching: .any)["native-installed-card-DemoPlugin"]
      .firstMatch
    XCTAssertTrue(demoPageBtn.waitForExistence(timeout: 10))
    tap(demoPageBtn, app: app)
    XCTAssertTrue(app.scrollViews["native-plugin-page-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["今日站点上传占比 (GB)"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["合成站 A"].waitForExistence(timeout: 8))
    XCTAssertEqual(app.webViews.count, 0)
    app.navigationBars.buttons.firstMatch.tap()

    let vuePageBtn = app.descendants(matching: .any)["native-installed-card-VueCompatDemo"]
      .firstMatch
    reveal(vuePageBtn, app: app)
    XCTAssertTrue(vuePageBtn.waitForExistence(timeout: 10))
    tap(vuePageBtn, app: app)
    XCTAssertTrue(app.buttons["native-plugin-open-compat"].waitForExistence(timeout: 10))
    // 门禁要求：未点击显式打开按钮前，不能提前创建任何 WebView。
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/plugin/dashboard/meta"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/plugin/dashboard/DemoPlugin"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/plugin/page/DemoPlugin"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/plugin/page/VueCompatDemo"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 基本信息必须先读取完整详情；版本冲突保留草稿，成功补丁不发送图或运行状态。
  func testNativeWorkflowBasicEditorRequiresDetailAndPreservesConflictDraft() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openOverflowItem("native-workspace-workflows", viaTab: "发现", app: app)
    let card = app.descendants(matching: .any)["native-workflow-card-31"].firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    try await configure("a", mode: "workflow-incomplete")
    card.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.3)).press(forDuration: 1.1)
    tap(app.buttons["编辑工作流"], app: app)
    let retry = app.buttons["native-workflow-editor-retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    let save = app.buttons["native-workflow-editor-save"]
    XCTAssertFalse(save.isEnabled)
    XCTAssertFalse(app.textFields["native-workflow-editor-description"].isEnabled)
    let initialWrites = try await workflowWriteSnapshot()
    XCTAssertTrue(initialWrites.isEmpty)
    try await configure("a", mode: "workflow-duplicate")
    tap(retry, app: app)
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    XCTAssertFalse(save.isEnabled)
    try await configure("a", mode: "ready")
    tap(retry, app: app)
    let description = app.textFields["native-workflow-editor-description"]
    XCTAssertTrue(description.waitForExistence(timeout: 10))
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: description)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
    replacePlainText(description, with: "合成编辑草稿", app: app)
    dismissKeyboard(app)
    try await configure("a", mode: "workflow-conflict")
    tap(save, app: app)
    let error = app.descendants(matching: .any)["native-workflow-editor-error"].firstMatch
    XCTAssertTrue(error.waitForExistence(timeout: 10))
    XCTAssertTrue(error.label.contains("草稿已保留"))
    XCTAssertEqual(description.value as? String, "合成编辑草稿")
    XCTAssertTrue(save.exists)
    try await configure("a", mode: "ready")
    tap(save, app: app)
    try await waitForWorkflowWrites(2)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-workflows-feedback"].firstMatch.waitForExistence(
        timeout: 10))
    let writes = try await workflowWriteSnapshot()
    XCTAssertEqual(writes.count, 2)
    for write in writes {
      XCTAssertEqual(
        write["payload_keys"] as? [String], ["description", "expected_definition_revision"])
      XCTAssertEqual(write["expected_definition_revision"] as? Int, 0)
    }
    card.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.3)).press(forDuration: 1.1)
    tap(app.buttons["编辑工作流"], app: app)
    XCTAssertTrue(description.waitForExistence(timeout: 10))
    let reloaded = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", "合成编辑草稿"), object: description)
    XCTAssertEqual(XCTWaiter.wait(for: [reloaded], timeout: 10), .completed)
    XCTAssertEqual(description.value as? String, "合成编辑草稿")
  }

  /// 用原生搜索查询完整工作流目录，续页失败仍能重试并取得第三页。
  func testNativeWorkflowCommunitySearchPages() async throws {
    let app = try await signInToNativeBusiness(mode: "workflow-community-pages")
    defer { app.terminate() }
    openOverflowItem("native-workspace-workflows", app: app)
    tap(app.buttons["native-workflows-switch-mode"], app: app)
    XCTAssertTrue(app.buttons["native-workflow-share-901"].waitForExistence(timeout: 10))

    let content = app.scrollViews["native-workflow-share-scroll"]
    let field = app.searchFields.firstMatch
    if !field.isHittable { content.swipeDown() }
    XCTAssertTrue(field.waitForExistence(timeout: 8))
    XCTAssertTrue(field.isHittable)
    field.tap()
    field.typeText("galaxy\n")
    XCTAssertTrue(app.buttons["native-workflow-share-1101"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-workflow-share-901"].exists)

    let more = app.buttons["native-workflow-share-next-page"]
    for _ in 0..<14 where !more.isHittable { content.swipeUp(velocity: .fast) }
    XCTAssertTrue(more.isHittable)
    more.tap()
    let retry = app.buttons.matching(identifier: "native-workflow-share-next-page")
      .matching(NSPredicate(format: "label == %@", "读取失败，重试")).firstMatch
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    retry.tap()
    let next = app.buttons.matching(identifier: "native-workflow-share-next-page")
      .matching(NSPredicate(format: "label == %@", "加载更多")).firstMatch
    XCTAssertTrue(next.waitForExistence(timeout: 10))
    next.tap()
    let oldest = app.buttons["native-workflow-share-1161"]
    if !oldest.isHittable { content.swipeUp() }
    XCTAssertTrue(oldest.waitForExistence(timeout: 10))
    XCTAssertFalse(more.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["workflow-share:page:1"], 1)
    XCTAssertEqual(counts["a"]?["workflow-share:page:2"], 2)
    XCTAssertEqual(counts["a"]?["workflow-share:page:3"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
    capture("workflow-community-search-page-three")
  }

  /// 完整详情门禁、CAS 冲突草稿、连续保存版本推进与社区复用均走真实原生页面。
  func testNativeWorkflowCanvasEditSaveAndCommunityFork() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    openOverflowItem("native-workspace-workflows", viaTab: "发现", app: app)
    XCTAssertTrue(app.scrollViews["native-workflows-scroll"].waitForExistence(timeout: 10))

    let canvasBtn = app.descendants(matching: .any)["native-workflow-card-31"].firstMatch
    XCTAssertTrue(canvasBtn.waitForExistence(timeout: 10))
    try await configure("a", mode: "workflow-incomplete")
    canvasBtn.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.3)).tap()
    let detailRetry = app.buttons["native-workflow-canvas-retry"]
    XCTAssertTrue(detailRetry.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-workflow-canvas-save"].isEnabled)
    let writesBeforeEditing = try await workflowWriteSnapshot()
    XCTAssertTrue(writesBeforeEditing.isEmpty)
    try await configure("a", mode: "workflow-malformed")
    detailRetry.tap()
    XCTAssertTrue(detailRetry.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-workflow-canvas-save"].isEnabled)
    try await configure("a", mode: "workflow-duplicate")
    detailRetry.tap()
    XCTAssertTrue(detailRetry.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-workflow-canvas-save"].isEnabled)
    try await configure("a", mode: "ready")
    detailRetry.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-workflow-canvas-area"].firstMatch.waitForExistence(
        timeout: 10))
    XCTAssertTrue(app.buttons["native-workflow-node-act-scan"].waitForExistence(timeout: 10))

    let addBtn = app.buttons["native-workflow-add-node"]
    XCTAssertTrue(addBtn.waitForExistence(timeout: 8))
    addBtn.tap()
    let notifyAction = app.buttons["native-workflow-catalog-SendMessageAction"]
    XCTAssertTrue(notifyAction.waitForExistence(timeout: 10))
    notifyAction.tap()

    let editBtn = app.buttons["native-workflow-edit-node"]
    XCTAssertTrue(editBtn.waitForExistence(timeout: 10))
    editBtn.tap()
    let applyBtn = app.buttons["native-workflow-node-editor-apply"]
    XCTAssertTrue(applyBtn.waitForExistence(timeout: 10))
    applyBtn.tap()

    let saveBtn = app.buttons["native-workflow-canvas-save"]
    XCTAssertTrue(saveBtn.waitForExistence(timeout: 8))
    try await configure("a", mode: "workflow-conflict")
    saveBtn.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-workflow-canvas-feedback"].firstMatch
        .waitForExistence(timeout: 10))
    XCTAssertTrue(
      app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "草稿已保留"))
        .firstMatch.waitForExistence(timeout: 5))
    try await configure("a", mode: "ready")
    saveBtn.tap()
    try await waitForWorkflowWrites(2)
    XCTAssertTrue(
      app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "工作流节点与连线已保存"))
        .firstMatch.waitForExistence(timeout: 10))
    saveBtn.tap()
    try await waitForWorkflowWrites(3)
    XCTAssertTrue(
      app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "工作流节点与连线已保存"))
        .firstMatch.waitForExistence(timeout: 10))
    XCTAssertEqual(app.webViews.count, 0)

    app.navigationBars.buttons.firstMatch.tap()
    let sharesTab = app.buttons["native-workflows-switch-mode"]
    XCTAssertTrue(sharesTab.waitForExistence(timeout: 10))
    tap(sharesTab, app: app)
    let forkBtn = app.buttons["native-workflow-share-901"]
    XCTAssertTrue(forkBtn.waitForExistence(timeout: 10))
    tap(forkBtn, app: app)
    let confirmFork = app.alerts["复用工作流"].buttons["确认复用"]
    XCTAssertTrue(confirmFork.waitForExistence(timeout: 8))
    confirmFork.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-workflows-feedback"].firstMatch.waitForExistence(
        timeout: 10))
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/workflow/31"], 4)
    XCTAssertEqual(counts["a"]?["GET api/v1/workflow/actions"], 4)
    XCTAssertEqual(counts["a"]?["PUT api/v1/workflow/31"], 3)
    let workflowWrites = try await workflowWriteSnapshot()
    XCTAssertEqual(
      workflowWrites.compactMap { $0["expected_definition_revision"] as? Int }, [0, 0, 1])
    XCTAssertEqual(workflowWrites.map { $0["state_present"] as? Bool }, [false, false, false])
    XCTAssertEqual(workflowWrites[0]["future_policy"] as? [String: Bool], ["keep": true])
    XCTAssertEqual(workflowWrites[0]["node_inputs"] as? [String], ["context"])
    XCTAssertEqual(workflowWrites[0]["node_retry"] as? [String: Int], ["max_attempts": 3])
    XCTAssertEqual(workflowWrites[0]["node_future"] as? [String: Bool], ["keep": true])
    XCTAssertEqual(workflowWrites[0]["flow_future"] as? [String: Bool], ["keep": true])
    XCTAssertEqual(counts["a"]?["GET api/v1/workflow/shares"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/workflow/fork"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 选择音乐站点只写音乐配置，常规搜索与订阅保持原值。
  func testNativeMusicSearchSiteScope() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    tap(app.buttons["native-settings-subscribe-search"], app: app)
    tap(app.buttons["native-settings-music-indexer-sites"], app: app)
    tap(app.buttons["native-settings-site-3"], app: app)
    app.navigationBars.buttons.firstMatch.tap()
    tap(app.buttons["native-settings-subscribe-save"], app: app)
    XCTAssertTrue(app.staticTexts["已保存订阅与搜索设置。"].waitForExistence(timeout: 10))
    let snapshot = try await settingsWriteSnapshot()
    XCTAssertEqual(snapshot.writes.compactMap { $0["key"] as? String }, ["MusicIndexerSites"])
    XCTAssertEqual(snapshot.values["MusicIndexerSites"] as? [Int], [3])
  }

  /// 音乐订阅选站只提交订阅键，保留音乐搜索与常规订阅配置。
  func testNativeMusicSubscriptionSiteScope() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    tap(app.buttons["native-settings-subscribe-search"], app: app)
    tap(app.buttons["native-settings-music-rss-sites"], app: app)
    tap(app.buttons["native-settings-site-3"], app: app)
    app.navigationBars.buttons.firstMatch.tap()
    tap(app.buttons["native-settings-subscribe-save"], app: app)
    XCTAssertTrue(app.staticTexts["已保存订阅与搜索设置。"].waitForExistence(timeout: 10))
    let snapshot = try await settingsWriteSnapshot()
    XCTAssertEqual(snapshot.writes.compactMap { $0["key"] as? String }, ["MusicRssSites"])
    XCTAssertEqual(snapshot.values["MusicRssSites"] as? [Int], [3])
  }

  /// 管理员从订阅页打开默认规则，取消草稿后编辑单条，重开验证两条路径相互独立。
  func testNativeSubscriptionRuleShortcutAndMusicEdit() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "music-subscription")
    defer { app.terminate() }
    openOverflowItem("native-workspace-subscriptions", app: app)
    XCTAssertFalse(app.buttons["native-subscriptions-default-rules"].exists)
    let format = app.buttons["native-subscribe-editor-audio-format"]
    let save = app.buttons["native-subscribe-editor-save"]
    let cancel = app.buttons["native-subscribe-editor-cancel"]

    /// 默认订阅规则统一从「设置 -> 订阅与搜索」进入，订阅页右上角不再重复展示入口。
    func openDefaults() {
      openSettingsHub(app: app)
      let subscribeSettings = app.buttons["native-settings-subscribe-search"]
      reveal(subscribeSettings, app: app)
      XCTAssertTrue(subscribeSettings.waitForExistence(timeout: 10))
      tap(subscribeSettings, app: app)
      let music = app.buttons["native-settings-default-rule-music"]
      reveal(music, app: app)
      XCTAssertTrue(music.waitForExistence(timeout: 6))
      tap(music, app: app)
      XCTAssertTrue(format.waitForExistence(timeout: 10))
      XCTAssertTrue(format.label.contains("CUSTOM"), format.label)
    }

    /// 从订阅卡片的长按菜单重新读取单条订阅。
    func openAlbum() {
      openOverflowItem("native-workspace-subscriptions", app: app)
      let card = app.descendants(matching: .any)["native-subscribe-card-703"].firstMatch
      XCTAssertTrue(card.waitForExistence(timeout: 10))
      card.press(forDuration: 1.0)
      tap(app.buttons["编辑订阅规则"], app: app)
      XCTAssertTrue(format.waitForExistence(timeout: 10))
      XCTAssertFalse(app.buttons["native-subscribe-editor-search-imdb"].exists)
    }

    openDefaults()
    tap(format, app: app)
    tap(app.buttons["APE"], app: app)
    XCTAssertTrue(save.isEnabled)
    tap(cancel, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    openAlbum()
    XCTAssertTrue(format.label.contains("WMA"), format.label)
    tap(format, app: app)
    tap(app.buttons["PCM"], app: app)
    tap(save, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    openAlbum()
    XCTAssertTrue(format.label.contains("PCM"), format.label)
    XCTAssertFalse(save.isEnabled)
    capture("音乐单条订阅重开")
    tap(cancel, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    openDefaults()
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["PUT api/v1/subscribe/"], 1)
    let snapshot = try await settingsWriteSnapshot()
    XCTAssertTrue(snapshot.writes.isEmpty)
  }

  /// 通过真实菜单选择剧集组、特别篇和类别，并重开验证保存结果与集数保护。
  func testNativeSubscriptionSeriesRules() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openOverflowItem("native-workspace-subscriptions", app: app)
    let total = app.textFields["native-subscribe-editor-total-episode"]
    let start = app.textFields["native-subscribe-editor-start-episode"]
    let group = app.buttons["native-subscribe-editor-episode-group"]
    let season = app.buttons["native-subscribe-editor-season"]
    let category = app.buttons["native-subscribe-editor-media-category"]
    let save = app.buttons["native-subscribe-editor-save"]

    /// 每次都从订阅卡片读取最新详情。
    func openSeries() {
      let card = app.descendants(matching: .any)["native-subscribe-card-702"].firstMatch
      XCTAssertTrue(card.waitForExistence(timeout: 10))
      card.press(forDuration: 1.0)
      let edit = app.buttons["编辑订阅规则"]
      XCTAssertTrue(edit.waitForExistence(timeout: 8))
      edit.tap()
      XCTAssertTrue(total.waitForExistence(timeout: 10))
    }

    /// 原生菜单弹出时直接点选目标，避免滚动关闭菜单。
    func choose(_ field: XCUIElement, _ label: String) {
      tap(field, app: app)
      let button = app.buttons[label]
      XCTAssertTrue(button.waitForExistence(timeout: 6), label)
      button.tap()
    }

    openSeries()
    replacePlainText(total, with: "1.5", app: app)
    XCTAssertFalse(save.isEnabled)
    replacePlainText(total, with: "24", app: app)
    replacePlainText(start, with: "3", app: app)
    XCTAssertTrue(save.isEnabled)
    choose(group, "剧场版与正篇顺序（2 季 · 24 集）")
    choose(season, "第 0 季（特别篇 / Specials）")
    choose(category, "国产剧")
    save.tap()
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    openSeries()
    XCTAssertEqual(total.value as? String, "24")
    XCTAssertEqual(start.value as? String, "3")
    reveal(group, app: app)
    XCTAssertTrue(group.label.contains("剧场版与正篇顺序"), group.label)
    XCTAssertTrue(season.label.contains("第 0 季"), season.label)
    XCTAssertTrue(category.label.contains("国产剧"), category.label)
    XCTAssertFalse(save.isEnabled)
    capture("剧集组与特别篇重开")
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["PUT api/v1/subscribe/"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/media/groups/111"], 2)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 在同一张订阅卡片上验证周期输入、明确清空、再次读取和默认规则隔离。
  func testNativeSubscriptionSearchInterval() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness(mode: "music-subscription")
    defer { app.terminate() }
    openOverflowItem("native-workspace-subscriptions", app: app)
    let mode = app.buttons["native-subscribe-editor-interval-mode"]
    let field = app.textFields["native-subscribe-editor-interval-hours"]
    let save = app.buttons["native-subscribe-editor-save"]

    /// 从卡片长按进入，检查重新读回的实际表单。
    func openAlbum() {
      let card = app.descendants(matching: .any)["native-subscribe-card-703"].firstMatch
      XCTAssertTrue(card.waitForExistence(timeout: 10))
      card.press(forDuration: 1.0)
      tap(app.buttons["编辑订阅规则"], app: app)
      XCTAssertTrue(mode.waitForExistence(timeout: 10))
      reveal(mode, app: app)
    }

    openAlbum()
    XCTAssertFalse(field.exists)
    mode.tap()
    app.buttons["自定义小时数…"].tap()
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertEqual(field.value as? String, "24")
    for raw in ["", "0", "8761", "1.5", "-1", "1", "8760", "7"] {
      replacePlainText(field, with: raw, app: app)
      XCTAssertEqual(save.isEnabled, ["1", "8760", "7"].contains(raw), raw)
    }
    capture("订阅搜索间隔七小时")
    save.tap()
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    openAlbum()
    XCTAssertEqual(field.value as? String, "7")
    mode.tap()
    app.buttons["跟随系统设置"].firstMatch.tap()
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    save.tap()
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    openAlbum()
    XCTAssertFalse(field.exists)
    XCTAssertFalse(save.isEnabled)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["PUT api/v1/subscribe/"], 2)
    let snapshot = try await settingsWriteSnapshot()
    XCTAssertTrue(snapshot.writes.isEmpty)
  }

  /// 普通订阅成员保留列表和单条操作，不展示全局配置入口。
  func testNativeSubscriptionRulesHiddenForMembers() async throws {
    let app = try await signInToNativeBusiness("b")
    defer { app.terminate() }
    openOverflowItem("native-workspace-subscriptions", app: app)
    XCTAssertTrue(app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-subscriptions-default-rules"].exists)
  }

  /// 从设置编辑五项音频门槛，确认失败保留草稿、重新打开和显式清空均不覆盖其它配置。
  func testNativeMusicDefaultRuleRoundTrip() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    tap(app.buttons["native-settings-subscribe-search"], app: app)
    let entry = app.buttons["native-settings-default-rule-music"]
    let save = app.buttons["native-subscribe-editor-save"]
    let retry = app.buttons["native-subscribe-editor-retry"]
    let key = "DefaultMusicSubscribeConfig"
    try await configure("a", mode: "settings-malformed")
    tap(entry, app: app)
    XCTAssertTrue(retry.waitForExistence(timeout: 12))
    XCTAssertFalse(save.isEnabled)
    try await configure("a", mode: "ready")
    tap(retry, app: app)

    /// 在实际菜单中选择一项，并确认主表单显示选中的标签。
    func choose(_ field: String, _ title: String) {
      let button = app.buttons["native-subscribe-editor-\(field)"]
      XCTAssertTrue(button.waitForExistence(timeout: 10))
      tap(button, app: app)
      let option = app.buttons[title].firstMatch
      XCTAssertTrue(option.waitForExistence(timeout: 5))
      option.tap()
      XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5))
      XCTAssertTrue(button.label.contains(title), button.label)
    }

    let format = app.buttons["native-subscribe-editor-audio-format"]
    XCTAssertTrue(format.waitForExistence(timeout: 10))
    XCTAssertTrue(format.label.contains("CUSTOM"), format.label)
    let fields = [
      ("audio-quality", "无损及以上", "全部"), ("audio-format", "AIFF", "全部"),
      ("bitrate", "320 kbps", "不限"), ("bit-depth", "24-bit", "不限"),
      ("sample-rate", "176.4 kHz", "不限"),
    ]
    for (field, selected, _) in fields { choose(field, selected) }
    try await configure("a", mode: "settings-save-failed")
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["保存订阅规则失败，请稍后重试。"].waitForExistence(timeout: 10))
    XCTAssertTrue(save.isEnabled)
    var snapshot = try await settingsWriteSnapshot()
    XCTAssertTrue(snapshot.writes.isEmpty)
    try await configure("a", mode: "ready")
    tap(save, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    snapshot = try await settingsWriteSnapshot()
    let saved = try XCTUnwrap(snapshot.values[key] as? [String: Any])
    XCTAssertEqual(saved["audio_quality"] as? String, "hires|lossless")
    XCTAssertEqual(saved["audio_format"] as? String, "AIFF")
    XCTAssertEqual(saved["min_bitrate"] as? Int, 320000)
    XCTAssertEqual(saved["min_bit_depth"] as? Int, 24)
    XCTAssertEqual(saved["min_sample_rate"] as? Int, 176400)
    tap(entry, app: app)
    XCTAssertTrue(format.waitForExistence(timeout: 10))
    let screenshot = XCTAttachment(screenshot: app.screenshot())
    screenshot.name = "音乐默认订阅规则重开"
    screenshot.lifetime = .keepAlways
    add(screenshot)
    for (field, selected, _) in fields {
      let button = app.buttons["native-subscribe-editor-\(field)"]
      XCTAssertTrue(button.label.contains(selected), button.label)
    }
    for (field, _, cleared) in fields { choose(field, cleared) }
    tap(save, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    snapshot = try await settingsWriteSnapshot()
    XCTAssertEqual(snapshot.writes.compactMap { $0["key"] as? String }, [key, key])
    let cleared = try XCTUnwrap(snapshot.values[key] as? [String: Any])
    for field in [
      "audio_quality", "audio_format", "min_bitrate", "min_bit_depth", "min_sample_rate",
    ] {
      XCTAssertTrue(cleared[field] is NSNull, field)
    }
    XCTAssertEqual(cleared["sites"] as? [Int], [3])
    XCTAssertEqual(cleared["show_edit_dialog"] as? Int, 1)
    XCTAssertEqual(cleared["extension"] as? [String: Bool], ["keep": true])
  }

  /// 管理页通过两个接口分别保存策略和环境值，重开后验证选项、搜索周期与开关。
  func testNativeSubscriptionGlobalPolicy() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    let entry = app.buttons["native-settings-subscribe-search"]
    let save = app.buttons["native-settings-subscribe-save"]
    let strategy = app.buttons["native-policy-strategy"]
    let hours = app.buttons["native-policy-hours"]
    tap(entry, app: app)
    XCTAssertTrue(strategy.waitForExistence(timeout: 12))
    XCTAssertFalse(save.isEnabled)
    XCTAssertFalse(hours.exists)
    tap(strategy, app: app)
    XCTAssertTrue(app.buttons["单页"].waitForExistence(timeout: 6))
    app.buttons["单页"].tap()
    toggle("native-policy-timed", to: true, app: app)
    tap(hours, app: app)
    XCTAssertTrue(app.buttons["72 小时"].waitForExistence(timeout: 6))
    app.buttons["72 小时"].tap()
    toggle("native-policy-names", to: true, app: app)
    toggle("native-policy-subtitle", to: false, app: app)
    capture("订阅策略和搜索设置")
    try await configure("a", mode: "settings-save-failed")
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["保存失败，修改已保留，请再次保存。"].waitForExistence(timeout: 10))
    XCTAssertTrue(save.isEnabled)
    try await configure("a", mode: "ready")
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["已保存订阅与搜索设置。"].waitForExistence(timeout: 10))
    XCTAssertFalse(save.isEnabled)
    app.navigationBars.buttons.firstMatch.tap()
    tap(entry, app: app)
    XCTAssertTrue(strategy.waitForExistence(timeout: 12))
    reveal(strategy, app: app)
    XCTAssertTrue(strategy.label.contains("单页"), strategy.label)
    XCTAssertTrue(hours.label.contains("72 小时"), hours.label)
    XCTAssertEqual(app.switches["native-policy-names"].value as? String, "1")
    XCTAssertEqual(app.switches["native-policy-subtitle"].value as? String, "0")
    XCTAssertFalse(save.isEnabled)
    let snapshot = try await settingsWriteSnapshot()
    XCTAssertEqual(snapshot.writes.compactMap { $0["key"] as? String }, ["SubscribeSearchStrategy"])
    XCTAssertEqual(snapshot.values["SubscribeSearchStrategy"] as? String, "single_page")
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/system/env"], 4)
    for key in [
      "SUBSCRIBE_SEARCH", "SUBSCRIBE_SEARCH_INTERVAL", "SEARCH_MULTIPLE_NAME", "DOWNLOAD_SUBTITLE",
    ] {
      XCTAssertEqual(counts["a"]?["ENV " + key], 1)
    }
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 管理员在站点选项修改开关，验证业务失败、差量回读、手动同步和重置确认。
  func testNativeSitePolicyRoundTrip() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    tap(tabButton("更多", app: app), app: app)
    let sitesBtn = app.buttons["native-workspace-sites"]
    reveal(sitesBtn, app: app)
    tap(sitesBtn, app: app)
    let gear = app.buttons["native-site-policy"]
    XCTAssertTrue(gear.waitForExistence(timeout: 12))
    tap(gear, app: app)
    let save = app.buttons["site-policy-save"]
    let flag = app.switches["site-policy-SITE_MESSAGE"]
    XCTAssertTrue(flag.waitForExistence(timeout: 10))
    XCTAssertEqual(flag.value as? String, "1")
    XCTAssertFalse(save.isEnabled)
    capture("native-site-policy")
    toggle("site-policy-SITE_MESSAGE", to: false, app: app)
    try await configure("a", mode: "settings-save-failed")
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["未能保存全部设置，请重试"].waitForExistence(timeout: 8))
    XCTAssertEqual(flag.value as? String, "0")
    try await configure("a", mode: "ready")
    tap(save, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    tap(gear, app: app)
    XCTAssertTrue(flag.waitForExistence(timeout: 10))
    XCTAssertEqual(flag.value as? String, "0")
    tap(app.buttons["site-policy-sync"], app: app)
    XCTAssertTrue(app.staticTexts["同步任务已启动"].waitForExistence(timeout: 8))
    capture("native-site-sync")
    let reset = app.buttons["site-policy-reset"]
    tap(reset, app: app)
    XCTAssertTrue(app.alerts.buttons["取消"].waitForExistence(timeout: 6))
    app.alerts.buttons["取消"].tap()
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["ENV SITE_MESSAGE"], 1)
    XCTAssertEqual(counts["a"]?["ENV COOKIECLOUD_PASSWORD"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["POST api/v1/site/cookiecloud"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/site/reset"] ?? 0, 0)
    tap(reset, app: app)
    XCTAssertTrue(app.alerts.buttons["确认重置"].waitForExistence(timeout: 6))
    app.alerts.buttons["确认重置"].tap()
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    let after = try await stats()
    XCTAssertEqual(after["a"]?["POST api/v1/site/reset"], 1)
  }

  /// 从站点卡片进入编辑器，验证失败保护、清空、保存回读与仅地址创建。
  func testNativeSiteEditorRoundTrip() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    tap(tabButton("更多", app: app), app: app)
    try await configure("a", mode: "site-duplicate")
    let sitesBtn = app.buttons["native-workspace-sites"]
    reveal(sitesBtn, app: app)
    tap(sitesBtn, app: app)
    let card = app.descendants(matching: .any)["native-site-card-3"].firstMatch
    let listRetry = app.buttons["native-sites-retry"]
    XCTAssertTrue(listRetry.waitForExistence(timeout: 10))
    XCTAssertFalse(card.exists)
    try await configure("a", mode: "ready")
    tap(listRetry, app: app)
    let save = app.buttons["native-site-save"]
    /// 长按真实站点卡片打开系统菜单。
    func openEditor() {
      XCTAssertTrue(card.waitForExistence(timeout: 12))
      card.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.5)).press(forDuration: 1.0)
      let edit = app.buttons["编辑站点"]
      XCTAssertTrue(edit.waitForExistence(timeout: 6))
      edit.tap()
      XCTAssertTrue(save.waitForExistence(timeout: 10))
    }
    XCTAssertTrue(card.waitForExistence(timeout: 12))
    card.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.5)).tap()
    let refresh = app.buttons["native-site-refresh"]
    XCTAssertTrue(refresh.waitForExistence(timeout: 10))
    try await configure("a", mode: "settings-save-failed")
    tap(refresh, app: app)
    XCTAssertTrue(app.staticTexts["实时刷新失败，请检查站点 Cookie 或代理状态。"].waitForExistence(timeout: 8))
    try await configure("a", mode: "ready")
    tap(refresh, app: app)
    XCTAssertTrue(app.staticTexts["已刷新最新站点流量与做种统计。"].waitForExistence(timeout: 8))
    let trafficCounts = try await stats()
    XCTAssertEqual(trafficCounts["a"]?["GET api/v1/site/userdata/3"], 2)
    XCTAssertEqual(trafficCounts["a"]?["POST api/v1/site/userdata/3"], 2)
    capture("native-site-traffic")
    tap(app.buttons["native-site-data-close"], app: app)
    XCTAssertTrue(refresh.waitForNonExistence(timeout: 8))
    try await configure("a", mode: "settings-read-failed")
    openEditor()
    let retry = app.buttons["native-site-retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 8))
    XCTAssertFalse(save.isEnabled)
    try await configure("a", mode: "ready")
    retry.tap()
    let clear = app.buttons["native-site-clear-apikey"]
    XCTAssertTrue(clear.waitForExistence(timeout: 10))
    capture("native-site-basic")
    reveal(clear, app: app)
    tap(clear, app: app)
    let limit = app.switches["native-site-limited"]
    reveal(limit, app: app)
    XCTAssertEqual(limit.value as? String, "1")
    capture("native-site-options")
    toggle("native-site-limited", to: false, app: app)
    try await configure("a", mode: "settings-save-failed")
    tap(save, app: app)
    XCTAssertTrue(app.alerts.buttons["好"].waitForExistence(timeout: 10))
    app.alerts.buttons["好"].tap()
    let failed = try await settingsWriteSnapshot()
    XCTAssertTrue(failed.writes.isEmpty)
    XCTAssertEqual(limit.value as? String, "0")
    try await configure("a", mode: "ready")
    tap(save, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    let snapshot = try await settingsWriteSnapshot()
    let row = try XCTUnwrap(snapshot.values["SiteDetail"] as? [String: Any])
    XCTAssertEqual(row["apikey"] as? String, "")
    XCTAssertEqual(row["downloader"] as? String, "Offline")
    XCTAssertEqual((row["note"] as? [String: Any])?["id"] as? Int, 9_007_199_254_740_993)
    XCTAssertNil(row["rss"])
    XCTAssertNil(row["token"])
    for key in ["timeout", "limit_interval", "limit_count", "limit_seconds"] {
      XCTAssertEqual(row[key] as? Int, 0)
    }
    openEditor()
    XCTAssertTrue(app.secureTextFields["native-site-apikey"].waitForExistence(timeout: 8))
    XCTAssertFalse(clear.exists)
    reveal(limit, app: app)
    XCTAssertEqual(limit.value as? String, "0")
    app.buttons["取消"].firstMatch.tap()
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    tap(app.buttons["native-sites-add"], app: app)
    let url = app.textFields["native-site-url"]
    XCTAssertTrue(url.waitForExistence(timeout: 8))
    XCTAssertFalse(app.textFields["native-site-name"].exists)
    tap(url, app: app)
    url.typeText("https://other.example.test")
    tap(save, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    let created = try await settingsWriteSnapshot()
    XCTAssertEqual(created.writes.compactMap { $0["key"] as? String }, ["SiteDetail", "SiteNew"])
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/site/3"], 5)
    XCTAssertEqual(counts["a"]?["PUT api/v1/site"], 2)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 走原生设置页核对库范围、零周期、播放地址清空和失败后的重试回读。
  func testNativeMediaServerSyncRetryAndRoundTrip() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    let entry = app.buttons["native-settings-mediaservers"]
    reveal(entry, app: app)
    tap(entry, app: app)
    let row = app.buttons["native-mediaserver-row-0"]
    XCTAssertTrue(row.waitForExistence(timeout: 12))
    tap(row, app: app)
    let save = app.buttons["native-mediaserver-save"]
    XCTAssertTrue(save.waitForExistence(timeout: 10))
    capture("native-mediaserver-connection")
    let play = app.textFields["native-mediaserver-play"]
    reveal(play, app: app)
    replacePlainText(play, with: "", app: app)
    dismissKeyboard(app)
    let tv = "native-mediaserver-library-lib-tv"
    toggle(tv, to: true, app: app)
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
    capture("native-mediaserver-sync")
    try await configure("a", mode: "settings-save-failed")
    tap(save, app: app)
    XCTAssertTrue(app.alerts.buttons["好"].waitForExistence(timeout: 10))
    app.alerts.buttons["好"].tap()
    let failed = try await settingsWriteSnapshot()
    XCTAssertTrue(failed.writes.isEmpty)
    XCTAssertEqual(app.switches[tv].value as? String, "1")
    try await configure("a", mode: "ready")
    tap(save, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    let result = try await settingsWriteSnapshot()
    XCTAssertEqual(result.writes.compactMap { $0["key"] as? String }, ["MediaServers"])
    let rows = try XCTUnwrap(result.values["MediaServers"] as? [[String: Any]])
    let edited = try XCTUnwrap(rows.first)
    let config = try XCTUnwrap(edited["config"] as? [String: Any])
    XCTAssertEqual(edited["sync_interval"] as? Int, 0)
    XCTAssertEqual(edited["sync_libraries"] as? [String], ["lib-tv"])
    XCTAssertEqual(config["play_host"] as? String, "")
    XCTAssertEqual(config["custom"] as? String, "keep")
    XCTAssertEqual(edited["extension"] as? Int, 17)
    app.navigationBars.buttons.firstMatch.tap()
    tap(entry, app: app)
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    tap(row, app: app)
    XCTAssertTrue(save.waitForExistence(timeout: 10))
    reveal(app.switches[tv], app: app)
    XCTAssertEqual(app.switches[tv].value as? String, "1")
    XCTAssertEqual(app.switches["native-mediaserver-library-all"].value as? String, "0")
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 实际打开原生编辑器，业务失败后保留草稿，核对重试回写和再次进入时的显示。
  func testNativeDownloaderOptionsRetryAndRoundTrip() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    let entry = app.buttons["native-settings-downloaders"]
    reveal(entry, app: app)
    tap(entry, app: app)
    let row = app.buttons["native-downloader-row-0"]
    XCTAssertTrue(row.waitForExistence(timeout: 12))
    tap(row, app: app)
    let save = app.buttons["native-downloader-save"]
    XCTAssertTrue(save.waitForExistence(timeout: 12))
    capture("native-downloader-connection")
    toggle("native-downloader-sequentail", to: true, app: app)
    toggle("native-downloader-suffix", to: false, app: app)
    let storage = app.buttons["native-downloader-storage-0"]
    reveal(storage, app: app)
    XCTAssertTrue(storage.isHittable)
    capture("native-downloader-options")
    try await configure("a", mode: "settings-save-failed")
    tap(save, app: app)
    let confirm = app.alerts.buttons["好"]
    XCTAssertTrue(confirm.waitForExistence(timeout: 10))
    confirm.tap()
    let failed = try await settingsWriteSnapshot()
    XCTAssertTrue(failed.writes.isEmpty)
    XCTAssertTrue(save.isEnabled)
    try await configure("a", mode: "ready")
    tap(save, app: app)
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    let committed = try await settingsWriteSnapshot()
    XCTAssertEqual(committed.writes.compactMap { $0["key"] as? String }, ["Downloaders"])
    let rows = try XCTUnwrap(committed.values["Downloaders"] as? [[String: Any]])
    let edited = try XCTUnwrap(rows.first)
    let config = try XCTUnwrap(edited["config"] as? [String: Any])
    XCTAssertEqual(config["sequentail"] as? Bool, true)
    XCTAssertEqual(config["incomplete_files_ext"] as? Bool, false)
    XCTAssertEqual(config["custom"] as? String, "keep")
    XCTAssertEqual(edited["extension"] as? Int, 17)
    XCTAssertEqual(edited["path_mapping"] as? [[String]], [["smb:/data:a", "D:/movies"]])
    app.navigationBars.buttons.firstMatch.tap()
    tap(entry, app: app)
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    tap(row, app: app)
    XCTAssertTrue(save.waitForExistence(timeout: 10))
    let suffix = app.switches["native-downloader-suffix"]
    reveal(suffix, app: app)
    XCTAssertEqual(suffix.value as? String, "0")
    XCTAssertEqual(app.switches["native-downloader-sequentail"].value as? String, "1")
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 读取失败或损坏响应均不可保存默认值，重试成功后也只写用户明确修改的字段。
  func testNativeSettingsReadFailureNeverWritesDefaults() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    try await configure("a", mode: "settings-read-failed")
    openSettingsHub(app: app)
    tap(app.buttons["native-settings-subscribe-search"], app: app)
    let retry = app.buttons["native-settings-subscribe-retry"]
    let save = app.buttons["native-settings-subscribe-save"]
    XCTAssertTrue(retry.waitForExistence(timeout: 12))
    XCTAssertFalse(save.isEnabled)
    var snapshot = try await settingsWriteSnapshot()
    XCTAssertTrue(snapshot.writes.isEmpty)

    let readsBeforeMalformed = try await stats()["a"]?["GET api/v1/system/setting/RssSites"] ?? 0
    try await configure("a", mode: "settings-malformed")
    tap(retry, app: app)
    try await waitForSettingsRead(
      "RssSites", after: readsBeforeMalformed, retry: retry)
    XCTAssertFalse(save.isEnabled)
    snapshot = try await settingsWriteSnapshot()
    XCTAssertTrue(snapshot.writes.isEmpty)

    try await configure("a", mode: "ready")
    tap(retry, app: app)
    let rss = app.buttons["native-settings-rss-sites"]
    XCTAssertTrue(rss.waitForExistence(timeout: 12))
    XCTAssertFalse(save.isEnabled)
    tap(rss, app: app)
    tap(app.buttons["native-settings-site-3"], app: app)
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(save.waitForExistence(timeout: 10))
    XCTAssertTrue(save.isEnabled)
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["已保存订阅与搜索设置。"].waitForExistence(timeout: 10))
    snapshot = try await settingsWriteSnapshot()
    XCTAssertEqual(snapshot.writes.compactMap { $0["key"] as? String }, ["RssSites"])
    XCTAssertEqual(snapshot.values["RssSites"] as? [Int], [])

    app.navigationBars.buttons.firstMatch.tap()
    try await configure("a", mode: "settings-read-failed")
    for (entry, add, retryTitle) in [
      ("native-settings-downloaders", "新增下载器", "重试读取下载器列表"),
      ("native-settings-mediaservers", "新增媒体服务器", "重试读取媒体服务器列表"),
    ] {
      reveal(app.buttons[entry], app: app)
      tap(app.buttons[entry], app: app)
      XCTAssertTrue(app.buttons[retryTitle].waitForExistence(timeout: 12))
      XCTAssertFalse(app.buttons[add].isEnabled)
      app.navigationBars.buttons.firstMatch.tap()
    }
    snapshot = try await settingsWriteSnapshot()
    XCTAssertEqual(snapshot.writes.compactMap { $0["key"] as? String }, ["RssSites"])
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 首项保存成功、次项业务失败后保留草稿，重试仅提交尚未成功的字段。
  func testNativeSettingsPartialSaveKeepsDraftAndRetriesOnlyPending() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    tap(app.buttons["native-settings-subscribe-search"], app: app)
    let save = app.buttons["native-settings-subscribe-save"]
    for entry in ["native-settings-rss-sites", "native-settings-indexer-sites"] {
      XCTAssertTrue(app.buttons[entry].waitForExistence(timeout: 12))
      tap(app.buttons[entry], app: app)
      tap(app.buttons["native-settings-site-3"], app: app)
      app.navigationBars.buttons.firstMatch.tap()
    }
    try await configure("a", mode: "settings-partial-save-failed")
    XCTAssertTrue(save.isEnabled)
    tap(save, app: app)
    XCTAssertTrue(
      app.staticTexts["已保存 1 项，其余设置保存失败，修改已保留，请再次保存。"]
        .waitForExistence(timeout: 10))
    XCTAssertTrue(save.isEnabled)
    var snapshot = try await settingsWriteSnapshot()
    XCTAssertEqual(snapshot.writes.compactMap { $0["key"] as? String }, ["RssSites"])
    XCTAssertEqual(snapshot.values["RssSites"] as? [Int], [])

    try await configure("a", mode: "ready")
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["已保存订阅与搜索设置。"].waitForExistence(timeout: 10))
    XCTAssertFalse(save.isEnabled)
    snapshot = try await settingsWriteSnapshot()
    XCTAssertEqual(
      snapshot.writes.compactMap { $0["key"] as? String }, ["RssSites", "IndexerSites"])
    XCTAssertEqual(snapshot.values["IndexerSites"] as? [Int], [])
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/system/setting/RssSites"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/system/setting/IndexerSites"], 2)
    XCTAssertNil(counts["a"]?["POST api/v1/system/env"])
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 媒体源读取失败禁止写回，业务保存失败保留完整选择及顺序，重试成功才清除脏状态。
  func testNativeMediaSourceFailurePreservesSelection() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    try await configure("a", mode: "settings-read-failed")
    openSettingsHub(app: app)
    tap(app.buttons["native-settings-media-sources"], app: app)
    let retry = app.buttons["native-settings-media-source-retry"]
    let save = app.buttons["native-settings-media-source-save"]
    XCTAssertTrue(retry.waitForExistence(timeout: 12))
    XCTAssertFalse(save.isEnabled)
    var snapshot = try await settingsWriteSnapshot()
    XCTAssertTrue(snapshot.writes.isEmpty)
    XCTAssertTrue(tabButton("更多", app: app).exists)

    let readsBeforeMalformed =
      try await stats()["a"]?["GET api/v1/system/setting/SEARCH_SOURCE"] ?? 0
    try await configure("a", mode: "settings-malformed")
    tap(retry, app: app)
    try await waitForSettingsRead(
      "SEARCH_SOURCE", after: readsBeforeMalformed, retry: retry)
    XCTAssertFalse(save.isEnabled)
    try await configure("a", mode: "ready")
    tap(retry, app: app)
    let tmdb = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "TMDB")).firstMatch
    XCTAssertTrue(tmdb.waitForExistence(timeout: 12))
    XCTAssertFalse(save.isEnabled)
    tap(tmdb, app: app)
    XCTAssertTrue(save.isEnabled)
    try await configure("a", mode: "settings-save-failed")
    tap(save, app: app)
    XCTAssertTrue(
      app.staticTexts["保存媒体数据源失败，修改已保留，请再次保存。"].waitForExistence(timeout: 10))
    XCTAssertTrue(save.isEnabled)
    XCTAssertFalse(app.staticTexts["已保存媒体数据源设置。"].exists)
    snapshot = try await settingsWriteSnapshot()
    XCTAssertTrue(snapshot.writes.isEmpty)

    try await configure("a", mode: "ready")
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["已保存媒体数据源设置。"].waitForExistence(timeout: 10))
    XCTAssertFalse(save.isEnabled)
    snapshot = try await settingsWriteSnapshot()
    XCTAssertEqual(snapshot.writes.compactMap { $0["key"] as? String }, ["SEARCH_SOURCE"])
    XCTAssertEqual(snapshot.values["SEARCH_SOURCE"] as? String, "musicbrainz,douban")
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 等到本次请求实际到达夹具且重试按钮恢复，避免沿用上一次失败面板判定新请求完成。
  private func waitForSettingsRead(_ key: String, after count: Int, retry: XCUIElement) async throws
  {
    for _ in 0..<100 {
      let reads = try await stats()["a"]?["GET api/v1/system/setting/\(key)"] ?? 0
      if reads > count && retry.exists && retry.isEnabled { return }
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    XCTFail("本次设置重试未完成。")
  }

  /// 合成夹具只返回本测试成功写入的设置，便于核验没有其它默认字段被误写。
  private struct SettingsWriteSnapshot {
    let values: [String: Any]
    let writes: [[String: Any]]
  }

  /// 通过固定回环控制接口核验持久结果，不能以 UI 提示代替写入证据。
  private func settingsWriteSnapshot() async throws -> SettingsWriteSnapshot {
    let (data, response) = try await URLSession.shared.data(
      from: URL(string: base + "__native/settings?profile=a")!)
    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    return SettingsWriteSnapshot(
      values: try XCTUnwrap(object["values"] as? [String: Any]),
      writes: try XCTUnwrap(object["writes"] as? [[String: Any]]))
  }

  /// 通过目录页实际入口修改电影策略，确认整表写入保留未改旧值和未知键。
  private func editMovieScrapingPolicy(_ app: XCUIApplication) async throws {
    let link = app.buttons["native-directory-scraping"]
    XCTAssertTrue(link.waitForExistence(timeout: 10))
    tap(link, app: app)
    let movie = app.buttons["native-sysmod-scrape-movie_nfo"]
    let save = app.buttons["native-sysmod-scraping-save"]
    XCTAssertTrue(movie.waitForExistence(timeout: 10))
    XCTAssertFalse(save.isEnabled)
    capture("scraping-movie")
    tap(movie, app: app)
    let skip = app.buttons["跳过"]
    XCTAssertTrue(skip.waitForExistence(timeout: 6))
    XCTAssertFalse(app.buttons["质量升级"].exists)
    skip.tap()
    XCTAssertTrue(save.isEnabled)
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["刮削策略已保存。"].waitForExistence(timeout: 10))
    XCTAssertFalse(save.isEnabled)
    let snapshot = try await settingsWriteSnapshot()
    let saved = try XCTUnwrap(snapshot.values["ScrapingSwitchs"] as? [String: Any])
    XCTAssertEqual(saved["movie_nfo"] as? String, "skip")
    XCTAssertEqual(saved["movie_poster"] as? String, "always")
    XCTAssertEqual(saved["tv_nfo"] as? Bool, false)
    XCTAssertEqual(saved["extension"] as? Bool, true)
    XCTAssertEqual(saved.count, 4)
  }

  /// 错位和过期回执都不确认，成功后仍保留连接标签的未保存输入。
  func testNativeChannelDraftOwnership() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    tap(app.buttons["native-settings-hub-notifications"], app: app)
    let card = app.buttons["native-channel-card-probe"]
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["通知模板"].exists)
    tap(card, app: app)
    let name = app.textFields["native-channel-name"]
    XCTAssertTrue(name.waitForExistence(timeout: 10))
    replacePlainText(name, with: "Draft", app: app)
    let tabs = app.segmentedControls["native-channel-editor-tabs"]
    tap(tabs.buttons["通知管理"], app: app)
    toggle("native-channel-notify", to: false, app: app)
    let save = app.buttons["native-channel-save"]
    for _ in 0..<2 {
      tap(save, app: app)
      XCTAssertTrue(app.staticTexts["回执与当前连接不符，草稿已保留。"].waitForExistence(timeout: 10))
      XCTAssertEqual(app.switches["native-channel-notify"].value as? String, "0")
    }
    capture("channel-mismatch")
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["通知管理配置已保存。"].waitForExistence(timeout: 10))
    tap(tabs.buttons["连接配置"], app: app)
    XCTAssertEqual(name.value as? String, "Draft")
    capture("channel-other-draft")
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["PUT api/v1/notification/channels/probe/notification"], 3)
    XCTAssertNil(counts["a"]?["PUT api/v1/notification/channels/probe/connection"])
  }

  /// 先读取失败再部分保存，验证保留输入和只重试未成功的时间项。
  func testNativeGlobalNoticeRecovery() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    tap(app.buttons["native-settings-hub-notifications"], app: app)
    let entry = app.buttons["native-sysmod-notification-global"]
    XCTAssertTrue(entry.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-sysmod-notification-global-card"].exists)
    tap(entry, app: app)
    let save = app.buttons["global-notice-save"]
    let retry = app.buttons["global-notice-retry"]
    let start = app.textFields["global-notice-start"]
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    XCTAssertFalse(save.isEnabled)
    XCTAssertFalse(start.exists)
    tap(retry, app: app)
    XCTAssertTrue(start.waitForExistence(timeout: 10))
    XCTAssertEqual(start.value as? String, "08:30")
    XCTAssertFalse(save.isEnabled)
    XCTAssertEqual(app.textFields["global-notice-start-1"].value as? String, "12:00:30")
    tap(app.buttons["global-notice-add"], app: app)
    XCTAssertTrue(save.isEnabled)
    tap(app.buttons["global-notice-remove-2"], app: app)
    XCTAssertFalse(save.isEnabled)
    tap(app.buttons["global-notice-scope-0"], app: app)
    tap(app.buttons["操作用户与管理员"], app: app)
    replacePlainText(start, with: "22:00", app: app)
    tap(save, app: app)
    XCTAssertTrue(app.staticTexts["通知范围已保存，发送时段未确认，请核对后重试。"].waitForExistence(timeout: 10))
    XCTAssertEqual(start.value as? String, "22:00")
    XCTAssertTrue(save.isEnabled)
    capture("global-notice-partial")
    tap(save, app: app)
    XCTAssertTrue(entry.waitForExistence(timeout: 10))
    tap(entry, app: app)
    XCTAssertTrue(start.waitForExistence(timeout: 10))
    XCTAssertEqual(start.value as? String, "22:00")
    XCTAssertFalse(save.isEnabled)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/system/setting/NotificationSwitchs"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/system/setting/NotificationSendTime"], 2)
    XCTAssertEqual(app.textFields["global-notice-start-1"].value as? String, "12:00:30")
    capture("global-notice-readback")
  }

  /// 从设置中心进入客户端更新，核对本机版本和独立发行入口。
  func testNativeClientUpdateShowsInstalledVersionAndReleaseLink() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    let entry = app.buttons["native-settings-client-update"]
    reveal(entry, app: app)
    tap(entry, app: app)
    XCTAssertTrue(app.navigationBars["客户端更新"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["当前版本"].exists)
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "v[0-9]+[.][0-9]+[.][0-9]+"))
        .firstMatch.exists)
    let release = app.descendants(matching: .any)["native-client-update-release-link"].firstMatch
    XCTAssertTrue(release.waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["GitHub 提供未签名 IPA，安装前需使用适用的证书与描述文件签名。"].exists)
    capture("native-client-update")
  }

  /// 经播放偏好打开字体设置，核对内置字体和系统文件选择器。
  func testNativeSubtitleFontsOpensSystemImporter() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    let playback = app.buttons["native-settings-playback"]
    reveal(playback, app: app)
    tap(playback, app: app)
    let entry = app.buttons["native-playback-subtitle-fonts"]
    reveal(entry, app: app)
    tap(entry, app: app)
    XCTAssertTrue(app.navigationBars["字幕字体"].waitForExistence(timeout: 10))
    let picker = app.buttons["native-subtitle-fonts-import"]
    XCTAssertTrue(picker.waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["内置字体"].exists)
    XCTAssertFalse(app.switches["native-subtitle-fonts-enabled"].isEnabled)
    capture("native-subtitle-fonts")
    tap(picker, app: app)
    let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"]))
      .firstMatch
    XCTAssertTrue(cancel.waitForExistence(timeout: 10))
    cancel.tap()
    XCTAssertTrue(picker.waitForExistence(timeout: 10))
  }

  /// 经系统「文件」导入两种字体，验证排序能更换下一次播放使用的默认字体。
  func testNativeSubtitleFontsImportAndReorderForPlayback() async throws {
    guard #available(iOS 16.4, *),
      let value = ProcessInfo.processInfo.environment["MOVIEPILOT_SUBTITLE_FIXTURE_PORT"],
      let port = UInt16(value), port > 1024
    else {
      throw XCTSkip("仅在提供字体与字幕视频夹具的专用模拟器上运行。")
    }
    let launchPreferences = [
      "-nativeV2.showFloatingAssistant", "NO",
      "-nativeV2.playback.videoEngine", "enhanced",
      "-nativeV2.playback.ignoreAssStyle", "YES",
    ]
    var app = try await signInToNativeBusiness(extra: launchPreferences)
    defer { app.terminate() }
    openSubtitleFontSheet(app: app)
    let picker = app.buttons["native-subtitle-fonts-import"]
    let initialFont = app.staticTexts["native-subtitle-fonts-default"]
    XCTAssertTrue(picker.waitForExistence(timeout: 10))
    XCTAssertEqual(initialFont.label, "内置字体")
    pickTestFile("Native-Font-Georgia.ttf", pickerButton: picker, app: app)
    await fulfillment(
      of: [
        expectation(
          for: NSPredicate(format: "label == %@", "Georgia"),
          evaluatedWith: initialFont)
      ], timeout: 12)
    pickTestFile("Native-Font-Courier.ttf", pickerButton: picker, app: app)
    XCTAssertTrue(app.buttons["native-subtitle-font-options-1"].waitForExistence(timeout: 12))
    XCTAssertEqual(initialFont.label, "Georgia")
    app.navigationBars["字幕字体"].buttons["完成"].tap()
    try await captureSubtitleFixturePlayback(port: port, name: "subtitle-georgia", app: app)

    // 用正常登录重新打开弹窗，同时复核冷启动后的本机字体清单。
    app.terminate()
    app = try await signInToNativeBusiness(extra: launchPreferences)
    openSubtitleFontSheet(app: app)
    let second = app.buttons["native-subtitle-font-options-1"]
    reveal(second, app: app)
    tap(second, app: app)
    let move = app.buttons["上移"].firstMatch
    XCTAssertTrue(move.waitForExistence(timeout: 8))
    move.tap()
    await fulfillment(
      of: [
        expectation(
          for: NSPredicate(format: "label == %@", "Courier New"),
          evaluatedWith: app.staticTexts["native-subtitle-fonts-default"])
      ], timeout: 12)
    capture("subtitle-fonts-reordered")
    app.navigationBars["字幕字体"].buttons["完成"].tap()
    try await captureSubtitleFixturePlayback(port: port, name: "subtitle-courier", app: app)
  }

  /// 从设置中心经播放偏好打开字幕字体弹窗。
  private func openSubtitleFontSheet(app: XCUIApplication) {
    openSettingsHub(app: app)
    let playback = app.buttons["native-settings-playback"]
    reveal(playback, app: app)
    tap(playback, app: app)
    let entry = app.buttons["native-playback-subtitle-fonts"]
    reveal(entry, app: app)
    tap(entry, app: app)
    XCTAssertTrue(app.navigationBars["字幕字体"].waitForExistence(timeout: 10))
  }

  /// 打开套有内嵌中文字幕的回环视频，等待解码器开始呈现字幕后记录画面。
  @available(iOS 16.4, *)
  private func captureSubtitleFixturePlayback(port: UInt16, name: String, app: XCUIApplication)
    async throws
  {
    var link = URLComponents()
    link.scheme = "moviepilot"
    link.host = "play"
    let mediaURL = "http://127.0.0.1:\(port)/subtitle-demo.mkv?sample=\(UUID().uuidString)"
    link.queryItems = [
      URLQueryItem(name: "url", value: mediaURL),
      URLQueryItem(name: "title", value: name),
    ]
    app.open(try XCTUnwrap(link.url))
    let close = app.buttons["video-playback-close"].firstMatch
    XCTAssertTrue(close.waitForExistence(timeout: 15))
    let elapsed = app.staticTexts["playback-elapsed"].firstMatch
    let advances = XCTNSPredicateExpectation(
      predicate: NSPredicate(
        format: "label MATCHES %@", "00:(0[2-9]|1[0-9]|2[0-5])"), object: elapsed)
    let result = await XCTWaiter.fulfillment(of: [advances], timeout: 45)
    XCTAssertEqual(result, .completed, app.debugDescription)
    let backdrop = app.windows.firstMatch.coordinate(
      withNormalizedOffset: CGVector(dx: 0.46, dy: 0.35))
    let subtitles = app.buttons["video-playback-subtitles"].firstMatch
    if !subtitles.isHittable { backdrop.tap() }
    XCTAssertTrue(subtitles.isHittable)
    subtitles.tap()
    let track = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "内嵌", "Fixture")
    ).firstMatch
    XCTAssertTrue(track.waitForExistence(timeout: 8), app.debugDescription)
    track.tap()
    // 隐藏控制栏后轮询黑底夹具的第二行字幕像素，避免截图早于绘制或选轨后首条字幕。
    if close.isHittable { backdrop.tap() }
    try await captureVisibleSubtitle(name)
    if !close.isHittable { backdrop.tap() }
    XCTAssertTrue(close.isHittable)
    close.tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 10))
  }

  /// 夹具在黑底底部中央呈现中英文两行字幕。只采样控制栏下方的第二行。
  private func captureVisibleSubtitle(_ name: String) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while ContinuousClock.now < deadline {
      let screenshot = XCUIScreen.main.screenshot()
      if hasBrightSubtitlePixels(screenshot.image) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return
      }
      try await Task.sleep(for: .milliseconds(250))
    }
    XCTFail("选轨后未在黑底视频的预期位置看到中文字幕")
  }

  /// 将方向已知的播放器画面采样为固定大小，视频和系统状态栏保持在取样范围外。
  private func hasBrightSubtitlePixels(_ image: UIImage) -> Bool {
    let width = 128
    let height = 10
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let region = UIGraphicsImageRenderer(
      size: CGSize(width: width, height: height), format: format
    ).image { _ in
      image.draw(in: CGRect(x: -176, y: -201, width: 480, height: 220))
    }
    guard let frame = region.cgImage else { return false }
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    return pixels.withUnsafeMutableBytes { bytes in
      guard
        let context = CGContext(
          data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
      let rgb = bytes.bindMemory(to: UInt8.self)
      let bright = stride(from: 0, to: rgb.count, by: 4).filter { position in
        min(rgb[position], rgb[position + 1], rgb[position + 2]) >= 72
      }
      return bright.count >= 18
    }
  }

  /// 用隔离 Samba 夹具验证登录前管理来源、持久化、目录、起播及原生进度拖动。
  func testNativeDeviceSmbWithoutMoviePilotLogin() throws {
    guard let port = ProcessInfo.processInfo.environment["MOVIEPILOT_SMB_FIXTURE_PORT"],
      UInt16(port) != nil
    else {
      throw XCTSkip("仅在有隔离 Samba 夹具的模拟器上运行。")
    }
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = arguments
    app.launch()
    defer { app.terminate() }
    let entry = app.buttons["native-v2-device-smb"]
    XCTAssertTrue(entry.waitForExistence(timeout: 15))
    tap(entry, app: app)
    let add = app.buttons["device-smb-add"]
    XCTAssertTrue(add.waitForExistence(timeout: 8))
    add.tap()

    let name = "SMB fixture \(UUID().uuidString.prefix(8))"
    let fields = [
      ("名称", name), ("主机", "127.0.0.1"), ("端口", port),
      ("共享名称", "Media"), ("起始目录", "subdir"), ("用户名", "moviepilotfixture"),
    ]
    for (label, value) in fields {
      let field = app.textFields["device-smb-field-\(label)"]
      tap(field, app: app)
      field.typeText(value)
    }
    let password = app.secureTextFields["device-smb-password"]
    tap(password, app: app)
    password.typeText("fixture-password")
    app.buttons["device-smb-save"].tap()

    let share = app.buttons[name]
    XCTAssertTrue(share.waitForExistence(timeout: 10))
    app.navigationBars.buttons["完成"].tap()
    XCTAssertTrue(entry.waitForExistence(timeout: 10))
    tap(entry, app: app)
    XCTAssertTrue(share.waitForExistence(timeout: 8))
    share.tap()
    let media = app.buttons["device-smb-entry-playback.mp4"]
    XCTAssertTrue(media.waitForExistence(timeout: 15))
    media.tap()
    let close = app.buttons["video-playback-close"]
    XCTAssertTrue(close.waitForExistence(timeout: 15))
    let pause = app.buttons["暂停"].firstMatch
    XCTAssertTrue(pause.waitForExistence(timeout: 8))
    pause.tap()
    let duration = app.buttons["playback-duration"].firstMatch
    let ready = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == true AND label == %@", "00:40"), object: duration)
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
    let slider = app.sliders["playback-progress"].firstMatch
    XCTAssertTrue(slider.exists)
    let elapsed = app.staticTexts["playback-elapsed"].firstMatch
    let startingPosition = Double(elapsed.label.split(separator: ":").last ?? "") ?? 0
    let thumb = slider.coordinate(
      withNormalizedOffset: CGVector(dx: max(0.02, startingPosition / 40), dy: 0.5))
    thumb.press(
      forDuration: 0.15,
      thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.68, dy: 0.5)))
    let seek = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == true AND label MATCHES %@", "00:(2[4-9]|3[0-2])"),
      object: elapsed)
    XCTAssertEqual(XCTWaiter.wait(for: [seek], timeout: 8), .completed, elapsed.label)
    let soughtTime = elapsed.label
    app.buttons["播放"].firstMatch.tap()
    let resumed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == true AND label != %@", soughtTime), object: elapsed)
    XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 5), .completed)
    capture("device-smb-playback")
    close.tap()
  }

  /// 从设置菜单进入并重开，校验电影策略和缺省歌词质量升级选项。
  func testNativeScrapingPolicyReadback() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openSettingsHub(app: app)
    let directories = app.buttons["native-settings-hub-directories"]
    reveal(directories, app: app)
    tap(directories, app: app)
    try await editMovieScrapingPolicy(app)
    app.navigationBars.buttons.firstMatch.tap()
    tap(app.buttons["native-directory-scraping"], app: app)
    let movie = app.buttons["native-sysmod-scrape-movie_nfo"]
    XCTAssertTrue(movie.waitForExistence(timeout: 10))
    XCTAssertTrue(movie.label.contains("跳过") || (movie.value as? String) == "跳过")
    let lyrics = app.buttons["native-sysmod-scrape-music_lyrics"]
    reveal(lyrics, app: app)
    XCTAssertTrue(lyrics.isHittable)
    XCTAssertTrue(lyrics.label.contains("质量升级") || (lyrics.value as? String) == "质量升级")
    capture("scraping-lyrics")
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/system/setting/ScrapingSwitchs"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/system/setting/ScrapingSwitchs"], 4)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// P6.2b / P6.3b + 4+1 导航：验证统一 4+1 底栏（发现 / 订阅 / 我的 / 更多 + 全局搜索）、取消重复点击溢出菜单、更多总枢纽与右上角设置中心专项配置及用户编辑，零 WebView。
  func testNativeFourPlusOneNavOverflowDynamicActionAndSettingsHub() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    // 验证统一 4+1 底栏：发现 / 订阅 / 我的 / 更多 + 全局搜索（无独立探索与设置主标签）
    XCTAssertTrue(tabButton("发现", app: app).waitForExistence(timeout: 10))
    XCTAssertTrue(tabButton("订阅", app: app).exists)
    XCTAssertTrue(tabButton("我的", app: app).exists)
    XCTAssertTrue(tabButton("更多", app: app).exists)
    XCTAssertTrue(tabButton("搜索", app: app).exists)
    XCTAssertFalse(tabButton("探索", app: app).exists)
    XCTAssertFalse(tabButton("设置", app: app).exists)

    // 切到「更多」总枢纽，验证全部功能/管理/工具入口均已整合至此，且再次点击底栏不会弹出旧式溢出菜单
    tap(tabButton("更多", app: app), app: app)
    XCTAssertTrue(app.scrollViews["native-more-scroll"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["native-workspace-users"].exists)
    XCTAssertTrue(app.buttons["native-workspace-channel-auth"].exists)
    XCTAssertTrue(app.buttons["native-workspace-resources"].exists)
    XCTAssertTrue(app.buttons["native-workspace-sites"].exists)
    XCTAssertTrue(app.buttons["native-workspace-downloads"].exists)
    XCTAssertTrue(app.buttons["native-workspace-files"].exists)
    XCTAssertTrue(app.buttons["native-workspace-history"].exists)
    XCTAssertFalse(app.buttons["native-workspace-music"].exists)
    XCTAssertFalse(app.buttons["native-workspace-agent"].exists)
    XCTAssertTrue(app.buttons["native-overflow-plugin-market"].exists)
    XCTAssertTrue(app.buttons["native-workspace-workflows"].exists)
    tap(tabButton("更多", app: app), app: app)
    XCTAssertFalse(app.descendants(matching: .any)["native-overflow-user-header"].exists)

    // 一级主标签页保留浮动智能助手形象，推入二级页面后自动隐藏避免遮挡正文与操作按钮
    XCTAssertTrue(app.buttons["native-agent-floating-mascot"].waitForExistence(timeout: 8))

    // 从「更多」进入「用户管理」验证右上角已有新增按钮时右下角统一保持「搜索」，并通过长按菜单编辑用户权限
    let usersEntry = app.buttons["native-workspace-users"]
    reveal(usersEntry, app: app)
    XCTAssertTrue(usersEntry.exists)
    tap(usersEntry, app: app)
    XCTAssertFalse(app.buttons["native-agent-floating-mascot"].exists)
    XCTAssertTrue(app.scrollViews["native-users-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["native-users-add"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.tabBars.buttons["新增用户"].exists)
    XCTAssertTrue(app.buttons["native-v2-search-tab-item"].waitForExistence(timeout: 5))
    let userCard = app.descendants(matching: .any)["native-user-card-20"].firstMatch
    reveal(userCard, app: app)
    XCTAssertTrue(userCard.waitForExistence(timeout: 8))
    userCard.press(forDuration: 1.0)
    let editUserMenu = app.buttons["编辑用户"]
    XCTAssertTrue(editUserMenu.waitForExistence(timeout: 8))
    editUserMenu.tap()
    let userSave = app.buttons["native-user-editor-save"]
    XCTAssertTrue(userSave.waitForExistence(timeout: 10))
    userSave.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-users-feedback"].firstMatch.waitForExistence(
        timeout: 10))
    app.navigationBars.buttons.firstMatch.tap()

    // 进入「常用配置 -> 站点范围」验证订阅与搜索站点范围可视化切换及保存
    let siteScopeTile = app.buttons["native-settings-hub-site-scope"]
    reveal(siteScopeTile, app: app)
    XCTAssertTrue(siteScopeTile.waitForExistence(timeout: 10))
    tap(siteScopeTile, app: app)
    XCTAssertTrue(app.scrollViews["native-sysmod-scroll"].waitForExistence(timeout: 10))
    let clearScope = app.buttons["native-sysmod-sitescope-clear"]
    XCTAssertTrue(clearScope.waitForExistence(timeout: 8))
    clearScope.tap()
    let scopeSave = app.buttons["native-sysmod-sitescope-save"]
    XCTAssertTrue(scopeSave.waitForExistence(timeout: 8))
    scopeSave.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-sysmod-feedback"].firstMatch.waitForExistence(
        timeout: 10))
    app.navigationBars.buttons.firstMatch.tap()

    // 再滚动进入原生分组列表中的「目录与存储映射」验证目录/刮削保存/网络诊断
    let dirsTile = app.buttons["native-settings-hub-directories"]
    reveal(dirsTile, app: app)
    XCTAssertTrue(dirsTile.waitForExistence(timeout: 10))
    tap(dirsTile, app: app)
    XCTAssertTrue(app.scrollViews["native-sysmod-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["默认电影目录"].waitForExistence(timeout: 10))

    try await editMovieScrapingPolicy(app)
    app.navigationBars.buttons.firstMatch.tap()
    app.navigationBars.buttons.firstMatch.tap()
    app.navigationBars.buttons.firstMatch.tap()
    openOverflowItem("native-shortcut-网络测试", app: app)
    let tmdbTest = app.buttons["native-diag-nettest-tmdb"]
    XCTAssertTrue(tmdbTest.waitForExistence(timeout: 10))
    tap(tmdbTest, app: app)
    XCTAssertTrue(app.staticTexts["连通正常 · 42 ms"].waitForExistence(timeout: 10))
    app.navigationBars.buttons.firstMatch.tap()

    openSettingsHub(app: app)
    // P7.2：验证脱离 WebCoordinator 的原生系统推送与桌面小组件设置弹窗
    let pushRow = app.buttons["native-settings-hub-push"]
    reveal(pushRow, app: app)
    XCTAssertTrue(pushRow.waitForExistence(timeout: 10))
    tap(pushRow, app: app)
    XCTAssertTrue(
      app.scrollViews["native-notification-settings-scroll"].waitForExistence(timeout: 10))
    app.buttons["native-notification-settings-close"].tap()

    let widgetRow = app.buttons["native-settings-hub-widgets"]
    reveal(widgetRow, app: app)
    XCTAssertTrue(widgetRow.waitForExistence(timeout: 10))
    tap(widgetRow, app: app)
    XCTAssertTrue(app.scrollViews["native-widget-settings-scroll"].waitForExistence(timeout: 10))
    app.buttons["native-widget-settings-close"].tap()

    // 切回「发现」确认右侧 +1 按钮自动回退为「搜索」
    tap(tabButton("发现", app: app), app: app)
    XCTAssertTrue(tabButton("搜索", app: app).waitForExistence(timeout: 8))
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/system/setting/Directories"], 1)
    XCTAssertEqual(counts["a"]?["POST api/v1/system/setting/ScrapingSwitchs"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/system/nettest"], 1)
    XCTAssertEqual(counts["a"]?["PUT api/v1/user/"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 验证「更多」页快捷工具与系统诊断集合：系统检查、网络测试、名称识别/规则测试、实时日志与定时服务，零 WebView。
  func testNativeDiagnosticsAndShortcutsTools() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    openOverflowItem("native-shortcut-系统检查", app: app)
    XCTAssertTrue(app.scrollViews["native-diag-scroll"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["TMDB 元数据"].waitForExistence(timeout: 10))

    app.navigationBars.buttons.firstMatch.tap()
    openOverflowItem("native-shortcut-识别与规则", app: app)
    let titleField = app.textFields["native-diag-test-title"]
    XCTAssertTrue(titleField.waitForExistence(timeout: 8))
    titleField.tap()
    titleField.typeText("The.Matrix.1999.2160p")
    dismissKeyboard(app)
    let runBtn = app.buttons["native-diag-test-run"]
    XCTAssertTrue(runBtn.waitForExistence(timeout: 8))
    tap(runBtn, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-diag-test-result"].firstMatch.waitForExistence(
        timeout: 10))

    app.navigationBars.buttons.firstMatch.tap()
    openOverflowItem("native-shortcut-实时日志", app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-diag-log-output"].firstMatch.waitForExistence(
        timeout: 10))
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "合成系统日志 450"))
        .firstMatch.waitForExistence(timeout: 10))
    XCTAssertEqual(app.webViews.count, 0)

    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/system/modulelist"], 1)
    XCTAssertEqual(counts["a"]?["GET api/v1/media/recognize"], 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/system/logging"] ?? 0, 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 验证外部 `moviepilot://` 路径联动深链：依次直达订阅分类、诊断词表、文件管理、整理历史、正在下载与关键词搜索，无效路径展示安全提示。
  func testNativeDeepLinkPathRouting() async throws {
    guard #available(iOS 16.4, *) else {
      throw XCTSkip("XCUIApplication.open(_:) 需要 iOS 16.4 及以上系统")
    }
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    // 移除 cleanPicker 的重置参数，避免 `app.open(_:)` 触发重连时清空已保存的当前实例。
    app.launchArguments = arguments

    app.open(URL(string: "moviepilot://subscribe/movie")!)
    XCTAssertTrue(app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 15))

    app.open(URL(string: "moviepilot://diagnostics/words")!)
    XCTAssertTrue(app.scrollViews["native-diag-scroll"].waitForExistence(timeout: 15))

    app.open(URL(string: "moviepilot://files?storage=local&path=/")!)
    XCTAssertTrue(app.scrollViews["native-files-scroll"].waitForExistence(timeout: 15))

    app.open(URL(string: "moviepilot://history?search=Matrix")!)
    XCTAssertTrue(app.scrollViews["native-history-scroll"].waitForExistence(timeout: 15))

    app.open(URL(string: "moviepilot://open?path=/downloading")!)
    XCTAssertTrue(app.scrollViews["native-downloads-scroll"].waitForExistence(timeout: 15))

    app.open(URL(string: "moviepilot://search?q=Matrix")!)
    XCTAssertTrue(app.scrollViews["native-media-search-scroll"].waitForExistence(timeout: 15))

    app.open(URL(string: "moviepilot://shortcuts")!)
    XCTAssertTrue(app.scrollViews["native-more-scroll"].waitForExistence(timeout: 15))
    capture("sheet-preview-shortcuts")

    app.open(URL(string: "moviepilot://messages")!)
    XCTAssertTrue(app.scrollViews["native-messages-scroll"].waitForExistence(timeout: 15))
    capture("sheet-preview-messages")

    app.open(URL(string: "moviepilot://unknown/not-real")!)
    XCTAssertTrue(
      app.staticTexts["无法识别该 MoviePilot 链接路径，请检查链接格式。"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 单条发现源失败仍保留可用轨道；重试更新全部轨道且不注入预览样例。
  func testNativeDiscoverRetainsAvailableRailsAndRetriesPartialFailure() async throws {
    let app = try await signInToNativeBusiness(mode: "partial-discovery-failed")
    defer { app.terminate() }
    XCTAssertTrue(app.buttons["native-discover-more-热门电影"].waitForExistence(timeout: 12))
    let retry = app.buttons["native-discover-retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["native-discover-more-热门剧集"].exists)
    try await configure("a", mode: "ready")
    tap(retry, app: app)
    XCTAssertTrue(app.buttons["native-discover-more-热门剧集"].waitForExistence(timeout: 10))
    XCTAssertFalse(retry.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["discover:tmdb_movies:1"], 2)
    XCTAssertEqual(counts["a"]?["discover:tmdb_tvs:1"], 2)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 仅有发现权限也可原生搜索；重试和分页后进入详情再返回，保留关键词、结果与原请求次数。
  func testNativeMediaSearchOnlySubmitsOnActionAndRetries() async throws {
    let app = try await signInToNativeBusiness("b", mode: "discovery-only")
    defer { app.terminate() }
    let search = tabButton("搜索", app: app)
    XCTAssertTrue(search.waitForExistence(timeout: 8))
    tap(search, app: app)
    let field = app.textFields["native-media-search-query"]
    XCTAssertTrue(field.waitForExistence(timeout: 8))
    field.tap()
    field.typeText("galaxy")
    let draft = try await stats()
    XCTAssertNil(draft["b"]?["GET api/v1/media/search"])

    try await configure("b", mode: "search-failed")
    capture("native-v2-global-search")
    field.typeText("\n")
    let retry = app.buttons["native-media-search-retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    let failed = try await stats()
    XCTAssertEqual(failed["b"]?["search:galaxy:1"], 1)
    try await configure("b", mode: "discovery-only")
    tap(retry, app: app)
    let firstResult = app.buttons["native-media-search-result-电影:themoviedb:121"]
    XCTAssertTrue(firstResult.waitForExistence(timeout: 10))
    capture("native-v2-media-search")
    let lastResult = app.buttons["native-media-search-result-电影:themoviedb:129"]
    let scroll = app.scrollViews["native-media-search-scroll"]
    for _ in 0..<8 where !lastResult.exists { scroll.swipeUp() }
    XCTAssertFalse(app.buttons["native-media-search-more"].exists)
    tap(lastResult, app: app)
    let title = app.staticTexts["native-media-detail-title"]
    XCTAssertTrue(title.waitForExistence(timeout: 10))
    XCTAssertEqual(title.label, "合成电影 129")
    XCTAssertEqual(app.webViews.count, 0)
    let back = app.navigationBars.buttons.firstMatch
    XCTAssertTrue(back.waitForExistence(timeout: 5))
    tap(back, app: app)
    XCTAssertTrue(scroll.waitForExistence(timeout: 8))
    XCTAssertTrue(lastResult.waitForExistence(timeout: 8))
    XCTAssertTrue(lastResult.isHittable, "详情返回后应保留第二页结果与滚动位置")
    XCTAssertEqual(field.value as? String, "galaxy")
    XCTAssertFalse(retry.exists)
    XCTAssertFalse(app.buttons["native-media-search-more"].exists)
    capture("native-v2-media-search-return-page-two")
    for _ in 0..<8 where !firstResult.isHittable { scroll.swipeDown() }
    XCTAssertTrue(firstResult.isHittable, "返回后仍可查看已加载的第一页结果")
    capture("native-v2-media-search-return-page-one")
    let counts = try await stats()
    XCTAssertEqual(counts["b"]?["search:galaxy:1"], 2)
    XCTAssertEqual(counts["b"]?["search:galaxy:2"], 1)
    XCTAssertEqual(counts["b"]?["GET api/v1/media/search"], 3, "详情返回不能重新搜索或丢失分页")
    XCTAssertEqual(counts["b"]?["GET api/v1/media/129"], 1)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 一项存储读取失败不会隐藏媒体库和服务，管理员可通过可见重试恢复存储统计。
  func testNativeDashboardRetainsStatisticsDuringPartialFailure() async throws {
    let app = try await signInToNativeBusiness(mode: "storage-failed")
    defer { app.terminate() }
    tap(tabButton("我的", app: app), app: app)
    let episodes = app.descendants(matching: .any)["native-dashboard-metric-episodes"].firstMatch
    let retry = app.buttons["native-dashboard-retry"]
    XCTAssertTrue(episodes.waitForExistence(timeout: 10))
    XCTAssertTrue((episodes.value as? String)?.contains("总量暂未获取") == true)
    XCTAssertTrue(retry.exists)
    try await configure("a", mode: "ready")
    tap(retry, app: app)
    let storage = app.descendants(matching: .any)["native-dashboard-storage"].firstMatch
    XCTAssertTrue(storage.waitForExistence(timeout: 10))
    capture("native-v2-dashboard")
    let scheduleLabel = app.staticTexts["合成媒体库扫描"]
    reveal(scheduleLabel, app: app)
    XCTAssertTrue(scheduleLabel.waitForExistence(timeout: 8))
    XCTAssertFalse(retry.exists)
    XCTAssertEqual(app.webViews.count, 0)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["GET api/v1/dashboard/storage"], 2)
    XCTAssertEqual(counts["a"]?["GET api/v1/dashboard/statistic"], 2)
    XCTAssertEqual(counts["a"]?["GET api/v1/dashboard/schedule"], 2)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 下载速率缺失时保留旧读数，真实零上传独立更新，恢复后清除失败提示。
  func testNativeDashboardDownloaderReadings() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    tap(tabButton("我的", app: app), app: app)
    let down = app.staticTexts["1.0 KB/s"].firstMatch
    reveal(down, app: app)
    XCTAssertTrue(down.waitForExistence(timeout: 10))
    let up = app.staticTexts["512 B/s"].firstMatch
    XCTAssertTrue(up.waitForExistence(timeout: 5))
    try await configure("a", mode: "downloader-partial")
    let failed = app.staticTexts["更新失败"]
    XCTAssertTrue(failed.waitForExistence(timeout: 12))
    XCTAssertTrue(down.exists)
    XCTAssertTrue(app.staticTexts["0 B/s"].firstMatch.exists)
    XCTAssertFalse(up.exists)
    capture("dashboard-downloader-partial")
    try await configure("a", mode: "ready")
    XCTAssertTrue(up.waitForExistence(timeout: 12))
    XCTAssertFalse(failed.exists)
    XCTAssertTrue(down.exists)
    capture("dashboard-downloader-recovered")
  }

  /// 「我的」页持续更新后台服务与遥测，离页及后台停止请求，返回后刷新并可恢复失败列表。
  func testNativeDashboardRefreshesBackgroundServicesOnReturn() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    tap(tabButton("我的", app: app), app: app)

    let originalService = app.staticTexts["合成媒体库扫描"]
    reveal(originalService, app: app)
    XCTAssertTrue(originalService.waitForExistence(timeout: 10))
    let initialCount = try await stats()["a"]?["GET api/v1/dashboard/schedule"] ?? 0
    XCTAssertGreaterThanOrEqual(initialCount, 1)
    try await assertDashboardTelemetryRefreshes()
    let countBeforePeriodicRefresh = try await stats()["a"]?["GET api/v1/dashboard/schedule"] ?? 0
    try await configure("a", mode: "schedule-updated")
    var periodicCount = countBeforePeriodicRefresh
    for _ in 0..<60 where periodicCount <= countBeforePeriodicRefresh {
      try await Task.sleep(nanoseconds: 250_000_000)
      periodicCount = try await stats()["a"]?["GET api/v1/dashboard/schedule"] ?? 0
    }
    XCTAssertGreaterThan(periodicCount, countBeforePeriodicRefresh, "停留我的页时后台服务未在 15 秒内更新")
    let updatedService = app.staticTexts["合成媒体库扫描（已更新）"]
    XCTAssertTrue(updatedService.waitForExistence(timeout: 5))
    XCTAssertFalse(originalService.exists)

    tap(tabButton("发现", app: app), app: app)
    try await assertDashboardTelemetryPauses()
    try await configure("a", mode: "ready")
    tap(tabButton("我的", app: app), app: app)

    var scheduleCount = try await stats()["a"]?["GET api/v1/dashboard/schedule"] ?? 0
    for _ in 0..<30 where scheduleCount <= periodicCount {
      try await Task.sleep(nanoseconds: 100_000_000)
      scheduleCount = try await stats()["a"]?["GET api/v1/dashboard/schedule"] ?? 0
    }
    XCTAssertGreaterThan(
      scheduleCount, periodicCount,
      "返回我的页后未重新请求后台服务；当前计数：\(scheduleCount)，原计数：\(periodicCount)"
    )
    XCTAssertTrue(originalService.waitForExistence(timeout: 10))
    XCTAssertFalse(updatedService.exists)

    tap(tabButton("发现", app: app), app: app)
    try await configure("a", mode: "schedule-failed")
    tap(tabButton("我的", app: app), app: app)
    var failedRefreshCount = try await stats()["a"]?["GET api/v1/dashboard/schedule"] ?? 0
    for _ in 0..<30 where failedRefreshCount <= scheduleCount {
      try await Task.sleep(nanoseconds: 100_000_000)
      failedRefreshCount = try await stats()["a"]?["GET api/v1/dashboard/schedule"] ?? 0
    }
    XCTAssertGreaterThan(failedRefreshCount, scheduleCount, "返回我的页后未发起后台服务失败重试")
    let staleStatus = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "更新失败，显示缓存")
    ).firstMatch
    XCTAssertTrue(staleStatus.waitForExistence(timeout: 10))
    XCTAssertTrue(originalService.exists)
    scheduleCount = failedRefreshCount
    let retry = app.buttons["native-dashboard-services-retry"]
    XCTAssertTrue(retry.exists)
    reveal(retry, app: app)
    try await configure("a", mode: "schedule-updated")
    tap(retry, app: app)
    var countsAfterRetry = try await stats()
    for _ in 0..<20
    where (countsAfterRetry["a"]?["GET api/v1/dashboard/schedule"] ?? 0) <= scheduleCount {
      try await Task.sleep(nanoseconds: 100_000_000)
      countsAfterRetry = try await stats()
    }
    XCTAssertGreaterThan(
      countsAfterRetry["a"]?["GET api/v1/dashboard/schedule"] ?? 0, scheduleCount)
    let staleStatusDisappeared = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"), object: staleStatus)
    XCTAssertEqual(XCTWaiter.wait(for: [staleStatusDisappeared], timeout: 10), .completed)
    XCTAssertTrue(updatedService.waitForExistence(timeout: 10))
    XCTAssertFalse(originalService.exists)

    XCUIDevice.shared.press(.home)
    let background = XCTNSPredicateExpectation(
      predicate: NSPredicate(
        format: "state == %d OR state == %d",
        XCUIApplication.State.runningBackground.rawValue,
        XCUIApplication.State.runningBackgroundSuspended.rawValue), object: app)
    XCTAssertEqual(XCTWaiter.wait(for: [background], timeout: 5), .completed)
    try await assertDashboardTelemetryPauses()
    let backgroundScheduleCount = try await stats()["a"]?["GET api/v1/dashboard/schedule"] ?? 0
    try await configure("a", mode: "ready")
    app.activate()
    XCTAssertTrue(originalService.waitForExistence(timeout: 10))
    let foregroundScheduleCount = try await stats()["a"]?["GET api/v1/dashboard/schedule"] ?? 0
    XCTAssertGreaterThan(foregroundScheduleCount, backgroundScheduleCount)
    try await assertDashboardTelemetryRefreshes()
    XCTAssertEqual(app.webViews.count, 0)
    let finalCounts = try await stats()
    XCTAssertEqual(finalCounts["unexpected"], [:])
  }

  /// 观察超过完整内存轮询周期，确认当前可见仪表盘的 CPU 和内存都继续发起真实请求。
  private func assertDashboardTelemetryRefreshes() async throws {
    let initial = try await stats()["a"] ?? [:]
    let keys = ["GET api/v1/dashboard/cpu", "GET api/v1/dashboard/memory"]
    var latest = initial
    for _ in 0..<60
    where keys.contains(where: { latest[$0, default: 0] <= initial[$0, default: 0] }) {
      try await Task.sleep(nanoseconds: 250_000_000)
      latest = try await stats()["a"] ?? [:]
    }
    for key in keys {
      XCTAssertGreaterThan(latest[key, default: 0], initial[key, default: 0], "仪表盘遥测未继续轮询：\(key)")
    }
  }

  /// 离开标签或进入后台后等待在途请求收敛，再跨过完整轮询周期确认私有遥测与服务都停止请求。
  private func assertDashboardTelemetryPauses() async throws {
    try await Task.sleep(nanoseconds: 1_000_000_000)
    let initial = try await stats()["a"] ?? [:]
    try await Task.sleep(nanoseconds: 11_000_000_000)
    let latest = try await stats()["a"] ?? [:]
    for key in [
      "GET api/v1/dashboard/cpu", "GET api/v1/dashboard/memory",
      "GET api/v1/dashboard/network", "GET api/v1/dashboard/downloader",
      "GET api/v1/dashboard/schedule",
    ] {
      XCTAssertEqual(latest[key, default: 0], initial[key, default: 0], "仪表盘离页后仍有请求：\(key)")
    }
  }

  /// 单独授权 PT 搜索的普通账号可在播放偏好中绑定个人媒体服务器账号，影视和管理端点保持不可达。
  func testNativeBusinessHidesUnpermittedEntries() async throws {
    let app = try await signInToNativeBusiness("b", mode: "resource-search-only")
    defer { app.terminate() }
    assertAccount("b", app: app)
    capture("native-v2-account")
    XCTAssertFalse(tabButton("发现", app: app).exists)
    XCTAssertFalse(tabButton("订阅", app: app).exists)
    XCTAssertFalse(tabButton("探索", app: app).exists)
    XCTAssertFalse(tabButton("搜索", app: app).exists)
    XCTAssertTrue(tabButton("更多", app: app).exists)

    openSettingsHub(app: app)
    XCTAssertFalse(app.buttons["native-settings-mediaservers"].exists)
    let playbackEntry = app.buttons["native-settings-playback"]
    reveal(playbackEntry, app: app)
    XCTAssertTrue(playbackEntry.waitForExistence(timeout: 8))
    tap(playbackEntry, app: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-playback-decode-mode"].firstMatch
        .waitForExistence(timeout: 8))
    let bindBtn = app.buttons["native-mediaserver-bind-Emby"]
    XCTAssertTrue(bindBtn.waitForExistence(timeout: 8))
    tap(bindBtn, app: app)
    let pwdField = app.secureTextFields["native-mediaserver-bind-password"]
    XCTAssertTrue(pwdField.waitForExistence(timeout: 8))
    tap(pwdField, app: app)
    pwdField.typeText("synthetic-emby-pass")
    let submitBtn = app.buttons["native-mediaserver-bind-submit"]
    XCTAssertTrue(submitBtn.waitForExistence(timeout: 5))
    submitBtn.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["native-mediaserver-bindings-feedback"].firstMatch
        .waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["native-mediaserver-unbind-Emby"].waitForExistence(timeout: 6))

    let counts = try await stats()
    XCTAssertEqual(counts["b"]?["GET api/v1/mediaserver/account-bindings"], 1)
    XCTAssertEqual(counts["b"]?["POST api/v1/mediaserver/account-bindings"], 1)
    XCTAssertTrue(
      counts["b"]?.keys.allSatisfy {
        !$0.contains("/discover/") && !$0.contains("/media/") && !$0.contains("/dashboard/")
          && !$0.contains("/system/setting/")
      } == true)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 从真实连接与登录进入当前会话，等待业务壳出现但保留它的默认选项。
  /// 验证深色「星夜紫玫」玻璃主题渲染层次与「播放偏好 -> STRM 直链播放」默认开启开关。
  func testNativeSettingsCinematicThemeAndStrmPlaybackToggle() async throws {
    let app = try await signInToNativeBusiness(
      extra: [
        "-nativeV2.appearance.mode", "dark",
        "-nativeV2.appearance.bgPreset", "cinematic",
        "-nativeV2.appearance.accentPreset", "violet",
      ])
    defer { app.terminate() }
    openSettingsHub(app: app)
    XCTAssertTrue(app.scrollViews["native-settings-scroll"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-workspace-sites"].exists)
    XCTAssertFalse(app.buttons["native-workspace-users"].exists)
    XCTAssertFalse(app.buttons["native-workspace-channel-auth"].exists)
    try await Task.sleep(nanoseconds: 1_500_000_000)
    capture("native-settings-cinematic-top")

    let scroll = app.scrollViews["native-settings-scroll"]
    scroll.swipeUp()
    try await Task.sleep(nanoseconds: 800_000_000)
    capture("native-settings-cinematic-bottom")

    scroll.swipeDown()
    let playbackRow = app.buttons["native-settings-playback"]
    reveal(playbackRow, app: app)
    XCTAssertTrue(playbackRow.waitForExistence(timeout: 10))
    tap(playbackRow, app: app)
    let strmToggle = app.switches["native-playback-strm-direct"]
    XCTAssertTrue(strmToggle.waitForExistence(timeout: 10))
    XCTAssertEqual(strmToggle.value as? String, "1")
  }

  /// 从详情选段实播，并从首段末尾自动换段，累计时间不能重置为零。
  func testNativeMultipartSelectionAndAutomaticPlayback() async throws {
    let app = try await signInToNativeBusiness("a", mode: "multipart")
    defer { app.terminate() }
    tap(tabButton("发现", app: app), app: app)
    let card = app.buttons["native-discover-poster-latest|Emby|multi-main"].firstMatch
    reveal(card, app: app)
    XCTAssertTrue(card.waitForExistence(timeout: 12))
    tap(card, app: app)
    let version = app.buttons["native-mediaserver-preplay-source"].firstMatch
    reveal(version, app: app)
    XCTAssertTrue(version.waitForExistence(timeout: 10))
    tap(version, app: app)
    tap(app.buttons["另一版本"].firstMatch, app: app)
    let second = app.buttons["native-mediaserver-part-2"].firstMatch
    reveal(second, app: app)
    XCTAssertTrue(second.waitForExistence(timeout: 10))
    tap(second, app: app)
    let pause = app.buttons["暂停"].firstMatch
    XCTAssertTrue(pause.waitForExistence(timeout: 15))
    pause.tap()
    let elapsed = app.staticTexts["playback-elapsed"].firstMatch
    let duration = app.buttons["playback-duration"].firstMatch
    XCTAssertEqual(duration.label, "01:20")
    XCTAssertTrue(elapsed.label.hasPrefix("00:4"), elapsed.label)
    var counts = try await stats()
    XCTAssertGreaterThan(counts["a"]?["stream-info:multi-alt-cd2:multi-alt-source2"] ?? 0, 0)
    XCTAssertEqual(counts["a"]?["stream-info:multi-main-cd2:multi-main-source2"] ?? 0, 0)
    capture("multipart-second-segment-cumulative-time")
    // 用真实触摸跨过段边界，再让解码器真实播放结束并触发下一段。
    let progress = app.sliders["playback-progress"].firstMatch
    progress.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.5)).press(
      forDuration: 0.15,
      thenDragTo: progress.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.5)))
    for _ in 0..<40 {
      counts = try await stats()
      if (counts["a"]?["stream-info:multi-alt:multi-alt"] ?? 0) > 0 { break }
      try await Task.sleep(for: .milliseconds(250))
    }
    capture("multipart-after-cross-part-seek")
    XCTAssertGreaterThan(counts["a"]?["stream-info:multi-alt:multi-alt"] ?? 0, 0)
    for _ in 0..<120 {
      counts = try await stats()
      if (counts["a"]?["stream-info:multi-alt-cd2:multi-alt-source2"] ?? 0) >= 2 { break }
      try await Task.sleep(for: .milliseconds(250))
    }
    XCTAssertGreaterThanOrEqual(counts["a"]?["stream-info:multi-alt-cd2:multi-alt-source2"] ?? 0, 2)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 验证章节高亮、横竖屏锁定恢复、铺满与方向互不干扰、小窗入口和更多菜单。
  func testNativeVideoChapterSeekKeepsCurrentMarker() async throws {
    let app = try await signInToNativeBusiness("a", mode: "mediaserver")
    defer { app.terminate() }
    tap(tabButton("发现", app: app), app: app)
    let resume = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH 'native-discover-continue-'")
    )
    .firstMatch
    reveal(resume, app: app)
    XCTAssertTrue(resume.waitForExistence(timeout: 10))
    tap(resume, app: app)
    let pause = app.buttons["暂停"].firstMatch
    XCTAssertTrue(pause.waitForExistence(timeout: 10))
    pause.tap()
    let chapter = app.buttons["playback-chapter-10000"].firstMatch
    XCTAssertTrue(chapter.waitForExistence(timeout: 8))
    chapter.tap()
    let selected = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in chapter.isSelected }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
    XCTAssertEqual(app.staticTexts["playback-elapsed"].firstMatch.label, "00:10")
    XCTAssertTrue(app.buttons["播放"].firstMatch.exists)
    let orientation = app.buttons["video-playback-orientation"].firstMatch
    let pip = app.buttons["video-playback-pip"].firstMatch
    let subtitles = app.buttons["video-playback-subtitles"].firstMatch
    let audio = app.buttons["video-playback-audio"].firstMatch
    let more = app.buttons["video-playback-more"].firstMatch
    // 默认横屏顶栏外露小窗、字幕、音轨与更多；画面比例和投屏收进更多菜单。
    XCTAssertTrue(orientation.isHittable)
    XCTAssertTrue(pip.exists)
    XCTAssertTrue(subtitles.isHittable)
    XCTAssertTrue(audio.isHittable)
    XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
    XCTAssertTrue(app.buttons["播放"].firstMatch.exists)
    XCTAssertEqual(app.staticTexts["playback-elapsed"].firstMatch.label, "00:10")
    try await assertVideoScreenLockRecovery(app, landscape: true)
    capture("player-refined-landscape-chapters")
    more.tap()
    XCTAssertTrue(app.buttons["章节"].firstMatch.waitForExistence(timeout: 5))
    let landscapeFill = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "铺满屏幕"))
      .firstMatch
    XCTAssertTrue(landscapeFill.exists)
    XCTAssertTrue(app.buttons["投屏与隔空播放"].firstMatch.exists)
    capture("player-more-landscape")
    landscapeFill.tap()
    XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
    XCTAssertEqual(app.staticTexts["playback-elapsed"].firstMatch.label, "00:10")
    more.tap()
    let landscapeFit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "适应屏幕"))
      .firstMatch
    XCTAssertTrue(landscapeFit.waitForExistence(timeout: 5))
    landscapeFit.tap()
    orientation.tap()
    let portrait = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in
        app.windows.firstMatch.frame.height > app.windows.firstMatch.frame.width
      }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 8), .completed)
    XCTAssertFalse(pip.exists)
    XCTAssertFalse(subtitles.exists)
    XCTAssertFalse(audio.exists)
    try await assertVideoScreenLockRecovery(app, landscape: false)
    capture("player-refined-portrait-chapters")
    more.tap()
    XCTAssertTrue(app.buttons["章节"].firstMatch.waitForExistence(timeout: 5))
    // 系统菜单把副标题合并进辅助功能标签，按动作名称前缀匹配。
    let fill = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "铺满屏幕")).firstMatch
    XCTAssertTrue(fill.exists)
    XCTAssertTrue(app.buttons["投屏与隔空播放"].firstMatch.exists)
    capture("player-more-portrait")
    fill.tap()
    XCTAssertGreaterThan(app.windows.firstMatch.frame.height, app.windows.firstMatch.frame.width)
    XCTAssertEqual(app.staticTexts["playback-elapsed"].firstMatch.label, "00:10")
    more.tap()
    let fit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "适应屏幕")).firstMatch
    XCTAssertTrue(fit.waitForExistence(timeout: 5))
    fit.tap()
    app.buttons["播放"].firstMatch.tap()
    try await assertVideoScreenLockRecovery(app, landscape: false, playing: true)
  }

  /// 在两个方向等待解锁图标隐藏后轻触唤回，分别校验暂停与播放时的防误触和状态保持。
  private func assertVideoScreenLockRecovery(
    _ app: XCUIApplication, landscape: Bool, playing: Bool = false
  ) async throws {
    let lock = app.buttons["video-playback-lock"].firstMatch
    let orientation = app.buttons["video-playback-orientation"].firstMatch
    let progress = app.sliders["playback-progress"].firstMatch
    let elapsed = app.staticTexts["playback-elapsed"].firstMatch
    let currentTime = elapsed.label
    let originalDeviceOrientation = XCUIDevice.shared.orientation
    defer { XCUIDevice.shared.orientation = originalDeviceOrientation }
    XCTAssertTrue(lock.isHittable)
    lock.tap()
    XCTAssertEqual(lock.value as? String, "已锁定")
    // 隐藏控件先检查存在性，避免 XCTest 自动查找重试耗尽解锁图标的三秒显示窗口。
    XCTAssertFalse(orientation.exists && orientation.isHittable)
    XCTAssertFalse(progress.exists && progress.isHittable)
    let more = app.buttons["video-playback-more"].firstMatch
    XCTAssertFalse(more.exists && more.isHittable)

    let hidden = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in !lock.exists || !lock.isHittable }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 6), .completed)
    XCUIDevice.shared.orientation = landscape ? .portrait : .landscapeLeft
    try await Task.sleep(for: .milliseconds(600))
    let frame = app.windows.firstMatch.frame
    XCTAssertEqual(frame.width > frame.height, landscape)
    XCUIDevice.shared.orientation = originalDeviceOrientation
    try await Task.sleep(for: .milliseconds(600))

    // 锁定后双击右侧不能快进；单击只恢复解锁入口，不能恢复普通控制层。
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45)).doubleTap()
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
    let revealed = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in lock.exists && lock.isHittable }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [revealed], timeout: 5), .completed)
    XCTAssertEqual(lock.value as? String, "已锁定")
    XCTAssertFalse(orientation.exists && orientation.isHittable)
    XCTAssertFalse(progress.exists && progress.isHittable)
    lock.tap()
    XCTAssertEqual(lock.value as? String, "未锁定")
    XCTAssertTrue(orientation.isHittable)
    XCTAssertTrue(progress.isHittable)
    XCTAssertTrue(app.buttons[playing ? "暂停" : "播放"].firstMatch.isHittable)
    if playing {
      XCTAssertNotEqual(elapsed.label, currentTime)
    } else {
      XCTAssertEqual(elapsed.label, currentTime)
    }
    let unlockedFrame = app.windows.firstMatch.frame
    XCTAssertEqual(unlockedFrame.width > unlockedFrame.height, landscape)
    let name = landscape ? "player-lock-recovered-landscape" : "player-lock-recovered-portrait"
    capture(playing ? name + "-playing" : name)
  }

  /// 用本地合成 HLS 实播，验证菜单、实际解码、换流清理与失败回退。
  func testNativeEmbyQuality() async throws {
    let app = try await signInToNativeBusiness("a", mode: "emby-quality")
    defer { app.terminate() }
    tap(tabButton("发现", app: app), app: app)
    let resume = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH 'native-discover-continue-'")
    ).firstMatch
    reveal(resume, app: app)
    XCTAssertTrue(resume.waitForExistence(timeout: 10))
    tap(resume, app: app)
    let more = app.buttons["video-playback-more"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 15))
    // 控件先注册再随播放器转至横屏，在旋转结束后检查命中区域。
    if UIDevice.current.userInterfaceIdiom == .phone {
      let window = app.windows.firstMatch
      for _ in 0..<40 {
        let frame = window.frame
        if frame.width > frame.height { break }
        try await Task.sleep(for: .milliseconds(200))
      }
      XCTAssertGreaterThan(window.frame.width, window.frame.height)
    }
    try await Task.sleep(for: .milliseconds(700))
    /// 通过真实播放器菜单读取当前档位，控制层自动收起后先唤醒。
    func openQuality(_ current: String) async throws {
      // 换流后顶栏会重新布局，点击非播放按钮区域唤起控制层。只等待可点击性，不重试换流动作。
      for _ in 0..<3 {
        if more.exists && !more.frame.isEmpty && more.isHittable { break }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.32)).tap()
        try await Task.sleep(for: .milliseconds(500))
      }
      guard more.exists && more.isHittable else {
        XCTFail("播放器未显示更多菜单")
        return
      }
      more.tap()
      let option = app.buttons.matching(
        NSPredicate(format: "label BEGINSWITH %@", "Emby 画质 · " + current)
      ).firstMatch
      XCTAssertTrue(option.waitForExistence(timeout: 6))
      option.tap()
    }
    try await openQuality("原画")
    tap(app.buttons["720p · 4 Mbps"].firstMatch, app: app)
    for _ in 0..<40 {
      if (try await stats()["a"]?["quality-segment"] ?? 0) > 0 { break }
      try await Task.sleep(for: .milliseconds(250))
    }
    try await Task.sleep(for: .seconds(2))
    try await openQuality("720p")
    XCTAssertTrue(app.buttons["实际解码 · 256 × 144"].firstMatch.waitForExistence(timeout: 5))
    capture("quality-720-live")
    tap(app.buttons["480p · 2 Mbps"].firstMatch, app: app)
    for _ in 0..<60 {
      if (try await stats()["a"]?["quality-stop"] ?? 0) >= 2 { break }
      try await Task.sleep(for: .milliseconds(250))
    }
    // 上游清理可早于原画第一帧，等待回退后的控制层稳定。
    try await Task.sleep(for: .seconds(2))
    try await openQuality("原画")
    XCTAssertTrue(app.buttons["实际解码 · 320 × 180"].firstMatch.waitForExistence(timeout: 5))
    capture("quality-original-recovered")
    let counts = try await stats()["a"] ?? [:]
    XCTAssertGreaterThan(counts["quality-segment"] ?? 0, 0)
    XCTAssertGreaterThan(counts["quality-transcode"] ?? 0, 0)
    XCTAssertGreaterThan(counts["quality-480"] ?? 0, 0)
    XCTAssertEqual(counts["quality-stop"], 2)
    XCTAssertNil(counts["quality-unexpected-headers"])
  }

  /// 在设置页切换预览并修改分区，再从真实播放菜单核对当前轨道与隐藏项。
  func testNativePlaybackInformation() async throws {
    try await configure("a", mode: "mediaserver", reset: true)
    let app = try cleanPicker()
    defer { app.terminate() }
    connect("a", app: app)
    enterCredentials("a", app: app)
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("我的", app: app).waitForExistence(timeout: 15))

    openSettingsHub(app: app)
    let preferences = app.buttons["native-settings-playback"]
    reveal(preferences, app: app)
    tap(preferences, app: app)
    let info = app.buttons["native-playback-info"]
    reveal(info, app: app)
    tap(info, app: app)
    let splash = app.segmentedControls.buttons["开播徽章"].firstMatch
    XCTAssertTrue(splash.waitForExistence(timeout: 10))
    capture("playback-info-preferences")
    splash.tap()
    capture("playback-info-splash-preview")
    let autoHide = app.buttons["info-autoHide"].firstMatch
    reveal(autoHide, app: app)
    tap(autoHide, app: app)
    tap(app.buttons["10 秒"].firstMatch, app: app)
    toggle("info-system", to: false, app: app)
    let back = app.navigationBars.buttons.element(boundBy: 0)
    back.tap()
    tap(info, app: app)
    let system = app.switches["info-system"]
    XCTAssertTrue(system.waitForExistence(timeout: 6))
    XCTAssertEqual(system.value as? String, "0")
    back.tap()
    let discoverTab = tabButton("发现", app: app)
    XCTAssertTrue(discoverTab.waitForExistence(timeout: 10))
    tap(discoverTab, app: app)

    let providerCard = app.descendants(matching: .any)["native-discover-provider-library|lib-tv"]
      .firstMatch
    reveal(providerCard, app: app)
    XCTAssertTrue(providerCard.waitForExistence(timeout: 15))
    tap(providerCard, app: app)

    let seriesCard = app.descendants(matching: .any)["native-mediaserver-item-series-100"]
      .firstMatch
    XCTAssertTrue(seriesCard.waitForExistence(timeout: 15))
    tap(seriesCard, app: app)

    let seasonCard = app.descendants(matching: .any)["native-mediaserver-season-season-1"]
      .firstMatch
    reveal(seasonCard, app: app)
    XCTAssertTrue(seasonCard.waitForExistence(timeout: 10))
    tap(seasonCard, app: app)

    let ep1Row = app.descendants(matching: .any)["native-mediaserver-episode-row-ep-101"].firstMatch
    reveal(ep1Row, app: app)
    XCTAssertTrue(ep1Row.waitForExistence(timeout: 15))
    tap(ep1Row, app: app)

    let playBtn = app.buttons["native-mediaserver-detail-play"].firstMatch
    XCTAssertTrue(playBtn.waitForExistence(timeout: 15))
    tap(playBtn, app: app)

    let moreBtn = app.buttons["video-playback-more"].firstMatch
    XCTAssertTrue(moreBtn.waitForExistence(timeout: 15))
    let pause = app.buttons["暂停"].firstMatch
    if pause.waitForExistence(timeout: 5), pause.isHittable { pause.tap() }
    tap(moreBtn, app: app)
    let entry = app.buttons["播放信息"].firstMatch
    XCTAssertTrue(entry.waitForExistence(timeout: 8))
    entry.tap()
    let close = app.buttons["playback-info-close"]
    XCTAssertTrue(close.waitForExistence(timeout: 8))
    let resolution = app.staticTexts["playback-info-video-分辨率"]
    XCTAssertTrue(resolution.waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["playback-info-system-热状态"].exists)
    XCTAssertFalse(app.staticTexts["示例影片.mkv"].exists)
    XCTAssertFalse(app.staticTexts["und"].exists)
    XCTAssertTrue(resolution.label.contains("320") && resolution.label.contains("180"))
    capture("playback-info-live")
    XCTAssertTrue(close.waitForNonExistence(timeout: 14))
    tap(moreBtn, app: app)
    tap(entry, app: app)
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    close.tap()
    XCTAssertTrue(moreBtn.waitForExistence(timeout: 5))
  }

  /// 通过直链打开合成视频，实测旋转、后台回收以及横屏关闭后的页面和方向。
  @available(iOS 16.4, *)
  func testNativeVideoWindowTransitions() async throws {
    try await configure("a", mode: "emby-quality", reset: true)
    let app = try cleanPicker()
    defer { app.terminate() }
    var link = URLComponents()
    link.scheme = "moviepilot"
    link.host = "play"
    let stream = base + "synthetic-emby/Videos/fixture/stream?api_key=synthetic-emby"
    link.queryItems = [
      URLQueryItem(name: "url", value: stream + "&sample=" + UUID().uuidString),
      URLQueryItem(name: "type", value: "video"),
      URLQueryItem(name: "title", value: "横屏播放测试"),
    ]
    app.open(try XCTUnwrap(link.url))
    let close = app.buttons["video-playback-close"].firstMatch
    let orientation = app.buttons["video-playback-orientation"].firstMatch
    let elapsed = app.staticTexts["playback-elapsed"].firstMatch
    let pause = app.buttons["暂停"].firstMatch
    XCTAssertTrue(close.waitForExistence(timeout: 15))
    XCTAssertTrue(pause.waitForExistence(timeout: 15))
    pause.tap()
    if app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height {
      orientation.tap()
      let portrait = XCTNSPredicateExpectation(
        predicate: NSPredicate { _, _ in
          app.windows.firstMatch.frame.height > app.windows.firstMatch.frame.width
        }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 8), .completed)
    }
    // 保持暂停切回竖屏后主动起播，再转横屏，确保无需再次点击播放。
    let play = app.buttons["播放"].firstMatch
    XCTAssertTrue(play.isHittable)
    play.tap()
    XCTAssertTrue(pause.waitForExistence(timeout: 5))
    orientation.tap()
    let rotated = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in
        app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
      }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 8), .completed)
    let position = elapsed.label
    let advancing = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label != %@", position), object: elapsed)
    XCTAssertEqual(XCTWaiter.wait(for: [advancing], timeout: 4), .completed)
    XCTAssertTrue(pause.isHittable)
    pause.tap()
    XCTAssertTrue(play.waitForExistence(timeout: 5))

    // 超过引擎的 15 秒后台保留窗口，横屏回来仍应保持暂停并可继续播放。
    XCUIDevice.shared.press(.home)
    try await Task.sleep(for: .seconds(18))
    app.activate()
    XCTAssertTrue(play.waitForExistence(timeout: 15))
    XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
    let resumedAt = elapsed.label
    XCTAssertNotEqual(resumedAt, "00:00")
    play.tap()
    let resumed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label != %@", resumedAt), object: elapsed)
    XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 10), .completed)
    XCTAssertTrue(pause.isHittable)
    capture("aether-landscape-resumed")
    close.tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.textFields["native-v2-address"].waitForExistence(timeout: 8))
    XCTAssertGreaterThan(app.windows.firstMatch.frame.height, app.windows.firstMatch.frame.width)
  }

  /// 验收 AetherEngine 的设置、媒体服务器起播、章节跳转与单内核菜单。
  func testNativeAetherPlayback() async throws {
    try await configure("a", mode: "mediaserver", reset: true)
    let app = try cleanPicker()
    defer { app.terminate() }
    connect("a", app: app)
    enterCredentials("a", app: app)
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("我的", app: app).waitForExistence(timeout: 15))

    openSettingsHub(app: app)
    let playbackRow = app.buttons["native-settings-playback"]
    reveal(playbackRow, app: app)
    XCTAssertTrue(playbackRow.waitForExistence(timeout: 10))
    tap(playbackRow, app: app)
    let decode = app.descendants(matching: .any)["native-playback-decode-mode"].firstMatch
    XCTAssertTrue(decode.waitForExistence(timeout: 10))
    XCTAssertFalse(
      app.descendants(matching: .any)["native-playback-video-engine"].firstMatch.exists)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-playback-buffer-profile"].firstMatch.exists)
    #if AETHER_ENGINE_LEGACY
      XCTAssertFalse(app.switches["native-playback-audio-night-mode"].exists)
    #else
      XCTAssertTrue(app.switches["native-playback-audio-night-mode"].exists)
    #endif
    XCTAssertEqual(app.webViews.count, 0)
    capture("aether-settings")
    tap(app.navigationBars.buttons.element(boundBy: 0), app: app)

    let discoverTab = tabButton("发现", app: app)
    XCTAssertTrue(discoverTab.waitForExistence(timeout: 10))
    tap(discoverTab, app: app)

    let providerCard = app.descendants(matching: .any)[
      "native-discover-provider-library|4:Emby|lib-tv"
    ].firstMatch
    reveal(providerCard, app: app)
    XCTAssertTrue(providerCard.waitForExistence(timeout: 15))
    tap(providerCard, app: app)

    let seriesCard = app.descendants(matching: .any)["native-mediaserver-item-series-100"]
      .firstMatch
    XCTAssertTrue(seriesCard.waitForExistence(timeout: 15))
    tap(seriesCard, app: app)

    let seasonCard = app.descendants(matching: .any)["native-mediaserver-season-season-1"]
      .firstMatch
    reveal(seasonCard, app: app)
    XCTAssertTrue(seasonCard.waitForExistence(timeout: 10))
    tap(seasonCard, app: app)

    let ep1Row = app.descendants(matching: .any)["native-mediaserver-episode-row-ep-101"].firstMatch
    reveal(ep1Row, app: app)
    XCTAssertTrue(ep1Row.waitForExistence(timeout: 15))
    tap(ep1Row, app: app)

    let playBtn = app.buttons["native-mediaserver-detail-play"].firstMatch
    XCTAssertTrue(playBtn.waitForExistence(timeout: 15))
    tap(playBtn, app: app)

    let moreBtn = app.buttons["video-playback-more"].firstMatch
    XCTAssertTrue(moreBtn.waitForExistence(timeout: 15))
    XCTAssertFalse(app.staticTexts["playback-engine-badge"].exists)
    XCTAssertFalse(app.staticTexts["playback-route-badge"].exists)
    XCTAssertEqual(app.webViews.count, 0)
    try await Task.sleep(nanoseconds: 1_800_000_000)
    let playbackProgress = app.sliders["playback-progress"].firstMatch
    XCTAssertTrue(playbackProgress.waitForExistence(timeout: 25))
    let seekable = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == YES"), object: playbackProgress)
    XCTAssertEqual(XCTWaiter.wait(for: [seekable], timeout: 12), .completed)
    capture("aether-player-initial")

    // 章节点击、竖屏分行与固定方向切换都复用同一播放会话。
    let pause = app.buttons["暂停"].firstMatch
    if pause.isHittable { pause.tap() }
    let chapter = app.buttons["playback-chapter-10000"].firstMatch
    XCTAssertTrue(chapter.waitForExistence(timeout: 8))
    chapter.tap()
    let elapsed = app.staticTexts["playback-elapsed"].firstMatch
    XCTAssertTrue(
      NSPredicate(format: "label == %@", "00:10").evaluate(with: elapsed)
        || XCTWaiter.wait(
          for: [
            XCTNSPredicateExpectation(
              predicate: NSPredicate(format: "label == %@", "00:10"), object: elapsed)
          ], timeout: 5) == .completed
    )
    let lock = app.buttons["video-playback-lock"].firstMatch
    let slider = app.sliders["playback-progress"].firstMatch
    let orientation = app.buttons["video-playback-orientation"].firstMatch
    // 手机默认横屏，先确认横屏布局，再通过真实方向按钮进入竖屏。
    if UIDevice.current.userInterfaceIdiom == .phone {
      XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
    }
    if app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height {
      XCTAssertLessThan(abs(lock.frame.midY - slider.frame.midY), 20)
      orientation.tap()
      let initialPortrait = XCTNSPredicateExpectation(
        predicate: NSPredicate { _, _ in
          app.windows.firstMatch.frame.height > app.windows.firstMatch.frame.width
        }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [initialPortrait], timeout: 8), .completed)
    }
    XCTAssertGreaterThan(lock.frame.midY, slider.frame.midY + 20)
    capture("player-portrait-chapters")
    orientation.tap()
    let landscape = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in
        app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
      }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 8), .completed)
    XCTAssertLessThan(abs(lock.frame.midY - slider.frame.midY), 20)
    capture("player-landscape-chapters")
    lock.tap()
    XCTAssertEqual(lock.value as? String, "已锁定")
    lock.tap()
    XCTAssertEqual(lock.value as? String, "未锁定")
    XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
    orientation.tap()
    let portrait = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in
        app.windows.firstMatch.frame.height > app.windows.firstMatch.frame.width
      }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 8), .completed)

    let more = app.buttons["video-playback-more"].firstMatch
    let canvas = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
    if !more.isHittable { canvas.tap() }
    XCTAssertTrue(more.isHittable)
    more.tap()
    XCTAssertFalse(
      app.buttons.matching(
        NSPredicate(format: "label BEGINSWITH %@", "切换播放内核")
      ).firstMatch.exists)
    XCTAssertTrue(
      app.buttons.matching(
        NSPredicate(format: "label CONTAINS %@", "播放方式")
      ).firstMatch.exists)
    capture("aether-video-menu")
    // 点按系统菜单左侧的画面，避开菜单覆盖的中间区域。
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.4)).tap()
    let close = app.buttons["video-playback-close"].firstMatch
    let canClose = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "hittable == YES"), object: close)
    XCTAssertEqual(XCTWaiter.wait(for: [canClose], timeout: 8), .completed)
    close.tap()
    XCTAssertTrue(playBtn.waitForExistence(timeout: 10))

    let counts = try await stats()
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/mediaserver/stream-info"] ?? 0, 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/mediaserver/stream"] ?? 0, 1)
    XCTAssertTrue(
      counts["unexpected", default: [:]].keys.allSatisfy {
        !$0.contains("index.html") && !$0.contains("/assets/")
      },
      "Unexpected web requests: \(counts["unexpected"] ?? [:])")
  }

  /// 通过实例选择和真实登录控件建立本案例会话，不绕过认证或继承上一案例状态。
  private func signInToNativeBusiness(
    _ profile: String = "a", mode: String = "ready", extra: [String] = []
  )
    async throws -> XCUIApplication
  {
    try await configure(profile, mode: mode, reset: true)
    let app = try cleanPicker(extra: extra)
    connect(profile, app: app)
    enterCredentials(profile, app: app)
    tap(app.buttons["native-v2-login"], app: app)
    XCTAssertTrue(tabButton("我的", app: app).waitForExistence(timeout: 15))
    dismissSystemPasswordSavePrompt(app)
    return app
  }

  /// 通过主标签「订阅」或「更多」总枢纽直达指定功能页面。
  private func openOverflowItem(
    _ identifier: String, viaTab tab: String = "更多", app: XCUIApplication
  ) {
    if identifier == "native-workspace-subscriptions" {
      let subTab = tabButton("订阅", app: app)
      XCTAssertTrue(subTab.waitForExistence(timeout: 10))
      tap(subTab, app: app)
      return
    }
    if identifier == "native-workspace-calendar"
      || identifier == "native-workspace-subscribe-community"
    {
      let subTab = tabButton("订阅", app: app)
      XCTAssertTrue(subTab.waitForExistence(timeout: 10))
      tap(subTab, app: app)
      let targetId =
        identifier == "native-workspace-calendar"
        ? "native-subscriptions-calendar" : "native-subscriptions-community"
      let navBtn = app.buttons[targetId]
      XCTAssertTrue(navBtn.waitForExistence(timeout: 10))
      tap(navBtn, app: app)
      return
    }
    let moreTab = tabButton("更多", app: app)
    XCTAssertTrue(moreTab.waitForExistence(timeout: 10))
    tap(moreTab, app: app)
    if !app.scrollViews["native-more-scroll"].waitForExistence(timeout: 2.5) {
      tap(moreTab, app: app)
    }
    XCTAssertTrue(app.scrollViews["native-more-scroll"].waitForExistence(timeout: 8))
    let item = app.buttons[identifier]
    if !item.waitForExistence(timeout: 4) || !item.isHittable {
      reveal(item, app: app)
    }
    XCTAssertTrue(item.waitForExistence(timeout: 6))
    tap(item, app: app)
  }

  /// 通过「更多」主标签右上角齿轮按钮进入原生设置中心。
  private func openSettingsHub(app: XCUIApplication) {
    if app.scrollViews["native-settings-scroll"].exists
      && app.scrollViews["native-settings-scroll"].isHittable
    {
      return
    }
    let moreTab = tabButton("更多", app: app)
    XCTAssertTrue(moreTab.waitForExistence(timeout: 10))
    tap(moreTab, app: app)
    if !app.scrollViews["native-more-scroll"].waitForExistence(timeout: 2.5) {
      tap(moreTab, app: app)
    }
    let gearBtn = app.buttons["native-more-settings-btn"]
    XCTAssertTrue(gearBtn.waitForExistence(timeout: 8))
    tap(gearBtn, app: app)
    let settings = app.scrollViews["native-settings-scroll"]
    if !settings.waitForExistence(timeout: 2), dismissSystemPasswordSavePromptIfPresent(app),
      !settings.exists
    {
      tap(gearBtn, app: app)
    }
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
  }

  /// iPhone 底栏、iPad 顶部浮动标签栏与 iPhone Duo 竖向侧边操作区结构不同，统一解析当前平台的原生入口按钮。
  private func tabButton(_ label: String, app: XCUIApplication) -> XCUIElement {
    let tabBarButton = app.tabBars.buttons[label]
    if tabBarButton.exists { return tabBarButton }
    let toolbarButton = app.toolbars.buttons["native-v2-tab-\(label)"].firstMatch
    if toolbarButton.exists { return toolbarButton }
    let identified = app.buttons["native-v2-tab-\(label)"].firstMatch
    if identified.exists { return identified }
    return app.buttons[label].firstMatch
  }

  /// 在已登录状态下优先匹配 iPad 展开侧边栏中的列表项，否则回退到通用标签/侧栏按钮。
  private func sidebarOrTabElement(_ label: String, app: XCUIApplication) -> XCUIElement {
    let cellText = app.cells.staticTexts[label].firstMatch
    if cellText.exists && cellText.isHittable { return cellText }
    return tabButton(label, app: app)
  }

  /// 等待主画面上的真实图片代理回执，确保截图记录的是已渲染海报。
  private func waitForArtwork(_ profile: String, minimum: Int) async throws {
    let deadline = Date.now.addingTimeInterval(12)
    while Date.now < deadline {
      let current = try await stats()
      if (current[profile]?["image-served"] ?? 0) >= minimum { return }
      try await Task.sleep(nanoseconds: 200_000_000)
    }
    XCTFail("未收到足够的图片代理回执，未能确认海报加载。")
  }

  /// 以同一原生拖动距离采集首屏、文字上移、主视觉退出和正文四个连续位置。
  private func captureDiscoverScrollPhases(_ app: XCUIApplication, prefix: String) {
    let window = app.windows.firstMatch.frame
    let origin = app.coordinate(withNormalizedOffset: .zero)
    capture(prefix + "-phase-1")
    for phase in 2...4 {
      origin.withOffset(CGVector(dx: window.midX, dy: window.height * 0.70)).press(
        forDuration: 0.05,
        thenDragTo: origin.withOffset(CGVector(dx: window.midX, dy: window.height * 0.445)),
        withVelocity: .slow, thenHoldForDuration: 0.2)
      capture(prefix + "-phase-\(phase)")
    }
  }

  /// 来源节点的 0 不应被预选为周一，无改保存保留空格原文，主动选周日后才写 sun。
  func testPluginCronNumericWeekdayPreservesSource() async throws {
    let app = try await pluginAccount()
    try await verifyNumericWeekday(app, evidenceLabel: "normal")
    app.terminate()
  }

  /// 数字星期说明、自定义输入与显式选值在最大字号横屏下仍可操作并完整保存。
  func testPluginCronNumericWeekdayLargestTypeLandscape() async throws {
    let app = try await pluginAccount(extra: [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
      "-AppleInterfaceStyle", "Light",
    ])
    defer {
      app.terminate()
      XCUIDevice.shared.orientation = .portrait
    }
    XCUIDevice.shared.orientation = .landscapeLeft
    try await verifyNumericWeekday(app, evidenceLabel: "largest")
  }

  /// 在真实 API-only 原生入口完成无改与改选两次保存，独立检查完整服务端回执。
  private func verifyNumericWeekday(_ app: XCUIApplication, evidenceLabel: String) async throws {
    let original = " 0 3 * * 0  "
    let plugin = "LibraryIntegrityWeekdayFixture"
    openPlugin(plugin, initialControl: "native-plugin-field-cron", app: app)
    openCron("cron", app: app)
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, original)
    reveal(app.staticTexts["数字星期由插件解释；改选时使用星期名称。"].firstMatch, app: app)
    capture("cinematic-weekday-dialect-expression-" + evidenceLabel)
    tap(app.buttons["native-cron-unit-weekday"], app: app)
    XCTAssertTrue(app.buttons["native-cron-mode"].label.contains("自定义"))
    let custom = app.textFields["native-cron-custom-field"]
    reveal(custom, app: app)
    XCTAssertEqual(custom.value as? String, "0")
    XCTAssertFalse(app.buttons["native-cron-choice-weekday-0"].exists)
    capture("cinematic-weekday-dialect-custom-" + evidenceLabel)
    tap(app.buttons["native-cron-field-apply"], app: app)
    tap(app.buttons["native-cron-apply"], app: app)
    XCTAssertFalse(app.buttons["native-plugin-form-back"].exists)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    var state = try await pluginState()
    XCTAssertEqual(try cronModel(state, plugin: plugin)["cron"] as? String, original)
    openCron("cron", app: app)
    tap(app.buttons["native-cron-unit-weekday"], app: app)
    chooseCronMode("指定值", app: app)
    XCTAssertFalse(app.buttons["native-cron-field-apply"].isEnabled)
    tap(app.buttons["native-cron-choice-weekday-6"], app: app)
    XCTAssertTrue(app.buttons["native-cron-field-apply"].isEnabled)
    capture("cinematic-weekday-dialect-choice-" + evidenceLabel)
    tap(app.buttons["native-cron-field-apply"], app: app)
    tap(app.buttons["native-cron-apply"], app: app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    let model = try cronModel(state, plugin: plugin)
    XCTAssertEqual(model["cron"] as? String, "0 3 * * sun")
    XCTAssertEqual((model["future"] as? [String: Any])?["integer"] as? Int64, 9_007_199_254_740_993)
    XCTAssertEqual((state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/" + plugin], 2)
    XCTAssertEqual((state["receipts"] as? [[String: Any]])?.count, 2)
    XCTAssertTrue((state["unexpected"] as? [String: Int])?.isEmpty == true)
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 完整官方 Cron 表单从真实入口编辑月底计划，添加缺省模型外的绑定并完整保存/重读。
  func testPluginCronSourceBuilderSavesCompletePhysicalForm() async throws {
    let app = try await pluginAccount()
    openPlugin("LibraryScraper_copy", app: app)
    capture("cinematic-cron-source-form")
    openCron("cron", app: app)
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, "0 0 */7 * *")
    capture("cinematic-cron-expression-editor")
    tap(app.buttons["native-cron-unit-day"], app: app)
    XCTAssertTrue(app.navigationBars["日期"].waitForExistence(timeout: 5))
    chooseCronMode("月底", app: app)
    XCTAssertEqual(app.staticTexts["native-cron-field-preview"].label, "last")
    tap(app.buttons["native-cron-field-apply"], app: app)
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, "0 0 last * *")
    capture("cinematic-cron-last-day")
    tap(app.buttons["native-cron-apply"], app: app)
    reveal(app.textFields["native-plugin-field-cron"], app: app)
    XCTAssertEqual(app.textFields["native-plugin-field-cron"].value as? String, "0 0 last * *")
    var state = try await pluginState()
    XCTAssertNil((state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/LibraryScraper_copy"])
    let excluded = app.textViews["native-plugin-field-exclude_paths"]
    tap(excluded, app: app)
    excluded.typeText("/media/skip")
    dismissKeyboard(app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    let model = try cronModel(state, plugin: "LibraryScraper_copy")
    XCTAssertEqual(model["cron"] as? String, "0 0 last * *")
    XCTAssertEqual(model["exclude_paths"] as? String, "/media/skip")
    XCTAssertEqual(model["err_hosts"] as? String, "")
    XCTAssertEqual((model["future"] as? [String: Any])?["integer"] as? Int64, 9_007_199_254_740_993)
    XCTAssertEqual(
      (state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/LibraryScraper_copy"], 1)
    XCTAssertNil((state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/LibraryScraper"])
    app.navigationBars["媒体库刮削"].buttons.element(boundBy: 0).tap()
    tap(app.buttons["native-plugin-LibraryScraper_copy"], app: app)
    reveal(app.textFields["native-plugin-field-cron"], app: app)
    XCTAssertEqual(app.textFields["native-plugin-field-cron"].value as? String, "0 0 last * *")
    XCTAssertTrue((state["unexpected"] as? [String: Int])?.isEmpty == true)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 原样应用/取消保留数字、null 和缺失字段；清除/手动编辑才改变父草稿的类型和值。
  func testPluginCronPreservesTypesCancelsAndClearsExplicitly() async throws {
    let app = try await pluginAccount()
    openPlugin("CronCompatibilityFixture", app: app)
    openCron("cron", app: app)
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, "6")
    capture("cinematic-cron-plugin-specific-value")
    tap(app.buttons["native-cron-apply"], app: app)
    XCTAssertFalse(app.buttons["native-plugin-form-back"].exists)
    openCron("empty", app: app)
    XCTAssertFalse(app.buttons["native-cron-empty"].exists)
    tap(app.buttons["native-cron-apply"], app: app)
    openCron("missing", app: app)
    tap(app.buttons["native-cron-apply"], app: app)
    XCTAssertFalse(app.buttons["native-plugin-form-back"].exists)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    var state = try await pluginState()
    var model = try cronModel(state, plugin: "CronCompatibilityFixture")
    XCTAssertEqual((model["cron"] as? NSNumber)?.intValue, 6)
    XCTAssertFalse(model["cron"] is String)
    XCTAssertTrue(model["empty"] is NSNull)
    XCTAssertNil(model["missing"])
    openCron("cron", app: app)
    chooseCronPreset("weekdays", app: app)
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, "0 9 * * mon-fri")
    tap(app.buttons["native-cron-cancel"], app: app)
    XCTAssertEqual(app.textFields["native-plugin-field-cron"].value as? String, "6")
    XCTAssertFalse(app.buttons["native-plugin-form-back"].exists)
    tap(app.buttons["native-plugin-cron-clear-cron"], app: app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    model = try cronModel(state, plugin: "CronCompatibilityFixture")
    XCTAssertTrue(model["cron"] is NSNull)
    XCTAssertTrue(model["empty"] is NSNull)
    XCTAssertNil(model["missing"])
    replacePluginInput("cron", with: "6.5", app: app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    model = try cronModel(state, plugin: "CronCompatibilityFixture")
    XCTAssertEqual(model["cron"] as? String, "6.5")
    XCTAssertEqual(
      (state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/CronCompatibilityFixture"], 3)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 原生间隔字段的连续调整不会读旧值；退回取消字段、保存失败与显式重试分别生效。
  func testPluginCronStepEditingCancellationAndSaveRetry() async throws {
    let app = try await pluginAccount()
    openPlugin("LibraryScraper_copy", app: app)
    openCron("cron", app: app)
    chooseCronPreset("quarterHourly", app: app)
    tap(app.buttons["native-cron-unit-minute"], app: app)
    XCTAssertTrue(app.navigationBars["分钟"].waitForExistence(timeout: 5))
    incrementCronStep(app)
    incrementCronStep(app)
    XCTAssertEqual(app.staticTexts["native-cron-field-preview"].label, "*/17")
    capture("cinematic-cron-minute-step")
    app.navigationBars["分钟"].buttons.element(boundBy: 0).tap()
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, "*/15 * * * *")
    tap(app.buttons["native-cron-unit-minute"], app: app)
    incrementCronStep(app)
    incrementCronStep(app)
    tap(app.buttons["native-cron-field-apply"], app: app)
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, "*/17 * * * *")
    tap(app.buttons["native-cron-apply"], app: app)
    try await configurePlugins(mode: "fail_save_once")
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-error"], app: app)
    reveal(app.textFields["native-plugin-field-cron"], app: app)
    XCTAssertEqual(app.textFields["native-plugin-field-cron"].value as? String, "*/17 * * * *")
    let failed = try await pluginState()
    XCTAssertTrue((failed["receipts"] as? [[String: Any]])?.isEmpty == true)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    let state = try await pluginState()
    XCTAssertEqual(
      try cronModel(state, plugin: "LibraryScraper_copy")["cron"] as? String, "*/17 * * * *")
    XCTAssertEqual(
      (state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/LibraryScraper_copy"], 2)
    app.terminate()
  }

  /// 最大字号和横屏下可选星期、纠正空选集、应用并保存，表达式用 sun 明确星期日。
  func testPluginCronLargestTypeLandscapeSelection() async throws {
    let app = try await pluginAccount(extra: [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
      "-AppleInterfaceStyle", "Light",
    ])
    openPlugin("LibraryScraper_copy", app: app)
    openCron("cron", app: app)
    XCUIDevice.shared.orientation = .landscapeLeft
    chooseCronPreset("weekdays", app: app)
    tap(app.buttons["native-cron-unit-weekday"], app: app)
    XCTAssertTrue(app.navigationBars["星期"].waitForExistence(timeout: 5))
    chooseCronMode("指定值", app: app)
    tap(app.buttons["native-cron-choice-weekday-0"], app: app)
    XCTAssertFalse(app.buttons["native-cron-field-apply"].isEnabled)
    tap(app.buttons["native-cron-choice-weekday-6"], app: app)
    XCTAssertTrue(app.buttons["native-cron-field-apply"].isEnabled)
    capture("cinematic-cron-largest-weekday")
    tap(app.buttons["native-cron-field-apply"], app: app)
    reveal(app.textFields["native-cron-expression"], app: app)
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, "0 9 * * sun")
    capture("cinematic-cron-largest-expression")
    tap(app.buttons["native-cron-apply"], app: app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    let state = try await pluginState()
    XCTAssertEqual(
      try cronModel(state, plugin: "LibraryScraper_copy")["cron"] as? String, "0 9 * * sun")
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
    XCUIDevice.shared.orientation = .portrait
  }

  /// 小时范围、月份选值和自定义字段分别跳转；整层取消不会泄漏任一字段草稿或发出 PUT。
  func testPluginCronRangeMonthAndCustomCancellation() async throws {
    let app = try await pluginAccount()
    openPlugin("LibraryScraper_copy", app: app)
    openCron("cron", app: app)
    chooseCronPreset("daily", app: app)
    tap(app.buttons["native-cron-unit-hour"], app: app)
    XCTAssertTrue(app.navigationBars["小时"].waitForExistence(timeout: 5))
    chooseCronMode("范围", app: app)
    let start = app.steppers["native-cron-range-start"]
    reveal(start, app: app)
    start.buttons.element(boundBy: 1).tap()
    let end = app.steppers["native-cron-range-end"]
    reveal(end, app: app)
    end.buttons.element(boundBy: 0).tap()
    XCTAssertEqual(app.staticTexts["native-cron-field-preview"].label, "1-22")
    tap(app.buttons["native-cron-field-apply"], app: app)
    tap(app.buttons["native-cron-unit-month"], app: app)
    XCTAssertTrue(app.navigationBars["月份"].waitForExistence(timeout: 5))
    chooseCronMode("指定值", app: app)
    tap(app.buttons["native-cron-choice-month-12"], app: app)
    tap(app.buttons["native-cron-field-apply"], app: app)
    reveal(app.textFields["native-cron-expression"], app: app)
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, "0 1-22 * 1,12 *")
    tap(app.buttons["native-cron-unit-month"], app: app)
    chooseCronMode("自定义", app: app)
    let token = app.textFields["native-cron-custom-field"]
    tap(token, app: app)
    token.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "jan-mar")
    dismissKeyboard(app)
    tap(app.buttons["native-cron-field-apply"], app: app)
    reveal(app.textFields["native-cron-expression"], app: app)
    XCTAssertEqual(app.textFields["native-cron-expression"].value as? String, "0 1-22 * jan-mar *")
    capture("cinematic-cron-range-month-custom")
    tap(app.buttons["native-cron-cancel"], app: app)
    XCTAssertEqual(app.textFields["native-plugin-field-cron"].value as? String, "0 0 */7 * *")
    let state = try await pluginState()
    XCTAssertNil((state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/LibraryScraper_copy"])
    XCTAssertFalse(app.buttons["native-plugin-form-back"].exists)
    app.terminate()
  }

  /// 只通过真实 Cron 字段上的原生动作打开计划弹层。
  private func openCron(_ field: String, app: XCUIApplication) {
    tap(app.buttons["native-plugin-cron-edit-" + field], app: app)
    XCTAssertTrue(app.textFields["native-cron-expression"].waitForExistence(timeout: 5))
  }

  /// 使用原生菜单显式选择预设，不从空值自动生成周期。
  private func chooseCronPreset(_ id: String, app: XCUIApplication) {
    tap(app.buttons["native-cron-presets"], app: app)
    let preset = app.buttons["native-cron-preset-" + id]
    XCTAssertTrue(preset.waitForExistence(timeout: 5))
    preset.tap()
  }

  /// 模式通过可滚动原生选择页操作，未实现字段不借测试参数直接赋值。
  private func chooseCronMode(_ title: String, app: XCUIApplication) {
    tap(app.descendants(matching: .any)["native-cron-mode"].firstMatch, app: app)
    XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5))
    tap(app.buttons[title], app: app)
  }

  /// 标准 Stepper 的右侧增量按钮连续操作，验证绑定读取当前草稿而非渲染快照。
  private func incrementCronStep(_ app: XCUIApplication) {
    let stepper = app.steppers["native-cron-step-interval"]
    reveal(stepper, app: app)
    XCTAssertEqual(stepper.buttons.count, 2)
    stepper.buttons.element(boundBy: 1).tap()
  }

  /// 回执之外独立读取服务端完整模型，验证未来字段/类型与新绑定都在实际载荷中。
  private func cronModel(_ state: [String: Any], plugin: String) throws -> [String: Any] {
    try XCTUnwrap((state["models"] as? [String: [String: Any]])?[plugin])
  }

  /// 真实来源对象预设、取消、重读及自定义字符串都通过原生编辑器操作，不自动发 PUT。
  func testPluginComboboxPresetObjectCustomAndCancel() async throws {
    let app = try await pluginAccount()
    let plugin = "CertManagerCombobox_copy"
    openPlugin(plugin, initialControl: "native-plugin-field-dns_provider", app: app)
    openCombobox("dns_provider", app: app)
    capture("cinematic-combobox-source-object")
    tap(app.buttons["native-combobox-option-2"], app: app)
    tap(app.buttons["native-combobox-cancel"], app: app)
    XCTAssertTrue(app.buttons["native-plugin-field-dns_provider"].label.contains("历史 DNS 预设"))
    var state = try await pluginState()
    XCTAssertTrue((state["receipts"] as? [[String: Any]])?.isEmpty == true)
    openCombobox("dns_provider", app: app)
    tap(app.buttons["native-combobox-option-2"], app: app)
    tap(app.buttons["native-combobox-apply"], app: app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    var model = try cronModel(state, plugin: plugin)
    let provider = try XCTUnwrap(model["dns_provider"] as? [String: Any])
    XCTAssertEqual(provider["title"] as? String, "Cloudflare")
    XCTAssertEqual(provider["value"] as? String, "dns_cf")
    XCTAssertEqual(provider.count, 2)
    app.navigationBars.buttons.element(boundBy: 0).tap()
    tap(app.buttons["native-plugin-" + plugin], app: app)
    XCTAssertTrue(app.buttons["native-plugin-field-dns_provider"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["native-plugin-field-dns_provider"].label.contains("Cloudflare"))
    openCombobox("dns_provider", app: app)
    let input = app.textFields["native-combobox-input"]
    tap(input, app: app)
    input.typeText(" dns_custom ")
    capture("cinematic-combobox-custom-input")
    // 不先按加号，应用必须接收尚在输入框的文字，且保留空格。
    tap(app.buttons["native-combobox-apply"], app: app)
    state = try await pluginState()
    XCTAssertEqual((state["receipts"] as? [[String: Any]])?.count, 1)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    model = try cronModel(state, plugin: plugin)
    XCTAssertEqual(model["dns_provider"] as? String, " dns_custom ")
    XCTAssertEqual((model["future"] as? [String: Any])?["integer"] as? Int64, 9_007_199_254_740_993)
    XCTAssertEqual((state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/" + plugin], 2)
    XCTAssertEqual((state["counts"] as? [String: Int])?["GET a/api/v1/plugin/form/" + plugin], 2)
    XCTAssertTrue((state["unexpected"] as? [String: Int])?.isEmpty == true)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 无预设多选保留历史对象；失败不自动重试，明确重试、删除和清空才改变完整配置。
  func testPluginComboboxMultipleValuesAndFailedSaveRetainDraft() async throws {
    let app = try await pluginAccount()
    let plugin = "LibraryCombobox_copy"
    openPlugin(plugin, initialControl: "native-plugin-field-libraries", app: app)
    openCombobox("libraries", app: app)
    addComboboxInput("Films", app: app)
    let input = app.textFields["native-combobox-input"]
    tap(input, app: app)
    input.typeText("TV")
    tap(app.buttons["native-combobox-apply"], app: app)
    try await configurePlugins(mode: "fail_save_once")
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-error"], app: app)
    var state = try await pluginState()
    XCTAssertEqual((state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/" + plugin], 1)
    XCTAssertTrue((state["receipts"] as? [[String: Any]])?.isEmpty == true)
    openCombobox("libraries", app: app)
    XCTAssertTrue(app.staticTexts["native-combobox-current-2"].label.contains("Films"))
    XCTAssertTrue(app.staticTexts["native-combobox-current-3"].label.contains("TV"))
    tap(app.buttons["native-combobox-remove-0"], app: app)
    addComboboxInput("Anime", app: app)
    capture("cinematic-combobox-multiple-values")
    tap(app.buttons["native-combobox-apply"], app: app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    let model = try cronModel(state, plugin: plugin)
    let values = try XCTUnwrap(model["libraries"] as? [Any])
    XCTAssertEqual(values.count, 4)
    XCTAssertEqual((values.first as? [String: Any])?["future"] as? Int64, 9_007_199_254_740_993)
    XCTAssertEqual(Array(values.dropFirst()) as? [String], ["Films", "TV", "Anime"])
    XCTAssertEqual((model["future"] as? [String: Any])?["integer"] as? Int64, 9_007_199_254_740_993)
    openCombobox("libraries", app: app)
    tap(app.buttons["native-combobox-clear"], app: app)
    tap(app.buttons["native-combobox-cancel"], app: app)
    openCombobox("libraries", app: app)
    XCTAssertTrue(app.staticTexts["native-combobox-current-3"].exists)
    tap(app.buttons["native-combobox-clear"], app: app)
    tap(app.buttons["native-combobox-apply"], app: app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    XCTAssertEqual((try cronModel(state, plugin: plugin))["libraries"] as? [String], [])
    XCTAssertEqual((state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/" + plugin], 3)
    XCTAssertEqual((state["receipts"] as? [[String: Any]])?.count, 2)
    XCTAssertTrue((state["unexpected"] as? [String: Int])?.isEmpty == true)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 原样应用不新增缺失键或改写 null，returnObject=false 的大整数和字符串保持类型。
  func testPluginComboboxScalarNullAndMissingTypes() async throws {
    let app = try await pluginAccount()
    let plugin = "ComboboxModesFixture"
    openPlugin(plugin, initialControl: "native-plugin-field-choice", app: app)
    for key in ["empty", "missing"] {
      openCombobox(key, app: app)
      tap(app.buttons["native-combobox-apply"], app: app)
    }
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    var state = try await pluginState()
    var model = try cronModel(state, plugin: plugin)
    XCTAssertTrue(model["empty"] is NSNull)
    XCTAssertNil(model["missing"])
    for (index, expected) in [(2, "9007199254740993"), (1, "1")] {
      openCombobox("choice", app: app)
      tap(app.buttons["native-combobox-option-\(index)"], app: app)
      tap(app.buttons["native-combobox-apply"], app: app)
      tap(app.buttons["native-plugin-form-save"], app: app)
      reveal(app.staticTexts["native-plugin-form-saved"], app: app)
      state = try await pluginState()
      model = try cronModel(state, plugin: plugin)
      if index == 2 {
        XCTAssertEqual(model["choice"] as? Int64, 9_007_199_254_740_993)
        XCTAssertFalse(model["choice"] is String)
      } else {
        XCTAssertEqual(model["choice"] as? String, expected)
      }
      XCTAssertTrue(model["empty"] is NSNull)
      XCTAssertNil(model["missing"])
    }
    openCombobox("choice", app: app)
    tap(app.buttons["native-combobox-clear"], app: app)
    tap(app.buttons["native-combobox-apply"], app: app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    XCTAssertTrue((try cronModel(state, plugin: plugin))["choice"] is NSNull)
    XCTAssertEqual((state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/" + plugin], 4)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 最大字号与横屏下候选列表、键盘和应用动作都必须可达，继续使用统一 Cinematic 表面。
  func testPluginComboboxLargestTypeRemainsReachable() async throws {
    let app = try await pluginAccount(extra: [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ])
    defer {
      app.terminate()
      XCUIDevice.shared.orientation = .portrait
    }
    XCUIDevice.shared.orientation = .landscapeLeft
    openPlugin(
      "CertManagerCombobox_copy", initialControl: "native-plugin-field-dns_provider", app: app)
    openCombobox("dns_provider", app: app)
    tap(app.buttons["native-combobox-option-13"], app: app)
    capture("cinematic-combobox-largest-landscape")
    let input = app.textFields["native-combobox-input"]
    tap(input, app: app)
    input.typeText("dns_custom")
    tap(app.buttons["native-combobox-apply"], app: app)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    let state = try await pluginState()
    XCTAssertEqual(
      (try cronModel(state, plugin: "CertManagerCombobox_copy"))["dns_provider"] as? String,
      "dns_custom")
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 原生弹层从所属字段打开，并等待可输入的实际控件而非依赖固定延迟。
  private func openCombobox(_ key: String, app: XCUIApplication) {
    tap(app.buttons["native-plugin-field-" + key], app: app)
    XCTAssertTrue(app.textFields["native-combobox-input"].waitForExistence(timeout: 5))
  }

  /// 加号与应用中的待输入分别验证，全部字符经真实系统输入控件产生。
  private func addComboboxInput(_ text: String, app: XCUIApplication) {
    let input = app.textFields["native-combobox-input"]
    tap(input, app: app)
    input.typeText(text)
    tap(app.buttons["native-combobox-add"], app: app)
  }

  /// 完整官方表单经真实原生入口修改/保存/重读，未知字段和大整数原样保留。
  func testPluginSourceFormSavesCompletePhysicalConfiguration() async throws {
    let app = try await pluginAccount()
    openPlugin("MediaDirWatcher_copy", app: app)
    capture("cinematic-plugin-form-source-top")
    toggle("native-plugin-field-enabled", to: true, app: app)
    tap(app.buttons["native-plugin-field-media_type"], app: app)
    XCTAssertTrue(app.buttons["native-plugin-option-1"].waitForExistence(timeout: 5))
    capture("cinematic-plugin-form-single-selection")
    tap(app.buttons["native-plugin-option-1"], app: app)
    replacePluginInput("scan_interval", with: "7", app: app)
    let paths = app.textViews["native-plugin-field-monitor_paths"]
    tap(paths, app: app)
    paths.typeText("/media/Films\n/media/TV")
    dismissKeyboard(app)
    capture("cinematic-plugin-form-source-fields")
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    var state = try await pluginState()
    let receipts = try XCTUnwrap(state["receipts"] as? [[String: Any]])
    XCTAssertEqual(receipts.count, 1)
    XCTAssertEqual(receipts[0]["plugin"] as? String, "MediaDirWatcher_copy")
    let model = try XCTUnwrap(receipts[0]["model"] as? [String: Any])
    XCTAssertEqual(model.count, 10)
    XCTAssertEqual(model["enabled"] as? Bool, true)
    XCTAssertEqual(model["media_type"] as? String, "电影")
    XCTAssertEqual(model["scan_interval"] as? String, "7")
    XCTAssertEqual(model["monitor_paths"] as? String, "/media/Films\n/media/TV")
    XCTAssertEqual(model["notify"] as? Bool, true)
    XCTAssertEqual((model["future"] as? [String: Any])?["integer"] as? Int64, 9_007_199_254_740_993)
    app.navigationBars.buttons.element(boundBy: 0).tap()
    tap(app.buttons["native-plugin-MediaDirWatcher_copy"], app: app)
    reveal(app.textFields["native-plugin-field-scan_interval"], app: app)
    XCTAssertEqual(app.textFields["native-plugin-field-scan_interval"].value as? String, "7")
    state = try await pluginState()
    let counts = try XCTUnwrap(state["counts"] as? [String: Int])
    XCTAssertEqual(counts["PUT a/api/v1/plugin/MediaDirWatcher_copy"], 1)
    XCTAssertEqual(counts["GET a/api/v1/plugin/form/MediaDirWatcher_copy"], 2)
    XCTAssertNil(counts["PUT a/api/v1/plugin/MediaDirWatcher"])
    XCTAssertTrue((state["unexpected"] as? [String: Int])?.isEmpty == true)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 失败保留输入且没有自动重试；第二次明确保存才允许产生第二次 PUT。
  func testPluginFailedSaveRetainsDraftAndNeedsExplicitRetry() async throws {
    let app = try await pluginAccount()
    openPlugin("MediaDirWatcher_copy", app: app)
    replacePluginInput("notify_user", with: "42", app: app)
    try await configurePlugins(mode: "fail_save_once")
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-error"], app: app)
    capture("cinematic-plugin-form-save-failure")
    var state = try await pluginState()
    XCTAssertEqual(
      (state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/MediaDirWatcher_copy"], 1)
    XCTAssertTrue((state["receipts"] as? [[String: Any]])?.isEmpty == true)
    XCUIDevice.shared.press(.home)
    app.activate()
    reveal(app.textFields["native-plugin-field-notify_user"], app: app)
    XCTAssertEqual(app.textFields["native-plugin-field-notify_user"].value as? String, "42")
    state = try await pluginState()
    XCTAssertEqual(
      (state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/MediaDirWatcher_copy"], 1)
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    state = try await pluginState()
    XCTAssertEqual(
      (state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/MediaDirWatcher_copy"], 2)
    XCTAssertEqual((state["receipts"] as? [[String: Any]])?.count, 1)
    app.terminate()
  }

  /// 隐藏的未知组件仍禁用保存，放弃修改须经明确操作，不发送缩减配置。
  func testPluginUnsupportedHiddenComponentCannotSave() async throws {
    let app = try await pluginAccount()
    openPlugin("UnsupportedFixture", app: app)
    reveal(app.staticTexts["native-plugin-form-blocked"], app: app)
    XCTAssertFalse(app.buttons["native-plugin-form-save"].isEnabled)
    capture("cinematic-plugin-form-unsupported")
    toggle("native-plugin-field-enabled", to: true, app: app)
    XCTAssertFalse(app.buttons["native-plugin-form-save"].isEnabled)
    tap(app.buttons["native-plugin-form-back"], app: app)
    XCTAssertTrue(app.buttons["放弃修改"].waitForExistence(timeout: 5))
    app.buttons["取消"].tap()
    XCTAssertTrue(app.buttons["native-plugin-form-save"].exists)
    tap(app.buttons["native-plugin-form-back"], app: app)
    app.buttons["放弃修改"].tap()
    XCTAssertTrue(app.buttons["native-plugin-UnsupportedFixture"].waitForExistence(timeout: 5))
    let state = try await pluginState()
    XCTAssertNil((state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/UnsupportedFixture"])
    XCTAssertTrue((state["receipts"] as? [[String: Any]])?.isEmpty == true)
    app.terminate()
  }

  /// 条件、多选值类型、未知旧选项、密码遮盖和数值校验在真实 UI 同时生效。
  func testPluginConditionalMultiSelectAndNumericValidation() async throws {
    let app = try await pluginAccount()
    openPlugin("NativeControlsFixture", app: app)
    XCTAssertFalse(app.textFields["native-plugin-field-path"].exists)
    tap(app.buttons["native-plugin-field-sources"], app: app)
    tap(app.buttons["native-plugin-option-1"], app: app)
    tap(app.buttons["native-plugin-option-2"], app: app)
    tap(app.buttons["native-plugin-option-0"], app: app)
    capture("cinematic-plugin-form-multiple-selection")
    tap(app.buttons["native-plugin-selection-done"], app: app)
    toggle("native-plugin-field-enabled", to: true, app: app)
    reveal(app.textFields["native-plugin-field-path"], app: app)
    XCTAssertEqual(app.textFields["native-plugin-field-path"].value as? String, "/media/preserved")
    reveal(app.secureTextFields["native-plugin-field-secret"], app: app)
    XCTAssertFalse(app.textFields["native-plugin-field-secret"].exists)
    tap(app.buttons["显示密码"], app: app)
    XCTAssertTrue(app.textFields["native-plugin-field-secret"].exists)
    XCUIDevice.shared.press(.home)
    app.activate()
    reveal(app.secureTextFields["native-plugin-field-secret"], app: app)
    XCTAssertFalse(app.textFields["native-plugin-field-secret"].exists)
    replacePluginInput("amount", with: "0", app: app)
    XCTAssertFalse(app.buttons["native-plugin-form-save"].isEnabled)
    replacePluginInput("amount", with: "7", app: app)
    XCTAssertTrue(app.buttons["native-plugin-form-save"].isEnabled)
    capture("cinematic-plugin-form-conditional-controls")
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    let state = try await pluginState()
    let models = try XCTUnwrap(state["models"] as? [String: [String: Any]])
    let model = try XCTUnwrap(models["NativeControlsFixture"])
    XCTAssertEqual(model["sources"] as? NSArray, ["old", "1", 2] as NSArray)
    XCTAssertEqual(model["amount"] as? String, "7")
    XCTAssertEqual(model["path"] as? String, "/media/preserved")
    XCTAssertEqual(model["secret"] as? String, "fixture-only-private")
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 配置提交收到 401 后整个旧导航退出，旧草稿不能留在下一登录代次中。
  func testPluginExpiredSessionClosesOldNavigation() async throws {
    let app = try await pluginAccount()
    openPlugin("MediaDirWatcher_copy", app: app)
    toggle("native-plugin-field-enabled", to: true, app: app)
    try await configure("a", mode: "expired")
    tap(app.buttons["native-plugin-form-save"], app: app)
    XCTAssertTrue(app.textFields["native-v2-username"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["native-plugin-form-save"].exists)
    XCTAssertFalse(app.switches["native-plugin-field-enabled"].exists)
    let state = try await pluginState()
    XCTAssertEqual(
      (state["counts"] as? [String: Int])?["PUT a/api/v1/plugin/MediaDirWatcher_copy"], 1)
    XCTAssertTrue((state["receipts"] as? [[String: Any]])?.isEmpty == true)
    app.terminate()
  }

  /// 普通账号保持既有权限，没有配置入口或后台插件请求。
  func testPluginConfigurationRequiresAdministrator() async throws {
    let app = try await pluginAccount("b")
    tap(tabButton("更多", app: app), app: app)
    XCTAssertTrue(app.scrollViews["native-more-scroll"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["native-overflow-plugin-market"].exists)
    let state = try await pluginState()
    XCTAssertTrue((state["counts"] as? [String: Int])?.isEmpty == true)
    app.terminate()
  }

  /// 最大辅助字号/横屏仍可选择、输入和保存，透明度/动态辅助设置由设备真实状态提供。
  func testPluginLandscapeLargestTypeRemainsUsable() async throws {
    let app = try await pluginAccount(extra: [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
      "-AppleInterfaceStyle", "Light",
    ])
    openPlugin("MediaDirWatcher_copy", app: app)
    XCUIDevice.shared.orientation = .landscapeLeft
    tap(app.buttons["native-plugin-field-media_type"], app: app)
    capture("cinematic-plugin-form-landscape-largest-selection")
    tap(app.buttons["native-plugin-option-2"], app: app)
    replacePluginInput("scan_interval", with: "8", app: app)
    capture("cinematic-plugin-form-landscape-largest")
    tap(app.buttons["native-plugin-form-save"], app: app)
    reveal(app.staticTexts["native-plugin-form-saved"], app: app)
    let state = try await pluginState()
    XCTAssertEqual((state["receipts"] as? [[String: Any]])?.count, 1)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
    XCUIDevice.shared.orientation = .portrait
  }

  /// 每个插件用例从真实原生登录开始，不能借 launch 参数注入已认证账号。
  private func pluginAccount(_ name: String = "a", extra: [String] = []) async throws
    -> XCUIApplication
  {
    guard ProcessInfo.processInfo.environment["MOVIEPILOT_NATIVE_V2_E2E"] == "1" else {
      throw XCTSkip("需要显式启动原生插件 API-only 本机夹具。")
    }
    try await configure(name, mode: "ready", reset: true)
    try await configurePlugins(reset: true)
    let app = try cleanPicker(extra: extra)
    connect(name, app: app)
    enterCredentials(name, app: app)
    tap(app.buttons["native-v2-login"], app: app)
    assertAccount(name, app: app)
    return app
  }

  /// 清单和配置加载都经真实按钮；等待各表单确实提供的首控件，而非假定所有插件都有开关。
  private func openPlugin(
    _ id: String, initialControl: String = "native-plugin-field-enabled", app: XCUIApplication
  ) {
    openOverflowItem("native-overflow-plugin-market", app: app)
    let row = app.descendants(matching: .any)["native-installed-card-" + id].firstMatch
    reveal(row, app: app)
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    capture("cinematic-plugin-installed-list")
    tap(row, app: app)
    XCTAssertTrue(app.buttons["native-plugin-form-save"].waitForExistence(timeout: 10))
    reveal(app.descendants(matching: .any)[initialControl].firstMatch, app: app)
  }

  /// 输入由真实键盘产生；单字符数字测试不依赖粘贴或直接改草稿。
  private func replacePluginInput(_ key: String, with text: String, app: XCUIApplication) {
    let field = app.textFields["native-plugin-field-" + key]
    tap(field, app: app)
    let count = (field.value as? String)?.count ?? 0
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + text)
    dismissKeyboard(app)
  }

  /// 控制端点仅改变回环合成插件的故障模式，不接触用户后端。
  private func configurePlugins(mode: String = "ready", reset: Bool = false) async throws {
    var request = URLRequest(url: URL(string: base + "__plugins/config")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: ["mode": mode, "reset": reset])
    let (_, response) = try await URLSession.shared.data(for: request)
    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
  }

  /// 独立读取服务端实际 PUT 记录，UI 成功提示本身不能作为完整配置证明。
  private func pluginState() async throws -> [String: Any] {
    let (data, response) = try await URLSession.shared.data(
      from: URL(string: base + "__plugins/state")!)
    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  /// 浅色系统偏好下仍为 单一深色渐变玻璃风格，玻璃表单中的秘密可检查且暂离后恢复遮盖。
  func testCinematicFormControlsAndSecretConcealment() async throws {
    try await configure("new", mode: "new", reset: true)
    let app = try cleanPicker(extra: ["-AppleInterfaceStyle", "Light"])
    capture("cinematic-entry-connection-system-light")
    connect("new", app: app)
    let key = app.secureTextFields["native-v2-api-key"]
    reveal(key, app: app)
    capture("cinematic-entry-initialization-system-light")
    for identifier in [
      "native-v2-show-api-key", "native-v2-copy-api-key", "native-v2-show-password",
    ] {
      let button = app.buttons[identifier]
      reveal(button, app: app)
      // 像素到逻辑点的换算可能产生 43.99999999999994，仅容许浮点舍入误差。
      XCTAssertGreaterThanOrEqual(button.frame.width, 44 - 0.01)
      XCTAssertGreaterThanOrEqual(button.frame.height, 44 - 0.01)
    }
    tap(app.buttons["native-v2-show-api-key"], app: app)
    XCTAssertTrue(app.textFields["native-v2-api-key"].exists)
    tap(app.buttons["native-v2-show-password"], app: app)
    XCTAssertTrue(app.textFields["native-v2-password"].exists)
    XCUIDevice.shared.press(.home)
    let background = XCTNSPredicateExpectation(
      predicate: NSPredicate(
        format: "state == %d OR state == %d",
        XCUIApplication.State.runningBackground.rawValue,
        XCUIApplication.State.runningBackgroundSuspended.rawValue), object: app)
    XCTAssertEqual(XCTWaiter.wait(for: [background], timeout: 5), .completed)
    app.activate()
    XCTAssertTrue(app.secureTextFields["native-v2-password"].waitForExistence(timeout: 5))
    XCTAssertTrue(key.exists)
    XCTAssertFalse(app.textFields["native-v2-api-key"].exists)
    XCTAssertFalse(app.textFields["native-v2-password"].exists)
    XCTAssertEqual(key.value as? String, "API Key")
    tap(app.buttons["native-v2-regenerate-api-key"], app: app)
    XCTAssertNotEqual(key.value as? String, "API Key")
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 真实登录页按可用入口数量均分次行按钮，不通过网页或伪造系统认证结果验收。
  func testNativePasskeySecondaryLoginButtonsAdaptWidth() async throws {
    for (profile, enabled) in [("a", true), ("b", false)] {
      try await configure(profile, mode: enabled ? "native-passkey" : "ready", reset: true)
      let app = try cleanPicker()
      connect(profile, app: app, checkGatewayEntry: enabled)
      let primary = app.buttons["native-v2-login"]
      let cloudflare = app.buttons["native-v2-cf-access-auth"]
      reveal(cloudflare, app: app)
      XCTAssertTrue(primary.exists && cloudflare.waitForExistence(timeout: 10))
      capture(enabled ? "native-passkey-login-two-buttons" : "native-passkey-login-one-button")
      let passkey = app.buttons["native-passkey-login"]
      if enabled {
        XCTAssertTrue(passkey.waitForExistence(timeout: 10))
        XCTAssertEqual(passkey.frame.midY, cloudflare.frame.midY, accuracy: 1)
        XCTAssertEqual(passkey.frame.width, cloudflare.frame.width, accuracy: 1)
        XCTAssertGreaterThan(passkey.frame.minY, primary.frame.maxY)
        XCTAssertLessThan(passkey.frame.maxX, cloudflare.frame.minX)
      } else {
        XCTAssertFalse(passkey.exists)
        XCTAssertEqual(cloudflare.frame.width, primary.frame.width, accuracy: 1)
        XCTAssertGreaterThanOrEqual(cloudflare.frame.minY + 0.5, primary.frame.maxY)
      }
      XCTAssertLessThan(cloudflare.frame.height, primary.frame.height - 4)
      XCTAssertGreaterThanOrEqual(cloudflare.frame.height, 44)
      XCTAssertEqual(cloudflare.label, "Cloudflare")
      XCTAssertEqual(app.webViews.count, 0)
      app.terminate()
    }
  }

  /// 两个部署子路径的身份、可选密码和令牌跨切换/重启隔离，过期不能自动重发密码。
  func testSeparateInstancesRestorationAndExplicitPasswordMemory() async throws {
    try await configure("a", mode: "ready", reset: true)
    try await configure("b", mode: "ready", reset: true)
    let app = try cleanPicker()
    capture("native-v2-01-connection")
    connect("a", app: app)
    capture("native-v2-02-login")
    enterCredentials("a", app: app)
    toggle("native-v2-remember-password", to: true, app: app)
    tap(app.buttons["native-v2-login"], app: app)
    assertAccount("a", app: app)
    capture("native-v2-03-account")
    openSettingsHub(app: app)
    tap(app.buttons["native-v2-switch"], app: app)
    XCTAssertTrue(app.textFields["native-v2-address"].waitForExistence(timeout: 10))
    capture("native-v2-01b-connection-saved")
    connect("b", app: app)
    XCTAssertEqual(app.textFields["native-v2-username"].value as? String, "用户名")
    XCTAssertEqual(app.switches["native-v2-remember-password"].value as? String, "0")
    enterCredentials("b", app: app)
    tap(app.buttons["native-v2-login"], app: app)
    assertAccount("b", app: app)
    openSettingsHub(app: app)
    tap(app.buttons["native-v2-switch"], app: app)
    select("a", app: app)
    assertAccount("a", app: app)
    app.terminate()
    app.launchArguments = arguments
    app.launch()
    assertAccount("a", app: app)
    var counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/login/access-token"], 1)
    XCTAssertEqual(counts["b"]?["POST api/v1/login/access-token"], 1)
    try await configure("a", mode: "expired", reset: true)
    tap(app.buttons["native-v2-refresh"], app: app)
    XCTAssertTrue(app.textFields["native-v2-username"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.textFields["native-v2-username"].value as? String, "native-a")
    XCTAssertEqual(app.switches["native-v2-remember-password"].value as? String, "1")
    counts = try await stats()
    XCTAssertNil(counts["a"]?["POST api/v1/login/access-token"])
    try await configure("a", mode: "ready")
    tap(app.buttons["native-v2-login"], app: app)
    assertAccount("a", app: app)
    openSettingsHub(app: app)
    tap(app.buttons["native-v2-logout"], app: app)
    if app.alerts["退出登录"].buttons["退出登录"].waitForExistence(timeout: 3) {
      app.alerts["退出登录"].buttons["退出登录"].tap()
    }
    XCTAssertTrue(app.textFields["native-v2-username"].waitForExistence(timeout: 10))
    toggle("native-v2-remember-password", to: false, app: app)
    tap(app.buttons["native-v2-change-server"], app: app)
    select("a", app: app)
    XCTAssertEqual(app.textFields["native-v2-username"].value as? String, "用户名")
    XCTAssertEqual(app.secureTextFields["native-v2-password"].value as? String, "密码")
    XCTAssertEqual(app.webViews.count, 0)
    counts = try await stats()
    XCTAssertTrue(counts["unexpected", default: [:]].isEmpty)
    app.terminate()
  }

  /// OTP 挑战保留显式提交语义，不保持登录时重启必须重新输入且不能偷偷恢复。
  func testOTPAndSessionNotRemembered() async throws {
    try await configure("a", mode: "otp", reset: true)
    let app = try cleanPicker()
    connect("a", app: app)
    enterCredentials("a", app: app)
    toggle("native-v2-remember-session", to: false, app: app)
    tap(app.buttons["native-v2-login"], app: app)
    let code = app.textFields["native-v2-otp"]
    XCTAssertTrue(code.waitForExistence(timeout: 10))
    capture("native-v2-04-otp")
    code.tap()
    code.typeText("012345")
    dismissKeyboard(app)
    tap(app.buttons["native-v2-login"], app: app)
    assertAccount("a", app: app)
    app.terminate()
    app.launchArguments = arguments
    app.launch()
    XCTAssertTrue(app.textFields["native-v2-username"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.textFields["native-v2-username"].value as? String, "用户名")
    XCTAssertFalse(app.textFields["native-v2-otp"].exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/login/access-token"], 2)
    XCTAssertNil(counts["a"]?["GET api/v1/user/current"])
    XCTAssertTrue(counts["unexpected", default: [:]].isEmpty)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 刷新期间后台只取消该请求；未保持登录的活跃身份不能因暂离而被误注销。
  func testActiveMemorySessionSurvivesBackgroundDuringRefresh() async throws {
    try await configure("a", mode: "ready", reset: true)
    let app = try cleanPicker()
    connect("a", app: app)
    enterCredentials("a", app: app)
    toggle("native-v2-remember-session", to: false, app: app)
    tap(app.buttons["native-v2-login"], app: app)
    assertAccount("a", app: app)
    try await configure("a", mode: "slow")
    tap(app.buttons["native-v2-refresh"], app: app)
    let pending = app.descendants(matching: .any)["native-v2-progress"].firstMatch
    XCTAssertTrue(pending.exists)
    XCUIDevice.shared.press(.home)
    let background = XCTNSPredicateExpectation(
      predicate: NSPredicate(
        format: "state == %d OR state == %d",
        XCUIApplication.State.runningBackground.rawValue,
        XCUIApplication.State.runningBackgroundSuspended.rawValue), object: app)
    XCTAssertEqual(XCTWaiter.wait(for: [background], timeout: 5), .completed)
    try await configure("a", mode: "ready")
    app.activate()
    assertAccount("a", app: app)
    XCTAssertFalse(app.descendants(matching: .any)["native-v2-progress"].firstMatch.exists)
    let counts = try await stats()
    XCTAssertEqual(counts["a"]?["POST api/v1/login/access-token"], 1)
    capture("native-v2-08-background-memory-session")
    app.terminate()
  }

  /// 固定用户名和 API Key 经原生表单提交，创建后只返回登录，不自动登录或重发。
  func testInitializationRequiresSeparateLogin() async throws {
    try await configure("new", mode: "new", reset: true)
    let app = try cleanPicker()
    connect("new", app: app)
    let username = app.textFields["native-v2-username"]
    XCTAssertEqual(username.value as? String, "native-new")
    XCTAssertFalse(username.isEnabled)
    capture("native-v2-05-initialization")
    tap(app.buttons["native-v2-show-password"], app: app)
    let visiblePassword = app.textFields["native-v2-password"]
    visiblePassword.tap()
    visiblePassword.typeText("fixture-new123\n")
    let confirmation = app.textFields["native-v2-confirmation"]
    confirmation.typeText("fixture-new123\n")
    dismissKeyboard(app)
    tap(app.buttons["native-v2-show-password"], app: app)
    capture("native-v2-initialization-filled")
    XCTAssertTrue(app.buttons["native-v2-initialize"].isEnabled)
    tap(app.buttons["native-v2-initialize"], app: app)
    capture("native-v2-initialization-submitted")
    XCTAssertTrue(app.buttons["native-v2-login"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.secureTextFields["native-v2-password"].value as? String, "密码")
    var counts = try await stats()
    XCTAssertEqual(counts["new"]?["POST api/v1/login/initialization"], 1)
    XCTAssertNil(counts["new"]?["POST api/v1/login/access-token"])
    let password = app.secureTextFields["native-v2-password"]
    password.tap()
    password.typeText("fixture-new123")
    dismissKeyboard(app)
    tap(app.buttons["native-v2-login"], app: app)
    assertAccount("new", app: app)
    counts = try await stats()
    XCTAssertEqual(counts["new"]?["POST api/v1/login/access-token"], 1)
    XCTAssertTrue(counts["unexpected", default: [:]].isEmpty)
    app.terminate()
  }

  /// 大字错误页仍可重试/换地址，迟到的旧服务探测不能接管已选择的新服务。
  func testUnavailableRetryCancellationAndLargeText() async throws {
    try await configure("a", mode: "unavailable", reset: true)
    try await configure("slow", mode: "slow", reset: true)
    try await configure("b", mode: "ready", reset: true)
    let app = try cleanPicker(extra: [
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ])
    connect("a", app: app)
    let retry = app.buttons["native-v2-retry"]
    reveal(retry, app: app)
    capture("native-v2-06-large-text-error")
    try await configure("a", mode: "ready")
    tap(retry, app: app)
    reveal(app.textFields["native-v2-username"], app: app)
    let recovered = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"), object: retry)
    XCTAssertEqual(XCTWaiter.wait(for: [recovered], timeout: 10), .completed)
    tap(app.buttons["native-v2-change-server"], app: app)
    connect("slow", app: app, wait: false)
    tap(app.buttons["native-v2-change-server"], app: app)
    connect("b", app: app)
    XCUIDevice.shared.orientation = .landscapeLeft
    enterCredentials("b", app: app)
    capture("native-v2-landscape-before-login")
    tap(app.buttons["native-v2-login"], app: app)
    assertAccount("b", app: app)
    capture("native-v2-07-landscape-large-text")
    let counts = try await stats()
    XCTAssertNil(counts["slow"]?["POST api/v1/login/access-token"])
    XCTAssertEqual(counts["b"]?["POST api/v1/login/access-token"], 1)
    XCTAssertTrue(counts["unexpected", default: [:]].isEmpty)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
    XCUIDevice.shared.orientation = .portrait
  }

  /// 本地索引命中整页的最后一项时，应从它开始展示，已加载的其他字母和最后一项也能定位。
  func testLocalLibraryIndexStartsAtFirstMatch() async throws {
    let app = try await signInToNativeBusiness(
      mode: "mediaserver-local-index",
      extra: ["-nativeV2.showFloatingAssistant", "YES", "-nativeV2.mascot.x", "0.98"])
    defer { app.terminate() }
    tap(tabButton("发现", app: app), app: app)
    let library = app.descendants(matching: .any)[
      "native-discover-provider-library|16:MoviePilot Local|lib-tv"
    ].firstMatch
    tap(library, app: app)
    let sort = app.buttons["native-mediaserver-filter-sort"].firstMatch
    let mascot = app.buttons["native-agent-floating-mascot"]
    XCTAssertTrue(mascot.waitForExistence(timeout: 10))
    tap(sort, app: app)
    app.buttons["名称排序"].firstMatch.tap()
    let cards = app.descendants(matching: .any)
    let first = cards["native-mediaserver-item-tv-0"].firstMatch
    XCTAssertTrue(first.waitForExistence(timeout: 10))
    let left = first.frame.minX
    for (letter, offset) in [("M", 239), ("X", 249), ("Z", 279), ("A", 0)] {
      let button = app.buttons["native-mediaserver-index-\(letter)"].firstMatch
      XCTAssertTrue(button.waitForExistence(timeout: 10))
      XCTAssertFalse(mascot.exists && mascot.isHittable)
      button.tap()
      let target = cards["native-mediaserver-item-tv-\(offset)"].firstMatch
      XCTAssertTrue(target.waitForExistence(timeout: 10))
      capture("native-local-library-index-\(letter)")
      XCTAssertTrue(target.isHittable)
      XCTAssertEqual(target.frame.minX, left, accuracy: 2)
      XCTAssertFalse(app.buttons["加载上一页"].exists)
      XCTAssertFalse(app.buttons["加载下一页"].exists)
      if offset > 0 {
        XCTAssertFalse(cards["native-mediaserver-item-tv-\(offset - 1)"].firstMatch.exists)
      }
      if letter == "X" {
        // 从 M 跳到缓存中的 X 后，滑到原窗口末尾应自动追加第 259 项及后续海报。
        let scroll = app.scrollViews["native-mediaserver-library-scroll"].firstMatch
        scroll.swipeUp(velocity: .slow)
        XCTAssertTrue(
          cards["native-mediaserver-item-tv-259"].firstMatch.waitForExistence(timeout: 8))
      }
    }
    tap(sort, app: app)
    app.buttons["最近添加"].firstMatch.tap()
    XCTAssertTrue(mascot.waitForExistence(timeout: 8))
    // 贴边休眠时形象中心已在屏幕外，点击实际露出的部分验证助手交互恢复。
    let visible = mascot.frame.intersection(app.frame)
    XCTAssertFalse(visible.isEmpty)
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: visible.midX, dy: visible.midY)).tap()
    XCTAssertTrue(app.buttons["native-agent-sheet-close"].waitForExistence(timeout: 8))
  }

  /// 验证合集首屏以外的简繁混合名称索引和分库偏好在重新启动后恢复。
  func testMediaLibraryFullIndexRestoresPreferences() async throws {
    let app = try await signInToNativeBusiness(mode: "mediaserver-index")
    defer { app.terminate() }
    let discover = tabButton("发现", app: app)
    let library = app.descendants(matching: .any)[
      "native-discover-provider-library|8:Jellyfin|lib-tv"
    ]
    .firstMatch
    let sort = app.buttons["native-mediaserver-filter-sort"].firstMatch
    let genre = app.buttons["native-mediaserver-filter-genre"].firstMatch
    let letter = app.buttons["native-mediaserver-index-C"].firstMatch
    let deepItem = app.descendants(matching: .any)["native-mediaserver-item-box-traditional"]
      .firstMatch
    let scroll = app.scrollViews["native-mediaserver-library-scroll"].firstMatch

    tap(discover, app: app)
    tap(library, app: app)
    XCTAssertTrue(scroll.waitForExistence(timeout: 10))
    let libraryWidth = scroll.frame.width
    tap(genre, app: app)
    tap(app.buttons["科幻"].firstMatch, app: app)
    tap(sort, app: app)
    tap(app.buttons["名称排序"].firstMatch, app: app)
    XCTAssertTrue(letter.waitForExistence(timeout: 15))
    XCTAssertEqual(scroll.frame.width, libraryWidth, accuracy: 1)
    XCTAssertLessThan(abs(letter.frame.maxX - scroll.frame.maxX), 6)
    XCTAssertFalse(deepItem.exists)
    let countsBeforeJump = try await stats()["a"]?["GET api/v1/mediaserver/browse"] ?? 0
    letter.tap()
    XCTAssertTrue(deepItem.waitForExistence(timeout: 15))
    XCTAssertTrue(deepItem.isHittable)
    let countsAfterJump = try await stats()["a"]?["GET api/v1/mediaserver/browse"] ?? 0
    XCTAssertLessThanOrEqual(countsAfterJump - countsBeforeJump, 2)
    capture("native-media-library-c-jump")

    app.terminate()
    app.launchArguments = arguments
    app.launch()
    XCTAssertTrue(discover.waitForExistence(timeout: 20))
    tap(discover, app: app)
    tap(library, app: app)
    XCTAssertTrue(letter.waitForExistence(timeout: 15))
    XCTAssertTrue(sort.label.contains("名称排序"), sort.label)
    XCTAssertTrue(genre.label.contains("科幻"), genre.label)
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 父剧集资料卡住时，单季详情仍应展示可浏览的分集。
  func testMediaServerSeasonDoesNotWaitForParentDetail() async throws {
    let app = try await signInToNativeBusiness(mode: "mediaserver")
    defer { app.terminate() }
    let series = app.buttons["native-discover-poster-latest|Emby|series-100"].firstMatch
    reveal(series, app: app)
    tap(series, app: app)
    let season = app.descendants(matching: .any)["native-mediaserver-season-season-1"].firstMatch
    reveal(season, app: app)
    XCTAssertTrue(season.waitForExistence(timeout: 10))
    try await configure("a", mode: "mediaserver-parent-delayed")
    tap(season, app: app)
    let episode = app.descendants(matching: .any)["native-mediaserver-episode-row-ep-101"]
      .firstMatch
    XCTAssertTrue(episode.waitForExistence(timeout: 8))
    let counts = try await stats()["a"] ?? [:]
    XCTAssertEqual(counts["media-parent-waiting"], 1)
    XCTAssertNil(counts["media-parent-timeout"])
    try await configure("a", mode: "mediaserver")
  }

  /// 媒体服务器原生浏览、三层详情（剧/季/集）、播前音轨/字幕选择与最近入库入口端到端验证。
  func testMediaServerBrowseAndThreeLevelDetail() async throws {
    let app = try await signInToNativeBusiness(mode: "mediaserver")
    defer { app.terminate() }

    // 1. 发现页展示「媒体库」与「最新入库」卡片
    let providerCard = app.descendants(matching: .any)["native-discover-provider-library|lib-tv"]
      .firstMatch
    reveal(providerCard, app: app)
    XCTAssertTrue(providerCard.waitForExistence(timeout: 15))
    capture("native-v2-ms-01-discover")

    // 2. 点击媒体库卡片进入原生媒体库浏览页（含筛选与排序栏）
    tap(providerCard, app: app)
    let seriesCard = app.descendants(matching: .any)["native-mediaserver-item-series-100"]
      .firstMatch
    XCTAssertTrue(seriesCard.waitForExistence(timeout: 15))
    XCTAssertTrue(
      app.descendants(matching: .any)["native-mediaserver-filter-sort"].firstMatch.exists)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-mediaserver-filter-played"].firstMatch.exists)
    capture("native-v2-ms-02-library")

    // 3. 点击剧集进入 Series 详情页（播放/订阅/搜索按钮 + 分季列表）
    tap(seriesCard, app: app)
    let detailTitle = app.staticTexts["native-mediaserver-detail-title"].firstMatch
    XCTAssertTrue(detailTitle.waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["native-mediaserver-detail-play"].firstMatch.exists)
    XCTAssertTrue(app.buttons["native-mediaserver-detail-subscribe"].firstMatch.exists)
    capture("native-v2-ms-03-series")

    // 4. 点击第 1 季进入 Season 详情页（完整分集列表）
    let seasonCard = app.descendants(matching: .any)["native-mediaserver-season-season-1"]
      .firstMatch
    reveal(seasonCard, app: app)
    XCTAssertTrue(seasonCard.waitForExistence(timeout: 10))
    tap(seasonCard, app: app)
    let ep1Row = app.descendants(matching: .any)["native-mediaserver-episode-row-ep-101"].firstMatch
    reveal(ep1Row, app: app)
    XCTAssertTrue(ep1Row.waitForExistence(timeout: 15))
    capture("native-v2-ms-04-season")

    // 5. 点击第 1 集进入 Episode 详情页（播前版本/音轨/字幕选择器 + 剧/季面包屑）
    tap(ep1Row, app: app)
    let preplayCard = app.descendants(matching: .any)["native-mediaserver-preplay-selector"]
      .firstMatch
    reveal(preplayCard, app: app)
    XCTAssertTrue(preplayCard.waitForExistence(timeout: 15))
    XCTAssertTrue(
      app.descendants(matching: .any)["native-mediaserver-preplay-audio"].firstMatch.exists)
    XCTAssertTrue(
      app.descendants(matching: .any)["native-mediaserver-preplay-subtitle"].firstMatch.exists)
    capture("native-v2-ms-05-episode-tracks")

    let counts = try await stats()
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/mediaserver/library"] ?? 0, 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/mediaserver/browse"] ?? 0, 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/mediaserver/detail"] ?? 0, 3)
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/mediaserver/seasons"] ?? 0, 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/mediaserver/season-episodes"] ?? 0, 1)
    XCTAssertGreaterThanOrEqual(counts["a"]?["POST api/v1/mediaserver/notexists"] ?? 0, 3)
    XCTAssertTrue(
      counts["unexpected", default: [:]].isEmpty,
      "Unexpected requests: \(counts["unexpected"] ?? [:])")
  }

  /// 原生三语即时切换；P8 默认切换后无须调试参数即可直接进入原生入口，且零 WebView。
  func testStableSceneRoutingAndNativeLanguages() throws {
    let app = try cleanPicker()
    tap(app.buttons["native-v2-language"], app: app)
    app.buttons["English"].tap()
    XCTAssertTrue(app.staticTexts["Connect to server"].waitForExistence(timeout: 5))
    tap(app.buttons["native-v2-language"], app: app)
    app.buttons["繁體中文"].tap()
    XCTAssertTrue(app.staticTexts["連接服務"].waitForExistence(timeout: 5))
    tap(app.buttons["native-v2-language"], app: app)
    app.buttons["简体中文"].tap()
    app.terminate()
    // 默认冷启动（无任何 --native-v2 启动参数）直接进入原生 v2 入口
    app.launchArguments = ["-moviepilot.instance.selected.v1", "", "-AppleLanguages", "(zh-Hans)"]
    app.launch()
    XCTAssertTrue(app.textFields["native-v2-address"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.staticTexts["连接服务"].exists)
    XCTAssertEqual(app.webViews.count, 0)
    app.terminate()
  }

  /// 登录后切换实例语言，发现栏目、分页标题和模块编辑按钮随之更新。
  func testNativeDiscoverUsesLanguageFromSettings() async throws {
    let app = try await signInToNativeBusiness(extra: ["-nativeV2.showFloatingAssistant", "NO"])
    defer { app.terminate() }
    let moreMovies = app.buttons["native-discover-more-热门电影"]
    XCTAssertTrue(moreMovies.waitForExistence(timeout: 15))
    let cases = [
      (
        option: "English", tab: "Discover", more: "See all Popular movies", rail: "Popular movies",
        sheet: "Edit Discover modules", cancel: "Cancel"
      ),
      (
        option: "繁體中文", tab: "發現", more: "查看全部熱門電影", rail: "熱門電影",
        sheet: "編輯發現模組", cancel: "取消"
      ),
      (
        option: "简体中文", tab: "发现", more: "查看全部热门电影", rail: "热门电影",
        sheet: "编辑发现模块", cancel: "取消"
      ),
    ]
    for language in cases {
      openSettingsHub(app: app)
      let languageMenu = app.buttons["native-v2-language"]
      reveal(languageMenu, app: app)
      tap(languageMenu, app: app)
      tap(app.buttons[language.option], app: app)
      let discover = tabButton(language.tab, app: app)
      XCTAssertTrue(discover.waitForExistence(timeout: 10))
      tap(discover, app: app)
      XCTAssertTrue(moreMovies.waitForExistence(timeout: 15))
      XCTAssertEqual(moreMovies.label, language.more)

      if language.option == "English" {
        reveal(moreMovies, app: app)
        tap(moreMovies, app: app)
        let rail = app.navigationBars[language.rail]
        XCTAssertTrue(rail.waitForExistence(timeout: 10))
        tap(rail.buttons.firstMatch, app: app)
      }

      let manageModules = app.buttons["native-discover-manage-modules"]
      reveal(manageModules, app: app)
      tap(manageModules, app: app)
      XCTAssertTrue(app.navigationBars[language.sheet].waitForExistence(timeout: 10))
      let cancel = app.buttons["native-modules-cancel"]
      XCTAssertEqual(cancel.label, language.cancel)
      tap(cancel, app: app)
    }
    XCTAssertEqual(app.webViews.count, 0)
  }

  /// 清理仅限定四个合成地址，专用模拟器也不通过全局重置绕过正常忘记流程。
  private func cleanPicker(extra: [String] = []) throws -> XCUIApplication {
    guard ProcessInfo.processInfo.environment["MOVIEPILOT_NATIVE_V2_E2E"] == "1" else {
      throw XCTSkip("需要显式启动原生 API-only 本机夹具。")
    }
    continueAfterFailure = false
    print(
      "NativeEntry accessibility: reduceTransparency=\(UIAccessibility.isReduceTransparencyEnabled), reduceMotion=\(UIAccessibility.isReduceMotionEnabled)"
    )
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = arguments + ["-moviepilot.instance.selected.v1", ""] + extra
    app.launch()
    XCTAssertTrue(app.textFields["native-v2-address"].waitForExistence(timeout: 15))
    let fixtureIDs = ["a", "b", "new", "slow"].map { "native-v2-saved-\(base)\($0)/" }
    var previousBottom: String?
    // 大字 Form 延迟创建底部行；从顶部完整遍历，不能把尚未创建的测试地址误认成不存在。
    for _ in 0..<16 {
      if let candidate = app.buttons.matching(NSPredicate(format: "identifier IN %@", fixtureIDs))
        .allElementsBoundByIndex.first
      {
        // 固定原始 ID；删除后不能让 index 0 自动指向下一个实例，误判目标仍存在。
        let row = app.buttons[candidate.identifier]
        reveal(row, app: app)
        let deleteLabels = NSPredicate(format: "label IN %@", ["删除", "刪除", "Delete"])
        let deleteButton = app.buttons.matching(deleteLabels).firstMatch
        for attempt in 0..<3 {
          if attempt == 0 {
            row.swipeLeft()
          } else {
            let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
            let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end)
          }
          if deleteButton.waitForExistence(timeout: 3) {
            break
          }
        }
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5))
        deleteButton.tap()
        let confirmDelete = app.alerts.buttons.matching(deleteLabels).firstMatch
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 5))
        confirmDelete.tap()
        let gone = XCTNSPredicateExpectation(
          predicate: NSPredicate(format: "exists == false"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 15), .completed)
        previousBottom = nil
        continue
      }
      let cells = app.collectionViews.firstMatch.cells.allElementsBoundByIndex
      let bottom = "\(cells.count):\(Int((cells.last?.frame.maxY ?? 0).rounded()))"
      if previousBottom == bottom { break }
      previousBottom = bottom
      app.swipeUp()
    }
    XCTAssertEqual(app.webViews.count, 0)
    return app
  }

  /// 通过系统全选替换普通文本，避免点击位置使退格只删除光标之前的部分内容。
  private func replacePlainText(_ field: XCUIElement, with value: String, app: XCUIApplication) {
    focusTextField(field, app: app)
    if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
      field.press(forDuration: 1.2)
      let selectAll = app.descendants(matching: .any)
        .matching(NSPredicate(format: "label IN %@", ["全选", "Select All"]))
        .firstMatch
      XCTAssertTrue(selectAll.waitForExistence(timeout: 5))
      selectAll.tap()
      field.typeText(XCUIKeyboardKey.delete.rawValue)
    }
    if value.isEmpty {
      let actual = field.value as? String
      XCTAssertTrue(actual == "" || actual == field.placeholderValue)
    } else {
      field.typeText(value)
      XCTAssertEqual(field.value as? String, value)
    }
  }

  /// 确保输入框在冷启动模拟器下真正获得键盘焦点后再执行 `typeText`，避免竞态失败。
  private func focusTextField(_ field: XCUIElement, app: XCUIApplication) {
    let focusedPredicate = NSPredicate(format: "hasKeyboardFocus == 1")
    for attempt in 0..<3 {
      if attempt == 0 {
        tap(field, app: app)
      } else {
        field.tap()
      }
      let exp = XCTNSPredicateExpectation(predicate: focusedPredicate, object: field)
      if XCTWaiter.wait(for: [exp], timeout: 3) == .completed {
        return
      }
    }
  }

  /// 输入完整部署子路径；可选验收连接前的网关入口，提交只探测实例而不发送账号密码。
  private func connect(
    _ name: String, app: XCUIApplication, wait: Bool = true, checkGatewayEntry: Bool = false
  ) {
    let field = app.textFields["native-v2-address"]
    focusTextField(field, app: app)
    if app.buttons["native-v2-clear-address"].exists {
      app.buttons["native-v2-clear-address"].tap()
      focusTextField(field, app: app)
    }
    if checkGatewayEntry {
      field.typeText(base + name + "/")
      dismissKeyboard(app)
      let gateway = app.buttons["native-v2-cf-access-auth"]
      reveal(gateway, app: app)
      XCTAssertTrue(gateway.waitForExistence(timeout: 10))
      XCTAssertTrue(gateway.isEnabled)
      tap(app.buttons["native-v2-connect"], app: app)
    } else {
      field.typeText(base + name + "/\n")
    }
    if wait {
      reveal(app.textFields["native-v2-username"], app: app)
      reveal(app.secureTextFields["native-v2-password"], app: app)
      let ready = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "enabled == true"),
        object: app.secureTextFields["native-v2-password"])
      XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
    }
  }

  /// 历史服务使用原列表按钮恢复，不再输入地址或密码。
  private func select(_ name: String, app: XCUIApplication) {
    tap(app.buttons["native-v2-saved-\(base)\(name)/"], app: app)
  }

  /// 合成密码只填写，不用回车提前移除键盘工具栏；由「完成」按钮统一收起键盘。
  private func enterCredentials(_ name: String, app: XCUIApplication) {
    let username = app.textFields["native-v2-username"]
    focusTextField(username, app: app)
    username.typeText("native-" + name + "\n")
    let password = app.secureTextFields["native-v2-password"]
    let focused = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "hasKeyboardFocus == 1"), object: password)
    if XCTWaiter.wait(for: [focused], timeout: 2) != .completed {
      focusTextField(password, app: app)
    }
    password.typeText("fixture-" + name + "123")
    dismissKeyboard(app)
  }

  /// 先等待回车触发的收起动画，再按需使用工具栏，避免点击已经消失的按钮。
  private func dismissKeyboard(_ app: XCUIApplication) {
    let keyboard = app.keyboards.firstMatch
    let hidden = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"), object: keyboard)
    if XCTWaiter.wait(for: [hidden], timeout: 2) == .completed { return }
    let done = app.toolbars.buttons["完成"].firstMatch
    guard done.exists && done.isHittable else { return }
    done.tap()
    let dismissed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"), object: keyboard)
    XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
  }

  /// 新版系统会在登录转场后弹出密码保存 sheet（冷启动远端服务可能延迟数秒出现）；只拒绝该系统提示，避免遮挡业务控件或保存夹具凭据。
  private func dismissSystemPasswordSavePrompt(
    _ app: XCUIApplication, timeout: TimeInterval = 5
  ) {
    let prompt = systemPasswordSavePrompt(app)
    guard prompt.waitForExistence(timeout: timeout) else { return }
    dismissMatchedPasswordPrompt(prompt)
  }

  /// 零等待检查并关闭晚到的系统密码保存弹窗，供后续滚动揭示与点击流程兜底调用。
  @discardableResult
  private func dismissSystemPasswordSavePromptIfPresent(_ app: XCUIApplication) -> Bool {
    let prompt = systemPasswordSavePrompt(app)
    guard prompt.exists else { return false }
    return dismissMatchedPasswordPrompt(prompt)
  }

  /// 系统密码保存提示在 iPadOS 27 上以 Alert 呈现；统一匹配 Sheet 与 Alert，仍只拒绝系统保存合成密码的提示。
  private func systemPasswordSavePrompt(_ app: XCUIApplication) -> XCUIElement {
    let types = [XCUIElement.ElementType.sheet.rawValue, XCUIElement.ElementType.alert.rawValue]
    return app.descendants(matching: .any).matching(
      NSPredicate(
        format:
          "elementType IN %@ AND (label CONTAINS[c] 'Password' OR label CONTAINS '密码' OR label CONTAINS '密碼')",
        types
      )
    ).firstMatch
  }

  /// 明确拒绝保存合成凭据，并等待系统提示移出可访问性树。
  @discardableResult
  private func dismissMatchedPasswordPrompt(_ prompt: XCUIElement) -> Bool {
    let decline = prompt.buttons.matching(
      NSPredicate(
        format: "label IN %@",
        ["Not Now", "以后", "暂不", "稍后", "稍後", "現在不要", "不存储", "不儲存"]
      )
    )
    .firstMatch
    guard decline.waitForExistence(timeout: 5) else { return false }
    decline.tap()
    let dismissed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"), object: prompt)
    _ = XCTWaiter.wait(for: [dismissed], timeout: 5)
    return true
  }

  /// 大字/横屏通过滚动查找可触控控件，不使用坐标绕过被遮挡的按钮。
  private func tap(_ element: XCUIElement, app: XCUIApplication) {
    reveal(element, app: app)
    element.tap()
  }

  private static let priorityScrollIdentifiers: [String] = [
    "site-policy-scroll", "native-site-editor", "native-task-editor",
    "native-user-editor-scroll", "native-downloader-editor-scroll",
    "native-mediaserver-editor-scroll", "native-mediaserver-detail-scroll",
    "native-mediaserver-library-scroll",
    "native-media-detail-scroll", "native-person-detail-scroll",
    "native-more-scroll", "native-diag-scroll", "native-appearance-scroll",
    "native-notification-settings-scroll", "native-widget-settings-scroll",
    "native-sysmod-scroll",
    "native-plugin-page-scroll", "native-dashboard-scroll",
    "native-agent-scroll", "native-plugin-market-scroll", "native-music-artist-scroll",
    "native-music-album-scroll", "native-music-scroll", "native-subscribe-editor-scroll",
    "native-community-scroll",
    "native-explore-scroll",
    "native-downloads-scroll", "native-subscriptions-scroll", "native-calendar-scroll",
    "native-resource-search-scroll", "native-history-scroll", "native-sites-scroll",
    "native-messages-scroll", "native-files-scroll", "native-workflows-scroll",
    "native-system-settings-scroll", "native-settings-scroll", "native-users-scroll",
    "native-media-search-scroll", "native-discover-grid", "native-discover-page",
  ]

  private static let toolbarActionIdentifiers: Set<String> = [
    "native-downloader-save",
    "native-plugin-selection-done", "native-cron-apply", "native-cron-cancel",
    "native-cron-field-apply", "native-combobox-apply", "native-combobox-cancel",
    "native-modules-save", "native-modules-cancel",
    "native-subscribe-editor-save", "native-subscribe-editor-cancel",
    "native-agent-new", "native-agent-sessions", "native-agent-sessions-close",
    "native-workflow-node-editor-apply", "native-workflow-node-editor-cancel",
    "native-workflow-catalog-close", "native-workflow-editor-save",
    "native-user-editor-save", "native-user-editor-cancel",
    "native-more-settings-btn",
    "native-subscriptions-community", "native-subscriptions-calendar",
    "native-subscriptions-history",
  ]

  private static let navigationActionLabels: Set<String> = [
    "发现", "订阅", "我的", "更多", "探索", "设置", "搜索", "保存", "添加节点", "新建目录", "新增用户", "新建对话",
  ]

  /// 单次谓词批量解析当前活跃滚动容器，避免每次点击遍历 30+ 不存在的 ScrollView 造成大量 XPC 往返。
  private func resolveActiveScrollContainer(_ app: XCUIApplication) -> XCUIElement {
    let forms = app.collectionViews.allElementsBoundByIndex
    if let modulesList = forms.first(where: { $0.identifier == "native-modules-list" }) {
      return modulesList
    }
    let matchedScrolls = app.scrollViews.matching(
      NSPredicate(format: "identifier IN %@", Self.priorityScrollIdentifiers)
    ).allElementsBoundByIndex
    if !matchedScrolls.isEmpty {
      var hittableByID: [String: XCUIElement] = [:]
      for candidate in matchedScrolls where candidate.isHittable {
        hittableByID[candidate.identifier] = candidate
      }
      for identifier in Self.priorityScrollIdentifiers {
        if let hit = hittableByID[identifier] {
          return hit
        }
      }
    }
    for formID in [
      "native-cron-mode-form", "native-cron-field-form", "native-cron-form", "native-combobox-form",
    ] {
      if let form = forms.first(where: { $0.identifier == formID }) {
        return form
      }
    }
    if !forms.isEmpty {
      return (app.buttons["native-plugin-selection-done"].exists ? forms.last : forms.first) ?? app
    }
    return app
  }

  /// Form 延迟创建行且部分 SwiftUI 后代会误报 hittable，必须检查点击中心在可见区域内。
  private func reveal(_ element: XCUIElement, app: XCUIApplication) {
    _ = dismissSystemPasswordSavePromptIfPresent(app)
    if !element.exists {
      _ = element.waitForExistence(timeout: 2)
    }
    // 已处于当前安全视口内且可命中的控件直接返回，跳过昂贵的滚动容器扫描。
    if visible(element, app: app, scroll: nil) { return }
    // 键盘候选栏也是 CollectionView；正文继续取首个 Form，只有已打开选择弹层才取其末个 Form。
    // 发现页轮播的 CollectionView 会随封面移出窗口，媒体库入口只滚动纵向正文。
    let scroll: XCUIElement
    if element.exists && element.identifier.hasPrefix("native-discover-provider-library|") {
      scroll = app.scrollViews["native-discover-page"].firstMatch
      XCTAssertTrue(scroll.waitForExistence(timeout: 10))
    } else {
      scroll = resolveActiveScrollContainer(app)
    }
    for direction in [true, false] {
      for _ in 0..<12 {
        _ = dismissSystemPasswordSavePromptIfPresent(app)
        if visible(element, app: app, scroll: scroll) { return }
        let area = viewport(app, scroll: scroll)
        let upward =
          element.exists
          ? element.frame.midY > area.midY : direction
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = area.minX + min(32, area.width * 0.1)
        // 矮横屏的长距离惯性滚动会在目标上下反复越过；按差值短拖并停稳，再查询原生命中区域。
        let distance = min(
          area.height * 0.6,
          element.exists ? max(30, abs(element.frame.midY - area.midY)) : area.height * 0.6)
        let upper = origin.withOffset(CGVector(dx: x, dy: area.midY - distance / 2))
        let lower = origin.withOffset(CGVector(dx: x, dy: area.midY + distance / 2))
        if upward {
          lower.press(
            forDuration: 0.05, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.2)
        } else {
          upper.press(
            forDuration: 0.05, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
      }
    }
    if !visible(element, app: app, scroll: scroll) {
      capture("native-v2-unreachable-control")
      let details = XCTAttachment(string: app.debugDescription)
      details.name = "native-v2-unreachable-hierarchy"
      details.lifetime = .keepAlways
      add(details)
    }
    XCTAssertTrue(element.exists)
    XCTAssertTrue(element.isHittable)
    XCTAssertTrue(visible(element, app: app, scroll: scroll))
  }

  /// 系统导航、键盘与底部安全区不能被当作表单的有效点击区域。
  private func viewport(
    _ app: XCUIApplication,
    scroll: XCUIElement?,
    windowFrame: CGRect? = nil,
    navBars: [XCUIElement]? = nil
  ) -> CGRect {
    let window = windowFrame ?? app.windows.firstMatch.frame
    let baseRect = scroll.map { $0.frame.intersection(window) } ?? window
    var rect = baseRect.insetBy(dx: 0, dy: 12)
    let bars = navBars ?? app.navigationBars.allElementsBoundByIndex
    if let bar = bars.last, bar.exists, bar.frame.maxY > rect.minY {
      let bottom = rect.maxY
      rect.origin.y = bar.frame.maxY + 6
      rect.size.height = max(0, bottom - rect.minY)
    }
    let keyboard = app.keyboards.firstMatch
    let bottom = keyboard.exists ? min(rect.maxY, keyboard.frame.minY - 6) : rect.maxY - 18
    rect.size.height = max(0, bottom - rect.minY)
    return rect
  }

  /// 以真实元素中心验证命中点，保留普通 isHittable 检查而不使用坐标直接点击控件。
  private func visible(
    _ element: XCUIElement, app: XCUIApplication, scroll: XCUIElement?
  ) -> Bool {
    // 被导航栏完全遮挡的 SwiftUI Menu 在查询 isHittable 时会抛出激活点错误，先检查几何范围再查询。
    guard element.exists else { return false }
    let frame = element.frame
    guard !frame.isEmpty else { return false }
    let center = CGPoint(x: frame.midX, y: frame.midY)
    let window = app.windows.firstMatch.frame
    guard window.contains(center) else { return false }

    let identifier = element.identifier
    if Self.toolbarActionIdentifiers.contains(identifier) {
      // iPad 原生 sheet 的工具栏 AX 框可能仍用局部坐标；这是导航动作，不属于滚动内容。
      return element.isHittable
    }

    let navBars = app.navigationBars.allElementsBoundByIndex
    if !identifier.isEmpty {
      for bar in navBars
      where bar.frame.contains(center)
        && bar.buttons.matching(identifier: identifier).firstMatch.exists
      {
        return element.isHittable
      }
    }

    let safeArea = viewport(app, scroll: scroll, windowFrame: window, navBars: navBars)
    if safeArea.contains(center), element.isHittable {
      return true
    }

    if Self.navigationActionLabels.contains(element.label), element.isHittable {
      return true
    }
    for tabBar in app.tabBars.allElementsBoundByIndex where tabBar.frame.contains(center) {
      if element.isHittable {
        return true
      }
    }
    return false
  }

  /// SwiftUI 的带标题开关包含实际 UISwitch，直接操作该控件并验证真实值。
  private func toggle(_ identifier: String, to enabled: Bool, app: XCUIApplication) {
    let row = app.switches[identifier]
    reveal(row, app: app)
    let control = row.switches.firstMatch
    if control.exists { control.tap() } else { row.tap() }
    XCTAssertEqual(row.value as? String, enabled ? "1" : "0", row.debugDescription)
  }

  /// 已认证账号标签必须属于本次服务（「我的」顶部身份卡），同时检查运行中的可访问性树没有 WebView。
  private func assertAccount(_ name: String, app: XCUIApplication) {
    dismissSystemPasswordSavePrompt(app)
    let mineTab = tabButton("我的", app: app)
    if !app.descendants(matching: .any)["native-v2-account"].firstMatch.exists,
      mineTab.exists
    {
      tap(mineTab, app: app)
    }
    let account = app.descendants(matching: .any)["native-v2-account"].firstMatch
    reveal(account, app: app)
    XCTAssertTrue(account.waitForExistence(timeout: 15))
    XCTAssertTrue(account.label.contains("native-" + name))
    XCTAssertEqual(app.webViews.count, 0)
    XCTAssertFalse(app.textFields["native-v2-username"].exists)
  }

  /// 测试控制只允许固定回环服务；启用标记避免连接不存在的夹具后冒报执行成功。
  private func configure(_ profile: String, mode: String, reset: Bool = false) async throws {
    guard ProcessInfo.processInfo.environment["MOVIEPILOT_NATIVE_V2_E2E"] == "1" else {
      throw XCTSkip("需要原生 API-only 本机夹具。")
    }
    var request = URLRequest(url: URL(string: base + "__native/config")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: [
      "profile": profile, "mode": mode, "reset": reset,
    ])
    let (_, response) = try await URLSession.shared.data(for: request)
    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
  }

  /// 路径计数证明没有前端请求、额外登录或初始化后的隐式登录。
  private func stats() async throws -> [String: [String: Int]] {
    let (data, _) = try await URLSession.shared.data(
      from: URL(string: base + "__native/stats")!)
    return try JSONDecoder().decode([String: [String: Int]].self, from: data)
  }

  /// 读取合成画布 PUT 的无敏感字段摘要，验证定义字段无损和条件版本递增。
  private func workflowWriteSnapshot() async throws -> [[String: Any]] {
    let (data, _) = try await URLSession.shared.data(
      from: URL(string: base + "__native/workflows?profile=a")!)
    guard let response = try JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]]
    else { throw NSError(domain: "NativeWorkflow", code: 1) }
    return response["writes"] ?? []
  }

  /// 等待明确的第三次 PUT 到达，避免把上一条成功横幅当作连续保存完成。
  private func waitForWorkflowWrites(_ expected: Int) async throws {
    for _ in 0..<50 {
      if try await workflowWriteSnapshot().count >= expected { return }
      try await Task.sleep(nanoseconds: 200_000_000)
    }
    XCTFail("工作流保存请求未到达预期次数")
  }

  /// 全面验收 iPad（横竖屏 + 侧栏工作台 + Bento 双列 + 多列网格）与 iPhone Duo（系统竖向侧边操作区替代传统底栏）的导航与页面布局，并采集实机截图供视觉核对。
  func testAdaptiveIPadAndDuoNavigationShowcase() async throws {
    continueAfterFailure = false
    let app = try await signInToNativeBusiness("a", mode: "ready")
    defer {
      XCUIDevice.shared.orientation = .portrait
      app.terminate()
    }
    let isPad = UIDevice.current.userInterfaceIdiom == .pad
    let isDuo = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4"

    if isDuo {
      // iPhone Duo 必须使用系统竖向侧边操作区，不再渲染传统底部 UITabBar。
      XCTAssertEqual(app.tabBars.count, 0, "iPhone Duo 应使用侧边操作区而非底部标签栏。")
      let laterBtn = app.buttons["以后"].firstMatch
      if laterBtn.waitForExistence(timeout: 2.5) {
        laterBtn.tap()
      }
      let discoverMore = app.buttons["native-discover-more-热门电影"]
      XCTAssertTrue(discoverMore.waitForExistence(timeout: 15))
      try await waitForArtwork("a", minimum: 2)
      capture("duo-01-discover")

      let tmdbCat = app.buttons["native-discover-category-tmdb_movies"]
      reveal(tmdbCat, app: app)
      XCTAssertTrue(tmdbCat.waitForExistence(timeout: 8))
      tap(tmdbCat, app: app)
      XCTAssertTrue(app.scrollViews["native-explore-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 1_200_000_000)
      capture("duo-02-explore")
      if app.navigationBars.buttons.element(boundBy: 0).exists {
        app.navigationBars.buttons.element(boundBy: 0).tap()
      }

      let subsBtn = tabButton("订阅", app: app)
      XCTAssertTrue(subsBtn.waitForExistence(timeout: 8))
      subsBtn.tap()
      XCTAssertTrue(app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 1_000_000_000)
      capture("duo-06-subscriptions")

      let mineBtn = tabButton("我的", app: app)
      XCTAssertTrue(mineBtn.waitForExistence(timeout: 8))
      mineBtn.tap()
      XCTAssertTrue(app.scrollViews["native-dashboard-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 1_200_000_000)
      capture("duo-03-dashboard")

      let moreBtn = tabButton("更多", app: app)
      XCTAssertTrue(moreBtn.waitForExistence(timeout: 8), "iPhone Duo 侧边操作区应提供「更多」主入口。")
      moreBtn.tap()
      XCTAssertTrue(app.scrollViews["native-more-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 600_000_000)
      capture("duo-05-more")

      let settingsGear = app.buttons["native-more-settings-btn"]
      XCTAssertTrue(settingsGear.waitForExistence(timeout: 8))
      settingsGear.tap()
      XCTAssertTrue(app.scrollViews["native-settings-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 800_000_000)
      capture("duo-04-settings")

      // 返回更多根页并验证侧边操作区的搜索与智能助手入口
      let backCandidates = [
        app.buttons["返回"].firstMatch,
        app.buttons["Back"].firstMatch,
        app.buttons["更多"].firstMatch,
        app.navigationBars.buttons.element(boundBy: 0),
      ]
      if let backBtn = backCandidates.first(where: { $0.exists && $0.isHittable }) {
        backBtn.tap()
        try await Task.sleep(nanoseconds: 800_000_000)
      }
      let searchBtn = app.buttons["native-v2-search-tab-item"].firstMatch
      if searchBtn.waitForExistence(timeout: 6) {
        searchBtn.tap()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        capture("duo-07-search")
      }
      let agentBtn = app.buttons["native-duo-agent"].firstMatch
      if agentBtn.waitForExistence(timeout: 6) {
        agentBtn.tap()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        capture("duo-08-agent")
      }
      return
    }

    if isPad {
      XCUIDevice.shared.orientation = .portrait
      let discoverMore = app.buttons["native-discover-more-热门电影"]
      XCTAssertTrue(discoverMore.waitForExistence(timeout: 15))
      try await waitForArtwork("a", minimum: 2)
      capture("ipad-portrait-01-discover")

      let tmdbCat = app.buttons["native-discover-category-tmdb_movies"]
      reveal(tmdbCat, app: app)
      if tmdbCat.waitForExistence(timeout: 8) {
        tap(tmdbCat, app: app)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        capture("ipad-portrait-02-explore")
        if app.navigationBars.buttons.firstMatch.exists {
          app.navigationBars.buttons.firstMatch.tap()
        }
      }

      tabButton("订阅", app: app).tap()
      XCTAssertTrue(app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 1_000_000_000)
      capture("ipad-portrait-02b-subscriptions")

      tabButton("我的", app: app).tap()
      XCTAssertTrue(app.scrollViews["native-dashboard-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 1_200_000_000)
      capture("ipad-portrait-03-dashboard")

      tabButton("更多", app: app).tap()
      XCTAssertTrue(app.scrollViews["native-more-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 600_000_000)
      capture("ipad-portrait-04-more")

      let settingsGear = app.buttons["native-more-settings-btn"]
      if settingsGear.waitForExistence(timeout: 6) {
        settingsGear.tap()
        XCTAssertTrue(app.scrollViews["native-settings-scroll"].waitForExistence(timeout: 12))
        try await Task.sleep(nanoseconds: 800_000_000)
        capture("ipad-portrait-04b-settings")
        app.navigationBars.buttons.firstMatch.tap()
      }

      // 切换横屏验收 iPadOS 原生侧边栏工作台（「我的订阅」双列、「下载」、发现页、仪表盘 Bento 双列与更多总枢纽）
      XCUIDevice.shared.orientation = .landscapeLeft
      try await Task.sleep(nanoseconds: 1_200_000_000)

      let subsCell = app.cells.staticTexts["我的订阅"].firstMatch
      if subsCell.waitForExistence(timeout: 6) {
        subsCell.tap()
        XCTAssertTrue(app.scrollViews["native-subscriptions-scroll"].waitForExistence(timeout: 12))
        try await Task.sleep(nanoseconds: 1_000_000_000)
        capture("ipad-landscape-01-sidebar-subscriptions")
      }

      sidebarOrTabElement("发现", app: app).tap()
      try await Task.sleep(nanoseconds: 1_200_000_000)
      capture("ipad-landscape-02-discover")

      sidebarOrTabElement("我的", app: app).tap()
      XCTAssertTrue(app.scrollViews["native-dashboard-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 1_200_000_000)
      capture("ipad-landscape-03-dashboard")

      sidebarOrTabElement("更多", app: app).tap()
      XCTAssertTrue(app.scrollViews["native-more-scroll"].waitForExistence(timeout: 12))
      try await Task.sleep(nanoseconds: 800_000_000)
      capture("ipad-landscape-04-more")

      let downloadsCell = app.cells.staticTexts["下载"].firstMatch
      if downloadsCell.waitForExistence(timeout: 5) {
        downloadsCell.tap()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        capture("ipad-landscape-05-downloads")
      }
      return
    }
  }

  /// 联邦插件没有自带关闭按钮时，系统横杠仍允许下拉退出并再次打开。
  func testNativeVuePluginSheetDismissesWithoutCloseButton() async throws {
    let app = try await signInToNativeBusiness(mode: "vue-no-close")
    defer { app.terminate() }
    openOverflowItem("native-overflow-plugin-market", app: app)
    let card = app.descendants(matching: .any)["native-installed-card-VueCompatDemo"].firstMatch
    reveal(card, app: app)
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    tap(card, app: app)
    let webView = app.webViews.firstMatch
    XCTAssertTrue(webView.waitForExistence(timeout: 15))
    XCTAssertTrue(webView.staticTexts["合成联邦插件运行正常"].waitForExistence(timeout: 20))
    XCTAssertFalse(app.buttons["native-vue-plugin-sheet-close"].exists)
    XCTAssertFalse(webView.buttons["关闭插件"].exists)
    capture("vue-plugin-system-grabber")
    let window = app.windows.firstMatch
    // 横杠位于弹窗顶部内侧，不能从弹窗外的状态栏区域发起手势。
    let sheetTop = window.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: webView.frame.midX, dy: webView.frame.minY + 8))
    let sheetBottom = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
    sheetTop.press(
      forDuration: 0.1, thenDragTo: sheetBottom, withVelocity: .slow, thenHoldForDuration: 0.2)
    await fulfillment(
      of: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: webView)],
      timeout: 10)
    XCTAssertTrue(card.waitForExistence(timeout: 8))
    tap(card, app: app)
    XCTAssertTrue(webView.staticTexts["合成联邦插件运行正常"].waitForExistence(timeout: 15))
    let counts = try await stats()
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// Safari 实际下载合成字幕，再经正式联邦插件的原 input 与系统 Files 上传两次。
  func testNativeVuePluginActualSystemFilesAndMultipart() async throws {
    guard #available(iOS 18.4, *) else { throw XCTSkip("正式 HTML panel 需要 iOS 18.4") }
    #if !targetEnvironment(simulator)
      throw XCTSkip("系统 Files 夹具只在任务专用模拟器执行。")
    #endif
    let environment = ProcessInfo.processInfo.environment
    guard environment["MOVIEPILOT_HTML_FILES_ACCEPTANCE"] == "1",
      environment["MOVIEPILOT_NATIVE_V2_E2E"] == "1"
    else {
      throw XCTSkip("需要独占的 HTML Files 验收服务与专用模拟器。")
    }
    continueAfterFailure = false
    let endpoint = try XCTUnwrap(URLComponents(string: base))
    XCTAssertEqual(endpoint.scheme, "http")
    XCTAssertEqual(endpoint.host, "127.0.0.1")
    XCTAssertEqual(endpoint.path, "/")
    XCTAssertNil(endpoint.user)
    XCTAssertNil(endpoint.password)
    XCTAssertNil(endpoint.query)
    XCTAssertNil(endpoint.fragment)
    let (initial, response) = try await URLSession.shared.data(
      from: URL(string: base + "__html-file/receipt")!)
    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    let initialReceipt = try XCTUnwrap(
      JSONSerialization.jsonObject(with: initial) as? [String: Any])
    XCTAssertEqual((initialReceipt["receipts"] as? [[String: Any]])?.count, 0)
    let expected = try XCTUnwrap(initialReceipt["expected"] as? [String: Any])
    let fileName = try XCTUnwrap(expected["name"] as? String)
    let stem = (fileName as NSString).deletingPathExtension
    XCTAssertTrue(fileName.hasPrefix("MoviePilot-chooser-"))
    XCTAssertEqual((fileName as NSString).pathExtension, "srt")

    let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    safari.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    safari.open(URL(string: base + "download/" + fileName)!)
    defer { safari.terminate() }
    let download = safari.buttons.matching(
      NSPredicate(format: "label == '下载' OR label == 'Download'")
    ).firstMatch
    XCTAssertTrue(download.waitForExistence(timeout: 20), safari.debugDescription)
    download.tap()
    XCTAssertTrue(download.waitForNonExistence(timeout: 10))
    capture("html-files-safari-download")

    let app = try await signInToNativeBusiness()
    defer { app.terminate() }
    openOverflowItem("native-overflow-plugin-market", app: app)
    let card = app.descendants(matching: .any)["native-installed-card-VueCompatDemo"].firstMatch
    reveal(card, app: app)
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    tap(card, app: app)
    let webView = app.webViews.firstMatch
    XCTAssertTrue(webView.staticTexts["系统 Files 验收"].waitForExistence(timeout: 25))
    let labelFirst = environment["MOVIEPILOT_HTML_FILES_LABEL_FIRST"] == "1"

    for count in 1...2 {
      // 分别实际点击原 input 和关联 label，不以脚本 click 代替触摸激活。
      let choose =
        (count == 1) == labelFirst
        ? webView.staticTexts["选择验收字幕"].firstMatch
        : webView.buttons["选择验收字幕"].firstMatch
      XCTAssertTrue(choose.waitForExistence(timeout: 8))
      let interactive = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "hittable == true"), object: choose)
      XCTAssertEqual(XCTWaiter.wait(for: [interactive], timeout: 10), .completed)
      choose.tap()
      let file = app.descendants(matching: .any).matching(
        NSPredicate(format: "label CONTAINS %@", stem)
      ).firstMatch
      if !file.waitForExistence(timeout: 3) {
        let browse = app.buttons.matching(
          NSPredicate(format: "label == '浏览' OR label == 'Browse'")
        ).firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 10), app.debugDescription)
        browse.tap()
        let local = app.descendants(matching: .any).matching(
          NSPredicate(format: "label CONTAINS 'iPhone'")
        ).firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 10), app.debugDescription)
        local.tap()
        let downloads = app.descendants(matching: .any).matching(
          NSPredicate(format: "label BEGINSWITH '下载' OR label BEGINSWITH 'Downloads'")
        ).firstMatch
        XCTAssertTrue(downloads.waitForExistence(timeout: 10), app.debugDescription)
        downloads.tap()
      }
      XCTAssertTrue(file.waitForExistence(timeout: 20), app.debugDescription)
      capture("html-files-actual-system-picker-\(count)")
      file.tap()
      let outcome = webView.staticTexts.matching(
        NSPredicate(format: "label BEGINSWITH %@", "字节校验通过 · change \(count) ·")
      ).firstMatch
      XCTAssertTrue(outcome.waitForExistence(timeout: 20), app.debugDescription)
      XCTAssertTrue(outcome.label.contains(" · input 0 · "))
      XCTAssertTrue(outcome.label.contains(try XCTUnwrap(expected["sha256"] as? String)))
      capture("html-files-multipart-receipt-\(count)")
    }

    // 第三次真正打开并取消，不能用注入 delegate 或伪造 change 代替系统操作。
    let choose = webView.buttons["选择验收字幕"].firstMatch
    choose.tap()
    let cancel = app.buttons.matching(
      NSPredicate(format: "label == '取消' OR label == 'Cancel'")
    ).firstMatch
    XCTAssertTrue(cancel.waitForExistence(timeout: 10), app.debugDescription)
    cancel.tap()
    XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
    let closed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "hittable == true"), object: choose)
    XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed)
    XCTAssertTrue(
      webView.staticTexts.matching(
        NSPredicate(format: "label BEGINSWITH %@", "字节校验通过 · change 2 ·")
      ).firstMatch.waitForExistence(timeout: 10))
    let (data, _) = try await URLSession.shared.data(
      from: URL(string: base + "__html-file/receipt")!)
    let receipt = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let received = try XCTUnwrap(receipt["receipts"] as? [[String: Any]])
    XCTAssertEqual(received.count, 2)
    for item in received {
      XCTAssertEqual(item["name"] as? String, fileName)
      XCTAssertEqual(item["size"] as? Int, expected["size"] as? Int)
      XCTAssertEqual(item["sha256"] as? String, expected["sha256"] as? String)
    }
    capture("html-files-system-cancel")
  }

  /// Route A 端到端真机视觉与桥接验收：
  /// 1. 在完全无前端 HTML / 3000 端口的纯 API 夹具上，打开 Vue 联邦插件 `VueCompatDemo`；
  /// 2. 校验 `mp-plugin://shell/` 本地预热运行时加载合成 ESM `remoteEntry.js`、Native Bridge 鉴权 API 代理与零令牌安全；
  /// 3. 校验原生 Toast、原生 Alert 确认框与原生标题栏按钮桥接；
  /// 4. 切换浅色模式二次打开，验证热池复用、磁盘缓存命中（`remoteEntry.js` 仅拉取 1 次）与深/浅双色透明原生背景视觉融合截图。
  func testNativeVuePluginLocalRuntimeFusionAndBridge() async throws {
    let app = try await signInToNativeBusiness()
    defer { app.terminate() }

    // 1. 进入设置页确认全局「Vue 插件兼容网页模式」总开关已移除（仅在个别插件不兼容报错时按需切换兼容容器）
    openOverflowItem("native-more-settings-btn", viaTab: "更多", app: app)
    if !app.scrollViews["native-settings-scroll"].waitForExistence(timeout: 6) {
      let gear = app.buttons["native-more-settings-btn"]
      if gear.waitForExistence(timeout: 6) {
        tap(gear, app: app)
      }
    }
    XCTAssertTrue(app.scrollViews["native-settings-scroll"].waitForExistence(timeout: 10))
    let legacyRow = app.descendants(matching: .any)["native-settings-vue-legacy-mode"].firstMatch
    XCTAssertFalse(legacyRow.exists)
    capture("vue-runtime-01-settings-toggle")

    // 清空上一次运行可能残留的本地插件分片缓存，保证本次首次打开从夹具拉取 1 次、二次打开严格命中磁盘缓存
    let clearCacheRow = app.descendants(matching: .any)["native-settings-clear-cache"].firstMatch
    if clearCacheRow.waitForExistence(timeout: 4) {
      tap(clearCacheRow, app: app)
      let clearAlert = app.alerts["清理本地缓存"]
      if clearAlert.waitForExistence(timeout: 4) {
        clearAlert.buttons["清理"].tap()
        try await Task.sleep(nanoseconds: 400_000_000)
      }
    }

    // 返回更多 -> 进入插件市场
    if app.navigationBars.buttons.firstMatch.exists {
      app.navigationBars.buttons.firstMatch.tap()
    }
    openOverflowItem("native-overflow-plugin-market", app: app)
    XCTAssertTrue(app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 10))

    // 2. 点击 Vue 联邦插件卡片，触发本地预热运行时直接加载合成 ESM remoteEntry.js
    let vueCard = app.descendants(matching: .any)["native-installed-card-VueCompatDemo"].firstMatch
    reveal(vueCard, app: app)
    XCTAssertTrue(vueCard.waitForExistence(timeout: 10))
    tap(vueCard, app: app)

    let readyContainer = app.descendants(matching: .any)["native-vue-local-runtime-ready"]
      .firstMatch
    XCTAssertTrue(readyContainer.waitForExistence(timeout: 20), "本地联邦运行时未在 20 秒内完成挂载")

    // 3. 校验共享 Vue/Vuetify 渲染、Native Bridge 鉴权 API 代理以及零 localStorage.auth 暴露
    let webView = app.webViews.firstMatch
    XCTAssertTrue(webView.waitForExistence(timeout: 8))
    XCTAssertTrue(
      webView.staticTexts["合成联邦插件运行正常"].waitForExistence(timeout: 12),
      "联邦组件标题未渲染"
    )
    let apiText = webView.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "本地预热运行时直通成功 (v1.2.0)")
    ).firstMatch
    XCTAssertTrue(apiText.waitForExistence(timeout: 12), "Native Bridge api.request 未成功返回鉴权数据")
    XCTAssertTrue(
      webView.staticTexts["零令牌安全校验通过"].waitForExistence(timeout: 8),
      "WebView 内发现不应存在的 auth 令牌"
    )
    // 等待 Layer 3 透明清洗与淡入动画稳定
    try await Task.sleep(nanoseconds: 600_000_000)
    capture("vue-runtime-02-dark-fusion")

    // 4. 校验联邦插件不重复渲染 App 顶栏退出按钮，并支持插件自身顶部操作按钮
    XCTAssertFalse(
      app.buttons["native-vue-plugin-sheet-close"].exists,
      "模块联邦插件自带退出按钮，App 不应重复渲染顶部关闭按钮"
    )
    let refreshAction = webView.buttons.matching(
      NSPredicate(format: "label CONTAINS[c] %@", "刷新状态")
    ).firstMatch
    XCTAssertTrue(refreshAction.waitForExistence(timeout: 8), "联邦插件未展示内置「刷新状态」按钮")
    refreshAction.tap()
    XCTAssertTrue(
      webView.staticTexts["刷新次数 1"].waitForExistence(timeout: 8),
      "点击插件刷新动作后未更新刷新次数"
    )

    // 5. 校验原生 Toast 桥接（Vuetify VBtn 默认 uppercase，使用大小写不敏感匹配）
    let toastBtn = webView.buttons.matching(
      NSPredicate(format: "label CONTAINS[c] %@", "触发原生 Toast")
    ).firstMatch
    XCTAssertTrue(toastBtn.waitForExistence(timeout: 8))
    toastBtn.tap()
    let nativeToast = app.descendants(matching: .any)["native-vue-local-runtime-toast"].firstMatch
    XCTAssertTrue(nativeToast.waitForExistence(timeout: 8), "原生 Toast 横幅未展示")
    capture("vue-runtime-03-native-toast")

    // 6. 校验原生 Alert 确认框桥接
    let confirmBtn = webView.buttons.matching(
      NSPredicate(format: "label CONTAINS[c] %@", "触发原生确认框")
    ).firstMatch
    XCTAssertTrue(confirmBtn.waitForExistence(timeout: 8))
    confirmBtn.tap()
    let nativeAlert = app.alerts["原生确认测试"]
    XCTAssertTrue(nativeAlert.waitForExistence(timeout: 8), "原生确认框未弹出")
    capture("vue-runtime-04-native-confirm")
    nativeAlert.buttons["确定"].tap()
    XCTAssertTrue(
      webView.staticTexts["原生确认结果：已确认"].waitForExistence(timeout: 8),
      "原生确认结果未回传至联邦插件"
    )

    // 6b. 校验全量原生能力桥接（能力发现、剪贴板读写、屏幕常亮、录音状态、原生内联音频 WAV 播放与停止）
    let capsBtn = webView.buttons.matching(
      NSPredicate(format: "label CONTAINS[c] %@", "自检原生音频与硬件能力")
    ).firstMatch
    XCTAssertTrue(capsBtn.waitForExistence(timeout: 8))
    capsBtn.tap()
    let capsPass = webView.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@", "本地能力与音频播放自检通过")
    ).firstMatch
    XCTAssertTrue(capsPass.waitForExistence(timeout: 12), "原生音频与硬件能力自检未通过")
    capture("vue-runtime-04b-native-capabilities")

    // 6. 使用联邦插件自带退出按钮关闭弹窗 -> 切换浅色模式 -> 再次打开验证热池复用 + 磁盘缓存命中 + 浅色透明视觉融合
    let closeBtn = webView.buttons.matching(
      NSPredicate(format: "label CONTAINS[c] %@", "关闭插件")
    ).firstMatch
    XCTAssertTrue(closeBtn.waitForExistence(timeout: 8), "联邦插件自带退出按钮未展示")
    closeBtn.tap()
    try await Task.sleep(nanoseconds: 600_000_000)
    if app.navigationBars.buttons.firstMatch.exists {
      app.navigationBars.buttons.firstMatch.tap()
    }

    // 打开设置 -> 外观 -> 切换浅色
    tabButton("更多", app: app).tap()
    let settingsGear = app.buttons["native-more-settings-btn"]
    XCTAssertTrue(settingsGear.waitForExistence(timeout: 8))
    tap(settingsGear, app: app)
    XCTAssertTrue(app.scrollViews["native-settings-scroll"].waitForExistence(timeout: 10))
    let appearanceBtn = app.buttons["native-settings-hub-appearance"]
    reveal(appearanceBtn, app: app)
    XCTAssertTrue(appearanceBtn.waitForExistence(timeout: 8))
    tap(appearanceBtn, app: app)
    XCTAssertTrue(app.scrollViews["native-appearance-scroll"].waitForExistence(timeout: 10))
    let lightModeBtn = app.buttons["native-appearance-mode-light"]
    XCTAssertTrue(lightModeBtn.waitForExistence(timeout: 8))
    lightModeBtn.tap()
    try await Task.sleep(nanoseconds: 500_000_000)

    // 返回插件市场，第二次打开 VueCompatDemo（应命中热池与磁盘缓存）
    app.navigationBars.buttons.firstMatch.tap()
    try await Task.sleep(nanoseconds: 400_000_000)
    app.navigationBars.buttons.firstMatch.tap()
    openOverflowItem("native-overflow-plugin-market", app: app)
    XCTAssertTrue(app.scrollViews["native-plugin-market-scroll"].waitForExistence(timeout: 10))
    let vueCardLight = app.descendants(matching: .any)["native-installed-card-VueCompatDemo"]
      .firstMatch
    reveal(vueCardLight, app: app)
    XCTAssertTrue(vueCardLight.waitForExistence(timeout: 10))
    tap(vueCardLight, app: app)
    XCTAssertTrue(readyContainer.waitForExistence(timeout: 15), "浅色模式二次挂载失败")
    XCTAssertTrue(webView.staticTexts["合成联邦插件运行正常"].waitForExistence(timeout: 10))
    XCTAssertTrue(apiText.waitForExistence(timeout: 10))
    try await Task.sleep(nanoseconds: 600_000_000)
    capture("vue-runtime-05-light-fusion")

    // 清理回深色模式
    closeBtn.tap()
    try await Task.sleep(nanoseconds: 400_000_000)
    if app.navigationBars.buttons.firstMatch.exists {
      app.navigationBars.buttons.firstMatch.tap()
    }
    tabButton("更多", app: app).tap()
    if settingsGear.waitForExistence(timeout: 6) {
      tap(settingsGear, app: app)
      if app.scrollViews["native-settings-scroll"].waitForExistence(timeout: 8) {
        reveal(appearanceBtn, app: app)
        if appearanceBtn.waitForExistence(timeout: 6) {
          tap(appearanceBtn, app: app)
          let darkBtn = app.buttons["native-appearance-mode-dark"]
          if darkBtn.waitForExistence(timeout: 6) { darkBtn.tap() }
        }
      }
    }

    // 7. 严格验证后端计数：零意外 404 请求，remoteEntry.js 二次打开严格命中磁盘缓存（仅拉取 1 次！）
    let counts = try await stats()
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/plugin/remotes"] ?? 0, 2)
    XCTAssertEqual(
      counts["a"]?["GET api/v1/plugin/file/vuecompatdemo/dist/assets/remoteEntry.js"],
      1,
      "第二次打开同一版本联邦插件必须命中实例隔离磁盘缓存，不应重复回源下载 remoteEntry.js"
    )
    XCTAssertGreaterThanOrEqual(counts["a"]?["GET api/v1/plugin/VueCompatDemo/status"] ?? 0, 2)
    XCTAssertEqual(counts["unexpected"], [:])
  }

  /// 画面只保留合成实例，明确作为运行验收而非尚未实现业务页的设计图。
  private func capture(_ name: String) {
    if ProcessInfo.processInfo.environment["MOVIEPILOT_CI"] == "1",
      !name.contains("unreachable")
    {
      return
    }
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
