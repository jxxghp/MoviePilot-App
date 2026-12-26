package com.moviepilot.tv

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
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
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Subscriptions
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.zIndex
import coil.compose.AsyncImage

/** 对标 Apple TV 的客厅暗夜影院液态玻璃视觉体系（Android TV 专属）。 */
object TvPalette {
    val Canvas = Color(0xFF07090F)
    val DeepSurface = Color(0xFF0E131F)
    val GlassFill = Color(0xCC161C2B)
    val GlassFillFocused = Color(0xE8242D44)
    val GlassCapsule = Color(0x99131826)
    val SpecularRim = Color(0x38FFFFFF)
    val SpecularRimFocused = Color(0xEAFFFFFF)
    val Accent = Color(0xFF5B8CFF)
    val AccentSoft = Color(0x335B8CFF)
    val AccentGold = Color(0xFFF6C358)
    val Danger = Color(0xFFFF6B7A)
    val Success = Color(0xFF39D98A)
    val TextPrimary = Color(0xFFF5F7FC)
    val TextSecondary = Color(0xB8E4E9F7)
    val TextMuted = Color(0x78C8D2EA)
}

enum class TvNavTab(val label: String, val icon: ImageVector) {
    Home("首页", Icons.Rounded.Home),
    Library("媒体库", Icons.Rounded.VideoLibrary),
    Subscribe("订阅", Icons.Rounded.Subscriptions),
    Calendar("日历", Icons.Rounded.CalendarMonth),
    Music("音乐", Icons.Rounded.MusicNote),
    Search("搜索", Icons.Rounded.Search),
}

/**
 * 100% 全出血实时羽化动态海报氛围背景：
 * 随当前焦点影片/海报平滑交叉渐变，用多层径向与纵向暗角消除任何硬边界。
 */
@Composable
fun TvCinematicBackdrop(
    imageUrl: String?,
    modifier: Modifier = Modifier,
    ambientAlpha: Float = 0.62f,
    blurRadius: Dp = 20.dp,
) {
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(TvPalette.Canvas),
    ) {
        Crossfade(
            targetState = imageUrl.orEmpty(),
            animationSpec = tween(durationMillis = 560),
            label = "tv_backdrop",
        ) { url ->
            if (url.isNotBlank()) {
                AsyncImage(
                    model = url,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .fillMaxSize()
                        .alpha(ambientAlpha)
                        .blur(blurRadius),
                )
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(
                            Brush.radialGradient(
                                colors = listOf(Color(0xFF1A2542), Color(0xFF0A0E18), TvPalette.Canvas),
                                radius = 1400f,
                            ),
                        ),
                )
            }
        }
        // 顶部柔和暗角（保证悬浮顶栏可读性）
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0.0f to Color(0xBA07090F),
                        0.22f to Color(0x3607090F),
                        0.60f to Color(0x8807090F),
                        1.0f to Color(0xFA07090F),
                    ),
                ),
        )
        // 左侧电影感羽化暗角（突出 Hero 标题与元数据）
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.horizontalGradient(
                        0.0f to Color(0xD807090F),
                        0.42f to Color(0x6607090F),
                        0.78f to Color(0x1807090F),
                        1.0f to Color(0x4A07090F),
                    ),
                ),
        )
    }
}

/** 顶部悬浮毛玻璃导航胶囊：左官方 BrandMark、中胶囊导航、右成员入口。 */
@Composable
fun TvTopNavigationBar(
    selectedTab: TvNavTab,
    userName: String,
    onSelectTab: (TvNavTab) -> Unit,
    onOpenProfile: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 44.dp, vertical = 22.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 左侧官方 BrandMark + 品牌字标
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Image(
                painter = painterResource(id = R.drawable.brandmark),
                contentDescription = "MoviePilot",
                modifier = Modifier
                    .size(34.dp)
                    .clip(RoundedCornerShape(9.dp)),
            )
            Text(
                text = "MoviePilot",
                color = TvPalette.TextPrimary,
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold,
                letterSpacing = 0.4.sp,
            )
        }

        Spacer(Modifier.weight(1f))

        // 中央悬浮玻璃导航胶囊
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(TvPalette.GlassCapsule)
                .border(1.dp, TvPalette.SpecularRim, CircleShape)
                .padding(horizontal = 8.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            TvNavTab.entries.forEach { tab ->
                val isSelected = tab == selectedTab
                var isFocused by remember { mutableStateOf(false) }
                val scale by animateFloatAsState(
                    targetValue = if (isFocused) 1.06f else 1f,
                    animationSpec = spring(stiffness = Spring.StiffnessMediumLow),
                    label = "nav_scale",
                )
                val bg by animateColorAsState(
                    targetValue = when {
                        isFocused -> Color(0xF0FFFFFF)
                        isSelected -> Color(0x2EFFFFFF)
                        else -> Color.Transparent
                    },
                    label = "nav_bg",
                )
                val fg = if (isFocused) Color(0xFF0A0D16) else if (isSelected) TvPalette.TextPrimary else TvPalette.TextSecondary
                Row(
                    modifier = Modifier
                        .scale(scale)
                        .clip(CircleShape)
                        .background(bg)
                        .onFocusChanged { isFocused = it.isFocused }
                        .focusable()
                        .clickable { onSelectTab(tab) }
                        .padding(horizontal = 16.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    Icon(
                        imageVector = tab.icon,
                        contentDescription = tab.label,
                        tint = fg,
                        modifier = Modifier.size(17.dp),
                    )
                    Text(
                        text = tab.label,
                        color = fg,
                        fontSize = 14.sp,
                        fontWeight = if (isSelected || isFocused) FontWeight.SemiBold else FontWeight.Medium,
                    )
                }
            }
        }

        Spacer(Modifier.weight(1f))

        // 右侧成员切换胶囊
        TvGlassPillButton(
            text = userName.ifBlank { "成员" },
            icon = Icons.Rounded.Person,
            onClick = onOpenProfile,
        )
    }
}

/** 通用 TV 液态玻璃胶囊按钮：遥控焦点高亮反白、柔和弹簧缩放。 */
@Composable
fun TvGlassPillButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    primary: Boolean = false,
    destructive: Boolean = false,
    selected: Boolean = false,
    enabled: Boolean = true,
) {
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused) 1.06f else 1f,
        animationSpec = spring(stiffness = Spring.StiffnessMediumLow),
        label = "pill_scale",
    )
    val bgColor = when {
        !enabled -> Color(0x33FFFFFF)
        focused && destructive -> TvPalette.Danger
        focused -> Color(0xF5FFFFFF)
        primary -> TvPalette.Accent
        destructive -> Color(0x36FF6B7A)
        selected -> Color(0x38FFFFFF)
        else -> TvPalette.GlassFill
    }
    val fgColor = when {
        !enabled -> TvPalette.TextMuted
        focused && destructive -> Color.White
        focused -> Color(0xFF0A0D16)
        primary -> Color.White
        destructive -> Color(0xFFFFB3BC)
        else -> TvPalette.TextPrimary
    }
    val borderColor = when {
        focused -> Color.White
        selected -> Color(0x66FFFFFF)
        else -> TvPalette.SpecularRim
    }
    Row(
        modifier = modifier
            .zIndex(if (focused) 2f else 0f)
            .scale(scale)
            .shadow(if (focused) 18.dp else 0.dp, CircleShape, ambientColor = Color.Black, spotColor = Color.Black)
            .clip(CircleShape)
            .background(bgColor)
            .border(if (focused) 1.6.dp else 1.dp, borderColor, CircleShape)
            .onFocusChanged { focused = it.isFocused }
            .focusable(enabled)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = fgColor, modifier = Modifier.size(18.dp))
        }
        Text(
            text = text,
            color = fgColor,
            fontSize = 14.sp,
            fontWeight = if (primary || focused || selected) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** 液态玻璃信息面板容器。 */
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
            .background(TvPalette.GlassFill)
            .border(1.dp, TvPalette.SpecularRim, shape)
            .padding(contentPadding),
        content = content,
    )
}

/**
 * 无边框客厅海报卡（2:3 竖版）：
 * 聚焦时流畅弹簧放大并亮起细腻镜面高光，卡片内部保持极简、不堆砌操作按钮。
 */
@Composable
fun TvPosterCard(
    title: String,
    imageUrl: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String = "",
    badge: String = "",
    onFocused: (() -> Unit)? = null,
    width: Dp = 166.dp,
    aspectRatio: Float = 2f / 3f,
) {
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused) 1.075f else 1f,
        animationSpec = spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessMediumLow),
        label = "poster_scale",
    )
    val shape = RoundedCornerShape(16.dp)
    Column(
        modifier = modifier
            .width(width)
            .zIndex(if (focused) 4f else 0f)
            .onFocusChanged {
                val now = it.isFocused
                focused = now
                if (now) onFocused?.invoke()
            }
            .focusable()
            .clickable(onClick = onClick),
        verticalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(aspectRatio)
                .scale(scale)
                .shadow(
                    elevation = if (focused) 28.dp else 8.dp,
                    shape = shape,
                    ambientColor = Color.Black,
                    spotColor = Color.Black,
                )
                .clip(shape)
                .background(TvPalette.DeepSurface)
                .then(
                    if (focused) Modifier.border(2.dp, TvPalette.SpecularRimFocused, shape)
                    else Modifier.border(0.75.dp, Color(0x1EFFFFFF), shape),
                ),
        ) {
            if (!imageUrl.isNullOrBlank()) {
                AsyncImage(
                    model = imageUrl,
                    contentDescription = title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(
                            Brush.linearGradient(
                                listOf(Color(0xFF1C253B), Color(0xFF0E1320)),
                            ),
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = title.take(2),
                        color = TvPalette.TextSecondary,
                        fontSize = 24.sp,
                        fontWeight = FontWeight.Bold,
                    )
                }
            }
            if (badge.isNotBlank()) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(8.dp)
                        .clip(CircleShape)
                        .background(Color(0xBB0A0E18))
                        .border(0.7.dp, Color(0x36FFFFFF), CircleShape)
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                ) {
                    Text(
                        text = badge,
                        color = TvPalette.TextPrimary,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }
        Column(modifier = Modifier.padding(horizontal = 2.dp)) {
            Text(
                text = title,
                color = if (focused) Color.White else TvPalette.TextPrimary.copy(alpha = 0.90f),
                fontSize = 13.5.sp,
                fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle.isNotBlank()) {
                Text(
                    text = subtitle,
                    color = TvPalette.TextMuted,
                    fontSize = 11.5.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** 16:9 横版剧照卡（用于继续观看与单季分集列表），带柔和进度条。 */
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
    width: Dp = 286.dp,
) {
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (focused) 1.06f else 1f,
        animationSpec = spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessMediumLow),
        label = "landscape_scale",
    )
    val shape = RoundedCornerShape(16.dp)
    Column(
        modifier = modifier
            .width(width)
            .zIndex(if (focused) 4f else 0f)
            .onFocusChanged {
                val now = it.isFocused
                focused = now
                if (now) onFocused?.invoke()
            }
            .focusable()
            .clickable(onClick = onClick),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .scale(scale)
                .shadow(
                    elevation = if (focused) 26.dp else 8.dp,
                    shape = shape,
                    ambientColor = Color.Black,
                    spotColor = Color.Black,
                )
                .clip(shape)
                .background(TvPalette.DeepSurface)
                .then(
                    if (focused) Modifier.border(2.dp, TvPalette.SpecularRimFocused, shape)
                    else Modifier.border(0.75.dp, Color(0x1EFFFFFF), shape),
                ),
        ) {
            if (!imageUrl.isNullOrBlank()) {
                AsyncImage(
                    model = imageUrl,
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
                            1.0f to Color(0xCC07090F),
                        ),
                    ),
            )
            if (badge.isNotBlank()) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(10.dp)
                        .clip(CircleShape)
                        .background(Color(0xBA0A0E18))
                        .padding(horizontal = 9.dp, vertical = 4.dp),
                ) {
                    Text(badge, color = TvPalette.TextPrimary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            if (progressFraction != null && progressFraction > 0f) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 10.dp)
                        .height(4.dp)
                        .clip(CircleShape)
                        .background(Color(0x45FFFFFF)),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(progressFraction.coerceIn(0f, 1f))
                            .height(4.dp)
                            .clip(CircleShape)
                            .background(Color.White),
                    )
                }
            }
        }
        Column(modifier = Modifier.padding(horizontal = 2.dp)) {
            Text(
                text = title,
                color = if (focused) Color.White else TvPalette.TextPrimary,
                fontSize = 14.sp,
                fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle.isNotBlank()) {
                Text(
                    text = subtitle,
                    color = TvPalette.TextMuted,
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** 遥控器友好的居中液态玻璃操作弹窗（对标 Apple TV 订阅操作弹窗，保持卡片零按钮）。 */
@Composable
fun TvActionSheetDialog(
    title: String,
    subtitle: String = "",
    onDismiss: () -> Unit,
    actions: List<TvSheetAction>,
) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(0xAA04060B))
                .clickable(onClick = onDismiss),
            contentAlignment = Alignment.Center,
        ) {
            Surface(
                modifier = Modifier
                    .width(440.dp)
                    .clickable(enabled = false, onClick = {}),
                shape = RoundedCornerShape(28.dp),
                color = Color(0xF0151B29),
                border = BorderStroke(1.dp, TvPalette.SpecularRim),
                shadowElevation = 28.dp,
            ) {
                Column(
                    modifier = Modifier.padding(28.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(
                        text = title,
                        color = TvPalette.TextPrimary,
                        fontSize = 21.sp,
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
                    actions.forEach { action ->
                        TvGlassPillButton(
                            text = action.label,
                            icon = action.icon,
                            primary = action.primary,
                            destructive = action.destructive,
                            onClick = {
                                onDismiss()
                                action.onClick()
                            },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
        }
    }
}

data class TvSheetAction(
    val label: String,
    val icon: ImageVector? = null,
    val primary: Boolean = false,
    val destructive: Boolean = false,
    val onClick: () -> Unit,
)
