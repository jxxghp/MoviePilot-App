package com.moviepilot.feature.dashboard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId

/** CPU / 内存未知、零值与失败提示的展示契约。 */
class DashboardResourcePresentationTest {
    @Test fun missingReadingIsNotZero() {
        assertEquals("—", dashboardResourcePercentLabel(null))
        assertEquals(0f, dashboardResourceProgress(null), 0f)
    }

    @Test fun genuineZeroRemainsZeroAndEmptyProgress() {
        assertTrue(dashboardResourcePercentLabel(0.0).endsWith("%"))
        assertEquals(0f, dashboardResourceProgress(0.0), 0f)
    }

    @Test fun invalidValuesAreNeverRenderedAsRealUsage() {
        listOf(Double.NaN, Double.POSITIVE_INFINITY, -1.0, 100.1).forEach {
            assertEquals("—", dashboardResourcePercentLabel(it))
            assertEquals(0f, dashboardResourceProgress(it), 0f)
        }
    }

    @Test fun validProgressUsesFullRange() {
        assertEquals(0.001f, dashboardResourceProgress(0.1), 0.000001f)
        assertEquals(1f, dashboardResourceProgress(100.0), 0f)
    }

    @Test fun initialReadHasLoadingStatusNotSuccess() {
        assertEquals("正在获取", dashboardResourceStatusLabel(DashboardResourceReading(), true))
    }

    @Test fun errorWithoutSuccessHasNoInventedTimestamp() {
        assertEquals("更新失败 · 暂无读数", dashboardResourceStatusLabel(DashboardResourceReading(failed = true), true))
    }

    @Test fun errorRetainsLastSuccessTime() {
        val reading = DashboardResourceReading(value = 12.0, updatedAtMs = 0L, stale = true, failed = true)
        assertEquals("更新失败 · 上次成功 00:00:00", dashboardResourceStatusLabel(reading, true, ZoneId.of("UTC")))
    }

    @Test fun pausedCachedReadingIsNotFresh() {
        val reading = DashboardResourceReading(value = 22.0, updatedAtMs = 0L, stale = true)
        assertEquals("已暂停 · 上次成功 00:00:00", dashboardResourceStatusLabel(reading, false, ZoneId.of("UTC")))
    }

    @Test fun successfulReadingNamesPollingAndUpdateTime() {
        val reading = DashboardResourceReading(value = 22.0, updatedAtMs = 0L, stale = false)
        assertEquals("每 3 秒更新 · 上次成功 00:00:00", dashboardResourceStatusLabel(reading, true, ZoneId.of("UTC")))
    }

    @Test fun pendingCachedReadingExplicitlyMarksStale() {
        val reading = DashboardResourceReading(value = 22.0, updatedAtMs = 0L, stale = true)
        assertEquals("数据待更新 · 上次成功 00:00:00", dashboardResourceStatusLabel(reading, true, ZoneId.of("UTC")))
    }
}
