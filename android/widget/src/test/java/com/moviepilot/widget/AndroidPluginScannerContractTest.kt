package com.moviepilot.widget

import android.Manifest
import android.net.Uri
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.camera.view.PreviewView
import androidx.lifecycle.LifecycleOwner
import com.moviepilot.pluginhost.runtime.*
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.Executors

/** 独立共享黄金通过正式 handler、权限 registry、展示协调器和驱动边界计算公开结果。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class AndroidPluginScannerContractTest {
    /** 正式桥 cleanup 发送一次410，旧结果不能串给新请求，SDK/HTML 选择器均受全局租约保护。 */
    @Test fun bridgeCleanupRevokesOldScanAndInterlocksSdkAndHtmlPickers() {
        val activityController = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = activityController.get()
        val executor = Executors.newSingleThreadExecutor()
        val responses = mutableListOf<Pair<String, String?>>()
        val host = Host()
        val bridge = AndroidPluginNativeCapabilities(activity, OkHttpClient(), executor, { null }, { id, _, _, code, _, _ -> responses += id to code }, { _, _ -> })
        bridge.activityHost = host
        try {
            bridge.handle("device.scanCode", "old", buildJsonObject {}); idle()
            val old = host.callback!!
            val html = mutableListOf<List<Uri>?>()
            bridge.openHtmlFileChooser(emptyList(), false, html::add)
            assertEquals(listOf<List<Uri>?>(null), html)
            bridge.handle("device.pickFile", "picker", buildJsonObject {}); idle()
            assertEquals("PICKER_BUSY", responses.last().second)
            assertEquals(0, host.pickerOpened)
            bridge.cleanup(); idle()
            assertEquals("old" to "HOST_DISPOSED", responses.last())
            bridge.activityHost = host
            bridge.handle("device.scanCode", "new", buildJsonObject {}); idle()
            old(AndroidPluginScanOutcome.Decoded("old", "QR_CODE")); idle()
            assertEquals(2, responses.size)
            host.complete(AndroidPluginScanOutcome.Decoded("001", "CODE_128")); idle()
            host.callback!!(AndroidPluginScanOutcome.Cancelled); idle()
            assertEquals(listOf("picker" to "PICKER_BUSY", "old" to "HOST_DISPOSED", "new" to null), responses)
        } finally { bridge.cleanup(); idle(); executor.shutdownNow(); activityController.pause().stop().destroy() }
    }

    /** 只替换系统驱动回调，不改变正式 handler 的归属与错误计算。 */
    private class Host : AndroidPluginActivityHost {
        var callback: ((AndroidPluginScanOutcome) -> Unit)? = null
        var owner: Any? = null
        var pickerOpened = 0
        /** 无需系统权限的 handler 边界测试。 */
        override fun requestPermission(permission: String, onResult: (Boolean) -> Unit) = onResult(false)
        /** 记录选择器启动，busy 分支不应执行此方法。 */
        override fun pickMedia(owner: Any, options: AndroidPluginPickerOptions, onResult: (AndroidPluginPickerOutcome) -> Unit) { pickerOpened++ }
        /** HTML 与 SDK 文件选择器共用相同受控启动计数。 */
        override fun pickFile(owner: Any, options: AndroidPluginPickerOptions, onResult: (AndroidPluginPickerOutcome) -> Unit) { pickerOpened++ }
        /** 此用例没有真正打开选择器。 */
        override fun cancelPicker(owner: Any) = Unit
        /** 保留原始 callback，允许注入旧驱动结果。 */
        override fun scanCode(owner: Any, options: AndroidPluginScanOptions, onResult: (AndroidPluginScanOutcome) -> Unit) { this.owner = owner; callback = onResult }
        /** 测试相机边界立即确认关闭，不替正式桥发送410。 */
        override fun cancelScan(owner: Any) { AndroidPluginInteractionLease.release(owner) }
        /** 模拟驱动完成已执行 stop/close，再让正式桥生成公开结果。 */
        fun complete(result: AndroidPluginScanOutcome) { AndroidPluginInteractionLease.release(owner!!); callback!!(result) }
        /** 不操作系统窗口。 */
        override fun setKeepAwake(enabled: Boolean) = Unit
        /** 扫码内容不会自动打开链接。 */
        override fun openDeepLink(deepLink: String) = Unit
        /** 此用例不请求设备认证。 */
        override fun authenticate(reason: String, onResult: (Boolean, String) -> Unit) = Unit
    }

    /** 系统替身只返回原始输入，不能拿 expected 或整份 driverOutcome 充当结果。 */
    private class Camera(private val input: JsonObject) : AndroidPluginScanCamera {
        var opened = false
        /** 启动和运行失败从真实驱动入口分别进入正式协调器。 */
        override fun start(preview: PreviewView, lifecycleOwner: LifecycleOwner, outcome: (AndroidPluginScanOutcome) -> Unit) {
            if (input["failureStage"]?.jsonPrimitive?.content == "startup") throw IllegalStateException("合成启动异常")
            opened = true
            outcome(when (input["state"]!!.jsonPrimitive.content) {
                "completed" -> AndroidPluginScanOutcome.Decoded(input["value"]!!.jsonPrimitive.content, input["format"]!!.jsonPrimitive.content)
                "cancelled" -> AndroidPluginScanOutcome.Cancelled
                else -> AndroidPluginScanOutcome.Failed()
            })
        }
        /** 无真实硬件的边界立即确认关闭，正式协调器仍等待 UI 移除。 */
        override fun stop(closed: () -> Unit) = closed()
    }

    /** 九个平台黄金覆盖成功、取消、前置权限、不可用和两类真实驱动失败。 */
    @Test fun sharedScannerSequencesExerciseActualHandlerAndLauncher() {
        val fixture = Json.parseToJsonElement(javaClass.classLoader!!.getResourceAsStream("contracts/device.json")!!.bufferedReader().use { it.readText() }).jsonObject
        val sequences = fixture["sequences"]!!.jsonArray.filter { it.jsonObject["id"]!!.jsonPrimitive.content.startsWith("device-scan-") && it.jsonObject["id"]!!.jsonPrimitive.content.endsWith("-android") }
        assertEquals(9, sequences.size)
        for (raw in sequences) {
            val sequence = raw.jsonObject
            val id = sequence["id"]!!.jsonPrimitive.content
            val action = sequence["actions"]!!.jsonArray.single().jsonObject
            val input = action["driverOutcome"]!!.jsonObject
            val request = action["request"]!!.jsonObject
            val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
            val activity = controller.get()
            val available = input["state"]!!.jsonPrimitive.content != "unavailable"
            shadowOf(activity.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, available)
            val permission = sequence["environment"]!!.jsonObject["permissions"]!!.jsonObject["camera"]!!.jsonPrimitive.content
            if (permission == "granted") shadowOf(activity.application).grantPermissions(Manifest.permission.CAMERA)
            else shadowOf(activity.application).denyPermissions(Manifest.permission.CAMERA)
            val camera = Camera(input)
            val scanner = AndroidPluginScannerLauncher(activity, { activity }, { camera })
            val executor = Executors.newSingleThreadExecutor()
            val results = mutableListOf<JsonObject>()
            val errors = mutableListOf<String>()
            val bridge = AndroidPluginNativeCapabilities(activity, OkHttpClient(), executor, { null }, { _, ok, data, code, _, _ -> if (ok) results += data!! else errors += code!! }, { _, _ -> })
            bridge.activityHost = object : AndroidPluginActivityHost {
                /** 扫码权限由正式 launcher 的请求级 registry 管理。 */
                override fun requestPermission(permission: String, onResult: (Boolean) -> Unit) = onResult(false)
                /** 本用例不触发选择器。 */
                override fun pickMedia(owner: Any, options: AndroidPluginPickerOptions, onResult: (AndroidPluginPickerOutcome) -> Unit) = Unit
                /** 本用例不读取提供者内容。 */
                override fun pickFile(owner: Any, options: AndroidPluginPickerOptions, onResult: (AndroidPluginPickerOutcome) -> Unit) = Unit
                /** scanner 不借用 picker 回调。 */
                override fun cancelPicker(owner: Any) = Unit
                /** 正式宿主入口委托同一生产 scanner launcher。 */
                override fun scanCode(owner: Any, options: AndroidPluginScanOptions, onResult: (AndroidPluginScanOutcome) -> Unit) = scanner.start(owner, options, onResult)
                /** 真实 cleanup 走正式撤销和资源关闭。 */
                override fun cancelScan(owner: Any) = scanner.cancel(owner)
                /** 本回归不改常亮。 */
                override fun setKeepAwake(enabled: Boolean) = Unit
                /** 本回归不打开业务链接。 */
                override fun openDeepLink(deepLink: String) = Unit
                /** 本回归不启动系统认证。 */
                override fun authenticate(reason: String, onResult: (Boolean, String) -> Unit) = Unit
            }
            try {
                bridge.handle("device.scanCode", id, request["params"]!!.jsonObject)
                idle()
                if (permission != "granted") {
                    val pendingPermission = shadowOf(activity).lastRequestedPermission
                    activity.activityResultRegistry.dispatchResult(pendingPermission.requestCode, false)
                }
                scanner.presentation?.let { session -> scanner.startCamera(session, PreviewView(activity), activity); scanner.detached(session) }
                idle()
                val expected = sequence["expected"]!!.jsonObject
                assertEquals(id, expected["errors"]!!.jsonArray.map { it.jsonObject["code"]!!.jsonPrimitive.content }, errors)
                assertEquals(id, expected["results"]!!.jsonArray.map { it.jsonObject["result"]!!.jsonObject }, results)
                assertEquals(id, expected["effects"]!!.jsonArray.any { it.jsonPrimitive.content == "scannerOpened" }, camera.opened)
            } finally {
                bridge.cleanup(); scanner.dispose(); idle(); executor.shutdownNow(); controller.pause().stop().destroy()
            }
        }
    }

    /** 正式主队列用于模拟权限与最终回包的异步交接。 */
    private fun idle() = shadowOf(Looper.getMainLooper()).idle()
}
