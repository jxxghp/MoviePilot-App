package com.moviepilot.feature.settings

import com.moviepilot.rustbridge.SystemUpdateItemDto
import com.moviepilot.rustbridge.SystemUpdateStatusDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ServerUpdatePlanTest {
    @Test
    fun resolvesIdleWhenBothComponentsAreUpToDate() {
        val status = SystemUpdateStatusDto(
            supportsBatchUpdate = true,
            state = "idle",
            currentVersion = "v3.0.1",
            updates = listOf(
                SystemUpdateItemDto(type = "application", state = "idle", currentVersion = "v3.0.1"),
                SystemUpdateItemDto(type = "resources", state = "idle", currentAuthVersion = "1.0", currentIndexerVersion = "1.0"),
            ),
        )
        val plan = resolveServerUpdatePlan(status, resourceSearchEnabled = true)
        assertEquals("idle", plan.state)
        assertNull(plan.downloadTarget)
        assertNull(plan.installTarget)
        assertFalse(plan.updatesBoth)
        assertEquals("v3.0.1 · 已是最新", formatServerUpdateEntrySummary(status, resourceSearchEnabled = true))
    }

    @Test
    fun batchesDownloadAndInstallWhenBothComponentsHaveUpdates() {
        val availableStatus = SystemUpdateStatusDto(
            supportsBatchUpdate = true,
            state = "available",
            currentVersion = "3.0.1",
            updates = listOf(
                SystemUpdateItemDto(
                    type = "application",
                    state = "available",
                    currentVersion = "v3.0.1",
                    version = "v3.0.2",
                    totalBytes = 20_000_000L,
                    releaseNotes = "后端更新说明",
                ),
                SystemUpdateItemDto(
                    type = "resources",
                    state = "available",
                    currentAuthVersion = "1.0",
                    authVersion = "1.1",
                    totalBytes = 2_000_000L,
                    releaseNotes = "资源更新说明",
                ),
            ),
        )
        val availablePlan = resolveServerUpdatePlan(availableStatus, resourceSearchEnabled = true)
        assertEquals("available", availablePlan.state)
        assertEquals("all", availablePlan.downloadTarget)
        assertNull(availablePlan.installTarget)
        assertTrue(availablePlan.updatesBoth)
        assertEquals(22_000_000L, availablePlan.downloadSizeBytes)
        assertEquals("【主程序】\n后端更新说明\n\n【站点资源】\n资源更新说明", availablePlan.releaseNotes)

        val readyStatus = availableStatus.copy(
            state = "ready",
            updates = availableStatus.updates.map { it.copy(state = "ready") },
        )
        val readyPlan = resolveServerUpdatePlan(readyStatus, resourceSearchEnabled = true)
        assertEquals("ready", readyPlan.state)
        assertNull(readyPlan.downloadTarget)
        assertEquals("all", readyPlan.installTarget)
        assertTrue(readyPlan.updatesBoth)
        assertEquals("待安装 · v3.0.2", formatServerUpdateEntrySummary(readyStatus, resourceSearchEnabled = true))
    }

    @Test
    fun downloadsRemainingUpdateBeforeOfferingBatchInstall() {
        val status = SystemUpdateStatusDto(
            supportsBatchUpdate = true,
            state = "ready",
            currentVersion = "v3.0.1",
            updates = listOf(
                SystemUpdateItemDto(type = "application", state = "ready", currentVersion = "v3.0.1", version = "v3.0.2"),
                SystemUpdateItemDto(type = "resources", state = "available", currentAuthVersion = "1.0", authVersion = "1.1"),
            ),
        )
        val plan = resolveServerUpdatePlan(status, resourceSearchEnabled = true)
        assertEquals("available", plan.state)
        assertEquals("resources", plan.downloadTarget)
        assertNull(plan.installTarget)
        assertTrue(plan.updatesBoth)
    }

    @Test
    fun hidesResourcesUpdatesWhenResourceSearchPolicyIsDisabled() {
        val status = SystemUpdateStatusDto(
            supportsBatchUpdate = true,
            state = "ready",
            currentVersion = "v3.0.1",
            error = "资源错误不应泄露",
            updates = listOf(
                SystemUpdateItemDto(type = "application", state = "idle", currentVersion = "v3.0.1"),
                SystemUpdateItemDto(
                    type = "resources",
                    state = "ready",
                    currentAuthVersion = "1.0",
                    authVersion = "1.1",
                    releaseNotes = "站点资源日志",
                ),
            ),
        )
        val hiddenPlan = resolveServerUpdatePlan(status, resourceSearchEnabled = false)
        assertEquals("idle", hiddenPlan.state)
        assertNull(hiddenPlan.downloadTarget)
        assertNull(hiddenPlan.installTarget)
        assertNull(hiddenPlan.releaseNotes)
        assertNull(hiddenPlan.error)
        assertEquals("v3.0.1 · 已是最新", formatServerUpdateEntrySummary(status, resourceSearchEnabled = false))

        val visiblePlan = resolveServerUpdatePlan(status, resourceSearchEnabled = true)
        assertEquals("ready", visiblePlan.state)
        assertEquals("resources", visiblePlan.installTarget)
        assertEquals("更新包已就绪 · 待安装", formatServerUpdateEntrySummary(status, resourceSearchEnabled = true))
    }

    @Test
    fun fallsBackToApplicationTargetWhenServerDoesNotSupportBatchUpdate() {
        val status = SystemUpdateStatusDto(
            supportsBatchUpdate = false,
            state = "available",
            currentVersion = "v3.0.1",
            updates = listOf(
                SystemUpdateItemDto(type = "application", state = "available", currentVersion = "v3.0.1", version = "v3.0.2"),
                SystemUpdateItemDto(type = "resources", state = "available", currentAuthVersion = "1.0", authVersion = "1.1"),
            ),
        )
        val plan = resolveServerUpdatePlan(status, resourceSearchEnabled = true)
        assertEquals("application", plan.downloadTarget)
        assertFalse(plan.updatesBoth)
    }
}
