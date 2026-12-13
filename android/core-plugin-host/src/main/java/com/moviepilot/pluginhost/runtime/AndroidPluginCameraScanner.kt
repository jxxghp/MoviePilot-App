package com.moviepilot.pluginhost.runtime

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.Observer
import java.util.concurrent.Executors

/** 真实相机驱动边界；测试替换系统后端，但正式协调器仍决定关闭和响应时序。 */
interface AndroidPluginScanCamera {
    /** 配置预览并开始处理帧，所有结果回调归本次 session。 */
    fun start(preview: PreviewView, lifecycleOwner: LifecycleOwner, outcome: (AndroidPluginScanOutcome) -> Unit)
    /** 必须在实际 CLOSED 后才调用 closed，未启动相机可直接确认。 */
    fun stop(closed: () -> Unit)
}

/** CameraX 正式驱动，只解绑本请求的两个 usecase，不关闭进程共享 provider。 */
class AndroidPluginCameraScanner(private val context: Context) : AndroidPluginScanCamera {
    private val main = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val frames = AndroidPluginScanFrameProcessor()
    private var provider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    private val preview = Preview.Builder().build()
    private val analysis = ImageAnalysis.Builder().setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_YUV_420_888).setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
    @Volatile private var stopped = false
    private var bound = false
    private var outcome: ((AndroidPluginScanOutcome) -> Unit)? = null
    private var closeCallback: (() -> Unit)? = null
    private var closed = false
    private val closeGate = AndroidPluginCameraCloseGate(::acknowledgeClosed)
    private val stateObserver = Observer<CameraState> { state ->
        closeGate.onState(state.type == CameraState.Type.CLOSED)
        if (!stopped && state.error != null) outcome?.invoke(cameraFailure(state.error!!.code))
    }

    /** Provider future 完成后重新核对停止状态，晚到任务不能重新打开相机。 */
    override fun start(preview: PreviewView, lifecycleOwner: LifecycleOwner, outcome: (AndroidPluginScanOutcome) -> Unit) {
        check(Looper.myLooper() == Looper.getMainLooper())
        this.outcome = outcome
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            if (!stopped) try {
                val available = future.get()
                provider = available
                val selector = when {
                    available.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA) -> CameraSelector.DEFAULT_BACK_CAMERA
                    available.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA) -> CameraSelector.DEFAULT_FRONT_CAMERA
                    else -> { outcome(AndroidPluginScanOutcome.Failed("UNSUPPORTED", 501, "当前设备没有可用相机")); return@addListener }
                }
                this.preview.setSurfaceProvider(preview.surfaceProvider)
                analysis.setAnalyzer(executor, ::analyze)
                camera = available.bindToLifecycle(lifecycleOwner, selector, this.preview, analysis)
                bound = true
                camera!!.cameraInfo.cameraState.observeForever(stateObserver)
            } catch (_: SecurityException) { outcome(AndroidPluginScanOutcome.Failed("PERMISSION_DENIED", 403, "未获得相机权限")) }
            catch (_: Exception) { fail("无法启动扫码相机") }
        }, ContextCompat.getMainExecutor(context))
    }

    /** 每帧无论过期、无结果或异常都精确归还一次，内容不写日志或磁盘。 */
    private fun analyze(image: ImageProxy) {
        frames.process({
            val plane = image.planes.first()
            val crop = image.cropRect
            AndroidPluginLumaFrame(plane.buffer, image.width, image.height, plane.rowStride, plane.pixelStride, crop.left, crop.top, crop.width(), crop.height(), image.imageInfo.rotationDegrees)
        }, { image.close() }) { result -> main.post { if (!stopped) outcome?.invoke(result) } }
    }

    /** 先禁止新帧，再清 analyzer 和 scoped unbind；真实 CLOSED 才解除相机租约。 */
    override fun stop(closed: () -> Unit) {
        check(Looper.myLooper() == Looper.getMainLooper())
        if (this.closed) { closed(); return }
        if (stopped) return
        stopped = true
        frames.stop()
        outcome = null
        closeCallback = closed
        analysis.clearAnalyzer()
        executor.execute { main.post { closeGate.onFramesDrained() } }
        executor.shutdown()
        if (!bound) { closeGate.confirmNeverBound(); return }
        closeGate.requestClose()
        try { provider?.unbind(preview, analysis); closeGate.onUnbound() } catch (_: Exception) { /* 未确认关闭时保持租约，不能伪装 CLOSED。 */ }
        // unbind 只发起关闭；不能读取 bind 前的初始 CLOSED 作为关闭回执。
    }

    /** 保留一次关闭回执，晚到 CLOSED 不会重复释放协调器。 */
    private fun acknowledgeClosed() {
        if (closed) return
        closed = true
        camera?.cameraInfo?.cameraState?.removeObserver(stateObserver)
        val callback = closeCallback
        closeCallback = null
        callback?.invoke()
    }

    /** 系统错误以失败返回，由协调器统一停止、关闭和清理界面。 */
    private fun fail(message: String) { outcome?.invoke(AndroidPluginScanOutcome.Failed(message = message)) }

    /** 系统策略拒绝与相机占用保留准确语义，其它配置/运行错误均明确失败。 */
    companion object {
        /** CameraState 公共错误码转换为稳定插件错误，不暴露设备内部异常。 */
        fun cameraFailure(code: Int): AndroidPluginScanOutcome.Failed = when (code) {
            CameraState.ERROR_CAMERA_DISABLED -> AndroidPluginScanOutcome.Failed("PERMISSION_DENIED", 403, "系统限制了相机访问")
            CameraState.ERROR_CAMERA_IN_USE, CameraState.ERROR_MAX_CAMERAS_IN_USE -> AndroidPluginScanOutcome.Failed("SCAN_BUSY", 409, "相机正在使用")
            else -> AndroidPluginScanOutcome.Failed(message = "相机无法继续扫码")
        }
    }
}
