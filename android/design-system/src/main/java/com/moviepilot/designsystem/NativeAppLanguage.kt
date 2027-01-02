package com.moviepilot.designsystem

import android.content.Context
import android.content.SharedPreferences
import android.content.res.Configuration
import android.os.LocaleList
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import java.util.Locale

/** 与服务端和另外两端共用 BCP 47 语言标识，选项显示其本身的名称。 */
enum class NativeAppLanguage(val tag: String, val title: String) {
    SimplifiedChinese("zh-CN", "简体中文"),
    TraditionalChinese("zh-TW", "繁體中文"),
    English("en-US", "English");

    companion object {
        /** 按系统偏好顺序选择支持的语言，中文显式脚本优先于地区。 */
        fun preferredIn(tags: Iterable<String>): NativeAppLanguage {
            for (tag in tags) {
                val locale = Locale.forLanguageTag(tag.replace('_', '-'))
                when (locale.language) {
                    "en" -> return English
                    "zh" -> return when (locale.script) {
                        "Hans" -> SimplifiedChinese
                        "Hant" -> TraditionalChinese
                        else -> if (locale.country in setOf("TW", "HK", "MO")) TraditionalChinese else SimplifiedChinese
                    }
                }
            }
            return SimplifiedChinese
        }

        /** 读取持久化偏好，仅恢复应用已支持的值。 */
        internal fun fromPreference(tag: String?): NativeAppLanguage? = entries.firstOrNull { it.tag == tag }
    }
}

/** 本机语言偏好按规范化实例标识保存，连接页选择只交给下一次显式连接。 */
class NativeLanguagePreferences internal constructor(private val values: SharedPreferences) {
    /** 选择语言无需读取或修改登录凭据。 */
    constructor(context: Context) : this(
        context.applicationContext.getSharedPreferences("mp_language_v1", Context.MODE_PRIVATE),
    )

    private val revision = mutableIntStateOf(0)

    /** 取得实例的显式设置，缺值由调用方使用系统语言。 */
    fun stored(instanceId: String): NativeAppLanguage? {
        revision.intValue
        return NativeAppLanguage.fromPreference(values.getString("instance:$instanceId", null))
    }

    /** 实例未建立时暂存选择，后台或重启后仍可交给下一次连接。 */
    fun pending(): NativeAppLanguage? {
        revision.intValue
        return NativeAppLanguage.fromPreference(values.getString("next", null))
    }

    /** 在连接或设置界面即时应用用户选择。 */
    fun select(language: NativeAppLanguage, instanceId: String?) {
        val editor = values.edit()
        if (instanceId == null) editor.putString("next", language.tag)
        else editor.putString("instance:$instanceId", language.tag)
        editor.apply()
        revision.intValue++
    }

    /** 只有手动选择服务时才把地址页预览绑定到该实例。 */
    fun activate(instanceId: String) {
        val next = pending() ?: return
        values.edit().putString("instance:$instanceId", next.tag).remove("next").apply()
        revision.intValue++
    }

    /** 取消切换实例时丢弃尚未应用的预览选择。 */
    fun cancelPending() {
        if (pending() == null) return
        values.edit().remove("next").apply()
        revision.intValue++
    }

    /** 忘记实例后不再恢复它的语言。 */
    fun forget(instanceId: String) {
        values.edit().remove("instance:$instanceId").apply()
        revision.intValue++
    }
}

/** 当前界面用语，连接页可用单独的预览覆盖活动实例。 */
val LocalNativeAppLanguage = staticCompositionLocalOf<NativeAppLanguage?> { null }

/** 显式选择界面语言的入口，由根页面绑定实例或下一次连接。 */
val LocalNativeAppLanguageSelection = staticCompositionLocalOf<(NativeAppLanguage) -> Unit> { {} }


/** 读取系统配置的首选支持语言并随配置变动更新。 */
@Composable
fun nativeSystemLanguage(): NativeAppLanguage {
    val locales = LocalConfiguration.current.locales
    return remember(locales) { NativeAppLanguage.preferredIn(List(locales.size()) { locales[it].toLanguageTag() }) }
}

/** 使用当前界面语言读取固定词条，供界面和异步操作反馈共用。 */
class MoviePilotStrings internal constructor(private val localized: Context) {
    /** 根据共享文案键查找译文，并用当前位置参数填充动态内容。 */
    fun text(key: String, vararg arguments: Any): String {
        val resource = moviePilotStringResources[key] ?: return key
        return if (arguments.isEmpty()) localized.getString(resource) else localized.getString(resource, *arguments)
    }
}

/** 只给资源查找应用语言覆盖，保持 LocalContext 仍为真实 Activity。 */
@Composable
fun rememberMoviePilotStrings(): MoviePilotStrings {
    val context = LocalContext.current
    val configuration = LocalConfiguration.current
    val language = LocalNativeAppLanguage.current ?: nativeSystemLanguage()
    return remember(context, configuration, language) {
        val override = Configuration()
        override.setLocales(LocaleList(Locale.forLanguageTag(language.tag)))
        MoviePilotStrings(context.createConfigurationContext(override))
    }
}

/** 直接读取当前界面语言的共享词条。 */
@Composable
fun moviePilotText(key: String, vararg arguments: Any): String =
    rememberMoviePilotStrings().text(key, *arguments)

/** 连接、登录和设置共用系统菜单，并显示当前选项勾选。 */
@Composable
fun NativeLanguageMenu(modifier: Modifier = Modifier, anchor: @Composable (open: () -> Unit) -> Unit) {
    val selected = LocalNativeAppLanguage.current ?: nativeSystemLanguage()
    val select = LocalNativeAppLanguageSelection.current
    var expanded by remember { mutableStateOf(false) }
    Box(modifier) {
        anchor { expanded = true }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            NativeAppLanguage.entries.forEach { language ->
                DropdownMenuItem(
                    text = { Text(language.title) },
                    trailingIcon = if (language == selected) {
                        { Icon(Icons.Rounded.Check, contentDescription = null) }
                    } else {
                        null
                    },
                    onClick = {
                        expanded = false
                        select(language)
                    },
                )
            }
        }
    }
}

/** 将当前语言作为设置项右侧的值，沿用无底框图标与右对齐单行值布局。 */
@Composable
fun NativeLanguageSettingsRow() {
    val language = LocalNativeAppLanguage.current ?: nativeSystemLanguage()
    val colors = LocalMoviePilotColors.current
    NativeLanguageMenu(Modifier.fillMaxWidth()) { open ->
        NativeSettingsItemRow(
            icon = Icons.Outlined.Language,
            title = moviePilotText("界面语言"),
            inlineValue = language.title,
            iconTint = colors.textPrimary.copy(alpha = 0.92f),
            iconContainerColor = androidx.compose.ui.graphics.Color.Transparent,
            onClick = open,
        )
    }
}
