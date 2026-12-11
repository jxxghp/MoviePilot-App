package com.moviepilot.rustbridge

import com.moviepilot.rustcore.SseEventFfi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Response
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.Dispatcher
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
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

/** Agent 业务帧保留真实响应控制头，避免 ACK 通道被误当成助手正文流。 */
data class NativeAgentSseFrame(val event: SseEventFfi, val controlHeader: String?)

/** 轻量线程安全内存 CookieJar：保存服务端同源短效资源 Cookie（如 MoviePilot 图片代理 Cookie）。 */
private class InMemoryCookieJar : CookieJar {
    private val store = ConcurrentHashMap<String, MutableList<Cookie>>()

    /** 按主机保存仍有效的响应 Cookie，同名同路径的新回执替换旧值。 */
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        if (cookies.isEmpty()) return
        val list = store.computeIfAbsent(url.host) { mutableListOf() }
        synchronized(list) {
            cookies.forEach { incoming ->
                list.removeAll { it.name == incoming.name && it.path == incoming.path }
                if (incoming.expiresAt > System.currentTimeMillis()) {
                    list.add(incoming)
                }
            }
        }
    }

    /** 清除已过期项后按 Cookie 域、路径和安全属性匹配请求。 */
    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        val list = store[url.host] ?: return emptyList()
        val now = System.currentTimeMillis()
        return synchronized(list) {
            list.removeAll { it.expiresAt <= now }
            list.filter { it.matches(url) }
        }
    }

    /** 注销时清空当前传输保存的全部短效 Cookie。 */
    fun clear() {
        store.clear()
    }
}

/** 单次请求已有完整 Cookie 头时只接收响应，避免 OkHttp 用资源 Cookie 覆盖手动合并的 CF Cookie。 */
private class ManualRequestCookieJar(private val delegate: CookieJar) : CookieJar {
    /** 保留同源响应的短效资源 Cookie 更新。 */
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) = delegate.saveFromResponse(url, cookies)

    /** 请求已固定完整 Cookie 头，空列表使 OkHttp 保留该头。 */
    override fun loadForRequest(url: HttpUrl): List<Cookie> = emptyList()
}

/**
 * ADR-01 Android 原生网络传输实现：基于 OkHttp 完整尊重系统代理、VPN 与自签名证书选项，
 * 保存服务端短效资源 Cookie 供图片代理复用，并严格禁止携带认证头的跨源重定向。
 */
class NativeHttpTransport(
    private val allowSelfSignedTls: () -> Boolean = { false },
    @Volatile var authFailureHandlerProvider: ((requestUrl: String, token: String) -> (() -> Unit)?)? = null,
    @Volatile var cfAccessTokenProvider: ((requestUrl: String) -> String?)? = null,
) {
    private val cookieJar = InMemoryCookieJar()
    private val defaultClient: OkHttpClient = buildClient(trustAll = false)
    private val selfSignedClient: OkHttpClient by lazy { buildClient(trustAll = true) }

    /** 复用与用户证书选项对应的客户端，避免每次请求重新建立连接池。 */
    private fun client(): OkHttpClient =
        if (allowSelfSignedTls()) selfSignedClient else defaultClient

    /**
     * 仅为已授权同源请求合并 `Cookie: CF_Authorization=...`（保留 `resource_token`）与 `cf-access-token`；
     * 绝不触碰 `Authorization: Bearer`。
     */
    private fun applyCloudflareAccessHeaders(
        reqBuilder: Request.Builder,
        requestUrl: String,
        explicitCookieHeader: String? = null,
    ) {
        val cfToken = cfAccessTokenProvider?.invoke(requestUrl)?.trim().orEmpty()
        if (cfToken.isEmpty()) return
        val jarCookie = requestUrl.toHttpUrlOrNull()?.let { parsed ->
            cookieJar.loadForRequest(parsed).joinToString("; ") { "${it.name}=${it.value}" }
        }.orEmpty()
        val baseCookie = listOfNotNull(
            jarCookie.takeIf { it.isNotEmpty() },
            explicitCookieHeader?.takeIf { it.isNotBlank() },
        ).joinToString("; ")
        val merged = RustCoreBridge.mergeCloudflareAccessCookie(baseCookie, cfToken)
        if (merged.isNotEmpty()) {
            reqBuilder.header("Cookie", merged)
        }
        reqBuilder.header("cf-access-token", cfToken)
    }

    /** 只通知发起请求时捕获的会话，不能用返回响应时的新会话处理旧 401。 */
    private fun notifyAuthDecision(handler: (() -> Unit)?, status: Int, body: String): String {
        val decision = RustCoreBridge.classifyAuthStatus(status, body)
        if (decision == "logout") handler?.invoke()
        return decision
    }

    /** 发请求前固定失效处理器，登录或实例切换后由仓库判定是否仍有权注销。 */
    private fun authFailureHandler(url: String, token: String?): (() -> Unit)? =
        token?.takeIf { it.isNotBlank() }?.let { authFailureHandlerProvider?.invoke(url, it) }

    /** 释放当前会话短效资源 Cookie。 */
    fun clearCookies() {
        cookieJar.clear()
    }

    /** 导出当前同源内存 Cookie 列表（供 Media3 播放请求与 Vue 插件隔离容器复用，不跨源泄漏）。 */
    fun exportCookieHeader(rawUrl: String): String {
        val parsed = rawUrl.toHttpUrlOrNull() ?: return ""
        val base = cookieJar.loadForRequest(parsed).joinToString("; ") { "${it.name}=${it.value}" }
        val cfToken = cfAccessTokenProvider?.invoke(rawUrl)?.trim().orEmpty()
        return if (cfToken.isNotEmpty()) RustCoreBridge.mergeCloudflareAccessCookie(base, cfToken) else base
    }

    /** 导出单条 `Set-Cookie` 格式字符串列表（供 WebView `CookieManager.setCookie` 逐条写入）。 */
    fun exportSetCookieEntries(rawUrl: String): List<String> {
        val parsed = rawUrl.toHttpUrlOrNull() ?: return emptyList()
        val entries = cookieJar.loadForRequest(parsed).map { c ->
            "${c.name}=${c.value}; Path=${c.path.ifBlank { "/" }}"
        }.toMutableList()
        val cfToken = cfAccessTokenProvider?.invoke(rawUrl)?.trim().orEmpty()
        if (cfToken.isNotEmpty()) {
            entries.removeAll { it.startsWith("CF_Authorization=", ignoreCase = true) }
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
    ): Boolean = withContext(Dispatchers.IO) {
        val onAuthFailure = authFailureHandler(url, token)
        val reqBuilder = Request.Builder().url(url)
        if (!token.isNullOrBlank()) {
            reqBuilder.header("Authorization", "Bearer $token")
        }
        applyCloudflareAccessHeaders(reqBuilder, url)
        val reqBody = body?.toRequestBody(contentType.toMediaType())
        when (method.uppercase()) {
            "POST" -> reqBuilder.post(reqBody ?: "".toRequestBody(contentType.toMediaType()))
            else -> reqBuilder.get()
        }
        val dlClient = client().newBuilder().readTimeout(120, TimeUnit.SECONDS).build()
        dlClient.newCall(reqBuilder.build()).execute().use { resp ->
            if (!resp.isSuccessful) {
                val errBody = resp.body?.string().orEmpty()
                notifyAuthDecision(onAuthFailure, resp.code, errBody)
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
    ): ByteArray? {
        if (maxBytes <= 0L) return null
        val onAuthFailure = if (includeInstanceCredentials) {
            authFailureHandlerOverride ?: authFailureHandler(url, token)
        } else null
        return withContext(Dispatchers.IO) {
            val reqBuilder = Request.Builder().url(url).get()
            if (includeInstanceCredentials) {
                if (!token.isNullOrBlank()) reqBuilder.header("Authorization", "Bearer $token")
                applyCloudflareAccessHeaders(reqBuilder, url)
            }
            val request = reqBuilder.build()
            val call = client().newBuilder().readTimeout(60, TimeUnit.SECONDS).apply {
                // Cookie 本身不区分端口，不能只删除 Bearer 就宣称跨源隔离完成。
                if (!includeInstanceCredentials) cookieJar(CookieJar.NO_COOKIES)
                else if (request.header("Cookie") != null) {
                    cookieJar(ManualRequestCookieJar(this@NativeHttpTransport.cookieJar))
                }
            }.build().newCall(request)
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
                                    if (continuation.isActive) notifyAuthDecision(onAuthFailure, resp.code, body)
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
            .dispatcher(imageDispatcher)
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .addInterceptor { chain ->
                val original = chain.request()
                val reqUrl = original.url.toString()
                val server = serverUrlProvider()
                val token = tokenProvider()
                val isSameOrigin = !server.isNullOrBlank() && RustCoreBridge.containsUrl(server, reqUrl)
                if (isSameOrigin) {
                    val firstResp = chain.proceed(original)
                    val isImageEndpoint =
                        reqUrl.contains("/api/v1/system/img/") ||
                            reqUrl.contains("/api/v1/system/cache/image") ||
                            reqUrl.contains("/api/v1/mediaserver/chapter-image")
                    if (firstResp.code == 401 && isImageEndpoint && !server.isNullOrBlank() && !token.isNullOrBlank()) {
                        firstResp.close()
                        primeMediaSourceCookie(server, token)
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
            // 网络拦截器每一跳执行；应用拦截器只执行首跳，无法隔离重定向凭据。
            .addNetworkInterceptor { chain ->
                val original = chain.request()
                val reqUrl = original.url.toString()
                val server = serverUrlProvider()
                val token = tokenProvider()
                val isSameOrigin = !server.isNullOrBlank() && RustCoreBridge.containsUrl(server, reqUrl)
                val nextReq = if (isSameOrigin) {
                    val rb = original.newBuilder()
                    if (!token.isNullOrBlank()) {
                        rb.header("Authorization", "Bearer $token")
                    }
                    applyCloudflareAccessHeaders(rb, reqUrl, original.header("Cookie"))
                    rb.build()
                } else {
                    original.newBuilder()
                        .removeHeader("Authorization")
                        .removeHeader("Cookie")
                        .removeHeader("cf-access-token")
                        .removeHeader("CF-Access-Client-Id")
                        .removeHeader("CF-Access-Client-Secret")
                        .build()
                }
                chain.proceed(nextReq)
            }
            .build()
    }

    /** 预热或续签同源短效媒体资源 Cookie（供 `/api/v1/system/img/` 与 `/system/cache/image` 401 自动重试使用）。 */
    private fun primeMediaSourceCookie(server: String, token: String) {
        runCatching {
            val primeUrl = "${server.trimEnd('/')}/api/v1/media/source"
            val primeBuilder = Request.Builder()
                .url(primeUrl)
                .header("Authorization", "Bearer $token")
                .header("Accept", "application/json")
            applyCloudflareAccessHeaders(primeBuilder, primeUrl)
            client().newCall(primeBuilder.build()).execute().close()
        }
    }

    /** 执行外部图片直连，失败时按配置回退至当前实例的服务端图片代理接口。 */
    private fun executeExternalWithProxyFallback(
        chain: okhttp3.Interceptor.Chain,
        request: Request,
        reqUrl: String,
        server: String?,
        token: String?,
        externalFallbackUrlProvider: ((externalUrl: String) -> String?)?,
        skipProxyOnNotFound: Boolean,
    ): okhttp3.Response {
        /** 直连失败后只向实例图片代理重试，必要时先续签资源 Cookie。 */
        fun retryViaProxy(): okhttp3.Response {
            val fallbackUrl = externalFallbackUrlProvider?.invoke(reqUrl)
                ?: "${server!!.trimEnd('/')}/api/v1/system/img/1?imgurl=${java.net.URLEncoder.encode(reqUrl, "UTF-8")}&cache=false"
            val fallbackReq = request.newBuilder().url(fallbackUrl).build()
            val retryResp = chain.proceed(fallbackReq)
            if (retryResp.code == 401 && !server.isNullOrBlank() && !token.isNullOrBlank()) {
                retryResp.close()
                primeMediaSourceCookie(server, token)
                return chain.proceed(fallbackReq)
            }
            return retryResp
        }
        return try {
            val directResp = chain.proceed(request)
            if (
                directResp.isSuccessful ||
                (skipProxyOnNotFound && directResp.code == 404) ||
                server.isNullOrBlank() ||
                token.isNullOrBlank()
            ) {
                directResp
            } else {
                directResp.close()
                retryViaProxy()
            }
        } catch (ioe: java.io.IOException) {
            if (server.isNullOrBlank() || token.isNullOrBlank()) throw ioe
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

    /** 构建共享传输客户端；普通 REST、SSE 和附件均禁止自动跟随重定向。 */
    private fun buildClient(trustAll: Boolean): OkHttpClient {
        val builder = OkHttpClient.Builder()
            .cookieJar(cookieJar)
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
        authFailureHandlerOverride: (() -> Unit)? = null,
    ): NativeHttpResponse = withContext(Dispatchers.IO) {
        // 资源请求在仓库锁内固定代次；禁止延迟到 IO 调度后按同 URL/token 重新绑定新会话。
        val onAuthFailure = authFailureHandlerOverride ?: authFailureHandler(url, token)
        val reqBuilder = Request.Builder().url(url)
        if (!token.isNullOrBlank()) {
            reqBuilder.header("Authorization", "Bearer $token")
        }
        extraHeaders.forEach { (k, v) -> reqBuilder.header(k, v) }
        applyCloudflareAccessHeaders(reqBuilder, url, extraHeaders.entries.firstOrNull { it.key.equals("Cookie", ignoreCase = true) }?.value)
        val requestBody = body?.toRequestBody(contentType.toMediaType())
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
                            notifyAuthDecision(onAuthFailure, resp.code, bodyText)
                            NativeHttpResponse(
                                status = resp.code,
                                body = bodyText,
                                headers = resp.headers.names().associateWith { resp.headers[it].orEmpty() },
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
            notifyAuthDecision(onAuthFailure, resp.code, bodyText)
            NativeHttpResponse(
                status = resp.code,
                body = bodyText,
                headers = headersMap,
            )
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
                .post(bodyBuilder.build())
            if (!token.isNullOrBlank()) {
                reqBuilder.header("Authorization", "Bearer $token")
            }
            applyCloudflareAccessHeaders(reqBuilder, url)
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
                            notifyAuthDecision(onAuthFailure, current.code, body)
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
    ): Flow<SseEventFfi> {
        val onAuthFailure = authFailureHandler(url, token)
        return streamSseFrames(url, token, bodyJson, extraHeaders, onAuthFailure, requireEventStream = false)
            .map { it.event }
    }

    /** Agent 使用发起时固定的认证失效处理器，检查 HTTP/MIME 后才交付业务帧。 */
    fun streamAgentSse(
        url: String,
        token: String?,
        bodyJson: String,
        authFailureHandler: () -> Unit,
    ): Flow<NativeAgentSseFrame> = streamSseFrames(
        url, token, bodyJson, mapOf("X-MoviePilot-Agent-Interaction" to "1"),
        authFailureHandler, requireEventStream = true,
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
    ): Flow<NativeAgentSseFrame> = callbackFlow {
        val reqBuilder = Request.Builder()
            .url(url)
            .header("Accept", "text/event-stream")
        if (!token.isNullOrBlank()) {
            reqBuilder.header("Authorization", "Bearer $token")
        }
        extraHeaders.forEach { (k, v) -> reqBuilder.header(k, v) }
        applyCloudflareAccessHeaders(reqBuilder, url, extraHeaders.entries.firstOrNull { it.key.equals("Cookie", ignoreCase = true) }?.value)
        if (bodyJson != null) {
            reqBuilder.post(bodyJson.toRequestBody("application/json; charset=utf-8".toMediaType()))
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
                        val decision = notifyAuthDecision(onAuthFailure, response.code, errorBody)
                        throw IllegalStateException(
                            if (decision == "logout") "登录状态已过期" else "SSE 流式连接失败 (HTTP ${response.code})",
                        )
                    }
                    if (requireEventStream && response.header("Content-Type")
                            ?.substringBefore(';')?.trim()?.equals("text/event-stream", ignoreCase = true) != true) {
                        throw IllegalStateException("智能助手返回了非流式响应，请重新打开会话记录。")
                    }
                    val controlHeader = response.header("X-MoviePilot-Agent-Control")
                    val bodyStream = response.body?.byteStream()
                        ?: throw IllegalStateException("SSE 响应缺少正文")
                    RustCoreBridge.createSseParser().use { parser ->
                        BufferedReader(InputStreamReader(bodyStream, Charsets.UTF_8)).use { reader ->
                            while (true) {
                                val line = reader.readLine() ?: break
                                for (event in parser.pushChunk("$line\n")) {
                                    send(NativeAgentSseFrame(event, controlHeader))
                                }
                            }
                        }
                        for (event in parser.finish()) send(NativeAgentSseFrame(event, controlHeader))
                    }
                }
                close()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                close(failure)
            }
        }
        awaitClose {
            call.cancel()
            reading.cancel()
        }
    }
}
