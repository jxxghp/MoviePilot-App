package com.moviepilot.feature.dashboard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId
import java.util.Locale

/** 下载器的纯 JVM 展示契约：未知不补零、各字段失败独立、缓存不冒充实时状态。 */
class DashboardDownloaderPresentationTest {
    private val utc = ZoneId.of("UTC")

    private fun fresh(value: Double, at: Long = 0L) = DashboardResourceReading(
        value = value,
        updatedAtMs = at,
        stale = false,
    )

    /** 未读到的速率、累计量和标题均保持未知，不虚构零或空闲。 */
    @Test fun initialUnknownDoesNotInventIdleOrZero() {
        val unknown = DashboardResourceReading()
        assertEquals("—", dashboardDownloaderSpeedLabel(unknown.value))
        assertEquals("—", dashboardDownloaderTotalLabel(unknown.value))
        assertEquals("正在获取", dashboardDownloaderHeaderLabel(unknown, unknown, true))
        assertEquals("正在获取", dashboardDownloaderReadingStatusLabel(unknown, true, utc))
    }

    /** 后端真实返回零且两向均新鲜时，才能显示零与空闲。 */
    @Test fun genuineZeroIsVisibleAndMayBeIdleWhenFresh() {
        val zero = fresh(0.0)
        assertEquals("0 B/s", dashboardDownloaderSpeedLabel(zero.value))
        assertEquals("0 B", dashboardDownloaderTotalLabel(zero.value))
        assertEquals("空闲", dashboardDownloaderHeaderLabel(zero, zero, true))
        assertEquals("每 3 秒更新 · 上次成功 00:00:00", dashboardDownloaderReadingStatusLabel(zero, true, utc))
    }

    /** 负值、NaN 和任意无穷值均不是可显示的速率或累计量。 */
    @Test fun invalidValuesAreNeverFormattedAsRealMetrics() {
        listOf(-1.0, -Double.MIN_VALUE, Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY).forEach { value ->
            assertEquals("—", dashboardDownloaderSpeedLabel(value))
            assertEquals("—", dashboardDownloaderTotalLabel(value))
            assertEquals("更新失败", dashboardDownloaderHeaderLabel(fresh(value), fresh(0.0), true))
            assertTrue(dashboardDownloaderReadingStatusLabel(fresh(value), true, utc).startsWith("更新失败"))
        }
    }

    /** 常用速度保持原有 B/s、KB/s、MB/s 单位和小数位。 */
    @Test fun normalSpeedUnitsAndPrecisionRemainCompatible() = withUsLocale {
        assertEquals("1 B/s", dashboardDownloaderSpeedLabel(1.0))
        assertEquals("1023 B/s", dashboardDownloaderSpeedLabel(1023.0))
        assertEquals("1.0 KB/s", dashboardDownloaderSpeedLabel(1024.0))
        assertEquals("1.5 KB/s", dashboardDownloaderSpeedLabel(1536.0))
        assertEquals("1.0 MB/s", dashboardDownloaderSpeedLabel(1024.0 * 1024.0))
        assertEquals("1.5 MB/s", dashboardDownloaderSpeedLabel(1.5 * 1024.0 * 1024.0))
    }

    /** 累计量从字节开始显示，保留原有 GB 一位、TB 两位精度。 */
    @Test fun totalBytesUseReadableUnitsWithoutInventingZero() = withUsLocale {
        assertEquals("1 B", dashboardDownloaderTotalLabel(1.0))
        assertEquals("1.0 KB", dashboardDownloaderTotalLabel(1024.0))
        assertEquals("1.0 MB", dashboardDownloaderTotalLabel(1024.0 * 1024.0))
        assertEquals("1.0 GB", dashboardDownloaderTotalLabel(1024.0 * 1024.0 * 1024.0))
        assertEquals("1.00 TB", dashboardDownloaderTotalLabel(1024.0 * 1024.0 * 1024.0 * 1024.0))
    }

    /** 超出 Int 和 Long 的有限速率仍可显示，不能溢出或产生超长数字。 */
    @Test fun veryLargeFiniteSpeedRemainsBoundedAndValid() = withUsLocale {
        assertEquals("2048.0 MB/s", dashboardDownloaderSpeedLabel(Int.MAX_VALUE.toDouble() + 1.0))
        val label = dashboardDownloaderSpeedLabel(Double.MAX_VALUE)
        assertTrue(label.endsWith(" MB/s"))
        assertTrue(label.contains("e+"))
        assertTrue(label.length < 24)
        assertFalse(label.contains("Infinity"))
        assertFalse(label.contains("NaN"))
        assertEquals("运行中", dashboardDownloaderHeaderLabel(fresh(Double.MAX_VALUE), fresh(0.0), true))
    }

    /** 极大累计量也不会造成科学计数前的 Double 溢出。 */
    @Test fun veryLargeFiniteTotalRemainsBounded() = withUsLocale {
        val label = dashboardDownloaderTotalLabel(Double.MAX_VALUE)
        assertTrue(label.endsWith(" TB"))
        assertTrue(label.length < 24)
        assertFalse(label.contains("Infinity"))
    }

    /** 任一方向的成功正速率与另一方向的成功零同时存在时，标题为运行中。 */
    @Test fun eitherFreshPositiveDirectionMakesHeaderRunning() {
        assertEquals("运行中", dashboardDownloaderHeaderLabel(fresh(1024.0), fresh(0.0), true))
        assertEquals("运行中", dashboardDownloaderHeaderLabel(fresh(0.0), fresh(1024.0), true))
    }

    /** 一向成功不能替另一向未知值推断空闲。 */
    @Test fun partiallyUnknownSpeedDoesNotClaimIdleOrRunning() {
        val unknown = DashboardResourceReading()
        assertEquals("数据待更新", dashboardDownloaderHeaderLabel(fresh(0.0), unknown, true))
        assertEquals("数据待更新", dashboardDownloaderHeaderLabel(unknown, fresh(2048.0), true))
    }

    /** 已有数值但没有成功时间仍是未验证结果，而不是新鲜读数。 */
    @Test fun valuesWithoutSuccessfulTimestampsDoNotClaimFreshness() {
        val missingTime = DashboardResourceReading(value = 0.0, stale = false)
        assertEquals("正在获取", dashboardDownloaderHeaderLabel(missingTime, missingTime, true))
        assertEquals("正在获取", dashboardDownloaderReadingStatusLabel(missingTime, true, utc))
    }

    /** 旧缓存即使是零，也只能显示待更新和陈旧，而不能称为空闲或实时成功。 */
    @Test fun staleCachedZeroDoesNotClaimRealtimeIdle() {
        val staleZero = fresh(0.0).copy(stale = true)
        assertEquals("0 B/s", dashboardDownloaderSpeedLabel(staleZero.value))
        assertEquals("数据待更新", dashboardDownloaderHeaderLabel(staleZero, staleZero, true))
        val status = dashboardDownloaderReadingStatusLabel(staleZero, true, utc)
        assertEquals("陈旧 · 数据待更新 · 上次成功 00:00:00", status)
        assertFalse(status.contains("每 3 秒更新"))
    }

    /** 一项旧的正速率也不能让卡片冒称当前运行中。 */
    @Test fun oneStaleSpeedBlocksRunningAndIdleHeaders() {
        assertEquals("数据待更新", dashboardDownloaderHeaderLabel(fresh(12.0).copy(stale = true), fresh(0.0), true))
        assertEquals("数据待更新", dashboardDownloaderHeaderLabel(fresh(0.0), fresh(0.0).copy(stale = true), true))
    }

    /** 首次失败不显示零或虚构上次成功时间。 */
    @Test fun firstFailureKeepsUnknownAndHasNoInventedTimestamp() {
        val failed = DashboardResourceReading(failed = true)
        assertEquals("—", dashboardDownloaderSpeedLabel(failed.value))
        assertEquals("—", dashboardDownloaderTotalLabel(failed.value))
        assertEquals("更新失败", dashboardDownloaderHeaderLabel(failed, fresh(0.0), true))
        assertEquals("更新失败 · 暂无读数", dashboardDownloaderReadingStatusLabel(failed, true, utc))
    }

    /** 下载失败保留自己的数值和旧成功时间，上传成功不会刷新下载状态。 */
    @Test fun partialSpeedFailureRetainsItsOwnValueAndTimestamp() = withUsLocale {
        val download = fresh(2048.0).copy(stale = true, failed = true)
        val upload = fresh(0.0, at = 3_000L)
        assertEquals("2.0 KB/s", dashboardDownloaderSpeedLabel(download.value))
        assertEquals("更新失败", dashboardDownloaderHeaderLabel(download, upload, true))
        assertEquals("更新失败", dashboardDownloaderHeaderLabel(upload, download, true))
        assertEquals("陈旧 · 更新失败 · 上次成功 00:00:00", dashboardDownloaderReadingStatusLabel(download, true, utc))
        assertEquals("每 3 秒更新 · 上次成功 00:00:03", dashboardDownloaderReadingStatusLabel(upload, true, utc))
    }

    /** 累计量单独失败时保留旧值和旧时间，两向速率仍按各自新鲜状态显示。 */
    @Test fun failedTotalIsVisibleWithoutOverwritingSuccessfulSpeedTimes() = withUsLocale {
        val download = fresh(1024.0, at = 6_000L)
        val upload = fresh(0.0, at = 6_000L)
        val total = fresh(4096.0).copy(stale = true, failed = true)
        assertEquals("运行中", dashboardDownloaderHeaderLabel(download, upload, true))
        assertEquals("4.0 KB", dashboardDownloaderTotalLabel(total.value))
        assertEquals("陈旧 · 更新失败 · 上次成功 00:00:00", dashboardDownloaderReadingStatusLabel(total, true, utc))
        assertEquals("每 3 秒更新 · 上次成功 00:00:06", dashboardDownloaderReadingStatusLabel(download, true, utc))
    }

    /** 累计量成功不为仍失败的两项速度提供“共同更新时间”。 */
    @Test fun successfulTotalCannotFreshenFailedZeroSpeed() {
        val zero = fresh(0.0).copy(stale = true, failed = true)
        val total = fresh(4096.0, at = 9_000L)
        assertEquals("更新失败", dashboardDownloaderHeaderLabel(zero, zero, true))
        assertEquals("陈旧 · 更新失败 · 上次成功 00:00:00", dashboardDownloaderReadingStatusLabel(zero, true, utc))
        assertEquals("每 3 秒更新 · 上次成功 00:00:09", dashboardDownloaderReadingStatusLabel(total, true, utc))
    }

    /** 页面不可见、后台或模块停用后，缓存零不能标为当前空闲。 */
    @Test fun pausedCachedReadingsAreExplicitlyStaleNotRealtime() {
        val zero = fresh(0.0)
        assertEquals("已暂停", dashboardDownloaderHeaderLabel(zero, zero, false))
        assertEquals("陈旧 · 已暂停 · 上次成功 00:00:00", dashboardDownloaderReadingStatusLabel(zero, false, utc))
        assertEquals("已暂停", dashboardDownloaderHeaderLabel(DashboardResourceReading(), DashboardResourceReading(), false))
        assertEquals("已暂停", dashboardDownloaderReadingStatusLabel(DashboardResourceReading(), false, utc))
    }

    /** 状态颜色所依赖的失败标记不被展示函数修改，后续恢复成功可独立清除陈旧。 */
    @Test fun successfulRecoveryUsesNewTimestampWithoutMutatingOldReading() {
        val failed = fresh(2048.0).copy(stale = true, failed = true)
        val recovered = fresh(0.0, at = 12_000L)
        assertTrue(dashboardDownloaderReadingStatusLabel(failed, true, utc).startsWith("陈旧 · 更新失败"))
        assertEquals("每 3 秒更新 · 上次成功 00:00:12", dashboardDownloaderReadingStatusLabel(recovered, true, utc))
        assertEquals("空闲", dashboardDownloaderHeaderLabel(recovered, recovered, true))
        assertTrue(failed.failed)
        assertEquals(0L, failed.updatedAtMs)
    }

    private fun withUsLocale(block: () -> Unit) {
        val previous = Locale.getDefault()
        try {
            Locale.setDefault(Locale.US)
            block()
        } finally {
            Locale.setDefault(previous)
        }
    }
}
