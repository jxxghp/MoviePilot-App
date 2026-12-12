package com.moviepilot.rustbridge

import android.content.Context
import android.content.SharedPreferences
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.security.MessageDigest
import java.util.UUID
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import android.system.Os
import android.system.OsConstants
import java.nio.file.LinkOption
import java.nio.file.NoSuchFileException
import java.nio.file.attribute.BasicFileAttributes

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

/** 认证日志状态；PREPARED 可以恢复旧值，COMMITTED 表示日志已耐久确认的提交点。 */
internal enum class AuthenticationJournalPhase { PREPARED, COMMITTED }

/** 只含交易 ID、偏好键名和状态，不保存账号、令牌、密码或密文。 */
internal data class AuthenticationJournalRecord(
    val transactionId: String,
    val phase: AuthenticationJournalPhase,
    val keys: Set<String>,
)

/** 独立于 Preferences 的认证中断日志，只允许记录非敏感交易元数据。 */
internal interface AuthenticationJournal {
    /** 返回未确认提交记录；损坏或不完整记录必须抛错而不是报告无记录。 */
    fun read(): AuthenticationJournalRecord?
    /** 原子写入并同步目录；正常返回才表示新状态可作为耐久边界。 */
    fun write(record: AuthenticationJournalRecord)
    /** 删除已提交日志；删除失败时保留可再次识别的原记录。 */
    fun clear()
}

/** 使用应用私有文件、原子替换和 fsync 保存认证中断日志；不含任何登录秘密。 */
internal class FileAuthenticationJournal(
    private val directory: File,
    private val syncDirectory: (File) -> Unit = ::syncAuthenticationJournalDirectory,
) : AuthenticationJournal {
    private val file = File(directory, "authentication-pending-v1")
    private val staging = File(directory, "authentication-pending-v1.new")

    /** 严格读取完整记录；残留准备文件不能遮蔽已命名的主日志状态。 */
    override fun read(): AuthenticationJournalRecord? {
        val mainExists = journalFileExists(file)
        val stagingExists = journalFileExists(staging)
        if (!mainExists && !stagingExists) return null
        val source = if (mainExists) file else staging
        val lines = source.readLines(Charsets.UTF_8)
        check(lines.size >= 4 && lines[0] == "MoviePilot authentication journal v1") { "认证恢复日志损坏" }
        val phase = AuthenticationJournalPhase.valueOf(lines[1])
        val transactionId = lines[2]
        val keys = lines.drop(3).filter { it.isNotEmpty() }.toSet()
        check(transactionId.matches(Regex("[0-9a-f]{32}"))) { "认证恢复日志交易标识无效" }
        check(keys.isNotEmpty() && keys.all {
            it == "saved_servers_v1" || it == "active_server_url_v1" || it.matches(Regex("^(tok|cred)_v2_[0-9a-f]{64}$"))
        }) { "认证恢复日志键无效" }
        // staging 尚未经过原子替换和目录同步，绝不能将其中 COMMITTED 当作已提交。
        return AuthenticationJournalRecord(
            transactionId,
            if (mainExists) phase else AuthenticationJournalPhase.PREPARED,
            keys,
        )
    }

    /** 区分真正不存在与权限/文件系统错误，避免不可读日志被当作没有未完成交易。 */
    private fun journalFileExists(candidate: File): Boolean = try {
        Files.readAttributes(candidate.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
        true
    } catch (_: NoSuchFileException) {
        false
    }

    /** 文件数据和目录替换都必须落盘，COMMITTED 才能成为会话激活线性化点。 */
    override fun write(record: AuthenticationJournalRecord) {
        check(record.transactionId.matches(Regex("[0-9a-f]{32}")))
        check(record.keys.isNotEmpty() && record.keys.all {
            it == "saved_servers_v1" || it == "active_server_url_v1" || it.matches(Regex("^(tok|cred)_v2_[0-9a-f]{64}$"))
        })
        check(directory.isDirectory || directory.mkdirs()) { "无法建立认证恢复目录" }
        val contents = listOf(
            "MoviePilot authentication journal v1", record.phase.name, record.transactionId,
        ) + record.keys.sorted()
        FileOutputStream(staging).use { stream ->
            stream.write((contents.joinToString("\n") + "\n").toByteArray(Charsets.UTF_8))
            stream.fd.sync()
        }
        Files.move(staging.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        syncDirectory(directory)
    }

    /** 只在偏好清理完成后作为 GC 删除；目录同步失败保留/重建原状态。 */
    override fun clear() {
        val original = read() ?: return
        try {
            if (journalFileExists(staging)) Files.delete(staging.toPath())
            if (journalFileExists(file)) Files.delete(file.toPath())
            syncDirectory(directory)
        } catch (error: Exception) {
            try { write(original) } catch (restoreError: Exception) { error.addSuppressed(restoreError) }
            throw error
        }
    }
}

/** Android 上打开并同步日志目录，确保 rename/unlink 的元数据与文件内容一样得到确认。 */
private fun syncAuthenticationJournalDirectory(directory: File) {
    val descriptor = Os.open(directory.absolutePath, OsConstants.O_RDONLY, 0)
    try { Os.fsync(descriptor) } finally { Os.close(descriptor) }
}

/**
 * ADR-02 Android 原生安全凭据存储：基于 Android Keystore AES-256-GCM 加密保护令牌与账号凭据，
 * 不在源码、日志或明文偏好中落盘真实密钥。
 */
class NativeSecretStore internal constructor(
    private val prefs: SharedPreferences,
    private val cipher: NativeSecretCipher,
    private val authenticationJournal: AuthenticationJournal,
) {
    /** 正式环境始终使用应用私有偏好与 Android Keystore，不允许业务侧注入替代密钥。 */
    constructor(context: Context) : this(
        context.getSharedPreferences("mp_native_secure_store", Context.MODE_PRIVATE),
        AndroidKeystoreSecretCipher(),
        FileAuthenticationJournal(context.filesDir),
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

    /** 中断恢复失败时明确要求重试；恢复成功也说明为何需要重新登录。 */
    var authenticationRecoveryNotice: String? = null
        private set
    private var authenticationRecoveryBlocked = false
    private var authenticationRecoveryUncertain = false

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
            editor.commit()
        }
        recoverAuthentication()
    }

    /**
     * 启动、登录重试和秘密读取的统一恢复入口；删除候选秘密真正落盘后才允许清日志。
     * 恢复失败保留隔离状态，后续显式登录会再次尝试，不向调用方传播启动异常。
     */
    internal fun recoverAuthentication(): Boolean = synchronized(credentialLock) {
        try {
            val record = authenticationJournal.read()
            if (authenticationRecoveryUncertain) throw IOException("认证提交状态需重启后恢复")
            if (record == null) {
                authenticationRecoveryBlocked = false
                return@synchronized true
            }
            if (record.phase == AuthenticationJournalPhase.PREPARED) {
                val restored = restoreAuthenticationBackup(record)
                check(restored) { "未能还原中断的登录状态" }
                check(cleanupAuthenticationBackup(record)) { "未能清除认证回滚备份" }
                authenticationJournal.clear()
                authenticationRecoveryNotice = "上次登录未完成，已还原原有登录状态，请重新登录。"
            }
            // COMMITTED 是成功状态，残留日志仅作 GC；删除失败不能撤销已耐久提交。
            if (record.phase == AuthenticationJournalPhase.COMMITTED) {
                val backupsRemoved = cleanupAuthenticationBackup(record)
                if (backupsRemoved) runCatching { authenticationJournal.clear() }
            }
            authenticationRecoveryBlocked = false
            true
        } catch (error: Exception) {
            authenticationRecoveryBlocked = true
            authenticationRecoveryNotice = "本机登录状态恢复失败，请重试登录；若仍失败，请清除应用数据后重新连接。"
            false
        }
    }

    /** 将候选写入前的加密令牌/密码偏好快照原样恢复；无备份表示候选 Editor 尚未落盘。 */
    private fun restoreAuthenticationBackup(record: AuthenticationJournalRecord): Boolean {
        val editor = prefs.edit()
        var found = 0
        record.keys.sorted().forEachIndexed { index, key ->
            val presentKey = authenticationBackupPresentKey(record.transactionId, index)
            if (prefs.contains(presentKey)) {
                found++
                val backupKey = authenticationBackupValueKey(record.transactionId, index)
                val wasPresent = prefs.getBoolean(presentKey, false)
                val oldValue = prefs.getString(backupKey, null)
                check(wasPresent == (oldValue != null)) { "认证回滚备份不完整" }
                if (wasPresent) editor.putString(key, oldValue!!) else editor.remove(key)
            }
        }
        check(found == 0 || found == record.keys.size) { "认证回滚备份集合不完整" }
        if (found == 0) return true
        return editor.commit()
    }

    /** 清除随候选 Editor 原子写入的备份；失败时 PREPARED/COMMITTED 日志留待下一次重试。 */
    private fun cleanupAuthenticationBackup(record: AuthenticationJournalRecord): Boolean {
        val editor = prefs.edit()
        record.keys.sorted().indices.forEach { index ->
            editor.remove(authenticationBackupPresentKey(record.transactionId, index))
            editor.remove(authenticationBackupValueKey(record.transactionId, index))
        }
        return editor.commit()
    }

    /** 生成只含随机交易标识与索引的偏好备份键。 */
    private fun authenticationBackupPresentKey(transactionId: String, index: Int): String =
        "auth_backup_present_v1_${transactionId}_$index"

    /** 备份内容仅为原有加密载荷，由候选 Editor 与交易日志保护原样回滚。 */
    private fun authenticationBackupValueKey(transactionId: String, index: Int): String =
        "auth_backup_value_v1_${transactionId}_$index"

    /** 失败写入后恢复 SharedPreferences 的内存视图，避免报错后当前会话读不到原凭据。 */
    private fun restorePreferenceSnapshot(keys: Set<String>, snapshot: Map<String, Any>) {
        val editor = prefs.edit()
        keys.forEach(editor::remove)
        snapshot.forEach { (key, value) ->
            when (value) {
                is String -> editor.putString(key, value)
                is Boolean -> editor.putBoolean(key, value)
                is Int -> editor.putInt(key, value)
                is Long -> editor.putLong(key, value)
                is Float -> editor.putFloat(key, value)
                is Set<*> -> {
                    check(value.all { it is String }) { "SharedPreferences 集合类型无法恢复" }
                    @Suppress("UNCHECKED_CAST")
                    editor.putStringSet(key, value as Set<String>)
                }
                else -> error("SharedPreferences 类型无法恢复：$key")
            }
        }
        editor.apply()
    }

    /** 用同一把认证锁执行严格 commit；false/异常时尽力恢复旧内存快照并继续失败关闭。 */
    private fun commitWithMemoryRollback(keys: Set<String>, configure: (SharedPreferences.Editor) -> Unit): Boolean =
        synchronized(credentialLock) {
            val currentValues = prefs.all
            val snapshot = keys.mapNotNull { key -> currentValues[key]?.let { key to it } }.toMap()
            val editor = prefs.edit()
            configure(editor)
            try {
                if (editor.commit()) return@synchronized true
                restorePreferenceSnapshot(keys, snapshot)
                false
            } catch (error: Exception) {
                try {
                    restorePreferenceSnapshot(keys, snapshot)
                } catch (restoreError: Exception) {
                    error.addSuppressed(restoreError)
                    authenticationRecoveryBlocked = true
                    authenticationRecoveryUncertain = true
                    authenticationRecoveryNotice = "本机存储状态不确定，请重启应用后重试。"
                }
                throw error
            }
        }

    /** 生成带格式版本和数据类型的键；输入须为仓库已验证的规范化地址或源。 */
    private fun scopedKey(kind: String, identity: String): String = "${kind}_v2_${instanceId(identity)}"

    /** 加密身份及完整载荷后一次写入，避免账号、密码或实例绑定独立更新。 */
    private fun saveSecret(kind: String, identity: String, value: String) {
        val payload = json.encodeToString(BoundValue(canonicalIdentity(identity), value))
        val key = scopedKey(kind, identity)
        check(commitWithMemoryRollback(setOf(key)) {
            it.putString(key, cipher.encrypt(payload))
        }) {
            "安全凭据未能写入本机存储"
        }
    }

    /** 只有成功解密且完整身份精确匹配时才允许读取，损坏内容保持未知。 */
    private fun loadSecret(kind: String, identity: String): String? = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized null
        val raw = prefs.getString(scopedKey(kind, identity), null) ?: return@synchronized null
        val plain = cipher.decrypt(raw) ?: return@synchronized null
        decodeBoundValue(plain, identity)
    }

    /** 读取载荷中的完整绑定，不以偏好键或服务列表中的名称替代身份校验。 */
    private fun decodeBoundValue(raw: String, identity: String): String? = runCatching {
        json.decodeFromString<BoundValue>(raw).takeIf { it.identity == canonicalIdentity(identity) }?.value
    }.getOrNull()

    /** 在无中断交易时加密保存实例令牌；恢复未知时拒绝旁路写入。 */
    fun saveToken(serverUrl: String, token: String): Boolean = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized false
        val identity = canonicalIdentity(serverUrl)
        val payload = json.encodeToString(BoundValue(identity, token))
        val key = scopedKey("tok", identity)
        commitWithMemoryRollback(setOf(key)) { it.putString(key, cipher.encrypt(payload)) }
    }

    /** 读取指定实例的访问令牌；遇到恢复故障保持未知而不读取候选值。 */
    fun loadToken(serverUrl: String): String? = loadSecret("tok", serverUrl)

    /** 只有恢复完成且严格提交成功才清除实例令牌。 */
    fun clearToken(serverUrl: String): Boolean = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized false
        val key = scopedKey("tok", serverUrl)
        commitWithMemoryRollback(setOf(key)) { it.remove(key) }
    }

    /** 按实例安全保存账号密码，只有提交成功才报告记忆完成。 */
    fun saveCredentials(serverUrl: String, username: String, password: String): Boolean = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized false
        if (!remembersCredentials(serverUrl)) return@synchronized clearCredentials(serverUrl)
        saveSecret("cred", serverUrl, json.encodeToString(RememberedCredentials(username, password)))
        true
    }

    /**
     * 登录的唯一持久化提交：先加密所有秘密，再用同一个 Editor 原子提交令牌、凭据、目录和活动地址。
     * 与关闭记忆/遗忘共锁；加密或落盘期间取消时恢复原始密文，不靠重新加密猜测旧状态。
     */
    internal fun commitAuthentication(
        entry: SavedServerEntry,
        token: String,
        keepToken: Boolean,
        credentials: Pair<String, String>?,
        rememberCredentials: Boolean,
        ensureCurrent: () -> Unit,
    ): Result<Unit> = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized Result.failure(IOException("登录状态恢复失败"))
        val pendingJournal = try {
            authenticationJournal.read()
        } catch (error: Exception) {
            authenticationRecoveryBlocked = true
            authenticationRecoveryUncertain = true
            authenticationRecoveryNotice = "本机登录状态恢复失败，请重启应用后重试登录。"
            return@synchronized Result.failure(error)
        }
        if (pendingJournal != null) {
            return@synchronized Result.failure(IOException("认证状态清理仍在重试，请稍后重试登录"))
        }
        val identity = canonicalIdentity(entry.url)
        val tokenKey = scopedKey("tok", identity)
        val credentialKey = scopedKey("cred", identity)
        val keys = buildSet {
            add(tokenKey)
            if (credentials != null) add(credentialKey)
            add(KEY_SERVERS)
            add(KEY_ACTIVE_SERVER)
        }
        val transactionId = UUID.randomUUID().toString().replace("-", "")
        val prepared = AuthenticationJournalRecord(transactionId, AuthenticationJournalPhase.PREPARED, keys)
        var committedDurably = false
        try {
            ensureCurrent()
            val encodedToken = if (keepToken && keepLogin) cipher.encrypt(json.encodeToString(BoundValue(identity, token))) else null
            val encodedCredentials = if (credentials != null && rememberCredentials && remembersCredentials(identity)) {
                val pair = json.encodeToString(RememberedCredentials(credentials.first, credentials.second))
                cipher.encrypt(json.encodeToString(BoundValue(identity, pair)))
            } else null
            val existingServers = prefs.getString(KEY_SERVERS, null)?.let {
                runCatching { json.decodeFromString<List<SavedServerEntry>>(it) }.getOrDefault(emptyList())
            }.orEmpty().map { saved ->
                runCatching {
                    val savedIdentity = canonicalIdentity(saved.url)
                    saved.copy(id = instanceId(savedIdentity), url = savedIdentity)
                }.getOrDefault(saved)
            }
            val committedServers = existingServers.filterNot { saved ->
                runCatching { canonicalIdentity(saved.url) == identity }.getOrDefault(false)
            } + entry.copy(id = instanceId(identity), url = identity)
            val originals = keys.sorted().map { key -> key to prefs.getString(key, null) }
            ensureCurrent()
            // PREPARED 必须先耐久落盘；无论随后哪个 Preferences commit 中断都能识别。
            authenticationJournal.write(prepared)
            ensureCurrent()
            val editor = prefs.edit()
            originals.forEachIndexed { index, (key, oldValue) ->
                editor.putBoolean(authenticationBackupPresentKey(transactionId, index), oldValue != null)
                if (oldValue != null) editor.putString(authenticationBackupValueKey(transactionId, index), oldValue)
                val replacement = when (key) {
                    tokenKey -> encodedToken
                    credentialKey -> encodedCredentials
                    KEY_SERVERS -> json.encodeToString(committedServers)
                    KEY_ACTIVE_SERVER -> identity
                    else -> error("未知认证键")
                }
                if (replacement == null) editor.remove(key) else editor.putString(key, replacement)
            }
            check(editor.commit()) { "登录状态未能写入本机存储" }
            // 这是提交前最后一次取消检查；此后同步确认 COMMITTED 并激活，不再回滚或改报取消。
            ensureCurrent()
            authenticationJournal.write(prepared.copy(phase = AuthenticationJournalPhase.COMMITTED))
            committedDurably = true
            val backupsRemoved = runCatching { cleanupAuthenticationBackup(prepared) }.getOrDefault(false)
            if (backupsRemoved) runCatching { authenticationJournal.clear() }
            authenticationRecoveryBlocked = false
            authenticationRecoveryNotice = null
            Result.success(Unit)
        } catch (error: Exception) {
            if (committedDurably) {
                // COMMITTED 耐久完成后，仅剩 GC；清理异常不得撤销已提交登录。
                runCatching { cleanupAuthenticationBackup(prepared) }.getOrDefault(false)
                    .takeIf { it }?.let { runCatching { authenticationJournal.clear() } }
                authenticationRecoveryBlocked = false
                authenticationRecoveryNotice = null
                return@synchronized Result.success(Unit)
            }
            val journalState = try {
                authenticationJournal.read()
            } catch (journalError: Exception) {
                journalError.addSuppressed(error)
                authenticationRecoveryBlocked = true
                authenticationRecoveryUncertain = true
                authenticationRecoveryNotice = "本机登录状态恢复失败，请重启应用后重试登录。"
                if (error is java.util.concurrent.CancellationException) throw error
                return@synchronized Result.failure(journalError)
            }
            if (journalState?.transactionId == transactionId && journalState.phase == AuthenticationJournalPhase.COMMITTED) {
                // write 在目录 fsync 失败后状态未知：不激活、不回滚，重启按日志中的真实状态恢复。
                authenticationRecoveryBlocked = true
                authenticationRecoveryUncertain = true
            } else if (journalState?.transactionId == transactionId && journalState.phase == AuthenticationJournalPhase.PREPARED) {
                val restored = restoreAuthenticationBackup(journalState)
                val backupsRemoved = restored && cleanupAuthenticationBackup(journalState)
                if (restored && backupsRemoved) {
                    runCatching { authenticationJournal.clear() }
                    authenticationRecoveryBlocked = false
                } else {
                    authenticationRecoveryBlocked = true
                }
            } else if (journalState == null) {
                // PREPARED 记录从未持久化，候选 Editor 也尚未开始。
                authenticationRecoveryBlocked = false
            } else {
                authenticationRecoveryBlocked = true
            }
            if (authenticationRecoveryBlocked) {
                authenticationRecoveryNotice = "本机登录状态恢复失败，请重试登录；若仍失败，请清除应用数据后重新连接。"
            }
            if (error is java.util.concurrent.CancellationException) throw error
            Result.failure(error)
        }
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
        if (!recoverAuthentication()) return@synchronized false
        val rememberKey = scopedKey("remember_creds", serverUrl)
        val credentialKey = scopedKey("cred", serverUrl)
        val keys = if (enabled) setOf(rememberKey) else setOf(rememberKey, credentialKey)
        commitWithMemoryRollback(keys) { editor ->
            editor.putBoolean(rememberKey, enabled)
            if (!enabled) editor.remove(credentialKey)
        }
    }

    /** 删除本实例已记忆账号密码，不触及其他服务与保持登录令牌。 */
    fun clearCredentials(serverUrl: String): Boolean = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized false
        val key = scopedKey("cred", serverUrl)
        commitWithMemoryRollback(setOf(key)) { it.remove(key) }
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

    /** 先完成中断认证恢复，再以单批偏好删除实例秘密与目录，失败时绝不部分忘记。 */
    fun forgetServer(serverUrl: String): Boolean = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized false
        val identity = runCatching { canonicalIdentity(serverUrl) }.getOrNull() ?: return@synchronized false
        val remaining = loadServers().filterNot { it.url == identity }
        val active = activeServerUrl()
        val activeIdentity = active?.let { runCatching { canonicalIdentity(it) }.getOrNull() }
        val originKey = CloudflareAccessOAuthManager.normalizedOriginKey(identity)
        val keys = buildSet {
            add(scopedKey("tok", identity))
            add(scopedKey("cred", identity))
            add(scopedKey("remember_creds", identity))
            add(scopedKey("img_cfg", identity))
            add(KEY_SERVERS)
            if (!originKey.isNullOrBlank()) add(scopedKey("cf_oauth", originKey))
            if (active != null && (activeIdentity == identity || active == serverUrl)) add(KEY_ACTIVE_SERVER)
        }
        commitWithMemoryRollback(keys) { editor ->
            editor.remove(scopedKey("tok", identity))
                .remove(scopedKey("cred", identity))
                .putBoolean(scopedKey("remember_creds", identity), false)
                .remove(scopedKey("img_cfg", identity))
                .putString(KEY_SERVERS, json.encodeToString(remaining))
            if (!originKey.isNullOrBlank()) editor.remove(scopedKey("cf_oauth", originKey))
            if (active != null && (activeIdentity == identity || active == serverUrl)) {
                val replacement = remaining.firstOrNull()?.url
                if (replacement == null) editor.remove(KEY_ACTIVE_SERVER)
                else editor.putString(KEY_ACTIVE_SERVER, replacement)
            }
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
    fun loadServers(): List<SavedServerEntry> = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized emptyList()
        val raw = prefs.getString(KEY_SERVERS, null) ?: return@synchronized emptyList()
        val saved = runCatching { json.decodeFromString<List<SavedServerEntry>>(raw) }.getOrDefault(emptyList())
        val updated = saved.map { entry ->
            // 损坏的旧目录项保留供用户删除，不能因 ID 升级让整个服务器列表无法打开。
            runCatching {
                val normalized = canonicalIdentity(entry.url)
                entry.copy(id = instanceId(normalized), url = normalized)
            }.getOrDefault(entry)
        }
        if (updated != saved) saveServers(updated)
        updated.sortedByDescending { it.lastUsedEpochMs }
    }

    /** 新增或更新已保存的服务地址；认证恢复未完成时拒绝覆盖待恢复目录。 */
    fun upsertServer(entry: SavedServerEntry): Boolean = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized false
        val identity = canonicalIdentity(entry.url)
        val updated = loadServers().filterNot { it.url == identity } + entry.copy(
            id = instanceId(identity), url = identity,
        )
        saveServers(updated)
    }

    /** 将新服务目录项与活动地址合并为一次偏好提交，失败时两者都保持旧值。 */
    fun saveAndActivateServer(entry: SavedServerEntry): Boolean = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized false
        val identity = canonicalIdentity(entry.url)
        val existing = prefs.getString(KEY_SERVERS, null)?.let {
            runCatching { json.decodeFromString<List<SavedServerEntry>>(it) }.getOrDefault(emptyList())
        }.orEmpty().map { saved ->
            runCatching {
                val savedIdentity = canonicalIdentity(saved.url)
                saved.copy(id = instanceId(savedIdentity), url = savedIdentity)
            }.getOrDefault(saved)
        }
        val updated = existing.filterNot { it.url == identity } + entry.copy(
            id = instanceId(identity), url = identity,
        )
        commitWithMemoryRollback(setOf(KEY_SERVERS, KEY_ACTIVE_SERVER)) { editor ->
            editor.putString(KEY_SERVERS, json.encodeToString(updated))
                .putString(KEY_ACTIVE_SERVER, identity)
        }
    }

    /** 保存非敏感服务目录，实例身份始终从完整地址派生。 */
    private fun saveServers(list: List<SavedServerEntry>): Boolean = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized false
        commitWithMemoryRollback(setOf(KEY_SERVERS)) {
            it.putString(KEY_SERVERS, json.encodeToString(list))
        }
    }

    /** 返回上次使用的实例地址，不等同于已认证会话。 */
    fun activeServerUrl(): String? = synchronized(credentialLock) {
        if (!recoverAuthentication()) null else prefs.getString(KEY_ACTIVE_SERVER, null)
    }

    /** 设置或清除活动地址；恢复未完成时保留原值，且不修改其他实例凭据。 */
    fun setActiveServerUrl(url: String?): Boolean = synchronized(credentialLock) {
        if (!recoverAuthentication()) return@synchronized false
        commitWithMemoryRollback(setOf(KEY_ACTIVE_SERVER)) { editor ->
            if (url == null) editor.remove(KEY_ACTIVE_SERVER) else editor.putString(KEY_ACTIVE_SERVER, url)
        }
    }

    /** 当前保持登录策略，关闭时冷启动不恢复令牌。 */
    var keepLogin: Boolean
        get() = prefs.getBoolean(KEY_KEEP_LOGIN, true)
        set(value) = synchronized(credentialLock) { prefs.edit().putBoolean(KEY_KEEP_LOGIN, value).apply() }

    /** 用户显式允许的自签名证书策略，由网络层消费。 */
    var allowSelfSignedTls: Boolean
        get() = prefs.getBoolean(KEY_ALLOW_INSECURE_TLS, false)
        set(value) = prefs.edit().putBoolean(KEY_ALLOW_INSECURE_TLS, value).apply()
}
