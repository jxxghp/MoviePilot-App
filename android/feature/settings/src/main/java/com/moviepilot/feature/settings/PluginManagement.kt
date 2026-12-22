package com.moviepilot.feature.settings

import com.moviepilot.rustbridge.PluginItemDto
import java.net.URI

/** 插件缺失功能的原生面板类型，供卡片和详情页菜单共用。 */
internal enum class PluginManagementPage {
    About, Clone, Capabilities, DataSummary, Instances, History,
}

/** 一次菜单打开的插件快照；切换面板时不复用另一个插件的表单状态。 */
internal data class PluginManagementTarget(val plugin: PluginItemDto, val page: PluginManagementPage)

/** 实例分组接口只接受源插件 ID；普通插件使用自身 ID。 */
internal fun pluginManagementSourceId(plugin: PluginItemDto): String =
    plugin.sourcePluginId.trim().ifEmpty { plugin.id }

/** 与网页一致，运行时未就绪时不允许数据页、配置、重置或创建分身。 */
internal fun pluginRuntimeActionsAvailable(plugin: PluginItemDto): Boolean =
    plugin.runtimeState.isNullOrBlank() || plugin.runtimeState == "active"

/** 外链仅交由系统打开无内嵌凭据的 HTTP(S) 地址，拒绝本地路径和脚本协议。 */
internal fun safePluginExternalUrl(raw: String?): String? {
    val value = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    val uri = runCatching { URI(value) }.getOrNull() ?: return null
    return value.takeIf {
        uri.scheme?.lowercase() in setOf("http", "https") &&
            !uri.host.isNullOrBlank() && uri.rawUserInfo == null
    }
}

/** 分身留空后缀请求后端自动分配；手填仅接受最多 20 个 ASCII 字母或数字。 */
internal fun pluginCloneSuffixError(raw: String): String? {
    val value = raw.trim()
    return when {
        value.length > 20 -> "后缀最多 20 个字符"
        value.isNotEmpty() && !value.matches(Regex("[A-Za-z0-9]+")) -> "后缀只能包含英文字母和数字"
        else -> null
    }
}

/** 版本历史按数字段倒序展示，兼容 v 前缀；文本后缀以稳定顺序兜底。 */
internal fun comparePluginHistoryVersions(left: String, right: String): Int {
    fun numbers(value: String) = Regex("\\d+").findAll(value.removePrefix("v").removePrefix("V"))
        .map { it.value.toLongOrNull() ?: Long.MAX_VALUE }.toList()
    val a = numbers(left)
    val b = numbers(right)
    for (index in 0 until maxOf(a.size, b.size)) {
        val difference = (a.getOrNull(index) ?: 0L).compareTo(b.getOrNull(index) ?: 0L)
        if (difference != 0) return difference
    }
    return left.compareTo(right, ignoreCase = true)
}
