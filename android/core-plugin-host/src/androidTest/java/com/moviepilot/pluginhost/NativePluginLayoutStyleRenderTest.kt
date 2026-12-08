package com.moviepilot.pluginhost

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.FirstBaseline
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** 直接运行新增通用容器；测试夹具不连接实例，宿主 Box 使用正式 modifier/基线集成契约。 */
class NativePluginLayoutStyleRenderTest {
    @get:Rule val compose = createComposeRule()
    private val bounds = mutableMapOf<String, Rect>()
    private val baselines = mutableMapOf<String, Float>()
    private fun props(json: String = "{}"): JsonObject = Json.parseToJsonElement(json).jsonObject

    /** 仅记录几何信息，不用状态写回触发重组。 */
    private fun record(key: String): Modifier = Modifier.onGloballyPositioned { coordinates: LayoutCoordinates ->
        val rect = coordinates.boundsInRoot()
        bounds[key] = rect
        baselines[key] = rect.top + coordinates[FirstBaseline]
    }

    /** 用最小 JSON 适配器调用生产 Layout/Text，不依赖正在并行修改的 Host 细节。 */
    @Composable
    private fun RenderNode(element: JsonElement, modifier: Modifier = Modifier) {
        val obj = element as? JsonObject ?: return
        val value = obj["props"] as? JsonObject ?: JsonObject(emptyMap())
        if (parseNativePluginLayout(value).hidden) return
        val text = (obj["text"] as? JsonPrimitive)?.content
        Box(modifier, propagateMinConstraints = true) {
            if (text != null) NativePluginNodeText(text, value, modifier = record(text), context = NativePluginStyleContext(400f))
            else NativePluginLayout(value, obj["content"]?.jsonArray?.toList().orEmpty(), context = NativePluginStyleContext(400f)) { child, childModifier ->
                RenderNode(child, childModifier)
            }
        }
    }

    /** 固定 CSS 像素基准但保留设备实际密度，fontScale 显式覆盖用于无障碍边界。 */
    private fun show(width: Int, fontScale: Float = 1f, content: @Composable () -> Unit) {
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, fontScale)) {
                MoviePilotTheme(NativeAppearanceStore(null)) {
                    Box(Modifier.width(width.dp)) { content() }
                }
            }
        }
        compose.waitForIdle()
    }

    private val amountTree = props("""{
        "component":"div","props":{"style":"display:flex;align-items:center;gap:8px;flex-wrap:wrap;justify-content:center"},
        "content":[
            {"component":"div","props":{"style":"display:flex;align-items:baseline;gap:3px"},"content":[
                {"component":"span","props":{"style":"font-size:.95rem;font-weight:500;opacity:.8"},"text":"¥"},
                {"component":"span","props":{"style":"font-size:clamp(1.9rem,7.5vw,2.5rem);font-weight:700;line-height:1.05"},"text":"30.86"},
                {"component":"span","props":{"style":"font-size:.95rem;margin-left:3px"},"text":"CNY"}
            ]},
            {"component":"span","props":{"style":"font-size:14px"},"text":"余额充足"}
        ]
    }""")

    /** 金额三个 span 同行、共同基线、数值明显大于单位，状态是另一个原子直接子项。 */
    @Test fun amountKeepsThreeRunsOnOneBaseline() {
        show(320) { RenderNode(amountTree) }
        compose.onNodeWithText("¥").assertIsDisplayed()
        compose.onNodeWithText("30.86").assertIsDisplayed()
        compose.onNodeWithText("CNY").assertIsDisplayed()
        compose.runOnIdle {
            assertTrue(bounds.getValue("¥").right <= bounds.getValue("30.86").left)
            assertTrue(bounds.getValue("30.86").right <= bounds.getValue("CNY").left)
            assertEquals(baselines.getValue("¥"), baselines.getValue("30.86"), 1.5f)
            assertEquals(baselines.getValue("CNY"), baselines.getValue("30.86"), 1.5f)
            assertTrue(bounds.getValue("30.86").height > bounds.getValue("CNY").height * 1.4f)
        }
    }

    /** 窄容器让状态整体下移，金额内部仍不拆行；不通过缩小字体规避大字。 */
    @Test fun narrowLayoutMovesOnlyWholeStatusToNextLine() {
        show(180) { RenderNode(amountTree) }
        compose.runOnIdle {
            assertTrue(bounds.getValue("余额充足").top >= bounds.getValue("30.86").bottom - 1f)
            assertEquals(baselines.getValue("¥"), baselines.getValue("30.86"), 1.5f)
            assertEquals(baselines.getValue("CNY"), baselines.getValue("30.86"), 1.5f)
        }
    }

    /** 系统大字体下状态可换行，但不可拆分的金额组继续沿同一基线排版。 */
    @Test fun largeFontPreservesAmountGrouping() {
        show(320, 1.5f) { RenderNode(amountTree) }
        compose.runOnIdle {
            assertEquals(baselines.getValue("¥"), baselines.getValue("30.86"), 1.5f)
            assertEquals(baselines.getValue("CNY"), baselines.getValue("30.86"), 1.5f)
            assertTrue(bounds.getValue("30.86").height > bounds.getValue("CNY").height * 1.4f)
        }
    }

    /** 两个 cols3 的宽各为父宽四分之一，剩余一半留空，不能变成各半宽。 */
    @Test fun twoQuarterColumnsLeaveHalfEmpty() {
        val children = listOf(
            props("""{"component":"VCol","text":"甲","props":{"cols":3}}"""),
            props("""{"component":"VCol","text":"乙","props":{"cols":3}}"""),
        )
        show(320) {
            NativePluginResponsiveGrid(props("""{"no-gutters":true}"""), children, modifier = record("grid")) { child, mod ->
                val text = (child["text"] as JsonPrimitive).content
                Box(mod.then(record("cell-$text")), propagateMinConstraints = true) { NativePluginNodeText(text, props()) }
            }
        }
        compose.runOnIdle {
            assertEquals(bounds.getValue("grid").width / 4, bounds.getValue("cell-甲").width, 1.5f)
            assertEquals(bounds.getValue("grid").width / 4, bounds.getValue("cell-乙").width, 1.5f)
            assertTrue(bounds.getValue("cell-乙").right <= bounds.getValue("grid").left + bounds.getValue("grid").width / 2 + 2f)
        }
    }
}
