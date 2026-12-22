package com.moviepilot.feature.settings

import com.moviepilot.rustbridge.PluginSourceCandidateDto
import com.moviepilot.rustbridge.PluginSourceIdentityDto
import com.moviepilot.rustbridge.PluginSourceOptionsDto

/** 二次确认时冻结目标仓库和来源 revision，不随后台读取悄悄改变用户确认内容。 */
internal data class PluginSourceConfirmation(
    val target: PluginSourceCandidateDto,
    val currentSource: String,
    val expectedRevision: Long?,
) {
    val isChange: Boolean get() = expectedRevision != null
    val isThirdParty: Boolean get() = target.sourceType == "third_party"
    val actionLabel: String get() = if (isChange) "确认更换" else "确认绑定"
    val title: String get() = if (isChange) "确认更换仓库" else "确认绑定仓库"

    /** 与网页一致，明确告知确认会安装目标当前版本；第三方来源另行以提示卡片强调风险。 */
    fun description(pluginName: String): String = buildString {
        if (isChange) {
            append("将插件「$pluginName」的仓库从 $currentSource 更换为 ${pluginSourceKeyLabel(target.sourceKey)}。")
        } else {
            append("将插件「$pluginName」绑定到 ${pluginSourceKeyLabel(target.sourceKey)}。")
        }
        append("确认后会立即安装该仓库的当前版本。")
    }

    /** 第三方仓库风险文案，供确认框独立告警块展示。 */
    val riskNotice: String?
        get() = if (isThirdParty) "这是第三方仓库，后续更新将来自该仓库，请确认来源可信后继续。" else null
}

/** 仓库标识仅用于显示，绝不根据标签反推可提交的 URL。 */
internal fun pluginSourceKeyLabel(key: String?): String = key?.removePrefix("github:")?.ifBlank { null } ?: "未知"

/** 来源类型面向用户的简短标签。 */
internal fun pluginSourceTypeLabel(sourceType: String?): String = when (sourceType) {
    "official" -> "官方"
    "third_party" -> "第三方"
    "local" -> "本地"
    else -> "未知"
}

/** 仅在载荷为本地或与可信绑定来源不一致时单独展示运行来源，避免重复信息。 */
internal fun shouldShowPluginPayloadSource(identity: PluginSourceIdentityDto?): Boolean {
    identity ?: return false
    if (identity.payloadSourceType == "local") return true
    if (identity.payloadSourceKey.isNullOrBlank()) return false
    return !identity.hasTrustedOnlineSource || identity.payloadSourceKey != identity.trustedSourceKey
}

/** 仅从当前权威候选中建立确认；未知身份、不支持的新类型、当前仓库和缺失/无效 revision 均不可提交。 */
internal fun pluginSourceConfirmation(options: PluginSourceOptionsDto?, selectedKey: String?): PluginSourceConfirmation? {
    options ?: return null
    val identity = options.identity
    if (identity?.hasUnsupportedTrustedType == true) return null
    val candidate = options.actionCandidates.firstOrNull { it.sourceKey == selectedKey } ?: return null
    val bound = identity?.hasTrustedOnlineSource == true
    val revision = if (bound) identity?.revision?.takeIf { it >= 1L } ?: return null else null
    return PluginSourceConfirmation(
        target = candidate,
        currentSource = if (bound) pluginSourceKeyLabel(identity?.trustedSourceKey) else "未绑定",
        expectedRevision = revision,
    )
}
