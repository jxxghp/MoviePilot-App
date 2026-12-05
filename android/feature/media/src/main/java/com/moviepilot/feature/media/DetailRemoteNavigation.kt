package com.moviepilot.feature.media

import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.onGloballyPositioned
import com.moviepilot.designsystem.rememberIsTelevision
import com.moviepilot.designsystem.remoteFocusHighlight
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** 为摄影式详情页连接覆盖顶栏与列表内操作区，不改变手机的焦点或按键。 */
@Composable
internal fun rememberDetailRemoteNavigation(
    screenKey: String,
    listState: LazyListState,
    active: Boolean,
    blocked: Boolean,
    ready: Boolean,
): DetailRemoteNavigation {
    val television = rememberIsTelevision()
    val available = rememberUpdatedState(active && !blocked)
    val initialReady = rememberUpdatedState(ready)
    val initial = rememberSaveable(
        screenKey,
        stateSaver = listSaver<DetailInitialFocusState, Boolean>(
            save = { listOf(it.pending, it.entered) },
            restore = { DetailInitialFocusState(it[0], it[1]) },
        ),
    ) { mutableStateOf(DetailInitialFocusState()) }
    val scope = rememberCoroutineScope()
    val navigation = remember(screenKey, television, listState, scope) {
        DetailRemoteNavigation(television, listState, available, initialReady, initial, scope)
    }
    LaunchedEffect(navigation, active, blocked) {
        if ((!active && initial.value.entered) || blocked) navigation.finishInitialFocus()
    }
    LaunchedEffect(navigation, ready, active, blocked, navigation.hasPageFocus, initial.value.pending) {
        if (television && initial.value.shouldFocus(active, blocked, ready, navigation.hasPageFocus)) {
            navigation.focusActions(automatic = true)
        }
    }
    return navigation
}

/** 同一详情实例的焦点连接；请求前先确保懒列表操作项已布局，避免未挂载 requester。 */
@Stable
@OptIn(ExperimentalComposeUiApi::class)
internal class DetailRemoteNavigation(
    private val television: Boolean,
    private val listState: LazyListState,
    private val available: State<Boolean>,
    private val initialReady: State<Boolean>,
    private val initial: androidx.compose.runtime.MutableState<DetailInitialFocusState>,
    private val scope: CoroutineScope,
) {
    private val back = FocusRequester()
    private val actions = FocusRequester()
    private val primary = FocusRequester()
    private var actionsPlaced by mutableStateOf(false)
    private var primaryPlaced by mutableStateOf(false)
    private var navigationJob: Job? = null
    var hasPageFocus by mutableStateOf(false)
        private set

    /** 一次性自动选择结束后，刷新、播放返回及页面重建均不再抢焦点。 */
    fun finishInitialFocus() { initial.value = initial.value.finish() }

    /** 附在详情根组：观察真实子焦点，并在用户按键时取消迟到的自动选择。 */
    fun pageModifier(): Modifier = if (!television) Modifier else Modifier
        .onPreviewKeyEvent {
            if (it.type == KeyEventType.KeyDown) {
                finishInitialFocus()
                if (it.nativeKeyEvent.repeatCount == 0) navigationJob?.cancel()
            }
            false
        }
        .onFocusChanged {
            hasPageFocus = it.hasFocus
            initial.value = initial.value.onPageFocus(it.hasFocus)
        }
        .focusRestorer()
        .focusGroup()

    /** 返回按钮同时作为操作区向上离开的目标。 */
    fun backModifier(): Modifier = if (!television) Modifier else
        toolbarModifier().focusRequester(back)

    /** 仅拦截顶栏向下，不截获正文、弹层、确认键或手机输入。 */
    fun toolbarModifier(): Modifier = if (!television) Modifier else Modifier
        .remoteFocusHighlight(CircleShape)
        .onPreviewKeyEvent { event ->
            if (event.key != Key.DirectionDown) return@onPreviewKeyEvent false
            if (event.type == KeyEventType.KeyDown && event.nativeKeyEvent.repeatCount == 0 &&
                available.value && navigationJob?.isActive != true
            ) {
                finishInitialFocus()
                navigationJob = scope.launch { focusActions(automatic = false) }
            }
            true
        }

    /** 附在列表第 1 项的动作 Column，记住上次获得焦点的子按钮。 */
    fun actionsModifier(): Modifier = if (!television) Modifier else Modifier.composed {
        DisposableEffect(this@DetailRemoteNavigation) {
            onDispose { actionsPlaced = false }
        }
        Modifier
            .onGloballyPositioned { actionsPlaced = it.isAttached }
            .onFocusChanged { if (it.hasFocus) finishInitialFocus() }
            .focusRequester(actions)
            .focusRestorer()
            .focusGroup()
    }

    /** 只给动作首行按钮定义向上目标，避免影响更下方的选轨与分集导航。 */
    fun actionButtonModifier(): Modifier = if (!television) Modifier else Modifier
        .focusProperties { up = back }
        .remoteFocusHighlight(CircleShape)

    /** 播放按钮为首选目标；缺失时请求动作组的第一个可用按钮，不添加额外停靠点。 */
    fun primaryModifier(): Modifier = if (!television) Modifier else Modifier.composed {
        DisposableEffect(this@DetailRemoteNavigation) {
            onDispose { primaryPlaced = false }
        }
        Modifier
            .onGloballyPositioned { primaryPlaced = it.isAttached }
            .focusRequester(primary)
            .then(actionButtonModifier())
    }

    /** 先滚到已存在的操作项，再等待实际布局；取消或失活后不得继续请求焦点。 */
    suspend fun focusActions(automatic: Boolean) {
        fun canProceed(): Boolean = television && available.value && hasPageFocus &&
            (!automatic || (initial.value.pending && initialReady.value))
        if (!canProceed()) return
        snapshotFlow { !canProceed() || listState.layoutInfo.totalItemsCount > 1 }.first { it }
        if (!canProceed()) return
        if (listState.layoutInfo.visibleItemsInfo.none { it.index == 1 }) {
            listState.scrollToItem(1)
        }
        snapshotFlow {
            !canProceed() || (actionsPlaced && listState.layoutInfo.visibleItemsInfo.any { it.index == 1 })
        }.first { it }
        // 同一帧会组合动作区及其播放按钮，等布局提交，不使用固定网络延时。
        withFrameNanos { }
        if (!canProceed() || !actionsPlaced) return
        finishInitialFocus()
        if (primaryPlaced) primary.requestFocus() else actions.requestFocus()
    }
}
