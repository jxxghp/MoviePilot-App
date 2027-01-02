package com.moviepilot.tv

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material.icons.rounded.VideoLibrary
import com.moviepilot.rustbridge.MediaLibraryStatusDto
import com.moviepilot.rustbridge.MediaPlaybackManifestDto
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MusicAlbumDto
import org.junit.Assert.*
import org.junit.Test

/** TV 队列延迟解析、会话隔离及不可播放条目回归。 */
class TvPlaybackTest {
    /** 服务清单控制片库入口：有服务时默认进入片库，无服务时自动隐藏片库并回退至发现。 */
    @Test fun libraryTabFollowsVisibleMediaServers() {
        val visible = tvPrimaryTabs(hasMediaServer = true)
        val hidden = tvPrimaryTabs(hasMediaServer = false)
        assertEquals(
            listOf(TvNavTab.Library, TvNavTab.Discover, TvNavTab.Subscribe, TvNavTab.Calendar, TvNavTab.Music),
            visible,
        )
        assertEquals(
            listOf(TvNavTab.Discover, TvNavTab.Subscribe, TvNavTab.Calendar, TvNavTab.Music),
            hidden,
        )
        assertEquals(TvNavTab.Library, tvDefaultTab(hasMediaServer = true))
        assertEquals(TvNavTab.Discover, tvDefaultTab(hasMediaServer = false))
    }

    /** 媒体库缺图大图标按 type 与名称准确区分音乐、电影、剧集与默认媒体库。 */
    @Test fun libraryFallbackIconMatchesMediaTypes() {
        assertEquals(Icons.Rounded.MusicNote, tvLibraryFallbackIcon(MediaServerLibraryDto(name = "音乐", type = "music")))
        assertEquals(Icons.Rounded.Movie, tvLibraryFallbackIcon(MediaServerLibraryDto(name = "电影", type = "movies")))
        assertEquals(Icons.Rounded.Tv, tvLibraryFallbackIcon(MediaServerLibraryDto(name = "电视剧", type = "tvshows")))
        assertEquals(Icons.Rounded.VideoLibrary, tvLibraryFallbackIcon(MediaServerLibraryDto(name = "综合库", type = "")))
        assertTrue(isTvMusicLibrary(MediaServerLibraryDto(name = "音乐", type = "music")))
        assertFalse(isTvMusicLibrary(MediaServerLibraryDto(name = "电影", type = "movies")))
    }

    /** 入库状态可来自不同服务，缺少任一定位字段或撤权时仍可订阅，不能打开失效条目。 */
    @Test fun discoveryRequiresAuthorizedLibraryTarget() {
        val match = MediaLibraryStatusDto(inLibrary = true, server = "MoviePilot Local", itemId = "movie")
        assertEquals(match, match.tvLibraryTarget())
        assertEquals("Home", match.copy(server = "Home").tvLibraryTarget()?.server)
        assertNull(match.copy(server = " ").tvLibraryTarget())
        assertNull(match.copy(itemId = "").tvLibraryTarget())
        assertNull(match.copy(inLibrary = false, subscribed = true).tvLibraryTarget())
    }

    /** 切集采用目标集的实际地址、进度和会话，保留原始队列与语言选择。 */
    @Test fun resolvesSelectedEpisode() {
        val queue = listOf("a", "b").map { MediaServerBrowseItemDto(itemId = it).tvQueueItem("server") }
        val next = queue[1].copy(queue = queue, queueIndex = 1, preferredAudioLang = "zh")
        val result = requireNotNull(next.withTvManifest(MediaPlaybackManifestDto(
            contentUrl = "https://media/b", playSessionId = "second", resumePositionMs = 41000,
            activeRouteKind = "server_lan", proxyFallbackUrl = "https://mp/b",
        ), "https://mp", false))
        assertEquals("b", result.itemId)
        assertEquals("second", result.playSessionId)
        assertEquals(41000L, result.resumePositionMs)
        assertEquals("zh", result.preferredAudioLang)
        assertEquals("https://media/b", result.url)
        assertEquals("https://mp/b", result.proxyFallbackUrl)
        assertEquals(1, result.queueIndex)
        assertSame(queue, result.queue)
        assertNull(result.lazySpec)
        assertNotNull(queue[1].lazySpec)
    }

    /** 推荐专辑不得错播另一位歌手的同名作品。 */
    @Test fun requiresMatchingArtist() {
        val album = MusicAlbumDto(title = "同名专辑", artist = "歌手甲")
        val local = MediaServerBrowseItemDto(type = "MusicAlbum", title = album.title, subtitle = "歌手甲 · 2026")
        assertTrue(local.matchesTvAlbum(album))
        assertFalse(local.copy(subtitle = "歌手乙").matchesTvAlbum(album))
    }

    /** 禁止将专辑容器、视频或空清单交给音频播放引擎。 */
    @Test fun rejectsInvalidAudio() {
        val song = MediaServerBrowseItemDto(itemId = "track").tvQueueItem("server", true)
        val manifest = MediaPlaybackManifestDto(contentUrl = "https://media/song")
        assertNull(song.withTvManifest(manifest, "", false))
        assertNull(song.withTvManifest(manifest.copy(mediaType = "audio", contentUrl = ""), "", false))
        assertNotNull(song.withTvManifest(manifest.copy(mediaType = "audio"), "", false))
    }

    /** 媒体服务器按倒序返回分季时，默认仍优先进入第 1 季并跳过第 0 季特别篇。 */
    @Test fun prefersLowestRegularSeason() {
        val s0 = MediaServerBrowseItemDto(itemId = "s0", seasonNumber = 0)
        val s2 = MediaServerBrowseItemDto(itemId = "s2", seasonNumber = 2)
        val s1 = MediaServerBrowseItemDto(itemId = "s1", seasonNumber = 1)
        assertEquals(s1, preferredTvSeason(listOf(s2, s1, s0)))
        assertEquals(s0, preferredTvSeason(listOf(s0)))
        assertNull(preferredTvSeason(emptyList()))
    }

    /** 音乐单曲即便未显式传 audio=true，加入队列后也必须自动识别为音频并避免误拉起视频黑屏播放器。 */
    @Test fun audioTrackAutoMarksQueueItemAsAudio() {
        val track = MediaServerBrowseItemDto(itemId = "t1", type = "Audio", title = "夜曲")
        val video = MediaServerBrowseItemDto(itemId = "v1", type = "Episode", title = "第 1 集")
        assertTrue(track.tvQueueItem("Emby").isAudio)
        assertFalse(video.tvQueueItem("Emby").isAudio)
    }

    /** 电视端后台音乐队列按顺序、列表循环、单曲循环与随机规则正确推进。 */
    @Test fun nextAudioTrackHonorsRepeatAndShuffle() {
        assertEquals(1, nextTvAudioTrackIndex(3, 0, androidx.media3.common.Player.REPEAT_MODE_OFF, false))
        assertNull(nextTvAudioTrackIndex(3, 2, androidx.media3.common.Player.REPEAT_MODE_OFF, false))
        assertEquals(0, nextTvAudioTrackIndex(3, 2, androidx.media3.common.Player.REPEAT_MODE_ALL, false))
        assertEquals(2, nextTvAudioTrackIndex(3, 2, androidx.media3.common.Player.REPEAT_MODE_ONE, false))
        val shuffled = nextTvAudioTrackIndex(3, 1, androidx.media3.common.Player.REPEAT_MODE_OFF, true, kotlin.random.Random(42))
        assertNotNull(shuffled)
        assertNotEquals(1, shuffled)
    }

    /** 清单缺少剧名/季集号时必须回落保留队列原有元数据，防止片头片尾剧集键退化。 */
    @Test fun withTvManifestPreservesQueueSeriesMetadataFallback() {
        val dto = MediaServerBrowseItemDto(
            itemId = "ep3",
            title = "第 3 集 · 燃烧磨坊",
            seriesName = "权力的游戏前传：龙族",
            seasonNumber = 2,
            episodeNumber = 3,
            durationMs = 3_600_000L,
            thumb = "http://emby/thumb.jpg",
            poster = "http://emby/poster.jpg",
        )
        val item = dto.tvQueueItem("Emby")
        assertEquals(2, item.seasonNumber)
        assertEquals(3, item.episodeNumber)
        assertEquals(3_600_000L, item.episodeDurationMs)
        assertEquals("权力的游戏前传：龙族", item.seriesName)
        assertEquals("http://emby/thumb.jpg", item.artworkUrl)

        val resolved = requireNotNull(
            item.withTvManifest(
                MediaPlaybackManifestDto(contentUrl = "https://media/ep3"),
                "https://mp",
                false,
            ),
        )
        assertEquals("权力的游戏前传：龙族", resolved.seriesName)
        assertEquals(2, resolved.seasonNumber)
        assertEquals(3, resolved.episodeNumber)
    }

    /** 详情页选季排序、20 集区间切分、推荐续播集定位与去重标题格式化。 */
    @Test fun detailSeasonRangesAndEpisodeDisplayWorkCleanly() {
        val s0 = MediaServerBrowseItemDto(itemId = "s0", seasonNumber = 0)
        val s2 = MediaServerBrowseItemDto(itemId = "s2", seasonNumber = 2, playedPercentage = 35.0)
        val s1 = MediaServerBrowseItemDto(itemId = "s1", seasonNumber = 1, played = true)
        assertEquals(listOf(s1, s2, s0), sortTvSeasonsForDisplay(listOf(s2, s0, s1)))
        assertEquals(s2, recommendedTvSeason(listOf(s2, s0, s1)))
        assertEquals("特别篇", formatTvSeasonLabel(s0))
        assertEquals("第 2 季", formatTvSeasonLabel(s2))

        val shortEps = (1..20).map { MediaServerBrowseItemDto(itemId = "e$it", episodeNumber = it) }
        assertTrue(buildTvEpisodeRanges(shortEps).isEmpty())

        val longEps = (1..55).map { MediaServerBrowseItemDto(itemId = "e$it", episodeNumber = it, played = it <= 22) }
        val ranges = buildTvEpisodeRanges(longEps)
        assertEquals(listOf("1-20", "21-40", "41-55"), ranges.map { it.label })
        assertEquals(22, recommendedTvEpisodeIndex(longEps))
        assertEquals(1, rangeIndexForEpisode(ranges, 22))

        val resuming = MediaServerBrowseItemDto(
            itemId = "e5",
            title = "第 5 集 · 灰质",
            episodeNumber = 5,
            durationMs = 2_880_000L,
            resumePositionMs = 1_100_000L,
            premiereDate = "2008-02-24T00:00:00Z",
        )
        val display = formatTvEpisodeCardDisplay(resuming, 4)
        assertEquals("第 5 集", display.episodeLabel)
        assertEquals("灰质", display.title)
        assertEquals("看到 18:20", display.stillBandText)
        assertEquals("2008-02-24", display.airDate)
        assertNotNull(display.progressFraction)
    }

    /** 继续观看直播标题去重、全局焦点记忆器冻结恢复与 Base64 data URI 严格校验。 */
    @Test fun continueWatchingTitleFocusMemoryAndBase64Guard() {
        val ep = com.moviepilot.rustbridge.ContinueWatchingItem(
            id = "e1",
            title = "海尔兄弟",
            subtitle = "S1:1 - 海尔归来",
        )
        assertEquals("海尔兄弟 · S1:1 - 海尔归来", formatContinueWatchingPlaybackTitle(ep))
        assertEquals("阿凡达", formatContinueWatchingPlaybackTitle(ep.copy(title = "阿凡达", subtitle = "阿凡达")))

        assertTrue(isBase64ImageDataUri("data:image/png;base64,iVBORw0KGgo="))
        assertFalse(isBase64ImageDataUri("data:image/svg+xml,<svg/>"))
        assertFalse(isBase64ImageDataUri("https://example.com/a.png"))

        val memory = TvFocusMemory()
        assertFalse(memory.hasTarget())
        var restoredCount = 0
        memory.recordAction {
            restoredCount++
            true
        }
        assertTrue(memory.restore())
        assertEquals(1, restoredCount)
        memory.trackingEnabled = false
        memory.recordAction { false }
        assertTrue(memory.restore())
        assertEquals(2, restoredCount)
        memory.trackingEnabled = true
        memory.clear()
        assertFalse(memory.hasTarget())
    }

    /** 标记已看仅针对电影与单集：剧集详情指向当前聚焦单集，合集与音乐不展示。 */
    @Test fun playedToggleResolvesMovieAndFocusedEpisodeOnly() {
        val movie = com.moviepilot.rustbridge.MediaServerItemDetailDto(itemId = "m1", server = "emby", itemType = "Movie", played = false)
        val movieTarget = resolveTvPlayedTarget(movie, "emby", isSeries = false, isBoxSet = false, seasonEpisodes = emptyList(), activeEpisodeIndex = 0)
        assertNotNull(movieTarget)
        assertEquals("m1", movieTarget?.itemId)
        assertNull(movieTarget?.episodeLabel)

        val series = com.moviepilot.rustbridge.MediaServerItemDetailDto(itemId = "s1", server = "emby", itemType = "Series")
        val episodes = listOf(
            MediaServerBrowseItemDto(itemId = "ep1", title = "第 1 集", episodeNumber = 1, played = true),
            MediaServerBrowseItemDto(itemId = "ep2", title = "第 2 集", episodeNumber = 2, played = false),
            MediaServerBrowseItemDto(itemId = "ep3", title = "第 3 集", episodeNumber = 3, played = false),
        )
        val focusedTarget = resolveTvPlayedTarget(series, "emby", isSeries = true, isBoxSet = false, seasonEpisodes = episodes, activeEpisodeIndex = 2)
        assertNotNull(focusedTarget)
        assertEquals("ep3", focusedTarget?.itemId)
        assertEquals("第 3 集", focusedTarget?.episodeLabel)
        assertEquals(2, focusedTarget?.episodeIndex)

        val boxSet = com.moviepilot.rustbridge.MediaServerItemDetailDto(itemId = "b1", server = "emby", itemType = "BoxSet")
        assertNull(resolveTvPlayedTarget(boxSet, "emby", isSeries = false, isBoxSet = true, seasonEpisodes = emptyList(), activeEpisodeIndex = 0))
        val music = com.moviepilot.rustbridge.MediaServerItemDetailDto(itemId = "a1", server = "emby", itemType = "Audio")
        assertNull(resolveTvPlayedTarget(music, "emby", isSeries = false, isBoxSet = false, seasonEpisodes = emptyList(), activeEpisodeIndex = 0))
    }
}
