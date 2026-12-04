package com.moviepilot.designsystem

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class PluginCardAccentColorTest {
    @Test
    fun selectVibrantSwatchSkipsNearWhiteNearBlackAndNeutralGray() {
        val palette = listOf(
            PluginCardAccentRgb(252, 252, 252),
            PluginCardAccentRgb(12, 12, 14),
            PluginCardAccentRgb(132, 135, 138),
            PluginCardAccentRgb(40, 169, 225),
        )
        assertEquals(PluginCardAccentRgb(40, 169, 225), PluginCardAccentColor.selectVibrantSwatch(palette))
    }

    @Test
    fun selectVibrantSwatchReturnsNullForPurelyNeutralPalette() {
        val palette = listOf(
            PluginCardAccentRgb(245, 245, 245),
            PluginCardAccentRgb(128, 128, 128),
            PluginCardAccentRgb(10, 10, 10),
        )
        assertNull(PluginCardAccentColor.selectVibrantSwatch(palette))
    }

    @Test
    fun normalizeClampsExtremeLightnessAndPreservesNeutrality() {
        val darkBlue = PluginCardAccentColor.normalize(PluginCardAccentRgb(12, 24, 96))
        assertTrue(darkBlue.b > darkBlue.r && darkBlue.b > 120)

        val brightYellow = PluginCardAccentColor.normalize(PluginCardAccentRgb(255, 255, 80))
        assertTrue(brightYellow.g < 220)

        val gray = PluginCardAccentColor.normalize(PluginCardAccentRgb(250, 250, 250))
        assertTrue(abs(gray.r - gray.g) <= 1 && abs(gray.g - gray.b) <= 1)
        assertTrue(gray.r in 160..190)
    }

    @Test
    fun extractDominantAccentPrefersBrandMarkOverWhiteBackgroundAndIgnoresTransparentPixels() {
        val width = 8
        val height = 8
        val pixels = IntArray(width * height)
        for (y in 0 until height) {
            for (x in 0 until width) {
                pixels[y * width + x] = when {
                    y == 0 -> 0x0000FF00 // 透明像素忽略
                    x in 2..5 && y in 3..5 -> 0xFFE53935.toInt() // 中心红色品牌图形
                    else -> 0xFFFAFAFA.toInt() // 近白背景
                }
            }
        }

        val extracted = PluginCardAccentColor.extractDominantAccentFromArgb(pixels)
        assertNotNull(extracted)
        assertTrue(extracted!!.r > extracted.g + 50)
        assertTrue(extracted.r > extracted.b + 50)
    }

    @Test
    fun extractDominantAccentReturnsNullForFullyTransparentImage() {
        assertNull(PluginCardAccentColor.extractDominantAccentFromArgb(IntArray(16) { 0x00000000 }))
    }

    @Test
    fun normalizeHexAndCacheHandleValidInvalidAndNegativeEntries() {
        assertNotNull(PluginCardAccentColor.normalizeHex("#28A9E1"))
        assertNotNull(PluginCardAccentColor.normalizeHex("28a9e1"))
        assertNull(PluginCardAccentColor.normalizeHex("#123"))
        assertNull(PluginCardAccentColor.normalizeHex(null))

        PluginIconAccentCache.clear()
        PluginIconAccentCache.put("https://example.com/empty.png", null)
        assertTrue(PluginIconAccentCache.contains("https://example.com/empty.png"))
        assertNull(PluginIconAccentCache.get("https://example.com/empty.png"))
        PluginIconAccentCache.clear()
    }
}
