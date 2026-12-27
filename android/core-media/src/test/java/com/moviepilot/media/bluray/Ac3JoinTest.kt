package com.moviepilot.media.bluray

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 用独立生成的 M2TS 包验证跨片段的 AC-3 音轨恢复，帧头之后均为零填充。 */
class Ac3JoinTest {
    private val packet = 192
    private val audioPid = 0x1100
    private val nullPid = 0x1fff
    private val boundary = 3 * packet
    private val boundaryPts = 54_630_000L
    private val interval = 2_880L
    private val nextPts = boundaryPts + 720L

    /** 构造携带连续计数器的传输包，末包用适配字段精确补齐到 192 字节。 */
    private fun transport(pid: Int, cc: Int, start: Boolean, payload: ByteArray): ByteArray {
        val data = ByteArray(packet)
        data[4] = 0x47
        data[5] = ((pid shr 8) or 0x20 or (if (start) 0x40 else 0)).toByte()
        data[6] = pid.toByte()
        val padding = 184 - payload.size
        data[7] = ((if (padding > 0) 0x30 else 0x10) or (cc and 15)).toByte()
        if (padding > 0) {
            data[8] = (padding - 1).toByte()
            if (padding > 2) data.fill(0xff.toByte(), 10, 8 + padding)
        }
        payload.copyInto(data, 8 + padding)
        return data
    }

    /** 单帧为 48 kHz、96 kbps、384 字节。PES 长度包含 8 字节扩展头和完整音频帧。 */
    private fun frame(pid: Int, cc: Int, pts: Long): ByteArray {
        val pes = ByteArray(14 + 384)
        byteArrayOf(
            0, 0, 1, 0xbd.toByte(), 1, 0x88.toByte(), 0x84.toByte(), 0x80.toByte(), 5,
            (0x21 or (((pts ushr 30).toInt() and 7) shl 1)).toByte(),
            (pts ushr 22).toByte(), ((pts ushr 14).toInt() or 1).toByte(),
            (pts ushr 7).toByte(), ((pts shl 1).toInt() or 1).toByte(),
            0x0b, 0x77, 0, 0, 0x0c, 0x40, 0x40,
        ).copyInto(pes)
        return transport(pid, cc, true, pes.copyOfRange(0, 184)) +
            transport(pid, cc + 1, false, pes.copyOfRange(184, 368)) +
            transport(pid, cc + 2, false, pes.copyOfRange(368, pes.size))
    }

    /** 组装接缝前后可见音轨，候选帧间交织其他 PID，计数器在第二个候选帧末尾回绕。 */
    private fun stream(missing: Int = 2): ByteArray {
        var data = frame(audioPid, 8, nextPts - (missing + 1) * interval)
        repeat(missing) { index ->
            data += transport(0x1011, index, false, ByteArray(184))
            data += frame(nullPid, 11 + 3 * index, nextPts - (missing - index) * interval)
        }
        return data + frame(audioPid, 11 + 3 * missing, nextPts)
    }

    /** 始终传入以字节表示的接缝位置和以 90 kHz 表示的时间。 */
    private fun recover(data: ByteArray): List<Int> = ac3JoinPackets(data, boundary, boundaryPts, audioPid)

    /** 连续音频保持原状，缺一帧或两帧时只恢复对应的完整音频包。 */
    @Test
    fun selectsOnlyCompleteMissingFrames() {
        assertTrue(recover(stream(0)).isEmpty())
        assertEquals(listOf(4, 5, 6).map { it * packet }, recover(stream(1)))
        assertEquals(listOf(4, 5, 6, 8, 9, 10).map { it * packet }, recover(stream()))
    }

    /** 前后任一侧或候选帧内出现计数器断开，整组放弃，不能仅恢复另一帧。 */
    @Test
    fun rejectsBrokenContinuity() {
        for (index in listOf(2, 4, 5, 9, 10, 11)) {
            val data = stream()
            val offset = index * packet + 7
            data[offset] = (data[offset].toInt() xor 1).toByte()
            assertTrue("CC at packet $index", recover(data).isEmpty())
        }
    }

    /** 前帧、候选帧和后帧均须以 2880 时钟单位连续衔接，且必须位于同一条音轨。 */
    @Test
    fun rejectsUnrelatedTimelineOrTrack() {
        for (index in listOf(0, 4, 8, 11)) {
            val data = stream()
            val offset = index * packet + 20
            data[offset] = (data[offset].toInt() xor 0x10).toByte()
            assertTrue("PTS at packet $index", recover(data).isEmpty())
        }
        // 即使 PTS 和 CC 都连续，适配字段声明的时间线重置也不能忽略。
        val discontinuous = stream()
        discontinuous[6 * packet + 9] = 0x80.toByte()
        assertTrue(recover(discontinuous).isEmpty())
        assertTrue(ac3JoinPackets(stream(), boundary, boundaryPts, audioPid + 1).isEmpty())
        assertTrue(ac3JoinPackets(stream(), boundary, boundaryPts + 90_000, audioPid).isEmpty())
    }

    /** 缺同步字、采样率错误、PES 长度不符或音频负载截断时拒绝恢复。 */
    @Test
    fun rejectsInvalidHeadersAndIncompletePayload() {
        for (offset in listOf(4 * packet + 22, 8 * packet + 26, 4 * packet + 13, 6 * packet + 8)) {
            val data = stream()
            data[offset] = (data[offset].toInt() xor 0x40).toByte()
            assertTrue("invalid byte $offset", recover(data).isEmpty())
        }
        // 保留整包和后续时间锚点，只有末包的有效载荷少一个字节。
        val shortPes = stream()
        shortPes[6 * packet + 8] = 154.toByte()
        assertTrue(recover(shortPes).isEmpty())
        assertTrue(recover(stream().copyOf(10 * packet + 191)).isEmpty())
        assertTrue(recover(stream().copyOf(11 * packet)).isEmpty())
    }
}
