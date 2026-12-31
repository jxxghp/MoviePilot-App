package com.moviepilot.app

import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.engine.MpvPlaybackEngine
import com.moviepilot.rustbridge.LocalPlaybackLease
import com.moviepilot.rustbridge.PlaybackReceipt
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.delay
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** 真实 mpv 解码器读取完整本地样本，服务端断流无法帮助播放端通过测试。 */
@RunWith(AndroidJUnit4::class)
class LocalPlaybackLeaseTest {
    /** 监控与续租均失联时，到期关闭已缓冲音频。 */
    @Test fun offline() = verify(false)

    /** 长轮询收到管理员撤销时不等待到期。 */
    @Test fun revoked() = verify(true)

    /** 生成十秒静音 PCM 样本并观察释放后的进度及重播行为。 */
    private fun verify(revoke: Boolean) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val data = ByteBuffer.allocate(160044).order(ByteOrder.LITTLE_ENDIAN)
            .put("RIFF".toByteArray()).putInt(160036).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(8000).putInt(16000).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(160000).array()
        val sample = java.io.File.createTempFile("control", ".wav", context.cacheDir)
        sample.writeBytes(data)
        val ended = CountDownLatch(1)
        val cause = AtomicReference<String>()
        lateinit var engine: MpvPlaybackEngine
        try {
            instrumentation.runOnMainSync {
                val lease = LocalPlaybackLease(SystemClock.elapsedRealtime() + (if (revoke) 14000 else 3000), "截止") { action, _, _ ->
                    if (action == null && revoke) {
                        delay(2500)
                        PlaybackReceipt("stopped", 0, "撤销")
                    } else null
                }
                val req = MediaPlaybackRequest(url = sample.absolutePath, title = "test", isAudio = true, playbackLease = lease)
                engine = MpvPlaybackEngine(context, req, PlaybackPreferencesStore(context), 0L,
                    AtomicReference(req.url to emptyMap()), onStateSnapshot = { _, _, _ -> },
                    onVideoSizeChanged = { _, _ -> }, onTracksUpdated = { _, _ -> }, onEnded = {},
                    // 测试没有前台 Activity，跳过系统焦点申请以单独验证实际解码器。
                    manageAudioFocus = false, onError = { cause.set("error $it") }, onLeaseEnded = { cause.set(it); ended.countDown() })
            }
            assertTrue(ended.await(6, TimeUnit.SECONDS))
            assertEquals(if (revoke) "撤销" else "截止", cause.get())
            val position = engine.positionMs
            assertTrue("未实际解码：$position", position in 1L..6000L)
            instrumentation.runOnMainSync { engine.play() }
            SystemClock.sleep(500)
            assertFalse(engine.isPlaying)
            assertEquals(position, engine.positionMs)
        } finally {
            instrumentation.runOnMainSync { engine.release() }
            sample.delete()
        }
    }
}
