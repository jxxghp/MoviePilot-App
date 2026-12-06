package com.moviepilot.feature.settings

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** 更新窗口状态保留在 Activity 的 ViewModel 中，旋转屏幕不会重复下载或丢失安装授权回调。 */
internal data class AppUpdateDialogState(
    val visibleId: Long? = null,
    val busy: Boolean = false,
    val cancelling: Boolean = false,
    val permissionId: Long? = null,
    val progress: AppUpdateProgress? = null,
    val error: String? = null,
)

/** 仅由显式点击开始下载；取消完成前保持互斥，避免旧下载在重试后迟到拉起安装器。 */
internal class AppUpdateDialogViewModel : ViewModel() {
    private val mutableState = MutableStateFlow(AppUpdateDialogState())
    val state = mutableState.asStateFlow()
    private var download: Job? = null
    private val foregroundReady = MutableStateFlow(false)

    fun setHostResumed(resumed: Boolean) { foregroundReady.value = resumed }

    internal suspend fun awaitForeground() { foregroundReady.first { it } }

    fun show(id: Long) {
        if (mutableState.value.visibleId != id && !mutableState.value.busy) {
            mutableState.value = AppUpdateDialogState(visibleId = id)
        }
    }

    fun awaitPermission(id: Long) {
        mutableState.update { it.copy(permissionId = id, error = null) }
    }

    fun consumePermission(): Long? {
        val id = mutableState.value.permissionId
        mutableState.update { it.copy(permissionId = null) }
        return id
    }

    fun error(message: String) {
        mutableState.update { it.copy(error = message, permissionId = null) }
    }

    fun start(repository: AppUpdateRepository, prompt: AppUpdatePrompt, currentVersion: String) {
        if (prompt.release == null) return
        start(prompt) { onProgress ->
            repository.downloadAndInstall(prompt.release, currentVersion, onProgress, beforeInstall = { awaitForeground() })
        }
    }

    internal fun start(prompt: AppUpdatePrompt, operation: suspend ((AppUpdateProgress) -> Unit) -> Unit) {
        if (mutableState.value.busy || prompt.release == null || mutableState.value.visibleId != prompt.id) return
        mutableState.update { it.copy(busy = true, cancelling = false, permissionId = null, error = null, progress = null) }
        download = viewModelScope.launch {
            try {
                operation { progress -> mutableState.update { it.copy(progress = progress) } }
                AppUpdatePromptCoordinator.dismiss(prompt.id)
            } catch (cancelled: CancellationException) {
                mutableState.update { it.copy(error = "下载已取消，可重试或稍后更新") }
                throw cancelled
            } catch (failure: AppUpdateVerificationException) {
                mutableState.update { it.copy(error = failure.message) }
            } catch (_: AppUpdateTimeoutException) {
                mutableState.update { it.copy(error = "更新操作已超时，请检查更新代理或网络后重试") }
            } catch (_: Exception) {
                // 网络异常可能包含代理地址；不将原始异常或 URL 展示、记录到界面。
                val failedAt = mutableState.value.progress?.stage
                mutableState.update { it.copy(error = if (failedAt == AppUpdateStage.VERIFYING) {
                    "安装包校验未通过，已停止安装并清理文件；请确认安装包来源和当前客户端签名一致"
                } else if (failedAt == AppUpdateStage.INSTALLER) {
                    "无法打开系统安装器，请检查安装应用授权及系统安装器是否可用"
                } else "下载失败，请检查更新代理、网络及存储空间后重试") }
            } finally {
                mutableState.update { it.copy(busy = false, cancelling = false, progress = null) }
                download = null
            }
        }
    }

    fun cancel() {
        if (!mutableState.value.busy) return
        mutableState.update { it.copy(cancelling = true) }
        download?.cancel()
    }
}

/** 在主 Activity 中放置一次，手动检查、前台自动检查和通知点击复用相同更新确认窗口。 */
@Composable
fun AppUpdateDialogHost(updateRepository: AppUpdateRepository) {
    val prompt by AppUpdatePromptCoordinator.pending.collectAsState()
    val model: AppUpdateDialogViewModel = viewModel()
    val state by model.state.collectAsState()
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val lifecycleState by owner.lifecycle.currentStateFlow.collectAsState()
    val resumed = lifecycleState.isAtLeast(Lifecycle.State.RESUMED)
    DisposableEffect(owner, model) {
        fun sync() = model.setHostResumed(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))
        val observer = LifecycleEventObserver { _, _ -> sync() }
        owner.lifecycle.addObserver(observer)
        sync()
        onDispose { owner.lifecycle.removeObserver(observer); model.setHostResumed(false) }
    }
    val currentVersion = remember(context) {
        runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }
            .getOrNull()?.removePrefix("v").orEmpty()
    }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        val permissionId = model.consumePermission()
        val current = AppUpdatePromptCoordinator.pending.value
        if (permissionId != null && current?.id == permissionId) {
            if (updateRepository.canRequestPackageInstalls()) {
                model.start(updateRepository, current, currentVersion)
            } else {
                model.error("未允许安装应用，授权后可再次点击下载并安装")
            }
        }
    }
    LaunchedEffect(prompt?.id, resumed) {
        val current = prompt ?: return@LaunchedEffect
        if (!resumed) return@LaunchedEffect
        if (state.visibleId != current.id) {
            if (AppUpdatePromptCoordinator.isAllowed(current.id)) model.show(current.id)
            else AppUpdatePromptCoordinator.dismiss(current.id)
        }
    }
    val current = prompt ?: return
    if (state.visibleId != current.id) return
    // 等待本帧完成后才记展示水位，旋转或后台 pending 不会被误记成已提示。
    LaunchedEffect(current.id, resumed, state.visibleId) {
        if (resumed) {
            androidx.compose.runtime.withFrameNanos { }
            if (!AppUpdatePromptCoordinator.markShown(current.id) && !state.busy) {
                AppUpdatePromptCoordinator.dismiss(current.id)
            }
        }
    }
    val release = current.release
    AlertDialog(
        onDismissRequest = {
            if (!state.busy && state.permissionId == null) AppUpdatePromptCoordinator.dismiss(current.id)
        },
        title = { Text(release?.let { "发现新版本 v${it.version}" } ?: "客户端更新") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (release != null) {
                    Text("当前版本：v$currentVersion")
                    // 只有更新说明滚动，操作进度及错误始终处于窗口可见区域。
                    Text(
                        release.notes.ifBlank { "此版本暂无更新说明。" },
                        modifier = Modifier.heightIn(max = 180.dp).verticalScroll(rememberScrollState()),
                    )
                } else Text(current.message.orEmpty())
                state.progress?.let { progress ->
                    Text(progress.label())
                    if (progress.stage == AppUpdateStage.DOWNLOADING && progress.totalBytes?.let { it > 0 } == true) {
                        val fraction = (progress.downloadedBytes.toDouble() / progress.totalBytes!!).coerceIn(0.0, 1.0).toFloat()
                        LinearProgressIndicator(progress = { fraction }, modifier = Modifier.fillMaxWidth())
                        Text("${formatBytes(progress.downloadedBytes)} / ${formatBytes(progress.totalBytes!!)}（${(fraction * 100).toInt()}%）")
                    } else LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                }
                if (state.cancelling) Text("正在取消并清理临时文件…")
                state.error?.let { Text(it, color = androidx.compose.material3.MaterialTheme.colorScheme.error) }
                if (state.permissionId != null) Text("请在系统设置中允许安装应用；返回后继续。")
            }
        },
        confirmButton = {
            if (release != null) TextButton(
                enabled = !state.busy && state.permissionId == null,
                onClick = {
                    if (updateRepository.canRequestPackageInstalls()) model.start(updateRepository, current, currentVersion)
                    else {
                        model.awaitPermission(current.id)
                        try {
                            permissionLauncher.launch(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
                        } catch (_: Exception) {
                            model.error("无法打开安装授权设置，请在系统设置中允许本应用安装应用")
                        }
                    }
                },
            ) { Text(if (state.busy) "更新准备中…" else "下载并安装") }
            else TextButton(onClick = { AppUpdatePromptCoordinator.dismiss(current.id) }) { Text("知道了") }
        },
        dismissButton = {
            if (release != null) TextButton(
                enabled = !state.cancelling && state.permissionId == null,
                onClick = { if (state.busy) model.cancel() else AppUpdatePromptCoordinator.dismiss(current.id) },
            ) { Text(if (state.busy) "取消下载" else "稍后") }
        },
    )
}

private fun AppUpdateProgress.label(): String = when (stage) {
    AppUpdateStage.CHECKSUM -> "正在获取校验清单…"
    AppUpdateStage.DOWNLOADING -> "正在下载安装包…"
    AppUpdateStage.VERIFYING -> "正在校验安装包及签名…"
    AppUpdateStage.INSTALLER -> "安装包已校验，等待前台交接系统安装器…"
}

private fun formatBytes(bytes: Long): String = String.format(Locale.ROOT, "%.1f MiB", bytes / (1024.0 * 1024.0))
