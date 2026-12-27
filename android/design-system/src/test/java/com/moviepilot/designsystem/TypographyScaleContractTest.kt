package com.moviepilot.designsystem

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 校验 Android 排版阶梯与核心控件尺寸严格遵循 shared/design-tokens/typography.json 统一规范，
 * 防止状态标签、筛选芯片或二级标题再次出现比例失衡或倒挂。
 */
class TypographyScaleContractTest {

    @Test
    fun typographyHierarchyIsStrictlyOrdered() {
        val t = MoviePilotTypography
        assertTrue(t.displayLarge.fontSize.value > t.headlineLarge.fontSize.value)
        assertTrue(t.headlineLarge.fontSize.value > t.headlineMedium.fontSize.value)
        assertTrue(t.headlineMedium.fontSize.value > t.headlineSmall.fontSize.value)
        assertEquals(t.headlineSmall.fontSize.value, t.titleLarge.fontSize.value, 0.01f)
        assertTrue(t.titleLarge.fontSize.value > t.titleMedium.fontSize.value)
        assertTrue(t.titleMedium.fontSize.value > t.titleSmall.fontSize.value)
        assertTrue(t.titleSmall.fontSize.value > t.bodyMedium.fontSize.value)
        assertTrue(t.bodyMedium.fontSize.value > t.labelLarge.fontSize.value)
        assertTrue(t.labelLarge.fontSize.value > t.labelMedium.fontSize.value)
        assertEquals(t.labelMedium.fontSize.value, t.bodySmall.fontSize.value, 0.01f)
        assertTrue(t.labelMedium.fontSize.value > t.labelSmall.fontSize.value)
    }

    @Test
    fun controlHierarchyKeepsBadgesAndFilterChipsCompact() {
        val c = GeneratedDesignTokens.Controls
        assertTrue("状态徽标字号必须小于筛选芯片字号", c.BADGE_FONT_SP < c.FILTER_CHIP_FONT_SP)
        assertTrue("筛选芯片字号必须小于主操作按钮与大胶囊分页栏", c.FILTER_CHIP_FONT_SP < c.PILL_TAB_FONT_SP)
        assertTrue("筛选芯片字号必须小于搜索主按钮字号", c.FILTER_CHIP_FONT_SP < c.SEARCH_ACTION_FONT_SP)
        assertTrue("搜索主按钮字号不得超过搜索输入字号", c.SEARCH_ACTION_FONT_SP < c.SEARCH_INPUT_FONT_SP)
        assertTrue("筛选芯片视觉高度必须保持紧凑（<= 34dp）", c.FILTER_CHIP_MIN_HEIGHT_DP <= 34f)
        assertTrue("筛选芯片视觉高度必须小于大胶囊分页栏高度", c.FILTER_CHIP_MIN_HEIGHT_DP < c.PILL_TAB_MIN_HEIGHT_DP)
        assertEquals(20f, GeneratedDesignTokens.Typography.SUBPAGETITLE_SP, 0.01f)
        assertEquals(26f, GeneratedDesignTokens.Typography.PAGETITLE_SP, 0.01f)
    }
}
