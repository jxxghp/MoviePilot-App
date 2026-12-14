package com.moviepilot.media

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request

/** 只接受同一服务器、同一影片版本的新直连会话。 */
internal fun freshEmbyRoute(previous: String, candidate: String): Boolean {
    val old = previous.toHttpUrlOrNull() ?: return false
    val next = candidate.toHttpUrlOrNull() ?: return false
    return old.newBuilder().query(null).fragment(null).build() == next.newBuilder().query(null).fragment(null).build() &&
        old.queryParameter("MediaSourceId") == next.queryParameter("MediaSourceId") &&
        old.queryParameter("PlaySessionId") != next.queryParameter("PlaySessionId") &&
        embyQualityUrl(candidate, EmbyQuality.HD, "") != null
}

/** 从当前转码地址提取精确的停止目标，禁止对缺少会话标识的设备发起清理。 */
internal fun stopEmbyEncodingRequest(activeUrl: String): Request? {
    val source = activeUrl.toHttpUrlOrNull() ?: return null
    val path = source.pathSegments
    if (path.size < 3 || !path[path.size - 3].equals("Videos", true) || path.last() != "master.m3u8") return null
    val device = source.queryParameter("DeviceId")?.takeIf { it.isNotBlank() } ?: return null
    val session = source.queryParameter("PlaySessionId")?.takeIf { it.isNotBlank() } ?: return null
    val url = source.newBuilder().query(null).fragment(null)
        .removePathSegment(path.lastIndex)
        .setPathSegment(path.lastIndex - 1, "ActiveEncodings")
        .addQueryParameter("DeviceId", device)
        .addQueryParameter("PlaySessionId", session)
        .build()
    return Request.Builder().url(url).delete().build()
}

/** 直连视频的输出上限。 */
internal enum class EmbyQuality(val label: String, val height: Int, val mbps: Int) {
    ORIGINAL("原画", 0, 0),
    FULL_HD("1080p · 8 Mbps", 1080, 8),
    HD("720p · 4 Mbps", 720, 4),
    SD("480p · 2 Mbps", 480, 2),
}

/** 从直连视频构造同源 HLS 地址，保留反代前缀和媒体版本，认证由播放网络层处理。 */
internal fun embyQualityUrl(url: String, quality: EmbyQuality, deviceId: String): String? {
    val source = url.toHttpUrlOrNull() ?: return null
    val path = source.pathSegments
    if (path.size < 3 || !path[path.size - 3].equals("Videos", true) ||
        path[path.size - 2].isBlank() || !path.last().equals("stream", true)
    ) return null
    val mediaId = source.queryParameter("MediaSourceId")?.takeIf { it.isNotBlank() } ?: return null
    if (quality == EmbyQuality.ORIGINAL) return url
    val sessionId = source.queryParameter("PlaySessionId")?.takeIf { it.isNotBlank() } ?: return null
    return source.newBuilder().setPathSegment(path.lastIndex, "master.m3u8")
        .query(null).fragment(null)
        .addQueryParameter("MediaSourceId", mediaId)
        .addQueryParameter("DeviceId", deviceId)
        .addQueryParameter("PlaySessionId", sessionId)
        .addQueryParameter("VideoCodec", "h264")
        .addQueryParameter("AudioCodec", "aac")
        .addQueryParameter("VideoBitrate", (quality.mbps * 1_000_000).toString())
        .addQueryParameter("AudioBitrate", "128000")
        .addQueryParameter("MaxWidth", (quality.height * 16 / 9).toString())
        .addQueryParameter("MaxHeight", quality.height.toString())
        .addQueryParameter("EnableAutoStreamCopy", "false")
        .addQueryParameter("AllowVideoStreamCopy", "false")
        .addQueryParameter("SegmentContainer", "ts")
        .addQueryParameter("TranscodeReasons", "ContainerBitrateExceedsLimit")
        .build().toString()
}
