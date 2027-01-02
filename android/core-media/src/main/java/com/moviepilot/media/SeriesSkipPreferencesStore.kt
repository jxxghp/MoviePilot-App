package com.moviepilot.media

import android.content.Context
import java.security.MessageDigest

/** 单部剧集本地记忆的片头片尾跳过设置。 */
internal data class SeriesSkipSettings(
    /** 自定义片头终点（秒，0 表示未设置）。 */
    val introEndSec: Int = 0,
    /** 自定义片尾起点距结尾的剩余时长（秒，0 表示未设置）。 */
    val outroRemainingSec: Int = 0,
    /** 进入片头区间时是否自动跳过。 */
    val autoSkipIntro: Boolean = false,
    /** 进入片尾区间且有下一集时是否自动切换下一集。 */
    val autoSkipOutro: Boolean = false,
) {
    val hasCustomIntro: Boolean get() = introEndSec in MIN_CUSTOM_INTRO_SEC..MAX_CUSTOM_SKIP_SEC
    val hasCustomOutro: Boolean get() = outroRemainingSec in MIN_CUSTOM_OUTRO_SEC..MAX_CUSTOM_SKIP_SEC
    val hasAnyCustom: Boolean get() = hasCustomIntro || hasCustomOutro || autoSkipIntro || autoSkipOutro

    companion object {
        const val MIN_CUSTOM_INTRO_SEC = 5
        const val MIN_CUSTOM_OUTRO_SEC = 10
        const val MAX_CUSTOM_SKIP_SEC = 600
    }
}

/** 为剧集播放请求生成稳定的跨集共享存储键；电影、音频与原盘菜单返回 null。 */
internal fun seriesSkipStorageKey(request: MediaPlaybackRequest): String? {
    if (request.isAudio || request.isSupplementalDiscTitle) return null
    val isEpisodic = request.seasonNumber != null ||
        request.episodeNumber != null ||
        !request.seriesName.isNullOrBlank() ||
        (request.canAdvanceEpisodes && request.queue.size > 1 && request.partGroupId == null)
    if (!isEpisodic) return null
    val seriesToken = request.seriesName?.trim()?.takeIf { it.isNotBlank() }
        ?: extractSeriesNameFromTitle(request.title)
        ?: request.itemId.trim().takeIf { it.isNotBlank() }
        ?: return null
    val serverToken = request.server.trim().lowercase()
    return "$serverToken::${seriesToken.lowercase()}"
}

private val SERIES_TITLE_SPLIT_REGEX = Regex(
    """^\s*(.*?)\s*(?:S\d{1,2}\s*E\d{1,3}|E\d{1,3}|第\s*\d+\s*[季集]).*$""",
    RegexOption.IGNORE_CASE,
)

private fun extractSeriesNameFromTitle(rawTitle: String): String? {
    val trimmed = rawTitle.trim()
    if (trimmed.isBlank()) return null
    val matched = SERIES_TITLE_SPLIT_REGEX.find(trimmed)
        ?.groupValues?.getOrNull(1)
        ?.trim()
        ?.trimEnd('·', '•', '-', '–', '—', ':', '：', '|', '｜', ' ')
    return matched?.takeIf { it.isNotBlank() }
}

/** 持久化每部剧集的片头片尾跳过时长与自动跳过开关。 */
internal class SeriesSkipPreferencesStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun load(seriesKey: String?): SeriesSkipSettings {
        if (seriesKey.isNullOrBlank()) return SeriesSkipSettings()
        val prefix = keyPrefix(seriesKey)
        return SeriesSkipSettings(
            introEndSec = prefs.getInt("${prefix}_intro", 0).coerceIn(0, SeriesSkipSettings.MAX_CUSTOM_SKIP_SEC),
            outroRemainingSec = prefs.getInt("${prefix}_outro", 0).coerceIn(0, SeriesSkipSettings.MAX_CUSTOM_SKIP_SEC),
            autoSkipIntro = prefs.getBoolean("${prefix}_auto_intro", false),
            autoSkipOutro = prefs.getBoolean("${prefix}_auto_outro", false),
        )
    }

    fun save(seriesKey: String?, settings: SeriesSkipSettings) {
        if (seriesKey.isNullOrBlank()) return
        val prefix = keyPrefix(seriesKey)
        prefs.edit()
            .putInt("${prefix}_intro", settings.introEndSec.coerceIn(0, SeriesSkipSettings.MAX_CUSTOM_SKIP_SEC))
            .putInt("${prefix}_outro", settings.outroRemainingSec.coerceIn(0, SeriesSkipSettings.MAX_CUSTOM_SKIP_SEC))
            .putBoolean("${prefix}_auto_intro", settings.autoSkipIntro)
            .putBoolean("${prefix}_auto_outro", settings.autoSkipOutro)
            .apply()
    }

    fun clear(seriesKey: String?) {
        if (seriesKey.isNullOrBlank()) return
        val prefix = keyPrefix(seriesKey)
        prefs.edit()
            .remove("${prefix}_intro")
            .remove("${prefix}_outro")
            .remove("${prefix}_auto_intro")
            .remove("${prefix}_auto_outro")
            .apply()
    }

    private fun keyPrefix(seriesKey: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(seriesKey.toByteArray(Charsets.UTF_8))
        return digest.take(12).joinToString("") { "%02x".format(it) }
    }

    companion object {
        private const val PREFS_NAME = "mp_series_skip_prefs"
    }
}
