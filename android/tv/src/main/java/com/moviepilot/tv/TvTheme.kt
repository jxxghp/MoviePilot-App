package com.moviepilot.tv

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.BringIntoViewSpec
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.automirrored.rounded.MenuBook
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material.icons.rounded.ViewCarousel
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.rustbridge.MediaServerLibraryDto
import java.text.NumberFormat
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.focusGroup
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.delay
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.request.ImageRequest
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.zIndex
import coil.compose.AsyncImage

/** 对标 Apple TV Liquid Glass 的客厅暗夜光学玻璃视觉体系（Android TV 专属）。 */
object TvPalette {
    val Canvas = Color(0xFF07080D)
    val DeepSurface = Color(0xFF13151F)
    val GlassCapsule = Color(0x781B1D26)
    val GlassSurface = Color(0xB8181A24)
    val GlassFill = Color(0x28FFFFFF)
    val GlassSubtle = Color(0x16FFFFFF)
    val Hairline = Color(0x1EFFFFFF)
    val SpecularRim = Color(0x2EFFFFFF)
    val SpecularRimFocused = Color(0xF2FFFFFF)
    val PrimaryFill = Color(0xF2F5F7FA)
    val PrimaryInk = Color(0xFF0A0C12)
    val Accent = Color(0xFF8B6BFF)
    val AccentGold = Color(0xFFF6C358)
    val Danger = Color(0xFFFF6B7A)
    val DangerGlass = Color(0x40A83848)
    val Success = Color(0xFF42D689)
    val TextPrimary = Color(0xFFF5F7FC)
    val TextSecondary = Color(0xB8E6EAF4)
    val TextMuted = Color(0x96C8D0E4)
}

/** 遥控器顶栏可访问的独立页面（精简 5 主页签：片库 / 发现 / 订阅 / 日历 / 音乐 + 搜索）。 */
enum class TvNavTab(val label: String) {
    Library("片库"),
    Discover("发现"),
    Subscribe("订阅"),
    Calendar("日历"),
    Music("音乐"),
    Search("搜索"),
}

/** 兼容直接传入静态背景地址的调用方（如扫码配对页）。 */
@Composable
fun TvCinematicBackdrop(
    imageUrl: String?,
    modifier: Modifier = Modifier,
    sharpHero: Boolean = false,
) {
    val state = remember { TvBackdropState(imageUrl) }
    state.url = imageUrl
    TvCinematicBackdrop(state = state, modifier = modifier, sharpHero = sharpHero)
}

/**
 * TV 端跨浮层/播放器返回时的焦点记忆器：
 * 自动记录当前页面最后聚焦的可交互节点，从详情页、播放器或弹层返回时精准恢复到原卡片，不再回跳顶部导航栏。
 */
@Stable
class TvFocusMemory {
    private var lastFocusedTarget: (() -> Boolean)? = null
    /** 浮层打开或正在恢复焦点期间冻结记录，防止弹窗销毁瞬间的系统自动首项聚焦覆盖原记忆点。 */
    var trackingEnabled: Boolean = true

    fun record(requester: FocusRequester) {
        if (!trackingEnabled) return
        lastFocusedTarget = {
            runCatching { requester.requestFocus(); true }.getOrDefault(false)
        }
    }

    internal fun recordAction(action: () -> Boolean) {
        if (!trackingEnabled) return
        lastFocusedTarget = action
    }

    fun clear() {
        lastFocusedTarget = null
    }

    fun hasTarget(): Boolean = lastFocusedTarget != null

    fun restore(): Boolean = lastFocusedTarget?.invoke() == true
}

val LocalTvFocusMemory = staticCompositionLocalOf<TvFocusMemory?> { null }

/** 为任意可聚焦 TV 卡片或按钮接入全局焦点记忆，兼容外部已绑定的 FocusRequester。 */
fun Modifier.tvTrackFocus(): Modifier = composed {
    val memory = LocalTvFocusMemory.current ?: return@composed this
    val requester = remember { FocusRequester() }
    this
        .focusRequester(requester)
        .onFocusChanged { state ->
            if (state.isFocused) memory.record(requester)
        }
}

/** 共享 Hero 区域防跳动 BringIntoViewSpec：焦点停留在顶部 Hero 主操作按钮行时直接返回 0f，避免横向切焦触发纵向跳动。 */
@ExperimentalFoundationApi
@Composable
fun rememberHeroAwareBringIntoViewSpec(
    isHeroActionsFocused: () -> Boolean,
): BringIntoViewSpec {
    val defaultSpec = LocalBringIntoViewSpec.current
    return remember(defaultSpec) {
        object : BringIntoViewSpec {
            override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float {
                if (isHeroActionsFocused()) return 0f
                return defaultSpec.calculateScrollDistance(offset, size, containerSize)
            }
        }
    }
}

/** 读取系统动画缩放比例，遵循辅助功能「移除动画 / 减弱动态效果」偏好。 */
@Composable
internal fun rememberTvReduceMotion(): Boolean {
    val context = LocalContext.current
    return remember(context) {
        runCatching {
            android.provider.Settings.Global.getFloat(
                context.contentResolver,
                android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            ) == 0f
        }.getOrDefault(false)
    }
}

/** 独立持有动态背景 URL，避免焦点切换时触发顶层 Shell 整树重组。 */
class TvBackdropState(initialUrl: String? = null) {
    var url by mutableStateOf(initialUrl)
}

/**
 * 100% 全出血实时动态海报氛围背景：
 * - sharpHero = true（首页 / 详情页）：零模糊高清剧照铺满右上主视觉区，左缘与底缘丝滑羽化融进暗夜画布（对标 Apple TV）。
 * - sharpHero = false（媒体库 / 订阅 / 日历 / 音乐 / 搜索）：64×36 硬件双线性上采样氛围光晕，零全屏 RenderEffect 模糊开销。
 */
@Composable
fun TvCinematicBackdrop(
    state: TvBackdropState,
    modifier: Modifier = Modifier,
    sharpHero: Boolean = false,
) {
    val imageUrl = state.url
    val context = LocalContext.current
    // 快速按方向键切换海报时防抖背景切换，避免 Mali-G52 同时解码和交叉淡化多张全屏大图。
    var settledUrl by remember { mutableStateOf(imageUrl.orEmpty()) }
    LaunchedEffect(imageUrl) {
        val next = imageUrl.orEmpty()
        if (next == settledUrl) return@LaunchedEffect
        if (settledUrl.isNotBlank() && next.isNotBlank()) delay(140L)
        settledUrl = next
    }
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(TvPalette.Canvas),
    ) {
        Crossfade(
            targetState = settledUrl,
            animationSpec = tween(durationMillis = 320),
            label = "tv_backdrop",
        ) { url ->
            if (url.isNotBlank()) {
                val request = remember(context, url, sharpHero) {
                    ImageRequest.Builder(context)
                        .data(url)
                        // 浏览页按 64x36 降采样并交由 GPU 双线性滤波放大，零全屏模糊 Pass 且氛围光晕平滑。
                        .size(if (sharpHero) 1280 else 64, if (sharpHero) 720 else 36)
                        .crossfade(false)
                        .build()
                }
                val imgMod = if (sharpHero) {
                    Modifier.fillMaxSize().alpha(0.92f)
                } else {
                    Modifier.fillMaxSize().alpha(0.36f)
                }
                AsyncImage(
                    model = request,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = imgMod,
                )
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(
                            Brush.radialGradient(
                                colors = listOf(Color(0xFF1D1B32), Color(0xFF0C0D16), TvPalette.Canvas),
                                radius = 1500f,
                            ),
                        ),
                )
            }
        }

        if (sharpHero) {
            // 顶部极轻暗角（保证悬浮玻璃胶囊清晰可读，但不压暗高清海报主体）
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(
                            0.0f to Color(0x7807080D),
                            0.18f to Color(0x1007080D),
                            0.52f to Color(0x2807080D),
                            0.74f to Color(0xCC07080D),
                            0.90f to Color(0xFA07080D),
                            1.0f to TvPalette.Canvas,
                        ),
                    ),
            )
            // 左侧电影感平滑羽化暗角（让标题与按钮漂浮在柔和暗幕之上，右侧高清画面完整呼吸）
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(
                        Brush.horizontalGradient(
                            0.0f to Color(0xE807080D),
                            0.28f to Color(0xA607080D),
                            0.54f to Color(0x2407080D),
                            0.78f to Color(0x0007080D),
                            1.0f to Color(0x2207080D),
                        ),
                    ),
            )
        } else {
            // 浏览页柔和暗夜光晕蒙层（零硬边框、高质感深邃黑）
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(
                            0.0f to Color(0x9907080D),
                            0.35f to Color(0xB807080D),
                            0.78f to Color(0xEE07080D),
                            1.0f to TvPalette.Canvas,
                        ),
                    ),
            )
        }
    }
}

/** 本地与外部服务共享片库入口，无可用服务时隐藏片库并由发现页承接。 */
internal fun tvPrimaryTabs(hasMediaServer: Boolean): List<TvNavTab> =
    listOf(TvNavTab.Library, TvNavTab.Discover, TvNavTab.Subscribe, TvNavTab.Calendar, TvNavTab.Music)
        .filter { it != TvNavTab.Library || hasMediaServer }

/** 电视端默认落地页：有可用媒体服务器时直达片库，否则回退至发现。 */
internal fun tvDefaultTab(hasMediaServer: Boolean): TvNavTab =
    if (hasMediaServer) TvNavTab.Library else TvNavTab.Discover

/**
 * 顶部悬浮光学玻璃导航栏（严格对标 Apple TV）：
 * - 左：官方 BrandMark + MoviePilot 字标
 * - 中：纯净无图标毛玻璃主导航胶囊（首页 / 媒体库 / 订阅 / 日历 / 音乐）
 * - 右：一体化玻璃工具胶囊（搜索图标 · 设置图标 · 成员紫色徽章 + 用户名）
 */
@Composable
fun TvTopNavigationBar(
    selectedTab: TvNavTab,
    hasMediaServer: Boolean,
    userName: String,
    userAvatarUrl: String? = null,
    onSelectTab: (TvNavTab) -> Unit,
    onOpenSearch: () -> Unit,
    onOpenProfile: () -> Unit,
    modifier: Modifier = Modifier,
    selectedTabFocusRequester: FocusRequester? = null,
    minimizedAudio: MediaPlaybackRequest? = null,
    onResumeMinimizedAudio: (() -> Unit)? = null,
    onStopMinimizedAudio: (() -> Unit)? = null,
) {
    val primaryTabs = remember(hasMediaServer) { tvPrimaryTabs(hasMediaServer) }
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 48.dp, end = 48.dp, top = 28.dp, bottom = 20.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 左侧官方 BrandMark
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Image(
                painter = painterResource(id = R.drawable.brandmark),
                contentDescription = "MoviePilot",
                modifier = Modifier
                    .size(30.dp)
                    .clip(RoundedCornerShape(8.dp)),
            )
            Text(
                text = "MoviePilot",
                color = TvPalette.TextPrimary,
                fontSize = 18.5.sp,
                fontWeight = FontWeight.Bold,
                letterSpacing = 0.2.sp,
            )
        }

        Spacer(Modifier.weight(1f))

        // 中央纯净光学玻璃导航胶囊
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(TvPalette.GlassCapsule)
                .border(0.8.dp, TvPalette.Hairline, CircleShape)
                .padding(horizontal = 5.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(2.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            primaryTabs.forEach { tab ->
                val isSelected = tab == selectedTab
                var isFocused by remember { mutableStateOf(false) }
                val scaleState = animateFloatAsState(
                    targetValue = if (isFocused) 1.05f else 1f,
                    animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
                    label = "nav_scale",
                )
                val bg by animateColorAsState(
                    targetValue = when {
                        isFocused -> TvPalette.PrimaryFill
                        isSelected -> Color(0x34FFFFFF)
                        else -> Color.Transparent
                    },
                    animationSpec = tween(140),
                    label = "nav_bg",
                )
                val fg = when {
                    isFocused -> TvPalette.PrimaryInk
                    isSelected -> Color.White
                    else -> TvPalette.TextSecondary
                }
                val fallbackRequester = remember { FocusRequester() }
                Box(
                    modifier = Modifier
                        .focusRequester(if (isSelected && selectedTabFocusRequester != null) selectedTabFocusRequester else fallbackRequester)
                        .graphicsLayer {
                            val s = scaleState.value
                            scaleX = s
                            scaleY = s
                        }
                        .clip(CircleShape)
                        .background(bg)
                        .onFocusChanged { isFocused = it.isFocused }
                        .clickable { onSelectTab(tab) }
                        .padding(horizontal = 13.dp, vertical = 8.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = moviePilotText(tab.label),
                        color = fg,
                        fontSize = 14.sp,
                        fontWeight = if (isSelected || isFocused) FontWeight.SemiBold else FontWeight.Medium,
                    )
                }
            }
        }

        Spacer(Modifier.weight(1f))

        // 后台音乐迷你胶囊（有最小化音乐会话时常驻顶栏，支持一键恢复全屏歌词或停止播放）
        if (minimizedAudio != null && onResumeMinimizedAudio != null) {
            TvMiniAudioCapsule(
                request = minimizedAudio,
                onResume = onResumeMinimizedAudio,
                onStop = onStopMinimizedAudio,
                modifier = Modifier.padding(end = 10.dp),
            )
        }

        // 右侧一体化玻璃工具胶囊（搜索 · 设置 · 成员头像）
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(TvPalette.GlassCapsule)
                .border(0.8.dp, TvPalette.Hairline, CircleShape)
                .padding(horizontal = 6.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val searchFallbackRequester = remember { FocusRequester() }
            TvCapsuleIconButton(
                icon = Icons.Rounded.Search,
                contentDescription = moviePilotText("搜索"),
                selected = selectedTab == TvNavTab.Search,
                onClick = onOpenSearch,
                modifier = Modifier.focusRequester(
                    if (selectedTab == TvNavTab.Search && selectedTabFocusRequester != null) {
                        selectedTabFocusRequester
                    } else {
                        searchFallbackRequester
                    },
                ),
            )
            TvCapsuleIconButton(
                icon = Icons.Rounded.Settings,
                contentDescription = moviePilotText("设置"),
                selected = false,
                onClick = onOpenProfile,
                modifier = Modifier.tvTrackFocus(),
            )
            var profFocused by remember { mutableStateOf(false) }
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (profFocused) TvPalette.PrimaryFill else Color.Transparent)
                    .tvTrackFocus()
                    .onFocusChanged { profFocused = it.isFocused }
                    .clickable(onClick = onOpenProfile)
                    .padding(start = 4.dp, end = 12.dp, top = 4.dp, bottom = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                TvUserAvatar(
                    avatarUrl = userAvatarUrl,
                    userName = userName,
                    size = 24.dp,
                )
                Text(
                    text = userName.ifBlank { moviePilotText("成员") },
                    color = if (profFocused) TvPalette.PrimaryInk else TvPalette.TextPrimary,
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                )
            }
        }
    }
}

/** 同步展示 MoviePilot 服务端成员头像（支持 URL 与 Base64 data URI），为空或加载失败时优雅回落首字母或品牌徽标。 */
@Composable
fun TvUserAvatar(
    avatarUrl: String?,
    userName: String,
    size: Dp,
    shape: Shape = CircleShape,
    fallbackToBrandmark: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val cleanUrl = avatarUrl?.trim()?.takeIf { it.isNotBlank() }
    var loaded by remember(cleanUrl) { mutableStateOf(false) }
    var failed by remember(cleanUrl) { mutableStateOf(false) }
    val initial = userName.trim().firstOrNull()?.uppercaseChar()?.toString() ?: "M"
    Box(
        modifier = modifier
            .size(size)
            .clip(shape)
            .background(if (loaded && !failed) Color.Transparent else TvPalette.Accent),
        contentAlignment = Alignment.Center,
    ) {
        if (!loaded || failed || cleanUrl == null) {
            if (fallbackToBrandmark) {
                Image(
                    painter = painterResource(id = R.drawable.brandmark),
                    contentDescription = userName.ifBlank { "MoviePilot" },
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Text(
                    text = initial,
                    color = Color.White,
                    fontSize = (size.value * 0.52f).coerceIn(12.5f, 24f).sp,
                    fontWeight = FontWeight.Bold,
                )
            }
        }
        if (cleanUrl != null && !failed) {
            AsyncImage(
                model = cleanUrl,
                contentDescription = userName.ifBlank { moviePilotText("成员") },
                contentScale = ContentScale.Crop,
                onSuccess = {
                    loaded = true
                    failed = false
                },
                onError = {
                    loaded = false
                    failed = true
                },
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

/** 后台音乐播放时的可聚焦迷你胶囊，支持一键回到全屏 LRC 歌词页或停止播放。 */
@Composable
fun TvMiniAudioCapsule(
    request: MediaPlaybackRequest,
    onResume: () -> Unit,
    onStop: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    var resumeFocused by remember { mutableStateOf(false) }
    var stopFocused by remember { mutableStateOf(false) }
    Row(
        modifier = modifier
            .clip(CircleShape)
            .background(TvPalette.GlassCapsule)
            .border(0.9.dp, TvPalette.Accent.copy(alpha = 0.55f), CircleShape)
            .padding(horizontal = 5.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(if (resumeFocused) Color.White else TvPalette.Accent.copy(alpha = 0.24f))
                .onFocusChanged { resumeFocused = it.isFocused }
                .clickable(onClick = onResume)
                .padding(horizontal = 11.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(
                imageVector = Icons.Rounded.GraphicEq,
                contentDescription = moviePilotText("正在播放"),
                tint = if (resumeFocused) TvPalette.PrimaryInk else Color.White,
                modifier = Modifier.size(15.dp),
            )
            Text(
                text = request.title.ifBlank { moviePilotText("正在播放") },
                color = if (resumeFocused) TvPalette.PrimaryInk else Color.White,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.width(120.dp),
            )
        }
        if (onStop != null) {
            Box(
                modifier = Modifier
                    .size(28.dp)
                    .clip(CircleShape)
                    .background(if (stopFocused) TvPalette.Danger else Color.Transparent)
                    .onFocusChanged { stopFocused = it.isFocused }
                    .clickable(onClick = onStop),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Rounded.Close,
                    contentDescription = moviePilotText("停止并关闭"),
                    tint = if (stopFocused) Color.White else TvPalette.TextSecondary,
                    modifier = Modifier.size(15.dp),
                )
            }
        }
    }
}

@Composable
private fun TvCapsuleIconButton(
    icon: ImageVector,
    contentDescription: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var focused by remember { mutableStateOf(false) }
    val bg = when {
        focused -> TvPalette.PrimaryFill
        selected -> Color(0x34FFFFFF)
        else -> Color.Transparent
    }
    val fg = when {
        focused -> TvPalette.PrimaryInk
        selected -> Color.White
        else -> TvPalette.TextSecondary
    }
    Box(
        modifier = modifier
            .size(32.dp)
            .clip(CircleShape)
            .background(bg)
            .onFocusChanged { focused = it.isFocused }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = contentDescription, tint = fg, modifier = Modifier.size(17.dp))
    }
}

/** 统一的一体化毛玻璃分段筛选胶囊（对标 Apple TV 媒体库 / 订阅 / 音乐顶部筛选条）。 */
@Composable
fun <T> TvSegmentedBar(
    items: List<T>,
    selected: T,
    labelOf: (T) -> String,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .clip(CircleShape)
            .background(TvPalette.GlassCapsule)
            .border(0.8.dp, TvPalette.Hairline, CircleShape)
            .padding(horizontal = 4.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items.forEach { item ->
            val isSelected = item == selected
            var focused by remember { mutableStateOf(false) }
            val bg = when {
                focused -> TvPalette.PrimaryFill
                isSelected -> Color(0xFF344E7C)
                else -> Color.Transparent
            }
            val fg = when {
                focused -> TvPalette.PrimaryInk
                isSelected -> Color.White
                else -> TvPalette.TextSecondary
            }
            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(bg)
                    .onFocusChanged { focused = it.isFocused }
                    .clickable { onSelect(item) }
                    .padding(horizontal = 16.dp, vertical = 7.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = labelOf(item),
                    color = fg,
                    fontSize = 13.5.sp,
                    fontWeight = if (isSelected || focused) FontWeight.SemiBold else FontWeight.Medium,
                    maxLines = 1,
                )
            }
        }
    }
}

/**
 * 通用 TV 光学玻璃胶囊按钮：
 * - primary = true 使用浅蓝底，白色始终保留给焦点状态
 * - secondary：轻透烟熏玻璃胶囊（无粗边框）
 * - destructive：柔和暗酒红玻璃胶囊
 */
@Composable
fun TvGlassPillButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    primary: Boolean = false,
    destructive: Boolean = false,
    selected: Boolean = false,
    accentColor: Color? = null,
    enabled: Boolean = true,
    contentPadding: PaddingValues = PaddingValues(horizontal = 20.dp, vertical = 10.dp),
    centerContent: Boolean = false,
) {
    val reduceMotion = rememberTvReduceMotion()
    var focused by remember { mutableStateOf(false) }
    val scaleState = animateFloatAsState(
        targetValue = if (focused && !reduceMotion) 1.05f else 1f,
        animationSpec = if (reduceMotion) tween(0) else spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "pill_scale",
    )
    val bgColor = when {
        !enabled -> Color(0x20FFFFFF)
        focused && destructive -> TvPalette.Danger
        focused -> Color.White
        primary -> Color(0xFFB5CBFF)
        destructive -> TvPalette.DangerGlass
        accentColor != null -> accentColor.copy(alpha = 0.22f)
        selected -> Color(0x36FFFFFF)
        else -> TvPalette.GlassFill
    }
    val fgColor = when {
        !enabled -> TvPalette.TextMuted
        focused && destructive -> Color.White
        focused || primary -> TvPalette.PrimaryInk
        destructive -> Color(0xFFFFB5BE)
        else -> TvPalette.TextPrimary
    }
    val iconColor = when {
        !enabled -> TvPalette.TextMuted
        focused && destructive -> Color.White
        accentColor != null -> accentColor
        else -> fgColor
    }
    val borderColor = when {
        focused -> Color.White
        primary -> Color.Transparent
        destructive -> Color(0x44FF6B7A)
        accentColor != null -> accentColor.copy(alpha = 0.55f)
        else -> TvPalette.Hairline
    }
    Row(
        modifier = modifier
            .zIndex(if (focused) 2f else 0f)
            .graphicsLayer {
                val s = scaleState.value
                scaleX = s
                scaleY = s
            }
            .shadow(if (focused) 14.dp else 0.dp, CircleShape, ambientColor = Color.Black, spotColor = Color.Black)
            .clip(CircleShape)
            .background(bgColor)
            .border(0.9.dp, borderColor, CircleShape)
            .tvTrackFocus()
            .onFocusChanged { focused = it.isFocused }
            .clickable(enabled = enabled, onClick = onClick)
            .padding(contentPadding),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = if (centerContent) Arrangement.Center else Arrangement.spacedBy(8.dp),
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = iconColor, modifier = Modifier.size(17.dp))
        }
        Text(
            text = text,
            color = fgColor,
            fontSize = 14.sp,
            fontWeight = if (primary || focused || selected || accentColor != null) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * TV 详情页主播放胶囊：支持内嵌左侧观影进度填充与等宽时间码，保留遥控器 D-Pad 焦点缩放与莹白高光态。
 */
@Composable
fun TvPlayProgressPillButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    timecode: String? = null,
    progressFraction: Float = 0f,
    enabled: Boolean = true,
    contentPadding: PaddingValues = PaddingValues(horizontal = 22.dp, vertical = 10.dp),
) {
    var focused by remember { mutableStateOf(false) }
    val scaleState = animateFloatAsState(
        targetValue = if (focused) 1.05f else 1f,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "tv_play_pill_scale",
    )
    val clampedProgress = progressFraction.coerceIn(0f, 1f)
    val bgColor = when {
        !enabled -> Color(0x20FFFFFF)
        focused -> Color.White
        else -> Color(0xFFEDF2FF)
    }
    val fgColor = if (!enabled) TvPalette.TextMuted else Color(0xFF18181F)
    val progressOverlay = Color.Black.copy(alpha = if (focused) 0.11f else 0.13f)
    val borderColor = if (focused) Color.White else Color.White.copy(alpha = 0.22f)

    Row(
        modifier = modifier
            .zIndex(if (focused) 2f else 0f)
            .graphicsLayer {
                val s = scaleState.value
                scaleX = s
                scaleY = s
            }
            .shadow(if (focused) 14.dp else 0.dp, CircleShape, ambientColor = Color.Black, spotColor = Color.Black)
            .clip(CircleShape)
            .background(bgColor)
            .drawBehind {
                if (clampedProgress > 0f && enabled) {
                    drawRect(
                        color = progressOverlay,
                        size = Size(width = size.width * clampedProgress, height = size.height),
                    )
                }
            }
            .border(0.9.dp, borderColor, CircleShape)
            .tvTrackFocus()
            .onFocusChanged { focused = it.isFocused }
            .clickable(enabled = enabled, onClick = onClick)
            .padding(contentPadding),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = fgColor, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(7.dp))
        }
        Text(
            text = text,
            color = fgColor,
            fontSize = 14.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (!timecode.isNullOrBlank()) {
            Spacer(Modifier.width(7.dp))
            Text(
                text = timecode,
                color = fgColor.copy(alpha = 0.76f),
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                style = TextStyle(fontFeatureSettings = "tnum"),
                maxLines = 1,
                softWrap = false,
            )
        }
    }
}

/**
 * TV 详情页圆形图标辅助按钮（从头播放 / 已观看 / 收藏），支持 D-Pad 焦点放大与语义激活着色。
 */
@Composable
fun TvCircleIconButton(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    activeTint: Color? = null,
    enabled: Boolean = true,
    size: Dp = 44.dp,
) {
    var focused by remember { mutableStateOf(false) }
    val scaleState = animateFloatAsState(
        targetValue = if (focused) 1.08f else 1f,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "tv_circle_icon_scale",
    )
    val bgColor = when {
        !enabled -> Color(0x18FFFFFF)
        focused -> Color.White
        activeTint != null -> activeTint.copy(alpha = 0.18f)
        else -> TvPalette.GlassFill
    }
    val fgColor = when {
        !enabled -> TvPalette.TextMuted
        focused -> activeTint ?: TvPalette.PrimaryInk
        activeTint != null -> activeTint
        else -> TvPalette.TextPrimary
    }
    val borderColor = when {
        focused -> Color.White
        activeTint != null -> activeTint.copy(alpha = 0.45f)
        else -> TvPalette.Hairline
    }
    Box(
        modifier = modifier
            .zIndex(if (focused) 2f else 0f)
            .size(size)
            .graphicsLayer {
                val s = scaleState.value
                scaleX = s
                scaleY = s
            }
            .shadow(if (focused) 14.dp else 0.dp, CircleShape, ambientColor = Color.Black, spotColor = Color.Black)
            .clip(CircleShape)
            .background(bgColor)
            .border(0.9.dp, borderColor, CircleShape)
            .tvTrackFocus()
            .onFocusChanged { focused = it.isFocused }
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDescription,
            tint = fgColor,
            modifier = Modifier.size(20.dp),
        )
    }
}

/** 烟熏光学玻璃容器。 */
@Composable
fun TvGlassPanel(
    modifier: Modifier = Modifier,
    shape: Shape = RoundedCornerShape(24.dp),
    contentPadding: PaddingValues = PaddingValues(24.dp),
    content: @Composable BoxScope.() -> Unit,
) {
    Box(
        modifier = modifier
            .clip(shape)
            .background(TvPalette.GlassSurface)
            .border(0.8.dp, TvPalette.Hairline, shape)
            .padding(contentPadding),
        content = content,
    )
}

/**
 * 真正无边框客厅海报卡（2:3 竖版 / 1:1 音乐方形）：
 * 未聚焦时零硬边框，仅以柔和投影融入画布；聚焦时流畅弹簧浮起并亮起细腻高光环；可选底部极细订阅进度条。
 */
@Composable
fun TvPosterCard(
    title: String,
    imageUrl: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String = "",
    badge: String = "",
    topStartBadge: String = "",
    bottomProgressFraction: Float? = null,
    onFocused: (() -> Unit)? = null,
    width: Dp = 166.dp,
    aspectRatio: Float = 2f / 3f,
    placeholderIcon: ImageVector? = null,
) {
    val context = LocalContext.current
    var focused by remember { mutableStateOf(false) }
    val scaleState = animateFloatAsState(
        targetValue = if (focused) 1.065f else 1f,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "poster_scale",
    )
    val shape = RoundedCornerShape(14.dp)
    val imageModel = remember(context, imageUrl, aspectRatio) {
        imageUrl?.takeIf { it.isNotBlank() }?.let { url ->
            val targetH = if (aspectRatio > 0.9f) 360 else 540
            ImageRequest.Builder(context).data(url).size(360, targetH).build()
        }
    }
    Column(
        modifier = modifier
            .width(width)
            .zIndex(if (focused) 4f else 0f)
            .tvTrackFocus()
            .onFocusChanged {
                val now = it.isFocused
                focused = now
                if (now) onFocused?.invoke()
            }
            .clickable(onClick = onClick),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(aspectRatio)
                .graphicsLayer {
                    val s = scaleState.value
                    scaleX = s
                    scaleY = s
                }
                .shadow(
                    elevation = if (focused) 20.dp else 0.dp,
                    shape = shape,
                    ambientColor = Color.Black,
                    spotColor = Color.Black,
                )
                .clip(shape)
                .background(TvPalette.DeepSurface)
                .border(2.dp, if (focused) TvPalette.SpecularRimFocused else Color.Transparent, shape),
        ) {
            if (imageModel != null) {
                AsyncImage(
                    model = imageModel,
                    contentDescription = title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Brush.linearGradient(listOf(Color(0xFF1D202E), Color(0xFF10121B)))),
                    contentAlignment = Alignment.Center,
                ) {
                    if (placeholderIcon != null) {
                        Icon(
                            imageVector = placeholderIcon,
                            contentDescription = null,
                            tint = TvPalette.TextMuted,
                            modifier = Modifier.size(38.dp),
                        )
                    } else {
                        Text(
                            text = title.take(2),
                            color = TvPalette.TextMuted,
                            fontSize = 22.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }
            if (topStartBadge.isNotBlank()) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(8.dp)
                        .clip(RoundedCornerShape(6.dp))
                        .background(Color(0xB8080A10))
                        .padding(horizontal = 7.dp, vertical = 2.5.dp),
                ) {
                    Text(
                        text = topStartBadge,
                        color = Color(0xE8FFFFFF),
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
            }
            if (badge.isNotBlank()) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(8.dp)
                        .clip(RoundedCornerShape(6.dp))
                        .background(Color(0xB8080A10))
                        .padding(horizontal = 7.dp, vertical = 2.5.dp),
                ) {
                    Text(
                        text = badge,
                        color = if (badge.startsWith("★")) TvPalette.AccentGold else Color(0xF0FFFFFF),
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
            if (bottomProgressFraction != null && bottomProgressFraction > 0f) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .height(3.dp)
                        .background(Color(0x38FFFFFF)),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(bottomProgressFraction.coerceIn(0f, 1f))
                            .height(3.dp)
                            .background(TvPalette.Accent),
                    )
                }
            }
        }
        Column(modifier = Modifier.padding(horizontal = 2.dp)) {
            Text(
                text = title,
                color = if (focused) Color.White else TvPalette.TextPrimary.copy(alpha = 0.92f),
                fontSize = 13.5.sp,
                fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle.isNotBlank()) {
                Text(
                    text = subtitle,
                    color = TvPalette.TextMuted,
                    fontSize = 13.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** 16:9 无边框横版剧照卡（用于继续观看与单季分集网格），带轻盈底部进度条。 */
@Composable
fun TvLandscapeCard(
    title: String,
    imageUrl: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String = "",
    badge: String = "",
    progressFraction: Float? = null,
    onFocused: (() -> Unit)? = null,
    width: Dp = 264.dp,
) {
    val context = LocalContext.current
    var focused by remember { mutableStateOf(false) }
    val scaleState = animateFloatAsState(
        targetValue = if (focused) 1.055f else 1f,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "landscape_scale",
    )
    val shape = RoundedCornerShape(14.dp)
    val imageModel = remember(context, imageUrl) {
        imageUrl?.takeIf { it.isNotBlank() }?.let { url ->
            ImageRequest.Builder(context).data(url).size(560, 315).build()
        }
    }
    Column(
        modifier = modifier
            .width(width)
            .zIndex(if (focused) 4f else 0f)
            .tvTrackFocus()
            .onFocusChanged {
                val now = it.isFocused
                focused = now
                if (now) onFocused?.invoke()
            }
            .clickable(onClick = onClick),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .graphicsLayer {
                    val s = scaleState.value
                    scaleX = s
                    scaleY = s
                }
                .shadow(
                    elevation = if (focused) 18.dp else 0.dp,
                    shape = shape,
                    ambientColor = Color.Black,
                    spotColor = Color.Black,
                )
                .clip(shape)
                .background(TvPalette.DeepSurface)
                .border(2.dp, if (focused) TvPalette.SpecularRimFocused else Color.Transparent, shape),
        ) {
            if (imageModel != null) {
                AsyncImage(
                    model = imageModel,
                    contentDescription = title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(
                            0.0f to Color.Transparent,
                            0.65f to Color.Transparent,
                            1.0f to Color(0xBA07080D),
                        ),
                    ),
            )
            if (badge.isNotBlank()) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(9.dp)
                        .clip(CircleShape)
                        .background(Color(0xB8080A10))
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                ) {
                    Text(badge, color = Color(0xF0FFFFFF), fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            if (progressFraction != null && progressFraction > 0f) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .height(3.dp)
                        .background(Color(0x40FFFFFF)),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(progressFraction.coerceIn(0f, 1f))
                            .height(3.dp)
                            .background(Color.White),
                    )
                }
            }
        }
        Column(modifier = Modifier.padding(horizontal = 2.dp)) {
            Text(
                text = title,
                color = if (focused) Color.White else TvPalette.TextPrimary,
                fontSize = 13.5.sp,
                fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle.isNotBlank()) {
                Text(
                    text = subtitle,
                    color = TvPalette.TextMuted,
                    fontSize = 13.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** 按媒体库 type 与名称关键词映射清晰的语义大图标，供无封面媒体库卡片使用。 */
internal fun tvLibraryFallbackIcon(library: MediaServerLibraryDto): ImageVector {
    val type = library.type.trim().lowercase()
    val name = library.name.trim().lowercase()
    return when {
        type.contains("music") || type.contains("audio") || name.contains("音乐") || name.contains("music") || name.contains("歌曲") ->
            Icons.Rounded.MusicNote
        type.contains("movie") || name.contains("电影") || name.contains("movie") || name.contains("影片") ->
            Icons.Rounded.Movie
        type.contains("tv") || type.contains("series") || type.contains("show") || name.contains("剧") || name.contains("番") || name.contains("动漫") || name.contains("综艺") || name.contains("纪录") ->
            Icons.Rounded.Tv
        type.contains("photo") || name.contains("相册") || name.contains("照片") || name.contains("图片") ->
            Icons.Rounded.PhotoLibrary
        type.contains("book") || name.contains("书") || name.contains("漫画") || name.contains("有声") ->
            Icons.AutoMirrored.Rounded.MenuBook
        type.contains("boxset") || name.contains("合集") ->
            Icons.Rounded.ViewCarousel
        else -> Icons.Rounded.VideoLibrary
    }
}

/** 判断媒体库是否属于音乐分库（用于区分 1:1 专辑方卡与 2:3 影视海报卡）。 */
internal fun isTvMusicLibrary(library: MediaServerLibraryDto): Boolean {
    val type = library.type.trim().lowercase()
    val name = library.name.trim().lowercase()
    return type.contains("music") || type.contains("audio") || name.contains("音乐") || name.contains("music")
}

/**
 * 16:9 客厅大屏媒体库封面卡片：
 * 有封面时平铺剧照并叠加底缘暗幕；无封面时呈现暗夜对角渐变 + 大号柔和单色分库类型图标。
 */
@Composable
fun TvLibraryTileCard(
    library: MediaServerLibraryDto,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onFocused: (() -> Unit)? = null,
    width: Dp = 214.dp,
) {
    val context = LocalContext.current
    var focused by remember { mutableStateOf(false) }
    val scaleState = animateFloatAsState(
        targetValue = if (focused) 1.06f else 1f,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "library_tile_scale",
    )
    val shape = RoundedCornerShape(14.dp)
    val coverUrl = library.imageUrl?.takeIf { it.isNotBlank() }
    val imageModel = remember(context, coverUrl) {
        coverUrl?.let { url ->
            ImageRequest.Builder(context).data(url).size(560, 315).build()
        }
    }
    val fallbackIcon = remember(library.type, library.name) { tvLibraryFallbackIcon(library) }
    val serverLabel = if (library.server == "MoviePilot Local") "本地" else library.server

    Box(
        modifier = modifier
            .width(width)
            .aspectRatio(16f / 9f)
            .zIndex(if (focused) 4f else 0f)
            .graphicsLayer {
                val s = scaleState.value
                scaleX = s
                scaleY = s
            }
            .shadow(
                elevation = if (focused) 18.dp else 0.dp,
                shape = shape,
                ambientColor = Color.Black,
                spotColor = Color.Black,
            )
            .clip(shape)
            .background(
                Brush.linearGradient(
                    colors = listOf(Color(0xFF1A2234), Color(0xFF0E121D)),
                ),
            )
            .border(2.dp, if (focused) TvPalette.SpecularRimFocused else TvPalette.Hairline, shape)
            .onFocusChanged {
                val now = it.isFocused
                focused = now
                if (now) onFocused?.invoke()
            }
            .clickable(onClick = onClick),
    ) {
        if (imageModel != null) {
            AsyncImage(
                model = imageModel,
                contentDescription = library.name,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            Box(
                modifier = Modifier.fillMaxSize(),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = fallbackIcon,
                    contentDescription = null,
                    tint = Color.White.copy(alpha = if (focused) 0.42f else 0.26f),
                    modifier = Modifier
                        .padding(bottom = 14.dp)
                        .size(44.dp),
                )
            }
        }
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0.0f to Color.Transparent,
                        0.52f to Color(0x2807080D),
                        1.0f to Color(0xD607080D),
                    ),
                ),
        )
        if (library.itemCount != null) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(9.dp)
                    .clip(CircleShape)
                    .background(Color(0xA6080A10))
                    .padding(horizontal = 8.dp, vertical = 3.dp),
            ) {
                Text(
                    text = NumberFormat.getIntegerInstance().format(library.itemCount),
                    color = Color.White,
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold,
                )
            }
        }
        Column(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = library.name.ifBlank { moviePilotText("媒体库") },
                color = Color.White,
                fontSize = 15.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (serverLabel.isNotBlank()) {
                Text(
                    text = serverLabel,
                    color = Color.White.copy(alpha = 0.78f),
                    fontSize = 13.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** 货架末尾的遥控器友好「查看全部 / 进入分库」卡片。 */
@Composable
fun TvMoreActionCard(
    title: String,
    subtitle: String = "",
    icon: ImageVector = Icons.AutoMirrored.Rounded.ArrowForward,
    width: Dp = 148.dp,
    height: Dp = 116.dp,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val scaleState = animateFloatAsState(
        targetValue = if (focused) 1.05f else 1f,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "more_card_scale",
    )
    val shape = RoundedCornerShape(14.dp)
    Box(
        modifier = Modifier
            .width(width)
            .height(height)
            .zIndex(if (focused) 4f else 0f)
            .graphicsLayer {
                val s = scaleState.value
                scaleX = s
                scaleY = s
            }
            .shadow(if (focused) 16.dp else 0.dp, shape, ambientColor = Color.Black, spotColor = Color.Black)
            .clip(shape)
            .background(if (focused) TvPalette.PrimaryFill else TvPalette.GlassCapsule)
            .border(if (focused) 2.dp else 0.8.dp, if (focused) Color.White else TvPalette.Hairline, shape)
            .onFocusChanged { focused = it.isFocused }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier.padding(horizontal = 12.dp),
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = if (focused) TvPalette.PrimaryInk else TvPalette.TextPrimary,
                modifier = Modifier.size(24.dp),
            )
            Text(
                text = title,
                color = if (focused) TvPalette.PrimaryInk else TvPalette.TextPrimary,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle.isNotBlank()) {
                Text(
                    text = subtitle,
                    color = if (focused) TvPalette.PrimaryInk.copy(alpha = 0.72f) else TvPalette.TextMuted,
                    fontSize = 12.5.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/**
 * 遥控器友好的宽幅光学玻璃操作浮层（严格对标 Apple TV 05-subscribe-sheet）：
 * 左侧呈现高清 2:3 海报，右侧呈现标题、元数据与带右箭头的精简玻璃操作列表。
 */
@Composable
fun TvActionSheetDialog(
    title: String,
    subtitle: String = "",
    posterUrl: String? = null,
    onDismiss: () -> Unit,
    actions: List<TvSheetAction>,
) {
    val initialFocus = remember { FocusRequester() }
    var firstItemFocused by remember(actions.size) { mutableStateOf(false) }
    BackHandler(onBack = onDismiss)
    // 使用同窗口全屏浮层替代独立 Dialog 窗口，彻底消除 Android TV 跨窗口焦点移交丢焦问题。
    LaunchedEffect(actions.size) {
        androidx.compose.runtime.withFrameNanos { }
        runCatching { initialFocus.requestFocus() }
        delay(80)
        if (!firstItemFocused) {
            runCatching { initialFocus.requestFocus() }
        }
    }
    Box(
        modifier = Modifier
            .fillMaxSize()
            .zIndex(50f)
            .background(Color(0xB805060A))
            .focusGroup(),
        contentAlignment = Alignment.Center,
    ) {
        Surface(
            modifier = Modifier
                .width(if (!posterUrl.isNullOrBlank()) 580.dp else 480.dp),
            shape = RoundedCornerShape(28.dp),
            color = Color(0xF01C1D24),
            border = BorderStroke(0.9.dp, TvPalette.Hairline),
            shadowElevation = 36.dp,
        ) {
            Row(
                modifier = Modifier.padding(28.dp),
                horizontalArrangement = Arrangement.spacedBy(26.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (!posterUrl.isNullOrBlank()) {
                    AsyncImage(
                        model = posterUrl,
                        contentDescription = title,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier
                            .width(152.dp)
                            .aspectRatio(2f / 3f)
                            .clip(RoundedCornerShape(14.dp))
                            .background(TvPalette.DeepSurface),
                    )
                }
                Column(
                    modifier = Modifier.weight(1f).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        text = title,
                        color = Color.White,
                        fontSize = 23.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (subtitle.isNotBlank()) {
                        Text(
                            text = subtitle,
                            color = TvPalette.TextSecondary,
                            fontSize = 13.5.sp,
                        )
                    }
                    Spacer(Modifier.height(6.dp))
                    actions.forEachIndexed { index, action ->
                        TvSheetRowButton(
                            modifier = if (index == 0) Modifier.focusRequester(initialFocus) else Modifier,
                            label = action.label,
                            icon = action.icon,
                            destructive = action.destructive,
                            onFocusStateChanged = if (index == 0) { focused -> firstItemFocused = focused } else null,
                            onClick = {
                                onDismiss()
                                action.onClick()
                            },
                        )
                    }
                    TvSheetRowButton(
                        modifier = if (actions.isEmpty()) Modifier.focusRequester(initialFocus) else Modifier,
                        label = moviePilotText("关闭"),
                        icon = Icons.Rounded.Close,
                        destructive = false,
                        onFocusStateChanged = if (actions.isEmpty()) { focused -> firstItemFocused = focused } else null,
                        onClick = onDismiss,
                    )
                }
            }
        }
    }
}

/** 每项只有一个焦点目标，首次进入时聚焦安全操作。 */
@Composable
private fun TvSheetRowButton(
    modifier: Modifier,
    label: String,
    icon: ImageVector?,
    destructive: Boolean,
    onFocusStateChanged: ((Boolean) -> Unit)? = null,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val bg = when {
        focused && destructive -> TvPalette.Danger
        focused -> Color.White
        else -> Color(0x18FFFFFF)
    }
    val fg = when {
        focused && destructive -> Color.White
        focused -> TvPalette.PrimaryInk
        destructive -> Color(0xFFFFA5B0)
        else -> TvPalette.TextPrimary
    }
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(bg)
            .border(if (focused) 1.5.dp else 0.8.dp, if (focused) Color.White else TvPalette.Hairline, RoundedCornerShape(14.dp))
            .onFocusChanged {
                focused = it.isFocused
                onFocusStateChanged?.invoke(it.isFocused)
            }
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = fg, modifier = Modifier.size(17.dp))
        }
        Text(
            text = label,
            color = fg,
            fontSize = 14.sp,
            fontWeight = FontWeight.Medium,
            modifier = Modifier.weight(1f),
        )
        if (icon != null) Icon(
            Icons.Rounded.ChevronRight,
            contentDescription = null,
            tint = fg.copy(alpha = 0.65f),
            modifier = Modifier.size(18.dp),
        )
    }
}

/** 订阅弹窗的遥控器操作及其回调。 */
data class TvSheetAction(
    val label: String,
    val icon: ImageVector? = null,
    val primary: Boolean = false,
    val destructive: Boolean = false,
    val onClick: () -> Unit,
)

/**
 * 详情页选季 / 20 集区间光学胶囊按钮：
 * 聚焦纯白高光微放大，已选态高对比亮环与磨砂填充，遵循 10-Foot 可读性与减弱动态效果设置。
 */
@Composable
fun TvDetailTabPill(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onFocused: (() -> Unit)? = null,
) {
    val reduceMotion = rememberTvReduceMotion()
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused && !reduceMotion) 1.06f else 1f,
        animationSpec = if (reduceMotion) tween(0) else spring(dampingRatio = 0.76f, stiffness = Spring.StiffnessMedium),
        label = "detail_tab_pill_scale",
    )
    val bgColor = when {
        focused -> Color.White
        selected -> Color(0x3DFFFFFF)
        else -> TvPalette.GlassCapsule
    }
    val fgColor = when {
        focused -> TvPalette.PrimaryInk
        selected -> Color.White
        else -> TvPalette.TextSecondary
    }
    val borderColor = when {
        focused -> Color.White
        selected -> Color(0x88FFFFFF)
        else -> TvPalette.Hairline
    }
    Box(
        modifier = modifier
            .zIndex(if (focused) 3f else 0f)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .shadow(if (focused) 12.dp else 0.dp, CircleShape, ambientColor = Color.Black, spotColor = Color.Black)
            .clip(CircleShape)
            .background(bgColor)
            .border(if (focused || selected) 1.2.dp else 0.8.dp, borderColor, CircleShape)
            .tvTrackFocus()
            .onFocusChanged {
                val now = it.isFocused
                focused = now
                if (now) onFocused?.invoke()
            }
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = fgColor,
            fontSize = 13.5.sp,
            fontWeight = if (focused || selected) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/**
 * 标准影院 16:9 剧集单集卡片（客厅 10-Foot 12.5sp+ 字号基线）：
 * 剧照（含时长/续播时钟、已看角标与底部进度条）+ 集号 + 去重集名 + 可选 2 行简介 + 首播日期。
 */
@Composable
fun TvEpisodeCard(
    episodeLabel: String,
    title: String,
    imageUrl: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    overview: String = "",
    showOverviewSlot: Boolean = true,
    airDate: String = "",
    stillBandText: String = "",
    watched: Boolean = false,
    progressFraction: Float? = null,
    onFocused: (() -> Unit)? = null,
    width: Dp = 252.dp,
) {
    val context = LocalContext.current
    val reduceMotion = rememberTvReduceMotion()
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused && !reduceMotion) 1.05f else 1f,
        animationSpec = if (reduceMotion) tween(0) else spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMedium),
        label = "episode_card_scale",
    )
    val stillShape = RoundedCornerShape(14.dp)
    val imageModel = remember(context, imageUrl) {
        imageUrl?.takeIf { it.isNotBlank() }?.let { url ->
            ImageRequest.Builder(context).data(url).size(560, 315).build()
        }
    }
    Column(
        modifier = modifier
            .width(width)
            .zIndex(if (focused) 4f else 0f)
            .tvTrackFocus()
            .onFocusChanged {
                val now = it.isFocused
                focused = now
                if (now) onFocused?.invoke()
            }
            .clickable(onClick = onClick),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                }
                .shadow(
                    elevation = if (focused) 18.dp else 0.dp,
                    shape = stillShape,
                    ambientColor = Color.Black,
                    spotColor = Color.Black,
                )
                .clip(stillShape)
                .background(TvPalette.DeepSurface)
                .border(2.dp, if (focused) TvPalette.SpecularRimFocused else Color.Transparent, stillShape),
        ) {
            if (imageModel != null) {
                AsyncImage(
                    model = imageModel,
                    contentDescription = title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = Icons.Rounded.PlayArrow,
                        contentDescription = null,
                        tint = TvPalette.TextMuted,
                        modifier = Modifier.size(34.dp),
                    )
                }
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(56.dp)
                    .align(Alignment.BottomCenter)
                    .background(
                        Brush.verticalGradient(listOf(Color.Transparent, Color(0xCC06080D))),
                    ),
            )
            if (watched) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(8.dp)
                        .clip(CircleShape)
                        .background(Color(0xD90E291B))
                        .border(0.9.dp, TvPalette.Success.copy(alpha = 0.72f), CircleShape)
                        .padding(horizontal = 9.dp, vertical = 3.dp),
                ) {
                    Text(
                        text = moviePilotText("已看"),
                        color = TvPalette.Success,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
            if (stillBandText.isNotBlank()) {
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .padding(start = 10.dp, bottom = if (progressFraction != null) 9.dp else 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(
                        imageVector = Icons.Rounded.PlayArrow,
                        contentDescription = null,
                        tint = Color.White.copy(alpha = 0.92f),
                        modifier = Modifier.size(13.dp),
                    )
                    Text(
                        text = stillBandText,
                        color = Color.White.copy(alpha = 0.92f),
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                    )
                }
            }
            if (progressFraction != null) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(3.dp)
                        .align(Alignment.BottomCenter)
                        .background(Color.White.copy(alpha = 0.24f)),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(progressFraction.coerceIn(0.03f, 1f))
                            .height(3.dp)
                            .background(Color.White),
                    )
                }
            }
        }
        Spacer(Modifier.height(2.dp))
        Text(
            text = episodeLabel,
            color = if (focused) Color.White else TvPalette.TextMuted,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
        Text(
            text = title,
            color = if (focused) Color.White else TvPalette.TextPrimary,
            fontSize = 14.5.sp,
            fontWeight = if (focused) FontWeight.Bold else FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (showOverviewSlot) {
            Text(
                text = overview.ifBlank { " " },
                color = TvPalette.TextSecondary,
                fontSize = 12.5.sp,
                lineHeight = 17.5.sp,
                minLines = 2,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (airDate.isNotBlank()) {
            Text(
                text = airDate,
                color = TvPalette.TextMuted,
                fontSize = 12.5.sp,
                maxLines = 1,
            )
        }
    }
}
