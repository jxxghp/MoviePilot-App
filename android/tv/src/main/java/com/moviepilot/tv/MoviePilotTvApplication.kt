package com.moviepilot.tv

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.disk.DiskCache
import coil.memory.MemoryCache
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import java.io.File

/** Android TV 独立应用入口，配置共享会话认证与海报磁盘缓存。 */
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
