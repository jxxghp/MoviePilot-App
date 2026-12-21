package com.moviepilot.feature.settings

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
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeFormDivider
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormMultilineRow
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeFormToggleRow
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.rustbridge.AgentMcpServerConfig
import com.moviepilot.rustbridge.AgentMcpToolInfo
import com.moviepilot.rustbridge.LlmModelInfo
import com.moviepilot.rustbridge.LlmProviderAuthSession
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** LLM 提供商交互授权弹窗（支持浏览器 OAuth 与设备码轮询）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun LlmProviderAuthSheet(
    repository: MoviePilotRepository,
    owner: Any,
    providerId: String,
    providerName: String,
    initialSession: LlmProviderAuthSession,
    onFinished: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val uriHandler = LocalUriHandler.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()
    var session by remember(initialSession.sessionId) { mutableStateOf(initialSession) }
    var polling by remember(initialSession.sessionId) { mutableStateOf(false) }
    var openFailed by remember(initialSession.sessionId) { mutableStateOf(false) }
    var statusError by remember(initialSession.sessionId) { mutableStateOf("") }

    fun openPage() {
        val url = session.targetAuthUrl ?: return
        openFailed = false
        try {
            uriHandler.openUri(url)
        } catch (_: Exception) {
            openFailed = true
        }
    }

    suspend fun checkOnce(): Boolean {
        if (polling || !repository.canConfigureSystem(owner)) return false
        polling = true
        statusError = ""
        return try {
            val result = repository.checkLlmAuth(owner, providerId, session)
            val next = result.getOrElse { err ->
                statusError = err.message ?: "检查授权状态失败"
                return false
            }
            session = next
            val status = next.status
            if (status != null && status != "pending") {
                onFinished(status)
                if (status == "authorized") {
                    delay(450)
                    onDismiss()
                }
                false
            } else {
                true
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } finally {
            polling = false
        }
    }

    LaunchedEffect(initialSession.sessionId) {
        openPage()
        delay(1200)
        while (session.status == "pending" && repository.canConfigureSystem(owner)) {
            if (!checkOnce()) break
            delay(maxOf(session.intervalSeconds ?: 5, 1) * 1000L)
        }
    }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("$providerName 授权", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            session.instructions?.takeIf { it.isNotBlank() }?.let {
                Text(it, color = colors.textSecondary, fontSize = 13.5.sp)
            }
            if (openFailed) {
                Text("无法自动打开授权页面，请手动点击下方按钮重试。", color = colors.danger, fontSize = 13.sp)
            }
            session.userCode?.takeIf { it.isNotBlank() }?.let { code ->
                NativeFormSection(title = "设备码") {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            code,
                            color = colors.textPrimary,
                            fontSize = 22.sp,
                            fontWeight = FontWeight.Bold,
                            fontFamily = FontFamily.Monospace,
                            modifier = Modifier.weight(1f),
                        )
                        OutlinedButton(onClick = { clipboard.setText(AnnotatedString(code)) }) {
                            Text("复制")
                        }
                    }
                }
            }
            val statusMsg = statusError.ifBlank { session.message.orEmpty() }
            if (statusMsg.isNotEmpty()) {
                val color = when {
                    session.status == "authorized" -> colors.success
                    session.status == "failed" || statusError.isNotEmpty() -> colors.danger
                    else -> colors.textSecondary
                }
                Text(statusMsg, color = color, fontSize = 13.sp)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                if (session.targetAuthUrl != null) {
                    Button(onClick = ::openPage, modifier = Modifier.weight(1f)) {
                        Text("打开授权页面")
                    }
                }
                OutlinedButton(
                    onClick = { scope.launch { checkOnce() } },
                    enabled = !polling && session.status != "authorized",
                    modifier = Modifier.weight(1f),
                ) {
                    if (polling) {
                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                    } else {
                        Text("检查授权状态")
                    }
                }
            }
            TextButton(onClick = onDismiss, modifier = Modifier.align(Alignment.End)) {
                Text("关闭")
            }
        }
    }
}

/** 可搜索的模型选择弹窗，支持直接输入自定义模型 ID 与刷新目录。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun LlmModelPickerSheet(
    models: List<LlmModelInfo>,
    selectedId: String,
    isLoading: Boolean,
    canRefresh: Boolean,
    onRefresh: () -> Unit,
    onSelect: (String, LlmModelInfo?) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var query by remember { mutableStateOf("") }
    val filtered = remember(models, query) {
        val keyword = query.trim().lowercase()
        if (keyword.isEmpty()) models else models.filter {
            it.id.lowercase().contains(keyword) || it.name.lowercase().contains(keyword)
        }
    }
    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("选择模型", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                TextButton(onClick = onRefresh, enabled = canRefresh && !isLoading) {
                    Text(if (isLoading) "刷新中" else "刷新")
                }
            }
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                placeholder = { Text("搜索或输入自定义模型 ID") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
            ) {
                val custom = query.trim()
                if (custom.isNotEmpty() && models.none { it.id == custom }) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                onSelect(custom, null)
                                onDismiss()
                            }
                            .padding(vertical = 12.dp),
                    ) {
                        Text("使用自定义模型：$custom", color = colors.accent, fontWeight = FontWeight.Medium)
                    }
                    HorizontalDivider(color = colors.divider)
                }
                if (filtered.isEmpty()) {
                    Text("暂无可用模型", color = colors.textSecondary, modifier = Modifier.padding(vertical = 18.dp))
                } else {
                    filtered.forEachIndexed { idx, item ->
                        if (idx > 0) HorizontalDivider(color = colors.divider)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    onSelect(item.id, item)
                                    onDismiss()
                                }
                                .padding(vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(item.name, color = colors.textPrimary, fontSize = 14.5.sp)
                                val meta = buildString {
                                    append(item.id)
                                    item.contextTokensK?.let { append(" · ${it}K") }
                                }
                                Text(meta, color = colors.textSecondary, fontSize = 12.sp)
                            }
                            if (item.id == selectedId) {
                                Text("已选", color = colors.accent, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }
            }
        }
    }
}

private data class EditableMcpEntry(
    val config: AgentMcpServerConfig,
    val argsText: String = config.args.joinToString("\n"),
    val envText: String = AgentMcpServerConfig.dictToLines(config.env),
    val headersText: String = AgentMcpServerConfig.dictToLines(config.headers),
) {
    fun toPayload(): AgentMcpServerConfig = config.copy(
        name = config.name.trim().ifEmpty { "未命名服务器" },
        args = argsText.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.toList(),
        env = AgentMcpServerConfig.linesToDict(envText),
        headers = AgentMcpServerConfig.linesToDict(headersText),
        timeout = maxOf(1, config.timeout),
    )
}

private data class McpTestFeedback(
    val loading: Boolean = false,
    val success: Boolean = false,
    val message: String = "",
    val tools: List<AgentMcpToolInfo> = emptyList(),
)

/** 外部 MCP 服务器配置弹层（对齐 Web `AgentMcpSettingsDialog.vue`）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AgentMcpSettingsSheet(
    repository: MoviePilotRepository,
    owner: Any,
    initialServers: List<AgentMcpServerConfig>,
    onSaved: (List<AgentMcpServerConfig>) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    var entries by remember { mutableStateOf(initialServers.map { EditableMcpEntry(it) }) }
    val testStates = remember { mutableStateMapOf<String, McpTestFeedback>() }
    var saving by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf("") }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("外部 MCP 工具", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                TextButton(
                    onClick = {
                        saving = true
                        errorMessage = ""
                        scope.launch {
                            val payloads = entries.map { it.toPayload() }
                            repository.saveAgentMcpServers(owner, payloads).fold(
                                onSuccess = {
                                    onSaved(payloads)
                                    onDismiss()
                                },
                                onFailure = { errorMessage = it.message ?: "MCP 配置保存失败" },
                            )
                            saving = false
                        }
                    },
                    enabled = !saving,
                ) {
                    Text(if (saving) "保存中" else "保存")
                }
            }
            if (errorMessage.isNotEmpty()) Text(errorMessage, color = colors.danger, fontSize = 13.sp)
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("配置外部 MCP 服务器并测试工具", color = colors.textSecondary, fontSize = 12.5.sp, modifier = Modifier.weight(1f))
                OutlinedButton(onClick = { entries = entries + EditableMcpEntry(AgentMcpServerConfig()) }) {
                    Text("添加")
                }
            }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (entries.isEmpty()) {
                    Text("尚未配置 MCP 服务器。", color = colors.textSecondary, modifier = Modifier.padding(vertical = 18.dp))
                }
                entries.forEachIndexed { idx, entry ->
                    val id = entry.config.id
                    fun updateEntry(next: EditableMcpEntry) {
                        entries = entries.toMutableList().also { it[idx] = next }
                    }
                    var transportExpanded by remember { mutableStateOf(false) }
                    NativeFormSection(title = entry.config.name.ifBlank { "未命名服务器" }) {
                        NativeFormInputRow("服务器名称", entry.config.name, { updateEntry(entry.copy(config = entry.config.copy(name = it))) })
                        NativeFormDivider()
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { transportExpanded = true }
                                .padding(horizontal = 16.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("传输协议", color = colors.textPrimary, modifier = Modifier.weight(1f))
                            Text(entry.config.transport.uppercase(), color = colors.textSecondary)
                            DropdownMenu(expanded = transportExpanded, onDismissRequest = { transportExpanded = false }) {
                                listOf("stdio" to "stdio", "sse" to "SSE", "http" to "HTTP").forEach { (value, label) ->
                                    DropdownMenuItem(text = { Text(label) }, onClick = {
                                        transportExpanded = false
                                        updateEntry(entry.copy(config = entry.config.copy(transport = value)))
                                    })
                                }
                            }
                        }
                        NativeFormDivider()
                        NativeFormToggleRow("启用服务器", entry.config.enabled, { updateEntry(entry.copy(config = entry.config.copy(enabled = it))) })
                        NativeFormDivider()
                        NativeFormToggleRow("仅管理员可调用", entry.config.requireAdmin, { updateEntry(entry.copy(config = entry.config.copy(requireAdmin = it))) })
                        NativeFormDivider()
                        NativeFormInputRow(
                            "超时时间（秒）",
                            entry.config.timeout.toString(),
                            { updateEntry(entry.copy(config = entry.config.copy(timeout = maxOf(1, it.toIntOrNull() ?: 30)))) },
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                        )
                        NativeFormDivider()
                        NativeFormInputRow("工具名前缀", entry.config.toolPrefix.orEmpty(), { updateEntry(entry.copy(config = entry.config.copy(toolPrefix = it))) }, placeholder = "可选")
                        NativeFormDivider()
                        NativeFormInputRow("说明", entry.config.description.orEmpty(), { updateEntry(entry.copy(config = entry.config.copy(description = it))) }, placeholder = "可选")
                        if (entry.config.transport == "stdio") {
                            NativeFormDivider()
                            NativeFormInputRow("启动命令", entry.config.command.orEmpty(), { updateEntry(entry.copy(config = entry.config.copy(command = it))) }, placeholder = "npx")
                            NativeFormDivider()
                            NativeFormMultilineRow("启动参数（每行一个）", entry.argsText, { updateEntry(entry.copy(argsText = it)) })
                            NativeFormDivider()
                            NativeFormMultilineRow("环境变量（KEY=VALUE）", entry.envText, { updateEntry(entry.copy(envText = it)) })
                        } else {
                            NativeFormDivider()
                            NativeFormInputRow("服务地址", entry.config.url.orEmpty(), { updateEntry(entry.copy(config = entry.config.copy(url = it))) }, placeholder = "http://127.0.0.1:3001/api/v1/mcp")
                            NativeFormDivider()
                            NativeFormMultilineRow("请求头（KEY=VALUE）", entry.headersText, { updateEntry(entry.copy(headersText = it)) })
                        }
                        testStates[id]?.takeIf { it.message.isNotEmpty() }?.let { feedback ->
                            NativeFormDivider()
                            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(feedback.message, color = if (feedback.success) colors.success else colors.danger, fontSize = 12.5.sp)
                                if (feedback.tools.isNotEmpty()) {
                                    Text("工具：" + feedback.tools.joinToString("、") { it.agentToolName }, color = colors.textSecondary, fontSize = 11.5.sp)
                                }
                            }
                        }
                        NativeFormDivider()
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            TextButton(
                                onClick = {
                                    val payload = entry.toPayload()
                                    testStates[id] = McpTestFeedback(loading = true)
                                    scope.launch {
                                        repository.testAgentMcpServer(owner, payload).fold(
                                            onSuccess = { res ->
                                                testStates[id] = McpTestFeedback(
                                                    loading = false,
                                                    success = true,
                                                    message = res.message?.takeIf { it.isNotBlank() } ?: "连接成功，发现 ${res.tools.size} 个工具",
                                                    tools = res.tools,
                                                )
                                            },
                                            onFailure = { err ->
                                                testStates[id] = McpTestFeedback(
                                                    loading = false,
                                                    success = false,
                                                    message = err.message ?: "MCP 连接测试失败",
                                                )
                                            },
                                        )
                                    }
                                },
                                enabled = testStates[id]?.loading != true,
                            ) {
                                Text(if (testStates[id]?.loading == true) "测试中" else "测试连接")
                            }
                            Spacer(modifier = Modifier.width(8.dp))
                            Spacer(modifier = Modifier.weight(1f))
                            TextButton(onClick = {
                                entries = entries.filterNot { it.config.id == id }
                                testStates.remove(id)
                            }) {
                                Text("删除", color = colors.danger)
                            }
                        }
                    }
                }
            }
        }
    }
}
