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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.rustbridge.ContinueWatchingItem
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SubscribeItemDto
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/**
 * Android TV 影院首页（对标 Apple TV TVHomeView）：
 * - 100% 全出血实时羽化 Hero 焦点海报氛围背景
 * - 继续观看（16:9 剧照 + 进度条）、最近入库、我的收藏、正在追剧
 * - 所有卡片保持无按钮极简风格，随遥控器焦点丝滑切换全屏氛围背景
 */
@Composable
fun TvHomeScreen(
    repository: MoviePilotRepository,
    onBackdropChanged: (String?) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    onQuickPlayServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    onOpenSubscriptionAction: (SubscribeItemDto) -> Unit,
) {
    var loading by remember { mutableStateOf(true) }
    var continueWatching by remember { mutableStateOf<List<ContinueWatchingItem>>(emptyList()) }
    var latestItems by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var favoriteItems by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var subscriptions by remember { mutableStateOf<List<SubscribeItemDto>>(emptyList()) }
    var heroMedia by remember { mutableStateOf<MediaCardItem?>(null) }

    LaunchedEffect(repository) {
        loading = true
        val (cw, latest, favs, subs) = coroutineScope {
            val cwDef = async { runCatching { repository.fetchContinueWatching() }.getOrDefault(emptyList()) }
            val latestDef = async { runCatching { repository.fetchMediaServerLatest() }.getOrDefault(emptyList()) }
            val favDef = async { runCatching { repository.fetchMediaServerFavorites(count = 20, page = 1) }.getOrDefault(emptyList()) }
            val subDef = async { runCatching { repository.fetchSubscriptions(forceRefresh = false) }.getOrDefault(emptyList()) }
            listOf(cwDef.await(), latestDef.await(), favDef.await(), subDef.await())
        }
        @Suppress("UNCHECKED_CAST")
        val cwList = cw as List<ContinueWatchingItem>
        @Suppress("UNCHECKED_CAST")
        val latestList = latest as List<MediaCardItem>
        @Suppress("UNCHECKED_CAST")
        val favList = favs as List<MediaCardItem>
        @Suppress("UNCHECKED_CAST")
        val subList = subs as List<SubscribeItemDto>
        val firstHero = latestList.firstOrNull() ?: favList.firstOrNull()
        heroMedia = firstHero
        continueWatching = cwList
        latestItems = latestList
        favoriteItems = favList
        subscriptions = subList
        val initialBg = firstHero?.backdropPath?.takeIf { it.isNotBlank() }
            ?: firstHero?.posterPath?.takeIf { it.isNotBlank() }
            ?: cwList.firstOrNull()?.image
        onBackdropChanged(initialBg)
        loading = false
    }

    if (loading) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = TvPalette.Accent)
        }
        return
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(top = 18.dp, bottom = 52.dp),
        verticalArrangement = Arrangement.spacedBy(28.dp),
    ) {
        // 顶部沉浸 Hero 焦点展区
        val hero = heroMedia
        if (hero != null) {
            item(key = "tv_hero") {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 52.dp, vertical = 14.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (hero.type.isNotBlank()) {
                            TvMetaPill(hero.type)
                        }
                        if (hero.year.isNotBlank()) {
                            TvMetaPill(hero.year)
                        }
                        if (hero.voteAverage > 0.0) {
                            TvMetaPill("★ ${"%.1f".format(hero.voteAverage)}", highlight = true)
                        }
                        if (!hero.serverName.isNullOrBlank()) {
                            TvMetaPill(hero.serverName!!)
                        }
                    }
                    Text(
                        text = hero.title,
                        color = Color.White,
                        fontSize = 38.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.widthIn(max = 720.dp),
                    )
                    if (hero.overview.isNotBlank()) {
                        Text(
                            text = hero.overview,
                            color = TvPalette.TextSecondary,
                            fontSize = 14.5.sp,
                            lineHeight = 21.sp,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.widthIn(max = 660.dp),
                        )
                    }
                    Spacer(Modifier.height(4.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        val srvItemId = hero.serverItemId
                        val srvName = hero.serverName.orEmpty()
                        if (!srvItemId.isNullOrBlank()) {
                            TvGlassPillButton(
                                text = "立即播放",
                                icon = Icons.Rounded.PlayArrow,
                                primary = true,
                                onClick = {
                                    onQuickPlayServerItem(srvItemId, srvName, hero.title, hero.posterPath ?: hero.backdropPath)
                                },
                            )
                        }
                        TvGlassPillButton(
                            text = "查看详情",
                            icon = Icons.Rounded.Info,
                            onClick = {
                                if (!srvItemId.isNullOrBlank()) {
                                    onOpenServerItem(srvItemId, srvName, hero.title, hero.posterPath)
                                } else {
                                    onOpenMedia(hero)
                                }
                            },
                        )
                    }
                }
            }
        }

        // 1. 继续观看
        if (continueWatching.isNotEmpty()) {
            item(key = "shelf_continue") {
                TvShelfSection(title = "继续观看") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp),
                        horizontalArrangement = Arrangement.spacedBy(20.dp),
                    ) {
                        items(continueWatching, key = { "${it.server}_${it.id}" }) { cw ->
                            TvLandscapeCard(
                                title = cw.title,
                                subtitle = cw.subtitle.ifBlank { cw.server },
                                imageUrl = cw.image,
                                badge = if (cw.percent in 1..99) "${cw.percent}%" else "",
                                progressFraction = if (cw.percent > 0) cw.percent / 100f else null,
                                onFocused = { onBackdropChanged(cw.image) },
                                onClick = {
                                    onOpenServerItem(cw.id, cw.server, cw.title, cw.image)
                                },
                            )
                        }
                    }
                }
            }
        }

        // 2. 最近入库
        if (latestItems.isNotEmpty()) {
            item(key = "shelf_latest") {
                TvShelfSection(title = "最近入库") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp),
                        horizontalArrangement = Arrangement.spacedBy(20.dp),
                    ) {
                        items(latestItems, key = { "${it.serverItemId}_${it.title}_${it.year}" }) { item ->
                            TvPosterCard(
                                title = item.title,
                                subtitle = listOf(item.year, item.serverName.orEmpty()).filter { it.isNotBlank() }.joinToString(" · "),
                                imageUrl = item.posterPath ?: item.backdropPath,
                                badge = if (item.voteAverage > 0.0) "★ ${"%.1f".format(item.voteAverage)}" else "",
                                onFocused = {
                                    heroMedia = item
                                    onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath)
                                },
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

        // 3. 我的收藏
        if (favoriteItems.isNotEmpty()) {
            item(key = "shelf_favorites") {
                TvShelfSection(title = "我的收藏") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp),
                        horizontalArrangement = Arrangement.spacedBy(20.dp),
                    ) {
                        items(favoriteItems, key = { "fav_${it.serverItemId}_${it.title}" }) { item ->
                            TvPosterCard(
                                title = item.title,
                                subtitle = item.year.ifBlank { item.type },
                                imageUrl = item.posterPath ?: item.backdropPath,
                                onFocused = {
                                    heroMedia = item
                                    onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath)
                                },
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

        // 4. 正在追剧（精简卡片，点击弹出遥控器操作菜单）
        if (subscriptions.isNotEmpty()) {
            item(key = "shelf_subscriptions") {
                TvShelfSection(title = "正在追剧") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp),
                        horizontalArrangement = Arrangement.spacedBy(20.dp),
                    ) {
                        items(subscriptions.take(18), key = { "sub_${it.id}" }) { sub ->
                            val badge = if (sub.totalEpisode > 0) {
                                val done = (sub.totalEpisode - sub.lackEpisode).coerceAtLeast(0)
                                "$done/${sub.totalEpisode}"
                            } else sub.type
                            TvPosterCard(
                                title = sub.name,
                                subtitle = listOfNotNull(
                                    sub.season?.let { "第 $it 季" },
                                    sub.year.takeIf { it.isNotBlank() },
                                ).joinToString(" · "),
                                imageUrl = sub.poster ?: sub.backdrop,
                                badge = badge,
                                onFocused = { onBackdropChanged(sub.backdrop?.takeIf { it.isNotBlank() } ?: sub.poster) },
                                onClick = { onOpenSubscriptionAction(sub) },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun TvShelfSection(
    title: String,
    content: @Composable () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text(
            text = title,
            color = TvPalette.TextPrimary,
            fontSize = 20.sp,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(horizontal = 52.dp),
        )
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
            .background(if (highlight) Color(0x33F6C358) else Color(0x28FFFFFF))
            .border(0.8.dp, if (highlight) Color(0x66F6C358) else Color(0x30FFFFFF), CircleShape)
            .padding(horizontal = 11.dp, vertical = 4.dp),
    ) {
        Text(
            text = text,
            color = if (highlight) TvPalette.AccentGold else TvPalette.TextPrimary,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
        )
    }
}
