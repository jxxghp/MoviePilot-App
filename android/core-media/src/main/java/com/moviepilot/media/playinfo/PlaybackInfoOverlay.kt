package com.moviepilot.media.playinfo

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp

/** 面板内只留关闭按钮一个焦点，方向键交给面板自己吞掉，避免遥控把焦点跑到下层播放控件。 */
private val FOCUS_TRAP_KEYS = setOf(
    Key.DirectionUp,
    Key.DirectionDown,
    Key.DirectionLeft,
    Key.DirectionRight,
    Key.Tab,
)

/**
 * 播放信息浮层：居中卡片、点遮罩 / 返回键 / 右上角 ✕ 关闭。
 *
 * 卡片宽度默认占画面 62%，内容区复用 [PlaybackInfoContent]；竖屏由调用方传入更宽的占比。
 */
@Composable
fun PlaybackInfoOverlay(
    visible: Boolean,
    snapshot: PlaybackInfoSnapshot,
    accent: Color = Color(0xFF64B5F6),
    widthFraction: Float = 0.62f,
    heightFraction: Float = 0.84f,
    backgroundColor: Color = Color(0xF515161A),
    badgeStyle: PlaybackBadgeStyle = PlaybackBadgeStyle.IMAGE,
    highlightValues: Boolean = false,
    highlightMs: Int = 1000,
    autoHideSeconds: Int = 0,
    contentScale: Float = 1f,
    landscape: Boolean = false,
    showCloseButton: Boolean = true,
    onDismiss: () -> Unit,
) {
    if (!visible) return
    BackHandler(onBack = onDismiss)

    val focusRequester = remember { FocusRequester() }
    val scrimInteraction = remember { MutableInteractionSource() }
    val cardInteraction = remember { MutableInteractionSource() }
    LaunchedEffect(Unit) { runCatching { focusRequester.requestFocus() } }
    LaunchedEffect(autoHideSeconds) {
        if (autoHideSeconds > 0) {
            kotlinx.coroutines.delay(autoHideSeconds * 1000L)
            onDismiss()
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = 0.55f))
            .then(
                if (showCloseButton) {
                    Modifier.clickable(
                        interactionSource = scrimInteraction,
                        indication = null,
                        onClick = onDismiss,
                    )
                } else {
                    Modifier
                },
            ),
        contentAlignment = Alignment.Center,
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth(widthFraction)
                .fillMaxHeight(heightFraction)
                .then(if (!showCloseButton) Modifier.focusRequester(focusRequester).focusable() else Modifier)
                .onPreviewKeyEvent { event ->
                    when {
                        !showCloseButton && (event.key == Key.Back || event.key == Key.Escape) -> {
                            if (event.type == KeyEventType.KeyUp) onDismiss()
                            true
                        }
                        event.type == KeyEventType.KeyDown && event.key in FOCUS_TRAP_KEYS -> true
                        else -> false
                    }
                }
                .then(
                    if (showCloseButton) {
                        Modifier.clickable(
                            interactionSource = cardInteraction,
                            indication = null,
                            onClick = {},
                        )
                    } else {
                        Modifier
                    },
                ),
            shape = RoundedCornerShape(22.dp),
            color = backgroundColor,
            border = BorderStroke(1.dp, Color.White.copy(alpha = 0.10f)),
        ) {
            Box(modifier = Modifier.fillMaxSize()) {
                val density = LocalDensity.current
                CompositionLocalProvider(
                    LocalDensity provides Density(
                        density = density.density * contentScale,
                        fontScale = density.fontScale,
                    ),
                ) {
                    PlaybackInfoContent(
                        snapshot = snapshot,
                        accent = accent,
                        badgeStyle = badgeStyle,
                        highlightValues = highlightValues,
                        highlightMs = highlightMs,
                        landscape = landscape,
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(start = 18.dp, end = 18.dp, top = 14.dp, bottom = 12.dp),
                    )
                }
                if (showCloseButton) {
                    var closeFocused by remember { mutableStateOf(false) }
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(8.dp)
                            .size(34.dp)
                            .clip(CircleShape)
                            .background(if (closeFocused) Color.White.copy(alpha = 0.24f) else Color.White.copy(alpha = 0.08f))
                            .border(2.dp, if (closeFocused) Color.White else Color.Transparent, CircleShape)
                            .onFocusChanged { closeFocused = it.isFocused || it.hasFocus }
                            .focusRequester(focusRequester)
                            .focusable(),
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Close,
                            contentDescription = "关闭播放信息",
                            tint = Color.White.copy(alpha = if (closeFocused) 1f else 0.86f),
                            modifier = Modifier.size(16.dp),
                        )
                    }
                }
            }
        }
    }
}
