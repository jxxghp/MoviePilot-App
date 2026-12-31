package com.moviepilot.rustbridge

import java.net.InetAddress
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.Cookie
import okhttp3.Headers
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 通过真实 HTTP 头部、正文尾部和图片入口验证 Cookie 资格随原认证代次退役。 */
class NativeCookieLifecycleTest {
    /** 复现授权后首次探测和密码登录：网关只接受独立 OAuth 头，候选登录不继承旧账号 Cookie。 */
    @Test fun managedOAuthSetupAndLoginUseHeaderWithoutForgingAccessCookie() = runBlocking {
        NativeCookieLifecycleFixture().use { fixture ->
            fixture.seed("synthetic-old-account")
            val cfToken = "oauth:synthetic-access-token"
            fixture.transport.cfAccessTokenProvider = { cfToken }
            fixture.server.dispatcher = object : Dispatcher() {
                /** 用真实 HTTP 检查网关收到的凭据，拒绝把不透明令牌当作 JWT Cookie 的旧行为。 */
                override fun dispatch(request: RecordedRequest): MockResponse {
                    if (request.getHeader("cf-access-token") != cfToken ||
                        request.getHeader("Cookie").orEmpty().contains("CF_Authorization=")) {
                        return MockResponse().setResponseCode(401).setBody("Cloudflare Access")
                    }
                    return MockResponse().setBody("{}").setHeader("Set-Cookie", "resource_token=synthetic-login; Path=/; HttpOnly")
                }
            }
            val candidate = fixture.transport.beginLoginCookieRequest(fixture.base)
            assertEquals(200, withTimeout(5_000) {
                fixture.transport.execute(fixture.url("api/v1/system/setup-status"), cookieRequest = candidate)
            }.status)
            val setup = fixture.takeRequest()
            assertEquals(cfToken, setup.getHeader("cf-access-token"))
            assertEquals(null, setup.getHeader("Authorization"))
            assertEquals(null, setup.getHeader("Cookie"))
            assertEquals(200, withTimeout(5_000) {
                fixture.transport.execute(fixture.url("api/v1/login/access-token"), method = "POST",
                    body = "username=synthetic&password=synthetic", contentType = "application/x-www-form-urlencoded",
                    cookieRequest = candidate)
            }.status)
            val login = fixture.takeRequest()
            assertEquals(cfToken, login.getHeader("cf-access-token"))
            assertEquals(null, login.getHeader("Authorization"))
            assertEquals("resource_token=synthetic-login", login.getHeader("Cookie"))
            assertEquals(listOf("resource_token=synthetic-login"),
                fixture.transport.exportSetCookieEntries(fixture.base, candidate).map { it.substringBefore(';') })
        }
    }

    /** 真正由服务器签发的 Access JWT Cookie 保持原样，OAuth 令牌不覆盖其值或导出属性。 */
    @Test fun serverIssuedAccessCookieCoexistsWithManagedOAuthHeader() = runBlocking {
        NativeCookieLifecycleFixture().use { fixture ->
            val cfToken = "oauth:synthetic-access-token"
            fixture.transport.cfAccessTokenProvider = { cfToken }
            fixture.server.enqueue(MockResponse().setBody("seed")
                .addHeader("Set-Cookie", "CF_Authorization=synthetic-server-jwt; Path=/; HttpOnly"))
            fixture.transport.execute(fixture.url("seed"), token = LIFECYCLE_TOKEN)
            fixture.takeRequest()
            fixture.server.enqueue(MockResponse().setBody("ok"))
            assertEquals(200, fixture.transport.execute(fixture.url("probe"), token = LIFECYCLE_TOKEN).status)
            val request = fixture.takeRequest()
            assertEquals("Bearer $LIFECYCLE_TOKEN", request.getHeader("Authorization"))
            assertEquals(cfToken, request.getHeader("cf-access-token"))
            assertEquals("CF_Authorization=synthetic-server-jwt", request.getHeader("Cookie"))
            assertEquals("CF_Authorization=synthetic-server-jwt", fixture.transport.exportCookieHeader(fixture.base))
            val cookie = fixture.transport.exportSetCookieEntries(fixture.base).single()
            assertTrue(cookie.startsWith("CF_Authorization=synthetic-server-jwt;"))
            assertTrue(cookie.contains("httponly", ignoreCase = true))
        }
    }

    /** 图片入口缺失当前实例时，不得凭 URL 或残留 Token 认领活动会话，也不接收响应 Cookie。 */
    @Test fun imageWithoutInstanceCannotSendCredentialsOrRenewCurrentCookie() = runBlocking {
        NativeCookieLifecycleFixture().use { fixture ->
            fixture.seed("synthetic-current")
            fixture.server.enqueue(MockResponse().setBody("public image")
                .setHeader("Set-Cookie", "resource_token=synthetic-image; Path=/; HttpOnly"))
            val request = Request.Builder().url(fixture.url("image.jpg"))
                .header("Authorization", "Bearer $LIFECYCLE_TOKEN")
                .header("Cookie", "resource_token=synthetic-explicit")
                .header("cf-access-token", "synthetic-explicit-cf")
                .header("CF-Access-Client-Id", "synthetic-client")
                .header("CF-Access-Client-Secret", "synthetic-secret").build()
            fixture.imageClientWithoutInstance().newCall(request).execute().use { response ->
                assertEquals(200, response.code)
                assertEquals("public image", response.body?.string())
            }
            fixture.assertPublicHeaders(fixture.takeRequest())
            fixture.assertCurrentResource("synthetic-current")
        }
    }

    /** CF Provider 等待期间重登，默认入口也必须保留调用时的旧资格，不能等 Provider 返回再认领新代次。 */
    @Test fun defaultRequestPinsSessionBeforeCloudflareProviderReturns() = runBlocking {
        coroutineScope {
            NativeCookieLifecycleFixture().use { fixture ->
                fixture.seed("synthetic-original")
                val entered = CountDownLatch(1)
                val release = CountDownLatch(1)
                val provider = fixture.transport.cfAccessTokenProvider
                val url = fixture.url("provider-wait")
                fixture.transport.cfAccessTokenProvider = { requestUrl ->
                    if (requestUrl == url) {
                        entered.countDown()
                        check(release.await(5, TimeUnit.SECONDS))
                        "synthetic-original-cf"
                    } else provider?.invoke(requestUrl)
                }
                val pending = async(Dispatchers.IO) { fixture.transport.execute(url, token = LIFECYCLE_TOKEN) }
                try {
                    assertTrue(entered.await(5, TimeUnit.SECONDS))
                    fixture.replaceSameTokenSession()
                    fixture.seed("synthetic-current")
                    fixture.server.enqueue(MockResponse().setBody("old receipt")
                        .setHeader("Set-Cookie", "resource_token=synthetic-late-provider; Path=/; HttpOnly"))
                    release.countDown()
                    assertEquals(200, withTimeout(5_000) { pending.await() }.status)
                    fixture.assertPublicHeaders(fixture.takeRequest())
                    fixture.assertCurrentResource("synthetic-current")
                } finally { release.countDown(); pending.cancel() }
            }
        }
    }

    /** 同名但不同路径的 Cookie 均需保留，原生播放导出与真实 REST 都应优先发送更具体的 API 路径。 */
    @Test fun playbackAndRestKeepSpecificPathCookieBeforeRootWithCloudflare() = runBlocking {
        NativeCookieLifecycleFixture(instancePath = "/a").use { fixture ->
            fixture.server.enqueue(MockResponse().setBody("seeded")
                .addHeader("Set-Cookie", "resource_token=synthetic-root; Path=/; HttpOnly")
                .addHeader("Set-Cookie", "resource_token=synthetic-api; Path=/a/api/; HttpOnly"))
            fixture.transport.execute(fixture.url("api/seed"), token = LIFECYCLE_TOKEN)
            fixture.takeRequest()
            val expected = "resource_token=synthetic-api; resource_token=synthetic-root"
            val url = fixture.url("api/probe")
            assertEquals(expected, fixture.transport.exportCookieHeader(url))
            fixture.server.enqueue(MockResponse().setBody("probe"))
            assertEquals(200, fixture.transport.execute(url, token = LIFECYCLE_TOKEN).status)
            assertEquals(expected, fixture.takeRequest().getHeader("Cookie"))
            val entries = fixture.transport.exportSetCookieEntries(fixture.base)
            assertEquals(setOf("/", "/a/api/"), entries.filter { it.startsWith("resource_token=") }
                .map { requireNotNull(Cookie.parse(fixture.base.toHttpUrl(), it)).path }.toSet())
        }
    }

    /** 旧 Cookie 快照被剥离后收到 401，也不能借同 Token 重捕获的新失效处理器注销新登录。 */
    @Test fun revokedExplicitRequestCannotExpireNewLoginOnUnauthorizedResponse() = runBlocking {
        NativeCookieLifecycleFixture().use { fixture ->
            fixture.seed("synthetic-original")
            val url = fixture.url("stale-unauthorized")
            val old = fixture.transport.captureCookieRequest(url, LIFECYCLE_TOKEN)
            fixture.replaceSameTokenSession()
            fixture.seed("synthetic-current")
            val expirations = AtomicInteger()
            fixture.transport.authFailureHandlerProvider = { _, _ -> { expirations.incrementAndGet(); Unit } }
            fixture.server.enqueue(MockResponse().setResponseCode(401).setBody("Unauthorized"))
            assertEquals(401, fixture.transport.execute(url, token = LIFECYCLE_TOKEN, cookieRequest = old).status)
            fixture.assertPublicHeaders(fixture.takeRequest())
            assertEquals("旧请求的 401 不得失效新会话", 0, expirations.get())
            fixture.assertCurrentResource("synthetic-current")
        }
    }

    /** 根地址无末尾斜线仍可导出实例及 API 子路径 Cookie，并保留安全属性和有效期。 */
    @Test fun managedExportKeepsIntersectingPathsAndCookieAttributesOnly() = runBlocking {
        NativeCookieLifecycleFixture(instancePath = "/a").use { fixture ->
            val pathByName = mapOf("root_token" to "/", "instance_token" to "/a/", "api_token" to "/a/api/")
            val response = MockResponse().setBody("seeded")
            for ((name, path) in pathByName) {
                response.addHeader("Set-Cookie", "$name=synthetic-$name; Path=$path; HttpOnly; Max-Age=3600")
            }
            response.addHeader("Set-Cookie", "sibling_token=synthetic-sibling; Path=/b/; HttpOnly; Max-Age=3600")
            response.addHeader("Set-Cookie", "secure_token=synthetic-secure; Path=/a/; Secure; HttpOnly; Max-Age=3600")
            fixture.server.enqueue(response)
            assertEquals(200, withTimeout(5_000) {
                fixture.transport.execute(fixture.url("api/seed"), token = LIFECYCLE_TOKEN)
            }.status)
            fixture.assertPrivateHeaders(fixture.takeRequest(), resource = null)

            val snapshot = fixture.transport.captureCookieRequest(fixture.base, LIFECYCLE_TOKEN)
            val entries = fixture.transport.exportSetCookieEntries(fixture.base, snapshot)
            val byName = entries.associateBy { it.substringBefore('=') }
            assertEquals(pathByName.keys, byName.keys)
            for ((name, path) in pathByName) {
                val entry = byName.getValue(name)
                val exported = requireNotNull(Cookie.parse(fixture.base.toHttpUrl(), entry))
                assertEquals("synthetic-$name", exported.value)
                assertEquals(path, exported.path)
                assertTrue(exported.httpOnly)
                assertTrue(exported.persistent)
                assertTrue("导出必须保留有效期", entry.contains("expires=", ignoreCase = true))
                assertTrue(exported.expiresAt > System.currentTimeMillis() + TimeUnit.MINUTES.toMillis(30))
            }
            assertFalse(entries.any { it.startsWith("sibling_token=") || it.startsWith("secure_token=") })
            assertTrue(fixture.transport.exportSetCookieEntries("http://127.0.0.1:${fixture.server.port}/b", snapshot).isEmpty())

            fixture.server.enqueue(MockResponse().setBody("probe"))
            assertEquals(200, withTimeout(5_000) {
                fixture.transport.execute(fixture.url("api/probe"), token = LIFECYCLE_TOKEN)
            }.status)
            val actual = fixture.takeRequest()
            assertEquals("Bearer $LIFECYCLE_TOKEN", actual.getHeader("Authorization"))
            val expectedPairs = pathByName.keys.map { "$it=synthetic-$it" }
            assertEquals(expectedPairs.sorted(), actual.headers.values("Cookie").flatMap { it.split(';') }.map(String::trim).sorted())

            fixture.transport.replaceCookieSession(null, null)
            assertFalse(snapshot.permits(fixture.base))
            assertTrue(fixture.transport.exportSetCookieEntries(fixture.base).isEmpty())
            assertTrue(fixture.transport.exportSetCookieEntries(fixture.base, snapshot).isEmpty())
            assertEquals("", fixture.transport.exportCookieHeader(fixture.url("api/probe")))
            assertEquals("", fixture.transport.exportCookieHeader(fixture.url("api/probe"), snapshot))
        }
    }

    /** 相同 Token 重新激活也不得让旧快照借用新 Cookie、CF 或 Bearer，旧回执不能续签。 */
    @Test fun revokedExplicitRequestCannotSendCredentialsOrRenewCurrentSession() = runBlocking {
        NativeCookieLifecycleFixture().use { fixture ->
            fixture.assertPrivateHeaders(fixture.seed("synthetic-original"), resource = null)
            val url = fixture.url("stale-request")
            val original = fixture.transport.captureCookieRequest(url, LIFECYCLE_TOKEN)
            assertTrue(original.permits(url))
            fixture.replaceSameTokenSession()
            fixture.assertPrivateHeaders(fixture.seed("synthetic-current"), resource = null)

            fixture.server.enqueue(MockResponse()
                .setHeader("Set-Cookie", "resource_token=synthetic-stale; Path=/; HttpOnly")
                .setBody("stale receipt"))
            val response = withTimeout(5_000) {
                fixture.transport.execute(
                    url = url,
                    token = LIFECYCLE_TOKEN,
                    extraHeaders = mapOf(
                        "Cookie" to "resource_token=synthetic-explicit-old; CF_Authorization=synthetic-explicit-cf",
                        "cf-access-token" to "synthetic-explicit-cf",
                        "CF-Access-Client-Id" to "synthetic-client",
                        "CF-Access-Client-Secret" to "synthetic-secret",
                        "X-Synthetic-Lifecycle" to "preserved",
                    ),
                    cookieRequest = original,
                )
            }
            assertEquals(200, response.status)
            assertEquals("stale receipt", response.body)
            val sent = fixture.takeRequest()
            fixture.assertPublicHeaders(sent)
            assertEquals("preserved", sent.getHeader("X-Synthetic-Lifecycle"))
            assertFalse(original.permits(url))
            assertEquals("", fixture.transport.exportCookieHeader(url, original))
            assertTrue(fixture.transport.exportSetCookieEntries(fixture.base, original).isEmpty())
            fixture.assertCurrentResource("synthetic-current")
        }
    }

    /** 同代完整读取分块正文后必须真实消费 trailer Cookie，避免迟到测试因从未处理尾部而误绿。 */
    @Test fun currentChunkedTrailerRenewsResourceCookieAfterBodyEof() = runBlocking {
        NativeCookieLifecycleFixture().use { fixture ->
            fixture.assertPrivateHeaders(fixture.seed("synthetic-original"), resource = null)
            fixture.server.enqueue(chunkedCookieResponse("same-scope body", "synthetic-current-trailer"))
            val response = withTimeout(5_000) {
                fixture.transport.execute(fixture.url("chunked"), token = LIFECYCLE_TOKEN)
            }
            assertEquals("same-scope body", response.body)
            fixture.assertPrivateHeaders(fixture.takeRequest(), "synthetic-original")
            fixture.assertCurrentResource("synthetic-current-trailer")
        }
    }

    /** 图片头部先到而正文尚未读取时重登，之后真实 EOF 的 trailer 只能归属已撤销的旧会话。 */
    @Test fun oldImageTrailerReadAfterReloginCannotOverwriteCurrentCookie() = runBlocking {
        NativeCookieLifecycleFixture().use { fixture ->
            fixture.assertPrivateHeaders(fixture.seed("synthetic-original"), resource = null)
            val imageUrl = fixture.url("api/v1/system/img/1?imgurl=synthetic-trailer")
            val original = fixture.transport.captureCookieRequest(imageUrl, LIFECYCLE_TOKEN)
            fixture.server.enqueue(chunkedCookieResponse("delayed body eof", "synthetic-old-trailer")
                .setHeader("Set-Cookie", "resource_token=synthetic-old-header; Path=/; HttpOnly"))
            val client = fixture.imageClient()
            client.newCall(Request.Builder().url(imageUrl).build()).execute().use { response ->
                assertEquals(200, response.code)
                assertEquals(-1L, response.body!!.contentLength())
                fixture.assertPrivateHeaders(fixture.takeRequest(), "synthetic-original")
                fixture.assertExportedResource("synthetic-old-header")

                // execute 已交付响应头；此处不读正文，先用生产 API 退役旧代次并建立新 Cookie。
                fixture.replaceSameTokenSession()
                fixture.assertPrivateHeaders(fixture.seed("synthetic-current"), resource = null)
                assertEquals("delayed body eof", response.body!!.string())
                assertEquals("resource_token=synthetic-old-trailer; Path=/; HttpOnly", response.trailers()["Set-Cookie"])
            }
            assertFalse(original.permits(imageUrl))
            assertTrue(fixture.transport.exportSetCookieEntries(fixture.base, original).isEmpty())
            fixture.assertCurrentResource("synthetic-current")
        }
    }

    /** 同主机不同端口的公开图片即使返回根路径头部和尾部 Cookie，也不能污染实例缓存或导出。 */
    @Test fun externalImageCookiesCannotPolluteSameHostDifferentPortInstance() = runBlocking {
        NativeCookieLifecycleFixture().use { fixture ->
            MockWebServer().use { external ->
                external.start(InetAddress.getByName("127.0.0.1"), 0)
                assertTrue(external.port != fixture.server.port)
                fixture.assertPrivateHeaders(fixture.seed("synthetic-private"), resource = null)
                external.enqueue(chunkedCookieResponse("public image", "synthetic-external-trailer")
                    .setHeader("Set-Cookie", "resource_token=synthetic-external-header; Path=/; HttpOnly"))
                val request = Request.Builder().url("http://127.0.0.1:${external.port}/public-image")
                    .header("Authorization", "Bearer $LIFECYCLE_TOKEN")
                    .header("Cookie", "resource_token=synthetic-explicit-private; CF_Authorization=synthetic-explicit-cf")
                    .header("cf-access-token", "synthetic-explicit-cf")
                    .header("CF-Access-Client-Id", "synthetic-client")
                    .header("CF-Access-Client-Secret", "synthetic-secret")
                    .build()
                fixture.imageClient().newCall(request).execute().use { response ->
                    assertEquals(200, response.code)
                    assertEquals("public image", response.body!!.string())
                    assertEquals("resource_token=synthetic-external-trailer; Path=/; HttpOnly", response.trailers()["Set-Cookie"])
                }
                val externalRequest = requireNotNull(external.takeRequest(5, TimeUnit.SECONDS))
                fixture.assertPublicHeaders(externalRequest)
                fixture.assertCurrentResource("synthetic-private")
            }
        }
    }

    /** 旧图片请求在响应头到达前重登，迟到 Set-Cookie 不得写入新登录的 Cookie 或原生导出。 */
    @Test fun oldImageResponseHeadersCannotRenewSameTokenNewLogin() = runBlocking {
        coroutineScope {
            NativeCookieLifecycleFixture().use { fixture ->
                fixture.assertPrivateHeaders(fixture.seed("synthetic-original"), resource = null)
                val entered = CountDownLatch(1)
                val release = CountDownLatch(1)
                fixture.server.dispatcher = object : Dispatcher() {
                    /** 只有旧图片延迟头部，其他连接可以建立新 Cookie 并执行当前实例探测。 */
                    override fun dispatch(request: RecordedRequest): MockResponse = when {
                        request.path!!.startsWith("/instance/late-image") -> {
                            entered.countDown()
                            check(release.await(10, TimeUnit.SECONDS))
                            MockResponse().setHeader("Content-Type", "image/png")
                                .setHeader("Set-Cookie", "resource_token=synthetic-old-image; Path=/; HttpOnly")
                                .setBody("late image bytes")
                        }
                        request.path!!.startsWith("/instance/seed-current") -> MockResponse()
                            .setHeader("Set-Cookie", "resource_token=synthetic-current; Path=/; HttpOnly")
                            .setBody("seeded")
                        else -> MockResponse().setBody("probe")
                    }
                }
                val imageUrl = fixture.url("late-image")
                val original = fixture.transport.captureCookieRequest(imageUrl, LIFECYCLE_TOKEN)
                val client = fixture.imageClient()
                val pending = async(Dispatchers.IO) {
                    client.newCall(Request.Builder().url(imageUrl).build()).execute().use { it.body!!.string() }
                }
                try {
                    assertTrue(entered.await(5, TimeUnit.SECONDS))
                    fixture.assertPrivateHeaders(fixture.takeRequest(), "synthetic-original")
                    fixture.replaceSameTokenSession()
                    assertEquals(200, withTimeout(5_000) {
                        fixture.transport.execute(fixture.url("seed-current"), token = LIFECYCLE_TOKEN)
                    }.status)
                    fixture.assertPrivateHeaders(fixture.takeRequest(), resource = null)
                    fixture.assertExportedResource("synthetic-current")
                    release.countDown()
                    assertEquals("late image bytes", withTimeout(5_000) { pending.await() })
                    assertFalse(original.permits(imageUrl))
                    assertEquals("", fixture.transport.exportCookieHeader(imageUrl, original))
                    fixture.assertCurrentResource("synthetic-current", enqueueResponse = false)
                } finally {
                    release.countDown()
                    pending.cancel()
                }
            }
        }
    }

    /** 分块尾部由 MockWebServer 真实发送，不用直接调用客户端 Cookie 保存方法代替协议证据。 */
    private fun chunkedCookieResponse(body: String, cookie: String): MockResponse = MockResponse()
        .setHeader("Content-Type", "image/png")
        .setHeader("Trailer", "Set-Cookie")
        .setChunkedBody(body, 3)
        .setTrailers(Headers.Builder().add("Set-Cookie", "resource_token=$cookie; Path=/; HttpOnly").build())
}

/** 合成凭据仅在随机回环端口使用；不替换网络实现、Cookie 状态或生产请求快照。 */
private class NativeCookieLifecycleFixture(private val instancePath: String = "/instance") : AutoCloseable {
    val server = MockWebServer().apply { start(InetAddress.getByName("127.0.0.1"), 0) }
    val base: String get() = "http://127.0.0.1:${server.port}$instancePath"
    private val imageClients = mutableListOf<OkHttpClient>()
    @Volatile
    private var cloudflare = "synthetic-original-cf"
    val transport = NativeHttpTransport(cfAccessTokenProvider = { url ->
        cloudflare.takeIf { RustCoreBridge.containsUrl(base, url) }
    })

    init {
        transport.replaceCookieSession(base, LIFECYCLE_TOKEN)
    }

    /** 构造当前实例部署子路径内的真实回环地址。 */
    fun url(path: String): String = "$base/$path"

    /** 同地址同 Token 仍创建新认证代次，CF Provider 随后提供新登录的合成资格。 */
    fun replaceSameTokenSession() {
        transport.replaceCookieSession(base, LIFECYCLE_TOKEN)
        cloudflare = "synthetic-current-cf"
    }

    /** 通过真实响应建立资源 Cookie，并返回服务端实际收到的首个请求供调用方核对。 */
    suspend fun seed(value: String): RecordedRequest {
        server.enqueue(MockResponse().setHeader("Set-Cookie", "resource_token=$value; Path=/; HttpOnly").setBody("seeded"))
        assertEquals(200, withTimeout(5_000) { transport.execute(url("seed"), token = LIFECYCLE_TOKEN) }.status)
        return takeRequest()
    }

    /** 复用生产图片客户端并记录自己创建的连接池，便于案例退出时完整释放。 */
    fun imageClient(): OkHttpClient = transport.buildImageClient({ base }, { LIFECYCLE_TOKEN }).also { imageClients += it }

    /** 模拟实例尚未恢复但图片层仍持有旧令牌的短暂状态，复用生产图片拦截器。 */
    fun imageClientWithoutInstance(): OkHttpClient =
        transport.buildImageClient({ null }, { LIFECYCLE_TOKEN }).also { imageClients += it }

    /** 同时验证下一次真实私有请求和两类原生导出，避免只读内存却遗漏发送路径。 */
    suspend fun assertCurrentResource(value: String, enqueueResponse: Boolean = true) {
        assertExportedResource(value)
        if (enqueueResponse) server.enqueue(MockResponse().setBody("probe"))
        assertEquals(200, withTimeout(5_000) { transport.execute(url("probe"), token = LIFECYCLE_TOKEN) }.status)
        assertPrivateHeaders(takeRequest(), value)
        assertExportedResource(value)
    }

    /** 容器条目保留原属性；请求头与 WebView 导出都只能使用当前认证代次的值。 */
    fun assertExportedResource(value: String) {
        val target = url("probe")
        val current = transport.captureCookieRequest(target, LIFECYCLE_TOKEN)
        assertTrue(current.permits(target))
        assertCookiePairs(transport.exportCookieHeader(target, current).split(';').map(String::trim), value)
        val entries = transport.exportSetCookieEntries(base, current)
        assertCookiePairs(entries.map { it.substringBefore(';') }, value)
        val resource = entries.single { it.startsWith("resource_token=") }
        assertTrue(resource.contains("path=/", ignoreCase = true))
        assertTrue(resource.contains("httponly", ignoreCase = true))
    }

    /** 从服务器记录核对 Bearer、资源 Cookie 与独立 CF 令牌头的共存和唯一性。 */
    fun assertPrivateHeaders(request: RecordedRequest, resource: String?, expectedCloudflare: String = cloudflare) {
        assertEquals("Bearer $LIFECYCLE_TOKEN", request.getHeader("Authorization"))
        assertEquals(expectedCloudflare, request.getHeader("cf-access-token"))
        val pairs = request.headers.values("Cookie").flatMap { it.split(';') }.map(String::trim)
        assertCookiePairs(pairs, resource)
    }

    /** 已撤销和公开请求均不得发送任何实例凭据，即使请求原本显式提供这些头。 */
    fun assertPublicHeaders(request: RecordedRequest) {
        for (name in listOf("Authorization", "Cookie", "cf-access-token", "CF-Access-Client-Id", "CF-Access-Client-Secret")) {
            assertEquals("不应发送 $name", null, request.getHeader(name))
        }
    }

    /** 统一比较 Cookie 实际键值及数量，防止重复合并或隐含旧值被包含匹配掩盖。 */
    private fun assertCookiePairs(pairs: List<String>, resource: String?) {
        val expected = listOfNotNull(resource?.let { "resource_token=$it" }).sorted()
        assertEquals(expected, pairs.filter(String::isNotBlank).sorted())
    }

    /** 有界等待真实服务端请求，缺失请求直接失败而不把返回值当成网络证据。 */
    fun takeRequest(): RecordedRequest = requireNotNull(server.takeRequest(5, TimeUnit.SECONDS)) { "未收到合成生命周期请求" }

    /** 仅清理本案例客户端与回环服务，反射只定位现有连接池，不替换传输行为。 */
    override fun close() {
        val field = NativeHttpTransport::class.java.getDeclaredField("defaultClient").apply { isAccessible = true }
        val clients = imageClients + (field.get(transport) as OkHttpClient)
        clients.forEach { it.dispatcher.cancelAll(); it.connectionPool.evictAll() }
        try { server.shutdown() } finally { clients.forEach { it.dispatcher.executorService.shutdownNow() } }
    }
}

private const val LIFECYCLE_TOKEN = "synthetic-lifecycle-bearer"
