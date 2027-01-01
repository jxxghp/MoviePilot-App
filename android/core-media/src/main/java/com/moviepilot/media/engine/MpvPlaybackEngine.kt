package com.moviepilot.media.engine

import android.content.Context
import android.media.MediaCodecList
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.Surface
import android.view.SurfaceHolder
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.media.ChineseSubtitleMatcher
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.PlaybackTrackPreference
import com.moviepilot.media.isHlsVariant
import com.moviepilot.media.pickInitialExternalSubtitle
import com.moviepilot.media.PlaybackHttpDataSource
import com.moviepilot.media.PrefetchedSubtitle
import com.moviepilot.media.SubtitlePrefetcher
import com.moviepilot.media.subtitle.MpvSubtitleFontFallback
import com.moviepilot.media.subtitle.SubtitleFontStore
import com.moviepilot.rustbridge.NativeSecretStore
import dev.jdtech.mpv.MPVLib
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.roundToLong

/** 当前光盘标题已有带会话令牌的本机地址，直接交给 MPV，其他地址仍需鉴权转发。 */
internal fun mpvHttpStreamUrl(
    targetUrl: String,
    discUrl: String?,
    headers: Map<String, String>,
    proxyFor: (String) -> LoopbackAuthProxy,
): String {
    if (targetUrl == discUrl) return targetUrl
    val proxy = proxyFor(targetUrl)
    proxy.updatePrimaryTarget(targetUrl, headers)
    return proxy.streamUrl
}

/** 进程内只查询一次设备的视频硬解能力。 */
private val hasHardwareVideoDecoder by lazy {
    runCatching {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { codec ->
            !codec.isEncoder && codec.isHardwareAccelerated &&
                !codec.name.startsWith("c2.goldfish.") && !codec.name.startsWith("OMX.goldfish.") &&
                codec.supportedTypes.any { it.startsWith("video/") }
        }
    }.getOrDefault(false)
}

/**
 * Android 端全能增强内核（每个播放会话独占一个 libmpv 句柄）：
 * - 通过 `LoopbackAuthProxy` 走本地 `127.0.0.1` 单会话随机令牌环回转发，完整复用自签名 TLS、
 *   同源 Cookie/Bearer 隔离与跨源 302 令牌剥离安全红线；
 * - 支持硬解 `mediacodec-copy` / 真正视频软解 `hwdec=no`、完整 `libass` 动漫特效字幕、PGS 图形字幕、
 *   大缓冲档位（64MiB / 180MiB）、人声压缩增强（`acompressor`）与 `0.5x~3.0x` 倍速；
 * - 内置 `SimpleBasePlayer` 桥接器接入 `MoviePilotPlaybackService`，保障通知栏/锁屏/蓝牙播控一致；
 * - 所有 `MPVLib.EventObserver` 回调统一派发回 `Looper.getMainLooper()`，原生生命周期通过串行锁防止重复初始化竞态。
 */
@OptIn(UnstableApi::class)
class MpvPlaybackEngine(
    context: Context,
    private val request: MediaPlaybackRequest,
    private val prefs: PlaybackPreferencesStore,
    initialStartPositionMs: Long,
    private val activeStreamRouteRef: AtomicReference<Pair<String, Map<String, String>>>,
    private val onStateSnapshot: (isPlaying: Boolean, positionMs: Long, durationMs: Long) -> Unit,
    private val onPlaybackReady: () -> Unit = {},
    private val onVideoSizeChanged: (width: Int, height: Int) -> Unit,
    private val onTracksUpdated: (audio: List<EngineTrackItem>, subtitles: List<EngineTrackItem>) -> Unit,
    private val onEnded: () -> Unit,
    private val onError: (errorCode: Int) -> Unit,
    private val prefetchedSubtitlesProvider: () -> Map<String, PrefetchedSubtitle> = { emptyMap() },
    private val selectedExternalSubKeyProvider: () -> String? = { null },
    private val deferRemoteSubtitlesToPrefetcher: Boolean = false,
    private val onSeek: (Long) -> Unit = {},
    private val autoPlay: Boolean = true,
    private val onBuffering: (Boolean) -> Unit = {},
    private val onSeekComplete: () -> Unit = {},
    private val audioSessionId: Int = 0,
    manageAudioFocus: Boolean = true,
    private val onLeaseEnded: (String?) -> Unit = {},
    internal val sharedControl: LocalPlaybackControl? = null,
) : VideoPlaybackEngine {
    override val engineName: String = "mpv"
    /** 等待当前媒体就绪后挂载的本地字幕。 */
    private data class PendingLocalSub(
        val filePath: String,
        val title: String,
        val language: String,
        val select: Boolean,
    )

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val released = AtomicBoolean(false)
    private val focus = if (manageAudioFocus) MpvAudioFocus(appContext, request.isAudio, ::applyPause) else null
    // 没有硬件视频解码器时不走 MediaCodec 的软件模拟层，避免首帧阻塞。
    private val isForceSw: Boolean = prefs.decodeMode == "sw_force" || (!request.isAudio && (request.videoSpec?.hardware == false || !hasHardwareVideoDecoder))
    // 各页面使用独立的原生句柄，视频创建和销毁不会重置后台音乐或插件音频。
    private val mpvLifecycleLock = Any()
    private lateinit var mpv: MPVLib
    private var mpvInitialized = false
    private var attachedSurface: Surface? = null
    private val output = PlaybackDeviceOutput(appContext) { refreshOutput() }
    private var sourceFps = 0f
    private var passthroughFailed = false
    private var passthrough = ""
    private var audioChannels = "auto-safe"
    override var secondarySubtitle: String? = null
        private set
    override var audioDelayMs = 0
        private set
    // 视频起播必须晚于 Surface 挂载，后台音频没有 Surface。
    private var pendingVideoUrl: String? = null
    private var openContentPfd: ParcelFileDescriptor? = null

    @Volatile private var currentPlaying: Boolean = false
    @Volatile private var currentPaused: Boolean = false
    @Volatile private var currentPositionMs: Long = initialStartPositionMs.coerceAtLeast(0L)
    // 传输流探测可能只返回一个播放项的时长，系统媒体会话必须使用整条 MPLS。
    @Volatile private var currentDurationMs: Long = request.blurayMainPlayback?.durationMs ?: 0L
    @Volatile private var currentSpeed: Float = if (request.isAudio) 1.0f else prefs.defaultSpeed.coerceIn(0.5f, 3.0f)
    @Volatile private var enginePlaybackState: Int = Player.STATE_BUFFERING
    @Volatile private var hasLoadedFile: Boolean = false
    @Volatile private var eofObserved: Boolean = false
    private val recovery = VideoDecodeRecovery(!request.isAudio && !isForceSw)
    private var playbackRestarted = false
    private val seekFrames = SeekFrameMonitor()
    private var simplifiedAfterSeek = false
    @Volatile private var droppedFrames = 0L
    @Volatile private var positionGeneration = 0L

    private var externalSubtitlesQueued: Boolean = false
    private val selection = ReloadTrackSelection(request.disableSubtitles)
    private var knownAudio = emptyList<EngineTrackItem>()
    private var knownSubtitles = emptyList<EngineTrackItem>()
    private var initialAudioApplied: Boolean = false
    private var initialSubtitleApplied: Boolean = false
    private val pendingLocalSubs = mutableListOf<PendingLocalSub>()
    private val externalPathToTrackId = ConcurrentHashMap<String, String>()
    private var loadingNewTarget = false
    private var loadStartPositionMs: Long = initialStartPositionMs.coerceAtLeast(0L)
    private var loopbackProxy: LoopbackAuthProxy? = null
    private var dvP5ShaderActive = false

    /** 将 MPV 状态映射到 Android 系统媒体会话。 */
    private inner class MpvSessionPlayer(
        private var bridgeMediaItem: MediaItem,
        private var mediaMeta: MediaMetadata,
    ) : SimpleBasePlayer(Looper.getMainLooper()) {
        /** 保持进度与队列不变，更新补全的音频封面和标题。 */
        fun update(item: MediaItem) {
            bridgeMediaItem = item
            mediaMeta = item.mediaMetadata
            invalidateState()
        }

        /** 通知系统重新读取 MPV 的当前状态。 */
        fun notifyStateChanged() {
            invalidateState()
        }

        /** 同步当前轨道、进度、倍速和系统可用命令。 */
        override fun getState(): State {
            val commands = Player.Commands.Builder()
                .addAll(
                    Player.COMMAND_GET_TIMELINE,
                    Player.COMMAND_PLAY_PAUSE,
                    Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
                    Player.COMMAND_SEEK_BACK,
                    Player.COMMAND_SEEK_FORWARD,
                    Player.COMMAND_SET_SPEED_AND_PITCH,
                    Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
                    Player.COMMAND_GET_METADATA,
                )
                .build()
            val durationUs = if (this@MpvPlaybackEngine.currentDurationMs > 0L) {
                this@MpvPlaybackEngine.currentDurationMs * 1000L
            } else {
                androidx.media3.common.C.TIME_UNSET
            }
            val itemData = MediaItemData.Builder(this@MpvPlaybackEngine.request.localResumeId.ifBlank { this@MpvPlaybackEngine.request.url })
                .setMediaItem(bridgeMediaItem)
                .setMediaMetadata(mediaMeta)
                .setDurationUs(durationUs)
                .setIsSeekable(this@MpvPlaybackEngine.currentDurationMs > 0L)
                .build()
            return State.Builder()
                .setAvailableCommands(commands)
                .setPlayWhenReady(!this@MpvPlaybackEngine.currentPaused, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
                .setPlaybackState(this@MpvPlaybackEngine.enginePlaybackState)
                .setPlaybackParameters(PlaybackParameters(this@MpvPlaybackEngine.currentSpeed))
                .setPlaylist(listOf(itemData))
                .setCurrentMediaItemIndex(0)
                .setContentPositionMs { this@MpvPlaybackEngine.currentPositionMs }
                .build()
        }

        /** 将系统播放和暂停命令转给当前实例。 */
        override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
            if (playWhenReady) this@MpvPlaybackEngine.play() else this@MpvPlaybackEngine.pause()
            return Futures.immediateVoidFuture()
        }

        /** 让系统和音频界面使用同一倍速设置。 */
        override fun handleSetPlaybackParameters(parameters: PlaybackParameters): ListenableFuture<*> {
            this@MpvPlaybackEngine.setSpeed(parameters.speed)
            return Futures.immediateVoidFuture()
        }

        /** 应用与系统的跳转都在此执行，返回后由 Media3 发送一次位置变更事件。 */
        override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> {
            this@MpvPlaybackEngine.applySeek(positionMs)
            return Futures.immediateVoidFuture()
        }

    }

    private val mpvSessionPlayer: MpvSessionPlayer

    /** 供 `PlaybackServiceBridge` 注册到系统 `MediaSession` 的 `SimpleBasePlayer` 桥接实例。 */
    override val sessionPlayer: Player
        get() = mpvSessionPlayer

    private val trackJson = Json { ignoreUnknownKeys = true }

    private val observer = object : MPVLib.EventObserver {
        /** 切回主线程处理当前实例的加载、换源、首帧和结束事件。 */
        override fun event(eventId: Int) {
            val generation = positionGeneration
            mainHandler.post {
                if (released.get()) return@post
                when (eventId) {
                    MPVLib.MpvEvent.MPV_EVENT_FILE_LOADED -> {
                        hasLoadedFile = true
                        eofObserved = false
                        enginePlaybackState = Player.STATE_READY
                        onPlaybackReady()
                        if (!externalSubtitlesQueued) {
                            externalSubtitlesQueued = true
                            attachManifestExternalSubtitles()
                        }
                        if (pendingLocalSubs.isNotEmpty()) {
                            val queued = pendingLocalSubs.toList()
                            pendingLocalSubs.clear()
                            queued.forEach { item ->
                                if (item.select) {
                                    initialSubtitleApplied = true
                                }
                                executeSubAddNow(item.filePath, item.title, item.language, item.select)
                            }
                        }
                        refreshTracksNow()
                        notifySessionAndUi()
                    }
                    MPVLib.MpvEvent.MPV_EVENT_VIDEO_RECONFIG -> {
                        val (w, h) = withActiveMpv(0 to 0) {
                            (mpv.getPropertyInt("video-params/w") ?: 0) to
                                (mpv.getPropertyInt("video-params/h") ?: 0)
                        }
                        if (w > 0 && h > 0) {
                            onVideoSizeChanged(w, h)
                            syncDolbyVisionProfile5Shader()
                        }
                    }
                    MPVLib.MpvEvent.MPV_EVENT_START_FILE -> loadingNewTarget = false
                    MPVLib.MpvEvent.MPV_EVENT_END_FILE -> {
                        // replace 先结束旧流再触发 START_FILE，不能将旧流的结束当作新地址失败。
                        if (!loadingNewTarget && !eofObserved && enginePlaybackState != Player.STATE_IDLE &&
                            enginePlaybackState != Player.STATE_ENDED) {
                            if (hasLoadedFile && retryDecodedAudio()) return@post
                            // 视频硬解在运行期异常中止时先自动降级软解重载一次，仅当软解仍失败才报错。
                            if (hasLoadedFile && triggerAutoSoftwareFallback()) {
                                return@post
                            }
                            currentPlaying = false
                            focus?.abandon()
                            enginePlaybackState = Player.STATE_IDLE
                            notifySessionAndUi()
                            onError(if (recovery.rendered) -1 else -3)
                        }
                    }
                    MPVLib.MpvEvent.MPV_EVENT_PLAYBACK_RESTART -> {
                        if (generation != positionGeneration) return@post
                        playbackRestarted = true
                        seekFrames.restart(SystemClock.elapsedRealtime(), droppedFrames)
                        onSeekComplete()
                        enginePlaybackState = Player.STATE_READY
                        notifySessionAndUi()
                    }
                }
            }
        }

        /** 忽略没有值的属性通知，保留最近一次有效状态。 */
        override fun eventProperty(property: String) = Unit

        /** 在原生事件线程只保留最新的输出丢帧数，避免每丢一帧就在主线程排队。 */
        override fun eventProperty(property: String, value: Long) {
            if (property == "frame-drop-count") droppedFrames = value
        }

        /** 将播放时钟与时长转换为系统会话使用的毫秒数。 */
        override fun eventProperty(property: String, value: Double) {
            val generation = positionGeneration
            mainHandler.post {
                if (released.get()) return@post
                when (property) {
                    "container-fps" -> {
                        sourceFps = value.toFloat()
                        updateFrameRate()
                    }
                    "time-pos" -> {
                        // 旧时钟回调可能在松手后才到达，不能将进度条和弹幕拖回跳转前。
                        if (generation != positionGeneration) return@post
                        if (value.isFinite() && value >= 0.0) {
                            currentPositionMs = (value * 1000.0).roundToLong()
                            onStateSnapshot(currentPlaying, currentPositionMs, currentDurationMs)
                            checkVideoOutputOrFallback()
                            adaptRenderingAfterSeek()
                        }
                    }
                    "duration" -> {
                        if (value.isFinite() && value > 0.0) {
                            currentDurationMs = request.blurayMainPlayback?.durationMs ?: (value * 1000.0).roundToLong()
                            notifySessionAndUi()
                        }
                    }
                }
            }
        }

        /** 区分主动暂停、缓冲暂停与自然播完。 */
        override fun eventProperty(property: String, value: Boolean) {
            mainHandler.post {
                if (released.get()) return@post
                when (property) {
                    "pause" -> {
                        if (value) seekFrames.cancel()
                        currentPaused = value
                        updateFrameRate()
                        currentPlaying = !value && enginePlaybackState != Player.STATE_ENDED
                        notifySessionAndUi()
                    }
                    "paused-for-cache" -> {
                        if (value) seekFrames.buffering()
                        onBuffering(value)
                        if (value && enginePlaybackState == Player.STATE_READY) {
                            enginePlaybackState = Player.STATE_BUFFERING
                        } else if (!value && hasLoadedFile && enginePlaybackState == Player.STATE_BUFFERING) {
                            enginePlaybackState = Player.STATE_READY
                        }
                        notifySessionAndUi()
                    }
                    "eof-reached" -> {
                        eofObserved = value
                        if (value && hasLoadedFile && !loadingNewTarget) {
                            finishPlayback()
                        }
                    }
                }
            }
        }

        /** 同步内嵌和外挂轨道的变化。 */
        override fun eventProperty(property: String, value: String) {
            mainHandler.post {
                if (released.get()) return@post
                if (property == "track-list") {
                    parseAndDispatchTracks(value)
                }
            }
        }
    }

    private val ownsControl: Boolean = sharedControl == null
    private val control: LocalPlaybackControl? = sharedControl?.also { shared ->
        shared.rebind({ positionMs }) { reason ->
            if (!released.get()) {
                release()
                onLeaseEnded(reason)
            }
        }
    } ?: request.playbackLease?.let { lease ->
        LocalPlaybackControl(lease, { positionMs }, { reason ->
            if (!released.get()) {
                release()
                onLeaseEnded(reason)
            }
        })
    }

    init {
        val mediaMeta = MediaMetadata.Builder()
            .setTitle(request.title)
            .setDisplayTitle(request.title)
            .apply {
                if (request.subtitle.isNotBlank()) {
                    setArtist(request.subtitle)
                    setSubtitle(request.subtitle)
                }
                if (request.albumTitle.isNotBlank()) {
                    setAlbumTitle(request.albumTitle)
                }
                request.artworkUrl?.takeIf { it.isNotBlank() }?.let {
                    setArtworkUri(Uri.parse(it))
                }
            }
            .build()
        val bridgeMediaItem = MediaItem.Builder()
            .setUri(Uri.parse(request.url))
            .setMediaMetadata(mediaMeta)
            .build()

        mpvSessionPlayer = MpvSessionPlayer(
            bridgeMediaItem = bridgeMediaItem,
            mediaMeta = mediaMeta,
        )

        val initOk = synchronized(mpvLifecycleLock) {
            runCatching {
                mpv = requireNotNull(MPVLib.create(appContext))
                configureMpvOptions()
                mpv.init()
                mpvInitialized = true
                mpv.addObserver(observer)
                mpv.observeProperty("time-pos", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
                if (!request.isAudio) {
                    mpv.observeProperty("container-fps", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
                    mpv.observeProperty("frame-drop-count", MPVLib.MpvFormat.MPV_FORMAT_INT64)
                }
                mpv.observeProperty("duration", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
                mpv.observeProperty("pause", MPVLib.MpvFormat.MPV_FORMAT_FLAG)
                mpv.observeProperty("paused-for-cache", MPVLib.MpvFormat.MPV_FORMAT_FLAG)
                mpv.observeProperty("eof-reached", MPVLib.MpvFormat.MPV_FORMAT_FLAG)
                mpv.observeProperty("track-list", MPVLib.MpvFormat.MPV_FORMAT_STRING)
                true
            }.getOrDefault(false)
        }

        val (initialUrl, _) = resolveInitialStreamRoute(request, activeStreamRouteRef)
        if (initOk && control?.start() != false) {
            refreshOutput()
            loadCurrentTarget(initialUrl)
        } else if (!initOk) {
            if (::mpv.isInitialized) runCatching { mpv.destroy() }
            enginePlaybackState = Player.STATE_IDLE
            mainHandler.post { if (!released.get()) onError(-2) }
        }
    }

    /** 让原生句柄调用与释放互斥，已销毁时返回默认值。 */
    private inline fun <T> withActiveMpv(default: T, block: () -> T): T {
        if (released.get()) return default
        return synchronized(mpvLifecycleLock) {
            if (released.get() || !mpvInitialized) {
                default
            } else {
                runCatching(block).getOrDefault(default)
            }
        }
    }

    /** 仅在当前实例存活时执行写操作。 */
    private inline fun runWithActiveMpv(block: () -> Unit) {
        withActiveMpv(Unit, block)
    }

    /** 电视/移动 GPU 统一采用轻量 `gpu` 输出，兼顾 4K 高码率流畅度、HDR 色调映射与杜比视界 Profile 5 着色器。 */
    private fun preferredVideoOutput(): String = if (request.isAudio) "null" else "gpu"

    /** 硬解固定采用 `mediacodec-copy`（规避部分电视 `aimagereader` 零拷贝在 seek 时触发 ANR 死锁），异常降级时切软解 `no`。 */
    private fun preferredHardwareDecode(): String =
        if (isForceSw || recovery.retried) "no" else "mediacodec-copy"

    /** 在初始化前按音视频类型设置输出、解码和缓冲策略。 */
    private fun configureMpvOptions() {
        val isLargeBuffer = prefs.bufferProfile == "large"
        val voName = preferredVideoOutput()

        mpv.setOptionString("vo", voName)
        mpv.setOptionString("gpu-context", "android")
        mpv.setOptionString("opengl-es", "yes")
        mpv.setOptionString("hwdec", preferredHardwareDecode())
        mpv.setOptionString("hwdec-codecs", "h264,hevc,vp9,av1")
        mpv.setOptionString("ytdl", "no")
        // 播放界面由 Compose 渲染，禁用内置 OSD 与 OSD fontconfig 扫描，避免起播阻塞 ~1.2s。
        mpv.setOptionString("osd-level", "0")
        mpv.setOptionString("osd-bar", "no")
        mpv.setOptionString("osd-font-provider", "none")
        // 为 GPU 渲染持久化着色器缓存，消除重复起播时的着色器重编译耗时。
        val shaderCacheDir = File(appContext.cacheDir, "mpv_gpu_shader_cache").apply { mkdirs() }
        mpv.setOptionString("gpu-shader-cache", "yes")
        mpv.setOptionString("gpu-shader-cache-dir", shaderCacheDir.absolutePath)
        // 电视/移动 GPU（UMA 架构）默认启用 `gpu-dumb-mode=yes` 单遍直出屏幕，跳过高带宽 4K 中间 FBO 与多余 PBO 拷贝，
        // 并开启独立解码队列使硬解拷回与 GPU 纹理上传并行流水化；仅在检测到杜比视界 Profile 5 时动态切回 `gpu-dumb-mode=no` 挂载色彩着色器。
        if (!request.isAudio) {
            mpv.setOptionString("vd-queue-enable", "yes")
            mpv.setOptionString("vd-queue-max-samples", "4")
            mpv.setOptionString("vd-queue-max-bytes", "96MiB")
            mpv.setOptionString("ad-queue-enable", "yes")
            mpv.setOptionString("fbo-format", "rgba8")
            mpv.setOptionString("scale", "bilinear")
            mpv.setOptionString("cscale", "bilinear")
            mpv.setOptionString("dscale", "bilinear")
            mpv.setOptionString("dither-depth", "no")
            mpv.setOptionString("interpolation", "no")
            mpv.setOptionString("hdr-compute-peak", "no")
            mpv.setOptionString("tone-mapping", "reinhard")
            mpv.setOptionString("gpu-dumb-mode", "yes")
        }
        mpv.setOptionString("ao", "audiotrack,opensles")
        // 增大音频输出环形缓冲（默认仅 0.2s），消除高码率 TrueHD 7.1/5.1、DTS-HD 与 4K 蓝光原盘播放时的 AudioTrack 欠载卡顿。
        mpv.setOptionString("audio-buffer", "0.6")
        mpv.setOptionString("audio-normalize-downmix", "yes")
        mpv.setOptionString("network-timeout", "20")
        if (audioSessionId > 0) mpv.setOptionString("ao-audiotrack-session-id", audioSessionId.toString())
        mpv.setOptionString("keep-open", "yes")
        mpv.setOptionString("force-window", "no")
        mpv.setOptionString("cache", "yes")
        mpv.setOptionString("demuxer-max-bytes", if (isLargeBuffer) "180MiB" else "64MiB")
        mpv.setOptionString("demuxer-max-back-bytes", if (isLargeBuffer) "64MiB" else "32MiB")
        if (request.isAudio) {
            mpv.setOptionString("audio-channels", "auto-safe")
            mpv.setOptionString("vid", "no")
            return
        }
        passthrough = allowedPassthrough()
        if (passthrough.isNotEmpty()) mpv.setOptionString("audio-spdif", passthrough)
        audioChannels = preferredAudioChannels()
        mpv.setOptionString("audio-channels", audioChannels)
        mpv.setOptionString("sub-auto", "no")
        mpv.setOptionString("embeddedfonts", "yes")
        // 开启 MKV 字幕预读，确保起播续播与进度条跳转后正在显示的 ASS/SRT 字幕立即出现，不等下一句对白。
        mpv.setOptionString("demuxer-mkv-subtitle-preroll", "yes")
        mpv.setOptionString("demuxer-mkv-subtitle-preroll-secs", "5")
        mpv.setOptionString("demuxer-mkv-subtitle-preroll-secs-index", "10")
        mpv.setOptionString("sub-visibility", "yes")
        // 保留字体配置与用户导入目录；部分平台缺少 fontconfig，还需提供可直接读取的
        // subfont.ttf 路径兜底。必须在 init / 首个字幕 renderer 创建前准备好。
        val configDir = SubtitleFontStore.ensureConfig(appContext)
        MpvSubtitleFontFallback.ensure(configDir)
        mpv.setOptionString("config", "yes")
        mpv.setOptionString("config-dir", configDir.absolutePath)
        val fontsDir = SubtitleFontStore.mpvFontsDir(appContext).absolutePath
        mpv.setOptionString("sub-fonts-dir", fontsDir)
        mpv.setOptionString("osd-fonts-dir", fontsDir)
        // 未导入自定义字体时跳过系统全量 fontconfig 扫描（~1.2s），由内嵌字体与 subfont.ttf（NotoSansCJK）秒级渲染。
        val hasCustomFonts = !SubtitleFontStore.isSystemMode(appContext) && SubtitleFontStore.list(appContext).isNotEmpty()
        mpv.setOptionString("sub-font-provider", if (hasCustomFonts) "auto" else "none")
        // ASS 保持原排版与视频坐标基准，避免特效字幕漂移或贴边截断；开启「忽略特效样式」时剥离为纯文本。
        mpv.setOptionString("sub-ass-override", if (prefs.ignoreAssStyle) "strip" else "no")
        mpv.setOptionString("sub-ass-use-video-data", "all")
        mpv.setOptionString("sub-ass-force-margins", "no")
        mpv.setOptionString("sub-margin-y", "36")
        // 双字幕模式下剥离副字幕 ASS 绝对坐标并置于顶部安全区（8%），彻底避免与底部主字幕重叠遮挡。
        mpv.setOptionString("secondary-sub-ass-override", "strip")
        mpv.setOptionString("secondary-sub-pos", "8")
        mpv.setOptionString("sub-scale", "%.2f".format(prefs.subtitleScale.coerceIn(0.8f, 1.6f)))
        mpv.setOptionString("speed", "%.2f".format(currentSpeed))
        if (prefs.audioNightMode) {
            mpv.setOptionString("af", "lavfi=[acompressor=ratio=4:makeup=4]")
        }

    }

    /** 只确认已恢复播放且视频输出链路完成配置，输入流的宽高不能作为出画依据。 */
    private fun checkVideoOutputOrFallback() {
        if (request.isAudio || !hasLoadedFile || loadingNewTarget || recovery.surfaceReady) return
        if (!currentPlaying || currentPaused || attachedSurface?.isValid != true) {
            recovery.resetClock()
            return
        }
        val outputReady = playbackRestarted && withActiveMpv(false) {
            (mpv.getPropertyInt("video-out-params/w") ?: 0) > 0 &&
                (mpv.getPropertyInt("video-out-params/h") ?: 0) > 0
        }
        if (recovery.timedOut(currentPositionMs, outputReady) && !triggerAutoSoftwareFallback()) {
            // 软解也只有声音时通知上层选择下一条线路，不能无限重载或继续播放黑屏。
            enginePlaybackState = Player.STATE_IDLE
            currentPlaying = false
            currentPaused = true
            runWithActiveMpv { mpv.setPropertyBoolean("pause", true) }
            onError(-3)
        }
    }

    /** 仅简化当前视频的 GPU 渲染，不重开流，不更换音轨，也不改变解码模式或用户偏好。 */
    private fun adaptRenderingAfterSeek() {
        if (request.isAudio || simplifiedAfterSeek || dvP5ShaderActive || !playbackRestarted || !currentPlaying ||
            currentPaused || attachedSurface?.isValid != true || enginePlaybackState != Player.STATE_READY
        ) return
        if (!seekFrames.needsSimplerRendering(SystemClock.elapsedRealtime(), droppedFrames)) return
        simplifiedAfterSeek = true
        runWithActiveMpv {
            if (mpv.getPropertyString("vo") != "gpu") {
                mpv.setPropertyString("vo", "gpu")
            }
            if (mpv.getPropertyString("gpu-dumb-mode") != "yes") {
                mpv.setPropertyString("gpu-dumb-mode", "yes")
            }
        }
    }

    /** 在同一条线路、同一个进度会话内切换软解，不重复创建播放记录。 */
    private fun triggerAutoSoftwareFallback(): Boolean {
        if (released.get() || !recovery.claimRetry()) return false
        val route = activeStreamRouteRef.get()
        val resumeMs = if (recovery.rendered) currentPositionMs else loadStartPositionMs
        runWithActiveMpv {
            mpv.setPropertyString("vo", "gpu")
            mpv.setPropertyString("gpu-dumb-mode", "yes")
            mpv.setPropertyString("hwdec", "no")
        }
        reloadInternal(route.first, route.second, resumeMs)
        return true
    }

    /** 为首次起播及换路由设置解码起点，不在 FILE_LOADED 播出片头后补跳转。 */
    private fun loadCurrentTarget(targetUrl: String) {
        if (!request.isAudio && attachedSurface?.isValid != true) {
            pendingVideoUrl = targetUrl
            return
        }
        pendingVideoUrl = null
        val lower = targetUrl.trim().lowercase()
        val playableUri = when {
            lower.startsWith("http://") || lower.startsWith("https://") -> mpvHttpStreamUrl(
                targetUrl, request.blurayMainPlayback?.url, activeStreamRouteRef.get().second, ::ensureLoopbackProxy,
            )
            lower.startsWith("content://") -> {
                runCatching {
                    openContentPfd?.close()
                    val pfd = appContext.contentResolver.openFileDescriptor(Uri.parse(targetUrl), "r")
                    openContentPfd = pfd
                    if (pfd != null) "fd://${pfd.fd}" else targetUrl
                }.getOrDefault(targetUrl)
            }
            lower.startsWith("file://") -> Uri.parse(targetUrl).path ?: targetUrl
            else -> targetUrl
        }
        loadingNewTarget = true
        positionGeneration++
        seekFrames.cancel()
        playbackRestarted = false
        recovery.awaitSurfaceOutput()
        enginePlaybackState = Player.STATE_BUFFERING
        // 同一线路恢复时沿用用户最后一次播放选择，首次加载才采用入口的自动播放设置。
        val shouldPlay = if (recovery.rendered) !currentPaused else autoPlay
        currentPlaying = shouldPlay && focus?.acquire() != false
        currentPaused = !currentPlaying
        runWithActiveMpv {
            // 切源时清空旧着色器并恢复轻量单遍渲染，避免将杜比视界 Profile 5 兜底着色器带入普通片源。
            if (dvP5ShaderActive) {
                mpv.setPropertyString("glsl-shaders", "")
                mpv.setPropertyString("gpu-dumb-mode", "yes")
                dvP5ShaderActive = false
            }
            // 从头起播不写入 options/start=0.0，避免 MPEG-TS/ISO 触发额外的首帧精确定位探测。
            mpv.setPropertyString("options/start", if (loadStartPositionMs > 0L) (loadStartPositionMs / 1000.0).toString() else "none")
            mpv.setPropertyBoolean("pause", currentPaused)
            if (request.blurayMenuMode) {
                mpv.setPropertyString("loop-file", "inf")
            }
            mpv.command(arrayOf("loadfile", playableUri, "replace"))
        }
    }

    /** 按解码器实际色彩属性动态开关杜比视界 Profile 5 硬解色彩兜底着色器。 */
    private fun syncDolbyVisionProfile5Shader() {
        if (request.isAudio || released.get()) return
        val shouldApply = withActiveMpv(false) {
            DolbyVisionProfile5Shader.shouldApply(
                codec = mpv.getPropertyString("current-tracks/video/codec"),
                hwdecCurrent = mpv.getPropertyString("hwdec-current"),
                decMatrix = mpv.getPropertyString("video-dec-params/colormatrix"),
                decPrimaries = mpv.getPropertyString("video-dec-params/primaries"),
                decGamma = mpv.getPropertyString("video-dec-params/gamma"),
                decLevels = mpv.getPropertyString("video-dec-params/colorlevels"),
                activeMatrix = mpv.getPropertyString("video-params/colormatrix"),
            )
        }
        if (shouldApply == dvP5ShaderActive) return
        if (shouldApply) {
            val path = DolbyVisionProfile5Shader.ensureShaderFile(appContext) ?: return
            runWithActiveMpv {
                // Profile 5 必须关闭 dumb 模式以允许自定义色彩校正 GLSL 着色器生效。
                mpv.setPropertyString("gpu-dumb-mode", "no")
                mpv.setPropertyString("glsl-shaders", path)
            }
            dvP5ShaderActive = true
        } else {
            runWithActiveMpv {
                mpv.setPropertyString("glsl-shaders", "")
                mpv.setPropertyString("gpu-dumb-mode", "yes")
            }
            dvP5ShaderActive = false
        }
    }

    /** 同一会话的媒体与外挂字幕复用当前线路的网络配置。 */
    private fun ensureLoopbackProxy(initialUrl: String): LoopbackAuthProxy {
        loopbackProxy?.let { return it }
        val allowInsecureTls = request.allowSelfSignedTls ||
            runCatching { NativeSecretStore(appContext).allowSelfSignedTls }.getOrDefault(false)
        val effectiveOrigin = request.originUrl.ifBlank { request.url }
        val effectiveOriginHeaders = request.sameOriginHeaders.ifEmpty { request.headers }
        val currentRoute = activeStreamRouteRef.get()
        val effectiveUrl = currentRoute.first.ifBlank { initialUrl }
        val effectiveHeaders = if (currentRoute.first.isNotBlank()) currentRoute.second else request.streamHeaders
        val okHttp = PlaybackHttpDataSource.createOkHttpClient(
            originUrl = effectiveOrigin,
            headers = effectiveOriginHeaders,
            allowSelfSignedTls = allowInsecureTls,
            streamUrl = effectiveUrl,
            streamHeaders = effectiveHeaders,
            activeStreamProvider = { activeStreamRouteRef.get() },
        )
        return LoopbackAuthProxy(okHttp, effectiveUrl, activeStreamRouteRef, mainPlaylist = request.isHlsVariant).also {
            loopbackProxy = it
        }
    }

    /** 媒体就绪后挂载清单字幕，避免与后台预取重复添加。 */
    private fun attachManifestExternalSubtitles() {
        if (request.isAudio || request.subtitles.isEmpty()) return
        val prefetchedMap = prefetchedSubtitlesProvider()
        val selectedExtKey = selectedExternalSubKeyProvider()
        var proxy: LoopbackAuthProxy? = null

        val preferredNonDeferredIdx: Int? = if (!deferRemoteSubtitlesToPrefetcher && !selection.subtitlesDisabled && selection.subtitle == null) {
            pickPreferredManifestSubtitleIndex()
        } else {
            null
        }

        request.subtitles.forEachIndexed { idx, sub ->
            val subUrl = sub.url.trim()
            if (subUrl.isBlank()) return@forEachIndexed
            val subKey = SubtitlePrefetcher.subtitleKey(sub)
            val prefetched = prefetchedMap[subKey]
            val localDirectPath = when {
                prefetched != null && prefetched.file.exists() -> normalizeLocalPath(prefetched.file.absolutePath)
                subUrl.startsWith("file://", ignoreCase = true) -> normalizeLocalPath(subUrl)
                subUrl.startsWith("/") -> normalizeLocalPath(subUrl)
                else -> null
            }
            val target = when {
                !localDirectPath.isNullOrBlank() -> localDirectPath
                deferRemoteSubtitlesToPrefetcher &&
                    (subUrl.startsWith("http://", ignoreCase = true) || subUrl.startsWith("https://", ignoreCase = true)) -> {
                    // 远端外挂字幕由预取器按需下载为本地真实后缀文件后动态注入，避免并发触发多次慢速字体子集化
                    return@forEachIndexed
                }
                subUrl.startsWith("http://", ignoreCase = true) || subUrl.startsWith("https://", ignoreCase = true) -> {
                    val p = proxy ?: ensureLoopbackProxy(activeStreamRouteRef.get().first).also { proxy = it }
                    p.registerAuxiliaryTarget("sub_${idx}_${sub.id}", subUrl)
                }
                else -> subUrl
            }
            val shouldSelect = !selection.subtitlesDisabled && (
                (selectedExtKey != null && selectedExtKey == subKey) ||
                    (selectedExtKey == null && preferredNonDeferredIdx == idx)
                )
            val title = sub.title.ifBlank { sub.language.ifBlank { "外挂字幕 ${idx + 1}" } }
            val lang = sub.language.ifBlank { "und" }
            if (shouldSelect) {
                initialSubtitleApplied = true
            }
            executeSubAddNow(target, title, lang, shouldSelect)
        }
    }

    /** 自动外挂和预取共用同一优先级，用户指定的内嵌字幕不会被中文外挂覆盖。 */
    private fun pickPreferredManifestSubtitleIndex(): Int? =
        pickInitialExternalSubtitle(request, prefs.preferChineseSub)?.let { request.subtitles.indexOf(it) }


    /** 把本地字幕 URI 转成可供 MPV 匹配的文件路径。 */
    private fun normalizeLocalPath(rawPathOrUri: String): String {
        val trimmed = rawPathOrUri.trim()
        if (trimmed.isBlank()) return ""
        val path = if (trimmed.startsWith("file://", ignoreCase = true)) {
            Uri.parse(trimmed).path ?: trimmed
        } else {
            trimmed
        }
        return if (path.startsWith("/")) {
            runCatching { File(path).canonicalPath }.getOrDefault(path)
        } else {
            path
        }
    }

    /** 添加一条字幕，保留未被选中轨道的可选状态。 */
    private fun executeSubAddNow(
        normalizedPath: String,
        safeTitle: String,
        safeLang: String,
        select: Boolean,
    ) {
        val existingId = externalPathToTrackId[normalizedPath]
        if (existingId != null) {
            if (select) {
                if (existingId == secondarySubtitle) selectSecondarySubtitle(null)
                runWithActiveMpv { mpv.setPropertyString("sid", existingId) }
            }
            return
        }
        runWithActiveMpv {
            mpv.command(
                arrayOf(
                    "sub-add",
                    normalizedPath,
                    if (select) "select" else "auto",
                    safeTitle,
                    safeLang,
                ),
            )
        }
    }

    /**
     * 动态挂载已预取落盘的外挂字幕文件并立即刷新轨道状态；
     * 若主媒体文件尚未完成 `MPV_EVENT_FILE_LOADED`，自动入队并在文件就绪瞬间执行挂载。
     */
    override fun addExternalSubtitleFile(
        localFilePath: String,
        title: String,
        language: String,
        select: Boolean,
    ) {
        if (released.get()) return
        val normalizedPath = normalizeLocalPath(localFilePath)
        if (normalizedPath.isBlank()) return
        val safeTitle = title.ifBlank { language.ifBlank { "外挂字幕" } }
        val safeLang = language.ifBlank { "und" }
        val action = Runnable {
            if (released.get()) return@Runnable
            if (select) selection.chooseSubtitle(null, disabled = false)
            if (!hasLoadedFile) {
                pendingLocalSubs.removeAll { it.filePath == normalizedPath }
                if (select) {
                    for (idx in pendingLocalSubs.indices) {
                        if (pendingLocalSubs[idx].select) {
                            pendingLocalSubs[idx] = pendingLocalSubs[idx].copy(select = false)
                        }
                    }
                }
                pendingLocalSubs += PendingLocalSub(normalizedPath, safeTitle, safeLang, select)
                return@Runnable
            }
            if (select) {
                initialSubtitleApplied = true
            }
            executeSubAddNow(normalizedPath, safeTitle, safeLang, select)
            refreshTracksNow()
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            action.run()
        } else {
            mainHandler.post(action)
        }
    }

    /** 根据本地字幕路径查询其在 `libmpv` 中已分配的轨道数字 ID（未挂载时返回 `null`）。 */
    override fun findTrackIdForExternalFile(localFilePath: String): String? {
        val normalized = normalizeLocalPath(localFilePath)
        if (normalized.isBlank()) return null
        return externalPathToTrackId[normalized]
    }

    /** 切换至新的降级路由并重新加载流（用于直连失败自动回退后台中转）。 */
    override fun reloadWithRoute(url: String, headers: Map<String, String>, positionMs: Long) {
        if (released.get()) return
        recovery.changeRoute()
        simplifiedAfterSeek = false
        if (!request.isAudio && !isForceSw) {
            runWithActiveMpv {
                mpv.setPropertyString("vo", preferredVideoOutput())
                mpv.setPropertyString("gpu-dumb-mode", if (dvP5ShaderActive) "no" else "yes")
                mpv.setPropertyString("hwdec", preferredHardwareDecode())
            }
        }
        reloadInternal(url, headers, positionMs)
    }

    /** 内部重载当前流或新线路，保留同一路由内的解码重试状态。 */
    private fun reloadInternal(url: String, headers: Map<String, String>, positionMs: Long) {
        activeStreamRouteRef.set(url to headers)
        loadStartPositionMs = positionMs.coerceAtLeast(0L)
        hasLoadedFile = false
        eofObserved = false
        externalSubtitlesQueued = false
        initialAudioApplied = false
        initialSubtitleApplied = false
        externalPathToTrackId.clear()
        loadCurrentTarget(url)
    }

    /** 若 `SurfaceView` 的底层表面在注册监听前已创建就绪，立即补挂渲染表面。 */
    fun attachExistingSurfaceIfReady(holder: SurfaceHolder) {
        val surface = holder.surface ?: return
        if (!surface.isValid || released.get() || request.isAudio) return
        runWithActiveMpv {
            if (attachedSurface !== surface) {
                mpv.attachSurface(surface)
                attachedSurface = surface
                recovery.awaitSurfaceOutput()
                updateFrameRate()
                mpv.setPropertyString("vo", preferredVideoOutput())
                mpv.setPropertyString("vid", "auto")
                val frame = holder.surfaceFrame
                if (frame != null && frame.width() > 0 && frame.height() > 0) {
                    mpv.setPropertyString("android-surface-size", "${frame.width()}x${frame.height()}")
                }
            }
        }
        pendingVideoUrl?.let(::loadCurrentTarget)
    }

    /** 初次 Surface 回调和 Compose 更新使用同一挂载路径，避免重发 loadfile。 */
    fun createSurfaceCallback(): SurfaceHolder.Callback = object : SurfaceHolder.Callback {
        /** 只在有效显示表面到达后加载排队的视频。 */
        override fun surfaceCreated(holder: SurfaceHolder) = attachExistingSurfaceIfReady(holder)

        /** 同步可见区域尺寸，供原生渲染器重新排版。 */
        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            if (released.get() || request.isAudio) return
            if (width > 0 && height > 0) {
                runWithActiveMpv {
                    mpv.setPropertyString("android-surface-size", "${width}x${height}")
                }
            }
        }

        /** 表面离开时移除视频输出，保留播放会话。 */
        override fun surfaceDestroyed(holder: SurfaceHolder) {
            if (released.get() || request.isAudio) return
            runWithActiveMpv {
                if (attachedSurface !== holder.surface) return@runWithActiveMpv
                attachedSurface = null
                output.requestFrameRate(null, 0f)
                seekFrames.cancel()
                recovery.resetClock()
                mpv.setPropertyString("vid", "no")
                mpv.setPropertyString("vo", "null")
                mpv.detachSurface()
            }
        }
    }

    /** 当前是否正在播放。 */
    override val isPlaying: Boolean
        get() = currentPlaying

    /** 当前播放位置（毫秒）。 */
    override val positionMs: Long
        get() = currentPositionMs

    /** 当前媒体总时长（毫秒）。 */
    override val durationMs: Long
        get() = currentDurationMs

    /** 开始或继续播放。 */
    override fun play() {
        if (released.get()) return
        if (enginePlaybackState == Player.STATE_ENDED) {
            val route = activeStreamRouteRef.get()
            reloadWithRoute(route.first, route.second, 0)
            return
        }
        if (focus?.acquire() != false) applyPause(false)
    }

    /** 用户暂停后不再响应之前的焦点恢复事件。 */
    override fun pause() {
        focus?.abandon()
        applyPause(true)
    }

    /** 临时中断保留焦点请求，用户操作和系统事件共用同一条暂停路径。 */
    private fun applyPause(paused: Boolean) {
        if (released.get()) return
        if (!paused && control != null) {
            control.resume { applyApprovedPause(false) }
            return
        }
        if (paused) control?.pause()
        applyApprovedPause(paused)
    }

    /** 仅在通过会话恢复检查后操作底层暂停属性。 */
    private fun applyApprovedPause(paused: Boolean) {
        if (released.get()) return
        currentPaused = paused
        currentPlaying = !paused
        runWithActiveMpv { mpv.setPropertyBoolean("pause", paused) }
        notifySessionAndUi()
    }

    /** 通过 Media3 主线程的跳转命令同步控制栏、锁屏和通知栏的位置。 */
    override fun seekTo(targetMs: Long) {
        if (released.get()) return
        if (Looper.myLooper() != mainHandler.looper) {
            mainHandler.post { seekTo(targetMs) }
            return
        }
        // 新旧状态共享实时播放时钟，仅调用 invalidateState 无法识别跳转。
        mpvSessionPlayer.seekTo(targetMs)
    }

    /** 更新 MPV 和界面位置，避免在 handleSeek 内再次通知系统会话。 */
    private fun applySeek(targetMs: Long) {
        if (released.get()) return
        val clamped = targetMs.coerceIn(0L, request.blurayMainPlayback?.durationMs ?: Long.MAX_VALUE)
        recovery.resetClock()
        positionGeneration++
        if (!request.isAudio && !simplifiedAfterSeek && currentPlaying && !currentPaused) {
            seekFrames.seek()
        } else {
            seekFrames.cancel()
        }
        currentPositionMs = clamped
        onSeek(clamped)
        // 直接写 time-pos 属性触发绝对跳转，避免 seek 命令参数解析差异导致静默失败。
        runWithActiveMpv { mpv.setPropertyDouble("time-pos", clamped / 1000.0) }
        onStateSnapshot(currentPlaying, currentPositionMs, currentDurationMs)
    }

    /** 调节本实例音量，不修改设备音量。 */
    override fun setVolume(volume: Float) = runWithActiveMpv {
        mpv.setPropertyDouble("volume", volume.coerceIn(0f, 1f) * 100.0)
    }

    /** 设置播放倍速（支持 `0.5x ~ 3.0x`）。 */
    override fun setSpeed(speed: Float) {
        if (released.get()) return
        val clamped = speed.coerceIn(0.25f, 3.0f)
        currentSpeed = clamped
        refreshOutput()
        runWithActiveMpv { mpv.setPropertyDouble("speed", clamped.toDouble()) }
        notifySessionAndUi()
    }

    /** 蓝光菜单背景视频循环播放，避免菜单停在最后一帧。 */
    override fun setLoopFile(loop: Boolean) {
        if (released.get()) return
        runWithActiveMpv { mpv.setPropertyString("loop-file", if (loop) "inf" else "no") }
    }

    /** 实时调整字幕字号（仅文本与 ASS 生效，位图字幕不受影响）。 */
    override fun setSubtitleScale(scale: Float) {
        if (released.get()) return
        runWithActiveMpv { mpv.setPropertyDouble("sub-scale", scale.coerceIn(0.8f, 1.6f).toDouble()) }
    }

    /** 实时调整字幕时间差（秒，正值字幕延后）；ASS、文本、位图字幕都生效。 */
    override fun setSubtitleDelay(delaySeconds: Float) {
        if (released.get()) return
        runWithActiveMpv { mpv.setPropertyDouble("sub-delay", delaySeconds.coerceIn(-5f, 5f).toDouble()) }
    }

    /** 倍速和夜间压缩都要求解码后的样本。 */
    private fun allowedPassthrough(): String =
        if (request.isAudio || !prefs.hdmiPassthrough || prefs.audioNightMode || currentSpeed != 1f || passthroughFailed) ""
        else output.bitstreamFormats()

    /** 外接功放/多声道 HDMI 时保留多声道，仅电视内置双声道扬声器时在解码层归一化混音为立体声，显著降低欠载并提升人声清晰度。 */
    private fun preferredAudioChannels(): String =
        if (passthrough.isNotEmpty() || output.hasMultichannelPcmOutput()) "auto-safe" else "stereo"

    /** 会话结束或倍速播放时撤回原速请求。 */
    private fun updateFrameRate() {
        if (request.isAudio || released.get()) return
        val active = prefs.matchFrameRate && currentSpeed == 1f && !currentPaused
        output.requestFrameRate(attachedSurface, if (active) sourceFps else 0f)
    }

    /** 外设变化时更新音频直通与声道混音策略，并重新初始化选中的音轨。 */
    override fun refreshOutput() {
        if (request.isAudio || released.get()) return
        updateFrameRate()
        output.monitor(prefs.hdmiPassthrough, mainHandler)
        val next = allowedPassthrough()
        val nextChannels = if (next.isNotEmpty() || output.hasMultichannelPcmOutput()) "auto-safe" else "stereo"
        if (next == passthrough && nextChannels == audioChannels) return
        passthrough = next
        audioChannels = nextChannels
        runWithActiveMpv {
            mpv.setPropertyString("audio-spdif", next)
            mpv.setPropertyString("audio-channels", nextChannels)
            val original = mpv.getPropertyString("aid")?.toIntOrNull()
            if (hasLoadedFile && original != null && original > 0) {
                mpv.setPropertyString("aid", "no")
                mpv.setPropertyString("aid", original.toString())
            }
        }
    }

    /** 已开启直通且发生中断时最多按原进度重试一次 PCM。 */
    private fun retryDecodedAudio(): Boolean {
        if (passthrough.isEmpty() || passthroughFailed) return false
        passthroughFailed = true
        passthrough = ""
        runWithActiveMpv { mpv.setPropertyString("audio-spdif", "") }
        val route = activeStreamRouteRef.get()
        reloadInternal(route.first, route.second, if (recovery.rendered) currentPositionMs else loadStartPositionMs)
        return true
    }

    /** 按毫秒修正电视音响或蓝牙输出产生的延迟。 */
    override fun setAudioOffset(ms: Int) {
        audioDelayMs = ms.coerceIn(-5000, 5000)
        runWithActiveMpv { mpv.setPropertyDouble("audio-delay", audioDelayMs / 1000.0) }
    }

    /** 双字幕只使用本次会话已有轨道，切换正片后由用户重新指定。 */
    override fun selectSecondarySubtitle(id: String?) {
        secondarySubtitle = id?.takeIf { (it.toIntOrNull() ?: 0) > 0 }
        runWithActiveMpv {
            mpv.setPropertyString("secondary-sid", secondarySubtitle ?: "no")
        }
    }

    /** 设置视频画面比例模式（`0` = 自适应，`1` = 铺满裁剪，`2` = 拉伸填充）。 */
    override fun setResizeMode(modeIndex: Int) {
        if (released.get() || request.isAudio) return
        runWithActiveMpv {
            when (modeIndex) {
                1 -> {
                    mpv.setPropertyDouble("panscan", 1.0)
                    mpv.setPropertyString("keepaspect", "yes")
                }
                2 -> {
                    mpv.setPropertyDouble("panscan", 0.0)
                    mpv.setPropertyString("keepaspect", "no")
                }
                else -> {
                    mpv.setPropertyDouble("panscan", 0.0)
                    mpv.setPropertyString("keepaspect", "yes")
                }
            }
        }
    }

    /** 切换内嵌/外挂音轨（传轨道数字 ID）。 */
    override fun selectAudioTrack(trackId: String) {
        if (released.get()) return
        knownAudio.firstOrNull { it.id == trackId }?.let(selection::chooseAudio)
        runWithActiveMpv { mpv.setPropertyString("aid", trackId) }
        refreshTracksNow()
    }

    /** 切换内嵌/外挂字幕轨道（传轨道数字 ID）。 */
    override fun selectSubtitleTrack(trackId: String) {
        if (released.get()) return
        selection.chooseSubtitle(knownSubtitles.firstOrNull { it.id == trackId }, disabled = false)
        if (trackId == secondarySubtitle) selectSecondarySubtitle(null)
        runWithActiveMpv { mpv.setPropertyString("sid", trackId) }
        refreshTracksNow()
    }

    /** 关闭所有字幕显示。 */
    override fun disableSubtitles() {
        if (released.get()) return
        selection.chooseSubtitle(null, disabled = true)
        for (index in pendingLocalSubs.indices) {
            pendingLocalSubs[index] = pendingLocalSubs[index].copy(select = false)
        }
        selectSecondarySubtitle(null)
        runWithActiveMpv { mpv.setPropertyString("sid", "no") }
        refreshTracksNow()
    }

    /**
     * 播放信息面板用：批量读取 mpv 属性。
     *
     * 打包的 libmpv 版本不一定支持全部属性，不存在时返回 null，由面板隐藏对应行；
     * 未初始化或已释放时返回空表。
     */
    override fun readInfoProperties(keys: List<String>): Map<String, String?> = withActiveMpv(emptyMap()) {
        keys.associateWith { key ->
            when (key) {
                "mp-fps" -> output.requestedFps.takeIf { it > 0f }?.toString()
                "mp-spdif" -> when {
                    passthroughFailed -> "PCM (fallback)"
                    passthrough.isNotEmpty() -> passthrough
                    else -> "PCM"
                }
                "mp-render" -> when {
                    simplifiedAfterSeek -> "seek-safe"
                    isForceSw -> "software"
                    recovery.retried -> "software-retry"
                    else -> "auto"
                }
                else -> runCatching { mpv.getPropertyString(key) }.getOrNull()?.takeIf { it.isNotBlank() }
            }
        }
    }

    /** 外挂字幕加载失败时立即回退触发一次内嵌中文字幕自动选择，避免视频无字幕播放。 */
    override fun reapplyAutoSubtitleFallback() {
        if (released.get() || request.isAudio || selection.subtitlesDisabled) return
        val action = Runnable {
            if (released.get() || !hasLoadedFile || selection.subtitlesDisabled) return@Runnable
            if (knownSubtitles.any { it.isSelected }) return@Runnable
            initialSubtitleApplied = false
            refreshTracksNow()
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            action.run()
        } else {
            mainHandler.post(action)
        }
    }

    /** 主动刷新轨道列表。 */
    fun refreshTracksNow() {
        if (released.get()) return
        val raw = withActiveMpv<String?>(null) { mpv.getPropertyString("track-list") } ?: return
        parseAndDispatchTracks(raw)
    }

    /** 按实际流序号构造轨道列表，首次加载时应用语言偏好。 */
    private fun parseAndDispatchTracks(rawJson: String, allowInitialSelection: Boolean = true) {
        val arr = runCatching { trackJson.parseToJsonElement(rawJson).jsonArray }.getOrNull() ?: return
        val audioList = mutableListOf<EngineTrackItem>()
        val subList = mutableListOf<EngineTrackItem>()
        val nextExtMap = HashMap<String, String>()
        var audioIndex = 0
        var subtitleIndex = 0
        for (el in arr) {
            val obj = runCatching { el.jsonObject }.getOrNull() ?: continue
            val type = obj["type"]?.jsonPrimitive?.content ?: continue
            val id = obj["id"]?.jsonPrimitive?.intOrNull?.toString() ?: continue
            val lang = obj["lang"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() && it != "und" }
            val title = obj["title"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() }
            val codec = obj["codec"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() }
            val selected = obj["selected"]?.jsonPrimitive?.booleanOrNull == true
            val isDefault = obj["default"]?.jsonPrimitive?.booleanOrNull == true
            val extFile = obj["external-filename"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() }
            if (type == "sub" && extFile != null) {
                nextExtMap[normalizeLocalPath(extFile)] = id
            }
            // MPLS STN 提示按内嵌轨道顺序对齐；外挂字幕不参与。
            val hint = when {
                type == "audio" -> request.audioTrackLabels.getOrNull(audioIndex)
                type == "sub" && extFile == null -> request.subtitleTrackLabels.getOrNull(subtitleIndex)
                else -> null
            }
            if (type == "audio") audioIndex++
            if (type == "sub" && extFile == null) subtitleIndex++
            val effectiveLang = lang ?: inferLanguageCodeFromHint(hint)
            val channelCount = obj["demux-channel-count"]?.jsonPrimitive?.intOrNull
            val builtLabel = listOfNotNull(
                title,
                trackLanguageLabel(effectiveLang),
                friendlyTrackCodec(codec, type),
                trackChannelLabel(channelCount),
            ).joinToString(" · ").ifBlank { if (type == "audio") "音轨 $id" else "字幕 $id" }
            val label = hint?.takeIf { it.isNotBlank() } ?: builtLabel
            when (type) {
                "audio" -> audioList += EngineTrackItem(
                    commentary = obj["commentary"]?.jsonPrimitive?.booleanOrNull == true ||
                        label.contains("commentary", true) || label.contains("评论") || label.contains("解说"),
                    id = id, label = label, language = effectiveLang, isSelected = selected, codec = codec.orEmpty(),
                    isDefault = isDefault,
                )
                "sub" -> subList += EngineTrackItem(
                    forced = obj["forced"]?.jsonPrimitive?.booleanOrNull == true ||
                        label.contains("forced", true) || label.contains("强制"),
                    id = id, label = label, language = effectiveLang, isSelected = selected, codec = codec.orEmpty(),
                    isDefault = isDefault,
                )
            }
        }
        externalPathToTrackId.clear()
        externalPathToTrackId.putAll(nextExtMap)

        if (allowInitialSelection && hasLoadedFile && !request.isAudio) {
            var mutatedSelection = false
            if (!initialAudioApplied && audioList.isNotEmpty()) {
                initialAudioApplied = true
                val chosenAudio = when {
                    selection.audio != null -> selection.restore(audioList, isAudio = true)
                    request.preferredAudioIndex != null && request.preferredAudioIndex in audioList.indices ->
                        audioList[request.preferredAudioIndex]
                    !request.preferredAudioLang.isNullOrBlank() -> PlaybackTrackPreference.match(
                        audioList, request.preferredAudioLang, request.audioCommentary, audio = true,
                    ) ?: audioList.firstOrNull { it.label.equals(request.preferredAudioLang, true) }
                    else -> null
                }
                if (chosenAudio != null && !chosenAudio.isSelected) {
                    runWithActiveMpv { mpv.setPropertyString("aid", chosenAudio.id) }
                    mutatedSelection = true
                }
            }
            if (!initialSubtitleApplied) {
                if (selection.subtitlesDisabled) {
                    initialSubtitleApplied = true
                    if (subList.any { it.isSelected }) {
                        selectSecondarySubtitle(null)
                        runWithActiveMpv { mpv.setPropertyString("sid", "no") }
                        mutatedSelection = true
                    }
                } else if (selectedExternalSubKeyProvider() == null && subList.isNotEmpty()) {
                    initialSubtitleApplied = true
                    val explicitSub = when {
                        selection.subtitle != null -> selection.restore(
                            subList.filterNot { it.id in nextExtMap.values }, isAudio = false,
                        )
                        !request.preferredSubtitleId.isNullOrBlank() -> {
                            val targetId = request.preferredSubtitleId.trim()
                            subList.firstOrNull { it.id == targetId || it.label.contains(targetId) }
                        }
                        !request.preferredSubtitleLang.isNullOrBlank() -> PlaybackTrackPreference.match(
                            subList, request.preferredSubtitleLang, request.subtitleForced, audio = false,
                        ) ?: subList.firstOrNull { it.label.equals(request.preferredSubtitleLang, true) }
                        else -> null
                    }
                    val autoChinese = prefs.preferChineseSub && selection.subtitle == null &&
                        request.preferredSubtitleId.isNullOrBlank() && request.preferredSubtitleLang.isNullOrBlank()
                    val chosenSub = explicitSub ?: if (autoChinese) {
                        val extIds = nextExtMap.values.toSet()
                        subList
                            .map { item ->
                                item to ChineseSubtitleMatcher.scoreChineseSubtitle(
                                    language = item.language,
                                    label = item.label,
                                    isDefault = item.isDefault,
                                    isExternal = item.id in extIds,
                                )
                            }
                            .filter { it.second > 0 }
                            .maxByOrNull { it.second }
                            ?.first
                    } else {
                        null
                    }
                    if (chosenSub != null && !chosenSub.isSelected) {
                        runWithActiveMpv { mpv.setPropertyString("sid", chosenSub.id) }
                        mutatedSelection = true
                    }
                }
            }
            if (mutatedSelection) {
                val refreshed = withActiveMpv<String?>(null) { mpv.getPropertyString("track-list") }
                if (refreshed != null) {
                    parseAndDispatchTracks(refreshed, allowInitialSelection = false)
                    return
                }
            }
        }

        knownAudio = audioList
        knownSubtitles = subList
        onTracksUpdated(audioList, subList)
    }

    /** 在同一轮回调中更新应用与系统看到的状态。 */
    private fun notifySessionAndUi() {
        onStateSnapshot(currentPlaying, currentPositionMs, currentDurationMs)
        runCatching { mpvSessionPlayer.notifyStateChanged() }
    }

    /** 只交付一次播放完成事件。 */
    private fun finishPlayback() {
        if (enginePlaybackState == Player.STATE_ENDED) return
        currentPlaying = false
        focus?.abandon()
        enginePlaybackState = Player.STATE_ENDED
        notifySessionAndUi()
        onEnded()
    }

    /** 更新播放器元数据并刷新通知。 */
    override fun updateMetadata(item: MediaItem) = mpvSessionPlayer.update(item)

    /** 只异步销毁本实例的原生句柄和文件描述符。 */
    override fun release() {
        if (!released.compareAndSet(false, true)) return
        currentPlaying = false
        currentPaused = true
        if (ownsControl) {
            control?.close()
        }
        output.monitor(false, mainHandler)
        output.requestFrameRate(null, 0f)
        focus?.abandon()
        val proxyToClose = loopbackProxy
        loopbackProxy = null
        val pfdToClose = openContentPfd
        openContentPfd = null
        // 先关闭本地环回代理以立即中断起播期挂起的网络读阻塞，确保后续 mpv.destroy() 毫秒级返回不死锁
        runCatching { proxyToClose?.close() }
        synchronized(mpvLifecycleLock) {
            if (mpvInitialized) {
                runCatching { mpv.removeObserver(observer) }
                if (attachedSurface != null) {
                    attachedSurface = null
                    runCatching {
                        mpv.setPropertyString("vid", "no")
                        mpv.setPropertyString("vo", "null")
                        mpv.detachSurface()
                    }
                }
            } else {
                attachedSurface = null
            }
        }
        val task = teardownExecutor.submit {
            synchronized(mpvLifecycleLock) {
                if (mpvInitialized) {
                    runCatching { mpv.command(arrayOf("stop")) }
                    runCatching { mpv.destroy() }
                    mpvInitialized = false
                }
            }
            runCatching { pfdToClose?.close() }
        }
        lastTeardownFuture.set(task)
    }

    companion object {
        private val teardownExecutor = Executors.newSingleThreadExecutor { r ->
            Thread(r, "mp-mpv-teardown").apply { isDaemon = true }
        }
        private val lastTeardownFuture = AtomicReference<Future<*>?>(null)

        /** 切换至 ExoPlayer 前等待前序 MPV 原生解码器销毁完成，避免单路 4K 硬解电视争抢 MediaCodec 导致花屏。 */
        internal fun awaitPendingTeardown(timeoutMs: Long = 1_500L) {
            val future = lastTeardownFuture.get() ?: return
            runCatching { future.get(timeoutMs, TimeUnit.MILLISECONDS) }
        }
    }
}
