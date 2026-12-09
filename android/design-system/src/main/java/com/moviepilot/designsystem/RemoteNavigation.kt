package com.moviepilot.designsystem

import android.content.res.Configuration
import androidx.compose.foundation.IndicationNodeFactory
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.interaction.FocusInteraction
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.node.DelegatingNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** 只按设备 UI 模式识别电视，避免将横屏手机或平板误判为 TV。 */
fun isTelevisionUiMode(uiMode: Int): Boolean =
    uiMode and Configuration.UI_MODE_TYPE_MASK == Configuration.UI_MODE_TYPE_TELEVISION

/** 随配置变化读取 TV 模式，不改变触屏设备的布局与输入策略。 */
@Composable
fun rememberIsTelevision(): Boolean = isTelevisionUiMode(LocalConfiguration.current.uiMode)

/** 给现有焦点节点增加双层高对比描边；必须放在 clickable、Surface 或输入框之前，不新增焦点停靠点。 */
fun Modifier.remoteFocusHighlight(shape: Shape = RoundedCornerShape(12.dp)): Modifier = composed {
    val enabled = rememberIsTelevision() || LocalInputModeManager.current.inputMode == InputMode.Keyboard
    var focused by remember { mutableStateOf(false) }
    onFocusChanged { focused = it.isFocused }
        .drawWithContent {
            drawContent()
            if (enabled && focused) {
                val outline = shape.createOutline(size, layoutDirection, this)
                drawOutline(outline, Color.Black, style = Stroke(6.dp.toPx()))
                drawOutline(outline, Color.White, style = Stroke(3.dp.toPx()))
            }
        }
}

/**
 * 让非可聚焦的输入容器跟随内部可聚焦输入框的遥控焦点状态。
 * 高亮范围由调用它的完整输入区域决定，避免只覆盖 BasicTextField 的文字行。
 */
@Composable
fun rememberRemoteInputFocusState(): MutableState<Boolean> =
    remember { mutableStateOf(false) }

/** 绑定内部输入框的焦点状态，供外层容器绘制完整高亮。 */
fun Modifier.remoteInputFocusTracker(
    focusState: MutableState<Boolean>,
): Modifier = composed {
    onFocusChanged { focusState.value = it.isFocused }
}

/** 按完整输入区域绘制高亮；需配合 [remoteInputFocusTracker] 使用。 */
fun Modifier.remoteInputFocusHighlight(
    focusState: MutableState<Boolean>,
    shape: Shape = RoundedCornerShape(12.dp),
): Modifier = composed {
    val enabled = rememberIsTelevision() || LocalInputModeManager.current.inputMode == InputMode.Keyboard
    this.then(
        drawWithContent {
            drawContent()
            if (enabled && focusState.value) {
                val outline = shape.createOutline(size, layoutDirection, this)
                drawOutline(outline, Color.Black, style = Stroke(6.dp.toPx()))
                drawOutline(outline, Color.White, style = Stroke(3.dp.toPx()))
            }
        },
    )
}

/** TV 表单/新页面放置后请求首个可聚焦子项；手机端不附加焦点组或请求逻辑，保持原输入行为。 */
@OptIn(ExperimentalComposeUiApi::class)
fun Modifier.remoteInitialFocus(vararg keys: Any?): Modifier = composed {
    val television = rememberIsTelevision()
    val requester = remember { FocusRequester() }
    LaunchedEffect(television, *keys) {
        if (television) {
            withFrameNanos { }
            requester.requestFocus()
        }
    }
    if (television) {
        focusRequester(requester).focusRestorer().focusGroup()
    } else {
        this
    }
}

/** 将已访问的 TV 页面划为可恢复焦点组；未激活页面不请求焦点，播放或弹层关闭后再回到本页。 */
@OptIn(ExperimentalComposeUiApi::class)
fun Modifier.remotePageFocus(active: Boolean): Modifier = composed {
    val television = rememberIsTelevision()
    val requester = remember { FocusRequester() }
    LaunchedEffect(television, active) {
        if (television && active) {
            withFrameNanos { }
            requester.requestFocus()
        }
    }
    if (television) {
        focusRequester(requester).focusRestorer().focusGroup()
    } else {
        this
    }
}

/** 包装主题原有 Ripple，让普通 clickable 自动获得遥控焦点边框，按压效果仍由 Material 处理。 */
@Composable
internal fun rememberRemoteFocusIndication(): androidx.compose.foundation.Indication {
    val base = LocalIndication.current
    val enabled = rememberIsTelevision() || LocalInputModeManager.current.inputMode == InputMode.Keyboard
    return remember(base, enabled) {
        if (enabled && base is IndicationNodeFactory) RemoteFocusIndication(base) else base
    }
}

private data class RemoteFocusIndication(val base: IndicationNodeFactory) : IndicationNodeFactory {
    override fun create(interactionSource: InteractionSource) = RemoteFocusNode(base, interactionSource)
}

private class RemoteFocusNode(
    base: IndicationNodeFactory,
    private val interactionSource: InteractionSource,
) : DelegatingNode(), DrawModifierNode {
    private val focuses = mutableSetOf<FocusInteraction.Focus>()
    private var collectJob: Job? = null

    init {
        delegate(base.create(interactionSource))
    }

    override fun onAttach() {
        collectJob = coroutineScope.launch {
            interactionSource.interactions.collect { interaction ->
                when (interaction) {
                    is FocusInteraction.Focus -> focuses.add(interaction)
                    is FocusInteraction.Unfocus -> focuses.remove(interaction.focus)
                }
                invalidateDraw()
            }
        }
    }

    override fun onDetach() {
        collectJob?.cancel()
        collectJob = null
        focuses.clear()
    }

    override fun ContentDrawScope.draw() {
        drawContent()
        if (focuses.isNotEmpty()) {
            val inset = 3.dp.toPx()
            val frame = Size((size.width - inset * 2).coerceAtLeast(0f), (size.height - inset * 2).coerceAtLeast(0f))
            val radius = CornerRadius(12.dp.toPx())
            drawRoundRect(Color.Black, Offset(inset, inset), frame, radius, style = Stroke(6.dp.toPx()))
            drawRoundRect(Color.White, Offset(inset, inset), frame, radius, style = Stroke(3.dp.toPx()))
        }
    }
}
