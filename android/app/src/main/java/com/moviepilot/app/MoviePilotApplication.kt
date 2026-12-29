package com.moviepilot.app

import android.app.Application
import android.net.Uri
import android.util.Base64
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.decode.DataSource
import coil.decode.ImageDecoderDecoder
import coil.decode.ImageSource
import coil.disk.DiskCache
import coil.fetch.FetchResult
import coil.fetch.Fetcher
import coil.fetch.SourceResult
import coil.memory.MemoryCache
import coil.request.Options
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import okio.Buffer

/**
 * MoviePilot 进程级应用容器：Activity、前台服务和 WorkManager 在同一进程内共享认证会话与 Coil 图片管线。
 * 将 [ImageLoaderFactory] 提升至 Application 级别，避免旋转、深浅色切换或折叠屏重建 Activity 时清空位图缓存与重建连接池。
 */
class MoviePilotApplication : Application(), ImageLoaderFactory {
    val repository: MoviePilotRepository by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        MoviePilotRepository.shared(this)
    }

    /** 进程级共享 Coil [ImageLoader]：注入同源鉴权、Cookie 复用 OkHttpClient 与 `data:image` Base64 解码器。 */
    override fun newImageLoader(): ImageLoader =
        ImageLoader.Builder(this)
            .okHttpClient {
                repository.transport.buildImageClient(
                    serverUrlProvider = { (repository.session.value as? SessionState.Authenticated)?.serverUrl },
                    tokenProvider = { (repository.session.value as? SessionState.Authenticated)?.token },
                    externalFallbackUrlProvider = { externalUrl -> repository.buildExternalImageFallbackUrl(externalUrl) },
                )
            }
            .components {
                // API 29+ 使用平台逐帧解码 GIF / 动态 WebP，复用现有鉴权与缓存。
                add(ImageDecoderDecoder.Factory())
                add(
                    Fetcher.Factory<Uri> { data, options, _ ->
                        val raw = data.toString()
                        if (raw.startsWith("data:image/")) Base64DataUriFetcher(raw, options) else null
                    },
                )
                add(
                    Fetcher.Factory<String> { data, options, _ ->
                        if (data.startsWith("data:image/")) Base64DataUriFetcher(data, options) else null
                    },
                )
            }
            .memoryCache {
                MemoryCache.Builder(this)
                    .maxSizePercent(0.25)
                    .build()
            }
            .diskCache {
                DiskCache.Builder()
                    .directory(cacheDir.resolve("image_cache"))
                    .maxSizeBytes(256L * 1024L * 1024L)
                    .build()
            }
            .respectCacheHeaders(false)
            .allowRgb565(true)
            .crossfade(120)
            .build()
}

/** 支持 `data:image/...;base64,...` 内联头像与 PT 站点 Favicon 直接由 Coil 渲染。 */
private class Base64DataUriFetcher(
    private val dataUri: String,
    private val options: Options,
) : Fetcher {
    /** 保留内联图片字节与 MIME，由同一个 Coil 解码器处理静态和动画。 */
    override suspend fun fetch(): FetchResult {
        val commaIdx = dataUri.indexOf(',')
        val header = if (commaIdx > 0) dataUri.substring(5, commaIdx) else "image/png"
        val mime = header.substringBefore(';').ifBlank { "image/png" }
        val payload = if (commaIdx > 0) dataUri.substring(commaIdx + 1) else ""
        require(payload.length <= 8 * 1024 * 1024 * 4 / 3 + 4) { "Image response exceeds limit" }
        val bytes = Base64.decode(payload, Base64.DEFAULT)
        require(bytes.size <= 8 * 1024 * 1024) { "Image response exceeds limit" }
        return SourceResult(
            source = ImageSource(Buffer().write(bytes), options.context),
            mimeType = mime,
            dataSource = DataSource.MEMORY,
        )
    }
}
