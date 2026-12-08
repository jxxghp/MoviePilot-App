package com.moviepilot.feature.library

import android.util.Base64
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * 本机 SMB → HTTP Range 播放桥：
 * - 只监听 127.0.0.1 的随机端口，路径携带一次性随机令牌，局域网其他设备无法访问；
 * - 只服务已保存的本机 SMB 源，按请求 Range 随机读取 SMB 文件；
 * - MPV 当前内核不带 smb://，统一通过该桥播放，后续 libbluray 也可复用。
 */
internal object LocalSmbHttpServer {
    private const val LOOPBACK = "127.0.0.1"

    private val token = UUID.randomUUID().toString().replace("-", "")

    @Volatile
    private var serverSocket: ServerSocket? = null

    @Volatile
    private var executor: ExecutorService? = null

    @Synchronized
    fun ensureStarted(): Int {
        serverSocket?.takeIf { !it.isClosed }?.let { return it.localPort }
        val socket = ServerSocket(0, 16, InetAddress.getByName(LOOPBACK))
        val pool = Executors.newCachedThreadPool()
        serverSocket = socket
        executor = pool
        Thread({
            while (!socket.isClosed) {
                val client = try {
                    socket.accept()
                } catch (_: IOException) {
                    break
                }
                pool.execute { handleClient(client) }
            }
        }, "local-smb-http-accept").apply {
            isDaemon = true
            start()
        }
        return socket.localPort
    }

    /** 为指定源与存储路径生成播放地址；文件名保留扩展名供播放器探测格式。 */
    fun urlFor(source: LocalSmbSource, path: String, fileName: String): String {
        val port = ensureStarted()
        val encodedPath = Base64.encodeToString(
            path.toByteArray(Charsets.UTF_8),
            Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
        )
        val safeName = fileName.ifBlank { path.trimEnd('/').substringAfterLast('/') }
            .replace(Regex("[\\\\/:*?\"<>|]"), "_")
        val encodedName = java.net.URLEncoder.encode(safeName, "UTF-8").replace("+", "%20")
        return "http://$LOOPBACK:$port/s/$token/${source.id}/$encodedPath/$encodedName"
    }

    /** 为 ISO 镜像内的字节区间生成播放地址：offset/length 是镜像内的绝对范围。 */
    fun isoUrlFor(
        source: LocalSmbSource,
        isoPath: String,
        offset: Long,
        length: Long,
        fileName: String,
    ): String {
        val port = ensureStarted()
        val encodedPath = Base64.encodeToString(
            isoPath.toByteArray(Charsets.UTF_8),
            Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
        )
        val safeName = fileName.ifBlank { isoPath.substringAfterLast('/') }
            .replace(Regex("[\\\\/:*?\"<>|]"), "_")
        val encodedName = java.net.URLEncoder.encode(safeName, "UTF-8").replace("+", "%20")
        return "http://$LOOPBACK:$port/i/$token/${source.id}/$encodedPath/$offset/$length/$encodedName"
    }

    @Synchronized
    fun stop() {
        runCatching { serverSocket?.close() }
        serverSocket = null
        runCatching { executor?.shutdownNow() }
        executor = null
    }

    private fun handleClient(client: Socket) {
        client.use { socket ->
            runCatching {
                socket.soTimeout = 30_000
                val input = BufferedInputStream(socket.getInputStream())
                val output = BufferedOutputStream(socket.getOutputStream())
                val requestLine = readAsciiLine(input) ?: return@runCatching
                val parts = requestLine.split(' ').filter { it.isNotBlank() }
                if (parts.size < 2) return@runCatching
                val method = parts[0].uppercase()
                val target = parts[1].substringBefore('?')
                var rangeHeader: String? = null
                while (true) {
                    val line = readAsciiLine(input) ?: break
                    if (line.isEmpty()) break
                    if (line.startsWith("Range:", ignoreCase = true)) {
                        rangeHeader = line.substringAfter(':').trim()
                    }
                }
                val segments = target.split('/').filter { it.isNotBlank() }
                val isIsoRoute = segments.size >= 6 && segments[0] == "i" && segments[1] == token
                if (!isIsoRoute && (segments.size < 4 || segments[0] != "s" || segments[1] != token)) {
                    writeEmptyResponse(output, 404, "Not Found")
                    return@runCatching
                }
                val source = LocalSmbRuntime.sourceById(segments[2])
                if (source == null) {
                    writeEmptyResponse(output, 404, "NAS Not Found")
                    return@runCatching
                }
                val filePath = runCatching {
                    String(
                        Base64.decode(
                            segments[3],
                            Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
                        ),
                        Charsets.UTF_8,
                    )
                }.getOrNull()
                if (filePath.isNullOrBlank()) {
                    writeEmptyResponse(output, 400, "Bad Request")
                    return@runCatching
                }
                val baseOffset = if (isIsoRoute) segments[4].toLongOrNull() ?: -1L else 0L
                val isoLength = if (isIsoRoute) segments[5].toLongOrNull() ?: -1L else -1L
                if (isIsoRoute && (baseOffset < 0L || isoLength <= 0L)) {
                    writeEmptyResponse(output, 400, "Bad Request")
                    return@runCatching
                }
                val displayName = segments.getOrNull(if (isIsoRoute) 6 else 4)
                    ?.let { runCatching { URLDecoder.decode(it, "UTF-8") }.getOrNull() }
                    ?: filePath.substringAfterLast('/')
                val randomAccess = LocalSmbRuntime.openRandomAccess(source, filePath)
                try {
                    val total = if (isIsoRoute) isoLength else randomAccess.length()
                    if (total <= 0L) {
                        writeEmptyResponse(output, 404, "Empty File")
                        return@runCatching
                    }
                    val range = parseRange(rangeHeader, total)
                    if (range == null) {
                        val header = buildString {
                            append("HTTP/1.1 416 Range Not Satisfiable\r\n")
                            append("Content-Range: bytes */$total\r\n")
                            append("Content-Length: 0\r\n")
                            append("Connection: close\r\n")
                            append("\r\n")
                        }
                        output.write(header.toByteArray(Charsets.US_ASCII))
                        output.flush()
                        return@runCatching
                    }
                    val start = range.first
                    val end = range.second
                    val length = end - start + 1
                    val status = if (rangeHeader.isNullOrBlank()) "200 OK" else "206 Partial Content"
                    val headers = buildString {
                        append("HTTP/1.1 $status\r\n")
                        append("Content-Type: ${contentType(displayName)}\r\n")
                        append("Content-Length: $length\r\n")
                        append("Accept-Ranges: bytes\r\n")
                        append("Cache-Control: no-store\r\n")
                        if (!rangeHeader.isNullOrBlank()) {
                            append("Content-Range: bytes $start-$end/$total\r\n")
                        }
                        append("Connection: close\r\n")
                        append("\r\n")
                    }
                    output.write(headers.toByteArray(Charsets.US_ASCII))
                    output.flush()
                    if (method == "HEAD") return@runCatching
                    randomAccess.seek(baseOffset + start)
                    val buffer = ByteArray(256 * 1024)
                    var remaining = length
                    while (remaining > 0L) {
                        val read = randomAccess.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                        remaining -= read
                    }
                    output.flush()
                } finally {
                    runCatching { randomAccess.close() }
                }
            }.onFailure {
                // 播放器主动断开、切换线路或源被删除时都会出现普通 IO 异常，不记录敏感信息。
            }
        }
    }

    private fun parseRange(header: String?, total: Long): Pair<Long, Long>? {
        if (header.isNullOrBlank()) return 0L to (total - 1)
        val value = header.substringAfter("bytes=", "").trim()
        if (value.isEmpty()) return null
        val firstPart = value.substringBefore(',').trim()
        val startText = firstPart.substringBefore('-').trim()
        val endText = firstPart.substringAfter('-', "").trim()
        return if (startText.isEmpty()) {
            val suffix = endText.toLongOrNull() ?: return null
            if (suffix <= 0L) return null
            val start = (total - suffix).coerceAtLeast(0L)
            start to (total - 1)
        } else {
            val start = startText.toLongOrNull() ?: return null
            val end = endText.toLongOrNull() ?: (total - 1)
            if (start < 0L || start >= total) return null
            val safeEnd = end.coerceAtMost(total - 1)
            if (safeEnd < start) return null
            start to safeEnd
        }
    }

    private fun contentType(fileName: String): String = when (fileName.substringAfterLast('.', "").lowercase()) {
        "m2ts", "mts", "ts" -> "video/mp2t"
        "mkv" -> "video/x-matroska"
        "mp4", "m4v" -> "video/mp4"
        "mov" -> "video/quicktime"
        "avi" -> "video/x-msvideo"
        "webm" -> "video/webm"
        "mp3" -> "audio/mpeg"
        "flac" -> "audio/flac"
        "m4a", "aac" -> "audio/mp4"
        "wav" -> "audio/wav"
        "ogg" -> "audio/ogg"
        "srt" -> "application/x-subrip"
        "ass", "ssa" -> "text/x-ssa"
        "vtt" -> "text/vtt"
        "smi" -> "application/smil"
        "sup" -> "application/octet-stream"
        else -> "application/octet-stream"
    }

    private fun writeEmptyResponse(output: BufferedOutputStream, code: Int, message: String) {
        val body = message.toByteArray(Charsets.UTF_8)
        val header = buildString {
            append("HTTP/1.1 $code $message\r\n")
            append("Content-Type: text/plain; charset=utf-8\r\n")
            append("Content-Length: ${body.size}\r\n")
            append("Connection: close\r\n")
            append("\r\n")
        }
        output.write(header.toByteArray(Charsets.US_ASCII))
        output.write(body)
        output.flush()
    }

    private fun readAsciiLine(input: InputStream): String? {
        val builder = StringBuilder()
        while (true) {
            val value = input.read()
            if (value < 0) return if (builder.isEmpty()) null else builder.toString()
            if (value == '\n'.code) return builder.toString()
            if (value != '\r'.code) builder.append(value.toChar())
            if (builder.length > 8192) return null
        }
    }
}
