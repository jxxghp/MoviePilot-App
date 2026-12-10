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
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressiveTintedScaffold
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
import com.moviepilot.designsystem.NativeFormToggleRow
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.feature.subscribe.SubscribeEditorSheet
import com.moviepilot.designsystem.NativeNetworkEntityLogo
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.rustbridge.ChannelAuthRecordDto
import com.moviepilot.rustbridge.ChannelBindingCodeDto
import com.moviepilot.rustbridge.DanmakuConfigDto
import com.moviepilot.rustbridge.DirectoryConfigDto
import com.moviepilot.rustbridge.MediaServerAccountBindingDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.ServiceConfigDto
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.SiteItemDto
import com.moviepilot.rustbridge.StorageConfigDto
import com.moviepilot.rustbridge.StorageIdentity
import com.moviepilot.rustbridge.SubscribeSearchSettingsDto
import com.moviepilot.rustbridge.UserIdentity
import org.json.JSONObject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 用户管理页面（统一使用 `ExpressiveTintedScaffold` + `logo_avatar_default` 头像回退）：
 * 支持管理员/普通成员分组展示、新增用户（`POST /api/v1/user/`）与删除非当前用户（`DELETE /api/v1/user/id/{id}`）。
 */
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
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()

    var users by remember { mutableStateOf<List<UserIdentity>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var showCreateSheet by remember { mutableStateOf(false) }
    var confirmDeleteUser by remember { mutableStateOf<UserIdentity?>(null) }

    suspend fun reloadUsers() {
        users = repository.fetchUsers()
        isLoading = false
    }

    LaunchedEffect(Unit) { reloadUsers() }

    val admins = remember(users) { users.filter { it.isSuperuser } }
    val members = remember(users) { users.filter { !it.isSuperuser } }

    ExpressiveTintedScaffold(
        title = if (isLoading && users.isEmpty()) "用户管理" else "用户管理 (${users.size})",
        subtitle = "账号角色、权限分配与安全管理",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Outlined.PersonAdd,
                contentDescription = "新增用户",
                onClick = { showCreateSheet = true },
            )
        },
    ) {
        if (isLoading && users.isEmpty()) {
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
                if (admins.isNotEmpty()) {
                    item(key = "users_admins") {
                        UserGroupSection(
                            header = "管理员 (${admins.size})",
                            users = admins,
                            currentUserName = currentUserName,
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
                            onRequestDelete = { confirmDeleteUser = it },
                        )
                    }
                }
            }
        }
    }

    if (showCreateSheet) {
        var newName by remember { mutableStateOf("") }
        var newPassword by remember { mutableStateOf("") }
        var newEmail by remember { mutableStateOf("") }
        var isSuperuser by remember { mutableStateOf(false) }
        var isActive by remember { mutableStateOf(true) }
        var permDiscovery by remember { mutableStateOf(true) }
        var permSearch by remember { mutableStateOf(true) }
        var permSubscribe by remember { mutableStateOf(true) }
        var permManage by remember { mutableStateOf(false) }
        var creating by remember { mutableStateOf(false) }
        NativeGlassSheet(onDismissRequest = { showCreateSheet = false }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text("新增用户账号", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                NativeFormSection(title = "账号信息") {
                    NativeFormInputRow(
                        label = "用户名",
                        value = newName,
                        onValueChange = { newName = it },
                        placeholder = "输入用户名",
                    )
                    NativeFormDivider()
                    NativeFormInputRow(
                        label = "初始登录密码",
                        value = newPassword,
                        onValueChange = { newPassword = it },
                        placeholder = "输入密码",
                        isPassword = true,
                    )
                    NativeFormDivider()
                    NativeFormInputRow(
                        label = "邮箱",
                        value = newEmail,
                        onValueChange = { newEmail = it },
                        placeholder = "可选",
                    )
                }
                NativeFormSection(title = "身份与状态") {
                    NativeFormToggleRow(
                        label = "设为超级管理员",
                        checked = isSuperuser,
                        onCheckedChange = { isSuperuser = it },
                    )
                    NativeFormDivider()
                    NativeFormToggleRow(
                        label = "启用此账号",
                        checked = isActive,
                        onCheckedChange = { isActive = it },
                    )
                }
                if (!isSuperuser) {
                    NativeFormSection(title = "细粒度功能权限") {
                        NativeFormToggleRow(
                            label = "探索与推荐浏览",
                            checked = permDiscovery,
                            onCheckedChange = { permDiscovery = it },
                        )
                        if (resourceSearchEnabled) {
                            NativeFormDivider()
                            NativeFormToggleRow(
                                label = "站点资源搜索",
                                checked = permSearch,
                                onCheckedChange = { permSearch = it },
                            )
                        }
                        NativeFormDivider()
                        NativeFormToggleRow(
                            label = "影视订阅管理",
                            checked = permSubscribe,
                            onCheckedChange = { permSubscribe = it },
                        )
                        NativeFormDivider()
                        NativeFormToggleRow(
                            label = "下载与整理文件管理",
                            checked = permManage,
                            onCheckedChange = { permManage = it },
                        )
                    }
                }
                Button(
                    enabled = !creating && newName.isNotBlank() && newPassword.isNotBlank(),
                    onClick = {
                        creating = true
                        scope.launch {
                            val perms = if (isSuperuser) {
                                mapOf("discovery" to true, "search" to true, "subscribe" to true, "manage" to true)
                            } else {
                                mapOf(
                                    "discovery" to permDiscovery,
                                    "search" to permSearch,
                                    "subscribe" to permSubscribe,
                                    "manage" to permManage,
                                )
                            }
                            val (ok, msg) = repository.createUser(
                                name = newName,
                                password = newPassword,
                                email = newEmail,
                                isSuperuser = isSuperuser,
                                isActive = isActive,
                                permissions = perms,
                            )
                            creating = false
                            if (ok) {
                                showCreateSheet = false
                                reloadUsers()
                            }
                            snackbar?.showSnackbar(msg)
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                ) {
                    Text(if (creating) "正在创建…" else "创建用户", fontWeight = FontWeight.Bold)
                }
                Spacer(Modifier.height(16.dp))
            }
        }
    }

    confirmDeleteUser?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDeleteUser = null },
            title = { Text("确认删除用户") },
            text = { Text("确定要永久删除账号「${target.name}」吗？") },
            dismissButton = {
                TextButton(onClick = { confirmDeleteUser = null }) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val deleting = target
                        confirmDeleteUser = null
                        scope.launch {
                            val (ok, msg) = repository.deleteUserById(deleting.id)
                            if (ok) reloadUsers()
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

@Composable
private fun PermissionToggleRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = colors.textPrimary, fontSize = 13.5.sp)
        Switch(
            checked = checked,
            onCheckedChange = onChange,
            colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
        )
    }
}

@Composable
private fun UserGroupSection(
    header: String,
    users: List<UserIdentity>,
    currentUserName: String,
    onRequestDelete: (UserIdentity) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(header, color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
        CinematicPanel(padding = 0.dp, showsShadow = false) {
            Column {
                users.forEachIndexed { idx, user ->
                    val isCurrent = user.name.equals(currentUserName, ignoreCase = true)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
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
                            if (user.email.isNotBlank()) {
                                Text(user.email, color = colors.textSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        NativeAdaptiveBadge(
                            if (user.isActive) "正常" else "停用",
                            tint = if (user.isActive) colors.success else colors.danger,
                        )
                        if (!isCurrent && user.id > 0) {
                            Spacer(Modifier.width(4.dp))
                            IconButton(
                                onClick = { onRequestDelete(user) },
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

    var settings by remember { mutableStateOf(SubscribeSearchSettingsDto()) }
    var isSaving by remember { mutableStateOf(false) }
    var rulePickerTarget by remember { mutableStateOf<String?>(null) }
    var allSites by remember { mutableStateOf<List<SiteItemDto>>(emptyList()) }
    var sitesLoaded by remember { mutableStateOf(false) }
    var isLoadingSites by remember { mutableStateOf(false) }
    var siteReadError by remember { mutableStateOf<String?>(null) }
    var isLoading by remember { mutableStateOf(true) }
    val siteIcons = remember { mutableStateMapOf<Int, String>() }
    var pickerTarget by remember { mutableStateOf<String?>(null) } // "rss" | "indexer"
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

    LaunchedEffect(Unit) {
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
            if (!isLoading && (settings.loadedValues.size < 6 || !settings.ruleGroupsLoaded)) {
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
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("订阅刷新模式", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                            CinematicPanel(padding = 16.dp, showsShadow = false) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(if ("SUBSCRIBE_MODE" in settings.loadedValues) "订阅模式" else "订阅模式（读取失败）", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        NativeAdaptivePill(
                                            title = "站点爬虫",
                                            selected = settings.subscribeMode != "rss",
                                            onClick = { if (!isSaving && "SUBSCRIBE_MODE" in settings.loadedValues) settings = settings.copy(subscribeMode = "spider") },
                                        )
                                        NativeAdaptivePill(
                                            title = "RSS 订阅",
                                            selected = settings.subscribeMode == "rss",
                                            onClick = { if (!isSaving && "SUBSCRIBE_MODE" in settings.loadedValues) settings = settings.copy(subscribeMode = "rss") },
                                        )
                                    }
                                }
                            }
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

    pickerTarget?.let { target ->
        val currentIds = if (target == "rss") settings.rssSiteIds else settings.indexerSiteIds
        NativeGlassSheet(onDismissRequest = { pickerTarget = null }) {
            Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(if (target == "rss") "选择订阅站点" else "选择搜索站点", color = colors.textPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                if (isLoading && allSites.isEmpty()) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.IconRow,
                        count = 4,
                        contentPadding = PaddingValues(0.dp),
                        scrollable = false,
                    )
                } else {
                    LazyColumn(modifier = Modifier.fillMaxWidth().weight(1f, fill = false), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(allSites, key = { it.id }) { site ->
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
                                    settings = if (target == "rss") settings.copy(rssSiteIds = next) else settings.copy(indexerSiteIds = next)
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
    var list by remember { mutableStateOf<List<ServiceConfigDto>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var editingItem by remember { mutableStateOf<ServiceConfigDto?>(null) }
    var isCreateMode by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf<ServiceConfigDto?>(null) }

    suspend fun reload() {
        list = repository.fetchDownloaders()
        isLoading = false
    }
    LaunchedEffect(Unit) { reload() }

    ExpressiveTintedScaffold(
        title = "下载器",
        subtitle = if (isLoading && list.isEmpty()) "qBittorrent · Transmission · rTorrent" else "已配置 ${list.size} 个下载客户端",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Add,
                contentDescription = "添加下载器",
                onClick = {
                    isCreateMode = true
                    editingItem = ServiceConfigDto(name = "", type = "qbittorrent", enabled = true, isDefault = list.isEmpty())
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
                if (list.isEmpty()) {
                    item(key = "dl_empty") {
                        CinematicPanel(padding = 20.dp) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("暂未配置下载器", color = colors.textPrimary, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
                                Text("点击右上角「+」即可接入 qBittorrent、Transmission 或 rTorrent 下载客户端。", color = colors.textSecondary, fontSize = 13.sp)
                            }
                        }
                    }
                }
                items(list, key = { it.name }) { dl ->
                    CinematicPanel(
                        padding = 16.dp,
                        modifier = Modifier.clickable {
                            isCreateMode = false
                            editingItem = dl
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

    editingItem?.let { current ->
        var name by remember(current, isCreateMode) { mutableStateOf(current.name) }
        var type by remember(current, isCreateMode) { mutableStateOf(current.type.ifBlank { "qbittorrent" }) }
        var host by remember(current, isCreateMode) { mutableStateOf(current.host) }
        var username by remember(current, isCreateMode) { mutableStateOf(current.username) }
        var password by remember(current, isCreateMode) { mutableStateOf(current.password) }
        var enabled by remember(current, isCreateMode) { mutableStateOf(current.enabled) }
        var isDefault by remember(current, isCreateMode) { mutableStateOf(current.isDefault) }
        var saving by remember { mutableStateOf(false) }
        val downloaderTypes = remember {
            listOf(
                "qbittorrent" to "qBittorrent",
                "transmission" to "Transmission",
                "rtorrent" to "rTorrent",
            )
        }

        NativeGlassSheet(onDismissRequest = { editingItem = null }) {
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
                            onClick = { type = k },
                        )
                    }
                }
                NativeFormSection(title = "连接参数") {
                    NativeFormInputRow(label = "名称", value = name, onValueChange = { name = it }, placeholder = "例如：qBittorrent")
                    NativeFormDivider()
                    NativeFormInputRow(label = "服务地址", value = host, onValueChange = { host = it }, placeholder = "http://127.0.0.1:8080", monospace = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = "用户名", value = username, onValueChange = { username = it }, placeholder = "输入用户名")
                    NativeFormDivider()
                    NativeFormInputRow(label = "密码", value = password, onValueChange = { password = it }, placeholder = "输入密码", isPassword = true)
                }
                NativeFormSection {
                    NativeFormToggleRow(label = "启用此下载器", checked = enabled, onCheckedChange = { enabled = it })
                    NativeFormDivider()
                    NativeFormToggleRow(label = "设为默认下载器", checked = isDefault, onCheckedChange = { isDefault = it })
                }
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (!isCreateMode) {
                        Button(
                            onClick = { confirmDelete = current },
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
                        enabled = !saving && name.isNotBlank() && host.isNotBlank(),
                        onClick = {
                            saving = true
                            scope.launch {
                                val ok = repository.saveDownloader(
                                    item = current.copy(name = name, type = type, host = host, username = username, password = password, enabled = enabled, isDefault = isDefault),
                                    originalName = if (isCreateMode) null else current.name,
                                )
                                saving = false
                                editingItem = null
                                reload()
                                snackbar?.showSnackbar(if (ok) "已保存下载器「$name」" else "保存失败，请检查配置")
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
            text = { Text("确定要删除「${target.name}」吗？") },
            confirmButton = {
                TextButton(onClick = {
                    val deleting = target
                    confirmDelete = null
                    editingItem = null
                    scope.launch {
                        val ok = repository.deleteDownloader(deleting.name)
                        reload()
                        snackbar?.showSnackbar(if (ok) "已删除下载器「${deleting.name}」" else "删除失败")
                    }
                }) { Text("删除", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = null }) { Text("取消") } },
        )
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
    var list by remember { mutableStateOf<List<ServiceConfigDto>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var editingItem by remember { mutableStateOf<ServiceConfigDto?>(null) }
    var isCreateMode by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf<ServiceConfigDto?>(null) }

    suspend fun reload() {
        list = repository.fetchMediaServers()
        isLoading = false
    }
    LaunchedEffect(Unit) { reload() }

    ExpressiveTintedScaffold(
        title = "媒体服务器",
        subtitle = if (isLoading && list.isEmpty()) "Emby · Jellyfin · Plex · 飞牛 · 绿联 · 极空间" else "已接入 ${list.size} 个播放服务端",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Add,
                contentDescription = "添加媒体服务器",
                onClick = {
                    isCreateMode = true
                    editingItem = ServiceConfigDto(name = "", type = "emby", enabled = true)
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
                if (list.isEmpty()) {
                    item(key = "ms_empty") {
                        CinematicPanel(padding = 20.dp) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("暂未接入媒体服务器", color = colors.textPrimary, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
                                Text("点击右上角「+」即可接入 Emby、Jellyfin、Plex、飞牛影视、绿联影视或极空间。", color = colors.textSecondary, fontSize = 13.sp)
                            }
                        }
                    }
                }
                items(list.filter { musicFeatureEnabled || it.type.lowercase() != "navidrome" }, key = { it.name }) { ms ->
                    CinematicPanel(
                        padding = 16.dp,
                        modifier = Modifier.clickable {
                            isCreateMode = false
                            editingItem = ms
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

    editingItem?.let { current ->
        var name by remember(current, isCreateMode) { mutableStateOf(current.name) }
        var type by remember(current, isCreateMode) { mutableStateOf(current.type.ifBlank { "emby" }) }
        var host by remember(current, isCreateMode) { mutableStateOf(current.host) }
        var apikey by remember(current, isCreateMode) { mutableStateOf(current.apikey) }
        var playHost by remember(current, isCreateMode) { mutableStateOf(current.playHost) }
        var enabled by remember(current, isCreateMode) { mutableStateOf(current.enabled) }
        var saving by remember { mutableStateOf(false) }
        val serverTypes = remember {
            listOf(
                "emby" to "Emby",
                "jellyfin" to "Jellyfin",
                "plex" to "Plex",
                "trimemedia" to "飞牛影视",
                "ugreen" to "绿联影视",
                "zspace" to "极空间",
            )
        }

        NativeGlassSheet(onDismissRequest = { editingItem = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text(if (isCreateMode) "新增媒体服务器" else "编辑媒体服务器", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    serverTypes.forEach { (k, lbl) ->
                        NativeAdaptivePill(
                            title = lbl,
                            selected = type.equals(k, ignoreCase = true),
                            leadingContent = {
                                NativeEntityLogo(kind = "mediaserver", value = k, size = 18.dp, cornerRadius = 5.dp)
                            },
                            onClick = { type = k },
                        )
                    }
                }
                NativeFormSection(title = "服务器信息") {
                    NativeFormInputRow(label = "名称", value = name, onValueChange = { name = it }, placeholder = "例如：Emby")
                    NativeFormDivider()
                    NativeFormInputRow(label = "服务器地址", value = host, onValueChange = { host = it }, placeholder = "http://127.0.0.1:8096", monospace = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = if (type.equals("plex", true)) "Token" else "API Key", value = apikey, onValueChange = { apikey = it }, placeholder = "输入访问令牌", isPassword = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = "外网播放地址", value = playHost, onValueChange = { playHost = it }, placeholder = "可选", monospace = true)
                }
                NativeFormSection {
                    NativeFormToggleRow(label = "启用此服务器", checked = enabled, onCheckedChange = { enabled = it })
                }
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (!isCreateMode) {
                        Button(
                            onClick = { confirmDelete = current },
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
                        enabled = !saving && name.isNotBlank() && host.isNotBlank(),
                        onClick = {
                            saving = true
                            scope.launch {
                                val ok = repository.saveMediaServer(
                                    item = current.copy(name = name, type = type, host = host, apikey = apikey, playHost = playHost, enabled = enabled),
                                    originalName = if (isCreateMode) null else current.name,
                                )
                                saving = false
                                editingItem = null
                                reload()
                                snackbar?.showSnackbar(if (ok) "已保存媒体服务器「$name」" else "保存失败，请检查配置")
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
            title = { Text("确认删除媒体服务器") },
            text = { Text("确定要删除「${target.name}」吗？") },
            confirmButton = {
                TextButton(onClick = {
                    val deleting = target
                    confirmDelete = null
                    editingItem = null
                    scope.launch {
                        val ok = repository.deleteMediaServer(deleting.name)
                        reload()
                        snackbar?.showSnackbar(if (ok) "已删除媒体服务器「${deleting.name}」" else "删除失败")
                    }
                }) { Text("删除", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = null }) { Text("取消") } },
        )
    }
}

/** 优先展示自定义实例名称；未配置的旧类型继续显示提供方名称。 */
private fun formatStorageLabel(type: String, storages: List<StorageConfigDto> = emptyList()): String = StorageIdentity.find(storages, type)?.name ?: when (type.trim().lowercase()) {
    "local" -> "本地存储"
    "smb" -> "SMB"
    "u115", "115" -> "115网盘"
    "alipan", "aliyun" -> "阿里云盘"
    "rclone" -> "Rclone"
    else -> type
}

/**
 * 目录与存储页（统一使用 `ExpressiveTintedScaffold`，在整理目录卡、挂载存储卡与存储类型胶囊全量呈现 `本地` / `SMB` / `115` / `阿里云盘` / `Rclone` 官方品牌 Logo）。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun DirectoriesStorageSettingsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    var dirs by remember { mutableStateOf<List<DirectoryConfigDto>>(emptyList()) }
    var storages by remember { mutableStateOf<List<StorageConfigDto>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var editingDir by remember { mutableStateOf<DirectoryConfigDto?>(null) }
    var isCreateMode by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf<DirectoryConfigDto?>(null) }

    /** 并行刷新目录与脱敏存储选项，保持服务端原始配置顺序。 */
    suspend fun reload() {
        coroutineScope {
            val dirsDef = async { repository.fetchDirectories() }
            val storagesDef = async { repository.fetchStorages() }
            val loadedDirs = dirsDef.await()
            val loadedStorages = storagesDef.await()
            storages = loadedStorages
            dirs = loadedDirs
        }
        isLoading = false
    }
    LaunchedEffect(Unit) { reload() }

    ExpressiveTintedScaffold(
        title = "整理与目录",
        subtitle = "目录映射与多网盘挂载",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Add,
                contentDescription = "添加目录",
                onClick = addDirectory@{
                    if (isLoading || storages.isEmpty()) {
                        scope.launch { snackbar?.showSnackbar("存储选项尚未加载，请稍后重试") }
                        return@addDirectory
                    }
                    isCreateMode = true
                    editingDir = DirectoryConfigDto(
                        name = "",
                        priority = dirs.size + 1,
                        storage = storages.firstOrNull()?.reference ?: "local",
                        libraryStorage = storages.firstOrNull()?.reference ?: "local",
                        transferType = "link",
                        monitorType = "downloader",
                    )
                },
            )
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
            item(key = "dirs_section") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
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
                    } else {
                    dirs.filter { musicFeatureEnabled || repository.allowsDirectory(it) }.forEach { d ->
                        val transferLabel = when (d.transferType.lowercase()) {
                            "link" -> "硬链接"
                            "softlink" -> "软链接"
                            "move" -> "移动"
                            else -> "复制"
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
                    Row(modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("已挂载存储", color = colors.textSecondary, fontSize = 13.sp)
                        if (isLoading && storages.isEmpty()) {
                            ProvideSkeletonShimmer {
                                NativeSkeletonBlock(cornerRadius = 4.dp, role = SkeletonSurfaceRole.Bar, modifier = Modifier.size(width = 36.dp, height = 12.dp))
                            }
                        } else {
                            Text("${storages.size} 项", color = colors.textMuted, fontSize = 12.sp)
                        }
                    }
                    if (isLoading && storages.isEmpty()) {
                        NativeCardListSkeleton(
                            style = SkeletonCardStyle.IconRow,
                            count = 3,
                            contentPadding = PaddingValues(0.dp),
                            scrollable = false,
                        )
                    } else {
                    CinematicPanel(padding = 0.dp, showsShadow = false) {
                        Column {
                            storages.forEachIndexed { idx, st ->
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    NativeEntityLogo(
                                        kind = "storage",
                                        value = st.type.ifBlank { st.name },
                                        size = 40.dp,
                                        cornerRadius = 11.dp,
                                    )
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(st.name, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                        Text(formatStorageLabel(st.type), color = colors.textSecondary, fontSize = 12.sp)
                                    }
                                    NativeAdaptiveBadge("已挂载", tint = colors.success)
                                }
                                if (idx < storages.lastIndex) {
                                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(start = 68.dp))
                                }
                            }
                        }
                    }
                    }
                }
            }
        }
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
        var renaming by remember(current, isCreateMode) { mutableStateOf(current.renaming) }
        var scraping by remember(current, isCreateMode) { mutableStateOf(current.scraping) }
        var notify by remember(current, isCreateMode) { mutableStateOf(current.notify) }
        var saving by remember { mutableStateOf(false) }
        val storageOpts = remember(storages, storage, libraryStorage) {
            (storages.map { it.reference } + listOf("local", "smb", "u115", "alipan", "rclone").filter { type -> StorageIdentity.find(storages, type) == null } + listOf(storage, libraryStorage)).distinct()
        }
        LaunchedEffect(storage, libraryStorage) {
            if (transferType in setOf("link", "softlink", "reflink") && !StorageIdentity.allowsLinks(storages, storage, libraryStorage)) transferType = "copy"
        }
        NativeGlassSheet(onDismissRequest = { editingDir = null }) {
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
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("link" to "硬链接", "softlink" to "软链接", "move" to "移动", "copy" to "复制").filter { (mode, _) -> mode !in setOf("link", "softlink", "reflink") || StorageIdentity.allowsLinks(storages, storage, libraryStorage) }.forEach { (k, lbl) ->
                        NativeAdaptivePill(lbl, selected = transferType == k, onClick = { transferType = k })
                    }
                }
                Text("监控方式", color = colors.textSecondary, fontSize = 12.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("downloader" to "下载器监控", "monitor" to "目录监控", "" to "不监控").forEach { (k, lbl) ->
                        NativeAdaptivePill(lbl, selected = monitorType == k, onClick = { monitorType = k })
                    }
                }
                NativeFormSection(title = "整理选项") {
                    NativeFormToggleRow(label = "智能重命名", checked = renaming, onCheckedChange = { renaming = it })
                    NativeFormDivider()
                    NativeFormToggleRow(label = "自动刮削元数据", checked = scraping, onCheckedChange = { scraping = it })
                    NativeFormDivider()
                    NativeFormToggleRow(label = "整理完成通知", checked = notify, onCheckedChange = { notify = it })
                }
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (!isCreateMode) {
                        Button(
                            onClick = { confirmDelete = current },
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
                        enabled = !saving && name.isNotBlank(),
                        onClick = {
                            saving = true
                            scope.launch {
                                val ok = repository.saveDirectory(
                                    item = current.copy(
                                        name = name,
                                        priority = priorityText.toIntOrNull() ?: current.priority,
                                        storage = storage,
                                        downloadPath = downloadPath,
                                        libraryStorage = libraryStorage,
                                        libraryPath = libraryPath,
                                        transferType = if (transferType in setOf("link", "softlink", "reflink") && !StorageIdentity.allowsLinks(storages, storage, libraryStorage)) "copy" else transferType,
                                        monitorType = monitorType,
                                        renaming = renaming,
                                        scraping = scraping,
                                        notify = notify,
                                    ),
                                    originalName = if (isCreateMode) null else current.name,
                                )
                                saving = false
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
                        val ok = repository.deleteDirectory(deleting.name)
                        reload()
                        snackbar?.showSnackbar(if (ok) "已删除目录「${deleting.name}」" else "删除失败")
                    }
                }) { Text("删除", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = null }) { Text("取消") } },
        )
    }
}

private data class NotificationFieldSpec(val key: String, val label: String, val secret: Boolean = false)
private data class NotificationTypeMeta(val id: String, val label: String, val fields: List<NotificationFieldSpec>)

private val ALL_NOTIFICATION_TYPES: List<NotificationTypeMeta> = listOf(
    NotificationTypeMeta(
        "telegram",
        "Telegram",
        listOf(
            NotificationFieldSpec("TELEGRAM_TOKEN", "Bot Token", secret = true),
            NotificationFieldSpec("TELEGRAM_CHAT_ID", "Chat ID"),
            NotificationFieldSpec("TELEGRAM_ADMINS", "管理员 ID（可选）"),
        ),
    ),
    NotificationTypeMeta(
        "wechat",
        "微信 / 企业微信",
        listOf(
            NotificationFieldSpec("WECHAT_CORPID", "企业 ID (CorpID)"),
            NotificationFieldSpec("WECHAT_APP_ID", "应用 AgentId"),
            NotificationFieldSpec("WECHAT_APP_SECRET", "应用 Secret", secret = true),
            NotificationFieldSpec("WECHAT_PROXY", "微信代理地址（可选）"),
        ),
    ),
    NotificationTypeMeta(
        "feishu",
        "飞书",
        listOf(
            NotificationFieldSpec("FEISHU_APP_ID", "飞书 App ID / Webhook"),
            NotificationFieldSpec("FEISHU_APP_SECRET", "飞书 App Secret", secret = true),
        ),
    ),
    NotificationTypeMeta(
        "clawbot",
        "ClawBot",
        listOf(
            NotificationFieldSpec("CLAWBOT_HOST", "ClawBot 服务地址"),
            NotificationFieldSpec("CLAWBOT_TOKEN", "访问令牌 Token", secret = true),
        ),
    ),
    NotificationTypeMeta(
        "qq",
        "QQ",
        listOf(
            NotificationFieldSpec("QQ_BOT_URL", "OneBot / NapCat HTTP 地址"),
            NotificationFieldSpec("QQ_TOKEN", "Access Token（可选）", secret = true),
            NotificationFieldSpec("QQ_USER_ID", "目标 QQ 号或群号"),
        ),
    ),
    NotificationTypeMeta(
        "vocechat",
        "VoceChat",
        listOf(
            NotificationFieldSpec("VOCECHAT_HOST", "VoceChat 地址"),
            NotificationFieldSpec("VOCECHAT_API_KEY", "Bot API Key", secret = true),
            NotificationFieldSpec("VOCECHAT_CHANNEL_ID", "频道或用户 ID"),
        ),
    ),
    NotificationTypeMeta(
        "synologychat",
        "SynologyChat",
        listOf(
            NotificationFieldSpec("SYNOLOGYCHAT_WEBHOOK", "Incoming Webhook 地址"),
            NotificationFieldSpec("SYNOLOGYCHAT_TOKEN", "Outgoing Token（可选）", secret = true),
        ),
    ),
    NotificationTypeMeta(
        "slack",
        "Slack",
        listOf(
            NotificationFieldSpec("SLACK_OAUTH_TOKEN", "Bot User OAuth Token", secret = true),
            NotificationFieldSpec("SLACK_APP_TOKEN", "App-Level Token（可选）", secret = true),
            NotificationFieldSpec("SLACK_CHANNEL", "默认频道名（如 #moviepilot）"),
        ),
    ),
    NotificationTypeMeta(
        "discord",
        "Discord",
        listOf(
            NotificationFieldSpec("DISCORD_BOT_TOKEN", "Bot Token 或 Webhook", secret = true),
            NotificationFieldSpec("DISCORD_GUILD_ID", "服务器 / 频道 ID"),
        ),
    ),
    NotificationTypeMeta(
        "dingtalk",
        "钉钉",
        listOf(
            NotificationFieldSpec("DINGTALK_WEBHOOK", "机器人 Webhook / AppKey"),
            NotificationFieldSpec("DINGTALK_SECRET", "加签密钥 / AppSecret", secret = true),
        ),
    ),
    NotificationTypeMeta(
        "webpush",
        "WebPush",
        listOf(
            NotificationFieldSpec("WEBPUSH_SUBJECT", "推送联系邮箱 (mailto:...)"),
        ),
    ),
)

private val NOTIFICATION_SCENARIOS = listOf(
    "资源下载",
    "整理入库",
    "订阅",
    "站点",
    "媒体服务器",
    "手动处理",
    "插件",
    "其它",
)

private fun notificationTypeLabel(type: String): String =
    ALL_NOTIFICATION_TYPES.firstOrNull { it.id.equals(type.trim(), ignoreCase = true) }?.label ?: type

/**
 * 通知渠道完整管理页（新增 / 点击编辑 / 删除 CRUD，持久化至 `/api/v1/system/setting/Notifications`）：
 * 全量支持全部 11 类官方通知渠道品牌徽标（`微信`、`ClawBot`、`飞书`、`Telegram`、`QQ`、`VoceChat`、`SynologyChat`、`Slack`、`Discord`、`钉钉`、`WebPush`）。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun NotificationsSettingsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()

    var channels by remember { mutableStateOf<List<ServiceConfigDto>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var editingChannel by remember { mutableStateOf<ServiceConfigDto?>(null) }
    var isCreateMode by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf<ServiceConfigDto?>(null) }

    suspend fun reload() {
        channels = repository.fetchNotificationChannels()
        isLoading = false
    }
    LaunchedEffect(Unit) { reload() }

    ExpressiveTintedScaffold(
        title = "通知渠道",
        subtitle = if (isLoading && channels.isEmpty()) "消息推送通道配置" else "已配置 ${channels.size} 个消息推送通道",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Add,
                contentDescription = "添加通知渠道",
                onClick = {
                    isCreateMode = true
                    editingChannel = ServiceConfigDto(
                        name = "",
                        type = "telegram",
                        enabled = true,
                        switchs = listOf("资源下载", "整理入库", "订阅"),
                    )
                },
            )
        },
    ) {
        if (isLoading && channels.isEmpty()) {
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
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (channels.isEmpty()) {
                    item(key = "notif_empty") {
                        CinematicPanel(padding = 20.dp) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("暂未配置通知渠道", color = colors.textPrimary, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
                                Text("点击右上角「+」即可添加微信、Telegram、飞书、Slack、Discord、钉钉、QQ 等 11 类消息渠道。", color = colors.textSecondary, fontSize = 13.sp)
                            }
                        }
                    }
                }
                items(channels, key = { it.name }) { ch ->
                    CinematicPanel(
                        padding = 16.dp,
                        modifier = Modifier.clickable {
                            isCreateMode = false
                            editingChannel = ch
                        },
                    ) {
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                NativeEntityLogo(
                                    kind = "notification",
                                    value = ch.type.ifBlank { ch.name },
                                    size = 42.dp,
                                    cornerRadius = 12.dp,
                                )
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(ch.name, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                    Text(notificationTypeLabel(ch.type), color = colors.textSecondary, fontSize = 12.sp)
                                }
                                NativeAdaptiveBadge(if (ch.enabled) "已启用" else "已停用", tint = if (ch.enabled) colors.success else colors.warning)
                                Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                            }
                            val visibleSwitchs = ch.switchs.filter { resourceSearchEnabled || it != "站点" }
                            if (visibleSwitchs.isNotEmpty()) {
                                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    visibleSwitchs.forEach { sw -> NativeAdaptiveBadge(sw) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    editingChannel?.let { current ->
        var name by remember(current, isCreateMode) { mutableStateOf(current.name) }
        var type by remember(current, isCreateMode) { mutableStateOf(current.type.ifBlank { "telegram" }.lowercase()) }
        var enabled by remember(current, isCreateMode) { mutableStateOf(current.enabled) }
        var switchs by remember(current, isCreateMode) { mutableStateOf(current.switchs.toSet()) }
        val draftConfig = remember(current, isCreateMode) {
            mutableStateMapOf<String, String>().apply { putAll(current.config) }
        }
        var saving by remember { mutableStateOf(false) }

        val activeMeta = remember(type) {
            ALL_NOTIFICATION_TYPES.firstOrNull { it.id.equals(type, ignoreCase = true) } ?: ALL_NOTIFICATION_TYPES.first()
        }
        NativeGlassSheet(onDismissRequest = { editingChannel = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text(
                    if (isCreateMode) "新增通知渠道" else "编辑通知渠道",
                    color = colors.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                )
                Text("选择渠道平台（11 类官方通道）", color = colors.textSecondary, fontSize = 12.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    ALL_NOTIFICATION_TYPES.forEach { meta ->
                        val selected = type.equals(meta.id, ignoreCase = true)
                        NativeAdaptivePill(
                            title = meta.label,
                            selected = selected,
                            leadingContent = {
                                NativeEntityLogo(
                                    kind = "notification",
                                    value = meta.id,
                                    size = 18.dp,
                                    cornerRadius = 5.dp,
                                )
                            },
                            onClick = {
                                type = meta.id
                                if (isCreateMode && name.isBlank()) {
                                    name = meta.label
                                }
                            },
                        )
                    }
                }
                NativeFormSection(title = "渠道配置") {
                    NativeFormInputRow(
                        label = "渠道实例名称",
                        value = name,
                        onValueChange = { name = it },
                        placeholder = "我的 ${activeMeta.label}",
                    )
                    activeMeta.fields.forEach { spec ->
                        NativeFormDivider()
                        NativeFormInputRow(
                            label = spec.label,
                            value = draftConfig[spec.key].orEmpty(),
                            onValueChange = { draftConfig[spec.key] = it },
                            placeholder = "输入${spec.label}",
                            isPassword = spec.secret,
                        )
                    }
                }
                Text("推送消息场景（多选）", color = colors.textSecondary, fontSize = 12.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    NOTIFICATION_SCENARIOS.filter { resourceSearchEnabled || it != "站点" }.forEach { sc ->
                        val isSel = sc in switchs
                        NativeAdaptivePill(
                            title = sc,
                            selected = isSel,
                            onClick = { switchs = if (isSel) switchs - sc else switchs + sc },
                        )
                    }
                }
                NativeFormSection {
                    NativeFormToggleRow(
                        label = "启用此通知渠道",
                        checked = enabled,
                        onCheckedChange = { enabled = it },
                    )
                }
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (!isCreateMode) {
                        Button(
                            onClick = { confirmDelete = current },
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
                        enabled = !saving && name.isNotBlank(),
                        onClick = {
                            saving = true
                            scope.launch {
                                val ok = repository.saveNotificationChannel(
                                    item = current.copy(
                                        name = name.trim(),
                                        type = type,
                                        enabled = enabled,
                                        switchs = NOTIFICATION_SCENARIOS.filter { it in switchs },
                                        config = draftConfig.toMap(),
                                    ),
                                    originalName = if (isCreateMode) null else current.name,
                                )
                                saving = false
                                editingChannel = null
                                reload()
                                snackbar?.showSnackbar(if (ok) "已保存通知渠道「${name.trim()}」" else "保存通知渠道失败")
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                        shape = CircleShape,
                        modifier = Modifier.weight(1f).height(48.dp),
                    ) {
                        Text(if (saving) "保存中…" else "保存渠道配置", fontWeight = FontWeight.Bold)
                    }
                }
                Spacer(Modifier.height(18.dp))
            }
        }
    }

    confirmDelete?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDelete = null },
            title = { Text("确认删除通知渠道") },
            text = { Text("确定要删除通知渠道「${target.name}」吗？") },
            confirmButton = {
                TextButton(onClick = {
                    val deleting = target
                    confirmDelete = null
                    editingChannel = null
                    scope.launch {
                        val ok = repository.deleteNotificationChannel(deleting.name)
                        reload()
                        snackbar?.showSnackbar(if (ok) "已删除通知渠道「${deleting.name}」" else "删除失败")
                    }
                }) { Text("删除", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = null }) { Text("取消") } },
        )
    }
}

/**
 * 渠道授权管理页（对接 `/api/v1/authorization`）：
 * - 支持一键生成 5 分钟短效绑定授权码（实时倒计时 + 复制验证码/复制绑定指令）；
 * - 支持查看已授权及待审批的机器人交互账号，管理员可直接批准或移除绑定。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ChannelAuthorizationScreen(
    repository: MoviePilotRepository,
    isAdmin: Boolean = true,
    onBack: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current

    var bindingCode by remember { mutableStateOf<ChannelBindingCodeDto?>(null) }
    var remainingSeconds by remember { mutableIntStateOf(0) }
    var isGenerating by remember { mutableStateOf(false) }
    var codeError by remember { mutableStateOf<String?>(null) }

    var records by remember { mutableStateOf<List<ChannelAuthRecordDto>>(emptyList()) }
    var isLoadingRecords by remember { mutableStateOf(true) }
    var confirmRemoveRecord by remember { mutableStateOf<ChannelAuthRecordDto?>(null) }

    /** 列表异常保留已有结果并提示用户，不让网络错误终止页面协程。 */
    suspend fun reloadRecords() {
        isLoadingRecords = true
        try {
            records = repository.fetchChannelAuthorizations()
        } catch (error: kotlinx.coroutines.CancellationException) {
            throw error
        } catch (error: Exception) {
            snackbar?.showSnackbar(error.message ?: "加载渠道授权失败")
        } finally {
            isLoadingRecords = false
        }
    }

    LaunchedEffect(Unit) { reloadRecords() }

    LaunchedEffect(bindingCode) {
        val codeSnap = bindingCode ?: return@LaunchedEffect
        while (true) {
            val elapsed = ((System.currentTimeMillis() - codeSnap.createdAtEpochMs) / 1000L).toInt()
            val left = (codeSnap.expiresInSeconds - elapsed).coerceAtLeast(0)
            remainingSeconds = left
            if (left <= 0) break
            delay(1_000L)
        }
    }

    ExpressiveTintedScaffold(
        title = "渠道授权",
        subtitle = "机器人 5 分钟绑定码与授权审批",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Refresh,
                contentDescription = "刷新授权列表",
                onClick = { scope.launch { reloadRecords() } },
            )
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
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            item(key = "auth_code_generator") {
                CinematicPanel(padding = 18.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Box(
                                modifier = Modifier
                                    .size(40.dp)
                                    .clip(CircleShape)
                                    .background(colors.accent.copy(alpha = 0.16f)),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(Icons.Rounded.Key, contentDescription = null, tint = colors.accent, modifier = Modifier.size(21.dp))
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Text("5 分钟短效绑定授权码", color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                Text("在机器人私聊中发送绑定指令即可关联当前 MoviePilot 账号", color = colors.textSecondary, fontSize = 12.sp)
                            }
                        }

                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf("telegram", "wechat", "feishu", "slack", "discord", "dingtalk", "qq", "vocechat", "clawbot").forEach { ch ->
                                NativeEntityLogo(kind = "notification", value = ch, size = 26.dp, cornerRadius = 7.dp)
                            }
                        }

                        val activeCode = bindingCode?.takeIf { remainingSeconds > 0 }
                        if (activeCode != null) {
                            val mm = remainingSeconds / 60
                            val ss = remainingSeconds % 60
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(16.dp))
                                    .background(colors.chipFill)
                                    .border(1.dp, colors.accent.copy(alpha = 0.45f), RoundedCornerShape(16.dp))
                                    .padding(16.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    text = activeCode.code,
                                    color = colors.accent,
                                    fontSize = 28.sp,
                                    fontWeight = FontWeight.ExtraBold,
                                    fontFamily = FontFamily.Monospace,
                                )
                                NativeAdaptiveBadge(
                                    text = String.format("有效期剩余 %02d:%02d", mm, ss),
                                    tint = if (remainingSeconds <= 60) colors.warning else colors.success,
                                )
                                Text(
                                    text = activeCode.commandHint,
                                    color = colors.textSecondary,
                                    fontSize = 12.5.sp,
                                    fontFamily = FontFamily.Monospace,
                                )
                                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                    NativeAdaptivePill(
                                        title = "复制绑定码",
                                        selected = false,
                                        icon = Icons.Rounded.ContentCopy,
                                        onClick = {
                                            clipboard.setText(AnnotatedString(activeCode.code))
                                            scope.launch { snackbar?.showSnackbar("已复制绑定码 ${activeCode.code}") }
                                        },
                                    )
                                    NativeAdaptivePill(
                                        title = "复制完整指令",
                                        selected = true,
                                        icon = Icons.Rounded.ContentCopy,
                                        onClick = {
                                            clipboard.setText(AnnotatedString(activeCode.commandHint))
                                            scope.launch { snackbar?.showSnackbar("已复制指令 ${activeCode.commandHint}") }
                                        },
                                    )
                                }
                            }
                        }

                        codeError?.let { err ->
                            Text(err, color = colors.warning, fontSize = 12.5.sp)
                        }

                        Button(
                            enabled = !isGenerating,
                            onClick = {
                                scope.launch {
                                    isGenerating = true
                                    codeError = null
                                    repository.generateChannelBindingCode()
                                        .onSuccess { dto ->
                                            bindingCode = dto
                                            remainingSeconds = dto.expiresInSeconds
                                        }
                                        .onFailure { e ->
                                            codeError = e.message ?: "生成绑定码失败"
                                        }
                                    isGenerating = false
                                }
                            },
                            colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                            shape = CircleShape,
                            modifier = Modifier.fillMaxWidth().height(48.dp),
                        ) {
                            if (isGenerating) {
                                CircularProgressIndicator(color = colors.primaryButtonFg, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(8.dp))
                            }
                            Text(
                                if (isGenerating) "正在生成…" else if (activeCode != null) "重新生成绑定码" else "生成 5 分钟绑定码",
                                fontWeight = FontWeight.Bold,
                            )
                        }
                    }
                }
            }

            item(key = "auth_records_header") {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("已关联与待审批渠道账号", color = colors.textSecondary, fontSize = 13.sp)
                    if (isLoadingRecords && records.isEmpty()) {
                        ProvideSkeletonShimmer {
                            NativeSkeletonBlock(cornerRadius = 4.dp, role = SkeletonSurfaceRole.Bar, modifier = Modifier.size(width = 36.dp, height = 12.dp))
                        }
                    } else {
                        Text("${records.size} 项", color = colors.textMuted, fontSize = 12.sp)
                    }
                }
            }

            if (isLoadingRecords && records.isEmpty()) {
                item(key = "auth_records_loading") {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.IconRow,
                        count = 3,
                        contentPadding = PaddingValues(0.dp),
                        scrollable = false,
                    )
                }
            } else if (records.isEmpty()) {
                item(key = "auth_records_empty") {
                    CinematicPanel(padding = 20.dp, showsShadow = false) {
                        Text(
                            "暂无已绑定的外部渠道账号。生成上方 5 分钟授权码后，在 Telegram / 微信 / 飞书等机器人对话框发送绑定指令即可完成授权。",
                            color = colors.textSecondary,
                            fontSize = 13.sp,
                        )
                    }
                }
            } else {
                items(records, key = { it.id }) { rec ->
                    val isPending = rec.status == "pending"
                    CinematicPanel(padding = 15.dp) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            NativeEntityLogo(
                                kind = "notification",
                                value = rec.channel,
                                size = 40.dp,
                                cornerRadius = 11.dp,
                            )
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Text(
                                        text = rec.channelUsername.ifBlank { rec.channelUserId },
                                        color = colors.textPrimary,
                                        fontSize = 15.sp,
                                        fontWeight = FontWeight.Bold,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    NativeAdaptiveBadge(
                                        text = when (rec.status) {
                                            "pending" -> "待审批"
                                            "approved" -> "已授权"
                                            "disabled" -> "已停用"
                                            "rejected" -> "已拒绝"
                                            else -> rec.status
                                        },
                                        tint = if (rec.status == "approved") colors.success else colors.warning,
                                    )
                                }
                                val sub = buildList {
                                    add(notificationTypeLabel(rec.channel))
                                    if (rec.boundUsername.isNotBlank()) add("绑定至 ${rec.boundUsername}")
                                    if (rec.createdAt.isNotBlank()) add(rec.createdAt)
                                }.joinToString(" · ")
                                Text(sub, color = colors.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            if (isPending && isAdmin) {
                                NativeAdaptivePill(
                                    title = "批准",
                                    selected = true,
                                    onClick = {
                                        scope.launch {
                                            val (ok, msg) = repository.approveChannelAuthorization(rec.id)
                                            if (ok) reloadRecords()
                                            snackbar?.showSnackbar(msg)
                                        }
                                    },
                                )
                            }
                            if (isAdmin) {
                                IconButton(
                                    onClick = { confirmRemoveRecord = rec },
                                    modifier = Modifier.size(34.dp),
                                ) {
                                    Icon(Icons.Rounded.Delete, contentDescription = "解除绑定", tint = colors.danger, modifier = Modifier.size(18.dp))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    confirmRemoveRecord?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmRemoveRecord = null },
            title = { Text("解除渠道授权？") },
            text = { Text("确定要移除「${target.channelUsername.ifBlank { target.channelUserId }}」的渠道绑定权限吗？") },
            dismissButton = {
                TextButton(onClick = { confirmRemoveRecord = null }) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val removing = target
                        confirmRemoveRecord = null
                        scope.launch {
                            val (ok, msg) = repository.deleteChannelAuthorization(removing.id)
                            if (ok) reloadRecords()
                            snackbar?.showSnackbar(msg)
                        }
                    },
                ) {
                    Text("解除绑定", color = colors.danger)
                }
            },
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

    ExpressiveTintedScaffold(
        title = "播放偏好",
        subtitle = store.summaryText,
        onBack = onBack,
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
                        "播放内核与解码",
                        color = colors.textSecondary,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                    CinematicPanel(padding = 16.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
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
                            HorizontalDivider(color = colors.divider)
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
                            IconButton(
                                onClick = { scope.launch { reloadBindings() } },
                                enabled = !bindingsLoading,
                                modifier = Modifier.size(30.dp),
                            ) {
                                Icon(
                                    Icons.Rounded.Refresh,
                                    contentDescription = "刷新媒体服务器绑定状态",
                                    tint = colors.textMuted,
                                    modifier = Modifier.size(18.dp),
                                )
                            }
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
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Refresh,
                contentDescription = "刷新媒体服务器绑定状态",
                onClick = {
                    if (!bindingsLoading) {
                        scope.launch { reloadBindings() }
                    }
                },
            )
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
