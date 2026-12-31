package com.moviepilot.media.bluray

private const val M2TS_PACKET = 192
private const val FRAME_TICKS = 2880L // 48 kHz 下的 1536 个采样，以 90 kHz 表示。
private const val WINDOW = 128 * M2TS_PACKET
private val bitrates = intArrayOf(32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448, 512, 576, 640)

/** 只记录已核验的 AC-3 帧时间与完整 PES 长度。 */
private data class AudioFrame(val pts: Long, val length: Int)

/** 无符号读取传输包头字段。 */
private fun ByteArray.u(at: Int): Int = this[at].toInt() and 255

/** 从未加密的私有流读取单帧 48 kHz AC-3，拒绝扩展格式、截断与非法标志。 */
private fun ByteArray.ac3Frame(at: Int, end: Int): AudioFrame? {
    if (at + 21 > end || u(at) != 0 || u(at + 1) != 0 || u(at + 2) != 1 || u(at + 3) != 0xbd ||
        u(at + 6) and 0xf0 != 0x80 || u(at + 7) and 0xc0 != 0x80 || u(at + 8) < 5) return null
    val frame = at + 9 + u(at + 8)
    if (frame + 7 > end || u(frame) != 0x0b || u(frame + 1) != 0x77 || u(frame + 5) shr 3 > 8) return null
    val rate = bitrates.getOrNull(u(frame + 4) shr 1) ?: return null
    val length = 6 + (u(at + 4) shl 8) + u(at + 5)
    if (length != frame - at + rate * 4) return null
    val t = at + 9
    if (u(t) and 0xf1 != 0x21 || u(t + 2) and 1 != 1 || u(t + 4) and 1 != 1) return null
    val pts = ((u(t).toLong() and 14) shl 29) or (u(t + 1).toLong() shl 22) or
        ((u(t + 2).toLong() and 254) shl 14) or (u(t + 3).toLong() shl 7) or (u(t + 4).toLong() shr 1)
    return AudioFrame(pts, length)
}

/**
 * libbluray 按 IN 点过滤时可能将下一段里补齐上一段结尾的音频包置为空 PID。
 * 只有前后同轨帧、空包中的完整 PES、连续计数器和时间戳逐一吻合时才接回，最多三帧。
 */
internal fun ac3JoinPackets(data: ByteArray, boundary: Int, pts: Long, pid: Int): List<Int> {
    if (pid !in 0x1100..0x111f || boundary !in M2TS_PACKET until data.size ||
        boundary % M2TS_PACKET != 0 || data.size % M2TS_PACKET != 0) return emptyList()
    /** M2TS 包包含四字节到达时间，后接标准 TS 包头。 */
    fun stream(at: Int) = ((data.u(at + 5) and 31) shl 8) or data.u(at + 6)
    val start = (boundary - M2TS_PACKET downTo 0 step M2TS_PACKET).firstOrNull {
        stream(it) == pid && data.u(it + 5) and 64 != 0
    } ?: return emptyList()
    var expectedCc = data.u(start + 7) and 15
    var expectedPts = -1L
    var remaining = 0
    val restore = mutableListOf<Int>()
    for (at in start until data.size step M2TS_PACKET) {
        if (data.u(at + 4) != 0x47) return emptyList()
        val type = stream(at)
        val flags = data.u(at + 7)
        val masked = at >= boundary && type == 0x1fff
        if (type != pid && !masked) continue
        if (masked && flags and 0x10 == 0 && remaining == 0) continue
        if (flags and 0xd0 != 0x10 || data.u(at + 5) and 0x80 != 0 || flags and 15 != expectedCc) return emptyList()
        expectedCc = (expectedCc + 1) and 15
        val extra = if (flags and 32 != 0) data.u(at + 8) + 1 else 0
        val payload = at + 8 + extra
        val end = at + M2TS_PACKET
        if (payload >= end || (extra > 1 && data.u(at + 9) and 0x80 != 0)) return emptyList()
        if (data.u(at + 5) and 64 != 0) {
            if (remaining != 0) return emptyList()
            val frame = data.ac3Frame(payload, end) ?: return emptyList()
            if (expectedPts >= 0 && frame.pts != expectedPts) return emptyList()
            if (at >= boundary && !masked) {
                return if (frame.pts in pts until pts + FRAME_TICKS) restore else emptyList()
            }
            if (frame.pts !in pts - 4 * FRAME_TICKS until pts) return emptyList()
            remaining = frame.length
            expectedPts = frame.pts + FRAME_TICKS
        } else if (at >= boundary && !masked) return emptyList()
        remaining -= end - payload
        if (remaining < 0) return emptyList()
        if (masked) restore.add(at)
    }
    return emptyList()
}

/** 只在读到拼接区间时检查相邻的有限窗口，缓存通过校验的 PID 字节位置，供任意 Range 复用。 */
internal class Ac3Joins(joins: LongArray, private val size: Long) {
    /** 每个拼接点单独记录检查结果，避免重复读取远程原盘。 */
    private class Join(val offset: Long, val pts: Long, val pid: Int) {
        var packets: List<Long>? = null
    }

    private val entries = (0 until joins.size - 2 step 3).map {
        Join(joins[it], joins[it + 1], joins[it + 2].toInt())
    }.filter { it.offset in M2TS_PACKET.toLong() until size && it.offset % M2TS_PACKET == 0L }.sortedBy { it.offset }

    /** 当前播放列表无需 AC-3 跨段拼接修补时可安全走直读快路径。 */
    val isEmpty: Boolean
        get() = entries.isEmpty()

    /** 与实际读操作共用光盘锁，只在已确认的两个 PID 字节内改动，支持单字节读取。 */
    fun read(handle: Long, position: Long, buffer: ByteArray, length: Int): Int {
        val first = entries.indexOfFirst { it.offset + WINDOW > position && it.offset < position + length }
        if (first < 0) return BlurayNative.readPlaylistAt(handle, position, buffer, length)
        for (index in first until entries.size) {
            val entry = entries[index]
            if (entry.offset >= position + length) break
            if (entry.packets != null) continue
            val begin = maxOf(0L, entry.offset - WINDOW)
            val window = ByteArray((minOf(size, entry.offset + WINDOW) - begin).toInt())
            val count = BlurayNative.readPlaylistAt(handle, begin, window, window.size)
            entry.packets = if (count != window.size) emptyList() else {
                ac3JoinPackets(window, (entry.offset - begin).toInt(), entry.pts, entry.pid).map { begin + it }
            }
        }
        val count = BlurayNative.readPlaylistAt(handle, position, buffer, length)
        if (count <= 0) return count
        for (index in first until entries.size) {
            val entry = entries[index]
            if (entry.offset >= position + count) break
            for (packet in entry.packets.orEmpty()) {
                val high = (packet + 5 - position).toInt()
                if (high in 0 until count && buffer.u(high) and 31 == 31) {
                    buffer[high] = ((buffer.u(high) and 0xe0) or (entry.pid shr 8)).toByte()
                }
                if (high + 1 in 0 until count && buffer.u(high + 1) == 255) buffer[high + 1] = entry.pid.toByte()
            }
        }
        return count
    }
}
