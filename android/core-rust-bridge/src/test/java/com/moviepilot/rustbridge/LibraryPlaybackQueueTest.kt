package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

/** 自有库待回写进度的持久化边界。 */
class LibraryPlaybackQueueTest {
    /** 不同用户、不同版本、旧应答与已停止会话互不覆盖。 */
    @Test fun retainsNewerStopAcrossRestart() {
        val prefs = MemoryContext.create().getSharedPreferences("test", 0)
        val queue = LibraryPlaybackQueue(prefs, Json)
        val tick = LibraryPlaybackProgress("movie", "session", "cut", 2, "playing", 5000, 10000)
        val stop = tick.copy(seq = 4, state = "stopped", position = 9000)
        assertTrue(queue.offer("A", tick))
        assertFalse(queue.offer("B", tick))
        assertFalse(queue.offer("A", tick.copy(seq = 1)))
        assertFalse(queue.offer("A", tick.copy(source = "other", seq = 3)))
        assertTrue(queue.offer("A", stop))
        assertFalse(queue.offer("A", tick.copy(seq = 5)))
        queue.acknowledge("A", tick, false)
        queue.acknowledge("A", tick, true)
        // `updated` 由 copy 时重新取 System.currentTimeMillis()，跨毫秒会抖动，
        // 只比较业务字段避免时钟竞态导致的 flaky 断言。
        assertEquals(listOf(stop.copy(updated = 0)), LibraryPlaybackQueue(prefs, Json).entries("A").map { it.copy(updated = 0) })
        assertTrue(queue.entries("B").isEmpty())
        queue.reset("A", "movie", null)
        assertFalse(queue.offer("A", tick.copy(seq = 6)))
        assertTrue(queue.entries("A").isEmpty())
    }

    /** 签名地址、空会话、无效序号和过期事件不可进入有限队列。 */
    @Test fun rejectsSensitiveOrExpiredMetadataAndBoundsTheQueue() {
        val prefs = MemoryContext.create().getSharedPreferences("test", 0)
        val queue = LibraryPlaybackQueue(prefs, Json)
        val tick = LibraryPlaybackProgress("movie", "session", "cut", 2, "playing", 5000, 10000)
        assertFalse(queue.offer("A", tick.copy(session = "")))
        assertFalse(queue.offer("A", tick.copy(source = "https://example.invalid/stream?token=private")))
        assertFalse(queue.offer("A", tick.copy(seq = 0)))
        assertFalse(queue.offer("A", tick.copy(updated = 1L)))
        repeat(35) { assertTrue(queue.offer("A", tick.copy(item = "movie$it", session = "session$it"))) }
        assertEquals(30, queue.entries("A").size)
        assertEquals("movie5", queue.entries("A").first().item)
        assertFalse(prefs.all.toString().contains("private"))
        assertFalse(prefs.all.toString().contains("https:"))
    }
}
