package com.moviepilot.media.engine

import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.SurfaceView
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ColorInfo
import androidx.media3.common.Format
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioCapabilities
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import androidx.media3.exoplayer.text.SubtitleDecoderFactory
import androidx.media3.exoplayer.text.TextOutput
import androidx.media3.exoplayer.text.TextRenderer
import androidx.media3.extractor.mkv.MatroskaExtractor
import androidx.media3.extractor.text.SubtitleDecoder
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.source.SingleSampleMediaSource
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorsFactory
import androidx.media3.extractor.text.DefaultSubtitleParserFactory
import androidx.media3.extractor.ts.DefaultTsPayloadReaderFactory
import androidx.media3.extractor.ts.TsExtractor
import androidx.media3.common.util.TimestampAdjuster
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.PlayerView
import androidx.media3.ui.SubtitleView
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.media.ChineseSubtitleMatcher
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.PlaybackHttpDataSource
import com.moviepilot.media.PlaybackTrackPreference
import com.moviepilot.media.PrefetchedSubtitle
import com.moviepilot.media.SubtitlePrefetcher
import com.moviepilot.media.isHlsVariant
import com.moviepilot.media.pickInitialExternalSubtitle
import com.moviepilot.rustbridge.NativeSecretStore
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/**
 * Android 端 Media3 ExoPlayer 硬件直出内核：
 * - 视频走 `SurfaceView` 零拷贝硬件直出，彻底绕过电视端 `OMX` 拷回带宽墙，4K 高码率原盘与 60fps 稳定满帧；
 * - 集成 Jellyfin `media3-ffmpeg-decoder` 扩展音频解码器（`EXTENSION_RENDERER_MODE_ON` + 解码回退），
 *   原生覆盖 TrueHD / Atmos、DTS / DTS-HD MA、AC3 / EAC3、FLAC、LPCM (`pcm_bluray`)、AAC、Opus、MP3；
 * - 配置 `TsExtractor` 4 MiB 探测窗口与 HDMV DTS / 非 IDR 关键帧支持，直接播放蓝光 ISO / BDMV 本地流；
 * - 字节优先 `DefaultLoadControl`（96 MiB / 160 MiB，1s 起播缓冲），兼顾秒级起播与 256MB 堆电视零 OOM；
 * - 遇到解码器、容器解析或硬件不支持的格式错误时，触发 [onFallbackToMpv] 自动无缝回退至 MPV 内核。
 */
@OptIn(UnstableApi::class)
class ExoPlaybackEngine(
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
    private val onFallbackToMpv: ((positionMs: Long, reason: String) -> Unit)? = null,
    private val prefetchedSubtitlesProvider: () -> Map<String, PrefetchedSubtitle> = { emptyMap() },
    private val selectedExternalSubKeyProvider: () -> String? = { null },
    private val onSeek: (Long) -> Unit = {},
    private val autoPlay: Boolean = true,
    private val onBuffering: (Boolean) -> Unit = {},
    private val onSeekComplete: () -> Unit = {},
    private val onLeaseEnded: (String?) -> Unit = {},
    internal val sharedControl: LocalPlaybackControl? = null,
) : VideoPlaybackEngine {

    /** 挂载到 `MergingMediaSource` 的外挂字幕条目。 */
    private data class ExternalSubEntry(
        val id: String,
        val uri: Uri,
        val normalizedPath: String,
        val title: String,
        val language: String,
        val mimeType: String,
    )

    /** 映射 `EngineTrackItem.id` 回 Media3 轨道组与轨索引。 */
    private data class TrackLocator(
        val groupIndex: Int,
        val trackIndex: Int,
    )

    override val engineName: String = "exo"
    override val supportsAudioDelay: Boolean = false
    override val supportsSubtitleDelay: Boolean = false
    override val supportsSecondarySubtitle: Boolean = false

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val released = AtomicBoolean(false)
    private val fallbackTriggered = AtomicBoolean(false)
    private val output = PlaybackDeviceOutput(appContext) { refreshOutput() }

    private val initialRoute: Pair<String, Map<String, String>> =
        resolveInitialStreamRoute(request, activeStreamRouteRef)

    private val allowInsecureTls: Boolean = request.allowSelfSignedTls ||
        runCatching { NativeSecretStore(appContext).allowSelfSignedTls }.getOrDefault(false)

    private val okHttpClient = PlaybackHttpDataSource.createOkHttpClient(
        originUrl = request.originUrl.ifBlank { initialRoute.first },
        headers = request.sameOriginHeaders.ifEmpty { request.headers },
        allowSelfSignedTls = allowInsecureTls,
        streamUrl = initialRoute.first,
        streamHeaders = initialRoute.second,
        activeStreamProvider = { activeStreamRouteRef.get() },
    )

    private val httpDataSourceFactory = OkHttpDataSource.Factory(okHttpClient)
    private val dataSourceFactory = DefaultDataSource.Factory(appContext, httpDataSourceFactory)
    private val m2tsDataSourceFactory = M2tsToTsDataSource.Factory(dataSourceFactory)

    private val baseExtractorsFactory = DefaultExtractorsFactory()
        .setTsExtractorFlags(
            DefaultTsPayloadReaderFactory.FLAG_ENABLE_HDMV_DTS_AUDIO_STREAMS or
                DefaultTsPayloadReaderFactory.FLAG_ALLOW_NON_IDR_KEYFRAMES,
        )
        .setTsExtractorTimestampSearchBytes(TS_TIMESTAMP_SEARCH_BYTES)
        .setConstantBitrateSeekingEnabled(true)
        .experimentalSetTextTrackTranscodingEnabled(false)

    private val extractorsFactory = object : ExtractorsFactory {
        override fun createExtractors(): Array<Extractor> =
            wrapExtractorsForBluray(baseExtractorsFactory.createExtractors())

        override fun createExtractors(
            uri: Uri,
            responseHeaders: Map<String, List<String>>,
        ): Array<Extractor> =
            wrapExtractorsForBluray(baseExtractorsFactory.createExtractors(uri, responseHeaders))
    }

    private fun wrapExtractorsForBluray(extractors: Array<Extractor>): Array<Extractor> {
        val useBlurayTs = request.blurayMainPlayback != null ||
            m2tsDataSourceFactory.hasDetectedM2ts() ||
            currentMediaUrl.substringBefore('?').endsWith(".m2ts", ignoreCase = true)
        val defaultPayloadFactory = if (useBlurayTs) {
            DefaultTsPayloadReaderFactory(
                DefaultTsPayloadReaderFactory.FLAG_ENABLE_HDMV_DTS_AUDIO_STREAMS or
                    DefaultTsPayloadReaderFactory.FLAG_ALLOW_NON_IDR_KEYFRAMES,
            )
        } else {
            null
        }
        return extractors.map { extractor ->
            when {
                useBlurayTs && extractor is TsExtractor && defaultPayloadFactory != null -> {
                    DtsMimeNormalizingExtractor(
                        TsExtractor(
                            TsExtractor.MODE_SINGLE_PMT,
                            TsExtractor.FLAG_EMIT_RAW_SUBTITLE_DATA,
                            DefaultSubtitleParserFactory(),
                            TimestampAdjuster(0L),
                            BlurayTsPayloadReaderFactory(defaultPayloadFactory),
                            TS_TIMESTAMP_SEARCH_BYTES,
                        ),
                    )
                }
                extractor is TsExtractor || extractor is MatroskaExtractor -> {
                    DtsMimeNormalizingExtractor(extractor)
                }
                else -> extractor
            }
        }.toTypedArray()
    }

    private val player: ExoPlayer
    private val authorizedSessionPlayer: Player

    /** 系统媒体会话（通知栏、蓝牙、耳机、遥控媒体键）统一经过授权播放/暂停链路，禁止绕过租约直接操作底层 Player。 */
    override val sessionPlayer: Player
        get() = authorizedSessionPlayer

    private var attachedPlayerView: PlayerView? = null
    private var currentResizeModeIndex: Int = 0
    private var currentSubtitleScale: Float = prefs.subtitleScale.coerceIn(0.8f, 1.6f)
    private var currentSubtitleDelaySec: Float = 0f

    override var secondarySubtitle: String? = null
        private set

    override var audioDelayMs: Int = 0
        private set

    @Volatile private var currentPositionMs: Long = initialStartPositionMs.coerceAtLeast(0L)
    @Volatile private var currentDurationMs: Long = request.blurayMainPlayback?.durationMs ?: 0L
    @Volatile private var currentPlaying: Boolean = false
    @Volatile private var currentMediaUrl: String = initialRoute.first
    @Volatile private var currentVideoFormat: Format? = null
    @Volatile private var currentAudioFormat: Format? = null
    @Volatile private var droppedVideoFrames: Long = 0L
    @Volatile private var renderedVideoFrames: Long = 0L
    @Volatile private var measuredVideoFps: Float = 0f
    @Volatile private var lastFpsSampleMs: Long = 0L
    @Volatile private var lastFpsSampleFrames: Long = 0L
    @Volatile private var prepareStartedAtMs: Long = 0L
    @Volatile private var firstFrameLatencyMs: Long = -1L
    @Volatile private var estimatedBandwidthBps: Long = 0L
    @Volatile private var readyEmitted: Boolean = false
    @Volatile private var endedEmitted: Boolean = false

    private val selection = ReloadTrackSelection(request.disableSubtitles)
    private var initialAudioApplied: Boolean = false
    private var initialSubtitleApplied: Boolean = false
    private var knownAudio = emptyList<EngineTrackItem>()
    private var knownSubtitles = emptyList<EngineTrackItem>()
    private val audioLocators = HashMap<String, TrackLocator>()
    private val subtitleLocators = HashMap<String, TrackLocator>()

    private val externalEntries = mutableListOf<ExternalSubEntry>()
    private val externalPathToTrackId = ConcurrentHashMap<String, String>()
    private var pendingSelectExternalId: String? = null
    private var bridgeMetadata: MediaMetadata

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

    private val positionTicker = object : Runnable {
        override fun run() {
            if (released.get()) return
            snapshotPlayerState()
            mainHandler.postDelayed(this, POSITION_POLL_INTERVAL_MS)
        }
    }

    init {
        // 若刚从 MPV 热切换而来，先等待其底层硬解实例彻底释放，避免单路 4K 硬解电视发生 MediaCodec 冲突花屏。
        MpvPlaybackEngine.awaitPendingTeardown()
        bridgeMetadata = MediaMetadata.Builder()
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

        val isLargeBuffer = prefs.bufferProfile == "large"
        val loadControl = DefaultLoadControl.Builder()
            .setTargetBufferBytes(if (isLargeBuffer) LARGE_BUFFER_BYTES else STANDARD_BUFFER_BYTES)
            .setBufferDurationsMs(
                if (isLargeBuffer) 8_000 else 5_000,
                if (isLargeBuffer) 25_000 else 15_000,
                if (isLargeBuffer) 1_200 else 1_000,
                if (isLargeBuffer) 2_500 else 2_000,
            )
            // 字节优先：避免 4K 蓝光原盘（60~100 Mbps）按时间缓冲把电视 256MB 堆撑爆触发 OOM。
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()

        val forceSoftwareVideo = prefs.decodeMode == "sw_force" || (!request.isAudio && request.videoSpec?.hardware == false)
        val allowPassthrough = prefs.hdmiPassthrough && !prefs.audioNightMode
        val codecSelector = when {
            forceSoftwareVideo && allowPassthrough -> SoftwareVideoPassthroughAudioCodecSelector
            forceSoftwareVideo -> SoftwarePreferredMediaCodecSelector
            allowPassthrough -> HardwareVideoPassthroughAudioCodecSelector
            else -> MediaCodecSelector.DEFAULT
        }
        val renderersFactory = MoviePilotRenderersFactory(
            context = appContext,
            forceSoftwareVideo = forceSoftwareVideo,
            allowHdmiPassthrough = allowPassthrough,
        )
            .setExtensionRendererMode(
                if (forceSoftwareVideo) DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER
                else DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON,
            )
            .setEnableDecoderFallback(true)
            .forceDisableMediaCodecAsynchronousQueueing()
            .setMediaCodecSelector(codecSelector)

        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(if (request.isAudio) C.AUDIO_CONTENT_TYPE_MUSIC else C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()

        player = ExoPlayer.Builder(appContext, renderersFactory)
            .setLoadControl(loadControl)
            .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ true)
            .setHandleAudioBecomingNoisy(true)
            .build()
        authorizedSessionPlayer = AuthorizedMediaSessionPlayer(
            delegate = player,
            onPlayRequested = ::play,
            onPauseRequested = ::pause,
        )

        // 解除 1080p UI 视口对 4K 视频轨的限制，防止双层杜比视界原盘误选 1080p 增强层而非 4K 主视频流。
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .clearViewportSizeConstraints()
            .setMaxVideoSize(Int.MAX_VALUE, Int.MAX_VALUE)
            .build()

        player.setPlaybackSpeed(
            if (request.isAudio) 1.0f else prefs.defaultSpeed.coerceIn(0.25f, 3.0f),
        )
        if (request.blurayMenuMode) {
            player.repeatMode = Player.REPEAT_MODE_ONE
        }

        // 统计硬件解码后实际送显帧率，供信息面板实时展示与性能诊断。
        player.setVideoFrameMetadataListener { _, _, _, _ ->
            val now = android.os.SystemClock.elapsedRealtime()
            val total = ++renderedVideoFrames
            if (firstFrameLatencyMs < 0L && prepareStartedAtMs > 0L) {
                firstFrameLatencyMs = (now - prepareStartedAtMs).coerceAtLeast(0L)
                Log.i(
                    TAG,
                    "first-frame latency=${firstFrameLatencyMs}ms video=${currentVideoFormat?.width}x${currentVideoFormat?.height} " +
                        "vCodec=${currentVideoFormat?.sampleMimeType} aCodec=${currentAudioFormat?.sampleMimeType} " +
                        "aCh=${currentAudioFormat?.channelCount} aRate=${currentAudioFormat?.sampleRate}",
                )
            }
            val prevMs = lastFpsSampleMs
            if (prevMs == 0L) {
                lastFpsSampleMs = now
                lastFpsSampleFrames = total
            } else if (now - prevMs >= 2_000L) {
                val df = total - lastFpsSampleFrames
                val dt = (now - prevMs) / 1000f
                if (dt > 0f && df >= 0L) {
                    measuredVideoFps = df / dt
                    Log.i(
                        TAG,
                        "fps=${"%.2f".format(measuredVideoFps)} rendered=$total dropped=$droppedVideoFrames " +
                            "pos=${currentPositionMs}ms v=${currentVideoFormat?.width}x${currentVideoFormat?.height} " +
                            "a=${currentAudioFormat?.sampleMimeType}/${currentAudioFormat?.channelCount}ch/${currentAudioFormat?.sampleRate}Hz " +
                            "sub=${knownSubtitles.firstOrNull { it.isSelected }?.label ?: "off"}",
                    )
                }
                lastFpsSampleMs = now
                lastFpsSampleFrames = total
            }
        }

        player.addAnalyticsListener(object : AnalyticsListener {
            override fun onVideoInputFormatChanged(eventTime: AnalyticsListener.EventTime, format: Format, decoderReuseEvaluation: androidx.media3.exoplayer.DecoderReuseEvaluation?) {
                currentVideoFormat = format
                updateFrameRate()
            }

            override fun onAudioInputFormatChanged(eventTime: AnalyticsListener.EventTime, format: Format, decoderReuseEvaluation: androidx.media3.exoplayer.DecoderReuseEvaluation?) {
                currentAudioFormat = format
            }

            override fun onDroppedVideoFrames(eventTime: AnalyticsListener.EventTime, droppedFrames: Int, elapsedMs: Long) {
                droppedVideoFrames += droppedFrames.coerceAtLeast(0).toLong()
            }

            override fun onBandwidthEstimate(
                eventTime: AnalyticsListener.EventTime,
                totalLoadTimeMs: Int,
                totalBytesLoaded: Long,
                bitrateEstimate: Long,
            ) {
                if (bitrateEstimate > 0L) estimatedBandwidthBps = bitrateEstimate
            }
        })

        player.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (released.get()) return
                when (playbackState) {
                    Player.STATE_BUFFERING -> {
                        onBuffering(true)
                        snapshotPlayerState()
                    }
                    Player.STATE_READY -> {
                        onBuffering(false)
                        if (!readyEmitted) {
                            readyEmitted = true
                            onPlaybackReady()
                        }
                        onSeekComplete()
                        updateFrameRate()
                        snapshotPlayerState()
                    }
                    Player.STATE_ENDED -> {
                        onBuffering(false)
                        currentPlaying = false
                        snapshotPlayerState()
                        if (!endedEmitted) {
                            endedEmitted = true
                            onEnded()
                        }
                    }
                    Player.STATE_IDLE -> {
                        onBuffering(false)
                        snapshotPlayerState()
                    }
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (released.get()) return
                currentPlaying = isPlaying
                updateFrameRate()
                snapshotPlayerState()
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (released.get()) return
                if (videoSize.width > 0 && videoSize.height > 0) {
                    onVideoSizeChanged(videoSize.width, videoSize.height)
                }
            }

            override fun onTracksChanged(tracks: Tracks) {
                if (released.get()) return
                parseAndDispatchTracks(tracks, allowInitialSelection = true)
            }

            override fun onPlayerError(error: PlaybackException) {
                if (released.get()) return
                Log.w(
                    TAG,
                    "ExoPlayer error code=${error.errorCode} (${error.errorCodeName}) msg=${error.message}",
                    error,
                )
                if (shouldFallbackToMpv(error) && onFallbackToMpv != null && fallbackTriggered.compareAndSet(false, true)) {
                    val resumePos = currentPositionMs.coerceAtLeast(0L)
                    Log.i(TAG, "Auto-falling back from ExoPlayer to MPV at ${resumePos}ms (${error.errorCodeName})")
                    onFallbackToMpv.invoke(resumePos, error.errorCodeName)
                    return
                }
                currentPlaying = false
                snapshotPlayerState()
                onError(error.errorCode)
            }
        })

        collectInitialExternalSubtitles()

        if (control?.start() != false) {
            refreshOutput()
            prepareCurrentMedia(initialRoute.first, initialStartPositionMs.coerceAtLeast(0L), autoPlay)
            mainHandler.postDelayed(positionTicker, POSITION_POLL_INTERVAL_MS)
        }
    }

    /** 绑定 `PlayerView` 并统一应用无黑底阴影字幕样式、字号缩放与画面比例。 */
    fun attachPlayerView(view: PlayerView) {
        if (released.get()) return
        attachedPlayerView = view
        if (view.player !== player) {
            view.player = player
        }
        view.useController = false
        view.keepScreenOn = true
        applyResizeModeToView(view, currentResizeModeIndex)
        configureSubtitleView(view.subtitleView)
        updateFrameRate()
    }

    /** 解除已销毁的 `PlayerView` 绑定，避免持有过期视图引用。 */
    fun detachPlayerView(view: PlayerView) {
        if (attachedPlayerView === view) {
            output.requestFrameRate(null, 0f)
            attachedPlayerView = null
        }
        if (view.player === player) {
            view.player = null
        }
    }

    /** 配置干净的无黑底阴影字幕样式与当前字号缩放。 */
    private fun configureSubtitleView(subtitleView: SubtitleView?) {
        val sv = subtitleView ?: return
        sv.setApplyEmbeddedStyles(!prefs.ignoreAssStyle)
        sv.setApplyEmbeddedFontSizes(!prefs.ignoreAssStyle)
        sv.setStyle(
            CaptionStyleCompat(
                Color.WHITE,
                Color.TRANSPARENT,
                Color.TRANSPARENT,
                CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW,
                Color.argb(220, 0, 0, 0),
                null,
            ),
        )
        sv.setFractionalTextSize(SubtitleView.DEFAULT_TEXT_SIZE_FRACTION * currentSubtitleScale)
        sv.setBottomPaddingFraction(0.06f)
    }

    /** 收集起播前已完成预取或本地直连的外挂字幕，直接合入首次 `MergingMediaSource`。 */
    private fun collectInitialExternalSubtitles() {
        if (request.isAudio || request.subtitles.isEmpty()) return
        val prefetchedMap = prefetchedSubtitlesProvider()
        val selectedExtKey = selectedExternalSubKeyProvider()
        val preferredIdx = if (!selection.subtitlesDisabled && selection.subtitle == null && selectedExtKey == null) {
            pickInitialExternalSubtitle(request, prefs.preferChineseSub)?.let { request.subtitles.indexOf(it) }
        } else {
            null
        }
        request.subtitles.forEachIndexed { idx, sub ->
            val subUrl = sub.url.trim()
            if (subUrl.isBlank()) return@forEachIndexed
            val subKey = SubtitlePrefetcher.subtitleKey(sub)
            val prefetched = prefetchedMap[subKey]
            val localPath = when {
                prefetched != null && prefetched.file.exists() -> normalizeLocalPath(prefetched.file.absolutePath)
                subUrl.startsWith("file://", ignoreCase = true) -> normalizeLocalPath(subUrl)
                subUrl.startsWith("/") -> normalizeLocalPath(subUrl)
                else -> null
            } ?: return@forEachIndexed
            val file = File(localPath)
            if (!file.exists()) return@forEachIndexed
            val mime = prefetched?.mimeType ?: guessSubtitleMimeType(localPath)
            val entryId = "ext:${externalEntries.size}"
            val title = sub.title.ifBlank { sub.language.ifBlank { "外挂字幕 ${idx + 1}" } }
            val lang = sub.language.ifBlank { "und" }
            externalEntries += ExternalSubEntry(
                id = entryId,
                uri = Uri.fromFile(file),
                normalizedPath = localPath,
                title = title,
                language = lang,
                mimeType = mime,
            )
            externalPathToTrackId[localPath] = entryId
            val shouldSelect = !selection.subtitlesDisabled && (
                (selectedExtKey != null && selectedExtKey == subKey) ||
                    (selectedExtKey == null && preferredIdx == idx)
                )
            if (shouldSelect) {
                pendingSelectExternalId = entryId
            }
        }
    }

    /** 构建主媒体源并与已挂载外挂字幕合并后执行 prepare。 */
    private fun prepareCurrentMedia(targetUrl: String, startPositionMs: Long, playWhenReady: Boolean) {
        currentMediaUrl = targetUrl
        endedEmitted = false
        prepareStartedAtMs = android.os.SystemClock.elapsedRealtime()
        firstFrameLatencyMs = -1L
        renderedVideoFrames = 0L
        measuredVideoFps = 0f
        lastFpsSampleMs = 0L
        lastFpsSampleFrames = 0L
        val primary = buildPrimaryMediaSource(targetUrl)
        val combined = if (externalEntries.isEmpty()) {
            primary
        } else {
            val subSources = externalEntries.map { entry ->
                val cfg = MediaItem.SubtitleConfiguration.Builder(entry.uri)
                    .setMimeType(entry.mimeType)
                    .setLanguage(entry.language.takeIf { it.isNotBlank() && it != "und" })
                    .setLabel(entry.title)
                    .setId(entry.id)
                    .build()
                SingleSampleMediaSource.Factory(dataSourceFactory)
                    .setTrackId(entry.id)
                    .createMediaSource(cfg, C.TIME_UNSET)
            }
            MergingMediaSource(primary, *subSources.toTypedArray())
        }
        if (selection.subtitlesDisabled) {
            player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                .build()
        }
        player.setMediaSource(combined, startPositionMs.coerceAtLeast(0L))
        player.prepare()
        player.playWhenReady = playWhenReady
    }

    /** 按流类型构建 `HlsMediaSource` 或配置好蓝光 M2TS 提取参数的 `ProgressiveMediaSource`。 */
    private fun buildPrimaryMediaSource(targetUrl: String): MediaSource {
        val mediaItem = MediaItem.Builder()
            .setUri(Uri.parse(targetUrl))
            .setMediaMetadata(bridgeMetadata)
            .build()
        val isHls = request.isHlsVariant ||
            targetUrl.substringBefore('?').endsWith(".m3u8", ignoreCase = true)
        return if (isHls) {
            HlsMediaSource.Factory(dataSourceFactory)
                .setAllowChunklessPreparation(true)
                .createMediaSource(mediaItem)
        } else {
            ProgressiveMediaSource.Factory(m2tsDataSourceFactory, extractorsFactory)
                .createMediaSource(mediaItem)
        }
    }

    /** 在主线程同步最新位置与时长并回报给上层界面。 */
    private fun snapshotPlayerState() {
        if (released.get()) return
        val pos = runCatching { player.currentPosition }.getOrDefault(currentPositionMs).coerceAtLeast(0L)
        val rawDur = runCatching { player.duration }.getOrDefault(C.TIME_UNSET)
        val dur = request.blurayMainPlayback?.durationMs
            ?: rawDur.takeIf { it != C.TIME_UNSET && it > 0L }
            ?: currentDurationMs
        currentPositionMs = pos
        if (dur > 0L) currentDurationMs = dur
        currentPlaying = runCatching { player.isPlaying }.getOrDefault(false)
        onStateSnapshot(currentPlaying, currentPositionMs, currentDurationMs)
    }

    /** 将 `ExoPlayer.currentTracks` 解析成统一的 `EngineTrackItem`，并执行首次音轨/中文字幕偏好选择。 */
    private fun parseAndDispatchTracks(tracks: Tracks, allowInitialSelection: Boolean) {
        val audioList = mutableListOf<EngineTrackItem>()
        val subList = mutableListOf<EngineTrackItem>()
        audioLocators.clear()
        subtitleLocators.clear()

        var audioIndex = 0
        var embeddedSubIndex = 0
        val extIds = externalEntries.map { it.id }.toSet()

        tracks.groups.forEachIndexed { groupIdx, group ->
            when (group.type) {
                C.TRACK_TYPE_AUDIO -> {
                    for (trackIdx in 0 until group.length) {
                        val format = group.getTrackFormat(trackIdx)
                        val id = "a:$groupIdx:$trackIdx"
                        audioLocators[id] = TrackLocator(groupIdx, trackIdx)
                        val hint = request.audioTrackLabels.getOrNull(audioIndex)
                        audioIndex++
                        val rawLang = format.language?.takeIf { it.isNotBlank() && it != "und" }
                        val effectiveLang = rawLang ?: inferLanguageCodeFromHint(hint)
                        val codec = format.sampleMimeType ?: format.codecs
                        val channels = format.channelCount.takeIf { it != Format.NO_VALUE && it > 0 }
                        val builtLabel = listOfNotNull(
                            format.label?.takeIf { it.isNotBlank() },
                            trackLanguageLabel(effectiveLang),
                            friendlyTrackCodec(codec, "audio"),
                            trackChannelLabel(channels),
                        ).joinToString(" · ").ifBlank { "音轨 ${audioList.size + 1}" }
                        val label = hint?.takeIf { it.isNotBlank() } ?: builtLabel
                        val isCommentary = (format.roleFlags and C.ROLE_FLAG_COMMENTARY) != 0 ||
                            label.contains("commentary", true) || label.contains("评论") || label.contains("解说")
                        val isDefault = (format.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0
                        audioList += EngineTrackItem(
                            id = id,
                            label = label,
                            language = effectiveLang,
                            isSelected = group.isTrackSelected(trackIdx),
                            codec = codec.orEmpty(),
                            commentary = isCommentary,
                            isDefault = isDefault,
                        )
                    }
                }
                C.TRACK_TYPE_TEXT -> {
                    for (trackIdx in 0 until group.length) {
                        val format = group.getTrackFormat(trackIdx)
                        val matchedExt = externalEntries.firstOrNull { entry ->
                            format.id == entry.id ||
                                format.id?.endsWith(":${entry.id}") == true ||
                                (format.label != null && format.label == entry.title)
                        }
                        val isExternal = matchedExt != null
                        val id = matchedExt?.id ?: "s:$groupIdx:$trackIdx"
                        subtitleLocators[id] = TrackLocator(groupIdx, trackIdx)
                        val hint = if (!isExternal) {
                            request.subtitleTrackLabels.getOrNull(embeddedSubIndex).also { embeddedSubIndex++ }
                        } else {
                            null
                        }
                        val extEntry = matchedExt
                        val rawLang = (format.language ?: extEntry?.language)?.takeIf { it.isNotBlank() && it != "und" }
                        val effectiveLang = rawLang ?: inferLanguageCodeFromHint(hint)
                        val rawCodec = if (format.sampleMimeType == MimeTypes.APPLICATION_MEDIA3_CUES) {
                            format.codecs
                        } else {
                            format.sampleMimeType ?: format.codecs
                        }
                        val codec = rawCodec ?: extEntry?.mimeType
                        val builtLabel = listOfNotNull(
                            (format.label ?: extEntry?.title)?.takeIf { it.isNotBlank() },
                            trackLanguageLabel(effectiveLang),
                            friendlyTrackCodec(codec, "sub"),
                        ).distinct().joinToString(" · ").ifBlank { "字幕 ${subList.size + 1}" }
                        val label = hint?.takeIf { it.isNotBlank() } ?: builtLabel
                        val isForced = (format.selectionFlags and C.SELECTION_FLAG_FORCED) != 0 ||
                            label.contains("forced", true) || label.contains("强制")
                        val isDefault = (format.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0
                        subList += EngineTrackItem(
                            id = id,
                            label = label,
                            language = effectiveLang,
                            isSelected = group.isTrackSelected(trackIdx) &&
                                !player.trackSelectionParameters.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT),
                            codec = codec.orEmpty(),
                            forced = isForced,
                            isDefault = isDefault,
                        )
                    }
                }
            }
        }

        knownAudio = audioList
        knownSubtitles = subList

        // 若有刚挂载的外挂字幕等待选中，在轨道出现瞬间立即切换。
        val pendingExt = pendingSelectExternalId
        if (pendingExt != null && subtitleLocators.containsKey(pendingExt)) {
            pendingSelectExternalId = null
            initialSubtitleApplied = true
            applyTextTrackSelection(pendingExt)
            return
        }

        if (allowInitialSelection && !request.isAudio) {
            if (!initialAudioApplied && audioList.isNotEmpty()) {
                initialAudioApplied = true
                val chosenAudio = when {
                    selection.audio != null -> selection.restore(audioList, isAudio = true)
                    request.preferredAudioIndex != null && request.preferredAudioIndex in audioList.indices ->
                        audioList[request.preferredAudioIndex]
                    !request.preferredAudioLang.isNullOrBlank() -> PlaybackTrackPreference.match(
                        audioList, request.preferredAudioLang, request.audioCommentary, audio = true,
                    ) ?: audioList.firstOrNull { it.label.equals(request.preferredAudioLang, true) }
                    // 蓝光原盘默认首轨即为原声主音轨（如 TrueHD 7.1 / DTS-HD MA），避免 Media3 按编码评分误切配音 AC3。
                    request.isBlurayDisc -> audioList.firstOrNull()
                    else -> null
                }
                if (chosenAudio != null && !chosenAudio.isSelected) {
                    applyAudioTrackSelection(chosenAudio.id)
                }
            }
            if (!initialSubtitleApplied) {
                if (selection.subtitlesDisabled) {
                    initialSubtitleApplied = true
                    if (subList.any { it.isSelected }) {
                        applyDisableSubtitles()
                    }
                } else if ((selectedExternalSubKeyProvider() == null || pendingSelectExternalId == null) && subList.isNotEmpty()) {
                    initialSubtitleApplied = true
                    val explicitSub = when {
                        selection.subtitle != null -> selection.restore(
                            subList.filterNot { it.id in extIds }, isAudio = false,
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
                        applyTextTrackSelection(chosenSub.id)
                    }
                }
            }
        }

        if (audioList.isNotEmpty() || subList.isNotEmpty()) {
            Log.i(
                TAG,
                "tracks audio=${audioList.map { "${if (it.isSelected) "*" else ""}${it.id}:${it.label}" }} " +
                    "subs=${subList.take(8).map { "${if (it.isSelected) "*" else ""}${it.id}:${it.label}" }} (total=${subList.size})",
            )
        }
        onTracksUpdated(audioList, subList)
    }

    private fun applyAudioTrackSelection(trackId: String) {
        val locator = audioLocators[trackId] ?: return
        val group = player.currentTracks.groups.getOrNull(locator.groupIndex)?.mediaTrackGroup ?: return
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
            .setOverrideForType(TrackSelectionOverride(group, listOf(locator.trackIndex)))
            .build()
    }

    private fun applyTextTrackSelection(trackId: String) {
        val locator = subtitleLocators[trackId] ?: return
        val group = player.currentTracks.groups.getOrNull(locator.groupIndex)?.mediaTrackGroup ?: return
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
            .setOverrideForType(TrackSelectionOverride(group, listOf(locator.trackIndex)))
            .build()
    }

    private fun applyDisableSubtitles() {
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            .build()
    }

    private fun updateFrameRate() {
        if (request.isAudio || released.get()) return
        val surface = (attachedPlayerView?.videoSurfaceView as? SurfaceView)?.holder?.surface
        val fps = currentVideoFormat?.frameRate?.takeIf { it > 1f } ?: 0f
        val active = prefs.matchFrameRate && player.playbackParameters.speed == 1f && currentPlaying
        output.requestFrameRate(surface, if (active) fps else 0f)
    }

    override val isPlaying: Boolean
        get() = currentPlaying

    override val positionMs: Long
        get() = currentPositionMs

    override val durationMs: Long
        get() = currentDurationMs

    override fun play() {
        if (released.get()) return
        runOnMain {
            if (player.playbackState == Player.STATE_ENDED) {
                endedEmitted = false
                player.seekTo(0L)
            }
            if (control != null) {
                control.resume {
                    if (!released.get()) player.play()
                }
            } else {
                player.play()
            }
        }
    }

    override fun pause() {
        if (released.get()) return
        runOnMain {
            control?.pause()
            player.pause()
        }
    }

    override fun seekTo(targetMs: Long) {
        if (released.get()) return
        runOnMain {
            val clamped = targetMs.coerceIn(0L, request.blurayMainPlayback?.durationMs ?: Long.MAX_VALUE)
            currentPositionMs = clamped
            onSeek(clamped)
            player.seekTo(clamped)
            onStateSnapshot(currentPlaying, currentPositionMs, currentDurationMs)
        }
    }

    override fun setVolume(volume: Float) {
        if (released.get()) return
        runOnMain { player.volume = volume.coerceIn(0f, 1f) }
    }

    override fun setSpeed(speed: Float) {
        if (released.get()) return
        runOnMain {
            player.setPlaybackSpeed(speed.coerceIn(0.25f, 3.0f))
            updateFrameRate()
        }
    }

    override fun setLoopFile(loop: Boolean) {
        if (released.get()) return
        runOnMain {
            player.repeatMode = if (loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        }
    }

    override fun setSubtitleScale(scale: Float) {
        if (released.get()) return
        currentSubtitleScale = scale.coerceIn(0.8f, 1.6f)
        runOnMain {
            attachedPlayerView?.subtitleView?.setFractionalTextSize(
                SubtitleView.DEFAULT_TEXT_SIZE_FRACTION * currentSubtitleScale,
            )
        }
    }

    override fun setSubtitleDelay(delaySeconds: Float) {
        // Media3 标准管道不直接支持动态字幕时间偏移；记录状态供切换或 UI 回显。
        currentSubtitleDelaySec = delaySeconds.coerceIn(-5f, 5f)
    }

    override fun setAudioOffset(ms: Int) {
        audioDelayMs = ms.coerceIn(-5000, 5000)
    }

    override fun selectSecondarySubtitle(id: String?) {
        secondarySubtitle = null
    }

    override fun setResizeMode(modeIndex: Int) {
        if (released.get() || request.isAudio) return
        currentResizeModeIndex = modeIndex
        runOnMain {
            attachedPlayerView?.let { applyResizeModeToView(it, modeIndex) }
        }
    }

    private fun applyResizeModeToView(view: PlayerView, modeIndex: Int) {
        view.resizeMode = when (modeIndex) {
            1 -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            2 -> AspectRatioFrameLayout.RESIZE_MODE_FILL
            else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
        }
    }

    override fun selectAudioTrack(trackId: String) {
        if (released.get()) return
        runOnMain {
            knownAudio.firstOrNull { it.id == trackId }?.let(selection::chooseAudio)
            applyAudioTrackSelection(trackId)
        }
    }

    override fun selectSubtitleTrack(trackId: String) {
        if (released.get()) return
        runOnMain {
            selection.chooseSubtitle(knownSubtitles.firstOrNull { it.id == trackId }, disabled = false)
            applyTextTrackSelection(trackId)
        }
    }

    override fun disableSubtitles() {
        if (released.get()) return
        runOnMain {
            selection.chooseSubtitle(null, disabled = true)
            pendingSelectExternalId = null
            applyDisableSubtitles()
        }
    }

    override fun addExternalSubtitleFile(
        localFilePath: String,
        title: String,
        language: String,
        select: Boolean,
    ) {
        if (released.get()) return
        val normalizedPath = normalizeLocalPath(localFilePath)
        if (normalizedPath.isBlank()) return
        val file = File(normalizedPath)
        if (!file.exists()) return
        runOnMain {
            if (released.get()) return@runOnMain
            if (select) selection.chooseSubtitle(null, disabled = false)
            val existingId = externalPathToTrackId[normalizedPath]
            if (existingId != null) {
                if (select) {
                    if (subtitleLocators.containsKey(existingId)) {
                        initialSubtitleApplied = true
                        applyTextTrackSelection(existingId)
                    } else {
                        pendingSelectExternalId = existingId
                    }
                }
                return@runOnMain
            }
            val entryId = "ext:${externalEntries.size}"
            val safeTitle = title.ifBlank { language.ifBlank { "外挂字幕" } }
            val safeLang = language.ifBlank { "und" }
            val mime = guessSubtitleMimeType(normalizedPath)
            externalEntries += ExternalSubEntry(
                id = entryId,
                uri = Uri.fromFile(file),
                normalizedPath = normalizedPath,
                title = safeTitle,
                language = safeLang,
                mimeType = mime,
            )
            externalPathToTrackId[normalizedPath] = entryId
            if (select) {
                pendingSelectExternalId = entryId
                initialSubtitleApplied = true
            }
            // 在当前进度无缝重建 MergingMediaSource，立即挂载新预取落盘的外挂字幕。
            val resumePos = runCatching { player.currentPosition }.getOrDefault(currentPositionMs).coerceAtLeast(0L)
            val keepPlaying = runCatching { player.playWhenReady }.getOrDefault(autoPlay)
            prepareCurrentMedia(currentMediaUrl, resumePos, keepPlaying)
        }
    }

    override fun findTrackIdForExternalFile(localFilePath: String): String? {
        val normalized = normalizeLocalPath(localFilePath)
        if (normalized.isBlank()) return null
        return externalPathToTrackId[normalized]
    }

    override fun reapplyAutoSubtitleFallback() {
        if (released.get() || request.isAudio || selection.subtitlesDisabled) return
        runOnMain {
            if (released.get() || selection.subtitlesDisabled) return@runOnMain
            if (knownSubtitles.any { it.isSelected }) return@runOnMain
            initialSubtitleApplied = false
            parseAndDispatchTracks(player.currentTracks, allowInitialSelection = true)
        }
    }

    override fun reloadWithRoute(url: String, headers: Map<String, String>, positionMs: Long) {
        if (released.get()) return
        runOnMain {
            activeStreamRouteRef.set(url to headers)
            initialAudioApplied = false
            initialSubtitleApplied = false
            readyEmitted = false
            endedEmitted = false
            prepareCurrentMedia(url, positionMs.coerceAtLeast(0L), autoPlay)
        }
    }

    override fun refreshOutput() {
        if (request.isAudio || released.get()) return
        runOnMain {
            updateFrameRate()
            attachedPlayerView?.subtitleView?.let(::configureSubtitleView)
        }
    }

    override fun readInfoProperties(keys: List<String>): Map<String, String?> {
        if (released.get()) return emptyMap()
        val vf = currentVideoFormat
        val af = currentAudioFormat
        val color = vf?.colorInfo
        val isDv = vf?.sampleMimeType == MimeTypes.VIDEO_DOLBY_VISION ||
            vf?.codecs.orEmpty().startsWith("dv", ignoreCase = true)
        val isPq = color?.colorTransfer == C.COLOR_TRANSFER_ST2084
        val isHlg = color?.colorTransfer == C.COLOR_TRANSFER_HLG
        val gamma = when {
            isPq -> "pq"
            isHlg -> "hlg"
            color?.colorTransfer == C.COLOR_TRANSFER_SDR -> "bt.1886"
            else -> null
        }
        val primaries = when (color?.colorSpace) {
            C.COLOR_SPACE_BT2020 -> "bt.2020"
            C.COLOR_SPACE_BT709 -> "bt.709"
            C.COLOR_SPACE_BT601 -> "bt.601"
            else -> null
        }
        val bufferedSec = if (Looper.myLooper() == Looper.getMainLooper()) {
            ((player.bufferedPosition - player.currentPosition).coerceAtLeast(0L)) / 1000.0
        } else {
            null
        }
        return keys.associateWith { key ->
            when (key) {
                "video-params/w" -> vf?.width?.takeIf { it > 0 }?.toString()
                "video-params/h" -> vf?.height?.takeIf { it > 0 }?.toString()
                "video-params/primaries" -> primaries
                "video-params/gamma" -> gamma
                "video-params/hdr10" -> if (isPq && !isDv) "yes" else null
                "video-params/dolby-vision" -> if (isDv) "yes" else null
                "container-fps" -> vf?.frameRate?.takeIf { it > 0f }?.toString()
                "estimated-vf-fps" -> measuredVideoFps.takeIf { it > 0.5f }?.let { "%.2f".format(it) }
                    ?: vf?.frameRate?.takeIf { it > 0f }?.toString()
                "video-bitrate" -> vf?.bitrate?.takeIf { it > 0 }?.toString()
                "audio-bitrate" -> af?.bitrate?.takeIf { it > 0 }?.toString()
                "current-tracks/video/codec" -> mapVideoMimeToMpvCodec(vf?.sampleMimeType, vf?.codecs)
                "current-tracks/audio/codec" -> mapAudioMimeToMpvCodec(af?.sampleMimeType)
                "current-tracks/audio/lang" -> af?.language?.takeIf { it.isNotBlank() && it != "und" }
                "current-tracks/audio/title" -> af?.label?.takeIf { it.isNotBlank() }
                "audio-params/channel-count" -> af?.channelCount?.takeIf { it > 0 }?.toString()
                "audio-params/samplerate" -> af?.sampleRate?.takeIf { it > 0 }?.toString()
                "audio-params/format" -> mapPcmEncodingToFormat(af?.pcmEncoding)
                "frame-drop-count" -> droppedVideoFrames.toString()
                "decoder-frame-drop-count" -> droppedVideoFrames.toString()
                "hwdec-current" -> if (prefs.decodeMode == "sw_force") "ExoPlayer (Software)" else "ExoPlayer (MediaCodec)"
                "current-ao" -> "AudioTrack"
                "mp-spdif" -> if (prefs.hdmiPassthrough && !prefs.audioNightMode) "Auto (HDMI Passthrough)" else "PCM"
                "mp-fps" -> output.requestedFps.takeIf { it > 0f }?.toString()
                "mp-render" -> "exo-surface"
                "demuxer-cache-duration" -> bufferedSec?.let { "%.1f".format(it) }
                "cache-speed" -> estimatedBandwidthBps.takeIf { it > 0L }?.let { (it / 8L).toString() }
                else -> null
            }
        }
    }

    override fun updateMetadata(item: MediaItem) {
        bridgeMetadata = item.mediaMetadata
    }

    override fun release() {
        if (!released.compareAndSet(false, true)) return
        currentPlaying = false
        mainHandler.removeCallbacks(positionTicker)
        if (ownsControl) {
            control?.close()
        }
        output.monitor(false, mainHandler)
        output.requestFrameRate(null, 0f)
        runOnMain {
            attachedPlayerView?.let { if (it.player === player) it.player = null }
            attachedPlayerView = null
            runCatching { player.release() }
        }
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == mainHandler.looper) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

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

    companion object {
        private const val TAG = "ExoPlaybackEngine"
        private const val POSITION_POLL_INTERVAL_MS = 250L
        private const val STANDARD_BUFFER_BYTES = 96 * 1024 * 1024
        private const val LARGE_BUFFER_BYTES = 160 * 1024 * 1024
        private const val TS_TIMESTAMP_SEARCH_BYTES = 4 * 1024 * 1024

        private val FALLBACK_ERROR_CODES = setOf(
            PlaybackException.ERROR_CODE_FAILED_RUNTIME_CHECK,
            PlaybackException.ERROR_CODE_DECODING_FAILED,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
            PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
            PlaybackException.ERROR_CODE_DECODER_QUERY_FAILED,
            PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED,
            PlaybackException.ERROR_CODE_AUDIO_TRACK_WRITE_FAILED,
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED,
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
            PlaybackException.ERROR_CODE_PARSING_MANIFEST_MALFORMED,
            PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED,
        )

        /** 判定当前 ExoPlayer 异常是否属于解码/封装不兼容，适合无缝回退至 MPV（网络故障不回退）。 */
        internal fun shouldFallbackToMpv(error: PlaybackException): Boolean =
            shouldFallbackToMpv(error.errorCode, error.cause)

        /** 按错误码与底层异常链判定是否应自动回退至 MPV（纯 JVM 可测）。 */
        internal fun shouldFallbackToMpv(errorCode: Int, cause: Throwable?): Boolean {
            if (errorCode in FALLBACK_ERROR_CODES) return true
            if (errorCode == PlaybackException.ERROR_CODE_UNSPECIFIED) {
                var c: Throwable? = cause
                var depth = 0
                while (c != null && depth < 6) {
                    if (c is NullPointerException || c is IllegalStateException || c is IllegalArgumentException) {
                        return true
                    }
                    val name = c::class.java.simpleName
                    if (name.contains("Decoder", ignoreCase = true) ||
                        name.contains("Codec", ignoreCase = true) ||
                        name.contains("Ffmpeg", ignoreCase = true)
                    ) {
                        return true
                    }
                    c = c.cause
                    depth++
                }
            }
            if (errorCode == PlaybackException.ERROR_CODE_IO_UNSPECIFIED) {
                var c: Throwable? = cause
                var depth = 0
                while (c != null && depth < 6) {
                    val name = c::class.java.simpleName
                    if (c is IllegalStateException ||
                        name.contains("Parser", ignoreCase = true) ||
                        name.contains("Format", ignoreCase = true) ||
                        name.contains("Unsupported", ignoreCase = true)
                    ) {
                        return true
                    }
                    c = c.cause
                    depth++
                }
            }
            return false
        }

        /** 按本地字幕后缀推导 Media3 字幕 MIME 类型。 */
        internal fun guessSubtitleMimeType(path: String): String = when (path.substringAfterLast('.', "").lowercase()) {
            "ass", "ssa" -> MimeTypes.TEXT_SSA
            "vtt" -> MimeTypes.TEXT_VTT
            "sup" -> MimeTypes.APPLICATION_PGS
            "sub" -> MimeTypes.APPLICATION_VOBSUB
            "ttml", "xml" -> MimeTypes.APPLICATION_TTML
            else -> MimeTypes.APPLICATION_SUBRIP
        }

        private fun mapVideoMimeToMpvCodec(mime: String?, codecs: String?): String? = when (mime) {
            MimeTypes.VIDEO_H265 -> "hevc"
            MimeTypes.VIDEO_H264 -> "h264"
            MimeTypes.VIDEO_DOLBY_VISION -> if (codecs.orEmpty().startsWith("av", ignoreCase = true)) "h264" else "hevc"
            MimeTypes.VIDEO_AV1 -> "av1"
            MimeTypes.VIDEO_VP9 -> "vp9"
            MimeTypes.VIDEO_MPEG2 -> "mpeg2video"
            MimeTypes.VIDEO_VC1 -> "vc1"
            else -> mime?.substringAfter('/')
        }

        private fun mapAudioMimeToMpvCodec(mime: String?): String? = when (mime) {
            MimeTypes.AUDIO_TRUEHD -> "truehd"
            MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_E_AC3_JOC -> "eac3"
            MimeTypes.AUDIO_AC3 -> "ac3"
            MimeTypes.AUDIO_DTS -> "dts"
            MimeTypes.AUDIO_DTS_HD -> "dts-hd"
            MimeTypes.AUDIO_DTS_X -> "dts-hd"
            MimeTypes.AUDIO_AAC -> "aac"
            MimeTypes.AUDIO_FLAC -> "flac"
            MimeTypes.AUDIO_OPUS -> "opus"
            MimeTypes.AUDIO_ALAC -> "alac"
            MimeTypes.AUDIO_VORBIS -> "vorbis"
            MimeTypes.AUDIO_MPEG -> "mp3"
            MimeTypes.AUDIO_RAW -> "lpcm"
            else -> mime?.substringAfter('/')
        }

        private fun mapPcmEncodingToFormat(encoding: Int?): String? = when (encoding) {
            C.ENCODING_PCM_16BIT -> "s16"
            C.ENCODING_PCM_24BIT -> "s24"
            C.ENCODING_PCM_32BIT -> "s32"
            C.ENCODING_PCM_FLOAT -> "float"
            else -> null
        }
    }
}

@OptIn(UnstableApi::class)
internal class AuthorizedMediaSessionPlayer(
    delegate: Player,
    private val onPlayRequested: () -> Unit,
    private val onPauseRequested: () -> Unit,
) : ForwardingPlayer(delegate) {
    override fun play() {
        onPlayRequested()
    }

    override fun pause() {
        onPauseRequested()
    }

    override fun setPlayWhenReady(playWhenReady: Boolean) {
        if (playWhenReady) onPlayRequested() else onPauseRequested()
    }
}

/** 强制软解模式下优先返回软件视频解码器，音频仍交由 FFmpeg 稳定解码。 */
@OptIn(UnstableApi::class)
private object SoftwarePreferredMediaCodecSelector : MediaCodecSelector {
    override fun getDecoderInfos(
        mimeType: String,
        requiresSecureDecoder: Boolean,
        requiresTunnelingDecoder: Boolean,
    ): List<MediaCodecInfo> {
        val all = MediaCodecUtil.getDecoderInfos(mimeType, requiresSecureDecoder, requiresTunnelingDecoder)
        if (!MimeTypes.isVideo(mimeType)) return all
        val softwareOnly = all.filter { info ->
            !info.hardwareAccelerated ||
                info.name.startsWith("c2.android.", ignoreCase = true) ||
                info.name.startsWith("OMX.google.", ignoreCase = true)
        }
        return softwareOnly.ifEmpty { all }
    }
}

/**
 * HDMI 直通模式音频选择器：屏蔽厂商 `OMX.MS.DTS`/`OMX.MS.AC3` 等不稳定音频 MediaCodec，
 * 使 `MediaCodecAudioRenderer` 仅在 `AudioSink` 真实支持位流直通时直出，其余音轨无缝回落给 `FfmpegAudioRenderer` 解码 PCM。
 */
@OptIn(UnstableApi::class)
private object HardwareVideoPassthroughAudioCodecSelector : MediaCodecSelector {
    override fun getDecoderInfos(
        mimeType: String,
        requiresSecureDecoder: Boolean,
        requiresTunnelingDecoder: Boolean,
    ): List<MediaCodecInfo> {
        if (MimeTypes.isAudio(mimeType)) return emptyList()
        return MediaCodecUtil.getDecoderInfos(mimeType, requiresSecureDecoder, requiresTunnelingDecoder)
    }
}

/** 强制视频软解 + HDMI 直通组合选择器。 */
@OptIn(UnstableApi::class)
private object SoftwareVideoPassthroughAudioCodecSelector : MediaCodecSelector {
    override fun getDecoderInfos(
        mimeType: String,
        requiresSecureDecoder: Boolean,
        requiresTunnelingDecoder: Boolean,
    ): List<MediaCodecInfo> {
        if (MimeTypes.isAudio(mimeType)) return emptyList()
        return SoftwarePreferredMediaCodecSelector.getDecoderInfos(
            mimeType,
            requiresSecureDecoder,
            requiresTunnelingDecoder,
        )
    }
}

/**
 * 定制 Media3 渲染器工厂：
 * - 视频按用户解码模式支持硬件 MediaCodec 直出或强制软解；
 * - 音频按 `allowHdmiPassthrough` 控制 `DefaultAudioSink` 能力（关闭时限定 PCM，开启时使用设备直通能力），
 *   并将 `FfmpegAudioRenderer` 置于 `MediaCodecAudioRenderer` 之前以稳定覆盖 TrueHD / DTS / DTS-HD MA / AC3 / EAC3。
 */
@OptIn(UnstableApi::class)
private class MoviePilotRenderersFactory(
    context: Context,
    private val forceSoftwareVideo: Boolean = false,
    private val allowHdmiPassthrough: Boolean = false,
) : DefaultRenderersFactory(context) {

    override fun buildAudioSink(
        context: Context,
        enableFloatOutput: Boolean,
        enableAudioTrackPlaybackParams: Boolean,
    ): AudioSink {
        val capabilities = if (allowHdmiPassthrough) {
            AudioCapabilities.getCapabilities(context)
        } else {
            AudioCapabilities.DEFAULT_AUDIO_CAPABILITIES
        }
        return DefaultAudioSink.Builder(context)
            .setAudioCapabilities(capabilities)
            .setEnableFloatOutput(enableFloatOutput)
            .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
            .build()
    }

    override fun buildAudioRenderers(
        context: Context,
        extensionRendererMode: Int,
        mediaCodecSelector: MediaCodecSelector,
        enableDecoderFallback: Boolean,
        audioSink: AudioSink,
        eventHandler: Handler,
        eventListener: AudioRendererEventListener,
        out: ArrayList<Renderer>,
    ) {
        val beforeCount = out.size
        super.buildAudioRenderers(
            context,
            extensionRendererMode,
            mediaCodecSelector,
            enableDecoderFallback,
            audioSink,
            eventHandler,
            eventListener,
            out,
        )
        // 未开启 HDMI 直通时优先走 FfmpegAudioRenderer 解码输出标准 PCM，开启直通时保留硬件直通优先再由 FFmpeg 兜底。
        if (!allowHdmiPassthrough) {
            val ffmpegIdx = (beforeCount until out.size).firstOrNull { idx ->
                out[idx].javaClass.name == "androidx.media3.decoder.ffmpeg.FfmpegAudioRenderer"
            }
            if (ffmpegIdx != null && ffmpegIdx > beforeCount) {
                val renderer = out.removeAt(ffmpegIdx)
                out.add(beforeCount, renderer)
            }
        }
    }

    override fun buildTextRenderers(
        context: Context,
        output: TextOutput,
        outputLooper: Looper,
        extensionRendererMode: Int,
        out: ArrayList<Renderer>,
    ) {
        val decoderFactory = object : SubtitleDecoderFactory {
            override fun supportsFormat(format: Format): Boolean =
                format.sampleMimeType == MimeTypes.APPLICATION_PGS ||
                    SubtitleDecoderFactory.DEFAULT.supportsFormat(format)

            override fun createDecoder(format: Format): SubtitleDecoder =
                if (format.sampleMimeType == MimeTypes.APPLICATION_PGS) {
                    BlurayPgsSubtitleDecoder()
                } else {
                    SubtitleDecoderFactory.DEFAULT.createDecoder(format)
                }
        }
        val textRenderer = TextRenderer(output, outputLooper, decoderFactory)
        // 仅由 TextRenderer 对当前选中的单条字幕实时解码（PGS/ASS/SRT/VTT/TTML），
        // 避免解封装线程为 29 条未选中的蓝光 PGS 字幕并发分配 Bitmap 引发 GC 卡顿，同时完整支持多对象 PGS 与外挂字幕。
        textRenderer.experimentalSetLegacyDecodingEnabled(true)
        out.add(textRenderer)
    }
}
