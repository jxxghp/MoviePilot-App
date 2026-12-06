package com.moviepilot.feature.settings

import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Authenticator
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.net.URI
import java.util.concurrent.TimeUnit

/** 更新操作的阶段；安装器阶段仅表示将交接系统确认页，不代表已安装。 */
enum class AppUpdateStage { CHECKSUM, DOWNLOADING, VERIFYING, INSTALLER }

/** 更新进度；未知响应长度时 totalBytes 为 null，回调可来自后台线程。 */
data class AppUpdateProgress(
    val stage: AppUpdateStage,
    val downloadedBytes: Long = 0L,
    val totalBytes: Long? = null,
)

/** 更新专用的 HTTPS 信任边界；初始地址与每一跳重定向均在发出请求前校验。 */
internal object AppUpdateUrls {
    private val sourceHosts = setOf("github.com", "api.github.com")
    private val redirectHosts = sourceHosts + setOf("release-assets.githubusercontent.com", "objects.githubusercontent.com")

    /** 发布元数据中的资源必须来自原始 GitHub HTTPS 地址，不能预先替换为镜像或 CDN。 */
    fun source(raw: String): HttpUrl = trusted(raw, sourceHosts)

    /** 只有官方发布资源 CDN 可作为重定向目标，禁止降级、认证信息、非标准端口。 */
    fun redirect(url: HttpUrl): HttpUrl = trusted(url.toString(), redirectHosts)

    /** 在 URL 解析器可能抹去空 userinfo 前拒绝认证信息；也适用于相对 Location。 */
    fun requireNoCredentials(raw: String) {
        val uri = try { URI(raw) } catch (_: Exception) { throw IllegalArgumentException("GitHub Release 地址格式无效") }
        require(uri.rawUserInfo == null && '@' !in uri.rawAuthority.orEmpty()) { "GitHub Release 地址不能包含认证信息" }
    }

    /** 统一检查协议、主机、端口和凭据信息，防止解析规范化绕过白名单。 */
    private fun trusted(raw: String, allowed: Set<String>): HttpUrl {
        requireNoCredentials(raw)
        val url = raw.toHttpUrlOrNull()
        require(url != null && url.isHttps && url.host in allowed && url.port == 443 &&
            url.username.isEmpty() && url.password.isEmpty() && '@' !in url.toUri().rawAuthority) {
            "GitHub Release 请求包含非可信 HTTPS 地址"
        }
        return url
    }
}

/** 每次操作使用独立的无凭据客户端；不共享实例 Token、Cookie 或业务拦截器。 */
internal class AppUpdateNetwork(
    proxyUrl: String,
    private val client: OkHttpClient = newClient(proxyUrl),
    // 测试可注入本地地址校验器，生产始终使用上述 GitHub 白名单。
    private val sourceUrl: (String) -> HttpUrl = AppUpdateUrls::source,
    private val redirectUrl: (HttpUrl) -> HttpUrl = AppUpdateUrls::redirect,
) : AutoCloseable {
    /** 读取受大小上限约束的元数据；API 限流响应在读取正文前记录，所有重定向共用总时限。 */
    suspend fun readText(rawUrl: String, maxBytes: Long, rateLimit: AppUpdateRateLimit? = null): String =
        transfer(rawUrl, rateLimit) { response ->
            val output = ByteArrayOutputStream()
            copyBody(response, output, maxBytes, null)
            output.toString(Charsets.UTF_8.name())
        }

    /** 下载受字节上限约束的 APK，支持未知长度并拒绝空文件、截断和超限；任何失败删除目标。 */
    suspend fun download(
        rawUrl: String,
        destination: File,
        maxBytes: Long,
        onProgress: (AppUpdateProgress) -> Unit = {},
    ) {
        try {
            transfer(rawUrl, null) { response ->
                destination.outputStream().use { output ->
                    val count = copyBody(response, output, maxBytes, onProgress)
                    check(count > 0) { "APK 文件为空" }
                }
            }
        } catch (error: Throwable) {
            destination.delete()
            throw error
        }
    }

    /** 逐跳校验后执行有界 GET，绝不自动向白名单之外的主机发送请求。 */
    private suspend fun <T> transfer(rawUrl: String, rateLimit: AppUpdateRateLimit?, read: suspend (Response) -> T): T {
        var current = sourceUrl(rawUrl)
        repeat(MAX_REDIRECTS + 1) { redirectCount ->
            currentCoroutineContext().ensureActive()
            val request = Request.Builder().url(current)
                .header("User-Agent", "MoviePilot-Android-App")
                .header("Accept", if (rateLimit == null) "application/octet-stream" else "application/vnd.github+json")
                // 禁止透明解压，使字节计数、Content-Length 和大小上限针对同一份内容。
                .header("Accept-Encoding", "identity")
                .build()
            val result = withCall(request) { response ->
                val status = response.code
                rateLimit?.recordResponse(status, response.header("Retry-After"), response.header("X-RateLimit-Remaining"), response.header("X-RateLimit-Reset"))
                if (status == 403 || status == 429) rateLimit?.requireAllowed()
                if (status in REDIRECT_CODES) {
                    check(redirectCount < MAX_REDIRECTS) { "GitHub Release 重定向次数超限" }
                    val location = response.header("Location")
                    check(!location.isNullOrBlank()) { "GitHub Release 重定向缺少目标地址" }
                    AppUpdateUrls.requireNoCredentials(location)
                    val next = current.resolve(location) ?: error("GitHub Release 重定向地址无效")
                    TransferResult.Redirect(redirectUrl(next))
                } else {
                    check(status == 200) { "GitHub 请求失败（HTTP $status）" }
                    TransferResult.Value(read(response))
                }
            }
            when (result) {
                is TransferResult.Redirect -> current = result.url
                is TransferResult.Value -> return result.value
            }
        }
        error("GitHub Release 重定向次数超限")
    }

    /** 将协程取消绑定到专用 Call，确保阻塞读取不会拖延关闭 socket。 */
    private suspend fun <T> withCall(request: Request, read: suspend (Response) -> T): T = coroutineScope {
        val call = client.newCall(request)
        // 取消监听器只执行 Call.cancel；Unconfined 使父任务取消时立即关闭 socket，
        // 不等待被阻塞的 IO dispatcher 空闲，也不依赖仅能中断线程的 withTimeout。
        val cancellation = launch(Dispatchers.Unconfined, start = CoroutineStart.UNDISPATCHED) {
            try { awaitCancellation() } finally { call.cancel() }
        }
        try {
            val response = runInterruptible(Dispatchers.IO) { call.execute() }
            response.use { read(it) }
        } catch (error: Throwable) {
            // Call.cancel() 会让阻塞读抛 SocketException；必须还原协程取消，
            // 避免普通 IO 异常覆盖 TimeoutCancellationException 并误报下载失败。
            currentCoroutineContext().ensureActive()
            if (error is IOException) throw AppUpdateNetworkException()
            throw error
        } finally {
            cancellation.cancel()
        }
    }

    /** 以相同字节口径实施大小限制、完整性检查和单调下载进度。 */
    private suspend fun copyBody(
        response: Response,
        output: OutputStream,
        maxBytes: Long,
        onProgress: ((AppUpdateProgress) -> Unit)?,
    ): Long {
        require(maxBytes > 0) { "响应大小上限无效" }
        val body = response.body ?: error("GitHub 返回了空响应")
        val length = body.contentLength().takeIf { it >= 0 }
        check(length == null || length <= maxBytes) { "GitHub 响应超出大小限制" }
        val context = currentCoroutineContext()
        onProgress?.invoke(AppUpdateProgress(AppUpdateStage.DOWNLOADING, 0, length))
        return runInterruptible(Dispatchers.IO) {
            var total = 0L
            body.byteStream().use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    context.ensureActive()
                    val count = input.read(buffer)
                    if (count < 0) break
                    check(count.toLong() <= maxBytes - total) { "GitHub 响应超出大小限制" }
                    output.write(buffer, 0, count)
                    total += count
                    onProgress?.invoke(AppUpdateProgress(AppUpdateStage.DOWNLOADING, total, length))
                }
            }
            context.ensureActive()
            check(length == null || total == length) { "GitHub 下载不完整" }
            total
        }
    }

    /** 单个操作完成后关闭专用连接池，绝不影响业务客户端或系统代理配置。 */
    override fun close() {
        client.dispatcher.cancelAll()
        client.connectionPool.evictAll()
        client.dispatcher.executorService.shutdown()
    }

    /** 区分已验证的重定向与最终响应结果，避免读取或请求未经验证的下一跳。 */
    private sealed interface TransferResult<out T> {
        /** 下一次请求前已经通过可信地址校验的重定向。 */
        data class Redirect(val url: HttpUrl) : TransferResult<Nothing>
        /** 最终响应经有界读取后产生的操作结果。 */
        data class Value<T>(val value: T) : TransferResult<T>
    }

    companion object {
        private const val MAX_REDIRECTS = 5
        private val REDIRECT_CODES = setOf(301, 302, 303, 307, 308)

        /** 不调用 proxy(NO_PROXY)，默认路由继续遵守系统代理及 VPN。 */
        internal fun newClient(rawProxyUrl: String): OkHttpClient {
            val proxy = AppUpdateProxy.toProxy(AppUpdateProxy.normalize(rawProxyUrl))
            return OkHttpClient.Builder()
                .apply { if (proxy != null) proxy(proxy) }
                .cookieJar(CookieJar.NO_COOKIES)
                .authenticator(Authenticator.NONE)
                .proxyAuthenticator(Authenticator.NONE)
                .followRedirects(false)
                .followSslRedirects(false)
                .retryOnConnectionFailure(false)
                .connectTimeout(20, TimeUnit.SECONDS)
                .readTimeout(60, TimeUnit.SECONDS)
                .callTimeout(10, TimeUnit.MINUTES)
                .build()
        }
    }
}

/** 安装前验证失败的类别，供前台精确呈现且不暴露路径、证书内容或远端地址。 */
enum class AppUpdateVerificationFailure { CHECKSUM_MANIFEST, CHECKSUM, INVALID_APK, PACKAGE_NAME, VERSION, SIGNATURE }

/** 安装前校验失败；消息均为固定安全文案，所有类别都会触发临时 APK 清理。 */
class AppUpdateVerificationException(val failure: AppUpdateVerificationFailure) : IllegalStateException(
    when (failure) {
        AppUpdateVerificationFailure.CHECKSUM_MANIFEST -> "SHA256SUMS 中没有唯一的安装包校验值"
        AppUpdateVerificationFailure.CHECKSUM -> "安装包 SHA256 校验失败，已删除下载文件"
        AppUpdateVerificationFailure.INVALID_APK -> "下载文件不是有效 APK，已删除下载文件"
        AppUpdateVerificationFailure.PACKAGE_NAME -> "APK 包名与当前客户端不一致，已删除下载文件"
        AppUpdateVerificationFailure.VERSION -> "APK 版本与 Release 标签不一致，已删除下载文件"
        AppUpdateVerificationFailure.SIGNATURE -> "APK 签名与当前安装版本不一致，已删除下载文件"
    },
)

/** 整次更新超过总时限；独立于 CancellationException，UI 可与用户主动取消明确区分。 */
class AppUpdateTimeoutException : IOException("更新操作超时，请检查网络或更新代理后重试")

/** 更新网络失败的脱敏异常；不携带代理地址、重定向签名参数或底层异常 cause。 */
class AppUpdateNetworkException : IOException("更新网络连接失败，请检查网络或更新代理后重试")

/** 总时限覆盖排队、所有请求和重定向、校验及安装交接，而非逐次重置请求计时。 */
internal suspend fun <T> appUpdateWithinDeadline(timeoutMillis: Long, block: suspend () -> T): T {
    // 包装结果，避免 T 本身为 null 时被误判；外层任务取消不被 withTimeoutOrNull 吞掉。
    val result = withTimeoutOrNull(timeoutMillis) { AppUpdateDeadlineResult(block()) }
        ?: throw AppUpdateTimeoutException()
    return result.value
}

/** 区分可空操作结果与本次 deadline 到期。 */
private data class AppUpdateDeadlineResult<T>(val value: T)

/** 独占随机 APK；交接前失败立即删除，交接后由安装器结果或过期回收释放。 */
internal suspend fun <T> withAppUpdateTemporaryApk(directory: File, block: suspend (File) -> T): T {
    val file = AppUpdateApkCache.create(directory)
    var handedOff = false
    try {
        val result = block(file)
        currentCoroutineContext().ensureActive()
        handedOff = true
        return result
    } finally {
        if (!handedOff) AppUpdateApkCache.releaseDownload(file)
    }
}
