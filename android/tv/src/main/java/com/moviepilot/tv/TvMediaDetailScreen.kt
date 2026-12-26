package com.moviepilot.tv

import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.BookmarkAdd
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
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
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerItemDetailDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SubscribeItemDto
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/**
 * Android TV 媒体详情（对标 Apple TV TVMediaDetailView 三层结构）：
 * - 第一层：影片 / 剧集 / 合集详情（Hero 氛围背景 + 播放/收藏/订阅 + 剧集分季 2:3 海报行 / 合集影片 + 演职人员 + 你可能喜欢）
 * - 第二层：单季详情页（面包屑 + 季简介 + 3 列 16:9 完整分集网格）
 * - 第三层：触发全屏 MPV 4K 遥控器播放器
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
    onPlayServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var detail by remember { mutableStateOf<MediaServerItemDetailDto?>(null) }
    var mediaDetail by remember { mutableStateOf(fallbackMedia) }
    var seasons by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var boxsetItems by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var similarItems by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var selectedSeason by remember { mutableStateOf<MediaServerBrowseItemDto?>(null) }
    var seasonEpisodes by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var loadingEpisodes by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var isFavorite by remember { mutableStateOf(false) }
    var isSubscribed by remember { mutableStateOf(false) }
    var statusBanner by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(itemId, server, fallbackMedia?.title) {
        loading = true
        selectedSeason = null
        seasonEpisodes = emptyList()
        seasons = emptyList()
        boxsetItems = emptyList()
        similarItems = emptyList()

        if (!itemId.isNullOrBlank()) {
            val loaded = runCatching {
                repository.fetchMediaServerItemDetail(itemId = itemId, server = server)
            }.getOrNull()
            detail = loaded
            if (loaded != null) {
                isFavorite = loaded.favorite == true
                onBackdropChanged(loaded.backdrop?.takeIf { it.isNotBlank() } ?: loaded.poster ?: loaded.thumb)
                coroutineScope {
                    val isSeries = loaded.itemType.equals("Series", ignoreCase = true) ||
                        loaded.mediaType.contains("剧", ignoreCase = true) ||
                        (loaded.seasonCount ?: 0) > 0
                    val isBoxSet = loaded.itemType.equals("BoxSet", ignoreCase = true) ||
                        loaded.itemType.equals("CollectionFolder", ignoreCase = true)
                    val seasonsDef = if (isSeries) {
                        async { runCatching { repository.fetchMediaServerSeasons(loaded.itemId, loaded.server) }.getOrDefault(emptyList()) }
                    } else async { emptyList<MediaServerBrowseItemDto>() }
                    val boxDef = if (isBoxSet) {
                        async {
                            runCatching {
                                repository.fetchMediaServerBrowse(server = loaded.server, libraryId = loaded.itemId, limit = 60).items
                            }.getOrDefault(emptyList())
                        }
                    } else async { emptyList<MediaServerBrowseItemDto>() }
                    val simDef = async { runCatching { repository.fetchSimilarMediaForServerItem(loaded) }.getOrDefault(emptyList()) }
                    seasons = seasonsDef.await()
                    boxsetItems = boxDef.await()
                    similarItems = simDef.await()
                }
            }
        } else if (fallbackMedia != null) {
            val enriched = runCatching { repository.fetchMediaDetail(fallbackMedia) }.getOrNull() ?: fallbackMedia
            mediaDetail = enriched
            onBackdropChanged(enriched.backdropPath?.takeIf { it.isNotBlank() } ?: enriched.posterPath)
            val subState = runCatching { repository.checkMediaSubscribed(enriched) }.getOrNull()
            isSubscribed = subState?.first == true
        }
        loading = false
    }

    // 第二层：单季详情页（剧集名 › 第 X 季 + 3 列 16:9 分集网格）
    val activeSeason = selectedSeason
    if (activeSeason != null && detail != null) {
        val parentSeries = detail!!
        LaunchedEffect(activeSeason.itemId) {
            loadingEpisodes = true
            seasonEpisodes = runCatching {
                repository.fetchMediaServerSeasonEpisodes(
                    seriesId = parentSeries.itemId,
                    server = parentSeries.server,
                    seasonId = activeSeason.itemId,
                    seasonNumber = activeSeason.seasonNumber,
                )
            }.getOrDefault(emptyList())
            loadingEpisodes = false
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 52.dp, vertical = 18.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                TvGlassPillButton(
                    text = "返回剧集",
                    icon = Icons.AutoMirrored.Rounded.ArrowBack,
                    onClick = { selectedSeason = null },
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
                    if (seasonEpisodes.isNotEmpty()) {
                        Text(
                            text = "共 ${seasonEpisodes.size} 集 · 按遥控器确认键立即播放",
                            color = TvPalette.TextSecondary,
                            fontSize = 13.5.sp,
                        )
                    }
                }
                val firstEp = seasonEpisodes.firstOrNull()
                if (firstEp != null) {
                    TvGlassPillButton(
                        text = "从第 ${firstEp.episodeNumber ?: 1} 集播放",
                        icon = Icons.Rounded.PlayArrow,
                        primary = true,
                        onClick = {
                            onPlayServerItem(firstEp.itemId, firstEp.server.ifBlank { parentSeries.server }, "${parentSeries.title} · ${firstEp.title}", firstEp.thumb ?: firstEp.poster ?: parentSeries.backdrop)
                        },
                    )
                }
            }

            if (loadingEpisodes) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.Accent)
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(3),
                    horizontalArrangement = Arrangement.spacedBy(22.dp),
                    verticalArrangement = Arrangement.spacedBy(22.dp),
                    contentPadding = PaddingValues(bottom = 44.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    items(seasonEpisodes, key = { it.itemId }) { ep ->
                        val epNo = ep.episodeNumber?.let { "第 $it 集" }.orEmpty()
                        val epTitle = if (epNo.isNotBlank() && ep.title.isNotBlank()) "$epNo · ${ep.title}" else ep.title.ifBlank { epNo }
                        val mins = ep.durationMs?.let { if (it > 0) "${it / 60000} 分钟" else "" }.orEmpty()
                        val img = ep.thumb?.takeIf { it.isNotBlank() }
                            ?: ep.backdrop?.takeIf { it.isNotBlank() }
                            ?: ep.imageUrl
                            ?: parentSeries.backdrop
                        TvLandscapeCard(
                            title = epTitle,
                            subtitle = listOf(mins, ep.overview.take(36)).filter { it.isNotBlank() }.joinToString(" · "),
                            imageUrl = img,
                            onFocused = { onBackdropChanged(img) },
                            onClick = {
                                onPlayServerItem(
                                    ep.itemId,
                                    ep.server.ifBlank { parentSeries.server },
                                    "${parentSeries.title} · $epTitle",
                                    img,
                                )
                            },
                            width = 360.dp,
                        )
                    }
                }
            }
        }
        return
    }

    if (loading) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = TvPalette.Accent)
        }
        return
    }

    val title = detail?.title?.ifBlank { null } ?: mediaDetail?.title ?: "媒体详情"
    val year = detail?.year?.ifBlank { null } ?: mediaDetail?.year.orEmpty()
    val rating = detail?.rating?.takeIf { it > 0.0 } ?: mediaDetail?.voteAverage ?: 0.0
    val overview = detail?.overview?.ifBlank { null } ?: mediaDetail?.overview.orEmpty()
    val genres = detail?.genres?.ifEmpty { null } ?: mediaDetail?.genres.orEmpty()
    val posterUrl = detail?.poster ?: detail?.thumb ?: mediaDetail?.posterPath

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(top = 14.dp, bottom = 56.dp),
        verticalArrangement = Arrangement.spacedBy(28.dp),
    ) {
        // 顶部返回与 Hero 元数据区
        item(key = "detail_hero") {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 52.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    TvGlassPillButton(
                        text = "返回",
                        icon = Icons.AutoMirrored.Rounded.ArrowBack,
                        onClick = onBack,
                    )
                    if (!statusBanner.isNullOrBlank()) {
                        TvMetaPill(statusBanner!!, highlight = true)
                    }
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(32.dp),
                    verticalAlignment = Alignment.Bottom,
                ) {
                    if (!posterUrl.isNullOrBlank()) {
                        AsyncImage(
                            model = posterUrl,
                            contentDescription = title,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier
                                .width(184.dp)
                                .height(276.dp)
                                .clip(RoundedCornerShape(18.dp))
                                .border(1.dp, TvPalette.SpecularRim, RoundedCornerShape(18.dp)),
                        )
                    }

                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Text(
                            text = title,
                            color = Color.White,
                            fontSize = 36.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            if (year.isNotBlank()) TvMetaPill(year)
                            if (rating > 0.0) TvMetaPill("★ ${"%.1f".format(rating)}", highlight = true)
                            detail?.durationMs?.takeIf { it > 0 }?.let { TvMetaPill("${it / 60000} 分钟") }
                            genres.take(3).forEach { TvMetaPill(it) }
                        }
                        if (overview.isNotBlank()) {
                            Text(
                                text = overview,
                                color = TvPalette.TextSecondary,
                                fontSize = 14.5.sp,
                                lineHeight = 22.sp,
                                maxLines = 4,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.widthIn(max = 760.dp),
                            )
                        }
                        Spacer(Modifier.height(4.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            val srvDetail = detail
                            if (srvDetail != null) {
                                if (seasons.isNotEmpty()) {
                                    TvGlassPillButton(
                                        text = "浏览分季（${seasons.size} 季）",
                                        icon = Icons.Rounded.PlayArrow,
                                        primary = true,
                                        onClick = { selectedSeason = seasons.first() },
                                    )
                                } else if (boxsetItems.isNotEmpty()) {
                                    TvGlassPillButton(
                                        text = "播放首部影片",
                                        icon = Icons.Rounded.PlayArrow,
                                        primary = true,
                                        onClick = {
                                            val first = boxsetItems.first()
                                            onPlayServerItem(first.itemId, first.server.ifBlank { srvDetail.server }, first.title, first.poster ?: first.backdrop)
                                        },
                                    )
                                } else {
                                    TvGlassPillButton(
                                        text = "立即播放",
                                        icon = Icons.Rounded.PlayArrow,
                                        primary = true,
                                        onClick = {
                                            onPlayServerItem(srvDetail.itemId, srvDetail.server, srvDetail.title, srvDetail.backdrop ?: srvDetail.poster)
                                        },
                                    )
                                }

                                TvGlassPillButton(
                                    text = if (isFavorite) "已收藏" else "收藏",
                                    icon = if (isFavorite) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                                    onClick = {
                                        val next = !isFavorite
                                        isFavorite = next
                                        scope.launch {
                                            val ok = repository.setMediaServerFavorite(srvDetail.server, srvDetail.itemId, next)
                                            if (ok.isSuccess) {
                                                statusBanner = if (next) "已加入我的收藏" else "已取消收藏"
                                            } else {
                                                isFavorite = !next
                                            }
                                        }
                                    },
                                )
                            } else if (mediaDetail != null) {
                                val m = mediaDetail!!
                                TvGlassPillButton(
                                    text = if (isSubscribed) "取消订阅" else "添加订阅",
                                    icon = if (isSubscribed) Icons.Rounded.CheckCircle else Icons.Rounded.BookmarkAdd,
                                    primary = !isSubscribed,
                                    destructive = isSubscribed,
                                    onClick = {
                                        scope.launch {
                                            if (isSubscribed) {
                                                val (ok, msg) = repository.unsubscribeMediaWithMessage(m, m.season)
                                                if (ok) isSubscribed = false
                                                statusBanner = msg.ifBlank { if (ok) "已取消订阅" else "取消订阅失败" }
                                            } else {
                                                val draft = SubscribeItemDto(
                                                    name = m.title,
                                                    year = m.year,
                                                    type = m.type,
                                                    season = m.season,
                                                    poster = m.posterPath,
                                                    backdrop = m.backdropPath,
                                                    mediaSource = m.source,
                                                    mediaId = m.tmdbId?.toString() ?: m.doubanId ?: m.mediaId.orEmpty(),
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
            }
        }

        // 剧集分季（2:3 海报行，点击进入第二层单季分集页）
        if (seasons.isNotEmpty()) {
            item(key = "detail_seasons") {
                TvShelfSection(title = "分季（共 ${seasons.size} 季）") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp),
                        horizontalArrangement = Arrangement.spacedBy(20.dp),
                    ) {
                        items(seasons, key = { it.itemId }) { season ->
                            val sTitle = season.title.ifBlank { "第 ${season.seasonNumber ?: 1} 季" }
                            val epCount = season.childCount?.takeIf { it > 0 }?.let { "共 $it 集" }.orEmpty()
                            val img = season.poster?.takeIf { it.isNotBlank() } ?: season.imageUrl ?: detail?.poster
                            TvPosterCard(
                                title = sTitle,
                                subtitle = epCount,
                                imageUrl = img,
                                onFocused = { onBackdropChanged(season.backdrop?.takeIf { it.isNotBlank() } ?: detail?.backdrop ?: img) },
                                onClick = { selectedSeason = season },
                            )
                        }
                    }
                }
            }
        }

        // 合集影片（BoxSet）
        if (boxsetItems.isNotEmpty()) {
            item(key = "detail_boxset") {
                TvShelfSection(title = "合集影片（${boxsetItems.size}）") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp),
                        horizontalArrangement = Arrangement.spacedBy(20.dp),
                    ) {
                        items(boxsetItems, key = { it.itemId }) { child ->
                            val img = child.poster ?: child.imageUrl ?: child.backdrop
                            TvPosterCard(
                                title = child.title,
                                subtitle = child.year,
                                imageUrl = img,
                                onFocused = { onBackdropChanged(child.backdrop?.takeIf { it.isNotBlank() } ?: img) },
                                onClick = {
                                    onOpenServerItem(child.itemId, child.server.ifBlank { detail?.server.orEmpty() }, child.title, img)
                                },
                            )
                        }
                    }
                }
            }
        }

        // 演职人员
        val people = detail?.people.orEmpty().take(16)
        if (people.isNotEmpty()) {
            item(key = "detail_cast") {
                TvShelfSection(title = "演职人员") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(people, key = { "${it.id}_${it.name}" }) { person ->
                            Column(
                                modifier = Modifier.width(110.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(86.dp)
                                        .clip(CircleShape)
                                        .background(TvPalette.DeepSurface)
                                        .border(1.dp, TvPalette.SpecularRim, CircleShape),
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
                                        Text(person.name.take(1), color = TvPalette.TextSecondary, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                                    }
                                }
                                Text(
                                    text = person.name,
                                    color = TvPalette.TextPrimary,
                                    fontSize = 13.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (person.role.isNotBlank()) {
                                    Text(
                                        text = person.role,
                                        color = TvPalette.TextMuted,
                                        fontSize = 11.sp,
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
                        contentPadding = PaddingValues(horizontal = 52.dp),
                        horizontalArrangement = Arrangement.spacedBy(20.dp),
                    ) {
                        items(similarItems, key = { "sim_${it.serverItemId}_${it.tmdbId}_${it.title}" }) { item ->
                            TvPosterCard(
                                title = item.title,
                                subtitle = item.year.ifBlank { item.type },
                                imageUrl = item.posterPath ?: item.backdropPath,
                                badge = if (item.voteAverage > 0.0) "★ ${"%.1f".format(item.voteAverage)}" else "",
                                onFocused = { onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath) },
                                onClick = {
                                    val sid = item.serverItemId
                                    if (!sid.isNullOrBlank()) {
                                        onOpenServerItem(sid, item.serverName.orEmpty(), item.title, item.posterPath)
                                    } else {
                                        onOpenMedia(item)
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
