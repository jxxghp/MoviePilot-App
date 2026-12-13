package com.moviepilot.feature.subscribe

import android.graphics.Bitmap
import android.graphics.drawable.BitmapDrawable
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PixelMap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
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
import coil.fetch.FetchResult
import coil.fetch.Fetcher
import coil.request.ErrorResult
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceMode
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.rustbridge.SubscribeItemDto
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.math.sqrt
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * 生产订阅背景的离线像素回归：真实 Compose 截图与全局 Coil 请求计数共同验收。
 * 图片仅来自保留域名下的本机 Bitmap；未知地址立即失败，绝不回退公网或私人实例。
 * 像素期望独立固定自 Web v3 CSS 1452/1468/1493/1517/1701，不调用生产绘制或取色函数。
 */
@RunWith(AndroidJUnit4::class)
class SubscriptionCardBackdropRenderTest {
    /** 使用标准测试宿主，不向产品增加验收入口或依赖大于 600dp 的真实屏幕。 */
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private lateinit var loader: ImageLoader
    private val attempts = CopyOnWriteArrayList<String>()
    private val successes = CopyOnWriteArrayList<String>()
    private val errors = CopyOnWriteArrayList<String>()
    private val phoneMode = mutableStateOf(true)
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    /** 关闭两级缓存和交叉淡入，使每一次真实 Fetch 都可计数，所有 URI/String 均被离线拦截。 */
    @Before fun installOfflineImages() {
        loader = ImageLoader.Builder(context)
            .memoryCache(null).diskCache(null).allowHardware(false).crossfade(false)
            .components {
                add(Fetcher.Factory<Uri> { data, _, _ -> offlineFetcher(data.toString()) })
                add(Fetcher.Factory<String> { data, _, _ -> offlineFetcher(data) })
            }
            .eventListenerFactory {
                object : coil.EventListener {
                    /** 仅在 Coil 确认成功后记录，不能把 Fetch 开始或节点存在当作成功。 */
                    override fun onSuccess(request: ImageRequest, result: SuccessResult) {
                        successes += request.data.toString()
                    }

                    /** 等待真正错误结果，而不是在后台请求尚未结束时截图占位。 */
                    override fun onError(request: ImageRequest, result: ErrorResult) {
                        errors += request.data.toString()
                    }
                }
            }.build()
        Coil.setImageLoader(loader)
    }

    /** 释放全局合成加载器，防止其他仪器测试继承夹具或缓存。 */
    @After fun resetOfflineImages() {
        Coil.reset()
        if (::loader.isInitialized) loader.shutdown()
    }

    /** 严格匹配白名单夹具；缺失图和任何未知来源都只抛出本机受控异常。 */
    private fun offlineFetcher(url: String): Fetcher = object : Fetcher {
        /** 交给真实 NativeAsyncImage 绘制 Bitmap，不使用 HTML 或另一套背景组件代替。 */
        override suspend fun fetch(): FetchResult {
            attempts += url
            val bitmap = when (url) {
                PartitionsUrl -> partitionBitmap()
                WhiteUrl -> solidBitmap(Color.White)
                AmberUrl -> solidBitmap(Amber)
                GreenUrl -> solidBitmap(Green)
                RedUrl -> solidBitmap(Red)
                PosterUrl -> solidBitmap(Color.Blue, width = 24, height = 36)
                else -> throw IOException("离线图片缺失或未注册；禁止网络回退")
            }
            return DrawableResult(BitmapDrawable(context.resources, bitmap), false, DataSource.MEMORY)
        }
    }

    /** 固定纵横比并限制最大宽度；窄宿主可缩小，宽屏分支由参数决定而不是设备宽度。 */
    private fun show(sub: SubscribeItemDto, phone: Boolean = true): MutableState<SubscribeItemDto> {
        val current = mutableStateOf(sub)
        phoneMode.value = phone
        val appearance = NativeAppearanceStore(null).apply {
            updateMode(NativeAppearanceMode.Dark)
            updateDynamicColorEnabled(false)
        }
        compose.setContent {
            MoviePilotTheme(appearance) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopStart) {
                    SubscriptionCardBackdrop(
                        sub = current.value,
                        phone = phoneMode.value,
                        modifier = Modifier.widthIn(max = 320.dp).fillMaxWidth()
                            .aspectRatio(16f / 9f).testTag(BackdropTag),
                    )
                }
            }
        }
        return current
    }

    /** 在异步结果送达后推进远大于 280ms 的生产动画，并等待终态重绘。 */
    private fun settle() {
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(1_000L)
        compose.waitForIdle()
    }

    /** 同时等待真实成功事件和 Compose 动画，避免误截透明淡入首帧。 */
    private fun awaitSuccess(vararg urls: String) {
        compose.waitUntil(10_000L) { successes.containsAll(urls.toList()) }
        settle()
    }

    /** 错误结果也必须送达组件并完成占位重绘。 */
    private fun awaitError(url: String) {
        compose.waitUntil(10_000L) { errors.contains(url) }
        settle()
    }

    /** 只从生产组件实际绘制节点读取像素；测试不依赖预先保存的设备截图。 */
    private fun capture(): PixelMap = compose.onNodeWithTag(BackdropTag).captureToImage().toPixelMap()

    /** 竖长分区图必须顶部对齐 cover：居中裁切、拉伸和 Fit 留白都会得到另一种实际颜色。 */
    @Test fun phoneCoverIsTopAlignedAndFillsTheCanvas() {
        show(item(PartitionsUrl))
        awaitSuccess(PartitionsUrl)
        val pixels = capture()
        assertTrue("截图保持 16:9，不取宿主屏幕尺寸", kotlin.math.abs(pixels.width / pixels.height.toFloat() - 16f / 9f) < 0.02f)
        for (y in listOf(0.12f, 0.50f, 0.85f)) {
            assertPixel(pixels, 0.20f, y, mobileExpected(Green, y), "顶部左侧绿色分区 y=$y")
            assertPixel(pixels, 0.80f, y, mobileExpected(Amber, y), "顶部右侧琥珀色分区 y=$y")
        }
        assertEquals(listOf(PartitionsUrl), attempts.toList())
    }

    /** 白图直接量化手机上下两条 CSS 渐变：中心保持通透，顶部压暗，底部更深。 */
    @Test fun phoneScrimKeepsTheMiddleClearAndDarkensBothEdges() {
        show(item(WhiteUrl))
        awaitSuccess(WhiteUrl)
        val pixels = capture()
        for (y in listOf(0.02f, 0.22f, 0.34f, 0.52f, 0.76f, 0.97f)) {
            assertPixel(pixels, 0.50f, y, mobileExpected(Color.White, y), "手机双渐变 y=$y")
        }
        val middle = pixel(pixels, 0.50f, 0.34f).red
        assertTrue("中心不能被全幅黑层压暗", middle > 0.88f)
        assertTrue("顶部角标区域必须比中心暗", pixel(pixels, 0.50f, 0.02f).red < middle - 0.18f)
        assertTrue("底部文字区域必须比中心明显更暗", pixel(pixels, 0.50f, 0.97f).red < middle - 0.50f)
        assertEquals(listOf(WhiteUrl), attempts.toList())
    }

    /** 蓝色 poster 与琥珀色 backdrop 分离：底板是 HSL(240,55%,16%)，不是剧照取色。 */
    @Test fun wideBaseUsesPosterBlueAtFixedSixteenPercentLightness() {
        show(item(AmberUrl), phone = false)
        awaitWideSuccess(AmberUrl)
        val pixels = capture()
        for (x in listOf(0.02f, 0.09f, 0.16f)) {
            assertPixel(pixels, x, 0.12f, BlueTone, "左侧 18% 不得出现剧照 x=$x")
        }
        val left = pixel(pixels, 0.09f, 0.12f)
        val lightness = (maxOf(left.red, left.green, left.blue) + minOf(left.red, left.green, left.blue)) / 2f
        assertTrue("底板固定 16% HSL 明度", kotlin.math.abs(lightness - 0.16f) < 0.012f)
        assertTrue("底板来自蓝色 poster 而非琥珀色 backdrop", left.blue > left.red + 0.15f)
        assertWideRequests(AmberUrl)
    }

    /** 蒙版和同色暗影都按右侧 82% 的局部坐标渐隐，不能错用整卡渐变或把图片直接变暗。 */
    @Test fun wideWindowStartsAtEighteenPercentAndFadesInItsOwnCoordinates() {
        show(item(AmberUrl), phone = false)
        awaitWideSuccess(AmberUrl)
        val pixels = capture()
        val y = 0.34f
        for (x in listOf(0.16f, 0.18f, 0.221f, 0.262f, 0.303f, 0.344f, 0.385f, 0.426f, 0.55f, 0.77f, 0.94f)) {
            assertPixel(pixels, x, y, wideExpected(pixels, Amber, x, y), "82% 画窗蒙版/暗影 x=$x")
        }
        assertTrue("剧照必须从左向右浮现", pixel(pixels, 0.77f, y).red > pixel(pixels, 0.262f, y).red + 0.50f)
        assertWideRequests(AmberUrl)
    }

    /** 白图验证底部黑渐变和仅限 70dp×56dp 椭圆的右上暗角，而非铺满全卡的径向阴影。 */
    @Test fun wideBottomAndTopRightScrimsMatchTheCssBounds() {
        show(item(WhiteUrl), phone = false)
        awaitWideSuccess(WhiteUrl)
        val pixels = capture()
        val points = listOf(
            0.985f to 0.02f, 0.94f to 0.12f, 0.78f to 0.02f,
            0.985f to 0.38f, 0.78f to 0.25f, 0.78f to 0.62f, 0.78f to 0.96f,
        )
        for ((x, y) in points) {
            assertPixel(pixels, x, y, wideExpected(pixels, Color.White, x, y), "宽屏暗角/底部 x=$x y=$y")
        }
        val clear = pixel(pixels, 0.78f, 0.25f).red
        assertTrue("右上角比主体暗", pixel(pixels, 0.985f, 0.02f).red < clear - 0.20f)
        assertTrue("右侧底部被黑色渐变压暗", pixel(pixels, 0.78f, 0.96f).red < clear * 0.55f)
        assertWideRequests(WhiteUrl)
    }

    /** 手机不进行 poster 取色；backdrop 错误只能请求一次，不能偷偷回退 poster 或重复重试。 */
    @Test fun failedBackdropStopsAfterOneFetchWithoutPosterFallback() {
        show(item(MissingUrl))
        awaitError(MissingUrl)
        val before = capture()
        settle()
        val after = capture()
        assertPixel(after, 0.08f, 0.12f, pixel(before, 0.08f, 0.12f), "错误占位保持稳定")
        assertTrue("错误后仍绘制不透明占位", pixel(after, 0.08f, 0.12f).alpha > 0.99f)
        assertEquals(listOf(MissingUrl), attempts.toList())
        assertEquals(listOf(MissingUrl), errors.toList())
        assertTrue("缺失图不能伪造成功事件", successes.isEmpty())
    }

    /** 无图和文本空值在手机、宽屏都不发 Coil 请求，并真正绘制媒体占位。 */
    @Test fun absentArtworkNeverStartsRequestsInEitherLayout() {
        val current = show(SubscribeItemDto(id = 42, name = "离线无图", backdrop = null, poster = null))
        settle()
        assertTrue("手机无图占位应不透明", pixel(capture(), 0.08f, 0.12f).alpha > 0.99f)
        compose.runOnIdle {
            current.value = current.value.copy(backdrop = " null ", poster = " none ")
            phoneMode.value = false
        }
        settle()
        assertPixel(capture(), 0.08f, 0.12f, Color(0xFF1F2937), "宽屏无图独立底色")
        assertTrue("无图不能产生请求", attempts.isEmpty())
        assertTrue(successes.isEmpty())
        assertTrue(errors.isEmpty())
    }

    /** 同一订阅先失败再换绿图、再换红图，错误必须清零且最终像素不能复用前一张。 */
    @Test fun changingUrlClearsErrorAndReplacesPreviouslyRenderedPixels() {
        val current = show(item(MissingUrl))
        awaitError(MissingUrl)
        val placeholder = pixel(capture(), 0.50f, 0.34f)
        compose.runOnIdle { current.value = current.value.copy(backdrop = GreenUrl) }
        awaitSuccess(GreenUrl)
        val green = capture()
        assertPixel(green, 0.50f, 0.34f, mobileExpected(Green, 0.34f), "错误后新绿图真实上屏")
        assertTrue("新图不能继续显示错误占位", colorDistance(placeholder, pixel(green, 0.50f, 0.34f)) > 0.30f)
        compose.runOnIdle { current.value = current.value.copy(backdrop = RedUrl) }
        awaitSuccess(RedUrl)
        val red = capture()
        assertPixel(red, 0.50f, 0.34f, mobileExpected(Red, 0.34f), "新红图替换旧绿图")
        assertTrue("成功切图不能复用旧像素", colorDistance(pixel(green, 0.50f, 0.34f), pixel(red, 0.50f, 0.34f)) > 0.60f)
        assertEquals(listOf(MissingUrl, GreenUrl, RedUrl), attempts.toList())
        assertEquals(listOf(GreenUrl, RedUrl), successes.toList())
        assertEquals(listOf(MissingUrl), errors.toList())
    }

    /** 生产行卡在深浅主题下均保持影院暗卡与增强右侧可读性压暗，不盖浅色白雾，也不拉伸为 16:9。 */
    @Test fun nativePosterRowUsesHorizontalWindowOnNarrowCanvasWithoutUniformDarkWash() {
        val appearance = NativeAppearanceStore(null).apply {
            updateMode(NativeAppearanceMode.Light)
            updateDynamicColorEnabled(false)
        }
        compose.setContent {
            MoviePilotTheme(appearance) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopStart) {
                    SubscriptionRowBackdrop(
                        sub = item(AmberUrl),
                        modifier = Modifier.widthIn(max = 320.dp).fillMaxWidth()
                            .height(134.dp).testTag(BackdropTag),
                    )
                }
            }
        }
        awaitWideSuccess(AmberUrl)
        val pixels = capture()
        assertPixel(pixels, 0.09f, 0.12f, BlueTone, "浅色主题仍保留海报主色影院暗底，不叠加白雾遮罩")
        assertTrue("剧照从左向右渐显", pixel(pixels, 0.80f, 0.34f).red > pixel(pixels, 0.26f, 0.34f).red + 0.18f)
        assertTrue("最右端保留同色可读性压暗", pixel(pixels, 0.94f, 0.34f).red < Amber.red * 0.80f)
        assertTrue("底部暗渐变托住时间条", pixel(pixels, 0.78f, 0.94f).red < pixel(pixels, 0.78f, 0.34f).red * 0.65f)
        val density = context.resources.displayMetrics.density
        assertTrue("背景不得自行改为 16:9 大卡", kotlin.math.abs(pixels.height / density - 134f) < 1f)
        assertWideRequests(AmberUrl)
    }

    /** 取色在 Default 调度器完成；除成功事件外还等待真实底板蓝色，避免提前截到中性色或动画中帧。 */
    private fun awaitWideSuccess(backdrop: String) {
        awaitSuccess(backdrop, PosterUrl)
        compose.waitUntil(10_000L) {
            settle()
            colorDistance(pixel(capture(), 0.08f, 0.12f), BlueTone) < 0.02f
        }
        settle()
    }

    /** 宽屏恰好一次横图和一次 poster 取色，允许二者并发而不固定先后顺序。 */
    private fun assertWideRequests(backdrop: String) {
        assertEquals(listOf(backdrop, PosterUrl).sorted(), attempts.toList().sorted())
        assertEquals(listOf(backdrop, PosterUrl).sorted(), successes.toList().sorted())
        assertTrue("宽屏成功夹具不应产生错误", errors.isEmpty())
    }

    /** 所有有图例保留独立蓝色 poster，以检测手机偷采样或错误后备用请求。 */
    private fun item(backdrop: String): SubscribeItemDto = SubscribeItemDto(
        id = 42, name = "离线合成订阅", type = "电影", state = "R", backdrop = backdrop, poster = PosterUrl,
    )

    /** 纯色 Bitmap 可被生产 toBitmap(24,36) 采样，而不依赖 ColorDrawable 的隐式尺寸。 */
    private fun solidBitmap(color: Color, width: Int = 320, height: Int = 180): Bitmap =
        Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply { eraseColor(color.toArgb()) }

    /** 顶部 240px 左绿右琥珀，其下洋红、蓝色；320×180 cover 只能看到顶部的两个分区。 */
    private fun partitionBitmap(): Bitmap {
        val pixels = IntArray(320 * 640) { index ->
            val x = index % 320
            val y = index / 320
            when {
                y < 240 && x < 160 -> Green.toArgb()
                y < 240 -> Amber.toArgb()
                y < 480 -> Color.Magenta.toArgb()
                else -> Color.Blue.toArgb()
            }
        }
        return Bitmap.createBitmap(pixels, 320, 640, Bitmap.Config.ARGB_8888)
    }

    /** 手机先绘制底部渐变再绘制顶部渐变，中心不是整卡统一透明黑层。 */
    private fun mobileExpected(source: Color, y: Float): Color {
        val bottom = alphaAt(listOf(0.22f to 0f, 0.34f to 0.04f, 0.52f to 0.22f, 0.76f to 0.58f, 1f to 0.84f), y)
        val top = alphaAt(listOf(0f to 0.38f, 0.22f to 0.12f, 0.42f to 0f), y)
        return mix(MobileScrim, mix(MobileScrim, source, bottom), top)
    }

    /** 独立 CSS 像素预言：先同色暗影、再 DstIn 蒙版、再底部和右上角黑色遮罩。 */
    private fun wideExpected(pixels: PixelMap, source: Color, x: Float, y: Float): Color {
        val actualX = ((pixels.width * x).toInt().coerceIn(0, pixels.width - 1) + 0.5f) / pixels.width
        val actualY = ((pixels.height * y).toInt().coerceIn(0, pixels.height - 1) + 0.5f) / pixels.height
        val localX = (actualX - 0.18f) / 0.82f
        val mask = alphaAt(
            listOf(0f to 0f, 0.05f to 0.10f, 0.10f to 0.32f, 0.15f to 0.60f, 0.20f to 0.84f, 0.25f to 0.96f, 0.30f to 1f),
            localX,
        )
        val shade = alphaAt(
            listOf(0f to 1f, 0.08f to 0.97f, 0.16f to 0.90f, 0.24f to 0.78f, 0.32f to 0.62f,
                0.40f to 0.45f, 0.48f to 0.28f, 0.56f to 0.14f, 0.64f to 0.05f, 0.72f to 0f),
            localX,
        )
        var color = mix(mix(BlueTone, source, shade), BlueTone, mask)
        val bottom = alphaAt(listOf(0.30f to 0f, 0.60f to 0.35f, 1f to 0.60f), actualY)
        color = mix(Color.Black, color, bottom)
        // CSS 椭圆使用 dp 半轴；由截图实际尺寸推导，窄宿主缩小后仍与生产一致。
        val density = context.resources.displayMetrics.density
        val dx = (1f - actualX) * pixels.width / density / 70f
        val dy = actualY * pixels.height / density / 56f
        val corner = 0.50f * (1f - sqrt(dx * dx + dy * dy)).coerceIn(0f, 1f)
        return mix(Color.Black, color, corner)
    }

    /** CSS 色标间线性插值，两端保持端点值，不使用生产 SubscriptionBackdropSpec 推导期望。 */
    private fun alphaAt(stops: List<Pair<Float, Float>>, position: Float): Float {
        if (position <= stops.first().first) return stops.first().second
        for (index in 1 until stops.size) {
            val (end, endAlpha) = stops[index]
            if (position <= end) {
                val (start, startAlpha) = stops[index - 1]
                return startAlpha + (endAlpha - startAlpha) * (position - start) / (end - start)
            }
        }
        return stops.last().second
    }

    /** sRGB 不透明底板上的 source-over 合成，误差只允许少量 8 位取整和采样偏移。 */
    private fun mix(foreground: Color, background: Color, alpha: Float): Color = Color(
        red = foreground.red * alpha + background.red * (1f - alpha),
        green = foreground.green * alpha + background.green * (1f - alpha),
        blue = foreground.blue * alpha + background.blue * (1f - alpha),
        alpha = 1f,
    )

    /** 归一化坐标读取实际像素，使断言不依赖设备物理像素数或显示密度。 */
    private fun pixel(pixels: PixelMap, x: Float, y: Float): Color = pixels[
        (pixels.width * x).toInt().coerceIn(0, pixels.width - 1),
        (pixels.height * y).toInt().coerceIn(0, pixels.height - 1),
    ]

    /** 逐通道最大差值，不让某个错误通道被 RGB 平均值掩盖。 */
    private fun colorDistance(first: Color, second: Color): Float = maxOf(
        kotlin.math.abs(first.red - second.red), kotlin.math.abs(first.green - second.green),
        kotlin.math.abs(first.blue - second.blue), kotlin.math.abs(first.alpha - second.alpha),
    )

    /** 约 6/255 的容差兼容 GPU 取整，但不容忍错误裁切、渐变坐标或主色来源。 */
    private fun assertPixel(pixels: PixelMap, x: Float, y: Float, expected: Color, message: String) {
        val actual = pixel(pixels, x, y)
        assertTrue("$message；期望=$expected，实际=$actual", colorDistance(actual, expected) < 0.025f)
    }

    /** 固定的公开保留域名与合成色；明度取自 CSS 而非生产算法，避免自证正确。 */
    private companion object {
        const val BackdropTag = "subscription-card-backdrop"
        const val PartitionsUrl = "https://subscribe-artwork.test/partitions.png"
        const val WhiteUrl = "https://subscribe-artwork.test/white.png"
        const val AmberUrl = "https://subscribe-artwork.test/amber.png"
        const val GreenUrl = "https://subscribe-artwork.test/green.png"
        const val RedUrl = "https://subscribe-artwork.test/red.png"
        const val PosterUrl = "https://subscribe-artwork.test/poster-blue.png"
        const val MissingUrl = "https://subscribe-artwork.test/missing.png"
        val Green = Color(0xFF20D070)
        val Amber = Color(0xFFF0B430)
        val Red = Color(0xFFEB3030)
        val MobileScrim = Color(0xFF0D0E11)
        // 纯蓝海报被网页饱和度上限 55% 限幅后，HSL(240,55%,16%) 的独立 RGB 期望。
        val BlueTone = Color(0.072f, 0.072f, 0.248f)
    }
}
