import Foundation
import Testing

@testable import MoviePilotCore

/// 验证媒体库浏览与详情的解码、观看状态和轨道选择契约。
struct MediaServerBrowseModelTests {
  /// 各类分库与合集使用独立类型过滤，未知库类型仍允许普通混合媒体内容。
  @Test func libraryBrowseScopesExcludeUnrelatedCollections() {
    for (type, expected) in [
      ("电影", "Movie"), ("movies", "Movie"), (" Movie ", "Movie"),
      ("电视剧", "Series"), ("tvshows", "Series"), ("音乐", "MusicAlbum"),
      ("合集", "BoxSet"), ("boxsets", "BoxSet"), (" Collection ", "BoxSet"),
      ("", "Movie,Series,MusicAlbum"), ("mixed", "Movie,Series,MusicAlbum"),
    ] {
      #expect(MediaServerItemKind.libraryBrowseItemType(for: type) == expected)
    }
    #expect(MediaServerItemKind.libraryBrowseItemType(for: nil) == "Movie,Series,MusicAlbum")
  }

  /// 浏览解码后沿用最新入库规则，整剧与单季独立，未知和非法计数不能推算为看完。
  @Test func browseWatchStateUsesItemScopeAndRefreshSnapshot() throws {
    for (kind, raw, count, watched) in [
      ("Series", #""played":true,"unplayed_count":8"#, 8 as Int?, false),
      ("Season", #""played":false,"unplayed_count":3"#, 3, false),
      ("Season", #""played":true,"unplayed_count":0"#, 0, true),
      ("Series", #""played":null,"unplayed_count":null"#, nil, false),
      ("Series", #""child_count":99"#, nil, false),
      ("Series", #""unplayed_count":0"#, 0, false),
      ("Series", #""played":"false","unplayed_count":-1"#, nil, false),
      ("Series", #""unplayed_count":1.5"#, nil, false),
      ("Movie", #""played":true,"unplayed_count":8"#, nil, true),
    ] {
      let json = #"{"item_id":"same","title":"测试","item_type":"\#(kind)",\#(raw)}"#
      let item = try JSONDecoder().decode(MediaServerBrowseItemDTO.self, from: Data(json.utf8))
      #expect(item.watchState.unplayedEpisodeCount == count)
      #expect(item.watchState.showsWatchedBadge == watched)
    }
    for count in [8, 7] {
      let json =
        #"{"items":[{"item_id":"same","title":"测试","item_type":"Series","unplayed_count":\#(count)}]}"#
      let page = try JSONDecoder().decode(MediaServerBrowsePageDTO.self, from: Data(json.utf8))
      #expect(page.items.first?.watchState.accessibilityLabel == "还有 \(count) 集未看")
    }
  }

  /// 详情中的轨道默认选择保持中文偏好与可切换语义。
  @Test func decodesDetailAndBuildsDefaultChineseTrackSelection() throws {
    let json = """
      {
        "item_id": "ep-101",
        "server": "Emby",
        "server_type": "emby",
        "item_type": "Episode",
        "media_type": "电视剧",
        "title": "第 1 集 试播",
        "year": 2025,
        "rating": 8.6,
        "duration_ms": 3000000,
        "series_id": "series-1",
        "series_name": "测试剧",
        "season_id": "season-1",
        "season_number": 1,
        "episode_number": 1,
        "tmdb_id": "1399",
        "genres": ["科幻", "剧情"],
        "studios": ["HBO"],
        "people": [{"id": "p1", "name": "演员甲", "role": "主角", "type": "Actor"}],
        "media_sources": [
          {
            "id": "src-4k",
            "name": "4K HDR",
            "container": "mkv",
            "size": 4294967296,
            "streams": [
              {"index": 0, "type": "video", "codec": "hevc", "width": 3840, "height": 2160, "video_range": "HDR"},
              {"index": 1, "type": "audio", "codec": "eac3", "language": "eng", "display_title": "英语 5.1", "is_default": true},
              {"index": 2, "type": "audio", "codec": "aac", "language": "chi", "display_title": "国语 2.0", "is_default": false},
              {"index": 3, "type": "subtitle", "codec": "ass", "language": "eng", "display_title": "English", "is_external": false},
              {"index": 4, "type": "subtitle", "codec": "srt", "language": "chi", "display_title": "简体中文", "is_external": true, "subtitle_id": "ms:src-4k:4.srt"}
            ]
          }
        ],
        "can_play": true
      }
      """

    let detail = try JSONDecoder().decode(MediaServerItemDetailDTO.self, from: Data(json.utf8))
    #expect(detail.kind == .episode)
    #expect(detail.formattedDuration == "50 分钟")
    #expect(detail.resolvedExternalIdentity?.source == "themoviedb")
    #expect(detail.resolvedExternalIdentity?.mediaID == "1399")
    #expect(detail.resolvedExternalIdentity?.type == "电视剧")

    let source = try #require(detail.mediaSources.first)
    #expect(source.specSummary.contains("4K"))
    #expect(source.specSummary.contains("HDR"))

    let defaultSelection = MediaPlaybackTrackSelection.defaultSelection(
      for: source, preferChineseSub: true)
    #expect(defaultSelection.mediaSourceID == "src-4k")
    #expect(defaultSelection.audioOrdinal == 0)
    #expect(defaultSelection.subtitleDisabled == false)
    #expect(defaultSelection.subtitleExternalID == "ms:src-4k:4.srt")

    let switchedAudio = defaultSelection.selectingAudio(source.audioStreams[1], in: source)
    #expect(switchedAudio.audioOrdinal == 1)
    #expect(switchedAudio.audioLanguage == "chi")

    let switchedSub = switchedAudio.selectingSubtitle(source.subtitleStreams[0], in: source)
    #expect(switchedSub.subtitleExternalID == nil)
    #expect(switchedSub.subtitleOrdinal == 0)

    let disabledSub = switchedSub.selectingSubtitle(nil, in: source)
    #expect(disabledSub.subtitleDisabled == true)
    #expect(disabledSub.subtitleOrdinal == nil)
    #expect(disabledSub.subtitleExternalID == nil)
  }

  /// 单集编号、续播比例和时长不受观看角标扩展影响。
  @Test func browseItemComputesEpisodeCodeAndProgress() {
    let item = MediaServerBrowseItemDTO(
      itemId: "ep-2",
      server: "Emby",
      itemType: "Episode",
      mediaType: "电视剧",
      title: "第二集",
      durationMs: 3_600_000,
      seasonNumber: 2,
      episodeNumber: 5,
      resumePositionMs: 900_000
    )
    #expect(item.episodeCode == "S02E05")
    #expect(item.progressFraction == 0.25)
    #expect(item.formattedDuration == "1 小时")
  }

  /// 浏览卡片正确解码 favorite 字段，且原地状态更新不丢失原有元数据。
  @Test func browseItemDecodesFavoriteAndUpdatesCardState() throws {
    let json = """
      {
        "item_id": "mv-1",
        "server": "HomeEmby",
        "item_type": "Movie",
        "title": "星际穿越",
        "year": 2014,
        "played": false,
        "favorite": true
      }
      """
    let item = try JSONDecoder().decode(MediaServerBrowseItemDTO.self, from: Data(json.utf8))
    #expect(item.favorite == true)
    #expect(item.played == false)

    let updated = item.updatingCardState(
      played: true, updatePlayed: true, favorite: false, updateFavorite: true)
    #expect(updated.itemId == "mv-1")
    #expect(updated.title == "星际穿越")
    #expect(updated.played == true)
    #expect(updated.favorite == false)
    #expect(updated.watchState.showsWatchedBadge)
  }

  /// 合集保留自身编号与子条目数量，不将数量解释为未看集数。
  @Test func decodesBoxSetCollectionItem() throws {
    let json = """
      {
        "item_id": 9001,
        "server": "Emby",
        "server_type": "emby",
        "item_type": "BoxSet",
        "media_type": "合集",
        "title": "哈利·波特合集",
        "subtitle": "共 8 部",
        "child_count": 8
      }
      """
    let item = try JSONDecoder().decode(MediaServerBrowseItemDTO.self, from: Data(json.utf8))
    #expect(item.itemId == "9001")
    #expect(item.kind == .boxSet)
    #expect(item.childCount == 8)
    #expect(!item.kind.isDirectlyPlayable)

    let detailJSON = """
      {
        "item_id": "9001",
        "server": "Emby",
        "item_type": "BoxSet",
        "media_type": "合集",
        "title": "哈利·波特合集",
        "tmdb_id": "1241",
        "child_count": 8
      }
      """
    let boxDetail = try JSONDecoder().decode(
      MediaServerItemDetailDTO.self, from: Data(detailJSON.utf8))
    #expect(boxDetail.kind == .boxSet)
    #expect(boxDetail.resolvedExternalIdentity == nil)
  }

  /// 扩展轨道参数可独立解码并生成人类可读摘要。
  @Test func decodesExtendedStreamMetadataAndFormatsMediaInfo() throws {
    let json = """
      {
        "streams": [
          {
            "index": 0,
            "type": "video",
            "display_title": "1080p H264",
            "title": "内嵌视频",
            "codec": "h264",
            "width": 1920,
            "height": 1080,
            "frame_rate": 23.976025,
            "bitrate": 14300000,
            "video_range": "SDR",
            "profile": "High",
            "level": 41.0,
            "is_interlaced": false,
            "color_primaries": "bt709",
            "color_space": "bt709",
            "bit_depth": 8
          },
          {
            "index": 1,
            "type": "audio",
            "display_title": "English EAC3",
            "title": "英语",
            "language": "English",
            "channel_layout": "5.1",
            "channels": 6,
            "codec": "eac3",
            "bitrate": 1000000,
            "sample_rate": 48000,
            "is_external": false,
            "is_default": true
          }
        ],
        "id": "src-1080p"
      }
      """
    let source = try JSONDecoder().decode(MediaServerSourceDTO.self, from: Data(json.utf8))
    let video = try #require(source.videoStreams.first)
    #expect(video.formattedResolution == "1920x1080")
    #expect(video.inferredAspectRatio == "16:9")
    #expect(video.formattedBitrate == "14.3mbps")
    #expect(video.frameRate == "23.976025")
    #expect(video.profile == "High")
    #expect(video.level == "41.0")
    #expect(video.isInterlaced == false)
    #expect(video.colorPrimaries == "bt709")
    #expect(video.colorSpace == "bt709")
    #expect(video.bitDepth == 8)

    let audio = try #require(source.audioStreams.first)
    #expect(audio.formattedBitrate == "1000kbps")
    #expect(audio.formattedSampleRate == "48000Hz")
    #expect(audio.channelLayout == "5.1")
    #expect(audio.channels == 6)
    #expect(audio.isDefault == true)
    #expect(audio.isExternal == false)
  }

  /// 继续观看等单集入口应能按单集详情推导同季查询参数并定位当前集索引，电影与单集季不生成队列。
  @Test func episodeQueueResolverExtractsSeasonQueryAndMatchesCurrentEpisode() throws {
    let epJSON = """
      {
        "item_id": "ep-2",
        "server": "",
        "item_type": "Episode",
        "media_type": "电视剧",
        "title": "第二集",
        "series_id": "series-42",
        "season_id": "season-1",
        "season_number": 1,
        "episode_number": 2
      }
      """
    let epDetail = try JSONDecoder().decode(
      MediaServerItemDetailDTO.self, from: Data(epJSON.utf8))
    let query = try #require(
      MediaServerEpisodeQueueResolver.seasonQuery(for: epDetail, fallbackServer: "Emby"))
    #expect(query.seriesID == "series-42")
    #expect(query.server == "Emby")
    #expect(query.seasonID == "season-1")
    #expect(query.seasonNumber == 1)

    let episodes = [
      MediaServerBrowseItemDTO(
        itemId: "ep-1", server: "Emby", itemType: "Episode", mediaType: "电视剧", title: "第一集",
        seasonNumber: 1, episodeNumber: 1),
      MediaServerBrowseItemDTO(
        itemId: "ep-2", server: "Emby", itemType: "Episode", mediaType: "电视剧", title: "第二集",
        seasonNumber: 1, episodeNumber: 2),
      MediaServerBrowseItemDTO(
        itemId: "ep-3", server: "Emby", itemType: "Episode", mediaType: "电视剧", title: "第三集",
        seasonNumber: 1, episodeNumber: 3),
    ]
    #expect(
      MediaServerEpisodeQueueResolver.matchedIndex(in: episodes, itemIDs: ["ep-2"]) == 1)
    #expect(
      MediaServerEpisodeQueueResolver.matchedIndex(in: episodes, itemIDs: ["missing"]) == nil)
    #expect(
      MediaServerEpisodeQueueResolver.matchedIndex(in: [episodes[0]], itemIDs: ["ep-1"]) == nil)

    let movieJSON = """
      {
        "item_id": "movie-1",
        "server": "Emby",
        "item_type": "Movie",
        "media_type": "电影",
        "title": "测试电影"
      }
      """
    let movieDetail = try JSONDecoder().decode(
      MediaServerItemDetailDTO.self, from: Data(movieJSON.utf8))
    #expect(
      MediaServerEpisodeQueueResolver.seasonQuery(for: movieDetail, fallbackServer: "Emby") == nil)
  }

  /// 剧集/分季容器页回退分集多版本时应保留完整版本列表、按条目隔离 `media_source_id`，并在切版本后重算音轨与字幕默认项。
  @Test func prePlaySelectionStateSupportsSeriesEpisodeFallbackAndPerItemIsolation() throws {
    let mainSourceJSON = """
      {
        "id": "src-main",
        "name": "防风少年 S01E13 1080p",
        "container": "mkv",
        "size": 344680628,
        "streams": [
          {"index": 0, "type": "video", "codec": "av1", "width": 1920, "height": 1080},
          {"index": 1, "type": "audio", "codec": "opus", "language": "jpn", "display_title": "日语", "is_default": true},
          {"index": 2, "type": "subtitle", "codec": "ass", "language": "chi", "display_title": "简中主线", "is_external": false}
        ]
      }
      """
    let ncSourceJSON = """
      {
        "id": "src-nc",
        "name": "NC.ver",
        "container": "mkv",
        "size": 339294420,
        "streams": [
          {"index": 0, "type": "video", "codec": "av1", "width": 1920, "height": 1080},
          {"index": 1, "type": "audio", "codec": "flac", "language": "eng", "display_title": "英语", "is_default": false},
          {"index": 2, "type": "audio", "codec": "opus", "language": "jpn", "display_title": "日语 NC", "is_default": true},
          {"index": 3, "type": "subtitle", "codec": "srt", "language": "eng", "display_title": "English", "is_default": true, "is_external": false},
          {"index": 4, "type": "subtitle", "codec": "srt", "language": "chi", "display_title": "简中 NC", "is_external": true, "subtitle_id": "sub-nc-zh"}
        ]
      }
      """
    let ep1SourceJSON = """
      {
        "id": "src-ep1",
        "name": "S01E01 1080p",
        "container": "mkv",
        "size": 310000000,
        "streams": [
          {"index": 0, "type": "video", "codec": "hevc", "width": 1920, "height": 1080},
          {"index": 1, "type": "audio", "codec": "aac", "language": "jpn", "display_title": "日语", "is_default": true}
        ]
      }
      """
    let decoder = JSONDecoder()
    let mainSource = try decoder.decode(MediaServerSourceDTO.self, from: Data(mainSourceJSON.utf8))
    let ncSource = try decoder.decode(MediaServerSourceDTO.self, from: Data(ncSourceJSON.utf8))
    let ep1Source = try decoder.decode(MediaServerSourceDTO.self, from: Data(ep1SourceJSON.utf8))

    var state = MediaServerPrePlaySelectionState()
    state.applyDetail(itemID: "series-1", mediaSources: [], preferChineseSub: true)
    #expect(state.activeSources.isEmpty)

    // 预加载 S01E01（单版本）
    state.applyEpisodeSources([ep1Source], for: "ep-1", activate: true, preferChineseSub: true)
    #expect(state.activeOwnerItemID == "ep-1")
    #expect(state.activeSources.count == 1)
    #expect(
      state.resolvedTrackSelection(for: "ep-1", preferChineseSub: true)?.mediaSourceID == "src-ep1")
    // 未加载的 S01E13 绝不会串用 S01E01 的 media_source_id
    #expect(state.resolvedTrackSelection(for: "ep-13", preferChineseSub: true) == nil)

    // 加载 S01E13（多版本）且此时它并非原播前卡展示条目 -> 应提示选择版本
    state.applyEpisodeSources(
      [mainSource, ncSource], for: "ep-13", activate: true, preferChineseSub: true)
    #expect(state.activeSources.count == 2)
    #expect(state.shouldPromptVersionPicker(for: "ep-13", wasAlreadyActivePreview: false) == true)
    #expect(state.shouldPromptVersionPicker(for: "ep-13", wasAlreadyActivePreview: true) == false)
    #expect(state.shouldPromptVersionPicker(for: "ep-1", wasAlreadyActivePreview: false) == false)

    // 选择 NC.ver 后应同步重算音轨（索引 1 的默认日语）与外挂中文字幕（sub-nc-zh）
    let rawPicked = state.selectSource(id: "src-nc", for: "ep-13", preferChineseSub: true)
    let picked = try #require(rawPicked)
    #expect(picked.mediaSourceID == "src-nc")
    #expect(picked.audioOrdinal == 1)
    #expect(picked.audioDisplayTitle == "日语 NC")
    #expect(picked.subtitleDisabled == false)
    #expect(picked.subtitleExternalID == "sub-nc-zh")
    #expect(state.shouldPromptVersionPicker(for: "ep-13", wasAlreadyActivePreview: false) == false)

    // 停播刷新重拉 S01E13 媒体源列表时，仍保留用户已选的 NC.ver
    state.applyEpisodeSources(
      [mainSource, ncSource], for: "ep-13", activate: true, preferChineseSub: true)
    #expect(state.activeSource?.id == "src-nc")
    #expect(
      state.resolvedTrackSelection(for: "ep-13", preferChineseSub: true)?.mediaSourceID == "src-nc")

    // 若服务端移除 NC.ver，刷新后应安全回落到现存首个版本
    state.applyEpisodeSources([mainSource], for: "ep-13", activate: true, preferChineseSub: true)
    #expect(state.activeSource?.id == "src-main")
    #expect(
      state.resolvedTrackSelection(for: "ep-13", preferChineseSub: true)?.mediaSourceID
        == "src-main")
  }

  /// 音乐卡片与详情使用音乐占位图标，专辑曲目按 browse(parent_id) 过滤排序并格式化为 m:ss。
  @Test func musicArtworkSymbolsAndAlbumTrackLoaderMatchWebContract() throws {
    #expect(MediaServerItemKind(rawItemType: "MusicAlbum").isMusic)
    #expect(MediaServerItemKind(rawItemType: "Audio").isMusic)
    #expect(!MediaServerItemKind(rawItemType: "Movie").isMusic)
    #expect(MediaServerItemKind(rawItemType: "MusicAlbum").artworkFallbackSymbol == "opticaldisc")
    #expect(MediaServerItemKind(rawItemType: "Audio").artworkFallbackSymbol == "music.note")
    #expect(MediaServerItemKind(rawItemType: "Movie").artworkFallbackSymbol == "film")
    #expect(MediaServerItemKind(rawItemType: "Series").artworkFallbackSymbol == "tv")

    #expect(MediaServerAlbumTrackLoader.prefersSeasonEpisodesEndpoint(serverType: "navidrome"))
    #expect(!MediaServerAlbumTrackLoader.prefersSeasonEpisodesEndpoint(serverType: "local"))
    #expect(!MediaServerAlbumTrackLoader.prefersSeasonEpisodesEndpoint(serverType: "emby"))

    let query = MediaServerAlbumTrackLoader.browseQueryItems(
      server: "MoviePilot Local", albumID: "alb-1", startIndex: 0, limit: 100)
    #expect(query.contains(URLQueryItem(name: "server", value: "MoviePilot Local")))
    #expect(query.contains(URLQueryItem(name: "parent_id", value: "alb-1")))
    #expect(query.contains(URLQueryItem(name: "item_type", value: "Audio")))

    #expect(MediaServerAlbumTrackLoader.formatTrackDuration(225_000) == "3:45")
    #expect(MediaServerAlbumTrackLoader.formatTrackDuration(3_661_000) == "1:01:01")
    #expect(MediaServerAlbumTrackLoader.formatTrackDuration(500) == nil)

    // 服务端无显式曲号时保留本地媒体库原始顺序并剔除非音频和重复项。
    let localOrdered = [
      MediaServerBrowseItemDTO(itemId: "non-audio", itemType: "MusicAlbum", title: "无关专辑"),
      MediaServerBrowseItemDTO(itemId: "t1", itemType: "Audio", title: "床边故事", durationMs: 225_000),
      MediaServerBrowseItemDTO(itemId: "t2", itemType: "Audio", title: "说走就走", durationMs: 267_000),
      MediaServerBrowseItemDTO(itemId: "t1", itemType: "Audio", title: "床边故事重复"),
    ]
    let filteredLocal = MediaServerAlbumTrackLoader.filterAndSortTracks(localOrdered)
    #expect(filteredLocal.map(\.itemId) == ["t1", "t2"])
    #expect(filteredLocal.first?.formattedTrackDuration == "3:45")

    // 服务端提供碟号/曲号时按 (disc, track) 稳定排序。
    let rawJSON = """
      [
        {"item_id": "d2t1", "item_type": "Audio", "title": "第二碟首曲", "artist": "周杰伦", "disc_number": 2, "track_number": 1, "duration_ms": 210000},
        {"item_id": "d1t2", "item_type": "Audio", "title": "说走就走", "subtitle": "周杰伦", "disc_number": 1, "track_number": 2, "duration_ms": 267000},
        {"item_id": "d1t1", "item_type": "Audio", "title": "床边故事", "artist": "周杰伦", "disc_number": 1, "track_number": 1, "duration_ms": 225000}
      ]
      """
    let decoded = try JSONDecoder().decode(
      [MediaServerBrowseItemDTO].self, from: Data(rawJSON.utf8))
    let sorted = MediaServerAlbumTrackLoader.filterAndSortTracks(decoded)
    #expect(sorted.map(\.itemId) == ["d1t1", "d1t2", "d2t1"])
    #expect(sorted[0].resolvedArtist == "周杰伦")
    #expect(sorted[0].effectiveTrackNumber == 1)
    #expect(sorted[1].resolvedArtist == "周杰伦")
  }
}
