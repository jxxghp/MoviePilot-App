package com.moviepilot.feature.settings

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.contrastingForeground
import com.moviepilot.rustbridge.*
import kotlinx.coroutines.launch

/** 关于页的来源事务工作域；读写固定到打开时的会话，非管理员不触发受保护查询。 */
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
    var loading by remember { mutableStateOf(canManage) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var outcome by remember { mutableStateOf<PluginSourceInstallOutcomeDto?>(null) }
    var selectedKey by remember { mutableStateOf<String?>(null) }
    var choicesOpen by remember { mutableStateOf(false) }
    var confirmation by remember { mutableStateOf<PluginSourceConfirmation?>(null) }
    val latestOnChanged by rememberUpdatedState(onChanged)
    val latestOnBusyChanged by rememberUpdatedState(onBusyChanged)

    DisposableEffect(Unit) {
        onDispose { latestOnBusyChanged(false) }
    }

    suspend fun load(force: Boolean, clearOutcome: Boolean) {
        if (!canManage || repository.session.value !== openedSession) {
            loading = false
            return
        }
        loading = true
        error = null
        if (clearOutcome) outcome = null
        options = null
        selectedKey = null
        confirmation = null
        try {
            repository.fetchPluginSourceOptions(sourceId, force).onSuccess {
                if (repository.session.value === openedSession) options = it
            }.onFailure {
                if (repository.session.value === openedSession) error = it.message ?: "来源信息暂时无法读取，请稍后重试"
            }
        } finally {
            if (repository.session.value === openedSession) loading = false
        }
    }

    LaunchedEffect(sourceId, refreshKey, canManage) {
        if (!canManage) {
            loading = false
            options = null
            error = null
            return@LaunchedEffect
        }
        if (!busy) load(force = refreshKey > 0, clearOutcome = true)
    }

    if (session !== openedSession) return

    PluginSourceBindingContent(
        options = options,
        loading = loading,
        busy = busy,
        error = error,
        canManage = canManage,
        choicesOpen = choicesOpen,
        selectedKey = selectedKey,
        onChoicesOpen = { choicesOpen = it; selectedKey = null },
        onSelected = { selectedKey = it },
        onRefresh = { scope.launch { load(force = true, clearOutcome = true) } },
        onConfirm = { confirmation = pluginSourceConfirmation(options, selectedKey) },
        footer = {
            if (sourceId != plugin.id) {
                SourceStatusCallout(
                    icon = Icons.Rounded.Info,
                    tint = colors.warning,
                    message = "此绑定属于源插件 $sourceId，更改将影响同源插件的所有实例。",
                )
            }
            outcome?.let { result ->
                SourceStatusCallout(
                    icon = if (result.restartRequired) Icons.Rounded.Warning else Icons.Rounded.CheckCircle,
                    tint = if (result.restartRequired) colors.warning else colors.success,
                    title = if (result.restartRequired) "已完成，需重启生效" else "仓库操作已完成",
                    message = result.message?.takeIf { it.isNotBlank() }
                        ?: if (result.restartRequired) "请重启 MoviePilot 后完成依赖更新。" else "插件来源与当前版本已更新。",
                )
            }
        },
    )

    confirmation?.let { pending ->
        val confirmTint = if (pending.isThirdParty) colors.warning else colors.accent
        AlertDialog(
            onDismissRequest = { if (!busy) confirmation = null },
            icon = {
                Icon(
                    imageVector = when {
                        pending.isThirdParty -> Icons.Rounded.Warning
                        pending.isChange -> Icons.Rounded.SwapHoriz
                        else -> Icons.Rounded.VerifiedUser
                    },
                    contentDescription = null,
                    tint = confirmTint,
                )
            },
            title = { Text(pending.title, fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(pending.description(plugin.name), fontSize = 14.sp, lineHeight = 20.sp)
                    pending.riskNotice?.let { risk ->
                        SourceStatusCallout(
                            icon = Icons.Rounded.Warning,
                            tint = colors.warning,
                            message = risk,
                        )
                    }
                }
            },
            dismissButton = {
                TextButton(enabled = !busy, onClick = { confirmation = null }) { Text("取消") }
            },
            confirmButton = {
                Button(
                    enabled = canManage && !busy,
                    shape = CircleShape,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = confirmTint,
                        contentColor = confirmTint.contrastingForeground(),
                    ),
                    onClick = {
                        if (busy || !canManage || repository.session.value !== openedSession) return@Button
                        busy = true
                        latestOnBusyChanged(true)
                        error = null
                        outcome = null
                        scope.launch {
                            try {
                                if (repository.session.value !== openedSession) return@launch
                                val revision = pending.expectedRevision
                                val result = if (revision == null) {
                                    repository.bindPluginSource(sourceId, pending.target.repoUrl.orEmpty())
                                } else {
                                    repository.changePluginSource(sourceId, pending.target.repoUrl.orEmpty(), revision)
                                }
                                if (repository.session.value !== openedSession) return@launch
                                confirmation = null
                                choicesOpen = false
                                options = null
                                selectedKey = null
                                result.onSuccess {
                                    outcome = it
                                    latestOnChanged()
                                    load(force = true, clearOutcome = false)
                                }.onFailure {
                                    error = "${it.message ?: "仓库操作未能确认"}。请重新读取来源信息确认结果，不要重复提交。"
                                }
                            } finally {
                                busy = false
                                latestOnBusyChanged(false)
                            }
                        }
                    },
                ) {
                    if (busy) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(16.dp),
                            strokeWidth = 2.dp,
                            color = confirmTint.contrastingForeground(),
                        )
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(if (busy) "正在安装…" else pending.actionLabel, fontWeight = FontWeight.SemiBold)
                }
            },
        )
    }
}

/** 来源面板的原生展示与选择；遵循 Material 3 Expressive 层级与语义规范。 */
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
    val identity = options?.identity
    val unsupportedType = identity?.hasUnsupportedTrustedType == true
    val bound = identity?.hasTrustedOnlineSource == true && !unsupportedType
    val candidates = options?.actionCandidates.orEmpty()
    val localCandidate = options?.localCandidate
    val enabled = canManage && !loading && !busy && !unsupportedType

    val headerBadge: Pair<String, Color>? = when {
        !canManage -> null
        unsupportedType -> "需更新客户端" to colors.warning
        options != null && bound -> "已绑定" to colors.success
        options != null -> "未绑定" to colors.warning
        error != null -> "读取失败" to colors.danger
        else -> null
    }

    CinematicPanel(padding = 16.dp, showsShadow = false) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(
                    imageVector = if (bound) Icons.Rounded.VerifiedUser else Icons.Rounded.Shield,
                    contentDescription = null,
                    tint = when {
                        unsupportedType -> colors.warning
                        bound -> colors.success
                        else -> colors.accent
                    },
                    modifier = Modifier.size(18.dp),
                )
                Text(
                    text = "来源绑定",
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                )
                headerBadge?.let { (label, tint) ->
                    NativeAdaptiveBadge(text = label, tint = tint)
                }
                Spacer(Modifier.weight(1f))
                if (canManage) {
                    if (loading || busy) {
                        Box(
                            modifier = Modifier.size(40.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(18.dp),
                                strokeWidth = 2.dp,
                                color = colors.accent,
                            )
                        }
                    } else {
                        IconButton(
                            onClick = onRefresh,
                            modifier = Modifier.size(40.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.Refresh,
                                contentDescription = "重新读取来源",
                                tint = colors.textSecondary,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }
                }
            }

            if (!canManage) {
                SourceStatusCallout(
                    icon = Icons.Rounded.Lock,
                    tint = colors.textSecondary,
                    message = "仅管理员可查看和修改插件仓库绑定。",
                )
            } else {
                if (loading && options == null) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.chipFill.copy(alpha = 0.55f))
                            .padding(horizontal = 12.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(16.dp),
                            strokeWidth = 2.dp,
                            color = colors.accent,
                        )
                        Text("正在读取插件来源信息…", fontSize = 13.sp, color = colors.textSecondary)
                    }
                }

                if (error != null) {
                    SourceStatusCallout(
                        icon = Icons.Rounded.ErrorOutline,
                        tint = colors.danger,
                        message = error,
                        actionLabel = if (!loading && !busy) "重试" else null,
                        onAction = onRefresh,
                    )
                }

                if (options != null) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.chipFill.copy(alpha = if (colors.isDark) 0.50f else 0.65f))
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        SourceMetadataRow(label = "绑定仓库") {
                            if (bound && identity != null) {
                                NativeAdaptiveBadge(
                                    text = pluginSourceTypeLabel(identity.trustedSourceType),
                                    tint = if (identity.trustedSourceType == "official") colors.success else colors.warning,
                                )
                                Text(
                                    text = pluginSourceKeyLabel(identity.trustedSourceKey),
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.textPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            } else if (unsupportedType && identity != null) {
                                Text(
                                    text = identity.trustedSourceType,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.warning,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            } else {
                                Text(
                                    text = "未绑定",
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = colors.textSecondary,
                                )
                            }
                        }

                        if (shouldShowPluginPayloadSource(identity) && identity != null) {
                            HorizontalDivider(color = colors.divider)
                            SourceMetadataRow(label = "运行来源") {
                                if (identity.payloadSourceType == "local") {
                                    NativeAdaptiveBadge(text = "本地", tint = colors.success)
                                } else {
                                    Text(
                                        text = pluginSourceKeyLabel(identity.payloadSourceKey),
                                        fontSize = 13.sp,
                                        color = colors.textPrimary,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }

                        if (localCandidate != null) {
                            HorizontalDivider(color = colors.divider)
                            SourceMetadataRow(label = "本地路径") {
                                Icon(
                                    imageVector = Icons.Rounded.FolderOpen,
                                    contentDescription = null,
                                    tint = colors.textSecondary,
                                    modifier = Modifier.size(14.dp),
                                )
                                Text(
                                    text = localCandidate.localDisplayPath ?: "已配置本地来源",
                                    fontSize = 12.5.sp,
                                    fontFamily = FontFamily.Monospace,
                                    color = colors.textSecondary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }

                    Text(
                        text = when {
                            unsupportedType -> "检测到新的来源类型，请升级客户端后再修改绑定。"
                            bound -> "插件只会从已绑定仓库接收更新。"
                            else -> "当前插件尚未绑定在线仓库，请从下方选择后确认绑定。"
                        },
                        fontSize = 12.5.sp,
                        lineHeight = 18.sp,
                        color = colors.textSecondary,
                    )

                    if (localCandidate != null) {
                        Text(
                            text = "本地载荷与在线仓库绑定分别管理，本地来源不可作为在线绑定目标。",
                            fontSize = 12.sp,
                            color = colors.textMuted,
                        )
                    }

                    if (unsupportedType) {
                        SourceStatusCallout(
                            icon = Icons.Rounded.Warning,
                            tint = colors.warning,
                            message = "当前来源类型（${identity?.trustedSourceType}）暂不受此版本支持，已禁用修改以避免误操作。",
                        )
                    }

                    if (options.selectionReason.isNotBlank()) {
                        if (options.selectionStatus in setOf("unavailable", "incomplete", "conflict")) {
                            SourceStatusCallout(
                                icon = Icons.Rounded.Warning,
                                tint = colors.warning,
                                message = options.selectionReason,
                            )
                        } else {
                            Text(
                                text = options.selectionReason,
                                fontSize = 12.sp,
                                color = colors.textMuted,
                            )
                        }
                    }

                    if (!unsupportedType) {
                        if (bound && identity?.hasValidRevision != true) {
                            SourceStatusCallout(
                                icon = Icons.Rounded.Warning,
                                tint = colors.warning,
                                message = "来源版本缺失或无效，请重新读取后再更换仓库。",
                                actionLabel = if (!loading && !busy) "重新读取" else null,
                                onAction = onRefresh,
                            )
                        } else if (candidates.isEmpty()) {
                            Text(
                                text = if (bound) "暂无其他可用在线仓库" else "当前没有可用于绑定的在线仓库",
                                fontSize = 12.5.sp,
                                color = colors.textMuted,
                            )
                        } else if (!choicesOpen) {
                            FilledTonalButton(
                                enabled = enabled,
                                onClick = { onChoicesOpen(true) },
                                shape = CircleShape,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 44.dp),
                                colors = ButtonDefaults.filledTonalButtonColors(
                                    containerColor = colors.accent.copy(alpha = if (colors.isDark) 0.18f else 0.12f),
                                    contentColor = colors.accent,
                                ),
                            ) {
                                Icon(
                                    imageVector = if (bound) Icons.Rounded.SwapHoriz else Icons.Rounded.VerifiedUser,
                                    contentDescription = null,
                                    modifier = Modifier.size(18.dp),
                                )
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    text = if (bound) "更换仓库" else "绑定仓库",
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                        } else {
                            Column(
                                modifier = Modifier.selectableGroup(),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    text = "选择目标在线仓库",
                                    fontSize = 12.5.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.textSecondary,
                                )
                                candidates.forEach { candidate ->
                                    val selected = selectedKey == candidate.sourceKey
                                    val shape = RoundedCornerShape(14.dp)
                                    val isOfficial = candidate.sourceType == "official"
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .heightIn(min = 56.dp)
                                            .clip(shape)
                                            .background(
                                                if (selected) colors.accent.copy(alpha = if (colors.isDark) 0.18f else 0.10f)
                                                else colors.chipFill.copy(alpha = if (colors.isDark) 0.42f else 0.55f)
                                            )
                                            .border(
                                                width = if (selected) 1.dp else 0.5.dp,
                                                color = if (selected) colors.accent.copy(alpha = 0.55f) else colors.divider,
                                                shape = shape,
                                            )
                                            .selectable(
                                                selected = selected,
                                                enabled = enabled,
                                                role = Role.RadioButton,
                                                onClick = { onSelected(candidate.sourceKey) },
                                            )
                                            .padding(horizontal = 12.dp, vertical = 10.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        RadioButton(
                                            selected = selected,
                                            onClick = null,
                                            enabled = enabled,
                                            colors = RadioButtonDefaults.colors(
                                                selectedColor = colors.accent,
                                                unselectedColor = colors.textMuted,
                                            ),
                                        )
                                        Column(
                                            modifier = Modifier.weight(1f),
                                            verticalArrangement = Arrangement.spacedBy(3.dp),
                                        ) {
                                            Row(
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                Text(
                                                    text = pluginSourceKeyLabel(candidate.sourceKey),
                                                    fontSize = 13.5.sp,
                                                    fontWeight = FontWeight.SemiBold,
                                                    color = colors.textPrimary,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    modifier = Modifier.weight(1f, fill = false),
                                                )
                                                NativeAdaptiveBadge(
                                                    text = if (isOfficial) "官方" else "第三方",
                                                    tint = if (isOfficial) colors.success else colors.warning,
                                                )
                                            }
                                            Text(
                                                text = "v${candidate.pluginVersion ?: "-"} · ${candidate.packageGeneration.uppercase()}",
                                                fontSize = 12.sp,
                                                fontFamily = FontFamily.Monospace,
                                                color = colors.textMuted,
                                            )
                                        }
                                    }
                                }
                            }
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                OutlinedButton(
                                    enabled = !busy,
                                    onClick = { onChoicesOpen(false) },
                                    shape = CircleShape,
                                    border = BorderStroke(1.dp, colors.divider),
                                    modifier = Modifier
                                        .weight(1f)
                                        .heightIn(min = 44.dp),
                                ) {
                                    Text("取消", color = colors.textPrimary)
                                }
                                Button(
                                    enabled = enabled && pluginSourceConfirmation(options, selectedKey) != null,
                                    onClick = onConfirm,
                                    shape = CircleShape,
                                    modifier = Modifier
                                        .weight(1f)
                                        .heightIn(min = 44.dp),
                                ) {
                                    Text(
                                        text = if (bound) "更换仓库" else "绑定仓库",
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            footer()
        }
    }
}

/** 键值信息行，保持标签与内容基线清晰、长仓库名安全省略。 */
@Composable
private fun SourceMetadataRow(
    label: String,
    content: @Composable RowScope.() -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = label,
            fontSize = 12.5.sp,
            color = colors.textSecondary,
        )
        Spacer(Modifier.weight(1f))
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            content = content,
        )
    }
}

/** 统一的语义提示条（错误/警告/说明/成功），提供图标与可选恢复动作。 */
@Composable
private fun SourceStatusCallout(
    icon: ImageVector,
    tint: Color,
    message: String,
    title: String? = null,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(tint.copy(alpha = if (colors.isDark) 0.14f else 0.10f))
            .border(0.5.dp, tint.copy(alpha = 0.30f), shape)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = tint,
            modifier = Modifier
                .padding(top = 1.dp)
                .size(16.dp),
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            if (!title.isNullOrBlank()) {
                Text(
                    text = title,
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = tint,
                )
            }
            Text(
                text = message,
                fontSize = 12.5.sp,
                lineHeight = 18.sp,
                color = if (title.isNullOrBlank()) colors.textPrimary else colors.textSecondary,
            )
        }
        if (!actionLabel.isNullOrBlank() && onAction != null) {
            TextButton(
                onClick = onAction,
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp),
                modifier = Modifier.heightIn(min = 32.dp),
            ) {
                Text(actionLabel, color = tint, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}
