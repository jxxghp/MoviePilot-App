package com.moviepilot.media

import com.moviepilot.media.engine.LoopbackAuthProxy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.Closeable
import java.io.IOException
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 外部播放器的一次本机取流会话：上游地址与鉴权仅留在 App 内存中，外部应用只得到随机环回路径。
 * 复用内播同源/TLS 隔离，交接前真实探测媒体字节；不支持的清单与光盘源由界面明确回退内播。
 */
internal class ExternalPlaybackSession private constructor(
    val request: MediaPlaybackRequest,
    private val client: OkHttpClient,
    private val proxy: LoopbackAuthProxy,
) : Closeable {
    val id: String = UUID.randomUUID().toString()
    val url: String get() = proxy.streamUrl
    private val closed = AtomicBoolean(false)

    /** 正在传输的连接不计入空闲，支持外部播放器的长连接与多次 Range 拖动。 */
    fun isIdleFor(timeoutMs: Long): Boolean = proxy.isIdleFor(timeoutMs)

    /** 撤销本机会话及所有上游连接，使先前交出的地址立即失效。 */
    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        proxy.close()
        releaseClient(client)
    }

    /** 创建、校验与释放上游传输资源；不向调用方暴露包含凭据的错误文本。 */
    companion object {
        /** 按已解析的直连/代理顺序尝试真实取流，取消时也回收尚未交接的连接与监听端口。 */
        suspend fun open(request: MediaPlaybackRequest): ExternalPlaybackSession {
            var prepared: ExternalPlaybackSession? = null
            try {
                return withContext(Dispatchers.IO) {
                    val name = request.fileName.orEmpty().substringBefore('?').lowercase()
                    if (name.endsWith(".iso") || name.endsWith(".bdmv")) throw IOException("不支持外部播放的光盘源")
                    val origin = request.originUrl.ifBlank { request.url }
                    val originHeaders = request.sameOriginHeaders.ifEmpty {
                        request.headers.takeIf { PlaybackHttpDataSource.isSameOriginHostPort(origin, request.url) }.orEmpty()
                    }
                    val activeHeaders = request.streamHeaders.ifEmpty {
                        request.headers.takeUnless { PlaybackHttpDataSource.isSameOriginHostPort(origin, request.url) }.orEmpty()
                    }
                    val routes = buildList {
                        add(request.url to activeHeaders)
                        request.fallbackRoutes.forEach { add(it.url to it.headers) }
                        request.proxyFallbackUrl?.let { add(it to emptyMap()) }
                    }.distinctBy { it.first }
                    for ((url, headers) in routes) {
                        currentCoroutineContext().ensureActive()
                        val parsed = url.toHttpUrlOrNull() ?: continue
                        if (parsed.encodedPath.lowercase().let { it.endsWith(".iso") || it.endsWith(".bdmv") }) continue
                        val client = PlaybackHttpDataSource.createOkHttpClient(
                            originUrl = origin,
                            headers = originHeaders,
                            allowSelfSignedTls = request.allowSelfSignedTls,
                            streamUrl = url,
                            streamHeaders = headers,
                        )
                        var adopted = false
                        try {
                            if (!probeMedia(client, url)) continue
                            currentCoroutineContext().ensureActive()
                            val session = ExternalPlaybackSession(request, client, LoopbackAuthProxy(client, url, mainPlaylist = request.isHlsVariant))
                            prepared = session
                            adopted = true
                            return@withContext session
                        } finally {
                            if (!adopted) releaseClient(client)
                        }
                    }
                    throw IOException("没有可交接的外部播放流")
                }
            } catch (error: Throwable) {
                // withContext 返回资源时也可能因取消而丢弃结果，必须从外层回收已创建的会话。
                prepared?.close()
                throw error
            }
        }

        /** 只读取小段真实响应，拒绝鉴权错误体、分段清单和空响应，绝不复制完整影片。 */
        private fun probeMedia(client: OkHttpClient, url: String): Boolean = try {
            val request = Request.Builder().url(url).header("Range", "bytes=0-1023").build()
            client.newCall(request).execute().use { response ->
                if (response.code != 200 && response.code != 206) return false
                val type = response.header("Content-Type").orEmpty().substringBefore(';').trim().lowercase()
                if (type.isNotEmpty() && !type.startsWith("video/") && !type.startsWith("audio/") &&
                    type !in setOf("application/octet-stream", "binary/octet-stream", "application/ogg")
                ) return false
                val prefix = response.peekBody(512).bytes()
                if (prefix.isEmpty()) return false
                val text = prefix.toString(Charsets.UTF_8).trimStart('\uFEFF', ' ', '\t', '\r', '\n').lowercase()
                listOf("{", "[", "#extm3u", "<?xml", "<mpd", "<html", "<!doctype").none { text.startsWith(it) }
            }
        } catch (_: IOException) {
            false
        }

        /** 仅释放本次独立客户端的线程与连接池，不触碰实例网络客户端。 */
        private fun releaseClient(client: OkHttpClient) {
            client.dispatcher.cancelAll()
            client.connectionPool.evictAll()
            client.dispatcher.executorService.shutdown()
        }
    }
}
