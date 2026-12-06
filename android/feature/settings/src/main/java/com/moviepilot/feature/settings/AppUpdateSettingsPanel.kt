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
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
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
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** 客户端版本检查设置：提供手动检查和可选的后台更新提醒，不会静默安装。 */
@Composable
fun AppUpdateSettingsPanel(
    updateRepository: AppUpdateRepository,
    onAutomaticChecksChanged: (Boolean) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var automaticChecksEnabled by remember(updateRepository) { mutableStateOf(updateRepository.automaticChecksEnabled) }
    var isChecking by remember { mutableStateOf(false) }
    val pendingPrompt by AppUpdatePromptCoordinator.pending.collectAsState()
    val isInstalling = pendingPrompt != null
    var showProxyDialog by remember { mutableStateOf(false) }
    var proxyDraft by remember { mutableStateOf("") }
    var proxySaved by remember(updateRepository) { mutableStateOf(updateRepository.updateProxyUrl) }
    var proxyError by remember { mutableStateOf<String?>(null) }
    var checkMessage by remember { mutableStateOf<String?>(null) }
    var notificationsAllowed by remember { mutableStateOf(AndroidAppUpdateNotifications.canPost(context)) }
    val currentVersion = remember(context) {
        runCatching {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName
        }.getOrNull()?.removePrefix("v")?.takeIf(String::isNotBlank) ?: "0.0.0"
    }
    val notificationPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        notificationsAllowed = granted && AndroidAppUpdateNotifications.canPost(context)
        // 前台弹窗不依赖通知权限；拒绝通知仅影响后台提醒。
    }

    suspend fun checkForUpdates(showUpToDate: Boolean) {
        if (isChecking) return
        isChecking = true
        try {
            val release = updateRepository.fetchLatestRelease()
            if (AppUpdateRepository.isNewerVersion(release.version, currentVersion)) {
                AppUpdatePromptCoordinator.requestManual(release)
            } else if (showUpToDate) {
                checkMessage = "当前已是最新版本（v$currentVersion）"
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            if (showUpToDate) checkMessage = "检查更新失败，请检查更新代理或网络后重试"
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
                    Text("启动或回到前台时检查，发现新版直接弹出更新窗口；同版本只自动提示一次。后台每天检查并通知，点击回到客户端；不会自动下载。", color = colors.textMuted, fontSize = 12.sp)
                }
                Switch(
                    checked = automaticChecksEnabled,
                    onCheckedChange = { enabled ->
                        automaticChecksEnabled = enabled
                        updateRepository.automaticChecksEnabled = enabled
                        onAutomaticChecksChanged(enabled)
                        notificationsAllowed = AndroidAppUpdateNotifications.canPost(context)
                        if (enabled && !notificationsAllowed && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                        ) {
                            notificationPermissionLauncher.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                        }
                    },
                    colors = SwitchDefaults.colors(
                        checkedThumbColor = colors.primaryButtonFg,
                        checkedTrackColor = colors.accent,
                    ),
                )
            }
            if (automaticChecksEnabled && !notificationsAllowed) {
                TextButton(onClick = {
                    runCatching {
                        context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                            putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                        })
                    }
                }, modifier = Modifier.padding(horizontal = 16.dp)) {
                    Text("后台通知未开启；不影响前台更新弹窗，点此设置")
                }
            }
            androidx.compose.material3.HorizontalDivider(color = colors.divider)
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text("更新专用代理", color = colors.textPrimary, fontSize = 14.sp)
                    Text(if (proxySaved.isBlank()) "跟随系统网络 / VPN" else "已配置自定义网络代理", color = colors.textMuted, fontSize = 12.sp)
                }
                TextButton(
                    enabled = !isChecking && !isInstalling,
                    onClick = { proxyDraft = proxySaved; proxyError = null; showProxyDialog = true },
                ) { Text("设置") }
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

    if (showProxyDialog) {
        AlertDialog(
            onDismissRequest = { showProxyDialog = false },
            title = { Text("更新专用代理") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("留空使用系统网络、代理或 VPN。自定义代理只用于版本检查、校验清单及 APK 下载，不改变 MoviePilot 服务器连接。")
                    OutlinedTextField(
                        value = proxyDraft,
                        onValueChange = { proxyDraft = it; proxyError = null },
                        modifier = Modifier.fillMaxWidth(),
                        label = { Text("HTTP / SOCKS5 代理地址") },
                        placeholder = { Text("http://192.168.1.2:7890") },
                        singleLine = true,
                        isError = proxyError != null,
                        supportingText = { Text(proxyError ?: "支持 http://主机:端口 或 socks5://主机:端口；暂不支持账号密码") },
                    )
                    Text("地址必须能被这台设备访问。127.0.0.1 指本机；保存后下次请求生效，不自动回退绕过自定义代理。")
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    try {
                        updateRepository.updateProxyUrl = proxyDraft
                        proxySaved = updateRepository.updateProxyUrl
                        showProxyDialog = false
                    } catch (_: IllegalArgumentException) {
                        proxyError = "请输入有效的 HTTP 或 SOCKS5 主机及端口，不含账号、密码、路径或参数"
                    }
                }) { Text("保存") }
            },
            dismissButton = { TextButton(onClick = { showProxyDialog = false }) { Text("取消") } },
        )
    }
    checkMessage?.let { message ->
        AlertDialog(
            onDismissRequest = { checkMessage = null },
            title = { Text("检查更新") },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = { checkMessage = null }) { Text("知道了") } },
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
