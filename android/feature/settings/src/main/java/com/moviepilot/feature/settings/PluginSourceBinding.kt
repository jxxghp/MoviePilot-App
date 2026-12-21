package com.moviepilot.feature.settings

import com.moviepilot.rustbridge.PluginSourceCandidateDto
import com.moviepilot.rustbridge.PluginSourceOptionsDto

/** 二次确认时冻结目标仓库和来源 revision，不随后台读取悄悄改变用户确认内容。 */
internal data class PluginSourceConfirmation(
    val target: PluginSourceCandidateDto,
    val currentSource: String,
    val expectedRevision: Long?,
) {
    val isChange: Boolean get() = expectedRevision != null
    val actionLabel: String get() = if (isChange) "确认更换" else "确认绑定"

    /** 与网页一致，明确告知确认会安装目标当前版本，第三方来源另行提示风险。 */
    fun description(pluginName: String): String = buildString {
        if (isChange) append("将插件「$pluginName」的仓库从 $currentSource 更换为 ${pluginSourceKeyLabel(target.sourceKey)}。")
        else append("将插件「$pluginName」绑定到 ${pluginSourceKeyLabel(target.sourceKey)}。")
        append("确认后会立即安装该仓库的当前版本。")
        if (target.sourceType == "third_party") append("\n\n这是第三方仓库，后续更新将来自该仓库，请确认后继续。")
    }
}

/** 仓库标识仅用于显示，绝不根据标签反推可提交的 URL。 */
internal fun pluginSourceKeyLabel(key: String?): String = key?.removePrefix("github:")?.ifBlank { null } ?: "未知"

/** 仅从当前权威候选中建立确认；未知身份、当前仓库和缺失 revision 均不能被当成换源。 */
internal fun pluginSourceConfirmation(options: PluginSourceOptionsDto?, selectedKey: String?): PluginSourceConfirmation? {
    options ?: return null
    val candidate = options.actionCandidates.firstOrNull { it.sourceKey == selectedKey } ?: return null
    val bound = options.identity?.hasTrustedOnlineSource == true
    val revision = if (bound) options.identity?.revision?.takeIf { it >= 0 } ?: return null else null
    // 新增的未知可信来源类型不能被误判成遗留未绑定而走首次安装。
    if (options.identity?.trustedSourceType !in listOf(null, "unknown", "official", "third_party")) return null
    return PluginSourceConfirmation(candidate,
        if (bound) pluginSourceKeyLabel(options.identity?.trustedSourceKey) else "未绑定", revision)
}
