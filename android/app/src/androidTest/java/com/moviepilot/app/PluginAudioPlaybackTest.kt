package com.moviepilot.app

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.moviepilot.pluginhost.runtime.AndroidPluginNativeCapabilities
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** 通过生产插件桥和真实 Android MediaPlayer 验证短流续读及曲尾事件。 */
@RunWith(AndroidJUnit4::class)
class PluginAudioPlaybackTest {
    /** 同一地址恢复完整音频后，从原来的断点播到曲尾。 */
    @Test fun shortStreamResumesBeforeReportingCompletion() {
        verifyShortStream(recovers = true)
    }

    /** 连续短流暂停原曲，下一次手动继续仍保留播放身份。 */
    @Test fun repeatedShortStreamPausesAndCanResumeManually() {
        verifyShortStream(recovers = false)
    }

    /** 收集宿主的正式事件，检查断点、重试和唯一的完成事件。 */
    private fun verifyShortStream(recovers: Boolean) = AudioRangeServer().use { fixture ->
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val executor = Executors.newSingleThreadExecutor()
        val started = AtomicReference<JsonObject>()
        val responses = CopyOnWriteArrayList<String>()
        val ended = CopyOnWriteArrayList<JsonObject>()
        val states = CopyOnWriteArrayList<JsonObject>()
        val interrupted = CountDownLatch(1)
        val finished = CountDownLatch(1)
        val bridge = AndroidPluginNativeCapabilities(
            appContext = instrumentation.targetContext,
            okHttp = OkHttpClient(),
            executor = executor,
            sessionProvider = { null },
            sendResponse = { id, ok, data, code, _, _ ->
                responses += if (ok) id else "$id:$code"
                if (id == "start" && ok) started.set(data)
            },
            sendDeviceEvent = { event, data ->
                when (event) {
                    "audio.play.progress" -> if (recovers && data["positionMs"]!!.jsonPrimitive.int >= 1_500) {
                        fixture.complete.set(true)
                    }
                    "audio.play.ended" -> {
                        ended += data
                        finished.countDown()
                    }
                    "audio.play.state" -> {
                        states += data
                        if (data["state"]?.jsonPrimitive?.content == "paused") interrupted.countDown()
                    }
                }
            },
        )
        try {
            instrumentation.runOnMainSync {
                assertTrue(bridge.handle("audio.play", "start", buildJsonObject {
                    put("url", fixture.url)
                    put("durationMs", 9_000)
                    put("rate", 2.0)
                    put("showInStatusBar", false)
                }))
            }
            if (!recovers) {
                assertTrue("短流必须停在原曲：$states $ended", interrupted.await(12, TimeUnit.SECONDS))
                assertTrue("提前结束不得发出完成事件", ended.isEmpty())
                val paused = states.last()
                assertTrue(paused["positionMs"]!!.jsonPrimitive.int in 2_350..3_650)
                assertEquals(started.get()["playbackId"], paused["playbackId"])
                fixture.complete.set(true)
                instrumentation.runOnMainSync {
                    assertTrue(bridge.handle("audio.resume", "resume", JsonObject(emptyMap())))
                }
            }
            assertTrue("没有播到曲尾：$states $ended", finished.await(14, TimeUnit.SECONDS))
            assertNotNull(started.get())
            assertEquals(listOf(started.get()["playbackId"]), ended.map { it["playbackId"] })
            assertEquals(9_000, ended.single()["durationMs"]!!.jsonPrimitive.int)
            assertTrue("续读必须重新打开音频地址", fixture.requests.size >= 2)
            assertEquals(if (recovers) listOf("start") else listOf("start", "resume"), responses)
        } finally {
            instrumentation.runOnMainSync { bridge.cleanup() }
            executor.shutdownNow()
        }
    }
}

/** 只监听设备回环地址，提供可重开的 3 秒或 9 秒 WAV Range 流。 */
private class AudioRangeServer : AutoCloseable {
    private val server = ServerSocket(0, 10, InetAddress.getByName("127.0.0.1"))
    private val partial = wave(3)
    private val full = wave(9)
    private val executor = Executors.newCachedThreadPool()
    val complete = AtomicBoolean()
    val requests = CopyOnWriteArrayList<Boolean>()
    val url = "http://127.0.0.1:${server.localPort}/fixture.wav"

    init {
        executor.execute {
            while (!server.isClosed) {
                val client = runCatching { server.accept() }.getOrNull() ?: break
                executor.execute { client.use { runCatching { respond(it) } } }
            }
        }
    }

    /** 按当前流版本为 HEAD、完整 GET 和字节范围返回一致的长度。 */
    private fun respond(client: Socket) {
        client.soTimeout = 3_000
        val reader = client.getInputStream().bufferedReader(Charsets.US_ASCII)
        val request = reader.readLine() ?: return
        val headers = generateSequence { reader.readLine()?.takeIf { it.isNotEmpty() } }.toList()
        val range = headers.firstOrNull { it.startsWith("Range: bytes=", ignoreCase = true) }
            ?.substringAfter('=')?.split('-', limit = 2)
        val useFull = complete.get()
        requests += useFull
        val data = if (useFull) full else partial
        val start = range?.firstOrNull()?.toIntOrNull() ?: 0
        val end = (range?.getOrNull(1)?.toIntOrNull() ?: data.lastIndex).coerceAtMost(data.lastIndex)
        val length = (end - start + 1).coerceAtLeast(0)
        val status = when {
            length == 0 -> "416 Range Not Satisfiable"
            range != null -> "206 Partial Content"
            else -> "200 OK"
        }
        val output = client.getOutputStream()
        val response = buildString {
            append("HTTP/1.1 $status\r\nContent-Type: audio/wav\r\nAccept-Ranges: bytes\r\n")
            append("Connection: close\r\nCache-Control: no-store\r\nContent-Length: $length\r\n")
            if (length == 0) append("Content-Range: bytes */${data.size}\r\n")
            else if (range != null) append("Content-Range: bytes $start-$end/${data.size}\r\n")
            append("\r\n")
        }
        output.write(response.toByteArray(Charsets.US_ASCII))
        if (!request.startsWith("HEAD ") && length > 0) output.write(data, start, length)
        output.flush()
    }

    /** 生成带完整 PCM 字节数的 WAV，避免解码器将该流识别成损坏文件。 */
    private fun wave(seconds: Int): ByteArray {
        val sampleBytes = 8_000 * seconds * 2
        return ByteBuffer.allocate(44 + sampleBytes).order(ByteOrder.LITTLE_ENDIAN)
            .put("RIFF".toByteArray()).putInt(sampleBytes + 36)
            .put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(8_000).putInt(16_000).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(sampleBytes).array()
    }

    /** 释放本轮回环服务的专用端口和线程。 */
    override fun close() {
        server.close()
        executor.shutdownNow()
    }
}
