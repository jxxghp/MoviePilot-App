@preconcurrency import AVFoundation
import Foundation
import MoviePilotSession
import XCTest

@testable import MoviePilot

/// 用真实 AVPlayer 和本机 HTTP Range 流验证插件音频的结束事件。
@MainActor
final class PluginNativeAudioTests: XCTestCase {
  /// 第一份响应只含前半段音频，播放器重新读取后应播完整首且只通知一次结束。
  func testShortStreamRecoversBeforeReportingCompletion() async throws {
    try await verifyShortStream(recovers: true)
  }

  /// 音频一直不完整时暂停原曲，恢复出流后手动继续仍沿用原来的播放身份。
  func testRepeatedShortStreamPausesAndCanResumeManually() async throws {
    try await verifyShortStream(recovers: false)
  }

  /// 通过正式 SDK 分发方法播放，检查进度和终态来自原来的播放请求。
  private func verifyShortStream(recovers: Bool) async throws {
    continueAfterFailure = false
    let upstream = try XCTUnwrap(URL(string: "https://plugin-audio.example.test/fixture.wav"))
    let options = URLSessionConfiguration.ephemeral
    options.protocolClasses = [PluginAudioRangeFixture.self]
    PluginAudioRangeFixture.setComplete(false)
    let proxy = try LoopbackAuthProxy(target: upstream, configuration: options)
    let loopback = try proxy.start()
    var playbackID: String?
    var resumedID: String?
    var endedIDs: [String] = []
    var pausedPosition: Int?
    var stoppedEarly = false
    let terminal = expectation(description: "播放完成或停在仍可重试的位置")
    let resumed = recovers ? nil : expectation(description: "手动继续后播到曲尾")
    var fulfilled = false
    let service = PluginNativeCapabilitiesService(
      urlSession: URLSession(configuration: .ephemeral),
      sendResponse: { requestID, ok, data, _ in
        XCTAssertTrue(ok)
        if requestID == "start" { playbackID = data?["playbackId"] as? String }
        if requestID == "resume" { resumedID = data?["playbackId"] as? String }
      },
      sendDeviceEvent: { name, data in
        if name == "audio.play.progress", recovers,
          let position = data["positionMs"] as? Int, position >= 1_500
        {
          // 当前响应已经完整交付前半段，后续重新打开相同地址时返回全曲。
          PluginAudioRangeFixture.setComplete(true)
        }
        if name == "audio.play.ended", let id = data["playbackId"] as? String {
          endedIDs.append(id)
          stoppedEarly = (data["durationMs"] as? Int ?? 0) < 8_500
          if !fulfilled {
            fulfilled = true
            terminal.fulfill()
          } else if endedIDs.count == 1 {
            resumed?.fulfill()
          }
        }
        if name == "audio.play.error", data["code"] as? String == "AUDIO_INTERRUPTED",
          !fulfilled
        {
          fulfilled = true
          terminal.fulfill()
        }
        if name == "audio.play.state", data["state"] as? String == "paused" {
          pausedPosition = data["positionMs"] as? Int
        }
      }, sessionContextProvider: { nil }, nativeSessionProvider: { nil })
    defer {
      service.cleanup()
      proxy.close()
    }
    service.bindActivePlugin(id: "fixture-audio", name: "音频回归")
    XCTAssertTrue(
      service.handle(
        type: "audio.play", requestId: "start",
        payload: [
          "url": loopback.absoluteString, "durationMs": 9_000, "rate": 2.0,
          "showInStatusBar": false,
        ]))
    await fulfillment(of: [terminal], timeout: 20)
    let id = try XCTUnwrap(playbackID)
    XCTAssertFalse(stoppedEarly, "播放器不得把短流报告成完整曲目")
    if recovers {
      XCTAssertEqual(endedIDs, [id])
      XCTAssertNil(pausedPosition)
    } else {
      XCTAssertTrue(endedIDs.isEmpty)
      XCTAssertEqual(pausedPosition ?? -1, 3_000, accuracy: 650)
      PluginAudioRangeFixture.setComplete(true)
      XCTAssertTrue(service.handle(type: "audio.resume", requestId: "resume", payload: [:]))
      await fulfillment(of: [try XCTUnwrap(resumed)], timeout: 15)
      XCTAssertEqual(resumedID, id)
      XCTAssertEqual(endedIDs, [id])
      XCTAssertFalse(stoppedEarly)
    }
  }
}

/// 只在测试进程提供可精确定位的 3 秒或 9 秒 PCM 音频。
private final class PluginAudioRangeFixture: URLProtocol, @unchecked Sendable {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var complete = false
  private static let partial = wave(seconds: 3)
  private static let full = wave(seconds: 9)

  /// 模拟同一地址恢复出流。
  static func setComplete(_ complete: Bool) {
    lock.withLock { self.complete = complete }
  }

  /// 夹具不会替换其他测试的网络会话。
  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.host == "plugin-audio.example.test"
  }

  /// 保留 AVPlayer 经环回代理传来的范围。
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  /// 为 HEAD、整文件和单个字节范围提供对应响应。
  override func startLoading() {
    guard let url = request.url else { return }
    let data = Self.lock.withLock { Self.complete ? Self.full : Self.partial }
    var headers = [
      "Content-Type": "audio/wav", "Accept-Ranges": "bytes", "Cache-Control": "no-store",
    ]
    let range = request.value(forHTTPHeaderField: "Range")?.dropFirst("bytes=".count)
      .split(separator: "-", omittingEmptySubsequences: false)
    let start = range?.first.flatMap { Int($0) } ?? 0
    let end = min(range?.last.flatMap { Int($0) } ?? data.count - 1, data.count - 1)
    let status = start > end ? 416 : (range == nil ? 200 : 206)
    let body = status == 416 ? Data() : data.subdata(in: start..<(end + 1))
    headers["Content-Length"] = String(body.count)
    if status == 206 { headers["Content-Range"] = "bytes \(start)-\(end)/\(data.count)" }
    if status == 416 { headers["Content-Range"] = "bytes */\(data.count)" }
    guard
      let response = HTTPURLResponse(
        url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
    else { return }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    if request.httpMethod != "HEAD" { client?.urlProtocol(self, didLoad: body) }
    client?.urlProtocolDidFinishLoading(self)
  }

  /// 内存内立即返回，无独立网络连接需要关闭。
  override func stopLoading() {}

  /// 生成 PCM WAV 和可预测的媒体时长，直接交给平台解码器。
  private static func wave(seconds: Int) -> Data {
    let frames = 8_000 * seconds
    let sampleBytes = frames * 2
    var data = Data("RIFF".utf8)
    /// 按 WAV 的小端顺序写入数值。
    func append<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    append(UInt32(sampleBytes + 36))
    data.append(contentsOf: "WAVEfmt ".utf8)
    append(UInt32(16))
    append(UInt16(1))
    append(UInt16(1))
    append(UInt32(8_000))
    append(UInt32(16_000))
    append(UInt16(2))
    append(UInt16(16))
    data.append(contentsOf: "data".utf8)
    append(UInt32(sampleBytes))
    for index in 0..<frames {
      append(Int16(sin(Double(index) * 2 * .pi * 440 / 8_000) * 500))
    }
    return data
  }
}
