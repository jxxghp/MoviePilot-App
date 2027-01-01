package com.moviepilot.media.engine

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.view.Surface

/** 仅当前视频会话可申请帧率和音频直通，路由变化后重新核对格式。 */
internal class PlaybackDeviceOutput(context: Context, private val onChange: () -> Unit) {
    private val manager = context.getSystemService(AudioManager::class.java)
    private var registered = false
    private var currentSurface: Surface? = null
    var requestedFps = 0f
        private set
    private val changes = object : AudioDeviceCallback() {
        /** 外设加入时复查系统当前允许的位流格式。 */
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) = onChange()

        /** 拔出接收机时恢复 PCM。 */
        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) = onChange()
    }

    /** 只有开启直通的设备才监听路由。 */
    fun monitor(enabled: Boolean, handler: Handler) {
        if (enabled == registered || manager == null) return
        runCatching {
            if (enabled) manager.registerAudioDeviceCallback(changes, handler)
            else manager.unregisterAudioDeviceCallback(changes)
            registered = enabled
        }
    }

    /** 系统路由和 HDMI 接收设备必须同时声明支持，无法确认时走解码输出。 */
    fun bitstreamFormats(): String = runCatching {
        val encodings = manager?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
            .filter {
                it.type == AudioDeviceInfo.TYPE_HDMI || it.type == AudioDeviceInfo.TYPE_HDMI_ARC ||
                    (Build.VERSION.SDK_INT >= 31 && it.type == AudioDeviceInfo.TYPE_HDMI_EARC)
            }.flatMap { it.encodings.toList() }.toSet()
        val attrs = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build()
        val codecs = mapOf(
            AudioFormat.ENCODING_AC3 to "ac3",
            AudioFormat.ENCODING_E_AC3 to "eac3",
            AudioFormat.ENCODING_DTS to "dts",
            AudioFormat.ENCODING_DTS_HD to "dts-hd",
            AudioFormat.ENCODING_DOLBY_TRUEHD to "truehd",
        )
        codecs.filterKeys { encoding ->
            if (encoding !in encodings) return@filterKeys false
            val highRate = encoding == AudioFormat.ENCODING_DTS_HD || encoding == AudioFormat.ENCODING_DOLBY_TRUEHD
            val format = AudioFormat.Builder().setEncoding(encoding).setSampleRate(48000)
                .setChannelMask(if (highRate) AudioFormat.CHANNEL_OUT_7POINT1_SURROUND else AudioFormat.CHANNEL_OUT_5POINT1)
                .build()
            if (Build.VERSION.SDK_INT >= 33) {
                AudioManager.getDirectPlaybackSupport(format, attrs) and AudioManager.DIRECT_PLAYBACK_BITSTREAM_SUPPORTED != 0
            } else {
                @Suppress("DEPRECATION")
                AudioTrack.isDirectPlaybackSupported(format, attrs)
            }
        }.values.joinToString(",")
    }.getOrDefault("")

    /** 检测当前是否存在支持多声道 PCM（>2 声道）的外接音频设备（HDMI/eARC/USB 功放）；仅电视内置双扬声器时返回 false。 */
    fun hasMultichannelPcmOutput(): Boolean = runCatching {
        manager?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty().any { device ->
            val externalMultichannelType = device.type == AudioDeviceInfo.TYPE_HDMI ||
                device.type == AudioDeviceInfo.TYPE_HDMI_ARC ||
                (Build.VERSION.SDK_INT >= 31 && device.type == AudioDeviceInfo.TYPE_HDMI_EARC) ||
                device.type == AudioDeviceInfo.TYPE_USB_DEVICE
            externalMultichannelType && (
                device.channelCounts.any { it > 2 } ||
                    device.channelMasks.any { mask -> Integer.bitCount(mask) > 2 }
                )
        }
    }.getOrDefault(false)

    /** 将原始帧率作为无缝切换建议，暂停、切换表面和退出时撤销。 */
    fun requestFrameRate(surface: Surface?, fps: Float) {
        if (Build.VERSION.SDK_INT < 30) return
        if (currentSurface !== surface) {
            val previous = currentSurface
            if (requestedFps > 0f && previous?.isValid == true) {
                runCatching { previous.setFrameRate(0f, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT) }
            }
            currentSurface = surface
            requestedFps = 0f
        }
        val target = fps.takeIf { it in 1f..240f } ?: 0f
        if (surface?.isValid != true || target == requestedFps) return
        runCatching {
            surface.setFrameRate(target, if (target > 0f) Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE
                else Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
            requestedFps = target
        }
    }
}
