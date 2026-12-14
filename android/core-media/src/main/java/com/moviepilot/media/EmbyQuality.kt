package com.moviepilot.media

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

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
