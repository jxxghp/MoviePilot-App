package com.moviepilot.feature.agent

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.LinkAnnotation
import com.moviepilot.rustbridge.AgentConversationMessage
import com.moviepilot.rustbridge.AgentAttachmentDto
import com.moviepilot.rustbridge.AgentConversationAttachment
import com.moviepilot.rustbridge.AgentConversationChoice
import com.moviepilot.rustbridge.AgentConversationChoiceButton
import org.junit.Assert.*
import org.junit.Test

/** 展示策略直接调用生产辅助入口，验证实际选择身份和附件边界保真。 */
class AgentConversationRenderingTest {
    /** 已完成回复才可朗读，替换、系统角色和用户文本均不能沿用早先的操作。 */
    @Test fun speechAndAttachmentMustStillBelongToTheOriginalMessage() {
        val source = AgentReplySource("row", text = "普通回复")
        val audio = AgentConversationAttachment("audio", "message/agent/file/sample", size = 12)
        val row = AgentConversationMessage("row", content = " 普通回复 ", attachments = mutableListOf(audio))
        assertTrue(source.matches(listOf(row)))
        assertFalse(source.matches(listOf(row, row)))
        assertFalse(source.matches(listOf(row.copy(content = "更新后"))))
        assertFalse(source.matches(listOf(row.copy(status = "streaming"))))
        for (role in listOf("system", "user")) assertNull(row.copy(role = role).spokenReply())
        val selected = AgentReplySource("row", audio.copy())
        assertEquals(audio.url, downloadAgentAttachment(audio).url)
        assertTrue(selected.matches(listOf(row)))
        audio.size = 18
        assertFalse(selected.matches(listOf(row)))
        assertFalse(selected.matches(emptyList()))
        for (invalid in listOf(".", "..", "../text", "", "a/b")) assertEquals("附件", agentExportName(invalid))
        assertEquals("报告.txt", agentExportName("  报告.txt  "))
    }

    /** 点击注解保留 HTTPS 完整目标，非法地址和非网页协议只能展示文字。 */
    @Test fun linksKeepTheOriginalTargetAndExcludeInvalidSchemes() {
        val rendered = buildInlineMarkdown("[正文](https://example.invalid/a?q=2#heading) [无效](file:///a) [坏](https://)",
            Color.Blue, Color.Gray)
        assertEquals("正文 无效 坏", rendered.text)
        val link = rendered.getLinkAnnotations(0, rendered.length).single()
        assertEquals("https://example.invalid/a?q=2#heading", (link.item as LinkAnnotation.Url).url)
        assertEquals(0, link.start)
        assertEquals(2, link.end)
    }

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
