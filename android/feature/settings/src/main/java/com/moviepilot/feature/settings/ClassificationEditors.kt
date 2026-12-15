package com.moviepilot.feature.settings

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.moviepilot.designsystem.*
import com.moviepilot.rustbridge.*
import java.util.UUID
import kotlinx.serialization.json.*

/** 文本列表用换行分隔，未编辑时保留服务端顺序与空白。 */
private fun labels(value: String, old: List<String>): JsonArray = JsonArray(
    (if (old.joinToString("\n") == value) old else value.lines().map(String::trim).filter(String::isNotEmpty)).map(::JsonPrimitive))

/** 复用目录页的表单控件，按当前类型显示分类树和有序规则。 */
@Composable
internal fun PolicyRows(value: ClassificationPolicy, snapshot: ClassificationService.Snapshot, type: String,
    types: List<String>, showRules: Boolean, update: (ClassificationPolicy) -> Unit) {
    var category by remember { mutableStateOf<JsonObject?>(null) }
    var rule by remember { mutableStateOf<JsonObject?>(null) }
    val categories = value.categories.filter { it.type == type }.sortedBy { it.path }
    if (!showRules) {
        NativeFormSection {
            PolicyChoice("默认分类", value.fallbacks.policyText(type), mapOf("" to "无") +
                categories.filter { it.enabled }.associate { it.id to it.path }) { id ->
                val updated = if (id.isEmpty()) value.fallbacks - type else value.fallbacks + (type to JsonPrimitive(id))
                update(value.with("fallbacks", JsonObject(updated)))
            }
            TextButton(onClick = { category = JsonObject(emptyMap()) }) { Text("新增分类") }
            categories.forEach { item ->
                NativeFormDivider()
                Row(Modifier.padding(start = (item.path.count { it == '/' }.coerceAtMost(5) * 10).dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    TextButton(modifier = Modifier.weight(1f), onClick = {
                        category = value.raw.getValue("categories").jsonArray.first { it.jsonObject.policyText("id") == item.id }.jsonObject
                    }) { Text(item.label + if (item.enabled) "" else " · 已停用", Modifier.fillMaxWidth()) }
                    if (item.path.count { it == '/' } + 1 < snapshot.catalog.maxPathDepth) {
                        TextButton(onClick = { category = buildJsonObject { put("parent", item.path + "/") } }) { Text("加子分类") }
                    }
                }
            }
        }
    } else {
        val rows = value.rules.filter { row ->
            val media = row.policyList("media_types")
            type in media && ("音乐" in types || "音乐" !in media)
        }
        NativeFormSection {
            TextButton(enabled = value.rules.size < snapshot.catalog.maxRules, onClick = { rule = JsonObject(emptyMap()) }) { Text("新增规则") }
            rows.forEachIndexed { index, row ->
                NativeFormDivider()
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(modifier = Modifier.weight(1f), onClick = { rule = row }) {
                        val target = row.getValue("target").jsonObject
                        val subtitle = categories.firstOrNull { it.id == target.policyText("category_id") }?.path
                            ?: target.policyList("labels").joinToString("、")
                        Text(row.policyText("name") + (if (row.policyText("enabled") == "true") "" else " · 已停用") + "\n" + subtitle,
                            Modifier.fillMaxWidth())
                    }
                    listOf(-1, 1).forEach { step ->
                        TextButton(enabled = index + step in rows.indices, onClick = {
                            update(value.swap(row.policyText("id"), rows[index + step].policyText("id")))
                        }) { Text(if (step < 0) "上移" else "下移") }
                    }
                }
            }
        }
    }
    category?.let { source ->
        CategoryEditor(value, snapshot, type, source, { category = null }) { update(it); category = null }
    }
    rule?.let { source ->
        RuleEditor(value, snapshot, type, types, source, { rule = null }) { update(it); rule = null }
    }
}

/** 分类身份与路径独立，禁用和删除前展示引用并阻止悬空目录。 */
@Composable
private fun CategoryEditor(policy: ClassificationPolicy, snapshot: ClassificationService.Snapshot, type: String,
    source: JsonObject, close: () -> Unit, apply: (ClassificationPolicy) -> Unit) {
    val existing = "id" in source
    val id = remember { source.policyText("id").ifEmpty { "category." + UUID.randomUUID() } }
    val item = policy.categories.firstOrNull { it.id == id }
    val refs = item?.let { policy.references(it, snapshot.directories) }.orEmpty()
    var name by remember { mutableStateOf(source.policyText("name")) }
    var path by remember { mutableStateOf(item?.path ?: source.policyText("parent")) }
    var enabled by remember { mutableStateOf(item?.enabled ?: true) }
    var text by remember { mutableStateOf(source.policyList("labels").joinToString("\n")) }
    var deleting by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf("") }
    /** 单次更新先校验路径、引用和实例限制，失败不关闭编辑器。 */
    fun save(remove: Boolean) {
        try {
            require(!remove || refs.isEmpty())
            val next = if (remove) null else {
                require(name.isNotBlank() && (enabled || refs.isEmpty()))
                val full = if (!existing && (path.isBlank() || path.endsWith('/'))) path + name.trim() else path
                buildJsonObject {
                    if (existing) source.forEach { (key, value) -> put(key, value) }
                    put("id", id); put("name", name.trim()); put("media_type", type); put("enabled", enabled)
                    put("path", JsonArray(full.split('/').map { JsonPrimitive(it.trim()) }))
                    put("labels", labels(text, source.policyList("labels")))
                }
            }
            val candidate = policy.replace("categories", id, next)
            snapshot.catalog.checkLimits(candidate)
            candidate.checkReferences(snapshot.active, snapshot.directories)
            apply(candidate)
        } catch (error: PolicyReference) { message = "请先调整引用 · " + error.target }
        catch (_: Exception) { message = "请检查名称、路径和层级" }
    }
    PolicySheetFrame(if (existing) "编辑分类" else "新增分类", close, "完成", submit = { save(false) }) {
        if (message.isNotEmpty()) Text(message)
        NativeFormSection(title = type) {
            NativeFormInputRow("分类名称", name, { name = it })
            NativeFormDivider()
            NativeFormInputRow("相对路径", path, { path = it }, placeholder = "以 / 分层")
            NativeFormDivider()
            NativeFormMultilineRow("标签", text, { text = it }, placeholder = "每行一个")
            NativeFormDivider()
            NativeFormToggleRow("启用", enabled, { enabled = it }, enabled = refs.isEmpty() || !enabled)
        }
        refs.forEach { Text(it) }
        if (existing) TextButton(enabled = refs.isEmpty(), onClick = { deleting = true }) { Text("删除分类") }
    }
    if (deleting) PolicyConfirm("删除这个分类？", { deleting = false }) { deleting = false; save(true) }
}

/** 只增删当前选择值，保留其他隐藏媒体类型、来源和顺序。 */
internal fun List<String>.policyToggle(key: String): List<String> = if (key in this) this - key else this + key

/** 编辑目标分类、附加标签、适用来源与嵌套条件。 */
@Composable
private fun RuleEditor(policy: ClassificationPolicy, snapshot: ClassificationService.Snapshot, type: String,
    types: List<String>, source: JsonObject, close: () -> Unit, apply: (ClassificationPolicy) -> Unit) {
    val existing = "id" in source
    val id = remember { source.policyText("id").ifEmpty { "rule." + UUID.randomUUID() } }
    val target = source["target"] as? JsonObject ?: JsonObject(emptyMap())
    var name by remember { mutableStateOf(source.policyText("name")) }
    var enabled by remember { mutableStateOf(source.policyText("enabled") != "false") }
    var kind by remember { mutableStateOf(source.policyText("kind").ifEmpty { "category" }) }
    var media by remember { mutableStateOf(source.policyList("media_types").ifEmpty { listOf(type) }) }
    var sources by remember { mutableStateOf(source.policyList("sources")) }
    val targets = policy.categories.filter { it.enabled && listOf(it.type) == media }.associate { it.id to it.path }
    var category by remember { mutableStateOf(if (existing) target.policyText("category_id") else targets.keys.firstOrNull().orEmpty()) }
    var text by remember { mutableStateOf(target.policyList("labels").joinToString("\n")) }
    var node by remember { mutableStateOf(source["when"] as? JsonObject ?: JsonObject(emptyMap())) }
    var condition by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    /** 编辑名称时按原样提交未展开的旧条件和来源。 */
    fun save() {
        try {
            val tags = labels(text, target.policyList("labels"))
            require(name.isNotBlank() && media.isNotEmpty() && if (kind == "category") category in targets else tags.isNotEmpty())
            val next = buildJsonObject {
                source.forEach { (key, value) -> put(key, value) }
                put("id", id); put("name", name.trim()); put("enabled", enabled); put("kind", kind)
                put("media_types", JsonArray(media.map(::JsonPrimitive))); put("sources", JsonArray(sources.map(::JsonPrimitive)))
                put("when", node)
                putJsonObject("target") {
                    target.forEach { (key, value) -> put(key, value) }
                    put("category_id", if (kind == "category") JsonPrimitive(category) else JsonNull)
                    put("labels", tags)
                }
            }
            val candidate = policy.replace("rules", id, next)
            snapshot.catalog.checkLimits(candidate)
            apply(candidate)
        } catch (_: Exception) { failed = true }
    }
    PolicySheetFrame(if (existing) "编辑规则" else "新增规则", close, "完成", submit = ::save) {
        if (failed) Text("请检查名称、类型、目标、条件与数量限制")
        NativeFormSection {
            NativeFormInputRow("规则名称", name, { name = it })
            NativeFormToggleRow("启用", enabled, { enabled = it })
            PolicyChoice("输出", kind, mapOf("category" to "分类", "label" to "标签")) { next ->
                kind = next
                if (kind == "category" && media.size != 1) media = listOf(type)
            }
            if (kind == "category") {
                PolicyChoice("媒体类型", media.firstOrNull().orEmpty(), types.associateWith { it }) { media = listOf(it); category = "" }
                PolicyChoice("目标分类", category, targets) { category = it }
            } else types.forEach { value -> NativeFormToggleRow(value, value in media, { media = media.policyToggle(value) }) }
            NativeFormMultilineRow("输出标签", text, { text = it }, placeholder = "每行一个")
            TextButton(onClick = { condition = true }) { Text("匹配条件 · " + conditionTitle(node, snapshot.catalog)) }
        }
        NativeFormSection(title = "数据来源 · 不选时匹配全部") {
            val options = snapshot.sources.associate { it.policyText("media_source") to it.policyText("name") }
            options.forEach { (key, title) -> NativeFormToggleRow(title.ifEmpty { key }, key in sources, { sources = sources.policyToggle(key) }) }
            sources.filterNot { it in options }.forEach { Text(it, Modifier.padding(12.dp)) }
        }
        if (existing) TextButton(onClick = { deleting = true }) { Text("删除规则") }
    }
    if (deleting) PolicyConfirm("删除这条规则？", { deleting = false }) { apply(policy.replace("rules", id, null)) }
    if (condition) ConditionEditor(node, snapshot.catalog, media, sources, 1, { condition = false }) { node = it; condition = false }
}
