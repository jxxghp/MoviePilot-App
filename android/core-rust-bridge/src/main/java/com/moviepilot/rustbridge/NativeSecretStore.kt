package com.moviepilot.rustbridge

import android.content.Context
import android.content.SharedPreferences
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.security.MessageDigest

/** 已保存的 MoviePilot 服务实例条目。 */
@Serializable
data class SavedServerEntry(
    val id: String,
    val name: String,
    val url: String,
    val username: String = "",
    val lastUsedEpochMs: Long = System.currentTimeMillis(),
)

/** 按实例缓存的非敏感全局图片策略快照（对应 `/api/v1/system/global?token=moviepilot`）。 */
@Serializable
data class GlobalImageConfigSnapshot(
    val globalImageCache: Boolean = false,
    val tmdbImageDomain: String = "image.tmdb.org",
    val bangumiProxyEnable: Boolean = false,
    val bangumiImageDomain: String = "",
)

/**
 * ADR-02 Android 原生安全凭据存储：基于 Android Keystore AES-256-GCM 加密保护令牌与账号凭据，
 * 不在源码、日志或明文偏好中落盘真实密钥。
 */
class NativeSecretStore internal constructor(
    private val prefs: SharedPreferences,
    private val cipher: NativeSecretCipher,
) {
    /** 正式环境始终使用应用私有偏好与 Android Keystore，不允许业务侧注入替代密钥。 */
    constructor(context: Context) : this(
        context.getSharedPreferences("mp_native_secure_store", Context.MODE_PRIVATE),
        AndroidKeystoreSecretCipher(),
    )

    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    /** 密文内部再次绑定完整实例，防止错绑、迁移错误或复制偏好键后串用秘密。 */
    @Serializable
    private data class BoundValue(val identity: String, val value: String)

    /** 账号与密码作为一个原子载荷保存，不能从不同写入轮次拼接。 */
    @Serializable
    private data class RememberedCredentials(val username: String, val password: String)

    /** 升级后若旧秘密无法证明归属，则恢复地址但要求用户重新登录。 */
    val discardedLegacySecrets: Boolean

    companion object {
        private const val KEY_SERVERS = "saved_servers_v1"
        private const val KEY_ACTIVE_SERVER = "active_server_url_v1"
        private const val KEY_KEEP_LOGIN = "keep_login_v1"
        private const val KEY_REMEMBER_CREDS = "remember_creds_v1"
        private const val KEY_ALLOW_INSECURE_TLS = "allow_insecure_tls_v1"
        private val credentialLock = Any()

        /** 对规范化完整实例地址取摘要，保留反代子路径和大小写，不使用可碰撞的 32 位哈希。 */
        fun instanceId(serverUrl: String): String = MessageDigest.getInstance("SHA-256")
            .digest(canonicalIdentity(serverUrl).toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }

        /** 所有存取使用同一 Rust 地址合同，默认端口、主机大小写和尾斜线别名不能产生不同绑定。 */
        private fun canonicalIdentity(serverUrl: String): String =
            RustCoreBridge.normalizeAddress(serverUrl).getOrThrow()
    }

    init {
        // 旧密文没有实例绑定，即使当前列表只有一项也不能证明归属；不读取或猜测迁移。
        val legacyKeys = prefs.all.keys.filter { it.matches(Regex("^(tok|usr|pwd|img_cfg|cf_oauth)_-?\\d+$")) }
        discardedLegacySecrets = legacyKeys.any { !it.startsWith("img_cfg_") }
        if (legacyKeys.isNotEmpty()) {
            val editor = prefs.edit()
            legacyKeys.forEach(editor::remove)
            editor.apply()
        }
    }

    /** 生成带格式版本和数据类型的键；输入须为仓库已验证的规范化地址或源。 */
    private fun scopedKey(kind: String, identity: String): String = "${kind}_v2_${instanceId(identity)}"

    /** 加密身份及完整载荷后一次写入，避免账号、密码或实例绑定独立更新。 */
    private fun saveSecret(kind: String, identity: String, value: String) {
        val payload = json.encodeToString(BoundValue(canonicalIdentity(identity), value))
        prefs.edit().putString(scopedKey(kind, identity), cipher.encrypt(payload)).apply()
    }

    /** 只有成功解密且完整身份精确匹配时才允许读取，损坏内容保持未知。 */
    private fun loadSecret(kind: String, identity: String): String? {
        val raw = prefs.getString(scopedKey(kind, identity), null) ?: return null
        val plain = cipher.decrypt(raw) ?: return null
        return decodeBoundValue(plain, identity)
    }

    /** 读取载荷中的完整绑定，不以偏好键或服务列表中的名称替代身份校验。 */
    private fun decodeBoundValue(raw: String, identity: String): String? = runCatching {
        json.decodeFromString<BoundValue>(raw).takeIf { it.identity == canonicalIdentity(identity) }?.value
    }.getOrNull()

    /** 按实例隔离保存访问令牌。 */
    fun saveToken(serverUrl: String, token: String) {
        saveSecret("tok", serverUrl, token)
    }

    /** 读取指定实例的访问令牌。 */
    fun loadToken(serverUrl: String): String? {
        return loadSecret("tok", serverUrl)
    }

    /** 清除指定实例的访问令牌（401 或主动登出时立即调用）。 */
    fun clearToken(serverUrl: String) {
        prefs.edit().remove(scopedKey("tok", serverUrl)).apply()
    }

    /** 按实例安全保存账号与密码（仅在用户开启「记住账号密码」时使用）。 */
    fun saveCredentials(serverUrl: String, username: String, password: String): Unit = synchronized(credentialLock) {
        if (!remembersCredentials(serverUrl)) {
            clearCredentials(serverUrl)
            return@synchronized
        }
        saveSecret("cred", serverUrl, json.encodeToString(RememberedCredentials(username, password)))
    }

    /** 读取指定实例已保存的账号与密码。 */
    fun loadCredentials(serverUrl: String): Pair<String, String>? = synchronized(credentialLock) {
        if (!remembersCredentials(serverUrl)) return@synchronized null
        val raw = loadSecret("cred", serverUrl) ?: return@synchronized null
        val record = runCatching { json.decodeFromString<RememberedCredentials>(raw) }.getOrNull() ?: return@synchronized null
        record.username to record.password
    }

    /** 查询本实例的记忆选择；升级仅继承旧开关偏好，不继承无法验证绑定的旧密码。 */
    fun remembersCredentials(serverUrl: String): Boolean = synchronized(credentialLock) {
        prefs.getBoolean(scopedKey("remember_creds", serverUrl), prefs.getBoolean(KEY_REMEMBER_CREDS, false))
    }

    /** 关闭时同步删除当前实例的密码，只有持久化成功才应向用户展示操作已完成。 */
    fun setRememberCredentials(serverUrl: String, enabled: Boolean): Boolean = synchronized(credentialLock) {
        val editor = prefs.edit().putBoolean(scopedKey("remember_creds", serverUrl), enabled)
        if (!enabled) editor.remove(scopedKey("cred", serverUrl))
        editor.commit()
    }

    /** 删除本实例已记忆账号密码，不触及其他服务与保持登录令牌。 */
    fun clearCredentials(serverUrl: String): Boolean = synchronized(credentialLock) {
        prefs.edit().remove(scopedKey("cred", serverUrl)).commit()
    }

    /** 保存任意本机私有加密配置（如本机 SMB 源），不参与服务端会话隔离。 */
    fun saveEncryptedValue(key: String, value: String) {
        prefs.edit().putString("local_$key", cipher.encrypt(value)).apply()
    }

    /** 读取本机私有加密配置；缺失或解密失败返回 null。 */
    fun loadEncryptedValue(key: String): String? =
        prefs.getString("local_$key", null)?.let(cipher::decrypt)

    /** 删除本机私有加密配置。 */
    fun removeEncryptedValue(key: String) {
        prefs.edit().remove("local_$key").apply()
    }

    /** 按规范化实例源加密保存 Cloudflare Access OAuth 会话 JSON。 */
    fun saveCloudflareSessionJson(originKey: String, payloadJson: String) {
        saveSecret("cf_oauth", originKey, payloadJson)
    }

    /** 读取并解密指定实例源的 Cloudflare Access OAuth 会话 JSON。 */
    fun loadCloudflareSessionJson(originKey: String): String? {
        return loadSecret("cf_oauth", originKey)
    }

    /** 清除指定实例源的 Cloudflare Access OAuth 会话。 */
    fun clearCloudflareSession(originKey: String) {
        prefs.edit().remove(scopedKey("cf_oauth", originKey)).apply()
    }

    /** 忘记实例并撤销密码记忆；同锁序列化迟到的凭据写入，损坏的旧地址仍允许删除。 */
    fun forgetServer(serverUrl: String): Unit = synchronized(credentialLock) {
        val identity = runCatching { canonicalIdentity(serverUrl) }.getOrNull()
        if (identity != null) {
            clearToken(identity)
            val originKey = CloudflareAccessOAuthManager.normalizedOriginKey(identity)
            if (!originKey.isNullOrBlank()) clearCloudflareSession(originKey)
            prefs.edit()
                .remove(scopedKey("cred", identity))
                // 保留明确的撤销标记，避免继承旧全局开关后被迟到调用重新记忆。
                .putBoolean(scopedKey("remember_creds", identity), false)
                .remove(scopedKey("img_cfg", identity))
                .apply()
        }
        val remaining = loadServers().filterNot { it.url == (identity ?: serverUrl) }
        saveServers(remaining)
        val active = activeServerUrl()
        val activeIdentity = active?.let { runCatching { canonicalIdentity(it) }.getOrNull() }
        if (active != null && (activeIdentity == null || activeIdentity == identity || active == serverUrl)) {
            setActiveServerUrl(remaining.firstOrNull()?.url)
        }
    }

    /** 按实例保存全局图片缓存与图源域名配置快照。 */
    fun saveGlobalImageConfig(serverUrl: String, config: GlobalImageConfigSnapshot) {
        val payload = BoundValue(canonicalIdentity(serverUrl), json.encodeToString(config))
        prefs.edit().putString(scopedKey("img_cfg", serverUrl), json.encodeToString(payload)).apply()
    }

    /** 读取指定实例上次同步的全局图片配置快照。 */
    fun loadGlobalImageConfig(serverUrl: String): GlobalImageConfigSnapshot? {
        val raw = prefs.getString(scopedKey("img_cfg", serverUrl), null) ?: return null
        val value = decodeBoundValue(raw, serverUrl) ?: return null
        return runCatching { json.decodeFromString<GlobalImageConfigSnapshot>(value) }.getOrNull()
    }

    /** 读取已保存服务列表（按最近使用倒序）。 */
    fun loadServers(): List<SavedServerEntry> {
        val raw = prefs.getString(KEY_SERVERS, null) ?: return emptyList()
        val saved = runCatching { json.decodeFromString<List<SavedServerEntry>>(raw) }.getOrDefault(emptyList())
        val updated = saved.map { entry ->
            // 损坏的旧目录项保留供用户删除，不能因 ID 升级让整个服务器列表无法打开。
            runCatching {
                val normalized = canonicalIdentity(entry.url)
                entry.copy(id = instanceId(normalized), url = normalized)
            }.getOrDefault(entry)
        }
        if (updated != saved) saveServers(updated)
        return updated.sortedByDescending { it.lastUsedEpochMs }
    }

    /** 新增或更新已保存的服务地址。 */
    fun upsertServer(entry: SavedServerEntry) {
        val updated = loadServers().filterNot { it.url == canonicalIdentity(entry.url) } + entry.copy(
            id = instanceId(entry.url), url = canonicalIdentity(entry.url),
        )
        saveServers(updated)
    }

    /** 保存非敏感服务目录，实例身份始终从完整地址派生。 */
    private fun saveServers(list: List<SavedServerEntry>) {
        prefs.edit().putString(KEY_SERVERS, json.encodeToString(list)).apply()
    }

    /** 返回上次使用的实例地址，不等同于已认证会话。 */
    fun activeServerUrl(): String? = prefs.getString(KEY_ACTIVE_SERVER, null)

    /** 设置或清除活动地址；不修改其他实例的凭据。 */
    fun setActiveServerUrl(url: String?) {
        prefs.edit().apply {
            if (url == null) remove(KEY_ACTIVE_SERVER) else putString(KEY_ACTIVE_SERVER, url)
        }.apply()
    }

    /** 当前保持登录策略，关闭时冷启动不恢复令牌。 */
    var keepLogin: Boolean
        get() = prefs.getBoolean(KEY_KEEP_LOGIN, true)
        set(value) = prefs.edit().putBoolean(KEY_KEEP_LOGIN, value).apply()

    /** 用户显式允许的自签名证书策略，由网络层消费。 */
    var allowSelfSignedTls: Boolean
        get() = prefs.getBoolean(KEY_ALLOW_INSECURE_TLS, false)
        set(value) = prefs.edit().putBoolean(KEY_ALLOW_INSECURE_TLS, value).apply()
}
