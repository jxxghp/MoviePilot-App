package com.moviepilot.feature.settings

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.moviepilot.designsystem.*
import com.moviepilot.rustbridge.*
import kotlinx.serialization.json.*

/** 退役字段保留可读名称，未知字段保留稳定标识。 */
internal fun conditionTitle(item: JsonObject, catalog: PolicyCatalog): String {
    val kind = PolicyConditions.kind(item)
    if (kind != "field") return PolicyConditions.titles[kind] + " · " + PolicyConditions.children(item).size
    val id = item.policyText("field").ifEmpty { return "设置条件" }
    val label = (catalog.fields + catalog.retired).firstOrNull { it.id == id }?.label ?: id
    val operator = item.policyText("operator")
    val value = item["value"]
    return listOf(label, PolicyConditions.titles[operator] ?: operator, if (value is JsonArray)
        item.policyList("value").joinToString("、") else item.policyText("value")).filter { it.isNotEmpty() }.joinToString(" · ")
}

/** 递归编辑当前节点。子页确认后才合并选中分支，取消不会影响其余条件。 */
@Composable
internal fun ConditionEditor(node: JsonObject, catalog: PolicyCatalog, types: List<String>, sources: List<String>,
    depth: Int, close: () -> Unit, apply: (JsonObject) -> Unit) {
    val available = catalog.available(types)
    var kind by remember { mutableStateOf(PolicyConditions.kind(node)) }
    var children by remember { mutableStateOf(PolicyConditions.children(node)) }
    var index by remember { mutableStateOf<Int?>(null) }
    var id by remember { mutableStateOf(node.policyText("field").ifBlank { available.firstOrNull()?.id.orEmpty() }) }
    val field = available.firstOrNull { it.id == id }
    var op by remember { mutableStateOf(node.policyText("operator").ifEmpty { field?.operators?.firstOrNull().orEmpty() }) }
    var entries by remember { mutableStateOf(if (node["value"] is JsonArray) node.policyList("value").ifEmpty { listOf("") }
        else listOf(node.policyText("value"))) }
    var error by remember { mutableStateOf("") }
    val modes = listOf("field") + if (depth <= catalog.depth) PolicyConditions.groups else emptyList()
    val multi = op in PolicyConditions.multiple
    /** 由字段目录完成标量类型转换和精确的区间检查。 */
    fun commit() {
        try {
            val updated = if (kind == "field") requireNotNull(field).condition(op, entries, sources)
                else PolicyConditions.group(kind, children)
            apply(updated)
        } catch (_: Exception) { error = "请检查条件、分组或取值范围" }
    }
    PolicySheetFrame("匹配条件", close, "应用", submit = ::commit) {
        if (error.isNotEmpty()) Text(error)
        NativeFormSection {
            PolicyChoice("条件类型", kind, modes.associateWith { PolicyConditions.titles.getValue(it) }) { next ->
                if (next == "not" && children.size > 1) error = "取反只能包含一个条件" else { kind = next; error = "" }
            }
            if (kind != "field") {
                children.forEachIndexed { position, child ->
                    Row(Modifier.fillMaxWidth()) {
                        TextButton(modifier = Modifier.weight(1f), onClick = { index = position }) { Text(conditionTitle(child, catalog)) }
                        TextButton(onClick = { children = children.toMutableList().apply { removeAt(position) } }) { Text("移除") }
                    }
                }
                if (kind != "not" || children.isEmpty()) TextButton(onClick = { index = children.size }) { Text("添加条件") }
            } else {
                PolicyChoice("字段", id, available.associate { it.id to it.label }) { key ->
                    if (key != id) {
                        id = key; op = available.first { it.id == key }.operators.first(); entries = if (op == "between") listOf("", "") else listOf("")
                    }
                }
                if (field == null) Text("当前字段不可新增，请选择其他字段", Modifier.padding(12.dp)) else {
                    PolicyChoice("操作符", op, field.operators.associateWith { PolicyConditions.titles[it] ?: it }) { next ->
                        if (next != op) { op = next; entries = if (next == "between") listOf("", "") else listOf("") }
                    }
                    if (op !in PolicyConditions.unary) {
                        val choices = field.choices(sources).mapKeys { it.key.content }
                        val visible = if (op == "between") List(2) { entries.getOrNull(it).orEmpty() } else entries
                        visible.forEachIndexed { position, input ->
                            val label = if (op == "between") listOf("起点", "终点")[position] else "值 " + (position + 1)
                            val change: (String) -> Unit = { value -> entries = visible.toMutableList().also { it[position] = value } }
                            if (choices.isNotEmpty()) PolicyChoice(label, input, choices, change)
                            if (choices.isEmpty() || field.custom) NativeFormInputRow(if (choices.isEmpty()) label else "自定义", input, change)
                            if (multi && op != "between" && entries.size > 1) {
                                TextButton(onClick = { entries = entries.toMutableList().apply { removeAt(position) } }) { Text("移除值") }
                            }
                        }
                        if (multi && op != "between") TextButton(onClick = { entries = entries + "" }) { Text("添加值") }
                    }
                }
            }
        }
    }
    index?.let { selected ->
        ConditionEditor(children.getOrNull(selected) ?: JsonObject(emptyMap()), catalog, types, sources, depth + 1,
            { index = null }) { result ->
            children = children.toMutableList().also { if (selected == it.size) it.add(result) else it[selected] = result }
            index = null
        }
    }
}
