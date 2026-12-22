package com.moviepilot.feature.settings

import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.rounded.SystemUpdateAlt
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeSettingsDivider
import com.moviepilot.designsystem.NativeSettingsItemRow
import com.moviepilot.designsystem.NativeSettingsToggleRow
import com.moviepilot.designsystem.rememberMoviePilotStrings
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** 客户端版本检查设置：与设置页列表视觉规范完全对齐，提供手动检查、更新专用代理与后台更新提醒。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AppUpdateSettingsPanel(
    updateRepository: AppUpdateRepository,
    onAutomaticChecksChanged: (Boolean) -> Unit,
) {
    val strings = rememberMoviePilotStrings()
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    val openReleaseError = strings.text("无法打开安装来源，请稍后重试")
    val scope = rememberCoroutineScope()
    var automaticChecksEnabled by remember(updateRepository) { mutableStateOf(updateRepository.automaticChecksEnabled) }
    var isChecking by remember { mutableStateOf(false) }
    val pendingPrompt by AppUpdatePromptCoordinator.pending.collectAsState()
    val isInstalling = pendingPrompt != null
    var showProxySheet by remember { mutableStateOf(false) }
    var proxyDraft by remember { mutableStateOf("") }
    var proxySaved by remember(updateRepository) { mutableStateOf(updateRepository.updateProxyUrl) }
    var proxyError by remember { mutableStateOf<String?>(null) }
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

    /** 手动检查的所有结果交给全局队列，避免与自动检查或通知点击结果叠窗。 */
    suspend fun checkForUpdates(showUpToDate: Boolean) {
        if (isChecking) return
        isChecking = true
        try {
            val release = updateRepository.fetchLatestRelease()
            if (AppUpdateRepository.isNewerVersion(release.version, currentVersion)) {
                AppUpdatePromptCoordinator.requestManual(release)
            } else if (showUpToDate) {
                AppUpdatePromptCoordinator.reportMessage(strings.text("当前已是最新版本（v%@）", currentVersion))
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            if (showUpToDate) AppUpdatePromptCoordinator.reportMessage(strings.text("检查更新失败，请检查更新代理或网络后重试"))
        } finally {
            isChecking = false
        }
    }

    CinematicPanel(padding = 0.dp, showsShadow = false) {
        Column(modifier = Modifier.fillMaxWidth()) {
            NativeSettingsItemRow(
                icon = Icons.Outlined.Info,
                title = strings.text("当前版本"),
                subtitle = if (isChecking) strings.text("正在检查更新…") else "v$currentVersion",
                onClick = if (!isChecking && !isInstalling) {
                    { scope.launch { checkForUpdates(showUpToDate = true) } }
                } else {
                    null
                },
                trailing = {
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(
                                MaterialTheme.colorScheme.secondaryContainer.copy(
                                    alpha = if (!isChecking && !isInstalling) 0.78f else 0.42f,
                                ),
                            )
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (isChecking) {
                            CircularProgressIndicator(
                                strokeWidth = 2.dp,
                                modifier = Modifier.size(14.dp),
                                color = MaterialTheme.colorScheme.onSecondaryContainer,
                            )
                            Spacer(Modifier.width(6.dp))
                        }
                        Text(
                            text = if (isChecking) strings.text("正在检查更新…") else strings.text("检查更新"),
                            color = MaterialTheme.colorScheme.onSecondaryContainer,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                },
            )
            NativeSettingsDivider()
            NativeSettingsToggleRow(
                icon = Icons.Rounded.SystemUpdateAlt,
                title = strings.text("自动检查更新"),
                subtitle = strings.text("启动与后台定期检查新版提醒，不自动下载"),
                subtitleMaxLines = 2,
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
                bottomContent = if (automaticChecksEnabled && !notificationsAllowed) {
                    {
                        Text(
                            text = strings.text("后台通知未开启（不影响前台弹窗），点此前往系统开启"),
                            color = colors.accent,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier
                                .clip(CircleShape)
                                .clickable {
                                    runCatching {
                                        context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                            putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                                        })
                                    }
                                }
                                .padding(vertical = 2.dp),
                        )
                    }
                } else {
                    null
                },
            )
            NativeSettingsDivider()
            NativeSettingsItemRow(
                icon = Icons.Outlined.Language,
                title = strings.text("更新专用代理"),
                subtitle = if (proxySaved.isBlank()) strings.text("跟随系统网络 / VPN") else proxySaved,
                onClick = if (!isChecking && !isInstalling) {
                    {
                        proxyDraft = proxySaved
                        proxyError = null
                        showProxySheet = true
                    }
                } else {
                    null
                },
            )
            NativeSettingsDivider()
            NativeSettingsItemRow(
                icon = Icons.AutoMirrored.Rounded.OpenInNew,
                title = strings.text("查看官方发布"),
                onClick = {
                    runCatching { uriHandler.openUri(AppUpdateRepository.RELEASES_PAGE) }
                        .onFailure { AppUpdatePromptCoordinator.reportMessage(openReleaseError) }
                },
            )
        }
    }

    if (showProxySheet) {
        NativeGlassSheet(onDismissRequest = { showProxySheet = false }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(strings.text("更新专用代理"), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    TextButton(onClick = { showProxySheet = false }) {
                        Text(strings.text("取消"), color = colors.textSecondary)
                    }
                }
                NativeFormSection(
                    title = strings.text("代理配置"),
                    footer = strings.text("留空使用系统网络、代理或 VPN。自定义代理只用于版本检查、校验清单及 APK 下载，不改变 MoviePilot 服务器连接。支持 http://主机:端口 或 socks5://主机:端口（暂不支持账号密码），127.0.0.1 指本机，保存后下次请求生效。"),
                ) {
                    NativeFormInputRow(
                        label = strings.text("HTTP / SOCKS5 代理地址"),
                        value = proxyDraft,
                        onValueChange = {
                            proxyDraft = it
                            proxyError = null
                        },
                        placeholder = "http://192.168.1.2:7890",
                        errorText = proxyError,
                        monospace = true,
                    )
                }
                Button(
                    onClick = {
                        try {
                            updateRepository.updateProxyUrl = proxyDraft
                            proxySaved = updateRepository.updateProxyUrl
                            showProxySheet = false
                        } catch (_: IllegalArgumentException) {
                            proxyError = strings.text("请输入有效的 HTTP 或 SOCKS5 主机及端口，不含账号、密码、路径或参数")
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = colors.accent,
                        contentColor = colors.primaryButtonFg,
                    ),
                ) {
                    Text(strings.text("保存"), fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}


/** 检查 Android 状态栏通知权限和应用级通知开关。 */
private object AndroidAppUpdateNotifications {
    /** 同时检查运行时通知授权与系统的应用通知开关。 */
    fun canPost(context: android.content.Context): Boolean =
        (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            androidx.core.content.ContextCompat.checkSelfPermission(
                context,
                android.Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED) &&
            androidx.core.app.NotificationManagerCompat.from(context).areNotificationsEnabled()
}
