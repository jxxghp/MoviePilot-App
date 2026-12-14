package com.moviepilot.feature.settings

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.moviepilot.designsystem.*
import com.moviepilot.rustbridge.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*

/** 读取供显示的标量，缺失值不转换成文字 null。 */
internal fun JsonObject.policyText(key: String): String = (get(key) as? JsonPrimitive)?.contentOrNull.orEmpty()

/** 选项使用后端原值，名称仅参与显示。 */
internal fun JsonObject.policyList(key: String) = (get(key) as? JsonArray).orEmpty().map { it.jsonPrimitive.content }

/** 原生抽屉固定操作栏，内容区域独立滚动并避让键盘。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PolicySheetFrame(title: String, close: () -> Unit, action: String = "", enabled: Boolean = true,
    busy: Boolean = false, submit: () -> Unit = {}, content: @Composable ColumnScope.() -> Unit) {
    NativeGlassSheet(onDismissRequest = { if (!busy) close() }) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = close, enabled = !busy) { Text(if (action.isEmpty()) "关闭" else "取消") }
                Spacer(Modifier.weight(1f))
                Text(title, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleMedium)
                Spacer(Modifier.weight(1f))
                if (action.isNotEmpty()) TextButton(onClick = submit, enabled = enabled && !busy) { Text(action) }
                else Spacer(Modifier.width(64.dp))
            }
            if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
        }
    }
}

/** 统一标题、值和下拉菜单，允许长目录名换行。 */
@Composable
internal fun PolicyChoice(title: String, value: String, options: Map<String, String>, choose: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.fillMaxWidth().clickable(enabled = options.isNotEmpty()) { open = true }.padding(16.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(title)
            Spacer(Modifier.weight(0.1f))
            Text(options[value] ?: value.ifBlank { "请选择" }, Modifier.weight(1f, fill = false), color = LocalMoviePilotColors.current.accent)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            options.forEach { (key, label) -> DropdownMenuItem(text = { Text(label) }, onClick = { open = false; choose(key) }) }
        }
    }
}

/** 对会覆盖本地或远程内容的操作进行二次确认。 */
@Composable
internal fun PolicyConfirm(title: String, cancel: () -> Unit, accept: () -> Unit) {
    AlertDialog(onDismissRequest = cancel, title = { Text(title) },
        confirmButton = { TextButton(onClick = accept) { Text("确认") } },
        dismissButton = { TextButton(onClick = cancel) { Text("取消") } })
}

/** 编辑状态与首次进入的管理员会话绑定，每次修改立即撤销旧复核和回滚意图。 */
private class PolicyEditor(val service: ClassificationService) {
    var snapshot by mutableStateOf<ClassificationService.Snapshot?>(null)
    var active by mutableStateOf<ClassificationPolicy?>(null)
    var draft by mutableStateOf<ClassificationPolicy?>(null)
    var review by mutableStateOf<PolicyReview?>(null)
    var restoring by mutableStateOf<ClassificationPolicy?>(null)
    var conflict by mutableStateOf<ClassificationPolicy?>(null)
    var history by mutableStateOf<List<ClassificationPolicy>?>(null)
    var notice by mutableStateOf("")
    var busy by mutableStateOf(false)
    val changed get() = active?.raw != draft?.raw

    /** 仅在加载成功后整体替换原始快照。 */
    suspend fun load() {
        val fresh = service.load()
        snapshot = fresh
        active = fresh.active
        conflict = null
        edit(fresh.active)
    }

    /** 预览、检查、发布使用同一个完整草稿。 */
    fun edit(value: ClassificationPolicy) {
        draft = value
        notice = ""
        review = null
        restoring = null
    }

    /** 识别服务端冲突，不对可能已生效的操作自动重试。 */
    suspend fun perform(writing: Boolean, block: suspend () -> Unit) {
        if (busy) return
        busy = true
        notice = ""
        try { block() } catch (error: CancellationException) { throw error } catch (error: PolicyReference) {
            notice = "请先处理引用或目标分类 · " + error.target
        } catch (error: Exception) {
            if (writing || error is PolicyConflict) {
                review = null
                val latest = runCatching { service.policy() }.getOrNull()
                if (latest != null && latest.raw != active?.raw) conflict = latest
                notice = if (conflict != null) "版本已变化，草稿已保留" else "未确认操作结果，请重新读取核对"
            } else notice = "操作未完成，请重试"
        } finally { busy = false }
    }

    /** 明确选择保留本地草稿才切换到最新基线。 */
    suspend fun check(music: Boolean, rebase: Boolean = false) {
        if (rebase) {
            val latest = requireNotNull(conflict)
            require(music || requireNotNull(draft).preservesMusic(latest))
            active = latest
            edit(requireNotNull(draft).basedOn(latest))
            conflict = null
        }
        if (!changed) return
        review = null
        review = service.review(requireNotNull(active), requireNotNull(draft), requireNotNull(snapshot).catalog)
        if (review?.impact == null) notice = "请先修复校验问题"
    }

    /** 用户确认后即消耗复核结果，回读通过再显示发布成功。 */
    suspend fun publish() {
        val checked = requireNotNull(review)
        require(conflict == null)
        review = null
        val latest = service.publish(checked, requireNotNull(active), requireNotNull(draft), restoring)
        active = latest
        edit(latest)
        notice = "已发布版本 " + latest.revision
    }
}

/** 分类、规则和版本管理共用同一编辑会话，网络操作串行执行。 */
@Composable
internal fun ClassificationSheet(repo: MoviePilotRepository, owner: Any, music: Boolean, close: () -> Unit) {
    val state = remember(owner) { PolicyEditor(ClassificationService(repo, owner)) }
    val scope = rememberCoroutineScope()
    var type by remember(music) { mutableStateOf("电影") }
    var rules by remember { mutableStateOf(false) }
    var preview by remember { mutableStateOf(false) }
    var prompt by remember { mutableStateOf<Pair<String, () -> Unit>?>(null) }
    val types = if (music) listOf("电影", "电视剧", "音乐") else listOf("电影", "电视剧")
    /** 防止重复点击，切换会话时由组合协程取消请求。 */
    fun run(writing: Boolean = false, block: suspend () -> Unit) { scope.launch { state.perform(writing, block) } }
    /** 只有带提示的用户动作可以覆盖版本或丢弃更改。 */
    fun ask(text: String, action: () -> Unit) { prompt = text to action }
    /** 退出时确认未发布修改。 */
    fun leave() { if (state.changed) ask("丢弃未发布的草稿？", close) else close() }
    LaunchedEffect(state) { state.perform(false) { state.load() } }
    val base = state.active
    val value = state.draft
    val snapshot = state.snapshot
    PolicySheetFrame("分类策略", ::leave, "检查", state.changed && state.conflict == null, state.busy, { run { state.check(music) } }) {
        if (state.notice.isNotEmpty()) Text(state.notice)
        if (state.busy) return@PolicySheetFrame
        if (base == null || value == null || snapshot == null) {
            TextButton(onClick = { run { state.load() } }) { Text("重新读取") }
            return@PolicySheetFrame
        }
        state.conflict?.let { remote ->
            NativeFormSection(title = "服务端版本 " + remote.revision) {
                Text("服务端 " + remote.categories.size + " 个分类、" + remote.rules.size + " 条规则 · 本地 " +
                    value.categories.size + " 个分类、" + value.rules.size + " 条规则", Modifier.padding(12.dp))
                val canRebase = music || value.preservesMusic(remote)
                TextButton(enabled = canRebase, onClick = { ask("保留整份本地草稿？发布会覆盖服务端修改。") {
                    run { state.check(music, true) }
                } }) { Text("保留草稿并重新检查") }
                if (!canRebase) Text("音乐配置已变化，请载入最新策略")
                TextButton(onClick = { ask("丢弃草稿并读取最新策略？") { run { state.load() } } }) { Text("载入最新策略") }
            }
        }
        NativeFormSection {
            Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("版本 " + base.revision + (state.restoring?.let { " · 待回滚至 " + it.revision } ?: if (state.changed) " · 未发布" else ""))
                Spacer(Modifier.weight(1f))
                var menu by remember { mutableStateOf(false) }
                Box {
                    TextButton(onClick = { menu = true }) { Text("版本管理") }
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        DropdownMenuItem(text = { Text("历史版本") }, onClick = {
                            menu = false; run { state.history = state.service.history(base) }
                        })
                        DropdownMenuItem(text = { Text("载入默认模板") }, onClick = {
                            menu = false; ask("用默认模板替换整份草稿？") { run {
                                val template = state.service.policy(true)
                                if (music || template.preservesMusic(base)) state.edit(template.basedOn(base))
                                else state.notice = "模板会改变已隐藏的音乐配置"
                            } }
                        })
                        DropdownMenuItem(text = { Text("重新读取") }, onClick = {
                            menu = false
                            if (state.changed) ask("丢弃草稿并重新读取？") { run { state.load() } } else run { state.load() }
                        })
                    }
                }
            }
            NativeFormToggleRow("跨来源补充缺失字段", value.enriched, {
                state.edit(value.with("enrichment_mode", JsonPrimitive(if (it) "enrich_missing" else "primary_only")))
            })
            TextButton(onClick = { preview = true }) { Text("媒体预览") }
        }
        state.review?.let { result ->
            PolicyImpactPanel(result, state.restoring != null) {
                ask(if (state.restoring == null) "确认发布新版本？" else "确认回滚并生成新版本？") { run(true) { state.publish() } }
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
            types.forEach { name -> FilterChip(type == name, { type = name }, { Text(name) }) }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
            FilterChip(!rules, { rules = false }, { Text("分类") })
            FilterChip(rules, { rules = true }, { Text("规则") })
        }
        PolicyRows(value, snapshot, type, types, rules, state::edit)
    }
    if (preview && snapshot != null && value != null && base != null) {
        PolicyPreview(state.service, snapshot.sources, value, base, type, types) { preview = false }
    }
    state.history?.let { items ->
        PolicySheetFrame("历史版本", { state.history = null }) {
            if (items.isEmpty()) Text("暂无历史版本")
            if (base != null) items.forEach { item ->
                TextButton(enabled = music || item.preservesMusic(base), onClick = {
                    state.history = null
                    ask("用版本 " + item.revision + " 替换整份草稿？") {
                        state.edit(item.basedOn(base)); state.restoring = item
                    }
                }) { Text("版本 " + item.revision + " · " + item.categories.size + " 个分类 · " + item.rules.size + " 条规则\n" + item.raw.policyText("updated_at")) }
            }
        }
    }
    prompt?.let { pair -> PolicyConfirm(pair.first, { prompt = null }) { prompt = null; pair.second() } }
}

/** 区分无样本、变化与降级记录，校验失败时不出现发布入口。 */
@Composable
private fun PolicyImpactPanel(review: PolicyReview, rollback: Boolean, confirm: () -> Unit) {
    NativeFormSection(title = "检查结果") {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            review.issues.forEach { Text(it) }
            review.impact?.let { impact ->
                val count = impact.policyText("sample_count")
                Text(if (count == "0") "没有可分析的历史样本" else "近期 " + count + " 条样本，预计变化 " + impact.policyText("changed_count") + " 条")
                Text("跳过 " + impact.policyText("skipped_count") + " · 无法解析 " + impact.policyText("unresolved_count") + " · 降级 " + impact.policyText("degraded_count"))
                impact.policyList("warnings").forEach { Text(it) }
                var expanded by remember(review) { mutableStateOf(false) }
                val changes = impact.getValue("changes").jsonArray
                if (changes.isNotEmpty()) TextButton(onClick = { expanded = !expanded }) { Text("变化明细") }
                if (expanded) changes.forEach { item ->
                    val row = item.jsonObject
                    Text(row.policyText("title").ifEmpty { row.policyText("media_type") } + " · " + row.policyList("changed_fields").joinToString("、"))
                }
                Button(onClick = confirm) { Text(if (rollback) "确认回滚" else "发布策略") }
            }
        }
    }
}
