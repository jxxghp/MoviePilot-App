package com.moviepilot.rustbridge

import kotlinx.serialization.json.*

/** 系统通知场景和三个互相独立的可覆盖字段。 */
object NoticeTemplates {
    val scenes = mapOf("organizeSuccess" to "整理成功", "downloadAdded" to "添加下载",
        "subscribeAdded" to "添加订阅", "subscribeComplete" to "订阅完成")
    val labels = mapOf("title" to "标题", "text" to "普通正文", "rich_message" to "富文本 HTML")

    /** 严格区分未配置、显式清空和未知字段，按 Unicode 码位检查长度。 */
    fun fields(raw: JsonObject): Map<String, String> = raw.mapValues { (key, item) ->
        require(key in labels && item.jsonPrimitive.isString)
        item.jsonPrimitive.content.also { require(it.codePointCount(0, it.length) <= 32768) }
    }

    /** 保留源文本和空字符串，未勾选的字段直接省略。 */
    fun encode(fields: Map<String, String>): JsonObject = JsonObject(fields.mapValues { JsonPrimitive(it.value) })
        .also { NoticeTemplates.fields(it) }
}

/** 预览可以选择一条业务记录，也可以只填临时变量。 */
data class NoticeRecord(val id: String, val label: String, val media: String) {
    /** 不保留原始业务对象。 */
    constructor(raw: JsonObject) : this(raw.text("id"), raw.text("label"), raw.optionalText("media_type"))
}

/** 分页结果必须与请求的窗口一致。 */
class NoticeOptions(raw: JsonObject, val page: Int) {
    val items = raw.rows("items").map(::NoticeRecord)
    val total = raw.integer("total")
    val hasNext = page * 20L < total
    init {
        require(page > 0 && raw.integer("page") == page && raw.integer("count") == 20)
        require(items.size <= 20 && total >= items.size && items.distinctBy { it.id }.size == items.size)
    }
}

/** 同一次读取的默认值、四场景配置和修订号。 */
class NoticeContext internal constructor(val scene: String, raw: JsonObject, internal val owner: Any) {
    val source = raw.text("source_label")
    val defaults = NoticeTemplates.fields(raw.getValue("defaults").jsonObject)
    val variables = raw.strings("variables")
    val record = raw["default_record"]?.takeUnless { it == JsonNull }?.let { NoticeRecord(it.jsonObject) }
    private val config = raw.getValue("configuration").jsonObject
    val revision = config.text("revision")
    private val all = config.getValue("value").takeUnless { it == JsonNull }?.jsonObject ?: buildJsonObject {}
    val current = all[scene]?.let { NoticeTemplates.fields(it.jsonObject) }.orEmpty()
    init {
        require(scene in NoticeTemplates.scenes && raw.text("template_type") == scene)
        all.forEach { (key, entry) ->
            require(key in NoticeTemplates.scenes)
            NoticeTemplates.fields(entry.jsonObject)
        }
    }

    /** 仅替换当前场景，恢复默认保留空对象。 */
    internal fun updating(fields: Map<String, String>) = JsonObject(all + (scene to NoticeTemplates.encode(fields)))

    /** 完整比对修订、变更标记、回执及独立回读，避免并发覆盖其他场景。 */
    internal fun confirm(sent: JsonObject, receipt: JsonObject, latest: NoticeContext) {
        require(owner === latest.owner && scene == latest.scene && latest.all == sent)
        require(receipt.text("previous_revision") == revision && receipt.text("revision") == latest.revision)
        require(receipt.flag("changed") == (revision != latest.revision) && (sent == all || receipt.flag("changed")))
        require(receipt.flag("values_redacted") || receipt["saved_value"] == sent)
    }
}

/** 仅用于预览和试发的输入，与设置写入分离。 */
class NoticeInput(scene: String, fields: Map<String, String>, record: String?, rich: Boolean, overrides: String) {
    val payload = buildJsonObject {
        require(scene in NoticeTemplates.scenes && (record == null || record.isNotBlank()))
        val values = if (overrides.isBlank()) buildJsonObject {} else Json.parseToJsonElement(overrides).jsonObject
        require(record != null || values.isNotEmpty())
        require(values.values.all { if (it is JsonArray) it.all(::scalar) else scalar(it) })
        put("template_type", scene)
        put("template", NoticeTemplates.encode(fields))
        put("channel", "telegram")
        put("format", if (rich) "rich" else "plain")
        putJsonObject("context") {
            if (record != null) put("record_id", record)
            if (values.isNotEmpty()) put("overrides", values)
        }
    }

    /** 变量仅接受标量或一维列表，三端共用精确整数范围。 */
    private fun scalar(value: JsonElement): Boolean = value is JsonPrimitive &&
        (value.isString || value == JsonNull || value.booleanOrNull != null ||
            value.doubleOrNull?.let { kotlin.math.abs(it) < 9007199254740992.0 } == true)
}

/** 核对服务端的预览与诊断，只向文本控件提供内容。 */
class NoticePreview(raw: JsonObject) {
    val valid = raw.flag("valid")
    private val empty = raw.flag("empty")
    val errors = raw.rows("errors").map { row ->
        val field = NoticeTemplates.labels.getValue(row.text("field"))
        val location = listOf("line" to "行", "column" to "列").mapNotNull { (key, unit) ->
            row[key]?.takeUnless { it == JsonNull }?.let { row.integer(key).also { n -> require(n > 0) }.toString() + unit }
        }
        (listOf(field) + location + row.text("message")).joinToString(" ")
    }
    val fallback = raw.optionalText("fallback_reason")
    val chunks = raw["encoded_chunks"]?.jsonArray?.takeIf { it.isNotEmpty() }?.also { it.forEach { item -> item.jsonObject } }
    val variables = raw["variable_values"]?.jsonObject?.takeIf { it.isNotEmpty() }
    private val message = raw["message"]?.takeUnless { it == JsonNull }?.jsonObject
    val lines = listOf("title", "text", "fallback_text").mapNotNull { message?.optionalText(it)?.takeIf(String::isNotBlank) }
    val html = message?.optionalText("html").orEmpty()
    val image = message?.optionalText("image").orEmpty()
    init {
        if (valid) {
            require(!empty && errors.isEmpty() && message != null)
            when (message.text("format")) {
                "rich" -> require(html.isNotBlank())
                "plain" -> require(html.isEmpty() && listOf("title", "text", "image").any { message.optionalText(it).isNotBlank() })
                else -> error("未知预览格式")
            }
        } else require(message == null)
    }
}
