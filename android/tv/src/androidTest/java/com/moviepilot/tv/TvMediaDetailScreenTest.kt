package com.moviepilot.tv

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.isDisplayed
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
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 验证电视详情的首屏操作与外部网络请求相互独立。 */
@RunWith(AndroidJUnit4::class)
class TvMediaDetailScreenTest {
    @get:Rule val compose = createComposeRule()

    /** 外部资料阻塞时电影可播放，换片后保留新条目。 */
    @Test fun movieIsPlayableBeforeExternalMetadata() = verifyProgressiveDetail(series = false)

    /** 外部资料阻塞时仍可浏览分季，外部服务报错也保留详情。 */
    @Test fun seasonsAreAvailableBeforeExternalMetadata() = verifyProgressiveDetail(series = true)

    /** 回环服务只在确认媒体库操作可用后放行外部请求。 */
    private fun verifyProgressiveDetail(series: Boolean) {
        val repository = MoviePilotRepository(InstrumentationRegistry.getInstrumentation().targetContext)
        val metadataStarted = CountDownLatch(1)
        val releaseMetadata = CountDownLatch(1)
        val metadataResponded = CountDownLatch(1)
        MockWebServer().use { api ->
            api.dispatcher = object : Dispatcher() {
                /** 媒体库正常返回，外部接口阻塞后返回错误。 */
                override fun dispatch(request: RecordedRequest): MockResponse {
                    val url = requireNotNull(request.requestUrl)
                    return when (url.encodedPath.removePrefix("/api/v1")) {
                        "/login/access-token" -> json("""{"access_token":"fixture","user_name":"tester","user_id":7,"super_user":true,"permissions":{}}""")
                        "/user/current" -> json("""{"id":7,"name":"tester","is_superuser":true,"permissions":{}}""")
                        "/mediaserver/detail" -> if (url.queryParameter("itemid") == "first") {
                            val kind = if (series) "Series" else "Movie"
                            json("""{"item_id":"first","server":"Jellyfin","item_type":"$kind","title":"媒体库作品","tmdb_id":721686,"can_play":true}""")
                        } else {
                            json("""{"item_id":"second","server":"Jellyfin","item_type":"Movie","title":"另一部电影","can_play":true}""")
                        }
                        "/mediaserver/seasons" -> json("""[{"item_id":"season-1","item_type":"Season","title":"第一季","season_number":1}]""")
                        "/mediaserver/episodes" -> json("""[{"item_id":"ep-1","item_type":"Episode","title":"第一集","season_number":1,"episode_number":1,"can_play":true}]""")
                        "/media/721686" -> {
                            metadataStarted.countDown()
                            if (!releaseMetadata.await(20, TimeUnit.SECONDS)) return json("{}", 504)
                            json("{}", 503).also { metadataResponded.countDown() }
                        }
                        else -> json("{}", 404)
                    }
                }
            }
            api.start(InetAddress.getByName("127.0.0.1"), 0)
            try {
                runBlocking {
                    val url = repository.connectServer("http://127.0.0.1:" + api.port).getOrThrow()
                    assertTrue(repository.login(url, "tester", "fixture-password") is LoginOutcome.Success)
                }
                var itemId by mutableStateOf("first")
                compose.setContent {
                    MoviePilotTheme(NativeAppearanceStore(null)) {
                        TvMediaDetailScreen(
                            repository = repository, itemId = itemId, server = "Jellyfin", fallbackMedia = null,
                            onBackdropChanged = {}, onBack = {}, onOpenServerItem = { _, _, _, _ -> },
                            onOpenMedia = {}, onPlayServerItem = { _, _, _, _, _, _ -> },
                        )
                    }
                }
                assertTrue("等待外部资料请求", metadataStarted.await(10, TimeUnit.SECONDS))
                val action = if (series) "播放 E01" else "立即播放"
                compose.waitUntil(5_000) { compose.onNodeWithText(action).isDisplayed() }
                compose.onNodeWithText("媒体库作品").assertIsDisplayed()
                compose.onNodeWithText(action).assertIsEnabled()
                if (series) {
                    compose.onNodeWithText("分集 · 第 1 季").assertIsDisplayed()
                } else {
                    compose.runOnIdle { itemId = "second" }
                    compose.waitUntil(5_000) { compose.onNodeWithText("另一部电影").isDisplayed() }
                }
                releaseMetadata.countDown()
                assertTrue("等待外部资料返回错误", metadataResponded.await(5, TimeUnit.SECONDS))
                compose.onNodeWithText(if (series) "媒体库作品" else "另一部电影").assertIsDisplayed()
                compose.onNodeWithText(action).assertIsEnabled()
            } finally {
                releaseMetadata.countDown()
                repository.logout()
            }
        }
    }

    /** 构造回环接口使用的 JSON 响应。 */
    private fun json(body: String, status: Int = 200): MockResponse =
        MockResponse().setResponseCode(status).setHeader("Content-Type", "application/json").setBody(body)
}
