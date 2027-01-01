package com.moviepilot.rustbridge

import android.content.Context
import android.os.Build
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.util.UUID

/**
 * 单次播放会话状态机持有器：封装 `RustCoreBridge.planPlaybackSyncStep`，供视频与后台音频播放器统一驱动。
 */
class PlaybackSyncSessionTracker(
    val playSessionId: String = "",
) {
    private val lock = Any()
    private var state = PlaybackSyncStateDto(playSessionId = playSessionId)

    /** 在锁内推进一次共享状态机，防止播放器事件和后台终态并发修改序号。 */
    fun step(
        trigger: String,
        positionMs: Long,
        durationMs: Long?,
        isPaused: Boolean,
        nowMs: Long = System.currentTimeMillis(),
        audioStreamIndex: Int? = null,
        subtitleStreamIndex: Int? = null,
    ): PlaybackSyncDecisionDto = synchronized(lock) {
        val decision = RustCoreBridge.planPlaybackSyncStep(
            state = state,
            input = PlaybackSyncInputDto(
                trigger = trigger,
                nowMs = nowMs,
                positionMs = positionMs.coerceAtLeast(0L),
                durationMs = durationMs?.takeIf { it > 0L },
                isPaused = isPaused,
                audioStreamIndex = audioStreamIndex,
                subtitleStreamIndex = subtitleStreamIndex,
            ),
        )
        state = decision.nextState
        decision
    }

    /** 判断终态是否已发送，供播放生命周期避免重复停止。 */
    fun isStopped(): Boolean = synchronized(lock) { state.stoppedSent }
}

/**
 * App 级播放进度与实时会话上报器：
 * - 独立 `SupervisorJob` 作用域 + 串行 `Mutex`，退出播放页时绝不取消在途 `stopped` 终态上报；
 * - 自有库保留每个活动会话的最新状态，第三方服务器保留原有停止队列（7 天过期 / 各上限 30 条）；
 * - 每次成功上报终态 `stopped` 后通过 `playbackStoppedEvents` 通知详情页与发现页静默刷新进度。
 */
class PlaybackProgressReporter(
    private val appContext: Context,
) {
    private val prefs by lazy {
        appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        explicitNulls = false
    }
    private val reporterScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val submitMutex = Mutex()
    private val pendingLock = Any()
    private val libraryQueue by lazy { LibraryPlaybackQueue(prefs, json) }
    private val libraryMutex = Mutex()

    private val _playbackStoppedEvents = MutableSharedFlow<Pair<String, String>>(extraBufferCapacity = 16)
    val playbackStoppedEvents: SharedFlow<Pair<String, String>> = _playbackStoppedEvents.asSharedFlow()

    val clientId: String
        get() {
            val existing = runCatching { prefs.getString(KEY_CLIENT_ID, null) }.getOrNull()
            if (!existing.isNullOrBlank()) return existing
            val generated = UUID.randomUUID().toString().lowercase()
            runCatching { prefs.edit().putString(KEY_CLIENT_ID, generated).apply() }
            return generated
        }

    val deviceName: String
        get() {
            val manufacturer = Build.MANUFACTURER.orEmpty().trim()
            val model = Build.MODEL.orEmpty().trim()
            return when {
                model.isBlank() -> "Android"
                manufacturer.isNotBlank() && !model.startsWith(manufacturer, ignoreCase = true) ->
                    "$manufacturer $model"
                else -> model
            }
        }

    val appVersion: String
        get() = runCatching {
            val info = appContext.packageManager.getPackageInfo(appContext.packageName, 0)
            info.versionName?.takeIf { it.isNotBlank() } ?: "2.0.3"
        }.getOrDefault("2.0.3")

    /** 客户端设备上下文请求头：随全部已认证 API 请求附带（含 `/stream-info`），供服务端识别设备身份；清洗非 ASCII 避免 OkHttp 拒绝请求头。 */
    fun clientHeaders(): Map<String, String> = mapOf(
        "X-MP-Client-Id" to sanitizeHeaderValue(clientId, "moviepilot-android"),
        "X-MP-Device-Name" to sanitizeHeaderValue(deviceName, "Android"),
        "X-MP-Platform" to "Android",
        "X-MP-App-Version" to sanitizeHeaderValue(appVersion, "2.0.3"),
    )

    /** 自有库先保存具备会话的进度再提交，第三方服务器仍在停止事件失败后排队。 */
    fun enqueueDecision(
        repository: MoviePilotRepository,
        itemId: String,
        server: String,
        mediaSourceId: String?,
        decision: PlaybackSyncDecisionDto,
        playSessionId: String?,
        durationMs: Long?,
        playMethod: String = "DirectPlay",
        audioStreamIndex: Int? = null,
        subtitleStreamIndex: Int? = null,
    ): Job? {
        if (!decision.shouldReport) return null
        val cleanItem = itemId.trim()
        val cleanServer = server.trim()
        if (
            cleanItem.isEmpty() ||
            cleanServer.isEmpty() ||
            cleanItem.startsWith("file.") ||
            cleanItem.startsWith("file:") ||
            cleanItem.startsWith("local:") ||
            cleanItem.startsWith("external:")
        ) {
            return null
        }
        val auth = repository.session.value as? SessionState.Authenticated ?: return null
        val storageKey = repository.playbackStorageKey(auth) ?: return null
        if (cleanServer == LOCAL_LIBRARY) {
            val entry = LibraryPlaybackProgress(
                cleanItem, playSessionId?.trim() ?: return null,
                mediaSourceId?.trim()?.takeIf { it.isNotBlank() },
                decision.seq, decision.state, decision.positionMs, durationMs?.takeIf { it > 0L },
            )
            if (!libraryQueue.offer(storageKey, entry)) return null
            return reporterScope.launch {
                libraryMutex.withLock { sendLibraryProgress(repository, auth, storageKey, entry) }
            }
        }
        val cid = clientId
        val dev = deviceName
        val ver = appVersion
        val isStop = decision.state == "stopped"
        return reporterScope.launch {
            submitMutex.withLock {
                val ok = repository.reportMediaPlaybackProgress(
                    itemId = cleanItem,
                    server = cleanServer,
                    positionMs = decision.positionMs,
                    durationMs = durationMs ?: 0L,
                    isPaused = decision.isPaused,
                    state = decision.state,
                    mediaSourceId = mediaSourceId?.takeIf { it.isNotBlank() },
                    eventName = decision.eventName,
                    playSessionId = playSessionId?.takeIf { it.isNotBlank() },
                    clientId = cid,
                    deviceName = dev,
                    platform = "Android",
                    appVersion = ver,
                    playMethod = playMethod,
                    playbackTimeMs = decision.playbackTimeMs,
                    audioStreamIndex = audioStreamIndex,
                    subtitleStreamIndex = subtitleStreamIndex,
                    seq = decision.seq,
                    expectedSession = auth,
                )
                if (isStop) {
                    if (ok) {
                        _playbackStoppedEvents.tryEmit(cleanServer to cleanItem)
                    } else {
                        recordPendingStop(
                            PendingPlaybackStopDto(
                                server = cleanServer,
                                itemId = cleanItem,
                                mediaSourceId = mediaSourceId?.takeIf { it.isNotBlank() },
                                positionMs = decision.positionMs,
                                durationMs = durationMs?.takeIf { it > 0L },
                                playSessionId = playSessionId?.takeIf { it.isNotBlank() },
                                playbackTimeMs = decision.playbackTimeMs,
                                seq = decision.seq,
                                updatedAtMs = System.currentTimeMillis(),
                            ), storageKey,
                        )
                    }
                }
            }
        }
    }

    /** 只提交当前账号仍然待发送的版本，客户端停止或断网重发不分配新序号。 */
    private suspend fun sendLibraryProgress(
        repository: MoviePilotRepository,
        auth: SessionState.Authenticated,
        scope: String,
        entry: LibraryPlaybackProgress,
    ): Boolean {
        if (repository.session.value !== auth || entry !in libraryQueue.entries(scope)) return true
        val result = repository.reportLibraryPlayback(entry, auth)
        if (result == LibraryReport.RETRY) return false
        libraryQueue.acknowledge(scope, entry, result == LibraryReport.REJECTED)
        if (result == LibraryReport.RECORDED && entry.state == "stopped" && repository.session.value === auth) {
            _playbackStoppedEvents.tryEmit(LOCAL_LIBRARY to entry.item)
        }
        return true
    }

    /** 登录、网络恢复时按最新事件优先补发，遇临时网络故障结束本轮，避免阻塞播放器。 */
    internal fun flushLibrary(repository: MoviePilotRepository, item: String? = null): Job? {
        val auth = repository.session.value as? SessionState.Authenticated ?: return null
        return reporterScope.launch {
            val scope = repository.playbackStorageKey(auth) ?: return@launch
            migrateLibraryStops(scope)
            val queued = libraryQueue.entries(scope).asReversed().filter { item == null || item == it.item }
            for (entry in queued) {
                if (repository.session.value !== auth) return@launch
                if (!libraryMutex.withLock { sendLibraryProgress(repository, auth, scope, entry) }) break
            }
        }
    }

    /** 请求清单会在 V3 开启新会话，优先给同一条目之前的进度一次有时限的写入机会。 */
    internal suspend fun beforeManifest(repository: MoviePilotRepository, item: String) {
        withTimeoutOrNull(1800L) { flushLibrary(repository, item)?.join() }
    }

    /** 来自新清单或手工已看操作的回执使上一会话失效。 */
    internal fun resetLibrary(scope: String, item: String, session: String?) {
        libraryQueue.reset(scope, item, session)
    }

    /** 将旧版本已按账号隔离的本地停止事件移入新队列，保留第三方服务原有补报逻辑。 */
    private fun migrateLibraryStops(scope: String) = synchronized(pendingLock) {
        if (!prefs.contains(scope)) return@synchronized
        val entries = loadPendingStops(scope)
        val local = entries.filter { it.server == LOCAL_LIBRARY }
        if (local.isEmpty()) return@synchronized
        for (old in local.sortedByDescending { it.updatedAtMs }) {
            if (old.playSessionId == null || old.seq == null || libraryQueue.entries(scope).any { it.item == old.itemId }) continue
            libraryQueue.offer(scope, LibraryPlaybackProgress(
                old.itemId, old.playSessionId, old.mediaSourceId, old.seq, "stopped",
                old.positionMs, old.durationMs, old.updatedAtMs,
            ))
        }
        savePendingStops(entries.filterNot { it.server == LOCAL_LIBRARY }, scope)
    }

    /** 在下次起播时串行补报第三方媒体服务器此前失败的停止记录。 */
    fun flushPendingStops(repository: MoviePilotRepository): Job? {
        val auth = repository.session.value as? SessionState.Authenticated ?: return null
        val storageKey = repository.playbackStorageKey(auth) ?: return null
        val cid = clientId
        val dev = deviceName
        val ver = appVersion
        return reporterScope.launch {
            submitMutex.withLock {
                migrateLibraryStops(storageKey)
                val currentPending = loadPendingStops(storageKey)
                if (currentPending.isEmpty()) return@withLock
                val remaining = mutableListOf<PendingPlaybackStopDto>()
                var flushedLast: Pair<String, String>? = null
                for (entry in currentPending) {
                    val ok = repository.reportMediaPlaybackProgress(
                        itemId = entry.itemId,
                        server = entry.server,
                        positionMs = entry.positionMs,
                        durationMs = entry.durationMs ?: 0L,
                        isPaused = true,
                        state = "stopped",
                        mediaSourceId = entry.mediaSourceId,
                        eventName = null,
                        playSessionId = entry.playSessionId,
                        clientId = cid,
                        deviceName = dev,
                        platform = "Android",
                        appVersion = ver,
                        playMethod = "DirectPlay",
                        playbackTimeMs = entry.playbackTimeMs,
                        audioStreamIndex = null,
                        subtitleStreamIndex = null,
                        seq = entry.seq,
                        expectedSession = auth,
                    )
                    if (ok) {
                        flushedLast = entry.server to entry.itemId
                    } else {
                        remaining += entry
                    }
                }
                savePendingStops(remaining, storageKey)
                flushedLast?.let { _playbackStoppedEvents.tryEmit(it) }
            }
        }
    }

    /** 只读当前实例账号桶，拒绝把旧版无归属记录归给当前登录人。 */
    private fun loadPendingStops(storageKey: String): List<PendingPlaybackStopDto> = synchronized(pendingLock) {
        prefs.edit().remove(KEY_PENDING_STOPS).apply()
        val raw = runCatching { prefs.getString(storageKey, null) }.getOrNull()
            ?: return emptyList()
        val parsed = runCatching { json.decodeFromString<List<PendingPlaybackStopDto>>(raw) }
            .getOrDefault(emptyList())
        RustCoreBridge.normalizePendingPlaybackStops(parsed, System.currentTimeMillis())
    }

    /** 按归属分别持久化，串行补报不会清除其他账号的记录。 */
    private fun savePendingStops(entries: List<PendingPlaybackStopDto>, storageKey: String) = synchronized(pendingLock) {
        val normalized = RustCoreBridge.normalizePendingPlaybackStops(entries, System.currentTimeMillis())
        runCatching {
            if (normalized.isEmpty()) {
                prefs.edit().remove(storageKey).apply()
            } else {
                prefs.edit().putString(storageKey, json.encodeToString(normalized)).apply()
            }
        }
    }

    /** 记录到播放发起时固定的账号桶，失败重试不随当前实例漂移。 */
    private fun recordPendingStop(stop: PendingPlaybackStopDto, storageKey: String) = synchronized(pendingLock) {
        val existing = loadPendingStops(storageKey)
        savePendingStops(existing + stop, storageKey)
    }

    companion object {
        private const val PREFS_NAME = "mp_playback_sync_v1"
        private const val KEY_CLIENT_ID = "client_id"
        private const val KEY_PENDING_STOPS = "pending_stops"

        /** 清洗 HTTP 请求头值：仅保留可见 ASCII 并折叠空白，防止非 ASCII 设备名被 OkHttp 拒绝。 */
        internal fun sanitizeHeaderValue(raw: String, fallback: String): String {
            val out = StringBuilder(raw.length)
            var previousWasSpace = true
            for (ch in raw) {
                val code = ch.code
                if (code in 0x21..0x7E) {
                    out.append(ch)
                    previousWasSpace = false
                } else if (code == 0x20 || code == 0x09) {
                    if (!previousWasSpace) {
                        out.append(' ')
                        previousWasSpace = true
                    }
                }
            }
            val cleaned = out.toString().trim()
            return cleaned.ifEmpty { fallback }
        }
    }
}
