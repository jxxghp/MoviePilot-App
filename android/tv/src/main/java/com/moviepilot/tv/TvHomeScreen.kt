package com.moviepilot.tv

import androidx.compose.foundation.background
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
 * Android TV 影院首页（严格对标 Apple TV 02-home）：
 * - 全屏无模糊高清 Hero 剧照自由呼吸，左侧文字自然羽化浮现
 * - 极简点分元数据 + 莹白主按钮 + 轻盈 16:9 继续观看与 2:3 无边框海报货架
 */
@Composable
fun TvHomeScreen(
    repository: MoviePilotRepository,
    cache: TvSessionTabCache? = null,
    onBackdropChanged: (String?) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    onQuickPlayServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    onOpenSubscriptionAction: (SubscribeItemDto) -> Unit,
) {
    val cached = remember(cache) { cache?.home }
    var loading by remember(cache) { mutableStateOf(cached == null) }
    var continueWatching by remember(cache) { mutableStateOf(cached?.continueWatching.orEmpty()) }
    var latestItems by remember(cache) { mutableStateOf(cached?.latestItems.orEmpty()) }
    var favoriteItems by remember(cache) { mutableStateOf(cached?.favoriteItems.orEmpty()) }
    var subscriptions by remember(cache) { mutableStateOf(cached?.subscriptions.orEmpty()) }
    var heroMedia by remember(cache) { mutableStateOf(cached?.heroMedia) }

    LaunchedEffect(repository, cache) {
        val existing = cache?.home
        if (existing != null) {
            val existingBg = existing.heroMedia?.backdropPath?.takeIf { it.isNotBlank() }
                ?: existing.heroMedia?.posterPath?.takeIf { it.isNotBlank() }
                ?: existing.continueWatching.firstOrNull()?.image
            onBackdropChanged(existingBg)
            loading = false
            return@LaunchedEffect
        }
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
        cache?.home = TvHomeCacheSnapshot(
            continueWatching = cwList,
            latestItems = latestList,
            favoriteItems = favList,
            subscriptions = subList,
            heroMedia = firstHero,
        )
        val initialBg = firstHero?.backdropPath?.takeIf { it.isNotBlank() }
            ?: firstHero?.posterPath?.takeIf { it.isNotBlank() }
            ?: cwList.firstOrNull()?.image
        onBackdropChanged(initialBg)
        loading = false
    }

    if (loading) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = TvPalette.PrimaryFill)
        }
        return
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(top = 20.dp, bottom = 56.dp),
        verticalArrangement = Arrangement.spacedBy(22.dp),
    ) {
        // 顶部沉浸 Hero 焦点展区（留足上部呼吸空间让高清剧照尽情展现）
        val hero = heroMedia
        if (hero != null) {
            item(key = "tv_hero") {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 52.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    // 极简点分元数据（对标 Apple TV：电视剧 · ● 已入库 · 2024）
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (hero.type.isNotBlank()) {
                            Text(hero.type, color = TvPalette.TextSecondary, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                        }
                        if (!hero.serverName.isNullOrBlank()) {
                            Text("·", color = TvPalette.TextMuted, fontSize = 13.5.sp)
                            Box(modifier = Modifier.size(6.dp).clip(CircleShape).background(TvPalette.Success))
                            Text("已入库", color = TvPalette.TextPrimary, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                        }
                        if (hero.year.isNotBlank()) {
                            Text("·", color = TvPalette.TextMuted, fontSize = 13.5.sp)
                            Text(hero.year, color = TvPalette.TextSecondary, fontSize = 13.5.sp)
                        }
                        if (hero.voteAverage > 0.0) {
                            Text("·", color = TvPalette.TextMuted, fontSize = 13.5.sp)
                            Text("★ ${"%.1f".format(hero.voteAverage)}", color = TvPalette.AccentGold, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }

                    Text(
                        text = hero.title,
                        color = Color.White,
                        fontSize = 42.sp,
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

                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        val srvItemId = hero.serverItemId
                        val srvName = hero.serverName.orEmpty()
                        TvGlassPillButton(
                            text = "查看详情",
                            icon = Icons.Rounded.Info,
                            primary = true,
                            onClick = {
                                if (!srvItemId.isNullOrBlank()) {
                                    onOpenServerItem(srvItemId, srvName, hero.title, hero.posterPath)
                                } else {
                                    onOpenMedia(hero)
                                }
                            },
                        )
                        val heroPlayable = !srvItemId.isNullOrBlank() &&
                            hero.type != "电视剧" &&
                            !hero.type.equals("series", ignoreCase = true) &&
                            !hero.type.equals("boxset", ignoreCase = true)
                        if (heroPlayable) {
                            TvGlassPillButton(
                                text = "立即播放",
                                icon = Icons.Rounded.PlayArrow,
                                onClick = {
                                    onQuickPlayServerItem(srvItemId!!, srvName, hero.title, hero.posterPath ?: hero.backdropPath)
                                },
                            )
                        }
                    }
                }
            }
        }

        // 1. 继续观看
        if (continueWatching.isNotEmpty()) {
            item(key = "shelf_continue") {
                TvShelfSection(title = "继续观看", trailing = "按播放进度同步") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(continueWatching, key = { "${it.server}_${it.id}" }) { cw ->
                            TvLandscapeCard(
                                title = cw.title,
                                subtitle = cw.subtitle.ifBlank { if (cw.server == "MoviePilot Local") "本地" else cw.server },
                                imageUrl = cw.image,
                                badge = if (cw.percent in 1..99) "看到 ${cw.percent}%" else "",
                                progressFraction = if (cw.percent > 0) cw.percent / 100f else null,
                                width = 232.dp,
                                onFocused = { onBackdropChanged(cw.image) },
                                onClick = { onOpenServerItem(cw.id, cw.server, cw.title, cw.image) },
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
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(latestItems, key = { "${it.serverItemId}_${it.title}_${it.year}" }) { item ->
                            TvPosterCard(
                                title = item.title,
                                subtitle = item.year.ifBlank { item.type },
                                imageUrl = item.posterPath ?: item.backdropPath,
                                badge = if (item.voteAverage > 0.0) "★ ${"%.1f".format(item.voteAverage)}" else "",
                                width = 152.dp,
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
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(favoriteItems, key = { "fav_${it.serverItemId}_${it.title}" }) { item ->
                            TvPosterCard(
                                title = item.title,
                                subtitle = item.year.ifBlank { item.type },
                                imageUrl = item.posterPath ?: item.backdropPath,
                                width = 152.dp,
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

        // 4. 正在追剧
        if (subscriptions.isNotEmpty()) {
            item(key = "shelf_subscriptions") {
                TvShelfSection(title = "正在追剧") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(subscriptions.take(18), key = { "sub_${it.id}" }) { sub ->
                            val frac = if (sub.totalEpisode > 0) {
                                (sub.totalEpisode - sub.lackEpisode).coerceAtLeast(0).toFloat() / sub.totalEpisode
                            } else null
                            TvPosterCard(
                                title = sub.name,
                                subtitle = listOfNotNull(
                                    sub.year.takeIf { it.isNotBlank() },
                                    sub.season?.let { "第 $it 季" },
                                ).joinToString(" · "),
                                imageUrl = sub.poster ?: sub.backdrop,
                                badge = if (sub.vote > 0.0) "★ ${"%.1f".format(sub.vote)}" else "",
                                bottomProgressFraction = frac,
                                width = 152.dp,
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
