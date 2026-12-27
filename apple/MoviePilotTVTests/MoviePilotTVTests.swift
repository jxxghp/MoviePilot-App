import XCTest
@testable import MoviePilotTV

@MainActor
final class MoviePilotTVTests: XCTestCase {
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
