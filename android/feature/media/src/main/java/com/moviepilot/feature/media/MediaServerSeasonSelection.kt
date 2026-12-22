package com.moviepilot.feature.media

import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit

/** 详情页选中的季及其分集快照，供列表、续播按钮和播前媒体源共用。 */
internal data class MediaServerSeasonSelection(
    val season: MediaServerBrowseItemDto,
    val episodes: List<MediaServerBrowseItemDto>,
)

/**
 * 按整剧播放进度选择初始季：跨季优先续播，其次首个未看集，全部看完回到首季。
 * 常规季按季号排序，只有特别篇时才以特别篇作为默认入口；分集查询最多同时执行四个。
 */
internal suspend fun loadMediaServerSeasonSelection(
    seasons: List<MediaServerBrowseItemDto>,
    loadEpisodes: suspend (MediaServerBrowseItemDto) -> List<MediaServerBrowseItemDto>,
): MediaServerSeasonSelection? = coroutineScope {
    val candidates = seasons.filter { (it.seasonNumber ?: 1) > 0 }
        .ifEmpty { seasons }
        .sortedBy { it.seasonNumber ?: 1 }
    val permits = Semaphore(4)
    val loaded = candidates.map { season ->
        async {
            permits.withPermit {
                MediaServerSeasonSelection(season, loadEpisodes(season))
            }
        }
    }.awaitAll()
    val allEpisodes = loaded.flatMap { it.episodes }
    val nextEpisode = MoviePilotRepository.smartNextPlayableEpisodeIndex(allEpisodes)
        ?.let { allEpisodes[it] }
    loaded.firstOrNull { nextEpisode != null && nextEpisode in it.episodes } ?: loaded.firstOrNull()
}
