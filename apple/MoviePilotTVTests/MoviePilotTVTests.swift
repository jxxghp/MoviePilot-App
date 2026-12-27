import AetherEngine
import MoviePilotCore
import XCTest
@testable import MoviePilotTV

/// 验证电视端播控、媒体解析和遥控器交互依赖的数据。
@MainActor
final class MoviePilotTVTests: XCTestCase {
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

  /// 可选的本地无账号解码回归。用合成视频验证自动与强制软解均能输出首帧。
  func testLocalCodecSamplesWhenEnabled() async throws {
    guard let base = ProcessInfo.processInfo.environment["MP_TV_SAMPLE_URL"],
      let root = URL(string: base), root.host == "127.0.0.1"
    else { throw XCTSkip("未配置本机合成片源") }
    for file in ["avc.mp4", "hevc10.mkv", "mpeg2.ts"] {
      for forceSoftware in [false, true] {
        let engine = try AetherEngine()
        defer { engine.stop() }
        var options = LoadOptions(audioOnly: false)
        options.preferredDecodePath = forceSoftware ? .software : .automatic
        options.autoplay = true
        try await engine.load(url: root.appendingPathComponent(file), startPosition: nil, options: options)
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

  func testServerURLNormalization() {
    XCTAssertEqual(TVSessionManager.normalizeServerURL("192.168.1.20:3000/"), "http://192.168.1.20:3000")
    XCTAssertEqual(TVSessionManager.normalizeServerURL("mp.example.com"), "https://mp.example.com")
    XCTAssertEqual(TVSessionManager.normalizeServerURL("http://127.0.0.1:3001"), "http://127.0.0.1:3001")
    XCTAssertEqual(TVSessionManager.normalizeServerURL("  "), "")
  }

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

  /// 后端当前的外挂字幕字段和毫秒断点必须能同时解码。
  func testStreamInfoDecodesServerSubtitleAndResume() throws {
    let data = Data(#"{"resume_position_ms":8050,"subtitles":[{"subtitle_id":"中文.srt","title":"中文","language":"zh","url":"/api/v1/mediaserver/subtitle"}]}"#.utf8)
    let dto = try JSONDecoder().decode(TVStreamInfoDTO.self, from: data)
    XCTAssertEqual(dto.resumeSeconds(fallbackMs: 2000), 8.05, accuracy: 0.001)
    XCTAssertEqual(dto.subtitles?.first?.id, "中文.srt")
    XCTAssertEqual(dto.subtitles?.first?.label, "中文")
    let routes = Data(#"{"playback_routes":[{"kind":"server_lan","url":"http://192.168.1.2/video","probe_url":"http://192.168.1.2/public"},{"kind":"mp_proxy","url":"http://localhost/stream","requires_same_origin_auth":true}]}"#.utf8)
    let routeInfo = try JSONDecoder().decode(TVStreamInfoDTO.self, from: routes)
    XCTAssertEqual(routeInfo.playbackRoutes?.first?.probeUrl, "http://192.168.1.2/public")
    XCTAssertEqual(routeInfo.playbackRoutes?.last?.requiresSameOriginAuth, true)
    let zero = try JSONDecoder().decode(TVStreamInfoDTO.self, from: Data(#"{"resume_position_ms":0}"#.utf8))
    XCTAssertEqual(zero.resumeSeconds(fallbackMs: 2000), 0)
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
    let library = try XCTUnwrap(libraries.first { ["movie", "movies", "电影"].contains($0.type?.lowercased() ?? "") })
    let page = try await api.browseMediaServer(server: server.name, libraryID: library.libraryID, itemType: "Movie", limit: 5)
    let card = try XCTUnwrap(page.items.first)
    guard case .mediaServer(_, let itemID) = card.source else { return XCTFail("没有媒体库条目标识") }
    _ = try await api.fetchMediaServerDetail(server: server.name, itemID: itemID)
    let request = TVPlaybackRequest(itemID: itemID, server: server.name, title: card.title,
      subtitle: nil, artworkURL: nil, queue: [], currentIndex: 0, startPositionMs: 0)
    let prefs = TVPreferencesStore.shared
    let oldDirect = prefs.preferServerDirect
    let oldStrm = prefs.preferStrmDirect
    defer { prefs.preferServerDirect = oldDirect; prefs.preferStrmDirect = oldStrm }
    prefs.preferStrmDirect = false
    for direct in [true, false] {
      prefs.preferServerDirect = direct
      let controller = TVVideoPlayerController()
      defer { controller.stop() }
      controller.start(request: request)
      let deadline = Date().addingTimeInterval(30)
      while Date() < deadline && controller.errorMessage == nil && !(controller.isPlaying && controller.engine?.hasFirstFrameReadyForDisplay == true) {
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
          while Date() < audioDeadline && controller.engine?.activeAudioTrackIndex != Int(track.id) {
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
}
