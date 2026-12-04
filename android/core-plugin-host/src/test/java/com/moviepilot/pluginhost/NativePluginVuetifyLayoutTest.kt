package com.moviepilot.pluginhost

import androidx.compose.ui.Alignment
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Vuetify 插件原生渲染器 `VImg` / `VCol` / `VRow` / `VAvatar` / `VIcon` 规格与排版测试。 */
class NativePluginVuetifyLayoutTest {

    /** 验证 FollowUp 场景的竖版小海报能正确解析固定宽高、裁剪模式与 `sm` 圆角。 */
    @Test
    fun parsesExplicitPosterDimensionsAndRoundedSm() {
        val props = Json.parseToJsonElement(
            """{"src":"https://image.tmdb.org/t/p/w154/xxxx.jpg","width":46,"height":69,"cover":true,"rounded":"sm"}""",
        ).jsonObject
        val spec = parseVuetifyImage(props)
        assertEquals(46f, spec.widthDp)
        assertEquals(69f, spec.heightDp)
        assertNull(spec.aspectRatio)
        assertTrue(spec.cover)
        assertEquals(NativePluginRoundedSpec(4f, false), spec.rounded)
    }

    /** 验证 `cover: false` / `contain: true`、分数 `aspect-ratio`、百分比宽度与默认兜底行为。 */
    @Test
    fun parsesAspectRatioCoverFalseAndFallbackDefaults() {
        val fitSpec = parseVuetifyImage(
            Json.parseToJsonElement(
                """{"width":"100%","aspect-ratio":"2/3","cover":false,"rounded":false}""",
            ).jsonObject,
        )
        assertNull(fitSpec.widthDp)
        assertNull(fitSpec.heightDp)
        assertEquals(2f / 3f, fitSpec.aspectRatio!!, 0.0001f)
        assertFalse(fitSpec.cover)
        assertEquals(NativePluginRoundedSpec(0f, false), fitSpec.rounded)

        val cssStyleSpec = parseVuetifyImage(
            Json.parseToJsonElement(
                """{"max-width":"160","max-height":"240","class":"rounded-lg","contain":true,"style":"height: auto; aspect-ratio: 2 / 3;"}""",
            ).jsonObject,
        )
        assertNull(cssStyleSpec.widthDp)
        assertNull(cssStyleSpec.heightDp)
        assertEquals(160f, cssStyleSpec.maxWidthDp)
        assertEquals(240f, cssStyleSpec.maxHeightDp)
        assertEquals(2f / 3f, cssStyleSpec.aspectRatio!!, 0.0001f)
        assertFalse(cssStyleSpec.cover)
        assertEquals(NativePluginRoundedSpec(12f, false), cssStyleSpec.rounded)

        val fallbackSpec = parseVuetifyImage(
            Json.parseToJsonElement("""{"src":"https://example.com/banner.jpg"}""").jsonObject,
        )
        assertNull(fallbackSpec.widthDp)
        assertNull(fallbackSpec.heightDp)
        assertNull(fallbackSpec.aspectRatio)
        assertTrue(fallbackSpec.cover)
        assertEquals(NativePluginRoundedSpec(14f, false), fallbackSpec.rounded)
    }

    /** 验证图片协议校验放行 HTTP(S)、同源 `/api/` 与 `data:image/`，拦截不安全协议。 */
    @Test
    fun validatesAllowedImageSources() {
        assertTrue(isAllowedVuetifyImageSource("https://image.tmdb.org/t/p/w154/a.jpg"))
        assertTrue(isAllowedVuetifyImageSource("http://192.168.1.2/poster.jpg"))
        assertTrue(isAllowedVuetifyImageSource("/api/v1/system/img/0?imgurl=foo"))
        assertTrue(isAllowedVuetifyImageSource("data:image/png;base64,iVBORw0KGgo="))
        assertFalse(isAllowedVuetifyImageSource("javascript:alert(1)"))
        assertFalse(isAllowedVuetifyImageSource("file:///etc/passwd"))
        assertFalse(isAllowedVuetifyImageSource(""))
        assertFalse(isAllowedVuetifyImageSource(null))
    }

    /** 验证 FollowUp 三列横排（`cols: "auto"` + 空 `props` 弹性列 + `cols: "auto"`）保留在同一行且垂直居中。 */
    @Test
    fun plansAutoFlexAutoThreeColumnRow() {
        val row = Json.parseToJsonElement(
            """
            {
              "component": "VRow",
              "props": { "align": "center" },
              "children": [
                { "component": "VCol", "props": { "cols": "auto" }, "children": [] },
                { "component": "VCol", "props": {}, "children": [] },
                { "component": "VCol", "props": { "cols": "auto" }, "children": [] }
              ]
            }
            """.trimIndent(),
        ).jsonObject
        val rowProps = row["props"]!!.jsonObject
        assertEquals(Alignment.CenterVertically, parseVuetifyRowVerticalAlignment(rowProps))

        val cols = row["children"]!!.jsonArray.map { it.jsonObject }
        val planned = planVuetifyRowGroups(cols)
        assertEquals(1, planned.size)
        assertFalse(planned[0].fullWidthSingle)
        assertEquals(3, planned[0].slots.size)
        assertNull(planned[0].slots[0].weight)
        assertEquals(12f, planned[0].slots[1].weight!!, 0.001f)
        assertNull(planned[0].slots[2].weight)
    }

    /** 验证 12 栅格按比例分配权重、自动折行，并保留移动端响应式堆叠与图表独占整行保护。 */
    @Test
    fun plansProportionalGridWeightsWrappingAndFullWidthGuards() {
        val ratioCols = Json.parseToJsonElement(
            """
            [
              { "component": "VCol", "props": { "cols": 2 } },
              { "component": "VCol", "props": { "cols": 10 } }
            ]
            """.trimIndent(),
        ).jsonArray.map { it.jsonObject }
        val ratioRows = planVuetifyRowGroups(ratioCols)
        assertEquals(1, ratioRows.size)
        assertEquals(2f, ratioRows[0].slots[0].weight!!, 0.001f)
        assertEquals(10f, ratioRows[0].slots[1].weight!!, 0.001f)

        val fourHalfCols = Json.parseToJsonElement(
            """
            [
              { "component": "VCol", "props": { "cols": 6, "md": 3 } },
              { "component": "VCol", "props": { "cols": 6, "md": 3 } },
              { "component": "VCol", "props": { "cols": 6, "md": 3 } },
              { "component": "VCol", "props": { "cols": 6, "md": 3 } }
            ]
            """.trimIndent(),
        ).jsonArray.map { it.jsonObject }
        val halfRows = planVuetifyRowGroups(fourHalfCols)
        assertEquals(2, halfRows.size)
        assertEquals(2, halfRows[0].slots.size)
        assertEquals(2, halfRows[1].slots.size)

        val overflowCols = Json.parseToJsonElement(
            """
            [
              { "component": "VCol", "props": { "cols": 6 } },
              { "component": "VCol", "props": { "cols": 8 } }
            ]
            """.trimIndent(),
        ).jsonArray.map { it.jsonObject }
        val overflowRows = planVuetifyRowGroups(overflowCols)
        assertEquals(2, overflowRows.size)
        assertTrue(overflowRows[0].fullWidthSingle)
        assertTrue(overflowRows[1].fullWidthSingle)

        val responsiveAndChartCols = Json.parseToJsonElement(
            """
            [
              { "component": "VCol", "props": { "md": 6 } },
              { "component": "VCol", "props": { "cols": 12, "md": 6 } },
              { "component": "VCol", "props": { "cols": "auto" }, "content": [{ "component": "VTable" }] }
            ]
            """.trimIndent(),
        ).jsonArray.map { it.jsonObject }
        val stackedRows = planVuetifyRowGroups(responsiveAndChartCols)
        assertEquals(3, stackedRows.size)
        assertTrue(stackedRows.all { it.fullWidthSingle })

        val mixedSpanFlex = Json.parseToJsonElement(
            """
            [
              { "component": "VCol", "props": { "cols": 3 } },
              { "component": "VCol", "props": {} }
            ]
            """.trimIndent(),
        ).jsonArray.map { it.jsonObject }
        val mixedRows = planVuetifyRowGroups(mixedSpanFlex)
        assertEquals(1, mixedRows.size)
        assertEquals(3f, mixedRows[0].slots[0].weight!!, 0.001f)
        assertEquals(9f, mixedRows[0].slots[1].weight!!, 0.001f)
    }

    /** 验证 `VAvatar` 尊重 `size`/`rounded`，且无图片时解析 `VIcon` 占位子节点。 */
    @Test
    fun parsesVAvatarSizeRoundedAndFallbackVIcon() {
        val iconAvatar = Json.parseToJsonElement(
            """
            {
              "component": "VAvatar",
              "props": { "size": 46, "rounded": "sm", "color": "surface-variant" },
              "content": [
                { "component": "VIcon", "props": { "icon": "mdi-movie-outline", "size": 24, "color": "grey" } }
              ]
            }
            """.trimIndent(),
        ).jsonObject
        val spec = parseVuetifyAvatar(iconAvatar["props"]!!.jsonObject, iconAvatar["content"]!!.jsonArray)
        assertEquals(46f, spec.sizeDp)
        assertEquals(NativePluginRoundedSpec(4f, false), spec.rounded)
        assertNull(spec.imageSrc)
        assertEquals("mdi-movie-outline", spec.iconName)
        assertEquals("grey", spec.iconColor)
        assertEquals(24f, spec.iconSizeDp)

        val defaultAvatar = Json.parseToJsonElement(
            """
            {
              "component": "VAvatar",
              "props": {},
              "content": [
                { "component": "VImg", "props": { "src": "https://example.com/a.jpg" } }
              ]
            }
            """.trimIndent(),
        ).jsonObject
        val defaultSpec = parseVuetifyAvatar(defaultAvatar["props"]!!.jsonObject, defaultAvatar["content"]!!.jsonArray)
        assertEquals(38f, defaultSpec.sizeDp)
        assertTrue(defaultSpec.rounded.isCircle)
        assertEquals("https://example.com/a.jpg", defaultSpec.imageSrc)
        assertNull(defaultSpec.iconName)

        val standaloneIcon = parseVuetifyIcon(
            Json.parseToJsonElement(
                """{"component":"VIcon","props":{"size":"large","color":"primary"},"text":"mdi-television"}""",
            ).jsonObject,
        )
        assertEquals(NativePluginIconSpec("mdi-television", 24f, "primary"), standaloneIcon)
    }
}
