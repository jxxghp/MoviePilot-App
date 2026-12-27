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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.lazy.LazyRow
import com.moviepilot.designsystem.PlaybackPreferencesStore
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import org.json.JSONArray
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

/** 区分来自不同媒体服务器和不同来源的重名条目。 */
private fun MediaCardItem.searchKey(): String = listOf(
    serverName, serverItemId, source, mediaId, tmdbId, doubanId, type, title, year,
).joinToString("|")

/**
 * Android TV 遥控器搜索页（对标 Apple TV TVSearchView）：
 * 顶部聚合搜索框 + 快捷热词胶囊 + 6 列海报墙结果（支持直达播放或详情页一键添加订阅）。
 */
@Composable
fun TvSearchScreen(
    repository: MoviePilotRepository,
    initialQuery: String = "",
    initialDomain: String = "媒体库",
    onBackdropChanged: (String?) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val account = repository.session.value as? SessionState.Authenticated
    val key = "${account?.serverUrl}|${account?.identity?.name}"
    val historyStore = remember { context.getSharedPreferences("tv_search", 0) }
    var history by remember(key) {
        val entries = runCatching { JSONArray(historyStore.getString(key, "[]")) }.getOrDefault(JSONArray())
        mutableStateOf(List(entries.length()) { entries.optString(it) }.filter { it.isNotBlank() })
    }
    var domain by remember { mutableStateOf(initialDomain) }
    var pending by remember { mutableStateOf<Job?>(null) }
    var failed by remember { mutableStateOf(false) }

    /** 搜索记录仅保存在当前实例及用户下。 */
    fun saveHistory(next: List<String>) {
        history = next
        historyStore.edit().putString(key, JSONArray(next).toString()).apply()
    }

    var query by remember { mutableStateOf(initialQuery) }
    var results by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var searchedOnce by remember { mutableStateOf(false) }

    /** 输入或切换分域立即作废旧结果，即使底层请求不能取消也不能覆盖新查询。 */
    fun resetSearch(value: String) {
        pending?.cancel()
        query = value
        searching = false
        failed = false
        searchedOnce = false
        results = emptyList()
    }

    /** 只查询当前聚焦的搜索范围，失败和空结果分别提示。 */
    fun triggerSearch(keyword: String) {
        val clean = keyword.trim()
        resetSearch(clean)
        if (clean.isEmpty()) return
        saveHistory((listOf(clean) + history).distinct().take(8))
        val kind = when (domain) {
            "媒体库" -> "library"
            "音乐" -> "music"
            else -> "media"
        }
        searching = true
        searchedOnce = true
        pending = scope.launch {
            val found = repository.searchMediaResult(clean, kind)
            if (!isActive) return@launch
            failed = found.isFailure
            results = found.getOrDefault(emptyList()).distinctBy { it.searchKey() }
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
                onValueChange = ::resetSearch,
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

        LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(10.dp)) {
            item {
                TvSegmentedBar(
                    items = listOf("媒体库", "影视", "音乐"), selected = domain, labelOf = { it },
                    onSelect = { domain = it; triggerSearch(query) },
                )
            }
            if (query.isNotEmpty()) item { TvGlassPillButton(text = "清空", onClick = { resetSearch("") }) }
            if (history.isNotEmpty()) {
                item { TvGlassPillButton(text = "清除历史", onClick = { saveHistory(emptyList()) }) }
                history.forEach { word ->
                    item { TvGlassPillButton(text = word.take(16), onClick = { triggerSearch(word) }) }
                }
            }
        }

        when {
            searching -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.PrimaryFill)
                }
            }
            failed -> {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    TvGlassPillButton(text = "搜索失败，重试", onClick = { triggerSearch(query) })
                }
            }
            results.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(
                        text = if (searchedOnce) "未找到与「$query」相关的内容" else "输入关键词，在媒体库、影视或音乐中搜索",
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
                    items(results, key = { it.searchKey() }) { item ->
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
    val context = LocalContext.current
    val playback = remember(context) { PlaybackPreferencesStore(context) }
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
                    TvGlassPillButton(
                        text = if (playback.hwDecode) "解码模式 · 自动" else "解码模式 · 强制软解",
                        onClick = { playback.updateHwDecode(!playback.hwDecode) },
                    )
                    TvGlassPillButton(
                        text = if (playback.bufferProfile == "large") "缓冲 · 大" else "缓冲 · 标准",
                        onClick = { playback.updateBufferProfile(if (playback.bufferProfile == "large") "standard" else "large") },
                    )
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
