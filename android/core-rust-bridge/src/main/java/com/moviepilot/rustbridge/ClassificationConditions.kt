package com.moviepilot.rustbridge

import kotlinx.serialization.json.*

/** 服务器提供的字段定义和条件取值范围，避免硬编码插件字段。 */
class PolicyField(row: JsonObject) {
    val id = row.text("id")
    val label = row.text("label")
    val operators = row.strings("operators")
    val media = row.strings("media_types")
    val selectable = !row.containsKey("selectable") || row.flag("selectable")
    val custom = row.flag("allow_custom_values")
    val valueType = row.text("value_type")
    val support = row.getValue("source_support").jsonObject
    private val common = row.rows("options")
    private val scoped = row["source_options"]?.jsonObject.orEmpty()

    /** 来源专属选项与通用选项按原值合并，显示标签独立于传输值。 */
    fun choices(sources: List<String>) = (common + scoped.filterKeys { sources.isEmpty() || it in sources }
        .values.flatMap { it.jsonArray.map(JsonElement::jsonObject) }).associate {
        it.getValue("value").jsonPrimitive to it.text("label")
    }

    /** 按字段类型生成后端标量，拒绝非法数值、空选项和反向区间。 */
    fun condition(operator: String, values: List<String>, sources: List<String>): JsonObject {
        require(selectable && operator in operators)
        val options = choices(sources)
        val typed = if (operator in PolicyConditions.unary) emptyList() else values.map { entry ->
            val raw = entry.trim().also { require(it.isNotEmpty()) }
            options.keys.firstOrNull { it.content == raw } ?: run {
                require(custom || options.isEmpty())
                when (valueType) {
                    "integer", "year" -> JsonPrimitive(raw.toLong())
                    "number" -> JsonPrimitive(raw.toBigDecimal())
                    "boolean" -> JsonPrimitive(raw.toBooleanStrict())
                    "string", "string_list" -> JsonPrimitive(raw)
                    "enum" -> JsonPrimitive(raw.also { require(options.isEmpty()) })
                    else -> error("不支持的字段类型")
                }
            }
        }
        if (operator == "between") require(typed.size == 2 && typed.none { it.isString } &&
            typed[0].content.toBigDecimal() <= typed[1].content.toBigDecimal())
        return buildJsonObject {
            put("field", id); put("operator", operator)
            put("value", when (operator) {
                in PolicyConditions.unary -> JsonNull
                in PolicyConditions.multiple -> JsonArray(typed.also { require(it.isNotEmpty()) })
                else -> typed.single()
            })
        }
    }
}

/** 以不可变节点表示嵌套规则，替换子节点时保留未编辑的同级内容。 */
object PolicyConditions {
    val unary = setOf("is_true", "is_false", "exists", "not_exists")
    val multiple = setOf("between", "in", "not_in", "contains_any", "contains_all", "contains_none")
    val titles = mapOf("equals" to "等于", "not_equals" to "不等于", "in" to "属于", "not_in" to "不属于",
        "contains" to "包含", "starts_with" to "开头为", "ends_with" to "结尾为", "gt" to "大于", "gte" to "大于等于",
        "lt" to "小于", "lte" to "小于等于", "between" to "介于", "contains_any" to "包含任一", "contains_all" to "包含全部",
        "contains_none" to "都不包含", "is_true" to "为真", "is_false" to "为假", "exists" to "存在", "not_exists" to "不存在",
        "all" to "全部满足", "any" to "任一满足", "not" to "取反", "field" to "条件")
    val groups = listOf("all", "any", "not")

    /** 空分组键不参与判断。 */
    fun kind(node: JsonObject): String = groups.filter { node[it] != null && node[it] != JsonNull }
        .also { require(it.size <= 1) }.firstOrNull() ?: "field"

    /** 取反只含一个子项，普通条件没有子项。 */
    fun children(node: JsonObject): List<JsonObject> = when (val op = kind(node)) {
        "field" -> emptyList()
        "not" -> listOf(node.getValue(op).jsonObject)
        else -> node.rows(op)
    }

    /** 显式补齐未选中的分组键，便于与后端回执逐项比较。 */
    fun group(operator: String, children: List<JsonObject>): JsonObject {
        require(operator in groups && children.isNotEmpty())
        return buildJsonObject {
            groups.forEach { put(it, JsonNull) }
            put(operator, if (operator == "not") children.single() else JsonArray(children))
        }
    }

    /** 在递归进入子组前检查深度限制，并累计叶子数量。 */
    internal fun count(node: JsonObject, limit: Int): Int {
        if (kind(node) == "field") {
            node.text("field"); node.text("operator")
            return 1
        }
        require(limit > 0)
        return children(node).also { require(it.isNotEmpty()) }.sumOf { count(it, limit - 1) }
    }
}

/** 字段目录、退役字段及实例策略限制。 */
class PolicyCatalog(raw: JsonObject) {
    val fields = raw.rows("fields").map(::PolicyField)
    val retired = raw["retired_fields"]?.jsonArray.orEmpty().map { PolicyField(it.jsonObject) }
    private val limits = raw.getValue("limits").jsonObject
    val depth = limits.integer("max_condition_depth")
    val maxRules = limits.integer("max_rules")
    val maxPathDepth = limits.integer("max_category_depth")
    private val segment = limits.integer("max_category_segment_length")
    private val path = limits.integer("max_category_path_length")
    private val perRule = limits.integer("max_conditions_per_rule")
    private val total = limits.integer("max_total_conditions")

    init {
        require(fields.isNotEmpty() && fields.distinctBy { it.id }.size == fields.size)
        require(listOf(depth, maxRules, maxPathDepth, segment, path, perRule, total).all { it > 0 })
    }

    /** 新条件只允许使用全部选中媒体类型都支持的字段。 */
    fun available(types: List<String>) = fields.filter { it.selectable && it.operators.isNotEmpty() && it.media.containsAll(types) }

    /** 按 Unicode 码点而非 UTF-16 长度核对相对路径和条件树。 */
    fun checkLimits(policy: ClassificationPolicy) {
        require(policy.rules.size <= maxRules)
        policy.raw.rows("categories").forEach { row ->
            val parts = row.strings("path")
            val joined = parts.joinToString("/")
            require(parts.size in 1..maxPathDepth && joined.codePointCount(0, joined.length) <= path)
            require(parts.all { it !in listOf(".", "..") && it.isNotBlank() && '/' !in it && '\\' !in it && it.codePointCount(0, it.length) <= segment })
        }
        require(policy.rules.sumOf {
            PolicyConditions.count(it.getValue("when").jsonObject, depth).also { count -> require(count <= perRule) }
        } <= total)
    }
}
