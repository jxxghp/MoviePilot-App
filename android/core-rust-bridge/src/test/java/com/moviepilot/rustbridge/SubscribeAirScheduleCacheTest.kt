package com.moviepilot.rustbridge

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

/** 验证排期请求复用、三路上限和下拉刷新代次，避免长列表重复查询或旧回执回填。 */
class SubscribeAirScheduleCacheTest {
    /** 并发查询同一媒体身份只调用一次后端，后续访问直接命中成功缓存。 */
    @Test fun coalescesAndCaches() = runBlocking {
        val cache = SubscribeAirScheduleCache(this)
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0
        val one = async { cache.load("same") {
            calls++; started.complete(Unit); release.await(); SubscribeAirScheduleDto("2026-12-08")
        } }
        started.await()
        val two = async { cache.load("same") { calls++; error("duplicate") } }
        release.complete(Unit)
        assertEquals(one.await(), two.await())
        assertEquals("2026-12-08", cache.load("same") { error("cached") }?.releaseDate)
        assertEquals(1, calls)
    }

    /** 旧请求比刷新后的新查询更晚结束，也不能覆盖缓存或作为有效结果返回。 */
    @Test fun invalidationRejectsLateResult() = runBlocking {
        val cache = SubscribeAirScheduleCache(this)
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val old = async { cache.load("same") {
            started.complete(Unit); release.await(); SubscribeAirScheduleDto("2026-01-01")
        } }
        started.await()
        cache.invalidate()
        assertEquals("2026-12-08", cache.load("same") { SubscribeAirScheduleDto("2026-12-08") }?.releaseDate)
        release.complete(Unit)
        assertNull(old.await())
        assertEquals("2026-12-08", cache.cached("same")?.releaseDate)
    }

    /** 不同卡片最多三路同时查询，失败释放槽位并允许稍后重试。 */
    @Test fun boundsConcurrencyAndRetriesFailure() = runBlocking {
        val cache = SubscribeAirScheduleCache(this)
        var active = 0
        var peak = 0
        (1..8).map { index -> async { cache.load("$index") {
            active++; peak = maxOf(peak, active); delay(20); active--; SubscribeAirScheduleDto()
        } } }.awaitAll()
        assertEquals(3, peak)
        assertEquals(0, active)
        assertNull(cache.load("fail") { error("unavailable") })
        assertNotNull(cache.load("fail") { SubscribeAirScheduleDto() })
    }

    /** 第一张卡离屏取消等待时，另一张同媒体卡片仍能取得共享排期。 */
    @Test fun leavingCardDoesNotCancelSharedRequest() = runBlocking {
        val cache = SubscribeAirScheduleCache(this)
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val first = async { cache.load("same") {
            started.complete(Unit); release.await(); SubscribeAirScheduleDto("2026-12-08")
        } }
        started.await()
        val other = async { cache.load("same") { error("duplicate") } }
        first.cancel()
        release.complete(Unit)
        assertEquals("2026-12-08", other.await()?.releaseDate)
    }
}
