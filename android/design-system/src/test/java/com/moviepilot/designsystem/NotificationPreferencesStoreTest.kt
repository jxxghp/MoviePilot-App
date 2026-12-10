package com.moviepilot.designsystem

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import java.lang.reflect.Proxy
import org.junit.Assert.*
import org.junit.Test

/** 仅替换 Android 偏好接口；生产 Compose 状态及偏好存储代码原样运行。 */
class NotificationPreferencesStoreTest {
    @Test fun keepAliveDefaultsOffAndUpdatesEveryExistingInstanceImmediately() {
        val context = PreferenceContext.create()
        val root = AndroidKeepAlivePreferencesStore(context)
        val settings = AndroidKeepAlivePreferencesStore(context)
        assertFalse(root.backgroundKeepAliveEnabled)
        settings.updateEnabled(true)
        assertTrue(root.backgroundKeepAliveEnabled)
        assertTrue(AndroidKeepAlivePreferencesStore(context).backgroundKeepAliveEnabled)
        root.updateEnabled(false)
        assertFalse(settings.backgroundKeepAliveEnabled)
    }

    @Test fun notificationMasterAndBothCategoriesShareStateAcrossPages() {
        val context = PreferenceContext.create()
        val root = SystemNotificationPreferencesStore(context)
        val settings = SystemNotificationPreferencesStore(context)
        assertTrue(root.systemBarNotificationsEnabled)
        assertTrue(root.includePluginNotifications)
        assertTrue(root.includeSystemNotifications)
        settings.updateEnabled(false)
        settings.updateIncludePlugin(false)
        settings.updateIncludeSystem(false)
        assertFalse(root.systemBarNotificationsEnabled)
        assertFalse(root.includePluginNotifications)
        assertFalse(root.includeSystemNotifications)
        root.updateEnabled(true)
        assertTrue(settings.systemBarNotificationsEnabled)
    }

    @Test fun permissionPromptIsSharedRatherThanRepeatedPerPage() {
        val context = PreferenceContext.create()
        val root = SystemNotificationPreferencesStore(context)
        val settings = SystemNotificationPreferencesStore(context)
        assertFalse(root.hasPromptedPermission)
        settings.markPermissionPrompted()
        assertTrue(root.hasPromptedPermission)
    }

    @Test fun directPreferenceChangesAndClearNotifyExistingObservers() {
        val prefs = memoryBooleanPreferences()
        val state = SharedBooleanPreference.get(prefs, "enabled", false)
        prefs.edit().putBoolean("enabled", true).apply()
        assertTrue(state.value)
        prefs.edit().clear().apply()
        assertFalse(state.value)
    }

    @Test fun separatePreferenceFilesDoNotShareStateOrDefaults() {
        val first = PreferenceContext.create()
        val second = PreferenceContext.create()
        AndroidKeepAlivePreferencesStore(first).updateEnabled(true)
        assertFalse(AndroidKeepAlivePreferencesStore(second).backgroundKeepAliveEnabled)
        assertTrue(SystemNotificationPreferencesStore(first).systemBarNotificationsEnabled)
        SystemNotificationPreferencesStore(first).updateEnabled(false)
        assertTrue(AndroidKeepAlivePreferencesStore(first).backgroundKeepAliveEnabled)
    }
}

/** 使用独立内存文件，绕过 android.jar 占位构造器，不请求设备系统服务。 */
private class PreferenceContext : ContextWrapper(null) {
    private lateinit var stores: MutableMap<String, SharedPreferences>
    override fun getApplicationContext(): Context = this
    override fun getSharedPreferences(name: String, mode: Int): SharedPreferences =
        stores.getOrPut(name) { memoryBooleanPreferences() }

    companion object {
        fun create(): PreferenceContext {
            val type = Class.forName("sun.misc.Unsafe")
            val field = type.getDeclaredField("theUnsafe").apply { isAccessible = true }
            return (type.getMethod("allocateInstance", Class::class.java)
                .invoke(field.get(null), PreferenceContext::class.java) as PreferenceContext).also {
                it.stores = mutableMapOf()
            }
        }
    }
}

private fun memoryBooleanPreferences(): SharedPreferences {
    val values = mutableMapOf<String, Boolean>()
    val listeners = mutableSetOf<SharedPreferences.OnSharedPreferenceChangeListener>()
    lateinit var prefs: SharedPreferences
    prefs = Proxy.newProxyInstance(SharedPreferences::class.java.classLoader,
        arrayOf(SharedPreferences::class.java)) { proxy, method, args ->
        when (method.name) {
            "hashCode" -> System.identityHashCode(proxy)
            "equals" -> proxy === args!![0]
            "getBoolean" -> values[args!![0]] ?: args[1]
            "registerOnSharedPreferenceChangeListener" -> { listeners += args!![0] as SharedPreferences.OnSharedPreferenceChangeListener; null }
            "unregisterOnSharedPreferenceChangeListener" -> { listeners -= args!![0] as SharedPreferences.OnSharedPreferenceChangeListener; null }
            "edit" -> {
                val changed = mutableMapOf<String, Boolean>()
                var clear = false
                lateinit var editor: SharedPreferences.Editor
                editor = Proxy.newProxyInstance(SharedPreferences.Editor::class.java.classLoader,
                    arrayOf(SharedPreferences.Editor::class.java)) { _, operation, input ->
                    when (operation.name) {
                        "putBoolean" -> { changed[input!![0] as String] = input[1] as Boolean; editor }
                        "clear" -> { clear = true; editor }
                        "apply", "commit" -> {
                            if (clear) values.clear()
                            values.putAll(changed)
                            listeners.forEach { listener ->
                                if (clear) listener.onSharedPreferenceChanged(prefs, null)
                                changed.keys.forEach { listener.onSharedPreferenceChanged(prefs, it) }
                            }
                            if (operation.name == "commit") true else null
                        }
                        else -> editor
                    }
                } as SharedPreferences.Editor
                editor
            }
            else -> null
        }
    } as SharedPreferences
    return prefs
}
