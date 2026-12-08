package com.moviepilot.feature.library

import com.moviepilot.media.bluray.BlurayPlaylistParser
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class BlurayPlaylistParserTest {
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
