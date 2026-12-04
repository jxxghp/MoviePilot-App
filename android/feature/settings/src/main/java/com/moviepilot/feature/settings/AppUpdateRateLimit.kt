package com.moviepilot.feature.settings

import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter

/** 手动和自动检查共用的 GitHub 服务端限流窗口；状态由仓库持久化，调用方串行访问。 */
internal class AppUpdateRateLimit(
    private val blockedUntilMs: () -> Long,
    private val recordBlockedUntilMs: (Long) -> Unit,
    private val nowMs: () -> Long = System::currentTimeMillis,
) {
    /** 限流期间不发起请求，也不让手动检查绕过服务端要求。 */
    fun requireAllowed() {
        val remainingMs = blockedUntilMs() - nowMs()
        check(remainingMs <= 0) {
            val seconds = remainingMs / 1_000 + if (remainingMs % 1_000 == 0L) 0 else 1
            "GitHub 请求频率受限，请在 $seconds 秒后重试"
        }
    }

    /** 同时遵守 Retry-After 与主限额重置时间；403/429 无有效头时至少等待一分钟。 */
    fun recordResponse(status: Int, retryAfter: String?, remaining: String?, reset: String?) {
        val now = nowMs()
        val retryAt = retryAfter?.trim()?.let { value ->
            secondsToMs(value)?.let { delay -> addDelay(now, delay) }
                ?: runCatching {
                    ZonedDateTime.parse(value, DateTimeFormatter.RFC_1123_DATE_TIME).toInstant().toEpochMilli()
                }.getOrNull()
        }
        val resetAt = if (remaining?.trim() == "0") reset?.trim()?.let(::secondsToMs) else null
        val specifiedUntil = listOfNotNull(retryAt, resetAt).filter { it > now }.maxOrNull()
        val until = specifiedUntil ?: if (status == 403 || status == 429) addDelay(now, 60_000L) else return
        recordBlockedUntilMs(maxOf(blockedUntilMs(), until))
    }

    private fun secondsToMs(value: String): Long? = value.toLongOrNull()
        ?.takeIf { it in 0..Long.MAX_VALUE / 1_000 }
        ?.times(1_000)

    private fun addDelay(now: Long, delay: Long): Long = if (now > Long.MAX_VALUE - delay) Long.MAX_VALUE else now + delay
}
