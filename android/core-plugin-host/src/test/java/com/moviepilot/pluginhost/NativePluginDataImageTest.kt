package com.moviepilot.pluginhost

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** 插件仪表盘图片回归：直接测试生产规划入口，不依赖网络、Rust 宿主或 Android 设备。 */
class NativePluginDataImageTest {
    /** 解析单个节点或属性对象，供生产规划器直接读取。 */
    private fun obj(raw: String): JsonObject = Json.parseToJsonElement(raw).jsonObject

    /** 解析子节点数组，覆盖富内容与忽略节点的遍历边界。 */
    private fun arr(raw: String): JsonArray = Json.parseToJsonElement(raw).jsonArray
    private val png = "data:image/png;base64,iVBORw0KGgo="

    /** 天气/标识链接中图片必须保留，而不是在父级压成空字符串。 */
    @Test fun anchorRetainsImageSubtree() {
        val node = obj("""{"component":"a","props":{"href":"https://example.invalid"},"content":[{"component":"VImg","props":{"src":"https://example.invalid/banner.png"}}]}""")
        val plan = planVuetifyTextNode(node)
        assertNull(plan.text)
        assertEquals(node.vuetifyChildren(), plan.children)
        assertTrue(containsVuetifyVisualContent(plan.children))
    }

    /** 同时覆盖 span/p/标题与 children 别名，不仅修单一 a 标签。 */
    @Test fun textWrappersRetainNestedHtmlImageAliases() {
        listOf("a", "p", "span", "h1", "h6").forEach { component ->
            listOf("img", "v-img", "VImg", "IMG").forEach { alias ->
                val node = obj("""{"component":"$component","children":[{"component":"div","children":[{"component":"$alias","props":{"src":"$png"}}]}]}""")
                assertEquals(node.vuetifyChildren(), planVuetifyTextNode(node).children)
                assertEquals("VImg", normalizeVuetifyDataComponent(alias))
            }
        }
    }

    /** 富内容仅在原位置渲染文字；父级不再汇总文字后再次绘制同一子树。 */
    @Test fun richTextDoesNotDuplicateChildText() {
        val node = obj("""{"component":"p","text":"自身","content":["前文",{"component":"img","props":{"src":"$png"}},{"component":"span","text":"后文"}]}""")
        val plan = planVuetifyTextNode(node)
        assertEquals("自身", plan.text)
        assertEquals(3, plan.children.size)
        assertFalse(plan.text!!.contains("前文"))
        assertFalse(plan.text!!.contains("后文"))
    }

    /** 纯文本保留原有聚合及单段样式，不因修图将每个 span 强制拆成多行。 */
    @Test fun pureTextPreservesFlattenedFallback() {
        val plan = planVuetifyTextNode(obj("""{"component":"a","content":["开头",{"component":"u","content":[{"component":"span","text":"强调"}]}]}"""))
        assertEquals("开头 强调", plan.text)
        assertTrue(plan.children.isEmpty())
    }

    /** 旧文本优先级不变；显式文本存在时不重复追加纯文本孩子。 */
    @Test fun ownTextStillWinsInPureTextCase() {
        val plan = planVuetifyTextNode(obj("""{"component":"span","props":{"title":"标题"},"content":["忽略"]}"""))
        assertEquals("标题", plan.text)
        assertTrue(plan.children.isEmpty())
    }

    /** 脚本/样式树不会因为包含伪装图片而触发富内容显示。 */
    @Test fun ignoredSubtreesAreNotPromotedToVisualContent() {
        val nodes = arr("""[{"component":"script","text":"bad","content":[{"component":"img"}]},{"component":"style","text":"hidden"}]""")
        assertFalse(containsVuetifyVisualContent(nodes))
        assertEquals("", collectAllText(nodes))
    }

    /** 包装内部保留头像、图表、轮播和操作，避免只对图片名做浅层判断。 */
    @Test fun recognizesOtherVisualDescendants() {
        listOf("VAvatar", "VIcon", "VChart", "VCarouselItem", "v-carousel", "VTable", "VProgressLinear", "VBtn").forEach { component ->
            assertTrue(component, containsVuetifyVisualContent(arr("""[{"component":"div","children":[{"component":"$component"}]}]""")))
        }
    }

    /** 仅已支持别名规范化；未知组件不变，不能启用脚本或 HTML 执行。 */
    @Test fun aliasesAreNarrowAndDeterministic() {
        assertEquals("VCarousel", normalizeVuetifyDataComponent("v-carousel"))
        assertEquals("VCarouselItem", normalizeVuetifyDataComponent("v-carousel-item"))
        assertEquals("VTable", normalizeVuetifyDataComponent("v-table"))
        assertEquals("a", normalizeVuetifyDataComponent("A"))
        assertEquals("UnknownWidget", normalizeVuetifyDataComponent("UnknownWidget"))
        assertEquals("script", normalizeVuetifyDataComponent("script"))
    }

    /** 数据为空/null 或 content 兼容优先级必须稳定。 */
    @Test fun nullAndContentChildrenHandlingIsSafe() {
        assertTrue(obj("""{"component":"p","content":null,"children":null}""").vuetifyChildren().isEmpty())
        assertEquals(1, obj("""{"content":null,"children":["a"]}""").vuetifyChildren().size)
        assertTrue(obj("""{"content":[],"children":["a"]}""").vuetifyChildren().isEmpty())
        assertFalse(containsVuetifyVisualContent(arr("""[null,1,"x",{}]""")))
    }

    /** 表格必须保留图片节点而不是只留下空文字。 */
    @Test fun tableKeepsOriginalImageCellNodes() {
        val nodes = arr("""[{"component":"tbody","content":[{"component":"tr","content":[{"component":"td","content":[{"component":"a","content":[{"component":"VImg","props":{"src":"$png"}}]}]},{"component":"td","text":"示例"}]}]}]""")
        val rows = extractVuetifyTableRows(nodes).rows
        assertEquals(1, rows.size)
        assertEquals(2, rows.single().size)
        assertTrue(containsVuetifyVisualContent(rows.single().first().vuetifyChildren()))
        assertEquals("示例", (rows.single()[1]["text"] as JsonPrimitive).content)
    }

    /** 整条表格链路兼容 children。 */
    @Test fun tableAcceptsChildrenAliasAtEveryLevel() {
        val rows = extractVuetifyTableRows(arr("""[{"component":"tbody","children":[{"component":"TR","children":[{"component":"td","children":[{"component":"img"}]}]}]}]""")).rows
        assertEquals(1, rows.size)
        assertTrue(containsVuetifyVisualContent(rows.single().single().vuetifyChildren()))
    }

    /** 图片列的文字表头与各行必须使用相同宽度，不让后续列产生 32dp 偏移。 */
    @Test fun tableUsesOneWidthPerColumnAcrossImageAndTextRows() {
        val rows = extractVuetifyTableRows(arr("""[{"component":"tr","content":[{"component":"th","text":"封面"},{"component":"th","text":"名称"}]},{"component":"tr","content":[{"component":"td","content":[{"component":"VImg","props":{"src":"$png"}}]},{"component":"td","text":"电影 A"}]},{"component":"tr","content":[{"component":"td","text":"暂无图片"},{"component":"td","text":"电影 B"}]}]""")).rows
        assertEquals(listOf(120f, 88f), planVuetifyTableColumnWidths(rows))
    }

    /** 多个图片列、短行与空表格也按列规划，纯文字表格保留 88dp 原有宽度。 */
    @Test fun tableColumnWidthsHandleMixedRaggedAndEmptyRows() {
        val textCell = obj("""{"component":"td","text":"文字"}""")
        val imageCell = obj("""{"component":"td","children":[{"component":"a","children":[{"component":"img"}]}]}""")
        val tableRows = listOf(listOf(textCell, imageCell, textCell), listOf(imageCell))
        assertEquals(listOf(120f, 120f, 88f), planVuetifyTableColumnWidths(tableRows))
        assertEquals(listOf(88f, 88f), planVuetifyTableColumnWidths(listOf(listOf(textCell, textCell))))
        assertTrue(planVuetifyTableColumnWidths(emptyList()).isEmpty())
    }

    /** 维持原有表格行列上限，不无限扩张原生布局。 */
    @Test fun tableRetainsExistingDisplayLimits() {
        val cells = (1..8).joinToString(",") { """{"component":"td","text":"$it"}""" }
        val nodes = (1..20).joinToString(",") { """{"component":"tr","content":[$cells]}""" }
        val table = extractVuetifyTableRows(arr("[$nodes]"))
        assertEquals(15, table.rows.size)
        assertTrue(table.rows.all { it.size == 6 })
        assertTrue(table.truncated)
        val small = extractVuetifyTableRows(arr("""[{"component":"tr","content":[$cells]}]"""))
        assertTrue(small.truncated)
        val complete = extractVuetifyTableRows(arr("""[{"component":"tr","content":[{"component":"td","text":"ok"}]}]"""))
        assertFalse(complete.truncated)
    }

    /** 热映轮播继承容器高度，但 src/文字子节点不得丢失。 */
    @Test fun carouselKeepsSourceContentAndParentHeight() {
        val nodes = arr("""[{"component":"VCarouselItem","props":{"src":"/abc.jpg"},"content":[{"component":"span","text":"说明"}]}]""")
        val planned = planVuetifyCarouselItems(obj("""{"height":262}"""), nodes).single().jsonObject
        assertEquals("/abc.jpg", (planned["props"]!!.jsonObject["src"] as JsonPrimitive).content)
        assertEquals(262f, parseVuetifyImage(planned["props"]!!.jsonObject).heightDp)
        assertEquals(nodes.single().jsonObject.vuetifyChildren(), planned.vuetifyChildren())
    }

    /** 单项已声明尺寸/比例时不被容器高度覆盖。 */
    @Test fun carouselDoesNotOverwriteItemSizing() {
        val nodes = arr("""[{"component":"v-carousel-item","props":{"height":120}},{"component":"VCarouselItem","props":{"aspect-ratio":"16/9"}}]""")
        val planned = planVuetifyCarouselItems(obj("""{"height":262}"""), nodes)
        assertEquals(nodes.toList(), planned)
        assertEquals(nodes.toList(), planVuetifyCarouselItems(obj("""{"height":"auto"}"""), nodes))
        assertTrue(planVuetifyCarouselItems(obj("{}"), arr("[]")).isEmpty())
    }

    /** CSS 显式高度与比例是已有尺寸能力，不应被轮播默认值覆盖。 */
    @Test fun carouselRespectsCssSizing() {
        val nodes = arr("""[{"component":"VCarouselItem","props":{"src":"https://example.invalid/x.png","style":"height:120px"}},{"component":"VCarouselItem","props":{"style":"aspect-ratio:16/9"}}]""")
        val planned = planVuetifyCarouselItems(obj("""{"height":262}"""), nodes)
        assertEquals(nodes.toList(), planned)
    }

    /** 无 src 的轮播项把可用高度传到实际的嵌套图片，不再落入 148dp 默认值。 */
    @Test fun carouselHeightReachesNestedImage() {
        val nodes = arr("""[{"component":"VCarouselItem","content":[{"component":"div","children":[{"component":"VImg","props":{"src":"https://example.invalid/x.png"}}]}]}]""")
        val planned = planVuetifyCarouselItems(obj("""{"height":262}"""), nodes).single().jsonObject
        val image = planned.vuetifyChildren().single().jsonObject.vuetifyChildren().single().jsonObject
        assertEquals(262f, parseVuetifyImage(image["props"]!!.jsonObject).heightDp)
    }

    /** Unicode 域名沿用 OkHttp 的 IDN 能力，不因新增安全入口误拒绝合法图片。 */
    @Test fun unicodeImageHostAndPunycodeAreAccepted() {
        assertEquals("https://xn--fsqu00a.example.invalid/logo.png", resolveVuetifyImageSource("https://例子.example.invalid/logo.png") { it })
        assertEquals("https://xn--fsqu00a.example.invalid/logo.png", resolveVuetifyImageSource("https://xn--fsqu00a.example.invalid/logo.png") { it })
    }

    /** 富内容 title 是 tooltip，不应添加一行与图片无关的文字。 */
    @Test fun richAnchorTooltipIsNotVisibleText() {
        val plan = planVuetifyTextNode(obj("""{"component":"a","props":{"title":"悬停提示"},"content":[{"component":"img","props":{"src":"$png"}}]}"""))
        assertNull(plan.text)
        assertEquals(1, plan.children.size)
    }

    /** HTTP(S)、API 与内联 PNG 接入现有 resolver，不重写实例认证/代理。 */
    @Test fun resolvesSupportedSourcesThroughCallback() {
        listOf("https://example.invalid/a.png", "http://example.invalid/a.png", png).forEach { source ->
            assertEquals(source, resolveVuetifyImageSource(source) { it })
        }
        assertEquals("https://server.invalid/api/image", resolveVuetifyImageSource("/api/image") { "https://server.invalid$it" })
        assertEquals(png, resolveVuetifyImageSource("  $png  ") { it })
    }

    /** 裸 TMDB 海报沿用全局既有语义；不把任意同源路径误作 TMDB 或实例资源。 */
    @Test fun permitsOnlySafeTmdbPosterRelativeShape() {
        assertEquals("https://image.tmdb.org/t/p/w500/abc_1-X.jpg", resolveVuetifyImageSource("/abc_1-X.jpg") { "https://image.tmdb.org/t/p/w500$it" })
        listOf("./x.png", "x.png", "/plugin_icon/x.png", "/static/x.png", "/../x.png", "/a/../b.jpg", "//evil.invalid/x.png").forEach { source ->
            assertNull(source, resolveVuetifyImageSource(source) { "https://should-not-resolve.invalid/x.png" })
        }
    }

    /** 拒绝本地文件、脚本、协议相对地址和控制字符，且不得调用 URL resolver。 */
    @Test fun dangerousSourcesNeverReachResolver() {
        var called = false
        listOf("file:///etc/passwd", "content://private/image", "javascript:alert(1)", "data:text/html;base64,aaa", "blob:xyz", "https://safe.invalid/a\n.png").forEach { source ->
            assertNull(source, resolveVuetifyImageSource(source) { called = true; it })
        }
        assertFalse(called)
    }

    /** 解析器返回值同样校验，不能借 callback 启用本地协议或带凭据地址。 */
    @Test fun rejectsUnsafeOrBrokenResolverResults() {
        listOf("file:///a.png", "javascript:bad", "https://user:pass@example.invalid/a.png", "/api/image", "https:///a.png", "https://example.invalid/a\r.png").forEach { resolved ->
            assertNull(resolved, resolveVuetifyImageSource("https://example.invalid/a.png") { resolved })
        }
        assertNull(resolveVuetifyImageSource(null) { it })
        assertNull(resolveVuetifyImageSource("") { it })
        assertNull(resolveVuetifyImageSource("https://example.invalid/a.png") { null })
        assertNull(resolveVuetifyImageSource("https://example.invalid/a.png") { error("resolver failed") })
    }
}
