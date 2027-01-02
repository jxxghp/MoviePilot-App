package com.moviepilot.tv

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.LibraryMusic
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.MusicAlbumDto
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/**
 * Android TV 发现页（纯线上影视与音乐探索，彻底剥离媒体库内容）：
 * - 全屏无模糊高清 Hero 剧照 + 聚焦动态切换
 * - 本周趋势 / 热门电影 / 热门剧集 / 豆瓣热映 / 豆瓣 Top250 / 热门音乐（1:1 专辑方卡）
 */
@Composable
fun TvHomeScreen(
    repository: MoviePilotRepository,
    cache: TvSessionTabCache? = null,
    onBackdropChanged: (String?) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenMusicTab: () -> Unit,
) {
    val cached = remember(cache) { cache?.discover }
    var loading by remember(cache) { mutableStateOf(cached == null) }
    var trending by remember(cache) { mutableStateOf(cached?.trending.orEmpty()) }
    var movies by remember(cache) { mutableStateOf(cached?.movies.orEmpty()) }
    var tvs by remember(cache) { mutableStateOf(cached?.tvs.orEmpty()) }
    var doubanShowing by remember(cache) { mutableStateOf(cached?.doubanShowing.orEmpty()) }
    var doubanTop250 by remember(cache) { mutableStateOf(cached?.doubanTop250.orEmpty()) }
    var hotMusic by remember(cache) { mutableStateOf(cached?.hotMusic.orEmpty()) }
    val heroMediaState = remember(cache) { mutableStateOf(cached?.heroMedia) }
    var retryNonce by remember { mutableIntStateOf(0) }

    LaunchedEffect(repository, cache, retryNonce) {
        val existing = cache?.discover
        if (existing != null) {
            val bg = existing.heroMedia?.backdropPath?.takeIf { it.isNotBlank() }
                ?: existing.heroMedia?.posterPath?.takeIf { it.isNotBlank() }
            onBackdropChanged(bg)
            loading = false
            return@LaunchedEffect
        }
        loading = true
        val (trList, mvList, tvList, showList, topList, musicList) = coroutineScope {
            val trDef = async { runCatching { repository.fetchDiscoverTrending(1) }.getOrDefault(emptyList()) }
            val mvDef = async { runCatching { repository.fetchExplore("tmdb_movies", 1) }.getOrDefault(emptyList()) }
            val tvDef = async { runCatching { repository.fetchExplore("tmdb_tvs", 1) }.getOrDefault(emptyList()) }
            val showDef = async { runCatching { repository.fetchDoubanShowing(1) }.getOrDefault(emptyList()) }
            val topDef = async { runCatching { repository.fetchDoubanTop250(1) }.getOrDefault(emptyList()) }
            val muDef = async { runCatching { repository.fetchMusicFeed("douban", 1) }.getOrDefault(emptyList()) }
            TvDiscoverFetchBundle(
                trending = trDef.await(),
                movies = mvDef.await(),
                tvs = tvDef.await(),
                doubanShowing = showDef.await(),
                doubanTop250 = topDef.await(),
                hotMusic = muDef.await(),
            )
        }
        val firstHero = trList.firstOrNull() ?: mvList.firstOrNull() ?: tvList.firstOrNull() ?: showList.firstOrNull()
        trending = trList
        movies = mvList
        tvs = tvList
        doubanShowing = showList
        doubanTop250 = topList
        hotMusic = musicList
        heroMediaState.value = firstHero
        cache?.discover = TvDiscoverCacheSnapshot(
            trending = trList,
            movies = mvList,
            tvs = tvList,
            doubanShowing = showList,
            doubanTop250 = topList,
            hotMusic = musicList,
            heroMedia = firstHero,
        )
        onBackdropChanged(firstHero?.backdropPath?.takeIf { it.isNotBlank() } ?: firstHero?.posterPath)
        loading = false
    }

    if (loading) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = TvPalette.PrimaryFill)
        }
        return
    }

    val isEmptyAll = trending.isEmpty() && movies.isEmpty() && tvs.isEmpty() &&
        doubanShowing.isEmpty() && doubanTop250.isEmpty() && hotMusic.isEmpty()
    if (isEmptyAll) {
        val retryFocus = remember { FocusRequester() }
        LaunchedEffect(Unit) {
            androidx.compose.runtime.withFrameNanos { }
            runCatching { retryFocus.requestFocus() }
        }
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Text("当前未能加载发现榜单，请稍后重试", color = TvPalette.TextSecondary, fontSize = 15.sp)
                TvGlassPillButton(
                    text = moviePilotText("重试"),
                    icon = Icons.Rounded.Refresh,
                    primary = true,
                    modifier = Modifier.focusRequester(retryFocus),
                    onClick = {
                        cache?.discover = null
                        retryNonce++
                    },
                )
            }
        }
        return
    }

    val discoverListState = rememberLazyListState()
    var heroActionsFocused by remember { mutableStateOf(false) }
    LaunchedEffect(heroActionsFocused) {
        if (heroActionsFocused) {
            androidx.compose.runtime.withFrameNanos { }
            if (discoverListState.firstVisibleItemIndex > 0 || discoverListState.firstVisibleItemScrollOffset > 0) {
                discoverListState.animateScrollToItem(0)
            }
        }
    }

    @OptIn(ExperimentalFoundationApi::class)
    val heroBringIntoViewSpec = rememberHeroAwareBringIntoViewSpec { heroActionsFocused }

    @OptIn(ExperimentalFoundationApi::class)
    CompositionLocalProvider(LocalBringIntoViewSpec provides heroBringIntoViewSpec) {
    LazyColumn(
        state = discoverListState,
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(top = 18.dp, bottom = 56.dp),
        verticalArrangement = Arrangement.spacedBy(22.dp),
    ) {
        item(key = "tv_discover_hero") {
            val hero = heroMediaState.value ?: return@item
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 52.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (hero.type.isNotBlank()) {
                        Text(hero.type, color = TvPalette.TextSecondary, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                    }
                    if (hero.year.isNotBlank()) {
                        Text("·", color = TvPalette.TextMuted, fontSize = 13.5.sp)
                        Text(hero.year, color = TvPalette.TextSecondary, fontSize = 13.5.sp)
                    }
                    if (hero.voteAverage > 0.0) {
                        Text("·", color = TvPalette.TextMuted, fontSize = 13.5.sp)
                        Text(
                            "★ ${"%.1f".format(hero.voteAverage)}",
                            color = TvPalette.AccentGold,
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }

                Text(
                    text = hero.title,
                    color = Color.White,
                    fontSize = 42.sp,
                    lineHeight = 50.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.widthIn(max = 680.dp),
                )

                if (hero.overview.isNotBlank() && hero.overview != hero.year) {
                    Text(
                        text = hero.overview,
                        color = TvPalette.TextSecondary,
                        fontSize = 14.sp,
                        lineHeight = 20.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.widthIn(max = 580.dp),
                    )
                }

                Spacer(Modifier.height(4.dp))

                Row(
                    modifier = Modifier.onFocusChanged { heroActionsFocused = it.hasFocus },
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    TvGlassPillButton(
                        text = "查看详情与订阅",
                        icon = Icons.Rounded.AutoAwesome,
                        primary = true,
                        onClick = { onOpenMedia(hero) },
                    )
                }
            }
        }

        if (trending.isNotEmpty()) {
            item(key = "discover_trending") {
                TvDiscoverPosterShelf(
                    title = "本周趋势",
                    trailing = "TMDB 热度榜",
                    items = trending,
                    keyPrefix = "trend",
                    onFocusCard = { item ->
                        heroMediaState.value = item
                        onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath)
                    },
                    onOpenMedia = onOpenMedia,
                )
            }
        }

        if (movies.isNotEmpty()) {
            item(key = "discover_movies") {
                TvDiscoverPosterShelf(
                    title = "热门电影",
                    trailing = "${movies.size} 部",
                    items = movies,
                    keyPrefix = "movie",
                    onFocusCard = { item ->
                        heroMediaState.value = item
                        onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath)
                    },
                    onOpenMedia = onOpenMedia,
                )
            }
        }

        if (tvs.isNotEmpty()) {
            item(key = "discover_tvs") {
                TvDiscoverPosterShelf(
                    title = "热门剧集",
                    trailing = "${tvs.size} 部",
                    items = tvs,
                    keyPrefix = "tv",
                    onFocusCard = { item ->
                        heroMediaState.value = item
                        onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath)
                    },
                    onOpenMedia = onOpenMedia,
                )
            }
        }

        if (doubanShowing.isNotEmpty()) {
            item(key = "discover_douban_showing") {
                TvDiscoverPosterShelf(
                    title = "豆瓣热映",
                    trailing = "正在热映",
                    items = doubanShowing,
                    keyPrefix = "dbshow",
                    onFocusCard = { item ->
                        heroMediaState.value = item
                        onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath)
                    },
                    onOpenMedia = onOpenMedia,
                )
            }
        }

        if (doubanTop250.isNotEmpty()) {
            item(key = "discover_douban_top250") {
                TvDiscoverPosterShelf(
                    title = "豆瓣 Top250",
                    trailing = "高分经典",
                    items = doubanTop250,
                    keyPrefix = "dbtop",
                    onFocusCard = { item ->
                        heroMediaState.value = item
                        onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath)
                    },
                    onOpenMedia = onOpenMedia,
                )
            }
        }

        if (hotMusic.isNotEmpty()) {
            item(key = "discover_hot_music") {
                TvShelfSection(title = "热门音乐", trailing = "豆瓣新碟") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(hotMusic.take(16), key = { "mu_${it.id}_${it.title}" }) { album ->
                            val sub = listOf(album.artist, album.year).filter { it.isNotBlank() }.joinToString(" · ")
                            TvPosterCard(
                                title = album.title,
                                subtitle = sub,
                                imageUrl = album.coverUrl,
                                width = 154.dp,
                                aspectRatio = 1f,
                                placeholderIcon = Icons.Rounded.MusicNote,
                                onFocused = { onBackdropChanged(album.coverUrl) },
                                onClick = onOpenMusicTab,
                            )
                        }
                        item(key = "discover_music_more") {
                            TvMoreActionCard(
                                title = "音乐厅",
                                subtitle = "查看全部榜单",
                                icon = Icons.Rounded.LibraryMusic,
                                width = 148.dp,
                                height = 154.dp,
                                onClick = onOpenMusicTab,
                            )
                        }
                    }
                }
            }
        }
    }
    }
}

private data class TvDiscoverFetchBundle(
    val trending: List<MediaCardItem>,
    val movies: List<MediaCardItem>,
    val tvs: List<MediaCardItem>,
    val doubanShowing: List<MediaCardItem>,
    val doubanTop250: List<MediaCardItem>,
    val hotMusic: List<MusicAlbumDto>,
)

@Composable
private fun TvDiscoverPosterShelf(
    title: String,
    trailing: String,
    items: List<MediaCardItem>,
    keyPrefix: String,
    onFocusCard: (MediaCardItem) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
) {
    TvShelfSection(title = title, trailing = trailing) {
        LazyRow(
            contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            items(items, key = { "${keyPrefix}_${it.resolvedId}_${it.title}_${it.year}" }) { item ->
                TvPosterCard(
                    title = item.title,
                    subtitle = item.year.ifBlank { item.type },
                    imageUrl = item.posterPath ?: item.backdropPath,
                    badge = if (item.voteAverage > 0.0) "★ ${"%.1f".format(item.voteAverage)}" else "",
                    width = 152.dp,
                    onFocused = { onFocusCard(item) },
                    onClick = { onOpenMedia(item) },
                )
            }
        }
    }
}

@Composable
internal fun TvShelfSection(
    title: String,
    trailing: String = "",
    content: @Composable () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 52.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.Bottom,
        ) {
            Text(
                text = title,
                color = TvPalette.TextPrimary,
                fontSize = 18.5.sp,
                fontWeight = FontWeight.Bold,
            )
            if (trailing.isNotBlank()) {
                Text(
                    text = trailing,
                    color = TvPalette.TextMuted,
                    fontSize = 12.sp,
                )
            }
        }
        content()
    }
}

@Composable
internal fun TvMetaPill(
    text: String,
    highlight: Boolean = false,
) {
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .background(if (highlight) Color(0x30F6C358) else Color(0x20FFFFFF))
            .padding(horizontal = 10.dp, vertical = 4.dp),
    ) {
        Text(
            text = text,
            color = if (highlight) TvPalette.AccentGold else TvPalette.TextPrimary,
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
        )
    }
}
