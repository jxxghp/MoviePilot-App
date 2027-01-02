package com.moviepilot.tv

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Backspace
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.CleaningServices
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SpaceBar
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import coil.imageLoader
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray

/** 区分来自不同媒体服务器和不同来源的重名条目。 */
private fun MediaCardItem.searchKey(): String = listOf(
    serverName, serverItemId, source, mediaId, tmdbId, doubanId, type, title, year,
).joinToString("|")

private val TV_SEARCH_KEYPAD_ROWS: List<List<String>> = listOf(
    listOf("A", "B", "C", "D", "E", "F"),
    listOf("G", "H", "I", "J", "K", "L"),
    listOf("M", "N", "O", "P", "Q", "R"),
    listOf("S", "T", "U", "V", "W", "X"),
    listOf("Y", "Z", "0", "1", "2", "3"),
    listOf("4", "5", "6", "7", "8", "9"),
)

/**
 * Android TV 遥控器分栏实时搜索页：
 * - 零二级弹窗：左侧集成内联搜索框（确定键直唤中文/语音输入）+ 6×6 遥控快捷字母数字盘
 * - 输入 350ms 防抖实时检索，带请求序号防乱序覆盖
 * - 右侧分域切换（媒体库 / 影视 / 音乐）+ 最近搜索 + 4 列常显标题与服务器徽章的海报墙
 */
@Composable
fun TvSearchScreen(
    repository: MoviePilotRepository,
    initialQuery: String = "",
    initialDomain: String = "媒体库",
    searchBoxFocusRequester: FocusRequester? = null,
    libraryPinyinIndex: TvLibraryPinyinIndex? = null,
    onBackdropChanged: (String?) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val account = repository.session.value as? SessionState.Authenticated
    val historyKey = "${account?.serverUrl}|${account?.identity?.name}"
    val domainKey = "domain|$historyKey"
    val historyStore = remember { context.getSharedPreferences("tv_search", 0) }
    var history by remember(historyKey) {
        val entries = runCatching { JSONArray(historyStore.getString(historyKey, "[]")) }.getOrDefault(JSONArray())
        mutableStateOf(List(entries.length()) { entries.optString(it) }.filter { it.isNotBlank() })
    }
    var domain by remember(initialDomain, domainKey) {
        val saved = historyStore.getString(domainKey, null)
        val start = if (initialDomain != "媒体库") initialDomain else (saved ?: initialDomain)
        mutableStateOf(if (start in listOf("媒体库", "影视", "音乐")) start else "媒体库")
    }
    var query by remember { mutableStateOf(initialQuery) }
    LaunchedEffect(initialQuery) {
        if (initialQuery.isNotBlank() && initialQuery != query) {
            query = initialQuery
        }
    }
    var results by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var searchedOnce by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var imeActive by remember { mutableStateOf(false) }
    var searchBoxFocused by remember { mutableStateOf(false) }

    var pendingJob by remember { mutableStateOf<Job?>(null) }
    var requestGeneration by remember { mutableIntStateOf(0) }
    var lastCompletedKey by remember { mutableStateOf<Pair<String, String>?>(null) }

    val localSearchBoxFocus = remember { FocusRequester() }
    val searchBoxFocus = searchBoxFocusRequester ?: localSearchBoxFocus
    val imeFieldFocus = remember { FocusRequester() }

    /** 搜索记录仅保存在当前实例及用户下。 */
    fun saveHistory(next: List<String>) {
        history = next
        historyStore.edit().putString(historyKey, JSONArray(next).toString()).apply()
    }

    /** 仅在明确提交或点开结果时写入历史，避免逐字输入污染历史列表。 */
    fun recordKeyword(word: String) {
        val clean = word.trim()
        if (clean.isEmpty()) return
        saveHistory((listOf(clean) + history).distinct().take(8))
    }

    /** 执行一次带序号保护的搜索；immediate=false 时带 350ms 防抖。 */
    fun executeSearch(keyword: String, targetDomain: String, immediate: Boolean) {
        val clean = keyword.trim()
        pendingJob?.cancel()
        requestGeneration += 1
        val gen = requestGeneration
        failed = false
        if (clean.isEmpty()) {
            searching = false
            searchedOnce = false
            results = emptyList()
            lastCompletedKey = null
            onBackdropChanged(null)
            return
        }
        val kind = when (targetDomain) {
            "媒体库" -> "library"
            "音乐" -> "music"
            else -> "media"
        }
        searching = true
        pendingJob = scope.launch {
            if (!immediate) delay(350L)
            if (!isActive || requestGeneration != gen) return@launch
            if (kind == "library" && libraryPinyinIndex != null) {
                // 若本地拼音索引已就绪，先零延迟呈现 Emby 等首字母命中，再并发等待服务端结果平滑合并去重。
                val warmHits = libraryPinyinIndex.searchLoaded(clean, limit = 40)
                if (warmHits.isNotEmpty() && isActive && requestGeneration == gen) {
                    results = warmHits.distinctBy { it.searchKey() }
                    searchedOnce = true
                }
                coroutineScope {
                    var serverHitsSoFar: List<MediaCardItem> = emptyList()
                    var pinyinHitsSoFar: List<MediaCardItem> = emptyList()
                    var serverResult: Result<List<MediaCardItem>>? = null

                    fun publishMerged(finalized: Boolean) {
                        if (!isActive || requestGeneration != gen) return
                        val merged = TvLibraryPinyinIndex.mergeLibraryResults(
                            serverHits = serverHitsSoFar,
                            pinyinHits = pinyinHitsSoFar,
                            query = clean,
                        ).distinctBy { it.searchKey() }
                        if (merged.isNotEmpty() || finalized) {
                            results = merged
                            searchedOnce = true
                            val firstItem = merged.firstOrNull()
                            onBackdropChanged(firstItem?.backdropPath?.takeIf { it.isNotBlank() } ?: firstItem?.posterPath)
                        }
                        if (finalized) {
                            searching = false
                            failed = serverResult?.isFailure == true && merged.isEmpty()
                        }
                    }

                    // 服务端搜索与客户端拼音索引完全并发：谁先返回谁立即展示，避免互等拖慢首屏响应。
                    val serverJob = launch {
                        val res = repository.searchMediaResult(clean, "library")
                        serverResult = res
                        serverHitsSoFar = res.getOrDefault(emptyList())
                        publishMerged(finalized = false)
                    }
                    val pinyinJob = launch {
                        pinyinHitsSoFar = runCatching { libraryPinyinIndex.searchWithLoad(repository, clean, limit = 40) }
                            .getOrDefault(emptyList())
                        publishMerged(finalized = false)
                    }
                    serverJob.join()
                    pinyinJob.join()
                    publishMerged(finalized = true)
                }
            } else {
                val found = repository.searchMediaResult(clean, kind)
                if (!isActive || requestGeneration != gen) return@launch
                searching = false
                searchedOnce = true
                failed = found.isFailure
                results = found.getOrDefault(emptyList()).distinctBy { it.searchKey() }
            }
            lastCompletedKey = clean to targetDomain
            val first = results.firstOrNull()
            onBackdropChanged(first?.backdropPath?.takeIf { it.isNotBlank() } ?: first?.posterPath)
        }
    }

    // 进入搜索页时在后台预热 Emby 等媒体库拼音索引，输入首字母（如 afd / hlbt）即可瞬时出结果。
    LaunchedEffect(libraryPinyinIndex, domain) {
        if (domain == "媒体库" && libraryPinyinIndex != null) {
            runCatching { libraryPinyinIndex.ensureLoaded(repository) }
        }
    }

    // 进入搜索页时自动把焦点落到搜索框，按确定即可中文/语音输入，按下即刻进入快捷字母盘。
    LaunchedEffect(Unit) {
        androidx.compose.runtime.withFrameNanos { }
        androidx.compose.runtime.withFrameNanos { }
        runCatching { searchBoxFocus.requestFocus() }
    }

    // 激活内联系统键盘时自动聚焦文本框并呼出输入法/语音，不弹任何二级模态窗。
    LaunchedEffect(imeActive) {
        if (imeActive) {
            androidx.compose.runtime.withFrameNanos { }
            runCatching { imeFieldFocus.requestFocus() }
            keyboardController?.show()
        } else {
            keyboardController?.hide()
        }
    }

    BackHandler(enabled = imeActive) {
        imeActive = false
        keyboardController?.hide()
        runCatching { searchBoxFocus.requestFocus() }
    }

    // 输入变化自动防抖实时检索；命中已完成的同键时也必须取消旧的防抖任务并递增序号，防止退格回旧词后被迟到的请求覆盖。
    LaunchedEffect(query, domain) {
        val clean = query.trim()
        if (clean.isEmpty()) {
            executeSearch("", domain, immediate = true)
            return@LaunchedEffect
        }
        if (lastCompletedKey == (clean to domain) && !failed) {
            pendingJob?.cancel()
            requestGeneration += 1
            searching = false
            return@LaunchedEffect
        }
        executeSearch(clean, domain, immediate = false)
    }

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 40.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(22.dp),
    ) {
        // 左侧紧凑遥控输入区：内联搜索框 + 快捷编辑键 + 6×6 字母数字盘
        TvGlassPanel(
            modifier = Modifier
                .width(288.dp)
                .fillMaxHeight()
                .padding(bottom = 14.dp),
            shape = RoundedCornerShape(20.dp),
            contentPadding = PaddingValues(14.dp),
        ) {
            Column(
                modifier = Modifier.fillMaxSize(),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                // 内联搜索框：路过聚焦不误弹软键盘；按确定键原地切换内联输入并呼出系统键盘/语音
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(44.dp)
                        .clip(RoundedCornerShape(13.dp))
                        .background(
                            when {
                                imeActive -> Color(0x28FFFFFF)
                                searchBoxFocused -> Color(0x26FFFFFF)
                                else -> TvPalette.GlassCapsule
                            },
                        )
                        .border(
                            width = if (searchBoxFocused || imeActive) 2.dp else 1.dp,
                            color = if (searchBoxFocused || imeActive) Color.White else TvPalette.Hairline,
                            shape = RoundedCornerShape(14.dp),
                        )
                        .padding(horizontal = 13.dp),
                    contentAlignment = Alignment.CenterStart,
                ) {
                    if (imeActive) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(9.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.Keyboard,
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(18.dp),
                            )
                            BasicTextField(
                                value = query,
                                onValueChange = { query = it },
                                singleLine = true,
                                cursorBrush = SolidColor(Color.White),
                                textStyle = TextStyle(
                                    color = Color.White,
                                    fontSize = 15.5.sp,
                                    fontWeight = FontWeight.Medium,
                                ),
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                                keyboardActions = KeyboardActions(
                                    onSearch = {
                                        imeActive = false
                                        keyboardController?.hide()
                                        recordKeyword(query)
                                        executeSearch(query, domain, immediate = true)
                                    },
                                ),
                                decorationBox = { inner ->
                                    if (query.isEmpty()) {
                                        Text(
                                            text = "输入片名、英文或语音听写…",
                                            color = TvPalette.TextMuted,
                                            fontSize = 14.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    inner()
                                },
                                modifier = Modifier
                                    .weight(1f)
                                    .focusRequester(imeFieldFocus)
                                    .onFocusChanged { state ->
                                        if (!state.isFocused && imeActive) {
                                            imeActive = false
                                        }
                                    },
                            )
                        }
                    } else {
                        Row(
                            modifier = Modifier
                                .fillMaxSize()
                                .focusRequester(searchBoxFocus)
                                .onFocusChanged { searchBoxFocused = it.isFocused }
                                .clickable { imeActive = true },
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(9.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.Search,
                                contentDescription = null,
                                tint = if (searchBoxFocused) Color.White else TvPalette.TextSecondary,
                                modifier = Modifier.size(18.dp),
                            )
                            Text(
                                text = query.ifBlank { "确定键中文 / 语音输入" },
                                color = if (query.isBlank()) TvPalette.TextMuted else Color.White,
                                fontSize = 14.5.sp,
                                fontWeight = if (query.isBlank()) FontWeight.Normal else FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            Icon(
                                imageVector = Icons.Rounded.Keyboard,
                                contentDescription = "系统键盘",
                                tint = if (searchBoxFocused) Color.White else TvPalette.TextMuted,
                                modifier = Modifier.size(16.dp),
                            )
                        }
                    }
                }

                // 快捷编辑键：退格 / 空格 / 清空
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    TvSearchUtilityKey(
                        label = "退格",
                        icon = Icons.AutoMirrored.Rounded.Backspace,
                        enabled = query.isNotEmpty(),
                        modifier = Modifier.weight(1f),
                        onClick = {
                            if (query.isNotEmpty()) query = query.dropLast(1)
                        },
                    )
                    TvSearchUtilityKey(
                        label = "空格",
                        icon = Icons.Rounded.SpaceBar,
                        enabled = true,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            if (query.isNotEmpty() && !query.endsWith(' ')) {
                                query += " "
                            }
                        },
                    )
                    TvSearchUtilityKey(
                        label = "清空",
                        icon = Icons.Rounded.Close,
                        enabled = query.isNotEmpty(),
                        modifier = Modifier.weight(1f),
                        onClick = {
                            query = ""
                            imeActive = false
                        },
                    )
                }

                // 6×6 遥控快捷字母数字盘：无需弹窗，零延迟按键即实时搜索
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    TV_SEARCH_KEYPAD_ROWS.forEach { rowChars ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            rowChars.forEach { ch ->
                                TvSearchCharKey(
                                    label = ch,
                                    modifier = Modifier.weight(1f),
                                    onClick = {
                                        imeActive = false
                                        query += ch.lowercase()
                                    },
                                )
                            }
                        }
                    }
                }

                Spacer(Modifier.weight(1f))

                Text(
                    text = "支持拼音首字母实时搜索 · 点搜索框中文/语音",
                    color = TvPalette.TextMuted,
                    fontSize = 12.5.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        // 右侧主舞台：分域切换 + 实时状态 + 历史 / 海报结果墙
        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight(),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // 顶部：媒体库 / 影视 / 音乐 分域 + 实时命中计数
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                TvSegmentedBar(
                    items = listOf("媒体库", "影视", "音乐"),
                    selected = domain,
                    labelOf = { it },
                    onSelect = { nextDomain ->
                        if (nextDomain != domain) {
                            domain = nextDomain
                            historyStore.edit().putString(domainKey, nextDomain).apply()
                            lastCompletedKey = null
                            if (query.isNotBlank()) {
                                executeSearch(query, nextDomain, immediate = true)
                            }
                        }
                    },
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (searching) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(15.dp),
                            strokeWidth = 2.dp,
                            color = TvPalette.PrimaryFill,
                        )
                        Text(
                            text = "正在搜索…",
                            color = TvPalette.TextSecondary,
                            fontSize = 13.sp,
                        )
                    } else if (results.isNotEmpty()) {
                        Text(
                            text = "共 ${results.size} 条结果",
                            color = TvPalette.TextSecondary,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }
            }

            when {
                query.isBlank() -> {
                    // 空词态：清爽展示最近搜索 + 引导说明
                    Column(
                        modifier = Modifier.fillMaxSize(),
                        verticalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        if (history.isNotEmpty()) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                                    ) {
                                        Icon(
                                            imageVector = Icons.Rounded.History,
                                            contentDescription = null,
                                            tint = TvPalette.TextSecondary,
                                            modifier = Modifier.size(16.dp),
                                        )
                                        Text(
                                            text = "最近搜索",
                                            color = TvPalette.TextPrimary,
                                            fontSize = 15.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    }
                                    TvGlassPillButton(
                                        text = "清除历史",
                                        icon = Icons.Rounded.DeleteOutline,
                                        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp),
                                        onClick = { saveHistory(emptyList()) },
                                    )
                                }
                                LazyRow(
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    contentPadding = PaddingValues(vertical = 4.dp),
                                ) {
                                    items(history, key = { it }) { word ->
                                        TvGlassPillButton(
                                            text = word.take(18),
                                            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                                            onClick = {
                                                query = word
                                                recordKeyword(word)
                                                executeSearch(word, domain, immediate = true)
                                            },
                                        )
                                    }
                                }
                            }
                        }
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f),
                            contentAlignment = Alignment.Center,
                        ) {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.Search,
                                    contentDescription = null,
                                    tint = TvPalette.TextMuted,
                                    modifier = Modifier.size(44.dp),
                                )
                                Text(
                                    text = when (domain) {
                                        "媒体库" -> "搜索你的媒体库"
                                        "音乐" -> "搜索音乐与专辑"
                                        else -> "搜索豆瓣与 TMDB 影视"
                                    },
                                    color = TvPalette.TextPrimary,
                                    fontSize = 20.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                                Text(
                                    text = "支持拼音首字母（如 afd / hlbt）实时搜索，或点击搜索框开启中文 / 语音输入",
                                    color = TvPalette.TextSecondary,
                                    fontSize = 13.5.sp,
                                )
                            }
                        }
                    }
                }

                searching && results.isEmpty() -> {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            CircularProgressIndicator(color = TvPalette.PrimaryFill)
                            Text("正在搜索「${query.trim()}」…", color = TvPalette.TextSecondary, fontSize = 14.sp)
                        }
                    }
                }

                failed && results.isEmpty() -> {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            Text("搜索请求失败，请检查网络连接", color = TvPalette.TextSecondary, fontSize = 15.sp)
                            TvGlassPillButton(
                                text = "重新搜索",
                                icon = Icons.Rounded.Search,
                                primary = true,
                                onClick = { executeSearch(query, domain, immediate = true) },
                            )
                        }
                    }
                }

                results.isEmpty() && searchedOnce -> {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            Text(
                                text = "在「$domain」中未找到与「${query.trim()}」相关的内容",
                                color = TvPalette.TextPrimary,
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Medium,
                            )
                            Text(
                                text = "可尝试换用英文片名、缩短关键词，或切换其他搜索范围",
                                color = TvPalette.TextMuted,
                                fontSize = 13.sp,
                            )
                            if (domain == "媒体库") {
                                TvGlassPillButton(
                                    text = "去「影视」中搜索「${query.trim().take(14)}」",
                                    icon = Icons.Rounded.Search,
                                    primary = true,
                                    onClick = {
                                        domain = "影视"
                                        historyStore.edit().putString(domainKey, "影视").apply()
                                        lastCompletedKey = null
                                        executeSearch(query, "影视", immediate = true)
                                    },
                                )
                            }
                        }
                    }
                }

                else -> {
                    LazyVerticalGrid(
                        columns = GridCells.Fixed(4),
                        contentPadding = PaddingValues(top = 6.dp, bottom = 24.dp, end = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                        verticalArrangement = Arrangement.spacedBy(20.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        items(results, key = { it.searchKey() }) { item ->
                            TvPosterCard(
                                title = item.title,
                                subtitle = listOf(item.type, item.year).filter { it.isNotBlank() }.joinToString(" · "),
                                imageUrl = item.posterPath ?: item.backdropPath,
                                topStartBadge = item.serverName.orEmpty(),
                                badge = if (item.voteAverage > 0.0) "★ ${"%.1f".format(item.voteAverage)}" else "",
                                width = 130.dp,
                                onFocused = { onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath) },
                                onClick = {
                                    recordKeyword(query)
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

/** 左侧紧凑遥控键盘的单字符按键。 */
@Composable
private fun TvSearchCharKey(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused) 1.09f else 1f,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "search_key_scale",
    )
    val shape = RoundedCornerShape(9.dp)
    Box(
        modifier = modifier
            .height(36.dp)
            .zIndex(if (focused) 2f else 0f)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .clip(shape)
            .background(if (focused) Color.White else Color(0x1CFFFFFF))
            .border(
                width = if (focused) 1.5.dp else 0.7.dp,
                color = if (focused) Color.White else TvPalette.Hairline,
                shape = shape,
            )
            .onFocusChanged { focused = it.isFocused }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = if (focused) TvPalette.PrimaryInk else TvPalette.TextPrimary,
            fontSize = 15.sp,
            fontWeight = if (focused) FontWeight.Bold else FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}

/** 左侧快捷编辑键（退格 / 空格 / 清空）。 */
@Composable
private fun TvSearchUtilityKey(
    label: String,
    icon: ImageVector,
    enabled: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(10.dp)
    Row(
        modifier = modifier
            .height(33.dp)
            .clip(shape)
            .background(
                when {
                    focused -> Color.White
                    enabled -> Color(0x22FFFFFF)
                    else -> Color(0x10FFFFFF)
                },
            )
            .border(
                width = if (focused) 1.5.dp else 0.7.dp,
                color = if (focused) Color.White else TvPalette.Hairline,
                shape = shape,
            )
            .onFocusChanged { focused = it.isFocused }
            .clickable(onClick = onClick),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterHorizontally),
    ) {
        Icon(
            imageVector = icon,
            contentDescription = label,
            tint = when {
                focused -> TvPalette.PrimaryInk
                enabled -> TvPalette.TextPrimary
                else -> TvPalette.TextMuted
            },
            modifier = Modifier.size(14.dp),
        )
        Text(
            text = label,
            color = when {
                focused -> TvPalette.PrimaryInk
                enabled -> TvPalette.TextPrimary
                else -> TvPalette.TextMuted
            },
            fontSize = 12.5.sp,
            fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/** Android TV 账号与精简设置页（对标 Apple TV TVProfileView / TVSettingsView，支持多成员切换与缓存清理）。 */
@OptIn(coil.annotation.ExperimentalCoilApi::class)
@Composable
fun TvProfileSettingsScreen(
    auth: SessionState.Authenticated,
    onBack: () -> Unit,
    onSwitchAccount: () -> Unit,
    onSignOut: () -> Unit,
    repository: MoviePilotRepository = MoviePilotRepository.shared(LocalContext.current),
    userAvatarUrl: String? = null,
    onServerSwitched: () -> Unit = {},
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val playback = remember(context) { PlaybackPreferencesStore(context) }
    val savedServers by repository.savedServers.collectAsState()
    var cacheTip by remember { mutableStateOf<String?>(null) }
    val initialFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        androidx.compose.runtime.withFrameNanos { }
        runCatching { initialFocus.requestFocus() }
    }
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
                text = moviePilotText("返回"),
                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                onClick = onBack,
            )
            Text(
                text = "成员与电视设置",
                color = Color.White,
                fontSize = 28.sp,
                fontWeight = FontWeight.Bold,
            )
            if (!cacheTip.isNullOrBlank()) {
                TvMetaPill(cacheTip!!, highlight = true)
            }
        }

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            horizontalArrangement = Arrangement.spacedBy(28.dp),
        ) {
            TvGlassPanel(
                modifier = Modifier.weight(1f),
                contentPadding = PaddingValues(28.dp),
            ) {
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        TvUserAvatar(
                            avatarUrl = userAvatarUrl,
                            userName = auth.identity.name,
                            size = 54.dp,
                            shape = RoundedCornerShape(14.dp),
                            fallbackToBrandmark = true,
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

                    if (savedServers.isNotEmpty()) {
                        Text(
                            text = "已保存实例与成员",
                            color = TvPalette.TextSecondary,
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        savedServers.take(5).forEach { entry ->
                            val isCurrent = entry.url == auth.serverUrl
                            val labelTitle = entry.name.ifBlank { entry.url }
                            val memberText = entry.username.takeIf { it.isNotBlank() }?.let { " · $it" }.orEmpty()
                            TvGlassPillButton(
                                text = if (isCurrent) "$labelTitle$memberText（当前）" else "$labelTitle$memberText",
                                icon = if (isCurrent) Icons.Rounded.CheckCircle else Icons.Rounded.Person,
                                selected = isCurrent,
                                onClick = {
                                    if (!isCurrent) {
                                        val ok = repository.selectSavedServer(entry)
                                        if (ok) {
                                            cacheTip = "已切换至 $labelTitle"
                                            onServerSwitched()
                                        }
                                    }
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }

                    Spacer(Modifier.height(4.dp))
                    TvGlassPillButton(
                        text = "切换成员 / 扫码绑定新账号",
                        icon = Icons.Rounded.QrCode2,
                        primary = true,
                        onClick = onSwitchAccount,
                        modifier = Modifier.fillMaxWidth().focusRequester(initialFocus),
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
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(
                        text = "关于 MoviePilot TV",
                        color = Color.White,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    TvInfoRow("客户端版本", "v${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
                    TvGlassPillButton(
                        text = if (playback.playerEngine == "exo") "播放内核 · ExoPlayer（硬件直出）" else "播放内核 · MPV（全能特效）",
                        onClick = {
                            playback.updatePlayerEngine(if (playback.playerEngine == "exo") "mpv" else "exo")
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    TvGlassPillButton(
                        text = if (playback.hwDecode) "解码模式 · 自动" else "解码模式 · 强制软解",
                        onClick = { playback.updateHwDecode(!playback.hwDecode) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    TvGlassPillButton(
                        text = if (playback.bufferProfile == "large") "缓冲 · 大" else "缓冲 · 标准",
                        onClick = { playback.updateBufferProfile(if (playback.bufferProfile == "large") "standard" else "large") },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    TvGlassPillButton(
                        text = "清理海报图片缓存",
                        icon = Icons.Rounded.CleaningServices,
                        onClick = {
                            scope.launch {
                                val loader = context.imageLoader
                                loader.memoryCache?.clear()
                                withContext(Dispatchers.IO) {
                                    runCatching { loader.diskCache?.clear() }
                                }
                                cacheTip = "已清理海报图片缓存"
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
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
