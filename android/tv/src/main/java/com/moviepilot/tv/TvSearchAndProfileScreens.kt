package com.moviepilot.tv

import androidx.compose.foundation.Image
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
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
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
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import kotlinx.coroutines.launch

/**
 * Android TV 遥控器搜索页（对标 Apple TV TVSearchView）：
 * 顶部聚合搜索框 + 快捷热词胶囊 + 6 列海报墙结果（支持直达播放或详情页一键添加订阅）。
 */
@Composable
fun TvSearchScreen(
    repository: MoviePilotRepository,
    initialQuery: String = "",
    onBackdropChanged: (String?) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf(initialQuery) }
    var results by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var searchedOnce by remember { mutableStateOf(false) }

    fun triggerSearch(keyword: String) {
        val clean = keyword.trim()
        if (clean.isEmpty()) return
        query = clean
        searching = true
        searchedOnce = true
        scope.launch {
            results = runCatching { repository.searchMedia(keyword = clean) }.getOrDefault(emptyList())
            val first = results.firstOrNull()
            onBackdropChanged(first?.backdropPath?.takeIf { it.isNotBlank() } ?: first?.posterPath)
            searching = false
        }
    }

    LaunchedEffect(initialQuery) {
        if (initialQuery.isNotBlank()) {
            triggerSearch(initialQuery)
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 52.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                placeholder = { Text("输入片名、剧集名或演员关键字…", color = TvPalette.TextMuted) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { triggerSearch(query) }),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedTextColor = Color.White,
                    unfocusedTextColor = TvPalette.TextPrimary,
                    focusedBorderColor = TvPalette.PrimaryFill,
                    unfocusedBorderColor = TvPalette.Hairline,
                    focusedContainerColor = TvPalette.GlassSurface,
                    unfocusedContainerColor = TvPalette.GlassCapsule,
                ),
                shape = RoundedCornerShape(16.dp),
                modifier = Modifier.weight(1f),
            )
            TvGlassPillButton(
                text = if (searching) "搜索中…" else "搜索",
                icon = Icons.Rounded.Search,
                primary = true,
                enabled = !searching && query.isNotBlank(),
                onClick = { triggerSearch(query) },
            )
        }

        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            listOf("科幻", "悬疑", "动画", "纪录片", "高分电影", "热门剧集").forEach { chip ->
                TvGlassPillButton(
                    text = chip,
                    selected = query == chip,
                    onClick = { triggerSearch(chip) },
                )
            }
        }

        when {
            searching -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.PrimaryFill)
                }
            }
            results.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(
                        text = if (searchedOnce) "未找到与「$query」相关的影视内容" else "使用上方搜索框或快捷标签查找想看的影片或添加订阅",
                        color = TvPalette.TextSecondary,
                        fontSize = 15.sp,
                    )
                }
            }
            else -> {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(6),
                    contentPadding = PaddingValues(vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(20.dp),
                    verticalArrangement = Arrangement.spacedBy(24.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    items(results, key = { "${it.source}_${it.tmdbId}_${it.doubanId}_${it.title}_${it.year}" }) { item ->
                        TvPosterCard(
                            title = item.title,
                            subtitle = listOf(item.type, item.year).filter { it.isNotBlank() }.joinToString(" · "),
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

/** Android TV 账号与精简设置页（对标 Apple TV TVProfileView / TVSettingsView，不含后台管理项）。 */
@Composable
fun TvProfileSettingsScreen(
    auth: SessionState.Authenticated,
    onBack: () -> Unit,
    onSwitchAccount: () -> Unit,
    onSignOut: () -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 56.dp, vertical = 28.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            TvGlassPillButton(
                text = "返回",
                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                onClick = onBack,
            )
            Text(
                text = "成员与电视设置",
                color = Color.White,
                fontSize = 28.sp,
                fontWeight = FontWeight.Bold,
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(28.dp),
        ) {
            TvGlassPanel(
                modifier = Modifier.weight(1f),
                contentPadding = PaddingValues(28.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        Image(
                            painter = painterResource(id = R.drawable.brandmark),
                            contentDescription = "MoviePilot",
                            modifier = Modifier
                                .size(54.dp)
                                .clip(RoundedCornerShape(14.dp)),
                        )
                        Column {
                            Text(
                                text = auth.identity.name,
                                color = Color.White,
                                fontSize = 22.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            Text(
                                text = auth.serverUrl,
                                color = TvPalette.TextSecondary,
                                fontSize = 13.5.sp,
                            )
                        }
                    }
                    Spacer(Modifier.height(6.dp))
                    TvGlassPillButton(
                        text = "切换成员 / 扫码绑定新账号",
                        icon = Icons.Rounded.QrCode2,
                        primary = true,
                        onClick = onSwitchAccount,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    TvGlassPillButton(
                        text = "退出当前账号",
                        icon = Icons.AutoMirrored.Rounded.Logout,
                        destructive = true,
                        onClick = onSignOut,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }

            TvGlassPanel(
                modifier = Modifier.weight(1f),
                contentPadding = PaddingValues(28.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(
                        text = "关于 MoviePilot TV",
                        color = Color.White,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    TvInfoRow("客户端版本", "v${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
                    TvInfoRow("视频内核", "MPV 4K 硬件解码 + 弹幕叠加")
                    TvInfoRow("遥控交互", "D-Pad 焦点导航 + 播放器快捷键")
                    TvInfoRow("配对方式", "三端手机 App 扫一扫免密授权")
                }
            }
        }
    }
}

@Composable
private fun TvInfoRow(label: String, value: String) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(label, color = TvPalette.TextSecondary, fontSize = 14.sp)
        Text(value, color = TvPalette.TextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
    }
}
