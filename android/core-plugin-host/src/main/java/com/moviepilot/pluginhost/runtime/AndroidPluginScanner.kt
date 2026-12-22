package com.moviepilot.pluginhost.runtime

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** 扫码请求的稳定失败，平台异常不通过取消结果掩盖。 */
class AndroidPluginScanException(val code: String, val status: Int, message: String) : Exception(message)

/** 正式扫码驱动的明确结果；只允许自有按钮或返回产生 Cancelled。 */
sealed interface AndroidPluginScanOutcome {
    /** 保留条码文本原文，格式在桥的唯一出口再次验证。 */
    data class Decoded(val value: String, val format: String) : AndroidPluginScanOutcome
    /** 用户明确按下取消或返回。 */
    data object Cancelled : AndroidPluginScanOutcome
    /** 配置、运行、中断、权限或宿主释放失败。 */
    data class Failed(val code: String = "SCAN_FAILED", val status: Int = 500, val message: String = "扫码失败") : AndroidPluginScanOutcome
}

/** 参数解析与原生界面共用的不可变选项，不静默修改插件提示。 */
data class AndroidPluginScanOptions(val prompt: String = "将条码放入取景框") {
    /** 固定跨平台格式白名单和请求语法。 */
    companion object {
        val formats = listOf("QR_CODE", "EAN_8", "EAN_13", "CODE_128", "CODE_39", "PDF_417", "AZTEC", "DATA_MATRIX")

        /** 打开权限和 UI 前拒绝未知字段、错误类型及非法 Unicode 长度。 */
        fun parse(payload: JsonObject, requestId: String): AndroidPluginScanOptions {
            if (!Regex("[!-~]{1,128}").matches(requestId)) invalid()
            if (payload.keys.any { it !in setOf("prompt", "requestId") }) invalid()
            payload["requestId"]?.let {
                if (it !is JsonPrimitive || !it.isString || it.content != requestId || !Regex("[!-~]{1,128}").matches(it.content)) invalid()
            }
            val raw = payload["prompt"] ?: return AndroidPluginScanOptions()
            if (raw !is JsonPrimitive || !raw.isString) invalid()
            val text = raw.content
            val points = text.codePoints().toArray()
            if (points.size !in 1..200 || points.all(::isContractWhitespace) || points.any { it in 0xD800..0xDFFF }) invalid()
            return AndroidPluginScanOptions(text)
        }

        /** Unicode White_Space 加 FEFF，与共享合同保持相同的空白定义。 */
        private fun isContractWhitespace(value: Int): Boolean = value in 0x09..0x0D || value == 0x20 || value == 0x85 || value == 0xA0 || value == 0x1680 || value in 0x2000..0x200A || value in listOf(0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF)

        /** 解析失败不泄漏扫码原文。 */
        private fun invalid(): Nothing = throw AndroidPluginScanException("INVALID_REQUEST", 400, "扫码参数无效")
    }
}

/** 进程唯一的插件原生交互租约，跨 Activity、WebView 和权限等待保持互斥。 */
object AndroidPluginInteractionLease {
    private var owner: Any? = null

    /** 预留权限等待期间的展示和相机归属；同一 owner 可继续进入真实驱动。 */
    @Synchronized fun reserve(candidate: Any): Boolean {
        if (owner != null && owner !== candidate) return false
        owner = candidate
        return true
    }

    /** 旧回调只能释放自身租约，不能清空后来请求。 */
    @Synchronized fun release(candidate: Any) { if (owner === candidate) owner = null }

    /** 关闭期间仍返回 busy，不能仅因 UI 已隐藏就开始另一相机。 */
    @Synchronized fun isHeldBy(candidate: Any): Boolean = owner === candidate
}
