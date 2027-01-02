package com.moviepilot.feature.media

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.BookmarkAdded
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.TransformOrigin
import com.moviepilot.designsystem.MediaDetailHeroMotion
import com.moviepilot.designsystem.rememberReduceMotionEnabled
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicCircleButton
import com.moviepilot.designsystem.CinematicGlassSurface
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.feature.subscribe.SubscribeEditorSheet
import com.moviepilot.designsystem.MultiSourceRatingsRow
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeCastRowSkeleton
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeEpisodeShelfSkeleton
import com.moviepilot.designsystem.NativeMediaDetailSkeleton
import com.moviepilot.designsystem.NativeOverviewLinesSkeleton
import com.moviepilot.designsystem.NativePersonDetailSkeleton
import com.moviepilot.designsystem.NativePosterCard
import com.moviepilot.designsystem.NativeSectionHeader
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.NativeTopStatusBarProgressiveBlur
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.designsystem.nativePosterGridSkeletonItems
import com.moviepilot.feature.subscribe.SubscribeFilesSheet
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.QueueTrackSpec
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaEpisodeDto
import com.moviepilot.rustbridge.MediaLibraryStatusDto
import com.moviepilot.rustbridge.MediaPersonDto
import com.moviepilot.rustbridge.MediaRatingBadgeDto
import com.moviepilot.rustbridge.MediaSeasonDto
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerItemDetailDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SubscribeItemDto
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch

/**
 * 影视 / 剧集 / 豆瓣详情页（1:1 复刻 iOS `NativeMediaDetailPage.swift` 动态滚动物理 + Android 导航压栈最佳实践）： * - 固定底层海报背景（竖屏手机优先竖版高清单张海报，宽屏优先剧照），上滚时 0.08x 视差、渐进柔焦、5 段软边溶解与淡出；
 * - 前景透明 Logo/大标题、元数据、评分与类型胶囊随正文以 1.0x 正常上滚，产生电影感景深分离；
 * - 离开首屏后状态栏下方平滑浮现 GPU 渐进模糊罩，彻底避免滚动图文与系统状态栏重叠；
 * - 点击演职员头像推入独立全屏 `PersonDetailScreen` 页面（而非底部弹窗），支持系统返回手势逐级回退。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun MediaDetailScreen(
    item: MediaCardItem,
    repository: MoviePilotRepository,
    onBack: () -> Unit,
    onSearchResource: (String) -> Unit,
    onPlayMedia: (MediaPlaybackRequest) -> Unit,
    onOpenPerson: (MediaPersonDto) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit = {},
    onOpenServerDetail: ((itemId: String, server: String, title: String) -> Unit)? = null,
    onOpenSeasonDetail: ((seriesItem: MediaCardItem, season: MediaSeasonDto, seriesItemId: String, server: String) -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val config = LocalConfiguration.current
    val w = config.screenWidthDp
    val h = config.screenHeightDp
    val isLandscape = w > h
    val isCompactLandscape = isLandscape && h < 480
    val isPortraitPhone = !isLandscape && w < 680
    val heroHeight = when {
        isCompactLandscape -> (h * 0.54f).coerceIn(196f, 248f).dp
        isLandscape -> (h * 0.52f).coerceIn(320f, 420f).dp
        isPortraitPhone -> 450.dp
        else -> 420.dp
    }
    val density = LocalDensity.current
    val heroHeightPx = with(density) { heroHeight.toPx().coerceAtLeast(1f) }
    val scope = rememberCoroutineScope()
    val sessionState by repository.session.collectAsState()
    val grants = (sessionState as? com.moviepilot.rustbridge.SessionState.Authenticated)?.permissions
    val canBrowse = grants?.library == true
    val resourceSearchEnabled = repository.resourceSearchEnabled.collectAsState().value &&
        grants?.search == true && grants.features["search.resource"] != false
    val listState = rememberLazyListState()

    var detail by remember(item.resolvedId) { mutableStateOf(item) }
    var multiRatings by remember(item.resolvedId) { mutableStateOf(repository.seedRatingsForCard(item)) }
    var credits by remember(item.resolvedId) { mutableStateOf<List<MediaPersonDto>>(emptyList()) }
    var recommendedItems by remember(item.resolvedId) { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    val reduceMotion = rememberReduceMotionEnabled()
    var seasons by remember(item.resolvedId) { mutableStateOf<List<MediaSeasonDto>>(emptyList()) }
    val episodesBySeason = remember(item.resolvedId) { mutableStateMapOf<Int, List<MediaEpisodeDto>>() }
    var expandedSeason by remember(item.resolvedId) { mutableStateOf<Int?>(null) }
    var expandOverview by remember(item.resolvedId) { mutableStateOf(false) }
    var subscribedSeasons by remember(item.resolvedId) { mutableStateOf<Set<Int>>(emptySet()) }
    var subscribedMovie by remember(item.resolvedId) { mutableStateOf(false) }
    var userMovieOverride by remember(item.resolvedId) { mutableStateOf<Boolean?>(null) }
    val userSeasonOverrides = remember(item.resolvedId) { mutableStateMapOf<Int, Boolean>() }
    var movieSubscribeId by remember(item.resolvedId) { mutableStateOf<Int?>(null) }
    val seasonSubscribeIds = remember(item.resolvedId) { mutableStateMapOf<Int, Int>() }
    var pendingUnsubscribeSeason by remember(item.resolvedId) { mutableStateOf<Int?>(null) }
    var showUnsubscribeDialog by remember(item.resolvedId) { mutableStateOf(false) }
    var activeSubscribeFilesId by remember(item.resolvedId) { mutableStateOf<Int?>(null) }
    var activeSubscribeEditor by remember(item.resolvedId) { mutableStateOf<SubscribeItemDto?>(null) }
    var isSavingSubscribeEditor by remember(item.resolvedId) { mutableStateOf(false) }
    var isMutatingSubscribe by remember(item.resolvedId) { mutableStateOf(false) }
    var libraryStatus by remember(item.resolvedId) { mutableStateOf(MediaLibraryStatusDto(inLibrary = item.inLibrary)) }
    var serverMediaDetail by remember(item.resolvedId) { mutableStateOf<MediaServerItemDetailDto?>(null) }
    var serverSmartEpisode by remember(item.resolvedId) { mutableStateOf<MediaServerBrowseItemDto?>(null) }
    var serverSmartSeasonEpisodes by remember(item.resolvedId) { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var isServerPlayed by remember(item.resolvedId) { mutableStateOf(false) }
    var isServerFavorited by remember(item.resolvedId) { mutableStateOf(false) }
    var isUpdatingServerPlayed by remember(item.resolvedId) { mutableStateOf(false) }
    var isUpdatingServerFavorite by remember(item.resolvedId) { mutableStateOf(false) }
    var playableEpisodesBySeason by remember(item.resolvedId) { mutableStateOf<Map<Int, Map<Int, String>>>(emptyMap()) }
    var remoteExistingBySeason by remember(item.resolvedId) { mutableStateOf<Map<Int, Set<Int>>>(emptyMap()) }
    var episodeAvailabilityLoaded by remember(item.resolvedId) { mutableStateOf(false) }
    var feedback by remember(item.resolvedId) { mutableStateOf<String?>(null) }
    var feedbackIsError by remember(item.resolvedId) { mutableStateOf(false) }
    var isDetailLoading by remember(item.resolvedId) { mutableStateOf(true) }
    var isLibraryStatusReady by remember(item.resolvedId) { mutableStateOf(false) }
    var loadingSeasons by remember(item.resolvedId) { mutableStateOf<Set<Int>>(emptySet()) }
    var isRefreshing by remember { mutableStateOf(false) }

    /** 拉取已入库条目的媒体服务器播放进度、已观看与收藏状态；剧集同步定位智能续播集。 */
    suspend fun refreshServerMediaDetail(
        srvItemId: String,
        srvName: String,
        resolvedIsTv: Boolean,
    ) {
        if (srvItemId.isBlank()) return
        val fetched = runCatching {
            repository.fetchMediaServerItemDetail(srvItemId, srvName.ifBlank { null }, enrichMetadata = false)
        }.getOrNull() ?: return
        serverMediaDetail = fetched
        isServerPlayed = fetched.played
        fetched.favorite?.let { isServerFavorited = it }
        val activeSrv = fetched.server.ifBlank { srvName }
        if (resolvedIsTv && activeSrv.isNotBlank() && fetched.resumePositionMs <= 0L) {
            val srvSeasons = runCatching {
                repository.fetchMediaServerSeasons(fetched.itemId, activeSrv)
            }.getOrDefault(emptyList())
            val regular = srvSeasons.filter { (it.seasonNumber ?: 1) > 0 }
                .ifEmpty { srvSeasons }
                .sortedBy { it.seasonNumber ?: 1 }
            val chosenSeason = regular.firstOrNull { (it.unplayedCount ?: 0) > 0 || (it.playedKnown && !it.played) }
                ?: regular.firstOrNull()
            if (chosenSeason != null) {
                val eps = runCatching {
                    repository.fetchMediaServerSeasonEpisodes(
                        seriesId = fetched.itemId,
                        server = activeSrv,
                        seasonId = chosenSeason.itemId,
                        seasonNumber = chosenSeason.seasonNumber,
                    )
                }.getOrDefault(emptyList())
                if (eps.isNotEmpty()) {
                    serverSmartSeasonEpisodes = eps
                    val smartIdx = MoviePilotRepository.smartNextPlayableEpisodeIndex(eps) ?: 0
                    serverSmartEpisode = eps.getOrNull(smartIdx)
                }
            }
        }
    }

    suspend fun loadDetail(clearUserOverrides: Boolean = false) {
        if (clearUserOverrides) {
            userMovieOverride = null
            userSeasonOverrides.clear()
        }
        if (!isRefreshing) {
            isDetailLoading = true
        }
        coroutineScope {
            val detailDef = async { repository.fetchMediaDetail(item) }
            val creditsDef = async { repository.fetchMediaCredits(item) }
            val enriched = detailDef.await()
            if (enriched != null) {
                detail = enriched.copy(
                    type = if (MoviePilotRepository.isTvType(item.type) || MoviePilotRepository.isTvType(enriched.type)) "电视剧" else enriched.type,
                    posterPath = item.posterPath?.takeIf { it.isNotBlank() } ?: enriched.posterPath?.takeIf { it.isNotBlank() },
                    backdropPath = enriched.backdropPath?.takeIf { it.isNotBlank() } ?: item.backdropPath?.takeIf { it.isNotBlank() },
                    logoPath = enriched.logoPath?.takeIf { it.isNotBlank() } ?: item.logoPath,
                    genres = enriched.genres.ifEmpty { item.genres },
                    season = enriched.season ?: item.season,
                )
            }
            val resolvedDetail = detail
            val resolvedIsTv = MoviePilotRepository.isTvType(resolvedDetail.type) || MoviePilotRepository.isTvType(item.type)
            multiRatings = repository.seedRatingsForCard(resolvedDetail)
            isDetailLoading = false

            // 详情主信息落地后，演职员、分季、入库/订阅状态与多元评分全部并发推进
            val creditsJob = launch {
                credits = creditsDef.await()
            }
            val recommendJob = launch {
                val typePath = if (resolvedIsTv) "电视剧" else "电影"
                val apiPath = when {
                    resolvedDetail.tmdbId != null && resolvedDetail.tmdbId!! > 0 ->
                        "/api/v1/tmdb/recommend/${resolvedDetail.tmdbId}/$typePath"
                    !resolvedDetail.doubanId.isNullOrBlank() ->
                        "/api/v1/douban/recommend/${resolvedDetail.doubanId}/$typePath"
                    resolvedDetail.bangumiId != null && resolvedDetail.bangumiId!! > 0 ->
                        "/api/v1/bangumi/recommend/${resolvedDetail.bangumiId}"
                    else -> null
                }
                if (apiPath != null) {
                    val fetched = runCatching {
                        repository.fetchRecommendByApiPath(apiPath, 1)
                    }.getOrDefault(emptyList())
                    val selfKey = resolvedDetail.resolvedId
                    val unique = fetched
                        .filter { it.resolvedId != selfKey && it.title.isNotBlank() }
                        .distinctBy { it.resolvedId }
                        .take(18)
                    if (unique.isNotEmpty()) {
                        recommendedItems = unique
                    }
                }
            }
            val seasonsJob = if (resolvedIsTv) {
                launch {
                    val fetchedSeasons = repository.fetchMediaSeasonsForItem(resolvedDetail)
                    seasons = fetchedSeasons
                    val defaultSeason = resolvedDetail.season ?: item.season ?: fetchedSeasons.firstOrNull()?.seasonNumber
                    if (expandedSeason == null && defaultSeason != null && onOpenSeasonDetail == null) {
                        expandedSeason = defaultSeason
                        if (episodesBySeason[defaultSeason] == null) {
                            loadingSeasons = loadingSeasons + defaultSeason
                            episodesBySeason[defaultSeason] = repository.fetchSeasonEpisodesSmart(resolvedDetail, defaultSeason)
                            loadingSeasons = loadingSeasons - defaultSeason
                        }
                    }
                }
            } else null
            val statusAndRatingsJob = launch {
                val querySeason = if (resolvedIsTv) (resolvedDetail.season ?: item.season ?: seasons.firstOrNull()?.seasonNumber ?: 1) else null
                val libStatus = repository.checkMediaInLibraryStatus(resolvedDetail, season = querySeason)
                libraryStatus = libStatus
                isLibraryStatusReady = true
                if (libStatus.inLibrary && !detail.inLibrary) {
                    detail = detail.copy(inLibrary = true)
                }
                val serverDetailJob = if (libStatus.itemId.isNotBlank()) {
                    launch {
                        refreshServerMediaDetail(libStatus.itemId, libStatus.server, resolvedIsTv)
                    }
                } else null
                val ratingsJob = launch {
                    val enrichedRatings = repository.fetchMultiSourceRatings(
                        item = resolvedDetail,
                        serverItemId = libStatus.itemId,
                        serverName = libStatus.server,
                    )
                    if (enrichedRatings.isNotEmpty()) {
                        multiRatings = enrichedRatings
                    }
                }
                if (resolvedIsTv) {
                    subscribedSeasons = libStatus.subscribedSeasons.keys +
                        (if (libStatus.subscribed && querySeason != null) setOf(querySeason) else emptySet())
                    libStatus.seasonSubscribeIds.forEach { (k, v) -> seasonSubscribeIds[k] = v }
                    if (querySeason != null && libStatus.subscribeId != null) {
                        seasonSubscribeIds.putIfAbsent(querySeason, libStatus.subscribeId!!)
                    }
                    val seededExisting = libStatus.existingEpisodesBySeason.mapValues { it.value.toSet() }
                    val playableDef = async {
                        if (libStatus.itemId.isNotBlank()) {
                            repository.fetchPlayableSeriesEpisodes(libStatus.itemId, libStatus.server.ifBlank { null })
                        } else {
                            emptyMap()
                        }
                    }
                    // 仅在 checkMediaInLibraryStatus 未拿到远程已入库集号时才补充调用 exists_remote，避免重复 POST
                    val remoteExistsDef = if (seededExisting.isNotEmpty() || !libStatus.inLibrary) {
                        null
                    } else {
                        async { repository.fetchRemoteExistingEpisodes(resolvedDetail) }
                    }
                    playableEpisodesBySeason = playableDef.await()
                    remoteExistingBySeason = if (remoteExistsDef != null) remoteExistsDef.await() else seededExisting
                    episodeAvailabilityLoaded = true
                } else {
                    subscribedMovie = libStatus.subscribed
                    if (libStatus.subscribeId != null) {
                        movieSubscribeId = libStatus.subscribeId
                    }
                }
                serverDetailJob?.join()
                ratingsJob.join()
            }
            creditsJob.join()
            recommendJob.join()
            seasonsJob?.join()
            statusAndRatingsJob.join()
            isRefreshing = false
        }
    }

    LaunchedEffect(item.resolvedId) { loadDetail(clearUserOverrides = false) }

    val scrollUpPxProvider: () -> Float = {
        if (listState.firstVisibleItemIndex == 0) {
            listState.firstVisibleItemScrollOffset.toFloat().coerceAtLeast(0f)
        } else {
            heroHeightPx
        }
    }
    val easedProvider: () -> Float = {
        val p = (scrollUpPxProvider() / (heroHeightPx * 0.62f)).coerceIn(0f, 1f)
        p * p * (3f - 2f * p)
    }
    val isHeroScrolledAway by remember(heroHeightPx) {
        derivedStateOf {
            listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset >= (heroHeightPx * 0.62f).toInt()
        }
    }

    val isTv = MoviePilotRepository.isTvType(detail.type) || MoviePilotRepository.isTvType(item.type) || seasons.isNotEmpty()
    LaunchedEffect(item.resolvedId, libraryStatus.itemId, libraryStatus.server, isTv) {
        val srvItemId = libraryStatus.itemId
        val srvName = libraryStatus.server
        if (srvItemId.isBlank()) return@LaunchedEffect
        merge(repository.playbackProgressReporter.playbackStoppedEvents, repository.watchStateChanges).collect { (stoppedServer, _) ->
            if (stoppedServer.isBlank() || srvName.isBlank() || stoppedServer == srvName) {
                refreshServerMediaDetail(srvItemId, srvName, isTv)
            }
        }
    }
    val effectiveSubscribedSeasons = remember(subscribedSeasons, userSeasonOverrides.toMap()) {
        val base = subscribedSeasons.toMutableSet()
        userSeasonOverrides.forEach { (sNum, active) ->
            if (active) base += sNum else base -= sNum
        }
        base.toSet()
    }
    val effectiveMovieSubscribed = userMovieOverride ?: subscribedMovie
    val requestedSeason = detail.season ?: item.season
    val canSubscribe = grants?.subscribe == true &&
        grants.features[if (isTv) "subscribe.tv" else "subscribe.movie"] != false
    val primarySeason = when {
        requestedSeason != null -> requestedSeason
        isTv && effectiveSubscribedSeasons.size == 1 -> effectiveSubscribedSeasons.first()
        else -> seasons.firstOrNull()?.seasonNumber ?: 1
    }
    val primarySubscribed = if (isTv) {
        if (requestedSeason != null) requestedSeason in effectiveSubscribedSeasons else effectiveSubscribedSeasons.isNotEmpty()
    } else {
        effectiveMovieSubscribed
    }
    val subscribedEmeraldBg = if (colors.isDark) Color(0xFF1F9D55) else Color(0xFF1F9D55)
    val subscribedEmeraldAccent = if (colors.isDark) Color(0xFF34C759) else Color(0xFF1F9D55)

    /** 只发送当前作品和季信息，成功后按服务端实际规则打开编辑器。 */
    suspend fun subscribeTarget(targetSeason: Int?, totalEps: Int = 0) {
        if (isMutatingSubscribe) return
        isMutatingSubscribe = true
        val canonicalIdentity = MoviePilotRepository.normalizeCanonicalMediaIdentity(
            source = detail.source,
            mediaId = detail.mediaId,
            tmdbId = detail.tmdbId,
            doubanId = detail.doubanId,
            bangumiId = detail.bangumiId,
            imdbId = detail.imdbId,
            tvdbId = detail.tvdbId,
        )
        val mediaType = if (isTv) "电视剧" else "电影"
        val createdSeed = SubscribeItemDto(
            name = detail.title,
            year = detail.year,
            type = mediaType,
            season = if (isTv) (targetSeason ?: 1) else null,
            totalEpisode = totalEps,
            mediaSource = canonicalIdentity?.first ?: "themoviedb",
            mediaId = canonicalIdentity?.second.orEmpty(),
        )
        val (ok, msg, subId) = repository.createQuickSubscription(createdSeed)
        isMutatingSubscribe = false
        if (ok) {
            if (isTv) {
                val sNum = targetSeason ?: 1
                userSeasonOverrides[sNum] = true
                subscribedSeasons = subscribedSeasons + sNum
                if (subId != null && subId > 0) seasonSubscribeIds[sNum] = subId
                feedback = "已订阅第 $sNum 季"
            } else {
                userMovieOverride = true
                subscribedMovie = true
                if (subId != null && subId > 0) movieSubscribeId = subId
                feedback = "已添加到我的订阅"
            }
            feedbackIsError = false
            if (subId != null && subId > 0 && repository.shouldShowEditDialogOnSubscribe(mediaType)) {
                activeSubscribeEditor = repository.fetchSubscriptionDetail(subId)
                if (activeSubscribeEditor == null) {
                    feedbackIsError = true
                    feedback = "已订阅，规则读取失败，请到我的订阅中编辑"
                }
            }
        } else {
            feedbackIsError = true
            feedback = msg
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        // 1. 底层固定沉浸海报 + 滚动正文（仅在绘制阶段更新视差与透明度，零整页重组）
        Box(
            modifier = Modifier.fillMaxSize(),
        ) {
            if (colors.isDark && !isHeroScrolledAway) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer {
                            alpha = ((1f - easedProvider() * 1.15f).coerceAtLeast(0f)) * 0.55f
                        }
                        .background(Color(0xFF0A0A16)),
                )
            }

            if (!isHeroScrolledAway) {
                val backdropHeight = heroHeight * 1.06f
                val fadeBase = androidx.compose.material3.MaterialTheme.colorScheme.background

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(backdropHeight)
                        .graphicsLayer {
                            val sPx = scrollUpPxProvider()
                            translationY = -sPx.coerceAtMost(heroHeightPx) * 0.08f
                            alpha = (1f - easedProvider() * 0.96f).coerceIn(0f, 1f)
                            compositingStrategy = CompositingStrategy.Offscreen
                        }
                        .drawWithContent {
                            drawContent()
                            val maskShiftY = -scrollUpPxProvider() * 0.85f
                            val h = size.height.coerceAtLeast(1f)
                            val shiftFraction = (maskShiftY / h).coerceIn(-0.95f, 0f)
                            val p1 = (0.58f + shiftFraction).coerceIn(0f, 1f)
                            val p2 = (0.72f + shiftFraction).coerceIn(p1, 1f)
                            val p3 = (0.86f + shiftFraction).coerceIn(p2, 1f)
                            val p4 = (1.00f + shiftFraction).coerceIn(p3, 1f)
                            drawRect(
                                brush = Brush.verticalGradient(
                                    0.0f to Color.Black,
                                    p1 to Color.Black,
                                    p2 to Color.Black.copy(alpha = 0.86f),
                                    p3 to Color.Black.copy(alpha = 0.38f),
                                    p4 to Color.Transparent,
                                    1.0f to Color.Transparent,
                                ),
                                blendMode = BlendMode.DstIn,
                            )
                        },
                ) {
                    val artCandidates = remember(detail.posterPath, detail.backdropPath, item.posterPath, item.backdropPath, isPortraitPhone) {
                        if (isPortraitPhone) {
                            listOfNotNull(
                                detail.posterPath?.takeIf { it.isNotBlank() },
                                item.posterPath?.takeIf { it.isNotBlank() },
                                detail.backdropPath?.takeIf { it.isNotBlank() },
                                item.backdropPath?.takeIf { it.isNotBlank() },
                            ).distinct()
                        } else {
                            listOfNotNull(
                                detail.backdropPath?.takeIf { it.isNotBlank() },
                                item.backdropPath?.takeIf { it.isNotBlank() },
                                detail.posterPath?.takeIf { it.isNotBlank() },
                                item.posterPath?.takeIf { it.isNotBlank() },
                            ).distinct()
                        }
                    }
                    var artIdx by remember(artCandidates) { mutableStateOf(0) }
                    val resolvedHeroArt = artCandidates.getOrNull(artIdx)
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .clipToBounds()
                            .graphicsLayer {
                                val heroScale = MediaDetailHeroMotion.scrollUpScale(
                                    scrollUpPx = scrollUpPxProvider(),
                                    heroHeightPx = heroHeightPx,
                                    reduceMotion = reduceMotion,
                                )
                                scaleX = heroScale
                                scaleY = heroScale
                                transformOrigin = TransformOrigin(0.5f, 0.38f)
                            },
                    ) {
                        if (!resolvedHeroArt.isNullOrBlank()) {
                            AsyncImage(
                                model = resolvedHeroArt,
                                contentDescription = detail.title,
                                contentScale = ContentScale.Crop,
                                onError = { if (artIdx + 1 < artCandidates.size) artIdx++ },
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Box(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .background(
                                        Brush.verticalGradient(
                                            if (colors.isDark) {
                                                listOf(colors.accent.copy(alpha = 0.45f), Color(0xFF231C35))
                                            } else {
                                                listOf(
                                                    colors.accent.copy(alpha = 0.24f),
                                                    colors.surfaceContainerHigh,
                                                    fadeBase,
                                                )
                                            },
                                        ),
                                    ),
                            )
                        }
                    }
                    // 仅底部平滑融底托起 Logo 与信息区，提前中下段承托曲线防海报画面与白字打架，顶部首屏保持 100% 清透无遮挡
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(
                                Brush.verticalGradient(
                                    0.0f to Color.Transparent,
                                    0.38f to Color.Transparent,
                                    0.62f to fadeBase.copy(alpha = if (colors.isDark) 0.58f else 0.56f),
                                    0.80f to fadeBase.copy(alpha = if (colors.isDark) 0.92f else 0.92f),
                                    1.0f to fadeBase,
                                ),
                            ),
                    )
                }
            }

            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = {
                    isRefreshing = true
                    scope.launch { loadDetail(clearUserOverrides = true) }
                },
                modifier = Modifier.fillMaxSize(),
            ) {
                val isUnseeded = detail.posterPath.isNullOrBlank() &&
                    detail.backdropPath.isNullOrBlank() &&
                    detail.overview.isBlank() &&
                    detail.year.isBlank() &&
                    (detail.title.isBlank() || detail.title.startsWith("媒体详情 #"))
                if (isDetailLoading && isUnseeded) {
                    NativeMediaDetailSkeleton(
                        heroHeight = heroHeight,
                        isCompactLandscape = isCompactLandscape,
                        isLandscape = isLandscape,
                        showServerExtras = false,
                    )
                } else {
                ProvideSkeletonShimmer {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(bottom = 28.dp + bottomOverlayInset),
                    verticalArrangement = Arrangement.spacedBy(if (isCompactLandscape) 12.dp else 18.dp),
                ) {
                    // 1. 前景透明片名 Logo / 标题、元数据、评分与类型胶囊（1.0x 随正文自然上滚）
                    item {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(heroHeight),
                        ) {
                            Column(
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .fillMaxWidth()
                                    .padding(horizontal = margin, vertical = if (isCompactLandscape) 8.dp else 14.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(if (isCompactLandscape) 4.dp else 8.dp),
                            ) {
                                var logoReady by remember(detail.logoPath) { mutableStateOf(false) }
                                Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                                    if (!logoReady) {
                                        Text(
                                            text = detail.title,
                                            style = TextStyle(
                                                color = if (colors.isDark) Color.White else colors.textPrimary,
                                                fontSize = if (isCompactLandscape) 22.sp else 26.sp,
                                                fontWeight = FontWeight.ExtraBold,
                                                shadow = if (colors.isDark) {
                                                    Shadow(
                                                        color = Color.Black.copy(alpha = 0.55f),
                                                        offset = Offset(0f, 2f),
                                                        blurRadius = 12f,
                                                    )
                                                } else {
                                                    Shadow(
                                                        color = Color.White.copy(alpha = 0.78f),
                                                        offset = Offset(0f, 1.5f),
                                                        blurRadius = 10f,
                                                    )
                                                },
                                            ),
                                            textAlign = TextAlign.Center,
                                            maxLines = if (isCompactLandscape) 1 else 2,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    if (!detail.logoPath.isNullOrBlank()) {
                                        AsyncImage(
                                            model = detail.logoPath,
                                            contentDescription = detail.title,
                                            contentScale = ContentScale.Fit,
                                            onSuccess = { logoReady = true },
                                            modifier = Modifier
                                                .fillMaxWidth(if (isCompactLandscape) 0.54f else 0.74f)
                                                .height(if (isCompactLandscape) 48.dp else 74.dp)
                                                .then(
                                                    if (!colors.isDark && logoReady) {
                                                        Modifier.drawBehind {
                                                            val r = maxOf(size.width, size.height) * 0.62f
                                                            drawRect(
                                                                brush = Brush.radialGradient(
                                                                    colors = listOf(
                                                                        Color.Black.copy(alpha = 0.34f),
                                                                        Color.Black.copy(alpha = 0.14f),
                                                                        Color.Transparent,
                                                                    ),
                                                                    center = center,
                                                                    radius = r.coerceAtLeast(1f),
                                                                ),
                                                            )
                                                        }
                                                    } else {
                                                        Modifier
                                                    },
                                                ),
                                        )
                                    }
                                }
                                val resolvedOfficialRating = detail.contentRating?.takeIf { it.isNotBlank() }
                                    ?: serverMediaDetail?.officialRating?.takeIf { it.isNotBlank() }
                                if (!resolvedOfficialRating.isNullOrBlank()) {
                                    CinemaOfficialRatingBadge(rating = resolvedOfficialRating)
                                }
                                val primarySrvSource = serverMediaDetail?.mediaSources?.firstOrNull()
                                val primarySrvVideo = primarySrvSource?.streams?.firstOrNull { it.type.equals("video", ignoreCase = true) }
                                val srvResolutionTag = remember(primarySrvVideo) {
                                    val wPx = primarySrvVideo?.width ?: 0
                                    val hPx = primarySrvVideo?.height ?: 0
                                    when {
                                        wPx >= 3800 || hPx >= 2100 -> "4K"
                                        wPx >= 1900 || hPx >= 1000 -> "1080P"
                                        wPx >= 1200 || hPx >= 700 -> "720P"
                                        else -> null
                                    }
                                }
                                val metaLine = buildList {
                                    val durLabel = formatCinemaDuration(serverMediaDetail?.durationMs ?: primarySrvSource?.durationMs)
                                        ?: detail.runtime?.takeIf { it > 0 }?.let { formatCinemaDuration(it * 60_000L) }
                                    if (!isTv && durLabel != null) add(durLabel)
                                    formatCinemaPremiereDate(
                                        serverMediaDetail?.premiereDate?.takeIf { it.isNotBlank() } ?: detail.releaseDate,
                                        detail.year,
                                    )?.let { add(it) }
                                    if (isTv && (detail.numberOfSeasons ?: seasons.size) > 0) {
                                        add("共 ${detail.numberOfSeasons ?: seasons.size} 季")
                                    } else if (isTv && durLabel != null) {
                                        add(durLabel)
                                    }
                                    srvResolutionTag?.let { add(it) }
                                    primarySrvVideo?.videoRange?.takeIf { it.isNotBlank() }?.let { add(it) }
                                    formatCinemaFrameRate(primarySrvVideo?.frameRate)?.let { add(it) }
                                    formatCinemaCompactFileSize(primarySrvSource?.size)?.let { add(it) }
                                }.distinct().joinToString("  ")
                                if (metaLine.isNotBlank()) {
                                    Text(
                                        text = metaLine,
                                        color = if (colors.isDark) Color.White.copy(alpha = 0.88f) else colors.textPrimary.copy(alpha = 0.84f),
                                        fontSize = 13.sp,
                                        fontWeight = FontWeight.Medium,
                                        textAlign = TextAlign.Center,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                if (detail.genres.isNotEmpty() && !isCompactLandscape) {
                                    Text(
                                        text = detail.genres.take(5).joinToString(" · "),
                                        color = if (colors.isDark) Color.White.copy(alpha = 0.78f) else colors.textSecondary,
                                        fontSize = 12.5.sp,
                                        fontWeight = FontWeight.Medium,
                                        textAlign = TextAlign.Center,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                val resolvedDetailRatings = multiRatings.ifEmpty {
                                    repository.seedRatingsForCard(detail)
                                }
                                if (resolvedDetailRatings.isNotEmpty()) {
                                    MultiSourceRatingsRow(
                                        badges = resolvedDetailRatings.map { it.source to it.label },
                                        isDark = colors.isDark,
                                        compact = isCompactLandscape,
                                    )
                                } else if (detail.voteAverage > 0.0) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Icon(Icons.Rounded.Star, contentDescription = null, tint = Color(0xFFFFC845), modifier = Modifier.size(17.dp))
                                        Text(String.format("%.1f", detail.voteAverage), color = Color(0xFFFFC845), fontWeight = FontWeight.Bold, fontSize = 15.sp)
                                    }
                                }
                            }
                        }
                    }

                    // 2. 两层影院操作栏（已入库时第一层白色进度播放胶囊 + 第二层极简图标行；未入库时主订阅/搜索胶囊 + 辅助图标行）
                    item {
                        val canPlayNow = canBrowse && (detail.inLibrary || libraryStatus.inLibrary)
                        val triggerPlayNow: (Boolean) -> Unit = { forceStartFromBeginning ->
                            scope.launch {
                                feedback = null
                                val targetSrv = libraryStatus.server.takeIf { it.isNotBlank() }
                                var playTargetId = libraryStatus.itemId.takeIf { it.isNotBlank() }
                                    ?: detail.mediaId?.takeIf { it.isNotBlank() && !it.contains(":") }
                                    ?: repository.searchMedia(detail.title, "library", 1).firstOrNull()?.mediaId
                                var queueList: List<MediaPlaybackRequest> = emptyList()
                                var targetQueueIndex = 0
                                var playTitleOverride: String? = null
                                val smartEp = if (isTv) serverSmartEpisode else null
                                if (isTv && smartEp != null && serverSmartSeasonEpisodes.isNotEmpty()) {
                                    val epIdx = serverSmartSeasonEpisodes.indexOfFirst { it.itemId == smartEp.itemId }.coerceAtLeast(0)
                                    val epNum = smartEp.episodeNumber ?: (epIdx + 1)
                                    playTargetId = smartEp.itemId
                                    targetQueueIndex = epIdx
                                    playTitleOverride = "${detail.title} · E%02d".format(epNum)
                                    queueList = serverSmartSeasonEpisodes.mapIndexed { idx, ep ->
                                        val qNum = ep.episodeNumber ?: (idx + 1)
                                        val epSrv = ep.server.ifBlank { targetSrv.orEmpty() }
                                        val resetPos = forceStartFromBeginning && idx == epIdx
                                        MediaPlaybackRequest(
                                            url = "",
                                            title = "${detail.title} · E%02d".format(qNum),
                                            subtitle = epSrv,
                                            artworkUrl = ep.thumb ?: ep.backdrop ?: ep.poster ?: detail.posterPath,
                                            itemId = ep.itemId,
                                            server = epSrv,
                                            resumePositionMs = if (resetPos) 0L else ep.resumePositionMs,
                                            initialPositionMsOverride = if (resetPos) 0L else null,
                                            queueIndex = idx,
                                            lazySpec = QueueTrackSpec.MediaServerItem(itemId = ep.itemId, server = epSrv),
                                        )
                                    }
                                } else if (isTv && !playTargetId.isNullOrBlank()) {
                                    val seasonMap = if (playableEpisodesBySeason.isNotEmpty()) {
                                        playableEpisodesBySeason
                                    } else {
                                        repository.fetchPlayableSeriesEpisodes(playTargetId!!, targetSrv).also {
                                            playableEpisodesBySeason = it
                                        }
                                    }
                                    val firstSeason = seasonMap.keys.sortedWith(compareBy<Int> { it == 0 }.thenBy { it }).firstOrNull()
                                    val epMap = firstSeason?.let { seasonMap[it] }.orEmpty()
                                    val sortedEps = epMap.keys.sorted()
                                    val firstEp = sortedEps.firstOrNull()
                                    if (firstSeason != null && firstEp != null && epMap[firstEp] != null) {
                                        playTargetId = epMap[firstEp]
                                        playTitleOverride = "${detail.title} · S%02dE%02d".format(firstSeason, firstEp)
                                        queueList = sortedEps.mapIndexedNotNull { idx, epNum ->
                                            val qid = epMap[epNum] ?: return@mapIndexedNotNull null
                                            val resetPos = forceStartFromBeginning && idx == 0
                                            MediaPlaybackRequest(
                                                url = "",
                                                title = "${detail.title} · S%02dE%02d".format(firstSeason, epNum),
                                                subtitle = targetSrv.orEmpty(),
                                                artworkUrl = detail.posterPath,
                                                itemId = qid,
                                                server = targetSrv.orEmpty(),
                                                resumePositionMs = if (resetPos) 0L else 0L,
                                                initialPositionMsOverride = if (resetPos) 0L else null,
                                                queueIndex = idx,
                                                lazySpec = QueueTrackSpec.MediaServerItem(itemId = qid, server = targetSrv.orEmpty()),
                                            )
                                        }
                                    }
                                }
                                val manifest = playTargetId?.let { repository.fetchVideoStreamInfo(it, targetSrv) }
                                if (manifest != null) {
                                    val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                                    onPlayMedia(
                                        MediaPlaybackRequest(
                                            url = manifest.contentUrl,
                                            title = playTitleOverride ?: manifest.title.ifBlank { detail.title },
                                            subtitle = listOfNotNull(
                                                manifest.server.ifBlank { targetSrv }?.let { if (it == "MoviePilot Local") "本地" else it },
                                                detail.year.ifBlank { null },
                                                detail.type.ifBlank { null },
                                            ).joinToString(" · "),
                                            artworkUrl = detail.posterPath,
                                            isAudio = manifest.mediaType == "audio",
                                            lyricsLrc = lrc,
                                            headers = manifest.headers,
                                            sameOriginHeaders = manifest.sameOriginHeaders,
                                            streamHeaders = manifest.streamHeaders,
                                            proxyFallbackUrl = manifest.proxyFallbackUrl,
                                            activeRouteKind = manifest.activeRouteKind,
                                            fallbackRoutes = manifest.fallbackRoutes,
                                            originUrl = manifest.originUrl,
                                            itemId = manifest.itemId,
                                            server = manifest.server.ifBlank { targetSrv.orEmpty() },
                                            serverType = manifest.serverType,
                                            mediaSourceId = manifest.mediaSourceId.orEmpty(),
                                            playSessionId = manifest.playSessionId, playbackLease = manifest.playbackLease,
                                            progressSyncMode = manifest.progressSyncMode,
                                            resumePositionMs = if (forceStartFromBeginning) 0L else manifest.resumePositionMs,
                                            initialPositionMsOverride = if (forceStartFromBeginning) 0L else null,
                                            chapters = manifest.chapters,
                                            subtitles = manifest.subtitles.map {
                                                SubtitleTrackItem(it.subtitleId, it.title, it.language, it.url)
                                            },
                                            danmakuEnabled = manifest.danmakuEnabled,
                                            seriesName = manifest.seriesName,
                                            seasonNumber = manifest.seasonNumber,
                                            episodeNumber = manifest.episodeNumber,
                                            year = manifest.year,
                                            tmdbId = manifest.tmdbId,
                                            isoHint = com.moviepilot.media.bluray.isIsoTarget(manifest.strmUrl),
                                            probeDisc = manifest.strmUrl != null,
                                            fileName = manifest.fileName,
                                            fileSize = manifest.fileSize,
                                            queue = queueList,
                                            queueIndex = targetQueueIndex,
                                        ),
                                    )
                                } else {
                                    feedbackIsError = true
                                    feedback = "当前媒体服务器未找到该条目的直放流"
                                }
                            }
                        }

                        val knownPrimarySubscribeId = if (isTv) {
                            val subSeason = if (requestedSeason != null) {
                                requestedSeason
                            } else {
                                effectiveSubscribedSeasons.minOrNull() ?: primarySeason
                            }
                            seasonSubscribeIds[subSeason] ?: libraryStatus.seasonSubscribeIds[subSeason]
                        } else {
                            movieSubscribeId ?: libraryStatus.subscribeId
                        }
                        val subscribeActionLabel = when {
                            primarySubscribed && isTv && effectiveSubscribedSeasons.size > 1 ->
                                "已订阅 ${effectiveSubscribedSeasons.size} 季"
                            primarySubscribed && isTv ->
                                "第 ${effectiveSubscribedSeasons.firstOrNull() ?: primarySeason} 季已订阅"
                            primarySubscribed -> "已订阅"
                            isTv -> "订阅第 $primarySeason 季"
                            else -> "添加订阅"
                        }
                        val onSubscribeClick: () -> Unit = {
                            if (primarySubscribed) {
                                pendingUnsubscribeSeason = if (isTv) {
                                    effectiveSubscribedSeasons.minOrNull() ?: primarySeason
                                } else {
                                    null
                                }
                                showUnsubscribeDialog = true
                            } else {
                                val epCnt = seasons.firstOrNull { it.seasonNumber == primarySeason }?.episodeCount ?: 0
                                scope.launch { subscribeTarget(if (isTv) primarySeason else null, epCnt) }
                            }
                        }

                        Column(
                            modifier = Modifier.padding(horizontal = margin),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            if (canPlayNow) {
                                val activeEp = if (isTv) serverSmartEpisode else null
                                val playResumeMs = activeEp?.resumePositionMs ?: serverMediaDetail?.resumePositionMs ?: 0L
                                val playDurationMs = activeEp?.durationMs
                                    ?: serverMediaDetail?.durationMs
                                    ?: serverMediaDetail?.mediaSources?.firstOrNull()?.durationMs
                                val playPlayedPct = activeEp?.playedPercentage ?: serverMediaDetail?.playedPercentage ?: 0.0
                                val playTargetIsPlayed = activeEp?.played ?: isServerPlayed
                                val hasActiveResume = !playTargetIsPlayed && playResumeMs > 0L
                                val progressFraction = computeCinemaProgressFraction(
                                    resumePositionMs = playResumeMs,
                                    durationMs = playDurationMs,
                                    playedPercentage = playPlayedPct,
                                    isPlayed = playTargetIsPlayed,
                                )
                                val playLabel = if (isTv && activeEp != null) {
                                    "播放 E%02d".format(activeEp.episodeNumber ?: 1)
                                } else {
                                    "播放"
                                }
                                val playTimecode = if (hasActiveResume) {
                                    if (isTv && activeEp != null) {
                                        "· ${formatCinemaTimecode(playResumeMs)}"
                                    } else {
                                        formatCinemaTimecode(playResumeMs)
                                    }
                                } else {
                                    null
                                }
                                val hasServerTarget = libraryStatus.itemId.isNotBlank() && libraryStatus.server.isNotBlank()

                                // Tier 1：全宽居中白色进度播放胶囊
                                CinemaPlayProgressPill(
                                    label = playLabel,
                                    timecode = playTimecode,
                                    progressFraction = progressFraction,
                                    isCompactLandscape = isCompactLandscape,
                                    onClick = { triggerPlayNow(false) },
                                )

                                // Tier 2：居中极简图标行（从头播放 / 已观看 / 收藏 / 订阅 / 订阅文件 / 搜索资源）
                                val showSubFiles = primarySubscribed && knownPrimarySubscribeId != null && knownPrimarySubscribeId > 0
                                if (hasActiveResume || hasServerTarget || canSubscribe || showSubFiles || resourceSearchEnabled) {
                                    CinemaSecondaryActionRow {
                                        if (hasActiveResume) {
                                            CinemaSecondaryIconButton(
                                                icon = Icons.Rounded.Replay,
                                                contentDescription = "从头播放",
                                                onClick = { triggerPlayNow(true) },
                                            )
                                        }
                                        if (hasServerTarget) {
                                            CinemaSecondaryIconButton(
                                                icon = if (isServerPlayed) Icons.Rounded.CheckCircle else Icons.Outlined.CheckCircle,
                                                contentDescription = if (isServerPlayed) "取消已观看" else "标记为已观看",
                                                tint = if (isServerPlayed) CinemaSemanticGreen else null,
                                                enabled = !isUpdatingServerPlayed,
                                                onClick = {
                                                    if (isUpdatingServerPlayed) return@CinemaSecondaryIconButton
                                                    val target = !isServerPlayed
                                                    isServerPlayed = target
                                                    isUpdatingServerPlayed = true
                                                    scope.launch {
                                                        val result = repository.setMediaServerPlayed(
                                                            server = libraryStatus.server,
                                                            itemId = libraryStatus.itemId,
                                                            played = target,
                                                        )
                                                        if (result.isSuccess) {
                                                            serverMediaDetail = serverMediaDetail?.copy(
                                                                played = target,
                                                                playedKnown = true,
                                                                resumePositionMs = if (target) 0L else serverMediaDetail?.resumePositionMs ?: 0L,
                                                                playedPercentage = if (target) 100.0 else serverMediaDetail?.playedPercentage ?: 0.0,
                                                            )
                                                            feedbackIsError = false
                                                            feedback = if (target) "已标记为已播放" else "已取消已播放"
                                                        } else {
                                                            isServerPlayed = !target
                                                            feedbackIsError = true
                                                            feedback = result.exceptionOrNull()?.message ?: "更新观看状态失败"
                                                        }
                                                        isUpdatingServerPlayed = false
                                                    }
                                                },
                                            )
                                            CinemaSecondaryIconButton(
                                                icon = if (isServerFavorited) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                                                contentDescription = if (isServerFavorited) "取消收藏" else "收藏",
                                                tint = if (isServerFavorited) CinemaSemanticRed else null,
                                                enabled = !isUpdatingServerFavorite,
                                                onClick = {
                                                    if (isUpdatingServerFavorite) return@CinemaSecondaryIconButton
                                                    val previous = isServerFavorited
                                                    val target = !previous
                                                    isServerFavorited = target
                                                    isUpdatingServerFavorite = true
                                                    scope.launch {
                                                        val srvDetail = serverMediaDetail
                                                        val result = repository.setMediaServerFavorite(
                                                            server = libraryStatus.server,
                                                            itemId = libraryStatus.itemId,
                                                            favorite = target,
                                                            title = srvDetail?.title?.ifBlank { detail.title } ?: detail.title,
                                                            serverType = srvDetail?.serverType?.ifBlank { libraryStatus.serverType }?.ifBlank { null },
                                                            itemType = srvDetail?.itemType?.ifBlank { if (isTv) "Series" else "Movie" },
                                                            mediaType = srvDetail?.mediaType?.ifBlank { detail.type }?.ifBlank { null },
                                                            year = detail.year.ifBlank { null },
                                                            link = srvDetail?.playUrl,
                                                        )
                                                        result.onSuccess { confirmed ->
                                                            isServerFavorited = confirmed
                                                            feedbackIsError = false
                                                            feedback = if (confirmed) "已收藏" else "已取消收藏"
                                                        }.onFailure { err ->
                                                            isServerFavorited = previous
                                                            feedbackIsError = true
                                                            feedback = err.message ?: "收藏操作失败"
                                                        }
                                                        isUpdatingServerFavorite = false
                                                    }
                                                },
                                            )
                                        }
                                        if (canSubscribe) {
                                            CinemaSecondaryIconButton(
                                                icon = if (primarySubscribed) Icons.Rounded.Bookmark else Icons.Outlined.BookmarkBorder,
                                                contentDescription = subscribeActionLabel,
                                                tint = if (primarySubscribed) CinemaSemanticGreen else null,
                                                enabled = !isMutatingSubscribe,
                                                onClick = onSubscribeClick,
                                            )
                                        }
                                        if (showSubFiles) {
                                            CinemaSecondaryIconButton(
                                                icon = Icons.Rounded.FolderOpen,
                                                contentDescription = "订阅文件详情",
                                                onClick = { activeSubscribeFilesId = knownPrimarySubscribeId },
                                            )
                                        }
                                        if (resourceSearchEnabled) {
                                            CinemaSecondaryIconButton(
                                                icon = Icons.Rounded.Search,
                                                contentDescription = "搜索资源",
                                                onClick = { onSearchResource(detail.title) },
                                            )
                                        }
                                    }
                                }
                            } else if (canSubscribe) {
                                // 未入库：第一层居中主订阅胶囊 + 第二层辅助图标行（订阅文件详情 / 搜索资源）
                                CinemaPrimaryActionPill(
                                    label = subscribeActionLabel,
                                    icon = if (primarySubscribed) Icons.Rounded.CheckCircle else Icons.Outlined.BookmarkBorder,
                                    containerColor = if (primarySubscribed) subscribedEmeraldBg else Color.White,
                                    contentColor = if (primarySubscribed) Color.White else CinemaPillInk,
                                    enabled = !isMutatingSubscribe,
                                    isCompactLandscape = isCompactLandscape,
                                    onClick = onSubscribeClick,
                                )
                                val showSubFiles = primarySubscribed && knownPrimarySubscribeId != null && knownPrimarySubscribeId > 0
                                if (showSubFiles || resourceSearchEnabled) {
                                    CinemaSecondaryActionRow {
                                        if (showSubFiles) {
                                            CinemaSecondaryIconButton(
                                                icon = Icons.Rounded.FolderOpen,
                                                contentDescription = "订阅文件详情",
                                                onClick = { activeSubscribeFilesId = knownPrimarySubscribeId },
                                            )
                                        }
                                        if (resourceSearchEnabled) {
                                            CinemaSecondaryIconButton(
                                                icon = Icons.Rounded.Search,
                                                contentDescription = "搜索资源",
                                                onClick = { onSearchResource(detail.title) },
                                            )
                                        }
                                    }
                                }
                            } else if (resourceSearchEnabled) {
                                CinemaPrimaryActionPill(
                                    label = "搜索资源",
                                    icon = Icons.Rounded.Search,
                                    containerColor = Color.White,
                                    contentColor = CinemaPillInk,
                                    isCompactLandscape = isCompactLandscape,
                                    onClick = { onSearchResource(detail.title) },
                                )
                            }

                            feedback?.let {
                                Text(it, color = if (feedbackIsError) colors.warning else colors.success, fontSize = 13.sp)
                            }
                        }
                    }

                    // 3. 剧情简介（去外框裸排，提升正文呼吸感）
                    item {
                        val showOverviewShimmer = isDetailLoading && detail.overview.isBlank()
                        val overviewText = detail.overview.ifBlank {
                            if (resourceSearchEnabled) {
                                "暂无剧情简介，可点击上方按钮快速检索站点高清片源或加入自动追剧订阅。"
                            } else {
                                "暂无剧情简介，可点击上方按钮加入自动追剧订阅。"
                            }
                        }
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = margin + 2.dp, vertical = 2.dp)
                                .then(if (!showOverviewShimmer) Modifier.clickable { expandOverview = !expandOverview } else Modifier),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text("剧情简介", color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                if (!showOverviewShimmer && overviewText.length > 90) {
                                    Text(
                                        text = if (expandOverview) "收起" else "展开全部",
                                        color = colors.accent,
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                }
                            }
                            if (showOverviewShimmer) {
                                NativeOverviewLinesSkeleton(lines = 3)
                            } else {
                                Text(
                                    text = overviewText,
                                    color = colors.textSecondary,
                                    fontSize = 14.sp,
                                    lineHeight = 22.sp,
                                    maxLines = if (expandOverview) Int.MAX_VALUE else 4,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }

                    // 4. 剧集分季真实海报卡
                    if (isTv && seasons.isEmpty() && isDetailLoading) {
                        item(key = "md_seasons_loading") {
                            NativeEpisodeShelfSkeleton(
                                cardWidth = 224.dp,
                                cardHeight = 126.dp,
                                count = 4,
                                contentPadding = PaddingValues(horizontal = margin),
                                showHeader = true,
                            )
                        }
                    } else if (isTv && seasons.isNotEmpty()) {
                        item {
                            Column(modifier = Modifier.padding(horizontal = margin), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                    Text("剧集分季", color = colors.textPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                                    Text("共 ${seasons.size} 季", color = colors.textMuted, fontSize = 13.sp)
                                }
                                seasons.forEach { season ->
                                    val isExpanded = expandedSeason == season.seasonNumber && onOpenSeasonDetail == null
                                    val isSeasonSub = season.seasonNumber in effectiveSubscribedSeasons
                                    val seasonExistingSet = remember(
                                        playableEpisodesBySeason,
                                        remoteExistingBySeason,
                                        libraryStatus.existingEpisodesBySeason,
                                        season.seasonNumber,
                                    ) {
                                        buildSet {
                                            addAll(libraryStatus.existingEpisodesBySeason[season.seasonNumber].orEmpty())
                                            addAll(remoteExistingBySeason[season.seasonNumber].orEmpty())
                                            addAll(playableEpisodesBySeason[season.seasonNumber]?.keys.orEmpty())
                                        }
                                    }
                                    CinematicPanel(
                                        padding = 14.dp,
                                        showsShadow = false,
                                        modifier = Modifier.clickable {
                                            if (onOpenSeasonDetail != null) {
                                                onOpenSeasonDetail(detail, season, libraryStatus.itemId, libraryStatus.server)
                                            } else {
                                                expandedSeason = if (isExpanded) null else season.seasonNumber
                                                if (!isExpanded && episodesBySeason[season.seasonNumber] == null) {
                                                    scope.launch {
                                                        loadingSeasons = loadingSeasons + season.seasonNumber
                                                        episodesBySeason[season.seasonNumber] = repository.fetchSeasonEpisodesSmart(
                                                            detail,
                                                            season.seasonNumber,
                                                            libraryStatus.itemId,
                                                            libraryStatus.server,
                                                        )
                                                        loadingSeasons = loadingSeasons - season.seasonNumber
                                                    }
                                                }
                                            }
                                        },
                                    ) {
                                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                                                Box(
                                                    modifier = Modifier
                                                        .width(74.dp)
                                                        .aspectRatio(2f / 3f)
                                                        .clip(RoundedCornerShape(10.dp))
                                                        .background(colors.chipFill),
                                                ) {
                                                    val poster = season.posterPath ?: detail.posterPath
                                                    if (!poster.isNullOrBlank()) {
                                                        AsyncImage(model = poster, contentDescription = season.name, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                                                    }
                                                }
                                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                                                        Text(
                                                            text = season.name.ifBlank { if (season.seasonNumber == 0) "特别篇" else "第 ${season.seasonNumber} 季" },
                                                            color = colors.textPrimary,
                                                            fontSize = 16.sp,
                                                            fontWeight = FontWeight.Bold,
                                                            maxLines = 1,
                                                            overflow = TextOverflow.Ellipsis,
                                                            modifier = Modifier.weight(1f),
                                                        )
                                                        when {
                                                            seasonExistingSet.isNotEmpty() && season.episodeCount > 0 && seasonExistingSet.size < season.episodeCount -> {
                                                                NativeAdaptiveBadge(
                                                                    text = "已入库 ${seasonExistingSet.size}/${season.episodeCount}",
                                                                    tint = colors.warning,
                                                                )
                                                            }
                                                            seasonExistingSet.isNotEmpty() -> {
                                                                NativeAdaptiveBadge(text = "已入库", tint = colors.success)
                                                            }
                                                            episodeAvailabilityLoaded -> {
                                                                NativeAdaptiveBadge(text = "未入库", tint = colors.textMuted)
                                                            }
                                                        }
                                                        Icon(
                                                            imageVector = if (onOpenSeasonDetail != null) {
                                                                Icons.AutoMirrored.Rounded.KeyboardArrowRight
                                                            } else if (isExpanded) {
                                                                Icons.Rounded.ExpandLess
                                                            } else {
                                                                Icons.Rounded.ExpandMore
                                                            },
                                                            contentDescription = null,
                                                            tint = colors.textMuted,
                                                            modifier = Modifier.size(20.dp),
                                                        )
                                                    }
                                                    Text(
                                                        listOfNotNull(season.airDate.take(4).ifBlank { null }, if (season.episodeCount > 0) "${season.episodeCount} 集" else null).joinToString(" · "),
                                                        color = colors.textSecondary,
                                                        fontSize = 12.sp,
                                                    )
                                                    if (season.overview.isNotBlank()) {
                                                        Text(season.overview, color = colors.textMuted, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, lineHeight = 18.sp)
                                                    }
                                                    Spacer(Modifier.height(2.dp))
                                                    Box(
                                                        modifier = Modifier
                                                            .clip(CircleShape)
                                                            .background(
                                                                if (isSeasonSub) subscribedEmeraldBg else colors.chipFill,
                                                            )
                                                            .border(
                                                                0.8.dp,
                                                                if (isSeasonSub) subscribedEmeraldAccent else colors.chipBorder,
                                                                CircleShape,
                                                            )
                                                            .clickable {
                                                                if (isSeasonSub) {
                                                                    pendingUnsubscribeSeason = season.seasonNumber
                                                                    showUnsubscribeDialog = true
                                                                } else {
                                                                    scope.launch {
                                                                        subscribeTarget(season.seasonNumber, season.episodeCount)
                                                                    }
                                                                }
                                                            }
                                                            .padding(horizontal = 12.dp, vertical = 5.5.dp),
                                                    ) {
                                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                                            Icon(
                                                                if (isSeasonSub) Icons.Rounded.CheckCircle else Icons.Rounded.Add,
                                                                contentDescription = null,
                                                                tint = if (isSeasonSub) Color.White else colors.textPrimary,
                                                                modifier = Modifier.size(14.dp),
                                                            )
                                                            Text(
                                                                if (isSeasonSub) "第 ${season.seasonNumber} 季已订阅" else "订阅本季",
                                                                color = if (isSeasonSub) Color.White else colors.textPrimary,
                                                                fontSize = 12.sp,
                                                                fontWeight = FontWeight.SemiBold,
                                                            )
                                                        }
                                                    }
                                                }
                                            }

                                            // 横向滚动 16:9 横版剧照卡片列表（与媒体库详情页剧集列表 100% 视觉一致）
                                            if (isExpanded) {
                                                val eps = episodesBySeason[season.seasonNumber].orEmpty()
                                                if (eps.isEmpty() && season.seasonNumber in loadingSeasons) {
                                                    NativeEpisodeShelfSkeleton(
                                                        cardWidth = 224.dp,
                                                        cardHeight = 126.dp,
                                                        count = 3,
                                                    )
                                                } else if (eps.isNotEmpty()) {
                                                    val existingEps = libraryStatus.existingEpisodesBySeason[season.seasonNumber].orEmpty().toSet()
                                                    LazyRow(
                                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                                    ) {
                                                        items(eps, key = { "s${season.seasonNumber}_e${it.episodeNumber}" }) { ep ->
                                                            val inLibEp = ep.episodeNumber in existingEps
                                                            val stillUrl = ep.stillPath ?: detail.backdropPath ?: season.posterPath ?: detail.posterPath
                                                            Column(
                                                                modifier = Modifier.width(224.dp),
                                                                verticalArrangement = Arrangement.spacedBy(6.dp),
                                                            ) {
                                                                Box(
                                                                    modifier = Modifier
                                                                        .fillMaxWidth()
                                                                        .aspectRatio(16f / 9f)
                                                                        .clip(RoundedCornerShape(14.dp))
                                                                        .background(colors.surfaceContainerHigh)
                                                                        .border(0.6.dp, if (colors.isDark) Color.White.copy(alpha = 0.14f) else colors.chipBorder, RoundedCornerShape(14.dp)),
                                                                ) {
                                                                    if (!stillUrl.isNullOrBlank()) {
                                                                        AsyncImage(
                                                                            model = stillUrl,
                                                                            contentDescription = ep.name,
                                                                            contentScale = ContentScale.Crop,
                                                                            modifier = Modifier.fillMaxSize(),
                                                                        )
                                                                    }
                                                                    Box(
                                                                        modifier = Modifier
                                                                            .align(Alignment.TopStart)
                                                                            .padding(8.dp)
                                                                            .clip(CircleShape)
                                                                            .background(Color.Black.copy(alpha = 0.62f))
                                                                            .padding(horizontal = 8.dp, vertical = 2.5.dp),
                                                                    ) {
                                                                        Text(
                                                                            text = "E%02d".format(ep.episodeNumber),
                                                                            color = Color.White,
                                                                            fontSize = 11.sp,
                                                                            fontWeight = FontWeight.Bold,
                                                                        )
                                                                    }
                                                                    if (inLibEp) {
                                                                        Row(
                                                                            modifier = Modifier
                                                                                .align(Alignment.TopEnd)
                                                                                .padding(8.dp)
                                                                                .clip(CircleShape)
                                                                                .background(Color(0xFF1F9D55).copy(alpha = 0.92f))
                                                                                .padding(horizontal = 7.dp, vertical = 2.5.dp),
                                                                            verticalAlignment = Alignment.CenterVertically,
                                                                            horizontalArrangement = Arrangement.spacedBy(3.dp),
                                                                        ) {
                                                                            Icon(Icons.Rounded.Check, contentDescription = null, tint = Color.White, modifier = Modifier.size(11.dp))
                                                                            Text("已入库", color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                                                                        }
                                                                    }
                                                                    if ((ep.runtime ?: 0) > 0) {
                                                                        Box(
                                                                            modifier = Modifier
                                                                                .align(Alignment.BottomEnd)
                                                                                .padding(8.dp)
                                                                                .clip(RoundedCornerShape(6.dp))
                                                                                .background(Color.Black.copy(alpha = 0.64f))
                                                                                .padding(horizontal = 6.dp, vertical = 2.dp),
                                                                        ) {
                                                                            Text("${ep.runtime}分钟", color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Medium)
                                                                        }
                                                                    }
                                                                }
                                                                Text(
                                                                    text = "${ep.episodeNumber}. ${ep.name.ifBlank { "第 ${ep.episodeNumber} 集" }}",
                                                                    color = colors.textPrimary,
                                                                    fontSize = 14.sp,
                                                                    fontWeight = FontWeight.Bold,
                                                                    maxLines = 1,
                                                                    overflow = TextOverflow.Ellipsis,
                                                                )
                                                                val descText = ep.overview.ifBlank { ep.airDate }
                                                                if (descText.isNotBlank()) {
                                                                    Text(
                                                                        text = descText,
                                                                        color = colors.textMuted,
                                                                        fontSize = 12.sp,
                                                                        lineHeight = 16.sp,
                                                                        maxLines = 2,
                                                                        overflow = TextOverflow.Ellipsis,
                                                                    )
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 5. 演职员真人圆形头像横栏（点击推入独立全屏 `PersonDetailScreen` 页面）
                    if (credits.isEmpty() && isDetailLoading) {
                        item(key = "md_cast_loading") {
                            NativeCastRowSkeleton(
                                avatarSize = 72.dp,
                                contentPadding = PaddingValues(horizontal = margin),
                                showHeader = true,
                            )
                        }
                    } else if (credits.isNotEmpty()) {
                        item {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                NativeSectionHeader(title = "演职员", modifier = Modifier.padding(horizontal = margin))
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = margin),
                                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                                ) {
                                    items(credits.take(20), key = { it.id + it.name + it.character }) { person ->
                                        Column(
                                            horizontalAlignment = Alignment.CenterHorizontally,
                                            modifier = Modifier
                                                .width(82.dp)
                                                .clickable { onOpenPerson(person) },
                                        ) {
                                            Box(
                                                modifier = Modifier
                                                    .size(72.dp)
                                                    .clip(CircleShape)
                                                    .background(colors.chipFill)
                                                    .border(0.8.dp, if (colors.isDark) Color.White.copy(alpha = 0.16f) else colors.chipBorder, CircleShape),
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                Icon(Icons.Rounded.Person, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(30.dp))
                                                if (!person.profilePath.isNullOrBlank()) {
                                                    AsyncImage(
                                                        model = person.profilePath,
                                                        contentDescription = person.name,
                                                        contentScale = ContentScale.Crop,
                                                        modifier = Modifier.fillMaxSize(),
                                                    )
                                                }
                                            }
                                            Spacer(Modifier.height(7.dp))
                                            Text(
                                                text = person.name,
                                                color = colors.textPrimary,
                                                fontSize = 12.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                textAlign = TextAlign.Center,
                                            )
                                            if (person.character.isNotBlank()) {
                                                Text(
                                                    text = person.character,
                                                    color = colors.textMuted,
                                                    fontSize = 11.sp,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    textAlign = TextAlign.Center,
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 6. 推荐 / 相似作品横栏（TMDB / 豆瓣 / Bangumi 推荐结果）
                    if (recommendedItems.isNotEmpty()) {
                        item(key = "md_recommend") {
                            val recommendPosterWidth = AdaptiveDeviceLayout.discoverPosterWidth()
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                NativeSectionHeader(
                                    title = "推荐 / 相似作品",
                                    modifier = Modifier.padding(horizontal = margin),
                                )
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = margin),
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    items(recommendedItems, key = { "rec_${it.resolvedId}_${it.title}" }) { rec ->
                                        NativePosterCard(
                                            title = rec.title,
                                            year = rec.year,
                                            posterUrl = rec.posterPath,
                                            voteAverage = rec.voteAverage,
                                            inLibrary = rec.inLibrary,
                                            onClick = { onOpenMedia(rec) },
                                            modifier = Modifier.width(recommendPosterWidth),
                                        )
                                    }
                                }
                            }
                        }
                    }

                    // 7. 作品资料元数据区（原名、状态、首播/上映日期、制片国家/地区、类型与导演）
                    val metadataRows = buildPublicMediaMetadataRows(detail, credits)
                    if (metadataRows.isNotEmpty()) {
                        item(key = "md_metadata") {
                            Column(
                                modifier = Modifier.padding(horizontal = margin),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                NativeSectionHeader(title = "作品资料")
                                CinematicPanel(padding = 0.dp, showsShadow = false) {
                                    Column(modifier = Modifier.fillMaxWidth()) {
                                        metadataRows.forEachIndexed { idx, (label, value) ->
                                            if (idx > 0) {
                                                HorizontalDivider(
                                                    color = colors.divider,
                                                    modifier = Modifier.padding(horizontal = 16.dp),
                                                )
                                            }
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .padding(horizontal = 16.dp, vertical = 12.dp),
                                                horizontalArrangement = Arrangement.spacedBy(14.dp),
                                                verticalAlignment = Alignment.Top,
                                            ) {
                                                Text(
                                                    text = label,
                                                    color = colors.textMuted,
                                                    fontSize = 13.sp,
                                                    modifier = Modifier.width(84.dp),
                                                )
                                                Text(
                                                    text = value,
                                                    color = colors.textPrimary,
                                                    fontSize = 13.5.sp,
                                                    fontWeight = FontWeight.Medium,
                                                    lineHeight = 19.sp,
                                                    modifier = Modifier.weight(1f),
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                }
                }
            }
        }

        // 顶部浅色海报保护暗角渐变，保证状态栏与返回图标在亮背景上清晰可读
        Box(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .fillMaxWidth()
                .height(if (isCompactLandscape) 84.dp else 112.dp)
                .background(
                    Brush.verticalGradient(
                        colors = listOf(Color.Black.copy(alpha = 0.52f), Color.Transparent),
                    ),
                ),
        )

        // 顶部状态栏渐进柔化罩（上滚后仅在绘制层平滑浮现，保护状态栏文字与悬浮返回按钮清晰可读）
        NativeTopStatusBarProgressiveBlur(
            visibilityProgressProvider = easedProvider,
            extraHeight = 56.dp,
            modifier = Modifier.align(Alignment.TopCenter),
        )

        // 左上角悬浮磨砂返回按钮（Android 标准 ArrowBack Up 图标，自动避让状态栏与左侧刘海）
        CinematicCircleButton(
            icon = Icons.AutoMirrored.Rounded.ArrowBack,
            contentDescription = "返回",
            onClick = onBack,
            size = if (isCompactLandscape) 40.dp else 44.dp,
            modifier = Modifier
                .align(Alignment.TopStart)
                .windowInsetsPadding(
                    WindowInsets.statusBars
                        .union(WindowInsets.displayCutout)
                        .only(WindowInsetsSides.Top + WindowInsetsSides.Start),
                )
                .padding(start = 16.dp, top = if (isCompactLandscape) 6.dp else 8.dp),
        )
    }

    // 点击已订阅按钮：支持查看关联文件详情（若已知 subscribeId）或二次确认取消订阅
    if (showUnsubscribeDialog) {
        val targetSeason = pendingUnsubscribeSeason
        val knownSubId = if (isTv && targetSeason != null) {
            seasonSubscribeIds[targetSeason] ?: libraryStatus.seasonSubscribeIds[targetSeason]
        } else {
            movieSubscribeId ?: libraryStatus.subscribeId
        }
        AlertDialog(
            onDismissRequest = { showUnsubscribeDialog = false },
            title = {
                Text(
                    if (isTv && targetSeason != null) "第 $targetSeason 季已订阅" else "《${detail.title}》已订阅",
                )
            },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        if (knownSubId != null && knownSubId > 0) {
                            "你可以查看当前订阅关联的下载任务与媒体库文件详情，或取消该订阅。"
                        } else {
                            "确认取消该订阅吗？取消后将不再自动搜索与下载更新。"
                        },
                    )
                    if (knownSubId != null && knownSubId > 0) {
                        NativeAdaptivePill(
                            title = "查看订阅文件详情",
                            selected = true,
                            icon = Icons.Rounded.FolderOpen,
                            tint = colors.accent,
                            onClick = {
                                showUnsubscribeDialog = false
                                activeSubscribeFilesId = knownSubId
                            },
                        )
                    }
                }
            },
            dismissButton = {
                TextButton(onClick = { showUnsubscribeDialog = false }) {
                    Text("保留订阅")
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showUnsubscribeDialog = false
                        scope.launch {
                            isMutatingSubscribe = true
                            val (ok, msg) = repository.unsubscribeMediaWithMessage(detail, season = if (isTv) targetSeason else null)
                            isMutatingSubscribe = false
                            if (ok) {
                                if (isTv && targetSeason != null) {
                                    userSeasonOverrides[targetSeason] = false
                                    subscribedSeasons = subscribedSeasons - targetSeason
                                    seasonSubscribeIds.remove(targetSeason)
                                    feedback = "已取消第 $targetSeason 季订阅"
                                } else {
                                    userMovieOverride = false
                                    subscribedMovie = false
                                    movieSubscribeId = null
                                    feedback = "已取消订阅"
                                }
                                feedbackIsError = false
                            } else {
                                feedbackIsError = true
                                feedback = msg
                            }
                        }
                    },
                ) {
                    Text("取消订阅", color = colors.danger)
                }
            },
        )
    }

    activeSubscribeEditor?.let { editing ->
        SubscribeEditorSheet(
            item = editing,
            repository = repository,
            isSaving = isSavingSubscribeEditor,
            onDismiss = { if (!isSavingSubscribeEditor) activeSubscribeEditor = null },
            onDelete = if (editing.id > 0) {
                {
                    scope.launch {
                        isSavingSubscribeEditor = true
                        val ok = repository.deleteSubscription(editing.id)
                        isSavingSubscribeEditor = false
                        if (ok) {
                            activeSubscribeEditor = null
                            if (isTv) {
                                val deletedSeason = editing.season
                                if (deletedSeason != null) {
                                    userSeasonOverrides[deletedSeason] = false
                                    subscribedSeasons = subscribedSeasons - deletedSeason
                                    seasonSubscribeIds.remove(deletedSeason)
                                    feedback = "已取消第 $deletedSeason 季订阅"
                                } else {
                                    feedback = "已取消订阅"
                                }
                            } else {
                                userMovieOverride = false
                                subscribedMovie = false
                                movieSubscribeId = null
                                feedback = "已取消订阅"
                            }
                            feedbackIsError = false
                        } else {
                            feedbackIsError = true
                            feedback = "取消订阅失败，请稍后重试"
                        }
                    }
                }
            } else null,
            onSave = { updated ->
                scope.launch {
                    isSavingSubscribeEditor = true
                    val (ok, msg) = repository.createOrUpdateSubscriptionWithMessage(updated, isUpdate = true)
                    isSavingSubscribeEditor = false
                    if (ok) {
                        if (isTv && editing.season != updated.season) {
                            editing.season?.let { oldSeason ->
                                userSeasonOverrides[oldSeason] = false
                                subscribedSeasons = subscribedSeasons - oldSeason
                                seasonSubscribeIds.remove(oldSeason)
                            }
                            updated.season?.let { newSeason ->
                                userSeasonOverrides[newSeason] = true
                                subscribedSeasons = subscribedSeasons + newSeason
                                if (updated.id > 0) seasonSubscribeIds[newSeason] = updated.id
                            }
                        }
                        activeSubscribeEditor = null
                        feedbackIsError = false
                        feedback = "订阅规则已更新"
                    } else {
                        feedbackIsError = true
                        feedback = msg
                    }
                }
            },
        )
    }

    activeSubscribeFilesId?.let { subId ->
        SubscribeFilesSheet(
            subscribeId = subId,
            seedSubscribe = SubscribeItemDto(
                id = subId,
                name = detail.title,
                year = detail.year,
                type = if (isTv) "电视剧" else "电影",
                season = pendingUnsubscribeSeason ?: (if (isTv) primarySeason else null),
                poster = detail.posterPath,
                backdrop = detail.backdropPath,
                vote = detail.voteAverage,
            ),
            repository = repository,
            onDismiss = { activeSubscribeFilesId = null },
            onPlayMedia = onPlayMedia,
            onOpenServerItem = onOpenServerDetail?.let { cb ->
                { itemId, server, fallbackTitle ->
                    activeSubscribeFilesId = null
                    cb(itemId, server, fallbackTitle)
                }
            },
        )
    }
}

/**
 * 独立原生人物详情页（1:1 复刻 iOS `NativePersonDetailPage.swift` + Android 独立路由压栈）：
 * 居中 116dp 圆形人物肖像（短屏横屏自动切换紧凑横排肖像栏）、职业/生日/出生地履历、可展开人物简介玻璃卡、自适应参演作品海报网格，
 * 点击任意作品继续推入下一部影视详情页，并由顶部状态栏渐进模糊护航滚动。
 */
@Composable
fun PersonDetailScreen(
    seed: MediaPersonDto,
    repository: MoviePilotRepository,
    onBack: () -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val compactHeight = AdaptiveDeviceLayout.isCompactHeight()
    val columns = AdaptiveDeviceLayout.posterGridColumns()
    val gridState = rememberLazyGridState()

    var person by remember(seed.id) { mutableStateOf(seed) }
    var works by remember(seed.id) { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var isLoading by remember(seed.id) { mutableStateOf(true) }
    var bioExpanded by remember(seed.id) { mutableStateOf(false) }

    LaunchedEffect(seed.id) {
        isLoading = true
        val (enriched, list) = repository.fetchPersonDetail(seed)
        person = enriched
        works = list
        isLoading = false
    }

    val scrolledPastHero by remember {
        derivedStateOf {
            gridState.firstVisibleItemIndex > 0 || gridState.firstVisibleItemScrollOffset > 120
        }
    }

    ExpressiveTintedScaffold(
        title = if (scrolledPastHero) person.name.ifBlank { "人物详情" } else "人物详情",
        subtitle = if (scrolledPastHero) person.department.takeIf { it.isNotBlank() } else null,
        onBack = onBack,
    ) {
        if (isLoading && person.name.isBlank() && person.profilePath.isNullOrBlank()) {
            NativePersonDetailSkeleton()
        } else {
        ProvideSkeletonShimmer {
        LazyVerticalGrid(
            state = gridState,
            columns = GridCells.Fixed(columns),
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = margin,
                end = margin,
                top = if (compactHeight) 12.dp else 20.dp,
                bottom = 28.dp + bottomOverlayInset,
            ),
            horizontalArrangement = Arrangement.spacedBy(11.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // 人物头像与履历信息（短高度横屏切换紧凑横排布局，避免 116dp 竖向堆叠吞噬网格）
            item(span = { GridItemSpan(maxLineSpan) }) {
                val facts = listOfNotNull(
                    person.department.ifBlank { null },
                    person.birthday.ifBlank { null },
                    person.placeOfBirth.ifBlank { null },
                ).joinToString(" · ")
                if (compactHeight) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(72.dp)
                                .clip(CircleShape)
                                .background(colors.chipFill)
                                .border(1.dp, colors.borderSubtle.copy(alpha = 0.45f), CircleShape),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Rounded.Person, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(30.dp))
                            if (!person.profilePath.isNullOrBlank()) {
                                AsyncImage(
                                    model = person.profilePath,
                                    contentDescription = person.name,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            }
                        }
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(
                                text = person.name,
                                color = colors.textPrimary,
                                fontSize = 18.sp,
                                fontWeight = FontWeight.ExtraBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (facts.isNotBlank()) {
                                Text(
                                    text = facts,
                                    color = colors.textSecondary,
                                    fontSize = 13.sp,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            } else if (isLoading) {
                                NativeSkeletonBlock(
                                    cornerRadius = 5.dp,
                                    role = SkeletonSurfaceRole.Bar,
                                    modifier = Modifier.size(width = 160.dp, height = 13.dp),
                                )
                            }
                        }
                    }
                } else {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(116.dp)
                                .clip(CircleShape)
                                .background(colors.chipFill)
                                .border(1.dp, colors.borderSubtle.copy(alpha = 0.45f), CircleShape),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Rounded.Person, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(46.dp))
                            if (!person.profilePath.isNullOrBlank()) {
                                AsyncImage(
                                    model = person.profilePath,
                                    contentDescription = person.name,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            }
                        }
                        Text(
                            text = person.name,
                            color = colors.textPrimary,
                            fontSize = 22.sp,
                            fontWeight = FontWeight.ExtraBold,
                            textAlign = TextAlign.Center,
                        )
                        if (facts.isNotBlank()) {
                            Text(
                                text = facts,
                                color = colors.textSecondary,
                                fontSize = 13.sp,
                                textAlign = TextAlign.Center,
                            )
                        } else if (isLoading) {
                            NativeSkeletonBlock(
                                cornerRadius = 5.dp,
                                role = SkeletonSurfaceRole.Bar,
                                modifier = Modifier.size(width = 168.dp, height = 13.dp),
                            )
                        }
                    }
                }
            }

            // 人物简介玻璃卡（支持展开/收起）
            if (person.biography.isNotBlank()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    CinematicPanel(
                        padding = 16.dp,
                        showsShadow = false,
                        modifier = Modifier.clickable { bioExpanded = !bioExpanded },
                    ) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("人物简介", color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                            Text(
                                text = person.biography,
                                color = colors.textSecondary,
                                fontSize = 14.sp,
                                lineHeight = 22.sp,
                                maxLines = if (bioExpanded) Int.MAX_VALUE else 5,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (person.biography.length > 110) {
                                Text(
                                    text = if (bioExpanded) "收起简介" else "展开全部",
                                    color = colors.accent,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                        }
                    }
                }
            } else if (isLoading) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    CinematicPanel(padding = 16.dp, showsShadow = false) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("人物简介", color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                            NativeOverviewLinesSkeleton(lines = 4)
                        }
                    }
                }
            }

            // 参演作品标题
            if (works.isNotEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    NativeSectionHeader(
                        title = "参演作品",
                        subtitle = "${works.size} 部",
                    )
                }
                items(works, key = { it.resolvedId + it.title }) { work ->
                    NativePosterCard(
                        title = work.title,
                        year = work.year,
                        posterUrl = work.posterPath,
                        voteAverage = work.voteAverage,
                        inLibrary = work.inLibrary,
                        onClick = { onOpenMedia(work) },
                    )
                }
            } else if (isLoading) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    NativeSectionHeader(title = "参演作品")
                }
                nativePosterGridSkeletonItems(
                    columns = columns,
                    count = columns * 2,
                )
            }
        }
        }
        }
    }
}

// ==================== 季媒体与分集详情页（点击媒体详情单季卡片进入） ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MediaSeasonDetailScreen(
    seriesItem: MediaCardItem,
    initialSeason: MediaSeasonDto,
    initialSeriesItemId: String = "",
    initialServer: String = "",
    repository: MoviePilotRepository,
    onBack: () -> Unit,
    onSearchResource: (String) -> Unit,
    onPlayMedia: (MediaPlaybackRequest) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val cardCols = AdaptiveDeviceLayout.cardGridColumns()
    val scope = rememberCoroutineScope()
    val sessionState by repository.session.collectAsState()
    val grants = (sessionState as? com.moviepilot.rustbridge.SessionState.Authenticated)?.permissions
    val canBrowse = grants?.library == true
    val canSubscribe = grants?.subscribe == true && grants.features["subscribe.tv"] != false
    val resourceSearchEnabled = repository.resourceSearchEnabled.collectAsState().value &&
        grants?.search == true && grants.features["search.resource"] != false

    val seasonNum = initialSeason.seasonNumber
    val seasonTitle = initialSeason.name.ifBlank { if (seasonNum == 0) "特别篇" else "第 $seasonNum 季" }

    var seasonInfo by remember(seriesItem.resolvedId, seasonNum) { mutableStateOf(initialSeason) }
    var episodes by remember(seriesItem.resolvedId, seasonNum) { mutableStateOf<List<MediaEpisodeDto>>(emptyList()) }
    var playableMap by remember(seriesItem.resolvedId, seasonNum) { mutableStateOf<Map<Int, String>>(emptyMap()) }
    var existingSet by remember(seriesItem.resolvedId, seasonNum) { mutableStateOf<Set<Int>>(emptySet()) }
    var resolvedSeriesId by remember(seriesItem.resolvedId, seasonNum) { mutableStateOf(initialSeriesItemId) }
    var resolvedServer by remember(seriesItem.resolvedId, seasonNum) { mutableStateOf(initialServer) }
    var isSubscribed by remember(seriesItem.resolvedId, seasonNum) { mutableStateOf(false) }
    var subscribeRecordId by remember(seriesItem.resolvedId, seasonNum) { mutableStateOf<Int?>(null) }
    var isLoading by remember(seriesItem.resolvedId, seasonNum) { mutableStateOf(true) }
    var isRefreshing by remember { mutableStateOf(false) }
    var isMutatingSub by remember { mutableStateOf(false) }
    var playingEpisodeNum by remember { mutableStateOf<Int?>(null) }
    var expandOverview by remember { mutableStateOf(false) }
    var showUnsubscribeConfirm by remember { mutableStateOf(false) }
    var activeSubscribeFilesId by remember { mutableStateOf<Int?>(null) }
    var activeSubscribeEditor by remember { mutableStateOf<SubscribeItemDto?>(null) }
    var isSavingSubscribeEditor by remember { mutableStateOf(false) }
    var feedback by remember { mutableStateOf<String?>(null) }
    var feedbackIsError by remember { mutableStateOf(false) }
    var reloadTrigger by remember { mutableStateOf(0) }

    suspend fun reloadSeasonAll() {
        if (!isRefreshing) isLoading = true
        coroutineScope {
            val statusDef = async { repository.checkMediaInLibraryStatus(seriesItem, season = seasonNum) }
            val seasonsDef = async { repository.fetchMediaSeasonsForItem(seriesItem) }
            val remoteExistsDef = async { repository.fetchRemoteExistingEpisodes(seriesItem, season = seasonNum) }

            val libSt = statusDef.await()
            if (libSt.itemId.isNotBlank()) resolvedSeriesId = libSt.itemId
            if (libSt.server.isNotBlank()) resolvedServer = libSt.server
            isSubscribed = seasonNum in libSt.subscribedSeasons.keys || libSt.subscribed
            subscribeRecordId = libSt.seasonSubscribeIds[seasonNum] ?: libSt.subscribeId

            seasonsDef.await().firstOrNull { it.seasonNumber == seasonNum }?.let { enriched ->
                seasonInfo = seasonInfo.copy(
                    name = enriched.name.ifBlank { seasonInfo.name },
                    overview = enriched.overview.ifBlank { seasonInfo.overview },
                    airDate = enriched.airDate.ifBlank { seasonInfo.airDate },
                    episodeCount = if (enriched.episodeCount > 0) enriched.episodeCount else seasonInfo.episodeCount,
                    posterPath = enriched.posterPath ?: seasonInfo.posterPath,
                    voteAverage = if (enriched.voteAverage > 0.0) enriched.voteAverage else seasonInfo.voteAverage,
                )
            }

            val playableDef = async {
                if (canBrowse && resolvedSeriesId.isNotBlank()) {
                    repository.fetchPlayableSeasonEpisodes(resolvedSeriesId, seasonNum, resolvedServer.ifBlank { null })
                } else {
                    emptyMap()
                }
            }
            val episodesDef = async {
                repository.fetchSeasonEpisodesSmart(
                    item = seriesItem,
                    seasonNumber = seasonNum,
                    seriesItemId = resolvedSeriesId,
                    server = resolvedServer,
                )
            }

            val loadedPlayable = playableDef.await()
            val loadedRemote = remoteExistsDef.await()[seasonNum].orEmpty()
            val loadedEpisodes = episodesDef.await()

            playableMap = loadedPlayable
            existingSet = buildSet {
                addAll(libSt.existingEpisodesBySeason[seasonNum].orEmpty())
                addAll(loadedRemote)
                addAll(loadedPlayable.keys)
            }

            episodes = if (loadedEpisodes.isNotEmpty()) {
                loadedEpisodes
            } else {
                val maxEp = maxOf(seasonInfo.episodeCount, existingSet.maxOrNull() ?: 0)
                if (maxEp > 0) {
                    (1..maxEp).map { num -> MediaEpisodeDto(episodeNumber = num, name = "第 $num 集") }
                } else {
                    emptyList()
                }
            }
        }
        isLoading = false
        isRefreshing = false
    }

    LaunchedEffect(seriesItem.resolvedId, seasonNum, reloadTrigger) {
        reloadSeasonAll()
    }

    fun launchEpisodePlayback(targetEp: MediaEpisodeDto) {
        val targetItemId = playableMap[targetEp.episodeNumber] ?: return
        if (playingEpisodeNum != null) return
        playingEpisodeNum = targetEp.episodeNumber
        scope.launch {
            feedback = null
            val srv = resolvedServer.takeIf { it.isNotBlank() }
            val epByNum = episodes.associateBy { it.episodeNumber }
            val sortedNums = playableMap.keys.sorted()
            var targetQueueIdx = 0
            val queue = sortedNums.mapIndexedNotNull { idx, epNum ->
                val qid = playableMap[epNum] ?: return@mapIndexedNotNull null
                if (epNum == targetEp.episodeNumber) targetQueueIdx = idx
                val meta = epByNum[epNum]
                val epLabel = "S%02dE%02d".format(seasonNum, epNum)
                val qTitle = if (!meta?.name.isNullOrBlank()) {
                    "${seriesItem.title} · $epLabel · ${meta!!.name}"
                } else {
                    "${seriesItem.title} · $epLabel"
                }
                MediaPlaybackRequest(
                    url = "",
                    title = qTitle,
                    subtitle = srv.orEmpty(),
                    artworkUrl = meta?.stillPath ?: seasonInfo.posterPath ?: seriesItem.posterPath,
                    itemId = qid,
                    server = srv.orEmpty(),
                    queueIndex = idx,
                    lazySpec = QueueTrackSpec.MediaServerItem(itemId = qid, server = srv.orEmpty()),
                    seriesName = seriesItem.title,
                    seasonNumber = seasonNum,
                    episodeNumber = epNum,
                )
            }
            val manifest = repository.fetchVideoStreamInfo(targetItemId, srv)
            playingEpisodeNum = null
            if (manifest != null) {
                val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                val epCode = "S%02dE%02d".format(seasonNum, targetEp.episodeNumber)
                val displayEpName = targetEp.name.ifBlank { "第 ${targetEp.episodeNumber} 集" }
                onPlayMedia(
                    MediaPlaybackRequest(
                        url = manifest.contentUrl,
                        title = "${seriesItem.title} · $epCode · $displayEpName",
                        subtitle = listOfNotNull(
                            manifest.server.ifBlank { srv },
                            seasonTitle,
                        ).joinToString(" · "),
                        artworkUrl = targetEp.stillPath ?: seasonInfo.posterPath ?: seriesItem.posterPath,
                        isAudio = manifest.mediaType == "audio",
                        lyricsLrc = lrc,
                        headers = manifest.headers,
                        sameOriginHeaders = manifest.sameOriginHeaders,
                        streamHeaders = manifest.streamHeaders,
                        proxyFallbackUrl = manifest.proxyFallbackUrl,
                        activeRouteKind = manifest.activeRouteKind,
                        fallbackRoutes = manifest.fallbackRoutes,
                        originUrl = manifest.originUrl,
                        itemId = manifest.itemId,
                        server = manifest.server.ifBlank { srv.orEmpty() },
                        serverType = manifest.serverType,
                        mediaSourceId = manifest.mediaSourceId.orEmpty(),
                        playSessionId = manifest.playSessionId, playbackLease = manifest.playbackLease,
                        progressSyncMode = manifest.progressSyncMode,
                        resumePositionMs = manifest.resumePositionMs,
                        chapters = manifest.chapters,
                        subtitles = manifest.subtitles.map {
                            SubtitleTrackItem(it.subtitleId, it.title, it.language, it.url)
                        },
                        danmakuEnabled = manifest.danmakuEnabled,
                        seriesName = manifest.seriesName?.takeIf { it.isNotBlank() } ?: seriesItem.title,
                        seasonNumber = manifest.seasonNumber ?: seasonNum,
                        episodeNumber = manifest.episodeNumber ?: targetEp.episodeNumber,
                        year = manifest.year ?: seriesItem.year.toIntOrNull(),
                        tmdbId = manifest.tmdbId ?: seriesItem.tmdbId?.toString(),
                        isoHint = com.moviepilot.media.bluray.isIsoTarget(manifest.strmUrl),
                        probeDisc = manifest.strmUrl != null,
                        fileName = manifest.fileName,
                        fileSize = manifest.fileSize,
                        queue = queue,
                        queueIndex = targetQueueIdx,
                    ),
                )
            } else {
                feedbackIsError = true
                feedback = "无法读取该集的播放流，请检查媒体服务器状态"
            }
        }
    }

    ExpressiveTintedScaffold(
        title = seasonTitle,
        subtitle = seriesItem.title,
        onBack = onBack,
    ) {
        PullToRefreshBox(
            isRefreshing = isRefreshing,
            onRefresh = {
                isRefreshing = true
                scope.launch { reloadSeasonAll() }
            },
            modifier = Modifier.fillMaxSize(),
        ) {
            LazyColumn(
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = 14.dp,
                    bottom = bottomOverlayInset + 28.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(14.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                item(key = "season_hero") {
                    SeasonDetailHeroCard(
                        seriesItem = seriesItem,
                        season = seasonInfo,
                        inLibraryCount = existingSet.size,
                        totalEpisodes = maxOf(seasonInfo.episodeCount, episodes.size),
                        serverName = resolvedServer,
                        isLoading = isLoading,
                    )
                }

                item(key = "season_actions") {
                    val firstPlayableNum = playableMap.keys.sorted().firstOrNull()
                    SeasonDetailActionRow(
                        firstPlayableEpisode = if (canBrowse) firstPlayableNum else null,
                        canSubscribe = canSubscribe,
                        serverName = resolvedServer,
                        isPlayingFirst = firstPlayableNum != null && playingEpisodeNum == firstPlayableNum,
                        isSubscribed = isSubscribed,
                        isMutatingSub = isMutatingSub,
                        hasSubscribeFiles = isSubscribed && (subscribeRecordId ?: 0) > 0,
                        onPlayFirst = {
                            val num = firstPlayableNum ?: return@SeasonDetailActionRow
                            val ep = episodes.firstOrNull { it.episodeNumber == num }
                                ?: MediaEpisodeDto(episodeNumber = num, name = "第 $num 集")
                            launchEpisodePlayback(ep)
                        },
                        onToggleSubscribe = {
                            if (isSubscribed) {
                                showUnsubscribeConfirm = true
                            } else {
                                if (isMutatingSub) return@SeasonDetailActionRow
                                isMutatingSub = true
                                scope.launch {
                                    val identity = MoviePilotRepository.normalizeCanonicalMediaIdentity(
                                        source = seriesItem.source,
                                        mediaId = seriesItem.mediaId,
                                        tmdbId = seriesItem.tmdbId,
                                        doubanId = seriesItem.doubanId,
                                        bangumiId = seriesItem.bangumiId,
                                        imdbId = seriesItem.imdbId,
                                        tvdbId = seriesItem.tvdbId,
                                    )
                                    val createdSeed = SubscribeItemDto(
                                        name = seriesItem.title,
                                        year = seriesItem.year,
                                        type = "电视剧",
                                        season = seasonNum,
                                        totalEpisode = maxOf(seasonInfo.episodeCount, episodes.size),
                                        mediaSource = identity?.first ?: "themoviedb",
                                        mediaId = identity?.second.orEmpty(),
                                    )
                                    val (ok, msg, subId) = repository.createQuickSubscription(createdSeed)
                                    isMutatingSub = false
                                    if (ok) {
                                        isSubscribed = true
                                        if (subId != null && subId > 0) subscribeRecordId = subId
                                        feedbackIsError = false
                                        feedback = "已订阅 $seasonTitle"
                                        if (subId != null && subId > 0 && repository.shouldShowEditDialogOnSubscribe("电视剧")) {
                                            activeSubscribeEditor = repository.fetchSubscriptionDetail(subId)
                                            if (activeSubscribeEditor == null) {
                                                feedbackIsError = true
                                                feedback = "已订阅，规则读取失败，请到我的订阅中编辑"
                                            }
                                        }
                                    } else {
                                        feedbackIsError = true
                                        feedback = msg
                                    }
                                }
                            }
                        },
                        onOpenFiles = { subscribeRecordId?.let { activeSubscribeFilesId = it } },
                        showSearchSeason = resourceSearchEnabled,
                        onSearchSeason = {
                            onSearchResource("${seriesItem.title} S%02d".format(seasonNum))
                        },
                    )
                }

                feedback?.let { msg ->
                    item(key = "season_feedback") {
                        Text(
                            text = msg,
                            color = if (feedbackIsError) colors.warning else colors.success,
                            fontSize = 13.sp,
                        )
                    }
                }

                val effectiveOverview = seasonInfo.overview.ifBlank { seriesItem.overview }
                if (effectiveOverview.isNotBlank()) {
                    item(key = "season_overview") {
                        CinematicPanel(
                            padding = 16.dp,
                            showsShadow = false,
                            modifier = Modifier.clickable { expandOverview = !expandOverview },
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("本季简介", color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                Text(
                                    text = effectiveOverview,
                                    color = colors.textSecondary,
                                    fontSize = 14.sp,
                                    lineHeight = 22.sp,
                                    maxLines = if (expandOverview) Int.MAX_VALUE else 4,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (effectiveOverview.length > 100) {
                                    Text(
                                        text = if (expandOverview) "收起简介" else "展开全部",
                                        color = colors.textMuted,
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.Medium,
                                    )
                                }
                            }
                        }
                    }
                }

                item(key = "episodes_header") {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("本季剧集", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        if (episodes.isNotEmpty()) {
                            Text(
                                text = if (existingSet.isNotEmpty()) {
                                    "已入库 ${existingSet.size} / 共 ${episodes.size} 集"
                                } else {
                                    "共 ${episodes.size} 集"
                                },
                                color = colors.textMuted,
                                fontSize = 12.sp,
                            )
                        }
                    }
                }

                if (isLoading && episodes.isEmpty()) {
                    item(key = "episodes_skeleton") {
                        SeasonEpisodeListSkeleton(columns = cardCols)
                    }
                } else if (episodes.isEmpty()) {
                    item(key = "episodes_empty") {
                        CinematicPanel(padding = 24.dp, showsShadow = false) {
                            Column(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text("暂无本季分集明细", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                Text("数据源尚未提供该季的分集信息。", color = colors.textSecondary, fontSize = 13.sp)
                            }
                        }
                    }
                } else {
                    items(episodes, key = { "ep_${seasonNum}_${it.episodeNumber}" }) { ep ->
                        val isPlayable = canBrowse && playableMap.containsKey(ep.episodeNumber)
                        val inLib = isPlayable || ep.episodeNumber in existingSet
                        val stillUrl = ep.stillPath ?: seriesItem.backdropPath ?: seasonInfo.posterPath ?: seriesItem.posterPath
                        SeasonDetailEpisodeCard(
                            episode = ep,
                            stillUrl = stillUrl,
                            inLibrary = inLib,
                            isPlayable = isPlayable,
                            isPlaying = playingEpisodeNum == ep.episodeNumber,
                            busy = playingEpisodeNum != null,
                            onPlay = { launchEpisodePlayback(ep) },
                            showSearchEpisode = resourceSearchEnabled,
                            onSearchEpisode = {
                                onSearchResource("${seriesItem.title} S%02dE%02d".format(seasonNum, ep.episodeNumber))
                            },
                        )
                    }
                }
            }
        }
    }

    if (showUnsubscribeConfirm) {
        AlertDialog(
            onDismissRequest = { showUnsubscribeConfirm = false },
            title = { Text("取消订阅") },
            text = { Text("确认取消《${seriesItem.title}》$seasonTitle 的订阅吗？") },
            confirmButton = {
                TextButton(
                    onClick = {
                        showUnsubscribeConfirm = false
                        scope.launch {
                            isMutatingSub = true
                            val (ok, msg) = repository.unsubscribeMediaWithMessage(seriesItem, season = seasonNum)
                            isMutatingSub = false
                            if (ok) {
                                isSubscribed = false
                                subscribeRecordId = null
                                feedbackIsError = false
                                feedback = "已取消 $seasonTitle 订阅"
                            } else {
                                feedbackIsError = true
                                feedback = msg
                            }
                        }
                    },
                ) {
                    Text("取消订阅", color = colors.danger, fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { showUnsubscribeConfirm = false }) {
                    Text("保留")
                }
            },
        )
    }

    activeSubscribeEditor?.let { editing ->
        SubscribeEditorSheet(
            item = editing,
            repository = repository,
            isSaving = isSavingSubscribeEditor,
            onDismiss = { if (!isSavingSubscribeEditor) activeSubscribeEditor = null },
            onDelete = if (editing.id > 0) {
                {
                    scope.launch {
                        isSavingSubscribeEditor = true
                        val ok = repository.deleteSubscription(editing.id)
                        isSavingSubscribeEditor = false
                        if (ok) {
                            activeSubscribeEditor = null
                            isSubscribed = false
                            subscribeRecordId = null
                            feedbackIsError = false
                            feedback = "已取消 $seasonTitle 订阅"
                        } else {
                            feedbackIsError = true
                            feedback = "取消订阅失败，请稍后重试"
                        }
                    }
                }
            } else null,
            onSave = { updated ->
                scope.launch {
                    isSavingSubscribeEditor = true
                    val (ok, msg) = repository.createOrUpdateSubscriptionWithMessage(updated, isUpdate = true)
                    isSavingSubscribeEditor = false
                    if (ok) {
                        if (updated.season != seasonNum) {
                            isSubscribed = false
                            subscribeRecordId = null
                        }
                        activeSubscribeEditor = null
                        feedbackIsError = false
                        feedback = "本季订阅规则已更新"
                    } else {
                        feedbackIsError = true
                        feedback = msg
                    }
                }
            },
        )
    }

    activeSubscribeFilesId?.let { subId ->
        SubscribeFilesSheet(
            subscribeId = subId,
            seedSubscribe = SubscribeItemDto(
                id = subId,
                name = seriesItem.title,
                year = seriesItem.year,
                type = "电视剧",
                season = seasonNum,
                poster = seasonInfo.posterPath ?: seriesItem.posterPath,
                backdrop = seriesItem.backdropPath,
            ),
            repository = repository,
            onDismiss = { activeSubscribeFilesId = null },
            onPlayMedia = onPlayMedia,
        )
    }
}

/** 分季列表内的加载占位：使用静态行列，避免嵌套纵向懒加载容器的无限高度测量。 */
@Composable
internal fun SeasonEpisodeListSkeleton(columns: Int) {
    NativeCardListSkeleton(
        style = SkeletonCardStyle.PosterRow,
        count = 4,
        columns = columns,
        contentPadding = PaddingValues(0.dp),
        scrollable = false,
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SeasonDetailHeroCard(
    seriesItem: MediaCardItem,
    season: MediaSeasonDto,
    inLibraryCount: Int,
    totalEpisodes: Int,
    serverName: String,
    isLoading: Boolean,
) {
    val colors = LocalMoviePilotColors.current
    val posterUrl = season.posterPath ?: seriesItem.posterPath
    val rating = if (season.voteAverage > 0.0) season.voteAverage else seriesItem.voteAverage

    CinematicPanel(padding = 16.dp, showsShadow = false) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.Top,
        ) {
            Box(
                modifier = Modifier
                    .width(96.dp)
                    .aspectRatio(2f / 3f)
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.chipFill),
                contentAlignment = Alignment.Center,
            ) {
                if (!posterUrl.isNullOrBlank()) {
                    AsyncImage(
                        model = posterUrl,
                        contentDescription = season.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Text(seriesItem.title.take(2), color = colors.textPrimary, fontWeight = FontWeight.Bold)
                }
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Text(
                    text = seriesItem.title,
                    color = colors.textSecondary,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = season.name.ifBlank { if (season.seasonNumber == 0) "特别篇" else "第 ${season.seasonNumber} 季" },
                    color = colors.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )

                val metaText = listOfNotNull(
                    season.airDate.takeIf { it.isNotBlank() },
                    if (totalEpisodes > 0) "共 $totalEpisodes 集" else null,
                ).joinToString(" · ")
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (metaText.isNotBlank()) {
                        Text(metaText, color = colors.textSecondary, fontSize = 12.sp)
                    }
                    if (rating > 0.0) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Rounded.Star, contentDescription = null, tint = Color(0xFFFFC845), modifier = Modifier.size(13.dp))
                            Text(" ${String.format("%.1f", rating)}", color = colors.warning, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }

                val srvSuffix = if (serverName.isNotBlank()) " · $serverName" else ""
                when {
                    inLibraryCount > 0 && totalEpisodes > 0 && inLibraryCount < totalEpisodes -> {
                        NativeAdaptiveBadge(text = "部分入库 $inLibraryCount/$totalEpisodes 集$srvSuffix", tint = colors.warning)
                    }
                    inLibraryCount > 0 && totalEpisodes > 0 -> {
                        NativeAdaptiveBadge(text = "已入库 $inLibraryCount/$totalEpisodes 集$srvSuffix", tint = colors.success)
                    }
                    inLibraryCount > 0 -> {
                        NativeAdaptiveBadge(text = "已入库 $inLibraryCount 集$srvSuffix", tint = colors.success)
                    }
                    !isLoading -> {
                        NativeAdaptiveBadge(text = "未入库", tint = colors.textMuted)
                    }
                }

                if (seriesItem.genres.isNotEmpty()) {
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        seriesItem.genres.take(3).forEach { g ->
                            Box(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(colors.chipFill)
                                    .border(0.6.dp, colors.chipBorder, CircleShape)
                                    .padding(horizontal = 9.dp, vertical = 3.dp),
                            ) {
                                Text(g, color = colors.textSecondary, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SeasonDetailActionRow(
    firstPlayableEpisode: Int?,
    canSubscribe: Boolean,
    serverName: String,
    isPlayingFirst: Boolean,
    isSubscribed: Boolean,
    isMutatingSub: Boolean,
    hasSubscribeFiles: Boolean,
    onPlayFirst: () -> Unit,
    onToggleSubscribe: () -> Unit,
    onOpenFiles: () -> Unit,
    showSearchSeason: Boolean = true,
    onSearchSeason: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val emeraldBg = Color(0xFF1F9D55)

    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (firstPlayableEpisode != null) {
            val srvSuffix = if (serverName.isNotBlank()) " · $serverName" else ""
            Button(
                onClick = onPlayFirst,
                enabled = !isPlayingFirst,
                colors = ButtonDefaults.buttonColors(
                    containerColor = colors.accent,
                    contentColor = colors.primaryButtonFg,
                ),
                shape = CircleShape,
                modifier = Modifier.fillMaxWidth().height(46.dp),
            ) {
                Icon(Icons.Rounded.PlayArrow, contentDescription = null, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(6.dp))
                Text(
                    text = if (isPlayingFirst) "准备播放…" else "播放第 $firstPlayableEpisode 集$srvSuffix",
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        if (canSubscribe || showSearchSeason) Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (canSubscribe) Button(
                onClick = onToggleSubscribe,
                enabled = !isMutatingSub,
                colors = ButtonDefaults.buttonColors(
                    containerColor = when {
                        isSubscribed -> emeraldBg
                        colors.isDark -> Color.White
                        else -> colors.accent
                    },
                    contentColor = when {
                        isSubscribed -> Color.White
                        colors.isDark -> Color(0xFF14111D)
                        else -> colors.primaryButtonFg
                    },
                ),
                shape = CircleShape,
                modifier = Modifier.weight(1f).height(46.dp),
            ) {
                Icon(
                    imageVector = if (isSubscribed) Icons.Rounded.CheckCircle else Icons.Outlined.BookmarkBorder,
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(6.dp))
                Text(
                    text = when {
                        isMutatingSub -> "处理中…"
                        isSubscribed -> "本季已订阅"
                        else -> "订阅本季"
                    },
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                )
            }

            if (hasSubscribeFiles) {
                Box(
                    modifier = Modifier
                        .size(46.dp)
                        .clip(CircleShape)
                        .background(emeraldBg.copy(alpha = 0.20f))
                        .border(0.8.dp, emeraldBg.copy(alpha = 0.45f), CircleShape)
                        .clickable(onClick = onOpenFiles),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Rounded.FolderOpen,
                        contentDescription = "查看订阅文件详情",
                        tint = Color(0xFF34C759),
                        modifier = Modifier.size(20.dp),
                    )
                }
            }

            if (showSearchSeason) {
                CinematicGlassSurface(
                    shape = CircleShape,
                    blurRadiusDp = 16.dp,
                    useLiveBackdropBlur = false,
                    modifier = Modifier
                        .weight(1f)
                        .height(46.dp)
                        .clickable(onClick = onSearchSeason),
                ) {
                    Row(
                        modifier = Modifier.fillMaxSize(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.Center,
                    ) {
                        Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("搜索本季", color = colors.textPrimary, fontWeight = FontWeight.SemiBold, maxLines = 1)
                    }
                }
            }
        }
    }
}

@Composable
private fun SeasonDetailEpisodeCard(
    episode: MediaEpisodeDto,
    stillUrl: String?,
    inLibrary: Boolean,
    isPlayable: Boolean,
    isPlaying: Boolean,
    busy: Boolean,
    onPlay: () -> Unit,
    showSearchEpisode: Boolean = true,
    onSearchEpisode: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val isUpcoming = remember(episode.airDate) {
        runCatching {
            episode.airDate.length >= 10 &&
                java.time.LocalDate.parse(episode.airDate.take(10)).isAfter(java.time.LocalDate.now())
        }.getOrDefault(false)
    }

    CinematicPanel(
        padding = 12.dp,
        showsShadow = false,
        modifier = if (isPlayable && !busy) Modifier.clickable(onClick = onPlay) else Modifier,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.Top,
            ) {
                Box(
                    modifier = Modifier
                        .width(138.dp)
                        .aspectRatio(16f / 9f)
                        .clip(RoundedCornerShape(11.dp))
                        .background(colors.surfaceContainerHigh)
                        .border(0.6.dp, if (colors.isDark) Color.White.copy(alpha = 0.14f) else colors.chipBorder, RoundedCornerShape(11.dp)),
                    contentAlignment = Alignment.Center,
                ) {
                    if (!stillUrl.isNullOrBlank()) {
                        AsyncImage(
                            model = stillUrl,
                            contentDescription = episode.name,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    Box(
                        modifier = Modifier
                            .align(Alignment.TopStart)
                            .padding(6.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.66f))
                            .padding(horizontal = 7.dp, vertical = 2.dp),
                    ) {
                        Text(
                            text = "E%02d".format(episode.episodeNumber),
                            color = Color.White,
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Bold,
                        )
                    }
                    if ((episode.runtime ?: 0) > 0) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.BottomEnd)
                                .padding(6.dp)
                                .clip(RoundedCornerShape(5.dp))
                                .background(Color.Black.copy(alpha = 0.66f))
                                .padding(horizontal = 5.5.dp, vertical = 1.5.dp),
                        ) {
                            Text("${episode.runtime}分钟", color = Color.White, fontSize = 10.sp)
                        }
                    }
                    if (isPlayable) {
                        Box(
                            modifier = Modifier
                                .size(32.dp)
                                .clip(CircleShape)
                                .background(Color.Black.copy(alpha = 0.48f)),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.PlayArrow,
                                contentDescription = "播放本集",
                                tint = Color.White,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = episode.name.ifBlank { "第 ${episode.episodeNumber} 集" },
                            color = colors.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        when {
                            inLibrary -> NativeAdaptiveBadge(text = "已入库", tint = colors.success)
                            isUpcoming -> NativeAdaptiveBadge(text = "未开播", tint = colors.info)
                            else -> NativeAdaptiveBadge(text = "未入库", tint = colors.textMuted)
                        }
                    }

                    if (episode.airDate.isNotBlank() || episode.voteAverage > 0.0) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            if (episode.airDate.isNotBlank()) {
                                Text(episode.airDate, color = colors.textSecondary, fontSize = 12.sp)
                            }
                            if (episode.voteAverage > 0.0) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Icon(Icons.Rounded.Star, contentDescription = null, tint = Color(0xFFFFC845), modifier = Modifier.size(12.dp))
                                    Text(" ${String.format("%.1f", episode.voteAverage)}", color = colors.warning, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                }
                            }
                        }
                    }

                    if (episode.overview.isNotBlank()) {
                        Text(
                            text = episode.overview,
                            color = colors.textMuted,
                            fontSize = 12.sp,
                            lineHeight = 17.sp,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }

            if (!isPlayable && showSearchEpisode) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    NativeAdaptivePill(
                        title = "搜本集",
                        selected = false,
                        icon = Icons.Rounded.Search,
                        onClick = onSearchEpisode,
                    )
                }
            }
        }
    }
}

/** 从公共媒体详情及其原始 JSON 中提取结构化「作品资料」键值行（原名、状态、发行日期、制片国家/地区、类型、导演）。 */
private fun buildPublicMediaMetadataRows(
    detail: MediaCardItem,
    credits: List<MediaPersonDto>,
): List<Pair<String, String>> {
    val obj = detail.rawJson.takeIf { it.isNotBlank() }?.let { raw ->
        runCatching { org.json.JSONObject(raw) }.getOrNull()
    }
    fun jsonStr(vararg keys: String): String? {
        if (obj == null) return null
        for (k in keys) {
            val v = obj.optString(k, "").trim()
            if (v.isNotEmpty() && !v.equals("null", ignoreCase = true)) return v
        }
        return null
    }
    fun jsonNames(key: String): List<String> {
        val arr = obj?.optJSONArray(key) ?: return emptyList()
        val out = mutableListOf<String>()
        for (i in 0 until arr.length()) {
            val item = arr.opt(i)
            val text = when (item) {
                is String -> item.trim()
                is org.json.JSONObject -> item.optString("name", "").ifBlank {
                    item.optString("chinese_name", "").ifBlank { item.optString("iso_3166_1", "") }
                }.trim()
                else -> ""
            }
            if (text.isNotEmpty() && !text.equals("null", ignoreCase = true)) out += text
        }
        return out.distinct()
    }

    val rows = mutableListOf<Pair<String, String>>()
    val originalTitle = jsonStr("original_title", "original_name", "en_title")
    if (!originalTitle.isNullOrBlank() && !originalTitle.equals(detail.title.trim(), ignoreCase = true)) {
        rows += "原名" to originalTitle
    }
    val rawStatus = jsonStr("status")
    if (!rawStatus.isNullOrBlank()) {
        val mappedStatus = when (rawStatus.lowercase()) {
            "released" -> "已上映"
            "ended" -> "已完结"
            "returning series" -> "连载中"
            "in production" -> "制作中"
            "planned" -> "筹备中"
            "post production" -> "后期制作"
            "canceled", "cancelled" -> "已取消"
            else -> rawStatus
        }
        rows += "状态" to mappedStatus
    }
    val releaseDate = detail.releaseDate?.takeIf { it.isNotBlank() }
        ?: jsonStr("release_date", "first_air_date")
        ?: detail.year.takeIf { it.isNotBlank() }
    if (!releaseDate.isNullOrBlank()) {
        rows += (if (MoviePilotRepository.isTvType(detail.type)) "首播日期" else "上映日期") to releaseDate
    }
    val countries = (jsonNames("production_countries") + jsonNames("origin_country") + jsonNames("countries")).distinct()
    if (countries.isNotEmpty()) {
        rows += "国家 / 地区" to countries.joinToString(" · ")
    }
    val genres = detail.genres.filter { it.isNotBlank() }.ifEmpty { jsonNames("genres") }
    if (genres.isNotEmpty()) {
        rows += "类型" to genres.joinToString(" · ")
    }
    val directors = credits
        .filter {
            it.department.equals("Directing", ignoreCase = true) ||
                it.character.contains("导演") ||
                it.character.equals("Director", ignoreCase = true)
        }
        .map { it.name.trim() }
        .filter { it.isNotEmpty() }
        .ifEmpty { jsonNames("directors") }
        .distinct()
        .take(4)
    if (directors.isNotEmpty()) {
        rows += "导演" to directors.joinToString(" / ")
    }
    if ((detail.runtime ?: 0) > 0) {
        rows += "片长" to "${detail.runtime} 分钟"
    }
    if ((detail.numberOfSeasons ?: 0) > 0) {
        rows += "季数" to "共 ${detail.numberOfSeasons} 季"
    }
    return rows
}
