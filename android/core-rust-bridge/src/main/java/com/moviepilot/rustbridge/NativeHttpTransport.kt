package com.moviepilot.rustbridge

import com.moviepilot.rustcore.SseEventFfi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.ConnectionPool
import okhttp3.Response
import okhttp3.ResponseBody
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.Dispatcher
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStreamReader
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import java.security.SecureRandom
import java.security.cert.X509Certificate
import okio.Buffer
import okio.BufferedSource
import okio.ForwardingSource
import okio.buffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

/** 原生网络层响应快照。 */
data class NativeHttpResponse(
    val status: Int,
    val body: String,
    val headers: Map<String, String>,
)

/** 资源 Cookie 鉴权的 SSE 端点返回 401，由仓库层自动续签一次资源 Cookie 后重试，不直接登出主会话。 */
class NativeResourceSseUnauthorizedException(message: String) : IllegalStateException(message)

/** Agent 业务帧保留真实响应控制头，避免 ACK 通道被误当成助手正文流。 */
data class NativeAgentSseFrame(
    val event: SseEventFfi, val controlHeader: String?, val historyHeader: String? = null,
)

/** 业务输入交付后即使断线也只允许读取历史，禁止网络库重放请求体。 */
private class AgentInputBody(private val source: RequestBody) : RequestBody() {
    /** 沿用原 JSON 的媒体类型。 */
    override fun contentType() = source.contentType()
    /** 保留原始字节数，避免改用分块传输。 */
    override fun contentLength() = source.contentLength()
    /** 消息及选择只允许在首次发送时写出。 */
    override fun isOneShot() = true
    /** 交给原始编码器写入完整正文。 */
    override fun writeTo(sink: okio.BufferedSink) = source.writeTo(sink)
}

/** 单次图片 Call 的实例和 Bearer 快照，后续代理重试与重定向不重新读取全局 Provider。 */
private data class NativeImageRequest(val serverUrl: String?, val token: String?)

/** 响应正文完整读取或关闭后，用原请求快照接收 trailers，保留流式读取与取消语义。 */
private class CookieResponseBody(
    private val delegate: ResponseBody,
    private val response: Response,
    private val cookieRequest: NativeCookieRequest,
    private val url: HttpUrl,
) : ResponseBody() {
    private var trailersSaved = false
    private val source = object : ForwardingSource(delegate.source()) {
        /** 仅在真实 EOF 后处理尾部，不提前读流或把截断内容当成完整响应。 */
        override fun read(sink: Buffer, byteCount: Long): Long = super.read(sink, byteCount).also {
            if (it == -1L) saveTrailers()
        }

        /** 关闭可能由 OkHttp 有界排空尾部；未读完或取消导致的不可用 trailers 不续签。 */
        override fun close() {
            try { super.close() } finally { saveTrailers() }
        }
    }.buffer()

    /** 保留原 MIME，不改变调用方解码或文件类型判断。 */
    override fun contentType() = delegate.contentType()

    /** 保留已知长度和流式未知长度，不为 Cookie 处理缓存整个响应体。 */
    override fun contentLength(): Long = delegate.contentLength()

    /** 所有读取共用原流和单个尾部观察器。 */
    override fun source(): BufferedSource = source

    /** OkHttp 只允许在正文结束后读取 trailers；无论在何线程完成都只写回原代次。 */
    private fun saveTrailers() {
        if (trailersSaved) return
        val trailers = runCatching { response.trailers() }.getOrNull() ?: return
        trailersSaved = true
        cookieRequest.save(url, Cookie.parseAll(url, trailers))
    }
}

/**
 * ADR-01 Android 原生网络传输实现：业务请求不使用 HTTP 或 SOCKS 代理，保留系统 VPN 路由与自签名证书选项，
 * 保存服务端短效资源 Cookie 供图片代理复用，并严格禁止携带认证头的跨源重定向。
 */
class NativeHttpTransport(
    private val allowSelfSignedTls: () -> Boolean = { false },
    @Volatile var authFailureHandlerProvider: ((requestUrl: String, token: String) -> (() -> Unit)?)? = null,
    @Volatile var cfAccessTokenProvider: ((requestUrl: String) -> String?)? = null,
) {
    private val cookieSessions = NativeCookieSessions()
    private val defaultClient: OkHttpClient = buildClient(trustAll = false)
    private val selfSignedClient: OkHttpClient by lazy { buildClient(trustAll = true) }
    private val resourceCookiePrimeLocks = ConcurrentHashMap<String, Any>()
    private val resourceCookieLastPrimedAtMs = ConcurrentHashMap<String, Long>()
    private val externalHostCircuitBreaker = ConcurrentHashMap<String, ExternalHostFailureState>()
    @Volatile private var requestLanguage = "zh-CN"

    /** 外链图片直连失败熔断计数与截止时间戳。 */
    private data class ExternalHostFailureState(
        val consecutiveFailures: Int = 0,
        val blockedUntilMs: Long = 0L,
    )

    /** 当前界面语言用于后续同实例 REST 与 SSE 请求的固定提示翻译。 */
    fun setRequestLanguage(tag: String) {
        requestLanguage = when (tag) {
            "zh-CN", "zh-TW", "en-US" -> tag
            else -> "zh-CN"
        }
    }

    /** 复用与用户证书选项对应的客户端，避免每次请求重新建立连接池。 */
    private fun client(): OkHttpClient =
        if (allowSelfSignedTls()) selfSignedClient else defaultClient

    /** 撤销旧 Cookie 代次并绑定仓库的新认证；调用方应在既有认证锁内完成。 */
    fun replaceCookieSession(serverUrl: String?, token: String?) {
        cookieSessions.replace(serverUrl, token)
        resourceCookieLastPrimedAtMs.clear()
        externalHostCircuitBreaker.clear()
    }

    /** 请求入口同步捕获原代次和 CF Token，不能在 IO 线程按同名新登录重新取资格。 */
    fun captureCookieRequest(url: String, token: String?): NativeCookieRequest {
        val language = requestLanguage
        val original = cookieSessions.capture(url, token)
        if (!original.permits(url)) return original
        return original.withRequestMetadata(cfAccessTokenProvider?.invoke(url), language)
    }

    /** 登录尝试独占空 Cookie 容器；认证前只可补充本实例 CF 资格，不继承旧账号 Cookie。 */
    internal fun beginLoginCookieRequest(serverUrl: String): NativeCookieRequest {
        val candidate = cookieSessions.beginLogin(serverUrl)
        return refreshLoginCookieRequest(candidate, serverUrl)
    }

    /** 刷新同一候选快照的 CF 资格，不因等待 Provider 而改绑活动认证代次或其它实例。 */
    internal fun refreshLoginCookieRequest(original: NativeCookieRequest, url: String): NativeCookieRequest {
        val language = requestLanguage
        val base = original.serverUrl ?: return NativeCookieRequest.NONE
        if (!original.isLoginCandidateFor(base) || !original.permits(url)) return NativeCookieRequest.NONE
        return original.withRequestMetadata(cfAccessTokenProvider?.invoke(url), language)
    }

    /** 存储提交和新会话激活后移交本认证事务 Cookie；不从任何原活动 Jar 复制资源资格。 */
    internal fun promoteLoginCookies(original: NativeCookieRequest, serverUrl: String, token: String) =
        cookieSessions.promoteLogin(original, serverUrl, token)

    /** 每一网络跳都使用同一请求快照，统一合并资源与 CF Cookie，并剥离外源或已撤销凭据。 */
    private fun interceptCookieBoundary(chain: Interceptor.Chain): Response {
        val original = chain.request()
        val requestScope = original.tag(NativeCookieRequest::class.java) ?: NativeCookieRequest.NONE
        val url = original.url
        val builder = original.newBuilder()
        if (requestScope.permits(url.toString())) {
            if (original.header("X-MoviePilot-Locale") == null) {
                requestScope.language?.let { builder.header("X-MoviePilot-Locale", it) }
            }
            requestScope.token?.let { builder.header("Authorization", "Bearer $it") }
            val explicitPairs = original.header("Cookie").orEmpty().split(';').map(String::trim)
                .filter { it.substringBefore('=').isNotEmpty() && it.contains('=') }
                .distinctBy { it.substringBefore('=') }
            val explicitNames = explicitPairs.map { it.substringBefore('=') }.toSet()
            val resourcePairs = requestScope.cookies(url).sortedByDescending { it.path.length }
                .filter { it.name !in explicitNames }.map { "${it.name}=${it.value}" }
            val baseCookie = (resourcePairs + explicitPairs).joinToString("; ")
            val cfToken = requestScope.cloudflareToken
            val merged = if (cfToken != null) RustCoreBridge.mergeCloudflareAccessCookie(baseCookie, cfToken) else baseCookie
            builder.removeHeader("Cookie")
            if (merged.isNotBlank()) builder.header("Cookie", merged)
            if (cfToken != null) builder.header("cf-access-token", cfToken)
        } else {
            builder.removeHeader("Authorization").removeHeader("Cookie").removeHeader("cf-access-token")
                .removeHeader("CF-Access-Client-Id").removeHeader("CF-Access-Client-Secret")
                .removeHeader("X-MoviePilot-Locale")
        }
        val response = chain.proceed(builder.build())
        requestScope.save(url, Cookie.parseAll(url, response.headers))
        val body = response.body ?: return response
        return response.newBuilder().body(CookieResponseBody(body, response, requestScope, url)).build()
    }

    /** 只有原请求 Cookie 资格仍有效才通知失效处理器，防止同 Token 的迟捕获回调注销新登录。 */
    private fun notifyAuthDecision(handler: (() -> Unit)?, status: Int, body: String, request: Request): String {
        val decision = RustCoreBridge.classifyAuthStatus(status, body)
        if (decision == "logout" && request.tag(NativeCookieRequest::class.java)?.permits(request.url.toString()) == true) {
            handler?.invoke()
        }
        return decision
    }

    /** 发请求前固定失效处理器，登录或实例切换后由仓库判定是否仍有权注销。 */
    private fun authFailureHandler(url: String, token: String?): (() -> Unit)? =
        token?.takeIf { it.isNotBlank() }?.let { authFailureHandlerProvider?.invoke(url, it) }

    /** 清除同时撤销在途请求的 Cookie 写入资格，并重置资源 Cookie 冷却与外链直连熔断状态。 */
    fun clearCookies() {
        cookieSessions.clear()
        resourceCookieLastPrimedAtMs.clear()
        externalHostCircuitBreaker.clear()
    }

    /** 导出本次快照仍可使用的同实例 Cookie，不能拼接旧 Bearer 与新登录 Cookie。 */
    fun exportCookieHeader(rawUrl: String, cookieRequest: NativeCookieRequest = captureCookieRequest(rawUrl, null)): String {
        val parsed = rawUrl.toHttpUrlOrNull() ?: return ""
        if (!cookieRequest.permits(rawUrl)) return ""
        val base = cookieRequest.cookies(parsed).joinToString("; ") { "${it.name}=${it.value}" }
        val cfToken = cookieRequest.cloudflareToken
        return if (cfToken != null) RustCoreBridge.mergeCloudflareAccessCookie(base, cfToken) else base
    }

    /** 导出原始安全、域、路径及有效期属性，供隔离 WebView 逐条写入同实例 Cookie。 */
    fun exportSetCookieEntries(rawUrl: String, cookieRequest: NativeCookieRequest = captureCookieRequest(rawUrl, null)): List<String> {
        val parsed = rawUrl.toHttpUrlOrNull() ?: return emptyList()
        if (!cookieRequest.permits(rawUrl)) return emptyList()
        val entries = cookieRequest.exportCookies(parsed).map(Cookie::toString).toMutableList()
        val cfToken = cookieRequest.cloudflareToken
        if (cfToken != null) {
            entries.removeAll { it.substringBefore('=').equals("CF_Authorization", ignoreCase = true) }
            entries.add("CF_Authorization=$cfToken; Path=/")
        }
        return entries
    }

    /** 流式下载大体积媒体文件至受管缓存文件，避免 OOM，供存储文件原生直放。 */
    suspend fun downloadToFile(
        url: String,
        method: String = "POST",
        token: String? = null,
        body: String? = null,
        destFile: File,
        contentType: String = "application/json; charset=utf-8",
        cookieRequest: NativeCookieRequest = captureCookieRequest(url, token),
    ): Boolean {
        val onAuthFailure = authFailureHandler(url, token)
        return withContext(Dispatchers.IO) {
            val reqBuilder = Request.Builder().url(url).tag(NativeCookieRequest::class.java, cookieRequest)
            if (!token.isNullOrBlank()) {
                reqBuilder.header("Authorization", "Bearer $token")
            }
            val reqBody = body?.toRequestBody(contentType.toMediaType())
            when (method.uppercase()) {
                "POST" -> reqBuilder.post(reqBody ?: "".toRequestBody(contentType.toMediaType()))
                else -> reqBuilder.get()
            }
            val dlClient = client().newBuilder().readTimeout(120, TimeUnit.SECONDS).build()
            dlClient.newCall(reqBuilder.build()).execute().use { resp ->
                if (!resp.isSuccessful) {
                    val errBody = resp.body?.string().orEmpty()
                    notifyAuthDecision(onAuthFailure, resp.code, errBody, resp.request)
                    return@use false
                }
                val stream = resp.body?.byteStream() ?: return@use false
                destFile.parentFile?.mkdirs()
                destFile.outputStream().use { out ->
                    stream.copyTo(out, bufferSize = 32 * 1024)
                }
                destFile.length() > 0L
            }
        }
    }

    /**
     * 固定原认证回调并可取消地完整读取有界附件，不在 IO 重新捕获新登录身份。
     * 公开跨源模式同时隔离 Bearer、Cookie 和 CF 凭据，并拒绝将外部 Cookie 写回实例缓存。
     */
    suspend fun downloadBytesBounded(
        url: String,
        token: String?,
        maxBytes: Long,
        authFailureHandlerOverride: (() -> Unit)? = null,
        includeInstanceCredentials: Boolean = true,
        cookieRequest: NativeCookieRequest = if (includeInstanceCredentials) captureCookieRequest(url, token) else NativeCookieRequest.NONE,
    ): ByteArray? {
        if (maxBytes <= 0L) return null
        val onAuthFailure = if (includeInstanceCredentials) {
            authFailureHandlerOverride ?: authFailureHandler(url, token)
        } else null
        return withContext(Dispatchers.IO) {
            val reqBuilder = Request.Builder().url(url)
                .tag(NativeCookieRequest::class.java, if (includeInstanceCredentials) cookieRequest else NativeCookieRequest.NONE).get()
            if (includeInstanceCredentials) {
                if (!token.isNullOrBlank()) reqBuilder.header("Authorization", "Bearer $token")
            }
            val request = reqBuilder.build()
            val call = client().newBuilder().readTimeout(60, TimeUnit.SECONDS).build().newCall(request)
            suspendCancellableCoroutine { continuation ->
                continuation.invokeOnCancellation { call.cancel() }
                call.enqueue(object : Callback {
                    /** 取消后网络异常不再回投到页面，新调用仍独立运行。 */
                    override fun onFailure(call: Call, e: IOException) {
                        if (continuation.isActive) continuation.resumeWithException(e)
                    }

                    /** 读中取消关闭本次 socket；短读和超限不能返回成功截断数据。 */
                    override fun onResponse(call: Call, response: Response) {
                        try {
                            val bytes = response.use { resp ->
                                if (!continuation.isActive) return
                                if (!resp.isSuccessful) {
                                    val body = resp.body?.string().orEmpty()
                                    if (continuation.isActive) notifyAuthDecision(onAuthFailure, resp.code, body, resp.request)
                                    null
                                } else readBoundedAttachmentBody(resp, maxBytes)
                            }
                            if (continuation.isActive) continuation.resume(bytes)
                        } catch (failure: Exception) {
                            if (continuation.isActive) continuation.resumeWithException(failure)
                        }
                    }
                })
            }
        }
    }

    /** 响应体读完才交付，不为未知长度预分配巨量内存；调用方负责关闭响应。 */
    private fun readBoundedAttachmentBody(response: Response, maxBytes: Long): ByteArray? {
        val body = response.body ?: return null
        if (body.contentLength() > maxBytes) return null
        val output = ByteArrayOutputStream(minOf(body.contentLength().coerceAtLeast(0L), 32_768L).toInt())
        val buffer = ByteArray(32 * 1024)
        body.byteStream().use { input ->
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                if (count == 0) continue
                if (output.size().toLong() + count > maxBytes) return null
                output.write(buffer, 0, count)
            }
        }
        return output.toByteArray()
    }

    /**
     * 构造专供 Coil 复用的同源鉴权高并发图片加载 OkHttpClient（绝不向第三方域名泄漏 Bearer 令牌）：
     * - 同源图片端点收到 401（短效资源 Cookie 未预热或已过期）时自动请求一次 `/api/v1/media/source` 续签并重试；
     * - 同源 `/plugin_icon/<file>` 在直连后端端口或前端静态目录缺失（404 / SPA HTML 回退）时，对齐 iOS 回退官方插件仓库图标，并在直连受限时继续复用后端代理；
     * - 未开启全局图片缓存时的公开外链直连若因手机网络受限失败，自动回退一次服务端代理（`/api/v1/system/img/1?cache=false`）。
     */
    fun buildImageClient(
        serverUrlProvider: () -> String?,
        tokenProvider: () -> String?,
        externalFallbackUrlProvider: ((externalUrl: String) -> String?)? = null,
        pluginIconFallbackUrlProvider: ((encodedFileName: String) -> String?)? = { encodedFileName ->
            "https://raw.githubusercontent.com/jxxghp/MoviePilot-Plugins/main/icons/$encodedFileName"
        },
    ): OkHttpClient {
        val imageDispatcher = Dispatcher().apply {
            maxRequests = 48
            maxRequestsPerHost = 16
        }
        return client().newBuilder()
            .apply {
                interceptors().add(0, Interceptor { chain ->
                    val original = chain.request()
                    val server = serverUrlProvider()
                    val token = tokenProvider()
                    val scope = if (server.isNullOrBlank()) NativeCookieRequest.NONE
                        else original.tag(NativeCookieRequest::class.java) ?: captureCookieRequest(server, token)
                    chain.proceed(original.newBuilder()
                        .tag(NativeCookieRequest::class.java, scope.restrictedTo(server))
                        .tag(NativeImageRequest::class.java, NativeImageRequest(server, token)).build())
                })
            }
            .dispatcher(imageDispatcher)
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .addInterceptor { chain ->
                val original = chain.request()
                val reqUrl = original.url.toString()
                val fixedImage = original.tag(NativeImageRequest::class.java)
                val server = fixedImage?.serverUrl
                val token = fixedImage?.token
                val cookieRequest = original.tag(NativeCookieRequest::class.java) ?: NativeCookieRequest.NONE
                val isSameOrigin = !server.isNullOrBlank() && RustCoreBridge.containsUrl(server, reqUrl)
                if (isSameOrigin) {
                    val firstResp = chain.proceed(original)
                    val isImageEndpoint =
                        reqUrl.contains("/api/v1/system/img/") ||
                            reqUrl.contains("/api/v1/system/cache/image") ||
                            reqUrl.contains("/api/v1/mediaserver/chapter-image")
                    if (firstResp.code == 401 && isImageEndpoint && !server.isNullOrBlank() &&
                        !token.isNullOrBlank() && cookieRequest.permits(server)) {
                        firstResp.close()
                        primeMediaSourceCookie(server, token, cookieRequest)
                        return@addInterceptor chain.proceed(original)
                    }
                    val isHtmlSpaFallback = firstResp.isSuccessful &&
                        firstResp.header("Content-Type")?.lowercase()?.contains("text/html") == true
                    if (firstResp.code == 404 || isHtmlSpaFallback) {
                        val encodedIconName = extractSameOriginPluginIconEncodedName(server!!, original.url)
                        val fallbackExternalUrl = encodedIconName?.let { pluginIconFallbackUrlProvider?.invoke(it) }
                        if (!fallbackExternalUrl.isNullOrBlank()) {
                            firstResp.close()
                            val externalReq = original.newBuilder().url(fallbackExternalUrl).build()
                            return@addInterceptor executeExternalWithProxyFallback(
                                chain = chain,
                                request = externalReq,
                                reqUrl = fallbackExternalUrl,
                                server = server,
                                token = token,
                                externalFallbackUrlProvider = externalFallbackUrlProvider,
                                skipProxyOnNotFound = true,
                            )
                        }
                    }
                    return@addInterceptor firstResp
                }

                executeExternalWithProxyFallback(
                    chain = chain,
                    request = original,
                    reqUrl = reqUrl,
                    server = server,
                    token = token,
                    externalFallbackUrlProvider = externalFallbackUrlProvider,
                    skipProxyOnNotFound = false,
                )
            }
            .addInterceptor { chain ->
                val response = chain.proceed(chain.request())
                val body = response.body ?: return@addInterceptor response
                response.newBuilder().body(ImageResponseBody(body)).build()
            }
            .build()
    }

    /**
     * 预热或续签同源短效媒体资源 Cookie（供 `/api/v1/system/img/` 与 `/system/cache/image` 401 自动重试使用）。
     * 采用按 `(server, token)` 维度的单飞同步锁与 2 秒冷却窗口，避免并发图片 401 触发风暴式重复续签。
     */
    private fun primeMediaSourceCookie(server: String, token: String, cookieRequest: NativeCookieRequest) {
        if (!cookieRequest.permits(server)) return
        val normalizedServer = server.trimEnd('/')
        val key = "$normalizedServer\u0000$token"
        val lock = resourceCookiePrimeLocks.computeIfAbsent(key) { Any() }
        synchronized(lock) {
            if (!cookieRequest.permits(server)) return
            val nowMs = System.currentTimeMillis()
            val lastPrimed = resourceCookieLastPrimedAtMs[key] ?: 0L
            if (nowMs - lastPrimed < RESOURCE_COOKIE_PRIME_COOLDOWN_MS) return
            runCatching {
                val primeUrl = "$normalizedServer/api/v1/media/source"
                val primeBuilder = Request.Builder()
                    .url(primeUrl)
                    .tag(NativeCookieRequest::class.java, cookieRequest)
                    .header("Authorization", "Bearer $token")
                    .header("Accept", "application/json")
                client().newCall(primeBuilder.build()).execute().use { resp ->
                    if (resp.isSuccessful && cookieRequest.permits(server)) {
                        resourceCookieLastPrimedAtMs[key] = System.currentTimeMillis()
                    }
                }
            }
        }
    }

    /** 检查外部图片主机是否处于直连失败熔断窗口；过期后自动清除以允许重新探测。 */
    private fun isExternalHostDirectBlocked(hostKey: String, nowMs: Long = System.currentTimeMillis()): Boolean {
        val state = externalHostCircuitBreaker[hostKey] ?: return false
        if (state.blockedUntilMs > nowMs) return true
        if (state.blockedUntilMs > 0L) {
            externalHostCircuitBreaker.remove(hostKey, state)
        }
        return false
    }

    /** 累加外部图片主机连续直连网络/超时失败次数，达到阈值后触发 5 分钟直连熔断。 */
    private fun recordExternalHostDirectFailure(hostKey: String, nowMs: Long = System.currentTimeMillis()) {
        externalHostCircuitBreaker.compute(hostKey) { _, prev ->
            val nextCount = (prev?.consecutiveFailures ?: 0) + 1
            val blockedUntil = if (nextCount >= EXTERNAL_DIRECT_FAILURE_THRESHOLD) {
                nowMs + EXTERNAL_DIRECT_CIRCUIT_BREAKER_MS
            } else {
                0L
            }
            ExternalHostFailureState(consecutiveFailures = nextCount, blockedUntilMs = blockedUntil)
        }
    }

    /** 执行外部图片直连，连续直连失败时按主机熔断并立即回退至当前实例的服务端图片代理接口。 */
    private fun executeExternalWithProxyFallback(
        chain: okhttp3.Interceptor.Chain,
        request: Request,
        reqUrl: String,
        server: String?,
        token: String?,
        externalFallbackUrlProvider: ((externalUrl: String) -> String?)?,
        skipProxyOnNotFound: Boolean,
    ): okhttp3.Response {
        val canProxyFallback = !server.isNullOrBlank() &&
            !token.isNullOrBlank() &&
            request.tag(NativeCookieRequest::class.java)?.permits(server) == true
        val hostKey = "${request.url.host.lowercase()}:${request.url.port}"

        /** 直连失败或处于熔断窗口时只向实例图片代理重试，必要时先续签资源 Cookie。 */
        fun retryViaProxy(): okhttp3.Response {
            val fallbackUrl = externalFallbackUrlProvider?.invoke(reqUrl)
                ?.takeIf { !server.isNullOrBlank() && RustCoreBridge.containsUrl(server, it) }
                ?: "${server!!.trimEnd('/')}/api/v1/system/img/1?imgurl=${java.net.URLEncoder.encode(reqUrl, "UTF-8")}&cache=false"
            val fallbackReq = request.newBuilder().url(fallbackUrl).build()
            val retryResp = chain.proceed(fallbackReq)
            if (retryResp.code == 401 && canProxyFallback) {
                retryResp.close()
                primeMediaSourceCookie(server!!, token!!, request.tag(NativeCookieRequest::class.java) ?: NativeCookieRequest.NONE)
                return chain.proceed(fallbackReq)
            }
            return retryResp
        }

        if (canProxyFallback && isExternalHostDirectBlocked(hostKey)) {
            return retryViaProxy()
        }

        val directChain = if (canProxyFallback) {
            chain.withConnectTimeout(EXTERNAL_DIRECT_CONNECT_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        } else {
            chain
        }

        return try {
            val directResp = directChain.proceed(request)
            if (directResp.isSuccessful) {
                externalHostCircuitBreaker.remove(hostKey)
                directResp
            } else if ((skipProxyOnNotFound && directResp.code == 404) || !canProxyFallback) {
                directResp
            } else {
                directResp.close()
                retryViaProxy()
            }
        } catch (ioe: java.io.IOException) {
            if (chain.call().isCanceled() || !canProxyFallback) throw ioe
            recordExternalHostDirectFailure(hostKey)
            retryViaProxy()
        }
    }

    /** 从同源 `/plugin_icon/<file>` 请求中提取合法单段编码文件名，供前端静态目录缺失时安全回退官方插件图标仓库。 */
    private fun extractSameOriginPluginIconEncodedName(server: String, url: HttpUrl): String? {
        if (url.encodedQuery != null || url.encodedFragment != null) return null
        val serverUrl = server.trimEnd('/').toHttpUrlOrNull() ?: return null
        if (
            !url.scheme.equals(serverUrl.scheme, ignoreCase = true) ||
            !url.host.equals(serverUrl.host, ignoreCase = true) ||
            url.port != serverUrl.port
        ) {
            return null
        }
        val baseSegments = serverUrl.encodedPathSegments.filter { it.isNotEmpty() }
        val reqSegments = url.encodedPathSegments.filter { it.isNotEmpty() }
        if (reqSegments.size != baseSegments.size + 2) return null
        for (i in baseSegments.indices) {
            if (reqSegments[i] != baseSegments[i]) return null
        }
        if (reqSegments[baseSegments.size] != "plugin_icon") return null
        val encodedName = reqSegments[baseSegments.size + 1]
        val decodedName = runCatching {
            java.net.URLDecoder.decode(encodedName.replace("+", "%2B"), "UTF-8")
        }.getOrNull() ?: return null
        if (MoviePilotRepository.extractSafePluginIconFileName(decodedName) == null) return null
        return encodedName
    }

    /** 构建共享传输客户端；普通 REST、SSE 和附件均禁止自动跟随重定向，同时提升同主机连接池与并发上限。 */
    private fun buildClient(trustAll: Boolean): OkHttpClient {
        val restDispatcher = Dispatcher().apply {
            maxRequests = 64
            maxRequestsPerHost = 16
        }
        val builder = DirectHttp.newBuilder()
            .dispatcher(restDispatcher)
            .connectionPool(ConnectionPool(16, 5, TimeUnit.MINUTES))
            .cookieJar(CookieJar.NO_COOKIES)
            .addInterceptor { chain ->
                // 普通入口已同步固定 tag；仅直接使用原生图片客户端的缺失 tag Call 在此捕获一次。
                val original = chain.request()
                val tagged = if (original.tag(NativeCookieRequest::class.java) == null) {
                    val token = original.header("Authorization")?.takeIf { it.startsWith("Bearer ") }?.removePrefix("Bearer ")
                    original.newBuilder().tag(NativeCookieRequest::class.java,
                        captureCookieRequest(original.url.toString(), token)).build()
                } else original
                chain.proceed(tagged)
            }
            .addNetworkInterceptor(::interceptCookieBoundary)
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(30, TimeUnit.SECONDS)
            // 严格对齐安全红线：禁止自动跟随可能泄漏凭据的重定向
            .followRedirects(false)
            .followSslRedirects(false)

        if (trustAll) {
            val tm = object : X509TrustManager {
                /** 仅在用户明确允许自签名证书的客户端中跳过客户端证书链检查。 */
                override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
                /** 仅在用户明确允许自签名证书的客户端中跳过服务端证书链检查。 */
                override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
                /** 信任策略不声明任何额外颁发者列表。 */
                override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            }
            val ssl = SSLContext.getInstance("TLS").apply {
                init(null, arrayOf<TrustManager>(tm), SecureRandom())
            }
            builder.sslSocketFactory(ssl.socketFactory, tm)
            builder.hostnameVerifier { _, _ -> true }
        }
        return builder.build()
    }

    /**
     * 执行常规 REST JSON/Form 请求，默认保持原有同步传输行为。
     * 显式启用 cancellable 时协程取消会调用 OkHttp.cancel；callTimeoutSeconds 限制整次调用。
     */
    suspend fun execute(
        url: String,
        method: String = "GET",
        token: String? = null,
        body: String? = null,
        contentType: String = "application/json; charset=utf-8",
        extraHeaders: Map<String, String> = emptyMap(),
        readTimeoutSeconds: Long? = null,
        callTimeoutSeconds: Long? = null,
        cancellable: Boolean = false,
        singleDelivery: Boolean = false,
        authFailureHandlerOverride: (() -> Unit)? = null,
        cookieRequest: NativeCookieRequest = captureCookieRequest(url, token),
    ): NativeHttpResponse {
        // 资源请求在仓库锁内固定代次；禁止延迟到 IO 调度后按同 URL/token 重新绑定新会话。
        val onAuthFailure = authFailureHandlerOverride ?: authFailureHandler(url, token)
        return withContext(Dispatchers.IO) {
            val reqBuilder = Request.Builder().url(url).tag(NativeCookieRequest::class.java, cookieRequest)
            if (!token.isNullOrBlank()) {
                reqBuilder.header("Authorization", "Bearer $token")
            }
            extraHeaders.forEach { (k, v) -> reqBuilder.header(k, v) }
            val requestBody = body?.toRequestBody(contentType.toMediaType())?.let {
                if (singleDelivery) AgentInputBody(it) else it
            }
            when (method.uppercase()) {
                "GET" -> reqBuilder.get()
                "POST" -> reqBuilder.post(requestBody ?: "".toRequestBody(contentType.toMediaType()))
                "PUT" -> reqBuilder.put(requestBody ?: "".toRequestBody(contentType.toMediaType()))
                "DELETE" -> if (requestBody != null) reqBuilder.delete(requestBody) else reqBuilder.delete()
                "PATCH" -> reqBuilder.patch(requestBody ?: "".toRequestBody(contentType.toMediaType()))
                else -> reqBuilder.method(method.uppercase(), requestBody)
            }
            val callClient = if (readTimeoutSeconds != null || callTimeoutSeconds != null) {
                client().newBuilder().apply {
                    if (readTimeoutSeconds != null) readTimeout(readTimeoutSeconds, TimeUnit.SECONDS)
                    if (callTimeoutSeconds != null) callTimeout(callTimeoutSeconds, TimeUnit.SECONDS)
                }.build()
            } else {
                client()
            }
            val call = callClient.newCall(reqBuilder.build())
            if (cancellable) return@withContext suspendCancellableCoroutine { continuation ->
                continuation.invokeOnCancellation { call.cancel() }
                call.enqueue(object : Callback {
                    /** 取消后的网络失败不再投递；活动调用正常向协程传播异常。 */
                    override fun onFailure(call: Call, e: IOException) {
                        if (continuation.isActive) continuation.resumeWithException(e)
                    }

                    /** 在 OkHttp 回调线程读完并关闭响应体，不阻塞主线程或取消调用方。 */
                    override fun onResponse(call: Call, response: Response) {
                        try {
                            val snapshot = response.use { resp ->
                                if (!continuation.isActive) return
                                val bodyText = resp.body?.string().orEmpty()
                                if (!continuation.isActive) return
                                notifyAuthDecision(onAuthFailure, resp.code, bodyText, resp.request)
                                NativeHttpResponse(
                                    status = resp.code,
                                    body = bodyText,
                                    headers = resp.headers.names().associateWith {
                                        if (it.equals("X-MoviePilot-Agent-History", true)) resp.headers(it).singleOrNull().orEmpty()
                                        else resp.headers[it].orEmpty()
                                    },
                                )
                            }
                            if (continuation.isActive) continuation.resume(snapshot)
                        } catch (failure: Exception) {
                            if (continuation.isActive) continuation.resumeWithException(failure)
                        }
                    }
                })
            }
            call.execute().use { resp ->
                val headersMap = resp.headers.names().associateWith { resp.headers[it].orEmpty() }
                val bodyText = resp.body?.string().orEmpty()
                notifyAuthDecision(onAuthFailure, resp.code, bodyText, resp.request)
                NativeHttpResponse(
                    status = resp.code,
                    body = bodyText,
                    headers = headersMap,
                )
            }
        }
    }

    /** 上传在 IO 调度前固定认证处理器；协程取消只终止本次 Multipart Call。 */
    suspend fun uploadMultipart(
        url: String,
        token: String?,
        fieldName: String,
        fileName: String,
        mimeType: String,
        bytes: ByteArray,
        formFields: Map<String, String> = emptyMap(),
        authFailureHandlerOverride: (() -> Unit)? = null,
        cookieRequest: NativeCookieRequest = captureCookieRequest(url, token),
    ): NativeHttpResponse {
        val onAuthFailure = authFailureHandlerOverride ?: authFailureHandler(url, token)
        return withContext(Dispatchers.IO) {
            val bodyBuilder = okhttp3.MultipartBody.Builder()
                .setType(okhttp3.MultipartBody.FORM)
            formFields.forEach { (k, v) -> bodyBuilder.addFormDataPart(k, v) }
            bodyBuilder.addFormDataPart(
                fieldName,
                fileName,
                bytes.toRequestBody(mimeType.toMediaType()),
            )
            val reqBuilder = Request.Builder()
                .url(url)
                .tag(NativeCookieRequest::class.java, cookieRequest)
                .post(bodyBuilder.build())
            if (!token.isNullOrBlank()) {
                reqBuilder.header("Authorization", "Bearer $token")
            }
            val call = client().newBuilder().readTimeout(60, TimeUnit.SECONDS).writeTimeout(60, TimeUnit.SECONDS).build()
                .newCall(reqBuilder.build())
            executeMultipartCancellable(call, onAuthFailure)
        }
    }

    /** 上传等待响应和读回执期间均保留取消钩子，响应体无论成功、失败或取消都关闭。 */
    private suspend fun executeMultipartCancellable(call: Call, onAuthFailure: (() -> Unit)?): NativeHttpResponse =
        suspendCancellableCoroutine { continuation ->
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                /** 活动调用传播网络失败，已取消上传不再投递结果。 */
                override fun onFailure(call: Call, e: IOException) {
                    if (continuation.isActive) continuation.resumeWithException(e)
                }

                /** 在 OkHttp 线程完整读取回执，不能在返回时重新捕获新账号失效回调。 */
                override fun onResponse(call: Call, response: Response) {
                    try {
                        val snapshot = response.use { current ->
                            if (!continuation.isActive) return
                            val body = current.body?.string().orEmpty()
                            if (!continuation.isActive) return
                            notifyAuthDecision(onAuthFailure, current.code, body, current.request)
                            NativeHttpResponse(current.code, body,
                                current.headers.names().associateWith { current.headers[it].orEmpty() })
                        }
                        if (continuation.isActive) continuation.resume(snapshot)
                    } catch (failure: Exception) {
                        if (continuation.isActive) continuation.resumeWithException(failure)
                    }
                }
            })
        }

    /** 兼容系统及进度 SSE 入口，保留其既有响应 MIME 行为和额外请求头。 */
    fun streamSse(
        url: String,
        token: String?,
        bodyJson: String? = null,
        extraHeaders: Map<String, String> = emptyMap(),
        cookieRequest: NativeCookieRequest = captureCookieRequest(url, token),
    ): Flow<SseEventFfi> {
        val onAuthFailure = authFailureHandler(url, token)
        return streamSseFrames(url, token, bodyJson, extraHeaders, onAuthFailure, requireEventStream = false, cookieRequest = cookieRequest)
            .map { it.event }
    }

    /** 通过同源短效资源 Cookie 订阅受 `verify_resource_token` 保护的 SSE 流（如站点资源搜索流），401 时交由调用方续签重试而不强制登出主会话。 */
    fun streamResourceSse(
        url: String,
        cookieRequest: NativeCookieRequest,
        extraHeaders: Map<String, String> = emptyMap(),
    ): Flow<SseEventFfi> = streamSseFrames(
        url = url,
        token = null,
        bodyJson = null,
        extraHeaders = extraHeaders,
        onAuthFailure = null,
        requireEventStream = true,
        cookieRequest = cookieRequest,
        unauthorizedAsResourceCookieError = true,
    ).map { it.event }

    /** Agent 使用发起时固定的认证失效处理器，检查 HTTP/MIME 后才交付业务帧。 */
    fun streamAgentSse(
        url: String,
        token: String?,
        bodyJson: String,
        authFailureHandler: () -> Unit,
    ): Flow<NativeAgentSseFrame> = streamAgentSse(url, token, bodyJson, authFailureHandler, captureCookieRequest(url, token))

    /** 显式 Cookie 快照与认证处理器一起跨越 Flow 收集边界，不重新捕获当前认证。 */
    fun streamAgentSse(
        url: String,
        token: String?,
        bodyJson: String,
        authFailureHandler: () -> Unit,
        cookieRequest: NativeCookieRequest = captureCookieRequest(url, token),
        extraHeaders: Map<String, String> = emptyMap(),
        requiredHistoryVersion: String? = null,
    ): Flow<NativeAgentSseFrame> = streamSseFrames(
        url, token, bodyJson, mapOf("X-MoviePilot-Agent-Interaction" to "1") + extraHeaders,
        authFailureHandler, requireEventStream = true, cookieRequest = cookieRequest,
        requiredHistoryVersion = requiredHistoryVersion,
    )

    /**
     * 每次收集拥有独立 Call；取消回调直接关闭 socket，既能解除响应头等待，也能解除正文阻塞读。
     * UTF-8 reader 按完整行交给真实 Rust parser，避免多字节字符或 UTF-16 代理对跨分块损坏。
     */
    private fun streamSseFrames(
        url: String,
        token: String?,
        bodyJson: String?,
        extraHeaders: Map<String, String>,
        onAuthFailure: (() -> Unit)?,
        requireEventStream: Boolean,
        cookieRequest: NativeCookieRequest,
        requiredHistoryVersion: String? = null,
        unauthorizedAsResourceCookieError: Boolean = false,
    ): Flow<NativeAgentSseFrame> = callbackFlow {
        val reqBuilder = Request.Builder()
            .url(url)
            .tag(NativeCookieRequest::class.java, cookieRequest)
            .header("Accept", "text/event-stream")
        if (!token.isNullOrBlank()) {
            reqBuilder.header("Authorization", "Bearer $token")
        }
        extraHeaders.forEach { (k, v) -> reqBuilder.header(k, v) }
        if (bodyJson != null) {
            val body = bodyJson.toRequestBody("application/json; charset=utf-8".toMediaType())
            reqBuilder.post(if (requireEventStream) AgentInputBody(body) else body)
        } else {
            reqBuilder.get()
        }
        val streamClient = client().newBuilder().readTimeout(0, TimeUnit.SECONDS).build()
        val call = streamClient.newCall(reqBuilder.build())
        val reading = launch(Dispatchers.IO) {
            try {
                call.execute().use { response ->
                    if (!response.isSuccessful) {
                        val errorBody = response.body?.string().orEmpty()
                        if (unauthorizedAsResourceCookieError && response.code == 401) {
                            throw NativeResourceSseUnauthorizedException("资源流鉴权已过期 (HTTP 401)")
                        }
                        val decision = notifyAuthDecision(onAuthFailure, response.code, errorBody, response.request)
                        throw IllegalStateException(
                            if (decision == "logout") "登录状态已过期" else "SSE 流式连接失败 (HTTP ${response.code})",
                        )
                    }
                    if (requireEventStream && response.header("Content-Type")
                            ?.substringBefore(';')?.trim()?.equals("text/event-stream", ignoreCase = true) != true) {
                        throw IllegalStateException(
                            if (unauthorizedAsResourceCookieError) {
                                "资源搜索未返回流式响应"
                            } else {
                                "智能助手返回了非流式响应，请重新打开会话记录。"
                            },
                        )
                    }
                    val historyHeader = response.headers("X-MoviePilot-Agent-History").singleOrNull()
                    if (requiredHistoryVersion != null && historyHeader != requiredHistoryVersion) {
                        throw IllegalStateException("智能助手历史版本确认无效，请重新打开会话记录。")
                    }
                    val controlHeader = response.headers("X-MoviePilot-Agent-Control").singleOrNull()
                    val bodyStream = response.body?.byteStream()
                        ?: throw IllegalStateException("SSE 响应缺少正文")
                    RustCoreBridge.createSseParser().use { parser ->
                        BufferedReader(InputStreamReader(bodyStream, Charsets.UTF_8)).use { reader ->
                            while (true) {
                                val line = reader.readLine() ?: break
                                for (event in parser.pushChunk("$line\n")) {
                                    send(NativeAgentSseFrame(event, controlHeader, historyHeader))
                                }
                            }
                        }
                        for (event in parser.finish()) send(NativeAgentSseFrame(event, controlHeader, historyHeader))
                    }
                }
                close()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                // awaitClose 关闭 socket 后，已取消的读取任务必须保留取消语义，不能抢先发布网络失败。
                currentCoroutineContext().ensureActive()
                close(failure)
            }
        }
        awaitClose {
            call.cancel()
            reading.cancel()
        }
    }

    companion object {
        /** 资源 Cookie 单飞续签后的同会话冷却时间，防止并发 401 反复触发 `/api/v1/media/source`。 */
        private const val RESOURCE_COOKIE_PRIME_COOLDOWN_MS = 2_000L

        /** 外链图片直连探测（有服务端代理回退时）的连接超时秒数。 */
        private const val EXTERNAL_DIRECT_CONNECT_TIMEOUT_SECONDS = 5

        /** 同一外链图片主机触发直连熔断所需的连续网络/超时失败次数。 */
        private const val EXTERNAL_DIRECT_FAILURE_THRESHOLD = 2

        /** 外链图片主机直连熔断持续时间（5 分钟）。 */
        private const val EXTERNAL_DIRECT_CIRCUIT_BREAKER_MS = 5L * 60L * 1_000L
    }
}
