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
