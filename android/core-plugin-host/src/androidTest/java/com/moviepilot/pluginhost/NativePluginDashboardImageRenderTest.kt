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
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.getUnclippedBoundsInRoot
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
import java.io.File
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

    /** 读取去除真实账号数据的插件结构夹具。 */
    private fun fixture(id: String): JsonObject {
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        val suite = assets.open("aliyunbalance-synthetic.json").bufferedReader().use {
            Json.parseToJsonElement(it.readText()).jsonObject
        }
        return suite["cases"]!!.jsonArray.map { it.jsonObject }
            .first { (it["id"] as JsonPrimitive).content == id }["payload"]!!.jsonObject
    }

    /** 共用本地生成的宽幅标识，避免测试依赖公网图片。 */
    private fun imageSource(): String {
        val node = fixture("head-vbtn-vimg-normal")["elements"]!!.jsonArray[0].jsonObject
            .vuetifyChildren()[0].jsonObject.vuetifyChildren()[0].jsonObject
        return (node["props"]!!.jsonObject["src"] as JsonPrimitive).content
    }

    /** 对齐 MainActivity 的 Uri 与 String 两种入口，真实运行 Coil 的映射和解码链。 */
    @Before fun installLocalImageLoader() {
        imageLoads.set(0)
        loader = ImageLoader.Builder(context).components {
            add(coil.fetch.Fetcher.Factory<android.net.Uri> { data, options, _ -> localFetcher(data.toString(), options) })
            add(coil.fetch.Fetcher.Factory<String> { data, options, _ -> localFetcher(data, options) })
        }.eventListenerFactory {
            object : coil.EventListener {
                /** 记录真实解码成功次数，避免仅凭占位或节点存在判断加载成功。 */
                override fun onSuccess(request: ImageRequest, result: SuccessResult) {
                    imageLoads.incrementAndGet()
                }
            }
        }.crossfade(false).build()
        Coil.setImageLoader(loader)
    }

    /** 释放本案例的解码器，不让全局 Coil 状态泄漏到下一案例。 */
    @After fun resetImageLoader() {
        Coil.reset()
        loader.shutdown()
    }

    /** 提供与应用相同的 Base64 解码入口；Coil 会先把 String 映射为 Uri。 */
    private fun localFetcher(data: String, options: coil.request.Options): coil.fetch.Fetcher? {
        if (!data.startsWith("data:image/")) return null
        return object : coil.fetch.Fetcher {
            /** 将合成 PNG 交给 Coil 的正式图片解码器。 */
            override suspend fun fetch(): coil.fetch.FetchResult = coil.fetch.SourceResult(
                coil.decode.ImageSource(okio.Buffer().write(Base64.decode(data.substringAfter(','), Base64.DEFAULT)), options.context),
                "image/png", coil.decode.DataSource.MEMORY,
            )
        }
    }

    /** 使用生产渲染器与主题呈现完整节点树。 */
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
        val bytes = Base64.decode(imageSource().substringAfter(','), Base64.DEFAULT)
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
        capture("aliyun-dashboard")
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

    /** 富文本和表格图片真实显示，含图片与纯文字的两行保持同一列起点。 */
    @Test fun richWrappersAndTableKeepImagesAndColumnAlignment() {
        val image = imageSource()
        show("""{"elements":[
            {"component":"a","props":{"href":"#/ignored"},"content":[{"component":"span","text":"包装说明","content":[{"component":"v-img","props":{"src":"$image","alt":"链接图片","width":120,"height":33}}]}]},
            {"component":"v-table","content":[{"component":"thead","content":[{"component":"tr","content":[{"component":"th","text":"标识"},{"component":"th","text":"名称"}]}]},
            {"component":"tbody","content":[{"component":"tr","content":[{"component":"td","content":[{"component":"img","props":{"src":"$image","alt":"表格图片","width":120,"height":33}}]},{"component":"td","text":"图片行"}]},
            {"component":"tr","content":[{"component":"td","text":"无标识"},{"component":"td","text":"文字行"}]}]}]}
        ]}""")
        compose.waitUntil(10_000) { imageLoads.get() >= 2 }
        compose.onNodeWithContentDescription("链接图片", true).assertIsDisplayed()
        compose.onNodeWithContentDescription("表格图片", true).assertIsDisplayed()
        compose.onNodeWithText("包装说明").assertIsDisplayed()
        val header = compose.onNodeWithText("名称").getUnclippedBoundsInRoot().left
        assertEquals(header, compose.onNodeWithText("图片行").getUnclippedBoundsInRoot().left)
        assertEquals(header, compose.onNodeWithText("文字行").getUnclippedBoundsInRoot().left)
        compose.onNodeWithContentDescription("图片加载失败").assertDoesNotExist()
        capture("wrappers-table")
    }

    /** 轮播 item 自带 src 与嵌套图片都呈现实际像素，滑动后保持继承的 80dp 高度。 */
    @Test fun carouselSwipesBetweenDirectAndNestedImages() {
        val image = imageSource()
        show("""{"elements":[{"component":"v-carousel","props":{"height":80},"content":[
            {"component":"v-carousel-item","props":{"src":"$image","alt":"轮播一"}},
            {"component":"VCarouselItem","content":[{"component":"VImg","props":{"src":"$image","alt":"轮播二"}}]}
        ]}]}""")
        compose.waitUntil(10_000) { imageLoads.get() > 0 }
        compose.onNodeWithContentDescription("轮播一", true).assertIsDisplayed().assertHeightIsEqualTo(80.dp)
        compose.onNodeWithContentDescription("轮播一", true).performTouchInput { swipeLeft() }
        compose.onNodeWithContentDescription("轮播二", true).assertIsDisplayed().assertHeightIsEqualTo(80.dp)
        compose.onNodeWithText("2 / 2").assertIsDisplayed()
        compose.onNodeWithContentDescription("图片加载失败").assertDoesNotExist()
        capture("carousel-second")
    }

    /** 将实际 Compose 像素保存为验收附件，供独立目视复核。 */
    private fun capture(name: String) {
        compose.waitForIdle()
        val bitmap = checkNotNull(InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot())
        File(context.getExternalFilesDir(null), "$name.png").outputStream().use {
            bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it)
        }
    }
}
