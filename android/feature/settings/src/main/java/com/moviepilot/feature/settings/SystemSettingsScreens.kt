package com.moviepilot.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.outlined.PersonAdd
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalAppearanceStore
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeFormDivider
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeFormMultilineRow
import com.moviepilot.designsystem.NativeFormToggleRow
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.feature.subscribe.SubscribeEditorSheet
import com.moviepilot.pluginhost.runtime.AndroidAgentPetManager
import com.moviepilot.designsystem.NativeNetworkEntityLogo
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.rustbridge.AdminStorageConfigDto
import com.moviepilot.rustbridge.AgentMcpServerConfig
import com.moviepilot.rustbridge.ChannelAuthRecordDto
import com.moviepilot.rustbridge.ChannelBindingCodeDto
import com.moviepilot.rustbridge.DanmakuConfigDto
import com.moviepilot.rustbridge.DirectoryCategory
import com.moviepilot.rustbridge.DirectoryConfigDto
import com.moviepilot.rustbridge.LlmModelInfo
import com.moviepilot.rustbridge.LlmProviderAuthSession
import com.moviepilot.rustbridge.LlmProviderInfo
import com.moviepilot.rustbridge.LlmSettingsSnapshot
import com.moviepilot.rustbridge.MediaServerAccountBindingDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.ScrapingForm
import com.moviepilot.rustbridge.ScrapingPolicy
import com.moviepilot.rustbridge.SystemField
import com.moviepilot.rustbridge.SystemPolicy
import com.moviepilot.rustbridge.DownloaderSettings
import com.moviepilot.rustbridge.DownloaderMapping
import com.moviepilot.rustbridge.MediaServerDraft
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.SiteItemDto
import com.moviepilot.rustbridge.StorageCatalogOptionDto
import com.moviepilot.rustbridge.StorageConfigDto
import com.moviepilot.rustbridge.StorageIdentity
import com.moviepilot.rustbridge.StorageInstancePayload
import com.moviepilot.rustbridge.StorageUsageDto
import com.moviepilot.rustbridge.SubscribeSearchSettingsDto
import com.moviepilot.rustbridge.ManagedUser
import com.moviepilot.rustbridge.UserForm
import com.moviepilot.rustbridge.UserFormOptions
import com.moviepilot.designsystem.NativeFormSearchBar
import org.json.JSONObject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

/** 通过管理员和普通成员分组进入同一张新增或编辑表单，当前账号和管理员不提供删除。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun UsersManagementScreen(
    repository: MoviePilotRepository,
    currentUserName: String,
    onBack: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val owner by repository.globalSearchSession.collectAsState()
    val session by repository.session.collectAsState()
    val currentId = (session as? SessionState.Authenticated)?.identity?.id ?: 0
    var users by remember(owner) { mutableStateOf<List<ManagedUser>>(emptyList()) }
    var query by remember(owner) { mutableStateOf("") }
    var loading by remember(owner) { mutableStateOf(true) }
    var failed by remember(owner) { mutableStateOf(false) }
    var editing by remember(owner) { mutableStateOf<ManagedUser?>(null) }
    var showEditor by remember(owner) { mutableStateOf(false) }
    var confirmDeleteUser by remember(owner) { mutableStateOf<ManagedUser?>(null) }
    var refresh by remember(owner) { mutableStateOf(0) }

    LaunchedEffect(owner, refresh) {
        loading = true
        val result = repository.fetchManagedUsers(owner)
        users = result.getOrDefault(emptyList())
        failed = result.isFailure
        loading = false
    }
    val matches = remember(users, query) {
        users.filter { user ->
            val term = query.trim()
            user.identity.name.contains(term, true) || user.identity.email.contains(term, true) ||
                user.profile("nickname").contains(term, true)
        }
    }
    val (admins, members) = matches.partition { it.identity.isSuperuser }
    val openEditor: (ManagedUser?) -> Unit = { editing = it; showEditor = true }

    ExpressiveTintedScaffold(
        title = if (loading) "用户管理" else "用户管理 (${users.size})",
        subtitle = "账号角色、权限分配与安全管理",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Outlined.PersonAdd,
                contentDescription = "新增用户",
                onClick = { openEditor(null) },
            )
        },
    ) {
        if (loading) {
            NativeCardListSkeleton(
                style = SkeletonCardStyle.IconRow,
                count = 4,
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = 14.dp,
                    bottom = bottomOverlayInset + 28.dp,
                ),
            )
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = 14.dp,
                    bottom = bottomOverlayInset + 28.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(18.dp),
            ) {
                if (failed) {
                    item { TextButton(onClick = { refresh++ }) { Text("用户读取失败，重新加载") } }
                } else {
                    item(key = "user_search") {
                        NativeFormSearchBar(value = query, onValueChange = { query = it }, placeholder = "搜索用户名、昵称或邮箱")
                    }
                    if (matches.isEmpty()) {
                        item { Text(if (users.isEmpty()) "暂无用户" else "没有匹配的用户", color = colors.textSecondary) }
                    }
                }
                if (admins.isNotEmpty()) {
                    item(key = "users_admins") {
                        UserGroupSection(
                            header = "管理员 (${admins.size})",
                            users = admins,
                            currentUserName = currentUserName,
                            currentId = currentId,
                            onEdit = openEditor,
                            onRequestDelete = { confirmDeleteUser = it },
                        )
                    }
                }
                if (members.isNotEmpty()) {
                    item(key = "users_members") {
                        UserGroupSection(
                            header = "普通成员 (${members.size})",
                            users = members,
                            currentUserName = currentUserName,
                            currentId = currentId,
                            onEdit = openEditor,
                            onRequestDelete = { confirmDeleteUser = it },
                        )
                    }
                }
            }
        }
    }

    if (showEditor) {
        androidx.compose.runtime.key(owner, editing) {
            UserEditorSheet(repository, owner, editing, editing?.isCurrent(currentId, currentUserName) == true, onDismiss = { showEditor = false }) { message ->
                showEditor = false
                refresh++
                scope.launch { snackbar?.showSnackbar(message) }
            }
        }
    }

    confirmDeleteUser?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDeleteUser = null },
            title = { Text("确认删除用户") },
            text = { Text("确定要永久删除账号「${target.identity.name}」吗？") },
            dismissButton = {
                TextButton(onClick = { confirmDeleteUser = null }) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val deleting = target
                        val deleteOwner = owner
                        confirmDeleteUser = null
                        scope.launch {
                            val (ok, msg) = repository.deleteManagedUser(deleting)
                            if (!repository.isGlobalSearchSessionCurrent(deleteOwner)) return@launch
                            if (ok) refresh++
                            snackbar?.showSnackbar(msg)
                        }
                    },
                ) {
                    Text("确认删除", color = colors.danger)
                }
            },
        )
    }
}

/** 共用分组输入行和半屏容器，写入失败保留资料和权限，清除两次密码输入。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun UserEditorSheet(
    repository: MoviePilotRepository,
    owner: Any,
    original: ManagedUser?,
    isCurrent: Boolean,
    onDismiss: () -> Unit,
    onSaved: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    val music by repository.musicEnabled.collectAsState()
    val search by repository.resourceSearchEnabled.collectAsState()
    val creating = original == null
    var name by remember { mutableStateOf(original?.identity?.name.orEmpty()) }
    var email by remember { mutableStateOf(original?.identity?.email.orEmpty()) }
    var password by remember { mutableStateOf("") }
    var confirmation by remember { mutableStateOf("") }
    var active by remember { mutableStateOf(original?.identity?.isActive ?: true) }
    var superuser by remember { mutableStateOf(original?.identity?.isSuperuser ?: false) }
    val profile = remember { mutableStateMapOf<String, String>() }
    val permissions = remember { mutableStateMapOf<String, Boolean>() }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    /** 未改动选项直接读取原始记录，缺省功能按 Web 默认勾选。 */
    fun checked(key: String) = permissions[key] ?: original?.permission(key) ?: (key != "manage")

    NativeGlassSheet(onDismissRequest = { if (!saving) onDismiss() }) {
        Column(
            modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text(if (creating) "新增用户" else "编辑用户", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            NativeFormSection(title = "账号资料") {
                NativeFormInputRow("用户名", name, { name = it }, placeholder = "必填", enabled = !saving)
                NativeFormDivider()
                NativeFormInputRow("昵称", profile["nickname"] ?: original?.profile("nickname").orEmpty(),
                    { profile["nickname"] = it }, placeholder = "可选", enabled = !saving)
                NativeFormDivider()
                NativeFormInputRow("邮箱", email, { email = it }, placeholder = "可选", enabled = !saving)
                NativeFormDivider()
                NativeFormInputRow(if (creating) "密码" else "重置密码", password, { password = it },
                    placeholder = if (creating) "输入初始密码" else "留空不修改", isPassword = true, enabled = !saving)
                if (creating || password.isNotEmpty() || confirmation.isNotEmpty()) {
                    NativeFormDivider()
                    NativeFormInputRow("确认密码", confirmation, { confirmation = it }, isPassword = true, enabled = !saving,
                        errorText = if (confirmation.isNotEmpty() && password != confirmation) "两次密码不一致" else null)
                }
            }
            if (!isCurrent) {
                NativeFormSection(title = "状态与角色") {
                    NativeFormToggleRow("启用账号", active, { active = it }, enabled = !saving)
                    NativeFormDivider()
                    NativeFormToggleRow("超级管理员", superuser, { superuser = it }, enabled = !saving)
                }
            }
            NativeFormSection(title = "渠道用户标识") {
                UserFormOptions.channels.entries.forEachIndexed { index, (key, label) ->
                    if (index > 0) NativeFormDivider()
                    NativeFormInputRow(label, profile[key] ?: original?.profile(key).orEmpty(), { profile[key] = it },
                        placeholder = "可选", enabled = !saving)
                }
            }
            if (!isCurrent && !superuser) {
                for ((category, label) in UserFormOptions.categories) {
                    if (category == "search" && !search) continue
                    val features = UserFormOptions.features.filterKeys {
                        it.startsWith(category + ".") && (music || it != "subscribe.music")
                    }
                    val enabled = checked(category)
                    NativeFormSection(title = label + "权限") {
                        NativeFormToggleRow("启用" + label, enabled, { permissions[category] = it }, enabled = !saving)
                        if (enabled) {
                            for ((key, title) in features) {
                                NativeFormDivider()
                                NativeFormToggleRow(title, checked(key), { permissions[key] = it }, enabled = !saving)
                            }
                            if (features.size > 1) {
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                                    TextButton(enabled = !saving, onClick = { features.keys.forEach { permissions[it] = true } }) { Text("全选") }
                                    TextButton(enabled = !saving, onClick = { features.keys.forEach { permissions[it] = false } }) { Text("清空") }
                                }
                            }
                        }
                    }
                }
            }
            error?.let { Text(it, color = colors.danger) }
            Button(
                enabled = !saving && name.isNotBlank() && (!creating || password.isNotBlank()) && password == confirmation,
                onClick = {
                    if (!saving) {
                        saving = true
                        error = null
                        val draft = UserForm(original, name, email, active, superuser, profile.toMap(), permissions.toMap())
                        scope.launch {
                            try {
                                val (ok, message) = repository.saveManagedUser(owner, draft, password)
                                if (repository.isGlobalSearchSessionCurrent(owner)) {
                                    if (ok) onSaved(message) else error = message
                                }
                            } finally {
                                password = ""
                                confirmation = ""
                                saving = false
                            }
                        }
                    }
                },
                colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                shape = CircleShape,
                modifier = Modifier.fillMaxWidth().height(48.dp),
            ) { Text(if (saving) "保存中…" else "保存", fontWeight = FontWeight.Bold) }
            Spacer(Modifier.height(16.dp))
        }
    }
}

/** 整行进入编辑页，仅其他普通成员显示删除操作。 */
@Composable
private fun UserGroupSection(
    header: String,
    users: List<ManagedUser>,
    currentUserName: String,
    currentId: Int,
    onEdit: (ManagedUser) -> Unit,
    onRequestDelete: (ManagedUser) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(header, color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
        CinematicPanel(padding = 0.dp, showsShadow = false) {
            Column {
                users.forEachIndexed { idx, record ->
                    val user = record.identity
                    val isCurrent = record.isCurrent(currentId, currentUserName)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(onClickLabel = "编辑用户") { onEdit(record) }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        NativeNetworkEntityLogo(
                            imageUrl = user.avatar,
                            kind = "avatar",
                            value = user.name,
                            size = 44.dp,
                            cornerRadius = 22.dp,
                        )
                        Spacer(Modifier.width(12.dp))
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(user.name, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                if (isCurrent) {
                                    NativeAdaptiveBadge("当前", tint = colors.info)
                                }
                                if (user.isOtp) {
                                    NativeAdaptiveBadge("2FA", tint = colors.brand)
                                }
                            }
                            if (record.profile("nickname").isNotBlank()) {
                                Text(record.profile("nickname"), color = colors.textSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            if (user.email.isNotBlank()) {
                                Text(user.email, color = colors.textSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        NativeAdaptiveBadge(
                            if (user.isActive) "正常" else "停用",
                            tint = if (user.isActive) colors.success else colors.danger,
                        )
                        if (!isCurrent && !user.isSuperuser && user.id > 0) {
                            Spacer(Modifier.width(4.dp))
                            IconButton(
                                onClick = { onRequestDelete(record) },
                                modifier = Modifier.size(34.dp),
                            ) {
                                Icon(
                                    Icons.Rounded.Delete,
                                    contentDescription = "删除用户 ${user.name}",
                                    tint = colors.danger,
                                    modifier = Modifier.size(18.dp),
                                )
                            }
                        }
                    }
                    if (idx < users.lastIndex) {
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(start = 72.dp))
                    }
                }
            }
        }
    }
}

/** 收口到「智能助手」设置页的服务端配置分组。 */
private val ASSISTANT_SYSTEM_GROUPS = setOf("智能助手", "模型与音频")

/** 高级设置中需要多行输入区的长文本参数键，其余单行参数统一右对齐放置在行尾。 */
private val SYSTEM_MULTILINE_FIELD_KEYS = setOf(
    "DOH_RESOLVERS",
    "DOH_DOMAINS",
    "AI_RECOMMEND_USER_PREFERENCE",
    "LLM_USER_AGENT",
    "LOG_FILE_FORMAT",
    "PLUGIN_LOCAL_REPO_PATHS",
)

/** 高级配置按所属实例隔离，切换账号或离开页面立即丢弃含私密字段的草稿；智能助手与模型音频配置统一收口于「智能助手」设置页。 */
@Composable
fun SystemSettingsScreen(repository: MoviePilotRepository, onBack: () -> Unit) {
    SystemEnvSettingsScaffold(
        repository = repository,
        title = "高级系统设置",
        isAdmin = true,
        assistantOnly = false,
        canShowFloatingAssistant = false,
        onBack = onBack,
    )
}

/** 原生智能助手设置页：整合客户端悬浮智能助手开关与服务端智能助手、模型及音频参数。 */
@Composable
fun AssistantSettingsScreen(
    repository: MoviePilotRepository,
    isAdmin: Boolean,
    canShowFloatingAssistant: Boolean,
    onBack: () -> Unit,
) {
    SystemEnvSettingsScaffold(
        repository = repository,
        title = "智能助手",
        isAdmin = isAdmin,
        assistantOnly = true,
        canShowFloatingAssistant = canShowFloatingAssistant,
        onBack = onBack,
    )
}

/** 共享系统环境变量设置脚手架，按作用域分别承载高级系统设置与智能助手设置。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SystemEnvSettingsScaffold(
    repository: MoviePilotRepository,
    title: String,
    isAdmin: Boolean,
    assistantOnly: Boolean,
    canShowFloatingAssistant: Boolean,
    onBack: () -> Unit,
) {
    val owner by repository.globalSearchSession.collectAsState()
    val search by repository.resourceSearchEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val appearance = LocalAppearanceStore.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottom = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    var policy by remember(owner, assistantOnly) { mutableStateOf<SystemPolicy?>(null) }
    var draft by remember(owner, assistantOnly) { mutableStateOf<Map<String, String>>(emptyMap()) }
    var notice by remember(owner, assistantOnly) { mutableStateOf("") }
    var saving by remember(owner, assistantOnly) { mutableStateOf(false) }
    var loading by remember(owner, assistantOnly) { mutableStateOf(isAdmin) }
    var attempt by remember(owner, assistantOnly) { mutableStateOf(0) }
    // 智能助手增强状态：供应商目录、模型目录、OAuth 授权、可用性测试与 MCP 服务器。
    var llmProviders by remember(owner, assistantOnly) { mutableStateOf<List<LlmProviderInfo>>(emptyList()) }
    var llmModels by remember(owner, assistantOnly) { mutableStateOf<List<LlmModelInfo>>(emptyList()) }
    var loadingLlmProviders by remember(owner, assistantOnly) { mutableStateOf(false) }
    var loadingLlmModels by remember(owner, assistantOnly) { mutableStateOf(false) }
    var llmModelsError by remember(owner, assistantOnly) { mutableStateOf("") }
    var llmModelRequestId by remember(owner, assistantOnly) { mutableIntStateOf(0) }
    var activeAuthSession by remember(owner, assistantOnly) { mutableStateOf<LlmProviderAuthSession?>(null) }
    var authBusy by remember(owner, assistantOnly) { mutableStateOf(false) }
    var confirmDisconnectAuth by remember(owner, assistantOnly) { mutableStateOf(false) }
    var showModelPicker by remember(owner, assistantOnly) { mutableStateOf(false) }
    var testingLlm by remember(owner, assistantOnly) { mutableStateOf(false) }
    var llmTestRequestId by remember(owner, assistantOnly) { mutableIntStateOf(0) }
    var llmTestMessage by remember(owner, assistantOnly) { mutableStateOf("") }
    var llmTestError by remember(owner, assistantOnly) { mutableStateOf(false) }
    var mcpServers by remember(owner, assistantOnly) { mutableStateOf<List<AgentMcpServerConfig>>(emptyList()) }
    var loadingMcp by remember(owner, assistantOnly) { mutableStateOf(false) }
    var showMcpSheet by remember(owner, assistantOnly) { mutableStateOf(false) }

    val selectedProvider = llmProviders.firstOrNull { it.id == draft["LLM_PROVIDER"].orEmpty().trim() }
    val selectedModel = llmModels.firstOrNull { it.id == draft["LLM_MODEL"].orEmpty().trim() }
    val showsBaseUrlField = !assistantOnly || (selectedProvider?.showsBaseUrlField ?: true)
    val showsApiKeyField = !assistantOnly || (selectedProvider?.supportsApiKey ?: true)
    val showsApiProtocolField = !assistantOnly || LlmSettingsSnapshot.showsApiProtocolField(selectedProvider, selectedModel)
    val supportsBuiltinWebSearch = selectedModel?.builtinWebSearchCapability != null
    val canRefreshModels = LlmSettingsSnapshot.canRefreshModels(selectedProvider, draft)
    val canTestLlm = LlmSettingsSnapshot.fromDraft(draft).canTest(selectedProvider?.authStatus?.connected == true) && !saving && !testingLlm

    fun updateDraftField(key: String, value: String) {
        draft = draft + (key to value)
        notice = ""
        if (key in setOf("LLM_PROVIDER", "LLM_API_KEY", "LLM_BASE_URL", "LLM_BASE_URL_PRESET", "LLM_USE_PROXY", "LLM_USER_AGENT")) {
            llmModelRequestId++
            loadingLlmModels = false
        }
        if (key.startsWith("LLM_") || key == "AI_AGENT_ENABLE") {
            llmTestRequestId++
            testingLlm = false
            llmTestMessage = ""
        }
    }

    suspend fun loadProviders(preserveBaseUrl: Boolean) {
        loadingLlmProviders = true
        try {
            repository.listLlmProviders(owner).onSuccess { providers ->
                llmProviders = providers
                val provider = providers.firstOrNull { it.id == draft["LLM_PROVIDER"].orEmpty().trim() }
                if (provider != null) {
                    val currentUrl = draft["LLM_BASE_URL"].orEmpty().trim()
                    if (!preserveBaseUrl || (currentUrl.isEmpty() && provider.defaultBaseUrl.isNotEmpty())) {
                        draft = draft + ("LLM_BASE_URL" to provider.defaultBaseUrl)
                    }
                    if (draft["LLM_BASE_URL_PRESET"].orEmpty().trim().isEmpty()) {
                        val matched = LlmSettingsSnapshot.matchingPresetId(provider, draft["LLM_BASE_URL"].orEmpty())
                        val presetId = matched.ifEmpty { provider.baseUrlPresets.firstOrNull()?.id.orEmpty() }
                        if (presetId.isNotEmpty() && "LLM_BASE_URL_PRESET" in draft) {
                            draft = draft + ("LLM_BASE_URL_PRESET" to presetId)
                        }
                    }
                }
            }
        } finally {
            loadingLlmProviders = false
        }
    }

    suspend fun loadModels(forceRefresh: Boolean) {
        val provider = selectedProvider ?: return
        val requestId = ++llmModelRequestId
        loadingLlmModels = true
        llmModelsError = ""
        try {
            repository.listLlmModels(owner, provider.id, draft, forceRefresh).fold(
                onSuccess = { payload ->
                    if (requestId != llmModelRequestId) return@fold
                    llmModels = payload.models
                    payload.authStatus?.let { status ->
                        llmProviders = llmProviders.map {
                            if (it.id == provider.id) it.copy(authStatus = status) else it
                        }
                    }
                    val currentModel = draft["LLM_MODEL"].orEmpty().trim()
                    val matched = payload.models.firstOrNull { it.id == currentModel } ?: payload.models.firstOrNull()
                    if (matched != null) {
                        var next = draft
                        if (matched.id != currentModel) next = next + ("LLM_MODEL" to matched.id)
                        if (matched.contextTokensK != null && "LLM_MAX_CONTEXT_TOKENS" in next) {
                            next = next + ("LLM_MAX_CONTEXT_TOKENS" to matched.contextTokensK.toString())
                        }
                        draft = next
                    }
                },
                onFailure = { err ->
                    if (requestId == llmModelRequestId) {
                        llmModelsError = err.message ?: "获取模型列表失败"
                    }
                },
            )
        } finally {
            if (requestId == llmModelRequestId) loadingLlmModels = false
        }
    }

    fun selectProvider(provider: LlmProviderInfo) {
        updateDraftField("LLM_PROVIDER", provider.id)
        val next = draft.toMutableMap()
        next["LLM_PROVIDER"] = provider.id
        if ("LLM_BASE_URL" in next) next["LLM_BASE_URL"] = provider.defaultBaseUrl
        if ("LLM_BASE_URL_PRESET" in next) next["LLM_BASE_URL_PRESET"] = provider.baseUrlPresets.firstOrNull()?.id.orEmpty()
        if ("LLM_API_KEY" in next) next["LLM_API_KEY"] = ""
        if ("LLM_MODEL" in next) next["LLM_MODEL"] = ""
        if ("LLM_MAX_CONTEXT_TOKENS" in next) next["LLM_MAX_CONTEXT_TOKENS"] = "128"
        if ("LLM_API_PROTOCOL" in next) next["LLM_API_PROTOCOL"] = "auto"
        draft = next
        llmModels = emptyList()
        llmModelsError = ""
        if (LlmSettingsSnapshot.canRefreshModels(provider, next)) {
            scope.launch { loadModels(forceRefresh = false) }
        }
    }

    LaunchedEffect(owner, attempt, isAdmin, assistantOnly) {
        if (!isAdmin) {
            loading = false
            return@LaunchedEffect
        }
        loading = true
        notice = ""
        repository.readSystemPolicy(owner).fold(
            onSuccess = {
                policy = it
                draft = it.initial
                if (assistantOnly) {
                    AndroidAgentPetManager.refresh(repository)
                    loadProviders(preserveBaseUrl = true)
                    loadingMcp = true
                    repository.fetchAgentMcpServers(owner).onSuccess { servers -> mcpServers = servers }
                    loadingMcp = false
                }
            },
            onFailure = { notice = if (assistantOnly) "无法读取智能助手设置，请重试" else "无法读取高级设置，请重试" },
        )
        loading = false
    }
    val snapshot = policy
    val visible = snapshot?.fields.orEmpty().filter { field ->
        val matchesScope = if (assistantOnly) {
            field.group in ASSISTANT_SYSTEM_GROUPS
        } else {
            field.group !in ASSISTANT_SYSTEM_GROUPS
        }
        if (!matchesScope || !field.visible(draft, search)) return@filter false
        if (assistantOnly) {
            when (field.key) {
                "LLM_BASE_URL_PRESET" -> return@filter false
                "LLM_BASE_URL", "LLM_USER_AGENT" -> return@filter showsBaseUrlField
                "LLM_API_KEY" -> return@filter showsApiKeyField
                "LLM_API_PROTOCOL" -> return@filter showsApiProtocolField
                "AI_AGENT_PET" -> if (draft["AI_AGENT_HIDE_ENTRY"] == "true") return@filter false
            }
        }
        true
    }
    val changed = isAdmin && snapshot != null && (
        visible.any { draft[it.key] != snapshot.initial[it.key] } ||
            (assistantOnly && draft["LLM_BASE_URL_PRESET"] != snapshot.initial["LLM_BASE_URL_PRESET"])
        )
    ExpressiveTintedScaffold(
        title = title,
        onBack = onBack,
        actions = {
            if (isAdmin) {
                Surface(onClick = {
                    if (snapshot != null && changed && !saving) {
                        saving = true
                        scope.launch {
                            try {
                                repository.saveSystemPolicy(snapshot, draft).fold(
                                    onSuccess = {
                                        policy = it
                                        draft = it.initial
                                        notice = if (assistantOnly) "智能助手设置已保存" else "系统设置已保存"
                                        if (assistantOnly) {
                                            AndroidAgentPetManager.refresh(repository)
                                        }
                                    },
                                    onFailure = { notice = "未能保存全部设置，请检查输入和服务端变化后重试" },
                                )
                            } finally { saving = false }
                        }
                    }
                }, enabled = changed && !saving, shape = CircleShape, color = colors.accent, contentColor = colors.primaryButtonFg) {
                    Text(if (saving) "保存中" else "保存", modifier = Modifier.padding(horizontal = 16.dp, vertical = 9.dp))
                }
            }
        },
    ) {
        Column(Modifier.fillMaxSize()) {
            if (notice.isNotEmpty()) Text(notice, color = colors.textPrimary, modifier = Modifier.padding(horizontal = margin))
            if (isAdmin && loading) LinearProgressIndicator(Modifier.fillMaxWidth())
            LazyColumn(
                contentPadding = PaddingValues(start = margin, end = margin, top = 10.dp, bottom = bottom + 24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                if (assistantOnly && canShowFloatingAssistant) {
                    item(key = "assistant-floating-entry") {
                        NativeFormSection(title = "悬浮入口") {
                            NativeFormToggleRow(
                                label = "悬浮智能助手",
                                checked = appearance.showAgentMascot,
                                onCheckedChange = { enabled ->
                                    if (AndroidAgentPetManager.canShowFloatingAssistant) {
                                        appearance.updateShowAgentMascot(enabled)
                                    }
                                },
                            )
                        }
                    }
                } else if (assistantOnly && !isAdmin) {
                    item(key = "assistant-floating-unavailable") {
                        NativeFormSection {
                            Text(
                                "服务端当前未开启悬浮智能助手入口。",
                                color = colors.textSecondary,
                                fontSize = 13.5.sp,
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
                            )
                        }
                    }
                }
                if (isAdmin && !loading && snapshot == null) {
                    item(key = "system-settings-retry") {
                        TextButton(onClick = { attempt++ }) { Text("重试") }
                    }
                }
                if (isAdmin && snapshot != null) {
                    visible.groupBy { it.group }.forEach { (name, fields) ->
                        item(key = name) {
                            NativeFormSection(title = name) {
                                fields.forEachIndexed { index, field ->
                                    androidx.compose.runtime.key(field.key) {
                                        if (index > 0) NativeFormDivider()
                                        val value = draft.getValue(field.key)
                                        val edit: (String) -> Unit = { updateDraftField(field.key, it) }
                                        when {
                                            assistantOnly && field.key == "LLM_PROVIDER" && llmProviders.isNotEmpty() -> {
                                                val options = llmProviders.associate {
                                                    it.id to if (it.authStatus.connected) "${it.name} · 已连接" else it.name
                                                }
                                                SubscriptionChoice(field.title, value, options, !saving) { nextId ->
                                                    llmProviders.firstOrNull { it.id == nextId }?.let(::selectProvider)
                                                }
                                            }
                                            assistantOnly && field.key == "LLM_BASE_URL" -> {
                                                val presets = selectedProvider?.baseUrlPresets.orEmpty()
                                                Column(modifier = Modifier.fillMaxWidth()) {
                                                    if (presets.isNotEmpty()) {
                                                        var presetExpanded by remember { mutableStateOf(false) }
                                                        Row(
                                                            modifier = Modifier
                                                                .fillMaxWidth()
                                                                .padding(horizontal = 16.dp, vertical = 10.dp),
                                                            verticalAlignment = Alignment.CenterVertically,
                                                        ) {
                                                            Text("预设地址", color = colors.textSecondary, fontSize = 12.5.sp, modifier = Modifier.weight(1f))
                                                            Box {
                                                                OutlinedButton(onClick = { presetExpanded = true }, enabled = !saving) {
                                                                    val activeLabel = presets.firstOrNull { it.id == draft["LLM_BASE_URL_PRESET"] }?.label ?: "选择预设"
                                                                    Text(activeLabel, fontSize = 12.sp)
                                                                }
                                                                DropdownMenu(expanded = presetExpanded, onDismissRequest = { presetExpanded = false }) {
                                                                    presets.forEach { preset ->
                                                                        DropdownMenuItem(
                                                                            text = { Text("${preset.label} · ${preset.value}") },
                                                                            onClick = {
                                                                                presetExpanded = false
                                                                                updateDraftField("LLM_BASE_URL_PRESET", preset.id)
                                                                                updateDraftField("LLM_BASE_URL", preset.value)
                                                                            },
                                                                        )
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                    NativeFormInputRow(
                                                        label = field.title,
                                                        value = value,
                                                        onValueChange = { nextUrl ->
                                                            updateDraftField("LLM_BASE_URL", nextUrl)
                                                            val matched = LlmSettingsSnapshot.matchingPresetId(selectedProvider, nextUrl)
                                                            if ("LLM_BASE_URL_PRESET" in draft) {
                                                                draft = draft + ("LLM_BASE_URL_PRESET" to matched)
                                                            }
                                                        },
                                                        placeholder = selectedProvider?.defaultBaseUrl?.takeIf { it.isNotEmpty() } ?: "请输入 LLM API 基础 URL",
                                                        enabled = !saving,
                                                    )
                                                }
                                            }
                                            assistantOnly && field.key == "LLM_MODEL" -> {
                                                Column(modifier = Modifier.fillMaxWidth()) {
                                                    NativeFormInputRow(
                                                        label = field.title,
                                                        value = value,
                                                        onValueChange = edit,
                                                        placeholder = "请输入或选择模型",
                                                        enabled = !saving,
                                                    )
                                                    Row(
                                                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
                                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                                        verticalAlignment = Alignment.CenterVertically,
                                                    ) {
                                                        OutlinedButton(
                                                            onClick = {
                                                                showModelPicker = true
                                                                if (llmModels.isEmpty() && canRefreshModels) {
                                                                    scope.launch { loadModels(forceRefresh = false) }
                                                                }
                                                            },
                                                            enabled = !saving,
                                                        ) { Text("选择模型", fontSize = 12.sp) }
                                                        OutlinedButton(
                                                            onClick = { scope.launch { loadModels(forceRefresh = true) } },
                                                            enabled = canRefreshModels && !loadingLlmModels && !saving,
                                                        ) { Text(if (loadingLlmModels) "刷新中" else "刷新模型", fontSize = 12.sp) }
                                                    }
                                                    selectedModel?.contextTokensK?.let { ctx ->
                                                        Text(
                                                            "已根据模型目录自动回填最大上下文为 ${ctx}K，来源：${selectedModel.source ?: "models.dev"}",
                                                            color = colors.textSecondary,
                                                            fontSize = 11.5.sp,
                                                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                                                        )
                                                    }
                                                    if (llmModelsError.isNotEmpty()) {
                                                        Text(
                                                            llmModelsError,
                                                            color = colors.danger,
                                                            fontSize = 11.5.sp,
                                                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                                                        )
                                                    }
                                                }
                                            }
                                            assistantOnly && field.key == "LLM_API_KEY" -> {
                                                Column(modifier = Modifier.fillMaxWidth()) {
                                                    NativeFormInputRow(
                                                        label = selectedProvider?.apiKeyLabel ?: field.title,
                                                        value = value,
                                                        onValueChange = edit,
                                                        placeholder = "未设置",
                                                        enabled = !saving,
                                                        isPassword = true,
                                                    )
                                                    selectedProvider?.apiKeyHint?.takeIf { it.isNotBlank() }?.let { hint ->
                                                        Text(
                                                            hint,
                                                            color = colors.textSecondary,
                                                            fontSize = 11.5.sp,
                                                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                                                        )
                                                    }
                                                }
                                            }
                                            assistantOnly && field.key == "AI_AGENT_PET" -> {
                                                val petOptions = buildMap {
                                                    put("", "内置机器人")
                                                    AndroidAgentPetManager.declarations.forEach { pet ->
                                                        put(pet.id, pet.name)
                                                    }
                                                }
                                                SubscriptionChoice("默认助手形象", value, petOptions, !saving, onChoose = edit)
                                            }
                                            assistantOnly && field.key == "LLM_WEB_SEARCH_MODE" && field.options.isNotEmpty() -> {
                                                var expanded by remember { mutableStateOf(false) }
                                                Box {
                                                    SimpleSettingRow(field.title, field.options[value] ?: value) {
                                                        if (!saving) expanded = true
                                                    }
                                                    DropdownMenu(expanded = expanded && !saving, onDismissRequest = { expanded = false }) {
                                                        field.options.forEach { (optKey, optLabel) ->
                                                            val disabled = optKey == "builtin" && !supportsBuiltinWebSearch
                                                            DropdownMenuItem(
                                                                text = { Text(if (disabled) "$optLabel（当前模型不支持）" else optLabel) },
                                                                enabled = !disabled,
                                                                onClick = {
                                                                    expanded = false
                                                                    edit(optKey)
                                                                },
                                                            )
                                                        }
                                                    }
                                                }
                                            }
                                            field.kind == "toggle" -> NativeFormToggleRow(field.title, value == "true",
                                                { edit(it.toString()) }, enabled = !saving)
                                            field.options.isNotEmpty() -> SubscriptionChoice(field.title, value, field.options,
                                                !saving, onChoose = edit)
                                            field.kind == "list" || field.key in SYSTEM_MULTILINE_FIELD_KEYS ->
                                                NativeFormMultilineRow(field.title, value, edit, placeholder = "未设置", enabled = !saving)
                                            else -> NativeFormInputRow(
                                                field.title,
                                                value,
                                                edit,
                                                placeholder = "未设置",
                                                enabled = !saving,
                                                isPassword = field.kind == "secret",
                                                keyboardOptions = when (field.kind) {
                                                    "integer" -> KeyboardOptions(keyboardType = KeyboardType.Number)
                                                    "decimal" -> KeyboardOptions(keyboardType = KeyboardType.Decimal)
                                                    else -> KeyboardOptions.Default
                                                },
                                            )
                                        }
                                        if (assistantOnly && field.key == "LLM_PROVIDER" && selectedProvider != null && selectedProvider.oauthMethods.isNotEmpty()) {
                                            NativeFormDivider()
                                            Column(
                                                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                                                verticalArrangement = Arrangement.spacedBy(8.dp),
                                            ) {
                                                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                                                    Text("提供商授权", color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                                                    Text(
                                                        if (selectedProvider.authStatus.connected) {
                                                            "已连接：${selectedProvider.authStatus.label ?: selectedProvider.name}"
                                                        } else "未授权",
                                                        color = if (selectedProvider.authStatus.connected) colors.success else colors.textSecondary,
                                                        fontSize = 12.sp,
                                                    )
                                                }
                                                selectedProvider.description?.takeIf { it.isNotBlank() }?.let {
                                                    Text(it, color = colors.textSecondary, fontSize = 12.sp)
                                                }
                                                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                                    selectedProvider.oauthMethods.forEach { method ->
                                                        Button(
                                                            onClick = {
                                                                if (authBusy) return@Button
                                                                authBusy = true
                                                                scope.launch {
                                                                    try {
                                                                        repository.startLlmAuth(owner, selectedProvider.id, method.id).fold(
                                                                            onSuccess = { activeAuthSession = it },
                                                                            onFailure = { notice = it.message ?: "发起授权失败" },
                                                                        )
                                                                    } finally {
                                                                        authBusy = false
                                                                    }
                                                                }
                                                            },
                                                            enabled = !authBusy,
                                                        ) { Text(method.label, fontSize = 12.5.sp) }
                                                    }
                                                    if (selectedProvider.authStatus.connected) {
                                                        OutlinedButton(
                                                            onClick = { confirmDisconnectAuth = true },
                                                            enabled = !authBusy,
                                                        ) { Text("断开授权", color = colors.danger, fontSize = 12.5.sp) }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                                if (assistantOnly && name == "模型与音频" && draft["AI_AGENT_ENABLE"] == "true") {
                                    NativeFormDivider()
                                    Column(
                                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                                        verticalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                                            Text("模型可用性测试", color = colors.textPrimary, fontSize = 14.5.sp, modifier = Modifier.weight(1f))
                                            OutlinedButton(
                                                onClick = {
                                                    if (!canTestLlm) return@OutlinedButton
                                                    val testSnap = LlmSettingsSnapshot.fromDraft(draft)
                                                    val reqId = ++llmTestRequestId
                                                    testingLlm = true
                                                    llmTestMessage = ""
                                                    scope.launch {
                                                        try {
                                                            repository.testLlmConnection(owner, testSnap).fold(
                                                                onSuccess = { res ->
                                                                    if (reqId != llmTestRequestId || LlmSettingsSnapshot.fromDraft(draft) != testSnap) return@fold
                                                                    llmTestError = false
                                                                    val parts = mutableListOf("LLM 调用测试成功")
                                                                    res.durationMs?.let { parts.add("（${it}ms）") }
                                                                    res.replyPreview?.trim()?.takeIf { it.isNotEmpty() }?.let {
                                                                        parts.add("：${it.take(40)}")
                                                                    }
                                                                    llmTestMessage = parts.joinToString("")
                                                                },
                                                                onFailure = { err ->
                                                                    if (reqId != llmTestRequestId || LlmSettingsSnapshot.fromDraft(draft) != testSnap) return@fold
                                                                    llmTestError = true
                                                                    llmTestMessage = err.message ?: "LLM 调用测试失败"
                                                                },
                                                            )
                                                        } finally {
                                                            if (reqId == llmTestRequestId) testingLlm = false
                                                        }
                                                    }
                                                },
                                                enabled = canTestLlm,
                                            ) { Text(if (testingLlm) "测试中" else "测试调用", fontSize = 12.5.sp) }
                                        }
                                        if (llmTestMessage.isNotEmpty()) {
                                            Text(
                                                llmTestMessage,
                                                color = if (llmTestError) colors.danger else colors.success,
                                                fontSize = 12.sp,
                                            )
                                        }
                                    }
                                }
                                if (assistantOnly && name == "智能助手" && draft["AI_AGENT_ENABLE"] == "true") {
                                    NativeFormDivider()
                                    val enabledCount = mcpServers.count { it.enabled }
                                    SimpleSettingRow(
                                        "外部 MCP 工具",
                                        if (loadingMcp) "读取中…" else "已配置 ${mcpServers.size} 个，启用 $enabledCount 个",
                                    ) { showMcpSheet = true }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    activeAuthSession?.let { authSession ->
        LlmProviderAuthSheet(
            repository = repository,
            owner = owner,
            providerId = draft["LLM_PROVIDER"].orEmpty().trim(),
            providerName = selectedProvider?.name ?: draft["LLM_PROVIDER"].orEmpty().trim(),
            initialSession = authSession,
            onFinished = { status ->
                scope.launch {
                    loadProviders(preserveBaseUrl = true)
                    if (status == "authorized") {
                        loadModels(forceRefresh = true)
                        notice = "提供商授权成功"
                    }
                }
            },
            onDismiss = { activeAuthSession = null },
        )
    }

    if (showModelPicker) {
        LlmModelPickerSheet(
            models = llmModels,
            selectedId = draft["LLM_MODEL"].orEmpty(),
            isLoading = loadingLlmModels,
            canRefresh = canRefreshModels,
            onRefresh = { scope.launch { loadModels(forceRefresh = true) } },
            onSelect = { modelId, modelInfo ->
                updateDraftField("LLM_MODEL", modelId)
                modelInfo?.contextTokensK?.let { ctx ->
                    if ("LLM_MAX_CONTEXT_TOKENS" in draft) {
                        draft = draft + ("LLM_MAX_CONTEXT_TOKENS" to ctx.toString())
                    }
                }
            },
            onDismiss = { showModelPicker = false },
        )
    }

    if (showMcpSheet) {
        AgentMcpSettingsSheet(
            repository = repository,
            owner = owner,
            initialServers = mcpServers,
            onSaved = { saved ->
                mcpServers = saved
                notice = "MCP 配置已保存"
            },
            onDismiss = { showMcpSheet = false },
        )
    }

    if (confirmDisconnectAuth) {
        AlertDialog(
            onDismissRequest = { confirmDisconnectAuth = false },
            title = { Text("断开授权") },
            text = { Text("确认断开当前提供商的 OAuth 授权？") },
            confirmButton = {
                TextButton(onClick = {
                    confirmDisconnectAuth = false
                    val providerId = selectedProvider?.id ?: return@TextButton
                    authBusy = true
                    scope.launch {
                        try {
                            repository.disconnectLlmAuth(owner, providerId).fold(
                                onSuccess = {
                                    loadProviders(preserveBaseUrl = true)
                                    notice = "已断开提供商授权"
                                },
                                onFailure = { notice = it.message ?: "断开授权失败" },
                            )
                        } finally {
                            authBusy = false
                        }
                    }
                }) { Text("断开授权", color = colors.danger) }
            },
            dismissButton = {
                TextButton(onClick = { confirmDisconnectAuth = false }) { Text("取消") }
            },
        )
    }
}

/** 使用标准设置行展示选项，保留服务端原值，未读取时禁用菜单。 */
@Composable
private fun SubscriptionChoice(
    title: String, value: String?, options: Map<String, String>, enabled: Boolean, suffix: String = "", onChoose: (String) -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        SimpleSettingRow(title, options[value] ?: value?.let { it + suffix } ?: "读取失败") {
            if (enabled && value != null) expanded = true
        }
        DropdownMenu(expanded = expanded && enabled, onDismissRequest = { expanded = false }) {
            options.forEach { (id, label) ->
                DropdownMenuItem(text = { Text(label) }, onClick = {
                    expanded = false
                    onChoose(id)
                })
            }
        }
    }
}

/** 订阅策略和搜索设置共用标准分组、分隔线和开关，周期只在定时搜索开启时可选。 */
@Composable
private fun SubscriptionPolicyForm(settings: SubscribeSearchSettingsDto, enabled: Boolean, update: (SubscribeSearchSettingsDto) -> Unit) {
    val policy = settings.policy
    NativeFormSection(title = "订阅与刷新") {
        SubscriptionChoice("订阅模式", policy.mode, mapOf("spider" to "自动", "rss" to "RSS 订阅"), enabled) {
            update(settings.copy(policy = policy.copy(mode = it)))
        }
        NativeFormDivider()
        SubscriptionChoice("刷新周期", policy.refreshMinutes?.toString(),
            listOf(5, 10, 20, 30, 60, 720, 1440).associate { it.toString() to "$it 分钟" }, enabled, " 分钟") {
            update(settings.copy(policy = policy.copy(refreshMinutes = it.toInt())))
        }
        NativeFormDivider()
        SubscriptionChoice("补全搜索策略", settings.strategy,
            mapOf("smart" to "智能", "full" to "全量", "single_page" to "单页"), enabled) {
            update(settings.copy(strategy = it))
        }
        NativeFormDivider()
        NativeFormToggleRow("定时搜索", policy.timedSearch == true,
            { update(settings.copy(policy = policy.copy(timedSearch = it))) },
            enabled = enabled && policy.timedSearch != null, subtitle = "洗版订阅始终使用全量搜索")
        if (policy.timedSearch == true) {
            NativeFormDivider()
            SubscriptionChoice("搜索周期", policy.searchHours?.toString(),
                listOf(24, 72, 168).associate { it.toString() to "$it 小时" }, enabled, " 小时") {
                update(settings.copy(policy = policy.copy(searchHours = it.toInt())))
            }
        }
        NativeFormDivider()
        NativeFormToggleRow("检查本地媒体库", policy.checkLibrary == true,
            { update(settings.copy(policy = policy.copy(checkLibrary = it))) }, enabled = enabled && policy.checkLibrary != null)
    }
    NativeFormSection(title = "搜索与下载") {
        NativeFormInputRow("下载标签", policy.torrentTag.orEmpty(),
            { update(settings.copy(policy = policy.copy(torrentTag = it))) }, enabled = enabled && policy.torrentTag != null)
        NativeFormDivider()
        NativeFormToggleRow("多名称搜索", policy.multipleNames == true,
            { update(settings.copy(policy = policy.copy(multipleNames = it))) }, enabled = enabled && policy.multipleNames != null)
        NativeFormDivider()
        NativeFormToggleRow("下载站点字幕", policy.downloadSubtitle == true,
            { update(settings.copy(policy = policy.copy(downloadSubtitle = it))) }, enabled = enabled && policy.downloadSubtitle != null)
    }
}

/**
 * 订阅与搜索配置页（统一使用 `ExpressiveTintedScaffold`，站点多选面板展示真实站点 Favicon 与 `logo_site` 回退）。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SubscribeSearchSettingsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()

    val settingsOwner by repository.globalSearchSession.collectAsState()
    var settings by remember(settingsOwner) { mutableStateOf(SubscribeSearchSettingsDto()) }
    var isSaving by remember { mutableStateOf(false) }
    var rulePickerTarget by remember { mutableStateOf<String?>(null) }
    var allSites by remember { mutableStateOf<List<SiteItemDto>>(emptyList()) }
    var musicSites by remember { mutableStateOf<List<SiteItemDto>?>(null) }
    var sitesLoaded by remember { mutableStateOf(false) }
    var isLoadingSites by remember { mutableStateOf(false) }
    var siteReadError by remember { mutableStateOf<String?>(null) }
    var isLoading by remember { mutableStateOf(true) }
    val siteIcons = remember { mutableStateMapOf<Int, String>() }
    var pickerTarget by remember { mutableStateOf<String?>(null) } // "rss" | "indexer" | "music" | "musicRss"
    var defaultRuleDraft by remember { mutableStateOf<com.moviepilot.rustbridge.SubscribeItemDto?>(null) }
    var isSavingDefaultRule by remember { mutableStateOf(false) }
    var savedNotice by remember { mutableStateOf<String?>(null) }
    var noticeIsError by remember { mutableStateOf(false) }
    var defaultRuleType by remember { mutableStateOf<String?>(null) }
    var isLoadingDefaultRule by remember { mutableStateOf(false) }
    var defaultRuleReadFailed by remember { mutableStateOf(false) }

    /** 站点目录失败保留未知状态与选择，重试成功后才允许打开选站面板。 */
    suspend fun loadSiteOptions() {
        isLoadingSites = true
        try {
            repository.fetchSettingSiteOptions().fold(
                onSuccess = { rows ->
                    allSites = rows
                    sitesLoaded = true
                    siteReadError = null
                    rows.forEach { site -> site.iconUrl?.let { siteIcons[site.id] = it } }
                },
                onFailure = { siteReadError = "站点目录读取失败，请重试" },
            )
            if (musicFeatureEnabled) {
                repository.fetchSettingSiteOptions(music = true).fold(
                    onSuccess = { musicSites = it },
                    onFailure = { siteReadError = "音乐站点目录读取失败，请重试" },
                )
            }
        } finally { isLoadingSites = false }
    }

    /** 重试只补齐未知字段，避免覆盖已编辑的设置。 */
    suspend fun reloadSettings() {
        isLoading = true
        try {
            val reloaded = repository.fetchSubscribeSearchSettings()
            settings = settings.mergeUnread(reloaded)
        } finally { isLoading = false }
    }

    /** 详情读取失败时保留错误与重试入口，不打开可覆盖默认值的编辑器。 */
    fun loadDefaultRule(type: String) {
        if (isLoadingDefaultRule || isSavingDefaultRule) return
        defaultRuleType = type
        isLoadingDefaultRule = true
        scope.launch {
            try {
                repository.fetchDefaultSubscribeConfig(type).fold(
                    onSuccess = { defaultRuleDraft = it; savedNotice = null; noticeIsError = false; defaultRuleReadFailed = false },
                    onFailure = { savedNotice = "${type}默认订阅规则读取失败，请重试"; noticeIsError = true; defaultRuleReadFailed = true },
                )
            } finally { isLoadingDefaultRule = false }
        }
    }

    LaunchedEffect(settingsOwner) {
        isLoading = true
        coroutineScope {
            val settingsDef = async { repository.fetchSubscribeSearchSettings() }
            val sitesDef = async { loadSiteOptions() }
            settings = settingsDef.await()
            sitesDef.await()
        }
        isLoading = false
    }

    ExpressiveTintedScaffold(
        title = "订阅与搜索",
        subtitle = "站点范围、优先级规则组与刷新策略",
        onBack = onBack,
        actions = {
            Surface(
                onClick = {
                    if (!isLoading && !isSaving && settings.changedValues().isNotEmpty()) {
                    isSaving = true
                    scope.launch {
                        try {
                            val receipt = repository.saveSubscribeSearchSettings(settings)
                            settings = receipt.settings
                            noticeIsError = !receipt.success
                            savedNotice = if (receipt.success) "已保存订阅与搜索设置" else "部分设置保存失败，草稿已保留，请重试"
                        } finally {
                            isSaving = false
                        }
                    }
                    }
                },
                enabled = !isLoading && !isSaving && settings.changedValues().isNotEmpty(),
                shape = CircleShape,
                color = colors.accent,
                contentColor = colors.primaryButtonFg,
            ) {
                Text(
                    "保存",
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 9.dp),
                )
            }
        },
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            savedNotice?.let {
                Text(it, color = if (noticeIsError) colors.danger else colors.success, fontSize = 12.5.sp, modifier = Modifier.padding(horizontal = margin, vertical = 8.dp))
            }

            if (defaultRuleType != null && defaultRuleReadFailed && !isLoadingDefaultRule) {
                TextButton(onClick = { defaultRuleType?.let(::loadDefaultRule) }) { Text("重试读取默认订阅规则") }
            }
            if (!isLoading && settings.needsReload(musicFeatureEnabled)) {
                Text("部分设置尚未成功读取，仅可保存已读取并修改的字段", color = colors.danger, fontSize = 12.5.sp, modifier = Modifier.padding(horizontal = margin))
                TextButton(onClick = { scope.launch { reloadSettings() } }, enabled = !isSaving) { Text("重试读取设置") }
            }
            siteReadError?.let { message ->
                Text(message, color = colors.danger, fontSize = 12.5.sp, modifier = Modifier.padding(horizontal = margin))
                TextButton(onClick = { scope.launch { loadSiteOptions() } }, enabled = !isSaving && !isLoadingSites) { Text("重试读取站点") }
            }
            if (isLoadingDefaultRule) {
                Text("正在读取默认订阅规则…", color = colors.textSecondary, modifier = Modifier.padding(horizontal = margin))
            }
            if (isLoading) {
                NativeCardListSkeleton(
                    style = SkeletonCardStyle.FormPanel,
                    count = 3,
                    contentPadding = PaddingValues(
                        start = margin,
                        end = margin,
                        top = 14.dp,
                        bottom = bottomOverlayInset + 28.dp,
                    ),
                    modifier = Modifier.weight(1f),
                )
            } else {
                LazyColumn(
                    contentPadding = PaddingValues(
                        start = margin,
                        end = margin,
                        top = 14.dp,
                        bottom = bottomOverlayInset + 28.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    item {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("站点范围", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                            CinematicPanel(padding = 0.dp, showsShadow = false) {
                                Column {
                                    SimpleSettingRow("订阅站点", if ("RssSites" in settings.loadedValues) "已选 ${settings.rssSiteIds.size} 站" else "读取失败") { if (!isSaving && sitesLoaded && "RssSites" in settings.loadedValues) pickerTarget = "rss" }
                                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                                    SimpleSettingRow("搜索站点", if ("IndexerSites" in settings.loadedValues) "已选 ${settings.indexerSiteIds.size} 站" else "读取失败") { if (!isSaving && sitesLoaded && "IndexerSites" in settings.loadedValues) pickerTarget = "indexer" }
                                    if (musicFeatureEnabled && "MusicIndexerSites" in settings.loadedValues) {
                                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                                        val count = settings.musicIndexerSiteIds.size
                                        SimpleSettingRow("音乐搜索站点", if (count == 0) "全部音乐站点" else "已选 ${count} 站") {
                                            if (!isSaving && musicSites != null) pickerTarget = "music"
                                        }
                                    }
                                    if (musicFeatureEnabled && "MusicRssSites" in settings.loadedValues) {
                                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                                        val count = settings.musicRssSiteIds.size
                                        SimpleSettingRow("音乐订阅站点", if (count == 0) "全部音乐站点" else "已选 ${count} 站") {
                                            if (!isSaving && musicSites != null) pickerTarget = "musicRss"
                                        }
                                    }
                                }
                            }
                        }
                    }

                    item {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("优先级规则组", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                            CinematicPanel(padding = 0.dp, showsShadow = false) {
                                Column {
                                    SimpleSettingRow("订阅优先级规则", if ("SubscribeFilterRuleGroups" !in settings.loadedValues) "读取失败" else if (settings.subscribeRuleGroups.isEmpty()) "默认" else "已选 ${settings.subscribeRuleGroups.size} 组") { if (!isSaving) rulePickerTarget = "subscribe" }
                                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                                    SimpleSettingRow("洗版优先级规则", if ("BestVersionFilterRuleGroups" !in settings.loadedValues) "读取失败" else if (settings.bestVersionRuleGroups.isEmpty()) "默认" else "已选 ${settings.bestVersionRuleGroups.size} 组") { if (!isSaving) rulePickerTarget = "best" }
                                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                                    SimpleSettingRow("搜索优先级规则", if ("SearchFilterRuleGroups" !in settings.loadedValues) "读取失败" else if (settings.searchRuleGroups.isEmpty()) "默认" else "已选 ${settings.searchRuleGroups.size} 组") { if (!isSaving) rulePickerTarget = "search" }
                                }
                            }
                        }
                    }

                    item {
                        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                            SubscriptionPolicyForm(settings, !isSaving) { settings = it }
                        }
                    }

                    item {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("默认订阅规则", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                            CinematicPanel(padding = 0.dp, showsShadow = false) {
                                Column {
                                    SimpleSettingRow("电影默认订阅规则", "画质与过滤预设") {
                                        loadDefaultRule("电影")
                                    }
                                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                                    SimpleSettingRow("电视剧默认订阅规则", "画质与洗版预设") {
                                        loadDefaultRule("电视剧")
                                    }
                                    if (musicFeatureEnabled) {
                                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                                        SimpleSettingRow("音乐默认订阅规则", "音质与码率预设") {
                                            loadDefaultRule("音乐")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    defaultRuleDraft?.takeIf { musicFeatureEnabled || repository.allowsMediaType(it.type) }?.let { ruleDraft ->
        SubscribeEditorSheet(
            item = ruleDraft,
            repository = repository,
            isDefaultRule = true,
            isSaving = isSavingDefaultRule,
            onDismiss = { if (!isSavingDefaultRule) defaultRuleDraft = null },
            onSave = { updated ->
                scope.launch {
                    isSavingDefaultRule = true
                    try {
                        val (ok, msg) = if (updated == ruleDraft) true to "没有需要保存的修改" else repository.saveDefaultSubscribeConfig(ruleDraft.type, updated)
                        savedNotice = msg
                        noticeIsError = !ok
                        if (ok) defaultRuleDraft = null
                    } finally {
                        isSavingDefaultRule = false
                    }
                }
            },
        )
    }

    rulePickerTarget?.let { target ->
        val selected = when (target) {
            "subscribe" -> settings.subscribeRuleGroups
            "best" -> settings.bestVersionRuleGroups
            else -> settings.searchRuleGroups
        }
        NativeGlassSheet(onDismissRequest = { rulePickerTarget = null }) {
            Column(modifier = Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(when (target) { "subscribe" -> "订阅优先级规则"; "best" -> "洗版优先级规则"; else -> "搜索优先级规则" }, fontSize = 17.sp, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                if (!settings.ruleGroupsLoaded) {
                    Text("规则组加载失败，请重试", color = colors.textSecondary)
                    TextButton(onClick = { scope.launch { reloadSettings() } }) { Text("重新加载") }
                } else {
                    val options = (settings.filterRuleGroups.map { it.name } + selected).distinct()
                    LazyColumn(modifier = Modifier.fillMaxWidth().weight(1f, fill = false)) {
                        items(listOf("") + options, key = { it }) { group ->
                            val checked = if (group.isEmpty()) selected.isEmpty() else group in selected
                            SimpleSettingRow(if (group.isEmpty()) "默认" else group, if (checked) "已选" else "") {
                                if (!isSaving && !isLoading) {
                                val next = if (group.isEmpty()) emptyList() else if (checked) selected - group else selected + group
                                settings = when (target) {
                                    "subscribe" -> settings.copy(subscribeRuleGroups = next)
                                    "best" -> settings.copy(bestVersionRuleGroups = next)
                                    else -> settings.copy(searchRuleGroups = next)
                                }
                                }
                            }
                        }
                    }
                    TextButton(onClick = { rulePickerTarget = null }, modifier = Modifier.align(Alignment.End)) { Text("完成") }
                }
            }
        }
    }

    pickerTarget?.takeIf { (it != "music" && it != "musicRss") || musicFeatureEnabled }?.let { target ->
        val musicScope = target == "music" || target == "musicRss"
        val options = if (musicScope) musicSites.orEmpty() else allSites
        val (title, currentIds) = when (target) {
            "musicRss" -> "选择音乐订阅站点" to settings.musicRssSiteIds
            "music" -> "选择音乐搜索站点" to settings.musicIndexerSiteIds
            "rss" -> "选择订阅站点" to settings.rssSiteIds
            else -> "选择搜索站点" to settings.indexerSiteIds
        }
        NativeGlassSheet(onDismissRequest = { pickerTarget = null }) {
            Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(title, color = colors.textPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                if (musicScope) {
                    TextButton(onClick = {
                        settings = if (target == "musicRss") settings.copy(musicRssSiteIds = emptyList())
                        else settings.copy(musicIndexerSiteIds = emptyList())
                    }, enabled = !isSaving && currentIds.isNotEmpty()) {
                        Text("使用全部音乐站点")
                    }
                }
                if (isLoading && options.isEmpty()) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.IconRow,
                        count = 4,
                        contentPadding = PaddingValues(0.dp),
                        scrollable = false,
                    )
                } else {
                    LazyColumn(modifier = Modifier.fillMaxWidth().weight(1f, fill = false), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(options, key = { it.id }) { site ->
                        LaunchedEffect(site.id) {
                            if (!siteIcons.containsKey(site.id)) {
                                repository.fetchSiteIcon(site.id)?.let { siteIcons[site.id] = it }
                            }
                        }
                        val selected = site.id in currentIds
                        CinematicPanel(
                            padding = 12.dp,
                            modifier = Modifier.clickable {
                                if (!isSaving && !isLoading) {
                                    val next = if (selected) currentIds - site.id else currentIds + site.id
                                    settings = when (target) {
                                        "rss" -> settings.copy(rssSiteIds = next)
                                        "musicRss" -> settings.copy(musicRssSiteIds = next)
                                        "music" -> settings.copy(musicIndexerSiteIds = next)
                                        else -> settings.copy(indexerSiteIds = next)
                                    }
                                }
                            },
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                NativeNetworkEntityLogo(
                                    imageUrl = siteIcons[site.id] ?: site.iconUrl,
                                    kind = "site",
                                    value = site.name,
                                    size = 30.dp,
                                    cornerRadius = 8.dp,
                                )
                                Text(
                                    site.name,
                                    color = colors.textPrimary,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Medium,
                                    modifier = Modifier.weight(1f),
                                )
                                CheckCircleMark(selected = selected)
                            }
                        }
                    }
                    }
                }
                Spacer(Modifier.height(16.dp))
            }
        }
    }
}

/**
 * 媒体数据源配置页（统一使用 `ExpressiveTintedScaffold` + 官方 `TMDB` / `豆瓣` / `Bangumi` / `MusicBrainz` 徽标与精细化角标）。
 */
@Composable
fun MediaSourcesSettingsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()

    /** 页面中可选择的媒体元数据来源。 */
    data class SourceSpec(
        val id: String,
        val title: String,
        val subtitle: String,
        val categoryTag: String,
        val hasBrandLogo: Boolean,
        val monogram: String = "",
        val monogramTint: Color = Color(0xFF5D4BCE),
    )

    val allSources = remember {
        listOf(
            SourceSpec("themoviedb", "TheMovieDb", "全球电影剧集海报、ClearLogo 与元数据", "影视核心", hasBrandLogo = true),
            SourceSpec("douban", "豆瓣电影", "中文影评、院线热映与高分榜单", "中文影视", hasBrandLogo = true),
            SourceSpec("bangumi", "Bangumi 番组计划", "每日新番放送与动画剧集索引", "番剧动画", hasBrandLogo = true),
            SourceSpec("musicbrainz", "MusicBrainz", "全球音乐艺人、专辑发行与曲目索引", "无损音乐", hasBrandLogo = true),
            SourceSpec("douban_music", "豆瓣音乐", "中文唱片排行、专辑封面与评分", "华语音乐", hasBrandLogo = true),
            SourceSpec("imdb", "IMDb", "全球权威影视评分与演职员资料库", "评分索引", hasBrandLogo = false, monogram = "IMDb", monogramTint = Color(0xFFEAB308)),
            SourceSpec("tvdb", "TheTVDB", "剧集分季、特殊集号与播出排期", "剧集排期", hasBrandLogo = false, monogram = "TVDB", monogramTint = Color(0xFF10B981)),
            SourceSpec("theaudiodb", "TheAudioDB", "音乐艺人写真、专辑高清封面库", "音乐封面", hasBrandLogo = false, monogram = "ADB", monogramTint = Color(0xFF06B6D4)),
        )
    }

    var selected by remember { mutableStateOf(emptySet<String>()) }
    var baseline by remember { mutableStateOf<Set<String>?>(null) }
    var isSaving by remember { mutableStateOf(false) }
    var readError by remember { mutableStateOf<String?>(null) }
    var noticeIsError by remember { mutableStateOf(false) }
    var isLoading by remember { mutableStateOf(true) }
    var notice by remember { mutableStateOf<String?>(null) }

    /** 只有成功响应才能成为可编辑和可保存的原值。 */
    suspend fun loadSources() {
        isLoading = true
        try {
            repository.fetchSearchSources().fold(
                onSuccess = { selected = it; baseline = it; readError = null },
                onFailure = { readError = "媒体来源读取失败，请重试" },
            )
        } finally { isLoading = false }
    }
    LaunchedEffect(Unit) { loadSources() }

    ExpressiveTintedScaffold(
        title = "媒体数据源",
        subtitle = if (isLoading) "正在同步搜索与刮削来源…" else "已启用 ${selected.count { repository.allowsMediaSource(it) }} 个搜索与刮削来源",
        onBack = onBack,
        actions = {
            Surface(
                onClick = {
                    if (!isLoading && !isSaving && baseline != null && selected != baseline) {
                        isSaving = true
                        scope.launch {
                            try {
                                val draft = selected
                                val ok = repository.saveSettingValue("SEARCH_SOURCE", kotlinx.serialization.json.JsonPrimitive(draft.joinToString(",")).toString())
                                noticeIsError = !ok
                                notice = if (ok) "已保存媒体搜索数据源" else "保存失败，草稿已保留，请重试"
                                if (ok) baseline = draft
                            } finally { isSaving = false }
                        }
                    }
                },
                enabled = !isLoading && !isSaving && baseline != null && selected != baseline,
                shape = CircleShape,
                color = colors.accent,
                contentColor = colors.primaryButtonFg,
            ) {
                Text(
                    "保存",
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 9.dp),
                )
            }
        },
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            notice?.let {
                Text(it, color = if (noticeIsError) colors.danger else colors.success, fontSize = 12.5.sp, modifier = Modifier.padding(horizontal = margin, vertical = 8.dp))
            }

            readError?.let { error ->
                Text(error, color = colors.danger, modifier = Modifier.padding(horizontal = margin))
                TextButton(onClick = { scope.launch { loadSources() } }, enabled = !isLoading && !isSaving) { Text("重试读取") }
            }
            if (isLoading) {
                NativeCardListSkeleton(
                    style = SkeletonCardStyle.IconRow,
                    count = 6,
                    contentPadding = PaddingValues(
                        start = margin,
                        end = margin,
                        top = 14.dp,
                        bottom = bottomOverlayInset + 28.dp,
                    ),
                    modifier = Modifier.weight(1f),
                )
            } else {
                LazyColumn(
                    contentPadding = PaddingValues(
                        start = margin,
                        end = margin,
                        top = 14.dp,
                        bottom = bottomOverlayInset + 28.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    items(allSources.filter { musicFeatureEnabled || repository.allowsMediaSource(it.id) }, key = { it.id }) { src ->
                        val isSel = src.id in selected
                        CinematicPanel(
                            padding = 14.dp,
                            cornerRadius = 18.dp,
                            modifier = Modifier
                                .then(
                                    if (isSel) Modifier.border(1.4.dp, colors.accent, RoundedCornerShape(18.dp)) else Modifier,
                                )
                                .clickable {
                                    if (!isSaving && baseline != null) selected = if (isSel && selected.size > 1) selected - src.id else selected + src.id
                                },
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                if (src.hasBrandLogo) {
                                    NativeEntityLogo(
                                        kind = "datasource",
                                        value = src.id,
                                        size = 42.dp,
                                        cornerRadius = 12.dp,
                                    )
                                } else {
                                    Box(
                                        modifier = Modifier
                                            .size(42.dp)
                                            .clip(RoundedCornerShape(12.dp))
                                            .background(src.monogramTint.copy(alpha = if (colors.isDark) 0.24f else 0.16f))
                                            .border(0.8.dp, src.monogramTint.copy(alpha = 0.45f), RoundedCornerShape(12.dp)),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Text(
                                            text = src.monogram,
                                            color = src.monogramTint,
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.ExtraBold,
                                        )
                                    }
                                }
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text(src.title, color = colors.textPrimary, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
                                        NativeAdaptiveBadge(src.categoryTag, tint = if (isSel) colors.accent else colors.textMuted)
                                    }
                                    Text(src.subtitle, color = colors.textSecondary, fontSize = 12.sp)
                                }
                                CheckCircleMark(selected = isSel)
                            }
                        }
                    }
                    item {
                        Text(
                            "仅展示后端已支持的媒体数据源模块；关闭或启用底层插件模块可在插件中心与 Web 高级设置中调整。",
                            color = colors.textMuted,
                            fontSize = 12.sp,
                            modifier = Modifier.padding(horizontal = 6.dp, vertical = 4.dp),
                        )
                    }
                }
            }
        }
    }
}

/**
 * 下载器管理页（统一使用 `ExpressiveTintedScaffold`，在卡片与编辑面板类型胶囊全量展示 `qBittorrent` / `Transmission` / `rTorrent` 官方品牌 Logo）。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun DownloadersSettingsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val owner by repository.globalSearchSession.collectAsState()
    var list by remember(owner) { mutableStateOf<List<DownloaderSettings>>(emptyList()) }
    var storages by remember(owner) { mutableStateOf<List<StorageConfigDto>>(emptyList()) }
    var isLoading by remember(owner) { mutableStateOf(true) }
    var failed by remember(owner) { mutableStateOf(false) }
    var editingItem by remember(owner) { mutableStateOf<DownloaderSettings?>(null) }
    var confirmDelete by remember(owner) { mutableStateOf<DownloaderSettings?>(null) }
    var saving by remember(owner) { mutableStateOf(false) }
    var feedback by remember(owner) { mutableStateOf("") }

    /** 加载失败时只提供重试，防止用户把未知列表当作新配置。 */
    suspend fun reload() {
        isLoading = true
        val result = repository.fetchDownloaderSettings(owner)
        if (!repository.isGlobalSearchSessionCurrent(owner)) return
        failed = result.isFailure
        list = result.getOrNull().orEmpty()
        isLoading = false
    }
    LaunchedEffect(owner) { reload() }
    LaunchedEffect(owner, editingItem) {
        if (editingItem == null) return@LaunchedEffect
        val instances = repository.fetchStorages()
        val types = repository.fetchStorageCatalog().filter { item -> instances.none { it.type == item.type } }
        if (repository.isGlobalSearchSessionCurrent(owner)) {
            storages = (instances + types.map { StorageConfigDto(it.displayName, it.type) }).distinctBy { it.reference }
        }
    }

    ExpressiveTintedScaffold(
        title = "下载器",
        subtitle = if (isLoading && list.isEmpty()) "qBittorrent · Transmission · rTorrent" else "已配置 ${list.size} 个下载客户端",
        onBack = onBack,
        actions = {
            if (!failed && !isLoading && !saving) ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Add,
                contentDescription = "添加下载器",
                onClick = {
                    feedback = ""
                    editingItem = DownloaderSettings.create(list.isEmpty())
                },
            )
        },
    ) {
        if (isLoading && list.isEmpty()) {
            NativeCardListSkeleton(
                style = SkeletonCardStyle.IconRow,
                count = 3,
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = 14.dp,
                    bottom = bottomOverlayInset + 28.dp,
                ),
            )
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = 14.dp,
                    bottom = bottomOverlayInset + 28.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (failed) {
                    item { TextButton(onClick = { scope.launch { reload() } }) { Text("读取下载器失败，点击重试") } }
                } else if (list.isEmpty()) {
                    item(key = "dl_empty") {
                        CinematicPanel(padding = 20.dp) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("暂未配置下载器", color = colors.textPrimary, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
                                Text("点击右上角「+」即可接入 qBittorrent、Transmission 或 rTorrent 下载客户端。", color = colors.textSecondary, fontSize = 13.sp)
                            }
                        }
                    }
                }
                items(list, key = { it.service.name }) { row ->
                    val dl = row.service
                    CinematicPanel(
                        padding = 16.dp,
                        modifier = Modifier.clickable {
                            feedback = ""
                            editingItem = row
                        },
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            NativeEntityLogo(
                                kind = "downloader",
                                value = dl.type.ifBlank { dl.name },
                                size = 42.dp,
                                cornerRadius = 12.dp,
                            )
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text(dl.name, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                    if (dl.isDefault) NativeAdaptiveBadge("默认", tint = colors.brand)
                                }
                                Text(
                                    "${dl.type} · ${dl.host.ifBlank { "已配置" }}",
                                    color = colors.textSecondary,
                                    fontSize = 12.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            NativeAdaptiveBadge(if (dl.enabled) "已启用" else "已停用", tint = if (dl.enabled) colors.success else colors.warning)
                            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
        }
    }

    editingItem?.let { row ->
        val current = row.service
        val isCreateMode = current.name.isEmpty()
        var apiKey by remember(row) { mutableStateOf(current.apikey) }
        var switches by remember(row) { mutableStateOf(row.switches) }
        var mappings by remember(row) { mutableStateOf(row.mappings) }
        var name by remember(current, isCreateMode) { mutableStateOf(current.name) }
        var type by remember(current, isCreateMode) { mutableStateOf(current.type.ifBlank { "qbittorrent" }) }
        var host by remember(current, isCreateMode) { mutableStateOf(current.host) }
        var username by remember(current, isCreateMode) { mutableStateOf(current.username) }
        var password by remember(current, isCreateMode) { mutableStateOf(current.password) }
        var enabled by remember(current, isCreateMode) { mutableStateOf(current.enabled) }
        var isDefault by remember(current, isCreateMode) { mutableStateOf(current.isDefault) }
        val duplicate = list.any { it !== row && it.service.name.trim() == name.trim() }
        val apiKeyActive = type == "qbittorrent" && apiKey.isNotBlank()
        val downloaderTypes = remember {
            listOf(
                "qbittorrent" to "qBittorrent",
                "transmission" to "Transmission",
                "rtorrent" to "rTorrent",
            )
        }

        NativeGlassSheet(onDismissRequest = { if (!saving) editingItem = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text(if (isCreateMode) "新增下载器" else "编辑下载器", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    downloaderTypes.forEach { (k, lbl) ->
                        NativeAdaptivePill(
                            title = lbl,
                            selected = type.equals(k, ignoreCase = true),
                            leadingContent = {
                                NativeEntityLogo(kind = "downloader", value = k, size = 18.dp, cornerRadius = 5.dp)
                            },
                            onClick = { if (!saving) type = k },
                        )
                    }
                }
                NativeFormSection(title = "连接参数") {
                    NativeFormInputRow(label = "名称", value = name, onValueChange = { name = it }, placeholder = "例如：qBittorrent", enabled = !saving, errorText = if (duplicate) "名称已存在" else null)
                    NativeFormDivider()
                    NativeFormInputRow(label = "服务地址", value = host, onValueChange = { host = it }, placeholder = "http://127.0.0.1:8080", monospace = true, enabled = !saving)
                    NativeFormDivider()
                    if (type == "qbittorrent") {
                        NativeFormInputRow("API Key", apiKey, { apiKey = it }, placeholder = "可选", isPassword = true, enabled = !saving)
                        NativeFormDivider()
                    }
                    NativeFormInputRow(label = "用户名", value = username, onValueChange = { username = it }, placeholder = "输入用户名", enabled = !saving && !apiKeyActive)
                    NativeFormDivider()
                    NativeFormInputRow(label = "密码", value = password, onValueChange = { password = it }, placeholder = "输入密码", isPassword = true, enabled = !saving && !apiKeyActive)
                }
                NativeFormSection {
                    NativeFormToggleRow(label = "启用此下载器", checked = enabled, onCheckedChange = { enabled = it; if (!it) isDefault = false }, enabled = !saving)
                    NativeFormDivider()
                    NativeFormToggleRow(label = "设为默认下载器", checked = isDefault, onCheckedChange = { isDefault = it }, enabled = enabled && !saving)
                }
                val options = DownloaderSettings.options(type)
                if (options.isNotEmpty()) {
                    NativeFormSection(title = "下载选项") {
                        options.entries.forEachIndexed { index, (key, label) ->
                            if (index > 0) NativeFormDivider()
                            NativeFormToggleRow(label, switches.getValue(key), { switches = switches + (key to it) },
                                enabled = !saving, subtitle = if (key == "incomplete_files_ext" || key == "rename_partial_files")
                                    "同步到下载器全局设置" else null)
                        }
                    }
                }
                DownloaderMappings(mappings, storages, !saving) { mappings = it }
                if (feedback.isNotBlank()) Text(feedback, color = colors.danger)
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (!isCreateMode) {
                        Button(
                            onClick = { confirmDelete = row }, enabled = !saving,
                            colors = ButtonDefaults.buttonColors(containerColor = colors.danger.copy(alpha = 0.18f), contentColor = colors.danger),
                            shape = CircleShape,
                            modifier = Modifier.height(48.dp),
                        ) {
                            Icon(Icons.Rounded.Delete, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("删除", fontWeight = FontWeight.Bold)
                        }
                    }
                    Button(
                        enabled = !saving && !duplicate && name.isNotBlank() && host.isNotBlank() && mappings.all { it.valid },
                        onClick = {
                            saving = true
                            scope.launch {
                                val ok = repository.updateDownloader(owner, row, current.copy(name = name, type = type, host = host,
                                    username = username, password = password, apikey = apiKey, enabled = enabled, isDefault = isDefault), switches, mappings)
                                if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
                                saving = false
                                if (!ok) {
                                    feedback = "保存失败，请检查配置或重新读取列表"
                                    return@launch
                                }
                                editingItem = null
                                reload()
                                if (repository.isGlobalSearchSessionCurrent(owner)) snackbar?.showSnackbar("已保存下载器「$name」")
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                        shape = CircleShape,
                        modifier = Modifier.weight(1f).height(48.dp),
                    ) {
                        Text(if (saving) "保存中..." else "保存配置", fontWeight = FontWeight.Bold)
                    }
                }
                Spacer(Modifier.height(18.dp))
            }
        }
    }

    confirmDelete?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDelete = null },
            title = { Text("确认删除下载器") },
            text = { Text("确定要删除「${target.service.name}」吗？") },
            confirmButton = {
                TextButton(onClick = {
                    val deleting = target
                    confirmDelete = null
                    saving = true
                    scope.launch {
                        val ok = repository.updateDownloader(owner, deleting, null)
                        if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
                        saving = false
                        if (!ok) {
                            feedback = "删除失败，请重新读取列表"
                            return@launch
                        }
                        editingItem = null
                        reload()
                        if (repository.isGlobalSearchSessionCurrent(owner)) snackbar?.showSnackbar("已删除下载器「${deleting.service.name}」")
                    }
                }) { Text("删除", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = null }) { Text("取消") } },
        )
    }
}

/** 分开编辑存储和下载器路径，保留旧提供方别名、未知实例以及 Windows 盘符。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DownloaderMappings(rows: List<DownloaderMapping>, storages: List<StorageConfigDto>, enabled: Boolean,
    onChange: (List<DownloaderMapping>) -> Unit) {
    NativeFormSection(title = "路径映射") {
        rows.forEachIndexed { index, row ->
            val current = StorageIdentity.find(storages, row.storage)?.reference ?: row.storage
            val options = (storages + StorageConfigDto("本地", "local") + StorageConfigDto(current, current)).distinctBy { it.reference }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                for (option in options) {
                    NativeAdaptivePill(title = option.name, selected = option.reference == current,
                        leadingContent = { NativeEntityLogo(kind = "storage", value = option.type, size = 18.dp, cornerRadius = 5.dp) },
                        onClick = { if (enabled) onChange(rows.toMutableList().apply { set(index, row.select(option.reference)) }) })
                }
            }
            NativeFormInputRow("存储路径", row.path, { value ->
                onChange(rows.toMutableList().apply { set(index, row.copy(source = row.prefix + value)) })
            }, enabled = enabled, placeholder = "绝对路径")
            NativeFormDivider()
            NativeFormInputRow("下载器路径", row.destination, { value ->
                onChange(rows.toMutableList().apply { set(index, row.copy(destination = value)) })
            }, enabled = enabled, placeholder = "绝对路径", errorText = if (row.valid) null else "请填写两侧绝对路径")
            TextButton(enabled = enabled, onClick = { onChange(rows.filterIndexed { i, _ -> i != index }) }) { Text("移除映射") }
            NativeFormDivider()
        }
        TextButton(enabled = enabled, onClick = { onChange(rows + DownloaderMapping()) }) { Text("添加路径映射") }
    }
}

/**
 * 媒体服务器管理页（统一使用 `ExpressiveTintedScaffold`，在卡片与类型选择胶囊全量呈现 `Emby` / `Jellyfin` / `Plex` / `飞牛` / `绿联` / `极空间` 官方品牌 Logo）。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun MediaServersSettingsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val owner by repository.globalSearchSession.collectAsState()
    var list by remember(owner) { mutableStateOf<List<MediaServerDraft>>(emptyList()) }
    val visible = list.filter { musicFeatureEnabled || it.service.type != "navidrome" }
    var isLoading by remember(owner) { mutableStateOf(true) }
    var failed by remember(owner) { mutableStateOf(false) }
    var saving by remember(owner) { mutableStateOf(false) }
    var feedback by remember(owner) { mutableStateOf("") }
    var editingItem by remember(owner) { mutableStateOf<MediaServerDraft?>(null) }
    var confirmDelete by remember(owner) { mutableStateOf<MediaServerDraft?>(null) }

    /** 区分合法空列表、读取失败及账号切换。 */
    suspend fun reload() {
        isLoading = true
        val result = repository.mediaServerSettings(owner)
        if (!repository.isGlobalSearchSessionCurrent(owner)) return
        list = result.getOrNull().orEmpty()
        failed = result.isFailure
        isLoading = false
    }

    /** 失败保留当前输入并允许重试，成功后再关闭并重读。 */
    fun save(original: MediaServerDraft, draft: MediaServerDraft?) {
        if (saving || failed || isLoading || editingItem != original) return
        saving = true
        scope.launch {
            val ok = repository.updateMediaServer(owner, original, draft)
            if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
            saving = false
            if (ok) {
                editingItem = null
                reload()
                snackbar?.showSnackbar(if (draft == null) "已删除媒体服务器" else "已保存媒体服务器")
            } else feedback = "操作失败，请检查配置或重新加载"
        }
    }
    LaunchedEffect(owner) { reload() }

    ExpressiveTintedScaffold(
        title = "媒体服务器",
        subtitle = if (isLoading && visible.isEmpty()) "正在加载" else "已接入 ${visible.size} 个播放服务端",
        onBack = onBack,
        actions = {
            if (!isLoading && !failed && !saving) ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Add,
                contentDescription = "添加媒体服务器",
                onClick = {
                    feedback = ""
                    editingItem = MediaServerDraft()
                },
            )
        },
    ) {
        if (isLoading && visible.isEmpty()) {
            NativeCardListSkeleton(
                style = SkeletonCardStyle.IconRow,
                count = 3,
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = 14.dp,
                    bottom = bottomOverlayInset + 28.dp,
                ),
            )
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = 14.dp,
                    bottom = bottomOverlayInset + 28.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (failed) {
                    item { TextButton(onClick = { scope.launch { reload() } }) { Text("读取媒体服务器失败，点击重试") } }
                } else if (visible.isEmpty()) {
                    item(key = "ms_empty") {
                        CinematicPanel(padding = 20.dp) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("暂未接入媒体服务器", color = colors.textPrimary, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
                                Text("点击右上角「+」添加媒体服务器。", color = colors.textSecondary, fontSize = 13.sp)
                            }
                        }
                    }
                }
                items(visible, key = { it.service.name }) { row ->
                    val ms = row.service
                    CinematicPanel(
                        padding = 16.dp,
                        modifier = Modifier.clickable {
                            feedback = ""
                            editingItem = row
                        },
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            NativeEntityLogo(
                                kind = "mediaserver",
                                value = ms.type.ifBlank { ms.name },
                                size = 42.dp,
                                cornerRadius = 12.dp,
                            )
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(ms.name, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                Text(
                                    "${ms.type} · ${ms.host.ifBlank { "已配置" }}",
                                    color = colors.textSecondary,
                                    fontSize = 12.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            NativeAdaptiveBadge(if (ms.enabled) "已启用" else "已停用", tint = if (ms.enabled) colors.success else colors.warning)
                            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
        }
    }

    editingItem?.let { original ->
        val current = original.service
        val isCreateMode = current.rawJson.isEmpty()
        var draft by remember(original) { mutableStateOf(original) }
        val service = draft.service
        val type = service.type
        var libraries by remember(original) { mutableStateOf(emptyMap<String, String>()) }
        var libraryNotice by remember(original) { mutableStateOf("") }
        LaunchedEffect(original, type, musicFeatureEnabled) {
            libraries = emptyMap()
            libraryNotice = ""
            if (!musicFeatureEnabled && (type == "navidrome" || current.type == "navidrome")) {
                editingItem = null
                return@LaunchedEffect
            }
            if (!isCreateMode && type == current.type) {
                val rows = repository.mediaServerLibraryOptions(current.name, owner)
                if (!repository.isGlobalSearchSessionCurrent(owner)) return@LaunchedEffect
                libraries = rows
                if (libraries.isEmpty()) libraryNotice = "未获取到媒体库，保留原选择"
            } else libraryNotice = "保存后重新打开可选择媒体库"
        }
        NativeGlassSheet(onDismissRequest = { if (!saving) editingItem = null }) {
            Column(
                modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text(if (isCreateMode) "新增媒体服务器" else "编辑媒体服务器", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    MediaServerDraft.types.filterKeys { musicFeatureEnabled || it != "navidrome" }.forEach { (k, label) ->
                        NativeAdaptivePill(title = label, selected = type == k, leadingContent = {
                            NativeEntityLogo(kind = "mediaserver", value = k, size = 18.dp, cornerRadius = 5.dp)
                        }, onClick = { if (!saving && type != k) draft = if (k == current.type) original.copy(
                            service = current.copy(name = service.name, host = service.host, playHost = service.playHost,
                                enabled = service.enabled), interval = draft.interval) else draft.switchType(k) })
                    }
                }
                NativeFormSection(title = "服务器信息") {
                    NativeFormInputRow("名称", service.name, { draft = draft.copy(service = service.copy(name = it)) }, enabled = !saving)
                    NativeFormDivider()
                    NativeFormInputRow("服务器地址", service.host, { draft = draft.copy(service = service.copy(host = it)) }, monospace = true, enabled = !saving)
                    NativeFormDivider()
                    NativeFormInputRow("外网播放地址", service.playHost, { draft = draft.copy(service = service.copy(playHost = it)) }, placeholder = "可选", enabled = !saving)
                    if (type == "emby" || draft.account) {
                        NativeFormDivider()
                        NativeFormInputRow("用户名", service.username, { draft = draft.copy(service = service.copy(username = it)) }, enabled = !saving)
                    }
                    if (draft.account) {
                        NativeFormDivider()
                        NativeFormInputRow("密码", service.password, { draft = draft.copy(service = service.copy(password = it)) }, isPassword = true, enabled = !saving)
                    }
                    if (type == "trimemedia") {
                        NativeFormDivider()
                        NativeFormInputRow("访问码", draft.accessCode, { draft = draft.copy(accessCode = it) }, isPassword = true, enabled = !saving)
                    }
                    if (draft.key || type == "plex") {
                        NativeFormDivider()
                        NativeFormInputRow(if (type == "plex") "Token" else "API Key", service.apikey,
                            { draft = draft.copy(service = service.copy(apikey = it)) }, isPassword = true, enabled = !saving)
                    }
                    if (type == "plex") {
                        NativeFormDivider()
                        NativeFormInputRow("超时（秒）", draft.timeout, { draft = draft.copy(timeout = it) }, placeholder = "正整数", enabled = !saving)
                    }
                    NativeFormDivider()
                    NativeFormToggleRow("启用此服务器", service.enabled, { draft = draft.copy(service = service.copy(enabled = it)) }, enabled = !saving)
                }
                if (type == "ugreen") {
                    NativeFormSection(title = "连接方式") {
                        MediaServerDraft.modes.forEach { (key, label) ->
                            NativeFormToggleRow(label, draft.mode == key, { if (it) draft = draft.copy(mode = key) }, enabled = !saving)
                        }
                        NativeFormDivider()
                        NativeFormToggleRow("验证 SSL 证书", draft.verifySsl, { draft = draft.copy(verifySsl = it) }, enabled = !saving)
                    }
                    if (draft.mode != "media_service") NativeFormSection(title = "扫描模式") {
                        MediaServerDraft.scans.forEach { (key, label) ->
                            NativeFormToggleRow(label, draft.scan == key, { if (it) draft = draft.copy(scan = key) }, enabled = !saving)
                        }
                    }
                }
                NativeFormSection(title = "媒体库同步") {
                    NativeFormInputRow("间隔（小时）", draft.interval, { draft = draft.copy(interval = it) }, placeholder = "留空继承，0 关闭", enabled = !saving)
                    NativeFormDivider()
                    (listOf("all") + libraries.keys + draft.libraries).distinct().forEach { id ->
                        NativeFormToggleRow(if (id == "all") "全部媒体库" else libraries[id] ?: id, id in draft.libraries,
                            { draft = draft.toggleLibrary(id) }, enabled = !saving)
                    }
                }
                if (libraryNotice.isNotBlank()) Text(libraryNotice, color = colors.textSecondary, fontSize = 13.sp)
                if (feedback.isNotBlank()) Text(feedback, color = colors.danger, fontSize = 13.sp)
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (!isCreateMode) {
                        TextButton(onClick = { confirmDelete = original }, enabled = !saving) { Text("删除", color = colors.danger) }
                    }
                    Button(enabled = !saving && draft.valid && (musicFeatureEnabled || type != "navidrome"),
                        onClick = { save(original, draft) }, modifier = Modifier.weight(1f).height(48.dp)) {
                        Text(if (saving) "保存中…" else "保存配置", fontWeight = FontWeight.Bold)
                    }
                }
                Spacer(Modifier.height(18.dp))
            }
        }
    }
    confirmDelete?.let { target ->
        AlertDialog(onDismissRequest = { confirmDelete = null }, title = { Text("确认删除媒体服务器") },
            text = { Text("确定要删除「${target.service.name}」吗？") },
            confirmButton = { TextButton(onClick = { confirmDelete = null; save(target, null) }, enabled = !saving) {
                Text("删除", color = colors.danger)
            } }, dismissButton = { TextButton(onClick = { confirmDelete = null }) { Text("取消") } })
    }
}

/** 优先展示自定义实例名称；未配置的旧类型继续显示提供方名称。 */
private fun formatStorageLabel(type: String, storages: List<StorageConfigDto> = emptyList()): String = StorageIdentity.find(storages, type)?.name ?: when (type.trim().lowercase()) {
    "local" -> "本地存储"
    "smb" -> "SMB"
    "u115", "115" -> "115网盘"
    "alipan", "aliyun" -> "阿里云盘"
    "rclone" -> "Rclone"
    "alist" -> "OpenList"
    "alistgo" -> "AList"
    else -> type
}

/** 按媒体类型分组编辑刮削策略，账号切换时销毁草稿。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ScrapingPolicySheet(repository: MoviePilotRepository, owner: Any, music: Boolean, close: () -> Unit) {
    val scope = rememberCoroutineScope()
    val colors = LocalMoviePilotColors.current
    val fields = ScrapingForm.fields.filter { it.visible(music) }
    var baseline by remember(owner) { mutableStateOf<ScrapingPolicy?>(null) }
    var draft by remember(owner) { mutableStateOf<Map<String, String>>(emptyMap()) }
    var notice by remember(owner) { mutableStateOf("") }
    var saving by remember(owner) { mutableStateOf(false) }
    var attempt by remember(owner) { mutableStateOf(0) }
    LaunchedEffect(owner, attempt) {
        notice = ""
        repository.readScrapingPolicy(owner).fold(
            onSuccess = { baseline = it; draft = it.initial },
            onFailure = { notice = "读取刮削策略失败" },
        )
    }
    val policy = baseline
    val changed = policy != null && fields.any { draft[it.key] != policy.initial[it.key] }
    NativeGlassSheet(onDismissRequest = { if (!saving) close() }) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = close, enabled = !saving) { Text("关闭") }
                Spacer(Modifier.weight(1f))
                Text("刮削策略", color = colors.textPrimary, fontWeight = FontWeight.Bold, fontSize = 18.sp)
                Spacer(Modifier.weight(1f))
                TextButton(enabled = changed && !saving, onClick = {
                    if (policy != null && !saving) {
                        saving = true
                        notice = ""
                        scope.launch {
                            try {
                                repository.saveScrapingPolicy(policy, draft).fold(
                                    onSuccess = { baseline = it; draft = it.initial; notice = "刮削策略已保存" },
                                    onFailure = { notice = "保存失败，请核对服务端变化后重试" },
                                )
                            } finally { saving = false }
                        }
                    }
                }) { Text(if (saving) "保存中" else "保存") }
            }
            if (notice.isNotEmpty()) Text(notice, color = colors.textSecondary)
            if (policy == null) {
                if (notice.isEmpty()) LinearProgressIndicator(Modifier.fillMaxWidth())
                else TextButton(onClick = { attempt++ }) { Text("重新加载") }
            } else {
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    fields.groupBy { it.group }.forEach { (group, items) ->
                        NativeFormSection(title = group) {
                            items.forEachIndexed { index, field ->
                                if (index > 0) NativeFormDivider()
                                SubscriptionChoice(field.title, draft[field.key], field.options, !saving) { value ->
                                    draft = draft + (field.key to value)
                                    notice = ""
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * 目录与存储页（统一使用 `ExpressiveTintedScaffold`，支持整理目录 CRUD 与管理员存储实例的新增、配置/授权、重命名、排序、重置与删除）。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun DirectoriesStorageSettingsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val owner by repository.globalSearchSession.collectAsState()
    var editingScraping by remember(owner) { mutableStateOf(false) }
    if (editingScraping) {
        ScrapingPolicySheet(repository, owner, musicFeatureEnabled) { editingScraping = false }
    }
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current

    var directoryFailed by remember(owner) { mutableStateOf(false) }
    var dirs by remember(owner) { mutableStateOf<List<DirectoryConfigDto>>(emptyList()) }
    var adminStorages by remember(owner) { mutableStateOf<List<AdminStorageConfigDto>>(emptyList()) }
    val isLite by repository.liteEdition.collectAsState()
    var storageCatalog by remember(owner) { mutableStateOf<List<StorageCatalogOptionDto>>(MoviePilotRepository.DEFAULT_STORAGE_CATALOG) }
    var storageUsages by remember(owner) { mutableStateOf<Map<String, StorageUsageDto>>(emptyMap()) }
    var isLoading by remember(owner) { mutableStateOf(true) }
    var showAddMenu by remember(owner) { mutableStateOf(false) }

    var editingDir by remember(owner) { mutableStateOf<DirectoryConfigDto?>(null) }
    var isCreateMode by remember(owner) { mutableStateOf(false) }
    var confirmDelete by remember(owner) { mutableStateOf<DirectoryConfigDto?>(null) }

    var showAddStorageSheet by remember(owner) { mutableStateOf(false) }
    var configuringStorage by remember(owner) { mutableStateOf<AdminStorageConfigDto?>(null) }
    var renamingStorage by remember(owner) { mutableStateOf<AdminStorageConfigDto?>(null) }
    var confirmDeleteStorage by remember(owner) { mutableStateOf<AdminStorageConfigDto?>(null) }
    var confirmResetStorage by remember(owner) { mutableStateOf<AdminStorageConfigDto?>(null) }

    val storages = remember(adminStorages) { adminStorages.map { it.toStorageOption() } }

    /** 并发拉取每个已配置存储的空间容量信息。 */
    suspend fun refreshUsages(items: List<AdminStorageConfigDto>) {
        val loaded = coroutineScope {
            items.filter { it.isConfigured }.map { item ->
                val ref = item.reference
                async { ref to repository.fetchStorageUsage(ref) }
            }.mapNotNull { def ->
                val (ref, usage) = def.await()
                if (usage != null) ref to usage else null
            }.toMap()
        }
        storageUsages = loaded
    }

    /** 并行刷新目录、完整管理员存储与存储目录，保持服务端原始配置顺序。 */
    suspend fun reload(openStorageIdAfter: String? = null) {
        var loadedAdmin: List<AdminStorageConfigDto> = emptyList()
        coroutineScope {
            val dirsDef = async { repository.readAdminDirectories(owner) }
            val adminDef = async { repository.fetchAdminStorages() }
            val catalogDef = async { repository.fetchStorageCatalog() }
            val result = dirsDef.await()
            directoryFailed = result.isFailure
            dirs = result.getOrDefault(emptyList())
            storageCatalog = catalogDef.await()
            loadedAdmin = adminDef.await().getOrElse {
                repository.fetchStorages().map { opt ->
                    AdminStorageConfigDto(id = opt.id.orEmpty(), type = opt.type, name = opt.name)
                }
            }
            adminStorages = loadedAdmin
        }
        isLoading = false
        if (!openStorageIdAfter.isNullOrBlank()) {
            configuringStorage = loadedAdmin.firstOrNull { it.reference == openStorageIdAfter || it.id == openStorageIdAfter }
        }
        scope.launch { refreshUsages(loadedAdmin) }
    }
    LaunchedEffect(owner) { reload() }

    /** 原子提交存储实例列表（严禁携带 config），并在成功后刷新列表。 */
    fun commitStorageInstances(
        updated: List<StorageInstancePayload>,
        successMsg: String,
        openStorageIdAfter: String? = null,
    ) {
        scope.launch {
            repository.saveStorageInstances(updated)
                .onSuccess {
                    reload(openStorageIdAfter = openStorageIdAfter)
                    snackbar?.showSnackbar(successMsg)
                }
                .onFailure { err ->
                    snackbar?.showSnackbar(err.message ?: "保存存储实例失败")
                }
        }
    }

    ExpressiveTintedScaffold(
        title = "整理与目录",
        subtitle = "目录映射与多网盘挂载",
        onBack = onBack,
        actions = {
            Box {
                ExpressiveHeaderActionButton(
                    icon = Icons.Rounded.Add,
                    contentDescription = "新增目录或存储",
                    onClick = { showAddMenu = true },
                )
                DropdownMenu(
                    expanded = showAddMenu,
                    onDismissRequest = { showAddMenu = false },
                ) {
                    DropdownMenuItem(
                        text = { Text("新增目录") },
                        onClick = {
                            showAddMenu = false
                            if (isLoading || directoryFailed || storages.isEmpty()) {
                                scope.launch { snackbar?.showSnackbar("请先加载目录和存储选项") }
                            } else {
                                isCreateMode = true
                                editingDir = DirectoryConfigDto(
                                    name = "",
                                    priority = dirs.size + 1,
                                    storage = storages.firstOrNull()?.reference ?: "local",
                                    libraryStorage = storages.firstOrNull()?.reference ?: "local",
                                    transferType = "link",
                                    monitorType = "downloader",
                                )
                            }
                        },
                    )
                    DropdownMenuItem(
                        text = { Text("新增存储") },
                        onClick = {
                            showAddMenu = false
                            showAddStorageSheet = true
                        },
                    )
                }
            }
        },
    ) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = margin,
                end = margin,
                top = 14.dp,
                bottom = bottomOverlayInset + 28.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            item(key = "scraping_policy") {
                CinematicPanel(padding = 0.dp, showsShadow = false) {
                    SimpleSettingRow("刮削策略", if (musicFeatureEnabled) "元数据、图片和歌词" else "元数据与图片") { editingScraping = true }
                }
            }
            item(key = "dirs_section") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("下载与媒体库整理目录", color = colors.textSecondary, fontSize = 13.sp)
                        if (isLoading && dirs.isEmpty()) {
                            ProvideSkeletonShimmer {
                                NativeSkeletonBlock(cornerRadius = 4.dp, role = SkeletonSurfaceRole.Bar, modifier = Modifier.size(width = 36.dp, height = 12.dp))
                            }
                        } else {
                            Text("${dirs.size} 项", color = colors.textMuted, fontSize = 12.sp)
                        }
                    }
                    if (isLoading && dirs.isEmpty()) {
                        NativeCardListSkeleton(
                            style = SkeletonCardStyle.FormPanel,
                            count = 2,
                            contentPadding = PaddingValues(0.dp),
                            scrollable = false,
                        )
                    } else if (directoryFailed) {
                        TextButton(onClick = { isLoading = true; scope.launch { reload() } }) { Text("目录读取失败，重新加载") }
                    } else if (dirs.isEmpty()) {
                        CinematicPanel(padding = 16.dp, showsShadow = false) {
                            Text("暂未配置整理目录，点击右上角「+」即可新增下载与媒体库映射目录。", color = colors.textSecondary, fontSize = 13.sp)
                        }
                    } else {
                        dirs.filter { musicFeatureEnabled || repository.allowsDirectory(it) }.forEach { d ->
                            val transferLabel = when (d.transferType.lowercase()) {
                                "link" -> "硬链接"
                                "softlink" -> "软链接"
                                "move" -> "移动"
                                "copy" -> "复制"
                                "reflink" -> "Reflink"
                                else -> d.transferType.ifBlank { "不整理" }
                            }
                            CinematicPanel(
                                padding = 16.dp,
                                modifier = Modifier.clickable(enabled = !isLoading && storages.isNotEmpty()) {
                                    isCreateMode = false
                                    editingDir = d
                                },
                            ) {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                        NativeAdaptiveBadge("#${d.priority}", tint = colors.brand)
                                        Spacer(Modifier.width(8.dp))
                                        Text(d.name, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                                        NativeAdaptiveBadge(transferLabel, tint = colors.success)
                                        Spacer(Modifier.width(4.dp))
                                        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                                    }
                                    if (d.mediaType.isNotBlank() || d.mediaCategory.isNotBlank()) {
                                        Text(listOf(d.mediaType, d.mediaCategory).filter { it.isNotBlank() }.joinToString(" · "), color = colors.textSecondary)
                                    }
                                    if (d.downloadPath.isNotBlank()) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            NativeEntityLogo(kind = "storage", value = StorageIdentity.find(storages, d.storage)?.type ?: d.storage, size = 22.dp, cornerRadius = 6.dp)
                                            Text(
                                                text = "${formatStorageLabel(d.storage, storages)} · ${d.downloadPath}",
                                                color = colors.textPrimary,
                                                fontSize = 13.sp,
                                                fontFamily = FontFamily.Monospace,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                    if (d.libraryPath.isNotBlank()) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            NativeEntityLogo(kind = "storage", value = StorageIdentity.find(storages, d.libraryStorage)?.type ?: d.libraryStorage, size = 22.dp, cornerRadius = 6.dp)
                                            Text(
                                                text = "${formatStorageLabel(d.libraryStorage, storages)} · ${d.libraryPath}",
                                                color = colors.textPrimary,
                                                fontSize = 13.sp,
                                                fontFamily = FontFamily.Monospace,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        if (d.monitorType.isNotBlank()) NativeAdaptiveBadge(if (d.monitorType == "downloader") "下载器监控" else "目录监控")
                                        if (d.renaming) NativeAdaptiveBadge("智能重命名")
                                        if (d.scraping) NativeAdaptiveBadge("自动刮削")
                                        if (d.notify) NativeAdaptiveBadge("通知")
                                    }
                                }
                            }
                            Spacer(Modifier.height(8.dp))
                        }
                    }
                }
            }

            item(key = "mounted_storages_section") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("存储管理", color = colors.textSecondary, fontSize = 13.sp)
                            if (isLoading && adminStorages.isEmpty()) {
                                ProvideSkeletonShimmer {
                                    NativeSkeletonBlock(cornerRadius = 4.dp, role = SkeletonSurfaceRole.Bar, modifier = Modifier.size(width = 36.dp, height = 12.dp))
                                }
                            } else {
                                Text("${adminStorages.size} 项", color = colors.textMuted, fontSize = 12.sp)
                            }
                        }
                        NativeAdaptivePill(
                            title = "新增存储",
                            selected = true,
                            icon = Icons.Rounded.Add,
                            onClick = { showAddStorageSheet = true },
                        )
                    }
                    if (isLoading && adminStorages.isEmpty()) {
                        NativeCardListSkeleton(
                            style = SkeletonCardStyle.IconRow,
                            count = 3,
                            contentPadding = PaddingValues(0.dp),
                            scrollable = false,
                        )
                    } else if (adminStorages.isEmpty()) {
                        CinematicPanel(padding = 18.dp, showsShadow = false) {
                            Text(
                                if (isLite) "暂未添加存储实例，点击「新增存储」添加。"
                                else "暂未添加存储实例，点击「新增存储」可挂载本地、阿里云盘、115网盘、RClone、OpenList、AList 或 SMB 共享。",
                                color = colors.textSecondary,
                                fontSize = 13.sp,
                            )
                        }
                    } else {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            adminStorages.forEachIndexed { idx, st ->
                                var menuOpen by remember(st.reference, idx) { mutableStateOf(false) }
                                val usage = storageUsages[st.reference]
                                val statusText = when {
                                    st.type == "local" -> "本地"
                                    st.isConfigured -> "已配置"
                                    else -> "未配置"
                                }
                                val statusTint = when {
                                    st.type == "local" -> colors.brand
                                    st.isConfigured -> colors.success
                                    else -> colors.warning
                                }
                                CinematicPanel(
                                    padding = 15.dp,
                                    modifier = Modifier.clickable { configuringStorage = st },
                                ) {
                                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            NativeEntityLogo(
                                                kind = "storage",
                                                value = st.type.ifBlank { st.name },
                                                size = 42.dp,
                                                cornerRadius = 11.dp,
                                            )
                                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                Text(
                                                    text = st.name,
                                                    color = colors.textPrimary,
                                                    fontSize = 15.5.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                                Text(
                                                    text = storageTypeDisplayName(st.type),
                                                    color = colors.textSecondary,
                                                    fontSize = 12.sp,
                                                )
                                            }
                                            NativeAdaptiveBadge(statusText, tint = statusTint)
                                            Box {
                                                IconButton(
                                                    onClick = { menuOpen = true },
                                                    modifier = Modifier.size(34.dp),
                                                ) {
                                                    Icon(Icons.Rounded.MoreVert, contentDescription = "更多操作", tint = colors.textSecondary, modifier = Modifier.size(20.dp))
                                                }
                                                DropdownMenu(
                                                    expanded = menuOpen,
                                                    onDismissRequest = { menuOpen = false },
                                                ) {
                                                    DropdownMenuItem(
                                                        text = { Text("重命名") },
                                                        onClick = {
                                                            menuOpen = false
                                                            renamingStorage = st
                                                        },
                                                    )
                                                    if (idx > 0) {
                                                        DropdownMenuItem(
                                                            text = { Text("上移") },
                                                            onClick = {
                                                                menuOpen = false
                                                                val reordered = adminStorages.toMutableList()
                                                                val moved = reordered.removeAt(idx)
                                                                reordered.add(idx - 1, moved)
                                                                commitStorageInstances(
                                                                    reordered.map { StorageInstancePayload(it.reference, it.type, it.name) },
                                                                    "已调整存储顺序",
                                                                )
                                                            },
                                                        )
                                                    }
                                                    if (idx < adminStorages.lastIndex) {
                                                        DropdownMenuItem(
                                                            text = { Text("下移") },
                                                            onClick = {
                                                                menuOpen = false
                                                                val reordered = adminStorages.toMutableList()
                                                                val moved = reordered.removeAt(idx)
                                                                reordered.add(idx + 1, moved)
                                                                commitStorageInstances(
                                                                    reordered.map { StorageInstancePayload(it.reference, it.type, it.name) },
                                                                    "已调整存储顺序",
                                                                )
                                                            },
                                                        )
                                                    }
                                                    if (st.type != "local") {
                                                        DropdownMenuItem(
                                                            text = { Text("重置配置") },
                                                            onClick = {
                                                                menuOpen = false
                                                                confirmResetStorage = st
                                                            },
                                                        )
                                                    }
                                                    if (st.type != "local") {
                                                        DropdownMenuItem(
                                                            text = { Text("删除", color = colors.danger) },
                                                            onClick = {
                                                                menuOpen = false
                                                                confirmDeleteStorage = st
                                                            },
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                        if (usage != null) {
                                            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                                Row(
                                                    modifier = Modifier.fillMaxWidth(),
                                                    horizontalArrangement = Arrangement.SpaceBetween,
                                                ) {
                                                    Text(
                                                        "已用 ${formatStorageBytes(usage.used)} / 共 ${formatStorageBytes(usage.total)}",
                                                        color = colors.textSecondary,
                                                        fontSize = 11.5.sp,
                                                    )
                                                    Text(
                                                        "可用 ${formatStorageBytes(usage.available)}",
                                                        color = colors.textMuted,
                                                        fontSize = 11.5.sp,
                                                    )
                                                }
                                                LinearProgressIndicator(
                                                    progress = { usage.usedRatio },
                                                    color = if (usage.usedRatio >= 0.9f) colors.danger else colors.accent,
                                                    trackColor = colors.chipFill,
                                                    modifier = Modifier.fillMaxWidth().height(6.dp).clip(CircleShape),
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    if (showAddStorageSheet) {
        StorageAddSheet(
            catalog = storageCatalog.filterNot { isLite && it.type == "rclone" },
            existingStorages = adminStorages,
            onDismiss = { showAddStorageSheet = false },
            onCreate = { payload, openConfigAfter ->
                showAddStorageSheet = false
                val next = adminStorages.map { StorageInstancePayload(it.reference, it.type, it.name) } + payload
                commitStorageInstances(
                    updated = next,
                    successMsg = "已新增存储「${payload.name}」",
                    openStorageIdAfter = if (openConfigAfter) payload.id else null,
                )
            },
        )
    }

    renamingStorage?.let { target ->
        StorageRenameSheet(
            storage = target,
            existingNames = adminStorages.map { it.name }.toSet(),
            onDismiss = { renamingStorage = null },
            onSaveName = { newName ->
                renamingStorage = null
                val next = adminStorages.map { item ->
                    val name = if (item.reference == target.reference) newName else item.name
                    StorageInstancePayload(item.reference, item.type, name)
                }
                commitStorageInstances(next, "已将存储重命名为「$newName」")
            },
        )
    }

    configuringStorage?.let { target ->
        StorageConfigSheet(
            repository = repository,
            storage = target,
            existingNames = adminStorages.map { it.name }.toSet(),
            onDismiss = { configuringStorage = null },
            onRename = { newName ->
                configuringStorage = null
                val next = adminStorages.map { item ->
                    val name = if (item.reference == target.reference) newName else item.name
                    StorageInstancePayload(item.reference, item.type, name)
                }
                commitStorageInstances(next, "已更新存储名称「$newName」")
            },
            onCompleted = { msg ->
                configuringStorage = null
                scope.launch {
                    reload()
                    snackbar?.showSnackbar(msg)
                }
            },
        )
    }

    confirmResetStorage?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmResetStorage = null },
            title = { Text("重置存储配置") },
            text = { Text("确定要清除「${target.name}」的认证凭据与连接参数吗？") },
            confirmButton = {
                TextButton(onClick = {
                    val resetting = target
                    confirmResetStorage = null
                    scope.launch {
                        val res = repository.manageStorage(resetting.reference, "reset_config")
                        reload()
                        snackbar?.showSnackbar(
                            if (res.isSuccess && res.getOrNull()?.success == true) "已重置「${resetting.name}」配置"
                            else res.getOrNull()?.message?.ifBlank { null } ?: res.exceptionOrNull()?.message ?: "重置失败",
                        )
                    }
                }) { Text("重置", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmResetStorage = null }) { Text("取消") } },
        )
    }

    confirmDeleteStorage?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDeleteStorage = null },
            title = { Text("确认删除存储") },
            text = { Text("确定要删除存储实例「${target.name}」吗？引用该存储的整理目录需同步调整。") },
            confirmButton = {
                TextButton(onClick = {
                    val deleting = target
                    confirmDeleteStorage = null
                    val next = adminStorages.filterNot { it.reference == deleting.reference }
                        .map { StorageInstancePayload(it.reference, it.type, it.name) }
                    commitStorageInstances(next, "已删除存储「${deleting.name}」")
                }) { Text("删除", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDeleteStorage = null }) { Text("取消") } },
        )
    }

    editingDir?.let { current ->
        var name by remember(current, isCreateMode) { mutableStateOf(current.name) }
        var priorityText by remember(current, isCreateMode) { mutableStateOf(current.priority.toString()) }
        var storage by remember(current, isCreateMode) { mutableStateOf(StorageIdentity.resolve(storages, current.storage)) }
        var downloadPath by remember(current, isCreateMode) { mutableStateOf(current.downloadPath) }
        var libraryStorage by remember(current, isCreateMode) { mutableStateOf(StorageIdentity.resolve(storages, current.libraryStorage)) }
        var libraryPath by remember(current, isCreateMode) { mutableStateOf(current.libraryPath) }
        var transferType by remember(current, isCreateMode) { mutableStateOf(current.transferType) }
        var monitorType by remember(current, isCreateMode) { mutableStateOf(current.monitorType) }
        var mediaType by remember(current) { mutableStateOf(current.mediaType) }
        var categoryId by remember(current) { mutableStateOf(current.mediaCategoryId) }
        var categoryPath by remember(current) { mutableStateOf(current.mediaCategory) }
        var categories by remember(owner, current) { mutableStateOf<List<DirectoryCategory>?>(null) }
        var categoryFailed by remember(owner, current) { mutableStateOf(false) }
        var attempt by remember(owner, current) { mutableStateOf(0) }
        var saveFailed by remember(current) { mutableStateOf(false) }
        var monitorMode by remember(current) { mutableStateOf(current.monitorMode) }
        var overwriteMode by remember(current) { mutableStateOf(current.overwriteMode) }
        var downloadType by remember(current) { mutableStateOf(current.downloadTypeFolder) }
        var downloadCategory by remember(current) { mutableStateOf(current.downloadCategoryFolder) }
        var libraryType by remember(current) { mutableStateOf(current.libraryTypeFolder) }
        var libraryCategory by remember(current) { mutableStateOf(current.libraryCategoryFolder) }
        LaunchedEffect(owner, current, attempt) {
            categoryFailed = false
            categories = repository.directoryCategories(owner).getOrNull()
            categoryFailed = categories == null
        }
        val choices = categories.orEmpty().filter { it.enabled && it.type == mediaType }
        val selected = DirectoryCategory.resolve(choices, mediaType, categoryId, categoryPath)
        val hasReference = categoryId.isNotBlank() || categoryPath.isNotBlank()
        val unresolved = hasReference && selected == null
        var renaming by remember(current, isCreateMode) { mutableStateOf(current.renaming) }
        var scraping by remember(current, isCreateMode) { mutableStateOf(current.scraping) }
        var notify by remember(current, isCreateMode) { mutableStateOf(current.notify) }
        var saving by remember { mutableStateOf(false) }
        val storageOpts = remember(storages, current) {
            (storages.map { it.reference } + listOf(current.storage, current.libraryStorage).map { StorageIdentity.resolve(storages, it) }).distinct()
        }
        var transferAttempt by remember(current) { mutableStateOf(0) }
        var modes by remember(owner, current, storage, libraryStorage, transferAttempt) { mutableStateOf<Map<String, String>?>(null) }
        var transferFailed by remember(owner, current, storage, libraryStorage, transferAttempt) { mutableStateOf(false) }
        LaunchedEffect(owner, current, storage, libraryStorage, transferAttempt) {
            val choices = repository.directoryTransfers(owner, storage, libraryStorage).getOrNull()
            ensureActive()
            transferFailed = choices == null
            if (choices != null && transferType !in choices) transferType = if ("copy" in choices) "copy" else ""
            modes = choices
        }
        NativeGlassSheet(onDismissRequest = { if (!saving) editingDir = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text(if (isCreateMode) "新增整理目录" else "编辑整理目录", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                NativeFormSection(title = "基本信息") {
                    NativeFormInputRow(label = "目录名称", value = name, onValueChange = { name = it }, placeholder = "例如：电影下载")
                    NativeFormDivider()
                    NativeFormInputRow(label = "优先级", value = priorityText, onValueChange = { priorityText = it.filter(Char::isDigit) }, placeholder = "0", monospace = true)
                }
                NativeFormSection(title = "适用范围") {
                    SubscriptionChoice("媒体类型", mediaType, mapOf("" to "全部", "电影" to "电影", "电视剧" to "电视剧", "音乐" to "音乐")
                        .filterKeys { musicFeatureEnabled || it != "音乐" }, !saving) { type ->
                        if (mediaType != type) {
                            mediaType = type
                            categoryId = ""
                            categoryPath = ""
                            if (type.isNotBlank()) { downloadType = false; libraryType = false }
                        }
                    }
                    if (mediaType.isNotBlank() || hasReference) {
                        NativeFormDivider()
                        SubscriptionChoice("媒体分类", selected?.id ?: categoryId.ifBlank { categoryPath },
                            mapOf("" to "全部") + choices.associate { it.id to it.label }, !saving && categories != null) { id ->
                            if (selected?.id != id) {
                                categoryId = id
                                categoryPath = ""
                                if (id.isNotBlank()) { downloadCategory = false; libraryCategory = false }
                            }
                        }
                        if (categoryFailed) TextButton(onClick = { attempt++ }) { Text("分类读取失败，重试") }
                        else if (unresolved && categories != null) Text("分类已失效或不唯一，请重新选择", color = colors.danger, modifier = Modifier.padding(14.dp))
                    }
                }
                Text("下载源存储", color = colors.textSecondary, fontSize = 12.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    storageOpts.forEach { st ->
                        NativeAdaptivePill(
                            title = formatStorageLabel(st, storages),
                            selected = storage == st,
                            leadingContent = {
                                NativeEntityLogo(kind = "storage", value = StorageIdentity.find(storages, st)?.type ?: st, size = 18.dp, cornerRadius = 5.dp)
                            },
                            onClick = { storage = st },
                        )
                    }
                }
                Text("媒体库目标存储", color = colors.textSecondary, fontSize = 12.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    storageOpts.forEach { st ->
                        NativeAdaptivePill(
                            title = formatStorageLabel(st, storages),
                            selected = libraryStorage == st,
                            leadingContent = {
                                NativeEntityLogo(kind = "storage", value = StorageIdentity.find(storages, st)?.type ?: st, size = 18.dp, cornerRadius = 5.dp)
                            },
                            onClick = { libraryStorage = st },
                        )
                    }
                }
                NativeFormSection(title = "目录路径") {
                    NativeFormInputRow(label = "下载目录路径", value = downloadPath, onValueChange = { downloadPath = it }, placeholder = "/downloads/movies", monospace = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = "媒体库目录路径", value = libraryPath, onValueChange = { libraryPath = it }, placeholder = "/media/movies", monospace = true)
                }
                Text("整理方式", color = colors.textSecondary, fontSize = 12.5.sp)
                if (transferFailed) {
                    TextButton(onClick = { transferAttempt++ }) { Text("整理方式读取失败，重试") }
                } else if (modes == null) {
                    Text("正在读取整理方式", color = colors.textSecondary)
                } else {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        modes.orEmpty().forEach { (key, label) ->
                            NativeAdaptivePill(label, selected = transferType == key, onClick = { transferType = key })
                        }
                    }
                }
                Text("监控方式", color = colors.textSecondary, fontSize = 12.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("downloader" to "下载器监控", "monitor" to "目录监控", "" to "不监控").forEach { (k, lbl) ->
                        NativeAdaptivePill(lbl, selected = monitorType == k, onClick = { monitorType = k })
                    }
                }
                NativeFormSection(title = "整理选项") {
                    if (monitorType == "monitor") {
                        SubscriptionChoice("监控模式", monitorMode, mapOf("fast" to "性能模式", "compatibility" to "兼容模式"), !saving) { monitorMode = it }
                        NativeFormDivider()
                    }
                    SubscriptionChoice("覆盖模式", overwriteMode, mapOf("" to "默认", "never" to "从不覆盖", "size" to "按文件大小覆盖",
                        "always" to "总是覆盖", "latest" to "仅保留最新版本"), !saving) { overwriteMode = it }
                    NativeFormDivider()
                    if (mediaType.isEmpty()) {
                        NativeFormToggleRow("下载按类型建子目录", downloadType, { downloadType = it }, enabled = !saving)
                        NativeFormDivider()
                        NativeFormToggleRow("媒体库按类型建子目录", libraryType, { libraryType = it }, enabled = !saving)
                        NativeFormDivider()
                    }
                    if (!hasReference) {
                        NativeFormToggleRow("下载按分类建子目录", downloadCategory, { downloadCategory = it }, enabled = !saving)
                        NativeFormDivider()
                        NativeFormToggleRow("媒体库按分类建子目录", libraryCategory, { libraryCategory = it }, enabled = !saving)
                        NativeFormDivider()
                    }
                    NativeFormToggleRow(label = "智能重命名", checked = renaming, onCheckedChange = { renaming = it })
                    NativeFormDivider()
                    NativeFormToggleRow(label = "自动刮削元数据", checked = scraping, onCheckedChange = { scraping = it })
                    NativeFormDivider()
                    NativeFormToggleRow(label = "整理完成通知", checked = notify, onCheckedChange = { notify = it })
                }
                if (saveFailed) Text("保存失败，请核对目录和分类后重试", color = colors.danger)
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (!isCreateMode) {
                        Button(
                            onClick = { confirmDelete = current }, enabled = !saving,
                            colors = ButtonDefaults.buttonColors(containerColor = colors.danger.copy(alpha = 0.18f), contentColor = colors.danger),
                            shape = CircleShape,
                            modifier = Modifier.height(48.dp),
                        ) {
                            Icon(Icons.Rounded.Delete, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("删除", fontWeight = FontWeight.Bold)
                        }
                    }
                    Button(
                        enabled = !saving && !unresolved && transferType in modes.orEmpty() && name.isNotBlank() && priorityText.toIntOrNull() != null,
                        onClick = {
                            if (saving) return@Button
                            saving = true
                            saveFailed = false
                            scope.launch {
                                val ok = repository.saveDirectory(
                                    item = current.copy(
                                        name = name,
                                        priority = priorityText.toIntOrNull() ?: current.priority,
                                        storage = storage,
                                        downloadPath = downloadPath,
                                        libraryStorage = libraryStorage,
                                        libraryPath = libraryPath,
                                        transferType = transferType,
                                        monitorType = monitorType, monitorMode = monitorMode, overwriteMode = overwriteMode,
                                        mediaType = mediaType, mediaCategoryId = selected?.id.orEmpty(), mediaCategory = selected?.path.orEmpty(),
                                        downloadTypeFolder = downloadType, downloadCategoryFolder = downloadCategory,
                                        libraryTypeFolder = libraryType, libraryCategoryFolder = libraryCategory,
                                        renaming = renaming,
                                        scraping = scraping,
                                        notify = notify,
                                    ),
                                    originalName = if (isCreateMode) null else current.name, owner = owner,
                                )
                                saving = false
                                if (!ok) { saveFailed = true; return@launch }
                                editingDir = null
                                reload()
                                snackbar?.showSnackbar(if (ok) "已保存目录「$name」" else "保存失败，请检查配置")
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                        shape = CircleShape,
                        modifier = Modifier.weight(1f).height(48.dp),
                    ) {
                        Text(if (saving) "保存中..." else "保存配置", fontWeight = FontWeight.Bold)
                    }
                }
                Spacer(Modifier.height(18.dp))
            }
        }
    }

    confirmDelete?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDelete = null },
            title = { Text("确认删除目录") },
            text = { Text("确定要删除目录配置「${target.name}」吗？") },
            confirmButton = {
                TextButton(onClick = {
                    val deleting = target
                    confirmDelete = null
                    editingDir = null
                    scope.launch {
                        val ok = repository.deleteDirectory(deleting, owner)
                        reload()
                        snackbar?.showSnackbar(if (ok) "已删除目录「${deleting.name}」" else "删除失败")
                    }
                }) { Text("删除", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = null }) { Text("取消") } },
        )
    }
}

/**
 * 播放偏好原生配置页（统一采用 `ExpressiveTintedScaffold` + 表现力胶囊选择器，真实读写 `PlaybackPreferencesStore` 并联动 `NativePlayerScreen`）。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun PlaybackPreferencesScreen(
    repository: MoviePilotRepository? = null,
    onBack: () -> Unit,
    onOpenSubtitleFonts: () -> Unit = {},
    onOpenPlaybackInfo: () -> Unit = {},
) {
    val musicFeatureEnabled = repository?.musicEnabled?.collectAsState()?.value ?: true
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val store = remember(context) { PlaybackPreferencesStore(context) }
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current

    var bindings by remember { mutableStateOf<List<MediaServerAccountBindingDto>>(emptyList()) }
    var bindingsLoading by remember { mutableStateOf(repository != null) }
    var bindingsError by remember { mutableStateOf<String?>(null) }
    var activeBindTarget by remember { mutableStateOf<MediaServerAccountBindingDto?>(null) }
    var pendingUnbindTarget by remember { mutableStateOf<MediaServerAccountBindingDto?>(null) }
    var isUnbinding by remember { mutableStateOf(false) }

    val currentSession = repository?.session?.collectAsState()?.value
    val isAdmin = (currentSession as? SessionState.Authenticated)?.permissions?.admin == true
    var showDanmakuAdminSheet by remember { mutableStateOf(false) }
    var danmakuConfigSummary by remember { mutableStateOf<DanmakuConfigDto?>(null) }

    suspend fun reloadDanmakuSummary() {
        val repo = repository ?: return
        if (!isAdmin) return
        repo.fetchDanmakuConfig().onSuccess { danmakuConfigSummary = it }
    }

    suspend fun reloadBindings() {
        val repo = repository ?: return
        bindingsLoading = true
        bindingsError = null
        repo.fetchMediaServerAccountBindings()
            .onSuccess { bindings = it }
            .onFailure { bindingsError = it.message ?: "加载媒体服务器同步状态失败" }
        bindingsLoading = false
    }

    LaunchedEffect(repository, isAdmin) {
        if (repository != null) {
            reloadBindings()
            if (isAdmin) {
                reloadDanmakuSummary()
            }
        }
    }

    val qualities = remember { listOf("自适应原画", "4K 原盘", "1080p", "720p") }
    val speeds = remember {
        listOf(
            0.5f to "0.5x",
            0.75f to "0.75x",
            1.0f to "1.0x",
            1.25f to "1.25x",
            1.5f to "1.5x",
            2.0f to "2.0x",
        )
    }
    val resizeModes = remember { listOf(0 to "等比适应", 1 to "裁切铺满", 2 to "拉伸全屏") }
    val engineChoices = remember {
        listOf(
            Triple("auto", "自动选择（推荐）", "常规媒体走 Media3 省电秒开；MKV、多声道原盘或特效字幕自动切换 MPV 全能内核"),
            Triple("native", "系统原生（Media3）", "起播最快、最省电，原生支持画中画与 MediaCodec 硬解"),
            Triple("enhanced", "全能增强（MPV）", "全格式直播，支持视频软解、完整 ASS 动漫特效与 PGS 蓝光字幕"),
        )
    }
    val decodeChoices = remember {
        listOf(
            "hw_auto" to "硬件解码优先",
            "sw_force" to "强制软件解码",
        )
    }
    val bufferChoices = remember {
        listOf(
            "standard" to "标准",
            "large" to "大缓冲（4K / STRM）",
        )
    }
    val surfaceChoices = remember {
        listOf(
            "surface" to "SurfaceView（推荐）",
            "texture" to "TextureView",
        )
    }
    val subtitleScaleChoices = remember {
        listOf(
            0.85f to "小",
            1.0f to "标准",
            1.15f to "大",
            1.3f to "特大",
        )
    }
    // 字体管理放到独立二级页，这里只显示概况入口。
    val fontSummary = subtitleFontSummary()
    var showAdvancedPlayback by remember { mutableStateOf(false) }

    ExpressiveTintedScaffold(
        title = "播放偏好",
        subtitle = store.summaryText(rememberMoviePilotStrings()),
        onBack = onBack,
    ) {
        PullToRefreshBox(
            isRefreshing = repository != null && bindingsLoading && bindings.isNotEmpty(),
            onRefresh = { if (repository != null) scope.launch { reloadBindings() } },
            modifier = Modifier.fillMaxSize(),
        ) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = margin,
                end = margin,
                top = 14.dp,
                bottom = bottomOverlayInset + 28.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item(key = "playback_engine_section") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "字幕与高级参数",
                        color = colors.textSecondary,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                    CinematicPanel(padding = 16.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("字幕字号", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    subtitleScaleChoices.forEach { (scale, label) ->
                                        NativeAdaptivePill(
                                            title = label,
                                            selected = kotlin.math.abs(store.subtitleScale - scale) < 0.03f,
                                            onClick = { store.updateSubtitleScale(scale) },
                                        )
                                    }
                                }
                            }
                            HorizontalDivider(color = colors.divider)
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { showAdvancedPlayback = !showAdvancedPlayback }
                                    .padding(vertical = 2.dp),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text("高级选项", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                    Text(
                                        "内核、解码、缓冲与渲染视图（一般保持默认）",
                                        color = colors.textMuted,
                                        fontSize = 12.sp,
                                    )
                                }
                                Text(
                                    if (showAdvancedPlayback) "收起" else "展开",
                                    color = colors.accent,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                            if (showAdvancedPlayback) {
                                HorizontalDivider(color = colors.divider)
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text("播放内核", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                    FlowRow(
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        engineChoices.forEach { (id, label, _) ->
                                            NativeAdaptivePill(
                                                title = label,
                                                selected = store.videoEngine == id,
                                                onClick = { store.updateVideoEngine(id) },
                                            )
                                        }
                                    }
                                    val currentEngineDesc = engineChoices.firstOrNull { it.first == store.videoEngine }?.third.orEmpty()
                                    if (currentEngineDesc.isNotBlank()) {
                                        Text(currentEngineDesc, color = colors.textMuted, fontSize = 12.sp)
                                    }
                                }
                                HorizontalDivider(color = colors.divider)
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text("解码模式", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                    FlowRow(
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        decodeChoices.forEach { (id, label) ->
                                            NativeAdaptivePill(
                                                title = label,
                                                selected = store.decodeMode == id,
                                                onClick = { store.updateDecodeMode(id) },
                                            )
                                        }
                                    }
                                    if (store.videoEngine == "native" && store.decodeMode == "sw_force") {
                                        Text(
                                            "仅全能增强内核（MPV）支持视频软解；当前已固定系统原生内核，建议切为自动选择或全能增强内核。",
                                            color = colors.warning,
                                            fontSize = 12.sp,
                                        )
                                    } else {
                                        Text(
                                            "遇到异常片源花屏或黑屏时可切换强制软件解码，自动模式下将优先交由 MPV 软解。",
                                            color = colors.textMuted,
                                            fontSize = 12.sp,
                                        )
                                    }
                                }
                                HorizontalDivider(color = colors.divider)
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text("网络缓冲", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                    FlowRow(
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        bufferChoices.forEach { (id, label) ->
                                            NativeAdaptivePill(
                                                title = label,
                                                selected = store.bufferProfile == id,
                                                onClick = { store.updateBufferProfile(id) },
                                            )
                                        }
                                    }
                                }
                                HorizontalDivider(color = colors.divider)
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text("渲染视图（Media3）", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                    FlowRow(
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        surfaceChoices.forEach { (id, label) ->
                                            NativeAdaptivePill(
                                                title = label,
                                                selected = store.surfaceType == id,
                                                onClick = { store.updateSurfaceType(id) },
                                            )
                                        }
                                    }
                                    Text(
                                        "SurfaceView 功耗更低且支持 HDR 直通；折叠屏切换动画黑闪时可改用 TextureView。",
                                        color = colors.textMuted,
                                        fontSize = 12.sp,
                                    )
                                }
                            }
                        }
                    }
                }
            }
            item(key = "subtitle_fonts") {
                CinematicPanel(padding = 0.dp, showsShadow = false) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onOpenSubtitleFonts() }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(3.dp),
                        ) {
                            Text(
                                "字幕字体",
                                color = colors.textPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Medium,
                            )
                            Text(
                                when {
                                    fontSummary.count == 0 -> "使用系统字体；可导入自定义字体"
                                    !fontSummary.enabled -> "${fontSummary.count} 个自定义字体 · 已关闭，当前用系统字体"
                                    else -> "${fontSummary.count} 个自定义字体 · ${formatFontBytes(fontSummary.totalBytes)}"
                                },
                                color = colors.textMuted,
                                fontSize = 12.sp,
                            )
                        }
                        Icon(
                            Icons.Rounded.ChevronRight,
                            contentDescription = null,
                            tint = colors.textMuted,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
            }
            item(key = "playback_info_panel") {
                CinematicPanel(padding = 0.dp, showsShadow = false) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onOpenPlaybackInfo() }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(3.dp),
                        ) {
                            Text(
                                "播放信息面板",
                                color = colors.textPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Medium,
                            )
                            Text(
                                store.infoSummaryText,
                                color = colors.textMuted,
                                fontSize = 12.sp,
                            )
                        }
                        Icon(
                            Icons.Rounded.ChevronRight,
                            contentDescription = null,
                            tint = colors.textMuted,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
            }
            item(key = "playback_switches") {
                CinematicPanel(padding = 0.dp, showsShadow = false) {
                    Column {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("夜间模式 / 人声增强", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Text("开启轻量动态范围压缩，抬升人物对白并压低爆炸尖峰音量", color = colors.textMuted, fontSize = 12.sp)
                            }
                            Switch(
                                checked = store.audioNightMode,
                                onCheckedChange = { store.updateAudioNightMode(it) },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("忽略 ASS 字幕特效样式", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Text("剥离 ASS/SSA 字幕花字与定位特效，统一按简洁样式显示", color = colors.textMuted, fontSize = 12.sp)
                            }
                            Switch(
                                checked = store.ignoreAssStyle,
                                onCheckedChange = { store.updateIgnoreAssStyle(it) },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("默认调用外部播放器", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Text("点播影片时优先使用外部播放器；鉴权由本机转发，外部观看进度不回传", color = colors.textMuted, fontSize = 12.sp)
                            }
                            Switch(
                                checked = store.defaultExternalPlayer,
                                onCheckedChange = { store.updateDefaultExternalPlayer(it) },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("已记住的外部播放器", color = colors.textPrimary, fontSize = 15.sp)
                                Text(
                                    store.preferredExternalPlayerLabel.ifBlank { "每次播放时选择" },
                                    color = colors.textMuted, fontSize = 12.sp,
                                )
                            }
                            TextButton(
                                enabled = store.preferredExternalPlayer.isNotBlank(),
                                onClick = { store.clearPreferredExternalPlayer() },
                            ) { Text("清除选择") }
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("切后台自动画中画（PiP）", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Text("视频播放中返回桌面时按画面比例自动进入悬浮小窗", color = colors.textMuted, fontSize = 12.sp)
                            }
                            Switch(
                                checked = store.autoPip,
                                onCheckedChange = { store.updateAutoPip(it) },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("STRM 直链播放", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Text("开启后遇到 .strm 条目直接连接源站 HTTP(S) 直链，不可达时自动回退代理", color = colors.textMuted, fontSize = 12.sp)
                            }
                            Switch(
                                checked = store.strmDirectPlay,
                                onCheckedChange = { store.updateStrmDirectPlay(it) },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("媒体服务器直连优先", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Text("已绑定个人账号的 Emby / Jellyfin / Plex 在直连可达时优先直连播放，不可达或失败时自动回退后台中转", color = colors.textMuted, fontSize = 12.sp)
                            }
                            Switch(
                                checked = store.directPlay,
                                onCheckedChange = { store.updateDirectPlay(it) },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("蓝光原盘", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Text("总开关：关闭后不检测蓝光碟，也不显示蓝光原盘与蓝光菜单入口，一切按普通视频播放", color = colors.textMuted, fontSize = 12.sp)
                            }
                            Switch(
                                checked = store.blurayDiscEnabled,
                                onCheckedChange = { store.updateBlurayDiscEnabled(it) },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("优先匹配中文字幕", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Text("自动检测并启用简体/繁体中文内嵌与外挂字幕轨道", color = colors.textMuted, fontSize = 12.sp)
                            }
                            Switch(
                                checked = store.preferChineseSub,
                                onCheckedChange = { store.updatePreferChineseSub(it) },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text("移动数据网络播放提醒", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                Text("使用蜂窝移动数据在线播放音视频流前弹窗确认", color = colors.textMuted, fontSize = 12.sp)
                            }
                            Switch(
                                checked = store.cellularWarn,
                                onCheckedChange = { store.updateCellularWarn(it) },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        if (musicFeatureEnabled) {
                            Row(
                                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text("音乐返回保留迷你播控条", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                    Text("音频全屏页按返回键收起为底部悬浮迷你条，关闭则直接停止", color = colors.textMuted, fontSize = 12.sp)
                                }
                                Switch(
                                    checked = store.keepMusicMiniBar,
                                    onCheckedChange = { store.updateKeepMusicMiniBar(it) },
                                    colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                                )
                            }
                        }
                    }
                }
            }
            item(key = "playback_pills") {
                CinematicPanel(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("默认清晰度", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                qualities.forEach { q ->
                                    NativeAdaptivePill(
                                        title = q,
                                        selected = store.defaultQuality == q,
                                        onClick = { store.updateDefaultQuality(q) },
                                    )
                                }
                            }
                        }
                        HorizontalDivider(color = colors.divider)
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text("默认视频倍速", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                            Text("默认播放速度仅对视频生效", color = colors.textMuted, fontSize = 12.sp)
                            Spacer(Modifier.height(2.dp))
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                speeds.forEach { (spd, label) ->
                                    NativeAdaptivePill(
                                        title = label,
                                        selected = kotlin.math.abs(store.defaultSpeed - spd) < 0.01f,
                                        onClick = { store.updateDefaultSpeed(spd) },
                                    )
                                }
                            }
                        }
                        HorizontalDivider(color = colors.divider)
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("默认画面比例", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                resizeModes.forEach { (modeIdx, label) ->
                                    NativeAdaptivePill(
                                        title = label,
                                        selected = store.defaultResizeMode == modeIdx,
                                        onClick = { store.updateDefaultResizeMode(modeIdx) },
                                    )
                                }
                            }
                        }
                    }
                }
            }
            if (repository != null) {
                item(key = "media_server_progress_sync") {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                "媒体服务器进度同步",
                                color = colors.textSecondary,
                                fontSize = 13.5.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                        CinematicPanel(padding = 0.dp, showsShadow = false) {
                            when {
                                bindingsLoading && bindings.isEmpty() -> {
                                    Row(
                                        modifier = Modifier.fillMaxWidth().padding(16.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        CircularProgressIndicator(
                                            modifier = Modifier.size(18.dp),
                                            strokeWidth = 2.dp,
                                            color = colors.accent,
                                        )
                                        Text("正在加载媒体服务器同步状态…", color = colors.textSecondary, fontSize = 14.sp)
                                    }
                                }
                                bindingsError != null && bindings.isEmpty() -> {
                                    Column(
                                        modifier = Modifier.fillMaxWidth().padding(16.dp),
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(bindingsError.orEmpty(), color = colors.danger, fontSize = 13.5.sp)
                                        TextButton(onClick = { scope.launch { reloadBindings() } }) {
                                            Text("重试", color = colors.accent)
                                        }
                                    }
                                }
                                bindings.isEmpty() -> {
                                    Text(
                                        "暂无已启用的媒体服务器",
                                        color = colors.textMuted,
                                        fontSize = 14.sp,
                                        modifier = Modifier.fillMaxWidth().padding(16.dp),
                                    )
                                }
                                else -> {
                                    Column {
                                        bindings.filter { musicFeatureEnabled || it.serverType.lowercase() != "navidrome" }.forEachIndexed { idx, item ->
                                            if (idx > 0) {
                                                HorizontalDivider(
                                                    color = colors.divider,
                                                    modifier = Modifier.padding(horizontal = 16.dp),
                                                )
                                            }
                                            MediaServerBindingRow(
                                                item = item,
                                                isUnbinding = isUnbinding,
                                                onBindClick = { activeBindTarget = item },
                                                onUnbindClick = { pendingUnbindTarget = item },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        Text(
                            "绑定 Emby、Jellyfin 或 Plex 个人账号后，播放进度将实时同步到媒体服务器「正在播放」仪表盘；密码仅用于一次性换取令牌，绝不保存在设备或服务端。",
                            color = colors.textMuted,
                            fontSize = 12.sp,
                            modifier = Modifier.padding(horizontal = 4.dp),
                        )
                    }
                }
                if (isAdmin) {
                    item(key = "danmaku_admin_service_config") {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(
                                "弹幕服务（管理员）",
                                color = colors.textSecondary,
                                fontSize = 13.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.padding(horizontal = 4.dp),
                            )
                            CinematicPanel(padding = 0.dp, showsShadow = false) {
                                val cfg = danmakuConfigSummary
                                val statusText = when {
                                    cfg == null -> "配置兼容 DandanPlay 协议的第三方弹幕服务地址与缓存策略"
                                    cfg.enabled && cfg.apiBaseUrl.isNotBlank() ->
                                        "已启用 · ${cfg.apiBaseUrl} · 缓存 ${cfg.cacheStats.fileCount} 集"
                                    cfg.enabled -> "已启用（尚未填写上游地址）"
                                    else -> "未启用 · 点击配置自定义弹幕服务与鉴权凭据"
                                }
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { showDanmakuAdminSheet = true }
                                        .padding(horizontal = 16.dp, vertical = 14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Column(
                                        modifier = Modifier.weight(1f),
                                        verticalArrangement = Arrangement.spacedBy(3.dp),
                                    ) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        ) {
                                            Text(
                                                "弹幕服务配置",
                                                color = colors.textPrimary,
                                                fontSize = 15.sp,
                                                fontWeight = FontWeight.Medium,
                                            )
                                            if (cfg != null) {
                                                NativeAdaptiveBadge(
                                                    text = if (cfg.enabled) "已启用" else "未启用",
                                                    tint = if (cfg.enabled) Color(0xFF2E9E5B) else colors.textMuted,
                                                )
                                            }
                                        }
                                        Text(
                                            statusText,
                                            color = colors.textMuted,
                                            fontSize = 12.sp,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    Icon(
                                        Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                                        contentDescription = null,
                                        tint = colors.textMuted,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        }
    }

    if (repository != null && isAdmin && showDanmakuAdminSheet) {
        DanmakuAdminConfigSheet(
            repository = repository,
            initialConfig = danmakuConfigSummary,
            onUpdated = { updated ->
                danmakuConfigSummary = updated
            },
            onDismiss = { showDanmakuAdminSheet = false },
        )
    }

    val bindTarget = activeBindTarget
    if (repository != null && bindTarget != null) {
        MediaServerAccountBindSheet(
            repository = repository,
            target = bindTarget,
            onDismiss = { activeBindTarget = null },
            onBound = { updated ->
                bindings = bindings.map { if (it.server == updated.server) updated else it }
                activeBindTarget = null
                scope.launch {
                    snackbar?.showSnackbar("已绑定 ${updated.server}，实时会话同步已启用")
                }
            },
        )
    }

    val unbindTarget = pendingUnbindTarget
    if (repository != null && unbindTarget != null) {
        AlertDialog(
            onDismissRequest = { if (!isUnbinding) pendingUnbindTarget = null },
            title = { Text("解除 ${unbindTarget.server} 绑定？") },
            text = { Text("解绑后将清除已保存的个人同步令牌，恢复为服务器默认进度同步模式。") },
            dismissButton = {
                TextButton(
                    onClick = { pendingUnbindTarget = null },
                    enabled = !isUnbinding,
                ) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    enabled = !isUnbinding,
                    onClick = {
                        isUnbinding = true
                        scope.launch {
                            val res = repository.unbindMediaServerAccount(unbindTarget.server)
                            isUnbinding = false
                            pendingUnbindTarget = null
                            res.onSuccess { msg ->
                                reloadBindings()
                                snackbar?.showSnackbar(msg)
                            }.onFailure { err ->
                                snackbar?.showSnackbar(err.message ?: "解绑失败")
                            }
                        }
                    },
                ) {
                    Text("确认解绑", color = colors.danger)
                }
            },
        )
    }
}

/** 管理员专属弹幕服务配置半弹窗（对齐 `/api/v1/danmaku/config*` 完整字段与缓存管理）。 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun DanmakuAdminConfigSheet(
    repository: MoviePilotRepository,
    initialConfig: DanmakuConfigDto?,
    onUpdated: (DanmakuConfigDto) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current

    var loading by remember { mutableStateOf(initialConfig == null) }
    var busy by remember { mutableStateOf(false) }
    var feedback by remember { mutableStateOf<String?>(null) }
    var feedbackIsError by remember { mutableStateOf(false) }

    var enabled by remember { mutableStateOf(initialConfig?.enabled ?: false) }
    var apiBaseUrl by remember { mutableStateOf(initialConfig?.apiBaseUrl.orEmpty()) }
    var authMode by remember { mutableStateOf(initialConfig?.authMode ?: "none") }
    var appId by remember { mutableStateOf(initialConfig?.appId.orEmpty()) }
    var appSecret by remember { mutableStateOf("") }
    var hasAppSecret by remember { mutableStateOf(initialConfig?.hasAppSecret ?: false) }
    var clearAppSecret by remember { mutableStateOf(false) }
    var tokenHeader by remember { mutableStateOf(initialConfig?.tokenHeader ?: "Authorization") }
    var tokenPrefix by remember { mutableStateOf(initialConfig?.tokenPrefix ?: "Bearer ") }
    var tokenValue by remember { mutableStateOf("") }
    var hasToken by remember { mutableStateOf(initialConfig?.hasToken ?: false) }
    var clearToken by remember { mutableStateOf(false) }
    var withRelated by remember { mutableStateOf(initialConfig?.withRelated ?: true) }
    var chConvert by remember { mutableIntStateOf(initialConfig?.chConvert ?: 1) }
    var cacheTtlHoursText by remember { mutableStateOf((initialConfig?.cacheTtlHours ?: 24).toString()) }
    var cacheMaxMbText by remember { mutableStateOf((initialConfig?.cacheMaxMb ?: 512).toString()) }
    var timeoutSecondsText by remember { mutableStateOf((initialConfig?.timeoutSeconds ?: 10).toString()) }
    var useProxy by remember { mutableStateOf(initialConfig?.useProxy ?: false) }
    var verifyTls by remember { mutableStateOf(initialConfig?.verifyTls ?: true) }
    var cacheFiles by remember { mutableIntStateOf(initialConfig?.cacheStats?.fileCount ?: 0) }
    var cacheBytes by remember { mutableStateOf(initialConfig?.cacheStats?.totalBytes ?: 0L) }
    var cacheMaxMbStat by remember { mutableIntStateOf(initialConfig?.cacheStats?.maxMb ?: 512) }

    fun applyDto(cfg: DanmakuConfigDto) {
        enabled = cfg.enabled
        apiBaseUrl = cfg.apiBaseUrl
        authMode = cfg.authMode
        appId = cfg.appId
        appSecret = ""
        hasAppSecret = cfg.hasAppSecret
        clearAppSecret = false
        tokenHeader = cfg.tokenHeader.ifBlank { "Authorization" }
        tokenPrefix = cfg.tokenPrefix
        tokenValue = ""
        hasToken = cfg.hasToken
        clearToken = false
        withRelated = cfg.withRelated
        chConvert = cfg.chConvert
        cacheTtlHoursText = cfg.cacheTtlHours.toString()
        cacheMaxMbText = cfg.cacheMaxMb.toString()
        timeoutSecondsText = cfg.timeoutSeconds.toString()
        useProxy = cfg.useProxy
        verifyTls = cfg.verifyTls
        cacheFiles = cfg.cacheStats.fileCount
        cacheBytes = cfg.cacheStats.totalBytes
        cacheMaxMbStat = cfg.cacheStats.maxMb
    }

    LaunchedEffect(Unit) {
        loading = true
        repository.fetchDanmakuConfig()
            .onSuccess {
                applyDto(it)
                onUpdated(it)
            }
            .onFailure {
                feedbackIsError = true
                feedback = it.message ?: "读取弹幕服务配置失败"
            }
        loading = false
    }

    fun buildPayloadJson(): String {
        val obj = JSONObject()
        obj.put("enabled", enabled)
        obj.put("api_base_url", apiBaseUrl.trim())
        obj.put("auth_mode", authMode)
        obj.put("app_id", appId.trim())
        if (appSecret.isNotEmpty()) {
            obj.put("app_secret", appSecret)
        }
        if (clearAppSecret) {
            obj.put("clear_app_secret", true)
        }
        obj.put("token_header", tokenHeader.trim().ifBlank { "Authorization" })
        obj.put("token_prefix", tokenPrefix)
        if (tokenValue.isNotEmpty()) {
            obj.put("token", tokenValue)
        }
        if (clearToken) {
            obj.put("clear_token", true)
        }
        obj.put("with_related", withRelated)
        obj.put("ch_convert", chConvert)
        obj.put("cache_ttl_hours", (cacheTtlHoursText.toIntOrNull() ?: 24).coerceIn(1, 720))
        obj.put("cache_max_mb", (cacheMaxMbText.toIntOrNull() ?: 512).coerceIn(32, 4096))
        obj.put("timeout_seconds", (timeoutSecondsText.toIntOrNull() ?: 10).coerceIn(3, 30))
        obj.put("use_proxy", useProxy)
        obj.put("verify_tls", verifyTls)
        return obj.toString()
    }

    val authModes = listOf(
        "none" to "无鉴权",
        "dandanplay_v2" to "弹弹play 签名",
        "header_token" to "请求头 Token",
    )
    val chConvertModes = listOf(
        0 to "原文",
        1 to "简体中文",
        2 to "繁体中文",
    )

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("弹幕服务配置", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            Text(
                "仅管理员可配置。MoviePilot 不内置默认弹幕接口，请填写您自建或经授权的 DandanPlay 协议兼容弹幕服务地址。",
                color = colors.textSecondary,
                fontSize = 12.sp,
            )

            if (loading) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.padding(vertical = 12.dp),
                ) {
                    CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp, color = colors.accent)
                    Text("正在加载服务端弹幕配置…", color = colors.textSecondary, fontSize = 13.5.sp)
                }
            } else {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("启用弹幕服务", color = colors.textPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
                        Text("关闭后播放器不展示弹幕按钮，也不发起任何上游请求", color = colors.textMuted, fontSize = 11.5.sp)
                    }
                    Switch(
                        checked = enabled,
                        onCheckedChange = { enabled = it },
                        colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                    )
                }

                NativeFormSection(title = "上游服务") {
                    NativeFormInputRow(
                        label = "弹幕服务 Base URL",
                        value = apiBaseUrl,
                        onValueChange = { apiBaseUrl = it },
                        placeholder = "https://danmaku.example.com",
                        monospace = true,
                    )
                }

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("鉴权方式", color = colors.textPrimary, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        authModes.forEach { (id, label) ->
                            NativeAdaptivePill(
                                title = label,
                                selected = authMode == id,
                                onClick = { authMode = id },
                            )
                        }
                    }
                }

                if (authMode == "dandanplay_v2") {
                    NativeFormSection(title = "鉴权凭据") {
                        NativeFormInputRow(
                            label = "AppId",
                            value = appId,
                            onValueChange = { appId = it },
                            placeholder = "输入 AppId",
                            monospace = true,
                        )
                        NativeFormDivider()
                        NativeFormInputRow(
                            label = "AppSecret",
                            value = appSecret,
                            onValueChange = {
                                appSecret = it
                                if (it.isNotEmpty()) clearAppSecret = false
                            },
                            placeholder = if (hasAppSecret && !clearAppSecret) "已加密保存，留空不变" else "输入 AppSecret",
                            isPassword = true,
                        )
                    }
                    if (hasAppSecret) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                if (clearAppSecret) "保存后将清除已存储的 AppSecret" else "服务端已加密保存 AppSecret",
                                color = colors.textMuted,
                                fontSize = 12.sp,
                            )
                            TextButton(onClick = { clearAppSecret = !clearAppSecret }) {
                                Text(if (clearAppSecret) "撤销清除" else "清除密钥", color = colors.danger, fontSize = 12.sp)
                            }
                        }
                    }
                } else if (authMode == "header_token") {
                    NativeFormSection(title = "鉴权凭据") {
                        NativeFormInputRow(
                            label = "请求头名称",
                            value = tokenHeader,
                            onValueChange = { tokenHeader = it },
                            placeholder = "Authorization",
                            monospace = true,
                        )
                        NativeFormDivider()
                        NativeFormInputRow(
                            label = "前缀",
                            value = tokenPrefix,
                            onValueChange = { tokenPrefix = it },
                            placeholder = "Bearer （可留空）",
                            monospace = true,
                        )
                        NativeFormDivider()
                        NativeFormInputRow(
                            label = "Token 密钥",
                            value = tokenValue,
                            onValueChange = {
                                tokenValue = it
                                if (it.isNotEmpty()) clearToken = false
                            },
                            placeholder = if (hasToken && !clearToken) "已加密保存，留空不变" else "输入 Token",
                            isPassword = true,
                        )
                    }
                    if (hasToken) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                if (clearToken) "保存后将清除已存储的 Token" else "服务端已加密保存 Token",
                                color = colors.textMuted,
                                fontSize = 12.sp,
                            )
                            TextButton(onClick = { clearToken = !clearToken }) {
                                Text(if (clearToken) "撤销清除" else "清除密钥", color = colors.danger, fontSize = 12.sp)
                            }
                        }
                    }
                }

                HorizontalDivider(color = colors.divider)

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("聚合第三方关联弹幕", color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                        Text("拉取弹幕时附加 withRelated=true", color = colors.textMuted, fontSize = 11.5.sp)
                    }
                    Switch(
                        checked = withRelated,
                        onCheckedChange = { withRelated = it },
                        colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                    )
                }

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("简繁转换", color = colors.textPrimary, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        chConvertModes.forEach { (code, label) ->
                            NativeAdaptivePill(
                                title = label,
                                selected = chConvert == code,
                                onClick = { chConvert = code },
                            )
                        }
                    }
                }

                NativeFormSection(title = "缓存与超时") {
                    NativeFormInputRow(
                        label = "缓存时长（小时）",
                        value = cacheTtlHoursText,
                        onValueChange = { cacheTtlHoursText = it.filter(Char::isDigit) },
                        placeholder = "24",
                        monospace = true,
                    )
                    NativeFormDivider()
                    NativeFormInputRow(
                        label = "缓存上限（MB）",
                        value = cacheMaxMbText,
                        onValueChange = { cacheMaxMbText = it.filter(Char::isDigit) },
                        placeholder = "200",
                        monospace = true,
                    )
                    NativeFormDivider()
                    NativeFormInputRow(
                        label = "请求超时（秒）",
                        value = timeoutSecondsText,
                        onValueChange = { timeoutSecondsText = it.filter(Char::isDigit) },
                        placeholder = "15",
                        monospace = true,
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("经系统代理访问上游", color = colors.textPrimary, fontSize = 14.sp)
                    Switch(
                        checked = useProxy,
                        onCheckedChange = { useProxy = it },
                        colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("严格校验 TLS 证书", color = colors.textPrimary, fontSize = 14.sp)
                    Switch(
                        checked = verifyTls,
                        onCheckedChange = { verifyTls = it },
                        colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                    )
                }

                HorizontalDivider(color = colors.divider)

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val mbUsed = "%.2f".format(cacheBytes / (1024.0 * 1024.0))
                    Column(modifier = Modifier.weight(1f)) {
                        Text("服务端弹幕缓存", color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                        Text("已缓存 $cacheFiles 集 · $mbUsed / $cacheMaxMbStat MB", color = colors.textMuted, fontSize = 12.sp)
                    }
                    TextButton(
                        enabled = !busy,
                        onClick = {
                            scope.launch {
                                busy = true
                                feedback = null
                                repository.clearDanmakuCache()
                                    .onSuccess { res ->
                                        cacheFiles = 0
                                        cacheBytes = 0L
                                        feedbackIsError = false
                                        feedback = "已清理 ${res.removedFiles} 集缓存文件"
                                        repository.fetchDanmakuConfig().onSuccess {
                                            applyDto(it)
                                            onUpdated(it)
                                        }
                                    }
                                    .onFailure {
                                        feedbackIsError = true
                                        feedback = it.message ?: "清空缓存失败"
                                    }
                                busy = false
                            }
                        },
                    ) {
                        Text("清空缓存", color = colors.danger)
                    }
                }

                if (!feedback.isNullOrBlank()) {
                    Text(
                        text = feedback.orEmpty(),
                        color = if (feedbackIsError) colors.danger else Color(0xFF2E9E5B),
                        fontSize = 12.5.sp,
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    TextButton(
                        enabled = !busy && apiBaseUrl.isNotBlank(),
                        onClick = {
                            scope.launch {
                                busy = true
                                feedback = null
                                repository.testDanmakuConfig(buildPayloadJson())
                                    .onSuccess { res ->
                                        feedbackIsError = !res.ok
                                        feedback = if (res.ok) {
                                            "连接成功（${res.latencyMs}ms）"
                                        } else {
                                            res.message.ifBlank { "连接测试失败" }
                                        }
                                    }
                                    .onFailure {
                                        feedbackIsError = true
                                        feedback = it.message ?: "测试连接失败"
                                    }
                                busy = false
                            }
                        },
                        modifier = Modifier.weight(1f),
                    ) {
                        Text("测试连接", color = colors.accent, fontWeight = FontWeight.SemiBold)
                    }
                    Button(
                        enabled = !busy,
                        onClick = {
                            scope.launch {
                                busy = true
                                feedback = null
                                repository.updateDanmakuConfig(buildPayloadJson())
                                    .onSuccess { saved ->
                                        applyDto(saved)
                                        onUpdated(saved)
                                        feedbackIsError = false
                                        feedback = "配置已保存"
                                        snackbar?.showSnackbar("弹幕服务配置已保存")
                                    }
                                    .onFailure {
                                        feedbackIsError = true
                                        feedback = it.message ?: "保存配置失败"
                                    }
                                busy = false
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                        modifier = Modifier.weight(1f),
                    ) {
                        Text(if (busy) "处理中…" else "保存配置", fontWeight = FontWeight.Bold)
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

/**
 * 个人媒体服务器账号绑定页（面向所有已登录用户，包括非超级管理员与超级管理员）：
 * 汇总当前实例已启用的媒体服务器列表，支持一次性凭据验证换取个人同步令牌与随时解绑。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MediaServerAccountBindingsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current

    var bindings by remember { mutableStateOf<List<MediaServerAccountBindingDto>>(emptyList()) }
    var bindingsLoading by remember { mutableStateOf(true) }
    var bindingsError by remember { mutableStateOf<String?>(null) }
    var activeBindTarget by remember { mutableStateOf<MediaServerAccountBindingDto?>(null) }
    var pendingUnbindTarget by remember { mutableStateOf<MediaServerAccountBindingDto?>(null) }
    var isUnbinding by remember { mutableStateOf(false) }

    suspend fun reloadBindings() {
        bindingsLoading = true
        bindingsError = null
        repository.fetchMediaServerAccountBindings()
            .onSuccess { bindings = it }
            .onFailure { bindingsError = it.message ?: "加载媒体服务器同步状态失败" }
        bindingsLoading = false
    }

    LaunchedEffect(repository) {
        reloadBindings()
    }

    ExpressiveTintedScaffold(
        title = "绑定媒体服务器账号",
        subtitle = "Emby · Jellyfin · Plex 实时播放会话同步",
        onBack = onBack,
    ) {
        PullToRefreshBox(
            isRefreshing = bindingsLoading && bindings.isNotEmpty(),
            onRefresh = { if (!bindingsLoading) scope.launch { reloadBindings() } },
            modifier = Modifier.fillMaxSize(),
        ) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = margin,
                end = margin,
                top = 14.dp,
                bottom = bottomOverlayInset + 28.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item(key = "ms_account_bindings_panel") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    CinematicPanel(padding = 0.dp) {
                        when {
                            bindingsLoading && bindings.isEmpty() -> {
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(16.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    CircularProgressIndicator(
                                        modifier = Modifier.size(18.dp),
                                        strokeWidth = 2.dp,
                                        color = colors.accent,
                                    )
                                    Text(
                                        "正在加载媒体服务器同步状态…",
                                        color = colors.textMuted,
                                        fontSize = 13.5.sp,
                                    )
                                }
                            }
                            bindingsError != null && bindings.isEmpty() -> {
                                Column(
                                    modifier = Modifier.fillMaxWidth().padding(16.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Text(
                                        bindingsError.orEmpty(),
                                        color = colors.danger,
                                        fontSize = 13.5.sp,
                                    )
                                    TextButton(onClick = { scope.launch { reloadBindings() } }) {
                                        Text("重试", color = colors.accent)
                                    }
                                }
                            }
                            bindings.isEmpty() -> {
                                Text(
                                    "暂无已启用的媒体服务器",
                                    color = colors.textMuted,
                                    fontSize = 13.5.sp,
                                    modifier = Modifier.padding(16.dp),
                                )
                            }
                            else -> {
                                Column {
                                    bindings.filter { musicFeatureEnabled || it.serverType.lowercase() != "navidrome" }.forEachIndexed { idx, item ->
                                        if (idx > 0) {
                                            HorizontalDivider(
                                                color = colors.divider,
                                                modifier = Modifier.padding(horizontal = 16.dp),
                                            )
                                        }
                                        MediaServerBindingRow(
                                            item = item,
                                            isUnbinding = isUnbinding,
                                            onBindClick = { activeBindTarget = item },
                                            onUnbindClick = { pendingUnbindTarget = item },
                                        )
                                    }
                                }
                            }
                        }
                    }
                    Text(
                        "绑定 Emby、Jellyfin 或 Plex 个人账号后，播放进度将实时显示在媒体服务器「正在播放」仪表盘中；密码仅用于一次性换取加密令牌，绝不保存在本地。",
                        color = colors.textMuted,
                        fontSize = 12.sp,
                        modifier = Modifier.padding(horizontal = 6.dp),
                    )
                }
            }
        }
        }
    }

    val bindTarget = activeBindTarget
    if (bindTarget != null) {
        MediaServerAccountBindSheet(
            repository = repository,
            target = bindTarget,
            onDismiss = { activeBindTarget = null },
            onBound = { updated ->
                bindings = bindings.map { if (it.server == updated.server) updated else it }
                activeBindTarget = null
                scope.launch {
                    snackbar?.showSnackbar("已绑定 ${updated.server}，实时会话同步已启用")
                }
            },
        )
    }

    val unbindTarget = pendingUnbindTarget
    if (unbindTarget != null) {
        AlertDialog(
            onDismissRequest = { if (!isUnbinding) pendingUnbindTarget = null },
            title = { Text("解除 ${unbindTarget.server} 绑定？") },
            text = { Text("解绑后将清除已保存的个人同步令牌，恢复为服务器默认进度同步模式。") },
            dismissButton = {
                TextButton(
                    onClick = { pendingUnbindTarget = null },
                    enabled = !isUnbinding,
                ) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    enabled = !isUnbinding,
                    onClick = {
                        isUnbinding = true
                        scope.launch {
                            val res = repository.unbindMediaServerAccount(unbindTarget.server)
                            isUnbinding = false
                            pendingUnbindTarget = null
                            res.onSuccess { msg ->
                                reloadBindings()
                                snackbar?.showSnackbar(msg)
                            }.onFailure { err ->
                                snackbar?.showSnackbar(err.message ?: "解绑失败")
                            }
                        }
                    },
                ) {
                    Text("确认解绑", color = colors.danger)
                }
            },
        )
    }
}

@Composable
private fun MediaServerBindingRow(
    item: MediaServerAccountBindingDto,
    isUnbinding: Boolean,
    onBindClick: () -> Unit,
    onUnbindClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val (badgeLabel, badgeTint) = when {
        item.status == "invalid" -> "凭据已失效" to colors.danger
        item.syncMode == "session" -> "实时会话同步" to Color(0xFF2E9E5B)
        item.syncMode == "userdata" -> "仅进度同步" to Color(0xFFE08B2B)
        item.syncMode == "scrobble" -> "音乐记录" to colors.accent
        else -> "暂不支持" to colors.textMuted
    }
    val typeUpper = item.serverType.uppercase()
    val subtitle = when {
        item.status == "invalid" -> "$typeUpper · 已保存令牌失效，请重新绑定以恢复实时播放会话"
        item.bound && !item.remoteUsername.isNullOrBlank() -> "$typeUpper · 已绑定账号 ${item.remoteUsername}"
        item.status == "builtin" -> "$typeUpper · 已内置启用同步，无需单独绑定"
        item.supportsBinding && item.syncMode == "session" -> "$typeUpper · 当前走服务端共享身份，绑定个人账号可归属本人"
        item.supportsBinding -> "$typeUpper · 绑定个人账号后可升级为实时「正在播放」会话"
        else -> "$typeUpper · 当前媒体服务器不支持播放进度回写"
    }

    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        NativeEntityLogo(
            kind = "mediaserver",
            value = item.serverType.ifBlank { item.server },
            size = 36.dp,
            cornerRadius = 10.dp,
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    item.server,
                    color = colors.textPrimary,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                NativeAdaptiveBadge(text = badgeLabel, tint = badgeTint)
            }
            Text(
                subtitle,
                color = colors.textMuted,
                fontSize = 12.sp,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (item.supportsBinding) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (item.bound) {
                    TextButton(
                        onClick = onUnbindClick,
                        enabled = !isUnbinding,
                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                    ) {
                        Text("解绑", color = colors.danger, fontSize = 12.5.sp)
                    }
                }
                Surface(
                    onClick = onBindClick,
                    shape = CircleShape,
                    color = colors.accent.copy(alpha = 0.14f),
                ) {
                    Text(
                        text = if (item.bound || item.status == "invalid") "重绑" else "绑定",
                        color = colors.accent,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun MediaServerAccountBindSheet(
    repository: MoviePilotRepository,
    target: MediaServerAccountBindingDto,
    onDismiss: () -> Unit,
    onBound: (MediaServerAccountBindingDto) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    val isPlex = target.serverType.equals("plex", ignoreCase = true)
    var usePlexToken by remember(target.server) { mutableStateOf(false) }
    var username by remember(target.server) { mutableStateOf(target.remoteUsername.orEmpty()) }
    var password by remember(target.server) { mutableStateOf("") }
    var plexToken by remember(target.server) { mutableStateOf("") }
    var submitting by remember { mutableStateOf(false) }
    var errorMsg by remember { mutableStateOf<String?>(null) }

    val canSubmit = !submitting && if (isPlex && usePlexToken) {
        plexToken.trim().isNotEmpty()
    } else if (isPlex) {
        username.trim().isNotEmpty() && password.isNotEmpty()
    } else {
        username.trim().isNotEmpty()
    }

    NativeGlassSheet(onDismissRequest = { if (!submitting) onDismiss() }) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text(
                text = "绑定 ${target.server}",
                color = colors.textPrimary,
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
            )
            if (isPlex) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    NativeAdaptivePill(
                        title = "账号密码",
                        selected = !usePlexToken,
                        onClick = {
                            usePlexToken = false
                            errorMsg = null
                        },
                    )
                    NativeAdaptivePill(
                        title = "Plex Token",
                        selected = usePlexToken,
                        onClick = {
                            usePlexToken = true
                            errorMsg = null
                        },
                    )
                }
            }
            NativeFormSection(title = "认证凭据") {
                if (isPlex && usePlexToken) {
                    NativeFormInputRow(
                        label = "X-Plex-Token",
                        value = plexToken,
                        onValueChange = { plexToken = it },
                        placeholder = "粘贴个人 Plex 访问令牌",
                        isPassword = true,
                    )
                } else {
                    NativeFormInputRow(
                        label = "媒体服务器用户名",
                        value = username,
                        onValueChange = { username = it },
                        placeholder = "输入用户名",
                    )
                    NativeFormDivider()
                    NativeFormInputRow(
                        label = "媒体服务器密码",
                        value = password,
                        onValueChange = { password = it },
                        placeholder = "输入密码",
                        isPassword = true,
                    )
                }
            }
            if (!errorMsg.isNullOrBlank()) {
                Text(errorMsg.orEmpty(), color = colors.danger, fontSize = 12.5.sp)
            }
            Text(
                text = if (isPlex && usePlexToken) {
                    "开启两步验证（2FA）的 Plex 账号请直接粘贴 X-Plex-Token 完成绑定。"
                } else {
                    "账号密码仅提交给 MoviePilot 后台向 ${target.server} 一次性换取加密个人令牌，不会在设备或服务端保留明文密码。"
                },
                color = colors.textMuted,
                fontSize = 12.sp,
            )
            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    onClick = onDismiss,
                    enabled = !submitting,
                    modifier = Modifier.weight(1f),
                ) {
                    Text("取消", color = colors.textSecondary)
                }
                Button(
                    onClick = {
                        submitting = true
                        errorMsg = null
                        val submittedUser = username.trim()
                        val submittedPass = password
                        val submittedTok = plexToken.trim()
                        scope.launch {
                            val res = repository.bindMediaServerAccount(
                                server = target.server,
                                username = if (isPlex && usePlexToken) null else submittedUser,
                                password = if (isPlex && usePlexToken) null else submittedPass,
                                token = if (isPlex && usePlexToken) submittedTok else null,
                            )
                            password = ""
                            plexToken = ""
                            submitting = false
                            res.onSuccess { updated ->
                                onBound(updated)
                            }.onFailure { err ->
                                errorMsg = err.message ?: "绑定失败，请核对凭据"
                            }
                        }
                    },
                    enabled = canSubmit,
                    modifier = Modifier.weight(1f),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = colors.accent,
                        contentColor = colors.primaryButtonFg,
                    ),
                ) {
                    if (submitting) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(16.dp),
                            strokeWidth = 2.dp,
                            color = colors.primaryButtonFg,
                        )
                    } else {
                        Text("确认绑定")
                    }
                }
            }
        }
    }
}

/** 同类设置统一展示标题、当前值和进入选择的箭头。 */
@Composable
private fun SimpleSettingRow(title: String, value: String, onClick: () -> Unit) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 16.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(value, color = colors.textSecondary, fontSize = 14.sp)
            Spacer(Modifier.width(4.dp))
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
        }
    }
}

@Composable
private fun CheckCircleMark(selected: Boolean) {
    val colors = LocalMoviePilotColors.current
    Box(
        modifier = Modifier
            .size(24.dp)
            .clip(CircleShape)
            .background(if (selected) colors.accent else Color.Transparent)
            .border(1.6.dp, if (selected) colors.accent else colors.textMuted, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        if (selected) {
            Icon(Icons.Rounded.Check, contentDescription = "已选", tint = colors.primaryButtonFg, modifier = Modifier.size(15.dp))
        }
    }
}
