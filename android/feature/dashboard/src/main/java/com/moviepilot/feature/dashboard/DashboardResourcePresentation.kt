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
    val invalidValue = reading.value?.let { !it.isFinite() || it < 0.0 } == true
    return when {
        reading.failed || invalidValue -> if (lastSuccess == null) "更新失败 · 暂无读数" else "更新失败 · $lastSuccess"
        !active -> if (lastSuccess == null) "已暂停" else "已暂停 · $lastSuccess"
        reading.stale || reading.value == null || lastSuccess == null ->
            if (lastSuccess == null) "正在获取" else "数据待更新 · $lastSuccess"
        else -> "每 3 秒更新 · $lastSuccess"
    }
}

/**
 * 下载器只接受有限且非负的字节速率；真实零显示 `0 B/s`，缺失、负数和非有限值显示破折号。
 * 沿用 B/s、KB/s、MB/s 单位与一位小数，极大有限值用科学计数法避免整数溢出和超长排版。
 */
internal fun dashboardDownloaderSpeedLabel(value: Double?): String {
    if (!isDashboardDownloaderValueValid(value)) return "—"
    val bytesPerSecond = requireNotNull(value)
    return when {
        bytesPerSecond == 0.0 -> "0 B/s"
        bytesPerSecond >= 1024.0 * 1024.0 ->
            dashboardDownloaderScaledLabel(bytesPerSecond / (1024.0 * 1024.0), "MB/s", 1)
        bytesPerSecond >= 1024.0 -> dashboardDownloaderScaledLabel(bytesPerSecond / 1024.0, "KB/s", 1)
        else -> "${bytesPerSecond.toInt()} B/s"
    }
}

/** 累计下载量独立格式化；真实零为 `0 B`，未知或非法值不复用整页存储统计或补零。 */
internal fun dashboardDownloaderTotalLabel(value: Double?): String {
    if (!isDashboardDownloaderValueValid(value)) return "—"
    val bytes = requireNotNull(value)
    return when {
        bytes == 0.0 -> "0 B"
        bytes >= 1024.0 * 1024.0 * 1024.0 * 1024.0 ->
            dashboardDownloaderScaledLabel(bytes / (1024.0 * 1024.0 * 1024.0 * 1024.0), "TB", 2)
        bytes >= 1024.0 * 1024.0 * 1024.0 ->
            dashboardDownloaderScaledLabel(bytes / (1024.0 * 1024.0 * 1024.0), "GB", 1)
        bytes >= 1024.0 * 1024.0 -> dashboardDownloaderScaledLabel(bytes / (1024.0 * 1024.0), "MB", 1)
        bytes >= 1024.0 -> dashboardDownloaderScaledLabel(bytes / 1024.0, "KB", 1)
        else -> "${bytes.toInt()} B"
    }
}

/**
 * 仅前台启用且两项速度均有合法、成功时间明确的新鲜读数时，才宣称运行中或空闲。
 * 一项失败、未知、陈旧或暂停均给出保守状态；累计量的更新时间不能替代任一速度的成功时间。
 */
internal fun dashboardDownloaderHeaderLabel(
    downloadSpeed: DashboardResourceReading,
    uploadSpeed: DashboardResourceReading,
    active: Boolean,
): String {
    val speeds = listOf(downloadSpeed, uploadSpeed)
    return when {
        !active -> "已暂停"
        speeds.any { it.failed || (it.value != null && !isDashboardDownloaderValueValid(it.value)) } -> "更新失败"
        speeds.any { it.value == null || it.updatedAtMs == null } ->
            if (speeds.any { it.updatedAtMs != null }) "数据待更新" else "正在获取"
        speeds.any { it.stale } -> "数据待更新"
        speeds.any { requireNotNull(it.value) > 0.0 } -> "运行中"
        else -> "空闲"
    }
}

/** 逐字段复用资源状态和最后成功时间；保留的旧读数显式标注陈旧，不能被其他字段成功冲淡。 */
internal fun dashboardDownloaderReadingStatusLabel(
    reading: DashboardResourceReading,
    active: Boolean,
    zoneId: ZoneId = ZoneId.systemDefault(),
): String {
    val status = dashboardResourceStatusLabel(reading = reading, active = active, zoneId = zoneId)
    val retained = isDashboardDownloaderValueValid(reading.value) && reading.updatedAtMs != null
    return if (retained && (reading.failed || reading.stale || !active)) "陈旧 · $status" else status
}

/** 下载器字段共用非负有限数值约束，不将空值或失败解读为零。 */
private fun isDashboardDownloaderValueValid(value: Double?): Boolean =
    value != null && value.isFinite() && value >= 0.0

/** 不改变现有常用单位；仅将超过十亿单位的极值压缩为可读的科学计数形式。 */
private fun dashboardDownloaderScaledLabel(value: Double, unit: String, decimals: Int): String =
    if (value >= 1_000_000_000.0) String.format("%.1e %s", value, unit)
    else String.format("%.${decimals}f %s", value, unit)
