package com.moviepilot.rustbridge

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** 海报从服务端原始偏移开始按小页加载，触底或未满屏时自动续载。 */
const val MEDIA_SERVER_LIBRARY_PAGE_SIZE = 20

/** 按名称排序的完整列表中，某个字母首次出现的位置。 */
data class MediaServerBrowseIndexEntry(val letter: String, val offset: Int, val itemId: String)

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
            limit = MEDIA_SERVER_LIBRARY_PAGE_SIZE,
            itemType = itemType,
        )

    /** 名称投影使用与海报相同的分库、风格、搜索和观看条件。 */
    internal fun indexParams(refresh: Boolean): List<Pair<String, String>> = buildList {
        add("server" to server)
        add("item_type" to itemType)
        add("sort_order" to "asc")
        libraryId?.takeIf { it.isNotBlank() }?.let { add("library_id" to it) }
        if (genre.isNotBlank()) add("genre" to genre)
        if (year != null) add("year" to year.toString())
        if (playedFilter != "all") add("played_filter" to playedFilter)
        if (keyword.isNotBlank()) add("keyword" to keyword)
        if (refresh) add("refresh" to "true")
    }
}

/** 媒体库当前快照；服务端偏移独立于去重后的海报数量。 */
data class MediaServerBrowseState(
    val items: List<MediaServerBrowseItemDto> = emptyList(),
    val totalCount: Int = 0,
    val nextStartIndex: Int = 0,
    val firstStartIndex: Int = 0,
    val hasMore: Boolean = false,
    val isLoading: Boolean = true,
    val isLoadingMore: Boolean = false,
    val paged: Boolean = false,
)

/** 在页面作用域串行加载媒体库，网格单元回收和加载标记变化均不持有或取消请求。 */
class MediaServerBrowsePager(
    private val boundLocalLibrary: Boolean = false,
    private val fetchPage: suspend (Int) -> MediaServerBrowsePageDto,
) {
    private val mutex = Mutex()
    @Volatile private var pendingPage: Deferred<MediaServerBrowsePageDto>? = null
    private val mutableState = MutableStateFlow(MediaServerBrowseState())
    val state = mutableState.asStateFlow()

    /** 本地库跳转可以中断首屏和补页的网络等待，保留负责监听滚动或刷新的父协程。 */
    private suspend fun fetchWindowPage(start: Int): MediaServerBrowsePageDto? {
        if (!boundLocalLibrary) return fetchPage(start)
        return coroutineScope {
            val request = async(start = CoroutineStart.LAZY) { fetchPage(start) }
            pendingPage = request
            try {
                request.await()
            } catch (cancelled: CancellationException) {
                currentCoroutineContext().ensureActive()
                null
            } finally {
                pendingPage = null
            }
        }
    }

    /** 刷新完整快照；取消或异常退出时仍恢复加载状态。 */
    suspend fun reload(showSpinner: Boolean = true) {
        mutex.withLock {
            mutableState.value = state.value.copy(isLoading = showSpinner, paged = false)
            try {
                val page = fetchWindowPage(0) ?: return@withLock
                currentCoroutineContext().ensureActive()
                applyPage(page, startIndex = 0, append = false)
            } finally {
                mutableState.value = state.value.copy(isLoading = false)
            }
        }
    }

    /** 触底只发出一个续页请求；取消后保留当前偏移，以便再次触底时重试。 */
    suspend fun loadMore(): String? {
        if (!mutex.tryLock()) return null
        try {
            val current = state.value
            if (current.isLoading || !current.hasMore) return null
            mutableState.value = current.copy(isLoadingMore = true)
            val page = fetchWindowPage(current.nextStartIndex) ?: return null
            currentCoroutineContext().ensureActive()
            applyPage(page, startIndex = current.nextStartIndex, append = true)
            return state.value.takeIf { it.paged }?.items?.firstOrNull()?.itemId
        } finally {
            mutableState.value = state.value.copy(isLoadingMore = false)
            mutex.unlock()
        }
    }

    /** 本地库从字母首项开始显示，已加载时保留后续内容和原始游标；远端库仍按整页定位。 */
    suspend fun jumpTo(entry: MediaServerBrowseIndexEntry): Boolean {
        pendingPage?.cancel()
        return mutex.withLock {
            val current = state.value
            if (boundLocalLibrary) {
                val index = entry.offset - current.firstStartIndex
                if (current.items.getOrNull(index)?.itemId == entry.itemId) {
                    mutableState.value = current.copy(items = current.items.drop(index), firstStartIndex = entry.offset)
                    return@withLock true
                }
            } else if (current.items.any { it.itemId == entry.itemId }) {
                return@withLock true
            }
            val start = if (boundLocalLibrary) entry.offset
                else entry.offset / MEDIA_SERVER_LIBRARY_PAGE_SIZE * MEDIA_SERVER_LIBRARY_PAGE_SIZE
            val page = fetchPage(start)
            currentCoroutineContext().ensureActive()
            val position = page.items.indexOfFirst { it.itemId == entry.itemId }
            if (position < 0 || (boundLocalLibrary && position != 0)) return@withLock false
            applyPage(page, startIndex = start, append = false)
            true
        }
    }

    /** 向跳转窗口前面追加一页，保留后续分页游标。 */
    suspend fun loadPrevious(): String? = mutex.withLock {
        val current = state.value
        if (current.isLoading || current.firstStartIndex <= 0) return@withLock null
        val start = (current.firstStartIndex - MEDIA_SERVER_LIBRARY_PAGE_SIZE).coerceAtLeast(0)
        mutableState.value = current.copy(isLoadingMore = true)
        try {
            val page = fetchWindowPage(start) ?: return@withLock null
            currentCoroutineContext().ensureActive()
            if (current.paged) {
                applyPage(page, startIndex = start, append = false)
                state.value.items.firstOrNull()?.itemId
            } else {
                mutableState.value = current.copy(
                    items = (page.items + current.items).distinctBy { it.itemId },
                    firstStartIndex = start,
                )
                current.items.firstOrNull()?.itemId
            }
        } finally {
            mutableState.value = state.value.copy(isLoadingMore = false)
        }
    }

    /** 原地更新已加载列表中的单个卡片状态（如观看或收藏变更），避免整页闪烁。 */
    fun updateItem(itemId: String, transform: (MediaServerBrowseItemDto) -> MediaServerBrowseItemDto) {
        val current = state.value
        val idx = current.items.indexOfFirst { it.itemId == itemId }
        if (idx < 0) return
        val updated = current.items.toMutableList()
        updated[idx] = transform(updated[idx])
        mutableState.value = current.copy(items = updated)
    }

    /** 媒体服务器确认删除后立即从当前列表移除条目并同步扣减总数。 */
    fun removeItem(server: String, itemId: String) {
        val current = state.value
        val filtered = current.items.filterNot {
            it.itemId == itemId && (server.isBlank() || it.server.isBlank() || it.server == server)
        }
        val removed = current.items.size - filtered.size
        if (removed <= 0) return
        mutableState.value = current.copy(
            items = filtered,
            totalCount = (current.totalCount - removed).coerceAtLeast(0),
        )
    }

    /** 合并可见条目但按原始响应推进偏移，重复条目不提前截断后续页面，本地库同样保持连续追加自动续载。 */
    private fun applyPage(page: MediaServerBrowsePageDto, startIndex: Int, append: Boolean) {
        val previous = if (append) state.value.items else emptyList()
        mutableState.value = state.value.copy(
            items = (previous + page.items).distinctBy { it.itemId },
            totalCount = page.totalCount,
            nextStartIndex = page.nextStartIndex.coerceAtLeast(startIndex),
            firstStartIndex = if (append) state.value.firstStartIndex else startIndex,
            paged = false,
            hasMore = page.hasMore && page.nextStartIndex > startIndex,
        )
    }
}
