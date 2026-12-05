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
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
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
import com.moviepilot.rustbridge.SystemUpdateItemDto
import com.moviepilot.rustbridge.SystemUpdateStatusDto
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Locale

/**
 * 服务器更新页：只读取服务端后台检查状态，并按主程序（后端 + 前端）与站点资源两张卡展示。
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
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()

    var status by remember { mutableStateOf<SystemUpdateStatusDto?>(null) }
    var isLoading by remember { mutableStateOf(true) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var busyAction by remember { mutableStateOf<String?>(null) }
    var pendingTarget by remember { mutableStateOf<String?>(null) }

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
                .onSuccess { status = it }
                .onFailure { snackbar?.showSnackbar(it.message ?: "${label}失败") }
            busyAction = null
        }
    }

    fun triggerDownload(target: String, label: String) {
        runAction(label) { repository.downloadSystemUpdate(target) }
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

    val downloading = status?.let { snapshot ->
        snapshot.state == "downloading" || snapshot.updates.any { it.state == "downloading" }
    } == true
    LaunchedEffect(downloading) {
        if (!downloading) return@LaunchedEffect
        while (true) {
            delay(2_000)
            val next = repository.fetchSystemUpdateStatus().getOrNull() ?: continue
            status = next
            if (next.state != "downloading" && next.updates.none { it.state == "downloading" }) break
        }
    }

    val applicationUpdate = status?.applicationUpdate
    val resourcesUpdate = if (resourceSearchEnabled) status?.resourcesUpdate else null
    val bothAvailable = resourceSearchEnabled && applicationUpdate?.state == "available" && resourcesUpdate?.state == "available"
    val bothReady = resourceSearchEnabled && applicationUpdate?.state == "ready" && resourcesUpdate?.state == "ready"

    LaunchedEffect(resourceSearchEnabled) {
        if (!resourceSearchEnabled && (pendingTarget == "resources" || pendingTarget == "all")) {
            pendingTarget = null
        }
    }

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
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            item {
                SummaryCard(
                    status = status,
                    isLoading = isLoading,
                    loadError = loadError,
                    checking = busyAction == "检查更新",
                    onCheck = { runAction("检查更新") { repository.checkSystemUpdate() } },
                )
            }
            item {
                UpdatePackageCard(
                    title = "主程序",
                    subtitle = "后端与配套前端",
                    item = applicationUpdate,
                    fallbackState = status?.state ?: "idle",
                    busyAction = busyAction,
                    onDownload = { triggerDownload("application", "下载主程序更新") },
                    onInstall = { pendingTarget = "application" },
                    onCheck = { runAction("检查更新") { repository.checkSystemUpdate() } },
                )
            }
            if (resourceSearchEnabled) {
                item {
                    UpdatePackageCard(
                        title = "站点资源",
                        subtitle = "认证资源与索引资源",
                        item = resourcesUpdate,
                        fallbackState = status?.resourcesUpdate?.state ?: "idle",
                        busyAction = busyAction,
                        onDownload = { triggerDownload("resources", "下载站点资源") },
                        onInstall = { pendingTarget = "resources" },
                        onCheck = { runAction("检查更新") { repository.checkSystemUpdate() } },
                    )
                }
            }
            if (status?.supportsBatchUpdate == true && (bothAvailable || bothReady)) {
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Button(
                            onClick = {
                                if (bothReady) {
                                    pendingTarget = "all"
                                } else {
                                    triggerDownload("all", "全部下载")
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                            enabled = busyAction == null,
                        ) {
                            Text(if (bothReady) "立即重启安装" else "全部下载")
                        }
                        if (bothReady) {
                            Text(
                                "重启期间服务会短暂中断，完成后自动恢复新版本。",
                                color = colors.warning,
                                fontSize = 12.sp,
                                modifier = Modifier.padding(horizontal = 6.dp),
                            )
                        }
                    }
                }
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
                Text(
                    if (target == "all" && resourceSearchEnabled) {
                        "将重启服务并一次性安装主程序与站点资源更新，重启期间会短暂断连。"
                    } else if (!resourceSearchEnabled) {
                        "将重启服务并安装主程序更新，重启期间会短暂断连。"
                    } else {
                        "将重启服务并安装所选更新，重启期间会短暂断连。"
                    }
                )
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

/** 顶部服务端状态卡：当前版本、上次检查时间与服务端自动检查开关。 */
@Composable
private fun SummaryCard(
    status: SystemUpdateStatusDto?,
    isLoading: Boolean,
    loadError: String?,
    checking: Boolean,
    onCheck: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(padding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(if (loadError != null) colors.danger else colors.success))
                    Text("MoviePilot 服务器", color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                }
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    UpdateStateBadge(status?.state ?: if (loadError != null) "failed" else "idle")
                    IconButton(onClick = onCheck, enabled = !checking) {
                        Icon(
                            Icons.Rounded.Refresh,
                            contentDescription = "刷新更新状态",
                            tint = colors.textSecondary,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }
            }
            if (isLoading) {
                Text("正在读取服务端更新状态…", color = colors.textSecondary, fontSize = 13.sp)
            } else if (loadError != null) {
                Text(loadError, color = colors.danger, fontSize = 13.sp)
            } else if (status != null) {
                Text(
                    formatServerVersionLabel(status.currentVersion),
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
                        if (status.autoUpdate) "服务端自动检查已开启" else "服务端自动检查未开启",
                        color = if (status.autoUpdate) colors.accent else colors.textMuted,
                        fontSize = 12.sp,
                    )
                }
                val statusError = status.error
                if (!statusError.isNullOrBlank()) {
                    Text(statusError, color = colors.danger, fontSize = 12.sp)
                }
            }
            if (loadError != null) {
                TextButton(onClick = onCheck, enabled = !checking) {
                    Text(if (checking) "正在检查…" else "重试", color = colors.accent)
                }
            }
        }
    }
}

/** 单类更新卡：标题、版本行、下载进度与按状态切换的操作按钮。 */
@Composable
private fun UpdatePackageCard(
    title: String,
    subtitle: String,
    item: SystemUpdateItemDto?,
    fallbackState: String,
    busyAction: String?,
    onDownload: () -> Unit,
    onInstall: () -> Unit,
    onCheck: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val state = item?.state ?: fallbackState
    var notesExpanded by remember(item?.type) { mutableStateOf(false) }
    CinematicPanel(padding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(title, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    Text(subtitle, color = colors.textMuted, fontSize = 12.sp)
                }
                UpdateStateBadge(state)
            }
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (item?.type == "resources") {
                    VersionRow("认证资源", versionArrow(item.currentAuthVersion, item.authVersion))
                    VersionRow("索引资源", versionArrow(item.currentIndexerVersion, item.indexerVersion))
                } else {
                    VersionRow("后端", versionArrow(item?.currentVersion, item?.version))
                    VersionRow("配套前端", item?.frontendVersion?.takeIf { it.isNotBlank() } ?: "随主程序")
                }
            }
            val releaseNotes = item?.releaseNotes.orEmpty()
            if (releaseNotes.isNotBlank()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { notesExpanded = !notesExpanded }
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
            if (state == "downloading") {
                val fraction = ((item?.progress ?: 0).coerceIn(0, 100)) / 100f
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
                Text(
                    "${formatBytes(item?.downloadedBytes ?: 0L)} / ${formatBytes(item?.totalBytes ?: 0L)} · ${item?.progress ?: 0}%",
                    color = colors.textMuted,
                    fontSize = 12.sp,
                )
            }
            if (!item?.error.isNullOrBlank() && state == "failed") {
                Text(item?.error.orEmpty(), color = colors.danger, fontSize = 12.sp)
            }
            when (state) {
                "available" -> Button(
                    onClick = onDownload,
                    modifier = Modifier.fillMaxWidth(),
                    enabled = busyAction == null,
                ) {
                    Text("下载更新${formatSizeSuffix(item?.totalBytes)}")
                }
                "downloading" -> Button(
                    onClick = {},
                    modifier = Modifier.fillMaxWidth(),
                    enabled = false,
                ) {
                    Text("下载中 ${item?.progress ?: 0}%")
                }
                "ready" -> Button(
                    onClick = onInstall,
                    modifier = Modifier.fillMaxWidth(),
                    enabled = busyAction == null,
                ) {
                    Text("安装（需重启）")
                }
                "installing" -> Button(
                    onClick = {},
                    modifier = Modifier.fillMaxWidth(),
                    enabled = false,
                ) {
                    Text("正在安装…")
                }
                "failed" -> Button(
                    onClick = onDownload,
                    modifier = Modifier.fillMaxWidth(),
                    enabled = busyAction == null,
                ) {
                    Text("重试下载")
                }
                else -> OutlinedButton(
                    onClick = onCheck,
                    modifier = Modifier.fillMaxWidth(),
                    enabled = busyAction == null,
                ) {
                    Text("检查更新")
                }
            }
        }
    }
}

/** 状态标签：颜色只表达服务端状态，不自行推断版本。 */
@Composable
private fun UpdateStateBadge(state: String) {
    val colors = LocalMoviePilotColors.current
    val label: String
    val tint: androidx.compose.ui.graphics.Color
    when (state) {
        "available" -> {
            label = "有可用更新"
            tint = colors.warning
        }
        "downloading" -> {
            label = "正在下载"
            tint = colors.accent
        }
        "ready" -> {
            label = "待安装"
            tint = colors.warning
        }
        "installing" -> {
            label = "正在安装"
            tint = colors.accent
        }
        "failed" -> {
            label = "更新失败"
            tint = colors.danger
        }
        else -> {
            label = "已是最新"
            tint = colors.success
        }
    }
    NativeAdaptiveBadge(label, tint = tint)
}

/** 版本行：左侧名称，右侧当前版本与目标版本。 */
@Composable
private fun VersionRow(label: String, value: String) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(label, color = colors.textMuted, fontSize = 12.sp)
        Text(value, color = colors.textSecondary, fontSize = 12.sp)
    }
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
