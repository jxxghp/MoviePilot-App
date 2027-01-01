package com.moviepilot.media.engine

import android.util.SparseArray
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.DataReader
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.ParsableByteArray
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorInput
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.SeekMap
import androidx.media3.extractor.TrackOutput
import androidx.media3.extractor.ts.DefaultTsPayloadReaderFactory
import androidx.media3.extractor.ts.ElementaryStreamReader
import androidx.media3.extractor.ts.PesReader
import androidx.media3.extractor.ts.TsExtractor
import androidx.media3.extractor.ts.TsPayloadReader
import java.io.ByteArrayOutputStream

/**
 * 蓝光 HDMV M2TS 专用 `TsPayloadReader.Factory`：
 * 在 Media3 默认 TS 载荷工厂基础上补齐蓝光原盘专有 PMT 流类型，支持：
 * - `0x80`：HDMV LPCM 无损音频（`pcm_bluray`，解析 4 字节头并将大端 16/24-bit PCM 转为小端直出 AudioTrack）；
 * - `0x81`：AC3；
 * - `0x82 / 0x85 / 0x86`：HDMV DTS / DTS-HD HR / DTS-HD MA；
 * - `0x83`：HDMV TrueHD + AC3 交织流（精准剥离 AC3 核心包、按字长切分 TrueHD 访问单元送入 FFmpeg 解码）；
 * - `0x84`：HDMV EAC3；
 * - `0x90`：HDMV PGS 图形字幕（按 `0x80` 结束段拼装完整 Display Set，由 Media3 `PgsParser` 原生渲染）。
 */
@OptIn(UnstableApi::class)
internal class BlurayTsPayloadReaderFactory(
    private val defaultFactory: DefaultTsPayloadReaderFactory,
) : TsPayloadReader.Factory {

    override fun createInitialPayloadReaders(): SparseArray<TsPayloadReader> =
        defaultFactory.createInitialPayloadReaders()

    override fun createPayloadReader(
        streamType: Int,
        esInfo: TsPayloadReader.EsInfo,
    ): TsPayloadReader? = when (streamType) {
        STREAM_TYPE_HDMV_LPCM -> PesReader(BlurayLpcmReader(esInfo.language, esInfo.getRoleFlags()))
        STREAM_TYPE_HDMV_TRUEHD -> PesReader(BlurayTrueHdReader(esInfo.language, esInfo.getRoleFlags()))
        STREAM_TYPE_HDMV_EAC3 -> defaultFactory.createPayloadReader(TsExtractor.TS_STREAM_TYPE_E_AC3, esInfo)
        STREAM_TYPE_HDMV_DTS,
        STREAM_TYPE_HDMV_DTS_HD_HR,
        STREAM_TYPE_HDMV_DTS_HD_MA,
        -> PesReader(BlurayDtsReader(esInfo.language, esInfo.getRoleFlags()))
        STREAM_TYPE_HDMV_PGS -> PesReader(BlurayPgsReader(esInfo.language, esInfo.getRoleFlags()))
        else -> defaultFactory.createPayloadReader(streamType, esInfo)
    }

    companion object {
        const val STREAM_TYPE_HDMV_LPCM = 0x80
        const val STREAM_TYPE_HDMV_DTS = 0x82
        const val STREAM_TYPE_HDMV_TRUEHD = 0x83
        const val STREAM_TYPE_HDMV_EAC3 = 0x84
        const val STREAM_TYPE_HDMV_DTS_HD_HR = 0x85
        const val STREAM_TYPE_HDMV_DTS_HD_MA = 0x86
        const val STREAM_TYPE_HDMV_PGS = 0x90
    }
}

/**
 * 蓝光 HDMV LPCM（`0x80` / `pcm_bluray`）基本流解析器：
 * 解析每个 PES 包首部 4 字节（声道布局、采样率、位深），将大端 PCM 转为小端 PCM 输出，
 * 由系统 `AudioTrack` 原生零损播放（支持 16-bit / 20-bit / 24-bit，48/96/192 kHz，2.0/5.1/7.1）。
 */
@OptIn(UnstableApi::class)
internal class BlurayLpcmReader(
    private val language: String?,
    private val roleFlags: Int,
) : ElementaryStreamReader {

    private var trackId: String = ""
    private var output: TrackOutput? = null
    private var activeChannels: Int = 0
    private var activeSampleRate: Int = 0
    private var activeEncoding: Int = 0
    private var currentPtsUs: Long = C.TIME_UNSET
    private val pesBuffer = ByteArrayOutputStream(8192)
    private val scratch = ParsableByteArray()

    override fun seek() {
        pesBuffer.reset()
        currentPtsUs = C.TIME_UNSET
    }

    override fun createTracks(
        extractorOutput: ExtractorOutput,
        idGenerator: TsPayloadReader.TrackIdGenerator,
    ) {
        idGenerator.generateNewId()
        trackId = idGenerator.formatId
        val out = extractorOutput.track(idGenerator.trackId, C.TRACK_TYPE_AUDIO)
        output = out
        // 先注册默认 LPCM 占位格式，避免 ProgressiveMediaPeriod 等待首包格式导致起播阻塞；首包到达后按实际头精准刷新。
        activeChannels = 2
        activeSampleRate = 48_000
        activeEncoding = C.ENCODING_PCM_16BIT
        out.format(
            Format.Builder()
                .setId(trackId)
                .setSampleMimeType(MimeTypes.AUDIO_RAW)
                .setPcmEncoding(activeEncoding)
                .setChannelCount(activeChannels)
                .setSampleRate(activeSampleRate)
                .setLanguage(language)
                .setRoleFlags(roleFlags)
                .build(),
        )
    }

    override fun packetStarted(pesTimeUs: Long, flags: Int) {
        flushCurrentPacket()
        currentPtsUs = pesTimeUs
    }

    override fun consume(data: ParsableByteArray) {
        val left = data.bytesLeft()
        if (left <= 0) return
        val start = data.position
        pesBuffer.write(data.data, start, left)
        data.skipBytes(left)
    }

    override fun packetFinished(isEndOfInput: Boolean) {
        flushCurrentPacket()
    }

    private fun flushCurrentPacket() {
        val raw = pesBuffer.toByteArray()
        pesBuffer.reset()
        val out = output ?: return
        if (raw.size <= 4 || currentPtsUs == C.TIME_UNSET) return

        val payloadSize = ((raw[0].toInt() and 0xFF) shl 8) or (raw[1].toInt() and 0xFF)
        val b2 = raw[2].toInt() and 0xFF
        val b3 = raw[3].toInt() and 0xFF
        val channelCode = (b2 ushr 4) and 0x0F
        val freqCode = b2 and 0x0F
        val bitsCode = (b3 ushr 6) and 0x03

        val channelCount = mapLpcmChannels(channelCode) ?: return
        val sampleRate = mapLpcmSampleRate(freqCode) ?: return
        val bytesPerSample = when (bitsCode) {
            1 -> 2
            2, 3 -> 3
            else -> return
        }
        val pcmEncoding = if (bytesPerSample == 2) C.ENCODING_PCM_16BIT else C.ENCODING_PCM_24BIT

        val pcmLen = minOf(payloadSize, raw.size - 4)
        val codedChannels = (channelCount + 1) and 1.inv()
        val frameBytes = codedChannels * bytesPerSample
        val sampleFrames = pcmLen / frameBytes
        if (sampleFrames <= 0) return

        if (channelCount != activeChannels || sampleRate != activeSampleRate || pcmEncoding != activeEncoding) {
            activeChannels = channelCount
            activeSampleRate = sampleRate
            activeEncoding = pcmEncoding
            out.format(
                Format.Builder()
                    .setId(trackId)
                    .setSampleMimeType(MimeTypes.AUDIO_RAW)
                    .setPcmEncoding(pcmEncoding)
                    .setChannelCount(channelCount)
                    .setSampleRate(sampleRate)
                    .setLanguage(language)
                    .setRoleFlags(roleFlags)
                    .build(),
            )
        }

        val outBytes = sampleFrames * channelCount * bytesPerSample
        val le = ByteArray(outBytes)
        var src = 4
        var dst = 0
        if (bytesPerSample == 2) {
            for (f in 0 until sampleFrames) {
                for (c in 0 until codedChannels) {
                    if (c < channelCount) {
                        le[dst] = raw[src + 1]
                        le[dst + 1] = raw[src]
                        dst += 2
                    }
                    src += 2
                }
            }
        } else {
            for (f in 0 until sampleFrames) {
                for (c in 0 until codedChannels) {
                    if (c < channelCount) {
                        le[dst] = raw[src + 2]
                        le[dst + 1] = raw[src + 1]
                        le[dst + 2] = raw[src]
                        dst += 3
                    }
                    src += 3
                }
            }
        }

        scratch.reset(le, outBytes)
        out.sampleData(scratch, outBytes)
        out.sampleMetadata(currentPtsUs, C.BUFFER_FLAG_KEY_FRAME, outBytes, 0, null)
    }

    companion object {
        internal fun mapLpcmChannels(code: Int): Int? = when (code) {
            1 -> 1
            3 -> 2
            4, 5 -> 3
            6, 7 -> 4
            8 -> 5
            9 -> 6
            10 -> 7
            11 -> 8
            else -> null
        }

        internal fun mapLpcmSampleRate(code: Int): Int? = when (code) {
            1 -> 48_000
            4 -> 96_000
            5 -> 192_000
            else -> null
        }
    }
}

/**
 * 蓝光 HDMV TrueHD（`0x83`）基本流解析器：
 * 过滤同 PID 内交织的 AC3 核心帧（`0x0B 0x77`），提取纯 TrueHD / MLP 访问单元并按字长逐帧输出，
 * 交由 Jellyfin `FfmpegAudioRenderer` 解码无损 7.1 / 5.1 Atmos。
 */
@OptIn(UnstableApi::class)
internal class BlurayTrueHdReader(
    private val language: String?,
    private val roleFlags: Int,
) : ElementaryStreamReader {

    private var trackId: String = ""
    private var output: TrackOutput? = null
    private var formatInitialized: Boolean = false
    private var sampleRate: Int = 48_000
    private var currentPtsUs: Long = C.TIME_UNSET
    private val pesBuffer = ByteArrayOutputStream(8192)
    private val scratch = ParsableByteArray()

    override fun seek() {
        pesBuffer.reset()
        currentPtsUs = C.TIME_UNSET
    }

    override fun createTracks(
        extractorOutput: ExtractorOutput,
        idGenerator: TsPayloadReader.TrackIdGenerator,
    ) {
        idGenerator.generateNewId()
        trackId = idGenerator.formatId
        val out = extractorOutput.track(idGenerator.trackId, C.TRACK_TYPE_AUDIO)
        output = out
        // 立即向 ExtractorOutput 注册 TrueHD 格式，使 DefaultTrackSelector 首时间就能选中无损主音轨。
        out.format(
            Format.Builder()
                .setId(trackId)
                .setSampleMimeType(MimeTypes.AUDIO_TRUEHD)
                .setSampleRate(sampleRate)
                .setChannelCount(8)
                .setLanguage(language)
                .setRoleFlags(roleFlags)
                .build(),
        )
    }

    override fun packetStarted(pesTimeUs: Long, flags: Int) {
        flushCurrentPacket()
        currentPtsUs = pesTimeUs
    }

    override fun consume(data: ParsableByteArray) {
        val left = data.bytesLeft()
        if (left <= 0) return
        pesBuffer.write(data.data, data.position, left)
        data.skipBytes(left)
    }

    override fun packetFinished(isEndOfInput: Boolean) {
        flushCurrentPacket()
    }

    private fun flushCurrentPacket() {
        val raw = pesBuffer.toByteArray()
        pesBuffer.reset()
        val out = output ?: return
        if (raw.size < 8 || currentPtsUs == C.TIME_UNSET) return

        // 跳过蓝光 0x83 轨道中交织的 AC3 核心包，保留纯 TrueHD 帧。
        if (isInterleavedAc3Packet(raw, raw.size)) return

        var offset = 0
        var auIndex = 0
        while (offset + 4 <= raw.size) {
            val auBytes = ((((raw[offset].toInt() and 0x0F) shl 8) or (raw[offset + 1].toInt() and 0xFF)) * 2)
            if (auBytes < 4 || offset + auBytes > raw.size) {
                // 若非多 AU 拼接格式，整体作为单个访问单元输出。
                if (auIndex == 0 && formatInitialized) {
                    scratch.reset(raw, raw.size)
                    out.sampleData(scratch, raw.size)
                    out.sampleMetadata(currentPtsUs, C.BUFFER_FLAG_KEY_FRAME, raw.size, 0, null)
                }
                return
            }
            val isMajorSync = auBytes >= 12 &&
                raw[offset + 4] == 0xF8.toByte() &&
                raw[offset + 5] == 0x72.toByte() &&
                raw[offset + 6] == 0x6F.toByte() &&
                raw[offset + 7] == 0xBA.toByte()

            if (isMajorSync && !formatInitialized) {
                val rateCode = (raw[offset + 8].toInt() ushr 4) and 0x0F
                val detectedRate = mapTrueHdSampleRate(rateCode)
                formatInitialized = true
                if (detectedRate != sampleRate) {
                    sampleRate = detectedRate
                    out.format(
                        Format.Builder()
                            .setId(trackId)
                            .setSampleMimeType(MimeTypes.AUDIO_TRUEHD)
                            .setSampleRate(sampleRate)
                            .setChannelCount(8)
                            .setLanguage(language)
                            .setRoleFlags(roleFlags)
                            .build(),
                    )
                }
            }

            if (formatInitialized) {
                // 每个 TrueHD 访问单元固定对应 40/80/160 采样（约 833.33 us）。
                val ptsUs = currentPtsUs + (auIndex.toLong() * 833L)
                scratch.reset(raw, offset + auBytes)
                scratch.position = offset
                out.sampleData(scratch, auBytes)
                out.sampleMetadata(ptsUs, if (isMajorSync) C.BUFFER_FLAG_KEY_FRAME else 0, auBytes, 0, null)
            }
            offset += auBytes
            auIndex++
        }
    }

    companion object {
        /** 判断 PES 包是否为蓝光 0x83 内交织的 AC3 核心帧（syncword `0x0B 0x77` 且头合法）。 */
        internal fun isInterleavedAc3Packet(buf: ByteArray, len: Int): Boolean {
            if (len < 7) return false
            if (buf[0] != 0x0B.toByte() || buf[1] != 0x77.toByte()) return false
            val fscod = (buf[4].toInt() ushr 6) and 0x03
            val frmsizecod = buf[4].toInt() and 0x3F
            val bsid = (buf[5].toInt() ushr 3) and 0x1F
            return fscod < 3 && frmsizecod < 38 && bsid <= 16
        }

        internal fun mapTrueHdSampleRate(code: Int): Int = when (code) {
            0 -> 48_000
            1 -> 96_000
            2 -> 192_000
            8 -> 44_100
            9 -> 88_200
            10 -> 176_400
            else -> 48_000
        }
    }
}

/**
 * 蓝光 HDMV DTS / DTS-HD HR / DTS-HD MA / DTS:X（`0x82 / 0x85 / 0x86`）基本流解析器：
 * 蓝光 M2TS 将 DTS Core（`0x7F FE 80 01`）与紧随其后的 DTS-HD 扩展子流（`0x64 58 20 25`）拆成相邻 PES 包。
 * Media3 内置 `DtsReader` 会把扩展子流作为独立样本送出，导致 FFmpeg `dca` 解码器报 `Error decoding`。
 * 本解析器将 Core 与紧邻的 DTS-HD 扩展子流拼装为单个连续样本（`[Core + Extension]`）再提交至
 * `MimeTypes.AUDIO_DTS_HD`，让 FFmpeg `dca` 原生无损解码 5.1/7.1 DTS-HD MA 与 DTS:X。
 */
@OptIn(UnstableApi::class)
internal class BlurayDtsReader(
    private val language: String?,
    private val roleFlags: Int,
) : ElementaryStreamReader {

    private var trackId: String = ""
    private var output: TrackOutput? = null
    private var currentPtsUs: Long = C.TIME_UNSET
    private val pesBuffer = ByteArrayOutputStream(16_384)

    // 暂存上一个 DTS Core 帧，等待判断下一包是否为对应的 DTS-HD 扩展子流。
    private var pendingCore: ByteArray? = null
    private var pendingCorePtsUs: Long = C.TIME_UNSET
    private val scratch = ParsableByteArray()

    override fun seek() {
        pesBuffer.reset()
        pendingCore = null
        pendingCorePtsUs = C.TIME_UNSET
        currentPtsUs = C.TIME_UNSET
    }

    override fun createTracks(
        extractorOutput: ExtractorOutput,
        idGenerator: TsPayloadReader.TrackIdGenerator,
    ) {
        idGenerator.generateNewId()
        trackId = idGenerator.formatId
        val out = extractorOutput.track(idGenerator.trackId, C.TRACK_TYPE_AUDIO)
        output = out
        out.format(
            Format.Builder()
                .setId(trackId)
                .setSampleMimeType(MimeTypes.AUDIO_DTS_HD)
                .setSampleRate(48_000)
                .setChannelCount(6)
                .setLanguage(language)
                .setRoleFlags(roleFlags)
                .build(),
        )
    }

    override fun packetStarted(pesTimeUs: Long, flags: Int) {
        flushPesPacket()
        currentPtsUs = pesTimeUs
    }

    override fun consume(data: ParsableByteArray) {
        val left = data.bytesLeft()
        if (left <= 0) return
        pesBuffer.write(data.data, data.position, left)
        data.skipBytes(left)
    }

    override fun packetFinished(isEndOfInput: Boolean) {
        flushPesPacket()
        if (isEndOfInput) {
            emitPendingCore(extension = null)
        }
    }

    private fun flushPesPacket() {
        val raw = pesBuffer.toByteArray()
        pesBuffer.reset()
        if (raw.size < 4) return

        when {
            isDtsExtensionSync(raw) -> {
                // 与前一个 DTS Core 合并为完整 DTS-HD MA 帧；若刚跳转尚无前置 Core 则安全跳过孤立扩展包。
                if (pendingCore != null) {
                    emitPendingCore(extension = raw)
                }
            }
            isDtsCoreSync(raw) -> {
                // 新 Core 到达说明上一个 Core 不带独立扩展包（纯 DTS 或已内含扩展），先提交上一个。
                emitPendingCore(extension = null)
                pendingCore = raw
                pendingCorePtsUs = currentPtsUs
            }
            else -> {
                // 极少数流在单 PES 内打包了非首字节对齐的 Core：尝试扫描 0x7FFE8001 起点。
                val coreOff = findDtsCoreOffset(raw)
                if (coreOff >= 0) {
                    emitPendingCore(extension = null)
                    pendingCore = if (coreOff == 0) raw else raw.copyOfRange(coreOff, raw.size)
                    pendingCorePtsUs = currentPtsUs
                }
            }
        }
    }

    private fun emitPendingCore(extension: ByteArray?) {
        val core = pendingCore ?: return
        val pts = pendingCorePtsUs
        pendingCore = null
        pendingCorePtsUs = C.TIME_UNSET
        val out = output ?: return
        if (pts == C.TIME_UNSET) return

        val sample = if (extension != null) {
            ByteArray(core.size + extension.size).also { combined ->
                System.arraycopy(core, 0, combined, 0, core.size)
                System.arraycopy(extension, 0, combined, core.size, extension.size)
            }
        } else {
            core
        }
        scratch.reset(sample, sample.size)
        out.sampleData(scratch, sample.size)
        out.sampleMetadata(pts, C.BUFFER_FLAG_KEY_FRAME, sample.size, 0, null)
    }

    companion object {
        /** 判断是否为标准大端 DTS Core 同步字（`0x7F FE 80 01`）。 */
        internal fun isDtsCoreSync(buf: ByteArray, offset: Int = 0): Boolean =
            offset + 4 <= buf.size &&
                buf[offset] == 0x7F.toByte() &&
                buf[offset + 1] == 0xFE.toByte() &&
                buf[offset + 2] == 0x80.toByte() &&
                buf[offset + 3] == 0x01.toByte()

        /** 判断是否为 DTS-HD 扩展子流同步字（`0x64 58 20 25`）。 */
        internal fun isDtsExtensionSync(buf: ByteArray, offset: Int = 0): Boolean =
            offset + 4 <= buf.size &&
                buf[offset] == 0x64.toByte() &&
                buf[offset + 1] == 0x58.toByte() &&
                buf[offset + 2] == 0x20.toByte() &&
                buf[offset + 3] == 0x25.toByte()

        private fun findDtsCoreOffset(buf: ByteArray): Int {
            val limit = minOf(buf.size - 4, 64)
            for (i in 0..limit) {
                if (isDtsCoreSync(buf, i)) return i
            }
            return -1
        }
    }
}

/**
 * 蓝光 HDMV PGS（`0x90`）图形字幕基本流解析器：
 * 将跨 PES 包的 PGS 段（`0x14/0x15/0x16/0x17`）拼装至 `0x80`（End of Display Set）后，
 * 作为完整样本输出至 Media3 `APPLICATION_PGS` 轨道，由内置 `PgsParser` 直接渲染位图字幕。
 */
@OptIn(UnstableApi::class)
internal class BlurayPgsReader(
    private val language: String?,
    private val roleFlags: Int,
) : ElementaryStreamReader {

    private var output: TrackOutput? = null
    private var displaySetPtsUs: Long = C.TIME_UNSET
    private var currentPesPtsUs: Long = C.TIME_UNSET
    private val segmentBuffer = ByteArrayOutputStream(4096)
    private val scratch = ParsableByteArray()

    override fun seek() {
        segmentBuffer.reset()
        displaySetPtsUs = C.TIME_UNSET
        currentPesPtsUs = C.TIME_UNSET
    }

    override fun createTracks(
        extractorOutput: ExtractorOutput,
        idGenerator: TsPayloadReader.TrackIdGenerator,
    ) {
        idGenerator.generateNewId()
        val out = extractorOutput.track(idGenerator.trackId, C.TRACK_TYPE_TEXT)
        out.format(
            Format.Builder()
                .setId(idGenerator.formatId)
                .setSampleMimeType(MimeTypes.APPLICATION_PGS)
                .setLanguage(language)
                .setRoleFlags(roleFlags)
                .build(),
        )
        output = out
    }

    override fun packetStarted(pesTimeUs: Long, flags: Int) {
        currentPesPtsUs = pesTimeUs
        if (displaySetPtsUs == C.TIME_UNSET && pesTimeUs != C.TIME_UNSET) {
            displaySetPtsUs = pesTimeUs
        }
    }

    override fun consume(data: ParsableByteArray) {
        val left = data.bytesLeft()
        if (left <= 0) return
        segmentBuffer.write(data.data, data.position, left)
        data.skipBytes(left)
        emitCompletedDisplaySets()
    }

    override fun packetFinished(isEndOfInput: Boolean) {
        emitCompletedDisplaySets()
    }

    /** 按 PGS 段头 `[type(1B)][len(2B)][payload(len B)]` 扫描并在命中 `0x80` 结束段时立即提交。 */
    private fun emitCompletedDisplaySets() {
        val bytes = segmentBuffer.toByteArray()
        if (bytes.size < 3) return
        var pos = 0
        var lastEmittedEnd = 0
        while (pos + 3 <= bytes.size) {
            val segType = bytes[pos].toInt() and 0xFF
            val segLen = ((bytes[pos + 1].toInt() and 0xFF) shl 8) or (bytes[pos + 2].toInt() and 0xFF)
            val segEnd = pos + 3 + segLen
            if (segEnd > bytes.size) break
            pos = segEnd
            if (segType == SEGMENT_TYPE_END_OF_DISPLAY_SET) {
                val sampleLen = pos - lastEmittedEnd
                val pts = if (displaySetPtsUs != C.TIME_UNSET) displaySetPtsUs else currentPesPtsUs
                val out = output
                if (out != null && sampleLen > 0 && pts != C.TIME_UNSET) {
                    scratch.reset(bytes, pos)
                    scratch.position = lastEmittedEnd
                    out.sampleData(scratch, sampleLen)
                    out.sampleMetadata(pts, C.BUFFER_FLAG_KEY_FRAME, sampleLen, 0, null)
                }
                lastEmittedEnd = pos
                displaySetPtsUs = C.TIME_UNSET
            }
        }
        if (lastEmittedEnd > 0) {
            segmentBuffer.reset()
            if (lastEmittedEnd < bytes.size) {
                segmentBuffer.write(bytes, lastEmittedEnd, bytes.size - lastEmittedEnd)
            }
        } else if (bytes.size > MAX_DISPLAY_SET_BYTES) {
            // 防异常流无限堆积内存。
            segmentBuffer.reset()
            displaySetPtsUs = C.TIME_UNSET
        }
    }

    companion object {
        private const val SEGMENT_TYPE_END_OF_DISPLAY_SET = 0x80
        private const val MAX_DISPLAY_SET_BYTES = 2 * 1024 * 1024
    }
}

/**
 * 归一化 `AUDIO_DTS_X` (`audio/vnd.dts.uhd;profile=p2`) 与 `AUDIO_DTS_EXPRESS` (`audio/vnd.dts.hd;profile=lbr`)
 * 为 `AUDIO_DTS_HD` (`audio/vnd.dts.hd`) 的提取器包装器：
 * Jellyfin `FfmpegLibrary.getCodecName()` 未映射 DTS:X / DTS-Express MIME，但底层 FFmpeg `dca` 解码器
 * 可完整解码其核心与 XLL 无损扩展。归一化后彻底消除《哈利·波特》《超人：钢铁之躯》等蓝光 DTS-HD MA / DTS:X 轨道
 * 在 `FfmpegAudioDecoder.<init>` 触发 `NullPointerException` 的问题。
 */
@OptIn(UnstableApi::class)
internal class DtsMimeNormalizingExtractor(
    private val delegate: Extractor,
) : Extractor {

    override fun sniff(input: ExtractorInput): Boolean = delegate.sniff(input)

    override fun init(output: ExtractorOutput) {
        delegate.init(
            object : ExtractorOutput {
                override fun track(id: Int, type: Int): TrackOutput {
                    val raw = output.track(id, type)
                    return if (type == C.TRACK_TYPE_AUDIO) {
                        DtsMimeNormalizingTrackOutput(raw)
                    } else {
                        raw
                    }
                }

                override fun endTracks() = output.endTracks()

                override fun seekMap(seekMap: SeekMap) = output.seekMap(seekMap)
            },
        )
    }

    override fun read(input: ExtractorInput, seekPosition: PositionHolder): Int =
        delegate.read(input, seekPosition)

    override fun seek(position: Long, timeUs: Long) = delegate.seek(position, timeUs)

    override fun release() = delegate.release()

    override fun getUnderlyingImplementation(): Extractor = delegate.underlyingImplementation

    companion object {
        /** 将 FFmpeg 未显式映射的 DTS 扩展 MIME 归并为 FFmpeg `dca` 支持的 `audio/vnd.dts.hd`。 */
        internal fun normalizeAudioMime(mime: String?): String? = when (mime) {
            MimeTypes.AUDIO_DTS_X,
            MimeTypes.AUDIO_DTS_EXPRESS,
            -> MimeTypes.AUDIO_DTS_HD
            else -> mime
        }
    }
}

@OptIn(UnstableApi::class)
private class DtsMimeNormalizingTrackOutput(
    private val delegate: TrackOutput,
) : TrackOutput {
    override fun format(format: Format) {
        val normalized = DtsMimeNormalizingExtractor.normalizeAudioMime(format.sampleMimeType)
        if (normalized != null && normalized != format.sampleMimeType) {
            delegate.format(format.buildUpon().setSampleMimeType(normalized).build())
        } else {
            delegate.format(format)
        }
    }

    override fun sampleData(
        input: DataReader,
        length: Int,
        allowEndOfInput: Boolean,
        sampleDataPart: Int,
    ): Int = delegate.sampleData(input, length, allowEndOfInput, sampleDataPart)

    override fun sampleData(data: ParsableByteArray, length: Int, sampleDataPart: Int) =
        delegate.sampleData(data, length, sampleDataPart)

    override fun sampleMetadata(
        timeUs: Long,
        flags: Int,
        size: Int,
        offset: Int,
        cryptoData: TrackOutput.CryptoData?,
    ) = delegate.sampleMetadata(timeUs, flags, size, offset, cryptoData)
}
