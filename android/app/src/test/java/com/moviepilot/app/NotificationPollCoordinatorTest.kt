package com.moviepilot.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.*
import org.junit.Test

/** 真实协程回归：单飞、30 秒边界、会话换代、关闭开关及取消后的迟到结果。 */
class NotificationPollCoordinatorTest {
    @Test fun foregroundServiceAndWorkerShareOneThirtySecondWindow() = runBlocking {
        val f = Fixture()
        assertEquals(1, f.poll())
        repeat(3) { assertEquals(0, f.poll()) }
        f.now = 29_999
        assertEquals(0, f.poll())
        f.now = 30_000
        assertEquals(1, f.poll())
        assertEquals(2, f.fetches)
        assertEquals(2, f.commits)
    }

    @Test fun concurrentEntrypointsDoNotQueueDuplicateNetworkCalls() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val f = Fixture().apply { beforeFetch = { gate.await() } }
        val first = async(start = CoroutineStart.UNDISPATCHED) { f.poll() }
        val rest = List(5) { async(start = CoroutineStart.UNDISPATCHED) { f.poll() } }
        gate.complete(Unit)
        assertEquals(1, first.await())
        rest.forEach { assertEquals(0, it.await()) }
        assertEquals(1, f.fetches)
        assertEquals(1, f.commits)
    }

    @Test fun newAuthenticationGenerationCanPollImmediatelyEvenForSameAccount() = runBlocking {
        val f = Fixture()
        assertEquals(1, f.poll())
        f.session = Any()
        assertEquals(1, f.poll())
        assertEquals(2, f.fetches)
    }

    @Test fun logoutWhileResponseIsInFlightCannotCommitWatermarkOrNotification() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val f = Fixture().apply { beforeFetch = { gate.await() } }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { f.poll() }
        f.session = null
        gate.complete(Unit)
        assertEquals(0, pending.await())
        assertEquals(0, f.commits)
    }

    @Test fun switchingServerOrReloggingDiscardsOldSuccessfulResponse() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val f = Fixture().apply { beforeFetch = { gate.await() } }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { f.poll() }
        f.session = Any()
        gate.complete(Unit)
        assertEquals(0, pending.await())
        assertEquals(0, f.commits)
        f.beforeFetch = {}
        assertEquals(1, f.poll())
    }

    @Test fun disablingNotificationsDuringFetchDiscardsResult() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val f = Fixture().apply { beforeFetch = { gate.await() } }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { f.poll() }
        f.enabled = false
        gate.complete(Unit)
        assertEquals(0, pending.await())
        assertEquals(0, f.commits)
    }

    @Test fun cancellationAfterBlockingFetchDiscardsResultAndReleasesWindow() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val f = Fixture().apply { beforeFetch = { withContext(NonCancellable) { gate.await() } } }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { f.poll() }
        pending.cancel()
        gate.complete(Unit)
        pending.join()
        assertTrue(pending.isCancelled)
        assertEquals(0, f.commits)
        f.beforeFetch = {}
        assertEquals(1, f.poll())
    }

    @Test fun failedFetchDoesNotCommitAndIsRetriedAtNextWindow() = runBlocking {
        val f = Fixture().apply { result = null }
        assertEquals(0, f.poll())
        assertEquals(0, f.commits)
        assertEquals(0, f.poll())
        assertEquals(1, f.fetches)
        f.now = 30_000
        f.result = "fresh"
        assertEquals(1, f.poll())
    }

    @Test fun missingAuthenticationOrDisabledSyncNeverFetches() = runBlocking {
        val f = Fixture().apply { enabled = false }
        assertEquals(0, f.poll())
        f.enabled = true
        f.session = null
        assertEquals(0, f.poll())
        assertEquals(0, f.fetches)
    }

    @Test fun ownershipHasNoBackgroundPollingWithoutEligibility() {
        assertEquals(NotificationPollOwner.None, notificationPollOwner(false, true, false))
        assertEquals(NotificationPollOwner.None, notificationPollOwner(true, false, false))
        assertEquals(NotificationPollOwner.Foreground, notificationPollOwner(true, true, true))
        assertEquals(NotificationPollOwner.KeepAlive, notificationPollOwner(true, true, false))
    }

    private class Fixture {
        var now = 0L
        var session: Any? = Any()
        var enabled = true
        var fetches = 0
        var commits = 0
        var result: String? = "fresh"
        var beforeFetch: suspend () -> Unit = {}
        private val coordinator = NotificationPollCoordinator(nowMs = { now })
        suspend fun poll(): Int {
            val captured = session
            return coordinator.poll(
                session = captured,
                isCurrent = { captured === session },
                isEnabled = { enabled },
                fetch = { fetches++; beforeFetch(); result },
                commit = { commits++; 1 },
            )
        }
    }
}
