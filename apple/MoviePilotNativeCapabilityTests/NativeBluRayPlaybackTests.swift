import AetherEngine
import Foundation
import MoviePilotCore
import Network
import UIKit
import XCTest
import zlib

@testable import MoviePilot

/// 使用两段无保护的合成原盘验收标题、章节和实际解码。
@MainActor
final class NativeBluRayPlaybackTests: XCTestCase {
  /// 管理员关停本地服务后仍保留分库，旧版服务不要求额外开关。
  func testLocalLibrarySwitchAndLegacySnapshot() throws {
    let json =
      #"{"revision":"r1","members":{},"folders":[{"id":"a","name":"家庭","root":"/film","users":[],"merge_group":"","convert":false,"allowed_ratings":{}}]}"#
    let decoder = JSONDecoder()
    let legacy = try decoder.decode(LocalFolderSnapshot.self, from: Data(json.utf8))
    XCTAssertTrue(legacy.active)
    let disabled = try decoder.decode(
      LocalFolderSnapshot.self, from: Data((#"{"enabled":false,"# + json.dropFirst()).utf8))
    XCTAssertFalse(disabled.active)
    XCTAssertEqual(disabled.folders.first?.root, "/film")
    let empty = try decoder.decode(
      LocalFolderSnapshot.self,
      from: Data(#"{"enabled":true,"revision":"r2","members":{},"folders":[]}"#.utf8))
    XCTAssertFalse(empty.active)
    let command = try JSONSerialization.jsonObject(with: empty.switchBody(enabled: false))
    let fields = try XCTUnwrap(command as? [String: Any])
    XCTAssertEqual(fields.count, 3)
    XCTAssertEqual(fields["enabled"] as? Bool, false)
    XCTAssertEqual(fields["revision"] as? String, "r2")
    XCTAssertEqual(fields["action"] as? String, "set_enabled")
  }

  /// 使用独立模拟实例和合成成员，验证客户端固定账号，并在重建后消费旧会话拒绝回执。
  func testOfflinePlaybackOwnership() async throws {
    let address = try ServerAddress("https://example.invalid/\(UUID().uuidString)")
    let key = PlaybackQueueScope.storageKey(address: address, accountID: 7) + ".local"
    defer { UserDefaults.standard.removeObject(forKey: key) }
    let client = MediaPlaybackClient(address: address, accessToken: "fixture", accountID: 7)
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

  /// 同名真实章节通过反代重绑后仍能导航。新采样点不依赖标题，空标记兼容旧清单。
  func testExplicitPreviewOnlyPreservesRealChapters() throws {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let manifest = try decoder.decode(
      MediaPlaybackManifest.self,
      from: Data(
        """
        {"item_id":"a","server_type":"local","title":"A","content_url":"https://example.org/file",
         "chapters":[{"start_ms":0,"title":"预览 0 分钟","preview_only":false},
          {"start_ms":60000,"title":"自动采样","preview_only":true,
           "image_url":"http://example.org/api/v1/mediaserver/chapter-image?index=1"},
          {"start_ms":120000,"title":"预览 2 分钟","preview_only":null}]}
        """.utf8))
    let rebased = try manifest.rebased(for: ServerAddress("https://example.org/mp"))
    XCTAssertEqual(rebased.navigationChapters.map(\.startMs), [0])
    XCTAssertEqual(rebased.previewImageURL(at: 60_000)?.query, "index=1")
  }

  /// 只有预览图时让出上下集控制，同时保留切换反代地址后的拖动预览。
  func testPreviewPointsStayOutOfChapterNavigation() throws {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let manifest = try decoder.decode(
      MediaPlaybackManifest.self,
      from: Data(
        """
        {"item_id":"a","server_type":"local","title":"A","content_url":"https://example.org/file",
         "chapters":[{"start_ms":93000,"title":"预览 1 分钟",
          "image_url":"http://example.org/api/v1/mediaserver/chapter-image?index=1"},
          {"start_ms":0,"title":"预览 0 分钟",
          "image_url":"http://example.org/api/v1/mediaserver/chapter-image?index=0"}]}
        """.utf8))
    XCTAssertTrue(manifest.navigationChapters.isEmpty)
    let rebased = try manifest.rebased(for: ServerAddress("https://example.org/mp"))
    XCTAssertTrue(rebased.navigationChapters.isEmpty)
    XCTAssertEqual(rebased.previewImageURL(at: 92_999)?.query, "index=0")
    XCTAssertEqual(rebased.previewImageURL(at: 93_000)?.query, "index=1")
    XCTAssertEqual(
      rebased.previewImageURL(at: 93_000)?.path, "/mp/api/v1/mediaserver/chapter-image")
    let actual = PlaybackChapter(startMs: 120_000, title: "正片", imageUrl: nil)
    let mixed = MediaPlaybackManifest(
      itemId: "a", server: nil, serverType: "local", title: "A", contentUrl: manifest.contentUrl,
      mediaType: "video", artist: nil, album: nil, subtitles: [],
      chapters: manifest.chapters + [actual], lyricsUrl: nil)
    XCTAssertEqual(mixed.navigationChapters, [actual])
  }

  /// 使用独立的本机测试源验证无扩展名自适应与烧录 HLS 清单经授权代理实际出画。
  func testLocalAdaptiveAndBurnedHLSPlayback() async throws {
    let disc = try unpackDisc()
    defer { try? FileManager.default.removeItem(at: disc) }
    let segment = try NativeHLSFixture.transportStream(from: disc)
    let (listener, root) = try await NativeHLSFixture.start(segment: segment)
    defer { listener.cancel() }
    let id = String(repeating: "d", count: 32)
    for profile in ["auto", "burn0123456789ab"] {
      let url = try XCTUnwrap(
        URL(
          string:
            "stream?itemid=\(id)&server=MoviePilot+Local&media_source_id=\(id)_\(profile)",
          relativeTo: root)?.absoluteURL)
      let engine = try AetherPlaybackEngine()
      let view = UIView(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
      engine.attachVideoContainer(view)
      engine.load(
        source: EngineMediaSource(url: url, headers: ["X-MP-Sample": "1"]), isAudio: false,
        startPositionMs: 0, autoPlay: true, aspectFill: false, rate: 1, subtitle: nil)
      let deadline = Date().addingTimeInterval(15)
      while Date() < deadline && (!engine.hasRenderedFrame || engine.currentTimeMs < 500) {
        try await Task.sleep(for: .milliseconds(100))
      }
      XCTAssertTrue(engine.hasRenderedFrame, profile)
      XCTAssertGreaterThanOrEqual(engine.currentTimeMs, 500, profile)
      let lease = try JSONDecoder().decode(
        LocalPlaybackLease.self, from: Data(#"{"state":"playing","remaining_ms":250}"#.utf8))
      let offline = try XCTUnwrap(URL(string: "http://127.0.0.1:1/playback"))
      var stopped = false
      let control = LocalPlaybackControl(
        request: URLRequest(url: offline), session: .shared,
        position: { engine.currentTimeMs },
        terminate: { _ in
          engine.stop()
          stopped = true
        })
      XCTAssertTrue(control.start(lease))
      try await Task.sleep(for: .milliseconds(500))
      XCTAssertTrue(stopped)
      XCTAssertFalse(engine.wantsPlayback)
      XCTAssertFalse(engine.isReady)
      XCTAssertTrue(view.subviews.isEmpty)
    }
  }

  /// 直连指向带签名的镜像时，即使选了无后缀的代理线路也保留镜像类型。
  func testStrmDiscHintIsIndependentOfRoute() throws {
    let manifest = try JSONDecoder().decode(
      MediaPlaybackManifest.self,
      from: Data(
        """
        {"itemId":"1","title":"Test","contentUrl":"https://example.test/stream",
         "fileName":"film.strm","strmUrl":"https://media.test/film.ISO?sig=x|User-Agent=demo"}
        """.utf8))
    XCTAssertTrue(manifest.isISOImage)
    XCTAssertTrue(manifest.isStreamPointer)
    let direct = try XCTUnwrap(manifest.strmUrl)
    XCTAssertEqual(direct.absoluteString, "https://media.test/film.ISO?sig=x")
    XCTAssertEqual(manifest.streamHeaders(for: direct)["User-Agent"], "demo")
    XCTAssertTrue(manifest.streamHeaders(for: manifest.contentUrl).isEmpty)
    XCTAssertEqual(manifest.preferredPlaybackURL(strmDirectEnabled: false), manifest.contentUrl)
  }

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

  /// 模拟转场造成的内核暂停与用户主动暂停，再让内核实际回收并重建暂停的视频。
  func testVideoTransitionAndBackgroundRestorePreserveIntent() async throws {
    continueAfterFailure = false
    let file = try unpackDisc()
    #if AETHER_ENGINE_LEGACY
      let player = try AetherEngine()
    #else
      let player = AetherEngine()
    #endif
    player.backgroundTeardownGraceSeconds = 0
    let engine = AetherPlaybackEngine(player: player)
    let view = UIView(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
    defer {
      engine.stop()
      try? FileManager.default.removeItem(at: file)
    }
    let disc = try NativeBluRayDisc.read(file)
    engine.attachVideoContainer(view)
    engine.load(
      source: EngineMediaSource(url: file, bluRayPlaylistID: disc.mainPlaylistID),
      isAudio: false, startPositionMs: 2_000, autoPlay: true, aspectFill: false, rate: 1,
      subtitle: nil)
    try await waitForPlayback(engine, after: 2_400, before: 8_000, timeout: .seconds(45))
    let initial = engine.currentTimeMs
    player.pause()
    XCTAssertTrue(engine.wantsPlayback)
    engine.resumeVideoAfterTransition()
    try await waitForPlayback(engine, after: initial + 300, before: 10_000)

    engine.pause()
    engine.resumeVideoAfterTransition()
    XCTAssertFalse(engine.wantsPlayback)
    XCTAssertFalse(engine.isPlaying)
    let pausedAt = engine.currentTimeMs
    let center = NotificationCenter.default
    center.post(name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
    let deadline = ContinuousClock.now + .seconds(5)
    while !engine.needsVideoRestore && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    center.post(name: UIApplication.willEnterForegroundNotification, object: UIApplication.shared)
    center.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
    await Task.yield()
    XCTAssertTrue(engine.needsVideoRestore)
    engine.restoreVideoIfNeeded()
    engine.restoreVideoIfNeeded()
    // 原生路径在载入返回后才完成首次定位，时钟可能短暂为零。等待实际断点并持续核对暂停意图。
    let restoredBy = ContinuousClock.now + .seconds(30)
    while !engine.isReady || abs(engine.currentTimeMs - pausedAt) > 1_000,
      ContinuousClock.now < restoredBy
    {
      XCTAssertFalse(engine.wantsPlayback)
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTAssertTrue(engine.isReady)
    XCTAssertFalse(engine.needsVideoRestore)
    XCTAssertFalse(engine.isPlaying)
    XCTAssertEqual(engine.currentTimeMs, pausedAt, accuracy: 1_000)
    XCTAssertEqual(engine.selectedDiscTitleID, Int(disc.mainPlaylistID))
    engine.play()
    try await waitForPlayback(engine, after: pausedAt + 500, before: 11_900)
    XCTAssertTrue(engine.hasRenderedFrame)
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
    let chapter = try XCTUnwrap(engine.discChapters.first { $0.startMs == 8_000 })
    engine.seek(toMs: chapter.startMs)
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

  /// 验证中文字幕采用先描边后填充的双通道绘制，字形内部保持纯白且不被黑边污染。
  func testSubtitleOverlayRendersPureWhiteFillWithOuterOutline() throws {
    let overlay = AetherSubtitleOverlayView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
    let sample = "你有了目标\n你把它放在你的愿景板上"
    overlay.render([SubtitleCue(id: 1, startTime: 0, endTime: 5, body: .text(sample))])
    overlay.layoutIfNeeded()

    let label = try XCTUnwrap(overlay.subviews.compactMap { $0 as? UILabel }.first)
    XCTAssertEqual(label.text, sample)

    let attributed = try XCTUnwrap(label.attributedText)
    var hasStrokeAttribute = false
    attributed.enumerateAttribute(
      .strokeWidth, in: NSRange(location: 0, length: attributed.length)
    ) { value, _, _ in
      if value != nil { hasStrokeAttribute = true }
    }
    XCTAssertFalse(hasStrokeAttribute, "填充层文本不应携带 strokeWidth，避免重叠字形内部被黑边污染")

    // 与纯填充基准对比：在相同画布内将描边层与纯白基准对齐采样，内部纯白像素不得变暗。
    let scale: CGFloat = 3
    let renderSize = label.bounds.size
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.opaque = false

    let actualImage = UIGraphicsImageRenderer(size: renderSize, format: format).image { ctx in
      label.layer.render(in: ctx.cgContext)
    }

    let plainLabel = UILabel(frame: label.bounds)
    plainLabel.numberOfLines = label.numberOfLines
    plainLabel.textAlignment = label.textAlignment
    plainLabel.lineBreakMode = label.lineBreakMode
    plainLabel.attributedText = attributed
    let referenceImage = UIGraphicsImageRenderer(size: renderSize, format: format).image { ctx in
      plainLabel.layer.render(in: ctx.cgContext)
    }

    let actual = try rgbaPixels(of: actualImage)
    let reference = try rgbaPixels(of: referenceImage)
    XCTAssertEqual(actual.width, reference.width)
    XCTAssertEqual(actual.height, reference.height)

    // 检查纯白核心像素：在 3×3 邻域均为不透明白字的位置，实际渲染必须保持纯白。
    var coreChecked = 0
    var pollutedCore = 0
    var darkOutlinePixels = 0
    for y in 1..<(reference.height - 1) {
      for x in 1..<(reference.width - 1) {
        let idx = (y * reference.width + x) * 4
        let ar = actual.bytes[idx]
        let ag = actual.bytes[idx + 1]
        let ab = actual.bytes[idx + 2]
        let aa = actual.bytes[idx + 3]
        if aa >= 200 && ar <= 25 && ag <= 25 && ab <= 25 {
          darkOutlinePixels += 1
        }
        var isCore = true
        for dy in -1...1 where isCore {
          for dx in -1...1 {
            let nIdx = ((y + dy) * reference.width + (x + dx)) * 4
            if reference.bytes[nIdx + 3] < 250 || reference.bytes[nIdx] < 250 {
              isCore = false
              break
            }
          }
        }
        if isCore {
          coreChecked += 1
          if ar < 250 || ag < 250 || ab < 250 {
            pollutedCore += 1
          }
        }
      }
    }
    XCTAssertGreaterThan(coreChecked, 500, "应采样到足够多的中文字形纯白核心像素")
    XCTAssertGreaterThan(darkOutlinePixels, 500, "应存在清晰的外侧黑色描边像素")
    XCTAssertEqual(pollutedCore, 0, "中文字形核心区域应保持纯白，不得被黑边或轮廓线污染")

    // 同时在模拟亮黄/蓝背景上导出预览图附件，便于人工复核最终视觉效果。
    let previewSize = CGSize(width: renderSize.width + 48, height: renderSize.height + 40)
    let preview = UIGraphicsImageRenderer(size: previewSize, format: format).image { ctx in
      UIColor(red: 0.90, green: 0.65, blue: 0.25, alpha: 1).setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: previewSize.width / 2, height: previewSize.height))
      UIColor(red: 0.15, green: 0.55, blue: 0.78, alpha: 1).setFill()
      ctx.fill(
        CGRect(
          x: previewSize.width / 2, y: 0, width: previewSize.width / 2, height: previewSize.height))
      actualImage.draw(at: CGPoint(x: 24, y: 20))
    }
    let attachment = XCTAttachment(image: preview)
    attachment.name = "subtitle-pure-white-outline-preview"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// 验证弹幕采用单图层先描边后填充的双通道绘制，字形内部保持纯白且不被黑线污染。
  func testDanmakuOverlayRendersPureWhiteFillWithOuterOutline() throws {
    let overlay = DanmakuOverlayView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
    let sample = "你有了目标 你把它放在你的愿景板上"
    let item = DanmakuItem(timeMs: 0, mode: .top, colorRgb: 0xFFFFFF, text: sample)
    overlay.layoutIfNeeded()
    overlay.engine.opacity = 1.0
    overlay.load(
      timeline: PreparedDanmakuTimeline(rawCount: 1, filteredCount: 1, items: [item]),
      currentPositionMs: 0)
    defer { overlay.stopAndClear() }
    overlay.syncPlayback(positionMs: 0, isPlaying: true, playbackRate: 1.0)
    overlay.stepFrame(dt: 1.0 / 60.0)

    let danmakuLayer = try XCTUnwrap(overlay.layer.sublayers?.first)
    XCTAssertFalse(danmakuLayer is CATextLayer, "弹幕应使用双通道自绘图层而非负描边 CATextLayer")

    let scale: CGFloat = 3
    let renderSize = danmakuLayer.bounds.size
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.opaque = false

    let actualImage = UIGraphicsImageRenderer(size: renderSize, format: format).image { ctx in
      danmakuLayer.render(in: ctx.cgContext)
    }

    let font = UIFont.systemFont(ofSize: overlay.engine.effectiveFontSize, weight: .semibold)
    let fill = NSAttributedString(
      string: sample, attributes: [.font: font, .foregroundColor: UIColor.white])
    let textSize = fill.size()
    let horizontal = ceil(overlay.engine.effectiveFontSize * 6.0 / 200 + 2.0 + 1)
    let referenceImage = UIGraphicsImageRenderer(size: renderSize, format: format).image { _ in
      fill.draw(at: CGPoint(x: horizontal, y: (renderSize.height - textSize.height) / 2))
    }

    let actual = try rgbaPixels(of: actualImage)
    let reference = try rgbaPixels(of: referenceImage)
    XCTAssertEqual(actual.width, reference.width)
    XCTAssertEqual(actual.height, reference.height)

    var coreChecked = 0
    var pollutedCore = 0
    var darkOutlinePixels = 0
    for y in 1..<(reference.height - 1) {
      for x in 1..<(reference.width - 1) {
        let idx = (y * reference.width + x) * 4
        let ar = actual.bytes[idx]
        let ag = actual.bytes[idx + 1]
        let ab = actual.bytes[idx + 2]
        let aa = actual.bytes[idx + 3]
        if aa >= 150 && ar <= 35 && ag <= 35 && ab <= 35 {
          darkOutlinePixels += 1
        }
        var isCore = true
        for dy in -1...1 where isCore {
          for dx in -1...1 {
            let nIdx = ((y + dy) * reference.width + (x + dx)) * 4
            if reference.bytes[nIdx + 3] < 250 || reference.bytes[nIdx] < 250 {
              isCore = false
              break
            }
          }
        }
        if isCore {
          coreChecked += 1
          if ar < 250 || ag < 250 || ab < 250 {
            pollutedCore += 1
          }
        }
      }
    }
    XCTAssertGreaterThan(coreChecked, 300, "应采样到足够多的弹幕中文字形纯白核心像素")
    XCTAssertGreaterThan(darkOutlinePixels, 300, "弹幕应存在清晰的外侧黑色描边像素")
    XCTAssertEqual(pollutedCore, 0, "弹幕中文字形核心区域应保持纯白，不得被黑线污染")

    let previewSize = CGSize(width: renderSize.width + 48, height: renderSize.height + 40)
    let preview = UIGraphicsImageRenderer(size: previewSize, format: format).image { ctx in
      UIColor(red: 0.90, green: 0.65, blue: 0.25, alpha: 1).setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: previewSize.width / 2, height: previewSize.height))
      UIColor(red: 0.15, green: 0.55, blue: 0.78, alpha: 1).setFill()
      ctx.fill(
        CGRect(
          x: previewSize.width / 2, y: 0, width: previewSize.width / 2, height: previewSize.height))
      actualImage.draw(at: CGPoint(x: 24, y: 20))
    }
    let attachment = XCTAttachment(image: preview)
    attachment.name = "danmaku-pure-white-outline-preview"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// 读取 UIImage 的 RGBA8 字节数组用于像素级字幕描边校验。
  private func rgbaPixels(of image: UIImage) throws -> (width: Int, height: Int, bytes: [UInt8]) {
    let cgImage = try XCTUnwrap(image.cgImage)
    let width = cgImage.width
    let height = cgImage.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    let context = try XCTUnwrap(
      bytes.withUnsafeMutableBytes { pointer in
        CGContext(
          data: pointer.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo)
      })
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    return (width, height, bytes)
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

  /// 在合成 ISO 上先播放花絮再回到正片断点，校验实际载入的标题和解码时钟。
  func testDiscSelectionResumesMainTitle() async throws {
    continueAfterFailure = false
    let file = try unpackDisc()
    defer { try? FileManager.default.removeItem(at: file) }
    try addExtraTitle(to: file)
    let disc = try NativeBluRayDisc.read(file)
    let main = Int(disc.mainPlaylistID)
    let extra = Int(try XCTUnwrap(disc.playlists.first { $0.id != disc.mainPlaylistID }).id)
    XCTAssertEqual(disc.playlists.map(\.durationMs), [12_000, 11_000])
    var selection = PlaybackDiscSelection()
    let view = UIView(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
    var current = main
    var position = 7500
    for target in [extra, main] {
      let start = try XCTUnwrap(
        selection.select(target, from: current, positionMs: position, durationMs: 12_000))
      XCTAssertEqual(start, target == main ? 7500 : 0)
      XCTAssertEqual(selection.returnTitleID, target == main ? nil : main)
      let engine = try AetherPlaybackEngine()
      engine.attachVideoContainer(view)
      engine.load(
        source: EngineMediaSource(url: file, bluRayPlaylistID: UInt32(target)),
        isAudio: false, startPositionMs: start, autoPlay: true, aspectFill: false, rate: 1,
        subtitle: nil)
      // 两次都使用新内核读取原盘，沿用原盘冷启动的等待上限，仍须命中所选标题的断点区间。
      try await waitForPlayback(
        engine, after: start + 300, before: start + 3500, timeout: .seconds(45))
      XCTAssertEqual(engine.selectedDiscTitleID, target)
      XCTAssertEqual(engine.durationMs, target == main ? 12_000 : 11_000, accuracy: 100)
      XCTAssertTrue(engine.hasRenderedFrame)
      position = engine.currentTimeMs
      current = target
      await engine.stop()?.value
    }
  }

  /// 仅修改 TwoClips 测试副本。复用备用列表，UDF 目录长度与校验字节对应固定布局。
  private func addExtraTitle(to file: URL) throws {
    var data = try Data(contentsOf: file)
    let directory = 355 * 2048
    let entry = directory + 2048 + 92
    let list = 765 * 2048
    guard data.count >= list + 266,
      data[entry - 13..<entry - 3] == Data("00000.mpls".utf8),
      data[list + 152..<list + 161] == Data("00001M2TS".utf8)
    else { throw CocoaError(.fileReadCorruptFile) }
    for offset in [56, 64, 216] { data[directory + offset] = 144 }
    data[directory + 4] = 241
    data[directory + 8] = 232
    data[directory + 9] = 7
    data[entry..<entry + 52] = data[entry - 52..<entry]
    data[entry + 43] = 49
    data[entry + 24] = 28
    data[entry + 32] = 42
    data[entry + 4] = 160
    data[entry + 8] = 20
    data[entry + 9] = 62
    // 将第二个播放项的出点提前一秒，保留 11 秒，避免短于 10 秒的菜单过滤规则。
    let outPoint = list + 168
    let ticks = UInt32(0x01A4_3A20 - 45_000).bigEndian
    data[outPoint..<outPoint + 4] = withUnsafeBytes(of: ticks) { Data($0) }
    try data.write(to: file, options: .atomic)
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

/// 仅监听 IPv4 环回，模拟自有库鉴权后的无扩展名主清单、子清单和媒体分片。
private enum NativeHLSFixture {
  /// 复用测试光盘的合成画面和音频，剥离每个 M2TS 包的四字节到达时间戳。
  static func transportStream(from disc: URL) throws -> Data {
    let data = try Data(contentsOf: disc)
    let first = try XCTUnwrap(data.range(of: Data([0x47, 0x40, 0x00, 0x10]))?.lowerBound)
    var segment = Data()
    for start in stride(from: first, through: data.count - 188, by: 192) {
      guard data[start] == 0x47 else { break }
      segment.append(data[start..<(start + 188)])
    }
    guard !segment.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    return segment
  }

  /// 绑定随机端口，测试结束由调用方注销监听。
  static func start(segment: Data) async throws -> (NWListener, URL) {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    let listener = try NWListener(using: parameters)
    let queue = DispatchQueue(label: "MoviePilotTests.LocalHLS")
    listener.newConnectionHandler = { connection in
      connection.start(queue: queue)
      receive(connection, buffer: Data(), segment: segment)
    }
    listener.start(queue: queue)
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
      if let port = listener.port, port.rawValue != 0,
        let root = URL(string: "http://127.0.0.1:\(port.rawValue)/api/v1/mediaserver/")
      {
        return (listener, root)
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    listener.cancel()
    throw URLError(.cannotConnectToHost)
  }

  /// 逐次接收不超过 16 KiB 的请求头，拒绝任何遗漏会话测试标记的请求。
  private static func receive(_ connection: NWConnection, buffer: Data, segment: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, done, error in
      guard let data, !data.isEmpty, error == nil, buffer.count + data.count <= 16_384 else {
        connection.cancel()
        return
      }
      let received = buffer + data
      let header = String(decoding: received, as: UTF8.self)
      guard header.contains("\r\n\r\n") else {
        if done {
          connection.cancel()
        } else {
          receive(connection, buffer: received, segment: segment)
        }
        return
      }
      let lines = header.components(separatedBy: "\r\n")
      let request = lines[0].split(separator: " ")
      guard request.count == 3, ["GET", "HEAD"].contains(String(request[0])),
        lines.contains(where: { $0.lowercased() == "x-mp-sample: 1" }),
        let uri = URLComponents(string: String(request[1])),
        uri.path == "/api/v1/mediaserver/stream", let query = uri.percentEncodedQuery
      else {
        connection.cancel()
        return
      }
      let (contentType, body) = response(query: query, segment: segment)
      let headers =
        "HTTP/1.1 200 OK\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
      let response = Data(headers.utf8) + (request[0] == "HEAD" ? Data() : body)
      connection.send(
        content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
  }

  /// 保持真实服务端的相对 URI 结构，两个码率档共用同一个授权合成分片。
  private static func response(query: String, segment: Data) -> (String, Data) {
    if query.hasSuffix("&segment=0.ts") { return ("video/mp2t", segment) }
    let body: String
    if query.hasSuffix("_auto") {
      body = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-STREAM-INF:BANDWIDTH=4800000
        stream?\(query)&quality=720.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=1900000
        stream?\(query)&quality=480.m3u8

        """
    } else {
      body = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:12
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:12,
        stream?\(query)&segment=0.ts
        #EXT-X-ENDLIST

        """
    }
    return ("application/vnd.apple.mpegurl", Data(body.utf8))
  }
}
