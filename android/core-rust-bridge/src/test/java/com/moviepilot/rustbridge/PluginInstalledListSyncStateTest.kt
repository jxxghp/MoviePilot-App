package com.moviepilot.rustbridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PluginInstalledListSyncStateTest {
    @Test fun successfulReadConsumesOnlyItsCurrentInvalidation() {
        val session = PluginFormSessionSnapshot(Any(), 1L)
        val initial = PluginInstalledListSyncState(session)
        val (reading, ticket) = initial.beginRead()
        assertFalse(reading.isPending)
        val first = reading.complete(ticket, emptyList())
        assertFalse(first.isPending)
        assertEquals(emptyList<PluginItemDto>(), first.snapshot)
        val invalidated = first.invalidate()
        assertTrue(invalidated.isPending)
        val (refreshing, refreshTicket) = invalidated.beginRead()
        assertTrue(refreshing.isPending)
        val snapshot = listOf(PluginItemDto(id = "StatePlugin", state = false))
        val completed = refreshing.complete(refreshTicket, snapshot)
        assertEquals(refreshing.revision, completed.syncedRevision)
        assertEquals(snapshot, completed.snapshot)
        assertFalse(completed.isPending)
    }

    @Test fun failedReadLeavesInvalidationPendingAndRetrySucceeds() {
        val initial = PluginInstalledListSyncState(PluginFormSessionSnapshot(Any(), 2L)).invalidate()
        val (failedRead, failedTicket) = initial.beginRead()
        assertTrue(failedRead.isPending)
        // 网络失败没有 complete，下一次强刷产生有效的新票据。
        val (retry, retryTicket) = failedRead.beginRead()
        assertFalse(retry.accepts(failedTicket))
        assertTrue(retry.accepts(retryTicket))
        assertFalse(retry.complete(retryTicket, emptyList()).isPending)
    }

    @Test fun rejectsOldReadAfterMutationOrNewerRead() {
        val initial = PluginInstalledListSyncState(PluginFormSessionSnapshot(Any(), 3L))
        val (beforeWrite, oldTicket) = initial.beginRead()
        val invalidated = beforeWrite.invalidate()
        assertFalse(invalidated.accepts(oldTicket))
        val (newer, newTicket) = invalidated.beginRead()
        val (newerRead, newestTicket) = newer.beginRead()
        assertFalse(newerRead.accepts(newTicket))
        assertTrue(newerRead.accepts(newestTicket))
        assertEquals(newerRead, newerRead.complete(newTicket, listOf(PluginItemDto(id = "Stale"))))
    }

    @Test fun newMutationCannotBeConsumedByEarlierSuccessfulRead() {
        val initial = PluginInstalledListSyncState(PluginFormSessionSnapshot(Any(), 8L)).invalidate()
        val (reading, ticket) = initial.beginRead()
        val changedAgain = reading.invalidate()
        val rejected = changedAgain.complete(ticket, listOf(PluginItemDto(id = "Old")))
        assertEquals(changedAgain, rejected)
        assertTrue(rejected.isPending)
        assertEquals(0L, rejected.syncedRevision)
    }

    @Test fun failedReadAndInvalidationPreserveLastGoodSnapshotUntilAuthoritativeEmptySuccess() {
        val session = PluginFormSessionSnapshot(Any(), 9L)
        val snapshot = listOf(PluginItemDto(id = "LastGood", state = false))
        val (firstRead, firstTicket) = PluginInstalledListSyncState(session).beginRead()
        val lastGood = firstRead.complete(firstTicket, snapshot)
        val pending = lastGood.invalidate()
        val (failedRead, failedTicket) = pending.beginRead()
        assertEquals(snapshot, failedRead.snapshot)
        assertTrue(failedRead.isPending)
        val (retry, retryTicket) = failedRead.beginRead()
        val emptySuccess = retry.complete(retryTicket, emptyList())
        assertFalse(emptySuccess.isPending)
        assertTrue(emptySuccess.snapshot!!.isEmpty())
        assertEquals(emptySuccess, emptySuccess.complete(failedTicket, snapshot))
    }

    @Test fun differentRepositoryOwnerCannotShareWatermarkEvenWithEqualGeneration() {
        val a = PluginInstalledListSyncState(PluginFormSessionSnapshot(Any(), 1L))
        val (_, ticket) = a.beginRead()
        val (b, _) = PluginInstalledListSyncState(PluginFormSessionSnapshot(Any(), 1L)).beginRead()
        assertFalse(b.accepts(ticket))
        assertEquals(b, b.complete(ticket, emptyList()))
    }

    @Test fun oldAuthenticationGenerationCannotShareNewSessionWatermark() {
        val oldSession = PluginFormSessionSnapshot(Any(), 4L)
        val newSession = PluginFormSessionSnapshot(oldSession.owner, 5L)
        val old = PluginInstalledListSyncState(oldSession).invalidate()
        val (_, ticket) = old.beginRead()
        val current = PluginInstalledListSyncState(newSession)
        assertFalse(current.accepts(ticket))
        assertEquals(current, current.complete(ticket, emptyList()))
    }
}
