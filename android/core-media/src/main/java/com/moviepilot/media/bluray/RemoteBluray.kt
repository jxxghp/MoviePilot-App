package com.moviepilot.media.bluray

import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.PlaybackHttpDataSource
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request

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

/** 用已有的同源鉴权策略按需读取远端镜像，最多缓存八个最近使用的区间，严禁整盘下载。 */
internal class HttpIsoReader(private val client: OkHttpClient, private val url: String) : IsoImageReader {
    override var sizeBytes: Long = 0
        private set
    /** UDF 元数据与视频数据交替读取，避免单个窗口不断被另一类数据挤出。 */
    private data class Window(val offset: Long, val bytes: ByteArray)
    private val windows = ArrayDeque<Window>()
    /** 仅菜单初始化期间限制跨多个区间的总等待时间，正常播放不设总时限。 */
    var openingDeadlineNs: Long? = null

    /** 读取初始描述符，确认真实长度及 Range 语义。 */
    fun probe(): Boolean = fetch(0, 65536) && hasUdfVolume(windows.first().bytes)

    /** 拒绝伪 206、错位、截断或换盘后的数据。 */
    private fun fetch(offset: Long, count: Int): Boolean {
        val end = if (sizeBytes == 0L) count - 1L else offset + minOf(count.toLong(), sizeBytes - offset) - 1
        val request = Request.Builder().url(url).header("Range", "bytes=$offset-$end")
            .header("Accept-Encoding", "identity").build()
        return try {
            val call = client.newCall(request)
            openingDeadlineNs?.let { deadline ->
                if (deadline - System.nanoTime() <= 0) return false
                call.timeout().deadlineNanoTime(deadline)
            }
            call.execute().use { response ->
                if (response.code != 206) return false
                val range = response.header("Content-Range").orEmpty()
                val size = range.substringAfterLast('/').toLongOrNull() ?: return false
                if (size <= offset || (sizeBytes != 0L && size != sizeBytes)) return false
                val last = minOf(end, size - 1)
                if (!range.equals("bytes $offset-$last/$size", ignoreCase = true)) return false
                val data = response.body?.source()?.readByteArray(last - offset + 1) ?: return false
                if (windows.size == 8) windows.removeLast()
                windows.addFirst(Window(offset, data))
                sizeBytes = size
                true
            }
        } catch (_: IOException) {
            false
        }
    }

    /** JNI 可能一次跨越多个窗口，按实际剩余长度拷贝。 */
    @Synchronized
    override fun readAt(offset: Long, buffer: ByteArray, size: Int): Int {
        if (offset !in 0 until sizeBytes || size !in 1..buffer.size) return -1
        val wanted = minOf(sizeBytes - offset, size.toLong()).toInt()
        var copied = 0
        while (copied < wanted) {
            val pos = offset + copied
            val cached = windows.indexOfFirst { pos in it.offset until it.offset + it.bytes.size }
            if (cached < 0) {
                val chunk = if (size <= 4096) 65536 else 1024 * 1024
                if (!fetch(pos, chunk)) return -1
            } else if (cached > 0) {
                windows.addFirst(windows.removeAt(cached))
            }
            val window = windows.first()
            val index = (pos - window.offset).toInt()
            val count = minOf(wanted - copied, window.bytes.size - index)
            window.bytes.copyInto(buffer, copied, index, index + count)
            copied += count
        }
        return copied
    }

    /** 连接由 OkHttp 池托管，每个响应在读取窗口后即关闭。 */
    override fun close() { windows.clear() }
}

/** 仅在内播入口把镜像替换成正片，保持原有媒体身份、播放进度与外部字幕。 */
suspend fun MediaPlaybackRequest.resolveRemoteDisc(): MediaPlaybackRequest? {
    if (isAudio || isBlurayDisc || blurayMainPlayback != null || url.toHttpUrlOrNull() == null) return this
    if (discPlaylist != null && discPlaylist !in 0..99999) return null
    val routes = buildList {
        add(url to streamHeaders)
        fallbackRoutes.forEach { add(it.url to it.headers) }
        proxyFallbackUrl?.let { add(it to emptyMap()) }
    }.distinctBy { it.first }.filter { it.first.toHttpUrlOrNull() != null }
    val isIso = discPlaylist != null || isoHint || discExtension(fileName) == "iso" || routes.any { discExtension(it.first) == "iso" }
    val probe = probeDisc || discExtension(fileName) == "strm" || activeRouteKind == "strm_direct"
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
        resumePositionMs = if (main) resumePositionMs else 0L,
        initialPositionMsOverride = if (main) initialPositionMsOverride else 0L,
        playSessionId = playSessionId.takeIf { main },
        danmakuEnabled = main && danmakuEnabled,
    )
}
