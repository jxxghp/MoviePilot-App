package com.moviepilot.rustbridge

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.util.Log
import com.moviepilot.rustcore.PermissionsFfi
import com.moviepilot.rustcore.SseEventFfi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import java.net.URLEncoder
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.IOException
import java.security.MessageDigest
import kotlin.math.roundToInt

/** 已启用插件可绑定的桌面小组件目录描述项（兼容 `/api/v1/plugin/widgets/meta` 与仪表盘兜底）。 */
data class PluginWidgetMetaDto(
    val pluginId: String,
    val pluginName: String,
    val widgetKey: String = "",
    val name: String,
    val description: String = "",
    val kind: String = "metrics",
    val source: String = "widget",
    val hasPage: Boolean = false,
)

/** 设置中心摘要快照缓存（二次进入设置页零等待秒开）。 */
data class SettingsSummarySnapshot(
    val stats: DashboardStatsDto,
    val activeSitesCount: Int = 0,
    val usersCount: Int = 1,
    val mediaServersCount: Int = 0,
    val notificationsCount: Int = 0,
    val authorizedCount: Int = 0,
    val pendingAuthorizedCount: Int = 0,
)

/** 登录请求结果（支持正常登录、MFA/OTP 二次挑战与错误提示）。 */
sealed interface LoginOutcome {
    /** 身份校验已通过，携带当前用户资料。 */
    data class Success(val identity: UserIdentity) : LoginOutcome
    /** 等待用户提交二次验证码。 */
    data class OtpRequired(val message: String) : LoginOutcome
    /** 区分用户取消和可展示的登录错误。 */
    data class Failure(val message: String, val canceled: Boolean = false) : LoginOutcome
}

/** 认证会话状态机（与 iOS NativeSessionState 对齐）。 */
sealed interface SessionState {
    /** 尚未连接到实例。 */
    data object Unconnected : SessionState
    /** 已选定实例，仍需登录。 */
    data class NeedsLogin(val serverUrl: String, val notice: String? = null) : SessionState
    /** 绑定实例、认证信息与该次登录所授予的权限。 */
    data class Authenticated(
        val serverUrl: String,
        val token: String,
        val identity: UserIdentity,
        val permissions: PermissionsFfi,
    ) : SessionState
}

/** 单次认证的不可变归属和记忆策略；只由创建它的仓库消费。 */
class LoginAttemptSnapshot internal constructor(
    internal val owner: Any,
    internal val generation: Long,
    val serverUrl: String,
    internal val keepLogin: Boolean,
    internal val rememberCredentials: Boolean,
    internal val cookies: NativeCookieRequest,
)

/** 旧尝试的正常终止，不将离页或重试误报为网络错误。 */
private class LoginAttemptExpiredException : CancellationException("认证尝试已撤销")

/**
 * MoviePilot V3 全业务仓库：
 * - 所有 URL 构造、JWT 过期校验、401/403 判别、RBAC 权限计算与 9 维站点资源筛选均通过 RustCoreBridge；
 * - 底层传输通过 Android 原生 OkHttp（ADR-01 + 资源 CookieJar），凭据通过 Android Keystore（ADR-02）；
 * - 所有 JSON 字段访问均采用 JsonNull 免疫扩展（asObj / asArr / asPrim），杜绝后端空字段引发崩溃。
 */
class MoviePilotRepository internal constructor(
    context: Context,
    val secretStore: NativeSecretStore,
    /** 与播放器共用含深度休眠的单调时钟，清单请求耗时计入播放授权。 */
    private val playbackElapsedMs: () -> Long = android.os.SystemClock::elapsedRealtime,
) {
    /** 正式业务统一使用私有文件中断日志与系统 Keystore，不允许退化为内存日志。 */
    constructor(context: Context) : this(context, NativeSecretStore(context.applicationContext))

    private val appContext = context.applicationContext
    val transport = NativeHttpTransport(allowSelfSignedTls = { secretStore.allowSelfSignedTls })
    val cloudflareOAuth = CloudflareAccessOAuthManager(secretStore, transport)
    val playbackProgressReporter = PlaybackProgressReporter(appContext)
    private val _watchStateChanges = MutableSharedFlow<Pair<String, String>>(extraBufferCapacity = 16)
    /** 手动标记获服务器确认后通知媒体页面重新读取状态。 */
    val watchStateChanges = _watchStateChanges.asSharedFlow()
    private val _favoriteChanges = MutableSharedFlow<Pair<String, String>>(extraBufferCapacity = 16)
    /** 收藏状态变更获服务器确认后通知发现页与详情页同步刷新。 */
    val favoriteChanges = _favoriteChanges.asSharedFlow()
    private val _deletedMediaServerItems = MutableSharedFlow<Pair<String, String>>(extraBufferCapacity = 16)
    /** 媒体服务器条目确认删除后发射 `(server, itemId)`，供媒体库与发现页即时移除卡片。 */
    val deletedMediaServerItems = _deletedMediaServerItems.asSharedFlow()
    val playbackRouteResolver: PlaybackRouteResolver
    val json = Json { ignoreUnknownKeys = true; isLenient = true; coerceInputValues = true }

    private val sessionLock = Any()
    private var sessionGeneration = 0L
    private val loginAttemptOwner = Any()
    private var loginAttemptGeneration = 0L
    private var pendingLoginCookies: NativeCookieRequest? = null
    private val _globalSearchSession = MutableStateFlow<Any>(Any())
    /** 搜索内存上下文的匿名认证资格；同身份重新登录也会通知页面，无地址、账号或令牌。 */
    val globalSearchSession: StateFlow<Any> = _globalSearchSession.asStateFlow()

    /** 在认证锁下捕获搜索资格，用于主机回归和非 Compose 调用方。 */
    fun captureGlobalSearchSession(): Any = synchronized(sessionLock) { _globalSearchSession.value }

    /** 仅当前认证代次可回填搜索结果，用户资料水合不使现有搜索失效。 */
    fun isGlobalSearchSessionCurrent(owner: Any): Boolean = synchronized(sessionLock) {
        owner === _globalSearchSession.value
    }
    private val _session = MutableStateFlow<SessionState>(SessionState.Unconnected)
    val session: StateFlow<SessionState> = _session.asStateFlow()
    private val agentConversationSessionOwner = Any()
    private val _agentConversationSession = MutableStateFlow<AgentConversationSessionSnapshot?>(null)
    /** Agent 认证代次独立于资料水合，页面不得用地址或账号字符串替代此资格。 */
    val agentConversationSession: StateFlow<AgentConversationSessionSnapshot?> = _agentConversationSession.asStateFlow()
    private var cachedAgentConversation: Pair<AgentConversationSessionSnapshot, AgentConversationController>? = null

    /** 同一仓库当前认证代次才能接收 Agent 网络结果与界面操作。 */
    fun isAgentConversationSessionCurrent(snapshot: AgentConversationSessionSnapshot): Boolean = synchronized(sessionLock) {
        agentConversationAuth(snapshot) != null
    }

    /** 调用方持有认证锁；不把同 URL / token 的新登录误认为原代次。 */
    private fun agentConversationAuth(snapshot: AgentConversationSessionSnapshot): SessionState.Authenticated? {
        if (snapshot.owner !== agentConversationSessionOwner || snapshot.generation != sessionGeneration) return null
        return _session.value as? SessionState.Authenticated
    }

    private val notificationSyncSessionOwner = Any()
    private val _notificationSyncSession = MutableStateFlow<NotificationSyncSessionSnapshot?>(null)
    /** 通知同步的认证代次，前台、服务和 Worker 共同观察，不受头像/权限水合影响。 */
    val notificationSyncSession: StateFlow<NotificationSyncSessionSnapshot?> = _notificationSyncSession.asStateFlow()

    /** 核验通知结果仍属于当前认证代次。 */
    fun isNotificationSyncSessionCurrent(snapshot: NotificationSyncSessionSnapshot): Boolean = synchronized(sessionLock) {
        notificationSyncAuth(snapshot) != null
    }

    /** 在认证锁内提交当前通知批次，避免登出/重登与迟到结果的本地副作用交错。 */
    fun commitNotificationSyncIfCurrent(snapshot: NotificationSyncSessionSnapshot, commit: () -> Int): Int = synchronized(sessionLock) {
        if (notificationSyncAuth(snapshot) == null) 0 else commit()
    }

    /** 在会话锁内解析通知快照，仅接受本仓库当前认证代次。 */
    private fun notificationSyncAuth(snapshot: NotificationSyncSessionSnapshot): SessionState.Authenticated? {
        if (snapshot.owner !== notificationSyncSessionOwner || snapshot.generation != sessionGeneration) return null
        return _session.value as? SessionState.Authenticated
    }

    private val dashboardResourceSessionOwner = Any()
    private val _dashboardResourceSession = MutableStateFlow<DashboardResourceSessionSnapshot?>(null)
    /** 仪表盘实时指标的认证代次；资料水合不重启轮询，登出或切换登录使旧轮次失效。 */
    val dashboardResourceSession: StateFlow<DashboardResourceSessionSnapshot?> = _dashboardResourceSession.asStateFlow()

    /** 在会话锁内核验资源结果仍属于当前仓库和认证代次。 */
    fun isDashboardResourceSessionCurrent(snapshot: DashboardResourceSessionSnapshot): Boolean = synchronized(sessionLock) {
        dashboardResourceAuth(snapshot) != null
    }

    /** 调用方持有 sessionLock；允许同代资料水合，但不允许凭据或实例换代。 */
    private fun dashboardResourceAuth(snapshot: DashboardResourceSessionSnapshot): SessionState.Authenticated? {
        if (snapshot.owner !== dashboardResourceSessionOwner || snapshot.generation != sessionGeneration) return null
        return _session.value as? SessionState.Authenticated
    }

    /** 在恢复会话前创建，登出与切换实例的初始化路径也可安全使排期失效。 */
    private val subscribeAirScheduleCache = SubscribeAirScheduleCache()
    private val pluginFormSessionOwner = Any()
    private val _pluginFormSession = MutableStateFlow<PluginFormSessionSnapshot?>(null)
    /** 原生插件草稿的认证代次；用户资料水合不会重建表单或丢失输入。 */
    val pluginFormSession: StateFlow<PluginFormSessionSnapshot?> = _pluginFormSession.asStateFlow()
    private val _pluginInstalledListSync = MutableStateFlow<PluginInstalledListSyncState?>(null)
    /** 已安装插件列表的变更/读取水位；同一认证会话的页面可独立观察并静默强刷。 */
    val pluginInstalledListSync: StateFlow<PluginInstalledListSyncState?> = _pluginInstalledListSync.asStateFlow()

    /** 仅将指定插件会话的已安装列表标记为待刷新。 */
    private fun invalidateInstalledPluginListLocked(expectedSession: PluginFormSessionSnapshot?): Boolean {
        if (pluginFormAuth(expectedSession) == null) return false
        val current = _pluginInstalledListSync.value
        val state = current?.takeIf { it.session == expectedSession }
            ?: PluginInstalledListSyncState(checkNotNull(expectedSession), snapshot = cachedInstalledPlugins)
        _pluginInstalledListSync.value = state.invalidate()
        return true
    }

    /** 在会话锁内拒绝旧登录的缓存失效请求。 */
    private fun invalidateInstalledPluginListForAuthLocked(auth: SessionState.Authenticated): Boolean {
        if (_session.value !== auth) return false
        return invalidateInstalledPluginListLocked(_pluginFormSession.value)
    }

    /** 为当前插件会话领取可校验的列表读取凭据。 */
    private fun beginInstalledPluginListReadLocked(expectedSession: PluginFormSessionSnapshot): PluginInstalledListReadTicket? {
        if (pluginFormAuth(expectedSession) == null) return null
        val current = _pluginInstalledListSync.value
        val state = current?.takeIf { it.session == expectedSession }
            ?: PluginInstalledListSyncState(expectedSession)
        val (next, ticket) = state.beginRead()
        _pluginInstalledListSync.value = next
        return ticket
    }

    /** 仅接纳仍属当前会话且没有被新请求取代的列表。 */
    private fun completeInstalledPluginListReadLocked(
        ticket: PluginInstalledListReadTicket,
        parsed: List<PluginItemDto>,
    ): Boolean {
        val state = _pluginInstalledListSync.value ?: return false
        if (pluginFormAuth(ticket.session) == null || !state.accepts(ticket)) return false
        cachedInstalledPlugins = parsed
        _pluginInstalledListSync.value = state.complete(ticket, parsed)
        return true
    }

    /** 最近一次权威已安装快照；待同步和读取失败均不丢弃，展示层只读投影。 */
    fun installedPluginSnapshot(expectedSession: PluginFormSessionSnapshot?): List<PluginItemDto>? = synchronized(sessionLock) {
        if (pluginFormAuth(expectedSession) == null) return@synchronized null
        _pluginInstalledListSync.value?.takeIf { it.session == expectedSession }?.snapshot
    }


    /** 捕获加载表单的认证代次，之后不可将旧草稿绑定到另一个登录会话。 */
    fun capturePluginFormSession(): PluginFormSessionSnapshot? = synchronized(sessionLock) { _pluginFormSession.value }

    /** 核验表单仍属于当前仓库和认证代次，不按令牌文本复用旧表单。 */
    fun isPluginFormSessionCurrent(snapshot: PluginFormSessionSnapshot): Boolean = synchronized(sessionLock) {
        pluginFormAuth(snapshot) != null
    }

    /** 调用方持有 sessionLock；同代资料刷新允许使用当前认证信息。 */
    private fun pluginFormAuth(snapshot: PluginFormSessionSnapshot?): SessionState.Authenticated? {
        if (snapshot == null || snapshot.owner !== pluginFormSessionOwner || snapshot.generation != sessionGeneration) return null
        return _session.value as? SessionState.Authenticated
    }

    private val _savedServers = MutableStateFlow(secretStore.loadServers())
    val savedServers: StateFlow<List<SavedServerEntry>> = _savedServers.asStateFlow()

    private val _liteEdition = MutableStateFlow(false)
    /** 当前实例是否明确声明 Lite，旧服务沿用完整入口。 */
    val liteEdition: StateFlow<Boolean> = _liteEdition.asStateFlow()

    private val _musicEnabled = MutableStateFlow(true)
    /** 实例音乐全局开关；切服及登出时重置为兼容默认开启。 */
    val musicEnabled: StateFlow<Boolean> = _musicEnabled.asStateFlow()

    private val _resourceSearchEnabled = MutableStateFlow(true)
    /** 后端 `/api/v1/system/global/user` 下发的 `APP_RESOURCE_SEARCH_ENABLE` 状态（默认开启，登出或切服重置为 true）。 */
    val resourceSearchEnabled: StateFlow<Boolean> = _resourceSearchEnabled.asStateFlow()

    private val _appAgentEnabled = MutableStateFlow(false)
    /** APP 助手策略独立于服务端 AI 总开关，管理员入口也必须遵循。 */
    val appAgentEnabled: StateFlow<Boolean> = _appAgentEnabled.asStateFlow()

    private val siteIconCache = ConcurrentHashMap<Int, String>()
    private val siteIconNegativeCache = ConcurrentHashMap.newKeySet<Int>()
    private val mediaLogoCache = ConcurrentHashMap<String, String>()
    private val multiRatingsCache = ConcurrentHashMap<String, List<MediaRatingBadgeDto>>()
    /** 多元评分的持久化缓存：7 天内直接复用，避免每次打开详情都重新聚合。 */
    private val ratingsCachePrefsName = "mp_multi_ratings_cache_v1"
    private val ratingsCacheTtlMs = 7L * 24 * 60 * 60 * 1000
    /** 新鲜度窗口：即使来源数量偏少，短时间内也直接复用，避免每次进详情都重试慢源。 */
    private val ratingsCacheFreshMs = 6L * 60 * 60 * 1000
    /** 单个评分来源的聚合上限：避免豆瓣 / Bangumi / AniList 识别过慢把整页拖到二十秒。 */
    private val ratingSourceTimeoutMs = 9_000L

    /** 持久化评分缓存条目：分数徽标及其写入时间。 */
    private data class PersistedRatings(val badges: List<MediaRatingBadgeDto>, val savedAt: Long)

    /** 读取未过期的持久化评分缓存，过期或损坏时返回 null。 */
    private fun readPersistedRatings(cacheKey: String): PersistedRatings? {
        val raw = runCatching {
            appContext.getSharedPreferences(ratingsCachePrefsName, Context.MODE_PRIVATE)
                .getString(cacheKey, null)
        }.getOrNull() ?: return null
        val parts = raw.split('|')
        val savedAt = parts.firstOrNull()?.removePrefix("t:")?.toLongOrNull() ?: return null
        if (System.currentTimeMillis() - savedAt > ratingsCacheTtlMs) return null
        val badges = parts.drop(1).mapNotNull { seg ->
            val idx = seg.indexOf(':')
            if (idx <= 0) return@mapNotNull null
            val src = seg.substring(0, idx)
            val label = seg.substring(idx + 1)
            if (src.isBlank() || label.isBlank()) null else MediaRatingBadgeDto(src, label)
        }.takeIf { it.isNotEmpty() } ?: return null
        return PersistedRatings(badges, savedAt)
    }

    /** 计算多元评分缓存键：版本前缀让包含搜索回退的新聚合结果覆盖旧缓存。 */
    private fun multiRatingsCacheKey(item: MediaCardItem): String = buildString {
        append("v2|")
        append(canonicalMediaType(item.type)).append('|')
        append(
            item.tmdbId?.let { "tmdb:$it" }
                ?: item.imdbId?.takeIf { it.isNotBlank() }?.let { "imdb:$it" }
                ?: item.doubanId?.takeIf { it.isNotBlank() }?.let { "douban:$it" }
                ?: item.resolvedId,
        )
    }

    /**
     * 同步读取已聚合好的多元评分（只查内存与本地持久化，不发起任何网络请求）。
     * 详情页首帧直接用它铺满评分，避免先只显示 3 个再跳成 5 个。
     */
    fun cachedMultiSourceRatings(item: MediaCardItem): List<MediaRatingBadgeDto> {
        val key = multiRatingsCacheKey(item)
        multiRatingsCache[key]?.takeIf { it.isNotEmpty() }?.let { return it }
        return readPersistedRatings(key)?.badges.orEmpty()
    }

    /** 写入带时间戳的评分缓存；条目过多时整体清空，控制存储体积。 */
    private fun persistRatings(cacheKey: String, badges: List<MediaRatingBadgeDto>) {
        runCatching {
            val prefs = appContext.getSharedPreferences(ratingsCachePrefsName, Context.MODE_PRIVATE)
            if (prefs.all.size > 400) prefs.edit().clear().apply()
            val value = buildString {
                append("t:").append(System.currentTimeMillis())
                badges.forEach { append('|').append(it.source).append(':').append(it.label) }
            }
            prefs.edit().putString(cacheKey, value).apply()
        }
    }
    private val resourceRawCache = ConcurrentHashMap<String, JsonObject>()
    @Volatile
    private var resourceCookiePrimed = false
    @Volatile
    var globalImageConfig: GlobalImageConfigSnapshot = GlobalImageConfigSnapshot()
        private set
    private val _globalImageConfigVersion = MutableStateFlow(0L)
    /** 全局图片缓存开关或图源域名配置发生变化时递增，供首屏页面重新解析图片地址。 */
    val globalImageConfigVersion: StateFlow<Long> = _globalImageConfigVersion.asStateFlow()

    /** 带认证代次与时间戳的短效会话内存缓存。 */
    private data class TimedSessionCache<T>(
        val generation: Long,
        val value: T,
        val fetchedAtMs: Long,
    )

    private var profileFreshGeneration: Long = -1L
    private var cachedAgentPolicy: TimedSessionCache<AgentGlobalPolicyDto>? = null
    private var inFlightAgentPolicy: Pair<Long, CompletableDeferred<AgentGlobalPolicyDto?>>? = null
    private var cachedDiscoveryServers: TimedSessionCache<List<Pair<String, String>>>? = null
    private var inFlightDiscoveryServers: Pair<Long, CompletableDeferred<List<Pair<String, String>>>>? = null
    private var cachedActiveMediaServerClients: TimedSessionCache<List<MediaServerClientDto>>? = null
    private var cachedMediaServers: TimedSessionCache<List<ServiceConfigDto>>? = null
    private var inFlightMediaServers: Pair<Long, CompletableDeferred<List<ServiceConfigDto>>>? = null

    /** 将较重的 JSON 解析、URL 编码与模型映射切换到默认计算线程，避免阻塞 Compose 主线程。 */
    private suspend inline fun <T> parseOnDefault(crossinline block: () -> T): T =
        withContext(Dispatchers.Default) { block() }

    /** 清空媒体服务器发现与配置缓存（在登出、切服或修改媒体服务器/账号绑定后调用）。 */
    private fun invalidateMediaServerDiscoveryCache() = synchronized(sessionLock) {
        cachedDiscoveryServers = null
        inFlightDiscoveryServers = null
        cachedActiveMediaServerClients = null
        cachedMediaServers = null
        inFlightMediaServers = null
    }

    /** 发现页、探索页、订阅页、工作台与仪表盘的内存会话缓存（切 Tab 与详情返回时零重拉、保留滚动位置）。 */
    @Volatile
    var cachedDiscover: DiscoverSessionSnapshot? = null
    val cachedExplore = ConcurrentHashMap<String, ExploreSessionSnapshot>()
    @Volatile
    var cachedSubscriptions: List<SubscribeItemDto>? = null
    /** 订阅列表最近一次成功读取服务器数据的时刻（毫秒），用于判断切回 Tab 时是否需要静默重拉。 */
    @Volatile
    var cachedSubscriptionsAtMs: Long = 0L
        private set
    @Volatile
    var cachedDashboard: DashboardSessionSnapshot? = null
    @Volatile
    var cachedWorkspace: WorkspaceSessionSnapshot? = null
    @Volatile
    var cachedSettingsSummary: SettingsSummarySnapshot? = null
    @Volatile
    var cachedInstalledPlugins: List<PluginItemDto>? = null
    @Volatile
    var cachedMarketPlugins: List<PluginItemDto>? = null
    @Volatile
    private var legacyPluginMarketSession: SessionState.Authenticated? = null

    /** 清空当前会话内存数据缓存（在登出、切换实例或遗忘实例时调用）。 */
    fun clearSessionCaches() {
        subscribeAirScheduleCache.invalidate()
        contentScopeKey?.let(ContentInvalidationTracker::clear)
        cachedDiscover = null
        cachedExplore.clear()
        invalidateSubscriptionCache()
        cachedDashboard = null
        cachedWorkspace = null
        cachedSettingsSummary = null
        cachedInstalledPlugins = null
        cachedMarketPlugins = null
        legacyPluginMarketSession = null
        siteIconCache.clear()
        siteIconNegativeCache.clear()
        mediaLogoCache.clear()
        multiRatingsCache.clear()
        runCatching {
            appContext.getSharedPreferences(ratingsCachePrefsName, Context.MODE_PRIVATE).edit().clear().apply()
        }
        resourceRawCache.clear()
        synchronized(sessionLock) {
            profileFreshGeneration = -1L
            cachedAgentPolicy = null
            inFlightAgentPolicy = null
            cachedDiscoveryServers = null
            inFlightDiscoveryServers = null
            cachedActiveMediaServerClients = null
            cachedMediaServers = null
            inFlightMediaServers = null
        }
        _resourceSearchEnabled.value = true
        _liteEdition.value = false
        _appAgentEnabled.value = false
        _musicEnabled.value = true
    }

    /**
     * 当前「实例 + 账号」对应的内容失效作用域键；未登录时为 null。
     * 与服务端通知水位使用同一作用域，避免多实例互相触发刷新。
     */
    val contentScopeKey: String?
        get() = (_session.value as? SessionState.Authenticated)?.let {
            ContentInvalidationTracker.scopeKey(it.serverUrl, it.identity.name)
        }

    /** 服务端通知驱动的内容失效信号（页面处于前台时可立即静默刷新）。 */
    val contentInvalidationEvents get() = ContentInvalidationTracker.invalidationSignals

    /**
     * 读取当前会话中该页面尚未处理的失效域，并推进页面自己的游标（不会替其他页面消费信号）。
     *
     * @param consumerId 页面级稳定标识，如 `discover`、`media-library`、`subscriptions`。
     */
    fun consumeContentInvalidations(
        consumerId: String,
        requested: Set<InvalidatedContentKind>,
    ): Set<InvalidatedContentKind> = contentScopeKey?.let {
        ContentInvalidationTracker.consume(it, consumerId, requested)
    }.orEmpty()

    /** 丢弃订阅内存缓存及其新鲜度（订阅增删改后立即调用，确保下次进入页面重拉）。 */
    fun invalidateSubscriptionCache() {
        cachedSubscriptions = null
        cachedSubscriptionsAtMs = 0L
    }

    init {
        transport.cfAccessTokenProvider = { requestUrl ->
            cloudflareOAuth.accessTokenForUrl(requestUrl)
        }
        transport.authFailureHandlerProvider = ::captureAuthFailureHandler
        // 仓库未激活实例时禁用 Cookie；独立传输测试的无实例模式不能成为业务默认资格。
        transport.replaceCookieSession(null, null)
        playbackRouteResolver = PlaybackRouteResolver(appContext) { playbackProgressReporter.flushLibrary(this) }
        restoreSessionIfPossible()
    }

    /** 使用不可变用户 ID 隔离播放桶；恢复会话时可从已验证令牌的 sub 读取，未知身份不补报。 */
    fun playbackStorageKey(auth: SessionState.Authenticated): String? = runCatching {
        val accountID = if (auth.identity.id > 0) auth.identity.id.toString() else {
            val claims = String(java.util.Base64.getUrlDecoder().decode(auth.token.split('.')[1]), Charsets.UTF_8)
            json.parseToJsonElement(claims).asObj()?.str("sub") ?: return null
        }
        PlaybackQueueScope.storageKey(auth.serverUrl, accountID)
    }.getOrNull()

    /** 序列化会话替换并递增代次，包含同实例重新登录，旧请求不得注销新代次。 */
    private fun setSession(
        next: SessionState,
        advancesGeneration: Boolean = true,
        invalidatesLoginAttempt: Boolean = true,
    ) = synchronized(sessionLock) {
        if (advancesGeneration) {
            if (invalidatesLoginAttempt) {
                loginAttemptGeneration++
                pendingLoginCookies?.revoke()
                pendingLoginCookies = null
            }
            sessionGeneration++
            profileFreshGeneration = -1L
            cachedAgentPolicy = null
            inFlightAgentPolicy = null
            cachedDiscoveryServers = null
            inFlightDiscoveryServers = null
            cachedActiveMediaServerClients = null
            cachedMediaServers = null
            inFlightMediaServers = null
            siteIconCache.clear()
            siteIconNegativeCache.clear()
            // 这里只排队撤销，不在认证锁内跨调度器等待；固定 service 资格立即失效。
            cachedAgentConversation?.second?.revokeScope()
            cachedAgentConversation = null
            _globalSearchSession.value = Any()
            _pluginInstalledListSync.value = null
            cachedInstalledPlugins = null
            cachedMarketPlugins = null
            legacyPluginMarketSession = null
            val serverUrl = when (next) {
                is SessionState.Authenticated -> next.serverUrl
                is SessionState.NeedsLogin -> next.serverUrl
                SessionState.Unconnected -> null
            }
            transport.replaceCookieSession(serverUrl, (next as? SessionState.Authenticated)?.token)
        }
        _session.value = next
        if (next is SessionState.Authenticated) {
            NativeWidgetSessionStore.activateSession(appContext, next)
            playbackProgressReporter.flushLibrary(this)
        } else {
            NativeWidgetSessionStore.deactivateSession(appContext)
        }
        _agentConversationSession.value = if (next is SessionState.Authenticated) {
            _agentConversationSession.value?.takeIf { !advancesGeneration }
                ?: AgentConversationSessionSnapshot(agentConversationSessionOwner, sessionGeneration, UUID.randomUUID().toString())
        } else null
        _notificationSyncSession.value = if (next is SessionState.Authenticated) {
            _notificationSyncSession.value?.takeIf { !advancesGeneration }
                ?: NotificationSyncSessionSnapshot(notificationSyncSessionOwner, sessionGeneration)
        } else null
        _dashboardResourceSession.value = if (next is SessionState.Authenticated) {
            _dashboardResourceSession.value?.takeIf { !advancesGeneration }
                ?: DashboardResourceSessionSnapshot(dashboardResourceSessionOwner, sessionGeneration)
        } else null
        _pluginFormSession.value = if (next is SessionState.Authenticated) {
            PluginFormSessionSnapshot(pluginFormSessionOwner, sessionGeneration)
        } else null
    }

    /** 提交按钮同步捕获尝试；新认证同时撤销密码、OTP 和两种通行密钥的旧尝试。 */
    fun beginLoginAttempt(serverUrl: String): LoginAttemptSnapshot = synchronized(sessionLock) {
        loginAttemptGeneration++
        pendingLoginCookies?.revoke()
        val normalized = RustCoreBridge.normalizeAddress(serverUrl).getOrNull()
        val cookies = transport.beginLoginCookieRequest(normalized ?: serverUrl)
        pendingLoginCookies = cookies
        LoginAttemptSnapshot(loginAttemptOwner, loginAttemptGeneration, normalized ?: serverUrl,
            secretStore.keepLogin, normalized != null && secretStore.remembersCredentials(normalized), cookies)
    }

    /** 仅撤销本页面持有的尝试，不影响后来页面或另一实例开始的新尝试。 */
    fun cancelLoginAttempt(attempt: LoginAttemptSnapshot) = synchronized(sessionLock) {
        if (isLoginAttemptCurrent(attempt)) {
            loginAttemptGeneration++
            attempt.cookies.revoke()
            if (pendingLoginCookies === attempt.cookies) pendingLoginCookies = null
        }
    }

    /** 页面显示结果和跳转前再次核验；成功激活会话本身不会作废此凭证。 */
    fun isLoginAttemptCurrent(attempt: LoginAttemptSnapshot): Boolean = synchronized(sessionLock) {
        attempt.owner === loginAttemptOwner && attempt.generation == loginAttemptGeneration
    }

    /** 每个异步边界同时核验协程取消与逻辑归属，旧请求的失败也不可回到新页面。 */
    private suspend fun ensureLoginAttempt(attempt: LoginAttemptSnapshot) {
        currentCoroutineContext().ensureActive()
        if (!isLoginAttemptCurrent(attempt)) throw LoginAttemptExpiredException()
    }

    /** 保留真正的协程取消，只有仓库主动撤销的旧尝试转为无提示结果。 */
    private suspend inline fun runLoginAttempt(attempt: LoginAttemptSnapshot, serverUrl: String, block: () -> LoginOutcome): LoginOutcome = try {
        ensureLoginAttempt(attempt)
        if (RustCoreBridge.normalizeAddress(serverUrl).getOrDefault(serverUrl) != attempt.serverUrl) throw LoginAttemptExpiredException()
        block()
    } catch (error: LoginAttemptExpiredException) {
        currentCoroutineContext().ensureActive()
        LoginOutcome.Failure("", canceled = true)
    } finally {
        synchronized(sessionLock) {
            // 拒绝错仓库或错实例调用不应撤销原提交者仍可使用的认证事务。
            if (attempt.owner === loginAttemptOwner &&
                RustCoreBridge.normalizeAddress(serverUrl).getOrDefault(serverUrl) == attempt.serverUrl
            ) {
                attempt.cookies.revoke()
                if (pendingLoginCookies === attempt.cookies) pendingLoginCookies = null
            }
        }
    }

    /** 捕获普通网络异常并在成功、失败两条返回路径核对归属，绝不吞掉取消异常。 */
    private suspend inline fun <T> loginStep(attempt: LoginAttemptSnapshot, block: () -> T): Result<T> {
        ensureLoginAttempt(attempt)
        val result = try { Result.success(block()) } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) { Result.failure(error) }
        ensureLoginAttempt(attempt)
        return result
    }

    /** 在请求发出前捕获实例、令牌和会话代次，响应只可使原始会话失效。 */
    private fun captureAuthFailureHandler(url: String, token: String): (() -> Unit)? = synchronized(sessionLock) {
        val auth = _session.value as? SessionState.Authenticated ?: return@synchronized null
        if (auth.token != token || !RustCoreBridge.containsUrl(auth.serverUrl, url)) return@synchronized null
        val generation = sessionGeneration
        val handler: () -> Unit = {
            synchronized(sessionLock) {
                if (generation == sessionGeneration) logout("登录状态已过期，请重新登录")
            }
        }
        handler
    }

    /** 与原认证对象在同一锁内固定 Cookie 资格，拒绝同 URL / Token 的新登录冒充旧请求。 */
    private fun captureRequestCookies(auth: SessionState.Authenticated): NativeCookieRequest = synchronized(sessionLock) {
        if (_session.value !== auth) NativeCookieRequest.NONE
        else transport.captureCookieRequest(auth.serverUrl, auth.token)
    }

    /** 登录 Cookie 只归当前认证事务；成功才移交，取消后不重绑活动会话。 */
    private fun captureLoginCookies(attempt: LoginAttemptSnapshot, url: String): NativeCookieRequest =
        synchronized(sessionLock) {
            if (!isLoginAttemptCurrent(attempt)) NativeCookieRequest.NONE
            else transport.refreshLoginCookieRequest(attempt.cookies, url)
        }

    /** 从 JWT Payload 提取签发时的 `level`（用于重启恢复与 `/user/current` 未返回该字段时回退）。 */
    private fun parseJwtLevel(token: String): Int? {
        val parts = token.split('.')
        if (parts.size != 3) return null
        return runCatching {
            val payload = parts[1].replace('-', '+').replace('_', '/')
            val padded = payload + "=".repeat((4 - payload.length % 4) % 4)
            val decoded = android.util.Base64.decode(padded, android.util.Base64.DEFAULT)
            val obj = json.parseToJsonElement(String(decoded, Charsets.UTF_8)).asObj()
            obj?.int("level")?.takeIf { it >= 0 }
        }.getOrNull()
    }

    /** 启动时尝试恢复上次已连接的实例与有效会话；若 JWT 已过期则安全退回登录页。 */
    private fun restoreSessionIfPossible() {
        val activeUrl = secretStore.activeServerUrl() ?: return
        globalImageConfig = secretStore.loadGlobalImageConfig(activeUrl) ?: GlobalImageConfigSnapshot()
        val token = secretStore.loadToken(activeUrl)
        if (!token.isNullOrBlank() && secretStore.keepLogin) {
            val claims = RustCoreBridge.decodeJwt(token)
            if (!claims.isExpired) {
                val perms = RustCoreBridge.evaluatePermissions("{}", claims.superUser)
                setSession(SessionState.Authenticated(
                    serverUrl = activeUrl,
                    token = token,
                    identity = UserIdentity(
                        name = claims.userName ?: "admin",
                        isSuperuser = claims.superUser,
                        level = parseJwtLevel(token) ?: 1,
                    ),
                    permissions = perms,
                ))
                return
            } else {
                secretStore.clearToken(activeUrl)
                NativeWidgetSessionStore.clearPrivateData(appContext)
            }
        }
        val notice = secretStore.authenticationRecoveryNotice ?: if (secretStore.discardedLegacySecrets) {
            "安全存储已升级，请重新登录；如需记住账号密码，请确认该实例的记忆选项。"
        } else null
        setSession(SessionState.NeedsLogin(activeUrl, notice))
    }

    /**
     * 恢复会话后并发刷新全局图片配置、短效资源 Cookie、全局用户策略与 `/user/current`（拿真实头像与权限）。
     *
     * @param skipFreshProfile 为 true 且当前会话刚经交互式登录拉取过用户资料时，跳过重复的 `/user/current` 请求。
     */
    suspend fun hydrateAuthenticatedSession(skipFreshProfile: Boolean = false) {
        val (auth, generation, shouldFetchProfile) = synchronized(sessionLock) {
            val current = _session.value as? SessionState.Authenticated ?: return
            val skipProfile = skipFreshProfile && profileFreshGeneration == sessionGeneration
            Triple(current, sessionGeneration, !skipProfile)
        }
        coroutineScope {
            val imageJob = async { refreshGlobalImageSettings(auth.serverUrl, expectedSession = auth) }
            val cookieJob = async { primeResourceCookie(auth) }
            val policyJob = async { fetchGlobalAgentPolicy(expectedSession = auth, allowCache = false) }
            val profileJob = if (shouldFetchProfile) {
                async {
                    val meResp = authedRequest(listOf("user", "current"), expectedSession = auth, cancellable = true).getOrNull()
                        ?: return@async
                    if (meResp.status !in 200..299) return@async
                    val parsed = parseOnDefault {
                        val dataObj = extractObject(meResp.body) ?: return@parseOnDefault null
                        val isSu = dataObj.bool("is_superuser") ?: auth.identity.isSuperuser
                        val refreshed = auth.identity.copy(
                            id = dataObj.int("id") ?: auth.identity.id,
                            name = dataObj.str("name") ?: auth.identity.name,
                            email = dataObj.str("email") ?: auth.identity.email,
                            isSuperuser = isSu,
                            isActive = dataObj.bool("is_active") ?: true,
                            isOtp = dataObj.bool("is_otp") ?: false,
                            level = dataObj.int("level") ?: parseJwtLevel(auth.token) ?: auth.identity.level,
                            avatar = dataObj.str("avatar") ?: auth.identity.avatar,
                            permissions = dataObj["permissions"].asObj().orEmpty(),
                        )
                        val perms = RustCoreBridge.evaluatePermissions(
                            dataObj["permissions"]?.toString() ?: "{}",
                            isSu,
                        )
                        refreshed to perms
                    } ?: return@async
                    synchronized(sessionLock) {
                        // 只刷新发起 hydration 的会话，旧响应不能重新装回已切走的实例。
                        if (sessionGeneration == generation && _session.value === auth) {
                            profileFreshGeneration = generation
                            setSession(auth.copy(identity = parsed.first, permissions = parsed.second), advancesGeneration = false)
                        }
                    }
                }
            } else null
            imageJob.await()
            cookieJob.await()
            policyJob.await()
            profileJob?.await()
        }
    }

    /** 触发 `/api/v1/media/source` 换取 MoviePilot 短效同源资源 Cookie（与 iOS `APIClient` 一致），支持 401 强制续签。 */
    suspend fun primeResourceCookie(
        expectedSession: SessionState.Authenticated? = null,
        forceRefresh: Boolean = false,
    ) {
        val (generation, auth) = synchronized(sessionLock) {
            val current = _session.value as? SessionState.Authenticated ?: return
            if ((!forceRefresh && resourceCookiePrimed) || (expectedSession != null && expectedSession !== current)) return
            if (forceRefresh) resourceCookiePrimed = false
            sessionGeneration to current
        }
        val resp = authedRequest(listOf("media", "source"), expectedSession = auth, cancellable = true).getOrNull()
        currentCoroutineContext().ensureActive()
        synchronized(sessionLock) {
            if (generation == sessionGeneration && resp != null && resp.status in 200..299) resourceCookiePrimed = true
        }
    }

    /** 校验并耐久保存服务地址；持久化成功后、替换会话前执行调用方的旧实例收尾。 */
    fun connectServer(rawUrl: String, beforeActivate: () -> Unit = {}): Result<String> {
        synchronized(sessionLock) {
            val normalized = RustCoreBridge.normalizeAddress(rawUrl)
                .getOrElse { return Result.failure(it) }
            val hostTitle = normalized.substringAfter("://").substringBefore("/").substringBefore(":")
            if (!NativeWidgetSessionStore.deactivateSession(appContext)) {
                return Result.failure(IOException("桌面私有数据未能安全撤销，请重试"))
            }
            val saved = secretStore.saveAndActivateServer(
                SavedServerEntry(
                    id = NativeSecretStore.instanceId(normalized),
                    name = hostTitle.ifBlank { normalized },
                    url = normalized,
                    lastUsedEpochMs = System.currentTimeMillis(),
                ),
            )
            if (!saved) {
                return Result.failure(IOException(secretStore.authenticationRecoveryNotice ?: "本机服务配置未能保存，请重试"))
            }
            beforeActivate()
            NativeWidgetSessionStore.clearPrivateData(appContext)
            _savedServers.value = secretStore.loadServers()
            clearSessionCaches()
            setSession(SessionState.NeedsLogin(normalized))
            return Result.success(normalized)
        }
    }

    /** 先耐久保存目标地址，再完成旧实例收尾并激活所选服务。 */
    fun selectSavedServer(entry: SavedServerEntry, beforeActivate: () -> Unit = {}): Boolean {
        synchronized(sessionLock) {
            if (!NativeWidgetSessionStore.deactivateSession(appContext)) return false
            if (!secretStore.setActiveServerUrl(entry.url)) return false
            beforeActivate()
            NativeWidgetSessionStore.clearPrivateData(appContext)
            val prevImgCfg = globalImageConfig
            globalImageConfig = secretStore.loadGlobalImageConfig(entry.url) ?: GlobalImageConfigSnapshot()
            if (globalImageConfig != prevImgCfg) {
                _globalImageConfigVersion.value = _globalImageConfigVersion.value + 1L
            }
            resourceCookiePrimed = false
            clearSessionCaches()
            val existingToken = secretStore.loadToken(entry.url)
            if (!existingToken.isNullOrBlank() && !RustCoreBridge.decodeJwt(existingToken).isExpired) {
                val claims = RustCoreBridge.decodeJwt(existingToken)
                setSession(SessionState.Authenticated(
                    serverUrl = entry.url,
                    token = existingToken,
                    identity = UserIdentity(
                        name = entry.username.ifBlank { claims.userName ?: "admin" },
                        isSuperuser = claims.superUser,
                        level = parseJwtLevel(existingToken) ?: 1,
                    ),
                    permissions = RustCoreBridge.evaluatePermissions("{}", claims.superUser),
                ))
            } else {
                setSession(SessionState.NeedsLogin(entry.url))
            }
            return true
        }
    }

    /** 返回实例连接页并废弃前一会话的失效回调。 */
    fun openServerConnection() {
        synchronized(sessionLock) {
            NativeWidgetSessionStore.clearPrivateData(appContext)
            _resourceSearchEnabled.value = true
            _liteEdition.value = false
            _appAgentEnabled.value = false
            _musicEnabled.value = true
            setSession(SessionState.Unconnected)
        }
    }

    /** 先持久清除实例，再撤销内存会话；失败时保留目录、会话和 Cloudflare 缓存供重试。 */
    fun forgetServer(url: String): Boolean {
        synchronized(sessionLock) {
            val identity = RustCoreBridge.normalizeAddress(url).getOrNull() ?: return false
            val current = when (val state = _session.value) {
                is SessionState.Authenticated -> state.serverUrl
                is SessionState.NeedsLogin -> state.serverUrl
                SessionState.Unconnected -> null
            }
            val forgetsCurrent = current?.let { RustCoreBridge.normalizeAddress(it).getOrNull() == identity } ?: false
            if (forgetsCurrent && !NativeWidgetSessionStore.deactivateSession(appContext)) return false
            if (!runCatching { secretStore.forgetServer(identity) }.getOrDefault(false)) return false
            cloudflareOAuth.clearSession(identity)
            _savedServers.value = secretStore.loadServers()
            if (forgetsCurrent) {
                transport.clearCookies()
                clearSessionCaches()
                NativeWidgetSessionStore.clearPrivateData(appContext)
                setSession(SessionState.Unconnected)
            }
            return true
        }
    }

    /** 密码登录前去除复制口令的分组空白并校验六位数字；每次提交仅发起一次认证请求。 */
    suspend fun login(
        serverUrl: String,
        username: String,
        password: String,
        otpPassword: String = "",
        attempt: LoginAttemptSnapshot = beginLoginAttempt(serverUrl),
    ): LoginOutcome {
        return runLoginAttempt(attempt, serverUrl) {
            val url = runCatching {
                RustCoreBridge.buildEndpointUrl(serverUrl, listOf("login", "access-token"))
            }.getOrElse { return LoginOutcome.Failure("服务地址无效：${it.message}") }

            // 验证器可能复制为「012 345」或使用不换行空格；保留前导零，不截断或丢弃非空白字符。
            val otp = otpPassword.filterNot { it.isWhitespace() }
            if (otp.isNotEmpty() && (otp.length != 6 || otp.any { it !in '0'..'9' })) {
                return LoginOutcome.Failure("请输入 6 位数字动态验证码")
            }
            val form = buildString {
                append("username=").append(URLEncoder.encode(username.trim(), "UTF-8"))
                append("&password=").append(URLEncoder.encode(password, "UTF-8"))
                append("&otp_password=").append(URLEncoder.encode(otp, "UTF-8"))
            }
            loginStep(attempt) { cloudflareOAuth.refreshIfNeeded(serverUrl) }.getOrThrow()
            val resp = loginStep(attempt) {
                transport.execute(
                    cancellable = true,
                    url = url,
                    method = "POST",
                    body = form,
                    contentType = "application/x-www-form-urlencoded",
                    cookieRequest = captureLoginCookies(attempt, url),
                )
            }.getOrElse { return LoginOutcome.Failure("无法连接到服务：${it.message ?: "网络异常"}") }

            val cfChallenge = RustCoreBridge.detectCloudflareChallenge(resp.status, resp.headers, resp.body, url)
            if (cfChallenge.isChallenge) {
                return LoginOutcome.Failure("检测到 Cloudflare Access 网关拦截，请先点击下方「通过 Cloudflare Access 认证」")
            }

            val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
            if (resp.status == 401) {
                val mfa = root?.get("data").asObj()?.get("mfa_methods").asArr()
                if (mfa != null && mfa.isNotEmpty()) {
                    return LoginOutcome.OtpRequired("该账号已启用动态口令（OTP），请输入 6 位验证码")
                }
                val msg = root?.str("detail") ?: root?.str("message") ?: "用户名、密码或验证码错误"
                // 后端也用密码错误表示 OTP 校验失败，不能让已提交口令的用户误以为只需修改密码。
                if (otp.isNotEmpty() && msg == "用户名或密码错误") {
                    return LoginOutcome.Failure("用户名、密码或动态验证码错误，请使用最新验证码重试")
                }
                return LoginOutcome.Failure(msg)
            }
            if (resp.status !in 200..299 || root == null) {
                return LoginOutcome.Failure("登录失败（HTTP ${resp.status}）")
            }

            val token = root.str("access_token") ?: root["data"].asObj()?.str("access_token")
            if (token.isNullOrBlank()) {
                return LoginOutcome.Failure("服务端未返回有效访问令牌")
            }

            val superUser = root.bool("super_user") ?: false
            val userName = root.str("user_name") ?: username.trim()
            val userLevel = root.int("level") ?: root["data"].asObj()?.int("level") ?: 1
            val avatar = root.str("avatar")
            val permsJson = root["permissions"]?.toString() ?: "{}"

            val identityResp = loginStep(attempt) {
                val meUrl = RustCoreBridge.buildEndpointUrl(serverUrl, listOf("user", "current"))
                transport.execute(cancellable = true, url = meUrl, method = "GET", token = token,
                    authFailureHandlerOverride = {}, cookieRequest = captureLoginCookies(attempt, meUrl))
            }.getOrNull()

            if (identityResp != null && RustCoreBridge.classifyAuthStatus(identityResp.status, identityResp.body) == "logout") {
                return LoginOutcome.Failure("无法确认当前实例账号身份，请重新登录。")
            }

            var identity = UserIdentity(name = userName, isSuperuser = superUser, level = userLevel, avatar = avatar,
                permissions = (root["permissions"].asObj()).orEmpty())
            var permissions = RustCoreBridge.evaluatePermissions(permsJson, superUser)

            if (identityResp != null && identityResp.status == 200) {
                val dataObj = extractObject(identityResp.body)
                if (dataObj != null) {
                    val isSu = dataObj.bool("is_superuser") ?: superUser
                    identity = UserIdentity(
                        id = dataObj.int("id") ?: 0,
                        name = dataObj.str("name") ?: userName,
                        email = dataObj.str("email") ?: "",
                        isSuperuser = isSu,
                        isActive = dataObj.bool("is_active") ?: true,
                        isOtp = dataObj.bool("is_otp") ?: false,
                        level = dataObj.int("level") ?: userLevel,
                        avatar = dataObj.str("avatar") ?: avatar,
                        permissions = dataObj["permissions"].asObj() ?: identity.permissions,
                    )
                    permissions = RustCoreBridge.evaluatePermissions(
                        dataObj["permissions"]?.toString() ?: permsJson,
                        isSu,
                    )
                }
            }

            ensureLoginAttempt(attempt)
            val commitContext = currentCoroutineContext()
            synchronized(sessionLock) {
                commitContext.ensureActive()
                if (!isLoginAttemptCurrent(attempt)) return LoginOutcome.Failure("", canceled = true)
                if (!persistLoginSecretsLocked(attempt, token, identity, username.trim() to password) { commitContext.ensureActive() }) {
                    return LoginOutcome.Failure(secretStore.authenticationRecoveryNotice ?: "保存登录状态失败，请重试")
                }
                commitLoginSessionLocked(
                    serverUrl = serverUrl,
                    token = token,
                    identity = identity,
                    permissions = permissions,
                    loginCookies = attempt.cookies,
                    profileFresh = identityResp != null && identityResp.status in 200..299,
                )
            }
            return LoginOutcome.Success(identity)
        }
    }

    /** 探测目标实例是否已启用系统通行密钥认证（`GET /api/v1/auth/providers`）。 */
    suspend fun probePasskeyEnabled(serverUrl: String): Boolean {
        val cleanUrl = RustCoreBridge.normalizeAddress(serverUrl).getOrNull() ?: return false
        val generation = synchronized(sessionLock) { sessionGeneration }
        cloudflareOAuth.refreshIfNeeded(cleanUrl)
        val cookieRequest = synchronized(sessionLock) {
            if (sessionGeneration != generation) return false
            transport.captureCookieRequest(cleanUrl, null)
        }
        val url = runCatching {
            RustCoreBridge.buildEndpointUrl(cleanUrl, listOf("auth", "providers"))
        }.getOrNull() ?: return false
        val resp = runCatching {
            transport.execute(cancellable = true, url = url, method = "GET", token = null, cookieRequest = cookieRequest)
        }.getOrNull() ?: return false
        if (resp.status != 200 || resp.body.isBlank()) return false
        return RustCoreBridge.parsePasskeyProviderEnabled(resp.body)
    }

    /** 探测当前实例是否已配置 Android 固定 RP 原生凭据；旧实例或网关拦截只隐藏入口。 */
    suspend fun probeNativePasskeyEnabled(serverUrl: String): Boolean {
        val cleanUrl = RustCoreBridge.normalizeAddress(serverUrl).getOrNull() ?: return false
        val generation = synchronized(sessionLock) { sessionGeneration }
        cloudflareOAuth.refreshIfNeeded(cleanUrl)
        val cookieRequest = synchronized(sessionLock) {
            if (sessionGeneration != generation) return false
            transport.captureCookieRequest(cleanUrl, null)
        }
        val url = runCatching {
            RustCoreBridge.buildEndpointUrl(
                cleanUrl,
                listOf("mfa", "passkey", "native", "status"),
                listOf("platform" to "android", "instance_url" to cleanUrl),
            )
        }.getOrNull() ?: return false
        val resp = runCatching { transport.execute(cancellable = true, url = url, method = "GET", token = null,
            cookieRequest = cookieRequest) }.getOrNull()
            ?: return false
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
            ?: return false
        val data = root["data"].asObj() ?: return false
        return resp.status == 200 && root.bool("success") == true
            && data.bool("available") == true && data.bool("enabled") == true
    }

    /** 使用应用内系统认证窗口完成 `moviepilot.passkey` v1 通行密钥认证并激活实例会话。 */
    suspend fun loginWithPasskey(
        serverUrl: String,
        username: String = "",
        attempt: LoginAttemptSnapshot = beginLoginAttempt(serverUrl),
        launchBrowser: (authorizeUrl: String) -> Unit,
    ): LoginOutcome {
        return runLoginAttempt(attempt, serverUrl) {
            val cleanUrl = RustCoreBridge.normalizeAddress(serverUrl).getOrElse {
                return LoginOutcome.Failure("服务地址无效：${it.message}")
            }
            if (!RustCoreBridge.isPasskeySecureOrigin(cleanUrl)) {
                return LoginOutcome.Failure("当前连接或系统不支持通行密钥，请使用 HTTPS 地址和支持的系统。")
            }
            loginStep(attempt) { cloudflareOAuth.refreshIfNeeded(cleanUrl) }.getOrThrow()

            val markerUrl = "${cleanUrl.trimEnd('/')}/native-passkey.json"
            val markerResp = loginStep(attempt) {
                transport.execute(cancellable = true, url = markerUrl, method = "GET", token = null,
                    cookieRequest = captureLoginCookies(attempt, markerUrl))
            }.getOrElse {
                return LoginOutcome.Failure("无法连接到服务：${it.message ?: "网络异常"}")
            }
            if (RustCoreBridge.detectCloudflareChallenge(markerResp.status, markerResp.headers, markerResp.body, markerUrl).isChallenge) {
                return LoginOutcome.Failure("检测到 Cloudflare Access 网关拦截，请先完成 Cloudflare Access 认证")
            }
            if (markerResp.status != 200 || !RustCoreBridge.supportsPasskeyFrontendMarker(markerResp.body)) {
                return LoginOutcome.Failure("请更新实例的前端资源后，再使用 App 通行密钥登录。")
            }

            val startUrl = runCatching {
                RustCoreBridge.buildEndpointUrl(cleanUrl, listOf("mfa", "passkey", "authenticate", "start"))
            }.getOrElse {
                return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。")
            }
            val trimmedUser = username.trim()
            val startBodyJson = if (trimmedUser.isNotEmpty()) {
                buildJsonObject { put("username", trimmedUser) }.toString()
            } else {
                "{}"
            }
            val startResp = loginStep(attempt) {
                transport.execute(
                    cancellable = true,
                    url = startUrl,
                    method = "POST",
                    body = startBodyJson,
                    contentType = "application/json",
                    cookieRequest = captureLoginCookies(attempt, startUrl),
                )
            }.getOrElse {
                return LoginOutcome.Failure("无法连接到服务：${it.message ?: "网络异常"}")
            }
            if (RustCoreBridge.detectCloudflareChallenge(startResp.status, startResp.headers, startResp.body, startUrl).isChallenge) {
                return LoginOutcome.Failure("检测到 Cloudflare Access 网关拦截，请先完成 Cloudflare Access 认证")
            }
            if (startResp.status !in 200..299) {
                return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。")
            }

            val stateHex = PasskeyAuthManager.generateStateHex32()
            val prepared = RustCoreBridge.preparePasskeyRequest(startResp.body, cleanUrl, stateHex).getOrElse { err ->
                val msg = when (err.message) {
                    "unsupported" -> "当前连接或系统不支持通行密钥，请使用 HTTPS 地址和支持的系统。"
                    "invalid" -> "通行密钥验证结果无效，请重新尝试。"
                    else -> "未能完成通行密钥验证，请重新尝试。"
                }
                return LoginOutcome.Failure(msg)
            }

            val callbackUri = PasskeyAuthManager.awaitBrowserCallback(
                authorizeUrl = prepared.authorizationUrl,
                timeoutSecs = prepared.timeoutSecs,
                launchBrowser = launchBrowser,
            ).also { ensureLoginAttempt(attempt) }.getOrElse { err ->
                if (err is CancellationException) throw err
                if (err is PasskeyCanceledException || err.message == "canceled") {
                    return LoginOutcome.Failure("", canceled = true)
                }
                val msg = when (err) {
                    is PasskeyBrowserUnavailableException -> "当前设备没有可用的应用内认证浏览器，请安装或启用支持的浏览器后重试。"
                    else -> if (err.message == "expired") {
                        "通行密钥验证已过期，请重新尝试。"
                    } else {
                        "未能完成通行密钥验证，请重新尝试。"
                    }
                }
                return LoginOutcome.Failure(msg)
            }

            val verified = RustCoreBridge.verifyPasskeyCallback(
                callbackUrl = callbackUri,
                serverUrl = cleanUrl,
                expectedState = prepared.state,
                expectedChallenge = prepared.challenge,
                transactionToken = prepared.transactionToken,
            )
            if (!verified.ok || verified.finishBodyJson.isNullOrBlank()) {
                if (verified.errorCode == "canceled") {
                    return LoginOutcome.Failure("", canceled = true)
                }
                return LoginOutcome.Failure(verified.errorMessageZh ?: "未能完成通行密钥验证，请重新尝试。")
            }

            val finishUrl = runCatching {
                RustCoreBridge.buildEndpointUrl(cleanUrl, listOf("mfa", "passkey", "authenticate", "finish"))
            }.getOrElse {
                return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。")
            }
            val finishResp = loginStep(attempt) {
                transport.execute(
                    cancellable = true,
                    url = finishUrl,
                    method = "POST",
                    body = verified.finishBodyJson,
                    contentType = "application/json",
                    cookieRequest = captureLoginCookies(attempt, finishUrl),
                )
            }.getOrElse {
                return LoginOutcome.Failure("无法连接到服务：${it.message ?: "网络异常"}")
            }
            if (finishResp.status !in 200..299) {
                return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。")
            }

            return activatePasskeyLogin(cleanUrl, finishResp, trimmedUser, attempt)
        }
    }

    /** 使用 Android Credential Manager 生成的标准断言完成无浏览器原生登录。 */
    suspend fun loginWithNativePasskey(
        serverUrl: String,
        username: String = "",
        attempt: LoginAttemptSnapshot = beginLoginAttempt(serverUrl),
        authenticate: suspend (requestOptionsJson: String) -> String,
    ): LoginOutcome {
        return runLoginAttempt(attempt, serverUrl) {
            val cleanUrl = RustCoreBridge.normalizeAddress(serverUrl).getOrElse {
                return LoginOutcome.Failure("服务地址无效：${it.message}")
            }
            loginStep(attempt) { cloudflareOAuth.refreshIfNeeded(cleanUrl) }.getOrThrow()
            val startUrl = runCatching {
                RustCoreBridge.buildEndpointUrl(
                    cleanUrl, listOf("mfa", "passkey", "native", "authenticate", "start"),
                )
            }.getOrElse { return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。") }
            val trimmedUser = username.trim()
            val startBody = buildJsonObject {
                put("platform", "android")
                put("instance_url", cleanUrl)
                if (trimmedUser.isNotEmpty()) put("username", trimmedUser)
            }.toString()
            val startResp = loginStep(attempt) {
                transport.execute(
                    cancellable = true,
                    url = startUrl, method = "POST", body = startBody, contentType = "application/json",
                    cookieRequest = captureLoginCookies(attempt, startUrl),
                )
            }.getOrElse { return LoginOutcome.Failure("无法连接到服务：${it.message ?: "网络异常"}") }
            if (RustCoreBridge.detectCloudflareChallenge(startResp.status, startResp.headers, startResp.body, startUrl).isChallenge) {
                return LoginOutcome.Failure("检测到 Cloudflare Access 网关拦截，请先完成 Cloudflare Access 认证")
            }
            ensureLoginAttempt(attempt)
            if (startResp.status !in 200..299) return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。")

            currentCoroutineContext().ensureActive()
            val nativeRequest = runCatching { NativePasskeyProtocol.parse(startResp.body, cleanUrl) }.getOrElse {
                return LoginOutcome.Failure("实例认证选项无效，请检查实例入口配置。")
            }
            val credentialJson = try {
                loginStep(attempt) { authenticate(nativeRequest.optionsJson) }.getOrThrow()
            } catch (error: PasskeyCanceledException) {
                return LoginOutcome.Failure("", canceled = true)
            } catch (error: CancellationException) {
                throw error
            } catch (error: NativePasskeyException) {
                return LoginOutcome.Failure(error.message.orEmpty())
            } catch (error: Exception) {
                return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。")
            }
            ensureLoginAttempt(attempt)
            if (credentialJson.length > 65536) return LoginOutcome.Failure("通行密钥验证结果无效，请重新尝试。")
            val credential = runCatching { json.parseToJsonElement(credentialJson).asObj() }.getOrNull()
                ?: return LoginOutcome.Failure("通行密钥验证结果无效，请重新尝试。")
            val finishUrl = runCatching {
                RustCoreBridge.buildEndpointUrl(
                    cleanUrl, listOf("mfa", "passkey", "native", "authenticate", "finish"),
                )
            }.getOrElse { return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。") }
            val finishBody = buildJsonObject {
                put("credential", credential)
                put("transaction_token", nativeRequest.transactionToken)
            }.toString()
            val finishResp = loginStep(attempt) {
                transport.execute(
                    cancellable = true,
                    url = finishUrl, method = "POST", body = finishBody, contentType = "application/json",
                    cookieRequest = captureLoginCookies(attempt, finishUrl),
                )
            }.getOrElse { return LoginOutcome.Failure("无法连接到服务：${it.message ?: "网络异常"}") }
            ensureLoginAttempt(attempt)
            if (finishResp.status !in 200..299) return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。")
            return activatePasskeyLogin(cleanUrl, finishResp, trimmedUser, attempt, requireNativeIdentity = true)
        }
    }

    /** 使用认证端点返回的令牌完成实例身份确认、持久化与会话激活。 */
    private suspend fun activatePasskeyLogin(
        cleanUrl: String,
        finishResp: NativeHttpResponse,
        fallbackUsername: String,
        attempt: LoginAttemptSnapshot,
        requireNativeIdentity: Boolean = false,
    ): LoginOutcome {
        val root = runCatching { json.parseToJsonElement(finishResp.body).asObj() }.getOrNull()
            ?: return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。")
        val payloadObj = root["data"].asObj() ?: root
        val token = payloadObj.str("access_token") ?: root.str("access_token")
        if (token.isNullOrBlank()) return LoginOutcome.Failure("未能完成通行密钥验证，请重新尝试。")

        val superUser = payloadObj.bool("super_user") ?: root.bool("super_user") ?: false
        val userName = payloadObj.str("user_name") ?: root.str("user_name") ?: fallbackUsername
        val userLevel = payloadObj.int("level") ?: root.int("level") ?: 1
        val avatar = payloadObj.str("avatar") ?: root.str("avatar")
        val permsJson = payloadObj["permissions"]?.toString() ?: root["permissions"]?.toString() ?: "{}"
        currentCoroutineContext().ensureActive()
        val identityResp = loginStep(attempt) {
            val meUrl = RustCoreBridge.buildEndpointUrl(cleanUrl, listOf("user", "current"))
            transport.execute(cancellable = true, url = meUrl, method = "GET", token = token,
                authFailureHandlerOverride = {}, cookieRequest = captureLoginCookies(attempt, meUrl))
        }.getOrNull()

        if (identityResp != null && RustCoreBridge.classifyAuthStatus(identityResp.status, identityResp.body) == "logout") {
            return LoginOutcome.Failure("无法确认当前实例账号身份，请重新登录。")
        }

        var nativeIdentityConfirmed = false
        var identity = UserIdentity(name = userName, isSuperuser = superUser, level = userLevel, avatar = avatar,
            permissions = (payloadObj["permissions"].asObj() ?: root["permissions"].asObj()).orEmpty())
        var permissions = RustCoreBridge.evaluatePermissions(permsJson, superUser)
        if (identityResp != null && identityResp.status == 200) {
            extractObject(identityResp.body)?.let { dataObj ->
                nativeIdentityConfirmed = dataObj.bool("is_active") == true && (dataObj.int("id") ?: 0) > 0 && !dataObj.str("name").isNullOrBlank()
                val isSu = dataObj.bool("is_superuser") ?: superUser
                identity = UserIdentity(
                    id = dataObj.int("id") ?: 0,
                    name = dataObj.str("name") ?: userName,
                    email = dataObj.str("email") ?: "",
                    isSuperuser = isSu,
                    isActive = dataObj.bool("is_active") ?: true,
                    isOtp = dataObj.bool("is_otp") ?: false,
                    level = dataObj.int("level") ?: userLevel,
                    avatar = dataObj.str("avatar") ?: avatar,
                    permissions = dataObj["permissions"].asObj() ?: identity.permissions,
                )
                permissions = RustCoreBridge.evaluatePermissions(
                    dataObj["permissions"]?.toString() ?: permsJson, isSu,
                )
            }
        }

        if (requireNativeIdentity && !nativeIdentityConfirmed) {
            return LoginOutcome.Failure("无法确认当前实例账号身份，请重新登录。")
        }
        ensureLoginAttempt(attempt)
        val commitContext = currentCoroutineContext()
        synchronized(sessionLock) {
            commitContext.ensureActive()
            if (!isLoginAttemptCurrent(attempt)) return LoginOutcome.Failure("", canceled = true)
            if (!persistLoginSecretsLocked(attempt, token, identity) { commitContext.ensureActive() }) {
                return LoginOutcome.Failure(secretStore.authenticationRecoveryNotice ?: "保存登录状态失败，请重试")
            }
            commitLoginSessionLocked(
                serverUrl = cleanUrl,
                token = token,
                identity = identity,
                permissions = permissions,
                loginCookies = attempt.cookies,
                profileFresh = identityResp != null && identityResp.status in 200..299,
            )
        }
        return LoginOutcome.Success(identity)
    }

    /** 持仓库会话锁调用存储原子提交，耗时加密和严格落盘前后均核验尝试与取消。 */
    private fun persistLoginSecretsLocked(
        attempt: LoginAttemptSnapshot,
        token: String,
        identity: UserIdentity,
        credentials: Pair<String, String>? = null,
        ensureActive: () -> Unit,
    ): Boolean = secretStore.commitAuthentication(
        entry = SavedServerEntry(
            id = NativeSecretStore.instanceId(attempt.serverUrl),
            name = attempt.serverUrl.substringAfter("://").substringBefore("/").substringBefore(":"),
            url = attempt.serverUrl, username = identity.name, lastUsedEpochMs = System.currentTimeMillis(),
        ),
        token = token,
        keepToken = attempt.keepLogin,
        credentials = credentials,
        rememberCredentials = attempt.rememberCredentials,
        ensureCurrent = {
            ensureActive()
            if (!isLoginAttemptCurrent(attempt)) throw LoginAttemptExpiredException()
        },
    ).isSuccess

    /** 存储成功后同步激活即为登录成功线性化点；图片/策略补读由根页面的 hydration 处理。 */
    private fun commitLoginSessionLocked(
        serverUrl: String,
        token: String,
        identity: UserIdentity,
        permissions: PermissionsFfi,
        loginCookies: NativeCookieRequest,
        profileFresh: Boolean = false,
    ) {
        _savedServers.value = secretStore.loadServers()
        clearSessionCaches()
        resourceCookiePrimed = false
        _resourceSearchEnabled.value = true
        _liteEdition.value = false
        _appAgentEnabled.value = false
        _musicEnabled.value = true
        val prevImageConfig = globalImageConfig
        globalImageConfig = secretStore.loadGlobalImageConfig(serverUrl) ?: GlobalImageConfigSnapshot()
        if (globalImageConfig != prevImageConfig) {
            _globalImageConfigVersion.value = _globalImageConfigVersion.value + 1L
        }
        setSession(SessionState.Authenticated(serverUrl, token, identity, permissions), invalidatesLoginAttempt = false)
        if (profileFresh) {
            profileFreshGeneration = sessionGeneration
        }
        transport.promoteLoginCookies(loginCookies, serverUrl, token)
        if (pendingLoginCookies === loginCookies) pendingLoginCookies = null
    }

    /** 先耐久撤销卡片读取再删除令牌；任一介质失败均不报告注销成功并保留登录页状态供重试。 */
    fun logout(notice: String? = null): Boolean {
        synchronized(sessionLock) {
            val current = _session.value
            val url = when (current) {
                is SessionState.Authenticated -> current.serverUrl
                is SessionState.NeedsLogin -> current.serverUrl
                SessionState.Unconnected -> null
            }
            // 在删除认证之前完成耐久撤销；失败不报告注销成功，当前进程的读端仍闭锁。
            if (!NativeWidgetSessionStore.deactivateSession(appContext)) return false
            if (url != null) {
                if (!runCatching { secretStore.clearToken(url) }.getOrDefault(false)) return false
            }
            NativeWidgetSessionStore.clearPrivateData(appContext)
            transport.clearCookies()
            resourceCookiePrimed = false
            clearSessionCaches()
            runCatching {
                appContext.getSharedPreferences(AGENT_PREFERENCES, Context.MODE_PRIVATE).edit().clear().apply()
            }
            if (url != null) {
                setSession(SessionState.NeedsLogin(url, notice))
            } else {
                setSession(SessionState.Unconnected)
            }
            return true
        }
    }

    /** 统一判断音乐媒体类型，兼容服务端中英文枚举。 */
    fun allowsMediaType(type: String?): Boolean = musicEnabled.value ||
        type.orEmpty().trim().lowercase() !in setOf("音乐", "音频", "music", "audio", "musicalbum")

    /** 隐藏纯音乐元数据来源，保留支持影视的混合来源。 */
    fun allowsMediaSource(source: String): Boolean = musicEnabled.value ||
        source.trim().lowercase() !in setOf("musicbrainz", "theaudiodb", "doubanmusic", "douban_music", "listenbrainz")

    /** 目录使用原始媒体类型字段过滤，保存时仍保留完整原始 JSON。 */
    fun allowsDirectory(directory: DirectoryConfigDto): Boolean = allowsMediaType(
        runCatching { (Json.parseToJsonElement(directory.rawJson) as? JsonObject)?.str("media_type") }.getOrNull(),
    )

    /** 统一带认证请求执行器：经 Rust 判定 401/令牌失效 403 自动清缓存退登录。 */
    suspend fun authedRequest(
        segments: List<String>,
        method: String = "GET",
        query: List<Pair<String, String>> = emptyList(),
        body: String? = null,
        trailingSlash: Boolean = false,
        extraHeaders: Map<String, String> = emptyMap(),
        expectedSession: SessionState.Authenticated? = null,
        readTimeoutSeconds: Long? = null,
        callTimeoutSeconds: Long? = null,
        cancellable: Boolean = false,
        expectedResourceSession: DashboardResourceSessionSnapshot? = null,
        expectedNotificationSession: NotificationSyncSessionSnapshot? = null,
        expectedSettingsOwner: Any? = null,
    ): Result<NativeHttpResponse> {
        if (!musicEnabled.value && (
                segments.firstOrNull() == "music" ||
                segments.take(2) in listOf(listOf("mediaserver", "stream-info")) && segments.getOrNull(2) == "music" ||
                segments.firstOrNull() in setOf("discover", "recommend") && segments.getOrNull(1)?.startsWith("music_") == true ||
                query.any { (key, value) ->
                    key in setOf("type", "mtype", "type_name", "media_type", "item_type") && !allowsMediaType(value) ||
                        key == "media_source" && !allowsMediaSource(value)
                } ||
                segments.firstOrNull() in setOf("media", "subscribe", "transfer") && body?.let { raw ->
                    val payload = runCatching { Json.parseToJsonElement(raw) as? JsonObject }.getOrNull()
                    payload != null && (setOf("type", "mtype", "type_name", "media_type").any { !allowsMediaType(payload.str(it)) } ||
                        !allowsMediaSource(payload.str("media_source").orEmpty()))
                } == true
            )) {
            return Result.failure(IllegalStateException("当前服务器已关闭音乐功能"))
        }
        val current = _session.value as? SessionState.Authenticated
            ?: return Result.failure(IllegalStateException("未登录"))
        val auth = expectedSession ?: current
        if (current.serverUrl != auth.serverUrl || current.token != auth.token) {
            return Result.failure(IllegalStateException("请求所属会话已切换"))
        }
        val url = if (segments.any { seg -> seg.any { it.code > 127 || it == ' ' } }) {
            // 含中文或空格路径段（如 `/tmdb/credits/{id}/电视剧` 或 `/account-bindings/My Emby`）直接单次 UTF-8 百分号编码
            val base = auth.serverUrl.trimEnd('/')
            val encodedPath = segments.joinToString("/") { seg ->
                URLEncoder.encode(seg, "UTF-8").replace("+", "%20")
            }
            val qs = if (query.isEmpty()) "" else "?" + query.joinToString("&") { (k, v) ->
                "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
            }
            "$base/api/v1/$encodedPath${if (trailingSlash) "/" else ""}$qs"
        } else {
            runCatching {
                RustCoreBridge.buildEndpointUrl(auth.serverUrl, segments, query, trailingSlash)
            }.getOrElse { return Result.failure(it) }
        }
        val (onAuthFailure, cookieRequest) = synchronized(sessionLock) {
            if (_session.value !== current) return Result.failure(IllegalStateException("请求所属会话已切换"))
            if (expectedSettingsOwner != null && expectedSettingsOwner !== _globalSearchSession.value) {
                return Result.failure(IllegalStateException("设置所属会话已切换"))
            }
            val onAuthFailure = if (expectedResourceSession != null) {
                val expectedAuth = dashboardResourceAuth(expectedResourceSession)
                if (expectedAuth == null || expectedAuth.serverUrl != auth.serverUrl || expectedAuth.token != auth.token) {
                    return Result.failure(IllegalStateException("请求所属会话已切换"))
                }
                val handler: () -> Unit = {
                    synchronized(sessionLock) {
                        if (dashboardResourceAuth(expectedResourceSession) != null) logout("登录状态已过期，请重新登录")
                    }
                }
                handler
            } else if (expectedNotificationSession != null) {
                val expectedAuth = notificationSyncAuth(expectedNotificationSession)
                if (expectedAuth == null || expectedAuth.serverUrl != auth.serverUrl || expectedAuth.token != auth.token) {
                    return Result.failure(IllegalStateException("请求所属会话已切换"))
                }
                val handler: () -> Unit = {
                    synchronized(sessionLock) {
                        if (notificationSyncAuth(expectedNotificationSession) != null) logout("登录状态已过期，请重新登录")
                    }
                }
                handler
            } else captureAuthFailureHandler(url, auth.token)
            onAuthFailure to transport.captureCookieRequest(url, auth.token)
        }
        // 全部已认证 API 请求统一附带客户端设备上下文头（X-MP-Client-Id 等），
        // 让服务端在浏览、详情等代客户端向媒体服务器发起的请求上也能识别真实设备身份。
        val requestHeaders = playbackProgressReporter.clientHeaders() + extraHeaders
        val resp = runCatching {
            transport.execute(
                url = url,
                method = method,
                token = auth.token,
                body = body,
                extraHeaders = requestHeaders,
                readTimeoutSeconds = readTimeoutSeconds,
                callTimeoutSeconds = callTimeoutSeconds,
                cancellable = cancellable,
                authFailureHandlerOverride = onAuthFailure ?: {},
                cookieRequest = cookieRequest,
            )
        }.getOrElse {
            if (cancellable) currentCoroutineContext().ensureActive()
            return Result.failure(it)
        }
        if (cancellable) currentCoroutineContext().ensureActive()

        if (RustCoreBridge.classifyAuthStatus(resp.status, resp.body) == "logout") {
            onAuthFailure?.invoke()
            return Result.failure(IllegalStateException("登录状态已过期"))
        }
        return Result.success(resp)
    }

    /**
     * 从 `/api/v1/system/global?token=moviepilot` 同步当前实例的全局图片缓存开关与自定义图源域名。
     * 该接口使用固定查询令牌，不携带主登录态，避免旧版后端或网关异常误触发会话注销。
     */
    suspend fun refreshGlobalImageSettings(
        targetServerUrl: String? = null,
        expectedSession: SessionState.Authenticated? = null,
    ): GlobalImageConfigSnapshot {
        val (readSnapshot, cookieRequest) = synchronized(sessionLock) {
            if (expectedSession != null && _session.value !== expectedSession) return globalImageConfig
            val currentUrl = (_session.value as? SessionState.Authenticated)?.serverUrl
                ?: (_session.value as? SessionState.NeedsLogin)?.serverUrl
            val target = targetServerUrl ?: currentUrl ?: return globalImageConfig
            if (currentUrl != null && target != currentUrl) return globalImageConfig
            Triple(sessionGeneration, target, globalImageConfig) to transport.captureCookieRequest(target, null)
        }
        val (generation, urlBase, baseline) = readSnapshot
        val endpoint = runCatching {
            RustCoreBridge.buildEndpointUrl(
                urlBase,
                listOf("system", "global"),
                listOf("token" to "moviepilot"),
            )
        }.getOrNull() ?: return globalImageConfig
        val resp = try {
            transport.execute(url = endpoint, method = "GET", token = null, cancellable = true, cookieRequest = cookieRequest)
        } catch (error: CancellationException) { throw error } catch (error: Exception) { return globalImageConfig }
        currentCoroutineContext().ensureActive()
        if (resp.status !in 200..299) return globalImageConfig
        val data = extractObject(resp.body) ?: return globalImageConfig
        val prev = baseline
        val updated = GlobalImageConfigSnapshot(
            globalImageCache = data.bool("GLOBAL_IMAGE_CACHE") ?: prev.globalImageCache,
            tmdbImageDomain = normalizeTmdbDomain(data.str("TMDB_IMAGE_DOMAIN") ?: prev.tmdbImageDomain),
            bangumiProxyEnable = data.bool("BANGUMI_PROXY_ENABLE") ?: prev.bangumiProxyEnable,
            bangumiImageDomain = (data.str("BANGUMI_IMAGE_DOMAIN") ?: prev.bangumiImageDomain).trim(),
        )
        synchronized(sessionLock) {
            if (sessionGeneration != generation) return globalImageConfig
            globalImageConfig = updated
            secretStore.saveGlobalImageConfig(urlBase, updated)
            if (updated != prev) {
                cachedDiscover = null
                cachedExplore.clear()
                siteIconCache.clear()
                siteIconNegativeCache.clear()
                mediaLogoCache.clear()
                _globalImageConfigVersion.value = _globalImageConfigVersion.value + 1L
            }
            return updated
        }
    }

    /**
     * 解析图片展示地址，严格对齐 Web `imageUtils.ts`（`getDisplayImageUrl` / `getProxyImageUrl`）：
     * - `GLOBAL_IMAGE_CACHE == true`：所有外部图片统一走服务端 `/api/v1/system/cache/image`（或带参数的 `/system/img/{1|0}`），复用服务端代理与磁盘缓存；
     * - `GLOBAL_IMAGE_CACHE == false`：豆瓣、媒体服务器、内网及启用代理的 Bangumi 走对应 `/system/img/{0|1}?cache=false`，其余公开 HTTPS 图源优先客户端直连，失败时由 `NativeHttpTransport.buildImageClient` 自动回退服务端 `/system/img/1?cache=false`。
     */
    fun resolveImageUrl(raw: String?, maxWidth: Int? = null, useCookies: Boolean = false): String? {
        if (raw.isNullOrBlank()) return null
        val trimmed = raw.trim()
        if (trimmed.equals("null", ignoreCase = true) || trimmed.equals("none", ignoreCase = true)) return null
        if (trimmed.startsWith("data:image/")) return trimmed
        val auth = _session.value as? SessionState.Authenticated
        if (trimmed.startsWith("/api/")) {
            return if (auth != null) "${auth.serverUrl.trimEnd('/')}$trimmed" else trimmed
        }
        val cfg = globalImageConfig
        val tmdbDomain = normalizeTmdbDomain(cfg.tmdbImageDomain)
        val sizeBucket = when {
            maxWidth != null && maxWidth <= 500 -> "w500"
            maxWidth != null && maxWidth <= 800 -> "w780"
            maxWidth != null -> "w1280"
            else -> "w500"
        }
        val candidate = when {
            trimmed.startsWith("http://") || trimmed.startsWith("https://") -> rewriteTmdbUrl(trimmed, tmdbDomain, sizeBucket)
            trimmed.startsWith("/") && !trimmed.contains("..") -> "https://$tmdbDomain/t/p/$sizeBucket$trimmed"
            else -> return null
        }
        if (auth == null) return candidate
        val base = auth.serverUrl.trimEnd('/')
        if (candidate.startsWith("$base/api/")) return candidate

        val isBangumi = isBangumiImageUrl(candidate)
        if (isBangumi && cfg.bangumiProxyEnable) {
            val proxiedBangumi = buildBangumiImageProxyUrl(candidate, cfg.bangumiImageDomain)
            val encoded = URLEncoder.encode(proxiedBangumi, "UTF-8")
            val cacheParam = if (cfg.globalImageCache) "&cache=true" else "&cache=false"
            return "$base/api/v1/system/img/1?imgurl=$encoded$cacheParam"
        }

        val serverHost = runCatching { java.net.URI(base).host }.getOrNull()
        val isMediaServer = isMediaServerImageUrl(candidate)
        val isDouban = isDoubanImageUrl(candidate)
        val isInternal = isInternalOrSameHostUrl(candidate, serverHost)
        val isPlainHttp = candidate.startsWith("http://", ignoreCase = true)

        if (useCookies || isMediaServer || isDouban || isInternal || isPlainHttp) {
            if (cfg.globalImageCache && !useCookies && !isMediaServer && maxWidth == null) {
                val encoded = URLEncoder.encode(candidate, "UTF-8")
                return "$base/api/v1/system/cache/image?url=$encoded"
            }
            val encoded = URLEncoder.encode(candidate, "UTF-8")
            val cacheValue = if (cfg.globalImageCache) "true" else "false"
            val widthQuery = if (maxWidth != null) "&maxWidth=$maxWidth" else ""
            val cookieQuery = if (useCookies) "&use_cookies=true" else ""
            return "$base/api/v1/system/img/0?imgurl=$encoded&cache=$cacheValue$widthQuery$cookieQuery"
        }

        if (cfg.globalImageCache) {
            val encoded = URLEncoder.encode(candidate, "UTF-8")
            return "$base/api/v1/system/cache/image?url=$encoded"
        }

        return candidate
    }

    /**
     * 解析插件图标地址（对齐 Web `PluginCard.vue` / `PluginAppCard.vue` 与 iOS `NativePluginIconView`）：
     * - `data:image/`、`http://`、`https://` 与 `/api/...` 沿用通用图片代理与缓存策略；
     * - 合法裸文件名及可选 `plugin_icon/` 相对路径解析为同源 `{serverUrl}/plugin_icon/{encoded}`，
     *   若直连后端端口或前端静态目录缺失，则由 `NativeHttpTransport.buildImageClient` 自动回退官方插件仓库图标；
     * - 空值、无扩展名、路径分隔符及 `..` 一律返回 `null` 回退默认插件图标。
     */
    fun resolvePluginIconUrl(raw: String?): String? {
        if (raw.isNullOrBlank()) return null
        val trimmed = raw.trim()
        if (trimmed.equals("null", ignoreCase = true) || trimmed.equals("none", ignoreCase = true)) return null
        if (
            trimmed.startsWith("data:image/") ||
            trimmed.startsWith("http://") ||
            trimmed.startsWith("https://") ||
            trimmed.startsWith("/api/")
        ) {
            return resolveImageUrl(trimmed)
        }
        val fileName = extractSafePluginIconFileName(trimmed) ?: return null
        val auth = _session.value as? SessionState.Authenticated ?: return null
        val encoded = URLEncoder.encode(fileName, "UTF-8").replace("+", "%20")
        return "${auth.serverUrl.trimEnd('/')}/plugin_icon/$encoded"
    }

    /** 为公开外链构造服务端代理回退地址（保持当前全局缓存开关，外部图源启用 `proxy=1`）。 */
    fun buildExternalImageFallbackUrl(externalUrl: String): String? {
        val auth = _session.value as? SessionState.Authenticated ?: return null
        val base = auth.serverUrl.trimEnd('/')
        val cfg = globalImageConfig
        if (cfg.globalImageCache) {
            return "$base/api/v1/system/cache/image?url=${URLEncoder.encode(externalUrl, "UTF-8")}"
        }
        val serverHost = runCatching { java.net.URI(base).host }.getOrNull()
        val proxyFlag = if (isDoubanImageUrl(externalUrl) || isInternalOrSameHostUrl(externalUrl, serverHost)) 0 else 1
        return "$base/api/v1/system/img/$proxyFlag?imgurl=${URLEncoder.encode(externalUrl, "UTF-8")}&cache=false"
    }

    /** 规范化配置中的 TMDB 域名供图片地址替换使用。 */
    private fun normalizeTmdbDomain(raw: String?): String {
        var s = raw?.trim().orEmpty()
        if (s.startsWith("https://", ignoreCase = true)) s = s.substring(8)
        else if (s.startsWith("http://", ignoreCase = true)) s = s.substring(7)
        s = s.trimEnd('/')
        val slash = s.indexOf('/')
        if (slash >= 0) s = s.substring(0, slash)
        return s.ifEmpty { "image.tmdb.org" }
    }

    /** 将匹配的 TMDB 图片链接切换到配置的域名。 */
    private fun rewriteTmdbUrl(url: String, tmdbDomain: String, sizeBucket: String): String {
        val uri = runCatching { java.net.URI(url) }.getOrNull() ?: return url
        val host = uri.host?.lowercase() ?: return url
        if (host != "image.tmdb.org" && host != tmdbDomain.substringBefore(':').lowercase()) {
            return url
        }
        val rawPath = uri.rawPath.orEmpty()
        val nextPath = if (rawPath.startsWith("/t/p/original/")) {
            "/t/p/$sizeBucket/" + rawPath.removePrefix("/t/p/original/")
        } else {
            rawPath
        }
        val scheme = uri.scheme ?: "https"
        val queryPart = uri.rawQuery?.takeIf { it.isNotEmpty() }?.let { "?$it" }.orEmpty()
        return "$scheme://$tmdbDomain$nextPath$queryPart"
    }

    /** 判断图片是否来自 Bangumi 图床。 */
    private fun isBangumiImageUrl(url: String): Boolean {
        val host = runCatching { java.net.URI(url).host?.lowercase()?.trimEnd('.') }.getOrNull() ?: return false
        if (host == "bgm.tv" || host == "bangumi.tv" || host == "bangumi.lol") return true
        return host.endsWith(".bgm.tv") || host.endsWith(".bangumi.tv") || host.endsWith(".bangumi.lol")
    }

    /** 判断图片是否来自豆瓣图床。 */
    private fun isDoubanImageUrl(url: String): Boolean {
        val host = runCatching { java.net.URI(url).host?.lowercase()?.trimEnd('.') }.getOrNull() ?: return false
        return host == "doubanio.com" || host.endsWith(".doubanio.com")
    }

    /** 识别媒体服务器提供的图片地址。 */
    private fun isMediaServerImageUrl(url: String): Boolean {
        val path = runCatching { java.net.URI(url).rawPath }.getOrNull() ?: return false
        if (Regex("/Items/[^/]+/Images/(?:Primary|Backdrop|Thumb)(?:/\\d+)?$", RegexOption.IGNORE_CASE).containsMatchIn(path)) {
            return true
        }
        val lower = path.lowercase()
        return lower.contains("/library/metadata/") || lower.contains("/photo/:/transcode")
    }

    /** 识别实例同主机、局域网及本机资源地址。 */
    private fun isInternalOrSameHostUrl(url: String, serverHost: String?): Boolean {
        val host = runCatching { java.net.URI(url).host?.lowercase()?.trim('[', ']') }.getOrNull() ?: return false
        if (!serverHost.isNullOrBlank() && host == serverHost.lowercase().trim('[', ']')) return true
        if (host == "localhost" || host == "::1" || host.endsWith(".local") || host.endsWith(".lan")) return true
        val parts = host.split('.')
        if (parts.size == 4 && parts.all { it.toIntOrNull() in 0..255 }) {
            val a = parts[0].toInt()
            val b = parts[1].toInt()
            if (a == 10 || a == 127) return true
            if (a == 192 && b == 168) return true
            if (a == 172 && b in 16..31) return true
            if (a == 169 && b == 254) return true
        }
        return false
    }

    /** 按代理配置改写 Bangumi 图片地址，无效配置保留原链接。 */
    private fun buildBangumiImageProxyUrl(imageUrl: String, baseUrl: String): String {
        if (!isBangumiImageUrl(imageUrl)) return imageUrl
        val rawBase = baseUrl.trim()
        if (rawBase.isEmpty()) return imageUrl
        val candidate = if ("://" in rawBase) rawBase else "https://$rawBase"
        val proxyUri = runCatching { java.net.URI(candidate) }.getOrNull() ?: return imageUrl
        val scheme = proxyUri.scheme?.lowercase() ?: return imageUrl
        if ((scheme != "http" && scheme != "https") || proxyUri.host.isNullOrBlank() || proxyUri.rawFragment != null) {
            return imageUrl
        }
        if (!proxyUri.rawQuery.isNullOrEmpty()) {
            val encoded = URLEncoder.encode(imageUrl, "UTF-8").replace("+", "%20")
            return "$candidate$encoded"
        }
        val normalizedBase = candidate.trimEnd('/')
        if (rawBase.endsWith("/")) {
            val sourceUri = runCatching { java.net.URI(imageUrl) }.getOrNull() ?: return imageUrl
            if (sourceUri.host.equals(proxyUri.host, ignoreCase = true)) return imageUrl
            val queryPart = sourceUri.rawQuery?.takeIf { it.isNotEmpty() }?.let { "?$it" }.orEmpty()
            return "$normalizedBase${sourceUri.rawPath.orEmpty()}$queryPart"
        }
        return "$normalizedBase/$imageUrl"
    }

    // ==================== 发现 / 探索 / 搜索 / 详情 / 音乐 ====================

    /** 分页读取发现页的趋势媒体。 */
    suspend fun fetchDiscoverTrending(page: Int = 1): List<MediaCardItem> =
        fetchMediaList(listOf("recommend", "tmdb_trending"), listOf("page" to page.toString()))

    /** 读取豆瓣正在上映的影片。 */
    suspend fun fetchDoubanShowing(page: Int = 1): List<MediaCardItem> =
        fetchMediaList(listOf("recommend", "douban_showing"), listOf("page" to page.toString()))

    /** 读取豆瓣高分榜单。 */
    suspend fun fetchDoubanTop250(page: Int = 1): List<MediaCardItem> =
        fetchMediaList(listOf("recommend", "douban_top250"), listOf("page" to page.toString()))

    /** 按探索条件请求媒体列表。 */
    suspend fun fetchExplore(
        source: String,
        page: Int = 1,
        genre: String? = null,
        sort: String? = null,
        language: String? = null,
        doubanTag: String? = null,
        bangumiCat: String? = null,
    ): List<MediaCardItem> {
        val query = buildExploreQuery(
            source = source,
            page = page,
            genre = genre,
            sort = sort,
            language = language,
            doubanTag = doubanTag,
            bangumiCat = bangumiCat,
        )
        return fetchMediaList(listOf("discover", source), query)
    }

    /** 拉取后端已启用的媒体搜索数据源目录（`GET /api/v1/media/source`）。 */
    suspend fun fetchMediaSearchSources(owner: Any? = null): List<MediaSearchSourceDto> {
        val resp = authedRequest(listOf("media", "source"), expectedSettingsOwner = owner, cancellable = true).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        resourceCookiePrimed = true
        return parseOnDefault {
            extractArray(resp.body).mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val src = obj.str("media_source")?.trim()?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                val name = obj.str("name")?.trim()?.takeIf { it.isNotBlank() } ?: src
                val types = obj["media_types"].asArr()
                    ?.mapNotNull { it.asPrim()?.content?.takeIf { s -> s != "null" && s.isNotBlank() } }
                    ?.takeIf { it.isNotEmpty() }
                    ?: listOf("电影", "电视剧")
                MediaSearchSourceDto(id = src, name = name, mediaTypes = types)
            }.sortedBy { it.displayName.lowercase() }
        }
    }

    /**
     * 全局多域媒体检索（区分网络/服务端失败与合法空结果）：
     * - `library` 调用 `GET /api/v1/mediaserver/search`（关键词统一裁剪至 120 字符防止后端 422）；
     * - 其余分类调用 `GET /api/v1/media/search`（支持重复传入多个 `media_source` 实现多选来源筛选）。
     */
    suspend fun searchMediaResult(
        keyword: String,
        kind: String = "media",
        page: Int = 1,
        sources: Collection<String> = emptyList(),
        libraryTypes: Collection<String> = emptyList(),
    ): Result<List<MediaCardItem>> {
        val cleanKw = keyword.trim().take(120)
        if (cleanKw.isBlank()) return Result.success(emptyList())
        if (kind == "library") {
            val query = buildList {
                add("keyword" to cleanKw)
                add("limit" to "40")
                libraryTypes.filter { it.isNotBlank() }.forEach { add("type" to it) }
            }
            val resp = authedRequest(listOf("mediaserver", "search"), query = query, cancellable = true)
                .getOrElse { return Result.failure(it) }
            if (resp.status !in 200..299) {
                return Result.failure(IllegalStateException("媒体库搜索失败（HTTP ${resp.status}）"))
            }
            val list = parseOnDefault {
                extractArray(resp.body).mapNotNull { el ->
                    parseMediaCard(el)?.let { parsed ->
                        val obj = el.asObj()
                        val fallbackItemId = parsed.serverItemId
                            ?: obj?.str("item_id")?.takeIf { it.isNotBlank() }
                            ?: obj?.str("id")?.takeIf { it.isNotBlank() }
                        parsed.copy(
                            inLibrary = true,
                            serverItemId = fallbackItemId,
                        )
                    }
                }
            }
            return Result.success(list)
        }
        val query = buildList {
            add("title" to cleanKw)
            add("type" to kind)
            add("page" to page.toString())
            add("count" to "20")
            sources.map { it.trim() }.filter { it.isNotBlank() }.distinct().sorted().forEach { src ->
                add("media_source" to src)
            }
        }
        val resp = authedRequest(listOf("media", "search"), query = query, cancellable = true)
            .getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException("搜索失败（HTTP ${resp.status}）"))
        }
        val list = parseOnDefault { extractArray(resp.body).mapNotNull { parseMediaCard(it) } }
        return Result.success(list)
    }

    /**
     * 全局多域媒体检索：
     * - `library` 调用 `GET /api/v1/mediaserver/search`（支持 `type` 类型筛选）；
     * - 其余分类调用 `GET /api/v1/media/search`（支持重复传入多个 `media_source` 实现多选来源筛选）。
     */
    suspend fun searchMedia(
        keyword: String,
        kind: String = "media",
        page: Int = 1,
        sources: Collection<String> = emptyList(),
        libraryTypes: Collection<String> = emptyList(),
    ): List<MediaCardItem> = searchMediaResult(
        keyword = keyword,
        kind = kind,
        page = page,
        sources = sources,
        libraryTypes = libraryTypes,
    ).getOrDefault(emptyList())

    /** 拉取 TMDB 影视合集条目列表（`GET /api/v1/tmdb/collection/{collection_id}`）。 */
    suspend fun fetchTmdbCollection(
        collectionId: String,
        page: Int = 1,
        count: Int = 24,
    ): List<MediaCardItem> {
        val cleanId = collectionId.trim()
        if (cleanId.isEmpty()) return emptyList()
        val resp = authedRequest(
            segments = listOf("tmdb", "collection", cleanId),
            query = listOf("page" to page.toString(), "count" to count.toString()),
            cancellable = true,
        ).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        return parseOnDefault {
            val root = runCatching { json.parseToJsonElement(resp.body) }.getOrNull() ?: return@parseOnDefault emptyList()
            val arr = extractArrayPayload(root)
                ?: root.asObj()?.get("parts").asArr()
                ?: root.asObj()?.get("data")?.asObj()?.get("parts").asArr()
                ?: emptyList()
            arr.mapNotNull { parseMediaCard(it) }
        }
    }

    /** 拉取 `/api/v1/media/{id}?media_source=...&type_name=...` 完整媒体详情（含透明片名 Logo、时长、分季、分级等）。 */
    suspend fun fetchMediaDetail(item: MediaCardItem): MediaCardItem? {
        val identity = normalizeCanonicalMediaIdentity(
            source = item.source,
            mediaId = item.mediaId,
            tmdbId = item.tmdbId,
            doubanId = item.doubanId,
            bangumiId = item.bangumiId,
            imdbId = item.imdbId,
            tvdbId = item.tvdbId,
        ) ?: return null
        val (src, lookupId) = identity
        val typeName = canonicalMediaType(item.type)
        val resp = authedRequest(
            segments = listOf("media", lookupId),
            query = listOf("media_source" to src, "type_name" to typeName),
            cancellable = true,
        ).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val parsed = parseOnDefault {
            val obj = extractObject(resp.body) ?: return@parseOnDefault null
            parseMediaCard(obj)
        } ?: return null
        if (!parsed.logoPath.isNullOrBlank()) {
            mediaLogoCache["$src:$lookupId"] = parsed.logoPath
        }
        return parsed.copy(
            season = parsed.season ?: item.season,
            serverItemId = item.serverItemId ?: parsed.serverItemId,
            serverName = item.serverName ?: parsed.serverName,
            serverType = item.serverType ?: parsed.serverType,
        )
    }

    /** 为发现页 Hero 异步补拉透明片名 Logo（带内存缓存，与 iOS `hydrateHeroLogos` 一致）。 */
    suspend fun fetchHeroLogo(item: MediaCardItem): String? {
        if (!item.logoPath.isNullOrBlank()) return item.logoPath
        val identity = normalizeCanonicalMediaIdentity(
            source = item.source,
            mediaId = item.mediaId,
            tmdbId = item.tmdbId,
            doubanId = item.doubanId,
            bangumiId = item.bangumiId,
            imdbId = item.imdbId,
            tvdbId = item.tvdbId,
        ) ?: return null
        val key = "${identity.first}:${identity.second}"
        mediaLogoCache[key]?.let { return it }
        return fetchMediaDetail(item)?.logoPath
    }

    /** 基于手头已有评分构造零延迟初始多元评分微标列表。 */
    fun seedRatingsForCard(
        item: MediaCardItem,
        criticRating: Double = 0.0,
        serverRatings: List<MediaRatingBadgeDto> = emptyList(),
    ): List<MediaRatingBadgeDto> {
        val bySrc = LinkedHashMap<String, String>()
        serverRatings.forEach { badge ->
            val norm = normalizeRatingSourceKey(badge.source)
            if (badge.label.isNotBlank() && norm != null && !bySrc.containsKey(norm)) {
                bySrc[norm] = badge.label
            }
        }
        if (!bySrc.containsKey("rottentomatoes") && criticRating > 0.0) {
            bySrc["rottentomatoes"] = "${criticRating.roundToInt().coerceIn(1, 100)}%"
        }
        if (item.voteAverage > 0.0) {
            val norm = normalizeRatingSourceKey(item.source) ?: "community"
            bySrc.putIfAbsent(norm, String.format(java.util.Locale.US, "%.1f", item.voteAverage.coerceAtMost(10.0)))
        }
        return orderRatingBadges(bySrc)
    }

    /** 将评分站点的别名映射到界面使用的统一标识。 */
    private fun normalizeRatingSourceKey(raw: String?): String? = when (raw?.trim()?.lowercase()) {
        "imdb" -> "imdb"
        "themoviedb", "tmdb" -> "tmdb"
        "rottentomatoes", "rotten_tomatoes", "rt", "critic" -> "rottentomatoes"
        "douban", "douban_movie" -> "douban"
        "bangumi", "bgm" -> "bangumi"
        "anilist" -> "anilist"
        "community" -> "community"
        else -> null
    }

    /** 按展示优先级排列媒体评分徽章：TMDB、豆瓣、Bangumi、AniList、IMDb、烂番茄。 */
    private fun orderRatingBadges(map: Map<String, String>): List<MediaRatingBadgeDto> {
        val order = listOf("tmdb", "douban", "bangumi", "anilist", "imdb", "rottentomatoes")
        val out = mutableListOf<MediaRatingBadgeDto>()
        for (src in order) {
            val label = map[src]
            if (!label.isNullOrBlank()) out += MediaRatingBadgeDto(src, label)
        }
        val hasNamedTenScale = out.any { it.source != "rottentomatoes" }
        if (!hasNamedTenScale) {
            map["community"]?.takeIf { it.isNotBlank() }?.let { out.add(0, MediaRatingBadgeDto("community", it)) }
        }
        return out
    }

    /**
     * 异步并发聚合免配置多元评分（IMDb / TMDB / 烂番茄影评新鲜度 / 豆瓣 / Bangumi），带会话级内存缓存。
     *
     * @param onPartial 每完成一个来源就回调一次当前已有评分，便于详情页边到边展示
     */
    suspend fun fetchMultiSourceRatings(
        item: MediaCardItem,
        criticRating: Double = 0.0,
        serverRatings: List<MediaRatingBadgeDto> = emptyList(),
        serverItemId: String? = null,
        serverName: String? = null,
        onPartial: ((List<MediaRatingBadgeDto>) -> Unit)? = null,
    ): List<MediaRatingBadgeDto> {
        val typeName = canonicalMediaType(item.type)
        val cacheKey = multiRatingsCacheKey(item)
        multiRatingsCache[cacheKey]?.takeIf { it.isNotEmpty() }?.let { return it }
        // 来源足够多，或缓存仍在新鲜度窗口内，直接复用；否则继续补全，避免历史缓存把豆瓣 / Bangumi 永久挡住，
        // 同时避免每次进详情都去重试响应很慢的数据源。
        readPersistedRatings(cacheKey)?.let { cached ->
            val fresh = System.currentTimeMillis() - cached.savedAt < ratingsCacheFreshMs
            if (cached.badges.size >= 3 || fresh) {
                multiRatingsCache[cacheKey] = cached.badges
                android.util.Log.d("MPRatings", "cache hit sources=${cached.badges.joinToString(",") { it.source }}")
                return cached.badges
            }
            android.util.Log.d(
                "MPRatings",
                "cache partial sources=${cached.badges.joinToString(",") { it.source }}，继续补全",
            )
        }

        val scores = LinkedHashMap<String, String>()
        seedRatingsForCard(item, criticRating, serverRatings).forEach { scores[it.source] = it.label }

        var tmdbId = item.tmdbId?.toString()
            ?: (if (item.source.equals("themoviedb", true) || item.source.equals("tmdb", true)) item.mediaId?.substringAfterLast(':') else null)
        var imdbId = item.imdbId?.takeIf { it.isNotBlank() }
            ?: (if (item.source.equals("imdb", true)) item.mediaId?.substringAfterLast(':') else null)
        var doubanId = item.doubanId?.takeIf { it.isNotBlank() }
            ?: (if (item.source.equals("douban", true)) item.mediaId?.substringAfterLast(':') else null)
        val bangumiId = item.bangumiId?.toString()
            ?: (if (item.source.equals("bangumi", true)) item.mediaId?.substringAfterLast(':') else null)
        var title = item.title.trim()
        var year = item.year.trim()
        var genres = item.genres

        if (!tmdbId.isNullOrBlank() && (!scores.containsKey("tmdb") || imdbId.isNullOrBlank())) {
            val resp = authedRequest(
                segments = listOf("media", tmdbId),
                query = listOf("media_source" to "themoviedb", "type_name" to typeName),
                cancellable = true,
            ).getOrNull()
            val obj = if (resp != null && resp.status in 200..299) parseOnDefault { extractObject(resp.body) } else null
            if (obj != null) {
                val v = obj.dbl("vote_average") ?: 0.0
                if (v > 0.0 && !scores.containsKey("tmdb")) {
                    scores["tmdb"] = String.format(java.util.Locale.US, "%.1f", v.coerceAtMost(10.0))
                }
                if (imdbId.isNullOrBlank()) imdbId = obj.str("imdb_id")?.takeIf { it.isNotBlank() }
                if (doubanId.isNullOrBlank()) doubanId = obj.str("douban_id")?.takeIf { it.isNotBlank() }
                if (title.isBlank()) title = obj.str("title").orEmpty()
                if (year.isBlank()) year = obj.str("year").orEmpty()
                if (genres.isEmpty()) genres = parseOnDefault { parseMediaCard(obj)?.genres.orEmpty() }
            }
        }

        val isAnime = item.source.equals("bangumi", true) || item.source.equals("anilist", true) ||
            genres.any { it.contains("动画") || it.equals("Animation", true) }

        coroutineScope {
            val imdbDef = async {
                val id = imdbId?.trim()
                if (!scores.containsKey("imdb") && !id.isNullOrBlank() && id.startsWith("tt", true)) {
                    val r = authedRequest(
                        segments = listOf("media", id),
                        query = listOf("media_source" to "imdb", "type_name" to typeName),
                        cancellable = true,
                    ).getOrNull()
                    val v = if (r != null && r.status in 200..299) parseOnDefault { extractObject(r.body)?.dbl("vote_average") ?: 0.0 } else 0.0
                    if (v > 0.0) String.format(java.util.Locale.US, "%.1f", v.coerceAtMost(10.0)) else null
                } else null
            }
            val doubanDef = async {
                if (scores.containsKey("douban")) {
                    null
                } else withTimeoutOrNull(ratingSourceTimeoutMs) {
                    val id = doubanId?.trim()
                    if (!id.isNullOrBlank() && id != "0") {
                        val r = authedRequest(
                            segments = listOf("media", id),
                            query = listOf("media_source" to "douban", "type_name" to typeName),
                            cancellable = true,
                        ).getOrNull()
                        val v = if (r != null && r.status in 200..299) parseOnDefault { extractObject(r.body)?.dbl("vote_average") ?: 0.0 } else 0.0
                        return@withTimeoutOrNull if (v > 0.0) String.format(java.util.Locale.US, "%.1f", v.coerceAtMost(10.0)) else null
                    }
                    if (title.isBlank()) {
                        null
                    } else {
                        recognizeRatingBySource(title, year, typeName, "douban")
                            ?: searchRatingBySource(title, year, "douban")
                    }
                }
            }
            val bangumiDef = async {
                if (scores.containsKey("bangumi")) {
                    null
                } else withTimeoutOrNull(ratingSourceTimeoutMs) {
                    val id = bangumiId?.trim()
                    if (!id.isNullOrBlank() && id != "0") {
                        val r = authedRequest(
                            segments = listOf("media", id),
                            query = listOf("media_source" to "bangumi", "type_name" to typeName),
                            cancellable = true,
                        ).getOrNull()
                        val v = if (r != null && r.status in 200..299) parseOnDefault { extractObject(r.body)?.dbl("vote_average") ?: 0.0 } else 0.0
                        return@withTimeoutOrNull if (v > 0.0) String.format(java.util.Locale.US, "%.1f", v.coerceAtMost(10.0)) else null
                    }
                    if (!isAnime || title.isBlank()) {
                        null
                    } else {
                        recognizeRatingBySource(title, year, typeName, "bangumi")
                            ?: searchRatingBySource(title, year, "bangumi")
                    }
                }
            }
            val srvDef = async {
                val sid = serverItemId?.trim()
                if (!scores.containsKey("rottentomatoes") && !sid.isNullOrBlank()) {
                    fetchMediaServerItemDetail(sid, serverName, enrichMetadata = false)
                } else null
            }
            // AniList：动画类条目额外补一个来源，服务端未启用时静默跳过
            val anilistDef = async {
                if (scores.containsKey("anilist")) {
                    null
                } else withTimeoutOrNull(ratingSourceTimeoutMs) {
                    if (!isAnime || title.isBlank()) {
                        null
                    } else {
                        recognizeRatingBySource(title, year, typeName, "anilist")
                            ?: searchRatingBySource(title, year, "anilist")
                    }
                }
            }

            // 每完成一个来源就回传一次，让评分逐个补齐，而不是等最慢的源一起返回
            imdbDef.await()?.let { scores.putIfAbsent("imdb", it) }
            onPartial?.invoke(orderRatingBadges(scores))
            doubanDef.await()?.let { scores.putIfAbsent("douban", it) }
            onPartial?.invoke(orderRatingBadges(scores))
            bangumiDef.await()?.let { scores.putIfAbsent("bangumi", it) }
            onPartial?.invoke(orderRatingBadges(scores))
            anilistDef.await()?.let { scores.putIfAbsent("anilist", it) }
            onPartial?.invoke(orderRatingBadges(scores))
            srvDef.await()?.let { srv ->
                srv.ratings.forEach { b ->
                    normalizeRatingSourceKey(b.source)?.let { k -> if (b.label.isNotBlank()) scores.putIfAbsent(k, b.label) }
                }
                if (srv.criticRating > 0.0) {
                    scores.putIfAbsent("rottentomatoes", "${srv.criticRating.roundToInt().coerceIn(1, 100)}%")
                }
            }
        }

        val ordered = orderRatingBadges(scores)
        android.util.Log.d(
            "MPRatings",
            "key=$cacheKey doubanId=${doubanId.orEmpty()} imdbId=${imdbId.orEmpty()} sources=" +
                ordered.joinToString(",") { "${it.source}:${it.label}" },
        )
        if (ordered.isNotEmpty()) {
            multiRatingsCache[cacheKey] = ordered
            persistRatings(cacheKey, ordered)
        }
        return ordered
    }

    /** 从指定媒体来源识别可用的评分信息。 */
    private suspend fun recognizeRatingBySource(
        title: String,
        year: String,
        expectedType: String,
        mediaSource: String,
    ): String? {
        val queryTitle = if (year.length >= 4) "$title ${year.take(4)}" else title
        val resp = authedRequest(
            segments = listOf("media", "recognize"),
            query = listOf("title" to queryTitle, "media_source" to mediaSource),
            cancellable = true,
        ).getOrNull() ?: run {
            android.util.Log.w("MPRatings", "recognize source=$mediaSource title=$queryTitle 请求失败")
            return null
        }
        android.util.Log.d("MPRatings", "recognize source=$mediaSource title=$queryTitle status=${resp.status}")
        if (resp.status !in 200..299) return null
        return parseOnDefault {
            val root = extractObject(resp.body)
            val media = root?.get("media_info").asObj()
                ?: root?.get("data").asObj()?.get("media_info").asObj()
            if (media == null) {
                android.util.Log.w(
                    "MPRatings",
                    "recognize no media_info source=$mediaSource body=${resp.body.take(300)}",
                )
                return@parseOnDefault null
            }
            val vote = media.dbl("vote_average") ?: 0.0
            android.util.Log.d(
                "MPRatings",
                "recognize result source=$mediaSource vote=$vote type=${media.str("type")} year=${media.str("year")}",
            )
            if (vote <= 0.0) return@parseOnDefault null
            val gotType = media.str("type")?.let { canonicalMediaType(it) }
            if (!gotType.isNullOrBlank() && gotType != expectedType) return@parseOnDefault null
            val reqY = year.take(4).toIntOrNull()
            val gotY = media.str("year")?.take(4)?.toIntOrNull()
            if (reqY != null && gotY != null && kotlin.math.abs(reqY - gotY) > 1) return@parseOnDefault null
            String.format(java.util.Locale.US, "%.1f", vote.coerceAtMost(10.0))
        }
    }

    /** 识别接口未命中时回退到元数据搜索，取标题吻合且年份接近的首条评分。 */
    private suspend fun searchRatingBySource(
        title: String,
        year: String,
        mediaSource: String,
    ): String? {
        val cleanTitle = title.trim()
        if (cleanTitle.isBlank()) return null
        val resp = authedRequest(
            segments = listOf("media", "search"),
            query = listOf(
                "title" to cleanTitle,
                "type" to "media",
                "count" to "8",
                "media_source" to mediaSource,
            ),
            cancellable = true,
        ).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        return parseOnDefault {
            val reqYear = year.take(4).toIntOrNull()
            extractArray(resp.body)
                .mapNotNull { el -> el.asObj() }
                .firstOrNull { obj ->
                    val t = obj.str("title").orEmpty()
                    val y = obj.str("year")?.take(4)?.toIntOrNull()
                    val vote = obj.dbl("vote_average") ?: 0.0
                    val titleOk = t.isNotBlank() && (t.contains(cleanTitle, true) || cleanTitle.contains(t, true))
                    val yearOk = reqYear == null || y == null || kotlin.math.abs(reqYear - y) <= 1
                    vote > 0.0 && titleOk && yearOk
                }
                ?.let { obj ->
                    android.util.Log.d(
                        "MPRatings",
                        "search hit source=$mediaSource title=${obj.str("title")} year=${obj.str("year")}",
                    )
                    String.format(java.util.Locale.US, "%.1f", (obj.dbl("vote_average") ?: 0.0).coerceAtMost(10.0))
                }
                ?: run {
                    android.util.Log.w("MPRatings", "search miss source=$mediaSource title=$cleanTitle")
                    null
                }
        }
    }

    /** 拉取影视演职员列表（自动路由 TMDB / 豆瓣 / Bangumi）。 */
    suspend fun fetchMediaCredits(item: MediaCardItem): List<MediaPersonDto> {
        val typeName = canonicalMediaType(item.type)
        val identity = normalizeCanonicalMediaIdentity(
            source = item.source,
            mediaId = item.mediaId,
            tmdbId = item.tmdbId,
            doubanId = item.doubanId,
            bangumiId = item.bangumiId,
            imdbId = item.imdbId,
            tvdbId = item.tvdbId,
        )
        val segs = when {
            identity?.first == "douban" -> listOf("douban", "credits", identity.second, typeName)
            identity?.first == "bangumi" -> listOf("bangumi", "credits", identity.second)
            item.tmdbId != null -> listOf("tmdb", "credits", item.tmdbId.toString(), typeName)
            identity?.first == "themoviedb" -> listOf("tmdb", "credits", identity.second, typeName)
            !item.doubanId.isNullOrBlank() -> listOf("douban", "credits", item.doubanId, typeName)
            else -> return emptyList()
        }
        val resp = authedRequest(segs, cancellable = true).getOrNull() ?: return emptyList()
        return parseOnDefault {
            extractArray(resp.body).mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val name = obj.str("name") ?: obj.str("title") ?: return@mapNotNull null
                MediaPersonDto(
                    id = obj.str("id") ?: "",
                    name = name,
                    character = obj.str("character") ?: obj.str("roles") ?: obj.str("job") ?: "",
                    department = obj.str("known_for_department") ?: "",
                    profilePath = resolveImageUrl(obj.str("profile_path") ?: obj.str("avatar") ?: obj.str("image"), maxWidth = 300),
                    source = if (segs.first() == "douban") "douban" else "themoviedb",
                )
            }
        }
    }

    /** 拉取电视剧分季列表（`/api/v1/tmdb/seasons/{tmdb_id}`）。 */
    suspend fun fetchMediaSeasons(tmdbId: Int): List<MediaSeasonDto> {
        val resp = authedRequest(listOf("tmdb", "seasons", tmdbId.toString()), cancellable = true).getOrNull() ?: return emptyList()
        return parseOnDefault { parseSeasonArray(resp.body) }
    }

    /** 按任意数据源身份拉取剧集全部季信息（优先 TMDB，回落 `/api/v1/media/seasons`）。 */
    suspend fun fetchMediaSeasonsForItem(item: MediaCardItem): List<MediaSeasonDto> {
        item.tmdbId?.takeIf { it > 0 }?.let { tid ->
            val tmdbList = fetchMediaSeasons(tid)
            if (tmdbList.isNotEmpty()) return tmdbList
        }
        val identity = normalizeCanonicalMediaIdentity(
            source = item.source,
            mediaId = item.mediaId,
            tmdbId = item.tmdbId,
            doubanId = item.doubanId,
            bangumiId = item.bangumiId,
            imdbId = item.imdbId,
            tvdbId = item.tvdbId,
        )
        val query = buildList {
            if (identity != null) {
                add("media_source" to identity.first)
                add("media_id" to identity.second)
            } else if (item.title.isNotBlank()) {
                add("title" to item.title)
                if (item.year.isNotBlank()) add("year" to item.year)
            }
        }
        if (query.isEmpty()) return emptyList()
        val resp = authedRequest(listOf("media", "seasons"), query = query, cancellable = true).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        return parseOnDefault { parseSeasonArray(resp.body) }
    }

    /** 从接口数组中读取季信息，保留编号为零的特别篇。 */
    private fun parseSeasonArray(rawBody: String?): List<MediaSeasonDto> {
        return extractArray(rawBody).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val num = obj.int("season_number") ?: return@mapNotNull null
            if (num < 0) return@mapNotNull null
            val defaultName = if (num == 0) "特别篇" else "第 $num 季"
            MediaSeasonDto(
                seasonNumber = num,
                name = obj.str("name")?.takeIf { it.isNotBlank() } ?: defaultName,
                overview = obj.str("overview") ?: "",
                airDate = obj.str("air_date") ?: "",
                episodeCount = obj.int("episode_count") ?: 0,
                posterPath = resolveImageUrl(obj.str("poster_path"), maxWidth = 400),
                voteAverage = obj.dbl("vote_average") ?: 0.0,
            )
        }.sortedWith(compareBy<MediaSeasonDto> { it.seasonNumber == 0 }.thenBy { it.seasonNumber })
    }

    /** 拉取电视剧单季分集列表（`/api/v1/tmdb/{tmdb_id}/{season}`）。 */
    suspend fun fetchSeasonEpisodes(tmdbId: Int, seasonNumber: Int): List<MediaEpisodeDto> {
        val resp = authedRequest(listOf("tmdb", tmdbId.toString(), seasonNumber.toString()), cancellable = true).getOrNull() ?: return emptyList()
        return parseOnDefault { parseEpisodeArray(resp.body) }
    }

    /** 下拉刷新订阅列表时清空上线排期缓存。 */
    fun invalidateSubscribeAirSchedules() {
        subscribeAirScheduleCache.invalidate()
    }

    /** 读取已缓存的订阅上线排期（不发请求），用于卡片首帧直出。 */
    fun cachedSubscribeAirSchedule(item: SubscribeItemDto): SubscribeAirScheduleDto? =
        subscribeAirScheduleKey(item)?.let { subscribeAirScheduleCache.cached(it) }

    /**
     * 拉取订阅卡片上线排期：电影取 `GET media/{id}` 的 `release_date`；
     * 电视剧 TMDB 来源直接 `GET tmdb/{id}/{season}`，其它来源先经媒体详情换取 `tmdb_id`。
     * 失败返回 `null`（界面静默隐藏该行），成功结果按会话缓存。
     */
    suspend fun fetchSubscribeAirSchedule(item: SubscribeItemDto): SubscribeAirScheduleDto? {
        val key = subscribeAirScheduleKey(item) ?: return null
        return subscribeAirScheduleCache.load(key) {
            if (subscribeAirScheduleKey(item) != key) null else loadSubscribeAirSchedule(item, key)
        }?.takeIf { subscribeAirScheduleKey(item) == key }
    }

    /** 排期按实例及当前认证会话隔离，目标集变化时复用整季数据。 */
    private fun subscribeAirScheduleKey(item: SubscribeItemDto): String? {
        val auth = _session.value as? SessionState.Authenticated ?: return null
        if (item.mediaId.isBlank() || item.type !in setOf("电影", "电视剧")) return null
        return listOf(
            auth.serverUrl, synchronized(sessionLock) { sessionGeneration }.toString(), item.mediaSource, item.mediaId,
            item.type, item.season?.toString() ?: "-", item.episodeGroup.ifBlank { "-" },
        ).joinToString("|")
    }

    /** 使用原生鉴权通道查询排期；跨来源换取 TMDB 身份后再次校验会话。 */
    private suspend fun loadSubscribeAirSchedule(item: SubscribeItemDto, key: String): SubscribeAirScheduleDto? {
        /** 获取同来源媒体详情，供上映日期或跨来源 TMDB 身份使用。 */
        suspend fun media(): JsonObject? {
            val resp = authedRequest(
                segments = listOf("media", item.mediaId),
                query = listOf("media_source" to item.mediaSource, "type_name" to item.type),
            ).getOrNull() ?: return null
            if (resp.status !in 200..299) return null
            return extractObject(resp.body)
        }
        if (item.type == "电影") {
            val obj = media() ?: return null
            return SubscribeAirScheduleDto(releaseDate = obj.str("release_date"))
        }
        val season = item.season ?: return null
        val tmdbId = if (item.mediaSource == "themoviedb") {
            item.mediaId.substringAfterLast(':').toIntOrNull()
        } else {
            media()?.int("tmdb_id")
        } ?: return null
        if (subscribeAirScheduleKey(item) != key) return null
        val query = if (item.episodeGroup.isNotBlank()) listOf("episode_group" to item.episodeGroup) else emptyList()
        val resp = authedRequest(listOf("tmdb", tmdbId.toString(), season.toString()), query = query).getOrNull()
            ?: return null
        if (resp.status !in 200..299) return null
        val dates = extractArray(resp.body).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val number = obj.int("episode_number") ?: return@mapNotNull null
            obj.str("air_date")?.takeIf { it.isNotBlank() }?.let { number to it }
        }.toMap()
        return SubscribeAirScheduleDto(episodeAirDates = dates)
    }

    /** 智能拉取单季分集元数据（优先 TMDB，回落已入库条目的 `/api/v1/mediaserver/episode-metadata`）。 */
    suspend fun fetchSeasonEpisodesSmart(
        item: MediaCardItem,
        seasonNumber: Int,
        seriesItemId: String? = null,
        server: String? = null,
    ): List<MediaEpisodeDto> {
        val tmdbId = item.tmdbId ?: item.mediaId?.removePrefix("tmdb:")?.toIntOrNull()
        if (tmdbId != null && tmdbId > 0) {
            val eps = fetchSeasonEpisodes(tmdbId, seasonNumber)
            if (eps.isNotEmpty()) return eps
        }
        val sid = seriesItemId?.trim().orEmpty()
        if (sid.isNotEmpty()) {
            val q = buildList {
                add("itemid" to sid)
                add("season" to seasonNumber.toString())
                if (!server.isNullOrBlank()) add("server" to server)
            }
            val resp = authedRequest(listOf("mediaserver", "episode-metadata"), query = q).getOrNull()
            if (resp != null && resp.status in 200..299) {
                val parsed = parseEpisodeArray(resp.body)
                if (parsed.isNotEmpty()) return parsed
            }
        }
        return emptyList()
    }

    /** 解析单季的分集列表。 */
    private fun parseEpisodeArray(rawBody: String?): List<MediaEpisodeDto> {
        return extractArray(rawBody).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            MediaEpisodeDto(
                episodeNumber = obj.int("episode_number") ?: return@mapNotNull null,
                name = obj.str("name") ?: "",
                overview = obj.str("overview") ?: "",
                airDate = obj.str("air_date") ?: "",
                runtime = obj.int("runtime"),
                stillPath = resolveImageUrl(obj.str("still_path"), maxWidth = 600),
                voteAverage = obj.dbl("vote_average") ?: 0.0,
            )
        }.sortedBy { it.episodeNumber }
    }

    /** 查询已入库电视剧各季可播放单集映射（`GET /api/v1/mediaserver/episodes?itemid=...`）。 */
    suspend fun fetchPlayableSeriesEpisodes(
        seriesItemId: String,
        server: String? = null,
    ): Map<Int, Map<Int, String>> {
        val sid = seriesItemId.trim()
        if (sid.isEmpty()) return emptyMap()
        val q = buildList {
            add("itemid" to sid)
            if (!server.isNullOrBlank()) add("server" to server)
        }
        val resp = authedRequest(listOf("mediaserver", "episodes"), query = q).getOrNull() ?: return emptyMap()
        if (resp.status !in 200..299) return emptyMap()
        val dataObj = extractObject(resp.body) ?: return emptyMap()
        val result = mutableMapOf<Int, Map<Int, String>>()
        dataObj.forEach { (sKey, epMapEl) ->
            val sNum = sKey.toIntOrNull() ?: return@forEach
            val epObj = epMapEl.asObj() ?: return@forEach
            val inner = mutableMapOf<Int, String>()
            epObj.forEach { (eKey, idEl) ->
                val eNum = eKey.toIntOrNull() ?: return@forEach
                val epId = idEl.asPrim()?.content?.takeIf { it.isNotBlank() && it != "null" } ?: return@forEach
                inner[eNum] = epId
            }
            if (inner.isNotEmpty()) result[sNum] = inner
        }
        return result
    }

    /** 查询指定单季的可播放单集映射（`GET /api/v1/mediaserver/episodes/{itemid}/{season}`）。 */
    suspend fun fetchPlayableSeasonEpisodes(
        seriesItemId: String,
        seasonNumber: Int,
        server: String? = null,
    ): Map<Int, String> {
        val sid = seriesItemId.trim()
        if (sid.isEmpty()) return emptyMap()
        val q = if (!server.isNullOrBlank()) listOf("server" to server) else emptyList()
        val resp = authedRequest(
            segments = listOf("mediaserver", "episodes", sid, seasonNumber.toString()),
            query = q,
        ).getOrNull() ?: return emptyMap()
        if (resp.status !in 200..299) return emptyMap()
        val dataObj = extractObject(resp.body) ?: return emptyMap()
        val inner = mutableMapOf<Int, String>()
        dataObj.forEach { (eKey, idEl) ->
            val eNum = eKey.toIntOrNull() ?: return@forEach
            val epId = idEl.asPrim()?.content?.takeIf { it.isNotBlank() && it != "null" } ?: return@forEach
            inner[eNum] = epId
        }
        return inner
    }

    /** 查询远程媒体服务器已入库的季集编号集合（`POST /api/v1/mediaserver/exists_remote`）。 */
    suspend fun fetchRemoteExistingEpisodes(
        item: MediaCardItem,
        season: Int? = null,
    ): Map<Int, Set<Int>> {
        val identity = normalizeCanonicalMediaIdentity(
            source = item.source,
            mediaId = item.mediaId,
            tmdbId = item.tmdbId,
            doubanId = item.doubanId,
            bangumiId = item.bangumiId,
            imdbId = item.imdbId,
            tvdbId = item.tvdbId,
        )
        val payload = mutableMapOf<String, JsonElement>(
            "type" to JsonPrimitive("电视剧"),
            "title" to JsonPrimitive(item.title),
        )
        if (item.year.isNotBlank()) payload["year"] = JsonPrimitive(item.year)
        if (season != null) payload["season"] = JsonPrimitive(season)
        if (identity != null) {
            payload["media_source"] = JsonPrimitive(identity.first)
            payload["media_id"] = JsonPrimitive(identity.second)
        }
        item.tmdbId?.takeIf { it > 0 }?.let { payload["tmdbid"] = JsonPrimitive(it) }
        val resp = authedRequest(
            segments = listOf("mediaserver", "exists_remote"),
            method = "POST",
            body = JsonObject(payload).toString(),
            cancellable = true,
        ).getOrNull() ?: return emptyMap()
        if (resp.status !in 200..299) return emptyMap()
        return parseOnDefault {
            val dataObj = extractObject(resp.body) ?: return@parseOnDefault emptyMap()
            val out = mutableMapOf<Int, Set<Int>>()
            dataObj.forEach { (sKey, arrEl) ->
                val sNum = sKey.toIntOrNull() ?: return@forEach
                val eps = arrEl.asArr()?.mapNotNull { it.asPrim()?.intOrNull }?.toSet().orEmpty()
                if (eps.isNotEmpty()) out[sNum] = eps
            }
            out
        }
    }

    /** 并发拉取人物详情与代表作（支持 tmdb / douban / bangumi / anilist）。 */
    suspend fun fetchPersonDetail(person: MediaPersonDto): Pair<MediaPersonDto, List<MediaCardItem>> {
        val prefix = when (person.source.trim().lowercase()) {
            "douban" -> "douban"
            "bangumi", "bgm" -> "bangumi"
            "anilist" -> "anilist"
            else -> "tmdb"
        }
        if (person.id.isBlank()) return person to emptyList()
        return coroutineScope {
            val detailDef = async { authedRequest(listOf(prefix, "person", person.id), cancellable = true).getOrNull()?.body }
            val creditsDef = async { fetchMediaList(listOf(prefix, "person", "credits", person.id), listOf("page" to "1")) }
            val detailBody = detailDef.await()
            val enriched = parseOnDefault {
                val detailObj = extractObject(detailBody)
                if (detailObj != null) {
                    val rawPortrait = extractCardImageUrl(detailObj)
                    person.copy(
                        name = detailObj.str("name") ?: detailObj.str("title") ?: person.name,
                        biography = detailObj.str("biography") ?: detailObj.str("summary") ?: detailObj.str("description") ?: person.biography,
                        birthday = detailObj.str("birthday") ?: person.birthday,
                        placeOfBirth = detailObj.str("place_of_birth") ?: person.placeOfBirth,
                        department = detailObj.str("known_for_department") ?: detailObj.str("career") ?: person.department,
                        profilePath = resolveImageUrl(rawPortrait, maxWidth = 400) ?: person.profilePath,
                    )
                } else person
            }
            enriched to creditsDef.await()
        }
    }

    /** 拉取音乐发现四大榜单（豆瓣音乐 / 本周榜单 / 热门专辑 / 近期新发）。 */
    suspend fun fetchMusicFeed(feed: String, page: Int = 1): List<MusicAlbumDto> {
        val (segments, query) = buildMusicFeedEndpoint(feed, page)
        val resp = authedRequest(segments, query = query, cancellable = true).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        val fallbackSource = if (feed == "popular" || feed == "latest") "musicbrainz" else "douban"
        return parseOnDefault {
            extractArray(resp.body).mapNotNull { el ->
                parseMusicAlbumObj(el.asObj(), fallbackSource = fallbackSource)
            }.distinctMusicAlbums()
        }
    }

    /** 兼容旧音乐响应的标题后备值，并显式保留真实 ID 的有无供列表身份使用。 */
    private fun parseMusicAlbumObj(obj: JsonObject?, fallbackSource: String = "musicbrainz"): MusicAlbumDto? {
        if (obj == null) return null
        val title = obj.str("title") ?: obj.str("name") ?: return null
        val artistsList = obj["artists"].asArr()?.mapNotNull {
            it.asPrim()?.content?.takeIf { s -> s.isNotBlank() && s != "null" }
        }.orEmpty()
        val artistIdsList = obj["artist_ids"].asArr()?.mapNotNull {
            it.asPrim()?.content?.takeIf { s -> s.isNotBlank() && s != "null" }
        }.orEmpty()
        val serverId = sequenceOf("media_id", "douban_id", "id", "album_id")
            .mapNotNull { obj.str(it)?.takeIf(String::isNotBlank) }.firstOrNull()
        val primaryId = serverId ?: title
        val albumLookup = obj.str("album_id")?.takeIf { it.isNotBlank() } ?: primaryId
        val rawYear = obj.str("year") ?: obj.int("year")?.toString() ?: obj.str("release_date")?.take(4) ?: ""
        return MusicAlbumDto(
            id = primaryId,
            albumId = albumLookup,
            releaseId = obj.str("musicbrainz_release_id")?.takeIf { it.isNotBlank() },
            title = title,
            artist = obj.str("artist") ?: artistsList.firstOrNull() ?: obj.str("author") ?: obj.str("subtitle") ?: obj.str("original_title") ?: "",
            artistId = artistIdsList.firstOrNull() ?: obj.str("artist_id")?.takeIf { it.isNotBlank() },
            year = rawYear,
            albumType = obj.str("album_type").orEmpty(),
            totalTracks = obj.int("total_tracks") ?: 0,
            coverUrl = resolveImageUrl(obj.str("cover_url") ?: obj.str("poster_path") ?: obj.str("cover") ?: obj.str("image"), maxWidth = 500),
            source = obj.str("media_source")?.takeIf { it.isNotBlank() } ?: fallbackSource,
            voteAverage = obj.dbl("rating")?.takeIf { it > 0.0 } ?: obj.dbl("vote_average") ?: 0.0,
            overview = obj.str("overview") ?: "",
            hasServerIdentity = serverId != null,
        )
    }

    /** 拉取音乐专辑完整详情与分碟曲目清单（`GET /api/v1/music/album/{id}?media_source=...`）。 */
    suspend fun fetchMusicAlbumDetail(
        albumId: String,
        source: String,
        releaseId: String? = null,
    ): MusicAlbumDetailDto? {
        val cleanId = albumId.trim()
        if (cleanId.isEmpty()) return null
        val resolvedSource = source.ifBlank { "musicbrainz" }
        val query = buildList {
            add("media_source" to resolvedSource)
            if (!releaseId.isNullOrBlank()) {
                add("musicbrainz_release_id" to releaseId)
            }
        }
        val resp = authedRequest(listOf("music", "album", cleanId), query = query, cancellable = true).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        return parseOnDefault {
            val obj = extractObject(resp.body) ?: return@parseOnDefault null
            val artists = obj["artists"].asArr()?.mapNotNull {
                it.asPrim()?.content?.takeIf { s -> s.isNotBlank() && s != "null" }
            }.orEmpty()
            val artistIds = obj["artist_ids"].asArr()?.mapNotNull {
                it.asPrim()?.content?.takeIf { s -> s.isNotBlank() && s != "null" }
            }.orEmpty()
            val primaryArtist = obj.str("artist") ?: artists.firstOrNull().orEmpty()
            val tracks = obj["tracks"].asArr().orEmpty().mapIndexedNotNull { idx, trEl ->
                val tr = trEl.asObj() ?: return@mapIndexedNotNull null
                val trTitle = tr.str("title") ?: tr.str("name") ?: return@mapIndexedNotNull null
                val trArtists = tr["artists"].asArr()?.mapNotNull {
                    it.asPrim()?.content?.takeIf { s -> s.isNotBlank() && s != "null" }
                }.orEmpty()
                MusicTrackDto(
                    id = tr.str("media_id") ?: tr.str("id") ?: "$cleanId-${idx + 1}",
                    title = trTitle,
                    artist = tr.str("artist") ?: trArtists.firstOrNull() ?: primaryArtist,
                    discNumber = (tr.int("disc_number") ?: tr.int("medium_number") ?: 1).coerceAtLeast(1),
                    trackNumber = tr.int("track_number") ?: (idx + 1),
                    durationSeconds = (tr.int("duration") ?: ((tr.lng("duration_ms") ?: 0L) / 1000L).toInt()).coerceAtLeast(0),
                )
            }
            MusicAlbumDetailDto(
                id = obj.str("media_id") ?: obj.str("album_id") ?: cleanId,
                title = obj.str("title") ?: obj.str("name").orEmpty(),
                artist = primaryArtist,
                artists = artists,
                artistIds = artistIds,
                albumType = obj.str("album_type").orEmpty(),
                year = obj.str("year") ?: obj.int("year")?.toString() ?: obj.str("release_date")?.take(4).orEmpty(),
                totalTracks = obj.int("total_tracks") ?: tracks.size,
                coverUrl = resolveImageUrl(obj.str("cover_url") ?: obj.str("poster_path") ?: obj.str("cover") ?: obj.str("image"), maxWidth = 600),
                overview = obj.str("overview").orEmpty(),
                source = obj.str("media_source")?.takeIf { it.isNotBlank() } ?: resolvedSource,
                tracks = tracks,
            )
        }
    }

    /** 并发拉取音乐艺人资料及其专辑作品网格（`GET /api/v1/music/artist/{id}` + `/albums`）。 */
    suspend fun fetchMusicArtistDetail(
        artistId: String,
        source: String,
        fallbackName: String = "",
    ): MusicArtistDetailDto? = coroutineScope {
        val cleanId = artistId.trim()
        if (cleanId.isEmpty()) return@coroutineScope null
        val resolvedSource = source.ifBlank { "musicbrainz" }
        val q = listOf("media_source" to resolvedSource)
        val infoDeferred = async {
            authedRequest(listOf("music", "artist", cleanId), query = q, cancellable = true).getOrNull()
        }
        val albumsDeferred = async {
            authedRequest(listOf("music", "artist", cleanId, "albums"), query = q, cancellable = true).getOrNull()
        }
        val infoResp = infoDeferred.await()
        val albumsResp = albumsDeferred.await()
        parseOnDefault {
            val infoObj = if (infoResp != null && infoResp.status in 200..299) extractObject(infoResp.body) else null
            val parsedAlbums = if (albumsResp != null && albumsResp.status in 200..299) {
                extractArray(albumsResp.body).mapNotNull { el ->
                    parseMusicAlbumObj(el.asObj(), fallbackSource = resolvedSource)
                }.distinctMusicAlbums()
            } else {
                emptyList()
            }
            if (infoObj == null && parsedAlbums.isEmpty()) return@parseOnDefault null
            MusicArtistDetailDto(
                id = cleanId,
                name = infoObj?.str("name") ?: infoObj?.str("title") ?: fallbackName,
                country = infoObj?.str("country").orEmpty(),
                area = infoObj?.str("area").orEmpty(),
                lifeSpan = infoObj?.str("life_span").orEmpty(),
                imageUrl = resolveImageUrl(infoObj?.str("image_url") ?: infoObj?.str("poster_path") ?: infoObj?.str("image"), maxWidth = 480),
                overview = infoObj?.str("overview").orEmpty(),
                source = resolvedSource,
                albums = parsedAlbums,
            )
        }
    }

    /** 查询指定音乐专辑是否处于已订阅状态（`POST /api/v1/media/status`）。 */
    suspend fun checkMusicAlbumSubscribed(mediaSource: String, mediaId: String): Boolean {
        if (mediaId.isBlank()) return false
        val body = """[{"media_source":"${esc(mediaSource.ifBlank { "musicbrainz" })}","media_id":"${esc(mediaId)}","mtype":"音乐"}]"""
        val resp = authedRequest(listOf("media", "status"), method = "POST", body = body, cancellable = true).getOrNull() ?: return false
        if (resp.status !in 200..299) return false
        val first = extractArray(resp.body).firstOrNull()?.asObj() ?: return false
        return first.bool("subscribed") ?: false
    }

    /** 提交音乐专辑订阅（`POST /api/v1/subscribe/`），返回 `(是否成功, 提示文案, 订阅ID)`。 */
    suspend fun subscribeMusicAlbumFull(
        title: String,
        mediaSource: String,
        mediaId: String,
        year: String = "",
        totalTracks: Int = 0,
    ): Triple<Boolean, String, Int?> {
        if (mediaId.isBlank()) return Triple(false, "专辑缺少有效媒体标识", null)
        val body = buildJsonObject {
            put("name", title)
            put("type", "音乐")
            put("music_type", "album")
            put("media_source", mediaSource.ifBlank { "musicbrainz" })
            put("media_id", mediaId)
            if (year.isNotBlank()) put("year", year)
            if (totalTracks > 0) put("total_tracks", totalTracks)
        }
        return submitSubscription(body, isUpdate = false)
    }

    /** 提交音乐专辑订阅（`POST /api/v1/subscribe/`）。 */
    suspend fun subscribeMusicAlbum(
        title: String,
        mediaSource: String,
        mediaId: String,
        year: String = "",
        totalTracks: Int = 0,
    ): Pair<Boolean, String> {
        val (ok, msg, _) = subscribeMusicAlbumFull(title, mediaSource, mediaId, year, totalTracks)
        return ok to msg
    }

    /** 取消音乐专辑订阅（`DELETE /api/v1/subscribe/media/{mediaId}`）。 */
    suspend fun unsubscribeMusicAlbum(mediaSource: String, mediaId: String): Pair<Boolean, String> {
        if (mediaId.isBlank()) return false to "专辑缺少有效媒体标识"
        val resp = authedRequest(
            segments = listOf("subscribe", "media", mediaId),
            method = "DELETE",
            query = listOf(
                "media_source" to mediaSource.ifBlank { "musicbrainz" },
                "mtype" to "音乐",
            ),
        ).getOrNull() ?: return false to "网络请求失败"
        val msg = extractObject(resp.body)?.str("message")
            ?: if (resp.status in 200..299) "已取消专辑订阅" else "取消音乐订阅失败 (HTTP ${resp.status})"
        return (resp.status in 200..299) to msg
    }

    /**
     * 按成员可见的媒体服务器与账号绑定优先级聚合服务器列表，旧后端没有客户端接口时才回退管理配置。
     * 内置 30 秒会话级 TTL 缓存与并发在途去重，并在登出、切服或修改媒体服务器/绑定后即时失效。
     */
    private suspend fun orderedDiscoveryServers(): List<Pair<String, String>> {
        var joinDeferred: CompletableDeferred<List<Pair<String, String>>>? = null
        var ownedDeferred: CompletableDeferred<List<Pair<String, String>>>? = null
        var startingGen = 0L
        synchronized(sessionLock) {
            startingGen = sessionGeneration
            val cached = cachedDiscoveryServers
            if (cached != null && cached.generation == startingGen &&
                System.currentTimeMillis() - cached.fetchedAtMs < MEDIA_SERVER_DISCOVERY_CACHE_TTL_MS
            ) {
                return cached.value
            }
            val inFlight = inFlightDiscoveryServers
            if (inFlight != null && inFlight.first == startingGen) {
                joinDeferred = inFlight.second
            } else {
                ownedDeferred = CompletableDeferred<List<Pair<String, String>>>().also {
                    inFlightDiscoveryServers = startingGen to it
                }
            }
        }
        joinDeferred?.let { return it.await() }
        val deferred = ownedDeferred!!
        var resolved: List<Pair<String, String>> = emptyList()
        try {
            val (clients, bindingsResult) = coroutineScope {
                val clientsDef = async { fetchMediaServerClients().filter { it.name.isNotBlank() } }
                val bindingsDef = async { fetchMediaServerAccountBindings() }
                clientsDef.await() to bindingsDef.await()
            }
            val servers = clients.map { it.name to it.type.ifBlank { it.name } }.ifEmpty {
                fetchMediaServers().filter { it.enabled }.map { it.name to it.type }
            }
            val bound = bindingsResult.getOrDefault(emptyList())
                .filter { it.bound }.map { it.server }.toSet()
            val ordered = servers.distinctBy { it.first }.sortedByDescending { it.first in bound }
            resolved = ordered
            synchronized(sessionLock) {
                if (sessionGeneration == startingGen) {
                    cachedDiscoveryServers = TimedSessionCache(startingGen, ordered, System.currentTimeMillis())
                }
            }
            return ordered
        } finally {
            synchronized(sessionLock) {
                if (inFlightDiscoveryServers?.second === deferred) {
                    inFlightDiscoveryServers = null
                }
            }
            deferred.complete(resolved)
        }
    }

    /** 并发拉取所有已启用媒体服务器的真实「继续观看」列表（优先展示当前用户已绑定账号所在服务器，兼容非管理员读取客户端列表）。 */
    suspend fun fetchContinueWatching(): List<ContinueWatchingItem> {
        val servers = orderedDiscoveryServers()
        if (servers.isEmpty()) return emptyList()
        return coroutineScope {
            servers.map { (srv, srvType) ->
                async {
                    val resp = authedRequest(
                        listOf("mediaserver", "playing"),
                        query = listOf("server" to srv),
                        cancellable = true,
                    ).getOrNull()
                    parseOnDefault {
                        extractArray(resp?.body).mapNotNull { el ->
                            val obj = el.asObj() ?: return@mapNotNull null
                            val itemServerType = obj.str("server_type")?.takeIf { it.isNotBlank() } ?: srvType
                            if (isMusicContinueWatchingItem(
                                    type = obj.str("type") ?: obj.str("media_type"),
                                    itemType = obj.str("item_type"),
                                    serverType = itemServerType,
                                )
                            ) {
                                return@mapNotNull null
                            }
                            ContinueWatchingItem(
                                id = obj.str("id") ?: obj.str("item_id") ?: "",
                                title = obj.str("title") ?: obj.str("name") ?: "",
                                subtitle = obj.str("subtitle") ?: obj.str("episode_title") ?: "",
                                image = resolveImageUrl(
                                    obj.str("image") ?: obj.str("backdrop_path"),
                                    maxWidth = 720,
                                    useCookies = obj.bool("use_cookies") == true,
                                ),
                                percent = (obj.dbl("percent") ?: 0.0).roundToInt().coerceIn(0, 100),
                                server = obj.str("server") ?: srv,
                                serverType = itemServerType,
                                type = obj.str("type") ?: "电视剧",
                                link = obj.str("link"),
                                played = obj.strictBoolean("played"),
                                favorite = obj.strictBoolean("favorite"),
                            )
                        }
                    }
                }
            }.awaitAll().flatten().distinctBy { "${it.server}:${it.id}:${it.title}" }
        }
    }

    /** 并发拉取所有已启用媒体服务器的「最近入库」列表（优先展示当前用户已绑定账号所在服务器，兼容非管理员读取客户端列表）。 */
    suspend fun fetchMediaServerLatest(): List<MediaCardItem> {
        val servers = orderedDiscoveryServers()
        if (servers.isEmpty()) return emptyList()
        return coroutineScope {
            servers.map { (srv, srvType) ->
                async {
                    val resp = authedRequest(
                        listOf("mediaserver", "latest"),
                        query = listOf("server" to srv),
                        cancellable = true,
                    ).getOrNull()
                    parseOnDefault {
                        extractArray(resp?.body).mapNotNull { el ->
                            val obj = el.asObj() ?: return@mapNotNull null
                            val title = obj.str("title") ?: return@mapNotNull null
                            val itemId = obj.str("item_id") ?: obj.str("id")
                            val serverName = obj.str("server") ?: srv
                            val serverType = obj.str("server_type")?.takeIf { it.isNotBlank() } ?: srvType
                            val useCookies = obj.bool("use_cookies") == true
                            MediaCardItem(
                                title = title,
                                year = obj.str("year") ?: obj.str("subtitle")?.take(4) ?: "",
                                type = canonicalMediaType(obj.str("type")),
                                overview = obj.str("subtitle") ?: "",
                                posterPath = resolveImageUrl(obj.str("image"), maxWidth = 450, useCookies = useCookies),
                                backdropPath = resolveImageUrl(obj.str("image"), maxWidth = 900, useCookies = useCookies),
                                mediaId = itemId,
                                serverItemId = itemId,
                                serverName = serverName,
                                serverType = serverType,
                                source = serverName,
                                inLibrary = true,
                                serverItemType = obj.str("item_type") ?: obj.str("type"),
                                played = obj.bool("played"),
                                unplayedCount = obj.int("unplayed_count")?.takeIf { it >= 0 },
                                favorite = obj.strictBoolean("favorite"),
                                rawJson = obj.toString(),
                            )
                        }
                    }
                }
            }.awaitAll().flatten().distinctBy { "${it.serverName ?: it.source}:${it.serverItemId ?: it.resolvedId}" }
        }
    }

    /** 拉取当前用户收藏的媒体库条目列表（`GET /api/v1/mediaserver/favorites`），含实时剧集未看集数。 */
    suspend fun fetchMediaServerFavorites(count: Int = 20, page: Int = 1): List<MediaCardItem> =
        fetchFavoritePage(count, page)?.items.orEmpty()

    /** 按服务端原始条数判断是否还有下一页，读取失败返回 null，便于保留旧列表并重试。 */
    suspend fun fetchFavoritePage(count: Int = 20, page: Int = 1): ExploreSessionSnapshot? {
        val resp = authedRequest(
            listOf("mediaserver", "favorites"),
            query = listOf("count" to count.toString(), "page" to page.toString()),
        ).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val arr = extractArrayOrNull(resp.body) ?: return null
        val result = mutableListOf<MediaCardItem>()
        arr.forEach { el ->
            val obj = el.asObj() ?: return@forEach
            val title = obj.str("title") ?: return@forEach
            val itemId = obj.str("item_id") ?: obj.str("id")
            val serverName = obj.str("server").orEmpty()
            val serverType = obj.str("server_type").orEmpty()
            val useCookies = obj.bool("use_cookies") == true
            val genres = obj["genres"].asArr()?.mapNotNull { g ->
                when (g) {
                    is JsonPrimitive -> g.content.trim().takeIf { it != "null" && it.isNotBlank() }
                    is JsonObject -> g.str("name")?.trim()?.takeIf { it.isNotBlank() }
                    else -> null
                }
            }.orEmpty()
            val subtitleText = obj.str("subtitle")?.takeIf { it.isNotBlank() }
                ?: genres.take(2).joinToString(" / ").takeIf { it.isNotBlank() }
            val backdropRaw = obj.str("backdrop") ?: obj.str("thumb") ?: obj.str("image")
            result += MediaCardItem(
                title = title,
                year = obj.str("year") ?: obj.str("subtitle")?.take(4) ?: "",
                type = canonicalMediaType(obj.str("type")),
                overview = subtitleText ?: "",
                posterPath = resolveImageUrl(obj.str("image"), maxWidth = 450, useCookies = useCookies),
                backdropPath = resolveImageUrl(backdropRaw, maxWidth = 720, useCookies = useCookies),
                mediaId = itemId,
                serverItemId = itemId,
                serverName = serverName,
                serverType = serverType,
                source = serverName,
                inLibrary = true,
                serverItemType = obj.str("item_type") ?: obj.str("type"),
                played = obj.bool("played"),
                unplayedCount = obj.int("unplayed_count")?.takeIf { it >= 0 },
                favorite = obj.strictBoolean("favorite") ?: true,
                subtitle = subtitleText,
                rawJson = obj.toString(),
            )
        }
        return ExploreSessionSnapshot(
            items = result.distinctBy { (it.serverName ?: it.source) to (it.serverItemId ?: it.resolvedId) },
            page = page, hasMore = arr.size >= count,
        )
    }

    /** 设置当前用户对指定媒体服务器条目的收藏状态（`POST /api/v1/mediaserver/favorite`）。 */
    suspend fun setMediaServerFavorite(
        server: String,
        itemId: String,
        favorite: Boolean,
        title: String? = null,
        serverType: String? = null,
        itemType: String? = null,
        mediaType: String? = null,
        year: String? = null,
        link: String? = null,
        useCookies: Boolean? = null,
    ): Result<Boolean> {
        val auth = _session.value as? SessionState.Authenticated
            ?: return Result.failure(IllegalStateException("未登录"))
        val payload = buildJsonObject {
            put("server", server)
            put("item_id", itemId)
            put("favorite", favorite)
            title?.takeIf { it.isNotBlank() }?.let { put("title", it) }
            serverType?.takeIf { it.isNotBlank() }?.let { put("server_type", it) }
            itemType?.takeIf { it.isNotBlank() }?.let { put("item_type", it) }
            mediaType?.takeIf { it.isNotBlank() }?.let { put("media_type", it) }
            year?.takeIf { it.isNotBlank() }?.let { put("year", it) }
            link?.takeIf { it.isNotBlank() }?.let { put("link", it) }
            useCookies?.let { put("use_cookies", it) }
        }
        val response = authedRequest(
            listOf("mediaserver", "favorite"),
            method = "POST",
            body = payload.toString(),
            expectedSession = auth,
        ).getOrElse { return Result.failure(it) }
        if (_session.value != auth) return Result.failure(IllegalStateException("请求所属会话已切换"))
        val receipt = runCatching { json.parseToJsonElement(response.body).asObj() }.getOrNull()
        val confirmed = receipt?.strictBoolean("data")
        if (response.status !in 200..299 || receipt?.strictBoolean("success") != true || confirmed == null) {
            return Result.failure(IllegalStateException(parseApiErrorDetail(response.body) ?: "收藏操作失败"))
        }
        _favoriteChanges.tryEmit(server to itemId)
        return Result.success(confirmed)
    }

    /** 统一读取媒体列表并切换到默认计算线程转换为卡片模型。 */
    private suspend fun fetchMediaList(segments: List<String>, query: List<Pair<String, String>>): List<MediaCardItem> {
        val resp = authedRequest(segments, query = query, cancellable = true).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        return parseOnDefault { extractArray(resp.body).mapNotNull { parseMediaCard(it) } }
    }

    /** 从媒体/人物/音乐 JSON 对象中按优先级提取主海报、封面或头像地址（兼容嵌套 `avatar` 与 `images` 对象）。 */
    private fun extractCardImageUrl(obj: JsonObject): String? {
        val direct = obj.str("poster_path")
            ?: obj.str("poster")
            ?: obj.str("cover_url")
            ?: obj.str("image_url")
            ?: obj.str("profile_path")
            ?: obj.str("image")
        if (!direct.isNullOrBlank()) return direct
        obj["avatar"]?.let { av ->
            when (av) {
                is JsonPrimitive -> av.content.takeIf { it != "null" && it.isNotBlank() }?.let { return it }
                is JsonObject -> {
                    (av.str("large") ?: av.str("normal") ?: av.str("medium") ?: av.str("small") ?: av.str("url"))
                        ?.takeIf { it.isNotBlank() }?.let { return it }
                }
                else -> Unit
            }
        }
        obj["images"]?.asObj()?.let { imgs ->
            (imgs.str("large") ?: imgs.str("common") ?: imgs.str("medium") ?: imgs.str("normal") ?: imgs.str("small") ?: imgs.str("grid"))
                ?.takeIf { it.isNotBlank() }?.let { return it }
        }
        return null
    }

    /** 从接口中的媒体对象提取卡片展示字段。 */
    private fun parseMediaCard(el: JsonElement): MediaCardItem? {
        val obj = el.asObj() ?: return null
        val title = obj.str("title") ?: obj.str("name") ?: obj.str("share_title") ?: return null
        val explicitGenres = obj["genres"].asArr()?.mapNotNull { g ->
            when (g) {
                is JsonPrimitive -> g.content.takeIf { it != "null" && it.isNotBlank() }
                is JsonObject -> g.str("name")
                else -> null
            }
        }.orEmpty()
        val mappedGenreIds = obj["genre_ids"].asArr()?.mapNotNull { gid ->
            gid.asPrim()?.intOrNull?.let { TMDB_GENRE_ID_TO_ZH[it] }
        }.orEmpty()
        val genres = explicitGenres.ifEmpty { mappedGenreIds }

        val tmdbId = obj.int("tmdb_id") ?: obj.int("tmdbid") ?: obj.str("tmdb_id")?.toIntOrNull()
        val doubanId = obj.str("douban_id") ?: obj.str("doubanid")
        val bangumiId = obj.int("bangumi_id") ?: obj.int("bangumiid") ?: obj.str("bangumi_id")?.toIntOrNull()
        val imdbId = obj.str("imdb_id") ?: obj.str("imdbid")
        val tvdbId = obj.str("tvdb_id") ?: obj.str("tvdbid") ?: obj.int("tvdb_id")?.toString()
        val collectionId = obj.str("collection_id")?.takeIf { it.isNotBlank() }
            ?: obj.int("collection_id")?.toString()
        val musicType = obj.str("music_type")?.takeIf { it.isNotBlank() }
        val albumId = obj.str("album_id")?.takeIf { it.isNotBlank() }
        val rawMediaId = obj.str("media_id") ?: obj.str("id") ?: collectionId ?: albumId
        val rawSrc = obj.str("media_source") ?: obj.str("source")
        val canonicalIdentity = normalizeCanonicalMediaIdentity(
            source = rawSrc,
            mediaId = rawMediaId,
            tmdbId = tmdbId,
            doubanId = doubanId,
            bangumiId = bangumiId,
            imdbId = imdbId,
            tvdbId = tvdbId,
        )
        val src = canonicalIdentity?.first ?: normalizeMediaSource(rawSrc) ?: rawSrc ?: "themoviedb"
        val cleanMediaId = canonicalIdentity?.second ?: rawMediaId
        val cachedLogo = mediaLogoCache["$src:${tmdbId ?: cleanMediaId}"]
        val serverName = obj.str("server")?.takeIf { it.isNotBlank() }
        val serverItemId = obj.str("item_id")?.takeIf { it.isNotBlank() }
            ?: (if (serverName != null) obj.str("id")?.takeIf { it.isNotBlank() } else null)
        val rawTypeStr = (obj.str("type") ?: obj.str("media_type") ?: obj.str("item_type"))?.trim().orEmpty()
        val resolvedType = when {
            rawTypeStr.equals("collection", ignoreCase = true) || rawTypeStr == "合集" || !collectionId.isNullOrBlank() -> "合集"
            rawTypeStr.equals("person", ignoreCase = true) || rawTypeStr == "人物" -> "人物"
            !musicType.isNullOrBlank() || !albumId.isNullOrBlank() -> "音乐"
            else -> canonicalMediaType(rawTypeStr)
        }
        val artistText = obj.str("artist")?.takeIf { it.isNotBlank() }
            ?: obj["artists"].asArr()?.mapNotNull { a ->
                when (a) {
                    is JsonPrimitive -> a.content.takeIf { it != "null" && it.isNotBlank() }
                    is JsonObject -> a.str("name") ?: a.str("title")
                    else -> null
                }
            }?.joinToString(" / ")?.takeIf { it.isNotBlank() }

        return MediaCardItem(
            title = title,
            year = obj.str("year") ?: obj.str("release_date")?.take(4) ?: obj.str("first_air_date")?.take(4) ?: "",
            type = resolvedType,
            overview = obj.str("overview") ?: obj.str("description") ?: obj.str("summary") ?: "",
            posterPath = resolveImageUrl(extractCardImageUrl(obj), maxWidth = 500),
            backdropPath = resolveImageUrl(obj.str("backdrop_path") ?: obj.str("backdrop"), maxWidth = 1080),
            voteAverage = obj.dbl("vote_average") ?: obj.dbl("vote") ?: obj.dbl("rating") ?: 0.0,
            source = src,
            tmdbId = tmdbId ?: (if (src == "themoviedb" && collectionId.isNullOrBlank()) cleanMediaId?.toIntOrNull() else null),
            doubanId = doubanId ?: (if (src == "douban") cleanMediaId else null),
            bangumiId = bangumiId ?: (if (src == "bangumi") cleanMediaId?.toIntOrNull() else null),
            imdbId = imdbId,
            tvdbId = tvdbId,
            mediaIdPrefix = obj.str("mediaid_prefix"),
            mediaId = cleanMediaId,
            collectionId = collectionId,
            musicType = musicType,
            albumId = albumId,
            season = obj.int("season") ?: obj.int("season_number"),
            serverItemId = serverItemId,
            serverName = serverName,
            serverType = obj.str("server_type")?.takeIf { it.isNotBlank() },
            logoPath = resolveImageUrl(obj.str("logo_path"), maxWidth = 720) ?: cachedLogo,
            genres = genres,
            runtime = obj.int("runtime"),
            numberOfSeasons = obj.int("number_of_seasons") ?: obj.int("season_count"),
            contentRating = obj.str("content_rating") ?: obj.str("official_rating"),
            releaseDate = obj.str("release_date") ?: obj.str("first_air_date") ?: obj.str("premiere_date"),
            inLibrary = obj.bool("in_library") ?: (serverItemId != null),
            subtitle = artistText ?: obj.str("subtitle") ?: obj.str("known_for_department"),
            popularityCount = obj.int("count") ?: 0,
            shareUser = obj.str("share_user"),
            shareComment = obj.str("share_comment"),
            rawJson = obj.toString(),
        )
    }

    // ==================== 社区勋章 ====================

    /** 获取 `/api/v1/github/community` 原始 JSON（供 `:core-medal3d` 直接解码 `CommunityProfile`）。 */
    suspend fun fetchCommunityProfileJson(refresh: Boolean = false): String? {
        val query = if (refresh) listOf("refresh" to "true") else emptyList()
        val resp = authedRequest(listOf("github", "community"), query = query).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val obj = extractObject(resp.body) ?: return null
        return obj.toString()
    }

    // ==================== 订阅 / 日历 / 社区 ====================

    /** 解码订阅身份及逐集事实，兼容旧服务端将 note 存为 JSON 字符串。 */
    private fun parseSubscribeItem(obj: JsonObject): SubscribeItemDto? {
        val name = obj.str("name") ?: return null
        val rawSrc = obj.str("media_source") ?: "themoviedb"
        val rawMediaId = obj.str("media_id") ?: obj.int("tmdbid")?.toString() ?: ""
        val normIdentity = normalizeCanonicalMediaIdentity(source = rawSrc, mediaId = rawMediaId)
        return SubscribeItemDto(
            id = obj.int("id") ?: 0,
            name = name,
            year = obj.str("year") ?: "",
            type = canonicalMediaType(obj.str("type")),
            season = obj.int("season"),
            poster = resolveImageUrl(obj.str("poster"), maxWidth = 400),
            backdrop = resolveImageUrl(obj.str("backdrop"), maxWidth = 900),
            vote = obj.dbl("vote") ?: 0.0,
            state = obj.str("state") ?: "R",
            totalEpisode = obj.int("total_episode") ?: 0,
            lackEpisode = obj.int("lack_episode") ?: 0,
            mediaSource = normIdentity?.first ?: normalizeMediaSource(rawSrc) ?: rawSrc,
            mediaId = normIdentity?.second ?: rawMediaId,
            quality = obj.str("quality") ?: "",
            resolution = obj.str("resolution") ?: "",
            effect = obj.str("effect") ?: "",
            audioQuality = obj.str("audio_quality") ?: "",
            audioFormat = obj.str("audio_format") ?: "",
            minBitrate = obj.int("min_bitrate") ?: 0,
            minBitDepth = obj.int("min_bit_depth") ?: 0,
            minSampleRate = obj.int("min_sample_rate") ?: 0,
            bestVersion = (obj.int("best_version") ?: 0) == 1 || obj.bool("best_version") == true,
            bestVersionFull = (obj.int("best_version_full") ?: 0) == 1 || obj.bool("best_version_full") == true,
            sites = obj["sites"].asArr()?.mapNotNull { it.asPrim()?.intOrNull } ?: emptyList(),
            filterGroups = obj["filter_groups"].asArr()?.mapNotNull { it.asPrim()?.content?.takeIf { s -> s != "null" } } ?: emptyList(),
            searchImdbId = (obj.int("search_imdbid") ?: 0) == 1 || obj.bool("search_imdbid") == true,
            showEditDialog = isEnabledFlag(obj["show_edit_dialog"]),
            searchInterval = obj.int("search_interval"),
            keyword = obj.str("keyword") ?: "",
            savePath = obj.str("save_path") ?: "",
            include = obj.str("include") ?: "",
            exclude = obj.str("exclude") ?: "",
            mediaCategory = obj.str("media_category") ?: "",
            customWords = obj.str("custom_words") ?: "",
            date = obj.str("date") ?: "",
            lastUpdate = obj.str("last_update") ?: "",
            username = obj.str("username") ?: "",
            description = obj.str("description") ?: "",
            startEpisode = obj.int("start_episode"),
            downloader = obj.str("downloader") ?: "",
            episodeGroup = obj.str("episode_group") ?: "",
            completedEpisode = obj.int("completed_episode"),
            note = (obj["note"].asArr() ?: obj["note"].asPrim()?.content?.let {
                runCatching { json.parseToJsonElement(it).asArr() }.getOrNull()
            })?.mapNotNull { it.asPrim()?.intOrNull } ?: emptyList(),
            currentPriority = obj.int("current_priority"),
            episodePriority = obj["episode_priority"].asObj()
                ?.mapNotNull { (key, value) -> value.asPrim()?.intOrNull?.let { key to it } }
                ?.toMap()
                ?: emptyMap(),
            rawJson = obj.toString(),
        )
    }

    /** 分页拉取服务端筛选、搜索与排序后的订阅列表；连接旧版后端时自动回退至全量列表本地切片。 */
    suspend fun fetchSubscriptionsPage(
        page: Int,
        count: Int = 20,
        type: String? = null,
        status: String? = null,
        keyword: String? = null,
        sortMode: SubscribeSortMode = SubscribeSortMode.DATE_DESC,
        customOrderIds: List<Int> = emptyList(),
    ): SubscribePageResult {
        val safePage = page.coerceAtLeast(1)
        val safeCount = count.coerceIn(1, 200)
        val cleanKeyword = keyword?.trim().orEmpty()
        val query = buildList {
            add("page" to safePage.toString())
            add("count" to safeCount.toString())
            add("sort_by" to sortMode.serverSortBy)
            add("sort_order" to sortMode.serverSortOrder)
            type?.takeIf { it.isNotBlank() && it != "all" }?.let { add("type" to it) }
            status?.takeIf { it.isNotBlank() && it != "all" }?.let { add("status" to it) }
            if (cleanKeyword.isNotEmpty()) add("keyword" to cleanKeyword)
        }
        val resp = authedRequest(listOf("subscribe", "page"), query = query, cancellable = true).getOrNull()
        if (resp != null && resp.status in 200..299) {
            val parsed = parseOnDefault {
                val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
                val dataObj = root?.get("data").asObj() ?: root
                if (dataObj == null || dataObj["items"] == null) return@parseOnDefault null
                val pageItems = dataObj["items"].asArr().orEmpty().mapNotNull { el ->
                    el.asObj()?.let(::parseSubscribeItem)
                }
                val countsObj = dataObj["type_counts"].asObj()
                val counts = SubscribeTypeCountsDto(
                    all = countsObj?.int("all") ?: 0,
                    movie = countsObj?.int("movie") ?: 0,
                    tv = countsObj?.int("tv") ?: 0,
                    music = countsObj?.int("music") ?: 0,
                )
                SubscribePageResult(
                    items = pageItems,
                    total = dataObj.int("total") ?: pageItems.size,
                    page = dataObj.int("page") ?: safePage,
                    count = dataObj.int("count") ?: safeCount,
                    hasMore = dataObj.bool("has_more") ?: false,
                    typeCounts = counts,
                )
            }
            if (parsed != null) return parsed
        }
        // 兼容旧版后端未提供 `/subscribe/page` 时回退全量列表并按相同条件本地筛选排序切片。
        val all = fetchSubscriptions(forceRefresh = safePage == 1)
        val counts = SubscribeTypeCountsDto(
            all = all.size,
            movie = all.count { it.type == "电影" },
            tv = all.count { it.type == "电视剧" },
            music = all.count { it.type == "音乐" },
        )
        val lowered = cleanKeyword.lowercase()
        val matched = all.filter { sub ->
            if (!type.isNullOrBlank() && type != "all" && sub.type != type) return@filter false
            when (status) {
                "active" -> if (sub.state == "S") return@filter false
                "paused" -> if (sub.state != "S") return@filter false
                "pending" -> if (sub.state != "P") return@filter false
                "best_version" -> if (!sub.bestVersion) return@filter false
            }
            if (lowered.isNotEmpty()) {
                val hit = sub.name.lowercase().contains(lowered) ||
                    sub.year.lowercase().contains(lowered) ||
                    sub.username.lowercase().contains(lowered) ||
                    sub.type.lowercase().contains(lowered) ||
                    sub.description.lowercase().contains(lowered)
                if (!hit) return@filter false
            }
            true
        }
        val orderMap = customOrderIds.withIndex().associate { (idx, id) -> id to idx }
        val sorted = SubscribeSort.sort(matched, sortMode, orderMap)
        val start = (safePage - 1) * safeCount
        val slice = if (start < sorted.size) sorted.subList(start, minOf(start + safeCount, sorted.size)) else emptyList()
        return SubscribePageResult(
            items = slice,
            total = sorted.size,
            page = safePage,
            count = safeCount,
            hasMore = start + slice.size < sorted.size,
            typeCounts = counts,
        )
    }

    /** 读取当前用户指定键名的订阅自定义顺序配置（`GET /api/v1/user/config/{key}`）。 */
    suspend fun fetchUserConfigOrder(key: String): List<Int> {
        val resp = authedRequest(listOf("user", "config", key), cancellable = true).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        return parseOnDefault {
            val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
            val dataObj = root?.get("data").asObj() ?: root
            val values = dataObj?.get("value").asArr().orEmpty()
            values.mapNotNull { entry ->
                entry.asObj()?.int("id") ?: entry.asPrim()?.intOrNull
            }
        }
    }

    /** 保存当前用户指定键名的订阅自定义顺序配置（`POST /api/v1/user/config/{key}`）。 */
    suspend fun saveUserConfigOrder(key: String, ids: List<Int>): Boolean {
        val payload = JsonArray(ids.map { id -> buildJsonObject { put("id", id) } }).toString()
        val resp = authedRequest(
            segments = listOf("user", "config", key),
            method = "POST",
            body = payload,
            cancellable = true,
        ).getOrNull() ?: return false
        if (resp.status !in 200..299) return false
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        return root?.bool("success") != false
    }

    /** 拉取订阅列表；小组件严格模式下 HTTP 或响应格式失败会抛出异常，避免把空列表误作新快照。 */
    suspend fun fetchSubscriptions(forceRefresh: Boolean = true, strictWidget: Boolean = false): List<SubscribeItemDto> {
        if (strictWidget) {
            val resp = widgetResponseOrThrow(listOf("subscribe"), trailingSlash = true)
            val parsed = parseOnDefault {
                require(hasArrayPayload(resp.body)) { "订阅响应格式无效" }
                extractArray(resp.body).mapNotNull { el -> el.asObj()?.let(::parseSubscribeItem) }
            }
            cachedSubscriptions = parsed
            cachedSubscriptionsAtMs = System.currentTimeMillis()
            return parsed
        }
        if (!forceRefresh) {
            cachedSubscriptions?.let { return it }
        }
        val resp = authedRequest(listOf("subscribe"), trailingSlash = true, cancellable = true).getOrNull()
            ?: return cachedSubscriptions ?: emptyList()
        if (resp.status !in 200..299) return cachedSubscriptions ?: emptyList()
        val parsed = parseOnDefault {
            extractArray(resp.body).mapNotNull { el ->
                el.asObj()?.let(::parseSubscribeItem)
            }
        }
        cachedSubscriptions = parsed
        cachedSubscriptionsAtMs = System.currentTimeMillis()
        return parsed
    }

    /** 按策略顺序加载当前媒体类别，兼容旧版按名称索引的对象。 */
    suspend fun fetchSubscriptionCategories(type: String): List<String> {
        val root = readEditableResource(listOf("media", "category")).getOrNull().asObj() ?: return emptyList()
        val values = root[canonicalMediaType(type)]
        val names = values.asArr()?.mapNotNull { it.asPrim()?.takeIf { value -> value.isString }?.content }
            ?: values.asObj()?.keys.orEmpty()
        return names.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
    }

    /** 仅按 TMDB 剧集身份读取分组，保存时使用原始 ID，名称和季集数只用于展示。 */
    suspend fun fetchSubscriptionEpisodeGroups(item: SubscribeItemDto): List<Pair<String, String>> {
        val id = item.mediaId.trim()
        if (!isTvType(item.type) || normalizeMediaSource(item.mediaSource) != "themoviedb" ||
            !id.matches(Regex("[1-9][0-9]*"))) return emptyList()
        val groups = readEditableResource(listOf("media", "groups", id)).getOrNull().asArr().orEmpty()
        return groups.mapNotNull { entry ->
            val group = entry.asObj() ?: return@mapNotNull null
            val key = group["id"].asPrim()?.takeIf { it.isString || it.intOrNull != null }?.content?.trim()
                ?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val name = group.str("name")?.takeIf { it.isNotBlank() } ?: key
            val seasons = group.int("group_count") ?: 0
            val episodes = group.int("episode_count") ?: 0
            key to (name + "（" + seasons + " 季 · " + episodes + " 集）")
        }.distinctBy { it.first }
    }

    /** 按订阅 ID 拉取单条订阅完整规则详情（`GET /api/v1/subscribe/{id}`）。 */
    suspend fun fetchSubscriptionDetail(id: Int): SubscribeItemDto? {
        if (id <= 0) return null
        val obj = readEditableResource(listOf("subscribe", id.toString())).getOrNull().asObj() ?: return null
        if (obj.int("id") != id || obj.str("name").isNullOrBlank() || obj.str("type").isNullOrBlank()) return null
        return parseSubscribeItem(obj)
    }

    /** 查询指定媒体类型的默认订阅规则中是否开启「订阅时弹出更多规则编辑框」（对齐 Web `show_edit_dialog`）。 */
    suspend fun shouldShowEditDialogOnSubscribe(mediaType: String): Boolean {
        val key = defaultSubscribeConfigKey(mediaType) ?: return false
        val resp = authedRequest(listOf("system", "setting", "public", key)).getOrNull() ?: return false
        if (resp.status !in 200..299) return false
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull() ?: return false
        if (root.bool("success") == false) return false
        val dataObj = root["data"].asObj() ?: root
        val valueObj = dataObj["value"].asObj() ?: dataObj
        return isEnabledFlag(valueObj["show_edit_dialog"])
    }

    /** 读取完整默认订阅规则；失败保持未知，不生成可保存的默认草稿。 */
    suspend fun fetchDefaultSubscribeConfig(mediaType: String): Result<SubscribeItemDto> {
        val canonical = canonicalMediaType(mediaType)
        val key = defaultSubscribeConfigKey(canonical) ?: return Result.failure(IllegalArgumentException("不支持的媒体类型"))
        val value = fetchEditableSettingValue(key, public = true).getOrElse { return Result.failure(it) }
        if (value != JsonNull && value !is JsonObject) return Result.failure(IllegalStateException("默认订阅规则格式错误"))
        val defaults = value.asObj().orEmpty().toMutableMap()
        val listsValid = listOf("sites", "filter_groups").all { field ->
            val entry = defaults[field]
            entry == null || entry == JsonNull || entry is JsonArray && entry.all {
                if (field == "sites") it.asPrim()?.takeUnless { it.isString }?.intOrNull != null else it.asPrim()?.isString == true
            }
        }
        val primitiveFields = listOf("quality", "resolution", "effect", "audio_quality", "audio_format", "downloader", "save_path", "include", "exclude",
            "search_interval", "min_bitrate", "min_bit_depth", "min_sample_rate", "best_version", "best_version_full", "search_imdbid", "show_edit_dialog")
        if (!listsValid || primitiveFields.any { defaults[it] != null && defaults[it] !is JsonPrimitive }) {
            return Result.failure(IllegalStateException("默认订阅规则字段格式错误，请重试"))
        }
        defaults["name"] = JsonPrimitive(canonical)
        val parsed = parseSubscribeItem(JsonObject(defaults)) ?: return Result.failure(IllegalStateException("默认订阅规则格式错误"))
        return Result.success(parsed.copy(id = 0, name = canonical, type = canonical, rawJson = value.asObj()?.toString() ?: "{}"))
    }

    /** 将界面支持的默认规则字段转换为可比较值，避免改写未编辑或未知字段。 */
    private fun defaultSubscribeEditableValues(canonical: String, item: SubscribeItemDto): Map<String, JsonElement> {
        val values = mutableMapOf<String, JsonElement>(
            "type" to JsonPrimitive(canonical),
            "sites" to JsonArray(item.sites.sorted().map { JsonPrimitive(it) }),
            "filter_groups" to JsonArray(item.filterGroups.map { JsonPrimitive(it) }),
            "best_version" to JsonPrimitive(item.bestVersion),
            "best_version_full" to JsonPrimitive(item.bestVersion && item.bestVersionFull),
            "search_imdbid" to JsonPrimitive(item.searchImdbId),
            "show_edit_dialog" to JsonPrimitive(item.showEditDialog),
            "downloader" to JsonPrimitive(item.downloader.trim()),
            "save_path" to if (item.savePath.trim().isEmpty()) kotlinx.serialization.json.JsonNull else JsonPrimitive(item.savePath.trim()),
            "search_interval" to if ((item.searchInterval ?: 0) > 0) JsonPrimitive(item.searchInterval!!) else kotlinx.serialization.json.JsonNull,
            "include" to JsonPrimitive(item.include.trim()),
            "exclude" to JsonPrimitive(item.exclude.trim()),
        )
        if (canonical == "音乐") {
            values["audio_quality"] = if (item.audioQuality.isBlank()) kotlinx.serialization.json.JsonNull else JsonPrimitive(item.audioQuality)
            values["audio_format"] = if (item.audioFormat.isBlank()) kotlinx.serialization.json.JsonNull else JsonPrimitive(item.audioFormat)
            values["min_bitrate"] = if (item.minBitrate > 0) JsonPrimitive(item.minBitrate) else kotlinx.serialization.json.JsonNull
            values["min_bit_depth"] = if (item.minBitDepth > 0) JsonPrimitive(item.minBitDepth) else kotlinx.serialization.json.JsonNull
            values["min_sample_rate"] = if (item.minSampleRate > 0) JsonPrimitive(item.minSampleRate) else kotlinx.serialization.json.JsonNull
        } else {
            values["quality"] = JsonPrimitive(normalizeSubscribeFilterOption("quality", item.quality))
            values["resolution"] = JsonPrimitive(normalizeSubscribeFilterOption("resolution", item.resolution))
            values["effect"] = JsonPrimitive(normalizeSubscribeFilterOption("effect", item.effect))
        }
        return values
    }

    /** 只合入实际编辑的默认订阅字段，保留服务端原始配置；明确成功回执后才关闭草稿。 */
    suspend fun saveDefaultSubscribeConfig(mediaType: String, item: SubscribeItemDto): Pair<Boolean, String> {
        val canonical = canonicalMediaType(mediaType)
        val key = defaultSubscribeConfigKey(canonical) ?: return false to "不支持的媒体类型"
        if (item.rawJson.isBlank()) return false to "请先成功读取默认订阅规则"
        val original = runCatching { json.parseToJsonElement(item.rawJson).asObj() }.getOrNull()
            ?: return false to "默认订阅规则原值无效，请重新读取"
        val baseline = parseSubscribeItem(JsonObject(original + ("name" to JsonPrimitive(canonical))))
            ?: return false to "默认订阅规则原值无效，请重新读取"
        val previousValues = defaultSubscribeEditableValues(canonical, baseline)
        val changed = defaultSubscribeEditableValues(canonical, item).filter { (field, value) -> previousValues[field] != value }
        if (changed.isEmpty()) return true to "没有需要保存的修改"
        val body = JsonObject(original + changed).toString()
        val resp = authedRequest(listOf("system", "setting", key), method = "POST", body = body)
            .getOrNull() ?: return false to "网络请求失败，草稿已保留"
        val rootObj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = resp.status in 200..299 && rootObj?.get("success") == JsonPrimitive(true)
        val msg = rootObj?.str("message")?.takeIf { it.isNotBlank() }
            ?: if (ok) "${canonical}默认订阅规则已保存" else "保存默认订阅规则失败（HTTP ${resp.status}），草稿已保留"
        return ok to msg
    }

    /** 拉取订阅关联的下载与入库文件详情（`GET /api/v1/subscribe/files/{subscribe_id}`）。 */
    suspend fun fetchSubscribeFilesInfo(subscribeId: Int): SubscribeFilesInfoDto? {
        if (subscribeId <= 0) return null
        val resp = authedRequest(listOf("subscribe", "files", subscribeId.toString())).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val rootObj = extractObject(resp.body) ?: return null
        val sub = rootObj["subscribe"].asObj()?.let(::parseSubscribeItem)
        val episodesObj = rootObj["episodes"].asObj()
        val groups = episodesObj?.entries?.mapNotNull { (keyStr, valEl) ->
            val epObj = valEl.asObj() ?: return@mapNotNull null
            val epKey = keyStr.trim().toIntOrNull() ?: 0
            val downloads = epObj["download"].asArr().orEmpty().mapNotNull { dEl ->
                val dObj = dEl.asObj() ?: return@mapNotNull null
                SubscribeDownloadFileDto(
                    torrentTitle = dObj.str("torrent_title").orEmpty(),
                    siteName = dObj.str("site_name").orEmpty(),
                    downloader = dObj.str("downloader").orEmpty(),
                    hash = dObj.str("hash").orEmpty(),
                    filePath = dObj.str("file_path").orEmpty(),
                )
            }
            val libraries = epObj["library"].asArr().orEmpty().mapNotNull { lEl ->
                val lObj = lEl.asObj() ?: return@mapNotNull null
                SubscribeLibraryFileDto(
                    storage = lObj.str("storage")?.ifBlank { "local" } ?: "local",
                    filePath = lObj.str("file_path").orEmpty(),
                    server = lObj.str("server")?.takeIf { it.isNotBlank() },
                    serverType = lObj.str("server_type")?.takeIf { it.isNotBlank() },
                    itemid = lObj.str("itemid")?.takeIf { it.isNotBlank() } ?: lObj.str("item_id")?.takeIf { it.isNotBlank() },
                )
            }
            SubscribeEpisodeFileGroupDto(
                episodeKey = epKey,
                title = epObj.str("title").orEmpty(),
                description = epObj.str("description").orEmpty(),
                backdrop = resolveImageUrl(epObj.str("backdrop"), maxWidth = 780),
                download = downloads,
                library = libraries,
            )
        }.orEmpty().sortedBy { it.episodeKey }
        return SubscribeFilesInfoDto(subscribe = sub, episodes = groups)
    }

    /** 按同一登录会话与筛选读取热门推荐；服务端过滤后的短页仍可继续。 */
    suspend fun fetchSubscribePopular(
        type: String,
        page: Int,
        filters: PopularSubscriptionFilters,
        owner: SessionState.Authenticated,
    ): Result<PopularSubscriptionPage> {
        val query = buildList {
            add("stype" to type)
            add("page" to page.toString())
            add("count" to "30")
            add("sort_type" to filters.sort.value)
            filters.genreId?.let { add("genre_id" to it.toString()) }
            if (filters.minRating > 0) add("min_rating" to filters.minRating.toString())
        }
        val response = authedRequest(
            listOf("subscribe", "popular"), query = query, expectedSession = owner, cancellable = true,
        ).getOrElse { return Result.failure(it) }
        return runCatching {
            check(response.status in 200..299) { "热门订阅读取失败（HTTP ${response.status}）" }
            val root = json.parseToJsonElement(response.body)
            val success = root.asObj()?.get("success")
            check(success == null || success == JsonPrimitive(true)) { "热门订阅读取失败" }
            val rows = extractArrayPayload(root) ?: error("热门订阅响应格式错误")
            val items = rows.mapNotNull { row ->
                val card = parseMediaCard(row) ?: return@mapNotNull null
                val popularity = row.asObj()?.dbl("popularity")?.toInt() ?: card.popularityCount
                card.copy(popularityCount = popularity)
            }
            PopularSubscriptionPage(items, hasMore = rows.isNotEmpty())
        }
    }

    /** 按服务端关键词分页读取社区分享，成功空列表与失败分别返回。 */
    suspend fun fetchSubscribeShares(
        page: Int,
        count: Int,
        name: String,
        owner: SessionState.Authenticated,
    ): Result<List<SubscribeCommunityShare>> {
        val query = buildList {
            add("page" to page.toString())
            add("count" to count.toString())
            name.trim().takeIf { it.isNotEmpty() }?.let { add("name" to it) }
        }
        val received = authedRequest(
            listOf("subscribe", "shares"),
            query = query,
            expectedSession = owner,
            cancellable = true,
        ).getOrElse { return Result.failure(it) }
        return runCatching {
            check(received.status in 200..299) { "HTTP ${received.status}" }
            val values = extractArrayOrNull(received.body) ?: error("订阅分享响应格式错误")
            values.map { value ->
                val obj = value.asObj() ?: error("订阅分享条目格式错误")
                val media = parseMediaCard(value) ?: error("订阅分享缺少标题")
                val shareTitle = obj.str("share_title")?.takeIf { it.isNotBlank() }
                val card = if (shareTitle == null) media else media.copy(title = shareTitle)
                val id = obj.str("id")?.takeIf { it.isNotBlank() }
                    ?: "${card.source}|${card.resolvedId}|${card.season}|${card.shareUser}|${obj.str("share_title")}"
                SubscribeCommunityShare(id, card)
            }
        }
    }

    /** 分页拉取已完成订阅历史（`GET /api/v1/subscribe/history/{mtype}?page=&count=`）。 */
    suspend fun fetchSubscribeHistory(
        mtype: String = "电影",
        page: Int = 1,
        count: Int = 30,
    ): Result<List<SubscribeItemDto>> {
        val normalizedType = mtype.trim().ifBlank { "电影" }
        val resp = authedRequest(
            segments = listOf("subscribe", "history", normalizedType),
            query = listOf("page" to page.coerceAtLeast(1).toString(), "count" to count.coerceAtLeast(1).toString()),
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException("HTTP ${resp.status}"))
        }
        val parsed = extractArray(resp.body).mapNotNull { el ->
            el.asObj()?.let(::parseSubscribeItem)
        }
        return Result.success(parsed)
    }

    /** 删除单条订阅历史记录（`DELETE /api/v1/subscribe/history/{history_id}`）。 */
    suspend fun deleteSubscribeHistory(historyId: Int): Boolean {
        if (historyId <= 0) return false
        val resp = authedRequest(
            segments = listOf("subscribe", "history", historyId.toString()),
            method = "DELETE",
        ).getOrNull() ?: return false
        return resp.status in 200..299 &&
            (runCatching { json.parseToJsonElement(resp.body).asObj()?.bool("success") }.getOrNull() != false)
    }

    /** 从订阅历史记录重新发起订阅（`POST /api/v1/subscribe/`），完整保留原规则字段并刷新订阅缓存。 */
    suspend fun reSubscribeFromHistory(item: SubscribeItemDto, fallbackType: String = "电影"): Pair<Boolean, String> {
        val baseMap = runCatching {
            if (item.rawJson.isNotBlank()) json.parseToJsonElement(item.rawJson).asObj()?.toMutableMap() else null
        }.getOrNull() ?: mutableMapOf()

        val canonicalType = canonicalMediaType(item.type.ifBlank { fallbackType })
        val isTv = isTvType(canonicalType)
        val rawTmdbId = baseMap["tmdbid"]?.asPrim()?.intOrNull
        val rawDoubanId = baseMap["doubanid"]?.asPrim()?.content?.takeIf { it.isNotBlank() && it != "null" }
        val rawBangumiId = baseMap["bangumiid"]?.asPrim()?.intOrNull
        val identity = normalizeCanonicalMediaIdentity(
            source = item.mediaSource,
            mediaId = item.mediaId,
            tmdbId = rawTmdbId,
            doubanId = rawDoubanId,
            bangumiId = rawBangumiId,
        )

        listOf(
            "id", "tmdbid", "poster", "backdrop", "vote", "description", "lack_episode",
            "completed_episode", "completed_tracks", "note", "state", "last_update",
            "username", "current_priority", "episode_priority", "date",
            "current_audio_format", "current_bitrate", "current_bit_depth", "current_sample_rate",
            "classification_rule_id", "classification_policy_revision", "classification_source",
            "execution_status", "last_search",
        ).forEach { baseMap.remove(it) }

        val rawSearchInterval = baseMap["search_interval"]?.asPrim()?.intOrNull ?: item.searchInterval
        if (rawSearchInterval == null || rawSearchInterval <= 0) {
            baseMap.remove("search_interval")
        }

        baseMap["name"] = JsonPrimitive(item.name)
        baseMap["type"] = JsonPrimitive(canonicalType)
        if (item.year.isNotBlank()) {
            baseMap["year"] = JsonPrimitive(item.year.trim())
        }
        if (isTv && (item.season ?: 0) > 0) {
            baseMap["season"] = JsonPrimitive(item.season ?: 1)
        } else if (!isTv) {
            baseMap.remove("season")
        }
        if (identity != null) {
            baseMap["media_source"] = JsonPrimitive(identity.first)
            baseMap["media_id"] = JsonPrimitive(identity.second)
        } else {
            baseMap.remove("media_source")
            baseMap.remove("media_id")
        }

        val resp = authedRequest(
            segments = listOf("subscribe"),
            method = "POST",
            body = JsonObject(baseMap).toString(),
            trailingSlash = true,
        ).getOrNull() ?: return false to "网络请求失败"
        val rootObj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = resp.status in 200..299 && rootObj?.bool("success") == true
        if (ok) invalidateSubscriptionCache()
        val msg = rootObj?.str("message")?.takeIf { it.isNotBlank() }
            ?: if (ok) "已重新订阅「${item.name}」" else "重新订阅失败（HTTP ${resp.status}）"
        return ok to msg
    }

    /** 按页面日期窗口分页读取日历；参数错误不能回退成截断的 TMDB 订阅聚合。 */
    suspend fun fetchSubscribeCalendar(
        start: java.time.LocalDate = java.time.LocalDate.now(),
        end: java.time.LocalDate = start.plusDays(31),
    ): List<CalendarEntryDto> {
        require(java.time.temporal.ChronoUnit.DAYS.between(start, end) in 1..93) { "日历窗口须为 1–93 天" }
        val subscriptions = fetchSubscriptions(forceRefresh = false).associateBy { it.id }
        val result = mutableListOf<CalendarEntryDto>()
        var page = 1
        var consumed = 0
        do {
            val resp = authedRequest(
                listOf("subscribe", "calendar"),
                query = listOf(
                    "start" to start.toString(), "end" to end.toString(), "page" to page.toString(), "count" to "200",
                ),
                cancellable = true,
            ).getOrThrow()
            check(resp.status in 200..299) { "加载日历失败（HTTP ${resp.status}）" }
            val (pageItems, eventCount, total) = parseOnDefault {
                val root = extractObject(resp.body) ?: error("日历响应格式无效")
                val events = root["items"].asArr() ?: error("日历响应缺少 items")
                val totalCount = root.int("total") ?: error("日历响应缺少 total")
                val mapped = mutableListOf<CalendarEntryDto>()
                for (value in events) {
                    val event = value.asObj() ?: continue
                    val sub = event["subscribe"].asObj() ?: continue
                    val id = sub.int("id") ?: continue
                    val details = subscriptions[id]
                    val media = normalizeCanonicalMediaIdentity(details?.mediaSource, details?.mediaId)
                    val date = event.str("date").orEmpty()
                    val episodes = event["episodes"].asArr().orEmpty()
                    // 电影没有分集，仍需保留其上映日历项。
                    val rows = if (episodes.isEmpty()) listOf<JsonElement?>(null) else episodes
                    for (episode in rows) {
                        val ep = episode.asObj()
                        mapped += CalendarEntryDto(
                            id = "${id}_${date}_${ep?.int("episode_number") ?: 0}", subscribeId = id,
                            title = sub.str("name").orEmpty(), year = sub.str("year").orEmpty(),
                            type = sub.str("type") ?: "电视剧", season = sub.int("season"),
                            episode = ep?.int("episode_number"), episodeTitle = ep?.str("name").orEmpty(),
                            airDate = date, poster = resolveImageUrl(sub.str("poster"), maxWidth = 400),
                            source = media?.first ?: details?.mediaSource ?: "themoviedb", mediaId = media?.second,
                            tmdbId = media?.takeIf { it.first == "themoviedb" }?.second?.toIntOrNull(),
                            doubanId = media?.takeIf { it.first == "douban" }?.second,
                            bangumiId = media?.takeIf { it.first == "bangumi" }?.second?.toIntOrNull(),
                        )
                    }
                }
                Triple(mapped, events.size, totalCount)
            }
            result += pageItems
            consumed += eventCount
            page++
        } while (eventCount > 0 && consumed < total)
        return result
    }

    /** 复用社区订阅分享（`POST /api/v1/subscribe/fork`）。 */
    suspend fun forkSubscribeShare(share: MediaCardItem): Pair<Boolean, String> {
        val bodyJson = share.rawJson.takeIf { it.isNotBlank() } ?: run {
            val m = mutableMapOf<String, JsonElement>(
                "share_title" to JsonPrimitive(share.title),
                "name" to JsonPrimitive(share.title),
                "year" to JsonPrimitive(share.year),
                "type" to JsonPrimitive(share.type),
            )
            share.tmdbId?.let { m["tmdbid"] = JsonPrimitive(it) }
            share.doubanId?.let { m["doubanid"] = JsonPrimitive(it) }
            share.bangumiId?.let { m["bangumiid"] = JsonPrimitive(it) }
            share.mediaId?.toIntOrNull()?.let { m["id"] = JsonPrimitive(it) }
            JsonObject(m).toString()
        }
        val resp = authedRequest(
            segments = listOf("subscribe", "fork"),
            method = "POST",
            body = bodyJson,
        ).getOrNull() ?: return false to "网络请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        if (ok) invalidateSubscriptionCache()
        val msg = obj?.str("message") ?: if (ok) "已复用订阅《${share.title}》" else "复用订阅失败（HTTP ${resp.status}）"
        return ok to msg
    }

    /** 查询媒体真实订阅状态（遵循 V3 规范发送无前缀 `media_id` + 必填 `media_source`，结合 `POST /api/v1/media/status` 与已订阅列表）。 */
    suspend fun checkMediaSubscribed(item: MediaCardItem, season: Int? = item.season): Pair<Boolean, Set<Int>> {
        val status = checkMediaInLibraryStatus(item, season)
        val subscribedSeasons = status.subscribedSeasons.keys.toMutableSet()
        var directSubscribed = status.subscribed

        val identity = normalizeCanonicalMediaIdentity(
            source = item.source,
            mediaId = item.mediaId,
            tmdbId = item.tmdbId,
            doubanId = item.doubanId,
            bangumiId = item.bangumiId,
            imdbId = item.imdbId,
            tvdbId = item.tvdbId,
        )
        val mtype = canonicalMediaType(item.type)
        val isTv = isTvType(mtype)
        if (!directSubscribed && identity != null) {
            val q = buildList {
                add("media_source" to identity.first)
                add("mtype" to mtype)
                if (isTv && season != null) add("season" to season.toString())
                if (item.title.isNotBlank()) add("title" to item.title)
                if (item.year.isNotBlank()) add("year" to item.year)
            }
            val resp = authedRequest(listOf("subscribe", "media", identity.second), query = q).getOrNull()
            if (resp != null && resp.status in 200..299) {
                val obj = extractObject(resp.body)
                val subId = obj?.int("id") ?: 0
                if (subId > 0) {
                    directSubscribed = true
                    obj?.int("season")?.let { subscribedSeasons += it }
                }
            }
        }
        if (isTv && season != null && season in subscribedSeasons) {
            directSubscribed = true
        }
        return directSubscribed to subscribedSeasons
    }

    /**
     * 批量契约查询媒体本地入库状态、订阅状态与可直放条目 ID：
     * 严格发送 JSON 数组 `[{"media_source": ..., "media_id": ..., "mtype": ...}]` 到 `POST /api/v1/media/status`。
     */
    suspend fun checkMediaInLibraryStatus(item: MediaCardItem, season: Int? = item.season): MediaLibraryStatusDto {
        val identity = normalizeCanonicalMediaIdentity(
            source = item.source,
            mediaId = item.mediaId,
            tmdbId = item.tmdbId,
            doubanId = item.doubanId,
            bangumiId = item.bangumiId,
            imdbId = item.imdbId,
            tvdbId = item.tvdbId,
        )
        val mtype = canonicalMediaType(item.type)
        val isTv = isTvType(mtype)
        val queryMap = mutableMapOf<String, JsonElement>(
            "mtype" to JsonPrimitive(mtype),
        )
        if (identity != null) {
            queryMap["media_source"] = JsonPrimitive(identity.first)
            queryMap["media_id"] = JsonPrimitive(identity.second)
        }
        if (item.title.isNotBlank()) queryMap["title"] = JsonPrimitive(item.title)
        if (item.year.isNotBlank()) queryMap["year"] = JsonPrimitive(item.year)
        if (isTv && season != null) queryMap["season"] = JsonPrimitive(season)

        var inLib = item.inLibrary
        var server = item.serverName.orEmpty()
        var serverType = item.serverType.orEmpty()
        var itemId = item.serverItemId.orEmpty()
        var subscribed = false
        val subscribedSeasonsMap = mutableMapOf<Int, String>()
        val seasonsEpisodesMap = mutableMapOf<Int, List<Int>>()

        val resp = authedRequest(
            segments = listOf("media", "status"),
            method = "POST",
            body = JsonArray(listOf(JsonObject(queryMap))).toString(),
            cancellable = true,
        ).getOrNull()
        var statusHasSubscribedField = false
        if (resp != null && resp.status in 200..299) {
            val statusObj = parseOnDefault { extractArray(resp.body).firstOrNull()?.asObj() ?: extractObject(resp.body) }
            if (statusObj != null) {
                val resItemId = statusObj.str("item_id") ?: statusObj.str("itemid").orEmpty()
                val resServer = statusObj.str("server").orEmpty()
                if (resItemId.isNotBlank()) {
                    itemId = resItemId
                    inLib = true
                }
                if (resServer.isNotBlank()) {
                    server = resServer
                }
                // 核对返回的外部媒体服务器是否仍处于启用状态（MoviePilot Local 为后端实时鉴权投影，无需额外核对）：
                // 已禁用外部服务器（如 Emby）不继续显示入库/播放入口，若本地媒体库已启用则自动精确回查本地条目并切换直放来源。
                if (server.isNotBlank() && !server.equals("MoviePilot Local", ignoreCase = true)) {
                    val activeClients = fetchActiveMediaServerClientsOrNull()
                    if (activeClients != null && activeClients.none { it.name.equals(server, ignoreCase = true) }) {
                        inLib = false
                        server = ""
                        serverType = ""
                        itemId = ""
                        val localClient = activeClients.firstOrNull {
                            it.name == "MoviePilot Local" || it.type.equals("local", ignoreCase = true)
                        }
                        if (localClient != null) {
                            val localHit = resolveLocalLibraryFallbackMatch(item, mtype, localClient.name)
                            if (localHit != null) {
                                inLib = true
                                itemId = localHit.first
                                server = localHit.second
                                serverType = "local"
                            }
                        }
                    }
                }
                val parsedSubscribed = statusObj.bool("subscribed")
                if (parsedSubscribed != null) {
                    statusHasSubscribedField = true
                    subscribed = parsedSubscribed
                }
                statusObj["seasons"].asObj()?.forEach { (k, v) ->
                    val sNum = k.toIntOrNull() ?: return@forEach
                    when (v) {
                        is JsonPrimitive -> {
                            val mode = v.content.takeIf { it != "null" && it.isNotBlank() } ?: "normal"
                            subscribedSeasonsMap[sNum] = mode
                        }
                        is JsonArray -> {
                            val eps = v.mapNotNull { it.asPrim()?.intOrNull }
                            seasonsEpisodesMap[sNum] = eps
                        }
                        else -> Unit
                    }
                }
            }
        }

        // 结合本地缓存订阅列表补充已订阅季与对应 subscribeId（用于直达订阅文件详情弹窗）
        var matchedSubId: Int? = null
        val seasonSubIds = mutableMapOf<Int, Int>()
        val allSubs = fetchSubscriptions(forceRefresh = false)
        allSubs.forEach { sub ->
            val subIdentity = normalizeCanonicalMediaIdentity(sub.mediaSource, sub.mediaId)
            val sameIdentity = identity != null && subIdentity != null &&
                identity.first == subIdentity.first && identity.second == subIdentity.second
            val sameTmdb = item.tmdbId != null && (
                sub.mediaId == item.tmdbId.toString() ||
                    sub.rawJson.contains("\"tmdbid\":${item.tmdbId}")
                )
            val sameTitle = isTvType(sub.type) == isTv &&
                sub.name == item.title &&
                (item.year.isBlank() || sub.year.isBlank() || sub.year == item.year)
            if (sameIdentity || sameTmdb || sameTitle) {
                if (isTv) {
                    val sNum = sub.season ?: 1
                    subscribedSeasonsMap.putIfAbsent(sNum, if (sub.bestVersion) "best_version" else "normal")
                    if (sub.id > 0) seasonSubIds[sNum] = sub.id
                    if (season == null || season == sNum) {
                        subscribed = true
                        if (sub.id > 0) matchedSubId = sub.id
                    }
                } else {
                    subscribed = true
                    if (sub.id > 0) matchedSubId = sub.id
                }
            }
        }

        // 仅在 `/media/status` 未成功返回明确订阅状态，或已订阅但缺少 subscribeId 时回退查询 `/subscribe/media/{id}`
        if (identity != null && (!statusHasSubscribedField || (subscribed && matchedSubId == null))) {
            val q = buildList {
                add("media_source" to identity.first)
                add("mtype" to mtype)
                if (isTv && season != null) add("season" to season.toString())
                if (item.title.isNotBlank()) add("title" to item.title)
                if (item.year.isNotBlank()) add("year" to item.year)
            }
            val subResp = authedRequest(listOf("subscribe", "media", identity.second), query = q, cancellable = true).getOrNull()
            if (subResp != null && subResp.status in 200..299) {
                val subObj = parseOnDefault { extractObject(subResp.body) }
                val subId = subObj?.int("id") ?: 0
                if (subId > 0) {
                    subscribed = true
                    matchedSubId = subId
                    val sNum = subObj?.int("season") ?: season
                    if (isTv && sNum != null) {
                        subscribedSeasonsMap.putIfAbsent(sNum, "normal")
                        seasonSubIds[sNum] = subId
                    }
                }
            }
        }

        // 电视剧已入库时尽力查询各季已入库集号（供详情页单集卡片展示「已入库」角标）
        if (isTv && inLib && seasonsEpisodesMap.isEmpty() && identity != null) {
            val existsBody = mutableMapOf<String, JsonElement>(
                "type" to JsonPrimitive("电视剧"),
                "title" to JsonPrimitive(item.title),
                "media_source" to JsonPrimitive(identity.first),
                "media_id" to JsonPrimitive(identity.second),
            )
            if (item.year.isNotBlank()) existsBody["year"] = JsonPrimitive(item.year)
            val existsResp = authedRequest(
                segments = listOf("mediaserver", "exists_remote"),
                method = "POST",
                body = JsonObject(existsBody).toString(),
                cancellable = true,
            ).getOrNull()
            if (existsResp != null && existsResp.status in 200..299) {
                parseOnDefault { extractObject(existsResp.body) }?.forEach { (k, v) ->
                    val sNum = k.toIntOrNull() ?: return@forEach
                    val eps = v.asArr()?.mapNotNull { it.asPrim()?.intOrNull }.orEmpty()
                    if (eps.isNotEmpty()) seasonsEpisodesMap[sNum] = eps
                }
            }
        }

        // 仅在缺失 serverType 或缺失 itemId 且可能已入库时按缓存的可见服务器列表补充定位，避免非管理员触发 403
        val needsServerLookup = (server.isNotBlank() && serverType.isBlank()) ||
            (itemId.isBlank() && (inLib || !item.mediaId.isNullOrBlank()))
        if (needsServerLookup) {
            val discoveryServers = orderedDiscoveryServers()
            if (server.isNotBlank() && serverType.isBlank()) {
                serverType = discoveryServers.firstOrNull { it.first.equals(server, ignoreCase = true) }?.second.orEmpty()
            }
            if (itemId.isBlank() && !item.mediaId.isNullOrBlank() && discoveryServers.any { it.first.equals(item.source, ignoreCase = true) }) {
                val matchedSrv = discoveryServers.first { it.first.equals(item.source, ignoreCase = true) }
                inLib = true
                server = matchedSrv.first
                serverType = matchedSrv.second
                itemId = item.mediaId
            } else if (itemId.isBlank() && inLib && item.title.isNotBlank() && discoveryServers.isNotEmpty()) {
                val hit = coroutineScope {
                    discoveryServers.map { (srvName, srvType) ->
                        async {
                            val page = fetchMediaServerBrowse(server = srvName, keyword = item.title, limit = 6)
                            val matched = page.items.firstOrNull { cand ->
                                (item.tmdbId != null && cand.tmdbId == item.tmdbId) ||
                                    (cand.title.equals(item.title, ignoreCase = true) && (item.year.isBlank() || cand.year.isBlank() || cand.year == item.year))
                            }
                            matched?.let { Triple(it, srvName, srvType) }
                        }
                    }.awaitAll().firstOrNull { it != null }
                }
                if (hit != null) {
                    val (matched, srvName, srvType) = hit
                    inLib = true
                    server = matched.server.ifBlank { srvName }
                    serverType = matched.serverType.ifBlank { srvType }
                    itemId = matched.itemId
                }
            }
        }
        return MediaLibraryStatusDto(
            inLibrary = inLib,
            server = server,
            serverType = serverType,
            itemId = itemId,
            subscribed = subscribed || (isTv && season != null && season in subscribedSeasonsMap),
            subscribedSeasons = subscribedSeasonsMap,
            subscribeId = matchedSubId ?: (if (isTv && season != null) seasonSubIds[season] else null),
            seasonSubscribeIds = seasonSubIds,
            existingEpisodesBySeason = seasonsEpisodesMap,
        )
    }

    /** 切换指定订阅的运行状态。 */
    suspend fun toggleSubscriptionState(id: Int, targetState: String): Boolean {
        val resp = authedRequest(
            segments = listOf("subscribe", "status", id.toString()),
            method = "PUT",
            query = listOf("state" to targetState),
        ).getOrNull()
        val ok = resp != null && resp.status in 200..299 &&
            (runCatching { json.parseToJsonElement(resp.body).asObj()?.bool("success") }.getOrNull() != false)
        if (ok) invalidateSubscriptionCache()
        return ok
    }

    /** 触发单条订阅立即搜索（对齐 Web `POST /api/v1/subscribe/search/{id}`），区分新排程与进行中状态。 */
    suspend fun searchSubscription(id: Int, name: String): Pair<Boolean, String> {
        val resp = authedRequest(
            segments = listOf("subscribe", "search", id.toString()),
            method = "POST",
        ).getOrNull() ?: return false to "触发订阅搜索失败，请稍后重试"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        if (resp.status !in 200..299 || obj?.bool("success") == false) {
            val errMsg = obj?.str("message")?.takeIf { it.isNotBlank() }
                ?: obj?.str("detail")?.takeIf { it.isNotBlank() }
                ?: "触发订阅搜索失败，请稍后重试"
            return false to errMsg
        }
        val dataObj = obj?.get("data")?.asObj()
        val queuedCount = dataObj?.int("queued_count")
        val ongoingCount = dataObj?.int("ongoing_count") ?: 0
        val alreadyRunning = queuedCount == 0 && ongoingCount > 0
        invalidateSubscriptionCache()
        val displayName = name.ifBlank { "订阅 #$id" }
        val message = if (alreadyRunning) {
            "$displayName 已经在搜索中，请稍候"
        } else {
            "$displayName 已安排搜索，很快开始"
        }
        return true to message
    }

    /** 以服务端缺失清单判断指定季是否完整；网络、格式或身份不明时保持未知，不从历史或本地集数猜测。 */
    suspend fun fetchMediaLibraryComplete(item: MediaCardItem, season: Int? = null): Boolean? {
        val identity = normalizeCanonicalMediaIdentity(item.source, item.mediaId, item.tmdbId, item.doubanId,
            item.bangumiId, item.imdbId, item.tvdbId) ?: return null
        val payload = buildJsonObject {
            put("title", item.title)
            put("type", if (season != null) "电视剧" else "电影")
            put("year", item.year)
            put("media_source", identity.first)
            put("media_id", identity.second)
            if (season != null) put("season", season)
        }
        val response = authedRequest(listOf("mediaserver", "notexists"), method = "POST", body = payload.toString()).getOrNull()
            ?: return null
        if (response.status !in 200..299) return null
        return MediaSubscriptionCoverage.isComplete(response.body, season)
    }

    /** 读取默认规则后生成新增草稿，始终重新绑定当前作品和季号；只在完整入库时默认洗版。 */
    suspend fun prepareMediaLibrarySubscription(item: MediaCardItem, season: Int?, complete: Boolean?): SubscribeItemDto? {
        val identity = normalizeCanonicalMediaIdentity(item.source, item.mediaId, item.tmdbId, item.doubanId,
            item.bangumiId, item.imdbId, item.tvdbId) ?: return null
        val type = if (season != null) "电视剧" else "电影"
        val base = fetchDefaultSubscribeConfig(type).getOrNull() ?: return null
        return base.copy(id = 0, name = item.title, year = item.year, type = type, season = season,
            mediaSource = identity.first, mediaId = identity.second, totalEpisode = 0, startEpisode = 0,
            bestVersion = complete == true, bestVersionFull = complete == true && season != null, rawJson = "")
    }

    /** 快捷订阅只传媒体身份和已知集数，周期和洗版等未选规则由服务端按媒体类型继承。 */
    suspend fun createQuickSubscription(item: SubscribeItemDto): Triple<Boolean, String, Int?> {
        val type = canonicalMediaType(item.type)
        val identity = normalizeCanonicalMediaIdentity(source = item.mediaSource, mediaId = item.mediaId)
        val body = buildJsonObject {
            put("name", item.name)
            put("type", type)
            if (item.year.isNotBlank()) put("year", item.year.trim())
            if (identity != null) {
                put("media_source", identity.first)
                put("media_id", identity.second)
            }
            if (isTvType(type)) {
                item.season?.let { put("season", it) }
                if (item.totalEpisode > 0) put("total_episode", item.totalEpisode)
            }
        }
        return submitSubscription(body, isUpdate = false)
    }

    /** 创建或更新订阅，返回 `(是否成功, 服务端提示文案, 订阅ID)`。 */
    suspend fun createOrUpdateSubscriptionFull(
        item: SubscribeItemDto,
        isUpdate: Boolean = false,
    ): Triple<Boolean, String, Int?> {
        val baseMap = runCatching {
            if (isUpdate && item.rawJson.isNotBlank()) json.parseToJsonElement(item.rawJson).asObj()?.toMutableMap() else null
        }.getOrNull() ?: mutableMapOf()

        val canonicalType = canonicalMediaType(item.type)
        val isTv = isTvType(canonicalType)
        val identity = normalizeCanonicalMediaIdentity(source = item.mediaSource, mediaId = item.mediaId)

        if (isUpdate && item.id > 0) {
            baseMap["id"] = JsonPrimitive(item.id)
        } else {
            baseMap.remove("id")
        }
        // 移除服务端禁止公共写入的只读字段及旧版 tmdbid 冗余键
        listOf(
            "tmdbid", "poster", "backdrop", "vote", "description", "lack_episode",
            "completed_episode", "completed_tracks", "note", "state", "last_update",
            "username", "current_priority", "episode_priority", "date", "execution_status", "last_search",
        ).forEach { baseMap.remove(it) }

        baseMap["name"] = JsonPrimitive(item.name)
        baseMap["year"] = JsonPrimitive(item.year.trim())
        baseMap["type"] = JsonPrimitive(canonicalType)
        if (isTv) {
            if (item.season != null) {
                baseMap["season"] = JsonPrimitive(item.season)
            } else {
                baseMap["season"] = kotlinx.serialization.json.JsonNull
            }
        } else {
            baseMap.remove("season")
        }
        if (identity != null) {
            baseMap["media_source"] = JsonPrimitive(identity.first)
            baseMap["media_id"] = JsonPrimitive(identity.second)
        } else {
            baseMap.remove("media_source")
            baseMap.remove("media_id")
        }
        baseMap["total_episode"] = JsonPrimitive(item.totalEpisode)
        baseMap["start_episode"] = JsonPrimitive(item.startEpisode ?: 0)
        baseMap["quality"] = JsonPrimitive(normalizeSubscribeFilterOption("quality", item.quality))
        baseMap["resolution"] = JsonPrimitive(normalizeSubscribeFilterOption("resolution", item.resolution))
        baseMap["effect"] = JsonPrimitive(normalizeSubscribeFilterOption("effect", item.effect))
        if (canonicalType == "音乐") {
            baseMap["audio_quality"] = if (item.audioQuality.isBlank()) kotlinx.serialization.json.JsonNull else JsonPrimitive(item.audioQuality)
            baseMap["audio_format"] = if (item.audioFormat.isBlank()) kotlinx.serialization.json.JsonNull else JsonPrimitive(item.audioFormat)
            baseMap["min_bitrate"] = if (item.minBitrate > 0) JsonPrimitive(item.minBitrate) else kotlinx.serialization.json.JsonNull
            baseMap["min_bit_depth"] = if (item.minBitDepth > 0) JsonPrimitive(item.minBitDepth) else kotlinx.serialization.json.JsonNull
            baseMap["min_sample_rate"] = if (item.minSampleRate > 0) JsonPrimitive(item.minSampleRate) else kotlinx.serialization.json.JsonNull
        }
        baseMap["best_version"] = JsonPrimitive(if (item.bestVersion) 1 else 0)
        baseMap["best_version_full"] = JsonPrimitive(if (item.bestVersion && item.bestVersionFull) 1 else 0)
        baseMap["sites"] = JsonArray(item.sites.map { JsonPrimitive(it) })
        baseMap["filter_groups"] = JsonArray(item.filterGroups.map { JsonPrimitive(it) })
        baseMap["search_imdbid"] = JsonPrimitive(if (item.searchImdbId) 1 else 0)
        if (item.searchInterval != null && item.searchInterval > 0) {
            baseMap["search_interval"] = JsonPrimitive(item.searchInterval)
        } else {
            baseMap["search_interval"] = kotlinx.serialization.json.JsonNull
        }
        baseMap["keyword"] = JsonPrimitive(item.keyword)
        baseMap["save_path"] = JsonPrimitive(item.savePath)
        baseMap["downloader"] = JsonPrimitive(item.downloader)
        baseMap["episode_group"] = JsonPrimitive(item.episodeGroup)
        baseMap["include"] = JsonPrimitive(item.include)
        baseMap["exclude"] = JsonPrimitive(item.exclude)
        // 服务端优先按稳定 ID 解析分类。未编辑时省略整对字段，改选或清空只提交路径。
        val previousCategory = baseMap.remove("media_category").asPrim()?.content?.takeUnless { it == "null" }.orEmpty()
        baseMap.remove("media_category_id")
        val category = item.mediaCategory.trim()
        if (!isUpdate || category != previousCategory.trim()) {
            baseMap["media_category"] = if (category.isEmpty()) JsonNull else JsonPrimitive(category)
        }
        baseMap["custom_words"] = JsonPrimitive(item.customWords)

        return submitSubscription(JsonObject(baseMap), isUpdate, item.id)
    }

    /** 统一校验新建和更新回执，业务失败或格式异常时保留草稿与当前列表。 */
    private suspend fun submitSubscription(
        body: JsonObject,
        isUpdate: Boolean,
        existingId: Int = 0,
    ): Triple<Boolean, String, Int?> {
        val resp = authedRequest(
            segments = listOf("subscribe"),
            method = if (isUpdate) "PUT" else "POST",
            body = body.toString(),
            trailingSlash = true,
        ).getOrNull() ?: return Triple(false, "网络请求失败", null)
        val rootObj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = resp.status in 200..299 && rootObj?.strictBoolean("success") == true
        val createdId = if (ok) rootObj?.get("data").asObj()?.int("id") ?: existingId.takeIf { it > 0 } else null
        if (ok) invalidateSubscriptionCache()
        val msg = rootObj?.str("message")?.takeIf { it.isNotBlank() }
            ?: if (ok) (if (isUpdate) "订阅已保存" else "已添加到我的订阅") else "订阅操作失败（HTTP ${resp.status}）"
        return Triple(ok, msg, createdId)
    }

    /** 创建或更新订阅，返回 `(是否成功, 服务端提示文案)`。 */
    suspend fun createOrUpdateSubscriptionWithMessage(item: SubscribeItemDto, isUpdate: Boolean = false): Pair<Boolean, String> {
        val (ok, msg, _) = createOrUpdateSubscriptionFull(item, isUpdate)
        return ok to msg
    }

    /** 创建或更新订阅，只向调用方返回成功标志。 */
    suspend fun createOrUpdateSubscription(item: SubscribeItemDto, isUpdate: Boolean = false): Boolean =
        createOrUpdateSubscriptionWithMessage(item, isUpdate).first

    /** 按媒体规范身份取消订阅（`DELETE /api/v1/subscribe/media/{rawMediaId}?media_source=...`），并刷新缓存。 */
    suspend fun unsubscribeMediaWithMessage(item: MediaCardItem, season: Int? = null): Pair<Boolean, String> {
        val identity = normalizeCanonicalMediaIdentity(
            source = item.source,
            mediaId = item.mediaId,
            tmdbId = item.tmdbId,
            doubanId = item.doubanId,
            bangumiId = item.bangumiId,
            imdbId = item.imdbId,
            tvdbId = item.tvdbId,
        )
        val isTv = isTvType(item.type)
        if (identity != null) {
            val q = buildList {
                add("media_source" to identity.first)
                if (isTv && season != null) add("season" to season.toString())
            }
            val resp = authedRequest(
                segments = listOf("subscribe", "media", identity.second),
                method = "DELETE",
                query = q,
            ).getOrNull() ?: return false to "网络请求失败"
            val rootObj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
            val ok = resp.status in 200..299 && rootObj?.bool("success") == true
            if (ok) invalidateSubscriptionCache()
            val msg = rootObj?.str("message")?.takeIf { it.isNotBlank() }
                ?: if (ok) "已取消订阅" else "取消订阅失败（HTTP ${resp.status}）"
            return ok to msg
        }
        // 无外部数据源身份时按标题与季号从订阅列表回退定位主键删除
        val target = fetchSubscriptions(forceRefresh = true).firstOrNull { sub ->
            sub.name == item.title &&
                (item.year.isBlank() || sub.year.isBlank() || sub.year == item.year) &&
                (!isTv || season == null || sub.season == season)
        } ?: return false to "未找到匹配的订阅记录"
        val ok = deleteSubscription(target.id)
        return ok to (if (ok) "已取消订阅" else "取消订阅失败")
    }

    /** 删除订阅成功后使列表缓存失效。 */
    suspend fun deleteSubscription(id: Int): Boolean {
        val resp = authedRequest(listOf("subscribe", id.toString()), method = "DELETE").getOrNull()
        val ok = resp != null && resp.status in 200..299 &&
            (runCatching { json.parseToJsonElement(resp.body).asObj()?.bool("success") }.getOrNull() != false)
        if (ok) invalidateSubscriptionCache()
        return ok
    }

    // ==================== 站点资源（Rust 9 维筛选分组） & 下载 ====================

    /** 展开嵌套资源字段并为后续下载操作保留原始记录。 */
    private fun parseResourceItems(values: List<JsonElement>): List<ResourceItemDto> = values.mapNotNull { el ->
        val obj = el.asObj() ?: return@mapNotNull null
        val torrent = obj["torrent_info"].asObj() ?: obj
        val meta = obj["meta_info"].asObj()
        val media = obj["media_info"].asObj()
        val id = torrent.str("id") ?: torrent.str("enclosure") ?: torrent.str("page_url") ?: torrent.str("title") ?: ""
        if (id.isNotBlank()) {
            resourceRawCache[id] = obj
        }
        ResourceItemDto(
            id = id,
            title = torrent.str("title") ?: return@mapNotNull null,
            siteName = torrent.str("site_name") ?: "站点",
            size = torrent.lng("size") ?: (torrent.dbl("size") ?: 0.0).toLong(),
            seeders = torrent.int("seeders") ?: 0,
            peers = torrent.int("peers") ?: 0,
            resourcePix = meta?.str("resource_pix") ?: torrent.str("resource_pix") ?: "",
            resourceType = meta?.str("resource_type") ?: torrent.str("resource_type") ?: "",
            videoEncode = meta?.str("video_encode") ?: torrent.str("video_encode") ?: "",
            audioEncode = meta?.str("audio_encode") ?: torrent.str("audio_encode") ?: "",
            resourceTeam = meta?.str("resource_team") ?: torrent.str("resource_team") ?: "",
            edition = meta?.str("edition") ?: torrent.str("edition") ?: "",
            downloadvolumefactor = torrent.dbl("downloadvolumefactor") ?: 1.0,
            uploadvolumefactor = torrent.dbl("uploadvolumefactor") ?: 1.0,
            labels = torrent["labels"].asArr()?.mapNotNull { it.asPrim()?.content?.takeIf { s -> s != "null" } } ?: emptyList(),
            description = torrent.str("description") ?: "",
            enclosure = torrent.str("enclosure") ?: "",
            mediaTitle = media?.str("title") ?: meta?.str("cn_name") ?: meta?.str("en_name") ?: "",
            mediaYear = media?.str("year") ?: meta?.str("year") ?: "",
            mediaType = media?.str("type") ?: meta?.str("type") ?: "",
            seasonEpisode = meta?.str("season_episode") ?: "",
        )
    }

    /** 按关键词和站点范围搜索资源，关键词搜索失败时由页面提示并保留原结果。 */
    suspend fun searchResources(
        keyword: String,
        siteIds: List<Int> = emptyList(),
        page: Int = 1,
    ): List<ResourceItemDto> {
        if (keyword.isNotBlank()) {
            val owner = _globalSearchSession.value
            val query = mutableListOf("keyword" to keyword)
            if (siteIds.isNotEmpty()) query += "sites" to siteIds.joinToString(",")
            if (page > 1) query += "page" to page.toString()
            // 后端跨多个已识别名称搜索时才返回完整结果，沿用 iOS 的资源搜索读超时。
            val response = authedRequest(
                listOf("search", "title"),
                query = query,
                readTimeoutSeconds = 90L,
                cancellable = true,
                expectedSettingsOwner = owner,
            ).getOrThrow()
            synchronized(sessionLock) {
                if (_globalSearchSession.value !== owner) throw CancellationException("资源搜索所属会话已变更")
                check(response.status in 200..299) { "资源搜索失败（HTTP ${response.status}）" }
                val payload = json.parseToJsonElement(response.body)
                val envelope = payload.asObj()
                // 后端用这一业务回执表示搜索已正常结束，只是没有匹配资源。
                if (envelope?.bool("success") == false) {
                    if (envelope.str("message") == "未搜索到任何资源") return emptyList()
                    error("资源搜索失败")
                }
                return parseResourceItems(extractArrayPayload(payload) ?: error("资源搜索响应格式错误"))
            }
        }
        val pageQuery = if (page > 1) listOf("page" to page.toString()) else emptyList()
        return when {
            siteIds.isEmpty() -> parseResourceItems(extractArray(authedRequest(listOf("search", "last"), query = pageQuery).getOrNull()?.body))
            siteIds.size == 1 -> parseResourceItems(extractArray(authedRequest(listOf("site", "resource", siteIds.first().toString()), query = pageQuery).getOrNull()?.body))
            else -> coroutineScope {
                siteIds.take(10).map { sid ->
                    async {
                        parseResourceItems(extractArray(authedRequest(listOf("site", "resource", sid.toString()), query = pageQuery).getOrNull()?.body))
                    }
                }.flatMap { it.await() }
            }
        }
    }

    /**
     * 通过 SSE 流式接口（`GET /api/v1/search/title/stream`）执行站点资源搜索并实时回调阶段进度与增量结果；
     * 若服务端不支持流式、Cookie 续签仍 401 或发生传输/协议异常，自动回退至普通 REST 搜索接口，
     * 遇到明确业务错误事件（`type == "error"`）则直接终止并抛出 [ResourceSearchBusinessException]。
     */
    suspend fun streamSearchResources(
        keyword: String,
        siteIds: List<Int> = emptyList(),
        onProgress: (ResourceSearchStreamProgress) -> Unit = {},
    ): List<ResourceItemDto> {
        if (keyword.isBlank()) {
            val results = searchResources(keyword, siteIds)
            onProgress(
                ResourceSearchStreamProgress(
                    items = results,
                    totalItems = results.size,
                    finalResultApplied = true,
                    isCompleted = true,
                ),
            )
            return results
        }

        val (owner, auth) = synchronized(sessionLock) {
            val current = _session.value as? SessionState.Authenticated
                ?: throw IllegalStateException("请先登录 MoviePilot")
            _globalSearchSession.value to current
        }
        val query = mutableListOf("keyword" to keyword)
        if (siteIds.isNotEmpty()) query += "sites" to siteIds.joinToString(",")
        val streamUrl = RustCoreBridge.buildEndpointUrl(auth.serverUrl, listOf("search", "title", "stream"), query)

        try {
            primeResourceCookie(expectedSession = auth, forceRefresh = false)
            currentCoroutineContext().ensureActive()
            if (_globalSearchSession.value !== owner) throw CancellationException("资源搜索所属会话已变更")

            val reducer = ResourceSearchStreamReducer(json, ::parseResourceItems)
            var receivedAnyFrame = false

            suspend fun collectOnce(cookieRequest: NativeCookieRequest) {
                transport.streamResourceSse(
                    url = streamUrl,
                    cookieRequest = cookieRequest,
                ).collect { frame ->
                    currentCoroutineContext().ensureActive()
                    if (_globalSearchSession.value !== owner) {
                        throw CancellationException("资源搜索所属会话已变更")
                    }
                    val rawData = frame.data.trim()
                    if (rawData.isEmpty() || rawData == "[DONE]") return@collect
                    receivedAnyFrame = true
                    val snapshot = reducer.applyFrameJson(rawData)
                    onProgress(snapshot)
                    snapshot.businessError?.let { throw ResourceSearchBusinessException(it) }
                }
            }

            try {
                collectOnce(captureRequestCookies(auth))
            } catch (_: NativeResourceSseUnauthorizedException) {
                if (receivedAnyFrame) throw ResourceSearchStreamException.IncompleteStream()
                primeResourceCookie(expectedSession = auth, forceRefresh = true)
                currentCoroutineContext().ensureActive()
                if (_globalSearchSession.value !== owner) {
                    throw CancellationException("资源搜索所属会话已变更")
                }
                collectOnce(captureRequestCookies(auth))
            }

            if (_globalSearchSession.value !== owner) {
                throw CancellationException("资源搜索所属会话已变更")
            }
            val finished = reducer.finish()
            onProgress(finished)
            return finished.items
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (business: ResourceSearchBusinessException) {
            throw business
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            if (_globalSearchSession.value !== owner) {
                throw CancellationException("资源搜索所属会话已变更")
            }
            val fallback = searchResources(keyword, siteIds)
            onProgress(
                ResourceSearchStreamProgress(
                    items = fallback,
                    totalItems = fallback.size,
                    finalResultApplied = true,
                    isCompleted = true,
                ),
            )
            return fallback
        }
    }

    /** 将可选单站点条件转换成统一的站点列表。 */
    suspend fun searchResources(keyword: String, siteId: Int?): List<ResourceItemDto> =
        searchResources(keyword, siteId?.let { listOf(it) } ?: emptyList())

    /** 将资源与筛选条件交给共享 Rust 核心分组筛选。 */
    fun filterResourcesWithRust(items: List<ResourceItemDto>, criteriaJson: String = ""): ResourceFilterResultDto {
        val rawJson = json.encodeToString(kotlinx.serialization.builtins.ListSerializer(ResourceItemDto.serializer()), items)
        val outJson = RustCoreBridge.filterResources(rawJson, criteriaJson)
        return runCatching { json.decodeFromString<ResourceFilterResultDto>(outJson) }
            .getOrDefault(ResourceFilterResultDto())
    }

    /** 提交真实站点种子下载请求（调用 `POST /api/v1/download/add`，无损携带服务端原始 `torrent_info`）。 */
    suspend fun addDownload(
        item: ResourceItemDto,
        downloader: String? = null,
        savePath: String? = null,
    ): Pair<Boolean, String> {
        val rawWrapper = resourceRawCache[item.id]
        val torrentObj = rawWrapper?.get("torrent_info").asObj() ?: rawWrapper ?: JsonObject(
            mapOf(
                "title" to JsonPrimitive(item.title),
                "description" to JsonPrimitive(item.description),
                "enclosure" to JsonPrimitive(item.enclosure),
                "site_name" to JsonPrimitive(item.siteName),
                "size" to JsonPrimitive(item.size),
                "seeders" to JsonPrimitive(item.seeders),
                "peers" to JsonPrimitive(item.peers),
                "downloadvolumefactor" to JsonPrimitive(item.downloadvolumefactor),
                "uploadvolumefactor" to JsonPrimitive(item.uploadvolumefactor),
                "labels" to JsonArray(item.labels.map { JsonPrimitive(it) }),
            ),
        )
        val payloadMap = mutableMapOf<String, JsonElement>(
            "torrent_in" to torrentObj,
        )
        val dlClean = downloader?.trim().orEmpty()
        val pathClean = savePath?.trim().orEmpty()
        if (dlClean.isNotBlank() && dlClean != "默认下载器") {
            payloadMap["downloader"] = JsonPrimitive(dlClean)
        }
        if (pathClean.isNotBlank() && pathClean != "自动目录") {
            payloadMap["save_path"] = JsonPrimitive(pathClean)
        }
        var resp = authedRequest(
            segments = listOf("download", "add"),
            method = "POST",
            body = JsonObject(payloadMap).toString(),
        ).getOrNull()
        // 兼容直接接收扁平 TorrentInfo + Query 参数的实例签名
        val firstObj = runCatching { resp?.body?.let { json.parseToJsonElement(it).asObj() } }.getOrNull()
        val firstOk = firstObj?.bool("success") ?: (resp != null && resp.status in 200..299)
        if (resp != null && (resp.status == 422 || (!firstOk && (firstObj?.str("message")?.contains("为空") == true)))) {
            val flatMap = torrentObj.toMutableMap()
            if (dlClean.isNotBlank() && dlClean != "默认下载器") flatMap["downloader"] = JsonPrimitive(dlClean)
            if (pathClean.isNotBlank() && pathClean != "自动目录") flatMap["save_path"] = JsonPrimitive(pathClean)
            val fallbackQuery = buildList {
                if (dlClean.isNotBlank() && dlClean != "默认下载器") add("downloader" to dlClean)
                if (pathClean.isNotBlank() && pathClean != "自动目录") add("save_path" to pathClean)
            }
            resp = authedRequest(
                segments = listOf("download", "add"),
                method = "POST",
                query = fallbackQuery,
                body = JsonObject(flatMap).toString(),
            ).getOrNull()
        }
        if (resp == null) return false to "下载请求发送失败，请检查网络连接"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        val msg = obj?.str("message") ?: if (ok) "已添加下载任务：${item.title}" else "添加下载失败（HTTP ${resp.status}）"
        return ok to msg
    }

    /** 拉取下载任务；小组件严格模式要求成功 HTTP 与可解析数组，避免网络失败被当成空任务列表。 */
    suspend fun fetchDownloads(downloaderName: String? = null, strictWidget: Boolean = false): List<DownloadTaskDto> {
        val query = if (!downloaderName.isNullOrBlank()) listOf("name" to downloaderName) else emptyList()
        val resp = if (strictWidget) widgetResponseOrThrow(listOf("download"), query = query, trailingSlash = true)
        else authedRequest(listOf("download"), query = query, trailingSlash = true).getOrNull() ?: return emptyList()
        if (strictWidget) require(hasArrayPayload(resp.body)) { "下载任务响应格式无效" }
        return extractArray(resp.body).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val media = obj["media"].asObj()
            DownloadTaskDto(
                hash = obj.str("hash") ?: "",
                downloader = obj.str("downloader") ?: downloaderName?.takeIf { it.isNotBlank() } ?: "qBittorrent",
                title = obj.str("title") ?: return@mapNotNull null,
                name = obj.str("name") ?: media?.str("title") ?: obj.str("title") ?: "",
                year = obj.str("year") ?: "",
                seasonEpisode = obj.str("season_episode") ?: "",
                siteName = obj.str("site_name") ?: "",
                size = obj.dbl("size") ?: 0.0,
                progress = obj.dbl("progress") ?: 0.0,
                state = obj.str("state") ?: "downloading",
                upspeed = obj.str("upspeed") ?: "0 B/s",
                dlspeed = obj.str("dlspeed") ?: "0 B/s",
                leftTime = obj.str("left_time") ?: "",
                poster = resolveImageUrl(media?.str("poster") ?: media?.str("backdrop"), maxWidth = 360),
                media = downloadTaskMedia(obj) { resolveImageUrl(it, maxWidth = 360) },
                trackerHost = downloadTaskTrackerHost(obj),
            )
        }
    }

    /** 恢复指定下载任务（`GET /api/v1/download/start/{hash}?name=...`）。 */
    suspend fun startDownload(hash: String, downloaderName: String? = null): Pair<Boolean, String> {
        if (hash.isBlank()) return false to "任务缺少 Hash 标识"
        val q = if (!downloaderName.isNullOrBlank()) listOf("name" to downloaderName) else emptyList()
        val resp = authedRequest(listOf("download", "start", hash), method = "GET", query = q).getOrNull()
            ?: return false to "网络请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        return ok to (obj?.str("message") ?: if (ok) "已恢复下载任务" else "恢复失败（HTTP ${resp.status}）")
    }

    /** 暂停指定下载任务（`GET /api/v1/download/stop/{hash}?name=...`）。 */
    suspend fun stopDownload(hash: String, downloaderName: String? = null): Pair<Boolean, String> {
        if (hash.isBlank()) return false to "任务缺少 Hash 标识"
        val q = if (!downloaderName.isNullOrBlank()) listOf("name" to downloaderName) else emptyList()
        val resp = authedRequest(listOf("download", "stop", hash), method = "GET", query = q).getOrNull()
            ?: return false to "网络请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        return ok to (obj?.str("message") ?: if (ok) "已暂停下载任务" else "暂停失败（HTTP ${resp.status}）")
    }

    /** 删除指定下载任务（`DELETE /api/v1/download/{hash}?name=...`）。 */
    suspend fun removeDownload(hash: String, downloaderName: String? = null): Pair<Boolean, String> {
        if (hash.isBlank()) return false to "任务缺少 Hash 标识"
        val q = if (!downloaderName.isNullOrBlank()) listOf("name" to downloaderName) else emptyList()
        val resp = authedRequest(listOf("download", hash), method = "DELETE", query = q).getOrNull()
            ?: return false to "网络请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        return ok to (obj?.str("message") ?: if (ok) "已移除下载任务" else "移除失败（HTTP ${resp.status}）")
    }

    // ==================== 文件 / 整理历史 / 队列 ====================

    /** 浏览指定实例目录，保留 fileid 等定位数据及调用方已固定的认证对象。 */
    suspend fun fetchFiles(
        storage: String = "local",
        path: String = "/",
        directory: StorageFileDto? = null,
        expectedSession: SessionState.Authenticated? = null,
    ): List<StorageFileDto> {
        if (expectedSession != null && _session.value !== expectedSession) return emptyList()
        val body = directory?.requestPayload(storage)?.toString()
            ?: """{"storage":"${esc(storage)}","path":"${esc(path)}","type":"dir"}"""
        val resp = authedRequest(
            listOf("storage", "list"), method = "POST", body = body, expectedSession = expectedSession,
        ).getOrNull()
        if (expectedSession != null && _session.value !== expectedSession) return emptyList()
        return extractArray(resp?.body).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            StorageFileDto(
                storage = obj.str("storage") ?: storage,
                type = obj.str("type") ?: "file",
                path = obj.str("path") ?: "",
                name = obj.str("name") ?: return@mapNotNull null,
                extension = obj.str("extension"),
                size = obj.lng("size") ?: 0L,
                modifyTime = obj.str("modify_time") ?: "",
                fileId = obj.str("fileid"),
                parentFileId = obj.str("parent_fileid"),
                basename = obj.str("basename"),
                rawJson = obj.toString(),
            )
        }
    }

    /** 重命名存储中的文件或目录（`POST /api/v1/storage/rename`，目录递归时使用长超时）。 */
    suspend fun renameStorageItem(
        file: StorageFileDto,
        newName: String,
        recursive: Boolean = false,
    ): Pair<Boolean, String> {
        val clean = newName.trim()
        if (clean.isEmpty()) return false to "新名称不能为空"
        if (clean.contains('/') || clean.contains('\\')) return false to "名称不能包含路径分隔符"
        val query = buildList {
            add("new_name" to clean)
            if (recursive) add("recursive" to "true")
        }
        val resp = authedRequest(
            segments = listOf("storage", "rename"),
            method = "POST",
            query = query,
            body = file.requestPayload().toString(),
            readTimeoutSeconds = if (recursive) 180L else null,
        ).getOrNull() ?: return false to "网络请求失败，请检查连接"
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = root?.bool("success") ?: (resp.status in 200..299)
        val msg = root?.str("message")?.takeIf { it.isNotBlank() }
            ?: if (ok) "已重命名为「$clean」" else "重命名失败（HTTP ${resp.status}）"
        return ok to msg
    }

    /** 在指定目录创建子文件夹（`POST /api/v1/storage/mkdir`）。 */
    suspend fun createStorageFolder(directory: StorageFileDto, name: String): Pair<Boolean, String> {
        val clean = name.trim()
        if (clean.isEmpty()) return false to "文件夹名称不能为空"
        if (clean.contains('/') || clean.contains('\\')) return false to "名称不能包含路径分隔符"
        val resp = authedRequest(
            segments = listOf("storage", "mkdir"),
            method = "POST",
            query = listOf("name" to clean),
            body = directory.requestPayload().toString(),
        ).getOrNull() ?: return false to "网络请求失败，请检查连接"
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = root?.bool("success") ?: (resp.status in 200..299)
        val msg = root?.str("message")?.takeIf { it.isNotBlank() }
            ?: if (ok) "已创建文件夹「$clean」" else "创建文件夹失败（HTTP ${resp.status}）"
        return ok to msg
    }

    /** 删除存储中的文件或目录（`POST /api/v1/storage/delete`）。 */
    suspend fun deleteStorageItem(file: StorageFileDto): Pair<Boolean, String> {
        val resp = authedRequest(
            segments = listOf("storage", "delete"),
            method = "POST",
            body = file.requestPayload().toString(),
        ).getOrNull() ?: return false to "网络请求失败，请检查连接"
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = root?.bool("success") ?: (resp.status in 200..299)
        val msg = root?.str("message")?.takeIf { it.isNotBlank() }
            ?: if (ok) "已删除「${file.name}」" else "删除失败（HTTP ${resp.status}）"
        return ok to msg
    }

    /** 查询媒体整理推荐名称（`GET /api/v1/transfer/name`）。 */
    suspend fun recommendStorageName(path: String, isDirectory: Boolean): Pair<String?, String> {
        if (path.isBlank()) return null to "文件路径为空"
        val resp = authedRequest(
            segments = listOf("transfer", "name"),
            query = listOf(
                "path" to path,
                "filetype" to if (isDirectory) "dir" else "file",
            ),
            readTimeoutSeconds = 60L,
        ).getOrNull() ?: return null to "网络请求失败，请检查连接"
        Log.d("MoviePilotStorageName", "transfer/name path=$path status=${resp.status} body=${resp.body.take(500)}")
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = root?.bool("success") ?: (resp.status in 200..299)
        val name = root?.get("data").asObj()?.str("name")?.trim()
        val message = root?.str("message")?.takeIf { it.isNotBlank() }
        if (!ok || name.isNullOrBlank()) {
            return null to (message ?: "未识别到可用推荐名称")
        }
        return name to (message ?: "已填充智能识别名称")
    }

    /** 识别存储文件或目录路径对应的媒体身份（`GET /api/v1/media/recognize_file`）。 */
    suspend fun recognizeStorageItem(path: String): StorageRecognizeResultDto? {
        if (path.isBlank()) return null
        val resp = authedRequest(
            segments = listOf("media", "recognize_file"),
            query = listOf("path" to path),
            readTimeoutSeconds = 90L,
        ).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        // 统一响应封装为 `{success, message, data}`，识别实体位于 `data` 内。
        val root = extractObject(resp.body) ?: return null
        val meta = root["meta_info"].asObj()
        val media = root["media_info"].asObj()
        val title = media?.str("title")?.takeIf { it.isNotBlank() }
            ?: media?.str("name")?.takeIf { it.isNotBlank() }
            ?: meta?.str("name")?.takeIf { it.isNotBlank() }
            ?: meta?.str("title")?.takeIf { it.isNotBlank() }
            ?: return null

        val beginSeason = meta?.int("begin_season")
        val beginEpisode = meta?.int("begin_episode")
        val endEpisode = meta?.int("end_episode")
        val itemEpisode = if (beginSeason != null && beginEpisode != null) {
            val start = String.format(Locale.US, "S%02dE%02d", beginSeason, beginEpisode)
            if (endEpisode != null && endEpisode != beginEpisode) {
                start + String.format(Locale.US, "-E%02d", endEpisode)
            } else {
                start
            }
        } else {
            meta?.str("season_episode")?.takeIf { it.isNotBlank() }.orEmpty()
        }

        val seasonMap = media?.get("seasons").asObj()
        val episodesFromSeasons = seasonMap?.values
            ?.sumOf { it.asArr()?.size ?: 0 }
            ?: 0
        val episodeCount = media?.int("number_of_episodes")?.takeIf { it > 0 }
            ?: episodesFromSeasons
        val seasonCount = media?.int("number_of_seasons")?.takeIf { it > 0 }
            ?: seasonMap?.size
            ?: 0

        return StorageRecognizeResultDto(
            title = title,
            originalTitle = media?.str("original_title")?.takeIf { it.isNotBlank() }
                ?: media?.str("en_title").orEmpty(),
            type = media?.str("type") ?: meta?.str("type").orEmpty(),
            year = media?.str("year") ?: meta?.str("year").orEmpty(),
            seasonEpisode = itemEpisode,
            category = media?.str("library_category")?.takeIf { it.isNotBlank() }
                ?: media?.str("category")?.takeIf { it.isNotBlank() }
                ?: meta?.str("category").orEmpty(),
            resolution = meta?.str("resource_pix").orEmpty(),
            resourceType = meta?.str("resource_type").orEmpty(),
            resourceTeam = meta?.str("resource_team").orEmpty(),
            videoEncode = meta?.str("video_encode").orEmpty(),
            audioEncode = meta?.str("audio_encode").orEmpty(),
            webSource = meta?.str("web_source").orEmpty(),
            mediaSource = media?.str("media_source") ?: meta?.str("media_source").orEmpty(),
            mediaId = media?.str("media_id") ?: meta?.str("media_id").orEmpty(),
            overview = media?.str("overview").orEmpty(),
            posterPath = media?.str("poster_path")?.takeIf { it.isNotBlank() }.orEmpty(),
            episodeCount = episodeCount,
            seasonCount = seasonCount,
            itemEpisode = itemEpisode,
        )
    }

    /**
     * 按路径自动识别并刮削存储项目（`POST /api/v1/media/scrape/{storage}`）。
     * 目录由后端递归处理；字幕与歌词等项目由调用方在入口处过滤。
     */
    suspend fun scrapeStorageItem(file: StorageFileDto): Pair<Boolean, String> {
        if (file.path.isBlank()) return false to "刮削路径无效"
        val resp = authedRequest(
            segments = listOf("media", "scrape", file.storage),
            method = "POST",
            body = file.requestPayload().toString(),
            readTimeoutSeconds = 300L,
        ).getOrNull() ?: return false to "网络请求失败，请检查连接"
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = root?.bool("success") ?: (resp.status in 200..299)
        val msg = root?.str("message")?.takeIf { it.isNotBlank() }
            ?: if (ok) "「${file.name}」刮削完成" else "刮削失败（HTTP ${resp.status}）"
        return ok to msg
    }

    /** 订阅系统处理进度 SSE（`GET /api/v1/system/progress/{processType}`）。 */
    fun streamSystemProgress(processType: String): Flow<SseEventFfi>? {
        if (processType.isBlank()) return null
        val auth = _session.value as? SessionState.Authenticated ?: return null
        val url = runCatching {
            RustCoreBridge.buildEndpointUrl(auth.serverUrl, listOf("system", "progress", processType))
        }.getOrNull() ?: return null
        return transport.streamSse(url = url, token = auth.token, cookieRequest = captureRequestCookies(auth))
    }

    /** 小组件仍查询最近 50 条。历史列表传入自己的服务端页码、状态和所属会话。 */
    suspend fun fetchTransferHistory(
        search: String = "",
        strictWidget: Boolean = false,
        page: Int = 1,
        count: Int = 50,
        status: Boolean? = null,
        expectedSession: SessionState.Authenticated? = null,
    ): Pair<Int, List<TransferHistoryDto>> {
        val query = buildList {
            add("page" to page.toString())
            add("count" to count.toString())
            if (search.isNotBlank()) add("title" to search.trim())
            if (status != null) add("status" to status.toString())
        }
        val path = listOf("history", "transfer")
        val resp = if (strictWidget) widgetResponseOrThrow(path, query = query)
        else {
            val result = authedRequest(path, query = query, expectedSession = expectedSession, cancellable = true)
            if (expectedSession != null) result.getOrThrow() else result.getOrNull() ?: return 0 to emptyList()
        }
        if (expectedSession != null) {
            check(_session.value === expectedSession) { "请求所属会话已切换" }
        }
        return parseOnDefault {
            val dataObj = extractObject(resp.body)
            if (expectedSession != null) {
                check(resp.status in 200..299 && json.parseToJsonElement(resp.body).asObj()?.bool("success") == true &&
                    dataObj != null && dataObj.int("total")?.let { it >= 0 } == true && dataObj["list"] is JsonArray) { "整理历史读取失败" }
            } else if (strictWidget) {
                require(dataObj != null && hasArrayPayload(resp.body)) { "整理历史响应格式无效" }
            }
            val total = dataObj?.int("total") ?: 0
            val list = extractArray(resp.body).mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val srcFile = obj["src_fileitem"].asObj()
                val destFile = obj["dest_fileitem"].asObj()
                TransferHistoryDto(
                    id = obj.int("id") ?: 0,
                    title = obj.str("title") ?: return@mapNotNull null,
                    type = obj.str("type") ?: "电影",
                    year = obj.str("year") ?: "",
                    seasons = obj.str("seasons") ?: "",
                    episodes = obj.str("episodes") ?: "",
                    status = obj.bool("status") ?: true,
                    mode = obj.str("mode") ?: "copy",
                    date = obj.str("date") ?: "",
                    errmsg = obj.str("errmsg"),
                    src = obj.str("src") ?: "",
                    dest = obj.str("dest") ?: "",
                    srcStorage = srcFile?.str("storage") ?: obj.str("src_storage") ?: "local",
                    destStorage = destFile?.str("storage") ?: obj.str("dest_storage") ?: "local",
                    sizeBytes = srcFile?.lng("size") ?: 0L,
                    image = resolveImageUrl(obj.str("image"), maxWidth = 320),
                    rawJson = obj.toString(),
                )
            }
            (if (total > 0) total else list.size) to list
        }
    }

    /**
     * 删除整理历史记录并按需清理源文件/目标文件（调用 `DELETE /api/v1/history/transfer?deletesrc=...&deletedest=...`，
     * 请求体完整携带服务端 `TransferHistory` JSON 对象，1:1 对齐 MoviePilot `history.py`）。
     */
    suspend fun deleteTransferHistory(
        record: TransferHistoryDto,
        deleteSrc: Boolean,
        deleteDest: Boolean,
    ): Pair<Boolean, String> {
        val bodyJson = record.rawJson.takeIf { it.isNotBlank() } ?: JsonObject(
            mapOf(
                "id" to JsonPrimitive(record.id),
                "title" to JsonPrimitive(record.title),
                "type" to JsonPrimitive(record.type),
                "year" to JsonPrimitive(record.year),
                "seasons" to JsonPrimitive(record.seasons),
                "episodes" to JsonPrimitive(record.episodes),
                "src" to JsonPrimitive(record.src),
                "dest" to JsonPrimitive(record.dest),
                "src_storage" to JsonPrimitive(record.srcStorage),
                "dest_storage" to JsonPrimitive(record.destStorage),
                "mode" to JsonPrimitive(record.mode),
                "status" to JsonPrimitive(record.status),
                "date" to JsonPrimitive(record.date),
            ),
        ).toString()
        val resp = authedRequest(
            segments = listOf("history", "transfer"),
            method = "DELETE",
            query = listOf(
                "deletesrc" to deleteSrc.toString(),
                "deletedest" to deleteDest.toString(),
            ),
            body = bodyJson,
        ).getOrNull() ?: return false to "删除请求失败，请检查网络连接"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        val msg = obj?.str("message") ?: if (ok) "整理记录已移除" else "删除失败（HTTP ${resp.status}）"
        return ok to msg
    }

    /** 读取当前会话的整理队列，保留分组的每项文件，也接受旧服务的单条任务。 */
    suspend fun fetchTransferQueue(expectedSession: SessionState.Authenticated): List<TransferQueueItemDto> {
        val response = authedRequest(
            listOf("transfer", "queue"), expectedSession = expectedSession, cancellable = true,
        ).getOrThrow()
        currentCoroutineContext().ensureActive()
        check(_session.value === expectedSession) { "请求所属会话已切换" }
        return parseOnDefault {
            val root = json.parseToJsonElement(response.body)
            check(response.status in 200..299 && root.asObj()?.bool("success") != false) { "整理队列读取失败" }
            val jobs = requireNotNull(extractArrayPayload(root)) { "整理队列响应格式无效" }
            jobs.flatMap { item ->
                val job = item.asObj() ?: return@flatMap emptyList()
                val media = job["media"].asObj()
                val groupedTasks = job["tasks"].asArr()
                val tasks = groupedTasks?.mapNotNull { it.asObj() } ?: listOf(job)
                tasks.map { task ->
                    val file = task["fileitem"].asObj()
                    val resolvedPath = file?.str("path") ?: task.str("src").orEmpty()
                    TransferQueueItemDto(
                        title = media?.str("title_year") ?: media?.str("title") ?: file?.str("name")
                            ?: task.str("title") ?: file?.str("path") ?: task.str("src").orEmpty(),
                        src = resolvedPath,
                        dest = task.str("target") ?: task.str("dest").orEmpty(),
                        state = task.str("state") ?: "waiting",
                        size = file?.lng("size") ?: 0L,
                        storage = file?.str("storage").orEmpty(),
                        type = file?.str("type") ?: "file",
                        path = resolvedPath,
                        name = file?.str("name").orEmpty(),
                        fileItemJson = file?.toString().orEmpty(),
                    )
                }
            }
        }
    }

    /**
     * 从整理队列中移除/取消指定任务（调用 `DELETE /api/v1/transfer/queue`）。
     * 优先透传服务端下发的完整 `fileitem` JSON，避免缺失存储类型或文件 ID 字段。
     */
    suspend fun removeFromTransferQueue(item: TransferQueueItemDto): Pair<Boolean, String> {
        val path = item.path.ifBlank { item.src }
        if (path.isBlank()) return false to "文件路径为空，无法取消整理任务"
        val body = item.fileItemJson.takeIf { it.isNotBlank() } ?: buildJsonObject {
            put("storage", item.storage.ifBlank { "local" })
            put("type", item.type.ifBlank { "file" })
            put("path", path)
            put("name", item.name.ifBlank { path.substringAfterLast('/') })
            if (item.size > 0L) put("size", item.size)
        }.toString()
        val resp = authedRequest(
            segments = listOf("transfer", "queue"),
            method = "DELETE",
            body = body,
        ).getOrNull() ?: return false to "请求失败，请检查网络连接"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        val msg = obj?.str("message")?.takeIf { it.isNotBlank() }
            ?: if (ok) "已从整理队列中移除" else "取消失败（HTTP ${resp.status}）"
        return ok to msg
    }

    // ==================== 仪表盘 / 定时服务 / 插件图表 / 系统日志 / 真实诊断 ====================

    /**
     * 只读取所选 CPU/内存/下载器指标，不刷新整页、不写缓存或桌面小组件。
     * 每个请求固定认证信息并限制读超时 5 秒、总调用 6 秒；取消会中止底层请求并向上传播。
     * 下载器还受管理员权限及资源搜索全局开关约束；会话失效或字段失败返回 null，不能解释为零。
     */
    suspend fun fetchDashboardResourceUsage(
        expectedSession: DashboardResourceSessionSnapshot,
        includeCpu: Boolean = true,
        includeMemory: Boolean = true,
        includeDownloader: Boolean = false,
    ): DashboardResourceUsageResult = coroutineScope {
        currentCoroutineContext().ensureActive()
        val auth = synchronized(sessionLock) { dashboardResourceAuth(expectedSession) }
            ?: return@coroutineScope DashboardResourceUsageResult()

        /** 同时核对资源开关与当前仪表板会话的管理权限。 */
        fun downloaderAllowed(): Boolean = _resourceSearchEnabled.value && synchronized(sessionLock) {
            dashboardResourceAuth(expectedSession)?.permissions?.allowsManagement("downloading") == true
        }

        /** 下载管理仅授予下载速率，其余系统遥测仍需管理员身份。 */
        fun metricAllowed(metric: String): Boolean =
            if (metric == "downloader") downloaderAllowed() else auth.permissions.admin

        /** 以固定会话和超时读取单项指标，失效或失败时返回空值。 */
        suspend fun <T> readMetric(metric: String, parse: (String?) -> T?): T? {
            currentCoroutineContext().ensureActive()
            if (!isDashboardResourceSessionCurrent(expectedSession)) return null
            if (!metricAllowed(metric)) return null
            val response = authedRequest(
                segments = listOf("dashboard", metric),
                expectedSession = auth,
                readTimeoutSeconds = 5L,
                callTimeoutSeconds = 6L,
                cancellable = true,
                expectedResourceSession = expectedSession,
            ).getOrElse { failure ->
                if (failure is CancellationException) throw failure
                currentCoroutineContext().ensureActive()
                return null
            }
            currentCoroutineContext().ensureActive()
            if (!metricAllowed(metric)) return null
            return if (response.status in 200..299) parse(response.body) else null
        }

        val cpu = if (includeCpu) async { readMetric("cpu", DashboardResourceUsageParser::cpuPercent) } else null
        val memory = if (includeMemory) async { readMetric("memory", DashboardResourceUsageParser::memoryPercent) } else null
        val downloader = if (includeDownloader && downloaderAllowed()) {
            async { readMetric("downloader", DashboardResourceUsageParser::downloader) }
        } else null
        val result = DashboardResourceUsageResult(cpu?.await(), memory?.await(), downloader?.await())
        currentCoroutineContext().ensureActive()
        synchronized(sessionLock) {
            if (dashboardResourceAuth(expectedSession) == null) DashboardResourceUsageResult()
            else if (!downloaderAllowed()) result.copy(downloader = null)
            else result
        }
    }

    /** 并发拉取仪表盘核心统计；普通页面允许局部降级，但只有关键响应全成功才发布桌面快照，失败保留原期限缓存。 */
    suspend fun fetchDashboardStats(
        includeDownloader: Boolean = _resourceSearchEnabled.value,
        strictWidget: Boolean = false,
    ): DashboardStatsDto {
        val (snapshotAuth, snapshotGeneration) = synchronized(sessionLock) {
            (_session.value as? SessionState.Authenticated) to sessionGeneration
        }
        val expectedWidgetGeneration = snapshotAuth?.let {
            NativeWidgetSessionStore.generationForAuthentication(appContext, it.serverUrl, it.token)
        }
        suspend fun readEndpoint(metric: String): NativeHttpResponse? = if (strictWidget) {
            widgetResponseOrThrow(listOf("dashboard", metric))
        } else {
            val perms = snapshotAuth?.permissions
            val allowed = when (metric) {
                "statistic" -> perms?.library == true
                "downloader" -> perms?.allowsManagement("downloading") == true
                "transfer" -> perms?.allowsManagement("history") == true
                else -> perms?.admin == true
            }
            if (allowed) authedRequest(listOf("dashboard", metric), expectedSession = snapshotAuth, cancellable = true).getOrNull() else null
        }
        val (statisticResponse, storageResponse, downloaderResponse, transferResponse, cpuResponse, memoryResponse) = coroutineScope {
            val statDef = async { readEndpoint("statistic") }
            val storageDef = async { readEndpoint("storage") }
            val dlDef = if (includeDownloader) async { readEndpoint("downloader") } else null
            val transferDef = async { readEndpoint("transfer") }
            val cpuDef = async { readEndpoint("cpu") }
            val memDef = async { readEndpoint("memory") }
            listOf(
                statDef.await(),
                storageDef.await(),
                dlDef?.await(),
                transferDef.await(),
                cpuDef.await(),
                memDef.await(),
            )
        }.let { responses ->
            DashboardResponseBundle(
                statistic = responses[0],
                storage = responses[1],
                downloader = responses[2],
                transfer = responses[3],
                cpu = responses[4],
                memory = responses[5],
            )
        }

        val (stats, complete) = parseOnDefault {
            val statObj = extractObject(statisticResponse?.body)
            val storageObj = extractObject(storageResponse?.body)
            if (strictWidget) require(statObj != null && storageObj != null) { "仪表盘统计响应格式无效" }
            val dlObj = extractObject(downloaderResponse?.body)
            if (strictWidget && includeDownloader) require(dlObj != null) { "下载器统计响应格式无效" }
            val transferArr = extractArray(transferResponse?.body)
            if (strictWidget) require(hasArrayPayload(transferResponse?.body)) { "流量统计响应格式无效" }
            val cpuResp = cpuResponse?.body
            if (strictWidget) {
                val cpuRoot = runCatching { json.parseToJsonElement(cpuResp.orEmpty()) }.getOrNull()
                require(cpuRoot is JsonPrimitive || (cpuRoot as? JsonObject)?.get("data") is JsonPrimitive) { "CPU 统计响应格式无效" }
            }
            val memObj = extractObject(memoryResponse?.body)
            if (strictWidget) require(memObj != null) { "内存统计响应格式无效" }

            val cpuVal = runCatching {
                val root = json.parseToJsonElement(cpuResp ?: "{}")
                when (root) {
                    is JsonPrimitive -> root.doubleOrNull
                    is JsonObject -> root["data"].asPrim()?.doubleOrNull
                    else -> null
                }
            }.getOrNull() ?: 0.0

            val memUsage = memObj?.dbl("usage")
                ?: memObj?.let {
                    val u = it.dbl("used") ?: 0.0
                    val t = it.dbl("total") ?: 1.0
                    if (t > 0) u / t * 100.0 else 0.0
                } ?: 0.0

            val days = transferArr.mapNotNull { it.asPrim()?.intOrNull }

            val parsedStats = DashboardStatsDto(
                movieCount = statObj?.int("movie_count") ?: 0,
                tvCount = statObj?.int("tv_count") ?: 0,
                episodeCount = statObj?.int("episode_count"),
                musicCount = statObj?.int("music_count") ?: 0,
                movieCountMonth = statObj?.int("movie_count_month") ?: 0,
                tvCountMonth = statObj?.int("tv_count_month") ?: 0,
                episodeCountMonth = statObj?.int("episode_count_month") ?: 0,
                musicCountMonth = statObj?.int("music_count_month") ?: 0,
                usedBytes = storageObj?.dbl("used_storage") ?: 0.0,
                totalBytes = storageObj?.dbl("total_storage") ?: 0.0,
                downloadSpeed = dlObj?.dbl("download_speed") ?: 0.0,
                uploadSpeed = dlObj?.dbl("upload_speed") ?: 0.0,
                totalDownloadBytes = dlObj?.dbl("download_size") ?: 0.0,
                cpuPercent = cpuVal,
                memoryPercent = memUsage,
                transfer7Days = days,
            )
            val keyResponses = listOfNotNull(statisticResponse, storageResponse, transferResponse, cpuResponse, memoryResponse) +
                listOfNotNull(downloaderResponse)
            val expectedCount = if (includeDownloader) 6 else 5
            val isComplete = keyResponses.size == expectedCount && keyResponses.all { it.status in 200..299 } &&
                statObj != null && storageObj != null && (!includeDownloader || dlObj != null) &&
                hasArrayPayload(transferResponse?.body) && memObj != null &&
                DashboardResourceUsageParser.cpuPercent(cpuResp.orEmpty()) != null
            parsedStats to isComplete
        }
        if (!strictWidget) {
            if (complete) {
                persistWidgetSnapshot(stats, snapshotAuth, snapshotGeneration)
            } else if (expectedWidgetGeneration != null) {
                synchronized(sessionLock) {
                    if (snapshotGeneration == sessionGeneration && _session.value === snapshotAuth) {
                        val prefs = appContext.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE)
                        val prefix = if (prefs.contains("overview_${NativeWidgetSessionStore.GENERATION_KEY}")) "overview_" else ""
                        NativeWidgetSessionStore.markRefreshFailedIfCurrent(appContext, expectedWidgetGeneration, prefs, prefix)
                    }
                }
            }
        }
        return stats
    }

    /** 仪表盘六项并发响应的内部解构容器。 */
    private data class DashboardResponseBundle(
        val statistic: NativeHttpResponse?,
        val storage: NativeHttpResponse?,
        val downloader: NativeHttpResponse?,
        val transfer: NativeHttpResponse?,
        val cpu: NativeHttpResponse?,
        val memory: NativeHttpResponse?,
    )

    /** 请求并严格校验小组件使用的 API 响应，避免传输或 HTTP 失败被转换成空业务数据。 */
    private suspend fun widgetResponseOrThrow(
        segments: List<String>,
        query: List<Pair<String, String>> = emptyList(),
        trailingSlash: Boolean = false,
    ): NativeHttpResponse {
        val response = authedRequest(segments, query = query, trailingSlash = trailingSlash).getOrThrow()
        check(response.status in 200..299) { "小组件数据请求失败（HTTP ${response.status}）" }
        return response
    }

    /** 确认响应体实际含数组字段，区分合法空数组与错误对象被通用解析器降级的结果。 */
    private fun hasArrayPayload(body: String?): Boolean {
        val root = runCatching { json.parseToJsonElement(body.orEmpty()) }.getOrNull() ?: return false
        if (root is JsonArray) return true
        val obj = root as? JsonObject ?: return false
        val data = obj["data"]
        return data is JsonArray || (data as? JsonObject)?.let { it["list"] is JsonArray || it["items"] is JsonArray } == true ||
            obj["list"] is JsonArray || obj["items"] is JsonArray
    }

    /** 将速率转换为仪表板显示文本。 */
    private fun formatRateLabel(bytesPerSec: Double): String = when {
        bytesPerSec >= 1024.0 * 1024.0 * 1024.0 -> String.format("%.1f GB/s", bytesPerSec / (1024.0 * 1024.0 * 1024.0))
        bytesPerSec >= 1024.0 * 1024.0 -> String.format("%.1f MB/s", bytesPerSec / (1024.0 * 1024.0))
        bytesPerSec >= 1024.0 -> String.format("%.1f KB/s", bytesPerSec / 1024.0)
        bytesPerSec > 0.0 -> String.format("%.0f B/s", bytesPerSec)
        else -> "0 B/s"
    }

    /** 将存储容量转换为仪表板显示文本。 */
    private fun formatStorageLabel(bytes: Double): String = when {
        bytes >= 1024.0 * 1024.0 * 1024.0 * 1024.0 -> String.format("%.2f TB", bytes / (1024.0 * 1024.0 * 1024.0 * 1024.0))
        bytes >= 1024.0 * 1024.0 * 1024.0 -> String.format("%.1f GB", bytes / (1024.0 * 1024.0 * 1024.0))
        bytes >= 1024.0 * 1024.0 -> String.format("%.1f MB", bytes / (1024.0 * 1024.0))
        bytes > 0.0 -> String.format("%.0f KB", bytes / 1024.0)
        else -> "—"
    }

    /** 生成概览区域使用的 JSON 数据。 */
    private fun buildOverviewSectionJson(stats: DashboardStatsDto, nowTime: String): JsonObject {
        val dlRate = formatRateLabel(stats.downloadSpeed)
        val ulRate = formatRateLabel(stats.uploadSpeed)
        val freeBytes = (stats.totalBytes - stats.usedBytes).coerceAtLeast(0.0)
        return buildJsonObject {
            put("content", "overview")
            put("title", "系统概览")
            put("updatedAt", nowTime)
            put(
                "metrics",
                JsonArray(
                    listOf(
                        buildJsonObject {
                            put("id", "cpu")
                            put("title", "CPU 占用")
                            put("value", String.format("%.1f%%", stats.cpuPercent))
                            put("tone", if (stats.cpuPercent >= 85.0) "warning" else "accent")
                        },
                        buildJsonObject {
                            put("id", "memory")
                            put("title", "内存占用")
                            put("value", String.format("%.1f%%", stats.memoryPercent))
                            put("tone", if (stats.memoryPercent >= 85.0) "warning" else "default")
                        },
                        buildJsonObject {
                            put("id", "networkDownload")
                            put("title", "下载速度")
                            put("value", dlRate)
                            put("tone", "success")
                        },
                        buildJsonObject {
                            put("id", "networkUpload")
                            put("title", "上传速度")
                            put("value", ulRate)
                            put("tone", "default")
                        },
                        buildJsonObject {
                            put("id", "storageUsed")
                            put("title", "已用存储")
                            put("value", formatStorageLabel(stats.usedBytes))
                            put("tone", "default")
                        },
                        buildJsonObject {
                            put("id", "freeSpace")
                            put("title", "剩余空间")
                            put("value", if (stats.totalBytes > 0.0) formatStorageLabel(freeBytes) else "—")
                            put("tone", "default")
                        },
                    ),
                ),
            )
            put("items", JsonArray(emptyList()))
        }
    }

    /** 仅更新主体概览分区的作用域与期限，避免续期其它未刷新的卡片分区。 */
    private fun persistWidgetSnapshot(
        stats: DashboardStatsDto,
        expectedAuth: SessionState.Authenticated?,
        expectedGeneration: Long,
    ) {
        if (expectedAuth == null) return
        synchronized(sessionLock) {
            if (sessionGeneration != expectedGeneration || _session.value !== expectedAuth) return
            val widgetGeneration = NativeWidgetSessionStore.generationForAuthentication(appContext, expectedAuth.serverUrl, expectedAuth.token)
                ?: return
            NativeWidgetSessionStore.commitIfCurrent(appContext, widgetGeneration) {
            runCatching {
            val serverHost = expectedAuth.serverUrl
                ?.substringAfter("://")
                ?.substringBefore("/")
                ?.ifBlank { "MoviePilot" } ?: "MoviePilot"
            val speedStr = formatRateLabel(stats.downloadSpeed)
            val nowTime = java.text.SimpleDateFormat("HH:mm", java.util.Locale.getDefault()).format(java.util.Date())
            val overviewJson = buildOverviewSectionJson(stats, nowTime).toString()
            val prefs = appContext.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE)
            var editor = NativeWidgetSessionStore.stampCurrentScope(
                prefs.edit(),
                appContext,
                prefix = "overview_",
            )
                .putInt("movies", stats.movieCount)
                .putInt("tvs", stats.tvCount)
                .putString("speed", speedStr)
                .putString("server", serverHost)
                .putString("updated_at", nowTime)
                .putString("overview", overviewJson)
            if (prefs.getString("imports", null).isNullOrBlank()) {
                val totalMedia = stats.movieCount + stats.tvCount + stats.musicCount
                val fallbackImports = buildJsonObject {
                    put("content", "imports")
                    put("title", "近期入库")
                    put("updatedAt", nowTime)
                    put(
                        "metrics",
                        JsonArray(
                            listOf(
                                buildJsonObject { put("id", "count"); put("title", "总入库"); put("value", totalMedia.toString()); put("tone", "accent") },
                                buildJsonObject { put("id", "typeMOVIE"); put("title", "电影"); put("value", stats.movieCount.toString()) },
                                buildJsonObject { put("id", "typeTV"); put("title", "电视剧"); put("value", stats.tvCount.toString()) },
                                buildJsonObject { put("id", "typeMUSIC"); put("title", "音乐"); put("value", stats.musicCount.toString()) },
                            ),
                        ),
                    )
                    put("items", JsonArray(emptyList()))
                }
                editor = NativeWidgetSessionStore.stampCurrentScope(
                    editor,
                    appContext,
                    prefix = "imports_",
                )
                editor.putString("imports", fallbackImports.toString())
            }
            editor.apply()
            val updateIntent = Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).apply {
                setPackage(appContext.packageName)
            }
            appContext.sendBroadcast(updateIntent)
            }
            }
        }
    }

    /** 完整同步 APP 主体桌面小组件的 4 类核心快照（`overview` / `downloads` / `imports` / `subscriptions`）至 `"mp_widget_snapshot_v1"`。 */
    suspend fun syncAppWidgetSnapshot(): Boolean = coroutineScope {
        val (expectedAuth, expectedGeneration) = synchronized(sessionLock) {
            val auth = _session.value as? SessionState.Authenticated ?: return@coroutineScope false
            auth to sessionGeneration
        }
        val expectedWidgetGeneration = NativeWidgetSessionStore.currentGeneration(appContext)
            ?: return@coroutineScope false
        runCatching {
            val statsDef = async { runCatching { fetchDashboardStats(strictWidget = true) } }
            val dlDef = async { runCatching { fetchDownloads(strictWidget = true) } }
            val histDef = async { runCatching { fetchTransferHistory(strictWidget = true) } }
            val subDef = async { runCatching { fetchSubscriptions(forceRefresh = true, strictWidget = true) } }

            val statsResult = statsDef.await()
            val downloadsResult = dlDef.await()
            val historyResult = histDef.await()
            val subscriptionsResult = subDef.await()
            if (listOf(statsResult, downloadsResult, historyResult, subscriptionsResult).any { it.isFailure }) {
                val prefs = appContext.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE)
                listOf("", "overview_", "downloads_", "imports_", "subscriptions_").forEach { prefix ->
                    NativeWidgetSessionStore.markRefreshFailedIfCurrent(
                        appContext,
                        expectedWidgetGeneration,
                        prefs,
                        prefix = prefix,
                    )
                }
                return@runCatching false
            }
            val stats = statsResult.getOrThrow()
            val downloads = downloadsResult.getOrThrow()
            val (historyTotal, historyItems) = historyResult.getOrThrow()
            val subs = subscriptionsResult.getOrThrow()
            val nowTime = java.text.SimpleDateFormat("HH:mm", java.util.Locale.getDefault()).format(java.util.Date())
            val serverHost = expectedAuth.serverUrl
                .substringAfter("://")
                ?.substringBefore("/")
                ?.ifBlank { "MoviePilot" } ?: "MoviePilot"

            val overviewObj = buildOverviewSectionJson(stats, nowTime)
            val freeBytes = (stats.totalBytes - stats.usedBytes).coerceAtLeast(0.0)
            val downloadingCount = downloads.count { !it.state.lowercase().contains("pause") && !it.state.lowercase().contains("stop") }
            val pausedCount = (downloads.size - downloadingCount).coerceAtLeast(0)
            val downloadsObj = buildJsonObject {
                put("content", "downloads")
                put("title", "下载状态")
                put("updatedAt", nowTime)
                put(
                    "metrics",
                    JsonArray(
                        listOf(
                            buildJsonObject { put("id", "downloadSpeed"); put("title", "下载速度"); put("value", formatRateLabel(stats.downloadSpeed)); put("tone", "success") },
                            buildJsonObject { put("id", "uploadSpeed"); put("title", "上传速度"); put("value", formatRateLabel(stats.uploadSpeed)) },
                            buildJsonObject { put("id", "freeSpace"); put("title", "剩余空间"); put("value", if (stats.totalBytes > 0.0) formatStorageLabel(freeBytes) else "—") },
                            buildJsonObject { put("id", "count"); put("title", "任务数"); put("value", downloads.size.toString()); put("tone", "accent") },
                            buildJsonObject { put("id", "statedownloading"); put("title", "下载中"); put("value", downloadingCount.toString()) },
                            buildJsonObject { put("id", "statepaused"); put("title", "已暂停"); put("value", pausedCount.toString()) },
                        ),
                    ),
                )
                put(
                    "items",
                    JsonArray(
                        downloads.take(6).mapIndexed { idx, task ->
                            val normProg = (if (task.progress > 1.0) task.progress / 100.0 else task.progress).coerceIn(0.0, 1.0)
                            val subParts = listOfNotNull(
                                task.seasonEpisode.takeIf { it.isNotBlank() },
                                task.dlspeed.takeIf { it.isNotBlank() },
                                task.leftTime.takeIf { it.isNotBlank() }?.let { "剩余 $it" },
                            )
                            buildJsonObject {
                                put("id", task.hash.ifBlank { "dl-$idx" })
                                put("title", task.name.ifBlank { task.title })
                                put("subtitle", subParts.joinToString(" · "))
                                put("progress", normProg)
                            }
                        },
                    ),
                )
            }

            val successHistory = historyItems.filter { it.status }
            val totalImports = if (historyTotal > 0) historyTotal else (stats.movieCount + stats.tvCount + stats.musicCount)
            val importsObj = buildJsonObject {
                put("content", "imports")
                put("title", "近期入库")
                put("updatedAt", nowTime)
                put(
                    "metrics",
                    JsonArray(
                        listOf(
                            buildJsonObject { put("id", "count"); put("title", "总入库"); put("value", totalImports.toString()); put("tone", "accent") },
                            buildJsonObject { put("id", "typeMOVIE"); put("title", "电影"); put("value", stats.movieCount.toString()) },
                            buildJsonObject { put("id", "typeTV"); put("title", "电视剧"); put("value", stats.tvCount.toString()) },
                            buildJsonObject { put("id", "typeMUSIC"); put("title", "音乐"); put("value", stats.musicCount.toString()) },
                        ),
                    ),
                )
                put(
                    "items",
                    JsonArray(
                        successHistory.take(6).mapIndexed { idx, item ->
                            val se = listOf(item.seasons, item.episodes).filter { it.isNotBlank() }.joinToString(" ")
                            val subParts = listOfNotNull(
                                item.year.takeIf { it.isNotBlank() },
                                item.type.takeIf { it.isNotBlank() },
                                se.takeIf { it.isNotBlank() },
                                item.date.takeIf { it.isNotBlank() },
                            )
                            buildJsonObject {
                                put("id", "imp-${item.id}-$idx")
                                put("title", item.title)
                                put("subtitle", subParts.joinToString(" · "))
                            }
                        },
                    ),
                )
            }

            val movieSubs = subs.count { !isTvType(it.type) && !it.type.contains("音乐") && !it.type.lowercase().contains("music") }
            val tvSubs = subs.count { isTvType(it.type) }
            val musicSubs = (subs.size - movieSubs - tvSubs).coerceAtLeast(0)
            val activeSubs = subs.count { it.state.equals("R", true) || it.state.equals("N", true) }
            val subscriptionsObj = buildJsonObject {
                put("content", "subscriptions")
                put("title", "订阅")
                put("updatedAt", nowTime)
                put(
                    "metrics",
                    JsonArray(
                        listOf(
                            buildJsonObject { put("id", "count"); put("title", "总订阅"); put("value", subs.size.toString()); put("tone", "accent") },
                            buildJsonObject { put("id", "typeMOVIE"); put("title", "电影"); put("value", movieSubs.toString()) },
                            buildJsonObject { put("id", "typeTV"); put("title", "电视剧"); put("value", tvSubs.toString()) },
                            buildJsonObject { put("id", "stateR"); put("title", "订阅中"); put("value", activeSubs.toString()); put("tone", "success") },
                        ) + if (musicSubs > 0) {
                            listOf(buildJsonObject { put("id", "typeMUSIC"); put("title", "音乐"); put("value", musicSubs.toString()) })
                        } else {
                            emptyList()
                        },
                    ),
                )
                put(
                    "items",
                    JsonArray(
                        subs.take(6).mapIndexed { idx, sub ->
                            val doneEp = (sub.totalEpisode - sub.lackEpisode).coerceAtLeast(0)
                            val prog = if (sub.totalEpisode > 0) (doneEp.toDouble() / sub.totalEpisode.toDouble()).coerceIn(0.0, 1.0) else null
                            val subParts = buildList {
                                add(if (isTvType(sub.type)) "电视剧" else sub.type.ifBlank { "电影" })
                                if (isTvType(sub.type) && (sub.season ?: 0) > 0) add("S%02d".format(sub.season))
                                if (sub.totalEpisode > 0) add("$doneEp/${sub.totalEpisode} 集")
                                if (sub.resolution.isNotBlank()) add(sub.resolution)
                            }
                            buildJsonObject {
                                put("id", "sub-${sub.id}-$idx")
                                put("title", sub.name)
                                put("subtitle", subParts.joinToString(" · "))
                                if (prog != null) put("progress", prog)
                            }
                        },
                    ),
                )
            }

            val committed = synchronized(sessionLock) {
                if (sessionGeneration != expectedGeneration || _session.value !== expectedAuth) return@synchronized false
                NativeWidgetSessionStore.commitIfCurrent(appContext, expectedWidgetGeneration) {
                val prefs = appContext.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE)
                var editor = NativeWidgetSessionStore.stampCurrentScope(prefs.edit(), appContext)
                listOf("overview", "downloads", "imports", "subscriptions").forEach { section ->
                    editor = NativeWidgetSessionStore.stampCurrentScope(
                        editor,
                        appContext,
                        prefix = "${section}_",
                    )
                }
                editor
                .putInt("movies", stats.movieCount)
                .putInt("tvs", stats.tvCount)
                .putString("speed", formatRateLabel(stats.downloadSpeed))
                .putString("server", serverHost)
                .putString("updated_at", nowTime)
                .putString("overview", overviewObj.toString())
                .putString("downloads", downloadsObj.toString())
                .putString("imports", importsObj.toString())
                .putString("subscriptions", subscriptionsObj.toString())
                .apply()
                }
            }
            if (!committed) return@runCatching false

            val updateIntent = Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).apply {
                setPackage(appContext.packageName)
            }
            appContext.sendBroadcast(updateIntent)
            true
        }.getOrDefault(false)
    }

    /** 拉取已启用模块并合并目录元数据，按资源策略过滤站点及下载器模块；主列表失败时报告错误。 */
    suspend fun fetchSystemModules(): List<SystemModuleStatusDto> = coroutineScope {
        val listDef = async { authedRequest(listOf("system", "modulelist")).getOrThrow() }
        val catalogDef = async {
            runCatching { authedRequest(listOf("system", "module-catalog")).getOrNull() }.getOrNull()
        }
        val resp = listDef.await()
        check(resp.status in 200..299) { "加载系统模块失败（HTTP ${resp.status}）" }

        val catalogMap = mutableMapOf<String, Pair<String, String>>()
        val catBody = catalogDef.await()?.takeIf { it.status in 200..299 }?.body
        if (!catBody.isNullOrBlank()) {
            val catArr = (extractObject(catBody)?.get("modules") as? JsonArray) ?: extractArray(catBody)
            catArr.forEach { el ->
                val obj = el.asObj() ?: return@forEach
                val id = obj.str("id") ?: return@forEach
                val mType = obj.str("type") ?: obj.str("module_type").orEmpty()
                val subType = obj.str("subtype") ?: obj.str("module_subtype") ?: obj.str("sub_type").orEmpty()
                catalogMap[id] = mType to subType
            }
        }

        val moduleArr = (extractObject(resp.body)?.get("modules") as? JsonArray) ?: extractArray(resp.body)
        moduleArr.mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val id = obj.str("id") ?: return@mapNotNull null
            val (catType, catSub) = catalogMap[id] ?: ("" to "")
            SystemModuleStatusDto(
                id = id,
                name = obj.str("name_i18n")?.takeIf { it.isNotBlank() }
                    ?: obj.str("name")?.takeIf { it.isNotBlank() }
                    ?: id,
                moduleType = obj.str("type") ?: obj.str("module_type") ?: catType,
                subType = obj.str("subtype") ?: obj.str("module_subtype") ?: obj.str("sub_type") ?: catSub,
            )
        }.filter { resourceSearchEnabled.value || !isResourceHealthModule(it.id, it.moduleType) }
    }

    /** 对单个系统模块执行真实连通/健康自检（`GET /api/v1/system/moduletest/{id}`）。 */
    suspend fun testSystemModule(moduleId: String): Pair<Boolean, String> {
        val resp = authedRequest(listOf("system", "moduletest", moduleId)).getOrNull()
            ?: return false to "请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        val msg = obj?.str("message")?.takeIf { it.isNotBlank() }
            ?: if (ok) "模块运行正常" else "检测未通过（HTTP ${resp.status}）"
        return ok to msg
    }

    /** 调用服务端真实媒体名称识别接口（`GET /api/v1/media/recognize`），支持可选临时自定义识别词。 */
    suspend fun recognizeMediaTitle(
        title: String,
        subtitle: String = "",
        customWords: String = "",
    ): RecognizeResultDto? {
        val clean = title.trim()
        if (clean.isEmpty()) return null
        val q = buildList {
            add("title" to clean)
            if (subtitle.isNotBlank()) add("subtitle" to subtitle.trim())
            if (customWords.isNotBlank()) add("custom_words" to customWords.trim())
        }
        val resp = authedRequest(listOf("media", "recognize"), query = q).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val root = extractObject(resp.body) ?: return null
        val meta = root["meta_info"].asObj() ?: root
        val media = root["media_info"].asObj()
        val seasonEp = buildString {
            val s = meta.str("season_episode") ?: media?.str("season_episode").orEmpty()
            if (s.isNotBlank()) {
                append(s)
            } else {
                meta.int("begin_season")?.let { append("S%02d".format(it)) }
                meta.int("begin_episode")?.let { append("E%02d".format(it)) }
            }
        }
        return RecognizeResultDto(
            rawTitle = clean,
            cnName = meta.str("cn_name").orEmpty(),
            enName = meta.str("en_name").orEmpty(),
            recognizedTitle = media?.str("title") ?: meta.str("name") ?: meta.str("cn_name") ?: meta.str("en_name").orEmpty(),
            year = media?.str("year") ?: meta.str("year").orEmpty(),
            type = media?.str("type") ?: meta.str("type").orEmpty(),
            category = media?.str("category").orEmpty(),
            tmdbId = media?.int("tmdb_id") ?: media?.int("tmdbid"),
            seasonEpisode = seasonEp,
            resourcePix = meta.str("resource_pix").orEmpty(),
            resourceType = meta.str("resource_type").orEmpty(),
            videoEncode = meta.str("video_encode").orEmpty(),
            audioEncode = meta.str("audio_encode").orEmpty(),
            resourceTeam = meta.str("resource_team").orEmpty(),
            voteAverage = media?.dbl("vote_average") ?: 0.0,
            posterPath = resolveImageUrl(media?.str("poster_path") ?: media?.str("backdrop_path"), maxWidth = 400),
            overview = media?.str("overview").orEmpty(),
        )
    }

    /** 调用服务端过滤规则测试接口（`GET /api/v1/system/ruletest`）。 */
    suspend fun testFilterRule(
        title: String,
        ruleGroupName: String,
        subtitle: String = "",
    ): RuleTestResultDto? {
        val cleanTitle = title.trim()
        val cleanGroup = ruleGroupName.trim()
        if (cleanTitle.isEmpty() || cleanGroup.isEmpty()) return null
        val query = buildList {
            add("title" to cleanTitle)
            add("rulegroup_name" to cleanGroup)
            if (subtitle.isNotBlank()) add("subtitle" to subtitle.trim())
        }
        val resp = authedRequest(listOf("system", "ruletest"), query = query).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull() ?: return null
        val data = root["data"].asObj()
        val success = root.bool("success") == true
        val matched = success && (data?.bool("matched") == true)
        val meta = data?.get("meta_info").asObj()
        val media = data?.get("media_info").asObj()
        val ruleGroup = data?.get("rulegroup").asObj()
        val tags = buildList {
            data?.str("rulegroup_name")?.takeIf { it.isNotBlank() }?.let { add("规则组：$it") }
            meta?.str("type")?.takeIf { it.isNotBlank() }?.let { add(it) }
            meta?.str("season_episode")?.takeIf { it.isNotBlank() }?.let { add(it) }
            meta?.str("resource_pix")?.takeIf { it.isNotBlank() }?.let { add(it) }
            meta?.str("edition")?.takeIf { it.isNotBlank() }?.let { add(it) }
            meta?.str("resource_team")?.takeIf { it.isNotBlank() }?.let { add(it) }
        }
        val resolvedTitle = media?.str("title_year")?.takeIf { it.isNotBlank() }
            ?: media?.str("title")?.takeIf { it.isNotBlank() }
            ?: meta?.str("name")?.takeIf { it.isNotBlank() }
            ?: cleanTitle
        val fallbackMsg = if (matched) resolvedTitle else "当前标题未通过所选优先级规则组"
        return RuleTestResultDto(
            matched = matched,
            priority = data?.int("priority"),
            ruleGroupName = data?.str("rulegroup_name").orEmpty().ifBlank { cleanGroup },
            ruleString = ruleGroup?.str("rule_string").orEmpty(),
            mediaTitle = resolvedTitle,
            message = root.str("message")?.takeIf { it.isNotBlank() } ?: fallbackMsg,
            tags = tags,
        )
    }

    /** 拉取服务端预置网络测试目标清单（`GET /api/v1/system/nettest/targets`），对齐 Web/iOS。 */
    suspend fun fetchNetworkTestTargets(): List<NetTestTargetDto> {
        val resp = authedRequest(segments = listOf("system", "nettest", "targets")).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        return extractArray(resp.body).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val id = obj.str("id")?.trim().orEmpty()
            if (id.isEmpty()) return@mapNotNull null
            NetTestTargetDto(
                id = id,
                name = obj.str("name")?.trim().takeUnless { it.isNullOrEmpty() } ?: id,
                address = obj.str("address")?.trim().orEmpty(),
                icon = obj.str("icon")?.trim().orEmpty(),
            )
        }
    }

    /** 按 `target_id` 执行服务端网络连通测速（`GET /api/v1/system/nettest?target_id=...`），对齐 iOS `runNetTest`。 */
    suspend fun runNetworkTestTarget(target: NetTestTargetDto): NetTestResultDto {
        val startMs = System.currentTimeMillis()
        val resp = authedRequest(
            segments = listOf("system", "nettest"),
            query = listOf("target_id" to target.id),
        ).getOrNull()
        val elapsed = (System.currentTimeMillis() - startMs).coerceAtLeast(1L)
        if (resp == null || resp.status !in 200..299) {
            return NetTestResultDto(
                targetId = target.id,
                name = target.name,
                url = target.address,
                ok = false,
                latencyMs = null,
                message = "连接失败或超时",
            )
        }
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val dataObj = obj?.get("data").asObj() ?: obj
        val ok = obj?.bool("success") ?: true
        val ms = dataObj?.dbl("time")?.let { kotlin.math.round(it).toLong() }?.coerceAtLeast(0L)
            ?: dataObj?.lng("latency")?.coerceAtLeast(0L)
            ?: if (ok) elapsed else null
        val errMsg = obj?.str("message")?.trim().takeUnless { it.isNullOrEmpty() } ?: "连接失败或超时"
        return NetTestResultDto(
            targetId = target.id,
            name = target.name,
            url = target.address,
            ok = ok,
            latencyMs = ms,
            message = if (ok) "连通正常 · ${ms ?: elapsed} ms" else errMsg,
        )
    }

    /** 调用服务端真实网络连通性测试接口（`GET /api/v1/system/nettest`）。 */
    suspend fun runNetworkTest(url: String, proxy: Boolean = true, name: String = ""): NetTestResultDto {
        val targetUrl = url.trim()
        val startMs = System.currentTimeMillis()
        val resp = authedRequest(
            segments = listOf("system", "nettest"),
            query = listOf("url" to targetUrl, "proxy" to proxy.toString()),
        ).getOrNull()
        val elapsed = (System.currentTimeMillis() - startMs).coerceAtLeast(1L)
        if (resp == null) {
            return NetTestResultDto(
                name = name.ifBlank { targetUrl },
                url = targetUrl,
                proxy = proxy,
                ok = false,
                latencyMs = null,
                message = "请求超时或网络不可达",
            )
        }
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val dataObj = obj?.get("data").asObj()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        val serverTimeMs = dataObj?.dbl("time")?.let {
            if (it < 30.0) (it * 1000.0).toLong() else it.toLong()
        } ?: dataObj?.lng("latency") ?: if (ok) elapsed else null
        val msg = obj?.str("message") ?: if (ok) "连通正常" else "连接失败（HTTP ${resp.status}）"
        return NetTestResultDto(
            name = name.ifBlank { targetUrl },
            url = targetUrl,
            proxy = proxy,
            ok = ok,
            latencyMs = serverTimeMs,
            message = msg,
        )
    }

    /** 获取可供管理的定时服务；网络错误或非 2xx 返回空列表以兼容既有调用方。 */
    suspend fun fetchScheduledServices(
        expectedSession: SessionState.Authenticated? = null,
    ): List<ScheduledServiceDto> = fetchScheduledServicesOrNull(expectedSession).orEmpty()

    /** 获取可供管理的定时服务；兼容裸数组与 `{ success: true, data: [...] }` 包装，网络错误、非 2xx 或失败回执返回 `null`。 */
    suspend fun fetchScheduledServicesOrNull(
        expectedSession: SessionState.Authenticated? = null,
    ): List<ScheduledServiceDto>? {
        val resp = authedRequest(listOf("dashboard", "schedule"), expectedSession = expectedSession).getOrNull()
            ?: return null
        if (resp.status !in 200..299) return null
        val parsed = runCatching { json.parseToJsonElement(resp.body) }.getOrNull() ?: return null
        val rows = when (parsed) {
            is JsonArray -> parsed
            is JsonObject -> {
                if (parsed.bool("success") == false) return null
                parsed["data"] as? JsonArray ?: return null
            }
            else -> return null
        }
        return rows.mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val progress = obj["progress_detail"].asObj()
            val status = obj.str("status") ?: "等待"
            val statusI18n = obj.str("status_i18n").orEmpty()
            val progressError = progress?.str("error_i18n")?.trim()?.takeIf { it.isNotEmpty() }
                ?: progress?.str("error")?.trim().orEmpty()
            ScheduledServiceDto(
                id = obj.str("id") ?: return@mapNotNull null,
                name = obj.str("name_i18n")?.takeIf { it.isNotBlank() } ?: obj.str("name") ?: "",
                provider = obj.str("provider_i18n")?.takeIf { it.isNotBlank() } ?: obj.str("provider") ?: "",
                status = status,
                nextRun = obj.str("next_run_i18n")?.takeIf { it.isNotBlank() } ?: obj.str("next_run") ?: "",
                statusI18n = statusI18n,
                isRunning = status.contains("运行") || statusI18n.contains("运行") ||
                    status.lowercase().contains("running") || statusI18n.lowercase().contains("running") ||
                    obj.bool("progress_enable") == true || progress?.bool("enable") == true ||
                    progress?.str("status")?.equals("running", ignoreCase = true) == true,
                progressEnabled = obj.bool("progress_enable") == true || progress?.bool("enable") == true ||
                    progress?.str("status")?.equals("running", ignoreCase = true) == true,
                progressStatus = progress?.str("status").orEmpty(),
                progressStartedAt = progress?.str("started_at").orEmpty(),
                progressFinishedAt = progress?.str("finished_at").orEmpty(),
                progressSuccess = progress?.bool("success"),
                progressError = progressError,
            )
        }
    }

    /** 触发指定服务端调度任务，同时校验 HTTP 状态与响应体 `success` 字段。 */
    suspend fun triggerScheduler(
        jobId: String,
        expectedSession: SessionState.Authenticated? = null,
    ): Result<Unit> {
        val resp = authedRequest(
            segments = listOf("system", "runscheduler"),
            query = listOf("jobid" to jobId),
            expectedSession = expectedSession,
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException("无法启动上游插件仓库刷新（HTTP ${resp.status}）"))
        }
        val envelope = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        if (envelope?.bool("success") == false) {
            val message = envelope.str("message")?.trim()?.takeIf { it.isNotEmpty() }
                ?: "无法启动上游插件仓库刷新"
            return Result.failure(IllegalStateException(message))
        }
        return Result.success(Unit)
    }

    /** 读取插件仪表板组件的元数据。 */
    suspend fun fetchPluginDashboardMetas(): List<PluginDashboardMetaDto> {
        val resp = authedRequest(listOf("plugin", "dashboard", "meta")).getOrNull()
        return extractArray(resp?.body).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            PluginDashboardMetaDto(
                id = obj.str("id") ?: return@mapNotNull null,
                key = obj.str("key") ?: "",
                name = obj.str("name") ?: "",
            )
        }
    }

    /** 为指定插件组件读取仪表板展示数据。 */
    suspend fun fetchPluginDashboardWidgetJson(
        id: String,
        key: String,
        expectedResourceSession: DashboardResourceSessionSnapshot? = null,
    ): String? {
        val segs = if (key.isNotBlank()) listOf("plugin", "dashboard", id, key) else listOf("plugin", "dashboard", id)
        val resp = authedRequest(
            segs,
            expectedResourceSession = expectedResourceSession,
            readTimeoutSeconds = 15,
            callTimeoutSeconds = 15,
            cancellable = true,
        ).getOrNull() ?: return null
        return if (resp.status in 200..299) resp.body else null
    }

    /** 拉取后端已启用插件的桌面小组件目录（`GET /api/v1/plugin/widgets/meta`，旧版后端 404 时自动回退仪表盘元信息）。 */
    suspend fun fetchPluginWidgetMetas(): List<PluginWidgetMetaDto> {
        val resp = authedRequest(listOf("plugin", "widgets", "meta")).getOrNull()
        if (resp != null && resp.status in 200..299) {
            val parsed = extractArray(resp.body).mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val pid = obj.str("plugin_id") ?: obj.str("pluginId") ?: obj.str("id") ?: return@mapNotNull null
                val pname = obj.str("plugin_name") ?: obj.str("pluginName") ?: pid
                val wkey = obj.str("key") ?: obj.str("widgetKey") ?: ""
                val wname = obj.str("name") ?: pname
                PluginWidgetMetaDto(
                    pluginId = pid,
                    pluginName = pname,
                    widgetKey = wkey,
                    name = wname,
                    description = obj.str("description") ?: "",
                    kind = obj.str("kind") ?: "metrics",
                    source = obj.str("source") ?: "widget",
                    hasPage = obj.bool("has_page") ?: obj.bool("hasPage") ?: false,
                )
            }
            if (parsed.isNotEmpty()) return parsed
        }
        return fetchPluginDashboardMetas().map { dash ->
            PluginWidgetMetaDto(
                pluginId = dash.id,
                pluginName = dash.id,
                widgetKey = dash.key,
                name = dash.name.ifBlank { dash.id },
                kind = "metrics",
                source = "dashboard",
                hasPage = true,
            )
        }
    }

    /** 拉取单个插件的专属桌面小组件快照 JSON（`GET /api/v1/plugin/widgets/{pluginId}?key=...`；不支持或为空时返回 `null` 供上层回退）。 */
    suspend fun fetchPluginWidgetSnapshotJson(pluginId: String, widgetKey: String = ""): String? {
        if (pluginId.isBlank()) return null
        val q = if (widgetKey.isNotBlank()) listOf("key" to widgetKey) else emptyList()
        val resp = authedRequest(listOf("plugin", "widgets", pluginId), query = q).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val trimmed = resp.body.trim()
        if (trimmed.isEmpty() || trimmed == "null" || trimmed == "{}") return null
        val obj = extractObject(trimmed)
        if (obj != null && obj.isEmpty()) return null
        return trimmed
    }

    /** 读取有限系统日志快照；后端 `length=-1` 按新到旧返回，正数会开启持续 SSE。 */
    suspend fun fetchSystemLogs(length: Int = 80): List<String> {
        val resp = authedRequest(listOf("system", "logging"), query = listOf("length" to "-1")).getOrNull()
            ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        return resp.body.lineSequence().filter { it.isNotBlank() }.take(length.coerceAtLeast(0)).toList()
    }

    // ==================== 站点管理 + 实时流量聚合 + 单站历史趋势 + 图标 ====================

    /** 音乐订阅编辑使用服务端过滤的启用站点，保留站点管理页的完整目录；按需关闭 `includeUserData` 避免阻塞搜索。 */
    suspend fun fetchSites(
        musicSubscription: Boolean = false,
        includeUserData: Boolean = true,
    ): List<SiteItemDto> =
        loadSiteDirectory(musicSubscription, captureGlobalSearchSession(), managing = false, includeUserData = includeUserData)
            .getOrDefault(emptyList())

    /** 管理页面区分真实空目录、权限撤销和读取失败，拒绝无法安全定位的卡片。 */
    suspend fun fetchManagedSites(owner: Any): Result<List<SiteItemDto>> =
        loadSiteDirectory(musicSubscription = false, owner = owner, managing = true, includeUserData = true)

    /** 并发拉取站点摘要与最新流量并绑定同一登录实例，流量请求单独失败不阻断管理。 */
    private suspend fun loadSiteDirectory(
        musicSubscription: Boolean,
        owner: Any,
        managing: Boolean,
        includeUserData: Boolean = true,
    ): Result<List<SiteItemDto>> = runCatching {
        require(!managing || canManageSites(owner))
        val (siteResp, udResp) = coroutineScope {
            val siteDef = async {
                if (musicSubscription) {
                    authedRequest(
                        listOf("site", "rss"),
                        query = listOf("media_type" to "music"),
                        expectedSettingsOwner = owner,
                        cancellable = true,
                    ).getOrThrow()
                } else {
                    authedRequest(
                        listOf("site"),
                        trailingSlash = true,
                        expectedSettingsOwner = owner,
                        cancellable = true,
                    ).getOrThrow()
                }
            }
            val udDef = if (includeUserData) {
                async {
                    authedRequest(
                        listOf("site", "userdata", "latest"),
                        expectedSettingsOwner = owner,
                        cancellable = true,
                    ).getOrNull()
                }
            } else null
            siteDef.await() to udDef?.await()
        }
        require(siteResp.status in 200..299 && owner === captureGlobalSearchSession() && (!managing || canManageSites(owner)))
        parseOnDefault {
            val source = json.parseToJsonElement(siteResp.body)
            val envelope = source.asObj()
            require(envelope == null || "success" !in envelope || envelope.strictBoolean("success") == true)
            val rows = if (managing) {
                require(canManageSites(owner))
                val data = requireNotNull((envelope?.get("data") ?: source).asArr())
                val ids = mutableSetOf<Int>()
                for (row in data) {
                    val item = requireNotNull(row.asObj())
                    val id = requireNotNull(item["id"].asPrim()?.takeUnless { it.isString }?.intOrNull)
                    require(id > 0 && ids.add(id) && item["name"].asPrim()?.isString == true)
                }
                data
            } else extractArray(siteResp.body)
            val udMap = mutableMapOf<String, SiteUserDataPointDto>()
            if (includeUserData) {
                extractArray(udResp?.body).forEach { el ->
                    val obj = el.asObj() ?: return@forEach
                    val domain = obj.str("domain") ?: return@forEach
                    udMap[domain.lowercase()] = parseSiteUserDataPoint(obj)
                }
            }
            rows.mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val id = obj.int("id") ?: 0
                val domain = obj.str("domain") ?: ""
                val ud = udMap[domain.lowercase()]
                SiteItemDto(
                    id = id,
                    name = obj.str("name") ?: return@mapNotNull null,
                    domain = domain,
                    url = obj.str("url") ?: "",
                    pri = obj.int("pri") ?: 0,
                    isActive = obj.bool("is_active") ?: true,
                    uploadBytes = ud?.uploadBytes ?: obj.dbl("upload") ?: 0.0,
                    downloadBytes = ud?.downloadBytes ?: obj.dbl("download") ?: 0.0,
                    ratio = ud?.ratio ?: obj.dbl("ratio") ?: 0.0,
                    seedingCount = ud?.seedingCount ?: obj.int("seeding") ?: 0,
                    seedingSizeBytes = ud?.seedingSizeBytes ?: 0.0,
                    bonus = ud?.bonus ?: 0.0,
                    userLevel = ud?.userLevel ?: "",
                    username = ud?.username ?: "",
                    joinAt = ud?.joinAt ?: "",
                    updatedDay = ud?.updatedDay ?: "",
                    iconUrl = siteIconCache[id],
                )
            }.sortedBy { it.pri }
        }
    }

    /** 站点管理页同时遵守资源搜索策略、当前登录代次及站点细分权限。 */
    fun canManageSites(owner: Any): Boolean = synchronized(sessionLock) {
        val auth = _session.value as? SessionState.Authenticated ?: return@synchronized false
        if (owner !== _globalSearchSession.value || !_resourceSearchEnabled.value) return@synchronized false
        if (auth.identity.isSuperuser) return@synchronized true
        if (!auth.permissions.manage) return@synchronized false
        val features = auth.identity.permissions["features"] ?: return@synchronized true
        val flags = features.asObj() ?: return@synchronized false
        "manage.site" !in flags || flags.strictBoolean("manage.site") == true
    }

    /** 高级设置独立于资源搜索开关，要求当前实例的超级管理员身份。 */
    fun canConfigureSystem(owner: Any): Boolean = synchronized(sessionLock) {
        owner === _globalSearchSession.value && (_session.value as? SessionState.Authenticated)?.identity?.isSuperuser == true
    }

    /** 重新读取当前超级管理员实例的脱敏 GitHub 授权。 */
    suspend fun gitHubTokenStatus(owner: Any): GitHubTokenStatus =
        json.decodeFromJsonElement(gitHubAuthorizationRequest(owner, "status").getValue("data"))

    /** 开始设备授权，核验回执包含官方验证地址及有效的轮询时限。 */
    suspend fun startGitHubDeviceAuthorization(owner: Any): GitHubDeviceCode {
        val code = json.decodeFromJsonElement<GitHubDeviceCode>(
            gitHubAuthorizationRequest(owner, "start", "POST").getValue("data"),
        )
        require(code.verificationUri == GitHubDeviceCode.VERIFICATION_PAGE &&
            code.sessionId.isNotBlank() && code.sessionId.length <= 128 && code.userCode.isNotBlank() &&
            code.expiresIn > 0 && code.intervalSeconds > 0)
        return code
    }

    /** 使用当前设备授权会话编号换取一次后端轮询结果。 */
    suspend fun pollGitHubDeviceAuthorization(owner: Any, sessionId: String): GitHubDevicePoll {
        require(sessionId.isNotBlank() && sessionId.length <= 128)
        val body = buildJsonObject { put("session_id", sessionId) }.toString()
        return json.decodeFromJsonElement(gitHubAuthorizationRequest(owner, "poll", "POST", body).getValue("data"))
    }

    /** 通过当前实例的专用接口保存手动令牌，只交付脱敏回执。 */
    suspend fun saveGitHubToken(owner: Any, token: String): GitHubTokenStatus {
        val value = token.trim()
        require(value.isNotEmpty() && value.length <= 512)
        val body = buildJsonObject { put("token", value) }.toString()
        return json.decodeFromJsonElement(gitHubAuthorizationRequest(owner, "manual", "POST", body).getValue("data"))
    }

    /** 撤销当前实例的授权并验证服务端业务回执。 */
    suspend fun disconnectGitHubAuthorization(owner: Any) {
        gitHubAuthorizationRequest(owner, "token", "DELETE")
    }

    /** 网络请求始终固定发起时的设置认证代次，失败信息不包含凭据。 */
    private suspend fun gitHubAuthorizationRequest(
        owner: Any,
        endpoint: String,
        method: String = "GET",
        body: String? = null,
    ): JsonObject {
        require(canConfigureSystem(owner))
        val reply = authedRequest(
            listOf("github", "auth", endpoint),
            method = method,
            body = body,
            cancellable = true,
            expectedSettingsOwner = owner,
        ).getOrThrow()
        require(canConfigureSystem(owner) && reply.status in 200..299)
        val envelope = json.parseToJsonElement(reply.body) as JsonObject
        require(envelope.strictBoolean("success") == true)
        return envelope
    }

    /** 严格解包管理员配置，防止串用旧会话与失败信封。 */
    private suspend fun systemObject(owner: Any, vararg path: String): JsonObject {
        require(canConfigureSystem(owner))
        val reply = authedRequest(listOf("system", *path), expectedSettingsOwner = owner).getOrThrow()
        require(canConfigureSystem(owner) && reply.status in 200..299)
        val root = json.parseToJsonElement(reply.body) as JsonObject
        require(root.strictBoolean("success") == true)
        return root.getValue("data") as JsonObject
    }

    /** 两个接口共享严格的业务回执判断，任何一次失败都保留原草稿。 */
    private suspend fun writeSystemValue(owner: Any, path: List<String>, value: JsonElement) {
        require(canConfigureSystem(owner))
        val reply = authedRequest(listOf("system") + path, method = "POST", body = value.toString(),
            expectedSettingsOwner = owner).getOrThrow()
        require(canConfigureSystem(owner) && reply.status in 200..299)
        require(json.parseToJsonElement(reply.body).asObj()?.strictBoolean("success") == true)
    }

    /** 站点系统配置仅供当前实例的超级管理员使用。 */
    fun canConfigureSites(owner: Any): Boolean = synchronized(sessionLock) {
        canManageSites(owner) && (_session.value as? SessionState.Authenticated)?.identity?.isSuperuser == true
    }

    /** 严格解包并仅保存表单所需的十四项设置。 */
    suspend fun readSitePolicy(owner: Any): Result<SitePolicy> = runCatching {
        require(canConfigureSites(owner))
        val reply = authedRequest(listOf("system", "env"), expectedSettingsOwner = owner).getOrThrow()
        require(canConfigureSites(owner) && reply.status in 200..299)
        val root = json.parseToJsonElement(reply.body) as JsonObject
        require(root.strictBoolean("success") == true)
        SitePolicy(owner, root.getValue("data") as JsonObject)
    }

    /** 仅提交有变化的字段，部分成功时允许用原草稿重试。 */
    suspend fun saveSitePolicy(policy: SitePolicy, draft: Map<String, String>): Pair<Boolean, String> {
        val latest = readSitePolicy(policy.owner).getOrNull() ?: return false to "无法核对当前站点设置"
        val patch = try { policy.patch(draft, latest) } catch (_: IllegalStateException) {
            return false to "站点设置已变化，请重新打开"
        } catch (_: IllegalArgumentException) { return false to "请检查站点设置" }
        if (!canConfigureSites(policy.owner)) return false to "当前会话不可配置站点"
        if (patch.isNotEmpty()) {
            val reply = authedRequest(listOf("system", "env"), method = "POST", body = patch.toString(),
                expectedSettingsOwner = policy.owner).getOrNull()
            if (!canConfigureSites(policy.owner) || !siteOperationSucceeded(reply)) return false to "未能保存全部设置，请重试"
        }
        return true to "站点设置已保存"
    }

    /** 显式执行已保存配置的同步或经用户确认的重置，禁止失败后自动重发。 */
    suspend fun runSiteMaintenance(owner: Any, reset: Boolean): Boolean {
        if (!canConfigureSites(owner)) return false
        val reply = authedRequest(listOf("site", if (reset) "reset" else "cookiecloud"), method = "POST",
            body = "{}", expectedSettingsOwner = owner).getOrNull()
        if (!canConfigureSites(owner) || !siteOperationSucceeded(reply)) return false
        if (reset) siteIconCache.clear()
        return true
    }

    /** 详情读取失败或身份不一致时禁止编辑，新增站点由后端按地址识别名称。 */
    suspend fun openSiteEditor(owner: Any, id: Int): Result<SiteEditor> = runCatching {
        require(canManageSites(owner) && id >= 0)
        if (id == 0) return@runCatching SiteEditor(owner, 0, null, SiteDraft())
        val response = authedRequest(listOf("site", id.toString()), expectedSettingsOwner = owner).getOrThrow()
        require(response.status in 200..299 && canManageSites(owner))
        val root = requireNotNull(json.parseToJsonElement(response.body).asObj())
        val row = if ("success" in root) {
            require(root.strictBoolean("success") == true)
            requireNotNull(root["data"].asObj())
        } else root
        SiteEditor.read(owner, id, row)
    }

    /** 下载器只读公开名称和类型，列表离线时保留草稿原本的引用。 */
    suspend fun siteDownloaderOptions(owner: Any): Result<Map<String, String>> = runCatching {
        require(canManageSites(owner))
        val response = authedRequest(listOf("download", "clients"), expectedSettingsOwner = owner).getOrThrow()
        require(response.status in 200..299 && canManageSites(owner))
        val root = json.parseToJsonElement(response.body)
        val rows = root.asArr() ?: root.asObj()?.takeIf { it.strictBoolean("success") == true }?.get("data").asArr()
            ?: error("下载器列表格式错误")
        rows.associate { row ->
            val obj = requireNotNull(row.asObj())
            requireNotNull(obj.str("name")?.takeIf { it.isNotBlank() }) to obj.str("type").orEmpty()
        }.also { require(it.size == rows.size) }
    }

    /** 详情在编辑期间变化时停止写入，避免整行更新覆盖其它客户端的修改。 */
    suspend fun saveSite(editor: SiteEditor, draft: SiteDraft): Pair<Boolean, String> {
        val owner = editor.owner
        if (!canManageSites(owner)) return false to "当前会话不可编辑站点"
        val create = editor.source == null
        draft.validationError(create)?.let { return false to it }
        if (!create) {
            val latest = openSiteEditor(owner, editor.id).getOrNull() ?: return false to "无法核对站点详情，请重试"
            if (latest.source != editor.source) return false to "站点配置已变化，请重新打开"
        }
        if (!canManageSites(owner)) return false to "当前会话不可编辑站点"
        val response = authedRequest(listOf("site"), method = if (create) "POST" else "PUT",
            body = editor.payload(draft, liteEdition.value).toString(), trailingSlash = true, expectedSettingsOwner = owner).getOrNull()
        if (!canManageSites(owner) || !siteOperationSucceeded(response)) return false to "站点保存失败，请检查配置后重试"
        return true to if (create) "已新增站点" else "已保存站点配置"
    }

    /** 站点的写操作与连接检查必须同时满足 HTTP 和业务成功。 */
    private fun siteOperationSucceeded(response: NativeHttpResponse?): Boolean = response != null &&
        response.status in 200..299 && runCatching { json.parseToJsonElement(response.body).asObj()?.strictBoolean("success") }.getOrNull() == true

    /** 仅删除确认时所属实例内的指定站点。 */
    suspend fun deleteSite(siteId: Int, owner: Any): Boolean {
        if (!canManageSites(owner) || siteId <= 0) return false
        val response = authedRequest(listOf("site", siteId.toString()), method = "DELETE", expectedSettingsOwner = owner).getOrNull()
        return canManageSites(owner) && siteOperationSucceeded(response)
    }

    /** 读取站点图标，对缺失图标的结果执行会话级负缓存，避免反复发起无效请求。 */
    suspend fun fetchSiteIcon(siteId: Int, owner: Any = captureGlobalSearchSession()): String? {
        if (owner !== captureGlobalSearchSession()) return null
        siteIconCache[siteId]?.let { return it }
        if (siteId in siteIconNegativeCache) return null
        val resp = authedRequest(
            listOf("site", "icon", siteId.toString()),
            expectedSettingsOwner = owner,
            cancellable = true,
        ).getOrNull() ?: return null
        val icon = extractObject(resp.body)?.str("icon")?.takeIf { it.isNotBlank() }
        synchronized(sessionLock) {
            if (owner !== _globalSearchSession.value) return null
            if (icon != null) {
                siteIconNegativeCache.remove(siteId)
                siteIconCache[siteId] = icon
            } else if (resp.status in 200..299 || resp.status == 404) {
                siteIconNegativeCache.add(siteId)
            }
        }
        return icon
    }

    /** 仅显式刷新才触发后台更新，历史读取失败保留旧记录。 */
    suspend fun fetchSiteUserDataHistory(siteId: Int, owner: Any, refresh: Boolean): Result<List<SiteUserDataPointDto>> = runCatching {
        require(canManageSites(owner) && siteId > 0)
        val path = listOf("site", "userdata", siteId.toString())
        if (refresh) {
            val receipt = authedRequest(path, method = "POST", body = "{}", expectedSettingsOwner = owner).getOrThrow()
            require(canManageSites(owner) && siteOperationSucceeded(receipt))
        }
        val response = authedRequest(path, query = listOf("page" to "1", "count" to "90", "latest_seeding_only" to "true"),
            expectedSettingsOwner = owner).getOrThrow()
        require(canManageSites(owner) && response.status in 200..299)
        val root = requireNotNull(json.parseToJsonElement(response.body).asObj())
        val rows = requireNotNull(root["data"].asArr())
        require(root.strictBoolean("success") == true || (rows.isEmpty() && !refresh && root.strictBoolean("success") == false))
        rows.map { parseSiteUserDataPoint(requireNotNull(it.asObj())) }
            .sortedWith(compareBy({ it.updatedDay }, { it.updatedTime }))
    }

    /** 检查站点连接并返回测试结果。 */
    suspend fun testSiteConnection(siteId: Int, owner: Any = captureGlobalSearchSession()): Pair<Boolean, String> {
        if (!canManageSites(owner) || siteId <= 0) return false to "当前会话不可操作站点"
        val response = authedRequest(listOf("site", "test", siteId.toString()), expectedSettingsOwner = owner).getOrNull()
        val ok = canManageSites(owner) && siteOperationSucceeded(response)
        return ok to if (ok) "连通正常" else "连接失败"
    }

    /** 解析站点用户数据的单个采样点。 */
    private fun parseSiteUserDataPoint(obj: JsonObject) = SiteUserDataPointDto(
        domain = obj.str("domain") ?: "",
        name = obj.str("name") ?: "",
        username = obj.str("username") ?: "",
        userLevel = obj.str("user_level") ?: "",
        joinAt = obj.str("join_at") ?: "",
        uploadBytes = obj.dbl("upload") ?: 0.0,
        downloadBytes = obj.dbl("download") ?: 0.0,
        ratio = obj.dbl("ratio") ?: 0.0,
        seedingCount = obj.int("seeding") ?: 0,
        seedingSizeBytes = obj.dbl("seeding_size") ?: 0.0,
        bonus = obj.dbl("bonus") ?: 0.0,
        updatedDay = obj.str("updated_day") ?: "",
        updatedTime = obj.str("updated_time") ?: "",
    )

    // ==================== 用户管理 ====================

    /** 读取实例用户列表。 */
    suspend fun fetchUsers(): List<UserIdentity> {
        val resp = authedRequest(listOf("user"), trailingSlash = true).getOrNull()
        return extractArray(resp?.body).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            UserIdentity(
                id = obj.int("id") ?: 0,
                name = obj.str("name") ?: return@mapNotNull null,
                email = obj.str("email") ?: "",
                isSuperuser = obj.bool("is_superuser") ?: false,
                isActive = obj.bool("is_active") ?: true,
                isOtp = obj.bool("is_otp") ?: false,
                avatar = resolveImageUrl(obj.str("avatar")),
            )
        }
    }

    /** 管理页只接受同一次登录的完整可编辑列表，拒绝将错误页或重复身份作为可写草稿。 */
    suspend fun fetchManagedUsers(owner: Any): Result<List<ManagedUser>> = runCatching {
        val response = authedRequest(listOf("user"), trailingSlash = true, expectedSettingsOwner = owner).getOrThrow()
        require(response.status in 200..299 && isGlobalSearchSessionCurrent(owner))
        val root = json.parseToJsonElement(response.body)
        val rows = root.asArr() ?: root.asObj()?.takeIf { it.strictBoolean("success") == true }?.get("data").asArr()
            ?: error("用户列表格式错误")
        val ids = mutableSetOf<Int>()
        rows.map { row ->
            val obj = requireNotNull(row.asObj())
            val id = requireNotNull(obj["id"].asPrim()?.takeUnless { it.isString }?.intOrNull)
            require(id > 0 && ids.add(id))
            val name = requireNotNull(obj["name"].asPrim()?.takeIf { it.isString && it.content.isNotBlank() }?.content)
            for (key in listOf("settings", "permissions")) require(obj[key] == JsonNull || obj[key] is JsonObject)
            for (key in listOf("avatar", "email")) require(obj[key] == JsonNull || obj[key].asPrim()?.isString == true)
            val permissions = obj["permissions"].asObj()
            val features = permissions?.get("features")
            require(features == null || features is JsonObject && features.keys.all { features.strictBoolean(it) != null })
            require(UserFormOptions.categories.keys.all { permissions?.get(it) == null || permissions.strictBoolean(it) != null })
            val identity = UserIdentity(
                id = id, name = name, email = obj.str("email").orEmpty(),
                isSuperuser = requireNotNull(obj.strictBoolean("is_superuser")),
                isActive = requireNotNull(obj.strictBoolean("is_active")), isOtp = requireNotNull(obj.strictBoolean("is_otp")),
                avatar = resolveImageUrl(obj.str("avatar")),
            )
            ManagedUser(identity, owner, JsonObject(obj.filterKeys { it in setOf("id", "avatar", "is_otp", "settings", "permissions") }))
        }
    }

    /** 用户变更必须收到明确业务成功回执，过期结果不刷新当前实例。 */
    private suspend fun writeManagedUser(owner: Any, path: List<String>, method: String, body: String?, message: String): Pair<Boolean, String> {
        val response = authedRequest(path, method = method, body = body, trailingSlash = path.size == 1,
            expectedSettingsOwner = owner).getOrNull() ?: return false to "用户操作失败，请重试"
        if (!isGlobalSearchSessionCurrent(owner)) return false to "登录已切换"
        val result = runCatching { json.parseToJsonElement(response.body).asObj() }.getOrNull()
        if (response.status in 200..299 && result?.strictBoolean("success") == true) return true to message
        return false to (result?.str("message")?.takeIf { it.isNotBlank() } ?: "用户操作失败，请检查后重试")
    }

    /** 新增和编辑按原始快照区分，即使用户名变化也只更新原编号。 */
    suspend fun saveManagedUser(owner: Any, form: UserForm, password: String): Pair<Boolean, String> {
        val creating = form.original == null
        if (form.name.isBlank() || creating && password.isBlank()) return false to "请填写用户名和初始密码"
        if (!creating && form.original?.owner !== owner) return false to "请重新读取用户资料"
        val current = (_session.value as? SessionState.Authenticated)?.identity ?: return false to "未登录"
        val target = form.original
        if (target != null && target.isCurrent(current.id, current.name) &&
            (form.active != target.identity.isActive || form.superuser != target.identity.isSuperuser || form.permissions.isNotEmpty())) {
            return false to "不能修改当前账号的状态或权限"
        }
        val payload = form.payload(password, musicEnabled.value, resourceSearchEnabled.value)
        return writeManagedUser(owner, listOf("user"), if (creating) "POST" else "PUT", payload.toString(),
            if (creating) "已新增用户" else "已更新用户")
    }

    /** 仅允许删除本次登录读取的其他普通成员。 */
    suspend fun deleteManagedUser(target: ManagedUser): Pair<Boolean, String> {
        val current = (_session.value as? SessionState.Authenticated)?.identity ?: return false to "未登录"
        if (target.identity.isSuperuser || target.isCurrent(current.id, current.name)) return false to "不能删除此用户"
        return writeManagedUser(target.owner, listOf("user", "id", target.identity.id.toString()), "DELETE", null, "已删除该用户")
    }

    // ==================== 服务器更新 ====================

    /** 读取服务端后台更新状态；状态由服务端自动检查维护，客户端只做展示。 */
    suspend fun fetchSystemUpdateStatus(): Result<SystemUpdateStatusDto> = runCatching {
        val resp = authedRequest(listOf("system", "update", "status")).getOrThrow()
        if (resp.status !in 200..299) error("读取更新状态失败（HTTP ${resp.status}）")
        parseSystemUpdateStatus(extractObject(resp.body) ?: error("更新状态为空"))
    }

    /** 请求服务端立即检查更新，客户端不直接访问 GitHub。 */
    suspend fun checkSystemUpdate(): Result<SystemUpdateStatusDto> = runCatching {
        val resp = authedRequest(
            segments = listOf("system", "update", "check"),
            method = "POST",
            body = "{}",
        ).getOrThrow()
        if (resp.status !in 200..299) error("检查更新失败（HTTP ${resp.status}）")
        parseSystemUpdateStatus(extractObject(resp.body) ?: error("更新状态为空"))
    }

    /** 请求服务端后台下载指定类型更新，返回最新状态快照。 */
    suspend fun downloadSystemUpdate(target: String = "application"): Result<SystemUpdateStatusDto> = runCatching {
        val body = buildJsonObject { put("target", target) }.toString()
        val resp = authedRequest(
            segments = listOf("system", "update", "download"),
            method = "POST",
            body = body,
        ).getOrThrow()
        val obj = extractObject(resp.body)
        if (resp.status !in 200..299) {
            error(obj?.str("message")?.takeIf { it.isNotBlank() } ?: "启动下载失败（HTTP ${resp.status}）")
        }
        parseSystemUpdateStatus(obj ?: error("更新状态为空"))
    }

    /** 确认安装并触发服务端重启；返回服务端提示文案。 */
    suspend fun installSystemUpdate(target: String = "application"): Result<String> = runCatching {
        val body = buildJsonObject { put("target", target) }.toString()
        val resp = authedRequest(
            segments = listOf("system", "update", "install"),
            method = "POST",
            body = body,
        ).getOrThrow()
        val obj = extractObject(resp.body)
        val ok = resp.status in 200..299 && obj?.bool("success") != false
        val message = obj?.str("message")?.takeIf { it.isNotBlank() }
        if (!ok) error(message ?: "安装失败（HTTP ${resp.status}）")
        message ?: "已触发重启安装"
    }

    /** 宽松解析服务端更新聚合状态，字段缺失时保留安全默认值。 */
    private fun parseSystemUpdateStatus(obj: JsonObject): SystemUpdateStatusDto {
        val updates = obj["updates"].asArr()?.mapNotNull { el -> el.asObj()?.let(::parseSystemUpdateItem) }.orEmpty()
        return SystemUpdateStatusDto(
            supportsBatchUpdate = obj.bool("supports_batch_update") ?: false,
            autoUpdate = obj.bool("auto_update") ?: false,
            autoUpdateResource = obj.bool("auto_update_resource") ?: true,
            state = obj.str("state") ?: "idle",
            currentVersion = obj.str("current_version").orEmpty(),
            version = obj.str("version"),
            frontendVersion = obj.str("frontend_version"),
            releaseName = obj.str("release_name"),
            releaseNotes = obj.str("release_notes"),
            publishedAt = obj.str("published_at"),
            checkedAt = obj.str("checked_at"),
            downloadedBytes = obj.lng("downloaded_bytes") ?: 0L,
            totalBytes = obj.lng("total_bytes") ?: 0L,
            progress = obj.int("progress") ?: 0,
            error = obj.str("error"),
            canUpdate = obj.bool("can_update") ?: false,
            canInstall = obj.bool("can_install") ?: false,
            updates = updates,
        )
    }

    /** 解析单类更新项，保留服务端版本与进度。 */
    private fun parseSystemUpdateItem(obj: JsonObject): SystemUpdateItemDto = SystemUpdateItemDto(
        type = obj.str("type") ?: "",
        state = obj.str("state") ?: "idle",
        currentVersion = obj.str("current_version"),
        version = obj.str("version"),
        frontendVersion = obj.str("frontend_version"),
        currentAuthVersion = obj.str("current_auth_version"),
        authVersion = obj.str("auth_version"),
        currentIndexerVersion = obj.str("current_indexer_version"),
        indexerVersion = obj.str("indexer_version"),
        releaseName = obj.str("release_name"),
        releaseNotes = obj.str("release_notes"),
        publishedAt = obj.str("published_at"),
        checkedAt = obj.str("checked_at"),
        downloadedBytes = obj.lng("downloaded_bytes") ?: 0L,
        totalBytes = obj.lng("total_bytes") ?: 0L,
        progress = obj.int("progress") ?: 0,
        error = obj.str("error"),
        canUpdate = obj.bool("can_update") ?: false,
        canInstall = obj.bool("can_install") ?: false,
    )

    // ==================== 全量系统设置模块 ====================

    /** 读取后端系统设置的 value，保留对象类型配置的兼容响应。 */
    private suspend fun fetchSettingValue(key: String, auth: SessionState.Authenticated? = null): JsonElement? {
        val resp = authedRequest(listOf("system", "setting", key), expectedSession = auth,
            cancellable = auth != null).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val obj = extractObject(resp.body) ?: return null
        return obj["value"] ?: obj
    }

    /** 严格读取编辑资源，区分合法空值、失败回执和响应格式错误。 */
    private suspend fun readEditableResource(
        segments: List<String>,
        trailingSlash: Boolean = false,
        query: List<Pair<String, String>> = emptyList(),
        expectedSession: SessionState.Authenticated? = null,
    ): Result<JsonElement> {
        val response = authedRequest(
            segments, trailingSlash = trailingSlash, query = query, expectedSession = expectedSession,
            cancellable = expectedSession != null,
        ).getOrElse { return Result.failure(it) }
        if (response.status !in 200..299) return Result.failure(IllegalStateException("读取失败（HTTP ${response.status}），请重试"))
        val root = runCatching { json.parseToJsonElement(response.body) }.getOrNull()
            ?: return Result.failure(IllegalStateException("响应格式错误，请重试"))
        val receipt = root.asObj()?.get("success")
        if (receipt != null && receipt != JsonPrimitive(true)) return Result.failure(IllegalStateException("读取失败，请重试"))
        return Result.success(root.asObj()?.get("data") ?: root)
    }

    /** 编辑系统设置必须取得明确的 value 字段，不能将错误对象当作设置值。 */
    private suspend fun fetchEditableSettingValue(key: String, public: Boolean = false): Result<JsonElement> {
        val path = if (public) listOf("system", "setting", "public", key) else listOf("system", "setting", key)
        val obj = readEditableResource(path).getOrElse { return Result.failure(it) }.asObj()
            ?: return Result.failure(IllegalStateException("设置格式错误，请重试"))
        return obj["value"]?.let { Result.success(it) }
            ?: Result.failure(IllegalStateException("设置缺少 value，请重试"))
    }

    /** 按系统设置原始 JSON 合同写入，并刷新受影响的图片配置。 */
    suspend fun saveSettingValue(key: String, rawValueJson: String): Boolean {
        val resp = authedRequest(
            segments = listOf("system", "setting", key),
            method = "POST",
            body = rawValueJson,
        ).getOrNull()
        val ok = resp != null && resp.status in 200..299 &&
            runCatching { json.parseToJsonElement(resp.body).asObj()?.get("success") }.getOrNull() == JsonPrimitive(true)
        if (ok && key in setOf("GLOBAL_IMAGE_CACHE", "TMDB_IMAGE_DOMAIN", "BANGUMI_PROXY_ENABLE", "BANGUMI_IMAGE_DOMAIN")) {
            refreshGlobalImageSettings()
        }
        return ok
    }

    /** 下载与订阅页仅消费可选项，管理页单独区分空列表和读取失败。 */
    suspend fun fetchDownloaders(): List<ServiceConfigDto> = fetchDownloaderSettings(captureGlobalSearchSession())
        .getOrNull().orEmpty().map { it.service }

    /** 加载完整快照，只有明确的空值可以表示未配置。 */
    suspend fun fetchDownloaderSettings(owner: Any): Result<List<DownloaderSettings>> = runCatching {
        val response = authedRequest(listOf("system", "setting", "Downloaders"), expectedSettingsOwner = owner).getOrThrow()
        require(response.status in 200..299 && isGlobalSearchSessionCurrent(owner))
        val root = requireNotNull(json.parseToJsonElement(response.body).asObj())
        require(root.strictBoolean("success") == true)
        DownloaderSettings.parse(requireNotNull(root["data"].asObj()?.get("value")))
    }

    /** 写入前重读当前登录的配置并比对原行，空草稿表示删除。 */
    suspend fun updateDownloader(owner: Any, original: DownloaderSettings, draft: ServiceConfigDto?,
        switches: Map<String, Boolean> = original.switches, mappings: List<DownloaderMapping> = original.mappings): Boolean {
        val rows = fetchDownloaderSettings(owner).getOrNull() ?: return false
        val next = runCatching { DownloaderSettings.replace(rows, original, draft, switches, mappings) }.getOrNull() ?: return false
        if (!resourceSearchEnabled.value) return false
        val response = authedRequest(listOf("system", "setting", "Downloaders"), method = "POST", body = next.toString(),
            expectedSettingsOwner = owner).getOrNull() ?: return false
        return response.status in 200..299 && isGlobalSearchSessionCurrent(owner) &&
            runCatching { json.parseToJsonElement(response.body).asObj()?.strictBoolean("success") }.getOrNull() == true
    }

    /** 获取媒体服务器配置列表（带 30 秒会话级 TTL 缓存与并发去重，在写操作/切服/登出后自动失效）。 */
    suspend fun fetchMediaServers(): List<ServiceConfigDto> = fetchMediaServers(auth = null)

    /** 读取指定会话或当前会话的媒体服务器配置，供旧版详情补齐服务器类型并复用会话级缓存。 */
    private suspend fun fetchMediaServers(auth: SessionState.Authenticated?): List<ServiceConfigDto> {
        val useCurrentCache = auth == null || synchronized(sessionLock) { _session.value === auth }
        if (!useCurrentCache) {
            val arr = fetchSettingValue("MediaServers", auth).asArr() ?: return emptyList()
            return parseOnDefault {
                arr.mapNotNull { el ->
                    val obj = el.asObj() ?: return@mapNotNull null
                    val cfg = obj["config"].asObj()
                    ServiceConfigDto(
                        name = obj.str("name") ?: return@mapNotNull null,
                        type = obj.str("type") ?: "emby",
                        enabled = obj.bool("enabled") ?: true,
                        host = cfg?.str("host") ?: "",
                        apikey = cfg?.str("apikey") ?: cfg?.str("token") ?: "",
                        playHost = cfg?.str("play_host") ?: "",
                        username = cfg?.str("username") ?: "",
                        rawJson = obj.toString(),
                    )
                }
            }
        }
        var joinDeferred: CompletableDeferred<List<ServiceConfigDto>>? = null
        var ownedDeferred: CompletableDeferred<List<ServiceConfigDto>>? = null
        var startingGen = 0L
        synchronized(sessionLock) {
            startingGen = sessionGeneration
            val cached = cachedMediaServers
            if (cached != null && cached.generation == startingGen &&
                System.currentTimeMillis() - cached.fetchedAtMs < MEDIA_SERVER_DISCOVERY_CACHE_TTL_MS
            ) {
                return cached.value
            }
            val inFlight = inFlightMediaServers
            if (inFlight != null && inFlight.first == startingGen) {
                joinDeferred = inFlight.second
            } else {
                ownedDeferred = CompletableDeferred<List<ServiceConfigDto>>().also {
                    inFlightMediaServers = startingGen to it
                }
            }
        }
        joinDeferred?.let { return it.await() }
        val deferred = ownedDeferred!!
        var resolved: List<ServiceConfigDto> = emptyList()
        try {
            val arr = fetchSettingValue("MediaServers", auth).asArr()
            val list = parseOnDefault {
                arr.orEmpty().mapNotNull { el ->
                    val obj = el.asObj() ?: return@mapNotNull null
                    val cfg = obj["config"].asObj()
                    ServiceConfigDto(
                        name = obj.str("name") ?: return@mapNotNull null,
                        type = obj.str("type") ?: "emby",
                        enabled = obj.bool("enabled") ?: true,
                        host = cfg?.str("host") ?: "",
                        apikey = cfg?.str("apikey") ?: cfg?.str("token") ?: "",
                        playHost = cfg?.str("play_host") ?: "",
                        username = cfg?.str("username") ?: "",
                        rawJson = obj.toString(),
                    )
                }
            }
            resolved = list
            synchronized(sessionLock) {
                if (sessionGeneration == startingGen) {
                    cachedMediaServers = TimedSessionCache(startingGen, list, System.currentTimeMillis())
                }
            }
            return list
        } finally {
            synchronized(sessionLock) {
                if (inFlightMediaServers?.second === deferred) {
                    inFlightMediaServers = null
                }
            }
            deferred.complete(resolved)
        }
    }

    /** 媒体服务器配置仅允许当前实例管理员操作。 */
    private fun canManageMediaServers(owner: Any): Boolean = isGlobalSearchSessionCurrent(owner) &&
        (_session.value as? SessionState.Authenticated)?.identity?.isSuperuser == true

    /** 设置页需要全部媒体库并按库 id 同步，浏览页的 hidden 和 item_id 不能用于此处。 */
    suspend fun mediaServerLibraryOptions(server: String, owner: Any): Map<String, String> {
        if (server.isBlank() || !canManageMediaServers(owner)) return emptyMap()
        val response = authedRequest(listOf("mediaserver", "library"), query = listOf("server" to server),
            expectedSettingsOwner = owner).getOrNull() ?: return emptyMap()
        if (response.status !in 200..299 || !canManageMediaServers(owner)) return emptyMap()
        val root = runCatching { json.parseToJsonElement(response.body) }.getOrNull() ?: return emptyMap()
        val rows = root.asArr() ?: root.asObj()?.takeIf { it.strictBoolean("success") == true }?.get("data").asArr()
        return buildMap {
            rows.orEmpty().forEach { value ->
                val item = value.asObj() ?: return@forEach
                val id = item["id"]?.takeUnless { it == JsonNull } ?: item["item_id"]
                if (id is JsonPrimitive && id != JsonNull && (id.isString || id.booleanOrNull == null) && id.content.isNotBlank()) {
                    put(id.content, item.str("name")?.takeIf { it.isNotBlank() } ?: id.content)
                }
            }
        }
    }

    /** 本地库的配置和修订号仅对当前管理员可见，服务端仅更新指定的单个目录。 */
    suspend fun localLibraries(owner: Any, command: LibraryFolder? = null): Result<LibrarySnapshot> = runCatching {
        require(canManageMediaServers(owner))
        val response = authedRequest(
            listOf("mediaserver", "local-libraries"),
            method = if (command == null) "GET" else "POST",
            body = command?.let { json.encodeToString(LibraryFolder.serializer(), it.forSubmission()) },
            expectedSettingsOwner = owner,
        ).getOrThrow()
        require(canManageMediaServers(owner))
        val parsed = runCatching { json.parseToJsonElement(response.body).asObj() }.getOrNull()
        val detail = parsed?.str("detail")?.takeIf { it.isNotBlank() }
            ?: parsed?.str("message")?.takeIf { it.isNotBlank() }
        if (response.status == 409) error(detail ?: "配置已更改，请重新读取。")
        if (response.status !in 200..299) error(detail ?: "操作失败，请检查后端版本、目录和授权。")
        val root = requireNotNull(parsed)
        require(root.strictBoolean("success") == true) { detail ?: "操作失败，请检查后端版本、目录和授权。" }
        val snapshot = json.decodeFromJsonElement(LibrarySnapshot.serializer(), root.getValue("data"))
        if (command != null && command.action != "refresh") {
            invalidateMediaServerDiscoveryCache()
            contentScopeKey?.let { ContentInvalidationTracker.mark(it, setOf(InvalidatedContentKind.Library)) }
        }
        snapshot
    }

    /** 完整配置的编辑入口只接受当前登录下明确成功的设置快照。 */
    suspend fun mediaServerSettings(owner: Any): Result<List<MediaServerDraft>> = runCatching {
        require(canManageMediaServers(owner))
        val response = authedRequest(listOf("system", "setting", "MediaServers"), expectedSettingsOwner = owner).getOrThrow()
        require(response.status in 200..299 && canManageMediaServers(owner))
        val root = requireNotNull(json.parseToJsonElement(response.body).asObj())
        require(root.strictBoolean("success") == true)
        MediaServerDraft.parse(requireNotNull(root["data"].asObj()?.get("value")))
    }

    /** 修改前核对原始行与实例，禁止关闭音乐后改写隐藏的 Navidrome。 */
    suspend fun updateMediaServer(owner: Any, original: MediaServerDraft, draft: MediaServerDraft?): Boolean {
        val rows = mediaServerSettings(owner).getOrNull() ?: return false
        val next = runCatching { MediaServerDraft.replace(rows, original, draft) }.getOrNull() ?: return false
        if (!canManageMediaServers(owner)) return false
        if (!musicEnabled.value && (original.service.type == "navidrome" || draft?.service?.type == "navidrome")) return false
        val response = authedRequest(listOf("system", "setting", "MediaServers"), method = "POST",
            body = next.toString(), expectedSettingsOwner = owner).getOrNull() ?: return false
        val ok = response.status in 200..299 && canManageMediaServers(owner) &&
            runCatching { json.parseToJsonElement(response.body).asObj()?.strictBoolean("success") }.getOrNull() == true
        if (ok) {
            invalidateMediaServerDiscoveryCache()
            contentScopeKey?.let { ContentInvalidationTracker.mark(it, setOf(InvalidatedContentKind.Library)) }
        }
        return ok
    }

    /** 按精确存储实例查询共同的整理方式，缺少能力与服务端读取失败分开处理。 */
    suspend fun directoryTransfers(owner: Any, source: String, target: String): Result<Map<String, String>> = runCatching {
        require(canConfigureSystem(owner) && source.isNotBlank() && target.isNotBlank())
        /** 仅接受服务端成功回执里的完整键名与展示文本。 */
        suspend fun catalog(reference: String): Map<String, String> {
            val result = manageStorage(reference, "support_transtype", expectedSettingsOwner = owner).getOrThrow()
            require(result.success && canConfigureSystem(owner))
            return ((result.data as JsonObject).getValue("transtype") as JsonObject).mapValues { (key, label) ->
                require(key.isNotBlank() && label is JsonPrimitive && label.isString && label.content.isNotBlank())
                label.content
            }
        }
        val origin = catalog(source)
        val destination = if (source == target) origin else catalog(target)
        mapOf("" to "不整理") + origin.filterKeys { mode ->
            mode in destination && (source == target || mode !in setOf("link", "softlink", "reflink"))
        }
    }

    /** 目录分类直接读取活动策略，失败与一个没有可选分类的有效策略分开处理。 */
    suspend fun directoryCategories(owner: Any): Result<List<DirectoryCategory>> = runCatching {
        require(canConfigureSystem(owner))
        val reply = authedRequest(listOf("media", "classification", "policy"), expectedSettingsOwner = owner).getOrThrow()
        require(canConfigureSystem(owner) && reply.status in 200..299)
        val envelope = json.parseToJsonElement(reply.body) as JsonObject
        require(envelope.strictBoolean("success") == true)
        DirectoryCategory.parse(envelope.getValue("data") as JsonObject)
    }

    /** 读取普通功能使用的目录选择项，管理入口另行执行严格读取。 */
    suspend fun fetchDirectories(): List<DirectoryConfigDto> = fetchSettingValue("Directories").asArr().orEmpty()
        .mapNotNull { it.asObj()?.let(::parseDirectory) }

    /** 管理员只能编辑完整读取且名称唯一的目录表，空配置必须有明确的空值回执。 */
    suspend fun readAdminDirectories(owner: Any): Result<List<DirectoryConfigDto>> = runCatching {
        val raw = systemObject(owner, "setting", "Directories").getValue("value")
        if (raw == JsonNull) return@runCatching emptyList()
        val names = mutableSetOf<String>()
        (raw as JsonArray).map {
            val obj = it as JsonObject
            val name = obj.getValue("name") as JsonPrimitive
            require(name.isString && name.content.isNotBlank() && names.add(name.content.trim()))
            parseDirectory(obj)
        }
    }

    /** 原始记录用于写前比对和保留未识别的扩展字段。 */
    private fun parseDirectory(obj: JsonObject) = DirectoryConfigDto(
        name = obj.str("name") ?: "默认目录",
        priority = obj.int("priority") ?: 1,
        storage = obj.str("storage") ?: "local",
        downloadPath = obj.str("download_path").orEmpty(),
        libraryStorage = obj.str("library_storage") ?: "local",
        libraryPath = obj.str("library_path").orEmpty(),
        transferType = obj.str("transfer_type").orEmpty(),
        monitorType = obj.str("monitor_type").orEmpty(),
        renaming = obj.bool("renaming") ?: false,
        scraping = obj.bool("scraping") ?: false,
        notify = obj.bool("notify") ?: true,
        mediaType = obj.str("media_type").orEmpty(),
        mediaCategoryId = obj.str("media_category_id").orEmpty(),
        mediaCategory = obj.str("media_category").orEmpty(),
        monitorMode = obj.str("monitor_mode") ?: "fast",
        overwriteMode = obj.str("overwrite_mode").orEmpty(),
        downloadTypeFolder = obj.bool("download_type_folder") ?: false,
        downloadCategoryFolder = obj.bool("download_category_folder") ?: false,
        libraryTypeFolder = obj.bool("library_type_folder") ?: false,
        libraryCategoryFolder = obj.bool("library_category_folder") ?: false,
        rawJson = obj.toString(),
    )

    /** 只替换确认过的原始目录，写后允许服务端按稳定 ID 刷新路径。 */
    suspend fun saveDirectory(item: DirectoryConfigDto, originalName: String?, owner: Any): Boolean = runCatching {
        val name = item.name.trim()
        require(name.isNotEmpty() && allowsMediaType(item.mediaType))
        require(item.transferType !in setOf("link", "softlink", "reflink") || item.storage == item.libraryStorage)
        val selected = if (item.mediaCategoryId.isNotBlank() || item.mediaCategory.isNotBlank()) {
            requireNotNull(DirectoryCategory.resolve(directoryCategories(owner).getOrThrow(), item.mediaType,
                item.mediaCategoryId, item.mediaCategory))
        } else null
        val existing = readAdminDirectories(owner).getOrThrow()
        val current = existing.singleOrNull { it.name == originalName }
        require(originalName == null || current != null)
        val before = current?.let { json.parseToJsonElement(it.rawJson) as JsonObject }
        val fields = before.orEmpty().toMutableMap()
        fields["name"] = JsonPrimitive(name)
        fields["priority"] = JsonPrimitive(item.priority)
        fields["storage"] = JsonPrimitive(item.storage.ifBlank { "local" })
        fields["download_path"] = JsonPrimitive(item.downloadPath.trim())
        fields["library_storage"] = JsonPrimitive(item.libraryStorage.ifBlank { "local" })
        fields["library_path"] = JsonPrimitive(item.libraryPath.trim())
        fields["transfer_type"] = JsonPrimitive(item.transferType)
        fields["monitor_type"] = JsonPrimitive(item.monitorType)
        fields["monitor_mode"] = JsonPrimitive(item.monitorMode)
        fields["overwrite_mode"] = JsonPrimitive(item.overwriteMode)
        fields["media_type"] = JsonPrimitive(item.mediaType)
        fields["media_category_id"] = selected?.let { JsonPrimitive(it.id) } ?: JsonNull
        fields["media_category"] = selected?.let { JsonPrimitive(it.path) } ?: JsonNull
        fields["download_type_folder"] = JsonPrimitive(item.downloadTypeFolder)
        fields["download_category_folder"] = JsonPrimitive(item.downloadCategoryFolder)
        fields["library_type_folder"] = JsonPrimitive(item.libraryTypeFolder)
        fields["library_category_folder"] = JsonPrimitive(item.libraryCategoryFolder)
        fields["renaming"] = JsonPrimitive(item.renaming)
        fields["scraping"] = JsonPrimitive(item.scraping)
        fields["notify"] = JsonPrimitive(item.notify)
        val updated = JsonObject(fields)
        if (before == updated) return@runCatching true
        require(existing.none { it !== current && it.name.trim() == name })
        if (current != null) require(before == json.parseToJsonElement(item.rawJson))
        val next = existing.map { if (it === current) updated else json.parseToJsonElement(it.rawJson) }.toMutableList()
        if (current == null) next.add(updated)
        writeSystemValue(owner, listOf("setting", "Directories"), JsonArray(next))
        val saved = readAdminDirectories(owner).getOrThrow().single { it.name == name }
        val actual = json.parseToJsonElement(saved.rawJson) as JsonObject
        fields.all { (key, value) -> if (key == "media_category" && selected != null) saved.mediaCategory == selected.path
            else (actual[key] ?: JsonNull) == value }
    }.getOrDefault(false)

    /** 按确认时的记录删除，拒绝同名替换、失效账号及未生效的成功回执。 */
    suspend fun deleteDirectory(target: DirectoryConfigDto, owner: Any): Boolean = runCatching {
        val existing = readAdminDirectories(owner).getOrThrow()
        val current = existing.single { it.name == target.name }
        require(json.parseToJsonElement(current.rawJson) == json.parseToJsonElement(target.rawJson))
        val remaining = existing.filterNot { it === current }.map { json.parseToJsonElement(it.rawJson) }
        writeSystemValue(owner, listOf("setting", "Directories"), JsonArray(remaining))
        readAdminDirectories(owner).getOrThrow().none { it.name == target.name }
    }.getOrDefault(false)

    /** 读取普通用户可用的脱敏选项，不加载包含存储凭据的管理员设置。 */
    suspend fun fetchStorages(): List<StorageConfigDto> {
        val response = authedRequest(listOf("storage", "options")).getOrNull()
        val arr = extractArray(response?.body)
        return arr.mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            StorageConfigDto(
                name = obj.str("name") ?: return@mapNotNull null,
                type = obj.str("type") ?: "local",
                id = obj.str("id"),
            )
        }
    }

    // ==================== 管理员存储管理（`/api/v1/system/setting/Storages` + `/api/v1/storage/*`） ====================

    /** 管理员读取完整存储配置列表（含 `config`，供整理与目录页新增/编辑存储使用）。 */
    suspend fun fetchAdminStorages(): Result<List<AdminStorageConfigDto>> = runCatching {
        val value = fetchEditableSettingValue("Storages").getOrThrow()
        val arr = if (value == JsonNull) JsonArray(emptyList()) else value.asArr()
            ?: error("存储配置格式错误")
        arr.mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val type = obj.str("type")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val id = obj.str("id").orEmpty()
            val name = obj.str("name")?.takeIf { it.isNotBlank() } ?: type
            val configMap = obj["config"].asObj()?.toMap().orEmpty()
            AdminStorageConfigDto(
                id = id,
                type = type,
                name = name,
                config = configMap,
            )
        }
    }

    /** 读取可新增存储类型目录，接口不可用或为空时回退内置 7 类官方存储。 */
    suspend fun fetchStorageCatalog(): List<StorageCatalogOptionDto> {
        val response = authedRequest(listOf("storage", "catalog")).getOrNull()
        if (response != null && response.status in 200..299) {
            val arr = extractArray(response.body)
            val parsed = arr.mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val type = obj.str("type")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                StorageCatalogOptionDto(
                    type = type,
                    name = obj.str("name").orEmpty(),
                    nameI18n = obj.str("name_i18n").orEmpty(),
                    icon = obj.str("icon").orEmpty(),
                    remote = obj.bool("remote") ?: (type != "local"),
                )
            }
            if (parsed.isNotEmpty()) return parsed
        }
        return DEFAULT_STORAGE_CATALOG
    }

    /**
     * 原子保存存储实例的 `id`、`type`、`name` 与顺序（`POST /api/v1/storage/instances`）。
     * 严禁序列化 `config` 字段，后端契约启用 `extra="forbid"`。
     */
    suspend fun saveStorageInstances(items: List<StorageInstancePayload>): Result<List<StorageConfigDto>> = runCatching {
        val payload = JsonArray(
            items.map { item ->
                buildJsonObject {
                    put("id", item.id)
                    put("type", item.type)
                    put("name", item.name)
                }
            },
        ).toString()
        val resp = authedRequest(
            segments = listOf("storage", "instances"),
            method = "POST",
            body = payload,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "保存存储实例失败")
        root["data"].asArr().orEmpty().mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            StorageConfigDto(
                name = obj.str("name") ?: return@mapNotNull null,
                type = obj.str("type") ?: "local",
                id = obj.str("id"),
            )
        }
    }

    /** 调用存储统一管理接口（`POST /api/v1/storage/manage`），支持容量查询、配置保存、重置与扫码/OAuth 授权。 */
    suspend fun manageStorage(
        target: String,
        action: String,
        params: Map<String, JsonElement> = emptyMap(),
        expectedSettingsOwner: Any? = null,
    ): Result<StorageManageResultDto> = runCatching {
        val body = buildJsonObject {
            put("target", target)
            put("action", action)
            put("params", JsonObject(params))
        }.toString()
        val resp = authedRequest(
            segments = listOf("storage", "manage"),
            method = "POST",
            body = body,
            expectedSettingsOwner = expectedSettingsOwner,
        ).getOrThrow()
        if (resp.status !in 200..299) {
            val errObj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
            val detail = errObj?.str("detail") ?: errObj?.str("message") ?: "存储管理操作失败（HTTP ${resp.status}）"
            error(detail)
        }
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
            ?: error("存储管理响应格式错误")
        StorageManageResultDto(
            success = root.strictBoolean("success") ?: false,
            message = root.str("message").orEmpty(),
            data = root["data"],
        )
    }

    /** 查询指定存储实例的总容量与可用空间，不支持或异常时返回 null。 */
    suspend fun fetchStorageUsage(target: String): StorageUsageDto? {
        val result = manageStorage(target, "usage").getOrNull() ?: return null
        if (!result.success) return null
        val obj = result.data.asObj() ?: return null
        val total = obj.dbl("total") ?: return null
        val available = obj.dbl("available") ?: 0.0
        if (total <= 0.0) return null
        return StorageUsageDto(total = total, available = available.coerceAtLeast(0.0))
    }

    /** 读取实例的通知渠道配置。 */
    suspend fun fetchNotificationChannels(): List<ServiceConfigDto> {
        val arr = fetchSettingValue("Notifications").asArr() ?: return emptyList()
        return arr.mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val cfgObj = obj["config"].asObj()
            val cfgMap = mutableMapOf<String, String>()
            cfgObj?.forEach { (k, v) ->
                val prim = v.asPrim()
                if (prim != null && prim.content != "null") {
                    cfgMap[k] = prim.content
                }
            }
            ServiceConfigDto(
                name = obj.str("name") ?: return@mapNotNull null,
                type = obj.str("type") ?: "telegram",
                enabled = obj.bool("enabled") ?: true,
                switchs = obj["switchs"].asArr()?.mapNotNull { it.asPrim()?.content?.takeIf { s -> s != "null" } } ?: emptyList(),
                config = cfgMap,
                rawJson = obj.toString(),
            )
        }
    }

    /** 新增或更新通知渠道配置（写入 `/api/v1/system/setting/Notifications`，无损保留未知 config 键）。 */
    suspend fun saveNotificationChannel(item: ServiceConfigDto, originalName: String? = null): Boolean {
        val existing = fetchSettingValue("Notifications").asArr()?.mapNotNull { it.asObj() }.orEmpty().toMutableList()
        val matchIdx = originalName?.let { orig -> existing.indexOfFirst { it.str("name") == orig } } ?: -1
        val baseMap = if (matchIdx >= 0) existing[matchIdx].toMutableMap() else mutableMapOf()
        val cfgMap = (baseMap["config"].asObj() ?: JsonObject(emptyMap())).toMutableMap()
        item.config.forEach { (k, v) ->
            if (k.isNotBlank()) {
                cfgMap[k] = JsonPrimitive(v.trim())
            }
        }
        baseMap["name"] = JsonPrimitive(item.name.trim())
        baseMap["type"] = JsonPrimitive(item.type.trim().ifBlank { "telegram" })
        baseMap["enabled"] = JsonPrimitive(item.enabled)
        baseMap["switchs"] = JsonArray(item.switchs.map { JsonPrimitive(it) })
        baseMap["config"] = JsonObject(cfgMap)
        val updatedObj = JsonObject(baseMap)
        if (matchIdx >= 0) existing[matchIdx] = updatedObj else existing.add(updatedObj)
        return saveSettingValue("Notifications", JsonArray(existing).toString())
    }

    /** 删除指定通知渠道配置（写入 `/api/v1/system/setting/Notifications`）。 */
    suspend fun deleteNotificationChannel(name: String): Boolean {
        val remaining = fetchSettingValue("Notifications").asArr()?.mapNotNull { it.asObj() }
            ?.filterNot { it.str("name") == name } ?: return false
        return saveSettingValue("Notifications", JsonArray(remaining).toString())
    }

    // ==================== 新版通知渠道设置（`/api/v1/notification/channels*` + 全局通知设置） ====================

    /** 统一校验渠道/授权类响应包：HTTP 409 抛出 `ChannelApiConflictException`，其他错误提取 `detail`/`message`。 */
    private fun parseChannelApiEnvelope(
        resp: NativeHttpResponse,
        defaultError: String,
        allowFalseSuccess: Boolean = false,
    ): JsonObject {
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val serverMsg = root?.str("detail")?.takeIf { it.isNotBlank() }
            ?: root?.str("message")?.takeIf { it.isNotBlank() }
        if (resp.status == 409) {
            throw ChannelApiConflictException(serverMsg ?: "配置已被其他操作修改，请刷新后重试")
        }
        if (resp.status !in 200..299) {
            error(serverMsg ?: "$defaultError（HTTP ${resp.status}）")
        }
        if (root == null) error("服务端返回格式无效")
        if (!allowFalseSuccess && root["success"] == JsonPrimitive(false)) {
            error(serverMsg ?: defaultError)
        }
        return root
    }

    /** 解析共享连接摘要对象。 */
    private fun parseChannelConnectionInfo(obj: JsonObject): ChannelConnectionInfoDto =
        ChannelConnectionInfoDto(
            id = obj.text("id"),
            name = obj.text("name"),
            provider = obj.text("provider"),
            mode = obj.str("mode") ?: "standard",
            identityNamespace = obj.text("identity_namespace"),
            enabled = obj.flag("enabled"),
            revision = obj.integer("revision").also { require(it > 0) },
            credentialStatus = obj.str("credential_status") ?: "ready",
            inboundTokenConfigured = obj.bool("inbound_token_configured") ?: false,
            canRotateCredential = obj.bool("can_rotate_credential") ?: false,
        )

    /** 解析单条通知投递规则对象。 */
    private fun parseNotificationRule(obj: JsonObject): NotificationRuleDto {
        val sendTime = obj["send_time"]?.takeUnless { it == JsonNull }?.let { value ->
            val window = value as JsonObject
            val clock = Regex("(?:[01][0-9]|2[0-3]):[0-5][0-9]")
            NotificationSendTimeDto(window.text("start"), window.text("end")).also {
                require(clock.matches(it.start) && clock.matches(it.end))
            }
        }
        val audiences = obj["audiences"]?.takeUnless { it == JsonNull }?.let { obj.strings("audiences") }
        return NotificationRuleDto(
            name = obj.str("name").orEmpty(),
            sendTime = sendTime,
            messageTypes = obj.strings("message_types"),
            enabled = obj.bool("enabled") ?: true,
            audience = obj.str("audience") ?: "any",
            audiences = audiences,
            kind = obj.text("kind"),
            target = obj.str("target"),
            threadId = obj.str("thread_id"),
            fallbackOnly = obj.bool("fallback_only") ?: false,
            legacyUsernames = if ("legacy_usernames" in obj) obj.strings("legacy_usernames") else emptyList(),
            ownerIdentity = obj.str("owner_identity"),
        )
    }

    /** 解析通知路由对象。 */
    private fun parseNotificationRoute(obj: JsonObject): NotificationRouteDto =
        NotificationRouteDto(
            connectionId = obj.text("connection_id"),
            identityNamespace = obj.text("identity_namespace"),
            enabled = obj.flag("enabled"),
            messageTypes = if ("message_types" in obj) obj.strings("message_types") else emptyList(),
            rules = if (obj["rules"] == null || obj["rules"] == JsonNull) null else obj.rows("rules").map(::parseNotificationRule),
            revision = obj.integer("revision").also { require(it > 0) },
        )

    /** 解析交互策略对象。 */
    private fun parseInteractionPolicy(obj: JsonObject): InteractionPolicyDto =
        InteractionPolicyDto(
            connectionId = obj.text("connection_id"),
            identityNamespace = obj.text("identity_namespace"),
            enabled = obj.flag("enabled"),
            platformOptions = obj["platform_options"]?.let { (it as JsonObject).toMap() }.orEmpty(),
            admission = obj.str("admission") ?: "manual",
            admissionRules = (if ("admission_rules" in obj) obj.rows("admission_rules") else emptyList()).map { ro ->
                AdmissionRuleDto(
                    name = ro.str("name").orEmpty(),
                    kind = ro.text("kind"),
                    target = ro.str("target"),
                    enabled = ro.bool("enabled") ?: true,
                    scopes = ro.strings("scopes").also { require(it.isNotEmpty()) },
                )
            },
            autoDownload = obj.str("auto_download") ?: "off",
            autoDownloadRules = (if ("auto_download_rules" in obj) obj.rows("auto_download_rules") else emptyList()).map { ro ->
                InteractionMatchDto(
                    name = ro.str("name").orEmpty(),
                    kind = ro.text("kind"),
                    target = ro.str("target"),
                    enabled = ro.bool("enabled") ?: true,
                )
            },
            revision = obj.integer("revision").also { require(it > 0) },
        )

    /** 解析平台表单能力对象。 */
    private fun parseChannelCapabilities(obj: JsonObject): ChannelPlatformCapabilitiesDto =
        ChannelPlatformCapabilitiesDto(
            ruleKinds = obj["rule_kinds"].asArr().orEmpty().mapNotNull { it.asPrim()?.content },
            targetKinds = obj["target_kinds"].asArr().orEmpty().mapNotNull { it.asPrim()?.content },
            accountTargets = obj.bool("account_targets") ?: false,
            legacyUsernames = obj.bool("legacy_usernames") ?: false,
            threadId = obj.bool("thread_id") ?: false,
            ruleLabels = obj["rule_labels"].asObj()?.mapNotNull { (k, v) -> v.asPrim()?.content?.let { k to it } }?.toMap().orEmpty(),
            targetLabels = obj["target_labels"].asObj()?.mapNotNull { (k, v) -> v.asPrim()?.content?.let { k to it } }?.toMap().orEmpty(),
            interactionForm = obj.str("interaction_form"),
            inboundToken = obj.bool("inbound_token") ?: false,
            loginManagement = obj.bool("login_management") ?: false,
            credentialLabel = obj.str("credential_label").orEmpty(),
            credentialAction = obj.str("credential_action").orEmpty(),
        )

    /** 将单条通知规则序列化为严格符合 `NotificationRule` 契约的 JSON 对象。 */
    private fun serializeNotificationRule(rule: NotificationRuleDto): JsonObject = buildJsonObject {
        put("name", rule.name.trim())
        if (rule.sendTime != null) {
            put(
                "send_time",
                buildJsonObject {
                    put("start", rule.sendTime.start)
                    put("end", rule.sendTime.end)
                },
            )
        } else {
            put("send_time", JsonNull)
        }
        put("message_types", JsonArray(rule.messageTypes.map { JsonPrimitive(it) }))
        put("enabled", rule.enabled)
        val effAudiences = rule.effectiveAudiences.distinct()
        put("audience", if (effAudiences.size == 1) effAudiences.first() else "any")
        put("audiences", JsonArray(effAudiences.map { JsonPrimitive(it) }))
        put("kind", rule.kind)
        val trimmedTarget = rule.target?.trim()?.takeIf { it.isNotEmpty() }
        if (rule.kind in setOf("account", "user", "conversation") && trimmedTarget != null) {
            put("target", trimmedTarget)
        } else {
            put("target", JsonNull)
        }
        val trimmedThread = rule.threadId?.trim()?.takeIf { it.isNotEmpty() && rule.kind == "conversation" }
        if (trimmedThread != null) put("thread_id", trimmedThread) else put("thread_id", JsonNull)
        put("fallback_only", rule.fallbackOnly)
        put("legacy_usernames", JsonArray(rule.legacyUsernames.map { JsonPrimitive(it) }))
        val owner = rule.ownerIdentity?.trim()?.takeIf { it.isNotEmpty() }
        if (owner != null) put("owner_identity", owner) else put("owner_identity", JsonNull)
    }

    /** 读取新版聚合通知与机器人交互设置（`GET /api/v1/notification/channels`）。 */
    suspend fun fetchChannelSettings(): Result<ChannelSettingsDto> = runCatching {
        val resp = authedRequest(listOf("notification", "channels")).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "读取通知渠道设置失败")
        val data = root["data"].asObj() ?: error("通知渠道设置为空")
        require(root.flag("success"))
        val connections = data.rows("connections").map(::parseChannelConnectionInfo)
        val notifications = data.rows("notifications").map(::parseNotificationRoute)
        val interactions = data.rows("interactions").map(::parseInteractionPolicy)
        val owners = connections.associate { it.id to it.identityNamespace }
        require(owners.size == connections.size)
        require(notifications.distinctBy { it.connectionId }.size == notifications.size &&
            notifications.all { owners[it.connectionId] == it.identityNamespace })
        require(interactions.distinctBy { it.connectionId }.size == interactions.size &&
            interactions.all { owners[it.connectionId] == it.identityNamespace })
        ChannelSettingsDto(
            connections = connections,
            notifications = notifications,
            interactions = interactions,
            notificationTargetKinds = data["notification_target_kinds"].asObj()?.mapValues { (_, v) ->
                v.asArr().orEmpty().mapNotNull { it.asPrim()?.content }
            }.orEmpty(),
            admissionModes = data["admission_modes"].asObj()?.mapValues { (_, v) ->
                v.asArr().orEmpty().mapNotNull { it.asPrim()?.content }
            }.orEmpty(),
            ruleKinds = data["rule_kinds"].asObj()?.mapValues { (_, v) ->
                v.asArr().orEmpty().mapNotNull { it.asPrim()?.content }
            }.orEmpty(),
            orders = data["orders"].asObj()?.mapValues { (_, v) ->
                v.asArr().orEmpty().mapNotNull { it.asPrim()?.content }
            }.orEmpty(),
            providers = data["providers"].asObj()?.mapNotNull { (k, v) ->
                v.asPrim()?.content?.let { k to it }
            }?.toMap().orEmpty(),
            capabilities = data["capabilities"].asObj()?.mapNotNull { (k, v) ->
                v.asObj()?.let { k to parseChannelCapabilities(it) }
            }?.toMap().orEmpty(),
            canEditProviderConfig = data.bool("can_edit_provider_config") ?: true,
            canDeleteConnections = data.bool("can_delete_connections") ?: true,
        )
    }

    /** 读取投递规则可选本地账号目录（`GET /api/v1/notification/channels/notification-accounts`）。 */
    suspend fun fetchNotificationRuleAccounts(): Result<List<NotificationRuleAccountDto>> = runCatching {
        val resp = authedRequest(listOf("notification", "channels", "notification-accounts")).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "读取本地账号列表失败")
        root["data"].asArr().orEmpty().mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val identity = obj.str("identity")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            NotificationRuleAccountDto(
                identity = identity,
                name = obj.str("name").orEmpty().ifBlank { identity },
            )
        }
    }

    /** 创建新的共享渠道连接（`POST /api/v1/notification/channels/connections`）。 */
    suspend fun createChannelConnection(
        name: String,
        provider: String,
        providerConfig: Map<String, JsonElement>,
    ): Result<ChannelConnectionInfoDto> = runCatching {
        val body = buildJsonObject {
            put("name", name.trim())
            put("provider", provider.trim())
            put("provider_config", JsonObject(providerConfig))
        }.toString()
        val resp = authedRequest(
            segments = listOf("notification", "channels", "connections"),
            method = "POST",
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "创建渠道连接失败")
        val data = root["data"].asObj() ?: error("创建连接返回数据为空")
        parseChannelConnectionInfo(data)
    }

    /** 读取共享连接的可编辑表单字段与当前版本（`GET /api/v1/notification/channels/{id}/connection`）。 */
    suspend fun fetchChannelConnectionForm(connectionId: String, owner: Any = captureGlobalSearchSession()): Result<ChannelConnectionFormDto> = runCatching {
        val resp = authedRequest(listOf("notification", "channels", connectionId, "connection"), expectedSettingsOwner = owner).getOrThrow()
        require(canConfigureSystem(owner))
        val root = parseChannelApiEnvelope(resp, "读取连接表单失败")
        val data = root["data"].asObj() ?: error("连接表单为空")
        require(root.flag("success"))
        ChannelConnectionFormDto(
            revision = data.integer("revision").also { require(it > 0) },
            values = (data.getValue("values") as JsonObject).toMap(),
            editableFields = data.strings("editable_fields"),
        )
    }

    /** 更新共享连接（`PUT /api/v1/notification/channels/{id}/connection`），仅提交允许编辑的字段。 */
    suspend fun updateChannelConnection(
        connectionId: String,
        name: String,
        enabled: Boolean,
        expectedRevision: Int,
        providerConfig: Map<String, JsonElement>? = null,
        inboundToken: String? = null,
        owner: Any = captureGlobalSearchSession(),
        identity: String? = null,
    ): Result<ChannelConnectionInfoDto> = runCatching {
        require(canConfigureSystem(owner) && expectedRevision > 0)
        val body = buildJsonObject {
            put("name", name.trim())
            put("enabled", enabled)
            if (providerConfig != null) put("provider_config", JsonObject(providerConfig))
            if (!inboundToken.isNullOrBlank()) put("inbound_token", inboundToken.trim())
            put("expected_revision", expectedRevision)
        }.toString()
        val resp = authedRequest(
            segments = listOf("notification", "channels", connectionId, "connection"),
            method = "PUT", expectedSettingsOwner = owner,
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "更新渠道连接失败")
        val data = root["data"].asObj() ?: error("更新连接返回数据为空")
        require(canConfigureSystem(owner) && root.flag("success"))
        require(data.text("id") == connectionId && data.integer("revision") >= expectedRevision)
        require(identity == null || data.text("identity_namespace") == identity)
        parseChannelConnectionInfo(data)
    }

    /** 核验并轮换共享连接凭据（`PUT /api/v1/notification/channels/{id}/credential`）。 */
    suspend fun rotateChannelCredential(
        connectionId: String,
        secret: String,
        expectedRevision: Int,
        owner: Any = captureGlobalSearchSession(),
        identity: String? = null,
    ): Result<ChannelConnectionInfoDto> = runCatching {
        require(canConfigureSystem(owner) && expectedRevision > 0)
        val body = buildJsonObject {
            put("secret", secret.trim())
            put("expected_revision", expectedRevision)
        }.toString()
        val resp = authedRequest(
            segments = listOf("notification", "channels", connectionId, "credential"),
            method = "PUT", expectedSettingsOwner = owner,
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "轮换连接凭据失败", allowFalseSuccess = true)
        val data = root["data"].asObj() ?: error("轮换凭据返回数据为空")
        if (root["success"] == JsonPrimitive(false)) {
            val msg = root.str("message")?.takeIf { it.isNotBlank() } ?: "平台身份待核验，连接已暂停"
            error(msg)
        }
        require(canConfigureSystem(owner) && root.flag("success"))
        require(data.text("id") == connectionId && data.integer("revision") >= expectedRevision)
        require(identity == null || data.text("identity_namespace") == identity)
        parseChannelConnectionInfo(data)
    }

    /** 读取共享连接删除前的成员与任务关联计数（`GET /api/v1/notification/channels/{id}/references`）。 */
    suspend fun fetchChannelConnectionReferences(connectionId: String): Result<ChannelConnectionReferencesDto> = runCatching {
        val resp = authedRequest(listOf("notification", "channels", connectionId, "references")).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "读取连接引用信息失败")
        val data = root["data"].asObj() ?: error("引用信息为空")
        ChannelConnectionReferencesDto(
            memberCount = data.int("member_count") ?: 0,
            taskCount = data.int("task_count") ?: 0,
        )
    }

    /** 删除共享连接（`DELETE /api/v1/notification/channels/{id}/connection`），携带确认版本。 */
    suspend fun deleteChannelConnection(
        connectionId: String,
        expectedRevision: Int,
        notificationRevision: Int?,
        interactionRevision: Int?,
    ): Result<ChannelConnectionInfoDto> = runCatching {
        val body = buildJsonObject {
            put("expected_revision", expectedRevision)
            if (notificationRevision != null) put("notification_revision", notificationRevision) else put("notification_revision", JsonNull)
            if (interactionRevision != null) put("interaction_revision", interactionRevision) else put("interaction_revision", JsonNull)
        }.toString()
        val resp = authedRequest(
            segments = listOf("notification", "channels", connectionId, "connection"),
            method = "DELETE",
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "删除渠道连接失败")
        val data = root["data"].asObj() ?: error("删除连接返回数据为空")
        parseChannelConnectionInfo(data)
    }

    /** 保存渠道事件通知路由（`PUT /api/v1/notification/channels/{id}/notification`）。 */
    suspend fun updateNotificationRoute(
        connectionId: String,
        enabled: Boolean,
        expectedRevision: Int,
        messageTypes: List<String>? = null,
        rules: List<NotificationRuleDto>? = null,
        owner: Any = captureGlobalSearchSession(),
        identity: String? = null,
    ): Result<NotificationRouteDto> = runCatching {
        require(canConfigureSystem(owner) && expectedRevision > 0)
        val body = buildJsonObject {
            put("enabled", enabled)
            if (rules != null) {
                put("rules", JsonArray(rules.map(::serializeNotificationRule)))
            } else if (messageTypes != null) {
                put("message_types", JsonArray(messageTypes.map { JsonPrimitive(it) }))
            }
            put("expected_revision", expectedRevision)
        }.toString()
        val resp = authedRequest(
            segments = listOf("notification", "channels", connectionId, "notification"),
            method = "PUT", expectedSettingsOwner = owner,
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "保存通知路由失败")
        val data = root["data"].asObj() ?: error("保存通知路由返回数据为空")
        require(canConfigureSystem(owner) && root.flag("success"))
        require(data.text("connection_id") == connectionId && data.integer("revision") >= expectedRevision)
        require(identity == null || data.text("identity_namespace") == identity)
        parseNotificationRoute(data)
    }

    /** 保存渠道机器人交互策略（`PUT /api/v1/notification/channels/{id}/interaction`）。 */
    suspend fun updateInteractionPolicy(
        connectionId: String,
        enabled: Boolean,
        expectedRevision: Int,
        platformOptions: Map<String, JsonElement>? = null,
        admission: String? = null,
        admissionRules: List<AdmissionRuleDto>? = null,
        autoDownload: String? = null,
        autoDownloadRules: List<InteractionMatchDto>? = null,
        owner: Any = captureGlobalSearchSession(),
        identity: String? = null,
    ): Result<InteractionPolicyDto> = runCatching {
        require(canConfigureSystem(owner) && expectedRevision > 0)
        val body = buildJsonObject {
            put("enabled", enabled)
            if (platformOptions != null) put("platform_options", JsonObject(platformOptions))
            if (admission != null) put("admission", admission)
            if (admissionRules != null) {
                put(
                    "admission_rules",
                    JsonArray(
                        admissionRules.map { rule ->
                            buildJsonObject {
                                put("name", rule.name.trim())
                                put("kind", rule.kind)
                                val target = rule.target?.trim()?.takeIf { it.isNotEmpty() && rule.kind != "private" }
                                if (target != null) put("target", target) else put("target", JsonNull)
                                put("enabled", rule.enabled)
                                put("scopes", JsonArray(rule.scopes.distinct().map { JsonPrimitive(it) }))
                            }
                        },
                    ),
                )
            }
            if (autoDownload != null) put("auto_download", autoDownload)
            if (autoDownloadRules != null) {
                put(
                    "auto_download_rules",
                    JsonArray(
                        autoDownloadRules.map { rule ->
                            buildJsonObject {
                                put("name", rule.name.trim())
                                put("kind", rule.kind)
                                val target = rule.target?.trim()?.takeIf { it.isNotEmpty() && rule.kind != "private" }
                                if (target != null) put("target", target) else put("target", JsonNull)
                                put("enabled", rule.enabled)
                            }
                        },
                    ),
                )
            }
            put("expected_revision", expectedRevision)
        }.toString()
        val resp = authedRequest(
            segments = listOf("notification", "channels", connectionId, "interaction"),
            method = "PUT", expectedSettingsOwner = owner,
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "保存机器人交互策略失败")
        val data = root["data"].asObj() ?: error("保存交互策略返回数据为空")
        require(canConfigureSystem(owner) && root.flag("success"))
        require(data.text("connection_id") == connectionId && data.integer("revision") >= expectedRevision)
        require(identity == null || data.text("identity_namespace") == identity)
        parseInteractionPolicy(data)
    }

    /** 保存渠道卡片排序（`PUT /api/v1/notification/channels/order/{feature}`）。 */
    suspend fun reorderChannelCards(
        feature: String = "notification",
        order: List<String>,
        expectedOrder: List<String>,
    ): Result<List<String>> = runCatching {
        val body = buildJsonObject {
            put("order", JsonArray(order.map { JsonPrimitive(it) }))
            put("expected_order", JsonArray(expectedOrder.map { JsonPrimitive(it) }))
        }.toString()
        val resp = authedRequest(
            segments = listOf("notification", "channels", "order", feature),
            method = "PUT",
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "保存渠道排序失败")
        root["data"].asArr().orEmpty().mapNotNull { it.asPrim()?.content }
    }

    /** 调用通知渠道统一管理接口（`POST /api/v1/notification/manage`，如微信客服二维码登录/退出）。 */
    suspend fun manageNotificationChannel(
        target: String,
        action: String,
        params: Map<String, JsonElement> = emptyMap(),
    ): Result<ChannelManageResultDto> = runCatching {
        val body = buildJsonObject {
            put("target", target)
            put("action", action)
            put("params", JsonObject(params))
        }.toString()
        val resp = authedRequest(
            segments = listOf("notification", "manage"),
            method = "POST",
            body = body,
        ).getOrThrow()
        if (resp.status !in 200..299) {
            val errObj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
            val detail = errObj?.str("detail") ?: errObj?.str("message") ?: "渠道管理操作失败（HTTP ${resp.status}）"
            error(detail)
        }
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
            ?: error("渠道管理响应格式无效")
        ChannelManageResultDto(
            success = root.bool("success") ?: false,
            message = root.str("message").orEmpty(),
            data = root["data"],
        )
    }

    /** 轮换 AppPush 实例发送凭据（`POST /api/v1/notification/app/instance`）。 */
    suspend fun rotateAppPushInstance(source: String, owner: Any = captureGlobalSearchSession()): Result<String> = runCatching {
        require(canConfigureSystem(owner))
        val body = buildJsonObject { put("source", source) }.toString()
        val resp = authedRequest(
            segments = listOf("notification", "app", "instance"),
            method = "POST", expectedSettingsOwner = owner,
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "轮换 AppPush 实例凭据失败")
        require(canConfigureSystem(owner) && root.flag("success"))
        root.str("message")?.takeIf { it.isNotBlank() } ?: "AppPush 实例凭据已轮换"
    }

    /** 使用打开设置时捕获的管理员身份提交，拒绝失败信封和跨实例结果。 */
    private suspend fun writeNoticeSetting(key: String, body: JsonElement, owner: Any): Boolean {
        require(canConfigureSystem(owner))
        val reply = authedRequest(listOf("system", "setting", key), method = "POST", body = body.toString(),
            expectedSettingsOwner = owner).getOrThrow()
        return canConfigureSystem(owner) && reply.status in 200..299 &&
            json.parseToJsonElement(reply.body).asObj()?.strictBoolean("success") == true
    }

    /** 仅显式未设置时使用默认值，拒绝重复类型及错误的配置格式。 */
    suspend fun fetchNotificationSwitches(owner: Any = captureGlobalSearchSession()): Result<List<NotificationSwitchConfigDto>> = runCatching {
        val value = systemObject(owner, "setting", "NotificationSwitchs").getValue("value")
        val saved = if (value == JsonNull) emptyList() else (value as JsonArray).map { element ->
            val row = element as JsonObject
            val scope = if ("action" in row) row.optionalText("action").ifEmpty { "admin" } else "all"
            val missing = if ("missing_user" in row) row.text("missing_user") else "admin"
            require(missing in listOf("admin", "skip"))
            NotificationSwitchConfigDto(row.text("type"), scope, missing)
        }
        val types = saved.map { it.type }.toSet()
        require(types.size == saved.size)
        saved + DEFAULT_NOTIFICATION_SWITCHES.filterNot { it.type in types }
    }

    /** 消息范围独立提交，旧服务遗留值未被编辑时原样保留。 */
    suspend fun saveNotificationSwitches(items: List<NotificationSwitchConfigDto>, owner: Any = captureGlobalSearchSession()): Result<Boolean> = runCatching {
        require(items.isNotEmpty() && items.distinctBy { it.type }.size == items.size)
        val payload = JsonArray(items.map { item ->
            require(item.type.isNotBlank() && item.missingUser in listOf("admin", "skip"))
            buildJsonObject {
                put("type", item.type)
                put("action", item.action)
                put("missing_user", item.missingUser)
            }
        })
        writeNoticeSetting("NotificationSwitchs", payload, owner)
    }

    /** 时段允许跨午夜。空列表对应全天，拒绝不完整的列表，保留秒值和顺序。 */
    suspend fun fetchNotificationSchedule(owner: Any): Result<List<NotificationTimeConfigDto>> = runCatching {
        val value = systemObject(owner, "setting", "NotificationSendTime").getValue("value")
        val windows = when (value) {
            JsonNull -> emptyList()
            is JsonArray -> value.toList()
            else -> listOf(value)
        }
        windows.map { raw ->
            val row = raw as JsonObject
            NotificationTimeConfigDto(row.text("start"), row.text("end")).also { require(it.validNoticeTime()) }
        }.ifEmpty { listOf(NotificationTimeConfigDto()) }
    }

    /** 单时段保留旧对象格式，多时段按原顺序提交。 */
    suspend fun saveNotificationSchedule(windows: List<NotificationTimeConfigDto>, owner: Any): Result<Boolean> = runCatching {
        require(windows.isNotEmpty())
        val payload = windows.map { time ->
            require(time.validNoticeTime())
            buildJsonObject {
                put("start", time.start.trim())
                put("end", time.end.trim())
            }
        }
        writeNoticeSetting("NotificationSendTime", payload.singleOrNull() ?: JsonArray(payload), owner)
    }

    // ==================== 渠道授权（`/api/v1/authorization` 5 分钟绑定码 + 审批/解绑/创建/批量管理） ====================

    /** 解析单条渠道授权成员对象，兼容数值 Unix 秒和字符串时间戳。 */
    private fun parseChannelMemberObject(obj: JsonObject): ChannelAuthRecordDto {
        val rawCreated = obj["created_at"].asPrim()
        val createdText = when {
            rawCreated == null || rawCreated.content == "null" -> ""
            rawCreated.isString -> rawCreated.content
            else -> {
                val secs = rawCreated.doubleOrNull
                if (secs != null && secs > 0.0) {
                    runCatching {
                        java.time.Instant.ofEpochSecond(secs.toLong())
                            .atZone(java.time.ZoneId.systemDefault())
                            .format(java.time.format.DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm"))
                    }.getOrDefault("")
                } else ""
            }
        }
        return ChannelAuthRecordDto(
            id = obj.str("id").orEmpty(),
            channel = obj.str("channel").orEmpty(),
            channelUserId = obj.str("sender_id").orEmpty(),
            channelUsername = obj.str("display_name").orEmpty(),
            boundUsername = obj.str("linked_username").orEmpty(),
            status = obj.str("status").orEmpty(),
            createdAt = createdText,
            notificationId = obj.str("notification_id").orEmpty(),
            source = obj.str("source").orEmpty(),
            role = obj.str("role") ?: "member",
            scopes = obj["scopes"].asArr().orEmpty().mapNotNull { it.asPrim()?.content?.takeIf { s -> s != "null" } },
            origin = obj.str("origin").orEmpty(),
            updatedAt = obj.dbl("updated_at") ?: 0.0,
            channelEnabled = obj.bool("channel_enabled") ?: true,
        )
    }

    /** 读取当前后端成员列表，尾斜杠避免被禁止跟随的 307 重定向。 */
    private suspend fun channelAuthorizationMembers(expectedSession: SessionState.Authenticated? = null): List<JsonObject> {
        val resp = authedRequest(listOf("authorization"), trailingSlash = true, expectedSession = expectedSession).getOrThrow()
        check(resp.status in 200..299) { "加载渠道授权失败（HTTP ${resp.status}）" }
        return extractObject(resp.body)?.get("members").asArr().orEmpty().mapNotNull { it.asObj() }
    }

    /** 展示真实成员身份和全部审批状态，不把停用或拒绝记录显示为已授权。 */
    suspend fun fetchChannelAuthorizations(): List<ChannelAuthRecordDto> =
        channelAuthorizationMembers().map(::parseChannelMemberObject)

    /** 读取完整渠道授权快照（成员记录 + 可选交互实例列表）。 */
    suspend fun fetchChannelAuthorizationSnapshot(): Result<ChannelAuthorizationSnapshotDto> = runCatching {
        val resp = authedRequest(listOf("authorization"), trailingSlash = true).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "加载渠道授权失败")
        val data = root["data"].asObj() ?: error("渠道授权数据为空")
        val members = data["members"].asArr().orEmpty().mapNotNull { it.asObj()?.let(::parseChannelMemberObject) }
        val channels = data["channels"].asArr().orEmpty().mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            AuthorizationChannelDto(
                id = obj.str("id").orEmpty(),
                name = obj.str("name").orEmpty(),
                channel = obj.str("channel").orEmpty(),
                enabled = obj.bool("enabled") ?: true,
            )
        }
        ChannelAuthorizationSnapshotDto(members = members, channels = channels)
    }

    /** 从 `/authorization/binding` 读取关联码及绝对到期时间，不调用直接授权成员接口。 */
    suspend fun generateChannelBindingCode(): Result<ChannelBindingCodeDto> = runCatching {
        val resp = authedRequest(listOf("authorization", "binding"), method = "POST", body = "{}").getOrThrow()
        val data = extractObject(resp.body)
        val code = data?.str("code").orEmpty()
        check(resp.status in 200..299 && code.isNotBlank()) { "生成关联码失败（HTTP ${resp.status}）" }
        val now = System.currentTimeMillis()
        val expires = data?.dbl("expires_at") ?: error("关联码缺少到期时间")
        ChannelBindingCodeDto(
            code = code,
            expiresInSeconds = ((expires * 1000 - now) / 1000).toInt().coerceAtLeast(0),
            commandHint = "绑定账号 $code",
            createdAtEpochMs = now,
        )
    }

    /** 保留成员角色和能力集合，仅修改管理员要求的状态。 */
    private suspend fun updateChannelAuthorizationStatus(id: String, status: String): Pair<Boolean, String> {
        val auth = _session.value as? SessionState.Authenticated ?: return false to "未登录"
        return runCatching {
            val member = channelAuthorizationMembers(auth).firstOrNull { it.str("id") == id }
                ?: return false to "渠道成员不存在，请刷新列表"
            val body = buildJsonObject {
                put("status", status)
                put("role", member["role"] ?: error("成员缺少角色"))
                put("scopes", member["scopes"] ?: error("成员缺少能力集合"))
            }.toString()
            val resp = authedRequest(listOf("authorization", id), method = "PUT", body = body, expectedSession = auth).getOrThrow()
            val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
            val ok = resp.status in 200..299 && root?.bool("success") == true
            ok to (root?.str("message")?.takeIf { it.isNotBlank() } ?: if (ok) "渠道授权已更新" else "更新失败（HTTP ${resp.status}）")
        }.getOrElse { false to (it.message ?: "更新渠道授权失败") }
    }

    /** 通过成员状态更新接口批准申请，并保留既有角色和能力。 */
    suspend fun approveChannelAuthorization(id: String): Pair<Boolean, String> =
        updateChannelAuthorizationStatus(id, "approved")

    /** 后端保留不可变成员身份；撤销对应停用而不是删除资源。 */
    suspend fun deleteChannelAuthorization(id: String): Pair<Boolean, String> =
        updateChannelAuthorizationStatus(id, "disabled")

    /** 管理员直接创建并授权指定渠道成员（`POST /api/v1/authorization/`）。 */
    suspend fun createChannelAuthorization(
        notificationId: String,
        senderId: String,
        displayName: String = "",
        role: String = "member",
        scopes: List<String> = listOf("search", "subscribe", "download"),
        status: String = "approved",
    ): Result<ChannelAuthRecordDto> = runCatching {
        val body = buildJsonObject {
            put("notification_id", notificationId.trim())
            put("sender_id", senderId.trim())
            put("display_name", displayName.trim())
            put("status", status)
            put("role", role)
            put("scopes", JsonArray(scopes.distinct().map { JsonPrimitive(it) }))
        }.toString()
        val resp = authedRequest(
            segments = listOf("authorization"),
            method = "POST",
            body = body,
            trailingSlash = true,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "添加渠道授权失败")
        val data = root["data"].asObj() ?: error("返回授权记录为空")
        parseChannelMemberObject(data)
    }

    /** 审批或修改指定渠道成员的状态、角色与权限范围（`PUT /api/v1/authorization/{id}`）。 */
    suspend fun updateChannelAuthorization(
        id: String,
        status: String,
        role: String,
        scopes: List<String>,
    ): Result<ChannelAuthRecordDto> = runCatching {
        val body = buildJsonObject {
            put("status", status)
            put("role", role)
            put("scopes", JsonArray(scopes.distinct().map { JsonPrimitive(it) }))
        }.toString()
        val resp = authedRequest(
            segments = listOf("authorization", id),
            method = "PUT",
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "更新渠道授权失败")
        val data = root["data"].asObj() ?: error("返回授权记录为空")
        parseChannelMemberObject(data)
    }

    /** 按版本永久删除渠道申请或授权记录（`DELETE /api/v1/authorization/{id}`）。 */
    suspend fun hardDeleteChannelAuthorization(
        id: String,
        expectedUpdatedAt: Double,
        confirmApproved: Boolean = false,
    ): Result<Unit> = runCatching {
        val body = buildJsonObject {
            put("expected_updated_at", expectedUpdatedAt)
            put("confirm_approved", confirmApproved)
        }.toString()
        val resp = authedRequest(
            segments = listOf("authorization", id),
            method = "DELETE",
            body = body,
        ).getOrThrow()
        parseChannelApiEnvelope(resp, "删除渠道授权记录失败")
        Unit
    }

    /** 事务化批量审批、拒绝、停用或删除渠道成员（`POST /api/v1/authorization/batch`）。 */
    suspend fun batchChannelAuthorizations(
        action: String,
        targets: List<Pair<String, Double>>,
        scopes: List<String>? = null,
        confirmApproved: Boolean = false,
    ): Result<ChannelMemberBatchResultDto> = runCatching {
        val body = buildJsonObject {
            put("action", action)
            put(
                "members",
                JsonArray(
                    targets.map { (memberId, updatedAt) ->
                        buildJsonObject {
                            put("id", memberId)
                            put("expected_updated_at", updatedAt)
                        }
                    },
                ),
            )
            if (!scopes.isNullOrEmpty()) {
                put("scopes", JsonArray(scopes.distinct().map { JsonPrimitive(it) }))
            }
            put("confirm_approved", confirmApproved)
        }.toString()
        val resp = authedRequest(
            segments = listOf("authorization", "batch"),
            method = "POST",
            body = body,
        ).getOrThrow()
        val root = parseChannelApiEnvelope(resp, "批量更新渠道授权失败")
        val data = root["data"].asObj() ?: error("批量更新返回数据为空")
        ChannelMemberBatchResultDto(
            members = data["members"].asArr().orEmpty().mapNotNull { it.asObj()?.let(::parseChannelMemberObject) },
            deletedIds = data["deleted_ids"].asArr().orEmpty().mapNotNull { it.asPrim()?.content },
        )
    }

    /** 成功读取媒体来源才返回选择；错误不能冒充默认 TheMovieDb。 */
    suspend fun fetchSearchSources(): Result<Set<String>> {
        val value = fetchEditableSettingValue("SEARCH_SOURCE").getOrElse { return Result.failure(it) }
        val sources = when {
            value == JsonNull -> setOf("themoviedb")
            value is JsonPrimitive && value.isString -> value.content.split(",").map { it.trim().lowercase() }.filter { it.isNotBlank() }.toSet()
            value is JsonArray && value.all { it.asPrim()?.isString == true } -> value.map { it.asPrim()!!.content.trim().lowercase() }.filter { it.isNotBlank() }.toSet()
            else -> return Result.failure(IllegalStateException("媒体来源格式错误，请重试"))
        }
        return Result.success(sources)
    }

    /** 设置选站独立读取完整目录；网络错误或坏条目不能冒充空目录并丢失已有选择。 */
    suspend fun fetchSettingSiteOptions(music: Boolean = false): Result<List<SiteItemDto>> {
        val path = if (music) listOf("site", "media", "music") else listOf("site")
        val root = readEditableResource(path, trailingSlash = !music).getOrElse { return Result.failure(it) }
        val rows = root.asArr() ?: return Result.failure(IllegalStateException("站点目录格式错误，请重试"))
        val sites = rows.map { row ->
            val item = row.asObj() ?: return Result.failure(IllegalStateException("站点目录不完整，请重试"))
            val id = item["id"].asPrim()?.takeUnless { it.isString }?.intOrNull?.takeIf { it > 0 }
                ?: return Result.failure(IllegalStateException("站点目录缺少有效 ID，请重试"))
            val name = item["name"].asPrim()?.takeIf { it.isString }?.content
                ?: return Result.failure(IllegalStateException("站点目录缺少名称，请重试"))
            SiteItemDto(id = id, name = name, pri = item.int("pri") ?: 0, iconUrl = siteIconCache[id])
        }
        if (sites.map { it.id }.toSet().size != sites.size) return Result.failure(IllegalStateException("站点目录包含重复 ID，请重试"))
        return Result.success(sites.sortedBy { it.pri })
    }

    /** 单条编辑只需规则候选，避免请求管理页的站点和系统参数。 */
    suspend fun fetchSubscriptionRuleOptions(): List<FilterRuleGroupDto>? {
        val rows = readEditableResource(listOf("rule", "groups"), query = listOf("include_usage" to "false"))
            .getOrNull().asObj()?.get("rule_groups").asArr() ?: return null
        return rows.map { row ->
            val item = row.asObj() ?: return null
            val name = item["name"].asPrim()?.takeIf { it.isString && it.content.isNotBlank() }?.content ?: return null
            FilterRuleGroupDto(name, item.str("rule_string").orEmpty())
        }.distinctBy { it.name }
    }

    /** 环境开关严格按类型读取，保留服务端已有的自定义周期和旧模式。 */
    private suspend fun readSubscriptionPolicy(): SubscriptionPolicy {
        val response = authedRequest(listOf("system", "env")).getOrNull() ?: return SubscriptionPolicy()
        if (response.status !in 200..299) return SubscriptionPolicy()
        val root = runCatching { json.parseToJsonElement(response.body).asObj() }.getOrNull()
        if (root?.get("success") != JsonPrimitive(true)) return SubscriptionPolicy()
        val env = root["data"].asObj() ?: return SubscriptionPolicy()
        /** 区分未读和合法的空标签。 */
        fun text(key: String) = env[key].asPrim()?.takeIf { it.isString }?.content
        /** 字符串布尔值不是环境配置的有效回执。 */
        fun flag(key: String) = env[key].asPrim()?.takeUnless { it.isString }?.booleanOrNull
        /** 周期只接受正整数，不能把错误响应变为默认时间。 */
        fun period(key: String) = env[key].asPrim()?.takeUnless { it.isString }?.intOrNull?.takeIf { it > 0 }
        return SubscriptionPolicy(
            mode = text("SUBSCRIBE_MODE")?.takeIf { it.isNotBlank() },
            refreshMinutes = period("SUBSCRIBE_RSS_INTERVAL"), timedSearch = flag("SUBSCRIBE_SEARCH"),
            searchHours = period("SUBSCRIBE_SEARCH_INTERVAL"), checkLibrary = flag("LOCAL_EXISTS_SEARCH"),
            multipleNames = flag("SEARCH_MULTIPLE_NAME"), downloadSubtitle = flag("DOWNLOAD_SUBTITLE"),
            torrentTag = text("TORRENT_TAG"),
        )
    }

    /** 并发读取订阅与搜索设置，原值只包含成功且格式正确的字段。 */
    suspend fun fetchSubscribeSearchSettings(): SubscribeSearchSettingsDto {
        val owner = captureGlobalSearchSession()
        val values = ConcurrentHashMap<String, String>()
        /** 站点 ID 列表只有整列有效才具备保存基线。 */
        suspend fun siteIds(key: String): List<Int> {
            val value = fetchEditableSettingValue(key).getOrNull() ?: return emptyList()
            val rows = if (value == JsonNull) JsonArray(emptyList()) else value.asArr() ?: return emptyList()
            if (rows.any { it.asPrim()?.takeUnless { value -> value.isString }?.intOrNull == null }) return emptyList()
            val ids = rows.map { it.asPrim()!!.intOrNull!! }
            values[key] = JsonArray(ids.map { JsonPrimitive(it) }).toString()
            return ids
        }
        /** 规则组选择保留合法空值，同时拒绝部分无效列表。 */
        suspend fun selection(key: String): List<String> {
            val value = fetchEditableSettingValue(key).getOrNull() ?: return emptyList()
            val rows = if (value == JsonNull) JsonArray(emptyList()) else value.asArr() ?: return emptyList()
            if (rows.any { it.asPrim()?.isString != true }) return emptyList()
            val names = rows.map { it.asPrim()!!.content }.distinct()
            values[key] = JsonArray(names.map { JsonPrimitive(it) }).toString()
            return names
        }
        val musicOn = musicEnabled.value
        return coroutineScope {
            val rssDef = async { siteIds("RssSites") }
            val indexerDef = async { siteIds("IndexerSites") }
            val musicRssDef = async { if (musicOn) siteIds("MusicRssSites") else emptyList() }
            val musicIndexerDef = async { if (musicOn) siteIds("MusicIndexerSites") else emptyList() }
            val policyDef = async { readSubscriptionPolicy() }
            val strategyDef = async {
                val raw = fetchEditableSettingValue("SubscribeSearchStrategy").getOrNull()
                val s = if (raw == JsonNull) "smart" else raw.asPrim()?.takeIf { it.isString && it.content.isNotBlank() }?.content
                if (s != null) values["SubscribeSearchStrategy"] = JsonPrimitive(s).toString()
                s
            }
            val groupsDef = async { fetchSubscriptionRuleOptions() }
            val subscribeDef = async { selection("SubscribeFilterRuleGroups") }
            val bestDef = async { selection("BestVersionFilterRuleGroups") }
            val searchDef = async { selection("SearchFilterRuleGroups") }
            val rss = rssDef.await()
            val indexer = indexerDef.await()
            val musicRss = musicRssDef.await()
            val musicIndexer = musicIndexerDef.await()
            val policy = policyDef.await()
            val strategy = strategyDef.await()
            val groups = groupsDef.await()
            val subscribe = subscribeDef.await()
            val best = bestDef.await()
            val search = searchDef.await()
            values.putAll(policy.values())
            if (!isGlobalSearchSessionCurrent(owner)) return@coroutineScope SubscribeSearchSettingsDto()
            val snapshotValues = values.toMap()
            SubscribeSearchSettingsDto(
                sessionOwner = owner, policy = policy, strategy = strategy,
                rssSiteIds = rss, indexerSiteIds = indexer, musicIndexerSiteIds = musicIndexer,
                musicRssSiteIds = musicRss, filterRuleGroups = groups.orEmpty(),
                subscribeRuleGroups = subscribe, bestVersionRuleGroups = best, searchRuleGroups = search,
                ruleGroupsLoaded = groups != null && listOf("SubscribeFilterRuleGroups", "BestVersionFilterRuleGroups", "SearchFilterRuleGroups").all { it in snapshotValues },
                loadedValues = snapshotValues,
            )
        }
    }

    /** 只写回成功读取且真实修改的字段；逐字段推进成功原值以安全重试剩余草稿。 */
    suspend fun saveSubscribeSearchSettings(settings: SubscribeSearchSettingsDto): SubscribeSearchSettingsSaveResult {
        val saved = settings.loadedValues.toMutableMap()
        val failed = mutableSetOf<String>()
        val env = settings.policy.values()
        val changes = settings.changedValues()
        val owner = settings.sessionOwner
        for ((key, value) in changes) {
            if (owner == null || !isGlobalSearchSessionCurrent(owner)) {
                return SubscribeSearchSettingsSaveResult(SubscribeSearchSettingsDto(), changes.keys)
            }
            if ((key == "MusicIndexerSites" || key == "MusicRssSites") && !musicEnabled.value) continue
            val valid = when (key) {
                "SubscribeSearchStrategy" -> settings.strategy in setOf("smart", "single_page", "full")
                "SUBSCRIBE_MODE" -> settings.policy.mode in setOf("spider", "rss")
                "SUBSCRIBE_SEARCH_INTERVAL", "SUBSCRIBE_RSS_INTERVAL" -> (value.toIntOrNull() ?: 0) > 0
                else -> true
            }
            if (!valid) {
                failed += key
                continue
            }
            // 每个环境字段单独确认，部分失败时无需重放已经生效的设置。
            val path = if (key in env) listOf("system", "env") else listOf("system", "setting", key)
            val body = if (key in env) JsonObject(mapOf(key to json.parseToJsonElement(value))).toString() else value
            val response = authedRequest(path, method = "POST", body = body, expectedSettingsOwner = owner).getOrNull()
            if (!isGlobalSearchSessionCurrent(owner)) return SubscribeSearchSettingsSaveResult(SubscribeSearchSettingsDto(), changes.keys)
            val success = response != null && response.status in 200..299 &&
                runCatching { json.parseToJsonElement(response.body).asObj()?.get("success") }.getOrNull() == JsonPrimitive(true)
            if (success) saved[key] = value else failed += key
        }
        return SubscribeSearchSettingsSaveResult(settings.copy(loadedValues = saved), failed)
    }

    /** 读取自定义识别词列表。 */
    suspend fun fetchCustomWordList(settingKey: String): List<String> {
        val arr = fetchSettingValue(settingKey).asArr() ?: return emptyList()
        return arr.mapNotNull { it.asPrim()?.content?.takeIf { s -> s != "null" } }
    }

    /**
     * 读取结构化剧集识别规则表（`EpisodeFormatRuleTable`）。
     * 完整解析对象数组 `[{name, enabled, order, pattern, min_file_size_mb}]`，并通过 `rawJson` 保留未知扩展键。
     */
    suspend fun fetchEpisodeFormatRules(): List<EpisodeFormatRuleDto> {
        val primary = fetchSettingValue("EpisodeFormatRuleTable")?.asArr()
        val arr = primary ?: run {
            val pubResp = authedRequest(listOf("system", "setting", "public", "EpisodeFormatRuleTable")).getOrNull()
            if (pubResp != null && pubResp.status in 200..299) {
                extractObject(pubResp.body)?.get("value")?.asArr()
            } else {
                null
            }
        } ?: return emptyList()
        return arr.mapIndexedNotNull { idx, elem ->
            val obj = elem.asObj() ?: return@mapIndexedNotNull null
            val minSize = obj["min_file_size_mb"]?.asPrim()?.let { prim ->
                if (prim.content == "null") null else prim.doubleOrNull ?: prim.intOrNull?.toDouble()
            }
            EpisodeFormatRuleDto(
                name = obj.str("name").orEmpty(),
                enabled = obj.bool("enabled") ?: true,
                order = obj.int("order") ?: (idx + 1),
                pattern = obj.str("pattern").orEmpty(),
                minFileSizeMb = minSize,
                rawJson = obj.toString(),
            )
        }.sortedBy { it.order }
    }

    /**
     * 保存结构化剧集识别规则表（`EpisodeFormatRuleTable`）。
     * 保留每条规则原有的未识别扩展字段，杜绝以扁平字符串数组覆盖破坏后端数据结构。
     */
    suspend fun saveEpisodeFormatRules(rules: List<EpisodeFormatRuleDto>): Boolean {
        val payload = JsonArray(
            rules.map { rule ->
                val base = runCatching {
                    if (rule.rawJson.isNotBlank()) json.parseToJsonElement(rule.rawJson).asObj() else null
                }.getOrNull()?.toMutableMap() ?: linkedMapOf()
                base["name"] = JsonPrimitive(rule.name.trim())
                base["enabled"] = JsonPrimitive(rule.enabled)
                base["order"] = JsonPrimitive(rule.order)
                base["pattern"] = JsonPrimitive(rule.pattern.trim())
                val minSize = rule.minFileSizeMb
                if (minSize != null) {
                    val asLong = minSize.toLong()
                    base["min_file_size_mb"] = if (asLong.toDouble() == minSize) {
                        JsonPrimitive(asLong)
                    } else {
                        JsonPrimitive(minSize)
                    }
                } else {
                    base.remove("min_file_size_mb")
                }
                JsonObject(base)
            },
        ).toString()
        return saveSettingValue("EpisodeFormatRuleTable", payload)
    }

    // ==================== 工作流 / 插件 / 消息 / Agent ====================

    /** 解析列表或完整详情，保留页面未编辑的原始定义字段。 */
    private fun parseWorkflowObject(obj: JsonObject): WorkflowItemDto? {
        val name = obj.str("name") ?: return null
        val actions = obj["actions"].asArr()?.mapIndexedNotNull { idx, a ->
            val ao = a.asObj() ?: return@mapIndexedNotNull null
            val pos = ao["position"].asObj()
            val dataObj = ao["data"].asObj()
            WorkflowActionDto(
                id = ao.str("id") ?: "act-$idx",
                type = ao.str("type") ?: "Action",
                name = ao.str("name") ?: "动作节点",
                description = ao.str("description") ?: "",
                x = pos?.dbl("x")?.toFloat() ?: (idx * 240f + 40f),
                y = pos?.dbl("y")?.toFloat() ?: (idx * 120f + 60f),
                paramCount = dataObj?.size ?: 0,
                dataJson = dataObj?.toString() ?: "{}",
                timeout = ao.int("timeout"),
                failPolicy = ao.str("fail_policy"),
                rawJson = ao.toString(),
            )
        } ?: emptyList()
        val flows = obj["flows"].asArr()?.mapIndexedNotNull { idx, f ->
            val fo = f.asObj() ?: return@mapIndexedNotNull null
            val src = fo.str("source") ?: return@mapIndexedNotNull null
            val dst = fo.str("target") ?: return@mapIndexedNotNull null
            WorkflowFlowEdgeDto(
                id = fo.str("id") ?: "edge-$src-$dst-$idx",
                source = src,
                target = dst,
                animated = fo.bool("animated") ?: true,
                condition = fo.str("condition"),
                rawJson = fo.toString(),
            )
        } ?: emptyList()
        return WorkflowItemDto(
            id = obj.int("id") ?: 0,
            definitionRevision = obj.int("definition_revision")?.takeIf { it >= 0 },
            name = name,
            description = obj.str("description") ?: "",
            timer = obj.str("timer") ?: "",
            triggerType = obj.str("trigger_type") ?: if ((obj.str("event_type") ?: "").isNotBlank()) "event" else "timer",
            eventType = obj.str("event_type") ?: "",
            state = obj.str("state") ?: "P",
            result = obj.str("result") ?: "",
            runCount = obj.int("run_count") ?: 0,
            actions = actions,
            flows = flows,
            rawJson = obj.toString(),
        )
    }

    /** 只覆盖界面可编辑字段，完整保留详情中的其他定义和节点策略。 */
    private fun serializeWorkflowBody(workflow: WorkflowItemDto): String {
        val originalObject = runCatching { json.parseToJsonElement(workflow.rawJson).asObj() }.getOrNull()
        val original = originalObject?.let(::parseWorkflowObject)
        val runtimeKeys = setOf(
            "state",
            "result",
            "run_count",
            "current_action",
            "context",
            "execution_state",
            "add_time",
            "last_time",
            // definition_revision 是响应字段；PUT 只携带 expected_definition_revision。
            "definition_revision",
            "expected_definition_revision",
        )
        val actionsArr = JsonArray(
            workflow.actions.map { act ->
                val source = runCatching { json.parseToJsonElement(act.rawJson).asObj() }.getOrNull()
                val previous = original?.actions?.firstOrNull { it.id == source?.str("id") }
                val previousObject = previous?.let { runCatching { json.parseToJsonElement(it.rawJson).asObj() }.getOrNull() } ?: source
                val dataObj = runCatching {
                    json.parseToJsonElement(act.dataJson.ifBlank { "{}" }).asObj()
                }.getOrNull() ?: JsonObject(emptyMap())
                buildMap<String, JsonElement> {
                    putAll(previousObject.orEmpty())
                    if (previous == null || act.id != previous.id) put("id", JsonPrimitive(act.id))
                    if (previous == null || act.type != previous.type) put("type", JsonPrimitive(act.type))
                    if (previous == null || act.name != previous.name) put("name", JsonPrimitive(act.name))
                    if (previous == null || act.description != previous.description) put("description", JsonPrimitive(act.description))
                    if (previous == null || act.x != previous.x || act.y != previous.y) {
                        put("position", JsonObject(buildMap {
                            putAll(previousObject?.get("position").asObj().orEmpty())
                            if (previous == null || previousObject?.get("position").asObj() == null || act.x != previous.x) put("x", JsonPrimitive(act.x.toDouble()))
                            if (previous == null || previousObject?.get("position").asObj() == null || act.y != previous.y) put("y", JsonPrimitive(act.y.toDouble()))
                        }))
                    }
                    if (previous == null || act.dataJson != previous.dataJson) put("data", dataObj)
                    if (previous == null || act.timeout != previous.timeout) put("timeout", act.timeout?.let(::JsonPrimitive) ?: JsonNull)
                    if (previous == null || act.failPolicy != previous.failPolicy) put("fail_policy", act.failPolicy?.let(::JsonPrimitive) ?: JsonNull)
                }.let(::JsonObject)
            },
        )
        val flowsArr = JsonArray(
            workflow.flows.map { edge ->
                val source = runCatching { json.parseToJsonElement(edge.rawJson).asObj() }.getOrNull()
                val previous = original?.flows?.firstOrNull { it.rawJson == edge.rawJson || it.id == source?.str("id") }
                val previousObject = previous?.let { runCatching { json.parseToJsonElement(it.rawJson).asObj() }.getOrNull() } ?: source
                buildMap<String, JsonElement> {
                    putAll(previousObject.orEmpty())
                    if (previous == null || edge.id != previous.id) put("id", JsonPrimitive(edge.id.ifBlank { "edge_${edge.source}_${edge.target}" }))
                    if (previous == null || edge.source != previous.source) put("source", JsonPrimitive(edge.source))
                    if (previous == null || edge.target != previous.target) put("target", JsonPrimitive(edge.target))
                    if (previous == null || edge.animated != previous.animated) put("animated", JsonPrimitive(edge.animated))
                    if (previous == null || edge.condition != previous.condition) put("condition", edge.condition?.let(::JsonPrimitive) ?: JsonNull)
                }.let(::JsonObject)
            },
        )
        return buildMap<String, JsonElement> {
            putAll(originalObject?.filterKeys { it !in runtimeKeys }.orEmpty())
            if (workflow.id > 0) put("id", JsonPrimitive(workflow.id))
            if (original == null || workflow.name != original.name) put("name", JsonPrimitive(workflow.name.trim()))
            if (original == null || workflow.description != original.description) put("description", JsonPrimitive(workflow.description.trim()))
            if (original == null || workflow.timer != original.timer) put("timer", JsonPrimitive(workflow.timer.trim()))
            if (original == null || workflow.triggerType != original.triggerType) put("trigger_type", JsonPrimitive(workflow.triggerType.ifBlank { "timer" }))
            if (original == null || workflow.eventType != original.eventType) put("event_type", JsonPrimitive(workflow.eventType.trim()))
            workflow.definitionRevision?.let { put("expected_definition_revision", JsonPrimitive(it)) }
            if (original == null || workflow.actions != original.actions) put("actions", actionsArr)
            if (original == null || workflow.flows != original.flows) put("flows", flowsArr)
        }.let(::JsonObject).toString()
    }

    /** 列表读取失败明确返回错误，不以空列表伪装成功。 */
    suspend fun fetchWorkflows(): Result<List<WorkflowItemDto>> {
        val root = readEditableResource(listOf("workflow"), trailingSlash = true).getOrElse { return Result.failure(it) }
        val rows = root.asArr() ?: root.asObj()?.get("items").asArr() ?: root.asObj()?.get("list").asArr()
            ?: return Result.failure(IllegalStateException("工作流列表格式错误，请重试"))
        val workflows = rows.map { it.asObj()?.let(::parseWorkflowObject) }
        if (workflows.any { it == null }) return Result.failure(IllegalStateException("工作流列表不完整，请重试"))
        return Result.success(workflows.filterNotNull())
    }

    /** 已知可空文本字段必须保持 JSON 字符串类型，不能把数值或布尔值转成文本再写回。 */
    private fun JsonObject.validOptionalText(vararg fields: String): Boolean = fields.all { field ->
        val value = this[field]
        value == null || value == JsonNull || value.asPrim()?.isString == true
    }

    /** 校验可空对象字段，同时保留合法 null 与未来扩展内容。 */
    private fun JsonObject.validOptionalObject(vararg fields: String): Boolean = fields.all { field ->
        val value = this[field]
        value == null || value == JsonNull || value is JsonObject
    }

    /** 工作流数值只能来自有限 JSON 数字；坐标还须能安全用于 Float 画布。 */
    private fun JsonObject.validOptionalNumber(field: String, integer: Boolean = false, canvas: Boolean = false): Boolean {
        val value = this[field]
        if (value == null || value == JsonNull) return true
        val number = value.asPrim()?.takeUnless { it.isString } ?: return false
        return if (integer) number.intOrNull != null else {
            val double = number.doubleOrNull ?: return false
            double.isFinite() && (!canvas || double.toFloat().isFinite())
        }
    }

    /** 取得完整且可编辑的工作流详情；坏类型、重复身份及悬空连线均不可归一化后整体覆盖。 */
    suspend fun fetchWorkflowDetail(workflowId: Int): Result<WorkflowItemDto> {
        val root = readEditableResource(listOf("workflow", workflowId.toString())).getOrElse { return Result.failure(it) }
        val obj = root.asObj() ?: return Result.failure(IllegalStateException("工作流详情格式错误，请重试"))
        val actions = if (obj["actions"] == JsonNull) JsonArray(emptyList()) else obj["actions"].asArr()
        val flows = if (obj["flows"] == JsonNull) JsonArray(emptyList()) else obj["flows"].asArr()
        val actionsValid = actions != null && actions.all { node ->
            val item = node.asObj()
            item != null && item["id"].asPrim()?.takeIf { it.isString }?.content?.isNotBlank() == true &&
                item["type"].asPrim()?.takeIf { it.isString }?.content?.isNotBlank() == true &&
                item.validOptionalText("name", "description", "join_policy", "fail_policy", "branch_policy", "concurrency_key") &&
                item.validOptionalObject("data", "position", "outputs", "retry") && item.validOptionalNumber("timeout", integer = true) &&
                (item["inputs"] == null || item["inputs"] == JsonNull || item["inputs"].asArr()?.all { it.asPrim()?.isString == true } == true) &&
                (item["position"].asObj()?.let { it.validOptionalNumber("x", canvas = true) && it.validOptionalNumber("y", canvas = true) } != false) &&
                (item["retry"].asObj()?.let { it.validOptionalNumber("max_attempts", integer = true) && it.validOptionalNumber("interval") && it.validOptionalNumber("backoff") } != false)
        }
        val nodeIds = actions?.mapNotNull { it.asObj()?.get("id").asPrim()?.content }.orEmpty()
        val flowsValid = flows != null && flows.all { edge ->
            val item = edge.asObj()
            item != null && item.validOptionalText("id", "source", "target", "condition", "join_policy", "branch_policy") &&
                item.str("source") in nodeIds && item.str("target") in nodeIds && item.validOptionalObject("data") &&
                (item["id"] == null || item["id"] == JsonNull || item.str("id")?.isNotBlank() == true) &&
                (item["animated"] == null || item["animated"] == JsonNull || item["animated"] == JsonPrimitive(true) || item["animated"] == JsonPrimitive(false))
        }
        val edgeIds = flows?.mapNotNull { it.asObj()?.str("id") }.orEmpty()
        val knownFieldsValid = obj["id"].asPrim()?.takeUnless { it.isString }?.intOrNull == workflowId &&
            obj["name"].asPrim()?.isString == true && obj.validOptionalText("description", "timer", "trigger_type", "event_type") &&
            obj.validOptionalObject("event_conditions", "execution_config") &&
            obj.validOptionalNumber("definition_revision", integer = true) && (obj.int("definition_revision") ?: 0) >= 0 &&
            (obj["execution_config"].asObj()?.validOptionalNumber("max_workers", integer = true) != false)
        val parsed = parseWorkflowObject(obj)
        if (!actionsValid || !flowsValid || !knownFieldsValid || nodeIds.toSet().size != nodeIds.size ||
            edgeIds.toSet().size != edgeIds.size || parsed == null || parsed.name.isBlank()) {
            return Result.failure(IllegalStateException("工作流详情不完整，请重试"))
        }
        return Result.success(parsed.copy(definitionLoaded = true))
    }

    /** 动作目录读取失败保留错误，禁止将缺失目录解释成没有可用动作。 */
    suspend fun fetchWorkflowActionCatalog(): Result<List<WorkflowActionCatalogDto>> {
        val root = readEditableResource(listOf("workflow", "actions")).getOrElse { return Result.failure(it) }
        val rows = root.asArr() ?: root.asObj()?.get("actions").asArr()
            ?: return Result.failure(IllegalStateException("动作目录格式错误，请重试"))
        val catalog = rows.map { element ->
            val obj = element.asObj() ?: return Result.failure(IllegalStateException("动作目录不完整，请重试"))
            val type = obj.str("type")?.takeIf { it.isNotBlank() } ?: return Result.failure(IllegalStateException("动作目录不完整，请重试"))
            if (obj["data"] != null && obj["data"] != JsonNull && obj["data"] !is JsonObject) return Result.failure(IllegalStateException("动作参数格式错误，请重试"))
            WorkflowActionCatalogDto(type, obj.str("name") ?: type, obj.str("description") ?: "", obj["data"].asObj()?.toString() ?: "{}")
        }
        return Result.success(catalog)
    }

    /** 新增工作流（`POST /api/v1/workflow/`，与 iOS `NativeWorkflowsPage` 一致）。 */
    suspend fun createWorkflow(
        name: String,
        description: String,
        triggerType: String,
        timer: String,
        eventType: String,
    ): Pair<Boolean, String> {
        val body = JsonObject(
            mapOf(
                "name" to JsonPrimitive(name.trim()),
                "description" to JsonPrimitive(description.trim()),
                "trigger_type" to JsonPrimitive(triggerType.ifBlank { "timer" }),
                "timer" to JsonPrimitive(if (triggerType == "timer") timer.trim() else ""),
                "event_type" to JsonPrimitive(if (triggerType == "event") eventType.trim() else ""),
                "state" to JsonPrimitive("W"),
                "actions" to JsonArray(emptyList()),
                "flows" to JsonArray(emptyList()),
            ),
        ).toString()
        val resp = authedRequest(
            segments = listOf("workflow"),
            method = "POST",
            body = body,
            trailingSlash = true,
        ).getOrNull() ?: return false to "请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = resp.status in 200..299 && obj?.get("success") == JsonPrimitive(true)
        return ok to (obj?.str("message") ?: if (ok) "已创建工作流「${name.trim()}」" else "创建失败（HTTP ${resp.status}）")
    }

    /** 比较可编辑定义，排除运行状态、次数和执行时间，避免运行态变化造成假冲突。 */
    private fun workflowDefinition(workflow: WorkflowItemDto): JsonObject {
        val runtimeKeys = setOf(
            "state",
            "result",
            "run_count",
            "current_action",
            "context",
            "execution_state",
            "add_time",
            "last_time",
            "definition_revision",
            "expected_definition_revision",
        )
        return JsonObject(json.parseToJsonElement(serializeWorkflowBody(workflow)).asObj()!!.filterKeys { it !in runtimeKeys })
    }

    /** 保存前复读完整详情并携带定义版本，服务端 CAS 负责阻止 GET 到 PUT 间的丢更新。 */
    suspend fun updateWorkflow(workflow: WorkflowItemDto, baseline: WorkflowItemDto): WorkflowUpdateResult {
        if (!baseline.definitionLoaded || workflow.id != baseline.id || workflow.id <= 0) return WorkflowUpdateResult(false, "请先成功加载完整工作流详情")
        val expectedRevision = baseline.definitionRevision
            ?: return WorkflowUpdateResult(false, "工作流详情缺少版本信息，草稿已保留；请升级后端后重试")
        val latest = fetchWorkflowDetail(workflow.id).getOrElse { return WorkflowUpdateResult(false, "无法确认最新工作流，草稿已保留，请重试") }
        if (latest.definitionRevision == null) return WorkflowUpdateResult(false, "后端暂不支持工作流版本保护，请升级后端后重试；草稿已保留")
        if (latest.definitionRevision != expectedRevision || workflowDefinition(latest) != workflowDefinition(baseline)) {
            return WorkflowUpdateResult(false, "工作流已被其他操作修改，草稿已保留，请重新打开后核对")
        }
        if (workflowDefinition(workflow) == workflowDefinition(baseline)) return WorkflowUpdateResult(true, "没有需要保存的修改", expectedRevision)
        val body = serializeWorkflowBody(workflow.copy(definitionRevision = expectedRevision, rawJson = latest.rawJson))
        val resp = authedRequest(listOf("workflow", workflow.id.toString()), method = "PUT", body = body)
            .getOrNull() ?: return WorkflowUpdateResult(false, "请求失败，草稿已保留")
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        if (resp.status == 409) return WorkflowUpdateResult(false, "工作流已被其他操作修改，草稿已保留，请重新打开后核对")
        val ok = resp.status in 200..299 && obj?.get("success") == JsonPrimitive(true)
        return WorkflowUpdateResult(
            ok,
            obj?.str("message") ?: if (ok) "已保存工作流「${workflow.name.trim()}」" else "保存失败（HTTP ${resp.status}），草稿已保留",
            if (ok) expectedRevision + 1 else null,
        )
    }

    /** 社区工作流读取失败显式返回错误，保留原有列表供重试。 */
    suspend fun fetchWorkflowShares(page: Int = 1): Result<List<WorkflowShareDto>> =
        fetchWorkflowSharePage(page, 20, "").map { it.items }

    /** 绑定当前登录会话，按服务端名称与页码读取社区工作流。 */
    suspend fun fetchWorkflowSharePage(
        page: Int,
        count: Int,
        name: String,
        owner: SessionState.Authenticated? = null,
    ): Result<WorkflowSharePageDto> {
        val query = buildList {
            add("page" to page.toString())
            add("count" to count.toString())
            name.trim().takeIf { it.isNotEmpty() }?.let { add("name" to it) }
        }
        val root = readEditableResource(listOf("workflow", "shares"), query = query, expectedSession = owner)
            .getOrElse { return Result.failure(it) }
        val rows = root.asArr() ?: root.asObj()?.get("items").asArr() ?: root.asObj()?.get("list").asArr()
            ?: return Result.failure(IllegalStateException("社区工作流列表格式错误，请重试"))
        val items = rows.mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            WorkflowShareDto(
                id = obj.int("id") ?: 0,
                name = obj.str("name") ?: obj.str("share_title") ?: return@mapNotNull null,
                description = obj.str("description") ?: "",
                shareTitle = obj.str("share_title") ?: obj.str("name") ?: "",
                shareComment = obj.str("share_comment") ?: "",
                shareUser = obj.str("share_user") ?: "",
                count = obj.int("count") ?: 0,
                date = obj.str("date") ?: "",
                rawJson = obj.toString(),
            )
        }
        return Result.success(WorkflowSharePageDto(items, hasMore = rows.size >= count))
    }

    /** 立即执行指定工作流（`POST /api/v1/workflow/{id}/run?from_begin=...`）。 */
    suspend fun runWorkflow(workflowId: Int, fromBegin: Boolean = true): Pair<Boolean, String> {
        val resp = authedRequest(
            segments = listOf("workflow", workflowId.toString(), "run"),
            method = "POST",
            query = listOf("from_begin" to fromBegin.toString()),
        ).getOrNull() ?: return false to "请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        val fallback = if (fromBegin) "已开始从头执行工作流" else "已开始继续执行工作流"
        return ok to (obj?.str("message") ?: if (ok) fallback else "触发失败（HTTP ${resp.status}）")
    }

    /** 重置指定工作流执行状态（`POST /api/v1/workflow/{id}/reset`）。 */
    suspend fun resetWorkflow(workflowId: Int): Pair<Boolean, String> {
        val resp = authedRequest(listOf("workflow", workflowId.toString(), "reset"), method = "POST").getOrNull()
            ?: return false to "请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        return ok to (obj?.str("message") ?: if (ok) "工作流状态已重置" else "重置失败（HTTP ${resp.status}）")
    }

    /** 分享工作流到社区广场（`POST /api/v1/workflow/share`）。 */
    suspend fun shareWorkflow(workflow: WorkflowItemDto): Pair<Boolean, String> {
        val body = JsonObject(
            mapOf(
                "workflow_id" to JsonPrimitive(workflow.id),
                "share_title" to JsonPrimitive(workflow.name),
                "share_comment" to JsonPrimitive(workflow.description),
            ),
        ).toString()
        val resp = authedRequest(
            segments = listOf("workflow", "share"),
            method = "POST",
            body = body,
        ).getOrNull() ?: return false to "请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        return ok to (obj?.str("message") ?: if (ok) "已分享工作流「${workflow.name}」到社区" else "分享失败（HTTP ${resp.status}）")
    }

    /** 启用指定工作流调度（`POST /api/v1/workflow/{id}/start`）。 */
    suspend fun startWorkflow(workflowId: Int): Pair<Boolean, String> {
        val resp = authedRequest(listOf("workflow", workflowId.toString(), "start"), method = "POST").getOrNull()
            ?: return false to "请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        return ok to (obj?.str("message") ?: if (ok) "工作流已启用" else "启用失败（HTTP ${resp.status}）")
    }

    /** 暂停指定工作流调度（`POST /api/v1/workflow/{id}/pause`）。 */
    suspend fun pauseWorkflow(workflowId: Int): Pair<Boolean, String> {
        val resp = authedRequest(listOf("workflow", workflowId.toString(), "pause"), method = "POST").getOrNull()
            ?: return false to "请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        return ok to (obj?.str("message") ?: if (ok) "工作流已暂停" else "暂停失败（HTTP ${resp.status}）")
    }

    /** 删除指定工作流（`DELETE /api/v1/workflow/{id}`）。 */
    suspend fun deleteWorkflow(workflowId: Int): Pair<Boolean, String> {
        val resp = authedRequest(listOf("workflow", workflowId.toString()), method = "DELETE").getOrNull()
            ?: return false to "删除请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        return ok to (obj?.str("message") ?: if (ok) "工作流已删除" else "删除失败（HTTP ${resp.status}）")
    }

    /** 复用社区分享工作流（`POST /api/v1/workflow/fork`）。 */
    suspend fun forkWorkflowShare(
        share: WorkflowShareDto,
        owner: SessionState.Authenticated? = null,
    ): Pair<Boolean, String> {
        val bodyJson = share.rawJson.takeIf { it.isNotBlank() } ?: JsonObject(
            mapOf(
                "id" to JsonPrimitive(share.id),
                "name" to JsonPrimitive(share.name),
                "description" to JsonPrimitive(share.description),
                "share_title" to JsonPrimitive(share.shareTitle),
                "share_comment" to JsonPrimitive(share.shareComment),
                "share_user" to JsonPrimitive(share.shareUser),
            ),
        ).toString()
        val resp = authedRequest(
            segments = listOf("workflow", "fork"),
            method = "POST",
            body = bodyJson,
            expectedSession = owner,
        ).getOrNull() ?: return false to "网络请求失败"
        val obj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val ok = obj?.bool("success") ?: (resp.status in 200..299)
        return ok to (obj?.str("message") ?: if (ok) "已复用工作流「${share.shareTitle.ifBlank { share.name }}」" else "复用失败（HTTP ${resp.status}）")
    }

    /** 查询运行时安全命令、动作及服务；pluginId 是运行实例 ID。 */
    suspend fun fetchPluginRuntimeCapabilities(pluginId: String): Result<PluginRuntimeCapabilitiesDto> =
        PluginMenuApi(this).capabilities(pluginId)

    /** 只读键名、类型与大小摘要，绝不请求或返回持久化原值。 */
    suspend fun fetchPluginDataSummary(pluginId: String): Result<PluginDataSummaryDto> =
        PluginMenuApi(this).summary(pluginId)

    /** 查询源插件全部在册实例，日志等级接口为权威清单，已装列表只补展示字段。 */
    suspend fun fetchPluginInstanceOverview(pluginId: String): Result<PluginInstanceOverviewDto> =
        PluginMenuApi(this).overview(pluginId)

    /** 设置或清除默认调用目标；pluginId 必须是源插件而非分身 ID。 */
    suspend fun setPluginDefaultInstance(pluginId: String, instanceId: String, isDefault: Boolean = true): Result<Unit> =
        PluginMenuApi(this).defaultInstance(pluginId, instanceId, isDefault)

    /** 启停运行实例并保留配置，与卸载或删除数据不同。 */
    suspend fun setPluginInstanceEnabled(instanceId: String, enabled: Boolean): Result<Unit> =
        PluginMenuApi(this).enabled(instanceId, enabled)

    /** 设置日志等级覆盖，level=null 清除覆盖；失效时间必须含时区，null 表示不过期。 */
    suspend fun setPluginInstanceLogLevel(
        pluginId: String, instanceId: String, level: String?, expiresAt: String? = null,
    ): Result<Unit> = PluginMenuApi(this).logLevel(pluginId, instanceId, level, expiresAt)

    /** 查询源插件的全部可恢复停用分身；不发送分页参数。 */
    suspend fun fetchPluginRestorableInstances(pluginId: String): Result<List<PluginRestorableInstanceDto>> =
        PluginMenuApi(this).restorable(pluginId)

    /** 从源插件创建或恢复分身；部分成功会返回实例 ID，调用方不得提示再次创建。 */
    suspend fun clonePlugin(pluginId: String, request: PluginCloneRequestDto): Result<PluginCloneOutcomeDto> =
        PluginMenuApi(this).clone(pluginId, request)

    /** 读取实例历史详情；文档按可信源插件 ID 探测，市场未安装插件跳过 history。 */
    suspend fun fetchPluginAbout(
        pluginId: String, repoUrl: String = "", installed: Boolean = true, sourcePluginId: String = pluginId,
    ): Result<PluginAboutDto> = PluginMenuApi(this).about(pluginId, repoUrl, installed, sourcePluginId)

    /** 只读插件发布记录，不改变既有安装版本或来源语义。 */
    suspend fun fetchPluginReleases(
        pluginId: String, repoUrl: String = "", force: Boolean = false,
    ): Result<PluginReleasesDto> = PluginMenuApi(this).releases(pluginId, repoUrl, force)

    /** 查询物理源插件的可信身份与来源候选，不从卡片 repoUrl 推断绑定状态。 */
    suspend fun fetchPluginSourceOptions(pluginId: String, force: Boolean = false): Result<PluginSourceOptionsDto> =
        PluginMenuApi(this).sourceOptions(pluginId, force)

    /** 为未绑定插件明确选择在线仓库并安装其当前版本。 */
    suspend fun bindPluginSource(pluginId: String, repoUrl: String): Result<PluginSourceInstallOutcomeDto> =
        PluginMenuApi(this).sourceInstall(pluginId, repoUrl, expectedRevision = null)

    /** 更换在线仓库并安装其当前版本；revision 必须来自用户确认时的来源快照。 */
    suspend fun changePluginSource(pluginId: String, repoUrl: String, expectedRevision: Long): Result<PluginSourceInstallOutcomeDto> =
        PluginMenuApi(this).sourceInstall(pluginId, repoUrl, expectedRevision)

    /** 当前认证代次的插件变更保留旧列表供失败回退，并通知插件中心强刷。 */
    internal fun invalidatePluginMenuCaches(expectedSession: SessionState.Authenticated): Boolean = synchronized(sessionLock) {
        if (_session.value !== expectedSession) return@synchronized false
        cachedMarketPlugins = null
        invalidateInstalledPluginListForAuthLocked(expectedSession)
    }

    /** 兼容预期非空返回值的插件列表调用方。 */
    suspend fun fetchPlugins(installedOnly: Boolean, forceRefresh: Boolean = false): List<PluginItemDto> =
        fetchPluginsOrNull(installedOnly = installedOnly, forceRefresh = forceRefresh).orEmpty()

    /** 查询已安装或市场插件列表；失败返回 null，旧数据不被伪装成空成功结果。 */
    suspend fun fetchPluginsOrNull(installedOnly: Boolean, forceRefresh: Boolean = false): List<PluginItemDto>? =
        fetchPluginsInternal(installedOnly, forceRefresh, forceMarket = false)

    /** 兼容旧版服务端的插件列表读取；仅市场强制刷新透传旧接口支持的 force 参数。 */
    private suspend fun fetchPluginsInternal(
        installedOnly: Boolean,
        forceRefresh: Boolean,
        forceMarket: Boolean,
    ): List<PluginItemDto>? {
        val expectedSession = capturePluginFormSession() ?: return null
        val auth = synchronized(sessionLock) { pluginFormAuth(expectedSession) } ?: return null
        val installedReadTicket = if (installedOnly) {
            var cachedSnapshot: List<PluginItemDto>? = null
            val ticket = synchronized(sessionLock) {
                if (pluginFormAuth(expectedSession) == null) return@synchronized null
                val session = expectedSession
                val current = _pluginInstalledListSync.value?.takeIf { it.session == session }
                    ?: PluginInstalledListSyncState(session, snapshot = cachedInstalledPlugins).also { _pluginInstalledListSync.value = it }
                val snapshot = cachedInstalledPlugins
                if (!forceRefresh && !current.isPending && snapshot != null) {
                    cachedSnapshot = snapshot
                    return@synchronized null
                }
                beginInstalledPluginListReadLocked(session)
            }
            if (cachedSnapshot != null) return cachedSnapshot
            ticket ?: return null
        } else {
            if (!forceRefresh) {
                val cached = synchronized(sessionLock) {
                    if (pluginFormAuth(expectedSession) != null) cachedMarketPlugins else null
                }
                if (cached != null) return cached
            }
            null
        }
        /** 固定插件会话执行列表请求，过期后忽略其结果。 */
        suspend fun pluginRequest(
            segments: List<String>,
            query: List<Pair<String, String>> = emptyList(),
            trailingSlash: Boolean = false,
            timeoutSeconds: Long? = null,
        ): NativeHttpResponse? {
            return try {
                currentCoroutineContext().ensureActive()
                if (!isPluginFormSessionCurrent(expectedSession)) return null
                val response = authedRequest(
                    segments,
                    query = query,
                    trailingSlash = trailingSlash,
                    expectedSession = auth,
                    cancellable = true,
                    readTimeoutSeconds = timeoutSeconds,
                    callTimeoutSeconds = timeoutSeconds,
                ).getOrThrow()
                currentCoroutineContext().ensureActive()
                response.takeIf { isPluginFormSessionCurrent(expectedSession) }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                null
            }
        }
        val state = if (installedOnly) "installed" else "market"
        val (resp, remotesResp, statsAndRatings) = coroutineScope {
            val listDeferred = async {
                pluginRequest(
                    segments = listOf("plugin"),
                    query = buildList {
                        add("state" to state)
                        if (!installedOnly && forceMarket) add("force" to "true")
                    },
                    trailingSlash = true,
                    timeoutSeconds = if (!installedOnly && forceMarket) 300L else null,
                )
            }
            val remotesDeferred = async {
                if (installedOnly) {
                    pluginRequest(
                        segments = listOf("plugin", "remotes"),
                        query = listOf("token" to "moviepilot"),
                    )
                } else {
                    null
                }
            }
            // 已安装与市场页统一拉取安装量统计与评分快照，对齐 Web `PluginCardListView.vue`。
            val statsDeferred = async {
                pluginRequest(segments = listOf("plugin", "statistic"))
            }
            val ratingsDeferred = async {
                pluginRequest(segments = listOf("plugin", "rating"))
            }
            Triple(listDeferred.await(), remotesDeferred.await(), statsDeferred.await() to ratingsDeferred.await())
        }
        currentCoroutineContext().ensureActive()
        if (!isPluginFormSessionCurrent(expectedSession) || resp == null || resp.status !in 200..299) {
            return null
        }
        // 列表契约为裸数组；业务失败 envelope 或错误 JSON 不可被当成空成功列表。
        val statsResp = statsAndRatings.first
        val ratingsResp = statsAndRatings.second
        val parsed = parseOnDefault {
            val pluginRows = try {
                PluginMenuProtocol.checked(resp.status, resp.body, envelope = false) as? JsonArray
            } catch (_: PluginApiException) { null } ?: return@parseOnDefault null
            val remoteVueIds = if (remotesResp != null) {
                extractArray(remotesResp.body).flatMap { rem ->
                    val remObj = rem.asObj() ?: return@flatMap emptyList()
                    listOfNotNull(
                        remObj.str("id")?.lowercase(),
                        remObj.str("source_plugin_id")?.lowercase(),
                    )
                }.toSet()
            } else {
                emptySet()
            }
            val statsMap: Map<String, Int> = if (statsResp != null && statsResp.status in 200..299) {
                extractObject(statsResp.body)?.entries?.mapNotNull { (k, v) ->
                    val cnt = v.asPrim()?.intOrNull ?: return@mapNotNull null
                    k.lowercase() to cnt
                }?.toMap().orEmpty()
            } else {
                emptyMap()
            }
            val ratingsMap: Map<String, Pair<Double, Int>> = if (ratingsResp != null && ratingsResp.status in 200..299) {
                extractObject(ratingsResp.body)?.entries?.mapNotNull { (k, v) ->
                    val obj = v.asObj() ?: return@mapNotNull null
                    val avg = obj.dbl("average_rating") ?: 0.0
                    val count = obj.int("rating_count") ?: 0
                    if (avg <= 0.0 && count <= 0) return@mapNotNull null
                    k.lowercase() to (avg to count)
                }?.toMap().orEmpty()
            } else {
                emptyMap()
            }
            parsePluginRows(pluginRows, installedOnly, remoteVueIds, statsMap, ratingsMap)
        } ?: return null
        return synchronized(sessionLock) {
            if (pluginFormAuth(expectedSession) == null) return@synchronized null
            if (installedOnly) {
                val ticket = installedReadTicket ?: return@synchronized null
                if (!completeInstalledPluginListReadLocked(ticket, parsed)) return@synchronized null
            } else {
                cachedMarketPlugins = parsed
            }
            parsed
        }
    }

    /** 复用完整插件协议，分页卡片直接使用本页随附的统计与评分。 */
    private fun parsePluginRows(
        pluginRows: JsonArray, installedOnly: Boolean = false, remoteVueIds: Set<String> = emptySet(),
        statsMap: Map<String, Int> = emptyMap(), ratingsMap: Map<String, Pair<Double, Int>> = emptyMap(),
    ): List<PluginItemDto> = pluginRows.mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val id = obj.str("id") ?: return@mapNotNull null
                val rawSourceId = obj.str("source_plugin_id")
                    ?.trim()
                    ?.takeIf { it.isNotBlank() && !it.equals("none", ignoreCase = true) && !it.equals("null", ignoreCase = true) }
                    .orEmpty()
                val sourceId = rawSourceId.takeIf { it.isNotBlank() }?.lowercase()
                val rawRenderMode = obj.str("render_mode")
                val resolvedRenderMode = if (
                    rawRenderMode.equals("vue", ignoreCase = true) ||
                    id.lowercase() in remoteVueIds ||
                    (sourceId != null && sourceId in remoteVueIds)
                ) {
                    "vue"
                } else {
                    rawRenderMode ?: "vuetify"
                }
                val labelRaw = obj.str("plugin_label").orEmpty()
                val labels = labelRaw.split(",", "，", " ").map { it.trim() }.filter { it.isNotBlank() }
                val rawDownloads = obj.int("install_count") ?: 0
                val mergedDownloads = maxOf(
                    rawDownloads,
                    statsMap[id.lowercase()] ?: 0,
                    sourceId?.let { statsMap[it] } ?: 0,
                )
                val mergedRatingEntry = ratingsMap[id.lowercase()] ?: sourceId?.let { ratingsMap[it] }
                val rawAvg = obj.dbl("average_rating")?.takeIf { it > 0.0 }
                val rawRatingCount = obj.int("rating_count") ?: 0
                PluginItemDto(
                    id = id,
                    name = obj.str("plugin_name") ?: id,
                    desc = obj.str("plugin_desc") ?: "",
                    version = obj.str("plugin_version") ?: "1.0.0",
                    author = obj.str("plugin_author") ?: "",
                    icon = resolvePluginIconUrl(obj.str("plugin_icon")),
                    color = obj.str("plugin_color"),
                    labels = labels,
                    installed = obj.bool("installed") ?: installedOnly,
                    state = obj.bool("state") ?: false,
                    hasPage = obj.bool("has_page") ?: false,
                    hasUpdate = obj.bool("has_update") ?: false,
                    renderMode = resolvedRenderMode,
                    repoUrl = obj.str("repo_url").orEmpty(),
                    sourcePluginId = rawSourceId,
                    installCount = mergedDownloads,
                    addTime = obj.int("add_time") ?: 0,
                    averageRating = rawAvg ?: mergedRatingEntry?.first ?: 0.0,
                    ratingCount = maxOf(rawRatingCount, mergedRatingEntry?.second ?: 0),
                    authorUrl = PluginMenuProtocol.safeUrl(obj.str("author_url")),
                    readmeUrl = PluginMenuProtocol.safeUrl(obj.str("plugin_readme")),
                    runtimeState = obj.str("runtime_status"),
                    runtimeMessage = obj.str("runtime_message"),
                    isInstance = obj.bool("is_instance") ?: false,
                    instanceMode = obj.str("instance_mode"),
                    isDefaultTarget = obj.bool("is_default_target") ?: false,
                    isEnabled = obj.bool("is_enabled") ?: true,
                    logLevelEffective = obj.str("log_level_effective"),
                    releaseSupported = obj.bool("release") ?: false,
                )
            }.distinctBy { it.id }

    /** 上游同步只在首屏发送 force，慢速仓库沿用原有的五分钟等待上限。 */
    suspend fun fetchPluginMarketPage(
        query: PluginMarketQuery,
        page: Int,
        refresh: PluginMarketRefresh = PluginMarketRefresh.NONE,
    ): PluginMarketPage? {
        val expected = capturePluginFormSession() ?: return null
        val auth = synchronized(sessionLock) { pluginFormAuth(expected) } ?: return null
        if (page == 1 && refresh == PluginMarketRefresh.NONE) {
            val cachedLegacy = synchronized(sessionLock) {
                if (pluginFormAuth(expected) === auth && legacyPluginMarketSession === auth) cachedMarketPlugins else null
            }
            if (cachedLegacy != null) return legacyPluginMarketPage(query, cachedLegacy)
        }
        val timeout = if (page == 1 && refresh == PluginMarketRefresh.UPSTREAM) 300L else null
        val response = authedRequest(
            listOf("plugin", "market", "page"), query = query.parameters(page, refresh),
            expectedSession = auth, cancellable = true,
            readTimeoutSeconds = timeout, callTimeoutSeconds = timeout,
        ).getOrNull() ?: return null
        currentCoroutineContext().ensureActive()
        if (!isPluginFormSessionCurrent(expected)) return null
        if (page == 1 && response.status in setOf(404, 405)) {
            synchronized(sessionLock) {
                if (pluginFormAuth(expected) === auth) legacyPluginMarketSession = auth
            }
            // 已发布服务端尚未提供分页市场接口，回退旧市场清单并在本地完成筛选、排序。
            val legacy = fetchPluginsInternal(
                installedOnly = false,
                forceRefresh = refresh != PluginMarketRefresh.NONE,
                forceMarket = refresh == PluginMarketRefresh.UPSTREAM,
            ) ?: return null
            return legacyPluginMarketPage(query, legacy)
        }
        if (response.status !in 200..299) return null
        synchronized(sessionLock) {
            if (legacyPluginMarketSession === auth) legacyPluginMarketSession = null
        }
        val root = extractObject(response.body) ?: return null
        val options = root["options"].asObj()
        if (page == 1 && options == null) return null
        /** 只在首屏以服务端完整选项初始化菜单。 */
        fun values(key: String) = options?.get(key).asArr().orEmpty().mapNotNull { it.asPrim()?.content }
        return PluginMarketPage(
            items = parsePluginRows(root["items"].asArr() ?: return null),
            updates = options?.get("updates").asArr()?.let { parsePluginRows(it) }.orEmpty(),
            total = root.int("total") ?: return null, revision = root.str("revision") ?: return null,
            authors = values("authors"), labels = values("labels"), repos = values("repos"),
            stale = root.bool("stale") == true,
        )
    }

    /** 从市场安装或更新插件（`GET /api/v1/plugin/install/{plugin_id}?repo_url=...&force=...`）。 */
    suspend fun installPlugin(pluginId: String, repoUrl: String = "", force: Boolean = false): Pair<Boolean, String> {
        val auth = _session.value as? SessionState.Authenticated ?: return false to "未登录"
        val q = buildList {
            if (repoUrl.isNotBlank()) add("repo_url" to repoUrl)
            add("force" to force.toString())
        }
        val resp = try {
            currentCoroutineContext().ensureActive()
            authedRequest(listOf("plugin", "install", pluginId), method = "GET", query = q, expectedSession = auth).getOrThrow()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            currentCoroutineContext().ensureActive()
            return false to (error.message ?: "安装请求失败，请检查网络连接")
        }
        currentCoroutineContext().ensureActive()
        if (_session.value !== auth) return false to "请求所属会话已切换"
        try {
            PluginMenuProtocol.checked(resp.status, resp.body, envelope = true)
        } catch (error: PluginApiException) {
            return false to (error.message ?: "插件安装失败")
        }
        return synchronized(sessionLock) {
            if (_session.value !== auth) return@synchronized false to "请求所属会话已切换"
            // 保持现有无版本参数更新与标记收敛行为，不扩展来源或版本安装语义。
            cachedInstalledPlugins = cachedInstalledPlugins?.let { PluginUpdateReconciler.markPluginUpdated(it, pluginId) }
            cachedMarketPlugins = cachedMarketPlugins?.let { PluginUpdateReconciler.markPluginUpdated(it, pluginId) }
            _pluginInstalledListSync.value?.let { sync ->
                _pluginInstalledListSync.value = sync.copy(snapshot = cachedInstalledPlugins)
            }
            invalidateInstalledPluginListForAuthLocked(auth)
            val obj = PluginMenuProtocol.root(resp.body).asObj()
            true to (obj?.let { PluginMenuProtocol.text(it, "message") } ?: if (force) "插件更新成功" else "插件安装成功")
        }
    }

    /** 卸载指定插件；成功通知列表重拉，迟到的旧会话回执不能清除当前快照。 */
    suspend fun uninstallPlugin(pluginId: String): Pair<Boolean, String> = pluginListMutation(
        segments = listOf("plugin", pluginId), method = "DELETE",
        successMessage = "插件已卸载", failureMessage = "卸载失败", invalidatesMarket = true,
    )

    /** 重置指定插件配置与运行数据；与保存/动作共用已安装列表失效水位。 */
    suspend fun resetPlugin(pluginId: String): Pair<Boolean, String> = pluginListMutation(
        segments = listOf("plugin", "reset", pluginId), method = "GET",
        successMessage = "插件已重置", failureMessage = "重置失败",
    )

    /** 执行插件变更并按影响范围使列表缓存失效。 */
    private suspend fun pluginListMutation(
        segments: List<String>, method: String, successMessage: String, failureMessage: String,
        invalidatesMarket: Boolean = false,
    ): Pair<Boolean, String> {
        currentCoroutineContext().ensureActive()
        val expectedSession = capturePluginFormSession()
        val auth = synchronized(sessionLock) { pluginFormAuth(expectedSession) } ?: return false to "未登录"
        val resp = authedRequest(segments, method = method, expectedSession = auth).getOrNull()
        currentCoroutineContext().ensureActive()
        return synchronized(sessionLock) {
            if (pluginFormAuth(expectedSession) == null) return@synchronized false to "请求所属会话已切换"
            if (resp == null) return@synchronized false to "${failureMessage}，请检查网络连接"
            val obj = PluginMenuProtocol.root(resp.body) as? JsonObject
            try {
                PluginMenuProtocol.checked(resp.status, resp.body, envelope = true)
            } catch (error: PluginApiException) {
                return@synchronized false to (error.message ?: "$failureMessage（HTTP ${resp.status}）")
            }
            if (invalidatesMarket) cachedMarketPlugins = null
            invalidateInstalledPluginListLocked(expectedSession)
            true to (obj?.let { PluginMenuProtocol.text(it, "message") } ?: successMessage)
        }
    }

    /** 重新加载指定插件运行时（`POST /api/v1/plugin/reload/{plugin_id}`）。 */
    suspend fun reloadPlugin(pluginId: String): Pair<Boolean, String> =
        PluginMenuApi(this).reload(pluginId).fold(
            onSuccess = { true to it },
            onFailure = { false to (it.message ?: "重新加载请求失败") },
        )

    /** 读取插件日志快照；用 `length=-1` 避免等待 SSE 结束，本地截取倒序文本中的最新行。 */
    suspend fun fetchPluginLogs(pluginId: String, length: Int = 200): List<String> {
        val cleanId = pluginId.trim().lowercase()
        if (cleanId.isEmpty() || cleanId.contains("..") || cleanId.contains('/')) return emptyList()
        val resp = authedRequest(
            segments = listOf("system", "logging"),
            query = listOf("length" to "-1", "logfile" to "plugins/$cleanId.log"),
        ).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        val body = resp.body.trim()
        if (body.isEmpty()) return emptyList()
        val unwrapped = runCatching {
            val el = json.parseToJsonElement(body)
            el.asObj()?.str("data") ?: el.asPrim()?.content
        }.getOrNull() ?: body
        return unwrapped.lineSequence().map { it.trimEnd() }.filter { it.isNotBlank() }
            .take(length.coerceIn(20, 500)).toList()
    }

    /** 拉取插件通过 `ChainEventType.RecommendSource` 动态注册的额外推荐榜单（`GET /api/v1/recommend/source`）。 */
    suspend fun fetchRecommendSources(): List<RecommendSourceDto> {
        val resp = authedRequest(listOf("recommend", "source")).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        val seen = HashSet<String>()
        return extractArray(resp.body).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val name = obj.str("name")?.trim()?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val rawApiPath = obj.str("api_path")?.trim()?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val safePath = sanitizeRelativeRecommendApiPath(rawApiPath) ?: return@mapNotNull null
            if (!seen.add(safePath)) return@mapNotNull null
            RecommendSourceDto(
                name = name,
                apiPath = safePath,
                type = obj.str("type")?.trim().orEmpty(),
            )
        }
    }

    /**
     * 按受控相对 `api_path` 拉取插件推荐榜单媒体列表：
     * 严禁访问外部域名、协议相对路径或 `..` 穿越段；仅允许同源 `/api/v1/` 子路径。
     */
    suspend fun fetchRecommendByApiPath(apiPath: String, page: Int = 1): List<MediaCardItem> {
        val parsed = parseSafeRelativeApiPath(apiPath, page = page) ?: return emptyList()
        return fetchMediaList(parsed.first, parsed.second)
    }

    /** 从海报卡片长按菜单一键快捷添加订阅（`POST /api/v1/subscribe/`），返回 `(是否成功, 提示文案, 订阅ID)`。 */
    suspend fun quickSubscribeMediaCardFull(item: MediaCardItem): Triple<Boolean, String, Int?> {
        val identity = normalizeCanonicalMediaIdentity(
            source = item.source,
            mediaId = item.mediaId,
            tmdbId = item.tmdbId,
            doubanId = item.doubanId,
            bangumiId = item.bangumiId,
            imdbId = item.imdbId,
            tvdbId = item.tvdbId,
        )
        val canonicalType = canonicalMediaType(item.type)
        val sub = SubscribeItemDto(
            name = item.title,
            year = item.year,
            type = canonicalType,
            season = if (isTvType(canonicalType)) (item.season ?: 1) else null,
            mediaSource = identity?.first ?: item.source.ifBlank { "themoviedb" },
            mediaId = identity?.second ?: item.mediaId.orEmpty(),
        )
        return createQuickSubscription(sub)
    }

    /** 从海报卡片长按菜单一键快捷添加订阅（`POST /api/v1/subscribe/`）。 */
    suspend fun quickSubscribeMediaCard(item: MediaCardItem): Pair<Boolean, String> {
        val (ok, msg, _) = quickSubscribeMediaCardFull(item)
        return ok to msg
    }

    /** 限制推荐接口使用可解析的相对路径。 */
    private fun sanitizeRelativeRecommendApiPath(raw: String): String? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed.length > 4096) return null
        if (trimmed.contains("://") || trimmed.startsWith("//") || trimmed.contains('\\') || trimmed.contains('#')) return null
        if (trimmed.any { it.isISOControl() }) return null
        val pathPart = trimmed.substringBefore('?').trimStart('/').let {
            if (it.startsWith("api/v1/")) it.removePrefix("api/v1/") else it
        }
        val queryPart = if ('?' in trimmed) trimmed.substringAfter('?') else ""
        if (pathPart.isEmpty() || pathPart.contains("//")) return null
        val segments = pathPart.split('/').filter { it.isNotEmpty() }
        if (segments.isEmpty() || segments.any { seg ->
                val dec = runCatching { java.net.URLDecoder.decode(seg, "UTF-8") }.getOrDefault(seg)
                dec == "." || dec == ".." || dec.contains('/') || dec.contains('\\')
            }
        ) {
            return null
        }
        return if (queryPart.isNotEmpty()) "${segments.joinToString("/")}?$queryPart" else segments.joinToString("/")
    }

    /** 将合法的相对接口地址拆分为请求参数。 */
    private fun parseSafeRelativeApiPath(
        apiPath: String,
        page: Int = 1,
    ): Pair<List<String>, List<Pair<String, String>>>? {
        val clean = sanitizeRelativeRecommendApiPath(apiPath) ?: return null
        val pathPart = clean.substringBefore('?')
        val queryPart = if ('?' in clean) clean.substringAfter('?') else ""
        val segments = pathPart.split('/').filter { it.isNotEmpty() }.map { seg ->
            runCatching { java.net.URLDecoder.decode(seg, "UTF-8") }.getOrDefault(seg)
        }
        if (segments.isEmpty() || segments.any { it == "." || it == ".." || it.contains('/') || it.contains('\\') }) {
            return null
        }
        val query = mutableListOf<Pair<String, String>>()
        if (queryPart.isNotBlank()) {
            queryPart.split('&').forEach { pair ->
                if (pair.isBlank()) return@forEach
                val kRaw = pair.substringBefore('=')
                val vRaw = if ('=' in pair) pair.substringAfter('=') else ""
                val k = runCatching { java.net.URLDecoder.decode(kRaw, "UTF-8") }.getOrDefault(kRaw)
                val v = runCatching { java.net.URLDecoder.decode(vRaw, "UTF-8") }.getOrDefault(vRaw)
                if (k.isNotBlank() && (page <= 1 || k != "page")) {
                    query += k to v
                }
            }
        }
        if (page > 1) {
            query += "page" to page.toString()
        }
        return segments to query
    }

    /** 表单加载与认证代次绑定，切服后的迟到结果不可进入新表单。 */
    suspend fun fetchPluginFormJson(
        pluginId: String,
        expectedSession: PluginFormSessionSnapshot? = capturePluginFormSession(),
    ): String? = fetchPluginDocumentJson(listOf("plugin", "form", pluginId), expectedSession)

    /** 数据页沿用同一加载代次，避免刷新时混入其他实例的数据。 */
    suspend fun fetchPluginPageJson(
        pluginId: String,
        expectedSession: PluginFormSessionSnapshot? = capturePluginFormSession(),
    ): String? = fetchPluginDocumentJson(listOf("plugin", "page", pluginId), expectedSession)

    /** 请求使用快照所属会话，返回前再次检查代次；普通资料水合不使其失效。 */
    private suspend fun fetchPluginDocumentJson(segments: List<String>, snapshot: PluginFormSessionSnapshot?): String? {
        currentCoroutineContext().ensureActive()
        val auth = synchronized(sessionLock) { pluginFormAuth(snapshot) } ?: return null
        val resp = authedRequest(segments, expectedSession = auth).getOrNull()
        currentCoroutineContext().ensureActive()
        return synchronized(sessionLock) {
            if (pluginFormAuth(snapshot) != null && resp != null) validPluginDocumentOrNull(resp.status, resp.body) else null
        }
    }

    /** 固定加载表单时的会话代次；取消、切服或业务失败均不能把草稿标成已保存。 */
    suspend fun savePluginFormModel(
        pluginId: String,
        fullModelJson: String,
        expectedSession: PluginFormSessionSnapshot? = capturePluginFormSession(),
    ): Boolean {
        currentCoroutineContext().ensureActive()
        val auth = synchronized(sessionLock) { pluginFormAuth(expectedSession) } ?: return false
        val resp = authedRequest(
            segments = listOf("plugin", pluginId),
            method = "PUT",
            body = fullModelJson,
            expectedSession = auth,
        ).getOrNull()
        currentCoroutineContext().ensureActive()
        return synchronized(sessionLock) {
            if (pluginFormAuth(expectedSession) == null || resp == null || !isPluginFormSaveSuccessful(resp.status, resp.body)) {
                return@synchronized false
            }
            invalidateInstalledPluginListLocked(expectedSession)
        }
    }

    /** 获取消息中心时间线的一页。错误或认证切换返回 null，成功空页返回空列表。 */
    suspend fun fetchMessages(
        page: Int,
        count: Int,
        expectedSession: NotificationSyncSessionSnapshot,
    ): List<SystemMessageDto>? {
        val resp = authedRequest(
            listOf("message", "web"),
            query = listOf("page" to page.toString(), "count" to count.toString()),
            cancellable = true,
            expectedNotificationSession = expectedSession,
        ).getOrNull() ?: return null
        if (resp.status !in 200..299 || !isNotificationSyncSessionCurrent(expectedSession)) return null
        val items = extractArrayOrNull(resp.body) ?: return null
        return items.map { el ->
            val obj = el.asObj() ?: return null
            val rawImg = obj.str("image")?.takeIf { it.isNotBlank() }
                ?: obj.str("poster")?.takeIf { it.isNotBlank() }
            SystemMessageDto(
                id = obj.str("id") ?: obj.str("reg_time") ?: "${obj.str("title")}_${obj.str("date")}",
                title = obj.str("title") ?: "系统消息",
                text = obj.str("text") ?: obj.str("content") ?: "",
                date = obj.str("reg_time") ?: obj.str("date") ?: "",
                category = obj.str("mtype") ?: "系统",
                image = resolveImageUrl(rawImg),
            )
        }
    }

    /**
     * 拉取服务端已发送的 MoviePilot 系统通知与插件通知（优先 V3 `GET /api/v1/message/notification`，
     * 若旧版后端返回 404 则回退 `GET /api/v1/message/web` 并仅保留 `action == 1` 发送记录）。
     * 网络异常或非 2xx 时返回 `null`，避免误改本地通知增量水位。
     */
    suspend fun fetchSentNotifications(
        count: Int = 20,
        expectedSession: NotificationSyncSessionSnapshot? = notificationSyncSession.value,
    ): List<SentNotificationItemDto>? {
        currentCoroutineContext().ensureActive()
        val snapshot = expectedSession ?: return null
        val auth = synchronized(sessionLock) { notificationSyncAuth(snapshot) } ?: return null
        val primaryResp = authedRequest(
            listOf("message", "notification"),
            query = listOf("page" to "1", "count" to count.toString()),
            expectedSession = auth,
            expectedNotificationSession = snapshot,
            cancellable = true,
            readTimeoutSeconds = 15,
            callTimeoutSeconds = 20,
        ).getOrNull()
        currentCoroutineContext().ensureActive()
        if (!isNotificationSyncSessionCurrent(snapshot)) return null
        val effectiveResp = if (primaryResp != null && primaryResp.status == 404) {
            authedRequest(
                listOf("message", "web"),
                query = listOf("page" to "1", "size" to count.toString()),
                expectedSession = auth,
                expectedNotificationSession = snapshot,
                cancellable = true,
                readTimeoutSeconds = 15,
                callTimeoutSeconds = 20,
            ).getOrNull()
        } else {
            primaryResp
        }
        currentCoroutineContext().ensureActive()
        if (!isNotificationSyncSessionCurrent(snapshot)) return null
        if (effectiveResp == null || effectiveResp.status !in 200..299) return null
        val fromFallback = primaryResp?.status == 404
        return extractArray(effectiveResp.body).mapNotNull { el ->
            val obj = el.asObj() ?: return@mapNotNull null
            val action = obj.int("action")
            if (fromFallback && action != null && action != 1) return@mapNotNull null
            val numId = obj.lng("id")
            val regTime = obj.str("reg_time") ?: obj.str("date") ?: ""
            val title = obj.str("title") ?: ""
            val text = obj.str("text") ?: obj.str("content") ?: ""
            if (title.isBlank() && text.isBlank()) return@mapNotNull null
            val rawLink = obj.str("link")?.trim().orEmpty()
            val safeRoute = if (rawLink.startsWith("/") && !rawLink.startsWith("//") && !rawLink.contains('\\')) {
                rawLink
            } else {
                "/?shotcut=message"
            }
            val rawImg = obj.str("poster")?.takeIf { it.isNotBlank() }
                ?: obj.str("image")?.takeIf { it.isNotBlank() }
            val stableKey = "${numId ?: ""}|$regTime|${title.take(64)}|${text.take(64)}"
            SentNotificationItemDto(
                numericId = numId,
                stableKey = stableKey,
                title = title.ifBlank { "MoviePilot 通知" },
                text = text,
                category = obj.str("mtype")?.takeIf { it.isNotBlank() } ?: "系统",
                source = obj.str("source").orEmpty(),
                channel = obj.str("channel").orEmpty(),
                userid = obj.str("userid").orEmpty(),
                regTime = regTime,
                route = safeRoute,
                image = resolveImageUrl(rawImg),
            )
        }
    }

    /** 媒体服务器客户端列表（`GET /api/v1/mediaserver/clients`）。 */
    suspend fun fetchMediaServerClients(): List<MediaServerClientDto> {
        val resp = authedRequest(listOf("mediaserver", "clients"), cancellable = true).getOrNull()
        return parseOnDefault {
            extractArray(resp?.body).mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val name = obj.str("name") ?: return@mapNotNull null
                MediaServerClientDto(name = name, type = obj.str("type").orEmpty())
            }
        }
    }

    /** 20 秒短时缓存读取已启用媒体服务器列表；仅在网络/HTTP 失败时返回 null，合法空列表返回 emptyList。 */
    private suspend fun fetchActiveMediaServerClientsOrNull(): List<MediaServerClientDto>? {
        val now = System.currentTimeMillis()
        val startingGen = synchronized(sessionLock) {
            val cached = cachedActiveMediaServerClients
            if (cached != null && cached.generation == sessionGeneration && now - cached.fetchedAtMs < 20_000L) {
                return cached.value
            }
            sessionGeneration
        }
        val resp = authedRequest(listOf("mediaserver", "clients"), cancellable = true).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val clients = parseOnDefault {
            extractArray(resp.body).mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val name = obj.str("name") ?: return@mapNotNull null
                MediaServerClientDto(name = name, type = obj.str("type").orEmpty())
            }
        }
        synchronized(sessionLock) {
            if (sessionGeneration == startingGen) {
                cachedActiveMediaServerClients = TimedSessionCache(startingGen, clients, System.currentTimeMillis())
            }
        }
        return clients
    }

    private fun normalizeLocalMatchTitle(value: String?): String =
        value.orEmpty().trim().lowercase().filter { it.isLetterOrDigit() }

    /** 当外部媒体服务器已禁用且内置本地媒体库启用时，按片名、年份和类型回查唯一本地条目。 */
    private suspend fun resolveLocalLibraryFallbackMatch(
        item: MediaCardItem,
        mtype: String,
        localServerName: String,
    ): Pair<String, String>? {
        val cleanTitle = item.title.trim()
        if (cleanTitle.isEmpty()) return null
        val query = buildList {
            add("keyword" to cleanTitle.take(120))
            add("server" to localServerName)
            add("limit" to "10")
            if (mtype == "电影" || mtype == "电视剧") add("type" to mtype)
        }
        val resp = authedRequest(listOf("mediaserver", "search"), query = query, cancellable = true).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val targetTitles = setOfNotNull(
            normalizeLocalMatchTitle(item.title).takeIf { it.isNotEmpty() },
        )
        val targetYear = item.year.trim()
        val matched = parseOnDefault {
            extractArray(resp.body).mapNotNull { el ->
                val obj = el.asObj() ?: return@mapNotNull null
                val resolvedId = (obj.str("item_id") ?: obj.str("id")).orEmpty().trim()
                if (resolvedId.isEmpty()) return@mapNotNull null
                val candType = obj.str("type").orEmpty().trim()
                if (candType.isNotEmpty() && candType != mtype) return@mapNotNull null
                val candTitle = normalizeLocalMatchTitle(obj.str("title"))
                if (candTitle.isEmpty() || candTitle !in targetTitles) return@mapNotNull null
                val candYear = obj.str("year").orEmpty().trim()
                if (targetYear.isNotEmpty() && candYear.isNotEmpty() && candYear != targetYear) return@mapNotNull null
                resolvedId to (obj.str("server")?.takeIf { it.isNotBlank() } ?: localServerName)
            }
        }
        return matched.singleOrNull()
    }

    /** 并发拉取媒体服务器同步范围内的媒体库列表（`GET /api/v1/mediaserver/library?server=...&hidden=true`；未指定 server 时自动并发遍历已配置服务器聚合）。 */
    suspend fun fetchMediaServerLibraries(server: String? = null): List<MediaServerLibraryDto> {
        val targetServers = if (!server.isNullOrBlank()) {
            listOf(server to "")
        } else {
            orderedDiscoveryServers()
        }
        if (targetServers.isEmpty()) return emptyList()
        return coroutineScope {
            targetServers.map { (srvName, srvType) ->
                async {
                    val resp = authedRequest(
                        listOf("mediaserver", "library"),
                        query = listOf("server" to srvName, "hidden" to "true"),
                        cancellable = true,
                    ).getOrNull()
                    parseOnDefault {
                        extractArray(resp?.body).mapNotNull { el ->
                            val obj = el.asObj() ?: return@mapNotNull null
                            val libId = obj.str("item_id") ?: obj.str("id") ?: return@mapNotNull null
                            val cover = obj.str("image")?.takeIf { it.isNotBlank() }
                            val rawImg = cover
                                ?: obj["image_list"].asArr()?.firstOrNull()?.asPrim()?.content
                            MediaServerLibraryDto(
                                id = libId,
                                name = obj.str("name") ?: "媒体库",
                                type = obj.str("type").orEmpty(),
                                itemCount = obj.int("item_count")?.takeIf { it >= 0 },
                                server = srvName,
                                serverType = obj.str("server_type")?.takeIf { it.isNotBlank() } ?: srvType,
                                imageUrl = resolveImageUrl(rawImg, maxWidth = 640, useCookies = obj.bool("use_cookies") == true),
                                hasLocalCover = cover != null && obj.str("server_type") == "local",
                                link = obj.str("link"),
                            )
                        }
                    }
                }
            }.awaitAll().flatten()
        }
    }

    /** 媒体服务器筛选候选项（`GET /api/v1/mediaserver/filters`）。 */
    suspend fun fetchMediaServerFilters(server: String, libraryId: String? = null): MediaServerFilterOptionsDto {
        val q = buildList {
            if (server.isNotBlank()) add("server" to server)
            if (!libraryId.isNullOrBlank()) add("library_id" to libraryId)
        }
        val resp = authedRequest(listOf("mediaserver", "filters"), query = q, cancellable = true).getOrNull()
        return parseOnDefault {
            val obj = extractObject(resp?.body) ?: return@parseOnDefault MediaServerFilterOptionsDto()
            val genres = obj["genres"].asArr()?.mapNotNull { it.asPrim()?.content?.takeIf { s -> s.isNotBlank() && s != "null" } }.orEmpty()
            val years = obj["years"].asArr()?.mapNotNull { it.asPrim()?.intOrNull }.orEmpty().sortedDescending()
            MediaServerFilterOptionsDto(genres = genres, years = years)
        }
    }

    /** 媒体服务器分页浏览（`GET /api/v1/mediaserver/browse`）。 */
    suspend fun fetchMediaServerBrowse(
        server: String,
        libraryId: String? = null,
        sortBy: String = "date_created",
        sortOrder: String = "desc",
        genre: String = "",
        year: Int? = null,
        playedFilter: String = "all",
        keyword: String = "",
        startIndex: Int = 0,
        limit: Int = 30,
        itemType: String? = null,
        parentId: String? = null,
    ): MediaServerBrowsePageDto {
        val q = buildList {
            if (server.isNotBlank()) add("server" to server)
            add("sort_by" to sortBy)
            add("sort_order" to sortOrder)
            add("start_index" to startIndex.toString())
            add("limit" to limit.toString())
            if (!libraryId.isNullOrBlank()) add("library_id" to libraryId)
            if (!parentId.isNullOrBlank()) add("parent_id" to parentId)
            if (!itemType.isNullOrBlank()) add("item_type" to itemType)
            if (genre.isNotBlank()) add("genre" to genre)
            if (year != null) add("year" to year.toString())
            if (playedFilter != "all") add("played_filter" to playedFilter)
            if (keyword.isNotBlank()) add("keyword" to keyword)
        }
        val resp = authedRequest(listOf("mediaserver", "browse"), query = q, cancellable = true).getOrNull()
        return parseOnDefault {
            val root = extractObject(resp?.body) ?: return@parseOnDefault MediaServerBrowsePageDto()
            val rawItems = root["items"].asArr() ?: extractArray(resp?.body)
            val total = root.int("total_count") ?: root.int("total") ?: rawItems.size
            val hasMore = root.bool("has_more") ?: (startIndex + rawItems.size < total)
            val items = rawItems.mapNotNull { el -> parseMediaServerBrowseItem(el, defaultServer = server) }
            MediaServerBrowsePageDto(
                items = items,
                totalCount = total,
                hasMore = hasMore,
                nextStartIndex = root.int("next_start_index") ?: (startIndex + rawItems.size),
            )
        }
    }

    /** 从服务端读取全库首字母位置，旧服务端继续使用普通网格浏览。 */
    suspend fun fetchMediaServerBrowseIndex(
        query: MediaServerLibraryQuery,
        refresh: Boolean = false,
    ): List<MediaServerBrowseIndexEntry> {
        val response = authedRequest(
            listOf("mediaserver", "browse", "index"), query = query.indexParams(refresh),
            readTimeoutSeconds = 60, callTimeoutSeconds = 65, cancellable = true,
        ).getOrNull() ?: return emptyList()
        return parseOnDefault {
            val root = extractObject(response.body) ?: return@parseOnDefault emptyList()
            root["entries"].asArr().orEmpty().mapNotNull { item ->
                val row = item.asObj() ?: return@mapNotNull null
                val letter = row.str("letter") ?: return@mapNotNull null
                val offset = row.int("offset")?.takeIf { it >= 0 } ?: return@mapNotNull null
                val itemId = row.str("item_id")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                MediaServerBrowseIndexEntry(letter, offset, itemId)
            }
        }
    }

    /** 浏览、季和分集列表共用解析；观看数据仅取当前返回条目，不用库存推算。 */
    private fun parseMediaServerBrowseItem(el: JsonElement, defaultServer: String = ""): MediaServerBrowseItemDto? {
        val obj = el.asObj() ?: return null
        val itemId = obj.str("item_id") ?: obj.str("id") ?: return null
        val useCookies = obj.bool("use_cookies") == true
        val posterUrl = resolveImageUrl(obj.str("poster") ?: obj.str("poster_path"), maxWidth = 480, useCookies = useCookies)
        val thumbUrl = resolveImageUrl(obj.str("thumb"), maxWidth = 780, useCookies = useCookies)
        val backdropUrl = resolveImageUrl(obj.str("backdrop") ?: obj.str("backdrop_path"), maxWidth = 1080, useCookies = useCookies)
        val fallbackImg = resolveImageUrl(obj.str("image"), maxWidth = 480, useCookies = useCookies)
        return MediaServerBrowseItemDto(
            itemId = itemId,
            title = obj.str("title") ?: obj.str("name") ?: "未命名条目",
            originalTitle = obj.str("original_title").orEmpty(),
            subtitle = obj.str("subtitle") ?: obj.str("artist") ?: obj.str("album").orEmpty(),
            overview = obj.str("overview").orEmpty(),
            type = obj.str("item_type") ?: obj.str("type").orEmpty(),
            mediaType = obj.str("media_type").orEmpty(),
            year = obj.str("year").orEmpty(),
            premiereDate = obj.str("premiere_date").orEmpty(),
            imageUrl = posterUrl ?: thumbUrl ?: fallbackImg ?: backdropUrl,
            poster = posterUrl ?: fallbackImg,
            backdrop = backdropUrl,
            thumb = thumbUrl,
            server = obj.str("server") ?: defaultServer,
            serverType = obj.str("server_type").orEmpty(),
            durationMs = obj.lng("duration_ms"),
            seriesId = obj.str("series_id"),
            seriesName = obj.str("series_name").orEmpty(),
            seasonId = obj.str("season_id"),
            seasonNumber = obj.int("season_number"),
            episodeNumber = obj.int("episode_number"),
            childCount = obj.int("child_count"),
            played = obj.strictBoolean("is_played") ?: obj.strictBoolean("played") ?: false,
            playedKnown = obj.strictBoolean("is_played") != null || obj.strictBoolean("played") != null,
            playedPercentage = obj.dbl("played_percentage") ?: obj.dbl("percent") ?: 0.0,
            resumePositionMs = obj.lng("resume_position_ms") ?: 0L,
            userRating = obj.dbl("rating") ?: obj.dbl("vote_average") ?: obj.dbl("community_rating") ?: 0.0,
            unplayedCount = obj["unplayed_count"].asPrim()?.takeUnless { it.isString }?.intOrNull?.takeIf { it >= 0 },
            tmdbId = obj.int("tmdbid") ?: obj.int("tmdb_id") ?: obj.str("tmdb_id")?.toIntOrNull(),
            mediaId = obj.str("media_id"),
            favorite = obj.strictBoolean("favorite"),
            artist = obj.str("artist").orEmpty(),
            album = obj.str("album").orEmpty(),
            discNumber = obj.int("disc_number"),
            trackNumber = obj.int("track_number"),
        )
    }

    /** 观看状态只接受 JSON 布尔值，字符串不能伪装为明确状态或成功回执。 */
    private fun JsonObject.strictBoolean(key: String): Boolean? = this[key].asPrim()?.takeUnless { it.isString }?.booleanOrNull

    /** 使用当前绑定账号标记或取消已播放，严格核验回执，失败时不广播刷新。 */
    suspend fun setMediaServerPlayed(server: String, itemId: String, played: Boolean): Result<Unit> {
        val auth = _session.value as? SessionState.Authenticated
            ?: return Result.failure(IllegalStateException("未登录"))
        val payload = buildJsonObject {
            put("server", server)
            put("item_id", itemId)
            put("played", played)
        }
        val response = authedRequest(listOf("mediaserver", "played"), method = "POST",
            body = payload.toString(), expectedSession = auth).getOrElse { return Result.failure(it) }
        if (_session.value != auth) return Result.failure(IllegalStateException("请求所属会话已切换"))
        val receipt = runCatching { json.parseToJsonElement(response.body).asObj() }.getOrNull()
        if (response.status !in 200..299 || receipt?.strictBoolean("success") != true || receipt.strictBoolean("data") != played) {
            return Result.failure(IllegalStateException(parseApiErrorDetail(response.body) ?: "服务器未确认修改已播放状态"))
        }
        if (server == LOCAL_LIBRARY) playbackStorageKey(auth)?.let {
            playbackProgressReporter.resetLibrary(it, itemId, null)
        }
        _watchStateChanges.tryEmit(server to itemId)
        return Result.success(Unit)
    }

    /** 同步删除媒体服务器中的指定条目（`POST /api/v1/mediaserver/delete`），服务端确认后广播移除事件。 */
    suspend fun deleteMediaServerItem(server: String, itemId: String): Result<Unit> {
        val auth = _session.value as? SessionState.Authenticated
            ?: return Result.failure(IllegalStateException("未登录"))
        val payload = buildJsonObject {
            put("server", server)
            put("item_id", itemId)
        }
        val response = authedRequest(
            listOf("mediaserver", "delete"),
            method = "POST",
            body = payload.toString(),
            expectedSession = auth,
        ).getOrElse { return Result.failure(it) }
        if (_session.value != auth) return Result.failure(IllegalStateException("请求所属会话已切换"))
        val receipt = runCatching { json.parseToJsonElement(response.body).asObj() }.getOrNull()
        if (response.status !in 200..299 || receipt?.strictBoolean("success") != true || receipt.strictBoolean("data") != true) {
            return Result.failure(IllegalStateException(parseApiErrorDetail(response.body) ?: "删除失败"))
        }
        _deletedMediaServerItems.tryEmit(server to itemId)
        _favoriteChanges.tryEmit(server to itemId)
        return Result.success(Unit)
    }

    /**
     * 拉取媒体库条目详情。需要先显示媒体库资料的页面可关闭同步补全，再异步调用 [enrichMediaServerItemDetail] 补充元数据。
     */
    suspend fun fetchMediaServerItemDetail(
        itemId: String,
        server: String? = null,
        enrichMetadata: Boolean = true,
    ): MediaServerItemDetailDto? {
        val (auth, generation) = synchronized(sessionLock) {
            (_session.value as? SessionState.Authenticated ?: return null) to sessionGeneration
        }
        val detail = fetchMediaServerItemDetailBase(itemId, server, auth) ?: return null
        if (synchronized(sessionLock) { sessionGeneration != generation }) return null
        return if (enrichMetadata) {
            enrichMediaServerItemDetail(detail, server, auth, generation)
        } else {
            detail
        }
    }

    /** 仅读取媒体库详情，供首屏与父剧集查询复用，协程取消时中止网络请求。 */
    private suspend fun fetchMediaServerItemDetailBase(
        itemId: String,
        server: String?,
        auth: SessionState.Authenticated,
    ): MediaServerItemDetailDto? {
        if (itemId.isBlank()) return null
        val q = buildList {
            add("itemid" to itemId)
            if (!server.isNullOrBlank()) add("server" to server)
        }
        val resp = authedRequest(
            listOf("mediaserver", "detail"), query = q, expectedSession = auth, cancellable = true,
        ).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        var detail = parseOnDefault {
            val obj = extractObject(resp.body) ?: return@parseOnDefault null
            val useCookies = obj.bool("use_cookies") == true

            val people = obj["people"].asArr().orEmpty().mapNotNull { pEl ->
                val pObj = pEl.asObj() ?: return@mapNotNull null
                val pName = pObj.str("name") ?: return@mapNotNull null
                MediaServerPersonDto(
                    id = pObj.str("id").orEmpty(),
                    name = pName,
                    role = pObj.str("role").orEmpty(),
                    type = pObj.str("type").orEmpty(),
                    image = resolveImageUrl(pObj.str("image"), maxWidth = 320, useCookies = useCookies),
                )
            }

            val mediaSources = obj["media_sources"].asArr().orEmpty().mapNotNull { srcEl ->
                val srcObj = srcEl.asObj() ?: return@mapNotNull null
                val streams = srcObj["streams"].asArr().orEmpty().mapNotNull { stEl ->
                    val stObj = stEl.asObj() ?: return@mapNotNull null
                    val rawFrameRate = stObj.str("frame_rate")
                        ?: stObj.str("average_frame_rate")
                        ?: stObj.str("real_frame_rate")
                        ?: stObj.dbl("frame_rate")?.let { if (it > 0.0) it.toString() else null }
                    val rawLevel = stObj.str("level")
                        ?: stObj.dbl("level")?.let { if (it > 0.0) it.toString() else null }
                    MediaServerStreamTrackDto(
                        index = stObj.int("index"),
                        type = stObj.str("type")?.lowercase() ?: "unknown",
                        codec = stObj.str("codec")?.takeIf { it.isNotBlank() },
                        language = stObj.str("language")?.takeIf { it.isNotBlank() },
                        title = stObj.str("title")?.takeIf { it.isNotBlank() },
                        displayTitle = stObj.str("display_title")?.takeIf { it.isNotBlank() },
                        isDefault = stObj.bool("is_default") ?: false,
                        isForced = stObj.bool("is_forced") ?: false,
                        isExternal = stObj.bool("is_external") ?: false,
                        subtitleId = stObj.str("subtitle_id")?.takeIf { it.isNotBlank() },
                        channels = stObj.int("channels"),
                        channelLayout = stObj.str("channel_layout")?.takeIf { it.isNotBlank() },
                        bitrate = stObj.lng("bitrate"),
                        width = stObj.int("width"),
                        height = stObj.int("height"),
                        videoRange = stObj.str("video_range")?.takeIf { it.isNotBlank() },
                        frameRate = rawFrameRate?.takeIf { it.isNotBlank() && it != "0" && it != "0.0" },
                        profile = stObj.str("profile")?.takeIf { it.isNotBlank() },
                        level = rawLevel?.takeIf { it.isNotBlank() && it != "0" && it != "0.0" },
                        aspectRatio = stObj.str("aspect_ratio")?.takeIf { it.isNotBlank() },
                        isInterlaced = stObj.bool("is_interlaced"),
                        colorPrimaries = stObj.str("color_primaries")?.takeIf { it.isNotBlank() },
                        colorSpace = stObj.str("color_space")?.takeIf { it.isNotBlank() },
                        bitDepth = stObj.int("bit_depth"),
                        sampleRate = stObj.int("sample_rate"),
                    )
                }
                MediaServerSourceDto(
                    id = srcObj.str("id").orEmpty(),
                    name = srcObj.str("name").orEmpty(),
                    container = srcObj.str("container").orEmpty(),
                    size = srcObj.lng("size"),
                    bitrate = srcObj.lng("bitrate"),
                    durationMs = srcObj.lng("duration_ms"),
                    streams = streams,
                )
            }

            val resolvedServer = obj.str("server") ?: server.orEmpty()
            val resolvedServerType = obj.str("server_type").orEmpty()

            val serverRatings = obj["ratings"].asArr().orEmpty().mapNotNull { rEl ->
                val rObj = rEl.asObj() ?: return@mapNotNull null
                val src = normalizeRatingSourceKey(rObj.str("source")) ?: return@mapNotNull null
                val value = rObj.dbl("value") ?: 0.0
                if (value <= 0.0) return@mapNotNull null
                val scale = rObj.str("scale")?.lowercase() ?: "ten"
                val label = if (scale == "percent") {
                    "${value.roundToInt().coerceIn(1, 100)}%"
                } else {
                    String.format(java.util.Locale.US, "%.1f", value.coerceAtMost(10.0))
                }
                MediaRatingBadgeDto(src, label)
            }

            val parts = obj["parts"].asArr().orEmpty().mapNotNull { element ->
                val part = element.asObj() ?: return@mapNotNull null
                val id = part.str("item_id") ?: return@mapNotNull null
                MediaServerPartDto(id, part.int("index") ?: 1, part.str("name").orEmpty(),
                    part.lng("duration_ms"), part.str("path"), part.str("media_source_id"))
            }

            MediaServerItemDetailDto(
                itemId = obj.str("item_id") ?: itemId,
                server = resolvedServer,
                serverType = resolvedServerType,
                itemType = obj.str("item_type") ?: "Movie",
                mediaType = obj.str("media_type").orEmpty(),
                title = obj.str("title") ?: obj.str("name").orEmpty(),
                originalTitle = obj.str("original_title").orEmpty(),
                subtitle = obj.str("subtitle").orEmpty(),
                tagline = obj.str("tagline").orEmpty(),
                overview = obj.str("overview").orEmpty(),
                year = obj.str("year").orEmpty(),
                premiereDate = obj.str("premiere_date").orEmpty(),
                officialRating = obj.str("official_rating").orEmpty(),
                rating = obj.dbl("rating") ?: 0.0,
                criticRating = obj.dbl("critic_rating") ?: 0.0,
                ratings = serverRatings,
                durationMs = obj.lng("duration_ms"),
                poster = resolveImageUrl(obj.str("poster") ?: obj.str("image"), maxWidth = 600, useCookies = useCookies),
                backdrop = resolveImageUrl(obj.str("backdrop") ?: obj.str("backdrop_path"), maxWidth = 1280, useCookies = useCookies),
                thumb = resolveImageUrl(obj.str("thumb"), maxWidth = 780, useCookies = useCookies),
                logoUrl = resolveImageUrl(obj.str("logo") ?: obj.str("logo_path"), maxWidth = 720, useCookies = useCookies),
                genres = obj["genres"].asArr()?.mapNotNull { it.asPrim()?.content?.takeIf { s -> s.isNotBlank() && s != "null" } }.orEmpty(),
                studios = obj["studios"].asArr()?.mapNotNull { it.asPrim()?.content?.takeIf { s -> s.isNotBlank() && s != "null" } }.orEmpty(),
                people = people,
                mediaSource = obj.str("media_source"),
                mediaId = obj.str("media_id"),
                imdbId = obj.str("imdb_id")?.takeIf { it.isNotBlank() },
                tmdbId = obj.str("tmdb_id")?.takeIf { it.isNotBlank() } ?: obj.int("tmdb_id")?.toString(),
                tvdbId = obj.str("tvdb_id")?.takeIf { it.isNotBlank() } ?: obj.int("tvdb_id")?.toString(),
                doubanId = obj.str("douban_id")?.takeIf { it.isNotBlank() },
                parentId = obj.str("parent_id"),
                seriesId = obj.str("series_id"),
                seriesName = obj.str("series_name").orEmpty(),
                seasonId = obj.str("season_id"),
                seasonName = obj.str("season_name").orEmpty(),
                seasonNumber = obj.int("season_number"),
                episodeNumber = obj.int("episode_number"),
                seasonCount = obj.int("season_count"),
                episodeCount = obj.int("episode_count"),
                childCount = obj.int("child_count"),
                played = obj.strictBoolean("played") ?: false,
                playedKnown = obj.strictBoolean("played") != null,
                playedPercentage = obj.dbl("played_percentage") ?: 0.0,
                resumePositionMs = obj.lng("resume_position_ms") ?: 0L,
                mediaSources = mediaSources,
                partCount = obj.int("part_count"),
                parts = parts,
                playUrl = obj.str("play_url")?.takeIf { it.isNotBlank() },
                canPlay = obj.bool("can_play") ?: false,
                favorite = obj.strictBoolean("favorite"),
                artist = obj.str("artist").orEmpty(),
                album = obj.str("album").orEmpty(),
                discNumber = obj.int("disc_number"),
                trackNumber = obj.int("track_number"),
            )
        } ?: return null

        if (detail.server.isNotBlank() && detail.serverType.isBlank()) {
            val resolvedType = fetchMediaServers(auth)
                .firstOrNull { it.name.equals(detail.server, ignoreCase = true) }?.type.orEmpty()
                .ifBlank {
                    orderedDiscoveryServers()
                        .firstOrNull { it.first.equals(detail.server, ignoreCase = true) }?.second.orEmpty()
                }
            if (resolvedType.isNotBlank()) {
                detail = detail.copy(serverType = resolvedType)
            }
        }
        return detail
    }

    /** 在已加载条目上补充父剧集和外部资料，无需重新请求当前条目。会话切换时舍弃补全结果。 */
    suspend fun enrichMediaServerItemDetail(
        detail: MediaServerItemDetailDto,
        server: String?,
        sessionOwner: Any,
    ): MediaServerItemDetailDto {
        val (auth, generation) = synchronized(sessionLock) {
            if (_globalSearchSession.value !== sessionOwner) return detail
            (_session.value as? SessionState.Authenticated ?: return detail) to sessionGeneration
        }
        return enrichMediaServerItemDetail(detail, server, auth, generation)
    }

    /** 使用同一认证代次补全分季、分集和片名资料，保留媒体库已提供的值。 */
    private suspend fun enrichMediaServerItemDetail(
        original: MediaServerItemDetailDto,
        server: String?,
        auth: SessionState.Authenticated,
        generation: Long,
    ): MediaServerItemDetailDto {
        if (synchronized(sessionLock) { sessionGeneration != generation }) return original
        var detail = original
        // 1. Season / Episode 条目缺少外部元数据时，向所属父剧集继承 tmdb_id / douban_id / imdb_id / genres / people
        val isChildEpisodeOrSeason = detail.itemType.equals("Episode", ignoreCase = true) ||
            detail.itemType.equals("Season", ignoreCase = true)
        val parentSeriesId = detail.seriesId?.takeIf { it.isNotBlank() }
            ?: (if (detail.itemType.equals("Season", ignoreCase = true)) detail.parentId?.takeIf { it.isNotBlank() } else null)
        if (isChildEpisodeOrSeason && parentSeriesId != null && parentSeriesId != detail.itemId &&
            (detail.tmdbId.isNullOrBlank() || detail.doubanId.isNullOrBlank() || detail.imdbId.isNullOrBlank() ||
                detail.people.isEmpty() || detail.logoUrl.isNullOrBlank())
        ) {
            val parent = fetchMediaServerItemDetailBase(parentSeriesId, detail.server.ifBlank { server }, auth)
            if (parent != null) {
                detail = detail.copy(
                    tmdbId = detail.tmdbId ?: parent.tmdbId,
                    imdbId = detail.imdbId ?: parent.imdbId,
                    tvdbId = detail.tvdbId ?: parent.tvdbId,
                    doubanId = detail.doubanId ?: parent.doubanId,
                    mediaSource = detail.mediaSource ?: parent.mediaSource,
                    mediaId = detail.mediaId ?: parent.mediaId,
                    genres = detail.genres.ifEmpty { parent.genres },
                    people = detail.people.ifEmpty { parent.people },
                    backdrop = detail.backdrop ?: parent.backdrop,
                    logoUrl = detail.logoUrl ?: parent.logoUrl,
                    year = detail.year.ifBlank { parent.year },
                )
            }
        }

        if (synchronized(sessionLock) { sessionGeneration != generation }) return original

        // 2. 通过 `/api/v1/media/{id}` 补全豆瓣 / IMDb / TVDB 外部编号与透明片名 Logo（如 Emby 仅存了 tmdb_id）
        val identity = normalizeCanonicalMediaIdentity(
            source = detail.mediaSource,
            mediaId = detail.mediaId,
            tmdbId = detail.tmdbId?.toIntOrNull(),
            doubanId = detail.doubanId,
            imdbId = detail.imdbId,
            tvdbId = detail.tvdbId,
        )
        if (identity != null && (detail.doubanId.isNullOrBlank() || detail.imdbId.isNullOrBlank() || detail.logoUrl.isNullOrBlank())) {
            val typeName = canonicalMediaType(detail.mediaType.ifBlank { detail.itemType })
            val mediaResp = authedRequest(
                segments = listOf("media", identity.second),
                query = listOf("media_source" to identity.first, "type_name" to typeName),
                expectedSession = auth,
                cancellable = true,
            ).getOrNull()
            if (mediaResp != null && mediaResp.status in 200..299) {
                val merged = parseOnDefault {
                    val mObj = extractObject(mediaResp.body) ?: return@parseOnDefault null
                    val enrichedGenres = if (detail.genres.isEmpty()) {
                        parseMediaCard(mObj)?.genres.orEmpty()
                    } else {
                        detail.genres
                    }
                    detail.copy(
                        tmdbId = detail.tmdbId ?: mObj.int("tmdb_id")?.toString() ?: mObj.str("tmdb_id")?.takeIf { it.isNotBlank() },
                        imdbId = detail.imdbId ?: mObj.str("imdb_id")?.takeIf { it.isNotBlank() } ?: mObj.str("imdbid")?.takeIf { it.isNotBlank() },
                        tvdbId = detail.tvdbId ?: mObj.int("tvdb_id")?.toString() ?: mObj.str("tvdb_id")?.takeIf { it.isNotBlank() },
                        doubanId = detail.doubanId ?: mObj.str("douban_id")?.takeIf { it.isNotBlank() } ?: mObj.str("doubanid")?.takeIf { it.isNotBlank() },
                        logoUrl = detail.logoUrl ?: resolveImageUrl(mObj.str("logo_path"), maxWidth = 720),
                        genres = enrichedGenres,
                        overview = detail.overview.ifBlank { mObj.str("overview").orEmpty() },
                    )
                }
                if (merged != null) detail = merged
            }
        }
        return synchronized(sessionLock) { if (sessionGeneration == generation) detail else original }
    }

    /** 查询媒体服务器电视剧全部季列表（`GET /api/v1/mediaserver/seasons`）。 */
    suspend fun fetchMediaServerSeasons(seriesId: String, server: String): List<MediaServerBrowseItemDto> {
        if (seriesId.isBlank() || server.isBlank()) return emptyList()
        val resp = authedRequest(
            segments = listOf("mediaserver", "seasons"),
            query = listOf("itemid" to seriesId, "server" to server),
            cancellable = true,
        ).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        return parseOnDefault { extractArray(resp.body).mapNotNull { parseMediaServerBrowseItem(it, defaultServer = server) } }
    }

    /** 查询媒体服务器指定季的全部单集详情卡片（`GET /api/v1/mediaserver/season-episodes`）。 */
    suspend fun fetchMediaServerSeasonEpisodes(
        seriesId: String,
        server: String,
        seasonId: String? = null,
        seasonNumber: Int? = null,
    ): List<MediaServerBrowseItemDto> {
        if (seriesId.isBlank() || server.isBlank()) return emptyList()
        val q = buildList {
            add("itemid" to seriesId)
            add("server" to server)
            if (!seasonId.isNullOrBlank()) add("season_id" to seasonId)
            if (seasonNumber != null) add("season" to seasonNumber.toString())
        }
        val resp = authedRequest(
            segments = listOf("mediaserver", "season-episodes"),
            query = q,
        ).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        return extractArray(resp.body).mapNotNull { parseMediaServerBrowseItem(it, defaultServer = server) }
    }

    /**
     * 查询媒体服务器音乐专辑下的全部音频曲目（与 Web 本地/Emby/Navidrome 契约对齐）：
     * - Navidrome 优先调用 `GET /api/v1/mediaserver/season-episodes`；
     * - MoviePilot Local / Emby / Jellyfin / Plex 等服务分页调用 `GET /api/v1/mediaserver/browse?parent_id=...&item_type=Audio`；
     * - 若 browse 返回空，再回退 `season-episodes` 兼容旧服务。
     */
    suspend fun fetchMediaServerAlbumTracks(
        albumId: String,
        server: String,
        serverType: String = "",
    ): List<MediaServerBrowseItemDto> {
        val cleanAlbumId = albumId.trim()
        val cleanServer = server.trim()
        if (cleanAlbumId.isEmpty() || cleanServer.isEmpty()) return emptyList()

        if (prefersSeasonEpisodesForAlbumTracks(serverType)) {
            val direct = fetchMediaServerSeasonEpisodes(seriesId = cleanAlbumId, server = cleanServer)
            if (direct.isNotEmpty()) return filterAndSortAlbumTracks(direct)
        }

        val pageSize = 100
        var startIndex = 0
        val collected = mutableListOf<MediaServerBrowseItemDto>()
        for (page in 0 until 20) {
            val q = listOf(
                "server" to cleanServer,
                "parent_id" to cleanAlbumId,
                "item_type" to "Audio",
                "start_index" to startIndex.toString(),
                "limit" to pageSize.toString(),
            )
            val resp = authedRequest(
                segments = listOf("mediaserver", "browse"),
                query = q,
                cancellable = true,
            ).getOrNull() ?: break
            if (resp.status !in 200..299) break
            val parsed = parseOnDefault {
                val root = extractObject(resp.body) ?: return@parseOnDefault MediaServerBrowsePageDto()
                val rawItems = root["items"].asArr() ?: extractArray(resp.body)
                val total = root.int("total_count") ?: root.int("total") ?: rawItems.size
                val hasMore = root.bool("has_more") ?: (startIndex + rawItems.size < total)
                val items = rawItems.mapNotNull { el -> parseMediaServerBrowseItem(el, defaultServer = cleanServer) }
                MediaServerBrowsePageDto(
                    items = items,
                    totalCount = total,
                    hasMore = hasMore,
                    nextStartIndex = root.int("next_start_index") ?: (startIndex + rawItems.size),
                )
            }
            if (parsed.items.isEmpty()) break
            collected += parsed.items
            if (!parsed.hasMore || parsed.nextStartIndex <= startIndex) break
            startIndex = parsed.nextStartIndex
        }

        val sorted = filterAndSortAlbumTracks(collected)
        if (sorted.isNotEmpty()) return sorted

        if (!prefersSeasonEpisodesForAlbumTracks(serverType)) {
            val fallback = fetchMediaServerSeasonEpisodes(seriesId = cleanAlbumId, server = cleanServer)
            if (fallback.isNotEmpty()) return filterAndSortAlbumTracks(fallback)
        }
        return emptyList()
    }

    /** 为继续观看等单集播放入口补全同季分集列表与当前条目索引；非单集或不足两集返回 null。 */
    suspend fun fetchSiblingEpisodesForPlayback(
        itemId: String,
        server: String?,
    ): Triple<MediaServerItemDetailDto, List<MediaServerBrowseItemDto>, Int>? {
        val cleanId = itemId.trim()
        if (cleanId.isEmpty()) return null
        val detail = fetchMediaServerItemDetail(cleanId, server.orEmpty(), enrichMetadata = false) ?: return null
        if (!detail.itemType.equals("Episode", ignoreCase = true)) return null
        val seriesId = detail.seriesId?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val resolvedServer = detail.server.ifBlank { server.orEmpty() }
        val episodes = fetchMediaServerSeasonEpisodes(
            seriesId = seriesId,
            server = resolvedServer,
            seasonId = detail.seasonId,
            seasonNumber = detail.seasonNumber,
        )
        if (episodes.size <= 1) return null
        val targetIds = setOf(detail.itemId.trim(), cleanId).filter { it.isNotEmpty() }.toSet()
        val matchedIndex = episodes.indexOfFirst { it.itemId.trim() in targetIds }
        if (matchedIndex < 0) return null
        return Triple(detail, episodes, matchedIndex)
    }

    /**
     * 拉取媒体服务器条目的「类似作品」列表：
     * 按 `/tmdb/similar` -> `/tmdb/recommend` -> `/douban/recommend` -> `/mediaserver/browse` 同风格回退顺序聚合。
     */
    suspend fun fetchSimilarMediaForServerItem(detail: MediaServerItemDetailDto): List<MediaCardItem> {
        val typeName = if (isTvType(detail.mediaType.ifBlank { detail.itemType })) "电视剧" else "电影"
        var candidates = emptyList<MediaCardItem>()

        val tmdbId = detail.tmdbId?.trim()?.takeIf { it.isNotBlank() && it != "0" }
            ?: (if (normalizeMediaSource(detail.mediaSource) == "themoviedb") detail.mediaId?.trim()?.takeIf { it.isNotBlank() } else null)
        val doubanId = detail.doubanId?.trim()?.takeIf { it.isNotBlank() && it != "0" }
            ?: (if (normalizeMediaSource(detail.mediaSource) == "douban") detail.mediaId?.trim()?.takeIf { it.isNotBlank() } else null)

        if (tmdbId != null) {
            candidates = fetchMediaList(
                listOf("tmdb", "similar", tmdbId, typeName),
                listOf("page" to "1", "count" to "20"),
            )
            if (candidates.isEmpty()) {
                candidates = fetchMediaList(
                    listOf("tmdb", "recommend", tmdbId, typeName),
                    listOf("page" to "1", "count" to "20"),
                )
            }
        }
        if (candidates.isEmpty() && doubanId != null) {
            candidates = fetchMediaList(
                listOf("douban", "recommend", doubanId, typeName),
                listOf("page" to "1", "count" to "20"),
            )
        }
        if (candidates.isEmpty() && detail.server.isNotBlank()) {
            val browsePage = fetchMediaServerBrowse(
                server = detail.server,
                genre = detail.genres.firstOrNull().orEmpty(),
                itemType = if (typeName == "电视剧") "Series" else "Movie",
                limit = 20,
            )
            candidates = browsePage.items
                .filter { it.itemId != detail.itemId && it.itemId != detail.seriesId }
                .map { cand ->
                    MediaCardItem(
                        title = cand.title,
                        year = cand.year,
                        type = typeName,
                        overview = cand.overview,
                        posterPath = cand.poster ?: cand.imageUrl,
                        backdropPath = cand.backdrop ?: cand.thumb,
                        voteAverage = cand.userRating,
                        source = if (cand.tmdbId != null) "themoviedb" else cand.server.ifBlank { detail.server },
                        tmdbId = cand.tmdbId,
                        mediaId = cand.mediaId ?: cand.tmdbId?.toString() ?: cand.itemId,
                        serverItemId = cand.itemId,
                        serverName = cand.server.ifBlank { detail.server },
                        serverType = cand.serverType.ifBlank { detail.serverType },
                        inLibrary = true,
                    )
                }
        }
        val selfTitle = detail.seriesName.ifBlank { detail.title }
        return candidates
            .filterNot { c ->
                (tmdbId != null && c.tmdbId?.toString() == tmdbId) ||
                    (doubanId != null && c.doubanId == doubanId) ||
                    (c.title == selfTitle && (detail.year.isBlank() || c.year == detail.year))
            }
            .distinctBy { it.resolvedId }
            .take(20)
    }

    /** 读取 STRM 直连播放设置。 */
    private fun isStrmDirectPlayEnabled(): Boolean =
        runCatching {
            appContext.getSharedPreferences("mp_playback_prefs_v1", Context.MODE_PRIVATE)
                .getBoolean("strm_direct_play", true)
        }.getOrDefault(true)

    /** 读取媒体服务器直连播放设置。 */
    private fun isServerDirectPlayEnabled(): Boolean =
        runCatching {
            appContext.getSharedPreferences("mp_playback_prefs_v1", Context.MODE_PRIVATE)
                .getBoolean("server_direct_play", true)
        }.getOrDefault(true)

    /** 汇总选中的播放地址、请求头及回退候选线路。 */
    private data class ResolvedPlaybackRoutes(
        val activeUrl: String,
        val activeRouteKind: String,
        val activeHeaders: Map<String, String>,
        val streamHeaders: Map<String, String>,
        val proxyFallbackUrl: String?,
        val fallbackRoutes: List<PlaybackRouteDto>,
        val candidates: List<PlaybackRouteDto>,
    )

    /** 从播放清单解析可选线路与代理回退地址。 */
    private suspend fun resolveManifestRoutes(
        obj: JsonObject,
        auth: SessionState.Authenticated,
        sameOriginUrl: String,
        parsedStrm: ParsedStrmStream?,
        sameOriginHeaders: Map<String, String>,
        serverName: String,
    ): ResolvedPlaybackRoutes {
        val parsedStrmUrl = parsedStrm?.url
        val candidates = mutableListOf<PlaybackRouteDto>()
        obj["playback_routes"].asArr().orEmpty().forEach { el ->
            val ro = el.asObj() ?: return@forEach
            val kind = ro.str("kind")?.trim().orEmpty()
            val rawRouteUrl = ro.str("url")?.trim().orEmpty()
            if (kind.isEmpty() || rawRouteUrl.isEmpty()) return@forEach
            val resolvedUrl = if (kind == "mp_proxy") {
                resolveSameOriginUrl(auth.serverUrl, rawRouteUrl)
            } else {
                rawRouteUrl
            }
            if (kind == "mp_proxy" && !RustCoreBridge.containsUrl(auth.serverUrl, resolvedUrl)) return@forEach
            val hdrs = buildMap<String, String> {
                if (kind == "strm_direct" && resolvedUrl == parsedStrm?.url) putAll(parsedStrm.headers)
                ro["headers"].asObj()?.let { ho ->
                    ho.keys.forEach { hk ->
                        val s = ho.str(hk)?.trim().orEmpty()
                        if (hk.isNotBlank() && s.isNotBlank()) put(hk, s)
                    }
                }
            }
            candidates += PlaybackRouteDto(
                kind = kind,
                url = resolvedUrl,
                probeUrl = ro.str("probe_url")?.takeIf { it.isNotBlank() },
                headers = hdrs,
                priority = ro.int("priority") ?: 100,
                requiresSameOriginAuth = ro.bool("requires_same_origin_auth") ?: (kind == "mp_proxy"),
            )
        }
        if (!parsedStrmUrl.isNullOrBlank() && candidates.none { it.kind == "strm_direct" }) {
            candidates += PlaybackRouteDto(
                kind = "strm_direct",
                url = parsedStrmUrl,
                headers = parsedStrm.headers,
                priority = 10,
            )
        }
        if (candidates.none { it.kind == "mp_proxy" }) {
            candidates += PlaybackRouteDto(
                kind = "mp_proxy",
                url = sameOriginUrl,
                priority = 100,
                requiresSameOriginAuth = true,
            )
        }

        val plan = playbackRouteResolver.resolve(
            server = serverName,
            routes = candidates,
            preferStrmDirect = isStrmDirectPlayEnabled(),
            preferServerDirect = isServerDirectPlayEnabled(),
            allowSelfSignedTls = secretStore.allowSelfSignedTls,
        )
        if (plan != null) {
            val active = plan.active
            val isProxy = active.kind == "mp_proxy" || RustCoreBridge.containsUrl(auth.serverUrl, active.url)
            val activeHeaders = if (isProxy) sameOriginHeaders else active.headers
            val streamHeaders = if (isProxy) emptyMap() else active.headers
            val proxyFallback = plan.fallbacks.lastOrNull { it.kind == "mp_proxy" }?.url
                ?: sameOriginUrl.takeIf { active.url != it }
            return ResolvedPlaybackRoutes(
                activeUrl = active.url,
                activeRouteKind = active.kind,
                activeHeaders = activeHeaders,
                streamHeaders = streamHeaders,
                proxyFallbackUrl = proxyFallback,
                fallbackRoutes = plan.fallbacks,
                candidates = candidates,
            )
        }

        val useStrmDirect = parsedStrmUrl != null && isStrmDirectPlayEnabled()
        val activeUrl = if (useStrmDirect) parsedStrmUrl!! else sameOriginUrl
        val isSame = RustCoreBridge.containsUrl(auth.serverUrl, activeUrl)
        return ResolvedPlaybackRoutes(
            activeUrl = activeUrl,
            activeRouteKind = if (useStrmDirect) "strm_direct" else "mp_proxy",
            activeHeaders = if (isSame) sameOriginHeaders else parsedStrm?.headers.orEmpty(),
            streamHeaders = if (useStrmDirect) parsedStrm?.headers.orEmpty() else emptyMap(),
            proxyFallbackUrl = if (useStrmDirect && activeUrl != sameOriginUrl) sameOriginUrl else null,
            fallbackRoutes = if (useStrmDirect && activeUrl != sameOriginUrl) {
                listOf(PlaybackRouteDto(kind = "mp_proxy", url = sameOriginUrl, priority = 100, requiresSameOriginAuth = true))
            } else {
                emptyList()
            },
            candidates = candidates,
        )
    }

    /** 构造 MP 存储文件下载地址；本地文件可用 POST + Range 头做随机读取，无需服务端新增接口。 */
    fun storageDownloadUrl(): String? {
        val auth = _session.value as? SessionState.Authenticated ?: return null
        return RustCoreBridge.buildEndpointUrl(auth.serverUrl, listOf("storage", "download"))
    }

    /** 仅由清单开启受控模式。认证变更及明确拒绝是终态，网络异常不能推迟截止。 */
    private fun localLease(obj: JsonObject, auth: SessionState.Authenticated, opened: Long): LocalPlaybackLease? {
        val grant = obj["playback_lease"].asObj() ?: return null
        val id = obj.str("play_session_id").orEmpty()
        val duration = grant.int("remaining_ms")?.takeIf { it in 1..15000 && id.isNotBlank() } ?: 0
        return LocalPlaybackLease(opened + duration, grant.str("reason")) { action, seq, pos ->
            val body = action?.let {
                buildJsonObject {
                    put("action", it)
                    put("sequence", seq)
                    put("position_ms", pos.coerceAtLeast(0))
                }.toString()
            }
            val result = authedRequest(
                listOf("mediaserver", "playback", id), method = if (body == null) "GET" else "POST",
                body = body, expectedSession = auth, callTimeoutSeconds = if (body == null) 13L else 4L,
                cancellable = true,
            ).getOrNull()
            if (_session.value !== auth || result?.status in listOf(401, 403, 404)) {
                PlaybackReceipt("stopped", 0, "播放授权已失效")
            } else if (result?.status == 200) {
                extractObject(result.body)?.let {
                    PlaybackReceipt(it.str("state").orEmpty(), it.int("remaining_ms")?.toLong() ?: 0, it.str("reason"))
                }
            } else null
        }
    }

    /** 拉取媒体服务器真实直放流与外挂字幕清单（`GET /api/v1/mediaserver/stream-info`）；优先直连可达路由，失败自动回退后台中转。 */
    suspend fun fetchVideoStreamInfo(
        itemId: String,
        server: String? = null,
        mediaSourceId: String? = null,
    ): MediaPlaybackManifestDto? {
        val auth = _session.value as? SessionState.Authenticated ?: return null
        val q = buildList {
            add("itemid" to itemId)
            if (!server.isNullOrBlank()) add("server" to server)
            if (!mediaSourceId.isNullOrBlank()) add("media_source_id" to mediaSourceId)
        }
        if (server == LOCAL_LIBRARY || server.isNullOrBlank()) {
            playbackProgressReporter.beforeManifest(this, itemId)
            if (_session.value !== auth) return null
        }
        val opened = playbackElapsedMs()
        val resp = authedRequest(
            segments = listOf("mediaserver", "stream-info"),
            expectedSession = auth,
            query = q + ("playback_control" to "1"),
            extraHeaders = playbackProgressReporter.clientHeaders(),
        ).getOrNull() ?: return null
        if (resp.status !in 200..299 || _session.value !== auth) return null
        playbackProgressReporter.flushPendingStops(this)
        val obj = extractObject(resp.body) ?: return null
        val rawUrl = obj.str("content_url")?.takeIf { it.isNotBlank() } ?: return null
        val sameOriginUrl = resolveSameOriginUrl(auth.serverUrl, rawUrl)
        val parsedStrm = obj.str("strm_url")
            ?.takeIf { it.isNotBlank() }
            ?.let { RustCoreBridge.parseStrm(it) }
        val sameOriginHeaders = buildPlaybackHeaders(sameOriginUrl)
        val resolvedServer = obj.str("server") ?: server.orEmpty()
        if (resolvedServer == LOCAL_LIBRARY) playbackStorageKey(auth)?.let {
            playbackProgressReporter.resetLibrary(it, obj.str("item_id") ?: itemId, obj.str("play_session_id"))
        }
        val resolvedRoutes = resolveManifestRoutes(
            obj = obj,
            auth = auth,
            sameOriginUrl = sameOriginUrl,
            parsedStrm = parsedStrm,
            sameOriginHeaders = sameOriginHeaders,
            serverName = resolvedServer,
        )
        val subs = obj["subtitles"].asArr().orEmpty().mapNotNull { el ->
            val so = el.asObj() ?: return@mapNotNull null
            val su = so.str("url")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            MediaStreamSubtitleDto(
                subtitleId = so.str("subtitle_id") ?: so.str("id").orEmpty(),
                title = so.str("title") ?: so.str("display_title") ?: so.str("language") ?: "外挂字幕",
                language = so.str("language").orEmpty(),
                url = resolveSameOriginUrl(auth.serverUrl, su),
            )
        }
        val lyricsUrl = obj.str("lyrics_url")?.takeIf { it.isNotBlank() }?.let { resolveSameOriginUrl(auth.serverUrl, it) }
        return MediaPlaybackManifestDto(
            itemId = obj.str("item_id") ?: itemId,
            server = resolvedServer,
            serverType = obj.str("server_type").orEmpty(),
            mediaSourceId = obj.str("media_source_id") ?: mediaSourceId,
            playbackLease = localLease(obj, auth, opened),
            playSessionId = obj.str("play_session_id")?.takeIf { it.isNotBlank() },
            progressSyncMode = obj.str("progress_sync_mode")?.takeIf { it.isNotBlank() },
            mediaType = obj.str("media_type") ?: "video",
            title = obj.str("title").orEmpty(),
            contentUrl = resolvedRoutes.activeUrl,
            strmUrl = parsedStrm?.url ?: resolvedRoutes.candidates.firstOrNull { it.kind == "strm_direct" }?.url,
            proxyFallbackUrl = resolvedRoutes.proxyFallbackUrl,
            originUrl = auth.serverUrl,
            subtitles = subs,
            chapters = obj["chapters"].asArr().orEmpty().mapNotNull { entry ->
                val chapter = entry.asObj() ?: return@mapNotNull null
                val start = chapter.lng("start_ms")?.takeIf { it >= 0L } ?: return@mapNotNull null
                PlaybackChapterDto(
                    startMs = start,
                    title = chapter.str("title").orEmpty(),
                    imageUrl = chapter.str("image_url"),
                    previewOnly = chapter.bool("preview_only"),
                )
            }.distinctBy { it.startMs }.sortedBy { it.startMs },
            lyricsUrl = lyricsUrl,
            durationMs = obj.lng("duration_ms") ?: ((obj.dbl("duration") ?: 0.0) * 1000.0).toLong(),
            resumePositionMs = obj.lng("position_ms") ?: obj.lng("resume_position_ms") ?: 0L,
            headers = resolvedRoutes.activeHeaders,
            sameOriginHeaders = sameOriginHeaders,
            streamHeaders = resolvedRoutes.streamHeaders,
            activeRouteKind = resolvedRoutes.activeRouteKind,
            fallbackRoutes = resolvedRoutes.fallbackRoutes,
            playbackRoutes = resolvedRoutes.candidates,
            danmakuEnabled = obj.bool("danmaku_enabled") ?: false,
            seriesName = obj.str("series_name")?.takeIf { it.isNotBlank() },
            seasonNumber = obj.lng("season_number")?.toInt(),
            episodeNumber = obj.lng("episode_number")?.toInt(),
            year = obj.lng("year")?.toInt(),
            tmdbId = obj.str("tmdb_id")?.takeIf { it.isNotBlank() },
            fileName = obj.str("file_name")?.takeIf { it.isNotBlank() },
            fileSize = obj.lng("file_size"),
        )
    }

    /** 拉取音乐曲目媒体服务器音频流与同步 LRC 歌词（`POST /api/v1/mediaserver/stream-info/music`）。 */
    suspend fun fetchMusicStreamInfo(
        title: String,
        artist: String? = null,
        album: String? = null,
    ): MediaPlaybackManifestDto? {
        val auth = _session.value as? SessionState.Authenticated ?: return null
        val parts = mutableListOf("\"title\":\"${esc(title)}\"")
        if (!artist.isNullOrBlank()) parts += "\"artist\":\"${esc(artist)}\""
        if (!album.isNullOrBlank()) parts += "\"album\":\"${esc(album)}\""
        val opened = playbackElapsedMs()
        val resp = authedRequest(
            segments = listOf("mediaserver", "stream-info", "music"),
            query = listOf("playback_control" to "1"), expectedSession = auth,
            method = "POST",
            body = "{${parts.joinToString(",")}}",
            extraHeaders = playbackProgressReporter.clientHeaders(),
        ).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        playbackProgressReporter.flushPendingStops(this)
        val obj = extractObject(resp.body) ?: return null
        val rawUrl = obj.str("content_url")?.takeIf { it.isNotBlank() } ?: return null
        val sameOriginUrl = resolveSameOriginUrl(auth.serverUrl, rawUrl)
        val parsedStrm = obj.str("strm_url")
            ?.takeIf { it.isNotBlank() }
            ?.let { RustCoreBridge.parseStrm(it) }
        val sameOriginHeaders = buildPlaybackHeaders(sameOriginUrl)
        val resolvedServer = obj.str("server").orEmpty()
        val resolvedRoutes = resolveManifestRoutes(
            obj = obj,
            auth = auth,
            sameOriginUrl = sameOriginUrl,
            parsedStrm = parsedStrm,
            sameOriginHeaders = sameOriginHeaders,
            serverName = resolvedServer,
        )
        val lyricsUrl = obj.str("lyrics_url")?.takeIf { it.isNotBlank() }?.let { resolveSameOriginUrl(auth.serverUrl, it) }
        return MediaPlaybackManifestDto(
            itemId = obj.str("item_id").orEmpty(),
            server = resolvedServer,
            serverType = obj.str("server_type").orEmpty(),
            mediaSourceId = obj.str("media_source_id"),
            playbackLease = localLease(obj, auth, opened),
            playSessionId = obj.str("play_session_id")?.takeIf { it.isNotBlank() },
            progressSyncMode = obj.str("progress_sync_mode")?.takeIf { it.isNotBlank() },
            mediaType = "audio",
            title = obj.str("title") ?: title,
            contentUrl = resolvedRoutes.activeUrl,
            strmUrl = parsedStrm?.url ?: resolvedRoutes.candidates.firstOrNull { it.kind == "strm_direct" }?.url,
            proxyFallbackUrl = resolvedRoutes.proxyFallbackUrl,
            originUrl = auth.serverUrl,
            lyricsUrl = lyricsUrl,
            durationMs = obj.lng("duration_ms") ?: 0L,
            headers = resolvedRoutes.activeHeaders,
            sameOriginHeaders = sameOriginHeaders,
            streamHeaders = resolvedRoutes.streamHeaders,
            activeRouteKind = resolvedRoutes.activeRouteKind,
            fallbackRoutes = resolvedRoutes.fallbackRoutes,
            playbackRoutes = resolvedRoutes.candidates,
            danmakuEnabled = obj.bool("danmaku_enabled") ?: false,
            seriesName = obj.str("series_name")?.takeIf { it.isNotBlank() },
            seasonNumber = obj.lng("season_number")?.toInt(),
            episodeNumber = obj.lng("episode_number")?.toInt(),
            year = obj.lng("year")?.toInt(),
            tmdbId = obj.str("tmdb_id")?.takeIf { it.isNotBlank() },
            fileName = obj.str("file_name")?.takeIf { it.isNotBlank() },
            fileSize = obj.lng("file_size"),
        )
    }

    /** 下载同源 LRC 歌词或字幕文本（附带 Bearer 令牌与资源 Cookie）。 */
    suspend fun downloadSameOriginText(url: String): String? {
        val auth = _session.value as? SessionState.Authenticated ?: return null
        if (!RustCoreBridge.containsUrl(auth.serverUrl, url)) return null
        val resp = runCatching {
            transport.execute(url = url, method = "GET", token = auth.token, cookieRequest = captureRequestCookies(auth))
        }.getOrNull() ?: return null
        return if (resp.status in 200..299 && resp.body.isNotBlank()) resp.body else null
    }

    /** 为本地或支持渐进流式的远端存储（SMB / OpenList / 阿里云盘 / 115 等）音视频文件签发短期 Range 流票据（`POST /api/v1/mediaserver/stream-ticket`），实现边加载边播放。 */
    suspend fun createStorageStreamTicket(
        storage: String,
        path: String,
        fileName: String,
        mediaType: String,
    ): String? {
        val cleanStorage = storage.trim().ifBlank { "local" }
        val cleanPath = path.trim()
        if (cleanPath.isBlank()) return null
        val resolvedName = fileName.trim().ifBlank { cleanPath.substringAfterLast('/') }
        val ext = resolvedName.substringAfterLast('.', "")
        val normalizedType = if (mediaType.equals("audio", ignoreCase = true)) "audio" else "video"
        val payload = """{"file":{"storage":"${esc(cleanStorage)}","type":"file","path":"${esc(cleanPath)}","name":"${esc(resolvedName)}","extension":"${esc(ext)}"},"media_type":"$normalizedType"}"""
        val resp = runCatching {
            authedRequest(listOf("mediaserver", "stream-ticket"), method = "POST", body = payload).getOrNull()
        }.getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val obj = extractObject(resp.body) ?: return null
        return obj.str("item_id")?.takeIf { it.isNotBlank() }
    }

    /** 兼容旧调用签名（本地存储流票据）。 */
    suspend fun createLocalStreamTicket(
        path: String,
        fileName: String,
        mediaType: String,
    ): String? = createStorageStreamTicket("local", path, fileName, mediaType)

    /** 下载本地或云盘存储文件至应用受管缓存目录供 MPV 本地播放（云盘或旧版后端兼容回退）。 */
    suspend fun downloadStorageFileToCache(
        storage: String,
        path: String,
        destFile: java.io.File,
    ): java.io.File? {
        val auth = _session.value as? SessionState.Authenticated ?: return null
        val url = RustCoreBridge.buildEndpointUrl(auth.serverUrl, listOf("storage", "download"))
        val fileName = path.substringAfterLast('/').ifBlank { destFile.name }
        val ext = fileName.substringAfterLast('.', "")
        val payload = """{"storage":"${esc(storage)}","type":"file","path":"${esc(path)}","name":"${esc(fileName)}","extension":"${esc(ext)}"}"""
        val ok = runCatching {
            transport.downloadToFile(url = url, method = "POST", token = auth.token, body = payload, destFile = destFile,
                cookieRequest = captureRequestCookies(auth))
        }.getOrDefault(false)
        return if (ok) destFile else null
    }

    /**
     * 解析并准备存储音视频文件起播源：
     * - 所有非 `.strm` 音视频文件严格通过 `POST /api/v1/mediaserver/stream-ticket` + `stream-info` 获取 HTTP Range 流地址，
     *   边加载边播放，严禁回退 `POST /api/v1/storage/download` 整文件落盘（避免在服务端临时目录与客户端缓存产生大体积媒体副本）；
     * - 仅远端 `.strm` 轻量文本指针文件（`<= 64 KB`）在无流票据时读取直链并立即删除临时指针文件。
     * - 在公开目录解析一次旧类型首项；票据和回退复用精确身份，服务会话变更后停止回写。
     */
    suspend fun resolveStoragePlayback(
        storage: String,
        path: String,
        destFile: java.io.File,
        fallbackKind: String? = null,
    ): ResolvedStoragePlaybackDto? {
        val auth = _session.value as? SessionState.Authenticated ?: return null
        val fileName = path.substringAfterLast('/').ifBlank { destFile.name }
        val detectedKind = fallbackKind ?: RustCoreBridge.detectMediaKind(path, false)
        val reference = storage.trim().ifBlank { "local" }
        val normalizedStorage = if (reference == "local") reference else {
            val catalog = fetchStorages()
            if (catalog.isEmpty()) return null
            StorageIdentity.resolve(catalog, reference)
        }
        if (_session.value != auth) return null
        val isStrm = RustCoreBridge.isStrmPath(fileName) || RustCoreBridge.isStrmPath(path)
        val shouldTryStreamTicket =
            normalizedStorage == "local" || !isStrm
        if (shouldTryStreamTicket) {
            val ticketId = createStorageStreamTicket(
                storage = normalizedStorage,
                path = path,
                fileName = fileName,
                mediaType = if (detectedKind == "audio") "audio" else "video",
            )
            if (_session.value != auth) return null
            if (!ticketId.isNullOrBlank()) {
                val manifest = fetchVideoStreamInfo(itemId = ticketId, server = null)
                if (_session.value != auth) return null
                if (manifest != null && manifest.contentUrl.isNotBlank()) {
                    val isStrmDirect = manifest.activeRouteKind == "strm_direct"
                    return ResolvedStoragePlaybackDto(
                        url = manifest.contentUrl,
                        isAudio = manifest.mediaType.equals("audio", ignoreCase = true) || detectedKind == "audio",
                        headers = manifest.headers,
                        sameOriginHeaders = manifest.sameOriginHeaders,
                        streamHeaders = manifest.streamHeaders,
                        originUrl = manifest.originUrl,
                        proxyFallbackUrl = manifest.proxyFallbackUrl,
                        activeRouteKind = manifest.activeRouteKind,
                        fallbackRoutes = manifest.fallbackRoutes,
                        itemId = manifest.itemId,
                        lyricsUrl = manifest.lyricsUrl,
                        title = manifest.title,
                        tempFilePath = null,
                        isStrmDirect = isStrmDirect,
                        fileName = manifest.fileName ?: fileName,
                        strmUrl = manifest.strmUrl,
                    )
                }
            }
        }

        if (!isStrm) {
            return null
        }

        val downloaded = downloadStorageFileToCache(normalizedStorage, path, destFile) ?: return null
        if (_session.value != auth) { runCatching { downloaded.delete() }; return null }
        if (!downloaded.exists()) return null
        val rawBytes = runCatching {
            if (downloaded.length() in 1..65_536L) downloaded.readBytes() else null
        }.getOrNull()
        runCatching { downloaded.delete() }
        val bytes = rawBytes ?: return null
        val text = decodeStrmBytes(bytes) ?: return null
        val spec = RustCoreBridge.parseStrm(text, fileName) ?: return null
        return ResolvedStoragePlaybackDto(
            url = spec.url,
            isAudio = spec.mediaKind == "audio",
            streamHeaders = spec.headers,
            tempFilePath = null,
            isStrmDirect = true,
            activeRouteKind = "strm_direct",
            fileName = fileName,
            strmUrl = spec.url,
        )
    }

    /** 只发送自有库的最小播放事件，拒绝的旧序号与已停止会话不会再补报。 */
    internal suspend fun reportLibraryPlayback(entry: LibraryPlaybackProgress, auth: SessionState.Authenticated): LibraryReport {
        val body = buildJsonObject {
            put("server", LOCAL_LIBRARY)
            put("item_id", entry.item)
            put("play_session_id", entry.session)
            entry.source?.let { put("media_source_id", it) }
            put("seq", entry.seq)
            put("state", entry.state)
            put("position_ms", entry.position)
            entry.duration?.let { put("duration_ms", it) }
            put("is_paused", entry.state == "paused" || entry.state == "stopped")
        }
        val response = authedRequest(
            listOf("mediaserver", "progress"), method = "POST", body = body.toString(),
            expectedSession = auth, callTimeoutSeconds = 3L, cancellable = true,
        ).getOrNull() ?: return LibraryReport.RETRY
        if (response.status in 400..499 && response.status !in setOf(401, 408, 425, 429)) return LibraryReport.REJECTED
        if (response.status !in 200..299) return LibraryReport.RETRY
        val receipt = runCatching { json.parseToJsonElement(response.body).asObj() }.getOrNull()
        return when (receipt?.get("data")?.asObj()?.strictBoolean("reported")) {
            false -> LibraryReport.REJECTED
            true -> if (receipt.strictBoolean("success") == true) LibraryReport.RECORDED else LibraryReport.RETRY
            null -> LibraryReport.RETRY
        }
    }

    /** 回传当前播放位置、会话生命周期及轨道上下文到媒体服务器（`POST /api/v1/mediaserver/progress`）。 */
    suspend fun reportMediaPlaybackProgress(
        itemId: String,
        server: String,
        positionMs: Long,
        durationMs: Long,
        isPaused: Boolean,
        state: String,
        mediaSourceId: String? = null,
        eventName: String? = null,
        playSessionId: String? = null,
        clientId: String? = null,
        deviceName: String? = null,
        platform: String? = "Android",
        appVersion: String? = null,
        playMethod: String = "DirectPlay",
        playbackTimeMs: Long? = null,
        audioStreamIndex: Int? = null,
        subtitleStreamIndex: Int? = null,
        seq: Long? = null,
        expectedSession: SessionState.Authenticated? = null,
    ): Boolean {
        if (itemId.isBlank() || server.isBlank() || itemId.startsWith("file.") || itemId.startsWith("file:")) {
            return false
        }
        val fields = mutableListOf(
            """"item_id":"${esc(itemId)}"""",
            """"server":"${esc(server)}"""",
            """"position_ms":${positionMs.coerceAtLeast(0L)}""",
            """"is_paused":$isPaused""",
            """"state":"${esc(state)}"""",
            """"play_method":"${esc(playMethod)}"""",
        )
        if (durationMs > 0L) fields += """"duration_ms":$durationMs"""
        if (!mediaSourceId.isNullOrBlank()) fields += """"media_source_id":"${esc(mediaSourceId)}""""
        if (!eventName.isNullOrBlank()) fields += """"event_name":"${esc(eventName)}""""
        if (!playSessionId.isNullOrBlank()) fields += """"play_session_id":"${esc(playSessionId)}""""
        if (!clientId.isNullOrBlank()) fields += """"client_id":"${esc(clientId)}""""
        if (!deviceName.isNullOrBlank()) fields += """"device_name":"${esc(deviceName)}""""
        if (!platform.isNullOrBlank()) fields += """"platform":"${esc(platform)}""""
        if (!appVersion.isNullOrBlank()) fields += """"app_version":"${esc(appVersion)}""""
        if (playbackTimeMs != null && playbackTimeMs >= 0L) fields += """"playback_time_ms":$playbackTimeMs"""
        if (audioStreamIndex != null && audioStreamIndex >= 0) fields += """"audio_stream_index":$audioStreamIndex"""
        if (subtitleStreamIndex != null) fields += """"subtitle_stream_index":$subtitleStreamIndex"""
        if (seq != null && seq >= 0L) fields += """"seq":$seq"""
        val body = "{${fields.joinToString(",")}}"
        val resp = runCatching {
            authedRequest(listOf("mediaserver", "progress"), method = "POST", body = body, expectedSession = expectedSession).getOrNull()
        }.getOrNull() ?: return false
        if (resp.status !in 200..299) return false
        // 核验响应体中的 `success` 与 `data.reported` 字段，避免 Emby 写入失败仍被当作成功从而跳过离线重试
        val rootObj = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull() ?: return true
        val apiSuccess = rootObj.bool("success")
        if (apiSuccess == false) return false
        val dataObj = rootObj["data"]?.asObj()
        val reported = dataObj?.bool("reported")
        return reported ?: true
    }

    /** 查询当前用户在全部已启用媒体服务器上的账号绑定状态与同步模式（`GET /api/v1/mediaserver/account-bindings`）。 */
    suspend fun fetchMediaServerAccountBindings(): Result<List<MediaServerAccountBindingDto>> {
        val resp = authedRequest(listOf("mediaserver", "account-bindings"), cancellable = true).getOrElse {
            return Result.failure(it)
        }
        if (resp.status !in 200..299) {
            val err = parseApiErrorDetail(resp.body) ?: "加载媒体服务器绑定状态失败 (HTTP ${resp.status})"
            return Result.failure(IllegalStateException(err))
        }
        val items = parseOnDefault {
            extractArray(resp.body).mapNotNull { el ->
                val o = el.asObj() ?: return@mapNotNull null
                parseMediaServerAccountBinding(o)
            }
        }
        return Result.success(items)
    }

    /** 使用账号密码或 Plex Token 一次性换取加密个人令牌并绑定到当前用户（绝不在本地保存密码）。 */
    suspend fun bindMediaServerAccount(
        server: String,
        username: String? = null,
        password: String? = null,
        token: String? = null,
    ): Result<MediaServerAccountBindingDto> {
        val fields = mutableListOf(""""server":"${esc(server)}"""")
        if (!token.isNullOrBlank()) {
            fields += """"token":"${esc(token.trim())}""""
        } else {
            if (!username.isNullOrBlank()) fields += """"username":"${esc(username.trim())}""""
            if (!password.isNullOrEmpty()) fields += """"password":"${esc(password)}""""
        }
        val resp = authedRequest(
            segments = listOf("mediaserver", "account-bindings"),
            method = "POST",
            body = "{${fields.joinToString(",")}}",
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            val err = parseApiErrorDetail(resp.body) ?: "媒体服务器账号验证失败，请检查凭据"
            return Result.failure(IllegalStateException(err))
        }
        val obj = extractObject(resp.body)
            ?: return Result.failure(IllegalStateException("绑定响应格式异常"))
        val dto = parseMediaServerAccountBinding(obj)
            ?: return Result.failure(IllegalStateException("绑定响应缺少服务器标识"))
        invalidateMediaServerDiscoveryCache()
        return Result.success(dto)
    }

    /** 解除当前用户在指定媒体服务器上的个人令牌绑定（`DELETE /api/v1/mediaserver/account-bindings/{server}`）。 */
    suspend fun unbindMediaServerAccount(server: String): Result<String> {
        val clean = server.trim()
        if (clean.isEmpty() || clean == "." || clean == ".." || '/' in clean || '\\' in clean) {
            return Result.failure(IllegalArgumentException("媒体服务器名称格式无效"))
        }
        val resp = authedRequest(
            segments = listOf("mediaserver", "account-bindings", clean),
            method = "DELETE",
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            val err = parseApiErrorDetail(resp.body) ?: "解绑媒体服务器账号失败"
            return Result.failure(IllegalStateException(err))
        }
        val msg = runCatching { json.parseToJsonElement(resp.body).asObj()?.str("message") }.getOrNull()
            ?: "已解除账号绑定"
        invalidateMediaServerDiscoveryCache()
        return Result.success(msg)
    }

    /** 提取接口错误响应中的详情文本。 */
    private fun parseApiErrorDetail(rawBody: String): String? {
        val obj = runCatching { json.parseToJsonElement(rawBody).asObj() }.getOrNull() ?: return null
        return obj.str("detail")?.takeIf { it.isNotBlank() }
            ?: obj.str("message")?.takeIf { it.isNotBlank() }
    }

    /** 将媒体服务器账号绑定结果转换为客户端模型。 */
    private fun parseMediaServerAccountBinding(o: JsonObject): MediaServerAccountBindingDto? {
        val srv = o.str("server")?.takeIf { it.isNotBlank() } ?: return null
        val srvType = o.str("server_type").orEmpty()
        return MediaServerAccountBindingDto(
            server = srv,
            serverType = srvType,
            syncMode = o.str("sync_mode") ?: "none",
            supportsBinding = o.bool("supports_binding") ?: false,
            bound = o.bool("bound") ?: false,
            status = o.str("status") ?: "unsupported",
            remoteUsername = o.str("remote_username")?.takeIf { it.isNotBlank() },
            source = o.str("source")?.takeIf { it.isNotBlank() },
            updatedAt = o.lng("updated_at"),
        )
    }

    /** 执行同源按钮动作；绑定加载页面的认证代次，取消或迟到成功不得刷新新会话。 */
    suspend fun triggerPluginAction(
        api: String,
        method: String = "GET",
        paramsJson: String? = null,
        expectedSession: PluginFormSessionSnapshot? = capturePluginFormSession(),
    ): Pair<Boolean, String> {
        currentCoroutineContext().ensureActive()
        val auth = synchronized(sessionLock) { pluginFormAuth(expectedSession) } ?: return false to "页面会话已失效，请重新打开插件"
        val cleanApi = api.trim()
        val targetUrl = when {
            cleanApi.startsWith("http://") || cleanApi.startsWith("https://") -> {
                if (!RustCoreBridge.containsUrl(auth.serverUrl, cleanApi)) return false to "仅允许调用当前实例同源接口"
                cleanApi
            }
            cleanApi.startsWith("/api/") -> "${auth.serverUrl.trimEnd('/')}$cleanApi"
            cleanApi.startsWith("/") -> "${auth.serverUrl.trimEnd('/')}/api/v1$cleanApi"
            else -> "${auth.serverUrl.trimEnd('/')}/api/v1/$cleanApi"
        }
        val resp = try {
            transport.execute(
                url = targetUrl,
                method = method.uppercase(),
                token = auth.token,
                body = if (method.uppercase() in listOf("POST", "PUT", "PATCH")) paramsJson ?: "{}" else null,
                cookieRequest = captureRequestCookies(auth),
            )
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            return false to "请求失败"
        }
        currentCoroutineContext().ensureActive()
        return synchronized(sessionLock) {
            if (pluginFormAuth(expectedSession) == null) return@synchronized false to "页面会话已失效，请重新打开插件"
            val receipt = pluginActionReceipt(resp.status, resp.body)
            if (receipt.first) invalidateInstalledPluginListLocked(expectedSession)
            receipt
        }
    }

    /** 返回当前同源鉴权头（Authorization + Cookie + Cloudflare Access 网关令牌），专供 Media3 / MPV 播放与字幕预取复用。 */
    fun buildPlaybackHeaders(targetUrl: String): Map<String, String> = synchronized(sessionLock) {
        val auth = _session.value as? SessionState.Authenticated ?: return@synchronized emptyMap()
        if (!RustCoreBridge.containsUrl(auth.serverUrl, targetUrl)) return@synchronized emptyMap()
        val map = mutableMapOf<String, String>()
        if (auth.token.isNotBlank()) map["Authorization"] = "Bearer ${auth.token}"
        val cookies = transport.captureCookieRequest(targetUrl, auth.token)
        val rawCookie = transport.exportCookieHeader(targetUrl, cookies)
        val cfToken = cookies.cloudflareToken
        if (rawCookie.isNotBlank()) map["Cookie"] = rawCookie
        if (!cfToken.isNullOrBlank()) map["cf-access-token"] = cfToken
        map
    }

    /** 导出同源 Cookie 条目，专供 Vue 模块联邦插件隔离 WebView 写入 `CookieManager`。 */
    fun exportOriginCookieEntries(): List<String> = synchronized(sessionLock) {
        val auth = _session.value as? SessionState.Authenticated ?: return@synchronized emptyList()
        val baseUrl = "${auth.serverUrl.trimEnd('/')}/"
        transport.exportSetCookieEntries(baseUrl, transport.captureCookieRequest(baseUrl, auth.token))
    }

    /** 查询当前管理员实例环境变量中的匿名版本统计开关与服务地址（失败返回 `null`）。 */
    suspend fun fetchUsageReportingConfig(): Pair<Boolean, String>? {
        val resp = authedRequest(listOf("system", "env")).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val data = extractObject(resp.body) ?: return null
        val enabled = data.bool("USAGE_STATISTIC_SHARE") == true
        val rawHost = data.str("MP_SERVER_HOST")?.trim().orEmpty()
        return enabled to rawHost.ifEmpty { "https://movie-pilot.org" }
    }

    /** 将实例内相对路径补全为绝对地址，保留其他完整链接。 */
    internal fun resolveSameOriginUrl(serverUrl: String, raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return ""
        RustCoreBridge.rebaseInstanceApiUrl(serverUrl, trimmed)?.let { return it }
        if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) return trimmed
        val base = serverUrl.trimEnd('/')
        return if (trimmed.startsWith("/")) "$base$trimmed" else "$base/$trimmed"
    }

    // ==================== 手动整理（1:1 对齐 iOS target-path / history / preview / manual） ====================

    /** 为手动整理请求匹配目标目录和整理参数。 */
    suspend fun matchManualTransferTargetPath(payloadJson: String): ManualTransferTargetHintDto? {
        val resp = authedRequest(
            segments = listOf("transfer", "manual", "target-path"),
            method = "POST",
            body = payloadJson,
        ).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val data = extractObject(resp.body) ?: return null
        return ManualTransferTargetHintDto(
            targetStorage = data.str("target_storage") ?: data.str("library_storage") ?: "",
            targetPath = data.str("target_path") ?: data.str("library_path") ?: "",
            transferType = data.str("transfer_type") ?: "",
            scrape = data.bool("scrape"),
            libraryTypeFolder = data.bool("library_type_folder"),
            libraryCategoryFolder = data.bool("library_category_folder"),
        )
    }

    /** 查询手动整理关联的历史次数及重新整理提示。 */
    suspend fun matchManualTransferHistory(payloadJson: String): ManualTransferHistoryHintDto? {
        val resp = authedRequest(
            segments = listOf("transfer", "manual", "history"),
            method = "POST",
            body = payloadJson,
        ).getOrNull() ?: return null
        if (resp.status !in 200..299) return null
        val data = extractObject(resp.body) ?: return null
        return ManualTransferHistoryHintDto(
            historyCount = data.int("history_count") ?: data.int("count") ?: 0,
            reorganize = data.bool("reorganize") ?: false,
        )
    }

    /** 保留服务端逐条结果与原始文案，界面负责本地回退提示。 */
    suspend fun executeManualTransfer(
        payloadJson: String,
        preview: Boolean,
        background: Boolean,
    ): Triple<Boolean, String, List<ManualTransferPreviewItemDto>> {
        val resp = authedRequest(
            segments = listOf("transfer", "manual"),
            method = "POST",
            query = listOf("background" to (if (preview) "false" else background.toString())),
            body = payloadJson,
        ).getOrNull() ?: return Triple(false, "", emptyList())
        val root = runCatching { json.parseToJsonElement(resp.body).asObj() }.getOrNull()
        val data = root?.get("data").asObj() ?: root
        val ok = resp.status in 200..299 && root != null && root.bool("success") != false
        val msg = (root?.str("message")?.takeIf { it.isNotBlank() }
            ?: data?.str("message")?.takeIf { it.isNotBlank() }).orEmpty()
        val items = (data?.get("items").asArr() ?: data?.get("preview_items").asArr() ?: JsonArray(emptyList()))
            .mapNotNull { el ->
                val o = el.asObj() ?: return@mapNotNull null
                ManualTransferPreviewItemDto(
                    src = o.str("src") ?: o.str("source") ?: o.str("src_path") ?: "",
                    dest = o.str("dest") ?: o.str("target") ?: o.str("dest_path") ?: "",
                    title = o.str("title") ?: o.str("name") ?: "",
                    seasonEpisode = o.str("season_episode") ?: o.str("episodes") ?: "",
                    success = o.bool("success"),
                    status = o.str("status") ?: "",
                    message = o.str("message") ?: o.str("errmsg") ?: "",
                )
            }
        return Triple(ok, msg, items)
    }

    // ==================== AI 智能助手（全量对齐 iOS `/api/v1/message/agent/*`） ====================

    /** 会话归属与恢复缓存使用同一登录账号，未取得资料时回退当前令牌主体。 */
    private fun agentAccountId(snapshot: AgentConversationSessionSnapshot): String? {
        val auth = agentConversationAuth(snapshot) ?: return null
        return auth.identity.id.takeIf { it > 0 }?.toString()
            ?: RustCoreBridge.decodeJwt(auth.token).subject?.toLongOrNull()?.takeIf { it > 0 }?.toString()
    }

    /** 冷启动补读用户资料前，使用同一实例签发的账号 ID，保留部署子路径大小写。 */
    private fun agentSessionKey(snapshot: AgentConversationSessionSnapshot): String? {
        val auth = agentConversationAuth(snapshot) ?: return null
        val account = agentAccountId(snapshot) ?: return null
        return "last_session_id|${auth.serverUrl}|$account"
    }

    /** 仅按当前认证读取上一次会话编号，正文始终从常驻控制器或服务端取得。 */
    fun lastAgentSessionId(snapshot: AgentConversationSessionSnapshot): String? = synchronized(sessionLock) {
        val key = agentSessionKey(snapshot) ?: return@synchronized null
        appContext.getSharedPreferences(AGENT_PREFERENCES, Context.MODE_PRIVATE).getString(key, null)
    }

    /** 同一认证代次共用唯一会话控制器，普通离页不会丢失仍在执行的流。 */
    fun agentConversationController(
        snapshot: AgentConversationSessionSnapshot,
        initialSessionId: String,
        dispatcher: CoroutineDispatcher = Dispatchers.Main.immediate,
    ): AgentConversationController? = synchronized(sessionLock) {
        if (agentConversationAuth(snapshot) == null) return@synchronized null
        cachedAgentConversation?.takeIf { it.first === snapshot }?.second
            ?: AgentConversationController(agentConversationService(snapshot), snapshot.scopeId, initialSessionId, dispatcher,
                restoringSavedSession = lastAgentSessionId(snapshot) == initialSessionId)
                .also { cachedAgentConversation = snapshot to it }
    }

    /** 创建固定认证归属的实际网络服务；每个异步返回再次校验，旧响应不能提交到新登录。 */
    fun agentConversationService(snapshot: AgentConversationSessionSnapshot): AgentConversationService =
        object : AgentConversationService {
            /** 原认证资格在同身份重登时也会失效。 */
            override fun isCurrentScope(): Boolean = isAgentConversationSessionCurrent(snapshot)

            /** 收到详情后按仍有效的登录代次读取账号。 */
            override fun accountId(): String? = agentAccountId(snapshot)

            /** 在认证锁内再次确认归属，离页后返回的正式会话编号也能覆盖临时编号。 */
            override fun rememberSession(sessionId: String?) {
                synchronized(sessionLock) {
                    val key = agentSessionKey(snapshot) ?: return
                    val editor = appContext.getSharedPreferences(AGENT_PREFERENCES, Context.MODE_PRIVATE).edit()
                    if (sessionId == null) editor.remove(key) else editor.putString(key, sessionId)
                    editor.apply()
                }
            }

            /** 使用同一严格 codec 保留历史原始字段与服务端会话身份。 */
            override suspend fun history(sessionId: String): AgentConversationHistory {
                val response = agentConversationRequest(snapshot, listOf("sessions", sessionId))
                return AgentConversationCodec.history(agentConversationData(response))
            }

            /** 仅端点不存在或明确返回空能力时兼容旧协议。 */
            override suspend fun historyVersion2Supported(): Boolean {
                val response = agentConversationRequest(
                    snapshot, listOf("history-capabilities"), allowNotFound = true,
                )
                if (response.status == 404) return false
                return AgentConversationCodec.supportsVersion2(agentConversationData(response))
            }

            /** 显式为当前实例准备版本 2 快照，严格核对服务端响应确认头。 */
            override suspend fun prepareVersion2History(sessionId: String, continueFrom: JsonObject?): AgentConversationHistory {
                val body = buildJsonObject {
                    put("session_id", sessionId)
                    continueFrom?.let { put("continue_from", it) }
                }.toString()
                return version2HistoryRequest(
                    snapshot, listOf("sessions", "prepare"), "POST", body, emptyList(), emptyList(),
                )
            }

            /** 按请求顺序重复编码输入查询参数，并拒绝服务端未确认的版本化响应。 */
            override suspend fun version2History(
                sessionId: String, requestedTurnIds: List<String>,
            ): AgentConversationHistory {
                AgentConversationCodec.validateQuery(requestedTurnIds)
                val query = requestedTurnIds.map { "client_turn_id" to it }
                return version2HistoryRequest(
                    snapshot, listOf("sessions", sessionId), "GET", null, query, requestedTurnIds,
                )
            }

            /** callback 的业务失败仍交付完整信封，由唯一事务决定是否改变选择和续发。 */
            override suspend fun callback(payload: JsonObject): JsonElement = Json.parseToJsonElement(
                agentConversationRequest(snapshot, listOf("callback"), "POST", payload.toString(),
                    versioned = "client_turn_id" in payload).body,
            )

            /** stopped=false 是合法的“无进行中任务”，HTTP 成功不等于业务停止成功。 */
            override suspend fun stop(sessionId: String): Boolean {
                val data = agentConversationData(
                    agentConversationRequest(snapshot, listOf("sessions", sessionId, "stop"), "POST"),
                ) as? JsonObject ?: error("停止结果格式无效")
                val stopped = data["stopped"] as? JsonPrimitive ?: error("停止结果格式无效")
                if (stopped.isString) error("停止结果格式无效")
                return stopped.booleanOrNull ?: error("停止结果格式无效")
            }

            /** 首次发送前固定凭据和认证回调，帧交付前拒绝跨认证代次结果。 */
            override fun stream(payload: JsonObject): Flow<NativeAgentSseFrame> =
                agentConversationStream(snapshot, payload, versioned = false)

            /** 请求与响应均显式绑定版本 2，缺失确认时网络层在交付首帧前失败。 */
            override fun version2Stream(payload: JsonObject): Flow<NativeAgentSseFrame> =
                agentConversationStream(snapshot, payload, versioned = true)
        }

    /** 版本化历史 REST 请求固定认证代次、协商头和严格详情解码。 */
    private suspend fun version2HistoryRequest(
        snapshot: AgentConversationSessionSnapshot, path: List<String>, method: String,
        body: String?, query: List<Pair<String, String>>, requestedTurnIds: List<String>,
    ): AgentConversationHistory {
        val response = agentConversationRequest(
            snapshot, path, method, body, query,
            versioned = true,
        )
        val detail = AgentConversationCodec.history(agentConversationData(response), requestedTurnIds)
        val allowed = method == "GET" && response.headers.entries.singleOrNull {
            it.key.equals("X-MoviePilot-Agent-Continue", ignoreCase = true)
        }?.value == "1"
        return detail.copy(allowsChannelContinuation = allowed)
    }

    /** 固定认证快照创建 v1 或明确请求版本 2 的 Agent SSE 流。 */
    private fun agentConversationStream(
        snapshot: AgentConversationSessionSnapshot, payload: JsonObject, versioned: Boolean,
    ): Flow<NativeAgentSseFrame> = flow {
        val (auth, onAuthFailure, cookieRequest) = captureAgentConversationAuth(snapshot)
        val url = RustCoreBridge.buildEndpointUrl(auth.serverUrl, listOf("message", "agent", "stream"))
        val extraHeaders = if (versioned) mapOf("X-MoviePilot-Agent-History" to "2") else emptyMap()
        transport.streamAgentSse(
            url, auth.token, payload.toString(), onAuthFailure,
            cookieRequest = cookieRequest, extraHeaders = extraHeaders,
            requiredHistoryVersion = if (versioned) "2" else null,
        ).collect { frame ->
            currentCoroutineContext().ensureActive()
            if (!isAgentConversationSessionCurrent(snapshot)) throw CancellationException("Agent 认证资格已撤销")
            emit(frame)
        }
    }

    /** 在认证锁内固定真正发起请求的身份和撤销回调，不能在 IO 线程重新捕获新会话。 */
    private fun captureAgentConversationAuth(
        snapshot: AgentConversationSessionSnapshot,
    ): Triple<SessionState.Authenticated, () -> Unit, NativeCookieRequest> = synchronized(sessionLock) {
        val auth = agentConversationAuth(snapshot) ?: throw CancellationException("Agent 认证资格已撤销")
        val onAuthFailure: () -> Unit = {
            synchronized(sessionLock) {
                if (agentConversationAuth(snapshot) != null) logout("登录状态已过期，请重新登录")
            }
        }
        Triple(auth, onAuthFailure, transport.captureCookieRequest(auth.serverUrl, auth.token))
    }

    /** Agent REST 共用可取消真实传输与固定代次；拒绝把网络或业务失败折叠为空历史。 */
    private suspend fun agentConversationRequest(
        snapshot: AgentConversationSessionSnapshot,
        path: List<String>,
        method: String = "GET",
        body: String? = null,
        query: List<Pair<String, String>> = emptyList(),
        versioned: Boolean = false,
        allowNotFound: Boolean = false,
    ): NativeHttpResponse {
        currentCoroutineContext().ensureActive()
        val (auth, onAuthFailure, cookieRequest) = captureAgentConversationAuth(snapshot)
        val response = transport.execute(
            url = RustCoreBridge.buildEndpointUrl(auth.serverUrl, listOf("message", "agent") + path, query),
            method = method, token = auth.token, body = body, cancellable = true,
            singleDelivery = method == "POST",
            extraHeaders = if (versioned) mapOf("X-MoviePilot-Agent-History" to "2") else emptyMap(),
            authFailureHandlerOverride = onAuthFailure, cookieRequest = cookieRequest,
        )
        currentCoroutineContext().ensureActive()
        if (!isAgentConversationSessionCurrent(snapshot)) throw CancellationException("Agent 认证资格已撤销")
        if (versioned && response.headers.entries.singleOrNull {
                it.key.equals("X-MoviePilot-Agent-History", ignoreCase = true)
            }?.value != "2") error("智能助手历史版本确认无效")
        if (response.status !in 200..299 && !(allowNotFound && response.status == 404)) {
            throw AgentConversationHttpFailure(response.status)
        }
        return response
    }

    /** 标准信封必须明确业务成功；错误体不直接展示，避免泄漏服务地址或内部信息。 */
    private fun agentConversationData(response: NativeHttpResponse): JsonElement {
        val envelope = Json.parseToJsonElement(response.body) as? JsonObject ?: error("智能助手结果格式无效")
        val success = envelope["success"] as? JsonPrimitive ?: error("智能助手结果格式无效")
        if (success.isString || success.booleanOrNull != true) error("智能助手请求未成功，请重试")
        return envelope["data"]?.takeUnless { it == JsonNull } ?: error("智能助手结果缺少数据")
    }

    /** 读取当前认证可用指令；请求失败明确抛出，页面保留原目录并提示重试。 */
    suspend fun fetchAgentCommands(
        snapshot: AgentConversationSessionSnapshot? = agentConversationSession.value,
    ): List<AgentCommandDto> {
        val pinned = snapshot ?: throw CancellationException("Agent 认证资格已撤销")
        val data = agentConversationData(agentConversationRequest(pinned, listOf("commands"))) as? JsonArray
            ?: error("智能助手指令格式无效")
        return data.map { el ->
            val o = el.asObj() ?: error("智能助手指令格式无效")
            val cmd = o.str("command") ?: o.str("name") ?: error("智能助手指令格式无效")
            AgentCommandDto(command = cmd, description = o.str("description") ?: "")
        }
    }

    /** 历史目录绑定原认证快照；空目录和读取失败保持不同结果。 */
    suspend fun fetchAgentSessions(
        page: Int = 1,
        count: Int = 30,
        snapshot: AgentConversationSessionSnapshot? = agentConversationSession.value,
    ): List<AgentSessionSummaryDto> {
        val pinned = snapshot ?: throw CancellationException("Agent 认证资格已撤销")
        val data = agentConversationData(agentConversationRequest(
            pinned, listOf("sessions"), query = listOf("page" to page.toString(), "count" to count.toString()),
        )) as? JsonArray ?: error("会话目录格式无效")
        return data.map { el ->
            val o = el.asObj() ?: error("会话目录格式无效")
            val sid = o.str("session_id") ?: o.str("id") ?: error("会话目录格式无效")
            AgentSessionSummaryDto(
                sessionId = sid,
                title = o.str("title")?.takeIf { it.isNotBlank() } ?: "新对话",
                updatedAt = o.str("updated_at") ?: o.str("created_at") ?: "",
                messageCount = o.int("message_count") ?: 0,
                isProcessing = o.bool("is_processing") ?: false,
            )
        }
    }

    /** 只有原认证代次的服务端业务成功才报告删除成功。 */
    suspend fun deleteAgentSession(
        sessionId: String,
        snapshot: AgentConversationSessionSnapshot? = agentConversationSession.value,
    ): Boolean {
        val pinned = snapshot ?: throw CancellationException("Agent 认证资格已撤销")
        val response = agentConversationRequest(pinned, listOf("sessions", sessionId), "DELETE")
        val envelope = Json.parseToJsonElement(response.body) as? JsonObject ?: return false
        val success = envelope["success"] as? JsonPrimitive ?: return false
        return !success.isString && success.booleanOrNull == true
    }

    /** 上传回执必须符合真实附件合同并匹配完整字节；取消和认证撤销保持取消语义。 */
    suspend fun uploadAgentAttachment(
        sessionId: String,
        fileName: String,
        mimeType: String,
        bytes: ByteArray,
        snapshot: AgentConversationSessionSnapshot? = agentConversationSession.value,
    ): AgentAttachmentDto? {
        if (!isAgentAttachmentSizeAllowed(bytes.size.toLong())) return null
        val pinned = snapshot ?: throw CancellationException("Agent 认证资格已撤销")
        val (auth, onAuthFailure, cookieRequest) = captureAgentConversationAuth(pinned)
        val url = RustCoreBridge.buildEndpointUrl(auth.serverUrl, listOf("message", "agent", "upload"))
        val resp = try {
            transport.uploadMultipart(
                url = url, token = auth.token, fieldName = "file", fileName = fileName,
                mimeType = mimeType, bytes = bytes, formFields = mapOf("session_id" to sessionId),
                authFailureHandlerOverride = onAuthFailure, cookieRequest = cookieRequest,
            )
        } catch (failure: Exception) {
            currentCoroutineContext().ensureActive()
            if (!isAgentConversationSessionCurrent(pinned)) throw CancellationException("Agent 认证资格已撤销")
            return null
        }
        currentCoroutineContext().ensureActive()
        if (!isAgentConversationSessionCurrent(pinned)) throw CancellationException("Agent 认证资格已撤销")
        if (resp.status !in 200..299) return null
        return runCatching {
            val raw = agentConversationData(resp)
            val item = AgentConversationCodec.validateEvent("attachment", buildJsonObject { put("attachment", raw) })
                .attachment ?: return null
            if (item.ref.isNullOrBlank() || item.size != bytes.size.toLong() || item.status != "ready" ||
                item.sha256 == null || !item.sha256!!.equals(sha256Hex(bytes), ignoreCase = true)) return null
            AgentAttachmentDto(
                kind = item.kind, ref = item.ref!!,
                url = resolveAgentAttachmentUrl(item.url, auth),
                downloadUrl = resolveAgentAttachmentUrl(item.downloadUrl ?: item.url, auth),
                name = item.name ?: fileName, mimeType = item.mimeType ?: mimeType,
                size = item.size!!, sha256 = item.sha256!!, localPath = item.localPath.orEmpty(),
            )
        }.getOrNull()
    }

    /** 附件下载固定认证代次与原回调，跨源地址不携带实例凭据，旧回执不交付页面。 */
    suspend fun fetchAgentAttachmentBytes(
        attachment: AgentAttachmentDto,
        snapshot: AgentConversationSessionSnapshot? = agentConversationSession.value,
        declaredSize: Long? = attachment.size,
    ): ByteArray? {
        val pinned = snapshot ?: throw CancellationException("Agent 认证资格已撤销")
        val (auth, onAuthFailure, cookieRequest) = captureAgentConversationAuth(pinned)
        val rawUrl = attachment.downloadUrl.ifBlank { attachment.url.ifBlank { attachment.ref } }
        val url = resolveAgentAttachmentUrl(rawUrl, auth)
        if (url.isBlank() || (declaredSize != null && !isAgentAttachmentSizeAllowed(declaredSize))) return null
        val sameOrigin = RustCoreBridge.containsUrl(auth.serverUrl, url)
        val resource = sameOrigin && url.startsWith(auth.serverUrl.trimEnd('/') + "/api/v1/message/agent/file/")
        var resourceRejected = false
        val downloadAuthFailure: () -> Unit = when {
            resource -> ({ resourceRejected = true })
            sameOrigin -> onAuthFailure
            else -> ({})
        }
        val bearer = auth.token.takeIf { sameOrigin && !resource }
        val downloadScope = if (resource) cookieRequest.withoutBearer() else cookieRequest
        var bytes = transport.downloadBytesBounded(
            url, bearer, AGENT_ATTACHMENT_MAX_BYTES, authFailureHandlerOverride = downloadAuthFailure,
            includeInstanceCredentials = sameOrigin, cookieRequest = downloadScope,
        )
        // 附件路由验证独立的资源 Cookie，拒绝时先续签一次，避免将其误报为主会话失效。
        if (resourceRejected && isAgentConversationSessionCurrent(pinned)) {
            val refresh = authedRequest(listOf("media", "source"), expectedSession = auth, cancellable = true).getOrNull()
            if (refresh?.status in 200..299 && isAgentConversationSessionCurrent(pinned)) {
                bytes = transport.downloadBytesBounded(
                    url, null, AGENT_ATTACHMENT_MAX_BYTES, authFailureHandlerOverride = {},
                    cookieRequest = downloadScope,
                )
            }
        }
        currentCoroutineContext().ensureActive()
        if (!isAgentConversationSessionCurrent(pinned)) throw CancellationException("Agent 认证资格已撤销")
        // 老会话可缺少大小，但真实响应仍受流式上限和摘要约束。
        if (bytes == null || bytes.isEmpty() || (declaredSize != null && bytes.size.toLong() != declaredSize)) return null
        val expectedSha256 = attachment.sha256.trim()
        if (expectedSha256.isNotEmpty() && !expectedSha256.equals(sha256Hex(bytes), ignoreCase = true)) return null
        return bytes
    }

    /** 计算 AI 附件完整字节的小写 SHA-256，用于上传回执和受保护取回的端到端校验。 */
    private fun sha256Hex(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256")
        .digest(bytes)
        .joinToString("") { "%02x".format(it.toInt() and 0xff) }

    /** 将后端 AI 附件相对引用补全到当前实例的受保护 API 资源路径。 */
    private fun resolveAgentAttachmentUrl(
        raw: String?,
        auth: SessionState.Authenticated? = _session.value as? SessionState.Authenticated,
    ): String {
        val clean = raw?.trim().orEmpty()
        if (clean.isBlank()) return ""
        val base = auth?.serverUrl?.trimEnd('/') ?: return clean
        return when {
            clean.startsWith("http://") || clean.startsWith("https://") -> clean
            clean.startsWith("/api/") -> "$base$clean"
            clean.startsWith("/message/agent/file/") -> "$base/api/v1$clean"
            clean.startsWith("message/agent/file/") -> "$base/api/v1/$clean"
            else -> "$base/${clean.trimStart('/')}"
        }
    }

    // ==================== Agent 助手形象（`plugin/agent_pets` + `user/config/AgentPet`） ====================

        /** 获取服务端公布且当前账号可用的插件助手列表。 */
    suspend fun fetchAgentPets(): List<AgentPetDeclarationDto> {
        val resp = authedRequest(listOf("plugin", "agent_pets")).getOrNull() ?: return emptyList()
        if (resp.status !in 200..299) return emptyList()
        return extractArray(resp.body).mapNotNull { el ->
            val o = el.asObj() ?: return@mapNotNull null
            val pid = o.str("plugin_id")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val key = o.str("key")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val mode = o.str("mode")?.takeIf { it == "stage" || it == "renderer" } ?: return@mapNotNull null
            val apiVer = o.int("api_version") ?: 1
            if (apiVer != 1) return@mapNotNull null
            val randomActions = o["random_actions"].asArr()?.mapNotNull { it.asPrim()?.content?.takeIf { s -> s.isNotBlank() } }
            AgentPetDeclarationDto(
                pluginId = pid,
                sourcePluginId = o.str("source_plugin_id")?.takeIf { it.isNotBlank() } ?: pid,
                pluginName = o.str("plugin_name")?.takeIf { it.isNotBlank() } ?: pid,
                key = key,
                name = o.str("name")?.takeIf { it.isNotBlank() } ?: key,
                description = o.str("description").orEmpty(),
                mode = mode,
                component = o.str("component")?.trim()?.removePrefix("./")?.ifBlank { "AgentPet" } ?: "AgentPet",
                apiVersion = apiVer,
                previewUrl = resolveImageUrl(o.str("preview_url")) ?: o.str("preview_url"),
                avatarUrl = resolveImageUrl(o.str("avatar_url")) ?: o.str("avatar_url"),
                remoteUrl = o.str("remote_url"),
                pluginVersion = o.str("plugin_version"),
                bubbles = o.str("bubbles"),
                randomActions = randomActions,
            )
        }
    }

        /** 读取当前用户持久化的助手形象选择。 */
    suspend fun fetchAgentPetSelection(): AgentPetSelection {
        val resp = authedRequest(listOf("user", "config", "AgentPet")).getOrNull() ?: return AgentPetSelection.FollowDefault
        if (resp.status !in 200..299) return AgentPetSelection.FollowDefault
        val obj = extractObject(resp.body) ?: return AgentPetSelection.FollowDefault
        val valueEl = obj["value"] ?: return AgentPetSelection.FollowDefault
        if (valueEl is JsonPrimitive && valueEl.isString && valueEl.content == "builtin") {
            return AgentPetSelection.Builtin
        }
        val mapObj = valueEl.asObj()
        if (mapObj != null) {
            val pid = mapObj.str("plugin_id")?.takeIf { it.isNotBlank() }
            val key = mapObj.str("key")?.takeIf { it.isNotBlank() }
            if (pid != null && key != null) {
                return AgentPetSelection.Plugin(pid, key)
            }
        }
        return AgentPetSelection.FollowDefault
    }

        /** 保存用户的助手形象选择，返回服务端是否接受。 */
    suspend fun saveAgentPetSelection(selection: AgentPetSelection): Boolean {
        val body = when (selection) {
            AgentPetSelection.FollowDefault -> "null"
            AgentPetSelection.Builtin -> "\"builtin\""
            is AgentPetSelection.Plugin -> """{"plugin_id":"${esc(selection.pluginId)}","key":"${esc(selection.key)}"}"""
        }
        val resp = authedRequest(
            segments = listOf("user", "config", "AgentPet"),
            method = "POST",
            body = body,
        ).getOrNull() ?: return false
        return resp.status in 200..299
    }

    /**
     * 严格解析 `/api/v1/system/global/user` 中的 `APP_RESOURCE_SEARCH_ENABLE` 字段：
     * - 缺失键、`JsonNull`、空白字符串或无法识别的值一律向后兼容默认返回 `true`；
     * - 仅显式布尔 `false`、整数 `0` 或不区分大小写的 `"false"` / `"0"` / `"no"` / `"off"` 返回 `false`；
     * - 显式布尔 `true`、整数 `1` 或不区分大小写的 `"true"` / `"1"` / `"yes"` / `"on"` 返回 `true`。
     */
    internal fun parseResourceSearchEnable(obj: JsonObject?): Boolean =
        parseDefaultEnabledFeature(obj, "APP_RESOURCE_SEARCH_ENABLE")

    /** 解析默认开启的全局布尔策略，未知字段和值保持旧后端兼容。 */
    private fun parseDefaultEnabledFeature(obj: JsonObject?, key: String): Boolean {
        val raw = obj?.get(key) ?: return true
        if (raw is JsonNull) return true
        val prim = raw.asPrim() ?: return true
        if (!prim.isString) {
            prim.booleanOrNull?.let { return it }
            return when (prim.longOrNull) {
                0L -> false
                1L -> true
                else -> true
            }
        }
        return when (prim.content.trim().lowercase()) {
            "" -> true
            "false", "0", "no", "off" -> false
            "true", "1", "yes", "on" -> true
            else -> true
        }
    }

    /**
     * 读取智能助手、资源搜索和音乐策略，仅在原会话仍活跃时同步状态流。
     * 支持同代并发在途去重（coalescing），启用 `allowCache = true` 时在 30 秒 TTL 内直接复用缓存，避免启动多点重复请求。
     */
    suspend fun fetchGlobalAgentPolicy(
        expectedSession: SessionState.Authenticated? = null,
        allowCache: Boolean = false,
    ): AgentGlobalPolicyDto? {
        var joinDeferred: CompletableDeferred<AgentGlobalPolicyDto?>? = null
        var ownedDeferred: CompletableDeferred<AgentGlobalPolicyDto?>? = null
        var startingAuth: SessionState.Authenticated? = null
        var startingGen = 0L
        synchronized(sessionLock) {
            if (expectedSession != null && _session.value !== expectedSession) return null
            startingAuth = _session.value as? SessionState.Authenticated
            startingGen = sessionGeneration
            if (allowCache) {
                val cached = cachedAgentPolicy
                if (cached != null && cached.generation == startingGen &&
                    System.currentTimeMillis() - cached.fetchedAtMs < GLOBAL_POLICY_CACHE_TTL_MS
                ) {
                    return cached.value
                }
            }
            val inFlight = inFlightAgentPolicy
            if (inFlight != null && inFlight.first == startingGen) {
                joinDeferred = inFlight.second
            } else {
                ownedDeferred = CompletableDeferred<AgentGlobalPolicyDto?>().also {
                    inFlightAgentPolicy = startingGen to it
                }
            }
        }
        joinDeferred?.let { return it.await() }
        val deferred = ownedDeferred!!
        var resolved: AgentGlobalPolicyDto? = null
        try {
            val resp = authedRequest(
                listOf("system", "global", "user"),
                expectedSession = startingAuth,
                cancellable = true,
            ).getOrNull()
            if (resp != null && resp.status in 200..299) {
                val (lite, policy) = parseOnDefault {
                    val obj = extractObject(resp.body)
                    val isLite = obj?.str("APP_EDITION") == "lite"
                    val canUseAgent = startingAuth?.permissions?.agent == true
                    val parsed = if (obj == null) {
                        AgentGlobalPolicyDto()
                    } else {
                        AgentGlobalPolicyDto(
                            enabled = canUseAgent && !isLite && obj.bool("AI_AGENT_ENABLE") == true,
                            hideEntry = obj.bool("AI_AGENT_HIDE_ENTRY") == true,
                            defaultPetId = obj.str("AI_AGENT_PET")?.trim().orEmpty(),
                            resourceSearchEnabled = parseResourceSearchEnable(obj),
                            musicEnabled = parseDefaultEnabledFeature(obj, "MUSIC_ENABLE"),
                            appAgentEnabled = canUseAgent && !isLite && parseDefaultEnabledFeature(obj, "APP_AGENT_ENABLE"),
                        )
                    }
                    isLite to parsed
                }
                synchronized(sessionLock) {
                    val currentAuth = _session.value as? SessionState.Authenticated
                    if (
                        startingAuth != null &&
                        currentAuth != null &&
                        sessionGeneration == startingGen &&
                        currentAuth.serverUrl == startingAuth!!.serverUrl &&
                        currentAuth.token == startingAuth!!.token
                    ) {
                        _resourceSearchEnabled.value = policy.resourceSearchEnabled
                        _liteEdition.value = lite
                        _appAgentEnabled.value = policy.appAgentEnabled
                        _musicEnabled.value = policy.musicEnabled
                        cachedAgentPolicy = TimedSessionCache(startingGen, policy, System.currentTimeMillis())
                    }
                }
                resolved = policy
            }
            return resolved
        } finally {
            synchronized(sessionLock) {
                if (inFlightAgentPolicy?.second === deferred) {
                    inFlightAgentPolicy = null
                }
            }
            deferred.complete(resolved)
        }
    }

    /** 读取管理员配置的默认助手形象标识（优先复用会话策略缓存）。 */
    suspend fun fetchGlobalAgentPetDefault(): String =
        fetchGlobalAgentPolicy(allowCache = true)?.defaultPetId.orEmpty()

    // ==================== 100% JsonNull-Safe 解析工具 ====================

    /** 从直接数组或嵌套列表信封读取元素，兼容 list 与 items。 */
    private fun extractArray(body: String?): List<JsonElement> = extractArrayOrNull(body).orEmpty()

    /** 需要区分合法空页与无效响应的调用方保留空值。 */
    private fun extractArrayOrNull(body: String?): List<JsonElement>? {
        if (body.isNullOrBlank()) return null
        val root = runCatching { json.parseToJsonElement(body) }.getOrNull() ?: return null
        return extractArrayPayload(root)
    }

    /** 从已解码的响应读取裸数组或列表信封。 */
    private fun extractArrayPayload(root: JsonElement): List<JsonElement>? {
        return when (root) {
            is JsonArray -> root
            is JsonObject -> {
                val data = root["data"]
                when (data) {
                    is JsonArray -> data
                    is JsonObject -> data["list"].asArr() ?: data["items"].asArr()
                    else -> root["list"].asArr() ?: root["items"].asArr()
                }
            }
            else -> null
        }
    }

    /** 优先提取信封中的数据对象，兼容直接返回的对象。 */
    private fun extractObject(body: String?): JsonObject? {
        if (body.isNullOrBlank()) return null
        val root = runCatching { json.parseToJsonElement(body).asObj() }.getOrNull() ?: return null
        return root["data"].asObj() ?: root
    }

    /** 仅返回对象类型的 JSON 节点。 */
    private fun JsonElement?.asObj(): JsonObject? = this as? JsonObject
    /** 仅返回数组类型的 JSON 节点。 */
    private fun JsonElement?.asArr(): JsonArray? = this as? JsonArray
    /** 仅返回基本类型的 JSON 节点。 */
    private fun JsonElement?.asPrim(): JsonPrimitive? = this as? JsonPrimitive

    /** 将字段转成文本，并将 null 字面值视为缺失。 */
    private fun JsonObject.str(key: String): String? {
        val prim = this[key].asPrim() ?: return null
        return if (prim.content == "null") null else prim.content
    }

    /** 读取可解析为整型的字段。 */
    private fun JsonObject.int(key: String): Int? = this[key].asPrim()?.intOrNull
    /** 读取可解析为长整型的字段。 */
    private fun JsonObject.lng(key: String): Long? = this[key].asPrim()?.longOrNull
    /** 读取可解析为双精度数的字段。 */
    private fun JsonObject.dbl(key: String): Double? = this[key].asPrim()?.doubleOrNull
    /** 读取可解析为布尔值的字段。 */
    private fun JsonObject.bool(key: String): Boolean? = this[key].asPrim()?.booleanOrNull

    /** 对手工拼接字符串中的斜线、引号和换行做转义。 */
    private fun esc(s: String): String =
        s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n")

    private val danmakuCommentsCache = java.util.concurrent.ConcurrentHashMap<Long, Pair<String, String>>()

    /** 查询当前实例弹幕代理服务是否启用（普通用户可读，不暴露上游地址与密钥）。 */
    suspend fun fetchDanmakuStatus(): Boolean {
        val resp = authedRequest(segments = listOf("danmaku", "status")).getOrNull() ?: return false
        if (resp.status !in 200..299) return false
        return extractObject(resp.body)?.bool("enabled") ?: false
    }

    /** 管理员读取弹幕服务配置快照及磁盘缓存统计。 */
    suspend fun fetchDanmakuConfig(): Result<DanmakuConfigDto> {
        val resp = authedRequest(segments = listOf("danmaku", "config")).getOrElse { return Result.failure(it) }
        if (resp.status == 404) {
            return Result.failure(IllegalStateException("当前后端版本暂不支持弹幕服务，请先升级 MoviePilot 后端"))
        }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "读取弹幕服务配置失败")))
        }
        val obj = extractObject(resp.body) ?: return Result.failure(IllegalStateException("弹幕配置响应格式异常"))
        return runCatching { json.decodeFromJsonElement(DanmakuConfigDto.serializer(), obj) }
    }

    /** 管理员加密更新弹幕服务配置。 */
    suspend fun updateDanmakuConfig(payloadJson: String): Result<DanmakuConfigDto> {
        val resp = authedRequest(
            segments = listOf("danmaku", "config"),
            method = "PUT",
            body = payloadJson,
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "保存弹幕服务配置失败")))
        }
        val obj = extractObject(resp.body) ?: return Result.failure(IllegalStateException("弹幕配置响应格式异常"))
        return runCatching { json.decodeFromJsonElement(DanmakuConfigDto.serializer(), obj) }
    }

    /** 管理员测试弹幕上游连通性与鉴权。 */
    suspend fun testDanmakuConfig(payloadJson: String): Result<DanmakuConfigTestResultDto> {
        val resp = authedRequest(
            segments = listOf("danmaku", "config", "test"),
            method = "POST",
            body = payloadJson,
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "测试弹幕服务连接失败")))
        }
        val obj = extractObject(resp.body) ?: return Result.failure(IllegalStateException("测试结果格式异常"))
        return runCatching { json.decodeFromJsonElement(DanmakuConfigTestResultDto.serializer(), obj) }
    }

    /** 管理员清空服务端弹幕元数据与磁盘缓存。 */
    suspend fun clearDanmakuCache(): Result<DanmakuCacheClearResultDto> {
        val resp = authedRequest(
            segments = listOf("danmaku", "cache"),
            method = "DELETE",
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "清空弹幕缓存失败")))
        }
        danmakuCommentsCache.clear()
        val obj = extractObject(resp.body) ?: return Result.success(DanmakuCacheClearResultDto())
        return runCatching { json.decodeFromJsonElement(DanmakuCacheClearResultDto.serializer(), obj) }
    }

    /** 匹配当前播放媒体对应的弹幕分集（优先手动绑定，再自动匹配与剧名兜底）。 */
    suspend fun matchDanmaku(
        itemId: String?,
        server: String?,
        title: String?,
        seriesName: String?,
        seasonNumber: Int?,
        episodeNumber: Int?,
        year: Int?,
        tmdbId: String?,
        fileName: String?,
        fileSize: Long?,
        durationMs: Long?,
    ): Result<DanmakuMatchResponseDto> {
        val body = buildJsonObject {
            if (!itemId.isNullOrBlank()) put("item_id", itemId)
            if (!server.isNullOrBlank()) put("server", server)
            if (!title.isNullOrBlank()) put("title", title)
            if (!seriesName.isNullOrBlank()) put("series_name", seriesName)
            if (seasonNumber != null) put("season_number", seasonNumber)
            if (episodeNumber != null) put("episode_number", episodeNumber)
            if (year != null) put("year", year)
            if (!tmdbId.isNullOrBlank()) put("tmdb_id", tmdbId)
            if (!fileName.isNullOrBlank()) put("file_name", fileName)
            if (fileSize != null && fileSize > 0L) put("file_size", fileSize)
            if (durationMs != null && durationMs > 0L) put("duration_ms", durationMs)
        }.toString()
        val resp = authedRequest(
            segments = listOf("danmaku", "match"),
            method = "POST",
            body = body,
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "匹配弹幕失败")))
        }
        val obj = extractObject(resp.body) ?: return Result.success(DanmakuMatchResponseDto())
        return runCatching { json.decodeFromJsonElement(DanmakuMatchResponseDto.serializer(), obj) }
    }

    /** 手动搜剧查询弹幕候选作品与分集列表。 */
    suspend fun searchDanmaku(keyword: String, episode: String? = null): Result<List<DanmakuAnimeSearchItemDto>> {
        val q = buildList {
            add("keyword" to keyword.trim())
            if (!episode.isNullOrBlank()) add("episode" to episode.trim())
        }
        val resp = authedRequest(segments = listOf("danmaku", "search"), query = q)
            .getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "搜索弹幕剧集失败")))
        }
        val arr = extractArray(resp.body) ?: return Result.success(emptyList())
        return runCatching {
            arr.mapNotNull { el ->
                runCatching { json.decodeFromJsonElement(DanmakuAnimeSearchItemDto.serializer(), el) }.getOrNull()
            }
        }
    }

    /** 查询指定作品的完整弹幕分集目录。 */
    suspend fun fetchDanmakuBangumi(animeId: Long): Result<DanmakuBangumiDto> {
        val resp = authedRequest(segments = listOf("danmaku", "bangumi", animeId.toString()))
            .getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "获取分集列表失败")))
        }
        val obj = extractObject(resp.body) ?: return Result.failure(IllegalStateException("分集目录响应异常"))
        return runCatching { json.decodeFromJsonElement(DanmakuBangumiDto.serializer(), obj) }
    }

    /** 拉取单集归一化紧凑弹幕载荷，自动携带 `If-None-Match` 协商 304 缓存命中。 */
    suspend fun fetchDanmakuComments(episodeId: Long, forceRefresh: Boolean = false): Result<DanmakuCommentsRawDto> {
        val cached = if (forceRefresh) null else danmakuCommentsCache[episodeId]
        val extra = if (cached != null) mapOf("If-None-Match" to cached.first) else emptyMap()
        val query = if (forceRefresh) listOf("force_refresh" to "true") else emptyList()
        val resp = authedRequest(
            segments = listOf("danmaku", "comments", episodeId.toString()),
            query = query,
            extraHeaders = extra,
        ).getOrElse { return Result.failure(it) }
        if (resp.status == 304 && cached != null) {
            return Result.success(DanmakuCommentsRawDto(rawJson = cached.second, etag = cached.first, fromCache = true))
        }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "拉取弹幕失败")))
        }
        val etag = resp.headers.entries.firstOrNull { it.key.equals("ETag", ignoreCase = true) }?.value
        if (!etag.isNullOrBlank()) {
            if (danmakuCommentsCache.size >= 12) danmakuCommentsCache.clear()
            danmakuCommentsCache[episodeId] = etag to resp.body
        }
        return Result.success(DanmakuCommentsRawDto(rawJson = resp.body, etag = etag, fromCache = false))
    }

    /** 持久化保存手动纠偏绑定与时间偏移至服务端，一端纠偏全端共享。 */
    suspend fun saveDanmakuBinding(
        server: String?,
        itemId: String?,
        tmdbId: String?,
        seasonNumber: Int?,
        episodeNumber: Int?,
        episodeId: Long,
        animeId: Long?,
        animeTitle: String,
        episodeTitle: String,
        shiftMs: Int,
    ): Result<DanmakuEpisodeCandidateDto> {
        val body = buildJsonObject {
            if (!server.isNullOrBlank()) put("server", server)
            if (!itemId.isNullOrBlank()) put("item_id", itemId)
            if (!tmdbId.isNullOrBlank()) put("tmdb_id", tmdbId)
            if (seasonNumber != null) put("season_number", seasonNumber)
            if (episodeNumber != null) put("episode_number", episodeNumber)
            put("episode_id", episodeId)
            if (animeId != null) put("anime_id", animeId)
            put("anime_title", animeTitle)
            put("episode_title", episodeTitle)
            put("shift_ms", shiftMs)
        }.toString()
        val resp = authedRequest(
            segments = listOf("danmaku", "bindings"),
            method = "PUT",
            body = body,
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "保存弹幕绑定失败")))
        }
        val obj = extractObject(resp.body) ?: return Result.success(
            DanmakuEpisodeCandidateDto(episodeId = episodeId, animeId = animeId, animeTitle = animeTitle, episodeTitle = episodeTitle, shiftMs = shiftMs),
        )
        return runCatching { json.decodeFromJsonElement(DanmakuEpisodeCandidateDto.serializer(), obj) }
    }

    /** 删除媒体条目的手动弹幕绑定，恢复自动匹配。 */
    suspend fun deleteDanmakuBinding(
        server: String?,
        itemId: String?,
        tmdbId: String?,
        seasonNumber: Int?,
        episodeNumber: Int?,
    ): Result<Boolean> {
        val q = buildList {
            if (!server.isNullOrBlank()) add("server" to server)
            if (!itemId.isNullOrBlank()) add("item_id" to itemId)
            if (!tmdbId.isNullOrBlank()) add("tmdb_id" to tmdbId)
            if (seasonNumber != null) add("season_number" to seasonNumber.toString())
            if (episodeNumber != null) add("episode_number" to episodeNumber.toString())
        }
        val resp = authedRequest(
            segments = listOf("danmaku", "bindings"),
            method = "DELETE",
            query = q,
        ).getOrElse { return Result.failure(it) }
        if (resp.status !in 200..299) {
            return Result.failure(IllegalStateException(extractErrorMessage(resp.body, "解除弹幕绑定失败")))
        }
        return Result.success(true)
    }

    /** 从错误响应中提取用户可见的消息。 */
    private fun extractErrorMessage(body: String, fallback: String): String {
        val root = runCatching { json.parseToJsonElement(body).asObj() }.getOrNull() ?: return fallback
        return root.str("detail")?.takeIf { it.isNotBlank() }
            ?: root.str("message")?.takeIf { it.isNotBlank() }
            ?: fallback
    }

    /** 向局域网内经用户确认的电视配对端点发送当前实例地址与访问令牌，实现免密登录。 */
    suspend fun authorizeTVPairing(target: TVPairingTarget): Result<Unit> {
        val auth = synchronized(sessionLock) { _session.value as? SessionState.Authenticated }
            ?: return Result.failure(IllegalStateException("当前未登录，无法授权电视端"))
        return TVPairingSubmitter.submit(
            target = target,
            serverUrl = auth.serverUrl,
            accessToken = auth.token,
        )
    }

    /** 电视端扫码配对：使用手机端下发的实例地址与访问令牌校验身份并持久化当前登录会话。 */
    suspend fun loginWithPairedToken(
        serverUrl: String,
        accessToken: String,
        allowSelfSignedTls: Boolean = true,
    ): LoginOutcome {
        val cleanUrl = RustCoreBridge.normalizeAddress(serverUrl).getOrElse {
            return LoginOutcome.Failure("服务地址无效：${it.message}")
        }
        val cleanToken = accessToken.trim()
        if (cleanToken.isEmpty()) return LoginOutcome.Failure("配对访问令牌为空")
        if (allowSelfSignedTls) {
            secretStore.allowSelfSignedTls = true
        }
        val attempt = beginLoginAttempt(cleanUrl)
        return runLoginAttempt(attempt, cleanUrl) {
            val meUrl = RustCoreBridge.buildEndpointUrl(cleanUrl, listOf("user", "current"))
            val identityResp = loginStep(attempt) {
                transport.execute(
                    cancellable = true,
                    url = meUrl,
                    method = "GET",
                    token = cleanToken,
                    authFailureHandlerOverride = {},
                    cookieRequest = captureLoginCookies(attempt, meUrl),
                )
            }.getOrElse { err ->
                return LoginOutcome.Failure("无法验证配对凭据：${err.message}")
            }
            if (identityResp.status !in 200..299 ||
                RustCoreBridge.classifyAuthStatus(identityResp.status, identityResp.body) == "logout"
            ) {
                return LoginOutcome.Failure("配对令牌无效或已过期（HTTP ${identityResp.status}）")
            }
            val claims = RustCoreBridge.decodeJwt(cleanToken)
            val dataObj = extractObject(identityResp.body)
            val isSu = dataObj?.bool("is_superuser") ?: claims.superUser
            val identity = UserIdentity(
                id = dataObj?.int("id") ?: 0,
                name = dataObj?.str("name")?.ifBlank { null } ?: claims.userName?.ifBlank { null } ?: "MoviePilot",
                email = dataObj?.str("email").orEmpty(),
                isSuperuser = isSu,
                isActive = dataObj?.bool("is_active") ?: true,
                isOtp = dataObj?.bool("is_otp") ?: false,
                level = dataObj?.int("level") ?: 1,
                avatar = dataObj?.str("avatar"),
                permissions = dataObj?.get("permissions")?.asObj().orEmpty(),
            )
            val permissions = RustCoreBridge.evaluatePermissions(
                dataObj?.get("permissions")?.toString() ?: "{}",
                isSu,
            )
            ensureLoginAttempt(attempt)
            val commitContext = currentCoroutineContext()
            synchronized(sessionLock) {
                commitContext.ensureActive()
                if (!isLoginAttemptCurrent(attempt)) return LoginOutcome.Failure("", canceled = true)
                secretStore.keepLogin = true
                if (!persistLoginSecretsLocked(attempt, cleanToken, identity, null) { commitContext.ensureActive() }) {
                    return LoginOutcome.Failure(secretStore.authenticationRecoveryNotice ?: "保存配对登录态失败，请重试")
                }
                commitLoginSessionLocked(
                    serverUrl = cleanUrl,
                    token = cleanToken,
                    identity = identity,
                    permissions = permissions,
                    loginCookies = attempt.cookies,
                    profileFresh = true,
                )
            }
            LoginOutcome.Success(identity)
        }
    }

    companion object {
        private const val AGENT_PREFERENCES = "mp_agent_state_v3"
        /** 全局策略缓存有效期（30 秒）。 */
        private const val GLOBAL_POLICY_CACHE_TTL_MS = 30_000L
        /** 媒体服务器发现与配置缓存有效期（30 秒）。 */
        private const val MEDIA_SERVER_DISCOVERY_CACHE_TTL_MS = 30_000L
        private val sharedRepositories = java.util.WeakHashMap<Context, MoviePilotRepository>()

        /** Activity、桌面配置和后台 Worker 共用进程会话，禁止旁路恢复旧令牌重置全局卡片归属。 */
        fun shared(context: Context): MoviePilotRepository = synchronized(sharedRepositories) {
            val application = context.applicationContext
            sharedRepositories.getOrPut(application) { MoviePilotRepository(application) }
        }

        /** AI 附件单文件上限，与后端 Web Agent 上传合同保持一致（32 MiB）。 */
        const val AGENT_ATTACHMENT_MAX_BYTES: Long = 32L * 1024L * 1024L

        private val MUSIC_CONTINUE_WATCHING_TYPES = setOf(
            "音乐", "音频", "music", "audio", "musicalbum", "musicartist", "track",
        )

        /** 判断继续观看条目是否属于音乐或音频内容（继续观看栏目仅展示影视条目）。 */
        fun isMusicContinueWatchingItem(
            type: String? = null,
            itemType: String? = null,
            serverType: String? = null,
        ): Boolean {
            if (listOf(type, itemType).any {
                    it?.trim()?.lowercase() in MUSIC_CONTINUE_WATCHING_TYPES
                }
            ) {
                return true
            }
            return serverType?.trim()?.lowercase() == "navidrome"
        }

        /** 判断附件字节数是否符合非空且不超过统一上限的上传合同。 */
        fun isAgentAttachmentSizeAllowed(size: Long): Boolean =
            size in 1L..AGENT_ATTACHMENT_MAX_BYTES

        /** 将媒体类型映射到公开系统默认订阅配置键（对齐 Web `useMediaSubscribe.ts`）。 */
        fun defaultSubscribeConfigKey(mediaType: String): String? =
            when (mediaType.trim().lowercase()) {
                "电影", "movie", "movies" -> "DefaultMovieSubscribeConfig"
                "电视剧", "tv", "series", "show" -> "DefaultTvSubscribeConfig"
                "音乐", "music", "album", "recording" -> "DefaultMusicSubscribeConfig"
                else -> null
            }

        /** 兼容后端布尔、整数 `1` 与字符串 `"1"`/`"true"` 三种形式的开关值判定。 */
        fun isEnabledFlag(element: JsonElement?): Boolean {
            val prim = element as? JsonPrimitive ?: return false
            prim.booleanOrNull?.let { return it }
            prim.intOrNull?.let { return it == 1 }
            val trimmed = prim.content.trim().lowercase()
            return trimmed == "1" || trimmed == "true"
        }

        /** 解码 `.strm` 字节数组（兼容 UTF-8 BOM、UTF-16 LE/BE 与 GB18030）。 */
        fun decodeStrmBytes(bytes: ByteArray): String? {
            if (bytes.isEmpty() || bytes.size > 65_536) return null
            if (bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()) {
                return String(bytes, 2, bytes.size - 2, Charsets.UTF_16LE)
            }
            if (bytes.size >= 2 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()) {
                return String(bytes, 2, bytes.size - 2, Charsets.UTF_16BE)
            }
            val utf8 = runCatching {
                java.nio.charset.StandardCharsets.UTF_8
                    .newDecoder()
                    .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
                    .onUnmappableCharacter(java.nio.charset.CodingErrorAction.REPORT)
                    .decode(java.nio.ByteBuffer.wrap(bytes))
                    .toString()
            }.getOrNull()
            if (utf8 != null) return utf8.removePrefix("\uFEFF")
            return runCatching {
                String(bytes, java.nio.charset.Charset.forName("GB18030"))
            }.getOrNull()
        }

        private val TMDB_GENRE_ID_TO_ZH = mapOf(
            28 to "动作", 12 to "冒险", 16 to "动画", 35 to "喜剧", 80 to "犯罪",
            99 to "纪录", 18 to "剧情", 10751 to "家庭", 14 to "奇幻", 36 to "历史",
            27 to "恐怖", 10402 to "音乐", 9648 to "悬疑", 10749 to "爱情", 878 to "科幻",
            10770 to "电视电影", 53 to "惊悚", 10752 to "战争", 37 to "西部",
            10759 to "动作冒险", 10762 to "儿童", 10763 to "新闻", 10764 to "真人秀",
            10765 to "科幻奇幻", 10766 to "肥皂剧", 10767 to "脱口秀", 10768 to "战争政治",
        )

        /** 各分区只提供 TMDB 对应该媒体类别的类型，并沿用已有中文名称。 */
        fun popularSubscriptionGenres(television: Boolean): List<Pair<Int, String>> {
            val ids = if (television) {
                listOf(10759, 16, 35, 80, 99, 18, 10751, 10762, 9648, 10763, 10764, 10765, 10766, 10767, 10768, 37)
            } else {
                listOf(28, 12, 16, 35, 80, 99, 18, 10751, 14, 36, 27, 10402, 9648, 10749, 878, 10770, 53, 10752, 37)
            }
            return ids.map { it to TMDB_GENRE_ID_TO_ZH.getValue(it) }
        }

        /** TMDB 高分排序时的最低评分人数下限，避免低票冷门条目占满首页。 */
        const val TMDB_HIGH_RATING_MIN_VOTE_COUNT = 50

        /** TMDB 电影类型中文标签到官方类型 ID 的映射。 */
        private val TMDB_MOVIE_GENRE_LABEL_TO_ID = mapOf(
            "动作" to "28", "科幻" to "878", "动画" to "16",
            "喜剧" to "35", "剧情" to "18", "悬疑" to "9648",
            "犯罪" to "80", "奇幻" to "14", "冒险" to "12",
        )

        /** TMDB 剧集类型中文标签到官方剧集类型 ID 的映射（含常见简短标签兜底，避免发出电影专属 ID）。 */
        private val TMDB_TV_GENRE_LABEL_TO_ID = mapOf(
            "动作冒险" to "10759", "科幻奇幻" to "10765", "动画" to "16",
            "喜剧" to "35", "剧情" to "18", "悬疑" to "9648",
            "犯罪" to "80",
            "动作" to "10759", "冒险" to "10759",
            "科幻" to "10765", "奇幻" to "10765",
        )

        /** 按来源（电影/剧集）将 TMDB 中文类型标签映射为对应媒体类型的官方类型 ID。 */
        fun tmdbGenreIdFor(source: String, genre: String?): String? {
            val clean = genre?.trim()?.takeIf { it.isNotBlank() && it != "全部类型" } ?: return null
            return if (source == "tmdb_tvs") {
                TMDB_TV_GENRE_LABEL_TO_ID[clean]
            } else {
                TMDB_MOVIE_GENRE_LABEL_TO_ID[clean]
            }
        }

        /** 将客户端 Bangumi 排序标签或代码归一化为 Bangumi v0/subjects 实际支持的 rank/date。 */
        fun bangumiSortParam(sort: String?): String = when (sort?.trim()?.lowercase()) {
            "最新", "date", "放送日期" -> "date"
            else -> "rank"
        }

        /** 构造 `/api/v1/discover/{source}` 的查询参数，隔离电影与剧集 TMDB 类型表并规避无效排序值。 */
        fun buildExploreQuery(
            source: String,
            page: Int = 1,
            genre: String? = null,
            sort: String? = null,
            language: String? = null,
            doubanTag: String? = null,
            bangumiCat: String? = null,
        ): List<Pair<String, String>> {
            val query = mutableListOf("page" to page.toString())
            when (source) {
                "tmdb_movies", "tmdb_tvs" -> {
                    val mappedSort = when (sort) {
                        "最新" -> if (source == "tmdb_tvs") "first_air_date.desc" else "release_date.desc"
                        "高分" -> "vote_average.desc"
                        else -> "popularity.desc"
                    }
                    query += "sort_by" to mappedSort
                    if (mappedSort == "vote_average.desc") {
                        query += "vote_count" to TMDB_HIGH_RATING_MIN_VOTE_COUNT.toString()
                    }
                    val genreId = tmdbGenreIdFor(source, genre)
                    if (!genreId.isNullOrBlank()) query += "with_genres" to genreId
                    val langCode = TMDB_LANG_LABEL_TO_CODE[language]
                    if (!langCode.isNullOrBlank()) query += "with_original_language" to langCode
                }
                "douban_movies", "douban_tvs" -> {
                    val mappedSort = when (sort) {
                        "最新" -> "R"
                        "高分" -> "S"
                        else -> "U"
                    }
                    query += "sort" to mappedSort
                    if (!doubanTag.isNullOrBlank() && doubanTag != "全部") {
                        query += "tags" to doubanTag
                    }
                }
                "bangumi" -> {
                    query += "type" to "2"
                    query += "count" to "30"
                    query += "sort" to bangumiSortParam(sort)
                    if (!bangumiCat.isNullOrBlank()) query += "cat" to bangumiCat
                }
            }
            return query
        }

        private val TMDB_LANG_LABEL_TO_CODE = mapOf(
            "华语" to "zh", "英语" to "en", "日语" to "ja", "韩语" to "ko",
        )

        /** 统一判定媒体类型是否属于剧集/分季/单集维度（避免 `"tv"` / `"Series"` / `"电视剧"` 状态跳变）。 */
        fun isTvType(type: String?): Boolean {
            val t = type?.trim()?.lowercase() ?: return false
            return t in setOf("电视剧", "tv", "series", "show", "season", "episode", "anime", "番剧", "剧集", "tvshow")
        }

        /** 将英文、媒体服务器或榜单类型统一映射为 MoviePilot V3 标准中文 `MediaType`（`电影` / `电视剧` / `音乐`）。 */
        fun canonicalMediaType(type: String?): String {
            val t = type?.trim().orEmpty()
            return when {
                isTvType(t) -> "电视剧"
                t.lowercase() in setOf("音乐", "music", "audio", "musicalbum", "album", "track") -> "音乐"
                else -> "电影"
            }
        }

        /** 将客户端探索页、推荐流或历史别名统一映射为 MoviePilot V3 规范 `MediaSource`；媒体服务器名返回 `null`。 */
        fun normalizeMediaSource(rawSource: String?): String? {
            val s = rawSource?.trim()?.lowercase()?.takeIf { it.isNotBlank() } ?: return null
            return when (s) {
                "themoviedb", "tmdb", "tmdb_movies", "tmdb_tvs", "tmdb_trending" -> "themoviedb"
                "douban", "douban_movies", "douban_tvs", "douban_showing", "douban_top250" -> "douban"
                "doubanmusic", "douban_music" -> "doubanmusic"
                "bangumi", "bgm" -> "bangumi"
                "anilist" -> "anilist"
                "imdb" -> "imdb"
                "tvdb", "thetvdb" -> "tvdb"
                "musicbrainz", "music" -> "musicbrainz"
                "theaudiodb", "audio_db" -> "theaudiodb"
                else -> null
            }
        }

        /**
         * 规范化 `(media_source, raw_media_id)` 元数据身份对：
         * - 自动剥离 `tmdb:12345`、`douban:3520`、`bangumi:400` 等历史前缀；
         * - 拒绝 `"0"`、空白或媒体服务器内部条目 ID 混入 V3 外部元数据接口。
         */
        fun normalizeCanonicalMediaIdentity(
            source: String?,
            mediaId: String?,
            tmdbId: Int? = null,
            doubanId: String? = null,
            bangumiId: Int? = null,
            imdbId: String? = null,
            tvdbId: String? = null,
        ): Pair<String, String>? {
            val rawIdTrimmed = mediaId?.trim()?.takeIf { it.isNotBlank() && it != "0" && !it.equals("null", true) }
            if (rawIdTrimmed != null && rawIdTrimmed.contains(":")) {
                val prefix = rawIdTrimmed.substringBefore(":")
                val rest = rawIdTrimmed.substringAfter(":").trim()
                val mappedPrefix = normalizeMediaSource(prefix)
                if (mappedPrefix != null && rest.isNotBlank() && rest != "0") {
                    return mappedPrefix to rest
                }
            }

            val normSrc = normalizeMediaSource(source)
            if (normSrc != null) {
                val candidateId = when (normSrc) {
                    "themoviedb" -> tmdbId?.takeIf { it > 0 }?.toString() ?: rawIdTrimmed
                    "douban" -> doubanId?.trim()?.takeIf { it.isNotBlank() && it != "0" } ?: rawIdTrimmed
                    "bangumi" -> bangumiId?.takeIf { it > 0 }?.toString() ?: rawIdTrimmed
                    "imdb" -> imdbId?.trim()?.takeIf { it.isNotBlank() && it != "0" } ?: rawIdTrimmed
                    "tvdb" -> tvdbId?.trim()?.takeIf { it.isNotBlank() && it != "0" } ?: rawIdTrimmed
                    else -> rawIdTrimmed
                }
                if (!candidateId.isNullOrBlank() && candidateId != "0" && !candidateId.contains(":")) {
                    return normSrc to candidateId
                }
            }

            tmdbId?.takeIf { it > 0 }?.let { return "themoviedb" to it.toString() }
            doubanId?.trim()?.takeIf { it.isNotBlank() && it != "0" }?.let { return "douban" to it }
            bangumiId?.takeIf { it > 0 }?.let { return "bangumi" to it.toString() }
            imdbId?.trim()?.takeIf { it.isNotBlank() && it != "0" }?.let { return "imdb" to it }
            tvdbId?.trim()?.takeIf { it.isNotBlank() && it != "0" }?.let { return "tvdb" to it }
            return null
        }

        /**
         * 构造音乐探索四大榜单的规范化 API 路径与查询参数（修复 MusicBrainz `mode=chart` / `mode=fresh` 422 参数问题）。
         */
        fun buildMusicFeedEndpoint(feed: String, page: Int = 1): Pair<List<String>, List<Pair<String, String>>> {
            val pageStr = page.coerceAtLeast(1).toString()
            return when (feed) {
                "weekly" -> listOf("recommend", "music_weekly") to listOf("page" to pageStr)
                "popular" -> listOf("music", "explore") to listOf(
                    "mode" to "chart",
                    "entity" to "album",
                    "range_name" to "this_month",
                    "media_source" to "musicbrainz",
                    "count" to "30",
                    "page" to pageStr,
                )
                "latest" -> listOf("music", "explore") to listOf(
                    "mode" to "fresh",
                    "days" to "30",
                    "media_source" to "musicbrainz",
                    "count" to "30",
                    "page" to pageStr,
                )
                else -> listOf("recommend", "music_douban") to listOf("page" to pageStr)
            }
        }

        /**
         * 剧集智能续播定位（对齐 iOS `nextPlayableEpisodeIndex`）：
         * 优先定位 `resumePositionMs > 30_000 && !played` 的在看集，其次首个 `!played` 未看集，全部看完回退首集 `0`。
         */
        fun smartNextPlayableEpisodeIndex(episodes: List<MediaServerBrowseItemDto>): Int? {
            if (episodes.isEmpty()) return null
            val resumingIdx = episodes.indexOfFirst { it.resumePositionMs > 30_000L && !it.played }
            if (resumingIdx >= 0) return resumingIdx
            val unplayedIdx = episodes.indexOfFirst { !it.played }
            if (unplayedIdx >= 0) return unplayedIdx
            return 0
        }

        /** Navidrome 专辑曲目优先走 `season-episodes` 接口，其余服务优先走 `browse?parent_id=...`。 */
        fun prefersSeasonEpisodesForAlbumTracks(serverType: String): Boolean =
            serverType.trim().equals("navidrome", ignoreCase = true)

        /** 过滤去重专辑音频曲目；仅当存在显式碟片/曲目号时按 `(disc, track)` 稳定排序，否则保留服务端顺序。 */
        fun filterAndSortAlbumTracks(items: List<MediaServerBrowseItemDto>): List<MediaServerBrowseItemDto> {
            val audioOnly = items.filter { it.isAudioTrack || it.type.isBlank() }
            val source = if (audioOnly.isNotEmpty()) {
                audioOnly
            } else {
                items.filterNot {
                    it.isMusicAlbum ||
                        it.type.equals("Series", ignoreCase = true) ||
                        it.type.equals("Season", ignoreCase = true) ||
                        it.type.equals("Folder", ignoreCase = true) ||
                        it.type.equals("BoxSet", ignoreCase = true)
                }
            }
            val seen = HashSet<String>(source.size)
            val deduped = source.filter { it.itemId.isNotBlank() && seen.add(it.itemId) }
            val hasExplicitTrackOrder = deduped.any { it.effectiveTrackNumber != null || it.effectiveDiscNumber != null }
            if (!hasExplicitTrackOrder) return deduped
            return deduped
                .withIndex()
                .sortedWith(
                    compareBy<IndexedValue<MediaServerBrowseItemDto>>(
                        { it.value.effectiveDiscNumber ?: 1 },
                        { it.value.effectiveTrackNumber ?: Int.MAX_VALUE },
                        { it.index },
                    ),
                )
                .map { it.value }
        }

        /** 专辑智能续播定位（对齐 Web 1 秒 / 1% 阈值）：优先继续有播放进度的曲目，否则从首曲开始。 */
        fun smartNextPlayableTrackIndex(tracks: List<MediaServerBrowseItemDto>): Int? {
            if (tracks.isEmpty()) return null
            val resumingIdx = tracks.indexOfFirst { it.resumePositionMs >= 1_000L || it.playedPercentage > 1.0 }
            return if (resumingIdx >= 0) resumingIdx else 0
        }

        /** 将音轨毫秒时长格式化为与 Web 曲目表一致的 `m:ss` 或 `h:mm:ss` 字符串。 */
        fun formatTrackDurationMs(durationMs: Long?): String? {
            val ms = durationMs?.takeIf { it > 0L } ?: return null
            val totalSeconds = (ms / 1_000L).toInt()
            if (totalSeconds <= 0) return null
            val hours = totalSeconds / 3600
            val minutes = (totalSeconds % 3600) / 60
            val seconds = totalSeconds % 60
            return if (hours > 0) {
                "%d:%02d:%02d".format(hours, minutes, seconds)
            } else {
                "%d:%02d".format(minutes, seconds)
            }
        }

        private val SUBSCRIBE_QUALITY_ALIASES = mapOf(
            "全部" to "",
            "all" to "",
            "蓝光原盘" to "Blu-?Ray.+VC-?1|Blu-?Ray.+AVC|UHD.+blu-?ray.+HEVC|MiniBD",
            "藍光原盤" to "Blu-?Ray.+VC-?1|Blu-?Ray.+AVC|UHD.+blu-?ray.+HEVC|MiniBD",
            "blu-ray original" to "Blu-?Ray.+VC-?1|Blu-?Ray.+AVC|UHD.+blu-?ray.+HEVC|MiniBD",
            "bluray original" to "Blu-?Ray.+VC-?1|Blu-?Ray.+AVC|UHD.+blu-?ray.+HEVC|MiniBD",
            "remux" to "Remux",
            "bluray" to "Blu-?Ray",
            "blu-ray" to "Blu-?Ray",
            "uhd" to "UHD|UltraHD",
            "web-dl" to "WEB-?DL|WEB-?RIP",
            "webdl" to "WEB-?DL|WEB-?RIP",
            "hdtv" to "HDTV",
            "h265" to "[Hx].?265|HEVC",
            "h.265" to "[Hx].?265|HEVC",
            "hevc" to "[Hx].?265|HEVC",
            "h264" to "[Hx].?264|AVC",
            "h.264" to "[Hx].?264|AVC",
            "avc" to "[Hx].?264|AVC",
        )

        private val SUBSCRIBE_RESOLUTION_ALIASES = mapOf(
            "全部" to "",
            "all" to "",
            "4k" to "4K|2160p|x2160",
            "1080p" to "1080[pi]|x1080",
            "720p" to "720[pi]|x720",
        )

        private val SUBSCRIBE_EFFECT_ALIASES = mapOf(
            "全部" to "",
            "all" to "",
            "杜比视界" to "Dolby[\\s.]+Vision|DOVI|[\\s.]+DV[\\s.]+",
            "杜比視界" to "Dolby[\\s.]+Vision|DOVI|[\\s.]+DV[\\s.]+",
            "dolby vision" to "Dolby[\\s.]+Vision|DOVI|[\\s.]+DV[\\s.]+",
            "dovi" to "Dolby[\\s.]+Vision|DOVI|[\\s.]+DV[\\s.]+",
            "dv" to "Dolby[\\s.]+Vision|DOVI|[\\s.]+DV[\\s.]+",
            "杜比全景声" to "Dolby[\\s.]*\\+?Atmos|Atmos",
            "杜比全景聲" to "Dolby[\\s.]*\\+?Atmos|Atmos",
            "dolby atmos" to "Dolby[\\s.]*\\+?Atmos|Atmos",
            "atmos" to "Dolby[\\s.]*\\+?Atmos|Atmos",
            "hdr" to "[\\s.]+HDR[\\s.]+|HDR10|HDR10\\+",
            "sdr" to "[\\s.]+SDR[\\s.]+",
        )

        /** 将订阅质量、分辨率、特效的界面短标签展开为与 Web `constants.ts` 一致的正则，保留自定义正则。 */
        fun normalizeSubscribeFilterOption(field: String, raw: String): String {
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) return ""
            val aliases = when (field) {
                "quality" -> SUBSCRIBE_QUALITY_ALIASES
                "resolution" -> SUBSCRIBE_RESOLUTION_ALIASES
                "effect" -> SUBSCRIBE_EFFECT_ALIASES
                else -> return raw
            }
            return aliases[trimmed.lowercase()] ?: raw
        }

        /** 内置 7 类官方存储类型目录兜底（接口不可用或旧后端时使用）。 */
        val DEFAULT_STORAGE_CATALOG: List<StorageCatalogOptionDto> = listOf(
            StorageCatalogOptionDto("local", "本地", "本地", "mdi-folder-multiple-outline", remote = false),
            StorageCatalogOptionDto("alipan", "阿里云盘", "阿里云盘", "mdi-cloud-outline", remote = true),
            StorageCatalogOptionDto("u115", "115网盘", "115网盘", "mdi-cloud-outline", remote = true),
            StorageCatalogOptionDto("rclone", "RClone", "RClone", "mdi-server-network-outline", remote = true),
            StorageCatalogOptionDto("alist", "OpenList", "OpenList", "mdi-server-network-outline", remote = true),
            StorageCatalogOptionDto("alistgo", "AList", "AList", "mdi-server-network-outline", remote = true),
            StorageCatalogOptionDto("smb", "SMB网络共享", "SMB网络共享", "mdi-folder-network-outline", remote = true),
        )

        /** 全局通知消息类型默认开关（完整包含全部 9 类，含「智能体」）。 */
        val DEFAULT_NOTIFICATION_SWITCHES: List<NotificationSwitchConfigDto> = listOf(
            NotificationSwitchConfigDto("资源下载", "all", "admin"),
            NotificationSwitchConfigDto("整理入库", "all", "admin"),
            NotificationSwitchConfigDto("订阅", "all", "admin"),
            NotificationSwitchConfigDto("站点", "admin", "admin"),
            NotificationSwitchConfigDto("媒体服务器", "admin", "admin"),
            NotificationSwitchConfigDto("手动处理", "admin", "admin"),
            NotificationSwitchConfigDto("插件", "admin", "admin"),
            NotificationSwitchConfigDto("智能体", "admin", "admin"),
            NotificationSwitchConfigDto("其它", "admin", "admin"),
        )

        internal val PLUGIN_ICON_FILENAME_REGEX = Regex(
            "^[A-Za-z0-9_][A-Za-z0-9._+\\-]*\\.(?:png|jpe?g|webp|svg|gif|ico)$",
            RegexOption.IGNORE_CASE,
        )

        /** 提取并校验插件相对图标的合法裸文件名（兼容 `./plugin_icon/`、`/plugin_icon/`、`plugin_icon/` 前缀），拒绝路径穿越或非法扩展名。 */
        internal fun extractSafePluginIconFileName(raw: String?): String? {
            val trimmed = raw?.trim().orEmpty()
            if (trimmed.isEmpty()) return null
            if (trimmed.equals("null", ignoreCase = true) || trimmed.equals("none", ignoreCase = true)) return null
            if (trimmed.contains("..") || trimmed.contains('\\')) return null
            val candidate = when {
                trimmed.startsWith("./plugin_icon/") -> trimmed.removePrefix("./plugin_icon/")
                trimmed.startsWith("/plugin_icon/") -> trimmed.removePrefix("/plugin_icon/")
                trimmed.startsWith("plugin_icon/") -> trimmed.removePrefix("plugin_icon/")
                else -> trimmed
            }
            if (candidate.isEmpty() || candidate.contains('/') || candidate.contains('\\') || candidate.contains("..")) {
                return null
            }
            return candidate.takeIf { PLUGIN_ICON_FILENAME_REGEX.matches(it) }
        }
    }
}
