package com.moviepilot.rustbridge

/** 上游插件市场刷新任务（`plugin_market_refresh`）的调度快照。 */
data class PluginMarketRefreshScheduleSnapshot(
    val isRunning: Boolean,
    val startedAt: String? = null,
    val finishedAt: String? = null,
    val success: Boolean? = null,
    val progressStatus: String? = null,
    val errorMessage: String? = null,
) {
    val normalizedStartedAt: String? = normalize(startedAt)
    val normalizedFinishedAt: String? = normalize(finishedAt)
    val normalizedProgressStatus: String? = normalize(progressStatus)?.lowercase()
    val normalizedErrorMessage: String? = normalize(errorMessage)

    companion object {
        /** 将空白字符串归一化为 `null`，避免后端启动时清空 `finished_at` 被误判为新终态。 */
        fun normalize(value: String?): String? = value?.trim()?.takeIf { it.isNotEmpty() }

        fun from(dto: ScheduledServiceDto): PluginMarketRefreshScheduleSnapshot =
            PluginMarketRefreshScheduleSnapshot(
                isRunning = dto.isRunning || dto.progressEnabled,
                startedAt = dto.progressStartedAt,
                finishedAt = dto.progressFinishedAt,
                success = dto.progressSuccess,
                progressStatus = dto.progressStatus,
                errorMessage = dto.progressError,
            )
    }
}

/** 单次轮询后的任务状态判定结果。 */
sealed interface PluginMarketRefreshPollOutcome {
    data object Pending : PluginMarketRefreshPollOutcome
    data object Succeeded : PluginMarketRefreshPollOutcome
    data class Failed(val message: String) : PluginMarketRefreshPollOutcome
}

/** 跟踪 `plugin_market_refresh` 调度任务的运行与终态转换，兼容快速完成、首次执行与失败回传。 */
class PluginMarketRefreshTracker(
    baseline: PluginMarketRefreshScheduleSnapshot?,
) {
    val previousStartedAt: String? = baseline?.normalizedStartedAt
    val previousFinishedAt: String? = baseline?.normalizedFinishedAt
    var sawRunning: Boolean = false
        private set

    /** 根据最新轮询快照推进状态机；若任务仍在运行则始终保持等待。 */
    fun observe(snapshot: PluginMarketRefreshScheduleSnapshot?): PluginMarketRefreshPollOutcome {
        if (snapshot == null) return PluginMarketRefreshPollOutcome.Pending
        if (snapshot.isRunning) {
            sawRunning = true
            return PluginMarketRefreshPollOutcome.Pending
        }
        val hasNewFinishedAt = snapshot.normalizedFinishedAt != null &&
            snapshot.normalizedFinishedAt != previousFinishedAt
        val hasNewStartedAt = snapshot.normalizedStartedAt != null &&
            snapshot.normalizedStartedAt != previousStartedAt
        if (!sawRunning && !hasNewFinishedAt && !hasNewStartedAt) {
            return PluginMarketRefreshPollOutcome.Pending
        }
        if (snapshot.success == false || snapshot.normalizedProgressStatus == "failed") {
            return PluginMarketRefreshPollOutcome.Failed(
                snapshot.normalizedErrorMessage ?: DEFAULT_FAILURE_MESSAGE,
            )
        }
        return PluginMarketRefreshPollOutcome.Succeeded
    }

    companion object {
        const val JOB_ID = "plugin_market_refresh"
        const val DEFAULT_FAILURE_MESSAGE = "上游插件仓库刷新失败，请稍后重试"
        const val TIMEOUT_MESSAGE = "等待上游插件仓库刷新超时，请稍后重试"
    }
}
