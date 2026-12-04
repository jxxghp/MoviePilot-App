package com.moviepilot.media

import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.rustbridge.PlaybackRouteDto
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.util.concurrent.TimeUnit

/** 外播全局策略、记住/清除选择，以及真实环回取流、鉴权隔离与撤销的回归测试。 */
class ExternalPlaybackTest {
    /** 所有视频请求采用同一偏好，默认不影响音乐，手动外播仍可覆盖关闭状态。 */
    @Test fun appliesPreferenceToResolvedAndLazyVideoButNotImplicitAudio() {
        val video = MediaPlaybackRequest("https://media.example/movie.mp4", "合成影片")
        val lazy = video.copy(url = "", lazySpec = QueueTrackSpec.MediaServerItem("item", "server"))
        assertTrue(ExternalPlayerLauncher.shouldLaunchExternally(video, true))
        assertTrue(ExternalPlayerLauncher.shouldLaunchExternally(lazy, true))
        assertFalse(ExternalPlayerLauncher.shouldLaunchExternally(video, false))
        assertFalse(ExternalPlayerLauncher.shouldLaunchExternally(video.copy(isAudio = true), true))
        assertTrue(ExternalPlayerLauncher.shouldLaunchExternally(video.copy(externalPlaybackRequested = true), false))
        assertTrue(ExternalPlayerLauncher.shouldLaunchExternally(video.copy(isAudio = true, externalPlaybackRequested = true), false))
    }

    /** 记住完整组件后可复用，清除不更改开关，失效组件不能匹配其他播放入口。 */
    @Test fun remembersAndClearsExactPlayerWithoutChangingDefaultPreference() {
        val prefs = PlaybackPreferencesStore(null)
        val target = ExternalPlayerTarget("test.player/.VideoActivity", "合成播放器")
        val other = target.copy(component = "test.player/.OtherActivity")
        prefs.updateDefaultExternalPlayer(true)
        prefs.updatePreferredExternalPlayer(target.component, target.label)
        assertEquals(target, ExternalPlayerLauncher.preferredPlayer(listOf(target, other), prefs.preferredExternalPlayer))
        assertNull(ExternalPlayerLauncher.preferredPlayer(listOf(other), prefs.preferredExternalPlayer))
        assertEquals(target.label, prefs.preferredExternalPlayerLabel)
        prefs.clearPreferredExternalPlayer()
        assertEquals("", prefs.preferredExternalPlayer)
        assertEquals("", prefs.preferredExternalPlayerLabel)
        assertTrue(prefs.defaultExternalPlayer)
    }

    /** 绝不把远端直链、查询凭据或伪造的本机路径直接交给外部应用。 */
    @Test fun onlyAllowsLocalContentOrScopedLoopbackUrls() {
        val scoped = "http://127.0.0.1:23456/${"a".repeat(32)}/stream"
        assertTrue(ExternalPlayerLauncher.isSafePlaybackUrl(scoped))
        assertTrue(ExternalPlayerLauncher.isSafePlaybackUrl("content://test.documents/video/1"))
        listOf(
            "https://media.example/movie.mp4?api_key=synthetic",
            "http://mp.example/api/v1/mediaserver/stream?itemid=1",
            "http://192.168.1.2:23456/${"a".repeat(32)}/stream",
            "http://127.0.0.1:23456/stream",
            "$scoped?target=https://other.example",
            "$scoped#fragment",
            scoped.replace("127.0.0.1", "user:synthetic@127.0.0.1"),
        ).forEach { assertFalse(it, ExternalPlayerLauncher.isSafePlaybackUrl(it)) }
    }

    /** 外部进程无需 Cookie 即可取流和拖动，Cookie/Bearer 仅由 App 注入固定上游，关闭后原地址失效。 */
    @Test fun servesAuthenticatedProxyBytesRangesAndHeadWithoutExportingCredentials() = runBlocking<Unit> {
        MockWebServer().use { upstream ->
            upstream.enqueue(mediaResponse())
            upstream.enqueue(MockResponse().setResponseCode(206).setBody("2345")
                .addHeader("Content-Type", "video/mp4").addHeader("Content-Range", "bytes 2-5/8")
                .addHeader("Set-Cookie", "resource_token=never-export"))
            upstream.enqueue(MockResponse().addHeader("Content-Type", "video/mp4").addHeader("Content-Length", "8"))
            val remote = upstream.url("/api/v1/mediaserver/stream?itemid=synthetic").toString()
            val auth = mapOf("Authorization" to "Bearer synthetic-main", "Cookie" to "resource_token=synthetic-resource")
            val session = ExternalPlaybackSession.open(MediaPlaybackRequest(
                remote, "合成影片", originUrl = upstream.url("/").toString(), sameOriginHeaders = auth,
            ))
            val external = OkHttpClient()
            val localUrl = session.url
            try {
                assertTrue(ExternalPlayerLauncher.isSafePlaybackUrl(localUrl))
                assertFalse(localUrl.contains("synthetic"))
                assertFalse(localUrl.contains("itemid"))
                external.newCall(Request.Builder().url(localUrl).header("Range", "bytes=2-5")
                    .header("Cookie", "intruder").header("Authorization", "Bearer intruder").build()).execute().use { response ->
                    assertEquals(206, response.code)
                    assertEquals("2345", response.body!!.string())
                    assertEquals("bytes 2-5/8", response.header("Content-Range"))
                    assertEquals("bytes", response.header("Accept-Ranges"))
                    assertNull(response.header("Set-Cookie"))
                }
                external.newCall(Request.Builder().url(localUrl).head().build()).execute().use { response ->
                    assertEquals(200, response.code)
                    assertEquals("8", response.header("Content-Length"))
                    assertEquals(0, response.body!!.bytes().size)
                }
                val probe = upstream.takeRequest(5, TimeUnit.SECONDS)!!
                val range = upstream.takeRequest(5, TimeUnit.SECONDS)!!
                val head = upstream.takeRequest(5, TimeUnit.SECONDS)!!
                listOf(probe, range, head).forEach {
                    assertEquals("Bearer synthetic-main", it.getHeader("Authorization"))
                    assertEquals("resource_token=synthetic-resource", it.getHeader("Cookie"))
                    assertEquals("/api/v1/mediaserver/stream?itemid=synthetic", it.path)
                }
                assertEquals("bytes=0-1023", probe.getHeader("Range"))
                assertEquals("bytes=2-5", range.getHeader("Range"))
                assertEquals("HEAD", head.method)
                assertFalse(session.isIdleFor(60_000L))
                session.close()
                assertThrows(IOException::class.java) {
                    external.newCall(Request.Builder().url(localUrl).build()).execute().close()
                }
            } finally {
                session.close()
                closeClient(external)
            }
        }
    }

    /** 个人媒体服务器令牌只用于直连源，302 后的不同端口 CDN 不收到任何实例或媒体凭据。 */
    @Test fun keepsDirectCredentialsInsideProxyAndStripsThemAcrossRedirects() = runBlocking<Unit> {
        MockWebServer().use { direct ->
            MockWebServer().use { cdn ->
                repeat(2) {
                    direct.enqueue(MockResponse().setResponseCode(302).addHeader("Location", cdn.url("/signed.mp4")))
                    cdn.enqueue(mediaResponse())
                }
                val session = ExternalPlaybackSession.open(MediaPlaybackRequest(
                    direct.url("/emby/Videos/item/stream?static=true").toString(), "合成影片",
                    originUrl = "https://mp.example",
                    sameOriginHeaders = mapOf("Authorization" to "Bearer synthetic-main", "Cookie" to "resource_token=synthetic-resource"),
                    streamHeaders = mapOf("X-Emby-Token" to "synthetic-personal", "User-Agent" to "MoviePilot-Test"),
                ))
                val external = OkHttpClient()
                try {
                    external.newCall(Request.Builder().url(session.url).build()).execute().use {
                        assertArrayEquals(mediaBytes(), it.body!!.bytes())
                    }
                    repeat(2) {
                        val directRequest = direct.takeRequest(5, TimeUnit.SECONDS)!!
                        val cdnRequest = cdn.takeRequest(5, TimeUnit.SECONDS)!!
                        assertEquals("synthetic-personal", directRequest.getHeader("X-Emby-Token"))
                        assertNull(directRequest.getHeader("Authorization"))
                        assertNull(directRequest.getHeader("Cookie"))
                        assertNull(cdnRequest.getHeader("X-Emby-Token"))
                        assertNull(cdnRequest.getHeader("Authorization"))
                        assertNull(cdnRequest.getHeader("Cookie"))
                    }
                } finally {
                    session.close()
                    closeClient(external)
                }
            }
        }
    }

    /** 直连鉴权失败后沿用已解析的代理降级路由，代理仍通过资源 Cookie 取流。 */
    @Test fun fallsBackFromRejectedDirectRouteToAuthenticatedMoviePilotProxy() = runBlocking<Unit> {
        MockWebServer().use { direct ->
            MockWebServer().use { proxy ->
                direct.enqueue(MockResponse().setResponseCode(401).setBody("{\"success\":false}"))
                repeat(2) { proxy.enqueue(mediaResponse()) }
                val proxyUrl = proxy.url("/api/v1/mediaserver/stream?itemid=1").toString()
                val session = ExternalPlaybackSession.open(MediaPlaybackRequest(
                    direct.url("/stream").toString(), "合成影片", originUrl = proxy.url("/").toString(),
                    sameOriginHeaders = mapOf("Cookie" to "resource_token=synthetic-resource"),
                    streamHeaders = mapOf("X-Emby-Token" to "synthetic-personal"),
                    fallbackRoutes = listOf(PlaybackRouteDto("mp_proxy", proxyUrl, requiresSameOriginAuth = true)),
                ))
                val external = OkHttpClient()
                try {
                    external.newCall(Request.Builder().url(session.url).build()).execute().use { assertEquals(200, it.code) }
                    repeat(2) {
                        val request = proxy.takeRequest(5, TimeUnit.SECONDS)!!
                        assertEquals("resource_token=synthetic-resource", request.getHeader("Cookie"))
                        assertNull(request.getHeader("X-Emby-Token"))
                    }
                    assertEquals(1, direct.requestCount)
                } finally {
                    session.close()
                    closeClient(external)
                }
            }
        }
    }

    /** 鉴权 JSON、伪装成视频的错误体、播放清单与空响应均不能生成可交接地址。 */
    @Test fun rejectsAuthenticationErrorsAndUnsupportedPlaylistsBeforeHandoff() = runBlocking<Unit> {
        val cases = listOf(
            MockResponse().setResponseCode(401).setBody("{\"message\":\"missing resource token\"}"),
            MockResponse().addHeader("Content-Type", "application/json").setBody("{\"success\":false}"),
            MockResponse().addHeader("Content-Type", "video/mp4").setBody("{\"success\":false}"),
            MockResponse().addHeader("Content-Type", "application/vnd.apple.mpegurl").setBody("#EXTM3U\nsegment.ts"),
            MockResponse().addHeader("Content-Type", "video/mp2t").setBody("#EXTM3U\nsegment.ts"),
            MockResponse().addHeader("Content-Type", "application/dash+xml").setBody("<MPD/>"),
            MockResponse().addHeader("Content-Type", "video/mp4"),
        )
        for (response in cases) {
            MockWebServer().use { upstream ->
                upstream.enqueue(response)
                val error = runCatching { ExternalPlaybackSession.open(MediaPlaybackRequest(upstream.url("/stream").toString(), "合成影片")) }.exceptionOrNull()
                assertNotNull(error)
                assertTrue(error is IOException)
                assertEquals(1, upstream.requestCount)
            }
        }
    }

    /** 外部请求即使猜到端口也不能访问错误令牌、未知资源路径或注入其他上游地址。 */
    @Test fun rejectsUnregisteredLocalPathsWithoutContactingUpstream() = runBlocking<Unit> {
        MockWebServer().use { upstream ->
            upstream.enqueue(mediaResponse())
            val session = ExternalPlaybackSession.open(MediaPlaybackRequest(upstream.url("/stream").toString(), "合成影片"))
            val external = OkHttpClient()
            try {
                for (url in listOf(session.url.replace("/stream", "/other"), session.url.replace(Regex("/[a-f0-9]{32}/"), "/wrong/"))) {
                    external.newCall(Request.Builder().url(url).build()).execute().use { assertEquals(403, it.code) }
                }
                assertEquals(1, upstream.requestCount)
            } finally {
                session.close()
                closeClient(external)
            }
        }
    }

    /** 生成合成 MP4 前缀，测试不访问真实实例或媒体。 */
    private fun mediaBytes(): ByteArray = byteArrayOf(0, 0, 0, 16, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6f, 0x6d)

    /** 构造正常媒体响应，供真实网络链路读取。 */
    private fun mediaResponse(): MockResponse = MockResponse().addHeader("Content-Type", "video/mp4").setBody(Buffer().write(mediaBytes()))

    /** 回收测试客户端，防止 OkHttp 空闲线程拖延测试进程退出。 */
    private fun closeClient(client: OkHttpClient) {
        client.dispatcher.cancelAll()
        client.connectionPool.evictAll()
        client.dispatcher.executorService.shutdown()
    }
}
