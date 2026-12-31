package com.moviepilot.rustbridge

import com.moviepilot.rustcore.SseEventFfi
import java.io.IOException
import java.net.InetAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.ThreadContextElement
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.Headers
import okhttp3.OkHttpClient
import okhttp3.Response
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okhttp3.mockwebserver.SocketPolicy
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 经真实回环 HTTP、OkHttp UTF-8 解码和宿主 Rust 解析器验证生产 SSE 与附件传输边界。 */
class AgentSseTransportTest {
    /** 单字节 HTTP 分块刻意拆开中文和 emoji，保留 CRLF、多行 data、响应控制头和交互请求头。 */
    @Test fun agentStreamPreservesUtf8MultilineAndRealControlHeaders() = runBlocking {
        SseTransportFixture().use { fixture ->
            val body = ": heartbeat\r\n\r\nid: frame-中文\r\nevent: message\r\n" +
                "data: 中文🙂\r\ndata: 第二行🚀\r\n\r\ndata: [DONE]\r\n\r\n"
            fixture.route = {
                MockResponse().setHeader("Content-Type", "Text/Event-Stream; charset=utf-8")
                    .setHeader("X-MoviePilot-Agent-Control", "steering-ack")
                    .setChunkedBody(Buffer().writeUtf8(body), 1)
                    .throttleBody(1, 1, TimeUnit.MILLISECONDS)
            }
            val frames = withTimeout(5_000) {
                fixture.transport.streamAgentSse(fixture.url("/agent"), TOKEN, PAYLOAD) {}.toList()
            }
            assertEquals(2, frames.size)
            assertEquals(SseEventFfi("message", "中文🙂\n第二行🚀", "frame-中文", false), frames[0].event)
            assertEquals(SseEventFfi("message", "[DONE]", null, true), frames[1].event)
            assertEquals(listOf("steering-ack", "steering-ack"), frames.map { it.controlHeader })
            val request = fixture.takeRequest()
            assertEquals("POST", request.method)
            assertEquals("Bearer $TOKEN", request.getHeader("Authorization"))
            assertEquals("text/event-stream", request.getHeader("Accept"))
            assertEquals("1", request.getHeader("X-MoviePilot-Agent-Interaction"))
            assertTrue(request.getHeader("Content-Type").orEmpty().startsWith("application/json"))
            assertEquals(PAYLOAD, request.body.readUtf8())
        }
    }

    /** 自然 EOF 冲刷未带空行的最后一帧；缺失控制头必须保持空值。 */
    @Test fun agentStreamFlushesEofWithoutInventingControlHeader() = runBlocking {
        SseTransportFixture().use { fixture ->
            fixture.route = { sse("event: done\ndata: 尾帧🙂") }
            val frames = withTimeout(3_000) {
                fixture.transport.streamAgentSse(fixture.url("/tail"), null, PAYLOAD) {}.toList()
            }
            assertEquals(listOf(NativeAgentSseFrame(SseEventFfi("done", "尾帧🙂", null, true), null)), frames)
            assertEquals(null, fixture.takeRequest().getHeader("Authorization"))
        }
    }

    /** HTTP 失败即使正文长得像 SSE 也不能交付首帧，且鉴权失效与普通 403 分开处理。 */
    @Test fun agentStreamRejectsHttpBeforePublishingAnyFrame() = runBlocking {
        SseTransportFixture().use { fixture ->
            for ((index, case) in listOf(
                Triple(401, "unauthorized", true),
                Triple(403, "invalid token", true),
                Triple(403, "permission denied", false),
                Triple(503, "unavailable", false),
            ).withIndex()) {
                val failures = AtomicInteger()
                fixture.route = { sse("data: ${case.second}\n\ndata: [DONE]\n\n").setResponseCode(case.first) }
                val delivered = mutableListOf<NativeAgentSseFrame>()
                val failure = runCatching {
                    withTimeout(3_000) {
                        fixture.transport.streamAgentSse(fixture.url("/http-$index"), TOKEN, PAYLOAD) {
                            failures.incrementAndGet()
                        }.collect { delivered += it }
                    }
                }.exceptionOrNull()
                assertTrue("HTTP ${case.first} must reject", failure is IllegalStateException)
                assertTrue("HTTP ${case.first} must not publish", delivered.isEmpty())
                assertEquals(if (case.third) 1 else 0, failures.get())
                fixture.takeRequest()
            }
        }
    }

    /** 缺失或错误 MIME 的成功响应同样不能让 JSON、HTML 或伪 SSE 进入 Agent 业务归约。 */
    @Test fun agentStreamRejectsNonSseMimeBeforePublishingAnyFrame() = runBlocking {
        SseTransportFixture().use { fixture ->
            for ((index, mime) in listOf(null, "application/json", "text/html", "text/event-streamish").withIndex()) {
                fixture.route = {
                    MockResponse().setBody("data: 不能显示🙂\n\ndata: [DONE]\n\n").apply {
                        if (mime != null) setHeader("Content-Type", mime)
                    }
                }
                val delivered = mutableListOf<NativeAgentSseFrame>()
                val failures = AtomicInteger()
                val failure = runCatching {
                    withTimeout(3_000) {
                        fixture.transport.streamAgentSse(fixture.url("/mime-$index"), TOKEN, PAYLOAD) {
                            failures.incrementAndGet()
                        }.collect { delivered += it }
                    }
                }.exceptionOrNull()
                assertTrue("MIME $mime must reject", failure is IllegalStateException)
                assertTrue(delivered.isEmpty())
                assertEquals(0, failures.get())
                fixture.takeRequest()
            }
        }
    }

    /** Agent 调用只能使用传入的固定失效回调，不能返回 401 后向 Provider 重新绑定账号。 */
    @Test fun agentUnauthorizedUsesOnlyExplicitCapturedHandler() = runBlocking {
        SseTransportFixture().use { fixture ->
            val fixed = AtomicInteger()
            val provider = AtomicInteger()
            fixture.transport.authFailureHandlerProvider = { _, _ ->
                provider.incrementAndGet();
                { provider.incrementAndGet(); Unit }
            }
            fixture.route = { sse("data: unauthorized\n\n").setResponseCode(401) }
            val failure = runCatching {
                withTimeout(3_000) {
                    fixture.transport.streamAgentSse(fixture.url("/auth"), TOKEN, PAYLOAD) {
                        fixed.incrementAndGet()
                    }.toList()
                }
            }.exceptionOrNull()
            assertTrue(failure is IllegalStateException)
            assertEquals(1, fixed.get())
            assertEquals(0, provider.get())
        }
    }

    /** 原有 system/progress 入口继续兼容缺失或非 SSE MIME、GET/POST 和调用方额外请求头。 */
    @Test fun legacySystemAndProgressStreamsPreserveExistingRequestAndMimeContract() = runBlocking {
        SseTransportFixture().use { fixture ->
            for (post in listOf(false, true)) {
                fixture.route = {
                    MockResponse().setBody("event: progress\r\ndata: 整理🙂\r\n\r\ndata: [DONE]\r\n\r\n").apply {
                        if (post) setHeader("Content-Type", "application/octet-stream")
                    }
                }
                val frames = withTimeout(3_000) {
                    fixture.transport.streamSse(fixture.url(if (post) "/progress" else "/system"), TOKEN,
                        if (post) PAYLOAD else null, mapOf("X-Progress-Test" to "preserved")).toList()
                }
                assertEquals(listOf(SseEventFfi("progress", "整理🙂", null, false),
                    SseEventFfi("message", "[DONE]", null, true)), frames)
                val request = fixture.takeRequest()
                assertEquals(if (post) "POST" else "GET", request.method)
                assertEquals("preserved", request.getHeader("X-Progress-Test"))
                assertEquals(null, request.getHeader("X-MoviePilot-Agent-Interaction"))
                assertEquals(if (post) PAYLOAD else "", request.body.readUtf8())
            }
        }
    }

    /** 旧系统流的 401 仍通知发起时捕获的处理器，并在交付事件前结束。 */
    @Test fun legacyUnauthorizedRetainsCapturedAuthFailureHandler() = runBlocking {
        SseTransportFixture().use { fixture ->
            val failures = AtomicInteger()
            fixture.transport.authFailureHandlerProvider = { _, _ -> { failures.incrementAndGet(); Unit } }
            fixture.route = { MockResponse().setResponseCode(401).setBody("unauthorized") }
            val flow = fixture.transport.streamSse(fixture.url("/system-auth"), TOKEN)
            fixture.transport.authFailureHandlerProvider = { _, _ -> error("旧流不得捕获新处理器") }
            val delivered = mutableListOf<SseEventFfi>()
            val failure = runCatching { withTimeout(3_000) { flow.collect { delivered += it } } }.exceptionOrNull()
            assertTrue(failure is IllegalStateException)
            assertTrue(delivered.isEmpty())
            assertEquals(1, failures.get())
        }
    }

    /** 响应头尚未到达时取消单个 Agent Call，主流和 ACK 的后续帧必须继续到达。 */
    @Test fun cancellingBeforeHeadersClosesOnlyItsOwnCall() = runBlocking {
        assertAgentCancellationIsolation(beforeHeaders = true)
    }

    /** Rust 已交付首帧后取消阻塞正文读取，主流和 ACK 的后续帧必须继续到达。 */
    @Test fun cancellingDuringBodyReadClosesOnlyItsOwnCall() = runBlocking {
        assertAgentCancellationIsolation(beforeHeaders = false)
    }

    /** 在 Call.cancel 返回前等真实读取 Job 结束，取消的 socket 错误仍不能污染 Flow 或其它流。 */
    @Test fun cancelledBodyReadNeverPublishesSocketFailureWhileCallCancelIsReturning() = runBlocking {
        assertAgentCancellationIsolation(beforeHeaders = false, waitForCancelledRead = true)
    }

    /** 活动收集者遇到服务端截断正文时仍交付真实 IOException，不能因取消修复而静默结束。 */
    @Test fun activeBodyReadStillPublishesUnexpectedSocketFailure() = runBlocking {
        SseTransportFixture().use { fixture ->
            fixture.route = {
                sse("data: ${"partial".repeat(2_000)}\n\n")
                    .setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY)
            }
            val failure = runCatching {
                withTimeout(3_000) {
                    fixture.transport.streamAgentSse(fixture.url("/disconnect"), TOKEN, PAYLOAD) {}.toList()
                }
            }.exceptionOrNull()
            assertTrue("活动流的真实正文读取错误必须交付收集者：$failure", failure is IOException)
            val observed = fixture.awaitCall("/disconnect")
            assertFalse("读取失败时 Call 尚未被取消", requireNotNull(observed.cancelledAtFailure.get()))
        }
    }

    /** Multipart 显式失效处理器不经 Provider 重绑定，且文件与表单字段仍由真实 HTTP 发出。 */
    @Test fun multipartUnauthorizedUsesExplicitHandlerAndPreservesForm() = runBlocking {
        assertMultipartAuthCapture(explicitOverride = true)
    }

    /** 未显式覆盖时 Multipart 在发起阶段捕获旧处理器，延迟 401 不得通知后来切换的账号。 */
    @Test fun multipartUnauthorizedKeepsHandlerCapturedBeforeResponse() = runBlocking {
        assertMultipartAuthCapture(explicitOverride = false)
    }

    /** 附件上传等待响应头时取消，真实 Call 及时退出且不发送失效通知。 */
    @Test fun cancellingMultipartBeforeHeadersClosesCall() = runBlocking {
        assertMultipartCancellation(beforeHeaders = true)
    }

    /** 附件上传读取缓慢 401 回执时取消，真实 Call 及时退出且不发送失效通知。 */
    @Test fun cancellingMultipartDuringReceiptReadClosesCall() = runBlocking {
        assertMultipartCancellation(beforeHeaders = false)
    }

    /** 固定长度、chunked 和断连接定界的未知长度附件都完整保留二进制字节，并允许恰好达到上限。 */
    @Test fun boundedDownloadPreservesCompleteBinaryForAllHttpBodyFramings() = runBlocking {
        SseTransportFixture().use { fixture ->
            val expected = ByteArray(65_539) { ((it * 37 + 129) % 256).toByte() }
            for (framing in listOf("fixed", "chunked", "close")) {
                fixture.route = {
                    MockResponse().setHeader("Content-Type", "application/octet-stream").apply {
                        when (framing) {
                            "chunked" -> setChunkedBody(Buffer().write(expected), 4_093)
                            "close" -> setBody(Buffer().write(expected)).removeHeader("Content-Length")
                                .setSocketPolicy(SocketPolicy.DISCONNECT_AT_END)
                            else -> setBody(Buffer().write(expected))
                        }
                    }
                }
                val actual = withTimeout(3_000) {
                    fixture.transport.downloadBytesBounded(fixture.url("/download-$framing"), TOKEN, expected.size.toLong())
                }
                assertArrayEquals("$framing must preserve all binary bytes", expected, actual)
                val request = fixture.takeRequest()
                assertEquals("GET", request.method)
                assertEquals("Bearer $TOKEN", request.getHeader("Authorization"))
                assertEquals(0L, request.bodySize)
                val call = fixture.awaitCall("/download-$framing")
                awaitSignal(call.finished)
                val responseHeaders = requireNotNull(call.responseHeaders.get())
                assertEquals(if (framing == "fixed") expected.size.toString() else null, responseHeaders["Content-Length"])
                assertEquals(if (framing == "chunked") "chunked" else null, responseHeaders["Transfer-Encoding"])
            }
        }
    }

    /** 已声明长度与边读边发现的未知长度超限都必须拒绝，不能返回成功截断的部分附件。 */
    @Test fun boundedDownloadRejectsKnownAndUnknownLengthOverflow() = runBlocking {
        SseTransportFixture().use { fixture ->
            val content = ByteArray(32_769) { (it % 256).toByte() }
            for (chunked in listOf(false, true)) {
                val path = if (chunked) "/overflow-chunked" else "/overflow-fixed"
                fixture.route = {
                    if (chunked) MockResponse().setChunkedBody(Buffer().write(content), 127)
                    else MockResponse().setBody(Buffer().write(content))
                }
                val actual = withTimeout(3_000) {
                    fixture.transport.downloadBytesBounded(fixture.url(path), TOKEN, content.size.toLong() - 1L)
                }
                assertEquals(null, actual)
                fixture.takeRequest()
                awaitSignal(fixture.awaitCall(path).finished)
            }
            fixture.route = { MockResponse().setBody(Buffer().write(byteArrayOf(0, -1, 42))) }
            assertArrayEquals(byteArrayOf(0, -1, 42), withTimeout(3_000) {
                fixture.transport.downloadBytesBounded(fixture.url("/after-overflow"), TOKEN, 3)
            })
        }
    }

    /** 服务端在固定长度或 chunked 正文中途断连接，真实 OkHttp 必须抛短读异常而不是交付半份附件。 */
    @Test fun boundedDownloadRejectsShortReadsForFixedAndChunkedBodies() = runBlocking {
        SseTransportFixture().use { fixture ->
            val content = ByteArray(16_385) { (it % 251).toByte() }
            for (chunked in listOf(false, true)) {
                val path = if (chunked) "/short-chunked" else "/short-fixed"
                fixture.route = {
                    MockResponse().apply {
                        if (chunked) setChunkedBody(Buffer().write(content), 1_021)
                        else setBody(Buffer().write(content))
                    }.setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY)
                }
                val failure = runCatching {
                    withTimeout(3_000) {
                        fixture.transport.downloadBytesBounded(fixture.url(path), TOKEN, content.size.toLong())
                    }
                }.exceptionOrNull()
                assertTrue("$path must fail with a real network short read: $failure", failure is IOException)
                fixture.takeRequest()
                val call = fixture.awaitCall(path)
                awaitSignal(call.finished)
                assertNotNull("真实响应体必须报告网络读取失败", call.failure.get())
            }
        }
    }

    /** 下载 401 只通知显式捕获的旧会话失效回调，完全不从 Provider 重新绑定账号。 */
    @Test fun boundedDownloadUnauthorizedUsesExplicitCapturedHandler() = runBlocking {
        assertDownloadAuthCapture(explicitOverride = true)
    }

    /** 下载无显式覆盖时在发起阶段固定 Provider 回调，延迟 401 不通知后来切换的账号。 */
    @Test fun boundedDownloadUnauthorizedKeepsHandlerCapturedBeforeResponse() = runBlocking {
        assertDownloadAuthCapture(explicitOverride = false)
    }

    /** 下载等待响应头时取消，必须及时结束本次真实 Call。 */
    @Test fun cancellingBoundedDownloadBeforeHeadersClosesCall() = runBlocking {
        assertDownloadCancellation(beforeHeaders = true)
    }

    /** 下载已开始读取二进制正文后取消，必须及时结束本次真实 Call。 */
    @Test fun cancellingBoundedDownloadDuringBodyReadClosesCall() = runBlocking {
        assertDownloadCancellation(beforeHeaders = false)
    }

    /** 下载读取缓慢的 401 回执时取消，不得用不完整回执触发会话登出。 */
    @Test fun cancellingBoundedDownloadDuringUnauthorizedReceiptDoesNotLogout() = runBlocking {
        assertDownloadCancellation(beforeHeaders = false, unauthorized = true)
    }

    /** 公开下载忽略传入凭据且不接收外部 Cookie；私有下载仍保留资源与 CF Cookie。 */
    @Test fun publicBoundedDownloadNeverSendsOrStoresInstanceCredentials() = runBlocking {
        SseTransportFixture().use { fixture ->
            val cfLookups = AtomicInteger()
            val authCaptures = AtomicInteger()
            val authFailures = AtomicInteger()
            fixture.transport.cfAccessTokenProvider = {
                cfLookups.incrementAndGet(); "synthetic-cf-token"
            }
            fixture.transport.authFailureHandlerProvider = { _, _ ->
                authCaptures.incrementAndGet(); { authFailures.incrementAndGet(); Unit }
            }
            fixture.route = {
                MockResponse().setHeader("Set-Cookie", "resource_token=synthetic-private; Path=/; HttpOnly")
                    .setBody("seed")
            }
            fixture.transport.execute(fixture.url("/seed"), token = TOKEN)
            fixture.takeRequest()
            val expected = byteArrayOf(0, 1, -1)
            fixture.route = { request ->
                MockResponse().setBody(Buffer().write(expected)).apply {
                    if (request.path == "/public") {
                        setHeader("Set-Cookie", "resource_token=synthetic-external; Path=/; HttpOnly")
                    } else if (request.path == "/public-unauthorized") {
                        setResponseCode(401)
                    } else if (request.path == "/private") {
                        setHeader("Set-Cookie", "resource_token=synthetic-refreshed; Path=/; HttpOnly")
                    }
                }
            }
            cfLookups.set(0); authCaptures.set(0)
            for (path in listOf("/public", "/public-unauthorized")) {
                val actual = withTimeout(3_000) {
                    fixture.transport.downloadBytesBounded(fixture.url(path), TOKEN, expected.size.toLong(),
                        authFailureHandlerOverride = { authFailures.incrementAndGet(); Unit },
                        includeInstanceCredentials = false)
                }
                if (path == "/public") assertArrayEquals(expected, actual) else assertEquals(null, actual)
                val request = fixture.takeRequest()
                assertEquals(null, request.getHeader("Authorization"))
                assertEquals(null, request.getHeader("Cookie"))
                assertEquals(null, request.getHeader("cf-access-token"))
                assertEquals(null, request.getHeader("CF-Access-Client-Id"))
                assertEquals(null, request.getHeader("CF-Access-Client-Secret"))
            }
            assertEquals(0, cfLookups.get())
            assertEquals(0, authCaptures.get())
            assertEquals(0, authFailures.get())
            assertArrayEquals(expected, withTimeout(3_000) {
                fixture.transport.downloadBytesBounded(fixture.url("/private"), TOKEN, expected.size.toLong())
            })
            val privateRequest = fixture.takeRequest()
            assertEquals("Bearer $TOKEN", privateRequest.getHeader("Authorization"))
            assertEquals("synthetic-cf-token", privateRequest.getHeader("cf-access-token"))
            assertTrue(privateRequest.getHeader("Cookie").orEmpty().contains("resource_token=synthetic-private"))
            assertFalse(privateRequest.getHeader("Cookie").orEmpty().contains("CF_Authorization="))
            assertFalse(privateRequest.getHeader("Cookie").orEmpty().contains("synthetic-external"))
            assertArrayEquals(expected, withTimeout(3_000) {
                fixture.transport.downloadBytesBounded(fixture.url("/private-after-refresh"), TOKEN, expected.size.toLong())
            })
            val refreshedRequest = fixture.takeRequest()
            assertTrue(refreshedRequest.getHeader("Cookie").orEmpty().contains("resource_token=synthetic-refreshed"))
            assertEquals("synthetic-cf-token", refreshedRequest.getHeader("cf-access-token"))
            assertFalse(refreshedRequest.getHeader("Cookie").orEmpty().contains("CF_Authorization="))
        }
    }

    /** 私有和公开下载均拒绝自动跟随跨端口重定向，凭据不会发送给 Location 目标。 */
    @Test fun boundedDownloadDoesNotFollowCrossOriginRedirects() = runBlocking {
        SseTransportFixture().use { fixture ->
            MockWebServer().use { external ->
                external.start(InetAddress.getByName("127.0.0.1"), 0)
                val target = external.url("/redirect-target").toString()
                external.enqueue(MockResponse().setBody("must-not-follow"))
                fixture.route = {
                    MockResponse().setHeader("Set-Cookie", "resource_token=synthetic-private; Path=/; HttpOnly")
                        .setBody("seed")
                }
                fixture.transport.execute(fixture.url("/seed"), token = TOKEN)
                fixture.takeRequest()
                fixture.route = { MockResponse().setResponseCode(302).setHeader("Location", target).setBody("") }
                for (privateCredentials in listOf(true, false)) {
                    assertEquals(null, withTimeout(3_000) {
                        fixture.transport.downloadBytesBounded(fixture.url("/redirect-$privateCredentials"), TOKEN, 100,
                            includeInstanceCredentials = privateCredentials)
                    })
                    val request = fixture.takeRequest()
                    assertEquals(if (privateCredentials) "Bearer $TOKEN" else null, request.getHeader("Authorization"))
                    assertEquals(if (privateCredentials) "resource_token=synthetic-private" else null, request.getHeader("Cookie"))
                }
                assertEquals(null, external.takeRequest(150, TimeUnit.MILLISECONDS))
                assertEquals(0, external.requestCount)
            }
        }
    }

    /** 将下载 401 延迟到 Provider 切换之后，验证发起阶段固定的处理器及真实鉴权 GET。 */
    private suspend fun assertDownloadAuthCapture(explicitOverride: Boolean) = coroutineScope {
        SseTransportFixture().use { fixture ->
            val release = CountDownLatch(1)
            val old = AtomicInteger()
            val current = AtomicInteger()
            val fixed = AtomicInteger()
            val captures = AtomicInteger()
            fixture.transport.authFailureHandlerProvider = { _, _ ->
                captures.incrementAndGet();
                { old.incrementAndGet(); Unit }
            }
            fixture.route = {
                check(release.await(5, TimeUnit.SECONDS)) { "测试必须释放下载回执" }
                MockResponse().setResponseCode(401).setBody("{\"detail\":\"expired token\"}")
            }
            val pending = async(Dispatchers.Default) {
                fixture.transport.downloadBytesBounded(fixture.url("/download-auth"), TOKEN, 128,
                    authFailureHandlerOverride = if (explicitOverride) ({ fixed.incrementAndGet(); Unit }) else null)
            }
            try {
                val request = fixture.takeRequest()
                fixture.transport.authFailureHandlerProvider = { _, _ -> { current.incrementAndGet(); Unit } }
                release.countDown()
                assertEquals(null, withTimeout(3_000) { pending.await() })
                assertEquals(if (explicitOverride) 1 else 0, fixed.get())
                assertEquals(if (explicitOverride) 0 else 1, old.get())
                assertEquals(if (explicitOverride) 0 else 1, captures.get())
                assertEquals(0, current.get())
                assertEquals("GET", request.method)
                assertEquals("Bearer $TOKEN", request.getHeader("Authorization"))
            } finally {
                release.countDown()
                pending.cancelAndJoin()
            }
        }
    }

    /** 以实际正文读取事件定位取消阶段，并验证本次 socket 已退出且同传输的新下载继续可用。 */
    private suspend fun assertDownloadCancellation(beforeHeaders: Boolean, unauthorized: Boolean = false) = coroutineScope {
        SseTransportFixture().use { fixture ->
            val failures = AtomicInteger()
            fixture.route = {
                if (beforeHeaders) MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE)
                else MockResponse().setResponseCode(if (unauthorized) 401 else 200)
                    .setBody(if (unauthorized) "{\"detail\":\"expired token\",\"padding\":\"${"x".repeat(10_000)}\"}"
                        else "binary-body-".repeat(1_000))
                    .throttleBody(1, 1, TimeUnit.SECONDS)
            }
            val pending = async(Dispatchers.Default) {
                fixture.transport.downloadBytesBounded(fixture.url("/download-cancel"), TOKEN, 16_384,
                    authFailureHandlerOverride = { failures.incrementAndGet(); Unit })
            }
            try {
                fixture.takeRequest()
                val call = fixture.awaitCall("/download-cancel")
                if (beforeHeaders) assertEquals(1L, call.headersEnded.count) else awaitSignal(call.bodyStarted)
                withTimeout(1_500) { pending.cancelAndJoin() }
                assertCancelledSocket(call)
                assertEquals(0, failures.get())
                val expected = byteArrayOf(0, 1, 127, -128, -1)
                fixture.route = { MockResponse().setBody(Buffer().write(expected)) }
                assertArrayEquals(expected, withTimeout(3_000) {
                    fixture.transport.downloadBytesBounded(fixture.url("/download-healthy"), TOKEN, expected.size.toLong())
                })
            } finally {
                pending.cancelAndJoin()
            }
        }
    }

    /** 三条真实流并发存在；观察 socket 退出以及未取消两流的后续业务帧，避免只断言 Job 结束。 */
    private suspend fun assertAgentCancellationIsolation(beforeHeaders: Boolean, waitForCancelledRead: Boolean = false) = coroutineScope {
        SseTransportFixture().use { fixture ->
            fixture.waitForReadCompletionWhenCancelled = waitForCancelledRead
            fixture.route = { request ->
                when (request.path) {
                    "/main" -> slowSse("main-first", "main-second")
                    "/ack" -> slowSse("ack-first", "ack-second", "steering-ack")
                    "/cancel" -> if (beforeHeaders) MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE)
                        else slowSse("cancel-first", "cancel-second")
                    else -> MockResponse().setResponseCode(404)
                }
            }
            val mainFrames = Channel<NativeAgentSseFrame>(Channel.UNLIMITED)
            val ackFrames = Channel<NativeAgentSseFrame>(Channel.UNLIMITED)
            val cancelFrames = Channel<NativeAgentSseFrame>(Channel.UNLIMITED)
            val authFailures = AtomicInteger()
            val collectorContext = if (waitForCancelledRead) Dispatchers.Unconfined + SseReadJobContext() else Dispatchers.Default
            val jobs = listOf("/main" to mainFrames, "/ack" to ackFrames, "/cancel" to cancelFrames).map { (path, frames) ->
                launch(collectorContext) {
                    try {
                        fixture.transport.streamAgentSse(fixture.url(path), TOKEN, PAYLOAD) {
                            authFailures.incrementAndGet()
                        }.collect { frames.send(it) }
                    } catch (failure: IOException) {
                        throw AssertionError("真实 SSE $path 收集失败；${fixture.callStates()}", failure)
                    }
                }
            }
            try {
                assertEquals("main-first", withTimeout(3_000) { mainFrames.receive() }.event.data)
                assertEquals("ack-first", withTimeout(3_000) { ackFrames.receive() }.event.data)
                if (!beforeHeaders) assertEquals("cancel-first", withTimeout(3_000) { cancelFrames.receive() }.event.data)
                assertEquals(setOf("/main", "/ack", "/cancel"), (1..3).map { fixture.takeRequest().path }.toSet())
                val cancelled = fixture.awaitCall("/cancel")
                if (beforeHeaders) assertEquals(1L, cancelled.headersEnded.count)
                    else awaitSignal(cancelled.bodyStarted)
                withTimeout(1_500) { jobs[2].cancelAndJoin() }
                assertCancelledSocket(cancelled)
                assertFalse(fixture.awaitCall("/main").call.isCanceled())
                assertFalse(fixture.awaitCall("/ack").call.isCanceled())
                assertTrue(jobs[0].isActive)
                assertTrue(jobs[1].isActive)
                val nextMain = withTimeout(3_000) { mainFrames.receive() }
                val nextAck = withTimeout(3_000) { ackFrames.receive() }
                assertEquals("main-second", nextMain.event.data)
                assertEquals(null, nextMain.controlHeader)
                assertEquals("ack-second", nextAck.event.data)
                assertEquals("steering-ack", nextAck.controlHeader)
                assertEquals(0, authFailures.get())
            } finally {
                stop(jobs)
            }
        }
    }

    /** 将服务端 401 释放到账号切换后，检查固定处理器及真实 Multipart 请求正文。 */
    private suspend fun assertMultipartAuthCapture(explicitOverride: Boolean) = coroutineScope {
        SseTransportFixture().use { fixture ->
            val release = CountDownLatch(1)
            val old = AtomicInteger()
            val current = AtomicInteger()
            val fixed = AtomicInteger()
            val captures = AtomicInteger()
            fixture.transport.authFailureHandlerProvider = { _, _ ->
                captures.incrementAndGet();
                { old.incrementAndGet(); Unit }
            }
            fixture.route = {
                check(release.await(5, TimeUnit.SECONDS)) { "测试必须释放上传回执" }
                MockResponse().setResponseCode(401).setBody("{\"detail\":\"expired token\"}")
            }
            val pending = async(Dispatchers.Default) {
                fixture.transport.uploadMultipart(fixture.url("/upload-auth"), TOKEN, "file", "fixture.txt",
                    "text/plain", "附件中文🙂".toByteArray(Charsets.UTF_8), mapOf("session_id" to "synthetic-session"),
                    if (explicitOverride) ({ fixed.incrementAndGet(); Unit }) else null)
            }
            try {
                val request = fixture.takeRequest()
                fixture.transport.authFailureHandlerProvider = { _, _ -> { current.incrementAndGet(); Unit } }
                release.countDown()
                assertEquals(401, withTimeout(3_000) { pending.await() }.status)
                assertEquals(if (explicitOverride) 1 else 0, fixed.get())
                assertEquals(if (explicitOverride) 0 else 1, old.get())
                assertEquals(if (explicitOverride) 0 else 1, captures.get())
                assertEquals(0, current.get())
                assertEquals("POST", request.method)
                assertEquals("Bearer $TOKEN", request.getHeader("Authorization"))
                assertTrue(request.getHeader("Content-Type").orEmpty().startsWith("multipart/form-data; boundary="))
                val wire = request.body.readUtf8()
                assertTrue(wire.contains("name=\"session_id\""))
                assertTrue(wire.contains("synthetic-session"))
                assertTrue(wire.contains("name=\"file\"; filename=\"fixture.txt\""))
                assertTrue(wire.contains("附件中文🙂"))
            } finally {
                release.countDown()
                pending.cancelAndJoin()
            }
        }
    }

    /** 由真实响应体开始读取事件定位取消阶段，取消后的半份 401 回执不得触发登出。 */
    private suspend fun assertMultipartCancellation(beforeHeaders: Boolean) = coroutineScope {
        SseTransportFixture().use { fixture ->
            val failures = AtomicInteger()
            fixture.route = {
                if (beforeHeaders) MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE)
                else MockResponse().setResponseCode(401)
                    .setBody("{\"detail\":\"expired token\",\"padding\":\"${"x".repeat(10_000)}\"}")
                    .throttleBody(1, 1, TimeUnit.SECONDS)
            }
            val pending = async(Dispatchers.Default) {
                fixture.transport.uploadMultipart(fixture.url("/upload-cancel"), TOKEN, "file", "fixture.txt",
                    "text/plain", "synthetic attachment".toByteArray(Charsets.UTF_8),
                    authFailureHandlerOverride = { failures.incrementAndGet(); Unit })
            }
            try {
                fixture.takeRequest()
                val call = fixture.awaitCall("/upload-cancel")
                if (beforeHeaders) assertEquals(1L, call.headersEnded.count) else awaitSignal(call.bodyStarted)
                withTimeout(1_500) { pending.cancelAndJoin() }
                assertCancelledSocket(call)
                assertEquals(0, failures.get())
                fixture.route = { MockResponse().setBody("{\"ok\":true}") }
                val healthy = withTimeout(3_000) {
                    fixture.transport.execute(fixture.url("/healthy"), token = TOKEN, cancellable = true)
                }
                assertEquals(200, healthy.status)
                assertEquals("{\"ok\":true}", healthy.body)
            } finally {
                pending.cancelAndJoin()
            }
        }
    }

    /** 取消确认必须等到 OkHttp 实际终止 socket 读写，而不是仅看到协程进入取消状态。 */
    private suspend fun assertCancelledSocket(observed: ObservedSseCall) {
        awaitSignal(observed.finished, timeoutMs = 1_500)
        assertTrue(observed.call.isCanceled())
        assertNotNull("取消后必须结束真实网络读取", observed.failure.get())
    }

    /** 轮询可观测网络事件，保持有界等待且不阻塞执行生产流的线程。 */
    private suspend fun awaitSignal(signal: CountDownLatch, timeoutMs: Long = 3_000) {
        withTimeout(timeoutMs) { while (signal.count > 0L) delay(5) }
    }

    /** 所有测试退出路径都取消收集者，让生产 awaitClose 自行释放独立 Call。 */
    private suspend fun stop(jobs: List<Job>) {
        jobs.forEach { it.cancel() }
        withTimeout(3_000) { jobs.forEach { it.join() } }
    }

    /** 生产端应接受的标准 SSE 响应。 */
    private fun sse(body: String): MockResponse =
        MockResponse().setHeader("Content-Type", "text/event-stream; charset=utf-8").setBody(body)

    /** 第一帧立即发送，第二帧随后发送，长注释让响应继续保持读取以检查并行取消隔离。 */
    private fun slowSse(first: String, second: String, control: String? = null): MockResponse {
        val firstFrame = "data: $first\n\n"
        return sse(firstFrame + "data: $second\n\n:" + "padding".repeat(2_000))
            .throttleBody(firstFrame.toByteArray(Charsets.UTF_8).size.toLong(), 1, TimeUnit.SECONDS)
            .apply { if (control != null) setHeader("X-MoviePilot-Agent-Control", control) }
    }

    /** 夹具只使用合成身份和正文，不接触用户实例、账号或存储。 */
    companion object {
        private const val TOKEN = "synthetic-transport-token"
        private const val PAYLOAD = "{\"session_id\":\"synthetic-session\",\"message\":\"测试🙂\"}"
    }
}

/** 单个真实 OkHttp Call 的生命周期；正文开始与终止事件用于定位取消边界。 */
private class ObservedSseCall(val call: Call) {
    val headersEnded = CountDownLatch(1)
    val responseHeaders = AtomicReference<Headers?>()
    val bodyStarted = CountDownLatch(1)
    val finished = CountDownLatch(1)
    val failure = AtomicReference<IOException?>()
    val cancelledAtFailure = AtomicReference<Boolean?>()
    val readCompleted = CountDownLatch(1)
}

/** 把继承上下文的真实读取 Job 暴露给同步 OkHttp 监听器，取消时序不依赖固定 sleep 或线程栈。 */
private class SseReadJobContext : ThreadContextElement<Job?>, AbstractCoroutineContextElement(Key) {
    /** 安装正在执行回调的协程 Job，并返回原值供线程复用时恢复。 */
    override fun updateThreadContext(context: CoroutineContext): Job? = current.get().also { current.set(context[Job]) }

    /** 每次协程离开线程时恢复原上下文，防止其它 Call 误用读取 Job。 */
    override fun restoreThreadContext(context: CoroutineContext, oldState: Job?) { current.set(oldState) }

    /** 上下文键与线程局部值仅用于本案例实际网络读取生命周期的观察。 */
    companion object Key : CoroutineContext.Key<SseReadJobContext> {
        private val current = ThreadLocal<Job?>()

        /** 同步网络监听器只读取当前真实协程，不新建或替换网络任务。 */
        fun currentJob(): Job? = current.get()
    }
}

/** 本机 MockWebServer 与生产传输夹具；监听器仅观察真实网络，不替换请求、响应或 Rust 解析器。 */
private class SseTransportFixture : AutoCloseable {
    val transport = NativeHttpTransport()
    private val calls = ConcurrentHashMap<String, ObservedSseCall>()
    private val handlerFailures = CopyOnWriteArrayList<Throwable>()
    private val server = MockWebServer()
    private val client: OkHttpClient
    var waitForReadCompletionWhenCancelled = false
    @Volatile var route: (RecordedRequest) -> MockResponse = { MockResponse().setResponseCode(404) }

    init {
        // 生产入口没有测试客户端注入点；只附加 EventListener，保留原客户端全部网络和安全配置。
        val field = NativeHttpTransport::class.java.getDeclaredField("defaultClient").apply { isAccessible = true }
        val original = field.get(transport) as OkHttpClient
        client = original.newBuilder().eventListener(object : EventListener() {
            /** 在真实 Call 启动时记录实例，后续事件全部关联同一次请求。 */
            override fun callStart(call: Call) {
                calls[call.request().url.encodedPath] = ObservedSseCall(call)
            }

            /** 真实响应头读取完毕后开放正文阶段观察。 */
            override fun responseHeadersEnd(call: Call, response: Response) {
                calls.getValue(call.request().url.encodedPath).apply {
                    responseHeaders.set(response.headers)
                    headersEnded.countDown()
                }
            }

            /** 只在生产代码确实开始读取真实响应体时记录正文阶段。 */
            override fun responseBodyStart(call: Call) {
                calls.getValue(call.request().url.encodedPath).apply {
                    if (waitForReadCompletionWhenCancelled && call.request().url.encodedPath == "/cancel") {
                        requireNotNull(SseReadJobContext.currentJob()).invokeOnCompletion { readCompleted.countDown() }
                    }
                    bodyStarted.countDown()
                }
            }

            /** 在关闭真实 socket 后阻住 cancel 返回，确保已取消的读取 Job 先走完异常路径。 */
            override fun canceled(call: Call) {
                val observed = calls.getValue(call.request().url.encodedPath)
                if (waitForReadCompletionWhenCancelled && call.request().url.encodedPath == "/cancel" && observed.bodyStarted.count == 0L) {
                    check(observed.readCompleted.await(1, TimeUnit.SECONDS)) { "取消的真实读取 Job 未退出" }
                }
            }

            /** 正常读完响应体时记录真实 Call 终止。 */
            override fun callEnd(call: Call) {
                calls.getValue(call.request().url.encodedPath).finished.countDown()
            }

            /** 网络读取因取消退出后记录实际 IOException，而不是把 Job 取消当作 socket 关闭。 */
            override fun callFailed(call: Call, ioe: IOException) {
                calls.getValue(call.request().url.encodedPath).apply {
                    cancelledAtFailure.set(call.isCanceled())
                    failure.set(ioe)
                    finished.countDown()
                }
            }
        }).build()
        field.set(transport, client)
        server.dispatcher = object : Dispatcher() {
            /** 将合成回执交给真实 HTTP 服务发送，并保留服务端断言错误。 */
            override fun dispatch(request: RecordedRequest): MockResponse = try {
                route(request)
            } catch (failure: Throwable) {
                handlerFailures += failure
                MockResponse().setResponseCode(500).setBody("synthetic-fixture-failure")
            }
        }
        server.start(InetAddress.getByName("127.0.0.1"), 0)
    }

    /** 始终构造回环随机端口地址，避免调用真实 MoviePilot 实例。 */
    fun url(path: String): String = server.url(path).toString()

    /** 确认真实 HTTP 请求已发出，不以直接调用服务端处理函数替代网络。 */
    fun takeRequest(): RecordedRequest =
        requireNotNull(server.takeRequest(3, TimeUnit.SECONDS)) { "未收到真实 HTTP 请求" }

    /** 等待指定生产 Call 真正启动，不依赖线程调度或固定 sleep 猜测生命周期。 */
    suspend fun awaitCall(path: String): ObservedSseCall = withTimeout(3_000) {
        while (calls[path] == null) delay(5)
        calls.getValue(path)
    }

    /** 只报告合成请求路径及真实 Call 状态，给并发取消失败保留来源。 */
    fun callStates(): String = calls.entries.sortedBy { it.key }.joinToString { (path, observed) ->
        "$path: canceled=${observed.call.isCanceled()}, finished=${observed.finished.count == 0L}, failure=${observed.failure.get()?.javaClass?.simpleName}"
    }

    /** 清理本案例独占的连接和监听端口，不碰其它生产传输或用户进程。 */
    override fun close() {
        client.dispatcher.cancelAll()
        client.connectionPool.evictAll()
        server.shutdown()
        client.dispatcher.executorService.shutdownNow()
        if (handlerFailures.isNotEmpty()) throw AssertionError("真实 HTTP 夹具执行失败", handlerFailures.first())
    }
}
