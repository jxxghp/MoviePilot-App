package com.moviepilot.feature.media

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.rustbridge.LoginOutcome
import com.moviepilot.rustbridge.MoviePilotRepository
import java.net.InetAddress
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 在设备上执行媒体库详情入口，覆盖 JVM 单测无法触发的 ART 类校验。 */
@RunWith(AndroidJUnit4::class)
class MediaServerDetailScreenTest {
    @get:Rule val compose = createComposeRule()

    /** 用空条目跳过网络请求，切换服务器后仍应显示当前条目的备用信息。 */
    @Test fun detailLoadsAndChangesServerWithoutVerifierFailure() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val repository = MoviePilotRepository.shared(context)
        var server by mutableStateOf("测试媒体库一")
        compose.setContent {
            MoviePilotTheme(NativeAppearanceStore(null)) {
                MediaServerDetailScreen(
                    itemId = "",
                    server = server,
                    fallbackTitle = "测试影片",
                    repository = repository,
                    onBack = {},
                    onPlayMedia = {},
                    onSearchResource = {},
                    onOpenMedia = {},
                    onOpenServerDetail = { _, _, _, _ -> },
                    onOpenPerson = {},
                )
            }
        }
        compose.onNodeWithText("测试媒体库一").assertIsDisplayed()
        compose.runOnIdle { server = "测试媒体库二" }
        compose.onNodeWithText("测试媒体库二").assertIsDisplayed()
        compose.onNodeWithText("测试影片").assertIsDisplayed()
    }

    /** 冷补全仍在等待时应显示媒体库标题和播放按钮，放行后补出片名 Logo。 */
    @Test fun firstFrameDoesNotWaitForMetadata() = verifyProgressiveDetail(metadataStatus = 200)

    /** 元数据服务报错时保留已展示的媒体库详情与播放按钮。 */
    @Test fun metadataFailureKeepsTheLibraryDetail() = verifyProgressiveDetail(metadataStatus = 503)

    /** 切换条目后，旧条目的补全结果不可覆盖当前条目。 */
    @Test fun lateMetadataCannotReplaceAnotherItem() = verifyProgressiveDetail(metadataStatus = 200, switchItem = true)

    /** 使用真实登录和网络请求，只有断言首屏成功后才放行元数据。 */
    private fun verifyProgressiveDetail(metadataStatus: Int, switchItem: Boolean = false) {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val repository = MoviePilotRepository(context)
        MediaDetailFixture(metadataStatus).use { api ->
            try {
                runBlocking {
                    val url = repository.connectServer(api.baseUrl).getOrThrow()
                    assertTrue(repository.login(url, "tester", "fixture-password") is LoginOutcome.Success)
                }
                var itemId by mutableStateOf("first")
                compose.setContent {
                    MoviePilotTheme(NativeAppearanceStore(null)) {
                        MediaServerDetailScreen(
                            itemId = itemId,
                            server = "Jellyfin",
                            fallbackTitle = "导航备用标题",
                            repository = repository,
                            onBack = {},
                            onPlayMedia = {},
                            onSearchResource = {},
                            onOpenMedia = {},
                            onOpenServerDetail = { _, _, _, _ -> },
                            onOpenPerson = {},
                        )
                    }
                }
                assertTrue("等待首个条目的补全请求", api.metadataStarted.await(10, TimeUnit.SECONDS))
                compose.waitUntil(5_000) { compose.onNodeWithText("媒体库电影").isDisplayed() }
                compose.onNodeWithText("立即播放").assertIsDisplayed().assertIsEnabled()
                assertTrue("补全阻塞期间已请求媒体库海报", api.posterRequested.await(5, TimeUnit.SECONDS))
                assertEquals("补全返回前还未请求片名 Logo", 1L, api.logoRequested.count)
                if (switchItem) {
                    compose.runOnIdle { itemId = "second" }
                    compose.waitUntil(5_000) { compose.onNodeWithText("另一部电影").isDisplayed() }
                }
                api.releaseMetadata.countDown()
                assertTrue("等待旧请求从回环服务返回", api.metadataResponded.await(5, TimeUnit.SECONDS))
                assertTrue("等待页面处理入库查询", api.libraryChecked.await(5, TimeUnit.SECONDS))
                if (switchItem) {
                    compose.onNodeWithText("另一部电影").assertIsDisplayed()
                    compose.onNodeWithContentDescription("媒体库电影").assertDoesNotExist()
                } else if (metadataStatus == 200) {
                    compose.waitUntil(5_000) { api.logoRequested.count == 0L }
                    compose.waitUntil(5_000) { !compose.onNodeWithText("媒体库电影").isDisplayed() }
                } else {
                    compose.onNodeWithText("媒体库电影").assertIsDisplayed()
                    assertEquals(1L, api.logoRequested.count)
                }
                compose.onNodeWithText("立即播放").assertIsDisplayed().assertIsEnabled()
                assertEquals(1, api.detailRequests.get())
                assertEquals("跳过补全时不能读取旧条目的入库状态", if (switchItem) "另一部电影" else "媒体库电影", api.checkedTitle)
            } finally {
                api.releaseMetadata.countDown()
                repository.logout()
            }
        }
    }
}

/** 在设备回环端口模拟 Jellyfin 详情与 MoviePilot 外部资料接口。 */
private class MediaDetailFixture(metadataStatus: Int) : AutoCloseable {
    private val server = MockWebServer()
    val baseUrl get() = "http://127.0.0.1:" + server.port
    val metadataStarted = CountDownLatch(1)
    val releaseMetadata = CountDownLatch(1)
    val metadataResponded = CountDownLatch(1)
    val libraryChecked = CountDownLatch(1)
    val posterRequested = CountDownLatch(1)
    val logoRequested = CountDownLatch(1)
    val detailRequests = AtomicInteger()
    @Volatile var checkedTitle: String? = null
        private set

    init {
        server.dispatcher = object : Dispatcher() {
            /** 只阻塞首个条目的外部资料请求，其余请求可立即完成。 */
            override fun dispatch(request: RecordedRequest): MockResponse {
                val url = requireNotNull(request.requestUrl)
                return when (url.encodedPath.removePrefix("/api/v1")) {
                    "/login/access-token" -> json("""{"access_token":"fixture","user_name":"tester","user_id":7,"super_user":true,"permissions":{}}""")
                    "/user/current" -> json("""{"id":7,"name":"tester","is_superuser":true,"permissions":{}}""")
                    "/mediaserver/detail" -> {
                        val first = url.queryParameter("itemid") == "first"
                        if (first) detailRequests.incrementAndGet()
                        val id = if (first) "first" else "second"
                        val title = if (first) "媒体库电影" else "另一部电影"
                        val tmdb = if (first) ",\"tmdb_id\":721686" else ""
                        json("""{"item_id":"$id","server":"Jellyfin","server_type":"jellyfin","item_type":"Movie","title":"$title","can_play":true,"rating":7.8,"poster":"/api/v1/fixture/poster.png"$tmdb}""")
                    }
                    "/media/721686" -> {
                        metadataStarted.countDown()
                        if (!releaseMetadata.await(20, TimeUnit.SECONDS)) return json("{}", 504)
                        json("""{"imdb_id":"tt1234567","douban_id":"1234567","logo_path":"/api/v1/fixture/logo.png"}""", metadataStatus).also { metadataResponded.countDown() }
                    }
                    "/fixture/poster.png" -> image(posterRequested)
                    "/fixture/logo.png" -> image(logoRequested)
                    "/media/status" -> {
                        checkedTitle = org.json.JSONArray(request.body.readUtf8()).getJSONObject(0).getString("title")
                        libraryChecked.countDown()
                        json("[]")
                    }
                    else -> json("{}", 404)
                }
            }
        }
        server.start(InetAddress.getByName("127.0.0.1"), 0)
    }

    /** 返回一个可解码的合成像素，并记录图片请求已到达。 */
    private fun image(requested: CountDownLatch): MockResponse {
        val png = android.util.Base64.decode(
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMwU6sEAAFrANY5DAjVAAAAAElFTkSuQmCC",
            android.util.Base64.DEFAULT,
        )
        requested.countDown()
        return MockResponse().setHeader("Content-Type", "image/png").setBody(Buffer().write(png))
    }

    /** 构造回环协议使用的 JSON 响应。 */
    private fun json(body: String, status: Int = 200): MockResponse =
        MockResponse().setResponseCode(status).setHeader("Content-Type", "application/json").setBody(body)

    /** 放行请求并关闭本案例的回环服务。 */
    override fun close() {
        releaseMetadata.countDown()
        server.shutdown()
    }
}
