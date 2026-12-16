import Foundation
import UIKit
import XCTest
import zlib

@testable import MoviePilot

/// 使用两段无保护的合成原盘验收标题、章节和实际解码。
@MainActor
final class NativeBluRayPlaybackTests: XCTestCase {
  /// 只聚合已授权文件夹内的可用字幕，单个镜像不能隐式读取同目录的文件。
  func testSidecarDiscoveryUsesAuthorizedFolderOnly() throws {
    let files = FileManager.default
    let sandbox = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let disc = sandbox.appendingPathComponent("Disc")
    let subs = disc.appendingPathComponent("字幕")
    defer { try? files.removeItem(at: sandbox) }
    try files.createDirectory(at: subs, withIntermediateDirectories: true)
    let rootSubtitle = disc.appendingPathComponent("Original.srt")
    let nestedSubtitle = subs.appendingPathComponent("繁體.ass")
    let outside = sandbox.appendingPathComponent("Unrelated.srt")
    let bytes = Data("测试字幕".utf8)
    for file in [rootSubtitle, nestedSubtitle, outside] {
      try bytes.write(to: file)
    }
    try files.createSymbolicLink(
      at: subs.appendingPathComponent("外链.srt"), withDestinationURL: outside)
    try files.createSymbolicLink(
      at: disc.appendingPathComponent("subs"), withDestinationURL: sandbox)
    let iso = sandbox.appendingPathComponent("single.iso")
    try bytes.write(to: iso)
    XCTAssertEqual(NativeBluRayDisc.sidecarSubtitles(in: disc), [rootSubtitle, nestedSubtitle])
    XCTAssertTrue(NativeBluRayDisc.sidecarSubtitles(in: iso).isEmpty)
  }

  /// 原盘列表含 4 秒和 8 秒章节，第二章在第二段视频内。
  func testMultiClipDiscPlaysAndSeeksPastTheClipBoundary() async throws {
    continueAfterFailure = false
    let file = try unpackDisc()
    let engine = try AetherPlaybackEngine()
    let subtitle = file.deletingPathExtension().appendingPathExtension("srt")
    try "1\n00:00:07,500 --> 00:00:11,800\n光盘外挂字幕\n".write(
      to: subtitle, atomically: true, encoding: .utf8)
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive })
    let previousWindow = scene.windows.first { $0.isKeyWindow }
    let window = UIWindow(windowScene: scene)
    let presenter = UIViewController()
    window.rootViewController = presenter
    window.makeKeyAndVisible()
    presenter.view.layoutIfNeeded()
    defer {
      let pending = engine.stop()
      Task {
        await pending?.value
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: subtitle)
      }
      window.isHidden = true
      previousWindow?.makeKey()
    }

    let disc = try NativeBluRayDisc.read(file)
    let main = try XCTUnwrap(disc.playlists.first { $0.id == disc.mainPlaylistID })
    XCTAssertEqual(main.durationMs, 12_000)
    XCTAssertEqual(main.chapterPositionsMs, [4_000, 8_000])

    engine.attachVideoContainer(presenter.view)
    engine.load(
      source: EngineMediaSource(
        url: disc.location, bluRayPlaylistID: main.id, bluRayDurationMs: main.durationMs),
      isAudio: false, startPositionMs: 0, autoPlay: true, aspectFill: false, rate: 1,
      subtitle: nil)
    try await waitForPlayback(engine, after: 600, before: 5_000, timeout: .seconds(45))
    XCTAssertEqual(engine.durationMs, 12_000)
    XCTAssertTrue(engine.isSeekable)
    XCTAssertTrue(engine.hasRenderedFrame)
    XCTAssertFalse(engine.audioTracks.isEmpty)

    engine.pause()
    let pausedBy = ContinuousClock.now + .seconds(5)
    while engine.isPlaying, ContinuousClock.now < pausedBy {
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTAssertFalse(engine.isPlaying)
    engine.addExternalSubtitle(fileURL: subtitle)
    engine.seek(toMs: main.chapterPositionsMs[1])
    let seekDeadline = ContinuousClock.now + .seconds(8)
    while abs(engine.currentTimeMs - 8_000) > 1_000, ContinuousClock.now < seekDeadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTAssertEqual(engine.currentTimeMs, 8_000, accuracy: 1_000)
    XCTAssertFalse(engine.isPlaying)
    engine.play()
    try await waitForPlayback(engine, after: 8_300, before: 11_900)
    let overlay = try XCTUnwrap(
      presenter.view.subviews.compactMap { $0 as? AetherSubtitleOverlayView }.first)
    let subtitleDeadline = ContinuousClock.now + .seconds(2)
    while !overlay.subviews.contains(where: { ($0 as? UILabel)?.text == "光盘外挂字幕" }),
      ContinuousClock.now < subtitleDeadline
    {
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTAssertTrue(
      overlay.subviews.contains { ($0 as? UILabel)?.text == "光盘外挂字幕" },
      "应在原盘第二段显示按播放时间标记的外挂字幕")
    let information = engine.samplePlaybackInfo()
    XCTAssertNotNil(information[.videoCodec])
    XCTAssertNotNil(information[.audioCodec])
  }

  /// 等待解码时钟实际前进，排除仅在请求 seek 时写入的目标时间。
  private func waitForPlayback(
    _ engine: AetherPlaybackEngine, after start: Int, before end: Int,
    timeout: Duration = .seconds(15)
  ) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if engine.isPlaying, (start..<end).contains(engine.currentTimeMs), engine.durationMs > 0 {
        return
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTFail("未到达光盘播放区间 \(start)..<\(end)，当前 \(engine.currentTimeMs)，总时长 \(engine.durationMs)")
  }

  /// 解压测试包内由 FFmpeg 和 tsMuxeR 生成的 12 秒 H.264/AC-3 合成光盘。
  private func unpackDisc() throws -> URL {
    let asset = try XCTUnwrap(
      Bundle(for: Self.self).url(forResource: "TwoClips", withExtension: "iso.gz"))
    let handle = try XCTUnwrap(gzopen(asset.path, "rb"))
    defer { gzclose(handle) }
    var data = Data()
    var bytes = [UInt8](repeating: 0, count: 65_536)
    let blockSize = UInt32(bytes.count)
    while true {
      let count = bytes.withUnsafeMutableBytes { gzread(handle, $0.baseAddress, blockSize) }
      guard count >= 0, data.count < 8 * 1024 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
      if count == 0 { break }
      data.append(contentsOf: bytes.prefix(Int(count)))
    }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .appendingPathExtension("iso")
    try data.write(to: file, options: .atomic)
    return file
  }
}
