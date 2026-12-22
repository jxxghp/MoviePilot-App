package com.moviepilot.rustbridge

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** 直接执行共享历史序列，每步均通过生产 codec 和归约器，网络写入次数另由 HTTP 组合测试断言。 */
@RunWith(Parameterized::class)
class AgentHistoryRecoveryTest(private val name: String, private val sequence: JsonObject) {
    /** 以共享输入初始化服务端历史，利用真实请求登记构造未确认本地轮次。 */
    @Test fun restoreGoldenHistory() {
        val initial = sequence.getValue("initial").jsonObject
        val legacy = sequence.getValue("actions").jsonArray.first().jsonObject.text("kind") == "legacy_history"
        val rows = initial.getValue("messages").jsonArray.map { it.jsonObject }
        val pending = initial.getValue("pending_turns").jsonArray.map { it.jsonObject }
        val owner = pending.flatMap { turn -> turn.strings("message_ui_ids").map { it to turn.text("client_turn_id") } }.toMap()
        val saved = rows.filterNot { it.text("ui_id") in owner }.map { it.row() }
        val adapter = AgentConversationAdapter(initial.text("scope_id"), initial.text("session_id"), saved)
        if (!legacy) {
            val meta = AgentConversationHistoryMetadata(2, initial.text("display_epoch"), initial.text("display_revision"), emptyList())
            assertTrue(adapter.acceptPreparation(AgentConversationHistory(adapter.sessionId, saved.toMutableList(), false, historyMetadata = meta)))
        }
        for (turn in pending) {
            val id = turn.text("client_turn_id")
            val ids = turn.strings("message_ui_ids")
            val local = rows.filter { it.text("ui_id") in ids }.map { it.row().apply { localTurnId = id } }
            adapter.resumePending(adapter.pendingRows() + local)
            val context = adapter.registerRequest(id, ids.last(), ids.first())
            if (!legacy) adapter.bindVersionedTurn(context, id)
            adapter.failRequest("断流", context)
        }
        // 同一会话从暂存恢复时，服务端行和未确认行分别由其唯一来源提供。
        adapter.messages.addAll(0, saved.filter { row -> adapter.messages.none { it.id == row.id } })
        for (element in sequence.getValue("actions").jsonArray) {
            val step = element.jsonObject
            val expected = step.getValue("expected").jsonObject
            val query = if (legacy) null else step.strings("requested_client_turn_ids")
            if (!legacy && adapter.hasPendingTurns) assertEquals(name, query, adapter.nextHistoryQuery())
            val history = AgentConversationCodec.history(step.getValue("value"), query)
            val result = adapter.restoreHistory(history, adapter.beginHistoryRead())
            val outstanding = if (legacy) adapter.pendingRows().mapNotNull { it.localTurnId }.distinct() else adapter.nextHistoryQuery()
            val outcome = when {
                result.kind == "ignored" -> "ignored_stale"
                result.kind == "recoveryRequired" -> "conflict"
                outstanding.isEmpty() -> "applied"
                legacy -> "legacy_unconfirmed"
                else -> "unconfirmed"
            }
            assertEquals(name, expected.text("outcome"), outcome)
            assertEquals(name, expected.text("feedback_code"), result.historyFeedback ?: "none")
            assertEquals(name, expected.strings("pending_client_turn_ids"), outstanding)
            assertEquals(name, expected.text("display_revision"), adapter.historyRevision ?: initial.text("display_revision"))
            assertEquals(name, expected.text("display_epoch"), adapter.historyEpoch ?: initial.text("display_epoch"))
            val after = expected.getValue("messages").jsonArray.map { it.jsonObject.row() }
            assertEquals(name, after.map { it.uiId }, adapter.messages.map { it.uiId })
            assertEquals(name, AgentConversationCodec.encodeMessages(after), AgentConversationCodec.encodeMessages(adapter.messages))
        }
    }

    /** 保留期望的稳定 UI 身份和服务端消息的全部公开字段。 */
    private fun JsonObject.row() = AgentConversationCodec.message(getValue("message")).also { it.uiId = text("ui_id") }

    /** 读取共享序列的必填字符串。 */
    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content

    /** 按合同顺序读取输入及界面身份。 */
    private fun JsonObject.strings(key: String) = getValue(key).jsonArray.map { it.jsonPrimitive.content }

    /** 从单向同步的资源加载全部共享序列。 */
    companion object {
        /** 为每个场景生成独立的 JUnit 结果。 */
        @JvmStatic @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any>> {
            val input = AgentHistoryRecoveryTest::class.java.classLoader!!.getResourceAsStream("contracts/agent-conversation-v2.json")!!
            val sequences = input.bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject.getValue("sequences").jsonArray }
            check(sequences.size >= 12)
            return sequences.map { arrayOf(it.jsonObject.getValue("id").jsonPrimitive.content, it.jsonObject) }
        }
    }
}
