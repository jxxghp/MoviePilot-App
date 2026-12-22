package com.moviepilot.feature.settings

import android.content.Intent
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.launch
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
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** 使用虚拟主线程验证窗口取消、清理互斥和授权票据；不依赖设备或真实安装器。 */
@OptIn(ExperimentalCoroutinesApi::class)
class AppUpdateDialogViewModelTest {
    @get:Rule val temporary = TemporaryFolder()
    private val dispatcher = StandardTestDispatcher()
    private val release = AppReleaseInfo("2.1.3", "notes", "", "", "", "")
    /** 创建相同受控版本、不同窗口身份的测试请求。 */
    private fun prompt(id: Long = 1) = AppUpdatePrompt(id, release)

    /** 使用虚拟主线程控制取消、回调和清理的先后顺序。 */
    @Before fun setUp() { Dispatchers.setMain(dispatcher) }
    /** 恢复全局主线程调度器，避免影响其他用例。 */
    @After fun tearDown() { Dispatchers.resetMain() }

    /** 同窗口重组不能重置授权票据，票据只允许消费一次。 */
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

    /** 重复点击只启动一次，进度与窗口身份保持一致。 */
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

    /** 取消清理结束前禁止重试，且旧操作不能继续到安装。 */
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

    /** 操作时限到期使用超时提示，不冒充用户取消。 */
    @Test fun timeoutIsNotReportedAsUserCancellation() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        model.start(prompt()) { throw AppUpdateTimeoutException() }
        advanceUntilIdle()
        assertFalse(model.state.value.busy)
        assertTrue(model.state.value.error!!.contains("超时"))
    }

    /** 不将底层网络异常中的代理地址或其他输入回显到界面。 */
    @Test fun rawNetworkExceptionNeverLeaksProxyOrCredentials() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        model.start(prompt()) { throw IOException("http://private-proxy.invalid:7890 secret") }
        advanceUntilIdle()
        assertFalse(model.state.value.busy)
        assertFalse(model.state.value.error!!.contains("private-proxy"))
        assertFalse(model.state.value.error!!.contains("secret"))
    }

    /** 校验和安装交接失败后解除忙碌状态，保留对应错误供用户处理。 */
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

    /** 后台完成的下载只能在宿主恢复前台后交接系统安装器。 */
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

    /** 等待前台时取消，之后恢复 Activity 也不能复活已取消的安装。 */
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

    /** 已知校验失败展示对应的固定安全文案。 */
    @Test fun knownVerificationFailureUsesFixedPreciseMessage() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(1)
        model.start(prompt()) { throw AppUpdateVerificationException(AppUpdateVerificationFailure.SIGNATURE) }
        advanceUntilIdle()
        assertTrue(model.state.value.error!!.contains("签名"))
        assertFalse(model.state.value.busy)
    }

    /** 旧窗口的迟到点击不能启动新窗口之外的下载。 */
    @Test fun stalePromptCannotStartOperationAfterWindowReplaced() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        model.show(2)
        var starts = 0
        model.start(prompt(1)) { starts++ }
        advanceUntilIdle()
        assertEquals(0, starts)
        assertFalse(model.state.value.busy)
    }

    /** 旋转后只使用新窗口的启动器，旧窗口迟到销毁不能清除新绑定。 */
    @Test fun recreatedHostReplacesInstallerLauncherAndIgnoresOldDisposal() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        val previous = Any()
        val current = Any()
        val previousLauncher: (Intent) -> Unit = {}
        val currentLauncher: (Intent) -> Unit = {}
        model.bindInstallerHost(previous, previousLauncher)
        model.setHostResumed(true)
        assertSame(previousLauncher, model.awaitInstallerLauncher())
        model.setHostResumed(false)
        model.unbindInstallerHost(previous)
        val waiting = async { model.awaitInstallerLauncher() }
        runCurrent()
        assertFalse(waiting.isCompleted)
        model.bindInstallerHost(current, currentLauncher)
        model.unbindInstallerHost(previous)
        runCurrent()
        assertFalse(waiting.isCompleted)
        model.setHostResumed(true)
        runCurrent()
        assertSame(currentLauncher, waiting.await())
        model.unbindInstallerHost(current)
    }

    /** 等待新窗口时取消，之后的重新绑定不能复活已取消的安装交接。 */
    @Test fun cancelledInstallerWaitCannotResumeAfterHostRebinds() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        val previous = Any()
        model.bindInstallerHost(previous) {}
        model.setHostResumed(true)
        model.unbindInstallerHost(previous)
        val waiting = async { model.awaitInstallerLauncher() }
        runCurrent()
        assertFalse(waiting.isCompleted)
        waiting.cancel()
        val current = Any()
        model.bindInstallerHost(current) {}
        runCurrent()
        assertTrue(waiting.isCancelled)
        model.unbindInstallerHost(current)
    }

    /** 窗口关闭或重复重组不会删除安装器中的包，系统结果返回后才释放且可幂等重复。 */
    @Test fun installerResultReleasesRetainedApkAfterWindowChanges() {
        val model = AppUpdateDialogViewModel()
        val apk = AppUpdateApkCache.create(temporary.newFolder())
        var launches = 0
        model.handoffInstaller(apk) { launches++ }
        model.show(2)
        assertEquals(1, launches)
        assertTrue(apk.exists())
        model.finishInstaller()
        model.finishInstaller()
        assertFalse(apk.exists())
    }

    /** 安装器启动失败不能留下占用票据，后一次更新仍可交接并正常清理。 */
    @Test fun failedInstallerLaunchDoesNotBlockNextHandoff() {
        val model = AppUpdateDialogViewModel()
        val directory = temporary.newFolder()
        val failed = AppUpdateApkCache.create(directory)
        assertTrue(runCatching { model.handoffInstaller(failed) { error("unavailable") } }.isFailure)
        AppUpdateApkCache.release(failed)
        val next = AppUpdateApkCache.create(directory)
        model.handoffInstaller(next) {}
        model.finishInstaller()
        assertFalse(next.exists())
    }

    /** 系统界面启动后发生协程取消，也必须等安装结果返回再释放文件。 */
    @Test fun cancellationImmediatelyAfterHandoffDoesNotDeleteInstallerFile() = runTest(dispatcher) {
        val model = AppUpdateDialogViewModel()
        val directory = temporary.newFolder()
        var apk: File? = null
        val operation = launch {
            withAppUpdateTemporaryApk(directory) { file ->
                apk = file
                model.handoffInstaller(file) {}
                currentCoroutineContext().cancel()
            }
        }
        runCurrent()
        operation.join()
        assertTrue(operation.isCancelled)
        assertTrue(apk!!.exists())
        model.finishInstaller()
        assertFalse(apk!!.exists())
    }
}
