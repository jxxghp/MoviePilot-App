package com.moviepilot.media.bluray

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.media.MediaPlaybackRequest
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 蓝光菜单启动器：
 * - App 内 libbluray 解析光盘并启动 HDMV 菜单；
 * - 把菜单背景视频交给现有播放器解码，菜单 IG/PG 层由播放器叠加渲染；
 * - 没有动态菜单（BD-J 或无菜单盘）时回退标题列表。
 */
@Composable
fun BlurayMenuScreen(
    sourceKey: Any,
    openVfs: () -> BlurayVfs?,
    title: String,
    artworkUrl: String?,
    buildMovieRequest: suspend (vfs: BlurayVfs, clipName: String, isMenuClip: Boolean) -> MediaPlaybackRequest?,
    onPlayRequest: (MediaPlaybackRequest) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    /** BD-J 盘没有可驱动的 HDMV 菜单，用这里返回的片段直接播放正片。 */
    resolveMainFeatureClip: (suspend (BlurayVfs) -> String?)? = null,
) {
    val openedSource = remember(sourceKey) { mutableStateOf<Pair<BlurayVfs, BlurayMenuEngine>?>(null) }
    val vfs = openedSource.value?.first
    val engine = openedSource.value?.second
    val scope = rememberCoroutineScope()
    var transferred by remember(sourceKey) { mutableStateOf(false) }
    var loading by remember(sourceKey) { mutableStateOf(true) }
    var openFailed by remember(sourceKey) { mutableStateOf(false) }
    var discOpened by remember(sourceKey) { mutableStateOf(false) }
    var retryCount by remember(sourceKey) { mutableStateOf(0) }
    var status by remember(sourceKey) { mutableStateOf("正在读取蓝光原盘…") }
    var showTitles by remember(sourceKey) { mutableStateOf(false) }
    var titlesLoading by remember(sourceKey) { mutableStateOf(false) }
    var titleOpenFailed by remember(sourceKey) { mutableStateOf(false) }
    var menuUnavailable by remember(sourceKey) { mutableStateOf(false) }
    val titles = engine?.titles?.collectAsState()?.value.orEmpty()
    val error = engine?.error?.collectAsState()?.value

    /** 统一菜单点播与标题列表入口。片段直链不可用时仍可从授权 VFS 完整读取。 */
    suspend fun movieRequest(source: BlurayVfs, clip: String?, playlist: Int?): MediaPlaybackRequest? =
        openMenuTitle(playlist, openVfs) {
            clip?.let { buildMovieRequest(source, it, false) } ?: MediaPlaybackRequest(
                url = "", title = title, artworkUrl = artworkUrl, isSessionBound = false, preferDiscSubtitle = true,
            )
        }

    LaunchedEffect(sourceKey, retryCount) {
        if (!BlurayNative.available) {
            loading = false
            status = "当前设备架构不支持原生蓝光菜单"
            return@LaunchedEffect
        }
        loading = true
        openFailed = false
        status = "正在读取蓝光原盘…"
        withContext(Dispatchers.IO) {
            val candidate = runCatching(openVfs).getOrElse { failure ->
                if (failure is CancellationException) throw failure
                null
            } ?: return@withContext
            var transferredToScreen = false
            try {
                withContext(Dispatchers.Main.immediate) {
                    openedSource.value = candidate to BlurayMenuEngine(candidate)
                    transferredToScreen = true
                }
            } finally {
                // 等待 IO 时离页，关闭未移交给屏幕的读取器。
                if (!transferredToScreen) runCatching { candidate.close() }
            }
        }
        if (openedSource.value == null) {
            loading = false
            openFailed = true
            status = "无法读取蓝光原盘，请检查文件或存储连接"
        }
    }

    LaunchedEffect(engine) {
        if (engine == null || vfs == null) return@LaunchedEffect
        status = "正在解析蓝光菜单…"
        // 原生引擎/网络 VFS 的任何异常都转成界面错误，避免直接闪退。
        val opened = runCatching { engine.open() }.getOrElse { error ->
            if (error is CancellationException) throw error
            loading = false
            openFailed = true
            status = "无法解析蓝光原盘"
            return@LaunchedEffect
        }
        if (!opened) {
            loading = false
            openFailed = true
            status = engine.error.value ?: "无法打开蓝光原盘"
            return@LaunchedEffect
        }
        discOpened = true
        // BD-J 盘不支持在本 App 内运行菜单：直接降级为播放主正片，并明确告知原因。
        val bdjDisc = runCatching {
            withContext(Dispatchers.IO) { engine.isBdjDisc() }
        }.getOrDefault(false)
        if (bdjDisc) {
            status = "该盘为 BD-J 菜单盘，正在直接播放正片…"
            val mainClip = runCatching { resolveMainFeatureClip?.invoke(vfs) }.getOrNull()
            val request = movieRequest(vfs, mainClip, null)
            if (request != null) {
                currentCoroutineContext().ensureActive()
                loading = false
                onPlayRequest(request)
                return@LaunchedEffect
            }
            loading = false
            status = "该盘为 BD-J 菜单盘，未能自动定位正片，请手动选择标题"
            menuUnavailable = true
            showTitles = true
            titlesLoading = true
            runCatching { engine.ensureTitlesLoaded() }
            titlesLoading = false
            return@LaunchedEffect
        }
        // 原生打开/驱动菜单会触发 VFS 网络读取，必须离开主线程。
        val hasMenu = runCatching {
            withContext(Dispatchers.IO) { engine.startMenu() }
        }.getOrDefault(false)
        if (hasMenu) {
            val menuClip = runCatching { engine.awaitMenuClip() }.getOrNull()
            if (menuClip != null) {
                // 等第一帧 IG 真正解出来再起播，避免出现只有背景视频、没有按钮的菜单。
                status = "正在加载蓝光菜单画面…"
                val graphicsReady = runCatching { engine.awaitMenuGraphics() }.getOrDefault(false)
                val next = if (graphicsReady) {
                    runCatching { buildMovieRequest(vfs, menuClip, true) }.getOrNull()
                } else {
                    null
                }
                if (next != null) {
                    currentCoroutineContext().ensureActive()
                    val sessionId = UUID.randomUUID().toString()
                    val session = BlurayPlaybackSession(engine) { clipName, playlist ->
                        if (playlist < 0) buildMovieRequest(vfs, clipName, true)
                        else movieRequest(vfs, clipName, playlist)
                    }
                    BlurayPlaybackSessions.register(sessionId, session)
                    transferred = true
                    loading = false
                    // 菜单背景视频进入播放器，IG/PG 层由播放器叠加在视频上方。
                    // 菜单片段不绑定条目身份，避免把菜单播放时长写进正片进度。
                    val menuRequest = next.copy(
                        blurayMenuSessionId = sessionId,
                        blurayMenuMode = true,
                        itemId = "",
                        server = "",
                        mediaSourceId = "",
                        resumePositionMs = 0L,
                        disableSubtitles = true,
                    )
                    onPlayRequest(menuRequest)
                    return@LaunchedEffect
                }
            }
        }
        loading = false
        status = "该光盘没有可用的动态菜单，请选择标题"
        menuUnavailable = true
        showTitles = true
        titlesLoading = true
        runCatching { engine.ensureTitlesLoaded() }
        titlesLoading = false
    }

    DisposableEffect(sourceKey) {
        onDispose {
            // 播放会话接手后由播放器释放引擎和读取器。
            if (!transferred) openedSource.value?.second?.close()
        }
    }

    Box(modifier.fillMaxSize().background(Color.Black)) {
        if (!artworkUrl.isNullOrBlank()) {
            AsyncImage(
                model = artworkUrl,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize().alpha(0.22f),
            )
        }
        Row(
            modifier = Modifier
                .align(Alignment.TopStart)
                .fillMaxWidth()
                .background(Color.Black.copy(alpha = 0.55f))
                .statusBarsPadding()
                .padding(horizontal = 10.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack, modifier = Modifier.size(40.dp)) {
                Icon(
                    Icons.AutoMirrored.Rounded.ArrowBack,
                    contentDescription = "返回",
                    tint = Color.White,
                    modifier = Modifier.size(22.dp),
                )
            }
            Text(
                text = title.ifBlank { "蓝光原盘" },
                color = Color.White,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (engine != null && discOpened) {
                TextButton(onClick = {
                    showTitles = true
                    scope.launch {
                        titlesLoading = true
                        runCatching { engine.ensureTitlesLoaded() }
                        titlesLoading = false
                    }
                }) {
                    Text("标题", color = Color.White, fontSize = 13.sp)
                }
            }
        }

        if (loading || openFailed || error != null || engine == null || (!showTitles && menuUnavailable)) {
            Column(
                modifier = Modifier.align(Alignment.Center),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (loading) {
                    CircularProgressIndicator(color = Color.White, modifier = Modifier.size(34.dp))
                }
                Text(
                    text = error ?: status,
                    color = if (error != null) Color(0xFFFF7A7A) else Color.White.copy(alpha = 0.86f),
                    fontSize = 14.sp,
                )
                if (openFailed) {
                    TextButton(onClick = {
                        openedSource.value?.second?.close()
                        openedSource.value = null
                        discOpened = false
                        openFailed = false
                        loading = true
                        retryCount += 1
                    }) { Text("重试", color = Color.White) }
                }
            }
        }
    }

    if (showTitles && engine != null && vfs != null) {
        // 菜单不可用时是兜底弹窗，关闭它意味着退出蓝光菜单页。
        val dismissTitles = {
            showTitles = false
            if (menuUnavailable) onBack()
        }
        AlertDialog(
            onDismissRequest = dismissTitles,
            title = { Text(if (titleOpenFailed) "无法打开所选蓝光标题" else "蓝光标题") },
            text = {
                if (titlesLoading) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(18.dp),
                            strokeWidth = 2.dp,
                            color = Color(0xFF7ED0FF),
                        )
                        Text("正在读取蓝光标题…", color = Color(0xFFBDBDBD), fontSize = 14.sp)
                    }
                } else if (titles.isEmpty()) {
                    Text("没有可播放的标题", color = Color(0xFFBDBDBD), fontSize = 14.sp)
                } else {
                    LazyColumn(
                        modifier = Modifier.height(340.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        items(titles, key = { "${it.index}:${it.clipName}" }) { item ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 4.dp, vertical = 2.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                IconButton(
                                    onClick = {
                                        if (!titlesLoading) scope.launch {
                                            titlesLoading = true
                                            titleOpenFailed = false
                                            try {
                                                val request = movieRequest(vfs, item.clipName, item.playlistId)
                                                if (request != null) {
                                                    showTitles = false
                                                    onPlayRequest(request)
                                                } else {
                                                    titleOpenFailed = true
                                                }
                                            } finally {
                                                titlesLoading = false
                                            }
                                        }
                                    },
                                    modifier = Modifier.size(40.dp),
                                ) {
                                    Icon(
                                        Icons.Rounded.PlayCircle,
                                        contentDescription = "播放标题",
                                        tint = Color(0xFF7ED0FF),
                                        modifier = Modifier.size(24.dp),
                                    )
                                }
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = "标题 ${item.index + 1}",
                                        color = Color.White,
                                        fontSize = 14.sp,
                                        fontWeight = FontWeight.Medium,
                                    )
                                    Text(
                                        text = "${(item.durationMs / 60_000L).coerceAtLeast(1L)} 分钟 · 片段 ${item.clipName}",
                                        color = Color.White.copy(alpha = 0.6f),
                                        fontSize = 12.sp,
                                    )
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = dismissTitles) { Text("关闭") }
            },
        )
    }
}
