package com.moviepilot.feature.subscribe

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * 订阅海报取色的网页兼容性回归。
 *
 * 固定预期来自 ../references/contract-web-v3-posterTone.ts 的两个原函数在 JavaScript 引擎中的执行结果，
 * 仅移除 TypeScript 类型与模块语法，并将 ARGB 解包为 RGBA；不使用待测 Kotlin 实现生成预期。
 * 覆盖像素算法，不涉及图片解码、缩放、预乘透明度、加载或缓存。
 */
class SubscriptionPosterToneTest {
    /** 六种基色、二级色保持网页色相，完全饱和时统一限幅到 55%。 */
    @Test fun primaryAndSecondaryColorsMatchWebGoldens() {
        assertTone(0, 55, 0xffff0000.toInt())
        assertTone(120, 55, 0xff00ff00.toInt())
        assertTone(240, 55, 0xff0000ff.toInt())
        assertTone(60, 55, 0xffffff00.toInt())
        assertTone(180, 55, 0xff00ffff.toInt())
        assertTone(300, 55, 0xffff00ff.toInt())
    }

    /** 黑、白和各级灰为有效中性色，不应当作为无结果返回 null。 */
    @Test fun neutralColorsAndBalancedPrimariesHaveZeroSaturation() {
        for (pixel in intArrayOf(0xff000000.toInt(), 0xff404040.toInt(), 0xff808080.toInt(), 0xfffefefe.toInt(), 0xffffffff.toInt())) {
            assertTone(0, 0, pixel)
        }
        assertTone(0, 0, 0xff000000.toInt(), 0xffffffff.toInt())
        assertTone(0, 0, 0xffff0000.toInt(), 0xff00ff00.toInt(), 0xff0000ff.toInt())
    }

    /** HSL 明暗两分支不同于 HSV，饱和度舍入为零也不清空已有色相。 */
    @Test fun hslConversionPreservesLowChromaAndLightnessBranches() {
        assertTone(0, 14, 0xff806060.toInt())
        assertTone(210, 20, 0xffa0b0c0.toInt())
        assertTone(60, 15, 0xffc8c8b4.toInt())
        assertTone(60, 0, 0xff80807f.toInt())
    }

    /** 上限作用于 HSL 饱和度，而非像素的 HSV 饱和度或固定输出值。 */
    @Test fun saturationIsCappedAtFiftyFivePercent() {
        assertTone(0, 53, 0xff992f2f.toInt())
        assertTone(0, 55, 0xff9b2d2d.toInt())
        assertTone(0, 55, 0xff9c2c2c.toInt())
        assertTone(0, 55, 0xffffd0d0.toInt())
    }

    /** 空输入、全透明和所有低于透明度阈值的像素都返回 null。 */
    @Test fun emptyOrEntirelyRejectedPixelsReturnNull() {
        assertNull(subscriptionPosterToneFromArgb(intArrayOf()))
        assertNull(subscriptionPosterToneFromArgb(intArrayOf(0x00000000, 0x00ff0000, 0x0100ff00, 0x7e0000ff, 0x7fffffff)))
        for (alpha in 0 until 128) {
            assertNull(subscriptionPosterToneFromArgb(intArrayOf((alpha shl 24) or 0x00123456)))
        }
    }

    /** alpha 为 127 的有色像素不能污染不透明主体。 */
    @Test fun alphaBelowThresholdDoesNotInfluenceOpaquePixels() {
        assertTone(240, 55, 0x7fff0000, 0xff0000ff.toInt())
    }

    /** alpha 为 128 即纳入，纳入后与 255 权重相同，不再进行 alpha 加权。 */
    @Test fun alphaAtThresholdIsIncludedWithoutFurtherAlphaWeighting() {
        assertTone(0, 55, 0x80ff0000.toInt())
        assertTone(300, 55, 0x80ff0000.toInt(), 0xff0000ff.toInt())
        assertTone(300, 55, 0xffff0000.toInt(), 0x800000ff.toInt())
        assertTone(180, 55, 0x7fff0000, 0x8000ff00.toInt(), 0xff0000ff.toInt(), 0x0000ff00)
    }

    /** 完全透明像素的 RGB 即使鲜艳，也不影响不透明的低饱和颜色。 */
    @Test fun mixedOpaqueAndTransparentPixelsPreserveVisibleTone() {
        assertTone(210, 20, 0x00ff0000, 0x0000ff00, 0xffa0b0c0.toInt(), 0x00ffff00)
        assertTone(125, 55, 0x800a2030.toInt(), 0x8100ff00.toInt(), 0xfeaabbcc.toInt(), 0x7f102030)
    }

    /** 先加权平均 RGB 再转 HSL，而不是平均色相或选择单个主色。 */
    @Test fun weightedColorMixturesMatchFixedWebVectors() {
        assertTone(300, 55, 0xffff0000.toInt(), 0xff0000ff.toInt())
        assertTone(60, 55, 0xffff0000.toInt(), 0xff808080.toInt(), 0xff00ff00.toInt(), 0xff101040.toInt(), 0xfff8f8ff.toInt())
        assertTone(320, 27, 0xff123456.toInt(), 0xffabcdef.toInt(), 0xfffedcba.toInt(), 0xff007f3f.toInt(), 0xffff0080.toInt())
    }

    /** 黑白边和中性灰保留 0.15 基础权重，不可完全丢弃或与彩色等权。 */
    @Test fun neutralBordersAreDownweightedButNotDiscarded() {
        val grayBorder = intArrayOf(0xffff0000.toInt()) + IntArray(16) { 0xff808080.toInt() }
        val blackWhiteBorder = intArrayOf(0xffff0000.toInt()) +
            IntArray(8) { 0xff000000.toInt() } + IntArray(8) { 0xffffffff.toInt() }
        assertTone(0, 32, *grayBorder)
        assertTone(0, 32, *blackWhiteBorder)
    }

    /** 过暗、过亮彩色都须应用明度降权，不能只看饱和度。 */
    @Test fun extremeLightnessColorsMatchWebWeighting() {
        assertTone(12, 55, 0xff000010.toInt(), 0xffa04020.toInt())
        assertTone(14, 42, 0xfff0f0ff.toInt(), 0xffa04020.toInt())
        assertTone(168, 43, 0xff080020.toInt(), 0xfff0f0ff.toInt(), 0xff20b080.toInt(), 0xff303030.toInt())
    }

    /** 色相与饱和度的精确半数均向上取整，不能使用银行家舍入。 */
    @Test fun halfValuesUseJavaScriptMathRoundSemantics() {
        // 色相分别位于 2.5 下方、恰好 2.5、2.5 上方。
        assertTone(2, 55, 0xff790500.toInt())
        assertTone(3, 55, 0xff780500.toInt())
        assertTone(3, 55, 0xff770500.toInt())
        // 加权与 HSL 转换后，饱和度百分比分别恰好为 2.5、12.5、22.5。
        assertTone(0, 3, 0xff292727.toInt())
        assertTone(0, 13, 0xff090707.toInt())
        assertTone(0, 23, 0xff311f1f.toInt())
    }

    /** 红色邻域先舍入再取模，359.5 度应回绕至 0 度而不是 360 度。 */
    @Test fun redAtThreeHundredFiftyNinePointFiveWrapsToZero() {
        assertTone(359, 55, 0xff770001.toInt())
        assertTone(0, 55, 0xff780001.toInt())
        assertTone(0, 55, 0xff790001.toInt())
    }

    /** 固定 24×36 参考向量覆盖各通道以及阈值两侧，预期由网页原函数独立生成。 */
    @Test fun fixedFullSampleMatchesWebGoldenWithoutMutatingInput() {
        val alphas = intArrayOf(0, 127, 128, 255)
        val pixels = IntArray(24 * 36) { index ->
            val r = (index * 37 + 19) and 0xff
            val g = (index * 73 + 47) and 0xff
            val b = (index * 109 + 83) and 0xff
            (alphas[index % 4] shl 24) or (r shl 16) or (g shl 8) or b
        }
        val original = pixels.copyOf()
        assertEquals(SubscriptionPosterTone(169, 2), subscriptionPosterToneFromArgb(pixels))
        assertArrayEquals(original, pixels)
    }

    /** 用固定色相与饱和度同时校验可空结果，避免仅校验相互一致或数值范围。 */
    private fun assertTone(hue: Int, saturation: Int, vararg pixels: Int) {
        assertEquals(SubscriptionPosterTone(hue, saturation), subscriptionPosterToneFromArgb(pixels))
    }
}
