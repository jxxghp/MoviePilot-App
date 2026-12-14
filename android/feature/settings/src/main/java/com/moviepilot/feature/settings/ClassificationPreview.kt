package com.moviepilot.feature.settings

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.moviepilot.designsystem.*
import com.moviepilot.rustbridge.*
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.*

/** 搜索选中实际媒体记录后切换草稿和活动策略，输入变化立即丢弃旧结果。 */
@Composable
internal fun PolicyPreview(service: ClassificationService, sources: List<JsonObject>, draft: ClassificationPolicy,
    active: ClassificationPolicy, initial: String, types: List<String>, close: () -> Unit) {
    var type by remember { mutableStateOf(initial) }
    var title by remember { mutableStateOf("") }
    var selected by remember { mutableStateOf(emptyList<String>()) }
    var useDraft by remember { mutableStateOf(true) }
    var items by remember { mutableStateOf(emptyList<JsonObject>()) }
    var media by remember { mutableStateOf<JsonObject?>(null) }
    var evaluation by remember { mutableStateOf<JsonObject?>(null) }
    var message by remember { mutableStateOf("") }
    var request by remember { mutableStateOf<Any?>(null) }
    /** 清除搜索和预览请求，避免输入变化后误用旧结果。 */
    fun reset() {
        items = emptyList(); media = null; evaluation = null; message = ""; request = null
    }
    LaunchedEffect(request) {
        val marker = request ?: return@LaunchedEffect
        val chosen = media
        message = ""
        try {
            if (chosen == null) {
                val result = service.search(title, type, selected)
                if (marker === request) { items = result; if (result.isEmpty()) message = "未找到匹配媒体" }
            } else {
                val result = service.preview(chosen, type, if (useDraft) draft else null)
                if (marker === request) evaluation = result
            }
        } catch (error: CancellationException) { throw error }
        catch (_: Exception) { if (marker === request) message = "读取失败，请重试" }
        finally { if (marker === request) request = null }
    }
    PolicySheetFrame("媒体预览", close) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
            listOf(true, false).forEach { mode ->
                FilterChip(mode == useDraft, {
                    if (mode != useDraft) {
                        useDraft = mode; evaluation = null
                        if (media != null) request = Any()
                    }
                }, { Text(if (mode) "草稿" else "已发布") })
            }
        }
        NativeFormSection {
            PolicyChoice("媒体类型", type, types.associateWith { it }) { type = it; selected = emptyList(); reset() }
            var show by remember { mutableStateOf(false) }
            TextButton(onClick = { show = !show }) { Text(if (selected.isEmpty()) "全部来源" else "已选来源 " + selected.size) }
            if (show) sources.filter { type in it.policyList("media_types").ifEmpty { listOf("电影", "电视剧") } }.forEach { source ->
                val id = source.policyText("media_source")
                NativeFormToggleRow(source.policyText("name").ifBlank { id }, id in selected, { selected = selected.policyToggle(id); reset() })
            }
            NativeFormInputRow("搜索媒体", title, { title = it; reset() }, trailing = {
                TextButton(enabled = title.isNotBlank() && request == null, onClick = { reset(); request = Any() }) { Text("搜索") }
            })
        }
        if (request != null) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (message.isNotBlank()) Text(message)
        evaluation?.let { PolicyEvaluation(it, if (useDraft) draft else active) }
        items.forEach { row ->
            TextButton(onClick = { media = row; evaluation = null; request = Any() }) {
                Text(row.policyText("title").ifBlank { row.policyText("name").ifBlank { row.policyText("media_id") } } +
                    " · " + row.policyText("media_source") + if (row == media) " ✓" else "", Modifier.fillMaxWidth())
            }
        }
    }
}

/** 展示推荐和最终分类、警告、规则命中与叶子条件的实际值。 */
@Composable
private fun PolicyEvaluation(response: JsonObject, policy: ClassificationPolicy) {
    val result = response.getValue("result").jsonObject
    val states = mapOf("complete" to "已完成", "partial" to "部分事实缺失", "invalid_policy" to "策略无效", "not_evaluated" to "未求值")
    NativeFormSection(title = states[result.policyText("state")] ?: result.policyText("state")) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            mapOf("recommended" to "推荐", "effective" to "生效").forEach { (key, label) ->
                val row = result[key] as? JsonObject
                Text(label + " · " + row?.policyList("category_path").orEmpty().joinToString("/").ifEmpty { "未分类" })
            }
            val tags = result.policyList("labels")
            if (tags.isNotEmpty()) Text(tags.joinToString("、"))
            response.getValue("warnings").jsonArray.forEach { Text(it.jsonObject.policyText("message")) }
            response.getValue("trace").jsonArray.forEach { raw ->
                val trace = raw.jsonObject
                val id = trace.policyText("rule_id")
                val name = policy.rules.firstOrNull { it.policyText("id") == id }?.policyText("name") ?: id
                var show by remember(response, id) { mutableStateOf(false) }
                TextButton(onClick = { show = !show }) { Text((if (trace.policyText("matched") == "true") "命中 · " else "未命中 · ") + name) }
                if (show) trace.getValue("conditions").jsonArray.forEach { condition ->
                    val row = condition.jsonObject
                    Text(row.policyText("field") + " · " + (PolicyConditions.titles[row.policyText("operator")] ?: row.policyText("operator")) +
                        " " + row["expected"] + " · 实际 " + row["actual"] + " " + row.policyText("source"))
                }
            }
        }
    }
}
