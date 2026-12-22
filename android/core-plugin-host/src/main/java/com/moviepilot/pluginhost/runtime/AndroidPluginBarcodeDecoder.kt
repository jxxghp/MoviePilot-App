package com.moviepilot.pluginhost.runtime

import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.NotFoundException
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import java.nio.ByteBuffer

/** 相机亮度平面，不持有 ImageProxy；复制和解码后立即归还相机帧。 */
data class AndroidPluginLumaFrame(
    val buffer: ByteBuffer, val width: Int, val height: Int, val rowStride: Int, val pixelStride: Int,
    val left: Int = 0, val top: Int = 0, val cropWidth: Int = width, val cropHeight: Int = height, val rotation: Int = 0,
)

/** 随包 ZXing 正式解码器；无条码是正常帧，意外错误才结束扫描。 */
class AndroidPluginBarcodeDecoder {
    private val reader = MultiFormatReader().apply { setHints(mapOf(DecodeHintType.POSSIBLE_FORMATS to nativeFormats.keys.toList())) }

    /** 复制带步长/裁剪的 Y 平面，旋转到显示朝向再做真实图像解码。 */
    fun decode(frame: AndroidPluginLumaFrame): AndroidPluginScanOutcome.Decoded? {
        val (bytes, width, height) = copyLuma(frame)
        return try {
            val result = reader.decodeWithState(BinaryBitmap(HybridBinarizer(PlanarYUVLuminanceSource(bytes, width, height, 0, 0, width, height, false))))
            val format = nativeFormats[result.barcodeFormat] ?: throw AndroidPluginScanException("SCAN_FAILED", 500, "扫码格式无效")
            if (result.text.isNullOrEmpty()) throw AndroidPluginScanException("SCAN_FAILED", 500, "扫码内容为空")
            AndroidPluginScanOutcome.Decoded(result.text, format)
        } catch (_: NotFoundException) { null } finally { reader.reset() }
    }

    /** 穷举实际解码格式，不能把将来新增 enum 自动泄漏为公开合同。 */
    companion object {
        private val nativeFormats = mapOf(BarcodeFormat.QR_CODE to "QR_CODE", BarcodeFormat.EAN_8 to "EAN_8", BarcodeFormat.EAN_13 to "EAN_13", BarcodeFormat.CODE_128 to "CODE_128", BarcodeFormat.CODE_39 to "CODE_39", BarcodeFormat.PDF_417 to "PDF_417", BarcodeFormat.AZTEC to "AZTEC", BarcodeFormat.DATA_MATRIX to "DATA_MATRIX")

        /** 独立复制 buffer 的有效区间，不读 padding，也不修改系统 position。 */
        fun copyLuma(frame: AndroidPluginLumaFrame): Triple<ByteArray, Int, Int> {
            require(frame.width > 0 && frame.height > 0 && frame.rowStride > 0 && frame.pixelStride > 0)
            require(frame.left >= 0 && frame.top >= 0 && frame.cropWidth > 0 && frame.cropHeight > 0)
            require(frame.left.toLong() + frame.cropWidth <= frame.width && frame.top.toLong() + frame.cropHeight <= frame.height)
            require(frame.rotation in setOf(0, 90, 180, 270))
            require(frame.cropWidth.toLong() * frame.cropHeight <= 16 * 1024 * 1024)
            require((frame.width - 1L) * frame.pixelStride < frame.rowStride)
            val source = frame.buffer.duplicate()
            val start = source.position().toLong()
            val last = start + (frame.top + frame.cropHeight - 1L) * frame.rowStride + (frame.left + frame.cropWidth - 1L) * frame.pixelStride
            require(last < source.limit())
            val rotated = frame.rotation == 90 || frame.rotation == 270
            val width = if (rotated) frame.cropHeight else frame.cropWidth
            val height = if (rotated) frame.cropWidth else frame.cropHeight
            val result = ByteArray(width * height)
            for (y in 0 until frame.cropHeight) for (x in 0 until frame.cropWidth) {
                val value = source.get((start + (frame.top + y).toLong() * frame.rowStride + (frame.left + x).toLong() * frame.pixelStride).toInt())
                val index = when (frame.rotation) {
                    90 -> x * width + frame.cropHeight - 1 - y
                    180 -> (frame.cropHeight - 1 - y) * width + frame.cropWidth - 1 - x
                    270 -> (frame.cropWidth - 1 - x) * width + y
                    else -> y * width + x
                }
                result[index] = value
            }
            return Triple(result, width, height)
        }
    }
}

/** 正式帧处理边界，cleanup 或解码异常都不能遗漏 ImageProxy 的一次归还。 */
class AndroidPluginScanFrameProcessor(
    private val decode: (AndroidPluginLumaFrame) -> AndroidPluginScanOutcome.Decoded? = AndroidPluginBarcodeDecoder()::decode,
) {
    @Volatile private var active = true

    /** 停止后未处理和处理中帧均不得再产生结果，但仍必须归还自身资源。 */
    fun stop() { active = false }

    /** 相机 adapter 在这里提供亮度平面与 close，finally 是正式生产关闭路径。 */
    fun process(frame: () -> AndroidPluginLumaFrame, release: () -> Unit, outcome: (AndroidPluginScanOutcome) -> Unit) {
        try {
            if (active) {
                val result = decode(frame())
                if (active && result != null) outcome(result)
            }
        } catch (_: Exception) { if (active) outcome(AndroidPluginScanOutcome.Failed(message = "无法处理扫码图像")) }
        finally { release() }
    }
}

/** CameraState 的真实关闭门，初始 CLOSED 不能替代解绑后的硬件关闭事件。 */
class AndroidPluginCameraCloseGate(private val closed: () -> Unit) {
    private var sequence = 0L
    private var stopSequence = Long.MAX_VALUE
    private var sawNonClosed = false
    private var lastClosed = true
    private var unbound = false
    private var framesDrained = false
    private var acknowledged = false

    /** 只接收正式 CameraState 流中的状态，记录本次相机是否真正离开初始关闭态。 */
    fun onState(isClosed: Boolean) {
        sequence++
        lastClosed = isClosed
        if (!isClosed) sawNonClosed = true
        acknowledgeIfClosed()
    }

    /** 在 scoped unbind 前冻结事件代次，防止初始值或旧状态解锁。 */
    fun requestClose() { stopSequence = sequence }

    /** scoped unbind 调用完成与真实关闭状态必须同时满足。 */
    fun onUnbound() { unbound = true; acknowledgeIfClosed() }

    /** 分析 executor 已归还最后一帧，硬件关闭不能抢先释放仍在解码的资源。 */
    fun onFramesDrained() { framesDrained = true; acknowledgeIfClosed() }

    /** Provider future 仍未绑定时没有设备资源；仍等待分析队列回收。 */
    fun confirmNeverBound() { unbound = true; sawNonClosed = true; lastClosed = true; acknowledgeIfClosed() }

    /** 确认一次物理关闭，重复事件不能再次调用租约释放。 */
    private fun acknowledgeIfClosed() {
        if (!acknowledged && unbound && framesDrained && lastClosed && (sawNonClosed || sequence > stopSequence)) {
            acknowledged = true
            closed()
        }
    }
}
