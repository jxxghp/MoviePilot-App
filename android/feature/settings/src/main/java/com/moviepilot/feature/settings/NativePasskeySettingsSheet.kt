package com.moviepilot.feature.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.NativePasskeyAuthenticator
import com.moviepilot.rustbridge.NativePasskeyException
import com.moviepilot.rustbridge.NativePasskeyInfo
import com.moviepilot.rustbridge.NativePasskeyManagement
import com.moviepilot.rustbridge.NativePasskeyUnavailableReason
import com.moviepilot.rustbridge.PasskeyCanceledException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.collect

/** 当前实例账号的原生密钥管理，系统注册或删除均由用户明确操作触发。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NativePasskeySettingsSheet(repository: MoviePilotRepository, onDismiss: () -> Unit) {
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
        } catch (error: CancellationException) { throw error }
        catch (error: Exception) { message = "读取通行密钥失败，请稍后重试。" }
        finally { loading = false }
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
    ModalBottomSheet(onDismissRequest = onDismiss) {
        LazyColumn(modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            item {
                Text("通行密钥")
                Text("网页密钥继续保留。添加原生密钥后，即可在 App 内直接登录当前实例。")
            }
            message?.let { item { Text(it) } }
            if (loading) item { CircularProgressIndicator() }
            item {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedTextField(value = name, onValueChange = { name = it.take(100) }, label = { Text("密钥名称") }, modifier = Modifier.fillMaxWidth())
                    Button(enabled = available && !busy && !loading, modifier = Modifier.fillMaxWidth(), onClick = {
                        scope.launch {
                            busy = true
                            message = null
                            try {
                                manager.register(name) { options ->
                                    NativePasskeyAuthenticator.register(context, options)
                                }
                                message = "通行密钥已添加。"
                                reload()
                            } catch (error: CancellationException) { throw error }
                            catch (error: PasskeyCanceledException) { }
                            catch (error: NativePasskeyException) { message = error.message }
                            catch (error: Exception) { message = "添加失败，请检查实例配置和 App 的域名关联后重试。" }
                            finally { busy = false }
                        }
                    }) {
                        Icon(Icons.Outlined.Key, contentDescription = null)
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
                            when (unavailableReason) {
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
                            }
                        )
                    }
                }
            }
            items(keys, key = { it.id }) { key ->
                Row(modifier = Modifier.fillMaxWidth()) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(key.name)
                        Text(if (key.native) "App" else "网页")
                    }
                    IconButton(enabled = !busy, onClick = { password = ""; deleting = key }) {
                        Icon(Icons.Outlined.Delete, contentDescription = "删除通行密钥")
                    }
                }
            }
            if (!loading && keys.isEmpty()) item { Text("尚未添加通行密钥") }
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
                        try { manager.confirmInstance(); reload() }
                        catch (error: CancellationException) { throw error }
                        catch (error: Exception) { message = "启用失败，请确认管理员权限并更新服务端后重试。" }
                        finally { busy = false }
                    }
                }) { Text("启用") }
            },
        )
    }
    deleting?.let { key ->
        AlertDialog(
            onDismissRequest = { deleting = null; password = "" },
            title = { Text("删除通行密钥") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("确认后仅删除当前实例中的记录，系统密码管理器中的密钥可另行移除。")
                    OutlinedTextField(value = password, onValueChange = { password = it }, label = { Text("登录密码") }, visualTransformation = PasswordVisualTransformation())
                }
            },
            dismissButton = { TextButton(onClick = { deleting = null; password = "" }) { Text("取消") } },
            confirmButton = {
                TextButton(onClick = {
                    val confirmation = password
                    password = ""
                    deleting = null
                    scope.launch {
                        busy = true
                        try { manager.delete(key.id, confirmation); reload() }
                        catch (error: CancellationException) { throw error }
                        catch (error: Exception) { message = "删除失败，请检查登录密码后重试。" }
                        finally { busy = false }
                    }
                }) { Text("删除") }
            },
        )
    }
}
