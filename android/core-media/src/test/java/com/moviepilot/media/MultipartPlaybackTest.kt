package com.moviepilot.media

import com.moviepilot.rustbridge.MediaServerItemDetailDto
import com.moviepilot.rustbridge.MediaServerPartDto
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

/** 验证选定版本发现、选段起播、同季续接与累计进度，不访问真实账号。 */
class MultipartPlaybackTest {
    /** 另一版本只展开自己的分段，所选第二段不继承首段的音轨序号或字幕标识。 */
    @Test fun selectedVersionReplacesOnlyCurrentEpisodeAndStartsChosenPart() = runBlocking {
        val calls = mutableListOf<String>()
        val before = MediaPlaybackRequest("", "上一集", itemId = "ep0")
        val after = MediaPlaybackRequest("", "下一集", itemId = "ep2")
        val request = MediaPlaybackRequest("", "当前集", itemId = "ep1", server = "Home", mediaSourceId = "alternate",
            queue = listOf(before, MediaPlaybackRequest("", "当前集", itemId = "ep1"), after), queueIndex = 1,
            requestedPartItemId = "alt-cd2", preferredAudioIndex = 7, preferredSubtitleId = "first-sub", preferredAudioLang = "zh")
        val plan = expandMultipartPlayback(request) { id, _ ->
            calls += id
            MediaServerItemDetailDto(itemId = id, serverType = "jellyfin", parts = if (id == "alternate") listOf(
                MediaServerPartDto("alt-cd1", 1, durationMs = 60_000, mediaSourceId = "src1"),
                MediaServerPartDto("alt-cd2", 2, durationMs = 90_000, mediaSourceId = "src2"),
            ) else listOf(MediaServerPartDto("wrong-cd1", 1), MediaServerPartDto("wrong-cd2", 2)))
        }!!
        assertEquals(listOf("ep1", "alternate"), calls)
        assertEquals(listOf("ep0", "alt-cd1", "alt-cd2", "ep2"), plan.queue.map { it.itemId })
        assertEquals(2, plan.queueIndex)
        assertEquals("alt-cd2", plan.itemId)
        assertEquals("src2", (plan.lazySpec as QueueTrackSpec.MediaServerItem).mediaSourceId)
        assertNull(plan.preferredAudioIndex)
        assertNull(plan.preferredSubtitleId)
        assertEquals("zh", plan.preferredAudioLang)
        val timeline = MultipartPlaybackTimeline.from(plan, 90_000)!!
        assertEquals(60_000L, timeline.offsetMs)
        assertEquals(150_000L, timeline.durationMs)
        assertEquals(2 to 15_000L, timeline.target(75_000))
        assertEquals(1 to 0L, timeline.target(0))
    }

    /** 旧接口和版本详情查询失败均维持原播放；显式选段失效时不能误播首段。 */
    @Test fun missingOrFailedVersionPartsNeverBorrowTheMainQueue() = runBlocking {
        val request = MediaPlaybackRequest("test", "影片", itemId = "main", mediaSourceId = "alternate")
        val result = expandMultipartPlayback(request) { id, _ ->
            if (id == "main") MediaServerItemDetailDto(itemId = id, serverType = "emby",
                parts = listOf(MediaServerPartDto("main", 1), MediaServerPartDto("wrong", 2))) else null
        }
        assertEquals(request, result)
        assertEquals(request, expandMultipartPlayback(request) { _, _ -> MediaServerItemDetailDto() })
        assertNull(expandMultipartPlayback(request.copy(requestedPartItemId = "gone")) { _, _ -> null })
    }
}
