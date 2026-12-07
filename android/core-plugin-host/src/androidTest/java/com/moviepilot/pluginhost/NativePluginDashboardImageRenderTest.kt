package com.moviepilot.pluginhost

import android.graphics.drawable.BitmapDrawable
import android.util.Base64
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.width
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsEqualTo
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.compose.ui.graphics.toPixelMap
import androidx.test.platform.app.InstrumentationRegistry
import coil.Coil
import coil.ImageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/** 执行实际数据页 Composable 和 Coil；未连接实例，测试资产仅本地合成 PNG。 */
class NativePluginDashboardImageRenderTest {
    @get:Rule val compose = createComposeRule()
    private lateinit var loader: ImageLoader
    private val imageLoads = AtomicInteger()
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    private fun fixture(id: String): JsonObject {
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        val suite = assets.open("aliyunbalance-synthetic.json").bufferedReader().use {
            Json.parseToJsonElement(it.readText()).jsonObject
        }
        return suite["cases"]!!.jsonArray.map { it.jsonObject }
            .first { (it["id"] as JsonPrimitive).content == id }["payload"]!!.jsonObject
    }

    private fun imageSource(): String {
        val node = fixture("head-vbtn-vimg-normal")["elements"]!!.jsonArray[0].jsonObject
            .vuetifyChildren()[0].jsonObject.vuetifyChildren()[0].jsonObject
        return (node["props"]!!.jsonObject["src"] as JsonPrimitive).content
    }

    /** 以同一 PNG 字节测试 Coil 解码，data URI 到字节的转换限定于测试本身，不伪装生产网络验证。 */
    @Before fun installLocalImageLoader() {
        imageLoads.set(0)
        loader = ImageLoader.Builder(context).eventListenerFactory {
            object : coil.EventListener {
                override fun onSuccess(request: ImageRequest, result: SuccessResult) {
                    imageLoads.incrementAndGet()
                }
            }
        }.crossfade(false).build()
        Coil.setImageLoader(loader)
    }

    @After fun resetImageLoader() {
        Coil.reset()
        loader.shutdown()
    }

    private fun show(raw: String, onAction: (suspend (String, String, String?) -> Pair<Boolean, String>)? = null) {
        compose.setContent {
            MoviePilotTheme(NativeAppearanceStore(null)) {
                Box(Modifier.fillMaxSize()) {
                    NativePluginDataPageView(
                        rawPageJson = raw,
                        resolveImageUrl = { it },
                        onTriggerAction = onAction,
                        scrollable = false,
                        modifier = Modifier.width(320.dp),
                    )
                }
            }
        }
    }

    /** 真实 VBtn→VImg 必须显示宽图且不显示 tooltip 文本，最终像素不能只是失败占位。 */
    @Test fun aliyunVbtnImageIsVisibleAtRequestedSize() {
        // 模块测试独立于 MainActivity，全局 Coil 先注册与应用同等的 data URI 入口。
        val bytes = Base64.decode(imageSource().substringAfter(','), Base64.DEFAULT)
        loader.shutdown()
        loader = ImageLoader.Builder(context).components {
            add(coil.fetch.Fetcher.Factory<String> { data, options, _ ->
                if (!data.startsWith("data:image/")) null else object : coil.fetch.Fetcher {
                    override suspend fun fetch(): coil.fetch.FetchResult = coil.fetch.SourceResult(
                        coil.decode.ImageSource(okio.Buffer().write(Base64.decode(data.substringAfter(','), Base64.DEFAULT)), options.context),
                        "image/png", coil.decode.DataSource.MEMORY,
                    )
                }
            })
        }.eventListenerFactory {
            object : coil.EventListener {
                override fun onSuccess(request: ImageRequest, result: SuccessResult) { imageLoads.incrementAndGet() }
            }
        }.crossfade(false).build()
        Coil.setImageLoader(loader)
        val decoded = runBlocking { loader.execute(ImageRequest.Builder(context).data(bytes).allowHardware(false).build()) }
        assertTrue(decoded is SuccessResult)
        assertEquals(604, ((decoded as SuccessResult).drawable as BitmapDrawable).bitmap.width)
        assertEquals(166, (decoded.drawable as BitmapDrawable).bitmap.height)
        val beforeRender = imageLoads.get()
        show(fixture("head-vbtn-vimg-normal").toString())
        compose.waitUntil(5_000) { imageLoads.get() > beforeRender }
        compose.onNodeWithContentDescription("阿里云", useUnmergedTree = true)
            .assertIsDisplayed().assertWidthIsEqualTo(120.dp).assertHeightIsEqualTo(33.dp)
        compose.onNodeWithText("在新标签页打开插件详情").assertDoesNotExist()
        compose.onNodeWithContentDescription("图片加载失败").assertDoesNotExist()
        val pixels = compose.onNodeWithContentDescription("阿里云", useUnmergedTree = true).captureToImage().toPixelMap()
        val center = pixels[pixels.width / 2, pixels.height / 2]
        assertTrue(center.red > 0.8f && center.green > 0.8f && center.blue > 0.8f)
    }

    /** 图片 API 按钮仍只在点击时调用一次，不能因组合/图片加载触发动作。 */
    @Test fun richButtonPreservesClickOnlyAction() {
        val calls = AtomicInteger()
        val raw = """{"elements":[{"component":"VBtn","props":{"api":"plugin/test/action","method":"POST","title":"不应显示"},"content":[{"component":"img","props":{"src":"invalid-source","width":120,"height":33,"alt":"动作图片"}}]}]}"""
        show(raw) { api, method, _ ->
            assertEquals("plugin/test/action", api)
            assertEquals("POST", method)
            calls.incrementAndGet()
            true to "完成"
        }
        compose.onNodeWithContentDescription("图片加载失败", useUnmergedTree = true).assertIsDisplayed()
        compose.runOnIdle { assertEquals(0, calls.get()) }
        compose.onNode(hasClickAction()).performClick()
        compose.waitUntil(5_000) { calls.get() == 1 }
        compose.onNodeWithText("不应显示").assertDoesNotExist()
    }
}
