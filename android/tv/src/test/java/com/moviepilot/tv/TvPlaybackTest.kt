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
}
