package com.moviepilot.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** 前台、保活服务与 Worker 共用的单飞门控；同一认证代次每 30 秒最多发起一次同步。 */
internal class NotificationPollCoordinator(
    private val nowMs: () -> Long,
    private val intervalMs: Long = 30_000L,
) {
    private val mutex = Mutex()
    private var lastSession: Any? = null
    private var lastStartedMs = 0L

    /** 拉取后再次核验代次、开关和协程取消，迟到结果不得落水位或投递通知。 */
    suspend fun <S : Any, T : Any> poll(
        session: S?,
        isCurrent: () -> Boolean,
        isEnabled: () -> Boolean,
        fetch: suspend (S) -> T?,
        commit: (T) -> Int,
    ): Int = mutex.withLock {
        currentCoroutineContext().ensureActive()
        if (session == null || !isEnabled() || !isCurrent()) return@withLock 0
        val now = nowMs()
        if (lastSession === session && now - lastStartedMs in 0 until intervalMs) return@withLock 0
        lastSession = session
        lastStartedMs = now
        try {
            val result = fetch(session) ?: return@withLock 0
            currentCoroutineContext().ensureActive()
            if (!isEnabled() || !isCurrent()) return@withLock 0
            commit(result)
        } catch (cancelled: CancellationException) {
            // 生命周期交接取消后允许下一所有者立即重试，不把取消当成一次有效同步。
            lastSession = null
            throw cancelled
        }
    }
}
