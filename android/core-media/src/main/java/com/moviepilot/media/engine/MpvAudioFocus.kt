package com.moviepilot.media.engine

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import androidx.core.content.ContextCompat

/** 为视频和后台音乐托管系统音频焦点，独立的插件与语音片段不抢占主会话。 */
internal class MpvAudioFocus(
    private val context: Context,
    private val music: Boolean,
    private val setPaused: (Boolean) -> Unit,
) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private var active: AudioFocusRequest? = null
    private var interrupted = false
    private val receiver = object : BroadcastReceiver() {
        /** 耳机断开后禁止自动切到扬声器，也取消正在等待的来电后续播。 */
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY && active != null) {
                abandon()
                setPaused(true)
            }
        }
    }

    /** 播放前申请焦点，每次使用独立监听器以隔离旧请求的迟到回调。 */
    fun acquire(): Boolean {
        val manager = audio ?: return true
        if (active != null) return !interrupted
        val content = if (music) AudioAttributes.CONTENT_TYPE_MUSIC else AudioAttributes.CONTENT_TYPE_MOVIE
        lateinit var request: AudioFocusRequest
        request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(content).build())
            .setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener { change ->
                if (active === request) handleChange(change)
            }.build()
        if (manager.requestAudioFocus(request) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        active = request
        ContextCompat.registerReceiver(context, receiver, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
            ContextCompat.RECEIVER_NOT_EXPORTED)
        return true
    }

    /** 只恢复临时被打断的播放，永久失焦需用户重新启动。 */
    private fun handleChange(change: Int) {
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                abandon()
                setPaused(true)
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT, AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                interrupted = true
                setPaused(true)
            }
            AudioManager.AUDIOFOCUS_GAIN -> if (interrupted) {
                interrupted = false
                setPaused(false)
            }
        }
    }

    /** 暂停、播完和释放时同步解除两类系统监听。 */
    fun abandon() {
        val request = active ?: return
        active = null
        interrupted = false
        context.unregisterReceiver(receiver)
        audio?.abandonAudioFocusRequest(request)
    }
}
