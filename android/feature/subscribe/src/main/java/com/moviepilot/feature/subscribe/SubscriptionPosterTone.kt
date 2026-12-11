package com.moviepilot.feature.subscribe

import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 订阅海报主色调；明度由调用方根据卡片可读性决定。
 *
 * @property hue 色相角度，范围为 0..359。
 * @property saturation 饱和度的整数百分比，范围为 0..55，避免卡片底色过艳。
 */
internal data class SubscriptionPosterTone(val hue: Int, val saturation: Int)

/**
 * 从未预乘的 8 位 ARGB 像素提取主色调，与网页 getPosterToneFromPixels 保持一致。
 *
 * 跳过 alpha < 128 的像素；其余像素不按 alpha 缩放，以饱和度加权并压低过暗、过亮像素的权重。
 * 所有中间值使用与 JavaScript Number 对应的 Double，不预先舍入加权 RGB。
 * 本函数不负责图片加载、缩放或采样；空数组或没有达到透明度阈值的像素时返回 null。
 */
internal fun subscriptionPosterToneFromArgb(pixels: IntArray): SubscriptionPosterTone? {
    var red = 0.0
    var green = 0.0
    var blue = 0.0
    var total = 0.0

    for (pixel in pixels) {
        if ((pixel ushr 24) < 128) continue
        val r = ((pixel ushr 16) and 0xff).toDouble()
        val g = ((pixel ushr 8) and 0xff).toDouble()
        val b = (pixel and 0xff).toDouble()
        val max = maxOf(r, g, b)
        val min = minOf(r, g, b)
        val saturation = if (max != 0.0) (max - min) / max else 0.0
        val lightness = (max + min) / 510.0
        val weight = 0.15 + saturation * maxOf(0.0, 1.0 - abs(lightness - 0.5) * 1.6)
        red += r * weight
        green += g * weight
        blue += b * weight
        total += weight
    }

    if (total == 0.0) return null
    return rgbToTone(red / total, green / total, blue / total)
}

/** 将加权 RGB 转为 HSL 色相和限幅饱和度，保留网页的运算顺序与舍入语义。 */
private fun rgbToTone(red: Double, green: Double, blue: Double): SubscriptionPosterTone {
    val r = red / 255.0
    val g = green / 255.0
    val b = blue / 255.0
    val max = maxOf(r, g, b)
    val min = minOf(r, g, b)
    val lightness = (max + min) / 2.0
    var hue = 0.0
    var saturation = 0.0

    if (max != min) {
        val delta = max - min
        saturation = if (lightness > 0.5) delta / (2.0 - max - min) else delta / (max + min)
        hue = when (max) {
            r -> (g - b) / delta + if (g < b) 6.0 else 0.0
            g -> (b - r) / delta + 2.0
            else -> (r - g) / delta + 4.0
        }
        hue *= 60.0
    }

    // roundToInt 的半数向正无穷舍入与非负值的 JS Math.round 一致；round 则会采用银行家舍入。
    return SubscriptionPosterTone(
        hue = hue.roundToInt() % 360,
        saturation = (minOf(saturation, 0.55) * 100.0).roundToInt(),
    )
}
