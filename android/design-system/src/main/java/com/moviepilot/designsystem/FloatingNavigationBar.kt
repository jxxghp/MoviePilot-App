package com.moviepilot.designsystem

import android.content.res.Configuration
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.VideoLibrary
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeEffect
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.lerp
import androidx.compose.ui.unit.sp

/**
 * Android Material 3 Expressive 顶级 4+1 对等导航目标：
 * 发现 · 片库 · 订阅 · 我的 + 右侧分离「搜索」圆钮（1:1 对齐 iOS 与鸿蒙导航架构）。
 */
enum class MainTab(val id: String, val label: String) {
    Discover("discover", "发现"),
    Library("library", "片库"),
    Subscribe("subscribe", "订阅"),
    Dashboard("dashboard", "我的"),
}

/** 品牌特色带闪星镂空的圆角电视屏图标，用于「发现」主导航（离屏图层镂空，适配激活胶囊与半透磨砂玻璃）。 */
@Composable
private fun DiscoverTvSparkleIcon(
    tint: Color,
    modifier: Modifier = Modifier,
) {
    Canvas(
        modifier = modifier.graphicsLayer {
            compositingStrategy = CompositingStrategy.Offscreen
        },
    ) {
        val w = size.width
        val h = size.height
        drawRoundRect(
            color = tint,
            topLeft = Offset(w * 0.06f, h * 0.14f),
            size = Size(w * 0.88f, h * 0.62f),
            cornerRadius = CornerRadius(w * 0.15f, w * 0.15f),
        )
        drawRoundRect(
            color = tint,
            topLeft = Offset(w * 0.30f, h * 0.83f),
            size = Size(w * 0.40f, h * 0.09f),
            cornerRadius = CornerRadius(w * 0.05f, w * 0.05f),
        )
        fun drawStar(cx: Float, cy: Float, r: Float) {
            val inner = r * 0.28f
            val p = Path().apply {
                moveTo(cx, cy - r)
                quadraticTo(cx + inner, cy - inner, cx + r, cy)
                quadraticTo(cx + inner, cy + inner, cx, cy + r)
                quadraticTo(cx - inner, cy + inner, cx - r, cy)
                quadraticTo(cx - inner, cy - inner, cx, cy - r)
                close()
            }
            drawPath(p, color = Color.Black, blendMode = BlendMode.DstOut)
        }
        drawStar(w * 0.56f, h * 0.47f, w * 0.18f)
        drawStar(w * 0.34f, h * 0.33f, w * 0.08f)
    }
}

@Composable
private fun MainTabIcon(
    navigation: MainNavigation,
    tab: MainTab,
    active: Boolean,
    tint: Color,
    userAvatarUrl: String?,
    userInitial: String,
    compact: Boolean = false,
) {
    val colors = LocalMoviePilotColors.current
    val baseSize = if (compact) 20.dp else 22.dp
    when (tab) {
        MainTab.Discover -> {
            DiscoverTvSparkleIcon(
                tint = tint,
                modifier = Modifier.size(if (compact) 20.dp else 22.dp),
            )
        }
        MainTab.Library -> {
            Icon(
                imageVector = if (active) Icons.Rounded.VideoLibrary else Icons.Outlined.VideoLibrary,
                contentDescription = null,
                tint = tint,
                modifier = Modifier.size(baseSize),
            )
        }
        MainTab.Subscribe -> {
            Icon(
                imageVector = if (active) Icons.Rounded.Bookmark else Icons.Outlined.BookmarkBorder,
                contentDescription = null,
                tint = tint,
                modifier = Modifier.size(baseSize),
            )
        }
        MainTab.Dashboard -> {
            val avatarSize = if (compact) 20.dp else 23.dp
            Box(
                modifier = Modifier
                    .size(avatarSize)
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.primaryContainer)
                    .border(
                        width = if (active) 1.8.dp else 0.9.dp,
                        color = if (active) MaterialTheme.colorScheme.primary else colors.chipBorder,
                        shape = CircleShape,
                    ),
                contentAlignment = Alignment.Center,
            ) {
                NativeNetworkEntityLogo(
                    imageUrl = userAvatarUrl,
                    kind = "avatar",
                    value = userInitial,
                    size = avatarSize,
                    cornerRadius = avatarSize / 2,
                )
            }
        }
    }
}

/** 底部导航专用平面磨砂容器：真实背板模糊 + 均匀半透明底色 + 单色细描边，无投影、无高光/暗边立体渐变。 */
@Composable
private fun FloatingNavGlassCapsule(
    shape: Shape,
    isFloating: Boolean,
    hazeState: HazeState? = LocalHazeState.current,
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val isDark = colors.isDark
    val glassBase = if (isDark) Color(0xFF0E131D) else Color(0xFFFFFFFF)
    val fillAlpha = when {
        isDark && isFloating -> 0.66f
        isDark -> 0.84f
        isFloating -> 0.78f
        else -> 0.90f
    }
    val flatBorderColor = if (isDark) {
        Color.White.copy(alpha = 0.12f)
    } else {
        Color(0xFF0F172A).copy(alpha = 0.08f)
    }
    val hazeStyle = HazeStyle(
        backgroundColor = glassBase,
        tints = listOf(HazeTint(glassBase.copy(alpha = fillAlpha))),
        blurRadius = 24.dp,
        noiseFactor = 0f,
    )

    Box(
        modifier = modifier
            .clip(shape)
            .border(width = 0.8.dp, color = flatBorderColor, shape = shape),
    ) {
        Box(
            modifier = Modifier
                .matchParentSize()
                .then(
                    if (hazeState != null) {
                        Modifier.hazeEffect(state = hazeState, style = hazeStyle)
                    } else {
                        Modifier.background(glassBase.copy(alpha = (fillAlpha + 0.18f).coerceAtMost(0.95f)))
                    },
                ),
        )
        content()
    }
}

/**
 * 底部导航滚动折叠状态机（慢折叠、快展开、边界必展开）：
 * - 向下主动拖动累计越过较高阈值（默认 56dp）才折叠，避免轻触、惯性下滑或不可滚动短页误触发；
 * - 向上回滚（含松手后的惯性上滑）只需较小距离（默认 12dp）即快速展开，并在 `onPreVerticalScroll` 中抢在下拉刷新之前生效；
 * - 抵达列表顶部边界或底部边界时无条件展开；手动点击展开后自带短暂冷却，防止惯性残余立即吸回。
 */
class BottomNavCollapseState(
    private val collapseThresholdPx: Float,
    private val expandThresholdPx: Float,
    private val manualExpandCooldownMs: Long = 350L,
    private val clockMs: () -> Long = { System.currentTimeMillis() },
) {
    private var accumulatedY = 0f
    private var cooldownUntilMs = 0L

    /** 清空累积位移（切换标签、切换页面或点击展开时调用；手动展开可启用短暂防回吸冷却）。 */
    fun reset(applyCooldown: Boolean = false) {
        accumulatedY = 0f
        cooldownUntilMs = if (applyCooldown) clockMs() + manualExpandCooldownMs else 0L
    }

    /**
     * 在子容器及 `PullToRefreshBox` 消费前预览纵向滑动增量，用于已折叠时抢先响应向上回滚与顶部轻拉展开。
     *
     * @param availableY 本帧即将分发的纵向像素（向上回滚/下拉时为正值）。
     * @param currentlyCollapsed 当前是否处于折叠态。
     * @return 更新后的折叠态。
     */
    fun onPreVerticalScroll(
        availableY: Float,
        currentlyCollapsed: Boolean,
    ): Boolean {
        if (!currentlyCollapsed) return false
        if (availableY > 0.5f) {
            if (accumulatedY < 0f) accumulatedY = 0f
            accumulatedY += availableY
            if (accumulatedY >= expandThresholdPx) {
                accumulatedY = 0f
                return false
            }
        } else if (availableY < -0.5f && accumulatedY > 0f) {
            accumulatedY = 0f
        }
        return true
    }

    /**
     * 处理一次来自 `NestedScrollConnection.onPostScroll` 的纵向滚动增量。
     *
     * @param consumedY 内容容器实际消费的纵向像素（上滑浏览下方内容时为负值）。
     * @param availableY 内容容器未消费的剩余纵向像素（触顶继续下拉为正值，触底继续上滑为负值）。
     * @param currentlyCollapsed 当前是否处于折叠态。
     * @param isUserInput 是否来自手指直接拖动（`UserInput`）；惯性滑动（`SideEffect`）仅用于展开，不触发折叠。
     * @return 更新后的折叠态。
     */
    fun onVerticalScroll(
        consumedY: Float,
        availableY: Float,
        currentlyCollapsed: Boolean,
        isUserInput: Boolean = true,
    ): Boolean {
        // 顶部边界或底部边界：已折叠时无条件展开
        if (currentlyCollapsed && consumedY == 0f && (availableY > 1f || availableY < -1f)) {
            accumulatedY = 0f
            return false
        }
        if (kotlin.math.abs(consumedY) < 0.5f) {
            return currentlyCollapsed
        }
        if (consumedY > 0f) {
            // 向上回滚（无论拖动或惯性）快速展开
            if (accumulatedY < 0f) accumulatedY = 0f
            if (!currentlyCollapsed) {
                accumulatedY = 0f
                return false
            }
            accumulatedY += consumedY
            if (accumulatedY >= expandThresholdPx) {
                accumulatedY = 0f
                return false
            }
            return true
        }
        // consumedY < 0f：向下浏览内容
        if (currentlyCollapsed) {
            // 若本次滚动顺带触到底部边界，仍应立即展开
            if (availableY < -1f) {
                accumulatedY = 0f
                return false
            }
            accumulatedY = 0f
            return true
        }
        // 未折叠：仅允许非冷却期内的主动拖拽且未触底时累积慢折叠
        if (!isUserInput || clockMs() < cooldownUntilMs || availableY < -1f) {
            accumulatedY = 0f
            return false
        }
        if (accumulatedY > 0f) accumulatedY = 0f
        accumulatedY += consumedY
        if (accumulatedY <= -collapseThresholdPx) {
            accumulatedY = 0f
            return true
        }
        return false
    }
}

/**
 * Material 3 Expressive 底部 4+1 分离式悬浮磨砂玻璃胶囊导航栏：
 * - 左侧 `62.dp` 实时背板模糊圆胶囊承载「发现、订阅、我的、更多」4 大主入口；
 * - 向下浏览内容时左侧胶囊弹性收缩为左下角 `62.dp` 单一圆形按钮（展示当前激活标签图标），回滚或轻点后弹性展开；
 * - 右侧独立分离 `62.dp` 圆形实时磨砂玻璃「全局搜索」按钮，与 iOS / 鸿蒙形成统一视觉节奏；
 * - 兼容「外观与主题」中的 `FloatingPill`（通透晶体悬浮）与 `RoundedDock`（高对比贴底 4+1 胶囊）模式。
 */
@Composable
fun MoviePilotBottomNavigationBar(
    selectedTab: MainTab,
    navigation: MainNavigation = MainNavigation(),
    onTabClick: (MainTab) -> Unit,
    onSearchClick: () -> Unit = {},
    collapsed: Boolean = false,
    onExpandClick: () -> Unit = {},
    userAvatarUrl: String? = null,
    userInitial: String = "M",
    hazeState: HazeState? = LocalHazeState.current,
    searchSelected: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val scheme = MaterialTheme.colorScheme
    val haptic = LocalHapticFeedback.current
    val isFloating = colors.navBarStyle == ExpressiveNavBarStyle.FloatingPill
    val verticalPad = if (isFloating) 10.dp else 6.dp
    val barHeight = 62.dp
    val activeFg = scheme.primary
    val inactiveFg = if (colors.isDark) Color.White.copy(alpha = 0.78f) else Color(0xFF1A202C).copy(alpha = 0.74f)
    val activePillTarget = scheme.primary.copy(alpha = if (colors.isDark) 0.22f else 0.13f)
    val activePillBorder = scheme.primary.copy(alpha = if (colors.isDark) 0.36f else 0.22f)
    val searchInteraction = remember { MutableInteractionSource() }
    val expandInteraction = remember { MutableInteractionSource() }
    val currentOnTabClick by rememberUpdatedState(onTabClick)
    val currentOnSearchClick by rememberUpdatedState(onSearchClick)
    val currentOnExpandClick by rememberUpdatedState(onExpandClick)
    val collapseProgress by animateFloatAsState(
        targetValue = if (collapsed) 1f else 0f,
        animationSpec = spring(dampingRatio = 0.84f, stiffness = 460f),
        label = "bottomNavCollapseProgress",
    )
    val clampedProgress = collapseProgress.coerceIn(0f, 1f)
    val tabsAlpha = (1f - clampedProgress * 2.1f).coerceIn(0f, 1f)
    val collapsedIconAlpha = ((clampedProgress - 0.32f) / 0.68f).coerceIn(0f, 1f)
    val collapsedIconScale = 0.74f + 0.26f * collapsedIconAlpha

    Row(
        modifier = modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(horizontal = 16.dp, vertical = verticalPad),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 左侧 4-Tab 平面磨砂主胶囊（折叠时锚定左下角收缩为单个圆形按钮）
        BoxWithConstraints(
            modifier = Modifier.weight(1f),
            contentAlignment = Alignment.CenterStart,
        ) {
            val capsuleWidth = lerp(maxWidth, barHeight, clampedProgress).coerceAtLeast(barHeight)
            FloatingNavGlassCapsule(
                shape = CircleShape,
                isFloating = isFloating,
                hazeState = hazeState,
                modifier = Modifier
                    .width(capsuleWidth)
                    .height(IntrinsicSize.Min)
                    .heightIn(min = barHeight),
            ) {
                if (tabsAlpha > 0.01f) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = barHeight)
                            .padding(4.dp)
                            .graphicsLayer {
                                alpha = tabsAlpha
                                val scale = 0.94f + 0.06f * tabsAlpha
                                scaleX = scale
                                scaleY = scale
                            },
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        navigation.tabs.forEach { tab ->
                            val active = !searchSelected && tab == selectedTab
                            val pillBg by animateColorAsState(
                                targetValue = if (active) activePillTarget else Color.Transparent,
                                animationSpec = tween(200),
                                label = "navPillBg",
                            )
                            val contentColor by animateColorAsState(
                                targetValue = if (active) activeFg else inactiveFg,
                                animationSpec = tween(200),
                                label = "navPillFg",
                            )
                            val interaction = remember { MutableInteractionSource() }
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .heightIn(min = 54.dp)
                                    .clip(CircleShape)
                                    .background(pillBg, CircleShape)
                                    .then(
                                        if (active) Modifier.border(0.75.dp, activePillBorder, CircleShape) else Modifier,
                                    )
                                    .selectable(
                                        selected = active,
                                        enabled = !collapsed,
                                        interactionSource = interaction,
                                        indication = ripple(bounded = true, color = scheme.primary),
                                        role = Role.Tab,
                                        onClick = {
                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                            currentOnTabClick(tab)
                                        },
                                    )
                                    .padding(vertical = 4.dp, horizontal = 2.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Column(
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(2.dp),
                                ) {
                                    MainTabIcon(
                                        navigation = navigation,
                                        tab = tab,
                                        active = active,
                                        tint = contentColor,
                                        userAvatarUrl = userAvatarUrl,
                                        userInitial = userInitial,
                                    )
                                    Text(
                                        text = moviePilotText(navigation.title(tab)),
                                        color = contentColor,
                                        style = MaterialTheme.typography.labelSmall.copy(
                                            fontSize = 11.sp,
                                            fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                                        ),
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                    }
                }

                if (collapsed || collapsedIconAlpha > 0.01f) {
                    val expandDescription = "${moviePilotText("展开导航栏")}：${moviePilotText(navigation.title(selectedTab))}"
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .clip(CircleShape)
                            .graphicsLayer {
                                alpha = collapsedIconAlpha
                                scaleX = collapsedIconScale
                                scaleY = collapsedIconScale
                            }
                            .semantics {
                                contentDescription = expandDescription
                            }
                            .clickable(
                                enabled = collapsed,
                                interactionSource = expandInteraction,
                                indication = ripple(bounded = true, color = scheme.primary),
                                role = Role.Button,
                                onClick = {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    currentOnExpandClick()
                                },
                            ),
                        contentAlignment = Alignment.Center,
                    ) {
                        MainTabIcon(
                            navigation = navigation,
                            tab = selectedTab,
                            active = true,
                            tint = activeFg,
                            userAvatarUrl = userAvatarUrl,
                            userInitial = userInitial,
                        )
                    }
                }
            }
        }

        // 右侧分离圆形平面磨砂「全局搜索」按钮（仅拥有发现/片库/站点资源任一搜索权限时展示；搜索页置顶时高亮强调色）
        if (navigation.canSearch) {
            val searchFill by animateColorAsState(
                targetValue = if (searchSelected) scheme.primary else Color.Transparent,
                animationSpec = tween(200),
                label = "bottomNavSearchFill",
            )
            val searchIconTint by animateColorAsState(
                targetValue = when {
                    searchSelected -> scheme.onPrimary
                    colors.isDark -> Color.White.copy(alpha = 0.92f)
                    else -> Color(0xFF141821)
                },
                animationSpec = tween(200),
                label = "bottomNavSearchTint",
            )
            FloatingNavGlassCapsule(
                shape = CircleShape,
                isFloating = isFloating,
                hazeState = hazeState,
                modifier = Modifier.size(barHeight),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(if (searchSelected) 4.dp else 0.dp)
                        .clip(CircleShape)
                        .background(searchFill, CircleShape)
                        .semantics { selected = searchSelected }
                        .clickable(
                            interactionSource = searchInteraction,
                            indication = ripple(bounded = true, color = scheme.primary),
                            role = Role.Button,
                            onClick = {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                currentOnSearchClick()
                            },
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Search,
                        contentDescription = moviePilotText("全局搜索"),
                        tint = searchIconTint,
                        modifier = Modifier.size(24.dp),
                    )
                }
            }
        }
    }
}

/**
 * Android Material 3 Expressive 宽屏 / 手机横屏 / 折叠屏展开 / 平板侧边导航栏（NavigationRail 规范）：
 * - 当窗口宽度 >= 600dp 时自动替换底部 NavigationBar，渲染 4 个一级主 Tab（发现、订阅、我的、更多）与独立分离圆形「搜索」按钮；
 * - 单一合并消费 `systemBars + displayCutout` 的 `Start + Vertical` 安全区，消除双重内边距叠加；
 * - 手机短屏横屏（`< 480dp`）自动压缩按钮与指示胶囊高度，确保全部入口完整同屏展示，并在分屏/大字号下平滑纵向滚动。
 */
@Composable
fun FloatingNavigationRail(
    selectedTab: MainTab,
    navigation: MainNavigation = MainNavigation(),
    onTabClick: (MainTab) -> Unit,
    onSearchClick: () -> Unit,
    userAvatarUrl: String? = null,
    userInitial: String = "M",
    searchSelected: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val scheme = MaterialTheme.colorScheme
    val haptic = LocalHapticFeedback.current
    val compactHeight = AdaptiveDeviceLayout.isCompactHeight()
    val activeFg = if (colors.isDark) scheme.primary else scheme.onSecondaryContainer
    val currentOnTabClick by rememberUpdatedState(onTabClick)
    val currentOnSearchClick by rememberUpdatedState(onSearchClick)

    Surface(
        color = scheme.surfaceContainerLow,
        modifier = modifier.fillMaxHeight(),
    ) {
        Row(modifier = Modifier.fillMaxHeight()) {
            Column(
                modifier = Modifier
                    .fillMaxHeight()
                    .windowInsetsPadding(
                        WindowInsets.systemBars
                            .union(WindowInsets.displayCutout)
                            .only(WindowInsetsSides.Vertical + WindowInsetsSides.Start),
                    )
                    .width(AdaptiveDeviceLayout.WideRailWidth)
                    .verticalScroll(rememberScrollState())
                    .padding(vertical = if (compactHeight) 6.dp else 14.dp, horizontal = 6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(if (compactHeight) 3.dp else 8.dp),
            ) {
                if (navigation.canSearch) {
                    val railSearchBg by animateColorAsState(
                        targetValue = if (searchSelected) scheme.primary else scheme.secondaryContainer,
                        animationSpec = tween(200),
                        label = "railSearchBg",
                    )
                    val railSearchFg by animateColorAsState(
                        targetValue = if (searchSelected) scheme.onPrimary else scheme.onSecondaryContainer,
                        animationSpec = tween(200),
                        label = "railSearchFg",
                    )
                    Surface(
                        onClick = {
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            currentOnSearchClick()
                        },
                        shape = CircleShape,
                        color = railSearchBg,
                        contentColor = railSearchFg,
                        shadowElevation = if (searchSelected) 4.dp else 1.dp,
                        modifier = Modifier
                            .size(if (compactHeight) 42.dp else 52.dp)
                            .semantics { selected = searchSelected }
                            .then(
                                if (searchSelected) {
                                    Modifier.border(1.5.dp, scheme.primary.copy(alpha = 0.45f), CircleShape)
                                } else {
                                    Modifier
                                },
                            ),
                    ) {
                        Box(contentAlignment = Alignment.Center, modifier = Modifier.fillMaxSize()) {
                            Icon(
                                Icons.Rounded.Search,
                                contentDescription = moviePilotText("全局搜索"),
                                modifier = Modifier.size(if (compactHeight) 20.dp else 24.dp),
                            )
                        }
                    }

                    Spacer(Modifier.height(if (compactHeight) 4.dp else 10.dp))
                }

                navigation.tabs.forEach { tab ->
                    val active = !searchSelected && tab == selectedTab
                    val pillBg by animateColorAsState(
                        targetValue = if (active) scheme.secondaryContainer else Color.Transparent,
                        animationSpec = tween(200),
                        label = "railPillBg",
                    )
                    val contentColor by animateColorAsState(
                        targetValue = if (active) activeFg else colors.textSecondary,
                        animationSpec = tween(200),
                        label = "railPillFg",
                    )
                    val interaction = remember { MutableInteractionSource() }
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(16.dp))
                            .selectable(
                                selected = active,
                                interactionSource = interaction,
                                indication = ripple(bounded = true, color = scheme.primary),
                                role = Role.Tab,
                                onClick = {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    currentOnTabClick(tab)
                                },
                            )
                            .padding(vertical = if (compactHeight) 2.dp else 4.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(if (compactHeight) 1.dp else 3.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(
                                    width = if (compactHeight) 48.dp else 56.dp,
                                    height = if (compactHeight) 26.dp else 32.dp,
                                )
                                .clip(CircleShape)
                                .background(pillBg, CircleShape),
                            contentAlignment = Alignment.Center,
                        ) {
                            MainTabIcon(
                                navigation = navigation,
                                tab = tab,
                                active = active,
                                tint = contentColor,
                                userAvatarUrl = userAvatarUrl,
                                userInitial = userInitial,
                                compact = compactHeight,
                            )
                        }
                        Text(
                            text = moviePilotText(navigation.title(tab)),
                            color = contentColor,
                            style = MaterialTheme.typography.labelSmall.copy(
                                fontSize = if (compactHeight) 10.sp else 11.sp,
                                lineHeight = if (compactHeight) 12.sp else 14.sp,
                                fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                            ),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }

            Box(
                modifier = Modifier
                    .fillMaxHeight()
                    .width(0.6.dp)
                    .background(scheme.outlineVariant.copy(alpha = if (colors.isDark) 0.36f else 0.55f)),
            )
        }
    }
}

@Preview(name = "BottomNav Dark", uiMode = Configuration.UI_MODE_NIGHT_YES, showBackground = true)
@Preview(name = "BottomNav Light", uiMode = Configuration.UI_MODE_NIGHT_NO, showBackground = true)
@Composable
private fun PreviewMoviePilotBottomNav() {
    MoviePilotTheme(appearanceStore = NativeAppearanceStore(null)) {
        MoviePilotBottomNavigationBar(
            selectedTab = MainTab.Discover,
            onTabClick = {},
            onSearchClick = {},
        )
    }
}

/**
 * 自适应主导航栏权限模型（统一 4+1：发现 / 片库 / 订阅 / 我的 + 全局搜索）。
 * 依据当前用户权限动态过滤一级主 Tab，默认首页优先「发现」，其次按「片库 → 订阅 → 我的」回落。
 */
data class MainNavigation(
    val discovery: Boolean = true,
    val canBrowse: Boolean = true,
    val subscribe: Boolean = true,
    val canSearch: Boolean = true,
) {
    val tabs: List<MainTab> = MainTab.entries.filter { tab ->
        when (tab) {
            MainTab.Discover -> discovery
            MainTab.Library -> canBrowse
            MainTab.Subscribe -> subscribe
            MainTab.Dashboard -> true
        }
    }

    /** 当前用户权限下的默认首页主 Tab（有发现权限时默认「发现」）。 */
    val homeTab: MainTab
        get() = tabs.firstOrNull() ?: MainTab.Dashboard

    /** 折叠、展开和宽屏侧栏使用相同标题。 */
    fun title(tab: MainTab): String = tab.label
}
