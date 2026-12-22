package com.moviepilot.pluginhost.runtime

import android.app.Activity
import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.MediaStore
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResult
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import java.io.File
import java.util.UUID

/** ActivityRegistry 中每次启动使用独立 key；旧系统回调永远不能结算复用后的新请求。 */
class AndroidPluginPickerLauncher(
    private val context: Context,
    private val activity: () -> ComponentActivity?,
    /** 可注入私有拍摄输出，测试仍经过正式模式选择和系统 Intent。 */
    private val captureOutput: ((Boolean) -> Pair<File, Uri>)? = null,
) {
    /** 一次系统交互的不可变归属，保留临时相机输出的释放责任。 */
    private class Pending(val owner: Any, val callback: (AndroidPluginPickerOutcome) -> Unit) {
        var launcher: ActivityResultLauncher<Intent>? = null
        var dialog: AlertDialog? = null
        var file: File? = null
        var uri: Uri? = null
    }
    private var pending: Pending? = null

    /** 库和文件走同一个系统 OPEN_DOCUMENT 协调器，HTML 上传也受同一 busy 保护。 */
    fun pick(owner: Any, options: AndroidPluginPickerOptions, callback: (AndroidPluginPickerOutcome) -> Unit) {
        if (pending != null || !AndroidPluginInteractionLease.reserve(owner)) {
            callback(AndroidPluginPickerOutcome.Failed("PICKER_BUSY", 409, "已有选择器正在使用"))
            return
        }
        val current = Pending(owner, callback)
        pending = current
        if (options.source == "camera" && !context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
            fail(current, "UNSUPPORTED", 400, "当前设备没有可用相机")
        } else if (options.source == "camera" && options.mediaType == "any") {
            current.dialog = AlertDialog.Builder(context).setTitle("选择拍摄方式")
                .setItems(arrayOf("拍照", "录像")) { _, index ->
                    if (pending === current) launchCamera(current, index == 1)
                }.setOnCancelListener { settle(current, AndroidPluginPickerOutcome.Cancelled) }.create()
            try { current.dialog?.show() } catch (error: Exception) { fail(current, "PICKER_FAILED", 500, "无法选择拍摄方式") }
        } else if (options.source == "camera") {
            launchCamera(current, options.mediaType == "video")
        } else {
            val mimes = options.intentMimeTypes()
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = if (mimes.size == 1) mimes.single() else "*/*"
                if (mimes.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, mimes.toTypedArray())
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, options.multiple)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            launch(current, intent)
        }
    }

    /** 只撤销相同 owner 的交互，取消注册后旧 registry key 与新请求完全隔离。 */
    fun cancel(owner: Any) {
        val current = pending ?: return
        if (current.owner === owner) settle(current, AndroidPluginPickerOutcome.Failed("HOST_DISPOSED", 409, "插件宿主已释放"))
    }

    /** 宿主 UI 离开时释放其拥有的所有交互与临时文件。 */
    fun dispose() {
        pending?.let { settle(it, AndroidPluginPickerOutcome.Failed("HOST_DISPOSED", 409, "插件宿主已释放")) }
    }

    /** 根据实际拍摄类型生成应用私有输出；不暗中保存到用户相册。 */
    private fun launchCamera(current: Pending, video: Boolean) {
        try {
            val (file, uri) = captureOutput?.invoke(video) ?: createCameraOutput(video)
            current.file = file
            current.uri = uri
            launch(current, Intent(if (video) MediaStore.ACTION_VIDEO_CAPTURE else MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, uri)
                clipData = ClipData.newRawUri("capture", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            })
        } catch (error: Exception) { fail(current, "PICKER_FAILED", 500, "无法启动相机") }
    }

    /** 相机只写可授权的私有缓存文件，不引入相册写入副作用。 */
    private fun createCameraOutput(video: Boolean): Pair<File, Uri> {
        val file = File(File(context.cacheDir, "plugin_camera").apply { mkdirs() }, "capture_${UUID.randomUUID()}.${if (video) "mp4" else "jpg"}")
        return file to FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    }

    /** 每次注册捕获本次 Pending，而不是读取某个可被后来请求覆盖的 callback 槽。 */
    private fun launch(current: Pending, intent: Intent) {
        if (pending !== current) return
        val host = activity()
        if (host == null) { fail(current, "PICKER_FAILED", 500, "当前界面无法打开选择器"); return }
        try {
            current.launcher = host.activityResultRegistry.register("plugin-picker-${UUID.randomUUID()}", ActivityResultContracts.StartActivityForResult()) { result ->
                onResult(current, result)
            }
            current.launcher?.launch(intent)
        } catch (error: ActivityNotFoundException) { fail(current, "UNSUPPORTED", 400, "当前系统没有相应选择器") }
        catch (error: Exception) { fail(current, "PICKER_FAILED", 500, "无法启动系统选择器") }
    }

    /** 系统成功必须有非空 URI；失败结果不能当作空选择成功。 */
    private fun onResult(current: Pending, result: ActivityResult) {
        if (pending !== current) return
        when (result.resultCode) {
            Activity.RESULT_CANCELED -> fail(current, "PICKER_INTERRUPTED", 409, "系统选择器已结束，无法确认是否由用户取消")
            Activity.RESULT_OK -> {
                val uris = current.uri?.let { listOf(it) } ?: result.data?.let { data ->
                    data.clipData?.let { clip -> (0 until clip.itemCount).map { clip.getItemAt(it).uri } } ?: data.data?.let { listOf(it) }
                }.orEmpty()
                if (uris.isEmpty()) fail(current, "PICKER_FAILED", 500, "系统未返回选择资源")
                else {
                    val temporary = current.file
                    current.file = null
                    settle(current, AndroidPluginPickerOutcome.Selected(uris) { temporary?.delete() })
                }
            }
            else -> fail(current, "PICKER_FAILED", 500, "系统选择器处理失败")
        }
    }

    /** 统一一次结算与临时资源回收，先撤销归属再调用可能重入的业务回调。 */
    private fun settle(current: Pending, outcome: AndroidPluginPickerOutcome) {
        if (pending !== current) return
        pending = null
        AndroidPluginInteractionLease.release(current.owner)
        current.launcher?.unregister()
        current.dialog?.setOnCancelListener(null)
        current.dialog?.dismiss()
        current.file?.delete()
        current.callback(outcome)
    }

    /** 将启动异常转换成稳定错误码。 */
    private fun fail(current: Pending, code: String, status: Int, message: String) = settle(current, AndroidPluginPickerOutcome.Failed(code, status, message))
}
