package com.moviepilot.app

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.moviepilot.designsystem.SystemNotificationPreferencesStore
import com.moviepilot.rustbridge.ContentInvalidationTracker
import com.moviepilot.rustbridge.InvalidatedContentKind
import com.moviepilot.rustbridge.SentNotificationItemDto

/** 单实例单账号通知增量水位快照。 */
data class NotificationWatermark(
    val initialized: Boolean = false,
    val maxNumericId: Long = 0L,
    val seenKeys: Set<String> = emptySet(),
)

/** 通知增量比对输出（按时间升序排列的待投递列表 + 更新后水位 + 新消息所属内容域）。 */
data class IncrementalNotificationBatch(
    val toDeliver: List<SentNotificationItemDto>,
    val nextWatermark: NotificationWatermark,
    val contentKinds: Set<InvalidatedContentKind> = emptySet(),
)

/**
 * ADR-06 Android 推送与系统通知栏投递契约：
 * 建立系统原生通知渠道（媒体订阅、插件与系统消息、下载进度），校验同源通知跳转，并计算无重复增量投递集合。
 */
object AndroidPushProvider {
    const val CHANNEL_ID_GENERAL = "moviepilot_general"
    const val CHANNEL_ID_PLUGIN = "moviepilot_plugins"
    const val CHANNEL_ID_DOWNLOAD = "moviepilot_downloads"
    const val EXTRA_NOTIFICATION_ROUTE = "moviepilot_route"
    const val EXTRA_NOTIFICATION_ORIGIN = "moviepilot_origin"

    /** 初始化 Android O+ 系统通知渠道。 */
    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID_GENERAL, "媒体库与订阅通知", NotificationManager.IMPORTANCE_DEFAULT),
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID_PLUGIN, "插件与系统通知", NotificationManager.IMPORTANCE_DEFAULT),
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID_DOWNLOAD, "下载与整理进度", NotificationManager.IMPORTANCE_LOW),
        )
    }

    /** 当前 Android 版本是否允许安全读取服务端已发送消息以同步内容失效状态。 */
    fun canReadNotifications(context: Context): Boolean {
        val prefs = SystemNotificationPreferencesStore(context)
        return prefs.systemBarNotificationsEnabled &&
            (prefs.includePluginNotifications || prefs.includeSystemNotifications)
    }

    /** 检查是否已授予 Android 系统通知栏展示权限。 */
    fun canPostNotifications(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        return NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    /** 构造对齐后端多端契约的设备注册请求 JSON。 */
    fun buildRegistrationPayload(deviceToken: String, appVersion: String): String =
        """{"platform":"android","token":"$deviceToken","app_version":"$appVersion"}"""

    /** 规范化实例入口（scheme + host + 显式非默认端口 + 子路径，去尾斜杠）用于通知同源比对。 */
    fun normalizeOrigin(raw: String): String? = ContentInvalidationTracker.normalizeOrigin(raw)

    /** 判断通知声明的实例入口是否与当前已认证会话一致。 */
    fun matchesServerOrigin(notificationOrigin: String?, activeServerUrl: String): Boolean {
        if (notificationOrigin.isNullOrBlank()) return true
        val expected = normalizeOrigin(notificationOrigin) ?: return false
        val current = normalizeOrigin(activeServerUrl) ?: return false
        return expected == current
    }

    /** 提取 `moviepilot-app://notification` 链接中的 `origin` 参数。 */
    fun extractNotificationOrigin(deepLink: String): String? {
        if (!deepLink.startsWith("moviepilot-app://", ignoreCase = true)) return null
        return runCatching { Uri.parse(deepLink).getQueryParameter("origin") }.getOrNull()
    }

    /** 判断一条服务端通知是否归属插件消息（`mtype` 含「插件」或 `plugin`）。 */
    fun isPluginNotification(item: SentNotificationItemDto): Boolean {
        val cat = item.category.lowercase()
        val src = item.source.lowercase()
        return cat.contains("插件") || cat.contains("plugin") || src.startsWith("plugin:")
    }

    /** 根据通知分类选择对应的 Android 系统通知渠道。 */
    fun selectChannelForNotification(item: SentNotificationItemDto): String {
        val cat = item.category.lowercase()
        return when {
            cat.contains("下载") || cat.contains("download") -> CHANNEL_ID_DOWNLOAD
            isPluginNotification(item) || cat.contains("系统") || cat.contains("站点") || cat.contains("手动") -> CHANNEL_ID_PLUGIN
            else -> CHANNEL_ID_GENERAL
        }
    }

    /**
     * 将服务端通知归入需要刷新的内容域，无关消息返回 `null`。
     *
     * 后端 `MessageType`（`GET /api/v1/message/notification` 的 `mtype`，即 [SentNotificationItemDto.category]）
     * 是权威来源：`整理入库` 归入 [InvalidatedContentKind.Library]、`订阅` 归入 [InvalidatedContentKind.Subscriptions]，
     * 其余已知业务类型（资源下载、站点、媒体服务器、手动处理、智能体、其它）不影响列表内容，直接跳过，
     * 避免正文里的同名字样造成误刷。只有旧版后端缺省为 `系统`、以及插件自定义消息时，才退回文案兜底匹配。
     */
    fun contentKindForNotification(item: SentNotificationItemDto): InvalidatedContentKind? {
        when (item.category.trim()) {
            "整理入库" -> return InvalidatedContentKind.Library
            "订阅" -> return InvalidatedContentKind.Subscriptions
            "资源下载", "站点", "媒体服务器", "手动处理", "智能体", "其它" -> return null
        }
        val haystack = listOf(item.category, item.title, item.text, item.source)
            .joinToString(" ")
            .lowercase()
        return when {
            haystack.contains("媒体库") || haystack.contains("入库") || haystack.contains("整理") ||
                haystack.contains("library") || haystack.contains("transfer") || haystack.contains("organized") ->
                InvalidatedContentKind.Library

            haystack.contains("订阅") || haystack.contains("追剧") || haystack.contains("subscribe") ||
                haystack.contains("subscribed") -> InvalidatedContentKind.Subscriptions

            else -> null
        }
    }

    /** 计算一批待投递消息对应的内容失效域，保持首次同步基线不触发任何页面请求。 */
    fun contentKindsForNotifications(items: List<SentNotificationItemDto>): Set<InvalidatedContentKind> =
        items.mapNotNull(::contentKindForNotification).toSet()

    /**
     * 计算增量待投递通知：
     * - 首次同步仅建立水位基线，绝不把历史旧消息刷屏推送到手机通知栏；
     * - 后续仅投递严格晚于水位的插件与 MP 系统通知，并按时间从旧到新排列（单批最多 `maxDeliverCount` 条）。
     */
    fun computeIncrementalNotifications(
        fetchedNewestFirst: List<SentNotificationItemDto>,
        current: NotificationWatermark,
        activeUserName: String,
        includePlugin: Boolean = true,
        includeSystem: Boolean = true,
        maxDeliverCount: Int = 5,
    ): IncrementalNotificationBatch {
        val maxIdInBatch = fetchedNewestFirst.mapNotNull { it.numericId }.maxOrNull() ?: 0L
        val mergedMaxId = maxOf(current.maxNumericId, maxIdInBatch)
        val mergedKeys = (fetchedNewestFirst.map { it.stableKey } + current.seenKeys)
            .filter { it.isNotBlank() }
            .distinct()
            .take(80)
            .toSet()
        val nextWatermark = NotificationWatermark(
            initialized = true,
            maxNumericId = mergedMaxId,
            seenKeys = mergedKeys,
        )
        if (!current.initialized) {
            return IncrementalNotificationBatch(toDeliver = emptyList(), nextWatermark = nextWatermark)
        }

        val unseenNewestFirst = fetchedNewestFirst.filter { item ->
            val numId = item.numericId
            val isNew = if (numId != null && current.maxNumericId > 0L) {
                numId > current.maxNumericId
            } else {
                item.stableKey !in current.seenKeys
            }
            if (!isNew) return@filter false
            val targetUser = item.userid.trim()
            if (targetUser.isNotEmpty() &&
                !targetUser.equals("all", ignoreCase = true) &&
                activeUserName.isNotBlank() &&
                !targetUser.equals(activeUserName, ignoreCase = true)
            ) {
                return@filter false
            }
            val isPlugin = isPluginNotification(item)
            if (isPlugin) includePlugin else includeSystem
        }

        val chronological = unseenNewestFirst.asReversed().takeLast(maxDeliverCount.coerceAtLeast(1))
        return IncrementalNotificationBatch(
            toDeliver = chronological,
            nextWatermark = nextWatermark,
            // 内容失效按「本批全部新消息」判定，而非仅通知栏实际投递的前 N 条：
            // 投递上限用于防刷屏，不能顺带丢失媒体库刷新信号。
            contentKinds = contentKindsForNotifications(unseenNewestFirst),
        )
    }
}
