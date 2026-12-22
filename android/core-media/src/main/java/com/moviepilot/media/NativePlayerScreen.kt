package com.moviepilot.media

import com.moviepilot.media.subtitle.SubtitleFontStore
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
import android.view.LayoutInflater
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
import androidx.compose.animation.animateColorAsState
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
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.horizontalScroll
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

import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.FormatListBulleted
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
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
import androidx.compose.material.icons.rounded.Fullscreen
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Menu
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.LockOpen
import androidx.compose.material.icons.rounded.Lyrics
import androidx.compose.material.icons.rounded.Memory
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
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableIntState
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.app.PictureInPictureModeChangedInfo
import androidx.core.util.Consumer
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.moviepilot.designsystem.ExpressiveDockAction
import com.moviepilot.designsystem.ExpressiveGroupedActionDock
import com.moviepilot.designsystem.ExpressiveMorphingPlayButton
import com.moviepilot.designsystem.ExpressiveSplitIconPair
import com.moviepilot.designsystem.ExpressiveWavySlider
import com.moviepilot.designsystem.LocalAppearanceStore
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.designsystem.rememberIsTelevision
import com.moviepilot.designsystem.remoteFocusHighlight
import com.moviepilot.media.danmaku.DanmakuManualMatchBottomSheet
import com.moviepilot.media.danmaku.DanmakuOverlayView
import com.moviepilot.media.danmaku.DanmakuPreferencesStore
import com.moviepilot.media.danmaku.DanmakuSettingsBottomSheet
import com.moviepilot.media.engine.AndroidPlaybackEngineRouter
import com.moviepilot.media.engine.AudioNightModeEffect
import com.moviepilot.media.bluray.BlurayKey
import com.moviepilot.media.bluray.BlurayMainPlayback
import com.moviepilot.media.bluray.BlurayPlaybackSession
import com.moviepilot.media.bluray.BlurayPlaybackSessions
import com.moviepilot.media.engine.EngineTrackItem
import com.moviepilot.media.engine.MpvPlaybackEngine
import com.moviepilot.media.engine.ResolvedAndroidEngine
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
import java.util.concurrent.atomic.AtomicBoolean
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
    /** 原生蓝光菜单会话 id；非空时播放器把 libbluray 的 IG/PG 层叠在视频画面上。 */
    val blurayMenuSessionId: String = "",
    /** 当前播放的是菜单画面本身（背景视频 + IG 按钮），而不是正片。 */
    val blurayMenuMode: Boolean = false,
    val chapters: List<PlaybackChapterDto> = emptyList(),
    val queue: List<MediaPlaybackRequest> = emptyList(),
    val queueIndex: Int = 0,
    val partGroupId: String? = null,
    val partDurationMs: Long? = null,
    val requestedPartItemId: String? = null,
    val initialPositionMsOverride: Long? = null,
    val lazySpec: QueueTrackSpec? = null,
    val isSessionBound: Boolean = true,
    val tempFilePath: String? = null,
    val externalPlayUrl: String? = null,
    /** 本次由用户明确选择外部播放器；统一交由根播放入口处理，回退内播时不再重复外跳。 */
    val externalPlaybackRequested: Boolean = false,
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
    val fileName: String? = null,
    val fileSize: Long? = null,
) {
    /** 用于本地续播存储的稳定资源标识（优先 `itemId`，无 `itemId` 时采用文件路径或流地址）。 */
    val localResumeId: String
        get() = itemId.ifBlank { tempFilePath?.takeIf { it.isNotBlank() } ?: url }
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

/** 格式化媒体服务器播放方式描述（供右上角弹出菜单与内核面板展示，不占用顶部标题空间）。 */
private fun formatPlaybackRouteSummary(routeKind: String): String? = when (routeKind) {
    "emby_hls" -> "Emby 转码 · HLS"
    "server_lan" -> "直流播放 · 局域网直连"
    "server_wan" -> "直流播放 · 外网直连"
    "strm_direct" -> "直流播放 · STRM 直链"
    "mp_proxy" -> "非直流播放 · 后台中转"
    else -> null
}

private const val EXO_EXT_SUB_ID_PREFIX = "mp_ext:"

/** 播放器内可手动添加的外挂字幕格式（MPV 全量支持）。 */
private val LOCAL_SUBTITLE_EXTENSIONS = setOf(
    "ass", "ssa", "srt", "vtt", "sub", "sup", "idx", "smi", "sami", "ttml", "dfxp", "mpl2",
)

/** Media3 可侧载的文本字幕格式；图形字幕（sup/idx/sub）需切到 MPV 内核。 */
private val EXO_TEXT_SUBTITLE_EXTENSIONS = setOf("ass", "ssa", "srt", "vtt", "ttml", "dfxp")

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

private fun subtitleMimeTypeForUrl(url: String): String {
    val lower = url.substringBefore('?').lowercase()
    return when {
        lower.endsWith(".vtt") -> MimeTypes.TEXT_VTT
        lower.endsWith(".ass") || lower.endsWith(".ssa") -> MimeTypes.TEXT_SSA
        else -> MimeTypes.APPLICATION_SUBRIP
    }
}

/**
 * 从播放清单挑选起播阶段需要自动预取并挂载的首选外挂字幕（遵循 `preferredSubtitleId` -> `preferredSubtitleLang` -> `preferChineseSub` 优先级）。
 */
private fun pickInitialExternalSubtitle(
    request: MediaPlaybackRequest,
    prefs: PlaybackPreferencesStore,
): SubtitleTrackItem? {
    if (request.isAudio || request.disableSubtitles || request.subtitles.isEmpty()) return null
    val validSubs = request.subtitles.filter { it.url.isNotBlank() }
    if (validSubs.isEmpty()) return null

    if (!request.preferredSubtitleId.isNullOrBlank()) {
        val targetId = request.preferredSubtitleId.trim()
        validSubs.firstOrNull { it.id == targetId || it.title == targetId }?.let { return it }
    }
    if (!request.preferredSubtitleLang.isNullOrBlank()) {
        val targetLang = request.preferredSubtitleLang.trim().lowercase()
        validSubs.firstOrNull {
            it.language.trim().lowercase() == targetLang ||
                it.title.lowercase().contains(targetLang)
        }?.let { return it }
    }
    // 蓝光导航进入正片：先让导航选择的盘内字幕生效，外挂只作为播放器里的可选项。
    if (request.preferDiscSubtitle) return null
    if (prefs.preferChineseSub) {
        return validSubs
            .map { sub ->
                sub to ChineseSubtitleMatcher.scoreChineseSubtitle(
                    language = sub.language,
                    label = sub.title,
                    isExternal = true,
                )
            }
            .filter { it.second > 0 }
            .maxByOrNull { it.second }
            ?.first
    }
    return null
}

/**
 * 判断已嗅探落盘的外挂字幕是否需要从 Media3 原生内核智能升级至 MPV 全能内核：
 * - 含 `[Fonts]` 内嵌子集化字体的 ASS/SSA（且未忽略特效样式）必须使用 MPV `libass` 渲染；
 * - 用户处于默认自动选核（非强制固定原生内核）且真实格式为 ASS/SSA（如无后缀 URL 或 SRT 实时转 ASS）时自动切 MPV。
 */
private fun shouldUpgradeToMpvForPrefetchedSubtitle(
    prefetched: PrefetchedSubtitle,
    prefs: PlaybackPreferencesStore,
): Boolean {
    if (!prefetched.isAssOrSsa || prefs.ignoreAssStyle) return false
    if (prefetched.hasEmbeddedFonts) return true
    return prefs.videoEngine != "native"
}

private fun upgradeReasonForSubtitle(prefetched: PrefetchedSubtitle): String =
    if (prefetched.hasEmbeddedFonts) {
        "检测到内嵌字体特效字幕，已切换至 MPV 渲染"
    } else {
        "检测到 ASS 特效字幕，已切换至 MPV 渲染"
    }

/**
 * 构建 Media3 `ExoPlayer` 外挂字幕配置：优先采用已预取的本地文件 `Uri` 与嗅探出的真实 `MimeTypes`，
 * 当开启延迟挂载远端字幕时跳过未预取的远端 HTTP URL，杜绝无后缀 MIME 误判与 `Range` 请求触发上游 `501`。
 */
@OptIn(UnstableApi::class)
private fun buildExoSubtitleConfigurations(
    request: MediaPlaybackRequest,
    prefetchedMap: Map<String, PrefetchedSubtitle>,
    deferRemoteSubtitles: Boolean,
    extraSubtitles: List<SubtitleTrackItem> = emptyList(),
): List<MediaItem.SubtitleConfiguration> {
    val allSubtitles = request.subtitles + extraSubtitles
    if (request.isAudio || allSubtitles.isEmpty()) return emptyList()
    val configs = mutableListOf<MediaItem.SubtitleConfiguration>()
    for (sub in allSubtitles) {
        val rawUrl = sub.url.trim()
        if (rawUrl.isBlank()) continue
        val subKey = SubtitlePrefetcher.subtitleKey(sub)
        val prefetched = prefetchedMap[subKey]
        val resolvedUriAndMime: Pair<Uri, String>? = when {
            prefetched != null && prefetched.file.exists() ->
                prefetched.localUri to prefetched.mimeType
            rawUrl.startsWith("file://", ignoreCase = true) ->
                Uri.parse(rawUrl) to subtitleMimeTypeForUrl(rawUrl)
            rawUrl.startsWith("/") ->
                Uri.fromFile(File(rawUrl)) to subtitleMimeTypeForUrl(rawUrl)
            deferRemoteSubtitles -> null
            else -> Uri.parse(rawUrl) to subtitleMimeTypeForUrl(rawUrl)
        }
        if (resolvedUriAndMime != null) {
            val label = sub.title.ifBlank { sub.language.ifBlank { "外挂字幕" } }
            val cfgId = if (deferRemoteSubtitles || prefetched != null) {
                "$EXO_EXT_SUB_ID_PREFIX$subKey"
            } else {
                sub.id.ifBlank { "$EXO_EXT_SUB_ID_PREFIX$subKey" }
            }
            configs += MediaItem.SubtitleConfiguration.Builder(resolvedUriAndMime.first)
                .setMimeType(resolvedUriAndMime.second)
                .setLanguage(sub.language.ifBlank { "und" })
                .setLabel(label)
                .setId(cfgId)
                .build()
        }
    }
    return configs
}

/**
 * 根据播放清单构建完整配置的 `ExoPlayer`：
 * - 使用 `OkHttpDataSource.Factory` 支持自签名 TLS 与跨源重定向自动剥离敏感凭据；
 * - 启用 Media3 音频焦点托管（来电自动闪避/暂停）与拔出耳机自动暂停（`HandleAudioBecomingNoisy`）；
 * - 注入系统锁屏/通知栏/蓝牙媒体元数据与真实嗅探后的本地外挂字幕；
 * - 音频固定以 `1.0x` 原速启动，视频应用用户默认倍速与清晰度上限。
 */
@OptIn(UnstableApi::class)
fun buildConfiguredExoPlayer(
    context: Context,
    request: MediaPlaybackRequest,
    resumePositionOverrideMs: Long? = null,
    activeStreamProvider: (() -> Pair<String, Map<String, String>>)? = null,
    prefetchedSubtitles: Map<String, PrefetchedSubtitle> = emptyMap(),
    deferRemoteSubtitles: Boolean = false,
): ExoPlayer {
    val prefs = PlaybackPreferencesStore(context)
    val allowInsecureTls = request.allowSelfSignedTls ||
        runCatching { NativeSecretStore(context).allowSelfSignedTls }.getOrDefault(false)
    val effectiveOrigin = request.originUrl.ifBlank { request.url }
    val effectiveOriginHeaders = request.sameOriginHeaders.ifEmpty { request.headers }
    val httpFactory = PlaybackHttpDataSource.createFactory(
        originUrl = effectiveOrigin,
        headers = effectiveOriginHeaders,
        allowSelfSignedTls = allowInsecureTls,
        streamUrl = request.url,
        streamHeaders = request.streamHeaders,
        activeStreamProvider = activeStreamProvider,
    )
    val dataSourceFactory = DefaultDataSource.Factory(context, httpFactory)
    val mediaSourceFactory = DefaultMediaSourceFactory(dataSourceFactory)
    val renderersFactory = DefaultRenderersFactory(context)
        .setEnableDecoderFallback(true)
        .setExtensionRendererMode(
            if (prefs.hwDecode) DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON
            else DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER,
        )

    val metadataBuilder = MediaMetadata.Builder()
        .setTitle(request.title)
        .setDisplayTitle(request.title)
    if (request.subtitle.isNotBlank()) {
        metadataBuilder.setArtist(request.subtitle)
        metadataBuilder.setSubtitle(request.subtitle)
    }
    if (request.albumTitle.isNotBlank()) {
        metadataBuilder.setAlbumTitle(request.albumTitle)
    }
    request.artworkBytes?.takeIf { it.isNotEmpty() }?.let { bytes ->
        metadataBuilder.setArtworkData(bytes, MediaMetadata.PICTURE_TYPE_FRONT_COVER)
    }
    request.artworkUrl?.takeIf { it.isNotBlank() }?.let { art ->
        metadataBuilder.setArtworkUri(Uri.parse(art))
    }

    val itemBuilder = MediaItem.Builder()
        .setUri(Uri.parse(request.url))
        .setMediaMetadata(metadataBuilder.build())

    if (request.subtitles.isNotEmpty()) {
        val subConfigs = buildExoSubtitleConfigurations(
            request = request,
            prefetchedMap = prefetchedSubtitles,
            deferRemoteSubtitles = deferRemoteSubtitles,
        )
        if (subConfigs.isNotEmpty()) {
            itemBuilder.setSubtitleConfigurations(subConfigs)
        }
    }

    val audioAttributes = AudioAttributes.Builder()
        .setUsage(C.USAGE_MEDIA)
        .setContentType(if (request.isAudio) C.AUDIO_CONTENT_TYPE_MUSIC else C.AUDIO_CONTENT_TYPE_MOVIE)
        .build()

    val isLargeBuffer = prefs.bufferProfile == "large"
    val loadControl = DefaultLoadControl.Builder()
        .setBufferDurationsMs(
            if (isLargeBuffer) 30_000 else 15_000,
            if (isLargeBuffer) 120_000 else 50_000,
            if (request.isAudio) (if (isLargeBuffer) 1_000 else 500) else (if (isLargeBuffer) 2_500 else 1_000),
            if (request.isAudio) (if (isLargeBuffer) 2_000 else 1_000) else (if (isLargeBuffer) 5_000 else 2_000),
        )
        .setPrioritizeTimeOverSizeThresholds(true)
        .build()

    // 仅视频应用默认倍速偏好；音乐固定 1.0x 原速启动
    val initialSpeed = if (request.isAudio) 1.0f else prefs.defaultSpeed.coerceIn(0.5f, 2.0f)
    val effectiveStartMs = (resumePositionOverrideMs ?: request.resumePositionMs).coerceAtLeast(0L)

    return ExoPlayer.Builder(context, renderersFactory)
        .setMediaSourceFactory(mediaSourceFactory)
        .setLoadControl(loadControl)
        .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ true)
        .setHandleAudioBecomingNoisy(true)
        .build()
        .apply {
            // 蓝光菜单背景视频循环播放，避免菜单停在最后一帧。
            if (request.blurayMenuMode) {
                repeatMode = Player.REPEAT_MODE_ONE
            }
            // 将初始位置与媒体一起提交，prepare 前就确定解码起点。
            setMediaItem(itemBuilder.build(), effectiveStartMs)
            playbackParameters = PlaybackParameters(initialSpeed)
            if (!request.isAudio) {
                when (prefs.defaultQuality) {
                    "720p", "流畅省流" -> {
                        trackSelectionParameters = trackSelectionParameters
                            .buildUpon()
                            .setMaxVideoSize(1280, 720)
                            .build()
                    }
                    "1080p" -> {
                        trackSelectionParameters = trackSelectionParameters
                            .buildUpon()
                            .setMaxVideoSize(1920, 1080)
                            .build()
                    }
                }
            }
            prepare()
            playWhenReady = true
        }
}

@Immutable
private data class PlayerExpressivePalette(
    val canvas: Color,
    val accent: Color,
    val onAccent: Color,
    val dock: Color,
    val buttonBg: Color,
)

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

    val animCanvas by animateColorAsState(extracted.canvas, tween(420), label = "playerCanvas")
    val animAccent by animateColorAsState(extracted.accent, tween(420), label = "playerAccent")
    val animOnAccent by animateColorAsState(extracted.onAccent, tween(420), label = "playerOnAccent")
    val animDock by animateColorAsState(extracted.dock, tween(420), label = "playerDock")
    val animBtn by animateColorAsState(extracted.buttonBg, tween(420), label = "playerBtn")
    return PlayerExpressivePalette(animCanvas, animAccent, animOnAccent, animDock, animBtn)
}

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

private data class ResolvedTrackChoice(
    val label: String,
    val language: String?,
    val trackId: String?,
    val group: Tracks.Group?,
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

/** 三端统一的画面适应、裁剪和拉伸选项，映射到 Media3 原生比例常量。 */
@OptIn(UnstableApi::class)
private val VIDEO_RESIZE_MODES: List<Pair<Int, String>> = listOf(
    AspectRatioFrameLayout.RESIZE_MODE_FIT to "自适应",
    AspectRatioFrameLayout.RESIZE_MODE_ZOOM to "铺满裁剪",
    AspectRatioFrameLayout.RESIZE_MODE_FILL to "拉伸填充",
)

/** 支持的全量倍速档位（与播放偏好页一致）。 */
val PLAYER_SUPPORTED_SPEEDS: List<Float> = listOf(0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f)

/** 跨内核切换保留播放界面状态，方向锁独立于系统自动旋转。 */
@Stable
private class PlayerUiPersistentState(
    initialResizeMode: Int,
    initialOrientation: Int,
    initialInPip: Boolean,
    initialShuffle: Boolean,
    initialRepeatMode: Int,
    initialDanmakuVisible: Boolean,
) {
    var controlsVisible by mutableStateOf(true)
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
    var showAudioTrackSheet by mutableStateOf(false)
    var showSpeedSheet by mutableStateOf(false)
    var showEngineSheet by mutableStateOf(false)
    var showCastSheet by mutableStateOf(false)
    var showTopMoreMenu by mutableStateOf(false)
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
            showSpeedSheet || showEngineSheet || showCastSheet || showTopMoreMenu ||
            showChapterSheet || showDanmakuSettingsSheet || showDanmakuMatchSheet ||
            showBlurayRemote || showPlaybackInfo
    /** 更新交互时间，菜单或拖动期间延后自动隐藏控制栏。 */
    fun bumpInteraction() {
        lastInteractionTick = System.currentTimeMillis()
    }

    /** 进入画中画前关闭当前面板。 */
    fun dismissSheetsOnPipEnter() {
        showTopMoreMenu = false
        showChapterSheet = false
        showSubtitleSheet = false
        showAudioTrackSheet = false
        showQueueSheet = false
        showSpeedSheet = false
        showEngineSheet = false
        showCastSheet = false
        showDanmakuSettingsSheet = false
        showDanmakuMatchSheet = false
        showBlurayRemote = false
        showPlaybackInfo = false
    }
}

@Stable
private class PlayerSessionState(
    request: MediaPlaybackRequest,
    ownsPlayer: Boolean,
    primaryEngineId: String,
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

    var currentRouteKind by mutableStateOf(request.activeRouteKind)
    var embyQuality by mutableStateOf(EmbyQuality.ORIGINAL)
    var decodedSize by mutableStateOf("")
    var qualityError by mutableStateOf("")
    var qualitySwitchJob: Job? = null
    var directUrl = request.url
    var directHeaders = request.streamHeaders
    var encodingUsed = false
    var refreshedTracker: PlaybackSyncSessionTracker? = null
    val supportsEmbyQuality = request.serverType.equals("emby", true) && !request.isAudio &&
        !request.isBlurayDisc && request.activeRouteKind in setOf("server_lan", "server_wan") &&
        request.streamHeaders.any { it.key.equals("X-Emby-Token", true) && it.value.isNotBlank() } &&
        embyQualityUrl(request.url, EmbyQuality.HD, "") != null
    var activeEngineKind by mutableStateOf(
        if (ownsPlayer && !request.isAudio) {
            ResolvedAndroidEngine.fromId(primaryEngineId)
        } else {
            ResolvedAndroidEngine.NATIVE
        },
    )
    var engineCarryPositionMs by mutableLongStateOf(bestInitialResumeMs)
    val suppressStopForEngineSwitchRef: AtomicBoolean = AtomicBoolean(false)
    var didAutoFallbackEngine by mutableStateOf(false)
    var playbackLoadFailed by mutableStateOf(false)
    /** 活动内核完成初始加载后才展示视频播放控件。 */
    var videoReadyForControls by mutableStateOf(false)
    /** 蓝光正片/特典自然播完，等待回到盘内顶层菜单。 */
    var blurayTitleEnded by mutableStateOf(false)
    var mpvAudioTracks by mutableStateOf<List<EngineTrackItem>>(emptyList())
    var mpvSubtitleTracks by mutableStateOf<List<EngineTrackItem>>(emptyList())
    /** 播放器内字幕时间差（秒）；每次播放重置，仅 MPV 内核生效。 */
    var subtitleDelaySeconds by mutableFloatStateOf(0f)
    var positionMs by mutableLongStateOf(bestInitialResumeMs.coerceAtLeast(0L))
    var durationMs by mutableLongStateOf(request.blurayMainPlayback?.durationMs ?: 1L)
    var activePreferredAudioLang by mutableStateOf(request.preferredAudioLang)
    var activePreferredSubtitleLang by mutableStateOf(request.preferredSubtitleLang)
    var activeDisableSubtitles by mutableStateOf(request.disableSubtitles)
    var appliedInitialTracks by mutableStateOf(false)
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
    var mpvEngineHolder by mutableStateOf<MpvPlaybackEngine?>(null)
    /** 刚发生内核热切换：用于放行中途接流的失败回退与诊断。 */
    var engineJustSwitched by mutableStateOf(false)
    var mpvFallbackRoutes: ArrayDeque<PlaybackRouteDto> = buildFallbackRoutesDeque(request)
}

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
    val exoPlayer: ExoPlayer?,
    val isMpvActive: Boolean,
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
        get() = !request.isAudio && request.queue.size > 1 && request.queueIndex > 0

    val hasNextVideoEpisode: Boolean
        get() = !request.isAudio && request.queue.size > 1 && request.queueIndex + 1 < request.queue.size

    val nextVideoEpisode: MediaPlaybackRequest?
        get() = if (hasNextVideoEpisode) request.queue.getOrNull(request.queueIndex + 1) else null

    val currentSelectedSpeed: Float
        get() = speeds[speedIndex.coerceIn(0, speeds.lastIndex)]

    fun notifyMetadataEnriched(enriched: MediaPlaybackRequest) {
        latestMetadataEnrichedState.value?.invoke(enriched)
    }

    fun activeCurrentPositionMs(): Long =
        if (isMpvActive) {
            session.mpvEngineHolder?.positionMs ?: session.positionMs
        } else {
            exoPlayer?.currentPosition?.coerceAtLeast(0L) ?: session.positionMs
        }

    /** 光盘章节、滑杆及续播使用盘内正片总时长。 */
    fun activeDurationMs(): Long =
        request.blurayMainPlayback?.durationMs ?: if (isMpvActive) {
            session.mpvEngineHolder?.durationMs ?: session.durationMs
        } else {
            exoPlayer?.duration?.coerceAtLeast(0L) ?: session.durationMs
        }

    fun activeIsPlaying(): Boolean =
        if (isMpvActive) {
            session.mpvEngineHolder?.isPlaying ?: isPlaying
        } else {
            exoPlayer?.isPlaying == true
        }

    fun activePlay() {
        if (isMpvActive) {
            if (session.playbackLoadFailed) {
                session.playbackLoadFailed = false
                val curRoute = session.activeStreamRouteRef.get()
                session.mpvEngineHolder?.reloadWithRoute(curRoute.first, curRoute.second)
            } else {
                session.mpvEngineHolder?.play()
            }
        } else {
            exoPlayer?.let { ep ->
                if (session.playbackLoadFailed || ep.playbackState == Player.STATE_IDLE) {
                    session.playbackLoadFailed = false
                    ep.prepare()
                }
                ep.play()
            }
        }
    }

    fun activePause() {
        if (isMpvActive) session.mpvEngineHolder?.pause() else exoPlayer?.pause()
    }

    fun activeSeekTo(targetMs: Long) {
        val clamped = targetMs.coerceAtLeast(0L)
        if (isMpvActive) {
            session.mpvEngineHolder?.seekTo(clamped)
            session.positionMs = clamped
        } else {
            exoPlayer?.seekTo(clamped)
        }
        ui.danmakuOverlayRef?.syncPlayback(
            positionMs = clamped,
            playing = activeIsPlaying(),
            rate = currentSelectedSpeed,
            inPip = ui.isInPipMode,
        )
    }

    fun activeSetSpeed(spd: Float) {
        if (isMpvActive) {
            session.mpvEngineHolder?.setSpeed(spd)
        } else {
            exoPlayer?.playbackParameters = PlaybackParameters(spd)
        }
        ui.danmakuOverlayRef?.syncPlayback(
            positionMs = activeCurrentPositionMs(),
            playing = activeIsPlaying(),
            rate = spd,
            inPip = ui.isInPipMode,
        )
    }

    /** 本地续播只记录普通视频与蓝光主正片；菜单背景、特典不写。 */
    fun recordResumeHistory(positionMs: Long, durationMs: Long) {
        if (request.blurayMenuMode) return
        if (request.isBlurayDisc && !request.blurayMainFeature) return
        localHistoryStore.recordPlaybackProgress(
            instanceUrl,
            request.server,
            request.localResumeId,
            positionMs,
            durationMs,
        )
    }

    /** HLS 分片由原生内核同源鉴权，换流沿用当前进度与外挂字幕。 */
    fun changeEmbyQuality(quality: EmbyQuality) {
        if (!session.supportsEmbyQuality || quality == session.embyQuality) return
        if (session.qualitySwitchJob?.isActive == true) return
        val repo = repository ?: return
        val deviceId = repo.playbackProgressReporter.clientId
        val refresh = quality != EmbyQuality.ORIGINAL && session.encodingUsed
        val oldRoute = session.activeStreamRouteRef.get()
        val stop = stopEmbyEncodingRequest(oldRoute.first)
        val player = exoPlayer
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
                    player?.stop()
                    dispatchVideoSync("stop", posOverrideMs = position, durOverrideMs = oldDuration, pausedOverride = true)
                    session.directUrl = route.url
                    session.directHeaders = route.headers
                    session.refreshedTracker = PlaybackSyncSessionTracker(id)
                    hasEmittedVideoStart = false
                } else {
                    position = activeCurrentPositionMs().coerceAtLeast(0L)
                    player?.stop()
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
        if (isMpvActive) {
            switchVideoEngine(ResolvedAndroidEngine.NATIVE, "已切换原生内核播放转码流")
        } else {
            exoPlayer?.let { player ->
                val item = player.currentMediaItem?.buildUpon() ?: MediaItem.Builder()
                player.setMediaItem(item.setUri(Uri.parse(url)).build(), position)
                player.prepare()
            }
            ui.hudMessage = "画质 · ${quality.label}"
        }
    }

    /** 播放器内一键热切换内核：保留当前进度与 `play_session_id`，绝不向媒体服务器发送 `stopped`。 */
    fun switchVideoEngine(target: ResolvedAndroidEngine, reasonNotice: String? = null) {
        // 蓝光导航固定 mpv，禁止内核热切换，避免盘内字幕/菜单失效。
        if (!ownsPlayer || request.isAudio || request.isBlurayDisc || target == session.activeEngineKind) return
        if (target == ResolvedAndroidEngine.ENHANCED) session.qualitySwitchJob?.cancel()
        if (target == ResolvedAndroidEngine.ENHANCED && session.embyQuality != EmbyQuality.ORIGINAL) {
            session.embyQuality = EmbyQuality.ORIGINAL
            session.currentRouteKind = request.activeRouteKind
            session.activeStreamRouteRef.set(session.directUrl to session.directHeaders)
        }
        session.engineCarryPositionMs = activeCurrentPositionMs().coerceAtLeast(0L)
        session.suppressStopForEngineSwitchRef.set(true)
        session.playbackLoadFailed = false
        session.invalidatePlaybackInfo()
        // 中途切换时重新构建回退队列，避免沿用开局已消费的路由快照。
        session.mpvFallbackRoutes = buildFallbackRoutesDeque(request)
        session.engineJustSwitched = true
        session.mpvAudioTracks = emptyList()
        session.mpvSubtitleTracks = emptyList()
        session.activeEngineKind = target
        ui.hudMessage = reasonNotice ?: "已切换至 ${target.displayName}"
    }

    fun resolveSelectedAudioIndex(): Int? {
        if (isMpvActive) {
            val idx = session.mpvAudioTracks.indexOfFirst { it.isSelected }
            return if (idx >= 0) idx else null
        }
        val ep = exoPlayer ?: return null
        var ordinal = 0
        for (grp in ep.currentTracks.groups) {
            if (grp.type != C.TRACK_TYPE_AUDIO) continue
            for (i in 0 until grp.length) {
                if (grp.isTrackSelected(i)) return ordinal
                ordinal++
            }
        }
        return null
    }

    fun resolveSelectedSubtitleIndex(): Int? {
        if (isMpvActive) {
            val idx = session.mpvSubtitleTracks.indexOfFirst { it.isSelected }
            return if (idx >= 0) idx else -1
        }
        val ep = exoPlayer ?: return null
        if (ep.trackSelectionParameters.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT)) {
            return -1
        }
        var ordinal = 0
        for (grp in ep.currentTracks.groups) {
            if (grp.type != C.TRACK_TYPE_TEXT) continue
            for (i in 0 until grp.length) {
                if (grp.isTrackSelected(i)) return ordinal
                ordinal++
            }
        }
        return null
    }

    /** 播放器内调整字幕字号：写回全局偏好，MPV 与原生内核都实时生效。 */
    fun setSubtitleScale(scale: Float) {
        playbackPrefs.updateSubtitleScale(scale)
        if (isMpvActive) session.mpvEngineHolder?.setSubtitleScale(playbackPrefs.subtitleScale)
    }

    /** 播放器内调整字幕时间差；仅 MPV 内核支持，原生内核不提供该能力。 */
    fun setSubtitleDelay(delaySeconds: Float) {
        if (!isMpvActive) return
        val clamped = delaySeconds.coerceIn(-5f, 5f)
        session.subtitleDelaySeconds = clamped
        session.mpvEngineHolder?.setSubtitleDelay(clamped)
    }

    /** 重置本轮字幕调节：字号回 100%，时间差回 0。 */
    fun resetSubtitleAdjustments() {
        setSubtitleScale(1.0f)
        if (isMpvActive) {
            session.subtitleDelaySeconds = 0f
            session.mpvEngineHolder?.setSubtitleDelay(0f)
        }
    }

    fun dispatchVideoSync(
        trigger: String,
        posOverrideMs: Long? = null,
        durOverrideMs: Long? = null,
        pausedOverride: Boolean? = null,
    ) {
        if (!ownsPlayer || request.isAudio) return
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
                playMethod = if (session.embyQuality == EmbyQuality.ORIGINAL) "DirectPlay" else "Transcode",
                durationMs = dur.takeIf { it > 0L },
                audioStreamIndex = audioIdx,
                subtitleStreamIndex = subIdx,
            )
        } else {
            latestReportProgressState.value?.invoke(decision.positionMs, dur, decision.isPaused, decision.state)
        }
    }

    private fun buildCarryOverEpisodeRequest(target: MediaPlaybackRequest, nextIndex: Int): MediaPlaybackRequest =
        target.copy(
            queue = request.queue,
            queueIndex = nextIndex,
            preferredAudioLang = session.activePreferredAudioLang,
            preferredSubtitleLang = session.activePreferredSubtitleLang,
            disableSubtitles = session.activeDisableSubtitles,
        )

    fun closeVideoCleanly() {
        if (ownsPlayer && !request.isAudio) {
            val pos = activeCurrentPositionMs().coerceAtLeast(0L)
            val dur = activeDurationMs().coerceAtLeast(0L)
            recordResumeHistory(pos, dur)
            dispatchVideoSync("stop", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = true)
        }
        latestCloseState.value.invoke()    }

    /** 切换分集或分段，可携带累计时间轴映射后的段内起点。 */
    fun switchVideoEpisode(nextIdx: Int, positionMs: Long? = null) {
        val target = request.queue.getOrNull(nextIdx) ?: return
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

    /** 累计进度拖动跨越分段时切换流，段内拖动直接交给当前解码器。 */
    fun seekTimeline(positionMs: Long) {
        val target = MultipartPlaybackTimeline.from(request, session.durationMs)?.target(positionMs)
        if (target != null && target.first != request.queueIndex) switchVideoEpisode(target.first, target.second)
        else activeSeekTo(target?.second ?: positionMs)
    }

    /** 蓝光菜单选中电影后切换到正片流；菜单背景播放不计入条目进度。 */
    fun switchToRequest(next: MediaPlaybackRequest) {
        latestSwitchRequestState.value?.invoke(next)
    }

    /** 当 Media3 轨道列表就绪或动态注入外挂字幕后，确保当前选中的预取外挂字幕被精确激活。 */
    fun applySelectedExternalSubtitleToExoIfPresent(tracks: Tracks) {
        val ep = exoPlayer ?: return
        val targetSubKey = session.selectedExternalSubKey ?: return
        if (request.isAudio || session.activeDisableSubtitles) return
        val targetTrackId = "$EXO_EXT_SUB_ID_PREFIX$targetSubKey"
        for (grp in tracks.groups) {
            if (grp.type != C.TRACK_TYPE_TEXT) continue
            for (i in 0 until grp.length) {
                val fmt = grp.getTrackFormat(i)
                if (fmt.id == targetTrackId || fmt.id?.endsWith(":$targetTrackId") == true) {
                    val isTextDisabled = ep.trackSelectionParameters.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT)
                    if (isTextDisabled || !grp.isTrackSelected(i)) {
                        ep.trackSelectionParameters = ep.trackSelectionParameters
                            .buildUpon()
                            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                            .setOverrideForType(TrackSelectionOverride(grp.mediaTrackGroup, i))
                            .build()
                        ui.tracksVersion++
                    }
                    return
                }
            }
        }
    }

    /** 将新预取落盘的外挂字幕动态注入 Media3 当前播放项并保持当前播放进度无缝对齐。 */
    private fun injectPrefetchedSubtitlesIntoExo(selectKey: String?) {
        val ep = exoPlayer ?: return
        val curItem = ep.currentMediaItem ?: return
        val curUri = curItem.localConfiguration?.uri ?: Uri.parse(request.url)
        val curMeta = curItem.mediaMetadata
        val subConfigs = buildExoSubtitleConfigurations(
            request = request,
            prefetchedMap = session.prefetchedSubtitles.toMap(),
            deferRemoteSubtitles = true,
            extraSubtitles = session.localSubtitles.values.toList(),
        )
        val updatedItem = MediaItem.Builder()
            .setUri(curUri)
            .setMediaMetadata(curMeta)
            .setSubtitleConfigurations(subConfigs)
            .build()
        val currentPos = ep.currentPosition.coerceAtLeast(0L)
        val wasPlayWhenReady = ep.playWhenReady
        if (selectKey != null) {
            session.selectedExternalSubKey = selectKey
            session.activeDisableSubtitles = false
        }
        ep.setMediaItem(updatedItem, currentPos)
        ep.prepare()
        ep.playWhenReady = wasPlayWhenReady
    }

    /**
     * 应用预取成功的外挂字幕：
     * - 若检测到内嵌 `[Fonts]` 字体或自动模式下嗅探出 ASS/SSA，自动热切至 MPV 渲染完整特效与子集化字体；
     * - 否则挂载至当前活动内核（MPV `sub-add` 或 Media3 本地 `SubtitleConfiguration`），自动对齐当前时间轴。
     */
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

        if (
            !isMpvActive &&
            ownsPlayer &&
            !request.isAudio &&
            shouldUpgradeToMpvForPrefetchedSubtitle(prefetched, playbackPrefs)
        ) {
            switchVideoEngine(
                ResolvedAndroidEngine.ENHANCED,
                upgradeReasonForSubtitle(prefetched),
            )
            return
        }

        val label = sub.title.ifBlank { sub.language.ifBlank { "外挂字幕" } }
        if (isMpvActive) {
            session.mpvEngineHolder?.addExternalSubtitleFile(
                localFilePath = prefetched.file.absolutePath,
                title = label,
                language = sub.language,
                select = true,
            )
        } else {
            injectPrefetchedSubtitlesIntoExo(selectKey = subKey)
            exoPlayer?.currentTracks?.let { applySelectedExternalSubtitleToExoIfPresent(it) }
        }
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
        // 图形字幕（sup/idx/sub）等 Media3 无法解析，提示先切到 MPV 内核。
        if (!isMpvActive && extension !in EXO_TEXT_SUBTITLE_EXTENSIONS) {
            ui.hudMessage = "该字幕格式需要 MPV 内核，请先切换内核再添加"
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
            if (isMpvActive) {
                session.mpvEngineHolder?.addExternalSubtitleFile(
                    localFilePath = target.absolutePath,
                    title = title,
                    language = language,
                    select = true,
                )
            } else {
                injectPrefetchedSubtitlesIntoExo(selectKey = session.selectedExternalSubKey)
                exoPlayer?.currentTracks?.let { applySelectedExternalSubtitleToExoIfPresent(it) }
            }
            ui.tracksVersion++
            ui.hudMessage = "已添加字幕：$title"
            ui.bumpInteraction()
        }
    }

    fun applyInitialTrackPreferencesIfReady(tracks: Tracks) {
        val ep = exoPlayer ?: return
        if (request.isAudio || session.appliedInitialTracks) return
        val hasMediaGroups = tracks.groups.any { it.type == C.TRACK_TYPE_VIDEO || it.type == C.TRACK_TYPE_AUDIO }
        if (!hasMediaGroups) return
        session.appliedInitialTracks = true

        var paramsBuilder = ep.trackSelectionParameters.buildUpon()
        var changed = false

        val audioGroups = tracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
        if (audioGroups.isNotEmpty()) {
            val flattenedAudio = buildList {
                audioGroups.forEach { grp ->
                    for (i in 0 until grp.length) add(grp to i)
                }
            }
            val matchedAudio: Pair<Tracks.Group, Int>? = when {
                request.preferredAudioIndex != null && request.preferredAudioIndex in flattenedAudio.indices ->
                    flattenedAudio[request.preferredAudioIndex]
                !request.preferredAudioLang.isNullOrBlank() -> {
                    val targetLang = request.preferredAudioLang.trim().lowercase()
                    flattenedAudio.firstOrNull { (grp, idx) ->
                        val fmt = grp.getTrackFormat(idx)
                        fmt.language?.lowercase() == targetLang ||
                            fmt.label?.lowercase()?.contains(targetLang) == true
                    }
                }
                else -> null
            }
            if (matchedAudio != null) {
                paramsBuilder = paramsBuilder.setOverrideForType(
                    TrackSelectionOverride(matchedAudio.first.mediaTrackGroup, matchedAudio.second),
                )
                changed = true
            }
        }

        val textGroups = tracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }
        if (request.disableSubtitles) {
            paramsBuilder = paramsBuilder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            changed = true
        } else if (session.selectedExternalSubKey != null) {
            // 已指定或正在后台预取首选外挂字幕：若已挂载则直接选中，否则保持等待预取完成注入
            if (changed) {
                ep.trackSelectionParameters = paramsBuilder.build()
                ui.tracksVersion++
            }
            applySelectedExternalSubtitleToExoIfPresent(tracks)
            return
        } else if (textGroups.isNotEmpty()) {
            val flattenedSubs = buildList {
                textGroups.forEach { grp ->
                    for (i in 0 until grp.length) add(grp to i)
                }
            }
            val explicitSub: Pair<Tracks.Group, Int>? = when {
                !request.preferredSubtitleId.isNullOrBlank() -> {
                    val targetId = request.preferredSubtitleId.trim()
                    flattenedSubs.firstOrNull { (grp, idx) ->
                        val fmt = grp.getTrackFormat(idx)
                        fmt.id == targetId || fmt.id?.endsWith(":$targetId") == true || fmt.label == targetId
                    }
                }
                !request.preferredSubtitleLang.isNullOrBlank() -> {
                    val targetLang = request.preferredSubtitleLang.trim().lowercase()
                    flattenedSubs.firstOrNull { (grp, idx) ->
                        val fmt = grp.getTrackFormat(idx)
                        fmt.language?.lowercase() == targetLang ||
                            fmt.label?.lowercase()?.contains(targetLang) == true
                    }
                }
                else -> null
            }
            val chosenSub = explicitSub ?: if (playbackPrefs.preferChineseSub) {
                flattenedSubs
                    .map { pair ->
                        val fmt = pair.first.getTrackFormat(pair.second)
                        val isDefault = (fmt.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0
                        val isExternal = fmt.sampleMimeType == MimeTypes.APPLICATION_SUBRIP ||
                            fmt.sampleMimeType == MimeTypes.TEXT_VTT ||
                            fmt.sampleMimeType == MimeTypes.TEXT_SSA
                        pair to ChineseSubtitleMatcher.scoreChineseSubtitle(
                            language = fmt.language,
                            label = fmt.label,
                            isDefault = isDefault,
                            isExternal = isExternal,
                        )
                    }
                    .filter { it.second > 0 }
                    .maxByOrNull { it.second }
                    ?.first
            } else {
                null
            }

            if (chosenSub != null) {
                paramsBuilder = paramsBuilder
                    .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                    .setOverrideForType(
                        TrackSelectionOverride(chosenSub.first.mediaTrackGroup, chosenSub.second),
                    )
                changed = true
            }
        }

        if (changed) {
            ep.trackSelectionParameters = paramsBuilder.build()
            ui.tracksVersion++
        }
    }

    fun selectSubtitleChoice(choice: ResolvedTrackChoice) {
        val extSub = choice.externalSub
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
                if (isMpvActive) {
                    session.mpvEngineHolder?.addExternalSubtitleFile(
                        localFilePath = localPath,
                        title = extSub.title.ifBlank { "本地字幕" },
                        language = extSub.language,
                        select = true,
                    )
                } else {
                    injectPrefetchedSubtitlesIntoExo(selectKey = subKey)
                    exoPlayer?.currentTracks?.let { applySelectedExternalSubtitleToExoIfPresent(it) }
                }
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
                    ui.tracksVersion++
                    ui.hudMessage = "外挂字幕加载失败，请点击字幕菜单重试"
                }
            }
            return
        }

        session.activeSubtitleJob?.cancel()
        session.activeSubtitleJob = null
        session.loadingExternalSubKey = null
        session.selectedExternalSubKey = null

        if (isMpvActive) {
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
        } else {
            val ep = exoPlayer
            if (ep != null) {
                val builder = ep.trackSelectionParameters.buildUpon()
                if (choice.group == null) {
                    builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                    session.activeDisableSubtitles = true
                    session.activePreferredSubtitleLang = null
                } else {
                    builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                        .setOverrideForType(TrackSelectionOverride(choice.group.mediaTrackGroup, choice.trackIndex))
                    session.activeDisableSubtitles = false
                    session.activePreferredSubtitleLang = choice.language ?: choice.label
                }
                ep.trackSelectionParameters = builder.build()
            }
        }
        ui.tracksVersion++
        ui.hudMessage = "字幕：${choice.label}"
        ui.showSubtitleSheet = false
    }

    fun selectAudioChoice(choice: ResolvedTrackChoice) {
        if (isMpvActive) {
            choice.trackId?.let { id ->
                session.mpvEngineHolder?.selectAudioTrack(id)
                session.activePreferredAudioLang = choice.language ?: choice.label
                ui.tracksVersion++
                dispatchVideoSync("track_change")
                ui.hudMessage = "音轨：${choice.label}"
            }
        } else {
            choice.group?.let { grp ->
                exoPlayer?.let { ep ->
                    ep.trackSelectionParameters = ep.trackSelectionParameters
                        .buildUpon()
                        .setOverrideForType(TrackSelectionOverride(grp.mediaTrackGroup, choice.trackIndex))
                        .build()
                    session.activePreferredAudioLang = choice.language ?: choice.label
                    ui.tracksVersion++
                    ui.hudMessage = "音轨：${choice.label}"
                }
            }
        }
        ui.showAudioTrackSheet = false
    }
}

@OptIn(UnstableApi::class)
private fun resolveSubtitleChoices(
    isMpvActive: Boolean,
    exoPlayer: ExoPlayer?,
    mpvEngine: MpvPlaybackEngine?,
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

    if (isMpvActive) {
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
        list += ResolvedTrackChoice("关闭字幕", null, null, null, -1, !anySelected, isDisable = true)
        embeddedTracks.forEachIndexed { idx, track ->
            val enriched = embeddedLabels.getOrNull(idx)?.takeIf { it.isNotBlank() } ?: track.label
            list += ResolvedTrackChoice(
                label = "内封 · $enriched",
                language = track.language,
                trackId = track.id,
                group = null,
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
                group = null,
                trackIndex = idx,
                selected = !disableSubtitles && selectedExternalSubKey == subKey,
                externalSub = sub,
                isLoading = loading,
                isFailed = failed,
            )
        }
        return if (blurayOnlyCurrent) list.blurayCurrentOnly() else list
    }

    val ep = exoPlayer
    val tracks = ep?.currentTracks
    val isTextDisabled = ep?.trackSelectionParameters?.disabledTrackTypes?.contains(C.TRACK_TYPE_TEXT) == true

    val exoExtMatch = HashMap<String, Pair<Tracks.Group, Int>>()
    val embeddedExoItems = mutableListOf<ResolvedTrackChoice>()
    var embeddedOrdinal = 0
    tracks?.groups?.filter { it.type == C.TRACK_TYPE_TEXT }?.forEachIndexed { gIdx, grp ->
        for (i in 0 until grp.length) {
            val fmt = grp.getTrackFormat(i)
            val rawId = fmt.id.orEmpty()
            val markerIdx = rawId.indexOf(EXO_EXT_SUB_ID_PREFIX)
            if (markerIdx >= 0) {
                val subKey = rawId.substring(markerIdx + EXO_EXT_SUB_ID_PREFIX.length)
                exoExtMatch[subKey] = grp to i
            } else {
                val enrichedLabel = embeddedLabels.getOrNull(embeddedOrdinal)?.takeIf { it.isNotBlank() }
                embeddedOrdinal++
                val baseLabel = enrichedLabel ?: listOfNotNull(
                    fmt.label?.takeIf { it.isNotBlank() },
                    fmt.language?.takeIf { it.isNotBlank() && it != "und" },
                ).joinToString(" · ").ifBlank { "字幕轨道 ${gIdx + 1}" }
                embeddedExoItems += ResolvedTrackChoice(
                    label = "内封 · $baseLabel",
                    language = fmt.language,
                    trackId = fmt.id,
                    group = grp,
                    trackIndex = i,
                    selected = !disableSubtitles && !isTextDisabled && selectedExternalSubKey == null && grp.isTrackSelected(i),
                    isEmbedded = true,
                )
            }
        }
    }

    val anySelected = !disableSubtitles && (
        selectedExternalSubKey != null || embeddedExoItems.any { it.selected }
        )
    list += ResolvedTrackChoice("关闭字幕", null, null, null, -1, !anySelected, isDisable = true)
    list += embeddedExoItems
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
        val exoPair = exoExtMatch[subKey]
        val loading = loadingExternalSubKey == subKey
        val failed = failedExternalSubKey == subKey && !loading
        list += ResolvedTrackChoice(
            label = label,
            language = sub.language,
            trackId = sub.id,
            group = exoPair?.first,
            trackIndex = exoPair?.second ?: idx,
            selected = !disableSubtitles && selectedExternalSubKey == subKey,
            externalSub = sub,
            isLoading = loading,
            isFailed = failed,
        )
    }
    return if (blurayOnlyCurrent) list.blurayCurrentOnly() else list
}

private fun resolveAudioChoices(
    isMpvActive: Boolean,
    exoPlayer: ExoPlayer?,
    mpvAudioTracks: List<EngineTrackItem>,
    embeddedLabels: List<String> = emptyList(),
    blurayOnlySelected: Boolean = false,
): List<ResolvedTrackChoice> {
    val list = mutableListOf<ResolvedTrackChoice>()
    if (isMpvActive) {
        mpvAudioTracks.forEachIndexed { idx, track ->
            val enriched = embeddedLabels.getOrNull(idx)?.takeIf { it.isNotBlank() } ?: track.label
            list += ResolvedTrackChoice(
                label = enriched,
                language = track.language,
                trackId = track.id,
                group = null,
                trackIndex = idx,
                selected = track.isSelected,
            )
        }
        return list.currentOnlyIf(blurayOnlySelected)
    }
    val ep = exoPlayer ?: return list
    var audioOrdinal = 0
    ep.currentTracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }.forEachIndexed { gIdx, grp ->
        for (i in 0 until grp.length) {
            val fmt = grp.getTrackFormat(i)
            val ch = if (fmt.channelCount > 0) "${fmt.channelCount}ch" else null
            val enrichedLabel = embeddedLabels.getOrNull(audioOrdinal)?.takeIf { it.isNotBlank() }
            audioOrdinal++
            val label = enrichedLabel ?: listOfNotNull(
                fmt.label?.takeIf { it.isNotBlank() },
                fmt.language?.takeIf { it.isNotBlank() && it != "und" },
                ch,
            ).joinToString(" · ").ifBlank { "音轨 ${gIdx + 1}" }
            list += ResolvedTrackChoice(
                label = label,
                language = fmt.language,
                trackId = fmt.id,
                group = grp,
                trackIndex = i,
                selected = grp.isTrackSelected(i),
            )
        }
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
 * - **视频模式**：Media3 硬件/FFmpeg 渲染、4.5 秒控制栏自动隐藏与沉浸式系统栏、三分区双击快进快退/播控、长按 2.0x 触觉加速、
 *   横竖屏双态锁屏、动态比例自动画中画（PiP）、中文字幕与播前选轨自动匹配、本地断点续播胶囊、5 秒片尾自动连播下一集玻璃卡片及外部播放器唤起。
 */
@OptIn(UnstableApi::class)
@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NativeMediaPlayerOverlay(
    request: MediaPlaybackRequest,
    sharedPlayer: ExoPlayer? = null,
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
    val isPhoneDevice = LocalConfiguration.current.smallestScreenWidthDp < 600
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
        if (request.blurayMenuMode || (request.isBlurayDisc && !request.blurayMainFeature)) {
            0L
        } else {
            localHistoryStore.readResumePositionMs(instanceUrl, request.server, request.localResumeId)
        }
    }
    val bestInitialResumeMs = remember(
        initialLocalSavedMs,
        request.resumePositionMs,
        request.initialPositionMsOverride,
        request.blurayMainFeature,
    ) {
        // 蓝光主正片默认从头播，顶部询问后再跳到上次位置。
        if (request.blurayMainFeature) 0L
        else request.initialPositionMsOverride ?: LocalPlaybackHistoryStore.resolveBestResumeMs(
            initialLocalSavedMs,
            request.resumePositionMs,
        )
    }
    // 本地续播与媒体服务器进度分开：Emby 路径只看服务器，MP 本地路径只看本地记录。
    val blurayServerBound = request.itemId.isNotBlank() && request.server.isNotBlank()
    val blurayResumePromptMs = remember(
        initialLocalSavedMs,
        request.resumePositionMs,
        request.blurayMainFeature,
        blurayServerBound,
    ) {
        if (!request.blurayMainFeature) {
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
            pickInitialExternalSubtitle(request, playbackPrefs)
        } else {
            null
        }
    }
    val enginePlan = remember(
        request.url,
        request.isAudio,
        request.isBlurayDisc,
        playbackPrefs.videoEngine,
        playbackPrefs.decodeMode,
        playbackPrefs.ignoreAssStyle,
    ) {
        // 蓝光导航固定使用 mpv：PGS 内嵌字幕与 m2ts 音轨在原生内核上不完整。
        AndroidPlaybackEngineRouter.resolvePlan(
            request,
            playbackPrefs,
            preferredOverride = if (request.isBlurayDisc) ResolvedAndroidEngine.ENHANCED.id else null,
        )
    }
    val session = remember(request.url, ownsPlayer) {
        PlayerSessionState(
            request = request,
            ownsPlayer = ownsPlayer,
            primaryEngineId = enginePlan.primary,
            bestInitialResumeMs = bestInitialResumeMs,
            initialExternalSubKey = initialExternalSub?.let { SubtitlePrefetcher.subtitleKey(it) },
            blurayResumePromptMs = blurayResumePromptMs,
        )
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

    val isMpvActive = ownsPlayer && !request.isAudio && session.activeEngineKind == ResolvedAndroidEngine.ENHANCED
    val exoPlayer: ExoPlayer? = remember(request.url, sharedPlayer, isMpvActive, session.startupSubtitleGateReady) {
        if (isMpvActive || (!session.startupSubtitleGateReady && ownsPlayer && !request.isAudio)) {
            null
        } else {
            val built = sharedPlayer ?: buildConfiguredExoPlayer(
                context = context,
                request = if (!session.encodingUsed) request else
                    request.copy(url = session.activeStreamRouteRef.get().first, streamHeaders = session.directHeaders),
                resumePositionOverrideMs = session.engineCarryPositionMs,
                activeStreamProvider = { session.activeStreamRouteRef.get() },
                prefetchedSubtitles = session.prefetchedSubtitles.toMap(),
                deferRemoteSubtitles = ownsPlayer && !request.isAudio,
            )
            session.positionMs = session.positionMs.coerceAtLeast(built.currentPosition.coerceAtLeast(0L))
            session.durationMs = (built.duration).coerceAtLeast(1L)
            built
        }
    }

    val speeds = remember(isMpvActive) {
        if (isMpvActive) listOf(0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f, 2.5f, 3.0f) else PLAYER_SUPPORTED_SPEEDS
    }
    val isPlayingState = remember(exoPlayer, isMpvActive) {
        mutableStateOf(exoPlayer?.let { it.isPlaying || it.playWhenReady } ?: true)
    }
    val speedIndexState = remember(request.isAudio, isMpvActive) {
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
        exoPlayer,
        isMpvActive,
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
            exoPlayer = exoPlayer,
            isMpvActive = isMpvActive,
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

    val canMinimizeAudio = request.isAudio && playbackPrefs.keepMusicMiniBar && onMinimizeToMiniBar != null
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
    PlayerExoEngineEffect(controller = controller)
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
        if (!request.isAudio && isTelevision && ui.anySheetOpen) {
            // 独立窗口弹层先由自身处理返回；同窗口抽屉在这里关闭，绝不直接退出。
            ui.dismissSheetsOnPipEnter()
            ui.bumpInteraction()
        } else if (!request.isAudio && isTelevision && ui.controlsVisible) {
            ui.controlsVisible = false
            ui.bumpInteraction()
        } else if (!request.isAudio && (ui.showQueueSheet || ui.showSubtitleSheet || ui.showAudioTrackSheet || ui.showSpeedSheet || ui.showEngineSheet || ui.showBlurayRemote)) {
            ui.showQueueSheet = false
            ui.showSubtitleSheet = false
            ui.showAudioTrackSheet = false
            ui.showSpeedSheet = false
            ui.showEngineSheet = false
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
 * - 最多等待 2500ms：若已完成则零延迟带真实嗅探格式与最优内核（含内嵌字体自动切 MPV）起播；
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

    LaunchedEffect(request.url, request.itemId, controller.ownsPlayer) {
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
                if (
                    session.activeEngineKind != ResolvedAndroidEngine.ENHANCED &&
                    shouldUpgradeToMpvForPrefetchedSubtitle(prefetched, latestController.playbackPrefs)
                ) {
                    session.activeEngineKind = ResolvedAndroidEngine.ENHANCED
                    ui.hudMessage = upgradeReasonForSubtitle(prefetched)
                }
            }.onFailure {
                if (session.selectedExternalSubKey == targetKey) {
                    session.selectedExternalSubKey = null
                }
                session.failedExternalSubKey = targetKey
                ui.hudMessage = "外挂字幕加载失败，可在字幕菜单点击重试"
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
            ui.tracksVersion++
            ui.hudMessage = "外挂字幕加载失败，可在字幕菜单点击重试"
        }
    }
}

@Composable
/** MPV 文件完成加载后通知界面显示完整播放控件。 */
private fun PlayerMpvEngineEffect(controller: PlayerRuntimeController) {
    val request = controller.request
    val session = controller.session
    val ui = controller.ui
    DisposableEffect(request.url, controller.isMpvActive, session.startupSubtitleGateReady) {
        if (!controller.isMpvActive || !session.startupSubtitleGateReady) {
            session.mpvEngineHolder = null
            return@DisposableEffect onDispose {}
        }
        val engine = MpvPlaybackEngine(
            context = controller.context,
            request = request,
            prefs = controller.playbackPrefs,
            initialStartPositionMs = session.engineCarryPositionMs,
            activeStreamRouteRef = session.activeStreamRouteRef,
            onStateSnapshot = { playing, pos, dur ->
                controller.isPlaying = playing
                session.positionMs = pos.coerceAtLeast(0L)
                if (dur > 0L) session.durationMs = request.blurayMainPlayback?.durationMs ?: dur
                if (playing && !controller.hasEmittedVideoStart && pos > 0L) {
                    controller.dispatchVideoSync("start", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = false)
                }
            },
            onPlaybackReady = {
                session.videoReadyForControls = true
                session.engineJustSwitched = false
            },
            onVideoSizeChanged = { w, h ->
                if (w > 0 && h > 0) session.decodedSize = "$w × $h"
                ui.videoAspectRatio = PlaybackPipBridge.computeClampedPipAspectRatio(w, h)
            },
            onTracksUpdated = { audio, subs ->
                session.mpvAudioTracks = audio
                session.mpvSubtitleTracks = subs
                ui.tracksVersion++
            },
            onEnded = {
                controller.localHistoryStore.clearResumePosition(controller.instanceUrl, request.server, request.localResumeId)
                val dur = controller.activeDurationMs()
                controller.dispatchVideoSync("finish", posOverrideMs = dur, durOverrideMs = dur, pausedOverride = true)
                // MPV 内核不会触发 ExoPlayer 的 STATE_ENDED，这里补上蓝光回菜单的触发。
                if (!request.blurayMenuMode && request.blurayMenuSessionId.isNotBlank()) {
                    session.blurayTitleEnded = true
                }
                if (controller.hasNextVideoEpisode && !session.upNextCancelled && !session.autoAdvancedTriggered) {
                    session.autoAdvancedTriggered = true
                    controller.switchVideoEpisode(request.queueIndex + 1)
                }
            },
            onError = { _ ->
                val curPos = controller.activeCurrentPositionMs()
                val isStartupFailure = !controller.hasEmittedVideoStart || curPos <= 3_000L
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
                        return@MpvPlaybackEngine
                    }
                }
                if (controller.playbackPrefs.videoEngine == "auto" && !session.didAutoFallbackEngine && isStartupFailure) {
                    session.didAutoFallbackEngine = true
                    controller.switchVideoEngine(ResolvedAndroidEngine.NATIVE, "已自动切换至 Media3 原生内核")
                    return@MpvPlaybackEngine
                }
                session.playbackLoadFailed = true
                controller.isPlaying = false
                ui.hudMessage = "无法加载当前媒体流，请检查网络或在右上角菜单切换内核重试"
            },
            prefetchedSubtitlesProvider = { session.prefetchedSubtitles.toMap() },
            selectedExternalSubKeyProvider = {
                if (session.activeDisableSubtitles) null else session.selectedExternalSubKey
            },
            deferRemoteSubtitlesToPrefetcher = true,
        )
        engine.setResizeMode(ui.resizeModeIndex)
        // 内核热切换或重新起播后恢复本轮字幕时间差。
        engine.setSubtitleDelay(session.subtitleDelaySeconds)
        session.mpvEngineHolder = engine
        onDispose {
            val isEngineSwitch = session.suppressStopForEngineSwitchRef.compareAndSet(true, false)
            val pos = engine.positionMs.coerceAtLeast(0L)
            val dur = engine.durationMs.coerceAtLeast(0L)
            if (!isEngineSwitch) {
                controller.recordResumeHistory(pos, dur)
                controller.dispatchVideoSync("stop", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = true)
            }
            if (session.mpvEngineHolder === engine) {
                session.mpvEngineHolder = null
            }
            engine.release()
        }
    }
}

@OptIn(UnstableApi::class)
@Composable
private fun PlayerExoEngineEffect(controller: PlayerRuntimeController) {
    val ep = controller.exoPlayer
    val request = controller.request
    val session = controller.session
    val ui = controller.ui
    val nightModeEffect = remember(ep) { AudioNightModeEffect() }

    LaunchedEffect(request.url, request.isAudio) {
        if (!request.isAudio || !EmbeddedAudioMetadataFetcher.needsExtraction(request)) {
            return@LaunchedEffect
        }
        val fetched = EmbeddedAudioMetadataFetcher.fetchEmbeddedMetadata(controller.context, request)
        if (fetched != null) {
            session.embeddedAudioMeta = fetched
            controller.notifyMetadataEnriched(EmbeddedAudioMetadataFetcher.applyToRequest(request, fetched))
        }
    }

    DisposableEffect(ep, controller.ownsPlayer, request.url) {
        if (ep == null) return@DisposableEffect onDispose {}
        val fallbackQueue = buildFallbackRoutesDeque(request)
        nightModeEffect.apply(ep.audioSessionId, controller.playbackPrefs.audioNightMode)
        val listener = createExoOverlayListener(controller, ep, nightModeEffect, fallbackQueue)
        ep.addListener(listener)
        if (ep.currentTracks.groups.isNotEmpty()) {
            controller.applyInitialTrackPreferencesIfReady(ep.currentTracks)
        }
        onDispose {
            ep.removeListener(listener)
            session.qualitySwitchJob?.cancel()
            nightModeEffect.release()
            if (controller.ownsPlayer) {
                val isEngineSwitch = session.suppressStopForEngineSwitchRef.compareAndSet(true, false)
                val pos = ep.currentPosition.coerceAtLeast(0L)
                val dur = ep.duration.coerceAtLeast(0L)
                if (!isEngineSwitch) {
                    controller.recordResumeHistory(pos, dur)
                    if (!request.isAudio) {
                        controller.dispatchVideoSync("stop", posOverrideMs = pos, durOverrideMs = dur, pausedOverride = true)
                    }
                }
                ep.release()
            }
        }
    }
}

@OptIn(UnstableApi::class)
private fun createExoOverlayListener(
    controller: PlayerRuntimeController,
    ep: ExoPlayer,
    nightModeEffect: AudioNightModeEffect,
    fallbackQueue: ArrayDeque<PlaybackRouteDto>,
): Player.Listener {
    val request = controller.request
    val session = controller.session
    val ui = controller.ui

    fun extractLiveAudioMetaIfNeeded() {
        val currentDisplay = EmbeddedAudioMetadataFetcher.applyToRequest(request, session.embeddedAudioMeta)
        if (!request.isAudio || !EmbeddedAudioMetadataFetcher.needsExtraction(currentDisplay)) return
        val liveMeta = EmbeddedAudioMetadataFetcher.extractFromExoPlayer(
            context = controller.context,
            player = ep,
            cacheKey = request.localResumeId.ifBlank { request.url },
        ) ?: return
        val prev = session.embeddedAudioMeta
        val mergedMeta = ResolvedEmbeddedAudioMetadata(
            title = prev?.title ?: liveMeta.title,
            artist = prev?.artist ?: liveMeta.artist,
            album = prev?.album ?: liveMeta.album,
            lyrics = prev?.lyrics ?: liveMeta.lyrics,
            artworkFileUri = prev?.artworkFileUri ?: liveMeta.artworkFileUri,
            artworkBytes = prev?.artworkBytes ?: liveMeta.artworkBytes,
        )
        session.embeddedAudioMeta = mergedMeta
        controller.notifyMetadataEnriched(EmbeddedAudioMetadataFetcher.applyToRequest(request, mergedMeta))
    }

    return object : Player.Listener {
        override fun onAudioSessionIdChanged(audioSessionId: Int) {
            nightModeEffect.apply(audioSessionId, controller.playbackPrefs.audioNightMode)
        }

        override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
            if (session.embyQuality != EmbyQuality.ORIGINAL) {
                val failedHeight = session.embyQuality.height
                session.qualitySwitchJob?.cancel()
                controller.changeEmbyQuality(EmbyQuality.ORIGINAL)
                val httpError = generateSequence<Throwable>(error) { it.cause }
                    .filterIsInstance<androidx.media3.datasource.HttpDataSource.InvalidResponseCodeException>().firstOrNull()
                val reason = httpError?.let { "HTTP ${it.responseCode}" } ?: error.errorCodeName
                session.qualityError = "${failedHeight}p 加载失败，已切回原画 · $reason"
                ui.hudMessage = session.qualityError
                return
            }
            val currentPositionMs = ep.currentPosition.coerceAtLeast(0L)
            android.util.Log.i(
                "PlayerEngine",
                "exo error code=${error.errorCode} pos=$currentPositionMs switched=${session.engineJustSwitched} msg=${error.message}",
            )
            if (!controller.ownsPlayer) return
            // 中途切换内核时位置天然大于 3 秒，不能按「起播失败」静默吞掉错误。
            if (!session.engineJustSwitched && controller.hasEmittedVideoStart && currentPositionMs > 3_000L) return
            val isDecoderOrFormatError = error.errorCode in setOf(
                androidx.media3.common.PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
                androidx.media3.common.PlaybackException.ERROR_CODE_DECODING_FAILED,
                androidx.media3.common.PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
                androidx.media3.common.PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
                androidx.media3.common.PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED,
                androidx.media3.common.PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
            )
            if (
                isDecoderOrFormatError &&
                !request.isAudio &&
                session.activeEngineKind == ResolvedAndroidEngine.NATIVE &&
                !session.didAutoFallbackEngine
            ) {
                session.didAutoFallbackEngine = true
                controller.switchVideoEngine(
                    ResolvedAndroidEngine.ENHANCED,
                    "当前格式不兼容，已自动切换至 ${ResolvedAndroidEngine.ENHANCED.displayName}",
                )
                return
            }
            val failedKind = session.currentRouteKind
            val failedUrl = session.activeStreamRouteRef.get().first
            if (failedKind == "server_lan" || failedKind == "server_wan") {
                controller.repository?.playbackRouteResolver?.markRouteFailed(request.server, failedUrl)
            }
            while (fallbackQueue.isNotEmpty()) {
                val nextRoute = fallbackQueue.removeFirst()
                if (nextRoute.url.isBlank() || nextRoute.url == failedUrl) continue
                session.invalidatePlaybackInfo()
                session.activeStreamRouteRef.set(nextRoute.url to nextRoute.headers)
                session.currentRouteKind = nextRoute.kind
                val curMeta = ep.currentMediaItem?.mediaMetadata ?: MediaMetadata.EMPTY
                val curSubs = ep.currentMediaItem?.localConfiguration?.subtitleConfigurations.orEmpty()
                val fallbackItem = MediaItem.Builder()
                    .setUri(Uri.parse(nextRoute.url))
                    .setMediaMetadata(curMeta)
                    .setSubtitleConfigurations(curSubs)
                    .build()
                ep.setMediaItem(fallbackItem)
                ep.prepare()
                ep.playWhenReady = true
                return
            }
            if (!request.isAudio && controller.playbackPrefs.videoEngine == "auto" && !session.didAutoFallbackEngine) {
                session.didAutoFallbackEngine = true
                controller.switchVideoEngine(
                    ResolvedAndroidEngine.ENHANCED,
                    "当前格式不兼容，已自动切换至 ${ResolvedAndroidEngine.ENHANCED.displayName}",
                )
                return
            }
            // 中途从 MPV 切过来却无法接流：直接切回 MPV，避免停在黑屏/加载中。
            if (!request.isAudio && session.engineJustSwitched) {
                session.didAutoFallbackEngine = true
                controller.switchVideoEngine(
                    ResolvedAndroidEngine.ENHANCED,
                    "当前线路无法用原生内核接流，已切回 MPV",
                )
                return
            }
            session.playbackLoadFailed = true
            controller.isPlaying = false
            ui.hudMessage = "无法加载当前媒体流，请检查网络或在右上角菜单切换内核重试"
        }

        override fun onMediaMetadataChanged(mediaMetadata: MediaMetadata) {
            extractLiveAudioMetaIfNeeded()
        }

        override fun onTracksChanged(tracks: Tracks) {
            val hadInitial = session.appliedInitialTracks
            ui.tracksVersion++
            controller.applyInitialTrackPreferencesIfReady(tracks)
            controller.applySelectedExternalSubtitleToExoIfPresent(tracks)
            extractLiveAudioMetaIfNeeded()
            if (controller.ownsPlayer && !request.isAudio && hadInitial && controller.hasEmittedVideoStart) {
                controller.dispatchVideoSync("track_change")
            }
        }

        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int,
        ) {
            if (
                controller.ownsPlayer &&
                !request.isAudio &&
                (reason == Player.DISCONTINUITY_REASON_SEEK || reason == Player.DISCONTINUITY_REASON_SEEK_ADJUSTMENT)
            ) {
                controller.dispatchVideoSync("seek", posOverrideMs = newPosition.positionMs.coerceAtLeast(0L))
            }
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width > 0 && videoSize.height > 0) {
                session.decodedSize = "${videoSize.width} × ${videoSize.height}"
                ui.videoAspectRatio = PlaybackPipBridge.computeClampedPipAspectRatio(videoSize.width, videoSize.height)
            }
        }

        override fun onIsPlayingChanged(playing: Boolean) {
            controller.isPlaying = playing
            if (controller.ownsPlayer && !request.isAudio) {
                val pos = ep.currentPosition.coerceAtLeast(0L)
                val dur = ep.duration.coerceAtLeast(0L)
                controller.recordResumeHistory(pos, dur)
                val trigger = when {
                    playing && !controller.hasEmittedVideoStart -> "start"
                    playing -> "resume"
                    else -> "pause"
                }
                controller.dispatchVideoSync(trigger, posOverrideMs = pos, durOverrideMs = dur, pausedOverride = !playing)
            }
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            if (playbackState == Player.STATE_READY && controller.ownsPlayer && !request.isAudio) {
                val size = ep.videoSize
                if (size.width > 0 && size.height > 0) session.decodedSize = "${size.width} × ${size.height}"
                session.videoReadyForControls = true
                session.playbackLoadFailed = false
                session.engineJustSwitched = false
            }
            if (playbackState == Player.STATE_ENDED && controller.ownsPlayer && !request.isAudio) {
                controller.localHistoryStore.clearResumePosition(controller.instanceUrl, request.server, request.localResumeId)
                val dur = ep.duration.coerceAtLeast(0L)
                controller.dispatchVideoSync("finish", posOverrideMs = dur, durOverrideMs = dur, pausedOverride = true)
                // 蓝光正片/特典播完：交给播放页统一处理（先回盘内菜单，失败则强制重启菜单）。
                if (!request.blurayMenuMode && request.blurayMenuSessionId.isNotBlank()) {
                    session.blurayTitleEnded = true
                }
                if (controller.hasNextVideoEpisode && !session.upNextCancelled && !session.autoAdvancedTriggered) {
                    session.autoAdvancedTriggered = true
                    controller.switchVideoEpisode(request.queueIndex + 1)
                }
            }
        }
    }
}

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

    val sessionBridgePlayer: Player? = if (controller.isMpvActive) session.mpvEngineHolder?.sessionPlayer else controller.exoPlayer
    DisposableEffect(sessionBridgePlayer, controller.ownsPlayer, request.isAudio, request.queueIndex, request.queue.size) {
        if (controller.ownsPlayer && !request.isAudio && sessionBridgePlayer != null) {
            PlaybackServiceBridge.attachActivePlayer(
                context = controller.context,
                exoPlayer = sessionBridgePlayer,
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

@Composable
private fun PlayerProgressTickerEffect(controller: PlayerRuntimeController) {
    val request = controller.request
    val session = controller.session
    val ui = controller.ui
    LaunchedEffect(controller.exoPlayer, session.mpvEngineHolder, controller.isMpvActive, controller.ownsPlayer, request.url) {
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

@Composable
private fun ResumeFromHistoryBanner(
    savedMs: Long?,
    onRestartFromZero: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (savedMs == null) return
    val colors = LocalMoviePilotColors.current
    Surface(
        shape = CircleShape,
        color = Color(0xDD171B26),
        modifier = modifier
            .border(0.8.dp, Color.White.copy(alpha = 0.18f), CircleShape),
    ) {
        Row(
            modifier = Modifier.padding(start = 14.dp, end = 8.dp, top = 6.dp, bottom = 6.dp),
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
            ) {
                Text(
                    text = "从头开始",
                    color = colors.primaryButtonFg,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
            IconButton(onClick = onDismiss, modifier = Modifier.size(22.dp)) {
                Icon(Icons.Rounded.Close, contentDescription = "关闭提示", tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(14.dp))
            }
        }
    }
}

/** 蓝光主正片进入时询问是否续播；默认从头播，点“继续播放”才跳转。 */
@Composable
private fun BlurayResumePrompt(
    savedMs: Long?,
    onContinue: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (savedMs == null) return
    val colors = LocalMoviePilotColors.current
    Surface(
        shape = CircleShape,
        color = Color(0xDD171B26),
        modifier = modifier
            .border(0.8.dp, Color.White.copy(alpha = 0.18f), CircleShape),
    ) {
        Row(
            modifier = Modifier.padding(start = 14.dp, end = 8.dp, top = 6.dp, bottom = 6.dp),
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
            ) {
                Text(
                    text = "继续播放",
                    color = colors.primaryButtonFg,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
            IconButton(onClick = onDismiss, modifier = Modifier.size(22.dp)) {
                Icon(Icons.Rounded.Close, contentDescription = "从头播放", tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(14.dp))
            }
        }
    }
}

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

@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EngineSelectorBottomSheet(
    visible: Boolean,
    activeEngineKind: ResolvedAndroidEngine,
    routeSummary: String?,
    onSelectEngine: (ResolvedAndroidEngine) -> Unit,
    onDismiss: () -> Unit,
) {
    if (!visible) return
    val colors = LocalMoviePilotColors.current
    val options = listOf(
        Triple(
            ResolvedAndroidEngine.NATIVE,
            "Media3 原生",
            "系统硬解省电秒开，支持原生画中画与 SurfaceView/TextureView",
        ),
        Triple(
            ResolvedAndroidEngine.ENHANCED,
            "MPV 全能",
            "libmpv 全格式内核，支持视频软解、完整 ASS 动漫特效与 PGS 蓝光字幕",
        ),
    )
    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text("切换播放内核", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            Text(
                "切换时自动保留当前进度且不中断媒体服务器正在播放状态",
                color = colors.textSecondary,
                fontSize = 12.5.sp,
            )
            if (routeSummary != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.surfaceContainerLow)
                        .padding(horizontal = 16.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text("播放方式", color = colors.textSecondary, fontSize = 13.5.sp)
                    Text(routeSummary, color = colors.textPrimary, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            options.forEach { (kind, title, desc) ->
                val selected = activeEngineKind == kind
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(if (selected) colors.activeIndicator else colors.surfaceContainerLow)
                        .clickable { onSelectEngine(kind) }
                        .padding(horizontal = 16.dp, vertical = 13.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(
                            text = title,
                            color = colors.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                        )
                        Text(text = desc, color = colors.textSecondary, fontSize = 12.sp)
                    }
                    if (selected) {
                        Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                    }
                }
            }
            Spacer(Modifier.height(14.dp))
        }
    }
}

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
    val isLandscape = cfg.orientation == Configuration.ORIENTATION_LANDSCAPE || cfg.screenWidthDp > cfg.screenHeightDp
    val compactHeight = cfg.screenHeightDp < 480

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
                    controller.exoPlayer?.shuffleModeEnabled = nextVal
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
                    controller.exoPlayer?.repeatMode = if (nextMode == Player.REPEAT_MODE_ONE) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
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

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(playerPalette.canvas),
    ) {
        if (isLandscape) {
            AudioLandscapeBody(
                controller = controller,
                displayRequest = displayRequest,
                resolvedArtworkModel = resolvedArtworkModel,
                playerPalette = playerPalette,
                compactHeight = compactHeight,
                canMinimizeAudio = canMinimizeAudio,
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
            modifier = Modifier.size(btnSz),
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    imageVector = if (canMinimizeAudio) Icons.Rounded.KeyboardArrowDown else Icons.AutoMirrored.Rounded.ArrowBack,
                    contentDescription = if (canMinimizeAudio) "收起至迷你播放条" else "关闭播放器",
                    tint = Color.White,
                    modifier = Modifier.size(iconSz),
                )
            }
        }

        Text(
            text = "正在播放",
            color = Color.White.copy(alpha = 0.92f),
            fontSize = if (compact) 15.sp else 17.sp,
            fontWeight = FontWeight.Medium,
        )

        Box {
            Surface(
                onClick = { showMenu = true },
                shape = CircleShape,
                color = if (speedActive) playerPalette.accent else playerPalette.dock,
                modifier = Modifier.size(btnSz),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = Icons.Rounded.MoreHoriz,
                        contentDescription = "更多选项",
                        tint = if (speedActive) playerPalette.onAccent else Color.White,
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
                    onClick = {
                        showMenu = false
                        onToggleLyrics()
                    },
                )
                if (hasQueue) {
                    DropdownMenuItem(
                        text = { Text("播放队列") },
                        leadingIcon = { Icon(Icons.AutoMirrored.Rounded.QueueMusic, contentDescription = null) },
                        onClick = {
                            showMenu = false
                            onOpenQueue()
                        },
                    )
                }
                DropdownMenuItem(
                    text = { Text("播放速度 ($currentSpeedLabel)") },
                    leadingIcon = { Icon(Icons.Rounded.Speed, contentDescription = null) },
                    onClick = {
                        showMenu = false
                        onOpenSpeed()
                    },
                )
                HorizontalDivider()
                DropdownMenuItem(
                    text = { Text("停止并关闭") },
                    leadingIcon = { Icon(Icons.Rounded.Close, contentDescription = null) },
                    onClick = {
                        showMenu = false
                        onStopAndClose()
                    },
                )
            }
        }
    }
}

@Composable
private fun AudioTransportRow(
    compact: Boolean,
    isPlaying: Boolean,
    hasMultiQueue: Boolean,
    playerPalette: PlayerExpressivePalette,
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
            modifier = Modifier.size(sideBtnSz),
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    imageVector = Icons.Rounded.SkipPrevious,
                    contentDescription = "上一首",
                    tint = Color.White,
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
        )

        Surface(
            onClick = onNext,
            shape = CircleShape,
            color = playerPalette.buttonBg,
            modifier = Modifier.size(sideBtnSz),
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    imageVector = if (hasMultiQueue) Icons.Rounded.SkipNext else Icons.Rounded.Forward10,
                    contentDescription = "下一首",
                    tint = Color.White,
                    modifier = Modifier.size(sideIconSz),
                )
            }
        }
    }
}

@Composable
private fun AudioLandscapeBody(
    controller: PlayerRuntimeController,
    displayRequest: MediaPlaybackRequest,
    resolvedArtworkModel: Any?,
    playerPalette: PlayerExpressivePalette,
    compactHeight: Boolean,
    canMinimizeAudio: Boolean,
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
                transitionSpec = { fadeIn(tween(220)) togetherWith fadeOut(tween(160)) },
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
                            color = Color.White,
                            fontSize = if (compactHeight) 20.sp else 24.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                        if (displayRequest.subtitle.isNotBlank()) {
                            Spacer(Modifier.height(4.dp))
                            Text(
                                text = displayRequest.subtitle,
                                color = Color.White.copy(alpha = 0.72f),
                                fontSize = if (compactHeight) 13.5.sp else 15.sp,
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
                                fontSize = 13.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.clickable { ui.showLyricsView = true },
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
                            color = Color.White.copy(alpha = 0.88f),
                            fontSize = 13.5.sp,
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
                Text(formatDurationMs(displayPositionMs), color = Color.White.copy(alpha = 0.78f), fontSize = 11.5.sp)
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
                    inactiveColor = Color.White.copy(alpha = 0.24f),
                    modifier = Modifier.weight(1f).height(28.dp),
                )
                Text(
                    text = rightDurationLabel,
                    color = Color.White.copy(alpha = 0.72f),
                    fontSize = 11.5.sp,
                    modifier = Modifier.clickable { ui.showRemainingTime = !ui.showRemainingTime },
                )
            }

            AudioTransportRow(
                compact = compactHeight,
                isPlaying = controller.isPlaying,
                hasMultiQueue = controller.request.queue.size > 1,
                playerPalette = playerPalette,
                onPrevious = onPreviousTrack,
                onTogglePlay = { if (controller.activeIsPlaying()) controller.activePause() else controller.activePlay() },
                onNext = onNextTrack,
            )

            ExpressiveGroupedActionDock(
                actions = audioDockActions,
                dockColor = playerPalette.dock,
                buttonColor = playerPalette.buttonBg.copy(alpha = 0.55f),
                activeButtonColor = playerPalette.accent,
                iconColor = Color.White.copy(alpha = 0.88f),
                activeIconColor = playerPalette.onAccent,
                modifier = Modifier.fillMaxWidth(0.90f),
            )
        }
    }
}

@Composable
private fun AudioPortraitBody(
    controller: PlayerRuntimeController,
    displayRequest: MediaPlaybackRequest,
    resolvedArtworkModel: Any?,
    playerPalette: PlayerExpressivePalette,
    canMinimizeAudio: Boolean,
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
            transitionSpec = { fadeIn(tween(240)) togetherWith fadeOut(tween(180)) },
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
                        color = Color.White,
                        fontSize = 24.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        textAlign = TextAlign.Center,
                    )
                    if (displayRequest.subtitle.isNotBlank()) {
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = displayRequest.subtitle,
                            color = Color.White.copy(alpha = 0.72f),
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
                            modifier = Modifier.clickable { ui.showLyricsView = true },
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
                            Text(displayRequest.title, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (displayRequest.subtitle.isNotBlank()) {
                                Text(displayRequest.subtitle, color = Color.White.copy(alpha = 0.72f), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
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
                        onSeekTo = { controller.activeSeekTo(it) },
                        modifier = Modifier.fillMaxWidth().weight(1f),
                    )
                }
            }
        }

        Spacer(Modifier.height(14.dp))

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
            inactiveColor = Color.White.copy(alpha = 0.24f),
        )
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(formatDurationMs(displayPositionMs), color = Color.White.copy(alpha = 0.72f), fontSize = 12.sp)
            Text(
                text = rightDurationLabel,
                color = Color.White.copy(alpha = 0.72f),
                fontSize = 12.sp,
                modifier = Modifier.clickable { ui.showRemainingTime = !ui.showRemainingTime },
            )
        }

        Spacer(Modifier.height(22.dp))

        AudioTransportRow(
            compact = false,
            isPlaying = controller.isPlaying,
            hasMultiQueue = controller.request.queue.size > 1,
            playerPalette = playerPalette,
            onPrevious = onPreviousTrack,
            onTogglePlay = { if (controller.activeIsPlaying()) controller.activePause() else controller.activePlay() },
            onNext = onNextTrack,
        )

        Spacer(Modifier.height(24.dp))

        ExpressiveGroupedActionDock(
            actions = audioDockActions,
            dockColor = playerPalette.dock,
            buttonColor = playerPalette.buttonBg.copy(alpha = 0.55f),
            activeButtonColor = playerPalette.accent,
            iconColor = Color.White.copy(alpha = 0.88f),
            activeIconColor = playerPalette.onAccent,
            modifier = Modifier.fillMaxWidth(0.84f),
        )

        Spacer(Modifier.height(8.dp))
    }
}

@Composable
private fun AudioLyricsListContent(
    lrcLines: List<LrcLine>,
    plainLyricsLines: List<String>,
    lrcListState: LazyListState,
    activeLrcIdx: Int,
    compact: Boolean,
    isPortrait: Boolean,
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
                    color = if (active) Color.White else Color.White.copy(alpha = 0.43f),
                    fontSize = if (active) activeSz else inactiveSz,
                    fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                    lineHeight = if (isPortrait) 28.sp else (if (compact) 22.sp else 26.sp),
                    modifier = Modifier.clickable { onSeekTo(line.timeMs) },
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
                    color = Color.White.copy(alpha = 0.52f),
                    fontSize = 12.sp,
                )
            }
            itemsIndexed(plainLyricsLines) { _, line ->
                Text(
                    text = line,
                    color = Color.White.copy(alpha = 0.88f),
                    fontSize = if (isPortrait) 16.5.sp else (if (compact) 14.sp else 15.5.sp),
                    fontWeight = FontWeight.Medium,
                    lineHeight = if (isPortrait) 26.sp else (if (compact) 21.sp else 24.sp),
                )
            }
        }
    } else {
        Box(modifier = modifier, contentAlignment = Alignment.Center) {
            Text("当前曲目暂未附带歌词", color = Color.White.copy(alpha = 0.60f), fontSize = if (isPortrait) 15.sp else 14.sp)
        }
    }
}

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
    LaunchedEffect(request.blurayMenuSessionId) {
        if (request.blurayMenuSessionId.isNotBlank()) {
            ui.showBlurayRemote = true
        }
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

    // 菜单打开时拦截系统返回：先交给盘内做菜单回退。
    // 菜单画面本身就是碟片导航页，返回只发 POPUP 给盘内，绝不退出播放、也不隐藏菜单。
    BackHandler(
        enabled = !ui.isLocked &&
            (request.blurayMenuMode || (blurayMenuShowing && blurayMenuSession != null)),
    ) {
        if (request.blurayMenuMode) {
            blurayMenuSession?.engine?.sendKey(BlurayKey.POPUP)
            ui.bumpInteraction()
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
    // 盘内菜单切换音频/字幕：按流序号映射到当前播放内核的轨道（MPV 与 Exo 的轨道都按文件内顺序）。
    fun applyBdAudio(stream: Int, source: String) {
        val index = (stream - 1).coerceAtLeast(0)
        android.util.Log.i("BlurayMenu", "apply audio($source) stream=$stream index=$index mpv=${controller.isMpvActive}")
        if (controller.isMpvActive) {
            val tracks = session.mpvAudioTracks
            android.util.Log.i("BlurayMenu", "mpv audio tracks=${tracks.map { "${it.id}:${it.label}" }}")
            val track = tracks.getOrNull(index) ?: return
            android.util.Log.i("BlurayMenu", "mpv select aid=${track.id}")
            session.mpvEngineHolder?.selectAudioTrack(track.id)
            ui.tracksVersion++
            return
        }
        val exo = controller.exoPlayer ?: return
        // TS/m2ts 里每条音轨通常各自成组（每组 1 条），先把所有轨道摊平再按序号取。
        val tracks = exo.currentTracks.groups
            .filter { it.type == C.TRACK_TYPE_AUDIO }
            .flatMap { group -> (0 until group.length).map { group to it } }
        val target = tracks.getOrNull(index) ?: return
        android.util.Log.i("BlurayMenu", "exo select audio track=$index/${tracks.size}")
        exo.trackSelectionParameters = exo.trackSelectionParameters.buildUpon()
            .setOverrideForType(TrackSelectionOverride(target.first.mediaTrackGroup, target.second))
            .build()
    }

    /** 盘内字幕事件会被直接忽略（用户正看外挂字幕且没有回菜单改设置）时为 true。 */
    fun willSkipBdSubtitle(enabled: Boolean, stream: Int): Boolean {
        val off = !enabled || stream <= 0 || stream == 0xfff
        if (off || request.blurayMenuMode || session.selectedExternalSubKey == null) return false
        return blurayMenuSession?.engine?.hadUserInputWithin() != true
    }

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
            "apply subtitle($source) enabled=$enabled stream=$stream mpv=${controller.isMpvActive}",
        )
        if (controller.isMpvActive) {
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
            return
        }
        val exo = controller.exoPlayer ?: return
        val params = exo.trackSelectionParameters.buildUpon()
        if (off) {
            exo.trackSelectionParameters = params.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
            return
        }
        val tracks = exo.currentTracks.groups
            .filter { it.type == C.TRACK_TYPE_TEXT }
            .flatMap { group -> (0 until group.length).map { group to it } }
        val target = tracks.getOrNull(stream - 1) ?: return
        exo.trackSelectionParameters = params
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
            .setOverrideForType(TrackSelectionOverride(target.first.mediaTrackGroup, target.second))
            .build()
    }

    // 菜单→正片会重建播放会话，监听必须随 request.url 重新订阅，否则会拿着已释放的旧引擎。
    LaunchedEffect(blurayMenuSession, request.url, controller.isMpvActive) {
        val engine = blurayMenuSession?.engine ?: return@LaunchedEffect
        engine.audioStream.collect { stream ->
            runBlurayTrackSwitch(
                label = "正在切换音轨…",
                // 轨道序号越界时 applyBdAudio 会直接返回，不暂停。
                shouldRun = (stream - 1).coerceAtLeast(0) < session.mpvAudioTracks.size,
            ) { applyBdAudio(stream, "event") }
        }
    }
    LaunchedEffect(blurayMenuSession, request.url, controller.isMpvActive) {
        val engine = blurayMenuSession?.engine ?: return@LaunchedEffect
        engine.subtitleState.collect { (enabled, stream) ->
            runBlurayTrackSwitch(
                label = "正在切换字幕…",
                shouldRun = !willSkipBdSubtitle(enabled, stream),
            ) { applyBdSubtitle(enabled, stream, "event") }
        }
    }
    // 进入正片（或新起播）后，把菜单里设定好的音频/字幕重新应用一次。
    LaunchedEffect(request.url, session.videoReadyForControls, controller.isMpvActive) {
        if (!session.videoReadyForControls) return@LaunchedEffect
        val engine = blurayMenuSession?.engine ?: return@LaunchedEffect
        var waited = 0
        while (controller.isMpvActive && waited < 1_500 &&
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
    var dragSeekDeltaMs by remember { mutableLongStateOf(0L) }
    val isTelevision = rememberIsTelevision()
    val remoteKeys = remember(ui) { RemotePlaybackKeys() }
    val videoFocus = remember { FocusRequester() }
    val playFocus = remember { FocusRequester() }
    val unlockFocus = remember { FocusRequester() }

    LaunchedEffect(isTelevision, ui.controlsVisible, ui.anySheetOpen, ui.isLocked, ui.isInPipMode, isVideoLoading) {
        if (!isTelevision || ui.isInPipMode || ui.anySheetOpen) return@LaunchedEffect
        // 等控件挂载/移除后再定向归还焦点，避免自动隐藏后落到顶部“返回”。
        androidx.compose.runtime.withFrameNanos { }
        val target = when {
            !ui.controlsVisible || isVideoLoading -> videoFocus
            ui.isLocked -> unlockFocus
            else -> playFocus
        }
        target.requestFocus()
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
                canSeek = controller.isMpvActive || controller.exoPlayer?.isCurrentMediaItemSeekable == true,
            ),
        )
        if (result.interaction) ui.bumpInteraction()
        when (val action = result.action) {
            RemotePlaybackAction.ShowControls -> ui.controlsVisible = true
            RemotePlaybackAction.Play -> controller.activePlay()
            RemotePlaybackAction.Pause -> controller.activePause()
            is RemotePlaybackAction.SeekTo -> {
                controller.activeSeekTo(action.positionMs)
                ui.hudMessage = "跳转至 ${formatDurationMs(action.positionMs)}"
            }
            null -> Unit
        }
        result.consumed
    }.focusGroup() else Modifier

    val prefetchedSnapshot = session.prefetchedSubtitles.toMap()
    // 播放器内临时添加的本地字幕，参与轨道列表与 Media3 注入。
    val localSubsSnapshot = session.localSubtitles.values.toList()
    val subtitleChoices = remember(
        ui.tracksVersion,
        controller.exoPlayer,
        session.mpvEngineHolder,
        session.mpvSubtitleTracks,
        controller.isMpvActive,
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
            isMpvActive = controller.isMpvActive,
            exoPlayer = controller.exoPlayer,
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
        controller.exoPlayer,
        session.mpvAudioTracks,
        controller.isMpvActive,
        request.audioTrackLabels,
        bluraySessionActive,
    ) {
        resolveAudioChoices(
            controller.isMpvActive,
            controller.exoPlayer,
            session.mpvAudioTracks,
            request.audioTrackLabels,
            blurayOnlySelected = request.preferDiscSubtitle && bluraySessionActive,
        )
    }

    val progress = (session.positionMs.toFloat() / session.durationMs.toFloat()).coerceIn(0f, 1f)
    val remainingMs = (session.durationMs - session.positionMs).coerceAtLeast(0L)
    val showUpNextCard = !ui.isInPipMode &&
        controller.hasNextVideoEpisode &&
        controller.nextVideoEpisode != null &&
        !session.upNextCancelled &&
        session.durationMs > 10_000L &&
        (progress >= 0.93f || remainingMs in 1L..3_500L)

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .then(remoteModifier)
            .pointerInput(ui.isLocked, controller.speedIndex, ui.anySheetOpen) {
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
                    Modifier.pointerInput(Unit) {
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
            .focusProperties { canFocus = (!ui.controlsVisible || isVideoLoading) && !ui.anySheetOpen && !ui.isInPipMode }
            .focusable() else Modifier))
        VideoSurfaceCanvas(controller = controller)

        // 蓝光菜单 IG/PG 层叠加在播放器解码的视频之上：菜单画面来自磁盘，正片播放时菜单浮在正片上。
        if (blurayMenuSession != null && blurayMenuShowing) {
            BlurayMenuVideoOverlay(
                session = blurayMenuSession,
                sessionId = request.blurayMenuSessionId,
                resizeModeIndex = ui.resizeModeIndex,
                onSwitchRequest = controller::switchToRequest,
            )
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
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                        .padding(top = if (compactVideoHeight) 52.dp else 66.dp),
                )
            }
        }

        if (!ui.isInPipMode && ui.controlsVisible && !isVideoLoading && !bluraySessionActive) {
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

        if (!ui.isInPipMode && ui.controlsVisible && !ui.isLocked && !isVideoLoading && !blurayMenuShowing) {
            VideoCenterTransportOverlay(
                controller = controller,
                compactVideoHeight = compactVideoHeight,
                playModifier = if (isTelevision) Modifier.focusRequester(playFocus) else Modifier,
                modifier = Modifier.align(Alignment.Center),
            )

            VideoBottomControlsOverlay(
                controller = controller,
                danmakuPrefs = danmakuPrefs,
                subtitleChoices = subtitleChoices,
                compactVideoHeight = compactVideoHeight,
                safePlayerInsets = safePlayerInsets,
                showRotation = !bluraySessionActive,
                modifier = Modifier.align(Alignment.BottomCenter),
            )
        }

        if (!ui.isInPipMode && isVideoLoading) {
            CircularProgressIndicator(
                modifier = Modifier.align(Alignment.Center).size(40.dp),
                color = Color.White,
                trackColor = Color.White.copy(alpha = 0.24f),
                strokeWidth = 3.dp,
            )
        }

        VideoUpNextCardOverlay(
            visible = showUpNextCard,
            nextEpisode = controller.nextVideoEpisode,
            controlsVisible = ui.controlsVisible,
            compactVideoHeight = compactVideoHeight,
            safePlayerInsets = safePlayerInsets,
            onPlayNextNow = {
                session.autoAdvancedTriggered = true
                controller.switchVideoEpisode(request.queueIndex + 1)
            },
            onCancelUpNext = { session.upNextCancelled = true },
            modifier = Modifier.align(Alignment.BottomEnd),
        )

        val routeSummary = if (request.server.isNotBlank()) formatPlaybackRouteSummary(session.currentRouteKind) else null
        VideoChapterRightDrawer(
            visible = ui.showChapterSheet,
            chapters = request.chapters,
            positionMs = session.positionMs,
            durationMs = session.durationMs,
            safePlayerInsets = safePlayerInsets,
            onSelectChapter = { chapter ->
                ui.showChapterSheet = false
                controller.activeSeekTo(chapter.startMs)
                ui.hudMessage = chapter.title.ifBlank { formatDurationMs(chapter.startMs) }
                ui.bumpInteraction()
            },
            onDismiss = { ui.showChapterSheet = false },
        )
        VideoQueueRightDrawer(
            visible = ui.showQueueSheet,
            request = request,
            safePlayerInsets = safePlayerInsets,
            onSelectEpisode = { idx ->
                ui.showQueueSheet = false
                if (idx != request.queueIndex) controller.switchVideoEpisode(idx)
            },
            onDismiss = { ui.showQueueSheet = false },
        )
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
        val selectedSubtitleCodec = when {
            selectedSubtitleChoice == null -> ""
            controller.isMpvActive ->
                session.mpvSubtitleTracks.firstOrNull { it.isSelected }?.codec.orEmpty()
            else ->
                selectedSubtitleChoice.group
                    ?.getTrackFormat(selectedSubtitleChoice.trackIndex)
                    ?.sampleMimeType.orEmpty()
        }
        val selectedExternalSubUrl = selectedSubtitleChoice?.externalSub?.url?.lowercase().orEmpty()
        val bitmapSubtitle = selectedSubtitleCodec.contains("pgs", ignoreCase = true) ||
            selectedSubtitleCodec.contains("vobsub", ignoreCase = true) ||
            selectedSubtitleCodec.contains("dvd_subtitle", ignoreCase = true) ||
            selectedSubtitleCodec.contains("dvb_subtitle", ignoreCase = true) ||
            selectedSubtitleCodec.contains("dvbsubs", ignoreCase = true) ||
            selectedSubtitleCodec.contains("xsub", ignoreCase = true) ||
            selectedExternalSubUrl.endsWith(".sup")
        val assSubtitle = selectedSubtitleCodec.contains("ass", ignoreCase = true) ||
            selectedSubtitleCodec.contains("ssa", ignoreCase = true) ||
            selectedExternalSubUrl.endsWith(".ass") ||
            selectedExternalSubUrl.endsWith(".ssa")
        VideoSubtitleRightDrawer(
            visible = ui.showSubtitleSheet,
            choices = subtitleChoices,
            safePlayerInsets = safePlayerInsets,
            hint = if (request.preferDiscSubtitle && bluraySessionActive) {
                "内嵌字幕请在蓝光菜单中切换；外挂字幕可直接选择"
            } else {
                null
            },
            isMpvActive = controller.isMpvActive,
            subtitleScale = controller.playbackPrefs.subtitleScale,
            subtitleDelaySeconds = session.subtitleDelaySeconds,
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
            onDismiss = { ui.showSubtitleSheet = false },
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
            },
            onDismiss = { ui.showSpeedSheet = false },
        )
        VideoEngineRightDrawer(
            visible = ui.showEngineSheet && controller.ownsPlayer && !request.isBlurayDisc,
            activeEngineKind = session.activeEngineKind,
            routeSummary = routeSummary,
            safePlayerInsets = safePlayerInsets,
            onSelectEngine = { kind ->
                ui.showEngineSheet = false
                controller.switchVideoEngine(kind)
            },
            onDismiss = { ui.showEngineSheet = false },
        )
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
            exoPlayer = controller.exoPlayer,
            mpvEngine = session.mpvEngineHolder,
            isMpvActive = controller.isMpvActive,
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
                .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Horizontal))
                .padding(
                    start = 20.dp,
                    end = 20.dp,
                    top = if (playbackPrefs.infoSplashPosition.startsWith("top")) 92.dp else 0.dp,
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
            onDismiss = { ui.showPlaybackInfo = false; ui.bumpInteraction() },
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
    sessionId: String,
    resizeModeIndex: Int,
    onSwitchRequest: (MediaPlaybackRequest) -> Unit,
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

    LaunchedEffect(session) {
        // 菜单里选中电影：保留引擎会话，正片里还能“返回菜单”。
        // null 是“返回菜单”时清掉 replay 缓存的哨兵，必须忽略。
        session.engine.selected.collect { title ->
            if (title == null) return@collect
            // 正片播放中呼出的菜单选了当前这部正片：只关闭菜单层，视频继续播放，不重新加载。
            if (title.playlistId == session.moviePlaylistId) return@collect
            val next = session.buildMovieRequest(title.clipName, title.playlistId) ?: return@collect
            session.moviePlaylistId = title.playlistId
            onSwitchRequest(
                next.copy(
                    blurayMenuSessionId = sessionId,
                    blurayMenuMode = false,
                ),
            )
        }
    }
}

@OptIn(UnstableApi::class)
@Composable
private fun VideoSurfaceCanvas(controller: PlayerRuntimeController) {
    val ui = controller.ui
    val session = controller.session
    val isTelevision = rememberIsTelevision()
    val surfaceModifier = Modifier.fillMaxSize().then(
        if (isTelevision) Modifier.focusProperties { canFocus = false } else Modifier,
    )
    if (controller.isMpvActive) {
        val activeMpv = session.mpvEngineHolder
        if (activeMpv != null) {
            androidx.compose.runtime.key(activeMpv) {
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
                            holder.addCallback(activeMpv.createSurfaceCallback())
                            activeMpv.attachExistingSurfaceIfReady(holder)
                        }
                    },
                    update = { sv ->
                        activeMpv.attachExistingSurfaceIfReady(sv.holder)
                        activeMpv.setResizeMode(ui.resizeModeIndex)
                    },
                    modifier = surfaceModifier,
                )
            }
        }
    } else {
        val useTexture = controller.playbackPrefs.surfaceType == "texture"
        // 在组合作用域读取字号，播放器内调节后能立即重组并刷新字幕大小。
        val subtitleScale = controller.playbackPrefs.subtitleScale
        AndroidView(
            factory = { ctx ->
                val layoutId = if (useTexture) R.layout.mp_player_view_texture else R.layout.mp_player_view_surface
                (LayoutInflater.from(ctx).inflate(layoutId, null) as PlayerView).apply {
                    useController = false
                    if (isTelevision) {
                        isFocusable = false
                        isFocusableInTouchMode = false
                        descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
                    }
                    keepScreenOn = true
                    player = controller.exoPlayer
                    subtitleView?.setFractionalTextSize(
                        SubtitleView.DEFAULT_TEXT_SIZE_FRACTION * subtitleScale,
                    )
                    // 原生内核字幕字体：优先使用设置里导入的第一个字体，缺字时由系统字体回退。
                    SubtitleFontStore.primaryTypeface(ctx)?.let { typeface ->
                        subtitleView?.setStyle(
                            CaptionStyleCompat(
                                AndroidColor.WHITE,
                                AndroidColor.TRANSPARENT,
                                AndroidColor.TRANSPARENT,
                                CaptionStyleCompat.EDGE_TYPE_NONE,
                                AndroidColor.TRANSPARENT,
                                typeface,
                            ),
                        )
                    }
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    )
                }
            },
            update = { pv ->
                if (pv.player !== controller.exoPlayer) pv.player = controller.exoPlayer
                pv.resizeMode = VIDEO_RESIZE_MODES[ui.resizeModeIndex].first
                pv.subtitleView?.setFractionalTextSize(
                    SubtitleView.DEFAULT_TEXT_SIZE_FRACTION * subtitleScale,
                )
            },
            modifier = surfaceModifier,
        )
    }
}

/** 根据当前画面比例模式返回对应的直观图标。 */
private fun videoResizeModeIcon(resizeModeIndex: Int): ImageVector = when (resizeModeIndex) {
    1 -> Icons.Rounded.OpenInFull
    2 -> Icons.Rounded.FitScreen
    else -> Icons.Rounded.AspectRatio
}

/** 切换下一画面填充模式（自适应 -> 铺满裁剪 -> 拉伸填充）。 */
private fun cycleVideoResizeMode(controller: PlayerRuntimeController) {
    val ui = controller.ui
    val next = (ui.resizeModeIndex + 1) % VIDEO_RESIZE_MODES.size
    ui.resizeModeIndex = next
    controller.session.mpvEngineHolder?.setResizeMode(next)
    val modeLabel = VIDEO_RESIZE_MODES[next].second
    ui.hudMessage = when (next) {
        1 -> "画面已铺满裁剪"
        2 -> "画面已拉伸填充"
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
    DropdownMenuItem(text = { Text(label) }, leadingIcon = { Icon(icon, contentDescription = null) }, onClick = onClick)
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

    fun seekBy(deltaMs: Long) {
        controller.activeSeekTo(controller.activeCurrentPositionMs() + deltaMs)
        ui.bumpInteraction()
    }

    fun jumpChapter(forward: Boolean) {
        val chapters = request.chapters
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
    val background by animateColorAsState(
        targetValue = if (pressed && enabled) {
            Color(0xFF4DD0E1).copy(alpha = 0.55f)
        } else {
            Color.White.copy(alpha = if (enabled) 0.10f else 0.04f)
        },
        animationSpec = tween(durationMillis = 90),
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
                IconButton(onClick = onCollapse, modifier = Modifier.size(22.dp)) {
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
    val resizeModeLabel = VIDEO_RESIZE_MODES.getOrElse(ui.resizeModeIndex) { VIDEO_RESIZE_MODES[0] }.second
    val speedLabel = controller.speeds.getOrNull(controller.speedIndex)?.let { "${it}x" } ?: "1.0x"
    // 左上角显示剧名 + 季集号，避免只看到剧名。
    val headerTitle = remember(request.title, request.seriesName, request.seasonNumber, request.episodeNumber) {
        playerHeaderTitle(request)
    }
    Row(
        modifier = modifier.fillMaxWidth()
            .background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.6f), Color.Transparent)))
            .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        VideoIconButton(Icons.AutoMirrored.Rounded.ArrowBack, "返回", { controller.closeVideoCleanly() })
        Text(headerTitle, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Medium,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (!isLoading) {
            // 蓝光菜单画面（含浮在正片上的菜单）禁用旋转/小窗/投屏，避免把菜单当普通视频处理。
            if (isLandscape && !request.blurayMenuMode && !menuOverlayVisible) {
                VideoIconButton(
                    icon = videoResizeModeIcon(ui.resizeModeIndex),
                    label = "画面比例 · $resizeModeLabel",
                    onClick = { cycleVideoResizeMode(controller) },
                    tint = if (ui.resizeModeIndex == 0) Color.White else Color(0xFF4DD0E1),
                )
                VideoIconButton(Icons.Rounded.PictureInPictureAlt, "小窗播放", triggerPip, enabled = pipSupported)
                VideoIconButton(Icons.Rounded.Cast, "投屏", { ui.bumpInteraction(); ui.showCastSheet = true })
            }
            Box {
                var pickingQuality by remember(request.url) { mutableStateOf(false) }
                VideoIconButton(Icons.Rounded.MoreHoriz, "更多播放选项", {
                    pickingQuality = false
                    ui.bumpInteraction(); ui.showTopMoreMenu = true
                })
                DropdownMenu(expanded = ui.showTopMoreMenu, onDismissRequest = {
                    ui.showTopMoreMenu = false; ui.bumpInteraction()
                }) {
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
                    if (controller.ownsPlayer && controller.repository != null && session.supportsEmbyQuality &&
                        session.currentRouteKind in setOf(request.activeRouteKind, "emby_hls")) {
                        VideoMoreItem("Emby 画质 · ${session.embyQuality.label}", Icons.Rounded.Tune) {
                            pickingQuality = true
                            ui.bumpInteraction()
                        }
                        DropdownMenuItem(text = { Text("实际解码 · ${session.decodedSize.ifEmpty { "等待画面" }}") },
                            enabled = false, onClick = {})
                        if (session.qualityError.isNotEmpty()) {
                            DropdownMenuItem(text = { Text(session.qualityError) }, enabled = false, onClick = {})
                        }
                    }
                    if (!isLandscape && !request.blurayMenuMode && !menuOverlayVisible) {
                        if (pipSupported) {
                            VideoMoreItem("小窗播放", Icons.Rounded.PictureInPictureAlt) {
                                ui.showTopMoreMenu = false; triggerPip()
                            }
                        }
                        VideoMoreItem("投屏", Icons.Rounded.Cast) {
                            ui.showTopMoreMenu = false; ui.showCastSheet = true; ui.bumpInteraction()
                        }
                    }
                    // 横屏顶部有独立按钮；蓝光导航下顶栏没有该按钮，只在“更多”里提供画面比例。
                    if (!isLandscape || menuOverlayVisible) {
                        VideoMoreItem("画面比例 · $resizeModeLabel", videoResizeModeIcon(ui.resizeModeIndex)) {
                            ui.showTopMoreMenu = false; cycleVideoResizeMode(controller)
                        }
                    }
                    if (request.chapters.isNotEmpty()) {
                        VideoMoreItem("章节", Icons.AutoMirrored.Rounded.FormatListBulleted) {
                            ui.showTopMoreMenu = false; ui.showChapterSheet = true; ui.bumpInteraction()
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
                    if (controller.ownsPlayer && !request.isBlurayDisc) {
                        VideoMoreItem("切换播放内核 · ${session.activeEngineKind.displayName}", Icons.Rounded.Memory) {
                            ui.showTopMoreMenu = false; ui.showEngineSheet = true; ui.bumpInteraction()
                        }
                    }
                    val routeSummary = if (request.server.isNotBlank()) formatPlaybackRouteSummary(session.currentRouteKind) else null
                    if (routeSummary != null) DropdownMenuItem(text = { Text("播放方式 · $routeSummary") }, enabled = false, onClick = {})
                }
            }
        }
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
    val chapters = controller.request.chapters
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

    Row(modifier = modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(28.dp)) {
        VideoTransportButton(
            icon = Icons.Rounded.SkipPrevious,
            label = if (prevChapter != null) {
                if (isBluray) "上一章" else "上一章节"
            } else if (isBluray) {
                "上一章"
            } else {
                "上一集"
            },
            primary = false,
            enabled = canGoPrev,
        ) {
            if (prevChapter != null) {
                controller.activeSeekTo(prevChapter.startMs)
                val name = prevChapter.title.ifBlank { formatDurationMs(prevChapter.startMs) }
                ui.hudMessage = "上一章节 · $name"
            } else if (!isBluray && controller.hasPrevVideoEpisode) {
                controller.switchVideoEpisode(controller.request.queueIndex - 1)
            }
            ui.bumpInteraction()
        }
        VideoTransportButton(if (controller.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
            if (controller.isPlaying) "暂停" else "播放", true, modifier = playModifier) {
            if (controller.activeIsPlaying()) controller.activePause() else controller.activePlay()
            ui.bumpInteraction()
        }
        VideoTransportButton(
            icon = Icons.Rounded.SkipNext,
            label = if (nextChapter != null) {
                if (isBluray) "下一章" else "下一章节"
            } else if (isBluray) {
                "下一章"
            } else {
                "下一集"
            },
            primary = false,
            enabled = canGoNext,
        ) {
            if (nextChapter != null) {
                controller.activeSeekTo(nextChapter.startMs)
                val name = nextChapter.title.ifBlank { formatDurationMs(nextChapter.startMs) }
                ui.hudMessage = "下一章节 · $name"
            } else if (!isBluray && controller.hasNextVideoEpisode) {
                controller.switchVideoEpisode(controller.request.queueIndex + 1)
            }
            ui.bumpInteraction()
        }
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
    val chapters = controller.request.chapters.filter { it.startMs >= 0 && it.startMs < duration }
    val active = chapters.lastOrNull { it.startMs <= session.positionMs }
    BoxWithConstraints(modifier = modifier.height(44.dp)) {
        val trackWidth = maxWidth - 12.dp
        Slider(value = value, enabled = duration > 0, onValueChange = { ui.draggingProgress = it; ui.bumpInteraction() },
            onValueChangeFinished = {
                if (ui.draggingProgress >= 0f) controller.seekTimeline((ui.draggingProgress * duration).toLong())
                ui.draggingProgress = -1f; ui.bumpInteraction()
            }, modifier = Modifier.fillMaxWidth().align(Alignment.Center),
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
                }.clickable {
                    controller.activeSeekTo(chapter.startMs); ui.bumpInteraction()
                    ui.hudMessage = chapter.title.ifBlank { "章节 ${index + 1}" }
                }, contentAlignment = Alignment.Center) {
                Canvas(Modifier.size(6.dp)) { drawCircle(if (chapter == active) Color.Cyan else Color.White) }
            }
        }
    }
}

/** 时间轴首行和两端对齐工具栏次行用于竖屏，横屏合并为一行。 */
@Composable
private fun VideoBottomControlsOverlay(
    controller: PlayerRuntimeController,
    danmakuPrefs: DanmakuPreferencesStore,
    subtitleChoices: List<ResolvedTrackChoice>,
    compactVideoHeight: Boolean,
    safePlayerInsets: WindowInsets,
    showRotation: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val configuration = LocalConfiguration.current
    val compact = configuration.orientation != Configuration.ORIENTATION_LANDSCAPE || configuration.screenWidthDp < 600
    Column(modifier = modifier.fillMaxWidth()
        .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.65f))))
        .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal))
        .padding(horizontal = 20.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (compact) {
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

/** 当前时间、可拖动进度和总时长始终保持在同一行。 */
@Composable
private fun VideoTimelineRow(controller: PlayerRuntimeController, modifier: Modifier = Modifier) {
    val ui = controller.ui
    val timeline = MultipartPlaybackTimeline.from(controller.request, controller.session.durationMs)
    val duration = timeline?.durationMs ?: controller.session.durationMs
    val position = if (ui.draggingProgress >= 0) (ui.draggingProgress * duration).toLong() else controller.session.positionMs + (timeline?.offsetMs ?: 0)
    val end = if (ui.showRemainingTime) "-${formatDurationMs((duration - position).coerceAtLeast(0))}" else formatDurationMs(duration)
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(formatDurationMs(position), color = Color.White, fontSize = 12.sp)
        VideoChapterTimeline(controller, Modifier.weight(1f))
        Text(end, color = Color.White, fontSize = 12.sp, modifier = Modifier.clickable { ui.showRemainingTime = !ui.showRemainingTime; ui.bumpInteraction() })
    }
}

/** 右下角保留最高频三项：字幕、音轨、转向（多集含选集）；倍速移入更多，画面拉伸移至右上角。 */
@Composable
private fun VideoUtilityButtons(controller: PlayerRuntimeController, showRotation: Boolean = true) {
    val ui = controller.ui
    val activity = controller.context as? Activity
    val landscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        if (controller.request.queue.size > 1) VideoIconButton(Icons.AutoMirrored.Rounded.FormatListBulleted, if (controller.request.partGroupId != null) "选段" else "选集", { ui.showQueueSheet = true; ui.bumpInteraction() })
        VideoIconButton(Icons.Rounded.ClosedCaption, "字幕", { ui.showSubtitleSheet = true; ui.bumpInteraction() })
        VideoIconButton(Icons.Rounded.GraphicEq, "音轨", { ui.showAudioTrackSheet = true; ui.bumpInteraction() })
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

/** 下一集提示卡不改变中央快进按钮语义。 */
@Composable
private fun VideoUpNextCardOverlay(
    visible: Boolean,
    nextEpisode: MediaPlaybackRequest?,
    controlsVisible: Boolean,
    compactVideoHeight: Boolean,
    safePlayerInsets: WindowInsets,
    onPlayNextNow: () -> Unit,
    onCancelUpNext: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    AnimatedVisibility(
        visible = visible,
        enter = fadeIn(tween(220)) + slideInVertically(tween(220)) { it / 2 },
        exit = fadeOut(tween(180)) + slideOutVertically(tween(180)) { it / 2 },
        modifier = modifier
            .windowInsetsPadding(safePlayerInsets.only(WindowInsetsSides.Bottom + WindowInsetsSides.End))
            .padding(end = 20.dp, bottom = if (controlsVisible) (if (compactVideoHeight) 110.dp else 148.dp) else 28.dp),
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
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Surface(
                            onClick = onPlayNextNow,
                            shape = CircleShape,
                            color = colors.accent,
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 7.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Icon(Icons.Rounded.PlayArrow, contentDescription = null, tint = colors.primaryButtonFg, modifier = Modifier.size(16.dp))
                                Text("立即播放", color = colors.primaryButtonFg, fontSize = 12.5.sp, fontWeight = FontWeight.Bold)
                            }
                        }
                        Surface(
                            onClick = onCancelUpNext,
                            shape = CircleShape,
                            color = Color.White.copy(alpha = 0.14f),
                        ) {
                            Text(
                                text = "取消",
                                color = Color.White.copy(alpha = 0.90f),
                                fontSize = 12.5.sp,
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
    val closeFocus = remember { FocusRequester() }

    AnimatedVisibility(
        visible = visible,
        enter = fadeIn(tween(180)),
        exit = fadeOut(tween(150)),
        modifier = Modifier.fillMaxSize(),
    ) {
        LaunchedEffect(visible, isTelevision) {
            if (visible && isTelevision) {
                androidx.compose.runtime.withFrameNanos { }
                closeFocus.requestFocus()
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
                enter = slideInHorizontally(tween(220)) { it } + fadeIn(tween(160)),
                exit = slideOutHorizontally(tween(170)) { it } + fadeOut(tween(120)),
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
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 2.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = title,
                                color = Color.White,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                            IconButton(onClick = onDismiss, modifier = Modifier.size(28.dp)
                                .then(if (isTelevision) Modifier.focusRequester(closeFocus) else Modifier)
                                .remoteFocusHighlight(CircleShape)) {
                                Icon(
                                    Icons.Rounded.Close,
                                    contentDescription = "关闭",
                                    tint = Color.White.copy(alpha = 0.72f),
                                    modifier = Modifier.size(16.dp),
                                )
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
    VideoRightSideDrawer(
        visible = visible,
        title = "章节",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
        scrimAlpha = 0f,
        widthOverride = if (isLandscape) 252.dp else null,
        bottomPadding = if (isLandscape) 33.dp else 10.dp,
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
    VideoRightSideDrawer(
        visible = visible,
        title = "${if (request.partGroupId != null) "选段" else "选集"} (${list.size})",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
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
                                fontSize = 10.5.sp,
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

@Composable
private fun VideoSubtitleRightDrawer(
    visible: Boolean,
    choices: List<ResolvedTrackChoice>,
    safePlayerInsets: WindowInsets,
    hint: String? = null,
    isMpvActive: Boolean,
    subtitleScale: Float,
    subtitleDelaySeconds: Float,
    bitmapSubtitle: Boolean,
    assSubtitle: Boolean,
    onScaleChange: (Float) -> Unit,
    onDelayChange: (Float) -> Unit,
    onReset: () -> Unit,
    onSelectChoice: (ResolvedTrackChoice) -> Unit,
    onAddSubtitle: () -> Unit,
    onDismiss: () -> Unit,
) {
    val disableChoice = choices.firstOrNull { it.isDisable }
    val trackChoices = choices.filterNot { it.isDisable }
    var showSettings by remember { mutableStateOf(false) }
    LaunchedEffect(visible) { if (!visible) showSettings = false }
    // 遥控器焦点：进入设置落在「返回」，返回列表落在「字幕设置」入口，避免焦点丢失。
    val settingsEntryFocus = remember { FocusRequester() }
    val settingsBackFocus = remember { FocusRequester() }
    var settingsOpenedOnce by remember { mutableStateOf(false) }
    LaunchedEffect(visible, showSettings) {
        if (!visible) return@LaunchedEffect
        delay(80)
        if (showSettings) {
            settingsOpenedOnce = true
            runCatching { settingsBackFocus.requestFocus() }
        } else if (settingsOpenedOnce) {
            runCatching { settingsEntryFocus.requestFocus() }
        }
    }
    VideoRightSideDrawer(
        visible = visible,
        title = if (showSettings) "字幕设置" else "选择字幕轨道",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
        widthOverride = 264.dp,
    ) {
        if (showSettings) {
            SubtitleAdjustContent(
                isMpvActive = isMpvActive,
                subtitleScale = subtitleScale,
                subtitleDelaySeconds = subtitleDelaySeconds,
                bitmapSubtitle = bitmapSubtitle,
                assSubtitle = assSubtitle,
                onScaleChange = onScaleChange,
                onDelayChange = onDelayChange,
                onReset = onReset,
                onBack = { showSettings = false },
                backFocusRequester = settingsBackFocus,
            )
        } else {
        if (hint != null) {
            Text(
                text = hint,
                color = Color(0xFF9E9E9E),
                fontSize = 11.5.sp,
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
                    fontSize = 13.5.sp,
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
                    fontSize = 13.5.sp,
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
                .clickable { showSettings = true }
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
                fontSize = 13.5.sp,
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
            modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            itemsIndexed(trackChoices) { _, choice ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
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
                            fontSize = 13.5.sp,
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
    isMpvActive: Boolean,
    subtitleScale: Float,
    subtitleDelaySeconds: Float,
    bitmapSubtitle: Boolean,
    assSubtitle: Boolean,
    onScaleChange: (Float) -> Unit,
    onDelayChange: (Float) -> Unit,
    onReset: () -> Unit,
    onBack: () -> Unit,
    backFocusRequester: FocusRequester,
) {
    val accent = Color(0xFF4DD0E1)
    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(11.dp))
                .background(Color.White.copy(alpha = 0.06f))
                .remoteFocusHighlight(RoundedCornerShape(11.dp))
                .focusRequester(backFocusRequester)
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
            Text("返回字幕列表", color = Color.White, fontSize = 13.5.sp)
        }

        // ASS 与位图字幕都无法改字号，直接不显示字号区块，只保留时间差。
        if (!bitmapSubtitle && !assSubtitle) {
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
                        enabled = subtitleScale > 0.80f,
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
                        enabled = subtitleScale < 1.60f,
                        onClick = { onScaleChange(subtitleScale + 0.05f) },
                    )
                }
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("字幕时间差", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                Text(
                    text = formatSubtitleDelay(subtitleDelaySeconds),
                    color = if (isMpvActive) accent else Color.White.copy(alpha = 0.4f),
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                )
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                SubtitleDelayChip("◀1s", enabled = isMpvActive) { onDelayChange(subtitleDelaySeconds + 1f) }
                SubtitleDelayChip("◀0.1s", enabled = isMpvActive) { onDelayChange(subtitleDelaySeconds + 0.1f) }
                SubtitleDelayChip(
                    label = "归零",
                    enabled = isMpvActive && kotlin.math.abs(subtitleDelaySeconds) > 0.04f,
                ) { onDelayChange(0f) }
                SubtitleDelayChip("0.1s▶", enabled = isMpvActive) { onDelayChange(subtitleDelaySeconds - 0.1f) }
                SubtitleDelayChip("1s▶", enabled = isMpvActive) { onDelayChange(subtitleDelaySeconds - 1f) }
            }
            if (!isMpvActive) {
                SubtitleAdjustHint("当前为原生内核，时间差需切换到 MPV 内核后可用", warning = true)
            }
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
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

@Composable
private fun SubtitleAdjustHint(text: String, warning: Boolean = false) {
    Text(
        text = text,
        color = if (warning) Color(0xFFFFB74D) else Color.White.copy(alpha = 0.6f),
        fontSize = 11.sp,
        lineHeight = 15.sp,
    )
}

@Composable
private fun SubtitleStepButton(label: String, enabled: Boolean, onClick: () -> Unit) {
    Box(
        modifier = Modifier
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

@Composable
private fun RowScope.SubtitleDelayChip(label: String, enabled: Boolean, onClick: () -> Unit) {
    Box(
        modifier = Modifier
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

private fun formatSubtitleDelay(delay: Float): String = when {
    kotlin.math.abs(delay) < 0.05f -> "同步"
    delay > 0f -> String.format(java.util.Locale.US, "延后 %.1fs", delay)
    else -> String.format(java.util.Locale.US, "提前 %.1fs", -delay)
}

@Composable
private fun VideoAudioTrackRightDrawer(
    visible: Boolean,
    choices: List<ResolvedTrackChoice>,
    safePlayerInsets: WindowInsets,
    hint: String? = null,
    onSelectChoice: (ResolvedTrackChoice) -> Unit,
    onDismiss: () -> Unit,
) {
    VideoRightSideDrawer(
        visible = visible,
        title = "选择音轨",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
    ) {
        if (hint != null) {
            Text(
                text = hint,
                color = Color(0xFF9E9E9E),
                fontSize = 11.5.sp,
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
                modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                itemsIndexed(choices) { _, choice ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(11.dp))
                            .background(if (choice.selected) Color(0x384DD0E1) else Color.White.copy(alpha = 0.06f))
                            .clickable { onSelectChoice(choice) }
                            .padding(horizontal = 12.dp, vertical = 9.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = choice.label,
                            color = Color.White,
                            fontSize = 13.5.sp,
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

@Composable
private fun VideoSpeedRightDrawer(
    visible: Boolean,
    speeds: List<Float>,
    selectedIndex: Int,
    safePlayerInsets: WindowInsets,
    onSelectSpeed: (Int, Float) -> Unit,
    onDismiss: () -> Unit,
) {
    VideoRightSideDrawer(
        visible = visible,
        title = "选择播放倍速",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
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
                        .clip(RoundedCornerShape(11.dp))
                        .background(if (selected) Color(0x384DD0E1) else Color.White.copy(alpha = 0.06f))
                        .clickable { onSelectSpeed(idx, spd) }
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        text = label,
                        color = Color.White,
                        fontSize = 13.5.sp,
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

@Composable
private fun VideoEngineRightDrawer(
    visible: Boolean,
    activeEngineKind: ResolvedAndroidEngine,
    routeSummary: String?,
    safePlayerInsets: WindowInsets,
    onSelectEngine: (ResolvedAndroidEngine) -> Unit,
    onDismiss: () -> Unit,
) {
    val options = listOf(
        Triple(ResolvedAndroidEngine.NATIVE, "Media3 原生", "系统硬解省电秒开，支持原生画中画"),
        Triple(ResolvedAndroidEngine.ENHANCED, "MPV 全能", "libmpv 全格式，支持 ASS/PGS 特效字幕"),
    )
    VideoRightSideDrawer(
        visible = visible,
        title = "切换播放内核",
        safePlayerInsets = safePlayerInsets,
        onDismiss = onDismiss,
    ) {
        if (routeSummary != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(Color.White.copy(alpha = 0.06f))
                    .padding(horizontal = 11.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text("播放方式", color = Color.White.copy(alpha = 0.62f), fontSize = 12.sp)
                Text(routeSummary, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Medium)
            }
        }
        options.forEach { (kind, title, desc) ->
            val selected = activeEngineKind == kind
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(11.dp))
                    .background(if (selected) Color(0x384DD0E1) else Color.White.copy(alpha = 0.06f))
                    .clickable { onSelectEngine(kind) }
                    .padding(horizontal = 12.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Column(modifier = Modifier.weight(1f).padding(end = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(title, color = Color.White, fontSize = 13.5.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal)
                    Text(desc, color = Color.White.copy(alpha = 0.58f), fontSize = 11.sp)
                }
                if (selected) {
                    Icon(Icons.Rounded.Check, contentDescription = null, tint = Color(0xFF4DD0E1), modifier = Modifier.size(16.dp))
                }
            }
        }
    }
}

@Composable
private fun VideoDanmakuHost(
    controller: PlayerRuntimeController,
    danmakuPrefs: DanmakuPreferencesStore,
) {
    val request = controller.request
    val ui = controller.ui
    val session = controller.session
    val repository = controller.repository
    val danmakuScope = rememberCoroutineScope()
    val danmakuState = remember(request.url, request.itemId) { VideoDanmakuSessionState() }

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
            onDismiss = { ui.showDanmakuSettingsSheet = false },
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
            onDismiss = { ui.showDanmakuMatchSheet = false },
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
                    color = Color.White,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (request.subtitle.isNotBlank()) {
                    Text(
                        text = request.subtitle,
                        color = Color.White.copy(alpha = 0.74f),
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
                contentColor = Color.White,
                modifier = Modifier.size(40.dp),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = Icons.Rounded.SkipNext,
                        contentDescription = "下一首",
                        tint = Color.White,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
            IconButton(onClick = onClose, modifier = Modifier.size(28.dp)) {
                Icon(
                    Icons.Rounded.Close,
                    contentDescription = "关闭",
                    tint = Color.White.copy(alpha = 0.65f),
                    modifier = Modifier.size(18.dp),
                )
            }
        }
    }
}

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
                fontSize = 12.5.sp,
            )

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfaceContainerLow)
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
                    Text("兼容全部播放内核、外挂特效字幕与实时弹幕", color = colors.textSecondary, fontSize = 12.sp)
                }
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfaceContainerLow)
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
