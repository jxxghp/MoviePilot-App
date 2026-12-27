package com.moviepilot.rustbridge

import android.content.SharedPreferences
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** V3 自有库的固定服务名，与媒体服务器自定义名称分开处理。 */
internal const val LOCAL_LIBRARY = "MoviePilot Local"

/** 自有库回执区分已落库、明确拒绝与临时故障。 */
internal enum class LibraryReport { RECORDED, REJECTED, RETRY }

/** 仅保存服务端已有的内部标识与位置，不持久化播放清单、地址、请求头或账号。 */
@Serializable
internal data class LibraryPlaybackProgress(
    val item: String,
    val session: String,
    val source: String?,
    val seq: Long,
    val state: String,
    val position: Long,
    val duration: Long?,
    val updated: Long = System.currentTimeMillis(),
) {
    /** 拒绝非标识符、无效序号及过期记录，旧账号下的 URL 不得被带入补报。 */
    fun valid(now: Long): Boolean =
        id.matches(item) && id.matches(session) && (source == null || id.matches(source)) &&
            seq > 0 && position >= 0 && updated in (now - RETENTION_MS)..now &&
            state in setOf("started", "playing", "paused", "stopped")

    companion object {
        private val id = Regex("[A-Za-z0-9_-]{1,128}")
        private const val RETENTION_MS = 7L * 24 * 60 * 60 * 1000
    }
}

/** 保存每个账号最近 30 个播放会话的最新事件，终态优先于延迟到达的心跳。 */
internal class LibraryPlaybackQueue(private val prefs: SharedPreferences, private val json: Json) {
    /** 同进程内阻止旧播放器在用户手动修改观看状态或切换清单后重新入队。 */
    private val active = linkedMapOf<Pair<String, String>, String?>()
    private val owners = linkedMapOf<String, String>()

    /** 限制进程内会话标识数量，跨设备和跨进程的最终裁决由 V3 负责。 */
    private fun remember(scope: String, item: String, session: String?) {
        active[scope to item] = session
        if (session != null) owners[session] = scope
        while (active.size > 128) active.remove(active.keys.first())
        while (owners.size > 128) owners.remove(owners.keys.first())
    }

    /** 标记服务器已分配的新会话，或以 null 表示手工修改观看状态已使旧会话失效。 */
    @Synchronized
    fun reset(scope: String, item: String, session: String?) {
        remember(scope, item, session)
        val queued = entries(scope)
        val kept = queued.filter { it.item != item || it.session == session }
        if (queued.size != kept.size) save(scope, kept)
    }

    /** 记录本次事件供本进程与下次启动重试，拒绝旧账号、旧序号以及终态之后的事件。 */
    @Synchronized
    fun offer(scope: String, entry: LibraryPlaybackProgress): Boolean {
        if (!entry.valid(System.currentTimeMillis())) return false
        if (owners[entry.session]?.let { it != scope } == true) return false
        val key = scope to entry.item
        if (active.containsKey(key) && active[key] != entry.session) return false
        val queued = entries(scope)
        val previous = queued.firstOrNull { it.session == entry.session }
        if (previous != null && (previous.item != entry.item || previous.source != entry.source ||
                previous.state == "stopped" || previous.seq >= entry.seq)) return false
        remember(scope, entry.item, entry.session)
        save(scope, queued.filterNot { it.item == entry.item } + entry)
        return true
    }

    /** 回执只消费对应版本。旧上报在途时可能已保存更高序号的暂停或停止。 */
    @Synchronized
    fun acknowledge(scope: String, entry: LibraryPlaybackProgress, invalidated: Boolean) {
        val queued = entries(scope)
        // 旧请求可能刚被同序号拒绝，不能顺带清除发送期间产生的更高序号。
        if (entry !in queued) return
        save(scope, queued - entry)
        if ((entry.state == "stopped" || invalidated) && active[scope to entry.item] == entry.session) {
            remember(scope, entry.item, null)
        }
    }

    /** 读取当前账号的记录，过期、格式不完整或被截断的数据不会发送。 */
    @Synchronized
    fun entries(scope: String): List<LibraryPlaybackProgress> {
        val raw = prefs.getString("library_$scope", null) ?: return emptyList()
        val entries = runCatching { json.decodeFromString<List<LibraryPlaybackProgress>>(raw) }.getOrNull()
        val now = System.currentTimeMillis()
        val valid = entries.orEmpty().filter { it.valid(now) }.takeLast(30)
        if (entries != valid) save(scope, valid)
        return valid
    }

    /** 按成员分桶原子替换队列，已清空时立即移除。 */
    private fun save(scope: String, entries: List<LibraryPlaybackProgress>) {
        val key = "library_$scope"
        val editor = prefs.edit()
        if (entries.isEmpty()) editor.remove(key) else editor.putString(key, json.encodeToString(entries.takeLast(30)))
        editor.apply()
    }
}
