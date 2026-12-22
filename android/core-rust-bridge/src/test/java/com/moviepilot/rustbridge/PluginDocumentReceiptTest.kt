package com.moviepilot.rustbridge

import org.junit.Assert.*
import org.junit.Test

/** 插件文档验收的纯 JVM 回归，失败响应不能替换旧页面，同时兼容无信封文档。 */
class PluginDocumentReceiptTest {
    /** 普通对象和数组均为合法文档，原始正文必须保留而不是在验收时改写。 */
    @Test fun acceptsBareObjectsAndArraysWithoutNormalizingBody() {
        for (body in listOf("{}", "[]", """{"enabled":false,"nested":{"value":1}}""", """[{"component":"VRow"},null,1]""", " \n { \"conf\" : { \"enabled\" : false } } \n")) {
            assertEquals(body, validPluginDocumentOrNull(200, body))
        }
    }

    /** 标准成功信封里的 data 对象或数组都有效，返回值仍是完整信封供后续解析。 */
    @Test fun acceptsSuccessfulEnvelopeWithObjectOrArrayData() {
        for (data in listOf("{}", "[]", """{"conf":{"enabled":false}}""", """[{"component":"VCard"}]""")) {
            val body = "{\"success\":true,\"message\":\"ok\",\"data\":$data}"
            for (status in listOf(200, 201, 202, 299)) {
                assertEquals("HTTP $status: $body", body, validPluginDocumentOrNull(status, body))
            }
        }
    }

    /** 非 2xx 无论正文多么像合法对象或成功信封都不得发布。 */
    @Test fun rejectsHttpFailureEvenWithValidDocumentOrSuccessEnvelope() {
        for (status in listOf(0, 199, 300, 302, 400, 401, 403, 422, 500)) {
            for (body in listOf("{}", "[]", """{"success":true,"data":{"conf":{}}}""")) {
                assertNull("HTTP $status: $body", validPluginDocumentOrNull(status, body))
            }
        }
    }

    /** 根 success:false 是业务失败，不能被 data 或直接 conf/page 伪装成文档。 */
    @Test fun rejectsBusinessFailureDespiteDocumentShapedFields() {
        for (body in listOf(
            """{"success":false}""",
            """{"success":false,"data":{"conf":{"enabled":true}}}""",
            """{"success":false,"data":[]}""",
            """{"success":false,"conf":{}}""",
            """{"success":false,"page":[]}""",
        )) assertNull(body, validPluginDocumentOrNull(200, body))
    }

    /** 显式 success 只能是布尔 true，数字、字符串、null 和容器均拒绝。 */
    @Test fun rejectsIncorrectSuccessTypesEvenWithValidData() {
        for (value in listOf("\"true\"", "\"false\"", "1", "0", "null", "{}", "[]")) {
            val body = "{\"success\":$value,\"data\":{\"conf\":{}}}"
            assertNull(body, validPluginDocumentOrNull(200, body))
        }
    }

    /** HTML、无效 JSON、JSON null 与所有标量都不能作为页面或表单发布。 */
    @Test fun rejectsHtmlMalformedJsonNullAndScalarValues() {
        for (body in listOf("", "   ", "<html>gateway error</html>", "{broken}", "{", "[", "{\"conf\":", "null", "\"text\"", "true", "false", "42")) {
            assertNull(body, validPluginDocumentOrNull(200, body))
        }
    }

    /** 树解析器可能宽松接受未加引号字面量，但这些无效 JSON 文档仍不得发布。 */
    @Test fun rejectsBarewordValuesInsideOtherwiseDocumentShapedJson() {
        for (body in listOf(
            """{"conf":undefined}""",
            """{"page":[bad]}""",
            """{"success":true,"data":{"count":NaN}}""",
        )) assertNull(body, validPluginDocumentOrNull(200, body))
    }

    /** 标准成功信封的 data:null 不表示成功取得文档，不能清空已经展示的内容。 */
    @Test fun rejectsSuccessfulEnvelopeWhoseDataIsNull() {
        val body = """{"success":true,"message":"ok","data":null}"""
        assertNull(validPluginDocumentOrNull(200, body))
    }

    /** success:true 也不能把 data 内的字符串、布尔或数字升级为文档。 */
    @Test fun rejectsSuccessfulEnvelopeWithScalarData() {
        for (data in listOf("\"document\"", "true", "false", "0", "42")) {
            val body = "{\"success\":true,\"data\":$data}"
            assertNull(body, validPluginDocumentOrNull(200, body))
        }
    }

    /** 旧版直接 conf/page 格式无需 data；同时兼容成功标志与多余的 data:null。 */
    @Test fun acceptsDirectConfAndPageCompatibilityDocuments() {
        for (body in listOf(
            """{"conf":{"enabled":false}}""",
            """{"page":[{"component":"VCard"}]}""",
            """{"conf":{},"page":[]}""",
            """{"success":true,"conf":{"enabled":false}}""",
            """{"success":true,"page":[]}""",
            """{"success":true,"data":null,"conf":{}}""",
            """{"success":true,"data":null,"page":[]}""",
        )) assertEquals(body, validPluginDocumentOrNull(200, body))
    }

    /** 204 没有正文不是文档读取成功，避免把动作响应的兼容规则混入刷新验收。 */
    @Test fun rejectsEmpty204DocumentResponse() {
        assertNull(validPluginDocumentOrNull(204, ""))
    }
}
