package com.moviepilot.feature.agent

import android.content.Context
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.moviepilot.rustbridge.AgentConversationMessage
import com.moviepilot.rustbridge.AgentConversationAttachment
import java.util.Locale
import java.util.UUID

/** 固定点击时的普通消息内容。同一消息被替换后旧操作失效。 */
internal data class AgentReplySource(
    val row: String, val attachment: AgentConversationAttachment? = null, val text: String? = null,
) {
    /** 只接受仍在唯一原行上的附件或普通已完成回复。 */
    fun matches(messages: List<AgentConversationMessage>): Boolean {
        val current = messages.singleOrNull { it.uiId == row } ?: return false
        if (attachment != null) return current.attachments.contains(attachment)
        return text != null && current.spokenReply() == text
    }
}

/** 朗读不接收用户、系统和未完成的消息。受保护结果由控制器独立交付。 */
internal fun AgentConversationMessage.spokenReply(): String? =
    content.trim().takeIf { role == "assistant" && status == "done" && it.isNotEmpty() }

/** 系统保存窗口只接收普通文件名。 */
internal fun agentExportName(raw: String?): String = raw.orEmpty().trim().takeIf { name ->
    name.isNotEmpty() && !name.startsWith('.') && name.toByteArray().size <= 220 &&
        name.none { it == '/' || it.code == 92 || it.isISOControl() }
} ?: "附件"

/** 内存数据源只向播放器交付已校验的字节。 */
private class AgentAudioSource(private val bytes: ByteArray) : MediaDataSource() {
    /** 按播放器给定的范围读取，超出末尾报告 EOF。 */
    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (size == 0) return 0
        if (position < 0 || position >= bytes.size.toLong()) return -1
        val count = minOf(size, bytes.size - position.toInt())
        bytes.copyInto(buffer, offset, position.toInt(), position.toInt() + count)
        return count
    }

    /** 返回完整字节数。 */
    override fun getSize(): Long = bytes.size.toLong()

    /** 内存数据源没有额外句柄。 */
    override fun close() = Unit
}

/** 页面内朗读和播音互斥，初始化、下载和播放回调都绑定原操作。 */
internal class AgentReplyMedia(private val context: Context) {
    var active by mutableStateOf<AgentReplySource?>(null)
        private set
    private var token: String? = null
    private var player: MediaPlayer? = null
    private var speech: TextToSpeech? = null
    private val main = Handler(Looper.getMainLooper())

    /** 再次点击停止，点击另一条则替换并领取唯一编号。 */
    fun begin(source: AgentReplySource): String? {
        val same = active == source
        stop()
        if (same) return null
        active = source
        return UUID.randomUUID().toString().also { token = it }
    }

    /** 迟到的失败不影响新操作。 */
    fun finish(id: String, failure: (() -> Unit)? = null) {
        if (token != id) return
        stop()
        failure?.invoke()
    }

    /** 直接播放已校验的音频，完成准备时再核对一次所属会话。 */
    fun play(id: String, bytes: ByteArray, current: () -> Boolean, failed: () -> Unit) {
        if (id != token) return
        if (!current()) return finish(id)
        runCatching {
            val next = MediaPlayer()
            player = next
            next.setDataSource(AgentAudioSource(bytes))
            next.setOnCompletionListener { finish(id) }
            next.setOnErrorListener { _, _, _ -> finish(id, failed); true }
            next.setOnPreparedListener { prepared ->
                if (token == id && current()) runCatching { prepared.start() }.onFailure { finish(id, failed) }
                else finish(id)
            }
            next.prepareAsync()
        }.onFailure { finish(id, failed) }
    }

    /** 合成服务就绪时只朗读原消息，按系统限制分段排队。 */
    fun speak(source: AgentReplySource, current: () -> Boolean, failed: () -> Unit) {
        val text = source.text ?: return
        val id = begin(source) ?: return
        runCatching {
            speech = TextToSpeech(context.applicationContext) { status ->
                main.post {
                    if (token != id) return@post
                    if (!current()) return@post finish(id)
                    val engine = speech ?: return@post finish(id, failed)
                    if (status != TextToSpeech.SUCCESS || engine.setLanguage(Locale.SIMPLIFIED_CHINESE) < 0) {
                        return@post finish(id, failed)
                    }
                    val chunks = text.chunked(TextToSpeech.getMaxSpeechInputLength())
                    engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                        /** 点击时已发布状态。 */
                        override fun onStart(utteranceId: String?) = Unit
                        /** 最后一段才结束整条朗读。 */
                        override fun onDone(utteranceId: String?) {
                            if (utteranceId == id) main.post { finish(id) }
                        }
                        /** 任意分段失败时停止本次播音。 */
                        @Deprecated("兼容系统语音旧回调")
                        override fun onError(utteranceId: String?) { main.post { finish(id, failed) } }
                    })
                    chunks.forEachIndexed { index, line ->
                        val part = if (index == chunks.lastIndex) id else "$id-$index"
                        if (engine.speak(line, TextToSpeech.QUEUE_ADD, null, part) == TextToSpeech.ERROR) {
                            return@post finish(id, failed)
                        }
                    }
                }
            }
        }.onFailure { finish(id, failed) }
    }

    /** 离页、后台、录音、切换会话及新动作释放旧资源。 */
    fun stop() {
        token = null
        active = null
        player?.release()
        player = null
        speech?.stop()
        speech?.shutdown()
        speech = null
    }
}
