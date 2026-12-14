package com.moviepilot.feature.settings

import android.content.Intent
import android.net.Uri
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
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Warning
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
import androidx.compose.material3.OutlinedButton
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
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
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
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeFormToggleRow
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeSegmentedControl
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.rustbridge.AdmissionRuleDto
import com.moviepilot.rustbridge.ChannelApiConflictException
import com.moviepilot.rustbridge.ChannelConnectionFormDto
import com.moviepilot.rustbridge.ChannelConnectionInfoDto
import com.moviepilot.rustbridge.ChannelConnectionReferencesDto
import com.moviepilot.rustbridge.ChannelPlatformCapabilitiesDto
import com.moviepilot.rustbridge.ChannelSettingsDto
import com.moviepilot.rustbridge.InteractionMatchDto
import com.moviepilot.rustbridge.InteractionPolicyDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.NotificationRouteDto
import com.moviepilot.rustbridge.NotificationRuleAccountDto
import com.moviepilot.rustbridge.NotificationRuleDto
import com.moviepilot.rustbridge.NotificationSendTimeDto
import com.moviepilot.rustbridge.NoticeSettings
import com.moviepilot.rustbridge.validNoticeTime
import com.moviepilot.rustbridge.NotificationTimeConfigDto
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.net.URLEncoder

/** 平台连接配置字段类型。 */
private enum class ChannelFieldKind { TEXT, SECRET, INTEGER, BOOLEAN }

/** 单个平台连接配置字段描述。 */
private data class ChannelFieldSpec(
    val key: String,
    val label: String,
    val kind: ChannelFieldKind = ChannelFieldKind.TEXT,
    val placeholder: String = "",
    val defaultValue: String = "",
)

/** 内置 12 类官方通知渠道提供方目录（对齐后端 `app/schemas/channel.py` 与 Web `NotificationChannelInfoDialog.vue`）。 */
internal val BUILTIN_CHANNEL_PROVIDERS: List<Pair<String, String>> = listOf(
    "wechat" to "企业微信",
    "wechatclawbot" to "微信",
    "telegram" to "Telegram",
    "feishu" to "飞书",
    "slack" to "Slack",
    "discord" to "Discord",
    "synologychat" to "SynologyChat",
    "dingtalk" to "钉钉",
    "vocechat" to "VoceChat",
    "qqbot" to "QQ 机器人",
    "apppush" to "App 推送",
    "webpush" to "WebPush",
)

/** 全部 9 类官方通知消息场景（含「智能体」）。 */
internal val ALL_NOTIFICATION_MESSAGE_TYPES: List<String> = listOf(
    "资源下载",
    "整理入库",
    "订阅",
    "站点",
    "媒体服务器",
    "手动处理",
    "插件",
    "智能体",
    "其它",
)

/** 渠道交互能力范围字典。 */
internal val CHANNEL_INTERACTION_SCOPES: List<Pair<String, String>> = listOf(
    "search" to "搜索",
    "subscribe" to "订阅",
    "download" to "下载",
    "schedule" to "定时任务",
)

private val CLOCK_REGEX = Regex("^(?:[01][0-9]|2[0-3]):[0-5][0-9]$")

/** 根据后端提供方标识返回中文显示名称。 */
internal fun channelProviderLabel(provider: String, providersMap: Map<String, String> = emptyMap()): String {
    val norm = provider.trim().lowercase()
    providersMap[provider]?.takeIf { it.isNotBlank() }?.let { return it }
    providersMap[norm]?.takeIf { it.isNotBlank() }?.let { return it }
    return BUILTIN_CHANNEL_PROVIDERS.firstOrNull { it.first == norm }?.second ?: when (norm) {
        "qq" -> "QQ 机器人"
        "clawbot" -> "微信"
        else -> provider
    }
}

/** 返回指定平台的连接级配置字段清单（严格不含目标/授权/管理员等历史字段）。 */
private fun providerConnectionFields(provider: String, wechatMode: String = "app"): List<ChannelFieldSpec> =
    when (provider.trim().lowercase()) {
        "wechat" -> if (wechatMode == "bot") {
            listOf(
                ChannelFieldSpec("WECHAT_BOT_ID", "机器人 ID", placeholder = "企业微信机器人 Bot ID"),
                ChannelFieldSpec("WECHAT_BOT_SECRET", "机器人 Secret", ChannelFieldKind.SECRET, placeholder = "输入机器人密钥"),
                ChannelFieldSpec("WECHAT_BOT_WS_URL", "WebSocket 地址", placeholder = "wss://openws.work.weixin.qq.com", defaultValue = "wss://openws.work.weixin.qq.com"),
            )
        } else {
            listOf(
                ChannelFieldSpec("WECHAT_CORPID", "企业 ID (CorpID)", placeholder = "ww..."),
                ChannelFieldSpec("WECHAT_APP_ID", "应用 AgentId", placeholder = "1000002"),
                ChannelFieldSpec("WECHAT_APP_SECRET", "应用 Secret", ChannelFieldKind.SECRET, placeholder = "输入应用 Secret"),
                ChannelFieldSpec("WECHAT_PROXY", "代理地址（可选）", placeholder = "https://qyapi.weixin.qq.com"),
                ChannelFieldSpec("WECHAT_TOKEN", "回调 Token（可选）", ChannelFieldKind.SECRET, placeholder = "回调验证 Token"),
                ChannelFieldSpec("WECHAT_ENCODING_AESKEY", "EncodingAESKey（可选）", ChannelFieldKind.SECRET, placeholder = "43 位加密密钥"),
            )
        }
        "wechatclawbot" -> listOf(
            ChannelFieldSpec("WECHATCLAWBOT_BASE_URL", "服务基础地址", placeholder = "https://ilinkai.weixin.qq.com", defaultValue = "https://ilinkai.weixin.qq.com"),
            ChannelFieldSpec("WECHATCLAWBOT_POLL_TIMEOUT", "轮询超时（秒）", ChannelFieldKind.INTEGER, placeholder = "25", defaultValue = "25"),
        )
        "feishu" -> listOf(
            ChannelFieldSpec("FEISHU_APP_ID", "App ID", placeholder = "cli_..."),
            ChannelFieldSpec("FEISHU_APP_SECRET", "App Secret", ChannelFieldKind.SECRET, placeholder = "输入飞书 App Secret"),
        )
        "telegram" -> listOf(
            ChannelFieldSpec("TELEGRAM_TOKEN", "Bot Token", ChannelFieldKind.SECRET, placeholder = "123456:ABC..."),
            ChannelFieldSpec("API_URL", "自定义 API 地址（可选）", placeholder = "https://api.telegram.org"),
        )
        "slack" -> listOf(
            ChannelFieldSpec("SLACK_OAUTH_TOKEN", "Bot User OAuth Token", ChannelFieldKind.SECRET, placeholder = "xoxb-..."),
            ChannelFieldSpec("SLACK_APP_TOKEN", "App-Level Token（可选）", ChannelFieldKind.SECRET, placeholder = "xapp-..."),
        )
        "discord" -> listOf(
            ChannelFieldSpec("DISCORD_BOT_TOKEN", "Bot Token", ChannelFieldKind.SECRET, placeholder = "输入 Discord Bot Token"),
        )
        "synologychat" -> listOf(
            ChannelFieldSpec("SYNOLOGYCHAT_WEBHOOK", "Incoming Webhook 地址", placeholder = "https://nas/webapi/entry.cgi?..."),
            ChannelFieldSpec("SYNOLOGYCHAT_TOKEN", "Outgoing Token（可选）", ChannelFieldKind.SECRET, placeholder = "输入验证令牌"),
            ChannelFieldSpec("SYNOLOGYCHAT_DETAIL_LINK", "消息附带详情链接", ChannelFieldKind.BOOLEAN, defaultValue = "false"),
        )
        "dingtalk" -> listOf(
            ChannelFieldSpec("DINGTALK_WEBHOOK", "Webhook / AppKey", placeholder = "输入钉钉机器人 Webhook 或 AppKey"),
            ChannelFieldSpec("DINGTALK_SECRET", "加签密钥 / AppSecret", ChannelFieldKind.SECRET, placeholder = "输入密钥"),
        )
        "vocechat" -> listOf(
            ChannelFieldSpec("VOCECHAT_HOST", "VoceChat 服务地址", placeholder = "https://chat.example.com"),
            ChannelFieldSpec("VOCECHAT_API_KEY", "Bot API Key", ChannelFieldKind.SECRET, placeholder = "输入 Bot API Key"),
        )
        "qqbot" -> listOf(
            ChannelFieldSpec("QQ_APP_ID", "QQ 机器人 AppID", placeholder = "输入 QQ 开放平台 AppID"),
            ChannelFieldSpec("QQ_APP_SECRET", "QQ 机器人 AppSecret", ChannelFieldKind.SECRET, placeholder = "输入 AppSecret"),
        )
        "apppush" -> listOf(
            ChannelFieldSpec("PUSH_SERVER_URL", "推送中继地址（可选）", placeholder = "留空使用官方默认中继"),
            ChannelFieldSpec("PUSH_RELAY_KEY", "中继密钥（可选）", ChannelFieldKind.SECRET, placeholder = "自定义中继密钥"),
        )
        "webpush" -> emptyList()
        else -> emptyList()
    }

private fun targetKindLabel(kind: String): String = when (kind) {
    "bound" -> "已绑定账号"
    "account" -> "指定本地账号"
    "user" -> "指定平台用户"
    "conversation" -> "指定会话/群组"
    "webhook" -> "Webhook"
    "all" -> "平台全体"
    "review" -> "待复核目标"
    else -> kind
}

private fun audienceScopeLabel(scope: String): String = when (scope) {
    "admin" -> "管理员"
    "user" -> "操作用户"
    "all" -> "所有用户"
    "any" -> "跟随全局"
    else -> scope
}

private fun admissionModeLabel(mode: String): String = when (mode) {
    "manual" -> "人工审批"
    "manual_rules" -> "规则优先 + 审批"
    "rules" -> "仅按规则"
    "open" -> "开放接入"
    else -> mode
}

private fun autoDownloadModeLabel(mode: String): String = when (mode) {
    "off" -> "关闭"
    "specified" -> "按指定规则"
    "all" -> "全部自动择优"
    else -> mode
}

private fun ruleKindLabel(kind: String): String = when (kind) {
    "user" -> "指定用户"
    "group" -> "指定群组"
    "private" -> "所有私聊"
    else -> kind
}

private fun scopeLabel(scope: String): String =
    CHANNEL_INTERACTION_SCOPES.firstOrNull { it.first == scope }?.second ?: scope

private fun JsonElement?.asFormString(): String =
    runCatching { this?.jsonPrimitive?.takeUnless { it.content == "null" }?.content }.getOrNull().orEmpty()

private fun JsonElement?.asFormBool(): Boolean =
    runCatching { this?.jsonPrimitive?.booleanOrNull }.getOrNull()
        ?: this.asFormString().equals("true", ignoreCase = true)

private fun isDirectImageUrl(url: String?): Boolean {
    val raw = url?.trim().orEmpty()
    if (raw.isEmpty()) return false
    if (raw.startsWith("data:image/", ignoreCase = true)) return true
    return Regex("\\.(png|jpe?g|gif|webp|svg)(\\?|$)", RegexOption.IGNORE_CASE).containsMatchIn(raw)
}

/**
 * 新版通知渠道设置主页面（完整对齐 V3 `/api/v1/notification/channels` 架构与 Web `ChannelFeatureSettings.vue`）：
 * - 按 `orders["notification"]` 顺序展示共享渠道连接卡片及通知路由/机器人交互摘要；
 * - 支持新增共享连接、统一 3 页签编辑弹窗（连接配置 / 通知管理 / 交互管理）、卡片上下排序、带引用计数确认的安全删除；
 * - 集成全局通知设置（`NotificationSwitchs` 9 类消息 + `NotificationSendTime`）。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun NotificationsSettingsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val templateOwner by repository.globalSearchSession.collectAsState()
    val canEditTemplates = repository.canConfigureSystem(templateOwner)
    androidx.compose.runtime.key(templateOwner) {
        if (canEditTemplates) ChannelSettingsContent(repository, templateOwner, onBack)
        else LaunchedEffect(Unit) { onBack() }
    }
}

/** 弹窗和所有关联草稿只归属当前管理员会话。 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun ChannelSettingsContent(repository: MoviePilotRepository, templateOwner: Any, onBack: () -> Unit) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()

    var settings by remember { mutableStateOf<ChannelSettingsDto?>(null) }
    var isLoading by remember { mutableStateOf(true) }
    var loadError by remember { mutableStateOf<String?>(null) }

    var showAddSheet by remember { mutableStateOf(false) }
    var showTemplates by remember(templateOwner) { mutableStateOf(false) }
    var showGlobalSettings by remember { mutableStateOf(false) }
    var editorTarget by remember { mutableStateOf<Pair<ChannelConnectionInfoDto, Int>?>(null) }
    var deletingTarget by remember { mutableStateOf<Pair<ChannelConnectionInfoDto, ChannelConnectionReferencesDto?>?>(null) }
    var loadingDeleteRefs by remember { mutableStateOf(false) }

    /** 读取通知渠道，必要时打开指定连接的配置页。 */
    suspend fun reload(openConnectionId: String? = null, openTab: Int = 0) {
        loadError = null
        repository.fetchChannelSettings()
            .onSuccess { loaded ->
                settings = loaded
                editorTarget?.first?.let { previous ->
                    if (loaded.connections.none { it.id == previous.id && it.identityNamespace == previous.identityNamespace }) {
                        editorTarget = null
                        snackbar?.showSnackbar("连接已变化，请重新打开")
                    }
                }
                if (!openConnectionId.isNullOrBlank()) {
                    loaded.connections.firstOrNull { it.id == openConnectionId }?.let { conn ->
                        editorTarget = conn to openTab
                    }
                }
            }
            .onFailure { err ->
                loadError = err.message ?: "读取通知渠道设置失败"
            }
        isLoading = false
    }

    LaunchedEffect(Unit) { reload() }

    val orderedConnections = remember(settings) {
        settings?.orderedConnections("notification").orEmpty()
    }

    /** 删除前展示当前连接的使用情况。 */
    fun requestDeleteConnection(conn: ChannelConnectionInfoDto) {
        loadingDeleteRefs = true
        scope.launch {
            val refs = repository.fetchChannelConnectionReferences(conn.id).getOrNull()
            loadingDeleteRefs = false
            deletingTarget = conn to refs
        }
    }

    /** 按当前通知顺序调整共享连接位置。 */
    fun moveConnection(index: Int, delta: Int) {
        val currentSettings = settings ?: return
        val currentIds = orderedConnections.map { it.id }
        val targetIndex = index + delta
        if (targetIndex !in currentIds.indices) return
        val nextIds = currentIds.toMutableList()
        val moved = nextIds.removeAt(index)
        nextIds.add(targetIndex, moved)
        val expectedOrder = currentSettings.orders["notification"]?.takeIf { it.isNotEmpty() } ?: currentIds
        scope.launch {
            repository.reorderChannelCards("notification", nextIds, expectedOrder)
                .onSuccess {
                    reload()
                    snackbar?.showSnackbar("已更新渠道顺序")
                }
                .onFailure { err ->
                    if (err is ChannelApiConflictException) {
                        reload()
                        snackbar?.showSnackbar("渠道顺序已被其他操作修改，已自动刷新")
                    } else {
                        snackbar?.showSnackbar(err.message ?: "保存顺序失败")
                    }
                }
        }
    }

    ExpressiveTintedScaffold(
        title = "通知渠道",
        subtitle = if (isLoading && settings == null) "共享连接、投递规则与机器人交互"
        else "已配置 ${orderedConnections.size} 个共享渠道连接",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Tune,
                contentDescription = "全局通知设置",
                onClick = { showGlobalSettings = true },
            )
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Add,
                contentDescription = "新增通知渠道",
                onClick = { showAddSheet = true },
            )
        },
    ) {
        if (isLoading && settings == null) {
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
                item(key = "quick_actions") {
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        NativeAdaptivePill(
                            title = "全局通知设置",
                            selected = false,
                            icon = Icons.Rounded.NotificationsActive,
                            onClick = { showGlobalSettings = true },
                        )
                        NativeAdaptivePill(
                            title = "通知模板",
                            selected = false,
                            icon = Icons.Rounded.Edit,
                            onClick = { showTemplates = true },
                        )
                        NativeAdaptivePill(
                            title = "新增渠道连接",
                            selected = true,
                            icon = Icons.Rounded.Add,
                            onClick = { showAddSheet = true },
                        )
                    }
                }

                if (loadError != null && settings == null) {
                    item(key = "load_error") {
                        CinematicPanel(padding = 18.dp) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Text("加载通知渠道设置失败", color = colors.danger, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                Text(loadError.orEmpty(), color = colors.textSecondary, fontSize = 13.sp)
                                Button(
                                    onClick = {
                                        isLoading = true
                                        scope.launch { reload() }
                                    },
                                    shape = CircleShape,
                                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                                ) { Text("重试") }
                            }
                        }
                    }
                } else if (orderedConnections.isEmpty()) {
                    item(key = "empty") {
                        CinematicPanel(padding = 20.dp) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("暂未配置通知渠道连接", color = colors.textPrimary, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
                                Text(
                                    "点击右上角「+」即可新增企业微信、微信、Telegram、飞书、Slack、Discord、钉钉、QQ 机器人、App 推送等渠道。",
                                    color = colors.textSecondary,
                                    fontSize = 13.sp,
                                )
                            }
                        }
                    }
                } else {
                    itemsIndexed(orderedConnections, key = { _, item -> item.id }) { idx, conn ->
                        val currentSettings = settings!!
                        val route = currentSettings.notificationFor(conn.id)
                        val interaction = currentSettings.interactionFor(conn.id)
                        var menuOpen by remember(conn.id, idx) { mutableStateOf(false) }

                        CinematicPanel(
                            padding = 16.dp,
                            modifier = Modifier.clickable { editorTarget = conn to 0 },
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    NativeEntityLogo(
                                        kind = "notification",
                                        value = conn.provider.ifBlank { conn.name },
                                        size = 42.dp,
                                        cornerRadius = 12.dp,
                                    )
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Text(
                                            text = conn.name,
                                            color = colors.textPrimary,
                                            fontSize = 16.sp,
                                            fontWeight = FontWeight.Bold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = channelProviderLabel(conn.provider, currentSettings.providers),
                                            color = colors.textSecondary,
                                            fontSize = 12.sp,
                                        )
                                    }
                                    if (conn.requiresVerification) {
                                        NativeAdaptiveBadge("待核验", tint = colors.danger)
                                    }
                                    NativeAdaptiveBadge(
                                        text = if (conn.enabled) "已启用" else "已停用",
                                        tint = if (conn.enabled) colors.success else colors.warning,
                                    )
                                    Box {
                                        IconButton(
                                            onClick = { menuOpen = true },
                                            modifier = Modifier.size(34.dp),
                                        ) {
                                            Icon(Icons.Rounded.MoreVert, contentDescription = "渠道菜单", tint = colors.textSecondary, modifier = Modifier.size(20.dp))
                                        }
                                        DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                                            DropdownMenuItem(
                                                text = { Text("连接配置") },
                                                onClick = {
                                                    menuOpen = false
                                                    editorTarget = conn to 0
                                                },
                                            )
                                            DropdownMenuItem(
                                                text = { Text("通知管理") },
                                                onClick = {
                                                    menuOpen = false
                                                    editorTarget = conn to 1
                                                },
                                            )
                                            if (interaction != null) {
                                                DropdownMenuItem(
                                                    text = { Text("交互管理") },
                                                    onClick = {
                                                        menuOpen = false
                                                        editorTarget = conn to 2
                                                    },
                                                )
                                            }
                                            if (idx > 0) {
                                                DropdownMenuItem(
                                                    text = { Text("上移") },
                                                    onClick = {
                                                        menuOpen = false
                                                        moveConnection(idx, -1)
                                                    },
                                                )
                                            }
                                            if (idx < orderedConnections.lastIndex) {
                                                DropdownMenuItem(
                                                    text = { Text("下移") },
                                                    onClick = {
                                                        menuOpen = false
                                                        moveConnection(idx, 1)
                                                    },
                                                )
                                            }
                                            if (currentSettings.canDeleteConnections) {
                                                DropdownMenuItem(
                                                    text = { Text("删除连接", color = colors.danger) },
                                                    onClick = {
                                                        menuOpen = false
                                                        requestDeleteConnection(conn)
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }

                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    if (route != null) {
                                        val rulesList = route.rules
                                        val routeSummary = if (route.enabled) {
                                            val countText = if (rulesList != null) "${rulesList.size} 条规则"
                                            else "${route.messageTypes.size} 类消息"
                                            "通知已开启 · $countText"
                                        } else {
                                            "通知已关闭"
                                        }
                                        NativeAdaptiveBadge(
                                            text = routeSummary,
                                            tint = if (route.enabled) colors.brand else colors.textMuted,
                                        )
                                    }
                                    if (interaction != null) {
                                        val interSummary = if (interaction.enabled) {
                                            "交互已开启 · ${admissionModeLabel(interaction.admission)}"
                                        } else {
                                            "交互已关闭"
                                        }
                                        NativeAdaptiveBadge(
                                            text = interSummary,
                                            tint = if (interaction.enabled) colors.success else colors.textMuted,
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

    if (showTemplates) {
        NoticeTemplatesSheet(repository, templateOwner) { showTemplates = false }
    }
    if (showGlobalSettings) {
        GlobalNotificationSettingsSheet(
            repository = repository,
            owner = templateOwner,
            resourceSearchEnabled = resourceSearchEnabled,
            onDismiss = { showGlobalSettings = false },
            onSaved = { msg -> scope.launch { snackbar?.showSnackbar(msg) } },
        )
    }

    if (showAddSheet) {
        AddChannelConnectionSheet(
            repository = repository,
            providersMap = settings?.providers.orEmpty(),
            onDismiss = { showAddSheet = false },
            onCreated = { created ->
                showAddSheet = false
                scope.launch {
                    val autoOpen = created.provider.equals("wechatclawbot", ignoreCase = true)
                    reload(openConnectionId = if (autoOpen) created.id else null, openTab = 0)
                    snackbar?.showSnackbar("已创建渠道连接「${created.name}」")
                }
            },
        )
    }

    editorTarget?.let { (conn, initialTab) ->
        val currentSettings = settings ?: return@let
        ChannelEditorSheet(
            repository = repository,
            owner = templateOwner,
            settings = currentSettings,
            connection = conn,
            initialTab = initialTab,
            resourceSearchEnabled = resourceSearchEnabled,
            onDismiss = { editorTarget = null },
            onRequestDelete = { requestDeleteConnection(conn) },
            onMutated = { msg ->
                scope.launch {
                    reload()
                    snackbar?.showSnackbar(msg)
                }
            },
            onConflict = { scope.launch { reload() } },
        )
    }

    if (loadingDeleteRefs) {
        AlertDialog(
            onDismissRequest = {},
            title = { Text("正在检查连接引用…") },
            text = {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                    Text("正在读取该连接关联的授权成员与任务数…")
                }
            },
            confirmButton = {},
        )
    }

    deletingTarget?.let { (conn, refs) ->
        val currentSettings = settings
        val routeRev = currentSettings?.notificationFor(conn.id)?.revision
        val interRev = currentSettings?.interactionFor(conn.id)?.revision
        AlertDialog(
            onDismissRequest = { deletingTarget = null },
            title = { Text("删除渠道连接") },
            text = {
                val impact = if (refs != null) {
                    "当前连接关联了 ${refs.memberCount} 条授权成员记录和 ${refs.taskCount} 条历史任务。删除后将立即停止收发，历史记录保留。"
                } else {
                    "删除连接「${conn.name}」后将立即停止该渠道的推送与机器人交互，历史记录会保留。"
                }
                Text(impact)
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        deletingTarget = null
                        editorTarget = null
                        scope.launch {
                            repository.deleteChannelConnection(conn.id, conn.revision, routeRev, interRev)
                                .onSuccess {
                                    reload()
                                    snackbar?.showSnackbar("已删除渠道连接「${conn.name}」")
                                }
                                .onFailure { err ->
                                    if (err is ChannelApiConflictException) {
                                        reload()
                                        snackbar?.showSnackbar("连接版本已变化，已刷新，请重新确认删除")
                                    } else {
                                        snackbar?.showSnackbar(err.message ?: "删除失败")
                                    }
                                }
                        }
                    },
                ) { Text("确认删除", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { deletingTarget = null }) { Text("取消") } },
        )
    }
}

/**
 * 全局通知设置半屏弹窗（对应 Web `GlobalNotificationSettingsDialog.vue` / `AccountSettingNotification.vue`）：
 * 维护 `NotificationSwitchs`（9 类消息类型 + 通知范围 + 无用户回退策略）与 `NotificationSendTime`（发送起止时段）。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun GlobalNotificationSettingsSheet(
    repository: MoviePilotRepository,
    owner: Any,
    resourceSearchEnabled: Boolean,
    onDismiss: () -> Unit,
    onSaved: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    var baseline by remember { mutableStateOf<NoticeSettings?>(null) }
    var switches by remember { mutableStateOf(MoviePilotRepository.DEFAULT_NOTIFICATION_SWITCHES) }
    var sendTime by remember { mutableStateOf(listOf(NotificationTimeConfigDto())) }
    var isLoading by remember { mutableStateOf(true) }
    var attempt by remember { mutableIntStateOf(0) }
    var savingSwitches by remember { mutableStateOf(false) }
    var savingTime by remember { mutableStateOf(false) }
    var errorMsg by remember { mutableStateOf<String?>(null) }
    var discard by remember { mutableStateOf(false) }
    val busy = savingTime || savingSwitches
    val changed = baseline?.let { switches != it.switches || sendTime != it.time } == true
    val sheet = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true, confirmValueChange = { next ->
        if (next != androidx.compose.material3.SheetValue.Hidden) true
        else if (savingTime || savingSwitches) false
        else if (baseline?.let { switches != it.switches || sendTime != it.time } == true) { discard = true; false }
        else true
    })
    LaunchedEffect(attempt) {
        isLoading = true
        runCatching { NoticeSettings.load(repository, owner) }.onSuccess {
            switches = it.switches
            sendTime = it.time
            baseline = it
        }
        isLoading = false
    }
    if (discard) PolicyConfirm("放弃当前修改？", { discard = false }, onDismiss)
    val current = baseline
    val timeValid = sendTime.all { it.validNoticeTime() }

    NativeGlassSheet(onDismissRequest = onDismiss, sheetState = sheet) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("全局通知设置", Modifier.weight(1f), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                TextButton(enabled = !busy, onClick = { if (changed) discard = true else onDismiss() }) { Text("关闭") }
            }
            if (isLoading) {
                Box(modifier = Modifier.fillMaxWidth().padding(vertical = 28.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = colors.accent)
                }
            } else if (current == null) {
                Text("读取全局通知设置失败", color = colors.danger)
                TextButton(onClick = { attempt++ }) { Text("重试") }
            } else {
                Text("全局消息通知范围（共 ${switches.count { resourceSearchEnabled || it.type != "站点" }} 类）", color = colors.textSecondary, fontSize = 13.sp)
                switches.forEachIndexed { idx, item ->
                    if (!resourceSearchEnabled && item.type == "站点") return@forEachIndexed
                    val selected = if (item.action == "admin,user") "user,admin" else item.action
                    val hasUserScope = selected.split(",").any { it.trim() == "user" }
                    CinematicPanel(padding = 12.dp, showsShadow = false) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(item.type, color = colors.textPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.Bold)
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                listOf("user" to "仅操作用户", "admin" to "仅管理员", "user,admin" to "操作用户与管理员", "all" to "所有用户").forEach { (key, label) ->
                                    NativeAdaptivePill(title = label, selected = key == selected, onClick = {
                                        if (!busy) switches = switches.toMutableList().also { it[idx] = item.copy(action = key) }
                                    })
                                }
                            }
                            if (selected !in listOf("all", "user", "admin", "user,admin")) {
                                Text("原有范围 " + item.action, color = colors.textSecondary, fontSize = 12.sp)
                            }
                            if (hasUserScope) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Text("无操作用户时：", color = colors.textSecondary, fontSize = 12.sp)
                                    NativeAdaptivePill(
                                        title = "回退管理员",
                                        selected = item.missingUser != "skip",
                                        onClick = {
                                            if (!busy) switches = switches.toMutableList().also { list ->
                                                list[idx] = item.copy(missingUser = "admin")
                                            }
                                        },
                                    )
                                    NativeAdaptivePill(
                                        title = "跳过发送",
                                        selected = item.missingUser == "skip",
                                        onClick = {
                                            if (!busy) switches = switches.toMutableList().also { list ->
                                                list[idx] = item.copy(missingUser = "skip")
                                            }
                                        },
                                    )
                                }
                            }
                        }
                    }
                }

                Button(
                    enabled = !busy && switches != current.switches,
                    onClick = {
                        savingSwitches = true
                        errorMsg = null
                        scope.launch {
                            runCatching { current.saveSwitches(switches) }.onSuccess {
                                baseline = it
                                onSaved("已保存全局消息开关")
                            }.onFailure { errorMsg = "消息范围保存未确认，草稿已保留，请核对远端设置" }
                            savingSwitches = false
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(46.dp),
                ) { Text(if (savingSwitches) "保存中…" else "保存消息开关", fontWeight = FontWeight.Bold) }

                HorizontalDivider(color = colors.divider)

                sendTime.forEachIndexed { index, window ->
                    NativeFormSection(title = "发送时段 " + (index + 1) + "（系统时区）") {
                        NativeFormInputRow(
                            label = "开始时间", value = window.start,
                            onValueChange = { value ->
                                if (!busy) sendTime = sendTime.mapIndexed { i, item -> if (i == index) item.copy(start = value) else item }
                            }, placeholder = "00:00", monospace = true,
                        )
                        NativeFormDivider()
                        NativeFormInputRow(
                            label = "结束时间", value = window.end,
                            onValueChange = { value ->
                                if (!busy) sendTime = sendTime.mapIndexed { i, item -> if (i == index) item.copy(end = value) else item }
                            }, placeholder = "23:59", monospace = true,
                        )
                        if (sendTime.size > 1) {
                            TextButton(enabled = !busy, onClick = { sendTime = sendTime.filterIndexed { i, _ -> i != index } }) {
                                Text("移除时段", color = colors.danger)
                            }
                        }
                    }
                }
                TextButton(enabled = !busy, onClick = { sendTime = sendTime + NotificationTimeConfigDto("08:00", "18:00") }) {
                    Text("添加时段")
                }
                if (!timeValid) {
                    Text("时间格式须为 24 小时制 HH:MM（例如 08:00）", color = colors.danger, fontSize = 12.sp)
                }
                errorMsg?.let { Text(it, color = colors.danger, fontSize = 12.5.sp) }

                Button(
                    enabled = !busy && timeValid && sendTime != current.time,
                    onClick = {
                        savingTime = true
                        errorMsg = null
                        scope.launch {
                            runCatching { current.saveTime(sendTime) }.onSuccess {
                                baseline = it
                                sendTime = it.time
                                onSaved("已保存全局发送时段")
                            }.onFailure { errorMsg = "时段保存未确认，草稿已保留，请核对远端设置" }
                            savingTime = false
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(46.dp),
                ) { Text(if (savingTime) "保存中…" else "保存发送时段", fontWeight = FontWeight.Bold) }
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

/**
 * 新增共享渠道连接半屏弹窗（提交 `POST /api/v1/notification/channels/connections`）。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun AddChannelConnectionSheet(
    repository: MoviePilotRepository,
    providersMap: Map<String, String>,
    onDismiss: () -> Unit,
    onCreated: (ChannelConnectionInfoDto) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()

    val providerChoices = remember(providersMap) {
        val merged = linkedMapOf<String, String>()
        providersMap.forEach { (k, v) -> merged[k] = v.ifBlank { channelProviderLabel(k) } }
        BUILTIN_CHANNEL_PROVIDERS.forEach { (k, v) -> if (k !in merged) merged[k] = v }
        merged.entries.map { it.key to it.value }
    }

    var selectedProvider by remember { mutableStateOf(providerChoices.firstOrNull()?.first ?: "telegram") }
    var name by remember { mutableStateOf("") }
    var wechatMode by remember { mutableStateOf("app") }
    val draftValues = remember { mutableStateMapOf<String, String>() }
    var saving by remember { mutableStateOf(false) }
    var errorMsg by remember { mutableStateOf<String?>(null) }

    val fields = remember(selectedProvider, wechatMode) {
        providerConnectionFields(selectedProvider, wechatMode)
    }

    LaunchedEffect(selectedProvider, wechatMode) {
        fields.forEach { spec ->
            if (spec.defaultValue.isNotEmpty() && draftValues[spec.key].isNullOrEmpty()) {
                draftValues[spec.key] = spec.defaultValue
            }
        }
    }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text("新增通知渠道连接", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            Text("选择平台类型", color = colors.textSecondary, fontSize = 12.5.sp)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                providerChoices.forEach { (id, label) ->
                    NativeAdaptivePill(
                        title = label,
                        selected = selectedProvider == id,
                        leadingContent = {
                            NativeEntityLogo(kind = "notification", value = id, size = 18.dp, cornerRadius = 5.dp)
                        },
                        onClick = {
                            if (selectedProvider != id) {
                                selectedProvider = id
                                draftValues.clear()
                                errorMsg = null
                            }
                        },
                    )
                }
            }

            if (selectedProvider == "wechat") {
                Text("企业微信接入模式", color = colors.textSecondary, fontSize = 12.5.sp)
                NativeSegmentedControl(
                    options = listOf("自建应用", "智能机器人"),
                    selectedIndex = if (wechatMode == "bot") 1 else 0,
                    onSelect = { idx -> wechatMode = if (idx == 1) "bot" else "app" },
                )
            }

            NativeFormSection(title = "连接参数") {
                NativeFormInputRow(
                    label = "连接名称",
                    value = name,
                    onValueChange = { name = it },
                    placeholder = "例如：我的 ${channelProviderLabel(selectedProvider, providersMap)}",
                )
                fields.forEach { spec ->
                    NativeFormDivider()
                    when (spec.kind) {
                        ChannelFieldKind.BOOLEAN -> {
                            NativeFormToggleRow(
                                label = spec.label,
                                checked = draftValues[spec.key].equals("true", ignoreCase = true),
                                onCheckedChange = { draftValues[spec.key] = it.toString() },
                            )
                        }
                        ChannelFieldKind.INTEGER -> {
                            NativeFormInputRow(
                                label = spec.label,
                                value = draftValues[spec.key].orEmpty(),
                                onValueChange = { draftValues[spec.key] = it.filter(Char::isDigit) },
                                placeholder = spec.placeholder,
                                monospace = true,
                            )
                        }
                        else -> {
                            NativeFormInputRow(
                                label = spec.label,
                                value = draftValues[spec.key].orEmpty(),
                                onValueChange = { draftValues[spec.key] = it },
                                placeholder = spec.placeholder,
                                isPassword = spec.kind == ChannelFieldKind.SECRET,
                                monospace = spec.kind == ChannelFieldKind.SECRET || spec.key.contains("URL") || spec.key.contains("HOST"),
                            )
                        }
                    }
                }
            }

            if (selectedProvider == "webpush") {
                CinematicPanel(padding = 12.dp, showsShadow = false) {
                    Text("WebPush 无需额外连接参数，创建后即可在「通知管理」中配置事件投递规则。", color = colors.textSecondary, fontSize = 12.5.sp)
                }
            } else if (selectedProvider == "wechatclawbot") {
                CinematicPanel(padding = 12.dp, showsShadow = false) {
                    Text("创建后将自动打开连接配置以扫描微信二维码完成登录。", color = colors.textSecondary, fontSize = 12.5.sp)
                }
            }

            errorMsg?.let { Text(it, color = colors.danger, fontSize = 12.5.sp) }

            Button(
                enabled = !saving && name.trim().isNotEmpty(),
                onClick = {
                    saving = true
                    errorMsg = null
                    scope.launch {
                        val cfg = linkedMapOf<String, JsonElement>()
                        if (selectedProvider == "wechat") {
                            cfg["WECHAT_MODE"] = JsonPrimitive(wechatMode)
                        }
                        fields.forEach { spec ->
                            val raw = draftValues[spec.key].orEmpty().trim()
                            when (spec.kind) {
                                ChannelFieldKind.BOOLEAN -> cfg[spec.key] = JsonPrimitive(raw.equals("true", ignoreCase = true))
                                ChannelFieldKind.INTEGER -> raw.toIntOrNull()?.let { cfg[spec.key] = JsonPrimitive(it) }
                                else -> if (raw.isNotEmpty()) cfg[spec.key] = JsonPrimitive(raw)
                            }
                        }
                        repository.createChannelConnection(name.trim(), selectedProvider, cfg)
                            .onSuccess { created ->
                                saving = false
                                onCreated(created)
                            }
                            .onFailure { err ->
                                saving = false
                                errorMsg = err.message ?: "创建连接失败"
                            }
                    }
                },
                colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                shape = CircleShape,
                modifier = Modifier.fillMaxWidth().height(48.dp),
            ) { Text(if (saving) "创建中…" else "创建连接", fontWeight = FontWeight.Bold) }
            Spacer(Modifier.height(16.dp))
        }
    }
}

/**
 * 统一渠道编辑弹窗（顶部页签切换「连接配置 / 通知管理 / 交互管理」），各页签草稿与版本独立保存，互不覆盖。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun ChannelEditorSheet(
    owner: Any,
    repository: MoviePilotRepository,
    settings: ChannelSettingsDto,
    connection: ChannelConnectionInfoDto,
    initialTab: Int,
    resourceSearchEnabled: Boolean,
    onDismiss: () -> Unit,
    onRequestDelete: () -> Unit,
    onMutated: (String) -> Unit,
    onConflict: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()

    val latestConn = settings.connections.firstOrNull { it.id == connection.id } ?: connection
    val latestRoute = settings.notificationFor(connection.id)
    val latestInteraction = settings.interactionFor(connection.id)
    val capabilities = settings.capabilities[connection.id] ?: ChannelPlatformCapabilitiesDto()
    val hasInteraction = latestInteraction != null

    val tabs = remember(hasInteraction) {
        if (hasInteraction) listOf("连接配置", "通知管理", "交互管理") else listOf("连接配置", "通知管理")
    }
    var selectedTab by remember(connection.id, initialTab) {
        mutableIntStateOf(initialTab.coerceIn(0, tabs.lastIndex))
    }

    // ---- Tab 0: 连接配置独立草稿 ----
    var connForm by remember(connection.id) { mutableStateOf<ChannelConnectionFormDto?>(null) }
    var loadingForm by remember(connection.id) { mutableStateOf(true) }
    var connName by remember(connection.id) { mutableStateOf(latestConn.name) }
    var connEnabled by remember(connection.id) { mutableStateOf(latestConn.enabled) }
    var connRevision by remember(connection.id) { mutableIntStateOf(latestConn.revision) }
    var connWechatMode by remember(connection.id) { mutableStateOf(if (latestConn.mode == "bot") "bot" else "app") }
    val connFieldDraft = remember(connection.id) { mutableStateMapOf<String, String>() }
    var inboundToken by remember(connection.id) { mutableStateOf("") }
    var rotateSecret by remember(connection.id) { mutableStateOf("") }
    var savingConn by remember(connection.id) { mutableStateOf(false) }
    var rotatingCred by remember(connection.id) { mutableStateOf(false) }
    var rotatingAppPush by remember(connection.id) { mutableStateOf(false) }
    var connError by remember(connection.id) { mutableStateOf<String?>(null) }

    LaunchedEffect(connection.id) {
        loadingForm = true
        repository.fetchChannelConnectionForm(connection.id, owner)
            .onSuccess { form ->
                if (form.revision != latestConn.revision) {
                    connError = "连接已变化，请重新打开核对"
                    onConflict()
                    return@onSuccess
                }
                connForm = form
                connRevision = form.revision
                form.values["WECHAT_MODE"]?.asFormString()?.takeIf { it.isNotBlank() }?.let { connWechatMode = it }
                form.values.forEach { (k, v) -> connFieldDraft[k] = v.asFormString() }
            }
            .onFailure { err -> connError = err.message ?: "读取连接表单失败" }
        loadingForm = false
    }

    // ---- Tab 1: 通知管理独立草稿 ----
    var routeEnabled by remember(connection.id) { mutableStateOf(latestRoute?.enabled ?: true) }
    var routeRevision by remember(connection.id) { mutableIntStateOf(latestRoute?.revision ?: 0) }
    var routeUsesRules by remember(connection.id) { mutableStateOf(latestRoute?.rules != null) }
    var routeRules by remember(connection.id) { mutableStateOf(latestRoute?.rules.orEmpty()) }
    var routeMessageTypes by remember(connection.id) { mutableStateOf(latestRoute?.messageTypes.orEmpty().toSet()) }
    var editingNotifRule by remember { mutableStateOf<Pair<Int?, NotificationRuleDto>?>(null) }
    var savingRoute by remember(connection.id) { mutableStateOf(false) }
    var routeError by remember(connection.id) { mutableStateOf<String?>(null) }
    var ruleAccounts by remember(connection.id) { mutableStateOf<List<NotificationRuleAccountDto>>(emptyList()) }

    LaunchedEffect(connection.id, capabilities.accountTargets) {
        if (capabilities.accountTargets || (settings.notificationTargetKinds[connection.id]?.contains("account") == true)) {
            repository.fetchNotificationRuleAccounts().onSuccess { ruleAccounts = it }
        }
    }

    // ---- Tab 2: 交互管理独立草稿 ----
    var interEnabled by remember(connection.id) { mutableStateOf(latestInteraction?.enabled ?: false) }
    var interRevision by remember(connection.id) { mutableIntStateOf(latestInteraction?.revision ?: 0) }
    var admission by remember(connection.id) { mutableStateOf(latestInteraction?.admission ?: "manual") }
    var admissionRules by remember(connection.id) { mutableStateOf(latestInteraction?.admissionRules.orEmpty()) }
    var autoDownload by remember(connection.id) { mutableStateOf(latestInteraction?.autoDownload ?: "off") }
    var autoDownloadRules by remember(connection.id) { mutableStateOf(latestInteraction?.autoDownloadRules.orEmpty()) }
    var discordGuildId by remember(connection.id) {
        mutableStateOf(latestInteraction?.platformOptions?.get("command_guild_id").asFormString())
    }
    var pendingDiscardAdmission by remember { mutableStateOf<String?>(null) }
    var pendingDiscardDownload by remember { mutableStateOf<String?>(null) }
    var editingAdmissionRule by remember { mutableStateOf<Pair<Int?, AdmissionRuleDto>?>(null) }
    var editingDownloadRule by remember { mutableStateOf<Pair<Int?, InteractionMatchDto>?>(null) }
    var savingInter by remember(connection.id) { mutableStateOf(false) }
    var interError by remember(connection.id) { mutableStateOf<String?>(null) }
    val writing = savingConn || rotatingCred || rotatingAppPush || savingRoute || savingInter

    NativeGlassSheet(onDismissRequest = { if (!writing) onDismiss() }) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                NativeEntityLogo(kind = "notification", value = latestConn.provider, size = 38.dp, cornerRadius = 10.dp)
                Column(modifier = Modifier.weight(1f)) {
                    Text(latestConn.name, color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(channelProviderLabel(latestConn.provider, settings.providers), color = colors.textSecondary, fontSize = 12.sp)
                }
                if (latestConn.requiresVerification) {
                    NativeAdaptiveBadge("待核验", tint = colors.danger)
                }
            }

            NativeSegmentedControl(
                options = tabs,
                selectedIndex = selectedTab,
                onSelect = { selectedTab = it },
            )

            when (selectedTab) {
                0 -> {
                    // ==================== 连接配置 ====================
                    if (latestConn.requiresVerification) {
                        CinematicPanel(padding = 12.dp, showsShadow = false) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Icon(Icons.Rounded.Warning, contentDescription = null, tint = colors.danger, modifier = Modifier.size(18.dp))
                                Text(
                                    "当前连接凭据身份待核验，收发已暂停。请在下方输入最新凭据完成核验轮换。",
                                    color = colors.danger,
                                    fontSize = 12.5.sp,
                                )
                            }
                        }
                    }

                    NativeFormSection(title = "基础状态") {
                        NativeFormInputRow(
                            label = "连接名称",
                            value = connName,
                            onValueChange = { connName = it },
                            placeholder = "输入连接名称",
                        )
                        NativeFormDivider()
                        NativeFormToggleRow(
                            label = "启用此共享连接",
                            subtitle = "关闭后将同时暂停该连接的通知投递和机器人交互",
                            checked = connEnabled,
                            onCheckedChange = { connEnabled = it },
                        )
                    }

                    if (loadingForm) {
                        Box(modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = colors.accent, modifier = Modifier.size(24.dp), strokeWidth = 2.dp)
                        }
                    } else {
                        val editableSet = remember(connForm) { connForm?.editableFields?.toSet().orEmpty() }
                        val fields = remember(latestConn.provider, connWechatMode) {
                            providerConnectionFields(latestConn.provider, connWechatMode)
                        }
                        if (fields.isNotEmpty()) {
                            NativeFormSection(title = "平台连接配置") {
                                fields.forEachIndexed { fIdx, spec ->
                                    if (fIdx > 0) NativeFormDivider()
                                    val editable = settings.canEditProviderConfig && spec.key in editableSet
                                    when (spec.kind) {
                                        ChannelFieldKind.BOOLEAN -> {
                                            NativeFormToggleRow(
                                                label = spec.label,
                                                subtitle = if (editable) null else "已锁定（不可变更身份字段）",
                                                checked = connFieldDraft[spec.key].equals("true", ignoreCase = true),
                                                onCheckedChange = { connFieldDraft[spec.key] = it.toString() },
                                                enabled = editable,
                                            )
                                        }
                                        ChannelFieldKind.INTEGER -> {
                                            NativeFormInputRow(
                                                label = spec.label,
                                                subtitle = if (editable) null else "身份字段已锁定",
                                                value = connFieldDraft[spec.key].orEmpty(),
                                                onValueChange = { connFieldDraft[spec.key] = it.filter(Char::isDigit) },
                                                placeholder = spec.placeholder,
                                                enabled = editable,
                                                monospace = true,
                                            )
                                        }
                                        else -> {
                                            NativeFormInputRow(
                                                label = spec.label,
                                                subtitle = if (editable) null else "身份字段已锁定",
                                                value = connFieldDraft[spec.key].orEmpty(),
                                                onValueChange = { connFieldDraft[spec.key] = it },
                                                placeholder = if (spec.kind == ChannelFieldKind.SECRET && editable) "留空保留现有密钥" else spec.placeholder,
                                                enabled = editable,
                                                isPassword = spec.kind == ChannelFieldKind.SECRET,
                                                monospace = spec.kind == ChannelFieldKind.SECRET || spec.key.contains("URL") || spec.key.contains("HOST"),
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        if (capabilities.inboundToken) {
                            NativeFormSection(title = "回调入站令牌") {
                                NativeFormInputRow(
                                    label = "入站令牌",
                                    subtitle = if (latestConn.inboundTokenConfigured) "已配置，留空保持不变（32~256 字符）" else "可选，设置 32~256 字符专用回调令牌",
                                    value = inboundToken,
                                    onValueChange = { inboundToken = it },
                                    placeholder = "留空不修改",
                                    isPassword = true,
                                    monospace = true,
                                )
                            }
                        }
                    }

                    // 凭据同身份核验与轮换
                    if (latestConn.canRotateCredential) {
                        NativeFormSection(title = "凭据核验与轮换") {
                            NativeFormInputRow(
                                label = "新平台凭据",
                                value = rotateSecret,
                                onValueChange = { rotateSecret = it },
                                placeholder = "输入新 Token / Secret 以核验轮换",
                                isPassword = true,
                                monospace = true,
                            )
                        }
                        OutlinedButton(
                            enabled = !writing && connForm != null && rotateSecret.trim().isNotEmpty(),
                            onClick = {
                                rotatingCred = true
                                connError = null
                                scope.launch {
                                    repository.rotateChannelCredential(latestConn.id, rotateSecret.trim(), connRevision, owner, latestConn.identityNamespace)
                                        .onSuccess { updated ->
                                            rotatingCred = false
                                            connRevision = updated.revision
                                            rotateSecret = ""
                                            onMutated("已核验并轮换连接凭据")
                                        }
                                        .onFailure { err ->
                                            rotatingCred = false
                                            if (err is ChannelApiConflictException) {
                                                connError = "配置已变化，草稿已保留，请返回后重新打开核对"
                                                onConflict()
                                            } else {
                                                connError = err.message ?: "轮换凭据失败"
                                                onMutated(connError!!)
                                            }
                                        }
                                }
                            },
                            shape = CircleShape,
                            modifier = Modifier.fillMaxWidth().height(46.dp),
                        ) { Text(if (rotatingCred) "核验轮换中…" else "核验并轮换凭据") }
                    }

                    // AppPush 实例凭据轮换
                    if (latestConn.provider == "apppush" && latestConn.enabled && connFieldDraft["PUSH_RELAY_KEY"].isNullOrBlank()) {
                        OutlinedButton(
                            enabled = !writing && connForm != null,
                            onClick = {
                                rotatingAppPush = true
                                connError = null
                                scope.launch {
                                    repository.rotateAppPushInstance(latestConn.name, owner)
                                        .onSuccess { msg ->
                                            rotatingAppPush = false
                                            onMutated(msg)
                                        }
                                        .onFailure { err ->
                                            rotatingAppPush = false
                                            connError = err.message ?: "轮换 AppPush 实例凭据失败"
                                        }
                                }
                            },
                            shape = CircleShape,
                            modifier = Modifier.fillMaxWidth().height(46.dp),
                        ) { Text(if (rotatingAppPush) "轮换中…" else "轮换 AppPush 实例发送凭据") }
                    }

                    // 微信 (WechatClawBot) 扫码登录管理
                    if (latestConn.provider == "wechatclawbot" || capabilities.loginManagement) {
                        WechatClawBotLoginPanel(
                            repository = repository,
                            connectionId = latestConn.id,
                            active = selectedTab == 0,
                            onStatusMessage = { msg -> onMutated(msg) },
                        )
                    }

                    connError?.let { Text(it, color = colors.danger, fontSize = 12.5.sp) }

                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (settings.canDeleteConnections) {
                            Button(
                                enabled = !writing,
                                onClick = onRequestDelete,
                                colors = ButtonDefaults.buttonColors(containerColor = colors.danger.copy(alpha = 0.16f), contentColor = colors.danger),
                                shape = CircleShape,
                                modifier = Modifier.height(48.dp),
                            ) {
                                Icon(Icons.Rounded.Delete, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("删除", fontWeight = FontWeight.Bold)
                            }
                        }
                        Button(
                            enabled = connForm != null && !loadingForm && !writing && connName.trim().isNotEmpty(),
                            onClick = {
                                savingConn = true
                                connError = null
                                scope.launch {
                                    val editableFields = connForm?.editableFields.orEmpty()
                                    val fieldsByKey = providerConnectionFields(latestConn.provider, connWechatMode).associateBy { it.key }
                                    val providerPayload = if (settings.canEditProviderConfig && editableFields.isNotEmpty()) {
                                        linkedMapOf<String, JsonElement>().apply {
                                            editableFields.forEach { key ->
                                                val spec = fieldsByKey[key]
                                                val raw = connFieldDraft[key].orEmpty().trim()
                                                when (spec?.kind) {
                                                    ChannelFieldKind.BOOLEAN -> put(key, JsonPrimitive(raw.equals("true", ignoreCase = true)))
                                                    ChannelFieldKind.INTEGER -> raw.toIntOrNull()?.let { put(key, JsonPrimitive(it)) }
                                                    ChannelFieldKind.SECRET -> if (raw.isNotEmpty()) put(key, JsonPrimitive(raw))
                                                    else -> put(key, JsonPrimitive(raw))
                                                }
                                            }
                                        }
                                    } else null
                                    repository.updateChannelConnection(
                                        owner = owner, identity = latestConn.identityNamespace,
                                        connectionId = latestConn.id,
                                        name = connName.trim(),
                                        enabled = connEnabled,
                                        expectedRevision = connRevision,
                                        providerConfig = providerPayload,
                                        inboundToken = inboundToken.trim().takeIf { it.isNotEmpty() },
                                    ).onSuccess { updated ->
                                        savingConn = false
                                        connRevision = updated.revision
                                        inboundToken = ""
                                        onMutated("已保存连接配置「${updated.name}」")
                                    }.onFailure { err ->
                                        savingConn = false
                                        if (err is ChannelApiConflictException) {
                                            connError = "配置已变化，草稿已保留，请返回后重新打开核对"
                                            onConflict()
                                        } else {
                                            connError = err.message ?: "保存连接配置失败"
                                        }
                                    }
                                }
                            },
                            colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                            shape = CircleShape,
                            modifier = Modifier.weight(1f).height(48.dp),
                        ) { Text(if (savingConn) "保存中…" else "保存连接配置", fontWeight = FontWeight.Bold) }
                    }
                }

                1 -> {
                    // ==================== 通知管理 ====================
                    val allowedTargetKinds = remember(settings, connection.id, capabilities) {
                        settings.notificationTargetKinds[connection.id]?.takeIf { it.isNotEmpty() }
                            ?: capabilities.targetKinds.takeIf { it.isNotEmpty() }
                            ?: listOf("bound", "user", "conversation")
                    }
                    NativeFormSection(title = "事件通知开关") {
                        NativeFormToggleRow(
                            label = "开启事件消息通知",
                            subtitle = "仅控制事件推送，不影响机器人指令回复",
                            checked = routeEnabled,
                            onCheckedChange = { routeEnabled = it },
                        )
                    }

                    if (routeUsesRules) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("投递规则（${routeRules.size} / 100）", color = colors.textSecondary, fontSize = 13.sp)
                            NativeAdaptivePill(
                                title = "新增规则",
                                selected = true,
                                icon = Icons.Rounded.Add,
                                onClick = {
                                    if (routeRules.size < 100) {
                                        val defaultKind = allowedTargetKinds.firstOrNull { it != "review" } ?: "bound"
                                        editingNotifRule = null to NotificationRuleDto(
                                            name = "投递规则 ${routeRules.size + 1}",
                                            messageTypes = listOf("资源下载", "整理入库", "订阅"),
                                            enabled = true,
                                            audience = if (defaultKind == "all") "all" else "any",
                                            audiences = if (defaultKind == "all") listOf("all") else emptyList(),
                                            kind = defaultKind,
                                        )
                                    }
                                },
                            )
                        }

                        if (routeRules.isEmpty()) {
                            CinematicPanel(padding = 14.dp, showsShadow = false) {
                                Text("暂无事件投递规则，点击「新增规则」添加接收对象与消息类型。", color = colors.textSecondary, fontSize = 12.5.sp)
                            }
                        } else {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                routeRules.forEachIndexed { idx, rule ->
                                    CinematicPanel(padding = 12.dp, showsShadow = false) {
                                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                            ) {
                                                Column(modifier = Modifier.weight(1f)) {
                                                    Text(
                                                        text = rule.name.ifBlank { targetKindLabel(rule.kind) },
                                                        color = colors.textPrimary,
                                                        fontSize = 14.sp,
                                                        fontWeight = FontWeight.Bold,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                    val targetLabel = if (rule.kind == "account") {
                                                        ruleAccounts.firstOrNull { it.identity == rule.target }?.name ?: rule.target.orEmpty()
                                                    } else rule.target.orEmpty()
                                                    val audText = rule.effectiveAudiences.takeIf { it.isNotEmpty() }
                                                        ?.joinToString("、", transform = ::audienceScopeLabel) ?: "跟随全局"
                                                    Text(
                                                        text = buildList {
                                                            add(targetKindLabel(rule.kind))
                                                            if (targetLabel.isNotBlank()) add(targetLabel)
                                                            add(audText)
                                                            rule.sendTime?.let { add("${it.start}-${it.end}") }
                                                        }.joinToString(" · "),
                                                        color = colors.textSecondary,
                                                        fontSize = 11.5.sp,
                                                        maxLines = 2,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                }
                                                Switch(
                                                    checked = rule.enabled,
                                                    onCheckedChange = { checked ->
                                                        routeRules = routeRules.toMutableList().also { it[idx] = rule.copy(enabled = checked) }
                                                    },
                                                    colors = SwitchDefaults.colors(checkedThumbColor = colors.primaryButtonFg, checkedTrackColor = colors.accent),
                                                )
                                                IconButton(onClick = { editingNotifRule = idx to rule }, modifier = Modifier.size(32.dp)) {
                                                    Icon(Icons.Rounded.Edit, contentDescription = "编辑规则", tint = colors.accent, modifier = Modifier.size(18.dp))
                                                }
                                                IconButton(
                                                    onClick = { routeRules = routeRules.toMutableList().also { it.removeAt(idx) } },
                                                    modifier = Modifier.size(32.dp),
                                                ) {
                                                    Icon(Icons.Rounded.Delete, contentDescription = "删除规则", tint = colors.danger, modifier = Modifier.size(18.dp))
                                                }
                                            }
                                            val visibleTypes = rule.messageTypes.filter { resourceSearchEnabled || it != "站点" }
                                            if (visibleTypes.isNotEmpty()) {
                                                FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                                    visibleTypes.forEach { NativeAdaptiveBadge(it) }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        Text("推送消息类型（多选）", color = colors.textSecondary, fontSize = 12.5.sp)
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            ALL_NOTIFICATION_MESSAGE_TYPES.filter { resourceSearchEnabled || it != "站点" }.forEach { mt ->
                                val selected = mt in routeMessageTypes
                                NativeAdaptivePill(
                                    title = mt,
                                    selected = selected,
                                    onClick = {
                                        routeMessageTypes = if (selected) routeMessageTypes - mt else routeMessageTypes + mt
                                    },
                                )
                            }
                        }
                    }

                    routeError?.let { Text(it, color = colors.danger, fontSize = 12.5.sp) }

                    Button(
                        enabled = routeRevision > 0 && latestRoute != null && latestRoute.identityNamespace == latestConn.identityNamespace && !writing,
                        onClick = {
                            savingRoute = true
                            routeError = null
                            scope.launch {
                                repository.updateNotificationRoute(
                                    owner = owner, identity = latestConn.identityNamespace,
                                    connectionId = latestConn.id,
                                    enabled = routeEnabled,
                                    expectedRevision = routeRevision,
                                    messageTypes = if (routeUsesRules) null else routeMessageTypes.toList(),
                                    rules = if (routeUsesRules) routeRules else null,
                                ).onSuccess { updated ->
                                    savingRoute = false
                                    routeRevision = updated.revision
                                    onMutated("已保存通知投递设置")
                                }.onFailure { err ->
                                    savingRoute = false
                                    if (err is ChannelApiConflictException) {
                                        routeError = "配置已变化，草稿已保留，请返回后重新打开核对"
                                        onConflict()
                                    } else {
                                        routeError = err.message ?: "保存通知路由失败"
                                    }
                                }
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                        shape = CircleShape,
                        modifier = Modifier.fillMaxWidth().height(48.dp),
                    ) { Text(if (savingRoute) "保存中…" else "保存通知设置", fontWeight = FontWeight.Bold) }
                }

                2 -> {
                    // ==================== 交互管理 ====================
                    val allowedAdmissionModes = remember(settings, connection.id) {
                        settings.admissionModes[connection.id]?.takeIf { it.isNotEmpty() }
                            ?: listOf("manual", "manual_rules", "rules", "open")
                    }
                    val allowedRuleKinds = remember(settings, connection.id, capabilities) {
                        settings.ruleKinds[connection.id]?.takeIf { it.isNotEmpty() }
                            ?: capabilities.ruleKinds.takeIf { it.isNotEmpty() }
                            ?: listOf("user", "group", "private")
                    }
                    val admissionUsesRules = admission in setOf("manual_rules", "rules")

                    NativeFormSection(title = "机器人交互") {
                        NativeFormToggleRow(
                            label = "开启机器人交互",
                            subtitle = "允许用户通过该渠道发送指令检索、订阅或下载资源",
                            checked = interEnabled,
                            onCheckedChange = { interEnabled = it },
                        )
                    }

                    Text("首次使用准入策略", color = colors.textSecondary, fontSize = 12.5.sp)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        allowedAdmissionModes.forEach { mode ->
                            NativeAdaptivePill(
                                title = admissionModeLabel(mode),
                                selected = admission == mode,
                                onClick = {
                                    if (mode == admission) return@NativeAdaptivePill
                                    val nextUsesRules = mode in setOf("manual_rules", "rules")
                                    if (admissionUsesRules && !nextUsesRules && admissionRules.isNotEmpty()) {
                                        pendingDiscardAdmission = mode
                                    } else {
                                        admission = mode
                                    }
                                },
                            )
                        }
                    }

                    if (admissionUsesRules) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("准入规则（${admissionRules.size} / 100）", color = colors.textSecondary, fontSize = 13.sp)
                            NativeAdaptivePill(
                                title = "新增规则",
                                selected = true,
                                icon = Icons.Rounded.Add,
                                onClick = {
                                    if (admissionRules.size < 100) {
                                        editingAdmissionRule = null to AdmissionRuleDto(
                                            name = "准入规则 ${admissionRules.size + 1}",
                                            kind = allowedRuleKinds.first(),
                                            target = null,
                                            enabled = true,
                                            scopes = listOf("search"),
                                        )
                                    }
                                },
                            )
                        }
                        if (admissionRules.isEmpty()) {
                            CinematicPanel(padding = 12.dp, showsShadow = false) {
                                Text("暂无准入规则，点击「新增规则」按用户、群组或私聊授予权限。", color = colors.textSecondary, fontSize = 12.5.sp)
                            }
                        } else {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                admissionRules.forEachIndexed { idx, rule ->
                                    CinematicPanel(padding = 12.dp, showsShadow = false) {
                                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                                Column(modifier = Modifier.weight(1f)) {
                                                    Text(rule.name.ifBlank { ruleKindLabel(rule.kind) }, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                                                    Text(
                                                        buildList {
                                                            add(ruleKindLabel(rule.kind))
                                                            rule.target?.takeIf { it.isNotBlank() }?.let { add(it) }
                                                        }.joinToString(" · "),
                                                        color = colors.textSecondary,
                                                        fontSize = 11.5.sp,
                                                    )
                                                }
                                                Switch(
                                                    checked = rule.enabled,
                                                    onCheckedChange = { c ->
                                                        admissionRules = admissionRules.toMutableList().also { it[idx] = rule.copy(enabled = c) }
                                                    },
                                                    colors = SwitchDefaults.colors(checkedThumbColor = colors.primaryButtonFg, checkedTrackColor = colors.accent),
                                                )
                                                IconButton(onClick = { editingAdmissionRule = idx to rule }, modifier = Modifier.size(32.dp)) {
                                                    Icon(Icons.Rounded.Edit, contentDescription = "编辑", tint = colors.accent, modifier = Modifier.size(18.dp))
                                                }
                                                IconButton(onClick = { admissionRules = admissionRules.toMutableList().also { it.removeAt(idx) } }, modifier = Modifier.size(32.dp)) {
                                                    Icon(Icons.Rounded.Delete, contentDescription = "删除", tint = colors.danger, modifier = Modifier.size(18.dp))
                                                }
                                            }
                                            FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                                rule.scopes.forEach { NativeAdaptiveBadge(scopeLabel(it), tint = colors.brand) }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Text("搜索命中自动择优下载", color = colors.textSecondary, fontSize = 12.5.sp)
                    NativeSegmentedControl(
                        options = listOf("关闭", "按指定规则", "全部自动择优"),
                        selectedIndex = when (autoDownload) {
                            "specified" -> 1
                            "all" -> 2
                            else -> 0
                        },
                        onSelect = { idx ->
                            val next = when (idx) {
                                1 -> "specified"
                                2 -> "all"
                                else -> "off"
                            }
                            if (autoDownload == "specified" && next != "specified" && autoDownloadRules.isNotEmpty()) {
                                pendingDiscardDownload = next
                            } else {
                                autoDownload = next
                            }
                        },
                    )

                    if (autoDownload == "specified") {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("自动下载规则（${autoDownloadRules.size} / 100）", color = colors.textSecondary, fontSize = 13.sp)
                            NativeAdaptivePill(
                                title = "新增规则",
                                selected = true,
                                icon = Icons.Rounded.Add,
                                onClick = {
                                    if (autoDownloadRules.size < 100) {
                                        editingDownloadRule = null to InteractionMatchDto(
                                            name = "自动下载规则 ${autoDownloadRules.size + 1}",
                                            kind = allowedRuleKinds.first(),
                                            target = null,
                                            enabled = true,
                                        )
                                    }
                                },
                            )
                        }
                        if (autoDownloadRules.isEmpty()) {
                            CinematicPanel(padding = 12.dp, showsShadow = false) {
                                Text("暂无自动下载匹配规则。", color = colors.textSecondary, fontSize = 12.5.sp)
                            }
                        } else {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                autoDownloadRules.forEachIndexed { idx, rule ->
                                    CinematicPanel(padding = 12.dp, showsShadow = false) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            Column(modifier = Modifier.weight(1f)) {
                                                Text(rule.name.ifBlank { ruleKindLabel(rule.kind) }, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                                                Text(
                                                    buildList {
                                                        add(ruleKindLabel(rule.kind))
                                                        rule.target?.takeIf { it.isNotBlank() }?.let { add(it) }
                                                    }.joinToString(" · "),
                                                    color = colors.textSecondary,
                                                    fontSize = 11.5.sp,
                                                )
                                            }
                                            Switch(
                                                checked = rule.enabled,
                                                onCheckedChange = { c ->
                                                    autoDownloadRules = autoDownloadRules.toMutableList().also { it[idx] = rule.copy(enabled = c) }
                                                },
                                                colors = SwitchDefaults.colors(checkedThumbColor = colors.primaryButtonFg, checkedTrackColor = colors.accent),
                                            )
                                            IconButton(onClick = { editingDownloadRule = idx to rule }, modifier = Modifier.size(32.dp)) {
                                                Icon(Icons.Rounded.Edit, contentDescription = "编辑", tint = colors.accent, modifier = Modifier.size(18.dp))
                                            }
                                            IconButton(onClick = { autoDownloadRules = autoDownloadRules.toMutableList().also { it.removeAt(idx) } }, modifier = Modifier.size(32.dp)) {
                                                Icon(Icons.Rounded.Delete, contentDescription = "删除", tint = colors.danger, modifier = Modifier.size(18.dp))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Discord 专属平台交互扩展：command_guild_id
                    if (capabilities.interactionForm == "discord-command" || latestConn.provider == "discord") {
                        NativeFormSection(title = "Discord 指令作用域") {
                            NativeFormInputRow(
                                label = "服务器 Guild ID",
                                subtitle = "留空则注册全局斜杠指令；填写后仅在指定服务器即时生效",
                                value = discordGuildId,
                                onValueChange = { discordGuildId = it.filter(Char::isDigit) },
                                placeholder = "可选数字 Guild ID",
                                monospace = true,
                            )
                        }
                    }

                    interError?.let { Text(it, color = colors.danger, fontSize = 12.5.sp) }

                    Button(
                        enabled = interRevision > 0 && latestInteraction != null && latestInteraction.identityNamespace == latestConn.identityNamespace && !writing,
                        onClick = {
                            savingInter = true
                            interError = null
                            scope.launch {
                                val nextPlatformOpts = if (capabilities.interactionForm == "discord-command" || latestConn.provider == "discord") {
                                    (latestInteraction?.platformOptions.orEmpty().toMutableMap()).apply {
                                        if (discordGuildId.trim().isNotEmpty()) put("command_guild_id", JsonPrimitive(discordGuildId.trim()))
                                        else put("command_guild_id", JsonPrimitive(""))
                                    }
                                } else null
                                repository.updateInteractionPolicy(
                                    owner = owner, identity = latestConn.identityNamespace,
                                    connectionId = latestConn.id,
                                    enabled = interEnabled,
                                    expectedRevision = interRevision,
                                    platformOptions = nextPlatformOpts,
                                    admission = admission,
                                    admissionRules = if (admissionUsesRules) admissionRules else emptyList(),
                                    autoDownload = autoDownload,
                                    autoDownloadRules = if (autoDownload == "specified") autoDownloadRules else emptyList(),
                                ).onSuccess { updated ->
                                    savingInter = false
                                    interRevision = updated.revision
                                    onMutated("已保存机器人交互策略")
                                }.onFailure { err ->
                                    savingInter = false
                                    if (err is ChannelApiConflictException) {
                                        interError = "配置已变化，草稿已保留，请返回后重新打开核对"
                                        onConflict()
                                    } else {
                                        interError = err.message ?: "保存交互策略失败"
                                    }
                                }
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                        shape = CircleShape,
                        modifier = Modifier.fillMaxWidth().height(48.dp),
                    ) { Text(if (savingInter) "保存中…" else "保存交互策略", fontWeight = FontWeight.Bold) }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    // 切换策略丢弃规则确认弹窗
    pendingDiscardAdmission?.let { nextMode ->
        AlertDialog(
            onDismissRequest = { pendingDiscardAdmission = null },
            title = { Text("切换准入策略") },
            text = { Text("切换到「${admissionModeLabel(nextMode)}」将清空当前的 ${admissionRules.size} 条准入规则，是否继续？") },
            confirmButton = {
                TextButton(onClick = {
                    admission = nextMode
                    admissionRules = emptyList()
                    pendingDiscardAdmission = null
                }) { Text("确认切换", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { pendingDiscardAdmission = null }) { Text("取消") } },
        )
    }

    pendingDiscardDownload?.let { nextMode ->
        AlertDialog(
            onDismissRequest = { pendingDiscardDownload = null },
            title = { Text("切换自动下载模式") },
            text = { Text("切换到「${autoDownloadModeLabel(nextMode)}」将清空当前的 ${autoDownloadRules.size} 条自动下载规则，是否继续？") },
            confirmButton = {
                TextButton(onClick = {
                    autoDownload = nextMode
                    autoDownloadRules = emptyList()
                    pendingDiscardDownload = null
                }) { Text("确认切换", color = colors.danger) }
            },
            dismissButton = { TextButton(onClick = { pendingDiscardDownload = null }) { Text("取消") } },
        )
    }

    // 单条通知规则编辑 Sheet
    editingNotifRule?.let { (editIdx, initialRule) ->
        val allowedTargetKinds = settings.notificationTargetKinds[connection.id]?.takeIf { it.isNotEmpty() }
            ?: capabilities.targetKinds.takeIf { it.isNotEmpty() }
            ?: listOf("bound", "user", "conversation")
        NotificationRuleEditorSheet(
            initialRule = initialRule,
            allowedTargetKinds = allowedTargetKinds,
            supportsThreadId = capabilities.threadId,
            accounts = ruleAccounts,
            resourceSearchEnabled = resourceSearchEnabled,
            onDismiss = { editingNotifRule = null },
            onSave = { savedRule ->
                routeRules = routeRules.toMutableList().also { list ->
                    if (editIdx != null && editIdx in list.indices) list[editIdx] = savedRule else list.add(savedRule)
                }
                editingNotifRule = null
            },
        )
    }

    // 单条准入规则编辑 Sheet
    editingAdmissionRule?.let { (editIdx, initialRule) ->
        val allowedKinds = settings.ruleKinds[connection.id]?.takeIf { it.isNotEmpty() }
            ?: capabilities.ruleKinds.takeIf { it.isNotEmpty() }
            ?: listOf("user", "group", "private")
        InteractionRuleEditorSheet(
            title = if (editIdx == null) "新增准入规则" else "编辑准入规则",
            initialName = initialRule.name,
            initialKind = initialRule.kind,
            initialTarget = initialRule.target.orEmpty(),
            initialEnabled = initialRule.enabled,
            initialScopes = initialRule.scopes,
            includeScopes = true,
            allowedKinds = allowedKinds,
            onDismiss = { editingAdmissionRule = null },
            onSave = { n, k, t, en, sc ->
                val updated = AdmissionRuleDto(name = n, kind = k, target = t, enabled = en, scopes = sc)
                admissionRules = admissionRules.toMutableList().also { list ->
                    if (editIdx != null && editIdx in list.indices) list[editIdx] = updated else list.add(updated)
                }
                editingAdmissionRule = null
            },
        )
    }

    // 单条自动下载规则编辑 Sheet
    editingDownloadRule?.let { (editIdx, initialRule) ->
        val allowedKinds = settings.ruleKinds[connection.id]?.takeIf { it.isNotEmpty() }
            ?: capabilities.ruleKinds.takeIf { it.isNotEmpty() }
            ?: listOf("user", "group", "private")
        InteractionRuleEditorSheet(
            title = if (editIdx == null) "新增自动下载规则" else "编辑自动下载规则",
            initialName = initialRule.name,
            initialKind = initialRule.kind,
            initialTarget = initialRule.target.orEmpty(),
            initialEnabled = initialRule.enabled,
            initialScopes = emptyList(),
            includeScopes = false,
            allowedKinds = allowedKinds,
            onDismiss = { editingDownloadRule = null },
            onSave = { n, k, t, en, _ ->
                val updated = InteractionMatchDto(name = n, kind = k, target = t, enabled = en)
                autoDownloadRules = autoDownloadRules.toMutableList().also { list ->
                    if (editIdx != null && editIdx in list.indices) list[editIdx] = updated else list.add(updated)
                }
                editingDownloadRule = null
            },
        )
    }
}

/**
 * 微信（`WechatClawBot`）扫码登录管理子面板：
 * 通过 `POST /api/v1/notification/manage` 执行 `status` / `refresh_qrcode` / `logout` 并 3 秒轮询连接状态。
 */
@Composable
private fun WechatClawBotLoginPanel(
    repository: MoviePilotRepository,
    connectionId: String,
    active: Boolean,
    onStatusMessage: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()

    var connected by remember(connectionId) { mutableStateOf(false) }
    var accountId by remember(connectionId) { mutableStateOf("") }
    var qrcodeUrl by remember(connectionId) { mutableStateOf("") }
    var qrcodeToken by remember(connectionId) { mutableStateOf("") }
    var qrcodeStatus by remember(connectionId) { mutableStateOf("") }
    var statusError by remember(connectionId) { mutableStateOf<String?>(null) }
    var busy by remember(connectionId) { mutableStateOf(false) }

    fun applyStatusData(data: JsonElement?) {
        val obj = runCatching { data?.jsonObject }.getOrNull() ?: return
        connected = obj["connected"].asFormBool()
        accountId = obj["account_id"].asFormString()
        qrcodeUrl = obj["qrcode_url"].asFormString()
        qrcodeToken = obj["qrcode"].asFormString()
        qrcodeStatus = obj["qrcode_status"].asFormString()
    }

    suspend fun fetchStatus(autoGenerate: Boolean) {
        val params = linkedMapOf<String, JsonElement>(
            "source" to JsonPrimitive(connectionId),
            "saved_connection" to JsonPrimitive(true),
        )
        if (autoGenerate) params["auto_generate_qrcode"] = JsonPrimitive(true)
        repository.manageNotificationChannel("WechatClawBot", "status", params)
            .onSuccess { res ->
                if (res.success) {
                    statusError = null
                    applyStatusData(res.data)
                } else {
                    statusError = res.message.ifBlank { "获取微信登录状态失败" }
                }
            }
            .onFailure { err -> statusError = err.message ?: "获取微信登录状态失败" }
    }

    LaunchedEffect(connectionId, active) {
        if (!active) return@LaunchedEffect
        fetchStatus(autoGenerate = true)
        while (isActive && !connected) {
            delay(3_000L)
            fetchStatus(autoGenerate = false)
        }
    }

    val resolvedLink = remember(qrcodeUrl, qrcodeToken) {
        qrcodeUrl.takeIf { it.isNotBlank() }
            ?: qrcodeToken.takeIf { it.isNotBlank() }?.let {
                "https://liteapp.weixin.qq.com/q/7GiQu1?qrcode=${URLEncoder.encode(it, "UTF-8")}&bot_type=3"
            }.orEmpty()
    }

    CinematicPanel(padding = 14.dp, showsShadow = false) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                Text("微信扫码登录状态", color = colors.textPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.Bold)
                NativeAdaptiveBadge(
                    text = if (connected) "已连接" else "待扫码",
                    tint = if (connected) colors.success else colors.warning,
                )
            }
            if (connected) {
                if (accountId.isNotBlank()) {
                    Text("已登录账号：$accountId", color = colors.textSecondary, fontSize = 12.5.sp, fontFamily = FontFamily.Monospace)
                }
                OutlinedButton(
                    enabled = !busy,
                    onClick = {
                        busy = true
                        scope.launch {
                            val params = mapOf(
                                "source" to JsonPrimitive(connectionId),
                                "saved_connection" to JsonPrimitive(true),
                            )
                            repository.manageNotificationChannel("WechatClawBot", "logout", params)
                                .onSuccess { res ->
                                    if (res.success) {
                                        connected = false
                                        accountId = ""
                                        fetchStatus(autoGenerate = true)
                                        onStatusMessage("已退出微信登录")
                                    } else {
                                        statusError = res.message.ifBlank { "退出登录失败" }
                                    }
                                }
                                .onFailure { statusError = it.message ?: "退出登录失败" }
                            busy = false
                        }
                    },
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(44.dp),
                ) { Text("退出当前微信登录") }
            } else {
                if (isDirectImageUrl(qrcodeUrl)) {
                    Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                        NativeQrImageBox(imageSource = qrcodeUrl, contentDescription = "微信登录二维码")
                    }
                } else if (resolvedLink.isNotBlank()) {
                    Text(
                        "请打开下方微信授权链接或复制后在微信中确认登录（状态：${qrcodeStatus.ifBlank { "等待扫码" }}）。",
                        color = colors.textSecondary,
                        fontSize = 12.5.sp,
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        NativeAdaptivePill(
                            title = "打开授权链接",
                            selected = true,
                            icon = Icons.AutoMirrored.Rounded.OpenInNew,
                            onClick = {
                                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(resolvedLink))) }
                            },
                        )
                        NativeAdaptivePill(
                            title = "复制链接",
                            selected = false,
                            icon = Icons.Rounded.ContentCopy,
                            onClick = {
                                clipboard.setText(AnnotatedString(resolvedLink))
                                onStatusMessage("已复制微信授权链接")
                            },
                        )
                    }
                }
                OutlinedButton(
                    enabled = !busy,
                    onClick = {
                        busy = true
                        scope.launch {
                            val params = mapOf(
                                "source" to JsonPrimitive(connectionId),
                                "saved_connection" to JsonPrimitive(true),
                            )
                            repository.manageNotificationChannel("WechatClawBot", "refresh_qrcode", params)
                                .onSuccess { res ->
                                    if (res.success) {
                                        statusError = null
                                        applyStatusData(res.data)
                                    } else {
                                        statusError = res.message.ifBlank { "刷新二维码失败" }
                                    }
                                }
                                .onFailure { statusError = it.message ?: "刷新二维码失败" }
                            busy = false
                        }
                    },
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(44.dp),
                ) {
                    Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("刷新登录二维码")
                }
            }
            statusError?.let { Text(it, color = colors.danger, fontSize = 12.sp) }
        }
    }
}

/**
 * 单条通知事件投递规则编辑弹窗（支持目标类型、本地账号选择、会话话题、多选受众范围、9 类消息、发送时段及兜底模式）。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun NotificationRuleEditorSheet(
    initialRule: NotificationRuleDto,
    allowedTargetKinds: List<String>,
    supportsThreadId: Boolean,
    accounts: List<NotificationRuleAccountDto>,
    resourceSearchEnabled: Boolean,
    onDismiss: () -> Unit,
    onSave: (NotificationRuleDto) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var name by remember(initialRule) { mutableStateOf(initialRule.name) }
    var enabled by remember(initialRule) { mutableStateOf(initialRule.enabled) }
    var kind by remember(initialRule) { mutableStateOf(initialRule.kind) }
    var target by remember(initialRule) { mutableStateOf(initialRule.target.orEmpty()) }
    var threadId by remember(initialRule) { mutableStateOf(initialRule.threadId.orEmpty()) }
    var audiences by remember(initialRule) { mutableStateOf(initialRule.effectiveAudiences.toSet()) }
    var messageTypes by remember(initialRule) { mutableStateOf(initialRule.messageTypes.toSet()) }
    var useSendTime by remember(initialRule) { mutableStateOf(initialRule.sendTime != null) }
    var startTime by remember(initialRule) { mutableStateOf(initialRule.sendTime?.start ?: "08:00") }
    var endTime by remember(initialRule) { mutableStateOf(initialRule.sendTime?.end ?: "23:00") }
    var fallbackOnly by remember(initialRule) { mutableStateOf(initialRule.fallbackOnly) }

    val needsTarget = kind in setOf("account", "user", "conversation")
    val allowedAudiences = remember(kind) {
        when (kind) {
            "all" -> listOf("all")
            "bound", "account" -> listOf("admin", "user", "all")
            else -> listOf("admin", "all")
        }
    }

    LaunchedEffect(kind) {
        if (kind == "all") {
            audiences = setOf("all")
        } else {
            audiences = audiences.filter { it in allowedAudiences }.toSet()
        }
        if (!needsTarget) target = ""
        if (kind != "conversation") threadId = ""
    }

    val sendTimeValid = !useSendTime || (CLOCK_REGEX.matches(startTime.trim()) && CLOCK_REGEX.matches(endTime.trim()))
    val isValid = name.trim().isNotEmpty() && name.trim().length <= 80 &&
        messageTypes.isNotEmpty() &&
        (!needsTarget || target.trim().isNotEmpty()) &&
        (kind != "all" || audiences == setOf("all")) &&
        (kind != "review" || !enabled) &&
        sendTimeValid

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text("编辑投递规则", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            NativeFormSection(title = "基本信息") {
                NativeFormInputRow(label = "规则名称", value = name, onValueChange = { name = it }, placeholder = "例如：入库通知")
                NativeFormDivider()
                NativeFormToggleRow(label = "启用此规则", checked = enabled, onCheckedChange = { enabled = it })
            }

            Text("接收对象类型", color = colors.textSecondary, fontSize = 12.5.sp)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                allowedTargetKinds.filter { it != "review" || kind == "review" }.forEach { tk ->
                    NativeAdaptivePill(
                        title = targetKindLabel(tk),
                        selected = kind == tk,
                        onClick = { kind = tk },
                    )
                }
            }

            if (kind == "account") {
                Text("选择本地账号", color = colors.textSecondary, fontSize = 12.5.sp)
                if (accounts.isNotEmpty()) {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        accounts.forEach { acc ->
                            NativeAdaptivePill(
                                title = acc.name,
                                selected = target == acc.identity,
                                onClick = { target = acc.identity },
                            )
                        }
                    }
                }
                NativeFormSection(title = "账号通知标识") {
                    NativeFormInputRow(
                        label = "账号 Identity",
                        value = target,
                        onValueChange = { target = it },
                        placeholder = "从上方选择或输入账号标识",
                        monospace = true,
                    )
                }
            } else if (needsTarget) {
                NativeFormSection(title = "目标地址") {
                    NativeFormInputRow(
                        label = if (kind == "conversation") "会话 / 群组 ID" else "平台用户 ID",
                        value = target,
                        onValueChange = { target = it },
                        placeholder = "输入精确平台 ID",
                        monospace = true,
                    )
                    if (kind == "conversation" && supportsThreadId) {
                        NativeFormDivider()
                        NativeFormInputRow(
                            label = "话题 / 线程 ID（可选）",
                            value = threadId,
                            onValueChange = { threadId = it },
                            placeholder = "Topic / Thread ID",
                            monospace = true,
                        )
                    }
                }
            }

            Text("限定受众范围（不选表示跟随全局）", color = colors.textSecondary, fontSize = 12.5.sp)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                allowedAudiences.forEach { sc ->
                    val sel = sc in audiences
                    NativeAdaptivePill(
                        title = audienceScopeLabel(sc),
                        selected = sel,
                        onClick = {
                            if (kind == "all") {
                                audiences = setOf("all")
                            } else {
                                audiences = if (sel) audiences - sc else audiences + sc
                            }
                        },
                    )
                }
            }

            Text("匹配消息类型（至少选 1 项）", color = colors.textSecondary, fontSize = 12.5.sp)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                ALL_NOTIFICATION_MESSAGE_TYPES.filter { resourceSearchEnabled || it != "站点" }.forEach { mt ->
                    val sel = mt in messageTypes
                    NativeAdaptivePill(
                        title = mt,
                        selected = sel,
                        onClick = { messageTypes = if (sel) messageTypes - mt else messageTypes + mt },
                    )
                }
            }

            NativeFormSection(title = "高级选项") {
                NativeFormToggleRow(
                    label = "仅作为未绑定回退",
                    subtitle = "仅当原消息在此连接没有已绑定目标时触发",
                    checked = fallbackOnly,
                    onCheckedChange = { fallbackOnly = it },
                )
                NativeFormDivider()
                NativeFormToggleRow(
                    label = "限制发送时段",
                    checked = useSendTime,
                    onCheckedChange = { useSendTime = it },
                )
                if (useSendTime) {
                    NativeFormDivider()
                    NativeFormInputRow(label = "开始时间", value = startTime, onValueChange = { startTime = it }, placeholder = "08:00", monospace = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = "结束时间", value = endTime, onValueChange = { endTime = it }, placeholder = "23:00", monospace = true)
                }
            }
            if (!sendTimeValid) {
                Text("时间格式须为 HH:MM（00:00~23:59）", color = colors.danger, fontSize = 12.sp)
            }

            Button(
                enabled = isValid,
                onClick = {
                    val orderedAud = listOf("admin", "user", "all").filter { it in audiences }
                    onSave(
                        initialRule.copy(
                            name = name.trim(),
                            enabled = enabled,
                            kind = kind,
                            target = if (needsTarget) target.trim() else null,
                            threadId = if (kind == "conversation" && supportsThreadId) threadId.trim().takeIf { it.isNotEmpty() } else null,
                            audience = if (orderedAud.size == 1) orderedAud.first() else "any",
                            audiences = orderedAud,
                            messageTypes = ALL_NOTIFICATION_MESSAGE_TYPES.filter { it in messageTypes },
                            sendTime = if (useSendTime) NotificationSendTimeDto(startTime.trim(), endTime.trim()) else null,
                            fallbackOnly = fallbackOnly,
                        ),
                    )
                },
                colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                shape = CircleShape,
                modifier = Modifier.fillMaxWidth().height(48.dp),
            ) { Text("确定", fontWeight = FontWeight.Bold) }
            Spacer(Modifier.height(16.dp))
        }
    }
}

/**
 * 交互准入规则 / 自动下载匹配规则通用编辑弹窗。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun InteractionRuleEditorSheet(
    title: String,
    initialName: String,
    initialKind: String,
    initialTarget: String,
    initialEnabled: Boolean,
    initialScopes: List<String>,
    includeScopes: Boolean,
    allowedKinds: List<String>,
    onDismiss: () -> Unit,
    onSave: (name: String, kind: String, target: String?, enabled: Boolean, scopes: List<String>) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var name by remember { mutableStateOf(initialName) }
    var kind by remember { mutableStateOf(initialKind.takeIf { it in allowedKinds } ?: allowedKinds.first()) }
    var target by remember { mutableStateOf(initialTarget) }
    var enabled by remember { mutableStateOf(initialEnabled) }
    var scopes by remember { mutableStateOf(initialScopes.toSet().ifEmpty { setOf("search") }) }

    val isValid = name.trim().isNotEmpty() && name.trim().length <= 80 &&
        (kind == "private" || target.trim().isNotEmpty()) &&
        (!includeScopes || scopes.isNotEmpty())

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text(title, color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            NativeFormSection(title = "规则信息") {
                NativeFormInputRow(label = "规则名称", value = name, onValueChange = { name = it }, placeholder = "输入规则名称")
                NativeFormDivider()
                NativeFormToggleRow(label = "启用此规则", checked = enabled, onCheckedChange = { enabled = it })
            }
            Text("匹配条件", color = colors.textSecondary, fontSize = 12.5.sp)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                allowedKinds.forEach { k ->
                    NativeAdaptivePill(
                        title = ruleKindLabel(k),
                        selected = kind == k,
                        onClick = {
                            kind = k
                            if (k == "private") target = ""
                        },
                    )
                }
            }
            if (kind != "private") {
                NativeFormSection(title = "目标标识") {
                    NativeFormInputRow(
                        label = if (kind == "group") "群组 ID" else "用户 ID",
                        value = target,
                        onValueChange = { target = it },
                        placeholder = "输入精确平台 ID",
                        monospace = true,
                    )
                }
            }
            if (includeScopes) {
                Text("授予权限（至少选 1 项）", color = colors.textSecondary, fontSize = 12.5.sp)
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
            Button(
                enabled = isValid,
                onClick = {
                    val orderedScopes = CHANNEL_INTERACTION_SCOPES.map { it.first }.filter { it in scopes }
                    onSave(
                        name.trim(),
                        kind,
                        if (kind == "private") null else target.trim(),
                        enabled,
                        orderedScopes,
                    )
                },
                colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                shape = CircleShape,
                modifier = Modifier.fillMaxWidth().height(48.dp),
            ) { Text("确定", fontWeight = FontWeight.Bold) }
            Spacer(Modifier.height(16.dp))
        }
    }
}
