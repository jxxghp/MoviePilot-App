package com.moviepilot.designsystem

import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalView
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** 仅在主线程读写。使用窗口令牌隔离对话框和多窗口，按帧合并布局变化。 */
object PetCardEdges {
    private val revision = MutableStateFlow(0L)
    val changes = revision.asStateFlow()
    private val edges = mutableMapOf<Long, Pair<Any, List<Float>>>()
    internal var nextId = 0L

    internal fun update(id: Long, edge: Pair<Any, List<Float>>?) {
        if (edges[id] == edge) return
        if (edge == null) edges.remove(id) else edges[id] = edge
        revision.value++
    }

    fun snapshot(window: Any?, origin: IntArray, density: Float) = edges.mapNotNull { (id, item) ->
        if (item.first != window) return@mapNotNull null
        val (x, y, width) = item.second
        listOf<Number>(id, (x - origin[0]) / density, (y - origin[1]) / density, width / density)
    }
}

/** 裁剪后的水平范围可站立，上沿已被滚动容器裁掉时不生成虚假平台。 */
fun Modifier.petCardEdge(): Modifier = composed {
    val view = LocalView.current
    val id = remember { ++PetCardEdges.nextId }
    DisposableEffect(id) { onDispose { PetCardEdges.update(id, null) } }
    onGloballyPositioned { coordinates ->
        val rect = coordinates.boundsInWindow()
        val token = view.windowToken
        val visible = !rect.isEmpty && rect.top <= coordinates.positionInWindow().y + 1f
        PetCardEdges.update(id, if (visible && token != null) token to listOf(rect.left, rect.top, rect.width) else null)
    }
}
