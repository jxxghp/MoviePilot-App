package com.moviepilot.media

import com.moviepilot.rustbridge.PlaybackChapterDto
import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color as AndroidColor
import android.graphics.drawable.BitmapDrawable
import android.media.AudioManager
import android.net.Uri
import android.provider.OpenableColumns
import android.os.Build
import android.provider.Settings
import android.util.Rational
import android.view.HapticFeedbackConstants
import android.view.KeyEvent as AndroidKeyEvent
import android.view.SurfaceView
import android.view.ViewGroup
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow

import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.FormatListBulleted
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.AspectRatio
import androidx.compose.material.icons.rounded.Cast
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ClosedCaption
import androidx.compose.material.icons.rounded.Comment
import androidx.compose.material.icons.rounded.FitScreen
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Menu
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.LockOpen
import androidx.compose.material.icons.rounded.Lyrics
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.OpenInFull
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PictureInPictureAlt
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Repeat
import androidx.compose.material.icons.rounded.RepeatOne
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.ScreenRotation
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.filled.SettingsRemote
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableIntState
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.zIndex
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.app.PictureInPictureModeChangedInfo
import androidx.core.util.Consumer
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.moviepilot.designsystem.ExpressiveDockAction
import com.moviepilot.designsystem.ExpressiveGroupedActionDock
import com.moviepilot.designsystem.ExpressiveMorphingPlayButton
import com.moviepilot.designsystem.ExpressiveWavySlider
import com.moviepilot.designsystem.LocalAppearanceStore
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.designsystem.contrastingForeground
import com.moviepilot.media.danmaku.DanmakuManualMatchBottomSheet
import com.moviepilot.media.danmaku.DanmakuOverlayView
import com.moviepilot.media.danmaku.DanmakuPreferencesStore
import com.moviepilot.media.danmaku.DanmakuSettingsBottomSheet
import com.moviepilot.media.bluray.BlurayKey
import com.moviepilot.media.bluray.BlurayMainPlayback
import com.moviepilot.media.bluray.BlurayPlaybackSession
import com.moviepilot.media.bluray.BlurayPlaybackSessions
import com.moviepilot.media.engine.EngineTrackItem
import com.moviepilot.media.engine.ExoPlaybackEngine
import com.moviepilot.media.engine.LocalPlaybackControl
import com.moviepilot.media.engine.MpvPlaybackEngine
import com.moviepilot.media.engine.VideoPlaybackEngine
import androidx.media3.ui.PlayerView
import com.moviepilot.media.playinfo.PlaybackBadgeStyle
import com.moviepilot.media.playinfo.PlaybackCodecSplash
import com.moviepilot.media.playinfo.PlaybackInfoOverlay
import com.moviepilot.media.playinfo.applyingSections
import com.moviepilot.media.playinfo.forPlaybackInfo
import com.moviepilot.media.playinfo.playbackSplashAllowed
import com.moviepilot.media.playinfo.rememberPlaybackInfoSnapshot
import com.moviepilot.media.playinfo.splashAccent
import com.moviepilot.media.playinfo.splashAlignment
import com.moviepilot.rustbridge.DanmakuEpisodeCandidateDto
import com.moviepilot.rustbridge.MediaServerSourceDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.NativeSecretStore
import com.moviepilot.rustbridge.PlaybackRouteDto
import com.moviepilot.rustbridge.PlaybackSyncSessionTracker
import com.moviepilot.rustbridge.RustCoreBridge
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs
import kotlin.math.roundToInt

/** 播放器外挂字幕描述项。 */
data class SubtitleTrackItem(
    val id: String,
    val title: String,
    val language: String,
    val url: String,
)

/** 播放队列延迟解析规格：支持已解析直链、音乐库元数据匹配及媒体服务器条目实时拉流。 */
sealed interface QueueTrackSpec {
    /** 已具备可播放 URL 的直链条目。 */
    data class DirectUrl(val url: String) : QueueTrackSpec

    /** 音乐曲目查询规格（按曲名/艺人/专辑向 `/api/v1/mediaserver/stream-info/music` 延迟匹配）。 */
    data class MusicQuery(
        val title: String,
        val artist: String? = null,
        val album: String? = null,
    ) : QueueTrackSpec

    /** 媒体服务器音视频条目规格（按 `itemId` 与 `server` 延迟调用 `/api/v1/mediaserver/stream-info`）。 */
    data class MediaServerItem(
        val itemId: String,
        val server: String,
        val mediaSourceId: String? = null,
    ) : QueueTrackSpec
}

/** 跨端统一音视频播放清单项（支持鉴权流、外挂字幕、LRC 同步歌词、进度续播、延迟解析队列与播前选轨）。 */
data class MediaPlaybackRequest(
    val url: String,
    val title: String,
    val subtitle: String = "",
    val albumTitle: String = "",
    val artworkUrl: String? = null,
    val artworkBytes: ByteArray? = null,
    val isAudio: Boolean = false,
    val lyricsLrc: String? = null,
    val headers: Map<String, String> = emptyMap(),
    val sameOriginHeaders: Map<String, String> = emptyMap(),
    val streamHeaders: Map<String, String> = emptyMap(),
    val proxyFallbackUrl: String? = null,
    val activeRouteKind: String = "",
    val fallbackRoutes: List<PlaybackRouteDto> = emptyList(),
    val originUrl: String = "",
    val allowSelfSignedTls: Boolean = false,
    val itemId: String = "",
    val server: String = "",
    val serverType: String = "",
    val mediaSourceId: String = "",
    val playSessionId: String? = null,
    val playbackLease: com.moviepilot.rustbridge.LocalPlaybackLease? = null,
    val progressSyncMode: String? = null,
    val resumePositionMs: Long = 0L,
    val subtitles: List<SubtitleTrackItem> = emptyList(),
    /** 蓝光 MPLS STN 解析出的音轨展示文案，按内嵌轨道顺序对齐。 */
    val audioTrackLabels: List<String> = emptyList(),
    /** 蓝光 MPLS STN 解析出的字幕展示文案，按内嵌轨道顺序对齐。 */
    val subtitleTrackLabels: List<String> = emptyList(),
    /** 蓝光原盘播放：播放器“更多”菜单展示虚拟遥控器。 */
    val isBlurayDisc: Boolean = false,
    /** 蓝光主正片；特典只做纯本地播放，不记录续播、不回传播放进度。 */
    val blurayMainFeature: Boolean = false,
    /** 由播放器独占并负责关闭的完整光盘列表。 */
    val blurayMainPlayback: BlurayMainPlayback? = null,
    /** 远程原盘指定的播放列表编号，缺省时按主标题播放。 */
    val discPlaylist: Int? = null,
    /** 原生蓝光菜单会话 id；非空时播放器把 libbluray 的 IG/PG 层叠在视频画面上。 */
    val blurayMenuSessionId: String = "",
    /** 当前播放的是菜单画面本身（背景视频 + IG 按钮），而不是正片。 */
    val blurayMenuMode: Boolean = false,
    val chapters: List<PlaybackChapterDto> = emptyList(),
    val queue: List<MediaPlaybackRequest> = emptyList(),
    val queueIndex: Int = 0,
    val partGroupId: String? = null,
    val partDurationMs: Long? = null,
    val episodeDurationMs: Long = 0L,
    val requestedPartItemId: String? = null,
    val initialPositionMsOverride: Long? = null,
    val lazySpec: QueueTrackSpec? = null,
    val isSessionBound: Boolean = true,
    val tempFilePath: String? = null,
    val externalPlayUrl: String? = null,
    /** 本次由用户明确选择外部播放器；统一交由根播放入口处理，回退内播时不再重复外跳。 */
    val externalPlaybackRequested: Boolean = false,
    val videoSpec: PlaybackVideoSpec? = null,
    val audioCommentary: Boolean? = null,
    val subtitleForced: Boolean? = null,
    val manualAudio: Boolean = false,
    val manualSubtitle: Boolean = false,
    val inheritedTracks: Boolean = false,
    val preferredAudioLang: String? = null,
    val preferredAudioIndex: Int? = null,
    val preferredSubtitleId: String? = null,
    val preferredSubtitleLang: String? = null,
    val disableSubtitles: Boolean = false,
    /** 蓝光导航进入正片时，优先保留导航里选的内嵌字幕，不自动抢选外挂字幕。 */
    val preferDiscSubtitle: Boolean = false,
    val danmakuEnabled: Boolean = false,
    val seriesName: String? = null,
    val seasonNumber: Int? = null,
    val episodeNumber: Int? = null,
    val year: Int? = null,
    val tmdbId: String? = null,
    /** 清单中的 STRM 实际指向 ISO，即便当前是无后缀的代理地址。 */
    val isoHint: Boolean = false,
    /** 无文件名时仍保留指针来源，以便在中转线路上探测卷标。 */
    val probeDisc: Boolean = false,
    /** 蓝光本机地址每次都会变化，进度仍绑定到替换前的媒体。 */
    val originalResumeId: String? = null,
    val fileName: String? = null,
    val fileSize: Long? = null,
) {
    /** 自有库在无章节时生成定时预览图，保留拖动预览，避免把每个采样点当成可跳转的章节。 */
    internal val navigationChapters: List<PlaybackChapterDto> =
        if (isAccountLibrary(server, serverType)) {
            chapters.filterNot {
                it.previewOnly ?: (it.startMs >= 0 && it.title == "预览 ${it.startMs / 60_000L} 分钟")
            }
        } else chapters

    /** 菜单背景和特典与正片共用来源，不能读写正片断点或触发自动连播。 */
    internal val isSupplementalDiscTitle: Boolean
        get() = blurayMenuMode || (isBlurayDisc && !blurayMainFeature)

    /** 有导航会话的标题放完应返回原盘菜单。 */
    internal val canAdvanceEpisodes: Boolean
        get() = !isAudio && !isSupplementalDiscTitle && blurayMenuSessionId.isBlank()

    /** 切换原盘标题时重新解析同一媒体版本，不能沿用上一个环回地址、章节或轨道编号。 */
    internal fun forDiscPlaylist(id: Int): MediaPlaybackRequest = copy(
        url = "", isBlurayDisc = false, blurayMainFeature = false, blurayMainPlayback = null,
        discPlaylist = id, initialPositionMsOverride = 0L, resumePositionMs = 0L,
        playSessionId = null, chapters = emptyList(), subtitles = emptyList(),
        audioTrackLabels = emptyList(), subtitleTrackLabels = emptyList(),
        preferredAudioIndex = null, preferredSubtitleId = null, externalPlayUrl = null,
        streamHeaders = emptyMap(), fallbackRoutes = emptyList(), proxyFallbackUrl = null,
        lazySpec = QueueTrackSpec.MediaServerItem(itemId, server, mediaSourceId.ifBlank { null }),
    )

    /** 用于本地续播存储的稳定资源标识（优先 `itemId`，无 `itemId` 时采用文件路径或流地址）。 */
    val localResumeId: String
        get() = originalResumeId ?: itemId.ifBlank { tempFilePath?.takeIf { it.isNotBlank() } ?: url }
}

/** 简易 LRC 同步歌词行。 */
data class LrcLine(val timeMs: Long, val text: String)

private val LRC_TIMESTAMP_REGEX = Regex("""\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?]""")
private val LRC_OFFSET_REGEX = Regex("""^\[offset:([+-]?\d+)]$""", RegexOption.IGNORE_CASE)

/**
 * 解析 LRC 同步歌词文本：
 * 完整支持单行多时间戳（如 `[00:12.34][01:45.67]副歌歌词`）、2~3 位毫秒及全局 `[offset:+/-ms]` 偏移标签。
 */
fun parseLrcLyrics(raw: String?): List<LrcLine> {
    if (raw.isNullOrBlank()) return emptyList()
    var globalOffsetMs = 0L
    val parsed = mutableListOf<LrcLine>()
    for (rawLine in raw.lines()) {
        val trimmed = rawLine.trim()
        if (trimmed.isEmpty()) continue
        val offsetMatch = LRC_OFFSET_REGEX.matchEntire(trimmed)
        if (offsetMatch != null) {
            globalOffsetMs = offsetMatch.groupValues[1].toLongOrNull() ?: 0L
            continue
        }
        val matches = LRC_TIMESTAMP_REGEX.findAll(trimmed).toList()
        if (matches.isEmpty()) continue
        // 仅提取行首连续的时间标签序列，保留歌词正文
        var cursor = 0
        val lineTimes = mutableListOf<Long>()
        for (m in matches) {
            if (m.range.first != cursor) break
            val min = m.groupValues[1].toLongOrNull() ?: 0L
            val sec = m.groupValues[2].toLongOrNull() ?: 0L
            val fracRaw = m.groupValues[3]
            val fracMs = if (fracRaw.isEmpty()) {
                0L
            } else {
                fracRaw.padEnd(3, '0').take(3).toLongOrNull() ?: 0L
            }
            lineTimes += (min * 60_000L + sec * 1_000L + fracMs + globalOffsetMs).coerceAtLeast(0L)
            cursor = m.range.last + 1
        }
        if (lineTimes.isEmpty()) continue
        val lyricText = trimmed.substring(cursor).trim()
        if (lyricText.isEmpty()) continue
        for (t in lineTimes) {
            parsed += LrcLine(timeMs = t, text = lyricText)
        }
    }
    return parsed.sortedBy { it.timeMs }
}

/** 格式化毫秒时长为 `MM:SS` 或 `H:MM:SS`。 */
fun formatDurationMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    val h = totalSec / 3600
    val m = (totalSec % 3600) / 60
    val s = totalSec % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%02d:%02d".format(m, s)
}

/** 格式化媒体服务器播放方式描述（供右上角弹出菜单展示，不占用顶部标题空间）。 */
private fun formatPlaybackRouteSummary(routeKind: String): String? = when (routeKind) {
    "emby_hls" -> "Emby 转码 · HLS"
    "server_lan" -> "直流播放 · 局域网直连"
    "server_wan" -> "直流播放 · 外网直连"
    "strm_direct" -> "直流播放 · STRM 直链"
    "mp_proxy" -> "非直流播放 · 后台中转"
    else -> null
}


/** 播放器内可手动添加的外挂字幕格式（MPV 全量支持）。 */
private val LOCAL_SUBTITLE_EXTENSIONS = setOf(
    "ass", "ssa", "srt", "vtt", "sub", "sup", "idx", "smi", "sami", "ttml", "dfxp", "mpl2",
)

/** 从字幕文件名粗略推断语言，用于轨道标签与偏好匹配。 */
private fun guessLocalSubtitleLanguage(fileName: String): String {
    val lower = fileName.lowercase()
    return when {
        "chs" in lower || "sc" in lower || "简" in lower || "zh-cn" in lower -> "zh"
        "cht" in lower || "tc" in lower || "繁" in lower || "zh-tw" in lower -> "zh"
        "chi" in lower || "zho" in lower || "zh" in lower -> "zh"
        "eng" in lower || ".en." in lower || "-en" in lower -> "en"
        "jpn" in lower || "jp" in lower || "日" in lower -> "ja"
        "kor" in lower || "kr" in lower || "韩" in lower -> "ko"
        else -> "und"
    }
}

/** 从封面提取的播放器背景、文字及控件配色。 */
@Immutable
private data class PlayerExpressivePalette(
    val canvas: Color,
    val accent: Color,
    val onAccent: Color,
    val dock: Color,
    val buttonBg: Color,
) {
    /** 自动按播放器底色亮度派生的高对比主前景色。 */
    val onCanvas: Color get() = canvas.contrastingForeground()
    /** 自动按播放器按键底色亮度派生的高对比图标色。 */
    val onButtonBg: Color get() = buttonBg.contrastingForeground()
    /** 自动按播放器底坞底色亮度派生的高对比图标色。 */
    val onDock: Color get() = dock.contrastingForeground()
}

/**
 * 播放封面动态取色引擎（纯 Kotlin 零额外依赖）：
 * 从当前播放封面采样主色相，合成深丝绒底色 + 柔和粉彩高光主色 + 沉入式胶囊坞色，平滑过渡切换。
 */
@Composable
private fun rememberArtworkPlayerPalette(
    artworkUrl: String?,
    artworkBytes: ByteArray? = null,
): PlayerExpressivePalette {
    val colors = LocalMoviePilotColors.current
    val store = LocalAppearanceStore.current
    val context = LocalContext.current
    val fallback = remember(colors) {
        PlayerExpressivePalette(
            canvas = colors.playerTint,
            accent = colors.playerAccent,
            onAccent = colors.playerOnAccent,
            dock = colors.playerDock,
            buttonBg = colors.playerButtonBg,
        )
    }
    val bytesKey = artworkBytes?.size ?: 0
    var extracted by remember(artworkUrl, bytesKey, fallback, store.albumArtDynamicColor) {
        mutableStateOf(fallback)
    }

    LaunchedEffect(artworkUrl, bytesKey, store.albumArtDynamicColor) {
        val hasUrl = !artworkUrl.isNullOrBlank()
        val hasBytes = artworkBytes != null && artworkBytes.isNotEmpty()
        if (!store.albumArtDynamicColor || (!hasUrl && !hasBytes)) {
            extracted = fallback
            return@LaunchedEffect
        }
        val derived = withContext(Dispatchers.IO) {
            runCatching {
                val bmp: Bitmap? = if (hasUrl) {
                    val loader = context.imageLoader
                    val req = ImageRequest.Builder(context)
                        .data(artworkUrl)
                        .size(48)
                        .allowHardware(false)
                        .build()
                    val res = loader.execute(req) as? SuccessResult
                    (res?.drawable as? BitmapDrawable)?.bitmap
                } else {
                    val opts = BitmapFactory.Options().apply { inSampleSize = 4 }
                    BitmapFactory.decodeByteArray(artworkBytes, 0, artworkBytes!!.size, opts)
                }
                bmp?.let { derivePaletteFromBitmap(it) }
            }.getOrNull()
        }
        extracted = derived ?: fallback
    }

    val reduceMotion = rememberReduceMotion()
    val paletteAnimMs = if (reduceMotion) 0 else 420
    val animCanvas by animateColorAsState(extracted.canvas, tween(paletteAnimMs), label = "playerCanvas")
    val animAccent by animateColorAsState(extracted.accent, tween(paletteAnimMs), label = "playerAccent")
    val animOnAccent by animateColorAsState(extracted.onAccent, tween(paletteAnimMs), label = "playerOnAccent")
    val animDock by animateColorAsState(extracted.dock, tween(paletteAnimMs), label = "playerDock")
    val animBtn by animateColorAsState(extracted.buttonBg, tween(paletteAnimMs), label = "playerBtn")
    return PlayerExpressivePalette(animCanvas, animAccent, animOnAccent, animDock, animBtn)
}

/** 从有效封面像素提取主色并生成相互协调的前景色与背景色。 */
private fun derivePaletteFromBitmap(bitmap: Bitmap): PlayerExpressivePalette? {
    val hsv = FloatArray(3)
    var bestHue = -1f
    var bestScore = 0f
    val stepX = (bitmap.width / 12).coerceAtLeast(1)
    val stepY = (bitmap.height / 12).coerceAtLeast(1)
    var y = 0
    while (y < bitmap.height) {
        var x = 0
        while (x < bitmap.width) {
            val px = bitmap.getPixel(x, y)
            if (AndroidColor.alpha(px) > 180) {
                AndroidColor.colorToHSV(px, hsv)
                val sat = hsv[1]
                val v = hsv[2]
                val score = sat * (1f - abs(v - 0.55f))
                if (sat > 0.22f && v > 0.16f && v < 0.94f && score > bestScore) {
                    bestScore = score
                    bestHue = hsv[0]
                }
            }
            x += stepX
        }
        y += stepY
    }
    if (bestHue < 0f) return null
    /** 将修正后的色相、饱和度和明度转为界面颜色。 */
    fun hsvColor(h: Float, s: Float, v: Float): Color =
        Color(AndroidColor.HSVToColor(floatArrayOf(h, s.coerceIn(0f, 1f), v.coerceIn(0f, 1f))))

    return PlayerExpressivePalette(
        canvas = hsvColor(bestHue, 0.58f, 0.34f),
        accent = hsvColor(bestHue, 0.22f, 0.94f),
        onAccent = hsvColor(bestHue, 0.72f, 0.28f),
        dock = hsvColor(bestHue, 0.66f, 0.22f),
        buttonBg = hsvColor(bestHue, 0.48f, 0.43f),
    )
}

/** 将内核轨道与外部轨道统一为可展示和选择的条目。 */
private data class ResolvedTrackChoice(
    val label: String,
    val language: String?,
    val trackId: String?,
    val trackIndex: Int,
    val selected: Boolean,
    val externalSub: SubtitleTrackItem? = null,
    val isLoading: Boolean = false,
    val isFailed: Boolean = false,
    /** 是否为盘内内嵌字幕；蓝光导航进入正片时这类轨道只允许在盘内菜单切换。 */
    val isEmbedded: Boolean = false,
    /** 关闭字幕的伪轨道，抽屉里与「添加字幕」并列显示。 */
    val isDisable: Boolean = false,
)

/** 画面模式的顺序与 MPV 缩放策略一致（保留索引 2 拉伸模式以兼容历史配置）。 */
private val VIDEO_RESIZE_MODES = listOf("自适应", "铺满裁剪", "拉伸填充")

/** 快捷画面比例按钮仅在等比适应（0）与等比铺满裁剪（1）之间切换，不进入拉伸变形。 */
internal fun nextQuickVideoResizeMode(currentIndex: Int): Int = if (currentIndex == 1) 0 else 1

/** 仅在片尾最后 15 秒触发下一集提示卡；30 秒以内短视频按 85% 进度兜底，避免长片提前数分钟弹出。 */
internal fun shouldShowVideoUpNext(positionMs: Long, durationMs: Long): Boolean {
    if (durationMs <= 10_000L || positionMs <= 0L) return false
    val remainingMs = durationMs - positionMs
    if (remainingMs <= 0L) return false
    return if (durationMs >= 30_000L) {
        remainingMs in 1L..15_000L
    } else {
        (positionMs.toFloat() / durationMs.toFloat()) >= 0.85f || remainingMs in 1L..3_500L
    }
}

/** 支持的全量倍速档位（与播放偏好页一致）。 */
val PLAYER_SUPPORTED_SPEEDS: List<Float> = listOf(0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f)

/** TV 端「更多播放选项」右侧抽屉的页面层级。 */
internal enum class TvMoreDrawerPage {
    Root,
    DiscTitles,
    Output,
    SecondarySub,
    Sources,
    Quality,
    SkipIntroOutro,
}

/** TV 端抽屉逐级返回的纯状态决策结果，便于单测验证。 */
internal enum class TvSheetBackStep {
    None,
    CloseSubtitleSettings,
    MoreSecondarySubToOutput,
    MoreSubpageToRoot,
    ReturnChildSheetToMore,
    DismissAllSheets,
}

/** 根据当前面板与二级页状态，决定 TV 遥控返回键的下一层级。 */
internal fun resolveTvSheetBackStep(
    anySheetOpen: Boolean,
    showSubtitleSheet: Boolean,
    showSubtitleSettings: Boolean,
    showTopMoreMenu: Boolean,
    moreDrawerPage: TvMoreDrawerPage,
    returnToMoreOnSheetBack: Boolean,
    isMoreChildSheetOpen: Boolean,
): TvSheetBackStep = when {
    !anySheetOpen -> TvSheetBackStep.None
    showSubtitleSheet && showSubtitleSettings -> TvSheetBackStep.CloseSubtitleSettings
    showTopMoreMenu && moreDrawerPage == TvMoreDrawerPage.SecondarySub -> TvSheetBackStep.MoreSecondarySubToOutput
    showTopMoreMenu && moreDrawerPage != TvMoreDrawerPage.Root -> TvSheetBackStep.MoreSubpageToRoot
    returnToMoreOnSheetBack && isMoreChildSheetOpen -> TvSheetBackStep.ReturnChildSheetToMore
    else -> TvSheetBackStep.DismissAllSheets
}

/** 切换片源时保留播放界面状态，方向锁独立于系统自动旋转。 */
@Stable
private class PlayerUiPersistentState(
    initialResizeMode: Int,
    initialOrientation: Int,
    initialInPip: Boolean,
    initialShuffle: Boolean,
    initialRepeatMode: Int,
    initialDanmakuVisible: Boolean,
) {
    // 起播直接进入沉浸态：控制层默认隐藏，用户点击画面后再唤出；蓝光续播提示独立显示。
    var controlsVisible by mutableStateOf(false)
    var lastInteractionTick by mutableLongStateOf(System.currentTimeMillis())
    var isLocked by mutableStateOf(false)
    var showRemainingTime by mutableStateOf(false)
    var isLongPressBoost by mutableStateOf(false)
    /** 蓝光切轨期间常驻的提示，独立于 hudMessage，避免 1.4 秒自动消失提前撤掉。 */
    var trackSwitchNotice by mutableStateOf<String?>(null)
    var resizeModeIndex by mutableIntStateOf(initialResizeMode)
    var localShuffle by mutableStateOf(initialShuffle)
    var localRepeatMode by mutableIntStateOf(initialRepeatMode)
    var showLyricsView by mutableStateOf(false)
    var showQueueSheet by mutableStateOf(false)
    var showSubtitleSheet by mutableStateOf(false)
    var showSubtitleSettings by mutableStateOf(false)
    var showAudioTrackSheet by mutableStateOf(false)
    var showSpeedSheet by mutableStateOf(false)
    var showCastSheet by mutableStateOf(false)
    var showTopMoreMenu by mutableStateOf(false)
    var moreDrawerPage by mutableStateOf(TvMoreDrawerPage.Root)
    var returnToMoreOnSheetBack by mutableStateOf(false)
    var moreReturnFocusKey by mutableStateOf<String?>(null)
    var showPlaybackInfo by mutableStateOf(false)
    var showChapterSheet by mutableStateOf(false)
    var showBlurayRemote by mutableStateOf(false)
    var showDanmakuSettingsSheet by mutableStateOf(false)
    var showDanmakuMatchSheet by mutableStateOf(false)
    var hudMessage by mutableStateOf<String?>(null)
    var tracksVersion by mutableIntStateOf(0)
    var danmakuVisible by mutableStateOf(initialDanmakuVisible)
    var danmakuOverlayRef by mutableStateOf<DanmakuOverlayView?>(null)
    var danmakuPrefsVersion by mutableIntStateOf(0)
    var videoAspectRatio by mutableStateOf(Rational(16, 9))
    var preLockOrientation by mutableIntStateOf(initialOrientation)
    var isInPipMode by mutableStateOf(initialInPip)
    var draggingProgress by mutableFloatStateOf(-1f)

    val anySheetOpen: Boolean
        get() = showQueueSheet || showSubtitleSheet || showAudioTrackSheet ||
            showSpeedSheet || showCastSheet || showTopMoreMenu ||
            showChapterSheet || showDanmakuSettingsSheet || showDanmakuMatchSheet ||
            showBlurayRemote || showPlaybackInfo

    val isMoreChildSheetOpen: Boolean
        get() = showSpeedSheet || showChapterSheet || showPlaybackInfo ||
            showDanmakuSettingsSheet || showDanmakuMatchSheet

    /** 更新交互时间，菜单或拖动期间延后自动隐藏控制栏。 */
    fun bumpInteraction() {
        lastInteractionTick = System.currentTimeMillis()
    }

    /** TV 端按遥控返回键时逐级回退二级页或子面板，避免一步关闭整个菜单。 */
    fun handleTvSheetBack(): Boolean {
        return when (
            resolveTvSheetBackStep(
                anySheetOpen = anySheetOpen,
                showSubtitleSheet = showSubtitleSheet,
                showSubtitleSettings = showSubtitleSettings,
                showTopMoreMenu = showTopMoreMenu,
                moreDrawerPage = moreDrawerPage,
                returnToMoreOnSheetBack = returnToMoreOnSheetBack,
                isMoreChildSheetOpen = isMoreChildSheetOpen,
            )
        ) {
            TvSheetBackStep.None -> false
            TvSheetBackStep.CloseSubtitleSettings -> {
                showSubtitleSettings = false
                bumpInteraction()
                true
            }
            TvSheetBackStep.MoreSecondarySubToOutput -> {
                moreDrawerPage = TvMoreDrawerPage.Output
                bumpInteraction()
                true
            }
            TvSheetBackStep.MoreSubpageToRoot -> {
                moreDrawerPage = TvMoreDrawerPage.Root
                bumpInteraction()
                true
            }
            TvSheetBackStep.ReturnChildSheetToMore -> {
                showSpeedSheet = false
                showChapterSheet = false
                showPlaybackInfo = false
                showDanmakuSettingsSheet = false
                showDanmakuMatchSheet = false
                returnToMoreOnSheetBack = false
                moreDrawerPage = TvMoreDrawerPage.Root
                showTopMoreMenu = true
                bumpInteraction()
                true
            }
            TvSheetBackStep.DismissAllSheets -> {
                dismissSheetsOnPipEnter()
                bumpInteraction()
                true
            }
        }
    }

    /** 进入画中画前关闭当前面板。 */
    fun dismissSheetsOnPipEnter() {
        showTopMoreMenu = false
        moreDrawerPage = TvMoreDrawerPage.Root
        returnToMoreOnSheetBack = false
        moreReturnFocusKey = null
        showChapterSheet = false
        showSubtitleSheet = false
        showSubtitleSettings = false
        showAudioTrackSheet = false
        showQueueSheet = false
        showSpeedSheet = false
        showCastSheet = false
        showDanmakuSettingsSheet = false
        showDanmakuMatchSheet = false
        showBlurayRemote = false
        showPlaybackInfo = false
    }
}

/** 保存单次播放会话的内核、进度与轨道状态，切换会话时整体重建。 */
@Stable
private class PlayerSessionState(
    request: MediaPlaybackRequest,
    bestInitialResumeMs: Long,
    initialExternalSubKey: String? = null,
    blurayResumePromptMs: Long? = null,
) {
    var embeddedAudioMeta by mutableStateOf<ResolvedEmbeddedAudioMetadata?>(null)
    val activeStreamRouteRef: AtomicReference<Pair<String, Map<String, String>>> =
        AtomicReference(request.url to request.streamHeaders)
    /** 同一媒体切换画质和线路时也要失效上一条流的统计与计时。 */
    var playbackInfoGeneration by mutableIntStateOf(0)

    /** 等待新片源就绪后再采集真实的分辨率和解码信息。 */
    fun invalidatePlaybackInfo() {
        playbackInfoGeneration++
        videoReadyForControls = false
        decodedSize = ""
    }

    var videoQueue by mutableStateOf(request.queue)
    var currentRouteKind by mutableStateOf(request.activeRouteKind)
    var embyQuality by mutableStateOf(EmbyQuality.ORIGINAL)
    var decodedSize by mutableStateOf("")
    var qualityError by mutableStateOf("")
    var qualitySwitchJob: Job? = null
    var sourceSwitchJob: Job? = null
    var availableMediaSources by mutableStateOf<List<MediaServerSourceDto>>(emptyList())
    var discMenuJob: Job? = null
    var directUrl = request.url
    var directHeaders = request.streamHeaders
    var encodingUsed = false
    var refreshedTracker: PlaybackSyncSessionTracker? = null
    val supportsEmbyQuality = request.serverType.equals("emby", true) && !request.isAudio &&
        !request.isBlurayDisc && request.activeRouteKind in setOf("server_lan", "server_wan") &&
        request.streamHeaders.any { it.key.equals("X-Emby-Token", true) && it.value.isNotBlank() } &&
        embyQualityUrl(request.url, EmbyQuality.HD, "") != null
    var startPositionMs by mutableLongStateOf(bestInitialResumeMs)
    var playbackLoadFailed by mutableStateOf(false)
    /** 活动内核完成初始加载后才展示视频播放控件。 */
    var videoReadyForControls by mutableStateOf(false)
    /** 蓝光正片/特典自然播完，等待回到盘内顶层菜单。 */
    var blurayTitleEnded by mutableStateOf(false)
    var mpvAudioTracks by mutableStateOf<List<EngineTrackItem>>(emptyList())
    var mpvSubtitleTracks by mutableStateOf<List<EngineTrackItem>>(emptyList())
    /** 播放器内字幕时间差（秒）；每次播放重置，由 MPV 调整。 */
    var subtitleDelaySeconds by mutableFloatStateOf(0f)
    var positionMs by mutableLongStateOf(bestInitialResumeMs.coerceAtLeast(0L))
    var durationMs by mutableLongStateOf(request.blurayMainPlayback?.durationMs ?: 1L)
    var activePreferredAudioLang by mutableStateOf(request.preferredAudioLang)
    var activePreferredSubtitleLang by mutableStateOf(request.preferredSubtitleLang)
    var activeDisableSubtitles by mutableStateOf(request.disableSubtitles)
    var audioCommentary = request.audioCommentary
    var subtitleForced = request.subtitleForced
    val prefetchedSubtitles = mutableStateMapOf<String, PrefetchedSubtitle>()
    /** 用户在播放器里临时添加的本地字幕（文件选择器导入），按轨道 id 保存。 */
    val localSubtitles = mutableStateMapOf<String, SubtitleTrackItem>()
    var selectedExternalSubKey by mutableStateOf(initialExternalSubKey)
    var loadingExternalSubKey by mutableStateOf<String?>(null)
    var failedExternalSubKey by mutableStateOf<String?>(null)
    var startupSubtitleGateReady by mutableStateOf(initialExternalSubKey == null)
    var activeSubtitleJob: Job? = null
    var resumeBannerPositionMs by mutableStateOf(
        bestInitialResumeMs.takeIf { it > LocalPlaybackHistoryStore.MIN_RESUME_POSITION_MS },
    )
    /** 蓝光主正片：默认从头播，顶部询问是否跳到上次位置。 */
    var blurayResumePromptMs by mutableStateOf(blurayResumePromptMs)
    var upNextCancelled by mutableStateOf(false)
    var autoAdvancedTriggered by mutableStateOf(false)
    var mpvEngineHolder by mutableStateOf<VideoPlaybackEngine?>(null)
    var engineFallbackToMpv by mutableStateOf(false)
    var engineOverride by mutableStateOf<String?>(null)
    var engineResumeMs by mutableLongStateOf(0L)
    var mpvFallbackRoutes: ArrayDeque<PlaybackRouteDto> = buildFallbackRoutesDeque(request)
}

/** 记录本集弹幕来源、匹配结果与时间偏移量。 */
@Stable
private class VideoDanmakuSessionState {
    var rawJson by mutableStateOf<String?>(null)
    var episodeId by mutableStateOf<Long?>(null)
    var animeId by mutableStateOf<Long?>(null)
    var animeTitle by mutableStateOf<String?>(null)
    var episodeTitle by mutableStateOf<String?>(null)
    var candidates by mutableStateOf<List<DanmakuEpisodeCandidateDto>>(emptyList())
    var fromBinding by mutableStateOf(false)
    var shiftMs by mutableIntStateOf(0)
    var totalCount by mutableIntStateOf(0)
}

/** 按清单顺序收集备用线路，兼容旧版单个代理地址。 */
private fun buildFallbackRoutesDeque(request: MediaPlaybackRequest): ArrayDeque<PlaybackRouteDto> =
    ArrayDeque<PlaybackRouteDto>().apply {
        request.fallbackRoutes.forEach { addLast(it) }
        val legacyFallback = request.proxyFallbackUrl
        if (!legacyFallback.isNullOrBlank() && legacyFallback != request.url && none { it.url == legacyFallback }) {
            addLast(
                PlaybackRouteDto(
                    kind = "mp_proxy",
                    url = legacyFallback,
                    priority = 100,
                    requiresSameOriginAuth = true,
                ),
            )
        }
    }

/** 协调同一播放会话的解码器、进度与面板操作，不因界面布局改变而重启。 */
@OptIn(UnstableApi::class)
@Stable
private class PlayerRuntimeController(
    val context: Context,
    val request: MediaPlaybackRequest,
    val ownsPlayer: Boolean,
    val instanceUrl: String,
    val repository: MoviePilotRepository?,
    val playbackPrefs: PlaybackPreferencesStore,
    val localHistoryStore: LocalPlaybackHistoryStore,
    val ui: PlayerUiPersistentState,
    val session: PlayerSessionState,
    val audioPlayer: Player?,
    val speeds: List<Float>,
    private val isPlayingState: MutableState<Boolean>,
    private val speedIndexState: MutableIntState,
    private val hasEmittedVideoStartState: MutableState<Boolean>,
    private val videoSyncTracker: PlaybackSyncSessionTracker,
    private val latestReportProgressState: State<((Long, Long, Boolean, String) -> Unit)?>,
    private val latestSwitchRequestState: State<((MediaPlaybackRequest) -> Unit)?>,
    private val latestCloseState: State<() -> Unit>,
    private val latestMetadataEnrichedState: State<((MediaPlaybackRequest) -> Unit)?>,
    val subtitlePrefetcher: SubtitlePrefetcher? = null,
    val playerScope: CoroutineScope,
) {
    private val trackOwner = repository?.session?.value as? com.moviepilot.rustbridge.SessionState.Authenticated

    var isPlaying: Boolean
        get() = isPlayingState.value
        set(value) {
            isPlayingState.value = value
        }

    var speedIndex: Int
        get() = speedIndexState.intValue
        set(value) {
            speedIndexState.intValue = value
        }

    var hasEmittedVideoStart: Boolean
        get() = hasEmittedVideoStartState.value
        set(value) {
            hasEmittedVideoStartState.value = value
        }

    val hasPrevVideoEpisode: Boolean
        get() = request.canAdvanceEpisodes && request.queue.size > 1 && request.queueIndex > 0

    val hasNextVideoEpisode: Boolean
        get() = request.canAdvanceEpisodes && request.queueIndex + 1 < session.videoQueue.size

    val nextVideoEpisode: MediaPlaybackRequest?
        get() = if (hasNextVideoEpisode) session.videoQueue.getOrNull(request.queueIndex + 1) else null

    val currentSelectedSpeed: Float
        get() = speeds[speedIndex.coerceIn(0, speeds.lastIndex)]

    /** 把补全后的音频元数据交回当前播放请求的持有者。 */
    fun notifyMetadataEnriched(enriched: MediaPlaybackRequest) {
        latestMetadataEnrichedState.value?.invoke(enriched)
    }

    /** 后台音频由根窗口托管，视频由本页托管。 */
    fun activeCurrentPositionMs(): Long =
        audioPlayer?.currentPosition ?: session.mpvEngineHolder?.positionMs ?: session.positionMs

    /** 原盘以完整播放列表时长为准。 */
    fun activeDurationMs(): Long = request.blurayMainPlayback?.durationMs
        ?: audioPlayer?.duration ?: session.mpvEngineHolder?.durationMs ?: session.durationMs

    /** 读取当前媒体会话的实际状态。 */
    fun activeIsPlaying(): Boolean = audioPlayer?.isPlaying ?: session.mpvEngineHolder?.isPlaying ?: isPlaying

    /** 恢复当前会话，失败时重试同一地址。 */
    fun activePlay() {
        audioPlayer?.let { it.play(); return }
        if (session.playbackLoadFailed) {
            session.playbackLoadFailed = false
            val curRoute = session.activeStreamRouteRef.get()
            session.mpvEngineHolder?.reloadWithRoute(curRoute.first, curRoute.second)
        } else {
            session.mpvEngineHolder?.play()
        }
    }

    /** 暂停当前会话实际使用的播放内核。 */
    fun activePause() {
        audioPlayer?.pause() ?: session.mpvEngineHolder?.pause()
    }

    /** 将同一次定位同步到当前内核、服务端进度和弹幕。 */
    fun activeSeekTo(targetMs: Long) {
        val clamped = targetMs.coerceIn(0L, request.blurayMainPlayback?.durationMs ?: Long.MAX_VALUE)
        audioPlayer?.seekTo(clamped) ?: session.mpvEngineHolder?.seekTo(clamped)
        session.positionMs = clamped
        if (!request.isAudio) dispatchVideoSync("seek", posOverrideMs = clamped)
        ui.danmakuOverlayRef?.syncPlayback(
            positionMs = clamped,
            playing = activeIsPlaying(),
            rate = currentSelectedSpeed,
            inPip = ui.isInPipMode,
        )
    }

    /** 同步调整播放内核和弹幕的时间倍率。 */
    fun activeSetSpeed(spd: Float) {
        audioPlayer?.setPlaybackSpeed(spd) ?: session.mpvEngineHolder?.setSpeed(spd)
        ui.danmakuOverlayRef?.syncPlayback(
            positionMs = activeCurrentPositionMs(),
            playing = activeIsPlaying(),
            rate = spd,
            inPip = ui.isInPipMode,
        )
    }

    /** 本地续播只记录普通视频与蓝光主正片；菜单背景、特典不写。 */
    fun recordResumeHistory(positionMs: Long, durationMs: Long) {
        if (request.isSupplementalDiscTitle) return
        localHistoryStore.recordPlaybackProgress(
            instanceUrl,
            request.server,
            request.localResumeId,
            positionMs,
            durationMs,
        )
    }

    /** HLS 分片由环回代理同源鉴权，换流沿用当前进度与外挂字幕。 */
    fun changeEmbyQuality(quality: EmbyQuality) {
        if (!session.supportsEmbyQuality || quality == session.embyQuality) return
        if (session.qualitySwitchJob?.isActive == true) return
        val repo = repository ?: return
        val deviceId = repo.playbackProgressReporter.clientId
        val refresh = quality != EmbyQuality.ORIGINAL && session.encodingUsed
        val oldRoute = session.activeStreamRouteRef.get()
        val stop = stopEmbyEncodingRequest(oldRoute.first)
        val player = session.mpvEngineHolder
        if (refresh || stop != null) {
            session.qualityError = ""
            ui.hudMessage = "正在切换至 ${quality.label}"
            session.qualitySwitchJob = playerScope.launch {
                val position: Long
                if (refresh) {
                    val manifest = withTimeoutOrNull(12000L) {
                        repo.fetchVideoStreamInfo(request.itemId, request.server, request.mediaSourceId.ifBlank { null })
                    }
                    val route = manifest?.playbackRoutes?.firstOrNull { candidate ->
                        candidate.kind == request.activeRouteKind && freshEmbyRoute(session.directUrl, candidate.url) &&
                            candidate.headers.any { it.key.equals("X-Emby-Token", true) && it.value.isNotBlank() }
                    }
                    val id = manifest?.playSessionId
                    if (route == null || id.isNullOrBlank() || id == (session.refreshedTracker ?: videoSyncTracker).playSessionId) {
                        session.qualityError = "未获取到新的 Emby 播放会话，保留当前画质"
                        ui.hudMessage = session.qualityError
                        return@launch
                    }
                    if (session.activeStreamRouteRef.get() !== oldRoute) return@launch
                    position = activeCurrentPositionMs().coerceAtLeast(0L)
                    val oldDuration = activeDurationMs()
                    player?.pause()
                    dispatchVideoSync("stop", posOverrideMs = position, durOverrideMs = oldDuration, pausedOverride = true)
                    session.directUrl = route.url
                    session.directHeaders = route.headers
                    session.refreshedTracker = PlaybackSyncSessionTracker(id)
                    hasEmittedVideoStart = false
                } else {
                    position = activeCurrentPositionMs().coerceAtLeast(0L)
                    player?.pause()
                }
                val url = embyQualityUrl(session.directUrl, quality, deviceId) ?: return@launch
                val status = if (stop == null) 204 else withContext(Dispatchers.IO) {
                    try {
                        val client = PlaybackHttpDataSource.createOkHttpClient(
                            originUrl = "",
                            headers = emptyMap(),
                            allowSelfSignedTls = request.allowSelfSignedTls ||
                                runCatching { NativeSecretStore(context).allowSelfSignedTls }.getOrDefault(false),
                            streamUrl = oldRoute.first,
                            streamHeaders = oldRoute.second,
                        ).newBuilder().followRedirects(false).retryOnConnectionFailure(false)
                            .callTimeout(5, java.util.concurrent.TimeUnit.SECONDS).build()
                        client.newCall(stop).execute().use { it.code }
                    } catch (_: java.io.IOException) {
                        0
                    }
                }
                applyEmbyQuality(quality, url, position)
                if (status !in 200..299 && status != 404 && quality != EmbyQuality.ORIGINAL) {
                    val reason = if (status == 0) "网络异常" else "HTTP $status"
                    session.qualityError = "旧转码清理未确认 · $reason"
                }
            }
            return
        }
        val url = embyQualityUrl(session.directUrl, quality, deviceId) ?: return
        applyEmbyQuality(quality, url, activeCurrentPositionMs().coerceAtLeast(0L))
    }

    /** 切换画质并使旧流的数据失效。 */
    private fun applyEmbyQuality(quality: EmbyQuality, url: String, position: Long) {
        session.embyQuality = quality
        session.invalidatePlaybackInfo()
        if (quality != EmbyQuality.ORIGINAL) {
            session.qualityError = ""
            session.encodingUsed = true
        }
        session.activeStreamRouteRef.set(url to session.directHeaders)
        session.currentRouteKind = if (quality == EmbyQuality.ORIGINAL) request.activeRouteKind else "emby_hls"
        session.playbackLoadFailed = false
        session.mpvEngineHolder?.reloadWithRoute(url, session.directHeaders, position)
        ui.hudMessage = "画质 · ${quality.label}"
    }

    /** 选中的内嵌音轨序号。 */
    fun resolveSelectedAudioIndex(): Int? {
        val idx = session.mpvAudioTracks.indexOfFirst { it.isSelected }
        return if (idx >= 0) idx else null
    }

    /** 返回内封字幕序号，关闭字幕时使用 -1。 */
    fun resolveSelectedSubtitleIndex(): Int? {
        val idx = session.mpvSubtitleTracks.indexOfFirst { it.isSelected }
        return if (idx >= 0) idx else -1
    }

    /** 播放器内调整字幕字号：写回全局偏好，立即生效。 */
    fun setSubtitleScale(scale: Float) {
        playbackPrefs.updateSubtitleScale(scale)
        session.mpvEngineHolder?.setSubtitleScale(playbackPrefs.subtitleScale)
    }

    /** 播放器内调整字幕时间差。 */
    fun setSubtitleDelay(delaySeconds: Float) {
        val clamped = delaySeconds.coerceIn(-5f, 5f)
        session.subtitleDelaySeconds = clamped
        session.mpvEngineHolder?.setSubtitleDelay(clamped)
    }

    /** 重置本轮字幕调节：字号回 100%，时间差回 0。 */
    fun resetSubtitleAdjustments() {
        setSubtitleScale(1.0f)
        session.subtitleDelaySeconds = 0f
        session.mpvEngineHolder?.setSubtitleDelay(0f)
    }

    /** 由当前视频会话判断是否需要上报，避免音频或已移交的播放重复上报。 */
    fun dispatchVideoSync(
        trigger: String,
        posOverrideMs: Long? = null,
        durOverrideMs: Long? = null,
        pausedOverride: Boolean? = null,
    ) {
        if (!ownsPlayer || request.isAudio || request.isSupplementalDiscTitle) return
        val pos = (posOverrideMs ?: activeCurrentPositionMs()).coerceAtLeast(0L)
        val dur = (durOverrideMs ?: activeDurationMs()).coerceAtLeast(0L)
        val paused = pausedOverride ?: !activeIsPlaying()
        val audioIdx = resolveSelectedAudioIndex()
        val subIdx = resolveSelectedSubtitleIndex()
        val tracker = session.refreshedTracker ?: videoSyncTracker
        val decision = tracker.step(
            trigger = trigger,
            positionMs = pos,
            durationMs = dur.takeIf { it > 0L },
            isPaused = paused,
            audioStreamIndex = audioIdx,
            subtitleStreamIndex = subIdx,
        )
        if (decision.state == "started") {
            hasEmittedVideoStart = true
        }
        if (!decision.shouldReport) return
        if (repository != null) {
            repository.playbackProgressReporter.enqueueDecision(
                repository = repository,
                itemId = request.itemId,
                server = request.server,
                mediaSourceId = request.mediaSourceId.ifBlank { null },
                decision = decision,
                playSessionId = tracker.playSessionId.ifBlank { null },
                playMethod = if (session.embyQuality == EmbyQuality.ORIGINAL && !request.isHlsVariant) "DirectPlay" else "Transcode",
                durationMs = dur.takeIf { it > 0L },
                audioStreamIndex = audioIdx,
                subtitleStreamIndex = subIdx,
            )
        } else {
            latestReportProgressState.value?.invoke(decision.positionMs, dur, decision.isPaused, decision.state)
        }
    }

    /** 换集只传语言、轨道用途和画质，不复用当前集的任何流标识。 */
    private fun buildCarryOverEpisodeRequest(target: MediaPlaybackRequest, nextIndex: Int): MediaPlaybackRequest =
        target.copy(
            queue = session.videoQueue,
            queueIndex = nextIndex,
            videoSpec = request.videoSpec,
            preferredAudioIndex = null,
            preferredSubtitleId = null,
            inheritedTracks = true,
            audioCommentary = session.audioCommentary,
            subtitleForced = session.subtitleForced,
            preferredAudioLang = session.activePreferredAudioLang,
            preferredSubtitleLang = session.activePreferredSubtitleLang,
            disableSubtitles = session.activeDisableSubtitles,
        )

    /** 在退出前记录断点并停止当前播放会话。 */
    fun closeVideoCleanly() {
        if (ownsPlayer && !request.isAudio) {
            val pos = activeCurrentPositionMs().coerceAtLeast(0L)
            val dur = activeDurationMs().coerceAtLeast(0L)
            recordResumeHistory(pos, dur)
            dispatchVideoSync("stop", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = true)
        }
        latestCloseState.value.invoke()
    }

    /** 切换分集或分段，可携带累计时间轴映射后的段内起点。 */
    fun switchVideoEpisode(nextIdx: Int, positionMs: Long? = null) {
        val target = session.videoQueue.getOrNull(nextIdx) ?: return
        if (ownsPlayer && !request.isAudio) {
            val pos = activeCurrentPositionMs().coerceAtLeast(0L)
            val dur = activeDurationMs().coerceAtLeast(0L)
            recordResumeHistory(pos, dur)
            dispatchVideoSync("stop", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = true)
        }
        val next = buildCarryOverEpisodeRequest(target, nextIdx)
        latestSwitchRequestState.value?.invoke(
            if (positionMs != null) next.copy(initialPositionMsOverride = positionMs, resumePositionMs = positionMs) else next,
        )
    }

    /** 切换同一条目的多视频流/版本，重新取流并按时长保留当前播放位置。 */
    fun switchMediaSource(source: MediaServerSourceDto) {
        if (!ownsPlayer || request.isAudio || request.partGroupId != null || !request.isSessionBound) return
        if (source.id.isBlank() || (source.id == request.mediaSourceId && !session.playbackLoadFailed)) return
        if (session.sourceSwitchJob?.isActive == true || session.qualitySwitchJob?.isActive == true) return
        val repo = repository ?: return
        val targetItemId = request.itemId
        val targetServer = request.server
        if (targetItemId.isBlank() || targetServer.isBlank()) return
        val currentPos = activeCurrentPositionMs().coerceAtLeast(0L)
        val currentDur = activeDurationMs().coerceAtLeast(0L)
        ui.hudMessage = "正在切换版本…"
        session.sourceSwitchJob = playerScope.launch {
            val manifest = withTimeoutOrNull(12_000L) {
                repo.fetchVideoStreamInfo(targetItemId, targetServer, source.id)
            }
            if (manifest == null || manifest.contentUrl.isBlank() ||
                (!manifest.mediaSourceId.isNullOrBlank() && manifest.mediaSourceId != source.id)
            ) {
                ui.hudMessage = "所选版本不可用"
                return@launch
            }
            val sameCut = source.durationMs == null || source.durationMs!! <= 0L || currentDur <= 0L ||
                abs(source.durationMs!! - currentDur) <= 30_000L
            val targetPos = if (sameCut) currentPos else manifest.resumePositionMs?.coerceAtLeast(0L)
            dispatchVideoSync("stop", posOverrideMs = currentPos, durOverrideMs = currentDur, pausedOverride = true)
            val resolvedSpec = playbackVariants(context, listOf(source)).firstOrNull()?.video
            val next = request.copy(
                url = manifest.contentUrl,
                headers = manifest.headers,
                sameOriginHeaders = manifest.sameOriginHeaders,
                streamHeaders = manifest.streamHeaders,
                proxyFallbackUrl = manifest.proxyFallbackUrl,
                activeRouteKind = manifest.activeRouteKind,
                fallbackRoutes = manifest.fallbackRoutes,
                originUrl = manifest.originUrl,
                server = manifest.server.ifBlank { targetServer },
                serverType = manifest.serverType.ifBlank { request.serverType },
                mediaSourceId = manifest.mediaSourceId ?: source.id,
                playSessionId = manifest.playSessionId,
                playbackLease = manifest.playbackLease,
                progressSyncMode = manifest.progressSyncMode,
                resumePositionMs = targetPos ?: manifest.resumePositionMs,
                initialPositionMsOverride = targetPos,
                chapters = manifest.chapters,
                subtitles = manifest.subtitles.map {
                    SubtitleTrackItem(it.subtitleId, it.title, it.language, it.url)
                },
                videoSpec = resolvedSpec,
                fileName = manifest.fileName,
                fileSize = manifest.fileSize,
                lazySpec = QueueTrackSpec.MediaServerItem(targetItemId, targetServer, source.id),
            )
            latestSwitchRequestState.value?.invoke(next)
        }
    }

    /** 累计进度拖动跨越分段时切换流，段内拖动直接交给当前解码器。 */
    fun seekTimeline(positionMs: Long) {
        val target = MultipartPlaybackTimeline.from(request, session.durationMs)?.target(positionMs)
        if (target != null && target.first != request.queueIndex) switchVideoEpisode(target.first, target.second)
        else activeSeekTo(target?.second ?: positionMs)
    }

    /** 蓝光菜单选中电影后切换到正片流；菜单背景播放不计入条目进度。 */
    fun switchToRequest(next: MediaPlaybackRequest) {
        val switch = latestSwitchRequestState.value
        if (switch == null) {
            next.blurayMainPlayback?.close()
            if (request.blurayMenuSessionId != next.blurayMenuSessionId) BlurayPlaybackSessions.close(next.blurayMenuSessionId)
        } else switch(next)
    }

    /** 原盘菜单按需读取，失败时保留当前播放位置和已打开的正片。 */
    fun openDiscMenu() {
        if (session.discMenuJob?.isActive == true) return
        val source = request.blurayMainPlayback?.menuSource ?: return
        session.discMenuJob = playerScope.launch {
            ui.hudMessage = "正在读取蓝光菜单…"
            val menu = source.openMenu(request, repository)
            if (menu == null) {
                ui.hudMessage = "未能打开 HDMV 菜单，可从原盘标题选片"
                ui.bumpInteraction()
            } else {
                ui.hudMessage = null
                switchToRequest(menu)
            }
        }
    }

    /** 挂载已预取的本地字幕，保留时间轴和用户选择。 */
    fun applyPrefetchedExternalSubtitle(
        sub: SubtitleTrackItem,
        prefetched: PrefetchedSubtitle,
        fromAutoStartup: Boolean,
    ) {
        val subKey = SubtitlePrefetcher.subtitleKey(sub)
        session.prefetchedSubtitles[subKey] = prefetched
        session.selectedExternalSubKey = subKey
        session.activeDisableSubtitles = false
        session.failedExternalSubKey = null
        session.activePreferredSubtitleLang = sub.language.ifBlank { sub.title }

        val label = sub.title.ifBlank { sub.language.ifBlank { "外挂字幕" } }
        session.mpvEngineHolder?.addExternalSubtitleFile(
            localFilePath = prefetched.file.absolutePath,
            title = label,
            language = sub.language,
            select = true,
        )
        ui.tracksVersion++
        ui.hudMessage = if (fromAutoStartup) "已加载外挂字幕：$label" else "字幕：$label"
        if (hasEmittedVideoStart) {
            dispatchVideoSync("track_change")
        }
    }

    /**
     * 系统文件选择器返回的本地字幕：复制到缓存后按当前内核挂载并自动选中。
     * 选择期间视频已暂停，结束（成功/失败/取消）后按 [resumeAfterPick] 恢复播放。
     */
    fun addLocalSubtitleFromUri(uri: Uri?, resumeAfterPick: Boolean = false) {
        /** 仅在打开文件选择器前处于播放状态时恢复播放。 */
        fun resumeIfNeeded() {
            if (resumeAfterPick) activePlay()
        }
        if (uri == null) {
            resumeIfNeeded()
            return
        }
        if (request.isAudio) {
            resumeIfNeeded()
            return
        }
        val displayName = runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
        }.getOrNull()?.takeIf { it.isNotBlank() } ?: "本地字幕.ass"
        val extension = displayName.substringAfterLast('.', "").lowercase()
        if (extension !in LOCAL_SUBTITLE_EXTENSIONS) {
            ui.hudMessage = "不支持的字幕格式：${if (extension.isBlank()) "未知" else ".$extension"}"
            ui.bumpInteraction()
            resumeIfNeeded()
            return
        }
        val safeName = displayName.replace(Regex("[^a-zA-Z0-9._\\-\\u4e00-\\u9fa5]"), "_")
        val target = File(
            File(context.cacheDir, "mp_local_subs").apply { mkdirs() },
            "${System.currentTimeMillis()}_$safeName",
        )
        // 立即恢复播放，字幕复制与挂载在后台完成，避免回到播放页后长时间停住。
        resumeIfNeeded()
        playerScope.launch {
            val copied = withContext(Dispatchers.IO) {
                runCatching {
                    context.contentResolver.openInputStream(uri)?.use { input ->
                        target.outputStream().use { output -> input.copyTo(output) }
                    } != null && target.length() > 0L
                }.getOrDefault(false)
            }
            if (!copied) {
                ui.hudMessage = "字幕文件读取失败"
                ui.bumpInteraction()
                return@launch
            }
            val title = displayName.substringBeforeLast('.').ifBlank { "本地字幕" }
            val language = guessLocalSubtitleLanguage(displayName)
            val item = SubtitleTrackItem(
                id = "local:${target.absolutePath}",
                title = title,
                language = language,
                url = target.absolutePath,
            )
            session.localSubtitles[item.id] = item
            session.activeDisableSubtitles = false
            session.selectedExternalSubKey = SubtitlePrefetcher.subtitleKey(item)
            session.mpvEngineHolder?.addExternalSubtitleFile(
                localFilePath = target.absolutePath,
                title = title,
                language = language,
                select = true,
            )
            ui.tracksVersion++
            ui.hudMessage = "已添加字幕：$title"
            ui.bumpInteraction()
        }
    }

    /** 手选轨道时保存可跨端复用的语义，认证切换后丢弃未完成的写入。 */
    private fun saveTracks(change: PlaybackTrackPreference) {
        val repo = repository ?: return
        val owner = trackOwner ?: return
        if (!request.isSessionBound || request.server.isBlank() || request.isAudio) return
        playerScope.launch { PlaybackTrackPreferences.update(repo, owner, change) }
    }

    /** 处理关闭字幕、外挂和内嵌字幕三种手动选择。 */
    fun selectSubtitleChoice(choice: ResolvedTrackChoice) {
        val extSub = choice.externalSub
        session.subtitleForced = session.mpvSubtitleTracks.firstOrNull { it.id == choice.trackId }?.forced
            ?: (choice.label.contains("forced", true) || choice.label.contains("强制"))
        val language = if (choice.trackId == null && extSub == null) "off"
            else PlaybackTrackPreference.language(extSub?.language ?: choice.language)
        if (language != null) saveTracks(PlaybackTrackPreference(subtitleLanguage = language, forced = session.subtitleForced))
        if (extSub != null) {
            ui.showSubtitleSheet = false
            val subKey = SubtitlePrefetcher.subtitleKey(extSub)
            session.activeSubtitleJob?.cancel()
            session.activeSubtitleJob = null
            session.failedExternalSubKey = null
            session.activeDisableSubtitles = false
            session.selectedExternalSubKey = subKey
            session.activePreferredSubtitleLang = extSub.language.ifBlank { extSub.title }

            // 播放器内手动添加的本地字幕：文件已在缓存里，直接挂载，不走远端预取。
            val localRaw = extSub.url.trim()
            if (localRaw.startsWith("/") || localRaw.startsWith("file://", ignoreCase = true)) {
                val localPath = if (localRaw.startsWith("file://", ignoreCase = true)) {
                    Uri.parse(localRaw).path ?: localRaw
                } else {
                    localRaw
                }
                session.loadingExternalSubKey = null
                session.mpvEngineHolder?.addExternalSubtitleFile(
                    localFilePath = localPath,
                    title = extSub.title.ifBlank { "本地字幕" },
                    language = extSub.language,
                    select = true,
                )
                ui.tracksVersion++
                return
            }

            val cached = subtitlePrefetcher?.getCached(extSub) ?: session.prefetchedSubtitles[subKey]
            if (cached != null && cached.file.exists()) {
                session.loadingExternalSubKey = null
                applyPrefetchedExternalSubtitle(extSub, cached, fromAutoStartup = false)
                return
            }
            val prefetcher = subtitlePrefetcher
            if (prefetcher == null) {
                ui.hudMessage = "外挂字幕不可用"
                return
            }
            session.loadingExternalSubKey = subKey
            ui.tracksVersion++
            session.activeSubtitleJob = playerScope.launch {
                val res = prefetcher.prefetch(extSub)
                if (session.loadingExternalSubKey == subKey) {
                    session.loadingExternalSubKey = null
                }
                res.onSuccess { prefetched ->
                    session.prefetchedSubtitles[subKey] = prefetched
                    if (session.selectedExternalSubKey == subKey && !session.activeDisableSubtitles) {
                        applyPrefetchedExternalSubtitle(extSub, prefetched, fromAutoStartup = false)
                    }
                }.onFailure {
                    if (session.selectedExternalSubKey == subKey) {
                        session.selectedExternalSubKey = null
                    }
                    session.failedExternalSubKey = subKey
                    session.mpvEngineHolder?.reapplyAutoSubtitleFallback()
                    ui.tracksVersion++
                    ui.hudMessage = "外挂字幕加载失败，已尝试回退内嵌字幕"
                }
            }
            return
        }

        session.activeSubtitleJob?.cancel()
        session.activeSubtitleJob = null
        session.loadingExternalSubKey = null
        session.selectedExternalSubKey = null

        if (choice.trackId == null) {
            session.mpvEngineHolder?.disableSubtitles()
            session.activeDisableSubtitles = true
            session.activePreferredSubtitleLang = null
        } else {
            session.mpvEngineHolder?.selectSubtitleTrack(choice.trackId)
            session.activeDisableSubtitles = false
            session.activePreferredSubtitleLang = choice.language ?: choice.label
        }
        dispatchVideoSync("track_change")
        ui.tracksVersion++
        ui.hudMessage = "字幕：${choice.label}"
        ui.showSubtitleSheet = false
    }

    /** 记录当前用户选择的音轨语言与是否为评论轨。 */
    fun selectAudioChoice(choice: ResolvedTrackChoice) {
        choice.trackId?.let { id ->
            session.mpvEngineHolder?.selectAudioTrack(id)
            session.activePreferredAudioLang = choice.language ?: choice.label
            session.audioCommentary = session.mpvAudioTracks.firstOrNull { it.id == id }?.commentary
            PlaybackTrackPreference.language(choice.language)?.let { language ->
                saveTracks(PlaybackTrackPreference(audioLanguage = language, commentary = session.audioCommentary))
            }
            ui.tracksVersion++
            dispatchVideoSync("track_change")
            ui.hudMessage = "音轨：${choice.label}"
        }
        ui.showAudioTrackSheet = false
    }
}

/** 合并内嵌与外挂字幕并保留预取和选中状态。 */
@OptIn(UnstableApi::class)
private fun resolveSubtitleChoices(
    mpvEngine: VideoPlaybackEngine?,
    mpvSubtitleTracks: List<EngineTrackItem>,
    externalSubtitles: List<SubtitleTrackItem>,
    prefetchedSubtitles: Map<String, PrefetchedSubtitle>,
    selectedExternalSubKey: String?,
    loadingExternalSubKey: String?,
    failedExternalSubKey: String?,
    disableSubtitles: Boolean,
    embeddedLabels: List<String> = emptyList(),
    blurayOnlyCurrent: Boolean = false,
): List<ResolvedTrackChoice> {
    val list = mutableListOf<ResolvedTrackChoice>()
    val validExtSubs = externalSubtitles.filter { it.url.isNotBlank() }

    val extTrackIdBySubKey = HashMap<String, String>()
    for (sub in validExtSubs) {
        val subKey = SubtitlePrefetcher.subtitleKey(sub)
        val localFile = prefetchedSubtitles[subKey]?.file
        if (localFile != null) {
            mpvEngine?.findTrackIdForExternalFile(localFile.absolutePath)?.let { tid ->
                extTrackIdBySubKey[subKey] = tid
            }
        }
    }
    val mappedExtIds = extTrackIdBySubKey.values.toSet()
    val embeddedTracks = mpvSubtitleTracks.filter { it.id !in mappedExtIds }
    val anySelected = !disableSubtitles && (
        selectedExternalSubKey != null || embeddedTracks.any { it.isSelected }
        )
    list += ResolvedTrackChoice("关闭字幕", null, null, -1, !anySelected, isDisable = true)
    embeddedTracks.forEachIndexed { idx, track ->
        val enriched = embeddedLabels.getOrNull(idx)?.takeIf { it.isNotBlank() } ?: track.label
        list += ResolvedTrackChoice(
            label = "内封 · $enriched",
            language = track.language,
            trackId = track.id,
            trackIndex = idx,
            selected = !disableSubtitles && selectedExternalSubKey == null && track.isSelected,
            isEmbedded = true,
        )
    }
    validExtSubs.forEachIndexed { idx, sub ->
        val subKey = SubtitlePrefetcher.subtitleKey(sub)
        val prefetched = prefetchedSubtitles[subKey]
        val fmtTag = prefetched?.format?.extension?.uppercase()
        val label = listOfNotNull(
            "外挂",
            sub.title.takeIf { it.isNotBlank() },
            sub.language.takeIf { it.isNotBlank() && it != "und" },
            fmtTag,
        ).distinct().joinToString(" · ").ifBlank { "外挂字幕 ${idx + 1}" }
        val loading = loadingExternalSubKey == subKey
        val failed = failedExternalSubKey == subKey && !loading
        list += ResolvedTrackChoice(
            label = label,
            language = sub.language,
            trackId = extTrackIdBySubKey[subKey],
            trackIndex = idx,
            selected = !disableSubtitles && selectedExternalSubKey == subKey,
            externalSub = sub,
            isLoading = loading,
            isFailed = failed,
        )
    }
    return if (blurayOnlyCurrent) list.blurayCurrentOnly() else list
}

/** 按内核顺序生成音轨选项，并补充盘内轨道说明。 */
private fun resolveAudioChoices(
    mpvAudioTracks: List<EngineTrackItem>,
    embeddedLabels: List<String> = emptyList(),
    blurayOnlySelected: Boolean = false,
): List<ResolvedTrackChoice> {
    val list = mutableListOf<ResolvedTrackChoice>()
    mpvAudioTracks.forEachIndexed { idx, track ->
        val enriched = embeddedLabels.getOrNull(idx)?.takeIf { it.isNotBlank() } ?: track.label
        list += ResolvedTrackChoice(
            label = enriched,
            language = track.language,
            trackId = track.id,
            trackIndex = idx,
            selected = track.isSelected,
        )
    }
    return list.currentOnlyIf(blurayOnlySelected)
}

/** 蓝光会话只展示当前生效的内嵌字幕轨 + 外挂字幕 + 关闭项，其余内嵌轨交给盘内菜单切换。 */
private fun List<ResolvedTrackChoice>.blurayCurrentOnly(): List<ResolvedTrackChoice> {
    val off = firstOrNull { it.externalSub == null && !it.isEmbedded && it.trackIndex == -1 }
    val currentEmbedded = filter { it.isEmbedded && it.selected }
    val external = filter { it.externalSub != null }
    return buildList {
        off?.let { add(it) }
        addAll(currentEmbedded)
        addAll(external)
    }
}

/** 蓝光会话音轨只展示当前选中的一条；尚无选中信息时保留完整列表兜底。 */
private fun List<ResolvedTrackChoice>.currentOnlyIf(enabled: Boolean): List<ResolvedTrackChoice> {
    if (!enabled) return this
    val selected = filter { it.selected }
    return selected.ifEmpty { this }
}

/**
 * Material 3 Expressive 原生全屏音视频播放器：
 * - **音频模式**：动态丝绒封面着色、LRC 多时间戳同步歌词、3 秒上一曲规则、随机/循环与延迟解析队列、收起迷你条不误报停止；
 * - **视频模式**：MPV 渲染、4.5 秒控制栏自动隐藏与沉浸式系统栏、三分区双击快进快退/播控、长按 2.0x 触觉加速、
 *   横竖屏双态锁屏、动态比例自动画中画（PiP）、中文字幕与播前选轨自动匹配、本地断点续播胶囊、5 秒片尾自动连播下一集玻璃卡片及外部播放器唤起。
 */
@OptIn(UnstableApi::class)
@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NativeMediaPlayerOverlay(
    request: MediaPlaybackRequest,
    sharedPlayer: Player? = null,
    instanceUrl: String = "",
    audioShuffleEnabled: Boolean = false,
    audioRepeatMode: Int = Player.REPEAT_MODE_OFF,
    onUpdateAudioShuffle: ((Boolean) -> Unit)? = null,
    onUpdateAudioRepeatMode: ((Int) -> Unit)? = null,
    onAudioSkipPrevious: (() -> Unit)? = null,
    onAudioSkipNext: (() -> Unit)? = null,
    onClose: () -> Unit,
    onMinimizeToMiniBar: (() -> Unit)? = null,
    onSwitchRequest: ((MediaPlaybackRequest) -> Unit)? = null,
    onMetadataEnriched: ((MediaPlaybackRequest) -> Unit)? = null,
    repository: MoviePilotRepository? = null,
    onReportProgress: ((positionMs: Long, durationMs: Long, isPaused: Boolean, state: String) -> Unit)? = null,
) {
    val context = LocalContext.current
    val playbackPrefs = remember(context) { PlaybackPreferencesStore(context) }
    val localHistoryStore = remember(context) { LocalPlaybackHistoryStore(context) }
    val danmakuPrefs = remember(context) { DanmakuPreferencesStore(context) }
    val activity = context as? Activity
    val initialOrientation = remember(activity) {
        activity?.requestedOrientation ?: ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
    }
    val isTelevision = rememberIsTelevision()
    val isPhoneDevice = !isTelevision && LocalConfiguration.current.smallestScreenWidthDp < 600
    LaunchedEffect(activity, request.isAudio, isPhoneDevice) {
        if (activity != null && !request.isAudio && isPhoneDevice) {
            // 手机端进入视频默认切至感应横屏（即使系统开启方向锁也能直接横屏并随持握左右翻转），
            // 需要竖屏时可手动点击转向切回；退出播放器时自动恢复进入前方向。
            activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        }
    }
    val ui = remember {
        PlayerUiPersistentState(
            initialResizeMode = playbackPrefs.defaultResizeMode.coerceIn(0, VIDEO_RESIZE_MODES.lastIndex),
            initialOrientation = initialOrientation,
            initialInPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && activity?.isInPictureInPictureMode == true,
            initialShuffle = audioShuffleEnabled,
            initialRepeatMode = audioRepeatMode,
            initialDanmakuVisible = danmakuPrefs.enabled,
        )
    }

    // 蓝光菜单会话跟随播放器生命周期释放；切换正片时菜单侧会提前关闭，关闭操作幂等。
    DisposableEffect(request.blurayMenuSessionId) {
        onDispose { BlurayPlaybackSessions.close(request.blurayMenuSessionId) }
    }
    DisposableEffect(request.blurayMainPlayback) {
        onDispose { request.blurayMainPlayback?.close() }
    }
    val initialLocalSavedMs = remember(
        request.localResumeId,
        instanceUrl,
        request.server,
        request.blurayMenuMode,
        request.isBlurayDisc,
        request.blurayMainFeature,
    ) {
        // 蓝光菜单背景与特典不读取本地续播，避免菜单/花絮弹出“继续播放”。
        if (request.isSupplementalDiscTitle) {
            0L
        } else {
            localHistoryStore.readResumePositionMs(instanceUrl, request.server, request.localResumeId)
        }
    }
    val bestInitialResumeMs = request.initialPlaybackPositionMs(initialLocalSavedMs)
    // 蓝光主正片默认从头播放，显式定位时不再显示其他位置的续播提示。
    val blurayServerBound = request.itemId.isNotBlank() && request.server.isNotBlank()
    val blurayResumePromptMs = remember(
        initialLocalSavedMs,
        request.resumePositionMs,
        request.blurayMainFeature,
        request.initialPositionMsOverride,
        blurayServerBound,
    ) {
        if (!request.blurayMainFeature || request.initialPositionMsOverride != null) {
            null
        } else {
            val candidate = if (blurayServerBound) request.resumePositionMs else initialLocalSavedMs
            candidate.takeIf { it > LocalPlaybackHistoryStore.MIN_RESUME_POSITION_MS }
        }
    }

    val ownsPlayer = sharedPlayer == null
    val playerScope = rememberCoroutineScope()
    val initialExternalSub = remember(
        request.url,
        request.itemId,
        request.subtitles,
        request.preferredSubtitleId,
        request.preferredSubtitleLang,
        request.disableSubtitles,
        ownsPlayer,
    ) {
        if (ownsPlayer && !request.isAudio) {
            pickInitialExternalSubtitle(request, playbackPrefs.preferChineseSub)
        } else {
            null
        }
    }
    val session = remember(request.url, request.playSessionId, ownsPlayer) {
        PlayerSessionState(
            request = request,
            bestInitialResumeMs = bestInitialResumeMs,
            initialExternalSubKey = initialExternalSub?.let { SubtitlePrefetcher.subtitleKey(it) },
            blurayResumePromptMs = blurayResumePromptMs,
        )
    }
    DisposableEffect(session) {
        onDispose { session.discMenuJob?.cancel() }
    }
    LaunchedEffect(session, session.videoReadyForControls, repository) {
        if (!ownsPlayer || repository == null || !session.videoReadyForControls || session.videoQueue.size > request.queue.size) {
            return@LaunchedEffect
        }
        val extended = runCatching { request.loadNextSeason(repository) }.getOrNull() ?: return@LaunchedEffect
        if (extended.size > request.queue.size) session.videoQueue = extended
    }
    val subtitlePrefetcher = remember(request.url, request.itemId, ownsPlayer) {
        if (ownsPlayer && !request.isAudio && request.subtitles.isNotEmpty()) {
            SubtitlePrefetcher(
                context = context,
                request = request,
                activeStreamProvider = { session.activeStreamRouteRef.get() },
            )
        } else {
            null
        }
    }
    DisposableEffect(subtitlePrefetcher) {
        onDispose {
            session.activeSubtitleJob?.cancel()
            subtitlePrefetcher?.close()
        }
    }

    val audioPlayer = sharedPlayer
    val speeds = remember { listOf(0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f, 2.5f, 3.0f) }
    val isPlayingState = remember(audioPlayer) {
        mutableStateOf(audioPlayer?.let { it.isPlaying || it.playWhenReady } ?: true)
    }
    val speedIndexState = remember(request.isAudio) {
        val targetSpd = if (request.isAudio) 1.0f else playbackPrefs.defaultSpeed
        val defaultIdx = speeds.indexOfFirst { abs(it - targetSpd) < 0.05f }.takeIf { it >= 0 }
            ?: speeds.indexOf(1.0f).coerceAtLeast(0)
        mutableIntStateOf(defaultIdx)
    }
    val videoSyncTracker = remember(request.url, request.playSessionId, ownsPlayer) {
        PlaybackSyncSessionTracker(request.playSessionId.orEmpty())
    }
    val hasEmittedVideoStartState = remember(request.url, request.playSessionId, ownsPlayer) {
        mutableStateOf(false)
    }

    val latestReportProgressState = rememberUpdatedState(onReportProgress)
    val latestSwitchRequestState = rememberUpdatedState(onSwitchRequest)
    val latestCloseState = rememberUpdatedState(onClose)
    val latestMetadataEnrichedState = rememberUpdatedState(onMetadataEnriched)

    val controller = remember(
        request,
        ownsPlayer,
        audioPlayer,
        videoSyncTracker,
        instanceUrl,
        repository,
        subtitlePrefetcher,
        playerScope,
    ) {
        PlayerRuntimeController(
            context = context,
            request = request,
            ownsPlayer = ownsPlayer,
            instanceUrl = instanceUrl,
            repository = repository,
            playbackPrefs = playbackPrefs,
            localHistoryStore = localHistoryStore,
            ui = ui,
            session = session,
            audioPlayer = audioPlayer,
            speeds = speeds,
            isPlayingState = isPlayingState,
            speedIndexState = speedIndexState,
            hasEmittedVideoStartState = hasEmittedVideoStartState,
            videoSyncTracker = videoSyncTracker,
            latestReportProgressState = latestReportProgressState,
            latestSwitchRequestState = latestSwitchRequestState,
            latestCloseState = latestCloseState,
            latestMetadataEnrichedState = latestMetadataEnrichedState,
            subtitlePrefetcher = subtitlePrefetcher,
            playerScope = playerScope,
        )
    }

    val canMinimizeAudio = request.isAudio && (isTelevision || playbackPrefs.keepMusicMiniBar) && onMinimizeToMiniBar != null
    PlayerBackAndCommonTimersEffect(
        controller = controller,
        canMinimizeAudio = canMinimizeAudio,
        onMinimizeToMiniBar = onMinimizeToMiniBar,
        onCloseAudio = onClose,
    )
    PlayerInitialSubtitlePrefetchEffect(
        controller = controller,
        initialExternalSub = initialExternalSub,
    )
    PlayerMpvEngineEffect(controller = controller)
    PlayerWindowPipAndSessionEffects(
        controller = controller,
        activity = activity,
        initialOrientation = initialOrientation,
    )
    PlayerProgressTickerEffect(controller = controller)

    if (request.isAudio) {
        NativeAudioPlayerStage(
            controller = controller,
            canMinimizeAudio = canMinimizeAudio,
            audioShuffleEnabled = audioShuffleEnabled,
            audioRepeatMode = audioRepeatMode,
            onUpdateAudioShuffle = onUpdateAudioShuffle,
            onUpdateAudioRepeatMode = onUpdateAudioRepeatMode,
            onAudioSkipPrevious = onAudioSkipPrevious,
            onAudioSkipNext = onAudioSkipNext,
            onClose = onClose,
            onMinimizeToMiniBar = onMinimizeToMiniBar,
            onSwitchRequest = onSwitchRequest,
        )
        return
    }

    NativeVideoPlayerStage(
        controller = controller,
        activity = activity,
        danmakuPrefs = danmakuPrefs,
    )
    VideoDanmakuHost(
        controller = controller,
        danmakuPrefs = danmakuPrefs,
    )
}

/** 按弹层和锁屏状态处理返回，管理续播提示及控制栏的隐藏时机。 */
@Composable
private fun PlayerBackAndCommonTimersEffect(
    controller: PlayerRuntimeController,
    canMinimizeAudio: Boolean,
    onMinimizeToMiniBar: (() -> Unit)?,
    onCloseAudio: () -> Unit,
) {
    val ui = controller.ui
    val session = controller.session
    val request = controller.request
    val isTelevision = rememberIsTelevision()

    BackHandler(enabled = ui.isLocked) {
        ui.controlsVisible = true
        ui.bumpInteraction()
        ui.hudMessage = "屏幕已锁定，请点击左下角锁图标解锁"
    }
    BackHandler(enabled = !ui.isLocked) {
        if (request.isAudio && ui.anySheetOpen) {
            ui.dismissSheetsOnPipEnter()
            ui.bumpInteraction()
        } else if (!request.isAudio && isTelevision && ui.anySheetOpen) {
            // TV 端二级页与「更多」唤起的子面板逐级返回上一级，不一步关闭整个菜单。
            ui.handleTvSheetBack()
        } else if (!request.isAudio && isTelevision && ui.controlsVisible) {
            ui.controlsVisible = false
            ui.bumpInteraction()
        } else if (!request.isAudio && (ui.showQueueSheet || ui.showSubtitleSheet || ui.showAudioTrackSheet || ui.showSpeedSheet || ui.showBlurayRemote)) {
            ui.showQueueSheet = false
            ui.showSubtitleSheet = false
            ui.showAudioTrackSheet = false
            ui.showSpeedSheet = false
            ui.showBlurayRemote = false
            ui.bumpInteraction()
        } else if (canMinimizeAudio) {
            onMinimizeToMiniBar?.invoke()
        } else if (request.isAudio) {
            onCloseAudio()
        } else {
            controller.closeVideoCleanly()
        }
    }

    LaunchedEffect(session.resumeBannerPositionMs) {
        if (session.resumeBannerPositionMs != null) {
            delay(6_000L)
            session.resumeBannerPositionMs = null
        }
    }

    val isNotDragging = ui.draggingProgress < 0f
    LaunchedEffect(
        request.isAudio,
        ui.controlsVisible,
        controller.isPlaying,
        isNotDragging,
        ui.anySheetOpen,
        ui.isLongPressBoost,
        ui.lastInteractionTick,
    ) {
        if (!request.isAudio && ui.controlsVisible && controller.isPlaying && isNotDragging && !ui.anySheetOpen && !ui.isLongPressBoost) {
            delay(4_500L)
            ui.controlsVisible = false
        }
    }

    LaunchedEffect(ui.hudMessage) {
        if (ui.hudMessage != null) {
            delay(1400L)
            ui.hudMessage = null
        }
    }
}

/**
 * 起播阶段首选外挂字幕受控预取协调器：
 * - 启动后台无 Range 预取并在顶部展示非阻塞「正在加载外挂字幕…」提示；
 * - 最多等待 2500ms：若已完成则零延迟带真实嗅探格式起播；
 * - 若超过 2500ms 仍在实时子集化，则立即放行画面起播，并在预取完成瞬间动态注入/热切对齐当前进度。
 */
@Composable
private fun PlayerInitialSubtitlePrefetchEffect(
    controller: PlayerRuntimeController,
    initialExternalSub: SubtitleTrackItem?,
) {
    val latestController by rememberUpdatedState(controller)
    val session = controller.session
    val ui = controller.ui
    val prefetcher = controller.subtitlePrefetcher
    val request = controller.request

    LaunchedEffect(request.url, request.itemId, session, controller.ownsPlayer) {
        if (!controller.ownsPlayer || request.isAudio || initialExternalSub == null || prefetcher == null) {
            session.startupSubtitleGateReady = true
            return@LaunchedEffect
        }
        val targetKey = SubtitlePrefetcher.subtitleKey(initialExternalSub)
        session.loadingExternalSubKey = targetKey
        session.failedExternalSubKey = null

        val fastResult = withTimeoutOrNull(2_500L) {
            prefetcher.prefetch(initialExternalSub)
        }
        if (fastResult != null) {
            if (session.loadingExternalSubKey == targetKey) {
                session.loadingExternalSubKey = null
            }
            fastResult.onSuccess { prefetched ->
                session.prefetchedSubtitles[targetKey] = prefetched
            }.onFailure {
                if (session.selectedExternalSubKey == targetKey) {
                    session.selectedExternalSubKey = null
                }
                session.failedExternalSubKey = targetKey
                session.mpvEngineHolder?.reapplyAutoSubtitleFallback()
                ui.hudMessage = "外挂字幕加载失败，已自动回退内嵌字幕"
            }
            session.startupSubtitleGateReady = true
            return@LaunchedEffect
        }

        // 子集化超过 2.5s 仍在进行中：先放行视频起播，后台继续等待同一预取任务完成并实时对齐注入
        session.startupSubtitleGateReady = true
        val slowResult = prefetcher.prefetch(initialExternalSub)
        if (session.loadingExternalSubKey == targetKey) {
            session.loadingExternalSubKey = null
        }
        slowResult.onSuccess { prefetched ->
            session.prefetchedSubtitles[targetKey] = prefetched
            if (session.selectedExternalSubKey == targetKey && !session.activeDisableSubtitles) {
                latestController.applyPrefetchedExternalSubtitle(
                    sub = initialExternalSub,
                    prefetched = prefetched,
                    fromAutoStartup = true,
                )
            } else {
                ui.tracksVersion++
            }
        }.onFailure {
            if (session.selectedExternalSubKey == targetKey) {
                session.selectedExternalSubKey = null
            }
            session.failedExternalSubKey = targetKey
            session.mpvEngineHolder?.reapplyAutoSubtitleFallback()
            ui.tracksVersion++
            ui.hudMessage = "外挂字幕加载失败，已自动回退内嵌字幕"
        }
    }
}

@Composable
/** 视频内核完成加载后通知界面显示完整播放控件；支持 ExoPlayer / MPV 切换及解码异常自动回退。 */
private fun PlayerMpvEngineEffect(controller: PlayerRuntimeController) {
    val request = controller.request
    val session = controller.session
    val ui = controller.ui
    val desiredEngine = if (session.engineFallbackToMpv || request.blurayMenuMode) {
        "mpv"
    } else {
        session.engineOverride ?: controller.playbackPrefs.playerEngine
    }
    // 播放授权租约与会话级停播结算仅随当前播放会话创建与销毁，手动切换内核或自动回退时保持同一活跃租约不断链。
    val sessionControl = remember(request.url, session) {
        request.playbackLease?.let { lease ->
            LocalPlaybackControl(
                lease = lease,
                position = { session.mpvEngineHolder?.positionMs ?: session.positionMs },
                terminate = { message ->
                    controller.closeVideoCleanly()
                    android.widget.Toast.makeText(
                        controller.context,
                        message ?: "播放授权已结束",
                        android.widget.Toast.LENGTH_LONG,
                    ).show()
                },
            )
        }
    }
    DisposableEffect(request.url, session) {
        onDispose {
            val pos = (session.mpvEngineHolder?.positionMs ?: session.positionMs).coerceAtLeast(0L)
            val dur = (session.mpvEngineHolder?.durationMs ?: session.durationMs).coerceAtLeast(0L)
            controller.recordResumeHistory(pos, dur)
            controller.dispatchVideoSync("stop", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = true)
            sessionControl?.close()
        }
    }
    DisposableEffect(request.url, session, session.startupSubtitleGateReady, desiredEngine) {
        if (request.isAudio || !session.startupSubtitleGateReady) {
            session.mpvEngineHolder = null
            return@DisposableEffect onDispose {}
        }
        val effectiveStartMs = if (session.engineResumeMs > 0L) {
            session.engineResumeMs.also { session.engineResumeMs = 0L }
        } else {
            session.startPositionMs
        }
        val onLeaseEnded: (String?) -> Unit = { message ->
            controller.closeVideoCleanly()
            android.widget.Toast.makeText(controller.context, message ?: "播放授权已结束", android.widget.Toast.LENGTH_LONG).show()
        }
        val onStateSnapshot: (Boolean, Long, Long) -> Unit = { playing, pos, dur ->
            controller.isPlaying = playing
            session.positionMs = pos.coerceAtLeast(0L)
            if (dur > 0L) session.durationMs = request.blurayMainPlayback?.durationMs ?: dur
            if (playing && !request.isSupplementalDiscTitle && !controller.hasEmittedVideoStart && pos > 0L) {
                controller.dispatchVideoSync("start", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = false)
            }
        }
        val onPlaybackReady: () -> Unit = {
            session.videoReadyForControls = true
        }
        val onVideoSizeChanged: (Int, Int) -> Unit = { w, h ->
            if (w > 0 && h > 0) session.decodedSize = "$w × $h"
            ui.videoAspectRatio = PlaybackPipBridge.computeClampedPipAspectRatio(w, h)
        }
        val onTracksUpdated: (List<EngineTrackItem>, List<EngineTrackItem>) -> Unit = { audio, subs ->
            session.mpvAudioTracks = audio
            session.mpvSubtitleTracks = subs
            ui.tracksVersion++
        }
        val onEnded: () -> Unit = {
            if (!request.isSupplementalDiscTitle) {
                controller.localHistoryStore.clearResumePosition(controller.instanceUrl, request.server, request.localResumeId)
            }
            val dur = controller.activeDurationMs()
            controller.dispatchVideoSync("finish", posOverrideMs = dur, durOverrideMs = dur, pausedOverride = true)
            if (!request.blurayMenuMode && request.blurayMenuSessionId.isNotBlank()) {
                session.blurayTitleEnded = true
            }
            if (controller.hasNextVideoEpisode && !session.upNextCancelled && !session.autoAdvancedTriggered) {
                session.autoAdvancedTriggered = true
                controller.switchVideoEpisode(request.queueIndex + 1)
            }
        }
        val onError: (Int) -> Unit = { error ->
            if (session.embyQuality != EmbyQuality.ORIGINAL) {
                controller.changeEmbyQuality(EmbyQuality.ORIGINAL)
                session.qualityError = "转码播放失败，已切回原画"
            } else {
                val curPos = controller.activeCurrentPositionMs()
                val isStartupFailure = error == -3 || !controller.hasEmittedVideoStart || curPos <= 3_000L
                var switchedRoute = false
                if (isStartupFailure && session.mpvFallbackRoutes.isNotEmpty()) {
                    val failedKind = session.currentRouteKind
                    val failedUrl = session.activeStreamRouteRef.get().first
                    if (failedKind == "server_lan" || failedKind == "server_wan") {
                        controller.repository?.playbackRouteResolver?.markRouteFailed(request.server, failedUrl)
                    }
                    while (session.mpvFallbackRoutes.isNotEmpty()) {
                        val nextRoute = session.mpvFallbackRoutes.removeFirst()
                        if (nextRoute.url.isBlank() || nextRoute.url == failedUrl) continue
                        session.invalidatePlaybackInfo()
                        session.currentRouteKind = nextRoute.kind
                        session.mpvEngineHolder?.reloadWithRoute(nextRoute.url, nextRoute.headers)
                        switchedRoute = true
                        break
                    }
                }
                if (!switchedRoute) {
                    session.playbackLoadFailed = true
                    controller.isPlaying = false
                    ui.hudMessage = "无法加载当前媒体流，请检查网络或重试"
                }
            }
        }
        val prefetchedProvider = { session.prefetchedSubtitles.toMap() }
        val selectedExtProvider = {
            if (session.activeDisableSubtitles) null else session.selectedExternalSubKey
        }
        val engine: VideoPlaybackEngine = if (desiredEngine == "exo") {
            ExoPlaybackEngine(
                context = controller.context,
                request = request,
                prefs = controller.playbackPrefs,
                initialStartPositionMs = effectiveStartMs,
                activeStreamRouteRef = session.activeStreamRouteRef,
                onStateSnapshot = onStateSnapshot,
                onPlaybackReady = onPlaybackReady,
                onVideoSizeChanged = onVideoSizeChanged,
                onTracksUpdated = onTracksUpdated,
                onEnded = onEnded,
                onError = onError,
                onFallbackToMpv = { resumePosMs, _ ->
                    session.engineResumeMs = resumePosMs.coerceAtLeast(0L)
                    session.engineFallbackToMpv = true
                    session.invalidatePlaybackInfo()
                    ui.hudMessage = "当前片源已自动切换 MPV 内核"
                },
                prefetchedSubtitlesProvider = prefetchedProvider,
                selectedExternalSubKeyProvider = selectedExtProvider,
                onLeaseEnded = onLeaseEnded,
                sharedControl = sessionControl,
            )
        } else {
            MpvPlaybackEngine(
                onLeaseEnded = onLeaseEnded,
                context = controller.context,
                request = request,
                prefs = controller.playbackPrefs,
                initialStartPositionMs = effectiveStartMs,
                activeStreamRouteRef = session.activeStreamRouteRef,
                onStateSnapshot = onStateSnapshot,
                onPlaybackReady = onPlaybackReady,
                onVideoSizeChanged = onVideoSizeChanged,
                onTracksUpdated = onTracksUpdated,
                onEnded = onEnded,
                onError = onError,
                prefetchedSubtitlesProvider = prefetchedProvider,
                selectedExternalSubKeyProvider = selectedExtProvider,
                deferRemoteSubtitlesToPrefetcher = true,
                sharedControl = sessionControl,
            )
        }
        engine.setResizeMode(ui.resizeModeIndex)
        // 重新起播后恢复本轮字幕时间差。
        engine.setSubtitleDelay(session.subtitleDelaySeconds)
        session.mpvEngineHolder = engine
        onDispose {
            // 仅释放被替换的底层内核，不提前结算播放授权或发送 stop（由会话级 DisposableEffect 统一结算）。
            val pos = engine.positionMs.coerceAtLeast(0L)
            val dur = engine.durationMs.coerceAtLeast(0L)
            controller.recordResumeHistory(pos, dur)
            if (session.mpvEngineHolder === engine) {
                session.mpvEngineHolder = null
            }
            engine.release()
        }
    }
}

/** 随播放器生命周期维护窗口方向、画中画及媒体会话。 */
@Composable
private fun PlayerWindowPipAndSessionEffects(
    controller: PlayerRuntimeController,
    activity: Activity?,
    initialOrientation: Int,
) {
    val hostView = LocalView.current
    val request = controller.request
    val ui = controller.ui
    val session = controller.session

    DisposableEffect(activity, hostView, request.isAudio, ui.controlsVisible, ui.isInPipMode) {
        val window = activity?.window
        val insetsController = if (window != null) WindowCompat.getInsetsController(window, hostView) else null
        if (!request.isAudio && insetsController != null) {
            insetsController.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            if (!ui.controlsVisible && !ui.isInPipMode) {
                insetsController.hide(WindowInsetsCompat.Type.systemBars())
            } else {
                insetsController.show(WindowInsetsCompat.Type.systemBars())
            }
        }
        onDispose {
            insetsController?.show(WindowInsetsCompat.Type.systemBars())
        }
    }

    DisposableEffect(hostView, activity, request.isAudio) {
        val prevKeepScreenOn = hostView.keepScreenOn
        if (!request.isAudio) {
            hostView.keepScreenOn = true
        }
        val compActivity = activity as? ComponentActivity
        val pipListener = Consumer<PictureInPictureModeChangedInfo> { info ->
            ui.isInPipMode = info.isInPictureInPictureMode
            if (info.isInPictureInPictureMode) {
                ui.dismissSheetsOnPipEnter()
            }
            ui.danmakuOverlayRef?.syncPlayback(
                positionMs = controller.activeCurrentPositionMs(),
                playing = controller.activeIsPlaying(),
                rate = controller.currentSelectedSpeed,
                inPip = info.isInPictureInPictureMode,
            )
        }
        compActivity?.addOnPictureInPictureModeChangedListener(pipListener)
        onDispose {
            compActivity?.removeOnPictureInPictureModeChangedListener(pipListener)
            PlaybackPipBridge.onUserLeaveHintCallback = null
            if (activity != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !request.isAudio) {
                runCatching {
                    activity.setPictureInPictureParams(
                        PictureInPictureParams.Builder().setAutoEnterEnabled(false).build(),
                    )
                }
            }
            hostView.keepScreenOn = prevKeepScreenOn
            if (activity != null) {
                if (!request.isAudio) {
                    activity.requestedOrientation = initialOrientation
                }
                val lp = activity.window.attributes
                if (lp.screenBrightness >= 0f) {
                    lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    activity.window.attributes = lp
                }
            }
        }
    }

    LaunchedEffect(activity, request.isAudio, controller.isPlaying, controller.playbackPrefs.autoPip, ui.videoAspectRatio) {
        if (activity == null || request.isAudio) {
            PlaybackPipBridge.onUserLeaveHintCallback = null
            return@LaunchedEffect
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PlaybackPipBridge.onUserLeaveHintCallback = null
            runCatching {
                val params = PictureInPictureParams.Builder()
                    .setAspectRatio(ui.videoAspectRatio)
                    .setAutoEnterEnabled(controller.isPlaying && controller.playbackPrefs.autoPip)
                    .build()
                activity.setPictureInPictureParams(params)
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            PlaybackPipBridge.onUserLeaveHintCallback = {
                if (controller.activeIsPlaying() && controller.playbackPrefs.autoPip && !activity.isInPictureInPictureMode) {
                    runCatching {
                        val params = PictureInPictureParams.Builder()
                            .setAspectRatio(ui.videoAspectRatio)
                            .build()
                        activity.enterPictureInPictureMode(params)
                    }
                }
            }
        }
    }

    val sessionBridgePlayer = session.mpvEngineHolder?.sessionPlayer
    DisposableEffect(sessionBridgePlayer, controller.ownsPlayer, request.isAudio, request.queueIndex, request.queue.size) {
        if (controller.ownsPlayer && !request.isAudio && sessionBridgePlayer != null) {
            PlaybackServiceBridge.attachActivePlayer(
                context = controller.context,
                sessionPlayer = sessionBridgePlayer,
                canSkipPrevious = { controller.activeCurrentPositionMs() > 3_000L || controller.hasPrevVideoEpisode },
                canSkipNext = { controller.hasNextVideoEpisode },
                onSkipPrevious = {
                    if (controller.activeCurrentPositionMs() > 3_000L || !controller.hasPrevVideoEpisode) {
                        controller.activeSeekTo(0L)
                    } else {
                        controller.switchVideoEpisode(request.queueIndex - 1)
                    }
                },
                onSkipNext = {
                    if (controller.hasNextVideoEpisode) {
                        controller.switchVideoEpisode(request.queueIndex + 1)
                    }
                },
            )
        }
        onDispose {
            if (controller.ownsPlayer && sessionBridgePlayer != null) {
                PlaybackServiceBridge.detachIfMatching(sessionBridgePlayer)
            }
        }
    }

    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, controller.ownsPlayer, request.url) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if ((event == androidx.lifecycle.Lifecycle.Event.ON_PAUSE || event == androidx.lifecycle.Lifecycle.Event.ON_STOP) &&
                controller.ownsPlayer && !request.isAudio
            ) {
                val pos = controller.activeCurrentPositionMs().coerceAtLeast(0L)
                val dur = controller.activeDurationMs().coerceAtLeast(0L)
                if (pos > 0L) {
                    controller.recordResumeHistory(pos, dur)
                    controller.dispatchVideoSync("background", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = !controller.activeIsPlaying())
                }
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
}

/** 定时读取当前内核进度并同步弹幕、断点及服务端播放状态。 */
@Composable
private fun PlayerProgressTickerEffect(controller: PlayerRuntimeController) {
    val request = controller.request
    val session = controller.session
    val ui = controller.ui
    LaunchedEffect(controller.audioPlayer, session.mpvEngineHolder, controller.ownsPlayer, request.url) {
        var tick = 0
        while (true) {
            val playing = controller.activeIsPlaying()
            val pos = controller.activeCurrentPositionMs().coerceAtLeast(0L)
            val dur = controller.activeDurationMs().coerceAtLeast(1L)
            controller.isPlaying = playing
            session.positionMs = pos
            session.durationMs = dur
            if (!request.isAudio && request.danmakuEnabled) {
                val activeRate = if (ui.isLongPressBoost) 2.0f else controller.currentSelectedSpeed
                ui.danmakuOverlayRef?.syncPlayback(
                    positionMs = pos,
                    playing = playing,
                    rate = activeRate,
                    inPip = ui.isInPipMode,
                )
            }
            tick++
            if (controller.ownsPlayer && !request.isAudio && (dur > 1L || pos > 0L)) {
                if (tick % 3 == 0) {
                    controller.dispatchVideoSync("tick", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = !playing)
                }
                if (tick % 25 == 0) {
                    controller.recordResumeHistory(pos, dur)
                }
            }
            delay(400L)
        }
    }
}

/** 展示续播位置，允许从头播放或收起提示。 */
@kotlin.OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun ResumeFromHistoryBanner(
    savedMs: Long?,
    onRestartFromZero: () -> Unit,
    onDismiss: () -> Unit,
    actionFocusRequester: FocusRequester? = null,
    downFocusRequester: FocusRequester? = null,
    modifier: Modifier = Modifier,
) {
    if (savedMs == null) return
    val colors = LocalMoviePilotColors.current
    val isTelevision = rememberIsTelevision()
    Surface(
        shape = CircleShape,
        color = Color(0xDD171B26),
        modifier = modifier
            .border(0.8.dp, Color.White.copy(alpha = 0.18f), CircleShape),
    ) {
        Row(
            modifier = Modifier.padding(start = 14.dp, end = if (isTelevision) 14.dp else 8.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(Icons.Rounded.Replay, contentDescription = null, tint = colors.accent, modifier = Modifier.size(16.dp))
            Text(
                text = "已从 ${formatDurationMs(savedMs)} 继续播放",
                color = Color.White,
                fontSize = 12.5.sp,
                fontWeight = FontWeight.Medium,
            )
            Surface(
                onClick = onRestartFromZero,
                shape = CircleShape,
                color = colors.accent,
                modifier = Modifier
                    .then(if (actionFocusRequester != null) Modifier.focusRequester(actionFocusRequester) else Modifier)
                    .then(
                        if (isTelevision && downFocusRequester != null) {
                            Modifier.focusProperties {
                                up = FocusRequester.Cancel
                                left = FocusRequester.Cancel
                                right = FocusRequester.Cancel
                                down = downFocusRequester
                            }
                        } else {
                            Modifier
                        },
                    )
                    .remoteFocusHighlight(CircleShape, fillOnFocus = false),
            ) {
                Text(
                    text = "从头开始",
                    color = colors.primaryButtonFg,
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
            if (!isTelevision) {
                IconButton(
                    onClick = onDismiss,
                    modifier = Modifier.remoteFocusHighlight(CircleShape),
                ) {
                    Icon(Icons.Rounded.Close, contentDescription = "关闭提示", tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(16.dp))
                }
            }
        }
    }
}

/** 蓝光主正片进入时询问是否续播；默认从头播，点“继续播放”才跳转。 */
@kotlin.OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun BlurayResumePrompt(
    savedMs: Long?,
    onContinue: () -> Unit,
    onDismiss: () -> Unit,
    actionFocusRequester: FocusRequester? = null,
    downFocusRequester: FocusRequester? = null,
    modifier: Modifier = Modifier,
) {
    if (savedMs == null) return
    val colors = LocalMoviePilotColors.current
    val isTelevision = rememberIsTelevision()
    Surface(
        shape = CircleShape,
        color = Color(0xDD171B26),
        modifier = modifier
            .border(0.8.dp, Color.White.copy(alpha = 0.18f), CircleShape),
    ) {
        Row(
            modifier = Modifier.padding(start = 14.dp, end = if (isTelevision) 14.dp else 8.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(Icons.Rounded.Replay, contentDescription = null, tint = colors.accent, modifier = Modifier.size(16.dp))
            Text(
                text = "上次看到 ${formatDurationMs(savedMs)}，是否继续播放？",
                color = Color.White,
                fontSize = 12.5.sp,
                fontWeight = FontWeight.Medium,
            )
            Surface(
                onClick = onContinue,
                shape = CircleShape,
                color = colors.accent,
                modifier = Modifier
                    .then(if (actionFocusRequester != null) Modifier.focusRequester(actionFocusRequester) else Modifier)
                    .then(
                        if (isTelevision && downFocusRequester != null) {
                            Modifier.focusProperties {
                                up = FocusRequester.Cancel
                                left = FocusRequester.Cancel
                                right = FocusRequester.Cancel
                                down = downFocusRequester
                            }
                        } else {
                            Modifier
                        },
                    )
                    .remoteFocusHighlight(CircleShape, fillOnFocus = false),
            ) {
                Text(
                    text = "继续播放",
                    color = colors.primaryButtonFg,
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
            if (!isTelevision) {
                IconButton(
                    onClick = onDismiss,
                    modifier = Modifier.remoteFocusHighlight(CircleShape),
                ) {
                    Icon(Icons.Rounded.Close, contentDescription = "从头播放", tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(16.dp))
                }
            }
        }
    }
}

/** 在底部弹层选择播放倍速。 */
@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SpeedSelectorBottomSheet(
    visible: Boolean,
    speeds: List<Float>,
    selectedIndex: Int,
    onSelectSpeed: (Int, Float) -> Unit,
    onDismiss: () -> Unit,
) {
    if (!visible) return
    val colors = LocalMoviePilotColors.current
    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text("选择播放倍速", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            LazyColumn(
                modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                itemsIndexed(speeds) { idx, spd ->
                    val selected = idx == selectedIndex
                    val label = if (abs(spd - 1.0f) < 0.01f) "1.0x（正常原速）" else "${spd}x"
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(16.dp))
                            .background(if (selected) colors.activeIndicator else colors.surfaceContainerLow)
                            .remoteFocusHighlight(RoundedCornerShape(16.dp))
                            .clickable { onSelectSpeed(idx, spd) }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = label,
                            color = colors.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
                        )
                        if (selected) {
                            Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
            Spacer(Modifier.height(14.dp))
        }
    }
}

/** 按可用空间编排音频播放页、歌词及队列。 */
@Composable
private fun NativeAudioPlayerStage(
    controller: PlayerRuntimeController,
    canMinimizeAudio: Boolean,
    audioShuffleEnabled: Boolean,
    audioRepeatMode: Int,
    onUpdateAudioShuffle: ((Boolean) -> Unit)?,
    onUpdateAudioRepeatMode: ((Int) -> Unit)?,
    onAudioSkipPrevious: (() -> Unit)?,
    onAudioSkipNext: (() -> Unit)?,
    onClose: () -> Unit,
    onMinimizeToMiniBar: (() -> Unit)?,
    onSwitchRequest: ((MediaPlaybackRequest) -> Unit)?,
) {
    val request = controller.request
    val session = controller.session
    val ui = controller.ui
    val cfg = LocalConfiguration.current
    val isTelevision = rememberIsTelevision()
    val reduceMotion = rememberReduceMotion()
    val isLandscape = cfg.orientation == Configuration.ORIENTATION_LANDSCAPE || cfg.screenWidthDp > cfg.screenHeightDp
    val compactHeight = cfg.screenHeightDp < 480
    val playButtonFocus = remember { FocusRequester() }
    val handledMediaDownTimes = remember { mutableMapOf<Int, Long>() }

    LaunchedEffect(isTelevision, ui.anySheetOpen) {
        if (isTelevision && !ui.anySheetOpen) {
            androidx.compose.runtime.withFrameNanos { }
            runCatching { playButtonFocus.requestFocus() }
        }
    }

    val displayRequest = remember(request, session.embeddedAudioMeta) {
        EmbeddedAudioMetadataFetcher.applyToRequest(request, session.embeddedAudioMeta)
    }
    val resolvedArtworkModel: Any? = displayRequest.artworkUrl?.takeIf { it.isNotBlank() }
        ?: displayRequest.artworkBytes?.takeIf { it.isNotEmpty() }
    val playerPalette = rememberArtworkPlayerPalette(displayRequest.artworkUrl, displayRequest.artworkBytes)

    val lrcLines = remember(displayRequest.lyricsLrc) { parseLrcLyrics(displayRequest.lyricsLrc) }
    val plainLyricsLines = remember(displayRequest.lyricsLrc, lrcLines) {
        if (lrcLines.isEmpty()) EmbeddedAudioMetadataFetcher.extractPlainLyricsLines(displayRequest.lyricsLrc) else emptyList()
    }
    val lrcListState = rememberLazyListState()
    val activeLrcIdx = remember(session.positionMs, lrcLines) {
        lrcLines.indexOfLast { it.timeMs <= session.positionMs }.coerceAtLeast(0)
    }
    LaunchedEffect(activeLrcIdx, lrcLines.size, ui.showLyricsView) {
        if (ui.showLyricsView && lrcLines.isNotEmpty()) {
            lrcListState.animateScrollToItem((activeLrcIdx - 2).coerceAtLeast(0))
        }
    }

    val effectiveShuffle = if (onUpdateAudioShuffle != null) audioShuffleEnabled else ui.localShuffle
    val effectiveRepeatMode = if (onUpdateAudioRepeatMode != null) audioRepeatMode else ui.localRepeatMode
    val defaultAudioSpeedIdx = controller.speeds.indexOf(1.0f).coerceAtLeast(0)
    val currentAudioSpeedLabel = "${controller.speeds.getOrElse(controller.speedIndex) { 1.0f }}x"
    val audioDockActions = buildList {
        add(
            ExpressiveDockAction(
                icon = Icons.Rounded.Lyrics,
                contentDescription = "同步歌词",
                active = ui.showLyricsView,
                onClick = { ui.showLyricsView = !ui.showLyricsView },
            ),
        )
        add(
            ExpressiveDockAction(
                icon = Icons.Rounded.Shuffle,
                contentDescription = "随机播放",
                active = effectiveShuffle,
                onClick = {
                    val nextVal = !effectiveShuffle
                    if (onUpdateAudioShuffle != null) onUpdateAudioShuffle(nextVal) else ui.localShuffle = nextVal

                    ui.hudMessage = if (nextVal) "已开启随机播放" else "已关闭随机播放"
                },
            ),
        )
        add(
            ExpressiveDockAction(
                icon = if (effectiveRepeatMode == Player.REPEAT_MODE_ONE) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat,
                contentDescription = "循环模式",
                active = effectiveRepeatMode != Player.REPEAT_MODE_OFF,
                onClick = {
                    val nextMode = when (effectiveRepeatMode) {
                        Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
                        Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
                        else -> Player.REPEAT_MODE_OFF
                    }
                    if (onUpdateAudioRepeatMode != null) onUpdateAudioRepeatMode(nextMode) else ui.localRepeatMode = nextMode
                    ui.hudMessage = when (nextMode) {
                        Player.REPEAT_MODE_ALL -> "列表循环"
                        Player.REPEAT_MODE_ONE -> "单曲循环"
                        else -> "顺序播放"
                    }
                },
            ),
        )
        if (request.queue.size > 1) {
            add(
                ExpressiveDockAction(
                    icon = Icons.AutoMirrored.Rounded.QueueMusic,
                    contentDescription = "播放队列",
                    active = ui.showQueueSheet,
                    onClick = { ui.showQueueSheet = true },
                ),
            )
        }
        add(
            ExpressiveDockAction(
                icon = Icons.Rounded.Cast,
                contentDescription = "投屏与输出设备",
                active = ui.showCastSheet,
                onClick = { ui.showCastSheet = true },
            ),
        )
    }

    val onPreviousTrack = {
        if (controller.activeCurrentPositionMs() > 3_000L) {
            controller.activeSeekTo(0L)
            ui.hudMessage = "已回到本曲开头"
        } else if (onAudioSkipPrevious != null && request.queue.size > 1) {
            onAudioSkipPrevious()
        } else if (request.queue.size > 1 && onSwitchRequest != null) {
            val prevIdx = (request.queueIndex - 1 + request.queue.size) % request.queue.size
            onSwitchRequest(request.queue[prevIdx].copy(queue = request.queue, queueIndex = prevIdx))
        } else {
            controller.activeSeekTo(0L)
        }
    }
    val onNextTrack = {
        if (onAudioSkipNext != null && request.queue.size > 1) {
            onAudioSkipNext()
        } else if (request.queue.size > 1 && onSwitchRequest != null) {
            val nextIdx = (request.queueIndex + 1) % request.queue.size
            onSwitchRequest(request.queue[nextIdx].copy(queue = request.queue, queueIndex = nextIdx))
        } else {
            controller.activeSeekTo((controller.activeCurrentPositionMs() + 15_000L).coerceAtMost(session.durationMs))
            ui.hudMessage = "快进 15 秒"
        }
    }
    val onBackOrMinimize = {
        if (canMinimizeAudio) onMinimizeToMiniBar?.invoke() else onClose()
        Unit
    }

    val audioRemoteKeyModifier = if (isTelevision) {
        Modifier.onPreviewKeyEvent { keyEvent ->
            val native = keyEvent.nativeKeyEvent
            val code = native.keyCode
            if (native.action == AndroidKeyEvent.ACTION_UP) {
                val handledTime = handledMediaDownTimes.remove(code)
                return@onPreviewKeyEvent handledTime == native.downTime
            }
            if (native.action != AndroidKeyEvent.ACTION_DOWN) return@onPreviewKeyEvent false
            if (handledMediaDownTimes[code] == native.downTime) return@onPreviewKeyEvent true
            if (native.repeatCount > 0 || native.isCanceled) return@onPreviewKeyEvent false
            val handled = when (code) {
                AndroidKeyEvent.KEYCODE_MEDIA_PLAY -> {
                    controller.activePlay()
                    ui.hudMessage = "继续播放"
                    true
                }
                AndroidKeyEvent.KEYCODE_MEDIA_PAUSE -> {
                    controller.activePause()
                    ui.hudMessage = "已暂停"
                    true
                }
                AndroidKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, AndroidKeyEvent.KEYCODE_HEADSETHOOK -> {
                    if (controller.activeIsPlaying()) {
                        controller.activePause()
                        ui.hudMessage = "已暂停"
                    } else {
                        controller.activePlay()
                        ui.hudMessage = "继续播放"
                    }
                    true
                }
                AndroidKeyEvent.KEYCODE_MEDIA_NEXT -> {
                    onNextTrack()
                    true
                }
                AndroidKeyEvent.KEYCODE_MEDIA_PREVIOUS -> {
                    onPreviousTrack()
                    true
                }
                AndroidKeyEvent.KEYCODE_MEDIA_REWIND -> {
                    val target = (controller.activeCurrentPositionMs() - 10_000L).coerceAtLeast(0L)
                    controller.activeSeekTo(target)
                    ui.hudMessage = "快退 10 秒"
                    true
                }
                AndroidKeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                    val target = (controller.activeCurrentPositionMs() + 10_000L).coerceAtMost(session.durationMs)
                    controller.activeSeekTo(target)
                    ui.hudMessage = "快进 10 秒"
                    true
                }
                else -> false
            }
            if (handled) handledMediaDownTimes[code] = native.downTime
            handled
        }.focusGroup()
    } else {
        Modifier
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(playerPalette.canvas)
            .then(audioRemoteKeyModifier),
    ) {
        if (isLandscape) {
            AudioLandscapeBody(
                controller = controller,
                displayRequest = displayRequest,
                resolvedArtworkModel = resolvedArtworkModel,
                playerPalette = playerPalette,
                compactHeight = compactHeight,
                canMinimizeAudio = canMinimizeAudio,
                isTelevision = isTelevision,
                reduceMotion = reduceMotion,
                playButtonFocus = playButtonFocus,
                lrcLines = lrcLines,
                plainLyricsLines = plainLyricsLines,
                lrcListState = lrcListState,
                activeLrcIdx = activeLrcIdx,
                audioDockActions = audioDockActions,
                currentSpeedLabel = currentAudioSpeedLabel,
                speedActive = controller.speedIndex != defaultAudioSpeedIdx,
                onBackOrMinimize = onBackOrMinimize,
                onStopAndClose = onClose,
                onPreviousTrack = onPreviousTrack,
                onNextTrack = onNextTrack,
            )
        } else {
            AudioPortraitBody(
                controller = controller,
                displayRequest = displayRequest,
                resolvedArtworkModel = resolvedArtworkModel,
                playerPalette = playerPalette,
                canMinimizeAudio = canMinimizeAudio,
                isTelevision = isTelevision,
                reduceMotion = reduceMotion,
                playButtonFocus = playButtonFocus,
                lrcLines = lrcLines,
                plainLyricsLines = plainLyricsLines,
                lrcListState = lrcListState,
                activeLrcIdx = activeLrcIdx,
                audioDockActions = audioDockActions,
                currentSpeedLabel = currentAudioSpeedLabel,
                speedActive = controller.speedIndex != defaultAudioSpeedIdx,
                onBackOrMinimize = onBackOrMinimize,
                onStopAndClose = onClose,
                onPreviousTrack = onPreviousTrack,
                onNextTrack = onNextTrack,
            )
        }

        val topOverlayInsets = WindowInsets.systemBars.union(WindowInsets.displayCutout)
            .only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal)
        ResumeFromHistoryBanner(
            savedMs = session.resumeBannerPositionMs,
            onRestartFromZero = {
                controller.activeSeekTo(0L)
                controller.localHistoryStore.clearResumePosition(controller.instanceUrl, request.server, request.localResumeId)
                session.resumeBannerPositionMs = null
                ui.hudMessage = "已从头开始播放"
            },
            onDismiss = { session.resumeBannerPositionMs = null },
            modifier = Modifier
                .align(Alignment.TopCenter)
                .windowInsetsPadding(topOverlayInsets)
                .padding(top = if (compactHeight) 50.dp else 64.dp),
        )

        ui.hudMessage?.let { msg ->
            Box(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .windowInsetsPadding(topOverlayInsets)
                    .padding(top = if (compactHeight) 48.dp else 66.dp)
                    .clip(CircleShape)
                    .background(playerPalette.dock.copy(alpha = 0.92f))
                    .padding(horizontal = 16.dp, vertical = 7.dp),
            ) {
                Text(msg, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }

    AudioQueueBottomSheet(
        visible = ui.showQueueSheet,
        request = request,
        onSelectTrack = { nextReq ->
            onSwitchRequest?.invoke(nextReq)
            ui.showQueueSheet = false
        },
        onDismiss = { ui.showQueueSheet = false },
    )
    SpeedSelectorBottomSheet(
        visible = ui.showSpeedSheet,
        speeds = controller.speeds,
        selectedIndex = controller.speedIndex,
        onSelectSpeed = { idx, spd ->
            controller.speedIndex = idx
            controller.activeSetSpeed(spd)
            ui.hudMessage = "倍速：${spd}x"
            ui.showSpeedSheet = false
        },
        onDismiss = { ui.showSpeedSheet = false },
    )
    CastOptionsBottomSheet(
        visible = ui.showCastSheet,
        controller = controller,
        onDismiss = { ui.showCastSheet = false },
    )
}

/** 提供音频播放器的返回及附加操作入口。 */
@Composable
private fun AudioTopBar(
    compact: Boolean,
    canMinimizeAudio: Boolean,
    showLyricsView: Boolean,
    hasQueue: Boolean,
    currentSpeedLabel: String,
    speedActive: Boolean,
    playerPalette: PlayerExpressivePalette,
    onBackOrMinimize: () -> Unit,
    onToggleLyrics: () -> Unit,
    onOpenQueue: () -> Unit,
    onOpenSpeed: () -> Unit,
    onStopAndClose: () -> Unit,
) {
    var showMenu by remember { mutableStateOf(false) }
    val btnSz = if (compact) 38.dp else 44.dp
    val iconSz = if (compact) 22.dp else 24.dp
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Surface(
            onClick = onBackOrMinimize,
            shape = CircleShape,
            color = playerPalette.dock,
            modifier = Modifier.size(btnSz).remoteFocusHighlight(CircleShape),
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    imageVector = if (canMinimizeAudio) Icons.Rounded.KeyboardArrowDown else Icons.AutoMirrored.Rounded.ArrowBack,
                    contentDescription = if (canMinimizeAudio) "收起至迷你播放条" else "关闭播放器",
                    tint = playerPalette.onDock,
                    modifier = Modifier.size(iconSz),
                )
            }
        }

        Text(
            text = "正在播放",
            color = playerPalette.onCanvas.copy(alpha = 0.92f),
            fontSize = if (compact) 15.sp else 18.sp,
            fontWeight = FontWeight.Medium,
        )

        Box {
            Surface(
                onClick = { showMenu = true },
                shape = CircleShape,
                color = if (speedActive) playerPalette.accent else playerPalette.dock,
                modifier = Modifier.size(btnSz).remoteFocusHighlight(CircleShape),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = Icons.Rounded.MoreHoriz,
                        contentDescription = "更多选项",
                        tint = if (speedActive) playerPalette.onAccent else playerPalette.onDock,
                        modifier = Modifier.size(iconSz),
                    )
                }
            }
            DropdownMenu(
                expanded = showMenu,
                onDismissRequest = { showMenu = false },
            ) {
                DropdownMenuItem(
                    text = { Text(if (showLyricsView) "返回封面视图" else "全屏歌词视图") },
                    leadingIcon = { Icon(Icons.Rounded.Lyrics, contentDescription = null) },
                    modifier = Modifier.remoteFocusHighlight(RoundedCornerShape(8.dp)),
                    onClick = {
                        showMenu = false
                        onToggleLyrics()
                    },
                )
                if (hasQueue) {
                    DropdownMenuItem(
                        text = { Text("播放队列") },
                        leadingIcon = { Icon(Icons.AutoMirrored.Rounded.QueueMusic, contentDescription = null) },
                        modifier = Modifier.remoteFocusHighlight(RoundedCornerShape(8.dp)),
                        onClick = {
                            showMenu = false
                            onOpenQueue()
                        },
                    )
                }
                DropdownMenuItem(
                    text = { Text("播放速度 ($currentSpeedLabel)") },
                    leadingIcon = { Icon(Icons.Rounded.Speed, contentDescription = null) },
                    modifier = Modifier.remoteFocusHighlight(RoundedCornerShape(8.dp)),
                    onClick = {
                        showMenu = false
                        onOpenSpeed()
                    },
                )
                HorizontalDivider()
                DropdownMenuItem(
                    text = { Text("停止并关闭") },
                    leadingIcon = { Icon(Icons.Rounded.Close, contentDescription = null) },
                    modifier = Modifier.remoteFocusHighlight(RoundedCornerShape(8.dp)),
                    onClick = {
                        showMenu = false
                        onStopAndClose()
                    },
                )
            }
        }
    }
}

/** 排列音频切歌、播放和循环控制按钮。 */
@Composable
private fun AudioTransportRow(
    compact: Boolean,
    isPlaying: Boolean,
    hasMultiQueue: Boolean,
    playerPalette: PlayerExpressivePalette,
    playButtonFocus: FocusRequester? = null,
    onPrevious: () -> Unit,
    onTogglePlay: () -> Unit,
    onNext: () -> Unit,
) {
    val sideBtnSz = if (compact) 54.dp else 72.dp
    val sideIconSz = if (compact) 24.dp else 28.dp
    val playW = if (compact) 72.dp else 88.dp
    val playH = if (compact) 60.dp else 78.dp
    val playIconSz = if (compact) 30.dp else 36.dp
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(if (compact) 14.dp else 16.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Surface(
            onClick = onPrevious,
            shape = CircleShape,
            color = playerPalette.buttonBg,
            modifier = Modifier.size(sideBtnSz).remoteFocusHighlight(CircleShape),
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    imageVector = Icons.Rounded.SkipPrevious,
                    contentDescription = "上一首",
                    tint = playerPalette.onButtonBg,
                    modifier = Modifier.size(sideIconSz),
                )
            }
        }

        ExpressiveMorphingPlayButton(
            isPlaying = isPlaying,
            onClick = onTogglePlay,
            containerColor = playerPalette.accent,
            contentColor = playerPalette.onAccent,
            width = playW,
            height = playH,
            iconSize = playIconSz,
            modifier = Modifier
                .then(if (playButtonFocus != null) Modifier.focusRequester(playButtonFocus) else Modifier)
                .remoteFocusHighlight(RoundedCornerShape(if (isPlaying) 22.dp else (playH / 2)), fillOnFocus = false),
        )

        Surface(
            onClick = onNext,
            shape = CircleShape,
            color = playerPalette.buttonBg,
            modifier = Modifier.size(sideBtnSz).remoteFocusHighlight(CircleShape),
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    imageVector = if (hasMultiQueue) Icons.Rounded.SkipNext else Icons.Rounded.Forward10,
                    contentDescription = "下一首",
                    tint = playerPalette.onButtonBg,
                    modifier = Modifier.size(sideIconSz),
                )
            }
        }
    }
}

/** Android TV 音频底部操作坞：在保留分组胶囊形态的同时为每个遥控器焦点项提供高对比白环。 */
@Composable
private fun TvAudioGroupedActionDock(
    actions: List<ExpressiveDockAction>,
    dockColor: Color,
    buttonColor: Color,
    activeButtonColor: Color,
    iconColor: Color,
    activeIconColor: Color,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .background(dockColor, RoundedCornerShape(30.dp))
            .padding(6.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        actions.forEachIndexed { idx, action ->
            val shape = when {
                actions.size == 1 -> CircleShape
                idx == 0 -> RoundedCornerShape(topStart = 24.dp, bottomStart = 24.dp, topEnd = 10.dp, bottomEnd = 10.dp)
                idx == actions.lastIndex -> RoundedCornerShape(topStart = 10.dp, bottomStart = 10.dp, topEnd = 24.dp, bottomEnd = 24.dp)
                else -> RoundedCornerShape(10.dp)
            }
            Surface(
                onClick = action.onClick,
                shape = shape,
                color = if (action.active) activeButtonColor else buttonColor,
                modifier = Modifier
                    .weight(1f)
                    .height(48.dp)
                    .remoteFocusHighlight(shape, fillOnFocus = !action.active),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = action.icon,
                        contentDescription = action.contentDescription,
                        tint = if (action.active) activeIconColor else iconColor,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }
        }
    }
}

/** 为 TV 音频进度条提供方向键左右 10 秒步进与确认键播控支持。 */
private fun Modifier.tvAudioSeekTrackControl(
    isTelevision: Boolean,
    controller: PlayerRuntimeController,
): Modifier {
    if (!isTelevision) return this
    return this
        .remoteFocusHighlight(RoundedCornerShape(12.dp))
        .onPreviewKeyEvent { keyEvent ->
            val native = keyEvent.nativeKeyEvent
            if (native.action != AndroidKeyEvent.ACTION_DOWN) return@onPreviewKeyEvent false
            when (native.keyCode) {
                AndroidKeyEvent.KEYCODE_DPAD_LEFT -> {
                    val target = (controller.activeCurrentPositionMs() - 10_000L).coerceAtLeast(0L)
                    controller.activeSeekTo(target)
                    controller.ui.hudMessage = "跳转至 ${formatDurationMs(target)}"
                    true
                }
                AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> {
                    val target = (controller.activeCurrentPositionMs() + 10_000L).coerceAtMost(controller.session.durationMs)
                    controller.activeSeekTo(target)
                    controller.ui.hudMessage = "跳转至 ${formatDurationMs(target)}"
                    true
                }
                AndroidKeyEvent.KEYCODE_DPAD_CENTER,
                AndroidKeyEvent.KEYCODE_ENTER,
                AndroidKeyEvent.KEYCODE_NUMPAD_ENTER,
                -> {
                    if (controller.activeIsPlaying()) {
                        controller.activePause()
                        controller.ui.hudMessage = "已暂停"
                    } else {
                        controller.activePlay()
                        controller.ui.hudMessage = "继续播放"
                    }
                    true
                }
                else -> false
            }
        }
        .focusable()
}

/** 在横屏下并排展示封面与音频播放控件。 */
@Composable
private fun AudioLandscapeBody(
    controller: PlayerRuntimeController,
    displayRequest: MediaPlaybackRequest,
    resolvedArtworkModel: Any?,
    playerPalette: PlayerExpressivePalette,
    compactHeight: Boolean,
    canMinimizeAudio: Boolean,
    isTelevision: Boolean,
    reduceMotion: Boolean,
    playButtonFocus: FocusRequester,
    lrcLines: List<LrcLine>,
    plainLyricsLines: List<String>,
    lrcListState: LazyListState,
    activeLrcIdx: Int,
    audioDockActions: List<ExpressiveDockAction>,
    currentSpeedLabel: String,
    speedActive: Boolean,
    onBackOrMinimize: () -> Unit,
    onStopAndClose: () -> Unit,
    onPreviousTrack: () -> Unit,
    onNextTrack: () -> Unit,
) {
    val ui = controller.ui
    val session = controller.session
    val progress = (session.positionMs.toFloat() / session.durationMs.toFloat()).coerceIn(0f, 1f)
    val displayPositionMs = if (ui.draggingProgress >= 0f) (ui.draggingProgress * session.durationMs).toLong() else session.positionMs
    val rightDurationLabel = if (ui.showRemainingTime && session.durationMs > 1_000L) {
        "-${formatDurationMs((session.durationMs - displayPositionMs).coerceAtLeast(0L))}"
    } else {
        formatDurationMs(session.durationMs)
    }

    Row(
        modifier = Modifier
            .fillMaxSize()
            .windowInsetsPadding(WindowInsets.systemBars.union(WindowInsets.displayCutout))
            .padding(horizontal = 20.dp, vertical = if (compactHeight) 8.dp else 16.dp),
        horizontalArrangement = Arrangement.spacedBy(22.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BoxWithConstraints(
            modifier = Modifier
                .weight(0.44f)
                .fillMaxHeight(),
            contentAlignment = Alignment.Center,
        ) {
            val artSide = minOf(maxWidth * 0.90f, maxHeight * 0.82f)
            Box(
                modifier = Modifier
                    .size(artSide)
                    .shadow(
                        elevation = 16.dp,
                        shape = RoundedCornerShape(26.dp),
                        ambientColor = Color.Black.copy(alpha = 0.45f),
                        spotColor = Color.Black.copy(alpha = 0.45f),
                    )
                    .clip(RoundedCornerShape(26.dp))
                    .background(playerPalette.buttonBg),
                contentAlignment = Alignment.Center,
            ) {
                if (resolvedArtworkModel != null) {
                    AsyncImage(
                        model = resolvedArtworkModel,
                        contentDescription = displayRequest.title,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = playerPalette.accent, modifier = Modifier.size(72.dp))
                }
            }
        }

        Column(
            modifier = Modifier
                .weight(0.56f)
                .fillMaxHeight(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(if (compactHeight) 6.dp else 12.dp),
        ) {
            AudioTopBar(
                compact = compactHeight,
                canMinimizeAudio = canMinimizeAudio,
                showLyricsView = ui.showLyricsView,
                hasQueue = controller.request.queue.size > 1,
                currentSpeedLabel = currentSpeedLabel,
                speedActive = speedActive,
                playerPalette = playerPalette,
                onBackOrMinimize = onBackOrMinimize,
                onToggleLyrics = { ui.showLyricsView = !ui.showLyricsView },
                onOpenQueue = { ui.showQueueSheet = true },
                onOpenSpeed = { ui.showSpeedSheet = true },
                onStopAndClose = onStopAndClose,
            )

            AnimatedContent(
                targetState = ui.showLyricsView,
                transitionSpec = {
                    if (reduceMotion) EnterTransition.None togetherWith ExitTransition.None
                    else fadeIn(tween(220)) togetherWith fadeOut(tween(160))
                },
                modifier = Modifier.fillMaxWidth().weight(1f),
                label = "audioLandscapeStage",
            ) { lyricsMode ->
                if (!lyricsMode) {
                    Column(
                        modifier = Modifier.fillMaxSize(),
                        verticalArrangement = Arrangement.Center,
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Text(
                            text = displayRequest.title,
                            color = playerPalette.onCanvas,
                            fontSize = if (compactHeight) 20.sp else 22.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                        if (displayRequest.subtitle.isNotBlank()) {
                            Spacer(Modifier.height(4.dp))
                            Text(
                                text = displayRequest.subtitle,
                                color = playerPalette.onCanvas.copy(alpha = 0.74f),
                                fontSize = if (compactHeight) 14.sp else 15.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                textAlign = TextAlign.Center,
                            )
                        }
                        val previewLyric = lrcLines.getOrNull(activeLrcIdx)?.text?.takeIf { it.isNotBlank() }
                            ?: plainLyricsLines.firstOrNull()
                        if (!previewLyric.isNullOrBlank()) {
                            Spacer(Modifier.height(8.dp))
                            Text(
                                text = previewLyric,
                                color = playerPalette.accent,
                                fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                textAlign = TextAlign.Center,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(10.dp))
                                    .remoteFocusHighlight(RoundedCornerShape(10.dp))
                                    .clickable { ui.showLyricsView = true }
                                    .padding(horizontal = 10.dp, vertical = 4.dp),
                            )
                        }
                    }
                } else {
                    Column(
                        modifier = Modifier.fillMaxSize(),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = listOfNotNull(displayRequest.title, displayRequest.subtitle.takeIf { it.isNotBlank() }).joinToString(" · "),
                            color = playerPalette.onCanvas.copy(alpha = 0.88f),
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        AudioLyricsListContent(
                            lrcLines = lrcLines,
                            plainLyricsLines = plainLyricsLines,
                            lrcListState = lrcListState,
                            activeLrcIdx = activeLrcIdx,
                            compact = compactHeight,
                            isPortrait = false,
                            textColor = playerPalette.onCanvas,
                            onSeekTo = { controller.activeSeekTo(it) },
                            modifier = Modifier.fillMaxWidth().weight(1f),
                        )
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(formatDurationMs(displayPositionMs), color = playerPalette.onCanvas.copy(alpha = 0.78f), fontSize = 12.sp)
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .tvAudioSeekTrackControl(isTelevision, controller)
                        .padding(horizontal = if (isTelevision) 6.dp else 0.dp),
                ) {
                    ExpressiveWavySlider(
                        value = if (ui.draggingProgress >= 0f) ui.draggingProgress else progress,
                        onValueChange = { ui.draggingProgress = it },
                        onValueChangeFinished = {
                            if (ui.draggingProgress >= 0f) {
                                controller.activeSeekTo((ui.draggingProgress * session.durationMs).toLong())
                                ui.draggingProgress = -1f
                            }
                        },
                        isPlaying = controller.isPlaying,
                        activeColor = playerPalette.accent,
                        inactiveColor = playerPalette.onCanvas.copy(alpha = 0.24f),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                Text(
                    text = rightDurationLabel,
                    color = playerPalette.onCanvas.copy(alpha = 0.74f),
                    fontSize = 12.sp,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .remoteFocusHighlight(RoundedCornerShape(8.dp))
                        .clickable { ui.showRemainingTime = !ui.showRemainingTime }
                        .padding(horizontal = 4.dp, vertical = 2.dp),
                )
            }

            AudioTransportRow(
                compact = compactHeight,
                isPlaying = controller.isPlaying,
                hasMultiQueue = controller.request.queue.size > 1,
                playerPalette = playerPalette,
                playButtonFocus = if (isTelevision) playButtonFocus else null,
                onPrevious = onPreviousTrack,
                onTogglePlay = { if (controller.activeIsPlaying()) controller.activePause() else controller.activePlay() },
                onNext = onNextTrack,
            )

            if (isTelevision) {
                TvAudioGroupedActionDock(
                    actions = audioDockActions,
                    dockColor = playerPalette.dock,
                    buttonColor = playerPalette.buttonBg.copy(alpha = 0.55f),
                    activeButtonColor = playerPalette.accent,
                    iconColor = playerPalette.onButtonBg.copy(alpha = 0.90f),
                    activeIconColor = playerPalette.onAccent,
                    modifier = Modifier.fillMaxWidth(0.90f),
                )
            } else {
                ExpressiveGroupedActionDock(
                    actions = audioDockActions,
                    dockColor = playerPalette.dock,
                    buttonColor = playerPalette.buttonBg.copy(alpha = 0.55f),
                    activeButtonColor = playerPalette.accent,
                    iconColor = playerPalette.onButtonBg.copy(alpha = 0.90f),
                    activeIconColor = playerPalette.onAccent,
                    modifier = Modifier.fillMaxWidth(0.90f),
                )
            }
        }
    }
}

/** 在竖屏下纵向编排音频信息与播放控件。 */
@Composable
private fun AudioPortraitBody(
    controller: PlayerRuntimeController,
    displayRequest: MediaPlaybackRequest,
    resolvedArtworkModel: Any?,
    playerPalette: PlayerExpressivePalette,
    canMinimizeAudio: Boolean,
    isTelevision: Boolean,
    reduceMotion: Boolean,
    playButtonFocus: FocusRequester,
    lrcLines: List<LrcLine>,
    plainLyricsLines: List<String>,
    lrcListState: LazyListState,
    activeLrcIdx: Int,
    audioDockActions: List<ExpressiveDockAction>,
    currentSpeedLabel: String,
    speedActive: Boolean,
    onBackOrMinimize: () -> Unit,
    onStopAndClose: () -> Unit,
    onPreviousTrack: () -> Unit,
    onNextTrack: () -> Unit,
) {
    val ui = controller.ui
    val session = controller.session
    val progress = (session.positionMs.toFloat() / session.durationMs.toFloat()).coerceIn(0f, 1f)
    val displayPositionMs = if (ui.draggingProgress >= 0f) (ui.draggingProgress * session.durationMs).toLong() else session.positionMs
    val rightDurationLabel = if (ui.showRemainingTime && session.durationMs > 1_000L) {
        "-${formatDurationMs((session.durationMs - displayPositionMs).coerceAtLeast(0L))}"
    } else {
        formatDurationMs(session.durationMs)
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .windowInsetsPadding(WindowInsets.systemBars.union(WindowInsets.displayCutout))
            .padding(horizontal = 24.dp, vertical = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        AudioTopBar(
            compact = false,
            canMinimizeAudio = canMinimizeAudio,
            showLyricsView = ui.showLyricsView,
            hasQueue = controller.request.queue.size > 1,
            currentSpeedLabel = currentSpeedLabel,
            speedActive = speedActive,
            playerPalette = playerPalette,
            onBackOrMinimize = onBackOrMinimize,
            onToggleLyrics = { ui.showLyricsView = !ui.showLyricsView },
            onOpenQueue = { ui.showQueueSheet = true },
            onOpenSpeed = { ui.showSpeedSheet = true },
            onStopAndClose = onStopAndClose,
        )

        Spacer(Modifier.height(22.dp))

        AnimatedContent(
            targetState = ui.showLyricsView,
            transitionSpec = {
                if (reduceMotion) EnterTransition.None togetherWith ExitTransition.None
                else fadeIn(tween(240)) togetherWith fadeOut(tween(180))
            },
            modifier = Modifier.fillMaxWidth().weight(1f),
            label = "audioPlayerStage",
        ) { lyricsMode ->
            if (!lyricsMode) {
                Column(
                    modifier = Modifier.fillMaxSize(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(0.84f)
                            .aspectRatio(1f)
                            .shadow(
                                elevation = 18.dp,
                                shape = RoundedCornerShape(28.dp),
                                ambientColor = Color.Black.copy(alpha = 0.45f),
                                spotColor = Color.Black.copy(alpha = 0.45f),
                            )
                            .clip(RoundedCornerShape(28.dp))
                            .background(playerPalette.buttonBg),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (resolvedArtworkModel != null) {
                            AsyncImage(
                                model = resolvedArtworkModel,
                                contentDescription = displayRequest.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = playerPalette.accent, modifier = Modifier.size(84.dp))
                        }
                    }
                    Spacer(Modifier.height(26.dp))
                    Text(
                        text = displayRequest.title,
                        color = playerPalette.onCanvas,
                        fontSize = 22.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        textAlign = TextAlign.Center,
                    )
                    if (displayRequest.subtitle.isNotBlank()) {
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = displayRequest.subtitle,
                            color = playerPalette.onCanvas.copy(alpha = 0.74f),
                            fontSize = 15.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                    }
                    val previewLyric = lrcLines.getOrNull(activeLrcIdx)?.text?.takeIf { it.isNotBlank() }
                        ?: plainLyricsLines.firstOrNull()
                    if (!previewLyric.isNullOrBlank()) {
                        Spacer(Modifier.height(10.dp))
                        Text(
                            text = previewLyric,
                            color = playerPalette.accent,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                            modifier = Modifier
                                .clip(RoundedCornerShape(10.dp))
                                .remoteFocusHighlight(RoundedCornerShape(10.dp))
                                .clickable { ui.showLyricsView = true }
                                .padding(horizontal = 10.dp, vertical = 4.dp),
                        )
                    }
                }
            } else {
                Column(
                    modifier = Modifier.fillMaxSize(),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(54.dp)
                                .clip(RoundedCornerShape(14.dp))
                                .background(playerPalette.buttonBg),
                            contentAlignment = Alignment.Center,
                        ) {
                            if (resolvedArtworkModel != null) {
                                AsyncImage(
                                    model = resolvedArtworkModel,
                                    contentDescription = displayRequest.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            } else {
                                Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = playerPalette.accent)
                            }
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(displayRequest.title, color = playerPalette.onCanvas, fontSize = 18.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (displayRequest.subtitle.isNotBlank()) {
                                Text(displayRequest.subtitle, color = playerPalette.onCanvas.copy(alpha = 0.74f), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                    AudioLyricsListContent(
                        lrcLines = lrcLines,
                        plainLyricsLines = plainLyricsLines,
                        lrcListState = lrcListState,
                        activeLrcIdx = activeLrcIdx,
                        compact = false,
                        isPortrait = true,
                        textColor = playerPalette.onCanvas,
                        onSeekTo = { controller.activeSeekTo(it) },
                        modifier = Modifier.fillMaxWidth().weight(1f),
                    )
                }
            }
        }

        Spacer(Modifier.height(14.dp))

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .tvAudioSeekTrackControl(isTelevision, controller)
                .padding(horizontal = if (isTelevision) 6.dp else 0.dp),
        ) {
            ExpressiveWavySlider(
                value = if (ui.draggingProgress >= 0f) ui.draggingProgress else progress,
                onValueChange = { ui.draggingProgress = it },
                onValueChangeFinished = {
                    if (ui.draggingProgress >= 0f) {
                        controller.activeSeekTo((ui.draggingProgress * session.durationMs).toLong())
                        ui.draggingProgress = -1f
                    }
                },
                isPlaying = controller.isPlaying,
                activeColor = playerPalette.accent,
                inactiveColor = playerPalette.onCanvas.copy(alpha = 0.24f),
            )
        }
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(formatDurationMs(displayPositionMs), color = playerPalette.onCanvas.copy(alpha = 0.74f), fontSize = 12.sp)
            Text(
                text = rightDurationLabel,
                color = playerPalette.onCanvas.copy(alpha = 0.74f),
                fontSize = 12.sp,
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .remoteFocusHighlight(RoundedCornerShape(8.dp))
                    .clickable { ui.showRemainingTime = !ui.showRemainingTime }
                    .padding(horizontal = 4.dp, vertical = 2.dp),
            )
        }

        Spacer(Modifier.height(22.dp))

        AudioTransportRow(
            compact = false,
            isPlaying = controller.isPlaying,
            hasMultiQueue = controller.request.queue.size > 1,
            playerPalette = playerPalette,
            playButtonFocus = if (isTelevision) playButtonFocus else null,
            onPrevious = onPreviousTrack,
            onTogglePlay = { if (controller.activeIsPlaying()) controller.activePause() else controller.activePlay() },
            onNext = onNextTrack,
        )

        Spacer(Modifier.height(24.dp))

        if (isTelevision) {
            TvAudioGroupedActionDock(
                actions = audioDockActions,
                dockColor = playerPalette.dock,
                buttonColor = playerPalette.buttonBg.copy(alpha = 0.55f),
                activeButtonColor = playerPalette.accent,
                iconColor = playerPalette.onButtonBg.copy(alpha = 0.90f),
                activeIconColor = playerPalette.onAccent,
                modifier = Modifier.fillMaxWidth(0.84f),
            )
        } else {
            ExpressiveGroupedActionDock(
                actions = audioDockActions,
                dockColor = playerPalette.dock,
                buttonColor = playerPalette.buttonBg.copy(alpha = 0.55f),
                activeButtonColor = playerPalette.accent,
                iconColor = playerPalette.onButtonBg.copy(alpha = 0.90f),
                activeIconColor = playerPalette.onAccent,
                modifier = Modifier.fillMaxWidth(0.84f),
            )
        }

        Spacer(Modifier.height(8.dp))
    }
}

/** 展示同步歌词并将用户选择的歌词行映射到播放位置。 */
@Composable
private fun AudioLyricsListContent(
    lrcLines: List<LrcLine>,
    plainLyricsLines: List<String>,
    lrcListState: LazyListState,
    activeLrcIdx: Int,
    compact: Boolean,
    isPortrait: Boolean,
    textColor: Color = Color.White,
    onSeekTo: (Long) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (lrcLines.isNotEmpty()) {
        LazyColumn(
            state = lrcListState,
            modifier = modifier,
            contentPadding = PaddingValues(vertical = if (isPortrait) 24.dp else 8.dp),
            verticalArrangement = Arrangement.spacedBy(if (isPortrait) 14.dp else 8.dp),
        ) {
            itemsIndexed(lrcLines) { idx, line ->
                val active = idx == activeLrcIdx
                val activeSz = if (isPortrait) 21.sp else (if (compact) 17.sp else 20.sp)
                val inactiveSz = if (isPortrait) 16.sp else 14.sp
                Text(
                    text = line.text,
                    color = if (active) textColor else textColor.copy(alpha = 0.45f),
                    fontSize = if (active) activeSz else inactiveSz,
                    fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                    lineHeight = if (isPortrait) 28.sp else (if (compact) 22.sp else 26.sp),
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .remoteFocusHighlight(RoundedCornerShape(10.dp))
                        .clickable { onSeekTo(line.timeMs) }
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }
    } else if (plainLyricsLines.isNotEmpty()) {
        LazyColumn(
            modifier = modifier,
            contentPadding = PaddingValues(vertical = if (isPortrait) 16.dp else 8.dp),
            verticalArrangement = Arrangement.spacedBy(if (isPortrait) 12.dp else 8.dp),
        ) {
            item {
                Text(
                    text = "内嵌歌词（纯文本，无时间轴）",
                    color = textColor.copy(alpha = 0.55f),
                    fontSize = 12.sp,
                )
            }
            itemsIndexed(plainLyricsLines) { _, line ->
                Text(
                    text = line,
                    color = textColor.copy(alpha = 0.88f),
                    fontSize = if (isPortrait) 16.sp else (if (compact) 14.sp else 16.sp),
                    fontWeight = FontWeight.Medium,
                    lineHeight = if (isPortrait) 26.sp else (if (compact) 21.sp else 24.sp),
                )
            }
        }
    } else {
        Box(modifier = modifier, contentAlignment = Alignment.Center) {
            Text("当前曲目暂未附带歌词", color = textColor.copy(alpha = 0.62f), fontSize = if (isPortrait) 15.sp else 14.sp)
        }
    }
}

/** 展示当前音频队列并按原队列顺序切换曲目。 */
@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AudioQueueBottomSheet(
    visible: Boolean,
    request: MediaPlaybackRequest,
    onSelectTrack: (MediaPlaybackRequest) -> Unit,
    onDismiss: () -> Unit,
) {
    if (!visible) return
    val colors = LocalMoviePilotColors.current
    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            val list = if (request.queue.isNotEmpty()) request.queue else listOf(request)
            Text(
                text = "播放队列 (${list.size})",
                color = colors.textPrimary,
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
            )
            LazyColumn(
                modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                itemsIndexed(list) { idx, track ->
                    val current = idx == request.queueIndex
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(16.dp))
                            .background(if (current) colors.activeIndicator else colors.surfaceContainerLow)
                            .remoteFocusHighlight(RoundedCornerShape(16.dp))
                            .clickable { onSelectTrack(track.copy(queue = list, queueIndex = idx)) }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Text(
                            text = "${idx + 1}",
                            color = if (current) colors.accent else colors.textMuted,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Column(modifier = Modifier.weight(1f)) {
                            Text(track.title, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (track.subtitle.isNotBlank()) {
                                Text(track.subtitle, color = colors.textSecondary, fontSize = 12.sp, maxLines = 1)
                            }
                        }
                        if (current) {
                            Icon(Icons.Rounded.GraphicEq, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

/** 视频加载期间只展示顶部标题/返回及居中进度圈。 */
@OptIn(UnstableApi::class)
@kotlin.OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun NativeVideoPlayerStage(
    controller: PlayerRuntimeController,
    activity: Activity?,
    danmakuPrefs: DanmakuPreferencesStore,
) {
    val colors = LocalMoviePilotColors.current
    val hostView = LocalView.current
    val cfg = LocalConfiguration.current
    val isLandscape = cfg.orientation == Configuration.ORIENTATION_LANDSCAPE || cfg.screenWidthDp > cfg.screenHeightDp
    val compactVideoHeight = isLandscape && cfg.screenHeightDp < 460

    val request = controller.request
    val ui = controller.ui
    val session = controller.session
    // 换集或换源时收起信息面板，避免停留在上一集的静态信息上。
    LaunchedEffect(request.url) { ui.showPlaybackInfo = false }
    // 播放信息打开时收起全部播放控件；关闭后恢复，避免面板后面还露着一排可点按钮。
    var playbackInfoEverOpened by remember { mutableStateOf(false) }
    LaunchedEffect(ui.showPlaybackInfo) {
        if (ui.showPlaybackInfo) {
            // 设置页写的是另一个 store 实例，打开前先同步磁盘上的最新配置。
            controller.playbackPrefs.reloadInfoSettings()
            playbackInfoEverOpened = true
            ui.controlsVisible = false
        } else if (playbackInfoEverOpened) {
            playbackInfoEverOpened = false
            ui.controlsVisible = true
            ui.bumpInteraction()
        }
    }
    val blurayMenuSession = remember(request.blurayMenuSessionId) {
        BlurayPlaybackSessions.get(request.blurayMenuSessionId)
    }
    val isTelevision = rememberIsTelevision()
    var blurayRemoteCollapsed by remember(request.blurayMenuSessionId) { mutableStateOf(false) }
    // 正片里按“菜单”时，libbluray 会解码出菜单 IG 层；界面把它叠在正在播放的正片上，视频继续播放。
    val blurayMenuGraphics = if (blurayMenuSession != null) {
        blurayMenuSession.engine.interactiveGraphics.collectAsState().value
    } else {
        null
    }
    // 顶层菜单浮层被 App 临时隐藏时，不参与显示判定。
    val blurayMenuHidden = if (blurayMenuSession != null) {
        blurayMenuSession.engine.menuHidden.collectAsState().value
    } else {
        false
    }
    // 正片播放中盘内残留的 IG 图层不算菜单画面，否则会误隐藏全部播放控件。
    val blurayInMovie = if (blurayMenuSession != null) {
        blurayMenuSession.engine.inMovie.collectAsState().value
    } else {
        false
    }
    // 正片里按「菜单」呼出的盘内弹出菜单：IG 层要叠在正片上显示。
    val blurayPopupVisible = if (blurayMenuSession != null) {
        blurayMenuSession.engine.popupVisible.collectAsState().value
    } else {
        false
    }
    val blurayMenuShowing =
        request.blurayMenuMode ||
            (blurayMenuGraphics != null && !blurayMenuHidden && (!blurayInMovie || blurayPopupVisible))

    // 选中标题时 IG 会先被光盘关闭，事件收集必须独立于叠层可见性。
    LaunchedEffect(blurayMenuSession, request.url) {
        val navigation = blurayMenuSession ?: return@LaunchedEffect
        navigation.engine.selected.collect { title ->
            if (title == null || title.playlistId == navigation.moviePlaylistId) return@collect
            val next = navigation.buildMovieRequest(title.clipName, title.playlistId)
            if (next == null) {
                ui.hudMessage = "无法打开所选蓝光标题"
                navigation.engine.sendKey(BlurayKey.ROOT_MENU)
                return@collect
            }
            navigation.moviePlaylistId = title.playlistId
            controller.switchToRequest(next.copy(
                blurayMenuSessionId = request.blurayMenuSessionId,
                blurayMenuMode = false,
            ))
        }
    }

    // 盘内请求回菜单（菜单键或正片结束自动导航）：不依赖菜单层是否显示，否则会停在黑屏。
    LaunchedEffect(blurayMenuSession) {
        val bdSession = blurayMenuSession ?: return@LaunchedEffect
        bdSession.engine.menuReturned.collect {
            val clip = bdSession.engine.menuClip.value ?: return@collect
            val next = runCatching { bdSession.buildMovieRequest(clip) }.getOrNull() ?: return@collect
            bdSession.moviePlaylistId = -1
            controller.switchToRequest(
                next.copy(
                    blurayMenuSessionId = request.blurayMenuSessionId,
                    blurayMenuMode = true,
                    itemId = "",
                    server = "",
                    mediaSourceId = "",
                    resumePositionMs = 0L,
                    disableSubtitles = true,
                ),
            )
        }
    }

    // 正片/特典播完：先让盘内回顶层菜单；无响应则强制重启菜单（bd_play_title(0)），避免黑屏。
    LaunchedEffect(session.blurayTitleEnded, blurayMenuSession) {
        val bdSession = blurayMenuSession ?: return@LaunchedEffect
        if (!session.blurayTitleEnded) return@LaunchedEffect
        session.blurayTitleEnded = false
        if (request.blurayMenuMode) return@LaunchedEffect
        android.util.Log.i("BlurayMenu", "title ended, request root menu")
        bdSession.engine.sendKey(BlurayKey.ROOT_MENU)
        if (withTimeoutOrNull(2_500L) { bdSession.engine.menuReturned.first() } != null) {
            android.util.Log.i("BlurayMenu", "root menu returned in time")
            return@LaunchedEffect
        }
        // 兜底：盘内没有响应 ROOT_MENU，直接重启菜单播放列表并重新解码 IG。
        val restarted = bdSession.engine.startMenu()
        android.util.Log.i("BlurayMenu", "restart menu fallback result=$restarted")
        if (withTimeoutOrNull(4_000L) { bdSession.engine.menuReturned.first() } != null) {
            android.util.Log.i("BlurayMenu", "menu returned after restart")
            return@LaunchedEffect
        }
        val clip = bdSession.engine.menuClip.value
        android.util.Log.i("BlurayMenu", "fallback clip=$clip")
        if (clip == null) return@LaunchedEffect
        val next = runCatching { bdSession.buildMovieRequest(clip) }.getOrNull() ?: return@LaunchedEffect
        bdSession.moviePlaylistId = -1
        controller.switchToRequest(
            next.copy(
                blurayMenuSessionId = request.blurayMenuSessionId,
                blurayMenuMode = true,
                itemId = "",
                server = "",
                mediaSourceId = "",
                resumePositionMs = 0L,
                disableSubtitles = true,
            ),
        )
    }
    // 通过蓝光导航进入的播放：隐藏小窗/投屏/锁屏，其余控件跟随点击显示。
    val bluraySessionActive = blurayMenuSession != null
    // 进入正片后自动收起遥控（菜单画面保持展开方便导航）。
    LaunchedEffect(request.blurayMenuMode) {
        blurayRemoteCollapsed = !request.blurayMenuMode
    }
    // 进入蓝光菜单时直接展开精简遥控，避免用户找不到方向键。
    LaunchedEffect(request.blurayMenuSessionId, isTelevision, request.blurayMenuMode) {
        ui.showBlurayRemote = !isTelevision && request.blurayMenuSessionId.isNotBlank()
        if (request.blurayMenuMode) ui.controlsVisible = false
    }
    // 蓝光正片续播提示：画面就绪后 15 秒内不操作则默认从头继续，不再打扰。
    LaunchedEffect(session.blurayResumePromptMs, session.videoReadyForControls) {
        if (session.blurayResumePromptMs == null || !session.videoReadyForControls) return@LaunchedEffect
        delay(15_000L)
        session.blurayResumePromptMs = null
    }
    // 蓝光正片切换音轨/字幕：mpv 重建音频链时画面会停住，用提示覆盖这段停滞，恢复推进后自动撤掉。
    val trackSwitchScope = rememberCoroutineScope()
    var trackSwitchJob by remember(request.blurayMenuSessionId) { mutableStateOf<Job?>(null) }

    // 顶层导航允许退出；播放中打开的弹出菜单先交给盘内处理。
    BackHandler(
        enabled = !ui.isLocked &&
            (request.blurayMenuMode || (blurayMenuShowing && blurayMenuSession != null)),
    ) {
        if (request.blurayMenuMode) {
            controller.closeVideoCleanly()
            return@BackHandler
        }
        val engine = blurayMenuSession?.engine ?: return@BackHandler
        engine.sendKey(BlurayKey.POPUP)
        ui.bumpInteraction()
        trackSwitchScope.launch {
            delay(500L)
            if (engine.menuVisible && engine.toggleTopMenuOverlay()) {
                ui.hudMessage = "已收起蓝光菜单"
                ui.bumpInteraction()
            }
        }
    }

    /**
     * 切换后跟随真实播放状态显示提示：
     * - 播放位置停滞 → 保持「正在切换…」；
     * - 位置连续两次正常推进 → 认为已恢复，撤掉提示；
     * - 最长 6 秒兜底，绝不把提示卡在屏幕上。
     */
    fun runBlurayTrackSwitch(label: String, shouldRun: Boolean = true, apply: () -> Unit) {
        if (!shouldRun || !request.isBlurayDisc || request.blurayMenuMode) {
            apply()
            return
        }
        apply()
        trackSwitchJob?.cancel()
        // 原本暂停：画面本来就不动，只给一次短提示，不干扰播放状态。
        if (!controller.activeIsPlaying()) {
            ui.trackSwitchNotice = label
            trackSwitchJob = trackSwitchScope.launch {
                delay(1_200L)
                if (ui.trackSwitchNotice == label) ui.trackSwitchNotice = null
            }
            return
        }
        trackSwitchJob = trackSwitchScope.launch {
            // 快速切换不弹提示，避免文字一闪而过。
            delay(250L)
            var lastPos = controller.activeCurrentPositionMs()
            var shown = false
            var advancing = 0
            val startedAt = System.currentTimeMillis()
            while (System.currentTimeMillis() - startedAt < 6_000L) {
                val pos = controller.activeCurrentPositionMs()
                if (pos > lastPos + 30L) {
                    advancing++
                    lastPos = pos
                    if (advancing >= 2) break
                } else {
                    advancing = 0
                    if (!shown) {
                        shown = true
                        ui.trackSwitchNotice = label
                    }
                }
                delay(200L)
            }
            ui.trackSwitchNotice = null
        }
    }

    // 盘内菜单切换音频时，按流序号映射到当前播放内核的音轨。
    /** 将蓝光菜单中的流序号映射到实际音轨。 */
    fun applyBdAudio(stream: Int, source: String) {
        val index = (stream - 1).coerceAtLeast(0)
        android.util.Log.i("BlurayMenu", "apply audio($source) stream=$stream index=$index")
        val tracks = session.mpvAudioTracks
        android.util.Log.i("BlurayMenu", "mpv audio tracks=${tracks.map { "${it.id}:${it.label}" }}")
        val track = tracks.getOrNull(index) ?: return
        android.util.Log.i("BlurayMenu", "mpv select aid=${track.id}")
        session.mpvEngineHolder?.selectAudioTrack(track.id)
        ui.tracksVersion++
    }

    /** 盘内字幕事件会被直接忽略（用户正看外挂字幕且没有回菜单改设置）时为 true。 */
    fun willSkipBdSubtitle(enabled: Boolean, stream: Int): Boolean {
        val off = !enabled || stream <= 0 || stream == 0xfff
        if (off || request.blurayMenuMode || session.selectedExternalSubKey == null) return false
        return blurayMenuSession?.engine?.hadUserInputWithin() != true
    }

    /** 将原盘菜单字幕选择映射到当前内核，保留用户的外挂字幕优先级。 */
    fun applyBdSubtitle(enabled: Boolean, stream: Int, source: String) {
        val off = !enabled || stream <= 0 || stream == 0xfff
        // 用户已在播放器里主动选了外挂字幕：正片期间不再让导航事件把 PG 字幕顶回来。
        if (!off && !request.blurayMenuMode && session.selectedExternalSubKey != null) {
            val userChangedInMenu = blurayMenuSession?.engine?.hadUserInputWithin() == true
            if (userChangedInMenu) {
                // 用户回到蓝光菜单改了字幕：以外挂为准切换回盘内字幕。
                session.selectedExternalSubKey = null
                session.activeDisableSubtitles = false
                ui.tracksVersion++
            } else {
                android.util.Log.i("BlurayMenu", "skip PG subtitle event: external subtitle active")
                return
            }
        }
        android.util.Log.i(
            "BlurayMenu",
            "apply subtitle($source) enabled=$enabled stream=$stream",
        )
        val mpv = session.mpvEngineHolder ?: return
        if (off) {
            mpv.disableSubtitles()
        } else {
            val tracks = session.mpvSubtitleTracks
            android.util.Log.i("BlurayMenu", "mpv subtitle tracks=${tracks.map { "${it.id}:${it.label}" }}")
            tracks.getOrNull(stream - 1)?.let {
                android.util.Log.i("BlurayMenu", "mpv select sid=${it.id}")
                mpv.selectSubtitleTrack(it.id)
            }
        }
        ui.tracksVersion++
    }

    // 菜单→正片会重建播放会话，监听必须随 request.url 重新订阅，否则会拿着已释放的旧引擎。
    LaunchedEffect(blurayMenuSession, request.url) {
        val engine = blurayMenuSession?.engine ?: return@LaunchedEffect
        engine.audioStream.collect { stream ->
            runBlurayTrackSwitch(
                label = "正在切换音轨…",
                // 轨道序号越界时 applyBdAudio 会直接返回，不暂停。
                shouldRun = (stream - 1).coerceAtLeast(0) < session.mpvAudioTracks.size,
            ) { applyBdAudio(stream, "event") }
        }
    }
    LaunchedEffect(blurayMenuSession, request.url) {
        val engine = blurayMenuSession?.engine ?: return@LaunchedEffect
        engine.subtitleState.collect { (enabled, stream) ->
            runBlurayTrackSwitch(
                label = "正在切换字幕…",
                shouldRun = !willSkipBdSubtitle(enabled, stream),
            ) { applyBdSubtitle(enabled, stream, "event") }
        }
    }
    // 进入正片（或新起播）后，把菜单里设定好的音频/字幕重新应用一次。
    LaunchedEffect(request.url, session.videoReadyForControls) {
        if (!session.videoReadyForControls) return@LaunchedEffect
        val engine = blurayMenuSession?.engine ?: return@LaunchedEffect
        var waited = 0
        while (waited < 1_500 &&
            session.mpvAudioTracks.isEmpty() && session.mpvSubtitleTracks.isEmpty()
        ) {
            delay(300L)
            waited += 300
        }
        engine.lastAudioStream?.let { applyBdAudio(it, "restore") }
        engine.lastSubtitle?.let { (enabled, stream) -> applyBdSubtitle(enabled, stream, "restore") }
        engine.markAvApplied()
    }
    // 蓝光正片开始播放时先收起遥控，从顶部下滑即可拉出。
    val isVideoLoading = !session.videoReadyForControls && !session.playbackLoadFailed
    val audioManager = remember { controller.context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager }
    var dragSeekDeltaMs by remember(controller) { mutableLongStateOf(0L) }
    var remotePreviewMs by remember(session) { mutableLongStateOf(-1L) }
    LaunchedEffect(remotePreviewMs) {
        if (remotePreviewMs >= 0) {
            delay(1100)
            remotePreviewMs = -1L
        }
    }
    val remoteKeys = remember(ui) { RemotePlaybackKeys() }
    val videoFocus = remember { FocusRequester() }
    val playFocus = remember { FocusRequester() }
    val unlockFocus = remember { FocusRequester() }
    val queuePillFocus = remember { FocusRequester() }
    val subtitlePillFocus = remember { FocusRequester() }
    val audioPillFocus = remember { FocusRequester() }
    val morePillFocus = remember { FocusRequester() }
    var lastTvActionSlot by remember { mutableStateOf<TvPlayerActionSlot?>(null) }

    val skipStore = remember(controller.context) { SeriesSkipPreferencesStore(controller.context) }
    val seriesSkipKey = remember(
        request.server, request.seriesName, request.title, request.seasonNumber,
        request.episodeNumber, request.queue.size, request.isAudio, request.isSupplementalDiscTitle,
    ) { seriesSkipStorageKey(request) }
    var skipSettingsVersion by remember { mutableIntStateOf(0) }
    val seriesSkipSettings = remember(seriesSkipKey, skipSettingsVersion) { skipStore.load(seriesSkipKey) }
    var dismissedSkipKind by remember(request.url, session) { mutableStateOf<PlaybackSkipKind?>(null) }
    var autoSkippedIntro by remember(request.url, session) { mutableStateOf(false) }
    var autoSkippedOutro by remember(request.url, session) { mutableStateOf(false) }

    fun updateSeriesSkipSettings(transform: (SeriesSkipSettings) -> SeriesSkipSettings) {
        val key = seriesSkipKey ?: return
        val next = transform(skipStore.load(key))
        skipStore.save(key, next)
        dismissedSkipKind = null
        skipSettingsVersion++
    }

    fun performSkip(skip: PlaybackSkip, auto: Boolean) {
        if (skip.advanceToNextEpisode && controller.hasNextVideoEpisode) {
            session.autoAdvancedTriggered = true
            ui.hudMessage = if (auto) "已自动跳过片尾，切换下一集" else "正在切换下一集"
            controller.switchVideoEpisode(request.queueIndex + 1)
        } else {
            controller.activeSeekTo(skip.endMs)
            ui.hudMessage = if (auto) "已自动${skip.label}" else "已${skip.label}"
        }
        ui.bumpInteraction()
    }

    LaunchedEffect(controller.ownsPlayer, request.itemId, request.server, request.isAudio, request.partGroupId) {
        val repo = controller.repository
        if (!controller.ownsPlayer || request.isAudio || request.partGroupId != null ||
            !request.isSessionBound || repo == null ||
            request.itemId.isBlank() || request.server.isBlank()
        ) {
            session.availableMediaSources = emptyList()
            return@LaunchedEffect
        }
        val sources = runCatching {
            repo.fetchMediaServerItemDetail(request.itemId, request.server, enrichMetadata = false)?.mediaSources
        }.getOrNull().orEmpty().filter { it.id.isNotBlank() }
        session.availableMediaSources = sources
    }

    // 与 2.3.0 对齐：仅在片尾最后 15 秒触发下一集卡片，避免常规剧集提前数分钟屏蔽「跳过片尾 · 下一集」。
    val showUpNextCard = !ui.isInPipMode &&
        controller.hasNextVideoEpisode &&
        controller.nextVideoEpisode != null &&
        !session.upNextCancelled &&
        shouldShowVideoUpNext(session.positionMs, session.durationMs)

    val activeSkip = remember(
        request.navigationChapters, session.positionMs, session.durationMs,
        controller.hasNextVideoEpisode, seriesSkipSettings, isTelevision,
        ui.isInPipMode, isVideoLoading, ui.isLocked, blurayMenuShowing,
        ui.anySheetOpen, session.playbackLoadFailed,
    ) {
        if (ui.isInPipMode || isVideoLoading || ui.isLocked || blurayMenuShowing ||
            ui.anySheetOpen || session.playbackLoadFailed || session.durationMs <= 10_000L
        ) {
            null
        } else {
            resolvePlaybackSkip(
                chapters = request.navigationChapters,
                positionMs = session.positionMs,
                durationMs = session.durationMs,
                hasNextEpisode = isTelevision && controller.hasNextVideoEpisode,
                custom = if (isTelevision) seriesSkipSettings else SeriesSkipSettings(),
            )
        }
    }

    val previewMsForOverlay = when {
        ui.draggingProgress >= 0f -> {
            val timeline = MultipartPlaybackTimeline.from(request, session.durationMs)
            (ui.draggingProgress * (timeline?.durationMs ?: session.durationMs)).toLong() - (timeline?.offsetMs ?: 0L)
        }
        dragSeekDeltaMs != 0L -> (session.positionMs + dragSeekDeltaMs).coerceIn(0L, session.durationMs)
        else -> remotePreviewMs
    }
    // 移动端保留原有控制栏显示边界，TV 端支持隐藏控制栏时全屏浮现一键跳过胶囊。
    val showSkipButton = activeSkip != null &&
        activeSkip.kind != dismissedSkipKind &&
        !showUpNextCard &&
        (isTelevision || ui.controlsVisible) &&
        previewMsForOverlay !in 0..session.durationMs

    val topPromptFocus = remember { FocusRequester() }
    val skipButtonFocus = remember { FocusRequester() }
    val upNextPlayFocus = remember { FocusRequester() }

    LaunchedEffect(isTelevision, activeSkip, seriesSkipSettings, autoSkippedIntro, autoSkippedOutro, ui.draggingProgress, remotePreviewMs) {
        if (!isTelevision || ui.draggingProgress >= 0f || remotePreviewMs >= 0L) return@LaunchedEffect
        val skip = activeSkip ?: return@LaunchedEffect
        if (skip.kind == PlaybackSkipKind.Intro && seriesSkipSettings.autoSkipIntro && !autoSkippedIntro) {
            autoSkippedIntro = true
            performSkip(skip, auto = true)
        } else if (skip.kind == PlaybackSkipKind.Outro && seriesSkipSettings.autoSkipOutro && !autoSkippedOutro) {
            autoSkippedOutro = true
            performSkip(skip, auto = true)
        }
    }

    BackHandler(enabled = isTelevision && showSkipButton && !ui.controlsVisible && !ui.anySheetOpen && !ui.isLocked) {
        dismissedSkipKind = activeSkip?.kind
    }

    LaunchedEffect(session.playbackLoadFailed) {
        if (session.playbackLoadFailed) {
            ui.controlsVisible = true
            ui.bumpInteraction()
        }
    }

    LaunchedEffect(ui.controlsVisible) {
        if (!ui.controlsVisible) lastTvActionSlot = null
    }

    LaunchedEffect(isTelevision, ui.controlsVisible, ui.anySheetOpen, ui.isLocked, ui.isInPipMode, isVideoLoading, blurayMenuShowing, session) {
        if (!isTelevision || ui.isInPipMode || ui.anySheetOpen) return@LaunchedEffect
        // 等控件挂载/移除后再定向归还焦点；关闭抽屉时精准回到触发该抽屉的右下角按钮。
        androidx.compose.runtime.withFrameNanos { }
        val target = when {
            blurayMenuShowing || !ui.controlsVisible || isVideoLoading -> videoFocus
            ui.isLocked -> unlockFocus
            else -> when (lastTvActionSlot) {
                TvPlayerActionSlot.Queue -> queuePillFocus
                TvPlayerActionSlot.Subtitle -> subtitlePillFocus
                TvPlayerActionSlot.Audio -> audioPillFocus
                TvPlayerActionSlot.More -> morePillFocus
                null -> playFocus
            }
        }
        if (runCatching { target.requestFocus() }.isFailure) {
            androidx.compose.runtime.withFrameNanos { }
            if (runCatching { target.requestFocus() }.isFailure && target !== playFocus) {
                runCatching { playFocus.requestFocus() }
            }
        }
    }

    val remoteModifier = if (isTelevision) Modifier.onPreviewKeyEvent { keyEvent ->
        val event = keyEvent.nativeKeyEvent
        val result = remoteKeys.handle(
            RemotePlaybackKeyEvent(event.keyCode, event.action, event.repeatCount, event.downTime,
                event.deviceId, event.isCanceled),
            RemotePlaybackKeyContext(
                isTelevision = true,
                controlsVisible = ui.controlsVisible,
                menuOpen = ui.anySheetOpen,
                isLocked = ui.isLocked,
                inPictureInPicture = ui.isInPipMode,
                isPlaying = controller.activeIsPlaying(),
                positionMs = controller.activeCurrentPositionMs(),
                durationMs = controller.activeDurationMs(),
                canSeek = true,
                discMenuVisible = blurayMenuShowing,
                discNavigation = bluraySessionActive,
                skipPromptVisible = showSkipButton,
            ),
        )
        if (result.interaction) ui.bumpInteraction()
        when (val action = result.action) {
            is RemotePlaybackAction.DiscKey -> blurayMenuSession?.engine?.sendKey(action.key)
            RemotePlaybackAction.ShowControls -> ui.controlsVisible = true
            RemotePlaybackAction.Play -> controller.activePlay()
            RemotePlaybackAction.Pause -> controller.activePause()
            RemotePlaybackAction.SkipSegment -> activeSkip?.let { performSkip(it, auto = false) }
            is RemotePlaybackAction.SeekTo -> {
                remotePreviewMs = action.positionMs
                controller.activeSeekTo(action.positionMs)
                ui.hudMessage = "跳转至 ${formatDurationMs(action.positionMs)}"
            }
            null -> Unit
        }
        result.consumed
    }.focusGroup() else Modifier

    val prefetchedSnapshot = session.prefetchedSubtitles.toMap()
    // 播放器内临时添加的本地字幕，参与轨道列表与 MPV 注入。
    val localSubsSnapshot = session.localSubtitles.values.toList()
    val subtitleChoices = remember(
        ui.tracksVersion,
        session.mpvEngineHolder,
        session.mpvSubtitleTracks,
        request.subtitles,
        localSubsSnapshot,
        prefetchedSnapshot,
        session.selectedExternalSubKey,
        session.loadingExternalSubKey,
        session.failedExternalSubKey,
        session.activeDisableSubtitles,
        request.subtitleTrackLabels,
        bluraySessionActive,
    ) {
        resolveSubtitleChoices(
            mpvEngine = session.mpvEngineHolder,
            mpvSubtitleTracks = session.mpvSubtitleTracks,
            externalSubtitles = request.subtitles + localSubsSnapshot,
            prefetchedSubtitles = prefetchedSnapshot,
            selectedExternalSubKey = session.selectedExternalSubKey,
            loadingExternalSubKey = session.loadingExternalSubKey,
            failedExternalSubKey = session.failedExternalSubKey,
            disableSubtitles = session.activeDisableSubtitles,
            embeddedLabels = request.subtitleTrackLabels,
            blurayOnlyCurrent = request.preferDiscSubtitle && bluraySessionActive,
        )
    }
    val audioChoices = remember(
        ui.tracksVersion,
        session.mpvAudioTracks,
        request.audioTrackLabels,
        bluraySessionActive,
    ) {
        resolveAudioChoices(
            session.mpvAudioTracks,
            request.audioTrackLabels,
            blurayOnlySelected = request.preferDiscSubtitle && bluraySessionActive,
        )
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .then(remoteModifier)
            // 换集时控制器和会话一起更换，两层手势必须停止使用上一集的闭包。
            .pointerInput(controller, ui.isLocked, controller.speedIndex, ui.anySheetOpen) {
                // 抽屉打开时手势全部让给弹层，避免穿透触发音量/亮度/快进等播放器手势。
                if (ui.anySheetOpen) return@pointerInput
                detectTapGestures(
                    onPress = {
                        try {
                            tryAwaitRelease()
                        } finally {
                            if (ui.isLongPressBoost) {
                                ui.isLongPressBoost = false
                                controller.activeSetSpeed(controller.currentSelectedSpeed)
                            }
                        }
                    },
                    onLongPress = {
                        if (!ui.isLocked) {
                            ui.isLongPressBoost = true
                            hostView.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                            controller.activeSetSpeed(2.0f)
                        }
                    },
                    onTap = {
                        ui.controlsVisible = !ui.controlsVisible
                        if (ui.controlsVisible) ui.bumpInteraction()
                    },
                    onDoubleTap = { offset ->
                        if (!ui.isLocked) {
                            val w = size.width.toFloat().coerceAtLeast(1f)
                            when {
                                offset.x < w * 0.30f -> {
                                    controller.activeSeekTo((controller.activeCurrentPositionMs() - 10_000L).coerceAtLeast(0L))
                                    ui.hudMessage = "快退 10 秒"
                                }
                                offset.x > w * 0.70f -> {
                                    controller.activeSeekTo((controller.activeCurrentPositionMs() + 10_000L).coerceAtMost(session.durationMs))
                                    ui.hudMessage = "快进 10 秒"
                                }
                                else -> {
                                    if (controller.activeIsPlaying()) {
                                        controller.activePause()
                                        ui.hudMessage = "已暂停"
                                    } else {
                                        controller.activePlay()
                                        ui.hudMessage = "继续播放"
                                    }
                                }
                            }
                            ui.bumpInteraction()
                        }
                    },
                )
            }
            .then(
                if (!ui.isLocked && !ui.anySheetOpen) {
                    Modifier.pointerInput(controller) {
                        var startX = 0f
                        var mode = 0
                        detectDragGestures(
                            onDragStart = { offset ->
                                startX = offset.x
                                mode = 0
                                dragSeekDeltaMs = 0L
                            },
                            onDragEnd = {
                                if (mode == 3 && dragSeekDeltaMs != 0L) {
                                    val target = (controller.activeCurrentPositionMs() + dragSeekDeltaMs).coerceIn(0L, session.durationMs)
                                    controller.activeSeekTo(target)
                                }
                                dragSeekDeltaMs = 0L
                                mode = 0
                                ui.bumpInteraction()
                            },
                            onDragCancel = {
                                dragSeekDeltaMs = 0L
                                mode = 0
                            },
                        ) { change, dragAmount ->
                            change.consume()
                            if (mode == 0) {
                                mode = if (abs(dragAmount.x) > abs(dragAmount.y) * 1.2f) {
                                    3
                                } else if (startX < size.width / 2f) {
                                    1
                                } else {
                                    2
                                }
                            }
                            when (mode) {
                                1 -> {
                                    if (activity != null) {
                                        val lp = activity.window.attributes
                                        val cur = if (lp.screenBrightness < 0f) 0.5f else lp.screenBrightness
                                        val next = (cur - dragAmount.y / size.height.coerceAtLeast(1) * 1.4f).coerceIn(0.05f, 1.0f)
                                        lp.screenBrightness = next
                                        activity.window.attributes = lp
                                        ui.hudMessage = "亮度 ${(next * 100).toInt()}%"
                                    }
                                }
                                2 -> {
                                    if (audioManager != null) {
                                        val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                                        val curVol = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                                        val delta = if (dragAmount.y < -12f) 1 else if (dragAmount.y > 12f) -1 else 0
                                        if (delta != 0) {
                                            val next = (curVol + delta).coerceIn(0, maxVol)
                                            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, next, 0)
                                            ui.hudMessage = "音量 ${(next * 100 / maxVol)}%"
                                        }
                                    }
                                }
                                3 -> {
                                    dragSeekDeltaMs += (dragAmount.x * 120f).toLong()
                                    val preview = (session.positionMs + dragSeekDeltaMs).coerceIn(0L, session.durationMs)
                                    val sign = if (dragSeekDeltaMs >= 0) "+" else "-"
                                    ui.hudMessage = "${formatDurationMs(preview)} (${sign}${abs(dragSeekDeltaMs) / 1000}s)"
                                }
                            }
                        }
                    }
                } else {
                    Modifier
                },
            ),
    ) {
        // 独立的画面焦点落点只在隐藏/加载时可聚焦；可见控件始终使用各自的节点。
        Box(Modifier.fillMaxSize().then(if (isTelevision) Modifier
            .focusRequester(videoFocus)
            .focusProperties { canFocus = (blurayMenuShowing || !ui.controlsVisible || isVideoLoading) && !ui.anySheetOpen && !ui.isInPipMode }
            .focusable() else Modifier))
        VideoSurfaceCanvas(controller = controller)

        // 蓝光菜单 IG/PG 层叠加在播放器解码的视频之上：菜单画面来自磁盘，正片播放时菜单浮在正片上。
        if (blurayMenuSession != null && blurayMenuShowing) {
            BlurayMenuVideoOverlay(blurayMenuSession, ui.resizeModeIndex)
        }

        if (request.danmakuEnabled && !ui.isInPipMode) {
            AndroidView(
                factory = { ctx ->
                    DanmakuOverlayView(ctx).apply {
                        applyPreferences(danmakuPrefs)
                        ui.danmakuOverlayRef = this
                    }
                },
                update = { view ->
                    if (ui.danmakuOverlayRef !== view) {
                        ui.danmakuOverlayRef = view
                    }
                    view.applyPreferences(danmakuPrefs)
                },
                modifier = Modifier.fillMaxSize(),
            )
        }

        val safePlayerInsets = WindowInsets.systemBars.union(WindowInsets.displayCutout)

        if (!ui.isInPipMode && !isVideoLoading) {
            if (request.chapters.isNotEmpty() && !ui.isLocked && !blurayMenuShowing && !ui.anySheetOpen &&
                previewMsForOverlay in 0..session.durationMs
            ) {
                request.chapters.lastOrNull { it.startMs in 0..previewMsForOverlay }?.let { chapter ->
                    VideoChapterPreview(chapter, previewMsForOverlay, Modifier.align(Alignment.Center))
                }
            }
            val skipCandidate = if (showSkipButton) activeSkip else null
            if (skipCandidate != null) {
                val skipBottomPadding = when {
                    isTelevision && ui.controlsVisible -> 124.dp
                    isTelevision -> 32.dp
                    ui.controlsVisible && isLandscape -> 88.dp
                    ui.controlsVisible -> 132.dp
                    else -> 28.dp
                }
                val fullscreenTvReady = isTelevision && !ui.controlsVisible
                Surface(
                    onClick = { performSkip(skipCandidate, auto = false) },
                    shape = CircleShape,
                    color = if (fullscreenTvReady) Color(0xD91A1D28) else Color.Black.copy(alpha = 0.76f),
                    border = BorderStroke(
                        width = if (fullscreenTvReady) 2.dp else 1.dp,
                        color = if (fullscreenTvReady) Color.White else Color.White.copy(alpha = 0.28f),
                    ),
                    shadowElevation = if (fullscreenTvReady) 14.dp else 6.dp,
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Bottom + WindowInsetsSides.End))
                        .padding(end = 22.dp, bottom = skipBottomPadding)
                        .focusRequester(skipButtonFocus)
                        .then(
                            if (isTelevision) {
                                val hasTvQueueForSkip = request.canAdvanceEpisodes && session.videoQueue.size > 1
                                val bottomCapsuleTarget = when {
                                    request.blurayMenuMode || bluraySessionActive -> morePillFocus
                                    hasTvQueueForSkip -> queuePillFocus
                                    else -> subtitlePillFocus
                                }
                                Modifier.focusProperties {
                                    up = playFocus
                                    down = bottomCapsuleTarget
                                    left = playFocus
                                    right = FocusRequester.Cancel
                                }
                            } else {
                                Modifier
                            },
                        )
                        .remoteFocusHighlight(CircleShape),
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 9.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.SkipNext,
                            contentDescription = null,
                            tint = Color.White,
                            modifier = Modifier.size(18.dp),
                        )
                        Text(
                            text = skipCandidate.label,
                            color = Color.White,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        if (fullscreenTvReady) {
                            Text(
                                text = "按确认键",
                                color = Color.White.copy(alpha = 0.72f),
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.Medium,
                            )
                        }
                    }
                }
            }
            if (ui.isLongPressBoost) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                        .padding(top = if (compactVideoHeight) 48.dp else 62.dp)
                        .clip(CircleShape)
                        .background(colors.accent.copy(alpha = 0.92f))
                        .padding(horizontal = 18.dp, vertical = 7.dp),
                ) {
                    Text("2.0x 倍速播放中", color = colors.primaryButtonFg, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                }
            } else if (ui.trackSwitchNotice != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                        .padding(top = if (compactVideoHeight) 52.dp else 66.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.78f))
                        .padding(horizontal = 16.dp, vertical = 7.dp),
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(13.dp),
                            strokeWidth = 1.6.dp,
                            color = Color.White.copy(alpha = 0.9f),
                        )
                        Text(
                            ui.trackSwitchNotice.orEmpty(),
                            color = Color.White,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            } else if (session.playbackLoadFailed) {
                val isBlurayDir = (request.fileSize ?: -1L) == 0L && (
                    request.fileName.orEmpty().contains("Blu-ray", ignoreCase = true) ||
                        request.fileName.orEmpty().contains("BDMV", ignoreCase = true)
                    )
                val failHint = if (isBlurayDir) {
                    "无法直接播放蓝光文件夹（BDMV），请返回切换其他版本"
                } else {
                    "无法加载当前媒体流，请检查网络或按确定键重试"
                }
                Box(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                        .padding(top = if (compactVideoHeight) 56.dp else 72.dp, start = 24.dp, end = 24.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color(0xD93B1218))
                        .border(1.dp, Color(0x99FF6B7A), RoundedCornerShape(14.dp))
                        .padding(horizontal = 20.dp, vertical = 10.dp),
                ) {
                    Text(failHint, color = Color(0xFFFFD6DA), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
            } else if (ui.hudMessage != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                        .padding(top = if (compactVideoHeight) 52.dp else 66.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.72f))
                        .padding(horizontal = 16.dp, vertical = 7.dp),
                ) {
                    Text(ui.hudMessage.orEmpty(), color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
            } else if (session.loadingExternalSubKey != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                        .padding(top = if (compactVideoHeight) 52.dp else 66.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.74f))
                        .padding(horizontal = 16.dp, vertical = 7.dp),
                ) {
                    Text("正在加载外挂字幕…", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
            } else if (request.blurayMainFeature && session.blurayResumePromptMs != null) {
                BlurayResumePrompt(
                    savedMs = session.blurayResumePromptMs,
                    onContinue = {
                        val target = session.blurayResumePromptMs ?: 0L
                        session.blurayResumePromptMs = null
                        controller.activeSeekTo(target)
                        ui.hudMessage = "已从 ${formatDurationMs(target)} 继续播放"
                        ui.bumpInteraction()
                    },
                    onDismiss = { session.blurayResumePromptMs = null },
                    actionFocusRequester = topPromptFocus,
                    downFocusRequester = playFocus,
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                        .padding(top = if (compactVideoHeight) 52.dp else 66.dp),
                )
            } else if (session.resumeBannerPositionMs != null) {
                ResumeFromHistoryBanner(
                    savedMs = session.resumeBannerPositionMs,
                    onRestartFromZero = {
                        controller.activeSeekTo(0L)
                        controller.localHistoryStore.clearResumePosition(controller.instanceUrl, request.server, request.localResumeId)
                        session.resumeBannerPositionMs = null
                        ui.hudMessage = "已从头开始播放"
                    },
                    onDismiss = { session.resumeBannerPositionMs = null },
                    actionFocusRequester = topPromptFocus,
                    downFocusRequester = playFocus,
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                        .padding(top = if (compactVideoHeight) 52.dp else 66.dp),
                )
            }
        }

        if (!isTelevision && !ui.isInPipMode && ui.controlsVisible && !isVideoLoading && !bluraySessionActive) {
            VideoIconButton(
                icon = if (ui.isLocked) Icons.Rounded.Lock else Icons.Rounded.LockOpen,
                label = if (ui.isLocked) "解锁屏幕" else "锁定屏幕",
                onClick = {
                    val nextLocked = !ui.isLocked
                    ui.isLocked = nextLocked
                    ui.bumpInteraction()
                    if (nextLocked) {
                        ui.preLockOrientation = activity?.requestedOrientation ?: ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                        activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LOCKED
                    } else {
                        activity?.requestedOrientation = ui.preLockOrientation
                    }
                },
                modifier = Modifier.align(Alignment.BottomStart)
                    .then(if (isTelevision) Modifier.focusRequester(unlockFocus) else Modifier)
                    .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal))
                    .padding(start = 20.dp, bottom = 10.dp),
            )
        }

        if (!ui.isInPipMode && !ui.isLocked && (ui.controlsVisible || isVideoLoading)) {
            VideoTopBarOverlay(
                controller = controller,
                activity = activity,
                isLandscape = isLandscape,
                compactVideoHeight = compactVideoHeight,
                safePlayerInsets = safePlayerInsets,
                danmakuPrefs = danmakuPrefs,
                isLoading = isVideoLoading,
                menuOverlayVisible = bluraySessionActive,
                modifier = Modifier.align(Alignment.TopCenter),
            )
        }

        // 任意抽屉/底部选集栏展开时隐藏底层 TV 控制按钮与时间轴，彻底杜绝右侧半透明抽屉透底重影。
        val hideTvTransportForSheet = isTelevision && ui.anySheetOpen
        val hasTopPromptBanner = !ui.isInPipMode &&
            !ui.isLongPressBoost &&
            ui.trackSwitchNotice == null &&
            !session.playbackLoadFailed &&
            ui.hudMessage == null &&
            session.loadingExternalSubKey == null &&
            ((request.blurayMainFeature && session.blurayResumePromptMs != null) || session.resumeBannerPositionMs != null)
        if (!ui.isInPipMode && ui.controlsVisible && !ui.isLocked && !isVideoLoading && !blurayMenuShowing && !hideTvTransportForSheet) {
            val hasTvQueue = request.canAdvanceEpisodes && session.videoQueue.size > 1
            val firstTvActionFocus = when {
                request.blurayMenuMode || bluraySessionActive -> morePillFocus
                hasTvQueue -> queuePillFocus
                else -> subtitlePillFocus
            }
            val playUpTarget = when {
                hasTopPromptBanner -> topPromptFocus
                showUpNextCard -> upNextPlayFocus
                showSkipButton -> skipButtonFocus
                else -> FocusRequester.Cancel
            }
            val bottomCapsulesUpTarget = when {
                showUpNextCard -> upNextPlayFocus
                showSkipButton -> skipButtonFocus
                else -> playFocus
            }
            VideoCenterTransportOverlay(
                controller = controller,
                compactVideoHeight = compactVideoHeight,
                playModifier = if (isTelevision) {
                    Modifier
                        .focusRequester(playFocus)
                        .focusProperties {
                            up = playUpTarget
                            down = firstTvActionFocus
                        }
                        .onPreviewKeyEvent { keyEvent ->
                            // 控制栏展开且焦点在播放键时，按遥控器左右键同样支持 ±10 秒即时快进/快退，不形成焦点死循环。
                            val isLeft = keyEvent.key == Key.DirectionLeft
                            val isRight = keyEvent.key == Key.DirectionRight
                            if (!isLeft && !isRight) return@onPreviewKeyEvent false
                            if (keyEvent.type == KeyEventType.KeyDown) {
                                val dur = controller.activeDurationMs()
                                if (dur > 0L) {
                                    val delta = if (isLeft) -10_000L else 10_000L
                                    val target = (controller.activeCurrentPositionMs() + delta).coerceIn(0L, dur)
                                    controller.activeSeekTo(target)
                                    val label = if (isLeft) "快退 10 秒" else "快进 10 秒"
                                    ui.hudMessage = "$label · ${formatDurationMs(target)}"
                                }
                                ui.bumpInteraction()
                            }
                            true
                        }
                } else {
                    Modifier
                },
                modifier = Modifier.align(Alignment.Center),
            )

            VideoBottomControlsOverlay(
                controller = controller,
                danmakuPrefs = danmakuPrefs,
                subtitleChoices = subtitleChoices,
                compactVideoHeight = compactVideoHeight,
                safePlayerInsets = safePlayerInsets,
                showRotation = !isTelevision && !bluraySessionActive,
                menuOverlayVisible = bluraySessionActive,
                queuePillFocus = queuePillFocus,
                subtitlePillFocus = subtitlePillFocus,
                audioPillFocus = audioPillFocus,
                morePillFocus = morePillFocus,
                upFocusTarget = bottomCapsulesUpTarget,
                onSelectTvAction = { slot -> lastTvActionSlot = slot },
                modifier = Modifier.align(Alignment.BottomCenter),
            )
        }

        if (!ui.isInPipMode && isVideoLoading) {
            PlayerLoadingOverlay(
                artworkUrl = request.artworkUrl,
                modifier = Modifier.fillMaxSize(),
            )
        }

        val hasTvQueueForUpNext = request.canAdvanceEpisodes && session.videoQueue.size > 1
        val upNextDownTarget = when {
            request.blurayMenuMode || bluraySessionActive -> morePillFocus
            hasTvQueueForUpNext -> queuePillFocus
            else -> subtitlePillFocus
        }
        VideoUpNextCardOverlay(
            visible = showUpNextCard,
            nextEpisode = controller.nextVideoEpisode,
            controlsVisible = ui.controlsVisible,
            compactVideoHeight = compactVideoHeight,
            safePlayerInsets = safePlayerInsets,
            primaryFocusRequester = upNextPlayFocus,
            upFocusTarget = playFocus,
            downFocusTarget = upNextDownTarget,
            onPlayNextNow = {
                session.autoAdvancedTriggered = true
                controller.switchVideoEpisode(request.queueIndex + 1)
            },
            onCancelUpNext = { session.upNextCancelled = true },
            modifier = Modifier.align(Alignment.BottomEnd),
        )

        val routeSummary = if (request.server.isNotBlank()) formatPlaybackRouteSummary(session.currentRouteKind) else null
        fun dismissMoreChildSheet(clearFlag: () -> Unit) {
            clearFlag()
            if (isTelevision && ui.returnToMoreOnSheetBack) {
                ui.returnToMoreOnSheetBack = false
                ui.moreDrawerPage = TvMoreDrawerPage.Root
                ui.showTopMoreMenu = true
            }
            ui.bumpInteraction()
        }
        VideoChapterRightDrawer(
            visible = ui.showChapterSheet,
            chapters = request.navigationChapters,
            positionMs = session.positionMs,
            durationMs = session.durationMs,
            safePlayerInsets = safePlayerInsets,
            onSelectChapter = { chapter ->
                ui.showChapterSheet = false
                ui.returnToMoreOnSheetBack = false
                ui.moreReturnFocusKey = null
                controller.activeSeekTo(chapter.startMs)
                ui.hudMessage = chapter.title.ifBlank { formatDurationMs(chapter.startMs) }
                ui.bumpInteraction()
            },
            onDismiss = { dismissMoreChildSheet { ui.showChapterSheet = false } },
        )
        val queueRequest = if (session.videoQueue === request.queue) request else request.copy(queue = session.videoQueue)
        if (isTelevision) {
            VideoTvBottomEpisodeShelf(
                visible = ui.showQueueSheet,
                request = queueRequest,
                positionMs = session.positionMs,
                durationMs = session.durationMs,
                safePlayerInsets = safePlayerInsets,
                onSelectEpisode = { idx ->
                    ui.showQueueSheet = false
                    if (idx != request.queueIndex) controller.switchVideoEpisode(idx)
                },
                onDismiss = {
                    ui.showQueueSheet = false
                    ui.bumpInteraction()
                },
            )
        } else {
            VideoQueueRightDrawer(
                visible = ui.showQueueSheet,
                request = queueRequest,
                safePlayerInsets = safePlayerInsets,
                onSelectEpisode = { idx ->
                    ui.showQueueSheet = false
                    if (idx != request.queueIndex) controller.switchVideoEpisode(idx)
                },
                onDismiss = { ui.showQueueSheet = false },
            )
        }
        // 播放器内手动添加字幕：系统文件选择器选完后复制到缓存并挂载。
        // 选择期间自动暂停，选完（或取消返回）后恢复播放。
        var resumeAfterSubtitlePick by remember { mutableStateOf(false) }
        val subtitlePickerLauncher = rememberLauncherForActivityResult(
            ActivityResultContracts.OpenDocument(),
        ) { pickedUri ->
            controller.addLocalSubtitleFromUri(pickedUri, resumeAfterPick = resumeAfterSubtitlePick)
            resumeAfterSubtitlePick = false
        }
        // 当前字幕类型：位图（PGS / VobSub）不能调字号，ASS 缩放会伴随定位微调。
        val selectedSubtitleChoice = subtitleChoices.firstOrNull { it.selected }
        val selectedSubtitleCodec = session.mpvSubtitleTracks.firstOrNull { it.isSelected }?.codec.orEmpty()
        val selectedExternalSubUrl = selectedSubtitleChoice?.externalSub?.url?.lowercase().orEmpty()
        val selectedPrefetchedSub = selectedSubtitleChoice?.externalSub?.let {
            session.prefetchedSubtitles[SubtitlePrefetcher.subtitleKey(it)]
        }
        val bitmapSubtitle = selectedSubtitleCodec.contains("pgs", ignoreCase = true) ||
            selectedSubtitleCodec.contains("vobsub", ignoreCase = true) ||
            selectedSubtitleCodec.contains("dvd_subtitle", ignoreCase = true) ||
            selectedSubtitleCodec.contains("dvb_subtitle", ignoreCase = true) ||
            selectedSubtitleCodec.contains("dvbsubs", ignoreCase = true) ||
            selectedSubtitleCodec.contains("xsub", ignoreCase = true) ||
            selectedPrefetchedSub?.format?.isBitmap == true ||
            selectedExternalSubUrl.endsWith(".sup") ||
            selectedExternalSubUrl.endsWith(".sub")
        val assSubtitle = selectedSubtitleCodec.contains("ass", ignoreCase = true) ||
            selectedSubtitleCodec.contains("ssa", ignoreCase = true) ||
            selectedPrefetchedSub?.isAssOrSsa == true ||
            selectedExternalSubUrl.endsWith(".ass") ||
            selectedExternalSubUrl.endsWith(".ssa")
        VideoSubtitleRightDrawer(
            visible = ui.showSubtitleSheet,
            showSettings = ui.showSubtitleSettings,
            onShowSettingsChange = { ui.showSubtitleSettings = it },
            choices = subtitleChoices,
            safePlayerInsets = safePlayerInsets,
            hint = if (request.preferDiscSubtitle && bluraySessionActive) {
                "内嵌字幕请在蓝光菜单中切换；外挂字幕可直接选择"
            } else {
                null
            },
            subtitleScale = controller.playbackPrefs.subtitleScale,
            subtitleDelaySeconds = session.subtitleDelaySeconds,
            supportsSubtitleDelay = session.mpvEngineHolder?.supportsSubtitleDelay != false,
            bitmapSubtitle = bitmapSubtitle,
            assSubtitle = assSubtitle,
            onScaleChange = { controller.setSubtitleScale(it) },
            onDelayChange = { controller.setSubtitleDelay(it) },
            onReset = { controller.resetSubtitleAdjustments() },
            onSelectChoice = { choice ->
                val blockDiscSwitch = request.preferDiscSubtitle && bluraySessionActive &&
                    (choice.isEmbedded || choice.externalSub == null)
                if (blockDiscSwitch) {
                    ui.hudMessage = "内嵌字幕请打开蓝光菜单切换"
                    ui.bumpInteraction()
                } else {
                    controller.selectSubtitleChoice(choice)
                }
            },
            onAddSubtitle = {
                resumeAfterSubtitlePick = controller.activeIsPlaying()
                if (resumeAfterSubtitlePick) controller.activePause()
                // 系统选择器按 MIME 过滤会漏掉 .ass/.sup 等无标准 MIME 的字幕，
                // 这里放开类型，选中后再按扩展名二次校验。
                subtitlePickerLauncher.launch(arrayOf("*/*"))
            },
            onDismiss = {
                ui.showSubtitleSheet = false
                ui.showSubtitleSettings = false
                ui.bumpInteraction()
            },
        )
        VideoAudioTrackRightDrawer(
            visible = ui.showAudioTrackSheet,
            choices = audioChoices,
            safePlayerInsets = safePlayerInsets,
            hint = if (request.preferDiscSubtitle && bluraySessionActive) {
                "当前为蓝光导航选中的音轨；切换音轨请打开蓝光菜单"
            } else {
                null
            },
            onSelectChoice = { controller.selectAudioChoice(it) },
            onDismiss = { ui.showAudioTrackSheet = false },
        )
        VideoSpeedRightDrawer(
            visible = ui.showSpeedSheet,
            speeds = controller.speeds,
            selectedIndex = controller.speedIndex,
            safePlayerInsets = safePlayerInsets,
            onSelectSpeed = { idx, spd ->
                controller.speedIndex = idx
                controller.activeSetSpeed(spd)
                ui.hudMessage = "倍速：${spd}x"
                ui.showSpeedSheet = false
                ui.returnToMoreOnSheetBack = false
                ui.moreReturnFocusKey = null
            },
            onDismiss = { dismissMoreChildSheet { ui.showSpeedSheet = false } },
        )
        if (isTelevision) {
            VideoMoreRightDrawer(
                visible = ui.showTopMoreMenu,
                controller = controller,
                danmakuPrefs = danmakuPrefs,
                menuOverlayVisible = bluraySessionActive,
                safePlayerInsets = safePlayerInsets,
                seriesSkipKey = seriesSkipKey,
                seriesSkipSettings = seriesSkipSettings,
                onUpdateSeriesSkip = ::updateSeriesSkipSettings,
                onClearSeriesSkip = {
                    skipStore.clear(seriesSkipKey)
                    dismissedSkipKind = null
                    skipSettingsVersion++
                    ui.hudMessage = "已清除本剧片头片尾设置"
                },
                onDismiss = {
                    ui.showTopMoreMenu = false
                    ui.moreDrawerPage = TvMoreDrawerPage.Root
                    ui.returnToMoreOnSheetBack = false
                    ui.moreReturnFocusKey = null
                    ui.bumpInteraction()
                },
            )
        }
        if (!isTelevision && blurayMenuSession != null && blurayRemoteCollapsed && ui.showBlurayRemote && !ui.isInPipMode) {
            // 收起后贴右侧窗口边缘，只留一个展开把手。
            Surface(
                color = Color.Black.copy(alpha = 0.72f),
                shape = RoundedCornerShape(topStart = 12.dp, bottomStart = 12.dp),
                border = BorderStroke(0.6.dp, Color.White.copy(alpha = 0.18f)),
                modifier = Modifier
                    .align(Alignment.CenterEnd)
                    .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Horizontal))
                    .clickable { blurayRemoteCollapsed = false },
            ) {
                Box(
                    modifier = Modifier
                        .width(26.dp)
                        .height(64.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Rounded.ChevronLeft,
                        contentDescription = "展开蓝光遥控",
                        tint = Color.White.copy(alpha = 0.9f),
                        modifier = Modifier.size(18.dp),
                    )
                }
            }
        }
        BlurayVirtualRemote(
            // 电视端直接用系统遥控器，不显示虚拟遥控。
            visible = !isTelevision && ui.showBlurayRemote && !ui.isInPipMode && !blurayRemoteCollapsed,
            controller = controller,
            isLandscape = isLandscape,
            session = blurayMenuSession,
            menuMode = blurayMenuShowing,
            onCollapse = { blurayRemoteCollapsed = true },
            modifier = Modifier
                .align(Alignment.CenterEnd)
                .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Horizontal))
                .padding(end = 16.dp),
        )
        val playbackPrefs = controller.playbackPrefs
        val enabledInfoSections = remember(playbackPrefs.infoSections) {
            playbackPrefs.infoSections.split(',').map { it.trim() }.filter { it.isNotBlank() }.toSet()
        }
        val sourceGeneration = session.playbackInfoGeneration
        val splashAllowed = playbackSplashAllowed(
            request, playbackPrefs.infoSplashEnabled, playbackPrefs.infoBadgeStyle, enabledInfoSections,
        )
        var codecSplashVisible by remember(session, sourceGeneration) { mutableStateOf(false) }
        LaunchedEffect(session, sourceGeneration, splashAllowed, playbackPrefs.infoSplashSeconds) {
            codecSplashVisible = false
            if (!splashAllowed) return@LaunchedEffect
            snapshotFlow { session.videoReadyForControls && controller.isPlaying && !session.playbackLoadFailed }
                .first { it }
            delay(1_000L)
            if (session.playbackLoadFailed || !session.videoReadyForControls) return@LaunchedEffect
            codecSplashVisible = true
            delay(playbackPrefs.infoSplashSeconds * 1_000L)
            codecSplashVisible = false
        }
        val infoRequest = remember(request, session.currentRouteKind, sourceGeneration) {
            request.forPlaybackInfo(session.currentRouteKind)
        }
        val playbackInfoSnapshot = rememberPlaybackInfoSnapshot(
            request = infoRequest,
            mpvEngine = session.mpvEngineHolder,
            visible = session.videoReadyForControls && !session.playbackLoadFailed && (ui.showPlaybackInfo || codecSplashVisible),
            refreshKey = ui.tracksVersion,
            sourceGeneration = sourceGeneration,
        )
        val visibleInfoSnapshot = remember(playbackInfoSnapshot, enabledInfoSections) {
            playbackInfoSnapshot.applyingSections(enabledInfoSections)
        }
        val infoBadgeStyle = when (playbackPrefs.infoBadgeStyle) {
            "text" -> PlaybackBadgeStyle.TEXT
            "off" -> PlaybackBadgeStyle.OFF
            else -> PlaybackBadgeStyle.IMAGE
        }
        val infoAccent = splashAccent(playbackPrefs.infoSplashColor, colors.accent)
        PlaybackCodecSplash(
            visible = codecSplashVisible && !ui.anySheetOpen,
            snapshot = visibleInfoSnapshot,
            accent = infoAccent,
            badgeStyle = infoBadgeStyle,
            modifier = Modifier
                .align(splashAlignment(playbackPrefs.infoSplashPosition))
                .windowInsetsPadding(
                    safePlayerInsets.only(
                        WindowInsetsSides.Horizontal +
                            if (playbackPrefs.infoSplashPosition.startsWith("top")) WindowInsetsSides.Top
                            else WindowInsetsSides.Bottom,
                    ),
                )
                .padding(
                    start = 20.dp,
                    end = 20.dp,
                    // 位于顶栏控制按钮下方留出安全间距，避免遮挡右上角操作按钮。
                    top = if (playbackPrefs.infoSplashPosition.startsWith("top")) 68.dp else 0.dp,
                    bottom = if (playbackPrefs.infoSplashPosition.startsWith("bottom")) 92.dp else 0.dp,
                ),
        )
        val infoWidthFraction = when (playbackPrefs.infoPanelSize) {
            "compact" -> 0.60f
            "wide" -> 0.90f
            else -> 0.84f
        }.let { if (isLandscape) it else maxOf(it, 0.92f) }
        PlaybackInfoOverlay(
            visible = ui.showPlaybackInfo,
            snapshot = visibleInfoSnapshot,
            accent = colors.accent,
            widthFraction = infoWidthFraction,
            heightFraction = if (isLandscape) 0.86f else 0.88f,
            backgroundColor = Color(0xFF15161A).copy(alpha = playbackPrefs.infoBackgroundOpacity / 100f),
            badgeStyle = infoBadgeStyle,
            highlightValues = playbackPrefs.infoValueHighlight,
            highlightMs = playbackPrefs.infoHighlightMs,
            autoHideSeconds = playbackPrefs.infoAutoHideSeconds,
            contentScale = when (playbackPrefs.infoDensity) {
                "small" -> 0.92f
                "large" -> 1.08f
                else -> 1f
            },
            landscape = isLandscape,
            showCloseButton = !isTelevision,
            onDismiss = { dismissMoreChildSheet { ui.showPlaybackInfo = false } },
        )
    }

    CastOptionsBottomSheet(
        visible = ui.showCastSheet,
        controller = controller,
        onDismiss = { ui.showCastSheet = false },
    )
}

/** 播放器内的蓝光菜单叠加层：PG 在下、IG 在上，选中电影后切换到正片播放器。 */
@Composable
private fun BlurayMenuVideoOverlay(
    session: BlurayPlaybackSession,
    resizeModeIndex: Int,
) {
    val pg by session.engine.presentationGraphics.collectAsState()
    val ig by session.engine.interactiveGraphics.collectAsState()
    val contentScale = when (resizeModeIndex) {
        1 -> ContentScale.Crop
        2 -> ContentScale.FillBounds
        else -> ContentScale.Fit
    }

    // 不铺任何全屏遮罩：Popup/Top Menu 的半透明底由 IG 层自身的调色板 alpha 提供，
    // 未绘制的像素保持全透明，让下面的正片画面正常透出。
    Box(Modifier.fillMaxSize()) {
        pg?.let { bitmap ->
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = "蓝光字幕层",
                contentScale = contentScale,
                modifier = Modifier.fillMaxSize(),
            )
        }
        ig?.let { bitmap ->
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = "蓝光菜单层",
                contentScale = contentScale,
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

/** 为当前视频内核绑定独立的渲染表面，换集时释放旧绑定。 */
@OptIn(UnstableApi::class)
@Composable
private fun VideoSurfaceCanvas(controller: PlayerRuntimeController) {
    val ui = controller.ui
    val session = controller.session
    val isTelevision = rememberIsTelevision()
    val surfaceModifier = Modifier.fillMaxSize().then(
        if (isTelevision) Modifier.focusProperties { canFocus = false } else Modifier,
    )
    val activeEngine = session.mpvEngineHolder
    if (activeEngine != null) {
        androidx.compose.runtime.key(activeEngine) {
            when (activeEngine) {
                is ExoPlaybackEngine -> {
                    AndroidView(
                        factory = { ctx ->
                            PlayerView(ctx).apply {
                                if (isTelevision) {
                                    isFocusable = false
                                    isFocusableInTouchMode = false
                                }
                                useController = false
                                keepScreenOn = true
                                layoutParams = ViewGroup.LayoutParams(
                                    ViewGroup.LayoutParams.MATCH_PARENT,
                                    ViewGroup.LayoutParams.MATCH_PARENT,
                                )
                                activeEngine.attachPlayerView(this)
                            }
                        },
                        update = { pv ->
                            activeEngine.attachPlayerView(pv)
                            activeEngine.setResizeMode(ui.resizeModeIndex)
                        },
                        onRelease = { pv ->
                            activeEngine.detachPlayerView(pv)
                        },
                        modifier = surfaceModifier,
                    )
                }
                is MpvPlaybackEngine -> {
                    AndroidView(
                        factory = { ctx ->
                            SurfaceView(ctx).apply {
                                if (isTelevision) {
                                    isFocusable = false
                                    isFocusableInTouchMode = false
                                }
                                keepScreenOn = true
                                layoutParams = ViewGroup.LayoutParams(
                                    ViewGroup.LayoutParams.MATCH_PARENT,
                                    ViewGroup.LayoutParams.MATCH_PARENT,
                                )
                                holder.addCallback(activeEngine.createSurfaceCallback())
                                activeEngine.attachExistingSurfaceIfReady(holder)
                            }
                        },
                        update = { sv ->
                            activeEngine.attachExistingSurfaceIfReady(sv.holder)
                            activeEngine.setResizeMode(ui.resizeModeIndex)
                        },
                        modifier = surfaceModifier,
                    )
                }
            }
        }
    }
}

/** 根据当前画面比例模式返回对应的直观图标。 */
private fun videoResizeModeIcon(resizeModeIndex: Int): ImageVector = when (resizeModeIndex) {
    1 -> Icons.Rounded.OpenInFull
    2 -> Icons.Rounded.FitScreen
    else -> Icons.Rounded.AspectRatio
}

/** 在等比自适应与等比铺满裁剪间切换，不进入拉伸变形。 */
private fun cycleVideoResizeMode(controller: PlayerRuntimeController) {
    val ui = controller.ui
    val next = nextQuickVideoResizeMode(ui.resizeModeIndex)
    ui.resizeModeIndex = next
    controller.session.mpvEngineHolder?.setResizeMode(next)
    val modeLabel = VIDEO_RESIZE_MODES[next]
    ui.hudMessage = when (next) {
        1 -> "画面已铺满裁剪"
        else -> "画面已恢复$modeLabel"
    }
    ui.bumpInteraction()
}

/** 视频主界面使用透明图标触控区域，标题不与次要功能争夺空间。 */
@Composable
private fun VideoIconButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tint: Color = Color.White,
) {
    IconButton(onClick = onClick, modifier = modifier.size(44.dp).remoteFocusHighlight(CircleShape), enabled = enabled) {
        Icon(icon, contentDescription = label, tint = tint.copy(alpha = if (enabled) 1f else 0.4f), modifier = Modifier.size(18.dp))
    }
}

/** 原生更多菜单的统一图标行。 */
@Composable
private fun VideoMoreItem(label: String, icon: ImageVector, onClick: () -> Unit) {
    DropdownMenuItem(
        text = { Text(label) },
        leadingIcon = { Icon(icon, contentDescription = null) },
        onClick = onClick,
        modifier = Modifier.remoteFocusHighlight(RoundedCornerShape(8.dp)),
    )
}

/** 蓝光原盘虚拟遥控器：方向键快进快退，OK 播放/暂停，另提供章节、音轨与字幕快捷键。 */
@Composable
private fun BlurayVirtualRemote(
    visible: Boolean,
    controller: PlayerRuntimeController,
    isLandscape: Boolean,
    session: BlurayPlaybackSession? = null,
    menuMode: Boolean = false,
    onCollapse: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    if (!visible) return
    val ui = controller.ui
    if (session != null) {
        BlurayMenuRemotePanel(
            session = session,
            controller = controller,
            menuMode = menuMode,
            isLandscape = isLandscape,
            onCollapse = onCollapse,
            modifier = modifier,
        )
        return
    }
    val request = controller.request

    /** 相对当前播放时间跳转并延长控件显示时间。 */
    fun seekBy(deltaMs: Long) {
        controller.activeSeekTo(controller.activeCurrentPositionMs() + deltaMs)
        ui.bumpInteraction()
    }

    /** 仅跳转真实章节，缺少章节时保留固定时长快进和快退。 */
    fun jumpChapter(forward: Boolean) {
        val chapters = request.navigationChapters
        if (chapters.isEmpty()) {
            seekBy(if (forward) 30_000L else -30_000L)
            return
        }
        val position = controller.activeCurrentPositionMs()
        val target = if (forward) {
            chapters.firstOrNull { it.startMs > position + 500L }
        } else {
            chapters.lastOrNull { it.startMs < position - 1_500L }
        }
        if (target != null) {
            controller.activeSeekTo(target.startMs)
            ui.hudMessage = target.title.ifBlank { formatDurationMs(target.startMs) }
        } else {
            ui.hudMessage = if (forward) "已是最后一章" else "已是第一章"
        }
        ui.bumpInteraction()
    }

    Surface(
        color = Color.Black.copy(alpha = 0.84f),
        shape = RoundedCornerShape(18.dp),
        border = BorderStroke(0.6.dp, Color.White.copy(alpha = 0.18f)),
        modifier = modifier.width(if (isLandscape) 250.dp else 270.dp),
    ) {
        Column(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = "虚拟遥控器",
                    color = Color.White,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.weight(1f),
                )
                IconButton(
                    onClick = { ui.showBlurayRemote = false },
                    modifier = Modifier.size(26.dp),
                ) {
                    Icon(
                        Icons.Rounded.Close,
                        contentDescription = "关闭遥控器",
                        tint = Color.White.copy(alpha = 0.8f),
                        modifier = Modifier.size(15.dp),
                    )
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                BlurayRemoteKey(Icons.Rounded.Replay10, "后退 10 秒") { seekBy(-10_000L) }
                BlurayRemoteKey(
                    icon = if (controller.activeIsPlaying()) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                    label = if (controller.activeIsPlaying()) "暂停" else "播放",
                ) {
                    if (controller.activeIsPlaying()) controller.activePause() else controller.activePlay()
                    ui.bumpInteraction()
                }
                BlurayRemoteKey(Icons.Rounded.Forward10, "快进 10 秒") { seekBy(10_000L) }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                BlurayRemoteKey(Icons.Rounded.SkipPrevious, "上一章") { jumpChapter(false) }
                BlurayRemoteKey(Icons.Rounded.KeyboardArrowUp, "快进 30 秒") { seekBy(30_000L) }
                BlurayRemoteKey(Icons.Rounded.KeyboardArrowDown, "后退 30 秒") { seekBy(-30_000L) }
                BlurayRemoteKey(Icons.Rounded.SkipNext, "下一章") { jumpChapter(true) }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                BlurayRemoteKey(Icons.Rounded.GraphicEq, "音轨") {
                    ui.showBlurayRemote = false
                    ui.showAudioTrackSheet = true
                }
                BlurayRemoteKey(Icons.Rounded.ClosedCaption, "字幕") {
                    ui.showBlurayRemote = false
                    ui.showSubtitleSheet = true
                }
                BlurayRemoteKey(Icons.Rounded.MoreVert, "章节") {
                    ui.showBlurayRemote = false
                    ui.showChapterSheet = true
                }
            }
        }
    }
}

/** 虚拟遥控器单键，保持 42dp 触控面积与半透明玻璃质感；按下时变色提示已触发。 */
@Composable
private fun BlurayRemoteKey(
    icon: ImageVector,
    label: String,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val reduceMotion = rememberReduceMotion()
    val background by animateColorAsState(
        targetValue = if (pressed && enabled) {
            Color(0xFF4DD0E1).copy(alpha = 0.55f)
        } else {
            Color.White.copy(alpha = if (enabled) 0.10f else 0.04f)
        },
        animationSpec = tween(durationMillis = if (reduceMotion) 0 else 90),
        label = "blurayRemoteKeyBg",
    )
    IconButton(
        onClick = onClick,
        enabled = enabled,
        interactionSource = interaction,
        modifier = Modifier.size(42.dp).background(background, CircleShape),
    ) {
        Icon(
            icon,
            contentDescription = label,
            tint = if (pressed && enabled) {
                Color.White
            } else {
                Color.White.copy(alpha = if (enabled) 0.92f else 0.3f)
            },
            modifier = Modifier.size(20.dp),
        )
    }
}

/** 原生蓝光遥控：菜单里方向/确定发给 libbluray；正片里只保留返回、菜单与播放暂停。 */
@Composable
private fun BlurayMenuRemotePanel(
    session: BlurayPlaybackSession,
    controller: PlayerRuntimeController,
    menuMode: Boolean,
    isLandscape: Boolean,
    onCollapse: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val engine = session.engine
    val ui = controller.ui
    val backScope = rememberCoroutineScope()

    var dragOffset by remember { mutableStateOf(IntOffset.Zero) }
    var remoteSize by remember { mutableStateOf(IntSize.Zero) }
    val density = LocalDensity.current
    val screenConfig = LocalConfiguration.current
    // 面板基准位置是屏幕右侧垂直居中；拖动只允许向左移动，且上下不出屏。
    val travelX = with(density) {
        screenConfig.screenWidthDp.dp.toPx() - remoteSize.width - 24.dp.toPx()
    }.coerceAtLeast(0f)
    val maxOffsetY = with(density) {
        (screenConfig.screenHeightDp.dp.toPx() - remoteSize.height) / 2f - 48.dp.toPx()
    }.coerceAtLeast(0f)

    /** 限制遥控面板的拖动范围，使其保持在可视区域内。 */
    fun clampOffset(offset: IntOffset): IntOffset = IntOffset(
        offset.x.coerceIn(-travelX.roundToInt(), 0),
        offset.y.coerceIn(-maxOffsetY.roundToInt(), maxOffsetY.roundToInt()),
    )

    Surface(
        color = Color.Black.copy(alpha = 0.86f),
        shape = RoundedCornerShape(14.dp),
        border = BorderStroke(0.6.dp, Color.White.copy(alpha = 0.18f)),
        modifier = modifier
            .onSizeChanged { remoteSize = it }
            .offset { clampOffset(dragOffset) }
            .width(if (isLandscape) 168.dp else 178.dp)
            .pointerInput(travelX, maxOffsetY) {
                detectDragGestures { change, dragAmount ->
                    change.consume()
                    dragOffset = clampOffset(
                        IntOffset(
                            dragOffset.x + dragAmount.x.roundToInt(),
                            dragOffset.y + dragAmount.y.roundToInt(),
                        ),
                    )
                }
            },
    ) {
        Column(
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = if (menuMode) "菜单遥控" else "蓝光遥控",
                    color = Color.White.copy(alpha = 0.9f),
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.weight(1f),
                )
                // 收起：缩成贴边的小把手。
                IconButton(onClick = onCollapse) {
                    Icon(
                        Icons.Rounded.ChevronRight,
                        contentDescription = "收起遥控器",
                        tint = Color.White.copy(alpha = 0.85f),
                        modifier = Modifier.size(16.dp),
                    )
                }
            }
            // 返回：菜单打开时优先交给盘内处理回退（POPUP 在菜单内等同返回/关闭）。
            // 正片上的浮层才允许 App 侧收起；碟片菜单画面本身不能隐藏，否则会变成空画面。
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                BlurayRemoteKey(Icons.AutoMirrored.Rounded.ArrowBack, "返回") {
                    if (!menuMode) {
                        engine.sendKey(BlurayKey.ROOT_MENU)
                        ui.hudMessage = "正在返回蓝光主菜单"
                        ui.bumpInteraction()
                    } else if (engine.popupVisible.value) {
                        // 正片弹出菜单打开时，返回等同关闭它（状态本身不可靠，不弹提示避免误导）。
                        engine.sendKey(BlurayKey.POPUP)
                        ui.bumpInteraction()
                    } else {
                        engine.sendKey(BlurayKey.POPUP)
                        ui.bumpInteraction()
                        if (!controller.request.blurayMenuMode) {
                            backScope.launch {
                                delay(500L)
                                if (engine.menuVisible && engine.toggleTopMenuOverlay()) {
                                    ui.hudMessage = "已收起蓝光菜单"
                                    ui.bumpInteraction()
                                }
                            }
                        }
                    }
                }
                BlurayRemoteKey(Icons.Rounded.Menu, "菜单") {
                    if (controller.request.blurayMenuMode) {
                        // 已经在菜单画面里，再发 ROOT_MENU 会让盘内菜单重置并丢 IG 图层。
                        ui.hudMessage = "已在蓝光菜单中"
                        ui.bumpInteraction()
                    } else if (engine.popupVisible.value) {
                        // 正片弹出菜单已打开：再按一次交给盘内关闭，不弹提示避免状态误报。
                        engine.sendKey(BlurayKey.POPUP)
                        ui.bumpInteraction()
                    } else if (engine.hasTopMenuOverlay() && engine.toggleTopMenuOverlay()) {
                        // 之前呼出过菜单、只是被 App 隐藏：直接重新显示，不能再发 ROOT_MENU（盘已在菜单播放列表）。
                        ui.bumpInteraction()
                    } else {
                        // 正片里呼出盘内 POPUP 菜单：先把盘内读位置对齐当前播放位置，
                        // 只叠加 IG 层，视频继续播放，不切到菜单播放列表。
                        engine.requestPopupMenu(controller.activeCurrentPositionMs())
                        ui.bumpInteraction()
                        backScope.launch {
                            delay(1_200L)
                            if (!engine.popupVisible.value && !engine.menuVisible) {
                                ui.hudMessage = "此碟片没有弹出菜单，可按「返回」回到主菜单"
                                ui.bumpInteraction()
                            }
                        }
                    }
                }
            }
            BlurayRemoteKey(Icons.Rounded.KeyboardArrowUp, "上", enabled = menuMode) {
                if (menuMode) engine.sendKey(BlurayKey.UP)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                BlurayRemoteKey(Icons.Rounded.KeyboardArrowLeft, "左", enabled = menuMode) {
                    if (menuMode) engine.sendKey(BlurayKey.LEFT)
                }
                BlurayRemoteKey(Icons.Rounded.Check, "确定") {
                    if (menuMode) {
                        engine.sendKey(BlurayKey.ENTER)
                    } else {
                        if (controller.activeIsPlaying()) controller.activePause() else controller.activePlay()
                        ui.bumpInteraction()
                    }
                }
                BlurayRemoteKey(Icons.Rounded.KeyboardArrowRight, "右", enabled = menuMode) {
                    if (menuMode) engine.sendKey(BlurayKey.RIGHT)
                }
            }
            BlurayRemoteKey(Icons.Rounded.KeyboardArrowDown, "下", enabled = menuMode) {
                if (menuMode) engine.sendKey(BlurayKey.DOWN)
            }
        }
    }
}

/** 顶部横屏展示画面拉伸、小窗、投屏与更多；竖屏将辅助图标统一折叠进更多菜单以保证标题宽度。 */
@Composable
private fun VideoTopBarOverlay(
    controller: PlayerRuntimeController,
    activity: Activity?,
    isLandscape: Boolean,
    compactVideoHeight: Boolean,
    safePlayerInsets: WindowInsets,
    danmakuPrefs: DanmakuPreferencesStore,
    isLoading: Boolean,
    menuOverlayVisible: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val request = controller.request
    val ui = controller.ui
    val session = controller.session
    // 电视端使用系统遥控器，屏蔽虚拟遥控入口。
    val isTelevision = rememberIsTelevision()
    val pipSupported = activity != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        activity.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_PICTURE_IN_PICTURE)
    val triggerPip: () -> Unit = {
        if (activity != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val result = runCatching {
                activity.enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(ui.videoAspectRatio).build())
            }
            if (result.getOrDefault(false).not()) ui.hudMessage = "当前窗口无法开启小窗播放"
        }
        ui.bumpInteraction()
    }
    val resizeModeLabel = VIDEO_RESIZE_MODES.getOrElse(ui.resizeModeIndex) { VIDEO_RESIZE_MODES[0] }
    val speedLabel = controller.speeds.getOrNull(controller.speedIndex)?.let { "${it}x" } ?: "1.0x"
    // 左上角显示剧名 + 季集号，避免只看到剧名。
    val headerTitle = remember(request.title, request.seriesName, request.seasonNumber, request.episodeNumber) {
        playerHeaderTitle(request)
    }
    Row(
        modifier = modifier.fillMaxWidth()
            .background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.6f), Color.Transparent)))
            .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
            .padding(horizontal = if (isTelevision) 24.dp else 16.dp, vertical = if (isTelevision) 16.dp else 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (!isTelevision) {
            VideoIconButton(Icons.AutoMirrored.Rounded.ArrowBack, "返回", { controller.closeVideoCleanly() })
        }
        Text(headerTitle, color = Color.White, fontSize = if (isTelevision) 18.sp else 16.sp, fontWeight = FontWeight.SemiBold,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (!isLoading && !isTelevision) {
            // 横屏顶栏外露小窗、字幕、音轨与更多；画面比例和投屏收进更多菜单，竖屏全部折叠进更多。
            if (isLandscape && !request.blurayMenuMode && !menuOverlayVisible) {
                VideoIconButton(Icons.Rounded.PictureInPictureAlt, "小窗播放", triggerPip, enabled = pipSupported)
                VideoIconButton(Icons.Rounded.ClosedCaption, "字幕", { ui.showSubtitleSheet = true; ui.bumpInteraction() })
                VideoIconButton(Icons.Rounded.GraphicEq, "音轨", { ui.showAudioTrackSheet = true; ui.bumpInteraction() })
            }
            Box {
                var pickingDisc by remember(request.url) { mutableStateOf(false) }
                var pickingOutput by remember(request.url) { mutableStateOf(false) }
                var pickingQuality by remember(request.url) { mutableStateOf(false) }
                var pickingSource by remember(request.url) { mutableStateOf(false) }
                VideoIconButton(Icons.Rounded.MoreHoriz, "更多播放选项", {
                    pickingSource = false
                    pickingQuality = false
                    pickingOutput = false
                    pickingDisc = false
                    ui.bumpInteraction(); ui.showTopMoreMenu = true
                })
                DropdownMenu(expanded = ui.showTopMoreMenu, onDismissRequest = {
                    ui.showTopMoreMenu = false; ui.bumpInteraction()
                }) {
                    val disc = request.blurayMainPlayback
                    if (disc?.menuSource != null && !pickingDisc && !pickingOutput && !pickingQuality && !pickingSource) {
                        VideoMoreItem("蓝光菜单", Icons.Rounded.Menu) {
                            ui.showTopMoreMenu = false
                            ui.bumpInteraction()
                            controller.openDiscMenu()
                        }
                    } else if (request.blurayMenuSessionId.isNotBlank() && !request.blurayMenuMode &&
                        !pickingDisc && !pickingOutput && !pickingQuality && !pickingSource) {
                        VideoMoreItem("返回蓝光菜单", Icons.Rounded.Menu) {
                            ui.showTopMoreMenu = false
                            ui.bumpInteraction()
                            BlurayPlaybackSessions.get(request.blurayMenuSessionId)?.engine?.sendKey(BlurayKey.ROOT_MENU)
                        }
                    }
                    if (disc != null && request.isSessionBound && request.server.isNotEmpty() && request.itemId.isNotEmpty()) {
                        if (pickingDisc) {
                            var choices by remember(disc) { mutableStateOf<List<Pair<Int, Long>>?>(null) }
                            LaunchedEffect(disc) { choices = runCatching { disc.titles() }.getOrDefault(emptyList()) }
                            DropdownMenuItem(
                                text = { Text("返回") },
                                leadingIcon = { Icon(Icons.AutoMirrored.Rounded.ArrowBack, null, modifier = Modifier.size(18.dp)) },
                                onClick = { pickingDisc = false },
                            )
                            if (choices.isNullOrEmpty()) {
                                DropdownMenuItem(text = { Text(if (choices == null) "正在读取标题…" else "未找到可切换标题") },
                                    enabled = false, onClick = {})
                            }
                            choices.orEmpty().forEach { (id, duration) ->
                                val name = "%05d.mpls · %s".format(id, formatDurationMs(duration))
                                DropdownMenuItem(text = { Text((if (disc.playlist == id) "✓ " else "") + name) }, onClick = {
                                    ui.showTopMoreMenu = false
                                    if (disc.playlist != id) {
                                        controller.switchToRequest(request.forDiscPlaylist(id))
                                    }
                                })
                            }
                            return@DropdownMenu
                        }
                        VideoMoreItem("原盘标题 · %05d.mpls".format(disc.playlist), Icons.AutoMirrored.Rounded.FormatListBulleted) {
                            pickingDisc = true
                            ui.bumpInteraction()
                        }
                    }
                    if (pickingOutput) {
                        VideoOutputMenu(controller) { pickingOutput = false }
                        return@DropdownMenu
                    }
                    if (pickingSource) {
                        DropdownMenuItem(
                            text = { Text("返回") },
                            leadingIcon = { Icon(Icons.AutoMirrored.Rounded.ArrowBack, null, modifier = Modifier.size(18.dp)) },
                            onClick = { pickingSource = false },
                        )
                        session.availableMediaSources.forEachIndexed { index, source ->
                            val video = source.streams.firstOrNull { it.type.equals("video", true) }
                            val specParts = listOfNotNull(
                                video?.height?.takeIf { it > 0 }?.let { h ->
                                    when {
                                        h >= 2000 || (video.width ?: 0) >= 3800 -> "4K"
                                        h >= 1350 || (video.width ?: 0) >= 2500 -> "1440P"
                                        h >= 1000 || (video.width ?: 0) >= 1900 -> "1080P"
                                        h >= 700 || (video.width ?: 0) >= 1200 -> "720P"
                                        else -> "${h}P"
                                    }
                                },
                                video?.codec?.takeIf { it.isNotBlank() }?.uppercase(),
                                source.container.takeIf { it.isNotBlank() }?.uppercase(),
                            )
                            val title = if (source.container.equals("hls", true) && source.name.isNotBlank()) {
                                source.playbackVersionName()
                            } else {
                                specParts.joinToString(" · ").ifBlank { source.name.ifBlank { "版本 ${index + 1}" } }
                            }
                            val selected = source.id == request.mediaSourceId
                            DropdownMenuItem(
                                text = { Text(if (selected) "✓ $title" else title) },
                                onClick = {
                                    ui.showTopMoreMenu = false
                                    ui.bumpInteraction()
                                    controller.switchMediaSource(source)
                                },
                            )
                        }
                        return@DropdownMenu
                    }
                    if (pickingQuality) {
                        EmbyQuality.entries.forEach { quality ->
                            DropdownMenuItem(text = {
                                Text(if (quality == session.embyQuality) "✓ ${quality.label}" else quality.label)
                            }, onClick = {
                                ui.showTopMoreMenu = false
                                ui.bumpInteraction()
                                controller.changeEmbyQuality(quality)
                            })
                        }
                        return@DropdownMenu
                    }
                    if (controller.ownsPlayer && controller.repository != null &&
                        !request.isAudio && request.partGroupId == null &&
                        session.availableMediaSources.size > 1
                    ) {
                        VideoMoreItem("播放版本", Icons.Rounded.Tune) {
                            pickingSource = true
                            ui.bumpInteraction()
                        }
                    }
                    if (controller.ownsPlayer && controller.repository != null && session.supportsEmbyQuality &&
                        session.currentRouteKind in setOf(request.activeRouteKind, "emby_hls")) {
                        VideoMoreItem("Emby 画质 · ${session.embyQuality.label}", Icons.Rounded.Tune) {
                            pickingQuality = true
                            ui.bumpInteraction()
                        }
                        DropdownMenuItem(
                            text = { Text("实际解码 · ${session.decodedSize.ifEmpty { "等待画面" }}") },
                            leadingIcon = { Icon(Icons.Outlined.Info, null, modifier = Modifier.size(18.dp)) },
                            enabled = false,
                            onClick = {},
                        )
                        if (session.qualityError.isNotEmpty()) {
                            DropdownMenuItem(text = { Text(session.qualityError) }, enabled = false, onClick = {})
                        }
                    }
                    if (!request.blurayMenuMode && !menuOverlayVisible) {
                        if (!isLandscape) {
                            if (pipSupported) {
                                VideoMoreItem("小窗播放", Icons.Rounded.PictureInPictureAlt) {
                                    ui.showTopMoreMenu = false; triggerPip()
                                }
                            }
                            VideoMoreItem("字幕", Icons.Rounded.ClosedCaption) {
                                ui.showTopMoreMenu = false; ui.showSubtitleSheet = true; ui.bumpInteraction()
                            }
                            VideoMoreItem("音轨", Icons.Rounded.GraphicEq) {
                                ui.showTopMoreMenu = false; ui.showAudioTrackSheet = true; ui.bumpInteraction()
                            }
                        }
                        VideoMoreItem("投屏", Icons.Rounded.Cast) {
                            ui.showTopMoreMenu = false; ui.showCastSheet = true; ui.bumpInteraction()
                        }
                    }
                    // 画面比例统一收进更多菜单，保持顶栏简洁。
                    VideoMoreItem("画面比例 · $resizeModeLabel", videoResizeModeIcon(ui.resizeModeIndex)) {
                        ui.showTopMoreMenu = false; cycleVideoResizeMode(controller)
                    }
                    if (request.navigationChapters.isNotEmpty()) {
                        VideoMoreItem("章节", Icons.AutoMirrored.Rounded.FormatListBulleted) {
                            ui.showTopMoreMenu = false; ui.showChapterSheet = true; ui.bumpInteraction()
                        }
                    }
                    if (!request.blurayMenuMode && !menuOverlayVisible) {
                        VideoMoreItem("音画输出与双字幕", Icons.Rounded.Tune) {
                            pickingOutput = true
                            ui.bumpInteraction()
                        }
                    }
                    if (controller.playbackPrefs.infoMenuEnabled) {
                        VideoMoreItem("播放信息", Icons.Outlined.Info) {
                            ui.showTopMoreMenu = false; ui.showPlaybackInfo = true; ui.bumpInteraction()
                        }
                    }
                    if (request.blurayMenuSessionId.isNotBlank() && !isTelevision) {
                        VideoMoreItem(
                            if (ui.showBlurayRemote) "隐藏菜单遥控" else "显示菜单遥控",
                            Icons.Filled.SettingsRemote,
                        ) {
                            ui.showTopMoreMenu = false
                            ui.showBlurayRemote = !ui.showBlurayRemote
                            ui.bumpInteraction()
                        }
                    }
                    VideoMoreItem("倍速 · $speedLabel", Icons.Rounded.Speed) { ui.showTopMoreMenu = false; ui.showSpeedSheet = true; ui.bumpInteraction() }
                    if (request.danmakuEnabled) {
                        VideoMoreItem(if (ui.danmakuVisible) "关闭弹幕" else "开启弹幕", Icons.Rounded.Comment) {
                            val enabled = !danmakuPrefs.enabled
                            danmakuPrefs.updateEnabled(enabled); ui.danmakuVisible = enabled; ui.danmakuPrefsVersion++
                            ui.showTopMoreMenu = false; ui.bumpInteraction()
                        }
                        VideoMoreItem("弹幕设置", Icons.Rounded.Tune) { ui.showTopMoreMenu = false; ui.showDanmakuSettingsSheet = true; ui.bumpInteraction() }
                        VideoMoreItem("更换弹幕匹配", Icons.Rounded.Search) { ui.showTopMoreMenu = false; ui.showDanmakuMatchSheet = true; ui.bumpInteraction() }
                    }
                    if (controller.hasPrevVideoEpisode) {
                        VideoMoreItem("上一集", Icons.Rounded.SkipPrevious) { ui.showTopMoreMenu = false; controller.switchVideoEpisode(request.queueIndex - 1) }
                    }
                    if (controller.hasNextVideoEpisode) {
                        VideoMoreItem("下一集", Icons.Rounded.SkipNext) { ui.showTopMoreMenu = false; controller.switchVideoEpisode(request.queueIndex + 1) }
                    }
                    val routeSummary = if (request.server.isNotBlank()) formatPlaybackRouteSummary(session.currentRouteKind) else null
                    if (routeSummary != null) {
                        DropdownMenuItem(
                            text = { Text("播放方式 · $routeSummary") },
                            leadingIcon = { Icon(Icons.Outlined.Info, null, modifier = Modifier.size(18.dp)) },
                            enabled = false,
                            onClick = {},
                        )
                    }
                }
            }
        }
    }
}

/** 以本机能力为界设置音画输出，用户可在播放中校正延迟并选用第二字幕轨。 */
@Composable
private fun VideoOutputMenu(controller: PlayerRuntimeController, onBack: () -> Unit) {
    val session = controller.session
    val ui = controller.ui
    val prefs = controller.playbackPrefs
    val engine = session.mpvEngineHolder
    var delayMs by remember(engine) { mutableIntStateOf(engine?.audioDelayMs ?: 0) }
    var pickingSub by remember(engine) { mutableStateOf(false) }
    DropdownMenuItem(
        text = { Text("返回") },
        leadingIcon = { Icon(Icons.AutoMirrored.Rounded.ArrowBack, null, modifier = Modifier.size(18.dp)) },
        onClick = {
            if (pickingSub) pickingSub = false else onBack()
            ui.bumpInteraction()
        },
    )
    if (pickingSub) {
        val secondary = engine?.secondarySubtitle
        DropdownMenuItem(text = { Text(if (secondary == null) "✓ 关闭第二字幕" else "关闭第二字幕") }, onClick = {
            engine?.selectSecondarySubtitle(null)
            pickingSub = false
            ui.bumpInteraction()
        })
        // 第二字幕仅提供文本/ASS 轨道，避免位图（PGS/VobSub）自带固定底部坐标与主字幕重叠遮挡。
        val textSecondaryTracks = session.mpvSubtitleTracks.filterNot { track ->
            track.isSelected ||
                track.codec.contains("pgs", ignoreCase = true) ||
                track.codec.contains("vobsub", ignoreCase = true) ||
                track.codec.contains("dvd_subtitle", ignoreCase = true) ||
                track.codec.contains("dvb_subtitle", ignoreCase = true)
        }
        if (textSecondaryTracks.isEmpty()) {
            DropdownMenuItem(text = { Text("当前片源无可叠加的文本副字幕", fontSize = 12.sp) }, enabled = false, onClick = {})
        } else {
            textSecondaryTracks.forEach { track ->
                DropdownMenuItem(text = { Text((if (track.id == secondary) "✓ " else "") + track.label) }, onClick = {
                    engine?.selectSecondarySubtitle(track.id)
                    ui.showTopMoreMenu = false
                    ui.bumpInteraction()
                })
            }
        }
        return
    }
    DropdownMenuItem(
        text = {
            val activeName = if (engine?.engineName == "exo") "ExoPlayer（硬件直出）" else "MPV（全能特效）"
            Text("播放内核 · $activeName")
        },
        leadingIcon = { Icon(Icons.Rounded.Tune, null, modifier = Modifier.size(18.dp)) },
        onClick = {
            val next = if (engine?.engineName == "exo") "mpv" else "exo"
            prefs.updatePlayerEngine(next)
            session.engineResumeMs = controller.activeCurrentPositionMs()
            session.engineFallbackToMpv = false
            session.engineOverride = next
            session.invalidatePlaybackInfo()
            ui.showTopMoreMenu = false
            ui.hudMessage = if (next == "exo") "已切换 ExoPlayer 硬件直出内核" else "已切换 MPV 全能特效内核"
            ui.bumpInteraction()
        },
    )
    if (Build.VERSION.SDK_INT >= 30) {
        DropdownMenuItem(
            text = { Text("匹配片源帧率 · " + if (prefs.matchFrameRate) "开" else "关") },
            leadingIcon = { Icon(Icons.Rounded.Speed, null, modifier = Modifier.size(18.dp)) },
            onClick = {
                prefs.updateMatchFrameRate(!prefs.matchFrameRate)
                engine?.refreshOutput()
                ui.bumpInteraction()
            },
        )
    }
    DropdownMenuItem(
        text = { Text("HDMI 直通 · " + if (prefs.hdmiPassthrough) "自动" else "关") },
        leadingIcon = { Icon(Icons.Rounded.GraphicEq, null, modifier = Modifier.size(18.dp)) },
        onClick = {
            prefs.updateHdmiPassthrough(!prefs.hdmiPassthrough)
            if (engine?.engineName == "exo") {
                session.engineResumeMs = controller.activeCurrentPositionMs()
                session.invalidatePlaybackInfo()
                ui.hudMessage = "HDMI 直通已更新，下次起播或切换内核生效"
            } else {
                engine?.refreshOutput()
            }
            ui.bumpInteraction()
        },
    )
    if (prefs.hdmiPassthrough) {
        DropdownMenuItem(text = { Text("倍速、夜间模式或不兼容时使用 PCM", fontSize = 12.sp) }, enabled = false, onClick = {})
    }
    if (engine?.supportsAudioDelay != false) {
        val subDelayMs = kotlin.math.round(session.subtitleDelaySeconds * 1000f).toInt()
        DropdownMenuItem(
            text = { Text("字幕延迟 · $subDelayMs ms（点按重置）") },
            leadingIcon = { Icon(Icons.Rounded.ClosedCaption, null, modifier = Modifier.size(18.dp)) },
            onClick = {
                controller.setSubtitleDelay(0f)
                ui.bumpInteraction()
            },
        )
        listOf(-500, 500).forEach { delta ->
            DropdownMenuItem(
                text = { Text(if (delta > 0) "字幕延后 500 ms" else "字幕提前 500 ms") },
                leadingIcon = { Icon(Icons.Rounded.ClosedCaption, null, modifier = Modifier.size(18.dp)) },
                onClick = {
                    val nextSec = (session.subtitleDelaySeconds + delta / 1000f).coerceIn(-30f, 30f)
                    controller.setSubtitleDelay(nextSec)
                    ui.bumpInteraction()
                },
            )
        }
        DropdownMenuItem(
            text = { Text("音频延迟 · $delayMs ms（点按重置）") },
            leadingIcon = { Icon(Icons.Rounded.GraphicEq, null, modifier = Modifier.size(18.dp)) },
            onClick = {
                delayMs = 0
                engine?.setAudioOffset(delayMs)
                ui.bumpInteraction()
            },
        )
        listOf(-100, 100).forEach { delta ->
            DropdownMenuItem(
                text = { Text(if (delta > 0) "声音延后 100 ms" else "声音提前 100 ms") },
                leadingIcon = { Icon(Icons.Rounded.GraphicEq, null, modifier = Modifier.size(18.dp)) },
                onClick = {
                    delayMs = (delayMs + delta).coerceIn(-5000, 5000)
                    engine?.setAudioOffset(delayMs)
                    ui.bumpInteraction()
                },
            )
        }
    } else {
        DropdownMenuItem(
            text = { Text("音频延迟与双字幕需切换至 MPV 内核", fontSize = 12.sp) },
            enabled = false,
            onClick = {},
        )
    }
    if (engine?.supportsSecondarySubtitle != false &&
        session.mpvSubtitleTracks.size > 1 &&
        session.mpvSubtitleTracks.any { it.isSelected }
    ) {
        DropdownMenuItem(
            text = { Text("选择第二字幕") },
            leadingIcon = { Icon(Icons.Rounded.ClosedCaption, null, modifier = Modifier.size(18.dp)) },
            onClick = {
                pickingSub = true
                ui.bumpInteraction()
            },
        )
    }
}

/** 拖动手势或遥控跳转期间显示当前章节缩略图，只对停留的章节发起图片请求。 */
@Composable
private fun VideoChapterPreview(chapter: PlaybackChapterDto, positionMs: Long, modifier: Modifier) {
    var loaded by remember(chapter.imageUrl) { mutableStateOf(false) }
    LaunchedEffect(chapter.imageUrl) {
        delay(150)
        loaded = true
    }
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = modifier.width(174.dp).clip(RoundedCornerShape(12.dp))
            .background(Color.Black.copy(alpha = 0.84f)).padding(7.dp),
    ) {
        if (loaded && !chapter.imageUrl.isNullOrBlank()) {
            AsyncImage(model = chapter.imageUrl, contentDescription = null, contentScale = ContentScale.Crop,
                modifier = Modifier.width(160.dp).height(90.dp).clip(RoundedCornerShape(6.dp)))
        }
        Text(formatDurationMs(positionMs) + "  " + chapter.title, color = Color.White,
            maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 13.sp)
    }
}

/** 中央左右键统一采用上一项/下一项图标：优先定位章节，无章节时直接切换上一集/下一集（快进快退由左右双击承担）。 */
@Composable
private fun VideoCenterTransportOverlay(
    controller: PlayerRuntimeController,
    compactVideoHeight: Boolean,
    modifier: Modifier = Modifier,
    playModifier: Modifier = Modifier,
) {
    val ui = controller.ui
    val session = controller.session
    val duration = session.durationMs
    val pos = session.positionMs
    val isBluray = controller.request.isBlurayDisc
    val chapters = controller.request.navigationChapters
        .filter { it.startMs >= 0L && (duration <= 0L || it.startMs < duration) }
        .sortedBy { it.startMs }
    val currentChapterIdx = chapters.indexOfLast { it.startMs <= pos }
    val prevChapter: PlaybackChapterDto? = when {
        currentChapterIdx < 0 -> null
        pos - chapters[currentChapterIdx].startMs > 3_000L -> chapters[currentChapterIdx]
        currentChapterIdx > 0 -> chapters[currentChapterIdx - 1]
        else -> null
    }
    val nextChapter: PlaybackChapterDto? = chapters.firstOrNull { it.startMs > pos + 1_000L }
    // 蓝光只做章节跳转，没有章节时按钮置灰；普通视频保留上一集/下一集回退。
    val canGoPrev = prevChapter != null || (!isBluray && controller.hasPrevVideoEpisode)
    val canGoNext = nextChapter != null || (!isBluray && controller.hasNextVideoEpisode)

    val isTelevision = rememberIsTelevision()
    if (isTelevision) {
        TvCenterPlayPauseButton(
            isPlaying = controller.isPlaying,
            modifier = modifier.then(playModifier),
        ) {
            if (controller.activeIsPlaying()) controller.activePause() else controller.activePlay()
            ui.bumpInteraction()
        }
        return
    }

    Row(modifier = modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(28.dp)) {
        VideoTransportButton(
            icon = Icons.Rounded.Replay10,
            label = "快退 10 秒",
            primary = false,
        ) {
            controller.activeSeekTo((controller.activeCurrentPositionMs() - 10_000L).coerceAtLeast(0L))
            ui.hudMessage = "快退 10 秒"
            ui.bumpInteraction()
        }
        VideoTransportButton(if (controller.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
            if (controller.isPlaying) "暂停" else "播放", true, modifier = playModifier) {
            if (controller.activeIsPlaying()) controller.activePause() else controller.activePlay()
            ui.bumpInteraction()
        }
        VideoTransportButton(
            icon = Icons.Rounded.Forward10,
            label = "快进 10 秒",
            primary = false,
        ) {
            val target = (controller.activeCurrentPositionMs() + 10_000L).coerceAtMost(session.durationMs.coerceAtLeast(0L))
            controller.activeSeekTo(target)
            ui.hudMessage = "快进 10 秒"
            ui.bumpInteraction()
        }
    }
}

/** TV 端中央影院级光学玻璃播放/暂停圆钮：聚焦纯白实底微放大，未聚焦深透磨砂轻高光边。 */
@kotlin.OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun TvCenterPlayPauseButton(
    isPlaying: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val reduceMotion = rememberReduceMotion()
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused && !reduceMotion) 1.08f else 1f,
        animationSpec = if (reduceMotion) tween(0) else spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "tv_play_scale",
    )
    val bgColor by animateColorAsState(
        targetValue = if (focused) Color.White else Color(0xA8121620),
        animationSpec = tween(if (reduceMotion) 0 else 140),
        label = "tv_play_bg",
    )
    val iconColor = if (focused) Color(0xFF0A0C12) else Color.White
    val borderColor = if (focused) Color.White else Color.White.copy(alpha = 0.28f)
    Box(
        modifier = modifier
            .zIndex(if (focused) 4f else 1f)
            .size(76.dp)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .shadow(if (focused) 22.dp else 10.dp, CircleShape, ambientColor = Color.Black, spotColor = Color.Black)
            .clip(CircleShape)
            .background(bgColor)
            .border(1.2.dp, borderColor, CircleShape)
            .onFocusChanged { focused = it.isFocused || it.hasFocus }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
            contentDescription = if (isPlaying) "暂停" else "播放",
            tint = iconColor,
            modifier = Modifier
                .size(38.dp)
                .offset(x = if (isPlaying) 0.dp else 2.dp),
        )
    }
}

/** 中央三键统一使用轻边线和半透明圆底。 */
@Composable
private fun VideoTransportButton(
    icon: ImageVector,
    label: String,
    primary: Boolean,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Surface(onClick = onClick, enabled = enabled, shape = CircleShape, color = Color.Black.copy(alpha = 0.28f),
        border = BorderStroke(0.7.dp, Color.White.copy(alpha = 0.10f)), modifier = modifier
            .size(if (primary) 68.dp else 54.dp).remoteFocusHighlight(CircleShape)) {
        Box(contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = label, tint = Color.White.copy(alpha = if (enabled) 1f else 0.42f), modifier = Modifier.size(if (primary) 26.dp else 22.dp))
        }
    }
}

/** 原生直线进度条叠加可点击的章节标记，拖动和章节跳转共用同一播放会话。 */
@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun VideoChapterTimeline(controller: PlayerRuntimeController, modifier: Modifier = Modifier) {
    val ui = controller.ui
    val session = controller.session
    val timeline = MultipartPlaybackTimeline.from(controller.request, session.durationMs)
    val offset = timeline?.offsetMs ?: 0
    val duration = timeline?.durationMs ?: session.durationMs
    val progress = if (duration > 0) ((session.positionMs + offset).toFloat() / duration).coerceIn(0f, 1f) else 0f
    val value = if (ui.draggingProgress >= 0f) ui.draggingProgress else progress
    val chapters = remember(controller.request, duration, offset) {
        seekBarChapters(controller.request, duration, offset)
    }
    val isTelevision = rememberIsTelevision()
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val active = chapters.lastOrNull { it.startMs <= session.positionMs }
    BoxWithConstraints(modifier = modifier.height(44.dp)) {
        val trackWidth = maxWidth - 12.dp
        Slider(value = value, enabled = duration > 0, onValueChange = { ui.draggingProgress = it; ui.bumpInteraction() },
            onValueChangeFinished = {
                if (ui.draggingProgress >= 0f) controller.seekTimeline((ui.draggingProgress * duration).toLong())
                ui.draggingProgress = -1f; ui.bumpInteraction()
            }, modifier = Modifier.fillMaxWidth().align(Alignment.Center)
                .focusProperties { canFocus = !isTelevision },
            thumb = { Box(Modifier.size(12.dp).background(Color.White, CircleShape)) },
            track = {
                Canvas(Modifier.fillMaxWidth().height(4.dp)) {
                    drawLine(Color.White.copy(alpha = 0.28f), Offset(0f, center.y), Offset(size.width, center.y), strokeWidth = 4.dp.toPx())
                    drawLine(Color.White, Offset(0f, center.y), Offset(size.width * value, center.y), strokeWidth = 4.dp.toPx())
                }
            })
        chapters.forEachIndexed { index, chapter ->
            val fraction = (chapter.startMs + offset).toFloat() / duration.toFloat()
            Box(modifier = Modifier.align(Alignment.CenterStart).offset(x = trackWidth * fraction - 6.dp)
                .size(24.dp).semantics {
                    contentDescription = "${chapter.title.ifBlank { "章节 ${index + 1}" }} ${formatDurationMs(chapter.startMs)}"
                    selected = chapter == active
                }.focusProperties { canFocus = !isTelevision }.clickable {
                    controller.activeSeekTo(chapter.startMs); ui.bumpInteraction()
                    ui.hudMessage = chapter.title.ifBlank { "章节 ${index + 1}" }
                }, contentAlignment = Alignment.Center) {
                Canvas(Modifier.size(6.dp)) { drawCircle(if (chapter == active) Color.Cyan else Color.White) }
            }
        }
        // 保留 Slider 和章节按钮的键盘与无障碍操作。触屏按绝对坐标预览，抬手时只提交一次，
        // 避免依赖最后一帧 MOVE、控件内部累计位移或尚未重组的旧进度。
        if (duration > 0) {
            Box(Modifier.matchParentSize().pointerInput(controller, duration, offset, rtl) {
                val radius = 6.dp.toPx()
                awaitEachGesture {
                    val down = awaitFirstDown()
                    down.consume()
                    ui.bumpInteraction()
                    val track = VideoSeekTrack(size.width.toFloat(), radius, rtl)
                    ui.draggingProgress = track.fraction(down.position.x)
                    var dragged = false
                    try {
                        while (true) {
                            val change = awaitPointerEvent().changes.singleOrNull() ?: break
                            if (change.id != down.id || change.isConsumed) break
                            change.consume()
                            val point = change.position
                            dragged = dragged || (point - down.position).getDistance() > viewConfiguration.touchSlop
                            val fraction = track.fraction(point.x)
                            if (!change.pressed) {
                                val chapter = if (dragged || abs(point.y - size.height / 2f) > 12.dp.toPx()) null
                                    else track.hitChapter(point.x, duration, offset, chapters)
                                if (chapter == null) {
                                    controller.seekTimeline((fraction * duration).toLong())
                                } else {
                                    controller.activeSeekTo(chapter.startMs)
                                    ui.hudMessage = chapter.title.ifBlank { formatDurationMs(chapter.startMs) }
                                }
                                break
                            }
                            ui.draggingProgress = fraction
                        }
                    } finally {
                        ui.draggingProgress = -1f
                        ui.bumpInteraction()
                    }
                }
            })
        }
    }
}

private enum class TvPlayerActionSlot { Queue, Subtitle, Audio, More }

/** 时间轴首行和两端对齐工具栏次行用于竖屏，横屏合并为一行；TV 端将功能胶囊排在右下角进度条正上方。 */
@kotlin.OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun VideoBottomControlsOverlay(
    controller: PlayerRuntimeController,
    danmakuPrefs: DanmakuPreferencesStore,
    subtitleChoices: List<ResolvedTrackChoice>,
    compactVideoHeight: Boolean,
    safePlayerInsets: WindowInsets,
    showRotation: Boolean = true,
    menuOverlayVisible: Boolean = false,
    queuePillFocus: FocusRequester = remember { FocusRequester() },
    subtitlePillFocus: FocusRequester = remember { FocusRequester() },
    audioPillFocus: FocusRequester = remember { FocusRequester() },
    morePillFocus: FocusRequester = remember { FocusRequester() },
    upFocusTarget: FocusRequester = remember { FocusRequester() },
    onSelectTvAction: (TvPlayerActionSlot) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val configuration = LocalConfiguration.current
    val isTelevision = rememberIsTelevision()
    val compact = configuration.orientation != Configuration.ORIENTATION_LANDSCAPE || configuration.screenWidthDp < 600
    Column(modifier = modifier.fillMaxWidth()
        .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.72f))))
        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal))
        .padding(horizontal = 20.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(if (isTelevision) 6.dp else 4.dp)) {
        if (isTelevision) {
            val ui = controller.ui
            val request = controller.request
            val hasQueue = request.canAdvanceEpisodes && controller.session.videoQueue.size > 1
            val showTrackActions = !request.blurayMenuMode && !menuOverlayVisible
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .focusProperties {
                        up = upFocusTarget
                        down = FocusRequester.Cancel
                    }
                    .focusGroup(),
                horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (showTrackActions) {
                    if (hasQueue) {
                        VideoTvActionPillButton(
                            icon = Icons.AutoMirrored.Rounded.FormatListBulleted,
                            label = if (request.partGroupId != null) "选段" else "选集",
                            modifier = Modifier
                                .focusRequester(queuePillFocus)
                                .focusProperties { left = FocusRequester.Cancel },
                            onClick = {
                                onSelectTvAction(TvPlayerActionSlot.Queue)
                                ui.showQueueSheet = true
                                ui.bumpInteraction()
                            },
                        )
                    }
                    VideoTvActionPillButton(
                        icon = Icons.Rounded.ClosedCaption,
                        label = "字幕",
                        modifier = Modifier
                            .focusRequester(subtitlePillFocus)
                            .focusProperties { if (!hasQueue) left = FocusRequester.Cancel },
                        onClick = {
                            onSelectTvAction(TvPlayerActionSlot.Subtitle)
                            ui.showSubtitleSheet = true
                            ui.bumpInteraction()
                        },
                    )
                    VideoTvActionPillButton(
                        icon = Icons.Rounded.GraphicEq,
                        label = "音轨",
                        modifier = Modifier.focusRequester(audioPillFocus),
                        onClick = {
                            onSelectTvAction(TvPlayerActionSlot.Audio)
                            ui.showAudioTrackSheet = true
                            ui.bumpInteraction()
                        },
                    )
                }
                VideoTvActionPillButton(
                    icon = Icons.Rounded.MoreHoriz,
                    label = "更多",
                    modifier = Modifier
                        .focusRequester(morePillFocus)
                        .focusProperties {
                            if (!showTrackActions) left = FocusRequester.Cancel
                            right = FocusRequester.Cancel
                        },
                    onClick = {
                        onSelectTvAction(TvPlayerActionSlot.More)
                        ui.bumpInteraction()
                        ui.showTopMoreMenu = true
                    },
                )
            }
            VideoTimelineRow(controller, Modifier.fillMaxWidth())
        } else if (compact) {
            VideoTimelineRow(controller, Modifier.fillMaxWidth())
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Spacer(Modifier.weight(1f))
                VideoUtilityButtons(controller, showRotation)
            }
        } else {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Spacer(Modifier.width(50.dp))
                VideoTimelineRow(controller, Modifier.weight(1f))
                Spacer(Modifier.width(8.dp))
                VideoUtilityButtons(controller, showRotation)
            }
        }
    }
}

/** TV 端进度条正上方的光学玻璃胶囊功能按钮（聚焦纯白实底黑字微放大，与全站 TV 胶囊风格统一）。 */
@Composable
private fun VideoTvActionPillButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val reduceMotion = rememberReduceMotion()
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused && !reduceMotion) 1.06f else 1f,
        animationSpec = if (reduceMotion) tween(0) else spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "tv_player_pill_scale",
    )
    val bgColor by animateColorAsState(
        targetValue = if (focused) Color.White else Color(0xA6161922),
        animationSpec = tween(if (reduceMotion) 0 else 130),
        label = "tv_player_pill_bg",
    )
    val fgColor = if (focused) Color(0xFF0A0C12) else Color.White
    val borderColor = if (focused) Color.White else Color.White.copy(alpha = 0.22f)
    Row(
        modifier = modifier
            .zIndex(if (focused) 3f else 0f)
            .height(36.dp)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .shadow(if (focused) 14.dp else 0.dp, CircleShape, ambientColor = Color.Black, spotColor = Color.Black)
            .clip(CircleShape)
            .background(bgColor)
            .border(0.9.dp, borderColor, CircleShape)
            .onFocusChanged { focused = it.isFocused || it.hasFocus }
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = fgColor,
            modifier = Modifier.size(16.dp),
        )
        Text(
            text = label,
            color = fgColor,
            fontSize = 13.sp,
            fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/** 当前时间、可拖动进度和总时长始终保持在同一行。 */
@Composable
private fun VideoTimelineRow(controller: PlayerRuntimeController, modifier: Modifier = Modifier) {
    val ui = controller.ui
    val timeline = MultipartPlaybackTimeline.from(controller.request, controller.session.durationMs)
    val duration = timeline?.durationMs ?: controller.session.durationMs
    val position = if (ui.draggingProgress >= 0) (ui.draggingProgress * duration).toLong() else controller.session.positionMs + (timeline?.offsetMs ?: 0)
    val end = if (ui.showRemainingTime) "-${formatDurationMs((duration - position).coerceAtLeast(0))}" else formatDurationMs(duration)
    val isTelevision = rememberIsTelevision()
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(formatDurationMs(position), color = Color.White, fontSize = 12.sp)
        VideoChapterTimeline(controller, Modifier.weight(1f))
        Text(end, color = Color.White, fontSize = 12.sp, modifier = Modifier.focusProperties { canFocus = !isTelevision }.clickable { ui.showRemainingTime = !ui.showRemainingTime; ui.bumpInteraction() })
    }
}

/** 底部仅保留剧集切换（多集时）、选集和方向切换；字幕、音轨与小窗移至顶栏右上角。 */
@Composable
private fun VideoUtilityButtons(controller: PlayerRuntimeController, showRotation: Boolean = true) {
    val ui = controller.ui
    val activity = controller.context as? Activity
    val landscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
    val hasQueue = controller.request.canAdvanceEpisodes && controller.session.videoQueue.size > 1
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        if (hasQueue) {
            VideoIconButton(
                Icons.Rounded.SkipPrevious,
                "上一集",
                {
                    controller.switchVideoEpisode(controller.request.queueIndex - 1)
                    ui.bumpInteraction()
                },
                enabled = controller.hasPrevVideoEpisode,
            )
            VideoIconButton(
                Icons.Rounded.SkipNext,
                "下一集",
                {
                    controller.switchVideoEpisode(controller.request.queueIndex + 1)
                    ui.bumpInteraction()
                },
                enabled = controller.hasNextVideoEpisode,
            )
            VideoIconButton(
                Icons.AutoMirrored.Rounded.FormatListBulleted,
                if (controller.request.partGroupId != null) "选段" else "选集",
                { ui.showQueueSheet = true; ui.bumpInteraction() },
            )
        }
        if (showRotation) {
            VideoIconButton(Icons.Rounded.ScreenRotation, "切换横竖屏", {
                activity?.requestedOrientation = if (landscape) {
                    ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                } else {
                    ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                }
                ui.bumpInteraction()
            })
        }
    }
}

/** 播放器首帧加载态：用当前条目的横屏剧照做背景，中央播放品牌标志的柔边填充点亮动画。 */
@Composable
private fun PlayerLoadingOverlay(
    artworkUrl: String?,
    modifier: Modifier = Modifier,
) {
    Box(modifier = modifier) {
        if (!artworkUrl.isNullOrBlank()) {
            AsyncImage(
                model = artworkUrl,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        listOf(
                            Color.Black.copy(alpha = 0.58f),
                            Color.Black.copy(alpha = 0.8f),
                            Color.Black.copy(alpha = 0.92f),
                        ),
                    ),
                ),
        )
        BrandMarkFillLoader(
            modifier = Modifier
                .align(Alignment.Center)
                .size(132.dp),
        )
    }
}

/** 品牌标志填充点亮：底图压暗，亮部自上而下带柔边推进，填满后停顿再循环。 */
@Composable
private fun BrandMarkFillLoader(modifier: Modifier = Modifier) {
    val progress = remember { Animatable(0f) }
    LaunchedEffect(Unit) {
        while (true) {
            progress.snapTo(0f)
            progress.animateTo(1f, animationSpec = tween(durationMillis = 2100))
            delay(420)
        }
    }
    val painter = painterResource(R.drawable.player_brand_mark)
    Box(modifier = modifier) {
        Image(
            painter = painter,
            contentDescription = null,
            modifier = Modifier.fillMaxSize(),
            alpha = 0.3f,
        )
        // 多层裁剪叠加形成约 16% 高度的柔边过渡，避免硬切。
        listOf(0.00f to 0.2f, 0.04f to 0.4f, 0.08f to 0.6f, 0.12f to 0.8f, 0.16f to 1f).forEach { (lag, a) ->
            Image(
                painter = painter,
                contentDescription = null,
                alpha = a,
                modifier = Modifier
                    .fillMaxSize()
                    .drawWithContent {
                        val h = size.height * (progress.value - lag).coerceIn(0f, 1f)
                        if (h > 0f) {
                            clipRect(bottom = h) { this@drawWithContent.drawContent() }
                        }
                    },
            )
        }
    }
}

/** 下一集提示卡不改变中央快进按钮语义。 */
@kotlin.OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun VideoUpNextCardOverlay(
    visible: Boolean,
    nextEpisode: MediaPlaybackRequest?,
    controlsVisible: Boolean,
    compactVideoHeight: Boolean,
    safePlayerInsets: WindowInsets,
    primaryFocusRequester: FocusRequester? = null,
    upFocusTarget: FocusRequester? = null,
    downFocusTarget: FocusRequester? = null,
    onPlayNextNow: () -> Unit,
    onCancelUpNext: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val reduceMotion = rememberReduceMotion()
    val isTelevision = rememberIsTelevision()
    AnimatedVisibility(
        visible = visible,
        enter = if (reduceMotion) EnterTransition.None else fadeIn(tween(220)) + slideInVertically(tween(220)) { it / 2 },
        exit = if (reduceMotion) ExitTransition.None else fadeOut(tween(180)) + slideOutVertically(tween(180)) { it / 2 },
        modifier = modifier
            .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Bottom + WindowInsetsSides.End))
            .padding(
                end = 20.dp,
                bottom = when {
                    controlsVisible && isTelevision -> 134.dp
                    controlsVisible && compactVideoHeight -> 110.dp
                    controlsVisible -> 148.dp
                    else -> 28.dp
                },
            ),
    ) {
        nextEpisode?.let { nextEp ->
            Surface(
                shape = RoundedCornerShape(20.dp),
                color = Color(0xE0161A26),
                shadowElevation = 12.dp,
                modifier = Modifier
                    .widthIn(max = 320.dp)
                    .border(0.9.dp, Color.White.copy(alpha = 0.18f), RoundedCornerShape(20.dp)),
            ) {
                Column(
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 13.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        text = "即将播放下一集 · ${nextEp.title}",
                        color = Color.White,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Row(
                        modifier = if (isTelevision && (upFocusTarget != null || downFocusTarget != null)) {
                            Modifier.focusProperties {
                                if (upFocusTarget != null) up = upFocusTarget
                                if (downFocusTarget != null) down = downFocusTarget
                            }
                        } else {
                            Modifier
                        },
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Surface(
                            onClick = onPlayNextNow,
                            shape = CircleShape,
                            color = colors.accent,
                            modifier = Modifier
                                .then(if (primaryFocusRequester != null) Modifier.focusRequester(primaryFocusRequester) else Modifier)
                                .remoteFocusHighlight(CircleShape, fillOnFocus = false),
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 7.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Icon(Icons.Rounded.PlayArrow, contentDescription = null, tint = colors.primaryButtonFg, modifier = Modifier.size(16.dp))
                                Text("立即播放", color = colors.primaryButtonFg, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                            }
                        }
                        Surface(
                            onClick = onCancelUpNext,
                            shape = CircleShape,
                            color = Color.White.copy(alpha = 0.14f),
                            modifier = Modifier.remoteFocusHighlight(CircleShape),
                        ) {
                            Text(
                                text = "取消",
                                color = Color.White.copy(alpha = 0.90f),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 7.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

/** 视频播放器右侧小巧半透明滑出抽屉（横竖屏均紧凑贴边，不遮挡半屏画面）。 */
@kotlin.OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun VideoRightSideDrawer(
    visible: Boolean,
    title: String,
    safePlayerInsets: WindowInsets,
    onDismiss: () -> Unit,
    scrimAlpha: Float = 0.28f,
    widthOverride: Dp? = null,
    bottomPadding: Dp = 10.dp,
    initialFocusRequester: FocusRequester? = null,
    focusResetKey: Any = Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    val cfg = LocalConfiguration.current
    val isLandscape = cfg.orientation == Configuration.ORIENTATION_LANDSCAPE
    val panelWidth = widthOverride ?: if (isLandscape) {
        (cfg.screenWidthDp * 0.36f).dp.coerceIn(236.dp, 296.dp)
    } else {
        (cfg.screenWidthDp * 0.74f).dp.coerceIn(232.dp, 296.dp)
    }
    val maxPanelHeight = (cfg.screenHeightDp - 28).coerceAtLeast(180).dp
    val isTelevision = rememberIsTelevision()
    val reduceMotion = rememberReduceMotion()
    val closeFocus = remember { FocusRequester() }

    AnimatedVisibility(
        visible = visible,
        enter = if (reduceMotion) EnterTransition.None else fadeIn(tween(180)),
        exit = if (reduceMotion) ExitTransition.None else fadeOut(tween(150)),
        modifier = Modifier.fillMaxSize(),
    ) {
        LaunchedEffect(visible, isTelevision, focusResetKey) {
            if (visible && isTelevision) {
                androidx.compose.runtime.withFrameNanos { }
                val primaryFocused = initialFocusRequester?.let { req ->
                    runCatching { req.requestFocus(); true }.getOrDefault(false)
                } ?: false
                if (!primaryFocused) {
                    androidx.compose.runtime.withFrameNanos { }
                    val retryFocused = initialFocusRequester?.let { req ->
                        runCatching { req.requestFocus(); true }.getOrDefault(false)
                    } ?: false
                    if (!retryFocused) {
                        runCatching { closeFocus.requestFocus() }
                    }
                }
            }
        }
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = scrimAlpha))
                .then(if (isTelevision) Modifier.focusProperties { canFocus = false } else Modifier)
                .clickable(
                    interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                    indication = null,
                    onClick = onDismiss,
                ),
            contentAlignment = Alignment.CenterEnd,
        ) {
            AnimatedVisibility(
                visible = visible,
                enter = if (reduceMotion) EnterTransition.None else slideInHorizontally(tween(220)) { it } + fadeIn(tween(160)),
                exit = if (reduceMotion) ExitTransition.None else slideOutHorizontally(tween(170)) { it } + fadeOut(tween(120)),
            ) {
                Surface(
                    shape = RoundedCornerShape(18.dp),
                    color = Color(0xEB141822),
                    border = BorderStroke(1.dp, Color.White.copy(alpha = 0.14f)),
                    modifier = Modifier
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.End + WindowInsetsSides.Vertical))
                        .padding(end = 10.dp, top = 10.dp, bottom = bottomPadding)
                        .width(panelWidth)
                        .heightIn(max = maxPanelHeight)
                        .then(if (isTelevision) Modifier.focusProperties { canFocus = false } else Modifier)
                        .clickable(
                            interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                            indication = null,
                            onClick = {},
                        ),
                ) {
                    Column(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 12.dp)
                            .then(if (isTelevision) Modifier.focusProperties {
                                // 关闭动画期间放行退出，使播放器能重新接管焦点。
                                exit = { if (visible) FocusRequester.Cancel else FocusRequester.Default }
                            }.focusGroup() else Modifier),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 2.dp, vertical = if (isTelevision) 2.dp else 0.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = title,
                                color = Color.White,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                            if (!isTelevision) {
                                IconButton(
                                    onClick = onDismiss,
                                    modifier = Modifier.remoteFocusHighlight(CircleShape),
                                ) {
                                    Icon(
                                        Icons.Rounded.Close,
                                        contentDescription = "关闭",
                                        tint = Color.White.copy(alpha = 0.72f),
                                        modifier = Modifier.size(16.dp),
                                    )
                                }
                            } else if (initialFocusRequester == null) {
                                // 抽屉完全无选项时保留不可见焦点落点，确保遥控器返回键稳定关闭抽屉。
                                Box(modifier = Modifier.size(1.dp).focusRequester(closeFocus).focusable())
                            }
                        }
                        content()
                    }
                }
            }
        }
    }
}

/** 章节右侧抽屉：与 iOS 对齐，横竖屏一屏完整显示 5 个 16:9 章节，更多章节在抽屉内滚动。 */
@Composable
private fun VideoChapterRightDrawer(
    visible: Boolean,
    chapters: List<PlaybackChapterDto>,
    positionMs: Long,
    durationMs: Long,
    safePlayerInsets: WindowInsets,
    onSelectChapter: (PlaybackChapterDto) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val isLandscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
    val visibleChapters = chapters.filter { it.startMs >= 0 && (durationMs <= 0 || it.startMs < durationMs) }
    val current = visibleChapters.lastOrNull { it.startMs <= positionMs }
    val currentIndex = current?.let { visibleChapters.indexOf(it) } ?: -1
    // MP 本地/盘内章节通常没有缩略图，直接使用紧凑的无图列表，不保留灰色占位。
    val showThumbnails = visibleChapters.any { !it.imageUrl.isNullOrBlank() }
    val listState = rememberLazyListState()
    // 打开时把当前章节置顶，后面的章节紧接着可见；前 3 个章节仍从顶部开始。
    LaunchedEffect(visible) {
        if (!visible) return@LaunchedEffect
        listState.scrollToItem(if (currentIndex > 2) currentIndex else 0)
    }
    // 顶部保持 34dp；横屏行高 44dp、底部留 33dp，保留标题与「共 N 个 · 当前第 M 个」行。
    val rowPadding = if (isLandscape) 1.dp else 3.dp
    val initialChapterFocus = remember { FocusRequester() }
    val initialFocusIndex = if (currentIndex in visibleChapters.indices) currentIndex else 0
    VideoRightSideDrawer(
        visible = visible,
        title = "章节",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
        scrimAlpha = 0f,
        widthOverride = if (isLandscape) 252.dp else null,
        bottomPadding = if (isLandscape) 33.dp else 10.dp,
        initialFocusRequester = if (visibleChapters.isNotEmpty()) initialChapterFocus else null,
    ) {
        Text(
            text = if (currentIndex >= 0) "共 ${visibleChapters.size} 个 · 当前第 ${currentIndex + 1} 个" else "共 ${visibleChapters.size} 个",
            color = Color.White.copy(alpha = 0.55f),
            fontSize = 11.sp,
            modifier = Modifier.padding(horizontal = 2.dp),
        )
        // 横屏 5×44dp、竖屏 5×48dp：固定一屏 5 个章节，其余在抽屉内滚动。
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxWidth().heightIn(max = if (isLandscape) 228.dp else 248.dp).weight(1f, fill = false),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            itemsIndexed(visibleChapters) { index, chapter ->
                val isCurrent = chapter == current
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .then(if (index == initialFocusIndex) Modifier.focusRequester(initialChapterFocus) else Modifier)
                        .clip(RoundedCornerShape(11.dp))
                        .background(if (isCurrent) colors.accent.copy(alpha = 0.14f) else Color.White.copy(alpha = 0.06f))
                        .remoteFocusHighlight(RoundedCornerShape(11.dp))
                        .clickable { onSelectChapter(chapter) }
                        .padding(horizontal = 8.dp, vertical = if (showThumbnails) rowPadding else 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (showThumbnails) {
                        Box(
                            modifier = Modifier
                                .size(width = 74.dp, height = 42.dp)
                                .clip(RoundedCornerShape(6.dp))
                                .background(Color.White.copy(alpha = 0.08f)),
                            contentAlignment = Alignment.Center,
                        ) {
                            if (!chapter.imageUrl.isNullOrBlank()) {
                                AsyncImage(
                                    model = chapter.imageUrl,
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            }
                        }
                    }
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(1.dp),
                    ) {
                        Text(
                            text = chapter.title.ifBlank { "章节 ${index + 1}" },
                            color = if (isCurrent) colors.accent else Color.White,
                            fontSize = 13.sp,
                            fontWeight = if (isCurrent) FontWeight.SemiBold else FontWeight.Normal,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = formatDurationMs(chapter.startMs),
                            color = colors.textSecondary,
                            fontSize = 11.sp,
                        )
                    }
                    if (isCurrent) {
                        Icon(
                            Icons.Rounded.PlayArrow,
                            contentDescription = null,
                            tint = colors.accent,
                            modifier = Modifier.size(16.dp),
                        )
                    }
                }
            }
        }
    }
}

/** 选集行展示信息：S01E01 标签 + 去掉剧名后的分集名。 */
internal data class EpisodeRowMeta(val label: String?, val name: String)

private val EPISODE_TITLE_PATTERN = Regex(
    """^\s*(.*?)\s*(S\d{1,2}\s*E\d{1,3}|E\d{1,3})\s*(?:[·•\-–—:|｜]\s*)?(.*)$""",
    RegexOption.IGNORE_CASE,
)

/** 解析标题里的剧名 / 季集号 / 集名；供选集行与播放器标题复用。 */
internal fun episodeRowMeta(request: MediaPlaybackRequest): EpisodeRowMeta {
    val matched = EPISODE_TITLE_PATTERN.find(request.title)
    val label = when {
        request.seasonNumber != null && request.episodeNumber != null ->
            "S%02dE%02d".format(request.seasonNumber, request.episodeNumber)
        matched != null -> matched.groupValues[2].replace(" ", "").uppercase()
        else -> null
    }
    val name = matched?.groupValues?.get(3)?.trim()
        ?.takeIf { it.isNotBlank() }
        ?: request.title.trim()
    return EpisodeRowMeta(label, name)
}

/** 播放器左上角标题：剧名 + S01E01 + 集名，剧名缺失时用标题里的前缀兜底。 */
internal fun playerHeaderTitle(request: MediaPlaybackRequest): String {
    val meta = episodeRowMeta(request)
    val label = meta.label ?: return request.title
    val matched = EPISODE_TITLE_PATTERN.find(request.title)
    val series = request.seriesName?.takeIf { it.isNotBlank() }
        ?: matched?.groupValues?.get(1)?.trim()
            ?.trimEnd('·', '-', ':', '：', '|', '｜', ' ')
            ?.takeIf { it.isNotBlank() }
        ?: request.title
    val name = meta.name.takeIf { it.isNotBlank() && it != series && it != request.title }
    return listOfNotNull(series, label, name).joinToString(" · ")
}

/** 展示原有播放队列，分卷条目使用选段标题并保留后续剧集。 */
@Composable
private fun VideoQueueRightDrawer(
    visible: Boolean,
    request: MediaPlaybackRequest,
    safePlayerInsets: WindowInsets,
    onSelectEpisode: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val list = request.queue.ifEmpty { listOf(request) }
    val listState = rememberLazyListState()
    // 打开选集时把当前集滚到视口中间，方便直接选上一集/下一集。
    LaunchedEffect(visible, request.queueIndex, list.size) {
        if (!visible || list.isEmpty()) return@LaunchedEffect
        val target = request.queueIndex.coerceIn(list.indices)
        listState.scrollToItem(target)
        val layoutInfo = listState.layoutInfo
        val item = layoutInfo.visibleItemsInfo.firstOrNull { it.index == target } ?: return@LaunchedEffect
        val viewportCenter = (layoutInfo.viewportStartOffset + layoutInfo.viewportEndOffset) / 2
        val itemCenter = item.offset + item.size / 2
        val delta = itemCenter - viewportCenter
        if (delta != 0) listState.scrollBy(delta.toFloat())
    }
    val initialEpisodeFocus = remember { FocusRequester() }
    val initialEpisodeIdx = request.queueIndex.coerceIn(list.indices)
    VideoRightSideDrawer(
        visible = visible,
        title = "${if (request.partGroupId != null) "选段" else "选集"} (${list.size})",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
        initialFocusRequester = if (list.isNotEmpty()) initialEpisodeFocus else null,
    ) {
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            itemsIndexed(list) { idx, ep ->
                val current = idx == request.queueIndex
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .then(if (idx == initialEpisodeIdx) Modifier.focusRequester(initialEpisodeFocus) else Modifier)
                        .clip(RoundedCornerShape(11.dp))
                        .background(if (current) Color(0x384DD0E1) else Color.White.copy(alpha = 0.06f))
                        .remoteFocusHighlight(RoundedCornerShape(11.dp))
                        .clickable { onSelectEpisode(idx) }
                        .padding(horizontal = 8.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    // 分集剧照：优先取队列项的 artworkUrl，缺图时用播放占位。
                    Box(
                        modifier = Modifier
                            .width(64.dp)
                            .aspectRatio(16f / 9f)
                            .clip(RoundedCornerShape(6.dp))
                            .background(Color.White.copy(alpha = 0.08f)),
                        contentAlignment = Alignment.Center,
                    ) {
                        val thumb = ep.artworkUrl
                        if (!thumb.isNullOrBlank()) {
                            AsyncImage(
                                model = thumb,
                                contentDescription = ep.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Icon(
                                Icons.Rounded.PlayArrow,
                                contentDescription = null,
                                tint = Color.White.copy(alpha = 0.35f),
                                modifier = Modifier.size(16.dp),
                            )
                        }
                    }
                    // 用 S01E01 替代剧名，集名占用更多横向空间；视频不再显示服务器信息。
                    val rowMeta = episodeRowMeta(ep)
                    Column(modifier = Modifier.weight(1f)) {
                        if (rowMeta.label != null) {
                            Text(
                                text = rowMeta.label,
                                color = if (current) Color(0xFF4DD0E1) else Color.White.copy(alpha = 0.56f),
                                fontSize = 10.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 1,
                            )
                        }
                        Text(
                            text = rowMeta.name,
                            color = Color.White,
                            fontSize = 13.sp,
                            fontWeight = if (current) FontWeight.SemiBold else FontWeight.Normal,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (ep.isAudio && ep.subtitle.isNotBlank()) {
                            Text(ep.subtitle, color = Color.White.copy(alpha = 0.58f), fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                    if (current) {
                        Icon(Icons.Rounded.GraphicEq, contentDescription = null, tint = Color(0xFF4DD0E1), modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

/** 播放器底部选集栏的 20 集区间描述（复用共享分段模型）。 */
internal typealias PlayerEpisodeRange = EpisodeRangeChunk

internal const val PLAYER_EPISODE_RANGE_SIZE = DEFAULT_EPISODE_RANGE_SIZE

/** 超过 20 集时按 20 集分段，不足或等于 20 集直接平铺不显示区间条。 */
internal fun buildPlayerEpisodeRanges(episodes: List<MediaPlaybackRequest>): List<PlayerEpisodeRange> =
    buildEpisodeRangeChunks(episodes, PLAYER_EPISODE_RANGE_SIZE) { it.episodeNumber }

/** 返回指定队列下标所在的选集区间下标。 */
internal fun playerRangeIndexForEpisode(ranges: List<PlayerEpisodeRange>, episodeIndex: Int): Int =
    episodeRangeIndexFor(ranges, episodeIndex)

private val PLAYER_EP_PREFIX_REGEX = Regex(
    """^(?:第\s*\d+\s*集|EP?\s*\d+|S\d{1,2}\s*E\d{1,3})\s*(?:[·•\-–—:|｜]\s*)?""",
    RegexOption.IGNORE_CASE,
)

/** 为播放器底部影院风选集卡生成集号眉标与去重后的纯集名。 */
internal fun formatPlayerEpisodeCardMeta(
    episode: MediaPlaybackRequest,
    globalIndex: Int,
    isPart: Boolean,
): Pair<String, String> {
    if (isPart) {
        val label = "第 ${globalIndex + 1} 段"
        return label to episode.title.trim().ifBlank { label }
    }
    val rowMeta = episodeRowMeta(episode)
    val epNum = episode.episodeNumber?.takeIf { it > 0 }
    val eyebrow = when {
        epNum != null -> "第 $epNum 集"
        rowMeta.label != null -> rowMeta.label
        else -> "第 ${globalIndex + 1} 集"
    }
    val cleanedName = PLAYER_EP_PREFIX_REGEX.replaceFirst(rowMeta.name.trim(), "").trim()
    val title = cleanedName.ifBlank { rowMeta.name.trim().ifBlank { eyebrow } }
    return eyebrow to title
}

/** TV 端底部影院风选集栏（方案 A）：半透明底部渐变 + 20 集区间胶囊 + 16:9 剧照横滑卡片。 */
@kotlin.OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun VideoTvBottomEpisodeShelf(
    visible: Boolean,
    request: MediaPlaybackRequest,
    positionMs: Long,
    durationMs: Long,
    safePlayerInsets: WindowInsets,
    onSelectEpisode: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val list = request.queue.ifEmpty { listOf(request) }
    val isPart = request.partGroupId != null
    val safeQueueIndex = request.queueIndex.coerceIn(list.indices)
    val ranges = remember(list) { buildPlayerEpisodeRanges(list) }
    var selectedRangeIndex by remember(list, request.queueIndex) {
        mutableIntStateOf(playerRangeIndexForEpisode(ranges, safeQueueIndex))
    }
    var focusedRangeIndex by remember(list, request.queueIndex) {
        mutableIntStateOf(playerRangeIndexForEpisode(ranges, safeQueueIndex))
    }
    val safeRangeIndex = if (ranges.isNotEmpty()) selectedRangeIndex.coerceIn(ranges.indices) else 0
    val activeRange = ranges.getOrNull(safeRangeIndex)
    val rangeStart = activeRange?.startIndex ?: 0
    val rangeEnd = activeRange?.endExclusive ?: list.size
    val visibleEpisodes = remember(list, rangeStart, rangeEnd) {
        if (list.isEmpty()) emptyList() else list.subList(rangeStart.coerceIn(0, list.size), rangeEnd.coerceIn(0, list.size))
    }

    val rangeRowState = rememberLazyListState()
    val episodeRowState = rememberLazyListState()
    val fallbackFocus = remember { FocusRequester() }
    val rangeFocusRequesters = remember(ranges.size) { List(ranges.size) { FocusRequester() } }
    val episodeFocusRequesters = remember(visibleEpisodes.size) { List(visibleEpisodes.size) { FocusRequester() } }

    // 区间胶囊焦点停稳 220ms 后自动切换区间，兼顾快滑流畅度与零误触。
    LaunchedEffect(visible, focusedRangeIndex, ranges.size) {
        if (!visible || ranges.isEmpty()) return@LaunchedEffect
        val target = focusedRangeIndex.coerceIn(ranges.indices)
        if (target == selectedRangeIndex) return@LaunchedEffect
        delay(220L)
        selectedRangeIndex = target
    }

    // 切换区间时将分集栏重置至当前播放集（若在该区间）或首集。
    var initializedForOpen by remember { mutableStateOf(false) }
    LaunchedEffect(visible, safeRangeIndex) {
        if (!visible) {
            initializedForOpen = false
            return@LaunchedEffect
        }
        if (!initializedForOpen) return@LaunchedEffect
        if (visibleEpisodes.isEmpty()) return@LaunchedEffect
        val localTarget = if (safeQueueIndex in rangeStart until rangeEnd) {
            (safeQueueIndex - rangeStart).coerceIn(visibleEpisodes.indices)
        } else {
            0
        }
        episodeRowState.scrollToItem(localTarget)
    }

    // 打开选集栏时直接定位到正在播放的集并居中聚焦，零冗余跳转。
    LaunchedEffect(visible, request.queueIndex, list.size) {
        if (!visible) return@LaunchedEffect
        val targetRange = playerRangeIndexForEpisode(ranges, safeQueueIndex)
        selectedRangeIndex = targetRange
        focusedRangeIndex = targetRange
        val start = ranges.getOrNull(targetRange)?.startIndex ?: 0
        val end = ranges.getOrNull(targetRange)?.endExclusive ?: list.size
        val localTarget = (safeQueueIndex - start).coerceIn(0, (end - start - 1).coerceAtLeast(0))
        if (ranges.isNotEmpty()) {
            rangeRowState.scrollToItem(targetRange)
        }
        if (end > start) {
            episodeRowState.scrollToItem(localTarget)
            androidx.compose.runtime.withFrameNanos { }
            val layoutInfo = episodeRowState.layoutInfo
            val item = layoutInfo.visibleItemsInfo.firstOrNull { it.index == localTarget }
            if (item != null) {
                val viewportCenter = (layoutInfo.viewportStartOffset + layoutInfo.viewportEndOffset) / 2
                val itemCenter = item.offset + item.size / 2
                val delta = itemCenter - viewportCenter
                if (delta != 0) episodeRowState.scrollBy(delta.toFloat())
            }
            androidx.compose.runtime.withFrameNanos { }
            val focused = episodeFocusRequesters.getOrNull(localTarget)?.let { req ->
                runCatching { req.requestFocus(); true }.getOrDefault(false)
            } ?: false
            if (!focused) {
                androidx.compose.runtime.withFrameNanos { }
                episodeFocusRequesters.getOrNull(localTarget)?.let { runCatching { it.requestFocus() } }
            }
        } else {
            androidx.compose.runtime.withFrameNanos { }
            runCatching { fallbackFocus.requestFocus() }
        }
        initializedForOpen = true
    }

    val currentEp = list.getOrNull(safeQueueIndex)
    val currentSummary = currentEp?.let {
        val (eyebrow, title) = formatPlayerEpisodeCardMeta(it, safeQueueIndex, isPart)
        if (title == eyebrow) eyebrow else "$eyebrow · $title"
    }.orEmpty()

    val reduceMotion = rememberReduceMotion()
    AnimatedVisibility(
        visible = visible,
        enter = if (reduceMotion) EnterTransition.None else fadeIn(tween(180)),
        exit = if (reduceMotion) ExitTransition.None else fadeOut(tween(150)),
        modifier = Modifier.fillMaxSize(),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .focusProperties { canFocus = false },
            contentAlignment = Alignment.BottomCenter,
        ) {
            AnimatedVisibility(
                visible = visible,
                enter = if (reduceMotion) EnterTransition.None else slideInVertically(tween(220)) { it / 2 } + fadeIn(tween(160)),
                exit = if (reduceMotion) ExitTransition.None else slideOutVertically(tween(170)) { it / 2 } + fadeOut(tween(120)),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(
                            Brush.verticalGradient(
                                listOf(
                                    Color.Transparent,
                                    Color(0xCC07090F),
                                    Color(0xF507090F),
                                ),
                            ),
                        )
                        .onPreviewKeyEvent { keyEvent ->
                            if (keyEvent.key == Key.Back || keyEvent.key == Key.Escape) {
                                if (keyEvent.type == KeyEventType.KeyUp) onDismiss()
                                true
                            } else {
                                false
                            }
                        }
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal))
                        .padding(top = 40.dp, bottom = 18.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 36.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Text(
                                text = if (isPart) "选段" else "选集",
                                color = Color.White,
                                fontSize = 18.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                            Text(
                                text = if (isPart) "共 ${list.size} 段" else "共 ${list.size} 集",
                                color = Color.White.copy(alpha = 0.72f),
                                fontSize = 12.5.sp,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(Color.White.copy(alpha = 0.12f))
                                    .padding(horizontal = 9.dp, vertical = 3.dp),
                            )
                        }
                        if (currentSummary.isNotBlank()) {
                            Text(
                                text = "正在播放 · $currentSummary",
                                color = Color(0xFF4DD0E1),
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.Medium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.widthIn(max = 420.dp),
                            )
                        }
                    }

                    if (ranges.isNotEmpty()) {
                        LazyRow(
                            state = rangeRowState,
                            modifier = Modifier
                                .fillMaxWidth()
                                .focusProperties {
                                    enter = {
                                        if (rangeRowState.layoutInfo.visibleItemsInfo.any { it.index == safeRangeIndex }) {
                                            rangeFocusRequesters.getOrNull(safeRangeIndex) ?: FocusRequester.Default
                                        } else {
                                            FocusRequester.Default
                                        }
                                    }
                                }
                                .focusGroup(),
                            contentPadding = PaddingValues(horizontal = 36.dp, vertical = 2.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            itemsIndexed(ranges, key = { _, r -> "${r.startIndex}_${r.label}" }) { idx, range ->
                                TvBottomShelfRangePill(
                                    label = range.label,
                                    selected = idx == safeRangeIndex,
                                    modifier = Modifier
                                        .focusRequester(rangeFocusRequesters[idx])
                                        .focusProperties {
                                            if (idx == 0) left = FocusRequester.Cancel
                                            if (idx == ranges.lastIndex) right = FocusRequester.Cancel
                                            up = FocusRequester.Cancel
                                        },
                                    onFocused = { focusedRangeIndex = idx },
                                    onClick = {
                                        focusedRangeIndex = idx
                                        selectedRangeIndex = idx
                                    },
                                )
                            }
                        }
                    }

                    if (visibleEpisodes.isEmpty()) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(140.dp)
                                .focusRequester(fallbackFocus)
                                .focusable(),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("暂无可切换分集", color = Color.White.copy(alpha = 0.65f), fontSize = 14.sp)
                        }
                    } else {
                        LazyRow(
                            state = episodeRowState,
                            modifier = Modifier
                                .fillMaxWidth()
                                .focusProperties {
                                    enter = {
                                        val preferredLocal = if (safeQueueIndex in rangeStart until rangeEnd) {
                                            (safeQueueIndex - rangeStart).coerceIn(visibleEpisodes.indices)
                                        } else {
                                            0
                                        }
                                        if (episodeRowState.layoutInfo.visibleItemsInfo.any { it.index == preferredLocal }) {
                                            episodeFocusRequesters.getOrNull(preferredLocal) ?: FocusRequester.Default
                                        } else {
                                            FocusRequester.Default
                                        }
                                    }
                                }
                                .focusGroup(),
                            contentPadding = PaddingValues(horizontal = 36.dp, vertical = 8.dp),
                            horizontalArrangement = Arrangement.spacedBy(16.dp),
                        ) {
                            itemsIndexed(
                                visibleEpisodes,
                                key = { localIdx, ep -> "${rangeStart + localIdx}_${ep.itemId.ifBlank { ep.title }}" },
                            ) { localIdx, ep ->
                                val globalIdx = rangeStart + localIdx
                                val isCurrent = globalIdx == safeQueueIndex
                                val (eyebrow, cleanTitle) = formatPlayerEpisodeCardMeta(ep, globalIdx, isPart)
                                val epDurMs = when {
                                    isCurrent && durationMs > 0L -> durationMs
                                    ep.episodeDurationMs > 0L -> ep.episodeDurationMs
                                    (ep.partDurationMs ?: 0L) > 0L -> ep.partDurationMs ?: 0L
                                    else -> 0L
                                }
                                val progressFraction = when {
                                    isCurrent && durationMs > 0L -> (positionMs.toFloat() / durationMs.toFloat()).coerceIn(0.03f, 1f)
                                    ep.resumePositionMs > 0L && epDurMs > 0L -> (ep.resumePositionMs.toFloat() / epDurMs.toFloat()).coerceIn(0.03f, 1f)
                                    else -> null
                                }
                                val stillBandText = when {
                                    isCurrent && positionMs > 0L -> "看到 ${formatDurationMs(positionMs)}"
                                    ep.resumePositionMs > 0L -> "看到 ${formatDurationMs(ep.resumePositionMs)}"
                                    epDurMs >= 60_000L -> "${(epDurMs / 60_000L).coerceAtLeast(1L)} 分钟"
                                    epDurMs > 0L -> formatDurationMs(epDurMs)
                                    else -> ""
                                }
                                TvBottomShelfEpisodeCard(
                                    eyebrow = eyebrow,
                                    title = cleanTitle,
                                    imageUrl = ep.artworkUrl,
                                    stillBandText = stillBandText,
                                    isCurrent = isCurrent,
                                    progressFraction = progressFraction,
                                    modifier = Modifier
                                        .focusRequester(episodeFocusRequesters[localIdx])
                                        .focusProperties {
                                            if (localIdx == 0) left = FocusRequester.Cancel
                                            if (localIdx == visibleEpisodes.lastIndex) right = FocusRequester.Cancel
                                            down = FocusRequester.Cancel
                                            if (ranges.isEmpty()) up = FocusRequester.Cancel
                                        },
                                    onClick = { onSelectEpisode(globalIdx) },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/** 底部选集栏的 20 集区间光学胶囊按钮。 */
@Composable
private fun TvBottomShelfRangePill(
    label: String,
    selected: Boolean,
    modifier: Modifier = Modifier,
    onFocused: () -> Unit,
    onClick: () -> Unit,
) {
    val reduceMotion = rememberReduceMotion()
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused && !reduceMotion) 1.06f else 1f,
        animationSpec = if (reduceMotion) tween(0) else spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessMedium),
        label = "player_range_pill_scale",
    )
    val bgColor = when {
        focused -> Color.White
        selected -> Color.White.copy(alpha = 0.20f)
        else -> Color.White.copy(alpha = 0.08f)
    }
    val fgColor = when {
        focused -> Color(0xFF0A0D14)
        selected -> Color.White
        else -> Color.White.copy(alpha = 0.76f)
    }
    val borderColor = when {
        focused -> Color.White
        selected -> Color.White.copy(alpha = 0.42f)
        else -> Color.White.copy(alpha = 0.14f)
    }
    Box(
        modifier = modifier
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .onFocusChanged {
                focused = it.isFocused
                if (it.isFocused) onFocused()
            }
            .clip(CircleShape)
            .background(bgColor)
            .border(1.2.dp, borderColor, CircleShape)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = fgColor,
            fontSize = 12.5.sp,
            fontWeight = if (focused || selected) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/** 底部选集栏的 16:9 影院风剧照卡片：聚焦仅放大并描边剧照本身，文字保持清晰稳定。 */
@Composable
private fun TvBottomShelfEpisodeCard(
    eyebrow: String,
    title: String,
    imageUrl: String?,
    stillBandText: String,
    isCurrent: Boolean,
    progressFraction: Float?,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val reduceMotion = rememberReduceMotion()
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused && !reduceMotion) 1.06f else 1f,
        animationSpec = if (reduceMotion) tween(0) else spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessMediumLow),
        label = "player_ep_card_scale",
    )
    val stillShape = RoundedCornerShape(12.dp)
    val borderColor = when {
        focused -> Color.White
        isCurrent -> Color(0xFF4DD0E1).copy(alpha = 0.85f)
        else -> Color.White.copy(alpha = 0.14f)
    }
    Column(
        modifier = modifier
            .width(220.dp)
            .zIndex(if (focused) 2f else 0f)
            .onFocusChanged { focused = it.isFocused }
            .clickable(onClick = onClick),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                }
                .shadow(if (focused) 16.dp else 4.dp, stillShape, clip = false)
                .clip(stillShape)
                .background(Color(0xFF151926))
                .border(if (focused) 2.2.dp else 1.dp, borderColor, stillShape),
        ) {
            if (!imageUrl.isNullOrBlank()) {
                AsyncImage(
                    model = imageUrl,
                    contentDescription = title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Icon(
                    imageVector = Icons.Rounded.PlayArrow,
                    contentDescription = null,
                    tint = Color.White.copy(alpha = 0.34f),
                    modifier = Modifier.size(34.dp).align(Alignment.Center),
                )
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp)
                    .align(Alignment.BottomCenter)
                    .background(
                        Brush.verticalGradient(
                            listOf(Color.Transparent, Color(0xCC06080D)),
                        ),
                    ),
            )
            if (isCurrent) {
                Row(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(7.dp)
                        .clip(CircleShape)
                        .background(Color(0xE60B111C))
                        .border(1.dp, Color(0xFF4DD0E1).copy(alpha = 0.72f), CircleShape)
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(
                        imageVector = Icons.Rounded.GraphicEq,
                        contentDescription = null,
                        tint = Color(0xFF4DD0E1),
                        modifier = Modifier.size(12.dp),
                    )
                    Text(
                        text = "正在播放",
                        color = Color(0xFF4DD0E1),
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
            if (stillBandText.isNotBlank()) {
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .padding(start = 8.dp, bottom = if (progressFraction != null) 8.dp else 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Icon(
                        imageVector = Icons.Rounded.PlayArrow,
                        contentDescription = null,
                        tint = Color.White.copy(alpha = 0.92f),
                        modifier = Modifier.size(13.dp),
                    )
                    Text(
                        text = stillBandText,
                        color = Color.White.copy(alpha = 0.92f),
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                    )
                }
            }
            if (progressFraction != null) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(3.dp)
                        .align(Alignment.BottomCenter)
                        .background(Color.White.copy(alpha = 0.20f)),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(progressFraction)
                            .fillMaxHeight()
                            .background(if (isCurrent) Color(0xFF4DD0E1) else Color.White),
                    )
                }
            }
        }
        Spacer(Modifier.height(8.dp))
        Text(
            text = eyebrow,
            color = when {
                focused -> Color.White
                isCurrent -> Color(0xFF4DD0E1)
                else -> Color.White.copy(alpha = 0.68f)
            },
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            modifier = Modifier.padding(horizontal = 2.dp),
        )
        Text(
            text = title,
            color = if (focused || isCurrent) Color.White else Color.White.copy(alpha = 0.88f),
            fontSize = 14.sp,
            fontWeight = if (focused || isCurrent) FontWeight.SemiBold else FontWeight.Normal,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 2.dp),
        )
    }
}

/** 展示字幕选择、外挂字幕及样式调整入口。 */
@Composable
private fun VideoSubtitleRightDrawer(
    visible: Boolean,
    showSettings: Boolean,
    onShowSettingsChange: (Boolean) -> Unit,
    choices: List<ResolvedTrackChoice>,
    safePlayerInsets: WindowInsets,
    hint: String? = null,
    subtitleScale: Float,
    subtitleDelaySeconds: Float,
    supportsSubtitleDelay: Boolean = true,
    bitmapSubtitle: Boolean,
    assSubtitle: Boolean,
    onScaleChange: (Float) -> Unit,
    onDelayChange: (Float) -> Unit,
    onReset: () -> Unit,
    onSelectChoice: (ResolvedTrackChoice) -> Unit,
    onAddSubtitle: () -> Unit,
    onDismiss: () -> Unit,
) {
    val isTelevision = rememberIsTelevision()
    val disableChoice = choices.firstOrNull { it.isDisable }
    val trackChoices = choices.filterNot { it.isDisable }
    LaunchedEffect(visible) { if (!visible) onShowSettingsChange(false) }
    BackHandler(enabled = !isTelevision && visible && showSettings) { onShowSettingsChange(false) }
    val listState = rememberLazyListState()
    val selectedTrackIdx = trackChoices.indexOfFirst { it.selected }
    LaunchedEffect(visible, selectedTrackIdx) {
        if (visible && selectedTrackIdx > 2) {
            listState.scrollToItem(selectedTrackIdx)
        }
    }
    // 遥控器焦点：打开直落当前选中字幕或首项；进入设置直落首个可操作控件，返回列表落回「字幕设置」入口。
    val initialSubFocus = remember { FocusRequester() }
    val settingsEntryFocus = remember { FocusRequester() }
    val settingsPrimaryFocus = remember { FocusRequester() }
    var settingsOpenedOnce by remember { mutableStateOf(false) }
    LaunchedEffect(visible, showSettings) {
        if (!visible) {
            settingsOpenedOnce = false
            return@LaunchedEffect
        }
        if (showSettings) {
            settingsOpenedOnce = true
            androidx.compose.runtime.withFrameNanos { }
            runCatching { settingsPrimaryFocus.requestFocus() }
        } else if (settingsOpenedOnce) {
            androidx.compose.runtime.withFrameNanos { }
            runCatching { settingsEntryFocus.requestFocus() }
        }
    }
    val initialFocusTrackIdx = when {
        selectedTrackIdx >= 0 -> selectedTrackIdx
        disableChoice?.selected == true -> -1
        trackChoices.isNotEmpty() -> 0
        else -> -1
    }
    VideoRightSideDrawer(
        visible = visible,
        title = if (showSettings) "字幕设置" else "选择字幕轨道",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
        widthOverride = 264.dp,
        initialFocusRequester = if (showSettings) settingsPrimaryFocus else if (settingsOpenedOnce) settingsEntryFocus else initialSubFocus,
        focusResetKey = showSettings,
    ) {
        if (showSettings) {
            SubtitleAdjustContent(
                subtitleScale = subtitleScale,
                subtitleDelaySeconds = subtitleDelaySeconds,
                supportsSubtitleDelay = supportsSubtitleDelay,
                bitmapSubtitle = bitmapSubtitle,
                assSubtitle = assSubtitle,
                showBackRow = !isTelevision,
                onScaleChange = onScaleChange,
                onDelayChange = onDelayChange,
                onReset = onReset,
                onBack = { onShowSettingsChange(false) },
                firstFocusRequester = settingsPrimaryFocus,
            )
        } else {
        if (hint != null) {
            Text(
                text = hint,
                color = Color(0xFF9E9E9E),
                fontSize = 12.sp,
                modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp),
            )
        }
        // 顶栏左右各一半：左「关闭字幕」，右「添加字幕」（调用系统文件选择器）。
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.weight(1f)
                    .then(if (initialFocusTrackIdx < 0) Modifier.focusRequester(initialSubFocus) else Modifier)
                    .clip(RoundedCornerShape(11.dp))
                    .background(
                        if (disableChoice?.selected == true) Color(0x384DD0E1)
                        else Color.White.copy(alpha = 0.06f),
                    )
                    .remoteFocusHighlight(RoundedCornerShape(11.dp))
                    .clickable(enabled = disableChoice != null) {
                        disableChoice?.let(onSelectChoice)
                    }
                    .padding(horizontal = 10.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center,
            ) {
                Text(
                    text = "关闭字幕",
                    color = Color.White,
                    fontSize = 14.sp,
                    fontWeight = if (disableChoice?.selected == true) FontWeight.SemiBold else FontWeight.Normal,
                    maxLines = 1,
                )
                if (disableChoice?.selected == true) {
                    Spacer(Modifier.width(4.dp))
                    Icon(
                        Icons.Rounded.Check,
                        contentDescription = null,
                        tint = Color(0xFF4DD0E1),
                        modifier = Modifier.size(15.dp),
                    )
                }
            }
            Row(
                modifier = Modifier.weight(1f)
                    .clip(RoundedCornerShape(11.dp))
                    .background(Color.White.copy(alpha = 0.06f))
                    .remoteFocusHighlight(RoundedCornerShape(11.dp))
                    .clickable { onAddSubtitle() }
                    .padding(horizontal = 10.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center,
            ) {
                Text(
                    text = "＋ 添加字幕",
                    color = Color(0xFF4DD0E1),
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                )
            }
        }
        // 字幕设置入口：点击后在抽屉内切换为二级调节视图。
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(11.dp))
                .background(Color(0x244DD0E1))
                .border(1.dp, Color(0xFF4DD0E1).copy(alpha = 0.7f), RoundedCornerShape(11.dp))
                .remoteFocusHighlight(RoundedCornerShape(11.dp))
                .focusRequester(settingsEntryFocus)
                .clickable { onShowSettingsChange(true) }
                .padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                Icons.Rounded.Tune,
                contentDescription = null,
                tint = Color(0xFF4DD0E1),
                modifier = Modifier.size(15.dp),
            )
            Spacer(Modifier.width(8.dp))
            Text(
                text = "字幕设置",
                color = Color(0xFF4DD0E1),
                fontSize = 14.sp,
                fontWeight = FontWeight.Medium,
                modifier = Modifier.weight(1f),
            )
            Icon(
                Icons.Rounded.ChevronRight,
                contentDescription = null,
                tint = Color(0xFF4DD0E1),
                modifier = Modifier.size(16.dp),
            )
        }
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            itemsIndexed(trackChoices) { idx, choice ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .then(if (idx == initialFocusTrackIdx) Modifier.focusRequester(initialSubFocus) else Modifier)
                        .clip(RoundedCornerShape(11.dp))
                        .background(if (choice.selected) Color(0x384DD0E1) else Color.White.copy(alpha = 0.06f))
                        .remoteFocusHighlight(RoundedCornerShape(11.dp))
                        .clickable { onSelectChoice(choice) }
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Column(
                        modifier = Modifier.weight(1f).padding(end = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            text = choice.label,
                            color = Color.White,
                            fontSize = 14.sp,
                            fontWeight = if (choice.selected) FontWeight.SemiBold else FontWeight.Normal,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (choice.isLoading) {
                            Text("正在加载外挂字幕…", color = Color(0xFF4DD0E1), fontSize = 11.sp)
                        } else if (choice.isFailed) {
                            Text("加载失败 · 点击重试", color = Color(0xFFFF8A80), fontSize = 11.sp)
                        }
                    }
                    if (choice.selected) {
                        Icon(Icons.Rounded.Check, contentDescription = null, tint = Color(0xFF4DD0E1), modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
        }
    }
}

/** 抽屉内二级视图：字幕字号与时间差调节，改动实时生效。 */
@Composable
private fun SubtitleAdjustContent(
    subtitleScale: Float,
    subtitleDelaySeconds: Float,
    supportsSubtitleDelay: Boolean = true,
    bitmapSubtitle: Boolean,
    assSubtitle: Boolean,
    showBackRow: Boolean = true,
    onScaleChange: (Float) -> Unit,
    onDelayChange: (Float) -> Unit,
    onReset: () -> Unit,
    onBack: () -> Unit,
    firstFocusRequester: FocusRequester,
) {
    val accent = Color(0xFF4DD0E1)
    val showScaleControls = !bitmapSubtitle && !assSubtitle
    val scaleMinusEnabled = subtitleScale > 0.80f
    val scalePlusEnabled = subtitleScale < 1.60f
    val focusOnBack = showBackRow
    val focusOnScaleMinus = !focusOnBack && showScaleControls && scaleMinusEnabled
    val focusOnScalePlus = !focusOnBack && showScaleControls && !scaleMinusEnabled && scalePlusEnabled
    val focusOnDelayFirst = !focusOnBack && !focusOnScaleMinus && !focusOnScalePlus && supportsSubtitleDelay
    val focusOnReset = !focusOnBack && !focusOnScaleMinus && !focusOnScalePlus && !focusOnDelayFirst
    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        if (showBackRow) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(11.dp))
                    .background(Color.White.copy(alpha = 0.06f))
                    .remoteFocusHighlight(RoundedCornerShape(11.dp))
                    .focusRequester(firstFocusRequester)
                    .clickable { onBack() }
                    .padding(horizontal = 12.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    Icons.AutoMirrored.Rounded.ArrowBack,
                    contentDescription = null,
                    tint = accent,
                    modifier = Modifier.size(16.dp),
                )
                Spacer(Modifier.width(8.dp))
                Text("返回字幕列表", color = Color.White, fontSize = 14.sp)
            }
        }

        // ASS 与位图字幕都无法改字号，直接不显示字号区块，只保留时间差。
        if (showScaleControls) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("字幕字号", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    Text(
                        text = "${(subtitleScale * 100).roundToInt()}%",
                        color = accent,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SubtitleStepButton(
                        label = "A-",
                        enabled = scaleMinusEnabled,
                        modifier = if (focusOnScaleMinus) Modifier.focusRequester(firstFocusRequester) else Modifier,
                        onClick = { onScaleChange(subtitleScale - 0.05f) },
                    )
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .height(4.dp)
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.16f)),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(((subtitleScale - 0.80f) / 0.80f).coerceIn(0f, 1f))
                                .fillMaxHeight()
                                .background(accent),
                        )
                    }
                    SubtitleStepButton(
                        label = "A+",
                        enabled = scalePlusEnabled,
                        modifier = if (focusOnScalePlus) Modifier.focusRequester(firstFocusRequester) else Modifier,
                        onClick = { onScaleChange(subtitleScale + 0.05f) },
                    )
                }
            }
        }

        if (supportsSubtitleDelay) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Icon(
                            Icons.Rounded.ClosedCaption,
                            contentDescription = null,
                            tint = Color.White.copy(alpha = 0.85f),
                            modifier = Modifier.size(16.dp),
                        )
                        Text("字幕延迟", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    }
                    Text(
                        text = formatSubtitleDelay(subtitleDelaySeconds),
                        color = accent,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    SubtitleDelayChip(
                        label = "◀1s",
                        enabled = true,
                        modifier = if (focusOnDelayFirst) Modifier.focusRequester(firstFocusRequester) else Modifier,
                    ) { onDelayChange(subtitleDelaySeconds + 1f) }
                    SubtitleDelayChip("◀0.1s", enabled = true) { onDelayChange(subtitleDelaySeconds + 0.1f) }
                    SubtitleDelayChip(
                        label = "归零",
                        enabled = kotlin.math.abs(subtitleDelaySeconds) > 0.04f,
                    ) { onDelayChange(0f) }
                    SubtitleDelayChip("0.1s▶", enabled = true) { onDelayChange(subtitleDelaySeconds - 0.1f) }
                    SubtitleDelayChip("1s▶", enabled = true) { onDelayChange(subtitleDelaySeconds - 1f) }
                }
            }
        } else {
            SubtitleAdjustHint("当前 ExoPlayer 内核暂不支持动态调整字幕时间差，如需微调请切换至 MPV 内核。", warning = true)
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .then(if (focusOnReset) Modifier.focusRequester(firstFocusRequester) else Modifier)
                .clip(RoundedCornerShape(11.dp))
                .background(Color.White.copy(alpha = 0.06f))
                .remoteFocusHighlight(RoundedCornerShape(11.dp))
                .clickable { onReset() }
                .padding(vertical = 10.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text("重置为默认", color = Color.White.copy(alpha = 0.85f), fontSize = 13.sp, fontWeight = FontWeight.Medium)
        }
    }
}

/** 显示字幕调整反馈，警告信息采用单独的提示色。 */
@Composable
private fun SubtitleAdjustHint(text: String, warning: Boolean = false) {
    Text(
        text = text,
        color = if (warning) Color(0xFFFFB74D) else Color.White.copy(alpha = 0.6f),
        fontSize = 11.sp,
        lineHeight = 15.sp,
    )
}

/** 按可用状态处理字幕设置的单步增减。 */
@Composable
private fun SubtitleStepButton(
    label: String,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Box(
        modifier = modifier
            .size(width = 44.dp, height = 34.dp)
            .clip(RoundedCornerShape(9.dp))
            .background(Color.White.copy(alpha = if (enabled) 0.08f else 0.03f))
            .then(
                if (enabled) {
                    Modifier.remoteFocusHighlight(RoundedCornerShape(9.dp)).clickable { onClick() }
                } else {
                    Modifier
                },
            ),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = if (enabled) Color.White else Color.White.copy(alpha = 0.3f),
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
        )
    }
}

/** 提供按预设时间步长调整字幕延迟的按钮。 */
@Composable
private fun RowScope.SubtitleDelayChip(
    label: String,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Box(
        modifier = modifier
            .weight(1f)
            .clip(RoundedCornerShape(9.dp))
            .background(Color.White.copy(alpha = if (enabled) 0.08f else 0.03f))
            .then(
                if (enabled) {
                    Modifier.remoteFocusHighlight(RoundedCornerShape(9.dp)).clickable { onClick() }
                } else {
                    Modifier
                },
            )
            .padding(vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = if (enabled) Color.White else Color.White.copy(alpha = 0.3f),
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/** 把字幕偏移量格式化为有方向的时间提示。 */
private fun formatSubtitleDelay(delay: Float): String = when {
    kotlin.math.abs(delay) < 0.05f -> "同步"
    delay > 0f -> String.format(java.util.Locale.US, "延后 %.1fs", delay)
    else -> String.format(java.util.Locale.US, "提前 %.1fs", -delay)
}

/** 列出当前片源音轨并标记正在使用的轨道。 */
@Composable
private fun VideoAudioTrackRightDrawer(
    visible: Boolean,
    choices: List<ResolvedTrackChoice>,
    safePlayerInsets: WindowInsets,
    hint: String? = null,
    onSelectChoice: (ResolvedTrackChoice) -> Unit,
    onDismiss: () -> Unit,
) {
    val listState = rememberLazyListState()
    val initialAudioFocus = remember { FocusRequester() }
    val selectedIdx = choices.indexOfFirst { it.selected }.let { if (it >= 0) it else 0 }
    LaunchedEffect(visible, selectedIdx) {
        if (visible && selectedIdx > 2) {
            listState.scrollToItem(selectedIdx)
        }
    }
    VideoRightSideDrawer(
        visible = visible,
        title = "选择音轨",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
        initialFocusRequester = if (choices.isNotEmpty()) initialAudioFocus else null,
    ) {
        if (hint != null) {
            Text(
                text = hint,
                color = Color(0xFF9E9E9E),
                fontSize = 12.sp,
                modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp),
            )
        }
        if (choices.isEmpty()) {
            Text(
                text = "当前流仅包含默认音轨",
                color = Color.White.copy(alpha = 0.65f),
                fontSize = 13.sp,
                modifier = Modifier.padding(horizontal = 4.dp, vertical = 6.dp),
            )
        } else {
            LazyColumn(
                state = listState,
                modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                itemsIndexed(choices) { idx, choice ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .then(if (idx == selectedIdx) Modifier.focusRequester(initialAudioFocus) else Modifier)
                            .clip(RoundedCornerShape(11.dp))
                            .background(if (choice.selected) Color(0x384DD0E1) else Color.White.copy(alpha = 0.06f))
                            .remoteFocusHighlight(RoundedCornerShape(11.dp))
                            .clickable { onSelectChoice(choice) }
                            .padding(horizontal = 12.dp, vertical = 9.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = choice.label,
                            color = Color.White,
                            fontSize = 14.sp,
                            fontWeight = if (choice.selected) FontWeight.SemiBold else FontWeight.Normal,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f).padding(end = 8.dp),
                        )
                        if (choice.selected) {
                            Icon(Icons.Rounded.Check, contentDescription = null, tint = Color(0xFF4DD0E1), modifier = Modifier.size(16.dp))
                        }
                    }
                }
            }
        }
    }
}

/** 展示视频倍速列表并更新当前会话的播放速度。 */
@Composable
private fun VideoSpeedRightDrawer(
    visible: Boolean,
    speeds: List<Float>,
    selectedIndex: Int,
    safePlayerInsets: WindowInsets,
    onSelectSpeed: (Int, Float) -> Unit,
    onDismiss: () -> Unit,
) {
    val initialSpeedFocus = remember { FocusRequester() }
    val targetIdx = selectedIndex.coerceIn(speeds.indices)
    VideoRightSideDrawer(
        visible = visible,
        title = "选择播放倍速",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
        initialFocusRequester = if (speeds.isNotEmpty()) initialSpeedFocus else null,
    ) {
        LazyColumn(
            modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            itemsIndexed(speeds) { idx, spd ->
                val selected = idx == selectedIndex
                val label = if (abs(spd - 1.0f) < 0.01f) "1.0x（正常原速）" else "${spd}x"
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .then(if (idx == targetIdx) Modifier.focusRequester(initialSpeedFocus) else Modifier)
                        .clip(RoundedCornerShape(11.dp))
                        .background(if (selected) Color(0x384DD0E1) else Color.White.copy(alpha = 0.06f))
                        .remoteFocusHighlight(RoundedCornerShape(11.dp))
                        .clickable { onSelectSpeed(idx, spd) }
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        text = label,
                        color = Color.White,
                        fontSize = 14.sp,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    )
                    if (selected) {
                        Icon(Icons.Rounded.Check, contentDescription = null, tint = Color(0xFF4DD0E1), modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

/** TV 端同窗口「更多播放选项」右侧抽屉，替代系统 PopupWindow 下拉菜单以彻底消除遥控器焦点丢失。 */
@Composable
private fun VideoMoreRightDrawer(
    visible: Boolean,
    controller: PlayerRuntimeController,
    danmakuPrefs: DanmakuPreferencesStore,
    menuOverlayVisible: Boolean,
    safePlayerInsets: WindowInsets,
    seriesSkipKey: String?,
    seriesSkipSettings: SeriesSkipSettings,
    onUpdateSeriesSkip: ((SeriesSkipSettings) -> SeriesSkipSettings) -> Unit,
    onClearSeriesSkip: () -> Unit,
    onDismiss: () -> Unit,
) {
    val request = controller.request
    val ui = controller.ui
    val session = controller.session
    val prefs = controller.playbackPrefs
    val engine = session.mpvEngineHolder
    val page = ui.moreDrawerPage
    var delayMs by remember(engine) { mutableIntStateOf(engine?.audioDelayMs ?: 0) }
    val firstItemFocus = remember { FocusRequester() }
    val rootListState = rememberLazyListState()
    val disc = request.blurayMainPlayback
    var discTitles by remember(disc) { mutableStateOf<List<Pair<Int, Long>>?>(null) }
    LaunchedEffect(page, disc) {
        if (page == TvMoreDrawerPage.DiscTitles) {
            discTitles = runCatching { disc?.titles().orEmpty() }.getOrDefault(emptyList())
        }
    }
    LaunchedEffect(request.url) {
        ui.moreDrawerPage = TvMoreDrawerPage.Root
        ui.returnToMoreOnSheetBack = false
        ui.moreReturnFocusKey = null
    }
    val drawerTitle = when (page) {
        TvMoreDrawerPage.Root -> "更多播放选项"
        TvMoreDrawerPage.DiscTitles -> "原盘标题"
        TvMoreDrawerPage.Output -> "音画输出与双字幕"
        TvMoreDrawerPage.SecondarySub -> "选择第二字幕"
        TvMoreDrawerPage.Sources -> "播放版本"
        TvMoreDrawerPage.Quality -> "Emby 画质"
        TvMoreDrawerPage.SkipIntroOutro -> "片头片尾跳过"
    }
    val resizeModeLabel = VIDEO_RESIZE_MODES.getOrElse(ui.resizeModeIndex) { VIDEO_RESIZE_MODES[0] }
    val speedLabel = controller.speeds.getOrNull(controller.speedIndex)?.let { "${it}x" } ?: "1.0x"
    val routeSummary = if (request.server.isNotBlank()) formatPlaybackRouteSummary(session.currentRouteKind) else null

    val hasDiscMenu = disc?.menuSource != null
    val hasBackDiscMenu = !hasDiscMenu && request.blurayMenuSessionId.isNotBlank() && !request.blurayMenuMode
    val hasDiscTitles = disc != null && request.isSessionBound && request.server.isNotEmpty() && request.itemId.isNotEmpty()
    val hasSources = controller.ownsPlayer && controller.repository != null &&
        !request.isAudio && request.partGroupId == null &&
        session.availableMediaSources.size > 1
    val hasQuality = controller.ownsPlayer && controller.repository != null && session.supportsEmbyQuality &&
        session.currentRouteKind in setOf(request.activeRouteKind, "emby_hls")
    val hasOutput = !request.blurayMenuMode && !menuOverlayVisible
    val hasSkipIntroOutro = seriesSkipKey != null && !request.blurayMenuMode && !menuOverlayVisible
    val hasChapters = request.navigationChapters.isNotEmpty()
    val hasInfo = controller.playbackPrefs.infoMenuEnabled
    val hasDanmaku = request.danmakuEnabled
    val rootKeys = buildList {
        if (hasDiscMenu) add("disc_menu")
        if (hasBackDiscMenu) add("back_disc_menu")
        if (hasDiscTitles) add("disc_titles")
        if (hasSources) add("sources")
        if (hasQuality) add("quality")
        if (hasOutput) add("output")
        add("speed")
        add("resize")
        if (hasSkipIntroOutro) add("skip_intro_outro")
        if (hasChapters) add("chapters")
        if (hasInfo) add("info")
        if (hasDanmaku) {
            add("danmaku_toggle")
            add("danmaku_settings")
            add("danmaku_match")
        }
        if (controller.hasPrevVideoEpisode) add("prev_ep")
        if (controller.hasNextVideoEpisode) add("next_ep")
        add("diag")
    }
    val rootFocusTargetKey = ui.moreReturnFocusKey?.takeIf { it in rootKeys } ?: rootKeys.firstOrNull()
    val rootFocusIndex = rootFocusTargetKey?.let { rootKeys.indexOf(it) } ?: -1
    LaunchedEffect(visible, page, rootFocusIndex) {
        if (visible && page == TvMoreDrawerPage.Root && rootFocusIndex > 3) {
            rootListState.scrollToItem(rootFocusIndex)
        }
    }

    val pageHasFocusableItem = when (page) {
        TvMoreDrawerPage.DiscTitles -> !discTitles.isNullOrEmpty()
        TvMoreDrawerPage.Sources -> session.availableMediaSources.isNotEmpty()
        else -> true
    }

    /** 构建同窗口抽屉中的可聚焦操作行。 */
    @Composable
    fun DrawerActionRow(
        label: String,
        icon: ImageVector? = null,
        selected: Boolean = false,
        trailingText: String? = null,
        focusFirst: Boolean = false,
        onClick: () -> Unit,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(if (focusFirst) Modifier.focusRequester(firstItemFocus) else Modifier)
                .clip(RoundedCornerShape(11.dp))
                .background(if (selected) Color(0x384DD0E1) else Color.White.copy(alpha = 0.06f))
                .remoteFocusHighlight(RoundedCornerShape(11.dp))
                .clickable(onClick = onClick)
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (icon != null) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = if (selected) Color(0xFF4DD0E1) else Color.White.copy(alpha = 0.84f),
                    modifier = Modifier.size(16.dp),
                )
            }
            Text(
                text = label,
                color = Color.White,
                fontSize = 13.5.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (!trailingText.isNullOrBlank()) {
                Text(
                    text = trailingText,
                    color = Color(0xFF4DD0E1),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                )
            }
            if (selected) {
                Icon(
                    imageVector = Icons.Rounded.Check,
                    contentDescription = null,
                    tint = Color(0xFF4DD0E1),
                    modifier = Modifier.size(16.dp),
                )
            }
        }
    }

    VideoRightSideDrawer(
        visible = visible,
        title = drawerTitle,
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
        widthOverride = 296.dp,
        initialFocusRequester = if (pageHasFocusableItem) firstItemFocus else null,
        focusResetKey = Triple(page, discTitles?.size ?: -1, rootFocusTargetKey),
    ) {
        when (page) {
            TvMoreDrawerPage.Root -> {
                LazyColumn(
                    state = rootListState,
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (hasDiscMenu) {
                        item(key = "disc_menu") {
                            DrawerActionRow("蓝光菜单", Icons.Rounded.Menu, focusFirst = rootFocusTargetKey == "disc_menu") {
                                onDismiss()
                                controller.openDiscMenu()
                            }
                        }
                    } else if (hasBackDiscMenu) {
                        item(key = "back_disc_menu") {
                            DrawerActionRow("返回蓝光菜单", Icons.Rounded.Menu, focusFirst = rootFocusTargetKey == "back_disc_menu") {
                                onDismiss()
                                BlurayPlaybackSessions.get(request.blurayMenuSessionId)?.engine?.sendKey(BlurayKey.ROOT_MENU)
                            }
                        }
                    }
                    if (hasDiscTitles) {
                        item(key = "disc_titles") {
                            DrawerActionRow(
                                label = "原盘标题",
                                icon = Icons.AutoMirrored.Rounded.FormatListBulleted,
                                trailingText = "%05d.mpls".format(disc?.playlist ?: 0),
                                focusFirst = rootFocusTargetKey == "disc_titles",
                            ) {
                                ui.moreReturnFocusKey = "disc_titles"
                                ui.moreDrawerPage = TvMoreDrawerPage.DiscTitles
                                ui.bumpInteraction()
                            }
                        }
                    }
                    if (hasSources) {
                        item(key = "sources") {
                            DrawerActionRow("播放版本", Icons.Rounded.Tune, focusFirst = rootFocusTargetKey == "sources") {
                                ui.moreReturnFocusKey = "sources"
                                ui.moreDrawerPage = TvMoreDrawerPage.Sources
                                ui.bumpInteraction()
                            }
                        }
                    }
                    if (hasQuality) {
                        item(key = "quality") {
                            DrawerActionRow(
                                label = "Emby 画质",
                                icon = Icons.Rounded.Tune,
                                trailingText = session.embyQuality.label,
                                focusFirst = rootFocusTargetKey == "quality",
                            ) {
                                ui.moreReturnFocusKey = "quality"
                                ui.moreDrawerPage = TvMoreDrawerPage.Quality
                                ui.bumpInteraction()
                            }
                        }
                    }
                    if (hasOutput) {
                        item(key = "output") {
                            val activeEngine = if (engine?.engineName == "exo") "Exo" else "MPV"
                            DrawerActionRow(
                                label = "音画输出与双字幕",
                                icon = Icons.Rounded.Tune,
                                trailingText = activeEngine,
                                focusFirst = rootFocusTargetKey == "output",
                            ) {
                                delayMs = engine?.audioDelayMs ?: 0
                                ui.moreReturnFocusKey = "output"
                                ui.moreDrawerPage = TvMoreDrawerPage.Output
                                ui.bumpInteraction()
                            }
                        }
                    }
                    item(key = "speed") {
                        DrawerActionRow("倍速", Icons.Rounded.Speed, trailingText = speedLabel, focusFirst = rootFocusTargetKey == "speed") {
                            ui.moreReturnFocusKey = "speed"
                            ui.returnToMoreOnSheetBack = true
                            ui.showTopMoreMenu = false
                            ui.showSpeedSheet = true
                            ui.bumpInteraction()
                        }
                    }
                    item(key = "resize") {
                        DrawerActionRow("画面比例", videoResizeModeIcon(ui.resizeModeIndex), trailingText = resizeModeLabel, focusFirst = rootFocusTargetKey == "resize") {
                            onDismiss()
                            cycleVideoResizeMode(controller)
                        }
                    }
                    if (hasSkipIntroOutro) {
                        val skipSummary = buildList {
                            if (seriesSkipSettings.hasCustomIntro) add("头 ${formatDurationMs(seriesSkipSettings.introEndSec * 1_000L)}")
                            if (seriesSkipSettings.hasCustomOutro) add("尾 ${formatDurationMs(seriesSkipSettings.outroRemainingSec * 1_000L)}")
                            if (seriesSkipSettings.autoSkipIntro || seriesSkipSettings.autoSkipOutro) add("自动")
                        }.joinToString(" · ").ifBlank { "章节" }
                        item(key = "skip_intro_outro") {
                            DrawerActionRow(
                                label = "片头片尾跳过",
                                icon = Icons.Rounded.SkipNext,
                                trailingText = skipSummary,
                                focusFirst = rootFocusTargetKey == "skip_intro_outro",
                            ) {
                                ui.moreReturnFocusKey = "skip_intro_outro"
                                ui.moreDrawerPage = TvMoreDrawerPage.SkipIntroOutro
                                ui.bumpInteraction()
                            }
                        }
                    }
                    if (hasChapters) {
                        item(key = "chapters") {
                            DrawerActionRow("章节", Icons.AutoMirrored.Rounded.FormatListBulleted, focusFirst = rootFocusTargetKey == "chapters") {
                                ui.moreReturnFocusKey = "chapters"
                                ui.returnToMoreOnSheetBack = true
                                ui.showTopMoreMenu = false
                                ui.showChapterSheet = true
                                ui.bumpInteraction()
                            }
                        }
                    }
                    if (hasInfo) {
                        item(key = "info") {
                            DrawerActionRow("播放信息", Icons.Outlined.Info, focusFirst = rootFocusTargetKey == "info") {
                                ui.moreReturnFocusKey = "info"
                                ui.returnToMoreOnSheetBack = true
                                ui.showTopMoreMenu = false
                                ui.showPlaybackInfo = true
                                ui.bumpInteraction()
                            }
                        }
                    }
                    if (hasDanmaku) {
                        item(key = "danmaku_toggle") {
                            DrawerActionRow(if (ui.danmakuVisible) "关闭弹幕" else "开启弹幕", Icons.Rounded.Comment, focusFirst = rootFocusTargetKey == "danmaku_toggle") {
                                val enabled = !danmakuPrefs.enabled
                                danmakuPrefs.updateEnabled(enabled)
                                ui.danmakuVisible = enabled
                                ui.danmakuPrefsVersion++
                                onDismiss()
                            }
                        }
                        item(key = "danmaku_settings") {
                            DrawerActionRow("弹幕设置", Icons.Rounded.Tune, focusFirst = rootFocusTargetKey == "danmaku_settings") {
                                ui.moreReturnFocusKey = "danmaku_settings"
                                ui.returnToMoreOnSheetBack = true
                                ui.showTopMoreMenu = false
                                ui.showDanmakuSettingsSheet = true
                                ui.bumpInteraction()
                            }
                        }
                        item(key = "danmaku_match") {
                            DrawerActionRow("更换弹幕匹配", Icons.Rounded.Search, focusFirst = rootFocusTargetKey == "danmaku_match") {
                                ui.moreReturnFocusKey = "danmaku_match"
                                ui.returnToMoreOnSheetBack = true
                                ui.showTopMoreMenu = false
                                ui.showDanmakuMatchSheet = true
                                ui.bumpInteraction()
                            }
                        }
                    }
                    if (controller.hasPrevVideoEpisode) {
                        item(key = "prev_ep") {
                            DrawerActionRow("上一集", Icons.Rounded.SkipPrevious, focusFirst = rootFocusTargetKey == "prev_ep") {
                                onDismiss()
                                controller.switchVideoEpisode(request.queueIndex - 1)
                            }
                        }
                    }
                    if (controller.hasNextVideoEpisode) {
                        item(key = "next_ep") {
                            DrawerActionRow("下一集", Icons.Rounded.SkipNext, focusFirst = rootFocusTargetKey == "next_ep") {
                                onDismiss()
                                controller.switchVideoEpisode(request.queueIndex + 1)
                            }
                        }
                    }
                    if (routeSummary != null) {
                        item(key = "route_hint") {
                            Text(
                                text = "播放方式 · $routeSummary",
                                color = Color.White.copy(alpha = 0.55f),
                                fontSize = 11.5.sp,
                                modifier = Modifier.padding(horizontal = 4.dp, vertical = 4.dp),
                            )
                        }
                    }
                }
            }

            TvMoreDrawerPage.Output -> {
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    item(key = "kernel") {
                        val activeName = if (engine?.engineName == "exo") "ExoPlayer（硬件直出）" else "MPV（全能特效）"
                        DrawerActionRow("播放内核", Icons.Rounded.Tune, trailingText = activeName, focusFirst = true) {
                            val next = if (engine?.engineName == "exo") "mpv" else "exo"
                            prefs.updatePlayerEngine(next)
                            session.engineResumeMs = controller.activeCurrentPositionMs()
                            session.engineFallbackToMpv = false
                            session.engineOverride = next
                            session.invalidatePlaybackInfo()
                            onDismiss()
                            ui.hudMessage = if (next == "exo") "已切换 ExoPlayer 硬件直出内核" else "已切换 MPV 全能特效内核"
                        }
                    }
                    if (Build.VERSION.SDK_INT >= 30) {
                        item(key = "match_fps") {
                            DrawerActionRow("匹配片源帧率", Icons.Rounded.Speed, trailingText = if (prefs.matchFrameRate) "开" else "关") {
                                prefs.updateMatchFrameRate(!prefs.matchFrameRate)
                                engine?.refreshOutput()
                                ui.bumpInteraction()
                            }
                        }
                    }
                    item(key = "hdmi") {
                        DrawerActionRow("HDMI 直通", Icons.Rounded.GraphicEq, trailingText = if (prefs.hdmiPassthrough) "自动" else "关") {
                            prefs.updateHdmiPassthrough(!prefs.hdmiPassthrough)
                            if (engine?.engineName == "exo") {
                                ui.hudMessage = "HDMI 直通已更新，下次起播或切换内核生效"
                            } else {
                                engine?.refreshOutput()
                            }
                            ui.bumpInteraction()
                        }
                    }
                    if (engine?.supportsAudioDelay != false) {
                        item(key = "delay_reset") {
                            DrawerActionRow("音频延迟（按确定归零）", Icons.Rounded.GraphicEq, trailingText = "$delayMs ms") {
                                delayMs = 0
                                engine?.setAudioOffset(delayMs)
                                ui.bumpInteraction()
                            }
                        }
                        item(key = "delay_minus") {
                            DrawerActionRow("声音提前 50 ms", Icons.Rounded.Tune) {
                                delayMs = (delayMs - 50).coerceIn(-5000, 5000)
                                engine?.setAudioOffset(delayMs)
                                ui.bumpInteraction()
                            }
                        }
                        item(key = "delay_plus") {
                            DrawerActionRow("声音延后 50 ms", Icons.Rounded.Tune) {
                                delayMs = (delayMs + 50).coerceIn(-5000, 5000)
                                engine?.setAudioOffset(delayMs)
                                ui.bumpInteraction()
                            }
                        }
                    } else {
                        item(key = "exo_cap_hint") {
                            Text(
                                text = "当前 ExoPlayer 内核暂不支持音频延迟与双字幕，如需调节请切换至 MPV 内核",
                                color = Color.White.copy(alpha = 0.62f),
                                fontSize = 11.5.sp,
                                modifier = Modifier.padding(horizontal = 4.dp, vertical = 6.dp),
                            )
                        }
                    }
                    if (engine?.supportsSecondarySubtitle != false &&
                        session.mpvSubtitleTracks.size > 1 &&
                        session.mpvSubtitleTracks.any { it.isSelected }
                    ) {
                        item(key = "secondary_sub") {
                            DrawerActionRow("选择第二字幕", Icons.Rounded.ClosedCaption) {
                                ui.moreDrawerPage = TvMoreDrawerPage.SecondarySub
                                ui.bumpInteraction()
                            }
                        }
                    }
                }
            }

            TvMoreDrawerPage.SecondarySub -> {
                val secondary = engine?.secondarySubtitle
                val textSecondaryTracks = session.mpvSubtitleTracks.filterNot { track ->
                    track.isSelected ||
                        track.codec.contains("pgs", ignoreCase = true) ||
                        track.codec.contains("vobsub", ignoreCase = true) ||
                        track.codec.contains("dvd_subtitle", ignoreCase = true) ||
                        track.codec.contains("dvb_subtitle", ignoreCase = true)
                }
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    item(key = "disable_secondary") {
                        DrawerActionRow("关闭第二字幕", selected = secondary == null, focusFirst = true) {
                            engine?.selectSecondarySubtitle(null)
                            ui.moreDrawerPage = TvMoreDrawerPage.Output
                            ui.bumpInteraction()
                        }
                    }
                    if (textSecondaryTracks.isEmpty()) {
                        item(key = "empty_secondary") {
                            Text(
                                text = "当前片源无可叠加的文本副字幕",
                                color = Color.White.copy(alpha = 0.6f),
                                fontSize = 12.sp,
                                modifier = Modifier.padding(horizontal = 4.dp, vertical = 6.dp),
                            )
                        }
                    } else {
                        itemsIndexed(textSecondaryTracks) { _, track ->
                            DrawerActionRow(track.label, selected = track.id == secondary) {
                                engine?.selectSecondarySubtitle(track.id)
                                onDismiss()
                            }
                        }
                    }
                }
            }

            TvMoreDrawerPage.SkipIntroOutro -> {
                val introLabel = if (seriesSkipSettings.hasCustomIntro) {
                    formatDurationMs(seriesSkipSettings.introEndSec * 1_000L)
                } else {
                    "未设定"
                }
                val outroLabel = if (seriesSkipSettings.hasCustomOutro) {
                    "剩 ${formatDurationMs(seriesSkipSettings.outroRemainingSec * 1_000L)}"
                } else {
                    "未设定"
                }
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    item(key = "skip_hint") {
                        val sourceHint = if (seriesSkipSettings.hasCustomIntro || seriesSkipSettings.hasCustomOutro) {
                            "本剧已设：片头 $introLabel · 片尾 $outroLabel"
                        } else {
                            "未设自定义时长，自动按章节识别跳过"
                        }
                        Text(
                            text = sourceHint,
                            color = Color.White.copy(alpha = 0.68f),
                            fontSize = 12.5.sp,
                            modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp),
                        )
                    }
                    item(key = "set_intro_now") {
                        DrawerActionRow(
                            label = "将当前位置设为片头终点",
                            trailingText = introLabel,
                            focusFirst = true,
                        ) {
                            val sec = (controller.activeCurrentPositionMs() / 1_000L).toInt()
                            if (sec in SeriesSkipSettings.MIN_CUSTOM_INTRO_SEC..SeriesSkipSettings.MAX_CUSTOM_SKIP_SEC) {
                                onUpdateSeriesSkip { it.copy(introEndSec = sec) }
                                ui.hudMessage = "已将片头终点设为 ${formatDurationMs(sec * 1_000L)}"
                            } else {
                                ui.hudMessage = "请先播放至片头结束处（5 秒至 10 分钟内）"
                            }
                            ui.bumpInteraction()
                        }
                    }
                    item(key = "intro_plus") {
                        DrawerActionRow("片头终点 +10 秒", trailingText = introLabel) {
                            onUpdateSeriesSkip { cur ->
                                val base = if (cur.hasCustomIntro) cur.introEndSec else 80
                                cur.copy(introEndSec = (base + 10).coerceAtMost(SeriesSkipSettings.MAX_CUSTOM_SKIP_SEC))
                            }
                            ui.bumpInteraction()
                        }
                    }
                    if (seriesSkipSettings.hasCustomIntro) {
                        item(key = "intro_minus") {
                            DrawerActionRow("片头终点 -10 秒", trailingText = introLabel) {
                                val willRemove = seriesSkipSettings.introEndSec - 10 < SeriesSkipSettings.MIN_CUSTOM_INTRO_SEC
                                if (willRemove) runCatching { firstItemFocus.requestFocus() }
                                onUpdateSeriesSkip { cur ->
                                    val next = cur.introEndSec - 10
                                    cur.copy(introEndSec = if (next < SeriesSkipSettings.MIN_CUSTOM_INTRO_SEC) 0 else next)
                                }
                                ui.bumpInteraction()
                            }
                        }
                    }
                    item(key = "set_outro_now") {
                        DrawerActionRow(
                            label = "将当前位置设为片尾起点",
                            trailingText = outroLabel,
                        ) {
                            val durMs = controller.activeDurationMs()
                            val posMs = controller.activeCurrentPositionMs()
                            val remSec = ((durMs - posMs) / 1_000L).toInt()
                            if (durMs > 20_000L && posMs > durMs / 2L &&
                                remSec in SeriesSkipSettings.MIN_CUSTOM_OUTRO_SEC..SeriesSkipSettings.MAX_CUSTOM_SKIP_SEC
                            ) {
                                onUpdateSeriesSkip { it.copy(outroRemainingSec = remSec) }
                                ui.hudMessage = "已将片尾设为结尾前 ${formatDurationMs(remSec * 1_000L)}"
                            } else {
                                ui.hudMessage = "请先播放至后半段片尾开始处（距结尾 10 分钟内）"
                            }
                            ui.bumpInteraction()
                        }
                    }
                    item(key = "outro_plus") {
                        DrawerActionRow("片尾时长 +10 秒", trailingText = outroLabel) {
                            onUpdateSeriesSkip { cur ->
                                val base = if (cur.hasCustomOutro) cur.outroRemainingSec else 110
                                cur.copy(outroRemainingSec = (base + 10).coerceAtMost(SeriesSkipSettings.MAX_CUSTOM_SKIP_SEC))
                            }
                            ui.bumpInteraction()
                        }
                    }
                    if (seriesSkipSettings.hasCustomOutro) {
                        item(key = "outro_minus") {
                            DrawerActionRow("片尾时长 -10 秒", trailingText = outroLabel) {
                                val willRemove = seriesSkipSettings.outroRemainingSec - 10 < SeriesSkipSettings.MIN_CUSTOM_OUTRO_SEC
                                if (willRemove) runCatching { firstItemFocus.requestFocus() }
                                onUpdateSeriesSkip { cur ->
                                    val next = cur.outroRemainingSec - 10
                                    cur.copy(outroRemainingSec = if (next < SeriesSkipSettings.MIN_CUSTOM_OUTRO_SEC) 0 else next)
                                }
                                ui.bumpInteraction()
                            }
                        }
                    }
                    item(key = "auto_skip_intro") {
                        DrawerActionRow(
                            label = "自动跳过片头",
                            trailingText = if (seriesSkipSettings.autoSkipIntro) "开" else "关",
                        ) {
                            onUpdateSeriesSkip { it.copy(autoSkipIntro = !it.autoSkipIntro) }
                            ui.bumpInteraction()
                        }
                    }
                    item(key = "auto_skip_outro") {
                        DrawerActionRow(
                            label = "自动跳过片尾（切下一集）",
                            trailingText = if (seriesSkipSettings.autoSkipOutro) "开" else "关",
                        ) {
                            onUpdateSeriesSkip { it.copy(autoSkipOutro = !it.autoSkipOutro) }
                            ui.bumpInteraction()
                        }
                    }
                    if (seriesSkipSettings.hasAnyCustom) {
                        item(key = "clear_skip") {
                            DrawerActionRow("清除本剧跳过设置") {
                                runCatching { firstItemFocus.requestFocus() }
                                onClearSeriesSkip()
                                ui.bumpInteraction()
                            }
                        }
                    }
                }
            }

            TvMoreDrawerPage.DiscTitles -> {
                val choices = discTitles
                val selectedIdx = choices?.indexOfFirst { it.first == disc?.playlist }?.takeIf { it >= 0 } ?: 0
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (choices.isNullOrEmpty()) {
                        item(key = "disc_loading") {
                            Text(
                                text = if (choices == null) "正在读取标题…" else "未找到可切换标题",
                                color = Color.White.copy(alpha = 0.65f),
                                fontSize = 13.sp,
                                modifier = Modifier.padding(horizontal = 4.dp, vertical = 6.dp),
                            )
                        }
                    } else {
                        itemsIndexed(choices) { idx, (id, duration) ->
                            val name = "%05d.mpls · %s".format(id, formatDurationMs(duration))
                            DrawerActionRow(name, selected = disc?.playlist == id, focusFirst = idx == selectedIdx) {
                                onDismiss()
                                if (disc != null && disc.playlist != id) {
                                    controller.switchToRequest(request.forDiscPlaylist(id))
                                }
                            }
                        }
                    }
                }
            }

            TvMoreDrawerPage.Sources -> {
                val selectedIdx = session.availableMediaSources.indexOfFirst { it.id == request.mediaSourceId }.takeIf { it >= 0 } ?: 0
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    itemsIndexed(session.availableMediaSources) { index, source ->
                        val video = source.streams.firstOrNull { it.type.equals("video", true) }
                        val specParts = listOfNotNull(
                            video?.height?.takeIf { it > 0 }?.let { h ->
                                when {
                                    h >= 2000 || (video.width ?: 0) >= 3800 -> "4K"
                                    h >= 1350 || (video.width ?: 0) >= 2500 -> "1440P"
                                    h >= 1000 || (video.width ?: 0) >= 1900 -> "1080P"
                                    h >= 700 || (video.width ?: 0) >= 1200 -> "720P"
                                    else -> "${h}P"
                                }
                            },
                            video?.codec?.takeIf { it.isNotBlank() }?.uppercase(),
                            source.container.takeIf { it.isNotBlank() }?.uppercase(),
                        )
                        val title = if (source.container.equals("hls", true) && source.name.isNotBlank()) {
                            source.playbackVersionName()
                        } else {
                            specParts.joinToString(" · ").ifBlank { source.name.ifBlank { "版本 ${index + 1}" } }
                        }
                        DrawerActionRow(title, selected = source.id == request.mediaSourceId, focusFirst = index == selectedIdx) {
                            onDismiss()
                            controller.switchMediaSource(source)
                        }
                    }
                }
            }

            TvMoreDrawerPage.Quality -> {
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    itemsIndexed(EmbyQuality.entries) { _, quality ->
                        val isSelected = quality == session.embyQuality
                        DrawerActionRow(quality.label, selected = isSelected, focusFirst = isSelected) {
                            onDismiss()
                            controller.changeEmbyQuality(quality)
                        }
                    }
                }
            }
        }
    }
}

/** 随视频会话加载、匹配并同步弹幕。 */
@Composable
private fun VideoDanmakuHost(
    controller: PlayerRuntimeController,
    danmakuPrefs: DanmakuPreferencesStore,
) {
    val request = controller.request
    val ui = controller.ui
    val session = controller.session
    val repository = controller.repository
    val isTelevision = rememberIsTelevision()
    val danmakuScope = rememberCoroutineScope()
    val danmakuState = remember(request.url, request.itemId) { VideoDanmakuSessionState() }

    /** 在后台解析弹幕并重建播放时间轴。 */
    suspend fun rebuildTimelineOnWorker(rawJson: String) {
        val options = danmakuPrefs.toFilterOptions(danmakuState.shiftMs.toLong())
        val prepared = withContext(Dispatchers.Default) {
            RustCoreBridge.prepareDanmakuTimeline(rawJson, options)
        }
        danmakuState.totalCount = prepared.items.size
        ui.danmakuOverlayRef?.let { overlay ->
            overlay.applyPreferences(danmakuPrefs)
            overlay.loadTimeline(prepared.items, controller.activeCurrentPositionMs())
            overlay.syncPlayback(
                positionMs = controller.activeCurrentPositionMs(),
                playing = controller.activeIsPlaying(),
                rate = controller.currentSelectedSpeed,
                inPip = ui.isInPipMode,
            )
        }
    }

    /** 按分集加载弹幕并支持手动刷新。 */
    suspend fun loadEpisodeComments(epId: Long, forceRefresh: Boolean = false) {
        val repo = repository ?: return
        val res = withContext(Dispatchers.IO) {
            repo.fetchDanmakuComments(epId, forceRefresh = forceRefresh)
        }
        res.onSuccess { payload ->
            danmakuState.rawJson = payload.rawJson
            rebuildTimelineOnWorker(payload.rawJson)
        }
    }

    LaunchedEffect(request.itemId, request.server, request.danmakuEnabled, repository) {
        if (!request.danmakuEnabled || repository == null) {
            ui.danmakuOverlayRef?.stopAndClear()
            return@LaunchedEffect
        }
        val matchRes = withContext(Dispatchers.IO) {
            repository.matchDanmaku(
                itemId = request.itemId.ifBlank { null },
                server = request.server.ifBlank { null },
                title = request.title.ifBlank { null },
                seriesName = request.seriesName,
                seasonNumber = request.seasonNumber,
                episodeNumber = request.episodeNumber,
                year = request.year,
                tmdbId = request.tmdbId,
                fileName = request.fileName,
                fileSize = request.fileSize,
                durationMs = session.durationMs.takeIf { it > 1_000L },
            )
        }
        matchRes.onSuccess { resp ->
            danmakuState.fromBinding = resp.fromBinding
            danmakuState.candidates = resp.candidates
            danmakuState.shiftMs = resp.shiftMs
            val ep = resp.episode
            if (resp.matched && ep != null && ep.episodeId > 0L) {
                danmakuState.episodeId = ep.episodeId
                danmakuState.animeId = ep.animeId
                danmakuState.animeTitle = ep.animeTitle
                danmakuState.episodeTitle = ep.episodeTitle
                loadEpisodeComments(ep.episodeId, forceRefresh = false)
            } else {
                danmakuState.episodeId = null
                danmakuState.rawJson = null
                danmakuState.totalCount = 0
                ui.danmakuOverlayRef?.stopAndClear()
            }
        }
    }

    LaunchedEffect(ui.danmakuPrefsVersion, ui.danmakuVisible, ui.danmakuOverlayRef) {
        if (!request.danmakuEnabled) return@LaunchedEffect
        ui.danmakuOverlayRef?.applyPreferences(danmakuPrefs)
        val raw = danmakuState.rawJson
        if (!raw.isNullOrBlank()) {
            rebuildTimelineOnWorker(raw)
        }
    }

    if (ui.showDanmakuSettingsSheet && request.danmakuEnabled) {
        val matchedSummary = listOfNotNull(
            danmakuState.animeTitle?.takeIf { it.isNotBlank() },
            danmakuState.episodeTitle?.takeIf { it.isNotBlank() },
        ).joinToString(" · ")
        DanmakuSettingsBottomSheet(
            prefs = danmakuPrefs,
            matchedSummary = matchedSummary,
            totalCount = danmakuState.totalCount,
            fromBinding = danmakuState.fromBinding,
            shiftMs = danmakuState.shiftMs,
            onPreferencesChanged = {
                ui.danmakuVisible = danmakuPrefs.enabled
                ui.danmakuPrefsVersion++
            },
            onShiftChanged = { nextShift ->
                danmakuState.shiftMs = nextShift
                ui.danmakuPrefsVersion++
            },
            onSaveShiftToServer = {
                val epId = danmakuState.episodeId
                if (repository != null && epId != null && epId > 0L) {
                    repository.saveDanmakuBinding(
                        server = request.server.ifBlank { null },
                        itemId = request.itemId.ifBlank { null },
                        tmdbId = request.tmdbId,
                        seasonNumber = request.seasonNumber,
                        episodeNumber = request.episodeNumber,
                        episodeId = epId,
                        animeId = danmakuState.animeId,
                        animeTitle = danmakuState.animeTitle.orEmpty(),
                        episodeTitle = danmakuState.episodeTitle.orEmpty(),
                        shiftMs = danmakuState.shiftMs,
                    ).onSuccess {
                        danmakuState.fromBinding = true
                    }
                }
            },
            onOpenManualMatch = {
                ui.showDanmakuSettingsSheet = false
                ui.showDanmakuMatchSheet = true
            },
            onForceRefresh = {
                val epId = danmakuState.episodeId
                if (epId != null && epId > 0L) {
                    loadEpisodeComments(epId, forceRefresh = true)
                }
            },
            onDismiss = {
                ui.showDanmakuSettingsSheet = false
                if (isTelevision && ui.returnToMoreOnSheetBack) {
                    ui.returnToMoreOnSheetBack = false
                    ui.moreDrawerPage = TvMoreDrawerPage.Root
                    ui.showTopMoreMenu = true
                }
                ui.bumpInteraction()
            },
        )
    }

    if (ui.showDanmakuMatchSheet && request.danmakuEnabled && repository != null) {
        val initialQuery = remember(request.seriesName, request.title, request.fileName) {
            RustCoreBridge.normalizeDanmakuTitle(
                request.seriesName?.takeIf { it.isNotBlank() }
                    ?: request.title.takeIf { it.isNotBlank() }
                    ?: request.fileName.orEmpty(),
            )
        }
        DanmakuManualMatchBottomSheet(
            repository = repository,
            initialKeyword = initialQuery,
            initialCandidates = danmakuState.candidates,
            fromBinding = danmakuState.fromBinding,
            onSelectEpisode = { cand ->
                danmakuState.episodeId = cand.episodeId
                danmakuState.animeId = cand.animeId
                danmakuState.animeTitle = cand.animeTitle
                danmakuState.episodeTitle = cand.episodeTitle
                danmakuState.shiftMs = cand.shiftMs
                repository.saveDanmakuBinding(
                    server = request.server.ifBlank { null },
                    itemId = request.itemId.ifBlank { null },
                    tmdbId = request.tmdbId,
                    seasonNumber = request.seasonNumber,
                    episodeNumber = request.episodeNumber,
                    episodeId = cand.episodeId,
                    animeId = cand.animeId,
                    animeTitle = cand.animeTitle,
                    episodeTitle = cand.episodeTitle,
                    shiftMs = cand.shiftMs,
                ).onSuccess {
                    danmakuState.fromBinding = true
                }
                danmakuScope.launch {
                    loadEpisodeComments(cand.episodeId, forceRefresh = false)
                }
                ui.hudMessage = "已切换弹幕：${cand.animeTitle}"
            },
            onUnbind = {
                repository.deleteDanmakuBinding(
                    server = request.server.ifBlank { null },
                    itemId = request.itemId.ifBlank { null },
                    tmdbId = request.tmdbId,
                    seasonNumber = request.seasonNumber,
                    episodeNumber = request.episodeNumber,
                ).onSuccess {
                    danmakuState.fromBinding = false
                    val reMatch = withContext(Dispatchers.IO) {
                        repository.matchDanmaku(
                            itemId = request.itemId.ifBlank { null },
                            server = request.server.ifBlank { null },
                            title = request.title.ifBlank { null },
                            seriesName = request.seriesName,
                            seasonNumber = request.seasonNumber,
                            episodeNumber = request.episodeNumber,
                            year = request.year,
                            tmdbId = request.tmdbId,
                            fileName = request.fileName,
                            fileSize = request.fileSize,
                            durationMs = session.durationMs.takeIf { it > 1_000L },
                        )
                    }
                    reMatch.onSuccess { resp ->
                        danmakuState.candidates = resp.candidates
                        danmakuState.shiftMs = resp.shiftMs
                        val ep = resp.episode
                        if (resp.matched && ep != null && ep.episodeId > 0L) {
                            danmakuState.episodeId = ep.episodeId
                            danmakuState.animeId = ep.animeId
                            danmakuState.animeTitle = ep.animeTitle
                            danmakuState.episodeTitle = ep.episodeTitle
                            loadEpisodeComments(ep.episodeId, forceRefresh = false)
                        } else {
                            danmakuState.episodeId = null
                            danmakuState.rawJson = null
                            danmakuState.totalCount = 0
                            ui.danmakuOverlayRef?.stopAndClear()
                        }
                    }
                    ui.hudMessage = "已解除手动绑定并恢复自动匹配"
                }
            },
            onDismiss = {
                ui.showDanmakuMatchSheet = false
                if (isTelevision && ui.returnToMoreOnSheetBack) {
                    ui.returnToMoreOnSheetBack = false
                    ui.moreDrawerPage = TvMoreDrawerPage.Root
                    ui.showTopMoreMenu = true
                }
                ui.bumpInteraction()
            },
        )
    }
}

/**
 * 底部悬浮动态着色迷你播控条：
 * 随封面自动丝绒着色圆角卡片 + 左侧圆形专辑封面 + 柔和主色圆形播放/暂停键 + 同色系下一首圆钮。
 */
@Composable
fun FloatingMiniMusicBar(
    request: MediaPlaybackRequest,
    isPlaying: Boolean,
    onTogglePlay: () -> Unit,
    onNext: () -> Unit,
    onExpand: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val miniArtModel: Any? = request.artworkUrl?.takeIf { it.isNotBlank() }
        ?: request.artworkBytes?.takeIf { it.isNotEmpty() }
    val playerPalette = rememberArtworkPlayerPalette(request.artworkUrl, request.artworkBytes)
    val shape = RoundedCornerShape(22.dp)
    Surface(
        onClick = onExpand,
        shape = shape,
        color = playerPalette.canvas,
        shadowElevation = 10.dp,
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .background(playerPalette.buttonBg),
                contentAlignment = Alignment.Center,
            ) {
                if (miniArtModel != null) {
                    AsyncImage(
                        model = miniArtModel,
                        contentDescription = request.title,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = playerPalette.accent)
                }
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(
                    text = request.title,
                    color = playerPalette.onCanvas,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (request.subtitle.isNotBlank()) {
                    Text(
                        text = request.subtitle,
                        color = playerPalette.onCanvas.copy(alpha = 0.74f),
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Surface(
                onClick = onTogglePlay,
                shape = CircleShape,
                color = playerPalette.accent,
                contentColor = playerPalette.onAccent,
                modifier = Modifier.size(40.dp),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                        contentDescription = "播放或暂停",
                        tint = playerPalette.onAccent,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }
            Surface(
                onClick = onNext,
                shape = CircleShape,
                color = playerPalette.buttonBg,
                contentColor = playerPalette.onButtonBg,
                modifier = Modifier.size(40.dp),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = Icons.Rounded.SkipNext,
                        contentDescription = "下一首",
                        tint = playerPalette.onButtonBg,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
            IconButton(onClick = onClose) {
                Icon(
                    Icons.Rounded.Close,
                    contentDescription = "关闭",
                    tint = playerPalette.onCanvas.copy(alpha = 0.74f),
                    modifier = Modifier.size(18.dp),
                )
            }
        }
    }
}

/** 提供当前媒体的投放选项。 */
@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CastOptionsBottomSheet(
    visible: Boolean,
    controller: PlayerRuntimeController,
    onDismiss: () -> Unit,
) {
    if (!visible) return
    val colors = LocalMoviePilotColors.current
    val request = controller.request
    val ctx = controller.context

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(
                text = "投屏与输出设备",
                color = colors.textPrimary,
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
            )
            Text(
                text = "使用系统无线显示或选择音频输出设备。",
                color = colors.textSecondary,
                fontSize = 12.sp,
            )

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfaceContainerLow)
                    .remoteFocusHighlight(RoundedCornerShape(16.dp))
                    .clickable {
                        onDismiss()
                        val launched = runCatching {
                            ctx.startActivity(
                                Intent(Settings.ACTION_CAST_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                            true
                        }.getOrElse {
                            runCatching {
                                ctx.startActivity(
                                    Intent(Settings.ACTION_WIRELESS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                                )
                                true
                            }.getOrDefault(false)
                        }
                        if (!launched) {
                            controller.ui.hudMessage = "请从系统快捷控制面板开启无线投屏"
                        }
                    }
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(Icons.Rounded.Cast, contentDescription = null, tint = colors.accent, modifier = Modifier.size(22.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text("系统无线投屏（Miracast）", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    Text("支持外挂特效字幕与实时弹幕", color = colors.textSecondary, fontSize = 12.sp)
                }
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfaceContainerLow)
                    .remoteFocusHighlight(RoundedCornerShape(16.dp))
                    .clickable {
                        onDismiss()
                        val launched = runCatching {
                            val panelIntent = Intent("com.android.settings.panel.action.MEDIA_OUTPUT")
                                .putExtra("com.android.settings.panel.extra.PACKAGE_NAME", ctx.packageName)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            ctx.startActivity(panelIntent)
                            true
                        }.getOrElse {
                            runCatching {
                                ctx.startActivity(
                                    Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                                )
                                true
                            }.getOrDefault(false)
                        }
                        if (!launched) {
                            controller.ui.hudMessage = "请从系统音量面板切换输出设备"
                        }
                    }
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(Icons.Rounded.GraphicEq, contentDescription = null, tint = colors.accent, modifier = Modifier.size(22.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text("切换音频输出设备", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    Text("选择蓝牙耳机、无线音箱或系统媒体输出", color = colors.textSecondary, fontSize = 12.sp)
                }
            }

            Spacer(Modifier.height(12.dp))
        }
    }
}
