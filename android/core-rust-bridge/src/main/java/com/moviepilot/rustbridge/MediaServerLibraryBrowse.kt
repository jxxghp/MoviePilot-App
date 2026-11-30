package com.moviepilot.rustbridge

import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** 一次媒体库浏览的不可变查询快照，首屏和续页始终携带相同筛选条件。 */
data class MediaServerLibraryQuery(
    val server: String,
    val libraryId: String? = null,
    val libraryType: String = "",
    val sortBy: String = "date_created",
    val genre: String = "",
    val year: Int? = null,
    val playedFilter: String = "all",
    val keyword: String = "",
) {
    /** 普通分库只查询自身内容类型，合集入口显式查询 BoxSet，混合库也不夹带合集。 */
    val itemType: String
        get() = when (libraryType.trim().lowercase()) {
            "movie", "movies", "电影" -> "Movie"
            "tv", "tvshows", "series", "show", "电视剧" -> "Series"
            "music", "audio", "musicalbum", "音乐" -> "MusicAlbum"
            "boxset", "boxsets", "collection", "collections", "合集", "系列" -> "BoxSet"
            else -> "Movie,Series,MusicAlbum"
        }

    /** 使用同一查询快照请求指定服务端原始偏移，避免续页丢失合集或其他筛选条件。 */
    suspend fun fetchPage(repository: MoviePilotRepository, startIndex: Int): MediaServerBrowsePageDto =
        repository.fetchMediaServerBrowse(
            server = server,
            libraryId = libraryId,
            sortBy = sortBy,
            sortOrder = if (sortBy == "name") "asc" else "desc",
            genre = genre,
            year = year,
            playedFilter = playedFilter,
            keyword = keyword,
            startIndex = startIndex,
            limit = 30,
            itemType = itemType,
        )
}

/** 媒体库当前快照；服务端偏移独立于去重后的海报数量。 */
data class MediaServerBrowseState(
    val items: List<MediaServerBrowseItemDto> = emptyList(),
    val totalCount: Int = 0,
    val nextStartIndex: Int = 0,
    val hasMore: Boolean = false,
    val isLoading: Boolean = true,
    val isLoadingMore: Boolean = false,
)

/** 在页面作用域串行加载媒体库，网格单元回收和加载标记变化均不持有或取消请求。 */
class MediaServerBrowsePager(private val fetchPage: suspend (Int) -> MediaServerBrowsePageDto) {
    private val mutex = Mutex()
    private val mutableState = MutableStateFlow(MediaServerBrowseState())
    val state = mutableState.asStateFlow()

    /** 刷新完整快照；取消或异常退出时仍恢复加载状态。 */
    suspend fun reload(showSpinner: Boolean = true) {
        mutex.withLock {
            mutableState.value = state.value.copy(isLoading = showSpinner)
            try {
                val page = fetchPage(0)
                currentCoroutineContext().ensureActive()
                applyPage(page, startIndex = 0, append = false)
            } finally {
                mutableState.value = state.value.copy(isLoading = false)
            }
        }
    }

    /** 触底只发出一个续页请求；取消后保留当前偏移，以便再次触底时重试。 */
    suspend fun loadMore() {
        if (!mutex.tryLock()) return
        try {
            val current = state.value
            if (current.isLoading || !current.hasMore) return
            mutableState.value = current.copy(isLoadingMore = true)
            val page = fetchPage(current.nextStartIndex)
            currentCoroutineContext().ensureActive()
            applyPage(page, startIndex = current.nextStartIndex, append = true)
        } finally {
            mutableState.value = state.value.copy(isLoadingMore = false)
            mutex.unlock()
        }
    }

    /** 合并可见条目但按原始响应推进偏移，重复条目不提前截断后续页面。 */
    private fun applyPage(page: MediaServerBrowsePageDto, startIndex: Int, append: Boolean) {
        val previous = if (append) state.value.items else emptyList()
        mutableState.value = state.value.copy(
            items = (previous + page.items).distinctBy { it.itemId },
            totalCount = page.totalCount,
            nextStartIndex = page.nextStartIndex.coerceAtLeast(startIndex),
            hasMore = page.hasMore && page.nextStartIndex > startIndex,
        )
    }
}
