package com.moviepilot.media

import android.content.res.Configuration
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp

/** 允许独立 Android TV 模块显式开启播放器遥控器模式（兼容电视盒子与大屏模拟器）。 */
val LocalForceTvPlayback = compositionLocalOf { false }

/** 忽略夜间位，仅判断当前配置是否属于 Android TV UI 模式。 */
internal fun isTelevisionUiMode(uiMode: Int): Boolean =
    (uiMode and Configuration.UI_MODE_TYPE_MASK) == Configuration.UI_MODE_TYPE_TELEVISION

/** 供播放器在 Android TV 模式下启用遥控器按键与焦点提示。 */
@Composable
internal fun rememberIsTelevision(): Boolean =
    LocalForceTvPlayback.current || isTelevisionUiMode(LocalConfiguration.current.uiMode)

/** 读取系统动画缩放比例，遵循辅助功能「移除动画 / 减弱动态效果」偏好。 */
@Composable
internal fun rememberReduceMotion(): Boolean {
    val context = LocalContext.current
    return remember(context) {
        runCatching {
            Settings.Global.getFloat(
                context.contentResolver,
                Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            ) == 0f
        }.getOrDefault(false)
    }
}

/** 播放器控制栏与抽屉项在 TV 遥控焦点下显示高对比亮环与轻盈泛光底色，在明暗画面中都清晰可辨。 */
internal fun Modifier.remoteFocusHighlight(
    shape: Shape = RoundedCornerShape(12.dp),
    fillOnFocus: Boolean = true,
): Modifier = composed {
    if (!rememberIsTelevision()) return@composed this
    var focused by remember { mutableStateOf(false) }
    onFocusChanged { focused = it.isFocused || it.hasFocus }
        .background(
            if (focused && fillOnFocus) Color.White.copy(alpha = 0.16f) else Color.Transparent,
            shape,
        )
        // Compose 的 border 在 drawContent() 之后绘制：外层 modifier 后画，因此白环必须放在黑底外侧，
        // 才能确保 2.5dp 纯白亮环覆盖在 4dp 暗色衬边之上而非被压暗。
        .border(2.5.dp, if (focused) Color.White else Color.Transparent, shape)
        .border(4.dp, if (focused) Color.Black.copy(alpha = 0.72f) else Color.Transparent, shape)
}
