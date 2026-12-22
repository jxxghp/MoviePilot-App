package com.moviepilot.designsystem

import android.content.Context
import androidx.compose.runtime.Stable

/**
 * Android 手机系统通知栏推送偏好存储：
 * 控制是否将 MoviePilot 系统通知（订阅、入库、下载、站点等）与插件通知（`post_message`）同步投递至系统状态栏。
 */
@Stable
class SystemNotificationPreferencesStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private val enabled = SharedBooleanPreference.get(prefs, KEY_ENABLED, true)
    private val includePlugin = SharedBooleanPreference.get(prefs, KEY_INCLUDE_PLUGIN, true)
    private val includeSystem = SharedBooleanPreference.get(prefs, KEY_INCLUDE_SYSTEM, true)
    private val prompted = SharedBooleanPreference.get(prefs, KEY_PROMPTED_PERMISSION, false)

    val systemBarNotificationsEnabled: Boolean
        get() = enabled.value

    val includePluginNotifications: Boolean
        get() = includePlugin.value

    val includeSystemNotifications: Boolean
        get() = includeSystem.value

    val hasPromptedPermission: Boolean
        get() = prompted.value

    /** 更新通知总开关，同步所有页面和服务的观察状态。 */
    fun updateEnabled(enabled: Boolean) {
        this.enabled.update(enabled)
    }

    /** 更新是否包含插件通知。 */
    fun updateIncludePlugin(enabled: Boolean) {
        includePlugin.update(enabled)
    }

    /** 更新是否包含系统通知。 */
    fun updateIncludeSystem(enabled: Boolean) {
        includeSystem.update(enabled)
    }

    /** 记录权限提示，避免页面切换后重复请求。 */
    fun markPermissionPrompted() {
        if (!hasPromptedPermission) prompted.update(true)
    }

    companion object {
        const val PREFS_NAME = "mp_system_notification_prefs_v1"
        private const val KEY_ENABLED = "enabled"
        private const val KEY_INCLUDE_PLUGIN = "include_plugin"
        private const val KEY_INCLUDE_SYSTEM = "include_system"
        private const val KEY_PROMPTED_PERMISSION = "prompted_permission"
    }
}
