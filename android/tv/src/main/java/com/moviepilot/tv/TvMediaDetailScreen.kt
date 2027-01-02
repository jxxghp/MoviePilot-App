package com.moviepilot.tv

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.focusable
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.rounded.Album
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaLibraryStatusDto
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerItemDetailDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SubscribeItemDto
import java.util.Locale
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** 发现页仅使用当前成员获准访问的完整媒体库定位，不根据片名猜测服务器。 */
internal fun MediaLibraryStatusDto.tvLibraryTarget(): MediaLibraryStatusDto? =
    takeIf { inLibrary && itemId.isNotBlank() && server.isNotBlank() }

/** 优先打开季号最小的正片季（跳过第 0 季特别篇），兼容后端按季号倒序返回的情况。 */
internal fun preferredTvSeason(seasons: List<MediaServerBrowseItemDto>): MediaServerBrowseItemDto? =
    seasons.filter { (it.seasonNumber ?: 0) >= 1 }.minByOrNull { it.seasonNumber ?: Int.MAX_VALUE }
        ?: seasons.firstOrNull()

/** 将 TV 端毫秒级续播位置格式化为固定宽度的 `HH:MM:SS` 时间码（如 `00:15:15`）。 */
internal fun formatTvCinemaTimecode(positionMs: Long): String {
    val totalSec = (positionMs / 1000L).coerceAtLeast(0L)
    val h = totalSec / 3600L
    val m = (totalSec % 3600L) / 60L
    val s = totalSec % 60L
    return String.format(Locale.US, "%02d:%02d:%02d", h, m, s)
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

/**
 * Android TV 媒体详情（严格对标 Apple TV 14-detail & 15-detail-season 三层结构）：
 * - 第一层：全幅零模糊高清剧照氛围背景 + 顶栏莹白返回按钮与服务器徽章 + 极简点分元数据 + 42sp 影院标题 + 分季/演职员/你可能喜欢
 * - 第二层：单季详情页（面包屑 + 3 列 16:9 无边框完整分集网格）
 * - 第三层：拉起全屏 MPV 4K 遥控器播放器
 */
@Composable
fun TvMediaDetailScreen(
    repository: MoviePilotRepository,
    itemId: String?,
    server: String,
    fallbackMedia: MediaCardItem?,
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
    var smartResumeEpisode by remember { mutableStateOf<Triple<MediaServerBrowseItemDto, List<MediaServerBrowseItemDto>, Int>?>(null) }
    var smartResumeHasProgress by remember { mutableStateOf(false) }
    var boxsetItems by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var albumTracks by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var similarItems by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var selectedSeason by remember { mutableStateOf<MediaServerBrowseItemDto?>(null) }
    var seasonEpisodes by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    val seasonEpisodesCache = remember(itemId, server) { mutableStateMapOf<String, List<MediaServerBrowseItemDto>>() }
    var loadingEpisodes by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var loadingChildren by remember { mutableStateOf(false) }
    var isFavorite by remember { mutableStateOf(false) }
    var isSubscribed by remember { mutableStateOf(false) }
    var libraryMatch by remember(itemId, server, fallbackMedia) { mutableStateOf<MediaLibraryStatusDto?>(null) }
    var statusBanner by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(repository, sessionOwner, itemId, server, fallbackMedia) {
        val owner = sessionOwner
        detail = null
        mediaDetail = fallbackMedia
        isSubscribed = false
        loading = true
        loadingChildren = false
        loadingEpisodes = false
        isFavorite = false
        libraryMatch = null
        statusBanner = null
        selectedSeason = null
        seasonEpisodes = emptyList()
        seasons = emptyList()
        smartResumeEpisode = null
        smartResumeHasProgress = false
        boxsetItems = emptyList()
        albumTracks = emptyList()
        similarItems = emptyList()

        if (!itemId.isNullOrBlank()) {
            val loaded = runCatching {
                repository.fetchMediaServerItemDetail(itemId, server, enrichMetadata = false)
            }.getOrNull()
            currentCoroutineContext().ensureActive()
            if (!repository.isGlobalSearchSessionCurrent(owner)) return@LaunchedEffect
            detail = loaded
            loading = false
            if (loaded != null) {
                val activeServer = loaded.server.ifBlank { server }
                isFavorite = loaded.favorite == true
                onBackdropChanged(loaded.backdrop?.takeIf { it.isNotBlank() } ?: loaded.poster ?: loaded.thumb)
                val isMusicAlbum = loaded.isMusicAlbum
                val isMusicDetail = loaded.isMusicItem
                val isSeries = !isMusicDetail && (loaded.itemType.equals("Series", ignoreCase = true) ||
                    loaded.mediaType.contains("剧", ignoreCase = true) || (loaded.seasonCount ?: 0) > 0)
                val isBoxSet = loaded.itemType.equals("BoxSet", ignoreCase = true) ||
                    loaded.itemType.equals("CollectionFolder", ignoreCase = true)
                loadingChildren = isSeries || isBoxSet || isMusicAlbum
                coroutineScope {
                    if (loadingChildren) {
                        launch {
                            try {
                                if (isSeries) {
                                    val loadedSeasons = runCatching {
                                        repository.fetchMediaServerSeasons(loaded.itemId, activeServer)
                                    }.getOrDefault(emptyList())
                                    currentCoroutineContext().ensureActive()
                                    if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
                                    seasons = loadedSeasons
                                    // 异步解析首季/续播集，让剧集详情页可直接一键续播或从第 1 集起播，同时保留分季入口。
                                    val targetSeason = preferredTvSeason(loadedSeasons)
                                    if (targetSeason != null) {
                                        launch {
                                            val eps = runCatching {
                                                repository.fetchMediaServerSeasonEpisodes(
                                                    seriesId = loaded.itemId,
                                                    server = activeServer,
                                                    seasonId = targetSeason.itemId,
                                                    seasonNumber = targetSeason.seasonNumber,
                                                )
                                            }.getOrDefault(emptyList())
                                            currentCoroutineContext().ensureActive()
                                            if (!repository.isGlobalSearchSessionCurrent(owner) || eps.isEmpty()) return@launch
                                            seasonEpisodesCache[targetSeason.itemId] = eps
                                            val smartIdx = MoviePilotRepository.smartNextPlayableEpisodeIndex(eps) ?: 0
                                            val ep = eps[smartIdx]
                                            smartResumeHasProgress = ep.resumePositionMs >= 1_000L || ep.playedPercentage > 1.0 || eps.any { it.played }
                                            smartResumeEpisode = Triple(ep, eps, smartIdx)
                                        }
                                    }
                                }
                                if (isBoxSet) {
                                    val items = runCatching {
                                        repository.fetchMediaServerBrowse(
                                            server = activeServer, parentId = loaded.itemId, limit = 100,
                                        ).items
                                    }.getOrDefault(emptyList())
                                    currentCoroutineContext().ensureActive()
                                    if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
                                    boxsetItems = items
                                }
                                if (isMusicAlbum) {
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
                            } finally {
                                if (currentCoroutineContext().isActive && repository.isGlobalSearchSessionCurrent(owner)) {
                                    loadingChildren = false
                                }
                            }
                        }
                    }
                    if (!isMusicDetail) {
                        launch {
                            val enriched = runCatching {
                                repository.enrichMediaServerItemDetail(loaded, activeServer, owner)
                            }.getOrDefault(loaded)
                            currentCoroutineContext().ensureActive()
                            if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
                            detail = enriched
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

    // 第二层：单季详情页（剧集名 › 第 X 季 + 3 列 16:9 分集网格）
    androidx.activity.compose.BackHandler(enabled = selectedSeason != null) { selectedSeason = null }
    val activeSeason = selectedSeason
    if (activeSeason != null && detail != null) {
        val parentSeries = detail!!
        val seasonInitialFocus = remember(activeSeason.itemId) { FocusRequester() }
        LaunchedEffect(repository, sessionOwner, parentSeries.itemId, activeSeason.itemId) {
            val cachedEps = seasonEpisodesCache[activeSeason.itemId]
            if (cachedEps != null) {
                seasonEpisodes = cachedEps
                loadingEpisodes = false
                return@LaunchedEffect
            }
            loadingEpisodes = true
            val loadedEpisodes = runCatching {
                repository.fetchMediaServerSeasonEpisodes(
                    seriesId = parentSeries.itemId,
                    server = parentSeries.server,
                    seasonId = activeSeason.itemId,
                    seasonNumber = activeSeason.seasonNumber,
                )
            }.getOrDefault(emptyList())
            currentCoroutineContext().ensureActive()
            if (!repository.isGlobalSearchSessionCurrent(sessionOwner)) return@LaunchedEffect
            seasonEpisodes = loadedEpisodes
            if (loadedEpisodes.isNotEmpty()) {
                seasonEpisodesCache[activeSeason.itemId] = loadedEpisodes
            }
            loadingEpisodes = false
        }
        LaunchedEffect(activeSeason.itemId, loadingEpisodes, seasonEpisodes.isNotEmpty()) {
            if (!loadingEpisodes) {
                androidx.compose.runtime.withFrameNanos { }
                runCatching { seasonInitialFocus.requestFocus() }
            }
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 48.dp, vertical = 22.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                val firstEp = seasonEpisodes.firstOrNull()
                val backFallbackFocus = remember { FocusRequester() }
                TvGlassPillButton(
                    text = "返回剧集",
                    icon = Icons.AutoMirrored.Rounded.ArrowBack,
                    onClick = { selectedSeason = null },
                    modifier = Modifier.focusRequester(if (firstEp == null) seasonInitialFocus else backFallbackFocus),
                )
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "${parentSeries.title}  ›  ${activeSeason.title.ifBlank { "第 ${activeSeason.seasonNumber ?: 1} 季" }}",
                        color = Color.White,
                        fontSize = 26.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = "共 ${seasonEpisodes.size} 集 · 按遥控器确认键立即播放",
                        color = TvPalette.TextSecondary,
                        fontSize = 13.sp,
                    )
                }
                if (firstEp != null) {
                    TvGlassPillButton(
                        text = "从第 ${firstEp.episodeNumber ?: 1} 集播放",
                        icon = Icons.Rounded.PlayArrow,
                        primary = true,
                        modifier = Modifier.focusRequester(seasonInitialFocus),
                        onClick = {
                            onPlayServerItem(
                                firstEp.itemId,
                                firstEp.server.ifBlank { parentSeries.server },
                                "${parentSeries.title} · ${firstEp.title}",
                                firstEp.thumb ?: firstEp.poster ?: parentSeries.backdrop,
                                seasonEpisodes,
                                0,
                            )
                        },
                    )
                }
            }

            if (loadingEpisodes) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.PrimaryFill)
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(3),
                    contentPadding = PaddingValues(bottom = 28.dp),
                    horizontalArrangement = Arrangement.spacedBy(20.dp),
                    verticalArrangement = Arrangement.spacedBy(20.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    items(seasonEpisodes, key = { it.itemId }) { ep ->
                        val epNum = ep.episodeNumber?.let { "第 $it 集" }.orEmpty()
                        val epTitle = if (epNum.isNotBlank() && !ep.title.contains(epNum)) "$epNum · ${ep.title}" else ep.title
                        val duration = ep.durationMs?.takeIf { it > 0 }?.let { "${it / 60000} 分钟" }.orEmpty()
                        val subtitle = listOf(duration, ep.overview).filter { it.isNotBlank() }.joinToString(" · ")
                        val thumb = ep.thumb ?: ep.backdrop ?: ep.poster ?: parentSeries.backdrop
                        TvLandscapeCard(
                            title = epTitle,
                            subtitle = subtitle,
                            imageUrl = thumb,
                            badge = if (ep.played) "已看" else "",
                            progressFraction = if (ep.playedPercentage > 0.0) (ep.playedPercentage / 100.0).toFloat() else null,
                            modifier = Modifier.fillMaxWidth(),
                            onFocused = { onBackdropChanged(thumb) },
                            onClick = {
                                onPlayServerItem(
                                    ep.itemId,
                                    ep.server.ifBlank { parentSeries.server },
                                    "${parentSeries.title} · $epTitle",
                                    thumb,
                                    seasonEpisodes,
                                    seasonEpisodes.indexOf(ep),
                                )
                            },
                        )
                    }
                }
            }
        }
        return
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
    var isPlayed by remember(detail?.itemId, detail?.played) { mutableStateOf(detail?.played == true) }
    val detailListState = rememberLazyListState()
    val detailInitialFocus = remember(itemId, server, fallbackMedia) { FocusRequester() }
    val hasPrimaryFocusTarget = (detail != null && (!loadingChildren || seasons.isNotEmpty() || boxsetItems.isNotEmpty() || albumTracks.isNotEmpty())) || (detail == null && mediaDetail != null)

    LaunchedEffect(itemId, server, fallbackMedia, selectedSeason, loading, hasPrimaryFocusTarget) {
        if (!loading && selectedSeason == null) {
            androidx.compose.runtime.withFrameNanos { }
            runCatching { detailInitialFocus.requestFocus() }
            // 聚焦主操作按钮后回顶，避免 BringIntoView 把顶栏「返回」与评分元数据滚出屏幕上方。
            androidx.compose.runtime.withFrameNanos { }
            detailListState.scrollToItem(0)
        }
    }

    // 第一层：对标 Apple TV 14-detail（全幅无模糊背景 + 顶部左返回右服务器徽章 + 极简文字 Hero + 分季/演职员/你可能喜欢）
    LazyColumn(
        state = detailListState,
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(top = 20.dp, bottom = 52.dp),
        verticalArrangement = Arrangement.spacedBy(26.dp),
    ) {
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
                    if (!statusBanner.isNullOrBlank()) {
                        TvMetaPill(statusBanner!!, highlight = true)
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

        // 沉浸 Hero 元数据与操作区（无笨重左侧海报框，让高清背景完整呼吸）
        item(key = "detail_hero") {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 48.dp, end = 48.dp, top = 36.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // 极简点分元数据行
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
                        if (seasons.isNotEmpty()) add("共 ${seasons.size} 季")
                        if (detail?.isMusicAlbum == true) {
                            val count = albumTracks.size.takeIf { it > 0 } ?: detail?.childCount?.takeIf { it > 0 }
                            if (count != null) add("共 $count 首")
                        }
                        if (detail?.isAudioTrack == true) {
                            MoviePilotRepository.formatTrackDurationMs(detail?.durationMs)?.let { add(it) }
                        } else {
                            detail?.durationMs?.takeIf { it > 0 }?.let { add("${it / 60000} 分钟") }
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
                    fontSize = 42.sp,
                    lineHeight = 50.sp,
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
                        lineHeight = 21.sp,
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.widthIn(max = 640.dp),
                    )
                }

                Spacer(Modifier.height(4.dp))

                Row(
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val srvDetail = detail
                    val tvWatchedGreen = Color(0xFF34C759)
                    val tvFavoriteRed = Color(0xFFFF3B30)
                    if (srvDetail != null) {
                        when {
                            seasons.isNotEmpty() -> {
                                val smart = smartResumeEpisode
                                if (smart != null) {
                                    val (resumeEp, epList, epIdx) = smart
                                    val epNum = resumeEp.episodeNumber ?: (epIdx + 1)
                                    val epResumeMs = resumeEp.resumePositionMs
                                    val epHasActiveResume = !resumeEp.played && epResumeMs > 0L
                                    val epProgress = computeTvProgressFraction(
                                        resumePositionMs = epResumeMs,
                                        durationMs = resumeEp.durationMs,
                                        playedPercentage = resumeEp.playedPercentage,
                                        isPlayed = resumeEp.played,
                                    )
                                    val epThumb = resumeEp.thumb ?: resumeEp.backdrop ?: resumeEp.poster ?: srvDetail.backdrop
                                    val epSrv = resumeEp.server.ifBlank { srvDetail.server }
                                    val epTitle = "${srvDetail.title} · 第 $epNum 集"
                                    TvPlayProgressPillButton(
                                        text = "播放 E%02d".format(epNum),
                                        timecode = if (epHasActiveResume) "· ${formatTvCinemaTimecode(epResumeMs)}" else null,
                                        progressFraction = epProgress,
                                        icon = Icons.Rounded.PlayArrow,
                                        modifier = Modifier.focusRequester(detailInitialFocus),
                                        onClick = {
                                            onPlayServerItem(resumeEp.itemId, epSrv, epTitle, epThumb, epList, epIdx)
                                        },
                                    )
                                    if (epHasActiveResume) {
                                        TvCircleIconButton(
                                            icon = Icons.Rounded.Replay,
                                            contentDescription = "从头播放",
                                            onClick = {
                                                (onRestartServerItem ?: onPlayServerItem)(
                                                    resumeEp.itemId,
                                                    epSrv,
                                                    epTitle,
                                                    epThumb,
                                                    epList,
                                                    epIdx,
                                                )
                                            },
                                        )
                                    }
                                }
                                TvGlassPillButton(
                                    text = "浏览分季（${seasons.size} 季）",
                                    icon = Icons.Rounded.PlayArrow,
                                    primary = smart == null,
                                    modifier = if (smart == null) Modifier.focusRequester(detailInitialFocus) else Modifier,
                                    onClick = {
                                        selectedSeason = preferredTvSeason(seasons)
                                    },
                                )
                            }
                            boxsetItems.isNotEmpty() -> {
                                val first = boxsetItems.first()
                                TvPlayProgressPillButton(
                                    text = "播放首部影片",
                                    icon = Icons.Rounded.PlayArrow,
                                    modifier = Modifier.focusRequester(detailInitialFocus),
                                    onClick = {
                                        onPlayServerItem(first.itemId, first.server.ifBlank { srvDetail.server }, first.title, first.poster, emptyList(), 0)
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
                                        val trackServer = firstTrack.server.ifBlank { srvDetail.server }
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
                                    enabled = false,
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
                                                srvDetail.server,
                                                srvDetail.title,
                                                srvDetail.resolvedArtist,
                                                srvDetail.album,
                                                srvDetail.poster ?: srvDetail.thumb,
                                                emptyList(),
                                                0,
                                            )
                                        } else {
                                            onPlayServerItem(srvDetail.itemId, srvDetail.server, srvDetail.title, srvDetail.backdrop ?: srvDetail.poster, emptyList(), 0)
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
                                                srvDetail.server,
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

                        val isTvBoxSet = srvDetail.itemType.equals("BoxSet", ignoreCase = true) ||
                            srvDetail.itemType.equals("CollectionFolder", ignoreCase = true)
                        if (!srvDetail.isMusicItem && !isTvBoxSet) {
                            TvCircleIconButton(
                                icon = if (isPlayed) Icons.Rounded.CheckCircle else Icons.Outlined.CheckCircle,
                                contentDescription = if (isPlayed) "取消已观看" else "标记为已观看",
                                activeTint = if (isPlayed) tvWatchedGreen else null,
                                onClick = {
                                    scope.launch {
                                        val target = !isPlayed
                                        isPlayed = target
                                        val result = repository.setMediaServerPlayed(srvDetail.server, srvDetail.itemId, target)
                                        statusBanner = if (result.isSuccess) {
                                            if (target) "已标记为已看" else "已标记为未看"
                                        } else {
                                            isPlayed = !target
                                            "观看状态更新失败"
                                        }
                                    }
                                },
                            )
                        }

                        TvCircleIconButton(
                            icon = if (isFavorite) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                            contentDescription = if (isFavorite) "取消收藏" else moviePilotText("收藏"),
                            activeTint = if (isFavorite) tvFavoriteRed else null,
                            onClick = {
                                scope.launch {
                                    val target = !isFavorite
                                    isFavorite = target
                                    val result = repository.setMediaServerFavorite(srvDetail.server, srvDetail.itemId, target)
                                    statusBanner = if (result.isSuccess) {
                                        if (target) "已加入我的收藏" else "已取消收藏"
                                    } else {
                                        isFavorite = !target
                                        "收藏状态更新失败"
                                    }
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
                            text = if (isSubscribed) "取消订阅" else "添加订阅",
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
                        items(albumTracks, key = { it.itemId }) { track ->
                            val idx = albumTracks.indexOf(track).coerceAtLeast(0)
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

        // 剧集分季 2:3 无边框海报行
        if (seasons.isNotEmpty()) {
            item(key = "detail_seasons") {
                TvShelfSection(title = "分季", trailing = "共 ${seasons.size} 季 · 点击查看本季全集") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 48.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(seasons, key = { it.itemId }) { season ->
                            val sTitle = season.title.ifBlank { "第 ${season.seasonNumber ?: 1} 季" }
                            val epCount = season.childCount?.takeIf { it > 0 }?.let { "共 $it 集" }.orEmpty()
                            val posterUrl = season.poster ?: season.imageUrl ?: detail?.poster
                            TvPosterCard(
                                title = sTitle,
                                subtitle = epCount,
                                imageUrl = posterUrl,
                                width = 148.dp,
                                onFocused = { onBackdropChanged(season.backdrop ?: posterUrl) },
                                onClick = { selectedSeason = season },
                            )
                        }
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
                        items(boxsetItems, key = { it.itemId }) { child ->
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

        // 演职人员
        val cast = detail?.people.orEmpty().take(16)
        if (cast.isNotEmpty()) {
            item(key = "detail_cast") {
                TvShelfSection(title = "演职人员") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 48.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(cast, key = { "${it.id}_${it.name}" }) { person ->
                            var castFocused by remember { mutableStateOf(false) }
                            val clickableMod = if (onSearchCast != null && person.name.isNotBlank()) {
                                Modifier.clickable { onSearchCast(person.name) }
                            } else {
                                Modifier.focusable()
                            }
                            Column(
                                modifier = Modifier
                                    .width(104.dp)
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
                        items(similarItems, key = { "${it.serverItemId}_${it.tmdbId}_${it.title}" }) { sim ->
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
