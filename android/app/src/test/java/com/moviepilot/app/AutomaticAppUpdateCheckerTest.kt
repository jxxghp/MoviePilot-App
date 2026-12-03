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

/** 验证每次前台触发均联网、前后台通知去重与关闭开关和取消的边界。 */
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
    fun everyForegroundTriggerFetchesWithoutDailyThrottle() = runBlocking {
        val fixture = Fixture()
        repeat(3) { fixture.checker.check() }
        assertEquals(3, fixture.fetches)
        assertEquals(1, fixture.notifications)
        assertEquals("2.0.19", fixture.lastNotified)
    }

    @Test
    fun currentAndOlderReleasesDoNotNotify() = runBlocking {
        val fixture = Fixture()
        fixture.release = fixture.release.copy(version = "2.0.18")
        fixture.checker.check()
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
    fun foregroundAndBackgroundChecksSerializeAndNotifyOnlyOnce() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val fixture = Fixture().apply { beforeFetch = { gate.await() } }
        val foreground = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        val background = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        assertEquals(1, fixture.fetches)
        gate.complete(Unit)
        foreground.await()
        background.await()
        assertEquals(2, fixture.fetches)
        assertEquals(1, fixture.notifications)
        assertEquals("2.0.19", fixture.lastNotified)
    }

    @Test
    fun queuedCheckRechecksSwitchBeforeFetching() = runBlocking {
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
    fun networkFailureReleasesLockForNextForegroundRetry() = runBlocking {
        val fixture = Fixture().apply { beforeFetch = { throw IOException("offline") } }
        try {
            fixture.checker.check()
            throw AssertionError("Expected network failure")
        } catch (_: IOException) {
            // 调度入口决定静默忽略或后台重试；检查器不吞异常。
        }
        assertEquals(null, fixture.lastNotified)
        fixture.beforeFetch = {}
        fixture.checker.check()
        assertEquals(2, fixture.fetches)
        assertEquals(1, fixture.notifications)
    }

    private class Fixture {
        var enabled = true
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
        )
    }
}
