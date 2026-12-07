package com.moviepilot.feature.dashboard

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** 百分比与进度条共用合法读数，未知或读取失败不伪装为零。 */
internal fun dashboardResourcePercentLabel(value: Double?): String =
    value?.takeIf { it.isFinite() && it in 0.0..100.0 }
        ?.let { String.format("%.1f%%", it) } ?: "—"

/** 真实零占用绘制空进度，不沿用旧卡片的 3% 最小填充。 */
internal fun dashboardResourceProgress(value: Double?): Float =
    value?.takeIf { it.isFinite() && it in 0.0..100.0 }?.div(100.0)?.toFloat() ?: 0f

/** 显示最后成功时间及失败/暂停状态，不将缓存读数误标成实时成功结果。 */
internal fun dashboardResourceStatusLabel(
    reading: DashboardResourceReading,
    active: Boolean,
    zoneId: ZoneId = ZoneId.systemDefault(),
): String {
    val lastSuccess = reading.updatedAtMs?.let {
        "上次成功 ${DateTimeFormatter.ofPattern("HH:mm:ss").withZone(zoneId).format(Instant.ofEpochMilli(it))}"
    }
    return when {
        reading.failed -> if (lastSuccess == null) "更新失败 · 暂无读数" else "更新失败 · $lastSuccess"
        !active -> if (lastSuccess == null) "已暂停" else "已暂停 · $lastSuccess"
        reading.stale -> if (lastSuccess == null) "正在获取" else "数据待更新 · $lastSuccess"
        else -> "每 3 秒更新 · $lastSuccess"
    }
}
