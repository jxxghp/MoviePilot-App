package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.*
import org.junit.Test

/** 不加载 Android/Rust 宿主库的插件菜单真实源码契约回归。 */
class PluginMenuProtocolTest {
    private fun parse(body: String) = Json.parseToJsonElement(body)
    private fun failure(status: Int, body: String): PluginApiException {
        return runCatching { PluginMenuProtocol.checked(status, body, envelope = true) }
            .exceptionOrNull() as? PluginApiException ?: throw AssertionError("应拒绝响应：$status $body")
    }

    @Test fun mutationsRequireHttp2xxAndStrictBooleanSuccess() {
        for ((status, body) in listOf(
            500 to """{"success":true,"message":"宿主失败"}""",
            200 to """{"message":"缺少成功字段"}""",
            200 to """{"success":"true","message":"成功字段类型错误"}""",
            200 to """{"success":false,"message":"插件正忙，请稍后"}""",
            200 to "[]",
            200 to "null",
            200 to "<html>proxy error</html>",
        )) assertNotNull(failure(status, body))
        assertEquals(JsonNull, PluginMenuProtocol.checked(204, """{"success":true,"data":null}""", true))
        assertEquals("插件正忙，请稍后", failure(200, """{"success":false,"message":"插件正忙，请稍后"}""").message)
    }

    @Test fun bareQueriesAcceptActualObjectsAndArraysButRejectBusinessFailure() {
        assertTrue(PluginMenuProtocol.checked(200, "[]", false) is kotlinx.serialization.json.JsonArray)
        assertTrue(PluginMenuProtocol.checked(200, """{"url":null}""", false) is JsonObject)
        assertTrue(runCatching { PluginMenuProtocol.checked(200, """{"success":false,"data":[]}""", false) }.isFailure)
        assertTrue(runCatching { PluginMenuProtocol.checked(404, "[]", false) }.isFailure)
    }

    @Test fun oldBackend404AndDetailKeepUsefulFailureMessages() {
        assertTrue(failure(404, "{}").message!!.contains("后端"))
        assertEquals("该源插件不存在", failure(404, """{"detail":"该源插件不存在"}""").message)
        assertEquals("唯一索引冲突", failure(409, """{"message":"唯一索引冲突"}""").message)
        assertEquals("当前插件不支持", failure(200, """{"success":false,"message":"当前插件不支持"}""").message)
    }

    @Test fun runtimeCapabilitiesProjectCorrectNestedMetadata() {
        val dto = PluginMenuProtocol.capabilities(parse("""{
          "commands":[null,{}, {"cmd":"/check","desc":"检查","plugin_id":"Demo_Copy"}],
          "actions":[{"plugin_id":"Demo_Copy","plugin_name":"分身","actions":[null,{"id":"run","name":"运行"}]}],
          "services":[{"id":"daily","name":"每日","trigger":"cron[hour='3']"},42]
        }"""))
        assertEquals(PluginRuntimeCommandDto("/check", "检查", "Demo_Copy"), dto.commands.single())
        assertEquals("run", dto.actions.single().actions.single().id)
        assertEquals("cron[hour='3']", dto.services.single().trigger)
    }

    @Test fun nullAndUnexpectedDynamicValuesNeverCrashProjection() {
        val obj = parse("""{"commands":null,"actions":[],"services":{},"keys":[null,{},42],"count":null}""")
        assertEquals(PluginRuntimeCapabilitiesDto(), PluginMenuProtocol.capabilities(obj))
        assertEquals(0L, PluginMenuProtocol.summary(obj, "Demo").count)
        assertTrue(runCatching { PluginMenuProtocol.summary(JsonNull, "Demo") }.isFailure)
    }

    @Test fun dataSummaryWhitelistsKeysAndNeverRetainsRawValues() {
        val dto = PluginMenuProtocol.summary(parse("""{
          "plugin_id":"Demo_Copy","plugin_name":"分身","plugin_version":"2.0","state":false,
          "count":3,"total_chars":81,"keys_truncated":true,"raw_data":{"secret":"DO_NOT_KEEP"},
          "keys":[{"key":"api_token","value_type":"string","serialized_chars":42,"sensitive":true,"value":"DO_NOT_KEEP"},
                  {"key":"rows","value_type":"array","serialized_chars":39,"sensitive":false}]
        }"""), "Demo")
        assertEquals("Demo_Copy", dto.pluginId)
        assertEquals(3L, dto.count)
        assertEquals(81L, dto.totalChars)
        assertEquals(false, dto.state)
        assertTrue(dto.keysTruncated)
        assertEquals(PluginDataKeySummaryDto("api_token", "string", 42, true), dto.keys.first())
        assertFalse(dto.toString().contains("DO_NOT_KEEP"))
        assertFalse(dto.toString().contains("raw_data"))
    }

    @Test fun dataSummaryRejectsInvalidCountsAndUnknownValueTypes() {
        val dto = PluginMenuProtocol.summary(parse("""{
          "count":-1,"total_chars":"100","keys_truncated":"true",
          "keys":[{"key":"a","value_type":"number","serialized_chars":-1,"sensitive":"true"},
                  {"key":"b","value_type":"unknown","serialized_chars":"10"},
                  {"key":"bad","value_type":"secret"},{"key":null,"value_type":"object"}]
        }"""), "Fallback")
        assertEquals("Fallback", dto.pluginId)
        assertEquals(2L, dto.count)
        assertEquals(0L, dto.totalChars)
        assertFalse(dto.keysTruncated)
        assertNull(dto.keys[0].serializedChars)
        assertNull(dto.keys[1].serializedChars)
        assertFalse(dto.keys[0].sensitive)
    }

    @Test fun overviewUsesSourceIdentityAndOnlyAuthoritativeInstances() {
        val dto = PluginMenuProtocol.overview(parse("""{"plugin_id":"Demo","instances":[
          {"instance_id":"Demo","configured_level":null,"expires_at":null,"effective_level":"INFO"},
          {"instance_id":"Demo_Copy","configured_level":"DEBUG","expires_at":"2026-12-05T12:00:00Z","effective_level":"DEBUG"}] }"""),
            parse("""[{"id":"demo","plugin_name":"本体","is_enabled":false},
              {"id":"DEMO_COPY","plugin_name":"我的分身","is_default_target":true,"is_enabled":true},
              {"id":"Unrelated","plugin_name":"无关插件"}]"""), "WrongCardId")
        assertEquals("Demo", dto.pluginId)
        assertEquals(2, dto.instances.size)
        assertTrue(dto.instances.first().isHost)
        assertFalse(dto.instances.first().isEnabled)
        val clone = dto.instances.last()
        assertEquals("Demo_Copy", clone.instanceId)
        assertEquals("我的分身", clone.displayName)
        assertFalse(clone.isHost)
        assertTrue(clone.isDefaultTarget)
        assertEquals("DEBUG", clone.configuredLevel)
        assertFalse(dto.overlayFailed)
    }

    @Test fun overviewOverlayFailureDoesNotLoseAuthoritativeInstanceRows() {
        val dto = PluginMenuProtocol.overview(parse("""{"plugin_id":"Demo","instances":[
          {"instance_id":"Demo_Copy","configured_level":null,"effective_level":"WARNING"}]}"""), null, "Demo")
        assertTrue(dto.overlayFailed)
        assertEquals("Demo_Copy", dto.instances.single().displayName)
        assertEquals("WARNING", dto.instances.single().effectiveLevel)
        assertFalse(dto.instances.single().isHost)
        assertFalse(dto.instances.single().isEnabled)
        assertFalse(dto.instances.single().enabledStateKnown)
    }

    @Test fun missingEnabledStateIsUnknownUnlessRestorableProvesStopped() {
        val levels = parse("""{"plugin_id":"Demo","instances":[
          {"instance_id":"Demo","effective_level":"INFO"},{"instance_id":"Demo_Old","effective_level":"INFO"},
          {"instance_id":"Demo_Unknown","effective_level":"INFO"}]}""")
        val overlay = parse("""[{"id":"Demo","is_enabled":true},{"id":"Demo_Old","is_default_target":true},
          {"id":"Demo_Unknown","is_default_target":true}]""")
        val dto = PluginMenuProtocol.overview(levels, overlay, "Demo", listOf(
            PluginRestorableInstanceDto("demo_old", "Old", "保留的分身", null, true)))
        assertTrue(dto.instances[0].enabledStateKnown)
        assertTrue(dto.instances[0].isEnabled)
        assertTrue(dto.instances[1].enabledStateKnown)
        assertFalse(dto.instances[1].isEnabled)
        assertFalse(dto.instances[1].isDefaultTarget)
        assertFalse(dto.instances[2].enabledStateKnown)
        assertFalse(dto.instances[2].isEnabled)
        assertFalse(dto.instances[2].isDefaultTarget)
    }

    @Test fun restorableUsesBareArrayAndServerSuffixRatherThanGuessing() {
        val dto = PluginMenuProtocol.restorable(PluginMenuProtocol.checked(200, """[
          {"instance_id":"Demo_Ab12","suffix":"Ab12","plugin_name":"旧分身","plugin_desc":"保留","has_config":true},null]
        """, false)).single()
        assertEquals("Demo_Ab12", dto.instanceId)
        assertEquals("Ab12", dto.suffix)
        assertTrue(dto.hasConfig)
        assertTrue(runCatching { PluginMenuProtocol.restorable(parse("{}")) }.isFailure)
    }

    @Test fun cloneReadsActualAssignedIdAndPartialSuccessCannotBeRetriedAsFailure() {
        val created = PluginMenuProtocol.cloneOutcome(200, """{"success":true,"data":{"instance_id":"Demo_17"}}""")
        assertEquals("Demo_17", created.instanceId)
        assertFalse(created.partialSuccess)
        val partial = PluginMenuProtocol.cloneOutcome(200,
            """{"success":false,"message":"实例已创建但路由注册失败","data":{"instance_id":"Demo_18"}}""")
        assertEquals("Demo_18", partial.instanceId)
        assertTrue(partial.partialSuccess)
        assertEquals("实例已创建但路由注册失败", partial.message)
    }

    @Test fun cloneNeverTreatsNon2xxOrMissingIdAsSuccess() {
        for ((status, body) in listOf(
            500 to """{"success":true,"data":{"instance_id":"Demo_1"}}""",
            500 to """{"success":false,"data":{"instance_id":"Demo_1"}}""",
            200 to """{"success":true,"data":{}}""",
            200 to """{"success":false,"message":"后缀已被占用"}""",
            200 to """{"success":"true","data":{"instance_id":"Demo_1"}}""",
            200 to """{"data":{"instance_id":"Demo_1"}}""",
        )) assertTrue(runCatching { PluginMenuProtocol.cloneOutcome(status, body) }.isFailure)
    }

    @Test fun pydantic422KeepsAllFieldIssuesAndTheirMessage() {
        val body = """{"detail":[{"loc":["body","suffix"],"msg":"只能用字母数字"},
          {"loc":["body","suffix"],"msg":"后缀过长"},{"loc":["body","profile",0,"name"],"msg":"名称错误"},
          {"loc":["body"],"msg":"请求体错误"},{"msg":null}]}"""
        val error = runCatching { PluginMenuProtocol.cloneOutcome(422, body) }.exceptionOrNull() as PluginApiException
        assertEquals(422, error.status)
        assertEquals(listOf("只能用字母数字", "后缀过长"), error.fieldErrors["suffix"])
        assertEquals(listOf("名称错误"), error.fieldErrors["name"])
        assertEquals(listOf("请求体错误"), error.fieldErrors[""])
        assertTrue(error.message!!.contains("只能用字母数字"))
    }

    @Test fun wrapped422KeepsCurrentBackendLocationMessageAndEnvelopeMessage() {
        val error = failure(422, """{"success":false,"message":"请求参数验证失败","data":[
          {"location":["body","suffix"],"message":"只能使用ASCII字母数字","error_type":"string_pattern_mismatch"},
          {"location":["body","suffix"],"message":"不得超过20字符","error_type":"string_too_long"},
          {"location":["body","nested",0,"name"],"message":"名称无效","error_type":"value_error"}]}""")
        assertEquals("请求参数验证失败", error.message)
        assertEquals(listOf("只能使用ASCII字母数字", "不得超过20字符"), error.fieldErrors["suffix"])
        assertEquals(listOf("名称无效"), error.fieldErrors["name"])
        assertEquals(422, error.status)
    }

    @Test fun currentWrappedSuccessQueriesUnwrapLikeLegacyBareResponses() {
        val restored = PluginMenuProtocol.restorable(PluginMenuProtocol.checked(200,
            """{"success":true,"data":[{"instance_id":"Demo_Old","suffix":"Old","has_config":true}]}""", false))
        assertEquals("Demo_Old", restored.single().instanceId)
        assertTrue(PluginMenuProtocol.checked(200, """{"success":true,"data":{"url":null}}""", false) is JsonObject)
    }

    @Test fun documentationRejectsCredentialsAndUnsafeSchemes() {
        for (url in listOf(null, "", "javascript:alert(1)", "//evil.invalid/readme", "https://user:pass@example.invalid",
            "file:///etc/passwd", "https://example.invalid/a b", "https://example.invalid/\nprivate")) {
            assertNull("不应接受：$url", PluginMenuProtocol.safeUrl(url))
        }
        assertEquals("https://example.invalid/docs?q=1#readme", PluginMenuProtocol.safeUrl(" https://example.invalid/docs?q=1#readme "))
    }

    @Test fun aboutKeepsHistoryAndValidMetadataWhenDocumentationUnavailable() {
        val dto = PluginMenuProtocol.about(parse("""{"id":"Demo","plugin_name":"演示","plugin_author":"作者",
          "author_url":"https://example.invalid/author","plugin_readme":"javascript:no",
          "history":{"2.0":"支持实例","1.0":"初始版本","bad":null}}""") as JsonObject, "fallback", null, true)
        assertEquals("Demo", dto.pluginId)
        assertEquals("https://example.invalid/author", dto.authorUrl)
        assertTrue(dto.documentationUnavailable)
        assertNull(dto.readmeUrl)
        assertEquals(linkedMapOf("2.0" to "支持实例", "1.0" to "初始版本"), dto.history)
    }

    @Test fun releaseListUsesActualReadOnlySchema() {
        val dto = PluginMenuProtocol.releases(PluginMenuProtocol.checked(200, """{
          "release_supported":true,"latest_version":"3.0","current_version":"2.0","items":[
           {"version":"3.0","tag_name":"v3.0","name":"正式版","published_at":"2026-12-04T00:00:00Z",
            "body":"更新说明","asset_name":"demo.zip","is_latest":true,"is_current":false},null]}
        """, false))
        assertTrue(dto.releaseSupported)
        assertEquals("2.0", dto.currentVersion)
        assertEquals("v3.0", dto.items.single().tagName)
        assertEquals("更新说明", dto.items.single().body)
        assertTrue(dto.items.single().isLatest)
        assertFalse(dto.items.single().isCurrent)
    }
}
