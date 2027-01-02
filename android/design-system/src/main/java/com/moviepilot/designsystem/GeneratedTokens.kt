// 自动生成自 shared/design-tokens/*.json，请勿手工修改；请运行 python3 tools/sync-all.py。
package com.moviepilot.designsystem

import androidx.compose.ui.graphics.Color

/** 预设背景渐变色板定义（深色与浅色 4 段色点）。 */
data class BackgroundPresetToken(
    val id: String,
    val titleZh: String,
    val titleEn: String,
    val darkStops: List<Color>,
    val lightStops: List<Color>,
)

/** 预设主题强调色定义（深浅色自适应）。 */
data class AccentPresetToken(
    val id: String,
    val titleZh: String,
    val titleEn: String,
    val color: Color,
    val hex: String,
    val lightColor: Color = color,
    val lightHex: String = hex,
) {
    /** 依据当前界面明暗选择强调色。 */
    fun resolve(isDark: Boolean): Color = if (isDark) color else lightColor
}

/** 自适应深浅色语义色对。 */
data class AdaptiveColorToken(
    val light: Color,
    val dark: Color,
) {
    fun resolve(isDark: Boolean): Color = if (isDark) dark else light
}

/** 三端同源视觉 Token（由 shared/design-tokens 单一事实源自动生成）。 */
object GeneratedDesignTokens {
    const val DEFAULT_MODE: String = "dark"
    const val DEFAULT_BACKGROUND_PRESET: String = "cinematic"
    const val DEFAULT_ACCENT_PRESET: String = "violet"
    const val CUSTOM_BG_START_HEX: String = "#30334A"
    const val CUSTOM_BG_MID_HEX: String = "#4A3B57"
    const val CUSTOM_BG_END_HEX: String = "#242E40"
    const val CUSTOM_ACCENT_HEX: String = "#9E7AF5"
    const val PANEL_CORNER_RADIUS_DP: Float = 24f
    const val PANEL_PADDING_DP: Float = 18f
    const val PANEL_BORDER_WIDTH_DP: Float = 0.7f
    const val SHEET_CORNER_RADIUS_DP: Float = 28f
    const val FLOATING_BAR_CORNER_RADIUS_DP: Float = 30f
    const val FLOATING_BAR_HEIGHT_DP: Float = 62f
    const val PLUS_ONE_BUTTON_SIZE_DP: Float = 56f
    const val POSTER_CORNER_RADIUS_DP: Float = 13f
    const val BANNER_CORNER_RADIUS_DP: Float = 15f
    const val ANDROID_WINDOW_BLUR_PX: Int = 48
    const val NAV_BAR_BLUR_DP: Float = 22f
    const val MARGIN_COMPACT_DP: Float = 20f
    const val MARGIN_WIDE_DP: Float = 24f
    const val MARGIN_EXPANDED_DP: Float = 28f
    const val BREAKPOINT_COMPACT_MAX_DP: Float = 600f
    const val BREAKPOINT_WIDE_DP: Float = 680f
    const val BREAKPOINT_CARD_TWO_COLUMN_DP: Float = 740f
    const val BREAKPOINT_TABLET_SPLIT_DP: Float = 840f
    const val BREAKPOINT_EXPANDED_DP: Float = 960f
    const val POSTER_ASPECT_RATIO: Float = 0.6666667f
    const val BANNER_ASPECT_RATIO: Float = 1.7777778f
    const val SQUARE_ASPECT_RATIO: Float = 1.0f
    const val COMPACT_COLLECTION_WIDTH_COMPACT_DP: Float = 164f
    const val COMPACT_COLLECTION_WIDTH_WIDE_DP: Float = 200f
    const val COMPACT_COLLECTION_WIDTH_EXPANDED_DP: Float = 220f
    const val DISCOVER_POSTER_WIDTH_COMPACT_DP: Float = 112f
    const val DISCOVER_POSTER_WIDTH_WIDE_DP: Float = 136f
    const val DISCOVER_POSTER_WIDTH_EXPANDED_DP: Float = 148f
    const val DISCOVER_POSTER_WIDTH_ACCESSIBILITY_COMPACT_DP: Float = 146f
    const val DISCOVER_POSTER_WIDTH_ACCESSIBILITY_WIDE_DP: Float = 168f
    const val DISCOVER_CARD_WIDTH_COMPACT_DP: Float = 238f
    const val DISCOVER_CARD_WIDTH_WIDE_DP: Float = 288f
    const val DISCOVER_CARD_WIDTH_EXPANDED_DP: Float = 316f
    const val DISCOVER_CARD_WIDTH_ACCESSIBILITY_COMPACT_DP: Float = 260f
    const val DISCOVER_CARD_WIDTH_ACCESSIBILITY_WIDE_DP: Float = 320f
    const val HERO_DISCOVER_PHONE_RATIO: Float = 0.67f
    const val HERO_DISCOVER_PHONE_MIN_DP: Float = 470f
    const val HERO_DISCOVER_PHONE_MAX_DP: Float = 640f
    const val HERO_DISCOVER_TABLET_PORTRAIT_RATIO: Float = 0.54f
    const val HERO_DISCOVER_TABLET_PORTRAIT_MIN_DP: Float = 480f
    const val HERO_DISCOVER_TABLET_PORTRAIT_MAX_DP: Float = 620f
    const val HERO_DISCOVER_TABLET_LANDSCAPE_RATIO: Float = 0.6f
    const val HERO_DISCOVER_TABLET_LANDSCAPE_MIN_DP: Float = 420f
    const val HERO_DISCOVER_TABLET_LANDSCAPE_MAX_DP: Float = 560f
    const val HERO_DETAIL_PHONE_RATIO: Float = 0.68f
    const val HERO_DETAIL_PHONE_MIN_DP: Float = 520f
    const val HERO_DETAIL_PHONE_MAX_DP: Float = 660f
    const val HERO_DETAIL_TABLET_PORTRAIT_RATIO: Float = 0.56f
    const val HERO_DETAIL_TABLET_PORTRAIT_MIN_DP: Float = 540f
    const val HERO_DETAIL_TABLET_PORTRAIT_MAX_DP: Float = 680f
    const val HERO_DETAIL_TABLET_LANDSCAPE_RATIO: Float = 0.62f
    const val HERO_DETAIL_TABLET_LANDSCAPE_MIN_DP: Float = 460f
    const val HERO_DETAIL_TABLET_LANDSCAPE_MAX_DP: Float = 600f
    const val AMBIENT_FPS: Int = 15

    val backgroundPresets: List<BackgroundPresetToken> = listOf(
        BackgroundPresetToken("cinematic", "星夜紫玫", "Starlit Violet", listOf(Color(0xFF30334A), Color(0xFF4A3B57), Color(0xFF57384A), Color(0xFF242E40)), listOf(Color(0xFFF0EDFC), Color(0xFFF5EBF7), Color(0xFFFAEDF2), Color(0xFFEBF0FC))),
        BackgroundPresetToken("ocean", "深海极光", "Ocean Aurora", listOf(Color(0xFF142947), Color(0xFF1A3D57), Color(0xFF1F4757), Color(0xFF122138)), listOf(Color(0xFFE6F2FC), Color(0xFFE8F7FA), Color(0xFFEDF5FC), Color(0xFFE3F0FA))),
        BackgroundPresetToken("forest", "静谧松林", "Quiet Forest", listOf(Color(0xFF1A3330), Color(0xFF244238), Color(0xFF2E4030), Color(0xFF142629)), listOf(Color(0xFFE8F7F2), Color(0xFFF0FAF0), Color(0xFFF2F7ED), Color(0xFFE6F2F0))),
        BackgroundPresetToken("amber", "暖阳琥珀", "Warm Amber", listOf(Color(0xFF3D2B26), Color(0xFF52362B), Color(0xFF472E33), Color(0xFF292129)), listOf(Color(0xFFFCF2E8), Color(0xFFFCEDE6), Color(0xFFFAF0ED), Color(0xFFF5EDEB))),
        BackgroundPresetToken("graphite", "极简石墨", "Minimal Graphite", listOf(Color(0xFF101218), Color(0xFF181B24), Color(0xFF151821), Color(0xFF0C0E14)), listOf(Color(0xFFF2F2F7), Color(0xFFEDF0F5), Color(0xFFF2F2F5), Color(0xFFE8EBF2))),
        BackgroundPresetToken("custom", "自定义", "Custom", listOf(Color(0xFF30334A), Color(0xFF4A3B57), Color(0xFF57384A), Color(0xFF242E40)), listOf(Color(0xFFF0EDFC), Color(0xFFF5EBF7), Color(0xFFFAEDF2), Color(0xFFEBF0FC))),
    )

    val accentPresets: List<AccentPresetToken> = listOf(
        AccentPresetToken("violet", "星耀紫", "Starlight Violet", Color(0xFF9E7AF5), "#9E7AF5", Color(0xFF6D44DC), "#6D44DC"),
        AccentPresetToken("azure", "极光蓝", "Aurora Azure", Color(0xFF47A3FA), "#47A3FA", Color(0xFF0E62C4), "#0E62C4"),
        AccentPresetToken("emerald", "翡翠绿", "Emerald Green", Color(0xFF3DC78F), "#3DC78F", Color(0xFF0D754A), "#0D754A"),
        AccentPresetToken("rose", "珊瑚粉", "Coral Rose", Color(0xFFEB6B9E), "#EB6B9E", Color(0xFFBD2661), "#BD2661"),
        AccentPresetToken("amber", "琥珀金", "Amber Gold", Color(0xFFF2A33D), "#F2A33D", Color(0xFF9E4E00), "#9E4E00"),
        AccentPresetToken("custom", "自定义", "Custom", Color(0xFF9E7AF5), "#9E7AF5", Color(0xFF6D44DC), "#6D44DC"),
    )

    object Semantic {
        val success = AdaptiveColorToken(light = Color(0xFF0E733B), dark = Color(0xFF75E6A3))
        val warning = AdaptiveColorToken(light = Color(0xFF9A5200), dark = Color(0xFFFFCC6B))
        val danger = AdaptiveColorToken(light = Color(0xFFC4202B), dark = Color(0xFFFF8A94))
        val info = AdaptiveColorToken(light = Color(0xFF1560BD), dark = Color(0xFF75C7FF))
        val brand = AdaptiveColorToken(light = Color(0xFF6638C7), dark = Color(0xFFD6BDFF))
        val pink = AdaptiveColorToken(light = Color(0xFFBA266D), dark = Color(0xFFF58FBD))
        val cyan = AdaptiveColorToken(light = Color(0xFF0A6C86), dark = Color(0xFF75D6E6))
        val chipFill = AdaptiveColorToken(light = Color(0x0E000000), dark = Color(0x17FFFFFF))
        val chipBorder = AdaptiveColorToken(light = Color(0x1C000000), dark = Color(0x26FFFFFF))
        val chipText = AdaptiveColorToken(light = Color(0xE0242424), dark = Color(0xDBFFFFFF))
        val badgeFill = AdaptiveColorToken(light = Color(0x0F000000), dark = Color(0x1AFFFFFF))
        val badgeMutedText = AdaptiveColorToken(light = Color(0xD1474747), dark = Color(0xADFFFFFF))
        val fieldFill = AdaptiveColorToken(light = Color(0x0E000000), dark = Color(0x17FFFFFF))
        val fieldBorder = AdaptiveColorToken(light = Color(0x1A000000), dark = Color(0x24FFFFFF))
        val primaryButtonBackground = AdaptiveColorToken(light = Color(0xFF1F1F29), dark = Color(0xF0FFFFFF))
        val primaryButtonForeground = AdaptiveColorToken(light = Color(0xFFFFFFFF), dark = Color(0xFF1F1A29))
        val divider = AdaptiveColorToken(light = Color(0x17000000), dark = Color(0x1CFFFFFF))
        val fallbackBackground = AdaptiveColorToken(light = Color(0xFFF0EDFC), dark = Color(0xFF29293B))
        val solidSurface = AdaptiveColorToken(light = Color(0xFFF7F7FC), dark = Color(0xFF473B52))
        val roseGlow = AdaptiveColorToken(light = Color(0x1AB36396), dark = Color(0x1AB36396))
    }

    /** 跨端统一字号阶梯（sp）。 */
    object Typography {
        const val DISPLAY_SP: Float = 32f
        const val DISPLAY_LINE_HEIGHT_SP: Float = 38f
        const val PAGETITLE_SP: Float = 26f
        const val PAGETITLE_LINE_HEIGHT_SP: Float = 32f
        const val PAGETITLE_COMPACT_SP: Float = 20f
        const val METRICTITLE_SP: Float = 22f
        const val METRICTITLE_LINE_HEIGHT_SP: Float = 28f
        const val SUBPAGETITLE_SP: Float = 20f
        const val SUBPAGETITLE_LINE_HEIGHT_SP: Float = 26f
        const val SUBPAGETITLE_COMPACT_SP: Float = 18f
        const val SHEETTITLE_SP: Float = 18f
        const val SHEETTITLE_LINE_HEIGHT_SP: Float = 24f
        const val SECTIONTITLE_SP: Float = 16f
        const val SECTIONTITLE_LINE_HEIGHT_SP: Float = 22f
        const val CARDTITLE_SP: Float = 15f
        const val CARDTITLE_LINE_HEIGHT_SP: Float = 20f
        const val BODY_SP: Float = 14f
        const val BODY_LINE_HEIGHT_SP: Float = 20f
        const val SUBHEAD_SP: Float = 13f
        const val SUBHEAD_LINE_HEIGHT_SP: Float = 18f
        const val CAPTION_SP: Float = 12f
        const val CAPTION_LINE_HEIGHT_SP: Float = 16f
        const val BADGE_SP: Float = 11f
        const val BADGE_LINE_HEIGHT_SP: Float = 14f
        const val MICRO_SP: Float = 10f
        const val MICRO_LINE_HEIGHT_SP: Float = 13f
    }

    /** 跨端统一核心控件尺寸与内边距（dp/sp）。 */
    object Controls {
        const val BADGE_FONT_SP: Float = 11f
        const val BADGE_LINE_HEIGHT_SP: Float = 14f
        const val BADGE_PAD_H_DP: Float = 7f
        const val BADGE_PAD_V_DP: Float = 2.5f
        const val BADGE_RADIUS_DP: Float = 8f
        const val BADGE_ICON_DP: Float = 13f
        const val FILTER_CHIP_FONT_SP: Float = 12f
        const val FILTER_CHIP_LINE_HEIGHT_SP: Float = 16f
        const val FILTER_CHIP_MIN_HEIGHT_DP: Float = 32f
        const val FILTER_CHIP_PAD_H_DP: Float = 11f
        const val FILTER_CHIP_PAD_V_DP: Float = 5f
        const val FILTER_CHIP_RADIUS_DP: Float = 16f
        const val FILTER_CHIP_ICON_DP: Float = 14f
        const val PILL_TAB_FONT_SP: Float = 13f
        const val PILL_TAB_MIN_HEIGHT_DP: Float = 38f
        const val PILL_TAB_COMPACT_HEIGHT_DP: Float = 34f
        const val PILL_TAB_PAD_H_DP: Float = 14f
        const val PILL_TAB_PAD_V_DP: Float = 7f
        const val SEGMENTED_FONT_SP: Float = 13f
        const val SEARCH_INPUT_FONT_SP: Float = 14f
        const val SEARCH_ACTION_FONT_SP: Float = 13f
        const val SEARCH_SCOPE_FONT_SP: Float = 12f
        const val SEARCH_ACTION_HEIGHT_DP: Float = 32f
        const val SEARCH_ICON_DP: Float = 16f
        const val NAV_LABEL_FONT_SP: Float = 11f
        const val NAV_COMPACT_LABEL_FONT_SP: Float = 10f
        const val HEADER_BTN_SIZE_DP: Float = 40f
        const val HEADER_BTN_COMPACT_SIZE_DP: Float = 36f
        const val HEADER_ICON_SIZE_DP: Float = 20f
        const val HEADER_ICON_COMPACT_SIZE_DP: Float = 18f
        const val FORM_SECTION_TITLE_SP: Float = 13f
        const val FORM_LABEL_SP: Float = 15f
        const val FORM_VALUE_SP: Float = 14f
        const val FORM_SUBTITLE_SP: Float = 12f
        const val FORM_FOOTER_SP: Float = 12f
    }

    val materialIcons: Map<String, String> = mapOf(
        "tab_discover" to "AutoAwesome",
        "tab_subscribe" to "Bookmark",
        "tab_explore" to "Explore",
        "tab_dashboard" to "AccountCircle",
        "tab_more" to "GridView",
        "tab_settings" to "Settings",
        "action_search" to "Search",
        "action_add" to "Add",
        "action_refresh" to "Refresh",
        "action_edit" to "Tune",
        "action_filter" to "FilterList",
        "menu_subscriptions" to "Subscriptions",
        "menu_calendar" to "CalendarMonth",
        "menu_resources" to "TravelExplore",
        "menu_downloads" to "Download",
        "menu_files" to "Folder",
        "menu_history" to "History",
        "menu_workflows" to "AccountTree",
        "menu_plugins" to "Extension",
        "feature_sites" to "Language",
        "feature_messages" to "Notifications",
        "feature_shortcuts" to "Bolt",
        "feature_agent" to "SmartToy",
        "feature_music" to "MusicNote",
        "feature_users" to "Group",
        "feature_appearance" to "Palette",
        "feature_system" to "Memory",
        "feature_medals" to "WorkspacePremium",
        "player_play" to "PlayArrow",
        "player_pause" to "Pause",
        "player_pip" to "PictureInPictureAlt",
        "player_lock" to "Lock",
        "player_unlock" to "LockOpen",
        "player_subtitles" to "ClosedCaption",
        "player_audio_track" to "GraphicEq",
        "player_aspect" to "AspectRatio",
        "player_speed" to "Speed",
        "mode_dark" to "DarkMode",
        "mode_light" to "LightMode",
        "mode_system" to "Contrast",
    )
}
