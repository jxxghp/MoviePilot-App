package com.moviepilot.feature.settings

import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsEqualTo
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import coil.Coil
import coil.ImageLoader
import coil.decode.DataSource
import coil.fetch.DrawableResult
import coil.fetch.Fetcher
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 使用生产作者头像组件和 Coil 的离线像素回归；所有图片由本机 Fetcher 提供，不访问 GitHub 或用户实例。 */
@RunWith(AndroidJUnit4::class)
class PluginAuthorAvatarRenderTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private lateinit var loader: ImageLoader
    private val attempts = CopyOnWriteArrayList<String>()
    private val successes = CopyOnWriteArrayList<String>()
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    /** 为公开头像地址安装本地合成色块，失败地址仅抛出受控异常。 */
    @Before fun installLocalImages() {
        loader = ImageLoader.Builder(context).components {
            add(Fetcher.Factory<Uri> { data, _, _ -> localFetcher(data.toString()) })
            add(Fetcher.Factory<String> { data, _, _ -> localFetcher(data) })
        }.eventListenerFactory {
            object : coil.EventListener {
                /** 只在 Coil 确认真正加载成功后计数。 */
                override fun onSuccess(request: ImageRequest, result: SuccessResult) {
                    successes += request.data.toString()
                }
            }
        }.crossfade(false).build()
        Coil.setImageLoader(loader)
    }

    /** 清除进程内全局加载器，避免后续测试继承合成图片。 */
    @After fun resetImages() {
        Coil.reset()
        loader.shutdown()
    }

    /** 拦截测试使用的 HTTPS 地址；未知来源立即拒绝，不允许回退公网下载器。 */
    private fun localFetcher(url: String): Fetcher = object : Fetcher {
        /** 将本机色块交给真实 AsyncImage 绘制。 */
        override suspend fun fetch(): coil.fetch.FetchResult {
            attempts += url
            if (url.contains("missing") || !url.startsWith("https://github.com/")) throw IOException("synthetic missing image")
            val color = if (url.contains("second")) Color.RED else Color.GREEN
            return DrawableResult(ColorDrawable(color), false, DataSource.MEMORY)
        }
    }

    /** 每例只渲染一个生产头像，保留可变 URL 以覆盖 LazyColumn 复用场景。 */
    private fun show(url: String?): MutableState<String?> {
        val current = mutableStateOf(url)
        compose.setContent {
            MoviePilotTheme(NativeAppearanceStore(null)) {
                PluginAuthorAvatar(current.value, Modifier.testTag("author-avatar"))
            }
        }
        return current
    }

    /** 读取实际绘制中心，而不是把占位节点存在误认为加载成功。 */
    private fun assertCenter(green: Boolean) {
        val pixels = compose.onNodeWithTag("author-avatar").captureToImage().toPixelMap()
        val pixel = pixels[pixels.width / 2, pixels.height / 2]
        assertTrue(if (green) pixel.green > 0.9f && pixel.red < 0.1f else pixel.red > 0.9f && pixel.green < 0.1f)
    }

    /** 原来固定人形图标的位置必须真正加载图片并保持 18dp 圆形占位尺寸。 */
    @Test fun authorImageLoadsIntoFixedSizeCircle() {
        val url = resolvePluginAuthorAvatarUrl("https://github.com/first", "主作者")!!
        show(url)
        compose.waitUntil(5_000) { successes.contains(url) }
        compose.onNodeWithTag("author-avatar").assertIsDisplayed().assertWidthIsEqualTo(18.dp).assertHeightIsEqualTo(18.dp)
        assertCenter(green = true)
        val pixels = compose.onNodeWithTag("author-avatar").captureToImage().toPixelMap()
        val corner = pixels[0, 0]
        assertTrue(corner.green < 0.9f || corner.alpha < 0.1f)
        assertEquals(listOf(url), attempts.toList())
    }

    /** 没有可解析作者时直接显示人物占位，不发无效请求。 */
    @Test fun missingMetadataDoesNotStartRequest() {
        show(null)
        compose.onNodeWithTag("author-avatar").assertIsDisplayed().assertWidthIsEqualTo(18.dp)
        compose.runOnIdle { assertTrue(attempts.isEmpty()) }
    }

    /** 失败后保持人物占位，不能无限重试或让整张卡片消失。 */
    @Test fun failedImageStopsAfterOneAttempt() {
        val url = "https://github.com/missing.png?size=64"
        show(url)
        compose.waitUntil(5_000) { attempts.contains(url) }
        compose.waitForIdle()
        compose.onNodeWithTag("author-avatar").assertIsDisplayed().assertHeightIsEqualTo(18.dp)
        assertTrue(successes.isEmpty())
        assertEquals(listOf(url), attempts.toList())
    }

    /** LazyColumn 复用时，前一作者失败状态不能阻止下一作者成功。 */
    @Test fun changedUrlRecoversFromPreviousError() {
        val current = show("https://github.com/missing.png?size=64")
        compose.waitUntil(5_000) { attempts.isNotEmpty() }
        compose.waitForIdle()
        val next = "https://github.com/first.png?size=64"
        compose.runOnIdle { current.value = next }
        compose.waitUntil(5_000) { successes.contains(next) }
        assertCenter(green = true)
    }

    /** 切换成功作者后实际像素必须更新，不能复用旧头像。 */
    @Test fun changedUrlReplacesPreviousAuthorsPixels() {
        val first = "https://github.com/first.png?size=64"
        val second = "https://github.com/second.png?size=64"
        val current = show(first)
        compose.waitUntil(5_000) { successes.contains(first) }
        assertCenter(green = true)
        compose.runOnIdle { current.value = second }
        compose.waitUntil(5_000) { successes.contains(second) }
        assertCenter(green = false)
    }
}
