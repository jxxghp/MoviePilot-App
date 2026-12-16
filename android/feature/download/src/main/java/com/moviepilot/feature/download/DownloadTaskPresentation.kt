package com.moviepilot.feature.download

import com.moviepilot.rustbridge.DownloadTaskDto
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor

/** 下载管理卡片的纯展示投影；字段顺序和规则与网页版 DownloadingCard 保持一致。 */
internal data class DownloadTaskPresentation(
    val title: String,
    val torrentTitle: String?,
    val titleMeta: String,
    val mediaType: String,
    val size: String,
    val sourceSite: String,
    val poster: String?,
    val progress: Float,
    val progressText: String,
    val isDownloading: Boolean,
    val stateText: String,
    val remainingTime: String?,
    val downloadSpeed: String,
    val uploadSpeed: String,
    val hasDownloadSpeed: Boolean,
    val hasUploadSpeed: Boolean,
)

/** 只消费后端已识别的信息，不重新猜测种子名，也不将 ETA 当成下载状态。 */
internal fun DownloadTaskDto.cardPresentation(unknownTitle: String = "未知"): DownloadTaskPresentation {
    val mediaTitle = media?.title.orEmpty()
    val title = mediaTitle.ifEmpty { name.ifEmpty { this.title.ifEmpty { unknownTitle } } }
    val episode = listOf(
        media?.season.orEmpty() to (media?.seasonIsEmptyArray == true),
        media?.episode.orEmpty() to (media?.episodeIsEmptyArray == true),
    ).filter { (text, emptyArray) -> text.isNotEmpty() || emptyArray }
        .joinToString(" ") { it.first }.ifEmpty { seasonEpisode }
    val type = media?.type.orEmpty().trim()
    val typeText = when (type.lowercase(Locale.ROOT)) {
        "电影", "movie" -> "电影"
        "电视剧", "tv" -> "电视剧"
        "音乐", "music" -> "音乐"
        "" -> when {
            media?.season?.isNotEmpty() == true || media?.episode?.isNotEmpty() == true ||
                media?.seasonIsEmptyArray == true || media?.episodeIsEmptyArray == true ||
                seasonEpisode.isNotEmpty() -> "电视剧"
            mediaTitle.isNotEmpty() -> "电影"
            else -> ""
        }
        else -> type
    }
    val value = progress.takeIf(Double::isFinite)?.coerceIn(0.0, 100.0) ?: 0.0
    val downloading = state == "downloading"
    val remaining = leftTime.trim().takeIf { downloading && it.isNotEmpty() && it != "--" }
    return DownloadTaskPresentation(
        title = title,
        torrentTitle = this.title.takeIf { it.isNotEmpty() && it != title },
        titleMeta = listOf(year.trim(), episode).filter(String::isNotEmpty).joinToString(" · "),
        mediaType = typeText,
        size = downloadCardFileSize(size),
        sourceSite = siteName.ifEmpty { media?.siteName.orEmpty() }.trim().ifEmpty { trackerHost },
        poster = media?.poster?.takeIf(String::isNotBlank),
        progress = (value / 100.0).toFloat(),
        // 向下取整，未完成的 99.9% 不能提前显示成 100%。
        progressText = "${floor(value).toInt()}%",
        isDownloading = downloading,
        stateText = if (downloading) "下载中" else "已暂停",
        remainingTime = remaining,
        downloadSpeed = downloadCardSpeed(dlspeed),
        uploadSpeed = downloadCardSpeed(upspeed),
        hasDownloadSpeed = downloadCardHasSpeed(dlspeed),
        hasUploadSpeed = downloadCardHasSpeed(upspeed),
    )
}

/** 沿用网页 1024 进位、两位小数及 B/KB/MB/GB/TB 标签；不影响资源搜索的格式化。 */
internal fun downloadCardFileSize(bytes: Double): String {
    var size = abs(bytes.takeIf(Double::isFinite) ?: 0.0)
    val units = listOf("B", "KB", "MB", "GB", "TB")
    var index = 0
    while (size >= 1024 && index < units.lastIndex) {
        size /= 1024
        index++
    }
    val sign = if (bytes < 0) "-" else ""
    return sign + String.format(Locale.ROOT, "%.2f %s", size, units[index])
}

/** 后端通常返回不带 /s 的格式化字节数；已有每秒单位时不可重复追加。 */
internal fun downloadCardSpeed(speed: String): String {
    val value = speed.trim().ifBlank { "0 B" }
    return if (value.endsWith("/s", ignoreCase = true)) value else "$value/s"
}

/** 对齐网页 parseFloat 的数值前缀判断，零速率使用弱化色而不误报有流量。 */
private fun downloadCardHasSpeed(speed: String): Boolean =
    speedNumberPrefix.find(speed.trim())?.value?.toDoubleOrNull()?.let { it > 0 } ?: false

private val speedNumberPrefix = Regex("^[+-]?(?:[0-9]+\\.?[0-9]*|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?")
