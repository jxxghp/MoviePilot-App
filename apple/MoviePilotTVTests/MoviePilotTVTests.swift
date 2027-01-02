import AetherEngine
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import Network
import UIKit
import XCTest

@testable import MoviePilotTV

/// 验证电视端播控、媒体解析和遥控器交互依赖的数据。
@MainActor
final class MoviePilotTVTests: XCTestCase {
  /// 受控本地清单在电视端按原始下划线字段解码，过期后不能恢复。
  func testLocalLeaseStopsTVPlayback() async throws {
    let body =
      #"{"play_session_id":"sample","playback_lease":{"state":"ready","remaining_ms":250}}"#
    let info = try JSONDecoder().decode(TVStreamInfoDTO.self, from: Data(body.utf8))
    let api = TVMediaAPI(address: try ServerAddress("http://127.0.0.1:1"), accessToken: "test")
    var stopped = false
    let control = try XCTUnwrap(
      try api.control(info, position: { 10 }, terminate: { _ in stopped = true }))
    XCTAssertTrue(control.start(try XCTUnwrap(info.playbackLease)))
    try await Task.sleep(for: .milliseconds(500))
    XCTAssertTrue(stopped)
    control.resume { XCTFail("过期会话不允许继续播放") }
  }

  /// 实例名仅用于展示，连接地址必须来自解析结果，兼容自定义 API 端口。
  func testBonjourUsesResolvedEndpoint() throws {
    let name = "客厅 NAS"
    let endpoint = NWEndpoint.hostPort(host: "192.168.1.2", port: 4321)
    let instance = try XCTUnwrap(TVSessionManager.bonjourInstance(name: name, endpoint: endpoint))
    XCTAssertEqual(instance.name, name)
    XCTAssertEqual(instance.url, "http://192.168.1.2:4321")
    XCTAssertEqual(instance.id, instance.url)
    XCTAssertNil(TVSessionManager.bonjourInstance(name: name, endpoint: nil))
    XCTAssertNil(
      TVSessionManager.bonjourInstance(
        name: name,
        endpoint: .service(name: name, type: "_moviepilot._tcp", domain: "local.", interface: nil)))
    XCTAssertNil(
      TVSessionManager.bonjourInstance(
        name: name, endpoint: .hostPort(host: "192.168.1.2", port: .any)))
    XCTAssertEqual(
      TVSessionManager.bonjourInstance(
        name: name, endpoint: .hostPort(host: "fd00::2", port: 3001))?.url,
      "http://[fd00::2]:3001")
  }

  /// 同一入口支持本地和外部服务，默认落地片库并在服务为空时自动隐藏片库、回退至发现。
  func testLibraryTabFollowsVisibleMediaServers() {
    let visible = TVMainShellView.Tab.primaryTabs(hasMediaServer: true)
    let empty = TVMainShellView.Tab.primaryTabs(hasMediaServer: false)
    XCTAssertEqual(visible, [.library, .discover, .subscribe, .calendar, .music])
    XCTAssertEqual(empty, [.discover, .subscribe, .calendar, .music])
    XCTAssertEqual(TVMainShellView.Tab.defaultTab(hasMediaServer: true), .library)
    XCTAssertEqual(TVMainShellView.Tab.defaultTab(hasMediaServer: false), .discover)
  }

  /// 媒体库缺图大图标需同时按 type 与名称识别，确保音乐/电影/剧集图标清晰区分。
  func testLibraryFallbackSymbolMapping() throws {
    let decoder = JSONDecoder()
    let music = try decoder.decode(TVMediaLibrary.self, from: Data(#"{"name":"音乐","type":"music"}"#.utf8))
    let movie = try decoder.decode(TVMediaLibrary.self, from: Data(#"{"name":"电影","type":"movies"}"#.utf8))
    let tv = try decoder.decode(TVMediaLibrary.self, from: Data(#"{"name":"电视剧","type":"tvshows"}"#.utf8))
    let other = try decoder.decode(TVMediaLibrary.self, from: Data(#"{"name":"综合库"}"#.utf8))
    XCTAssertEqual(TVLibraryVisuals.fallbackSymbol(for: music), "music.note")
    XCTAssertEqual(TVLibraryVisuals.fallbackSymbol(for: movie), "film")
    XCTAssertEqual(TVLibraryVisuals.fallbackSymbol(for: tv), "tv")
    XCTAssertEqual(TVLibraryVisuals.fallbackSymbol(for: other), "play.rectangle.on.rectangle")
    XCTAssertTrue(TVLibraryVisuals.isMusicLibrary(music))
    XCTAssertFalse(TVLibraryVisuals.isMusicLibrary(movie))
  }

  /// 发现页只有同时命中服务和条目时才提供入口，名称相同也不能复用其他来源。
  func testDiscoveryRoutesToAuthorizedLibraryItem() throws {
    let decoder = JSONDecoder()
    let source = try decoder.decode(
      TVDiscoverMediaDTO.self,
      from: Data(#"{"title":"测试影片","media_source":"themoviedb","media_id":"91"}"#.utf8))
    let card = try XCTUnwrap(source.toCard())
    let result = try decoder.decode(
      TVMediaStatusDTO.self,
      from: Data(#"{"item_id":"film","server":"MoviePilot Local","subscribed":false}"#.utf8))
    let library = try XCTUnwrap(result.libraryCard(for: card))
    XCTAssertEqual(library.source, .mediaServer(server: LocalPlaybackOutbox.server, itemID: "film"))
    XCTAssertNil(result.libraryCard(for: library))
    for row in [#"{"item_id":"film"}"#, #"{"server":"MoviePilot Local"}"#, #"{"exists":true}"#] {
      let missing = try decoder.decode(TVMediaStatusDTO.self, from: Data(row.utf8))
      XCTAssertNil(missing.libraryCard(for: card))
    }
    let favorite = try decoder.decode(
      TVMediaServerHomeItemDTO.self,
      from: Data(#"{"item_id":"film","server":"MoviePilot Local","favorite":true}"#.utf8))
    XCTAssertTrue(favorite.toCard(fallbackServer: nil).isFavorite)
  }

  /// 使用独立模拟实例和合成成员，验证客户端固定账号，并在重建后消费旧会话拒绝回执。
  func testOfflinePlaybackOwnership() async throws {
    let address = try ServerAddress("https://example.invalid/\(UUID().uuidString)")
    let key = PlaybackQueueScope.storageKey(address: address, accountID: 7) + ".local"
    defer { UserDefaults.standard.removeObject(forKey: key) }
    let client = TVMediaAPI(address: address, accessToken: "fixture", accountID: 7)
    let queue = try XCTUnwrap(client.localProgress)
    XCTAssertTrue(
      queue.stage(
        itemID: "item", sourceID: "source", sessionID: "session",
        seq: 9, positionMs: 45000, durationMs: 90000, state: "stopped"))
    let saved = try XCTUnwrap(UserDefaults.standard.data(forKey: key))
    XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("fixture"))
    XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("example.invalid"))
    let other = try XCTUnwrap(
      LocalPlaybackOutbox(address: address, accountID: 8) { _ in
        XCTFail("切换成员后不应重放上一个账号的进度")
        return nil
      })
    await other.flush()
    let replay = try XCTUnwrap(
      LocalPlaybackOutbox(address: address, accountID: 7) { _ in
        (200, Data(#"{"success":true,"data":{"reported":false}}"#.utf8))
      })
    let accepted = await replay.flush(itemID: "item")
    XCTAssertFalse(accepted)
    XCTAssertNil(UserDefaults.standard.data(forKey: key))
  }

  /// 方向键打开面板时聚焦当前标题或章节，空数据不截获遥控器按键。
  func testDiscNavigationFocus() {
    let chapters = [0, 4000, 8000].map {
      TVPlaybackChapter(startMs: $0, title: nil, imageUrl: nil)
    }
    XCTAssertEqual(
      TVDiscNavigationFocus.initial(
        titles: [0, 1], selected: 1, chapters: chapters, positionMs: 7000), .title(1))
    XCTAssertEqual(
      TVDiscNavigationFocus.initial(
        titles: [0, 1], selected: nil, chapters: [], positionMs: 0), .title(0))
    XCTAssertEqual(
      TVDiscNavigationFocus.initial(
        titles: [0], selected: 0, chapters: chapters, positionMs: 7000), .chapter(1))
    XCTAssertNil(
      TVDiscNavigationFocus.initial(
        titles: [], selected: nil, chapters: [], positionMs: 0))
  }

  /// 连续播放两秒仍无帧时只触发一次，跳转、暂停或已出画时不得误判。
  func testFirstFrameRecovery() {
    var monitor = TVFirstFrameMonitor()
    for t in [0.0, 0.5, 35, 35.5, 36] {
      XCTAssertFalse(monitor.timedOut(at: t, playing: true, rendered: false))
    }
    XCTAssertFalse(monitor.timedOut(at: 36, playing: false, rendered: false))
    for t in [36.0, 37, 38, 39] {
      XCTAssertEqual(monitor.timedOut(at: t, playing: true, rendered: false), t == 38)
    }
    XCTAssertFalse(monitor.timedOut(at: 40, playing: true, rendered: true))
  }

  /// 本地库和外部服务器都要按后端字段提交筛选，全部状态不附带过滤参数。
  func testMediaLibraryBrowseQuery() {
    let query = TVMediaAPI.browseQuery(
      server: "MoviePilot Local", libraryID: "family", sort: .name,
      order: "desc", played: .unplayed, startIndex: 42)
    let values = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
    XCTAssertEqual(values["server"], "MoviePilot Local")
    XCTAssertEqual(values["library_id"], "family")
    XCTAssertEqual(values["sort_by"], "name")
    XCTAssertEqual(values["sort_order"], "desc")
    XCTAssertEqual(values["start_index"], "42")
    XCTAssertEqual(values["played_filter"], "unplayed")
    XCTAssertFalse(TVMediaAPI.browseQuery(server: "home").contains { $0.name == "played_filter" })
  }

  /// 加号保留字面值，非 TMDB 来源优先于附带的跨库 ID。
  func testSearchIdentityAndQuery() throws {
    let raw = #"{"title":"A+B","media_id":"abc","media_source":"bangumi","tmdb_id":77}"#
    let item = try JSONDecoder().decode(TVDiscoverMediaDTO.self, from: Data(raw.utf8))
    let card = try XCTUnwrap(item.toCard())
    XCTAssertEqual(card.source, .discover(mediaSource: "bangumi", mediaID: "abc", mediaType: "电影"))
    let address = try ServerAddress("https://example.com")
    let url = try TVMediaAPI(address: address, accessToken: "").buildURL(
      ["mediaserver", "search"], query: [URLQueryItem(name: "keyword", value: "A+B")])
    XCTAssertEqual(url.query, "keyword=A%2BB")
  }

  /// 脱敏诊断只呈现音画状态，账号隔离的配置在离线时不共享选择。
  func testPlaybackDiagnosticsAndOfflineSelection() throws {
    let engine = AetherEngine()
    defer { engine.stop() }
    let text = PlaybackDiagnostic.summary(player: engine, route: .mpProxy, software: true)
    XCTAssertFalse(text.contains("://"))
    XCTAssertTrue(text.contains("软件"))
    XCTAssertTrue(text.contains("音频出口"))
    XCTAssertNotNil(TVSessionManager.generateQRCode(from: text))
    let address = try ServerAddress("https://example.invalid")
    let a = PlaybackQueueScope.storageKey(address: address, accountID: 501)
    let b = PlaybackQueueScope.storageKey(address: address, accountID: 502)
    let key = PlaybackTrackPreference.key + "." + a
    let pref = PlaybackTrackPreference(audioLanguage: "ja", subtitleLanguage: "off")
    UserDefaults.standard.set(try JSONEncoder().encode(pref), forKey: key)
    defer { UserDefaults.standard.removeObject(forKey: key) }
    let request = URLRequest(url: address.url)
    let first = PlaybackTrackMemory(scope: a, request: request, session: .shared)
    let other = PlaybackTrackMemory(scope: b, request: request, session: .shared)
    XCTAssertEqual(first.preference, pref)
    XCTAssertEqual(other.preference, PlaybackTrackPreference())
  }

  /// 模拟 tvOS 在后台清空解码器，确认原会话的播放与暂停状态在重建后分别保留。
  func testVideoForegroundRestorationWhenEnabled() async throws {
    guard let base = ProcessInfo.processInfo.environment["MP_TV_SAMPLE_URL"],
      let root = URL(string: base), root.host == "127.0.0.1"
    else { throw XCTSkip("未配置本机合成片源") }
    for playing in [true, false] {
      let engine = AetherEngine()
      var options = LoadOptions(audioOnly: false)
      options.autoplay = false
      try await engine.load(
        url: root.appendingPathComponent("avc.mp4"), startPosition: 5, options: options)
      if playing { engine.play() } else { engine.pause() }
      let controller = TVVideoPlayerController(engine: engine)
      defer { controller.stop() }
      controller.rememberVideoForBackground()
      let center = NotificationCenter.default
      center.post(name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
      let releasedBy = ContinuousClock.now + .seconds(5)
      while !engine.needsForegroundVideoRestore, ContinuousClock.now < releasedBy {
        try await Task.sleep(for: .milliseconds(50))
      }
      XCTAssertTrue(engine.needsForegroundVideoRestore)
      center.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
      await Task.yield()
      controller.restoreVideoOnActivation()
      let restoredBy = ContinuousClock.now + .seconds(15)
      while controller.isBuffering, ContinuousClock.now < restoredBy {
        try await Task.sleep(for: .milliseconds(50))
      }
      XCTAssertNil(controller.errorMessage)
      XCTAssertFalse(engine.needsForegroundVideoRestore)
      XCTAssertEqual(engine.state, playing ? .playing : .paused)
      XCTAssertGreaterThan(engine.currentTime, 3)
    }
  }

  /// 可选的本地无账号解码回归。用合成视频验证自动与强制软解均能输出首帧。
  func testLocalCodecSamplesWhenEnabled() async throws {
    guard let base = ProcessInfo.processInfo.environment["MP_TV_SAMPLE_URL"],
      let root = URL(string: base), root.host == "127.0.0.1"
    else { throw XCTSkip("未配置本机合成片源") }
    for file in ["avc.mp4", "hevc10.mkv", "mpeg2.ts"] {
      for forceSoftware in [false, true] {
        let engine = AetherEngine()
        defer { engine.stop() }
        var options = LoadOptions(audioOnly: false)
        options.preferredDecodePath = forceSoftware ? .software : .automatic
        PlaybackEnginePreferences.applyCinemaOptions(&options)
        options.autoplay = true
        try await engine.load(
          url: root.appendingPathComponent(file), startPosition: nil, options: options)
        engine.play()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && !engine.hasFirstFrameReadyForDisplay {
          try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(engine.hasFirstFrameReadyForDisplay, "\(file) sw=\(forceSoftware)")
        XCTAssertGreaterThan(engine.sourceVideoWidth, 0)
      }
    }
  }

  /// 模拟同源接口的本地 HLS 转换，验证扩展名改写、授权分片及实际出画。
  func testLocalHLSSampleWhenEnabled() async throws {
    guard let base = ProcessInfo.processInfo.environment["MP_TV_HLS_SAMPLE_URL"],
      let url = URL(string: base), url.host == "127.0.0.1"
    else { throw XCTSkip("未配置本机合成 HLS 服务") }
    let proxy = try LoopbackAuthProxy(target: url, headers: ["X-MP-Sample": "1"])
    defer { proxy.close() }
    let engine = AetherEngine()
    defer { engine.stop() }
    let source = try await Task.detached { try proxy.start() }.value
    XCTAssertEqual(source.pathExtension, "m3u8")
    var options = LoadOptions(audioOnly: false)
    PlaybackEnginePreferences.applyCinemaOptions(&options)
    options.autoplay = true
    try await engine.load(url: source, startPosition: nil, options: options)
    engine.play()
    // HLS 的尺寸由系统异步提供，首帧和实际时钟前进才代表视频在播放。
    let deadline = Date().addingTimeInterval(12)
    while Date() < deadline && (!engine.hasFirstFrameReadyForDisplay || engine.currentTime < 0.5) {
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTAssertTrue(engine.hasFirstFrameReadyForDisplay)
    XCTAssertGreaterThanOrEqual(engine.currentTime, 0.5)
  }

  /// 解析和排序歌词时间戳。
  func testLyricsParserExtractsSortedTimestamps() {
    let raw = """
      [ar:测试歌手]
      [00:12.50]第二句歌词
      [00:05.00]第一句歌词
      [01:02.25]第三句歌词
      """
    let lines = TVLyricsParser.parse(raw)
    XCTAssertEqual(lines.count, 3)
    XCTAssertEqual(lines[0].text, "第一句歌词")
    XCTAssertEqual(lines[0].timeSec, 5.0, accuracy: 0.01)
    XCTAssertEqual(lines[1].text, "第二句歌词")
    XCTAssertEqual(lines[1].timeSec, 12.5, accuracy: 0.01)
    XCTAssertEqual(lines[2].text, "第三句歌词")
    XCTAssertEqual(lines[2].timeSec, 62.25, accuracy: 0.01)
    XCTAssertEqual(TVLyricsParser.activeIndex(in: lines, at: 13.0), 1)
    XCTAssertEqual(TVLyricsParser.activeIndex(in: lines, at: 1.0), nil)
  }

  /// 规范化局域网地址。
  func testServerURLNormalization() {
    XCTAssertEqual(
      TVSessionManager.normalizeServerURL("192.168.1.20:3000/"), "http://192.168.1.20:3000")
    XCTAssertEqual(TVSessionManager.normalizeServerURL("mp.example.com"), "https://mp.example.com")
    XCTAssertEqual(
      TVSessionManager.normalizeServerURL("http://127.0.0.1:3001"), "http://127.0.0.1:3001")
    XCTAssertEqual(TVSessionManager.normalizeServerURL("  "), "")
  }

  /// 统一遥控器显示的数量和时长。
  func testCountAndDurationFormatting() {
    XCTAssertEqual(TVFormatters.count(1284), "1,284")
    XCTAssertEqual(TVFormatters.count(42), "42")
    XCTAssertEqual(TVFormatters.duration(seconds: 75), "01:15")
    XCTAssertEqual(TVFormatters.duration(seconds: 3725), "1:02:05")
  }

  /// 验证 Apple TV 播放生命周期映射到后端进度接口的状态与媒体服务器事件。
  func testPlaybackProgressEventMappingMatchesBackendContract() {
    XCTAssertEqual(TVPlaybackProgressState.state(for: "started"), "started")
    XCTAssertEqual(TVPlaybackProgressState.eventName(for: "started"), "Start")
    XCTAssertEqual(TVPlaybackProgressState.state(for: "playing"), "playing")
    XCTAssertEqual(TVPlaybackProgressState.eventName(for: "playing"), "TimeUpdate")
    XCTAssertEqual(TVPlaybackProgressState.state(for: "resumed"), "playing")
    XCTAssertEqual(TVPlaybackProgressState.eventName(for: "resumed"), "Unpause")
    XCTAssertEqual(TVPlaybackProgressState.state(for: "paused"), "paused")
    XCTAssertEqual(TVPlaybackProgressState.eventName(for: "paused"), "Pause")
    XCTAssertEqual(TVPlaybackProgressState.state(for: "stopped"), "stopped")
    XCTAssertEqual(TVPlaybackProgressState.eventName(for: "stopped"), "Stop")
  }

  /// V3 明确标为章节的同名条目必须保留，自动预览不依赖显示文字。
  func testExplicitPreviewOnlyPreservesRealChapters() throws {
    let info = try JSONDecoder().decode(
      TVStreamInfoDTO.self,
      from: Data(
        """
        {"server_type":"local","chapters":[
          {"start_ms":0,"title":"预览 0 分钟","preview_only":false},
          {"start_ms":60000,"title":"自动采样","preview_only":true,
           "image_url":"/api/v1/mediaserver/chapter-image?index=1"},
          {"start_ms":120000,"title":"预览 2 分钟","preview_only":null}]}
        """.utf8))
    XCTAssertEqual(info.navigationChapters.map(\.startMs), [0])
    let address = try ServerAddress("https://example.org")
    XCTAssertEqual(info.previewImageURL(at: 60_000, address: address)?.query, "index=1")
  }

  /// 无序预览点仅在拖动时取最近的同源图片，并让真实章节和播放器内置章节正常接管。
  func testPreviewPointsStayOutOfChapterNavigation() throws {
    let data = Data(
      """
      {"server_type":"local","chapters":[
       {"start_ms":93000,"title":"预览 1 分钟",
        "image_url":"http://example.org/api/v1/mediaserver/chapter-image?index=1"},
       {"start_ms":0,"title":"预览 0 分钟",
        "image_url":"/api/v1/mediaserver/chapter-image?index=0"},
       {"start_ms":186000,"title":"预览 3 分钟","image_url":"https://other.example.org/other"}]}
      """.utf8)
    let info = try JSONDecoder().decode(TVStreamInfoDTO.self, from: data)
    XCTAssertTrue(info.navigationChapters.isEmpty)
    let address = try ServerAddress("https://example.org/mp")
    let initial = info.previewImageURL(at: 92_999, address: address)
    XCTAssertEqual(initial?.path, "/mp/api/v1/mediaserver/chapter-image")
    XCTAssertEqual(initial?.query, "index=0")
    let next = info.previewImageURL(at: 93_000, address: address)
    XCTAssertEqual(next.flatMap(WebOrigin.init(url:)), address.origin)
    XCTAssertEqual(next?.query, "index=1")
    XCTAssertNil(info.previewImageURL(at: 186_000, address: address))
    let mixed = try JSONDecoder().decode(
      TVStreamInfoDTO.self,
      from: Data(
        """
        {"server_type":"local","chapters":[{"start_ms":2000,"title":"正片"},
         {"start_ms":60000,"title":"预览 1 分钟"},{"start_ms":0,"title":"片头"}]}
        """.utf8))
    XCTAssertEqual(mixed.navigationChapters.map(\.startMs), [0, 2000])
  }

  /// 后端当前的外挂字幕字段和毫秒断点必须能同时解码。
  func testStreamInfoDecodesServerSubtitleAndResume() throws {
    let data = Data(
      #"{"resume_position_ms":8050,"subtitles":[{"subtitle_id":"中文.srt","title":"中文","language":"zh","url":"/api/v1/mediaserver/subtitle"}]}"#
        .utf8)
    let dto = try JSONDecoder().decode(TVStreamInfoDTO.self, from: data)
    XCTAssertEqual(dto.resumeSeconds(fallbackMs: 2000), 8.05, accuracy: 0.001)
    XCTAssertEqual(dto.subtitles?.first?.id, "中文.srt")
    XCTAssertEqual(dto.subtitles?.first?.label, "中文")
    let routes = Data(
      #"{"playback_routes":[{"kind":"server_lan","url":"http://192.168.1.2/video","probe_url":"http://192.168.1.2/public"},{"kind":"mp_proxy","url":"http://localhost/stream","requires_same_origin_auth":true}]}"#
        .utf8)
    let routeInfo = try JSONDecoder().decode(TVStreamInfoDTO.self, from: routes)
    XCTAssertEqual(routeInfo.playbackRoutes?.first?.probeUrl, "http://192.168.1.2/public")
    XCTAssertEqual(routeInfo.playbackRoutes?.last?.requiresSameOriginAuth, true)
    let zero = try JSONDecoder().decode(
      TVStreamInfoDTO.self, from: Data(#"{"resume_position_ms":0}"#.utf8))
    XCTAssertEqual(zero.resumeSeconds(fallbackMs: 2000), 0)
  }

  /// 服务端游标优先，旧服务端保留原始偏移兼容并拒绝重复游标。
  func testLibraryBrowseCursorUsesRawOffset() throws {
    let decoder = JSONDecoder()
    let current = try decoder.decode(
      TVMediaServerBrowsePayloadDTO.self,
      from: Data(#"{"items":[],"total_count":80,"next_start_index":45,"has_more":true}"#.utf8))
    XCTAssertEqual(current.nextOffset(after: 42), 45)
    XCTAssertNil(current.nextOffset(after: 45))
    let legacy = try decoder.decode(
      TVMediaServerBrowsePayloadDTO.self,
      from: Data(#"{"items":[],"total":80}"#.utf8))
    XCTAssertNil(legacy.nextOffset(after: 42))
  }

  /// 用模拟器已登录的本机账号运行真实电影播放，默认测试套件不接触媒体库。
  func testLocalBackendMoviePlaybackWhenEnabled() async throws {
    guard ProcessInfo.processInfo.environment["MP_TV_LOCAL_ACCEPTANCE"] == "1" else {
      throw XCTSkip("未启用真实后端验收")
    }
    let address = try XCTUnwrap(TVSessionManager.shared.activeServerAddress)
    XCTAssertEqual(address.url.host, "127.0.0.1")
    guard address.url.host == "127.0.0.1" else { return }
    let api = try XCTUnwrap(TVMediaAPI.current())
    let servers = try await api.fetchMediaServerClients()
    let server = try XCTUnwrap(servers.first { $0.type?.lowercased() == "emby" })
    let libraries = try await api.fetchLibraries(server: server.name)
    let library = try XCTUnwrap(
      libraries.first { ["movie", "movies", "电影"].contains($0.type?.lowercased() ?? "") })
    let page = try await api.browseMediaServer(
      server: server.name, libraryID: library.libraryID, itemType: "Movie", limit: 5)
    let card = try XCTUnwrap(page.items.first)
    guard case .mediaServer(_, let itemID) = card.source else { return XCTFail("没有媒体库条目标识") }
    _ = try await api.fetchMediaServerDetail(server: server.name, itemID: itemID)
    let request = TVPlaybackRequest(
      itemID: itemID, server: server.name, title: card.title,
      subtitle: nil, artworkURL: nil, queue: [], currentIndex: 0, startPositionMs: 0)
    let prefs = TVPreferencesStore.shared
    let oldDirect = prefs.preferServerDirect
    let oldStrm = prefs.preferStrmDirect
    defer {
      prefs.preferServerDirect = oldDirect
      prefs.preferStrmDirect = oldStrm
    }
    prefs.preferStrmDirect = false
    for direct in [true, false] {
      prefs.preferServerDirect = direct
      let controller = TVVideoPlayerController()
      defer { controller.stop() }
      controller.start(request: request)
      let deadline = Date().addingTimeInterval(30)
      while Date() < deadline && controller.errorMessage == nil
        && !(controller.isPlaying && controller.engine?.hasFirstFrameReadyForDisplay == true)
      {
        try await Task.sleep(nanoseconds: 200_000_000)
      }
      XCTAssertNil(controller.errorMessage)
      XCTAssertTrue(controller.isPlaying)
      XCTAssertTrue(controller.engine?.hasFirstFrameReadyForDisplay == true)
      XCTAssertEqual(controller.routeLabel, direct ? "局域网直连" : "后台中转")
      if controller.isPlaying {
        if let track = controller.subtitleTracks.first {
          controller.selectSubtitleTrack(id: track.id)
          XCTAssertEqual(controller.engine?.activeSubtitleTrackIndex, Int(track.id))
          controller.selectSubtitleTrack(id: nil)
          XCTAssertNil(controller.engine?.activeSubtitleTrackIndex)
        }
        if let track = controller.audioTracks.last {
          controller.selectAudioTrack(id: track.id)
          let audioDeadline = Date().addingTimeInterval(3)
          while Date() < audioDeadline && controller.engine?.activeAudioTrackIndex != Int(track.id)
          {
            try await Task.sleep(nanoseconds: 100_000_000)
          }
          XCTAssertEqual(controller.engine?.activeAudioTrackIndex, Int(track.id))
        }
        controller.togglePlayPause()
        XCTAssertFalse(controller.isPlaying)
      }
      controller.stop()
      try await Task.sleep(nanoseconds: 750_000_000)
    }
  }

  func testPairingHTMLContainsEscapedCodeAndToken() {
    let html = TVSessionManager.pairingWebPageHTML(code: "123 - 456", token: "abc123")
    XCTAssertTrue(html.contains("123 - 456"))
    XCTAssertTrue(html.contains("abc123"))
    XCTAssertTrue(html.contains("/pair/submit"))
  }

  func testQRCodeGenerationProducesValidImage() {
    let img = TVSessionManager.generateQRCode(from: "http://192.168.1.20:51234/pair?t=test")
    XCTAssertNotNil(img)
    XCTAssertGreaterThan(img?.size.width ?? 0, 50)
  }

  /// 验证 Apple TV 图片地址严格跟随后端 `GLOBAL_IMAGE_CACHE` 与自定义图源域名，对齐 Web 与其余五端。
  func testImageURLFollowsGlobalImageCacheAndCustomDomains() throws {
    let address = try ServerAddress("https://mp.example.test/sub")
    let disabled = APIImageSettings(
      globalImageCache: false,
      tmdbImageDomain: "tmdb-mirror.example.test",
      bangumiProxyEnable: true,
      bangumiImageDomain: "https://bgm-proxy.example.test"
    )
    let enabled = APIImageSettings(
      globalImageCache: true,
      tmdbImageDomain: "tmdb-mirror.example.test",
      bangumiProxyEnable: true,
      bangumiImageDomain: "https://bgm-proxy.example.test"
    )

    // 关闭全局缓存时：TMDB 公开 HTTPS 直连并应用自定义域名；豆瓣/媒体服务器/Bangumi 代理走 system/img 且 cache=false
    let tmdbDirect = try XCTUnwrap(
      TVMediaAPI.imageURL(raw: "/poster.jpg", maxWidth: 500, address: address, settings: disabled))
    XCTAssertEqual(
      tmdbDirect.absoluteString, "https://tmdb-mirror.example.test/t/p/w500/poster.jpg")

    let doubanOff = try XCTUnwrap(
      TVMediaAPI.imageURL(
        raw: "https://img9.doubanio.com/view/photo/s/p1.jpg", address: address, settings: disabled))
    XCTAssertEqual(doubanOff.path, "/sub/api/v1/system/img/0")
    XCTAssertTrue(doubanOff.query?.contains("cache=false") == true)

    let mediaServerOff = try XCTUnwrap(
      TVMediaAPI.imageURL(
        raw: "http://192.168.1.10:8096/emby/Items/123/Images/Primary",
        maxWidth: 600,
        address: address,
        settings: disabled))
    XCTAssertEqual(mediaServerOff.path, "/sub/api/v1/system/img/0")
    XCTAssertTrue(mediaServerOff.query?.contains("cache=false") == true)
    XCTAssertTrue(mediaServerOff.query?.contains("maxWidth=600") == true)

    let bgmOff = try XCTUnwrap(
      TVMediaAPI.imageURL(
        raw: "https://lain.bgm.tv/pic/cover/l/01.jpg", address: address, settings: disabled))
    XCTAssertEqual(bgmOff.path, "/sub/api/v1/system/img/1")
    XCTAssertTrue(bgmOff.query?.contains("cache=false") == true)
    XCTAssertTrue(bgmOff.query?.contains("bgm-proxy.example.test") == true)

    // 开启全局缓存时：公开外链与豆瓣走 /system/cache/image；媒体服务器与 Bangumi 代理走 /system/img/{0|1} 且 cache=true
    let tmdbCached = try XCTUnwrap(
      TVMediaAPI.imageURL(raw: "/poster.jpg", maxWidth: 960, address: address, settings: enabled))
    XCTAssertEqual(tmdbCached.path, "/sub/api/v1/system/cache/image")
    XCTAssertTrue(tmdbCached.query?.contains("tmdb-mirror.example.test") == true)
    XCTAssertTrue(tmdbCached.query?.contains("w1280") == true)

    let doubanCached = try XCTUnwrap(
      TVMediaAPI.imageURL(
        raw: "https://img9.doubanio.com/view/photo/s/p1.jpg", address: address, settings: enabled))
    XCTAssertEqual(doubanCached.path, "/sub/api/v1/system/cache/image")

    let mediaServerCached = try XCTUnwrap(
      TVMediaAPI.imageURL(
        raw: "http://192.168.1.10:8096/emby/Items/123/Images/Primary",
        maxWidth: 600,
        address: address,
        settings: enabled))
    XCTAssertEqual(mediaServerCached.path, "/sub/api/v1/system/img/0")
    XCTAssertTrue(mediaServerCached.query?.contains("cache=true") == true)
    XCTAssertTrue(mediaServerCached.query?.contains("maxWidth=600") == true)

    let bgmCached = try XCTUnwrap(
      TVMediaAPI.imageURL(
        raw: "https://lain.bgm.tv/pic/cover/l/01.jpg", address: address, settings: enabled))
    XCTAssertEqual(bgmCached.path, "/sub/api/v1/system/img/1")
    XCTAssertTrue(bgmCached.query?.contains("cache=true") == true)

    // 配置刷新后的 URL 升级与直连失败代理回退、缓存拒域直连回退
    let upgraded = TVMediaAPI.upgradedImageURL(for: tmdbDirect, address: address, settings: enabled)
    XCTAssertEqual(upgraded.path, "/sub/api/v1/system/cache/image")

    let proxyFallback = try XCTUnwrap(
      TVMediaAPI.fallbackProxyURL(for: tmdbDirect, address: address, settings: disabled))
    XCTAssertEqual(proxyFallback.path, "/sub/api/v1/system/img/1")
    XCTAssertTrue(proxyFallback.query?.contains("cache=false") == true)

    let directFallback = try XCTUnwrap(
      TVMediaAPI.directFallbackURL(for: tmdbCached, address: address))
    XCTAssertEqual(directFallback.host, "tmdb-mirror.example.test")
    XCTAssertNil(TVMediaAPI.directFallbackURL(for: doubanCached, address: address))

    // `/system/global` 响应解析兼容 envelope 与扁平对象
    let envelopeData = Data(
      #"{"success":true,"data":{"GLOBAL_IMAGE_CACHE":true,"TMDB_IMAGE_DOMAIN":"img.example.test","BANGUMI_PROXY_ENABLE":true,"BANGUMI_IMAGE_DOMAIN":"https://bgm.example.test"}}"#
        .utf8)
    let parsed = TVSessionManager.parseImageSettings(
      from: envelopeData, fallback: APIImageSettings())
    XCTAssertTrue(parsed.globalImageCache)
    XCTAssertEqual(parsed.tmdbImageDomain, "img.example.test")
    XCTAssertTrue(parsed.bangumiProxyEnable)
    XCTAssertEqual(parsed.bangumiImageDomain, "https://bgm.example.test")
  }

  /// 验证 Apple TV 图片磁盘缓存落盘、后台降采样读取与并发在途请求合并去重。
  func testImageCacheDiskPersistenceCoalescingAndCircuitBreaker() async throws {
    let cache = TVImageCache.shared
    cache.removeAll()
    let testURL = try XCTUnwrap(
      URL(string: "https://images.example.test/tv-perf-\(UUID().uuidString).png"))

    // 1. 生成 160x160 合成 PNG，落盘后清空内存缓存并验证从磁盘降采样读回。
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160))
    let synthetic = renderer.image { ctx in
      UIColor.systemIndigo.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
    }
    let pngData = try XCTUnwrap(synthetic.pngData())
    cache.store(synthetic, rawData: pngData, for: testURL)
    XCTAssertNotNil(cache.image(for: testURL))

    // 等待后台落盘完成
    let diskURL = try XCTUnwrap(TVImageCache.diskFileURL(for: testURL))
    for _ in 0..<40 {
      if FileManager.default.fileExists(atPath: diskURL.path) { break }
      try await Task.sleep(for: .milliseconds(25))
    }
    XCTAssertTrue(FileManager.default.fileExists(atPath: diskURL.path))

    let loadedFromDisk = await cache.loadDiskImage(for: testURL, maxPixelSize: 120)
    XCTAssertNotNil(loadedFromDisk)
    let loadedSize = try XCTUnwrap(loadedFromDisk?.size)
    XCTAssertLessThanOrEqual(max(loadedSize.width, loadedSize.height), 121)

    // 2. 并发合并去重：同一 URL 发起 4 次并发请求时底层 loader 仅执行 1 次。
    let dedupURL = try XCTUnwrap(
      URL(string: "https://images.example.test/tv-dedup-\(UUID().uuidString).png"))
    actor LoadCounter {
      var value = 0
      func increment() { value += 1 }
    }
    let counter = LoadCounter()
    async let r1 = cache.coalesce(url: dedupURL) {
      await counter.increment()
      try? await Task.sleep(for: .milliseconds(60))
      return synthetic
    }
    async let r2 = cache.coalesce(url: dedupURL) {
      await counter.increment()
      return synthetic
    }
    async let r3 = cache.coalesce(url: dedupURL) {
      await counter.increment()
      return synthetic
    }
    async let r4 = cache.coalesce(url: dedupURL) {
      await counter.increment()
      return synthetic
    }
    let results = await [r1, r2, r3, r4]
    XCTAssertEqual(results.compactMap { $0 }.count, 4)
    let loadCount = await counter.value
    XCTAssertEqual(loadCount, 1)

    // 3. 按主机直连熔断器：连续失败 2 次后开启 5 分钟代理直达冷却，重置后恢复。
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    cache.resetCircuitBreaker()
    XCTAssertFalse(cache.directHostBreaker.shouldBypassDirect(for: "image.tmdb.org", now: now))
    cache.directHostBreaker.recordFailure(for: "image.tmdb.org", now: now)
    XCTAssertFalse(cache.directHostBreaker.shouldBypassDirect(for: "image.tmdb.org", now: now))
    cache.directHostBreaker.recordFailure(for: "image.tmdb.org", now: now)
    XCTAssertTrue(
      cache.directHostBreaker.shouldBypassDirect(
        for: "image.tmdb.org", now: now.addingTimeInterval(120)))
    cache.resetCircuitBreaker()
    XCTAssertFalse(cache.directHostBreaker.shouldBypassDirect(for: "image.tmdb.org", now: now))

    cache.removeAll()
  }

  /// 验证 Apple TV `fetchMediaServerClients` 的 30 秒短时缓存、并发去重与失效重建，以及顶层数组后台解码。
  func testMediaServerClientsCacheDeduplicatesAndInvalidates() async throws {
    TVMediaAPI.invalidateClientsCache()
    defer { TVMediaAPI.invalidateClientsCache() }

    final class MockClientsProtocol: URLProtocol, @unchecked Sendable {
      nonisolated(unsafe) static var requestCount = 0
      nonisolated(unsafe) static var responseData = Data(
        #"[{"name":"HomeEmby","type":"emby"}]"#.utf8)

      override class func canInit(with request: URLRequest) -> Bool { true }
      override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
      override func startLoading() {
        Self.requestCount += 1
        guard let url = request.url,
          let resp = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])
        else { return }
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseData)
        client?.urlProtocolDidFinishLoading(self)
      }
      override func stopLoading() {}
    }

    MockClientsProtocol.requestCount = 0
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [MockClientsProtocol.self]
    let mockSession = URLSession(configuration: cfg)
    defer { mockSession.invalidateAndCancel() }

    let address = try ServerAddress("https://tv-cache.example.test")
    let api = TVMediaAPI(
      address: address, accessToken: "synthetic.tv.token", accountID: 42, session: mockSession)

    async let c1 = api.fetchMediaServerClients()
    async let c2 = api.fetchMediaServerClients()
    async let c3 = api.fetchMediaServerClients()
    let (r1, r2, r3) = try await (c1, c2, c3)
    XCTAssertEqual(r1.map(\.name), ["HomeEmby"])
    XCTAssertEqual(r2.map(\.name), ["HomeEmby"])
    XCTAssertEqual(r3.map(\.name), ["HomeEmby"])
    XCTAssertEqual(MockClientsProtocol.requestCount, 1)

    // TTL 窗口内再次调用直接命中缓存。
    let cached = try await api.fetchMediaServerClients()
    XCTAssertEqual(cached.map(\.name), ["HomeEmby"])
    XCTAssertEqual(MockClientsProtocol.requestCount, 1)

    // 失效后再次请求重新拉取。
    TVMediaAPI.invalidateClientsCache()
    _ = try await api.fetchMediaServerClients()
    XCTAssertEqual(MockClientsProtocol.requestCount, 2)
  }

  /// 验证 Top Shelf 本地图片缓存命中 `file://` 回写、未命中回退远程 URL、格式识别与过期文件清理。
  func testTopShelfSnapshotUsesLocalCachedImageAndPrunesStaleFiles() throws {
    let cachesRoot = try XCTUnwrap(
      FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
    let dir = cachesRoot.appendingPathComponent(
      "MoviePilotTVTopShelfTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cachedRemote = try XCTUnwrap(URL(string: "https://nas.example.test/api/v1/system/img/0?id=1"))
    let uncachedRemote = try XCTUnwrap(URL(string: "https://nas.example.test/api/v1/system/img/0?id=2"))

    // 1. 生成合成 PNG，验证魔数格式判断并写入缓存目录。
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
    let synthetic = renderer.image { ctx in
      UIColor.systemPurple.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    }
    let pngData = try XCTUnwrap(synthetic.pngData())
    let normalized = try XCTUnwrap(TVTopShelfStore.normalizedImagePayload(from: pngData))
    XCTAssertEqual(normalized.ext, "png")

    let keptFileName = "\(TVTopShelfStore.imageStem(for: cachedRemote)).\(normalized.ext)"
    let keptFileURL = dir.appendingPathComponent(keptFileName)
    try normalized.data.write(to: keptFileURL)

    let staleFileURL = dir.appendingPathComponent("stale-poster.jpg")
    try Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]).write(to: staleFileURL)

    // 2. 验证存在性查找与快照构建：已缓存条目使用 `file://`，未缓存条目保留远程 URL。
    let foundLocal = try XCTUnwrap(TVTopShelfStore.existingLocalImageURL(for: cachedRemote, in: dir))
    XCTAssertEqual(foundLocal.lastPathComponent, keptFileName)
    XCTAssertNil(TVTopShelfStore.existingLocalImageURL(for: uncachedRemote, in: dir))

    let rawCW = [
      TVTopShelfItemSnapshot(
        id: "1", title: "已缓存影片", subtitle: "继续观看",
        imageURL: cachedRemote.absoluteString, server: "Emby", itemID: "1", progressPercent: 45),
      TVTopShelfItemSnapshot(
        id: "2", title: "未缓存影片", subtitle: nil,
        imageURL: uncachedRemote.absoluteString, server: "Emby", itemID: "2", progressPercent: nil),
    ]
    let snapshot = TVTopShelfStore.buildSnapshot(
      continueWatching: rawCW,
      latest: [],
      localURLByRemoteString: [cachedRemote.absoluteString: foundLocal]
    )
    XCTAssertEqual(snapshot.continueWatching[0].imageURL, foundLocal.absoluteString)
    XCTAssertTrue(snapshot.continueWatching[0].imageURL?.hasPrefix("file://") == true)
    XCTAssertEqual(snapshot.continueWatching[1].imageURL, uncachedRemote.absoluteString)

    // 3. 过期图片文件必须被清理，当前引用的文件保留。
    TVTopShelfStore.pruneStaleImages(in: dir, keeping: [keptFileName])
    XCTAssertTrue(FileManager.default.fileExists(atPath: keptFileURL.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: staleFileURL.path))
  }

  /// 验证多段分卷影片自动展开为顺序播放队列，单段或旧版响应保持单文件行为。
  func testMultipartQueueExpandsPlayablePartsWithIndependentMediaSources() throws {
    let multipartJSON = """
      {
        "item_id": "movie-1",
        "server": "HomeEmby",
        "item_type": "Movie",
        "title": "指环王：王者无敌",
        "resume_position_ms": 120000,
        "part_count": 2,
        "parts": [
          {"item_id": "movie-1", "index": 0, "name": "CD1", "duration_ms": 5400000, "media_source_id": "src-cd1"},
          {"item_id": "movie-2", "index": 1, "name": "CD2", "duration_ms": 6100000, "media_source_id": "src-cd2"}
        ]
      }
      """
    let detail = try JSONDecoder().decode(
      MediaServerItemDetailDTO.self, from: Data(multipartJSON.utf8))
    let queue = TVPlaybackQueueItem.multipartQueue(
      from: detail,
      title: detail.title,
      fallbackServer: nil,
      artworkURL: "/backdrop.jpg"
    )
    XCTAssertEqual(queue.count, 2)
    XCTAssertEqual(queue[0].itemID, "movie-1")
    XCTAssertEqual(queue[0].mediaSourceID, "src-cd1")
    XCTAssertEqual(queue[0].startPositionMs, 120_000)
    XCTAssertEqual(queue[0].subtitle, "第 1 段 · CD1")
    XCTAssertEqual(queue[1].itemID, "movie-2")
    XCTAssertEqual(queue[1].mediaSourceID, "src-cd2")
    XCTAssertEqual(queue[1].startPositionMs, 0)
    XCTAssertEqual(queue[1].subtitle, "第 2 段 · CD2")
    XCTAssertEqual(queue[0].partGroupID, queue[1].partGroupID)

    let singleJSON = #"{"item_id":"single-1","item_type":"Movie","title":"单段影片"}"#
    let singleDetail = try JSONDecoder().decode(
      MediaServerItemDetailDTO.self, from: Data(singleJSON.utf8))
    XCTAssertTrue(
      TVPlaybackQueueItem.multipartQueue(
        from: singleDetail, title: singleDetail.title, fallbackServer: "Emby", artworkURL: nil
      ).isEmpty
    )
  }

  /// 验证音乐专辑曲目映射为 `TVMusicTrack` 队列时保留艺人、封面、时长与可播放标记。
  func testAlbumTracksMappingToMusicQueue() throws {
    let items = [
      MediaServerBrowseItemDTO(
        itemId: "track-1",
        server: "Navidrome",
        itemType: "Audio",
        title: "第一首歌",
        artist: "独立艺人",
        album: "测试专辑",
        durationMs: 215_000,
        poster: "/track1.jpg",
        trackNumber: 1
      ),
      MediaServerBrowseItemDTO(
        itemId: "track-2",
        server: nil,
        itemType: "Audio",
        title: "第二首歌",
        durationMs: 180_000,
        trackNumber: 2
      ),
    ]
    let tracks = TVMusicTrackMapper.mapAlbumTracks(
      items,
      albumTitle: "默认专辑",
      fallbackArtist: "专辑歌手",
      fallbackCoverURL: "/album.jpg",
      fallbackServer: "Navidrome"
    )
    XCTAssertEqual(tracks.count, 2)
    XCTAssertEqual(tracks[0].id, "track-1")
    XCTAssertEqual(tracks[0].artist, "独立艺人")
    XCTAssertEqual(tracks[0].album, "测试专辑")
    XCTAssertEqual(tracks[0].coverURL, "/track1.jpg")
    XCTAssertEqual(tracks[0].durationSec, 215)
    XCTAssertEqual(tracks[0].streamServer, "Navidrome")
    XCTAssertTrue(tracks[0].isPlayable)

    XCTAssertEqual(tracks[1].artist, "专辑歌手")
    XCTAssertEqual(tracks[1].album, "默认专辑")
    XCTAssertEqual(tracks[1].coverURL, "/album.jpg")
    XCTAssertEqual(tracks[1].streamServer, "Navidrome")
  }

  /// 验证配对载荷 Cloudflare Access 令牌解析，以及跨源重定向自动剥离敏感认证头。
  func testCloudflareAccessPairingTokenAndCrossOriginRedirectSanitization() throws {
    XCTAssertEqual(
      TVSessionManager.parsePairingCloudflareToken(from: ["cf-access-token": "  cf-tok-1  "]),
      "cf-tok-1"
    )
    XCTAssertEqual(
      TVSessionManager.parsePairingCloudflareToken(from: ["cf_access_token": "cf-tok-2"]),
      "cf-tok-2"
    )
    XCTAssertNil(TVSessionManager.parsePairingCloudflareToken(from: ["cf-access-token": "   "]))

    let originURL = try XCTUnwrap(URL(string: "https://mp.example.test/api/v1/system/img/0"))
    let sameOriginNext = try XCTUnwrap(URL(string: "https://mp.example.test/api/v1/system/img/1"))
    let crossOriginNext = try XCTUnwrap(URL(string: "https://cdn.other.test/poster.jpg"))

    var sameReq = URLRequest(url: sameOriginNext)
    sameReq.setValue("Bearer tok", forHTTPHeaderField: "Authorization")
    sameReq.setValue("sid=1", forHTTPHeaderField: "Cookie")
    sameReq.setValue("cf-tok-1", forHTTPHeaderField: "cf-access-token")
    let keptSame = TVInsecureTLSDelegate.sanitizedRedirectRequest(
      from: originURL, redirectRequest: sameReq)
    XCTAssertEqual(keptSame.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
    XCTAssertEqual(keptSame.value(forHTTPHeaderField: "Cookie"), "sid=1")
    XCTAssertEqual(keptSame.value(forHTTPHeaderField: "cf-access-token"), "cf-tok-1")

    var crossReq = URLRequest(url: crossOriginNext)
    crossReq.setValue("Bearer tok", forHTTPHeaderField: "Authorization")
    crossReq.setValue("sid=1", forHTTPHeaderField: "Cookie")
    crossReq.setValue("cf-tok-1", forHTTPHeaderField: "cf-access-token")
    let strippedCross = TVInsecureTLSDelegate.sanitizedRedirectRequest(
      from: originURL, redirectRequest: crossReq)
    XCTAssertNil(strippedCross.value(forHTTPHeaderField: "Authorization"))
    XCTAssertNil(strippedCross.value(forHTTPHeaderField: "Cookie"))
    XCTAssertNil(strippedCross.value(forHTTPHeaderField: "cf-access-token"))
  }

  /// 验证 5 档网络预读缓冲映射与旧版键值兼容。
  func testReadAheadProfileMappingAndCompatibility() {
    XCTAssertEqual(PlaybackReadAheadProfile.fromStored(nil), .automatic)
    XCTAssertEqual(PlaybackReadAheadProfile.fromStored("standard"), .automatic)
    XCTAssertEqual(PlaybackReadAheadProfile.fromStored("large"), .fiveMinutes)
    XCTAssertEqual(PlaybackReadAheadProfile.fromStored("1m").forwardBufferSegments, 15)
    XCTAssertEqual(PlaybackReadAheadProfile.fromStored("5m").forwardBufferSegments, 75)
    XCTAssertEqual(PlaybackReadAheadProfile.fromStored("10m").forwardBufferSegments, 150)
    XCTAssertEqual(PlaybackReadAheadProfile.fromStored("max").forwardBufferSegments, .max)
  }

  /// 验证显示模式切换门控与慢源卡顿 60 秒滑动窗口判定。
  func testDisplayModeGateAndSlowSourceMonitor() {
    XCTAssertFalse(TVDisplayModeGate.canRevealVideo(hasFirstFrame: false, isAwaitingDisplaySwitch: false))
    XCTAssertFalse(TVDisplayModeGate.canRevealVideo(hasFirstFrame: true, isAwaitingDisplaySwitch: true))
    XCTAssertTrue(TVDisplayModeGate.canRevealVideo(hasFirstFrame: true, isAwaitingDisplaySwitch: false))

    var monitor = TVSlowSourceMonitor()
    // 首帧前与拖动保护期不计卡顿
    XCTAssertFalse(
      monitor.record(now: 10, hasFirstFrame: false, isRebuffering: true, isReconnecting: false, isSeeking: false))
    monitor.noteUserSeek(at: 10)
    XCTAssertFalse(
      monitor.record(now: 12, hasFirstFrame: true, isRebuffering: true, isReconnecting: false, isSeeking: false))
    // 60 秒内出现 3 次独立卡顿触发一次温和提示，随后不再重复触发
    XCTAssertFalse(
      monitor.record(now: 20, hasFirstFrame: true, isRebuffering: true, isReconnecting: false, isSeeking: false))
    XCTAssertFalse(
      monitor.record(now: 22, hasFirstFrame: true, isRebuffering: false, isReconnecting: false, isSeeking: false))
    XCTAssertFalse(
      monitor.record(now: 30, hasFirstFrame: true, isRebuffering: true, isReconnecting: false, isSeeking: false))
    XCTAssertFalse(
      monitor.record(now: 32, hasFirstFrame: true, isRebuffering: false, isReconnecting: false, isSeeking: false))
    XCTAssertTrue(
      monitor.record(now: 40, hasFirstFrame: true, isRebuffering: true, isReconnecting: false, isSeeking: false))
    XCTAssertFalse(
      monitor.record(now: 45, hasFirstFrame: true, isRebuffering: true, isReconnecting: false, isSeeking: false))
  }

  /// 验证花絮/预告片识别与多版本首帧前自动回退排序。
  func testPlaybackVersionPolicyExtrasAndFallbackOrder() throws {
    XCTAssertTrue(
      TVPlaybackVersionPolicy.isLikelyExtra(
        name: "Official Trailer 4K", durationMs: 120_000, referenceDurationMs: 7_200_000))
    XCTAssertFalse(
      TVPlaybackVersionPolicy.isLikelyExtra(
        name: "2160p Remux HDR", durationMs: 7_180_000, referenceDurationMs: 7_200_000))

    let raw = """
      [
        {"id":"v-extra","name":"预告片 Sample","duration_ms":90000,"streams":[]},
        {"id":"v-4k","name":"4K DV Remux","duration_ms":7200000,"streams":[]},
        {"id":"v-1080","name":"1080p SDR","duration_ms":7195000,"streams":[]}
      ]
      """
    let sources = try JSONDecoder().decode([MediaServerSourceDTO].self, from: Data(raw.utf8))
    let ordered = TVPlaybackVersionPolicy.fallbackOrder(sources: sources, primaryID: "v-4k")
    XCTAssertEqual(ordered.map(\.id), ["v-4k", "v-1080", "v-extra"])
  }

  /// 验证按剧集跳过策略评估与双击 ⏯ 计时窗口（含 500ms 宽限期）。
  func testSeriesSkipStoreAndDoublePressWindow() {
    XCTAssertEqual(
      TVSeriesSkipStore.evaluate(policy: .afterFirst, hasCompletedFirstEpisode: false, isOutro: false),
      .promptManual)
    XCTAssertEqual(
      TVSeriesSkipStore.evaluate(policy: .afterFirst, hasCompletedFirstEpisode: true, isOutro: false),
      .autoSkip)
    XCTAssertEqual(
      TVSeriesSkipStore.evaluate(policy: .alwaysAuto, hasCompletedFirstEpisode: false, isOutro: false),
      .autoSkip)
    XCTAssertEqual(
      TVSeriesSkipStore.evaluate(policy: .off, hasCompletedFirstEpisode: true, isOutro: false),
      .ignore)

    var window = TVPlayPauseDoublePressWindow()
    window.show(at: 100.0)
    XCTAssertTrue(window.isVisible(at: 104.8))
    XCTAssertFalse(window.isVisible(at: 105.2))
    XCTAssertTrue(window.isArmed(at: 105.3))
    XCTAssertFalse(window.registerPress(at: 104.9))
    XCTAssertTrue(window.registerPress(at: 105.3))
    XCTAssertFalse(window.isArmed(at: 105.4))
  }

  /// 验证蓝光多集原盘 Play-All 识别与按目标单集时长精准匹配。
  func testBluRayEpisodeMatcherPlayAllAndDurationRanking() {
    let ep1Clip = TVBluRayEpisodeMatcher.ClipSignature(clipID: "00001", inTicks: 0, outTicks: 45_000 * 2700)
    let ep2Clip = TVBluRayEpisodeMatcher.ClipSignature(clipID: "00002", inTicks: 0, outTicks: 45_000 * 2820)
    let ep3Clip = TVBluRayEpisodeMatcher.ClipSignature(clipID: "00003", inTicks: 0, outTicks: 45_000 * 2640)
    let titles: [TVBluRayEpisodeMatcher.CandidateTitle] = [
      .init(id: 0, playlist: "00800.mpls", durationSeconds: 8160, clips: [ep1Clip, ep2Clip, ep3Clip]),
      .init(id: 1, playlist: "00801.mpls", durationSeconds: 2700, clips: [ep1Clip]),
      .init(id: 2, playlist: "00802.mpls", durationSeconds: 2820, clips: [ep2Clip]),
      .init(id: 3, playlist: "00803.mpls", durationSeconds: 2640, clips: [ep3Clip]),
    ]
    XCTAssertEqual(TVBluRayEpisodeMatcher.playAllTitleIDs(in: titles), [0])
    XCTAssertEqual(
      TVBluRayEpisodeMatcher.bestTitleID(in: titles, targetDurationSeconds: 2815),
      2)
  }

  /// 验证分层本地搜索补全索引的位掩码过滤、权重排序与去重。
  func testSearchSuggestionIndexBitmaskAndTierRanking() {
    let index = TVSearchSuggestionIndex()
    let libCard = TVMediaCard(
      id: "ms:emby:1", title: "星际穿越", subtitle: nil, overview: nil, year: "2014", rating: 9.4,
      posterURL: nil, backdropURL: nil, itemType: "电影", progressPercent: nil, isPlayed: false,
      isFavorite: false, isInLibrary: true, source: .mediaServer(server: "Emby", itemID: "1"),
      tmdbID: 157336, seasonNumber: nil, episodeNumber: nil, seriesName: nil)
    let discCard = TVMediaCard(
      id: "disc:tmdb:2", title: "星际迷航", subtitle: nil, overview: nil, year: "2009", rating: 8.1,
      posterURL: nil, backdropURL: nil, itemType: "电影", progressPercent: nil, isPlayed: false,
      isFavorite: false, isInLibrary: false,
      source: .discover(mediaSource: "themoviedb", mediaID: "2", mediaType: "电影"),
      tmdbID: 13475, seasonNumber: nil, episodeNumber: nil, seriesName: nil)
    index.ingest(cards: [discCard], tier: .discovery)
    index.ingest(cards: [libCard], tier: .library)
    index.ingestHistory(["星际"])

    let results = index.suggestions(for: "星际", limit: 5)
    XCTAssertEqual(results.map(\.title), ["星际", "星际穿越", "星际迷航"])
    XCTAssertTrue(results[1].isInLibrary)
    XCTAssertTrue(index.suggestions(for: "不存在词", limit: 5).isEmpty)
  }

  /// 验证固定像素外扩几何、长文分段阅读切分以及日志凭据脱敏与安全令牌。
  func testFocusGeometryAndReadingChunkerAndLogScrubbing() {
    let posterScale = TVFocusGeometry.fixedExpansionScale(
      for: CGSize(width: 240, height: 360), expandPoints: 14)
    let wideScale = TVFocusGeometry.fixedExpansionScale(
      for: CGSize(width: 410, height: 230), expandPoints: 14)
    XCTAssertGreaterThan(posterScale, wideScale)
    XCTAssertLessThanOrEqual(posterScale, 1.12)

    let longText = String(repeating: "这是一段用于测试客厅大屏分段阅读效果的剧情简介。", count: 25)
    let chunks = TVReadingChunker.chunks(from: longText, maxCharactersPerChunk: 140)
    XCTAssertGreaterThan(chunks.count, 2)
    XCTAssertTrue(chunks.allSatisfy { $0.count <= 150 })

    let scrubbed = TVPlaybackLogStore.scrub(
      "GET /stream?token=secret12345&api_key=abc999 Authorization: Bearer mySecretJwt")
    XCTAssertFalse(scrubbed.contains("secret12345"))
    XCTAssertFalse(scrubbed.contains("abc999"))
    XCTAssertFalse(scrubbed.contains("mySecretJwt"))

    let token = TVLogExportServer.generateToken(length: 8)
    XCTAssertEqual(token.count, 8)
    XCTAssertFalse(token.contains("0"))
    XCTAssertFalse(token.contains("O"))
    XCTAssertFalse(token.contains("1"))
    XCTAssertFalse(token.contains("I"))
  }
}
