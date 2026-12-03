package com.moviepilot.rustbridge

import java.io.File
import java.util.concurrent.TimeUnit
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** 章节缩略图代理与媒体库图片同样依赖资源 Cookie，首次 401 时必须续签后重试成功。 */
class ChapterImageTransportTest {
    /** Coil 直接请求章节图代理时，客户端需在 401 后补齐资源 Cookie 并返回真实图片字节。 */
    @Test fun retriesChapterImageWithResourceCookie() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(401))
            server.enqueue(MockResponse().addHeader("Set-Cookie", "resource_token=synthetic-resource; Path=/"))
            server.enqueue(MockResponse().addHeader("Content-Type", "image/jpeg").setBody("synthetic-chapter-image"))

            val origin = server.url("/").toString().trimEnd('/')
            val client = NativeHttpTransport().buildImageClient({ origin }, { "synthetic-bearer" })
            try {
                val request = Request.Builder()
                    .url("$origin/api/v1/mediaserver/chapter-image?itemid=10830&index=0")
                    .build()
                client.newCall(request).execute().use { response ->
                    assertEquals(200, response.code)
                    assertEquals("synthetic-chapter-image", response.body!!.string())
                }
                val first = server.takeRequest(5, TimeUnit.SECONDS)
                val prime = server.takeRequest(5, TimeUnit.SECONDS)
                val retried = server.takeRequest(5, TimeUnit.SECONDS)
                assertNotNull(first)
                assertNotNull(prime)
                assertNotNull(retried)
                assertEquals("/api/v1/media/source", prime!!.path)
                assertEquals(first!!.path, retried!!.path)
                assertEquals("Bearer synthetic-bearer", retried.getHeader("Authorization"))
                assertEquals("resource_token=synthetic-resource", retried.getHeader("Cookie"))
                assertEquals(3, server.requestCount)
            } finally {
                client.dispatcher.executorService.shutdown()
                client.connectionPool.evictAll()
            }
        }
    }
}

/** 经真实图片客户端验证大小、分块传输、同源 Bearer 与资源 Cookie 续签共同生效。 */
@RunWith(Parameterized::class)
class ImageTransportTest(private val minimumBytes: Int, private val chunked: Boolean) {
    /** 有效 GIF 即使被上游误标为 PNG，续签后的代理响应也必须逐字节交给解码器。 */
    @Test fun preservesLibraryGifThroughAuthenticatedProxy() {
        val gif = paddedGif(minimumBytes)
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(401))
            server.enqueue(MockResponse().addHeader("Set-Cookie", "resource_token=synthetic-resource; Path=/"))
            val imageResponse = MockResponse().addHeader("Content-Type", "image/png")
            if (chunked) imageResponse.setChunkedBody(Buffer().write(gif), 8192)
            else imageResponse.setBody(Buffer().write(gif))
            server.enqueue(imageResponse)

            val origin = server.url("/").toString().trimEnd('/')
            val client = NativeHttpTransport().buildImageClient({ origin }, { "synthetic-bearer" })
            try {
                val request = Request.Builder().url("$origin/api/v1/system/img/1?imgurl=synthetic-library").build()
                client.newCall(request).execute().use { response ->
                    assertEquals(200, response.code)
                    assertEquals("image/png", response.body!!.contentType().toString())
                    assertEquals(if (chunked) -1L else gif.size.toLong(), response.body!!.contentLength())
                    assertArrayEquals(gif, response.body!!.bytes())
                }
                val first = server.takeRequest(5, TimeUnit.SECONDS)
                val prime = server.takeRequest(5, TimeUnit.SECONDS)
                val retried = server.takeRequest(5, TimeUnit.SECONDS)
                assertNotNull(first)
                assertNotNull(prime)
                assertNotNull(retried)
                assertEquals("/api/v1/media/source", prime!!.path)
                assertEquals(first!!.path, retried!!.path)
                assertEquals("Bearer synthetic-bearer", retried.getHeader("Authorization"))
                assertEquals("resource_token=synthetic-resource", retried.getHeader("Cookie"))
                assertEquals(3, server.requestCount)
            } finally {
                client.dispatcher.executorService.shutdown()
                client.connectionPool.evictAll()
            }
        }
    }

    /** 使用 GIF 标准注释扩展扩充共享双帧素材，不提交大型二进制或增加解码像素。 */
    private fun paddedGif(minimumBytes: Int): ByteArray {
        val fixture = generateSequence(File(checkNotNull(System.getProperty("user.dir")))) { it.parentFile }
            .map { File(it, "shared/fixtures/animated-images/two-frames.gif") }
            .first { it.isFile }.readBytes()
        check(fixture.last() == 0x3b.toByte())
        val output = Buffer().write(fixture, 0, fixture.size - 1).writeByte(0x21).writeByte(0xfe)
        val padding = ByteArray(255) { 'x'.code.toByte() }
        while (output.size + 2 < minimumBytes) {
            val count = minOf(255L, maxOf(1L, minimumBytes - output.size - 3)).toInt()
            output.writeByte(count).write(padding, 0, count)
        }
        return output.writeByte(0).writeByte(0x3b).readByteArray()
    }

    /** 合成封面的体积与传输方式矩阵。 */
    companion object {
        /** 覆盖旧阈值以下、刚超旧阈值及约 13MiB 的封面，两种 HTTP 传输方式均执行。 */
        @JvmStatic
        @Parameterized.Parameters(name = "minimumBytes={0}, chunked={1}")
        fun cases(): List<Array<Any>> = listOf(5_019_652, 8 * 1024 * 1024 + 1, 13_249_632)
            .flatMap { bytes -> listOf(arrayOf<Any>(bytes, false), arrayOf<Any>(bytes, true)) }
    }
}
