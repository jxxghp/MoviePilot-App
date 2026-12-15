package com.moviepilot.feature.agent

import com.moviepilot.rustbridge.AgentAttachmentDto
import com.moviepilot.rustbridge.AgentConversationAttachment
import com.moviepilot.rustbridge.AgentConversationChoice
import com.moviepilot.rustbridge.AgentConversationChoiceButton

/** 保留服务端二维行布局，只有未提供行布局时才显示平铺按钮集合。 */
internal fun agentChoiceRows(choice: AgentConversationChoice): List<List<AgentConversationChoiceButton>> =
    if (choice.buttonRows.isNotEmpty()) choice.buttonRows else listOf(choice.buttons)

/** selected_value 与回调编码独立；只有唯一显示标签可准确高亮，歧义保留结果文字。 */
internal fun agentChoiceButtonSelected(
    choice: AgentConversationChoice,
    button: AgentConversationChoiceButton,
): Boolean {
    if (choice.status != "selected" || choice.selectedLabel != button.label) return false
    val matching = (choice.buttons + choice.buttonRows.flatten()).filter { it.label == button.label }
        .map { it.callbackData }.distinct()
    return matching.size == 1 && matching.single() == button.callbackData
}

/** 仅在附件网络边界生成既有 DTO，不保存另一份可写会话投影或修改规范 URL。 */
internal fun downloadAgentAttachment(
    attachment: AgentConversationAttachment,
    resolve: (String) -> String? = { null },
): AgentAttachmentDto = AgentAttachmentDto(
    kind = attachment.kind,
    url = resolve(attachment.url) ?: attachment.url,
    downloadUrl = attachment.downloadUrl?.let { resolve(it) ?: it }.orEmpty(),
    name = attachment.name.orEmpty(), mimeType = attachment.mimeType.orEmpty(), size = attachment.size ?: 0L,
    ref = attachment.ref.orEmpty(), sha256 = attachment.sha256.orEmpty(), localPath = attachment.localPath.orEmpty(),
)

/** 上传回执转换为规范展示附件，摘要、大小和原来源均保留供 Controller 校验。 */
internal fun canonicalAgentAttachment(attachment: AgentAttachmentDto): AgentConversationAttachment =
    AgentConversationAttachment(kind = attachment.kind, url = attachment.url,
        downloadUrl = attachment.downloadUrl.takeIf { it.isNotEmpty() }, name = attachment.name,
        mimeType = attachment.mimeType.takeIf { it.isNotEmpty() }, size = attachment.size,
        sha256 = attachment.sha256.takeIf { it.isNotEmpty() }, ref = attachment.ref.takeIf { it.isNotEmpty() },
        localPath = attachment.localPath.takeIf { it.isNotEmpty() }, status = "ready")
