package com.moviepilot.pluginhost

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Native plugin content parser regressions for HTML, named slots and nested rich text. */
class NativePluginContentTest {
    private fun node(raw: String) = Json.parseToJsonElement(raw).jsonObject

    @Test fun htmlOnlyHeadingKeepsTextAndInlineMarkup() {
        val runs = nativePluginTextRuns(node("""{"component":"h1","html":"电影名 <span class='text-sm'>2026</span> &amp; more"}"""))
        assertEquals("电影名 2026 & more", runs.joinToString("") { it.text })
        assertTrue(runs.any { it.text == "2026" && it.props.containsKey("class") })
    }

    @Test fun parentAndNestedTextAreBothRetainedWithIndependentStyles() {
        val runs = nativePluginTextRuns(node("""{"component":"p","text":"余额：","props":{"style":"font-size:20px"},"content":[{"component":"span","text":"30.86","props":{"style":"font-weight:700;color:#123456"}}]}"""))
        assertEquals("余额：30.86", runs.joinToString("") { it.text })
        assertEquals("20px", nativePluginStyleDeclarations(runs.first().props)["font-size"])
        assertEquals("700", nativePluginStyleDeclarations(runs.last().props)["font-weight"])
    }

    @Test fun namedSlotsAreIncludedAlongsideContentInStableOrder() {
        val obj = node("""{"component":"VCard","slots":{"title":[{"component":"span","text":"标题"}],"actions":{"component":"span","text":"按钮"}},"content":[{"component":"p","text":"正文"}]}""")
        assertEquals(listOf("标题", "按钮", "正文"), obj.vuetifyChildren().map { nativePluginNodePlainText(it.jsonObject) })
    }

    @Test fun hiddenAndUnsafeHtmlAreNotDisplayedAsExecutableMarkup() {
        val hidden = node("""{"component":"span","text":"hide","props":{"style":"display:none"}}""")
        assertTrue(parseNativePluginTextSpec(hidden["props"]!!.jsonObject, "span").hidden)
        val runs = parseNativePluginHtml("<script>bad()</script><b>safe</b>")
        assertFalse(runs.joinToString("") { it.text }.contains("bad"))
        assertEquals("safe", runs.joinToString("") { it.text })
    }
}
