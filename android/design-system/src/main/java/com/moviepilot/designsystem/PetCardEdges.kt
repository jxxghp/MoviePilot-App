package com.moviepilot.designsystem

import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalView
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** 页面内容提供自身的导航键，舞台提供当前前台页面的导航键。 */
val LocalPetPageKey = compositionLocalOf { "" }

/** 仅在主线程读写。使用窗口令牌和页面键隔离后台页面，按帧合并布局变化。 */
object PetCardEdges {
    private val revision = MutableStateFlow(0L)
    val changes = revision.asStateFlow()
    /** 保活页面保留上次布局，切回时无需等待重新定位。 */
    internal data class Edge(
        val window: Any,
        val page: String,
        val x: Float,
        val y: Float,
        val width: Float,
        val height: Float,
    )
    private val edges = mutableMapOf<Long, Edge>()
    internal var nextId = 0L

    internal fun update(id: Long, edge: Edge?) {
        if (edges[id] == edge) return
        if (edge == null) edges.remove(id) else edges[id] = edge
        revision.value++
    }

    /** 导出当前窗口前台页面的可见卡片矩形，供舞台采样和定位上沿。 */
    fun snapshot(window: Any?, pageKey: String, origin: IntArray, density: Float) = edges.mapNotNull { (id, item) ->
        val (token, page, x, y, width, height) = item
        if (token != window || page != pageKey) return@mapNotNull null
        listOf<Number>(id, (x - origin[0]) / density, (y - origin[1]) / density, width / density, height / density)
    }
}

/** 裁剪后的水平范围可站立，上沿已被滚动容器裁掉时不生成虚假平台。 */
fun Modifier.petCardEdge(): Modifier = composed {
    val view = LocalView.current
    val page = LocalPetPageKey.current
    val id = remember { ++PetCardEdges.nextId }
    DisposableEffect(id) { onDispose { PetCardEdges.update(id, null) } }
    onGloballyPositioned { coordinates ->
        val rect = coordinates.boundsInWindow()
        val token = view.windowToken
        val visible = !rect.isEmpty && rect.top <= coordinates.positionInWindow().y + 1f
        val edge = if (visible && token != null) {
            PetCardEdges.Edge(token, page, rect.left, rect.top, rect.width, rect.height)
        } else null
        PetCardEdges.update(id, edge)
    }
}
