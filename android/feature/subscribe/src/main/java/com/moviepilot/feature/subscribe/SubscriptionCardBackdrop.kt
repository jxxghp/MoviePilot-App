package com.moviepilot.feature.subscribe

import android.graphics.Bitmap
import android.graphics.drawable.BitmapDrawable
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
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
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

/**
 * 原生海报行卡专用背景。按卡片形态而非屏幕宽度选择网页的左右画窗，
 * 不给内容施加比例或高度约束；浅色主题只保留旧深色文字所需的可读性底色。
 */
@Composable
internal fun SubscriptionRowBackdrop(sub: SubscribeItemDto, modifier: Modifier = Modifier) {
    val dark = LocalMoviePilotColors.current.isDark
    Box(modifier) {
        SubscriptionCardBackdrop(sub = sub, phone = false, modifier = Modifier.matchParentSize())
        if (!dark) {
            Box(
                Modifier.matchParentSize().background(
                    MaterialTheme.colorScheme.surfaceContainerLow.copy(alpha = 0.80f),
                ),
            )
        }
    }
}

/** 网页两种背景绘制：手机大图分支仅供独立合同回归，原生行卡始终使用横向画窗分支。 */
@Composable
internal fun SubscriptionCardBackdrop(sub: SubscribeItemDto, phone: Boolean, modifier: Modifier = Modifier) {
    val imageUrl = subscriptionArtworkCandidates(sub).firstOrNull()
    val toneImageUrl = subscriptionToneImageUrl(sub)
    // 身份和图片一起隔离加载、错误与动画，避免列表复用或同 URL 不同订阅继承旧回调。
    key(sub.id, imageUrl, toneImageUrl, phone) {
        SubscriptionBackdropLayers(imageUrl, toneImageUrl, sub.type, sub.state == "S", phone, modifier)
    }
}

@Composable
private fun SubscriptionBackdropLayers(
    imageUrl: String?,
    toneImageUrl: String?,
    mediaType: String,
    paused: Boolean,
    phone: Boolean,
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
    val toneColor = posterTone?.let {
        Color.hsl(it.hue.toFloat(), it.saturation / 100f, SubscriptionBackdropSpec.toneLightness)
    } ?: WebWindowFallback
    val baseColor by animateColorAsState(
        targetValue = if (imageLoaded) toneColor else WebWindowFallback,
        animationSpec = tween(SubscriptionBackdropSpec.fadeMillis, easing = WebBackdropEasing),
        label = "subscribe-web-poster-tone",
    )
    // 全局 Coil 默认还有一次 crossfade；这里禁用它，只保留与遮罩同步的网页淡入。
    val request = remember(context, imageUrl) {
        ImageRequest.Builder(context).data(imageUrl).crossfade(false).build()
    }
    val pausedFilter = remember(paused, phone) {
        if (phone && paused) {
            ColorFilter.colorMatrix(ColorMatrix().apply {
                // CSS grayscale(.42) saturate(.58) brightness(.84)，两次饱和变换相乘。
                setToSaturation(0.58f * 0.58f)
                for (index in 0 until 15) if (index % 5 < 3) values[index] *= 0.84f
            })
        } else null
    }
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
                colorFilter = pausedFilter,
                onSuccess = { imageLoaded = true },
                onError = { unavailable = true; imageLoaded = false },
                modifier = Modifier.fillMaxSize(),
            )
        } else {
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
                    onSuccess = { imageLoaded = true },
                    onError = { unavailable = true; imageLoaded = false },
                    modifier = Modifier.fillMaxSize(),
                )
                Box(Modifier.fillMaxSize().webWindowShade(toneColor))
            }
        }
        // 无图时手机仍有网页整幅双渐变；宽屏占位自身有独立底色，不显示右上角光影。
        if (phone || !unavailable) {
            Box(
                Modifier.fillMaxSize()
                    .graphicsLayer { alpha = if (phone && unavailable) 1f else imageAlpha }
                    .webBackdropScrim(phone),
            )
        }
    }
}

/** 只在宽屏采样竖版海报；复用带同源鉴权限制的全局 Coil，不向外站附带实例凭据。 */
@Composable
private fun rememberSubscriptionPosterTone(imageUrl: String?): SubscriptionPosterTone? {
    val context = LocalContext.current
    var tone by remember(imageUrl) { mutableStateOf<SubscriptionPosterTone?>(null) }
    LaunchedEffect(imageUrl, context) {
        if (imageUrl == null) return@LaunchedEffect
        tone = try {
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

private fun Modifier.webWindowShade(color: Color): Modifier = drawWithCache {
    val shade = Brush.horizontalGradient(*SubscriptionBackdropSpec.windowShade.colors(color))
    onDrawBehind { drawRect(shade) }
}

private fun Modifier.webBackdropScrim(phone: Boolean): Modifier = drawWithCache {
    val top = Brush.verticalGradient(*SubscriptionBackdropSpec.mobileTop.colors(WebMobileScrim))
    val bottom = Brush.verticalGradient(
        *(if (phone) SubscriptionBackdropSpec.mobileBottom.colors(WebMobileScrim)
        else SubscriptionBackdropSpec.windowBottom.colors(Color.Black)),
    )
    val corner = Brush.radialGradient(
        0f to Color.Black.copy(alpha = 0.5f), 1f to Color.Transparent,
        center = Offset.Zero, radius = 1f,
    )
    val radiusX = SubscriptionBackdropSpec.cornerRadiusX.dp.toPx()
    val radiusY = SubscriptionBackdropSpec.cornerRadiusY.dp.toPx()
    onDrawBehind {
        drawRect(bottom)
        if (phone) {
            drawRect(top)
        } else {
            // CSS radial-gradient(70px 56px at 100% 0%) 为椭圆，不是铺满画面的圆形渐变。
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
