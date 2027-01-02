package com.moviepilot.tv

import android.app.Application
import android.net.Uri
import android.util.Base64
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.decode.DataSource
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
import java.io.File

/** Android TV 独立应用入口，配置共享会话认证、内联头像解码与海报磁盘缓存。 */
class MoviePilotTvApplication : Application(), ImageLoaderFactory {
    override fun newImageLoader(): ImageLoader {
        val repo = MoviePilotRepository.shared(this)
        return ImageLoader.Builder(this)
            .okHttpClient {
                repo.transport.buildImageClient(
                    serverUrlProvider = { (repo.session.value as? SessionState.Authenticated)?.serverUrl },
                    tokenProvider = { (repo.session.value as? SessionState.Authenticated)?.token },
                    externalFallbackUrlProvider = { externalUrl -> repo.buildExternalImageFallbackUrl(externalUrl) },
                )
            }
            .components {
                add(
                    Fetcher.Factory<Uri> { data, options, _ ->
                        val raw = data.toString()
                        if (isBase64ImageDataUri(raw)) TvBase64DataUriFetcher(raw, options) else null
                    },
                )
                add(
                    Fetcher.Factory<String> { data, options, _ ->
                        if (isBase64ImageDataUri(data)) TvBase64DataUriFetcher(data, options) else null
                    },
                )
            }
            .memoryCache {
                MemoryCache.Builder(this)
                    .maxSizePercent(0.22)
                    .build()
            }
            .diskCache {
                DiskCache.Builder()
                    .directory(File(cacheDir, "tv_image_cache"))
                    .maxSizeBytes(192L * 1024L * 1024L)
                    .build()
            }
            .respectCacheHeaders(false)
            .allowRgb565(true)
            .crossfade(220)
            .build()
    }
}

/** 仅接受带 `;base64,` 标记的内联图片 URI，避免把纯文本 SVG 等非 Base64 data URI 误交由 Base64 解码。 */
internal fun isBase64ImageDataUri(raw: String): Boolean {
    if (!raw.startsWith("data:image/", ignoreCase = true)) return false
    val commaIdx = raw.indexOf(',')
    if (commaIdx <= 11) return false
    return raw.substring(5, commaIdx).contains(";base64", ignoreCase = true)
}

/** 支持 MoviePilot 服务端返回的 `data:image/...;base64,...` 内联用户头像直接由 Coil 渲染。 */
private class TvBase64DataUriFetcher(
    private val dataUri: String,
    private val options: Options,
) : Fetcher {
    override suspend fun fetch(): FetchResult {
        val commaIdx = dataUri.indexOf(',')
        val header = if (commaIdx > 0) dataUri.substring(5, commaIdx) else "image/png;base64"
        require(header.contains(";base64", ignoreCase = true)) { "Unsupported non-base64 data URI" }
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
