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
    /** 前台、服务和 Worker 在同一 30 秒窗口内只拉取并提交一次。 */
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

    /** 并发入口等待同一轮拉取后直接退出，不再排队重复请求。 */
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

    /** 同账号重新认证产生新代次，可立即同步而不沿用旧窗口。 */
    @Test fun newAuthenticationGenerationCanPollImmediatelyEvenForSameAccount() = runBlocking {
        val f = Fixture()
        assertEquals(1, f.poll())
        f.session = Any()
        assertEquals(1, f.poll())
        assertEquals(2, f.fetches)
    }

    /** 拉取期间登出后丢弃响应，不提交通知或增量水位。 */
    @Test fun logoutWhileResponseIsInFlightCannotCommitWatermarkOrNotification() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val f = Fixture().apply { beforeFetch = { gate.await() } }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { f.poll() }
        f.session = null
        gate.complete(Unit)
        assertEquals(0, pending.await())
        assertEquals(0, f.commits)
    }

    /** 切换实例或重登使在途结果失效，新会话仍可立即拉取。 */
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

    /** 拉取期间关闭同步开关后，即使请求成功也不得提交。 */
    @Test fun disablingNotificationsDuringFetchDiscardsResult() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val f = Fixture().apply { beforeFetch = { gate.await() } }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { f.poll() }
        f.enabled = false
        gate.complete(Unit)
        assertEquals(0, pending.await())
        assertEquals(0, f.commits)
    }

    /** 生命周期取消可丢弃不可中断拉取的迟到结果，并释放下一入口的窗口。 */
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

    /** 无有效拉取结果时不提交，同一窗口不重试，下一窗口恢复同步。 */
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

    /** 未认证或关闭同步时不得发起网络请求。 */
    @Test fun missingAuthenticationOrDisabledSyncNeverFetches() = runBlocking {
        val f = Fixture().apply { enabled = false }
        assertEquals(0, f.poll())
        f.enabled = true
        f.session = null
        assertEquals(0, f.poll())
        assertEquals(0, f.fetches)
    }

    /** 资格不足时无轮询所有者，满足资格后由前后台状态决定接管方。 */
    @Test fun ownershipHasNoBackgroundPollingWithoutEligibility() {
        assertEquals(NotificationPollOwner.None, notificationPollOwner(false, true, false))
        assertEquals(NotificationPollOwner.None, notificationPollOwner(true, false, false))
        assertEquals(NotificationPollOwner.Foreground, notificationPollOwner(true, true, true))
        assertEquals(NotificationPollOwner.KeepAlive, notificationPollOwner(true, true, false))
    }

    /** 注入时钟、认证代次和拉取闸门，使用生产协调器验证时序。 */
    private class Fixture {
        var now = 0L
        var session: Any? = Any()
        var enabled = true
        var fetches = 0
        var commits = 0
        var result: String? = "fresh"
        var beforeFetch: suspend () -> Unit = {}
        private val coordinator = NotificationPollCoordinator(nowMs = { now })
        /** 固定调用时的会话，并分别统计真实拉取与提交次数。 */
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
