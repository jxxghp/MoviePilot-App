package com.moviepilot.designsystem

import android.content.Context
import androidx.compose.runtime.Stable

/**
 * 锁屏 / 退后台消息保活偏好存储：
 * 控制是否以 dataSync 前台服务在 App 退后台或锁屏期间持续执行 30s 增量通知轮询，
 * 降低系统回收后台进程对锁屏消息同步的影响，仍受 Doze、厂商策略和前台服务配额限制。
 *
 * 默认关闭：仅主动开启的用户承担常驻通知与少量额外耗电。
 */
@Stable
class AndroidKeepAlivePreferencesStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private val enabled = SharedBooleanPreference.get(prefs, KEY_ENABLED, false)

    val backgroundKeepAliveEnabled: Boolean
        get() = enabled.value

    /** 更新锁屏保活开关，并立即通知同进程其他观察者。 */
    fun updateEnabled(enabled: Boolean) {
        this.enabled.update(enabled)
    }

    companion object {
        const val PREFS_NAME = "mp_android_keepalive_prefs_v1"
        private const val KEY_ENABLED = "background_keepalive_enabled"
    }
}
