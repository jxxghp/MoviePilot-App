package com.moviepilot.media.bluray

import com.moviepilot.media.MediaPlaybackRequest
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * 播放器与 App 侧蓝光菜单引擎之间的会话。
 *
 * 菜单背景视频交由现有播放器解码，libbluray 只负责生成 IG/PG 叠加层和菜单事件；
 * 用户在菜单中点播电影时，通过 [buildMovieRequest] 生成新的播放请求并切换播放器。
 */
class BlurayPlaybackSession(
    val engine: BlurayMenuEngine,
    private val movieRequestBuilder: suspend (clipName: String) -> MediaPlaybackRequest?,
) {
    /** 当前正在播放的正片播放列表 id；-1 表示还停留在菜单画面。 */
    @Volatile
    var moviePlaylistId: Int = -1

    /** 把菜单选中的片段转换成播放器请求；失败返回 null。 */
    suspend fun buildMovieRequest(clipName: String, playlistId: Int = -1): MediaPlaybackRequest? {
        val built = runCatching { movieRequestBuilder(clipName) }.getOrNull() ?: return null
        // Emby 章节优先；没有服务端章节时用盘内 MPLS 章节补齐。
        if (built.chapters.isNotEmpty() || playlistId < 0) return built
        val chapters = withContext(Dispatchers.IO) {
            engine.chaptersForPlaylist(playlistId, clipName)
        }
        return if (chapters.isEmpty()) built else built.copy(chapters = chapters)
    }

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

    fun register(id: String, session: BlurayPlaybackSession) {
        if (id.isBlank()) return
        sessions[id] = session
    }

    fun get(id: String?): BlurayPlaybackSession? =
        id?.takeIf { it.isNotBlank() }?.let { sessions[it] }

    /** 幂等关闭：同一会话被菜单页和播放器同时清理时只释放一次。 */
    fun close(id: String?) {
        if (id.isNullOrBlank()) return
        sessions.remove(id)?.close()
    }
}
