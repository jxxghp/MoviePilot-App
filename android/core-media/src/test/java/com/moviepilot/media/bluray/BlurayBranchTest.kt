package com.moviepilot.media.bluray

import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.MultipartPlaybackTimeline
import com.moviepilot.media.QueueTrackSpec
import com.moviepilot.media.expandMultipartPlayback
import com.moviepilot.media.initialPlaybackPositionMs
import java.nio.ByteBuffer
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 多片段剪辑、主角度与标题选择回归，夹具仅含合成的 MPLS 元数据。 */
class BlurayBranchTest {
    /** 构建一个带可选第二角度和音轨描述的主路径播放项。 */
    private fun item(name: String, start: Long, end: Long, angle: Boolean = false): ByteArray {
        val bytes = ByteBuffer.allocate(128)
        bytes.put(name.toByteArray()).put("M2TS".toByteArray())
        bytes.putShort(if (angle) 0x15 else 0x06).put(0).putInt(start.toInt()).putInt(end.toInt())
        bytes.position(32)
        if (angle) bytes.put(2).put(0).put("00099M2TS".toByteArray()).put(0)
        val table = bytes.position()
        bytes.putShort(0).putShort(0).put(1).put(1)
        bytes.position(table + 16)
        bytes.put(byteArrayOf(3, 1, 0x10, 0, 1, 0x1b))
        bytes.put(byteArrayOf(3, 1, 0x11, 0, 5, 0x83.toByte(), 0x61)).put("zho".toByteArray())
        bytes.putShort(table, (bytes.position() - table - 2).toShort())
        return bytes.array().copyOf(bytes.position())
    }

    /** 组装连续播放项并写入实际列表长度。 */
    private fun playlist(vararg items: ByteArray): ByteArray {
        val data = ByteBuffer.allocate(30 + items.sumOf { 2 + it.size })
        data.put("MPLS0200".toByteArray()).putInt(20).putLong(0)
        data.putInt(data.capacity() - 24).putShort(0).putShort(items.size.toShort()).putShort(0)
        items.forEach { data.putShort(it.size.toShort()).put(it) }
        return data.array()
    }

    /** 重用音视频文件的不同剪裁段均参与播放，第二角度不会被错误当成下一段。 */
    @Test
    fun primaryAngleKeepsOrderedCutsAndTrackData() {
        val bytes = playlist(
            item("00001", 45_000, 135_000, angle = true),
            item("00002", 2_147_480_000, 2_147_525_000),
            item("00001", 180_000, 270_000),
        )
        val result = requireNotNull(BlurayPlaylistParser.parse("00001.mpls", bytes))
        assertEquals(listOf("00001", "00002", "00001"), result.playitems.map { it.clipName })
        assertEquals(listOf(5, 6, 6), result.playitems.map { it.connectionCondition })
        assertEquals(listOf(2, 1, 1), result.playitems.map { it.angleCount })
        assertEquals(5.0, result.totalDurationSeconds, 0.0)
        assertEquals(2_147_525_000L, result.playitems[1].outTicks)
        assertEquals(180_000L, result.playitems.last().inTicks)
        assertEquals("中文 · TrueHD · 5.1", result.playitems.first().audioTracks.single().displayLabel)
    }

    /** 角度计数、偏移、片段名或列表长度损坏时整条拒绝，不能退化为首片段。 */
    @Test
    fun rejectsTruncatedOrEscapingItems() {
        val valid = item("00001", 0, 45_000)
        val badAngle = item("00002", 0, 45_000, angle = true).apply { this[32] = 0 }
        val truncated = item("00002", 0, 45_000, angle = true).copyOf(40)
        val bytes = playlist(valid, valid)
        listOf(
            playlist(valid, badAngle), playlist(valid, truncated), playlist(valid, item("../01", 0, 45_000)),
            playlist(valid, item("00002", 90_000, 45_000)), bytes.copyOf(bytes.size - 1),
            bytes.clone().apply { ByteBuffer.wrap(this).putInt(8, Int.MAX_VALUE) },
            bytes.clone().apply { ByteBuffer.wrap(this).putInt(20, 6 + valid.size + 2) },
        ).forEach { assertNull(BlurayPlaylistParser.parse("00000.mpls", it)) }
    }

    /** 短片段组成的主片长于同盘单文件特典，循环菜单不能靠重复同一剪裁胜出。 */
    @Test
    fun selectsMainProgramByCombinedUniqueCuts() {
        val a = item("00001", 0, 90_000)
        val b = item("00001", 90_000, 180_000)
        val main = BlurayPlaylistParser.parse("00001.mpls", playlist(a, b))!!
        val bonus = BlurayPlaylistParser.parse("00002.mpls", playlist(item("00002", 0, 135_000)))!!
        val menu = BlurayPlaylistParser.parse("00003.mpls", playlist(a, a, a))!!
        assertEquals(main, BlurayPlaylistParser.pickMainPlaylist(listOf(menu, bonus, main), mapOf("00002" to 999L)))
        assertEquals(6.0, menu.totalDurationSeconds, 0.0)
    }

    /** 直接点播不依赖前 512 个枚举项，章节按完整标题筛选，切换失败不能串到主片。 */
    @Test
    fun requestedPlaylistMustMatchNativeSelection() {
        val data = longArrayOf(98321, 120000, 45_000_000_000L, 2, 0, 60000, 60000, 119999, 120000)
        val info = requireNotNull(parseSelectedTitle(data, 98321))
        assertEquals(2, info.mainPlaylist)
        assertEquals(45_000_000_000L, info.size)
        assertEquals(listOf(0L, 60000L, 119999L), info.chapters.map { it.startMs })
        assertNull(parseSelectedTitle(data, 2))
        assertNull(parseSelectedTitle(longArrayOf(2, 100, 1), null))
        assertNull(parseSelectedTitle(longArrayOf(2, 100, 0, 2), 2))
    }

    /** 远程原盘特典沿用媒体身份以便切回，不读写主片断点，不参与分卷快进与自动连播。 */
    @Test
    fun supplementalTitleIsIsolatedFromMainTimeline() {
        val main = MediaPlaybackRequest(
            url = "http://127.0.0.1/disc", title = "合成片", itemId = "movie", mediaSourceId = "source",
            server = "library", isBlurayDisc = true, blurayMainFeature = true, partGroupId = "group",
            partDurationMs = 100000L, resumePositionMs = 62000L,
        )
        val extra = main.copy(blurayMainFeature = false, queue = listOf(main, main))
        assertTrue(extra.isSupplementalDiscTitle)
        assertFalse(extra.canAdvanceEpisodes)
        assertEquals(0L, extra.initialPlaybackPositionMs(78000L))
        assertNull(MultipartPlaybackTimeline.from(extra, 10000L))
        assertTrue(main.canAdvanceEpisodes)
        assertFalse(main.copy(blurayMenuSessionId = "menu").canAdvanceEpisodes)
        assertFalse(main.copy(blurayMenuMode = true).canAdvanceEpisodes)
    }

    /** 换标题只刷新同一个版本的播放地址，清空已关闭的环回流、转发头和上一个标题的轨道。 */
    @Test
    fun reselectingMainKeepsVersionAndDropsPreviousRoute() = runBlocking {
        val request = MediaPlaybackRequest(
            url = "http://127.0.0.1/disc", title = "合成片", server = "library", itemId = "movie",
            mediaSourceId = "source", isBlurayDisc = true, discPlaylist = 7,
            preferredAudioIndex = 2, preferredSubtitleId = "sub", streamHeaders = mapOf("Test" to "test"),
            originalResumeId = "original", proxyFallbackUrl = "https://example.invalid/stream",
        )
        val next = request.forDiscPlaylist(12)
        assertEquals(12, next.discPlaylist)
        assertEquals("original", next.localResumeId)
        assertEquals(QueueTrackSpec.MediaServerItem("movie", "library", "source"), next.lazySpec)
        assertEquals("", next.url)
        assertTrue(next.streamHeaders.isEmpty())
        assertNull(next.preferredAudioIndex)
        assertNull(next.preferredSubtitleId)
        assertNull(next.proxyFallbackUrl)
        assertEquals(0L, next.initialPlaybackPositionMs(78000L))
        assertEquals(next, expandMultipartPlayback(next) { _, _ -> error("不应重新展开分卷") })
    }
}
