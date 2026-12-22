package com.moviepilot.feature.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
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
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.NativePasskeyAuthenticator
import com.moviepilot.rustbridge.NativePasskeyException
import com.moviepilot.rustbridge.NativePasskeyInfo
import com.moviepilot.rustbridge.NativePasskeyManagement
import com.moviepilot.rustbridge.NativePasskeyUnavailableReason
import com.moviepilot.rustbridge.PasskeyCanceledException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch

/** 当前实例账号的原生密钥管理，系统注册或删除均由用户明确操作触发。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NativePasskeySettingsSheet(repository: MoviePilotRepository, onDismiss: () -> Unit) {
    val colors = LocalMoviePilotColors.current
    val manager = remember(repository) { NativePasskeyManagement(repository) }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var keys by remember { mutableStateOf(emptyList<NativePasskeyInfo>()) }
    var confirmingInstance by remember { mutableStateOf(false) }
    var available by remember { mutableStateOf(false) }
    var unavailableReason by remember { mutableStateOf<NativePasskeyUnavailableReason?>(null) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var deleting by remember { mutableStateOf<NativePasskeyInfo?>(null) }
    var message by remember { mutableStateOf<String?>(null) }

    /** 重新获取当前用户摘要，缺少原生接口的旧实例仍可管理网页凭据。 */
    suspend fun reload() {
        loading = true
        try {
            val status = manager.availability()
            available = status.available
            unavailableReason = status.reason
            keys = manager.list()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            message = "读取通行密钥失败，请稍后重试。"
        } finally {
            loading = false
        }
    }

    LaunchedEffect(manager) { reload() }
    LaunchedEffect(manager) {
        repository.session.collect {
            if (!manager.isCurrent) {
                password = ""
                deleting = null
                keys = emptyList()
                onDismiss()
            }
        }
    }
    NativeGlassSheet(onDismissRequest = onDismiss) {
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("通行密钥", color = colors.textPrimary, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                    Text(
                        "网页密钥继续保留。添加原生密钥后，即可在 App 内直接登录当前实例。",
                        color = colors.textSecondary,
                        fontSize = 13.sp,
                    )
                }
            }
            message?.let { item { Text(it, color = colors.accent, fontSize = 13.sp) } }
            if (loading) item { CircularProgressIndicator() }
            item {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    NativeFormSection(title = "注册新密钥") {
                        NativeFormInputRow(
                            label = "密钥名称",
                            value = name,
                            onValueChange = { name = it.take(100) },
                            placeholder = "如：Pixel 9 / 手机主设备",
                            enabled = !busy,
                        )
                    }
                    Button(
                        enabled = available && !busy && !loading,
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(
                            containerColor = colors.accent,
                            contentColor = colors.primaryButtonFg,
                        ),
                        onClick = {
                            scope.launch {
                                busy = true
                                message = null
                                try {
                                    manager.register(name) { options ->
                                        NativePasskeyAuthenticator.register(context, options)
                                    }
                                    message = "通行密钥已添加。"
                                    reload()
                                } catch (error: CancellationException) {
                                    throw error
                                } catch (error: PasskeyCanceledException) {
                                } catch (error: NativePasskeyException) {
                                    message = error.message
                                } catch (error: Exception) {
                                    message = "添加失败，请检查实例配置和 App 的域名关联后重试。"
                                } finally {
                                    busy = false
                                }
                            }
                        },
                    ) {
                        Icon(Icons.Outlined.Key, contentDescription = null)
                        Spacer(Modifier.width(8.dp))
                        Text("添加通行密钥")
                    }
                    if (!loading && !available && manager.canConfigureInstance &&
                        (unavailableReason == NativePasskeyUnavailableReason.INSTANCE_URL_NOT_CONFIGURED ||
                            unavailableReason == NativePasskeyUnavailableReason.INSTANCE_URL_MISMATCH)
                    ) {
                        TextButton(enabled = !busy, onClick = { confirmingInstance = true }) { Text("启用当前地址") }
                    }
                    if (!loading && !available) {
                        Text(
                            text = when (unavailableReason) {
                                NativePasskeyUnavailableReason.INSTANCE_URL_NOT_CONFIGURED ->
                                    "请管理员在此确认当前地址，启用本实例的原生通行密钥。"
                                NativePasskeyUnavailableReason.INSTANCE_URL_MISMATCH ->
                                    "当前地址尚未启用，请管理员确认，或切换到已启用的实例地址。"
                                NativePasskeyUnavailableReason.PLATFORM_NOT_CONFIGURED ->
                                    "当前服务端暂未开启此平台的原生通行密钥支持。"
                                NativePasskeyUnavailableReason.BACKEND_OUTDATED ->
                                    "当前服务端版本暂不支持原生通行密钥，请先将 MoviePilot 升级到最新版本。"
                                NativePasskeyUnavailableReason.UNKNOWN, null ->
                                    "当前实例尚未启用原生通行密钥。"
                            },
                            color = colors.textSecondary,
                            fontSize = 12.5.sp,
                        )
                    }
                }
            }
            if (keys.isNotEmpty()) {
                item {
                    NativeFormSection(title = "已注册密钥") {
                        keys.forEachIndexed { idx, key ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 16.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(key.name, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                    Text(if (key.native) "App 原生密钥" else "网页密钥", color = colors.textSecondary, fontSize = 12.sp)
                                }
                                IconButton(enabled = !busy, onClick = { password = ""; deleting = key }) {
                                    Icon(Icons.Outlined.Delete, contentDescription = "删除通行密钥", tint = colors.danger)
                                }
                            }
                            if (idx < keys.lastIndex) NativeFormDivider()
                        }
                    }
                }
            }
            if (!loading && keys.isEmpty()) {
                item {
                    CinematicPanel(padding = 14.dp, showsShadow = false) {
                        Text("尚未添加通行密钥", color = colors.textSecondary, fontSize = 13.sp)
                    }
                }
            }
            item { Spacer(Modifier.padding(bottom = 24.dp)) }
        }
    }
    if (confirmingInstance) {
        AlertDialog(
            onDismissRequest = { confirmingInstance = false },
            title = { Text("启用当前地址") },
            text = { Text("确认允许通过以下地址使用通行密钥登录当前实例：\n${(repository.session.value as? com.moviepilot.rustbridge.SessionState.Authenticated)?.serverUrl.orEmpty()}") },
            dismissButton = { TextButton(onClick = { confirmingInstance = false }) { Text("取消") } },
            confirmButton = {
                TextButton(enabled = !busy, onClick = {
                    confirmingInstance = false
                    scope.launch {
                        busy = true
                        message = null
                        try {
                            manager.confirmInstance()
                            reload()
                        } catch (error: CancellationException) {
                            throw error
                        } catch (error: Exception) {
                            message = "启用失败，请确认管理员权限并更新服务端后重试。"
                        } finally {
                            busy = false
                        }
                    }
                }) { Text("启用") }
            },
        )
    }
    deleting?.let { key ->
        NativeGlassSheet(onDismissRequest = { deleting = null; password = "" }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text("删除通行密钥", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Text(
                    "确认后仅删除当前实例中的记录（${key.name}），系统密码管理器中的密钥可另行移除。",
                    color = colors.textSecondary,
                    fontSize = 13.sp,
                )
                NativeFormSection {
                    NativeFormInputRow(
                        label = "登录密码",
                        value = password,
                        onValueChange = { password = it },
                        placeholder = "请输入当前账号密码",
                        isPassword = true,
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    TextButton(
                        onClick = { deleting = null; password = "" },
                        modifier = Modifier.weight(1f),
                    ) { Text("取消", color = colors.textSecondary) }
                    Button(
                        onClick = {
                            val confirmation = password
                            password = ""
                            deleting = null
                            scope.launch {
                                busy = true
                                try {
                                    manager.delete(key.id, confirmation)
                                    reload()
                                } catch (error: CancellationException) {
                                    throw error
                                } catch (error: Exception) {
                                    message = "删除失败，请检查登录密码后重试。"
                                } finally {
                                    busy = false
                                }
                            }
                        },
                        modifier = Modifier.weight(1f),
                        colors = ButtonDefaults.buttonColors(containerColor = colors.danger),
                    ) { Text("删除") }
                }
            }
        }
    }
}
