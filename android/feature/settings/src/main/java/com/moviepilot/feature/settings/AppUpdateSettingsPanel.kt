package com.moviepilot.feature.settings

import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.SystemUpdateAlt
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import kotlinx.coroutines.launch

/** 客户端版本检查设置：提供手动检查和可选的后台更新提醒，不会静默安装。 */
@Composable
fun AppUpdateSettingsPanel(
    updateRepository: AppUpdateRepository,
    onAutomaticChecksChanged: (Boolean) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    var automaticChecksEnabled by remember(updateRepository) { mutableStateOf(updateRepository.automaticChecksEnabled) }
    var isChecking by remember { mutableStateOf(false) }
    var isInstalling by remember { mutableStateOf(false) }
    var latestRelease by remember { mutableStateOf<AppReleaseInfo?>(null) }
    var showReleaseDialog by remember { mutableStateOf(false) }
    var notificationsAllowed by remember { mutableStateOf(AndroidAppUpdateNotifications.canPost(context)) }
    val currentVersion = remember(context) {
        runCatching {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName
        }.getOrNull()?.removePrefix("v")?.takeIf(String::isNotBlank) ?: "0.0.0"
    }
    val apkInstallPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) {
        if (updateRepository.canRequestPackageInstalls() && latestRelease != null) {
            scope.launch {
                isInstalling = true
                try {
                    updateRepository.downloadAndInstall(latestRelease!!, currentVersion)
                    showReleaseDialog = false
                } catch (error: Exception) {
                    snackbar?.showSnackbar(error.message ?: "下载或安装准备失败")
                } finally {
                    isInstalling = false
                }
            }
        }
    }
    val notificationPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        notificationsAllowed = granted && AndroidAppUpdateNotifications.canPost(context)
        if (notificationsAllowed) {
            automaticChecksEnabled = true
            updateRepository.automaticChecksEnabled = true
            onAutomaticChecksChanged(true)
        } else {
            automaticChecksEnabled = false
            updateRepository.automaticChecksEnabled = false
        }
    }

    suspend fun checkForUpdates(showUpToDate: Boolean) {
        if (isChecking) return
        isChecking = true
        try {
            val release = updateRepository.fetchLatestRelease()
            if (AppUpdateRepository.isNewerVersion(release.version, currentVersion)) {
                latestRelease = release
                showReleaseDialog = true
            } else if (showUpToDate) {
                snackbar?.showSnackbar("当前已是最新版本（v$currentVersion）")
            }
        } catch (error: Exception) {
            if (showUpToDate) snackbar?.showSnackbar(error.message ?: "检查更新失败，请稍后重试")
        } finally {
            isChecking = false
        }
    }

    CinematicPanel(padding = 0.dp, showsShadow = false) {
        Column {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 13.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                androidx.compose.material3.Icon(
                    Icons.Rounded.SystemUpdateAlt,
                    contentDescription = null,
                    tint = colors.accent,
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text("自动检查更新", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    Text("启动或回到前台时检查，成功后 5 分钟内不重复请求，失败后退避重试；后台每 24 小时兜底，发现新版时通知", color = colors.textMuted, fontSize = 12.sp)
                }
                Switch(
                    checked = automaticChecksEnabled,
                    onCheckedChange = { enabled ->
                        if (!enabled) {
                            automaticChecksEnabled = false
                            updateRepository.automaticChecksEnabled = false
                            onAutomaticChecksChanged(false)
                        } else {
                            notificationsAllowed = AndroidAppUpdateNotifications.canPost(context)
                            if (notificationsAllowed) {
                                automaticChecksEnabled = true
                                updateRepository.automaticChecksEnabled = true
                                onAutomaticChecksChanged(true)
                            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                                androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                            ) {
                                notificationPermissionLauncher.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                            } else {
                                runCatching {
                                    context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                                    })
                                }
                            }
                        }
                    },
                    colors = SwitchDefaults.colors(
                        checkedThumbColor = colors.primaryButtonFg,
                        checkedTrackColor = colors.accent,
                    ),
                )
            }
            androidx.compose.material3.HorizontalDivider(color = colors.divider)
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text("当前版本", color = colors.textPrimary, fontSize = 14.sp)
                    Text("v$currentVersion", color = colors.textMuted, fontSize = 12.sp)
                }
                Button(
                    onClick = { scope.launch { checkForUpdates(showUpToDate = true) } },
                    enabled = !isChecking && !isInstalling,
                ) {
                    if (isChecking) {
                        CircularProgressIndicator(strokeWidth = 2.dp, modifier = Modifier.width(16.dp), color = colors.primaryButtonFg)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(if (isChecking) "检查中" else "检查更新")
                }
            }
        }
    }

    if (showReleaseDialog && latestRelease != null) {
        val release = latestRelease!!
        AlertDialog(
            onDismissRequest = { if (!isInstalling) showReleaseDialog = false },
            title = { Text("发现新版本 v${release.version}") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("当前版本：v$currentVersion")
                    Text(release.notes.ifBlank { "此版本暂无更新说明。" })
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !isInstalling,
                    onClick = {
                        scope.launch {
                            isInstalling = true
                            try {
                                if (!updateRepository.canRequestPackageInstalls()) {
                                    showReleaseDialog = false
                                    val permissionIntent = Intent(
                                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                        android.net.Uri.parse("package:${context.packageName}"),
                                    )
                                    apkInstallPermissionLauncher.launch(permissionIntent)
                                } else {
                                    updateRepository.downloadAndInstall(release, currentVersion)
                                    showReleaseDialog = false
                                }
                            } catch (error: Exception) {
                                snackbar?.showSnackbar(error.message ?: "下载或安装准备失败")
                            } finally {
                                isInstalling = false
                            }
                        }
                    },
                ) {
                    if (isInstalling) {
                        CircularProgressIndicator(strokeWidth = 2.dp, modifier = Modifier.width(16.dp))
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(if (isInstalling) "正在下载并校验…" else "下载并安装")
                }
            },
        )
    }
}


/** 检查 Android 状态栏通知权限和应用级通知开关。 */
private object AndroidAppUpdateNotifications {
    fun canPost(context: android.content.Context): Boolean =
        (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            androidx.core.content.ContextCompat.checkSelfPermission(
                context,
                android.Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED) &&
            androidx.core.app.NotificationManagerCompat.from(context).areNotificationsEnabled()
}
