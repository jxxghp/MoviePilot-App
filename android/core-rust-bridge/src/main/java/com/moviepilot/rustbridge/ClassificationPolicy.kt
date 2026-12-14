package com.moviepilot.rustbridge

import kotlinx.serialization.json.*

/** 对策略使用原始 JSON 树，仅替换实际改动的节点，避免截断扩展字段或大整数。 */
class ClassificationPolicy(val raw: JsonObject, template: Boolean = false) {
    val revision = raw.integer("revision")
    val categories = DirectoryCategory.parse(raw)
    val rules = raw.rows("rules")
    val fallbacks = raw.getValue("fallbacks").jsonObject
    val enriched = raw.text("enrichment_mode") == "enrich_missing"

    init {
        require(revision >= (if (template) 0 else 1) && revision < Int.MAX_VALUE)
        require(raw.text("mode") == "first_match" && raw.text("enrichment_mode") in setOf("primary_only", "enrich_missing"))
        require(raw["field_aliases"] is JsonObject && rules.map { it.text("id") }.distinct().size == rules.size)
        rules.forEach { row ->
            require(row.text("name").isNotBlank() && row.text("kind") in setOf("category", "label"))
            row.flag("enabled")
            row.strings("media_types"); row.strings("sources"); row.getValue("when").jsonObject
            row.getValue("target").jsonObject.strings("labels")
        }
    }

    /** 只比较涉及音乐的规则相对顺序，忽略影视条目增删导致的全局序号变化。 */
    private fun musicRules() = rules.filter { "音乐" in it.strings("media_types") }.map { it - "priority" }

    /** 隐藏音乐时不覆盖音乐分类、混合规则及兜底配置。 */
    fun preservesMusic(active: ClassificationPolicy): Boolean = fallbacks["音乐"] == active.fallbacks["音乐"] &&
        musicRules() == active.musicRules() && raw.rows("categories").filter { it.text("media_type") == "音乐" } ==
        active.raw.rows("categories").filter { it.text("media_type") == "音乐" }

    /** 发布只允许修订元数据变化。 */
    fun basedOn(active: ClassificationPolicy) = ClassificationPolicy(JsonObject(
        raw - "updated_at" + active.raw.filterKeys { it == "revision" || it == "updated_at" }))

    /** 以路径唯一匹配旧目录，并要求稳定 ID 在修改前后不变。 */
    fun checkReferences(active: ClassificationPolicy, directories: List<JsonObject>) {
        for (row in directories) {
            val id = row.optionalText("media_category_id")
            val path = row.optionalText("media_category")
            if (id.isEmpty() && path.isEmpty()) continue
            val type = row.optionalText("media_type")
            val match = categories.singleOrNull { it.enabled && (type.isEmpty() || it.type == type) &&
                (if (id.isNotEmpty()) it.id == id else it.path == path) }
            val previous = active.categories.singleOrNull { it.enabled && (type.isEmpty() || it.type == type) && it.path == path }
            if (match == null || (id.isEmpty() && previous?.id != match.id)) throw PolicyReference(row.optionalText("name").ifBlank { "媒体目录" })
        }
        for ((type, id) in fallbacks) {
            if (categories.none { it.enabled && it.type == type && JsonPrimitive(it.id) == id }) throw PolicyReference(type)
        }
        rules.forEach { row ->
            val target = row.getValue("target").jsonObject
            if (row.text("kind") == "category" && categories.none { it.enabled && it.id == target.optionalText("category_id") &&
                    listOf(it.type) == row.strings("media_types") }) throw PolicyReference(row.text("name"))
        }
    }

    /** 列出删除和停用前需要解除的规则、兜底及旧路径引用。 */
    fun references(category: DirectoryCategory, directories: List<JsonObject>): List<String> = buildList {
        rules.filter { it.getValue("target").jsonObject.optionalText("category_id") == category.id }
            .forEach { add("规则 · " + it.text("name")) }
        fallbacks.filterValues { it == JsonPrimitive(category.id) }.keys.forEach { add("默认分类 · $it") }
        directories.filter {
            val id = it.optionalText("media_category_id")
            id == category.id || (id.isEmpty() && it.optionalText("media_category") == category.path &&
                it.optionalText("media_type") in listOf("", category.type))
        }.forEach { add("目录 · " + it.optionalText("name").ifBlank { "媒体目录" }) }
    }

    /** 修改单个设置项，不重新编码其他业务字段。 */
    fun with(key: String, value: JsonElement) = ClassificationPolicy(JsonObject(raw + (key to value)))

    /** 按稳定 ID 增删改。重排只在新增、删除和移动时同步优先级。 */
    fun replace(key: String, id: String, item: JsonObject?): ClassificationPolicy {
        require(key == "categories" || key == "rules")
        val rows = raw.rows(key).toMutableList()
        val index = rows.indexOfFirst { it.text("id") == id }
        if (item == null) rows.removeAt(index) else {
            require(item.text("id") == id)
            if (index == -1) rows.add(item) else rows[index] = item
        }
        return if (key == "rules" && (index == -1 || item == null)) ordered(rows) else with(key, JsonArray(rows))
    }

    /** 交换两项保留其他媒体类型的位置。 */
    fun swap(first: String, second: String): ClassificationPolicy {
        val rows = rules.toMutableList()
        java.util.Collections.swap(rows, rows.indexOfFirst { it.text("id") == first }, rows.indexOfFirst { it.text("id") == second })
        return ordered(rows)
    }

    /** 重建服务端使用的从零开始的优先级投影。 */
    private fun ordered(rows: List<JsonObject>) = with("rules", JsonArray(rows.mapIndexed { index, row ->
        JsonObject(row + ("priority" to JsonPrimitive(index)))
    }))

    /** 每次提交都携带当前基线。 */
    internal fun publication() = buildJsonObject { put("policy", raw); put("expected_revision", revision) }
}

/** 保留引用对象名称供用户定位。 */
class PolicyReference(val target: String) : IllegalArgumentException()

/** 活动策略已经变化，需要重新读取并由管理员决定草稿去向。 */
class PolicyConflict : IllegalStateException()

/** 读取完整文本，拒绝将损坏的数据当成空目录或空选项。 */
internal fun JsonObject.optionalText(key: String): String = when (val field = get(key)) {
    null, JsonNull -> ""
    else -> field.jsonPrimitive.also { require(it.isString) }.content
}

/** 严格读取非空身份。 */
internal fun JsonObject.text(key: String) = optionalText(key).also { require(it.isNotBlank()) }

/** 只接受 JSON 整数。 */
internal fun JsonObject.integer(key: String) = getValue(key).jsonPrimitive.also { require(!it.isString) }.int

/** 只接受 JSON 布尔。 */
internal fun JsonObject.flag(key: String) = getValue(key).jsonPrimitive.also { require(!it.isString) }.boolean

/** 每个条目都必须是完整对象。 */
internal fun JsonObject.rows(key: String) = getValue(key).jsonArray.map { it.jsonObject }

/** 每个选项都保留原始文本。 */
internal fun JsonObject.strings(key: String) = getValue(key).jsonArray.map { it.jsonPrimitive.also { v -> require(v.isString) }.content }

/** 绑定草稿、基线与近期样本的复核结果。 */
class PolicyReview internal constructor(val owner: Any, val draft: ClassificationPolicy, val issues: List<String>, val impact: JsonObject?) {
    init {
        if (impact != null) {
            val count = impact.integer("sample_count")
            val changed = impact.integer("changed_count")
            require(impact.flag("estimated") && count in 0..200 && changed in 0..count && impact.rows("changes").size <= changed)
            require(listOf("degraded_count", "unresolved_count", "skipped_count").all { impact.integer(it) >= 0 })
            impact.strings("warnings")
            if (impact.integer("baseline_revision") != draft.revision || impact.integer("candidate_revision") != draft.revision + 1) throw PolicyConflict()
        }
    }

    /** 确认页面没有切换账号、修改草稿或替换回滚版本。 */
    internal fun check(current: ClassificationPolicy, active: ClassificationPolicy, restore: ClassificationPolicy?) {
        require(impact != null && draft.raw == current.raw && active.revision == current.revision && active.raw != current.raw)
        if (restore != null) require(restore.revision < active.revision && restore.basedOn(active).raw == current.raw)
    }

    /** 版本与业务内容均以写入回执和二次独立读取为准。 */
    internal fun confirm(receipt: ClassificationPolicy, latest: ClassificationPolicy) {
        require(receipt.revision == draft.revision + 1 && receipt.raw == latest.raw && draft.basedOn(receipt).raw == receipt.raw)
    }
}
