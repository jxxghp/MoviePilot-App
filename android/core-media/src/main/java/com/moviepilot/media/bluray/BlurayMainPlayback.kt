package com.moviepilot.media.bluray

import com.moviepilot.media.engine.LoopbackAuthProxy
import com.moviepilot.rustbridge.DirectHttp
import com.moviepilot.rustbridge.PlaybackChapterDto
import java.io.Closeable
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.EmptyCoroutineContext
import kotlinx.coroutines.Dispatchers
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import okio.Source
import okio.Timeout
import okio.buffer

/** 将单个未裁切 M2TS 剪辑在 ISO 镜像内的物理区段直接映射为连续字节流，绕过 6KB JNI 往返。 */
internal class DirectIsoExtentReader(
    private val reader: IsoImageReader,
    extents: List<Pair<Long, Long>>,
) {
    private data class Segment(val logicalStart: Long, val isoStart: Long, val length: Long)

    private val segments: List<Segment>
    val totalLength: Long

    init {
        var cursor = 0L
        segments = extents.map { (isoOffset, len) ->
            Segment(cursor, isoOffset, len).also { cursor += len }
        }
        totalLength = cursor
    }

    /** 按逻辑偏移读取一段数据，支持跨物理区段边界拷贝。 */
    fun read(position: Long, buffer: ByteArray, length: Int): Int {
        if (position < 0L || position >= totalLength || length <= 0) return -1
        val wanted = minOf(length.toLong(), totalLength - position).toInt()
        var copied = 0
        while (copied < wanted) {
            val pos = position + copied
            val seg = findSegment(pos) ?: return -1
            val rel = pos - seg.logicalStart
            val take = minOf((wanted - copied).toLong(), seg.length - rel).toInt()
            val chunk = if (copied == 0) {
                reader.readAt(seg.isoStart + rel, buffer, take)
            } else {
                val tmp = ByteArray(take)
                val got = reader.readAt(seg.isoStart + rel, tmp, take)
                if (got > 0) tmp.copyInto(buffer, copied, 0, got)
                got
            }
            if (chunk <= 0) return if (copied > 0) copied else -1
            copied += chunk
        }
        return copied
    }

    /** 二分定位包含逻辑偏移 `pos` 的物理区段。 */
    private fun findSegment(pos: Long): Segment? {
        var lo = 0
        var hi = segments.lastIndex
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            val seg = segments[mid]
            when {
                pos < seg.logicalStart -> hi = mid - 1
                pos >= seg.logicalStart + seg.length -> lo = mid + 1
                else -> return seg
            }
        }
        return null
    }
}

/** 一次正片播放所持有的 VFS、光盘解析器与本机播放地址。 */
class BlurayMainPlayback private constructor(
    private val vfs: BlurayVfs,
    private val handle: Long,
    val playlist: Int,
    val mainPlaylist: Int,
    val durationMs: Long,
    val chapters: List<PlaybackChapterDto>,
    private val size: Long,
    private val directExtentReader: DirectIsoExtentReader? = null,
    /** 来自选中 MPLS STN 表的内嵌音轨展示标签（含语言、编码与声道）。 */
    val audioTrackLabels: List<String> = emptyList(),
    /** 来自选中 MPLS STN 表的内嵌 PGS 字幕展示标签（含语言与格式）。 */
    val subtitleTrackLabels: List<String> = emptyList(),
) : Closeable {
    /** 仅远程 ISO 持有原有鉴权来源，用户进入菜单时再创建独立读取器。 */
    internal var menuSource: RemoteDiscSource? = null
    private val closed = AtomicBoolean(false)
    private val discLock = Any()
    private val audioJoins = Ac3Joins(BlurayNative.audioJoins(handle, playlist), size)
    private val client = DirectHttp.newBuilder().addInterceptor { respond(it.request()) }.build()
    private val proxy = LoopbackAuthProxy(client, "http://127.0.0.1/disc")
    val url: String get() = proxy.streamUrl

    /** 分批获取盘内候选标题，锁内一次只查一个条目，避免长时间阻塞影片读取。 */
    internal suspend fun titles(): List<Pair<Int, Long>> = kotlinx.coroutines.withContext(Dispatchers.IO) {
        val count = synchronized(discLock) {
            if (closed.get()) 0 else BlurayNative.titleCount(handle).coerceIn(0, 512)
        }
        (0 until count).mapNotNull { index ->
            kotlinx.coroutines.yield()
            synchronized(discLock) {
                if (closed.get()) return@withContext emptyList()
                val id = BlurayNative.titlePlaylist(handle, index)
                val duration = BlurayNative.titleDurationMs(handle, index)
                if (id in 0..99999 && duration > 0) id to duration else null
            }
        }.distinctBy { it.first }.sortedByDescending { it.second }
    }

    /** 终止本地流连接，在后台等正在执行的光盘读取结束后回收光盘。 */
    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        menuSource = null
        proxy.close()
        Dispatchers.IO.dispatch(EmptyCoroutineContext) {
            synchronized(discLock) {
                try {
                    BlurayNative.close(handle)
                } finally {
                    vfs.close()
                }
            }
        }
    }

    /** OkHttp 在进程内从光盘供流，供现有环回服务器按 GET、HEAD 和 Range 原样转发。 */
    private fun respond(request: Request): Response {
        val rangeHeader = request.header("Range")
        val range = if (rangeHeader == null) 0L until size else discByteRange(rangeHeader, size)
        val response = Response.Builder().request(request).protocol(Protocol.HTTP_1_1)
            .header("Accept-Ranges", "bytes")
        if (range == null) {
            return response.code(416).message("Range Not Satisfiable")
                .header("Content-Range", "bytes */$size").header("Content-Length", "0")
                .body(ByteArray(0).toResponseBody()).build()
        }
        val length = range.last - range.first + 1
        if (rangeHeader != null) response.header("Content-Range", "bytes ${range.first}-${range.last}/$size")
        return response.code(if (rangeHeader == null) 200 else 206)
            .message(if (rangeHeader == null) "OK" else "Partial Content")
            .header("Content-Type", "video/mp2t").header("Content-Length", length.toString())
            .body(if (request.method == "HEAD") ByteArray(0).toResponseBody() else body(range.first, length))
            .build()
    }

    /** 分块读取连续的列表字节，单片段 ISO 优先直读物理区段，多片段无缝分支回落至 libbluray。 */
    private fun body(start: Long, length: Long): ResponseBody = object : ResponseBody() {
        private val content = object : Source {
            private var position = start
            private val endExclusive = start + length
            private val buffer = ByteArray(512 * 1024)

            /** 在已声明区间内读取，盘内片段失败时停止响应。 */
            override fun read(sink: Buffer, byteCount: Long): Long {
                if (byteCount == 0L) return 0L
                if (position >= endExclusive) return -1L
                val requested = minOf(byteCount, endExclusive - position, buffer.size.toLong()).toInt()
                val direct = directExtentReader
                val count = if (direct != null) {
                    if (closed.get()) throw IOException("disc stream closed")
                    direct.read(position, buffer, requested)
                } else {
                    synchronized(discLock) {
                        if (closed.get()) throw IOException("disc stream closed")
                        audioJoins.read(handle, position, buffer, requested)
                    }
                }
                if (count !in 1..requested) throw IOException("could not read Blu-ray playlist")
                sink.write(buffer, 0, count)
                position += count
                return count.toLong()
            }

            override fun timeout(): Timeout = Timeout.NONE
            override fun close() {}
        }.buffer()

        override fun contentType() = "video/mp2t".toMediaType()
        override fun contentLength(): Long = length
        override fun source() = content
    }

    companion object {
        /** 在 IO 线程打开同一授权来源，失败时回收所有已取得的资源。 */
        fun open(vfs: BlurayVfs, playlist: Int? = null): BlurayMainPlayback? {
            var handle = 0L
            var adopted = false
            try {
                if (playlist != null && playlist !in 0..99999) return null
                if (!BlurayNative.available) return null
                vfs.prefetchSmallFiles("BDMV/PLAYLIST")
                vfs.prefetchSmallFiles("BDMV/CLIPINF")
                handle = BlurayNative.create(vfs, BlurayCallback({ _, _, _, _ -> }, { _, _ -> }, {}))
                if (handle == 0L || !BlurayNative.open(handle)) return null
                val selected = BlurayNative.selectMainPlaylist(handle, playlist) ?: return null
                val title = parseSelectedTitle(selected, playlist) ?: return null
                val mplsName = "%05d.mpls".format(title.playlist)
                val parsedPlaylist: BlurayPlaylist? = runCatching {
                    val mplsBytes = readSmallVfsFile(vfs, "BDMV/PLAYLIST/$mplsName")
                        ?: readSmallVfsFile(vfs, "BDMV/PLAYLIST/${mplsName.uppercase()}")
                    mplsBytes?.let { BlurayPlaylistParser.parse(mplsName, it) }
                }.getOrNull()
                val direct = resolveDirectIsoReader(vfs, handle, title, parsedPlaylist)
                val rep = parsedPlaylist?.longestPlayitem
                return BlurayMainPlayback(
                    vfs = vfs,
                    handle = handle,
                    playlist = title.playlist,
                    mainPlaylist = title.mainPlaylist,
                    durationMs = title.durationMs,
                    chapters = title.chapters,
                    size = title.size,
                    directExtentReader = direct,
                    audioTrackLabels = rep?.audioTracks?.map { it.displayLabel }.orEmpty(),
                    subtitleTrackLabels = rep?.subtitleTracks?.map { it.displayLabel }.orEmpty(),
                ).also { adopted = true }
            } finally {
                if (!adopted) {
                    try {
                        if (handle != 0L) BlurayNative.close(handle)
                    } finally {
                        vfs.close()
                    }
                }
            }
        }

        /** 读取单个小型光盘元数据文件（如 MPLS），统一支持 ISO 与网络 VFS。 */
        private fun readSmallVfsFile(vfs: BlurayVfs, path: String, maxBytes: Int = 512 * 1024): ByteArray? {
            if (vfs is IsoBlurayVfs) return vfs.readAll(path)
            val fh = vfs.openFile(path)
            if (fh == 0L) return null
            return try {
                val out = java.io.ByteArrayOutputStream()
                val buf = ByteArray(16 * 1024)
                while (out.size() < maxBytes) {
                    val n = vfs.readFile(fh, buf, minOf(buf.size, maxBytes - out.size()))
                    if (n <= 0) break
                    out.write(buf, 0, n)
                }
                out.toByteArray().takeIf { it.isNotEmpty() }
            } finally {
                vfs.closeFile(fh)
            }
        }

        /** 单片段、无多角度且与 M2TS 字节长度完全一致的 ISO 启用物理区段直读，消除高频 JNI 往返。 */
        private fun resolveDirectIsoReader(
            vfs: BlurayVfs,
            handle: Long,
            title: SelectedDiscTitle,
            parsed: BlurayPlaylist?,
        ): DirectIsoExtentReader? {
            if (vfs !is IsoBlurayVfs || parsed == null) return null
            if (!Ac3Joins(BlurayNative.audioJoins(handle, title.playlist), title.size).isEmpty) return null
            val single = parsed.playitems.singleOrNull() ?: return null
            if (single.angleCount != 1) return null
            val extents = vfs.fileExtents("BDMV/STREAM/${single.clipName}.m2ts")
                ?: vfs.fileExtents("BDMV/STREAM/${single.clipName}.M2TS")
                ?: return null
            val direct = DirectIsoExtentReader(vfs.isoReader, extents)
            if (direct.totalLength != title.size) return null
            android.util.Log.i(
                "BlurayMainPlayback",
                "direct ISO extent fast-path enabled: playlist=${title.playlist} clip=${single.clipName} extents=${extents.size} size=${title.size}",
            )
            return direct
        }
    }
}

/** 解析播放器请求的单段字节范围，支持省略边界和读取文件尾部。 */
internal fun discByteRange(value: String, size: Long): LongRange? {
    if (size <= 0 || !value.startsWith("bytes=")) return null
    val bounds = value.removePrefix("bytes=").split('-', limit = 2)
    if (bounds.size != 2) return null
    val (first, last) = bounds
    if (first.any { it !in '0'..'9' } || last.any { it !in '0'..'9' }) return null
    if (first.isEmpty()) {
        val suffix = last.toLongOrNull()?.takeIf { it > 0 } ?: return null
        return (size - suffix).coerceAtLeast(0) until size
    }
    val start = first.toLongOrNull()?.takeIf { it in 0 until size } ?: return null
    val end = if (last.isEmpty()) size - 1 else last.toLongOrNull()?.coerceAtMost(size - 1) ?: return null
    return if (end >= start) start..end else null
}

/** JNI 交付的完整标题，章节相对于列表起点。 */
internal data class SelectedDiscTitle(
    val playlist: Int,
    val mainPlaylist: Int,
    val durationMs: Long,
    val size: Long,
    val chapters: List<PlaybackChapterDto>,
)

/** 约束原生返回的标题编号和时间轴，点播失败时禁止静默跳到另一剪辑。 */
internal fun parseSelectedTitle(values: LongArray, requested: Int?): SelectedDiscTitle? {
    if (values.size < 4 || values[0] !in 0L..99999L || values[3] !in -1L..99999L) return null
    val id = values[0].toInt()
    if (requested != null && requested != id) return null
    val duration = values[1]
    if (duration <= 0L || values[2] <= 0L) return null
    val chapters = values.drop(4).filter { it in 0 until duration }.distinct().sorted()
        .map { PlaybackChapterDto(startMs = it) }
    return SelectedDiscTitle(id, values[3].toInt(), duration, values[2], chapters)
}
