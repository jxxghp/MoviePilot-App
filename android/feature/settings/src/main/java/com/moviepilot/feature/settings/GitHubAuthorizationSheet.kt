package com.moviepilot.feature.settings

import android.os.SystemClock
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeFormDivider
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.rustbridge.GitHubDeviceCode
import com.moviepilot.rustbridge.GitHubDevicePollState
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.GitHubTokenStatus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** 高级设置中的设备授权、手动令牌和撤销操作共用本次弹窗的认证代次。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun GitHubAuthorizationSheet(repository: MoviePilotRepository, owner: Any, onDismiss: () -> Unit) {
    val strings = rememberMoviePilotStrings()
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    val uriHandler = LocalUriHandler.current
    val clipboard = LocalClipboardManager.current
    var status by remember(owner) { mutableStateOf<GitHubTokenStatus?>(null) }
    var challenge by remember(owner) { mutableStateOf<GitHubDeviceCode?>(null) }
    var saving by remember(owner) { mutableStateOf(false) }
    var error by remember(owner) { mutableStateOf("") }
    var showToken by remember(owner) { mutableStateOf(false) }
    var token by remember(owner) { mutableStateOf("") }
    var confirm by remember(owner) { mutableStateOf(false) }

    /** 设置动作串行执行，弹窗卸载时 Compose 取消其在途请求。 */
    fun run(action: suspend () -> Unit) {
        if (saving || !repository.canConfigureSystem(owner)) return
        saving = true
        error = ""
        scope.launch {
            try {
                action()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                error = strings.text("GitHub 授权请求失败，请重试")
            } finally {
                saving = false
            }
        }
    }

    LaunchedEffect(owner) { run { status = repository.gitHubTokenStatus(owner) } }
    LaunchedEffect(owner, challenge) {
        val code = challenge ?: return@LaunchedEffect
        val expiresAt = SystemClock.elapsedRealtime() + code.expiresIn * 1_000L
        var interval = code.intervalSeconds
        try {
            while (challenge == code && repository.canConfigureSystem(owner)) {
                val remaining = expiresAt - SystemClock.elapsedRealtime()
                if (remaining > 0) delay(minOf(remaining, interval * 1_000L))
                if (challenge != code || !repository.canConfigureSystem(owner)) return@LaunchedEffect
                if (SystemClock.elapsedRealtime() >= expiresAt) {
                    error = strings.text("设备授权码已过期")
                    break
                }
                val result = repository.pollGitHubDeviceAuthorization(owner, code.sessionId)
                when (result.state) {
                    GitHubDevicePollState.Pending, GitHubDevicePollState.SlowDown -> {
                        interval = maxOf(code.intervalSeconds, result.retryAfter ?: interval)
                        continue
                    }
                    GitHubDevicePollState.Authorized -> {
                        status = result.status ?: repository.gitHubTokenStatus(owner)
                    }
                    GitHubDevicePollState.Denied, GitHubDevicePollState.Expired, GitHubDevicePollState.Failed -> {
                        val key = when (result.state) {
                            GitHubDevicePollState.Denied -> "GitHub 授权被拒绝"
                            GitHubDevicePollState.Expired -> "设备授权码已过期"
                            else -> "GitHub 授权请求失败，请重试"
                        }
                        error = result.message.ifBlank { strings.text(key) }
                    }
                }
                break
            }
            if (challenge == code) challenge = null
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            if (challenge == code && repository.canConfigureSystem(owner)) {
                error = strings.text("GitHub 授权请求失败，请重试")
                challenge = null
            }
        }
    }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(strings.text("GitHub 授权"), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            if (error.isNotEmpty()) Text(error, color = colors.danger)
            if (saving) CircularProgressIndicator(color = colors.accent)
            val snapshot = status
            val code = challenge
            if (snapshot != null) {
                val statusText = when {
                    snapshot.needsReauthorization || (snapshot.configured && snapshot.valid == false) ->
                        strings.text("需要重新授权")
                    !snapshot.configured -> strings.text("未授权")
                    else -> snapshot.login.orEmpty().ifBlank { strings.text("已授权") }
                }
                NativeFormSection {
                    GitHubAuthorizationValue(strings.text("授权状态"), statusText)
                    NativeFormDivider()
                    if (code != null) {
                        GitHubAuthorizationValue(strings.text("设备授权码"), code.userCode)
                        TextButton(onClick = { clipboard.setText(AnnotatedString(code.userCode)) }) {
                            Text(strings.text("复制授权码"))
                        }
                        TextButton(onClick = {
                            try {
                                uriHandler.openUri(GitHubDeviceCode.VERIFICATION_PAGE)
                            } catch (_: IllegalArgumentException) {
                                error = strings.text("无法打开 GitHub")
                            }
                        }) { Text(strings.text("打开 GitHub")) }
                        TextButton(onClick = { challenge = null; error = "" }) { Text(strings.text("取消授权")) }
                    } else {
                        TextButton(enabled = !saving, onClick = {
                            run {
                                challenge = repository.startGitHubDeviceAuthorization(owner)
                                token = ""
                                showToken = false
                            }
                        }) { Text(strings.text("开始 GitHub 授权")) }
                        TextButton(enabled = !saving, onClick = { showToken = !showToken; token = "" }) {
                            Text(strings.text("手动输入令牌"))
                        }
                        if (showToken) {
                            NativeFormInputRow(
                                label = strings.text("GitHub 令牌"),
                                value = token,
                                onValueChange = { token = it },
                                placeholder = strings.text("输入令牌"),
                                isPassword = true,
                                enabled = !saving,
                            )
                            TextButton(enabled = !saving && token.trim().length in 1..512, onClick = {
                                run {
                                    status = repository.saveGitHubToken(owner, token)
                                    token = ""
                                    showToken = false
                                }
                            }) { Text(strings.text("保存令牌")) }
                        }
                        if (snapshot.configured) {
                            TextButton(enabled = !saving, onClick = { confirm = true }) {
                                Text(strings.text("断开授权"), color = colors.danger)
                            }
                        }
                    }
                }
            } else if (!saving) {
                TextButton(onClick = { run { status = repository.gitHubTokenStatus(owner) } }) {
                    Text(strings.text("重试"))
                }
            }
        }
    }
    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(strings.text("断开当前 GitHub 授权？")) },
            confirmButton = {
                TextButton(onClick = {
                    confirm = false
                    run {
                        repository.disconnectGitHubAuthorization(owner)
                        status = null
                        token = ""
                        showToken = false
                        status = repository.gitHubTokenStatus(owner)
                    }
                }) { Text(strings.text("断开授权"), color = colors.danger) }
            },
            dismissButton = {
                TextButton(onClick = { confirm = false }) { Text(strings.text("取消")) }
            },
        )
    }
}

/** 复用设置行的左右布局显示脱敏状态与短授权码。 */
@Composable
private fun GitHubAuthorizationValue(label: String, value: String) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 13.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, modifier = Modifier.weight(1f), color = colors.textPrimary)
        Text(value, color = colors.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
