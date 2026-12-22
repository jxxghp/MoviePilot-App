package com.moviepilot.rustbridge

/** 运行中插件公开注册的安全能力；不包含命令参数、配置或存储原值。 */
data class PluginRuntimeCapabilitiesDto(
    val commands: List<PluginRuntimeCommandDto> = emptyList(),
    val actions: List<PluginRuntimeActionGroupDto> = emptyList(),
    val services: List<PluginRuntimeServiceDto> = emptyList(),
)

/** 运行时菜单命令摘要。 */
data class PluginRuntimeCommandDto(val cmd: String, val desc: String?, val pluginId: String?)

/** 按注册插件归组的动作摘要。 */
data class PluginRuntimeActionGroupDto(
    val pluginId: String?, val pluginName: String?, val actions: List<PluginRuntimeActionDto>,
)

/** 动作标识与展示名。 */
data class PluginRuntimeActionDto(val id: String, val name: String?)

/** 定时服务标识、展示名与触发器说明。 */
data class PluginRuntimeServiceDto(val id: String, val name: String?, val trigger: String?)

/** 持久化数据的只读摘要；明确不保留响应中的任何原值或额外 JSON。 */
data class PluginDataSummaryDto(
    val pluginId: String,
    val pluginName: String?,
    val pluginVersion: String?,
    val state: Boolean?,
    val count: Long,
    val totalChars: Long,
    val keys: List<PluginDataKeySummaryDto>,
    val keysTruncated: Boolean,
)

/** 一个存储键的诊断元数据，不包含该键对应的值。 */
data class PluginDataKeySummaryDto(
    val key: String, val valueType: String, val serializedChars: Long?, val sensitive: Boolean,
)

/** 源插件的在册实例总览；展示信息失败不丢弃日志等级接口给出的权威实例清单。 */
data class PluginInstanceOverviewDto(
    val pluginId: String, val instances: List<PluginInstanceDto>, val overlayFailed: Boolean = false,
)

/** 全部按实例操作以 instanceId 寻址，isHost 仅由源 ID 与实例 ID 比较派生。 */
data class PluginInstanceDto(
    val instanceId: String,
    val displayName: String,
    val isHost: Boolean,
    val isDefaultTarget: Boolean,
    val isEnabled: Boolean,
    val configuredLevel: String?,
    val expiresAt: String?,
    val effectiveLevel: String,
    /** false表示后端未提供启用状态；isEnabled此时只是保守占位，所有写操作必须禁用。 */
    val enabledStateKnown: Boolean = true,
)

/** 已停用且可恢复的分身；后缀来自服务端，不自行从实例 ID 截取。 */
data class PluginRestorableInstanceDto(
    val instanceId: String,
    val suffix: String,
    val pluginName: String?,
    val pluginDesc: String?,
    val hasConfig: Boolean,
)

/** 分身创建及恢复共用请求；空后缀自动分配，恢复时空展示字段表示保留旧值。 */
data class PluginCloneRequestDto(
    val suffix: String? = null,
    val name: String = "",
    val description: String = "",
    val icon: String? = null,
    val restorePrevious: Boolean = true,
)

/** partialSuccess 表示实例已存在但宿主注册不完整；只能警告并刷新，不应提示再次创建。 */
data class PluginCloneOutcomeDto(
    val instanceId: String, val partialSuccess: Boolean = false, val message: String = "",
)

/** 插件 API 失败保留后端说明及 422 字段校验，不把失败降级成空列表或 Boolean。 */
class PluginApiException(
    message: String,
    val status: Int? = null,
    val fieldErrors: Map<String, List<String>> = emptyMap(),
) : IllegalStateException(message)

/** 关于页的详情、历史与已验证 HTTP(S) 文档入口；不抓取远端文档正文。 */
data class PluginAboutDto(
    val pluginId: String,
    val name: String? = null,
    val description: String? = null,
    val version: String? = null,
    val author: String? = null,
    val authorUrl: String? = null,
    val readmeUrl: String? = null,
    val history: Map<String, String> = emptyMap(),
    val documentationUnavailable: Boolean = false,
    val documentationError: String? = null,
)

/** 只读发布记录与当前版本信息，不在版本历史菜单暴露安装或切源。 */
data class PluginReleasesDto(
    val releaseSupported: Boolean,
    val latestVersion: String?,
    val currentVersion: String?,
    val items: List<PluginReleaseItemDto>,
)

/** 一个发布版本的展示摘要。 */
data class PluginReleaseItemDto(
    val version: String,
    val tagName: String,
    val name: String,
    val publishedAt: String?,
    val body: String,
    val assetName: String,
    val isLatest: Boolean,
    val isCurrent: Boolean,
)
