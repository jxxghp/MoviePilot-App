package com.moviepilot.media.engine

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap

/**
 * 零开销 BDAV M2TS（192 字节/包）→ 标准 MPEG-TS（188 字节/包）流式适配器：
 * - 首包自动嗅探：若偏移 `0` 非 `0x47`，而偏移 `4, 196, 388, 580, 772` 连续命中 `0x47`，
 *   判定为蓝光 192 字节 BDAV M2TS（含 4 字节 `TP_extra_header`），在内存中实时剥离每包前 4 字节；
 * - 精准 O(1) 字节偏移映射：逻辑偏移 `L` 直接映射到物理包 `pkt = L / 188`（`physPos = pkt * 192`），
 *   总长度换算为 `(physicalLength / 192) * 188`，确保蓝光 ISO / BDMV / 裸 `.m2ts` 支持秒级起播与精准跳转；
 * - 非 M2TS 流（MKV / MP4 / 标准 188 字节 TS / HLS）零拷贝直通，无任何额外内存或 CPU 开销。
 */
@OptIn(UnstableApi::class)
internal class M2tsToTsDataSource(
    private val upstream: DataSource,
    private val detectedCache: ConcurrentHashMap<String, Boolean>,
) : DataSource {

    private var currentUri: Uri? = null
    private var m2tsMode: Boolean = false
    private var passThroughProbeBuf: ByteArray? = null
    private var passThroughProbePos: Int = 0
    private var passThroughProbeLen: Int = 0

    // M2TS 转换缓冲：每次批量读取多个 192 字节包并一次剥离成连续 188 字节 TS 数据。
    private val rawBuf = ByteArray(RAW_CHUNK_PACKETS * BDAV_PACKET_SIZE)
    private var rawCarryLen: Int = 0
    private val tsBuf = ByteArray(RAW_CHUNK_PACKETS * TS_PACKET_SIZE)
    private var tsPos: Int = 0
    private var tsLen: Int = 0
    private var logicalBytesRemaining: Long = C.LENGTH_UNSET.toLong()
    private var upstreamEof: Boolean = false

    override fun addTransferListener(transferListener: TransferListener) {
        upstream.addTransferListener(transferListener)
    }

    override fun open(dataSpec: DataSpec): Long {
        resetBuffers()
        currentUri = dataSpec.uri
        val cacheKey = dataSpec.uri.toString()
        val cached = detectedCache[cacheKey]

        if (cached == false) {
            m2tsMode = false
            return upstream.open(dataSpec)
        }

        if (cached == true) {
            return openAsM2ts(dataSpec)
        }

        // 首次打开（通常为 offset=0 的探测）：先探读前 5 个 BDAV 包判断封装类型。
        if (dataSpec.position == 0L) {
            val rawLength = upstream.open(dataSpec)
            val probe = ByteArray(PROBE_BYTES)
            var got = 0
            while (got < PROBE_BYTES) {
                val n = upstream.read(probe, got, PROBE_BYTES - got)
                if (n == C.RESULT_END_OF_INPUT) {
                    upstreamEof = true
                    break
                }
                if (n > 0) got += n
            }
            val isM2ts = isBdavM2tsHeader(probe, got)
            detectedCache[cacheKey] = isM2ts
            if (!isM2ts) {
                m2tsMode = false
                passThroughProbeBuf = probe
                passThroughProbePos = 0
                passThroughProbeLen = got
                return rawLength
            }
            m2tsMode = true
            ingestRawBytes(probe, 0, got)
            val logicalTotal = if (rawLength != C.LENGTH_UNSET.toLong() && rawLength > 0L) {
                (rawLength / BDAV_PACKET_SIZE) * TS_PACKET_SIZE
            } else {
                C.LENGTH_UNSET.toLong()
            }
            logicalBytesRemaining = when {
                dataSpec.length != C.LENGTH_UNSET.toLong() -> dataSpec.length
                logicalTotal != C.LENGTH_UNSET.toLong() -> logicalTotal
                else -> C.LENGTH_UNSET.toLong()
            }
            return logicalBytesRemaining
        }

        // 非 0 偏移且尚无缓存：直接透传。
        m2tsMode = false
        return upstream.open(dataSpec)
    }

    private fun openAsM2ts(dataSpec: DataSpec): Long {
        m2tsMode = true
        val logicalStart = dataSpec.position.coerceAtLeast(0L)
        val startPacket = logicalStart / TS_PACKET_SIZE
        val intraPacketSkip = (logicalStart % TS_PACKET_SIZE).toInt()
        val physicalStart = startPacket * BDAV_PACKET_SIZE
        val physicalRequestLen = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
            val endLogical = logicalStart + dataSpec.length
            val endPacket = (endLogical + TS_PACKET_SIZE - 1L) / TS_PACKET_SIZE
            (endPacket - startPacket) * BDAV_PACKET_SIZE
        } else {
            C.LENGTH_UNSET.toLong()
        }
        val mappedSpec = dataSpec.buildUpon()
            .setPosition(physicalStart)
            .setLength(physicalRequestLen)
            .build()
        val openedPhysicalLen = upstream.open(mappedSpec)
        val availableLogicalFromPkt = if (openedPhysicalLen != C.LENGTH_UNSET.toLong() && openedPhysicalLen >= 0L) {
            ((openedPhysicalLen / BDAV_PACKET_SIZE) * TS_PACKET_SIZE - intraPacketSkip).coerceAtLeast(0L)
        } else {
            C.LENGTH_UNSET.toLong()
        }
        logicalBytesRemaining = when {
            dataSpec.length != C.LENGTH_UNSET.toLong() && availableLogicalFromPkt != C.LENGTH_UNSET.toLong() ->
                minOf(dataSpec.length, availableLogicalFromPkt)
            dataSpec.length != C.LENGTH_UNSET.toLong() -> dataSpec.length
            else -> availableLogicalFromPkt
        }
        if (intraPacketSkip > 0) {
            skipLogicalBytes(intraPacketSkip)
        }
        return logicalBytesRemaining
    }

    private fun skipLogicalBytes(count: Int) {
        var left = count
        while (left > 0) {
            if (tsPos >= tsLen) {
                if (!fillTsBuffer()) break
            }
            val take = minOf(left, tsLen - tsPos)
            tsPos += take
            left -= take
        }
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (!m2tsMode) {
            val probe = passThroughProbeBuf
            if (probe != null && passThroughProbePos < passThroughProbeLen) {
                val take = minOf(length, passThroughProbeLen - passThroughProbePos)
                System.arraycopy(probe, passThroughProbePos, buffer, offset, take)
                passThroughProbePos += take
                if (passThroughProbePos >= passThroughProbeLen) {
                    passThroughProbeBuf = null
                }
                return take
            }
            if (upstreamEof) return C.RESULT_END_OF_INPUT
            return upstream.read(buffer, offset, length)
        }

        if (logicalBytesRemaining == 0L) return C.RESULT_END_OF_INPUT
        if (tsPos >= tsLen && !fillTsBuffer()) {
            return C.RESULT_END_OF_INPUT
        }
        val capped = if (logicalBytesRemaining != C.LENGTH_UNSET.toLong()) {
            minOf(length.toLong(), logicalBytesRemaining).toInt()
        } else {
            length
        }
        val take = minOf(capped, tsLen - tsPos)
        System.arraycopy(tsBuf, tsPos, buffer, offset, take)
        tsPos += take
        if (logicalBytesRemaining != C.LENGTH_UNSET.toLong()) {
            logicalBytesRemaining -= take.toLong()
        }
        return take
    }

    /** 从上游批量读入 192 字节 BDAV 包并剥离成 188 字节标准 TS 包。 */
    private fun fillTsBuffer(): Boolean {
        tsPos = 0
        tsLen = 0
        while (tsLen == 0) {
            if (upstreamEof) return false
            val maxRead = rawBuf.size - rawCarryLen
            val n = upstream.read(rawBuf, rawCarryLen, maxRead)
            if (n == C.RESULT_END_OF_INPUT) {
                upstreamEof = true
                return false
            }
            if (n <= 0) continue
            val totalRaw = rawCarryLen + n
            val fullPackets = totalRaw / BDAV_PACKET_SIZE
            var srcOff = 0
            var dstOff = 0
            for (i in 0 until fullPackets) {
                System.arraycopy(rawBuf, srcOff + BDAV_HEADER_SIZE, tsBuf, dstOff, TS_PACKET_SIZE)
                srcOff += BDAV_PACKET_SIZE
                dstOff += TS_PACKET_SIZE
            }
            tsLen = dstOff
            val rem = totalRaw - srcOff
            if (rem > 0) {
                System.arraycopy(rawBuf, srcOff, rawBuf, 0, rem)
            }
            rawCarryLen = rem
        }
        return true
    }

    /** 将首包探测读出的原始字节拆解进 TS 缓冲与尾包暂存区。 */
    private fun ingestRawBytes(src: ByteArray, off: Int, len: Int) {
        val fullPackets = len / BDAV_PACKET_SIZE
        var srcOff = off
        var dstOff = 0
        for (i in 0 until fullPackets) {
            System.arraycopy(src, srcOff + BDAV_HEADER_SIZE, tsBuf, dstOff, TS_PACKET_SIZE)
            srcOff += BDAV_PACKET_SIZE
            dstOff += TS_PACKET_SIZE
        }
        tsPos = 0
        tsLen = dstOff
        val rem = len - (srcOff - off)
        if (rem > 0) {
            System.arraycopy(src, srcOff, rawBuf, 0, rem)
        }
        rawCarryLen = rem
    }

    override fun getUri(): Uri? = upstream.uri ?: currentUri

    override fun getResponseHeaders(): Map<String, List<String>> = upstream.responseHeaders

    override fun close() {
        resetBuffers()
        try {
            upstream.close()
        } catch (e: IOException) {
            throw e
        }
    }

    private fun resetBuffers() {
        passThroughProbeBuf = null
        passThroughProbePos = 0
        passThroughProbeLen = 0
        rawCarryLen = 0
        tsPos = 0
        tsLen = 0
        logicalBytesRemaining = C.LENGTH_UNSET.toLong()
        upstreamEof = false
    }

    /** 构造共享探测缓存的数据源工厂，同会话内跳转无需二次探测。 */
    class Factory(
        private val upstreamFactory: DataSource.Factory,
    ) : DataSource.Factory {
        val detectedM2tsUris = ConcurrentHashMap<String, Boolean>()

        /** 当前会话是否已命中 192 字节 BDAV M2TS 封装流。 */
        fun hasDetectedM2ts(): Boolean = detectedM2tsUris.values.any { it }

        override fun createDataSource(): DataSource =
            M2tsToTsDataSource(upstreamFactory.createDataSource(), detectedM2tsUris)
    }

    companion object {
        const val BDAV_PACKET_SIZE = 192
        const val BDAV_HEADER_SIZE = 4
        const val TS_PACKET_SIZE = 188
        private const val PROBE_PACKETS = 5
        private const val PROBE_BYTES = BDAV_PACKET_SIZE * PROBE_PACKETS
        private const val RAW_CHUNK_PACKETS = 512
        private const val SYNC_BYTE: Byte = 0x47

        /** 检测字节头是否符合 192 字节 BDAV M2TS 同步规律（偏移 4, 196, 388, 580, 772 均为 `0x47`）。 */
        internal fun isBdavM2tsHeader(buf: ByteArray, len: Int): Boolean {
            if (len < PROBE_BYTES) return false
            if (buf[0] == SYNC_BYTE && buf[TS_PACKET_SIZE] == SYNC_BYTE && buf[TS_PACKET_SIZE * 2] == SYNC_BYTE) {
                return false
            }
            for (i in 0 until PROBE_PACKETS) {
                if (buf[i * BDAV_PACKET_SIZE + BDAV_HEADER_SIZE] != SYNC_BYTE) return false
            }
            return true
        }
    }
}
