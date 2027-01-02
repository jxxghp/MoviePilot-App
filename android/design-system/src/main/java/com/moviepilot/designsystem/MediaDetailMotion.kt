package com.moviepilot.designsystem

import android.os.SystemClock
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.launch
import kotlin.math.max
import kotlin.math.min

/**
 * 检测系统是否开启了「移除动画 / 减弱动态效果」（`Settings.Global.ANIMATOR_DURATION_SCALE == 0f`）。
 * 随宿主 `ON_RESUME` 自动同步最新系统无障碍开关，确保切回应用后立即生效。
 */
@Composable
fun rememberReduceMotionEnabled(): Boolean {
    val context = LocalContext.current
    fun readReduced(): Boolean = runCatching {
        Settings.Global.getFloat(
            context.contentResolver,
            Settings.Global.ANIMATOR_DURATION_SCALE,
            1f,
        ) == 0f
    }.getOrDefault(false)
    var reduced by remember(context) { mutableStateOf(readReduced()) }
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, context) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                reduced = readReduced()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    return reduced
}

/**
 * 发现页、媒体详情页与媒体库详情页共用的头图缩放及交互式下滑退场纯计算模型（与 iOS / 鸿蒙曲线一致，便于单测）。
 */
object MediaDetailHeroMotion {
    /** 上滑内容时头图达到的最大跟随放大增量（1.0 -> 1.09，克制顺滑且不过度裁切）。 */
    const val MAX_SCROLL_UP_SCALE_DELTA: Float = 0.09f

    /** 完成放大过渡所需的上滑距离占头图高度的比例。 */
    const val SCROLL_UP_ZOOM_SPAN_RATIO: Float = 0.68f

    /**
     * 计算头图在当前向上滚动距离下的跟随缩放倍率：
     * - `scrollUpPx > 0`（内容向上滚动）时按 ease-out 二次曲线从 `1.0` 平滑放大至 `1.09`；
     * - 静止、下拉或减弱动态效果下固定为 `1.0`。
     */
    fun scrollUpScale(
        scrollUpPx: Float,
        heroHeightPx: Float,
        reduceMotion: Boolean = false,
    ): Float {
        if (reduceMotion || !scrollUpPx.isFinite() || !heroHeightPx.isFinite() ||
            scrollUpPx <= 0f || heroHeightPx <= 1f
        ) {
            return 1f
        }
        val span = max(heroHeightPx * SCROLL_UP_ZOOM_SPAN_RATIO, 1f)
        val progress = (scrollUpPx / span).coerceIn(0f, 1f)
        val easedOut = 1f - (1f - progress) * (1f - progress)
        return 1f + MAX_SCROLL_UP_SCALE_DELTA * easedOut
    }

    /**
     * 判定在详情页顶部向下拖拽或快速下滑后是否触发缩回海报卡片退场：
     * - 顶部快速下滑甩动（`flingVelocityDownPxPerSec >= 1000f` 且已有向下位移，或极速下划 `>= 1650f`）；
     * - 持续向下拖拽超过容器高度阈值（16%，限制在 96..180px 区间）。
     */
    fun shouldDismissVerticalSwipe(
        dragDownPx: Float,
        flingVelocityDownPxPerSec: Float,
        containerHeightPx: Float,
    ): Boolean {
        if (!dragDownPx.isFinite() || !flingVelocityDownPxPerSec.isFinite() || !containerHeightPx.isFinite()) {
            return false
        }
        if (flingVelocityDownPxPerSec >= 1650f && dragDownPx >= 4f) return true
        if (flingVelocityDownPxPerSec >= 1000f && dragDownPx >= 20f) return true
        val distanceThreshold = (containerHeightPx * 0.16f).coerceIn(96f, 180f)
        return dragDownPx >= distanceThreshold
    }
}

/** 卡片在根窗口坐标系中的原始矩形与圆角，用于详情页展开与缩回定位。 */
data class MediaZoomSourceBounds(
    val rect: Rect,
    val cornerRadiusPx: Float,
)

/**
 * 跨模块共享的海报卡片缩放源协调器：
 * - 点击任意海报卡片前先记录其窗口矩形与圆角；
 * - 路由入栈时取出最近一次有效记录并与该路由的 `stateKey` 绑定，返回时精准缩回原卡片。
 */
class MediaZoomTransitionController {
    private var pendingSource: MediaZoomSourceBounds? = null
    private var pendingTimestampMs: Long = 0L
    private val routeSources = LinkedHashMap<String, MediaZoomSourceBounds>()

    /** 记录即将触发跳转的源卡片窗口矩形（有效期 600ms，避免旧点击串台）。 */
    fun capture(rect: Rect, cornerRadiusPx: Float) {
        if (rect.width <= 4f || rect.height <= 4f) return
        pendingSource = MediaZoomSourceBounds(rect = rect, cornerRadiusPx = cornerRadiusPx.coerceAtLeast(0f))
        pendingTimestampMs = SystemClock.uptimeMillis()
    }

    /** 将最近一次捕获的源卡片绑定到指定详情路由键。 */
    fun bindPendingToRoute(routeKey: String): MediaZoomSourceBounds? {
        val candidate = pendingSource
        val ageMs = SystemClock.uptimeMillis() - pendingTimestampMs
        pendingSource = null
        pendingTimestampMs = 0L
        if (candidate == null || ageMs > 600L) return null
        routeSources[routeKey] = candidate
        while (routeSources.size > 24) {
            val oldestKey = routeSources.keys.firstOrNull() ?: break
            routeSources.remove(oldestKey)
        }
        return candidate
    }

    /** 读取已绑定到该详情路由的源卡片坐标。 */
    fun sourceForRoute(routeKey: String): MediaZoomSourceBounds? = routeSources[routeKey]

    /** 路由出栈后清理对应记录。 */
    fun releaseRoute(routeKey: String) {
        routeSources.remove(routeKey)
    }

    /** 切换账号或重置路由栈时清空全部记录。 */
    fun clear() {
        pendingSource = null
        pendingTimestampMs = 0L
        routeSources.clear()
    }
}

/** 全局媒体卡片缩放源协调器（未提供时为 null，自动退回普通跳转）。 */
val LocalMediaZoomController = compositionLocalOf<MediaZoomTransitionController?> { null }

/** 供详情页内返回按钮调用的带缩回动画返回回调（由外层 `MediaZoomDismissContainer` 提供）。 */
val LocalMediaZoomDismissAction = compositionLocalOf<(() -> Unit)?> { null }

/**
 * 为任意海报卡片提供「记录当前窗口矩形」的轻量能力：
 * 将返回回调在 `onClick` 触发跳转前调用一次，即可让对应的媒体/媒体库详情页从该卡片精确放大并缩回。
 */
@Composable
fun rememberMediaZoomSourceTracker(
    cornerRadius: Dp = 14.dp,
): Pair<Modifier, () -> Unit> {
    val controller = LocalMediaZoomController.current
    val density = LocalDensity.current
    val cornerRadiusPx = with(density) { cornerRadius.toPx() }
    val latestRect = remember { mutableStateOf<Rect?>(null) }
    val trackingModifier = remember(controller) {
        if (controller == null) {
            Modifier
        } else {
            Modifier.onGloballyPositioned { coords ->
                val bounds = coords.boundsInRoot()
                if (bounds.width > 4f && bounds.height > 4f) {
                    latestRect.value = bounds
                }
            }
        }
    }
    val captureAction = remember(controller, cornerRadiusPx) {
        {
            val rect = latestRect.value
            if (controller != null && rect != null) {
                controller.capture(rect, cornerRadiusPx)
            }
        }
    }
    return trackingModifier.petCardEdge() to captureAction
}

/**
 * 便捷 Modifier：为自定义点击海报容器自动追踪窗口坐标，并在 `capture` 时写入缩放源。
 */
fun Modifier.trackMediaZoomBounds(
    onBoundsChanged: (Rect) -> Unit,
): Modifier = composed {
    this.onGloballyPositioned { coords ->
        val bounds = coords.boundsInRoot()
        if (bounds.width > 4f && bounds.height > 4f) {
            onBoundsChanged(bounds)
        }
    }
}

/**
 * 媒体/媒体库详情页原生卡片缩放转场与顶部快速下滑缩回容器：
 * - 打开时从源海报卡片位置/尺寸/圆角按弹簧曲线平滑放大至全屏；
 * - 顶部快速下滑或深拉时实时跟手缩小页面并透出底层列表，达标后弹簧缩回原卡片并执行 `onDismiss`；
 * - 系统返回手势与页内返回按钮同样触发平滑缩回原卡片动画；
 * - 电视遥控器模式或无源卡片坐标时自动退回直出，不阻塞遥控焦点与导航。
 */
@Composable
fun MediaZoomDismissContainer(
    sourceBounds: MediaZoomSourceBounds?,
    enabled: Boolean,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable (requestDismiss: () -> Unit) -> Unit,
) {
    val reduceMotion = rememberReduceMotionEnabled()
    val shouldAnimate = enabled && !reduceMotion && sourceBounds != null
    val scope = rememberCoroutineScope()
    val expandProgress = remember(sourceBounds, shouldAnimate) {
        Animatable(if (shouldAnimate) 0f else 1f)
    }
    var dragDownPx by remember { mutableFloatStateOf(0f) }
    var dragOffsetX by remember { mutableFloatStateOf(0f) }
    var isDismissing by remember { mutableStateOf(false) }

    LaunchedEffect(sourceBounds, shouldAnimate) {
        if (shouldAnimate) {
            expandProgress.snapTo(0f)
            expandProgress.animateTo(
                targetValue = 1f,
                animationSpec = spring(
                    dampingRatio = 0.86f,
                    stiffness = 430f,
                ),
            )
        } else {
            expandProgress.snapTo(1f)
        }
    }

    fun triggerAnimatedDismiss() {
        if (isDismissing) return
        if (!shouldAnimate) {
            isDismissing = true
            onDismiss()
            return
        }
        isDismissing = true
        scope.launch {
            expandProgress.animateTo(
                targetValue = 0f,
                animationSpec = spring(
                    dampingRatio = 0.90f,
                    stiffness = 520f,
                ),
            )
            onDismiss()
        }
    }

    BackHandler(enabled = shouldAnimate && !isDismissing) {
        triggerAnimatedDismiss()
    }

    var containerOffsetInRoot by remember { mutableStateOf(Offset.Zero) }

    BoxWithConstraints(
        modifier = modifier
            .fillMaxSize()
            .onGloballyPositioned { coords ->
                containerOffsetInRoot = coords.boundsInRoot().topLeft
            },
    ) {
        val containerWidthPx = constraints.maxWidth.toFloat().coerceAtLeast(1f)
        val containerHeightPx = constraints.maxHeight.toFloat().coerceAtLeast(1f)
        val density = LocalDensity.current
        val interactiveMaxCornerPx = with(density) { 28.dp.toPx() }

        val nestedScrollConnection = remember(shouldAnimate, containerHeightPx) {
            object : NestedScrollConnection {
                override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                    if (!shouldAnimate || isDismissing || source != NestedScrollSource.UserInput) {
                        return Offset.Zero
                    }
                    // 已进入顶部下拉退场态时优先收拢向下位移，避免与底层列表滚动互相抢占。
                    if (dragDownPx > 0f) {
                        if (available.y < 0f) {
                            val next = (dragDownPx + available.y).coerceAtLeast(0f)
                            val consumedY = next - dragDownPx
                            dragDownPx = next
                            if (next == 0f) dragOffsetX = 0f
                            return Offset(0f, consumedY)
                        } else if (dragDownPx > 42f && available.y > 0f) {
                            dragDownPx = (dragDownPx + available.y * 0.72f).coerceAtMost(containerHeightPx * 0.55f)
                            dragOffsetX = (dragOffsetX + available.x * 0.45f).coerceIn(-160f, 160f)
                            return Offset(0f, available.y)
                        }
                    }
                    return Offset.Zero
                }

                override fun onPostScroll(
                    consumed: Offset,
                    available: Offset,
                    source: NestedScrollSource,
                ): Offset {
                    if (!shouldAnimate || isDismissing || source != NestedScrollSource.UserInput) {
                        return Offset.Zero
                    }
                    // 列表已到顶后继续向下滑动时累计越界位移，驱动跟手缩回或快速下滑判定。
                    if (available.y > 0f) {
                        dragDownPx = (dragDownPx + available.y * 0.85f).coerceAtMost(containerHeightPx * 0.55f)
                        dragOffsetX = (dragOffsetX + available.x * 0.35f).coerceIn(-160f, 160f)
                        return Offset(0f, available.y)
                    }
                    return Offset.Zero
                }

                override suspend fun onPreFling(available: Velocity): Velocity {
                    if (!shouldAnimate || isDismissing) return Velocity.Zero
                    if (dragDownPx <= 0f) return Velocity.Zero
                    val velocityDown = available.y
                    if (MediaDetailHeroMotion.shouldDismissVerticalSwipe(
                            dragDownPx = dragDownPx,
                            flingVelocityDownPxPerSec = velocityDown,
                            containerHeightPx = containerHeightPx,
                        )
                    ) {
                        triggerAnimatedDismiss()
                        return available
                    }
                    val startDrag = dragDownPx
                    val startX = dragOffsetX
                    val settle = Animatable(1f)
                    settle.animateTo(
                        targetValue = 0f,
                        animationSpec = spring(
                            dampingRatio = Spring.DampingRatioNoBouncy,
                            stiffness = Spring.StiffnessMediumLow,
                        ),
                    ) {
                        dragDownPx = startDrag * value
                        dragOffsetX = startX * value
                    }
                    dragDownPx = 0f
                    dragOffsetX = 0f
                    return Velocity.Zero
                }
            }
        }

        val p = expandProgress.value.coerceIn(0f, 1f)
        // 仅在下拉超过 36px 死区后才开始缩放圆角，保留顶部轻拉触发 PullToRefresh 的自然手感。
        val interactiveDrag = (dragDownPx - 36f).coerceAtLeast(0f)
        val dragFraction = (interactiveDrag / (containerHeightPx * 0.35f)).coerceIn(0f, 1f)

        val scrimAlpha = if (shouldAnimate) {
            (0.62f * p * (1f - dragFraction * 0.72f)).coerceIn(0f, 0.62f)
        } else {
            0f
        }

        if (scrimAlpha > 0.005f) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = scrimAlpha)),
            )
        }

        val effectiveCornerPx = if (sourceBounds != null && enabled) {
            val baseCorner = sourceBounds.cornerRadiusPx * (1f - p)
            val dragCorner = interactiveMaxCornerPx * dragFraction * p
            max(baseCorner, dragCorner)
        } else {
            0f
        }
        val effectiveCornerDp = with(density) { effectiveCornerPx.toDp() }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .nestedScroll(nestedScrollConnection)
                .graphicsLayer {
                    if (sourceBounds != null && enabled) {
                        val src = sourceBounds.rect
                        val minScaleX = (src.width / containerWidthPx).coerceIn(0.12f, 1f)
                        val minScaleY = (src.height / containerHeightPx).coerceIn(0.12f, 1f)
                        val dragScale = 1f - dragFraction * 0.22f * p
                        val targetScaleX = minScaleX + (1f - minScaleX) * p
                        val targetScaleY = minScaleY + (1f - minScaleY) * p
                        scaleX = targetScaleX * dragScale
                        scaleY = targetScaleY * dragScale
                        transformOrigin = TransformOrigin.Center

                        val srcCenterX = src.left + src.width * 0.5f - containerOffsetInRoot.x
                        val srcCenterY = src.top + src.height * 0.5f - containerOffsetInRoot.y
                        val dstCenterX = containerWidthPx * 0.5f
                        val dstCenterY = containerHeightPx * 0.5f
                        translationX = (srcCenterX - dstCenterX) * (1f - p) + dragOffsetX * p
                        translationY = (srcCenterY - dstCenterY) * (1f - p) + interactiveDrag * 0.78f * p
                        alpha = min(1f, p * 4.5f + 0.15f)
                    }
                }
                .then(
                    if (effectiveCornerPx > 0.5f) {
                        Modifier.clip(RoundedCornerShape(effectiveCornerDp))
                    } else {
                        Modifier
                    },
                ),
        ) {
            CompositionLocalProvider(LocalMediaZoomDismissAction provides ::triggerAnimatedDismiss) {
                content(::triggerAnimatedDismiss)
            }
        }
    }
}
