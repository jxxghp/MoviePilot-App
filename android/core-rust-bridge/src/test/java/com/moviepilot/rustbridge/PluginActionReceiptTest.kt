package com.moviepilot.rustbridge

import org.junit.Assert.*
import org.junit.Test

/** 自定义插件操作回执的纯 JVM 回归，成功刷新必须兼顾 HTTP 和明确的业务状态。 */
class PluginActionReceiptTest {
    /** 根 success 为布尔 true 时即使带 data 对象也应接受标准成功信封。 */
    @Test fun acceptsBooleanSuccessWithOrWithoutDataObject() {
        for (status in listOf(200, 201, 202, 299)) {
            for (body in listOf("""{"success":true}""", """{"success":true,"data":{"value":1}}""")) {
                assertTrue("HTTP $status: $body", pluginActionReceipt(status, body).first)
            }
        }
    }

    /** HTTP 成功不能覆盖根 success:false，无论 data 是否含有看似成功的数据。 */
    @Test fun rejectsRootBusinessFailureEvenWhenHttpAndDataLookSuccessful() {
        for (body in listOf(
            """{"success":false}""",
            """{"success":false,"data":{"value":1}}""",
            """{"success":false,"data":{"success":true}}""",
        )) assertFalse(body, pluginActionReceipt(200, body).first)
    }

    /** HTTP 失败不能被任意层级的 success:true 或无信封正文挽救。 */
    @Test fun rejectsNon2xxEvenWithExplicitSuccess() {
        for (status in listOf(0, 199, 300, 302, 400, 401, 403, 422, 500)) {
            for (body in listOf("""{"success":true}""", """{"data":{"success":true}}""", "custom result")) {
                assertFalse("HTTP $status: $body", pluginActionReceipt(status, body).first)
            }
        }
    }

    /** 显式 success 只认布尔值，字符串、数字、null 和容器不能触发成功刷新。 */
    @Test fun rejectsIncorrectRootSuccessTypes() {
        for (value in listOf("\"true\"", "\"false\"", "1", "0", "null", "{}", "[]")) {
            val body = "{\"success\":$value,\"data\":{\"value\":1}}"
            assertFalse(body, pluginActionReceipt(200, body).first)
        }
    }

    /** 无根状态时兼容 data 对象里的旧版回执，但同样拒绝失败或错误类型。 */
    @Test fun nestedDataReceiptRequiresExplicitBooleanTrue() {
        assertTrue(pluginActionReceipt(200, """{"data":{"success":true}}""").first)
        for (value in listOf("false", "\"true\"", "1", "null", "{}", "[]")) {
            val body = "{\"data\":{\"success\":$value}}"
            assertFalse(body, pluginActionReceipt(200, body).first)
        }
    }

    /** 根状态是权威信封，嵌套状态不能改写根的成功与否或修复根的类型错误。 */
    @Test fun rootSuccessTakesPrecedenceOverNestedSuccess() {
        assertTrue(pluginActionReceipt(200, """{"success":true,"data":{"success":false}}""").first)
        assertFalse(pluginActionReceipt(200, """{"success":false,"data":{"success":true}}""").first)
        assertFalse(pluginActionReceipt(200, """{"success":"true","data":{"success":true}}""").first)
    }

    /** 自定义动作保留普通无信封 2xx 兼容，不把旧版文本或空响应强制升级为标准信封。 */
    @Test fun acceptsCustom2xxBodiesWithoutDeclaredReceipt() {
        for (body in listOf("", "custom result", "<html>done</html>", "{}", "[]", "null", "{broken}", """{"data":{"value":1}}""")) {
            assertEquals(body, true to "操作已执行", pluginActionReceipt(200, body))
        }
    }

    /** 无正文的 204 保持成功兼容，但显式失败仍然优先于这个 HTTP 状态。 */
    @Test fun accepts204WithoutEnvelopeButNotExplicitFailure() {
        assertEquals(true to "操作已执行", pluginActionReceipt(204, ""))
        assertFalse(pluginActionReceipt(204, """{"success":false}""").first)
    }

    /** 成功或失败均优先显示根 message，避免被 data 内部的消息覆盖。 */
    @Test fun rootMessageTakesPrecedenceOverNestedMessage() {
        assertEquals(true to "根消息", pluginActionReceipt(200, """{"success":true,"message":"根消息","data":{"message":"嵌套消息"}}"""))
        assertEquals(false to "根错误", pluginActionReceipt(200, """{"success":false,"message":"根错误","data":{"message":"嵌套错误"}}"""))
        assertEquals(false to "根消息", pluginActionReceipt(503, """{"success":true,"message":"根消息","data":{"message":"嵌套消息"}}"""))
    }

    /** 根没有消息时读取 data 的消息，没有可展示消息才使用与结果匹配的默认文案。 */
    @Test fun fallsBackToNestedMessageAndThenResultSpecificDefault() {
        assertEquals(true to "嵌套成功", pluginActionReceipt(200, """{"data":{"success":true,"message":"嵌套成功"}}"""))
        assertEquals(false to "嵌套错误", pluginActionReceipt(200, """{"success":false,"data":{"message":"嵌套错误"}}"""))
        assertEquals(true to "操作已执行", pluginActionReceipt(200, """{"success":true,"message":"  "}"""))
        assertEquals(false to "操作失败 (HTTP 200)", pluginActionReceipt(200, """{"success":false}"""))
        assertEquals(false to "操作失败 (HTTP 503)", pluginActionReceipt(503, ""))
    }
}
