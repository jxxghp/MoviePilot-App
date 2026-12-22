package com.moviepilot.feature.dashboard

import kotlin.math.ceil
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull

/** 单卡展示状态；失败、暂停及刷新中均保留最后成功正文与成功时间，不把失败当空文档。 */
internal data class PluginDashboardCardState(
    val body: String? = null,
    val updatedAtMs: Long? = null,
    val loading: Boolean = false,
    val error: Boolean = false,
    val stale: Boolean = true,
    val refreshIntervalMs: Long? = null,
    val consecutiveFailures: Int = 0,
)

/** 带会话归属的不可变快照；缓存同步方必须核对 session，不能把旧快照写入新会话缓存。 */
internal data class PluginDashboardMonitorState<S>(
    val session: S? = null,
    val cards: Map<String, PluginDashboardCardState> = emptyMap(),
)

/**
 * 只读取文档根或一层 data 包装中的 attrs.refresh，不另建通用插件文档模型。
 * 接受有限正数及数字字符串，单位为秒；先夹紧至 5..86400 秒再向上取整为毫秒。
 * 缺失、非法或非正值代表不自动轮询；根 attrs 存在时优先于 data.attrs。
 * 此函数只解释调度属性，正文是否成功由注入的 fetch 合同决定。
 */
internal fun pluginDashboardRefreshIntervalMs(body: String?): Long? {
    if (body.isNullOrBlank()) return null
    val root = try {
        Json.parseToJsonElement(body) as? JsonObject
    } catch (_: IllegalArgumentException) {
        null
    } ?: return null
    val attrs = if ("attrs" in root) root["attrs"] as? JsonObject else {
        (root["data"] as? JsonObject)?.get("attrs") as? JsonObject
    } ?: return null
    val primitive = attrs["refresh"] as? JsonPrimitive ?: return null
    val seconds = primitive.doubleOrNull?.takeIf { it.isFinite() && it > 0.0 } ?: return null
    return ceil(seconds.coerceIn(5.0, 86_400.0) * 1_000.0).toLong()
}

/** 纯展示文案；刷新失败但仍有正文时明确告知正在显示上次成功内容。 */
internal fun pluginDashboardStatusLabel(card: PluginDashboardCardState, active: Boolean): String = when {
    card.loading -> if (card.body == null) "正在获取" else "正在更新 · 显示上次内容"
    card.error -> if (card.body == null) "更新失败 · 暂无内容" else "更新失败 · 显示上次内容"
    !active -> if (card.body == null) "已暂停 · 暂无内容" else "已暂停 · 显示上次内容"
    card.body == null -> "等待获取"
    card.stale -> "待更新 · 显示上次内容"
    else -> "已更新"
}
