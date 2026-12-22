package com.moviepilot.rustbridge

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 配置保存不再只凭 HTTP 2xx 提示成功。 */
class PluginFormSaveReceiptTest {
    /** 当前及旧版后端成功信封均接受，不要求 data 非空。 */
    @Test fun acceptsExplicitBooleanSuccess() {
        assertTrue(isPluginFormSaveSuccessful(200, """{"success":true,"message":"","data":null}"""))
        assertTrue(isPluginFormSaveSuccessful(201, """{"success":true}"""))
    }

    /** HTTP 200 的业务拒绝必须保留草稿。 */
    @Test fun rejectsBusinessFailure() {
        assertFalse(isPluginFormSaveSuccessful(200, """{"success":false,"message":"invalid"}"""))
    }

    /** 任何非 2xx 均失败。 */
    @Test fun rejectsHttpFailureEvenWithSuccessBody() {
        for (status in listOf(302, 400, 401, 403, 422, 500)) assertFalse(isPluginFormSaveSuccessful(status, """{"success":true}"""))
    }

    /** 空正文、HTML、无状态对象或数组不能伪装成成功。 */
    @Test fun rejectsMissingOrMalformedReceipt() {
        for (body in listOf("", "<html>gateway</html>", "{}", "[]", "null", "{broken}")) assertFalse(isPluginFormSaveSuccessful(200, body))
    }

    /** 字符串 true、数字和 null 不属于协议声明的布尔 success。 */
    @Test fun requiresBooleanSuccess() {
        for (value in listOf("\"true\"", "1", "null", "{}", "[]")) assertFalse(isPluginFormSaveSuccessful(200, "{\"success\":$value}"))
    }
}
