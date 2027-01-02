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
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.CheckBox
import androidx.compose.material.icons.rounded.CheckBoxOutlineBlank
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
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
import com.moviepilot.designsystem.NativeFormSearchBar
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeFormToggleRow
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeSegmentedControl
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.rustbridge.AuthorizationChannelDto
import com.moviepilot.rustbridge.ChannelApiConflictException
import com.moviepilot.rustbridge.ChannelAuthRecordDto
import com.moviepilot.rustbridge.ChannelBindingCodeDto
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val DEFAULT_MEMBER_SCOPES = listOf("search", "subscribe", "download")
private val ALL_MEMBER_SCOPES = listOf("search", "subscribe", "download", "schedule")

/**
 * 渠道授权管理页（完整对齐 Web `ChannelAuthorizationDialog.vue` 与 `/api/v1/authorization` 契约）：
 * - 一键生成 5 分钟短效绑定授权码（指令格式严格为 `绑定账号 <code>`）；
 * - 支持按「待审批 / 已授权 / 已停用 / 全部」筛选与关键字搜索；
 * - 管理员支持直接授权新成员、编辑成员角色与权限范围、按版本永久删除、以及事务化批量审批/拒绝/停用/删除。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun ChannelAuthorizationScreen(
    repository: MoviePilotRepository,
    isAdmin: Boolean = true,
    onBack: () -> Unit,
    embedded: Boolean = false,
    addTrigger: Int = 0,
    batchToggleTrigger: Int = 0,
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
    var channels by remember { mutableStateOf<List<AuthorizationChannelDto>>(emptyList()) }
    var isLoadingRecords by remember { mutableStateOf(true) }

    var statusFilter by remember { mutableStateOf("pending") } // "pending" | "approved" | "inactive" | "all"
    var keyword by remember { mutableStateOf("") }
    var selectionMode by remember { mutableStateOf(false) }
    var selectedIds by remember { mutableStateOf<Set<String>>(emptySet()) }

    var showCreateSheet by remember { mutableStateOf(false) }
    var editingMember by remember { mutableStateOf<ChannelAuthRecordDto?>(null) }
    var confirmHardDelete by remember { mutableStateOf<ChannelAuthRecordDto?>(null) }
    var pendingBatchAction by remember { mutableStateOf<Pair<String, List<ChannelAuthRecordDto>>?>(null) }

    suspend fun reloadRecords() {
        isLoadingRecords = true
        try {
            val snap = repository.fetchChannelAuthorizationSnapshot().getOrThrow()
            records = snap.members
            channels = snap.channels
            selectedIds = selectedIds.intersect(snap.members.map { it.id }.toSet())
        } catch (error: CancellationException) {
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

    val filteredRecords = remember(records, statusFilter, keyword) {
        val q = keyword.trim().lowercase()
        records.filter { rec ->
            val matchesStatus = when (statusFilter) {
                "pending" -> rec.status == "pending"
                "approved" -> rec.status == "approved"
                "inactive" -> rec.status == "disabled" || rec.status == "rejected"
                else -> true
            }
            val matchesKeyword = q.isEmpty() || listOf(
                rec.channelUsername,
                rec.channelUserId,
                rec.boundUsername,
                rec.source,
                rec.channel,
            ).any { it.lowercase().contains(q) }
            matchesStatus && matchesKeyword
        }
    }

    val selectedRecords = remember(filteredRecords, selectedIds) {
        filteredRecords.filter { it.id in selectedIds }
    }

    val pendingCount = remember(records) { records.count { it.status == "pending" } }
    val approvedCount = remember(records) { records.count { it.status == "approved" } }
    val inactiveCount = remember(records) { records.count { it.status == "disabled" || it.status == "rejected" } }

    LaunchedEffect(addTrigger) {
        if (addTrigger > 0 && isAdmin) showCreateSheet = true
    }
    LaunchedEffect(batchToggleTrigger) {
        if (batchToggleTrigger > 0 && isAdmin) {
            selectionMode = !selectionMode
            if (!selectionMode) selectedIds = emptySet()
        }
    }

    @Composable
    fun AuthBody() {
        PullToRefreshBox(
            isRefreshing = isLoadingRecords && records.isNotEmpty(),
            onRefresh = { scope.launch { reloadRecords() } },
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
                                Text("在机器人私聊中发送「绑定账号 授权码」即可关联当前 MoviePilot 账号", color = colors.textSecondary, fontSize = 12.sp)
                            }
                        }

                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf("telegram", "wechat", "wechatclawbot", "feishu", "slack", "discord", "dingtalk", "qqbot", "vocechat").forEach { ch ->
                                NativeEntityLogo(kind = "notification", value = ch, size = 26.dp, cornerRadius = 7.dp)
                            }
                        }

                        val activeCode = bindingCode?.takeIf { remainingSeconds > 0 }
                        if (activeCode != null) {
                            val mm = remainingSeconds / 60
                            val ss = remainingSeconds % 60
                            val commandText = activeCode.commandHint.ifBlank { "绑定账号 ${activeCode.code}" }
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
                                    fontSize = 26.sp,
                                    fontWeight = FontWeight.ExtraBold,
                                    fontFamily = FontFamily.Monospace,
                                )
                                NativeAdaptiveBadge(
                                    text = String.format("有效期剩余 %02d:%02d", mm, ss),
                                    tint = if (remainingSeconds <= 60) colors.warning else colors.success,
                                )
                                Text(
                                    text = commandText,
                                    color = colors.textSecondary,
                                    fontSize = 13.sp,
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
                                        title = "复制绑定指令",
                                        selected = true,
                                        icon = Icons.Rounded.ContentCopy,
                                        onClick = {
                                            clipboard.setText(AnnotatedString(commandText))
                                            scope.launch { snackbar?.showSnackbar("已复制指令：$commandText") }
                                        },
                                    )
                                }
                            }
                        }

                        codeError?.let { err ->
                            Text(err, color = colors.warning, fontSize = 12.sp)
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

            if (isAdmin) {
                item(key = "auth_filters") {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf(
                                "pending" to (if (pendingCount > 0) "待审批 $pendingCount" else "待审批"),
                                "approved" to (if (approvedCount > 0) "已授权 $approvedCount" else "已授权"),
                                "inactive" to (if (inactiveCount > 0) "已停用 $inactiveCount" else "已停用"),
                            ).forEach { (key, label) ->
                                NativeAdaptivePill(
                                    title = label,
                                    selected = statusFilter == key,
                                    onClick = {
                                        statusFilter = key
                                        selectedIds = emptySet()
                                    },
                                )
                            }
                        }
                        NativeFormSearchBar(
                            value = keyword,
                            onValueChange = {
                                keyword = it
                                selectedIds = emptySet()
                            },
                            placeholder = "搜索昵称、发送者 ID、关联账号或渠道…",
                        )
                    }
                }

                if (selectionMode && filteredRecords.isNotEmpty()) {
                    item(key = "batch_bar") {
                        val allSelected = filteredRecords.isNotEmpty() && selectedRecords.size == filteredRecords.size
                        CinematicPanel(padding = 12.dp, showsShadow = false) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        modifier = Modifier.clickable {
                                            selectedIds = if (allSelected) emptySet() else filteredRecords.map { it.id }.toSet()
                                        },
                                    ) {
                                        Icon(
                                            imageVector = if (allSelected) Icons.Rounded.CheckBox else Icons.Rounded.CheckBoxOutlineBlank,
                                            contentDescription = null,
                                            tint = colors.accent,
                                            modifier = Modifier.size(20.dp),
                                        )
                                        Text(
                                            if (allSelected) "取消全选" else "全选当前 (${filteredRecords.size})",
                                            color = colors.textPrimary,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    }
                                    Text("已选 ${selectedRecords.size} 项", color = colors.textSecondary, fontSize = 12.sp)
                                }
                                if (selectedRecords.isNotEmpty()) {
                                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        if (statusFilter == "pending" || statusFilter == "all") {
                                            NativeAdaptivePill(
                                                title = "批量通过",
                                                selected = true,
                                                onClick = { pendingBatchAction = "approve" to selectedRecords },
                                            )
                                            NativeAdaptivePill(
                                                title = "批量拒绝",
                                                selected = false,
                                                onClick = { pendingBatchAction = "reject" to selectedRecords },
                                            )
                                        }
                                        if (statusFilter == "approved" || statusFilter == "all") {
                                            NativeAdaptivePill(
                                                title = "批量停用",
                                                selected = false,
                                                onClick = { pendingBatchAction = "disable" to selectedRecords },
                                            )
                                        }
                                        NativeAdaptivePill(
                                            title = "批量删除",
                                            selected = false,
                                            tint = colors.danger,
                                            onClick = { pendingBatchAction = "delete" to selectedRecords },
                                        )
                                    }
                                }
                            }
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
                    Text("渠道成员与审批记录", color = colors.textSecondary, fontSize = 13.sp)
                    if (isLoadingRecords && records.isEmpty()) {
                        ProvideSkeletonShimmer {
                            NativeSkeletonBlock(cornerRadius = 4.dp, role = SkeletonSurfaceRole.Bar, modifier = Modifier.size(width = 36.dp, height = 12.dp))
                        }
                    } else {
                        Text("${filteredRecords.size} 项", color = colors.textMuted, fontSize = 12.sp)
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
            } else if (filteredRecords.isEmpty()) {
                item(key = "auth_records_empty") {
                    CinematicPanel(padding = 20.dp, showsShadow = false) {
                        Text(
                            if (records.isEmpty()) {
                                "暂无渠道授权记录。生成上方 5 分钟授权码后，在机器人私聊发送「绑定账号 授权码」，或点击右上角「+」直接添加授权。"
                            } else {
                                "当前筛选条件下没有匹配的授权记录。"
                            },
                            color = colors.textSecondary,
                            fontSize = 13.sp,
                        )
                    }
                }
            } else {
                items(filteredRecords, key = { it.id }) { rec ->
                    val checked = rec.id in selectedIds
                    CinematicPanel(
                        padding = 15.dp,
                        modifier = Modifier.clickable(enabled = isAdmin) {
                            if (selectionMode) {
                                selectedIds = if (checked) selectedIds - rec.id else selectedIds + rec.id
                            } else {
                                editingMember = rec
                            }
                        },
                    ) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                if (selectionMode && isAdmin) {
                                    Checkbox(
                                        checked = checked,
                                        onCheckedChange = { c ->
                                            selectedIds = if (c) selectedIds + rec.id else selectedIds - rec.id
                                        },
                                    )
                                }
                                NativeEntityLogo(
                                    kind = "notification",
                                    value = rec.channel,
                                    size = 40.dp,
                                    cornerRadius = 11.dp,
                                )
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text(
                                            text = rec.channelUsername.ifBlank { rec.channelUserId },
                                            color = colors.textPrimary,
                                            fontSize = 15.sp,
                                            fontWeight = FontWeight.Bold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f, fill = false),
                                        )
                                        NativeAdaptiveBadge(
                                            text = when (rec.status) {
                                                "pending" -> "待审批"
                                                "approved" -> "已授权"
                                                "disabled" -> "已停用"
                                                "rejected" -> "已拒绝"
                                                else -> rec.status
                                            },
                                            tint = when (rec.status) {
                                                "approved" -> colors.success
                                                "pending" -> colors.warning
                                                else -> colors.textMuted
                                            },
                                        )
                                    }
                                    val sub = buildList {
                                        add(rec.source.ifBlank { channelProviderLabel(rec.channel) })
                                        if (rec.channelUserId.isNotBlank() && rec.channelUsername.isNotBlank()) add(rec.channelUserId)
                                        if (rec.boundUsername.isNotBlank()) add("绑定至 ${rec.boundUsername}")
                                        if (rec.createdAt.isNotBlank()) add(rec.createdAt)
                                    }.joinToString(" · ")
                                    Text(sub, color = colors.textSecondary, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                }
                                if (isAdmin && !selectionMode) {
                                    if (rec.status == "pending") {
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
                                    IconButton(
                                        onClick = { editingMember = rec },
                                        modifier = Modifier.size(34.dp),
                                    ) {
                                        Icon(Icons.Rounded.Edit, contentDescription = "编辑权限", tint = colors.accent, modifier = Modifier.size(18.dp))
                                    }
                                    IconButton(
                                        onClick = { confirmHardDelete = rec },
                                        modifier = Modifier.size(34.dp),
                                    ) {
                                        Icon(Icons.Rounded.Delete, contentDescription = "删除记录", tint = colors.danger, modifier = Modifier.size(18.dp))
                                    }
                                }
                            }
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                NativeAdaptiveBadge(
                                    text = if (rec.role == "admin") "管理员" else "普通成员",
                                    tint = if (rec.role == "admin") colors.accent else colors.brand,
                                )
                                rec.scopes.forEach { sc ->
                                    val lbl = CHANNEL_INTERACTION_SCOPES.firstOrNull { it.first == sc }?.second ?: sc
                                    NativeAdaptiveBadge(lbl)
                                }
                                if (!rec.channelEnabled) {
                                    NativeAdaptiveBadge("渠道已停用", tint = colors.warning)
                                }
                            }
                        }
                    }
                }
            }
        }
        }
    }

    if (embedded) {
        AuthBody()
    } else {
        ExpressiveTintedScaffold(
            title = "渠道授权",
            subtitle = "机器人 5 分钟绑定码与授权审批",
            onBack = onBack,
            actions = {
                if (isAdmin) {
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.Checklist,
                        contentDescription = if (selectionMode) "退出批量选择" else "批量管理",
                        onClick = {
                            selectionMode = !selectionMode
                            if (!selectionMode) selectedIds = emptySet()
                        },
                    )
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.Add,
                        contentDescription = "直接添加渠道授权",
                        onClick = { showCreateSheet = true },
                    )
                }
            },
        ) {
            AuthBody()
        }
    }

    // 直接创建渠道授权 Sheet
    if (showCreateSheet) {
        ChannelMemberEditorSheet(
            existing = null,
            channels = channels,
            onDismiss = { showCreateSheet = false },
            onSubmit = { notificationId, senderId, displayName, status, role, scopes ->
                scope.launch {
                    repository.createChannelAuthorization(
                        notificationId = notificationId,
                        senderId = senderId,
                        displayName = displayName,
                        role = role,
                        scopes = scopes,
                        status = status,
                    ).onSuccess {
                        showCreateSheet = false
                        reloadRecords()
                        snackbar?.showSnackbar("已直接授权该渠道成员")
                    }.onFailure { err ->
                        snackbar?.showSnackbar(err.message ?: "创建渠道授权失败")
                    }
                }
            },
        )
    }

    // 编辑已有成员状态、角色与权限 Sheet
    editingMember?.let { member ->
        ChannelMemberEditorSheet(
            existing = member,
            channels = channels,
            onDismiss = { editingMember = null },
            onSubmit = { _, _, _, status, role, scopes ->
                scope.launch {
                    repository.updateChannelAuthorization(
                        id = member.id,
                        status = status,
                        role = role,
                        scopes = scopes,
                    ).onSuccess {
                        editingMember = null
                        reloadRecords()
                        snackbar?.showSnackbar("已更新渠道授权权限")
                    }.onFailure { err ->
                        snackbar?.showSnackbar(err.message ?: "更新渠道授权失败")
                    }
                }
            },
        )
    }

    // 永久删除单条成员确认弹窗（已授权成员需显式二次确认）
    confirmHardDelete?.let { target ->
        val isApproved = target.status == "approved"
        var confirmedApproved by remember(target.id) { mutableStateOf(!isApproved) }
        AlertDialog(
            onDismissRequest = { confirmHardDelete = null },
            title = { Text(if (isApproved) "删除已授权渠道成员" else "删除渠道授权记录") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        if (isApproved) {
                            "「${target.channelUsername.ifBlank { target.channelUserId }}」当前为已授权状态。删除后该成员将失去机器人操作权限，历史任务记录保留。"
                        } else {
                            "确定要永久删除「${target.channelUsername.ifBlank { target.channelUserId }}」的渠道记录吗？"
                        },
                    )
                    if (isApproved) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.clickable { confirmedApproved = !confirmedApproved },
                        ) {
                            Checkbox(checked = confirmedApproved, onCheckedChange = { confirmedApproved = it })
                            Text("我确认永久删除此已授权成员", fontSize = 13.sp)
                        }
                    }
                }
            },
            dismissButton = { TextButton(onClick = { confirmHardDelete = null }) { Text("取消") } },
            confirmButton = {
                TextButton(
                    enabled = confirmedApproved,
                    onClick = {
                        val deleting = target
                        confirmHardDelete = null
                        scope.launch {
                            repository.hardDeleteChannelAuthorization(
                                id = deleting.id,
                                expectedUpdatedAt = deleting.updatedAt,
                                confirmApproved = isApproved,
                            ).onSuccess {
                                reloadRecords()
                                snackbar?.showSnackbar("已删除渠道授权记录")
                            }.onFailure { err ->
                                if (err is ChannelApiConflictException) {
                                    reloadRecords()
                                    snackbar?.showSnackbar("记录版本已变更，已刷新列表，请重新确认")
                                } else {
                                    snackbar?.showSnackbar(err.message ?: "删除失败")
                                }
                            }
                        }
                    },
                ) { Text("永久删除", color = colors.danger) }
            },
        )
    }

    // 批量操作确认弹窗
    pendingBatchAction?.let { (action, targets) ->
        val hasApproved = targets.any { it.status == "approved" }
        var confirmApproved by remember(action, targets) { mutableStateOf(!(action == "delete" && hasApproved)) }
        var approveScopes by remember(action, targets) { mutableStateOf(DEFAULT_MEMBER_SCOPES.toSet()) }
        val actionTitle = when (action) {
            "approve" -> "批量通过审批"
            "reject" -> "批量拒绝申请"
            "disable" -> "批量停用成员"
            else -> "批量永久删除"
        }
        AlertDialog(
            onDismissRequest = { pendingBatchAction = null },
            title = { Text("$actionTitle（${targets.size} 项）") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("将在同一事务中对已选中的 ${targets.size} 条渠道记录执行「$actionTitle」操作。")
                    if (action == "approve") {
                        Text("批量通过授予普通成员权限：", fontSize = 12.sp, color = colors.textSecondary)
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            CHANNEL_INTERACTION_SCOPES.forEach { (sc, label) ->
                                val sel = sc in approveScopes
                                NativeAdaptivePill(
                                    title = label,
                                    selected = sel,
                                    onClick = { approveScopes = if (sel) approveScopes - sc else approveScopes + sc },
                                )
                            }
                        }
                    }
                    if (action == "delete" && hasApproved) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.clickable { confirmApproved = !confirmApproved },
                        ) {
                            Checkbox(checked = confirmApproved, onCheckedChange = { confirmApproved = it })
                            Text("包含已授权成员，我确认永久删除", fontSize = 13.sp)
                        }
                    }
                }
            },
            dismissButton = { TextButton(onClick = { pendingBatchAction = null }) { Text("取消") } },
            confirmButton = {
                TextButton(
                    enabled = confirmApproved && (action != "approve" || approveScopes.isNotEmpty()),
                    onClick = {
                        pendingBatchAction = null
                        scope.launch {
                            repository.batchChannelAuthorizations(
                                action = action,
                                targets = targets.map { it.id to it.updatedAt },
                                scopes = if (action == "approve") ALL_MEMBER_SCOPES.filter { it in approveScopes } else null,
                                confirmApproved = action == "delete" && hasApproved,
                            ).onSuccess {
                                selectedIds = emptySet()
                                selectionMode = false
                                reloadRecords()
                                snackbar?.showSnackbar("已完成$actionTitle")
                            }.onFailure { err ->
                                if (err is ChannelApiConflictException) {
                                    reloadRecords()
                                    snackbar?.showSnackbar("部分成员已被其他操作修改，已刷新列表")
                                } else {
                                    snackbar?.showSnackbar(err.message ?: "${actionTitle}失败")
                                }
                            }
                        }
                    },
                ) {
                    Text(
                        actionTitle,
                        color = if (action == "delete" || action == "reject") colors.danger else colors.accent,
                    )
                }
            },
        )
    }
}

/**
 * 直接授权新成员 / 编辑已有成员状态、角色与权限范围的半屏弹窗。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun ChannelMemberEditorSheet(
    existing: ChannelAuthRecordDto?,
    channels: List<AuthorizationChannelDto>,
    onDismiss: () -> Unit,
    onSubmit: (
        notificationId: String,
        senderId: String,
        displayName: String,
        status: String,
        role: String,
        scopes: List<String>,
    ) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val enabledChannels = remember(channels) { channels.filter { it.enabled } }
    var notificationId by remember(existing, enabledChannels) {
        mutableStateOf(existing?.notificationId?.ifBlank { null } ?: enabledChannels.firstOrNull()?.id.orEmpty())
    }
    var senderId by remember(existing) { mutableStateOf(existing?.channelUserId.orEmpty()) }
    var displayName by remember(existing) { mutableStateOf(existing?.channelUsername.orEmpty()) }
    var status by remember(existing) {
        mutableStateOf(if (existing == null || existing.status == "pending") "approved" else existing.status)
    }
    var role by remember(existing) { mutableStateOf(existing?.role ?: "member") }
    var scopes by remember(existing) {
        mutableStateOf((existing?.scopes?.takeIf { it.isNotEmpty() } ?: DEFAULT_MEMBER_SCOPES).toSet())
    }
    var adminConfirmed by remember(existing) {
        mutableStateOf(existing?.role == "admin" && existing.status == "approved")
    }

    val needsAdminConfirm = role == "admin" && !(existing?.role == "admin" && existing.status == "approved")
    val canSubmit = (existing != null || (notificationId.isNotBlank() && senderId.trim().isNotEmpty())) &&
        (!needsAdminConfirm || adminConfirmed) &&
        (role == "admin" || scopes.isNotEmpty())

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text(
                if (existing == null) "直接授权渠道成员" else "编辑成员权限",
                color = colors.textPrimary,
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
            )

            if (existing == null) {
                Text("选择目标交互渠道", color = colors.textSecondary, fontSize = 12.sp)
                if (enabledChannels.isEmpty()) {
                    CinematicPanel(padding = 12.dp, showsShadow = false) {
                        Text("暂无已开启机器人交互的通知渠道，请先在「通知渠道」中启用至少一个支持交互的连接。", color = colors.warning, fontSize = 12.sp)
                    }
                } else {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        enabledChannels.forEach { ch ->
                            NativeAdaptivePill(
                                title = "${ch.name} · ${channelProviderLabel(ch.channel)}",
                                selected = notificationId == ch.id,
                                leadingContent = {
                                    NativeEntityLogo(kind = "notification", value = ch.channel, size = 18.dp, cornerRadius = 5.dp)
                                },
                                onClick = { notificationId = ch.id },
                            )
                        }
                    }
                }
                NativeFormSection(title = "平台用户身份") {
                    NativeFormInputRow(
                        label = "发送者 ID",
                        value = senderId,
                        onValueChange = { senderId = it },
                        placeholder = "完整平台用户 ID（非群 ID）",
                        monospace = true,
                    )
                    NativeFormDivider()
                    NativeFormInputRow(
                        label = "显示名称（备注）",
                        value = displayName,
                        onValueChange = { displayName = it },
                        placeholder = "可选昵称",
                    )
                }
            } else {
                CinematicPanel(padding = 12.dp, showsShadow = false) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(existing.channelUsername.ifBlank { existing.channelUserId }, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                        Text(
                            "${existing.source.ifBlank { channelProviderLabel(existing.channel) }} · ${existing.channelUserId}",
                            color = colors.textSecondary,
                            fontSize = 12.sp,
                            fontFamily = FontFamily.Monospace,
                        )
                    }
                }
                Text("授权状态", color = colors.textSecondary, fontSize = 12.sp)
                NativeSegmentedControl(
                    options = listOf("已授权", "已停用", "已拒绝"),
                    selectedIndex = when (status) {
                        "disabled" -> 1
                        "rejected" -> 2
                        else -> 0
                    },
                    onSelect = { idx ->
                        status = when (idx) {
                            1 -> "disabled"
                            2 -> "rejected"
                            else -> "approved"
                        }
                    },
                )
            }

            Text("成员角色", color = colors.textSecondary, fontSize = 12.sp)
            NativeSegmentedControl(
                options = listOf("普通成员", "渠道管理员"),
                selectedIndex = if (role == "admin") 1 else 0,
                onSelect = { idx ->
                    role = if (idx == 1) "admin" else "member"
                    if (role != "admin") adminConfirmed = false
                },
            )

            if (needsAdminConfirm) {
                NativeFormSection {
                    NativeFormToggleRow(
                        label = "确认授予渠道管理员权限",
                        subtitle = "渠道管理员可执行搜索、订阅、下载与定时任务全部操作",
                        checked = adminConfirmed,
                        onCheckedChange = { adminConfirmed = it },
                    )
                }
            }

            if (role != "admin") {
                Text("允许操作范围（至少选 1 项）", color = colors.textSecondary, fontSize = 12.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    CHANNEL_INTERACTION_SCOPES.forEach { (sc, label) ->
                        val sel = sc in scopes
                        NativeAdaptivePill(
                            title = label,
                            selected = sel,
                            onClick = { scopes = if (sel) scopes - sc else scopes + sc },
                        )
                    }
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(
                    onClick = onDismiss,
                    shape = CircleShape,
                    modifier = Modifier.height(48.dp),
                ) { Text("取消") }
                Button(
                    enabled = canSubmit,
                    onClick = {
                        val finalScopes = if (role == "admin") ALL_MEMBER_SCOPES else ALL_MEMBER_SCOPES.filter { it in scopes }
                        onSubmit(notificationId, senderId.trim(), displayName.trim(), status, role, finalScopes)
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.weight(1f).height(48.dp),
                ) { Text(if (existing == null) "确认授权" else "保存修改", fontWeight = FontWeight.Bold) }
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}
