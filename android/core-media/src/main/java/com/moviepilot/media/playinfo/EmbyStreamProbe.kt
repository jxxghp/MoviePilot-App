package com.moviepilot.media.playinfo

import com.moviepilot.media.MediaPlaybackRequest
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * Emby / Jellyfin 静态流信息：原生内核拿不到 DV Profile、HDR10+、位深、声道布局，
 * 这里直连服务器的 PlaybackInfo 补一次，失败就返回 null，面板对应行继续显示占位符。
 *
 * 只在面板首次打开时拉取，并按 服务器+条目+媒体源 缓存，避免每次打开都打服务器。
 */
data class EmbyStreamInfo(
    val container: String? = null,
    val videoRangeType: String? = null,
    val dvProfile: Int? = null,
    val dvLevel: Int? = null,
    val hdr10Plus: Boolean = false,
    val videoBitDepth: Int? = null,
    val videoBitRate: Long? = null,
    val frameRate: Double? = null,
    val colorTransfer: String? = null,
    val colorPrimaries: String? = null,
    val channelLayout: String? = null,
    val audioBitDepth: Int? = null,
    val audioSpatialFormat: String? = null,
)

private val embyInfoCache = ConcurrentHashMap<String, EmbyStreamInfo>()

/** 取当前条目的 Emby 静态流信息；非 Emby/Jellyfin、缺条目 id 或请求失败时返回 null。 */
suspend fun fetchEmbyStreamInfo(request: MediaPlaybackRequest): EmbyStreamInfo? {
    if (request.server.isBlank() || request.itemId.isBlank()) return null
    val serverType = request.serverType.lowercase()
    if (serverType.isNotBlank() && serverType !in setOf("emby", "jellyfin")) return null
    val cacheKey = "${request.server}|${request.itemId}|${request.mediaSourceId}"
    embyInfoCache[cacheKey]?.let { return it }
    return withContext(Dispatchers.IO) {
        val info = runCatching { probe(request) }.getOrNull()
        if (info != null) embyInfoCache[cacheKey] = info
        info
    }
}

private fun probe(request: MediaPlaybackRequest): EmbyStreamInfo? {
    val uri = runCatching { java.net.URI(request.url) }.getOrNull() ?: return null
    val origin = buildString {
        append(uri.scheme ?: "http")
        append("://")
        append(uri.rawAuthority.orEmpty())
    }
    if (origin.endsWith("://")) return null
    val contentPath = uri.path.orEmpty()
    val marker = listOf("/Videos/", "/Items/")
        .map { contentPath.indexOf(it, ignoreCase = true) }
        .filter { it > 0 }
        .minOrNull()
    val prefix = if (marker != null) contentPath.substring(0, marker) else ""
    val bases = listOf(origin + prefix, "$origin/emby", origin).distinct()
    val headers = request.headers + request.sameOriginHeaders + request.streamHeaders
    for (base in bases) {
        val json = httpGetJson("$base/Items/${request.itemId}/PlaybackInfo", headers) ?: continue
        val source = pickSource(json, request.mediaSourceId) ?: continue
        return parseSource(source)
    }
    return null
}

private fun pickSource(json: JSONObject, mediaSourceId: String): JSONObject? {
    val sources = json.optJSONArray("MediaSources") ?: return null
    val items = (0 until sources.length()).mapNotNull { sources.optJSONObject(it) }
    if (items.isEmpty()) return null
    return items.firstOrNull { it.optString("Id") == mediaSourceId } ?: items.first()
}

private fun parseSource(source: JSONObject): EmbyStreamInfo {
    val streams = source.optJSONArray("MediaStreams") ?: return EmbyStreamInfo()
    val video = (0 until streams.length())
        .mapNotNull { streams.optJSONObject(it) }
        .firstOrNull { it.optString("Type").equals("Video", ignoreCase = true) }
    val audio = (0 until streams.length())
        .mapNotNull { streams.optJSONObject(it) }
        .firstOrNull { it.optString("Type").equals("Audio", ignoreCase = true) }
    return EmbyStreamInfo(
        container = source.optString("Container").takeIf { it.isNotBlank() },
        videoRangeType = video?.optString("VideoRangeType")?.takeIf { it.isNotBlank() }
            ?: video?.optString("VideoRange")?.takeIf { it.isNotBlank() },
        dvProfile = video?.optInt("DvProfile", 0)?.takeIf { it > 0 },
        dvLevel = video?.optInt("DvLevel", 0)?.takeIf { it > 0 },
        hdr10Plus = video?.optBoolean("Hdr10PlusPresentFlag", false) == true,
        videoBitDepth = video?.optInt("BitDepth", 0)?.takeIf { it > 0 },
        videoBitRate = video?.optLong("BitRate", 0L)?.takeIf { it > 0 },
        frameRate = video?.optDouble("AverageFrameRate", 0.0)?.takeIf { it > 0 }
            ?: video?.optDouble("RealFrameRate", 0.0)?.takeIf { it > 0 },
        colorTransfer = video?.optString("ColorTransfer")?.takeIf { it.isNotBlank() },
        colorPrimaries = video?.optString("ColorPrimaries")?.takeIf { it.isNotBlank() },
        channelLayout = audio?.optString("ChannelLayout")?.takeIf { it.isNotBlank() },
        audioBitDepth = audio?.optInt("BitDepth", 0)?.takeIf { it > 0 },
        audioSpatialFormat = audio?.optString("AudioSpatialFormat")?.takeIf {
            it.isNotBlank() && !it.equals("None", ignoreCase = true)
        },
    )
}

private fun httpGetJson(url: String, headers: Map<String, String>): JSONObject? {
    val connection = (URL(url).openConnection() as HttpURLConnection).apply {
        requestMethod = "GET"
        connectTimeout = 4_000
        readTimeout = 6_000
        setRequestProperty("Accept", "application/json")
        headers.forEach { (key, value) -> runCatching { setRequestProperty(key, value) } }
    }
    return try {
        if (connection.responseCode !in 200..299) return null
        val text = connection.inputStream.bufferedReader().use { it.readText() }
        JSONObject(text)
    } catch (_: Exception) {
        null
    } finally {
        connection.disconnect()
    }
}
