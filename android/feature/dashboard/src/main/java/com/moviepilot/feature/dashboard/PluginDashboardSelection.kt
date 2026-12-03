package com.moviepilot.feature.dashboard

import com.moviepilot.rustbridge.PluginDashboardMetaDto
import java.net.URI
import java.util.Base64
import java.util.Locale

/** 用长度前缀组合插件 ID 与面板 key；名称变化或字段含分隔符都不影响身份。 */
internal fun pluginDashboardSelectionKey(meta: PluginDashboardMetaDto): String =
    pluginDashboardIdentity(meta.id, meta.key)

/** 首次使用时按后端顺序选择前四个不同的面板，不限制之后的选择数量。 */
internal fun defaultPluginDashboardSelection(metas: List<PluginDashboardMetaDto>): Set<String> =
    metas.asSequence()
        .map(::pluginDashboardSelectionKey)
        .distinct()
        .take(4)
        .toSet()

/** 仅未保存过偏好时使用默认值；已存空集和暂不可见的面板键均保留，并复制状态。 */
internal fun resolvePluginDashboardSelection(
    metas: List<PluginDashboardMetaDto>,
    storedSelection: Set<String>?,
): Set<String> = storedSelection?.toSet() ?: defaultPluginDashboardSelection(metas)

/** 按当前后端顺序返回选中的面板，同一稳定键只保留首项，且不截断为四项。 */
internal fun selectedPluginDashboardMetas(
    metas: List<PluginDashboardMetaDto>,
    selected: Set<String>,
): List<PluginDashboardMetaDto> = metas
    .filter { pluginDashboardSelectionKey(it) in selected }
    .distinctBy(::pluginDashboardSelectionKey)

/** 选中卡片尚未写入缓存时，返回页面应补拉，避免确认选择后立即离开造成空白。 */
internal fun pluginDashboardWidgetsNeedRefresh(
    metas: List<PluginDashboardMetaDto>,
    storedSelection: Set<String>?,
    cachedWidgets: Map<String, String>,
): Boolean = selectedPluginDashboardMetas(metas, resolvePluginDashboardSelection(metas, storedSelection))
    .any { pluginDashboardSelectionKey(it) !in cachedWidgets }

/** 以新增集合切换一个面板，保持传入集合及暂不可见的其他选择不变。 */
internal fun updatePluginDashboardSelection(
    selected: Set<String>,
    meta: PluginDashboardMetaDto,
    checked: Boolean,
): Set<String> {
    val key = pluginDashboardSelectionKey(meta)
    return if (checked) selected + key else selected - key
}

/**
 * 为实例与账号生成可直接用于 SharedPreferences 的隔离键。
 * 仅规范协议、主机大小写及路径尾斜杠；端口、路径大小写和完整账号身份均参与隔离。
 * 长度前缀避免字段拼接碰撞，URL 安全 Base64 避免偏好键包含路径或控制字符。
 */
internal fun pluginDashboardSelectionScope(serverUrl: String, userId: Int, username: String): String {
    val identity = pluginDashboardIdentity(
        normalizedPluginDashboardServerUrl(serverUrl),
        userId.toString(),
        username,
    )
    return "plugin_dashboard_selection_v1_" + Base64.getUrlEncoder().withoutPadding()
        .encodeToString(identity.toByteArray(Charsets.UTF_8))
}

/** 逐字段写入长度与原文，允许空值、冒号、换行和中文而不混淆边界。 */
private fun pluginDashboardIdentity(vararg parts: String): String =
    parts.joinToString(separator = "") { "${it.length}:$it" }

/** 仅用于偏好身份比较，不修改请求地址；无法解析的配置按原文保守隔离。 */
private fun normalizedPluginDashboardServerUrl(serverUrl: String): String {
    val value = serverUrl.trim()
    val uri = runCatching { URI(value) }.getOrNull() ?: return value.trimEnd('/')
    val host = uri.host ?: return value.trimEnd('/')
    return buildString {
        uri.scheme?.let { append(it.lowercase(Locale.ROOT)).append(':') }
        append("//")
        uri.rawUserInfo?.let { append(it).append('@') }
        append(host.lowercase(Locale.ROOT))
        if (uri.port != -1) append(':').append(uri.port)
        append(uri.rawPath.orEmpty().trimEnd('/'))
        uri.rawQuery?.let { append('?').append(it) }
        uri.rawFragment?.let { append('#').append(it) }
    }
}
