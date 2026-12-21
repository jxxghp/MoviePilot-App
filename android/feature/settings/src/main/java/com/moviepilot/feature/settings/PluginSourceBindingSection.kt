package com.moviepilot.feature.settings

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.rustbridge.*
import kotlinx.coroutines.launch

/** 关于页的来源事务工作域；读写固定到打开时的会话，失败不自动重试安装或回退旧接口。 */
@Composable
internal fun PluginSourceBindingSection(
    plugin: PluginItemDto,
    repository: MoviePilotRepository,
    refreshKey: Int,
    onBusyChanged: (Boolean) -> Unit,
    onChanged: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val colors = LocalMoviePilotColors.current
    val openedSession = remember { repository.session.value }
    val session by repository.session.collectAsState()
    val canManage = session === openedSession && (session as? SessionState.Authenticated)?.identity?.isSuperuser == true
    val sourceId = pluginManagementSourceId(plugin)
    var options by remember { mutableStateOf<PluginSourceOptionsDto?>(null) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var outcome by remember { mutableStateOf<PluginSourceInstallOutcomeDto?>(null) }
    var selectedKey by remember { mutableStateOf<String?>(null) }
    var choicesOpen by remember { mutableStateOf(false) }
    var confirmation by remember { mutableStateOf<PluginSourceConfirmation?>(null) }
    val latestOnChanged by rememberUpdatedState(onChanged)

    suspend fun load(force: Boolean) {
        if (repository.session.value !== openedSession) return
        loading = true
        error = null
        options = null
        selectedKey = null
        confirmation = null
        try {
            repository.fetchPluginSourceOptions(sourceId, force).onSuccess {
                if (repository.session.value === openedSession) options = it
            }.onFailure {
                if (repository.session.value === openedSession) error = it.message ?: "来源信息暂时无法读取，请稍后重试"
            }
        } finally { loading = false }
    }
    LaunchedEffect(sourceId, refreshKey) { if (!busy) load(force = refreshKey > 0) }
    if (session !== openedSession) return

    PluginSourceBindingContent(
        options = options, loading = loading, busy = busy, error = error, canManage = canManage,
        choicesOpen = choicesOpen, selectedKey = selectedKey,
        onChoicesOpen = { choicesOpen = it; selectedKey = null },
        onSelected = { selectedKey = it },
        onRefresh = { scope.launch { load(force = true) } },
        onConfirm = { confirmation = pluginSourceConfirmation(options, selectedKey) },
    ) {
        if (sourceId != plugin.id) Text("此绑定属于源插件 $sourceId，更改将影响同源插件的所有实例。", color = colors.warning, fontSize = 12.sp)
        outcome?.let {
            Text(if (it.restartRequired) "仓库操作已完成，重启 MoviePilot 后完成依赖更新。" else "仓库操作已完成。",
                color = if (it.restartRequired) colors.warning else colors.success)
            if (!it.message.isNullOrBlank()) Text(it.message.orEmpty(), color = colors.textSecondary, fontSize = 12.sp)
        }
    }

    confirmation?.let { pending ->
        AlertDialog(
            onDismissRequest = { if (!busy) confirmation = null },
            title = { Text(if (pending.isChange) "确认更换仓库" else "确认绑定仓库") },
            text = { Text(pending.description(plugin.name)) },
            dismissButton = { TextButton(enabled = !busy, onClick = { confirmation = null }) { Text("取消") } },
            confirmButton = {
                TextButton(enabled = canManage && !busy, onClick = {
                    if (busy || !canManage || repository.session.value !== openedSession) return@TextButton
                    busy = true
                    onBusyChanged(true)
                    error = null
                    outcome = null
                    scope.launch {
                        try {
                            if (repository.session.value !== openedSession) return@launch
                            val revision = pending.expectedRevision
                            val result = if (revision == null) repository.bindPluginSource(sourceId, pending.target.repoUrl.orEmpty())
                                else repository.changePluginSource(sourceId, pending.target.repoUrl.orEmpty(), revision)
                            if (repository.session.value !== openedSession) return@launch
                            confirmation = null
                            choicesOpen = false
                            options = null
                            selectedKey = null
                            result.onSuccess {
                                outcome = it
                                latestOnChanged()
                                load(force = true)
                            }.onFailure {
                                error = "${it.message ?: "仓库操作未能确认"}。请重新读取来源信息确认结果，不要重复提交。"
                            }
                        } finally {
                            busy = false
                            onBusyChanged(false)
                        }
                    }
                }) { Text(if (busy) "正在安装…" else pending.actionLabel) }
            },
        )
    }
}

/** 来源面板的原生展示与选择；与网络工作域分离，便于覆盖单选、权限和加载错误交互。 */
@Composable
internal fun PluginSourceBindingContent(
    options: PluginSourceOptionsDto?,
    loading: Boolean,
    busy: Boolean,
    error: String?,
    canManage: Boolean,
    choicesOpen: Boolean,
    selectedKey: String?,
    onChoicesOpen: (Boolean) -> Unit,
    onSelected: (String?) -> Unit,
    onRefresh: () -> Unit,
    onConfirm: () -> Unit,
    footer: @Composable ColumnScope.() -> Unit = {},
) {
    val colors = LocalMoviePilotColors.current
    val bound = options?.identity?.hasTrustedOnlineSource == true
    val candidates = options?.actionCandidates.orEmpty()
    val enabled = canManage && !loading && !busy
    CinematicPanel(padding = 16.dp, showsShadow = false) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("来源绑定", fontWeight = FontWeight.Bold, color = colors.textPrimary)
            if (loading || busy) LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
            if (error != null) Text(error, color = colors.danger, fontSize = 13.sp)
            if (options != null) {
                Text("仓库：${if (bound) pluginSourceKeyLabel(options.identity?.trustedSourceKey) else "未绑定"}", color = colors.textPrimary)
                val identity = options.identity
                if (bound && identity?.trustedSourceType == "official") Text("官方仓库", color = colors.accent, fontSize = 12.sp)
                if (identity != null) Text("运行来源：${if (identity.payloadSourceType == "local") "本地" else pluginSourceKeyLabel(identity.payloadSourceKey)}",
                    color = colors.textSecondary, fontSize = 12.sp)
                Text(if (bound) "插件只会从已绑定仓库更新。" else "当前插件尚未绑定，请选择仓库。", color = colors.textSecondary, fontSize = 13.sp)
                if (options.candidates.any { it.sourceType == "local" }) Text("已配置本地来源；本地载荷与在线仓库绑定分别管理。", color = colors.textMuted, fontSize = 12.sp)
                if (options.selectionReason.isNotBlank()) Text(options.selectionReason,
                    color = if (options.selectionStatus in setOf("unavailable", "incomplete")) colors.warning else colors.textMuted, fontSize = 12.sp)
                if (!canManage) Text("仅管理员可绑定或更换插件仓库。", color = colors.warning, fontSize = 12.sp)
                if (candidates.isEmpty()) Text(if (bound) "暂无其他可用在线仓库" else "当前没有可用于绑定的在线仓库", color = colors.textMuted, fontSize = 12.sp)
                else if (!choicesOpen) {
                    TextButton(enabled = enabled, onClick = { onChoicesOpen(true) }) { Text(if (bound) "更换仓库" else "绑定仓库") }
                } else {
                    Column(Modifier.selectableGroup()) {
                        candidates.forEach { candidate ->
                            Row(
                                modifier = Modifier.fillMaxWidth().selectable(
                                    selected = selectedKey == candidate.sourceKey, enabled = enabled, role = Role.RadioButton,
                                    onClick = { onSelected(candidate.sourceKey) },
                                ).padding(vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                RadioButton(selected = selectedKey == candidate.sourceKey, onClick = null, enabled = enabled)
                                Column(modifier = Modifier.weight(1f).padding(start = 10.dp)) {
                                    Text(pluginSourceKeyLabel(candidate.sourceKey), color = colors.textPrimary)
                                    Text("${if (candidate.sourceType == "official") "官方" else "第三方"} · v${candidate.pluginVersion ?: "-"} · ${candidate.packageGeneration}",
                                        color = colors.textMuted, fontSize = 12.sp)
                                }
                            }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        TextButton(enabled = !busy, onClick = { onChoicesOpen(false) }) { Text("取消选择") }
                        Button(enabled = enabled && pluginSourceConfirmation(options, selectedKey) != null, onClick = onConfirm) {
                            Text(if (bound) "更换仓库" else "绑定仓库")
                        }
                    }
                    if (bound && identity?.revision == null) Text("来源版本缺失，请重新读取后再更换仓库。", color = colors.warning, fontSize = 12.sp)
                }
            }
            footer()
            TextButton(enabled = !loading && !busy, onClick = onRefresh) { Text("重新读取来源") }
        }
    }
}
