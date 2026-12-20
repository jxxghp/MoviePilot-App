package com.moviepilot.designsystem

import android.graphics.Bitmap
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import kotlin.math.atan2
import kotlin.math.cbrt
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/** 插件卡片图标提取并归一化后的 sRGB 强调色（与 Web / iOS / 鸿蒙共用同一套 OKLCH 归一化规格）。 */
data class PluginCardAccentRgb(
    val r: Int,
    val g: Int,
    val b: Int,
) {
    /** 转换为 Jetpack Compose `Color`。 */
    fun toComposeColor(): Color = Color(red = r / 255f, green = g / 255f, blue = b / 255f, alpha = 1f)

    /** 格式化为六位十六进制颜色字符串（如 `#3a8ee6`）。 */
    fun toHex(): String = String.format("#%02x%02x%02x", r.coerceIn(0, 255), g.coerceIn(0, 255), b.coerceIn(0, 255))
}

/**
 * 对齐 Web `extractDominantColor`（`selectVibrantSwatch`）与 `normalizePluginAccentColor`（OKLCH 归一化）的纯算法实现。
 */
object PluginCardAccentColor {
    private const val PALETTE_SWATCH_COUNT = 6
    private const val NEAR_WHITE_CHANNEL_THRESHOLD = 238
    private const val NEAR_BLACK_CHANNEL_THRESHOLD = 18
    private const val MIN_BRAND_CHROMA = 0.08
    private const val MIN_BRAND_SATURATION = 0.14

    private const val PLUGIN_ACCENT_MIN_LIGHTNESS = 0.48
    private const val PLUGIN_ACCENT_MAX_LIGHTNESS = 0.76
    private const val PLUGIN_ACCENT_MAX_CHROMA = 0.18
    private const val NEUTRAL_CHROMA_THRESHOLD = 0.02
    private const val GAMUT_SEARCH_ITERATIONS = 24
    private const val MIN_ALPHA_THRESHOLD = 128

    private data class Oklab(val lightness: Double, val a: Double, val b: Double)
    private data class Oklch(val lightness: Double, val chroma: Double, val hue: Double)
    private data class ColorBucket(var count: Int = 0, var sumR: Long = 0, var sumG: Long = 0, var sumB: Long = 0)

    /** 解析六位十六进制色值（兼容有无 `#` 前缀）。 */
    fun parseHex(color: String?): PluginCardAccentRgb? {
        val raw = color?.trim()?.removePrefix("#") ?: return null
        if (raw.length != 6) return null
        val value = raw.toIntOrNull(16) ?: return null
        return PluginCardAccentRgb(
            r = (value ushr 16) and 0xFF,
            g = (value ushr 8) and 0xFF,
            b = value and 0xFF,
        )
    }

    /** 解析十六进制色值并执行插件卡 OKLCH 可读性归一化。 */
    fun normalizeHex(color: String?): PluginCardAccentRgb? = parseHex(color)?.let(::normalize)

    /**
     * 从候选调色板中筛选高饱和度品牌色，排除近白圆底、近黑背景与抗锯齿中性灰边。
     * 若全部色板均为中性灰或极端明度，则返回 `null` 交由主色回退处理。
     */
    fun selectVibrantSwatch(palette: List<PluginCardAccentRgb>): PluginCardAccentRgb? {
        var bestSwatch: PluginCardAccentRgb? = null
        var bestScore = -1.0

        palette.forEachIndexed { index, swatch ->
            val r = swatch.r
            val g = swatch.g
            val b = swatch.b
            if (r > NEAR_WHITE_CHANNEL_THRESHOLD && g > NEAR_WHITE_CHANNEL_THRESHOLD && b > NEAR_WHITE_CHANNEL_THRESHOLD) {
                return@forEachIndexed
            }
            if (r < NEAR_BLACK_CHANNEL_THRESHOLD && g < NEAR_BLACK_CHANNEL_THRESHOLD && b < NEAR_BLACK_CHANNEL_THRESHOLD) {
                return@forEachIndexed
            }

            val maxChannel = max(r, max(g, b)) / 255.0
            val minChannel = min(r, min(g, b)) / 255.0
            val chroma = maxChannel - minChannel
            val saturation = if (maxChannel == 0.0) 0.0 else chroma / maxChannel
            if (chroma < MIN_BRAND_CHROMA && saturation < MIN_BRAND_SATURATION) {
                return@forEachIndexed
            }

            val prominenceWeight = max(0.55, 1.0 - index * 0.06)
            val score = (chroma * 0.68 + saturation * 0.32) * prominenceWeight
            if (score > bestScore) {
                bestScore = score
                bestSwatch = swatch
            }
        }

        return bestSwatch
    }

    /** 将插件图标主色在 OKLCH 空间归一化到可读亮度与色度范围内，同时保持品牌色相与中性色属性。 */
    fun normalize(color: PluginCardAccentRgb): PluginCardAccentRgb {
        val source = oklabToOklch(srgbToOklab(color.r / 255.0, color.g / 255.0, color.b / 255.0))
        val chroma = if (source.chroma < NEUTRAL_CHROMA_THRESHOLD) {
            source.chroma
        } else {
            min(source.chroma, PLUGIN_ACCENT_MAX_CHROMA)
        }
        val mapped = mapChromaToSrgb(
            Oklch(
                lightness = source.lightness.coerceIn(PLUGIN_ACCENT_MIN_LIGHTNESS, PLUGIN_ACCENT_MAX_LIGHTNESS),
                chroma = chroma,
                hue = source.hue,
            ),
        )
        val (lr, lg, lb) = oklabToLinearSrgb(oklchToOklab(mapped))
        return PluginCardAccentRgb(
            r = (linearToSrgb(lr).coerceIn(0.0, 1.0) * 255.0).roundToInt(),
            g = (linearToSrgb(lg).coerceIn(0.0, 1.0) * 255.0).roundToInt(),
            b = (linearToSrgb(lb).coerceIn(0.0, 1.0) * 255.0).roundToInt(),
        )
    }

    /** 从 Android ARGB_8888 像素数组提取最多 6 个色簇，优选高饱和品牌色并执行 OKLCH 归一化。 */
    fun extractDominantAccentFromArgb(argbPixels: IntArray): PluginCardAccentRgb? {
        if (argbPixels.isEmpty()) return null
        val buckets = HashMap<Int, ColorBucket>(64)

        for (px in argbPixels) {
            val a = (px ushr 24) and 0xFF
            if (a < MIN_ALPHA_THRESHOLD) continue
            val r = (px ushr 16) and 0xFF
            val g = (px ushr 8) and 0xFF
            val b = px and 0xFF
            val key = ((r ushr 4) shl 8) or ((g ushr 4) shl 4) or (b ushr 4)
            val bucket = buckets.getOrPut(key) { ColorBucket() }
            bucket.count += 1
            bucket.sumR += r
            bucket.sumG += g
            bucket.sumB += b
        }

        if (buckets.isEmpty()) return null

        val palette = buckets.values
            .sortedWith(
                compareByDescending<ColorBucket> { it.count }
                    .thenByDescending { it.sumR + it.sumG + it.sumB },
            )
            .take(PALETTE_SWATCH_COUNT)
            .map { bucket ->
                PluginCardAccentRgb(
                    r = (bucket.sumR.toDouble() / bucket.count).roundToInt().coerceIn(0, 255),
                    g = (bucket.sumG.toDouble() / bucket.count).roundToInt().coerceIn(0, 255),
                    b = (bucket.sumB.toDouble() / bucket.count).roundToInt().coerceIn(0, 255),
                )
            }

        val selected = selectVibrantSwatch(palette) ?: palette.firstOrNull() ?: return null
        return normalize(selected)
    }

    private fun srgbToLinear(channel: Double): Double =
        if (channel <= 0.04045) channel / 12.92 else ((channel + 0.055) / 1.055).pow(2.4)

    private fun linearToSrgb(channel: Double): Double =
        if (channel <= 0.0031308) 12.92 * channel else 1.055 * channel.pow(1.0 / 2.4) - 0.055

    private fun srgbToOklab(r: Double, g: Double, b: Double): Oklab {
        val lr = srgbToLinear(r)
        val lg = srgbToLinear(g)
        val lb = srgbToLinear(b)
        val l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        val m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        val s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        return Oklab(
            lightness = 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
            a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
            b = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s,
        )
    }

    private fun oklabToLinearSrgb(lab: Oklab): Triple<Double, Double, Double> {
        val lRoot = lab.lightness + 0.3963377774 * lab.a + 0.2158037573 * lab.b
        val mRoot = lab.lightness - 0.1055613458 * lab.a - 0.0638541728 * lab.b
        val sRoot = lab.lightness - 0.0894841775 * lab.a - 1.291485548 * lab.b
        val l = lRoot * lRoot * lRoot
        val m = mRoot * mRoot * mRoot
        val s = sRoot * sRoot * sRoot
        return Triple(
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s,
        )
    }

    private fun oklabToOklch(lab: Oklab): Oklch = Oklch(
        lightness = lab.lightness,
        chroma = hypot(lab.a, lab.b),
        hue = atan2(lab.b, lab.a),
    )

    private fun oklchToOklab(lch: Oklch): Oklab = Oklab(
        lightness = lch.lightness,
        a = lch.chroma * cos(lch.hue),
        b = lch.chroma * sin(lch.hue),
    )

    private fun isInSrgbGamut(lch: Oklch): Boolean {
        val (r, g, b) = oklabToLinearSrgb(oklchToOklab(lch))
        return r in 0.0..1.0 && g in 0.0..1.0 && b in 0.0..1.0
    }

    private fun mapChromaToSrgb(lch: Oklch): Oklch {
        if (isInSrgbGamut(lch)) return lch
        var lower = 0.0
        var upper = lch.chroma
        repeat(GAMUT_SEARCH_ITERATIONS) {
            val mid = (lower + upper) / 2.0
            if (isInSrgbGamut(lch.copy(chroma = mid))) lower = mid else upper = mid
        }
        return lch.copy(chroma = lower)
    }
}

/** 线程安全有界 LRU 图标提色缓存，避免列表滚动复用重复采样。 */
object PluginIconAccentCache {
    private const val MAX_ENTRIES = 256
    private const val SAMPLE_DIMENSION = 32

    private val lock = Any()
    private val cache = object : LinkedHashMap<String, PluginCardAccentRgb?>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, PluginCardAccentRgb?>?): Boolean =
            size > MAX_ENTRIES
    }

    /** 检查是否已缓存该图标键（含提取为空结果的负缓存）。 */
    fun contains(key: String): Boolean = synchronized(lock) { cache.containsKey(key) }

    /** 同步读取已缓存的插件图标强调色。 */
    fun get(key: String): PluginCardAccentRgb? = synchronized(lock) { cache[key] }

    /** 写入插件图标强调色缓存。 */
    fun put(key: String, accent: PluginCardAccentRgb?) {
        synchronized(lock) { cache[key] = accent }
    }

    /** 清空提色缓存（切换服务器或登出时调用）。 */
    fun clear() {
        synchronized(lock) { cache.clear() }
    }

    /**
     * 从加载完成的软件位图降采样至 32×32 提取归一化品牌色（自动兼容 `HARDWARE` 位图安全拷贝）。
     * 建议在 `Dispatchers.Default` 后台协程调用。
     */
    fun extractFromBitmap(bitmap: Bitmap): PluginCardAccentRgb? {
        if (bitmap.isRecycled || bitmap.width <= 0 || bitmap.height <= 0) return null
        var softwareCopy: Bitmap? = null
        var scaled: Bitmap? = null
        return try {
            val readable = if (bitmap.config == Bitmap.Config.HARDWARE) {
                bitmap.copy(Bitmap.Config.ARGB_8888, false)?.also { softwareCopy = it } ?: return null
            } else {
                bitmap
            }
            val target = if (readable.width > SAMPLE_DIMENSION || readable.height > SAMPLE_DIMENSION) {
                Bitmap.createScaledBitmap(readable, SAMPLE_DIMENSION, SAMPLE_DIMENSION, true).also {
                    if (it !== readable) scaled = it
                }
            } else {
                readable
            }
            val pixels = IntArray(target.width * target.height)
            target.getPixels(pixels, 0, target.width, 0, 0, target.width, target.height)
            PluginCardAccentColor.extractDominantAccentFromArgb(pixels)
        } catch (_: Throwable) {
            null
        } finally {
            scaled?.let { if (!it.isRecycled) it.recycle() }
            softwareCopy?.let { if (!it.isRecycled) it.recycle() }
        }
    }
}

/**
 * 插件卡片顶部染色背景修饰器（对标 Web `.plugin-card__banner` 透光染色玻璃）：
 * - 深色模式：轻量 135° 主色透光渐染 + 右侧图标锚定径向光晕 + 细微顶部玻璃折光与 0.5dp 内高光；
 * - 浅色模式：保持纯净卡面，叠加极轻对角品牌过渡与右侧图标局部径向光晕。
 */
fun Modifier.pluginCardBannerBackground(
    accent: Color,
    isDark: Boolean,
    isInactive: Boolean = false,
): Modifier = drawBehind {
    if (size.width <= 0f || size.height <= 0f) return@drawBehind
    if (isDark) {
        drawRect(
            brush = Brush.verticalGradient(
                colors = listOf(
                    Color(0xFF0E0F14).copy(alpha = 0.28f),
                    Color(0xFF0E0F14).copy(alpha = 0.52f),
                ),
            ),
        )
        drawRect(
            brush = Brush.linearGradient(
                colorStops = arrayOf(
                    0.0f to accent.copy(alpha = if (isInactive) 0.11f else 0.28f),
                    0.52f to accent.copy(alpha = if (isInactive) 0.05f else 0.12f),
                    1.0f to accent.copy(alpha = if (isInactive) 0.01f else 0.03f),
                ),
                start = Offset.Zero,
                end = Offset(size.width, size.height),
            ),
        )
        drawRect(
            brush = Brush.radialGradient(
                colorStops = arrayOf(
                    0.0f to accent.copy(alpha = if (isInactive) 0.12f else 0.30f),
                    0.50f to accent.copy(alpha = if (isInactive) 0.04f else 0.10f),
                    1.0f to Color.Transparent,
                ),
                center = Offset(size.width * 0.86f, size.height * 0.50f),
                radius = maxOf(size.height * 1.25f, 140.dp.toPx()),
            ),
        )
        drawRect(
            brush = Brush.verticalGradient(
                colorStops = arrayOf(
                    0.0f to Color.White.copy(alpha = if (isInactive) 0.02f else 0.055f),
                    0.26f to Color.White.copy(alpha = if (isInactive) 0.004f else 0.012f),
                    0.52f to Color.Transparent,
                ),
            ),
        )
        drawLine(
            brush = Brush.horizontalGradient(
                colors = listOf(
                    Color.White.copy(alpha = if (isInactive) 0.06f else 0.14f),
                    accent.copy(alpha = if (isInactive) 0.05f else 0.16f),
                    Color.White.copy(alpha = if (isInactive) 0.02f else 0.05f),
                ),
            ),
            start = Offset.Zero,
            end = Offset(size.width, 0f),
            strokeWidth = 0.5.dp.toPx(),
        )
    } else {
        drawRect(
            brush = Brush.linearGradient(
                colorStops = arrayOf(
                    0.0f to accent.copy(alpha = if (isInactive) 0.03f else 0.075f),
                    0.70f to accent.copy(alpha = if (isInactive) 0.008f else 0.018f),
                    1.0f to Color.Transparent,
                ),
                start = Offset.Zero,
                end = Offset(size.width, size.height),
            ),
        )
        drawRect(
            brush = Brush.radialGradient(
                colorStops = arrayOf(
                    0.0f to accent.copy(alpha = if (isInactive) 0.07f else 0.18f),
                    0.56f to accent.copy(alpha = if (isInactive) 0.02f else 0.055f),
                    1.0f to Color.Transparent,
                ),
                center = Offset(size.width * 0.86f, size.height * 0.52f),
                radius = maxOf(size.height * 1.2f, 136.dp.toPx()),
            ),
        )
    }
}
