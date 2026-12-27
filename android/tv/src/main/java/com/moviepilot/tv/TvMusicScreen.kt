package com.moviepilot.tv

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.MusicAlbumDto
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/**
 * Android TV 客厅音乐中心（严格对标 Apple TV 09-music）：
 * 一体化玻璃分段胶囊 + 舒展 5 列无边框 1:1 方形专辑封面墙，点击即刻唤起全屏音乐与 LRC 同步歌词播放界面。
 */
@Composable
fun TvMusicScreen(
    repository: MoviePilotRepository,
    onBackdropChanged: (String?) -> Unit,
    onPlayAudioTrack: (MediaPlaybackRequest) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var mode by remember { mutableStateOf("discover") } // discover | library
    var libraryItems by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var discoverAlbums by remember { mutableStateOf<List<MusicAlbumDto>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var statusTip by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(repository) {
        loading = true
        coroutineScope {
            val libDef = async {
                val libs = runCatching { repository.fetchMediaServerLibraries() }.getOrDefault(emptyList())
                    .filter { it.type.equals("music", ignoreCase = true) || it.type == "音乐" }
                val firstLib = libs.firstOrNull()
                if (firstLib != null) {
                    runCatching {
                        repository.fetchMediaServerBrowse(
                            server = firstLib.server,
                            libraryId = firstLib.id,
                            itemType = "Audio", limit = 48,
                        ).items
                    }.getOrDefault(emptyList())
                } else emptyList()
            }
            val discDef = async { runCatching { repository.fetchMusicFeed("douban", 1) }.getOrDefault(emptyList()) }
            libraryItems = libDef.await()
            discoverAlbums = discDef.await()
        }
        mode = if (libraryItems.isNotEmpty()) "library" else "discover"
        val firstBg = if (mode == "library") libraryItems.firstOrNull()?.poster else discoverAlbums.firstOrNull()?.coverUrl
        onBackdropChanged(firstBg)
        loading = false
    }

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier.padding(horizontal = 48.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            TvSegmentedBar(
                items = listOf("discover", "library"),
                selected = mode,
                labelOf = { if (it == "discover") "豆瓣音乐" else "媒体库音乐" },
                onSelect = { mode = it },
            )
            if (!statusTip.isNullOrBlank()) {
                TvMetaPill(statusTip!!, highlight = true)
            }
        }

        if (loading) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = TvPalette.PrimaryFill)
            }
            return
        }

        if (mode == "library") {
            if (libraryItems.isEmpty()) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("暂未发现已入库的音乐媒体库，可切换「豆瓣音乐」浏览。", color = TvPalette.TextSecondary, fontSize = 15.sp)
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(5),
                    contentPadding = PaddingValues(horizontal = 48.dp, vertical = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(20.dp),
                    verticalArrangement = Arrangement.spacedBy(24.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    items(libraryItems, key = { "${it.server}_${it.itemId}" }) { item ->
                        val cover = item.poster ?: item.imageUrl ?: item.thumb
                        TvPosterCard(
                            title = item.title,
                            subtitle = item.subtitle.ifBlank { item.year },
                            imageUrl = cover,
                            aspectRatio = 1f,
                            onFocused = { onBackdropChanged(cover) },
                            onClick = {
                                val queue = libraryItems.map { it.tvQueueItem(item.server, audio = true) }
                                val index = libraryItems.indexOf(item)
                                onPlayAudioTrack(queue[index].copy(queue = queue, queueIndex = index))
                            },
                        )
                    }
                }
            }
        } else {
            if (discoverAlbums.isEmpty()) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("暂无音乐推荐专辑", color = TvPalette.TextSecondary, fontSize = 15.sp)
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(5),
                    contentPadding = PaddingValues(horizontal = 48.dp, vertical = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(20.dp),
                    verticalArrangement = Arrangement.spacedBy(24.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    items(discoverAlbums, key = { it.lookupAlbumId.ifBlank { "${it.title}_${it.artist}" } }) { album ->
                        TvPosterCard(
                            title = album.title,
                            subtitle = album.artist.ifBlank { album.year },
                            imageUrl = album.coverUrl,
                            aspectRatio = 1f,
                            onFocused = { onBackdropChanged(album.coverUrl) },
                            onClick = {
                                scope.launch {
                                    statusTip = "正在匹配《${album.title}》可播音源…"
                                    // 推荐卡只提供专辑身份。先匹配媒体库同名同歌手专辑，再以真实单曲 ID 起播。
                                    val tracks = runCatching {
                                        val clients = repository.fetchMediaServerClients()
                                        for (client in clients) {
                                            val match = repository.fetchMediaServerBrowse(
                                                server = client.name, keyword = album.title, itemType = "MusicAlbum",
                                            ).items.firstOrNull { it.matchesTvAlbum(album) } ?: continue
                                            val songs = repository.fetchMediaServerBrowse(
                                                server = client.name, parentId = match.itemId, itemType = "Audio",
                                                sortBy = "name", sortOrder = "asc", limit = 100,
                                            ).items
                                            if (songs.isNotEmpty()) return@runCatching songs
                                        }
                                        emptyList()
                                    }.getOrDefault(emptyList())
                                    val queue = tracks.filter { it.type.equals("Audio", true) }.map { track ->
                                        track.tvQueueItem(track.server, audio = true).copy(
                                            albumTitle = album.title, artworkUrl = track.poster ?: album.coverUrl,
                                        )
                                    }
                                    statusTip = if (queue.isEmpty()) "没有可播放的曲目" else null
                                    queue.firstOrNull()?.let { onPlayAudioTrack(it.copy(queue = queue)) }
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}
