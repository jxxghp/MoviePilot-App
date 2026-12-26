import Foundation
import Testing

@testable import MoviePilotCore

/// 分卷协议、版本归属与累计时间轴的回归合同。
struct MediaServerMultipartTests {
  /// 保留后端给出的顺序和各段媒体源，旧接口缺字段时不启用选段。
  @Test func decodesPartsWithoutReorderingOrInventingMissingParts() throws {
    let json =
      #"{"item_id":"movie","part_count":2,"parts":[{"item_id":"cd1","index":1,"name":"首段","duration_ms":60000,"media_source_id":"src1"},{"item_id":"cd2","index":2,"name":"后段","duration_ms":90000,"media_source_id":"src2"}]}"#
    let detail = try JSONDecoder().decode(MediaServerItemDetailDTO.self, from: Data(json.utf8))
    #expect(detail.partCount == 2)
    #expect(MediaServerMultipart.playableParts(detail.parts).map(\.itemId) == ["cd1", "cd2"])
    #expect(detail.parts.map(\.mediaSourceId) == ["src1", "src2"])
    for json in [#"{"item_id":"old"}"#, #"{"item_id":"old","part_count":2,"parts":[]}"#] {
      let old = try JSONDecoder().decode(MediaServerItemDetailDTO.self, from: Data(json.utf8))
      #expect(MediaServerMultipart.playableParts(old.parts).isEmpty)
    }
  }

  /// 独立版本必须读取自己的条目，普通媒体源标识不能被当作条目标识。
  @Test func versionDetailUsesOnlySupportedItemBasedSourceIDs() {
    for server in ["emby", "jellyfin", "Jellyfin"] {
      #expect(
        MediaServerMultipart.detailItemID(itemID: "main", sourceID: "version-b", serverType: server)
          == "version-b")
    }
    for server in ["plex", "", "navidrome"] {
      #expect(
        MediaServerMultipart.detailItemID(itemID: "main", sourceID: "source-b", serverType: server)
          == "main")
    }
  }

  /// 第二段从首段时长继续累计，跨段拖动和末端位置还原为正确段内时间。
  @Test func cumulativeTimelineKeepsSegmentLocalPositions() throws {
    let timeline = try #require(
      MultipartPlaybackTimeline(durations: [60_000, 90_000], index: 1, currentDurationMs: 90_000))
    #expect(timeline.offsetMs + 15_000 == 75_000)
    #expect(timeline.durationMs == 150_000)
    #expect(timeline.target(at: 60_000).index == 1)
    #expect(timeline.target(at: 75_000).positionMs == 15_000)
    #expect(timeline.target(at: 150_000).positionMs == 90_000)
    #expect(timeline.target(at: -1).positionMs == 0)
    #expect(
      MultipartPlaybackTimeline(durations: [nil, 90_000], index: 1, currentDurationMs: 90_000)
        == nil)
    #expect(
      MultipartPlaybackTimeline(durations: [60_000], index: 0, currentDurationMs: 60_000) == nil)
  }
}
