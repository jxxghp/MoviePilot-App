package com.moviepilot.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SystemUpdateStatusDto
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Locale

/**
 * 服务器更新页：只读取服务端后台检查状态，展示主程序（后端 + 前端）更新。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ServerUpdateScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    val lifecycleOwner = LocalLifecycleOwner.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current

    var status by remember { mutableStateOf<SystemUpdateStatusDto?>(null) }
    var isLoading by remember { mutableStateOf(true) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var busyAction by remember { mutableStateOf<String?>(null) }
    var pendingTarget by remember { mutableStateOf<String?>(null) }
    var notesExpanded by remember { mutableStateOf(false) }

    suspend fun reload(showLoading: Boolean) {
        if (showLoading) isLoading = true
        repository.fetchSystemUpdateStatus()
            .onSuccess {
                status = it
                loadError = null
            }
            .onFailure {
                if (status == null) loadError = it.message ?: "读取服务器更新状态失败"
            }
        isLoading = false
    }

    fun runAction(label: String, block: suspend () -> Result<SystemUpdateStatusDto>) {
        if (busyAction != null) return
        busyAction = label
        scope.launch {
            block()
                .onSuccess {
                    status = it
                    loadError = null
                }
                .onFailure { snackbar?.showSnackbar(it.message ?: "${label}失败") }
            busyAction = null
        }
    }

    LaunchedEffect(Unit) {
        reload(true)
    }

    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                scope.launch { reload(false) }
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    val plan = status?.let { resolveServerUpdatePlan(it, false) }
    val downloading = plan?.state == "downloading"
    LaunchedEffect(downloading) {
        if (!downloading) return@LaunchedEffect
        while (true) {
            delay(2_000)
            val next = repository.fetchSystemUpdateStatus().getOrNull() ?: continue
            status = next
            if (resolveServerUpdatePlan(next, false).state != "downloading") break
        }
    }

    val applicationUpdate = status?.applicationUpdate

    ExpressiveTintedScaffold(
        title = "服务器更新",
        subtitle = "状态由服务端检查",
        onBack = onBack,
    ) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = margin,
                end = margin,
                top = 16.dp,
                bottom = bottomOverlayInset + 28.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item {
                UnifiedServerUpdateCard(
                    status = status,
                    plan = plan,
                    resourceSearchEnabled = false,
                    isLoading = isLoading,
                    loadError = loadError,
                    busyAction = busyAction,
                    notesExpanded = notesExpanded,
                    onToggleNotes = { notesExpanded = !notesExpanded },
                    onCheck = {
                        if (status == null && loadError != null) {
                            scope.launch { reload(true) }
                        } else {
                            runAction("检测更新") { repository.checkSystemUpdate() }
                        }
                    },
                    onDownload = { target, label ->
                        runAction(label) { repository.downloadSystemUpdate(target) }
                    },
                    onInstall = { target -> pendingTarget = target },
                )
            }
            if (downloading) {
                item {
                    status?.let { snapshot ->
                        CinematicPanel(padding = 16.dp) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Text("总进度", color = colors.textSecondary, fontSize = 12.sp)
                                    Text("${snapshot.progress}%", color = colors.accent, fontSize = 12.sp)
                                }
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .height(7.dp)
                                        .clip(CircleShape)
                                        .background(colors.chipFill),
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .fillMaxWidth((snapshot.progress.coerceIn(0, 100)) / 100f)
                                            .height(7.dp)
                                            .clip(CircleShape)
                                            .background(colors.accent),
                                    )
                                }
                                Text(
                                    "${formatBytes(snapshot.downloadedBytes)} / ${formatBytes(snapshot.totalBytes)}",
                                    color = colors.textMuted,
                                    fontSize = 12.sp,
                                )
                                Button(
                                    onClick = {},
                                    modifier = Modifier.fillMaxWidth(),
                                    enabled = false,
                                ) {
                                    Text("下载中 ${snapshot.progress}%")
                                }
                            }
                        }
                    }
                }
            }
            item {
                Text(
                    "状态来自服务端检查结果；下载与安装均由服务端执行，安装会重启服务并短暂断连。",
                    color = colors.textMuted,
                    fontSize = 12.sp,
                    modifier = Modifier.padding(horizontal = 6.dp),
                )
            }
        }
    }

    pendingTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { pendingTarget = null },
            title = { Text("确认安装更新？") },
            text = {
                Text("将重启服务并安装主程序更新，重启期间会短暂断连。")
            },
            dismissButton = {
                TextButton(onClick = { pendingTarget = null }) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val installTarget = target
                        pendingTarget = null
                        if (busyAction != null) return@TextButton
                        busyAction = "安装更新"
                        scope.launch {
                            repository.installSystemUpdate(installTarget)
                                .onSuccess { snackbar?.showSnackbar(it) }
                                .onFailure { snackbar?.showSnackbar(it.message ?: "安装失败") }
                            busyAction = null
                        }
                    },
                ) {
                    Text("重启并安装", color = colors.accent)
                }
            },
        )
    }
}

/** 唯一聚合更新卡片：服务器版本、各组件版本明细、更新日志、总进度与统一检测/更新按钮。 */
@Composable
private fun UnifiedServerUpdateCard(
    status: SystemUpdateStatusDto?,
    plan: ServerUpdatePlan?,
    resourceSearchEnabled: Boolean,
    isLoading: Boolean,
    loadError: String?,
    busyAction: String?,
    notesExpanded: Boolean,
    onToggleNotes: () -> Unit,
    onCheck: () -> Unit,
    onDownload: (target: String, label: String) -> Unit,
    onInstall: (target: String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val effectiveState = plan?.state ?: if (loadError != null) "failed" else "idle"

    CinematicPanel(padding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        Modifier
                            .size(8.dp)
                            .clip(CircleShape)
                            .background(stateTintColor(effectiveState)),
                    )
                    Text("MoviePilot 服务器", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                }
                if (!isLoading || status != null) {
                    UpdateStateBadge(effectiveState)
                }
            }

            if (isLoading && status == null) {
                Text("正在读取服务端更新状态…", color = colors.textSecondary, fontSize = 13.sp)
            } else if (status == null && loadError != null) {
                Text(loadError, color = colors.danger, fontSize = 13.sp)
                OutlinedButton(
                    onClick = onCheck,
                    modifier = Modifier.fillMaxWidth(),
                    enabled = busyAction == null,
                ) {
                    Text("检测更新")
                }
            } else if (status != null && plan != null) {
                val app = status.applicationUpdate
                val resources = if (resourceSearchEnabled) status.resourcesUpdate else null

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        formatServerVersionLabel(plan.currentVersion),
                        color = colors.textPrimary,
                        fontSize = 22.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            "上次检查：${formatServerTime(status.checkedAt)}",
                            color = colors.textMuted,
                            fontSize = 12.sp,
                        )
                        Text(
                            if (status.autoUpdate) "自动检查已开启" else "自动检查未开启",
                            color = if (status.autoUpdate) colors.accent else colors.textMuted,
                            fontSize = 12.sp,
                        )
                    }
                }

                HorizontalDivider(color = colors.divider)

                Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    val appCurrent = app?.currentVersion?.takeIf { it.isNotBlank() } ?: status.currentVersion
                    VersionRow(
                        label = "主程序后端",
                        value = versionArrow(appCurrent, app?.version),
                        highlighted = hasVersionUpgrade(appCurrent, app?.version),
                    )
                    VersionRow(
                        label = "配套前端",
                        value = app?.frontendVersion?.takeIf { it.isNotBlank() } ?: "随主程序",
                        highlighted = !app?.frontendVersion.isNullOrBlank(),
                    )
                    if (resourceSearchEnabled) {
                        VersionRow(
                            label = "认证资源",
                            value = versionArrow(resources?.currentAuthVersion, resources?.authVersion),
                            highlighted = hasVersionUpgrade(resources?.currentAuthVersion, resources?.authVersion),
                        )
                        VersionRow(
                            label = "索引资源",
                            value = versionArrow(resources?.currentIndexerVersion, resources?.indexerVersion),
                            highlighted = hasVersionUpgrade(resources?.currentIndexerVersion, resources?.indexerVersion),
                        )
                    }
                }

                val releaseNotes = plan.releaseNotes.orEmpty()
                if (releaseNotes.isNotBlank()) {
                    HorizontalDivider(color = colors.divider)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(onClick = onToggleNotes)
                            .padding(vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            "更新内容",
                            color = colors.textSecondary,
                            fontSize = 12.sp,
                            modifier = Modifier.weight(1f),
                        )
                        Icon(
                            if (notesExpanded) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown,
                            contentDescription = if (notesExpanded) "收起更新内容" else "展开更新内容",
                            tint = colors.textMuted,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                    if (notesExpanded) {
                        Text(
                            releaseNotes,
                            color = colors.textSecondary,
                            fontSize = 12.sp,
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 200.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.chipFill)
                                .verticalScroll(rememberScrollState())
                                .padding(10.dp),
                        )
                    }
                }

                if (plan.state == "downloading") {
                    val fraction = (plan.progress.coerceIn(0, 100)) / 100f
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(7.dp)
                                .clip(CircleShape)
                                .background(colors.chipFill),
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth(fraction)
                                    .height(7.dp)
                                    .clip(CircleShape)
                                    .background(colors.accent),
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                "${formatBytes(plan.downloadedBytes)} / ${formatBytes(plan.totalBytes)}",
                                color = colors.textMuted,
                                fontSize = 12.sp,
                            )
                            Text("${plan.progress}%", color = colors.accent, fontSize = 12.sp)
                        }
                    }
                }

                if (!plan.error.isNullOrBlank()) {
                    Text(plan.error, color = colors.danger, fontSize = 12.sp)
                }

                UnifiedActionSection(
                    plan = plan,
                    busyAction = busyAction,
                    onCheck = onCheck,
                    onDownload = onDownload,
                    onInstall = onInstall,
                )
            }
        }
    }
}

/** 卡片底部统一操作区：无更新时仅展示检测按钮；有更新时一键同时更新并保留轻量重新检测。 */
@Composable
private fun UnifiedActionSection(
    plan: ServerUpdatePlan,
    busyAction: String?,
    onCheck: () -> Unit,
    onDownload: (target: String, label: String) -> Unit,
    onInstall: (target: String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        when {
            plan.state == "available" && plan.downloadTarget != null -> {
                val baseLabel = if (plan.updatesBoth) "同时下载更新" else "下载更新"
                val label = "$baseLabel${formatSizeSuffix(plan.downloadSizeBytes)}"
                Button(
                    onClick = { onDownload(plan.downloadTarget, label) },
                    modifier = Modifier.fillMaxWidth(),
                    enabled = busyAction == null,
                ) {
                    Text(label)
                }
                TextButton(onClick = onCheck, enabled = busyAction == null) {
                    Text(if (busyAction == "检测更新") "正在检测…" else "重新检测", color = colors.textSecondary, fontSize = 13.sp)
                }
            }
            plan.state == "downloading" -> {
                Button(
                    onClick = {},
                    modifier = Modifier.fillMaxWidth(),
                    enabled = false,
                ) {
                    Text("下载中 ${plan.progress}%")
                }
            }
            plan.state == "ready" && plan.installTarget != null -> {
                Button(
                    onClick = { onInstall(plan.installTarget) },
                    modifier = Modifier.fillMaxWidth(),
                    enabled = busyAction == null,
                ) {
                    Text("立即重启安装")
                }
                Text(
                    "重启期间服务会短暂中断，完成后自动恢复新版本。",
                    color = colors.warning,
                    fontSize = 12.sp,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 2.dp),
                )
                TextButton(onClick = onCheck, enabled = busyAction == null) {
                    Text(if (busyAction == "检测更新") "正在检测…" else "重新检测", color = colors.textSecondary, fontSize = 13.sp)
                }
            }
            plan.state == "installing" -> {
                Button(
                    onClick = {},
                    modifier = Modifier.fillMaxWidth(),
                    enabled = false,
                ) {
                    Text("正在安装…")
                }
            }
            plan.state == "failed" && plan.downloadTarget != null -> {
                Button(
                    onClick = { onDownload(plan.downloadTarget, "重试下载") },
                    modifier = Modifier.fillMaxWidth(),
                    enabled = busyAction == null,
                ) {
                    Text("重试下载")
                }
                TextButton(onClick = onCheck, enabled = busyAction == null) {
                    Text(if (busyAction == "检测更新") "正在检测…" else "重新检测", color = colors.textSecondary, fontSize = 13.sp)
                }
            }
            else -> {
                OutlinedButton(
                    onClick = onCheck,
                    modifier = Modifier.fillMaxWidth(),
                    enabled = busyAction == null,
                ) {
                    Text(if (busyAction == "检测更新") "正在检测…" else "检测更新")
                }
            }
        }
    }
}

/** 根据服务端聚合状态返回统一强调色。 */
@Composable
private fun stateTintColor(state: String): Color {
    val colors = LocalMoviePilotColors.current
    return when (state) {
        "available", "ready" -> colors.warning
        "downloading", "installing" -> colors.accent
        "failed" -> colors.danger
        else -> colors.success
    }
}

/** 状态标签：颜色只表达服务端状态，不自行推断版本。 */
@Composable
private fun UpdateStateBadge(state: String) {
    val label = when (state) {
        "available" -> "有可用更新"
        "downloading" -> "正在下载"
        "ready" -> "待安装"
        "installing" -> "正在安装"
        "failed" -> "更新失败"
        else -> "已是最新"
    }
    NativeAdaptiveBadge(label, tint = stateTintColor(state))
}

/** 版本行：左侧组件名称，右侧当前版本与目标版本；有新版本时使用主题强调色突出展示。 */
@Composable
private fun VersionRow(label: String, value: String, highlighted: Boolean = false) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(label, color = colors.textMuted, fontSize = 12.sp)
        Text(
            value,
            color = if (highlighted) colors.accent else colors.textSecondary,
            fontSize = 12.sp,
            fontWeight = if (highlighted) FontWeight.Medium else FontWeight.Normal,
        )
    }
}

/** 判断目标版本相对当前版本是否存在更新。 */
private fun hasVersionUpgrade(current: String?, target: String?): Boolean {
    val targetText = target?.trim().orEmpty()
    if (targetText.isEmpty()) return false
    val currentText = current?.trim().orEmpty()
    return targetText != currentText
}

/** 组合当前版本与目标版本，缺失时显示 --。 */
private fun versionArrow(current: String?, target: String?): String {
    val currentText = current?.takeIf { it.isNotBlank() } ?: "--"
    val targetText = target?.takeIf { it.isNotBlank() }
    return if (targetText != null && targetText != currentText) "$currentText → $targetText" else currentText
}

/** 服务端 ISO 时间转成便于阅读的本地短格式。 */
private fun formatServerTime(raw: String?): String {
    if (raw.isNullOrBlank()) return "--"
    return raw.replace('T', ' ').take(16)
}

/** 规范化服务端版本号前缀：已带 `v`/`V` 时不重复拼接，空值返回 `--`。 */
internal fun formatServerVersionLabel(raw: String?): String {
    val trimmed = raw?.trim().orEmpty()
    if (trimmed.isEmpty()) return "--"
    if (trimmed.startsWith("v")) return trimmed
    if (trimmed.startsWith("V")) return "v${trimmed.drop(1)}"
    return "v$trimmed"
}

/** 下载大小后缀，仅在有总量时展示。 */
private fun formatSizeSuffix(bytes: Long?): String {
    if (bytes == null || bytes <= 0L) return ""
    return " · ${formatBytes(bytes)}"
}

/** 字节格式化，保持与下载进度一致的单位。 */
private fun formatBytes(bytes: Long): String {
    if (bytes <= 0L) return "0 B"
    val kb = bytes / 1024.0
    val mb = kb / 1024.0
    val gb = mb / 1024.0
    return when {
        gb >= 1.0 -> String.format(Locale.US, "%.1f GB", gb)
        mb >= 1.0 -> String.format(Locale.US, "%.1f MB", mb)
        kb >= 1.0 -> String.format(Locale.US, "%.0f KB", kb)
        else -> "$bytes B"
    }
}
