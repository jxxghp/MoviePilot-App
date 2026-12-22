package com.moviepilot.pluginhost.runtime

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleEventObserver
import androidx.camera.view.PreviewView
import java.util.UUID

/** 一次扫码界面的不可变身份；UI 和 camera 关闭各自确认后才可解除租约。 */
class AndroidPluginScanPresentation(val owner: Any, val options: AndroidPluginScanOptions) {
    var camera: AndroidPluginScanCamera? = null
    var attached = false
}

/** 权限、原生界面和真实关闭回执的正式协调器，整个进程共享唯一租约。 */
class AndroidPluginScannerLauncher(
    private val context: Context,
    private val activity: () -> ComponentActivity?,
    private val cameraFactory: () -> AndroidPluginScanCamera = { AndroidPluginCameraScanner(context) },
) {
    /** 一个请求从权限等待到 CLOSED 的完整归属，不复用回调槽。 */
    private class Pending(val presentation: AndroidPluginScanPresentation, val callback: (AndroidPluginScanOutcome) -> Unit) {
        var permission: ActivityResultLauncher<String>? = null
        var permissionPending = false
        var result: AndroidPluginScanOutcome? = null
        var cameraClosed = false
        var uiClosed = false
        var replied = false
        var lifecycleOwner: LifecycleOwner? = null
        var lifecycleObserver: LifecycleEventObserver? = null
    }
    var presentation by mutableStateOf<AndroidPluginScanPresentation?>(null)
        private set
    private var pending: Pending? = null
    private var disposed = false
    private val main = Handler(Looper.getMainLooper())

    /** 相机权限申请前就预留租约，SDK 与 HTML 选择器不能抢占等待中的 scanner。 */
    fun start(owner: Any, options: AndroidPluginScanOptions, callback: (AndroidPluginScanOutcome) -> Unit) {
        if (disposed) {
            if (pending == null) AndroidPluginInteractionLease.release(owner)
            callback(AndroidPluginScanOutcome.Failed("HOST_DISPOSED", 410, "插件宿主已释放")); return
        }
        if (pending != null || !AndroidPluginInteractionLease.reserve(owner)) { callback(AndroidPluginScanOutcome.Failed("SCAN_BUSY", 409, "已有原生交互正在使用")); return }
        val current = Pending(AndroidPluginScanPresentation(owner, options), callback)
        pending = current
        val host = activity()
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) { finish(current, AndroidPluginScanOutcome.Failed("UNSUPPORTED", 501, "当前设备没有可用相机")); return }
        if (host == null || host.isFinishing || host.isDestroyed) { finish(current, AndroidPluginScanOutcome.Failed(message = "当前界面无法扫码")); return }
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) show(current)
        else try {
            current.permission = host.activityResultRegistry.register("plugin-scan-${UUID.randomUUID()}", ActivityResultContracts.RequestPermission()) { granted ->
                if (pending === current) {
                    current.permissionPending = false
                    current.permission?.unregister(); current.permission = null
                    if (current.result != null) complete(current)
                    else if (granted) show(current) else finish(current, AndroidPluginScanOutcome.Failed("PERMISSION_DENIED", 403, "未获得相机权限"))
                }
            }
            current.permissionPending = true
            current.permission!!.launch(Manifest.permission.CAMERA)
        } catch (_: Exception) {
            current.permissionPending = false
            finish(current, AndroidPluginScanOutcome.Failed(message = "无法申请相机权限"))
        }
    }

    /** 权限回包后重新验证 Activity，后台授权不会启动后来界面。 */
    private fun show(current: Pending) {
        if (pending !== current || current.result != null || disposed) return
        val host = activity()
        if (host == null || host.isFinishing || host.isDestroyed || !host.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
            finish(current, AndroidPluginScanOutcome.Failed("SCAN_INTERRUPTED", 409, "扫码界面已离开前台")); return
        }
        presentation = current.presentation
    }

    /** UI 实际挂载时构造正式驱动；每个 presentation 使用独立 camera。 */
    fun attach(session: AndroidPluginScanPresentation): AndroidPluginScanCamera? {
        val current = pending ?: return null
        if (current.presentation !== session || current.result != null) return null
        session.attached = true
        return session.camera ?: try { cameraFactory().also { session.camera = it } } catch (_: Exception) {
            finish(current, AndroidPluginScanOutcome.Failed(message = "无法配置扫码相机")); null
        }
    }

    /** 原生界面与测试共用真实驱动启动入口，启动异常不能越过关闭协调。 */
    fun startCamera(session: AndroidPluginScanPresentation, preview: PreviewView, lifecycleOwner: LifecycleOwner) {
        val camera = attach(session) ?: return
        val current = pending?.takeIf { it.presentation === session } ?: return
        if (current.lifecycleObserver != null) return
        current.lifecycleOwner = lifecycleOwner
        current.lifecycleObserver = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP || event == Lifecycle.Event.ON_DESTROY) outcome(session, AndroidPluginScanOutcome.Failed("SCAN_INTERRUPTED", 409, "扫码已离开前台"))
        }.also { lifecycleOwner.lifecycle.addObserver(it) }
        try { camera.start(preview, lifecycleOwner) { outcome(session, it) } }
        catch (_: Exception) { outcome(session, AndroidPluginScanOutcome.Failed(message = "无法启动扫码")) }
    }

    /** driver、按钮和系统生命周期走同一入口，迟到和重复结果无权结算。 */
    fun outcome(session: AndroidPluginScanPresentation, result: AndroidPluginScanOutcome) {
        pending?.takeIf { it.presentation === session }?.let { finish(it, result) }
    }

    /** 仅自有取消按钮或明确返回使用取消分支。 */
    fun cancelByUser(session: AndroidPluginScanPresentation) = outcome(session, AndroidPluginScanOutcome.Cancelled)

    /** Compose 已实际移除扫码界面，不能仅在请求隐藏时就释放租约。 */
    fun detached(session: AndroidPluginScanPresentation) {
        val current = pending?.takeIf { it.presentation === session } ?: return
        current.uiClosed = true
        if (current.result == null) finish(current, AndroidPluginScanOutcome.Failed("SCAN_INTERRUPTED", 409, "扫码界面已中断"))
        complete(current)
    }

    /** 撤销包含 closing 在内的响应权；系统窗口和相机关闭未确认时仍保持旧租约。 */
    fun cancel(owner: Any) {
        val current = pending?.takeIf { it.presentation.owner === owner } ?: return
        val disposed = AndroidPluginScanOutcome.Failed("HOST_DISPOSED", 410, "插件宿主已释放")
        if (current.result == null) finish(current, disposed) else current.result = disposed
        if (!current.replied) { current.replied = true; current.callback(disposed) }
    }

    /** 宿主离开时撤销所有回调，parked WebView 也不得继续持有相机。 */
    fun dispose() { disposed = true; pending?.let { cancel(it.presentation.owner) } }

    /** 先冻结唯一结果，再停止系统和隐藏 UI；关闭超时只报失败，租约仍保持。 */
    private fun finish(current: Pending, result: AndroidPluginScanOutcome) {
        if (pending !== current || current.result != null) return
        current.result = if (result is AndroidPluginScanOutcome.Decoded && (result.value.isEmpty() || result.format !in AndroidPluginScanOptions.formats)) AndroidPluginScanOutcome.Failed(message = "扫码结果无效") else result
        // Android 不提供主动关闭权限对话框的 API；仅保留本 key 等实际 result 关闭 ACK，失效请求不能展示 UI。
        if (!current.permissionPending) { current.permission?.unregister(); current.permission = null }
        current.lifecycleObserver?.let { current.lifecycleOwner?.lifecycle?.removeObserver(it) }
        current.lifecycleObserver = null
        current.lifecycleOwner = null
        presentation = null
        current.uiClosed = current.uiClosed || !current.presentation.attached
        val camera = current.presentation.camera
        if (camera == null) current.cameraClosed = true
        else try { camera.stop { if (pending === current) { current.cameraClosed = true; complete(current) } } }
        catch (_: Exception) { /* 未确认 CLOSED 不解锁相机。 */ }
        main.postDelayed({
            if (pending === current && !current.cameraClosed && !current.replied) {
                current.replied = true
                current.callback(AndroidPluginScanOutcome.Failed(message = "相机关闭尚未确认"))
            }
        }, 5000)
        complete(current)
    }

    /** 权限已结束且两个关闭回执齐全才释放租约；先清身份，重入不会碰到旧请求。 */
    private fun complete(current: Pending) {
        if (pending !== current || current.result == null || current.permissionPending || !current.cameraClosed || !current.uiClosed) return
        pending = null
        AndroidPluginInteractionLease.release(current.presentation.owner)
        if (!current.replied) { current.replied = true; current.callback(current.result!!) }
    }
}
