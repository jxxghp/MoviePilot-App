package com.moviepilot.widget

import android.app.Activity
import android.content.Intent
import android.net.Uri
import androidx.activity.ComponentActivity
import com.moviepilot.pluginhost.runtime.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** 执行正式 ActivityResultRegistry 驱动，证明 HTML/SDK 并发和旧 requestCode 都不串单。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class AndroidPluginPickerLauncherTest {
    /** 文档驱动保留精确 MIME 和多选字段，busy 不会替换先前回调。 */
    @Test fun documentDriverPreservesFiltersAndRejectsBusyWithoutOverwriting() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        val driver = AndroidPluginPickerLauncher(activity, { activity })
        val first = mutableListOf<AndroidPluginPickerOutcome>()
        val busy = mutableListOf<AndroidPluginPickerOutcome>()
        driver.pick(Any(), AndroidPluginPickerOptions(accept = listOf("image/png"), multiple = true), first::add)
        val started = shadowOf(activity).nextStartedActivityForResult
        assertEquals(Intent.ACTION_OPEN_DOCUMENT, started.intent.action)
        assertEquals("image/png", started.intent.type)
        assertTrue(started.intent.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false))
        driver.pick(Any(), AndroidPluginPickerOptions(), busy::add)
        assertEquals("PICKER_BUSY", (busy.single() as AndroidPluginPickerOutcome.Failed).code)
        val selected = Uri.parse("content://picker/first")
        activity.activityResultRegistry.dispatchResult(started.requestCode, Activity.RESULT_OK, Intent().setData(selected))
        assertEquals(listOf(selected), (first.single() as AndroidPluginPickerOutcome.Selected).uris)
        controller.pause().stop().destroy()
    }

    /** 取消注册只撤销旧请求；旧系统结果即使迟到也不能交给新 callback。 */
    @Test fun cancelledRegistryRequestCannotConsumeNextResult() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        val driver = AndroidPluginPickerLauncher(activity, { activity })
        val owner = Any()
        val first = mutableListOf<AndroidPluginPickerOutcome>()
        val second = mutableListOf<AndroidPluginPickerOutcome>()
        driver.pick(owner, AndroidPluginPickerOptions(), first::add)
        val old = shadowOf(activity).nextStartedActivityForResult
        driver.cancel(owner)
        assertEquals("HOST_DISPOSED", (first.single() as AndroidPluginPickerOutcome.Failed).code)
        driver.pick(Any(), AndroidPluginPickerOptions(), second::add)
        val current = shadowOf(activity).nextStartedActivityForResult
        assertNotEquals(old.requestCode, current.requestCode)
        activity.activityResultRegistry.dispatchResult(old.requestCode, Activity.RESULT_OK, Intent().setData(Uri.parse("content://picker/old")))
        assertTrue(second.isEmpty())
        activity.activityResultRegistry.dispatchResult(current.requestCode, Activity.RESULT_CANCELED, null)
        assertEquals("PICKER_INTERRUPTED", (second.single() as AndroidPluginPickerOutcome.Failed).code)
        assertEquals(1, first.size)
        controller.pause().stop().destroy()
    }

    /** 模糊系统结束、非成功状态与空成功均必须失败，空成功同样不得变成取消。 */
    @Test fun systemFailureAndEmptySuccessAreExplicitErrors() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        val driver = AndroidPluginPickerLauncher(activity, { activity })
        for (code in listOf(Activity.RESULT_OK, 42)) {
            val responses = mutableListOf<AndroidPluginPickerOutcome>()
            driver.pick(Any(), AndroidPluginPickerOptions(), responses::add)
            val started = shadowOf(activity).nextStartedActivityForResult
            activity.activityResultRegistry.dispatchResult(started.requestCode, code, null)
            assertEquals("PICKER_FAILED", (responses.single() as AndroidPluginPickerOutcome.Failed).code)
        }
        controller.pause().stop().destroy()
    }
    /** 拍照、录像和 any 的两种真实选项分别启动对应相机动作，私有文件由结果读取方释放。 */
    @Test fun cameraImageVideoAndAnyUseActualCaptureModesAndReleaseTemporaryOutput() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        shadowOf(activity.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        for (type in listOf("image", "video", "any")) {
            val output = java.io.File(activity.cacheDir, "test-capture-${java.util.UUID.randomUUID()}").apply { writeText("abc") }
            var chosenVideo: Boolean? = null
            val results = mutableListOf<AndroidPluginPickerOutcome>()
            val driver = AndroidPluginPickerLauncher(activity, { activity }, { video -> chosenVideo = video; output to Uri.parse("content://capture/output") })
            driver.pick(Any(), AndroidPluginPickerOptions(source = "camera", mediaType = type), results::add)
            if (type == "any") {
                val dialog = org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog()
                assertNotNull(dialog)
                dialog.listView.performItemClick(dialog.listView.getChildAt(1), 1, 1)
            }
            val started = shadowOf(activity).nextStartedActivityForResult
            val video = type != "image"
            assertEquals(video, chosenVideo)
            assertEquals(if (video) android.provider.MediaStore.ACTION_VIDEO_CAPTURE else android.provider.MediaStore.ACTION_IMAGE_CAPTURE, started.intent.action)
            assertEquals(Uri.parse("content://capture/output"), started.intent.getParcelableExtra(android.provider.MediaStore.EXTRA_OUTPUT, Uri::class.java))
            assertTrue(started.intent.flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION != 0)
            activity.activityResultRegistry.dispatchResult(started.requestCode, Activity.RESULT_OK, null)
            assertTrue(output.exists())
            (results.single() as AndroidPluginPickerOutcome.Selected).release()
            assertFalse(output.exists())
        }
        // 只有自有 UI 的明确用户取消才可以声称 cancelled。
        val results = mutableListOf<AndroidPluginPickerOutcome>()
        AndroidPluginPickerLauncher(activity, { activity }).pick(Any(), AndroidPluginPickerOptions(source = "camera", mediaType = "any"), results::add)
        org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog().cancel()
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(AndroidPluginPickerOutcome.Cancelled, results.single())
        controller.pause().stop().destroy()
    }

}
