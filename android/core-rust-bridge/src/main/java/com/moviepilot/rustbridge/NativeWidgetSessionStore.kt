package com.moviepilot.rustbridge

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import androidx.annotation.VisibleForTesting
import java.net.URI
import java.security.MessageDigest
import java.util.Locale
import java.util.UUID
import java.util.WeakHashMap
import java.io.File
import java.nio.channels.FileChannel
import java.nio.file.StandardOpenOption
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** 管理桌面卡片私有快照的会话归属、过期策略与注销清理。 */
object NativeWidgetSessionStore {
    private val sessionWriteLock = Any()
    private val journals = WeakHashMap<Context, WidgetSessionJournal>()
    private val blockedContexts = WeakHashMap<Context, Boolean>()

    /** 测试替换独立读闸介质；正式路径始终使用应用私有目录的耐久实现。 */
    internal fun useJournalForTesting(context: Context, journal: WidgetSessionJournal) = synchronized(sessionWriteLock) {
        journals[context.applicationContext] = journal
        blockedContexts.remove(context.applicationContext)
    }

    /** 使用 JVM 可同步目录的真实文件读闸，供跨模块 Android 单测验证冷启动语义。 */
    @VisibleForTesting(otherwise = VisibleForTesting.PRIVATE)
    fun useJvmJournalForTesting(context: Context, directory: File) = synchronized(sessionWriteLock) {
        journals[context.applicationContext] = FileWidgetSessionJournal(directory) { dir ->
            FileChannel.open(dir.toPath(), StandardOpenOption.READ).use { it.force(true) }
        }
        blockedContexts.remove(context.applicationContext)
    }

    /** 为应用上下文复用同一独立介质，避免把偏好内存视图误当作耐久授权。 */
    private fun journal(context: Context): WidgetSessionJournal =
        journals.getOrPut(context.applicationContext) { FileWidgetSessionJournal(context.applicationContext.filesDir) }

    /** 任何不完整读闸或介质错误均闭锁当前进程，只有显式成功激活才能解锁。 */
    private fun activeRecord(context: Context): WidgetSessionRecord? = synchronized(sessionWriteLock) {
        val key = context.applicationContext
        if (blockedContexts[key] == true) return@synchronized null
        try { journal(context).read()?.takeIf { it.expiresAtMs > System.currentTimeMillis() } } catch (_: Exception) {
            blockedContexts[key] = true
            null
        }
    }

    /** 先耐久写入独立读闸；异常时立即撤销当前进程的所有私有读取。 */
    private fun writeRecord(context: Context, record: WidgetSessionRecord?): Boolean {
        val key = context.applicationContext
        return try {
            journal(context).write(record)
            blockedContexts.remove(key)
            true
        } catch (_: Exception) {
            blockedContexts[key] = true
            false
        }
    }
    const val SESSION_PREF_NAME = "mp_widget_session_envelope_v1"
    const val OWNER_KEY = "__owner"
    const val SCOPE_KEY = "__scope"
    const val GENERATION_KEY = "__generation"
    private const val AUTH_SIGNATURE_KEY = "__auth_signature"
    const val GENERATED_AT_KEY = "__generated_at_ms"
    const val EXPIRES_AT_KEY = "__expires_at_ms"
    const val STALE_KEY = "__refresh_stale"
    const val STALE_AFTER_MS = 30 * 60 * 1000L
    const val SNAPSHOT_TTL_MS = 24 * 60 * 60 * 1000L

    /** 计算不含认证令牌的用户归属与服务实例作用域指纹。 */
    fun sessionIdentity(auth: SessionState.Authenticated): Pair<String, String> {
        // JWT sub 在恢复和 /user/current hydration 前后保持稳定；fallback 保留大小写并区分 ID/名称类型。
        val subject = runCatching {
            val raw = String(java.util.Base64.getUrlDecoder().decode(auth.token.split('.')[1]), Charsets.UTF_8)
            Json.parseToJsonElement(raw).jsonObject["sub"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() && it != "null" }
        }.getOrNull()
        val account = subject?.let { "id:$it" }
            ?: auth.identity.id.takeIf { it > 0 }?.let { "id:$it" }
            ?: "name:${auth.identity.name.trim()}"
        val owner = digest(account)
        val server = canonicalServer(auth.serverUrl)
        return owner to digest("$server|$owner")
    }

    /** URL 只归一化协议、主机和默认端口，保留区分大小写的部署路径。 */
    private fun canonicalServer(serverUrl: String): String = runCatching {
            val uri = URI(serverUrl.trim().removeSuffix("/"))
            val path = uri.path.orEmpty().trimEnd('/')
            val scheme = uri.scheme.orEmpty().lowercase(Locale.ROOT)
            val port = uri.port.takeIf { it >= 0 && it != if (scheme == "https") 443 else 80 }?.let { ":$it" }.orEmpty()
            "$scheme://${uri.host.orEmpty().lowercase(Locale.ROOT)}$port$path"
        }.getOrDefault(serverUrl.trim().removeSuffix("/"))

    /** 已知 JWT 到期时间约束冷启动读闸；不含 exp 的兼容令牌仍受快照硬 TTL 限制。 */
    private fun credentialExpiresAt(token: String): Long = runCatching {
        val raw = String(java.util.Base64.getUrlDecoder().decode(token.split('.')[1]), Charsets.UTF_8)
        val seconds = Json.parseToJsonElement(raw).jsonObject["exp"]?.jsonPrimitive?.content?.toLongOrNull()
            ?: return@runCatching Long.MAX_VALUE
        Math.multiplyExact(seconds.coerceAtLeast(0), 1000L)
    }.getOrDefault(Long.MAX_VALUE)

    /** 对服务与令牌计算不可逆绑定，身份补读和新建仓库不会改变同一认证的代次。 */
    private fun authenticationSignature(serverUrl: String, token: String): String =
        digest("${canonicalServer(serverUrl)}|${digest(token)}")

    /** 插件桥必须仍持有当前真实认证，旧桥回调不能借用新账号的代次写入。 */
    fun generationForAuthentication(context: Context, serverUrl: String, token: String): String? = synchronized(sessionWriteLock) {
        activeRecord(context)?.takeIf { it.authentication == authenticationSignature(serverUrl, token) }?.generation
    }

    /** 激活当前认证；同令牌的恢复与身份补读沿用读闸，换认证先撤销旧内容再开放新代次。 */
    fun activateSession(context: Context, auth: SessionState.Authenticated): Boolean = synchronized(sessionWriteLock) {
        val signature = authenticationSignature(auth.serverUrl, auth.token)
        val previous = activeRecord(context)
        if (previous?.authentication == signature) return@synchronized true
        if (!writeRecord(context, null)) return@synchronized false
        clearSnapshots(context)
        val (owner, scope) = sessionIdentity(auth)
        val record = WidgetSessionRecord(owner, scope, UUID.randomUUID().toString(), signature, credentialExpiresAt(auth.token))
        if (!writeRecord(context, record)) return@synchronized false
        mirrorRecord(context, record)
        true
    }

    /** 耐久关闭当前读闸；失败时仍在当前进程闭锁，调用方不能报告注销成功。 */
    fun deactivateSession(context: Context): Boolean = synchronized(sessionWriteLock) {
        val revoked = writeRecord(context, null)
        context.getSharedPreferences(SESSION_PREF_NAME, Context.MODE_PRIVATE).edit().clear().apply()
        revoked
    }

    /** 从独立耐久读闸取得代次，绝不单凭可能滞留磁盘的 Preferences 授权。 */
    fun currentGeneration(context: Context): String? = activeRecord(context)?.generation

    /** 判断当前进程和耐久读闸是否都允许私有快照读取。 */
    fun hasActiveScope(context: Context): Boolean = activeRecord(context) != null

    /** 为无真实秘密的契约测试和外部受控集成保存完整作用域读闸。 */
    fun setActiveScope(context: Context, owner: String, scope: String) = synchronized(sessionWriteLock) {
        if (owner.isBlank() || scope.isBlank()) return@synchronized
        val record = WidgetSessionRecord(owner, scope, "test:$scope", "test:$scope")
        if (writeRecord(context, record)) mirrorRecord(context, record)
    }

    /** 偏好仅保留兼容镜像，所有授权仍以独立读闸为准。 */
    private fun mirrorRecord(context: Context, record: WidgetSessionRecord) {
        context.getSharedPreferences(SESSION_PREF_NAME, Context.MODE_PRIVATE).edit()
            .putString(OWNER_KEY, record.owner).putString(SCOPE_KEY, record.scope)
            .putString(GENERATION_KEY, record.generation).putString(AUTH_SIGNATURE_KEY, record.authentication).apply()
    }

    /** 在线程内原子校验作用域代次并提交异步快照，注销或换实例先到则拒绝写回。 */
    fun commitIfCurrent(context: Context, expectedGeneration: String, commit: () -> Unit): Boolean =
        synchronized(sessionWriteLock) {
            if (expectedGeneration.isBlank() || currentGeneration(context) != expectedGeneration) return@synchronized false
            commit()
            true
        }

    /** 为指定偏好项写入当前会话的 owner/scope 与生成、到期时间。 */
    fun stampCurrentScope(
        editor: SharedPreferences.Editor,
        context: Context,
        nowMs: Long = System.currentTimeMillis(),
        prefix: String = "",
        stale: Boolean = false,
    ): SharedPreferences.Editor {
        val active = activeRecord(context)
        val owner = active?.owner
        val scope = active?.scope
        val generation = active?.generation
        if (owner.isNullOrBlank() || scope.isNullOrBlank()) {
            return editor.remove("${prefix}${OWNER_KEY}")
                .remove("${prefix}${SCOPE_KEY}")
                .remove("${prefix}${GENERATION_KEY}")
                .remove("${prefix}${GENERATED_AT_KEY}")
                .remove("${prefix}${EXPIRES_AT_KEY}")
                .putBoolean("${prefix}${STALE_KEY}", true)
        }
        return editor.putString("${prefix}${OWNER_KEY}", owner)
            .putString("${prefix}${SCOPE_KEY}", scope)
            .putString("${prefix}${GENERATION_KEY}", generation)
            .putLong("${prefix}${GENERATED_AT_KEY}", nowMs)
            .putLong("${prefix}${EXPIRES_AT_KEY}", minOf(nowMs + SNAPSHOT_TTL_MS, active?.expiresAtMs ?: 0L))
            .putBoolean("${prefix}${STALE_KEY}", stale)
    }

    /** 投影运行态缓存时保留原始生成时间与硬到期时间，不能借桌面刷新为缓存续期。 */
    fun copySnapshotEnvelope(
        editor: SharedPreferences.Editor,
        context: Context,
        source: SharedPreferences,
        sourcePrefix: String,
        targetPrefix: String,
        stale: Boolean = false,
    ): SharedPreferences.Editor {
        if (!matchesActiveScope(context, source, sourcePrefix) ||
            freshness(context, source, prefix = sourcePrefix) !in setOf(Freshness.FRESH, Freshness.STALE)) {
            return editor.remove("${targetPrefix}${OWNER_KEY}").remove("${targetPrefix}${SCOPE_KEY}")
                .remove("${targetPrefix}${GENERATION_KEY}").remove("${targetPrefix}${GENERATED_AT_KEY}")
                .remove("${targetPrefix}${EXPIRES_AT_KEY}").putBoolean("${targetPrefix}${STALE_KEY}", true)
        }
        return editor.putString("${targetPrefix}${OWNER_KEY}", source.getString("${sourcePrefix}${OWNER_KEY}", null))
            .putString("${targetPrefix}${SCOPE_KEY}", source.getString("${sourcePrefix}${SCOPE_KEY}", null))
            .putString("${targetPrefix}${GENERATION_KEY}", source.getString("${sourcePrefix}${GENERATION_KEY}", null))
            .putLong("${targetPrefix}${GENERATED_AT_KEY}", source.getLong("${sourcePrefix}${GENERATED_AT_KEY}", 0))
            .putLong("${targetPrefix}${EXPIRES_AT_KEY}", source.getLong("${sourcePrefix}${EXPIRES_AT_KEY}", 0))
            .putBoolean("${targetPrefix}${STALE_KEY}", stale || source.getBoolean("${sourcePrefix}${STALE_KEY}", false))
    }

    /** 比较快照与当前会话并判断新鲜、陈旧或过期；无信封的旧缓存按过期处理。 */
    fun freshness(
        context: Context,
        prefs: SharedPreferences,
        nowMs: Long = System.currentTimeMillis(),
        prefix: String = "",
    ): Freshness {
        val active = activeRecord(context)
        val owner = active?.owner
        val scope = active?.scope
        val generation = active?.generation
        val snapshotOwner = prefs.getString("${prefix}${OWNER_KEY}", null)
        val snapshotScope = prefs.getString("${prefix}${SCOPE_KEY}", null)
        val snapshotGeneration = prefs.getString("${prefix}${GENERATION_KEY}", null)
        val generatedAt = prefs.getLong("${prefix}${GENERATED_AT_KEY}", 0L)
        val expiresAt = prefs.getLong("${prefix}${EXPIRES_AT_KEY}", 0L)
        if (owner.isNullOrBlank() || scope.isNullOrBlank() || generation.isNullOrBlank()) return Freshness.LOGGED_OUT
        val scopeMatches = owner == snapshotOwner && scope == snapshotScope && generation == snapshotGeneration
        if (!scopeMatches) {
            val hasOtherScope = !snapshotOwner.isNullOrBlank() || !snapshotScope.isNullOrBlank() || !snapshotGeneration.isNullOrBlank()
            return if (!hasOtherScope && prefs.getBoolean("${prefix}${STALE_KEY}", false)) Freshness.STALE else Freshness.UNAVAILABLE
        }
        if (expiresAt <= nowMs) {
            return Freshness.EXPIRED
        }
        if (prefs.getBoolean("${prefix}${STALE_KEY}", false) || generatedAt <= 0L || nowMs - generatedAt >= STALE_AFTER_MS) {
            return Freshness.STALE
        }
        return Freshness.FRESH
    }

    /** 判断偏好项是否来自当前完整 owner/scope/generation，供状态提示避免暴露错账号缓存。 */
    fun matchesActiveScope(context: Context, prefs: SharedPreferences, prefix: String = ""): Boolean {
        val active = activeRecord(context) ?: return false
        return active.owner == prefs.getString("${prefix}${OWNER_KEY}", null) &&
            active.scope == prefs.getString("${prefix}${SCOPE_KEY}", null) &&
            active.generation == prefs.getString("${prefix}${GENERATION_KEY}", null)
    }

    /** 标记最近一次刷新失败，保留卡片布局供用户稍后重试。 */
    fun markRefreshFailed(prefs: SharedPreferences, prefix: String = "") {
        prefs.edit().putBoolean("${prefix}${STALE_KEY}", true).apply()
    }

    /** 仅当刷新仍属于捕获时的会话代次时标记失败，阻止旧请求污染新账号的空态。 */
    fun markRefreshFailedIfCurrent(
        context: Context,
        expectedGeneration: String,
        prefs: SharedPreferences,
        prefix: String = "",
    ): Boolean = synchronized(sessionWriteLock) {
        if (expectedGeneration.isBlank() || currentGeneration(context) != expectedGeneration) return@synchronized false
        prefs.edit().putBoolean("${prefix}${STALE_KEY}", true).apply()
        true
    }

    /** 清理主体、播放与插件私有数据，同时保留插件卡片的用户布局配置。 */
    fun clearPrivateData(context: Context): Boolean = synchronized(sessionWriteLock) {
        val revoked = deactivateSession(context)
        clearSnapshots(context)
        revoked
    }

    /** 清理仅影响缓存内容；布局保留，耐久读闸负责拦截未及时落盘的旧缓存。 */
    private fun clearSnapshots(context: Context) {
            context.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE).edit().clear().apply()
            context.getSharedPreferences("mp_now_playing_widget_v1", Context.MODE_PRIVATE).edit().clear().apply()
            val pluginPrefs = context.getSharedPreferences("mp_plugin_widgets_v1", Context.MODE_PRIVATE)
            val ids = (pluginPrefs.getStringSet("configured_ids", emptySet()) ?: emptySet()).toList()
            val edit = pluginPrefs.edit()
            ids.forEach { id ->
                // overview 的 plugin_name 是用户服务主机名，插件类的同名键才是保留布局所需的插件身份名。
                if (pluginPrefs.getString("w_${id}_kind", null) == "overview") edit.remove("w_${id}_plugin_name")
                listOf("lines", "updated", "payload_json", "subtitle", "badge", "dash_name", OWNER_KEY, SCOPE_KEY, GENERATION_KEY, GENERATED_AT_KEY, EXPIRES_AT_KEY, STALE_KEY)
                    .forEach { field -> edit.remove("w_${id}_$field") }
            }
            pluginPrefs.all.keys.filter { it.startsWith("rt_") }.forEach(edit::remove)
            edit.apply()
            requestPrivateSnapshotRedraw(context)
    }

    /** 显式通知本包每个已放置组件；标准更新广播必须携带 ID 才会进入 AppWidgetProvider.onUpdate。 */
    private fun requestPrivateSnapshotRedraw(context: Context) {
        runCatching {
            val manager = AppWidgetManager.getInstance(context)
            manager.installedProviders.map { it.provider }
                .filter { it.packageName == context.packageName }.distinct().forEach { provider ->
                    runCatching {
                        val ids = manager.getAppWidgetIds(provider)
                        if (ids.isNotEmpty()) {
                            context.sendBroadcast(Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                                .setComponent(provider)
                                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids))
                        }
                    }
                }
        }
    }

    /** 将归属值转换为不可逆的十六进制 SHA-256 指纹。 */
    private fun digest(raw: String): String = MessageDigest.getInstance("SHA-256")
        .digest(raw.toByteArray(Charsets.UTF_8))
        .joinToString("") { "%02x".format(it) }

    /** 小组件快照在当前会话中的可见新鲜度。 */
    enum class Freshness { LOGGED_OUT, UNAVAILABLE, EXPIRED, STALE, FRESH }
}
