package com.moviepilot.pluginhost

import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject

/** JSON 草稿的显示文本；仅真正的 null 显示为空，不丢失字符串 "null"。 */
internal fun nativePluginDraftText(value: JsonElement?): String = when (value) {
    null, JsonNull -> ""
    is JsonPrimitive -> value.content
    else -> value.toString()
}

private val jsonNumber = Regex("-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?")

/** 根据原模型与控件声明编码文本编辑；选择动作由独立的 JsonElement 通道保留类型。 */
private fun encodeNativePluginDraftValue(original: JsonElement?, text: String, field: JsonObject?): JsonElement {
    if (original != null && text == nativePluginDraftText(original)) return original
    val component = (field?.get("component") as? JsonPrimitive)?.content
    val props = field?.get("rawProps") as? JsonObject
    val multiple = (field?.get("multiple") as? JsonPrimitive)?.booleanOrNull == true ||
        (props?.get("multiple") as? JsonPrimitive)?.booleanOrNull == true
    val primitive = original as? JsonPrimitive
    if (component in setOf("VSelect", "VAutocomplete", "VCombobox") && !multiple && original !is JsonArray) {
        return JsonPrimitive(text) // 用户明确输入的自定义项，不从历史对象或字符串外观猜类型。
    }
    if (component == "VSwitch" || component == "VCheckbox" ||
        (primitive != null && !primitive.isString && primitive.booleanOrNull != null)) {
        return when (text) {
            "true" -> JsonPrimitive(true)
            "false" -> JsonPrimitive(false)
            else -> error("开关值无效")
        }
    }
    if (original is JsonArray || multiple) {
        return parseNativePluginContainer(text).also { require(it is JsonArray) { "多选值必须是数组" } }
    }
    if (original is JsonObject) {
        return parseNativePluginContainer(text).also { require(it is JsonObject) { "配置值必须是对象" } }
    }
    if (primitive?.isString == true) return JsonPrimitive(text)
    val numberControl = component == "VSlider" || component == "VRangeSlider" ||
        (props?.get("type") as? JsonPrimitive)?.content == "number"
    if ((primitive != null && primitive != JsonNull && !primitive.isString) || numberControl) {
        require(jsonNumber.matches(text)) { "数字格式无效" }
        return Json.parseToJsonElement(text)
    }
    return JsonPrimitive(text)
}

/** 拒绝解析器接受的未加引号字面量，避免无效多选内容被规范化后悄悄提交。 */
private fun parseNativePluginContainer(text: String): JsonElement {
    /** 逐层校验容器里的原始值，避免非标准字面量被宽松解析器接受。 */
    fun validate(value: JsonElement) {
        when (value) {
            is JsonArray -> value.forEach(::validate)
            is JsonObject -> value.values.forEach(::validate)
            is JsonPrimitive -> require(value.isString || value == JsonNull || value.booleanOrNull != null || jsonNumber.matches(value.content))
        }
    }
    return Json.parseToJsonElement(text).also(::validate)
}

/** 多选按 JSON 值身份增删，保留未操作的历史对象、null、顺序及混合类型。 */
internal fun toggleNativePluginChoice(current: JsonArray, choice: JsonElement): JsonArray =
    if (choice in current) JsonArray(current.filterNot { it == choice }) else JsonArray(current + choice)

/** 实时模型与保存共用的标准 JSON 编码，正确转义键名、换行、Tab、引号及反斜杠。 */
internal fun buildNativePluginFormPatch(
    original: JsonObject,
    draft: Map<String, String>,
    fields: JsonArray,
    typedEdits: Map<String, JsonElement> = emptyMap(),
): JsonObject {
    val fieldsByKey = fields.mapNotNull { it as? JsonObject }.associateBy {
        (it["modelKey"] as? JsonPrimitive)?.content
    }
    return buildJsonObject {
        draft.forEach { (key, text) -> put(key, typedEdits[key] ?: encodeNativePluginDraftValue(original[key], text, fieldsByKey[key])) }
    }
}

/** 编码或 Rust 合并失败时直接抛出，绝不回退旧模型并调用保存接口。 */
internal suspend fun submitNativePluginForm(
    original: JsonObject,
    draft: Map<String, String>,
    fields: JsonArray,
    typedEdits: Map<String, JsonElement> = emptyMap(),
    merge: (String, String) -> String,
    save: suspend (String) -> Boolean,
): Boolean {
    val patch = buildNativePluginFormPatch(original, draft, fields, typedEdits)
    val merged = merge(original.toString(), patch.toString())
    require(Json.parseToJsonElement(merged) is JsonObject) { "合并后的配置不是对象" }
    return save(merged)
}

/** 保存水位：阻止重复提交，失败保留草稿，旧提交成功不会清除保存期间的新编辑。 */
internal data class NativePluginFormSaveState(
    val revision: Long = 0,
    val savedRevision: Long = 0,
    val savingRevision: Long? = null,
) {
    val isDirty: Boolean get() = revision != savedRevision
    val isSaving: Boolean get() = savingRevision != null

    /** 每次用户编辑推进版本，包括修改后又改回原值。 */
    fun edited(): NativePluginFormSaveState = copy(revision = revision + 1)

    /** 同一表单只允许一个在途保存，记录本次提交的版本。 */
    fun beginSave(): NativePluginFormSaveState {
        check(!isSaving) { "配置正在保存" }
        return copy(savingRevision = revision)
    }

    /** 仅成功的提交推进已保存水位，保留其后产生的新编辑。 */
    fun finishSave(success: Boolean): NativePluginFormSaveState {
        val submittedRevision = checkNotNull(savingRevision)
        return copy(savedRevision = if (success) submittedRevision else savedRevision, savingRevision = null)
    }
}

/** 保存协作边界：取消或卸载后仅释放本次互斥，不向已替换的表单发布成功/dirty。 */
internal suspend fun coordinateNativePluginFormSave(
    submit: suspend () -> Boolean,
    isCurrent: () -> Boolean,
    onSaved: () -> Unit = {},
    finish: (success: Boolean, publish: Boolean) -> Unit,
): Boolean {
    var success = false
    try {
        currentCoroutineContext().ensureActive()
        val accepted = submit()
        currentCoroutineContext().ensureActive()
        success = accepted && isCurrent()
    } finally {
        val publish = currentCoroutineContext().isActive && isCurrent()
        finish(success && publish, publish)
    }
    // 先发布 saving=false/dirty，再通知宿主，避免同步刷新把成功中的表单提前卸载。
    if (success && currentCoroutineContext().isActive && isCurrent()) onSaved()
    return success
}

/** 标记一个渲染实例的寿命，旧请求不能更新新草稿的状态。 */
internal class NativePluginFormLifetime {
    var isCurrent: Boolean = true
        private set

    /** 表单卸载、文档或认证会话切换时作废。 */
    fun dispose() { isCurrent = false }
}
