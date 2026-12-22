package com.moviepilot.widget

import android.Manifest
import androidx.activity.ComponentActivity
import androidx.camera.view.PreviewView
import androidx.lifecycle.LifecycleOwner
import com.moviepilot.pluginhost.runtime.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** 正式权限与展示协调器通过可注入相机验证 closing、迟到权限和跨选择器互斥。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class AndroidPluginScannerLauncherTest {
    /** UI 先被系统移除时保留已收到的移除 ACK，不能在 finish 中重置后永久占用租约。 */
    @Test fun unexpectedDetachKeepsUiAcknowledgementUntilCameraActuallyCloses() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        shadowOf(activity.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        shadowOf(activity.application).grantPermissions(Manifest.permission.CAMERA)
        val camera = Camera()
        val scanner = AndroidPluginScannerLauncher(activity, { activity }, { camera })
        val owner = Any()
        val results = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(owner, AndroidPluginScanOptions(), results::add)
        val session = scanner.presentation!!
        scanner.attach(session)
        scanner.detached(session)
        assertTrue(results.isEmpty())
        camera.closed!!.invoke()
        assertEquals("SCAN_INTERRUPTED", (results.single() as AndroidPluginScanOutcome.Failed).code)
        assertFalse(AndroidPluginInteractionLease.isHeldBy(owner))
        scanner.dispose()
        controller.pause().stop().destroy()
    }

    /** 实际宿主生命周期 ON_STOP 中断扫描，关闭 ACK 和迟到帧仍遵守原 owner。 */
    @Test fun hostStopInterruptsAndLateFrameCannotSettleDisposedPresentation() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        shadowOf(activity.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        shadowOf(activity.application).grantPermissions(Manifest.permission.CAMERA)
        val camera = Camera()
        val scanner = AndroidPluginScannerLauncher(activity, { activity }, { camera })
        val results = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(Any(), AndroidPluginScanOptions(), results::add)
        val session = scanner.presentation!!
        scanner.startCamera(session, PreviewView(activity), activity)
        controller.pause().stop()
        scanner.detached(session)
        assertTrue(results.isEmpty())
        scanner.outcome(session, AndroidPluginScanOutcome.Decoded("old", "QR_CODE"))
        camera.closed!!.invoke()
        assertEquals("SCAN_INTERRUPTED", (results.single() as AndroidPluginScanOutcome.Failed).code)
        scanner.outcome(session, AndroidPluginScanOutcome.Cancelled)
        assertEquals(1, results.size)
        scanner.dispose()
        controller.destroy()
    }

    /** 相机替身只提供系统回执，关闭和结果归属仍由正式 launcher 决定。 */
    private class Camera : AndroidPluginScanCamera {
        var closed: (() -> Unit)? = null
        /** 测试不打开设备，驱动接口仍使用正式预览类型。 */
        override fun start(preview: PreviewView, lifecycleOwner: LifecycleOwner, outcome: (AndroidPluginScanOutcome) -> Unit) = Unit
        /** 保留关闭回执，用于模拟异步硬件 CLOSED。 */
        override fun stop(closed: () -> Unit) { this.closed = closed }
    }

    /** 成功必须等 UI 移除和实际相机 ACK；旧回调无权释放下一请求。 */
    @Test fun closingBlocksPickerUntilBothAcksAndOldOwnerCannotUnlockNext() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        shadowOf(activity.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        shadowOf(activity.application).grantPermissions(Manifest.permission.CAMERA)
        val camera = Camera()
        val scanner = AndroidPluginScannerLauncher(activity, { activity }, { camera })
        val owner = Any()
        val results = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(owner, AndroidPluginScanOptions(), results::add)
        val session = scanner.presentation!!
        assertSame(camera, scanner.attach(session))
        scanner.outcome(session, AndroidPluginScanOutcome.Decoded("001234567890", "CODE_128"))
        assertNull(scanner.presentation)
        scanner.detached(session)
        assertTrue(results.isEmpty())
        val pickerResults = mutableListOf<AndroidPluginPickerOutcome>()
        val picker = AndroidPluginPickerLauncher(activity, { activity })
        picker.pick(Any(), AndroidPluginPickerOptions(), pickerResults::add)
        assertEquals("PICKER_BUSY", (pickerResults.single() as AndroidPluginPickerOutcome.Failed).code)
        camera.closed!!.invoke()
        assertEquals(listOf(AndroidPluginScanOutcome.Decoded("001234567890", "CODE_128")), results)
        val nextOwner = Any()
        assertTrue(AndroidPluginInteractionLease.reserve(nextOwner))
        camera.closed!!.invoke()
        AndroidPluginInteractionLease.release(owner)
        assertTrue(AndroidPluginInteractionLease.isHeldBy(nextOwner))
        AndroidPluginInteractionLease.release(nextOwner)
        scanner.dispose()
        controller.pause().stop().destroy()
    }

    /** 权限等待已占租约，cleanup 后旧 registry grant 不能展示新 UI。 */
    @Test fun delayedPermissionCleanupAndRegistryReuseNeverOpenOldScanner() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        shadowOf(activity.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        shadowOf(activity.application).denyPermissions(Manifest.permission.CAMERA)
        val scanner = AndroidPluginScannerLauncher(activity, { activity })
        val owner = Any()
        val first = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(owner, AndroidPluginScanOptions(), first::add)
        assertTrue(AndroidPluginInteractionLease.isHeldBy(owner))
        val busy = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(Any(), AndroidPluginScanOptions(), busy::add)
        assertEquals("SCAN_BUSY", (busy.single() as AndroidPluginScanOutcome.Failed).code)
        scanner.cancel(owner)
        assertEquals("HOST_DISPOSED", (first.single() as AndroidPluginScanOutcome.Failed).code)
        assertNull(scanner.presentation)
        assertTrue(AndroidPluginInteractionLease.isHeldBy(owner))
        val stillBusy = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(Any(), AndroidPluginScanOptions(), stillBusy::add)
        assertEquals("SCAN_BUSY", (stillBusy.single() as AndroidPluginScanOutcome.Failed).code)
        val requests = shadowOf(activity).lastRequestedPermission
        assertNotNull(requests)
        activity.activityResultRegistry.dispatchResult(requests.requestCode, true)
        assertFalse(AndroidPluginInteractionLease.isHeldBy(owner))
        assertNull(scanner.presentation)
        assertEquals(1, first.size)
        scanner.dispose()
        val rejectedOwner = Any()
        assertTrue(AndroidPluginInteractionLease.reserve(rejectedOwner))
        val disposedResults = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(rejectedOwner, AndroidPluginScanOptions(), disposedResults::add)
        assertEquals("HOST_DISPOSED", (disposedResults.single() as AndroidPluginScanOutcome.Failed).code)
        assertFalse(AndroidPluginInteractionLease.isHeldBy(rejectedOwner))
        controller.pause().stop().destroy()
    }

    /** 成功等待 CLOSED 期间 cleanup 必须撤销成功，旧 owner 和重复关闭均不能影响新请求。 */
    @Test fun cancelDuringClosingRevokesSuccessAndKeepsLeaseUntilBothAcks() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        shadowOf(activity.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        shadowOf(activity.application).grantPermissions(Manifest.permission.CAMERA)
        val camera = Camera()
        val scanner = AndroidPluginScannerLauncher(activity, { activity }, { camera })
        val owner = Any()
        val results = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(owner, AndroidPluginScanOptions(), results::add)
        val session = scanner.presentation!!
        scanner.attach(session)
        scanner.outcome(session, AndroidPluginScanOutcome.Decoded("old", "QR_CODE"))
        scanner.cancel(owner)
        assertEquals("HOST_DISPOSED", (results.single() as AndroidPluginScanOutcome.Failed).code)
        assertTrue(AndroidPluginInteractionLease.isHeldBy(owner))
        scanner.detached(session)
        camera.closed!!.invoke()
        assertEquals(1, results.size)
        val next = Any()
        val nextResults = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(next, AndroidPluginScanOptions(), nextResults::add)
        scanner.cancel(owner)
        camera.closed!!.invoke()
        assertTrue(nextResults.isEmpty())
        assertTrue(AndroidPluginInteractionLease.isHeldBy(next))
        scanner.cancel(next)
        assertEquals("HOST_DISPOSED", (nextResults.single() as AndroidPluginScanOutcome.Failed).code)
        scanner.dispose()
        controller.pause().stop().destroy()
    }

    /** picker 已占用时 scanner 不弹权限；未知成功也不能成为有效结果或取消。 */
    @Test fun pickerBlocksScannerAndInvalidDecodedOutcomeFails() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        shadowOf(activity.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        shadowOf(activity.application).grantPermissions(Manifest.permission.CAMERA)
        val picker = AndroidPluginPickerLauncher(activity, { activity })
        val pickerOwner = Any()
        picker.pick(pickerOwner, AndroidPluginPickerOptions()) {}
        val scanner = AndroidPluginScannerLauncher(activity, { activity })
        val results = mutableListOf<AndroidPluginScanOutcome>()
        scanner.start(Any(), AndroidPluginScanOptions(), results::add)
        assertEquals("SCAN_BUSY", (results.single() as AndroidPluginScanOutcome.Failed).code)
        picker.cancel(pickerOwner)
        for (result in listOf(AndroidPluginScanOutcome.Decoded("", "QR_CODE"), AndroidPluginScanOutcome.Decoded("x", "native-number"))) {
            val outcomes = mutableListOf<AndroidPluginScanOutcome>()
            scanner.start(Any(), AndroidPluginScanOptions(), outcomes::add)
            scanner.outcome(scanner.presentation!!, result)
            assertEquals("SCAN_FAILED", (outcomes.single() as AndroidPluginScanOutcome.Failed).code)
        }
        scanner.dispose()
        controller.pause().stop().destroy()
    }
}
