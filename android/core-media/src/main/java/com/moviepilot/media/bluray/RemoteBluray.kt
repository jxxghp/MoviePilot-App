package com.moviepilot.media.bluray

import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.PlaybackHttpDataSource
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.StorageFileDto
import java.io.File
import java.io.IOException
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Call
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

/** 只判定文件名或已解码的 URL 路径，签名参数中的扩展名不参与判断。 */
internal fun discExtension(value: String?): String {
    val path = value?.toHttpUrlOrNull()?.pathSegments?.lastOrNull()
        ?: value.orEmpty().substringBefore('?').substringBefore('#')
    return path.substringAfterLast('.', "").lowercase()
}

/** 从已校验的 STRM 目标提取镜像类型，无须把直链传入其他线路。 */
fun isIsoTarget(url: String?): Boolean = discExtension(url) == "iso"

/** UDF 卷识别序列从第 16 个 2 KiB 扇区开始，兼容前置 ISO9660 描述符。 */
internal fun hasUdfVolume(bytes: ByteArray): Boolean = (32768 until bytes.size - 5 step 2048).any {
    String(bytes, it + 1, 5, Charsets.US_ASCII) in setOf("NSR02", "NSR03")
}

/**
 * 用已有的同源鉴权策略按需读取远端镜像，元数据与流数据分池缓存；
 * 顺序读取自动晋升为后台异步预读的 64 MiB 分段长连接 Range 流，严禁整盘下载。
 */
internal class HttpIsoReader(private val client: OkHttpClient, private val url: String) : IsoImageReader {
    override var sizeBytes: Long = 0
        private set
    /** 元数据与正片视频分池缓存，避免高码率顺序流挤出 UDF 目录扇区。 */
    private data class Window(val offset: Long, val bytes: ByteArray)
    private val metaWindows = ArrayDeque<Window>()
    private val streamWindows = ArrayDeque<Window>()
    /** 记录上次元数据窗口末尾，小块顺序读取跨越边界时立即晋升为连续流。 */
    private var lastMetaEnd: Long = -1L
    @Volatile private var activeSession: StreamSession? = null
    @Volatile private var closed = false
    /** 仅菜单初始化期间限制跨多个区间的总等待时间，正常播放不设总时限。 */
    var openingDeadlineNs: Long? = null

    /** 单条顺序流预读会话：独立后台线程持续消费 TCP 缓冲并写入有界队列，消除网络与 JNI 交替等待。 */
    private inner class StreamSession(val startOffset: Long) {
        private val cancelled = AtomicBoolean(false)
        @Volatile private var call: Call? = null
        private val queue = ArrayBlockingQueue<Window>(PREFETCH_QUEUE_CHUNKS)
        @Volatile private var eofOrError = false
        private val sentinel = Window(-1L, ByteArray(0))
        var expectedNextOffset: Long = startOffset
        private val endOffset: Long = startOffset + minOf(STREAM_SPAN_BYTES, sizeBytes - startOffset) - 1

        private val worker = Thread({
            var response: Response? = null
            try {
                val rangeCall = newRangeCall(startOffset, endOffset) ?: return@Thread
                call = rangeCall
                if (cancelled.get() || closed) {
                    rangeCall.cancel()
                    return@Thread
                }
                response = rangeCall.execute()
                val last = validatePartialResponse(response, startOffset, endOffset)
                val source = if (last != null) response.body?.source() else null
                if (last == null || source == null) return@Thread
                var pos = startOffset
                while (!cancelled.get() && !closed && pos <= last) {
                    val toRead = minOf(STREAM_CHUNK_BYTES.toLong(), last - pos + 1).toInt()
                    val data = source.readByteArray(toRead.toLong())
                    val win = Window(pos, data)
                    pos += data.size
                    while (!cancelled.get() && !closed) {
                        if (queue.offer(win, 100, TimeUnit.MILLISECONDS)) break
                    }
                }
            } catch (_: Throwable) {
                // 跳转取消或网络断开时交由消费端按需重连。
            } finally {
                eofOrError = true
                runCatching { response?.close() }
                queue.offer(sentinel)
            }
        }, "mp-iso-prefetch").apply {
            isDaemon = true
            start()
        }

        /** 读取覆盖 `pos` 的预读区块，允许小幅前跳消费队列内已缓冲数据。 */
        fun takeAt(pos: Long): Window? {
            if (cancelled.get() || closed) return null
            if (pos < expectedNextOffset || pos > endOffset || pos - expectedNextOffset > MAX_STREAM_SKIP_BYTES) {
                return null
            }
            while (!cancelled.get() && !closed) {
                val win = try {
                    queue.poll(STREAM_POLL_TIMEOUT_MS, TimeUnit.MILLISECONDS)
                } catch (_: InterruptedException) {
                    return null
                } ?: return null
                if (win === sentinel) return null
                expectedNextOffset = win.offset + win.bytes.size
                putWindow(streamWindows, MAX_STREAM_WINDOWS, win)
                if (pos in win.offset until win.offset + win.bytes.size) return win
                if (win.offset > pos) return null
            }
            return null
        }

        /** 立即中断底层 HTTP 请求并唤醒阻塞中的预读线程。 */
        fun cancel() {
            if (!cancelled.compareAndSet(false, true)) return
            runCatching { call?.cancel() }
            queue.clear()
            queue.offer(sentinel)
            worker.interrupt()
        }
    }

    /** 读取初始描述符，确认真实长度及 Range 语义。 */
    fun probe(): Boolean = fetchWindow(0, META_CHUNK_BYTES, metaWindows, MAX_META_WINDOWS) &&
        hasUdfVolume(metaWindows.first().bytes)

    /** 校验 206 响应头及 Content-Range 边界，防止伪 206、错位、截断或换盘。 */
    private fun validatePartialResponse(response: Response, offset: Long, end: Long): Long? {
        if (response.code != 206) return null
        val range = response.header("Content-Range").orEmpty()
        val size = range.substringAfterLast('/').toLongOrNull() ?: return null
        if (size <= offset || (sizeBytes != 0L && size != sizeBytes)) return null
        val last = minOf(end, size - 1)
        if (!range.equals("bytes $offset-$last/$size", ignoreCase = true)) return null
        sizeBytes = size
        return last
    }

    /** 构造受开播截止时间约束的 Range 请求。 */
    private fun newRangeCall(offset: Long, end: Long): Call? {
        if (closed) return null
        val request = Request.Builder().url(url).header("Range", "bytes=$offset-$end")
            .header("Accept-Encoding", "identity").build()
        val call = client.newCall(request)
        openingDeadlineNs?.let { deadline ->
            if (deadline - System.nanoTime() <= 0) return null
            call.timeout().deadlineNanoTime(deadline)
        }
        return call
    }

    /** 读取单个有界区间并写入指定 LRU 缓存池。 */
    private fun fetchWindow(offset: Long, count: Int, pool: ArrayDeque<Window>, limit: Int): Boolean {
        val end = if (sizeBytes == 0L) count - 1L else offset + minOf(count.toLong(), sizeBytes - offset) - 1
        val call = newRangeCall(offset, end) ?: return false
        return try {
            call.execute().use { response ->
                val last = validatePartialResponse(response, offset, end) ?: return false
                val data = response.body?.source()?.readByteArray(last - offset + 1) ?: return false
                putWindow(pool, limit, Window(offset, data))
                if (pool === metaWindows) lastMetaEnd = offset + data.size
                true
            }
        } catch (_: IOException) {
            false
        }
    }

    /** 将最新读取的区间置顶并淘汰超出容量的最旧区间。 */
    private fun putWindow(pool: ArrayDeque<Window>, limit: Int, window: Window) {
        if (pool.size >= limit) pool.removeLast()
        pool.addFirst(window)
    }

    /** 关闭当前异步预读会话。 */
    private fun closeActiveSession() {
        val session = activeSession
        activeSession = null
        session?.cancel()
    }

    /** 从异步预读流获取覆盖 `pos` 的区块；失效或越界时自动建立新会话重试一次。 */
    private fun fetchStreamChunk(pos: Long): Window? {
        for (attempt in 0..1) {
            val current = activeSession
            val hit = current?.takeAt(pos)
            if (hit != null) return hit
            closeActiveSession()
            if (closed || attempt == 1 && current == null) return null
            val next = StreamSession(pos)
            activeSession = next
            val fresh = next.takeAt(pos)
            if (fresh != null) return fresh
            closeActiveSession()
        }
        return null
    }

    /** 在元数据池和视频流池中查找覆盖 `pos` 的已缓存区间。 */
    private fun findCachedWindow(pos: Long): Window? {
        val metaIdx = metaWindows.indexOfFirst { pos in it.offset until it.offset + it.bytes.size }
        if (metaIdx >= 0) {
            if (metaIdx > 0) metaWindows.addFirst(metaWindows.removeAt(metaIdx))
            return metaWindows.first()
        }
        val streamIdx = streamWindows.indexOfFirst { pos in it.offset until it.offset + it.bytes.size }
        if (streamIdx >= 0) {
            if (streamIdx > 0) streamWindows.addFirst(streamWindows.removeAt(streamIdx))
            return streamWindows.first()
        }
        return null
    }

    /** 判断当前未命中读取是否属于顺序视频流（大块读取或紧接上一个元数据/流窗口末尾）。 */
    private fun shouldUseStream(pos: Long, size: Int): Boolean {
        if (size > META_READ_THRESHOLD) return true
        if (pos == lastMetaEnd && pos > 0L) return true
        val session = activeSession
        return session != null && pos >= session.expectedNextOffset &&
            pos - session.expectedNextOffset <= MAX_STREAM_SKIP_BYTES
    }

    /** JNI 可能一次跨越多个窗口，按实际剩余长度拷贝。 */
    @Synchronized
    override fun readAt(offset: Long, buffer: ByteArray, size: Int): Int {
        if (closed || offset !in 0 until sizeBytes || size !in 1..buffer.size) return -1
        val wanted = minOf(sizeBytes - offset, size.toLong()).toInt()
        var copied = 0
        while (copied < wanted) {
            val pos = offset + copied
            val window = findCachedWindow(pos) ?: if (!shouldUseStream(pos, size)) {
                if (!fetchWindow(pos, META_CHUNK_BYTES, metaWindows, MAX_META_WINDOWS)) return -1
                metaWindows.first()
            } else {
                fetchStreamChunk(pos) ?: return -1
            }
            val index = (pos - window.offset).toInt()
            val count = minOf(wanted - copied, window.bytes.size - index)
            window.bytes.copyInto(buffer, copied, index, index + count)
            copied += count
        }
        return copied
    }

    /** 先在锁外取消挂起的异步预读会话以立即打断阻塞读取，再在锁内回收缓存。 */
    override fun close() {
        closed = true
        activeSession?.cancel()
        synchronized(this) {
            closeActiveSession()
            metaWindows.clear()
            streamWindows.clear()
        }
    }

    companion object {
        private const val META_READ_THRESHOLD = 4096
        private const val META_CHUNK_BYTES = 64 * 1024
        private const val MAX_META_WINDOWS = 16
        private const val STREAM_CHUNK_BYTES = 2 * 1024 * 1024
        private const val MAX_STREAM_WINDOWS = 8
        private const val PREFETCH_QUEUE_CHUNKS = 6
        private const val STREAM_SPAN_BYTES = 512L * 1024 * 1024
        private const val MAX_STREAM_SKIP_BYTES = 256L * 1024
        private const val STREAM_POLL_TIMEOUT_MS = 20_000L
    }
}

private val KNOWN_MEDIA_FILE_EXTENSIONS = setOf(
    "mp4", "mkv", "avi", "ts", "m2ts", "mts", "mov", "webm", "flv", "wmv", "m4v", "iso", "strm", "m3u8", "mpg", "mpeg",
)

/** 判断请求是否指向无法直出单文件流的蓝光文件夹（如 Emby BDMV 目录源，`fileSize == 0` 且无常见视频后缀）。 */
internal fun MediaPlaybackRequest.isLikelyBlurayFolder(): Boolean {
    if (isAudio || isBlurayDisc || blurayMainPlayback != null) return false
    val name = fileName?.trim().orEmpty()
    if (name.isEmpty()) return false
    val ext = discExtension(name)
    if (ext in KNOWN_MEDIA_FILE_EXTENSIONS) return false
    return (fileSize ?: -1L) == 0L || name.contains("Blu-ray", ignoreCase = true) || name.contains("BDMV", ignoreCase = true)
}

/** 仅在内播入口把镜像或蓝光文件夹替换成正片，保持原有媒体身份、播放进度与外部字幕。 */
suspend fun MediaPlaybackRequest.resolveRemoteDisc(
    repository: MoviePilotRepository? = null,
    tempDir: File? = null,
): MediaPlaybackRequest? {
    if (isAudio || isBlurayDisc || blurayMainPlayback != null || url.toHttpUrlOrNull() == null) return this
    if (discPlaylist != null && discPlaylist !in 0..99999) return null
    val routes = buildList {
        add(url to streamHeaders)
        fallbackRoutes.forEach { add(it.url to it.headers) }
        proxyFallbackUrl?.let { add(it to emptyMap()) }
    }.distinctBy { it.first }.filter { it.first.toHttpUrlOrNull() != null }
    val isIso = discPlaylist != null || isoHint || discExtension(fileName) == "iso" || routes.any { discExtension(it.first) == "iso" }
    val probe = probeDisc || discExtension(fileName) == "strm" || activeRouteKind == "strm_direct"
    if (!isIso && isLikelyBlurayFolder() && repository != null) {
        resolveLocalStorageBlurayFolder(repository, tempDir)?.let { return it }
    }
    if (!isIso && (!probe || discExtension(url) in setOf("mp4", "mkv", "m3u8", "ts", "m2ts", "webm"))) return this
    var discDetected = isIso
    var acquired: BlurayMainPlayback? = null
    try {
        withContext(Dispatchers.IO) {
            for ((route, extra) in routes) {
                val client = PlaybackHttpDataSource.createOkHttpClient(
                    originUrl, sameOriginHeaders.ifEmpty { headers }, allowSelfSignedTls, route, extra,
                )
                val reader = HttpIsoReader(client, route)
                if (!reader.probe() && !isIso) {
                    reader.close()
                    if (!discDetected && reader.sizeBytes > 0L) break
                    continue
                }
                if (reader.sizeBytes == 0L) continue
                discDetected = true
                val vfs = IsoBlurayVfs.open(reader) ?: continue
                acquired = BlurayMainPlayback.open(vfs, discPlaylist)?.also {
                    it.menuSource = RemoteDiscSource(client, route, reader.sizeBytes)
                } ?: continue
                break
            }
        }
        val disc = acquired ?: return if (discDetected) null else this
        return withDiscTitle(disc).also { acquired = null }
    } finally {
        acquired?.close()
    }
}

/** 绑定完整标题。特典不可沿用正片章节、外部字幕或续播，但保留切回正片所需的媒体身份。 */
internal fun MediaPlaybackRequest.withDiscTitle(disc: BlurayMainPlayback): MediaPlaybackRequest {
    val main = disc.playlist == disc.mainPlaylist
    return copy(
        url = disc.url,
        blurayMainPlayback = disc,
        isBlurayDisc = true,
        blurayMainFeature = main,
        originalResumeId = localResumeId,
        streamHeaders = emptyMap(),
        fallbackRoutes = emptyList(),
        proxyFallbackUrl = null,
        externalPlayUrl = null,
        chapters = disc.chapters.ifEmpty { if (main) chapters else emptyList() },
        subtitles = if (main) subtitles else emptyList(),
        preferredSubtitleId = preferredSubtitleId.takeIf { main },
        audioTrackLabels = disc.audioTrackLabels.ifEmpty { audioTrackLabels },
        subtitleTrackLabels = disc.subtitleTrackLabels.ifEmpty { subtitleTrackLabels },
        resumePositionMs = if (main) resumePositionMs else 0L,
        initialPositionMsOverride = if (main) initialPositionMsOverride else 0L,
        playSessionId = playSessionId.takeIf { main },
        danmakuEnabled = main && danmakuEnabled,
    )
}

/**
 * 面向 Emby 等媒体服务器返回的 BDMV 蓝光文件夹：通过 MoviePilot 本地存储目录定位真实 `BDMV`，
 * 单主片段走 `stream-ticket` 全速直出，多片段无缝分支回落至 `StorageHttpVfs` + `BlurayMainPlayback`。
 */
private suspend fun MediaPlaybackRequest.resolveLocalStorageBlurayFolder(
    repository: MoviePilotRepository,
    tempDir: File?,
): MediaPlaybackRequest? {
    val auth = repository.session.value as? SessionState.Authenticated ?: return null
    val folderHint = fileName?.trim()?.trimEnd('/')?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: return null
    return withTimeoutOrNull(8_000L) {
        withContext(Dispatchers.IO) {
            val discRoot = findLocalBlurayRoot(repository, auth, folderHint) ?: return@withContext null
            val streamDir = "${discRoot.trimEnd('/')}/BDMV/STREAM/"
            val streamFiles = repository.fetchFiles("local", streamDir, expectedSession = auth)
                .filter { it.type != "dir" && it.size > 0L && it.name.lowercase().let { n -> n.endsWith(".m2ts") || n.endsWith(".mts") } }
            if (streamFiles.isEmpty()) return@withContext null
            val clipByKey = streamFiles.associateBy { it.name.substringBeforeLast('.').lowercase() }
            val clipSizes = clipByKey.mapValues { it.value.size }

            // 尝试预取 MPLS 以精确选出主正片与轨道标签；读取失败时退回最大 M2TS。
            val vfs = StorageHttpVfs(repository, "local", discRoot)
            val mainPlaylist = runCatching {
                vfs.prefetchSmallFiles("BDMV/PLAYLIST", maxBytes = 256 * 1024L, concurrency = 4)
                val parsed = vfs.rawTitleList().orEmpty()
                BlurayPlaylistParser.pickMainPlaylist(parsed, clipSizes)
            }.getOrNull()

            if (mainPlaylist != null && mainPlaylist.playitems.size > 1) {
                val disc = BlurayMainPlayback.open(vfs, discPlaylist)
                if (disc != null) {
                    val rep = mainPlaylist.longestPlayitem
                    return@withContext withDiscTitle(disc).copy(
                        audioTrackLabels = rep?.audioTracks?.map { it.displayLabel }.orEmpty(),
                        subtitleTrackLabels = rep?.subtitleTracks?.map { it.displayLabel }.orEmpty(),
                    )
                }
            }
            vfs.close()

            val singleClipName = mainPlaylist?.playitems?.singleOrNull()?.clipName?.lowercase()
            val targetClip = singleClipName?.let { clipByKey[it] } ?: streamFiles.maxByOrNull { it.size } ?: return@withContext null
            val cacheDir = tempDir ?: File(System.getProperty("java.io.tmpdir") ?: "/tmp")
            val resolved = repository.resolveStoragePlayback(
                storage = "local",
                path = targetClip.path,
                destFile = File(cacheDir, targetClip.name),
                fallbackKind = "video",
            ) ?: return@withContext null
            val rep = mainPlaylist?.longestPlayitem
            android.util.Log.i(
                "RemoteBluray",
                "resolved BDMV folder via local storage: root=$discRoot clip=${targetClip.name} size=${targetClip.size}",
            )
            copy(
                url = resolved.url,
                headers = resolved.headers,
                sameOriginHeaders = resolved.sameOriginHeaders,
                streamHeaders = resolved.streamHeaders,
                originUrl = resolved.originUrl.ifBlank { originUrl },
                proxyFallbackUrl = resolved.proxyFallbackUrl,
                activeRouteKind = resolved.activeRouteKind,
                fallbackRoutes = resolved.fallbackRoutes,
                fileName = targetClip.name,
                fileSize = targetClip.size,
                isBlurayDisc = true,
                blurayMainFeature = true,
                audioTrackLabels = rep?.audioTracks?.map { it.displayLabel }.orEmpty().ifEmpty { audioTrackLabels },
                subtitleTrackLabels = rep?.subtitleTracks?.map { it.displayLabel }.orEmpty().ifEmpty { subtitleTrackLabels },
            )
        }
    }
}

/** 在 MoviePilot 配置的本地媒体库与下载目录中定位包含 `BDMV` 的目标文件夹（最多下钻 3 层）。 */
private suspend fun MediaPlaybackRequest.findLocalBlurayRoot(
    repository: MoviePilotRepository,
    auth: SessionState.Authenticated,
    folderHint: String,
): String? {
    val configs = runCatching { repository.fetchDirectories() }.getOrDefault(emptyList())
    val preferMovie = seasonNumber == null && episodeNumber == null && seriesName.isNullOrBlank()
    val roots = buildList {
        configs.sortedByDescending { cfg ->
            val mt = cfg.mediaType
            val typeMatch = if (preferMovie) mt.contains("电影") else mt.contains("剧")
            if (typeMatch) 2 else 1
        }.forEach { cfg ->
            if (cfg.libraryStorage.equals("local", true) && cfg.libraryPath.isNotBlank()) add(cfg.libraryPath)
            if (cfg.storage.equals("local", true) && cfg.downloadPath.isNotBlank()) add(cfg.downloadPath)
        }
    }.map { it.trimEnd('/') + "/" }.distinct()

    val cleanTitle = title.trim()
    val targetTmdbId = tmdbId?.trim()?.takeIf { it.isNotBlank() }
    val targetYear = year?.takeIf { it in 1900..2099 }?.toString()

    suspend fun hasBdmvChild(dirPath: String): Boolean {
        val children = repository.fetchFiles("local", dirPath, expectedSession = auth)
        return children.any { it.type == "dir" && it.name.equals("BDMV", ignoreCase = true) }
    }

    suspend fun collectBdmvCandidatesIn(dir: StorageFileDto): List<BdmvDirCandidate> {
        val children = repository.fetchFiles("local", dir.path, expectedSession = auth)
        val out = ArrayList<BdmvDirCandidate>()
        if (children.any { it.type == "dir" && it.name.equals("BDMV", ignoreCase = true) }) {
            out += BdmvDirCandidate(
                path = dir.path.trimEnd('/'),
                name = dir.name,
                parentName = null,
            )
        }
        children.filter { it.type == "dir" && !it.name.equals("BDMV", ignoreCase = true) }.forEach { child ->
            if (child.name.equals(folderHint, ignoreCase = true) || hasBdmvChild(child.path)) {
                out += BdmvDirCandidate(
                    path = child.path.trimEnd('/'),
                    name = child.name,
                    parentName = dir.name,
                )
            }
        }
        return out
    }

    fun mightMatchForScan(name: String): Boolean {
        val dirTmdb = extractTmdbIdFromDirName(name)
        // 目录已标注明确且冲突的 TMDB ID 时直接跳过，避免扫描到错误续集或同名片。
        if (targetTmdbId != null && dirTmdb != null && dirTmdb != targetTmdbId) return false
        if (name.equals(folderHint, ignoreCase = true)) return true
        if (targetTmdbId != null && dirTmdb == targetTmdbId) return true
        return cleanTitle.length >= 2 && normalizeBdmvTitle(name).equals(normalizeBdmvTitle(cleanTitle), ignoreCase = true)
    }

    val allCandidates = ArrayList<BdmvDirCandidate>()
    for (root in roots) {
        val level1 = repository.fetchFiles("local", root, expectedSession = auth).filter { it.type == "dir" }
        // 1. 收集根目录下的潜在候选目录（收集完再做严格唯一性消歧，不盲选首个命中）
        for (dir in level1) {
            if (mightMatchForScan(dir.name)) {
                allCandidates += collectBdmvCandidatesIn(dir)
            }
        }
        // 2. 在分类子目录（如「华语电影」「欧美电影」）下查找
        val categories = level1.filter { !it.name.contains("tmdbid", true) && !it.name.contains("Blu-ray", true) && it.name.length <= 16 }
        for (cat in categories) {
            val level2 = repository.fetchFiles("local", cat.path, expectedSession = auth).filter { it.type == "dir" }
            for (dir in level2) {
                if (mightMatchForScan(dir.name)) {
                    allCandidates += collectBdmvCandidatesIn(dir)
                }
            }
        }
    }
    return pickMatchingBdmvCandidate(
        candidates = allCandidates.distinctBy { it.path },
        folderHint = folderHint,
        title = cleanTitle,
        tmdbId = targetTmdbId,
        year = targetYear,
        sourcePathHint = fileName,
    )
}

/** BDMV 候选目录元信息，供严格匹配与单元测试复用。 */
internal data class BdmvDirCandidate(
    val path: String,
    val name: String,
    val parentName: String? = null,
)

private val TMDB_ID_DIR_REGEX = Regex("""(?i)\btmdb(?:id)?\s*[=:\-_]\s*(\d+)\b""")
private val YEAR_IN_DIR_REGEX = Regex("""[(（\s.\[_-](\d{4})[)）\s.\]_$-]""")
private val DIR_TAG_STRIP_REGEX = Regex("""(\{[^}]*\}|\[[^\]]*\]|\(\d{4}\)|（\d{4}）)""")

/** 从目录名中提取显式标注的 TMDB ID（支持 `{tmdbid=123}`、`[tmdb-123]` 等常见命名）。 */
internal fun extractTmdbIdFromDirName(name: String): String? =
    TMDB_ID_DIR_REGEX.find(name)?.groupValues?.getOrNull(1)?.takeIf { it.isNotBlank() }

/** 从目录名中提取 4 位发行年份（1900..2099）。 */
internal fun extractYearFromDirName(name: String): String? =
    YEAR_IN_DIR_REGEX.findAll(name)
        .mapNotNull { it.groupValues.getOrNull(1) }
        .firstOrNull { it.toIntOrNull() in 1900..2099 }

/** 去除目录名中的年份与 `{tmdbid=...}` 等元信息标签，得到可精确比对的核心片名。 */
internal fun normalizeBdmvTitle(name: String): String =
    DIR_TAG_STRIP_REGEX.replace(name, " ")
        .replace(Regex("""\s+"""), " ")
        .trim()

/**
 * 严格匹配 BDMV 目录：
 * 1. 先排除明确 TMDB ID 冲突（或无 ID 命中时年份冲突）的候选；
 * 2. 优先级：精确来源路径 > 唯一完整 TMDB ID > 唯一精确文件夹名 > 唯一精确规范化片名；
 * 3. 存在多个无法消歧的候选时返回 `null`，绝不自动替换成其他影片。
 */
internal fun pickMatchingBdmvCandidate(
    candidates: List<BdmvDirCandidate>,
    folderHint: String,
    title: String,
    tmdbId: String?,
    year: String? = null,
    sourcePathHint: String? = null,
): String? {
    if (candidates.isEmpty()) return null
    val targetTmdb = tmdbId?.trim()?.takeIf { it.isNotBlank() }
    val targetYear = year?.trim()?.takeIf { it.length == 4 && it.all(Char::isDigit) }
    val cleanHint = folderHint.trim()
    val cleanTitleNorm = normalizeBdmvTitle(title)
    val normSourcePath = sourcePathHint?.trim()?.replace('\\', '/')?.trimEnd('/')
        ?.takeIf { it.contains('/') }

    fun candidateTmdb(c: BdmvDirCandidate): String? =
        extractTmdbIdFromDirName(c.name) ?: c.parentName?.let(::extractTmdbIdFromDirName)

    fun candidateYear(c: BdmvDirCandidate): String? =
        extractYearFromDirName(c.name) ?: c.parentName?.let(::extractYearFromDirName)

    // 1. 精确来源路径优先（排除 TMDB ID 明确冲突的异常条目）
    val nonConflicting = candidates.filter { c ->
        val cTmdb = candidateTmdb(c)
        targetTmdb == null || cTmdb == null || cTmdb == targetTmdb
    }
    if (nonConflicting.isEmpty()) return null

    if (normSourcePath != null) {
        val exactPathMatches = nonConflicting.filter { c ->
            val normCand = c.path.replace('\\', '/').trimEnd('/')
            normCand.equals(normSourcePath, ignoreCase = true) ||
                normSourcePath.startsWith("$normCand/", ignoreCase = true)
        }
        if (exactPathMatches.size == 1) return exactPathMatches.single().path
        if (exactPathMatches.size > 1) return null
    }

    // 2. 完整 TMDB ID 精确匹配
    if (targetTmdb != null) {
        val tmdbMatches = nonConflicting.filter { candidateTmdb(it) == targetTmdb }
        if (tmdbMatches.size == 1) return tmdbMatches.single().path
        if (tmdbMatches.size > 1) {
            val refined = tmdbMatches.filter {
                cleanHint.isNotBlank() && it.name.equals(cleanHint, ignoreCase = true)
            }
            return if (refined.size == 1) refined.single().path else null
        }
    }

    // 无 TMDB ID 直接命中时，排除明确年份冲突的候选。
    val yearCompatible = nonConflicting.filter { c ->
        val cYear = candidateYear(c)
        targetYear == null || cYear == null || cYear == targetYear
    }
    if (yearCompatible.isEmpty()) return null

    // 3. 精确目录名匹配（仅唯一命中时采用）
    if (cleanHint.isNotBlank()) {
        val hintMatches = yearCompatible.filter {
            it.name.equals(cleanHint, ignoreCase = true) ||
                it.parentName?.equals(cleanHint, ignoreCase = true) == true
        }
        if (hintMatches.size == 1) return hintMatches.single().path
        if (hintMatches.size > 1) return null
    }

    // 4. 精确规范化片名匹配（不做宽松子串命中，且仅唯一命中时采用）
    if (cleanTitleNorm.length >= 2) {
        val titleMatches = yearCompatible.filter { c ->
            normalizeBdmvTitle(c.name).equals(cleanTitleNorm, ignoreCase = true) ||
                c.parentName?.let { normalizeBdmvTitle(it).equals(cleanTitleNorm, ignoreCase = true) } == true
        }
        if (titleMatches.size == 1) return titleMatches.single().path
    }
    return null
}
