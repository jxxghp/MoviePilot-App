package com.moviepilot.media.engine

import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证 ExoPlayer 解码回退判定、外挂字幕 MIME 识别及共享轨道解析工具。 */
class ExoPlaybackEngineTest {

    @Test
    fun decodeAndContainerErrorsTriggerMpvFallback() {
        assertTrue(ExoPlaybackEngine.shouldFallbackToMpv(PlaybackException.ERROR_CODE_DECODING_FAILED, null))
        assertTrue(ExoPlaybackEngine.shouldFallbackToMpv(PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED, null))
        assertTrue(ExoPlaybackEngine.shouldFallbackToMpv(PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED, null))
        assertTrue(
            ExoPlaybackEngine.shouldFallbackToMpv(
                PlaybackException.ERROR_CODE_IO_UNSPECIFIED,
                IllegalStateException("Top bit not zero"),
            ),
        )
    }

    @Test
    fun networkTimeoutDoesNotTriggerMpvFallback() {
        assertFalse(
            ExoPlaybackEngine.shouldFallbackToMpv(
                PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
                java.net.SocketTimeoutException("timeout"),
            ),
        )
        assertFalse(
            ExoPlaybackEngine.shouldFallbackToMpv(
                PlaybackException.ERROR_CODE_IO_UNSPECIFIED,
                java.io.IOException("broken pipe"),
            ),
        )
    }

    @Test
    fun subtitleMimeTypeGuessedFromExtension() {
        assertEquals(MimeTypes.TEXT_SSA, ExoPlaybackEngine.guessSubtitleMimeType("/tmp/sub.ass"))
        assertEquals(MimeTypes.TEXT_SSA, ExoPlaybackEngine.guessSubtitleMimeType("/tmp/sub.SSA"))
        assertEquals(MimeTypes.APPLICATION_PGS, ExoPlaybackEngine.guessSubtitleMimeType("/tmp/sub.sup"))
        assertEquals(MimeTypes.APPLICATION_VOBSUB, ExoPlaybackEngine.guessSubtitleMimeType("/tmp/sub.sub"))
        assertEquals(MimeTypes.TEXT_VTT, ExoPlaybackEngine.guessSubtitleMimeType("/tmp/sub.vtt"))
        assertEquals(MimeTypes.APPLICATION_TTML, ExoPlaybackEngine.guessSubtitleMimeType("/tmp/sub.ttml"))
        assertEquals(MimeTypes.APPLICATION_SUBRIP, ExoPlaybackEngine.guessSubtitleMimeType("/tmp/sub.srt"))
    }

    @Test
    fun sharedTrackHelpersHandleMedia3MimesAndMplsHints() {
        assertEquals("TrueHD", friendlyTrackCodec(MimeTypes.AUDIO_TRUEHD, "audio"))
        assertEquals("DTS-HD", friendlyTrackCodec(MimeTypes.AUDIO_DTS_HD, "audio"))
        assertEquals("LPCM", friendlyTrackCodec(MimeTypes.AUDIO_RAW, "audio"))
        assertEquals("PGS", friendlyTrackCodec(MimeTypes.APPLICATION_PGS, "sub"))
        assertEquals("ASS", friendlyTrackCodec(MimeTypes.TEXT_SSA, "sub"))
        assertEquals("zho", inferLanguageCodeFromHint("中文 · PGS"))
        assertEquals("eng", inferLanguageCodeFromHint("英语 · TrueHD · 7.1"))
        assertEquals("中文", trackLanguageLabel("zho"))
    }

    @Test
    fun m2tsHeaderDetectionAndStrippingMath() {
        // 构造 6 个 192 字节 BDAV M2TS 包（偏移 4, 196, ... 处为 0x47）
        val bdav = ByteArray(192 * 6)
        for (i in 0 until 6) {
            bdav[i * 192] = 0x00
            bdav[i * 192 + 1] = 0x01
            bdav[i * 192 + 2] = 0x02
            bdav[i * 192 + 3] = i.toByte()
            bdav[i * 192 + 4] = 0x47
            bdav[i * 192 + 5] = (0x10 + i).toByte()
        }
        assertTrue(M2tsToTsDataSource.isBdavM2tsHeader(bdav, bdav.size))

        // 标准 188 字节 TS（偏移 0, 188, 376 为 0x47）不得误判为 BDAV
        val ts188 = ByteArray(188 * 6)
        for (i in 0 until 6) {
            ts188[i * 188] = 0x47
        }
        assertFalse(M2tsToTsDataSource.isBdavM2tsHeader(ts188, ts188.size))
    }

    @Test
    fun blurayAudioHeaderHelpers() {
        assertEquals(2, BlurayLpcmReader.mapLpcmChannels(3))
        assertEquals(6, BlurayLpcmReader.mapLpcmChannels(9))
        assertEquals(8, BlurayLpcmReader.mapLpcmChannels(11))
        assertEquals(48_000, BlurayLpcmReader.mapLpcmSampleRate(1))
        assertEquals(96_000, BlurayLpcmReader.mapLpcmSampleRate(4))

        val ac3Packet = byteArrayOf(0x0B, 0x77, 0x12, 0x34, 0x1C, 0x40, 0x00, 0x00)
        assertTrue(BlurayTrueHdReader.isInterleavedAc3Packet(ac3Packet, ac3Packet.size))

        val trueHdPacket = byteArrayOf(
            0x20, 0x10, 0x00, 0x00,
            0xF8.toByte(), 0x72, 0x6F, 0xBA.toByte(),
            0x00, 0x00, 0x00, 0x00,
        )
        assertFalse(BlurayTrueHdReader.isInterleavedAc3Packet(trueHdPacket, trueHdPacket.size))
        assertEquals(48_000, BlurayTrueHdReader.mapTrueHdSampleRate(0))
        assertEquals(96_000, BlurayTrueHdReader.mapTrueHdSampleRate(1))

        // DTS:X / DTS-Express 归一化为 FFmpeg dca 支持的 audio/vnd.dts.hd
        assertEquals(MimeTypes.AUDIO_DTS_HD, DtsMimeNormalizingExtractor.normalizeAudioMime(MimeTypes.AUDIO_DTS_X))
        assertEquals(MimeTypes.AUDIO_DTS_HD, DtsMimeNormalizingExtractor.normalizeAudioMime(MimeTypes.AUDIO_DTS_EXPRESS))
        assertEquals(MimeTypes.AUDIO_TRUEHD, DtsMimeNormalizingExtractor.normalizeAudioMime(MimeTypes.AUDIO_TRUEHD))
        assertTrue(BlurayDtsReader.isDtsCoreSync(byteArrayOf(0x7F, 0xFE.toByte(), 0x80.toByte(), 0x01)))
        assertTrue(BlurayDtsReader.isDtsExtensionSync(byteArrayOf(0x64, 0x58, 0x20, 0x25)))
        assertFalse(BlurayDtsReader.isDtsCoreSync(byteArrayOf(0x64, 0x58, 0x20, 0x25)))

        // 解码器运行时 NPE（如 ERROR_CODE_UNSPECIFIED）应触发自动回退 MPV
        assertTrue(
            ExoPlaybackEngine.shouldFallbackToMpv(
                PlaybackException.ERROR_CODE_UNSPECIFIED,
                NullPointerException("FfmpegAudioDecoder"),
            ),
        )
    }

    @Test
    fun multiObjectPgsParserCompositesWideHorizontalTitleAndPreservesEpochObjects() {
        val parser = BlurayPgsSubtitleParser()

        // 1. 定义调色板 0（颜色 1 = 白色不透明）
        val pds = byteArrayOf(
            0x00, 0x00, // paletteId=0, version=0
            0x01, 0xEB.toByte(), 0x80.toByte(), 0x80.toByte(), 0xFF.toByte(),
        )
        parser.parsePds(androidx.media3.common.util.ParsableByteArray(pds), pds.size)

        // 2. 定义两个水平相邻的 ODS 对象（模拟《阿凡达》开头「二十世纪福克」+「斯影业」）
        fun makeOds(objId: Int, w: Int, h: Int, colorIdx: Int): ByteArray {
            // 每行用 RLE 填充 w 个 colorIdx + EOL (00 00)
            val rle = java.io.ByteArrayOutputStream()
            for (row in 0 until h) {
                rle.write(0x00)
                rle.write(0x80 or w) // colored run of length w
                rle.write(colorIdx)
                rle.write(0x00)
                rle.write(0x00) // EOL
            }
            val rleBytes = rle.toByteArray()
            val dataLen = 4 + rleBytes.size
            val out = java.io.ByteArrayOutputStream()
            out.write((objId ushr 8) and 0xFF); out.write(objId and 0xFF)
            out.write(0x00) // version
            out.write(0xC0) // first & last
            out.write((dataLen ushr 16) and 0xFF); out.write((dataLen ushr 8) and 0xFF); out.write(dataLen and 0xFF)
            out.write((w ushr 8) and 0xFF); out.write(w and 0xFF)
            out.write((h ushr 8) and 0xFF); out.write(h and 0xFF)
            out.write(rleBytes)
            return out.toByteArray()
        }

        // 先下发 PCS (Epoch Start = 0x80) 声明同时组合对象 0 (x=400, y=500) 和对象 1 (x=410, y=500)
        val pcsEpoch = byteArrayOf(
            0x07, 0x80.toByte(), // 1920
            0x04, 0x38, // 1080
            0x10, // fps
            0x00, 0x01, // compNum
            0x80.toByte(), // Epoch Start
            0x00, // paletteUpdate=0
            0x00, // paletteId=0
            0x02, // 2 composition objects!
            0x00, 0x00, 0x00, 0x00, 0x01, 0x90.toByte(), 0x01, 0xF4.toByte(), // obj 0 at (400, 500)
            0x00, 0x01, 0x00, 0x00, 0x01, 0x9A.toByte(), 0x01, 0xF4.toByte(), // obj 1 at (410, 500)
        )
        parser.parsePcs(androidx.media3.common.util.ParsableByteArray(pcsEpoch), pcsEpoch.size)
        // 在 Epoch Start 后加载调色板和两个对象
        parser.parsePds(androidx.media3.common.util.ParsableByteArray(pds), pds.size)
        val ods0 = makeOds(0, 10, 4, 1)
        val ods1 = makeOds(1, 8, 4, 1)
        parser.parseOds(androidx.media3.common.util.ParsableByteArray(ods0), ods0.size)
        parser.parseOds(androidx.media3.common.util.ParsableByteArray(ods1), ods1.size)

        val clusters = parser.resolveLayerClusters()
        assertEquals(1, clusters.size) // 水平相邻两对象合并为一个无缝集群
        assertEquals(2, clusters[0].size)

        val palette = IntArray(256).apply { this[1] = 0xFFFFFFFF.toInt() }
        val pixels = BlurayPgsSubtitleParser.compositeClusterPixels(clusters[0], palette, 400, 500, 18, 4)
        // 左侧对象 (x=400..409) 与右侧对象 (x=410..417) 全部完整绘制，无任何半截丢失
        assertEquals(0xFFFFFFFF.toInt(), pixels[0]) // obj 0 左上角
        assertEquals(0xFFFFFFFF.toInt(), pixels[17]) // obj 1 右上角

        // 3. 后续 Normal-case (0x00) PCS 不重传 ODS，仍应复用 Epoch 缓存里的两个对象
        val pcsNormal = pcsEpoch.copyOf().apply { this[7] = 0x00 }
        parser.parsePcs(androidx.media3.common.util.ParsableByteArray(pcsNormal), pcsNormal.size)
        val clustersAfterNormal = parser.resolveLayerClusters()
        assertEquals(1, clustersAfterNormal.size)
        assertEquals(2, clustersAfterNormal[0].size)
    }
}
