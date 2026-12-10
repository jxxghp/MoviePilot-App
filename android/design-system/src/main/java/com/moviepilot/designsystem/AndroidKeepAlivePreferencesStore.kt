package com.moviepilot.designsystem

import android.content.Context
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * 锁屏 / 退后台消息保活偏好存储：
 * 控制是否以 dataSync 前台服务在 App 退后台或锁屏期间持续执行 30s 增量通知轮询，
 * 弥补纯轮询方案在 MIUI 等国产 ROM 回收后台进程后锁屏消息中断的问题。
 *
 * 默认关闭：仅主动开启的用户承担常驻通知与少量额外耗电。
 */
@Stable
class AndroidKeepAlivePreferencesStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    var backgroundKeepAliveEnabled by mutableStateOf(prefs.getBoolean(KEY_ENABLED, false))
        private set

    fun updateEnabled(enabled: Boolean) {
        backgroundKeepAliveEnabled = enabled
        prefs.edit().putBoolean(KEY_ENABLED, enabled).apply()
    }

    companion object {
        const val PREFS_NAME = "mp_android_keepalive_prefs_v1"
        private const val KEY_ENABLED = "background_keepalive_enabled"
    }
}
