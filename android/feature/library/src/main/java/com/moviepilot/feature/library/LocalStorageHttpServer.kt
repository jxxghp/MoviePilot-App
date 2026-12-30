package com.moviepilot.feature.library

import android.util.Base64
import com.moviepilot.rustbridge.DirectHttp
import com.moviepilot.rustbridge.MoviePilotRepository
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.URLDecoder
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import org.json.JSONObject

/**
 * 把 MoviePilot 的存储下载接口包装成本机 HTTP Range 服务。
 *
 * MP 本地存储里的 ISO 镜像无法直接交给播放器，播放器只接受一个 HTTP 地址；
 * 这里按「镜像内区间」转发 Range 请求，播放器只看到普通视频流。
 */
internal object LocalStorageHttpServer {
    private const val LOOPBACK = "127.0.0.1"

    private val token = UUID.randomUUID().toString().replace("-", "")

    @Volatile
    private var serverSocket: ServerSocket? = null

    @Volatile
    private var executor: ExecutorService? = null

    @Volatile
    private var repository: MoviePilotRepository? = null

    @Volatile
    private var downloadUrl: String? = null

    @Volatile
    private var requestHeaders: Map<String, String> = emptyMap()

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
        }, "local-storage-http-accept").apply {
            isDaemon = true
            start()
        }
        return socket.localPort
    }

    /** 生成 ISO 镜像内区间的播放地址；[offset]/[length] 为镜像内绝对范围。 */
    fun urlFor(
        repo: MoviePilotRepository,
        storage: String,
        path: String,
        offset: Long,
        length: Long,
        fileName: String,
    ): String? {
        val url = repo.storageDownloadUrl() ?: return null
        repository = repo
        downloadUrl = url
        requestHeaders = repo.buildPlaybackHeaders(url)
        val port = ensureStarted()
        val encodedStorage = encode(storage)
        val encodedPath = encode(path)
        val safeName = fileName.ifBlank { path.substringAfterLast('/') }
            .replace(Regex("[\\\\/:*?\"<>|]"), "_")
        val encodedName = java.net.URLEncoder.encode(safeName, "UTF-8").replace("+", "%20")
        return "http://$LOOPBACK:$port/m/$token/$encodedStorage/$encodedPath/$offset/$length/$encodedName"
    }

    @Synchronized
    fun stop() {
        runCatching { serverSocket?.close() }
        serverSocket = null
        runCatching { executor?.shutdownNow() }
        executor = null
    }

    private fun encode(value: String): String = Base64.encodeToString(
        value.toByteArray(Charsets.UTF_8),
        Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
    )

    private fun handleClient(client: java.net.Socket) {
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
                if (segments.size < 7 || segments[0] != "m" || segments[1] != token) {
                    writeEmptyResponse(output, 404, "Not Found")
                    return@runCatching
                }
                val storage = decode(segments[2])
                val path = decode(segments[3])
                val baseOffset = segments[4].toLongOrNull() ?: -1L
                val virtualLength = segments[5].toLongOrNull() ?: -1L
                val repo = repository
                val remoteUrl = downloadUrl
                if (storage == null || path == null || baseOffset < 0L || virtualLength <= 0L ||
                    repo == null || remoteUrl.isNullOrBlank()
                ) {
                    writeEmptyResponse(output, 400, "Bad Request")
                    return@runCatching
                }
                val displayName = segments.getOrNull(6)
                    ?.let { runCatching { URLDecoder.decode(it, "UTF-8") }.getOrNull() }
                    ?: path.substringAfterLast('/')
                val range = parseRange(rangeHeader, virtualLength)
                if (range == null) {
                    val header = buildString {
                        append("HTTP/1.1 416 Range Not Satisfiable\r\n")
                        append("Content-Range: bytes */$virtualLength\r\n")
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
                streamRange(
                    output = output,
                    remoteUrl = remoteUrl,
                    headers = requestHeaders,
                    storage = storage,
                    path = path,
                    name = displayName,
                    absoluteStart = baseOffset + start,
                    absoluteEnd = baseOffset + end,
                    virtualStart = start,
                    virtualEnd = end,
                    virtualTotal = virtualLength,
                    totalLength = length,
                    method = method,
                )
            }.onFailure {
                // 播放器切换线路或主动断开时会产生普通 IO 异常，不记录敏感信息。
            }
        }
    }

    private fun streamRange(
        output: BufferedOutputStream,
        remoteUrl: String,
        headers: Map<String, String>,
        storage: String,
        path: String,
        name: String,
        absoluteStart: Long,
        absoluteEnd: Long,
        virtualStart: Long,
        virtualEnd: Long,
        virtualTotal: Long,
        totalLength: Long,
        method: String,
    ) {
        val payload = JSONObject().apply {
            put("storage", storage)
            put("type", "file")
            put("path", path)
            put("name", name)
            put("extension", name.substringAfterLast('.', ""))
        }.toString()
        val connection = DirectHttp.openConnection(remoteUrl).apply {
            requestMethod = "POST"
            doOutput = true
            connectTimeout = 15_000
            readTimeout = 30_000
            setRequestProperty("Content-Type", "application/json; charset=utf-8")
            headers.forEach { (key, value) -> runCatching { setRequestProperty(key, value) } }
            setRequestProperty("Range", "bytes=$absoluteStart-$absoluteEnd")
        }
        try {
            connection.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }
            val code = connection.responseCode
            if (code != HttpURLConnection.HTTP_PARTIAL && code != HttpURLConnection.HTTP_OK) {
                writeEmptyResponse(output, 502, "Upstream $code")
                return
            }
            val header = buildString {
                append("HTTP/1.1 206 Partial Content\r\n")
                append("Content-Type: video/mp2t\r\n")
                append("Content-Length: $totalLength\r\n")
                append("Accept-Ranges: bytes\r\n")
                append("Content-Range: bytes $virtualStart-$virtualEnd/$virtualTotal\r\n")
                append("Connection: close\r\n")
                append("\r\n")
            }
            output.write(header.toByteArray(Charsets.US_ASCII))
            output.flush()
            if (method == "HEAD") return
            val buffer = ByteArray(256 * 1024)
            connection.inputStream.use { stream ->
                var remaining = totalLength
                while (remaining > 0L) {
                    val read = stream.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
                    if (read <= 0) break
                    output.write(buffer, 0, read)
                    remaining -= read
                }
            }
            output.flush()
        } finally {
            runCatching { connection.disconnect() }
        }
    }

    private fun parseRange(header: String?, total: Long): Pair<Long, Long>? {
        if (total <= 0L) return null
        if (header.isNullOrBlank()) return 0L to (total - 1)
        val spec = header.substringAfter("bytes=", "").substringBefore(',')
        val parts = spec.split('-')
        val start = parts.getOrNull(0)?.trim()?.toLongOrNull()
        val end = parts.getOrNull(1)?.trim()?.toLongOrNull()
        return when {
            start != null && end != null -> {
                if (start > end || start >= total) null
                else start to end.coerceAtMost(total - 1)
            }
            start != null -> {
                if (start >= total) null else start to (total - 1)
            }
            end != null -> {
                val from = (total - end).coerceAtLeast(0L)
                from to (total - 1)
            }
            else -> null
        }
    }

    private fun decode(value: String): String? = runCatching {
        String(
            Base64.decode(value, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING),
            Charsets.UTF_8,
        )
    }.getOrNull()

    private fun readAsciiLine(input: BufferedInputStream): String? {
        val builder = StringBuilder()
        while (true) {
            val ch = input.read()
            if (ch < 0) return if (builder.isEmpty()) null else builder.toString()
            if (ch == '\n'.code) break
            if (ch != '\r'.code) builder.append(ch.toChar())
        }
        return builder.toString()
    }

    private fun writeEmptyResponse(output: BufferedOutputStream, code: Int, message: String) {
        val body = message.toByteArray(Charsets.UTF_8)
        val header = "HTTP/1.1 $code $message\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n"
        output.write(header.toByteArray(Charsets.US_ASCII))
        output.write(body)
        output.flush()
    }
}
