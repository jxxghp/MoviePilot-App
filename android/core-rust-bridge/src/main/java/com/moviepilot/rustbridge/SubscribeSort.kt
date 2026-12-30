package com.moviepilot.rustbridge

import java.text.Collator
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneOffset
import java.util.Locale

/** 订阅列表排序条件（对齐 Web `SubscribeListView` 规则并保留移动端常用选项）。 */
enum class SubscribeSortMode(
    val label: String,
    val serverSortBy: String,
    val serverSortOrder: String,
) {
    /** 按用户自定义顺序排序，未配置项按添加时间倒序补齐。 */
    CUSTOM("自定义排序", "custom", "asc"),

    /** 按添加时间倒序（与 Web 默认一致，最新订阅排在最前）。 */
    DATE_DESC("添加时间", "date", "desc"),

    /** 按最后更新时间倒序。 */
    LAST_UPDATE_DESC("最后更新时间", "last_update", "desc"),

    /** 按缺失集数倒序（仅「全部 / 电视剧」展示与生效）。 */
    LACK_EPISODE_DESC("缺失集数", "lack_episode", "desc"),

    /** 按完成进度倒序。 */
    PROGRESS_DESC("完成进度", "progress", "desc"),

    /** 按名称升序。 */
    TITLE_ASC("名称排序", "name", "asc"),
}

/** 服务端订阅分页接口返回的各媒体类型统计。 */
data class SubscribeTypeCountsDto(
    val all: Int = 0,
    val movie: Int = 0,
    val tv: Int = 0,
    val music: Int = 0,
)

/** 服务端订阅分页查询结果。 */
data class SubscribePageResult(
    val items: List<SubscribeItemDto> = emptyList(),
    val total: Int = 0,
    val page: Int = 1,
    val count: Int = 20,
    val hasMore: Boolean = false,
    val typeCounts: SubscribeTypeCountsDto = SubscribeTypeCountsDto(),
)

/** 翻页状态下合并订阅自定义顺序的工具，保证拖拽调整当前已加载页时保留未加载页的原有顺序。 */
object SubscribeOrderMerger {
    /** 合并已加载条目的新顺序与既有完整顺序配置并去重。 */
    fun merge(loadedIds: List<Int>, existingOrderIds: List<Int>): List<Int> {
        val result = ArrayList<Int>(loadedIds.size + existingOrderIds.size)
        val seen = HashSet<Int>(loadedIds.size + existingOrderIds.size)
        for (id in loadedIds) {
            if (seen.add(id)) result.add(id)
        }
        for (id in existingOrderIds) {
            if (seen.add(id)) result.add(id)
        }
        return result
    }

    /** 根据媒体类型返回对应的用户自定义排序配置键。 */
    fun configKey(mediaType: String?): String? = when (mediaType) {
        "电影" -> "SubscribeMovieOrder"
        "电视剧" -> "SubscribeTvOrder"
        "音乐" -> "SubscribeMusicOrder"
        else -> null
    }
}

/** 跨手机端与 TV 端共用的订阅时间解析与排序工具。 */
object SubscribeSort {
    private val naiveDateRegex = Regex(
        """^(\d{4})[-/](\d{2})[-/](\d{2})(?:[ T](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?)?$""",
    )

    /** 根据当前分类筛选返回可选排序项：电影、音乐下隐藏「缺失集数」。 */
    fun availableOptions(allowsLackEpisode: Boolean): List<SubscribeSortMode> =
        if (allowsLackEpisode) SubscribeSortMode.entries
        else SubscribeSortMode.entries.filterNot { it == SubscribeSortMode.LACK_EPISODE_DESC }

    /** 归一化当前排序方式：电影或音乐分类下若选中「缺失集数」则回退为「添加时间」。 */
    fun normalizeMode(mode: SubscribeSortMode, allowsLackEpisode: Boolean): SubscribeSortMode =
        if (!allowsLackEpisode && mode == SubscribeSortMode.LACK_EPISODE_DESC) SubscribeSortMode.DATE_DESC
        else mode

    /**
     * 将订阅时间字符串解析为可比较的毫秒时间戳；空值或非法日期返回 `0L`。
     *
     * 支持带时区的 ISO-8601、无时区 ISO-8601、后端空格分隔日期时间、斜杠日期及纯日期 `yyyy-MM-dd`。
     * 无时区格式统一按 UTC 解释，避免设备时区或夏令时造成跨端顺序漂移。
     */
    fun parseTimestamp(raw: String?): Long {
        val text = raw?.trim().orEmpty()
        if (text.isEmpty()) return 0L

        naiveDateRegex.matchEntire(text)?.let { match ->
            return parseNaiveDate(match)
        }

        val isoCandidate = text.replace(' ', 'T')
        runCatching { OffsetDateTime.parse(isoCandidate).toInstant().toEpochMilli() }
            .getOrNull()?.let { return it }
        runCatching { Instant.parse(isoCandidate).toEpochMilli() }
            .getOrNull()?.let { return it }
        return 0L
    }

    /** 按添加时间倒序比较两条订阅（时间戳相同或缺失时按 `id` 倒序兜底）。 */
    fun compareByDateDesc(a: SubscribeItemDto, b: SubscribeItemDto): Int {
        val timeDiff = parseTimestamp(b.date).compareTo(parseTimestamp(a.date))
        if (timeDiff != 0) return timeDiff
        return b.id.compareTo(a.id)
    }

    /** 按指定排序条件返回新的有序订阅列表，不修改原列表。 */
    fun sort(
        items: List<SubscribeItemDto>,
        mode: SubscribeSortMode,
        customOrderMap: Map<Int, Int> = emptyMap(),
    ): List<SubscribeItemDto> {
        if (items.size < 2) return items
        val collator = Collator.getInstance(Locale.CHINA)
        return items.sortedWith { a, b ->
            when (mode) {
                SubscribeSortMode.CUSTOM -> {
                    val aRank = customOrderMap[a.id] ?: Int.MAX_VALUE
                    val bRank = customOrderMap[b.id] ?: Int.MAX_VALUE
                    if (aRank != bRank) aRank.compareTo(bRank) else compareByDateDesc(a, b)
                }
                SubscribeSortMode.DATE_DESC -> compareByDateDesc(a, b)
                SubscribeSortMode.LAST_UPDATE_DESC -> {
                    val updateDiff = parseTimestamp(b.lastUpdate).compareTo(parseTimestamp(a.lastUpdate))
                    if (updateDiff != 0) updateDiff else compareByDateDesc(a, b)
                }
                SubscribeSortMode.LACK_EPISODE_DESC -> {
                    val lackDiff = b.lackEpisode.coerceAtLeast(0).compareTo(a.lackEpisode.coerceAtLeast(0))
                    if (lackDiff != 0) lackDiff else compareByDateDesc(a, b)
                }
                SubscribeSortMode.PROGRESS_DESC -> {
                    val progressDiff = progressFraction(b).compareTo(progressFraction(a))
                    if (progressDiff != 0) progressDiff else compareByDateDesc(a, b)
                }
                SubscribeSortMode.TITLE_ASC -> {
                    val titleDiff = collator.compare(displayTitle(a), displayTitle(b))
                    if (titleDiff != 0) titleDiff else b.id.compareTo(a.id)
                }
            }
        }
    }

    /** 按总集数与缺失集数计算完成度比例（0.0..1.0）。 */
    private fun progressFraction(item: SubscribeItemDto): Double {
        val total = item.totalEpisode.coerceAtLeast(0)
        if (total <= 0) return 0.0
        val completed = (total - item.lackEpisode.coerceIn(0, total)).coerceAtLeast(0)
        return (completed.toDouble() / total.toDouble()).coerceIn(0.0, 1.0)
    }

    /** 生成用于名称排序的展示标题（剧集附加季号）。 */
    private fun displayTitle(item: SubscribeItemDto): String {
        val season = item.season
        return if (item.type == "电视剧" && season != null) {
            "${item.name} S${season.toString().padStart(2, '0')}"
        } else {
            item.name
        }
    }

    /** 严格校验年月日时分秒后按 UTC 转换为毫秒时间戳，防止非法日期被静默进位。 */
    private fun parseNaiveDate(match: MatchResult): Long {
        val year = match.groupValues[1].toIntOrNull() ?: return 0L
        val month = match.groupValues[2].toIntOrNull() ?: return 0L
        val day = match.groupValues[3].toIntOrNull() ?: return 0L
        val hour = match.groupValues[4].toIntOrNull() ?: 0
        val minute = match.groupValues[5].toIntOrNull() ?: 0
        val second = match.groupValues[6].toIntOrNull() ?: 0
        val fracRaw = match.groupValues[7]
        val millis = if (fracRaw.isNotEmpty()) {
            fracRaw.take(3).padEnd(3, '0').toIntOrNull() ?: 0
        } else {
            0
        }
        return runCatching {
            val date = LocalDate.of(year, month, day)
            LocalDateTime.of(
                date.year, date.monthValue, date.dayOfMonth,
                hour, minute, second, millis * 1_000_000,
            ).toInstant(ZoneOffset.UTC).toEpochMilli()
        }.getOrDefault(0L)
    }
}
