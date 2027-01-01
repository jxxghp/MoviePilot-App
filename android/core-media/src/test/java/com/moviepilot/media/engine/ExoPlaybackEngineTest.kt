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

    @Test
    fun externalSupFileWithPgHeadersAndTimestampsParsesTimedDisplaySets() {
        val parser = BlurayPgsSubtitleParser()

        fun wrapSupPacket(pts90k: Long, segmentType: Int, payload: ByteArray): ByteArray {
            val out = java.io.ByteArrayOutputStream()
            out.write(0x50) // 'P'
            out.write(0x47) // 'G'
            out.write(((pts90k ushr 24) and 0xFF).toInt())
            out.write(((pts90k ushr 16) and 0xFF).toInt())
            out.write(((pts90k ushr 8) and 0xFF).toInt())
            out.write((pts90k and 0xFF).toInt())
            // DTS = 0
            out.write(0); out.write(0); out.write(0); out.write(0)
            out.write(segmentType and 0xFF)
            out.write((payload.size ushr 8) and 0xFF)
            out.write(payload.size and 0xFF)
            out.write(payload)
            return out.toByteArray()
        }

        val pcsShow = byteArrayOf(
            0x07, 0x80.toByte(), 0x04, 0x38, 0x10, 0x00, 0x01, 0x80.toByte(), 0x00, 0x00, 0x01,
            0x00, 0x00, 0x00, 0x00, 0x01, 0x90.toByte(), 0x01, 0xF4.toByte(),
        )
        val pds = byteArrayOf(0x00, 0x00, 0x01, 0xEB.toByte(), 0x80.toByte(), 0x80.toByte(), 0xFF.toByte())
        val rle = byteArrayOf(0x00, 0x84.toByte(), 0x01, 0x00, 0x00, 0x00, 0x84.toByte(), 0x01, 0x00, 0x00)
        val odsLen = 4 + rle.size
        val ods = byteArrayOf(
            0x00, 0x00, 0x00, 0xC0.toByte(),
            0x00, 0x00, odsLen.toByte(),
            0x00, 0x04, 0x00, 0x02,
        ) + rle
        val pcsClear = byteArrayOf(
            0x07, 0x80.toByte(), 0x04, 0x38, 0x10, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00,
        )

        val supBytes = java.io.ByteArrayOutputStream().apply {
            // 1.0s (90_000 ticks) 显示 1 个字幕图层
            write(wrapSupPacket(90_000L, 0x16, pcsShow))
            write(wrapSupPacket(90_000L, 0x14, pds))
            write(wrapSupPacket(90_000L, 0x15, ods))
            write(wrapSupPacket(90_000L, 0x80, ByteArray(0)))
            // 4.0s (360_000 ticks) 清屏
            write(wrapSupPacket(360_000L, 0x16, pcsClear))
            write(wrapSupPacket(360_000L, 0x80, ByteArray(0)))
        }.toByteArray()

        val pba = androidx.media3.common.util.ParsableByteArray(supBytes)
        assertTrue(parser.isSupFramed(pba))
        val sets = parser.parseSupTimedDisplaySets(pba)
        assertEquals(2, sets.size)
        assertEquals(1_000_000L, sets[0].startTimeUs)
        assertEquals(3_000_000L, sets[0].durationUs)
        assertEquals(1, sets[0].layers.size)
        assertEquals(4_000_000L, sets[1].startTimeUs)
        assertEquals(androidx.media3.common.C.TIME_UNSET, sets[1].durationUs)
        assertTrue(sets[1].layers.isEmpty())
    }

    @Test
    fun sharedLocalPlaybackControlSurvivesEngineSwitchPastInitialDeadline() {
        kotlinx.coroutines.runBlocking {
            var fakeNow = 1_000L
            val actions = mutableListOf<String?>()
            val lease = com.moviepilot.rustbridge.LocalPlaybackLease(
                deadlineMs = 3_000L,
                reason = "expired",
                exchange = { action, _, _ ->
                    actions += action
                    when (action) {
                        "renew" -> com.moviepilot.rustbridge.PlaybackReceipt("playing", 10_000L, null)
                        "stop" -> com.moviepilot.rustbridge.PlaybackReceipt("stopped", 0L, null)
                        else -> com.moviepilot.rustbridge.PlaybackReceipt("playing", 10_000L, null)
                    }
                },
            )
            val testScope = kotlinx.coroutines.CoroutineScope(
                kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Default,
            )
            var currentPos = 5_000L
            var terminated = false
            val shared = LocalPlaybackControl(
                lease = lease,
                position = { currentPos },
                terminate = { terminated = true },
                now = { fakeNow },
                scope = testScope,
            )
            assertTrue(shared.start())
            // 等一次续期发生，将截止时间延展到初始截止（3000）之后
            val deadlineWait = System.currentTimeMillis() + 3_000L
            while ("renew" !in actions && System.currentTimeMillis() < deadlineWait) {
                kotlinx.coroutines.delay(50)
            }
            assertTrue("expected lease renewal before switching engine", "renew" in actions)
            // 时钟跨过初始截止时间 3_000L，模拟手动切换内核或自动回退：旧内核不关闭共享控制，新内核仅 rebind + start()
            fakeNow = 5_500L
            currentPos = 12_000L
            shared.rebind({ currentPos }) { terminated = true }
            assertTrue(shared.start())
            assertFalse("switching engine must not send stop", "stop" in actions)
            assertFalse(terminated)
            // 仅真正退出会话时关闭一次
            shared.close()
            kotlinx.coroutines.delay(100)
            assertEquals(1, actions.count { it == "stop" })
        }
    }

    @Test
    fun authorizedMediaSessionPlayerEnforcesLeaseOnResumeAndRejection() {
        kotlinx.coroutines.runBlocking {
            val delegate = java.lang.reflect.Proxy.newProxyInstance(
                androidx.media3.common.Player::class.java.classLoader,
                arrayOf(androidx.media3.common.Player::class.java),
            ) { _, method, _ ->
                when (method.returnType) {
                    java.lang.Boolean.TYPE -> false
                    java.lang.Integer.TYPE -> 0
                    java.lang.Long.TYPE -> 0L
                    java.lang.Float.TYPE -> 1f
                    else -> null
                }
            } as androidx.media3.common.Player

            // 1. 允许恢复：应用内暂停后，系统媒体会话触发 play / setPlayWhenReady(true) 经授权恢复
            var allowResume = true
            var underlyingPlays = 0
            var underlyingPauses = 0
            var endedReason: String? = null
            val lease = com.moviepilot.rustbridge.LocalPlaybackLease(
                deadlineMs = 10_000L,
                reason = "denied",
                exchange = { action, _, _ ->
                    when (action) {
                        "pause" -> com.moviepilot.rustbridge.PlaybackReceipt("paused", 0L, null)
                        "resume" -> if (allowResume) {
                            com.moviepilot.rustbridge.PlaybackReceipt("playing", 10_000L, null)
                        } else {
                            com.moviepilot.rustbridge.PlaybackReceipt("stopped", 0L, "lease denied")
                        }
                        else -> com.moviepilot.rustbridge.PlaybackReceipt("playing", 10_000L, null)
                    }
                },
            )
            val control = LocalPlaybackControl(
                lease = lease,
                position = { 1_000L },
                terminate = { endedReason = it },
                now = { 1_000L },
                scope = kotlinx.coroutines.CoroutineScope(
                    kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Default,
                ),
            )
            val sessionPlayer = AuthorizedMediaSessionPlayer(
                delegate = delegate,
                onPlayRequested = { control.resume { underlyingPlays++ } },
                onPauseRequested = {
                    control.pause()
                    underlyingPauses++
                },
            )
            assertTrue(control.start())
            // 应用内先暂停
            control.pause()
            kotlinx.coroutines.delay(80)
            // 系统播放键恢复（允许）
            sessionPlayer.play()
            kotlinx.coroutines.delay(120)
            assertEquals(1, underlyingPlays)
            assertEquals(null, endedReason)

            // 2. 拒绝恢复：再次暂停后租约拒绝 resume，系统 setPlayWhenReady(true) 绝不能恢复播放
            allowResume = false
            sessionPlayer.pause()
            kotlinx.coroutines.delay(80)
            assertEquals(1, underlyingPauses)
            sessionPlayer.playWhenReady = true
            kotlinx.coroutines.delay(120)
            assertEquals(1, underlyingPlays)
            assertEquals("lease denied", endedReason)
            control.close()
        }
    }

    @Test
    fun resolveInitialStreamRoutePreservesSwitchedBackupRouteAndHeaders() {
        okhttp3.mockwebserver.MockWebServer().use { primary ->
            okhttp3.mockwebserver.MockWebServer().use { backup ->
                primary.enqueue(okhttp3.mockwebserver.MockResponse().setResponseCode(503))
                backup.enqueue(okhttp3.mockwebserver.MockResponse().setResponseCode(200).setBody("ok-backup"))
                val primaryUrl = primary.url("/stream.mkv").toString()
                val backupUrl = backup.url("/backup.mkv").toString()
                val request = com.moviepilot.media.MediaPlaybackRequest(
                    url = primaryUrl,
                    title = "Switch Route Test",
                    streamHeaders = mapOf("X-Route" to "primary"),
                )
                val backupHeaders = mapOf("X-Route" to "backup-token")
                val activeRef = java.util.concurrent.atomic.AtomicReference(backupUrl to backupHeaders)

                val (resolvedUrl, resolvedHeaders) = resolveInitialStreamRoute(request, activeRef)
                assertEquals(backupUrl, resolvedUrl)
                assertEquals(backupHeaders, resolvedHeaders)

                // 按切换后的参数初始化代理与 OkHttp 客户端，确认仅访问备用线路且携带成对请求头，主线路 0 请求
                val okHttp = com.moviepilot.media.PlaybackHttpDataSource.createOkHttpClient(
                    originUrl = primaryUrl,
                    headers = emptyMap(),
                    allowSelfSignedTls = false,
                    streamUrl = resolvedUrl,
                    streamHeaders = resolvedHeaders,
                    activeStreamProvider = { activeRef.get() },
                )
                LoopbackAuthProxy(okHttp, resolvedUrl, activeRef).use { proxy ->
                    val body = java.net.URL(proxy.streamUrl).readText()
                    assertEquals("ok-backup", body)
                }
                assertEquals(0, primary.requestCount)
                assertEquals(1, backup.requestCount)
                assertEquals("backup-token", backup.takeRequest().getHeader("X-Route"))
            }
        }
    }
}
