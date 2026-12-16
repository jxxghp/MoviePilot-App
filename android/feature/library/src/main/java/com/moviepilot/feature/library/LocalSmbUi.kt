package com.moviepilot.feature.library

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.rememberMoviePilotStrings
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

/** 整理手动输入的共享名并去重。 */
private fun parseShares(raw: String): List<String> =
    raw.split(',', ';', '\n')
        .map { it.trim() }
        .filter { it.isNotEmpty() && it != "." && it != ".." }
        .distinctBy { it.lowercase() }

/**
 * 添加/编辑本机 SMB 源：
 * - 手动填内网 IP 或设备名，登录后可列出共享勾选；
 * - 共享名也允许手填，兼容不允许枚举共享的 NAS 账号；
 * - 密码默认保存到 Keystore，关闭开关后只在当前进程内存使用。
 */
@Composable
internal fun LocalSmbSourceDialog(
    initial: LocalSmbSource?,
    onDismiss: () -> Unit,
    onSaved: (LocalSmbSource) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    val scope = rememberCoroutineScope()
    var name by remember(initial?.id) { mutableStateOf(initial?.name.orEmpty()) }
    var host by remember(initial?.id) { mutableStateOf(initial?.host.orEmpty()) }
    var portText by remember(initial?.id) { mutableStateOf((initial?.port ?: 445).toString()) }
    var username by remember(initial?.id) { mutableStateOf(initial?.username.orEmpty()) }
    var password by remember(initial?.id) { mutableStateOf(initial?.password.orEmpty()) }
    var domain by remember(initial?.id) { mutableStateOf(initial?.domain.orEmpty()) }
    var sharesText by remember(initial?.id) { mutableStateOf(initial?.shares?.joinToString(", ").orEmpty()) }
    var savePassword by remember(initial?.id) { mutableStateOf(initial?.savePassword ?: true) }
    var discoveredShares by remember(initial?.id) { mutableStateOf<List<String>>(emptyList()) }
    var testing by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var statusText by remember { mutableStateOf<String?>(null) }
    var statusIsError by remember { mutableStateOf(false) }
    // 同一次编辑会话保持稳定 id：测试连接建立的会话与保存后的源共用同一 key，管理页才能显示已连接。
    val draftId = remember(initial?.id) { initial?.id ?: UUID.randomUUID().toString() }

    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedTextColor = colors.textPrimary,
        unfocusedTextColor = colors.textPrimary,
        focusedBorderColor = colors.accent,
        unfocusedBorderColor = colors.fieldBorder,
    )
    val busy = testing || saving

    /** 组装可用于试连或保存的当前草稿。 */
    fun buildSource(): LocalSmbSource {
        val incomingPassword = password
        val effectivePassword = when {
            incomingPassword.isNotBlank() -> incomingPassword
            initial != null && savePassword -> initial.password
            else -> ""
        }
        return LocalSmbSource(
            id = draftId,
            name = name,
            host = host,
            port = portText.toIntOrNull() ?: 445,
            username = username,
            password = effectivePassword,
            domain = domain,
            shares = parseShares(sharesText),
            savePassword = savePassword,
        )
    }

    /** 试连只要求地址，可在连接后再选择共享。 */
    fun connectionError(source: LocalSmbSource): String? = when {
        source.host.isBlank() -> strings.text("请填写 NAS 地址（内网 IP 或设备名）")
        else -> null
    }

    /** 保存前检查地址和已选共享。 */
    fun saveError(source: LocalSmbSource): String? =
        connectionError(source)
            ?: if (source.shares.isEmpty()) strings.text("请至少选择一个共享，或手动填写共享名") else null

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text(strings.text(if (initial == null) "添加 SMB" else "编辑 SMB")) },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    label = { Text(strings.text("名称")) },
                    placeholder = { Text(strings.text("例如：书房 NAS")) },
                    singleLine = true,
                    colors = fieldColors,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = host,
                    onValueChange = { host = it.trim() },
                    label = { Text(strings.text("地址")) },
                    placeholder = { Text(strings.text("192.168.1.10 或 NAS 设备名")) },
                    singleLine = true,
                    colors = fieldColors,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = portText,
                    onValueChange = { portText = it.filter(Char::isDigit).take(5) },
                    label = { Text(strings.text("端口")) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    colors = fieldColors,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = username,
                    onValueChange = { username = it },
                    label = { Text(strings.text("用户名（留空为匿名）")) },
                    singleLine = true,
                    colors = fieldColors,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = password,
                    onValueChange = { password = it },
                    label = { Text(strings.text("密码")) },
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    colors = fieldColors,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = domain,
                    onValueChange = { domain = it },
                    label = { Text(strings.text("域（可选）")) },
                    singleLine = true,
                    colors = fieldColors,
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(strings.text("保存密码"), color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                        Text(
                            strings.text("关闭后密码只在本次运行内有效"),
                            color = colors.textMuted,
                            fontSize = 11.sp,
                        )
                    }
                    Switch(checked = savePassword, onCheckedChange = { savePassword = it })
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Button(
                        enabled = !busy,
                        onClick = {
                            val source = buildSource()
                            val error = connectionError(source)
                            if (error != null) {
                                statusText = error
                                statusIsError = true
                                return@Button
                            }
                            scope.launch {
                                testing = true
                                statusText = null
                                statusIsError = false
                                val result = runCatching {
                                    withContext(Dispatchers.IO) {
                                        LocalSmbRuntime.listShares(source, source.password)
                                    }
                                }
                                testing = false
                                result.fold(
                                    onSuccess = { shares ->
                                        discoveredShares = shares
                                        if (shares.isEmpty()) {
                                            statusText = strings.text("连接成功，但该账号没有返回共享列表，请手动填写共享名")
                                            statusIsError = true
                                        } else {
                                            val existing = parseShares(sharesText).map { it.lowercase() }.toSet()
                                            val missing = shares.filter { it.lowercase() !in existing }
                                            if (missing.isNotEmpty()) {
                                                val merged = parseShares(sharesText) + missing
                                                sharesText = merged.joinToString(", ")
                                            }
                                            statusText = strings.text("连接成功，共享 (%d)", shares.size)
                                            statusIsError = false
                                        }
                                    },
                                    onFailure = { error ->
                                        statusText = error.localizedMessage ?: strings.text("连接失败")
                                        statusIsError = true
                                    },
                                )
                            }
                        },
                        colors = ButtonDefaults.buttonColors(
                            containerColor = colors.accent.copy(alpha = 0.18f),
                            contentColor = colors.accent,
                        ),
                        shape = RoundedCornerShape(12.dp),
                    ) {
                        if (testing) {
                            CircularProgressIndicator(
                                color = colors.accent,
                                strokeWidth = 2.dp,
                                modifier = Modifier.size(14.dp),
                            )
                            Spacer(Modifier.size(6.dp))
                        }
                        Text(strings.text(if (testing) "连接中…" else "测试连接"), fontSize = 13.sp)
                    }
                    if (statusText != null) {
                        Text(
                            text = statusText.orEmpty(),
                            color = if (statusIsError) Color(0xFFE84855) else colors.success,
                            fontSize = 11.5.sp,
                            modifier = Modifier.weight(1f),
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (discoveredShares.isNotEmpty()) {
                    Text(strings.text("选择共享"), color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    discoveredShares.forEach { share ->
                        val checked = parseShares(sharesText).any { it.equals(share, ignoreCase = true) }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    val current = parseShares(sharesText).toMutableList()
                                    if (checked) {
                                        current.removeAll { it.equals(share, ignoreCase = true) }
                                    } else {
                                        current += share
                                    }
                                    sharesText = current.joinToString(", ")
                                }
                                .padding(vertical = 2.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Checkbox(checked = checked, onCheckedChange = null)
                            Text(share, color = colors.textPrimary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                OutlinedTextField(
                    value = sharesText,
                    onValueChange = { sharesText = it },
                    label = { Text(strings.text("共享名（多个用逗号分隔）")) },
                    placeholder = { Text("video, movies") },
                    colors = fieldColors,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            TextButton(
                enabled = !busy,
                onClick = {
                    val source = buildSource()
                    val error = saveError(source)
                    if (error != null) {
                        statusText = error
                        statusIsError = true
                        return@TextButton
                    }
                    scope.launch {
                        saving = true
                        LocalSmbRuntime.saveSource(source, source.password)
                        val saved = LocalSmbRuntime.sourceById(source.id) ?: source
                        // 保存后预热会话，管理页和存储下拉可立即显示「已连接」。
                        LocalSmbRuntime.warmUp(saved)
                        saving = false
                        onSaved(saved)
                    }
                },
            ) {
                Text(strings.text(if (saving) "保存中…" else "保存"))
            }
        },
        dismissButton = {
            TextButton(enabled = !busy, onClick = onDismiss) { Text(strings.text("取消")) }
        },
    )
}

/** 本机 NAS 管理：切换、编辑、忘记密码、断开与删除。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun LocalSmbManagerDialog(
    sources: List<LocalSmbSource>,
    activeReference: String?,
    onDismiss: () -> Unit,
    onAdd: () -> Unit,
    onEdit: (LocalSmbSource) -> Unit,
    onSwitch: (LocalSmbSource) -> Unit,
    onForgetPassword: (LocalSmbSource) -> Unit,
    onDisconnect: (LocalSmbSource) -> Unit,
    onDelete: (LocalSmbSource) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    var deleteTarget by remember { mutableStateOf<LocalSmbSource?>(null) }
    // 管理页展示实时连通性：会话存在不代表可达（外网/断网时旧会话可能残留）。
    val reachableStates = remember { mutableStateMapOf<String, Boolean?>() }
    LaunchedEffect(sources) {
        sources.forEach { source -> reachableStates[source.id] = null }
        coroutineScope {
            sources.forEach { source ->
                launch {
                    reachableStates[source.id] = runCatching {
                        LocalSmbRuntime.probe(source)
                    }.getOrDefault(false)
                }
            }
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(strings.text("管理 SMB")) },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (sources.isEmpty()) {
                    Text(
                        strings.text("还没有添加 SMB 共享。添加后可以在存储下拉里直接切换。"),
                        color = colors.textSecondary,
                        fontSize = 13.sp,
                    )
                }
                sources.forEach { source ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(colors.chipFill, RoundedCornerShape(14.dp))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(Icons.Rounded.Storage, contentDescription = null, tint = colors.accent, modifier = Modifier.size(20.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    source.name.ifBlank { source.host },
                                    color = colors.textPrimary,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    strings.text("%@ · 共享 (%d)", source.displayHost, source.shares.size),
                                    color = colors.textMuted,
                                    fontSize = 11.5.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            val connected = LocalSmbRuntime.isConnected(source.id)
                            val reachable = reachableStates[source.id]
                            Text(
                                text = when {
                                    reachable == null -> strings.text("检测中…")
                                    reachable -> strings.text("已连接")
                                    connected -> strings.text("已断开")
                                    else -> strings.text("未连接")
                                },
                                color = when {
                                    reachable == true -> colors.success
                                    reachable == false && connected -> colors.warning
                                    else -> colors.textMuted
                                },
                                fontSize = 11.sp,
                            )
                        }
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(2.dp),
                            verticalArrangement = Arrangement.spacedBy(0.dp),
                        ) {
                            TextButton(
                                enabled = source.reference != activeReference,
                                onClick = { onSwitch(source) },
                            ) { Text(strings.text("切换"), fontSize = 12.5.sp) }
                            TextButton(onClick = { onEdit(source) }) { Text(strings.text("编辑"), fontSize = 12.5.sp) }
                            TextButton(onClick = { onForgetPassword(source) }) { Text(strings.text("忘记密码"), fontSize = 12.5.sp) }
                            TextButton(enabled = LocalSmbRuntime.isConnected(source.id), onClick = { onDisconnect(source) }) {
                                Text(strings.text("断开"), fontSize = 12.5.sp)
                            }
                            TextButton(onClick = { deleteTarget = source }) {
                                Icon(Icons.Rounded.Delete, contentDescription = null, tint = Color(0xFFE84855), modifier = Modifier.size(16.dp))
                                Text(strings.text("删除"), color = Color(0xFFE84855), fontSize = 12.5.sp)
                            }
                        }
                    }
                }
                HorizontalDivider(color = colors.fieldBorder)
                Button(
                    onClick = onAdd,
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth().height(44.dp),
                ) {
                    Icon(Icons.Rounded.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.size(6.dp))
                    Text(strings.text("添加 SMB"), fontWeight = FontWeight.SemiBold)
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(strings.text("关闭")) } },
    )

    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text(strings.text("删除 NAS")) },
            text = {
                Text(
                    strings.text(
                        "将删除「%@」的地址、凭据和本机缓存；NAS 上的文件不会被删除。",
                        target.name.ifBlank { target.host },
                    ),
                    color = colors.textPrimary,
                    fontSize = 13.sp,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        deleteTarget = null
                        onDelete(target)
                    },
                ) { Text(strings.text("删除"), color = Color(0xFFE84855)) }
            },
            dismissButton = { TextButton(onClick = { deleteTarget = null }) { Text(strings.text("取消")) } },
        )
    }
}
