package com.moviepilot.rustbridge

import java.net.URI
import java.util.Locale
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull

/** 单独读取下载卡片所需的识别字段，不改变其它消费者使用的扁平 name 和 poster。 */
internal fun downloadTaskMedia(
    task: JsonObject,
    resolvePoster: (String) -> String?,
): DownloadTaskMediaDto? {
    val media = task["media"] as? JsonObject ?: return null
    return DownloadTaskMediaDto(
        title = media.downloadText("title"),
        type = media.downloadText("type"),
        season = media.downloadEpisode("season"),
        episode = media.downloadEpisode("episode"),
        siteName = media.downloadText("site_name"),
        // 网页只使用 media.poster；不能拿 backdrop 冒充海报。
        poster = media.downloadText("poster").takeIf(String::isNotBlank)?.let(resolvePoster),
        seasonIsEmptyArray = (media["season"] as? JsonArray)?.isEmpty() == true,
        episodeIsEmptyArray = (media["episode"] as? JsonArray)?.isEmpty() == true,
    )
}

/** Tracker 仅用于来源站点回退；只返回主机名，不保留认证、路径、查询和片段。 */
internal fun downloadTaskTrackerHost(task: JsonObject): String =
    (task["trackers"] as? JsonArray).orEmpty().firstNotNullOfOrNull { tracker ->
        val raw = (tracker as? JsonPrimitive)?.takeIf { it.isString }?.content ?: return@firstNotNullOfOrNull null
        runCatching {
            val uri = URI(raw.trim())
            if (!uri.isAbsolute || uri.isOpaque) return@runCatching null
            uri.host?.lowercase(Locale.ROOT)?.removePrefix("www.")?.takeIf(String::isNotBlank)
        }.getOrNull()
    }.orEmpty()

/** JsonNull、错误容器和字面 null 都作为空字段处理，沿用仓库的空值约定。 */
private fun JsonObject.downloadText(key: String): String =
    (this[key] as? JsonPrimitive)?.content?.takeUnless { it == "null" }.orEmpty()

/** 网页季集允许文本、数字和数字数组；数组逗号连接，不把非连续集号压成区间。 */
private fun JsonObject.downloadEpisode(key: String): String = when (val value = this[key]) {
    is JsonPrimitive -> when {
        value.isString -> value.content.takeUnless { it == "null" }.orEmpty()
        value.doubleOrNull?.let { it.isFinite() && it != 0.0 } == true -> value.content
        else -> "" // 对齐 filter(Boolean)：数字 0 不显示，字符串 "0" 保留。
    }
    is JsonArray -> if (value.all { it is JsonPrimitive && !it.isString && it.doubleOrNull?.isFinite() == true }) {
        value.joinToString(",") { (it as JsonPrimitive).content }
    } else ""
    else -> ""
}
