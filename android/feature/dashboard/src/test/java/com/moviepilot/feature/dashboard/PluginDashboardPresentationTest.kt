package com.moviepilot.feature.dashboard

import org.junit.Assert.*
import org.junit.Test

/** 调度属性解析与保旧文案均为纯函数，不依赖插件渲染器或 Android 平台。 */
class PluginDashboardPresentationTest {
    @Test fun rootAndWrappedDataAttrsAreSupported() {
        assertEquals(6_000L, pluginDashboardRefreshIntervalMs("""{"attrs":{"refresh":6}}"""))
        assertEquals(7_000L, pluginDashboardRefreshIntervalMs("""{"data":{"attrs":{"refresh":7}}}"""))
    }

    @Test fun numericStringsAndFractionalSecondsAreSupported() {
        assertEquals(8_250L, pluginDashboardRefreshIntervalMs("""{"attrs":{"refresh":"8.25"}}"""))
        assertEquals(5_001L, pluginDashboardRefreshIntervalMs("""{"attrs":{"refresh":5.0001}}"""))
    }

    @Test fun positiveValuesAreClampedBeforeMillisecondConversion() {
        assertEquals(5_000L, pluginDashboardRefreshIntervalMs("""{"attrs":{"refresh":0.00001}}"""))
        assertEquals(86_400_000L, pluginDashboardRefreshIntervalMs("""{"attrs":{"refresh":1e200}}"""))
    }

    @Test fun malformedMissingOrWrongShapeNeverCreatesAnInterval() {
        listOf<String?>(null, "", "not-json", "[]", "{}", "null", """{"refresh":5}""",
            """{"attrs":[]}""", """{"attrs":{}}""", """{"data":[{"attrs":{"refresh":5}}]}""",
            """{"data":{"data":{"attrs":{"refresh":5}}}}""",
        ).forEach { assertNull(it, pluginDashboardRefreshIntervalMs(it)) }
    }

    @Test fun invalidOrNonPositiveRefreshValuesDisableAutomaticPolling() {
        listOf("0", "-1", "null", "true", "false", "[]", "{}", "\"abc\"", "\"NaN\"", "\"Infinity\"", "1e999")
            .forEach { value ->
                val json = """{"attrs":{"refresh":$value}}"""
                assertNull(json, pluginDashboardRefreshIntervalMs(json))
            }
    }

    @Test fun rootAttrsAreAuthoritativeAndNestedComponentAttrsAreIgnored() {
        assertEquals(10_000L, pluginDashboardRefreshIntervalMs("""{"attrs":{"refresh":10},"data":{"attrs":{"refresh":5}}}"""))
        assertNull(pluginDashboardRefreshIntervalMs("""{"attrs":{"refresh":0},"data":{"attrs":{"refresh":5}}}"""))
        assertNull(pluginDashboardRefreshIntervalMs("""{"elements":[{"attrs":{"refresh":5}}]}"""))
    }

    @Test fun loadingWithCachedBodyNeverHidesPreviousContent() {
        assertEquals("正在获取", pluginDashboardStatusLabel(PluginDashboardCardState(loading = true), true))
        assertEquals("正在更新 · 显示上次内容", pluginDashboardStatusLabel(PluginDashboardCardState(body = "{}", loading = true), true))
    }

    @Test fun failureClearlyDistinguishesMissingAndPreservedBody() {
        assertEquals("更新失败 · 暂无内容", pluginDashboardStatusLabel(PluginDashboardCardState(error = true), true))
        assertEquals("更新失败 · 显示上次内容", pluginDashboardStatusLabel(PluginDashboardCardState(body = "{}", error = true), true))
    }

    @Test fun pausedStaleAndFreshStatusesAreExplicit() {
        assertEquals("已暂停 · 暂无内容", pluginDashboardStatusLabel(PluginDashboardCardState(), false))
        assertEquals("已暂停 · 显示上次内容", pluginDashboardStatusLabel(PluginDashboardCardState(body = "{}"), false))
        assertEquals("待更新 · 显示上次内容", pluginDashboardStatusLabel(PluginDashboardCardState(body = "{}"), true))
        assertEquals("已更新", pluginDashboardStatusLabel(PluginDashboardCardState(body = "{}", stale = false), true))
        assertEquals("等待获取", pluginDashboardStatusLabel(PluginDashboardCardState(), true))
    }
}
