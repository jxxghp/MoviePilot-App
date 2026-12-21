package com.moviepilot.rustbridge

import java.net.URLDecoder
import java.nio.charset.StandardCharsets

/** 服务端保存的在线更新身份与最近载荷来源；缺失或无效 revision（< 1）时禁止换源。 */
data class PluginSourceIdentityDto(
    val trustedSourceType: String,
    val trustedSourceKey: String?,
    val payloadSourceType: String,
    val payloadSourceKey: String?,
    val revision: Long?,
) {
    /** 本地载荷或遗留身份不代表已经绑定在线仓库。 */
    val hasTrustedOnlineSource: Boolean
        get() = trustedSourceType in setOf("official", "third_party") && !trustedSourceKey.isNullOrBlank()

    /** 服务端返回了当前客户端尚未识别的可信来源类型时，不得误判为未绑定。 */
    val hasUnsupportedTrustedType: Boolean
        get() = trustedSourceType !in setOf("unknown", "official", "third_party")

    /** 服务端换源接口要求 CAS revision >= 1。 */
    val hasValidRevision: Boolean
        get() = revision != null && revision >= 1L
}

/** 来源选项只携带仓库标识与版本元数据，不直接请求第三方仓库。 */
data class PluginSourceCandidateDto(
    val sourceType: String,
    val sourceKey: String?,
    val repoUrl: String?,
    val packageGeneration: String,
    val pluginVersion: String?,
) {
    /** 在线绑定仅接受已知类型、稳定来源键和不含凭据的 HTTP(S) 地址。 */
    val isOnline: Boolean
        get() = sourceType in setOf("official", "third_party") && !sourceKey.isNullOrBlank() &&
            PluginMenuProtocol.safeUrl(repoUrl) != null

    /** 提取本地候选的可读短路径；非本地候选返回 null。 */
    val localDisplayPath: String?
        get() {
            if (sourceType != "local") return null
            val raw = repoUrl?.trim().orEmpty()
            if (raw.isEmpty()) return null
            val stripped = raw.replace(Regex("^local://[^?]+\\?path="), "").substringBefore("&version=").substringBefore("&package_version=")
            val decoded = runCatching { URLDecoder.decode(stripped, StandardCharsets.UTF_8.name()) }.getOrDefault(stripped)
            val parts = decoded.split('/').filter { it.isNotBlank() }
            return when {
                parts.size > 2 -> "…/${parts.takeLast(2).joinToString("/")}"
                parts.isNotEmpty() -> decoded
                else -> null
            }
        }
}

/** 当前来源状态；候选不完整时仍允许用户明确确认服务端已经返回的可用来源。 */
data class PluginSourceOptionsDto(
    val pluginId: String,
    val inventoryComplete: Boolean,
    val selectionStatus: String,
    val selectionReason: String,
    val identity: PluginSourceIdentityDto?,
    val candidates: List<PluginSourceCandidateDto>,
) {
    /** 官方来源置顶，其次按来源键稳定排序；已绑定仓库不出现在换源目标中，本地候选永远只读。 */
    val actionCandidates: List<PluginSourceCandidateDto>
        get() = candidates.filter {
            it.isOnline &&
                (identity?.hasTrustedOnlineSource != true || it.sourceKey != identity.trustedSourceKey)
        }
            .distinctBy { it.sourceKey }
            .sortedWith(
                compareBy<PluginSourceCandidateDto> { if (it.sourceType == "official") 0 else 1 }
                    .thenBy { it.sourceKey.orEmpty().lowercase() }
            )

    /** 首个本地候选（只读展示，不参与在线绑定）。 */
    val localCandidate: PluginSourceCandidateDto?
        get() = candidates.firstOrNull { it.sourceType == "local" }
}

/** 来源安装结果保留重启要求，避免把依赖尚未生效提示成完全就绪。 */
data class PluginSourceInstallOutcomeDto(val restartRequired: Boolean, val message: String?)
