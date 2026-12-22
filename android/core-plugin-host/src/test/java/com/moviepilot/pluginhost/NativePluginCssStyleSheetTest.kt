package com.moviepilot.pluginhost

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class NativePluginCssStyleSheetTest {
    @Test
    fun parsesSimpleMovieCalendarResponsiveGridAndPseudoBar() {
        val css = """
            @import url('https://evil.example/a.css');
            .smc-page .smc-section + .smc-section { margin-top: 26px; padding-top: 22px; border-top: 1px solid rgba(var(--v-theme-on-surface), .12); }
            .smc-page .smc-grid { display: grid; grid-template-columns: minmax(0, 1fr); gap: 14px; }
            .smc-page .smc-heading::before { content: ''; width: 4px; height: 17px; border-radius: 3px; background: rgb(var(--v-theme-primary)); }
            .smc-page .smc-brand-douban { background: #12a64e; color: #fff; }
            @container (min-width: 260px) {
                .smc-page .smc-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
            }
            @container (max-width: 559px) {
                .smc-page .smc-grid { gap: 12px; }
            }
            .unsafe { background: url(https://evil.example/bg.png); color: #ff0000; }
        """.trimIndent()
        val sheet = NativePluginCssStyleSheet.parse(listOf(css))
        val page = CssAncestor("div", setOf("smc-page"))
        val grid = sheet.resolve(CssNodeContext("div", setOf("smc-grid"), ancestors = listOf(page)), 360f)
        assertEquals("grid", grid.display)
        assertEquals(2, grid.gridColumnCount)
        assertEquals(12f, grid.gap?.columnDp)

        val firstSec = CssNodeContext("section", setOf("smc-section"), ancestors = listOf(page))
        val secondSec = CssNodeContext("section", setOf("smc-section"), ancestors = listOf(page), previousSibling = firstSec.asAncestor())
        assertNull(sheet.resolve(firstSec, 360f).borderTop)
        assertEquals(26f, sheet.resolve(secondSec, 360f).margin.top, 0.01f)
        assertNotNull(sheet.resolve(secondSec, 360f).borderTop)

        val heading = sheet.resolve(CssNodeContext("h3", setOf("smc-heading"), ancestors = listOf(page)), 360f)
        assertEquals(4f, heading.beforePseudo?.widthDp)
        assertEquals(CssColorValue.ThemePrimary(1f), heading.beforePseudo?.background)

        val unsafe = sheet.resolve(CssNodeContext("div", setOf("unsafe")), 360f)
        assertNull(unsafe.backgroundColor)
        assertEquals(CssColorValue.Srgb(1f, 0f, 0f, 1f), unsafe.color)
    }

    @Test
    fun parsesAutoSignInColumnFlexAndThemeVariables() {
        val css = """
            .autosignin-page { display: flex; flex-direction: column; gap: 12px; }
            .autosignin-stat__head { color: rgba(var(--v-theme-on-surface), var(--v-medium-emphasis-opacity)); font-size: .75rem; font-weight: 600; }
            .autosignin-row { border-bottom: 1px solid rgba(var(--v-theme-warning), .4); opacity: 0.85; }
        """.trimIndent()
        val sheet = NativePluginCssStyleSheet.parse(listOf(css))
        val page = sheet.resolve(CssNodeContext("div", setOf("autosignin-page")), 360f)
        assertEquals("flex", page.display)
        assertEquals("column", page.flexDirection)
        assertEquals(12f, page.gap?.rowDp)

        val head = sheet.resolve(CssNodeContext("div", setOf("autosignin-stat__head")), 360f)
        assertEquals(CssColorValue.ThemeOnSurface(0.68f), head.color)
        assertEquals(12f, head.fontSizeSp)

        val row = sheet.resolve(CssNodeContext("div", setOf("autosignin-row")), 360f)
        assertEquals(1f, row.borderBottom?.widthDp)
        assertEquals(CssColorValue.ThemeWarning(0.4f), row.borderBottom?.color)
        assertEquals(0.85f, row.opacity)
    }
}
