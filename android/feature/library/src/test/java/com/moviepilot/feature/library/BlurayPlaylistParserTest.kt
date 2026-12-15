package com.moviepilot.feature.library

import com.moviepilot.media.bluray.BlurayPlaylistParser
import com.moviepilot.rustbridge.StorageFileDto
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 校验蓝光文件识别和正片播放列表选择。 */
class BlurayPlaylistParserTest {
    /** 旧版存储缺少 extension 时仍能识别 ISO，目录和普通文件维持原行为。 */
    @Test
    fun recognizesIsoWithOrWithoutAnExtensionField() {
        assertTrue(StorageFileDto(name = "Disc.ISO").isBlurayIso())
        assertTrue(StorageFileDto(name = "Disc", extension = "iso").isBlurayIso())
        assertTrue(StorageFileDto(name = "Disc.ISO", extension = "").isBlurayIso())
        assertFalse(StorageFileDto(name = "Disc.ISO", type = "dir").isBlurayIso())
        assertFalse(StorageFileDto(name = "Disc.m2ts").isBlurayIso())
    }

    /** 正片选时长最长的播放列表并返回片段名称。 */
    @Test
    fun picksLongestPlaylistAndReturnsMainClip() {
        val short = buildMpls("00004", 5.2)
        val long = buildMpls("00002", 106.6)
        val playlists = listOfNotNull(
            BlurayPlaylistParser.parse("00004.mpls", short),
            BlurayPlaylistParser.parse("00002.mpls", long),
        )
        val main = BlurayPlaylistParser.pickMainPlaylist(playlists)
        assertNotNull(main)
        assertEquals("00002.mpls", main?.fileName)
        assertEquals("00002", main?.longestPlayitem?.clipName)
        assertEquals(106.6, (main?.totalDurationSeconds ?: 0.0) / 60.0, 0.2)
    }

    /** 非 MPLS 数据无法被误识别为播放列表。 */
    @Test
    fun rejectsNonMplsBytes() {
        assertNull(BlurayPlaylistParser.parse("bad.mpls", ByteArray(64)))
    }

    /** 构造一个只包含单个 M2TS 播放项的最小 MPLS。 */
    private fun buildMpls(clip: String, minutes: Double): ByteArray {
        val outTime = (minutes * 60.0 * 45_000.0).toLong().coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        val playitemLength = 20
        val playlistLength = 2 + 2 + 2 + 2 + playitemLength
        val buffer = ByteBuffer.allocate(20 + 4 + playlistLength)
        buffer.put("MPLS".toByteArray(Charsets.US_ASCII))
        buffer.putInt(0x0200)
        buffer.putInt(20)
        buffer.putInt(0)
        buffer.putInt(0)
        buffer.putInt(playlistLength)
        buffer.putShort(0)
        buffer.putShort(1)
        buffer.putShort(0)
        buffer.putShort(playitemLength.toShort())
        buffer.put(clip.padEnd(5, '0').toByteArray(Charsets.US_ASCII))
        buffer.put("M2TS".toByteArray(Charsets.US_ASCII))
        buffer.putShort(0)
        buffer.put(0.toByte())
        buffer.putInt(0)
        buffer.putInt(outTime)
        return buffer.array()
    }
}
