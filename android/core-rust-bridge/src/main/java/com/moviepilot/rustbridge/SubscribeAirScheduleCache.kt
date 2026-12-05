package com.moviepilot.rustbridge

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit

/** 排期查询的会话缓存：合并同键请求、限制三路并发，并拦截刷新前仍在途的旧回执。 */
internal class SubscribeAirScheduleCache(
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) {
    /** 一次查询的共享回执和所属缓存代次。 */
    private data class Flight(val generation: Long, val result: CompletableDeferred<SubscribeAirScheduleDto?>)

    private val lock = Any()
    private val gate = Semaphore(3)
    private val cache = mutableMapOf<String, SubscribeAirScheduleDto>()
    private val flights = mutableMapOf<String, Flight>()
    private var generation = 0L

    /** 手动刷新后旧请求仍占用其并发槽，但不能再回填缓存或界面。 */
    fun invalidate() = synchronized(lock) {
        generation++
        cache.clear()
        flights.clear()
    }

    /** 不发请求读取已成功取得的排期。 */
    fun cached(key: String): SubscribeAirScheduleDto? = synchronized(lock) { cache[key] }

    /** 同键调用等待同一回执；卡片离屏只取消等待，不中断其它卡片共用的查询。 */
    suspend fun load(key: String, fetch: suspend () -> SubscribeAirScheduleDto?): SubscribeAirScheduleDto? {
        var ownsFlight = false
        val flight = synchronized(lock) {
            cache[key]?.let { return it }
            flights[key] ?: Flight(generation, CompletableDeferred()).also {
                flights[key] = it
                ownsFlight = true
            }
        }
        if (ownsFlight) scope.launch { runFetch(key, flight, fetch) }
        return flight.result.await()
    }

    /** 查询由仓库持有，完成后再释放槽位；普通错误静默隐藏并允许重试。 */
    private suspend fun runFetch(key: String, flight: Flight, fetch: suspend () -> SubscribeAirScheduleDto?) {
        try {
            val value = gate.withPermit {
                if (synchronized(lock) { generation == flight.generation }) fetch() else null
            }
            val currentValue = synchronized(lock) {
                if (generation == flight.generation) {
                    if (value != null) cache[key] = value
                    value
                } else null
            }
            flight.result.complete(currentValue)
        } catch (cancelled: CancellationException) {
            flight.result.cancel(cancelled)
            throw cancelled
        } catch (_: Exception) {
            flight.result.complete(null)
        } finally {
            synchronized(lock) { if (flights[key] === flight) flights.remove(key) }
        }
    }
}
