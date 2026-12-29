package com.moviepilot.rustbridge

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okhttp3.mockwebserver.SocketPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Proxy
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * 回归 P0/P1 原生端性能优化契约：
 * - 401 短效资源 Cookie 并发单飞锁与冷却去重；
 * - 外部图片直连连续失败后的按主机熔断与登出清理；
 * - `fetchGlobalAgentPolicy` 与 `orderedDiscoveryServers` 在途去重及短效 TTL 缓存；
 * - `fetchDashboardStats` 与 `hydrateAuthenticatedSession` 并发执行及登录后跳过重复 `/user/current`。
 */
class PerformanceOptimizationTest {

    /** 并发 8 张同源图片同时触发 401 时，仅发起一次 `/api/v1/media/source` 续签并全部重试成功。 */
    @Test
    fun concurrent401ImageRequestsTriggerSingleMediaSourcePrime() = runBlocking {
        val primeCalls = AtomicInteger(0)
        val firstWaveReached = CountDownLatch(8)
        MockWebServer().use { server ->
            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    val path = request.path.orEmpty()
                    return when {
                        path == "/api/v1/media/source" -> {
                            primeCalls.incrementAndGet()
                            Thread.sleep(120)
                            MockResponse()
                                .setResponseCode(200)
                                .addHeader("Set-Cookie", "resource_token=fresh-cookie; Path=/")
                                .setBody("[]")
                        }
                        path.startsWith("/api/v1/system/img/1") -> {
                            val cookie = request.getHeader("Cookie").orEmpty()
                            if (cookie.contains("resource_token=fresh-cookie")) {
                                MockResponse()
                                    .setResponseCode(200)
                                    .addHeader("Content-Type", "image/png")
                                    .setBody("ok-image")
                            } else {
                                firstWaveReached.countDown()
                                firstWaveReached.await(3, TimeUnit.SECONDS)
                                MockResponse().setResponseCode(401)
                            }
                        }
                        else -> MockResponse().setResponseCode(404)
                    }
                }
            }
            server.start()
            val origin = server.url("/").toString().trimEnd('/')
            val transport = NativeHttpTransport()
            transport.replaceCookieSession(origin, "perf-bearer")
            val imageClient = transport.buildImageClient({ origin }, { "perf-bearer" })
            try {
                val results = coroutineScope {
                    (1..8).map { idx ->
                        async(Dispatchers.IO) {
                            val req = Request.Builder()
                                .url("$origin/api/v1/system/img/1?imgurl=https://example.invalid/$idx.jpg")
                                .build()
                            imageClient.newCall(req).execute().use { resp ->
                                resp.code to resp.body?.string().orEmpty()
                            }
                        }
                    }.awaitAll()
                }
                assertTrue("全部 8 张图片重试后都应成功返回 200", results.all { it.first == 200 && it.second == "ok-image" })
                assertEquals("并发 401 只能触发一次 /api/v1/media/source 单飞续签", 1, primeCalls.get())
            } finally {
                imageClient.dispatcher.executorService.shutdownNow()
                imageClient.connectionPool.evictAll()
            }
        }
    }

    /** 外部图片主机连续直连失败 2 次后触发 5 分钟熔断，后续请求直走后端代理；登出/清理 Cookie 后熔断重置。 */
    @Test
    fun externalImageDirectFailCircuitBreakerRoutesToProxyAndResetsOnClear() {
        val externalHits = AtomicInteger(0)
        val proxyHits = AtomicInteger(0)
        MockWebServer().use { externalServer ->
            MockWebServer().use { backendServer ->
                externalServer.dispatcher = object : Dispatcher() {
                    override fun dispatch(request: RecordedRequest): MockResponse {
                        externalHits.incrementAndGet()
                        return MockResponse().setSocketPolicy(SocketPolicy.DISCONNECT_AFTER_REQUEST)
                    }
                }
                backendServer.dispatcher = object : Dispatcher() {
                    override fun dispatch(request: RecordedRequest): MockResponse {
                        val path = request.path.orEmpty()
                        return if (path.startsWith("/api/v1/system/img/1")) {
                            proxyHits.incrementAndGet()
                            MockResponse()
                                .setResponseCode(200)
                                .addHeader("Content-Type", "image/jpeg")
                                .setBody("proxied-image")
                        } else {
                            MockResponse().setResponseCode(404)
                        }
                    }
                }
                externalServer.start()
                backendServer.start()

                val backendOrigin = backendServer.url("/").toString().trimEnd('/')
                val externalOrigin = externalServer.url("/").toString().trimEnd('/')
                val transport = NativeHttpTransport()
                transport.replaceCookieSession(backendOrigin, "cb-bearer")
                val imageClient = transport.buildImageClient(
                    serverUrlProvider = { backendOrigin },
                    tokenProvider = { "cb-bearer" },
                    externalFallbackUrlProvider = { ext ->
                        "$backendOrigin/api/v1/system/img/1?imgurl=${java.net.URLEncoder.encode(ext, "UTF-8")}&cache=false"
                    },
                )
                try {
                    // 前 2 次直连失败并回退代理，触发熔断
                    repeat(2) { idx ->
                        val req = Request.Builder().url("$externalOrigin/poster-$idx.jpg").build()
                        imageClient.newCall(req).execute().use { resp ->
                            assertEquals(200, resp.code)
                            assertEquals("proxied-image", resp.body?.string())
                        }
                    }
                    assertEquals("前两次请求应探测外链主机", 2, externalHits.get())
                    assertEquals("前两次失败后均应由代理成功兜底", 2, proxyHits.get())

                    // 熔断窗口内，后续 3 次请求直接走后端代理，不再触达外链主机
                    repeat(3) { idx ->
                        val req = Request.Builder().url("$externalOrigin/poster-after-$idx.jpg").build()
                        imageClient.newCall(req).execute().use { resp ->
                            assertEquals(200, resp.code)
                            assertEquals("proxied-image", resp.body?.string())
                        }
                    }
                    assertEquals("熔断生效后不得再请求已阻断的外链主机", 2, externalHits.get())
                    assertEquals("后续请求应全部直走后端图片代理", 5, proxyHits.get())

                    // 清理 Cookie（登出/切服）后重置熔断，下一次请求恢复探测外链主机
                    transport.clearCookies()
                    val afterResetReq = Request.Builder().url("$externalOrigin/poster-reset.jpg").build()
                    imageClient.newCall(afterResetReq).execute().use { resp ->
                        assertEquals(200, resp.code)
                        assertEquals("proxied-image", resp.body?.string())
                    }
                    assertEquals("clearCookies 后应重置外链直连熔断器", 3, externalHits.get())
                    assertEquals(6, proxyHits.get())
                } finally {
                    imageClient.dispatcher.executorService.shutdownNow()
                    imageClient.connectionPool.evictAll()
                }
            }
        }
    }

    /** `fetchGlobalAgentPolicy(allowCache = true)` 与 `orderedDiscoveryServers` 在并发及短效 TTL 内合并为单次网络请求。 */
    @Test
    fun globalPolicyAndDiscoveryServersCoalesceConcurrentAndCachedCalls() = runBlocking {
        val policyCalls = AtomicInteger(0)
        val clientsCalls = AtomicInteger(0)
        val bindingsCalls = AtomicInteger(0)

        PerfMockApi { request ->
            val path = request.path.orEmpty()
            when {
                path.endsWith("/system/global/user") -> {
                    policyCalls.incrementAndGet()
                    Thread.sleep(100)
                    okJson("""{"success":true,"data":{"AI_AGENT_ENABLE":true,"APP_AGENT_ENABLE":true,"APP_RESOURCE_SEARCH_ENABLE":true,"MUSIC_ENABLE":true}}""")
                }
                path.endsWith("/mediaserver/clients") -> {
                    clientsCalls.incrementAndGet()
                    Thread.sleep(100)
                    okJson("""[{"name":"EmbyHome","type":"emby"}]""")
                }
                path.endsWith("/mediaserver/account-bindings") -> {
                    bindingsCalls.incrementAndGet()
                    Thread.sleep(100)
                    okJson("""[{"server":"EmbyHome","bound":true}]""")
                }
                path.contains("/mediaserver/playing") -> okJson("""[{"id":"cw-1","title":"Demo","server":"EmbyHome"}]""")
                path.contains("/mediaserver/latest") -> okJson("""[{"id":"lt-1","title":"Latest","server":"EmbyHome"}]""")
                path.contains("/mediaserver/library") -> okJson("""[{"id":"lib-1","name":"电影","type":"movie"}]""")
                else -> MockResponse().setResponseCode(404).setBody("{}")
            }
        }.use { api ->
            val repo = api.loggedInRepo()

            // 4 个并发 + 1 个紧随调用共享 1 次 /system/global/user
            val concurrentPolicies = coroutineScope {
                (1..4).map { async(Dispatchers.Default) { repo.fetchGlobalAgentPolicy(allowCache = true) } }.awaitAll()
            }
            val cachedPolicy = repo.fetchGlobalAgentPolicy(allowCache = true)
            assertTrue(concurrentPolicies.all { it != null && it.appAgentEnabled })
            assertNotNull(cachedPolicy)
            assertEquals("并发与 TTL 内的策略读取应合并为 1 次 HTTP 请求", 1, policyCalls.get())

            // 继续观看 / 最近入库 / 媒体库列表并发及紧随调用共享 1 对 clients + account-bindings
            coroutineScope {
                val a = async(Dispatchers.Default) { repo.fetchContinueWatching() }
                val b = async(Dispatchers.Default) { repo.fetchMediaServerLatest() }
                val c = async(Dispatchers.Default) { repo.fetchMediaServerLibraries() }
                assertEquals(1, a.await().size)
                assertEquals(1, b.await().size)
                assertEquals(1, c.await().size)
            }
            assertEquals(1, repo.fetchContinueWatching().size)
            assertEquals("orderedDiscoveryServers 应将 4 次发现合并为 1 次 clients 请求", 1, clientsCalls.get())
            assertEquals("orderedDiscoveryServers 应将 4 次发现合并为 1 次 account-bindings 请求", 1, bindingsCalls.get())

            // 登出重登后缓存必须失效并重新请求
            assertTrue(repo.logout())
            val reloginOutcome = repo.login(api.baseUrl, "admin", "password")
            assertTrue(reloginOutcome is LoginOutcome.Success)
            assertNotNull(repo.fetchGlobalAgentPolicy(allowCache = true))
            assertEquals(1, repo.fetchContinueWatching().size)
            assertEquals("重登后策略缓存应失效并刷新", 2, policyCalls.get())
            assertEquals("重登后媒体服务器发现缓存应失效并刷新", 2, clientsCalls.get())
        }
    }

    /** `fetchDashboardStats` 并发请求 6 个端点；`hydrateAuthenticatedSession` 并发水合并在交互登录后跳过重复 `/user/current`。 */
    @Test
    fun dashboardStatsAndHydrateAuthenticatedSessionRunInParallel() = runBlocking {
        val dashboardActive = AtomicInteger(0)
        val dashboardMaxActive = AtomicInteger(0)
        val hydrateActive = AtomicInteger(0)
        val hydrateMaxActive = AtomicInteger(0)
        val currentUserCalls = AtomicInteger(0)
        val dashboardPaths = setOf("statistic", "storage", "downloader", "transfer", "cpu", "memory")

        fun recordConcurrency(active: AtomicInteger, maxActive: AtomicInteger) {
            val cur = active.incrementAndGet()
            maxActive.accumulateAndGet(cur, ::maxOf)
            try {
                Thread.sleep(150)
            } finally {
                active.decrementAndGet()
            }
        }

        PerfMockApi(
            overrideCurrentUser = {
                currentUserCalls.incrementAndGet()
                recordConcurrency(hydrateActive, hydrateMaxActive)
                okJson("""{"id":1,"name":"admin","is_superuser":true,"is_active":true,"permissions":{}}""")
            },
            overrideSystemGlobal = { path ->
                recordConcurrency(hydrateActive, hydrateMaxActive)
                if (path.endsWith("/system/global/user")) {
                    okJson("""{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":true}}""")
                } else {
                    okJson("""{"success":true,"data":{"GLOBAL_IMAGE_CACHE":true,"TMDB_IMAGE_DOMAIN":"image.tmdb.org"}}""")
                }
            },
        ) { request ->
            val path = request.path.orEmpty()
            val tail = path.substringBefore('?').substringAfterLast('/')
            when {
                path.contains("/api/v1/dashboard/") && tail in dashboardPaths -> {
                    recordConcurrency(dashboardActive, dashboardMaxActive)
                    when (tail) {
                        "statistic" -> okJson("""{"movie_count":10,"tv_count":5,"music_count":2}""")
                        "storage" -> okJson("""{"used_storage":500,"total_storage":1000}""")
                        "downloader" -> okJson("""{"download_speed":1024,"upload_speed":256,"download_size":4096}""")
                        "transfer" -> okJson("""[1,2,3,4,5,6,7]""")
                        "cpu" -> okJson("""23.5""")
                        "memory" -> okJson("""{"usage":55.0}""")
                        else -> MockResponse().setResponseCode(404)
                    }
                }
                path.endsWith("/api/v1/media/source") -> {
                    recordConcurrency(hydrateActive, hydrateMaxActive)
                    okJson("[]")
                }
                else -> MockResponse().setResponseCode(404).setBody("{}")
            }
        }.use { api ->
            val repo = api.loggedInRepo()
            assertEquals("交互登录仅调用一次 /user/current", 1, currentUserCalls.get())

            // 1. 刚完成交互登录时 skipFreshProfile = true 应跳过重复的 /user/current，其余 3 路水合并发执行
            hydrateMaxActive.set(0)
            repo.hydrateAuthenticatedSession(skipFreshProfile = true)
            assertEquals("交互登录后 hydrate(skipFreshProfile=true) 不得重复请求 /user/current", 1, currentUserCalls.get())
            assertTrue("hydrateAuthenticatedSession 应并发执行（实测最大并发=${hydrateMaxActive.get()}）", hydrateMaxActive.get() >= 2)

            // 2. 全量 hydrateAuthenticatedSession(skipFreshProfile = false) 同样并发执行并拉取 /user/current
            hydrateMaxActive.set(0)
            repo.hydrateAuthenticatedSession(skipFreshProfile = false)
            assertEquals(2, currentUserCalls.get())
            assertTrue("全量 hydrateAuthenticatedSession 应并发执行（实测最大并发=${hydrateMaxActive.get()}）", hydrateMaxActive.get() >= 2)

            // 3. fetchDashboardStats 6 路端点并发执行并准确聚合数据
            val stats = repo.fetchDashboardStats(includeDownloader = true)
            assertEquals(10, stats.movieCount)
            assertEquals(5, stats.tvCount)
            assertEquals(1024.0, stats.downloadSpeed, 0.01)
            assertEquals(23.5, stats.cpuPercent, 0.01)
            assertEquals(55.0, stats.memoryPercent, 0.01)
            assertEquals(listOf(1, 2, 3, 4, 5, 6, 7), stats.transfer7Days)
            assertTrue(
                "fetchDashboardStats 6 路接口应并发执行（实测最大并发=${dashboardMaxActive.get()}）",
                dashboardMaxActive.get() >= 3,
            )
            assertFalse(stats.transfer7Days.isEmpty())
        }
    }

    private fun okJson(body: String): MockResponse =
        MockResponse().setResponseCode(200).addHeader("Content-Type", "application/json").setBody(body)

    /** 轻量本地回环 MockWebServer 夹具，支持自定义 `/user/current` 与 `/system/global*` 路由。 */
    private class PerfMockApi(
        private val overrideCurrentUser: ((RecordedRequest) -> MockResponse)? = null,
        private val overrideSystemGlobal: ((String) -> MockResponse)? = null,
        private val handler: (RecordedRequest) -> MockResponse,
    ) : AutoCloseable {
        val server = MockWebServer()

        init {
            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    val path = request.path.orEmpty().substringBefore('?')
                    return when {
                        path.endsWith("/login/access-token") -> MockResponse().setResponseCode(200)
                            .setBody("""{"access_token":"eyJhbGciOiJub25lIn0.eyJzdWIiOiIxIiwidXNlcm5hbWUiOiJhZG1pbiIsInN1cGVyX3VzZXIiOnRydWUsImV4cCI6NDA3MDkwODgwMH0.","user_name":"admin","super_user":true,"level":2,"permissions":{}}""")
                        path.endsWith("/user/current") -> overrideCurrentUser?.invoke(request)
                            ?: MockResponse().setResponseCode(200)
                                .setBody("""{"id":1,"name":"admin","is_superuser":true,"is_active":true,"permissions":{}}""")
                        path.endsWith("/system/global") -> overrideSystemGlobal?.invoke(path)
                            ?: MockResponse().setResponseCode(200).setBody("{}")
                        path.endsWith("/system/global/user") -> overrideSystemGlobal?.invoke(path) ?: handler(request)
                        else -> handler(request)
                    }
                }
            }
            server.start()
        }

        val baseUrl: String get() = server.url("/").toString().trimEnd('/')

        suspend fun loggedInRepo(): MoviePilotRepository {
            val ctx = PerfTestContext.create()
            val store = NativeSecretStore(
                ctx.getSharedPreferences("mp_native_secure_store", Context.MODE_PRIVATE),
                object : NativeSecretCipher {
                    override fun encrypt(plain: String): String = plain
                    override fun decrypt(encoded: String): String = encoded
                },
                TestAuthenticationJournal(),
            )
            val repo = MoviePilotRepository(ctx, store)
            val url = repo.connectServer(baseUrl).getOrThrow()
            val outcome = repo.login(url, "admin", "password")
            assertTrue("登录应成功: $outcome", outcome is LoginOutcome.Success)
            return repo
        }

        override fun close() {
            server.shutdown()
        }
    }

    private class PerfTestContext : ContextWrapper(null) {
        private lateinit var stores: ConcurrentHashMap<String, SharedPreferences>
        override fun getApplicationContext(): Context = this
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences =
            stores.getOrPut(name) { createPrefs() }

        companion object {
            fun create(): PerfTestContext {
                val unsafeClass = Class.forName("sun.misc.Unsafe")
                val theUnsafe = unsafeClass.getDeclaredField("theUnsafe").apply { isAccessible = true }.get(null)
                return (unsafeClass.getMethod("allocateInstance", Class::class.java)
                    .invoke(theUnsafe, PerfTestContext::class.java) as PerfTestContext).also { ctx ->
                    ctx.stores = ConcurrentHashMap()
                    NativeWidgetSessionStore.useJournalForTesting(ctx, object : WidgetSessionJournal {
                        private var record: WidgetSessionRecord? = null
                        override fun read(): WidgetSessionRecord? = record
                        override fun write(record: WidgetSessionRecord?) { this.record = record }
                    })
                }
            }

            private fun createPrefs(): SharedPreferences {
                val values = ConcurrentHashMap<String, Any>()
                fun editor(): SharedPreferences.Editor {
                    val pending = linkedMapOf<String, Any?>()
                    var clearAll = false
                    lateinit var ed: SharedPreferences.Editor
                    ed = Proxy.newProxyInstance(
                        SharedPreferences.Editor::class.java.classLoader,
                        arrayOf(SharedPreferences.Editor::class.java),
                    ) { _, method, args ->
                        when (method.name) {
                            "clear" -> { clearAll = true; ed }
                            "remove" -> { pending[args!![0] as String] = null; ed }
                            "apply", "commit" -> {
                                if (clearAll) values.clear()
                                pending.forEach { (k, v) -> if (v == null) values.remove(k) else values[k] = v }
                                if (method.name == "commit") true else null
                            }
                            else -> {
                                if (method.name.startsWith("put")) pending[args!![0] as String] = args[1]
                                ed
                            }
                        }
                    } as SharedPreferences.Editor
                    return ed
                }
                return Proxy.newProxyInstance(
                    SharedPreferences::class.java.classLoader,
                    arrayOf(SharedPreferences::class.java),
                ) { _, method, args ->
                    when (method.name) {
                        "edit" -> editor()
                        "getAll" -> values.toMap()
                        "contains" -> values.containsKey(args!![0])
                        else -> if (method.name.startsWith("get")) values[args!![0]] ?: args[1] else null
                    }
                } as SharedPreferences
            }
        }
    }
}
