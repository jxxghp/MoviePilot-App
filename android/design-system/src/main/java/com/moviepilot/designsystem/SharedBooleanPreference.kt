package com.moviepilot.designsystem

import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** 进程内按偏好文件和键共享可观察状态，避免设置页与宿主各自缓存旧值。 */
internal class SharedBooleanPreference private constructor(
    private val preferences: SharedPreferences,
    private val key: String,
    private val defaultValue: Boolean,
) {
    var value by mutableStateOf(preferences.getBoolean(key, defaultValue))
        private set

    // SharedPreferences 弱引用监听器；这里由进程级注册表持有，生命周期与应用偏好相同。
    private val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, changedKey ->
        if (changedKey == null || changedKey == key) {
            value = preferences.getBoolean(key, defaultValue)
        }
    }

    init {
        preferences.registerOnSharedPreferenceChangeListener(listener)
    }

    /** 先更新共享 Compose 状态，再异步落盘；同进程所有调用方立即可见。 */
    fun update(enabled: Boolean) {
        value = enabled
        preferences.edit().putBoolean(key, enabled).apply()
    }

    companion object {
        private val states = mutableMapOf<SharedPreferences, MutableMap<String, SharedBooleanPreference>>()

        /** 相同偏好键仅创建一个状态和监听器，不持有 Activity 或页面引用。 */
        @Synchronized
        fun get(preferences: SharedPreferences, key: String, defaultValue: Boolean): SharedBooleanPreference =
            states.getOrPut(preferences) { mutableMapOf() }
                .getOrPut(key) { SharedBooleanPreference(preferences, key, defaultValue) }
    }
}
