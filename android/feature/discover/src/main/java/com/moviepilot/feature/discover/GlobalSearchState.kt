package com.moviepilot.feature.discover

import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaSearchSourceDto
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

/** 一次搜索结果对应的完整条件；来源采用集合比较，避免顺序变化造成重复检索。 */
data class GlobalSearchRequest(
    val query: String,
    val kind: String,
    val sources: Set<String>,
    val libraryTypeFilter: String,
    val musicEnabled: Boolean,
)

/** 路由条目持有的内存搜索上下文；进入详情时保留，弹出搜索或清理会话时销毁，不写入 Bundle。 */
class GlobalSearchState(initialQuery: String = "", initialKind: String = "media") {
    val query = mutableStateOf(initialQuery)
    val kind = mutableStateOf(initialKind)
    val results = mutableStateOf<List<MediaCardItem>>(emptyList())
    val isSearching = mutableStateOf(false)
    val searchError = mutableStateOf<String?>(null)
    val currentPage = mutableStateOf(1)
    val hasMore = mutableStateOf(false)
    val isLoadingMore = mutableStateOf(false)
    val mediaSources = mutableStateOf<List<MediaSearchSourceDto>>(emptyList())
    val isLoadingSources = mutableStateOf(false)
    val selectedSourcesByKind = mutableStateOf<Map<String, Set<String>>>(emptyMap())
    val libraryTypeFilter = mutableStateOf("全部")
    var posterGridState by mutableStateOf(LazyGridState())
        private set
    var musicGridState by mutableStateOf(LazyGridState())
        private set
    var personGridState by mutableStateOf(LazyGridState())
        private set
    private var loadedRequest: GlobalSearchRequest? = null
    private var requestRevision = 0L
    private var sourceRevision = 0L
    private var sourcesLoaded = false
    private var closed = false
    private var sessionOwner: Any? = null
    private var isCurrentSession: () -> Boolean = { true }

    /** 首次绑定保留深链初值；同账号重新认证或切实例则清空私有内容，不沿用旧搜索条件。 */
    fun bindSession(owner: Any, isCurrent: () -> Boolean) {
        if (sessionOwner != null && sessionOwner !== owner) {
            clearResults()
            sourceRevision++
            query.value = ""
            kind.value = "media"
            mediaSources.value = emptyList()
            isLoadingSources.value = false
            sourcesLoaded = false
            selectedSourcesByKind.value = emptyMap()
            libraryTypeFilter.value = "全部"
            posterGridState = LazyGridState()
            musicGridState = LazyGridState()
            personGridState = LazyGridState()
        }
        sessionOwner = owner
        isCurrentSession = isCurrent
    }

    /** 已完成的同条件搜索直接复用；取消或换条件使旧请求失效，重新进入时允许恢复未完成请求。 */
    suspend fun search(request: GlobalSearchRequest, load: suspend () -> List<MediaCardItem>) {
        if (closed || !isCurrentSession()) return
        val owner = sessionOwner
        val revision = ++requestRevision
        if (loadedRequest == request) {
            isSearching.value = false
            return
        }
        isSearching.value = true
        searchError.value = null
        isLoadingMore.value = false
        // 新条件从列表顶部展示；同条件重挂载直接复用已完成结果和其原滚动位置。
        posterGridState = LazyGridState()
        musicGridState = LazyGridState()
        personGridState = LazyGridState()
        try {
            val loaded = load()
            currentCoroutineContext().ensureActive()
            if (closed || requestRevision != revision || sessionOwner !== owner || !isCurrentSession()) return
            results.value = loaded
            currentPage.value = 1
            hasMore.value = request.kind != "library" && loaded.size >= 20
            loadedRequest = request
        } finally {
            if (requestRevision == revision) isSearching.value = false
        }
    }

    /** 区分网络失败与合法空结果的搜索入口，支持显式重试与分页初始化。 */
    suspend fun searchResult(
        request: GlobalSearchRequest,
        force: Boolean = false,
        load: suspend () -> Result<List<MediaCardItem>>,
    ) {
        if (closed || !isCurrentSession()) return
        val owner = sessionOwner
        val revision = ++requestRevision
        if (!force && loadedRequest == request && searchError.value == null) {
            isSearching.value = false
            return
        }
        isSearching.value = true
        searchError.value = null
        isLoadingMore.value = false
        currentPage.value = 1
        hasMore.value = false
        posterGridState = LazyGridState()
        musicGridState = LazyGridState()
        personGridState = LazyGridState()
        try {
            val res = load()
            currentCoroutineContext().ensureActive()
            if (closed || requestRevision != revision || sessionOwner !== owner || !isCurrentSession()) return
            res.fold(
                onSuccess = { loaded ->
                    val deduped = deduplicateCards(loaded)
                    results.value = deduped
                    searchError.value = null
                    currentPage.value = 1
                    hasMore.value = request.kind != "library" && loaded.size >= 20
                    loadedRequest = request
                },
                onFailure = { err ->
                    results.value = emptyList()
                    searchError.value = err.message?.takeIf { it.isNotBlank() } ?: "搜索失败，请检查网络连接后重试"
                    hasMore.value = false
                    loadedRequest = null
                },
            )
        } finally {
            if (requestRevision == revision) isSearching.value = false
        }
    }

    /** 触底加载下一页并按 `resolvedId` 去重合并，避免并发重复追加或跨条件串页。 */
    suspend fun loadNextPage(
        request: GlobalSearchRequest,
        loadPage: suspend (Int) -> Result<List<MediaCardItem>>,
    ) {
        if (closed || !isCurrentSession()) return
        if (isSearching.value || isLoadingMore.value || !hasMore.value) return
        if (loadedRequest != request) return
        val owner = sessionOwner
        val revision = requestRevision
        val nextPage = currentPage.value + 1
        isLoadingMore.value = true
        try {
            val res = loadPage(nextPage)
            currentCoroutineContext().ensureActive()
            if (closed || requestRevision != revision || sessionOwner !== owner || !isCurrentSession()) return
            res.onSuccess { pageItems ->
                val seen = results.value.map { "${it.source}:${it.resolvedId}" }.toHashSet()
                val fresh = pageItems.filter { seen.add("${it.source}:${it.resolvedId}") }
                if (fresh.isNotEmpty()) {
                    results.value = results.value + fresh
                    currentPage.value = nextPage
                    hasMore.value = pageItems.size >= 20
                } else {
                    hasMore.value = false
                }
            }
        } finally {
            if (requestRevision == revision) isLoadingMore.value = false
        }
    }

    /** 合并多来源翻页结果，保留首次出现的顺序。 */
    private fun deduplicateCards(items: List<MediaCardItem>): List<MediaCardItem> {
        val seen = HashSet<String>(items.size)
        return items.filter { seen.add("${it.source}:${it.resolvedId}") }
    }

    /** 来源目录随同搜索条目保留；离页取消后的重入继续加载，迟到结果不得回填已销毁的条目。 */
    suspend fun loadSources(load: suspend () -> List<MediaSearchSourceDto>) {
        if (closed || sourcesLoaded || !isCurrentSession()) return
        val owner = sessionOwner
        val revision = ++sourceRevision
        isLoadingSources.value = true
        try {
            val loaded = load()
            currentCoroutineContext().ensureActive()
            if (closed || sourceRevision != revision || sessionOwner !== owner || !isCurrentSession()) return
            mediaSources.value = loaded
            sourcesLoaded = true
        } finally {
            if (sourceRevision == revision) isLoadingSources.value = false
        }
    }

    /** 清空输入或关闭不允许的搜索类型时，撤销缓存资格和旧请求，避免旧结果再次出现。 */
    fun clearResults() {
        requestRevision++
        loadedRequest = null
        results.value = emptyList()
        searchError.value = null
        currentPage.value = 1
        hasMore.value = false
        isLoadingMore.value = false
        isSearching.value = false
    }

    /** 搜索路由最终弹出、清栈或注销时立即丢弃全部私有状态，并拒绝仍在返回的异步结果。 */
    fun close() {
        closed = true
        clearResults()
        sourceRevision++
        query.value = ""
        kind.value = "media"
        mediaSources.value = emptyList()
        isLoadingSources.value = false
        sourcesLoaded = false
        selectedSourcesByKind.value = emptyMap()
        libraryTypeFilter.value = "全部"
    }
}
