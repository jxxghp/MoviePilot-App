package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** 当前媒体类型可用的刮削动作与默认选项。 */
class ScrapingField internal constructor(
    val group: String, val key: String, val title: String, private val initial: String,
    values: List<String>, labels: List<String>,
) {
    val options = values.zip(labels).toMap()

    /** 音乐关闭时不编辑音乐刮削配置。 */
    fun visible(music: Boolean): Boolean = music || !key.startsWith("music_")

    /** 缺省值与历史布尔开关分别处理，保留旧覆盖语义。 */
    internal fun decode(raw: JsonElement?): String {
        if (raw == null) return initial
        require(raw is JsonPrimitive)
        if (!raw.isString) return if (requireNotNull(raw.booleanOrNull)) "missingOnly" else "skip"
        if (raw.content == "always") return "overwrite"
        return raw.content.also { require(it in options) }
    }
}

/** 每次打开编辑器只持有当前会话的一份原始配置与草稿基线。 */
class ScrapingPolicy internal constructor(internal val owner: Any, private val raw: JsonObject) {
    val initial = ScrapingForm.fields.associate { it.key to it.decode(raw[it.key]) }

    /** 整表替换时按行合并，避免修改隐藏的音乐或其他端已更新的选项。 */
    internal fun update(draft: Map<String, String>, latest: ScrapingPolicy, music: Boolean): JsonObject? {
        require(owner === latest.owner && draft.keys == initial.keys)
        val result = latest.raw.toMutableMap()
        for (field in ScrapingForm.fields) {
            if (!field.visible(music)) continue
            val key = field.key
            val value = draft.getValue(key)
            require(value in field.options)
            if (value == initial[key] || value == latest.initial[key]) continue
            require(latest.initial[key] == initial[key])
            result[key] = JsonPrimitive(value)
        }
        return if (result == latest.raw) null else JsonObject(result)
    }
}
