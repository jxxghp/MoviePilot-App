package com.moviepilot.rustbridge

import java.time.LocalDate
import java.time.temporal.ChronoUnit

/** 订阅卡片「上线时间条」所处的时间阶段。 */
enum class SubscribeAirPhase {
    /** 上线日期晚于今天。 */
    UPCOMING,

    /** 今天上线。 */
    TODAY,

    /** 上线日期已过。 */
    PASSED,

    /** 已确定目标（电影或某一集），但元数据暂未给出上线日期。 */
    PENDING,
}

/**
 * 订阅卡片「上线时间条」投影：电影展示上映日期，剧集展示第一集缺集的播出日期。
 *
 * @property phase 时间阶段，决定视觉样式（强调 / 醒目 / 弱化 / 虚线待定）。
 * @property episode 目标集号；电影为 `null`。
 * @property title 主文案（如 `12月8日 周二 上映`、`E05 · 今天播出`）。
 * @property relativeText 右侧相对时间（如 `3天后`、`明天`、`4天前`）；超出阈值或待定时为 `null`。
 * @property accessibilityText 合并朗读文案。
 */
data class SubscribeAirProjection(
    val phase: SubscribeAirPhase,
    val episode: Int?,
    val title: String,
    val relativeText: String?,
    val accessibilityText: String,
)

/**
 * 订阅上线时间计算：目标集定位、日期解析、阶段分类与中文文案生成。
 *
 * 与 iOS `SubscribeAirSchedule` / `SubscribeProgressProjection.episodeStates` 保持同一语义与文案，
 * 均与 UI 无关以便 JVM 单测。
 */
object SubscribeAirSchedule {
    /** 即将上线倒计时显示的最大天数。 */
    const val MAX_COUNTDOWN_DAYS = 99

    /** 已过日期显示「N天前」的最大天数。 */
    const val MAX_ELAPSED_DAYS = 30

    /** 单集获取状态（与 iOS 刻度格三态一致）。 */
    enum class EpisodeState { EMPTY, PARTIAL, COMPLETE }

    /**
     * 返回电视剧订阅逐集获取状态，下标 0 对应第 1 集；总集数缺失或为 0 时返回空列表。
     *
     * 普通模式：`note` 与起始集前序集精确等于完成数时保留跳集缺口，否则按顺序补足；
     * 洗版模式：已达标为 COMPLETE、已有初版为 PARTIAL、未获取为 EMPTY。
     */
    fun episodeStates(
        totalEpisode: Int?,
        startEpisode: Int? = null,
        lackEpisode: Int? = null,
        completedEpisode: Int? = null,
        note: List<Int>? = null,
        bestVersion: Boolean = false,
        bestVersionFull: Boolean = false,
        currentPriority: Int? = null,
        episodePriority: Map<String, Int>? = null,
    ): List<EpisodeState> {
        val total = totalEpisode ?: return emptyList()
        if (total <= 0) return emptyList()
        val clampedStart = (startEpisode ?: 1).coerceIn(1, total + 1)
        val preStart = (1 until clampedStart).toSet()
        val noteSet = (note ?: emptyList()).filter { it in 1..total }.toSet()
        val lack = (lackEpisode ?: 0).coerceAtLeast(0)
        val acquiredFromLack = (total - lack).coerceIn(0, total)

        if (bestVersion) {
            val completed = (completedEpisode ?: 0).coerceIn(0, total)
            val acquired = maxOf(acquiredFromLack, completed).coerceIn(0, total)
            return washStates(total, completed, acquired, preStart, noteSet, bestVersionFull, currentPriority, episodePriority)
        }
        val completed = (completedEpisode ?: acquiredFromLack).coerceIn(0, total)
        val known = preStart + noteSet
        if (completed <= 0) return List(total) { EpisodeState.EMPTY }
        if (completed >= total) return List(total) { EpisodeState.COMPLETE }
        if (known.size == completed) {
            return (1..total).map { if (it in known) EpisodeState.COMPLETE else EpisodeState.EMPTY }
        }
        if (known.size < completed) {
            val filled = known.toMutableSet()
            var remaining = completed - filled.size
            for (ep in 1..total) {
                if (remaining <= 0) break
                if (filled.add(ep)) remaining--
            }
            return (1..total).map { if (it in filled) EpisodeState.COMPLETE else EpisodeState.EMPTY }
        }
        return (1..total).map { if (it <= completed) EpisodeState.COMPLETE else EpisodeState.EMPTY }
    }

    /** 优先保留逐集优先级与 note 的已获取位置，其余按顺序补足统计数。 */
    private fun washStates(
        total: Int,
        completed: Int,
        acquired: Int,
        preStart: Set<Int>,
        noteSet: Set<Int>,
        bestVersionFull: Boolean,
        currentPriority: Int?,
        episodePriority: Map<String, Int>?,
    ): List<EpisodeState> {
        if (completed >= total) return List(total) { EpisodeState.COMPLETE }
        val parsed = episodePriority.orEmpty().mapNotNull { (k, v) ->
            k.toIntOrNull()?.takeIf { it in 1..total }?.let { it to v }
        }.toMap()
        val upgraded = preStart.toMutableSet()
        if (bestVersionFull && currentPriority == 100) {
            upgraded.addAll(1..total)
        } else {
            parsed.forEach { (ep, priority) -> if (priority == 100) upgraded.add(ep) }
        }
        val states = MutableList(total) { EpisodeState.EMPTY }
        if (completed > 0) {
            if (upgraded.size == completed) {
                upgraded.forEach { states[it - 1] = EpisodeState.COMPLETE }
            } else {
                for (ep in 1..completed) states[ep - 1] = EpisodeState.COMPLETE
            }
        }
        var needPartial = (acquired - completed).coerceAtLeast(0)
        if (needPartial > 0) {
            val candidates = (parsed.keys + noteSet).filter { states[it - 1] == EpisodeState.EMPTY }.sorted()
            for (ep in candidates) {
                if (needPartial <= 0) break
                states[ep - 1] = EpisodeState.PARTIAL
                needPartial--
            }
            for (ep in 1..total) {
                if (needPartial <= 0) break
                if (states[ep - 1] == EpisodeState.EMPTY) {
                    states[ep - 1] = EpisodeState.PARTIAL
                    needPartial--
                }
            }
        }
        return states
    }

    /** 计算剧集订阅范围内第一集「当前还没有」的集号（1-based）；全部已有或缺少总集数时返回 `null`。 */
    fun targetEpisode(
        totalEpisode: Int?,
        startEpisode: Int? = null,
        lackEpisode: Int? = null,
        completedEpisode: Int? = null,
        note: List<Int>? = null,
        bestVersion: Boolean = false,
        bestVersionFull: Boolean = false,
        currentPriority: Int? = null,
        episodePriority: Map<String, Int>? = null,
    ): Int? {
        val states = episodeStates(
            totalEpisode, startEpisode, lackEpisode, completedEpisode, note,
            bestVersion, bestVersionFull, currentPriority, episodePriority,
        )
        val start = (startEpisode ?: 1).coerceAtLeast(1)
        states.forEachIndexed { index, state ->
            if (index + 1 >= start && state == EpisodeState.EMPTY) return index + 1
        }
        return null
    }

    /** 解析后端 `yyyy-MM-dd`（可带时间后缀）日期；无法解析时返回 `null`。 */
    fun parseDay(raw: String?): LocalDate? {
        val text = raw?.trim().orEmpty()
        if (text.length < 10) return null
        return runCatching { LocalDate.parse(text.substring(0, 10)) }.getOrNull()?.takeIf { it.year > 1800 }
    }

    /**
     * 生成上线时间条投影。
     *
     * @param episode 剧集目标集号；电影传 `null`。
     * @param dateString 电影 `release_date` 或该集 `air_date`。
     * @param today 本地日历今天。
     */
    fun project(episode: Int?, dateString: String?, today: LocalDate = LocalDate.now()): SubscribeAirProjection {
        val isMovie = episode == null
        val prefix = episode?.let { "${episodeCode(it)} · " } ?: ""
        val spokenPrefix = episode?.let { "第${it}集，" } ?: ""
        val day = parseDay(dateString)
        if (day == null) {
            val text = if (isMovie) "上映时间待定" else "播出时间待定"
            return SubscribeAirProjection(SubscribeAirPhase.PENDING, episode, prefix + text, null, spokenPrefix + text)
        }
        val delta = ChronoUnit.DAYS.between(today, day)
        val dateText = formatDay(day, today)
        if (delta == 0L) {
            val verb = if (isMovie) "今天上映" else "今天播出"
            return SubscribeAirProjection(SubscribeAirPhase.TODAY, episode, prefix + verb, null, spokenPrefix + verb)
        }
        if (delta > 0) {
            val verb = if (isMovie) "上映" else "播出"
            val relative = when {
                delta == 1L -> "明天"
                delta <= MAX_COUNTDOWN_DAYS -> "${delta}天后"
                else -> null
            }
            return SubscribeAirProjection(
                SubscribeAirPhase.UPCOMING, episode, "$prefix$dateText $verb", relative,
                spokenPrefix + "$dateText$verb" + (relative?.let { "，$it" } ?: ""),
            )
        }
        val elapsed = -delta
        val relative = when {
            elapsed == 1L -> "昨天"
            elapsed <= MAX_ELAPSED_DAYS -> "${elapsed}天前"
            else -> null
        }
        val title = if (isMovie) "已上映 · $dateText" else "$prefix$dateText 已播出"
        val spoken = if (isMovie) "已上映，$dateText" else "$spokenPrefix${dateText}已播出"
        return SubscribeAirProjection(
            SubscribeAirPhase.PASSED, episode, title, relative, spoken + (relative?.let { "，$it" } ?: ""),
        )
    }

    /** 同年格式化为 `M月d日 周X`，跨年为 `yyyy年M月d日`。 */
    fun formatDay(day: LocalDate, today: LocalDate): String {
        if (day.year != today.year) return "${day.year}年${day.monthValue}月${day.dayOfMonth}日"
        val weekday = listOf("周一", "周二", "周三", "周四", "周五", "周六", "周日")[day.dayOfWeek.value - 1]
        return "${day.monthValue}月${day.dayOfMonth}日 $weekday"
    }

    /** 集号短码（`E05` / `E108`）。 */
    fun episodeCode(episode: Int): String = if (episode < 100) String.format(java.util.Locale.ROOT, "E%02d", episode) else "E$episode"
}
