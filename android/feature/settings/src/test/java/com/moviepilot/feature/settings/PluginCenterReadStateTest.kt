package com.moviepilot.feature.settings

import org.junit.Assert.*
import org.junit.Test

class PluginCenterReadStateTest {
    @Test fun newestMarketReadWinsEvenIfOldReadFinishesLater() {
        val (first, old) = PluginCenterReadState().begin(installed = true, market = true)
        val (second, latest) = first.begin(installed = false, market = true)
        assertFalse(second.acceptsMarket(old))
        assertTrue(second.acceptsMarket(latest))
        val latestFinished = second.finish(latest)
        assertFalse(latestFinished.acceptsMarket(old))
        assertTrue(latestFinished.isRefreshing)
        assertFalse(latestFinished.finish(old).isRefreshing)
    }

    @Test fun installedOnlyInvalidationDoesNotDiscardCurrentMarketRead() {
        val (marketRead, marketTicket) = PluginCenterReadState().begin(installed = false, market = true)
        val (bothActive, installedTicket) = marketRead.begin(installed = true, market = false)
        assertTrue(bothActive.acceptsMarket(marketTicket))
        assertFalse(bothActive.acceptsMarket(installedTicket))
        assertTrue(bothActive.isLoadingInstalled)
        assertTrue(bothActive.isLoadingMarket)
        val installedFinished = bothActive.finish(installedTicket)
        assertFalse(installedFinished.isLoadingInstalled)
        assertTrue(installedFinished.isLoadingMarket)
        assertTrue(installedFinished.isRefreshing)
        assertFalse(installedFinished.finish(marketTicket).isRefreshing)
    }

    @Test fun failedOrCancelledReadReleasesOnlyItsOwnFeedback() {
        val (a, old) = PluginCenterReadState().begin(installed = true, market = true)
        val (b, next) = a.begin(installed = true, market = false)
        val cancelled = b.finish(old)
        assertTrue(cancelled.isLoadingInstalled)
        assertFalse(cancelled.isLoadingMarket)
        assertTrue(cancelled.isRefreshing)
        assertEquals(cancelled, cancelled.finish(old))
        assertFalse(cancelled.finish(next).isRefreshing)
    }

    @Test fun initialAndCompletedTicketsCannotCommitMarketSnapshots() {
        val initial = PluginCenterReadState()
        val (reading, ticket) = initial.begin(installed = true, market = true)
        assertFalse(initial.acceptsMarket(ticket))
        assertFalse(reading.finish(ticket).acceptsMarket(ticket))
    }
}
