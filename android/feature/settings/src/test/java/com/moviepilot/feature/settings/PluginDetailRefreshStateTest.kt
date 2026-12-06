package com.moviepilot.feature.settings

import org.junit.Assert.*
import org.junit.Test

/** 插件详情刷新水位的纯 JVM 回归，覆盖独立读取、草稿保护及迟到响应隔离。 */
class PluginDetailRefreshStateTest {
    /** 完成首轮读取，便于从已经展示的页面和表单开始下一轮刷新。 */
    private fun loadedState(): PluginDetailRefreshState {
        val initial = PluginDetailRefreshState()
        return initial.completePage(checkNotNull(initial.pageTicket))
            .completeForm(checkNotNull(initial.formTicket), received = true)
    }

    /** 初次进入详情时页面和表单各有一个读取票据，尚未发布任何文档身份。 */
    @Test fun initialStateRequestsBothDocuments() {
        val state = PluginDetailRefreshState()
        assertEquals(1L, state.revision)
        assertEquals(0L, state.pageAttempted)
        assertEquals(0L, state.formAttempted)
        assertEquals(0L, state.editRevision)
        assertEquals(0L, state.formDocumentVersion)
        assertEquals(1L, checkNotNull(state.pageTicket))
        assertEquals(PluginFormRefreshTicket(1L, 0L), state.formTicket)
        assertFalse(state.formDirty)
        assertFalse(state.formSaving)
    }

    /** 页面先返回只消耗页面水位，不能吞掉独立的表单读取。 */
    @Test fun completingPageDoesNotConsumeFormTicket() {
        val initial = PluginDetailRefreshState()
        val formTicket = checkNotNull(initial.formTicket)
        val completed = initial.completePage(checkNotNull(initial.pageTicket))
        assertNull(completed.pageTicket)
        assertEquals(formTicket, completed.formTicket)
        assertEquals(0L, completed.formAttempted)
        assertTrue(completed.acceptsForm(formTicket))
    }

    /** 表单先返回只推进表单身份，页面请求仍可独立完成。 */
    @Test fun completingFormDoesNotConsumePageTicket() {
        val initial = PluginDetailRefreshState()
        val pageTicket = checkNotNull(initial.pageTicket)
        val completed = initial.completeForm(checkNotNull(initial.formTicket), received = true)
        assertNull(completed.formTicket)
        assertEquals(pageTicket, checkNotNull(completed.pageTicket))
        assertEquals(0L, completed.pageAttempted)
        assertEquals(1L, completed.formDocumentVersion)
        assertTrue(completed.acceptsPage(pageTicket))
    }

    /** 连续成功变更触发的刷新合并到最新代次，而不是排队回放每个旧请求。 */
    @Test fun multipleRefreshRequestsCoalesceIntoNewestGeneration() {
        val loaded = loadedState()
        val requested = loaded.request().request().request()
        assertEquals(loaded.revision + 3L, requested.revision)
        assertEquals(requested.revision, checkNotNull(requested.pageTicket))
        assertEquals(PluginFormRefreshTicket(requested.revision, loaded.editRevision), requested.formTicket)
        assertEquals(loaded.pageAttempted, requested.pageAttempted)
        assertEquals(loaded.formAttempted, requested.formAttempted)
        val completed = requested.completePage(checkNotNull(requested.pageTicket))
            .completeForm(checkNotNull(requested.formTicket), received = true)
        assertNull(completed.pageTicket)
        assertNull(completed.formTicket)
        assertEquals(loaded.formDocumentVersion + 1L, completed.formDocumentVersion)
    }

    /** 脏草稿只延期表单，页面照常刷新；恢复干净后仍读取最后一个待处理代次。 */
    @Test fun dirtyDraftDefersFormWithoutLosingPendingRefresh() {
        val loaded = loadedState()
        var state = loaded.dirtyChanged(true).request().request()
        assertNull(state.formTicket)
        state = state.completePage(checkNotNull(state.pageTicket))
        assertNull(state.pageTicket)
        assertEquals(loaded.formAttempted, state.formAttempted)
        assertEquals(loaded.formDocumentVersion, state.formDocumentVersion)
        state = state.dirtyChanged(false)
        val ticket = checkNotNull(state.formTicket)
        assertEquals(state.revision, ticket.revision)
        assertEquals(state.editRevision, ticket.editRevision)
        state = state.completeForm(ticket, received = true)
        assertNull(state.formTicket)
        assertEquals(loaded.formDocumentVersion + 1L, state.formDocumentVersion)
    }

    /** 保存期间即使草稿为干净也不得读取表单，保存结束后不能丢失刷新意图。 */
    @Test fun savingDefersFormWithoutBlockingPageOrDroppingPendingGeneration() {
        val loaded = loadedState()
        var state = loaded.savingChanged(true).request().request()
        assertFalse(state.formDirty)
        assertNull(state.formTicket)
        state = state.completePage(checkNotNull(state.pageTicket))
        assertNull(state.pageTicket)
        assertEquals(loaded.formAttempted, state.formAttempted)
        state = state.savingChanged(false)
        assertEquals(PluginFormRefreshTicket(state.revision, state.editRevision), state.formTicket)
        state = state.completeForm(checkNotNull(state.formTicket), received = true)
        assertNull(state.formTicket)
    }

    /** dirty 和 saving 两道保护都释放后才允许读取，不受两种结束顺序影响。 */
    @Test fun dirtyAndSavingMustBothClearBeforeDeferredRead() {
        val blocked = loadedState().dirtyChanged(true).savingChanged(true).request()
        val onlySaving = blocked.dirtyChanged(false)
        val onlyDirty = blocked.savingChanged(false)
        assertNull(blocked.formTicket)
        assertNull(onlySaving.formTicket)
        assertNull(onlyDirty.formTicket)
        assertNotNull(onlySaving.savingChanged(false).formTicket)
        assertNotNull(onlyDirty.dirtyChanged(false).formTicket)
        assertEquals(blocked.formAttempted, onlySaving.formAttempted)
        assertEquals(blocked.formAttempted, onlyDirty.formAttempted)
    }

    /** 编辑使在途表单响应失效，即使稍后撤销草稿也不能重新接纳编辑前的响应。 */
    @Test fun editInvalidatesInFlightFormEvenAfterDirtyIsCleared() {
        val initial = PluginDetailRefreshState()
        val oldTicket = checkNotNull(initial.formTicket)
        val dirty = initial.dirtyChanged(true)
        assertFalse(dirty.acceptsForm(oldTicket))
        assertSame(dirty, dirty.completeForm(oldTicket, received = true))
        val reset = dirty.dirtyChanged(false)
        assertFalse(reset.acceptsForm(oldTicket))
        assertSame(reset, reset.completeForm(oldTicket, received = true))
        val freshTicket = checkNotNull(reset.formTicket)
        assertEquals(oldTicket.revision, freshTicket.revision)
        assertEquals(oldTicket.editRevision + 1L, freshTicket.editRevision)
        assertTrue(reset.acceptsForm(freshTicket))
    }

    /** 连续编辑即使 dirty 始终为 true 也推进编辑代次，不能只响应首次脏状态变化。 */
    @Test fun repeatedDirtyEventsAdvanceEditRevisionEveryTime() {
        val initial = PluginDetailRefreshState()
        val once = initial.dirtyChanged(true)
        val twice = once.dirtyChanged(true)
        val threeTimes = twice.dirtyChanged(true)
        assertEquals(1L, once.editRevision)
        assertEquals(2L, twice.editRevision)
        assertEquals(3L, threeTimes.editRevision)
        assertTrue(threeTimes.formDirty)
        assertNull(threeTimes.formTicket)
        val clean = threeTimes.dirtyChanged(false).dirtyChanged(false)
        assertEquals(3L, clean.editRevision)
        assertEquals(PluginFormRefreshTicket(initial.revision, 3L), clean.formTicket)
        assertFalse(clean.acceptsForm(checkNotNull(initial.formTicket)))
    }

    /** 在途表单遇到保存必须失效且不能消耗 pending，保存结束再按当前票据读取。 */
    @Test fun savingRejectsInFlightFormAndPreservesUnattemptedGeneration() {
        val initial = PluginDetailRefreshState()
        val ticket = checkNotNull(initial.formTicket)
        val saving = initial.savingChanged(true)
        assertFalse(saving.acceptsForm(ticket))
        assertSame(saving, saving.completeForm(ticket, received = true))
        assertEquals(0L, saving.formAttempted)
        assertNotNull(saving.savingChanged(false).formTicket)
    }

    /** 新代次拒绝旧页面，尚未请求的未来代次也不能推进水位，完成票据不能重放。 */
    @Test fun rejectsStaleFutureAndAlreadyCompletedPageTickets() {
        val initial = PluginDetailRefreshState()
        val oldTicket = checkNotNull(initial.pageTicket)
        val refreshed = initial.request()
        assertFalse(refreshed.acceptsPage(oldTicket))
        assertSame(refreshed, refreshed.completePage(oldTicket))
        assertFalse(refreshed.acceptsPage(refreshed.revision + 1L))
        assertSame(refreshed, refreshed.completePage(refreshed.revision + 1L))
        val latestTicket = checkNotNull(refreshed.pageTicket)
        val completed = refreshed.completePage(latestTicket)
        assertFalse(completed.acceptsPage(latestTicket))
        assertSame(completed, completed.completePage(latestTicket))
    }

    /** 表单票据必须同时匹配刷新和编辑水位，重复成功不能多次推进文档身份。 */
    @Test fun rejectsStaleFutureAndAlreadyCompletedFormTickets() {
        val initial = PluginDetailRefreshState()
        val oldTicket = checkNotNull(initial.formTicket)
        val refreshed = initial.request()
        val latestTicket = checkNotNull(refreshed.formTicket)
        val futureTicket = latestTicket.copy(revision = latestTicket.revision + 1L)
        val wrongEditTicket = latestTicket.copy(editRevision = latestTicket.editRevision + 1L)
        for (ticket in listOf(oldTicket, futureTicket, wrongEditTicket)) {
            assertFalse(refreshed.acceptsForm(ticket))
            assertSame(refreshed, refreshed.completeForm(ticket, received = true))
        }
        val completed = refreshed.completeForm(latestTicket, received = true)
        assertFalse(completed.acceptsForm(latestTicket))
        assertSame(completed, completed.completeForm(latestTicket, received = true))
        assertEquals(1L, completed.formDocumentVersion)
    }

    /** 页面失败同样完成本代尝试，不自动循环请求，但下一次显式刷新允许重试。 */
    @Test fun failedPageAttemptIsConsumedUntilNextRefreshRequest() {
        val initial = loadedState().request()
        val failedTicket = checkNotNull(initial.pageTicket)
        val failed = initial.completePage(failedTicket)
        assertEquals(failedTicket, failed.pageAttempted)
        assertNull(failed.pageTicket)
        assertSame(failed, failed.completePage(failedTicket))
        assertEquals(initial.formTicket, failed.formTicket)
        val retry = failed.request()
        assertEquals(failedTicket + 1L, checkNotNull(retry.pageTicket))
    }

    /** 表单失败消耗本代尝试并保留旧文档版本，只有新刷新才重新读取。 */
    @Test fun failedFormAttemptDoesNotLoopOrChangeDocumentVersion() {
        val initial = loadedState().request()
        val failedTicket = checkNotNull(initial.formTicket)
        val failed = initial.completeForm(failedTicket, received = false)
        assertNull(failed.formTicket)
        assertEquals(failedTicket.revision, failed.formAttempted)
        assertEquals(initial.formDocumentVersion, failed.formDocumentVersion)
        assertSame(failed, failed.completeForm(failedTicket, received = true))
        assertEquals(initial.pageTicket, failed.pageTicket)
        val retry = failed.request()
        assertEquals(failedTicket.revision + 1L, checkNotNull(retry.formTicket).revision)
    }

    /** 文档身份由成功读取推进，不依赖 JSON 文本差异，复位后的相同开关仍能重建表单。 */
    @Test fun everySuccessfulReadAdvancesVersionEvenWhenJsonIsIdentical() {
        var state = PluginDetailRefreshState()
        val repeatedJson = """{"conf":{"enabled":false}}"""
        var renderedJson: String? = null
        repeat(3) { index ->
            val ticket = checkNotNull(state.formTicket)
            assertTrue(state.acceptsForm(ticket))
            renderedJson = repeatedJson
            state = state.completeForm(ticket, received = true)
            assertEquals(repeatedJson, renderedJson)
            assertEquals(index + 1L, state.formDocumentVersion)
            assertNull(state.formTicket)
            if (index < 2) state = state.request()
        }
    }

    /** 重置成功必须自行释放被作废表单的 saving，不能依赖不再发布的保存收尾。 */
    @Test fun successfulResetReleasesSavingAndDirtyAndSchedulesFreshDocuments() {
        val old = loadedState().dirtyChanged(true).savingChanged(true)
        assertNull(old.formTicket)
        val reset = old.resetCompleted()
        assertFalse(reset.formSaving)
        assertFalse(reset.formDirty)
        assertEquals(old.revision + 1L, reset.revision)
        assertEquals(old.editRevision + 1L, reset.editRevision)
        assertEquals(old.formDocumentVersion, reset.formDocumentVersion)
        assertNotNull(reset.pageTicket)
        assertNotNull(reset.formTicket)
    }

    /** 重置后读取失败消耗请求但不锁住返回或重试，也不得恢复旧草稿状态。 */
    @Test fun failedReloadAfterResetDoesNotLeaveSavingOrDirtyStuck() {
        val reset = loadedState().dirtyChanged(true).savingChanged(true).resetCompleted()
        val ticket = checkNotNull(reset.formTicket)
        val failed = reset.completeForm(ticket, received = false)
        assertFalse(failed.formSaving)
        assertFalse(failed.formDirty)
        assertNull(failed.formTicket)
        assertEquals(reset.formDocumentVersion, failed.formDocumentVersion)
        assertNotNull(failed.request().formTicket)
    }

    /** 重置前的在途 GET 不得把旧服务端快照重新挂回已丢弃的表单。 */
    @Test fun resetRejectsInFlightPreResetPageAndFormDocuments() {
        val old = loadedState().request()
        val pageTicket = checkNotNull(old.pageTicket)
        val formTicket = checkNotNull(old.formTicket)
        val reset = old.resetCompleted()
        assertFalse(reset.acceptsPage(pageTicket))
        assertFalse(reset.acceptsForm(formTicket))
        assertSame(reset, reset.completePage(pageTicket))
        assertSame(reset, reset.completeForm(formTicket, received = true))
        assertNotNull(reset.pageTicket)
        assertNotNull(reset.formTicket)
    }

    /** 两次刷新无论旧响应先到还是后到，都只能发布最新页和表单且只推进一次版本。 */
    @Test fun twoRefreshesRejectOlderResponsesInEitherCompletionOrder() {
        for (newerFirst in listOf(false, true)) {
            val loaded = loadedState()
            var state = loaded.request()
            val olderPage = checkNotNull(state.pageTicket)
            val olderForm = checkNotNull(state.formTicket)
            state = state.request()
            val newerPage = checkNotNull(state.pageTicket)
            val newerForm = checkNotNull(state.formTicket)
            var renderedPage = "previous-page"
            var renderedForm = "previous-form"
            val pages = if (newerFirst) listOf(newerPage, olderPage) else listOf(olderPage, newerPage)
            val forms = if (newerFirst) listOf(newerForm, olderForm) else listOf(olderForm, newerForm)
            for (ticket in pages) {
                if (state.acceptsPage(ticket)) renderedPage = "page-$ticket"
                state = state.completePage(ticket)
            }
            for (ticket in forms) {
                if (state.acceptsForm(ticket)) renderedForm = "form-${ticket.revision}"
                state = state.completeForm(ticket, received = true)
            }
            assertEquals("page-$newerPage", renderedPage)
            assertEquals("form-${newerForm.revision}", renderedForm)
            assertEquals(newerPage, state.pageAttempted)
            assertEquals(newerForm.revision, state.formAttempted)
            assertEquals(loaded.formDocumentVersion + 1L, state.formDocumentVersion)
            assertNull(state.pageTicket)
            assertNull(state.formTicket)
        }
    }
}
