package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull

/**
 * 仪表盘资源读取所属的仓库与认证代次，不保存地址、令牌或用户资料。
 * 同代资料水合保持相等；切换实例、登出或重新登录必定使旧快照失效。
 */
class DashboardResourceSessionSnapshot internal constructor(
    internal val owner: Any,
    internal val generation: Long,
) {
    /** 仅同一仓库归属与同一认证代次的快照相等。 */
    override fun equals(other: Any?): Boolean = other is DashboardResourceSessionSnapshot &&
        owner === other.owner && generation == other.generation

    /** 使用仓库对象身份计算散列，不依赖用户资料。 */
    override fun hashCode(): Int = 31 * System.identityHashCode(owner) + generation.hashCode()

    /** 不向调试输出暴露仓库、认证信息或内部代次。 */
    override fun toString(): String = "DashboardResourceSessionSnapshot"
}

/**
 * 本轮资源读取结果；有效百分比为有限的 0..100，真实零值仍为 0.0。
 * null 表示未请求、缺失或失败，调用方应保留最后成功值并标记陈旧，不能视作零占用。
 */
data class DashboardResourceUsageResult(
    val cpuPercent: Double? = null,
    val memoryPercent: Double? = null,
    val downloader: DashboardDownloaderUsageResult? = null,
)

/** 下载器字节速率和累计下载量；逐字段缺失或无效时为 null，真实零值仍有效。 */
data class DashboardDownloaderUsageResult(
    val downloadSpeed: Double? = null,
    val uploadSpeed: Double? = null,
    val totalDownloadBytes: Double? = null,
)

/** 无缓存和平台依赖的资源百分比解析器；失败及畸形数据一律不补零。 */
internal object DashboardResourceUsageParser {
    private val number = Regex("-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?")

    /** CPU 接受 JSON 数字或逐层 data 包装的数字。 */
    fun cpuPercent(body: String?): Double? = payload(body)?.finiteNumber()?.validPercent()

    /** 内存接受 usage，或完整且有效的 used/total；usage 存在但无效时不掩盖失败。 */
    fun memoryPercent(body: String?): Double? {
        val obj = payload(body) as? JsonObject ?: return null
        if ("usage" in obj) return obj["usage"]?.finiteNumber()?.validPercent()
        val used = obj["used"]?.finiteNumber() ?: return null
        val total = obj["total"]?.finiteNumber() ?: return null
        if (total <= 0.0 || used < 0.0 || used > total) return null
        return (used / total * 100.0).validPercent()
    }

    /** 下载器三项字节计量独立校验，缺字段不补零，不把无效字段钳制成成功读数。 */
    fun downloader(body: String?): DashboardDownloaderUsageResult? {
        val obj = payload(body) as? JsonObject ?: return null
        fun metric(key: String): Double? = obj[key]?.finiteNumber()?.takeIf { it >= 0.0 }
        return DashboardDownloaderUsageResult(
            downloadSpeed = metric("download_speed"),
            uploadSpeed = metric("upload_speed"),
            totalDownloadBytes = metric("download_size"),
        )
    }

    private fun payload(body: String?): JsonElement? {
        if (body.isNullOrBlank()) return null
        var element = try {
            Json.parseToJsonElement(body)
        } catch (_: IllegalArgumentException) {
            return null
        }
        // 资源合同只需少量包装；限制递归层数，避免异常响应无限拆包。
        repeat(8) {
            val obj = element as? JsonObject ?: return element
            if ("success" in obj) {
                val success = obj["success"] as? JsonPrimitive ?: return null
                if (success.isString || success.booleanOrNull != true) return null
            }
            if ("data" !in obj) return obj
            element = obj.getValue("data")
        }
        return null
    }

    private fun JsonElement.finiteNumber(): Double? {
        val primitive = this as? JsonPrimitive ?: return null
        if (primitive.isString || !number.matches(primitive.content)) return null
        return primitive.doubleOrNull?.takeIf { it.isFinite() }
    }

    private fun Double.validPercent(): Double? = takeIf { isFinite() && it in 0.0..100.0 }
}
