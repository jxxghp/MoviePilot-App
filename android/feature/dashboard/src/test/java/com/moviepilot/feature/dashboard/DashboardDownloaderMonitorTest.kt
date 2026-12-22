package com.moviepilot.feature.dashboard

import com.moviepilot.rustbridge.DashboardDownloaderUsageResult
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

/** 下载器与 CPU/内存共用的门控、字段新鲜度和会话隔离回归。 */
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class DashboardDownloaderMonitorTest {
    private fun TestScope.monitor(
        current: (String) -> Boolean = { true },
        fetch: suspend (String, Boolean, Boolean, Boolean) -> DashboardResourceUsageResult,
    ) = DashboardResourceMonitor(backgroundScope, fetch, current, { testScheduler.currentTime })

    private fun result(download: Double? = 1024.0, upload: Double? = 2048.0, total: Double? = 4096.0) =
        DashboardResourceUsageResult(downloader = DashboardDownloaderUsageResult(download, upload, total))

    private fun DashboardResourceMonitor<String>.target(
        session: String? = "a", visible: Boolean = true, foreground: Boolean = true,
        enabled: Boolean = true, revision: Int = 0,
    ) = update(session, visible, foreground, includeCpu = false, includeMemory = false,
        refreshRevision = revision, includeDownloader = enabled)

    @Test fun downloaderAlonePollsImmediatelyAndThreeSecondsAfterCompletion() = runTest {
        val times = mutableListOf<Long>()
        val m = monitor { _, cpu, memory, downloader ->
            assertFalse(cpu); assertFalse(memory); assertTrue(downloader)
            times += testScheduler.currentTime; result()
        }
        m.target(); runCurrent()
        assertEquals(listOf(0L), times)
        assertEquals(1024.0, m.readings.value.downloadSpeed.value!!, 0.0)
        assertFalse(m.readings.value.downloadSpeed.stale)
        assertNull(m.readings.value.cpu.value)
        advanceTimeBy(2_999); runCurrent(); assertEquals(1, times.size)
        advanceTimeBy(1); runCurrent(); assertEquals(listOf(0L, 3_000L), times)
        m.close()
    }

    @Test fun hiddenBackgroundAndDisabledDownloaderNeverPoll() = runTest {
        var calls = 0
        val m = monitor { _, _, _, _ -> calls++; result() }
        m.target(visible = false); advanceTimeBy(20_000); runCurrent()
        m.target(foreground = false); advanceTimeBy(20_000); runCurrent()
        m.target(enabled = false); advanceTimeBy(20_000); runCurrent()
        assertEquals(0, calls)
        m.target(); runCurrent(); assertEquals(1, calls)
        repeat(3) { m.target(); runCurrent() }; assertEquals(1, calls)
        m.close()
    }

    @Test fun partialFailurePreservesOnlyFailedFieldsAndTheirSuccessTimes() = runTest {
        var round = 0
        val m = monitor { _, _, _, _ ->
            if (round++ == 0) result() else result(null, 0.0, null)
        }
        m.target(); runCurrent(); advanceTimeBy(3_000); runCurrent()
        val s = m.readings.value
        assertEquals(1024.0, s.downloadSpeed.value!!, 0.0)
        assertEquals(0L, s.downloadSpeed.updatedAtMs)
        assertTrue(s.downloadSpeed.failed); assertTrue(s.downloadSpeed.stale)
        assertEquals(0.0, s.uploadSpeed.value!!, 0.0)
        assertEquals(3_000L, s.uploadSpeed.updatedAtMs)
        assertFalse(s.uploadSpeed.failed); assertFalse(s.uploadSpeed.stale)
        assertEquals(4096.0, s.totalDownloadBytes.value!!, 0.0)
        assertEquals(0L, s.totalDownloadBytes.updatedAtMs)
        assertTrue(s.totalDownloadBytes.failed)
        m.close()
    }

    @Test fun failedDownloaderDoesNotOverwriteSuccessfulCpuOrMemory() = runTest {
        var round = 0
        val m = monitor { _, _, _, _ ->
            if (round++ == 0) result().copy(cpuPercent = 10.0, memoryPercent = 20.0)
            else DashboardResourceUsageResult(11.0, 21.0)
        }
        m.update("a", true, true, true, true, includeDownloader = true); runCurrent()
        advanceTimeBy(3_000); runCurrent()
        assertEquals(11.0, m.readings.value.cpu.value!!, 0.0)
        assertFalse(m.readings.value.cpu.failed)
        assertEquals(21.0, m.readings.value.memory.value!!, 0.0)
        assertTrue(m.readings.value.downloadSpeed.failed)
        assertEquals(1024.0, m.readings.value.downloadSpeed.value!!, 0.0)
        m.close()
    }

    @Test fun missingInvalidAndThrownValuesNeverTurnIntoZero() = runTest {
        var round = 0
        val m = monitor { _, _, _, _ ->
            when (round++) {
                0 -> throw IllegalStateException("synthetic offline")
                1 -> result(-1.0, Double.NaN, Double.POSITIVE_INFINITY)
                else -> result(0.0, 0.0, 0.0)
            }
        }
        m.target(); runCurrent()
        assertNull(m.readings.value.downloadSpeed.value); assertTrue(m.readings.value.downloadSpeed.failed)
        advanceTimeBy(3_000); runCurrent()
        assertNull(m.readings.value.downloadSpeed.value)
        assertNull(m.readings.value.uploadSpeed.value)
        assertNull(m.readings.value.totalDownloadBytes.value)
        advanceTimeBy(3_000); runCurrent()
        listOf(m.readings.value.downloadSpeed, m.readings.value.uploadSpeed, m.readings.value.totalDownloadBytes).forEach {
            assertEquals(0.0, it.value!!, 0.0); assertFalse(it.failed); assertFalse(it.stale)
        }
        m.close()
    }

    @Test fun byteMetricsAreNotCappedAtOneHundred() = runTest {
        val m = monitor { _, _, _, _ -> result(1e308, 2e8, 3e12) }
        m.target(); runCurrent()
        assertEquals(1e308, m.readings.value.downloadSpeed.value!!, 0.0)
        assertEquals(3e12, m.readings.value.totalDownloadBytes.value!!, 0.0)
        assertFalse(m.readings.value.downloadSpeed.failed)
        m.close()
    }

    @Test fun disablingPausesCancelsAndReenablingRefreshesImmediately() = runTest {
        var calls = 0; var cancelled = false
        val m = monitor { _, _, _, _ ->
            if (++calls == 1) result() else try { awaitCancellation() } finally { cancelled = true }
        }
        m.target(); runCurrent(); advanceTimeBy(3_000); runCurrent()
        m.target(enabled = false); runCurrent(); assertTrue(cancelled)
        assertEquals(1024.0, m.readings.value.downloadSpeed.value!!, 0.0)
        assertTrue(m.readings.value.downloadSpeed.stale)
        assertTrue(m.readings.value.uploadSpeed.stale)
        assertTrue(m.readings.value.totalDownloadBytes.stale)
        advanceTimeBy(20_000); runCurrent(); assertEquals(2, calls)
        m.target(); runCurrent(); assertEquals(3, calls)
        m.close()
    }

    @Test fun backgroundCancelsDownloaderAndResumeDoesNotWaitForInterval() = runTest {
        var calls = 0; var cancelled = 0
        val m = monitor { _, _, _, _ ->
            calls++; try { awaitCancellation() } finally { cancelled++ }
        }
        m.target(); runCurrent()
        m.target(foreground = false); runCurrent()
        assertEquals(1, cancelled)
        advanceTimeBy(20_000); runCurrent(); assertEquals(1, calls)
        m.target(); runCurrent(); assertEquals(2, calls)
        m.close(); runCurrent(); assertEquals(2, cancelled)
    }

    @Test fun newSessionLogoutAndForeignSessionClearDownloaderReadings() = runTest {
        var calls = 0
        val m = monitor(current = { it != "foreign" }) { _, _, _, _ -> calls++; result() }
        m.target(); runCurrent(); assertNotNull(m.readings.value.downloadSpeed.value)
        m.target(session = "b", visible = false)
        assertNull(m.readings.value.downloadSpeed.value)
        assertNull(m.readings.value.uploadSpeed.value)
        assertNull(m.readings.value.totalDownloadBytes.value)
        m.target(session = "b"); runCurrent(); assertEquals(2, calls)
        m.target(session = "foreign"); runCurrent(); assertEquals(2, calls)
        assertNull(m.readings.value.downloadSpeed.value)
        m.target(session = null); assertNull(m.readings.value.downloadSpeed.value)
        m.close()
    }

    @Test fun lateOldSessionResultCannotPublishDownloaderValues() = runTest {
        val release = CompletableDeferred<Unit>()
        val m = monitor { session, _, _, _ ->
            if (session == "a") withContext(NonCancellable) { release.await() }
            result(if (session == "a") 99.0 else 3.0)
        }
        m.target(); runCurrent(); m.target(session = "b"); runCurrent()
        assertNull(m.readings.value.downloadSpeed.value)
        release.complete(Unit); runCurrent()
        assertEquals(3.0, m.readings.value.downloadSpeed.value!!, 0.0)
        m.close()
    }

    @Test fun manualRefreshRejectsLateRoundWithoutOverlappingCalls() = runTest {
        val release = CompletableDeferred<Unit>()
        var calls = 0; var inFlight = 0; var maxInFlight = 0
        val m = monitor { _, _, _, _ ->
            val round = ++calls; inFlight++; maxInFlight = maxOf(maxInFlight, inFlight)
            try {
                if (round == 1) withContext(NonCancellable) { release.await() }
                result(round.toDouble())
            } finally { inFlight-- }
        }
        m.target(); runCurrent(); m.target(revision = 1); runCurrent()
        assertEquals(1, calls); release.complete(Unit); runCurrent()
        assertEquals(2, calls); assertEquals(1, maxInFlight)
        assertEquals(2.0, m.readings.value.downloadSpeed.value!!, 0.0)
        m.close()
    }

    @Test fun slowDownloaderWaitsThreeSecondsFromCompletion() = runTest {
        val times = mutableListOf<Long>()
        val m = monitor { _, _, _, _ -> times += testScheduler.currentTime; delay(2_000); result() }
        m.target(); runCurrent()
        advanceTimeBy(4_999); runCurrent(); assertEquals(listOf(0L), times)
        advanceTimeBy(1); runCurrent(); assertEquals(listOf(0L, 5_000L), times)
        m.close()
    }

    @Test fun timeoutRetainsSuccessAndCloseCannotRestart() = runTest {
        var calls = 0; var cancelled = false
        val m = monitor { _, _, _, _ ->
            if (++calls == 1) result() else try { awaitCancellation() } finally { cancelled = true }
        }
        m.target(); runCurrent(); advanceTimeBy(10_000); runCurrent()
        assertTrue(cancelled); assertEquals(1024.0, m.readings.value.downloadSpeed.value!!, 0.0)
        assertEquals(0L, m.readings.value.downloadSpeed.updatedAtMs)
        assertTrue(m.readings.value.downloadSpeed.failed)
        advanceTimeBy(2_999); runCurrent(); assertEquals(2, calls)
        advanceTimeBy(1); runCurrent(); assertEquals(3, calls)
        m.close(); m.target(revision = 10); advanceTimeBy(20_000); runCurrent()
        assertEquals(3, calls); assertTrue(m.readings.value.downloadSpeed.stale)
    }
}
