package com.moviepilot.pluginhost

import java.util.Base64
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 阿里云余额 v1.6.14 真实节点结构回归；数据与 PNG 为本地合成，不读取余额/凭据或执行动作。 */
class NativePluginAliyunDashboardTest {
    /** 解析单个合成节点，直接交给生产节点规划入口。 */
    private fun obj(raw: String) = Json.parseToJsonElement(raw).jsonObject

    /** 读取随测试打包的阿里云余额结构夹具，不访问网络或真实账号。 */
    private fun cases(): JsonArray {
        val stream = requireNotNull(javaClass.getResourceAsStream("/plugin-dashboard/aliyunbalance-synthetic.json"))
        val suite = stream.bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject }
        return suite["cases"]!!.jsonArray
    }

    /** 按场景标识返回夹具中的仪表盘响应。 */
    private fun payload(id: String): JsonObject = cases().map { it.jsonObject }
        .first { (it["id"] as JsonPrimitive).content == id }["payload"]!!.jsonObject

    /** 取出响应首行，检查插件原始 Logo 包装结构。 */
    private fun logoNode(id: String): JsonObject = payload(id)["elements"]!!.jsonArray[0].jsonObject

    /** 必须经生产 VBtn 规划入口保留 VImg，tooltip 不可替代可视图片。 */
    @Test fun realVbtnShapeKeepsLogoInsteadOfTooltipText() {
        val row = logoNode("head-vbtn-vimg-normal")
        val button = row.vuetifyChildren().single().jsonObject
        val plan = planVuetifyButtonNode(button)
        assertNull(plan.text)
        assertNull(plan.api)
        assertEquals("GET", plan.method)
        assertEquals("VImg", (plan.children.single().jsonObject["component"] as JsonPrimitive).content)
        assertTrue(isVuetifyCenteredContent(row["props"]!!.jsonObject))
    }

    /** 独立保存宽图的 120×33、Fit 和 6dp 圆角，不回退为正方形或 148dp 默认图。 */
    @Test fun realLogoRetainsExplicitDimensionsAndContain() {
        val button = logoNode("head-vbtn-vimg-normal").vuetifyChildren().single().jsonObject
        val image = planVuetifyButtonNode(button).children.single().jsonObject
        val props = image["props"]!!.jsonObject
        val spec = parseVuetifyImage(props)
        assertEquals(120f, spec.widthDp)
        assertEquals(33f, spec.heightDp)
        assertFalse(spec.cover)
        assertEquals(NativePluginRoundedSpec(6f, false), spec.rounded)
        val uri = (props["src"] as JsonPrimitive).content
        assertEquals(uri, resolveVuetifyImageSource(uri) { it })
        val bytes = Base64.getDecoder().decode(uri.substringAfter(','))
        assertEquals(159, bytes.size)
        assertEquals(listOf(137, 80, 78, 71, 13, 10, 26, 10), bytes.take(8).map { it.toInt() and 255 })
        /** 按 PNG 大端字节序读取 IHDR 中的宽高。 */
        fun int32(offset: Int): Int = (offset until offset + 4).fold(0) { result, index -> (result shl 8) or (bytes[index].toInt() and 255) }
        assertEquals(604, int32(16))
        assertEquals(166, int32(20))
    }

    /** 没有余额记录不应影响 logo 显示；资源缺失则插件原输出本就没有 logo。 */
    @Test fun noRecordAndMissingLogoAreDistinguished() {
        val present = payload("head-vbtn-vimg-no-record")["elements"]!!.jsonArray
        val row = present.first().jsonObject
        assertEquals(1, planVuetifyButtonNode(row.vuetifyChildren().single().jsonObject).children.size)
        val missing = payload("head-logo-missing-no-record")["elements"]!!.jsonArray
        assertEquals(1, missing.size)
        assertEquals("VAlert", (missing.single().jsonObject["component"] as JsonPrimitive).content)
    }

    /** 人工 a/img 兼容用例单独标注，不冒充上游 VBtn/VImg 输出。 */
    @Test fun syntheticAnchorAliasCaseAlsoKeepsImage() {
        val row = logoNode("compat-a-img-not-upstream")
        val anchor = row.vuetifyChildren().single().jsonObject
        val plan = planVuetifyTextNode(anchor)
        assertEquals(1, plan.children.size)
        assertEquals("VImg", normalizeVuetifyDataComponent((plan.children.single().jsonObject["component"] as JsonPrimitive).content))
    }

    /** 普通 API 文字按钮保持旧标签、方法、参数和点击优先级。 */
    @Test fun textApiButtonKeepsExistingActionContract() {
        val plan = planVuetifyButtonNode(obj("""{"component":"VBtn","props":{"title":"运行","api":"/fallback","method":"GET"},"events":{"click":{"api":"/refresh","method":"POST","params":{"sample":true}}}}"""))
        assertEquals("运行", plan.text)
        assertTrue(plan.children.isEmpty())
        assertEquals("/refresh", plan.api)
        assertEquals("POST", plan.method)
        assertEquals("""{"sample":true}""", plan.paramsJson)
    }

    /** 图片 API 按钮保留动作且不聚合重复子文字，规划期间不执行任何 callback。 */
    @Test fun richApiButtonKeepsChildrenAndAction() {
        val plan = planVuetifyButtonNode(obj("""{"component":"VBtn","text":"刷新","props":{"api":"/refresh"},"content":[{"component":"VImg","props":{"src":"https://example.invalid/x.png"}},{"component":"span","text":"状态"}]}"""))
        assertEquals("刷新", plan.text)
        assertEquals(2, plan.children.size)
        assertEquals("/refresh", plan.api)
        assertEquals("GET", plan.method)
        assertNull(plan.paramsJson)
    }

    /** 纯文字按钮仍支持无 text 的子节点回退和空白执行文案。 */
    @Test fun plainButtonFallbackRemainsStable() {
        assertEquals("子文字", planVuetifyButtonNode(obj("""{"component":"VBtn","content":[{"component":"span","text":"子文字"}]}""")).text)
        assertEquals("执行", planVuetifyButtonNode(obj("""{"component":"VBtn"}""")).text)
    }

    /** 居中只读取显式 CSS/类标记；相对定位本身不改变进度条布局。 */
    @Test fun centeringIsExplicitAndNarrow() {
        assertTrue(isVuetifyCenteredContent(obj("""{"style":"display:flex;justify-content:center"}""")))
        assertTrue(isVuetifyCenteredContent(obj("""{"class":"d-flex justify-center"}""")))
        assertTrue(isVuetifyCenteredContent(obj("""{"style":"text-align:center"}""")))
        assertFalse(isVuetifyCenteredContent(obj("""{"style":"position:relative;height:8px"}""")))
        assertFalse(isVuetifyCenteredContent(obj("""{"class":"not-justify-center"}""")))
    }
}
