package com.moviepilot.rustbridge

import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow

/**
 * 服务端通知可能影响的客户端内容域（仅包含已接入自动补拉的页面，避免为未接入页面堆积标记）。
 */
enum class InvalidatedContentKind {
    /** 媒体服务器内容变化（整理入库、删除、重新识别）→ 发现页榜单与媒体库详情页。 */
    Library,

    /** 订阅列表 / 追剧日历变化 → 我的订阅页。 */
    Subscriptions,
}

/**
 * 跨 Repository 实例共享的内容失效登记表。
 *
 * MoviePilot 的 Android 通知依赖「前台活跃轮询 + 后台 `WorkManager` 周期轮询」两条路径，二者可能各自
 * 创建 Repository；而页面只有在可组合且处于前台时才会观察信号。因此这里以「实例 + 账号」作用域记录
 * 已读到的新消息所属内容域，页面在重新可见 / 回到前台时各自消费，避免：
 * - 用户必须让客户端常驻后台才能保证列表内容更新；
 * - 每收到一条通知就重拉发现页全部榜单、探索页与插件推荐栏。
 *
 * 同一内容域可能被多个页面关心（如「发现页榜单」与「媒体库详情页」都依赖 [InvalidatedContentKind.Library]），
 * 因此登记采用「全局递增序号 + 每个消费方独立游标」：每次读取只推进自己的游标，不会替其他页面消费掉信号。
 */
object ContentInvalidationTracker {
    private var sequence = 0L
    private val latestByScope = HashMap<String, MutableMap<InvalidatedContentKind, Long>>()
    private val cursorByConsumer = HashMap<String, Long>()

    private val _invalidationSignals = MutableSharedFlow<Unit>(
        extraBufferCapacity = 1,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )

    /** 仅在当前进程内已有页面处于前台时用于立即刷新；页面重新进入时依据本地新鲜度自行补拉。 */
    val invalidationSignals: SharedFlow<Unit> = _invalidationSignals.asSharedFlow()

    /** 规范化实例入口（scheme + host + 显式非默认端口 + 子路径，去尾斜杠）。 */
    fun normalizeOrigin(raw: String): String? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        val uri = runCatching { java.net.URI(trimmed) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        if (scheme != "http" && scheme != "https") return null
        val host = uri.host?.lowercase()?.takeIf { it.isNotBlank() } ?: return null
        val defaultPort = if (scheme == "https") 443 else 80
        val portPart = if (uri.port > 0 && uri.port != defaultPort) ":${uri.port}" else ""
        val cleanPath = (uri.path ?: "").trimEnd('/')
        return "$scheme://$host$portPart$cleanPath"
    }

    /** 构造与通知水位同构的作用域键，防止多实例、多账号互相刷新。 */
    fun scopeKey(serverUrl: String, userName: String): String? {
        val origin = normalizeOrigin(serverUrl) ?: return null
        return "$origin|${userName.lowercase()}"
    }

    /** 记录一组内容域在指定作用域内已过期。 */
    fun mark(scopeKey: String, kinds: Set<InvalidatedContentKind>) {
        if (scopeKey.isBlank() || kinds.isEmpty()) return
        synchronized(this) {
            sequence += 1L
            val stamp = sequence
            val bucket = latestByScope.getOrPut(scopeKey) { HashMap() }
            kinds.forEach { bucket[it] = stamp }
        }
        _invalidationSignals.tryEmit(Unit)
    }

    /**
     * 读取指定消费方尚未处理的内容域，并把该消费方的游标推进到当前序号。
     *
     * @param consumerId 页面级稳定标识（如 `discover` / `media-library` / `subscriptions`）。
     */
    fun consume(scopeKey: String, consumerId: String, requested: Set<InvalidatedContentKind>): Set<InvalidatedContentKind> {
        if (scopeKey.isBlank() || consumerId.isBlank() || requested.isEmpty()) return emptySet()
        return synchronized(this) {
            val cursorKey = "$scopeKey#$consumerId"
            val seen = cursorByConsumer[cursorKey] ?: 0L
            val bucket = latestByScope[scopeKey]
            val pendingKinds = if (bucket == null) emptySet() else requested.filterTo(LinkedHashSet()) { kind ->
                (bucket[kind] ?: 0L) > seen
            }
            cursorByConsumer[cursorKey] = sequence
            pendingKinds
        }
    }

    /** 登出、切换实例或遗忘实例时丢弃旧作用域及其消费游标，禁止跨会话刷新。 */
    fun clear(scopeKey: String?) {
        if (scopeKey == null) {
            synchronized(this) {
                latestByScope.clear()
                cursorByConsumer.clear()
            }
            return
        }
        val prefix = "$scopeKey#"
        synchronized(this) {
            latestByScope.remove(scopeKey)
            cursorByConsumer.keys.filter { it.startsWith(prefix) }.forEach { cursorByConsumer.remove(it) }
        }
    }
}
