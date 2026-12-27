import Foundation
import MoviePilotCore
import XCTest

/// 验证手机和电视共用的版本、轨道及跳过策略。
final class PlaybackContinuityTests: XCTestCase {
  /// 生成不含用户路径和服务信息的媒体版本。
  private func source(_ id: String, _ codec: String, _ height: Int, _ range: String?)
    -> MediaServerSourceDTO
  {
    MediaServerSourceDTO(
      id: id,
      streams: [
        MediaServerStreamDTO(type: "Video", codec: codec, height: height, videoRange: range)
      ])
  }

  /// 新清单标记优先于显示标题，兼容服务端明确返回空值。
  func testExplicitPreviewMarkerOverridesDisplayTitle() {
    XCTAssertFalse(
      PlaybackChapterPolicy.isPreview(
        serverType: "local", startMs: 0, title: "预览 0 分钟", previewOnly: false))
    XCTAssertTrue(
      PlaybackChapterPolicy.isPreview(
        serverType: "local", startMs: 60_000, title: "采样点", previewOnly: true))
    XCTAssertTrue(
      PlaybackChapterPolicy.isPreview(
        serverType: "local", startMs: 60_000, title: "预览 1 分钟", previewOnly: nil))
  }

  /// 连续切换附加标题只保留初始标题的断点，过期菜单和已结束的正片不能误恢复。
  func testDiscSelectionReturnsToOriginalTitle() {
    var disc = PlaybackDiscSelection()
    XCTAssertFalse(disc.isExtra)
    XCTAssertNil(disc.select(2, from: 2, positionMs: 4500, durationMs: 10_000))
    XCTAssertEqual(disc.select(1, from: 2, positionMs: 4500, durationMs: 10_000), 0)
    XCTAssertTrue(disc.isExtra)
    XCTAssertEqual(disc.returnTitleID, 2)
    XCTAssertEqual(disc.titleLabel(id: 2, name: "标题 3"), "返回起始标题")
    XCTAssertNil(disc.select(0, from: 2, positionMs: 1200, durationMs: 3000))
    XCTAssertEqual(disc.select(0, from: 1, positionMs: 1200, durationMs: 3000), 0)
    XCTAssertTrue(disc.isExtra)
    XCTAssertEqual(disc.select(2, from: 0, positionMs: 2500, durationMs: 3000), 4500)
    XCTAssertFalse(disc.isExtra)
    XCTAssertNil(disc.returnTitleID)
    XCTAssertEqual(disc.select(1, from: 2, positionMs: 10_000, durationMs: 10_000), 0)
    XCTAssertEqual(disc.select(2, from: 1, positionMs: 1200, durationMs: 3000), 0)
    XCTAssertFalse(disc.isExtra)
  }

  /// 长视频预览间隔可大于一分钟，外部库及标题和时间不匹配的章节仍能导航。
  func testLocalPreviewPointsRequireMatchingTimeAndTitle() {
    XCTAssertTrue(
      PlaybackChapterPolicy.isPreview(serverType: "local", startMs: 0, title: "预览 0 分钟"))
    XCTAssertTrue(
      PlaybackChapterPolicy.isPreview(serverType: "local", startMs: 159_000, title: "预览 2 分钟"))
    for serverType in ["external", nil] {
      XCTAssertFalse(
        PlaybackChapterPolicy.isPreview(serverType: serverType, startMs: 60_000, title: "预览 1 分钟"))
    }
    for title in ["预览 2 分钟", "预览 1 分钟花絮", "正片", nil] {
      XCTAssertFalse(
        PlaybackChapterPolicy.isPreview(serverType: "local", startMs: 60_000, title: title))
    }
  }

  /// 样本集的媒体源标识不能复用到别集或其它服务器。
  func testEditionFollowsFormatAcrossEpisodes() {
    let choice = PlaybackEdition(itemID: "1", server: "A", source: source("a", "hevc", 2160, "HDR"))
    XCTAssertEqual(choice.explicitSourceID(for: "1", server: "A"), "a")
    XCTAssertNil(choice.explicitSourceID(for: "1", server: "B"))
    XCTAssertNil(choice.explicitSourceID(for: "2", server: "A"))
    XCTAssertEqual(
      choice.match([source("b", "h264", 1080, "SDR"), source("c", "HEVC", 2160, "hdr")])?.id, "c")
    XCTAssertNil(choice.match([MediaServerSourceDTO(id: "x")]))
  }

  /// 无轨道表的转换版本也要跨集匹配正确档位，不复用前一集 ID 或未验证的后缀。
  func testLocalHLSProfilesFollowEpisode() {
    let previous = String(repeating: "a", count: 32)
    let next = String(repeating: "b", count: 32)
    for profile in ["720", "remux", "aac", "auto"] {
      let choice = PlaybackEdition(
        itemID: "first", server: "MoviePilot Local",
        source: MediaServerSourceDTO(id: previous + "_" + profile, container: "hls"))
      let invalid = [
        MediaServerSourceDTO(id: next + "_" + profile, container: "mkv"),
        MediaServerSourceDTO(id: next.uppercased() + "_" + profile, container: "hls"),
        MediaServerSourceDTO(id: "other_" + profile, container: "hls"),
        MediaServerSourceDTO(id: next + "_other", container: "hls"),
      ]
      let offered = ["720", "remux", "aac", "auto"].map {
        MediaServerSourceDTO(id: next + "_" + $0, container: "hls")
      }
      XCTAssertNil(choice.match(invalid))
      XCTAssertEqual(choice.match(invalid + offered)?.id, next + "_" + profile)
      XCTAssertNil(choice.explicitSourceID(for: "next", server: "MoviePilot Local"))
    }
  }

  /// 烧录字幕必须逐条目明确选中，不能因为同码率、同语言或同高度自动沿用。
  func testBurnedSubtitleNeverFollowsEpisode() {
    let base = String(repeating: "a", count: 32)
    let next = String(repeating: "b", count: 32)
    let streams = source("original", "h264", 720, "SDR").streams
    let first = MediaServerSourceDTO(
      id: base + "_burn123456abcdef", container: "hls", streams: streams)
    let second = MediaServerSourceDTO(
      id: next + "_burnabcdef123456", container: "hls", streams: streams)
    let choice = PlaybackEdition(itemID: "one", server: "MoviePilot Local", source: first)
    XCTAssertEqual(choice.explicitSourceID(for: "one", server: "MoviePilot Local"), first.id)
    XCTAssertNil(choice.explicitSourceID(for: "two", server: "MoviePilot Local"))
    XCTAssertNil(choice.match([first, second]))
    XCTAssertNil(PlaybackEdition.compatibleSource(from: [first, second]))
    let regular = PlaybackEdition(
      itemID: "a", server: nil, source: source("original", "h264", 720, "SDR"))
    XCTAssertNil(regular.match([second]))
    XCTAssertEqual(LocalPlaybackProfile(sourceID: first.id), .burnedSubtitle)
    for invalid in [
      "_burn", "_burn0123456789ab1", "_burnABCDEFGHIJKL", "_burn0123456789ag", "_Auto",
    ] {
      XCTAssertNil(LocalPlaybackProfile(sourceID: base + invalid))
    }
  }

  /// 兼容模式只改变首次默认选版，手动选择不会被刷新或云端偏好覆盖。
  func testManualChoicesWinAgainstAutomaticSelection() throws {
    var state = MediaServerPrePlaySelectionState()
    state.preferCompatibleSDR = true
    let primary = source("primary", "hevc", 2160, "HDR")
    let fallback = source("fallback", "h264", 1080, "SDR")
    state.applyDetail(itemID: "movie", mediaSources: [primary, fallback], preferChineseSub: true)
    XCTAssertEqual(state.activeSource?.id, "fallback")
    state.selectSource(id: "primary", preferChineseSub: true)
    state.selectSubtitle(nil)
    state.applyDetail(itemID: "movie", mediaSources: [primary, fallback], preferChineseSub: true)
    let choice = try XCTUnwrap(state.resolvedTrackSelection(for: "movie", preferChineseSub: true))
    XCTAssertTrue(choice.manualSubtitle)
    XCTAssertTrue(choice.subtitleDisabled)
    XCTAssertEqual(choice.mediaSourceID, "primary")
    XCTAssertNotNil(choice.edition)
    XCTAssertNil(state.resolvedTrackSelection(for: "other", preferChineseSub: true))
  }

  /// 推荐必须以明确的编码和 SDR 元数据为依据。
  func testCompatibleVersionRequiresKnownVideo() {
    let unknown = source("unknown", "h264", 1080, nil)
    let hdr = source("hdr", "hevc", 2160, "HDR")
    let hevc = source("hevc", "hevc", 1080, "SDR")
    let avc = source("avc", "AVC", 720, "SDR")
    XCTAssertNil(PlaybackEdition.compatibleSource(from: [unknown, hdr]))
    XCTAssertEqual(PlaybackEdition.compatibleSource(from: [hevc, unknown, avc])?.id, "avc")
    XCTAssertEqual(
      PlaybackEdition.compatibleSource(from: [avc, hevc], excluding: "avc")?.id, "hevc")
  }

  /// 只匹配用户实际选择的语言和用途，顺序变化不能选错导演评论。
  func testLanguagesAndDispositions() {
    let pref = PlaybackTrackPreference(audioLanguage: "en", subtitleLanguage: "zh")
    let audio: [PlaybackTrackPreference.Track] = [
      .init(code: "eng", label: "Director commentary"),
      .init(code: "ja", label: "日本語"),
      .init(code: "en-US", label: "Main"),
    ]
    XCTAssertEqual(pref.audioIndex(in: audio), 2)
    XCTAssertNil(pref.audioIndex(in: [audio[0]]))
    let subs: [PlaybackTrackPreference.Track] = [
      .init(code: "zh", label: "简体", forced: true), .init(code: "chi", label: "繁体"),
      .init(code: "zho", label: "简体"), .init(code: nil, label: "English"),
    ]
    XCTAssertEqual(pref.subtitleIndex(in: subs, preferChinese: false), 2)
    XCTAssertNil(
      PlaybackTrackPreference(subtitleLanguage: "off").subtitleIndex(in: subs, preferChinese: true))
    XCTAssertEqual(
      PlaybackTrackPreference(subtitleLanguage: "zh", subtitleForced: true)
        .subtitleIndex(in: subs, preferChinese: true), 0)
    XCTAssertNil(PlaybackTrackPreference.language(code: "und", label: "Track 1"))
    XCTAssertEqual(PlaybackTrackPreference.language(code: "zh-CN", label: "粤语"), "yue")
  }

  /// 后端配置只包含语言与用途，不保存序号、片名和路径。
  func testWireContract() throws {
    let json = Data(
      #"{"audio_language":"ja","subtitle_language":"off","audio_commentary":false,"subtitle_forced":false}"#
        .utf8)
    let decoded = try JSONDecoder().decode(PlaybackTrackPreference.self, from: json)
    XCTAssertEqual(decoded.audioLanguage, "ja")
    XCTAssertEqual(decoded.subtitleLanguage, "off")
    XCTAssertEqual(
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? NSDictionary,
      try JSONSerialization.jsonObject(with: json) as? NSDictionary)
  }

  /// 必须有下一章作为跳过边界，防止漏播片尾彩蛋。
  func testSkipUsesChapterBoundaries() {
    let chapters = [(0, "Opening"), (90_000, "故事"), (1_100_000, "片尾"), (1_190_000, "彩蛋")]
    XCTAssertEqual(
      PlaybackSkipWindow.current(positionMs: 10_000, chapters: chapters)?.endMs, 90_000)
    XCTAssertNil(PlaybackSkipWindow.current(positionMs: 90_000, chapters: chapters))
    XCTAssertEqual(
      PlaybackSkipWindow.current(positionMs: 1_120_000, chapters: chapters)?.endMs, 1_190_000)
    XCTAssertNil(
      PlaybackSkipWindow.current(positionMs: 1_120_000, chapters: Array(chapters.prefix(3))))
    XCTAssertNil(
      PlaybackSkipWindow.current(positionMs: 1, chapters: [(Int.min, "op"), (Int.max, "ed")]))
  }
}

extension PlaybackContinuityTests {
  /// 同一条目可带多版字幕，空格与字面加号不能混淆，不能用其他版本或重复参数代替。
  func testVersionedResourcesAndFormEncoding() throws {
    let root = "https://example.org/stream?itemid=1&server=MoviePilot+Local&media_source_id=v2"
    let media = try XCTUnwrap(URL(string: root))
    XCTAssertTrue(
      PlaybackResourceQuery.matches(
        media, itemID: "1", server: "MoviePilot Local", mediaSourceID: "v2", subtitle: false))
    let subtitle = try XCTUnwrap(URL(string: root + "&subtitle_id=A%2BB.zh.srt"))
    XCTAssertTrue(
      PlaybackResourceQuery.matches(
        subtitle, itemID: "1", server: "MoviePilot Local", mediaSourceID: "v2", subtitle: true))
    XCTAssertFalse(
      PlaybackResourceQuery.matches(
        subtitle, itemID: "1", server: "MoviePilot Local", mediaSourceID: "v3", subtitle: true))
    let duplicate = try XCTUnwrap(URL(string: root + "&media_source_id=v2"))
    XCTAssertFalse(
      PlaybackResourceQuery.matches(
        duplicate, itemID: "1", server: "MoviePilot Local", mediaSourceID: "v2", subtitle: false))
    let plus = try XCTUnwrap(URL(string: "https://example.org/stream?itemid=1&server=A%2BB"))
    XCTAssertTrue(
      PlaybackResourceQuery.matches(
        plus, itemID: "1", server: "A+B", mediaSourceID: nil, subtitle: false))
    XCTAssertFalse(
      PlaybackResourceQuery.matches(
        plus, itemID: "1", server: "A B", mediaSourceID: nil, subtitle: false))
  }
}
