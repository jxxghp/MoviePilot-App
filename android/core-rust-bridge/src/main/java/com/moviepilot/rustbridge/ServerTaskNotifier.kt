package com.moviepilot.rustbridge

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch

/**
 * 服务端任务完成提醒：
 * - 刮削接口同步返回，提交后在应用级协程等待结果，完成后提示「任务已完成」，离开页面不中断；
 * - 整理交由服务端后台执行，提交后等待服务端「整理入库」通知，收到后提示完成。
 */
object ServerTaskNotifier {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _messages = MutableSharedFlow<String>(extraBufferCapacity = 16)
    val messages: SharedFlow<String> = _messages.asSharedFlow()
    private var transferWatchJob: Job? = null

    /** 提交刮削后异步等待接口返回（最长约 5 分钟），完成后推送全局提示。 */
    fun launchScrape(title: String, block: suspend () -> Pair<Boolean, String>) {
        scope.launch {
            val (ok, message) = runCatching { block() }.getOrElse {
                false to (it.localizedMessage ?: "网络异常")
            }
            val text = message.ifBlank { if (ok) "$title 刮削完成" else "$title 刮削失败" }
            _messages.tryEmit(if (ok) "任务已完成：$text" else "任务失败：$text")
        }
    }

    /** 等待服务端整理完成通知；多次提交只保留最新一次等待，最长等待 2 小时。 */
    fun awaitTransferCompletion(repository: MoviePilotRepository) {
        transferWatchJob?.cancel()
        transferWatchJob = scope.launch {
            // 拿不到基线就不等待，避免把历史通知误判为本次任务完成。
            val baselineItems = repository.fetchSentNotifications(20) ?: return@launch
            val baseline = baselineItems.map { it.stableKey }.toSet()
            repeat(240) {
                delay(30_000L)
                val items = repository.fetchSentNotifications(20) ?: return@repeat
                val hit = items.firstOrNull { item ->
                    item.stableKey.isNotBlank() &&
                        item.stableKey !in baseline &&
                        isOrganizeNotification(item)
                }
                if (hit != null) {
                    val detail = hit.text.take(80)
                    _messages.tryEmit(
                        if (detail.isBlank()) {
                            "任务已完成：${hit.title}"
                        } else {
                            "任务已完成：${hit.title} · $detail"
                        },
                    )
                    return@launch
                }
            }
        }
    }

    private fun isOrganizeNotification(item: SentNotificationItemDto): Boolean {
        if (item.category.trim() == "整理入库") return true
        val haystack = listOf(item.category, item.title, item.text).joinToString(" ")
        return haystack.contains("整理完成") || haystack.contains("整理入库") || haystack.contains("已入库")
    }
}
