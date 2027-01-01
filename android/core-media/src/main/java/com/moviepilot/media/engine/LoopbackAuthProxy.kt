package com.moviepilot.media.engine

import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Response
import okio.ByteString.Companion.encodeUtf8
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.SecureRandom
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

/**
 * 面向内播与外部播放器的单会话令牌本地环回代理（仅绑定 `127.0.0.1:0`）：
 * 1. 复用 `PlaybackHttpDataSource.createOkHttpClient` 的全部安全策略（自签名 TLS、同源 Cookie/Bearer 隔离、跨源 302 令牌剥离）；
 * 2. 强制要求路径携带 128-bit 随机一次性会话令牌，拒绝任何非法路径或外部网络访问；
 * 3. 主媒体流支持 HTTP `GET` / `HEAD` 与 `Range` 字节区间请求，`/aux/` 辅助通道剥离 `Range` 并放宽读取超时以兼容实时字体子集化字幕；
 * 4. 仅在上游真实支持字节区间或返回 `206` 时回写 `Accept-Ranges`，销毁时立即断开所有上游连接。
 */
class LoopbackAuthProxy(
    private val okHttpClient: OkHttpClient,
    initialTargetUrl: String,
    private val streamHeadersRef: AtomicReference<Pair<String, Map<String, String>>>? = null,
    mainPlaylist: Boolean = false,
) : Closeable {

    private val sessionToken: String = generateRandomHexToken()
    private val targetUrlRef = AtomicReference(initialTargetUrl)
    private val playlistTarget = initialTargetUrl.takeIf { mainPlaylist }?.toHttpUrlOrNull()
    // 完整 URL 和本机路径双向索引在同一把锁下更新，保留最近使用的分片和子清单。
    private val hlsRoutes = LinkedHashMap<String, String>(64, 0.75f, true)
    private val hlsPaths = HashMap<String, String>()
    private val extraRoutes = ConcurrentHashMap<String, String>()
    private val closed = AtomicBoolean(false)
    private val activeCalls = CopyOnWriteArraySet<Call>()
    private val activeSockets = CopyOnWriteArraySet<Socket>()
    private val lastActivityNanos = AtomicLong(System.nanoTime())
    private val serverSocket = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))

    /** 面向 `/aux/` 外挂字幕辅助通道的慢速读取客户端，共享主连接池与鉴权拦截器并放宽超时至 90 秒。 */
    private val auxHttpClient: OkHttpClient by lazy {
        okHttpClient.newBuilder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(90, TimeUnit.SECONDS)
            .build()
    }
    private val acceptExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "mp-loopback-accept").apply { isDaemon = true }
    }
    private val workerExecutor = Executors.newCachedThreadPool { r ->
        Thread(r, "mp-loopback-worker").apply { isDaemon = true }
    }

    /** 监听的本机环回随机端口。 */
    val port: Int
        get() = serverSocket.localPort

    /** 供播放器加载的主流本机环回地址（含单会话随机令牌，绝不暴露实例主凭据）。 */
    val streamUrl: String
        get() = "http://127.0.0.1:$port/$sessionToken/stream" +
            if (isPlaylist(targetUrlRef.get().toHttpUrlOrNull())) ".m3u8" else ""

    init {
        acceptExecutor.execute { acceptLoop() }
    }

    /** 热更新主媒体目标地址（例如直连失败降级回代理流时，无需重建环回端口）。 */
    fun updatePrimaryTarget(url: String, headers: Map<String, String> = emptyMap()) {
        synchronized(hlsRoutes) {
            hlsRoutes.clear()
            hlsPaths.clear()
        }
        targetUrlRef.set(url)
        streamHeadersRef?.set(url to headers)
    }

    /** 为外挂字幕注册独立的本机环回访问地址，沿用同一受控 OkHttp 鉴权通道。 */
    fun registerAuxiliaryTarget(key: String, remoteUrl: String): String {
        val safeKey = key.replace(Regex("[^A-Za-z0-9._-]"), "_").ifBlank { "sub" }
        extraRoutes[safeKey] = remoteUrl
        return "http://127.0.0.1:$port/$sessionToken/aux/$safeKey"
    }

    /** 使用单调时间判定无有效请求的空闲窗口，长时间持续取流不会被误回收。 */
    fun isIdleFor(timeoutMs: Long): Boolean = activeCalls.isEmpty() &&
        System.nanoTime() - lastActivityNanos.get() >= TimeUnit.MILLISECONDS.toNanos(timeoutMs)

    /** 接收本机连接，并在关闭竞争或客户端提前断开时完整释放 Socket。 */
    private fun acceptLoop() {
        while (!closed.get() && !serverSocket.isClosed) {
            val socket = runCatching { serverSocket.accept() }.getOrNull() ?: break
            if (closed.get()) {
                runCatching { socket.close() }
                break
            }
            activeSockets.add(socket)
            runCatching {
                workerExecutor.execute {
                    try {
                        runCatching { handleClient(socket) }
                    } finally {
                        activeSockets.remove(socket)
                        runCatching { socket.close() }
                    }
                }
            }.onFailure {
                activeSockets.remove(socket)
                runCatching { socket.close() }
            }
        }
    }

    /** 仅转发带正确会话路径的 GET/HEAD 与 Range 请求，不接受客户端指定上游地址或鉴权。 */
    private fun handleClient(socket: Socket) {
        socket.use { sock ->
            sock.soTimeout = 30_000
            val input = BufferedInputStream(sock.getInputStream())
            val output = sock.getOutputStream()

            val requestLine = readAsciiLine(input) ?: return
            val parts = requestLine.split(' ')
            if (parts.size < 2) {
                writeSimpleStatus(output, 400, "Bad Request")
                return
            }
            val method = parts[0].uppercase()
            if (method != "GET" && method != "HEAD") {
                writeSimpleStatus(output, 405, "Method Not Allowed")
                return
            }
            val rawPath = parts[1].substringBefore('?')
            var rangeHeader: String? = null
            var ifRangeHeader: String? = null
            while (true) {
                val line = readAsciiLine(input) ?: break
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) {
                    val name = line.substring(0, colon).trim().lowercase()
                    val value = line.substring(colon + 1).trim()
                    when (name) {
                        "range" -> rangeHeader = value
                        "if-range" -> ifRangeHeader = value
                    }
                }
            }

            val isAuxRoute = isAuxiliaryPath(rawPath)
            if (isAuxRoute) {
                sock.soTimeout = 95_000
            }
            val remoteUrl = resolveRemoteUrl(rawPath)
            if (remoteUrl == null) {
                writeSimpleStatus(output, 403, "Forbidden")
                return
            }

            val reqBuilder = Request.Builder().url(remoteUrl)
            if (method == "HEAD") {
                reqBuilder.head()
            } else {
                reqBuilder.get()
            }
            if (isAuxRoute) {
                // 外挂字幕辅助通道不转发 Range/If-Range 并要求 identity 编码，避免动态子集化上游返回 200 触发后端 501
                reqBuilder.header("Accept-Encoding", "identity")
            } else if (!isPlaylist(remoteUrl.toHttpUrlOrNull())) {
                rangeHeader?.takeIf { it.isNotBlank() }?.let { reqBuilder.header("Range", it) }
                ifRangeHeader?.takeIf { it.isNotBlank() }?.let { reqBuilder.header("If-Range", it) }
            }

            val clientForCall = if (isAuxRoute) auxHttpClient else okHttpClient
            val call = clientForCall.newCall(reqBuilder.build())
            lastActivityNanos.set(System.nanoTime())
            activeCalls.add(call)
            try {
                if (closed.get()) return
                call.execute().use { resp ->
                    if (!isAuxRoute && method == "GET" && resp.isSuccessful && writePlaylist(resp, output)) return
                    val statusLine = "HTTP/1.1 ${resp.code} ${resp.message.ifBlank { "OK" }}\r\n"
                    val headersBuf = StringBuilder(statusLine)
                    resp.header("Content-Type")?.let { headersBuf.append("Content-Type: ").append(it).append("\r\n") }
                    resp.header("Content-Length")?.let { headersBuf.append("Content-Length: ").append(it).append("\r\n") }
                    resp.header("Content-Range")?.let { headersBuf.append("Content-Range: ").append(it).append("\r\n") }
                    val upstreamAcceptRanges = resp.header("Accept-Ranges")?.takeIf { it.isNotBlank() }
                    if (upstreamAcceptRanges != null) {
                        headersBuf.append("Accept-Ranges: ").append(upstreamAcceptRanges).append("\r\n")
                    } else if (resp.code == 206) {
                        headersBuf.append("Accept-Ranges: bytes\r\n")
                    }
                    headersBuf.append("Connection: close\r\n\r\n")
                    output.write(headersBuf.toString().toByteArray(Charsets.ISO_8859_1))
                    output.flush()

                    if (method != "HEAD") {
                        val bodyStream = resp.body?.byteStream()
                        if (bodyStream != null) {
                            val buffer = ByteArray(256 * 1024)
                            while (!closed.get()) {
                                val read = bodyStream.read(buffer)
                                if (read <= 0) break
                                output.write(buffer, 0, read)
                            }
                            output.flush()
                        }
                    }
                }
            } catch (_: Throwable) {
                runCatching { writeSimpleStatus(output, 502, "Bad Gateway") }
            } finally {
                lastActivityNanos.set(System.nanoTime())
                activeCalls.remove(call)
            }
        }
    }

    /** 识别仅由 App 注册的字幕辅助通道。 */
    private fun isAuxiliaryPath(path: String): Boolean =
        path.startsWith("/$sessionToken/aux/")

    /** 精确匹配本次会话的已注册目标，拒绝任意路径与请求参数改写上游。 */
    private fun resolveRemoteUrl(path: String): String? {
        val streamPrefix = "/$sessionToken/stream"
        if (path == streamPrefix || path == "$streamPrefix.m3u8") {
            return targetUrlRef.get().takeIf { it.isNotBlank() }
        }
        if (path.startsWith("/$sessionToken/hls/")) return synchronized(hlsRoutes) { hlsRoutes[path] }
        val auxPrefix = "/$sessionToken/aux/"
        if (path.startsWith(auxPrefix)) {
            val key = path.removePrefix(auxPrefix)
            return extraRoutes[key]
        }
        return null
    }

    /** 自适应主清单、子清单与分片共用同一路径，只有子清单需要补全 m3u8。 */
    private fun localAdaptivePlaylist(url: HttpUrl): Boolean {
        if (!url.encodedPath.endsWith("/api/v1/mediaserver/stream") ||
            url.queryParameter("server") != "MoviePilot Local" ||
            !ADAPTIVE_ID.matches(url.queryParameter("media_source_id").orEmpty()) ||
            "segment" in url.queryParameterNames
        ) return false
        return url.queryParameter("quality") in setOf(null, "720.m3u8", "480.m3u8")
    }

    /** 主清单和子清单完整读取后改写，保留同路径分片的 Range。 */
    private fun isPlaylist(url: HttpUrl?): Boolean = url != null &&
        (url == playlistTarget || url.encodedPath.endsWith(".m3u8", true) || localAdaptivePlaylist(url))

    /** 重写 HLS 主清单、子清单、密钥和初始化片段。保留分片 Range，不沿用原清单长度。 */
    private fun writePlaylist(response: Response, output: OutputStream): Boolean {
        val body = response.body ?: return false
        val base = response.request.url
        val type = response.header("Content-Type").orEmpty()
        if (!isPlaylist(base) && !type.contains("mpegurl", true) &&
            !body.source().rangeEquals(0L, HLS_SIGNATURE)) return false
        val bytes = response.peekBody(MAX_PLAYLIST_BYTES + 1).bytes()
        require(bytes.size <= MAX_PLAYLIST_BYTES)
        val text = bytes.decodeToString().removePrefix("\uFEFF")
        require(text.startsWith("#EXTM3U"))
        val playlist = text.lineSequence().joinToString("\n") { raw ->
            val line = raw.trim()
            when {
                line.isEmpty() -> ""
                !line.startsWith('#') -> registerSegment(base, line)
                else -> HLS_URI.replace(line) { match ->
                    "URI=\"${registerSegment(base, match.groupValues[1])}\""
                }
            }
        }.toByteArray()
        val header = "HTTP/1.1 200 OK\r\nContent-Type: application/vnd.apple.mpegurl\r\n" +
            "Content-Length: ${playlist.size}\r\nConnection: close\r\n\r\n"
        output.write(header.toByteArray(Charsets.US_ASCII))
        output.write(playlist)
        output.flush()
        return true
    }

    /** 仅登记当前清单同源的媒体路径，不接受客户端任意拼接的上游链接。 */
    private fun registerSegment(base: HttpUrl, path: String): String {
        val target = requireNotNull(base.resolve(path))
        require(base.scheme == target.scheme && base.host == target.host && base.port == target.port)
        require(target.username.isEmpty() && target.password.isEmpty())
        val suffix = if (localAdaptivePlaylist(target)) "m3u8" else target.pathSegments.last().substringAfterLast('.', "").takeIf {
            it.length in 1..8 && it.all(Char::isLetterOrDigit)
        } ?: "ts"
        val remote = target.toString()
        val route = synchronized(hlsRoutes) {
            val existing = hlsPaths[remote]
            if (existing != null && hlsRoutes[existing] == remote) return@synchronized existing
            if (hlsRoutes.size >= MAX_HLS_ROUTES) {
                val oldest = hlsRoutes.entries.first()
                hlsPaths.remove(oldest.value)
                hlsRoutes.remove(oldest.key)
            }
            val local = "/$sessionToken/hls/${generateRandomHexToken()}.$suffix"
            hlsRoutes[local] = remote
            hlsPaths[remote] = local
            local
        }
        return "http://127.0.0.1:$port$route"
    }

    /** 有界读取 HTTP 请求行与头，限制本机请求占用的单行内存。 */
    private fun readAsciiLine(input: BufferedInputStream): String? {
        val baos = ByteArrayOutputStream(128)
        var sawAny = false
        while (baos.size() < 8192) {
            val b = input.read()
            if (b == -1) break
            sawAny = true
            if (b == '\n'.code) break
            if (b != '\r'.code) baos.write(b)
        }
        return if (!sawAny) null else baos.toString(Charsets.ISO_8859_1.name())
    }

    /** 回写无上游信息的协议错误，不泄露远端 URL 或凭据。 */
    private fun writeSimpleStatus(output: OutputStream, code: Int, reason: String) {
        val payload = "HTTP/1.1 $code $reason\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        runCatching {
            output.write(payload.toByteArray(Charsets.ISO_8859_1))
            output.flush()
        }
    }

    /** 立即撤销令牌对应的端口，并取消上游读取与外部客户端连接。 */
    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        activeCalls.forEach { runCatching { it.cancel() } }
        activeCalls.clear()
        activeSockets.forEach { runCatching { it.close() } }
        activeSockets.clear()
        runCatching { serverSocket.close() }
        acceptExecutor.shutdownNow()
        workerExecutor.shutdownNow()
    }

    /** 每个代理独立生成不可预测的会话访问令牌。 */
    companion object {
        private val ADAPTIVE_ID = Regex("[0-9a-f]{32}_auto")
        private const val MAX_HLS_ROUTES = 32_768
        private const val MAX_PLAYLIST_BYTES = 4L * 1024 * 1024
        private val HLS_SIGNATURE = "#EXTM3U".encodeUtf8()
        private val HLS_URI = Regex("""\bURI="([^"]+)"""")

        /** 生成 128 位安全随机值；不复用账号令牌或播放会话标识。 */
        private fun generateRandomHexToken(): String {
            val bytes = ByteArray(16)
            SecureRandom().nextBytes(bytes)
            return bytes.joinToString("") { "%02x".format(it) }
        }
    }
}
