package com.moviepilot.media.engine

import android.content.Context
import android.media.AudioManager
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.media.MediaPlaybackRequest
import java.util.concurrent.atomic.AtomicReference

/** 语音和插件各自持有独立的无画面 MPV 实例，不抢占全屏视频或音乐队列。 */
class MpvInlineAudio(context: Context) {
    private val app = context.applicationContext
    private var engine: MpvPlaybackEngine? = null
    private var seeking = false
    private var rendered = false
    val audioSessionId = app.getSystemService(AudioManager::class.java)?.generateAudioSessionId() ?: 0
    val currentPosition: Int get() = engine?.positionMs?.toInt() ?: 0
    val duration: Int get() = engine?.durationMs?.toInt() ?: 0
    val isPlaying: Boolean get() = engine?.isPlaying == true
    var onReady: (MpvInlineAudio) -> Unit = {}
    var onEnd: (MpvInlineAudio) -> Unit = {}
    var onFailure: (MpvInlineAudio, Int) -> Unit = { _, _ -> }
    var onSeek: (MpvInlineAudio) -> Unit = {}
    var onBuffering: (MpvInlineAudio, Boolean) -> Unit = { _, _ -> }
    var onRendering: (MpvInlineAudio) -> Unit = {}

    /** 在暂停状态准备，等所属页面再次核对会话后才允许出声。 */
    fun load(url: String, headers: Map<String, String> = emptyMap(), loop: Boolean = false, volume: Float = 1f) {
        release()
        seeking = false
        rendered = false
        val req = MediaPlaybackRequest(url = url, title = "", isAudio = true, streamHeaders = headers)
        engine = MpvPlaybackEngine(
            app, req, PlaybackPreferencesStore(app), 0, AtomicReference(url to headers),
            onStateSnapshot = { playing, pos, _ ->
                if (playing && pos > 0 && !rendered && !seeking) {
                    rendered = true
                    onRendering(this)
                }
            },
            onPlaybackReady = {
                engine?.setLoopFile(loop)
                setVolume(volume)
                onReady(this)
            },
            onVideoSizeChanged = { _, _ -> }, onTracksUpdated = { _, _ -> },
            onEnded = { onEnd(this) }, onError = { onFailure(this, it) },
            autoPlay = false, audioSessionId = audioSessionId, manageAudioFocus = false,
            onBuffering = { onBuffering(this, it) },
            onSeekComplete = {
                if (seeking) {
                    seeking = false
                    onSeek(this)
                }
            },
        )
    }

    /** 从当前进度开始。 */
    fun start() { engine?.play() }

    /** 暂停该音频实例。 */
    fun pause() { engine?.pause() }

    /** 收到后续重启事件时通知插件跳转完成。 */
    fun seekTo(ms: Int) {
        seeking = true
        rendered = false
        engine?.seekTo(ms.toLong())
    }

    /** 更新本实例的音量。 */
    fun setVolume(volume: Float) { engine?.setVolume(volume) }

    /** 应用插件控制的倍速。 */
    fun setSpeed(speed: Float) { engine?.setSpeed(speed) }

    /** 停止回调并销毁本实例。 */
    fun release() {
        engine?.release()
        engine = null
    }
}
