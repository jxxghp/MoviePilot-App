package com.moviepilot.feature.agent

import com.moviepilot.rustbridge.AgentAttachmentDto
import com.moviepilot.rustbridge.AgentConversationAttachment
import com.moviepilot.rustbridge.AgentConversationChoice
import com.moviepilot.rustbridge.AgentConversationChoiceButton
import org.junit.Assert.*
import org.junit.Test

/** 展示策略直接调用生产辅助入口，验证实际选择身份和附件边界保真。 */
class AgentConversationRenderingTest {
    /** 二维按钮布局优先且保留空行、顺序和说明，不按平铺副本重复展示。 */
    @Test fun rowsKeepServerLayoutAndDescriptions() {
        val first = AgentConversationChoiceButton("first", "encoded:0", "first description")
        val second = AgentConversationChoiceButton("second", "encoded:1", "second description")
        val choice = AgentConversationChoice("choice", buttons = mutableListOf(first, second),
            buttonRows = mutableListOf(mutableListOf(first), mutableListOf(), mutableListOf(second)))
        assertEquals(listOf(listOf(first), emptyList<AgentConversationChoiceButton>(), listOf(second)), agentChoiceRows(choice))
        choice.buttonRows.clear()
        assertEquals(listOf(listOf(first, second)), agentChoiceRows(choice))
    }

    /** 回调编码并非选择业务值，唯一显示标签才可定位按钮。 */
    @Test fun uniqueLabelHighlightsWithoutEquatingValueWithCallback() {
        val button = AgentConversationChoiceButton("保留", "choice:encoded:0")
        val choice = AgentConversationChoice("choice", status = "selected", selectedLabel = "保留",
            selectedValue = "keep", buttons = mutableListOf(button), buttonRows = mutableListOf(mutableListOf(button)))
        assertTrue(agentChoiceButtonSelected(choice, button))
        choice.status = "pending"
        assertFalse(agentChoiceButtonSelected(choice, button))
    }

    /** 相同标签指向不同回调时不能猜测高亮，即使 value 恰好与其中编码相同。 */
    @Test fun ambiguousLabelsDoNotInventSelectionIdentity() {
        val one = AgentConversationChoiceButton("保留", "encoded:0")
        val two = AgentConversationChoiceButton("保留", "encoded:1")
        val choice = AgentConversationChoice("choice", status = "selected", selectedLabel = "保留",
            selectedValue = "encoded:1", buttons = mutableListOf(one, two))
        assertFalse(agentChoiceButtonSelected(choice, one))
        assertFalse(agentChoiceButtonSelected(choice, two))
    }

    /** 附件只在既有网络边界转换，生成附件大体积、SHA 和 URL 不被上传限制截断。 */
    @Test fun generatedAttachmentBoundaryRetainsIntegrityFieldsAndCanonicalObject() {
        val original = AgentConversationAttachment("file", "/source", downloadUrl = "/download", name = "archive.bin",
            mimeType = "application/octet-stream", size = 64L * 1024 * 1024, sha256 = "a".repeat(64),
            ref = "source-ref", localPath = "/synthetic/archive.bin")
        val converted = downloadAgentAttachment(original) { "https://synthetic.invalid$it" }
        assertEquals("/source", original.url)
        assertEquals("https://synthetic.invalid/download", converted.downloadUrl)
        assertEquals(original.size, converted.size)
        assertEquals(original.sha256, converted.sha256)
        assertEquals(original.ref, converted.ref)
        assertEquals(original.localPath, converted.localPath)
    }

    /** 上传回执转换不丢摘要和大小，供规范 Controller 独立校验真实可发送来源。 */
    @Test fun uploadReceiptProjectionRetainsAllIntegrityAndSourceFields() {
        val dto = AgentAttachmentDto(kind = "image", url = "https://synthetic.invalid/image",
            downloadUrl = "https://synthetic.invalid/download", ref = "image-ref", name = "image.png",
            mimeType = "image/png", size = 3, sha256 = "a".repeat(64), localPath = "/synthetic/image.png")
        val canonical = canonicalAgentAttachment(dto)
        assertEquals(dto.ref, canonical.ref)
        assertEquals(dto.sha256, canonical.sha256)
        assertEquals(dto.size, canonical.size)
        assertEquals(dto.localPath, canonical.localPath)
        assertEquals("ready", canonical.status)
    }
}
