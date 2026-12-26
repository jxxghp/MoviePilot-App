package com.moviepilot.media

import android.content.res.Configuration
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

/** 播放器控制栏在 TV 遥控焦点下显示高对比双层描边。 */
internal fun Modifier.remoteFocusHighlight(shape: Shape = RoundedCornerShape(12.dp)): Modifier = composed {
    if (!rememberIsTelevision()) return@composed this
    var focused by remember { mutableStateOf(false) }
    onFocusChanged { focused = it.isFocused || it.hasFocus }.then(
        if (focused) {
            Modifier
                .border(3.5.dp, Color.Black.copy(alpha = 0.72f), shape)
                .border(2.dp, Color.White, shape)
        } else {
            Modifier
        }
    )
}
