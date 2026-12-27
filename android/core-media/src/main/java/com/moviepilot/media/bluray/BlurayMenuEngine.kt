package com.moviepilot.media.bluray

import android.graphics.Bitmap
import com.moviepilot.rustbridge.PlaybackChapterDto
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.yield

/**
 * App 端原生蓝光菜单引擎：
 * - libbluray 通过 [BlurayVfs] 读取原始盘；
 * - HDMV 动态菜单的 IG/PG 叠加层解码成 Bitmap 供 Compose 渲染；
 * - 当菜单切换到正片播放列表时，通过 [selected] 通知外层切到播放器。
 */
class BlurayMenuEngine(
    private val vfs: BlurayVfs,
) : AutoCloseable {
    /** 一个可播放标题（来自 libbluray 的播放列表信息）。 */
    data class Title(
        val index: Int,
        val clipName: String,
        val durationMs: Long,
        val playlistId: Int,
    )

    /** 菜单诊断信息：直接显示在界面上，便于确认 IG 是没解出来还是整帧透明。 */
    data class DebugInfo(
        val disc: String = "",
        val playlist: Int = -1,
        val clip: String = "",
        val igFrames: Int = 0,
        val igWidth: Int = 0,
        val igHeight: Int = 0,
        val igOpaquePermille: Int = -1,
        val igUsable: Boolean = false,
    )

    /** 引擎自有 IO 作用域：不随 Composable 退出而取消，保证原生句柄能安全关闭。 */
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val openLock = Mutex()

    @Volatile
    private var handle: Long = 0L

    @Volatile
    private var opened = false

    @Volatile
    private var closed = false

    /** 菜单首帧 IG 是否已经出现；出现前全速预读，出现后降频。 */
    @Volatile
    private var overlayVisible = false

    /** 首帧 IG 出现时间，之后短暂保持快速读取，等按钮页完整渲染。 */
    @Volatile
    private var overlayVisibleAt = 0L

    /** 最近一次发送 BD 按键的时间，用于按键后短暂加速处理页面切换。 */
    @Volatile
    private var lastInputAt = 0L

    private val pumpStartedAt = System.currentTimeMillis()
    private var pollJob: Job? = null
    /** 从 libbluray 播放列表事件取得的实际菜单背景标题编号。 */
    @Volatile
    internal var menuPlaylistId = -1
        private set

    private val _presentationGraphics = MutableStateFlow<Bitmap?>(null)
    val presentationGraphics: StateFlow<Bitmap?> = _presentationGraphics.asStateFlow()

    private val _interactiveGraphics = MutableStateFlow<Bitmap?>(null)
    val interactiveGraphics: StateFlow<Bitmap?> = _interactiveGraphics.asStateFlow()

    private val _titles = MutableStateFlow<List<Title>>(emptyList())
    val titles: StateFlow<List<Title>> = _titles.asStateFlow()

    /** 顶层菜单的背景视频片段；播放器用它作为菜单画面底图。 */
    private val _menuClip = MutableStateFlow<String?>(null)
    val menuClip: StateFlow<String?> = _menuClip.asStateFlow()

    private val _error = MutableStateFlow<String?>(null)
    val error: StateFlow<String?> = _error.asStateFlow()

    private val _debugInfo = MutableStateFlow(DebugInfo())
    val debugInfo: StateFlow<DebugInfo> = _debugInfo.asStateFlow()

    @Volatile
    private var igFrameCount = 0

    @Volatile
    private var igOpaquePermille = -1

    /** 是否已经拿到过含不透明像素的 IG 画面；未拿到前菜单不能算可用。 */
    private val _igUsable = MutableStateFlow(false)

    /** 正片播放中按下“返回菜单”时由 VM 切回菜单播放列表的通知。 */
    private val _menuReturned = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    val menuReturned = _menuReturned.asSharedFlow()

    /** 顶层菜单浮在正片上时，App 侧直接隐藏/显示（libbluray 没有关闭顶层菜单的按键）。 */
    private val _menuHidden = MutableStateFlow(false)
    val menuHidden = _menuHidden.asStateFlow()

    /** 正片中盘内弹出菜单（POPUP）是否可见；可见时把 IG 层叠在正片画面上。 */
    private val _popupVisible = MutableStateFlow(false)
    val popupVisible = _popupVisible.asStateFlow()

    @Volatile
    private var topMenuOverMovie = false

    @Volatile
    private var inMovieMode = false

    /** 正片是否在播放；正片里的 IG 图层不能当成菜单画面，否则播放控件会被误隐藏。 */
    private val _inMovie = MutableStateFlow(false)
    val inMovie = _inMovie.asStateFlow()

    /** 盘内菜单当前是否可见（BD_EVENT_MENU），返回键用来确认盘内是否已响应。 */
    @Volatile
    var menuVisible: Boolean = false
        private set

    /** 最近一次解出 IG 帧的时间戳，用于判断发键后菜单是否有刷新。 */
    @Volatile
    var lastIgFrameAt: Long = 0L
        private set

    /** 盘内菜单选择的音频流序号（1 基），播放器据此切换 MPV 音轨。 */
    private val _audioStream = MutableSharedFlow<Int>(extraBufferCapacity = 4)
    val audioStream = _audioStream.asSharedFlow()

    /** 盘内菜单的字幕开关与流序号（enabled, 1 基流号；0xfff 表示无）。 */
    private val _subtitleState = MutableSharedFlow<Pair<Boolean, Int>>(extraBufferCapacity = 4)
    val subtitleState = _subtitleState.asSharedFlow()

    @Volatile
    private var pgEnabled = false

    @Volatile
    private var pgStream = 0

    /** 最近一次盘内选择，用于进入正片后把菜单里设定好的音频/字幕重新应用。 */
    @Volatile
    var lastAudioStream: Int? = null

    @Volatile
    var lastSubtitle: Pair<Boolean, Int>? = null

    /** 已应用到播放器的值，避免同一选择重复切换造成音频中断。 */
    @Volatile
    private var appliedAudioStream: Int? = null

    @Volatile
    private var appliedSubtitle: Pair<Boolean, Int>? = null

    /** 当前是否有菜单图层在显示；菜单打开期间盘内的音轨/字幕变化先挂起。 */
    @Volatile
    private var igVisibleNow = false

    /** 是否停留在菜单播放列表（背景菜单）。 */
    @Volatile
    private var inMenuMode = true

    /** 正片播放时暂停 pump，避免持续读取整部电影码流消耗流量。 */
    @Volatile
    private var pumpPaused = false

    /** 标题列表是否已按需枚举，避免开碟时把所有 MPLS 全读一遍。 */
    @Volatile
    private var titlesLoaded = false

    private val _selected = MutableSharedFlow<Title?>(replay = 1, extraBufferCapacity = 4)
    val selected = _selected.asSharedFlow()

    /** 打开原生盘，确保离页时不会释放仍在初始化的句柄。 */
    suspend fun open(): Boolean = withContext(Dispatchers.IO) {
        openLock.withLock { openDisc() }
    }

    /** 在打开锁内创建盘句柄，关闭操作负责统一释放。 */
    private fun openDisc(): Boolean {
        if (closed) return false
        if (!BlurayNative.available) {
            _error.value = "当前设备架构不支持原生蓝光菜单"
            return false
        }
        // 网络存储先并行预取 BDMV 元数据，避免 bd_open 串行读几十个 MPLS/CLPI。
        val prefetchStartedAt = System.currentTimeMillis()
        runCatching { vfs.prefetchSmallFiles("BDMV") }
        runCatching { vfs.prefetchSmallFiles("BDMV/PLAYLIST") }
        runCatching { vfs.prefetchSmallFiles("BDMV/CLIPINF") }
        android.util.Log.i(
            "BlurayMenu",
            "prefetch before open took ${System.currentTimeMillis() - prefetchStartedAt}ms",
        )
        handle = BlurayNative.create(
            vfs,
            BlurayCallback(
                onOverlayFrame = { plane, width, height, pixels ->
                    if (plane == 1) {
                        handleIgFrame(width, height, pixels)
                    } else {
                        _presentationGraphics.value = if (pixels != null && width > 0 && height > 0) {
                            runCatching {
                                Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)
                            }.getOrNull()
                        } else {
                            null
                        }
                    }
                },
                onEngineEvent = ::onNativeEvent,
                onEngineError = { _error.value = it },
            ),
        )
        if (handle == 0L) {
            _error.value = _error.value ?: "无法创建蓝光引擎"
            return false
        }
        if (closed) return false
        val openStartedAt = System.currentTimeMillis()
        opened = BlurayNative.open(handle)
        if (closed) {
            opened = false
            return false
        }
        if (!opened) {
            _error.value = _error.value ?: "无法打开蓝光原盘"
            return false
        }
        android.util.Log.i(
            "BlurayMenu",
            "disc open took ${System.currentTimeMillis() - openStartedAt}ms",
        )
        _debugInfo.value = _debugInfo.value.copy(
            disc = BlurayNative.discSummary(handle).orEmpty(),
        )
        android.util.Log.i("BlurayMenu", "disc summary=${_debugInfo.value.disc}")
        return true
    }

    /**
     * IG 图层帧处理：
     * - 把整帧 alpha 全 0、但 RGB 有内容的画面视为调色板透明度语义相反，自动补 alpha；
     * - 纯空帧只更新诊断，不覆盖已有可用画面，避免菜单闪烁消失；
     * - 只有出现不透明像素后才认为菜单真正可用。
     */
    private fun handleIgFrame(width: Int, height: Int, pixels: IntArray?) {
        igFrameCount++
        if (pixels == null || width <= 0 || height <= 0 || pixels.isEmpty()) {
            // 菜单图层关闭：此时才把菜单里改过的音频/字幕应用到播放器。
            if (igVisibleNow) {
                igVisibleNow = false
                flushPendingAv()
            }
            _interactiveGraphics.value = null
            publishDebug(width, height, igOpaquePermille)
            return
        }

        val normalized = normalizeIgAlpha(pixels)
        if (normalized == null) {
            // 整帧 alpha 异常（调色板未就绪）：直接丢弃这一帧，绝不补成全屏不透明。
            publishDebug(width, height, 0)
            return
        }
        val permille = igOpaquePermilleOf(normalized)
        if (permille <= 0) {
            publishDebug(width, height, permille)
            return
        }

        val bitmap = runCatching {
            Bitmap.createBitmap(normalized, width, height, Bitmap.Config.ARGB_8888)
        }.getOrNull()
        if (bitmap != null) {
            if (!overlayVisible) {
                overlayVisibleAt = System.currentTimeMillis()
            }
            overlayVisible = true
            igVisibleNow = true
            igOpaquePermille = permille
            lastIgFrameAt = System.currentTimeMillis()
            _interactiveGraphics.value = bitmap
            _igUsable.value = true
        }
        publishDebug(width, height, permille)
    }

    /**
     * HDMV 调色板里的 T 是透明度（0 全透明、255 不透明）。
     * 若整帧 RGB 有颜色但 alpha 全 0，说明调色板尚未就绪；
     * 返回 null 让调用方丢弃该帧，而不是把整屏补成不透明（那会把正片画面全盖住）。
     */
    private fun normalizeIgAlpha(pixels: IntArray): IntArray? {
        var maxAlpha = 0
        var colored = false
        var index = 0
        while (index < pixels.size) {
            val pixel = pixels[index]
            if ((pixel ushr 24) != 0) {
                maxAlpha = 255
                break
            }
            if ((pixel and 0xFFFFFF) != 0) colored = true
            index += 37
        }
        if (maxAlpha >= 16 || !colored) return pixels
        return null
    }

    /** 忽略完全透明的图层，同时保留仅含小型焦点标志的菜单。 */
    private fun igOpaquePermilleOf(pixels: IntArray): Int {
        var opaque = 0
        var sampled = 0
        var index = 0
        while (index < pixels.size) {
            if ((pixels[index] ushr 24) != 0) opaque++
            sampled++
            index += 37
        }
        return if (opaque > 0) (opaque * 1000 / sampled).coerceAtLeast(1) else 0
    }

    /** 发布不包含媒体地址或账号的叠层尺寸与状态。 */
    private fun publishDebug(width: Int, height: Int, permille: Int) {
        val current = _debugInfo.value
        _debugInfo.value = current.copy(
            igFrames = igFrameCount,
            igWidth = if (width > 0) width else current.igWidth,
            igHeight = if (height > 0) height else current.igHeight,
            igOpaquePermille = permille,
            igUsable = _igUsable.value,
        )
    }

    /** 打开光盘动态菜单；返回 false 表示该盘没有可用菜单，需要走标题列表。 */
    suspend fun startMenu(): Boolean = withContext(Dispatchers.IO) {
        openLock.withLock { startMenuLocked() }
    }

    /** 读取、遥控按键、重新进入菜单与关闭句柄不能并发访问同一个光盘对象。 */
    private fun startMenuLocked(): Boolean {
        if (!opened) return false
        pumpPaused = false
        val startedAt = System.currentTimeMillis()
        val started = BlurayNative.startMenu(handle)
        android.util.Log.i(
            "BlurayMenu",
            "startMenu took ${System.currentTimeMillis() - startedAt}ms result=$started",
        )
        // BD-J 或无菜单盘直接回退标题列表，不能继续 pump，否则每 6 秒一次失败读取会拖慢标题枚举。
        if (started) {
            startPump()
        } else {
            pollJob?.cancel()
            pollJob = null
        }
        return started
    }

    /** 枚举全部标题；只在动态菜单不可用或用户主动打开标题列表时调用，避免拖慢进菜单。 */
    suspend fun ensureTitlesLoaded() = withContext(Dispatchers.IO) {
        openLock.withLock { loadDiscTitles() }
    }

    /** 锁内读取标题，避免退出时与原生句柄关闭并发。 */
    private fun loadDiscTitles() {
        if (titlesLoaded || !opened) return
        val startedAt = System.currentTimeMillis()
        // MP 本地存储逐个读 MPLS 很慢，先并行预取再枚举。
        runCatching { vfs.prefetchSmallFiles("BDMV/PLAYLIST") }
        val rawPlaylists = runCatching { vfs.rawTitleList() }.getOrNull()
        android.util.Log.i(
            "BlurayMenu",
            "raw playlists=${rawPlaylists?.size ?: 0} " +
                rawPlaylists.orEmpty().sortedByDescending { it.totalDurationSeconds }.take(10)
                    .joinToString { "${it.fileName}:${it.totalDurationSeconds.toInt()}s/${it.longestPlayitem?.clipName}" },
        )
        val rawTitles = rawPlaylists
            ?.mapIndexedNotNull { index, playlist ->
                val item = playlist.longestPlayitem ?: return@mapIndexedNotNull null
                val durationMs = playlist.playitems.sumOf { it.outTicks - it.inTicks } / 45L
                if (durationMs < 60_000L) {
                    null
                } else {
                    Title(
                        index = index,
                        clipName = item.clipName,
                        durationMs = durationMs,
                        // MPLS 文件名即播放列表号，供后续读取盘内章节。
                        playlistId = playlist.fileName.substringBefore('.').toIntOrNull() ?: -1,
                    )
                }
            }
            ?.sortedByDescending { it.durationMs }
            .orEmpty()
        if (rawTitles.isNotEmpty()) {
            _titles.value = rawTitles
            titlesLoaded = true
            android.util.Log.i(
                "BlurayMenu",
                "raw titles=${rawTitles.size} took ${System.currentTimeMillis() - startedAt}ms " +
                    rawTitles.take(10).joinToString { "${it.clipName}=${it.durationMs / 1000}s" },
            )
            return
        }
        loadTitles()
        titlesLoaded = true
        android.util.Log.i(
            "BlurayMenu",
            "load titles took ${System.currentTimeMillis() - startedAt}ms",
        )
    }

    /**
     * 正片播放时暂停读取码流以节省流量：弹出菜单图层已在播放列表切换时预载，
     * 按键产生的盘内事件由 sendKey 直接取回，不需要持续读流；打开顶层菜单前再恢复。
     */
    fun setPumpPaused(paused: Boolean) {
        pumpPaused = paused
    }

    /**
     * 判断是否为 BD-J 菜单盘：
     * 先看 libbluray 的 disc info（bdj_detected / BD-J 标题 / First Play / Top Menu），
     * 再用盘内实际 BDJO 或 JAR 文件兜底。
     */
    suspend fun isBdjDisc(): Boolean = withContext(Dispatchers.IO) {
        openLock.withLock {
            if (!opened || handle == 0L) return@withLock true
            val mask = runCatching { BlurayNative.discBdjMask(handle) }.getOrElse { return@withLock true }
            if ((mask and 0x0F) != 0) return@withLock true
            runCatching { hasBdjFiles(vfs) }.getOrDefault(true)
        }
    }

    /** 等待菜单背景片段解析完成；超时或没有菜单时返回 null。 */
    suspend fun awaitMenuClip(timeoutMs: Long = 8_000L): String? =
        withTimeoutOrNull(timeoutMs) { menuClip.filterNotNull().first() }

    /**
     * 读取播放列表内属于 [clipName] 的章节标记，时间已折算到该 m2ts 片段内。
     * libbluray 在打开光盘时已解析 MPLS，这里只做轻量查询；无章节返回空列表。
     */
    fun chaptersForPlaylist(playlistId: Int, clipName: String): List<PlaybackChapterDto> {
        val current = handle
        if (!opened || current == 0L || playlistId < 0 || clipName.isBlank()) return emptyList()
        val chapters = runCatching {
            BlurayNative.playlistChapters(current, playlistId, clipName).map { (startMs, name) ->
                PlaybackChapterDto(startMs = startMs, title = name)
            }
        }.getOrDefault(emptyList())
        android.util.Log.i(
            "BlurayMenu",
            "chapters playlist=$playlistId clip=$clipName count=${chapters.size} " +
                "first=${chapters.take(3).map { it.startMs }}",
        )
        return chapters
    }

    /** 等待第一帧真正有内容的 IG 菜单画面；超时说明不是可渲染的 HDMV 菜单。 */
    suspend fun awaitMenuGraphics(timeoutMs: Long = 30_000L): Boolean =
        withTimeoutOrNull(timeoutMs) {
            _igUsable.first { it }
            true
        } ?: false

    /** 串行传递盘内遥控键，离开播放后丢弃未执行的输入。 */
    fun sendKey(key: Int) {
        val current = handle
        if (!opened || current == 0L) return
        // 顶层菜单需要重新读菜单播放列表才能解出 IG，先恢复 pump。
        if (key == BlurayKey.ROOT_MENU || key == BlurayKey.POPUP) pumpPaused = false
        lastInputAt = System.currentTimeMillis()
        ioScope.launch {
            openLock.withLock {
                if (opened && handle == current) BlurayNative.sendKey(current, key)
            }
        }
    }

    /**
     * 正片里呼出盘内弹出菜单：
     * 先把 libbluray 的读位置 seek 到播放器当前位置，再发 POPUP。
     * 正片播放期间 pump 是暂停的（由播放器单独解码），不 seek 的话菜单 IG 段永远读不到。
     */
    fun requestPopupMenu(positionMs: Long) {
        val current = handle
        if (!opened || current == 0L) return
        pumpPaused = false
        lastInputAt = System.currentTimeMillis()
        ioScope.launch {
            openLock.withLock {
                if (!opened || handle != current) return@withLock
                val seekTo = positionMs.coerceIn(0L, Long.MAX_VALUE / 90L) * 90L
                BlurayNative.seek(current, seekTo)
                BlurayNative.sendKey(current, BlurayKey.POPUP)
            }
        }
    }

    /** 最近是否在盘内菜单里操作过；用于区分“用户主动改字幕”和自动回放事件。 */
    fun hadUserInputWithin(windowMs: Long = 15_000L): Boolean =
        lastInputAt > 0L && System.currentTimeMillis() - lastInputAt <= windowMs

    /** 转交用户手动选取的盘内标题。 */
    fun playTitle(title: Title) {
        _selected.tryEmit(title)
    }

    /** 原生菜单按需推进事件，关闭时先等待本次读取退出。 */
    private fun startPump() {
        pollJob?.cancel()
        pollJob = ioScope.launch {
            var spin = 0
            var errors = 0
            while (isActive && handle != 0L) {
                if (pumpPaused) {
                    delay(400L)
                    continue
                }
                val read = openLock.withLock {
                    if (!opened || handle == 0L) return@launch
                    BlurayNative.pump(handle)
                }
                // 播放列表切换/网络抖动时 bd_read_ext 可能返回 -1，不能直接停掉 pump，
                // 否则之后按键虽然生效，但 IG 再也不会被解码出来。
                if (read < 0) {
                    errors++
                    if (errors == 1 || errors % 200 == 0) {
                        android.util.Log.w("BlurayMenu", "pump read error=$read, keep alive")
                    }
                    delay(30L)
                    continue
                }
                errors = 0
                val now = System.currentTimeMillis()
                when {
                    // 静止菜单或读到标题末尾时不会再产生传输包，禁止空转与反复读取。
                    read == 0 -> delay(if (now - lastInputAt < INPUT_BOOST_WINDOW_MS) 16L else 80L)
                    // 菜单首帧出现前全速预读，尽快把 IG 菜单从码流里解出来。
                    !overlayVisible && now - pumpStartedAt < MENU_PRELOAD_WINDOW_MS -> {
                        if (++spin % 128 == 0) yield()
                    }
                    // 首帧之后短暂保持快速读取，等待按钮页与高亮状态渲染完整。
                    overlayVisible && now - overlayVisibleAt < MENU_WARMUP_MS -> delay(2L)
                    // 按键后需要读取后续 IG 页面/高亮，保持较高吞吐，否则会明显卡顿。
                    now - lastInputAt < INPUT_BOOST_WINDOW_MS -> delay(2L)
                    // 稳定期也要跟上菜单码率，80ms 会让 IG 更新落后几十秒。
                    else -> delay(16L)
                }
            }
        }
    }

    /** 保留每个原生标题的 MPLS 编号，选片时由独立读取器打开整条列表。 */
    private fun loadTitles() {
        val count = BlurayNative.ensureTitles(handle)
        _titles.value = (0 until count).mapNotNull { index ->
            val clip = BlurayNative.titleClip(handle, index)?.takeIf { it.isNotBlank() }
                ?: return@mapNotNull null
            val duration = BlurayNative.titleDurationMs(handle, index)
            Title(
                index = index,
                clipName = clip,
                durationMs = duration,
                playlistId = BlurayNative.titlePlaylist(handle, index).takeIf { it in 0..99999 } ?: return@mapNotNull null,
            )
        }.filter { it.durationMs >= 60_000L }
            .sortedByDescending { it.durationMs }
    }

    /** 分发当前光盘菜单、音轨与播放列表变化。 */
    private fun onNativeEvent(event: Int, param: Int) {
        when (event) {
            BlurayEvent.AUDIO_STREAM -> {
                android.util.Log.i("BlurayMenu", "BD event audio stream=$param")
                lastAudioStream = param
                flushAvIfIdle()
                return
            }
            BlurayEvent.PG_TEXTST -> {
                android.util.Log.i("BlurayMenu", "BD event PG enabled=$param")
                pgEnabled = param != 0
                lastSubtitle = pgEnabled to pgStream
                flushAvIfIdle()
                return
            }
            BlurayEvent.PG_TEXTST_STREAM -> {
                android.util.Log.i("BlurayMenu", "BD event PG stream=$param")
                pgStream = param
                lastSubtitle = pgEnabled to param
                flushAvIfIdle()
                return
            }
            BlurayEvent.PLAYLIST -> Unit
            BlurayEvent.MENU -> {
                // libbluray 的菜单可见性事件：返回键据此判断盘内是否已响应。
                menuVisible = param != 0
                android.util.Log.i("BlurayMenu", "BD event menu visible=$menuVisible")
                return
            }
            BlurayEvent.POPUP -> {
                // 正片上的弹出菜单：只叠加 IG 层，播放列表与视频保持不变。
                _popupVisible.value = param != 0
                if (param != 0) {
                    _menuHidden.value = false
                } else if (inMovieMode) {
                    // 弹出菜单关闭后停掉 pump，避免继续蹭读整部正片。
                    pumpPaused = true
                }
                android.util.Log.i("BlurayMenu", "BD event popup visible=${param != 0}")
                return
            }
            else -> {
                // 关键诊断：标题结束、停止、Popup 等事件目前不拦截，先记录以便对齐真实蓝光机行为。
                // 25=STILL、26=STILL_TIME、23=DISCONTINUITY、24=SEEK 会高频重复，跳过避免刷屏。
                if (event != BlurayEvent.END_OF_TITLE && event != 23 && event != 24 && event != 25 && event != 26) {
                    android.util.Log.i(
                        "BlurayMenu",
                        "BD event=$event param=$param inMovie=$inMovieMode menu=$menuPlaylistId",
                    )
                }
                return
            }
        }
        android.util.Log.i(
            "BlurayMenu",
            "playlist=$param menu=$menuPlaylistId inMovie=$inMovieMode",
        )
        if (menuPlaylistId < 0) {
            menuPlaylistId = param
            inMenuMode = true
            val clip = BlurayNative.playlistClip(handle, param)?.takeIf { it.isNotBlank() }
            if (clip != null) {
                _menuClip.value = clip
                _debugInfo.value = _debugInfo.value.copy(playlist = param, clip = clip)
            } else {
                _debugInfo.value = _debugInfo.value.copy(playlist = param)
            }
            return
        }
        // 正片中触发“返回菜单”：VM 切回菜单播放列表，由播放器把菜单画面换回来。
        if (inMovieMode && param == menuPlaylistId) {
            inMovieMode = false
            inMenuMode = true
            _inMovie.value = false
            _popupVisible.value = false
            pumpPaused = false
            topMenuOverMovie = true
            _menuHidden.value = false
            // 清掉 replay 缓存里的“已选正片”事件，否则菜单叠加层重新订阅时会立刻又切回正片。
            _selected.tryEmit(null)
            _menuReturned.tryEmit(Unit)
            return
        }
        if (param == menuPlaylistId) return
        val duration = BlurayNative.playlistDurationMs(handle, param)
        // 用户刚按键触发的切换（含特典短片）视为主动选择；没有按键的短片段仍是菜单片头/循环，忽略。
        val userInitiated = hadUserInputWithin(USER_SELECTION_WINDOW_MS)
        if (!userInitiated && duration < MIN_MOVIE_DURATION_MS) {
            android.util.Log.i(
                "BlurayMenu",
                "ignore short playlist=$param duration=${duration}ms userInput=$userInitiated",
            )
            return
        }
        val clip = BlurayNative.playlistClip(handle, param)?.takeIf { it.isNotBlank() } ?: return
        topMenuOverMovie = false
        _menuHidden.value = false
        inMenuMode = false
        inMovieMode = true
        _inMovie.value = true
        // 进入正片时清掉菜单阶段残留的 POPUP 状态，避免第一次按「菜单」误报“已收起”。
        _popupVisible.value = false
        // 正片由播放器自己解码，pump 不需要继续读整部电影的码流。
        pumpPaused = true
        _selected.tryEmit(Title(index = -1, clipName = clip, durationMs = duration, playlistId = param))
    }

    /** 菜单未显示时立即应用盘内选择；菜单打开期间只记录，等关闭菜单再应用。 */
    private fun flushAvIfIdle() {
        if (inMenuMode || igVisibleNow) return
        flushPendingAv()
    }

    /** 把挂起的音频/字幕选择发给播放器，跳过已经应用过的值。 */
    private fun flushPendingAv() {
        val audio = lastAudioStream
        if (audio != null && audio != appliedAudioStream) {
            appliedAudioStream = audio
            _audioStream.tryEmit(audio)
        }
        val subtitle = lastSubtitle
        if (subtitle != null && subtitle != appliedSubtitle) {
            appliedSubtitle = subtitle
            _subtitleState.tryEmit(subtitle)
        }
    }

    /** 播放器取走当前选择后标记为已应用，避免重复切换。 */
    fun markAvApplied() {
        appliedAudioStream = lastAudioStream
        appliedSubtitle = lastSubtitle
    }

    /**
     * 正片里的「菜单」键：菜单浮层由 App 直接隐藏/再显示，返回 true 表示已处理。
     * 盘内弹出菜单（POPUP）仍交给 libbluray。
     *
     * 除了顶层菜单，Popup 菜单同样允许 App 侧隐藏：部分碟片的 Popup 没有绑定返回，
     * 不放开这里会让返回键看起来完全无效。
     */
    fun toggleTopMenuOverlay(): Boolean {
        if (!topMenuOverMovie && !menuVisible && !igVisibleNow) return false
        val hidden = !_menuHidden.value
        _menuHidden.value = hidden
        // 关闭菜单等同于“应用确认”：此时才把菜单里改过的音频/字幕切到播放器。
        if (hidden) flushPendingAv()
        return true
    }

    /** 正片里当前的顶层菜单浮层是否可再次唤出（已呼出过、只是被 App 隐藏）。 */
    fun hasTopMenuOverlay(): Boolean = topMenuOverMovie

    /** 停止菜单读取并等待原生开盘结束，再统一释放盘句柄和文件读取器。 */
    @Synchronized
    override fun close() {
        if (closed) return
        closed = true
        opened = false
        val job = pollJob
        pollJob = null
        ioScope.launch {
            job?.cancelAndJoin()
            openLock.withLock {
                val current = handle
                handle = 0L
                if (current != 0L) runCatching { BlurayNative.close(current) }
                runCatching { vfs.close() }
            }
            ioScope.cancel()
        }
    }

    private companion object {
        /** 菜单里的短片头不计入正片，超过 5 分钟才视为用户选择了电影。 */
        const val MIN_MOVIE_DURATION_MS = 5L * 60L * 1000L

        /** 按键后这段时间内的播放列表切换视为用户主动选择（含特典短片）。 */
        const val USER_SELECTION_WINDOW_MS = 8_000L

        /** 菜单首帧出现前的全速预读窗口，超时后即使没解出 IG 也降频。 */
        const val MENU_PRELOAD_WINDOW_MS = 30_000L

        /** 按键后短暂加速，处理 HDMV 页面切换与按钮动画。 */
        const val INPUT_BOOST_WINDOW_MS = 10_000L

        /** 首帧 IG 出现后的快速渲染窗口。 */
        const val MENU_WARMUP_MS = 3_000L
    }
}
