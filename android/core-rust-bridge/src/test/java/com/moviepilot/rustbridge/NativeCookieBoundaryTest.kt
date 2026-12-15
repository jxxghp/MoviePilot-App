package com.moviepilot.rustbridge

import java.nio.file.Files
import java.nio.file.Path
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 通过真实回环 HTTP 验证各生产入口同时发送资源 Cookie 与 CF Cookie，并消费同源响应续签。 */
class NativeCookieBoundaryTest {
    /** 本实例使用捕获时的语言，外部请求即使显式传入也会剥除实例语言头。 */
    @Test fun requestLanguageFollowsItsOriginalInstance() = runBlocking {
        MockWebServer().use { server ->
            MockWebServer().use { outside ->
                val root = server.url("/moviepilot/").toString()
                val url = server.url("/moviepilot/api/v1/").toString()
                val transport = NativeHttpTransport()
                transport.replaceCookieSession(root, SYNTHETIC_BEARER)
                transport.setRequestLanguage("zh-TW")
                val request = transport.captureCookieRequest(url, SYNTHETIC_BEARER)
                transport.setRequestLanguage("en-US")
                server.enqueue(MockResponse().setBody("ok"))
                outside.enqueue(MockResponse().setBody("ok"))
                assertEquals(200, withTimeout(3_000) {
                    transport.execute(url, token = SYNTHETIC_BEARER, cookieRequest = request)
                }.status)
                assertEquals("zh-TW", server.takeRequest(3, TimeUnit.SECONDS)?.getHeader("X-MoviePilot-Locale"))
                assertEquals(200, withTimeout(3_000) {
                    transport.execute(
                        outside.url("/outside").toString(),
                        extraHeaders = mapOf("X-MoviePilot-Locale" to "zh-TW"),
                        cookieRequest = request,
                    )
                }.status)
                val externalRequest = requireNotNull(outside.takeRequest(3, TimeUnit.SECONDS))
                assertEquals(null, externalRequest.getHeader("X-MoviePilot-Locale"))
            }
        }
    }

    /** 普通 REST 在已有资源 Cookie 时仍须保留 CF Cookie，下一次请求使用服务端续签值。 */
    @Test fun synchronousRestPreservesResourceAndCloudflareCookiesAcrossRenewal() = runBlocking {
        assertRestCookieRenewal(cancellable = false)
    }

    /** 可取消 REST 与普通入口遵守相同 Cookie 合并及续签约定。 */
    @Test fun cancellableRestPreservesResourceAndCloudflareCookiesAcrossRenewal() = runBlocking {
        assertRestCookieRenewal(cancellable = true)
    }

    /** Multipart 文件和表单字段不变，上传回执续签的资源 Cookie 仍与 CF Cookie 共存。 */
    @Test fun multipartPreservesResourceAndCloudflareCookiesAcrossRenewal() = runBlocking {
        NativeCookieFixture().use { fixture ->
            fixture.seedResourceCookie()
            val bytes = "附件🙂".toByteArray(Charsets.UTF_8)
            for (index in 0..1) {
                fixture.enqueueRenewingResponse(index, MockResponse().setBody("upload-$index"))
                val response = withTimeout(3_000) {
                    fixture.transport.uploadMultipart(
                        url = fixture.url("upload"), token = SYNTHETIC_BEARER,
                        fieldName = "file", fileName = "synthetic.txt", mimeType = "text/plain",
                        bytes = bytes, formFields = mapOf("session_id" to "synthetic-session"),
                    )
                }
                assertEquals(200, response.status)
                assertEquals("upload-$index", response.body)
                val request = fixture.takeRequest()
                fixture.assertPrivateHeaders(request, fixture.resourceValueBefore(index))
                assertEquals("POST", request.method)
                assertTrue(request.getHeader("Content-Type").orEmpty().startsWith("multipart/form-data;"))
                val body = request.body.readUtf8()
                assertTrue(body.contains("name=\"session_id\""))
                assertTrue(body.contains("synthetic-session"))
                assertTrue(body.contains("filename=\"synthetic.txt\""))
                assertTrue(body.contains("附件🙂"))
            }
        }
    }

    /** Agent SSE 的响应控制头和真实 Rust 事件解析不改变 Cookie 合并与续签资格。 */
    @Test fun agentSsePreservesResourceAndCloudflareCookiesAcrossRenewal() = runBlocking {
        NativeCookieFixture().use { fixture ->
            fixture.seedResourceCookie()
            for (index in 0..1) {
                fixture.enqueueRenewingResponse(index, MockResponse()
                    .setHeader("Content-Type", "text/event-stream; charset=utf-8")
                    .setHeader("X-MoviePilot-Agent-Control", "steering")
                    .setBody("data: 回执-$index🙂\n\ndata: [DONE]\n\n"))
                val frames = withTimeout(3_000) {
                    fixture.transport.streamAgentSse(
                        fixture.url("agent-stream"), SYNTHETIC_BEARER, SYNTHETIC_PAYLOAD,
                    ) {}.toList()
                }
                assertEquals(listOf("回执-$index🙂", "[DONE]"), frames.map { it.event.data })
                assertTrue(frames.all { it.controlHeader == "steering" })
                val request = fixture.takeRequest()
                fixture.assertPrivateHeaders(request, fixture.resourceValueBefore(index))
                assertEquals("POST", request.method)
                assertEquals("1", request.getHeader("X-MoviePilot-Agent-Interaction"))
                assertEquals(SYNTHETIC_PAYLOAD, request.body.readUtf8())
            }
        }
    }

    /** 原有系统 SSE 使用 GET 及调用方头，同时保留资源 Cookie 与 CF Cookie 并响应续签。 */
    @Test fun legacySsePreservesResourceAndCloudflareCookiesAcrossRenewal() = runBlocking {
        NativeCookieFixture().use { fixture ->
            fixture.seedResourceCookie()
            for (index in 0..1) {
                fixture.enqueueRenewingResponse(index, MockResponse()
                    .setHeader("Content-Type", "text/event-stream")
                    .setBody("event: progress\ndata: 进度-$index\n\ndata: [DONE]\n\n"))
                val frames = withTimeout(3_000) {
                    fixture.transport.streamSse(
                        fixture.url("legacy-stream"), SYNTHETIC_BEARER,
                        extraHeaders = mapOf("X-Synthetic-Progress" to "preserved"),
                    ).toList()
                }
                assertEquals(listOf("进度-$index", "[DONE]"), frames.map { it.data })
                assertEquals("progress", frames.first().event)
                val request = fixture.takeRequest()
                fixture.assertPrivateHeaders(request, fixture.resourceValueBefore(index))
                assertEquals("GET", request.method)
                assertEquals("preserved", request.getHeader("X-Synthetic-Progress"))
                assertEquals(null, request.getHeader("X-MoviePilot-Agent-Interaction"))
            }
        }
    }

    /** 落盘媒体下载也须发送完整 Cookie；输出只写入外置任务目录并在测试后删除。 */
    @Test fun fileDownloadPreservesResourceAndCloudflareCookiesAcrossRenewal() = runBlocking {
        NativeCookieFixture().use { fixture ->
            fixture.seedResourceCookie()
            val taskRoot = Files.createDirectories(if (Files.isDirectory(Path.of("/Volumes/DISK"))) {
                Path.of("/Volumes/DISK/TmpBuild/moviepilot-r07b5a/tmp")
            } else Path.of(System.getenv("RUNNER_TEMP") ?: System.getProperty("java.io.tmpdir")))
            val directory = Files.createTempDirectory(taskRoot, "native-cookie-file-")
            val destination = directory.resolve("synthetic-media.bin").toFile()
            try {
                for (index in 0..1) {
                    val bytes = byteArrayOf(0, 1, 127, -128, -1, index.toByte())
                    fixture.enqueueRenewingResponse(index, MockResponse().setBody(Buffer().write(bytes)))
                    assertTrue(withTimeout(3_000) {
                        fixture.transport.downloadToFile(
                            url = fixture.url("download"), method = "POST", token = SYNTHETIC_BEARER,
                            body = SYNTHETIC_PAYLOAD, destFile = destination,
                        )
                    })
                    assertArrayEquals(bytes, destination.readBytes())
                    val request = fixture.takeRequest()
                    fixture.assertPrivateHeaders(request, fixture.resourceValueBefore(index))
                    assertEquals("POST", request.method)
                    assertEquals(SYNTHETIC_PAYLOAD, request.body.readUtf8())
                }
            } finally {
                Files.deleteIfExists(destination.toPath())
                Files.deleteIfExists(directory)
            }
        }
    }

    /** 两种 REST 实现都经过真实网络，在首轮和续签后分别核对实际请求头。 */
    private suspend fun assertRestCookieRenewal(cancellable: Boolean) {
        NativeCookieFixture().use { fixture ->
            fixture.seedResourceCookie()
            for (index in 0..1) {
                fixture.enqueueRenewingResponse(index, MockResponse().setBody("rest-$index"))
                val response = withTimeout(3_000) {
                    fixture.transport.execute(
                        url = fixture.url("rest"), method = "POST", token = SYNTHETIC_BEARER,
                        body = SYNTHETIC_PAYLOAD, cancellable = cancellable,
                    )
                }
                assertEquals(200, response.status)
                assertEquals("rest-$index", response.body)
                val request = fixture.takeRequest()
                fixture.assertPrivateHeaders(request, fixture.resourceValueBefore(index))
                assertEquals("POST", request.method)
                assertEquals(SYNTHETIC_PAYLOAD, request.body.readUtf8())
            }
        }
    }
}

/** 使用合成令牌和单实例本机端口的生产传输夹具，不替换网络实现、CookieJar 或 Rust 桥。 */
private class NativeCookieFixture : AutoCloseable {
    val transport = NativeHttpTransport()
    private val server = MockWebServer()
    private val cookiePath = "/synthetic-instance/"

    init {
        server.start()
    }

    /** 只构造本案例自身实例子路径内的回环地址。 */
    fun url(endpoint: String): String = server.url("$cookiePath$endpoint").toString()

    /** 先通过真实响应保存资源 Cookie，再启用只对本实例生效的 CF 凭据 Provider。 */
    suspend fun seedResourceCookie() {
        server.enqueue(MockResponse().setHeader("Set-Cookie", "resource_token=synthetic-seed; Path=$cookiePath; HttpOnly")
            .setBody("seed"))
        assertEquals(200, withTimeout(3_000) { transport.execute(url("seed")) }.status)
        assertEquals(null, takeRequest().getHeader("Cookie"))
        val instanceBase = server.url(cookiePath).toString()
        transport.cfAccessTokenProvider = { requestUrl ->
            if (RustCoreBridge.containsUrl(instanceBase, requestUrl)) SYNTHETIC_CF else null
        }
    }

    /** 每轮由真实响应续签同名同路径 Cookie，后续请求必须使用最新值。 */
    fun enqueueRenewingResponse(index: Int, response: MockResponse) {
        server.enqueue(response.setHeader("Set-Cookie", "resource_token=synthetic-renewed-$index; Path=$cookiePath; HttpOnly"))
    }

    /** 以服务端记录的 Cookie 对校验共存和唯一性，不读取客户端内存来替代网络证据。 */
    fun assertPrivateHeaders(request: RecordedRequest, resource: String) {
        assertEquals("Bearer $SYNTHETIC_BEARER", request.getHeader("Authorization"))
        assertEquals(SYNTHETIC_CF, request.getHeader("cf-access-token"))
        val cookiePairs = request.headers.values("Cookie").flatMap { it.split(';') }.map(String::trim)
        assertEquals("资源 Cookie 必须保留且不重复", listOf("resource_token=$resource"),
            cookiePairs.filter { it.substringBefore('=') == "resource_token" })
        assertEquals("CF Cookie 必须与资源 Cookie 共存且不重复", listOf("CF_Authorization=$SYNTHETIC_CF"),
            cookiePairs.filter { it.substringBefore('=') == "CF_Authorization" })
    }

    /** 第二轮对应第一轮已通过 HTTP 保存的续签值。 */
    fun resourceValueBefore(index: Int): String = if (index == 0) "synthetic-seed" else "synthetic-renewed-${index - 1}"

    /** 在限定时间内取得真实服务端请求，避免无响应错误被测试当成成功。 */
    fun takeRequest(): RecordedRequest = requireNotNull(server.takeRequest(3, TimeUnit.SECONDS)) { "未收到合成实例请求" }

    /** 只关闭本案例连接池与回环服务；反射仅用于清理生产客户端，不修改其行为。 */
    override fun close() {
        val field = NativeHttpTransport::class.java.getDeclaredField("defaultClient").apply { isAccessible = true }
        val client = field.get(transport) as OkHttpClient
        client.dispatcher.cancelAll()
        client.connectionPool.evictAll()
        server.shutdown()
        client.dispatcher.executorService.shutdownNow()
    }
}

private const val SYNTHETIC_BEARER = "synthetic-cookie-bearer"
private const val SYNTHETIC_CF = "synthetic-cookie-cf"
private const val SYNTHETIC_PAYLOAD = "{\"text\":\"合成🙂\",\"session_id\":\"synthetic-session\"}"
