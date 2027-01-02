package com.moviepilot.tv

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.rounded.BookmarkAdd
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.media.DEFAULT_EPISODE_RANGE_SIZE
import com.moviepilot.media.EpisodeRangeChunk
import com.moviepilot.media.buildEpisodeRangeChunks
import com.moviepilot.media.episodeRangeIndexFor
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaLibraryStatusDto
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerItemDetailDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SubscribeItemDto
import java.util.Locale
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** 每段选集区间的默认集数上限（与播放器底部选集栏共用）。 */
internal const val TV_EPISODE_RANGE_SIZE = DEFAULT_EPISODE_RANGE_SIZE

/** 详情页单个选集区间分段描述（复用共享分段模型）。 */
internal typealias TvEpisodeRange = EpisodeRangeChunk

/** 仅电影与单集条目自身支持直接标记已看。 */
internal fun MediaServerItemDetailDto.supportsTvPlayedToggle(): Boolean =
    itemType.equals("Movie", ignoreCase = true) || itemType.equals("Episode", ignoreCase = true)

/** 详情页「标为已看」按钮的目标条目：电影/单集详情指向自身；剧集详情指向当前聚焦（或默认续播）的单集。 */
internal data class TvPlayedTarget(
    val itemId: String,
    val server: String,
    val played: Boolean,
    val episodeLabel: String? = null,
    val episodeIndex: Int? = null,
)

/** 解析当前详情页「标为已看」按钮实际操作的目标（电影或当前选中单集），合集、音乐或无分集时返回 null。 */
internal fun resolveTvPlayedTarget(
    detail: MediaServerItemDetailDto,
    fallbackServer: String,
    isSeries: Boolean,
    isBoxSet: Boolean,
    seasonEpisodes: List<MediaServerBrowseItemDto>,
    activeEpisodeIndex: Int,
): TvPlayedTarget? {
    if (isBoxSet || detail.isMusicItem) return null
    val defaultServer = detail.server.ifBlank { fallbackServer }
    if (isSeries) {
        val idx = activeEpisodeIndex.takeIf { it in seasonEpisodes.indices } ?: return null
        val ep = seasonEpisodes[idx]
        if (ep.itemId.isBlank()) return null
        val label = formatTvEpisodeCardDisplay(ep, idx).episodeLabel
        return TvPlayedTarget(
            itemId = ep.itemId,
            server = ep.server.ifBlank { defaultServer },
            played = ep.played,
            episodeLabel = label,
            episodeIndex = idx,
        )
    }
    if (!detail.supportsTvPlayedToggle()) return null
    return TvPlayedTarget(
        itemId = detail.itemId,
        server = defaultServer,
        played = detail.played,
    )
}

/** 分集卡片展示元数据，确保集号、集名、剧照时长/进度与首播日期口径一致。 */
internal data class TvEpisodeCardDisplay(
    val episodeLabel: String,
    val title: String,
    val stillBandText: String,
    val airDate: String,
    val progressFraction: Float?,
)

/** 发现页仅使用当前成员获准访问的完整媒体库定位，不根据片名猜测服务器。 */
internal fun MediaLibraryStatusDto.tvLibraryTarget(): MediaLibraryStatusDto? =
    takeIf { inLibrary && itemId.isNotBlank() && server.isNotBlank() }

/** 优先打开季号最小的正片季（跳过第 0 季特别篇），兼容后端按季号倒序返回的情况。 */
internal fun preferredTvSeason(seasons: List<MediaServerBrowseItemDto>): MediaServerBrowseItemDto? =
    seasons.filter { (it.seasonNumber ?: 0) >= 1 }.minByOrNull { it.seasonNumber ?: Int.MAX_VALUE }
        ?: seasons.firstOrNull()

/** 展示分季胶囊时的自然顺序：正片季按季号升序排列，第 0 季特别篇置后。 */
internal fun sortTvSeasonsForDisplay(seasons: List<MediaServerBrowseItemDto>): List<MediaServerBrowseItemDto> {
    val regular = seasons.filter { (it.seasonNumber ?: 0) >= 1 }.sortedBy { it.seasonNumber ?: Int.MAX_VALUE }
    val specials = seasons.filter { (it.seasonNumber ?: 0) <= 0 }.sortedBy { it.seasonNumber ?: 0 }
    return regular + specials
}

/** 打开剧集详情时的默认推荐季：优先正在追的季（有续播进度或部分已看），否则回退到首正季。 */
internal fun recommendedTvSeason(seasons: List<MediaServerBrowseItemDto>): MediaServerBrowseItemDto? {
    if (seasons.isEmpty()) return null
    val ordered = sortTvSeasonsForDisplay(seasons)
    ordered.firstOrNull { !it.played && (it.playedPercentage > 0.0 || it.resumePositionMs > 0L) }?.let { return it }
    ordered.firstOrNull { season ->
        val total = season.childCount ?: 0
        val unplayed = season.unplayedEpisodeCount ?: season.unplayedCount
        total > 0 && unplayed != null && unplayed in 1 until total
    }?.let { return it }
    return preferredTvSeason(seasons)
}

/** 格式化选季胶囊文案（第 0 季显示“特别篇”，正季显示“第 X 季”）。 */
internal fun formatTvSeasonLabel(season: MediaServerBrowseItemDto): String = when (val num = season.seasonNumber) {
    0 -> "特别篇"
    null -> season.title.ifBlank { "第 1 季" }
    else -> "第 $num 季"
}

/** 按固定集数（默认 20 集）切分选集区间；不超过单段上限时返回空列表不展示区间条。 */
internal fun buildTvEpisodeRanges(
    episodes: List<MediaServerBrowseItemDto>,
    chunkSize: Int = TV_EPISODE_RANGE_SIZE,
): List<TvEpisodeRange> = buildEpisodeRangeChunks(episodes, chunkSize) { it.episodeNumber }

/** 选中本季推荐续播集下标：看了一半的集 > 首集未看 > 第 1 集。 */
internal fun recommendedTvEpisodeIndex(episodes: List<MediaServerBrowseItemDto>): Int {
    if (episodes.isEmpty()) return 0
    episodes.indexOfFirst { !it.played && (it.resumePositionMs > 0L || it.playedPercentage > 0.0) }
        .takeIf { it >= 0 }?.let { return it }
    episodes.indexOfFirst { !it.played }.takeIf { it >= 0 }?.let { return it }
    return 0
}

/** 查找给定分集下标所属的选集区间序号，区间为空或越界时安全回落 0。 */
internal fun rangeIndexForEpisode(ranges: List<TvEpisodeRange>, episodeIndex: Int): Int =
    episodeRangeIndexFor(ranges, episodeIndex)

/** 将 TV 端毫秒级续播位置格式化为固定宽度的 `HH:MM:SS` 时间码（如 `00:15:15`）。 */
internal fun formatTvCinemaTimecode(positionMs: Long): String {
    val totalSec = (positionMs / 1000L).coerceAtLeast(0L)
    val h = totalSec / 3600L
    val m = (totalSec % 3600L) / 60L
    val s = totalSec % 60L
    return String.format(Locale.US, "%02d:%02d:%02d", h, m, s)
}

/** 格式化分集剧照上的续播时钟文本（不足 1 小时为 mm:ss，超过 1 小时为 h:mm:ss）。 */
internal fun formatTvEpisodeClock(positionMs: Long): String {
    val totalSec = (positionMs / 1000L).coerceAtLeast(0L)
    val h = totalSec / 3600L
    val m = (totalSec % 3600L) / 60L
    val s = totalSec % 60L
    return if (h > 0L) "%d:%02d:%02d".format(h, m, s) else "%02d:%02d".format(m, s)
}

/** 计算 TV 主播放胶囊内嵌进度填充比例（`0f..1f`），存在未播完续播进度时钳位至 `0.08f..0.95f`。 */
internal fun computeTvProgressFraction(
    resumePositionMs: Long,
    durationMs: Long?,
    playedPercentage: Double,
    isPlayed: Boolean,
): Float {
    if (isPlayed || resumePositionMs <= 0L) return 0f
    val raw = when {
        durationMs != null && durationMs > 0L -> resumePositionMs.toFloat() / durationMs.toFloat()
        playedPercentage > 0.0 -> (playedPercentage / 100.0).toFloat()
        else -> 0f
    }
    return raw.coerceIn(0.08f, 0.95f)
}

private val REDUNDANT_EP_PREFIX_REGEX = Regex("""^第\s*\d+\s*集\s*[·•\-–—:|｜\s]*""")

/** 构建详情页单集卡片展示文案，去除标题中与眉标重复的“第 X 集”前缀。 */
internal fun formatTvEpisodeCardDisplay(
    ep: MediaServerBrowseItemDto,
    fallbackIndex: Int,
): TvEpisodeCardDisplay {
    val num = ep.episodeNumber?.takeIf { it > 0 } ?: (fallbackIndex + 1)
    val episodeLabel = "第 $num 集"
    val rawTitle = ep.title.trim()
    val stripped = rawTitle.replace(REDUNDANT_EP_PREFIX_REGEX, "").trim()
    val cleanTitle = when {
        stripped.isNotBlank() -> stripped
        rawTitle.isNotBlank() -> rawTitle
        else -> episodeLabel
    }
    val durationMs = ep.durationMs
    val stillBandText = when {
        ep.resumePositionMs > 0L && !ep.played -> "看到 ${formatTvEpisodeClock(ep.resumePositionMs)}"
        durationMs != null && durationMs >= 60_000L -> "${durationMs / 60_000L} 分钟"
        else -> ""
    }
    val progress = when {
        ep.played -> null
        ep.playedPercentage > 0.0 -> (ep.playedPercentage / 100.0).toFloat().coerceIn(0f, 1f)
        ep.resumePositionMs > 0L && durationMs != null && durationMs > 0L ->
            (ep.resumePositionMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
        else -> null
    }
    val airDate = ep.premiereDate.trim().take(10).takeIf { it.length >= 4 }.orEmpty()
    return TvEpisodeCardDisplay(
        episodeLabel = episodeLabel,
        title = cleanTitle,
        stillBandText = stillBandText,
        airDate = airDate,
        progressFraction = progress,
    )
}

/**
 * Android TV 媒体详情：
 * - 全幅零模糊高清剧照氛围背景 + 顶栏返回/单集面包屑与服务器徽章 + 极简元数据与 42sp 影院标题
 * - 保留 2.3.0 主播放进度胶囊（含时间码）、从头播放、圆形收藏/已看、在播剧集快捷订阅、音乐专辑直放与演职员搜片
 * - 剧集详情单页直达：多季展示横向选季胶囊条，长季（> 20 集）展示 20 集区间条，下方单行横滑 16:9 影院分集卡
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun TvMediaDetailScreen(
    repository: MoviePilotRepository,
    itemId: String?,
    server: String,
    fallbackMedia: MediaCardItem?,
    isActiveLayer: Boolean = true,
    onBackdropChanged: (String?) -> Unit,
    onBack: () -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onPlayServerItem: (itemId: String, server: String, title: String, poster: String?, queue: List<MediaServerBrowseItemDto>, queueIndex: Int) -> Unit,
    onRestartServerItem: ((itemId: String, server: String, title: String, poster: String?, queue: List<MediaServerBrowseItemDto>, queueIndex: Int) -> Unit)? = null,
    onPlayAudioItem: ((itemId: String, server: String, title: String, subtitle: String, albumTitle: String, poster: String?, queue: List<MediaServerBrowseItemDto>, queueIndex: Int) -> Unit)? = null,
    onSearchCast: ((String) -> Unit)? = null,
) {
    val scope = rememberCoroutineScope()
    val sessionOwner by repository.globalSearchSession.collectAsState()
    var detail by remember { mutableStateOf<MediaServerItemDetailDto?>(null) }
    var mediaDetail by remember { mutableStateOf(fallbackMedia) }
    var seasons by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var boxsetItems by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var albumTracks by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var similarItems by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var activeSeason by remember { mutableStateOf<MediaServerBrowseItemDto?>(null) }
    var focusedSeasonId by remember { mutableStateOf<String?>(null) }
    var seasonEpisodes by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    val seasonEpisodesCache = remember(itemId, server) { mutableStateMapOf<String, List<MediaServerBrowseItemDto>>() }
    var selectedRangeIndex by remember(itemId, server) { mutableIntStateOf(0) }
    var focusedRangeIndex by remember(itemId, server) { mutableStateOf<Int?>(null) }
    var pendingScrollToRecommended by remember(itemId, server) { mutableStateOf(true) }
    var loadingEpisodes by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var loadingChildren by remember { mutableStateOf(false) }
    var isFavorite by remember { mutableStateOf(false) }
    var isSubscribed by remember { mutableStateOf(false) }
    var updatingPlayed by remember { mutableStateOf(false) }
    var updatingFavorite by remember { mutableStateOf(false) }
    // 本地修改锁：防止异步外部资料补全返回旧值覆写用户刚点的「标为已看 / 收藏」状态。
    var localPlayedOverride by remember(itemId, server, fallbackMedia) { mutableStateOf<Boolean?>(null) }
    var localFavoriteOverride by remember(itemId, server, fallbackMedia) { mutableStateOf<Boolean?>(null) }
    var libraryMatch by remember(itemId, server, fallbackMedia) { mutableStateOf<MediaLibraryStatusDto?>(null) }
    var statusBanner by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(statusBanner) {
        if (!statusBanner.isNullOrBlank()) {
            delay(3_200L)
            statusBanner = null
        }
    }

    LaunchedEffect(repository, sessionOwner, itemId, server, fallbackMedia) {
        val owner = sessionOwner
        detail = null
        mediaDetail = fallbackMedia
        isSubscribed = false
        loading = true
        loadingChildren = false
        loadingEpisodes = false
        isFavorite = false
        updatingPlayed = false
        updatingFavorite = false
        localPlayedOverride = null
        localFavoriteOverride = null
        libraryMatch = null
        statusBanner = null
        activeSeason = null
        focusedSeasonId = null
        selectedRangeIndex = 0
        focusedRangeIndex = null
        pendingScrollToRecommended = true
        seasonEpisodes = emptyList()
        seasons = emptyList()
        boxsetItems = emptyList()
        albumTracks = emptyList()
        similarItems = emptyList()

        if (!itemId.isNullOrBlank()) {
            // 先拉取基础详情，再严格按条目类型按需请求分季/合集/曲目，避免对电影/单集/音乐发出无意义的分季请求。
            val loaded = runCatching {
                repository.fetchMediaServerItemDetail(itemId, server, enrichMetadata = false)
            }.getOrNull()
            currentCoroutineContext().ensureActive()
            if (!repository.isGlobalSearchSessionCurrent(owner)) return@LaunchedEffect

            if (loaded != null) {
                val activeServer = loaded.server.ifBlank { server }
                val isMusicAlbum = loaded.isMusicAlbum
                val isMusicDetail = loaded.isMusicItem
                val isSeries = !isMusicDetail && (
                    loaded.itemType.equals("Series", ignoreCase = true) ||
                        loaded.mediaType.contains("剧", ignoreCase = true) ||
                        (loaded.seasonCount ?: 0) > 0
                    )
                val isBoxSet = loaded.itemType.equals("BoxSet", ignoreCase = true) ||
                    loaded.itemType.equals("CollectionFolder", ignoreCase = true)
                onBackdropChanged(loaded.backdrop?.takeIf { it.isNotBlank() } ?: loaded.poster ?: loaded.thumb)

                // 局域网/常规 NAS 下于 1.5s 预算内预取首季分集（消除进页「正在载入分集…」闪烁）；
                // 若慢速 NAS 超时则立即展示 Hero，不阻塞白屏转圈，由后台继续补全。
                var childrenCompleted = !(isSeries || isBoxSet || isMusicAlbum)
                if (!childrenCompleted) {
                    val preloaded = withTimeoutOrNull(1_500L) {
                        when {
                            isSeries -> {
                                val rawSeasons = runCatching {
                                    repository.fetchMediaServerSeasons(loaded.itemId, activeServer)
                                }.getOrDefault(emptyList())
                                currentCoroutineContext().ensureActive()
                                val sorted = sortTvSeasonsForDisplay(rawSeasons)
                                val recSeason = recommendedTvSeason(sorted)
                                val recEpisodes = if (recSeason != null) {
                                    runCatching {
                                        repository.fetchMediaServerSeasonEpisodes(
                                            seriesId = loaded.itemId,
                                            server = activeServer,
                                            seasonId = recSeason.itemId,
                                            seasonNumber = recSeason.seasonNumber,
                                        )
                                    }.getOrDefault(emptyList())
                                } else {
                                    emptyList()
                                }
                                Triple(sorted, recSeason, recEpisodes)
                            }
                            isBoxSet -> {
                                val items = runCatching {
                                    repository.fetchMediaServerBrowse(
                                        server = activeServer, parentId = loaded.itemId, limit = 100,
                                    ).items
                                }.getOrDefault(emptyList())
                                items
                            }
                            isMusicAlbum -> {
                                val tracks = runCatching {
                                    repository.fetchMediaServerAlbumTracks(
                                        albumId = loaded.itemId,
                                        server = activeServer,
                                        serverType = loaded.serverType,
                                    )
                                }.getOrDefault(emptyList())
                                tracks
                            }
                            else -> Unit
                        }
                    }
                    currentCoroutineContext().ensureActive()
                    if (!repository.isGlobalSearchSessionCurrent(owner)) return@LaunchedEffect
                    if (preloaded != null) {
                        childrenCompleted = true
                        when {
                            isSeries -> {
                                @Suppress("UNCHECKED_CAST")
                                val seriesTuple = preloaded as Triple<
                                    List<MediaServerBrowseItemDto>,
                                    MediaServerBrowseItemDto?,
                                    List<MediaServerBrowseItemDto>,
                                    >
                                val (sorted, recSeason, recEpisodes) = seriesTuple
                                seasons = sorted
                                activeSeason = recSeason
                                if (recSeason != null && recEpisodes.isNotEmpty()) {
                                    seasonEpisodesCache[recSeason.itemId] = recEpisodes
                                }
                                seasonEpisodes = recEpisodes
                                val recIdx = recommendedTvEpisodeIndex(recEpisodes)
                                selectedRangeIndex = rangeIndexForEpisode(buildTvEpisodeRanges(recEpisodes), recIdx)
                                pendingScrollToRecommended = true
                            }
                            isBoxSet -> {
                                @Suppress("UNCHECKED_CAST")
                                boxsetItems = preloaded as List<MediaServerBrowseItemDto>
                            }
                            isMusicAlbum -> {
                                @Suppress("UNCHECKED_CAST")
                                albumTracks = preloaded as List<MediaServerBrowseItemDto>
                            }
                        }
                    }
                }

                detail = loaded
                isFavorite = localFavoriteOverride ?: (loaded.favorite == true)
                loadingChildren = !childrenCompleted
                loadingEpisodes = false
                loading = false

                coroutineScope {
                    // 若慢速 NAS 触发预取超时，在展示 Hero 后继续后台静默拉取子项。
                    if (!childrenCompleted) {
                        launch {
                            try {
                                when {
                                    isSeries -> {
                                        val rawSeasons = runCatching {
                                            repository.fetchMediaServerSeasons(loaded.itemId, activeServer)
                                        }.getOrDefault(emptyList())
                                        currentCoroutineContext().ensureActive()
                                        if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
                                        val sorted = sortTvSeasonsForDisplay(rawSeasons)
                                        seasons = sorted
                                        activeSeason = recommendedTvSeason(sorted)
                                    }
                                    isBoxSet -> {
                                        val items = runCatching {
                                            repository.fetchMediaServerBrowse(
                                                server = activeServer, parentId = loaded.itemId, limit = 100,
                                            ).items
                                        }.getOrDefault(emptyList())
                                        currentCoroutineContext().ensureActive()
                                        if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
                                        boxsetItems = items
                                    }
                                    isMusicAlbum -> {
                                        val tracks = runCatching {
                                            repository.fetchMediaServerAlbumTracks(
                                                albumId = loaded.itemId,
                                                server = activeServer,
                                                serverType = loaded.serverType,
                                            )
                                        }.getOrDefault(emptyList())
                                        currentCoroutineContext().ensureActive()
                                        if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
                                        albumTracks = tracks
                                    }
                                }
                            } finally {
                                if (currentCoroutineContext().isActive && repository.isGlobalSearchSessionCurrent(owner)) {
                                    loadingChildren = false
                                }
                            }
                        }
                    }

                    // 演职人员、订阅状态与相似推荐在后台静默补全，合并保留本地已改动的已看/收藏状态。
                    if (!isMusicDetail) {
                        launch {
                            val enriched = runCatching {
                                repository.enrichMediaServerItemDetail(loaded, activeServer, owner)
                            }.getOrDefault(loaded)
                            currentCoroutineContext().ensureActive()
                            if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
                            detail = enriched.copy(
                                played = localPlayedOverride ?: enriched.played,
                                favorite = localFavoriteOverride ?: enriched.favorite,
                            )
                            if (isSeries) {
                                launch {
                                    val subCard = enriched.toTvSubscribeCard()
                                    val subState = runCatching { repository.checkMediaSubscribed(subCard).first }.getOrDefault(false)
                                    if (repository.isGlobalSearchSessionCurrent(owner)) isSubscribed = subState
                                }
                            }
                            val items = runCatching {
                                repository.fetchSimilarMediaForServerItem(enriched)
                            }.getOrDefault(emptyList())
                            currentCoroutineContext().ensureActive()
                            if (repository.isGlobalSearchSessionCurrent(owner)) similarItems = items
                        }
                    }
                }
            } else {
                loading = false
            }
        } else if (fallbackMedia != null) {
            val enriched = runCatching { repository.fetchMediaDetail(fallbackMedia) }.getOrNull() ?: fallbackMedia
            mediaDetail = enriched
            onBackdropChanged(enriched.backdropPath?.takeIf { it.isNotBlank() } ?: enriched.posterPath)
            // 保留完整来源与条目编号。只读本次成员查询，不把发现缓存当成播放权限。
            val status = runCatching {
                repository.checkMediaInLibraryStatus(
                    enriched.copy(inLibrary = false, serverItemId = null, serverName = null),
                )
            }.getOrNull()
            libraryMatch = status?.tvLibraryTarget()
            isSubscribed = status?.subscribed ?: runCatching { repository.checkMediaSubscribed(enriched).first }.getOrDefault(false)
            loading = false
            // 发现/订阅/日历等非媒体库详情页同样加载 TMDB/豆瓣「你可能喜欢」推荐。
            val probeDetail = MediaServerItemDetailDto(
                title = enriched.title,
                year = enriched.year,
                mediaType = enriched.type,
                itemType = if (enriched.type.contains("剧") || enriched.type.equals("tv", ignoreCase = true)) "Series" else "Movie",
                mediaSource = enriched.source,
                mediaId = enriched.mediaId,
                tmdbId = enriched.tmdbId?.toString(),
                doubanId = enriched.doubanId,
            )
            val recs = runCatching { repository.fetchSimilarMediaForServerItem(probeDetail) }.getOrDefault(emptyList())
            currentCoroutineContext().ensureActive()
            if (repository.isGlobalSearchSessionCurrent(owner)) similarItems = recs
        } else {
            loading = false
        }
    }

    // 选季防抖：遥控器焦点停稳 250ms 后自动切换下方分集，快速划过时不发多余请求。
    LaunchedEffect(focusedSeasonId, seasons) {
        val targetId = focusedSeasonId ?: return@LaunchedEffect
        if (activeSeason?.itemId == targetId) return@LaunchedEffect
        delay(250L)
        seasons.firstOrNull { it.itemId == targetId }?.let { activeSeason = it }
    }

    // 选集区间防抖：焦点停稳 180ms 自动切换区间，按确认键则立即生效。
    LaunchedEffect(focusedRangeIndex) {
        val targetIdx = focusedRangeIndex ?: return@LaunchedEffect
        if (selectedRangeIndex == targetIdx) return@LaunchedEffect
        delay(180L)
        selectedRangeIndex = targetIdx
        pendingScrollToRecommended = false
    }

    // 当前季变化时自动读取（优先命中本页按季缓存）并定位到该季续播集所在区间。
    val currentSeries = detail
    val currentSeason = activeSeason
    LaunchedEffect(repository, sessionOwner, currentSeries?.itemId, currentSeason?.itemId) {
        if (currentSeries == null || currentSeason == null) return@LaunchedEffect
        val cached = seasonEpisodesCache[currentSeason.itemId]
        if (cached != null) {
            seasonEpisodes = cached
            val recIdx = recommendedTvEpisodeIndex(cached)
            val ranges = buildTvEpisodeRanges(cached)
            selectedRangeIndex = rangeIndexForEpisode(ranges, recIdx)
            pendingScrollToRecommended = true
            loadingEpisodes = false
            return@LaunchedEffect
        }
        loadingEpisodes = true
        val loadedEpisodes = runCatching {
            repository.fetchMediaServerSeasonEpisodes(
                seriesId = currentSeries.itemId,
                server = currentSeries.server.ifBlank { server },
                seasonId = currentSeason.itemId,
                seasonNumber = currentSeason.seasonNumber,
            )
        }.getOrDefault(emptyList())
        currentCoroutineContext().ensureActive()
        if (!repository.isGlobalSearchSessionCurrent(sessionOwner)) return@LaunchedEffect
        seasonEpisodes = loadedEpisodes
        if (loadedEpisodes.isNotEmpty()) {
            seasonEpisodesCache[currentSeason.itemId] = loadedEpisodes
        }
        val recIdx = recommendedTvEpisodeIndex(loadedEpisodes)
        val ranges = buildTvEpisodeRanges(loadedEpisodes)
        selectedRangeIndex = rangeIndexForEpisode(ranges, recIdx)
        pendingScrollToRecommended = true
        loadingEpisodes = false
    }

    if (loading) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = TvPalette.PrimaryFill)
        }
        return
    }

    val title = detail?.title?.takeIf { it.isNotBlank() } ?: mediaDetail?.title.orEmpty()
    val overview = detail?.overview?.takeIf { it.isNotBlank() } ?: mediaDetail?.overview.orEmpty()
    val year = detail?.year?.takeIf { it.isNotBlank() } ?: mediaDetail?.year.orEmpty()
    val rating = detail?.rating ?: mediaDetail?.voteAverage?.takeIf { it > 0.0 }
    val genres = detail?.genres.orEmpty().take(2)
    val rawServerLabel = detail?.server?.takeIf { it.isNotBlank() } ?: server
    val serverLabel = if (rawServerLabel == "MoviePilot Local") "本地" else rawServerLabel
    var isPlayed by remember(detail?.itemId) { mutableStateOf(localPlayedOverride ?: (detail?.played == true)) }
    LaunchedEffect(detail?.itemId, detail?.played, localPlayedOverride) {
        isPlayed = localPlayedOverride ?: (detail?.played == true)
    }

    val detailListState = rememberLazyListState()
    val seasonRowState = rememberLazyListState()
    val rangeRowState = rememberLazyListState()
    val episodeRowState = rememberLazyListState()
    val detailInitialFocus = remember(itemId, server, fallbackMedia) { FocusRequester() }
    val detailFocusMemory = remember(itemId, server, fallbackMedia) { TvFocusMemory() }
    var initialFocusApplied by remember(itemId, server, fallbackMedia) { mutableStateOf(false) }
    var heroActionsFocused by remember(itemId, server, fallbackMedia) { mutableStateOf(false) }
    val hasPrimaryFocusTarget = (detail != null && (!loadingChildren || seasons.isNotEmpty() || boxsetItems.isNotEmpty() || albumTracks.isNotEmpty())) || (detail == null && mediaDetail != null)

    val episodeRanges = remember(seasonEpisodes) { buildTvEpisodeRanges(seasonEpisodes) }
    val safeRangeIndex = if (episodeRanges.isEmpty()) 0 else selectedRangeIndex.coerceIn(episodeRanges.indices)
    val visibleEpisodes = remember(seasonEpisodes, episodeRanges, safeRangeIndex) {
        if (episodeRanges.isEmpty()) {
            seasonEpisodes
        } else {
            val range = episodeRanges[safeRangeIndex]
            seasonEpisodes.subList(range.startIndex, range.endExclusive.coerceAtMost(seasonEpisodes.size))
        }
    }
    val visibleRangeStartIndex = if (episodeRanges.isEmpty()) 0 else episodeRanges[safeRangeIndex].startIndex
    val recommendedEpIdx = remember(seasonEpisodes) { recommendedTvEpisodeIndex(seasonEpisodes) }
    var focusedEpisodeGlobalIdx by remember(itemId, server, currentSeason?.itemId) { mutableStateOf<Int?>(null) }
    val activeEpisodeIndex = focusedEpisodeGlobalIdx?.takeIf { it in seasonEpisodes.indices } ?: recommendedEpIdx
    val seasonFocusRequesters = remember(seasons.size) { List(seasons.size) { FocusRequester() } }
    val rangeFocusRequesters = remember(episodeRanges.size) { List(episodeRanges.size) { FocusRequester() } }
    val episodeFocusRequesters = remember(currentSeason?.itemId, safeRangeIndex, visibleEpisodes.size) {
        List(visibleEpisodes.size) { FocusRequester() }
    }

    LaunchedEffect(currentSeason?.itemId, seasons.size) {
        val idx = seasons.indexOfFirst { it.itemId == currentSeason?.itemId }
        if (idx >= 0) seasonRowState.scrollToItem(idx)
    }

    LaunchedEffect(safeRangeIndex, episodeRanges.size) {
        if (episodeRanges.isNotEmpty()) rangeRowState.scrollToItem(safeRangeIndex)
    }

    // 进季/切区间时自动把分集横滑行滚到推荐续播集（或新区间第 1 集）。
    LaunchedEffect(currentSeason?.itemId, safeRangeIndex, seasonEpisodes.size, pendingScrollToRecommended) {
        if (visibleEpisodes.isEmpty()) return@LaunchedEffect
        val targetLocalIndex = if (pendingScrollToRecommended) {
            (recommendedEpIdx - visibleRangeStartIndex).coerceIn(0, visibleEpisodes.lastIndex)
        } else {
            0
        }
        episodeRowState.scrollToItem(targetLocalIndex)
    }

    // 播放器或版本弹窗覆盖详情页时通过 SideEffect 冻结焦点记忆，避免组合阶段产生副作用。
    SideEffect {
        if (!isActiveLayer) {
            detailFocusMemory.trackingEnabled = false
        }
    }

    LaunchedEffect(itemId, server, fallbackMedia, loading, hasPrimaryFocusTarget, isActiveLayer) {
        if (!loading && isActiveLayer) {
            detailFocusMemory.trackingEnabled = false
            androidx.compose.runtime.withFrameNanos { }
            if (initialFocusApplied && detailFocusMemory.hasTarget()) {
                var restored = detailFocusMemory.restore()
                if (!restored) {
                    androidx.compose.runtime.withFrameNanos { }
                    restored = detailFocusMemory.restore()
                }
                detailFocusMemory.trackingEnabled = true
                if (restored) return@LaunchedEffect
            }
            initialFocusApplied = true
            detailFocusMemory.trackingEnabled = true
            runCatching { detailInitialFocus.requestFocus() }
            // 首次进入聚焦主操作按钮后回顶，避免 BringIntoView 把顶栏「返回」与评分元数据滚出屏幕上方。
            androidx.compose.runtime.withFrameNanos { }
            detailListState.scrollToItem(0)
        }
    }

    // 焦点进入顶部 Hero 主操作按钮行时，若列表当前已向下滚动则一次性平滑回顶并恢复主背景；
    // 配合下方共享 heroBringIntoViewSpec 返回 0f，在按钮行横向切换时零像素上下跳动。
    LaunchedEffect(heroActionsFocused) {
        if (!heroActionsFocused) return@LaunchedEffect
        val heroBg = detail?.backdrop?.takeIf { it.isNotBlank() }
            ?: detail?.poster?.takeIf { it.isNotBlank() }
            ?: detail?.thumb?.takeIf { it.isNotBlank() }
            ?: mediaDetail?.backdropPath?.takeIf { it.isNotBlank() }
            ?: mediaDetail?.posterPath
        if (!heroBg.isNullOrBlank()) onBackdropChanged(heroBg)
        androidx.compose.runtime.withFrameNanos { }
        if (heroActionsFocused && (detailListState.firstVisibleItemIndex > 0 || detailListState.firstVisibleItemScrollOffset > 0)) {
            detailListState.animateScrollToItem(0)
        }
    }

    @OptIn(ExperimentalFoundationApi::class)
    val heroBringIntoViewSpec = rememberHeroAwareBringIntoViewSpec { heroActionsFocused }

    @OptIn(ExperimentalFoundationApi::class)
    CompositionLocalProvider(
        LocalTvFocusMemory provides detailFocusMemory,
        LocalBringIntoViewSpec provides heroBringIntoViewSpec,
    ) {
    Box(modifier = Modifier.fillMaxSize()) {
    LazyColumn(
        state = detailListState,
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(top = 20.dp, bottom = 52.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        // 顶部返回按钮 + 单集父剧集面包屑 + 服务器徽章（与其他 TV 二级页保持一致）
        item(key = "detail_topbar") {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 48.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    val backFallbackFocus = remember { FocusRequester() }
                    TvGlassPillButton(
                        text = moviePilotText("返回"),
                        icon = Icons.AutoMirrored.Rounded.ArrowBack,
                        onClick = onBack,
                        modifier = Modifier.focusRequester(if (!hasPrimaryFocusTarget) detailInitialFocus else backFallbackFocus),
                    )
                    // 单集详情页提供面包屑按钮，一键回到所属剧集与分季视图。
                    val epDetail = detail
                    if (epDetail != null && epDetail.itemType.equals("Episode", ignoreCase = true) && !epDetail.seriesId.isNullOrBlank()) {
                        TvGlassPillButton(
                            text = epDetail.seriesName.ifBlank { "查看所属剧集" },
                            icon = Icons.Rounded.Tv,
                            onClick = {
                                onOpenServerItem(
                                    epDetail.seriesId!!,
                                    epDetail.server.ifBlank { server },
                                    epDetail.seriesName.ifBlank { epDetail.title },
                                    epDetail.poster ?: epDetail.backdrop,
                                )
                            },
                        )
                    }
                }
                if (serverLabel.isNotBlank()) {
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(TvPalette.GlassCapsule)
                            .border(0.8.dp, TvPalette.Hairline, CircleShape)
                            .padding(horizontal = 14.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Box(modifier = Modifier.size(6.dp).clip(CircleShape).background(TvPalette.Success))
                        Text(serverLabel, color = TvPalette.TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    }
                }
            }
        }

        // 沉浸 Hero 元数据与操作区
        item(key = "detail_hero") {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 48.dp, end = 48.dp, top = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (rating != null && rating > 0.0) {
                        Text("★ ${"%.1f".format(rating)}", color = TvPalette.AccentGold, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                    }
                    val parts = buildList {
                        detail?.resolvedArtist?.takeIf { detail?.isMusicItem == true && it.isNotBlank() }?.let { add(it) }
                        if (year.isNotBlank()) add(year)
                        addAll(genres)
                        if (seasons.size > 1) add("共 ${seasons.size} 季")
                        else if (seasons.size == 1 && seasonEpisodes.isNotEmpty()) add("共 ${seasonEpisodes.size} 集")
                        if (detail?.isMusicAlbum == true) {
                            val count = albumTracks.size.takeIf { it > 0 } ?: detail?.childCount?.takeIf { it > 0 }
                            if (count != null) add("共 $count 首")
                        }
                        if (detail?.isAudioTrack == true) {
                            MoviePilotRepository.formatTrackDurationMs(detail?.durationMs)?.let { add(it) }
                        } else {
                            detail?.durationMs?.takeIf { it > 0 && seasons.isEmpty() }?.let { add("${it / 60000} 分钟") }
                        }
                    }
                    parts.forEachIndexed { idx, part ->
                        if (idx > 0 || (rating != null && rating > 0.0)) {
                            Text("·", color = TvPalette.TextMuted, fontSize = 13.5.sp)
                        }
                        Text(part, color = TvPalette.TextSecondary, fontSize = 13.5.sp)
                    }
                }

                Text(
                    text = title,
                    color = Color.White,
                    fontSize = 40.sp,
                    lineHeight = 48.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.widthIn(max = 720.dp),
                )

                if (overview.isNotBlank()) {
                    Text(
                        text = overview,
                        color = TvPalette.TextSecondary,
                        fontSize = 14.sp,
                        lineHeight = 20.5.sp,
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.widthIn(max = 640.dp),
                    )
                }

                Spacer(Modifier.height(4.dp))

                Row(
                    modifier = Modifier.onFocusChanged { state -> heroActionsFocused = state.hasFocus },
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val srvDetail = detail
                    val tvWatchedGreen = Color(0xFF34C759)
                    val tvFavoriteRed = Color(0xFFFF3B30)
                    if (srvDetail != null) {
                        val activeServer = srvDetail.server.ifBlank { server }
                        when {
                            seasons.isNotEmpty() -> {
                                val targetEp = seasonEpisodes.getOrNull(recommendedEpIdx)
                                val epNum = targetEp?.episodeNumber?.takeIf { it > 0 } ?: (recommendedEpIdx + 1)
                                val epResumeMs = targetEp?.resumePositionMs ?: 0L
                                val epHasActiveResume = targetEp != null && !targetEp.played && epResumeMs > 0L
                                val epProgress = if (targetEp != null) {
                                    computeTvProgressFraction(
                                        resumePositionMs = epResumeMs,
                                        durationMs = targetEp.durationMs,
                                        playedPercentage = targetEp.playedPercentage,
                                        isPlayed = targetEp.played,
                                    )
                                } else {
                                    0f
                                }
                                val epThumb = targetEp?.let { it.thumb ?: it.backdrop ?: it.poster } ?: srvDetail.backdrop
                                val epSrv = targetEp?.server?.ifBlank { activeServer } ?: activeServer
                                val epDisplay = targetEp?.let { formatTvEpisodeCardDisplay(it, recommendedEpIdx) }
                                val epTitle = if (epDisplay != null) {
                                    "${srvDetail.title} · ${epDisplay.episodeLabel} · ${epDisplay.title}"
                                } else {
                                    "${srvDetail.title} · 第 $epNum 集"
                                }
                                TvPlayProgressPillButton(
                                    text = when {
                                        targetEp != null -> "播放 E%02d".format(epNum)
                                        loadingEpisodes -> "正在载入分集…"
                                        else -> moviePilotText("立即播放")
                                    },
                                    timecode = if (epHasActiveResume) "· ${formatTvCinemaTimecode(epResumeMs)}" else null,
                                    progressFraction = epProgress,
                                    icon = Icons.Rounded.PlayArrow,
                                    modifier = Modifier.focusRequester(detailInitialFocus),
                                    onClick = {
                                        val ep = targetEp ?: return@TvPlayProgressPillButton
                                        onPlayServerItem(ep.itemId, epSrv, epTitle, epThumb, seasonEpisodes, recommendedEpIdx)
                                    },
                                )
                                if (epHasActiveResume && targetEp != null) {
                                    TvCircleIconButton(
                                        icon = Icons.Rounded.Replay,
                                        contentDescription = "从头播放",
                                        onClick = {
                                            (onRestartServerItem ?: onPlayServerItem)(
                                                targetEp.itemId,
                                                epSrv,
                                                epTitle,
                                                epThumb,
                                                seasonEpisodes,
                                                recommendedEpIdx,
                                            )
                                        },
                                    )
                                }
                            }
                            boxsetItems.isNotEmpty() -> {
                                val first = boxsetItems.first()
                                TvPlayProgressPillButton(
                                    text = "播放首部影片",
                                    icon = Icons.Rounded.PlayArrow,
                                    modifier = Modifier.focusRequester(detailInitialFocus),
                                    onClick = {
                                        onPlayServerItem(first.itemId, first.server.ifBlank { activeServer }, first.title, first.poster, emptyList(), 0)
                                    },
                                )
                            }
                            albumTracks.isNotEmpty() -> {
                                val startIdx = MoviePilotRepository.smartNextPlayableTrackIndex(albumTracks) ?: 0
                                val firstTrack = albumTracks[startIdx]
                                val trackResumeMs = firstTrack.resumePositionMs
                                val trackHasActiveResume = !firstTrack.played && trackResumeMs >= 1_000L
                                val trackProgress = computeTvProgressFraction(
                                    resumePositionMs = trackResumeMs,
                                    durationMs = firstTrack.durationMs,
                                    playedPercentage = firstTrack.playedPercentage,
                                    isPlayed = firstTrack.played,
                                )
                                TvPlayProgressPillButton(
                                    text = if (trackHasActiveResume) "播放" else "播放全部",
                                    timecode = if (trackHasActiveResume) formatTvCinemaTimecode(trackResumeMs) else null,
                                    progressFraction = trackProgress,
                                    icon = Icons.Rounded.PlayArrow,
                                    modifier = Modifier.focusRequester(detailInitialFocus),
                                    onClick = {
                                        val trackPoster = firstTrack.poster ?: srvDetail.poster
                                        val trackServer = firstTrack.server.ifBlank { activeServer }
                                        if (onPlayAudioItem != null) {
                                            onPlayAudioItem(
                                                firstTrack.itemId,
                                                trackServer,
                                                firstTrack.title,
                                                firstTrack.resolvedArtist,
                                                srvDetail.title,
                                                trackPoster,
                                                albumTracks,
                                                startIdx,
                                            )
                                        } else {
                                            onPlayServerItem(
                                                firstTrack.itemId,
                                                trackServer,
                                                firstTrack.title,
                                                trackPoster,
                                                albumTracks,
                                                startIdx,
                                            )
                                        }
                                    },
                                )
                            }
                            loadingChildren -> {
                                TvGlassPillButton(
                                    text = if (srvDetail.isMusicAlbum) "正在载入曲目…" else "正在载入片单…",
                                    primary = true,
                                    modifier = Modifier.focusRequester(detailInitialFocus),
                                    onClick = {},
                                )
                            }
                            else -> {
                                val resumeMs = srvDetail.resumePositionMs
                                val hasActiveResume = !isPlayed && resumeMs > 0L
                                val progressFraction = computeTvProgressFraction(
                                    resumePositionMs = resumeMs,
                                    durationMs = srvDetail.durationMs ?: srvDetail.mediaSources.firstOrNull()?.durationMs,
                                    playedPercentage = srvDetail.playedPercentage,
                                    isPlayed = isPlayed,
                                )
                                TvPlayProgressPillButton(
                                    text = if (hasActiveResume) "播放" else moviePilotText("立即播放"),
                                    timecode = if (hasActiveResume) formatTvCinemaTimecode(resumeMs) else null,
                                    progressFraction = progressFraction,
                                    icon = Icons.Rounded.PlayArrow,
                                    modifier = Modifier.focusRequester(detailInitialFocus),
                                    onClick = {
                                        if (srvDetail.isAudioTrack && onPlayAudioItem != null) {
                                            onPlayAudioItem(
                                                srvDetail.itemId,
                                                activeServer,
                                                srvDetail.title,
                                                srvDetail.resolvedArtist,
                                                srvDetail.album,
                                                srvDetail.poster ?: srvDetail.thumb,
                                                emptyList(),
                                                0,
                                            )
                                        } else {
                                            onPlayServerItem(srvDetail.itemId, activeServer, srvDetail.title, srvDetail.backdrop ?: srvDetail.poster, emptyList(), 0)
                                        }
                                    },
                                )
                                if (hasActiveResume && !srvDetail.isAudioTrack) {
                                    TvCircleIconButton(
                                        icon = Icons.Rounded.Replay,
                                        contentDescription = "从头播放",
                                        onClick = {
                                            (onRestartServerItem ?: onPlayServerItem)(
                                                srvDetail.itemId,
                                                activeServer,
                                                srvDetail.title,
                                                srvDetail.backdrop ?: srvDetail.poster,
                                                emptyList(),
                                                0,
                                            )
                                        },
                                    )
                                }
                            }
                        }

                        // 「标为已看」仅面向电影与当前聚焦（或默认续播）的单集；电影使用 2.3.0 圆形图标按钮，剧集带集号胶囊标明目标单集。
                        val playedTarget = resolveTvPlayedTarget(
                            detail = srvDetail,
                            fallbackServer = server,
                            isSeries = seasons.isNotEmpty(),
                            isBoxSet = boxsetItems.isNotEmpty(),
                            seasonEpisodes = seasonEpisodes,
                            activeEpisodeIndex = activeEpisodeIndex,
                        )
                        if (playedTarget != null) {
                            val currentPlayed = if (playedTarget.episodeIndex != null) playedTarget.played else isPlayed
                            val onTogglePlayed = {
                                if (!updatingPlayed) {
                                    updatingPlayed = true
                                    scope.launch {
                                        val target = !currentPlayed
                                        val epIdx = playedTarget.episodeIndex
                                        val seasonIdForUpdate = currentSeason?.itemId
                                        val originalEp = if (epIdx != null) seasonEpisodes.getOrNull(epIdx) else null
                                        if (epIdx != null && originalEp != null && originalEp.itemId == playedTarget.itemId) {
                                            // 点击后锁定当前操作集，避免推荐续播集顺延顶掉「已看」反馈并方便再次点击撤销。
                                            focusedEpisodeGlobalIdx = epIdx
                                            val updated = seasonEpisodes.mapIndexed { i, ep ->
                                                if (i == epIdx && ep.itemId == playedTarget.itemId) {
                                                    ep.copy(
                                                        played = target,
                                                        resumePositionMs = if (target) 0L else ep.resumePositionMs,
                                                        playedPercentage = if (target) 100.0 else 0.0,
                                                    )
                                                } else {
                                                    ep
                                                }
                                            }
                                            seasonEpisodes = updated
                                            if (seasonIdForUpdate != null) seasonEpisodesCache[seasonIdForUpdate] = updated
                                        } else {
                                            localPlayedOverride = target
                                            isPlayed = target
                                        }
                                        val result = repository.setMediaServerPlayed(playedTarget.server, playedTarget.itemId, target)
                                        if (result.isSuccess) {
                                            if (epIdx == null) {
                                                detail = detail?.copy(played = target)
                                            }
                                            val prefix = playedTarget.episodeLabel?.let { "$it " }.orEmpty()
                                            statusBanner = if (target) "${prefix}已标记为已看" else "${prefix}已标记为未看"
                                        } else {
                                            if (epIdx != null && originalEp != null) {
                                                // 失败时完整恢复原始分集对象，避免丢失 resumePositionMs / playedPercentage。
                                                val reverted = seasonEpisodes.mapIndexed { i, ep ->
                                                    if (i == epIdx && ep.itemId == originalEp.itemId) originalEp else ep
                                                }
                                                seasonEpisodes = reverted
                                                if (seasonIdForUpdate != null) seasonEpisodesCache[seasonIdForUpdate] = reverted
                                            } else {
                                                localPlayedOverride = !target
                                                isPlayed = !target
                                            }
                                            statusBanner = result.exceptionOrNull()?.message?.takeIf { it.isNotBlank() } ?: "观看状态更新失败"
                                        }
                                        updatingPlayed = false
                                    }
                                }
                            }
                            if (playedTarget.episodeLabel != null) {
                                TvGlassPillButton(
                                    text = if (currentPlayed) "${moviePilotText("已看")} · ${playedTarget.episodeLabel}" else "标为已看 · ${playedTarget.episodeLabel}",
                                    icon = if (currentPlayed) Icons.Rounded.CheckCircle else Icons.Rounded.Check,
                                    accentColor = if (currentPlayed) tvWatchedGreen else null,
                                    onClick = onTogglePlayed,
                                )
                            } else {
                                TvCircleIconButton(
                                    icon = if (currentPlayed) Icons.Rounded.CheckCircle else Icons.Outlined.CheckCircle,
                                    contentDescription = if (currentPlayed) "取消已观看" else "标记为已观看",
                                    activeTint = if (currentPlayed) tvWatchedGreen else null,
                                    onClick = onTogglePlayed,
                                )
                            }
                        }

                        TvCircleIconButton(
                            icon = if (isFavorite) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                            contentDescription = if (isFavorite) "取消收藏" else moviePilotText("收藏"),
                            activeTint = if (isFavorite) tvFavoriteRed else null,
                            onClick = {
                                if (updatingFavorite) return@TvCircleIconButton
                                updatingFavorite = true
                                scope.launch {
                                    val target = !isFavorite
                                    localFavoriteOverride = target
                                    isFavorite = target
                                    val result = repository.setMediaServerFavorite(
                                        server = activeServer,
                                        itemId = srvDetail.itemId,
                                        favorite = target,
                                        title = srvDetail.title,
                                        serverType = srvDetail.serverType.ifBlank { null },
                                        itemType = srvDetail.itemType.ifBlank { null },
                                        mediaType = srvDetail.mediaType.ifBlank { null },
                                        year = srvDetail.year.ifBlank { null },
                                        link = srvDetail.playUrl,
                                    )
                                    result.onSuccess { confirmed ->
                                        localFavoriteOverride = confirmed
                                        isFavorite = confirmed
                                        detail = detail?.copy(favorite = confirmed)
                                        statusBanner = if (confirmed) "已加入我的收藏" else "已取消收藏"
                                    }.onFailure { err ->
                                        localFavoriteOverride = !target
                                        isFavorite = !target
                                        statusBanner = err.message?.takeIf { it.isNotBlank() } ?: "收藏状态更新失败"
                                    }
                                    updatingFavorite = false
                                }
                            },
                        )

                        // 在播剧集即便已部分入库，也允许一键添加/取消追更订阅。
                        val isInLibrarySeries = !srvDetail.isMusicItem && (
                            srvDetail.itemType.equals("Series", ignoreCase = true) ||
                                srvDetail.mediaType.contains("剧", ignoreCase = true) ||
                                seasons.isNotEmpty() ||
                                (srvDetail.seasonCount ?: 0) > 0
                            )
                        if (isInLibrarySeries) {
                            TvGlassPillButton(
                                text = if (isSubscribed) moviePilotText("取消订阅") else moviePilotText("添加订阅"),
                                icon = if (isSubscribed) Icons.Rounded.CheckCircle else Icons.Rounded.BookmarkAdd,
                                destructive = isSubscribed,
                                onClick = {
                                    scope.launch {
                                        val card = srvDetail.toTvSubscribeCard()
                                        if (isSubscribed) {
                                            val (ok, msg) = repository.unsubscribeMediaWithMessage(card, card.season)
                                            if (ok) isSubscribed = false
                                            statusBanner = msg.ifBlank { if (ok) "已取消订阅" else "取消订阅失败" }
                                        } else {
                                            val draft = SubscribeItemDto(
                                                name = card.title,
                                                year = card.year,
                                                type = "电视剧",
                                                season = card.season,
                                                poster = card.posterPath,
                                                backdrop = card.backdropPath,
                                                mediaSource = card.source,
                                                mediaId = card.tmdbId?.toString() ?: card.doubanId ?: card.mediaId.orEmpty(),
                                            )
                                            val (ok, msg, _) = repository.createQuickSubscription(draft)
                                            if (ok) isSubscribed = true
                                            statusBanner = msg.ifBlank { if (ok) "订阅成功" else "添加订阅失败" }
                                        }
                                    }
                                },
                            )
                        }
                    } else if (mediaDetail != null) {
                        val card = mediaDetail!!
                        libraryMatch?.let { match ->
                            TvGlassPillButton(
                                text = "打开媒体库",
                                icon = Icons.Rounded.PlayArrow,
                                primary = true,
                                modifier = Modifier.focusRequester(detailInitialFocus),
                                onClick = { onOpenServerItem(match.itemId, match.server, card.title, card.posterPath) },
                            )
                        }
                        val subscribeFallbackFocus = remember { FocusRequester() }
                        TvGlassPillButton(
                            text = if (isSubscribed) moviePilotText("取消订阅") else moviePilotText("添加订阅"),
                            icon = if (isSubscribed) Icons.Rounded.CheckCircle else Icons.Rounded.BookmarkAdd,
                            primary = libraryMatch == null && !isSubscribed,
                            destructive = isSubscribed,
                            modifier = Modifier.focusRequester(if (libraryMatch == null) detailInitialFocus else subscribeFallbackFocus),
                            onClick = {
                                scope.launch {
                                    if (isSubscribed) {
                                        val (ok, msg) = repository.unsubscribeMediaWithMessage(card, card.season)
                                        if (ok) isSubscribed = false
                                        statusBanner = msg.ifBlank { if (ok) "已取消订阅" else "取消订阅失败" }
                                    } else {
                                        val draft = SubscribeItemDto(
                                            name = card.title,
                                            year = card.year,
                                            type = card.type,
                                            season = card.season,
                                            poster = card.posterPath,
                                            backdrop = card.backdropPath,
                                            mediaSource = card.source,
                                            mediaId = card.tmdbId?.toString() ?: card.doubanId ?: card.mediaId.orEmpty(),
                                        )
                                        val (ok, msg, _) = repository.createQuickSubscription(draft)
                                        if (ok) isSubscribed = true
                                        statusBanner = msg.ifBlank { if (ok) "订阅成功" else "添加订阅失败" }
                                    }
                                }
                            },
                        )
                    }
                }
            }
        }

        // 专辑曲目列表
        if (albumTracks.isNotEmpty()) {
            item(key = "detail_album_tracks") {
                TvShelfSection(title = "曲目列表", trailing = "共 ${albumTracks.size} 首") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 48.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        itemsIndexed(albumTracks, key = { idx, track -> "track_${idx}_${track.itemId}" }) { idx, track ->
                            val trackNum = track.effectiveTrackNumber ?: (idx + 1)
                            val posterUrl = track.poster ?: track.thumb ?: detail?.poster
                            val dur = MoviePilotRepository.formatTrackDurationMs(track.durationMs).orEmpty()
                            val sub = listOf(track.resolvedArtist, dur).filter { it.isNotBlank() }.joinToString(" · ")
                            TvPosterCard(
                                title = "$trackNum. ${track.title}",
                                subtitle = sub,
                                imageUrl = posterUrl,
                                width = 160.dp,
                                aspectRatio = 1f,
                                placeholderIcon = Icons.Rounded.MusicNote,
                                onFocused = { onBackdropChanged(posterUrl ?: detail?.poster) },
                                onClick = {
                                    val trackServer = track.server.ifBlank { detail?.server.orEmpty() }
                                    if (onPlayAudioItem != null) {
                                        onPlayAudioItem(
                                            track.itemId,
                                            trackServer,
                                            track.title,
                                            track.resolvedArtist,
                                            detail?.title.orEmpty(),
                                            posterUrl,
                                            albumTracks,
                                            idx,
                                        )
                                    } else {
                                        onPlayServerItem(
                                            track.itemId,
                                            trackServer,
                                            track.title,
                                            posterUrl,
                                            albumTracks,
                                            idx,
                                        )
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }

        // 剧集选季按钮条 + 20 集选集区间条 + 标准影院单行横滑分集卡
        if (seasons.isNotEmpty() && detail != null) {
            val parentSeries = detail!!
            item(key = "detail_episodes_section") {
                val watchedCount = remember(seasonEpisodes) { seasonEpisodes.count { it.played } }
                val trailingSummary = buildList {
                    if (seasonEpisodes.isNotEmpty()) add("共 ${seasonEpisodes.size} 集")
                    if (watchedCount > 0) add("已看 $watchedCount 集")
                }.joinToString(" · ")
                val sectionTitle = if (seasons.size == 1 && currentSeason != null) {
                    "分集 · ${formatTvSeasonLabel(currentSeason)}"
                } else {
                    "分集"
                }

                Column(
                    modifier = Modifier.fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 48.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = sectionTitle,
                            color = TvPalette.TextPrimary,
                            fontSize = 18.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        if (trailingSummary.isNotBlank()) {
                            Text(
                                text = trailingSummary,
                                color = TvPalette.TextMuted,
                                fontSize = 13.sp,
                            )
                        }
                    }

                    // 多季场景：横向选季胶囊按钮条（进入时默认落到当前选中季，首尾不向左右越界）
                    if (seasons.size > 1) {
                        LazyRow(
                            state = seasonRowState,
                            modifier = Modifier
                                .fillMaxWidth()
                                .focusProperties {
                                    enter = {
                                        val targetIdx = seasons.indexOfFirst { it.itemId == currentSeason?.itemId }.coerceAtLeast(0)
                                        if (seasonRowState.layoutInfo.visibleItemsInfo.any { it.index == targetIdx }) {
                                            seasonFocusRequesters.getOrNull(targetIdx) ?: FocusRequester.Default
                                        } else {
                                            FocusRequester.Default
                                        }
                                    }
                                }
                                .focusGroup(),
                            contentPadding = PaddingValues(horizontal = 48.dp, vertical = 4.dp),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            itemsIndexed(seasons, key = { idx, s -> "season_${idx}_${s.itemId}" }) { idx, season ->
                                val isSelected = currentSeason?.itemId == season.itemId
                                TvDetailTabPill(
                                    label = formatTvSeasonLabel(season),
                                    selected = isSelected,
                                    modifier = Modifier
                                        .focusRequester(seasonFocusRequesters[idx])
                                        .focusProperties {
                                            if (idx == 0) left = FocusRequester.Cancel
                                            if (idx == seasons.lastIndex) right = FocusRequester.Cancel
                                            up = detailInitialFocus
                                        },
                                    onFocused = { focusedSeasonId = season.itemId },
                                    onClick = {
                                        focusedSeasonId = season.itemId
                                        activeSeason = season
                                    },
                                )
                            }
                        }
                    }

                    // 单季多集或长季（> 20 集）：横向 20 集选集区间胶囊按钮条
                    if (episodeRanges.isNotEmpty()) {
                        LazyRow(
                            state = rangeRowState,
                            modifier = Modifier
                                .fillMaxWidth()
                                .focusProperties {
                                    enter = {
                                        if (rangeRowState.layoutInfo.visibleItemsInfo.any { it.index == safeRangeIndex }) {
                                            rangeFocusRequesters.getOrNull(safeRangeIndex) ?: FocusRequester.Default
                                        } else {
                                            FocusRequester.Default
                                        }
                                    }
                                }
                                .focusGroup(),
                            contentPadding = PaddingValues(horizontal = 48.dp, vertical = 4.dp),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            itemsIndexed(episodeRanges, key = { idx, range -> "range_${currentSeason?.itemId}_${idx}_${range.startIndex}_${range.label}" }) { idx, range ->
                                TvDetailTabPill(
                                    label = range.label,
                                    selected = idx == safeRangeIndex,
                                    modifier = Modifier
                                        .focusRequester(rangeFocusRequesters[idx])
                                        .focusProperties {
                                            if (idx == 0) left = FocusRequester.Cancel
                                            if (idx == episodeRanges.lastIndex) right = FocusRequester.Cancel
                                            if (seasons.size <= 1) up = detailInitialFocus
                                        },
                                    onFocused = { focusedRangeIndex = idx },
                                    onClick = {
                                        focusedRangeIndex = idx
                                        selectedRangeIndex = idx
                                        pendingScrollToRecommended = false
                                    },
                                )
                            }
                        }
                    }

                    if (loadingEpisodes && visibleEpisodes.isEmpty()) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(180.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            CircularProgressIndicator(
                                color = TvPalette.PrimaryFill,
                                modifier = Modifier.size(30.dp),
                                strokeWidth = 2.6.dp,
                            )
                        }
                    } else if (visibleEpisodes.isNotEmpty()) {
                        val showOverviewSlot = remember(visibleEpisodes) {
                            visibleEpisodes.any { it.overview.isNotBlank() }
                        }
                        var lastFocusedEpisodeLocalIdx by remember(currentSeason?.itemId, safeRangeIndex) {
                            mutableStateOf<Int?>(null)
                        }
                        LazyRow(
                            state = episodeRowState,
                            modifier = Modifier
                                .fillMaxWidth()
                                .focusProperties {
                                    enter = {
                                        val preferredLocal = lastFocusedEpisodeLocalIdx
                                            ?.takeIf { it in visibleEpisodes.indices }
                                            ?: if (pendingScrollToRecommended) {
                                                (recommendedEpIdx - visibleRangeStartIndex).coerceIn(0, visibleEpisodes.lastIndex)
                                            } else {
                                                0
                                            }
                                        if (episodeRowState.layoutInfo.visibleItemsInfo.any { it.index == preferredLocal }) {
                                            episodeFocusRequesters.getOrNull(preferredLocal) ?: FocusRequester.Default
                                        } else {
                                            FocusRequester.Default
                                        }
                                    }
                                }
                                .focusGroup(),
                            contentPadding = PaddingValues(horizontal = 48.dp, vertical = 10.dp),
                            horizontalArrangement = Arrangement.spacedBy(18.dp),
                        ) {
                            itemsIndexed(visibleEpisodes, key = { localIdx, ep -> "ep_${safeRangeIndex}_${localIdx}_${ep.itemId}" }) { localIdx, ep ->
                                val globalIdx = visibleRangeStartIndex + localIdx
                                val display = formatTvEpisodeCardDisplay(ep, globalIdx)
                                val thumb = ep.thumb ?: ep.backdrop ?: ep.poster ?: parentSeries.backdrop
                                TvEpisodeCard(
                                    episodeLabel = display.episodeLabel,
                                    title = display.title,
                                    imageUrl = thumb,
                                    overview = ep.overview.trim(),
                                    showOverviewSlot = showOverviewSlot,
                                    airDate = display.airDate,
                                    stillBandText = display.stillBandText,
                                    watched = ep.played,
                                    progressFraction = display.progressFraction,
                                    modifier = Modifier
                                        .focusRequester(episodeFocusRequesters[localIdx])
                                        .focusProperties {
                                            if (localIdx == 0) left = FocusRequester.Cancel
                                            if (localIdx == visibleEpisodes.lastIndex) right = FocusRequester.Cancel
                                        },
                                    onFocused = {
                                        lastFocusedEpisodeLocalIdx = localIdx
                                        focusedEpisodeGlobalIdx = globalIdx
                                        onBackdropChanged(thumb)
                                    },
                                    onClick = {
                                        onPlayServerItem(
                                            ep.itemId,
                                            ep.server.ifBlank { parentSeries.server.ifBlank { server } },
                                            "${parentSeries.title} · ${display.episodeLabel} · ${display.title}",
                                            thumb,
                                            seasonEpisodes,
                                            globalIdx,
                                        )
                                    },
                                )
                            }
                        }
                    } else {
                        Text(
                            text = "本季暂无可播放分集",
                            color = TvPalette.TextMuted,
                            fontSize = 13.5.sp,
                            modifier = Modifier.padding(horizontal = 48.dp, vertical = 12.dp),
                        )
                    }
                }
            }
        }

        // 合集影片列表
        if (boxsetItems.isNotEmpty()) {
            item(key = "detail_boxset") {
                TvShelfSection(title = "合集影片", trailing = "共 ${boxsetItems.size} 部") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 48.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        itemsIndexed(boxsetItems, key = { idx, child -> "box_${idx}_${child.itemId}" }) { _, child ->
                            val posterUrl = child.poster ?: child.imageUrl ?: child.thumb
                            TvPosterCard(
                                title = child.title,
                                subtitle = child.year,
                                imageUrl = posterUrl,
                                width = 148.dp,
                                onFocused = { onBackdropChanged(child.backdrop ?: posterUrl) },
                                onClick = {
                                    onOpenServerItem(child.itemId, child.server.ifBlank { detail?.server.orEmpty() }, child.title, posterUrl)
                                },
                            )
                        }
                    }
                }
            }
        }

        // 演职人员（支持遥控器点击直达搜索）
        val cast = detail?.people.orEmpty().take(16)
        if (cast.isNotEmpty()) {
            item(key = "detail_cast") {
                TvShelfSection(title = "演职人员") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 48.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        itemsIndexed(cast, key = { idx, person -> "cast_${idx}_${person.id}_${person.name}" }) { _, person ->
                            var castFocused by remember { mutableStateOf(false) }
                            val clickableMod = if (onSearchCast != null && person.name.isNotBlank()) {
                                Modifier.clickable { onSearchCast(person.name) }
                            } else {
                                Modifier.focusable()
                            }
                            Column(
                                modifier = Modifier
                                    .width(104.dp)
                                    .tvTrackFocus()
                                    .onFocusChanged { castFocused = it.isFocused }
                                    .then(clickableMod),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(76.dp)
                                        .border(2.dp, if (castFocused) Color.White else Color.Transparent, CircleShape)
                                        .clip(CircleShape)
                                        .background(TvPalette.DeepSurface),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    if (!person.image.isNullOrBlank()) {
                                        AsyncImage(
                                            model = person.image,
                                            contentDescription = person.name,
                                            contentScale = ContentScale.Crop,
                                            modifier = Modifier.fillMaxSize(),
                                        )
                                    } else {
                                        Text(person.name.take(1), color = TvPalette.TextSecondary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                                    }
                                }
                                Text(
                                    text = person.name,
                                    color = if (castFocused) Color.White else TvPalette.TextPrimary,
                                    fontSize = 13.sp,
                                    fontWeight = if (castFocused) FontWeight.SemiBold else FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (person.role.isNotBlank()) {
                                    Text(
                                        text = person.role,
                                        color = TvPalette.TextMuted,
                                        fontSize = 12.5.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }

        // 你可能喜欢
        if (similarItems.isNotEmpty()) {
            item(key = "detail_similar") {
                TvShelfSection(title = "你可能喜欢") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 48.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        itemsIndexed(similarItems, key = { idx, sim -> "sim_${idx}_${sim.serverItemId}_${sim.tmdbId}_${sim.title}" }) { _, sim ->
                            val posterUrl = sim.posterPath ?: sim.backdropPath
                            TvPosterCard(
                                title = sim.title,
                                subtitle = sim.year.ifBlank { sim.type },
                                imageUrl = posterUrl,
                                badge = if (sim.voteAverage > 0.0) "★ ${"%.1f".format(sim.voteAverage)}" else "",
                                width = 148.dp,
                                onFocused = { onBackdropChanged(sim.backdropPath ?: posterUrl) },
                                onClick = {
                                    val sid = sim.serverItemId
                                    if (!sid.isNullOrBlank()) {
                                        onOpenServerItem(sid, sim.serverName.orEmpty(), sim.title, posterUrl)
                                    } else {
                                        onOpenMedia(sim)
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
    }

    // 顶部居中不透明轻提示胶囊：独立悬浮于安全区，避免向下滚动时与正文文字透底重叠。
    if (!statusBanner.isNullOrBlank()) {
        Box(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .padding(top = 18.dp, start = 48.dp, end = 48.dp)
                .shadow(14.dp, CircleShape, ambientColor = Color.Black, spotColor = Color.Black)
                .clip(CircleShape)
                .background(Color(0xF2161A26))
                .border(1.dp, TvPalette.AccentGold.copy(alpha = 0.55f), CircleShape)
                .padding(horizontal = 18.dp, vertical = 8.dp),
        ) {
            Text(
                text = statusBanner!!,
                color = TvPalette.AccentGold,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
    }
    }
}

/** 将已入库的媒体服务器剧集条目转换为订阅检查与快捷订阅所需的媒体卡片。 */
private fun MediaServerItemDetailDto.toTvSubscribeCard(): MediaCardItem {
    val resolvedSource = mediaSource?.takeIf { it.isNotBlank() }
        ?: if (!tmdbId.isNullOrBlank() && tmdbId != "0") "themoviedb"
        else if (!doubanId.isNullOrBlank() && doubanId != "0") "douban"
        else "themoviedb"
    return MediaCardItem(
        title = seriesName.ifBlank { title },
        year = year,
        type = "电视剧",
        posterPath = poster,
        backdropPath = backdrop,
        source = resolvedSource,
        tmdbId = tmdbId?.toIntOrNull(),
        doubanId = doubanId,
        mediaId = mediaId ?: tmdbId ?: doubanId,
        season = seasonNumber,
    )
}
