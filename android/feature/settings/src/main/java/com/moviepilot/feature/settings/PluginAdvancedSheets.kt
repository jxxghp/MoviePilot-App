@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package com.moviepilot.feature.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.PluginApiException
import com.moviepilot.rustbridge.PluginInstanceDto
import com.moviepilot.rustbridge.PluginInstanceOverviewDto
import com.moviepilot.rustbridge.PluginItemDto
import com.moviepilot.rustbridge.SessionState
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch

/** 只展示当前实例注册的命令、动作和定时服务元数据，不读取参数或执行能力。 */
@Composable
internal fun PluginRuntimeCapabilitiesSheet(
    plugin: PluginItemDto,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
) {
    val session = rememberPluginAdvancedSession(repository, plugin.id, onDismiss)
    val reader = remember(session, plugin.id) {
        PluginAdvancedReader(session) { repository.fetchPluginRuntimeCapabilities(plugin.id) }
    }
    PluginAdvancedReadSheet(
        title = "运行能力",
        plugin = plugin,
        description = "仅列出插件公开注册的安全元数据，不显示调用参数、凭据或原始响应，也不会执行命令或动作。",
        session = session,
        reader = reader,
        onDismiss = onDismiss,
    ) { capabilities ->
        val actionCount = capabilities.actions.sumOf { it.actions.size }
        if (capabilities.commands.isEmpty() && actionCount == 0 && capabilities.services.isEmpty()) {
            item { PluginAdvancedNotice("该实例当前没有注册命令、动作或定时服务。") }
        }
        if (capabilities.commands.isNotEmpty()) {
            item { PluginAdvancedSectionTitle("命令", capabilities.commands.size) }
            items(capabilities.commands) { command ->
                PluginAdvancedMetadata(command.cmd, listOfNotNull(command.desc, command.pluginId).joinToString(" · "))
            }
        }
        if (actionCount > 0) {
            item { PluginAdvancedSectionTitle("动作", actionCount) }
            capabilities.actions.forEach { group ->
                items(group.actions) { action ->
                    PluginAdvancedMetadata(
                        action.name?.takeIf { it.isNotBlank() } ?: action.id,
                        listOfNotNull(action.id, group.pluginName ?: group.pluginId).joinToString(" · "),
                    )
                }
            }
        }
        if (capabilities.services.isNotEmpty()) {
            item { PluginAdvancedSectionTitle("定时服务", capabilities.services.size) }
            items(capabilities.services) { service ->
                PluginAdvancedMetadata(
                    service.name?.takeIf { it.isNotBlank() } ?: service.id,
                    listOfNotNull(service.id, service.trigger).joinToString(" · "),
                )
            }
        }
    }
}

/** 只展示持久化键、类型、计数和大小；不请求任何持久化原值。 */
@Composable
internal fun PluginDataSummarySheet(
    plugin: PluginItemDto,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
) {
    val session = rememberPluginAdvancedSession(repository, plugin.id, onDismiss)
    val reader = remember(session, plugin.id) {
        PluginAdvancedReader(session) { repository.fetchPluginDataSummary(plugin.id) }
    }
    PluginAdvancedReadSheet(
        title = "数据摘要",
        plugin = plugin,
        description = "只读诊断：仅获取键名、类型和大小，不获取或展示持久化数据的实际值。敏感键仅作标记。",
        session = session,
        reader = reader,
        onDismiss = onDismiss,
    ) { summary ->
        item {
            PluginAdvancedMetadata(
                "${summary.count} 项数据 · 共 ${summary.totalChars} 个序列化字符",
                listOfNotNull(
                    summary.pluginId,
                    summary.pluginVersion?.let { "版本 $it" },
                    summary.state?.let { if (it) "插件配置已启用" else "插件配置未启用" },
                ).joinToString(" · "),
            )
        }
        if (summary.keysTruncated) {
            item { PluginAdvancedNotice("键清单已截断，当前仅显示 ${summary.keys.size} 项；以上统计为服务端返回的总计。") }
        }
        if (summary.keys.isEmpty()) {
            item { PluginAdvancedNotice("该实例没有可展示的持久化键。") }
        }
        items(summary.keys) { key ->
            PluginAdvancedMetadata(
                key.key,
                listOf(
                    pluginAdvancedValueTypeLabel(key.valueType),
                    key.serializedChars?.let { "$it 个序列化字符" } ?: "大小未知",
                    if (key.sensitive) "敏感键 · 不显示原值" else "不显示原值",
                ).joinToString(" · "),
            )
        }
    }
}

/** 展示同源本体及分身，并以互斥、需管理员权限的操作管理默认目标、启停和日志覆盖。 */
@Composable
internal fun PluginInstanceManagementSheet(
    plugin: PluginItemDto,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
    onChanged: () -> Unit,
) {
    val session = rememberPluginAdvancedSession(repository, plugin.id, onDismiss)
    val latestChanged = rememberUpdatedState(onChanged)
    val sourceId = pluginManagementSourceId(plugin)
    val state = remember(session, sourceId) {
        PluginInstanceManagementState(repository, session, sourceId) { latestChanged.value() }
    }
    LaunchedEffect(state) { state.refresh() }
    NativeGlassSheet(onDismissRequest = { session.close(); onDismiss() }) {
        PullToRefreshBox(
            isRefreshing = state.busy,
            onRefresh = state::refresh,
            modifier = Modifier.fillMaxWidth(),
        ) {
        LazyColumn(
            modifier = Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(start = 24.dp, end = 24.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                PluginAdvancedHeader("实例管理", plugin.name.ifBlank { plugin.id }) {
                    session.close(); onDismiss()
                }
                Text("源插件：$sourceId", style = MaterialTheme.typography.bodySmall)
                Text("本体与在册分身各自独立设置，修改立即生效。注册启停与插件业务配置启用是两件事。", style = MaterialTheme.typography.bodyMedium)
            }
            if (!session.canWrite) item { PluginAdvancedNotice("当前账号不是管理员，仅可查看实例信息。") }
            if (state.loading) item { CircularProgressIndicator() }
            state.message?.let { message -> item { PluginAdvancedNotice(message, isError = state.failed) } }
            val overview = state.overview
            if (overview?.overlayFailed == true) item {
                PluginAdvancedNotice("已安装插件信息读取失败：展示名与默认调用目标尚未确认，已隐藏默认置位并禁用默认目标操作；日志清单仍可查看。", isError = true)
            }
            val rows = state.displayRows
            val registeredClones = pluginAdvancedHasRegisteredClones(rows)
            if (overview != null && !overview.overlayFailed && rows.all { it.enabledStateKnown }) {
                if (registeredClones && rows.none { it.isEnabled && it.isDefaultTarget }) item {
                    PluginAdvancedNotice("存在在册分身，但尚未设置默认调用目标。未指定实例的调用会失败，请为本体或一个分身设置默认目标。", isError = true)
                }
                if (!registeredClones) item { PluginAdvancedNotice("没有在册分身时，未指定实例的调用直接使用本体。") }
            }
            if (!state.busy && overview != null && rows.isEmpty()) item { PluginAdvancedNotice("当前没有在册实例。") }
            items(rows, key = { it.instanceId.lowercase(Locale.ROOT) }) { row ->
                PluginAdvancedInstanceCard(
                    row = row,
                    isCurrent = row.instanceId.equals(plugin.id, ignoreCase = true),
                    state = state,
                    canWrite = session.canWrite,
                )
            }
            item { Text("同一插件最多有一个默认调用目标；本体不可在此停用。停用分身可在本面板重新启用；旧版后端若未列出停用实例，也可从“分身”入口恢复。", style = MaterialTheme.typography.bodySmall) }
        }
        }
    }
}

/** 一个面板固定归属打开时的认证对象；切服、重新登录或关闭后取消所有请求。 */
private class PluginAdvancedSession(
    private val repository: MoviePilotRepository,
    parentScope: CoroutineScope,
) {
    private val original = repository.session.value as? SessionState.Authenticated
    private val job = SupervisorJob(parentScope.coroutineContext[Job])
    private val scope = CoroutineScope(parentScope.coroutineContext + job)
    private var active by mutableStateOf(true)

    val isCurrent: Boolean get() = active && original != null && repository.session.value === original
    val canWrite: Boolean get() = isCurrent && original?.identity?.isSuperuser == true

    fun close() { active = false; scope.cancel() }

    suspend fun ensureCurrent() {
        currentCoroutineContext().ensureActive()
        if (!isCurrent) throw CancellationException("插件面板会话已结束")
    }

    fun launch(block: suspend () -> Unit) {
        if (!isCurrent) return
        scope.launch { ensureCurrent(); block() }
    }
}

/** 面板退出立即取消；监听认证对象而不是仅比较地址，防止同地址重新登录时旧结果混入。 */
@Composable
private fun rememberPluginAdvancedSession(
    repository: MoviePilotRepository,
    pluginId: String,
    onDismiss: () -> Unit,
): PluginAdvancedSession {
    val parentScope = rememberCoroutineScope()
    val latestDismiss = rememberUpdatedState(onDismiss)
    val session = remember(repository, pluginId) { PluginAdvancedSession(repository, parentScope) }
    DisposableEffect(session) { onDispose { session.close() } }
    LaunchedEffect(session) {
        repository.session.collect {
            if (!session.isCurrent) { session.close(); latestDismiss.value() }
        }
    }
    return session
}

/** 只读快照刷新状态；新请求开始即清除旧结果，失败绝不把旧快照当作当前权威状态。 */
private class PluginAdvancedReader<T>(
    private val session: PluginAdvancedSession,
    private val fetch: suspend () -> Result<T>,
) {
    var data by mutableStateOf<T?>(null)
        private set
    var loading by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set

    fun refresh() {
        if (loading || !session.isCurrent) return
        loading = true
        data = null
        error = null
        session.launch {
            try {
                val result = fetch().getOrThrow()
                session.ensureCurrent()
                data = result
            } catch (error: CancellationException) { throw error }
            catch (failure: Exception) {
                session.ensureCurrent()
                error = pluginAdvancedFailureMessage(failure)
            } finally {
                if (session.isCurrent) loading = false
            }
        }
    }
}

/** 能力和摘要共用的可滚动原生只读面板，刷新与关闭在窄屏也能换行。 */
@Composable
private fun <T> PluginAdvancedReadSheet(
    title: String,
    plugin: PluginItemDto,
    description: String,
    session: PluginAdvancedSession,
    reader: PluginAdvancedReader<T>,
    onDismiss: () -> Unit,
    content: LazyListScope.(T) -> Unit,
) {
    LaunchedEffect(reader) { reader.refresh() }
    NativeGlassSheet(onDismissRequest = { session.close(); onDismiss() }) {
        PullToRefreshBox(
            isRefreshing = reader.loading && reader.data != null,
            onRefresh = reader::refresh,
            modifier = Modifier.fillMaxWidth(),
        ) {
        LazyColumn(
            modifier = Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(start = 24.dp, end = 24.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                PluginAdvancedHeader(title, plugin.name.ifBlank { plugin.id }) {
                    session.close(); onDismiss()
                }
                Text(description, style = MaterialTheme.typography.bodyMedium)
            }
            if (reader.loading) item { CircularProgressIndicator() }
            reader.error?.let { message -> item { PluginAdvancedNotice(message, isError = true) } }
            reader.data?.let { content(it) }
        }
        }
    }
}

/** 面板标题与允许换行的关闭操作栏；刷新统一交由内容区下拉手势触发。 */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun PluginAdvancedHeader(
    title: String,
    name: String,
    onClose: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, style = MaterialTheme.typography.headlineSmall)
        Text(name, style = MaterialTheme.typography.titleMedium)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TextButton(onClick = onClose) { Text("关闭") }
        }
    }
}

/** 只显示安全说明或固定错误文案，不把服务端原始正文和请求地址带到界面。 */
@Composable
private fun PluginAdvancedNotice(text: String, isError: Boolean = false) {
    Card(modifier = Modifier.fillMaxWidth()) {
        Text(
            text,
            modifier = Modifier.padding(16.dp),
            style = MaterialTheme.typography.bodyMedium,
            color = if (isError) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/** 元数据可读行保留完整名称与描述，长内容由面板纵向滚动承载。 */
@Composable
private fun PluginAdvancedMetadata(title: String, detail: String) {
    Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, style = MaterialTheme.typography.titleSmall)
        if (detail.isNotBlank()) Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        HorizontalDivider(modifier = Modifier.padding(top = 8.dp))
    }
}

/** 运行能力类别和数量标题。 */
@Composable
private fun PluginAdvancedSectionTitle(title: String, count: Int) {
    Text("$title · $count", style = MaterialTheme.typography.titleMedium)
}

/** 诊断摘要中的 JSON 类型译名，不对数据原值进行解析。 */
internal fun pluginAdvancedValueTypeLabel(value: String): String = when (value) {
    "null" -> "空值"
    "boolean" -> "布尔值"
    "number" -> "数字"
    "string" -> "文本"
    "array" -> "数组"
    "object" -> "对象"
    else -> "未知类型"
}

/** 仅按状态码生成安全错误提示，不显示可能包含插件数据或令牌的异常正文。 */
private fun pluginAdvancedFailureMessage(error: Throwable): String = when ((error as? PluginApiException)?.status) {
    404 -> "当前服务端可能尚不支持此接口，或该实例已不再装载（404）。请确认插件仍在册，必要时升级 MoviePilot 后重试。"
    401 -> "登录状态已失效，请重新登录后打开此面板。"
    403 -> "当前账号没有此操作权限，请使用管理员账号。"
    409 -> "实例状态已被其他操作修改，请刷新后重试。"
    422 -> "提交参数未被服务端接受，请检查日志等级和带时区的失效时间。"
    else -> "请求失败，请检查网络和服务端状态后刷新重试。"
}

/** 实例管理的串行状态机：请求启动即锁定，写入后强制重读，失败清除权威快照。 */
private class PluginInstanceManagementState(
    private val repository: MoviePilotRepository,
    private val session: PluginAdvancedSession,
    private val sourceId: String,
    private val onChanged: () -> Unit,
) {
    var overview by mutableStateOf<PluginInstanceOverviewDto?>(null)
        private set
    private var disabledRows by mutableStateOf(emptyList<PluginInstanceDto>())
    var busy by mutableStateOf(false)
        private set
    var loading by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var message by mutableStateOf<String?>(null)
        private set
    var editingId by mutableStateOf<String?>(null)
        private set
    var confirmingId by mutableStateOf<String?>(null)
        private set
    var level by mutableStateOf("INFO")
    var expiry by mutableStateOf("")
    var formError by mutableStateOf<String?>(null)
        private set

    val displayRows: List<PluginInstanceDto>
        get() = pluginAdvancedMergeInstanceRows(overview?.instances.orEmpty(), disabledRows)
    val canEditDefault: Boolean get() = overview?.overlayFailed == false

    fun refresh() {
        if (busy || !session.isCurrent) return
        busy = true
        closeEditor()
        confirmingId = null
        session.launch {
            try { readOverview() }
            finally { if (session.isCurrent) busy = false }
        }
    }

    private suspend fun readOverview(afterWrite: Boolean = false) {
        loading = true
        overview = null
        failed = false
        if (!afterWrite) message = null
        try {
            val fresh = repository.fetchPluginInstanceOverview(sourceId).getOrThrow()
            session.ensureCurrent()
            // 只有本次新回执才能推翻停用快照；不能让写入前的旧在册行抢回优先级。
            disabledRows = pluginAdvancedReconcileDisabledRows(disabledRows, fresh.instances)
            overview = fresh.copy(
                instances = fresh.instances.map { row ->
                    if (fresh.overlayFailed) row.copy(isDefaultTarget = false) else row
                },
            )
        } catch (error: CancellationException) { throw error }
        catch (error: Exception) {
            session.ensureCurrent()
            failed = true
            overview = null
            message = (if (afterWrite) "变更请求已结束，但刷新失败，当前默认目标及日志状态尚未确认，已隐藏旧置位。\n" else "实例清单读取失败，旧置位已隐藏。\n") +
                pluginAdvancedFailureMessage(error)
        } finally {
            if (session.isCurrent) loading = false
        }
    }

    fun openEditor(row: PluginInstanceDto) {
        if (busy || !session.canWrite || !isRegistered(row)) return
        confirmingId = null
        editingId = row.instanceId
        level = (row.configuredLevel ?: row.effectiveLevel).takeIf { it in pluginAdvancedLogLevels } ?: "INFO"
        expiry = pluginAdvancedExpiryToLocal(row.expiresAt)
        formError = null
    }

    fun closeEditor() { editingId = null; expiry = ""; formError = null }

    fun confirmDisable(row: PluginInstanceDto) {
        if (busy || row.isHost || !session.canWrite || !isRegistered(row)) return
        closeEditor()
        confirmingId = row.instanceId
    }

    fun cancelDisable() { if (!busy) confirmingId = null }

    fun toggleDefault(row: PluginInstanceDto) {
        if (!canEditDefault || !isRegistered(row)) return
        mutate("默认调用目标已更新。") {
            repository.setPluginDefaultInstance(sourceId, row.instanceId, !row.isDefaultTarget).getOrThrow()
        }
    }

    fun saveLevel(row: PluginInstanceDto) {
        if (busy || !session.canWrite || !isRegistered(row)) return
        if (level !in pluginAdvancedLogLevels) { formError = "请选择有效的日志等级。"; return }
        val expiresAt = try { pluginAdvancedExpiryToIso(expiry) }
        catch (_: IllegalArgumentException) {
            formError = "请输入有效的本地时间，如 2026-12-31 23:59；夏令时跳变中不存在或重复的时间请换一个时间。"
            return
        }
        val selectedLevel = level
        mutate("日志等级覆盖已更新。") {
            repository.setPluginInstanceLogLevel(sourceId, row.instanceId, selectedLevel, expiresAt).getOrThrow()
        }
    }

    fun clearLevel(row: PluginInstanceDto) {
        if (!isRegistered(row)) return
        mutate("日志等级覆盖已清除，现跟随全局等级。") {
            repository.setPluginInstanceLogLevel(sourceId, row.instanceId, null).getOrThrow()
        }
    }

    fun disable(row: PluginInstanceDto) {
        if (row.isHost || confirmingId != row.instanceId || !isRegistered(row)) return
        mutate("分身已停用，参数仍保留，可在本面板重新启用。") {
            repository.setPluginInstanceEnabled(row.instanceId, false).getOrThrow()
            session.ensureCurrent()
            disabledRows = disabledRows.filterNot { it.instanceId.equals(row.instanceId, ignoreCase = true) } +
                row.copy(isEnabled = false, isDefaultTarget = false, configuredLevel = null, expiresAt = null)
        }
    }

    fun canEnable(row: PluginInstanceDto): Boolean = pluginAdvancedCanEnableInstance(
        row, overview?.instances.orEmpty(), disabledRows,
    )

    fun enable(row: PluginInstanceDto) {
        if (!canEnable(row)) return
        mutate("分身已重新启用，业务参数与展示信息保留；默认目标与日志覆盖不会自动恢复。") {
            repository.setPluginInstanceEnabled(row.instanceId, true).getOrThrow()
            session.ensureCurrent()
            disabledRows = disabledRows.filterNot { it.instanceId.equals(row.instanceId, ignoreCase = true) }
        }
    }

    private fun isRegistered(row: PluginInstanceDto): Boolean = overview?.instances?.any {
        it.instanceId.equals(row.instanceId, ignoreCase = true) && it.enabledStateKnown && it.isEnabled
    } == true

    private fun mutate(successMessage: String, operation: suspend () -> Unit) {
        if (busy || !session.canWrite) return
        busy = true
        message = null
        failed = false
        session.launch {
            var writeFailure: String? = null
            try {
                try {
                    session.ensureCurrent()
                    check(session.canWrite)
                    operation()
                    session.ensureCurrent()
                    message = successMessage
                } catch (error: CancellationException) { throw error }
                catch (error: Exception) {
                    session.ensureCurrent()
                    writeFailure = "操作未能确认成功。${pluginAdvancedFailureMessage(error)}"
                }
                closeEditor()
                confirmingId = null
                // 即使网络错误也可能服务端已经提交；让父页失效，并统一重读而非本地猜测置位。
                onChanged()
                session.ensureCurrent()
                readOverview(afterWrite = true)
                if (writeFailure != null) {
                    message = listOfNotNull(writeFailure, message?.takeIf { failed }).joinToString("\n")
                    failed = true
                }
            } finally {
                if (session.isCurrent) busy = false
            }
        }
    }
}

/** 将刚停用的本地记录合并到列表尾部；不让这些记录保留默认目标或日志覆盖置位。 */
internal fun pluginAdvancedMergeInstanceRows(
    registered: List<PluginInstanceDto>,
    disabled: List<PluginInstanceDto>,
): List<PluginInstanceDto> {
    val retained = disabled.filterNot { it.isHost }
        .map { it.copy(isEnabled = false, isDefaultTarget = false, configuredLevel = null, expiresAt = null) }
    val retainedIds = retained.map { it.instanceId.lowercase(Locale.ROOT) }.toSet()
    return (registered.filterNot { it.instanceId.lowercase(Locale.ROOT) in retainedIds } + retained)
        .distinctBy { it.instanceId.lowercase(Locale.ROOT) }
}

/** 新权威清单重新登记的实例移出本地停用快照；此步骤只能在刷新响应到达后调用。 */
internal fun pluginAdvancedReconcileDisabledRows(
    disabled: List<PluginInstanceDto>,
    fresh: List<PluginInstanceDto>,
): List<PluginInstanceDto> = disabled.filterNot { saved ->
    fresh.any { it.instanceId.equals(saved.instanceId, ignoreCase = true) && it.enabledStateKnown && it.isEnabled }
}

/** 仅允许恢复服务端或本次成功停用回执已确认的分身；未知状态不等于停用。 */
internal fun pluginAdvancedCanEnableInstance(
    row: PluginInstanceDto,
    fresh: List<PluginInstanceDto>,
    disabled: List<PluginInstanceDto>,
): Boolean = !row.isHost && row.enabledStateKnown && !row.isEnabled && (fresh + disabled).any {
    it.instanceId.equals(row.instanceId, ignoreCase = true) && it.enabledStateKnown && !it.isEnabled
}

/** 停用仍保留登记信息，只有从未登记分身时后端才直接回退本体。 */
internal fun pluginAdvancedHasRegisteredClones(rows: List<PluginInstanceDto>): Boolean = rows.any { !it.isHost }

/** 与系统全局日志配置一致的后端等级名称。 */
private val pluginAdvancedLogLevels = listOf("DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL")

/** 严格本地时间格式；使用 uuuu 避免严格解析 yyyy 时缺少纪元的问题。 */
private val pluginAdvancedLocalTimeFormat = DateTimeFormatter.ofPattern("uuuu-MM-dd HH:mm", Locale.ROOT)
    .withResolverStyle(ResolverStyle.STRICT)

/** 本地输入转换为带时区 ISO 时间；拒绝夏令时缺口与重复时间，防止静默提前或延后过期。 */
internal fun pluginAdvancedExpiryToIso(raw: String, zone: ZoneId = ZoneId.systemDefault()): String? {
    if (raw.isBlank()) return null
    val local = try { LocalDateTime.parse(raw.trim(), pluginAdvancedLocalTimeFormat) }
    catch (error: java.time.DateTimeException) { throw IllegalArgumentException("无效本地日期时间", error) }
    val offsets = zone.rules.getValidOffsets(local)
    require(offsets.size == 1) { "本地时间不存在或存在歧义" }
    return local.atOffset(offsets.single()).format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)
}

/** 服务端带时区失效时间转换为设备本地编辑值，无法解析时不回显原始正文。 */
internal fun pluginAdvancedExpiryToLocal(raw: String?, zone: ZoneId = ZoneId.systemDefault()): String =
    raw?.let {
        runCatching { OffsetDateTime.parse(it).atZoneSameInstant(zone).format(pluginAdvancedLocalTimeFormat) }.getOrDefault("")
    }.orEmpty()

/** 未知启用状态单独显示，不把协议中的保守占位误标成已停用。 */
internal fun pluginAdvancedEnabledStateLabel(row: PluginInstanceDto): String = when {
    !row.enabledStateKnown -> "启用状态未知"
    row.isEnabled -> "已启用"
    else -> "已停用"
}

/** 独立实例卡片按需展开确认或日志编辑器，操作使用换行布局适配窄屏和大字体。 */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun PluginAdvancedInstanceCard(
    row: PluginInstanceDto,
    isCurrent: Boolean,
    state: PluginInstanceManagementState,
    canWrite: Boolean,
) {
    val enabled = canWrite && !state.busy
    Card(modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(row.displayName.ifBlank { row.instanceId }, style = MaterialTheme.typography.titleMedium)
            Text(
                buildList {
                    add(if (row.isHost) "本体" else "分身")
                    if (isCurrent) add("当前打开的实例")
                    add(pluginAdvancedEnabledStateLabel(row))
                    if (row.enabledStateKnown && row.isEnabled && row.isDefaultTarget && state.overview?.overlayFailed == false) add("默认调用目标")
                }.joinToString(" · "),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.primary,
            )
            Text(row.instanceId, style = MaterialTheme.typography.bodySmall)
            if (!row.enabledStateKnown) {
                Text("启用状态未知，请刷新。为避免误操作，该实例暂不开放写操作。", style = MaterialTheme.typography.bodyMedium)
            } else if (row.isEnabled) {
                Text(
                    listOfNotNull(
                        row.configuredLevel?.let { "日志覆盖：$it" } ?: "日志跟随全局",
                        "当前生效：${row.effectiveLevel}",
                        row.expiresAt?.let { "失效时间：${pluginAdvancedDisplayExpiry(it)}" },
                    ).joinToString("\n"),
                    style = MaterialTheme.typography.bodyMedium,
                )
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(
                        enabled = enabled && state.canEditDefault,
                        onClick = { state.toggleDefault(row) },
                    ) { Text(if (row.isDefaultTarget) "取消默认调用目标" else "设为默认调用目标") }
                    OutlinedButton(enabled = enabled, onClick = { state.openEditor(row) }) { Text("日志等级") }
                    if (!row.isHost) TextButton(enabled = enabled, onClick = { state.confirmDisable(row) }) { Text("停用分身") }
                }
            } else {
                Text("参数与展示信息仍保留；默认目标和日志覆盖已清除。", style = MaterialTheme.typography.bodyMedium)
                if (!row.isHost) OutlinedButton(enabled = enabled && state.canEnable(row), onClick = { state.enable(row) }) { Text("重新启用此分身") }
                else Text("本体启停请在网页版管理。", style = MaterialTheme.typography.bodySmall)
            }
            if (state.editingId == row.instanceId && row.enabledStateKnown && row.isEnabled) {
                HorizontalDivider()
                Text("日志等级覆盖", style = MaterialTheme.typography.titleSmall)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    pluginAdvancedLogLevels.forEach { option ->
                        FilterChip(
                            selected = state.level == option,
                            onClick = { state.level = option },
                            enabled = enabled,
                            label = { Text(option) },
                        )
                    }
                }
                NativeFormSection(
                    footer = "按设备时区 ${ZoneId.systemDefault().id} 输入；留空表示不过期。提交时自动附带时区，夏令时重复或不存在的时间不接受。",
                ) {
                    NativeFormInputRow(
                        label = "可选失效时间",
                        value = state.expiry,
                        onValueChange = { state.expiry = it.take(32) },
                        placeholder = "2026-12-31 23:59",
                        errorText = state.formError,
                        enabled = enabled,
                        monospace = true,
                    )
                }
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(enabled = enabled, onClick = { state.saveLevel(row) }) { Text("保存覆盖") }
                    if (row.configuredLevel != null) TextButton(enabled = enabled, onClick = { state.clearLevel(row) }) { Text("清除覆盖") }
                    TextButton(enabled = !state.busy, onClick = state::closeEditor) { Text("取消") }
                }
            }
            if (state.confirmingId == row.instanceId && !row.isHost && row.enabledStateKnown && row.isEnabled) {
                HorizontalDivider()
                Text("确认停用“${row.displayName.ifBlank { row.instanceId }}”？", style = MaterialTheme.typography.titleSmall)
                Text("停用不是删除：业务参数与展示信息原样保留，重新启用即可恢复。默认调用目标置位与日志等级覆盖会清除，重新启用也不会自动恢复。", style = MaterialTheme.typography.bodyMedium)
                Text("停用后它会离开在册清单；本次面板内保留一行便于撤销。", style = MaterialTheme.typography.bodySmall)
                if (row.isDefaultTarget) {
                    Text("此分身是默认调用目标；停用仍保留分身登记，重新设置默认目标前，未指定实例的调用会失败。", color = MaterialTheme.colorScheme.error)
                }
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(enabled = enabled, onClick = { state.disable(row) }) { Text("确认停用") }
                    TextButton(enabled = !state.busy, onClick = state::cancelDisable) { Text("取消") }
                }
            }
        }
    }
}

/** 带时区失效时间的本地化展示，解析失败只显示不可用提示。 */
private fun pluginAdvancedDisplayExpiry(raw: String): String = runCatching {
    OffsetDateTime.parse(raw).atZoneSameInstant(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofPattern("uuuu-MM-dd HH:mm z", Locale.getDefault()))
}.getOrDefault("时间格式暂不可用")
