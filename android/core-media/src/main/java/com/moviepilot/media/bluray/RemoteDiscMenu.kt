package com.moviepilot.media.bluray

import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.rustbridge.MoviePilotRepository
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.OkHttpClient

/** 复用已选镜像的同源鉴权连接。菜单导航、背景和各标题独占各自的 UDF 句柄。 */
internal class RemoteDiscSource(
    private val client: OkHttpClient,
    private val route: String,
    private val size: Long,
) {
    /** 打开同一张盘，拒绝错误的区间响应或切换了镜像长度的存储。 */
    private fun openVfs(reader: HttpIsoReader): IsoBlurayVfs? {
        if (!reader.probe() || reader.sizeBytes != size) {
            reader.close()
            return null
        }
        return IsoBlurayVfs.open(reader)
    }

    /** 打开完整菜单背景标题或点播的完整 MPLS，超时后取消尚未移交的光盘。 */
    private suspend fun openTitle(
        playlist: Int,
        base: MediaPlaybackRequest,
        deadline: Long,
    ): MediaPlaybackRequest? {
        if (playlist !in 0..99999 || deadline <= System.nanoTime()) return null
        val reader = HttpIsoReader(client, route).apply { openingDeadlineNs = deadline }
        val result = openMenuTitle(playlist, { openVfs(reader) }) { base } ?: return null
        if (deadline <= System.nanoTime()) {
            result.blurayMainPlayback?.close()
            return null
        }
        reader.openingDeadlineNs = null
        return result
    }

    /**
     * 用户主动进入菜单后才启动 HDMV。只有真实 IG 图层和可播放背景均已就绪才交接，
     * 无菜单、BD-J、超时或切换账号时由原来的正片继续播放。
     */
    suspend fun openMenu(
        request: MediaPlaybackRequest,
        repository: MoviePilotRepository?,
        timeoutMs: Long = 12_000L,
    ): MediaPlaybackRequest? {
        val owner = repository?.session?.value
        val base = request.copy(url = "", blurayMainPlayback = null, discPlaylist = null, lazySpec = null)
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        val reader = HttpIsoReader(client, route).apply { openingDeadlineNs = deadline }
        var acquired: BlurayMenuEngine? = null
        var background: MediaPlaybackRequest? = null
        try {
            val ready = withTimeoutOrNull(timeoutMs) {
                withContext(Dispatchers.IO) {
                    val disc = openVfs(reader) ?: return@withContext false
                    val engine = BlurayMenuEngine(disc).also { acquired = it }
                    engine.open() && !engine.isBdjDisc() && engine.startMenu() &&
                        engine.awaitMenuClip() != null && engine.awaitMenuGraphics(timeoutMs)
                }
            }
            val engine = acquired ?: return null
            if (ready != true || engine.interactiveGraphics.value == null) return null
            reader.openingDeadlineNs = null
            val menu = openTitle(engine.menuPlaylistId, base, deadline)?.asMenuBackground() ?: return null
            background = menu
            currentCoroutineContext().ensureActive()
            if (request.isSessionBound && owner !== repository?.session?.value) return null
            val sessionId = UUID.randomUUID().toString()
            val session = BlurayPlaybackSession(engine) { _, playlist ->
                val nextDeadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
                if (request.isSessionBound && owner !== repository?.session?.value) null
                else if (playlist < 0) openTitle(engine.menuPlaylistId, base, nextDeadline)?.asMenuBackground()
                else {
                    val next = openTitle(playlist, base, nextDeadline)
                    next?.refreshMovieSession(repository, owner)
                }
            }
            BlurayPlaybackSessions.register(sessionId, session)
            acquired = null
            background = null
            return menu.copy(blurayMenuSessionId = sessionId)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            return null
        } finally {
            background?.blurayMainPlayback?.close()
            acquired?.close()
        }
    }
}

/** 菜单背景不继承正片的断点、字幕、队列、章节或上报会话。 */
internal fun MediaPlaybackRequest.asMenuBackground(): MediaPlaybackRequest = copy(
    blurayMenuMode = true, blurayMainFeature = false, itemId = "", mediaSourceId = "", server = "",
    playSessionId = null, queue = emptyList(), queueIndex = 0, chapters = emptyList(),
    resumePositionMs = 0L, initialPositionMsOverride = 0L, danmakuEnabled = false,
    subtitles = emptyList(), disableSubtitles = true, preferredAudioIndex = null,
    preferredSubtitleId = null, audioTrackLabels = emptyList(), subtitleTrackLabels = emptyList(),
)

/** 进入菜单时旧的正片会话已经结束，重新点播主片需要为同一版本取得新的上报会话。 */
private suspend fun MediaPlaybackRequest.refreshMovieSession(
    repository: MoviePilotRepository?,
    owner: Any?,
): MediaPlaybackRequest? {
    var delivered = false
    try {
        if (isSessionBound && owner !== repository?.session?.value) return null
        val next = if (blurayMainFeature && isSessionBound && repository != null && server.isNotBlank() && itemId.isNotBlank()) {
            val manifest = withTimeoutOrNull(5_000) {
                repository.fetchVideoStreamInfo(itemId, server, mediaSourceId.ifBlank { null })
            } ?: return null
            if (owner !== repository.session.value || manifest.itemId != itemId ||
                (mediaSourceId.isNotBlank() && manifest.mediaSourceId != mediaSourceId)) return null
            copy(playSessionId = manifest.playSessionId, playbackLease = manifest.playbackLease, resumePositionMs = manifest.resumePositionMs,
                initialPositionMsOverride = null, preferDiscSubtitle = true)
        } else this
        currentCoroutineContext().ensureActive()
        delivered = true
        return next
    } finally {
        if (!delivered) blurayMainPlayback?.close()
    }
}
