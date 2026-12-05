package com.moviepilot.pluginhost

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assert.*
import org.junit.Test

/** 使用实际多行规则与边界文本，回归草稿编码、失败中止及异步保存水位。 */
class NativePluginFormDraftTest {
    private val noFields = JsonArray(emptyList())
    private fun field(key: String, component: String, props: JsonObject = JsonObject(emptyMap())) = buildJsonObject {
        put("modelKey", key)
        put("component", component)
        put("rawProps", props)
    }
    private fun patch(original: JsonObject, edits: Map<String, String>, fields: JsonArray = noFields): JsonObject =
        buildNativePluginFormPatch(original, original.mapValues { nativePluginDraftText(it.value) } + edits, fields)
    private fun merge(original: String, changes: String): String =
        JsonObject(Json.parseToJsonElement(original).jsonObject + Json.parseToJsonElement(changes).jsonObject).toString()

    /** 真实插件默认多行 YAML 不编辑，仅改开关也必须完整提交而非回退旧模型。 */
    @Test fun actualMultilineDefaultsSaveWhenOnlyToggleChanges() = runBlocking {
        val original = Json.parseToJsonElement(checkNotNull(javaClass.getResource("/plugin-form-multiline-defaults.json")).readText()).jsonObject
        assertEquals(32, original["spec_text"]!!.jsonPrimitive.content.count { it == '\n' })
        var submitted: JsonObject? = null
        assertTrue(submitNativePluginForm(original, original.mapValues { nativePluginDraftText(it.value) } + ("enabled" to "true"), noFields, merge = ::merge) {
            submitted = Json.parseToJsonElement(it).jsonObject
            true
        })
        assertEquals(true, submitted!!["enabled"]!!.jsonPrimitive.booleanOrNull)
        assertEquals(original["spec_text"], submitted!!["spec_text"])
        assertEquals(original - "enabled", submitted!! - "enabled")
    }

    /** 键名及全部 JSON 控制符经过标准转义，UTF-8/emoji/引号/反斜杠精确往返。 */
    @Test fun escapesKeysAndAllControlCharactersWithoutChangingUnicode() {
        val key = "key\"\\\n\t"
        val text = "中文 🇭🇰 😋 \"quotes\" \\path\r\n\t\b\u000C" + (0..31).map { it.toChar() }.joinToString("")
        val result = patch(buildJsonObject { put(key, "old") }, mapOf(key to text))
        assertEquals(text, Json.parseToJsonElement(result.toString()).jsonObject[key]!!.jsonPrimitive.content)
        assertFalse(result.toString().any { it.code < 32 })
    }

    /** 原本为字符串的布尔、null、容器及数字外观始终保持字符串。 */
    @Test fun doesNotGuessTypesFromStringAppearance() {
        for (text in listOf("true", "false", "null", "[1,2]", "{\"x\":1}", "[broken]", "9007199254740993")) {
            val result = patch(buildJsonObject { put("text", "old") }, mapOf("text" to text))
            assertEquals(JsonPrimitive(text), result["text"])
        }
    }

    /** 未编辑的 null、未知字段、嵌套容器与 64 位大整数不能在字符串草稿往返中丢失。 */
    @Test fun preservesUneditedTypesUnknownKeysAndLargeIntegers() {
        val original = Json.parseToJsonElement("""{"null":null,"literal":"null","huge":9223372036854775807,"future":{"id":9007199254740993},"array":[1,true,null],"decimal":1.25,"enabled":false}""").jsonObject
        val result = patch(original, mapOf("enabled" to "true"))
        assertEquals(original - "enabled", result - "enabled")
        assertEquals("", nativePluginDraftText(JsonNull))
        assertEquals("null", nativePluginDraftText(JsonPrimitive("null")))
    }

    /** 修改已有数字用 JSON 数字词法解析，不经 Double 丢失整数精度。 */
    @Test fun preservesEditedIntegerAndDecimalLexemes() {
        val original = Json.parseToJsonElement("""{"count":1,"ratio":0.5}""").jsonObject
        val result = patch(original, mapOf("count" to "9007199254740993", "ratio" to "1.25e-3"))
        assertEquals("9007199254740993", result["count"]!!.jsonPrimitive.content)
        assertEquals("1.25e-3", result["ratio"]!!.jsonPrimitive.content)
        assertFalse(result["count"]!!.jsonPrimitive.isString)
    }

    /** 默认为 null 或尚无默认值的控件遵循显式布尔/数字/多选声明。 */
    @Test fun usesControlMetadataForNullableAndMissingValues() {
        val fields = JsonArray(listOf(field("flag", "VSwitch"), field("count", "VTextField", buildJsonObject { put("type", "number") }),
            field("tags", "VSelect", buildJsonObject { put("multiple", true) })))
        val result = patch(buildJsonObject { put("flag", JsonNull); put("count", JsonNull) },
            mapOf("flag" to "true", "count" to "12", "tags" to "[\"a\",\"b\"]"), fields)
        assertEquals(JsonPrimitive(true), result["flag"])
        assertEquals(JsonPrimitive(12), result["count"])
        assertTrue(result["tags"] is JsonArray)
    }

    /** 多选选项文本内含换行、引号和路径时编码有效，数字选项沿用服务器类型。 */
    @Test fun encodesMultipleChoiceValuesAndKeepsNumericOptionsTyped() {
        val item = "line\n\t\"quoted\"\\path"
        val fields = JsonArray(listOf(buildJsonObject {
            put("modelKey", "tags"); put("component", "VSelect"); put("multiple", true)
            put("items", JsonArray(listOf(JsonPrimitive(2), JsonPrimitive(item))))
        }))
        val original = Json.parseToJsonElement("""{"tags":[1]}""").jsonObject
        val values = JsonArray(listOf(JsonPrimitive(2), JsonPrimitive(item)))
        val result = buildNativePluginFormPatch(original, mapOf("tags" to values.toString()), fields, mapOf("tags" to values))
        assertEquals(values, result["tags"])
    }

    /** 数组/对象按已知模型类型解析，不再接受无效的启发式原始 JSON。 */
    @Test fun editsKnownArrayAndObjectValues() {
        val original = Json.parseToJsonElement("""{"list":[1],"object":{"x":1}}""").jsonObject
        val result = patch(original, mapOf("list" to "[2,true]", "object" to "{\"x\":2}"))
        assertEquals(Json.parseToJsonElement("[2,true]"), result["list"])
        assertEquals(Json.parseToJsonElement("{\"x\":2}"), result["object"])
    }

    /** 无效数字/布尔/容器抛错，不能退回旧值。 */
    @Test fun rejectsInvalidTypedDraftValues() {
        val cases = listOf("{\"count\":1}" to mapOf("count" to "NaN"), "{\"count\":1}" to mapOf("count" to "01"),
            "{\"flag\":true}" to mapOf("flag" to "yes"), "{\"tags\":[1]}" to mapOf("tags" to "[bad]"),
            "{\"object\":{}}" to mapOf("object" to "[]"))
        for ((original, edits) in cases) assertTrue(runCatching { patch(Json.parseToJsonElement(original).jsonObject, edits) }.isFailure)
    }

    /** 编码失败不调用合并或网络保存。 */
    @Test fun encodingFailureNeverReachesNetwork() = runBlocking {
        var merged = false
        var saved = false
        val result = runCatching {
            submitNativePluginForm(Json.parseToJsonElement("{\"count\":1}").jsonObject, mapOf("count" to "bad"), noFields,
                merge = { _, _ -> merged = true; "{}" }, save = { saved = true; true })
        }
        assertTrue(result.isFailure); assertFalse(merged); assertFalse(saved)
    }

    /** Rust 合并异常不调用保存，也不把加载时的旧模型当作成功结果。 */
    @Test fun mergeFailureNeverSubmitsOriginalModel() = runBlocking {
        var saved = false
        val result = runCatching {
            submitNativePluginForm(JsonObject(emptyMap()), mapOf("text" to "a\nb"), noFields,
                merge = { _, _ -> error("synthetic merge failure") }, save = { saved = true; true })
        }
        assertTrue(result.isFailure); assertFalse(saved)
    }

    /** 合并结果不是对象时也禁止网络写入。 */
    @Test fun invalidMergedDocumentNeverReachesNetwork() = runBlocking {
        var saved = false
        assertTrue(runCatching { submitNativePluginForm(JsonObject(emptyMap()), emptyMap(), noFields, merge = { _, _ -> "[]" }, save = { saved = true; true }) }.isFailure)
        assertFalse(saved)
    }

    /** 保存接口业务失败向上传播为失败。 */
    @Test fun serverFailureDoesNotBecomeSuccess() = runBlocking {
        assertFalse(submitNativePluginForm(JsonObject(emptyMap()), mapOf("text" to "a\nb"), noFields, merge = ::merge) { false })
    }

    /** 取消不吞掉为普通失败或成功。 */
    @Test fun cancellationPropagates() = runBlocking {
        val failure = runCatching { submitNativePluginForm(JsonObject(emptyMap()), emptyMap(), noFields, merge = ::merge) { throw CancellationException("synthetic") } }.exceptionOrNull()
        assertTrue(failure is CancellationException)
    }

    /** 保存真正成功才推进水位。 */
    @Test fun successfulSaveClearsOnlySubmittedRevision() {
        val saving = NativePluginFormSaveState().edited().beginSave()
        assertTrue(saving.isDirty); assertTrue(saving.isSaving)
        val saved = saving.finishSave(true)
        assertFalse(saved.isDirty); assertFalse(saved.isSaving)
    }

    /** 失败保留草稿水位且允许重试。 */
    @Test fun failedSaveKeepsDirtyAndAllowsRetry() {
        val failed = NativePluginFormSaveState().edited().beginSave().finishSave(false)
        assertTrue(failed.isDirty); assertFalse(failed.isSaving)
        assertFalse(failed.beginSave().finishSave(true).isDirty)
    }

    /** 服务器还在处理旧版本时用户继续修改，旧提交成功不能清掉新草稿。 */
    @Test fun editsDuringSaveRemainDirty() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        val gate = CompletableDeferred<Boolean>()
        val job = async { gate.await() }
        state = state.edited()
        gate.complete(true)
        state = state.finishSave(job.await())
        assertTrue(state.isDirty); assertFalse(state.isSaving)
        assertFalse(state.beginSave().finishSave(true).isDirty)
    }

    /** 混合类型多选不能把 1 与字符串 "1" 合并，也不能删除未操作的历史对象或 null。 */
    @Test fun typedSelectionPreservesLegacyItemsAndExactIdentity() {
        val original = Json.parseToJsonElement("""[1,"1",true,"true",null,{"legacy":1}]""") as JsonArray
        val updated = toggleNativePluginChoice(original, JsonPrimitive("1"))
        assertEquals(Json.parseToJsonElement("""[1,true,"true",null,{"legacy":1}]"""), updated)
        assertEquals(original, toggleNativePluginChoice(toggleNativePluginChoice(original, JsonPrimitive("new\n\\path")), JsonPrimitive("new\n\\path")))
    }

    /** 历史对象单选允许选择新的普通项，自定义输入始终为字符串。 */
    @Test fun legacyObjectSelectionCanBecomeTypedOrCustomValue() {
        val original = Json.parseToJsonElement("""{"provider":{"legacy":1}}""").jsonObject
        val fields = JsonArray(listOf(field("provider", "VCombobox")))
        assertEquals(JsonPrimitive("dns_ali"), patch(original, mapOf("provider" to "dns_ali"), fields)["provider"])
        val selected = buildNativePluginFormPatch(original, mapOf("provider" to "1"), fields, mapOf("provider" to JsonPrimitive(1)))
        assertEquals(JsonPrimitive(1), selected["provider"])
        assertEquals(JsonPrimitive("true"), patch(original, mapOf("provider" to "true"), fields)["provider"])
    }

    /** 同一表单禁止重复并发提交。 */
    @Test fun duplicateSaveIsRejected() {
        val state = NativePluginFormSaveState().edited().beginSave()
        assertTrue(runCatching { state.beginSave() }.isFailure)
    }

    /** 真实保存协调函数：取消发生在回调返回 true 之后也不能发布 clean。 */
    @Test fun cancelledSuccessNeverClearsDirtyOrPublishes() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        var published = false
        val job = launch(start = CoroutineStart.UNDISPATCHED) {
            coordinateNativePluginFormSave(
                submit = { currentCoroutineContext()[Job]!!.cancel(); true },
                isCurrent = { true },
                finish = { success, publish -> state = state.finishSave(success); published = publish },
            )
        }
        job.join()
        assertTrue(state.isDirty); assertFalse(state.isSaving); assertFalse(published)
    }

    /** 表单卸载后的迟到成功不能通知替换后的页面状态。 */
    @Test fun disposedFormSuccessDoesNotPublish() = runBlocking {
        val lifetime = NativePluginFormLifetime()
        var state = NativePluginFormSaveState().edited().beginSave()
        var published = false
        val success = coordinateNativePluginFormSave(
            submit = { lifetime.dispose(); true },
            isCurrent = { lifetime.isCurrent },
            finish = { accepted, publish -> state = state.finishSave(accepted); published = publish },
        )
        assertFalse(success); assertTrue(state.isDirty); assertFalse(published)
    }

    /** 保存失败释放互斥并保留草稿，之后真实重试成功才可清除。 */
    @Test fun coordinatedFailureCanBeRetriedAndEditsDuringRequestSurvive() = runBlocking {
        var state = NativePluginFormSaveState().edited()
        suspend fun save(submit: suspend () -> Boolean): Boolean {
            state = state.beginSave()
            return coordinateNativePluginFormSave(submit, { true }) { success, _ -> state = state.finishSave(success) }
        }
        assertFalse(save { false }); assertTrue(state.isDirty)
        assertTrue(save { state = state.edited(); true }); assertTrue(state.isDirty)
        assertTrue(save { true }); assertFalse(state.isDirty)
    }
}
