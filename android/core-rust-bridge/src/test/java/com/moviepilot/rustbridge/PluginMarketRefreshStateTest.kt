package com.moviepilot.rustbridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证上游插件市场刷新任务状态机在快速完成、首次运行、空时间戳与失败回传场景下的判定规则。 */
class PluginMarketRefreshStateTest {
    @Test
    fun clearedFinishedAtWhileRunningNeverTriggersEarlyCompletion() {
        val baseline = PluginMarketRefreshScheduleSnapshot(
            isRunning = false,
            startedAt = "2026-12-20 10:00:00",
            finishedAt = "2026-12-20 10:00:12",
            success = true,
        )
        val tracker = PluginMarketRefreshTracker(baseline)

        val running = PluginMarketRefreshScheduleSnapshot(
            isRunning = true,
            startedAt = "2026-12-21 08:00:00",
            finishedAt = null,
            success = null,
            progressStatus = "running",
        )
        assertEquals(PluginMarketRefreshPollOutcome.Pending, tracker.observe(running))
        assertTrue(tracker.sawRunning)

        val finished = PluginMarketRefreshScheduleSnapshot(
            isRunning = false,
            startedAt = "2026-12-21 08:00:00",
            finishedAt = "2026-12-21 08:00:05",
            success = true,
            progressStatus = "success",
        )
        assertEquals(PluginMarketRefreshPollOutcome.Succeeded, tracker.observe(finished))
    }

    @Test
    fun blankFinishedAtIsIgnored() {
        val baseline = PluginMarketRefreshScheduleSnapshot(
            isRunning = false,
            startedAt = "2026-12-20 10:00:00",
            finishedAt = "2026-12-20 10:00:12",
            success = true,
        )
        val tracker = PluginMarketRefreshTracker(baseline)

        val cleared = PluginMarketRefreshScheduleSnapshot(
            isRunning = false,
            startedAt = "2026-12-20 10:00:00",
            finishedAt = "   ",
            success = null,
        )
        assertEquals(PluginMarketRefreshPollOutcome.Pending, tracker.observe(cleared))
    }

    @Test
    fun missingBaselineFastCompletionSucceeds() {
        val tracker = PluginMarketRefreshTracker(baseline = null)
        val fastFinished = PluginMarketRefreshScheduleSnapshot(
            isRunning = false,
            startedAt = "2026-12-21 08:00:00",
            finishedAt = "2026-12-21 08:00:00",
            success = true,
            progressStatus = "success",
        )
        assertEquals(PluginMarketRefreshPollOutcome.Succeeded, tracker.observe(fastFinished))
    }

    @Test
    fun failurePropagatesBackendErrorOrDefault() {
        val baseline = PluginMarketRefreshScheduleSnapshot(
            isRunning = false,
            finishedAt = "2026-12-20 10:00:00",
            success = true,
        )
        val tracker = PluginMarketRefreshTracker(baseline)
        val failedWithMessage = PluginMarketRefreshScheduleSnapshot(
            isRunning = false,
            finishedAt = "2026-12-21 08:00:02",
            success = false,
            progressStatus = "failed",
            errorMessage = "上游索引拉取失败",
        )
        assertEquals(
            PluginMarketRefreshPollOutcome.Failed("上游索引拉取失败"),
            tracker.observe(failedWithMessage),
        )

        val fallbackTracker = PluginMarketRefreshTracker(baseline)
        val failedWithoutMessage = PluginMarketRefreshScheduleSnapshot(
            isRunning = false,
            finishedAt = "2026-12-21 08:00:03",
            success = null,
            progressStatus = "failed",
            errorMessage = "",
        )
        assertEquals(
            PluginMarketRefreshPollOutcome.Failed(PluginMarketRefreshTracker.DEFAULT_FAILURE_MESSAGE),
            fallbackTracker.observe(failedWithoutMessage),
        )
    }

    @Test
    fun dtoWithEnglishI18nRunningIsDetectedAsRunning() {
        val dto = ScheduledServiceDto(
            id = "plugin_market_refresh",
            status = "Waiting",
            statusI18n = "Running",
            isRunning = true,
            progressFinishedAt = "",
            progressSuccess = null,
        )
        val snapshot = PluginMarketRefreshScheduleSnapshot.from(dto)
        assertTrue(snapshot.isRunning)
        assertEquals(null, snapshot.normalizedFinishedAt)
    }

    @Test
    fun unchangedSnapshotRemainsPending() {
        val baseline = PluginMarketRefreshScheduleSnapshot(
            isRunning = false,
            startedAt = "2026-12-20 10:00:00",
            finishedAt = "2026-12-20 10:00:12",
            success = true,
        )
        val tracker = PluginMarketRefreshTracker(baseline)
        assertEquals(PluginMarketRefreshPollOutcome.Pending, tracker.observe(baseline))
        assertEquals(PluginMarketRefreshPollOutcome.Pending, tracker.observe(null))
    }
}
