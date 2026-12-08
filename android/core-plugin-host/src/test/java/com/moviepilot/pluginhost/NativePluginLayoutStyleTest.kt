package com.moviepilot.pluginhost

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 直接调用生产布局/文字解析器和测量规划，不复制源码条件或使用浏览器模型代替 Kotlin。 */
class NativePluginLayoutStyleTest {
    private fun props(json: String = "{}"): JsonObject = Json.parseToJsonElement(json).jsonObject
    private fun node(json: String): JsonObject = props(json)
    private fun columns(json: String): List<JsonObject> = Json.parseToJsonElement(json).jsonArray.map { it.jsonObject }

    /** 仅内联 display 即启用 Flex，无 class/子项数量条件。 */
    @Test fun styleOnlyFlexAndInlineFlex() {
        assertEquals(NativePluginDisplay.Flex, parseNativePluginLayout(props("""{"style":"display:flex"}""")).display)
        assertEquals(NativePluginDisplay.InlineFlex, parseNativePluginLayout(props("""{"style":"display:inline-flex"}""")).display)
    }

    /** Vue 的数组 class 和启用对象不会被忽略。 */
    @Test fun arrayAndObjectClasses() {
        val value = props("""{"class":["d-flex",{"flex-column":true,"d-none":false},["ga-3"]]}""")
        val spec = parseNativePluginLayout(value)
        assertEquals(NativePluginDisplay.Flex, spec.display)
        assertEquals(NativePluginFlexDirection.Column, spec.direction)
        assertEquals(12f, spec.rowGapDp)
        assertFalse(spec.hidden)
    }

    /** style 对象 camelCase 与数组后声明覆盖顺序有效。 */
    @Test fun styleObjectAndArrayLastWins() {
        val spec = parseNativePluginLayout(props("""{"class":"flex-column","style":[{"display":"flex","flexDirection":"row","gap":"3px"},"gap:5px;gap:7px"]}"""))
        assertEquals(NativePluginFlexDirection.Row, spec.direction)
        assertEquals(7f, spec.columnGapDp)
    }

    /** 隐藏作用于任意节点，显式 style display 可以覆盖 class。 */
    @Test fun displayNoneAndOverride() {
        assertTrue(parseNativePluginLayout(props("""{"class":"d-none"}""")).hidden)
        assertTrue(parseNativePluginTextSpec(props("""{"style":"display:none"}""")).hidden)
        assertFalse(parseNativePluginLayout(props("""{"class":"d-none","style":"display:flex"}""")).hidden)
    }

    /** 方向与 wrap/reverse 单独解析，不把 flex-column 当普通 Column 猜测。 */
    @Test fun directionsAndWrapVariants() {
        val spec = parseNativePluginLayout(props("""{"class":"d-flex flex-column-reverse flex-wrap-reverse"}"""))
        assertEquals(NativePluginFlexDirection.ColumnReverse, spec.direction)
        assertEquals(NativePluginFlexWrap.WrapReverse, spec.wrap)
        assertEquals(NativePluginFlexDirection.RowReverse, parseNativePluginLayout(props("""{"style":"flex-direction:row-reverse"}""")).direction)
    }

    /** gap 双值是 row/column，轴专用值可覆盖。 */
    @Test fun gapsAndClassSpacing() {
        val spec = parseNativePluginLayout(props("""{"class":"ga-3 gx-2","style":"gap:4px 9px;row-gap:6px"}"""))
        assertEquals(6f, spec.rowGapDp)
        assertEquals(9f, spec.columnGapDp)
    }

    /** inline 对齐比工具类优先，baseline 不退成顶部。 */
    @Test fun justifyAlignAndSelf() {
        val spec = parseNativePluginLayout(props("""{"class":"d-flex align-center justify-start","style":"justify-content:space-between;align-items:baseline;align-self:end"}"""))
        assertEquals(NativePluginJustify.SpaceBetween, spec.justify)
        assertEquals(NativePluginAlign.Baseline, spec.align)
        assertEquals(NativePluginAlign.End, spec.alignSelf)
    }

    /** 盒模型四值简写和单边覆盖，负边距不落入 Compose padding。 */
    @Test fun boundedPaddingMarginAndSides() {
        val spec = parseNativePluginLayout(props("""{"class":"pa-2 mx-1","style":"padding:1px 2px 3px 4px;padding-left:5px;margin:7px;margin-left:-20px"}"""))
        assertEquals(NativePluginEdges(1f, 2f, 3f, 5f), spec.padding)
        assertEquals(NativePluginEdges(7f, 7f, 7f, 7f), spec.margin)
        assertEquals(256f, parseNativePluginLayout(props("""{"style":"padding:99999px"}""")).padding.topDp)
    }

    /** 不支持单位与非有限数值必须被拒绝而不是传给布局。 */
    @Test fun rejectsUnsupportedLengthExpressions() {
        listOf("auto", "10%", "calc(2rem + 3px)", "var(--x)", "NaN", "Infinity", "-1px", "1e30px", "clamp(1rem,2vw)", "clamp(1px,calc(2px),3px)")
            .forEach { assertNull("拒绝 $it", resolveNativePluginCssLength(it)) }
    }

    /** px/rem/em/vw 的明确基准均由上下文提供。 */
    @Test fun resolvesLengthUnits() {
        val context = NativePluginStyleContext(400f, 16f, 20f)
        assertEquals(15f, resolveNativePluginCssLength("15px", context))
        assertEquals(24f, resolveNativePluginCssLength("1.5rem", context))
        assertEquals(30f, resolveNativePluginCssLength("1.5em", context))
        assertEquals(30f, resolveNativePluginCssLength("7.5vw", context))
    }

    /** 三原子项 clamp 在窄/常规/宽屏分别命中下限/中间值/上限。 */
    @Test fun clampsFontAtThreeWidths() {
        val raw = "clamp(1.9rem,7.5vw,2.5rem)"
        assertEquals(30.4f, resolveNativePluginCssLength(raw, NativePluginStyleContext(320f))!!, 0.001f)
        assertEquals(33.75f, resolveNativePluginCssLength(raw, NativePluginStyleContext(450f))!!, 0.001f)
        assertEquals(40f, resolveNativePluginCssLength(raw, NativePluginStyleContext(800f))!!, 0.001f)
        assertEquals(20f, resolveNativePluginCssLength("clamp(20px,10px,5px)"))
    }

    /** 普通 span 的字号/字重/行高/opacity/颜色无需预设 class 即生效。 */
    @Test fun parsesInlineTextStyle() {
        val spec = parseNativePluginTextSpec(props("""{"style":"font-size:2rem;font-weight:700;line-height:1.05;opacity:.8;color:#123456"}"""))
        assertEquals(32f, spec.fontSizeSp)
        assertEquals(700, spec.weight)
        assertEquals(33.6f, spec.lineHeightSp!!, 0.001f)
        assertEquals(0.8f, spec.opacity)
        assertEquals("#123456", spec.color)
    }

    /** 标题、caption、body 工具类对 div 和 span 一视同仁。 */
    @Test fun typographyClassesAreTagIndependent() {
        val value = props("""{"class":"text-h6 text-success"}""")
        assertEquals(20f, parseNativePluginTextSpec(value, "div").fontSizeSp)
        assertEquals(parseNativePluginTextSpec(value), parseNativePluginTextSpec(value, "div"))
        assertEquals(12f, parseNativePluginTextSpec(props("""{"class":"text-caption"}""")).fontSizeSp)
        assertEquals(16f, parseNativePluginTextSpec(props("""{"class":"text-body-1"}""")).fontSizeSp)
    }

    /** inline size/weight/color 覆盖类，行高 em 以当前字体而不是父字体为基准。 */
    @Test fun inlineStyleOverridesTextClass() {
        val spec = parseNativePluginTextSpec(props("""{"class":"text-h6 text-error","color":"success","style":"font-size:18px;font-weight:500;line-height:1.5em;color:rgba(1,2,3,.5)"}"""))
        assertEquals(18f, spec.fontSizeSp)
        assertEquals(500, spec.weight)
        assertEquals(27f, spec.lineHeightSp)
        assertEquals("rgba(1,2,3,.5)", spec.color)
    }

    /** 富文本可继承父字体，em 正确，opacity 是本节点因子而不是隐式重复相乘。 */
    @Test fun textInheritanceDoesNotDuplicateOpacity() {
        val parent = NativePluginTextSpec(fontSizeSp = 20f, weight = 700, color = "success", opacity = 0.5f)
        val spec = parseNativePluginTextSpec(props("""{"style":"font-size:1.5em"}"""), inherited = parent)
        assertEquals(30f, spec.fontSizeSp)
        assertEquals(700, spec.weight)
        assertEquals("success", spec.color)
        assertEquals(1f, spec.opacity)
    }

    /** 默认不截断三行，只有明确 maxLines/clamp/nowrap 才限制。 */
    @Test fun defaultAndExplicitLineClamps() {
        assertNull(parseNativePluginTextSpec(props()).maxLines)
        assertEquals(2, parseNativePluginTextSpec(props("""{"style":"-webkit-line-clamp:2"}""")).maxLines)
        assertEquals(4, parseNativePluginTextSpec(props("""{"maxLines":4}""")).maxLines)
        val nowrap = parseNativePluginTextSpec(props("""{"class":"text-truncate"}"""))
        assertEquals(1, nowrap.maxLines)
        assertFalse(nowrap.softWrap)
        assertTrue(nowrap.overflowEllipsis)
    }

    /** 字号/字重/透明度/行数的恶意大值有界，错误值不产生 NaN。 */
    @Test fun textBoundsAndNonFiniteValues() {
        val spec = parseNativePluginTextSpec(props("""{"max-lines":999999,"style":"font-size:9999px;font-weight:99999;line-height:999;opacity:-2"}"""))
        assertEquals(96f, spec.fontSizeSp)
        assertEquals(1000, spec.weight)
        assertEquals(384f, spec.lineHeightSp)
        assertEquals(0f, spec.opacity)
        assertEquals(1000, spec.maxLines)
        val invalid = parseNativePluginTextSpec(props("""{"style":"font-size:NaN;line-height:Infinity;opacity:NaN;color:url(x)"}"""))
        assertEquals(14f, invalid.fontSizeSp)
        assertNull(invalid.lineHeightSp)
        assertNull(invalid.color)
    }

    /** CSS alpha 位于末尾，不能错用 Android #aarrggbb 顺序。 */
    @Test fun cssHexAndRgbaColors() {
        assertEquals(0xffaabbccL, nativePluginCssArgb("#abc"))
        assertEquals(0x44aabbccL, nativePluginCssArgb("#abc4"))
        assertEquals(0x78123456L, nativePluginCssArgb("#12345678"))
        assertEquals(0x80010203L, nativePluginCssArgb("rgba(1,2,3,.5)"))
        assertEquals(0xffff0000L, nativePluginCssArgb("rgb(100%,0%,0%)"))
        assertNull(nativePluginCssArgb("javascript:alert(1)"))
    }

    /** 六个子项没有旧的 2..4 门槛，nowrap 不会暗自改成 wrap。 */
    @Test fun moreThanFourChildrenStayInOneNoWrapLine() {
        val spec = parseNativePluginLayout(props("""{"style":"display:flex;gap:3px"}"""))
        val items = List(6) { NativePluginFlowItem(it, 20, 10) }
        val lines = planNativePluginFlowLines(items, 60, spec.columnGapDp.toInt(), spec.wrap != NativePluginFlexWrap.NoWrap)
        assertEquals(1, lines.size)
        assertEquals(135, lines[0].mainSize)
    }

    /** 同行 baseline 以最大 ascent 和 descent 计算，不让不同字号上下错行。 */
    @Test fun baselineHeightAccountsForAscentAndDescent() {
        val items = listOf(
            NativePluginFlowItem(0, 12, 18, 14, NativePluginAlign.Baseline),
            NativePluginFlowItem(1, 100, 40, 30, NativePluginAlign.Baseline),
            NativePluginFlowItem(2, 28, 22, 14, NativePluginAlign.Baseline),
        )
        val line = planNativePluginFlowLines(items, 300, 3, false).single()
        assertEquals(30, line.baseline)
        assertEquals(40, line.crossSize)
        assertEquals(listOf(0, 1, 2), line.items.map { it.index })
    }

    /** 嵌套 nowrap 组始终不可拆，外层窄屏仅让状态整体移到下一行。 */
    @Test fun amountGroupAndStatusWrapAtomically() {
        val amount = planNativePluginFlowLines(listOf(
            NativePluginFlowItem(0, 12, 20, 15, NativePluginAlign.Baseline),
            NativePluginFlowItem(1, 110, 40, 31, NativePluginAlign.Baseline),
            NativePluginFlowItem(2, 30, 20, 15, NativePluginAlign.Baseline),
        ), 100, 3, false).single()
        assertEquals(158, amount.mainSize)
        val outerItems = listOf(NativePluginFlowItem(0, amount.mainSize, amount.crossSize), NativePluginFlowItem(1, 72, 26))
        assertEquals(1, planNativePluginFlowLines(outerItems, 260, 8, true).size)
        val narrow = planNativePluginFlowLines(outerItems, 200, 8, true)
        assertEquals(listOf(listOf(0), listOf(1)), narrow.map { it.items.map { child -> child.index } })
    }

    /** 生产同一 spacing 计算用于 between/center，溢出不制造负间距。 */
    @Test fun justifyDistributesOnlyPositiveFreeSpace() {
        assertEquals(NativePluginAxisSpacing(50f), nativePluginAxisSpacing(NativePluginJustify.Center, 200, 100, 2))
        assertEquals(NativePluginAxisSpacing(0f, 100f), nativePluginAxisSpacing(NativePluginJustify.SpaceBetween, 200, 100, 2))
        assertEquals(NativePluginAxisSpacing(), nativePluginAxisSpacing(NativePluginJustify.SpaceBetween, 100, 200, 2))
        assertEquals(NativePluginAxisSpacing(), nativePluginAxisSpacing(NativePluginJustify.SpaceBetween, 200, 100, 1))
    }

    /** sm/md 断点按 dp 边界激活，未激活继续使用 cols12，不看子树字符串。 */
    @Test fun responsiveBreakpointEdgesAndInheritance() {
        val value = node("""{"component":"VCol","props":{"cols":12,"sm":6,"md":4}}""")
        fun span(width: Float) = parseNativePluginResponsiveColumn(value, width).width
        assertEquals(NativePluginResponsiveWidth.Span(12), span(599.99f))
        assertEquals(NativePluginResponsiveWidth.Span(6), span(600f))
        assertEquals(NativePluginResponsiveWidth.Span(6), span(959.99f))
        assertEquals(NativePluginResponsiveWidth.Span(4), span(960f))
        assertEquals(NativePluginResponsiveWidth.Span(4), span(1600f))
    }

    /** 只有 md 声明的列在手机保持弹性，宽屏应用 md。 */
    @Test fun breakpointOnlyColumnAndMissingCols() {
        val value = node("""{"component":"VCol","props":{"md":6}}""")
        assertEquals(NativePluginResponsiveWidth.Flex, parseNativePluginResponsiveColumn(value, 360f).width)
        assertEquals(NativePluginResponsiveWidth.Span(6), parseNativePluginResponsiveColumn(value, 960f).width)
        assertEquals(NativePluginResponsiveWidth.Flex, parseNativePluginResponsiveColumn(node("""{"component":"VCol"}"""), 360f).width)
    }

    /** cols3/3 只用 6/12，显式保留另外一半空白，单 cols6 不铺满。 */
    @Test fun spansNeverRenormalizeAndSingleHalfStaysHalf() {
        val row = planNativePluginResponsiveGrid(columns("""[{"component":"VCol","props":{"cols":3}},{"component":"VCol","props":{"cols":3}}]"""), 360f).single()
        assertEquals(6, row.remainingSpans)
        assertEquals(listOf(3, 3), row.columns.map { (it.width as NativePluginResponsiveWidth.Span).cols })
        val half = planNativePluginResponsiveGrid(listOf(node("""{"component":"VCol","props":{"cols":6}}""")), 360f).single()
        assertEquals(6, half.remainingSpans)
        assertEquals(NativePluginResponsiveWidth.Span(6), half.columns.single().width)
    }

    /** 半宽图表/表格不被子树类型强制整行。 */
    @Test fun chartAndTableKeepExplicitSpan() {
        val nodes = columns("""[{"component":"VCol","props":{"cols":6},"content":[{"component":"VApexChart"}]},{"component":"VCol","props":{"cols":6},"content":[{"component":"VTable"}]}]""")
        val row = planNativePluginResponsiveGrid(nodes, 360f).single()
        assertEquals(2, row.columns.size)
        assertEquals(0, row.remainingSpans)
        assertTrue(row.columns.all { it.width == NativePluginResponsiveWidth.Span(6) })
    }

    /** 跨度溢出折行后每行仍是自己的绝对跨度，而不是 fullWidthSingle。 */
    @Test fun spanOverflowWrapsWithoutBecomingFullWidth() {
        val rows = planNativePluginResponsiveGrid(columns("""[{"component":"VCol","props":{"cols":6}},{"component":"VCol","props":{"cols":8}}]"""), 360f)
        assertEquals(listOf(6, 4), rows.map { it.remainingSpans })
    }

    /** auto/Flex/auto 不被纯 plan 预先改成三等份。 */
    @Test fun autoFlexAutoPoliciesRemainDistinct() {
        val row = planNativePluginResponsiveGrid(columns("""[{"component":"VCol","props":{"cols":"auto"}},{"component":"VCol"},{"component":"VCol","props":{"cols":"auto"}}]"""), 360f).single()
        assertEquals(listOf(NativePluginResponsiveWidth.Auto, NativePluginResponsiveWidth.Flex, NativePluginResponsiveWidth.Auto), row.columns.map { it.width })
    }

    /** offset/order 支持断点和 camelCase，order 相同保持原始顺序。 */
    @Test fun offsetsAndStableResponsiveOrder() {
        val nodes = columns("""[{"component":"VCol","props":{"cols":3,"order":2}},{"component":"VCol","props":{"cols":3,"order":1,"offset":1,"offset-sm":2,"orderSm":0}},{"component":"VCol","props":{"cols":3,"order":2}}]""")
        val mobile = planNativePluginResponsiveColumns(nodes, 360f)
        assertEquals(listOf(1, 0, 2), mobile.map { it.sourceIndex })
        assertEquals(1, mobile[0].offset)
        val wide = planNativePluginResponsiveColumns(nodes, 600f)
        assertEquals(0, wide[0].order)
        assertEquals(2, wide[0].offset)
        assertEquals(1, planNativePluginResponsiveGrid(nodes, 600f).size)
    }

    /** 隐藏/脚本列不占栅格份额，也不进入后续渲染回调。 */
    @Test fun responsivePlannerFiltersHiddenAndUnsafeNodes() {
        val nodes = columns("""[{"component":"VCol","props":{"cols":12,"class":"d-none"}},{"component":"script"},{"component":"VCol","props":{"cols":6}}]""")
        val row = planNativePluginResponsiveGrid(nodes, 360f).single()
        assertEquals(1, row.columns.size)
        assertEquals(6, row.remainingSpans)
        assertEquals(2, row.columns.single().sourceIndex)
    }

    /** 非法断点宽度/跨度不会抛异常或输出无界跨度。 */
    @Test fun invalidResponsiveValuesFallBackSafely() {
        val spec = parseNativePluginResponsiveColumn(node("""{"component":"VCol","props":{"cols":99,"sm":"NaN","offset":999,"order":999999}}"""), Float.NaN)
        assertEquals(NativePluginResponsiveWidth.Span(12), spec.width)
        assertEquals(11, spec.offset)
        assertEquals(1000, spec.order)
        assertTrue(planNativePluginResponsiveGrid(emptyList(), Float.POSITIVE_INFINITY).isEmpty())
    }

    /** 阿里云公开结构只断言通用规格，不在生产代码识别金额、插件名或币种。 */
    @Test fun aliyunAmountFixtureParsesNestedFlexAndLargeNumber() {
        val input = javaClass.getResourceAsStream("/plugin-dashboard/aliyunbalance-synthetic.json")!!.bufferedReader().use { Json.parseToJsonElement(it.readText()) }
        val layouts = mutableListOf<NativePluginLayoutSpec>()
        val texts = mutableListOf<NativePluginTextSpec>()
        fun visit(element: kotlinx.serialization.json.JsonElement) {
            when (element) {
                is kotlinx.serialization.json.JsonArray -> element.forEach(::visit)
                is JsonObject -> {
                    (element["props"] as? JsonObject)?.let { value ->
                        layouts += parseNativePluginLayout(value)
                        texts += parseNativePluginTextSpec(value)
                    }
                    element.values.forEach(::visit)
                }
                else -> Unit
            }
        }
        visit(input)
        assertTrue(layouts.any { it.display == NativePluginDisplay.Flex && it.align == NativePluginAlign.Baseline && it.wrap == NativePluginFlexWrap.NoWrap && it.columnGapDp == 3f })
        assertTrue(layouts.any { it.wrap == NativePluginFlexWrap.Wrap && it.justify == NativePluginJustify.Center })
        assertTrue(texts.any { it.fontSizeSp > 30f && it.weight == 700 && it.lineHeightSp != null })
    }
}
