package com.moviepilot.rustbridge

import java.math.BigDecimal
import kotlinx.serialization.json.*

/** 规范工具条目；structured 仅用于本地渲染，不写入服务端快照。 */
data class AgentConversationTool(
    var id: String, var message: String, var status: String = "done",
    var toolName: String? = null, var structured: Boolean = false,
    val optionalFields: JsonObject = JsonObject(emptyMap()),
)

/** 保留正文和工具顺序的规范片段；可选字段记录区分缺省与显式 null。 */
data class AgentConversationSegment(
    var type: String, var content: String? = null, var toolIndex: Int? = null,
    val optionalFields: JsonObject = JsonObject(emptyMap()),
)

/** 公共展示附件保留真实服务端大小，不套用客户端上传的 32 MiB 上限。 */
data class AgentConversationAttachment(
    var kind: String, var url: String, var downloadUrl: String? = null,
    var name: String? = null, var mimeType: String? = null, var size: Long? = null,
    var sha256: String? = null, var ref: String? = null, var localPath: String? = null,
    var status: String? = null, val optionalFields: JsonObject = JsonObject(emptyMap()),
)

/** 选择按钮保留标签、回调编码和可空描述。 */
data class AgentConversationChoiceButton(
    var label: String, var callbackData: String, var description: String? = null,
    val optionalFields: JsonObject = JsonObject(emptyMap()),
)

/** 可直接展示的选择卡片；二维按钮行和已选结果均为合同内容。 */
data class AgentConversationChoice(
    var id: String, var prompt: String = "",
    var buttons: MutableList<AgentConversationChoiceButton> = mutableListOf(),
    var buttonRows: MutableList<MutableList<AgentConversationChoiceButton>> = mutableListOf(),
    var title: String? = null, var status: String? = null,
    var selectedLabel: String? = null, var selectedValue: String? = null,
    var selectedDescription: String? = null,
    val optionalFields: JsonObject = JsonObject(emptyMap()),
)

/** 选择反馈快照，缺省字段不被伪造成后端已提供的空值。 */
data class AgentConversationSelection(
    var choiceId: String, var title: String? = null, var prompt: String? = null,
    var buttons: List<AgentConversationChoiceButton>? = null,
    var buttonRows: List<List<AgentConversationChoiceButton>>? = null,
    var selectedLabel: String? = null, var selectedValue: String? = null,
    var selectedDescription: String? = null,
    val optionalFields: JsonObject = JsonObject(emptyMap()),
)

/** 唯一普通消息状态；服务端 id 与本地稳定 uiId 分离，时间戳保留小数。 */
data class AgentConversationMessage(
    var id: String, var uiId: String = id, var role: String = "assistant",
    var createdAt: Double = 0.0, var content: String = "", var status: String = "done",
    var tools: MutableList<AgentConversationTool> = mutableListOf(),
    var segments: MutableList<AgentConversationSegment> = mutableListOf(),
    var attachments: MutableList<AgentConversationAttachment> = mutableListOf(),
    var choices: MutableList<AgentConversationChoice> = mutableListOf(),
    var choiceSelection: AgentConversationSelection? = null,
    var steeringMessageId: String? = null, var thinking: Boolean? = null,
    var thinkingStartedAt: Double? = null, var thinkingElapsedMs: Double? = null,
    var localTurnId: String? = null,
    val optionalFields: JsonObject = JsonObject(emptyMap()),
)

/** 版本 2 输入回执；unknown 只说明快照中没有记录，不能据此重发业务请求。 */
sealed interface AgentHistoryTurnReceipt {
    /** 客户端输入 UUID 在同一权威快照中尚无持久化回执。 */
    val clientTurnId: String

    /** 未知回执没有服务端身份，不能清除早先已经验证的绑定。 */
    val serverId: String? get() = when (this) {
        is Unknown -> null
        is Accepted -> serverTurnId
        is Committed -> serverTurnId
    }

    /** 当前请求没有准入记录，执行结果未知。 */
    data class Unknown(override val clientTurnId: String) : AgentHistoryTurnReceipt

    /** 服务端已登记输入，但尚未提交对应展示消息。 */
    data class Accepted(
        override val clientTurnId: String, val serverTurnId: String,
    ) : AgentHistoryTurnReceipt

    /** 输入及其展示消息已经在同一事务中提交。 */
    data class Committed(
        override val clientTurnId: String, val serverTurnId: String,
        val messageIds: List<String>, val commitRevision: String,
    ) : AgentHistoryTurnReceipt
}

/** 版本 2 历史快照的实例与展示水位，回执仅覆盖请求显式查询的输入。 */
data class AgentConversationHistoryMetadata(
    val version: Int, val displayEpoch: String, val displayRevision: String,
    val turnReceipts: List<AgentHistoryTurnReceipt>,
)

/** SSE start 中的版本 2 回执绑定，公开输入、会话实例与展示水位必须同轮一致。 */
data class AgentConversationTurnEvent(
    val receipt: AgentHistoryTurnReceipt, val displayEpoch: String,
    val displayRevision: String, val replayed: Boolean, val inputMessageId: String? = null,
)

/** 已解码会话详情；metadata 只保存通过白名单与字段校验的历史元数据。 */
data class AgentConversationHistory(
    val sessionId: String, val messages: MutableList<AgentConversationMessage>,
    val isProcessing: Boolean, val metadata: JsonObject = JsonObject(emptyMap()),
    val historyMetadata: AgentConversationHistoryMetadata? = null,
    val allowsChannelContinuation: Boolean = false,
)

/** 状态修改前已完成严格解码的事件嵌套值。 */
data class AgentConversationValidatedEvent(
    val type: String, val attachment: AgentConversationAttachment? = null,
    val choice: AgentConversationChoice? = null, val steeringMessage: AgentConversationMessage? = null,
    val historyTurn: AgentConversationTurnEvent? = null,
)

/** 严格业务合同编解码器；缺省、合法 null、坏类型和未知字段保持不同语义。 */
object AgentConversationCodec {
    private val messageKeys = setOf("id", "role", "content", "createdAt", "status", "tools", "segments",
        "attachments", "choices", "choice_selection", "steering_message_id", "thinking",
        "thinking_started_at", "thinking_elapsed_ms")
    private val messageOptional = setOf("choice_selection", "steering_message_id", "thinking",
        "thinking_started_at", "thinking_elapsed_ms")
    private val choiceOptional = setOf("title", "status", "selected_label", "selected_value", "selected_description")
    private val selectionOptional = setOf("title", "prompt", "buttons", "button_rows", "selected_label",
        "selected_value", "selected_description")
    private val attachmentOptional = setOf("download_url", "name", "mime_type", "size", "sha256", "ref", "local_path", "status")
    private val historyMetadata = setOf("id", "client_session_id", "title", "preview", "channel", "source",
        "user_id", "username", "original_chat_id", "message_count", "created_at", "updated_at")

    /** 只接受普通 JSON 对象，数组、null 和基本类型不能冒充业务对象。 */
    fun objectValue(value: JsonElement): JsonObject = value as? JsonObject ?: invalid("需要对象")

    /** 严格读取一条服务端消息，缺省集合规范化，显式空集合保持为空。 */
    fun message(value: JsonElement): AgentConversationMessage = readMessage(objectValue(value), false)

    /** 读取完整历史，processing 必须明确提供，元数据不能变成未知字段后门。 */
    fun history(
        value: JsonElement, requestedTurnIds: List<String>? = null,
    ): AgentConversationHistory {
        val row = objectValue(value)
        val allowed = if (requestedTurnIds == null) historyMetadata else historyMetadata - "preview" + "history_meta"
        onlyKeys(row, allowed + setOf("session_id", "messages", "is_processing"))
        val sessionId = string(row, "session_id", required = true, nonempty = true)!!
        val processing = boolean(row, "is_processing", required = true)!!
        integer(row, "id", nullable = true)
        integer(row, "message_count", nonnegative = true)
        (historyMetadata - setOf("id", "message_count")).forEach { string(row, it, nullable = true) }
        val historyMeta = if (requestedTurnIds != null) {
            validateHistoryMetadata(row["history_meta"] ?: invalid("缺少版本历史元数据"), requestedTurnIds)
        } else null
        val messages = array(row, "messages", required = true).map(::message).toMutableList()
        if (historyMeta != null && messages.distinctBy { it.id }.size != messages.size) invalid("历史消息身份重复")
        return AgentConversationHistory(sessionId, messages, processing, optional(row, historyMetadata), historyMeta)
    }

    /** 读取完整选择卡片，所有嵌套按钮必须先校验后再交付归约器。 */
    fun choice(value: JsonElement): AgentConversationChoice {
        val row = objectValue(value)
        onlyKeys(row, choiceOptional + setOf("id", "prompt", "buttons", "button_rows"))
        choiceFields(row)
        return AgentConversationChoice(
            id = string(row, "id", required = true, nonempty = true)!!,
            prompt = string(row, "prompt") ?: "", buttons = buttons(row, "buttons").toMutableList(),
            buttonRows = buttonRows(row).map { it.toMutableList() }.toMutableList(),
            title = string(row, "title", nullable = true), status = string(row, "status"),
            selectedLabel = string(row, "selected_label", nullable = true),
            selectedValue = string(row, "selected_value", nullable = true),
            selectedDescription = string(row, "selected_description", nullable = true),
            optionalFields = optional(row, choiceOptional),
        )
    }

    /** 读取选择快照，缺少的布局和结果字段保持缺省。 */
    fun selection(value: JsonElement): AgentConversationSelection {
        val row = objectValue(value)
        onlyKeys(row, selectionOptional + "choice_id")
        choiceFields(row)
        return AgentConversationSelection(
            choiceId = string(row, "choice_id", required = true, nonempty = true)!!,
            title = string(row, "title", nullable = true), prompt = string(row, "prompt"),
            buttons = if (row.containsKey("buttons")) buttons(row, "buttons") else null,
            buttonRows = if (row.containsKey("button_rows")) buttonRows(row) else null,
            selectedLabel = string(row, "selected_label", nullable = true),
            selectedValue = string(row, "selected_value", nullable = true),
            selectedDescription = string(row, "selected_description", nullable = true),
            optionalFields = optional(row, selectionOptional),
        )
    }

    /** 原子解码替换快照的六个字段，保留旧消息身份、时间及交互元数据。 */
    fun replacement(target: JsonElement, current: AgentConversationMessage): AgentConversationMessage {
        val decoded = readMessage(objectValue(target), true)
        return cloneMessage(current).apply {
            content = decoded.content; status = decoded.status; tools = decoded.tools
            segments = decoded.segments; attachments = decoded.attachments; choices = decoded.choices
        }
    }

    /** 为没有片段的旧历史按工具在前、正文在后重建；显式空片段不走此路径。 */
    fun legacySegments(content: String, tools: List<AgentConversationTool>): MutableList<AgentConversationSegment> {
        val result = tools.indices.map { AgentConversationSegment("tool", toolIndex = it) }.toMutableList()
        if (content.isNotEmpty()) result += AgentConversationSegment("text", content = content)
        return result
    }

    /** 消息先完整验证后构造，只有旧版替换快照允许非数组片段走兼容重建。 */
    private fun readMessage(row: JsonObject, replacing: Boolean): AgentConversationMessage {
        onlyKeys(row, messageKeys)
        val id = string(row, "id", required = true, nonempty = true)!!
        oneOf(row, "role", setOf("user", "assistant", "system"), required = !replacing)
        val createdAt = number(row, "createdAt", required = !replacing) ?: 0.0
        val content = string(row, "content", required = replacing) ?: ""
        val status = string(row, "status", required = replacing) ?: "done"
        val tools = array(row, "tools", required = replacing).map(::tool).toMutableList()
        val segments = if (!row.containsKey("segments") || (replacing && row["segments"] !is JsonArray)) {
            legacySegments(content, tools)
        } else array(row, "segments").map(::segment).toMutableList()
        val attachments = array(row, "attachments", required = replacing).map(::attachment).toMutableList()
        val choices = array(row, "choices", required = replacing).map(::choice).toMutableList()
        val selection = row["choice_selection"]?.takeUnless { it is JsonNull }?.let(::selection)
        return AgentConversationMessage(
            id = id, uiId = id, role = string(row, "role") ?: "assistant", createdAt = createdAt,
            content = content, status = status, tools = tools, segments = segments,
            attachments = attachments, choices = choices, choiceSelection = selection,
            steeringMessageId = string(row, "steering_message_id", nonempty = true, nullable = true),
            thinking = boolean(row, "thinking"),
            thinkingStartedAt = number(row, "thinking_started_at", nullable = true),
            thinkingElapsedMs = number(row, "thinking_elapsed_ms"),
            optionalFields = optional(row, messageOptional),
        )
    }

    /** 旧工具身份与文本别名只在已知兼容范围内接收，坏类型不能默认为空。 */
    private fun tool(value: JsonElement): AgentConversationTool {
        val row = objectValue(value)
        onlyKeys(row, setOf("id", "tool_id", "tool_call_id", "tool_name", "message", "text", "status", "structured"))
        listOf("id", "tool_id", "tool_call_id").forEach { string(row, it, nonempty = true) }
        listOf("message", "text", "status").forEach { string(row, it) }
        requireOne(row, listOf("id", "tool_id", "tool_call_id")); requireOne(row, listOf("message", "text"))
        val toolName = string(row, "tool_name", nullable = true)
        return AgentConversationTool(
            id = listOf("id", "tool_id", "tool_call_id").firstNotNullOf { string(row, it) },
            message = listOf("message", "text").firstNotNullOf { string(row, it) },
            status = string(row, "status") ?: "done", toolName = toolName,
            structured = boolean(row, "structured") ?: (toolName != null),
            optionalFields = optional(row, setOf("tool_name")),
        )
    }

    /** 按片段分支验证正文及工具下标，保留合法空正文与文本段显式 null。 */
    private fun segment(value: JsonElement): AgentConversationSegment {
        val row = objectValue(value)
        onlyKeys(row, setOf("type", "content", "toolIndex"))
        oneOf(row, "type", setOf("text", "tool"), required = true)
        val type = string(row, "type", required = true)!!
        val content = string(row, "content", required = type == "text")
        val index = if (type == "tool") {
            val long = integer(row, "toolIndex", required = true, nonnegative = true)!!
            if (long > Int.MAX_VALUE) invalid("工具下标超出范围")
            long.toInt()
        } else {
            if (row.containsKey("toolIndex") && row["toolIndex"] !is JsonNull) invalid("文本段工具下标必须为 null")
            null
        }
        return AgentConversationSegment(type, content, index, optional(row, setOf("content", "toolIndex")))
    }

    /** 附件摘要、大小与来源严格校验，公共生成附件可超过上传上限。 */
    private fun attachment(value: JsonElement): AgentConversationAttachment {
        val row = objectValue(value)
        onlyKeys(row, attachmentOptional + setOf("kind", "url"))
        val kind = string(row, "kind", required = true, nonempty = true)!!
        val url = string(row, "url", required = true, nonempty = true)!!
        listOf("download_url", "mime_type", "ref").forEach { string(row, it, nonempty = true, nullable = true) }
        listOf("name", "local_path", "status").forEach { string(row, it, nullable = true) }
        val sha256 = string(row, "sha256", nullable = true)
        if (sha256 != null && !Regex("[a-fA-F0-9]{64}").matches(sha256)) invalid("附件摘要格式错误")
        return AgentConversationAttachment(kind, url, string(row, "download_url", nullable = true),
            string(row, "name", nullable = true), string(row, "mime_type", nullable = true),
            integer(row, "size", nonnegative = true, nullable = true), sha256,
            string(row, "ref", nullable = true), string(row, "local_path", nullable = true),
            string(row, "status", nullable = true), optional(row, attachmentOptional))
    }

    /** 校验选择卡片与结果快照共有字段。 */
    private fun choiceFields(row: JsonObject) {
        listOf("title", "selected_label", "selected_value", "selected_description").forEach { string(row, it, nullable = true) }
        string(row, "prompt")
    }

    /** 完整读取按钮数组，不过滤错误条目或空标签。 */
    private fun buttons(row: JsonObject, key: String): List<AgentConversationChoiceButton> = array(row, key).map(::button)

    /** 保留二维按钮行和空行，非数组不能冒充空行。 */
    private fun buttonRows(row: JsonObject): List<List<AgentConversationChoiceButton>> = array(row, "button_rows").map {
        (it as? JsonArray ?: invalid("按钮行需要数组")).map(::button)
    }

    /** 按钮标签与回调必须非空，描述的缺省与 null 分开保存。 */
    private fun button(value: JsonElement): AgentConversationChoiceButton {
        val row = objectValue(value)
        onlyKeys(row, setOf("label", "callback_data", "description"))
        return AgentConversationChoiceButton(string(row, "label", required = true, nonempty = true)!!,
            string(row, "callback_data", required = true, nonempty = true)!!,
            string(row, "description", nullable = true), optional(row, setOf("description")))
    }

    /** 编码服务端字段并验证，不输出 uiId 或工具的本地 structured 标记。 */
    fun encodeMessage(message: AgentConversationMessage): JsonObject {
        onlyKeys(message.optionalFields, messageOptional)
        val row = mutableMapOf<String, JsonElement>(
            "id" to JsonPrimitive(message.id), "role" to JsonPrimitive(message.role),
            "createdAt" to JsonPrimitive(message.createdAt), "content" to JsonPrimitive(message.content),
            "status" to JsonPrimitive(message.status), "tools" to JsonArray(message.tools.map(::encodeTool)),
            "segments" to JsonArray(message.segments.map(::encodeSegment)),
            "attachments" to JsonArray(message.attachments.map(::encodeAttachment)),
            "choices" to JsonArray(message.choices.map(::encodeChoice)),
        )
        putOptional(row, "choice_selection", message.choiceSelection?.let(::encodeSelection), message.optionalFields)
        putOptional(row, "steering_message_id", message.steeringMessageId?.let { JsonPrimitive(it) }, message.optionalFields)
        putOptional(row, "thinking", message.thinking?.let { JsonPrimitive(it) }, message.optionalFields)
        putOptional(row, "thinking_started_at", message.thinkingStartedAt?.let { JsonPrimitive(it) }, message.optionalFields)
        putOptional(row, "thinking_elapsed_ms", message.thinkingElapsedMs?.let { JsonPrimitive(it) }, message.optionalFields)
        return JsonObject(row).also { readMessage(it, false) }
    }

    /** 集合编码使用独立 JSON 对象，不持久化任何本地行身份。 */
    fun encodeMessages(messages: List<AgentConversationMessage>): JsonArray = JsonArray(messages.map(::encodeMessage))

    /** 深拷贝规范消息及本地渲染标记，避免替换或快照共享可写集合。 */
    fun cloneMessage(message: AgentConversationMessage): AgentConversationMessage {
        val result = AgentConversationCodec.message(encodeMessage(message))
        result.uiId = message.uiId
        result.localTurnId = message.localTurnId
        message.tools.forEachIndexed { index, tool -> result.tools[index].structured = tool.structured }
        return result
    }

    /** 编码选择卡片，typed 值覆盖旧字段内容，原字段只决定显式 null 是否保留。 */
    fun encodeChoice(choice: AgentConversationChoice): JsonObject {
        onlyKeys(choice.optionalFields, choiceOptional)
        val row = mutableMapOf<String, JsonElement>("id" to JsonPrimitive(choice.id),
            "prompt" to JsonPrimitive(choice.prompt), "buttons" to JsonArray(choice.buttons.map(::encodeButton)),
            "button_rows" to JsonArray(choice.buttonRows.map { JsonArray(it.map(::encodeButton)) }))
        putOptional(row, "title", choice.title?.let { JsonPrimitive(it) }, choice.optionalFields)
        putOptional(row, "status", choice.status?.let { JsonPrimitive(it) }, choice.optionalFields)
        putOptional(row, "selected_label", choice.selectedLabel?.let { JsonPrimitive(it) }, choice.optionalFields)
        putOptional(row, "selected_value", choice.selectedValue?.let { JsonPrimitive(it) }, choice.optionalFields)
        putOptional(row, "selected_description", choice.selectedDescription?.let { JsonPrimitive(it) }, choice.optionalFields)
        return JsonObject(row).also { AgentConversationCodec.choice(it) }
    }

    /** 编码完整选择快照，缺省字段继续缺省，不用旧 raw JSON 覆盖编辑结果。 */
    fun encodeSelection(selection: AgentConversationSelection): JsonObject {
        onlyKeys(selection.optionalFields, selectionOptional)
        val row = mutableMapOf<String, JsonElement>("choice_id" to JsonPrimitive(selection.choiceId))
        putOptional(row, "title", selection.title?.let { JsonPrimitive(it) }, selection.optionalFields)
        putOptional(row, "prompt", selection.prompt?.let { JsonPrimitive(it) }, selection.optionalFields)
        putOptional(row, "buttons", selection.buttons?.let { JsonArray(it.map(::encodeButton)) }, selection.optionalFields)
        putOptional(row, "button_rows", selection.buttonRows?.let { rows -> JsonArray(rows.map { JsonArray(it.map(::encodeButton)) }) }, selection.optionalFields)
        putOptional(row, "selected_label", selection.selectedLabel?.let { JsonPrimitive(it) }, selection.optionalFields)
        putOptional(row, "selected_value", selection.selectedValue?.let { JsonPrimitive(it) }, selection.optionalFields)
        putOptional(row, "selected_description", selection.selectedDescription?.let { JsonPrimitive(it) }, selection.optionalFields)
        return JsonObject(row).also { AgentConversationCodec.selection(it) }
    }

    /** 工具只输出规范 wire 字段，本地 structured 不泄漏到服务端。 */
    private fun encodeTool(tool: AgentConversationTool): JsonObject {
        onlyKeys(tool.optionalFields, setOf("tool_name"))
        val row = mutableMapOf<String, JsonElement>("id" to JsonPrimitive(tool.id),
            "message" to JsonPrimitive(tool.message), "status" to JsonPrimitive(tool.status))
        putOptional(row, "tool_name", tool.toolName?.let { JsonPrimitive(it) }, tool.optionalFields)
        return JsonObject(row).also { AgentConversationCodec.tool(it) }
    }

    /** 编码片段保留文本段显式 null 的工具下标。 */
    private fun encodeSegment(segment: AgentConversationSegment): JsonObject {
        onlyKeys(segment.optionalFields, setOf("content", "toolIndex"))
        val row = mutableMapOf<String, JsonElement>("type" to JsonPrimitive(segment.type))
        putOptional(row, "content", segment.content?.let { JsonPrimitive(it) }, segment.optionalFields)
        putOptional(row, "toolIndex", segment.toolIndex?.let { JsonPrimitive(it) }, segment.optionalFields)
        return JsonObject(row).also { AgentConversationCodec.segment(it) }
    }

    /** 为公共附件创建独立编码对象，不附加上传限制或本地界面状态。 */
    private fun encodeAttachment(item: AgentConversationAttachment): JsonObject {
        onlyKeys(item.optionalFields, attachmentOptional)
        val row = mutableMapOf<String, JsonElement>("kind" to JsonPrimitive(item.kind), "url" to JsonPrimitive(item.url))
        putOptional(row, "download_url", item.downloadUrl?.let { JsonPrimitive(it) }, item.optionalFields)
        putOptional(row, "name", item.name?.let { JsonPrimitive(it) }, item.optionalFields)
        putOptional(row, "mime_type", item.mimeType?.let { JsonPrimitive(it) }, item.optionalFields)
        putOptional(row, "size", item.size?.let { JsonPrimitive(it) }, item.optionalFields)
        putOptional(row, "sha256", item.sha256?.let { JsonPrimitive(it) }, item.optionalFields)
        putOptional(row, "ref", item.ref?.let { JsonPrimitive(it) }, item.optionalFields)
        putOptional(row, "local_path", item.localPath?.let { JsonPrimitive(it) }, item.optionalFields)
        putOptional(row, "status", item.status?.let { JsonPrimitive(it) }, item.optionalFields)
        return JsonObject(row).also { attachment(it) }
    }

    /** 编码按钮描述，保留服务端明确提供的 null。 */
    private fun encodeButton(button: AgentConversationChoiceButton): JsonObject {
        onlyKeys(button.optionalFields, setOf("description"))
        val row = mutableMapOf<String, JsonElement>("label" to JsonPrimitive(button.label), "callback_data" to JsonPrimitive(button.callbackData))
        putOptional(row, "description", button.description?.let { JsonPrimitive(it) }, button.optionalFields)
        return JsonObject(row).also { AgentConversationCodec.button(it) }
    }

    /** 当前 typed 值优先，原字段存在时才保留明确 null。 */
    private fun putOptional(row: MutableMap<String, JsonElement>, key: String, value: JsonElement?, original: JsonObject) {
        if (value != null) row[key] = value else if (original.containsKey(key)) row[key] = JsonNull
    }

    /** 只拷贝经过调用方完整校验的白名单可选字段。 */
    private fun optional(row: JsonObject, allowed: Set<String>): JsonObject = JsonObject(row.filterKeys { it in allowed })

    /** 已知对象不能静默丢弃额外字段。 */
    private fun onlyKeys(row: JsonObject, allowed: Set<String>) {
        if (!allowed.containsAll(row.keys)) invalid("未知字段")
    }

    /** 必需字符串、合法 null 与缺省分别处理，正文空白不裁剪。 */
    private fun string(row: JsonObject, key: String, required: Boolean = false, nonempty: Boolean = false, nullable: Boolean = false): String? {
        val value = row[key] ?: return if (required) invalid("缺少字符串字段 $key") else null
        if (value is JsonNull && nullable) return null
        val primitive = value as? JsonPrimitive ?: invalid("字符串字段错误 $key")
        if (!primitive.isString || (nonempty && primitive.content.isEmpty())) invalid("字符串字段错误 $key")
        return primitive.content
    }

    /** JSON 数字必须有限，字符串与布尔值不能作为数字。 */
    private fun number(row: JsonObject, key: String, required: Boolean = false, nonnegative: Boolean = false, nullable: Boolean = false): Double? {
        val value = row[key] ?: return if (required) invalid("缺少数字字段 $key") else null
        if (value is JsonNull && nullable) return null
        val primitive = value as? JsonPrimitive ?: invalid("数字字段错误 $key")
        val number = if (!primitive.isString) primitive.doubleOrNull else null
        if (number == null || !number.isFinite() || (nonnegative && number < 0)) invalid("数字字段错误 $key")
        return number
    }

    /** 数学整数使用精确十进制检查，拒绝小数、溢出、字符串和布尔伪值。 */
    private fun integer(row: JsonObject, key: String, required: Boolean = false, nonnegative: Boolean = false, nullable: Boolean = false): Long? {
        val value = row[key] ?: return if (required) invalid("缺少整数字段 $key") else null
        if (value is JsonNull && nullable) return null
        val primitive = value as? JsonPrimitive ?: invalid("整数字段错误 $key")
        if (primitive.isString) invalid("整数字段错误 $key")
        val result = try { BigDecimal(primitive.content).longValueExact() } catch (_: ArithmeticException) {
            invalid("整数字段错误 $key")
        } catch (_: NumberFormatException) { invalid("整数字段错误 $key") }
        if (nonnegative && result < 0) invalid("整数字段错误 $key")
        return result
    }

    /** 严格读取布尔，不做字符串或数字转换。 */
    private fun boolean(row: JsonObject, key: String, required: Boolean = false): Boolean? {
        val value = row[key] ?: return if (required) invalid("缺少布尔字段 $key") else null
        val primitive = value as? JsonPrimitive ?: invalid("布尔字段错误 $key")
        return if (!primitive.isString) primitive.booleanOrNull ?: invalid("布尔字段错误 $key") else invalid("布尔字段错误 $key")
    }

    /** 状态值属于合同声明的有限集合。 */
    private fun oneOf(row: JsonObject, key: String, allowed: Set<String>, required: Boolean = false) {
        val value = string(row, key, required)
        if (value != null && value !in allowed) invalid("状态字段错误 $key")
    }

    /** 非数组不能冒充空集合，旧版 segments 例外由消息解码明确处理。 */
    private fun array(row: JsonObject, key: String, required: Boolean = false): JsonArray {
        val value = row[key] ?: return if (required) invalid("缺少数组字段 $key") else JsonArray(emptyList())
        return value as? JsonArray ?: invalid("数组字段错误 $key")
    }

    /** 至少明确提供一个规范字段或已知别名，坏类型仍由逐字段验证拒绝。 */
    private fun requireOne(row: JsonObject, keys: List<String>) {
        if (keys.none(row::containsKey)) invalid("缺少必需字段")
    }

    /** 能力端点只允许空数组与整数 2，异常响应不能触发降级写入。 */
    internal fun supportsVersion2(value: JsonElement): Boolean {
        val row = objectValue(value)
        onlyKeys(row, setOf("history_versions"))
        val versions = array(row, "history_versions", required = true)
        if (versions.isEmpty()) return false
        if (versions.singleOrNull() != JsonPrimitive(2)) invalid("历史能力无效")
        return true
    }

    /** 发起 GET 前与解析回执时共用相同的输入身份限制。 */
    internal fun validateQuery(ids: List<String>) {
        if (ids.size > 100 || ids.toSet().size != ids.size || ids.any { !isHistoryUuid(it) }) invalid("历史查询输入无效")
    }

    /** 验证版本、实例、水位及查询回执顺序，避免错误快照确认本地输入。 */
    internal fun validateHistoryMetadata(
        value: JsonElement, requestedTurnIds: List<String>,
    ): AgentConversationHistoryMetadata {
        validateQuery(requestedTurnIds)
        val row = objectValue(value)
        onlyKeys(row, setOf("version", "display_epoch", "display_revision", "turn_receipts"))
        val rawVersion = row["version"] as? JsonPrimitive ?: invalid("历史版本无效")
        if (rawVersion.isString || rawVersion.content != "2") invalid("历史版本无效")
        val epoch = string(row, "display_epoch", required = true, nonempty = true)!!
        val revision = string(row, "display_revision", required = true, nonempty = true)!!
        if (!isHistoryUuid(epoch) || !isHistoryRevision(revision)) invalid("历史实例或版本水位无效")
        val rawReceipts = array(row, "turn_receipts", required = true)
        if (rawReceipts.size != requestedTurnIds.size) invalid("历史回执数量不匹配")
        val clients = mutableSetOf<String>()
        val servers = mutableSetOf<String>()
        // 选择反馈和续流可在不同版本引用同一行，同一提交中归属必须唯一。
        val assigned = mutableSetOf<Pair<String, String>>()
        val receipts = rawReceipts.mapIndexed { index, raw ->
            val receipt = objectValue(raw)
            val state = string(receipt, "display_state", required = true, nonempty = true)!!
            val client = string(receipt, "client_turn_id", required = true, nonempty = true)!!
            if (client != requestedTurnIds[index] || !clients.add(client)) invalid("历史输入回执次序无效")
            when (state) {
                "unknown" -> {
                    onlyKeys(receipt, setOf("client_turn_id", "display_state"))
                    AgentHistoryTurnReceipt.Unknown(client)
                }
                "accepted" -> {
                    onlyKeys(receipt, setOf("client_turn_id", "display_state", "server_turn_id",
                        "message_ids", "commit_revision"))
                    val server = string(receipt, "server_turn_id", required = true, nonempty = true)!!
                    val ids = array(receipt, "message_ids", required = true)
                    if (!isHistoryUuid(server) || !servers.add(server) || ids.isNotEmpty() ||
                        receipt["commit_revision"] != JsonNull) invalid("历史准入回执无效")
                    AgentHistoryTurnReceipt.Accepted(client, server)
                }
                "committed" -> {
                    onlyKeys(receipt, setOf("client_turn_id", "display_state", "server_turn_id",
                        "message_ids", "commit_revision"))
                    val server = string(receipt, "server_turn_id", required = true, nonempty = true)!!
                    val ids = array(receipt, "message_ids", required = true).map { item ->
                        val primitive = item as? JsonPrimitive ?: invalid("历史消息身份无效")
                        if (!primitive.isString || primitive.content.isEmpty()) invalid("历史消息身份无效")
                        primitive.content
                    }
                    val committedRevision = string(receipt, "commit_revision", required = true, nonempty = true)!!
                    if (!isHistoryUuid(server) || !servers.add(server) || ids.isEmpty() ||
                        ids.any { !assigned.add(committedRevision to it) } || !isHistoryRevision(committedRevision) ||
                        compareRevision(committedRevision, revision) > 0) invalid("历史提交回执无效")
                    AgentHistoryTurnReceipt.Committed(client, server, ids, committedRevision)
                }
                else -> invalid("历史回执状态无效")
            }
        }
        return AgentConversationHistoryMetadata(2, epoch, revision, receipts)
    }

    /** 历史协议只接受小写规范 UUID，禁止解析器重写客户端身份。 */
    internal fun isHistoryUuid(value: String): Boolean = Regex(
        "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    ).matches(value)

    /** 水位仅接受规范非负十进制文本，比较时不经过有界整数转换。 */
    private fun isHistoryRevision(value: String): Boolean = Regex("^(0|[1-9][0-9]*)$").matches(value)

    /** 按十进制长度及字典序比较任意长度的版本水位。 */
    internal fun compareRevision(left: String, right: String): Int =
        if (left.length == right.length) left.compareTo(right) else left.length.compareTo(right.length)

    /** 统一返回脱敏协议错误，不携带输入中的私密内容。 */
    private fun invalid(reason: String): Nothing = throw IllegalArgumentException("Agent 会话合同：$reason")

    /** 已知事件在任何状态修改前完整预检，未知事件保留给归约器安全忽略。 */
    fun validateEvent(type: String, value: JsonObject, versioned: Boolean = false): AgentConversationValidatedEvent {
        val known = setOf("start", "delta", "tool", "thinking", "attachment", "choice", "message_update",
            "steering", "done", "error", "interaction-protected")
        if (type !in known) return AgentConversationValidatedEvent(type)
        val declared = string(value, "type")
        if (declared != null && declared != type) invalid("事件类型不一致")
        string(value, "assistant_message_id", nonempty = true)
        var attachment: AgentConversationAttachment? = null
        var choice: AgentConversationChoice? = null
        var steeringMessage: AgentConversationMessage? = null
        var historyTurn: AgentConversationTurnEvent? = null
        when (type) {
            "start" -> {
                eventKeys(value, setOf("session_id", "turn"))
                string(value, "session_id", required = true, nonempty = true)
                historyTurn = value["turn"]?.let(::validateTurnEvent)
            }
            "delta" -> {
                eventKeys(value, setOf("content", "delta", "text"))
                listOf("content", "delta", "text").forEach { string(value, it) }
                requireOne(value, listOf("content", "delta", "text"))
            }
            "tool" -> {
                eventKeys(value, setOf("tool_id", "tool_call_id", "id", "tool_name", "message", "status"))
                listOf("tool_id", "tool_call_id", "id").forEach { string(value, it, nonempty = true) }
                string(value, "tool_name", nullable = true); string(value, "message")
                oneOf(value, "status", setOf("running", "done", "error"))
            }
            "thinking" -> {
                eventKeys(value, setOf("status", "started_at", "elapsed_ms"))
                oneOf(value, "status", setOf("running", "done"), required = true)
                number(value, "started_at"); number(value, "elapsed_ms", nonnegative = true)
            }
            "attachment" -> {
                attachment = if (value.containsKey("attachment")) {
                    eventKeys(value, setOf("attachment")); AgentConversationCodec.attachment(value.getValue("attachment"))
                } else AgentConversationCodec.attachment(withoutEventKeys(value))
            }
            "choice" -> {
                choice = if (value.containsKey("choice")) {
                    eventKeys(value, setOf("choice")); AgentConversationCodec.choice(value.getValue("choice"))
                } else AgentConversationCodec.choice(withoutEventKeys(value))
            }
            "message_update" -> {
                eventKeys(value, setOf("target_message"))
                readMessage(objectValue(value["target_message"] ?: invalid("缺少替换目标")), true)
            }
            "steering" -> {
                eventKeys(value, setOf("status", "message_id", "content", "display_message", "continuation_message_id", "createdAt", "turn"))
                oneOf(value, "status", setOf("queued", "applied"), required = true)
                string(value, "message_id", required = true, nonempty = true)
                string(value, "content"); string(value, "continuation_message_id", nonempty = true)
                number(value, "createdAt")
                historyTurn = value["turn"]?.let(::validateTurnEvent)
                if (value.containsKey("display_message")) steeringMessage = message(value.getValue("display_message"))
                if (value["status"] == JsonPrimitive("applied") &&
                    (steeringMessage?.role != "user" || !value.containsKey("continuation_message_id"))) {
                    invalid("缺少已应用补充消息或续答身份")
                }
            }
            "done" -> {
                eventKeys(value, setOf("message", "content"))
                string(value, "message"); string(value, "content")
            }
            "error" -> {
                eventKeys(value, setOf("message", "error", "message_i18n", "code"))
                listOf("message", "error", "message_i18n", "code").forEach { string(value, it) }
                requireOne(value, listOf("message", "error"))
            }
            "interaction-protected" -> {
                eventKeys(value, setOf("content", "message"))
                string(value, "content"); string(value, "message")
                requireOne(value, listOf("content", "message"))
            }
        }
        if (type == "start" || type == "steering") {
            if (versioned != (historyTurn != null)) invalid("事件与协商版本不符")
            if (type == "steering" && historyTurn != null && (historyTurn.replayed ||
                historyTurn.receipt !is AgentHistoryTurnReceipt.Accepted ||
                (steeringMessage != null && historyTurn.inputMessageId != null &&
                    historyTurn.inputMessageId != steeringMessage.id))) invalid("补充输入回执无效")
        }
        return AgentConversationValidatedEvent(type, attachment, choice, steeringMessage, historyTurn)
    }

    /** 校验 SSE 中的准入回执，只接受与版本历史元数据一致的公开字段。 */
    private fun validateTurnEvent(value: JsonElement): AgentConversationTurnEvent {
        val row = objectValue(value)
        val state = string(row, "display_state", required = true, nonempty = true)!!
        val client = string(row, "client_turn_id", required = true, nonempty = true)!!
        val server = string(row, "server_turn_id", required = true, nonempty = true)!!
        val epoch = string(row, "display_epoch", required = true, nonempty = true)!!
        val revision = string(row, "display_revision", required = true, nonempty = true)!!
        val replayed = boolean(row, "replayed", required = true)!!
        val common = setOf("client_turn_id", "display_state", "server_turn_id", "message_ids",
            "commit_revision", "display_epoch", "display_revision", "replayed", "input_message_id")
        if (!isHistoryUuid(client) || !isHistoryUuid(server) || !isHistoryUuid(epoch) ||
            !isHistoryRevision(revision)) invalid("SSE 输入回执身份无效")
        val inputId = row["input_message_id"]?.let { item ->
            val primitive = item as? JsonPrimitive ?: invalid("SSE 输入消息身份无效")
            if (!primitive.isString || primitive.content.isEmpty()) invalid("SSE 输入消息身份无效")
            primitive.content
        }
        return when (state) {
            "accepted" -> {
                onlyKeys(row, common)
                val ids = array(row, "message_ids", required = true)
                if (ids.isNotEmpty() || row["commit_revision"] != JsonNull) {
                    invalid("SSE 准入回执无效")
                }
                AgentConversationTurnEvent(AgentHistoryTurnReceipt.Accepted(client, server), epoch, revision, replayed, inputId)
            }
            "committed" -> {
                onlyKeys(row, common)
                val ids = array(row, "message_ids", required = true).map { item ->
                    val primitive = item as? JsonPrimitive ?: invalid("SSE 消息身份无效")
                    if (!primitive.isString || primitive.content.isEmpty()) invalid("SSE 消息身份无效")
                    primitive.content
                }
                val committed = string(row, "commit_revision", required = true, nonempty = true)!!
                if (!replayed || ids.isEmpty() || ids.toSet().size != ids.size || !isHistoryRevision(committed) ||
                    compareRevision(committed, revision) > 0 || (inputId != null && inputId !in ids)) {
                    invalid("SSE 提交回执无效")
                }
                AgentConversationTurnEvent(AgentHistoryTurnReceipt.Committed(client, server, ids, committed), epoch, revision, replayed, inputId)
            }
            else -> invalid("SSE 输入回执状态无效")
        }
    }

    /** 事件业务字段与共同信封字段使用同一白名单检查。 */
    private fun eventKeys(row: JsonObject, allowed: Set<String>) = onlyKeys(row, allowed + setOf("type", "assistant_message_id"))

    /** 去除事件信封，用于明确保留的旧版平铺附件及选择事件。 */
    private fun withoutEventKeys(row: JsonObject): JsonObject = JsonObject(row.filterKeys { it != "type" && it != "assistant_message_id" })
}
