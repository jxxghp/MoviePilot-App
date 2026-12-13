package com.moviepilot.feature.subscribe

import android.graphics.Bitmap
import android.graphics.drawable.BitmapDrawable
import android.os.Build
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.graphics.drawable.toBitmap
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import coil.size.Precision
import coil.size.Scale
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAsyncImage
import com.moviepilot.rustbridge.SubscribeItemDto
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.cos
import kotlin.math.sin

private val WebBackdropEasing = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)
private val WebWindowFallback = Color(0xFF17181C)
private val WebMobileScrim = Color(0xFF0D0E11)

/** 进程内海报主色 LRU 缓存（按 ImageLoader 实例 + URL 隔离，滚动复用零重复采样且测试互不串色）。 */
private object SubscriptionPosterToneCache {
    private const val MaxEntries = 256
    private val cache = object : LinkedHashMap<String, SubscriptionPosterTone>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, SubscriptionPosterTone>?): Boolean =
            size > MaxEntries
    }

    @Synchronized
    fun get(key: String): SubscriptionPosterTone? = cache[key]

    @Synchronized
    fun put(key: String, tone: SubscriptionPosterTone) {
        cache[key] = tone
    }
}

/**
 * 原生海报行卡专用影院暗卡背景：深浅主题统一保留海报主色底与右侧横版画窗（不盖浅色白雾），
 * 强化同色暗影与底部/右上角保护层以托住高密度徽标、进度条与上线时间胶囊，
 * 无独立横版剧照回退竖版海报时自动氛围化柔焦避免左右同图套娃。
 */
@Composable
internal fun SubscriptionRowBackdrop(sub: SubscribeItemDto, modifier: Modifier = Modifier) {
    val imageUrl = subscriptionArtworkCandidates(sub).firstOrNull()
    val toneImageUrl = subscriptionToneImageUrl(sub)
    val isPosterFallback = subscriptionUsesPosterFallbackAsBackdrop(sub)
    key(sub.id, imageUrl, toneImageUrl, isPosterFallback) {
        SubscriptionBackdropLayers(
            imageUrl = imageUrl,
            toneImageUrl = toneImageUrl,
            mediaType = sub.type,
            paused = sub.state == "S",
            phone = false,
            enhancedRow = true,
            isPosterFallback = isPosterFallback,
            modifier = modifier,
        )
    }
}

/** 网页两种背景绘制：保留供 Web v3 像素合同回归校验。 */
@Composable
internal fun SubscriptionCardBackdrop(sub: SubscribeItemDto, phone: Boolean, modifier: Modifier = Modifier) {
    val imageUrl = subscriptionArtworkCandidates(sub).firstOrNull()
    val toneImageUrl = subscriptionToneImageUrl(sub)
    // 身份和图片一起隔离加载、错误与动画，避免列表复用或同 URL 不同订阅继承旧回调。
    key(sub.id, imageUrl, toneImageUrl, phone) {
        SubscriptionBackdropLayers(
            imageUrl = imageUrl,
            toneImageUrl = toneImageUrl,
            mediaType = sub.type,
            paused = sub.state == "S",
            phone = phone,
            enhancedRow = false,
            isPosterFallback = false,
            modifier = modifier,
        )
    }
}

@Composable
private fun SubscriptionBackdropLayers(
    imageUrl: String?,
    toneImageUrl: String?,
    mediaType: String,
    paused: Boolean,
    phone: Boolean,
    enhancedRow: Boolean,
    isPosterFallback: Boolean,
    modifier: Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    var unavailable by remember { mutableStateOf(imageUrl == null) }
    var imageLoaded by remember { mutableStateOf(false) }
    val imageAlpha by animateFloatAsState(
        targetValue = if (imageLoaded) 1f else 0f,
        animationSpec = tween(SubscriptionBackdropSpec.fadeMillis, easing = WebBackdropEasing),
        label = "subscribe-web-backdrop-fade",
    )
    val posterTone = rememberSubscriptionPosterTone(if (phone) null else toneImageUrl)
    val effectiveSaturation = posterTone?.let {
        val base = it.saturation / 100f
        if (enhancedRow && paused) base * SubscriptionBackdropSpec.rowPausedToneSaturationFactor else base
    }
    val toneColor = if (posterTone != null && effectiveSaturation != null) {
        Color.hsl(posterTone.hue.toFloat(), effectiveSaturation, SubscriptionBackdropSpec.toneLightness)
    } else WebWindowFallback
    val baseColor by animateColorAsState(
        targetValue = if (imageLoaded) toneColor else WebWindowFallback,
        animationSpec = tween(SubscriptionBackdropSpec.fadeMillis, easing = WebBackdropEasing),
        label = "subscribe-web-poster-tone",
    )
    // 全局 Coil 默认还有一次 crossfade；这里禁用它，只保留与遮罩同步的网页淡入。
    val request = remember(context, imageUrl) {
        ImageRequest.Builder(context).data(imageUrl).crossfade(false).build()
    }
    val imageColorFilter = remember(paused, phone, enhancedRow) {
        when {
            phone && paused -> colorScaleFilter(saturation = 0.58f * 0.58f, brightness = 0.84f)
            enhancedRow && paused -> colorScaleFilter(
                saturation = SubscriptionBackdropSpec.rowPausedSaturation,
                brightness = SubscriptionBackdropSpec.rowPausedBrightness,
            )
            enhancedRow -> colorScaleFilter(
                saturation = SubscriptionBackdropSpec.rowImageSaturation,
                brightness = SubscriptionBackdropSpec.rowImageBrightness,
            )
            else -> null
        }
    }
    val canHardwareBlur = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
    Box(
        modifier.background(
            if (phone) {
                if (colors.isDark) WebWindowFallback else Color(0xFF334155)
            } else baseColor,
        ),
    ) {
        if (unavailable) {
            SubscriptionBackdropPlaceholder(mediaType, phone, colors.isDark, paused, Modifier.fillMaxSize())
        } else if (phone) {
            NativeAsyncImage(
                model = request,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                alignment = Alignment.TopCenter,
                alpha = imageAlpha,
                colorFilter = imageColorFilter,
                onSuccess = { imageLoaded = true },
                onError = { unavailable = true; imageLoaded = false },
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            val imageModifier = Modifier.fillMaxSize().then(
                if (enhancedRow && isPosterFallback && canHardwareBlur) {
                    Modifier
                        .scale(SubscriptionBackdropSpec.rowFallbackScale)
                        .blur(SubscriptionBackdropSpec.rowFallbackBlurDp.dp)
                } else Modifier,
            )
            // 同色暗影先压暗图片，然后整组使用 alpha 蒙版；不能用整卡黑色渐变代替。
            Box(
                Modifier.align(Alignment.TopEnd).fillMaxHeight()
                    .fillMaxWidth(1f - SubscriptionBackdropSpec.windowStart)
                    .graphicsLayer {
                        alpha = imageAlpha
                        compositingStrategy = CompositingStrategy.Offscreen
                    }
                    .webWindowMask(),
            ) {
                NativeAsyncImage(
                    model = request,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    alignment = Alignment.TopCenter,
                    colorFilter = imageColorFilter,
                    onSuccess = { imageLoaded = true },
                    onError = { unavailable = true; imageLoaded = false },
                    modifier = imageModifier,
                )
                if (enhancedRow && isPosterFallback) {
                    val veilAlpha = if (canHardwareBlur) {
                        SubscriptionBackdropSpec.rowFallbackExtraShadeAlpha
                    } else {
                        SubscriptionBackdropSpec.rowFallbackExtraShadeAlphaLegacy
                    }
                    Box(Modifier.fillMaxSize().background(toneColor.copy(alpha = veilAlpha)))
                }
                Box(Modifier.fillMaxSize().webWindowShade(toneColor, enhancedRow))
            }
        }
        // 无图时手机仍有网页整幅双渐变；宽屏占位自身有独立底色，不显示右上角光影。
        if (phone || !unavailable) {
            Box(
                Modifier.fillMaxSize()
                    .graphicsLayer { alpha = if (phone && unavailable) 1f else imageAlpha }
                    .webBackdropScrim(phone, enhancedRow),
            )
        }
    }
}

private fun colorScaleFilter(saturation: Float, brightness: Float): ColorFilter =
    ColorFilter.colorMatrix(ColorMatrix().apply {
        setToSaturation(saturation)
        for (index in 0 until 15) if (index % 5 < 3) values[index] *= brightness
    })

/** 只在宽屏采样竖版海报；复用带同源鉴权限制的全局 Coil，并缓存主色避免列表滚动重复解码。 */
@Composable
private fun rememberSubscriptionPosterTone(imageUrl: String?): SubscriptionPosterTone? {
    val context = LocalContext.current
    val cacheKey = remember(context, imageUrl) {
        imageUrl?.let { "${System.identityHashCode(context.imageLoader)}|$it" }
    }
    var tone by remember(cacheKey) {
        mutableStateOf(cacheKey?.let { SubscriptionPosterToneCache.get(it) })
    }
    LaunchedEffect(cacheKey, imageUrl, context) {
        if (imageUrl == null || cacheKey == null) return@LaunchedEffect
        val cached = SubscriptionPosterToneCache.get(cacheKey)
        if (cached != null) {
            tone = cached
            return@LaunchedEffect
        }
        val sampled = try {
            withTimeoutOrNull(4_000L) {
                val request = ImageRequest.Builder(context)
                    .data(imageUrl).size(24, 36).scale(Scale.FILL).precision(Precision.EXACT)
                    .allowHardware(false).allowRgb565(false).bitmapConfig(Bitmap.Config.ARGB_8888)
                    .crossfade(false).build()
                val result = context.imageLoader.execute(request) as? SuccessResult ?: return@withTimeoutOrNull null
                currentCoroutineContext().ensureActive()
                withContext(Dispatchers.Default) {
                    val sample = result.drawable.toBitmap(24, 36, Bitmap.Config.ARGB_8888)
                    try {
                        val pixels = IntArray(24 * 36)
                        sample.getPixels(pixels, 0, 24, 0, 0, 24, 36)
                        subscriptionPosterToneFromArgb(pixels)
                    } finally {
                        if (sample !== (result.drawable as? BitmapDrawable)?.bitmap) sample.recycle()
                    }
                }
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            null // 图片失败或不可采样时回到中性深色，不阻塞订阅卡片。
        }
        currentCoroutineContext().ensureActive()
        if (sampled != null) {
            SubscriptionPosterToneCache.put(cacheKey, sampled)
        }
        tone = sampled
    }
    return tone
}

private fun List<SubscriptionGradientStop>.colors(color: Color): Array<Pair<Float, Color>> =
    map { it.position to color.copy(alpha = it.alpha) }.toTypedArray()

private fun Modifier.webWindowMask(): Modifier = drawWithCache {
    val mask = Brush.horizontalGradient(*SubscriptionBackdropSpec.windowMask.colors(Color.Black))
    onDrawWithContent {
        drawContent()
        drawRect(mask, blendMode = BlendMode.DstIn)
    }
}

private fun Modifier.webWindowShade(color: Color, enhancedRow: Boolean): Modifier = drawWithCache {
    val stops = if (enhancedRow) SubscriptionBackdropSpec.rowWindowShade else SubscriptionBackdropSpec.windowShade
    val shade = Brush.horizontalGradient(*stops.colors(color))
    onDrawBehind { drawRect(shade) }
}

private fun Modifier.webBackdropScrim(phone: Boolean, enhancedRow: Boolean): Modifier = drawWithCache {
    val top = Brush.verticalGradient(*SubscriptionBackdropSpec.mobileTop.colors(WebMobileScrim))
    val bottom = Brush.verticalGradient(
        *(when {
            phone -> SubscriptionBackdropSpec.mobileBottom.colors(WebMobileScrim)
            enhancedRow -> SubscriptionBackdropSpec.rowWindowBottom.colors(Color.Black)
            else -> SubscriptionBackdropSpec.windowBottom.colors(Color.Black)
        }),
    )
    val cornerAlpha = if (enhancedRow) SubscriptionBackdropSpec.rowCornerAlpha else 0.5f
    val corner = Brush.radialGradient(
        0f to Color.Black.copy(alpha = cornerAlpha), 1f to Color.Transparent,
        center = Offset.Zero, radius = 1f,
    )
    val radiusX = (if (enhancedRow) SubscriptionBackdropSpec.rowCornerRadiusX else SubscriptionBackdropSpec.cornerRadiusX).dp.toPx()
    val radiusY = (if (enhancedRow) SubscriptionBackdropSpec.rowCornerRadiusY else SubscriptionBackdropSpec.cornerRadiusY).dp.toPx()
    onDrawBehind {
        drawRect(bottom)
        if (phone) {
            drawRect(top)
        } else {
            // CSS radial-gradient 椭圆暗角，保护右上角菜单或状态胶囊。
            withTransform({
                translate(size.width, 0f)
                scale(radiusX, radiusY, pivot = Offset.Zero)
            }) {
                drawCircle(corner, radius = 1f, center = Offset.Zero)
            }
        }
    }
}

/** 无图及加载失败使用网页媒体占位；手机颜色随深浅主题变化，保持压图白字对比度。 */
@Composable
private fun SubscriptionBackdropPlaceholder(
    mediaType: String,
    phone: Boolean,
    dark: Boolean,
    paused: Boolean,
    modifier: Modifier,
) {
    val icon = when (mediaType) {
        "音乐" -> Icons.Rounded.MusicNote
        "电视剧" -> Icons.Rounded.Tv
        else -> Icons.Rounded.Movie
    }
    val start = if (!phone) Color(0xFF1F2937) else if (dark) Color(0xFF22242B) else Color(0xFF475569)
    val end = if (!phone) Color(0xFF1F2937) else if (dark) Color(0xFF121317) else Color(0xFF283548)
    fun pausedColor(color: Color): Color {
        if (!phone || !paused) return color
        val gray = color.red * 0.2126f + color.green * 0.7152f + color.blue * 0.0722f
        val saturation = 0.58f * 0.58f
        return Color(
            red = (gray + saturation * (color.red - gray)) * 0.84f,
            green = (gray + saturation * (color.green - gray)) * 0.84f,
            blue = (gray + saturation * (color.blue - gray)) * 0.84f,
            alpha = color.alpha,
        )
    }
    Box(
        modifier.drawWithCache {
            // CSS 145deg 的渐变线按照盒子的投影长度计算，而不是简单的左上到右下对角线。
            val radians = Math.toRadians(145.0)
            val dx = sin(radians).toFloat()
            val dy = -cos(radians).toFloat()
            val length = kotlin.math.abs(size.width * dx) + kotlin.math.abs(size.height * dy)
            val halfLine = Offset(dx * length / 2, dy * length / 2)
            val midpoint = Offset(size.width / 2f, size.height / 2f)
            val gradient = Brush.linearGradient(
                listOf(pausedColor(start), pausedColor(end)), start = midpoint - halfLine, end = midpoint + halfLine,
            )
            onDrawBehind { drawRect(gradient) }
        },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon, contentDescription = null,
            tint = pausedColor(Color(0xFFF8FAFC)).copy(alpha = 0.32f),
            modifier = Modifier.size(if (phone) 42.dp else 64.dp),
        )
        Box(
            Modifier.fillMaxSize().background(
                Brush.verticalGradient(
                    listOf(pausedColor(Color(0xFF1F2937)).copy(alpha = 0.47f), pausedColor(Color(0xFF1F2937))),
                ),
            ),
        )
    }
}
