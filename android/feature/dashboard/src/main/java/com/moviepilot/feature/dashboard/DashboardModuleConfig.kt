package com.moviepilot.feature.dashboard

import android.content.Context
import com.moviepilot.rustbridge.PluginDashboardMetaDto
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.net.URI
import java.util.Base64
import java.util.Locale

internal const val DASHBOARD_MODULES_PREFS_NAME = "mp_dashboard_modules_v4"
internal const val LEGACY_DASHBOARD_MODULES_SPEC_KEY = "modules_spec"
internal const val LEGACY_PLUGIN_WIDGETS_MODULE_ID = "plugin_widgets"
internal const val DOWNLOADER_DASHBOARD_MODULE_ID = "downloader"
internal const val PLUGIN_MODULE_ID_PREFIX = "plugin:"

private val dashboardModulesJson = Json { ignoreUnknownKeys = true; isLenient = true }

/** 「我的」仪表盘可编排模块项（涵盖内置模块与单个插件仪表盘，支持统一开关显隐与顺序编排）。 */
internal data class DashboardModuleToggle(
    val id: String,
    val title: String,
    val enabled: Boolean,
    val subtitle: String? = null,
    val pluginMeta: PluginDashboardMetaDto? = null,
)

/** 持久化的仪表盘模块项，仅记录稳定模块 ID 与开关状态。 */
internal data class PersistedDashboardModule(
    val id: String,
    val enabled: Boolean,
)

/** 返回「我的」仪表盘默认内置模块列表（`社区勋章` 置顶紧随用户身份卡之后，对齐 iOS 布局）。 */
internal fun defaultBuiltinDashboardModules(): List<DashboardModuleToggle> = listOf(
    DashboardModuleToggle("community", "社区勋章", true),
    DashboardModuleToggle("media_stats", "媒体库统计", true),
    DashboardModuleToggle("diagnostics", "系统诊断", true),
    DashboardModuleToggle("storage", "存储空间", true),
    DashboardModuleToggle("downloader", "下载器", true),
    DashboardModuleToggle("cpu", "CPU 占用", true),
    DashboardModuleToggle("memory", "内存占用", true),
    DashboardModuleToggle("trend", "整理趋势", true),
    DashboardModuleToggle("bg_services", "后台服务", true),
)

/** 返回「我的」仪表盘默认模块编排顺序（`社区勋章` 置顶紧随用户身份卡之后，对齐 iOS 布局）。 */
fun defaultDashboardModuleIds(): List<String> = defaultBuiltinDashboardModules().map { it.id }

/** 用长度前缀 + URL 安全 Base64 构造插件仪表盘稳定模块 ID，避免插件改名或字段含分隔符时碰撞。 */
internal fun pluginDashboardModuleId(meta: PluginDashboardMetaDto): String {
    val identity = encodeLengthPrefixedParts(meta.id, meta.key)
    val encoded = Base64.getUrlEncoder().withoutPadding()
        .encodeToString(identity.toByteArray(Charsets.UTF_8))
    return "$PLUGIN_MODULE_ID_PREFIX$encoded"
}

/** 判断模块 ID 是否代表单个插件仪表盘。 */
internal fun isPluginDashboardModuleId(id: String): Boolean = id.startsWith(PLUGIN_MODULE_ID_PREFIX)

/**
 * 为「实例地址 + 账号身份」生成 SharedPreferences 隔离键：
 * 仅规范协议、主机大小写及路径尾斜杠，保留端口、路径大小写与账号身份隔离。
 */
internal fun dashboardModulesScopeKey(serverUrl: String, userId: Int, username: String): String {
    val identity = encodeLengthPrefixedParts(
        normalizeDashboardServerUrl(serverUrl),
        userId.toString(),
        username,
    )
    return "modules_v5_" + Base64.getUrlEncoder().withoutPadding()
        .encodeToString(identity.toByteArray(Charsets.UTF_8))
}

/** 返回重置为默认状态后的完整模块列表（默认内置模块 + 当前全部插件仪表盘，均开启且不限制 4 项）。 */
internal fun defaultDashboardModules(
    pluginMetas: List<PluginDashboardMetaDto> = emptyList(),
): List<DashboardModuleToggle> {
    val uniquePlugins = pluginMetas.distinctBy(::pluginDashboardModuleId)
    return defaultBuiltinDashboardModules() + uniquePlugins.map { meta ->
        toPluginDashboardModuleToggle(meta, enabled = true)
    }
}

/** 判断仪表盘模块在当前 `APP_RESOURCE_SEARCH_ENABLE` 策略下是否应对用户展示与可编辑。 */
internal fun isDashboardModuleVisible(
    moduleId: String,
    resourceSearchEnabled: Boolean,
    unavailable: Set<String> = emptySet(),
): Boolean = (resourceSearchEnabled || moduleId != DOWNLOADER_DASHBOARD_MODULE_ID) && moduleId !in unavailable

/** 按当前 `APP_RESOURCE_SEARCH_ENABLE` 策略过滤可展示（及自定义弹窗中可编辑）的模块列表。 */
internal fun visibleDashboardModules(
    modules: List<DashboardModuleToggle>,
    resourceSearchEnabled: Boolean,
    unavailable: Set<String> = emptySet(),
): List<DashboardModuleToggle> = modules.filter { isDashboardModuleVisible(it.id, resourceSearchEnabled, unavailable) }

/**
 * 在保留受策略隐藏模块（如关闭资源搜索时隐藏的 `downloader`）原有条目的前提下，
 * 将指定可见模块向上或向下移动一个可见位。
 */
internal fun moveVisibleDashboardModule(
    modules: List<DashboardModuleToggle>,
    moduleId: String,
    moveUp: Boolean,
    resourceSearchEnabled: Boolean,
    unavailable: Set<String> = emptySet(),
): List<DashboardModuleToggle> {
    val visibleRawIndices = modules.indices.filter { idx ->
        isDashboardModuleVisible(modules[idx].id, resourceSearchEnabled, unavailable)
    }
    val visiblePos = visibleRawIndices.indexOfFirst { modules[it].id == moduleId }
    if (visiblePos < 0) return modules
    val targetVisiblePos = if (moveUp) visiblePos - 1 else visiblePos + 1
    if (targetVisiblePos !in visibleRawIndices.indices) return modules

    val fromRawIdx = visibleRawIndices[visiblePos]
    val toRawIdx = visibleRawIndices[targetVisiblePos]
    val mutable = modules.toMutableList()
    val item = mutable.removeAt(fromRawIdx)
    mutable.add(toRawIdx, item)
    return mutable
}

/**
 * 重置模块列表为默认编排；当 `resourceSearchEnabled == false` 时，保留隐藏的 `downloader` 模块原有开关偏好，
 * 避免用户在策略关闭期间点“恢复默认”误改后续恢复展示时的偏好。
 */
internal fun resetDashboardModulesPreservingGated(
    previousModules: List<DashboardModuleToggle>,
    previousSaved: List<PersistedDashboardModule>,
    pluginMetas: List<PluginDashboardMetaDto>,
    resourceSearchEnabled: Boolean,
): List<DashboardModuleToggle> {
    val defaults = defaultDashboardModules(pluginMetas)
    if (resourceSearchEnabled) return defaults
    val preservedDownloaderEnabled = previousModules.firstOrNull { it.id == DOWNLOADER_DASHBOARD_MODULE_ID }?.enabled
        ?: previousSaved.firstOrNull { it.id == DOWNLOADER_DASHBOARD_MODULE_ID }?.enabled
        ?: return defaults
    return defaults.map { item ->
        if (item.id == DOWNLOADER_DASHBOARD_MODULE_ID) item.copy(enabled = preservedDownloaderEnabled) else item
    }
}

/**
 * 将已保存的模块排序/开关与最新后端插件仪表盘元数据合并：
 * - 内置模块与单个插件仪表盘共享同一排序与开关列表，解除原有 4 项硬上限；
 * - 兼容旧版单一 `plugin_widgets` 总开关：首次展开时将插件项插入原位置并继承其显隐状态；
 * - 后端暂不可见的插件不会显示在当前列表中，但可在保存时通过 [reconcilePersistedDashboardModules] 保留偏好。
 */
internal fun mergeDashboardModules(
    saved: List<PersistedDashboardModule>,
    pluginMetas: List<PluginDashboardMetaDto>,
): List<DashboardModuleToggle> {
    val builtins = defaultBuiltinDashboardModules()
    val builtinById = builtins.associateBy { it.id }
    val uniquePlugins = pluginMetas.distinctBy(::pluginDashboardModuleId)
    val pluginById = uniquePlugins.associateBy(::pluginDashboardModuleId)
    val explicitSavedPluginIds = saved.asSequence()
        .map { it.id }
        .filter(::isPluginDashboardModuleId)
        .toSet()
    val legacyPluginEntry = saved.firstOrNull { it.id == LEGACY_PLUGIN_WIDGETS_MODULE_ID }
    val defaultPluginEnabled = legacyPluginEntry?.enabled ?: true

    val seen = LinkedHashSet<String>()
    val result = mutableListOf<DashboardModuleToggle>()

    saved.forEach { entry ->
        when {
            entry.id == LEGACY_PLUGIN_WIDGETS_MODULE_ID -> {
                uniquePlugins.forEach { meta ->
                    val pluginModuleId = pluginDashboardModuleId(meta)
                    if (pluginModuleId !in explicitSavedPluginIds && seen.add(pluginModuleId)) {
                        result += toPluginDashboardModuleToggle(meta, enabled = entry.enabled)
                    }
                }
            }

            builtinById.containsKey(entry.id) -> {
                if (seen.add(entry.id)) {
                    result += builtinById.getValue(entry.id).copy(enabled = entry.enabled)
                }
            }

            pluginById.containsKey(entry.id) -> {
                if (seen.add(entry.id)) {
                    result += toPluginDashboardModuleToggle(pluginById.getValue(entry.id), enabled = entry.enabled)
                }
            }
        }
    }

    builtins.forEach { module ->
        if (seen.add(module.id)) {
            when (module.id) {
                "diagnostics" -> {
                    val storageIndex = result.indexOfFirst { it.id == "storage" }
                    if (storageIndex >= 0) result.add(storageIndex, module) else result += module
                }

                "cpu" -> {
                    val memoryIndex = result.indexOfFirst { it.id == "memory" }
                    if (memoryIndex >= 0) result.add(memoryIndex, module) else result += module
                }

                else -> result += module
            }
        }
    }

    uniquePlugins.forEach { meta ->
        val pluginModuleId = pluginDashboardModuleId(meta)
        if (seen.add(pluginModuleId)) {
            result += toPluginDashboardModuleToggle(meta, enabled = defaultPluginEnabled)
        }
    }

    return result
}

/**
 * 根据用户编辑后的可见模块列表生成持久化条目：
 * 保留先前已保存但当前暂时不可见的插件仪表盘条目；若当前尚无任何插件元数据，也保留旧 `plugin_widgets` 迁移占位，
 * 避免接口暂时为空时抹除用户原有偏好。
 */
internal fun reconcilePersistedDashboardModules(
    previousSaved: List<PersistedDashboardModule>,
    updatedVisible: List<DashboardModuleToggle>,
): List<PersistedDashboardModule> {
    val result = updatedVisible.map { PersistedDashboardModule(id = it.id, enabled = it.enabled) }.toMutableList()
    val visibleIds = result.mapTo(LinkedHashSet()) { it.id }
    val hasVisiblePlugin = updatedVisible.any { it.pluginMeta != null || isPluginDashboardModuleId(it.id) }

    previousSaved.forEach { entry ->
        val preserveHiddenPlugin = isPluginDashboardModuleId(entry.id) && entry.id !in visibleIds
        val preserveHiddenGatedBuiltin = entry.id == DOWNLOADER_DASHBOARD_MODULE_ID && entry.id !in visibleIds
        val preserveLegacyPlaceholder = !hasVisiblePlugin && entry.id == LEGACY_PLUGIN_WIDGETS_MODULE_ID && entry.id !in visibleIds
        if (preserveHiddenPlugin || preserveHiddenGatedBuiltin || preserveLegacyPlaceholder) {
            result += entry
            visibleIds += entry.id
        }
    }
    return result
}

/** 按用户当前编排顺序返回全部已启用的插件仪表盘元数据（不再截断为 4 项）。 */
internal fun enabledPluginDashboardMetas(modules: List<DashboardModuleToggle>): List<PluginDashboardMetaDto> =
    modules.mapNotNull { module ->
        if (module.enabled) module.pluginMeta else null
    }

/** 返回已启用但尚未写入缓存映射的插件仪表盘，用于按需补拉。 */
internal fun missingEnabledPluginDashboardMetas(
    modules: List<DashboardModuleToggle>,
    cachedWidgets: Map<String, String>,
): List<PluginDashboardMetaDto> = enabledPluginDashboardMetas(modules)
    .filter { meta ->
        val modernKey = pluginDashboardModuleId(meta)
        val legacyKey = "${meta.id}:${meta.key}"
        modernKey !in cachedWidgets && legacyKey !in cachedWidgets
    }

/** 从缓存映射读取某个插件仪表盘的页面 JSON（兼容新稳定键与旧 `id:key` 内存键）。 */
internal fun lookupCachedPluginWidget(
    cachedWidgets: Map<String, String>?,
    meta: PluginDashboardMetaDto,
): String? {
    if (cachedWidgets.isNullOrEmpty()) return null
    return cachedWidgets[pluginDashboardModuleId(meta)] ?: cachedWidgets["${meta.id}:${meta.key}"]
}

/** 将持久化模块列表编码为 JSON 数组字符串。 */
internal fun encodePersistedDashboardModules(list: List<PersistedDashboardModule>): String =
    buildJsonArray {
        list.forEach { item ->
            add(
                buildJsonObject {
                    put("id", item.id)
                    put("enabled", item.enabled)
                },
            )
        }
    }.toString()

/** 解析新版 JSON 持久化列表；内容非法时返回空列表。 */
internal fun decodePersistedDashboardModules(raw: String): List<PersistedDashboardModule> {
    val arr = runCatching { dashboardModulesJson.parseToJsonElement(raw) as? JsonArray }.getOrNull() ?: return emptyList()
    val seen = LinkedHashSet<String>()
    return arr.mapNotNull { el ->
        val obj = el as? JsonObject ?: return@mapNotNull null
        val id = obj["id"]?.jsonPrimitive?.content?.trim().orEmpty()
        val enabled = obj["enabled"]?.jsonPrimitive?.booleanOrNull ?: return@mapNotNull null
        if (id.isEmpty() || !seen.add(id)) return@mapNotNull null
        PersistedDashboardModule(id = id, enabled = enabled)
    }
}

/** 解析旧版 v4 逗号分隔字符串（`id:1,id:0`），用于无感迁移已有用户的模块编排与开关设置。 */
internal fun decodeLegacyDashboardModulesSpec(raw: String): List<PersistedDashboardModule> {
    val seen = LinkedHashSet<String>()
    return raw.split(",").mapNotNull { token ->
        val sep = token.lastIndexOf(':')
        if (sep <= 0) return@mapNotNull null
        val id = token.substring(0, sep).trim()
        val flag = token.substring(sep + 1).trim()
        if (id.isEmpty() || !seen.add(id)) return@mapNotNull null
        PersistedDashboardModule(id = id, enabled = flag == "1")
    }
}

/** 读取当前实例与账号作用域下的持久化模块配置；首次读取时自动回退并迁移旧版全局配置。 */
internal fun loadPersistedDashboardModules(context: Context, scopeKey: String): List<PersistedDashboardModule> {
    val prefs = context.getSharedPreferences(DASHBOARD_MODULES_PREFS_NAME, Context.MODE_PRIVATE)
    prefs.getString(scopeKey, null)?.takeIf { it.isNotBlank() }?.let { scopedRaw ->
        val decoded = decodePersistedDashboardModules(scopedRaw)
        if (decoded.isNotEmpty()) return decoded
    }
    val legacyRaw = prefs.getString(LEGACY_DASHBOARD_MODULES_SPEC_KEY, null)?.takeIf { it.isNotBlank() }
        ?: return emptyList()
    return decodeLegacyDashboardModulesSpec(legacyRaw)
}

/** 保存当前实例与账号作用域下的持久化模块配置。 */
internal fun savePersistedDashboardModules(
    context: Context,
    scopeKey: String,
    list: List<PersistedDashboardModule>,
) {
    context.getSharedPreferences(DASHBOARD_MODULES_PREFS_NAME, Context.MODE_PRIVATE)
        .edit()
        .putString(scopeKey, encodePersistedDashboardModules(list))
        .apply()
}

private fun toPluginDashboardModuleToggle(
    meta: PluginDashboardMetaDto,
    enabled: Boolean,
): DashboardModuleToggle {
    val title = meta.name.ifBlank { meta.id }
    val detail = listOf(meta.id, meta.key).filter(String::isNotBlank).joinToString(" · ")
    val subtitle = if (detail.isNotBlank() && detail != title) "插件仪表盘 · $detail" else "插件仪表盘"
    return DashboardModuleToggle(
        id = pluginDashboardModuleId(meta),
        title = title,
        enabled = enabled,
        subtitle = subtitle,
        pluginMeta = meta,
    )
}

private fun encodeLengthPrefixedParts(vararg parts: String): String =
    parts.joinToString(separator = "") { "${it.length}:$it" }

private fun normalizeDashboardServerUrl(serverUrl: String): String {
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
