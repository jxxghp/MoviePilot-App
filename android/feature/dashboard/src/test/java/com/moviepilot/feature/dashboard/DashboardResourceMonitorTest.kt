package com.moviepilot.feature.dashboard

import com.moviepilot.rustbridge.DashboardResourceUsageResult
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

/** 使用虚拟时钟验证轮询门控、取消及跨会话结果隔离；不依赖设备或网络。 */
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class DashboardResourceMonitorTest {
    private fun TestScope.monitor(
        fetch: suspend (String, Boolean, Boolean, Boolean) -> DashboardResourceUsageResult,
        current: (String) -> Boolean = { true },
    ) = DashboardResourceMonitor(backgroundScope, fetch, current, { testScheduler.currentTime })

    @Test fun immediateThenThreeSecondsAfterCompletion() = runTest {
        val calls = mutableListOf<Long>()
        val m = monitor({ _, _, _, _ -> calls += testScheduler.currentTime; DashboardResourceUsageResult(10.0, 20.0) })
        m.update("a", true, true, true, true)
        runCurrent(); assertEquals(listOf(0L), calls)
        advanceTimeBy(2_999); runCurrent(); assertEquals(1, calls.size)
        advanceTimeBy(1); runCurrent(); assertEquals(listOf(0L, 3_000L), calls)
        assertFalse(m.readings.value.cpu.stale)
        m.close()
    }

    @Test fun unchangedTargetDoesNotRestartOnRecomposition() = runTest {
        var calls = 0
        val m = monitor({ _, _, _, _ -> calls++; DashboardResourceUsageResult(1.0, 2.0) })
        repeat(5) { m.update("a", true, true, true, true); runCurrent() }
        assertEquals(1, calls); m.close()
    }

    @Test fun hiddenPageAndBackgroundNeverStartRequests() = runTest {
        var calls = 0
        val m = monitor({ _, _, _, _ -> calls++; DashboardResourceUsageResult() })
        m.update("a", false, true, true, true); runCurrent()
        m.update("a", true, false, true, true); advanceTimeBy(20_000); runCurrent()
        assertEquals(0, calls); m.close()
    }

    @Test fun disabledMetricsDoNotPoll() = runTest {
        var calls = 0
        val m = monitor({ _, _, _, _ -> calls++; DashboardResourceUsageResult() })
        m.update("a", true, true, false, false)
        advanceTimeBy(20_000); runCurrent(); assertEquals(0, calls); m.close()
    }

    @Test fun selectedMetricFlagsAndReenableCauseImmediateFetch() = runTest {
        val flags = mutableListOf<Pair<Boolean, Boolean>>()
        val m = monitor({ _, cpu, memory, _ -> flags += cpu to memory; DashboardResourceUsageResult(3.0, 4.0) })
        m.update("a", true, true, true, false); runCurrent()
        assertEquals(3.0, m.readings.value.cpu.value!!, 0.0)
        assertNull(m.readings.value.memory.value)
        m.update("a", true, true, false, true); runCurrent()
        assertEquals(listOf(true to false, false to true), flags)
        assertTrue(m.readings.value.cpu.stale); assertFalse(m.readings.value.memory.stale); m.close()
    }

    @Test fun pauseRetainsValueMarksStaleAndResumeRefreshesImmediately() = runTest {
        var calls = 0
        val m = monitor({ _, _, _, _ -> calls++; DashboardResourceUsageResult(calls.toDouble(), 2.0) })
        m.update("a", true, true, true, true); runCurrent()
        m.update("a", false, true, true, true); runCurrent()
        assertTrue(m.readings.value.cpu.stale); assertEquals(1.0, m.readings.value.cpu.value!!, 0.0)
        advanceTimeBy(20_000); runCurrent(); assertEquals(1, calls)
        m.update("a", true, true, true, true); runCurrent(); assertEquals(2, calls); m.close()
    }

    @Test fun backgroundCancelsInFlightRequest() = runTest {
        var cancelled = false
        val m = monitor({ _, _, _, _ -> try { awaitCancellation() } finally { cancelled = true } })
        m.update("a", true, true, true, true); runCurrent()
        m.update("a", true, false, true, true); runCurrent()
        assertTrue(cancelled); assertNull(m.readings.value.cpu.value); m.close()
    }

    @Test fun perMetricFailureKeepsLastSuccessAndTimestamp() = runTest {
        var round = 0
        val m = monitor({ _, _, _, _ -> if (round++ == 0) DashboardResourceUsageResult(32.0, 48.0) else DashboardResourceUsageResult(null, 49.0) })
        m.update("a", true, true, true, true); runCurrent()
        advanceTimeBy(3_000); runCurrent()
        assertEquals(32.0, m.readings.value.cpu.value!!, 0.0)
        assertEquals(0L, m.readings.value.cpu.updatedAtMs)
        assertTrue(m.readings.value.cpu.failed); assertTrue(m.readings.value.cpu.stale)
        assertEquals(49.0, m.readings.value.memory.value!!, 0.0)
        assertFalse(m.readings.value.memory.failed); m.close()
    }

    @Test fun initialFailureIsUnknownNotZero() = runTest {
        val m = monitor({ _, _, _, _ -> throw IllegalStateException("offline") })
        m.update("a", true, true, true, true); runCurrent()
        assertNull(m.readings.value.cpu.value); assertTrue(m.readings.value.cpu.failed); m.close()
    }

    @Test fun genuineZeroClearsPreviousFailure() = runTest {
        var round = 0
        val m = monitor({ _, _, _, _ -> if (round++ == 0) DashboardResourceUsageResult() else DashboardResourceUsageResult(0.0, 0.0) })
        m.update("a", true, true, true, true); runCurrent()
        advanceTimeBy(3_000); runCurrent()
        assertEquals(0.0, m.readings.value.cpu.value!!, 0.0)
        assertFalse(m.readings.value.cpu.failed); assertFalse(m.readings.value.cpu.stale); m.close()
    }

    @Test fun invalidNumbersAreFailuresAndKeepPreviousReading() = runTest {
        var round = 0
        val m = monitor({ _, _, _, _ -> if (round++ == 0) DashboardResourceUsageResult(7.0, 8.0) else DashboardResourceUsageResult(Double.NaN, 100.01) })
        m.update("a", true, true, true, true); runCurrent()
        advanceTimeBy(3_000); runCurrent()
        assertEquals(7.0, m.readings.value.cpu.value!!, 0.0)
        assertEquals(8.0, m.readings.value.memory.value!!, 0.0)
        assertTrue(m.readings.value.cpu.failed); assertTrue(m.readings.value.memory.failed); m.close()
    }

    @Test fun newSessionAndLogoutClearReadingsSynchronously() = runTest {
        val m = monitor({ _, _, _, _ -> DashboardResourceUsageResult(11.0, 12.0) })
        m.update("a", true, true, true, true); runCurrent()
        m.update("b", false, false, true, true)
        assertNull(m.readings.value.cpu.value)
        m.update("b", true, true, true, true); runCurrent()
        assertNotNull(m.readings.value.cpu.value)
        m.update(null, true, true, true, true); assertNull(m.readings.value.cpu.value); m.close()
    }

    @Test fun invalidSessionDoesNotReadNetwork() = runTest {
        var calls = 0
        val m = monitor({ _, _, _, _ -> calls++; DashboardResourceUsageResult() }, { false })
        m.update("old", true, true, true, true); runCurrent()
        assertEquals(0, calls); m.close()
    }

    @Test fun sessionInvalidatedDuringReadCannotPublish() = runTest {
        var valid = true
        val response = CompletableDeferred<DashboardResourceUsageResult>()
        val m = monitor({ _, _, _, _ -> response.await() }, { valid })
        m.update("a", true, true, true, true); runCurrent()
        valid = false; response.complete(DashboardResourceUsageResult(70.0, 80.0)); runCurrent()
        assertNull(m.readings.value.cpu.value); m.close()
    }

    @Test fun manualRefreshInvalidatesLateNonCooperativeResultWithoutOverlap() = runTest {
        val response = CompletableDeferred<Unit>()
        var calls = 0; var inFlight = 0; var maxInFlight = 0
        val m = monitor({ _, _, _, _ ->
            val round = ++calls
            inFlight++; maxInFlight = maxOf(maxInFlight, inFlight)
            try {
                if (round == 1) withContext(NonCancellable) { response.await() }
                DashboardResourceUsageResult(round.toDouble(), round.toDouble())
            } finally { inFlight-- }
        })
        m.update("a", true, true, true, true); runCurrent()
        m.update("a", true, true, true, true, refreshRevision = 1); runCurrent()
        assertEquals(1, calls); assertNull(m.readings.value.cpu.value)
        response.complete(Unit); runCurrent()
        assertEquals(2, calls); assertEquals(1, maxInFlight)
        assertEquals(2.0, m.readings.value.cpu.value!!, 0.0); m.close()
    }

    @Test fun oldSessionResultIsDiscardedAndNewSessionRuns() = runTest {
        val response = CompletableDeferred<Unit>()
        val m = monitor({ session, _, _, _ ->
            if (session == "a") withContext(NonCancellable) { response.await() }
            DashboardResourceUsageResult(if (session == "a") 99.0 else 3.0, 4.0)
        })
        m.update("a", true, true, true, true); runCurrent()
        m.update("b", true, true, true, true); runCurrent()
        response.complete(Unit); runCurrent()
        assertEquals(3.0, m.readings.value.cpu.value!!, 0.0); m.close()
    }

    @Test fun timeoutKeepsLastSuccessAndThenRetries() = runTest {
        var calls = 0; var cancelled = false
        val m = monitor({ _, _, _, _ ->
            if (++calls == 1) DashboardResourceUsageResult(17.0, 18.0)
            else try { awaitCancellation() } finally { cancelled = true }
        })
        m.update("a", true, true, true, true); runCurrent()
        advanceTimeBy(10_000); runCurrent()
        assertTrue(cancelled); assertTrue(m.readings.value.cpu.failed)
        assertEquals(17.0, m.readings.value.cpu.value!!, 0.0)
        advanceTimeBy(2_999); runCurrent(); assertEquals(2, calls)
        advanceTimeBy(1); runCurrent(); assertEquals(3, calls); m.close()
    }

    @Test fun closeCancelsAndCannotBeRestartedByLateLifecycleCallback() = runTest {
        var calls = 0
        val m = monitor({ _, _, _, _ -> calls++; DashboardResourceUsageResult(1.0, 2.0) })
        m.update("a", true, true, true, true); runCurrent(); m.close()
        m.update("a", true, true, true, true, refreshRevision = 1)
        advanceTimeBy(20_000); runCurrent(); assertEquals(1, calls)
        assertTrue(m.readings.value.cpu.stale)
    }

    @Test fun slowRequestsDoNotOverlapAndDelayAfterCompletion() = runTest {
        val times = mutableListOf<Long>()
        val m = monitor({ _, _, _, _ -> times += testScheduler.currentTime; delay(2_000); DashboardResourceUsageResult(1.0, 2.0) })
        m.update("a", true, true, true, true); runCurrent()
        advanceTimeBy(4_999); runCurrent(); assertEquals(listOf(0L), times)
        advanceTimeBy(1); runCurrent(); assertEquals(listOf(0L, 5_000L), times); m.close()
    }
}
