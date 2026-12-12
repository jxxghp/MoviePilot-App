package com.moviepilot.feature.discover

import com.moviepilot.rustbridge.MediaCardItem
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证生产搜索状态跨页面重建的缓存、取消和销毁边界，不请求网络或设备。 */
class GlobalSearchStateTest {
    private val request = GlobalSearchRequest("galaxy", "media", setOf("themoviedb"), "全部", true)
    private val result = MediaCardItem(mediaId = "121", title = "银河", type = "电影")

    /** 模拟详情离开后重新挂载页面：已完成结果和条件保留，不再次请求同一搜索。 */
    @Test
    fun completedSearchSurvivesRemountWithoutRepeatingRequest() = runBlocking {
        val state = GlobalSearchState("galaxy")
        state.selectedSourcesByKind.value = mapOf("media" to setOf("themoviedb"))
        var reads = 0
        state.search(request) { reads++; listOf(result) }
        val grid = state.posterGridState
        state.search(request.copy(sources = linkedSetOf("themoviedb"))) { reads++; emptyList() }
        assertEquals(1, reads)
        assertEquals("galaxy", state.query.value)
        assertEquals(mapOf("media" to setOf("themoviedb")), state.selectedSourcesByKind.value)
        assertEquals(listOf(result), state.results.value)
        assertSame(grid, state.posterGridState)
        assertFalse(state.isSearching.value)
    }

    /** 修改搜索条件后新结果从顶部展示，不沿用上一次条件的列表位置。 */
    @Test
    fun changedCriteriaStartsWithNewGridState() = runBlocking {
        val state = GlobalSearchState()
        state.search(request) { listOf(result) }
        val oldGrid = state.posterGridState
        state.search(request.copy(query = "other")) { listOf(result.copy(title = "其它")) }
        assertNotSame(oldGrid, state.posterGridState)
        assertEquals(0, state.posterGridState.firstVisibleItemIndex)
    }

    /** 合法的空结果也属于已完成检索，详情返回不能把它当作尚未加载而反复请求。 */
    @Test
    fun completedEmptySearchIsRetained() = runBlocking {
        val state = GlobalSearchState()
        var reads = 0
        repeat(2) { state.search(request) { reads++; emptyList() } }
        assertEquals(1, reads)
        assertTrue(state.results.value.isEmpty())
    }

    /** 离页取消未完成请求后取消 loading，重新挂载可恢复同一请求。 */
    @Test
    fun canceledSearchCanResumeOnRemount() = runBlocking {
        val state = GlobalSearchState("galaxy")
        val entered = CompletableDeferred<Unit>()
        val suspended = CompletableDeferred<Unit>()
        val job = launch {
            state.search(request) { entered.complete(Unit); suspended.await(); listOf(result) }
        }
        entered.await()
        assertTrue(state.isSearching.value)
        job.cancelAndJoin()
        assertFalse(state.isSearching.value)
        state.search(request) { listOf(result) }
        assertEquals(listOf(result), state.results.value)
    }

    /** 新条件的结果先回来后，旧条件即使无视取消继续返回也不能覆盖。 */
    @Test
    fun lateOldSearchCannotReplaceNewResults() = runBlocking {
        val state = GlobalSearchState()
        val releaseOld = CompletableDeferred<Unit>()
        val entered = CompletableDeferred<Unit>()
        val old = launch { state.search(request) { entered.complete(Unit); releaseOld.await(); listOf(result) } }
        entered.await()
        val newResult = result.copy(mediaId = "new", title = "新结果")
        state.search(request.copy(query = "new")) { listOf(newResult) }
        releaseOld.complete(Unit)
        old.join()
        assertEquals(listOf(newResult), state.results.value)
        assertFalse(state.isSearching.value)
    }

    /** 切回已完成条件同样撤销正在途中的其它请求，不能随后被旧搜索覆盖。 */
    @Test
    fun restoringCachedRequestInvalidatesOtherPendingRequest() = runBlocking {
        val state = GlobalSearchState()
        state.search(request) { listOf(result) }
        val release = CompletableDeferred<Unit>()
        val entered = CompletableDeferred<Unit>()
        val other = launch {
            state.search(request.copy(query = "other")) {
                entered.complete(Unit)
                release.await()
                listOf(result.copy(title = "过期结果"))
            }
        }
        entered.await()
        state.search(request) { error("已有结果不应重拉") }
        release.complete(Unit)
        other.join()
        assertEquals(listOf(result), state.results.value)
        assertFalse(state.isSearching.value)
    }

    /** 清空输入立即撤销旧结果资格，晚到回复不能恢复刚清空的搜索。 */
    @Test
    fun clearingInputRejectsLateResultsAndAllowsSameSearchLater() = runBlocking {
        val state = GlobalSearchState()
        val release = CompletableDeferred<Unit>()
        val entered = CompletableDeferred<Unit>()
        val old = launch { state.search(request) { entered.complete(Unit); release.await(); listOf(result) } }
        entered.await()
        state.clearResults()
        release.complete(Unit)
        old.join()
        assertTrue(state.results.value.isEmpty())
        state.search(request) { listOf(result) }
        assertEquals(listOf(result), state.results.value)
    }

    /** 弹出条目或注销后保留的旧对象拒绝晚到数据；相同关键词的新条目从空状态开始。 */
    @Test
    fun closedEntryDropsPrivateStateAndCannotLeakIntoNewEntry() = runBlocking {
        val old = GlobalSearchState("galaxy", "library")
        old.selectedSourcesByKind.value = mapOf("media" to setOf("themoviedb"))
        old.libraryTypeFilter.value = "电视剧"
        val release = CompletableDeferred<Unit>()
        val entered = CompletableDeferred<Unit>()
        val pending = launch { old.search(request) { entered.complete(Unit); release.await(); listOf(result) } }
        entered.await()
        old.close()
        release.complete(Unit)
        pending.join()
        old.search(request) { error("已关闭条目不能发起新请求") }
        assertEquals("", old.query.value)
        assertTrue(old.results.value.isEmpty())
        assertTrue(old.selectedSourcesByKind.value.isEmpty())
        assertEquals("全部", old.libraryTypeFilter.value)
        val next = GlobalSearchState("galaxy", "library")
        assertNotSame(old.posterGridState, next.posterGridState)
        assertTrue(next.results.value.isEmpty())
    }

    /** 同代资料更新保留结果，true→true 的同身份重新认证也必须清空旧条件和结果。 */
    @Test
    fun sessionReplacementClearsPrivateSearchButHydrationKeepsIt() = runBlocking {
        val state = GlobalSearchState("galaxy", "library")
        val first = Any()
        state.bindSession(first) { true }
        state.search(request) { listOf(result) }
        state.bindSession(first) { true }
        assertEquals("galaxy", state.query.value)
        assertEquals(listOf(result), state.results.value)
        state.bindSession(Any()) { true }
        assertEquals("", state.query.value)
        assertEquals("media", state.kind.value)
        assertTrue(state.results.value.isEmpty())
    }

    /** 新会话尚未重新挂载旧页面时，旧网络回复也不能写入被撤销的认证范围。 */
    @Test
    fun sessionRevocationRejectsLateResultBeforeRemount() = runBlocking {
        val state = GlobalSearchState("galaxy")
        var current = true
        state.bindSession(Any()) { current }
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val pending = launch { state.search(request) { entered.complete(Unit); release.await(); listOf(result) } }
        entered.await()
        current = false
        release.complete(Unit)
        pending.join()
        assertTrue(state.results.value.isEmpty())
        assertFalse(state.isSearching.value)
    }

    /** 来源目录也随条目保留，回退无需重拉；取消后可恢复，关闭后旧回复被拒绝。 */
    @Test
    fun sourceDirectorySurvivesRemountAndRejectsClosedUpdates() = runBlocking {
        val state = GlobalSearchState()
        var reads = 0
        repeat(2) { state.loadSources { reads++; emptyList() } }
        assertEquals(1, reads)
        assertFalse(state.isLoadingSources.value)
        val canceled = GlobalSearchState()
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val pending = launch { canceled.loadSources { entered.complete(Unit); release.await(); emptyList() } }
        entered.await()
        pending.cancelAndJoin()
        assertFalse(canceled.isLoadingSources.value)
        canceled.loadSources { reads++; emptyList() }
        assertEquals(2, reads)
        canceled.close()
        canceled.loadSources { error("已关闭条目不能读取来源") }
    }
}
