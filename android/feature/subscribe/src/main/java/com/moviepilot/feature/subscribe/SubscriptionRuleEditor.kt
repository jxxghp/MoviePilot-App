package com.moviepilot.feature.subscribe

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.moviepilot.rustbridge.SubscribeItemDto

/** 订阅页一个登录实例的编辑过程。默认规则和单条详情独立读取，拒绝上次选择的迟到响应。 */
internal class SubscriptionRuleEditor(
    private val canAdmin: Boolean,
    private val musicEnabled: Boolean,
    private val isCurrent: () -> Boolean,
) {
    val defaultTypes = when {
        !canAdmin -> emptyList()
        musicEnabled -> listOf("电影", "电视剧", "音乐")
        else -> listOf("电影", "电视剧")
    }
    private var generation = 0
    var draft by mutableStateOf<SubscribeItemDto?>(null)
        private set
    var saving by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set

    /** 无 ID 表示默认规则。单条必须是正数 ID，且读回的媒体类型必须匹配。 */
    suspend fun open(type: String, id: Int? = null, read: suspend () -> SubscribeItemDto?): Boolean {
        if (!isCurrent() || draft != null || (!musicEnabled && type == "音乐")) return false
        if ((id == null && type !in defaultTypes) || (id != null && id <= 0)) return false
        val request = ++generation
        error = null
        val item = read()
        if (!isCurrent() || request != generation) return false
        if (item == null || item.id != (id ?: 0) || item.type != type) {
            error = "读取订阅规则失败，请稍后重试"
            return false
        }
        draft = item
        return true
    }

    /** 写入中不允许重复提交或切换对象，业务失败时保留表单供原地重试。 */
    suspend fun save(
        updated: SubscribeItemDto,
        saveDefault: suspend (String, SubscribeItemDto) -> Pair<Boolean, String>,
        saveItem: suspend (SubscribeItemDto) -> Pair<Boolean, String>,
    ): String? {
        val original = draft ?: return null
        if (!isCurrent() || saving || original.id != updated.id || original.type != updated.type) return null
        saving = true
        error = null
        try {
            val (ok, message) = when {
                original.id > 0 -> saveItem(updated)
                canAdmin -> saveDefault(original.type, updated)
                else -> return null
            }
            if (!isCurrent()) return null
            if (!ok) {
                error = message.ifBlank { "保存订阅规则失败，请稍后重试" }
                return null
            }
            draft = null
            return message.ifBlank { "订阅规则已更新" }
        } finally {
            saving = false
        }
    }

    /** 关闭草稿时同步撤销挂起的读取，保存完成前保留当前对象。 */
    fun dismiss() {
        if (saving) return
        generation++
        draft = null
        error = null
    }
}

/** 空引用表示跟随系统，编辑中的空串、非整数和超界值不能被当作清空指令。 */
internal data class SubscriptionInterval(val text: String?) {
    val hours = text?.takeIf { value -> value.all { it in '0'..'9' } }
        ?.toIntOrNull()?.takeIf { it in 1..8760 }
    val valid = text == null || hours != null

    /** 与 Web 一致，重新开启自定义周期时默认使用一天。 */
    fun custom(enabled: Boolean) = SubscriptionInterval(if (enabled) text ?: "24" else null)
}

/** 季号允许特别篇 0，集数留空使用默认值。非法输入保留原文，避免截断后保存。 */
internal fun validSubscriptionNumber(text: String, max: Int = Int.MAX_VALUE): Boolean =
    text.isEmpty() || (text.all { it in '0'..'9' } && text.toIntOrNull()?.let { it <= max } == true)
