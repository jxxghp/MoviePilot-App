package com.moviepilot.tv

import android.widget.Toast
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.media3.common.Player
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.QueueTrackSpec
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.media.engine.MpvPlaybackEngine
import com.moviepilot.rustbridge.MediaPlaybackManifestDto
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.MusicAlbumDto
import com.moviepilot.rustbridge.PlaybackSyncSessionTracker
import java.util.concurrent.atomic.AtomicReference

/** 推荐专辑可能同名，只接受歌手与专辑同时匹配的本地条目。 */
internal fun MediaServerBrowseItemDto.matchesTvAlbum(album: MusicAlbumDto): Boolean =
    type.equals("MusicAlbum", true) && title.trim().equals(album.title.trim(), true) &&
        album.artist.isNotBlank() && subtitle.substringBefore(" · ").trim().equals(album.artist.trim(), true)

/** 队列只保存媒体身份，切换时再向后端申请该集或该曲的独立会话；音频曲目自动标记为音频模式。 */
internal fun MediaServerBrowseItemDto.tvQueueItem(defaultServer: String, audio: Boolean = false): MediaPlaybackRequest {
    val source = server.ifBlank { defaultServer }
    val resolvedAudio = audio || isAudioTrack || type.equals("Audio", ignoreCase = true)
    return MediaPlaybackRequest(
        url = "", title = title, subtitle = subtitle, isAudio = resolvedAudio,
        artworkUrl = thumb ?: poster ?: imageUrl ?: backdrop, itemId = itemId, server = source,
        resumePositionMs = resumePositionMs,
        seriesName = seriesName.takeIf { it.isNotBlank() },
        seasonNumber = seasonNumber,
        episodeNumber = episodeNumber,
        episodeDurationMs = durationMs ?: 0L,
        lazySpec = QueueTrackSpec.MediaServerItem(itemId, source),
    )
}

/** 按循环与随机模式计算电视端音频队列的下一曲索引，顺序播完时返回 null。 */
internal fun nextTvAudioTrackIndex(
    queueSize: Int,
    currentIndex: Int,
    repeatMode: Int,
    shuffleEnabled: Boolean,
    random: kotlin.random.Random = kotlin.random.Random.Default,
): Int? {
    if (queueSize <= 0) return null
    val safeIndex = currentIndex.coerceIn(0, queueSize - 1)
    if (repeatMode == Player.REPEAT_MODE_ONE) return safeIndex
    if (queueSize == 1) return if (repeatMode == Player.REPEAT_MODE_ALL) 0 else null
    if (shuffleEnabled) {
        val offset = random.nextInt(queueSize - 1)
        return if (offset >= safeIndex) offset + 1 else offset
    }
    val next = safeIndex + 1
    return when {
        next < queueSize -> next
        repeatMode == Player.REPEAT_MODE_ALL -> 0
        else -> null
    }
}

/** 首播和切集共用清单映射，保留队列位置、手动起点与用户已选的音轨字幕偏好。 */
internal fun MediaPlaybackRequest.withTvManifest(
    manifest: MediaPlaybackManifestDto, instance: String, allowSelfSigned: Boolean,
): MediaPlaybackRequest? {
    if (manifest.contentUrl.isBlank() || (isAudio && !manifest.mediaType.equals("audio", true))) return null
    return copy(
        url = manifest.contentUrl, title = manifest.title.ifBlank { title },
        subtitle = if (isAudio) subtitle else manifest.seriesName ?: subtitle,
        headers = manifest.headers, sameOriginHeaders = manifest.sameOriginHeaders,
        streamHeaders = manifest.streamHeaders, proxyFallbackUrl = manifest.proxyFallbackUrl,
        activeRouteKind = manifest.activeRouteKind, fallbackRoutes = manifest.fallbackRoutes,
        originUrl = manifest.originUrl.ifBlank { instance }, allowSelfSignedTls = allowSelfSigned,
        itemId = manifest.itemId.ifBlank { itemId }, server = manifest.server.ifBlank { server },
        serverType = manifest.serverType, mediaSourceId = manifest.mediaSourceId ?: mediaSourceId,
        playSessionId = manifest.playSessionId, playbackLease = manifest.playbackLease, progressSyncMode = manifest.progressSyncMode,
        resumePositionMs = initialPositionMsOverride ?: manifest.resumePositionMs,
        subtitles = manifest.subtitles.mapIndexed { index, sub ->
            SubtitleTrackItem(sub.subtitleId.ifBlank { index.toString() },
                sub.title.ifBlank { sub.language.ifBlank { "字幕 ${index + 1}" } }, sub.language, sub.url)
        },
        chapters = manifest.chapters,
        seriesName = manifest.seriesName?.takeIf { it.isNotBlank() } ?: seriesName,
        seasonNumber = manifest.seasonNumber ?: seasonNumber,
        episodeNumber = manifest.episodeNumber ?: episodeNumber,
        year = manifest.year, tmdbId = manifest.tmdbId, fileName = manifest.fileName, fileSize = manifest.fileSize,
        isoHint = com.moviepilot.media.bluray.isIsoTarget(manifest.strmUrl),
        probeDisc = manifest.strmUrl != null,
        danmakuEnabled = manifest.danmakuEnabled,
        lazySpec = null,
    )
}

/** 音频浮层只负责控制，TV 在浮层生命周期内持有播放器，退出即释放。 */
@Composable
internal fun rememberTvAudioPlayer(
    request: MediaPlaybackRequest, repository: MoviePilotRepository, onStopped: () -> Unit, onEnded: () -> Unit,
): Player? {
    val context = LocalContext.current
    val latestEnded by rememberUpdatedState(onEnded)
    var player by remember(request.url, request.playSessionId) { mutableStateOf<Player?>(null) }
    DisposableEffect(request.url, request.playSessionId) {
        val tracker = PlaybackSyncSessionTracker(request.playSessionId.orEmpty())
        val routes = ArrayDeque(request.fallbackRoutes)
        var engine: MpvPlaybackEngine? = null
        var started = false
        var playing = false
        var lastTick = 0L

        /** 复用移动端会话序号与节流策略，不在引擎尚未就绪时写入零断点。 */
        fun sync(trigger: String, position: Long, duration: Long, paused: Boolean) {
            if (request.itemId.isBlank() || request.server.isBlank() || tracker.isStopped()) return
            val decision = tracker.step(trigger, position, duration.takeIf { it > 0 }, paused)
            if (decision.shouldReport) repository.playbackProgressReporter.enqueueDecision(
                repository = repository, itemId = request.itemId, server = request.server,
                mediaSourceId = request.mediaSourceId.ifBlank { null }, decision = decision,
                playSessionId = request.playSessionId, durationMs = duration.takeIf { it > 0 },
            )
        }
        val active = MpvPlaybackEngine(
            context, request, PlaybackPreferencesStore(context), request.resumePositionMs,
            AtomicReference(request.url to request.streamHeaders),
            onLeaseEnded = { reason ->
                Toast.makeText(context, reason ?: "播放授权已结束", Toast.LENGTH_LONG).show()
                onStopped()
            },
            onStateSnapshot = { running, pos, dur ->
                if (engine != null && (started || running && pos > 0)) {
                    val now = android.os.SystemClock.elapsedRealtime()
                    val trigger = when {
                        !started -> "start"
                        running != playing -> if (running) "resume" else "pause"
                        running && now - lastTick >= 1200 -> "tick"
                        else -> null
                    }
                    started = true
                    playing = running
                    if (trigger != null) {
                        lastTick = now
                        sync(trigger, pos, dur, !running)
                    }
                }
            },
            onVideoSizeChanged = { _, _ -> }, onTracksUpdated = { _, _ -> },
            onEnded = {
                engine?.let { current ->
                    sync("finish", current.durationMs, current.durationMs, true)
                    latestEnded()
                }
            },
            onError = {
                engine?.let { current ->
                    val next = routes.removeFirstOrNull()
                    if (next != null) current.reloadWithRoute(next.url, next.headers)
                    else Toast.makeText(context, "音频加载失败，请重新选曲或重试", Toast.LENGTH_LONG).show()
                }
            },
        )
        engine = active
        player = active.sessionPlayer
        onDispose {
            engine = null
            if (started) sync("stop", active.positionMs, active.durationMs, true)
            active.release()
        }
    }
    return player
}
