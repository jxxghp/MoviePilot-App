package com.moviepilot.app

import com.moviepilot.feature.settings.AppReleaseInfo
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证自动检查在途跳过、短冷却、失败退避以及开关、取消和通知水位边界。 */
class AutomaticAppUpdateCheckerTest {
    @Test
    fun disabledChecksDoNotFetchOrNotify() = runBlocking {
        val fixture = Fixture().apply { enabled = false }
        fixture.checker.check()
        assertEquals(0, fixture.fetches)
        assertEquals(0, fixture.notifications)
        assertEquals(null, fixture.lastNotified)
    }

    @Test
    fun successfulChecksCoolDownForFiveMinutesWithoutExtendingOnSkippedTriggers() = runBlocking {
        val fixture = Fixture()
        fixture.checker.check()
        fixture.now = 299_999L
        repeat(3) { fixture.checker.check() }
        assertEquals(1, fixture.fetches)
        fixture.now = 300_000L
        fixture.checker.check()
        assertEquals(2, fixture.fetches)
        assertEquals(1, fixture.notifications)
        assertEquals("2.0.19", fixture.lastNotified)
    }

    @Test
    fun currentAndOlderReleasesDoNotNotify() = runBlocking {
        val fixture = Fixture()
        fixture.release = fixture.release.copy(version = "2.0.18")
        fixture.checker.check()
        fixture.now += 300_000L
        fixture.release = fixture.release.copy(version = "2.0.17")
        fixture.checker.check()
        assertEquals(2, fixture.fetches)
        assertEquals(0, fixture.notifications)
        assertEquals(null, fixture.lastNotified)
    }

    @Test
    fun persistedNotificationStillFetchesButDoesNotNotifyAgain() = runBlocking {
        val fixture = Fixture().apply { lastNotified = "2.0.19" }
        fixture.checker.check()
        assertEquals(1, fixture.fetches)
        assertEquals(0, fixture.notifications)
    }

    @Test
    fun newerReleaseCanNotifyAfterPreviouslyNotifiedVersion() = runBlocking {
        val fixture = Fixture().apply { lastNotified = "2.0.19" }
        fixture.release = fixture.release.copy(version = "2.0.20")
        fixture.checker.check()
        assertEquals(1, fixture.notifications)
        assertEquals("2.0.20", fixture.lastNotified)
    }

    @Test
    fun failedNotificationDoesNotAdvanceWatermarkAndCanRetry() = runBlocking {
        val fixture = Fixture().apply { notificationAllowed = false }
        fixture.checker.check()
        assertEquals(null, fixture.lastNotified)
        fixture.notificationAllowed = true
        fixture.now += 300_000L
        fixture.checker.check()
        assertEquals(2, fixture.fetches)
        assertEquals(2, fixture.notifications)
        assertEquals("2.0.19", fixture.lastNotified)
    }

    @Test
    fun disablingDuringFetchPreventsLateNotification() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val fixture = Fixture().apply { beforeFetch = { gate.await() } }
        val check = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        fixture.enabled = false
        gate.complete(Unit)
        check.await()
        assertEquals(1, fixture.fetches)
        assertEquals(0, fixture.notifications)
        assertEquals(null, fixture.lastNotified)
    }

    @Test
    fun inFlightForegroundAndBackgroundChecksReturnImmediatelyWithoutQueueing() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val fixture = Fixture().apply { beforeFetch = { gate.await() } }
        val foreground = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        val skipped = List(20) {
            async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        }
        assertTrue(skipped.all { it.isCompleted })
        assertEquals(1, fixture.fetches)
        gate.complete(Unit)
        foreground.await()
        skipped.forEach { it.await() }
        assertEquals(1, fixture.fetches)
        assertEquals(1, fixture.notifications)
        assertEquals("2.0.19", fixture.lastNotified)
    }

    @Test
    fun disablingDuringInFlightAndSkippedCheckPreventsNotification() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val fixture = Fixture().apply { beforeFetch = { gate.await() } }
        val foreground = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        val background = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        fixture.enabled = false
        gate.complete(Unit)
        foreground.await()
        background.await()
        assertEquals(1, fixture.fetches)
        assertEquals(0, fixture.notifications)
    }

    @Test
    fun cancelledCheckCannotNotifyEvenIfFetchCompletesAndReleasesLock() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val fixture = Fixture().apply {
            beforeFetch = { withContext(NonCancellable) { gate.await() } }
        }
        val check = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        check.cancel()
        gate.complete(Unit)
        check.join()
        assertTrue(check.isCancelled)
        assertEquals(0, fixture.notifications)
        assertEquals(null, fixture.lastNotified)
        fixture.checker.check()
        assertEquals(2, fixture.fetches)
        assertEquals(1, fixture.notifications)
    }

    @Test
    fun networkFailuresBackOffExponentiallyUpToFifteenMinutesThenSuccessResetsDelay() = runBlocking {
        val fixture = Fixture().apply { beforeFetch = { throw IOException("offline") } }
        val delays = listOf(60_000L, 120_000L, 240_000L, 480_000L, 900_000L, 900_000L)
        delays.forEachIndexed { index, delay ->
            try {
                fixture.checker.check()
                throw AssertionError("Expected network failure")
            } catch (_: IOException) {
                // 失败由入口静默处理或 WorkManager 重试，检查器只维护退避。
            }
            assertEquals(index + 1, fixture.fetches)
            fixture.now += delay - 1
            fixture.checker.check()
            assertEquals(index + 1, fixture.fetches)
            fixture.now++
        }
        fixture.beforeFetch = {}
        fixture.checker.check()
        assertEquals(7, fixture.fetches)
        assertEquals(1, fixture.notifications)
        fixture.now += 300_000L
        fixture.beforeFetch = { throw IOException("offline again") }
        try {
            fixture.checker.check()
            throw AssertionError("Expected network failure")
        } catch (_: IOException) {
            // 成功后失败退避恢复为一分钟。
        }
        fixture.now += 60_000L
        fixture.beforeFetch = {}
        fixture.checker.check()
        assertEquals(9, fixture.fetches)
    }

    @Test
    fun cooldownStartsAfterRequestCompletesRatherThanWhenItStarts() = runBlocking {
        val fixture = Fixture().apply { beforeFetch = { now += 90_000L } }
        fixture.checker.check()
        fixture.now = 389_999L
        fixture.checker.check()
        assertEquals(1, fixture.fetches)
        fixture.now = 390_000L
        fixture.checker.check()
        assertEquals(2, fixture.fetches)
    }

    @Test
    fun cancelledBlockingFetchThrowingIOExceptionDoesNotStartFailureBackoff() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val fixture = Fixture().apply {
            beforeFetch = {
                withContext(NonCancellable) { gate.await() }
                throw IOException("connection closed after cancellation")
            }
        }
        val check = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        check.cancel()
        gate.complete(Unit)
        check.join()
        assertTrue(check.isCancelled)
        fixture.beforeFetch = {}
        fixture.checker.check()
        assertEquals(2, fixture.fetches)
        assertEquals(1, fixture.notifications)
    }

    @Test
    fun disabledTriggerDoesNotStartCooldown() = runBlocking {
        val fixture = Fixture().apply { enabled = false }
        fixture.checker.check()
        fixture.enabled = true
        fixture.checker.check()
        assertEquals(1, fixture.fetches)
    }

    private class Fixture {
        var enabled = true
        var now = 0L
        var fetches = 0
        var notifications = 0
        var notificationAllowed = true
        var lastNotified: String? = null
        var beforeFetch: suspend () -> Unit = {}
        var release = AppReleaseInfo("2.0.19", "notes", "", "", "", "")
        val checker = AutomaticAppUpdateChecker(
            isEnabled = { enabled },
            currentVersion = { "2.0.18" },
            fetchLatestRelease = {
                fetches++
                beforeFetch()
                release
            },
            lastNotifiedVersion = { lastNotified },
            postNotification = {
                notifications++
                notificationAllowed
            },
            recordNotifiedVersion = { lastNotified = it },
            nowMs = { now },
        )
    }
}
