package com.moviepilot.designsystem

import android.app.UiModeManager
import android.content.Context
import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Material 3 Expressive 排版体系（对齐 shared/design-tokens/typography.json 统一字号阶梯，确保 Android 与鸿蒙层级一致）。 */
val MoviePilotTypography = Typography(
    displayLarge = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.ExtraBold,
        fontSize = GeneratedDesignTokens.Typography.DISPLAY_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.DISPLAY_LINE_HEIGHT_SP.sp,
        letterSpacing = (-0.6).sp,
    ),
    headlineLarge = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.Bold,
        fontSize = GeneratedDesignTokens.Typography.PAGETITLE_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.PAGETITLE_LINE_HEIGHT_SP.sp,
        letterSpacing = (-0.3).sp,
    ),
    headlineMedium = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.Bold,
        fontSize = GeneratedDesignTokens.Typography.SUBPAGETITLE_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.SUBPAGETITLE_LINE_HEIGHT_SP.sp,
        letterSpacing = (-0.15).sp,
    ),
    headlineSmall = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.Bold,
        fontSize = GeneratedDesignTokens.Typography.SHEETTITLE_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.SHEETTITLE_LINE_HEIGHT_SP.sp,
    ),
    titleLarge = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.Bold,
        fontSize = GeneratedDesignTokens.Typography.SHEETTITLE_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.SHEETTITLE_LINE_HEIGHT_SP.sp,
        letterSpacing = (-0.1).sp,
    ),
    titleMedium = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.Bold,
        fontSize = GeneratedDesignTokens.Typography.SECTIONTITLE_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.SECTIONTITLE_LINE_HEIGHT_SP.sp,
        letterSpacing = 0.sp,
    ),
    titleSmall = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.SemiBold,
        fontSize = GeneratedDesignTokens.Typography.CARDTITLE_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.CARDTITLE_LINE_HEIGHT_SP.sp,
        letterSpacing = 0.sp,
    ),
    bodyLarge = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.Normal,
        fontSize = GeneratedDesignTokens.Typography.CARDTITLE_SP.sp,
        lineHeight = 22.sp,
        letterSpacing = 0.1.sp,
    ),
    bodyMedium = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.Normal,
        fontSize = GeneratedDesignTokens.Typography.BODY_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.BODY_LINE_HEIGHT_SP.sp,
        letterSpacing = 0.15.sp,
    ),
    bodySmall = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.Normal,
        fontSize = GeneratedDesignTokens.Typography.CAPTION_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.CAPTION_LINE_HEIGHT_SP.sp,
        letterSpacing = 0.25.sp,
    ),
    labelLarge = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.SemiBold,
        fontSize = GeneratedDesignTokens.Typography.SUBHEAD_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.SUBHEAD_LINE_HEIGHT_SP.sp,
        letterSpacing = 0.15.sp,
        platformStyle = PlatformTextStyle(includeFontPadding = false),
    ),
    labelMedium = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.Medium,
        fontSize = GeneratedDesignTokens.Typography.CAPTION_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.CAPTION_LINE_HEIGHT_SP.sp,
        letterSpacing = 0.2.sp,
        platformStyle = PlatformTextStyle(includeFontPadding = false),
    ),
    labelSmall = TextStyle(
        fontFamily = FontFamily.Default,
        fontWeight = FontWeight.SemiBold,
        fontSize = GeneratedDesignTokens.Typography.BADGE_SP.sp,
        lineHeight = GeneratedDesignTokens.Typography.BADGE_LINE_HEIGHT_SP.sp,
        letterSpacing = 0.2.sp,
        platformStyle = PlatformTextStyle(includeFontPadding = false),
    ),
)

/** 外观模式枚举：深色、浅色与跟随系统。 */
enum class NativeAppearanceMode(val id: String, val title: String) {
    Dark("dark", "深色"),
    Light("light", "浅色"),
    System("system", "跟随系统");

    companion object {
        fun fromId(id: String?): NativeAppearanceMode =
            entries.firstOrNull { it.id == id } ?: Dark
    }
}

/** Material 3 Expressive 界面圆角尺度（支持紧凑 / 标准 / 表现力三档自定义）。 */
enum class ExpressiveCornerStyle(val id: String, val title: String, val cardDp: Int, val sheetDp: Int) {
    Compact("compact", "紧凑", 14, 20),
    Standard("standard", "标准", 18, 24),
    Expressive("expressive", "表现力", 22, 28);

    companion object {
        fun fromId(id: String?): ExpressiveCornerStyle =
            entries.firstOrNull { it.id == id } ?: Expressive
    }
}

/** 底部导航栏样式：圆角悬浮栏（默认） vs 圆角贴底栏。 */
enum class ExpressiveNavBarStyle(val id: String, val title: String) {
    FloatingPill("floating_pill", "圆角悬浮"),
    RoundedDock("rounded_dock", "圆角贴底");

    companion object {
        fun fromId(id: String?): ExpressiveNavBarStyle =
            entries.firstOrNull { it.id == id } ?: FloatingPill
    }
}

/** 单套深浅表现力色阶定义。 */
@Immutable
data class ExpressivePaletteTone(
    val canvas: Color,
    val headerTint: Color,
    val headerTitle: Color,
    val headerButtonBg: Color,
    val headerButtonFg: Color,
    val surfaceLow: Color,
    val surface: Color,
    val surfaceHigh: Color,
    val primary: Color,
    val onPrimary: Color,
    val primaryContainer: Color,
    val onPrimaryContainer: Color,
    val secondary: Color,
    val secondaryContainer: Color,
    val onSecondaryContainer: Color,
    val outline: Color,
    val divider: Color,
    val playerTint: Color,
    val playerAccent: Color,
    val playerOnAccent: Color,
    val playerDock: Color,
    val playerButtonBg: Color,
)

/** Material 3 Expressive 精选主题色板。 */
@Immutable
data class ExpressivePalettePreset(
    val id: String,
    val titleZh: String,
    val subtitleZh: String,
    val dark: ExpressivePaletteTone,
    val light: ExpressivePaletteTone,
)

object ExpressivePalettes {
    val SapphireInk = ExpressivePalettePreset(
        id = "sapphire_ink",
        titleZh = "深海蓝调",
        subtitleZh = "深蓝墨韵",
        dark = ExpressivePaletteTone(
            canvas = Color(0xFF0E1117),
            headerTint = Color(0xFF0B254A),
            headerTitle = Color(0xFFBAC9FF),
            headerButtonBg = Color(0xFF133B73),
            headerButtonFg = Color(0xFFEAF0FF),
            surfaceLow = Color(0xFF161A23),
            surface = Color(0xFF1C212D),
            surfaceHigh = Color(0xFF252C3C),
            primary = Color(0xFFBAC9FF),
            onPrimary = Color(0xFF0B2559),
            primaryContainer = Color(0xFF1C3B73),
            onPrimaryContainer = Color(0xFFDAE3FF),
            secondary = Color(0xFF9EC5FF),
            secondaryContainer = Color(0xFF2A3552),
            onSecondaryContainer = Color(0xFFDCE4FF),
            outline = Color(0xFF424B61),
            divider = Color(0xFF283042),
            playerTint = Color(0xFF17263D),
            playerAccent = Color(0xFF9EC5FF),
            playerOnAccent = Color(0xFF0A1628),
            playerDock = Color(0xFF101B2D),
            playerButtonBg = Color(0xFF223B61),
        ),
        light = ExpressivePaletteTone(
            canvas = Color(0xFFF4F7FD),
            headerTint = Color(0xFFDCE6FB),
            headerTitle = Color(0xFF143C80),
            headerButtonBg = Color(0xFFC5D6F8),
            headerButtonFg = Color(0xFF0E2C62),
            surfaceLow = Color(0xFFFFFFFF),
            surface = Color(0xFFEEF3FC),
            surfaceHigh = Color(0xFFE2E9F7),
            primary = Color(0xFF2352A8),
            onPrimary = Color(0xFFFFFFFF),
            primaryContainer = Color(0xFFD6E2FF),
            onPrimaryContainer = Color(0xFF072154),
            secondary = Color(0xFF2858A8),
            secondaryContainer = Color(0xFFD8E3FA),
            onSecondaryContainer = Color(0xFF142B59),
            outline = Color(0xFFBFC9DC),
            divider = Color(0xFFDCE3F1),
            playerTint = Color(0xFF162E54),
            playerAccent = Color(0xFFB8D4FF),
            playerOnAccent = Color(0xFF0A1D3D),
            playerDock = Color(0xFF0E203E),
            playerButtonBg = Color(0xFF234275),
        ),
    )

    val BerryVelvet = ExpressivePalettePreset(
        id = "berry_velvet",
        titleZh = "莓果微醺",
        subtitleZh = "丝绒酒红",
        dark = ExpressivePaletteTone(
            canvas = Color(0xFF140D12),
            headerTint = Color(0xFF491C32),
            headerTitle = Color(0xFFF3C0CF),
            headerButtonBg = Color(0xFF652845),
            headerButtonFg = Color(0xFFFFE6EE),
            surfaceLow = Color(0xFF1F151C),
            surface = Color(0xFF281B24),
            surfaceHigh = Color(0xFF34232F),
            primary = Color(0xFFF3C0CF),
            onPrimary = Color(0xFF4D172A),
            primaryContainer = Color(0xFF662744),
            onPrimaryContainer = Color(0xFFFFD9E3),
            secondary = Color(0xFFD5C1FF),
            secondaryContainer = Color(0xFF492739),
            onSecondaryContainer = Color(0xFFFFD9E3),
            outline = Color(0xFF5A404F),
            divider = Color(0xFF3A2734),
            playerTint = Color(0xFF56213A),
            playerAccent = Color(0xFFF3C0CF),
            playerOnAccent = Color(0xFF4A1629),
            playerDock = Color(0xFF3A1427),
            playerButtonBg = Color(0xFF6E3450),
        ),
        light = ExpressivePaletteTone(
            canvas = Color(0xFFFDF6F8),
            headerTint = Color(0xFFF7DBE4),
            headerTitle = Color(0xFF6D1F40),
            headerButtonBg = Color(0xFFEEC6D4),
            headerButtonFg = Color(0xFF51132D),
            surfaceLow = Color(0xFFFFFFFF),
            surface = Color(0xFFF6EBEF),
            surfaceHigh = Color(0xFFEEDCE3),
            primary = Color(0xFF8F3056),
            onPrimary = Color(0xFFFFFFFF),
            primaryContainer = Color(0xFFFFD8E4),
            onPrimaryContainer = Color(0xFF3B091D),
            secondary = Color(0xFF60499B),
            secondaryContainer = Color(0xFFF3D9E3),
            onSecondaryContainer = Color(0xFF4D172A),
            outline = Color(0xFFD7BDC7),
            divider = Color(0xFFEAD7DF),
            playerTint = Color(0xFF652543),
            playerAccent = Color(0xFFF7CAD8),
            playerOnAccent = Color(0xFF4A1629),
            playerDock = Color(0xFF46182F),
            playerButtonBg = Color(0xFF7D3858),
        ),
    )

    val MintAurora = ExpressivePalettePreset(
        id = "mint_aurora",
        titleZh = "极光青柠",
        subtitleZh = "松墨青翠",
        dark = ExpressivePaletteTone(
            canvas = Color(0xFF0D1412),
            headerTint = Color(0xFF0D382D),
            headerTitle = Color(0xFF9EE6CB),
            headerButtonBg = Color(0xFF155142),
            headerButtonFg = Color(0xFFE0FFF3),
            surfaceLow = Color(0xFF151E1B),
            surface = Color(0xFF1B2723),
            surfaceHigh = Color(0xFF24342F),
            primary = Color(0xFF9EE6CB),
            onPrimary = Color(0xFF043829),
            primaryContainer = Color(0xFF144E3E),
            onPrimaryContainer = Color(0xFFC2F7E2),
            secondary = Color(0xFFBAC9FF),
            secondaryContainer = Color(0xFF1E3F35),
            onSecondaryContainer = Color(0xFFC4F6E2),
            outline = Color(0xFF3E5750),
            divider = Color(0xFF263833),
            playerTint = Color(0xFF143C32),
            playerAccent = Color(0xFFA4ECD1),
            playerOnAccent = Color(0xFF053829),
            playerDock = Color(0xFF0C2821),
            playerButtonBg = Color(0xFF215346),
        ),
        light = ExpressivePaletteTone(
            canvas = Color(0xFFF3FAF7),
            headerTint = Color(0xFFD2F0E4),
            headerTitle = Color(0xFF0C523E),
            headerButtonBg = Color(0xFFB5E4D2),
            headerButtonFg = Color(0xFF073B2C),
            surfaceLow = Color(0xFFFFFFFF),
            surface = Color(0xFFE9F4EF),
            surfaceHigh = Color(0xFFDCECE5),
            primary = Color(0xFF116B52),
            onPrimary = Color(0xFFFFFFFF),
            primaryContainer = Color(0xFFB7F0D9),
            onPrimaryContainer = Color(0xFF023325),
            secondary = Color(0xFF2D599E),
            secondaryContainer = Color(0xFFD1ECE1),
            onSecondaryContainer = Color(0xFF0A4333),
            outline = Color(0xFFB6CFC5),
            divider = Color(0xFFD5E7DF),
            playerTint = Color(0xFF174A3D),
            playerAccent = Color(0xFFB4F1DA),
            playerOnAccent = Color(0xFF053829),
            playerDock = Color(0xFF0F3229),
            playerButtonBg = Color(0xFF256152),
        ),
    )

    val WarmTerracotta = ExpressivePalettePreset(
        id = "warm_terracotta",
        titleZh = "琥珀暖阳",
        subtitleZh = "焦糖暖棕",
        dark = ExpressivePaletteTone(
            canvas = Color(0xFF15110D),
            headerTint = Color(0xFF422A12),
            headerTitle = Color(0xFFFFD09E),
            headerButtonBg = Color(0xFF5D3B1A),
            headerButtonFg = Color(0xFFFFEFE0),
            surfaceLow = Color(0xFF1F1A14),
            surface = Color(0xFF282119),
            surfaceHigh = Color(0xFF342B21),
            primary = Color(0xFFFFD09E),
            onPrimary = Color(0xFF472605),
            primaryContainer = Color(0xFF5E3B18),
            onPrimaryContainer = Color(0xFFFFE2C4),
            secondary = Color(0xFFE7C0D6),
            secondaryContainer = Color(0xFF45311E),
            onSecondaryContainer = Color(0xFFFFE2C4),
            outline = Color(0xFF5B4C3D),
            divider = Color(0xFF3A3026),
            playerTint = Color(0xFF4A2E16),
            playerAccent = Color(0xFFFFD2A3),
            playerOnAccent = Color(0xFF472605),
            playerDock = Color(0xFF321E0D),
            playerButtonBg = Color(0xFF634022),
        ),
        light = ExpressivePaletteTone(
            canvas = Color(0xFFFCF7F2),
            headerTint = Color(0xFFF7E2CC),
            headerTitle = Color(0xFF6A3A0C),
            headerButtonBg = Color(0xFFEDD0B2),
            headerButtonFg = Color(0xFF4F2A07),
            surfaceLow = Color(0xFFFFFFFF),
            surface = Color(0xFFF5ECE3),
            surfaceHigh = Color(0xFFECE0D3),
            primary = Color(0xFF8C5016),
            onPrimary = Color(0xFFFFFFFF),
            primaryContainer = Color(0xFFFFE0BF),
            onPrimaryContainer = Color(0xFF381B00),
            secondary = Color(0xFF7B486A),
            secondaryContainer = Color(0xFFF3E2CF),
            onSecondaryContainer = Color(0xFF472605),
            outline = Color(0xFFD4C2B0),
            divider = Color(0xFFE8DACC),
            playerTint = Color(0xFF5B391C),
            playerAccent = Color(0xFFFFDAB2),
            playerOnAccent = Color(0xFF472605),
            playerDock = Color(0xFF3D2511),
            playerButtonBg = Color(0xFF734B29),
        ),
    )

    val ExpressiveViolet = ExpressivePalettePreset(
        id = "expressive_violet",
        titleZh = "幻夜紫韵",
        subtitleZh = "星夜紫韵",
        dark = ExpressivePaletteTone(
            canvas = Color(0xFF100E17),
            headerTint = Color(0xFF291B4F),
            headerTitle = Color(0xFFD5BFFF),
            headerButtonBg = Color(0xFF3E2975),
            headerButtonFg = Color(0xFFF2EBFF),
            surfaceLow = Color(0xFF181523),
            surface = Color(0xFF211C2F),
            surfaceHigh = Color(0xFF2B253D),
            primary = Color(0xFFD5BFFF),
            onPrimary = Color(0xFF31166B),
            primaryContainer = Color(0xFF412B7A),
            onPrimaryContainer = Color(0xFFECE2FF),
            secondary = Color(0xFFF2B8D0),
            secondaryContainer = Color(0xFF342A52),
            onSecondaryContainer = Color(0xFFE9DEFF),
            outline = Color(0xFF4E4665),
            divider = Color(0xFF312B42),
            playerTint = Color(0xFF37225E),
            playerAccent = Color(0xFFDCC9FF),
            playerOnAccent = Color(0xFF2E1463),
            playerDock = Color(0xFF241540),
            playerButtonBg = Color(0xFF4C337B),
        ),
        light = ExpressivePaletteTone(
            canvas = Color(0xFFF8F6FD),
            headerTint = Color(0xFFE5DCFA),
            headerTitle = Color(0xFF422687),
            headerButtonBg = Color(0xFFD4C6F7),
            headerButtonFg = Color(0xFF2E166B),
            surfaceLow = Color(0xFFFFFFFF),
            surface = Color(0xFFF0EBF9),
            surfaceHigh = Color(0xFFE6DFF3),
            primary = Color(0xFF5D3FA8),
            onPrimary = Color(0xFFFFFFFF),
            primaryContainer = Color(0xFFE7DDFF),
            onPrimaryContainer = Color(0xFF230B59),
            secondary = Color(0xFF913E65),
            secondaryContainer = Color(0xFFE3DAF8),
            onSecondaryContainer = Color(0xFF31166B),
            outline = Color(0xFFC8BFD9),
            divider = Color(0xFFE0D9EC),
            playerTint = Color(0xFF452B75),
            playerAccent = Color(0xFFE4D5FF),
            playerOnAccent = Color(0xFF2E1463),
            playerDock = Color(0xFF2F1C52),
            playerButtonBg = Color(0xFF5C3E94),
        ),
    )

    val all: List<ExpressivePalettePreset> = listOf(
        SapphireInk,
        BerryVelvet,
        MintAurora,
        WarmTerracotta,
        ExpressiveViolet,
    )

    fun byId(id: String?): ExpressivePalettePreset =
        all.firstOrNull { it.id == id } ?: SapphireInk
}

/**
 * 全局原生外观状态存储（Material 3 Expressive 主题体系）：
 * 支持 5 套精选表现力色板、Android 12+ Material You 壁纸动态取色、AMOLED 纯黑模式、
 * 播放封面动态取色、圆角尺度自定义与底部导航栏风格切换。
 */
@Stable
class NativeAppearanceStore(context: Context? = null) {
    private val appContext = context?.applicationContext
    private val prefs = appContext?.getSharedPreferences("mp_appearance_v2", Context.MODE_PRIVATE)

    var mode by mutableStateOf(
        NativeAppearanceMode.fromId(prefs?.getString("mode", GeneratedDesignTokens.DEFAULT_MODE)),
    )
        private set

    var paletteId by mutableStateOf(
        prefs?.getString("palette_id", ExpressivePalettes.SapphireInk.id)
            ?: ExpressivePalettes.SapphireInk.id,
    )
        private set

    var pureBlackDark by mutableStateOf(prefs?.getBoolean("pure_black", false) ?: false)
        private set

    /** Android 12+ Material You 系统壁纸动态取色开关。 */
    var dynamicColorEnabled by mutableStateOf(prefs?.getBoolean("dynamic_color", false) ?: false)
        private set

    /** 播放界面与悬浮迷你播控条随封面自动取色。 */
    var albumArtDynamicColor by mutableStateOf(prefs?.getBoolean("album_art_color", true) ?: true)
        private set

    var cornerStyle by mutableStateOf(
        ExpressiveCornerStyle.fromId(prefs?.getString("corner_style", ExpressiveCornerStyle.Expressive.id)),
    )
        private set

    var navBarStyle by mutableStateOf(
        ExpressiveNavBarStyle.fromId(prefs?.getString("nav_bar_style", ExpressiveNavBarStyle.FloatingPill.id)),
    )
        private set

    var animateBackground by mutableStateOf(prefs?.getBoolean("animate_bg", false) ?: false)
        private set

    /** 一级主页面右下角 AI 助手悬浮球显隐开关。 */
    var showAgentMascot by mutableStateOf(prefs?.getBoolean("show_agent_mascot", true) ?: true)
        private set

    /** 是否开启二级页面向下滚动时自动折叠底部导航栏（主页面始终展开）。 */
    var collapseBottomNavOnSubpageScroll by mutableStateOf(
        prefs?.getBoolean("collapse_bottom_nav_on_subpage_scroll", true) ?: true,
    )
        private set

    // 兼容旧属性读取
    val backgroundPresetId: String get() = paletteId
    val accentPresetId: String get() = paletteId

    init {
        syncPlatformNightMode()
    }

    /** 根据当前外观模式与系统深浅状态解析是否使用深色主题。 */
    fun resolveIsDark(systemDark: Boolean): Boolean = when (mode) {
        NativeAppearanceMode.Dark -> true
        NativeAppearanceMode.Light -> false
        NativeAppearanceMode.System -> systemDark
    }

    /**
     * 在 Android 12+（API 31+）同步应用级深浅夜间模式（`UiModeManager.setApplicationNightMode`），
     * 确保深色或纯黑主题下系统冷启动 SplashScreen 始终使用 `values-night` 的 `#000000` 全黑背景。
     */
    fun syncPlatformNightMode() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val uiModeManager = appContext?.getSystemService(UiModeManager::class.java) ?: return
            val nightMode = when (mode) {
                NativeAppearanceMode.Dark -> UiModeManager.MODE_NIGHT_YES
                NativeAppearanceMode.Light -> UiModeManager.MODE_NIGHT_NO
                NativeAppearanceMode.System -> UiModeManager.MODE_NIGHT_AUTO
            }
            runCatching { uiModeManager.setApplicationNightMode(nightMode) }
        }
    }

    fun updateMode(newMode: NativeAppearanceMode) {
        mode = newMode
        prefs?.edit()?.putString("mode", newMode.id)?.apply()
        syncPlatformNightMode()
    }

    fun updatePalette(id: String) {
        paletteId = id
        prefs?.edit()?.putString("palette_id", id)?.apply()
    }

    fun updatePureBlackDark(enabled: Boolean) {
        pureBlackDark = enabled
        prefs?.edit()?.putBoolean("pure_black", enabled)?.apply()
        syncPlatformNightMode()
    }

    fun updateDynamicColorEnabled(enabled: Boolean) {
        dynamicColorEnabled = enabled
        prefs?.edit()?.putBoolean("dynamic_color", enabled)?.apply()
    }

    fun updateAlbumArtDynamicColor(enabled: Boolean) {
        albumArtDynamicColor = enabled
        prefs?.edit()?.putBoolean("album_art_color", enabled)?.apply()
    }

    fun updateCornerStyle(style: ExpressiveCornerStyle) {
        cornerStyle = style
        prefs?.edit()?.putString("corner_style", style.id)?.apply()
    }

    fun updateNavBarStyle(style: ExpressiveNavBarStyle) {
        navBarStyle = style
        prefs?.edit()?.putString("nav_bar_style", style.id)?.apply()
    }

    fun updateAnimateBackground(enabled: Boolean) {
        animateBackground = enabled
        prefs?.edit()?.putBoolean("animate_bg", enabled)?.apply()
    }

    fun updateShowAgentMascot(enabled: Boolean) {
        showAgentMascot = enabled
        prefs?.edit()?.putBoolean("show_agent_mascot", enabled)?.apply()
    }

    /** 更新二级页面滚动折叠底部导航栏开关。 */
    fun updateCollapseBottomNavOnSubpageScroll(enabled: Boolean) {
        collapseBottomNavOnSubpageScroll = enabled
        prefs?.edit()?.putBoolean("collapse_bottom_nav_on_subpage_scroll", enabled)?.apply()
    }

    fun updateBackgroundPreset(id: String) = updatePalette(id)
    fun updateAccentPreset(id: String) = updatePalette(id)

    fun resetToDefaults() {
        updateMode(NativeAppearanceMode.Dark)
        updatePalette(ExpressivePalettes.SapphireInk.id)
        updatePureBlackDark(false)
        updateDynamicColorEnabled(false)
        updateAlbumArtDynamicColor(true)
        updateCornerStyle(ExpressiveCornerStyle.Expressive)
        updateNavBarStyle(ExpressiveNavBarStyle.FloatingPill)
        updateAnimateBackground(false)
        updateShowAgentMascot(true)
        updateCollapseBottomNavOnSubpageScroll(true)
    }

    val currentPreset: ExpressivePalettePreset
        get() = ExpressivePalettes.byId(paletteId)

    /** 以当前实例语言显示外观模式、色板和纯黑状态。 */
    fun summaryText(strings: MoviePilotStrings): String {
        val base = if (dynamicColorEnabled && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            strings.text("Material You 壁纸取色")
        } else {
            strings.text(currentPreset.titleZh)
        }
        val oled = if (pureBlackDark) " · ${strings.text("纯黑")}" else ""
        return "${strings.text(mode.title)} · $base$oled"
    }

    companion object {
        fun parseHexColor(hex: String): Color? {
            val cleaned = hex.trim().removePrefix("#")
            if (cleaned.length != 6) return null
            val rgb = cleaned.toLongOrNull(16) ?: return null
            return Color((0xFF000000L or rgb))
        }
    }
}

/** 运行时颜色表（Material 3 Expressive 语义色阶，确保所有主次组件高对比可读）。 */
@Immutable
data class MoviePilotColors(
    val isDark: Boolean,
    val accent: Color,
    val palette: List<Color>,
    val textPrimary: Color,
    val textSecondary: Color,
    val textMuted: Color,
    val success: Color,
    val warning: Color,
    val danger: Color,
    val info: Color,
    val brand: Color,
    val pink: Color,
    val cyan: Color,
    val chipFill: Color,
    val chipBorder: Color,
    val borderSubtle: Color,
    val chipText: Color,
    val badgeFill: Color,
    val fieldFill: Color,
    val fieldBorder: Color,
    val divider: Color,
    val primaryButtonBg: Color,
    val primaryButtonFg: Color,
    val solidSurface: Color,
    val surfaceContainerLow: Color,
    val surfaceContainer: Color,
    val surfaceContainerHigh: Color,
    val activeIndicator: Color,
    // Material 3 Expressive 专属角色
    val headerTint: Color,
    val headerTitle: Color,
    val headerButtonBg: Color,
    val headerButtonFg: Color,
    val sheetSurface: Color,
    val cardRadiusDp: Int,
    val sheetRadiusDp: Int,
    val navBarStyle: ExpressiveNavBarStyle,
    val playerTint: Color,
    val playerAccent: Color,
    val playerOnAccent: Color,
    val playerDock: Color,
    val playerButtonBg: Color,
)

/** 根据背景色亮度自动挑选 AAA 级前景文字色（浅粉彩色用深墨色，深饱和色用纯白）。 */
fun Color.contrastingForeground(): Color =
    if (luminance() > 0.44f) Color(0xFF0C152B) else Color.White

val LocalAppearanceStore = compositionLocalOf { NativeAppearanceStore(null) }
/** 底部悬浮覆盖物（导航栏 + 迷你音乐播放条）动态占高，供列表尾部与 FAB 避让。 */
val LocalBottomOverlayInset = compositionLocalOf { 0.dp }
val LocalMoviePilotColors = compositionLocalOf {
    resolveMoviePilotColors(isDark = true, store = NativeAppearanceStore(null))
}

/**
 * 原生播放器持久化偏好存储（`SharedPreferences` 单一事实源）：
 * 由「播放偏好」页面写入，`NativeMediaPlayerOverlay` 与 `MpvPlaybackEngine` 实时读取生效。
 */
@Stable
class PlaybackPreferencesStore(context: Context?) {
    private val prefs = context?.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    /** 播放内核：`exo`（ExoPlayer 硬件零拷贝直出，默认推荐） / `mpv`（MPV 全能渲染，完整 libass 特效）。 */
    var playerEngine by mutableStateOf(
        prefs?.getString(KEY_PLAYER_ENGINE, "exo")?.takeIf { it == "exo" || it == "mpv" } ?: "exo",
    )
        private set

    /** 解码模式：`hw_auto`（硬解优先） / `sw_force`（强制软解）；兼容迁移旧版 `hw_decode` 布尔开关。 */
    var decodeMode by mutableStateOf(
        prefs?.getString(KEY_DECODE_MODE, null)
            ?: if (prefs?.getBoolean(KEY_HW_DECODE, true) == false) "sw_force" else "hw_auto",
    )
        private set

    /** 网络缓冲策略：`standard`（标准） / `large`（大缓冲，4K/网盘 STRM 推荐）。 */
    var bufferProfile by mutableStateOf(prefs?.getString(KEY_BUFFER_PROFILE, "standard") ?: "standard")
        private set

    /** 请求系统将视频帧率与当前显示设备的可用刷新率匹配。 */
    var matchFrameRate by mutableStateOf(prefs?.getBoolean(KEY_MATCH_FRAME_RATE, true) ?: true)
        private set

    /** HDMI 直通默认关闭，避免将未解码的位流交给普通扬声器。 */
    var hdmiPassthrough by mutableStateOf(prefs?.getBoolean(KEY_HDMI_PASSTHROUGH, false) ?: false)
        private set

    /** 更新随片源帧率切换的偏好。 */
    fun updateMatchFrameRate(enabled: Boolean) {
        matchFrameRate = enabled
        prefs?.edit()?.putBoolean(KEY_MATCH_FRAME_RATE, enabled)?.apply()
    }

    /** 只保存本机 HDMI 直通的选择，实际使用受连接和音频处理状态约束。 */
    fun updateHdmiPassthrough(enabled: Boolean) {
        hdmiPassthrough = enabled
        prefs?.edit()?.putBoolean(KEY_HDMI_PASSTHROUGH, enabled)?.apply()
    }

    /** 夜间模式 / 人声动态范围压缩增强。 */
    var audioNightMode by mutableStateOf(prefs?.getBoolean(KEY_AUDIO_NIGHT_MODE, false) ?: false)
        private set

    /** 忽略 ASS 字幕复杂特效样式，统一按清爽字号渲染。 */
    var ignoreAssStyle by mutableStateOf(prefs?.getBoolean(KEY_IGNORE_ASS_STYLE, false) ?: false)
        private set

    /** 字幕字号缩放倍率（`0.85f` / `1.0f` / `1.15f` / `1.3f`）。 */
    var subtitleScale by mutableStateOf(prefs?.getFloat(KEY_SUBTITLE_SCALE, 1.0f)?.takeIf { it > 0.5f } ?: 1.0f)
        private set

    /** 所有影片播放入口优先选择外部播放器；鉴权流通过本机临时转发地址交接。 */
    var defaultExternalPlayer by mutableStateOf(prefs?.getBoolean(KEY_DEFAULT_EXTERNAL_PLAYER, false) ?: false)
        private set

    /** 用户明确记住的外部播放器组件；保留完整组件名，避免同包多个播放入口混淆。 */
    var preferredExternalPlayer by mutableStateOf(prefs?.getString(KEY_EXTERNAL_PLAYER_COMPONENT, "").orEmpty())
        private set

    /** 记住选择时的应用名称，仅用于设置页展示，不参与 Intent 路由。 */
    var preferredExternalPlayerLabel by mutableStateOf(prefs?.getString(KEY_EXTERNAL_PLAYER_LABEL, "").orEmpty())
        private set

    var hwDecode by mutableStateOf(
        (prefs?.getString(KEY_DECODE_MODE, null)?.let { it != "sw_force" })
            ?: (prefs?.getBoolean(KEY_HW_DECODE, true) ?: true),
    )
        private set

    var autoPip by mutableStateOf(prefs?.getBoolean(KEY_AUTO_PIP, true) ?: true)
        private set

    var defaultQuality by mutableStateOf(prefs?.getString(KEY_QUALITY, "自适应原画") ?: "自适应原画")
        private set

    var defaultSpeed by mutableStateOf(prefs?.getFloat(KEY_SPEED, 1.0f) ?: 1.0f)
        private set

    var defaultResizeMode by mutableStateOf(prefs?.getInt(KEY_RESIZE_MODE, 0) ?: 0)
        private set

    /** 视频播放时优先自动匹配并启用内嵌或外挂中文字幕。 */
    var preferChineseSub by mutableStateOf(prefs?.getBoolean(KEY_PREFER_CHINESE_SUB, true) ?: true)
        private set

    /** 使用蜂窝移动数据网络播放远程流媒体前弹出流量确认提醒。 */
    var cellularWarn by mutableStateOf(prefs?.getBoolean(KEY_CELLULAR_WARN, false) ?: false)
        private set

    /** 音频全屏页按返回键时收起并保留底部悬浮迷你音乐播控条（关闭则直接停止退出）。 */
    var keepMusicMiniBar by mutableStateOf(prefs?.getBoolean(KEY_KEEP_MUSIC_MINI_BAR, true) ?: true)
        private set

    /** 遇到 `.strm` 条目时优先由客户端直接请求源直链，不可达时再回退服务端代理流。 */
    var strmDirectPlay by mutableStateOf(prefs?.getBoolean(KEY_STRM_DIRECT_PLAY, true) ?: true)
        private set

    /** 已绑定个人账号的 Emby / Jellyfin / Plex 在直连可达时优先直连播放，不可达或失败时自动回退后台中转。 */
    var directPlay by mutableStateOf(prefs?.getBoolean(KEY_DIRECT_PLAY, true) ?: true)
        private set

    /** 蓝光原盘总开关：关闭后不做蓝光检测，也不显示蓝光原盘/蓝光菜单入口。 */
    var blurayDiscEnabled by mutableStateOf(
        prefs?.getBoolean(KEY_BLURAY_DISC_ENABLED, true) ?: true,
    )
        private set

    /** 更新播放内核偏好（`exo` / `mpv`）。 */
    fun updatePlayerEngine(engine: String) {
        val normalized = if (engine == "mpv") "mpv" else "exo"
        playerEngine = normalized
        prefs?.edit()?.putString(KEY_PLAYER_ENGINE, normalized)?.apply()
    }

    /** 更新解码模式偏好（`hw_auto` / `sw_force`）并同步兼容旧版 `hwDecode` 布尔键。 */
    fun updateDecodeMode(mode: String) {
        val normalized = if (mode == "sw_force") "sw_force" else "hw_auto"
        decodeMode = normalized
        hwDecode = normalized != "sw_force"
        prefs?.edit()
            ?.putString(KEY_DECODE_MODE, normalized)
            ?.putBoolean(KEY_HW_DECODE, hwDecode)
            ?.apply()
    }

    /** 更新网络缓冲档位（`standard` / `large`）。 */
    fun updateBufferProfile(profile: String) {
        val normalized = if (profile == "large") "large" else "standard"
        bufferProfile = normalized
        prefs?.edit()?.putString(KEY_BUFFER_PROFILE, normalized)?.apply()
    }

    /** 更新夜间模式 / 人声增强开关。 */
    fun updateAudioNightMode(enabled: Boolean) {
        audioNightMode = enabled
        prefs?.edit()?.putBoolean(KEY_AUDIO_NIGHT_MODE, enabled)?.apply()
    }

    /** 更新忽略 ASS 字幕特效样式开关。 */
    fun updateIgnoreAssStyle(enabled: Boolean) {
        ignoreAssStyle = enabled
        prefs?.edit()?.putBoolean(KEY_IGNORE_ASS_STYLE, enabled)?.apply()
    }

    /** 更新字幕字号倍率（0.80x ~ 1.60x，播放器内可实时调节）。 */
    fun updateSubtitleScale(scale: Float) {
        val clamped = scale.coerceIn(0.80f, 1.60f)
        subtitleScale = clamped
        prefs?.edit()?.putFloat(KEY_SUBTITLE_SCALE, clamped)?.apply()
    }

    /** 更新默认调用外部播放器开关。 */
    fun updateDefaultExternalPlayer(enabled: Boolean) {
        defaultExternalPlayer = enabled
        prefs?.edit()?.putBoolean(KEY_DEFAULT_EXTERNAL_PLAYER, enabled)?.apply()
    }

    /** 仅在用户同意且播放器成功打开后持久化选择；空组件同时清除名称。 */
    fun updatePreferredExternalPlayer(component: String, label: String = "") {
        preferredExternalPlayer = component.trim()
        preferredExternalPlayerLabel = label.trim().takeIf { preferredExternalPlayer.isNotBlank() }.orEmpty()
        prefs?.edit()
            ?.putString(KEY_EXTERNAL_PLAYER_COMPONENT, preferredExternalPlayer)
            ?.putString(KEY_EXTERNAL_PLAYER_LABEL, preferredExternalPlayerLabel)
            ?.apply()
    }

    /** 清除已记住的播放器，下次外部播放时重新选择；不改变外播开关。 */
    fun clearPreferredExternalPlayer() {
        updatePreferredExternalPlayer("")
    }

    /** 兼容旧版硬件解码开关并同步新的解码模式。 */
    fun updateHwDecode(enabled: Boolean) {
        updateDecodeMode(if (enabled) "hw_auto" else "sw_force")
    }

    /** 更新切后台自动进入画中画偏好。 */
    fun updateAutoPip(enabled: Boolean) {
        autoPip = enabled
        prefs?.edit()?.putBoolean(KEY_AUTO_PIP, enabled)?.apply()
    }

    /** 更新默认画质展示与播放偏好。 */
    fun updateDefaultQuality(quality: String) {
        defaultQuality = quality
        prefs?.edit()?.putString(KEY_QUALITY, quality)?.apply()
    }

    /** 更新新播放会话使用的默认倍速。 */
    fun updateDefaultSpeed(speed: Float) {
        defaultSpeed = speed
        prefs?.edit()?.putFloat(KEY_SPEED, speed)?.apply()
    }

    /** 更新视频画面缩放模式。 */
    fun updateDefaultResizeMode(modeIndex: Int) {
        defaultResizeMode = modeIndex
        prefs?.edit()?.putInt(KEY_RESIZE_MODE, modeIndex)?.apply()
    }

    /** 更新中文字幕优先偏好。 */
    fun updatePreferChineseSub(enabled: Boolean) {
        preferChineseSub = enabled
        prefs?.edit()?.putBoolean(KEY_PREFER_CHINESE_SUB, enabled)?.apply()
    }

    /** 更新移动数据网络播放提醒开关。 */
    fun updateCellularWarn(enabled: Boolean) {
        cellularWarn = enabled
        prefs?.edit()?.putBoolean(KEY_CELLULAR_WARN, enabled)?.apply()
    }

    /** 更新音频返回保留迷你播控条开关。 */
    fun updateKeepMusicMiniBar(enabled: Boolean) {
        keepMusicMiniBar = enabled
        prefs?.edit()?.putBoolean(KEY_KEEP_MUSIC_MINI_BAR, enabled)?.apply()
    }

    /** 更新 STRM 客户端直链播放优先开关。 */
    fun updateStrmDirectPlay(enabled: Boolean) {
        strmDirectPlay = enabled
        prefs?.edit()?.putBoolean(KEY_STRM_DIRECT_PLAY, enabled)?.apply()
    }

    /** 更新媒体服务器直连优先开关。 */
    fun updateDirectPlay(enabled: Boolean) {
        directPlay = enabled
        prefs?.edit()?.putBoolean(KEY_DIRECT_PLAY, enabled)?.apply()
    }

    /** 更新蓝光原盘总开关；关闭后所有蓝光检测与入口都不再启用。 */
    fun updateBlurayDiscEnabled(enabled: Boolean) {
        blurayDiscEnabled = enabled
        prefs?.edit()?.putBoolean(KEY_BLURAY_DISC_ENABLED, enabled)?.apply()
    }

    /** 播放信息面板宽度档位：`compact`（50%） / `standard`（60%） / `wide`（72%）。 */
    var infoPanelSize by mutableStateOf(prefs?.getString(KEY_INFO_PANEL_SIZE, "standard") ?: "standard")
        private set

    /** 播放信息面板字号密度：`small` / `standard` / `large`。 */
    var infoDensity by mutableStateOf(prefs?.getString(KEY_INFO_DENSITY, "standard") ?: "standard")
        private set

    /** 徽章样式：`image`（原版图形标） / `text`（文字胶囊） / `off`（不显示）。 */
    var infoBadgeStyle by mutableStateOf(prefs?.getString(KEY_INFO_BADGE_STYLE, "image") ?: "image")
        private set

    /** 实时数值变化时高亮一段时间，便于观察丢帧、码率抖动。 */
    var infoValueHighlight by mutableStateOf(prefs?.getBoolean(KEY_INFO_VALUE_HIGHLIGHT, true) ?: true)
        private set

    /** 数值变化高亮时长（毫秒）。 */
    var infoHighlightMs by mutableIntStateOf(prefs?.getInt(KEY_INFO_HIGHLIGHT_MS, 1000) ?: 1000)
        private set

    /** 面板背景不透明度（0 / 25 / 50 / 75 / 100）。 */
    var infoBackgroundOpacity by mutableIntStateOf(prefs?.getInt(KEY_INFO_BG_OPACITY, 75) ?: 75)
        private set

    /** 面板自动关闭秒数；0 表示不自动关闭。 */
    var infoAutoHideSeconds by mutableIntStateOf(prefs?.getInt(KEY_INFO_AUTO_HIDE, 0) ?: 0)
        private set

    /** 显示分组，逗号分隔：video / hdr / audio / realtime / bluray / system / file。 */
    var infoSections by mutableStateOf(
        prefs?.getString(KEY_INFO_SECTIONS, DEFAULT_INFO_SECTIONS) ?: DEFAULT_INFO_SECTIONS,
    )
        private set

    /** 是否在播放器「更多」菜单显示入口。 */
    var infoMenuEnabled by mutableStateOf(prefs?.getBoolean(KEY_INFO_MENU_ENABLED, true) ?: true)
        private set

    /** 开播徽章（codec splash）总开关。 */
    var infoSplashEnabled by mutableStateOf(prefs?.getBoolean(KEY_INFO_SPLASH_ENABLED, true) ?: true)
        private set

    /** 开播徽章位置：`top_end` / `top_start` / `bottom_end` / `bottom_start`。 */
    var infoSplashPosition by mutableStateOf(
        prefs?.getString(KEY_INFO_SPLASH_POSITION, "top_end") ?: "top_end",
    )
        private set

    /** 开播徽章强调色：`theme`（跟随主题） / `white` / `cyan` / `gold`。 */
    var infoSplashColor by mutableStateOf(
        prefs?.getString(KEY_INFO_SPLASH_COLOR, "theme") ?: "theme",
    )
        private set

    /** 开播徽章停留秒数。 */
    var infoSplashSeconds by mutableIntStateOf(prefs?.getInt(KEY_INFO_SPLASH_SECONDS, 4) ?: 4)
        private set

    /** 更新播放信息面板宽度档位。 */
    fun updateInfoPanelSize(size: String) {
        val normalized = if (size in setOf("compact", "standard", "wide")) size else "standard"
        infoPanelSize = normalized
        prefs?.edit()?.putString(KEY_INFO_PANEL_SIZE, normalized)?.apply()
    }

    /** 更新播放信息面板字号密度。 */
    fun updateInfoDensity(density: String) {
        val normalized = if (density in setOf("small", "standard", "large")) density else "standard"
        infoDensity = normalized
        prefs?.edit()?.putString(KEY_INFO_DENSITY, normalized)?.apply()
    }

    /** 更新徽章样式。 */
    fun updateInfoBadgeStyle(style: String) {
        val normalized = if (style in setOf("image", "text", "off")) style else "image"
        infoBadgeStyle = normalized
        prefs?.edit()?.putString(KEY_INFO_BADGE_STYLE, normalized)?.apply()
    }

    /** 更新数值变化高亮开关与时长。 */
    fun updateInfoValueHighlight(enabled: Boolean, highlightMs: Int = infoHighlightMs) {
        infoValueHighlight = enabled
        infoHighlightMs = highlightMs.coerceIn(300, 3000)
        prefs?.edit()
            ?.putBoolean(KEY_INFO_VALUE_HIGHLIGHT, enabled)
            ?.putInt(KEY_INFO_HIGHLIGHT_MS, infoHighlightMs)
            ?.apply()
    }

    /** 更新面板背景不透明度（0~100）。 */
    fun updateInfoBackgroundOpacity(opacity: Int) {
        val clamped = opacity.coerceIn(0, 100)
        infoBackgroundOpacity = clamped
        prefs?.edit()?.putInt(KEY_INFO_BG_OPACITY, clamped)?.apply()
    }

    /** 更新面板自动关闭秒数；0 表示不自动关闭。 */
    fun updateInfoAutoHideSeconds(seconds: Int) {
        val clamped = seconds.coerceIn(0, 10)
        infoAutoHideSeconds = clamped
        prefs?.edit()?.putInt(KEY_INFO_AUTO_HIDE, clamped)?.apply()
    }

    /** 更新显示分组集合。 */
    fun updateInfoSection(key: String, enabled: Boolean) {
        val current = infoSections.split(',').map { it.trim() }.filter { it.isNotBlank() }.toMutableSet()
        if (enabled) current += key else current -= key
        val normalized = INFO_SECTION_ORDER.filter { it in current }.joinToString(",")
        infoSections = normalized
        prefs?.edit()?.putString(KEY_INFO_SECTIONS, normalized)?.apply()
    }

    /** 更新「更多」菜单入口开关。 */
    fun updateInfoMenuEnabled(enabled: Boolean) {
        infoMenuEnabled = enabled
        prefs?.edit()?.putBoolean(KEY_INFO_MENU_ENABLED, enabled)?.apply()
    }

    /** 更新开播徽章开关。 */
    fun updateInfoSplashEnabled(enabled: Boolean) {
        infoSplashEnabled = enabled
        prefs?.edit()?.putBoolean(KEY_INFO_SPLASH_ENABLED, enabled)?.apply()
    }

    /** 更新开播徽章位置。 */
    fun updateInfoSplashPosition(position: String) {
        val normalized = if (position in setOf("top_end", "top_start", "bottom_end", "bottom_start")) {
            position
        } else {
            "top_end"
        }
        infoSplashPosition = normalized
        prefs?.edit()?.putString(KEY_INFO_SPLASH_POSITION, normalized)?.apply()
    }

    /** 更新开播徽章强调色。 */
    fun updateInfoSplashColor(color: String) {
        val normalized = if (color in setOf("theme", "white", "cyan", "gold")) color else "theme"
        infoSplashColor = normalized
        prefs?.edit()?.putString(KEY_INFO_SPLASH_COLOR, normalized)?.apply()
    }

    /** 更新开播徽章停留秒数。 */
    fun updateInfoSplashSeconds(seconds: Int) {
        val clamped = seconds.coerceIn(2, 10)
        infoSplashSeconds = clamped
        prefs?.edit()?.putInt(KEY_INFO_SPLASH_SECONDS, clamped)?.apply()
    }

    /** 设置页与播放器使用不同的实例，打开面板前从磁盘同步一次面板相关配置。 */
    fun reloadInfoSettings() {
        val p = prefs ?: return
        infoPanelSize = p.getString(KEY_INFO_PANEL_SIZE, "standard") ?: "standard"
        infoDensity = p.getString(KEY_INFO_DENSITY, "standard") ?: "standard"
        infoBadgeStyle = p.getString(KEY_INFO_BADGE_STYLE, "image") ?: "image"
        infoValueHighlight = p.getBoolean(KEY_INFO_VALUE_HIGHLIGHT, true)
        infoHighlightMs = p.getInt(KEY_INFO_HIGHLIGHT_MS, 1000)
        infoBackgroundOpacity = p.getInt(KEY_INFO_BG_OPACITY, 75)
        infoAutoHideSeconds = p.getInt(KEY_INFO_AUTO_HIDE, 0)
        infoSections = p.getString(KEY_INFO_SECTIONS, DEFAULT_INFO_SECTIONS) ?: DEFAULT_INFO_SECTIONS
        infoMenuEnabled = p.getBoolean(KEY_INFO_MENU_ENABLED, true)
        infoSplashEnabled = p.getBoolean(KEY_INFO_SPLASH_ENABLED, true)
        infoSplashPosition = p.getString(KEY_INFO_SPLASH_POSITION, "top_end") ?: "top_end"
        infoSplashColor = p.getString(KEY_INFO_SPLASH_COLOR, "theme") ?: "theme"
        infoSplashSeconds = p.getInt(KEY_INFO_SPLASH_SECONDS, 4)
    }

    /** 播放信息面板设置摘要，用于二级页副标题。 */
    val infoSummaryText: String
        get() {
            val sizeLabel = when (infoPanelSize) {
                "compact" -> "紧凑"
                "wide" -> "宽敞"
                else -> "标准"
            }
            val badgeLabel = when (infoBadgeStyle) {
                "text" -> "文字标"
                "off" -> "无徽章"
                else -> "图形标"
            }
            val count = infoSections.split(',').count { it.isNotBlank() }
            return "$sizeLabel · $badgeLabel · $count 项显示"
        }

    /** 以当前实例语言显示默认画质，倍速沿用原格式。 */
    fun summaryText(strings: MoviePilotStrings): String {
        val spdText = if (defaultSpeed % 1f == 0f) String.format("%.1fx", defaultSpeed) else "${defaultSpeed}x"
        return "${strings.text(defaultQuality)} · $spdText"
    }

    companion object {
        const val PREFS_NAME = "mp_playback_prefs_v1"
        const val KEY_PLAYER_ENGINE = "player_engine"
        const val KEY_DECODE_MODE = "decode_mode"
        const val KEY_BUFFER_PROFILE = "buffer_profile"
        const val KEY_MATCH_FRAME_RATE = "match_frame_rate"
        const val KEY_HDMI_PASSTHROUGH = "hdmi_passthrough"
        const val KEY_AUDIO_NIGHT_MODE = "audio_night_mode"
        const val KEY_IGNORE_ASS_STYLE = "ignore_ass_style"
        const val KEY_SUBTITLE_SCALE = "subtitle_scale"
        const val KEY_DEFAULT_EXTERNAL_PLAYER = "default_external_player"
        const val KEY_EXTERNAL_PLAYER_COMPONENT = "external_player_component"
        const val KEY_EXTERNAL_PLAYER_LABEL = "external_player_label"
        const val KEY_HW_DECODE = "hw_decode"
        const val KEY_AUTO_PIP = "auto_pip"
        const val KEY_QUALITY = "default_quality"
        const val KEY_SPEED = "default_speed"
        const val KEY_RESIZE_MODE = "default_resize_mode"
        const val KEY_PREFER_CHINESE_SUB = "prefer_chinese_sub"
        const val KEY_CELLULAR_WARN = "cellular_warn"
        const val KEY_KEEP_MUSIC_MINI_BAR = "keep_music_mini_bar"
        const val KEY_STRM_DIRECT_PLAY = "strm_direct_play"
        const val KEY_DIRECT_PLAY = "server_direct_play"
        const val KEY_BLURAY_DISC_ENABLED = "bluray_disc_enabled"
        const val KEY_INFO_PANEL_SIZE = "playback_info_panel_size"
        const val KEY_INFO_DENSITY = "playback_info_density"
        const val KEY_INFO_BADGE_STYLE = "playback_info_badge_style"
        const val KEY_INFO_VALUE_HIGHLIGHT = "playback_info_value_highlight"
        const val KEY_INFO_HIGHLIGHT_MS = "playback_info_highlight_ms"
        const val KEY_INFO_BG_OPACITY = "playback_info_bg_opacity"
        const val KEY_INFO_AUTO_HIDE = "playback_info_auto_hide"
        const val KEY_INFO_SECTIONS = "playback_info_sections"
        const val KEY_INFO_MENU_ENABLED = "playback_info_menu_enabled"
        const val KEY_INFO_SPLASH_ENABLED = "playback_info_splash_enabled"
        const val KEY_INFO_SPLASH_POSITION = "playback_info_splash_position"
        const val KEY_INFO_SPLASH_COLOR = "playback_info_splash_color"
        const val KEY_INFO_SPLASH_SECONDS = "playback_info_splash_seconds"
        const val DEFAULT_INFO_SECTIONS = "video,hdr,audio,realtime,bluray,system,file"
        val INFO_SECTION_ORDER = listOf("video", "hdr", "audio", "realtime", "bluray", "system", "file")
    }
}

fun resolveMoviePilotColors(
    isDark: Boolean,
    store: NativeAppearanceStore,
    dynamicScheme: ColorScheme? = null,
): MoviePilotColors {
    val s = GeneratedDesignTokens.Semantic
    val preset = store.currentPreset
    val tone = if (isDark) preset.dark else preset.light

    val resolvedPrimary = dynamicScheme?.primary ?: tone.primary
    val resolvedOnPrimary = dynamicScheme?.onPrimary ?: tone.onPrimary
    val resolvedPrimaryContainer = dynamicScheme?.primaryContainer ?: tone.primaryContainer
    val resolvedOnPrimaryContainer = dynamicScheme?.onPrimaryContainer ?: tone.onPrimaryContainer

    val baseBg = if (isDark && store.pureBlackDark) {
        Color(0xFF000000)
    } else {
        dynamicScheme?.background ?: tone.canvas
    }
    val surfLow = if (isDark && store.pureBlackDark) {
        Color(0xFF10131A)
    } else {
        dynamicScheme?.surfaceContainerLow ?: tone.surfaceLow
    }
    val surfMid = if (isDark && store.pureBlackDark) {
        Color(0xFF161A23)
    } else {
        dynamicScheme?.surfaceContainer ?: tone.surface
    }
    val surfHigh = if (isDark && store.pureBlackDark) {
        Color(0xFF1F2533)
    } else {
        dynamicScheme?.surfaceContainerHigh ?: tone.surfaceHigh
    }

    val headerTint = if (dynamicScheme != null) {
        if (isDark) dynamicScheme.primaryContainer.copy(alpha = 0.58f).compositeOver(baseBg)
        else dynamicScheme.primaryContainer
    } else {
        tone.headerTint
    }
    val headerTitle = dynamicScheme?.primary ?: tone.headerTitle
    val headerBtnBg = if (dynamicScheme != null) {
        if (isDark) dynamicScheme.primaryContainer else dynamicScheme.primary.copy(alpha = 0.16f).compositeOver(headerTint)
    } else {
        tone.headerButtonBg
    }
    val headerBtnFg = dynamicScheme?.onPrimaryContainer ?: tone.headerButtonFg

    val playerTint = if (dynamicScheme != null) {
        if (isDark) dynamicScheme.tertiaryContainer.copy(alpha = 0.72f).compositeOver(Color(0xFF160F18))
        else dynamicScheme.tertiary.copy(alpha = 0.85f).compositeOver(Color(0xFF281322))
    } else {
        tone.playerTint
    }
    val playerAccent = if (dynamicScheme != null) {
        if (isDark) dynamicScheme.onTertiaryContainer else dynamicScheme.tertiaryContainer
    } else {
        tone.playerAccent
    }
    val playerOnAccent = playerAccent.contrastingForeground()
    val defaultDarkMuted = when (preset.id) {
        ExpressivePalettes.WarmTerracotta.id -> Color(0xFFB3A697)
        ExpressivePalettes.BerryVelvet.id -> Color(0xFFB69DAA)
        else -> Color(0xFF98A3BA)
    }
    val resolvedTextMuted = if (isDark) {
        ensureMinContrast(
            foreground = dynamicScheme?.outline ?: defaultDarkMuted,
            background = surfHigh,
            fallback = defaultDarkMuted,
            minRatio = 4.5f,
        )
    } else {
        ensureMinContrast(
            foreground = Color(0xFF535C72),
            background = surfHigh,
            fallback = Color(0xFF475066),
            minRatio = 4.5f,
        )
    }

    return MoviePilotColors(
        isDark = isDark,
        accent = resolvedPrimary,
        palette = listOf(baseBg, surfLow, surfMid, baseBg),
        textPrimary = dynamicScheme?.onSurface ?: if (isDark) Color(0xFFF0F2F8) else Color(0xFF121622),
        textSecondary = dynamicScheme?.onSurfaceVariant ?: if (isDark) Color(0xFFB3BCCF) else Color(0xFF4B556B),
        textMuted = resolvedTextMuted,
        success = s.success.resolve(isDark),
        warning = s.warning.resolve(isDark),
        danger = dynamicScheme?.error ?: s.danger.resolve(isDark),
        info = s.info.resolve(isDark),
        brand = dynamicScheme?.tertiary ?: resolvedPrimary,
        pink = dynamicScheme?.secondary ?: tone.secondary,
        cyan = s.cyan.resolve(isDark),
        chipFill = surfHigh,
        chipBorder = dynamicScheme?.outlineVariant ?: tone.outline.copy(alpha = 0.55f),
        borderSubtle = if (isDark) Color(0xFF5E6A85) else Color(0xFF838FA8),
        chipText = dynamicScheme?.onSurface ?: if (isDark) Color(0xFFEAF0FA) else Color(0xFF161C2C),
        badgeFill = dynamicScheme?.secondaryContainer ?: tone.secondaryContainer,
        fieldFill = dynamicScheme?.surfaceContainerHighest ?: surfHigh,
        fieldBorder = dynamicScheme?.outlineVariant ?: tone.outline,
        divider = (dynamicScheme?.outlineVariant ?: tone.divider).copy(alpha = 0.75f),
        primaryButtonBg = resolvedPrimary,
        primaryButtonFg = resolvedOnPrimary,
        solidSurface = baseBg,
        surfaceContainerLow = surfLow,
        surfaceContainer = surfMid,
        surfaceContainerHigh = surfHigh,
        activeIndicator = dynamicScheme?.secondaryContainer ?: tone.secondaryContainer,
        headerTint = headerTint,
        headerTitle = headerTitle,
        headerButtonBg = headerBtnBg,
        headerButtonFg = headerBtnFg,
        sheetSurface = baseBg,
        cardRadiusDp = store.cornerStyle.cardDp,
        sheetRadiusDp = store.cornerStyle.sheetDp,
        navBarStyle = store.navBarStyle,
        playerTint = playerTint,
        playerAccent = playerAccent,
        playerOnAccent = playerOnAccent,
        playerDock = tone.playerDock,
        playerButtonBg = tone.playerButtonBg,
    )
}

/** 计算前景色与背景色的 WCAG 2.1 对比度比值（范围 1.0..21.0）。 */
fun contrastRatioBetween(foreground: Color, background: Color): Float {
    val l1 = foreground.luminance()
    val l2 = background.luminance()
    val lighter = maxOf(l1, l2)
    val darker = minOf(l1, l2)
    return (lighter + 0.05f) / (darker + 0.05f)
}

/** 校验前景色在指定底色上是否满足最低对比度要求，不满足时平滑回退到安全高对比色。 */
internal fun ensureMinContrast(
    foreground: Color,
    background: Color,
    fallback: Color,
    minRatio: Float = 4.5f,
): Color = if (contrastRatioBetween(foreground, background) >= minRatio) foreground else fallback

private fun Color.compositeOver(background: Color): Color {
    val a = alpha.coerceIn(0f, 1f)
    return Color(
        red = red * a + background.red * (1f - a),
        green = green * a + background.green * (1f - a),
        blue = blue * a + background.blue * (1f - a),
        alpha = 1f,
    )
}

/** MoviePilot Android Material 3 Expressive 原生主题包装器。 */
@Composable
fun MoviePilotTheme(
    appearanceStore: NativeAppearanceStore,
    content: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val systemDark = isSystemInDarkTheme()
    val isDark = when (appearanceStore.mode) {
        NativeAppearanceMode.Dark -> true
        NativeAppearanceMode.Light -> false
        NativeAppearanceMode.System -> systemDark
    }
    val dynamicScheme = if (appearanceStore.dynamicColorEnabled && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        if (isDark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
    } else {
        null
    }
    val colors = resolveMoviePilotColors(
        isDark = isDark,
        store = appearanceStore,
        dynamicScheme = dynamicScheme,
    )
    val tone = if (isDark) appearanceStore.currentPreset.dark else appearanceStore.currentPreset.light
    val materialScheme = if (dynamicScheme != null) {
        if (isDark && appearanceStore.pureBlackDark) {
            dynamicScheme.copy(
                background = Color.Black,
                surface = Color.Black,
                surfaceContainerLowest = Color.Black,
                surfaceContainerLow = colors.surfaceContainerLow,
                surfaceContainer = colors.surfaceContainer,
                surfaceContainerHigh = colors.surfaceContainerHigh,
            )
        } else {
            dynamicScheme
        }
    } else if (isDark) {
        darkColorScheme(
            primary = colors.accent,
            onPrimary = colors.primaryButtonFg,
            primaryContainer = tone.primaryContainer,
            onPrimaryContainer = tone.onPrimaryContainer,
            secondary = tone.secondary,
            onSecondary = tone.secondary.contrastingForeground(),
            secondaryContainer = tone.secondaryContainer,
            onSecondaryContainer = tone.onSecondaryContainer,
            tertiary = colors.brand,
            background = colors.solidSurface,
            onBackground = colors.textPrimary,
            surface = colors.solidSurface,
            onSurface = colors.textPrimary,
            surfaceVariant = colors.surfaceContainer,
            onSurfaceVariant = colors.textSecondary,
            surfaceContainerLowest = colors.solidSurface,
            surfaceContainerLow = colors.surfaceContainerLow,
            surfaceContainer = colors.surfaceContainer,
            surfaceContainerHigh = colors.surfaceContainerHigh,
            surfaceContainerHighest = colors.surfaceContainerHigh,
            outline = colors.fieldBorder,
            outlineVariant = colors.divider,
            error = colors.danger,
        )
    } else {
        lightColorScheme(
            primary = colors.accent,
            onPrimary = colors.primaryButtonFg,
            primaryContainer = tone.primaryContainer,
            onPrimaryContainer = tone.onPrimaryContainer,
            secondary = tone.secondary,
            onSecondary = Color.White,
            secondaryContainer = tone.secondaryContainer,
            onSecondaryContainer = tone.onSecondaryContainer,
            tertiary = colors.brand,
            background = colors.solidSurface,
            onBackground = colors.textPrimary,
            surface = colors.solidSurface,
            onSurface = colors.textPrimary,
            surfaceVariant = colors.surfaceContainer,
            onSurfaceVariant = colors.textSecondary,
            surfaceContainerLowest = colors.solidSurface,
            surfaceContainerLow = colors.surfaceContainerLow,
            surfaceContainer = colors.surfaceContainer,
            surfaceContainerHigh = colors.surfaceContainerHigh,
            surfaceContainerHighest = colors.surfaceContainerHigh,
            outline = colors.fieldBorder,
            outlineVariant = colors.divider,
            error = colors.danger,
        )
    }

    MaterialTheme(
        colorScheme = materialScheme,
        typography = MoviePilotTypography,
    ) {
        CompositionLocalProvider(
            LocalAppearanceStore provides appearanceStore,
            LocalMoviePilotColors provides colors,
            content = content,
        )
    }
}
