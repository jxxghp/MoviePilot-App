package com.moviepilot.feature.settings

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.rustbridge.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** 每个场景独立加载和退出，确认放弃草稿之前拦截下滑关闭。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NoticeTemplatesSheet(repo: MoviePilotRepository, owner: Any, close: () -> Unit) {
    var editor by remember(owner) { mutableStateOf<NoticeEditor?>(null) }
    val music by repo.musicEnabled.collectAsState()
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true, confirmValueChange = { next ->
        if (next == SheetValue.Hidden && editor != null) {
            editor?.leave { editor = null }
            false
        } else true
    })
    NativeGlassSheet(onDismissRequest = close, sheetState = sheet) {
        val state = editor
        if (state == null) {
            Column(Modifier.fillMaxWidth().padding(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("通知模板", Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                    TextButton(onClick = close) { Text("关闭") }
                }
                NativeFormSection {
                    NoticeTemplates.scenes.forEach { (key, name) ->
                        TextButton(modifier = Modifier.fillMaxWidth(), onClick = { editor = NoticeEditor(NoticeService(repo, owner), key) }) {
                            Text(name, Modifier.weight(1f))
                        }
                    }
                }
            }
        } else key(state) { NoticeEditorView(state, music) { editor = null } }
    }
}

/** 编辑会话的操作类型，写入失败后需要显式核对服务端内容。 */
private enum class NoticeAction { Load, Reload, Save, Search, Preview, Send }

/** 同一时刻只有一个请求，修改预览输入后立即撤销上次的确认。 */
private class NoticeEditor(private val service: NoticeService, val scene: String) {
    var base by mutableStateOf<NoticeContext?>(null)
    var remote by mutableStateOf<NoticeContext?>(null)
    var stale by mutableStateOf(false)
    var values by mutableStateOf(emptyMap<String, String>())
    var enabled by mutableStateOf(emptySet<String>())
    var record by mutableStateOf<NoticeRecord?>(null)
    var query by mutableStateOf("")
    var media by mutableStateOf("")
    var page by mutableStateOf<NoticeOptions?>(null)
    var overrides by mutableStateOf("")
    var rich by mutableStateOf(false)
    var preview by mutableStateOf<NoticePreview?>(null)
    var reviewed by mutableStateOf<NoticeInput?>(null)
    var feedback by mutableStateOf("")
    var busy by mutableStateOf(false)
    var prompt by mutableStateOf<Pair<String, () -> Unit>?>(null)
    val fields get() = values.filterKeys(enabled::contains)
    val changed get() = base?.current?.let { it != fields } == true
    val input get() = runCatching { NoticeInput(scene, fields, record?.id, rich, overrides) }.getOrNull()

    /** 离开已修改的编辑器前必须确认。 */
    fun leave(close: () -> Unit) {
        if (busy) return
        if (changed) prompt = "放弃当前修改？" to close else close()
    }

    /** 保留未启用的草稿，重新打开自定义时可继续编辑。 */
    fun toggle(key: String, active: Boolean) {
        if (active && key !in values) values += key to base?.defaults?.get(key).orEmpty()
        enabled = if (active) enabled + key else enabled - key
        invalidate()
    }

    /** 只清理预览状态，不解除写入冲突。 */
    fun invalidate() {
        preview = null
        reviewed = null
        if (!stale) feedback = ""
    }

    /** 对比后可保留当前场景的输入，其他场景一律采用最新值。 */
    fun adopt(context: NoticeContext, keep: Boolean) {
        base = context
        if (!keep) {
            values = context.current
            enabled = context.current.keys
        }
        remote = null
        stale = false
        invalidate()
    }

    /** 保存、预览和试发分开触发，服务端未确认的写入不自动重发。 */
    suspend fun perform(action: NoticeAction, targetPage: Int = 1) {
        if (busy) return
        busy = true
        feedback = ""
        try {
            when (action) {
                NoticeAction.Load -> {
                    val current = service.load(scene)
                    adopt(current, false)
                    record = current.record
                }
                NoticeAction.Reload -> { invalidate(); remote = service.load(scene) }
                NoticeAction.Save -> {
                    if (stale || !changed) return
                    invalidate()
                    adopt(service.save(requireNotNull(base), fields), true)
                    feedback = "通知模板已保存"
                }
                NoticeAction.Search -> page = service.options(scene, query, media, targetPage)
                NoticeAction.Preview -> {
                    invalidate()
                    val value = input ?: return
                    val rendered = service.preview(value)
                    preview = rendered
                    if (rendered.valid) reviewed = value
                }
                NoticeAction.Send -> {
                    val approved = reviewed ?: return
                    reviewed = null
                    if (input?.payload != approved.payload) return
                    val (accepted, rendered) = service.send(approved)
                    preview = rendered
                    feedback = if (accepted) "试发已受理" else "试发未受理"
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            feedback = when (action) {
                NoticeAction.Save -> {
                    stale = true
                    if (e is NoticeConflict) "远端模板已更改，草稿已保留" else "保存未确认，请核对远端模板"
                }
                NoticeAction.Send -> "试发结果未知，请先核对渠道"
                NoticeAction.Preview -> "预览失败，请检查模板和变量"
                else -> "读取失败，请重试"
            }
        } finally { busy = false }
    }
}

/** 源码和变量按原文展示，默认折叠，不执行 HTML。 */
@Composable
private fun NoticeSource(label: String, source: String) {
    var expanded by remember(source) { mutableStateOf(false) }
    TextButton(onClick = { expanded = !expanded }) { Text(label) }
    if (expanded) SelectionContainer { Text(source, Modifier.padding(12.dp)) }
}

/** 标题、普通正文与 HTML 独立开关，显式空字符串与继承有不同反馈。 */
@Composable
private fun NoticeFields(state: NoticeEditor, base: NoticeContext) {
    NoticeTemplates.labels.forEach { (field, label) ->
        val active = field in state.enabled
        val value = state.values[field].orEmpty()
        val tooLong = value.codePointCount(0, value.length) > 32768
        NativeFormSection(title = label) {
            Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("自定义", Modifier.weight(1f))
                Switch(checked = active, enabled = !state.busy, onCheckedChange = { state.toggle(field, it) })
            }
            if (active) {
                OutlinedTextField(value, { state.values += field to it; state.invalidate() },
                    Modifier.fillMaxWidth().padding(12.dp), enabled = !state.busy, isError = tooLong,
                    minLines = if (field == "title") 1 else 4, maxLines = 10)
                if (tooLong || value.isEmpty()) Text(if (tooLong) "最多 32768 个字符" else "保存后清空此项", Modifier.padding(12.dp))
            }
            base.defaults[field]?.let { NoticeSource("系统默认", it) }
        }
    }
    TextButton(enabled = !state.busy, onClick = {
        state.prompt = "恢复这个场景的默认模板？保存后生效。" to { state.enabled = emptySet(); state.invalidate() }
    }) { Text("恢复默认") }
    NoticeSource("可用变量", base.variables.joinToString("\n"))
}

/** 搜索条件仅影响分页，临时变量与所选记录仅用于渲染。 */
@Composable
private fun NoticeRecords(state: NoticeEditor, base: NoticeContext, music: Boolean, search: (Int) -> Unit) {
    val types = mapOf("" to "全部", "电影" to "电影", "电视剧" to "电视剧") + if (music) mapOf("音乐" to "音乐") else emptyMap()
    NativeFormSection(title = base.source) {
        Text(state.record?.label ?: "未选择记录", Modifier.padding(12.dp))
        if (state.record != null) TextButton(enabled = !state.busy, onClick = {
            state.record = null; state.invalidate()
        }) { Text("清除选择") }
        OutlinedTextField(state.query, { state.query = it; state.page = null }, enabled = !state.busy,
            modifier = Modifier.padding(12.dp).fillMaxWidth(), label = { Text("搜索标题或种子名") }, singleLine = true)
        PolicyChoice("媒体类型", state.media, if (state.busy) emptyMap() else types) { state.media = it; state.page = null }
        TextButton(enabled = !state.busy && state.query.codePointCount(0, state.query.length) <= 100,
            onClick = { search(1) }) { Text("查询") }
        state.page?.let { options ->
            if (options.items.isEmpty()) Text("没有匹配的记录", Modifier.padding(12.dp))
            options.items.forEach { item ->
                TextButton(enabled = !state.busy, onClick = { state.record = item; state.page = null; state.invalidate() }) { Text(item.label) }
            }
            Row {
                if (options.page > 1) TextButton(enabled = !state.busy, onClick = { search(options.page - 1) }) { Text("上一页") }
                if (options.hasNext) TextButton(enabled = !state.busy, onClick = { search(options.page + 1) }) { Text("下一页") }
            }
        }
        OutlinedTextField(state.overrides, { state.overrides = it; state.invalidate() }, enabled = !state.busy,
            modifier = Modifier.padding(12.dp).fillMaxWidth(), label = { Text("临时变量（JSON）") }, maxLines = 8,
            isError = state.overrides.isNotBlank() && state.input == null)
    }
}

/** 仅允许对当前已预览草稿进行一次明确试发。 */
@Composable
private fun NoticeRendering(state: NoticeEditor, perform: (NoticeAction) -> Unit) {
    val input = state.input
    NativeFormSection(title = "Telegram 预览") {
        PolicyChoice("格式", if (state.rich) "富文本" else "普通", if (state.busy) emptyMap() else mapOf("普通" to "普通", "富文本" to "富文本")) {
            state.rich = it == "富文本"; state.invalidate()
        }
        if (input == null) Text(if (state.record == null && state.overrides.isBlank()) "选择记录或填写临时变量即可预览" else "请检查变量格式及字段长度", Modifier.padding(12.dp))
        TextButton(enabled = !state.busy && input != null, onClick = { perform(NoticeAction.Preview) }) { Text("预览") }
        state.preview?.let { rendered ->
            rendered.errors.forEach { Text(it, Modifier.padding(12.dp), color = MaterialTheme.colorScheme.error) }
            if (!rendered.valid && rendered.errors.isEmpty()) Text("没有可发送的内容", Modifier.padding(12.dp))
            if (rendered.fallback.isNotEmpty()) Text(rendered.fallback, Modifier.padding(12.dp))
            rendered.lines.forEach { Text(it, Modifier.padding(12.dp)) }
            if (rendered.html.isNotBlank()) NoticeSource("HTML 源码", rendered.html)
            if (rendered.image.isNotBlank()) NoticeSource("图片地址", rendered.image)
            rendered.variables?.let { NoticeSource("变量值", it.toString()) }
            rendered.chunks?.let { NoticeSource("消息分段", it.toString()) }
        }
        TextButton(enabled = !state.busy && input != null && input.payload == state.reviewed?.payload, onClick = {
            state.prompt = "向所有符合规则的已配置渠道试发当前草稿？" to { perform(NoticeAction.Send) }
        }) { Text("试发") }
    }
}

/** 使用原生抽屉固定保存操作和冲突提示，正文独立滚动。 */
@Composable
private fun NoticeEditorView(state: NoticeEditor, music: Boolean, back: () -> Unit) {
    val scope = rememberCoroutineScope()
    /** 跟随页面生命周期取消在途请求。 */
    fun run(action: NoticeAction, page: Int = 1) { scope.launch { state.perform(action, page) } }
    LaunchedEffect(state) { state.perform(NoticeAction.Load) }
    val canSave = !state.busy && state.changed && !state.stale && runCatching { NoticeTemplates.encode(state.fields) }.isSuccess
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            TextButton(enabled = !state.busy, onClick = { state.leave(back) }) { Text("返回") }
            Text(NoticeTemplates.scenes.getValue(state.scene), style = MaterialTheme.typography.titleMedium)
            TextButton(enabled = canSave, onClick = { run(NoticeAction.Save) }) { Text("保存") }
        }
        if (state.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (state.feedback.isNotBlank()) Text(state.feedback, Modifier.padding(8.dp))
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            val base = state.base
            if (base == null) {
                if (!state.busy) TextButton(onClick = { run(NoticeAction.Load) }) { Text("重试") }
            } else {
                if (state.stale) NativeFormSection(title = "核对远端修改") {
                    val remote = state.remote
                    if (remote == null) {
                        TextButton(enabled = !state.busy, onClick = { run(NoticeAction.Reload) }) { Text("读取最新版本") }
                    } else {
                        NoticeTemplates.labels.forEach { (field, name) -> NoticeSource(name, remote.current[field]?.ifEmpty { "已清空" } ?: "继承默认") }
                        TextButton(enabled = !state.busy, onClick = {
                            state.prompt = "保留本地草稿？下次保存会覆盖此场景的远端修改。" to { state.adopt(remote, true) }
                        }) { Text("保留本地草稿") }
                        TextButton(enabled = !state.busy, onClick = {
                            state.prompt = "用远端模板替换当前草稿？" to { state.adopt(remote, false) }
                        }) { Text("采用远端模板") }
                    }
                }
                NoticeFields(state, base)
                NoticeRecords(state, base, music) { run(NoticeAction.Search, it) }
                NoticeRendering(state) { run(it) }
            }
        }
    }
    state.prompt?.let { prompt -> PolicyConfirm(prompt.first, { state.prompt = null }, { state.prompt = null; prompt.second() }) }
}
