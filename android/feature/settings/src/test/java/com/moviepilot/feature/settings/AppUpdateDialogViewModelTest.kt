package com.moviepilot.feature.settings

import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** 使用虚拟主线程验证窗口取消、清理互斥和授权票据；不依赖设备或真实安装器。 */
@OptIn(ExperimentalCoroutinesApi::class)
class AppUpdateDialogViewModelTest {
    private val dispatcher = StandardTestDispatcher()
    private val release = AppReleaseInfo("2.1.3", "notes", "", "", "", "")
    private fun prompt(id: Long = 1) = AppUpdatePrompt(id, release)

    @Before fun setUp() { Dispatchers.setMain(dispatcher) }
    @After fun tearDown() { Dispatchers.resetMain() }

    @Test fun showAndPermissionSurviveRecompositionWithoutResettingTicket() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        model.awaitPermission(1)
        model.show(1)
        assertEquals(1L, model.consumePermission())
        assertNull(model.consumePermission())
        model.error("permission denied")
        assertFalse(model.state.value.busy)
        assertEquals("permission denied", model.state.value.error)
    }

    @Test fun repeatedStartIsIgnoredAndProgressRemainsAttachedToSameWindow() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        val gate = CompletableDeferred<Unit>()
        var starts = 0
        val operation: suspend ((AppUpdateProgress) -> Unit) -> Unit = { progress ->
            starts++
            progress(AppUpdateProgress(AppUpdateStage.DOWNLOADING, 4, 10))
            gate.await()
        }
        model.start(prompt(), operation)
        model.start(prompt(), operation)
        runCurrent()
        model.show(1)
        assertEquals(1, starts)
        assertEquals(4L, model.state.value.progress?.downloadedBytes)
        assertTrue(model.state.value.busy)
        gate.complete(Unit)
        advanceUntilIdle()
        assertFalse(model.state.value.busy)
    }

    @Test fun cancelWaitsForCleanupBeforeAllowingRetryAndCannotReachInstall() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        val gate = CompletableDeferred<Unit>()
        val cleanup = CompletableDeferred<Unit>()
        var installed = false
        var retries = 0
        model.start(prompt()) {
            try { gate.await(); installed = true }
            finally { withContext(NonCancellable) { cleanup.await() } }
        }
        runCurrent()
        model.cancel()
        runCurrent()
        assertTrue(model.state.value.cancelling)
        assertTrue(model.state.value.busy)
        model.start(prompt()) { retries++ }
        assertEquals(0, retries)
        cleanup.complete(Unit)
        advanceUntilIdle()
        assertFalse(installed)
        assertFalse(model.state.value.busy)
        assertFalse(model.state.value.cancelling)
        assertTrue(model.state.value.error!!.contains("取消"))
        model.start(prompt()) { retries++ }
        advanceUntilIdle()
        assertEquals(1, retries)
        assertNull(model.state.value.error)
    }

    @Test fun timeoutIsNotReportedAsUserCancellation() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        model.start(prompt()) { throw AppUpdateTimeoutException() }
        advanceUntilIdle()
        assertFalse(model.state.value.busy)
        assertTrue(model.state.value.error!!.contains("超时"))
    }

    @Test fun rawNetworkExceptionNeverLeaksProxyOrCredentials() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        model.start(prompt()) { throw IOException("http://private-proxy.invalid:7890 secret") }
        advanceUntilIdle()
        assertFalse(model.state.value.busy)
        assertFalse(model.state.value.error!!.contains("private-proxy"))
        assertFalse(model.state.value.error!!.contains("secret"))
    }

    @Test fun verificationAndInstallerFailuresRemainVisibleWithBusyCleared() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        model.start(prompt()) { progress ->
            progress(AppUpdateProgress(AppUpdateStage.VERIFYING))
            error("bad signature")
        }
        advanceUntilIdle()
        assertFalse(model.state.value.busy)
        assertTrue(model.state.value.error!!.contains("校验"))
        model.start(prompt()) { progress ->
            progress(AppUpdateProgress(AppUpdateStage.INSTALLER))
            error("no activity")
        }
        advanceUntilIdle()
        assertTrue(model.state.value.error!!.contains("安装器"))
    }

    @Test fun completedDownloadWaitsForForegroundBeforeInstallation() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        var installations = 0
        model.start(prompt()) { progress ->
            progress(AppUpdateProgress(AppUpdateStage.INSTALLER))
            model.awaitForeground()
            installations++
        }
        runCurrent()
        assertTrue(model.state.value.busy)
        assertEquals(0, installations)
        model.setHostResumed(true)
        advanceUntilIdle()
        assertEquals(1, installations)
        assertFalse(model.state.value.busy)
    }

    @Test fun cancellingForegroundWaitCannotInstallWhenActivityResumesLater() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        var installations = 0
        model.start(prompt()) { model.awaitForeground(); installations++ }
        runCurrent()
        model.cancel()
        runCurrent()
        model.setHostResumed(true)
        advanceUntilIdle()
        assertEquals(0, installations)
        assertFalse(model.state.value.busy)
    }

    @Test fun knownVerificationFailureUsesFixedPreciseMessage() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        model.start(prompt()) { throw AppUpdateVerificationException(AppUpdateVerificationFailure.SIGNATURE) }
        advanceUntilIdle()
        assertTrue(model.state.value.error!!.contains("签名"))
        assertFalse(model.state.value.busy)
    }

    @Test fun stalePromptCannotStartOperationAfterWindowReplaced() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(2)
        var starts = 0
        model.start(prompt(1)) { starts++ }
        advanceUntilIdle()
        assertEquals(0, starts)
        assertFalse(model.state.value.busy)
    }
}
