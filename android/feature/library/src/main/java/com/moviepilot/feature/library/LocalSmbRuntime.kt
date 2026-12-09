package com.moviepilot.feature.library

import android.content.Context
import com.moviepilot.rustbridge.NativeSecretStore
import com.moviepilot.rustbridge.StorageFileDto
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.media.bluray.BlurayPlayitem
import com.moviepilot.media.bluray.BlurayPlaylist
import com.moviepilot.media.bluray.BlurayPlaylistParser
import com.moviepilot.media.bluray.BlurayVfs
import com.moviepilot.media.bluray.IsoBlurayVfs
import com.moviepilot.media.bluray.IsoImageReader
import com.moviepilot.media.bluray.UdfNative
import jcifs.CIFSContext
import jcifs.config.PropertyConfiguration
import jcifs.context.BaseContext
import jcifs.smb.NtlmPasswordAuthenticator
import jcifs.smb.SmbAuthException
import jcifs.smb.SmbException
import jcifs.smb.SmbFile
import jcifs.smb.SmbRandomAccessFile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.ByteArrayOutputStream
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.URLEncoder
import java.net.UnknownHostException
import java.util.Properties
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/** 本机 SMB 存储在存储下拉中的类型标识，服务端不会返回此类型。 */
internal const val LOCAL_SMB_STORAGE_TYPE = "smb_local"

/** 本机 SMB 源的稳定引用前缀，和服务端存储类型完全隔离。 */
private const val LOCAL_SMB_REFERENCE_PREFIX = "smb-local:"

/** 蓝光播放列表通常只有几百字节，超过 2 MB 视为异常文件。 */
internal const val LOCAL_SMB_MAX_MPLS_BYTES = 2L * 1024 * 1024

internal val LOCAL_SMB_STREAM_EXTENSIONS = setOf("m2ts", "mts")

/**
 * 本机保存的 SMB 源：
 * - 密码只进入 Keystore 加密快照；关闭「保存密码」时仅在当前进程内存中使用；
 * - shares 为用户勾选或手填的共享名，根目录将它们并列展示。
 */
@Serializable
internal data class LocalSmbSource(
    val id: String = UUID.randomUUID().toString(),
    val name: String = "",
    val host: String = "",
    val port: Int = 445,
    val username: String = "",
    val password: String = "",
    val domain: String = "",
    val shares: List<String> = emptyList(),
    val savePassword: Boolean = true,
    val lastUsedEpochMs: Long = System.currentTimeMillis(),
) {
    val reference: String get() = "$LOCAL_SMB_REFERENCE_PREFIX$id"

    val displayHost: String get() = if (port == 445) host else "$host:$port"
}

/** 本机 SMB 源解析失败时携带可直接展示给用户的中文原因。 */
internal class LocalSmbException(message: String, cause: Throwable? = null) : Exception(message, cause)

/** 蓝光正片解析结果，避免 UI 层重复拼装错误文案。 */
internal sealed interface LocalSmbBlurayResult {
    data class Success(
        val target: StorageFileDto,
        val clip: BlurayPlayitem,
        val discRoot: String,
    ) : LocalSmbBlurayResult {
        val minutes: Int get() = (clip.durationSeconds / 60.0).toInt()
    }
    data class Failure(val message: String) : LocalSmbBlurayResult
}

/** 本机 NAS 上发现的外挂字幕；url 由本机 HTTP 桥提供。 */
internal data class LocalSubtitleFile(
    val path: String,
    val name: String,
    val title: String,
    val language: String,
    val url: String,
)

/**
 * 本机 SMB 运行时：
 * - 负责源配置的加密持久化、连接上下文缓存、目录浏览与随机读取；
 * - 所有网络操作切换到 IO 线程，UI 只消费 suspend 结果；
 * - 连接上下文按源缓存，编辑源或忘记密码时立即失效。
 */
object LocalSmbRuntime {
    private const val STORE_KEY = "smb_sources_v1"
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val _sources = MutableStateFlow<List<LocalSmbSource>>(emptyList())
    internal val sources: StateFlow<List<LocalSmbSource>> = _sources.asStateFlow()

    private val contexts = ConcurrentHashMap<String, CIFSContext>()
    private val runtimePasswords = ConcurrentHashMap<String, String>()

    /** 由 Emby 路径凭据临时构造的源，只在本进程内使用，不持久化、不出现在文件管理列表。 */
    private val transientSources = ConcurrentHashMap<String, LocalSmbSource>()

    /** 已解析的蓝光播放列表缓存：同一张盘反复选片时避免重复读取 MPLS。 */
    private val blurayPlaylistCache = ConcurrentHashMap<String, List<BlurayPlaylist>>()
    private val blurayPlaylistCacheAt = ConcurrentHashMap<String, Long>()

    /** 主正片片段名缓存：按碟内最大 m2ts 判定，供特典识别复用。 */
    private val blurayMainClipCache = ConcurrentHashMap<String, String>()

    @Volatile
    private var secretStore: NativeSecretStore? = null

    @Volatile
    private var initialized = false

    /** 首次进入文件管理时加载加密源列表；重复调用无副作用。 */
    @Synchronized
    fun initialize(context: Context) {
        if (initialized) return
        val store = NativeSecretStore(context.applicationContext)
        secretStore = store
        val raw = store.loadEncryptedValue(STORE_KEY)
        _sources.value = raw
            ?.let { runCatching { json.decodeFromString<List<LocalSmbSource>>(it) }.getOrNull() }
            .orEmpty()
            .sortedByDescending { it.lastUsedEpochMs }
        initialized = true
    }

    internal fun sourceByReference(reference: String): LocalSmbSource? =
        _sources.value.firstOrNull { it.reference == reference } ?: transientSources[reference]

    /** 注册仅在当前进程有效的临时 SMB 源（Emby 路径自带凭据时使用）。 */
    internal fun registerTransientSource(source: LocalSmbSource) {
        transientSources[source.reference] = source
    }

    internal fun sourceById(id: String): LocalSmbSource? =
        _sources.value.firstOrNull { it.id == id } ?: transientSources.values.firstOrNull { it.id == id }

    fun isConnected(id: String): Boolean = contexts.containsKey(id)

    /** 新增或更新源；sessionPassword 用于「不保存密码」时在当前进程内维持连接。 */
    @Synchronized
    internal fun saveSource(source: LocalSmbSource, sessionPassword: String? = null) {
        val effectivePassword = when {
            source.savePassword -> source.password.ifBlank { sessionPassword.orEmpty() }
            else -> ""
        }
        if (!sessionPassword.isNullOrEmpty()) {
            runtimePasswords[source.id] = sessionPassword
        }
        val cleaned = source.copy(
            name = source.name.trim().ifBlank { source.host.trim() },
            host = source.host.trim().trimEnd('/'),
            port = source.port.takeIf { it in 1..65535 } ?: 445,
            username = source.username.trim(),
            domain = source.domain.trim(),
            password = effectivePassword,
            shares = source.shares
                .map { it.trim() }
                .filter { it.isNotEmpty() && it != "." && it != ".." }
                .distinctBy { it.lowercase() },
            lastUsedEpochMs = System.currentTimeMillis(),
        )
        disconnect(cleaned.id)
        persist(_sources.value.filterNot { it.id == cleaned.id } + cleaned)
    }

    @Synchronized
    fun removeSource(id: String) {
        runtimePasswords.remove(id)
        disconnect(id)
        persist(_sources.value.filterNot { it.id == id })
    }

    /** 清空已保存密码，保留地址与共享名；下次连接需要重新输入。 */
    @Synchronized
    fun forgetPassword(id: String) {
        val source = sourceById(id) ?: return
        runtimePasswords.remove(id)
        disconnect(id)
        persist(
            _sources.value.map {
                if (it.id == id) it.copy(password = "", savePassword = false) else it
            },
        )
    }

    /** 断开单个源的 SMB 会话，保留配置与密码。 */
    fun disconnect(id: String) {
        contexts.remove(id)?.let { runCatching { it.close() } }
    }

    /** 退出登录或切换服务时关闭所有本机 SMB 会话与播放桥。 */
    @Synchronized
    fun shutdown() {
        contexts.values.forEach { runCatching { it.close() } }
        contexts.clear()
        runtimePasswords.clear()
        transientSources.clear()
        LocalSmbHttpServer.stop()
    }

    private fun persist(list: List<LocalSmbSource>) {
        _sources.value = list.sortedByDescending { it.lastUsedEpochMs }
        secretStore?.saveEncryptedValue(STORE_KEY, json.encodeToString(_sources.value))
    }

    private fun effectivePassword(source: LocalSmbSource): String =
        source.password.ifBlank { runtimePasswords[source.id].orEmpty() }

    private fun buildContext(
        source: LocalSmbSource,
        connectTimeoutMs: Int = 10000,
        responseTimeoutMs: Int = 30000,
        soTimeoutMs: Int = 35000,
    ): CIFSContext {
        val props = Properties().apply {
            setProperty("jcifs.smb.client.minVersion", "SMB202")
            setProperty("jcifs.smb.client.maxVersion", "SMB311")
            setProperty("jcifs.smb.client.connTimeout", connectTimeoutMs.toString())
            setProperty("jcifs.smb.client.responseTimeout", responseTimeoutMs.toString())
            setProperty("jcifs.smb.client.soTimeout", soTimeoutMs.toString())
            setProperty("jcifs.netbios.cachePolicy", "0")
            setProperty("jcifs.resolveOrder", "DNS")
        }
        val base = BaseContext(PropertyConfiguration(props))
        return if (source.username.isBlank()) {
            base.withAnonymousCredentials()
        } else {
            base.withCredentials(
                NtlmPasswordAuthenticator(source.domain, source.username, effectivePassword(source)),
            )
        }
    }

    private fun contextFor(source: LocalSmbSource): CIFSContext {
        contexts[source.id]?.let { return it }
        return synchronized(contexts) {
            contexts[source.id] ?: buildContext(source).also { contexts[source.id] = it }
        }
    }

    private fun hostPart(source: LocalSmbSource): String =
        if (source.port == 445) source.host else "${source.host}:${source.port}"

    private fun serverUrl(source: LocalSmbSource): String = "smb://${hostPart(source)}/"

    /**
     * 通过父目录逐级构造子项，避免手工拼接 URL 时对中文/空格重复编码。
     * jcifs 内部会按 SMB2 协议编码名称，因此这里只传原始名称。
     */
    private fun openDirectory(source: LocalSmbSource, path: String): SmbFile {
        val segments = path.trim('/').split('/').filter { it.isNotBlank() }
        var current = SmbFile(serverUrl(source), contextFor(source))
        for (segment in segments) {
            current = SmbFile(current, "$segment/")
        }
        return current
    }

    private fun openFile(source: LocalSmbSource, path: String): SmbFile {
        val segments = path.trim('/').split('/').filter { it.isNotBlank() }
        if (segments.isEmpty()) throw LocalSmbException("文件路径无效：$path")
        var current = SmbFile(serverUrl(source), contextFor(source))
        segments.forEachIndexed { index, segment ->
            current = if (index == segments.lastIndex) {
                SmbFile(current, segment)
            } else {
                SmbFile(current, "$segment/")
            }
        }
        return current
    }

    /**
     * 短超时连通性探测：下拉框离线置灰与进入根目录前的校验共用。
     * 不写入连接缓存，避免一次失败把正常连接标记为离线。
     */
    internal suspend fun probe(source: LocalSmbSource): Boolean = withContext(Dispatchers.IO) {
        val context = buildContext(
            source,
            connectTimeoutMs = 3000,
            responseTimeoutMs = 4000,
            soTimeoutMs = 4000,
        )
        try {
            val server = SmbFile(serverUrl(source), context)
            val shares = source.shares.ifEmpty {
                runCatching {
                    server.listFiles()
                        .mapNotNull { it.name?.trim()?.trimEnd('/') }
                        .filter { it.isNotBlank() && !it.equals("IPC$", ignoreCase = true) }
                        .take(1)
                }.getOrDefault(emptyList())
            }
            if (shares.isEmpty()) {
                server.exists()
            } else {
                shares.any { share ->
                    runCatching { SmbFile(server, "$share/").exists() }.getOrDefault(false)
                }
            }
        } catch (_: Throwable) {
            false
        } finally {
            runCatching { context.close() }
        }
    }

    /** 登录并列出共享；listShares 失败时由 UI 提供手填共享名兜底。 */
    internal suspend fun listShares(
        source: LocalSmbSource,
        passwordOverride: String? = null,
    ): List<String> = withContext(Dispatchers.IO) {
        val testSource = if (passwordOverride != null) {
            source.copy(password = passwordOverride, savePassword = false)
        } else {
            source
        }
        val context = buildContext(testSource)
        try {
            val server = SmbFile(serverUrl(testSource), context)
            try {
                server.listFiles()
                    .mapNotNull { it.name?.trim()?.trimEnd('/') }
                    .filter { it.isNotBlank() }
                    .filterNot { it.equals("IPC$", ignoreCase = true) }
                    .filterNot { it.equals("ADMIN$", ignoreCase = true) }
                    .filterNot { it.equals("C$", ignoreCase = true) }
                    .distinctBy { it.lowercase() }
                    .sortedBy { it.lowercase() }
            } finally {
                runCatching { server.close() }
            }
        } catch (error: Throwable) {
            throw LocalSmbException(friendlySmbError(error), error)
        } finally {
            runCatching { context.close() }
        }
    }

    /**
     * 预热并校验 SMB 会话：保存 NAS 后立刻打开一次共享目录，
     * 成功则管理页显示「已连接」；失败则清掉半成品会话，保持「未连接」。
     */
    internal suspend fun warmUp(source: LocalSmbSource): Boolean = withContext(Dispatchers.IO) {
        val share = source.shares.firstOrNull() ?: return@withContext false
        val ok = runCatching { openDirectory(source, "/$share").listFiles() }.isSuccess
        if (!ok) disconnect(source.id)
        ok
    }

    /** 浏览目录；根目录返回用户选择的共享列表。 */
    internal suspend fun list(source: LocalSmbSource, path: String): List<StorageFileDto> =        withContext(Dispatchers.IO) {
            val clean = path.trim().ifBlank { "/" }
            if (clean == "/") {
                // 根目录不再盲目回显配置共享，先做短超时校验，离线时让 UI 显示重试入口。
                if (!probe(source)) {
                    throw LocalSmbException(
                        "无法连接 NAS「${source.name.ifBlank { source.displayHost }}」，请检查局域网或 NAS 电源",
                    )
                }
                return@withContext source.shares.map { share ->
                    StorageFileDto(
                        storage = source.reference,
                        type = "dir",
                        path = "/$share",
                        name = share,
                        modifyTime = "",
                    )
                }
            }
            val segments = clean.trim('/').split('/').filter { it.isNotBlank() }
            val share = segments.firstOrNull()
                ?: throw LocalSmbException("共享路径无效：$path")
            if (source.shares.none { it.equals(share, ignoreCase = true) }) {
                throw LocalSmbException("共享「$share」不在当前 NAS 配置中")
            }
            val relative = segments.drop(1).joinToString("/")
            val directoryPath = if (relative.isBlank()) "/$share" else "/$share/$relative"
            val directory = openDirectory(source, directoryPath)
            try {
                directory.listFiles()
                    .mapNotNull { child ->
                        val name = child.name?.trim()?.trimEnd('/') ?: return@mapNotNull null
                        if (name == "." || name == "..") return@mapNotNull null
                        val isDirectory = runCatching { child.isDirectory }.getOrDefault(false)
                        val childPath = if (relative.isBlank()) "/$share/$name" else "/$share/$relative/$name"
                        val modified = runCatching { child.lastModified() }.getOrDefault(0L)
                        StorageFileDto(
                            storage = source.reference,
                            type = if (isDirectory) "dir" else "file",
                            path = childPath,
                            name = name,
                            extension = if (isDirectory) {
                                null
                            } else {
                                name.substringAfterLast('.', "").takeIf { it.isNotBlank() }?.lowercase()
                            },
                            size = if (isDirectory) 0L else runCatching { child.length() }.getOrDefault(0L),
                            modifyTime = if (modified > 0L) (modified / 1000).toString() else "",
                            rawJson = "",
                        )
                    }
                    .sortedWith(compareByDescending<StorageFileDto> { it.type == "dir" }.thenBy { it.name.lowercase() })
            } catch (error: Throwable) {
                throw LocalSmbException(friendlySmbError(error), error)
            } finally {
                runCatching { directory.close() }
            }
        }

    /** 读取小文件（如 .mpls），超过上限直接放弃，避免把异常大文件读进内存。 */
    private suspend fun readBytes(
        source: LocalSmbSource,
        path: String,
        maxBytes: Long,
    ): ByteArray? = withContext(Dispatchers.IO) {
        val file = openFile(source, path)
        try {
            val length = file.length()
            if (length <= 0L || length > maxBytes) return@withContext null
            file.getInputStream().use { input ->
                val output = ByteArrayOutputStream(length.toInt().coerceAtLeast(64 * 1024))
                val buffer = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    total += read
                    if (total > maxBytes) return@withContext null
                    output.write(buffer, 0, read)
                }
                output.toByteArray()
            }
        } catch (error: Throwable) {
            throw LocalSmbException(friendlySmbError(error), error)
        } finally {
            runCatching { file.close() }
        }
    }

    /** 播放桥使用随机读取句柄；调用方负责 close。 */
    internal fun openRandomAccess(source: LocalSmbSource, path: String): SmbRandomAccessFile {
        val file = openFile(source, path)
        return SmbRandomAccessFile(file, "r")
    }

    /** 删除文件或目录；只影响 NAS 上的目标项，失败时抛出带中文原因的异常。 */
    internal suspend fun delete(source: LocalSmbSource, path: String, isDirectory: Boolean): Unit =
        withContext(Dispatchers.IO) {
            try {
                val target = if (isDirectory) openDirectory(source, path) else openFile(source, path)
                try {
                    target.delete()
                } finally {
                    runCatching { target.close() }
                }
            } catch (error: Throwable) {
                throw LocalSmbException(friendlySmbError(error), error)
            }
        }

    /** 普通重命名；返回重命名后的完整路径。 */
    internal suspend fun rename(
        source: LocalSmbSource,
        path: String,
        newName: String,
        isDirectory: Boolean,
    ): String = withContext(Dispatchers.IO) {
        val cleanName = newName.trim()
        if (cleanName.isEmpty() || cleanName.contains('/') || cleanName.contains('\\')) {
            throw LocalSmbException("名称不能为空，也不能包含路径分隔符")
        }
        val cleanPath = path.trimEnd('/')
        val parentPath = cleanPath.substringBeforeLast('/', "")
        try {
            val origin = if (isDirectory) openDirectory(source, cleanPath) else openFile(source, cleanPath)
            val destination = if (isDirectory) {
                childDirectory(source, parentPath, cleanName)
            } else {
                childFile(source, parentPath, cleanName)
            }
            try {
                origin.renameTo(destination)
            } finally {
                runCatching { origin.close() }
            }
            if (parentPath.isBlank() || parentPath == "/") "/$cleanName" else "$parentPath/$cleanName"
        } catch (error: Throwable) {
            if (error is LocalSmbException) throw error
            throw LocalSmbException(friendlySmbError(error), error)
        }
    }

    private fun childDirectory(source: LocalSmbSource, parentPath: String, name: String): SmbFile {
        val parent = openDirectory(source, parentPath.ifBlank { "/" })
        return SmbFile(parent, "$name/")
    }

    private fun childFile(source: LocalSmbSource, parentPath: String, name: String): SmbFile {
        val parent = openDirectory(source, parentPath.ifBlank { "/" })
        return SmbFile(parent, name)
    }

    /**
     * 读取并解析盘内全部 MPLS，用于补齐音轨/字幕的语言与格式标签。
     *
     * 菜单里选中正片后才需要精确标签，这里按盘缓存 5 分钟，避免每次选片都重读所有播放列表。
     * 解析失败返回空列表，调用方按无标签降级，不阻塞播放。
     */
    internal suspend fun blurayPlaylists(
        source: LocalSmbSource,
        discRoot: String,
    ): List<BlurayPlaylist> = withContext(Dispatchers.IO) {
        val key = "${source.id}|${discRoot.trimEnd('/')}"
        blurayPlaylistCache[key]?.let { cached ->
            val cachedAt = blurayPlaylistCacheAt[key] ?: 0L
            if (System.currentTimeMillis() - cachedAt < 5 * 60_000L) return@withContext cached
        }
        val root = discRoot.trimEnd('/')
        val startedAt = System.currentTimeMillis()
        val parsed = runCatching {
            list(source, "$root/BDMV/PLAYLIST")
                .filter { it.type != "dir" && it.name.endsWith(".mpls", ignoreCase = true) }
                .mapNotNull { file ->
                    readBytes(source, file.path, LOCAL_SMB_MAX_MPLS_BYTES)
                        ?.let { bytes -> BlurayPlaylistParser.parse(file.name, bytes) }
                }
        }.getOrDefault(emptyList())
        android.util.Log.i(
            "BlurayMenu",
            "parse playlists root=$root count=${parsed.size} took=${System.currentTimeMillis() - startedAt}ms",
        )
        if (parsed.isNotEmpty()) {
            blurayPlaylistCache[key] = parsed
            blurayPlaylistCacheAt[key] = System.currentTimeMillis()
        }
        parsed
    }

    /**
     * 判定主正片对应片段：与「直接播放正片」一致，优先对应 m2ts 文件大小最大的播放列表。
     * 结果按盘缓存；解析失败返回 null，调用方按非正片处理。
     */
    internal suspend fun blurayMainClip(
        source: LocalSmbSource,
        discRoot: String,
    ): String? = withContext(Dispatchers.IO) {
        val key = "${source.id}|${discRoot.trimEnd('/')}"
        blurayMainClipCache[key]?.let { return@withContext it }
        val playlists = blurayPlaylists(source, discRoot)
        if (playlists.isEmpty()) return@withContext null
        val root = discRoot.trimEnd('/')
        val clipSizes = runCatching {
            list(source, "$root/BDMV/STREAM")
                .filter { entry ->
                    entry.type != "dir" &&
                        (entry.extension ?: entry.name.substringAfterLast('.', "")).lowercase() in
                        LOCAL_SMB_STREAM_EXTENSIONS
                }
                .associate { entry -> entry.name.substringBeforeLast('.').lowercase() to entry.size }
        }.getOrDefault(emptyMap())
        val main = BlurayPlaylistParser.pickMainPlaylist(playlists, clipSizes)
            ?.longestPlayitem
            ?.clipName
        if (main != null) blurayMainClipCache[key] = main
        android.util.Log.i("BlurayMenu", "main clip root=$root main=$main sizes=${clipSizes.size}")
        main
    }

    /** 目录级 BD-J 判断：BDMV 下存在 BDJO 或 JAR 即视为 BD-J 菜单盘。 */
    internal suspend fun isBdjDisc(source: LocalSmbSource, folderPath: String): Boolean =
        withContext(Dispatchers.IO) {
            val root = folderPath.trimEnd('/')
            runCatching {
                list(source, "$root/BDMV").any { entry ->
                    entry.type == "dir" && (
                        entry.name.equals("BDJO", ignoreCase = true) ||
                            entry.name.equals("JAR", ignoreCase = true)
                        )
                }
            }.getOrDefault(false)
        }

    /** 解析蓝光目录：优先最长播放列表，再映射最长片段对应的 m2ts。 */
    internal suspend fun findBlurayMainFeature(
        source: LocalSmbSource,
        folderPath: String,
    ): LocalSmbBlurayResult = withContext(Dispatchers.IO) {
        try {
            val folderName = folderPath.trimEnd('/').substringAfterLast('/').ifBlank { "该文件夹" }
            val rootChildren = list(source, folderPath)
            val bdmv = rootChildren.firstOrNull {
                it.type == "dir" && it.name.equals("BDMV", ignoreCase = true)
            } ?: return@withContext LocalSmbBlurayResult.Failure("「$folderName」不是蓝光原盘")
            val bdmvChildren = list(source, bdmv.path)
            val playlistDir = bdmvChildren.firstOrNull {
                it.type == "dir" && it.name.equals("PLAYLIST", ignoreCase = true)
            }
            val streamDir = bdmvChildren.firstOrNull {
                it.type == "dir" && it.name.equals("STREAM", ignoreCase = true)
            }
            if (playlistDir == null || streamDir == null) {
                return@withContext LocalSmbBlurayResult.Failure("蓝光结构不完整：缺少 PLAYLIST 或 STREAM")
            }
            val playlistFiles = list(source, playlistDir.path).filter {
                it.type != "dir" && it.name.endsWith(".mpls", ignoreCase = true)
            }
            if (playlistFiles.isEmpty()) {
                return@withContext LocalSmbBlurayResult.Failure("蓝光播放列表为空")
            }
            val parsed = playlistFiles.mapNotNull { file ->
                val bytes = readBytes(source, file.path, LOCAL_SMB_MAX_MPLS_BYTES) ?: return@mapNotNull null
                BlurayPlaylistParser.parse(file.name, bytes)
            }
            // 主电影通常对应整张盘最大的 m2ts，用实际文件大小辅助避免选中菜单拼接列表。
            val streamFiles = list(source, streamDir.path)
            val clipSizes = streamFiles
                .filter { file ->
                    file.type != "dir" &&
                        (file.extension ?: file.name.substringAfterLast('.', "")).lowercase() in
                        LOCAL_SMB_STREAM_EXTENSIONS
                }
                .associate { file -> file.name.substringBeforeLast('.').lowercase() to file.size }
            val main = BlurayPlaylistParser.pickMainPlaylist(parsed, clipSizes)
                ?: return@withContext LocalSmbBlurayResult.Failure("无法解析蓝光播放列表")
            val clip = main.longestPlayitem
                ?: return@withContext LocalSmbBlurayResult.Failure("蓝光播放列表里没有可播放片段")
            val target = streamFiles.firstOrNull { file ->
                if (file.type == "dir") return@firstOrNull false
                val extension = (file.extension ?: file.name.substringAfterLast('.', "")).lowercase()
                extension in LOCAL_SMB_STREAM_EXTENSIONS &&
                    file.name.substringBeforeLast('.').equals(clip.clipName, ignoreCase = true)
            } ?: return@withContext LocalSmbBlurayResult.Failure(
                "找不到蓝光正片片段 ${clip.clipName}.m2ts",
            )
            LocalSmbBlurayResult.Success(
                target = target,
                clip = clip,
                discRoot = folderPath,
            )
        } catch (error: Throwable) {
            LocalSmbBlurayResult.Failure(friendlySmbError(error))
        }
    }

    /**
     * 查找与视频相关的外挂字幕：
     * - 视频同目录只接受同名字幕，避免把别的剧集字幕挂上来；
     * - 蓝光盘根和常见字幕子目录全部纳入，适配「你的名字.简体中文特效字体.ass」这种命名。
     */
    internal suspend fun findSubtitles(
        source: LocalSmbSource,
        videoPath: String,
        discRoot: String?,
    ): List<LocalSubtitleFile> = withContext(Dispatchers.IO) {
        val subtitleExtensions = setOf("srt", "ass", "ssa", "sup", "vtt", "smi", "idx", "sub")
        val videoDir = videoPath.substringBeforeLast('/', "")
        val videoBase = videoPath.substringAfterLast('/').substringBeforeLast('.').lowercase()
        // 蓝光 m2ts 路径自带盘根信息，未显式传入时从 `/BDMV/STREAM/` 反推，普通视频保持单目录匹配。
        val resolvedRoot = discRoot?.takeIf { it.isNotBlank() }
            ?: run {
                val marker = "/BDMV/STREAM/"
                val index = videoPath.indexOf(marker, ignoreCase = true)
                if (index >= 0) videoPath.substring(0, index).ifBlank { "/" } else null
            }
        val searchDirs = LinkedHashSet<String>()
        if (videoDir.isNotBlank()) searchDirs += videoDir
        resolvedRoot?.takeIf { it.isNotBlank() }?.let { root ->
            searchDirs += root
            runCatching {
                list(source, root)
                    .filter {
                        it.type == "dir" && it.name.lowercase() in
                            setOf("subs", "sub", "subtitle", "subtitles", "字幕", "字幕文件")
                    }
                    .forEach { searchDirs += it.path }
            }
        }
        val results = LinkedHashMap<String, LocalSubtitleFile>()
        for (directory in searchDirs) {
            val files = runCatching { list(source, directory) }.getOrNull() ?: continue
            for (file in files) {
                if (file.type == "dir") continue
                val extension = (file.extension ?: file.name.substringAfterLast('.', "")).lowercase()
                if (extension !in subtitleExtensions) continue
                val base = file.name.substringBeforeLast('.').lowercase()
                if (directory == videoDir && base != videoBase && !base.contains(videoBase)) continue
                val title = file.name.substringBeforeLast('.').ifBlank { "外挂字幕" }
                results[file.path] = LocalSubtitleFile(
                    path = file.path,
                    name = file.name,
                    title = title,
                    language = guessSubtitleLanguage(file.name),
                    url = LocalSmbHttpServer.urlFor(source, file.path, file.name),
                )
            }
        }
        results.values.toList()
    }

    private fun guessSubtitleLanguage(fileName: String): String {
        val stem = fileName.lowercase().substringBeforeLast('.')
        fun hasAny(vararg tokens: String) = tokens.any { stem.contains(it) }
        return when {
            hasAny("简", "chs", "zh-cn", "zh_cn", "gb") -> "zh"
            hasAny("繁", "cht", "zh-tw", "zh_tw", "big5") -> "zh"
            hasAny("中文", "zho", "chi") -> "zh"
            hasAny("日", "jpn") -> "ja"
            hasAny("英", "eng") -> "en"
            hasAny("粤", "yue") -> "yue"
            else -> "und"
        }
    }

    private fun friendlySmbError(error: Throwable): String = when (error) {
        is LocalSmbException -> error.message ?: "SMB 操作失败"
        is SmbAuthException -> "SMB 认证失败，请检查用户名、密码或域"
        is UnknownHostException -> "找不到 NAS 地址，请检查 IP 或设备名"
        is ConnectException -> "无法连接 NAS，请检查 IP、端口和局域网"
        is SocketTimeoutException -> "连接 NAS 超时，请检查网络或防火墙"
        is SmbException -> error.message?.takeIf { it.isNotBlank() } ?: "SMB 请求失败"
        else -> error.localizedMessage?.takeIf { it.isNotBlank() } ?: "SMB 操作失败"
    }

    /** 为 App 内 libbluray 创建本机 NAS VFS，路径相对蓝光盘根。 */
    internal fun createBlurayVfs(source: LocalSmbSource, discRoot: String): BlurayVfs =
        LocalSmbBlurayVfs(source, discRoot)

    /** 本机 SMB 的蓝光 VFS：按需建立随机读句柄，目录读取复用已有 SMB 上下文。 */
    private class LocalSmbBlurayVfs(
        private val source: LocalSmbSource,
        discRoot: String,
    ) : BlurayVfs {
        private class OpenFile(val file: SmbRandomAccessFile, val size: Long) {
            var position: Long = 0L
            var cache: ByteArray = ByteArray(0)
            var cacheStart: Long = 0L
        }

        private val root = discRoot.trimEnd('/').ifBlank { "/" }
        private val files = ConcurrentHashMap<Long, OpenFile>()
        private val dirs = ConcurrentHashMap<Long, MutableList<String>>()
        private val sequence = AtomicLong(1L)

        private fun fullPath(relative: String): String {
            val cleaned = relative.trim().trim('/')
            return if (cleaned.isEmpty()) root else "$root/$cleaned"
        }

        override fun openFile(path: String): Long = try {
            val file = SmbRandomAccessFile(LocalSmbRuntime.openFile(source, fullPath(path)), "r")
            val token = sequence.getAndIncrement()
            files[token] = OpenFile(file, file.length())
            token
        } catch (_: Throwable) {
            0L
        }

        override fun readFile(handle: Long, buffer: ByteArray, size: Int): Int {
            val file = files[handle] ?: return -1
            if (size <= 0) return 0
            synchronized(file) {
                if (file.position >= file.size) return 0
                if (!ensureCache(file, size)) return -1
                val offset = (file.position - file.cacheStart).toInt()
                if (offset < 0 || offset >= file.cache.size) return -1
                val available = minOf(size, file.cache.size - offset)
                System.arraycopy(file.cache, offset, buffer, 0, available)
                file.position += available
                return available
            }
        }

        /** 顺序预读，避免 libbluray 的 6KB 小块读取产生大量 SMB 往返。 */
        private fun ensureCache(file: OpenFile, minBytes: Int): Boolean {
            val needEnd = file.position + minBytes
            if (file.cache.isNotEmpty() &&
                file.position >= file.cacheStart &&
                needEnd <= file.cacheStart + file.cache.size
            ) {
                return true
            }
            val fetchStart = file.position
            val fetchEnd = minOf(fetchStart + READ_AHEAD_BYTES - 1, file.size - 1)
            if (fetchEnd < fetchStart) return false
            return try {
                file.file.seek(fetchStart)
                val data = ByteArray(READ_AHEAD_BYTES)
                var total = 0
                while (total < data.size) {
                    val read = file.file.read(data, total, data.size - total)
                    if (read <= 0) break
                    total += read
                }
                if (total <= 0) return false
                file.cache = if (total == data.size) data else data.copyOf(total)
                file.cacheStart = fetchStart
                true
            } catch (_: Throwable) {
                false
            }
        }

        override fun seekFile(handle: Long, offset: Long, origin: Int): Long {
            val file = files[handle] ?: return -1
            val target = when (origin) {
                0 -> offset
                1 -> file.position + offset
                2 -> file.size + offset
                else -> return -1
            }.coerceIn(0L, file.size)
            return try {
                file.file.seek(target)
                file.position = target
                target
            } catch (_: Throwable) {
                -1
            }
        }

        override fun tellFile(handle: Long): Long = files[handle]?.position ?: -1

        override fun closeFile(handle: Long) {
            files.remove(handle)?.let { runCatching { it.file.close() } }
        }

        override fun openDir(path: String): Long = try {
            val directory = LocalSmbRuntime.openDirectory(source, fullPath(path))
            val names = directory.listFiles()
                .mapNotNull { child -> child.name?.trim()?.trimEnd('/') }
                .filter { it.isNotBlank() && it != "." && it != ".." }
                .toMutableList()
            runCatching { directory.close() }
            val token = sequence.getAndIncrement()
            dirs[token] = names
            token
        } catch (_: Throwable) {
            0L
        }

        override fun readDir(handle: Long): String? {
            val names = dirs[handle] ?: return null
            synchronized(names) {
                if (names.isEmpty()) return null
                return names.removeAt(0)
            }
        }

        override fun closeDir(handle: Long) {
            dirs.remove(handle)
        }

        override fun close() {
            files.values.forEach { runCatching { it.file.close() } }
            files.clear()
            dirs.clear()
        }

        private companion object {
            /** 顺序预读块大小：一次 SMB 读取覆盖 libbluray 的大量 6KB 请求。 */
            const val READ_AHEAD_BYTES = 4 * 1024 * 1024
        }
    }
}

/**
 * 把媒体服务器给出的条目路径映射到本机已配置的 SMB 蓝光盘根。
 *
 * Emby 的 `Path` 可能是 `/volume1/video/...`、`\\LXT\video\...` 或 `smb://host/video/...`，
 * 这里按已配置共享名匹配，实际读取一遍 `BDMV` 目录后才认为可用，避免把普通目录误判成原盘。
 */
/** ISO 镜像的 SMB 随机读取实现，供 libudfread 按 2048 字节逻辑块读取。 */
internal class SmbIsoReader(
    source: LocalSmbSource,
    path: String,
) : IsoImageReader {
    private val randomAccess = LocalSmbRuntime.openRandomAccess(source, path)
    override val sizeBytes: Long = randomAccess.length()

    /** UDF 元数据是大量 2KB 小块读，顺序预读把 SMB 往返次数压到十分之一。 */
    private var cache: ByteArray = ByteArray(0)
    private var cacheStart: Long = 0L

    override fun readAt(offset: Long, buffer: ByteArray, size: Int): Int {
        if (offset < 0L || size <= 0 || offset >= sizeBytes) return -1
        synchronized(this) {
            return runCatching {
                val needEnd = offset + size
                if (cache.isNotEmpty() && offset >= cacheStart &&
                    needEnd <= cacheStart + cache.size
                ) {
                    System.arraycopy(cache, (offset - cacheStart).toInt(), buffer, 0, size)
                    return@runCatching size
                }
                val fetchStart = offset
                val fetchEnd = minOf(fetchStart + READ_AHEAD_BYTES - 1, sizeBytes - 1)
                val expected = (fetchEnd - fetchStart + 1).toInt()
                randomAccess.seek(fetchStart)
                val data = ByteArray(expected)
                var total = 0
                while (total < data.size) {
                    val read = randomAccess.read(data, total, data.size - total)
                    if (read <= 0) break
                    total += read
                }
                if (total <= 0) return@runCatching -1
                cache = if (total == data.size) data else data.copyOf(total)
                cacheStart = fetchStart
                val available = minOf(size, cache.size)
                System.arraycopy(cache, 0, buffer, 0, available)
                available
            }.getOrDefault(-1)
        }
    }

    override fun close() {
        runCatching { randomAccess.close() }
    }

    private companion object {
        const val READ_AHEAD_BYTES = 4 * 1024 * 1024
    }
}

object LocalBlurayResolver {
    /** 可直接交给 [LocalSmbRuntime.createBlurayVfs] 的蓝光目标。 */
    data class Target(
        val sourceReference: String,
        val discRoot: String,
        val displayName: String,
        /** 非空表示这是 ISO 镜像，盘内路径由 UDF 解析。 */
        val isoPath: String? = null,
    )

    /** 单条片段在 MPLS STN 表里的音轨/字幕展示标签，按盘内流顺序对齐。 */
    data class StreamLabels(
        val audio: List<String> = emptyList(),
        val subtitle: List<String> = emptyList(),
    ) {
        val isEmpty: Boolean get() = audio.isEmpty() && subtitle.isEmpty()
    }

    private val streamLabelCache = ConcurrentHashMap<String, StreamLabels>()

    /** 原盘主机连通性缓存：`host:port` -> (是否可达, 记录时间)。 */
    private val reachabilityCache = ConcurrentHashMap<String, Pair<Boolean, Long>>()

    /**
     * 预热已配置 SMB 来源的连通性缓存：进入媒体库时调用，
     * 随后打开影片详情可直接命中缓存，不再等待连接探测。
     */
    suspend fun warmReachability() = withContext(Dispatchers.IO) {
        LocalSmbRuntime.sources.value.forEach { source ->
            val key = "${source.host}:${source.port}"
            if (reachabilityCache.containsKey(key)) return@forEach
            val reachable = withTimeoutOrNull(4_500L) {
                runCatching { LocalSmbRuntime.probe(source) }.getOrDefault(false)
            } ?: false
            reachabilityCache[key] = reachable to System.currentTimeMillis()
        }
    }
    /**
     * 短超时探测 Emby 原盘路径的主机是否可达。
     * 只做 SMB 连接级验证（3 秒连接 / 4 秒响应），不做 BDMV 目录遍历；
     * 结果缓存 60 秒，媒体库列表预热后详情页可秒判。
     */
    suspend fun isReachable(embyPath: String, ttlMs: Long = 60_000L): Boolean =
        withContext(Dispatchers.IO) {
            val candidate = credentialCandidate(embyPath) ?: return@withContext false
            val source = candidate.source
            val key = "${source.host}:${source.port}"
            val now = System.currentTimeMillis()
            reachabilityCache[key]?.let { (reachable, at) ->
                if (now - at <= ttlMs) return@withContext reachable
            }
            val reachable = withTimeoutOrNull(4_500L) {
                runCatching { LocalSmbRuntime.probe(source) }.getOrDefault(false)
            } ?: false
            reachabilityCache[key] = reachable to now
            android.util.Log.i("BlurayProbe", "reachability host=${source.host} ok=$reachable")
            reachable
        }

    /** 从 Emby 路径解析蓝光盘根；共享不可达或不存在 BDMV 时返回 null。 */
    suspend fun resolve(embyPath: String): Target? = withContext(Dispatchers.IO) {
        if (embyPath.isBlank()) return@withContext null
        android.util.Log.i("BlurayProbe", "smb resolve path=${maskPath(embyPath)}")
        // 优先使用 Emby 路径自带的 SMB 账号密码，App 无需预先配置该来源。
        credentialCandidate(embyPath)?.let { candidate ->
            val source = candidate.source
            if (candidate.isIso) {
                val isoPath = candidate.discRoot
                val parent = isoPath.substringBeforeLast('/')
                val name = isoPath.substringAfterLast('/')
                val exists = runCatching {
                    LocalSmbRuntime.list(source, parent).any {
                        it.type != "dir" && it.name.equals(name, ignoreCase = true)
                    }
                }.getOrDefault(false)
                android.util.Log.i(
                    "BlurayProbe",
                    "smb iso host=${source.host} path=${maskPath(isoPath)} exists=$exists",
                )
                if (exists) {
                    LocalSmbRuntime.registerTransientSource(source)
                    return@withContext Target(
                        sourceReference = source.reference,
                        discRoot = parent,
                        displayName = source.name,
                        isoPath = isoPath,
                    )
                }
                return@withContext null
            }
            val hasBdmv = runCatching {
                LocalSmbRuntime.list(source, candidate.discRoot).any {
                    it.type == "dir" && it.name.equals("BDMV", ignoreCase = true)
                }
            }.getOrDefault(false)
            android.util.Log.i(
                "BlurayProbe",
                "smb credential host=${source.host} root=${candidate.discRoot} hasBdmv=$hasBdmv",
            )
            if (hasBdmv) {
                LocalSmbRuntime.registerTransientSource(source)
                return@withContext Target(
                    sourceReference = source.reference,
                    discRoot = candidate.discRoot,
                    displayName = source.name,
                )
            }
        }
        android.util.Log.i("BlurayProbe", "smb resolve failed path=${maskPath(embyPath)}")
        null
    }

    /** 用已解析目标创建蓝光 VFS；源被删除时返回 null。 */
    fun createVfs(target: Target): BlurayVfs? {
        val source = LocalSmbRuntime.sourceByReference(target.sourceReference)
        if (source == null) {
            android.util.Log.w("BlurayProbe", "createVfs source missing ref=${target.sourceReference}")
            return null
        }
        val isoPath = target.isoPath
        if (isoPath != null) {
            if (!UdfNative.available) {
                android.util.Log.w("BlurayProbe", "createVfs udf unavailable")
                return null
            }
            val startedAt = System.currentTimeMillis()
            val vfs = runCatching { IsoBlurayVfs(SmbIsoReader(source, isoPath)) }
                .onFailure {
                    android.util.Log.w("BlurayProbe", "iso vfs open failed: ${it.javaClass.simpleName} ${it.message}")
                }
                .getOrNull()
                ?: return null
            android.util.Log.i(
                "BlurayProbe",
                "iso vfs opened=${vfs.isOpen} took=${System.currentTimeMillis() - startedAt}ms",
            )
            if (!vfs.isOpen) {
                vfs.close()
                return null
            }
            return vfs
        }
        return LocalSmbRuntime.createBlurayVfs(source, target.discRoot)
    }

    /** 查找盘目录及常见字幕子目录里的外挂字幕，供播放器轨选择使用。 */
    suspend fun subtitles(target: Target, clipName: String): List<SubtitleTrackItem> =
        withContext(Dispatchers.IO) {
            val source = LocalSmbRuntime.sourceByReference(target.sourceReference)
                ?: return@withContext emptyList()
            val isoPath = target.isoPath
            val files = if (isoPath != null) {
                // ISO 镜像内没有独立字幕文件，但镜像同目录常放外挂字幕，按镜像文件名匹配。
                LocalSmbRuntime.findSubtitles(
                    source,
                    isoPath,
                    isoPath.trimEnd('/').substringBeforeLast('/').ifBlank { null },
                )
            } else {
                val root = target.discRoot.trimEnd('/')
                LocalSmbRuntime.findSubtitles(source, "$root/BDMV/STREAM/$clipName.m2ts", target.discRoot)
            }
            files.map { file ->
                SubtitleTrackItem(
                    id = "smb:${file.path}",
                    title = file.title,
                    language = file.language,
                    url = file.url,
                )
            }
        }

    /** 生成菜单片段的本机 SMB→HTTP 播放地址；ISO 走镜像内区间地址。 */
    fun clipUrl(target: Target, clipName: String, vfs: BlurayVfs? = null): String? {
        val source = LocalSmbRuntime.sourceByReference(target.sourceReference) ?: return null
        val isoPath = target.isoPath
        if (isoPath != null) {
            val iso = vfs as? IsoBlurayVfs ?: return null
            val extent = iso.fileExtent("BDMV/STREAM/$clipName.m2ts") ?: return null
            return LocalSmbHttpServer.isoUrlFor(
                source,
                isoPath,
                extent.first,
                extent.second,
                "$clipName.m2ts",
            )
        }
        val root = target.discRoot.trimEnd('/')
        val path = "$root/BDMV/STREAM/$clipName.m2ts"
        return LocalSmbHttpServer.urlFor(source, path, "$clipName.m2ts")
    }

    /** 后台预热播放列表解析，避免点正片时才读 MPLS。 */
    suspend fun prefetchPlaylists(target: Target, vfs: BlurayVfs? = null) {
        if (target.isoPath != null) {
            val iso = vfs as? IsoBlurayVfs ?: return
            withContext(Dispatchers.IO) { runCatching { iso.playlists() } }
            return
        }
        val source = LocalSmbRuntime.sourceByReference(target.sourceReference) ?: return
        runCatching { LocalSmbRuntime.blurayPlaylists(source, target.discRoot) }
        runCatching { LocalSmbRuntime.blurayMainClip(source, target.discRoot) }
    }

    /** 判断片段是否为主正片；特典、菜单片段返回 false。 */
    suspend fun isMainFeature(target: Target, clipName: String, vfs: BlurayVfs? = null): Boolean {
        val main = runCatching { mainClip(target, vfs) }.getOrNull() ?: return false
        return main.equals(clipName, ignoreCase = true)
    }

    /** 主正片片段名；解析失败返回 null。BD-J 降级播放时用它直接起播。 */
    suspend fun mainClip(target: Target, vfs: BlurayVfs? = null): String? {
        if (target.isoPath != null) {
            val iso = vfs as? IsoBlurayVfs ?: return null
            return withContext(Dispatchers.IO) {
                runCatching {
                    BlurayPlaylistParser.pickMainPlaylist(iso.playlists(), iso.clipSizes())
                        ?.longestPlayitem
                        ?.clipName
                }.getOrNull()
            }
        }
        val source = LocalSmbRuntime.sourceByReference(target.sourceReference) ?: return null
        return LocalSmbRuntime.blurayMainClip(source, target.discRoot)
    }

    /** 目录级 BD-J 判断：BDMV/BDJO 或 BDMV/JAR 存在即视为 BD-J 菜单盘。 */
    suspend fun isBdjDisc(target: Target, vfs: BlurayVfs? = null): Boolean {
        if (target.isoPath != null) {
            val iso = vfs as? IsoBlurayVfs ?: return false
            return withContext(Dispatchers.IO) {
                iso.listDir("BDMV").any {
                    it.equals("BDJO", ignoreCase = true) || it.equals("JAR", ignoreCase = true)
                }
            }
        }
        return withContext(Dispatchers.IO) {
            val source = LocalSmbRuntime.sourceByReference(target.sourceReference)
                ?: return@withContext false
            LocalSmbRuntime.isBdjDisc(source, target.discRoot)
        }
    }

    /**
     * 按片段名从 MPLS STN 表提取音轨/字幕展示标签（如「日语 · DTS-HD MA · 5.1」）。
     * 找不到对应播放列表时返回空标签，播放器退回内核自带编码信息。
     */
    suspend fun streamLabels(target: Target, clipName: String, vfs: BlurayVfs? = null): StreamLabels {
        val key = "${target.sourceReference}|${target.isoPath ?: target.discRoot}|$clipName"
        streamLabelCache[key]?.let { return it }
        val playlists = if (target.isoPath != null) {
            val iso = vfs as? IsoBlurayVfs ?: return StreamLabels()
            withContext(Dispatchers.IO) { runCatching { iso.playlists() }.getOrDefault(emptyList()) }
        } else {
            val source = LocalSmbRuntime.sourceByReference(target.sourceReference)
                ?: return StreamLabels()
            runCatching { LocalSmbRuntime.blurayPlaylists(source, target.discRoot) }
                .getOrDefault(emptyList())
        }
        val playitem = playlists.asSequence()
            .flatMap { it.playitems.asSequence() }
            .filter { it.clipName.equals(clipName, ignoreCase = true) }
            .maxByOrNull { it.durationSeconds }
        val labels = StreamLabels(
            audio = playitem?.audioTracks.orEmpty().map { it.displayLabel },
            subtitle = playitem?.subtitleTracks.orEmpty().map { it.displayLabel },
        )
        if (!labels.isEmpty) streamLabelCache[key] = labels
        return labels
    }

    private fun maskPath(raw: String): String =
        raw.replace(Regex("(://[^/:]+):[^@/]*@"), "$1:***@")

    private class CredentialCandidate(
        val source: LocalSmbSource,
        val discRoot: String,
        val isIso: Boolean = false,
    )

    private data class SmbCredentialPath(
        val host: String,
        val port: Int,
        val domain: String,
        val username: String,
        val password: String,
        val share: String,
        val relative: String,
    )

    /** 解析形如 `smb://user:password@host/share/path` 的 Emby 路径。 */
    private fun credentialCandidate(raw: String): CredentialCandidate? {
        val parsed = parseSmbCredentialPath(raw) ?: return null
        val relative = "/" + parsed.share +
            if (parsed.relative.isBlank()) "" else "/" + parsed.relative
        // ISO 镜像：盘根就是镜像文件本身，后续由 UDF 解析出 BDMV 目录树。
        val isIso = relative.endsWith(".iso", ignoreCase = true)
        val root = if (isIso) relative else (discRootOf(relative) ?: return null)
        // 用密码哈希生成稳定 id，避免把明文写进引用；密码变化时会重建连接上下文。
        val id = "emby:${parsed.host}:${parsed.port}:${parsed.username}:" +
            "${parsed.share}:${parsed.password.hashCode()}"
        val source = LocalSmbSource(
            id = id,
            name = "Emby 路径",
            host = parsed.host,
            port = parsed.port,
            username = parsed.username,
            password = parsed.password,
            domain = parsed.domain,
            shares = listOf(parsed.share),
            savePassword = false,
        )
        return CredentialCandidate(source, root, isIso)
    }

    private fun parseSmbCredentialPath(raw: String): SmbCredentialPath? {
        val normalized = raw.replace('\\', '/').trim()
        if (!normalized.startsWith("smb://", ignoreCase = true)) return null
        val body = normalized.substring(6)
        val slash = body.indexOf('/')
        if (slash <= 0) return null
        val authority = body.substring(0, slash)
        val at = authority.lastIndexOf('@')
        if (at <= 0) return null
        val userInfo = authority.substring(0, at)
        val colon = userInfo.indexOf(':')
        if (colon <= 0) return null
        val server = authority.substring(at + 1).trim()
        if (server.isBlank()) return null
        val host = server.substringBefore(':').trim()
        if (host.isBlank()) return null
        val port = server.substringAfter(':', "").toIntOrNull()?.takeIf { it in 1..65535 } ?: 445
        var username = decodeSmbPart(userInfo.substring(0, colon))
        val password = decodeSmbPart(userInfo.substring(colon + 1))
        var domain = ""
        if (username.contains('\\')) {
            domain = username.substringBefore('\\')
            username = username.substringAfter('\\')
        } else if (username.contains(';')) {
            domain = username.substringBefore(';')
            username = username.substringAfter(';')
        }
        if (username.isBlank()) return null
        val segments = body.substring(slash + 1).trim('/').split('/')
            .filter { it.isNotBlank() }
        val share = segments.firstOrNull() ?: return null
        return SmbCredentialPath(
            host = host,
            port = port,
            domain = domain,
            username = username,
            password = password,
            share = share,
            relative = segments.drop(1).joinToString("/"),
        )
    }

    private fun decodeSmbPart(value: String): String = runCatching {
        java.net.URLDecoder.decode(value.replace("+", "%2B"), "UTF-8")
    }.getOrDefault(value)

    private fun discRootOf(relative: String): String? {
        if (relative.endsWith(".iso", ignoreCase = true)) return null
        val lower = relative.lowercase()
        val bdmvIndex = lower.indexOf("/bdmv")
        if (bdmvIndex > 0) {
            return relative.substring(0, bdmvIndex).trimEnd('/').ifBlank { null }
        }
        val trimmed = relative.trimEnd('/')
        val last = trimmed.substringAfterLast('/')
        if (last.isBlank()) return null
        // 指向盘内单个文件时退回其父目录；目录盘根则原样使用。
        return if (last.contains('.')) {
            trimmed.substringBeforeLast('/').trimEnd('/').ifBlank { null }
        } else {
            trimmed
        }
    }
}
