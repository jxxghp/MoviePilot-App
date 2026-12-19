package com.moviepilot.rustbridge

import java.net.InetAddress
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** 验证站点资源流式搜索归约器、资源 Cookie 续签重试与自动回退普通 REST 的完整合同。 */
class ResourceSearchStreamTest {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    private fun testParseItems(elements: List<kotlinx.serialization.json.JsonElement>): List<ResourceItemDto> =
        elements.mapNotNull { el ->
            val obj = el as? JsonObject ?: return@mapNotNull null
            val torrent = (obj["torrent_info"] as? JsonObject) ?: obj
            val id = torrent["id"]?.jsonPrimitive?.content ?: return@mapNotNull null
            val title = torrent["title"]?.jsonPrimitive?.content ?: return@mapNotNull null
            ResourceItemDto(
                id = id,
                title = title,
                siteName = torrent["site_name"]?.jsonPrimitive?.content ?: "站点A",
                size = 1024L,
                seeders = 10,
                peers = 2,
                resourcePix = "2160p",
                resourceType = "BluRay",
                videoEncode = "H.265",
                audioEncode = "DDP5.1",
                resourceTeam = "Team",
                edition = "",
                downloadvolumefactor = 0.0,
                uploadvolumefactor = 1.0,
                labels = emptyList(),
                description = "",
                enclosure = "magnet:?xt=urn:btih:$id",
                mediaTitle = "",
                mediaYear = "",
                mediaType = "",
                seasonEpisode = "",
            )
        }

    @Test fun reducerHandlesAppendDedupReplaceBatchAndDone() {
        val reducer = ResourceSearchStreamReducer(json, ::testParseItems)

        val s1 = reducer.applyFrameJson(
            """{"type":"append","stage":"searching","value":35,"text_i18n":"正在搜索 站点A (1/3)","total_items":2,"items":[{"id":"1","title":"Movie 4K"},{"id":"2","title":"Movie 1080p"}]}""",
        )
        assertEquals(listOf("1", "2"), s1.items.map { it.id })
        assertEquals("正在搜索 站点A (1/3)", s1.progressText)
        assertEquals(35.0, s1.progressValue ?: -1.0, 0.001)
        assertFalse(s1.isCompleted)

        val s2 = reducer.applyFrameJson(
            """{"type":"append","stage":"searching","value":70,"text":"正在搜索 站点B","total_items":3,"items":[{"id":"2","title":"Movie 1080p"},{"id":"3","title":"Movie Remux"}]}""",
        )
        assertEquals(listOf("1", "2", "3"), s2.items.map { it.id })

        val hb = reducer.applyFrameJson("""{"type":"heartbeat"}""")
        assertEquals(listOf("1", "2", "3"), hb.items.map { it.id })

        // replace_batch 未收齐前保持现有预览，收齐后原子替换
        val b0 = reducer.applyFrameJson(
            """{"type":"replace","stage":"filtered","value":100,"replace_batch":true,"batch_index":0,"batch_count":2,"total_items":2,"items":[{"id":"3","title":"Movie Remux"}]}""",
        )
        assertEquals(listOf("1", "2", "3"), b0.items.map { it.id })
        assertFalse(b0.finalResultApplied)

        val b1 = reducer.applyFrameJson(
            """{"type":"append","stage":"filtered","value":100,"replace_batch":true,"batch_index":1,"batch_count":2,"total_items":2,"items":[{"id":"1","title":"Movie 4K"}]}""",
        )
        assertEquals(listOf("3", "1"), b1.items.map { it.id })
        assertTrue(b1.finalResultApplied)

        // done 省略 items 时不覆盖已提交的最终替换结果
        val done = reducer.applyFrameJson("""{"type":"done","stage":"done","text":"搜索完成","total_items":2}""")
        assertTrue(done.isCompleted)
        assertEquals(listOf("3", "1"), done.items.map { it.id })
        assertEquals(2, reducer.finish().items.size)
    }

    @Test fun reducerComputesFilteredEmptyHintAndValidatesErrors() {
        val filtered = ResourceSearchStreamReducer(json, ::testParseItems)
        filtered.applyFrameJson("""{"type":"progress","stage":"filtering","value":98,"candidate_items":14}""")
        val emptyDone = filtered.applyFrameJson("""{"type":"done","items":[],"total_items":0,"candidate_items":14}""")
        assertEquals("已搜索到 14 个候选资源，但均未命中当前过滤规则", emptyDone.filteredEmptyMessage)

        val brokenBatch = ResourceSearchStreamReducer(json, ::testParseItems)
        try {
            brokenBatch.applyFrameJson("""{"type":"append","replace_batch":true,"batch_index":1,"batch_count":2,"total_items":2,"items":[{"id":"1","title":"A"}]}""")
            fail("out-of-order replace_batch must throw")
        } catch (_: ResourceSearchStreamException.InvalidReplaceBatch) {
        }

        val incomplete = ResourceSearchStreamReducer(json, ::testParseItems)
        incomplete.applyFrameJson("""{"type":"append","items":[{"id":"1","title":"A"}]}""")
        try {
            incomplete.finish()
            fail("missing done event must throw")
        } catch (_: ResourceSearchStreamException.IncompleteStream) {
        }

        val business = ResourceSearchStreamReducer(json, ::testParseItems)
        val errState = business.applyFrameJson("""{"type":"error","message":"raw","message_i18n":"媒体信息识别失败"}""")
        assertTrue(errState.isCompleted)
        assertEquals("媒体信息识别失败", errState.businessError)
    }

    @Test fun repositoryStreamsProgressivelyRenewsResourceCookieAndKeepsSession() = runBlocking {
        val cookieGen = AtomicInteger(0)
        val streamAttempts = AtomicInteger(0)
        val receivedCookies = CopyOnWriteArrayList<String>()

        StreamApiServer { req ->
            when {
                req.path.orEmpty().endsWith("/media/source") -> {
                    val gen = cookieGen.incrementAndGet()
                    MockResponse()
                        .setResponseCode(200)
                        .setHeader("Content-Type", "application/json")
                        .setHeader("Set-Cookie", "MoviePilot=res-cookie-$gen; Path=/; HttpOnly; SameSite=Lax")
                        .setBody("""{"success":true,"data":[]}""")
                }
                req.path.orEmpty().startsWith("/mp/api/v1/search/title/stream") -> {
                    val attempt = streamAttempts.incrementAndGet()
                    receivedCookies += req.getHeader("Cookie").orEmpty()
                    // 首次模拟旧资源 Cookie 过期返回 401，验证自动续签且不登出主会话
                    if (attempt == 1) {
                        MockResponse()
                            .setResponseCode(401)
                            .setHeader("Content-Type", "application/json")
                            .setBody("""{"detail":"Not authenticated"}""")
                    } else {
                        val sseBody = buildString {
                            append("data: {\"type\":\"progress\",\"stage\":\"searching\",\"value\":25,\"text\":\"正在搜索 站点A\"}\n\n")
                            append("data: {\"type\":\"append\",\"stage\":\"searching\",\"value\":60,\"text\":\"已找到 1 个\",\"total_items\":1,\"items\":[{\"torrent_info\":{\"id\":\"t1\",\"title\":\"Dune 4K\",\"site_name\":\"站点A\"}}]}\n\n")
                            append("data: {\"type\":\"append\",\"stage\":\"searching\",\"value\":90,\"text\":\"已找到 2 个\",\"total_items\":2,\"items\":[{\"torrent_info\":{\"id\":\"t2\",\"title\":\"Dune 1080p\",\"site_name\":\"站点B\"}}]}\n\n")
                            append("data: {\"type\":\"done\",\"stage\":\"done\",\"text\":\"搜索完成\",\"total_items\":2}\n\n")
                        }
                        MockResponse()
                            .setResponseCode(200)
                            .setHeader("Content-Type", "text/event-stream; charset=utf-8")
                            .setBody(sseBody)
                    }
                }
                else -> MockResponse().setResponseCode(404).setBody("{}")
            }
        }.use { api ->
            val repo = createRepository()
            api.login(repo)

            val snapshots = mutableListOf<ResourceSearchStreamProgress>()
            val result = repo.streamSearchResources("Dune", listOf(1, 2)) { snapshot ->
                snapshots += snapshot
            }

            assertEquals(listOf("t1", "t2"), result.map { it.id })
            assertTrue("should emit progressive intermediate snapshots before done", snapshots.any { !it.isCompleted && it.items.map { i -> i.id } == listOf("t1") })
            assertTrue("should emit second progressive batch", snapshots.any { !it.isCompleted && it.items.map { i -> i.id } == listOf("t1", "t2") })
            assertEquals(2, streamAttempts.get())
            assertTrue("first attempt used initial resource cookie", receivedCookies[0].contains("MoviePilot=res-cookie-1"))
            assertTrue("retry used renewed resource cookie", receivedCookies[1].contains("MoviePilot=res-cookie-2"))
            assertTrue("resource cookie 401 must not log out main session", repo.session.value is SessionState.Authenticated)
        }
    }

    @Test fun repositoryFallsBackToRestWhenStreamEndpointUnavailable() = runBlocking {
        val fallbackHit = AtomicInteger(0)
        StreamApiServer { req ->
            when {
                req.path.orEmpty().endsWith("/media/source") -> MockResponse()
                    .setResponseCode(200)
                    .setHeader("Set-Cookie", "MoviePilot=res-cookie-ok; Path=/; HttpOnly")
                    .setBody("""{"success":true,"data":[]}""")
                req.path.orEmpty().startsWith("/mp/api/v1/search/title/stream") -> MockResponse()
                    .setResponseCode(404)
                    .setHeader("Content-Type", "application/json")
                    .setBody("""{"detail":"Not Found"}""")
                req.path.orEmpty().startsWith("/mp/api/v1/search/title") -> {
                    fallbackHit.incrementAndGet()
                    MockResponse()
                        .setResponseCode(200)
                        .setHeader("Content-Type", "application/json")
                        .setBody("""{"success":true,"data":[{"torrent_info":{"id":"fb-1","title":"Fallback Result","site_name":"站点C"}}]}""")
                }
                else -> MockResponse().setResponseCode(404).setBody("{}")
            }
        }.use { api ->
            val repo = createRepository()
            api.login(repo)

            val result = repo.streamSearchResources("Fallback")
            assertEquals(1, fallbackHit.get())
            assertEquals(listOf("fb-1"), result.map { it.id })
        }
    }

    @Test fun repositoryDoesNotFallbackOnBusinessErrorEvent() = runBlocking {
        val fallbackHit = AtomicInteger(0)
        StreamApiServer { req ->
            when {
                req.path.orEmpty().endsWith("/media/source") -> MockResponse()
                    .setResponseCode(200)
                    .setHeader("Set-Cookie", "MoviePilot=res-cookie-ok; Path=/; HttpOnly")
                    .setBody("""{"success":true,"data":[]}""")
                req.path.orEmpty().startsWith("/mp/api/v1/search/title/stream") -> MockResponse()
                    .setResponseCode(200)
                    .setHeader("Content-Type", "text/event-stream; charset=utf-8")
                    .setBody("data: {\"type\":\"error\",\"message_i18n\":\"未找到相关媒体信息\"}\n\n")
                req.path.orEmpty().startsWith("/mp/api/v1/search/title") -> {
                    fallbackHit.incrementAndGet()
                    MockResponse().setResponseCode(200).setBody("""{"success":true,"data":[]}""")
                }
                else -> MockResponse().setResponseCode(404).setBody("{}")
            }
        }.use { api ->
            val repo = createRepository()
            api.login(repo)

            try {
                repo.streamSearchResources("Unknown")
                fail("business error event must throw ResourceSearchBusinessException")
            } catch (err: ResourceSearchBusinessException) {
                assertEquals("未找到相关媒体信息", err.message)
                assertEquals("business error must not trigger REST fallback", 0, fallbackHit.get())
            }
        }
    }

    private fun createRepository(): MoviePilotRepository = testRepository(MemoryContext.create()).also {
        it.secretStore.keepLogin = false
    }
}

/** 轻量本地回环 HTTP 夹具，专门验证资源搜索 SSE 与 Cookie 续签路径。 */
private class StreamApiServer(
    private val customRoute: (RecordedRequest) -> MockResponse,
) : AutoCloseable {
    private val server = MockWebServer()
    val baseUrl: String get() = "http://127.0.0.1:${server.port}/mp"

    init {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path.orEmpty()
                return when {
                    path.endsWith("/login/access-token") -> MockResponse()
                        .setResponseCode(200)
                        .setHeader("Content-Type", "application/json")
                        .setBody("""{"access_token":"synthetic-jwt","user_name":"tester","user_id":1,"super_user":true,"permissions":{}}""")
                    path.endsWith("/user/current") -> MockResponse()
                        .setResponseCode(200)
                        .setHeader("Content-Type", "application/json")
                        .setBody("""{"id":1,"name":"tester","is_superuser":true,"permissions":{}}""")
                    path.endsWith("/system/global") -> MockResponse()
                        .setResponseCode(200)
                        .setHeader("Content-Type", "application/json")
                        .setBody("""{"success":true,"data":{"GLOBAL_IMAGE_CACHE":false,"TMDB_IMAGE_DOMAIN":"image.tmdb.org","BANGUMI_PROXY_ENABLE":false,"BANGUMI_IMAGE_DOMAIN":""}}""")
                    else -> customRoute(request)
                }
            }
        }
        server.start(InetAddress.getByName("127.0.0.1"), 0)
    }

    suspend fun login(repo: MoviePilotRepository) {
        val url = repo.connectServer(baseUrl).getOrThrow()
        check(repo.login(url, "tester", "synthetic") is LoginOutcome.Success)
    }

    override fun close() {
        server.shutdown()
    }
}
