package com.moviepilot.media.bluray

import android.util.Log
import com.moviepilot.rustbridge.DirectHttp
import com.moviepilot.rustbridge.MediaPlaybackManifestDto
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.URI
import java.net.URLEncoder
import java.util.Locale

/** 直连 Emby 探测到的蓝光信息。 */
data class BlurayProbeResult(
    val isBluray: Boolean,
    val isIso: Boolean,
    val path: String?,
)

/**
 * 直连 Emby 查询条目的 Path / VideoType，判断是否为蓝光原盘。
 * 详情页预检与发现页「继续观看」角标共用同一套判定。
 */
object BlurayProbe {
    /** 直链只提供盘型提示，不能作为媒体服务器地址或菜单文件路径使用。 */
    suspend fun probe(itemId: String, manifest: MediaPlaybackManifestDto): BlurayProbeResult? =
        withContext(Dispatchers.IO) {
            val contentUrl = manifest.contentUrl
            if (isIsoTarget(manifest.strmUrl) || isIsoTarget(contentUrl) || isIsoTarget(manifest.fileName)) {
                if (manifest.activeRouteKind == "strm_direct" || discExtension(manifest.fileName) == "strm") {
                    return@withContext BlurayProbeResult(true, true, null)
                }
            }
            if (contentUrl.isBlank() || manifest.activeRouteKind == "strm_direct") return@withContext null
            val uri = runCatching { URI(contentUrl) }.getOrNull() ?: return@withContext null
            val origin = buildString {
                append(uri.scheme ?: "http")
                append("://")
                append(uri.rawAuthority.orEmpty())
            }
            if (origin.endsWith("://")) return@withContext null
            val contentPath = uri.path.orEmpty()
            val videoMarker = contentPath.indexOf("/Videos/", ignoreCase = true)
            val prefix = if (videoMarker > 0) contentPath.substring(0, videoMarker) else ""
            val bases = listOf(origin + prefix, "$origin/emby", origin).distinct()
            val headers = manifest.headers + manifest.streamHeaders
            val encodedId = URLEncoder.encode(itemId, "UTF-8")
            for (base in bases) {
                val url = "$base/Items?Ids=$encodedId&Fields=Path,VideoType,MediaSources"
                val json = runCatching { httpGetJson(url, headers) }.getOrNull() ?: continue
                val item = json.optJSONArray("Items")?.optJSONObject(0) ?: continue
                val source = item.optJSONArray("MediaSources")?.optJSONObject(0)
                val path = item.optString("Path").ifBlank { source?.optString("Path").orEmpty() }.ifBlank { null }
                val videoType = item.optString("VideoType").ifBlank { source?.optString("VideoType").orEmpty() }
                val container = source?.optString("Container").orEmpty()
                val presence = classify(path, videoType, container)
                Log.i(
                    "BlurayProbe",
                    "probe item=$itemId videoType=$videoType container=$container " +
                        "path=${maskPath(path)} isBluray=${presence.isBluray}",
                )
                return@withContext presence
            }
            Log.i("BlurayProbe", "probe item=$itemId no emby item response")
            null
        }

    /** 直连媒体服务器获取盘型信息，禁止自动重定向。 */
    private fun httpGetJson(url: String, headers: Map<String, String>): JSONObject? {
        val conn = DirectHttp.openConnection(url).apply {
            requestMethod = "GET"
            instanceFollowRedirects = false
            connectTimeout = 5_000
            readTimeout = 8_000
            setRequestProperty("Accept", "application/json")
            headers.forEach { (key, value) -> runCatching { setRequestProperty(key, value) } }
        }
        return try {
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            if (code !in 200..299) {
                Log.i("BlurayProbe", "probe http=$code $url body=${text.take(160)}")
                null
            } else {
                JSONObject(text)
            }
        } finally {
            conn.disconnect()
        }
    }

    private fun maskPath(path: String?): String? =
        path?.replace(Regex("(://[^/:]+):[^@/]*@"), "$1:***@")

    private fun classify(path: String?, videoType: String, container: String): BlurayProbeResult {
        val type = videoType.lowercase(Locale.US)
        val normalizedContainer = container.lowercase(Locale.US)
        val normalized = path?.replace('\\', '/')
        val isIso = type == "iso" || normalized?.lowercase(Locale.US)?.endsWith(".iso") == true
        val lastSegment = normalized?.trimEnd('/')?.substringAfterLast('/').orEmpty()
        val isFolderPath = lastSegment.isNotBlank() && !lastSegment.contains('.')
        // Emby 对目录盘通常返回 container=bluray，部分服务器也会返回 m2ts/bdmv。
        val isBlurayContainer = normalizedContainer == "bluray" || normalizedContainer == "bdmv" ||
            (normalizedContainer in setOf("m2ts", "mts") && isFolderPath)
        val isBluray = isIso || type == "bluray" || isBlurayContainer ||
            normalized?.contains("/BDMV", ignoreCase = true) == true
        return BlurayProbeResult(isBluray = isBluray, isIso = isIso, path = path)
    }
}
