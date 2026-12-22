@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package com.moviepilot.feature.settings

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeFormDivider
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.rustbridge.*
import kotlinx.coroutines.launch

/** 卡片和详情页共享的补全面板入口，退出或切换账号时销毁当前工作域。 */
@Composable
internal fun PluginManagementSheet(
    plugin: PluginItemDto,
    page: PluginManagementPage,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
    onChanged: () -> Unit,
) {
    val session by repository.session.collectAsState()
    val openedSession = remember { session }
    LaunchedEffect(session) { if (session !== openedSession) onDismiss() }
    if (session !== openedSession) return
    key(plugin.id, page) {
        when (page) {
            PluginManagementPage.About -> PluginAboutSheet(plugin, repository, onDismiss, onChanged = onChanged)
            PluginManagementPage.History -> PluginAboutSheet(plugin, repository, onDismiss, historyOnly = true)
            PluginManagementPage.Clone -> PluginCloneSheet(plugin, repository, onDismiss, onChanged)
            PluginManagementPage.Capabilities -> PluginRuntimeCapabilitiesSheet(plugin, repository, onDismiss)
            PluginManagementPage.DataSummary -> PluginDataSummarySheet(plugin, repository, onDismiss)
            PluginManagementPage.Instances -> PluginInstanceManagementSheet(plugin, repository, onDismiss, onChanged)
        }
    }
}

/** 仅向系统浏览器交付经校验的外链，不附加实例令牌或 Cookie。 */
@Composable
private fun PluginExternalLink(title: String, rawUrl: String?) {
    val context = LocalContext.current
    val url = safePluginExternalUrl(rawUrl) ?: return
    TextButton(onClick = {
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
    }) { Text(title) }
}

/** 原生关于与只读版本历史，详情失败仍保留卡片已有基本信息。 */
@Composable
private fun PluginAboutSheet(
    plugin: PluginItemDto,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
    historyOnly: Boolean = false,
    onChanged: () -> Unit = {},
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var releaseError by remember { mutableStateOf<String?>(null) }
    var about by remember { mutableStateOf<PluginAboutDto?>(null) }
    var releases by remember { mutableStateOf<PluginReleasesDto?>(null) }
    var sourceBusy by remember { mutableStateOf(false) }
    var sourceRefreshKey by remember { mutableStateOf(0) }
    suspend fun load() {
        loading = true
        error = null
        releaseError = null
        try {
            repository.fetchPluginAbout(plugin.id, plugin.repoUrl, plugin.installed, sourcePluginId = pluginManagementSourceId(plugin))
                .onSuccess { about = it }
                .onFailure { error = it.message ?: "插件详情读取失败" }
            if (historyOnly) {
                repository.fetchPluginReleases(plugin.id, plugin.repoUrl, force = true)
                    .onSuccess { releases = it }
                    .onFailure { releaseError = it.message ?: "版本清单读取失败" }
            }
        } finally { loading = false }
    }
    LaunchedEffect(plugin.id) { load() }
    val releasesHistory = about?.history.orEmpty().toMutableMap()
    releases?.items.orEmpty().forEach { release ->
        val version = release.version.removePrefix("v").removePrefix("V")
        if (releasesHistory.keys.none { it.removePrefix("v").removePrefix("V") == version }) {
            releasesHistory[release.version] = release.body
        }
    }
    val history = releasesHistory.toMap()
    val versions = history.keys.sortedWith { a, b -> comparePluginHistoryVersions(b, a) }
    val isInstance = plugin.isInstance || (plugin.sourcePluginId.isNotBlank() && !plugin.sourcePluginId.equals(plugin.id, ignoreCase = true))
    NativeGlassSheet(onDismissRequest = { if (!sourceBusy) onDismiss() }) {
        LazyColumn(contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                Text(if (historyOnly) "版本历史 · ${plugin.name}" else "关于 · ${plugin.name}", fontSize = 19.sp, fontWeight = FontWeight.Bold, color = colors.textPrimary)
            }
            if (!historyOnly) {
                item {
                    CinematicPanel(padding = 16.dp, showsShadow = false) {
                        SelectionContainer {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(if (isInstance) plugin.name else about?.name?.ifBlank { plugin.name } ?: plugin.name, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                                Text("版本：${about?.version ?: plugin.version}", color = colors.textSecondary)
                                Text("作者：${about?.author?.ifBlank { plugin.author } ?: plugin.author}", color = colors.textSecondary)
                                Text(if (isInstance) plugin.desc else about?.description?.ifBlank { plugin.desc } ?: plugin.desc, color = colors.textSecondary)
                                Text("插件 ID：${plugin.id}", fontSize = 12.sp, color = colors.textMuted)
                                if (plugin.sourcePluginId.isNotBlank() && plugin.sourcePluginId != plugin.id) Text("源插件：${plugin.sourcePluginId}", fontSize = 12.sp, color = colors.textMuted)
                                if (!plugin.runtimeState.isNullOrBlank()) Text("运行状态：${plugin.runtimeState}", fontSize = 12.sp, color = colors.textSecondary)
                                if (!plugin.runtimeMessage.isNullOrBlank()) Text(plugin.runtimeMessage.orEmpty(), color = colors.warning)
                            }
                        }
                    }
                }
                if (plugin.labels.isNotEmpty()) item { Text("标签：${plugin.labels.joinToString(" · ")}", color = colors.textSecondary) }
                if (plugin.installed) item {
                    PluginSourceBindingSection(
                        plugin = plugin, repository = repository, refreshKey = sourceRefreshKey,
                        onBusyChanged = { sourceBusy = it },
                        onChanged = { onChanged(); scope.launch { load() } },
                    )
                }
                item {
                    Column {
                        PluginExternalLink("使用说明", about?.readmeUrl ?: plugin.readmeUrl)
                        PluginExternalLink("作者主页", about?.authorUrl ?: plugin.authorUrl)
                        PluginExternalLink("项目主页", plugin.repoUrl)
                    }
                }
                if (about?.documentationUnavailable == true) item { Text("当前服务端未提供可用的使用说明链接。", fontSize = 12.sp, color = colors.textMuted) }
            }
            if (loading) item { LinearProgressIndicator(modifier = Modifier.fillMaxWidth()) }
            if (error != null) item { Text(error.orEmpty(), color = colors.danger) }
            if (releaseError != null) item { Text(releaseError.orEmpty(), color = colors.warning) }
            if (versions.isNotEmpty()) item { Text("更新记录", fontWeight = FontWeight.Bold, color = colors.textPrimary) }
            items(versions, key = { it }) { version ->
                CinematicPanel(padding = 14.dp, showsShadow = false) {
                    SelectionContainer {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(version, fontWeight = FontWeight.Bold, color = colors.accent)
                            Text(history[version].orEmpty().ifBlank { "此版本未提供更新说明" }, color = colors.textSecondary, fontSize = 13.sp)
                        }
                    }
                }
            }
            if (!loading && versions.isEmpty()) item { Text("暂无版本历史", color = colors.textMuted) }
            item { TextButton(enabled = !loading && !sourceBusy, onClick = { sourceRefreshKey++; scope.launch { load() } }) { Text(if (historyOnly) "重新读取" else "重新读取详情") } }
        }
    }
}

/** 原生分身表单：后缀留空自动分配，恢复时显式选择是否沿用原配置。 */
@Composable
private fun PluginCloneSheet(
    plugin: PluginItemDto,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
    onChanged: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    val session by repository.session.collectAsState()
    val originalSession = remember { repository.session.value }
    val canManage = (session as? SessionState.Authenticated)?.identity?.isSuperuser == true && session === originalSession
    val isClone = plugin.isInstance || (plugin.sourcePluginId.isNotBlank() && !plugin.sourcePluginId.equals(plugin.id, ignoreCase = true))
    var suffix by remember { mutableStateOf("") }
    var name by remember { mutableStateOf("${plugin.name} 分身") }
    var description by remember { mutableStateOf(plugin.desc) }
    var icon by remember { mutableStateOf("") }
    var restorePrevious by remember { mutableStateOf(true) }
    var restorable by remember { mutableStateOf<List<PluginRestorableInstanceDto>>(emptyList()) }
    var loading by remember { mutableStateOf(!isClone) }
    var busy by remember { mutableStateOf(false) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var fieldErrors by remember { mutableStateOf<Map<String, List<String>>>(emptyMap()) }
    var completed by remember { mutableStateOf<PluginCloneOutcomeDto?>(null) }
    val matched = restorable.firstOrNull { it.suffix.equals(suffix.trim(), ignoreCase = true) }
    var restoredInstanceId by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(matched?.instanceId) {
        if (restoredInstanceId != matched?.instanceId) {
            // 恢复时空展示字段表示沿用旧值，不能把“新建分身”默认文案覆盖到旧实例。
            if (matched != null) {
                name = ""
                description = ""
                icon = ""
                restorePrevious = true
            } else if (restoredInstanceId != null) {
                name = "${plugin.name} 分身"
                description = plugin.desc
                icon = ""
                restorePrevious = true
            }
            restoredInstanceId = matched?.instanceId
        }
    }
    val suffixError = pluginCloneSuffixError(suffix) ?: fieldErrors["suffix"]?.joinToString("；")
    suspend fun loadRestorable() {
        loading = true
        loadError = null
        try {
            repository.fetchPluginRestorableInstances(plugin.id)
                .onSuccess { restorable = it }
                .onFailure { loadError = it.message ?: "可恢复实例读取失败" }
        } finally { loading = false }
    }
    LaunchedEffect(plugin.id) { if (!isClone) loadRestorable() }
    NativeGlassSheet(onDismissRequest = { if (!busy) onDismiss() }) {
        LazyColumn(contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item { Text("分身 · ${plugin.name}", fontSize = 19.sp, fontWeight = FontWeight.Bold, color = colors.textPrimary) }
            if (isClone) {
                item { Text("分身不能再次创建分身，请回到源插件「${pluginManagementSourceId(plugin)}」操作。", color = colors.warning) }
            } else if (completed != null) {
                item {
                    val result = completed!!
                    Text(if (result.partialSuccess) "分身已创建，但运行时补挂未全部完成。请到实例管理检查，不要重复提交。" else "分身操作成功", color = if (result.partialSuccess) colors.warning else colors.success)
                    Text("实例 ID：${result.instanceId}", color = colors.textPrimary)
                    if (result.message.isNotBlank()) Text(result.message, color = colors.textSecondary)
                    TextButton(onClick = onDismiss) { Text("关闭") }
                }
            } else {
                item { Text("新建独立配置的插件实例；后缀留空由服务端分配。指定已停用实例的后缀可恢复该实例。", color = colors.textSecondary, fontSize = 13.sp) }
                if (!canManage) item { Text("仅管理员可创建或恢复分身。", color = colors.warning) }
                if (loading) item { LinearProgressIndicator(modifier = Modifier.fillMaxWidth()) }
                if (loadError != null) item {
                    Text("${loadError}。仍可新建；若填写旧后缀，默认保留已有配置。", color = colors.warning, fontSize = 12.sp)
                    TextButton(enabled = !busy && !loading, onClick = { scope.launch { loadRestorable() } }) { Text("重新读取可恢复实例") }
                }
                if (restorable.isNotEmpty()) item { Text("可恢复实例", fontWeight = FontWeight.Bold, color = colors.textPrimary) }
                items(restorable, key = { it.instanceId }) { target ->
                    TextButton(enabled = !busy, onClick = { suffix = target.suffix; fieldErrors = fieldErrors - "suffix"; error = null }) {
                        Text("${target.pluginName ?: target.instanceId} · ${target.suffix}")
                    }
                }
                item {
                    NativeFormSection(
                        title = "分身信息",
                        footer = "后缀仅支持英文字母或数字，最多 20 个字符；图标留空时使用源插件图标。",
                    ) {
                        NativeFormInputRow(
                            label = "后缀（可留空）",
                            value = suffix,
                            onValueChange = { suffix = it; fieldErrors = fieldErrors - "suffix"; error = null },
                            placeholder = "留空自动分配",
                            errorText = suffixError,
                            enabled = !busy,
                        )
                        NativeFormDivider()
                        NativeFormInputRow(
                            label = "分身名称",
                            value = name,
                            onValueChange = { name = it; fieldErrors = fieldErrors - "name" },
                            placeholder = "输入分身名称",
                            errorText = fieldErrors["name"]?.joinToString("；"),
                            enabled = !busy,
                        )
                        NativeFormDivider()
                        NativeFormInputRow(
                            label = "分身描述",
                            value = description,
                            onValueChange = { description = it; fieldErrors = fieldErrors - "description" },
                            placeholder = "可选描述说明",
                            errorText = fieldErrors["description"]?.joinToString("；"),
                            enabled = !busy,
                        )
                        NativeFormDivider()
                        NativeFormInputRow(
                            label = "图标",
                            value = icon,
                            onValueChange = { icon = it; fieldErrors = fieldErrors - "icon" },
                            placeholder = "留空使用源插件图标",
                            errorText = fieldErrors["icon"]?.joinToString("；"),
                            enabled = !busy,
                        )
                    }
                }
                if (matched != null) item {
                    Text("将恢复：${matched.instanceId}", fontWeight = FontWeight.Bold, color = colors.accent)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Checkbox(checked = restorePrevious, onCheckedChange = { restorePrevious = it }, enabled = !busy)
                        Text("沿用该实例留存的业务配置；取消勾选将使用源插件重新建立配置。", color = colors.textSecondary, modifier = Modifier.weight(1f))
                    }
                }
                if (error != null) item { Text(error.orEmpty(), color = colors.danger) }
                item {
                    Button(
                        enabled = canManage && !busy && !loading && suffixError == null,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = {
                            if (!busy && repository.session.value === originalSession && canManage) {
                                val request = PluginCloneRequestDto(
                                    suffix = suffix.trim().ifBlank { null }, name = name.trim(),
                                    description = description.trim(), icon = icon.trim().ifBlank { null },
                                    restorePrevious = if (matched != null) restorePrevious else true,
                                )
                                busy = true
                                error = null
                                scope.launch {
                                    try {
                                        if (repository.session.value !== originalSession) return@launch
                                        repository.clonePlugin(plugin.id, request).onSuccess {
                                            if (repository.session.value !== originalSession) return@onSuccess
                                            completed = it
                                            onChanged()
                                        }.onFailure {
                                            if (repository.session.value !== originalSession) return@onFailure
                                            error = it.message ?: "分身操作失败"
                                            fieldErrors = (it as? PluginApiException)?.fieldErrors.orEmpty()
                                        }
                                    } finally { busy = false }
                                }
                            }
                        },
                    ) {
                        Text(if (busy) "正在处理…" else if (matched != null) "恢复分身" else "创建分身")
                    }
                }
            }
        }
    }
}
