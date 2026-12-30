package com.moviepilot.media.bluray

import com.moviepilot.rustbridge.DirectHttp
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.StorageFileDto
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

/**
 * MP 存储的蓝光 VFS：全部走现有接口，无需服务端新增蓝光/原始文件端点。
 *
 * - 目录浏览复用文件管理的 `POST /api/v1/storage/list`；
 * - 文件读取复用 `POST /api/v1/storage/download`，配合 Range 头做随机读取（仅本地存储可用）。
 *
 * MPLS/菜单解析仍然全部发生在 App 的 libbluray 内。
 */
class StorageHttpVfs(
    private val repository: MoviePilotRepository,
    private val storage: String,
    discRoot: String,
) : BlurayVfs {
    /** 记录单个打开文件的读取位置和最近一次分段缓存。 */
    private class OpenFile(
        val url: String,
        val headers: Map<String, String>,
        val storage: String,
        val path: String,
        val name: String,
        val size: Long,
    ) {
        var position: Long = 0L
        var cache: ByteArray = ByteArray(0)
        var cacheStart: Long = 0L
    }

    private val root = discRoot.trimEnd('/').ifBlank { "/" }
    private val owner = repository.session.value
    private val download = repository.storageDownloadUrl()?.let { url ->
        val headers = repository.buildPlaybackHeaders(url)
        (url to headers).takeIf { repository.session.value === owner }
    }
    private val client: OkHttpClient = DirectHttp.newBuilder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .callTimeout(60, TimeUnit.SECONDS)
        .followRedirects(false)
        .build()
    private val files = ConcurrentHashMap<Long, OpenFile>()
    private val dirs = ConcurrentHashMap<Long, MutableList<String>>()
    private val sequence = AtomicLong(1L)

    /** 目录列表里已带文件大小，缓存后 openFile 可省掉一次 Range 探测往返。 */
    private val knownSizes = ConcurrentHashMap<String, Long>()

    /** 标题枚举前并行预取的 MPLS 等小文件。 */
    private val prefetched = ConcurrentHashMap<String, ByteArray>()

    private fun fullPath(relative: String): String {
        val cleaned = relative.trim().trim('/')
        return if (cleaned.isEmpty()) root else if (root == "/") "/$cleaned" else "$root/$cleaned"
    }

    /** 目录项路径与 libbluray 请求路径可能前缀不同，统一裁到 BDMV 之后作为缓存键。 */
    private fun cacheKey(path: String): String {
        val normalized = path.replace('\\', '/').lowercase()
        val index = normalized.lastIndexOf("/bdmv/")
        return if (index >= 0) normalized.substring(index + 1) else normalized.trim('/')
    }

    /** 解析当前光盘中的文件，后续 Range 始终绑定创建时的账号。 */
    override fun openFile(path: String): Long {
        // AACS 探测文件必然不存在，直接返回缺失，避免服务端 500 日志。
        if (isAacsProbePath(path)) return 0L
        val full = fullPath(path)
        val key = cacheKey(full)
        val (url, headers) = download ?: return 0L
        if (repository.session.value !== owner) return 0L
        val name = full.substringAfterLast('/').ifBlank { full }
        val cached = prefetched[key]
        val size = cached?.size?.toLong() ?: knownSizes[key] ?: probeSize(url, headers, full, name)
        if (size <= 0L) {
            android.util.Log.w("StorageHttpVfs", "open failed size=$size path=$full")
            return 0L
        }
        knownSizes[key] = size
        val token = sequence.getAndIncrement()
        val openFile = OpenFile(url, headers, storage, full, name, size)
        if (cached != null) {
            openFile.cache = cached
            openFile.cacheStart = 0L
        }
        files[token] = openFile
        return token
    }

    /** 读取此前打开的文件，切换账号后停止沿用旧授权。 */
    override fun readFile(handle: Long, buffer: ByteArray, size: Int): Int {
        if (repository.session.value !== owner) return -1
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

    /** 顺序预读，避免 libbluray 的 6KB 小块读取逐块发起请求。 */
    private fun ensureCache(file: OpenFile, minBytes: Int): Boolean {
        val needEnd = file.position + minBytes
        if (file.cache.isNotEmpty() &&
            file.position >= file.cacheStart &&
            minOf(needEnd, file.size) <= file.cacheStart + file.cache.size
        ) {
            return true
        }
        val fetchStart = file.position
        val fetchEnd = minOf(fetchStart + READ_AHEAD_BYTES - 1, file.size - 1)
        if (fetchEnd < fetchStart) return false
        val expected = (fetchEnd - fetchStart + 1).toInt()
        return try {
            client.newCall(buildRequest(file, "bytes=$fetchStart-$fetchEnd")).execute().use { response ->
                // 只接受 206，避免服务端忽略 Range 时把整部原盘读进内存。
                if (response.code != 206) {
                    android.util.Log.w(
                        "StorageHttpVfs",
                        "range rejected code=${response.code} path=${file.path} range=$fetchStart-$fetchEnd",
                    )
                    return false
                }
                val body = response.body ?: return false
                val data = ByteArray(expected)
                var total = 0
                val stream = body.byteStream()
                while (total < data.size) {
                    val read = stream.read(data, total, data.size - total)
                    if (read <= 0) break
                    total += read
                }
                if (total <= 0) return false
                file.cache = if (total == data.size) data else data.copyOf(total)
                file.cacheStart = fetchStart
                true
            }
        } catch (error: IOException) {
            android.util.Log.w(
                "StorageHttpVfs",
                "read failed path=${file.path} at ${file.position}: ${error.javaClass.simpleName} ${error.message}",
            )
            false
        }
    }

    override fun seekFile(handle: Long, offset: Long, origin: Int): Long {
        val file = files[handle] ?: return -1
        synchronized(file) {
            val target = when (origin) {
                0 -> offset
                1 -> file.position + offset
                2 -> file.size + offset
                else -> return -1
            }
            file.position = target.coerceIn(0L, file.size)
            return file.position
        }
    }

    override fun tellFile(handle: Long): Long {
        val file = files[handle] ?: return -1
        synchronized(file) { return file.position }
    }

    override fun closeFile(handle: Long) {
        files.remove(handle)
    }

    /** 并行下载目录下的小文件，避免标题枚举时逐个 MPLS 串行请求。 */
    override fun prefetchSmallFiles(path: String, maxBytes: Long, concurrency: Int) {
        val dir = fullPath(path)
        val entries = listForOwner(dir) ?: return
        entries.filter { it.type != "dir" && it.size in 1..maxBytes }
            .forEach { knownSizes[cacheKey(it.path)] = it.size }
        val targets = entries.filter { entry ->
            entry.type != "dir" &&
                entry.size in 1..maxBytes &&
                entry.name.substringAfterLast('.', "").lowercase() in PREFETCH_EXTENSIONS &&
                prefetched[cacheKey(entry.path)] == null
        }
        if (targets.isEmpty()) return
        val (url, headers) = download ?: return
        val startedAt = System.currentTimeMillis()
        runCatching {
            runBlocking {
                withContext(Dispatchers.IO) {
                    targets.chunked(concurrency.coerceAtLeast(1)).forEach { chunk ->
                        chunk.map { entry ->
                            async {
                                fetchWhole(url, headers, entry)?.let { bytes ->
                                    prefetched[cacheKey(entry.path)] = bytes
                                    knownSizes[cacheKey(entry.path)] = bytes.size.toLong()
                                }
                            }
                        }.awaitAll()
                    }
                }
            }
        }
        android.util.Log.i(
            "StorageHttpVfs",
            "prefetch ${targets.size} files took ${System.currentTimeMillis() - startedAt}ms",
        )
    }

    /** 直接从预取的 MPLS 字节生成标题列表，避免 libbluray 逐个标题解析。 */
    override fun rawTitleList(): List<BlurayPlaylist>? {
        val playlists = prefetched.entries
            .filter { it.key.startsWith("bdmv/playlist/") && it.key.endsWith(".mpls") }
            .mapNotNull { (key, bytes) ->
                BlurayPlaylistParser.parse(key.substringAfterLast('/'), bytes)
            }
        return playlists.ifEmpty { null }
    }

    /** 整文件下载小文件，供预取缓存使用。 */
    private fun fetchWhole(
        url: String,
        headers: Map<String, String>,
        entry: StorageFileDto,
    ): ByteArray? {
        if (entry.size <= 0L || entry.size > Int.MAX_VALUE) return null
        val expected = entry.size.toInt()
        return runCatching {
            client.newCall(
                buildRequest(url, headers, storage, entry.path, entry.name, "bytes=0-${expected - 1}"),
            ).execute().use { response ->
                if (response.code != 206) return@use null
                val body = response.body ?: return@use null
                val data = ByteArray(expected)
                var total = 0
                val stream = body.byteStream()
                while (total < expected) {
                    val read = stream.read(data, total, expected - total)
                    if (read <= 0) break
                    total += read
                }
                if (total == expected) data else null
            }
        }.getOrNull()
    }

    /** 把此专用 VFS 的所有权移交给镜像读取器，打开失败时直接释放。 */
    fun asIsoImageReader(path: String): IsoImageReader? {
        val token = openFile(path)
        val file = files[token]
        if (file == null) {
            close()
            return null
        }
        return object : IsoImageReader {
            override val sizeBytes: Long = file.size

            /** 将镜像范围读取映射到同一账号授权的文件。 */
            override fun readAt(offset: Long, buffer: ByteArray, size: Int): Int {
                if (offset < 0L || size <= 0 || offset >= file.size) return -1
                synchronized(file) {
                    file.position = offset
                    return readFile(token, buffer, size)
                }
            }

            /** 关闭镜像上游连接和缓存。 */
            override fun close() = this@StorageHttpVfs.close()
        }
    }

    /** 枚举当前光盘的相对目录。 */
    override fun openDir(path: String): Long {
        val full = fullPath(path)
        val entries = listForOwner(full) ?: return 0L
        entries.filter { it.type != "dir" && it.size > 0L }.forEach { entry ->
            knownSizes[cacheKey(entry.path)] = entry.size
        }
        val names = entries
            .map { it.name }
            .filter { it.isNotBlank() && it != "." && it != ".." }
            .toMutableList()
        val token = sequence.getAndIncrement()
        dirs[token] = names
        return token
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

    /** 销毁 VFS 时停止上游请求，并清理缓存和在用句柄。 */
    override fun close() {
        client.dispatcher.cancelAll()
        client.connectionPool.evictAll()
        files.clear()
        dirs.clear()
        prefetched.clear()
        knownSizes.clear()
    }

    /** 仅采用光盘所属账号的目录结果。 */
    private fun listForOwner(path: String): List<StorageFileDto>? {
        val auth = owner as? com.moviepilot.rustbridge.SessionState.Authenticated ?: return null
        if (repository.session.value !== auth) return null
        return runCatching {
            runBlocking { repository.fetchFiles(storage, path, expectedSession = auth) }
        }.getOrNull()?.takeIf { repository.session.value === auth }
    }

    private fun buildRequest(file: OpenFile, range: String?): Request {
        val builder = Request.Builder()
            .url(file.url)
            .post(buildPayload(file.storage, file.path, file.name).toRequestBody(JSON_MEDIA_TYPE))
            .apply { file.headers.forEach { (key, value) -> header(key, value) } }
        if (range != null) builder.header("Range", range)
        return builder.build()
    }

    private fun buildRequest(
        url: String,
        headers: Map<String, String>,
        storage: String,
        path: String,
        name: String,
        range: String?,
    ): Request {
        val builder = Request.Builder()
            .url(url)
            .post(buildPayload(storage, path, name).toRequestBody(JSON_MEDIA_TYPE))
            .apply { headers.forEach { (key, value) -> header(key, value) } }
        if (range != null) builder.header("Range", range)
        return builder.build()
    }

    private fun buildPayload(storage: String, path: String, name: String): String =
        JSONObject().apply {
            put("storage", storage)
            put("type", "file")
            put("path", path)
            put("name", name)
            put("extension", name.substringAfterLast('.', ""))
        }.toString()

    /** 用 Range: bytes=0-0 探测文件大小，兼容不支持 HEAD 的下载接口。 */
    private fun probeSize(
        url: String,
        headers: Map<String, String>,
        path: String,
        name: String,
    ): Long = try {
        client.newCall(buildRequest(url, headers, storage, path, name, "bytes=0-0")).execute().use { response ->
            response.header("Content-Range")
                ?.substringAfterLast('/')
                ?.toLongOrNull()
                ?.takeIf { it > 0L }
                ?: response.body?.contentLength()?.takeIf { it > 0L }
                ?: -1L
        }
    } catch (_: IOException) {
        -1L
    }

    private companion object {
        /** 顺序预读块大小：一次请求覆盖大量 6KB 读取。 */
        const val READ_AHEAD_BYTES = 4 * 1024 * 1024

        val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()

        /** 这些小文件会被 libbluray 反复随机读取，适合整文件预取。 */
        val PREFETCH_EXTENSIONS = setOf("mpls", "clpi", "bdmv")
    }
}
