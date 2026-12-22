package com.moviepilot.feature.dashboard

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.*
import org.junit.Test

/** 直接驱动生产控制器，以虚拟时钟覆盖调度、失败保旧、取消、元数据与会话隔离。 */
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class PluginDashboardMonitorTest {
    private fun TestScope.monitor(
        fetch: suspend (String, String) -> String?,
        current: (String) -> Boolean = { true },
        timeoutMs: Long = 15_000L,
        concurrency: Int = 4,
    ) = PluginDashboardMonitor(backgroundScope, fetch, current, { testScheduler.currentTime }, timeoutMs, concurrency)

    private fun PluginDashboardMonitor<String>.show(
        session: String? = "a", visible: Boolean = true, foreground: Boolean = true,
        ids: Set<String> = setOf("one"), revision: Int = 0,
    ) = update(session, visible, foreground, ids, revision)

    private fun PluginDashboardMonitor<String>.card(id: String = "one") = state.value.cards.getValue(id)
    private fun body(label: String = "ok", seconds: String? = null) =
        if (seconds == null) """{"label":"$label"}""" else """{"label":"$label","attrs":{"refresh":$seconds}}"""

    @Test fun firstRequestIsImmediateAndIntervalStartsAfterCompletion() = runTest {
        val times = mutableListOf<Long>()
        val m = monitor({ _, _ -> times += testScheduler.currentTime; delay(2_000); body(seconds = "5") })
        m.show(); runCurrent(); assertEquals(listOf(0L), times); assertTrue(m.card().loading)
        advanceTimeBy(2_000); runCurrent(); assertEquals(2_000L, m.card().updatedAtMs)
        advanceTimeBy(4_999); runCurrent(); assertEquals(1, times.size)
        advanceTimeBy(1); runCurrent(); assertEquals(listOf(0L, 7_000L), times); m.close()
    }

    @Test fun cardsUseIndependentDeclaredIntervals() = runTest {
        val times = mutableMapOf<String, MutableList<Long>>()
        val m = monitor({ _, id ->
            times.getOrPut(id) { mutableListOf() }.add(testScheduler.currentTime)
            body(seconds = if (id == "one") "5" else "9")
        })
        m.show(ids = setOf("one", "two")); runCurrent()
        advanceTimeBy(5_000); runCurrent()
        assertEquals(listOf(0L, 5_000L), times["one"]); assertEquals(listOf(0L), times["two"])
        advanceTimeBy(4_000); runCurrent(); assertEquals(listOf(0L, 9_000L), times["two"]); m.close()
    }

    @Test fun wrappedAttrsAndSmallIntervalsClampToFiveSeconds() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> calls++; """{"data":{"attrs":{"refresh":0.01}}}""" })
        m.show(); runCurrent(); assertEquals(5_000L, m.card().refreshIntervalMs)
        advanceTimeBy(4_999); runCurrent(); assertEquals(1, calls)
        advanceTimeBy(1); runCurrent(); assertEquals(2, calls); m.close()
    }

    @Test fun excessiveIntervalClampsToOneDayWithoutOverflow() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> calls++; body(seconds = "1e200") })
        m.show(); runCurrent(); assertEquals(86_400_000L, m.card().refreshIntervalMs)
        advanceTimeBy(86_399_999); runCurrent(); assertEquals(1, calls)
        advanceTimeBy(1); runCurrent(); assertEquals(2, calls); m.close()
    }

    @Test fun absentIntervalDoesNotPollButManualAndReturnCanRefresh() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> calls++; body() })
        m.show(); runCurrent(); advanceTimeBy(1_000_000); runCurrent(); assertEquals(1, calls)
        m.refreshAll(); runCurrent(); assertEquals(2, calls)
        m.show(visible = false); m.show(); runCurrent(); assertEquals(3, calls); m.close()
    }

    @Test fun newSuccessWithoutIntervalStopsPreviousPolling() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> if (++calls == 1) body(seconds = "5") else body("new") })
        m.show(); runCurrent(); advanceTimeBy(5_000); runCurrent()
        assertNull(m.card().refreshIntervalMs); assertEquals(body("new"), m.card().body)
        advanceTimeBy(100_000); runCurrent(); assertEquals(2, calls); m.close()
    }

    @Test fun unchangedTargetDoesNotRestartRequestsOrIntervals() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> calls++; body(seconds = "5") })
        repeat(5) { m.show(ids = mutableSetOf("one")); runCurrent() }
        assertEquals(1, calls); advanceTimeBy(5_000); runCurrent(); assertEquals(2, calls); m.close()
    }

    @Test fun hiddenAndBackgroundTargetsNeverStartNetwork() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> calls++; body(seconds = "5") })
        m.show(visible = false); runCurrent()
        m.show(foreground = false); advanceTimeBy(60_000); runCurrent()
        m.refreshAll(); m.retry("one"); runCurrent(); assertEquals(0, calls)
        assertFalse(m.card().loading); m.close()
    }

    @Test fun emptyEnabledCardsDoNotFetch() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> calls++; body() })
        m.show(ids = emptySet()); m.replaceMetadata("a", setOf("one")); runCurrent()
        advanceTimeBy(10_000); runCurrent(); assertEquals(0, calls)
        m.show(); runCurrent(); assertEquals(1, calls); m.close()
    }

    @Test fun pauseRetainsSuccessAndReturnRefreshesImmediately() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> body((++calls).toString(), "30") })
        m.show(); runCurrent(); val first = m.card()
        advanceTimeBy(1_000); m.show(visible = false); runCurrent()
        assertEquals(first.body, m.card().body); assertEquals(first.updatedAtMs, m.card().updatedAtMs)
        assertTrue(m.card().stale); assertFalse(m.card().loading)
        advanceTimeBy(40_000); runCurrent(); assertEquals(1, calls)
        m.show(); runCurrent(); assertEquals(2, calls); assertFalse(m.card().stale); m.close()
    }

    @Test fun backgroundCancelsInFlightAndResumeRefreshes() = runTest {
        var calls = 0; var cancelled = false
        val m = monitor({ _, _ ->
            if (++calls == 1) try { awaitCancellation() } finally { cancelled = true }
            body("resumed")
        })
        m.show(); runCurrent(); assertTrue(m.card().loading)
        m.show(foreground = false); runCurrent(); assertTrue(cancelled)
        assertFalse(m.card().loading); assertFalse(m.card().error)
        m.show(); runCurrent(); assertEquals(body("resumed"), m.card().body); m.close()
    }

    @Test fun leavingPageCancelsInFlightWithoutFailure() = runTest {
        var cancelled = false
        val m = monitor({ _, _ -> try { awaitCancellation() } finally { cancelled = true } })
        m.show(); runCurrent(); m.show(visible = false); runCurrent()
        assertTrue(cancelled); assertFalse(m.card().error); assertEquals(0, m.card().consecutiveFailures); m.close()
    }

    @Test fun failureRetainsLastSuccessBodyTimeAndInterval() = runTest {
        var calls = 0
        val good = body("old", "5")
        val m = monitor({ _, _ -> if (++calls == 1) good else null })
        m.show(); runCurrent(); advanceTimeBy(5_000); runCurrent()
        assertEquals(good, m.card().body); assertEquals(0L, m.card().updatedAtMs)
        assertEquals(5_000L, m.card().refreshIntervalMs); assertTrue(m.card().error)
        assertTrue(m.card().stale); assertFalse(m.card().loading); assertEquals(1, m.card().consecutiveFailures); m.close()
    }

    @Test fun exceptionsAndBlankResponsesAreFailuresNotEmptySuccess() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> if (++calls == 1) throw IllegalStateException("offline") else "  " })
        m.show(); runCurrent(); assertNull(m.card().body); assertNull(m.card().updatedAtMs); assertTrue(m.card().error)
        advanceTimeBy(5_000); runCurrent(); assertNull(m.card().body)
        assertEquals(2, m.card().consecutiveFailures); m.close()
    }

    @Test fun failuresExponentiallyBackoffFromAtLeastFiveSeconds() = runTest {
        val times = mutableListOf<Long>()
        val m = monitor({ _, _ -> times += testScheduler.currentTime; null })
        m.show(); runCurrent()
        advanceTimeBy(4_999); runCurrent(); assertEquals(1, times.size)
        advanceTimeBy(1); runCurrent(); advanceTimeBy(9_999); runCurrent(); assertEquals(2, times.size)
        advanceTimeBy(1); runCurrent(); advanceTimeBy(20_000); runCurrent()
        assertEquals(listOf(0L, 5_000L, 15_000L, 35_000L), times); m.close()
    }

    @Test fun failureBackoffRespectsLongerDeclaredIntervalAndSuccessResetsIt() = runTest {
        val times = mutableListOf<Long>()
        var calls = 0
        val m = monitor({ _, _ ->
            times += testScheduler.currentTime
            if (++calls in 2..3) null else body(seconds = "10")
        })
        m.show(); runCurrent(); advanceTimeBy(10_000); runCurrent()
        advanceTimeBy(10_000); runCurrent(); advanceTimeBy(19_999); runCurrent(); assertEquals(3, calls)
        advanceTimeBy(1); runCurrent(); assertEquals(0, m.card().consecutiveFailures); assertFalse(m.card().error)
        advanceTimeBy(10_000); runCurrent()
        assertEquals(listOf(0L, 10_000L, 20_000L, 40_000L, 50_000L), times); m.close()
    }

    @Test fun exponentialBackoffIsCappedAtOneDay() = runTest {
        val times = mutableListOf<Long>()
        var calls = 0
        val m = monitor({ _, _ -> times += testScheduler.currentTime; if (++calls == 1) body(seconds = "50000") else null })
        m.show(); runCurrent(); advanceTimeBy(50_000_000); runCurrent()
        advanceTimeBy(50_000_000); runCurrent(); advanceTimeBy(86_399_999); runCurrent(); assertEquals(3, calls)
        advanceTimeBy(1); runCurrent(); assertEquals(186_400_000L, times.last()); m.close()
    }

    @Test fun requestTimeoutKeepsSuccessAndRetriesAfterBackoff() = runTest {
        var calls = 0; var cancelled = false
        val good = body("old", "5")
        val m = monitor({ _, _ ->
            if (++calls == 1) good else try { awaitCancellation() } finally { cancelled = true }
        }, timeoutMs = 7_000)
        m.show(); runCurrent(); advanceTimeBy(12_000); runCurrent()
        assertTrue(cancelled); assertTrue(m.card().error); assertEquals(good, m.card().body)
        assertEquals(0L, m.card().updatedAtMs); advanceTimeBy(4_999); runCurrent(); assertEquals(2, calls)
        advanceTimeBy(1); runCurrent(); assertEquals(3, calls); m.close()
    }

    @Test fun cancellationFromFetchIsNeverRecordedAsErrorOrRetried() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> calls++; throw CancellationException("cancelled") })
        m.show(); runCurrent(); assertFalse(m.card().loading); assertFalse(m.card().error)
        assertEquals(0, m.card().consecutiveFailures); advanceTimeBy(100_000); runCurrent(); assertEquals(1, calls); m.close()
    }

    @Test fun switchingSessionAndLogoutClearStateSynchronously() = runTest {
        val m = monitor({ session, _ -> body(session) })
        m.show(); runCurrent(); assertNotNull(m.card().body)
        m.show(session = "b", visible = false); assertEquals("b", m.state.value.session); assertNull(m.card().body)
        m.show(session = "b"); runCurrent(); assertEquals(body("b"), m.card().body)
        m.show(session = null); assertNull(m.state.value.session); assertTrue(m.state.value.cards.isEmpty()); m.close()
    }

    @Test fun invalidSessionNeverFetchesOrRestoresCache() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> calls++; body() }, current = { false })
        m.show(); m.restore("a", mapOf("one" to PluginDashboardCardState(body = body("old"))))
        runCurrent(); assertEquals(0, calls); assertTrue(m.state.value.cards.isEmpty()); m.close()
    }

    @Test fun sessionInvalidatedDuringFetchClearsOldBodyAndRejectsResult() = runTest {
        var valid = true; var calls = 0
        val response = CompletableDeferred<String?>()
        val m = monitor({ _, _ -> if (++calls == 1) body("old", "5") else response.await() }, current = { valid })
        m.show(); runCurrent(); advanceTimeBy(5_000); runCurrent()
        valid = false; response.complete(body("late", "5")); runCurrent()
        assertNull(m.state.value.session); assertTrue(m.state.value.cards.isEmpty()); m.close()
    }

    @Test fun oldSessionNonCooperativeResultCannotPublishOrOverlapNewSession() = runTest {
        val release = CompletableDeferred<Unit>()
        val sessions = mutableListOf<String>()
        var inFlight = 0; var maxInFlight = 0
        val m = monitor({ session, _ ->
            sessions += session; inFlight++; maxInFlight = maxOf(maxInFlight, inFlight)
            try {
                if (session == "a") withContext(NonCancellable) { release.await() }
                body(session)
            } finally { inFlight-- }
        })
        m.show(); runCurrent(); m.show(session = "b"); runCurrent()
        assertEquals(listOf("a"), sessions); assertNull(m.card().body)
        release.complete(Unit); runCurrent()
        assertEquals(listOf("a", "b"), sessions); assertEquals(1, maxInFlight)
        assertEquals(body("b"), m.card().body); assertEquals("b", m.state.value.session); m.close()
    }

    @Test fun manualAllRefreshDiscardsLateRequestAndKeepsCardSerial() = runTest {
        val release = CompletableDeferred<Unit>()
        var calls = 0; var inFlight = 0; var maxInFlight = 0
        val m = monitor({ _, _ ->
            val call = ++calls; inFlight++; maxInFlight = maxOf(maxInFlight, inFlight)
            try {
                if (call == 1) withContext(NonCancellable) { release.await() }
                body(call.toString())
            } finally { inFlight-- }
        })
        m.show(); runCurrent(); m.refreshAll(); runCurrent()
        assertEquals(1, calls); assertNull(m.card().body); assertTrue(m.card().loading)
        release.complete(Unit); runCurrent()
        assertEquals(2, calls); assertEquals(1, maxInFlight); assertEquals(body("2"), m.card().body); m.close()
    }

    @Test fun refreshRevisionRestartsAllCardsImmediatelyWithoutDroppingSuccess() = runTest {
        val calls = mutableMapOf<String, Int>()
        val wait = CompletableDeferred<String?>()
        val m = monitor({ _, id ->
            val call = calls.getOrDefault(id, 0) + 1; calls[id] = call
            if (call == 1) body(id) else wait.await()
        })
        m.show(ids = setOf("one", "two")); runCurrent()
        m.show(ids = setOf("one", "two"), revision = 1); runCurrent()
        assertEquals(mapOf("one" to 2, "two" to 2), calls)
        assertEquals(body("one"), m.card().body); assertEquals(0L, m.card().updatedAtMs)
        assertTrue(m.card().loading); assertTrue(m.card().stale)
        wait.complete(body("fresh")); runCurrent(); assertEquals(body("fresh"), m.card().body); m.close()
    }

    @Test fun singleCardRetrySkipsBackoffWithoutRestartingOtherCard() = runTest {
        val calls = mutableMapOf<String, Int>()
        val m = monitor({ _, id ->
            calls[id] = calls.getOrDefault(id, 0) + 1
            if (id == "one" && calls[id] == 1) null else body(id, "10")
        })
        m.show(ids = setOf("one", "two")); runCurrent(); advanceTimeBy(1_000); runCurrent()
        m.retry("one"); runCurrent(); assertEquals(mapOf("one" to 2, "two" to 1), calls)
        assertFalse(m.card().error); assertEquals(0, m.card().consecutiveFailures)
        advanceTimeBy(9_000); runCurrent(); assertEquals(2, calls["two"]); m.close()
    }

    @Test fun singleRetryCancelsOldRequestButLateResultCannotClearNewLoading() = runTest {
        val old = CompletableDeferred<Unit>(); val fresh = CompletableDeferred<String?>()
        var calls = 0
        val m = monitor({ _, _ ->
            if (++calls == 1) withContext(NonCancellable) { old.await(); body("old") } else fresh.await()
        })
        m.show(); runCurrent(); m.retry("one"); runCurrent(); assertEquals(1, calls)
        old.complete(Unit); runCurrent(); assertEquals(2, calls)
        assertNull(m.card().body); assertTrue(m.card().loading)
        fresh.complete(body("new")); runCurrent(); assertEquals(body("new"), m.card().body); m.close()
    }

    @Test fun retryUnknownDisabledOrDeletedCardDoesNotRequest() = runTest {
        var calls = 0
        val m = monitor({ _, _ -> calls++; body() })
        m.show(); runCurrent(); m.retry("unknown"); runCurrent(); assertEquals(1, calls)
        m.show(ids = emptySet()); m.retry("one"); runCurrent(); assertEquals(1, calls)
        m.replaceMetadata("a", emptySet()); m.show(); m.retry("one"); runCurrent()
        assertEquals(1, calls); assertTrue(m.state.value.cards.isEmpty()); m.close()
    }

    @Test fun enablingNewCardDoesNotRestartExistingCardAndDisableKeepsBody() = runTest {
        val calls = mutableMapOf<String, Int>()
        val m = monitor({ _, id -> calls[id] = calls.getOrDefault(id, 0) + 1; body(id, "5") })
        m.show(); runCurrent(); m.show(ids = setOf("one", "two")); runCurrent()
        assertEquals(mapOf("one" to 1, "two" to 1), calls)
        m.show(ids = setOf("two")); advanceTimeBy(5_000); runCurrent()
        assertEquals(1, calls["one"]); assertEquals(2, calls["two"])
        assertEquals(body("one", "5"), m.card().body); assertTrue(m.card().stale)
        m.show(ids = setOf("one", "two")); runCurrent(); assertEquals(2, calls["one"]); m.close()
    }

    @Test fun metadataFailureDoesNotDeleteCardsButSuccessfulSnapshotCanDelete() = runTest {
        var fail = false
        val m = monitor({ _, id -> if (fail) null else body(id, "5") })
        m.show(ids = setOf("one", "two")); m.replaceMetadata("a", setOf("one", "two")); runCurrent()
        fail = true; m.refreshAll(); runCurrent()
        assertEquals(setOf("one", "two"), m.state.value.cards.keys)
        assertEquals(body("one", "5"), m.card().body); assertTrue(m.card().error)
        // 元数据失败时不提交 replaceMetadata，成功快照才具有删除语义。
        m.replaceMetadata("a", setOf("two")); assertEquals(setOf("two"), m.state.value.cards.keys)
        m.replaceMetadata("a", emptySet()); assertTrue(m.state.value.cards.isEmpty()); m.close()
    }

    @Test fun deletedCardLateNonCooperativeResponseCannotRecreateIt() = runTest {
        val release = CompletableDeferred<Unit>()
        val m = monitor({ _, _ -> withContext(NonCancellable) { release.await(); body("deleted") } })
        m.show(); m.replaceMetadata("a", setOf("one")); runCurrent()
        m.replaceMetadata("a", emptySet()); assertTrue(m.state.value.cards.isEmpty())
        release.complete(Unit); runCurrent(); assertTrue(m.state.value.cards.isEmpty()); m.close()
    }

    @Test fun deletingThenReaddingCardStillSharesOldSerialLock() = runTest {
        val release = CompletableDeferred<Unit>()
        var calls = 0; var inFlight = 0; var maximum = 0
        val m = monitor({ _, _ ->
            val call = ++calls; inFlight++; maximum = maxOf(maximum, inFlight)
            try {
                if (call == 1) withContext(NonCancellable) { release.await() }
                body(call.toString())
            } finally { inFlight-- }
        })
        m.show(); m.replaceMetadata("a", setOf("one")); runCurrent()
        m.replaceMetadata("a", emptySet()); m.replaceMetadata("a", setOf("one")); runCurrent()
        assertEquals(1, calls); release.complete(Unit); runCurrent()
        assertEquals(2, calls); assertEquals(1, maximum); assertEquals(body("2"), m.card().body); m.close()
    }

    @Test fun staleMetadataRevisionAndOldSessionCannotDeleteNewCards() = runTest {
        val m = monitor({ _, id -> body(id) })
        m.show(ids = setOf("one", "two")); m.replaceMetadata("a", setOf("one", "two")); runCurrent()
        m.show(ids = setOf("one", "two"), revision = 1); runCurrent()
        m.replaceMetadata("a", emptySet(), refreshRevision = 0)
        assertEquals(setOf("one", "two"), m.state.value.cards.keys)
        m.show(session = "b", ids = setOf("one", "two")); runCurrent()
        m.replaceMetadata("a", emptySet()); assertEquals(setOf("one", "two"), m.state.value.cards.keys)
        m.replaceMetadata("b", setOf("two")); assertEquals(setOf("two"), m.state.value.cards.keys); m.close()
    }

    @Test fun allCardsAreEventuallyFetchedWithAtMostFourConcurrentRequests() = runTest {
        val ids = (1..12).map { "card-$it" }.toSet()
        val called = mutableListOf<String>()
        var inFlight = 0; var maximum = 0
        val m = monitor({ _, id ->
            called += id; inFlight++; maximum = maxOf(maximum, inFlight)
            try { delay(1_000); body(id) } finally { inFlight-- }
        })
        m.show(ids = ids); runCurrent(); assertEquals(4, inFlight); assertEquals(4, called.size)
        advanceTimeBy(3_000); runCurrent()
        assertEquals(ids, called.toSet()); assertEquals(12, called.size); assertEquals(4, maximum)
        assertTrue(m.state.value.cards.values.all { it.body != null && !it.loading }); m.close()
    }

    @Test fun refreshWhileFourNonCooperativeRequestsRunCannotExceedGlobalLimit() = runTest {
        val ids = (1..8).map { "card-$it" }.toSet()
        val release = CompletableDeferred<Unit>()
        val calls = mutableMapOf<String, Int>()
        var inFlight = 0; var maximum = 0
        val m = monitor({ _, id ->
            val call = calls.getOrDefault(id, 0) + 1; calls[id] = call
            inFlight++; maximum = maxOf(maximum, inFlight)
            try {
                if (!release.isCompleted) withContext(NonCancellable) { release.await() }
                body("$id-$call")
            } finally { inFlight-- }
        })
        m.show(ids = ids); runCurrent(); assertEquals(4, inFlight)
        m.refreshAll(); runCurrent(); assertEquals(4, calls.values.sum()); assertEquals(4, inFlight)
        release.complete(Unit); runCurrent(); assertEquals(4, maximum)
        assertEquals(ids, m.state.value.cards.keys); assertEquals(12, calls.values.sum())
        assertEquals(body("card-1-2"), m.card("card-1").body); m.close()
    }

    @Test fun backgroundCancelsQueuedRequestsBeforeTheyAcquirePermits() = runTest {
        var calls = 0; var cancelled = 0
        val m = monitor({ _, _ -> calls++; try { awaitCancellation() } finally { cancelled++ } })
        m.show(ids = (1..10).map { it.toString() }.toSet()); runCurrent(); assertEquals(4, calls)
        m.show(foreground = false, ids = (1..10).map { it.toString() }.toSet()); runCurrent()
        assertEquals(4, cancelled); assertEquals(4, calls)
        assertTrue(m.state.value.cards.values.all { !it.loading && !it.error }); m.close()
    }

    @Test fun lowerConcurrencyConfigurationIsHonored() = runTest {
        var inFlight = 0; var maximum = 0
        val m = monitor({ _, _ ->
            inFlight++; maximum = maxOf(maximum, inFlight)
            try { delay(1_000); body() } finally { inFlight-- }
        }, concurrency = 2)
        m.show(ids = setOf("one", "two", "three")); runCurrent(); assertEquals(2, inFlight)
        advanceTimeBy(2_000); runCurrent(); assertEquals(2, maximum); m.close()
    }

    @Test fun restoredBodyIsStaleKeepsRealTimeAndSurvivesFirstFailure() = runTest {
        val cached = body("cache", "7")
        val m = monitor({ _, _ -> null })
        m.show(visible = false)
        m.restore("a", mapOf("one" to PluginDashboardCardState(body = cached, updatedAtMs = 123L)))
        assertEquals(cached, m.card().body); assertEquals(123L, m.card().updatedAtMs)
        assertTrue(m.card().stale); assertEquals(7_000L, m.card().refreshIntervalMs)
        m.show(); runCurrent(); assertTrue(m.card().error); assertEquals(cached, m.card().body)
        assertEquals(123L, m.card().updatedAtMs); m.close()
    }

    @Test fun restoreNeverOverwritesSuccessOrCrossesSessionsAndDeletedMetadata() = runTest {
        val m = monitor({ _, _ -> body("live") })
        m.show(); runCurrent()
        m.restore("a", mapOf("one" to PluginDashboardCardState(body = body("old"))))
        assertEquals(body("live"), m.card().body)
        m.replaceMetadata("a", setOf("one"))
        m.restore("a", mapOf("deleted" to PluginDashboardCardState(body = body("bad"))))
        m.restore("b", mapOf("other" to PluginDashboardCardState(body = body("bad"))))
        assertEquals(setOf("one"), m.state.value.cards.keys); m.close()
    }

    @Test fun closeCancelsAndLateCallbacksCannotRestart() = runTest {
        var calls = 0; var cancelled = false
        val m = monitor({ _, _ -> calls++; try { awaitCancellation() } finally { cancelled = true } })
        m.show(); runCurrent(); m.close(); runCurrent(); assertTrue(cancelled)
        m.show(revision = 1); m.refreshAll(); m.retry("one"); m.replaceMetadata("a", emptySet())
        m.restore("a", mapOf("one" to PluginDashboardCardState(body = body("cache"))))
        advanceTimeBy(100_000); runCurrent(); assertEquals(1, calls)
        assertNull(m.card().body); assertFalse(m.card().loading); assertFalse(m.card().error)
    }

    @Test fun closedMonitorRejectsNonCooperativeLateResult() = runTest {
        val release = CompletableDeferred<Unit>()
        val m = monitor({ _, _ -> withContext(NonCancellable) { release.await(); body("late") } })
        m.show(); runCurrent(); m.close(); release.complete(Unit); runCurrent()
        assertNull(m.card().body); assertFalse(m.card().loading); assertTrue(m.card().stale)
    }
}
