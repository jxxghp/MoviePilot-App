package com.moviepilot.media.bluray

import com.moviepilot.media.MediaPlaybackRequest
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

/**
 * 播放器与 App 侧蓝光菜单引擎之间的会话。
 *
 * 菜单背景视频交由现有播放器解码，libbluray 只负责生成 IG/PG 叠加层和菜单事件；
 * 用户在菜单中点播电影时，通过 [buildMovieRequest] 生成新的播放请求并切换播放器。
 */
class BlurayPlaybackSession(
    val engine: BlurayMenuEngine,
    private val movieRequestBuilder: suspend (clipName: String, playlistId: Int) -> MediaPlaybackRequest?,
) {
    /** 当前正在播放的正片播放列表 id；-1 表示还停留在菜单画面。 */
    @Volatile
    var moviePlaylistId: Int = -1

    /** 菜单背景仍用单个片段，点播标题时由构建器传递实际 MPLS 编号。 */
    suspend fun buildMovieRequest(clipName: String, playlistId: Int = -1): MediaPlaybackRequest? =
        movieRequestBuilder(clipName, playlistId)

    /** 释放菜单引擎，正片读取器由播放器独立回收。 */
    fun close() {
        engine.close()
    }
}

/**
 * 播放会话注册表：Composable 退出后引擎仍由播放器持有，
 * 由播放器关闭时统一释放，避免菜单页与播放器生命周期错位。
 */
object BlurayPlaybackSessions {
    private val sessions = ConcurrentHashMap<String, BlurayPlaybackSession>()

    /** 记录播放器接管的菜单会话。 */
    fun register(id: String, session: BlurayPlaybackSession) {
        if (id.isBlank()) return
        sessions[id] = session
    }

    /** 查找活动菜单会话。 */
    fun get(id: String?): BlurayPlaybackSession? =
        id?.takeIf { it.isNotBlank() }?.let { sessions[it] }

    /** 幂等关闭：同一会话被菜单页和播放器同时清理时只释放一次。 */
    fun close(id: String?) {
        if (id.isNullOrBlank()) return
        sessions.remove(id)?.close()
    }
}

/**
 * 菜单与正片分开打开同一授权来源，避免菜单回收时关闭播放中的 VFS。
 * 片段请求只提供封面、媒体身份和字幕，读流始终交给完整 MPLS 标题。
 */
internal suspend fun openMenuTitle(
    playlistId: Int?,
    openVfs: () -> BlurayVfs?,
    template: suspend () -> MediaPlaybackRequest,
): MediaPlaybackRequest? {
    var acquired: BlurayMainPlayback? = null
    return try {
        withContext(Dispatchers.IO) {
            acquired = openVfs()?.let { BlurayMainPlayback.open(it, playlistId) }
        }
        val disc = acquired ?: return null
        val request = template().withDiscTitle(disc)
        currentCoroutineContext().ensureActive()
        request.also { acquired = null }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        null
    } finally {
        acquired?.close()
    }
}
