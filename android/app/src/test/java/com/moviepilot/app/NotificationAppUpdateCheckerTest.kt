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
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证通知仅路由客户端手动可信查询，绕过自动冷却和水位但不会自动下载。 */
class NotificationAppUpdateCheckerTest {
    @Test
    fun routeRecognizesOnlyExplicitUpdateAction() {
        assertTrue(AppUpdateNotificationRoute.isUpdateRequest(AppUpdateNotificationRoute.ACTION_CHECK_UPDATE))
        listOf(null, "", "android.intent.action.VIEW", "/settings", "moviepilot://update", "https://github.com/release").forEach {
            assertFalse(AppUpdateNotificationRoute.isUpdateRequest(it))
        }
    }

    @Test
    fun clickAlwaysFetchesTrustedMetadataAndManualSameVersionCanPromptAgain() = runBlocking {
        val fixture = Fixture()
        assertTrue(fixture.checker.check())
        assertTrue(fixture.checker.check())
        assertEquals(2, fixture.fetches)
        assertEquals(listOf(fixture.release, fixture.release), fixture.prompts)
        assertTrue(fixture.messages.isEmpty())
    }

    @Test
    fun automaticDisabledAndForegroundWatermarkDoNotBlockNotificationManualCheck() = runBlocking {
        var now = 0L
        var lastForeground: String? = null
        var automaticFetches = 0
        var enabled = true
        val fixture = Fixture()
        val automatic = AutomaticAppUpdateChecker(
            isEnabled = { enabled },
            currentVersion = { "2.0.18" },
            fetchLatestRelease = { automaticFetches++; fixture.release },
            lastNotifiedVersion = { null },
            postNotification = { throw AssertionError("Foreground cannot notify") },
            recordNotifiedVersion = {},
            nowMs = { now },
            isForeground = { true },
            lastForegroundPromptVersion = { lastForeground },
            requestForegroundPrompt = { _, _, onShown -> onShown(); true },
            recordForegroundPromptVersion = { lastForeground = it },
        )
        automatic.check()
        assertEquals("2.0.19", lastForeground)
        now++
        automatic.check()
        assertEquals(1, automaticFetches)
        enabled = false
        automatic.invalidateAutomaticRequests()
        assertTrue(fixture.checker.check())
        assertEquals(1, fixture.fetches)
        assertEquals(listOf(fixture.release), fixture.prompts)
    }

    @Test
    fun currentOrOlderReleaseReportsVisibleResultWithoutPrompt() = runBlocking {
        val fixture = Fixture()
        fixture.release = fixture.release.copy(version = "2.0.18")
        assertTrue(fixture.checker.check())
        fixture.release = fixture.release.copy(version = "2.0.17")
        assertTrue(fixture.checker.check())
        assertTrue(fixture.prompts.isEmpty())
        assertEquals(2, fixture.messages.size)
        assertTrue(fixture.messages.all { it.contains("当前已是最新版本") })
    }

    @Test
    fun networkOrPersistedRateLimitErrorsAreVisibleAndNotSilentlyRetried() = runBlocking {
        val fixture = Fixture().apply { beforeFetch = { throw IOException("GitHub 限流，请稍后重试") } }
        assertTrue(fixture.checker.check())
        assertEquals(1, fixture.fetches)
        assertTrue(fixture.prompts.isEmpty())
        assertEquals(1, fixture.messages.size)
        assertTrue(fixture.messages.single().contains("检查更新失败"))
    }

    @Test
    fun proxyDetailsFromNetworkExceptionAreNotShown() = runBlocking {
        val fixture = Fixture().apply { beforeFetch = { throw IOException("proxy host update-proxy.invalid refused") } }
        assertTrue(fixture.checker.check())
        assertFalse(fixture.messages.single().contains("update-proxy.invalid"))
    }

    @Test
    fun inFlightNotificationClicksReturnImmediatelyRatherThanQueueing() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val fixture = Fixture().apply { beforeFetch = { gate.await() } }
        val first = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        val duplicates = List(10) { async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() } }
        assertTrue(duplicates.all { it.isCompleted })
        duplicates.forEach { assertFalse(it.await()) }
        gate.complete(Unit)
        assertTrue(first.await())
        assertEquals(1, fixture.fetches)
        assertEquals(1, fixture.prompts.size)
    }

    @Test
    fun cancelledBlockingFetchDoesNotLateDeliverAndReleasesInFlightLock() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val fixture = Fixture().apply { beforeFetch = { withContext(NonCancellable) { gate.await() } } }
        val click = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        click.cancel()
        gate.complete(Unit)
        click.join()
        assertTrue(click.isCancelled)
        assertTrue(fixture.prompts.isEmpty())
        assertTrue(fixture.messages.isEmpty())
        fixture.beforeFetch = {}
        assertTrue(fixture.checker.check())
        assertEquals(2, fixture.fetches)
        assertEquals(1, fixture.prompts.size)
    }

    @Test
    fun cancelledBlockingFetchIOExceptionCannotReportLateError() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val fixture = Fixture().apply {
            beforeFetch = {
                withContext(NonCancellable) { gate.await() }
                throw IOException("connection closed after cancellation")
            }
        }
        val click = async(start = CoroutineStart.UNDISPATCHED) { fixture.checker.check() }
        click.cancel()
        gate.complete(Unit)
        click.join()
        assertTrue(click.isCancelled)
        assertTrue(fixture.prompts.isEmpty())
        assertTrue(fixture.messages.isEmpty())
    }

    private class Fixture {
        var fetches = 0
        var beforeFetch: suspend () -> Unit = {}
        var release = AppReleaseInfo("2.0.19", "notes", "", "", "", "")
        val prompts = mutableListOf<AppReleaseInfo>()
        val messages = mutableListOf<String>()
        val checker = NotificationAppUpdateChecker(
            currentVersion = { "2.0.18" },
            fetchLatestRelease = { fetches++; beforeFetch(); release },
            requestManualPrompt = { prompts.add(it) },
            reportMessage = { messages.add(it) },
        )
    }
}
