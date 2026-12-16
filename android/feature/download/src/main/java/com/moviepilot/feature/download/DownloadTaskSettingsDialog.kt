package com.moviepilot.feature.download

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.Label
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.rustbridge.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch

/** 打开下载任务的设置，按任务身份隔离草稿、预览和保存。 */
@Composable
internal fun DownloadTaskSettingsDialog(
    task: DownloadTaskDto,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
    onSaved: () -> Unit,
) {
    key(repository, task.hash, task.downloader) {
        DownloadTaskSettingsDialogContent(task, repository, onDismiss, onSaved)
    }
}

/** 编辑器明确区分保存、预览和执行来源分类。 */
private enum class SettingsAction { SAVE, PREVIEW, EXECUTE }

/** 加载固定任务的快照，按账号和操作代次显示回执。 */
@Composable
private fun DownloadTaskSettingsDialogContent(
    task: DownloadTaskDto,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
    onSaved: () -> Unit,
) {
    val identity = remember { DownloadTaskSettingsIdentity(task.hash, task.downloader) }
    val api = remember { repository.downloadTaskSettingsApi(identity) }
    val capturedSession = remember { repository.session.value }
    val scope = rememberCoroutineScope()
    val latestDismiss by rememberUpdatedState(onDismiss)
    val latestSaved by rememberUpdatedState(onSaved)
    var closed by remember { mutableStateOf(false) }
    var sessionChanged by remember { mutableStateOf(false) }
    var operationJob by remember { mutableStateOf<Job?>(null) }
    var loading by remember { mutableStateOf(true) }
    var retryLoad by remember { mutableIntStateOf(0) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var snapshot by remember { mutableStateOf<DownloadTaskSettingsSnapshot?>(null) }
    var form by remember { mutableStateOf(DownloadTaskSettingsForm()) }
    var action by remember { mutableStateOf<SettingsAction?>(null) }
    var failedAction by remember { mutableStateOf<SettingsAction?>(null) }
    var actionError by remember { mutableStateOf<String?>(null) }
    var validationVisible by remember { mutableStateOf(false) }
    var results by remember { mutableStateOf<List<DownloadTaskSettingsOperation>>(emptyList()) }
    var manualMediaCategory by remember { mutableStateOf("") }
    var preview by remember { mutableStateOf<DownloadTaskSourceClassification?>(null) }
    DisposableEffect(api) {
        onDispose { closed = true; operationJob?.cancel() }
    }
    val caps = snapshot?.capabilities ?: DownloadTaskSettingsCapabilities("")
    val validation = validateDownloadTaskSettings(form, caps)
    val patch = snapshot?.let { value ->
        if (validation.isEmpty()) createDownloadTaskSettingsPatch(value, form) else null
    }
    val busy = action != null
    val editable = !closed && !loading && !sessionChanged && !busy && snapshot != null && caps.known

    /** 关闭弹窗并取消本次写入等待。 */
    fun dismiss() {
        if (closed) return
        closed = true
        operationJob?.cancel()
        latestDismiss()
    }
    /** 只通知仍属于当前会话的界面。 */
    fun saved() {
        if (closed || repository.session.value !== capturedSession) return
        closed = true
        latestSaved()
    }
    /** 保留草稿；路径改变时清除旧预览。 */
    fun updateForm(value: DownloadTaskSettingsForm) {
        form = value
        // A path edit invalidates a previous movement plan. Neither edit triggers a request.
        if (preview != null && value.savePath != snapshot?.initial?.savePath) preview = null
        actionError = null
        failedAction = null
    }
    /** 在提交时固定草稿和预览，完成后按回执处理。 */
    fun perform(requested: SettingsAction) {
        if (!editable) return
        val baseline = snapshot ?: return
        val submitted = form
        val submittedPreview = preview
        if (requested == SettingsAction.SAVE) {
            validationVisible = true
            if (validation.isNotEmpty() || patch?.hasChanges != true) return
        }
        if (requested == SettingsAction.EXECUTE &&
            (submittedPreview == null || submittedPreview.mediaCategory != manualMediaCategory.trim() || !submittedPreview.changed)) return
        action = requested // synchronous guard before launch prevents rapid double taps
        actionError = null
        failedAction = null
        operationJob = scope.launch {
            try {
                when (requested) {
                    SettingsAction.SAVE -> {
                        val submittedPatch = createDownloadTaskSettingsPatch(baseline, submitted)
                        val response = api.save(baseline, submitted)
                        currentCoroutineContext().ensureActive()
                        if (closed || repository.session.value !== capturedSession) return@launch
                        val accepted = acceptDownloadTaskSettingsChanges(baseline, submitted, submittedPatch, response)
                        snapshot = accepted.snapshot
                        form = accepted.form
                        results = response.results
                        if (response.results.any { it.success && it.operation == "save_path" }) preview = null
                        if (response.success) saved() else {
                            actionError = response.message
                            failedAction = SettingsAction.SAVE
                        }
                    }
                    SettingsAction.PREVIEW -> {
                        val response = api.preview(manualMediaCategory)
                        currentCoroutineContext().ensureActive()
                        if (!closed && repository.session.value === capturedSession) preview = response
                    }
                    SettingsAction.EXECUTE -> {
                        val response = api.execute(checkNotNull(submittedPreview))
                        currentCoroutineContext().ensureActive()
                        if (!closed && repository.session.value === capturedSession) {
                            preview = response
                            saved()
                        }
                    }
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                currentCoroutineContext().ensureActive()
                if (!closed && repository.session.value === capturedSession) {
                    actionError = error.message.orEmpty()
                    failedAction = requested
                }
            } finally {
                if (!closed) action = null
            }
        }
    }
    LaunchedEffect(api, retryLoad) {
        loading = true
        loadError = null
        try {
            val loaded = api.load()
            currentCoroutineContext().ensureActive()
            if (!closed && repository.session.value === capturedSession) {
                snapshot = loaded
                form = loaded.initial
            }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            currentCoroutineContext().ensureActive()
            if (!closed) loadError = error.message.orEmpty()
        } finally {
            if (!closed) loading = false
        }
    }
    LaunchedEffect(api) {
        repository.session.collect { session ->
            if (session !== capturedSession) {
                sessionChanged = true
                operationJob?.cancel()
                action = null
                actionError = null
                failedAction = null
            }
        }
    }

    Dialog(
        onDismissRequest = ::dismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnBackPress = true, dismissOnClickOutside = !busy),
    ) {
        BoxWithConstraints(Modifier.fillMaxSize().imePadding(), contentAlignment = Alignment.Center) {
            val fullscreen = maxWidth < 960.dp // Vuetify display.smAndDown
            val compactFields = maxWidth < 600.dp // VCol cols=12 sm=6
            Surface(
                modifier = if (fullscreen) Modifier.fillMaxSize().testTag("download-settings-dialog")
                    else Modifier.widthIn(max = 768.dp).fillMaxWidth(.94f).fillMaxHeight(.92f).testTag("download-settings-dialog"),
                shape = RoundedCornerShape(if (fullscreen) 0.dp else 20.dp),
                color = MaterialTheme.colorScheme.surface,
            ) {
                Column {
                    Row(Modifier.fillMaxWidth().padding(start = 20.dp, top = 14.dp, bottom = 14.dp, end = 8.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(Icons.Outlined.Tune, null, tint = MaterialTheme.colorScheme.primary)
                        Column(Modifier.weight(1f)) {
                            Text(moviePilotText("下载任务设置"), fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
                            Text(task.title.ifBlank { task.name }.ifBlank { moviePilotText("未知任务") }, style = MaterialTheme.typography.bodySmall,
                                maxLines = 2, overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        IconButton(onClick = ::dismiss, modifier = Modifier.testTag("download-settings-close")) {
                            Icon(Icons.Outlined.Close, moviePilotText("关闭设置"))
                        }
                    }
                    HorizontalDivider()
                    Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(if (compactFields) 16.dp else 24.dp),
                        verticalArrangement = Arrangement.spacedBy(20.dp)) {
                        when {
                            sessionChanged -> SettingsMessage(
                                moviePilotText("登录或服务器已切换。为防止修改其他实例，请关闭并重新打开设置。"),
                                error = true,
                            )
                            loading -> Row(Modifier.fillMaxWidth().testTag("download-settings-loading"), verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                                Text(moviePilotText("正在读取当前任务设置…"))
                            }
                            loadError != null -> {
                                SettingsMessage(loadError.orEmpty().ifEmpty { moviePilotText("无法读取真实任务设置，请重试") }, error = true)
                                OutlinedButton(onClick = { retryLoad++ }, modifier = Modifier.testTag("download-settings-retry-load")) { Text(moviePilotText("重试读取设置")) }
                            }
                            snapshot != null -> {
                                Text("${identity.downloader} · ${caps.type}", style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                                if (!caps.known) SettingsMessage(moviePilotText("当前下载器类型尚未支持安全编辑；所有字段均为只读。请更新应用或服务器后重试。"), error = false)
                                DownloadSettingsFields(
                                    form = form, capabilities = caps, editable = editable, compact = compactFields,
                                    errors = if (validationVisible) validation else emptyMap(), onChange = ::updateForm,
                                    manualMediaCategory = manualMediaCategory,
                                    onMediaCategoryChange = { manualMediaCategory = it; preview = null; actionError = null; failedAction = null },
                                    preview = preview, action = action,
                                    onPreview = { perform(SettingsAction.PREVIEW) }, onExecute = { perform(SettingsAction.EXECUTE) },
                                )
                                if (results.isNotEmpty()) Surface(shape = RoundedCornerShape(12.dp),
                                    color = MaterialTheme.colorScheme.secondaryContainer.copy(alpha = .45f),
                                    modifier = Modifier.fillMaxWidth().testTag("download-settings-results")) {
                                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        Text(moviePilotText("逐项执行结果"), fontWeight = FontWeight.SemiBold)
                                        results.forEach { item ->
                                            val operation = settingsOperationLabel(item.operation)
                                            val detail = item.message.ifBlank {
                                                moviePilotText(if (item.success) "已生效" else "未成功")
                                            }
                                            Text(moviePilotText("%@ %@：%@", if (item.success) "✓" else "!", operation, detail),
                                                style = MaterialTheme.typography.bodySmall,
                                                color = if (item.success) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.error)
                                        }
                                    }
                                }
                                actionError?.let {
                                    SettingsMessage(it.ifEmpty { moviePilotText("操作失败，请检查网络后重试") }, error = true)
                                }
                                failedAction?.let { failed ->
                                    OutlinedButton(onClick = { perform(failed) }, enabled = editable && (failed != SettingsAction.SAVE || patch?.hasChanges == true),
                                        modifier = Modifier.testTag("download-settings-retry-action")) {
                                        Text(moviePilotText(when (failed) {
                                            SettingsAction.SAVE -> "重试未成功的设置"
                                            SettingsAction.PREVIEW -> "重试分类预览"
                                            SettingsAction.EXECUTE -> "重试执行分类"
                                        }))
                                    }
                                }
                            }
                        }
                    }
                    HorizontalDivider()
                    Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        TextButton(onClick = ::dismiss, modifier = Modifier.testTag("download-settings-cancel")) { Text(moviePilotText("取消")) }
                        Spacer(Modifier.weight(1f))
                        Button(onClick = { perform(SettingsAction.SAVE) }, enabled = editable && (patch?.hasChanges == true || validation.isNotEmpty()),
                            shape = RoundedCornerShape(12.dp), modifier = Modifier.testTag("download-settings-save")) {
                            if (action == SettingsAction.SAVE) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                            else Text(moviePilotText("保存"))
                        }
                    }
                }
            }
        }
    }
}

/** 原位展示下载器支持的设置，并允许单独预览来源分类。 */
@Composable
private fun DownloadSettingsFields(
    form: DownloadTaskSettingsForm,
    capabilities: DownloadTaskSettingsCapabilities,
    editable: Boolean,
    compact: Boolean,
    errors: Map<DownloadTaskSettingsField, String>,
    onChange: (DownloadTaskSettingsForm) -> Unit,
    manualMediaCategory: String,
    onMediaCategoryChange: (String) -> Unit,
    preview: DownloadTaskSourceClassification?,
    action: SettingsAction?,
    onPreview: () -> Unit,
    onExecute: () -> Unit,
) {
    SettingsSection("速度与做种", Icons.Outlined.Speed) {
        SettingsPair(compact, first = { modifier ->
            SettingsNumber("下载限速", form.downloadLimit, "KB/s（0 表示不限速）", editable, errors[DownloadTaskSettingsField.DOWNLOAD_LIMIT], modifier) { onChange(form.copy(downloadLimit = it)) }
        }, second = { modifier ->
            SettingsNumber("上传限速", form.uploadLimit, "KB/s（0 表示不限速）", editable, errors[DownloadTaskSettingsField.UPLOAD_LIMIT], modifier) { onChange(form.copy(uploadLimit = it)) }
        })
        if (capabilities.seedingPolicy) SettingsPair(compact, first = { modifier ->
            SettingsNumber("分享率上限", form.ratioLimit, "可留空；特殊值由下载器解释", editable,
                errors[DownloadTaskSettingsField.RATIO_LIMIT], modifier) { onChange(form.copy(ratioLimit = it)) }
        }, second = { modifier ->
            SettingsNumber("做种时间上限", form.seedingTimeLimit, "整数分钟", editable,
                errors[DownloadTaskSettingsField.SEEDING_TIME_LIMIT], modifier) { onChange(form.copy(seedingTimeLimit = it)) }
        })
    }
    SettingsSection("保存位置与分类", Icons.Outlined.FolderOpen) {
        SettingsText("保存路径", form.savePath, editable, singleLine = true, supporting = "只在点击“保存”后提交") { onChange(form.copy(savePath = it)) }
        if (capabilities.category) SettingsText("qBittorrent 分类", form.category, editable, singleLine = true,
            supporting = "仅 qBittorrent 支持") { onChange(form.copy(category = it)) }
        SettingsText("手动媒体分类（可选）", manualMediaCategory, editable, singleLine = true,
            supporting = "用于来源分类预览；预览后还需再次点击执行才会移动目录") { onMediaCategoryChange(it) }
        Surface(shape = RoundedCornerShape(12.dp), color = MaterialTheme.colorScheme.primaryContainer.copy(alpha = .38f),
            modifier = Modifier.fillMaxWidth().testTag("download-settings-classification")) {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(moviePilotText("按来源分类"), fontWeight = FontWeight.SemiBold)
                Text(moviePilotText("按下载历史与当前目录规则计算目标位置；预览不会执行移动。"), style = MaterialTheme.typography.bodySmall)
                OutlinedButton(onClick = onPreview, enabled = editable && action == null, modifier = Modifier.testTag("download-settings-preview")) {
                    if (action == SettingsAction.PREVIEW) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                    else Text(moviePilotText("预览来源分类"))
                }
                preview?.let { item ->
                    Text(moviePilotText("分类：%@", item.category.ifBlank { moviePilotText("未识别") }), style = MaterialTheme.typography.bodySmall)
                    Text(moviePilotText("当前：%@", item.currentSavePath), style = MaterialTheme.typography.bodySmall)
                    Text(moviePilotText("目标：%@", item.targetSavePath), style = MaterialTheme.typography.bodySmall)
                    if (item.changed) Button(onClick = onExecute, enabled = editable && action == null,
                        modifier = Modifier.fillMaxWidth().testTag("download-settings-execute")) {
                        if (action == SettingsAction.EXECUTE) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                        else Text(moviePilotText("确认执行来源分类"))
                    } else Text(moviePilotText("目录无需调整"), color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
    SettingsSection("标签与 Tracker", Icons.Outlined.Label) {
        SettingsText("新增标签", form.tags, editable, singleLine = false, supporting = "逗号或换行分隔；只增量添加，不会覆盖现有标签") { onChange(form.copy(tags = it)) }
        if (capabilities.trackers) SettingsText("新增 Tracker", form.trackers, editable, singleLine = false,
            supporting = "每行一个，仅支持 HTTP、HTTPS 或 UDP；只增量添加",
            error = errors[DownloadTaskSettingsField.TRACKERS]) { onChange(form.copy(trackers = it)) }
    }
}

/** 保留稳定的测试标识，并从当前语言读取可见组标题。 */
@Composable
private fun SettingsSection(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth().testTag("download-settings-section-$title")) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(icon, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
            Text(moviePilotText(title), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
        }
        content()
    }
}

/** 按可用宽度布置成对的数值输入。 */
@Composable
private fun SettingsPair(compact: Boolean, first: @Composable (Modifier) -> Unit, second: @Composable (Modifier) -> Unit) {
    if (compact) Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        first(Modifier.fillMaxWidth())
        second(Modifier.fillMaxWidth())
    } else Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
        first(Modifier.weight(1f))
        second(Modifier.weight(1f))
    }
}

/** 数值输入使用单行键盘和当前语言的校验提示。 */
@Composable
private fun SettingsNumber(label: String, value: String, supporting: String, enabled: Boolean, error: String?, modifier: Modifier = Modifier, onValue: (String) -> Unit) {
    OutlinedTextField(value = value, onValueChange = onValue, enabled = enabled, label = { Text(moviePilotText(label)) },
        supportingText = { Text(moviePilotText(error ?: supporting)) }, isError = error != null, singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), modifier = modifier.testTag("download-settings-$label"))
}

/** 文字输入根据字段长度选择行数，显示已翻译的说明。 */
@Composable
private fun SettingsText(label: String, value: String, enabled: Boolean, singleLine: Boolean, supporting: String, error: String? = null, onValue: (String) -> Unit) {
    OutlinedTextField(value = value, onValueChange = onValue, enabled = enabled, label = { Text(moviePilotText(label)) },
        supportingText = { Text(moviePilotText(error ?: supporting)) }, isError = error != null, singleLine = singleLine, minLines = if (singleLine) 1 else 3,
        modifier = Modifier.fillMaxWidth().testTag("download-settings-$label"))
}

/** 在原生设置表单中展示错误和提示。 */
@Composable
private fun SettingsMessage(message: String, error: Boolean) {
    Surface(shape = RoundedCornerShape(12.dp), color = (if (error) MaterialTheme.colorScheme.errorContainer else MaterialTheme.colorScheme.secondaryContainer).copy(alpha = .7f),
        modifier = Modifier.fillMaxWidth().testTag(if (error) "download-settings-error" else "download-settings-info")) {
        Text(message, modifier = Modifier.padding(14.dp), color = if (error) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSecondaryContainer)
    }
}

/** 只翻译已知操作的名称，服务端操作标识继续原样显示。 */
@Composable
private fun settingsOperationLabel(operation: String): String = when (operation) {
    "tags" -> moviePilotText("标签")
    "trackers" -> "Tracker"
    "save_path" -> moviePilotText("保存路径")
    "category" -> moviePilotText("分类")
    "limits" -> moviePilotText("速度与做种")
    else -> operation
}
