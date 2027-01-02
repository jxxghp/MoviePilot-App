#!/usr/bin/env python3
"""从 shared/design-tokens/*.json 生成 iOS Swift、Android Kotlin 与鸿蒙 ArkTS 视觉 Token 代码。"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def parse_hex_argb(hex_str: str) -> tuple[int, int, int, int]:
    """解析 #RRGGBB 或 #AARRGGBB 为 (a, r, g, b) 四元组（0..255）。"""
    cleaned = hex_str.strip().lstrip("#")
    if len(cleaned) == 6:
        a = 255
        r, g, b = int(cleaned[0:2], 16), int(cleaned[2:4], 16), int(cleaned[4:6], 16)
    elif len(cleaned) == 8:
        a = int(cleaned[0:2], 16)
        r, g, b = int(cleaned[2:4], 16), int(cleaned[4:6], 16), int(cleaned[6:8], 16)
    else:
        raise ValueError(f"非法颜色值：{hex_str!r}")
    return a, r, g, b


def hex_to_u32_argb(hex_str: str) -> str:
    a, r, g, b = parse_hex_argb(hex_str)
    return f"0x{a:02X}{r:02X}{g:02X}{b:02X}"


def hex_to_swift_rgba(hex_str: str) -> str:
    a, r, g, b = parse_hex_argb(hex_str)
    return f"UIColor(red: {r/255.0:.4f}, green: {g/255.0:.4f}, blue: {b/255.0:.4f}, alpha: {a/255.0:.4f})"


def hex_to_swift_color(hex_str: str) -> str:
    a, r, g, b = parse_hex_argb(hex_str)
    if a == 255:
        return f"Color(red: {r/255.0:.4f}, green: {g/255.0:.4f}, blue: {b/255.0:.4f})"
    return f"Color(red: {r/255.0:.4f}, green: {g/255.0:.4f}, blue: {b/255.0:.4f}).opacity({a/255.0:.4f})"


def generate_swift(palette: dict, surfaces: dict, layout: dict, icons: dict, typography: dict) -> str:
    """生成 iOS NativeDesignSystem/GeneratedTokens.swift。"""
    lines = [
        "// 自动生成自 shared/design-tokens/*.json，请勿手工修改；请运行 python3 tools/sync-all.py。",
        "import SwiftUI",
        "import UIKit",
        "",
        "/// 三端同源视觉 Token（由 shared/design-tokens 单一事实源自动生成）。",
        "enum GeneratedDesignTokens {",
        "  /// 背景流光色板（深色/浅色四段色点）。",
        "  enum BackgroundStops {",
    ]
    for preset in palette["backgroundPresets"]:
        pid = preset["id"]
        lines.append(f"    static let {pid}Dark: [Color] = [")
        for c in preset["darkStops"]:
            lines.append(f"      {hex_to_swift_color(c)},")
        lines.append("    ]")
        lines.append(f"    static let {pid}Light: [Color] = [")
        for c in preset["lightStops"]:
            lines.append(f"      {hex_to_swift_color(c)},")
        lines.append("    ]")
    lines.append("  }")
    lines.append("")
    lines.append("  /// 主题强调前景色（深浅色自适应以满足 WCAG AA 对比度）。")
    lines.append("  enum Accents {")
    for acc in palette["accentPresets"]:
        dark_hex = acc["hex"]
        light_hex = acc.get("lightHex", dark_hex)
        if light_hex != dark_hex:
            lines.append(f"    static let {acc['id']} = Color(")
            lines.append("      uiColor: UIColor {")
            lines.append("        $0.userInterfaceStyle == .dark")
            lines.append(f"          ? {hex_to_swift_rgba(dark_hex)}")
            lines.append(f"          : {hex_to_swift_rgba(light_hex)}")
            lines.append("      }")
            lines.append("    )")
        else:
            lines.append(f"    static let {acc['id']} = {hex_to_swift_color(dark_hex)}")
    lines.append("  }")
    lines.append("")
    lines.append("  /// 自适应语义状态色。")
    lines.append("  enum Semantic {")
    for key, pair in palette["semantic"].items():
        lines.append(f"    static let {key} = Color(")
        lines.append("      uiColor: UIColor {")
        lines.append("        $0.userInterfaceStyle == .dark")
        lines.append(f"          ? {hex_to_swift_rgba(pair['dark'])}")
        lines.append(f"          : {hex_to_swift_rgba(pair['light'])}")
        lines.append("      }")
        lines.append("    )")
    lines.append("  }")
    lines.append("")
    lines.append("  /// 玻璃面板与布局圆角/边距常量。")
    lines.append("  enum Metrics {")
    lines.append(f"    static let panelCornerRadius: CGFloat = {surfaces['panel']['cornerRadius']}")
    lines.append(f"    static let panelDefaultPadding: CGFloat = {surfaces['panel']['defaultPadding']}")
    lines.append(f"    static let panelBorderWidth: CGFloat = {surfaces['panel']['borderWidth']}")
    lines.append(f"    static let sheetCornerRadius: CGFloat = {surfaces['sheet']['cornerRadius']}")
    lines.append(
        f"    static let floatingBarCornerRadius: CGFloat = {surfaces['navigation']['floatingBarCornerRadius']}"
    )
    lines.append(f"    static let floatingBarHeight: CGFloat = {surfaces['navigation']['floatingBarHeight']}")
    lines.append(f"    static let plusOneButtonSize: CGFloat = {surfaces['navigation']['plusOneButtonSize']}")
    lines.append(f"    static let posterCornerRadius: CGFloat = {layout['cards']['posterCornerRadius']}")
    lines.append(f"    static let bannerCornerRadius: CGFloat = {layout['cards']['bannerCornerRadius']}")
    lines.append(f"    static let marginCompact: CGFloat = {layout['margins']['compact']}")
    lines.append(f"    static let marginWide: CGFloat = {layout['margins']['wide']}")
    lines.append(f"    static let marginExpanded: CGFloat = {layout['margins']['expanded']}")
    lines.append(f"    static let breakpointCompactMax: CGFloat = {layout['breakpoints']['compactMax']}")
    lines.append(f"    static let breakpointWideCanvas: CGFloat = {layout['breakpoints']['wideCanvas']}")
    lines.append(f"    static let breakpointCardTwoColumn: CGFloat = {layout['breakpoints']['cardTwoColumn']}")
    lines.append(f"    static let breakpointTabletSplit: CGFloat = {layout['breakpoints']['tabletSplit']}")
    lines.append(f"    static let breakpointExpandedCanvas: CGFloat = {layout['breakpoints']['expandedCanvas']}")
    lines.append(f"    static let posterAspectRatio: CGFloat = {layout['grid']['posterAspectRatio']}")
    lines.append(f"    static let bannerAspectRatio: CGFloat = {layout['grid']['bannerAspectRatio']}")
    lines.append(f"    static let squareAspectRatio: CGFloat = {layout['grid']['squareAspectRatio']}")
    compact_collection = layout["cards"]["compactCollectionWidth"]
    lines.append(f"    static let compactCollectionWidthCompact: CGFloat = {compact_collection['compact']}")
    lines.append(f"    static let compactCollectionWidthWide: CGFloat = {compact_collection['wide']}")
    lines.append(f"    static let compactCollectionWidthExpanded: CGFloat = {compact_collection['expanded']}")
    discover_poster = layout["cards"]["discoverPosterWidth"]
    lines.append(f"    static let discoverPosterWidthCompact: CGFloat = {discover_poster['compact']}")
    lines.append(f"    static let discoverPosterWidthWide: CGFloat = {discover_poster['wide']}")
    lines.append(f"    static let discoverPosterWidthExpanded: CGFloat = {discover_poster['expanded']}")
    lines.append(
        f"    static let discoverPosterWidthAccessibilityCompact: CGFloat = {discover_poster['accessibilityCompact']}"
    )
    lines.append(
        f"    static let discoverPosterWidthAccessibilityWide: CGFloat = {discover_poster['accessibilityWide']}"
    )
    discover_card = layout["cards"]["discoverCardWidth"]
    lines.append(f"    static let discoverCardWidthCompact: CGFloat = {discover_card['compact']}")
    lines.append(f"    static let discoverCardWidthWide: CGFloat = {discover_card['wide']}")
    lines.append(f"    static let discoverCardWidthExpanded: CGFloat = {discover_card['expanded']}")
    lines.append(
        f"    static let discoverCardWidthAccessibilityCompact: CGFloat = {discover_card['accessibilityCompact']}"
    )
    lines.append(
        f"    static let discoverCardWidthAccessibilityWide: CGFloat = {discover_card['accessibilityWide']}"
    )
    hero_discover = layout["hero"]["discover"]
    lines.append(f"    static let heroDiscoverPhoneRatio: CGFloat = {hero_discover['phoneRatio']}")
    lines.append(f"    static let heroDiscoverPhoneMin: CGFloat = {hero_discover['phoneMin']}")
    lines.append(f"    static let heroDiscoverPhoneMax: CGFloat = {hero_discover['phoneMax']}")
    lines.append(
        f"    static let heroDiscoverTabletPortraitRatio: CGFloat = {hero_discover['tabletPortraitRatio']}"
    )
    lines.append(
        f"    static let heroDiscoverTabletPortraitMin: CGFloat = {hero_discover['tabletPortraitMin']}"
    )
    lines.append(
        f"    static let heroDiscoverTabletPortraitMax: CGFloat = {hero_discover['tabletPortraitMax']}"
    )
    lines.append(
        f"    static let heroDiscoverTabletLandscapeRatio: CGFloat = {hero_discover['tabletLandscapeRatio']}"
    )
    lines.append(
        f"    static let heroDiscoverTabletLandscapeMin: CGFloat = {hero_discover['tabletLandscapeMin']}"
    )
    lines.append(
        f"    static let heroDiscoverTabletLandscapeMax: CGFloat = {hero_discover['tabletLandscapeMax']}"
    )
    hero_detail = layout["hero"]["detail"]
    lines.append(f"    static let heroDetailPhoneRatio: CGFloat = {hero_detail['phoneRatio']}")
    lines.append(f"    static let heroDetailPhoneMin: CGFloat = {hero_detail['phoneMin']}")
    lines.append(f"    static let heroDetailPhoneMax: CGFloat = {hero_detail['phoneMax']}")
    lines.append(
        f"    static let heroDetailTabletPortraitRatio: CGFloat = {hero_detail['tabletPortraitRatio']}"
    )
    lines.append(
        f"    static let heroDetailTabletPortraitMin: CGFloat = {hero_detail['tabletPortraitMin']}"
    )
    lines.append(
        f"    static let heroDetailTabletPortraitMax: CGFloat = {hero_detail['tabletPortraitMax']}"
    )
    lines.append(
        f"    static let heroDetailTabletLandscapeRatio: CGFloat = {hero_detail['tabletLandscapeRatio']}"
    )
    lines.append(
        f"    static let heroDetailTabletLandscapeMin: CGFloat = {hero_detail['tabletLandscapeMin']}"
    )
    lines.append(
        f"    static let heroDetailTabletLandscapeMax: CGFloat = {hero_detail['tabletLandscapeMax']}"
    )
    lines.append(f"    static let ambientFps: Double = {surfaces['ambientGradient']['fps']}")
    lines.append("  }")
    lines.append("")
    lines.append("  /// 跨端统一排版字号阶梯（pt）。")
    lines.append("  enum Typography {")
    for role, spec in typography["scale"].items():
        lines.append(f"    static let {role}: CGFloat = {spec['size']}")
        if "compactSize" in spec:
            lines.append(f"    static let {role}Compact: CGFloat = {spec['compactSize']}")
    lines.append("  }")
    lines.append("")
    lines.append("  /// 跨端语义图标映射（SF Symbols）。")
    lines.append("  static let sfSymbols: [String: String] = [")
    for icon_id, mapping in icons["icons"].items():
        lines.append(f'    "{icon_id}": "{mapping["sf_symbol"]}",')
    lines.append("  ]")
    lines.append("}")
    lines.append("")
    return "\n".join(lines)


def generate_kotlin(palette: dict, surfaces: dict, layout: dict, icons: dict, typography: dict) -> str:
    """生成 Android design-system GeneratedTokens.kt。"""
    lines = [
        "// 自动生成自 shared/design-tokens/*.json，请勿手工修改；请运行 python3 tools/sync-all.py。",
        "package com.moviepilot.designsystem",
        "",
        "import androidx.compose.ui.graphics.Color",
        "",
        "/** 预设背景渐变色板定义（深色与浅色 4 段色点）。 */",
        "data class BackgroundPresetToken(",
        "    val id: String,",
        "    val titleZh: String,",
        "    val titleEn: String,",
        "    val darkStops: List<Color>,",
        "    val lightStops: List<Color>,",
        ")",
        "",
        "/** 预设主题强调色定义（深浅色自适应）。 */",
        "data class AccentPresetToken(",
        "    val id: String,",
        "    val titleZh: String,",
        "    val titleEn: String,",
        "    val color: Color,",
        "    val hex: String,",
        "    val lightColor: Color = color,",
        "    val lightHex: String = hex,",
        ") {",
        "    /** 依据当前界面明暗选择强调色。 */",
        "    fun resolve(isDark: Boolean): Color = if (isDark) color else lightColor",
        "}",
        "",
        "/** 自适应深浅色语义色对。 */",
        "data class AdaptiveColorToken(",
        "    val light: Color,",
        "    val dark: Color,",
        ") {",
        "    fun resolve(isDark: Boolean): Color = if (isDark) dark else light",
        "}",
        "",
        "/** 三端同源视觉 Token（由 shared/design-tokens 单一事实源自动生成）。 */",
        "object GeneratedDesignTokens {",
        f'    const val DEFAULT_MODE: String = "{palette["defaults"]["mode"]}"',
        f'    const val DEFAULT_BACKGROUND_PRESET: String = "{palette["defaults"]["backgroundPreset"]}"',
        f'    const val DEFAULT_ACCENT_PRESET: String = "{palette["defaults"]["accentPreset"]}"',
        f'    const val CUSTOM_BG_START_HEX: String = "{palette["defaults"]["customBackgroundStartHex"]}"',
        f'    const val CUSTOM_BG_MID_HEX: String = "{palette["defaults"]["customBackgroundMidHex"]}"',
        f'    const val CUSTOM_BG_END_HEX: String = "{palette["defaults"]["customBackgroundEndHex"]}"',
        f'    const val CUSTOM_ACCENT_HEX: String = "{palette["defaults"]["customAccentHex"]}"',
        f'    const val PANEL_CORNER_RADIUS_DP: Float = {surfaces["panel"]["cornerRadius"]}f',
        f'    const val PANEL_PADDING_DP: Float = {surfaces["panel"]["defaultPadding"]}f',
        f'    const val PANEL_BORDER_WIDTH_DP: Float = {surfaces["panel"]["borderWidth"]}f',
        f'    const val SHEET_CORNER_RADIUS_DP: Float = {surfaces["sheet"]["cornerRadius"]}f',
        f'    const val FLOATING_BAR_CORNER_RADIUS_DP: Float = {surfaces["navigation"]["floatingBarCornerRadius"]}f',
        f'    const val FLOATING_BAR_HEIGHT_DP: Float = {surfaces["navigation"]["floatingBarHeight"]}f',
        f'    const val PLUS_ONE_BUTTON_SIZE_DP: Float = {surfaces["navigation"]["plusOneButtonSize"]}f',
        f'    const val POSTER_CORNER_RADIUS_DP: Float = {layout["cards"]["posterCornerRadius"]}f',
        f'    const val BANNER_CORNER_RADIUS_DP: Float = {layout["cards"]["bannerCornerRadius"]}f',
        f'    const val ANDROID_WINDOW_BLUR_PX: Int = {surfaces["sheet"]["androidWindowBlurRadiusPx"]}',
        f'    const val NAV_BAR_BLUR_DP: Float = {surfaces["navigation"]["androidRenderEffectBlurDp"]}f',
        f'    const val MARGIN_COMPACT_DP: Float = {layout["margins"]["compact"]}f',
        f'    const val MARGIN_WIDE_DP: Float = {layout["margins"]["wide"]}f',
        f'    const val MARGIN_EXPANDED_DP: Float = {layout["margins"]["expanded"]}f',
        f'    const val BREAKPOINT_COMPACT_MAX_DP: Float = {layout["breakpoints"]["compactMax"]}f',
        f'    const val BREAKPOINT_WIDE_DP: Float = {layout["breakpoints"]["wideCanvas"]}f',
        f'    const val BREAKPOINT_CARD_TWO_COLUMN_DP: Float = {layout["breakpoints"]["cardTwoColumn"]}f',
        f'    const val BREAKPOINT_TABLET_SPLIT_DP: Float = {layout["breakpoints"]["tabletSplit"]}f',
        f'    const val BREAKPOINT_EXPANDED_DP: Float = {layout["breakpoints"]["expandedCanvas"]}f',
        f'    const val POSTER_ASPECT_RATIO: Float = {layout["grid"]["posterAspectRatio"]}f',
        f'    const val BANNER_ASPECT_RATIO: Float = {layout["grid"]["bannerAspectRatio"]}f',
        f'    const val SQUARE_ASPECT_RATIO: Float = {layout["grid"]["squareAspectRatio"]}f',
        f'    const val COMPACT_COLLECTION_WIDTH_COMPACT_DP: Float = {layout["cards"]["compactCollectionWidth"]["compact"]}f',
        f'    const val COMPACT_COLLECTION_WIDTH_WIDE_DP: Float = {layout["cards"]["compactCollectionWidth"]["wide"]}f',
        f'    const val COMPACT_COLLECTION_WIDTH_EXPANDED_DP: Float = {layout["cards"]["compactCollectionWidth"]["expanded"]}f',
        f'    const val DISCOVER_POSTER_WIDTH_COMPACT_DP: Float = {layout["cards"]["discoverPosterWidth"]["compact"]}f',
        f'    const val DISCOVER_POSTER_WIDTH_WIDE_DP: Float = {layout["cards"]["discoverPosterWidth"]["wide"]}f',
        f'    const val DISCOVER_POSTER_WIDTH_EXPANDED_DP: Float = {layout["cards"]["discoverPosterWidth"]["expanded"]}f',
        f'    const val DISCOVER_POSTER_WIDTH_ACCESSIBILITY_COMPACT_DP: Float = {layout["cards"]["discoverPosterWidth"]["accessibilityCompact"]}f',
        f'    const val DISCOVER_POSTER_WIDTH_ACCESSIBILITY_WIDE_DP: Float = {layout["cards"]["discoverPosterWidth"]["accessibilityWide"]}f',
        f'    const val DISCOVER_CARD_WIDTH_COMPACT_DP: Float = {layout["cards"]["discoverCardWidth"]["compact"]}f',
        f'    const val DISCOVER_CARD_WIDTH_WIDE_DP: Float = {layout["cards"]["discoverCardWidth"]["wide"]}f',
        f'    const val DISCOVER_CARD_WIDTH_EXPANDED_DP: Float = {layout["cards"]["discoverCardWidth"]["expanded"]}f',
        f'    const val DISCOVER_CARD_WIDTH_ACCESSIBILITY_COMPACT_DP: Float = {layout["cards"]["discoverCardWidth"]["accessibilityCompact"]}f',
        f'    const val DISCOVER_CARD_WIDTH_ACCESSIBILITY_WIDE_DP: Float = {layout["cards"]["discoverCardWidth"]["accessibilityWide"]}f',
        f'    const val HERO_DISCOVER_PHONE_RATIO: Float = {layout["hero"]["discover"]["phoneRatio"]}f',
        f'    const val HERO_DISCOVER_PHONE_MIN_DP: Float = {layout["hero"]["discover"]["phoneMin"]}f',
        f'    const val HERO_DISCOVER_PHONE_MAX_DP: Float = {layout["hero"]["discover"]["phoneMax"]}f',
        f'    const val HERO_DISCOVER_TABLET_PORTRAIT_RATIO: Float = {layout["hero"]["discover"]["tabletPortraitRatio"]}f',
        f'    const val HERO_DISCOVER_TABLET_PORTRAIT_MIN_DP: Float = {layout["hero"]["discover"]["tabletPortraitMin"]}f',
        f'    const val HERO_DISCOVER_TABLET_PORTRAIT_MAX_DP: Float = {layout["hero"]["discover"]["tabletPortraitMax"]}f',
        f'    const val HERO_DISCOVER_TABLET_LANDSCAPE_RATIO: Float = {layout["hero"]["discover"]["tabletLandscapeRatio"]}f',
        f'    const val HERO_DISCOVER_TABLET_LANDSCAPE_MIN_DP: Float = {layout["hero"]["discover"]["tabletLandscapeMin"]}f',
        f'    const val HERO_DISCOVER_TABLET_LANDSCAPE_MAX_DP: Float = {layout["hero"]["discover"]["tabletLandscapeMax"]}f',
        f'    const val HERO_DETAIL_PHONE_RATIO: Float = {layout["hero"]["detail"]["phoneRatio"]}f',
        f'    const val HERO_DETAIL_PHONE_MIN_DP: Float = {layout["hero"]["detail"]["phoneMin"]}f',
        f'    const val HERO_DETAIL_PHONE_MAX_DP: Float = {layout["hero"]["detail"]["phoneMax"]}f',
        f'    const val HERO_DETAIL_TABLET_PORTRAIT_RATIO: Float = {layout["hero"]["detail"]["tabletPortraitRatio"]}f',
        f'    const val HERO_DETAIL_TABLET_PORTRAIT_MIN_DP: Float = {layout["hero"]["detail"]["tabletPortraitMin"]}f',
        f'    const val HERO_DETAIL_TABLET_PORTRAIT_MAX_DP: Float = {layout["hero"]["detail"]["tabletPortraitMax"]}f',
        f'    const val HERO_DETAIL_TABLET_LANDSCAPE_RATIO: Float = {layout["hero"]["detail"]["tabletLandscapeRatio"]}f',
        f'    const val HERO_DETAIL_TABLET_LANDSCAPE_MIN_DP: Float = {layout["hero"]["detail"]["tabletLandscapeMin"]}f',
        f'    const val HERO_DETAIL_TABLET_LANDSCAPE_MAX_DP: Float = {layout["hero"]["detail"]["tabletLandscapeMax"]}f',
        f'    const val AMBIENT_FPS: Int = {surfaces["ambientGradient"]["fps"]}',
        "",
        "    val backgroundPresets: List<BackgroundPresetToken> = listOf(",
    ]
    for preset in palette["backgroundPresets"]:
        dark_list = ", ".join(f"Color({hex_to_u32_argb(c)})" for c in preset["darkStops"])
        light_list = ", ".join(f"Color({hex_to_u32_argb(c)})" for c in preset["lightStops"])
        lines.append(
            f'        BackgroundPresetToken("{preset["id"]}", "{preset["titleZh"]}", "{preset["titleEn"]}", listOf({dark_list}), listOf({light_list})),'
        )
    lines.append("    )")
    lines.append("")
    lines.append("    val accentPresets: List<AccentPresetToken> = listOf(")
    for acc in palette["accentPresets"]:
        light_hex = acc.get("lightHex", acc["hex"])
        lines.append(
            f'        AccentPresetToken("{acc["id"]}", "{acc["titleZh"]}", "{acc["titleEn"]}", Color({hex_to_u32_argb(acc["hex"])}), "{acc["hex"]}", Color({hex_to_u32_argb(light_hex)}), "{light_hex}"),'
        )
    lines.append("    )")
    lines.append("")
    lines.append("    object Semantic {")
    for key, pair in palette["semantic"].items():
        lines.append(
            f"        val {key} = AdaptiveColorToken(light = Color({hex_to_u32_argb(pair['light'])}), dark = Color({hex_to_u32_argb(pair['dark'])}))"
        )
    lines.append("    }")
    lines.append("")
    lines.append("    /** 跨端统一字号阶梯（sp）。 */")
    lines.append("    object Typography {")
    for role, spec in typography["scale"].items():
        lines.append(f"        const val {role.upper()}_SP: Float = {spec['size']}f")
        lines.append(f"        const val {role.upper()}_LINE_HEIGHT_SP: Float = {spec['lineHeight']}f")
        if "compactSize" in spec:
            lines.append(f"        const val {role.upper()}_COMPACT_SP: Float = {spec['compactSize']}f")
    lines.append("    }")
    lines.append("")
    lines.append("    /** 跨端统一核心控件尺寸与内边距（dp/sp）。 */")
    lines.append("    object Controls {")
    controls = typography["controls"]
    lines.append(f"        const val BADGE_FONT_SP: Float = {controls['badge']['fontSize']}f")
    lines.append(f"        const val BADGE_LINE_HEIGHT_SP: Float = {controls['badge']['lineHeight']}f")
    lines.append(f"        const val BADGE_PAD_H_DP: Float = {controls['badge']['paddingHorizontal']}f")
    lines.append(f"        const val BADGE_PAD_V_DP: Float = {controls['badge']['paddingVertical']}f")
    lines.append(f"        const val BADGE_RADIUS_DP: Float = {controls['badge']['cornerRadius']}f")
    lines.append(f"        const val BADGE_ICON_DP: Float = {controls['badge']['iconSize']}f")
    lines.append(f"        const val FILTER_CHIP_FONT_SP: Float = {controls['filterChip']['fontSize']}f")
    lines.append(f"        const val FILTER_CHIP_LINE_HEIGHT_SP: Float = {controls['filterChip']['lineHeight']}f")
    lines.append(f"        const val FILTER_CHIP_MIN_HEIGHT_DP: Float = {controls['filterChip']['minHeight']}f")
    lines.append(f"        const val FILTER_CHIP_PAD_H_DP: Float = {controls['filterChip']['paddingHorizontal']}f")
    lines.append(f"        const val FILTER_CHIP_PAD_V_DP: Float = {controls['filterChip']['paddingVertical']}f")
    lines.append(f"        const val FILTER_CHIP_RADIUS_DP: Float = {controls['filterChip']['cornerRadius']}f")
    lines.append(f"        const val FILTER_CHIP_ICON_DP: Float = {controls['filterChip']['iconSize']}f")
    lines.append(f"        const val PILL_TAB_FONT_SP: Float = {controls['pillTab']['fontSize']}f")
    lines.append(f"        const val PILL_TAB_MIN_HEIGHT_DP: Float = {controls['pillTab']['minHeight']}f")
    lines.append(f"        const val PILL_TAB_COMPACT_HEIGHT_DP: Float = {controls['pillTab']['compactMinHeight']}f")
    lines.append(f"        const val PILL_TAB_PAD_H_DP: Float = {controls['pillTab']['paddingHorizontal']}f")
    lines.append(f"        const val PILL_TAB_PAD_V_DP: Float = {controls['pillTab']['paddingVertical']}f")
    lines.append(f"        const val SEGMENTED_FONT_SP: Float = {controls['segmentedControl']['fontSize']}f")
    lines.append(f"        const val SEARCH_INPUT_FONT_SP: Float = {controls['searchBar']['inputFontSize']}f")
    lines.append(f"        const val SEARCH_ACTION_FONT_SP: Float = {controls['searchBar']['actionFontSize']}f")
    lines.append(f"        const val SEARCH_SCOPE_FONT_SP: Float = {controls['searchBar']['scopeFontSize']}f")
    lines.append(f"        const val SEARCH_ACTION_HEIGHT_DP: Float = {controls['searchBar']['actionMinHeight']}f")
    lines.append(f"        const val SEARCH_ICON_DP: Float = {controls['searchBar']['iconSize']}f")
    lines.append(f"        const val NAV_LABEL_FONT_SP: Float = {controls['navBar']['labelFontSize']}f")
    lines.append(f"        const val NAV_COMPACT_LABEL_FONT_SP: Float = {controls['navBar']['compactLabelFontSize']}f")
    lines.append(f"        const val HEADER_BTN_SIZE_DP: Float = {controls['header']['actionButtonSize']}f")
    lines.append(f"        const val HEADER_BTN_COMPACT_SIZE_DP: Float = {controls['header']['compactActionButtonSize']}f")
    lines.append(f"        const val HEADER_ICON_SIZE_DP: Float = {controls['header']['actionIconSize']}f")
    lines.append(f"        const val HEADER_ICON_COMPACT_SIZE_DP: Float = {controls['header']['compactActionIconSize']}f")
    lines.append(f"        const val FORM_SECTION_TITLE_SP: Float = {controls['form']['sectionTitleFontSize']}f")
    lines.append(f"        const val FORM_LABEL_SP: Float = {controls['form']['labelFontSize']}f")
    lines.append(f"        const val FORM_VALUE_SP: Float = {controls['form']['valueFontSize']}f")
    lines.append(f"        const val FORM_SUBTITLE_SP: Float = {controls['form']['subtitleFontSize']}f")
    lines.append(f"        const val FORM_FOOTER_SP: Float = {controls['form']['footerFontSize']}f")
    lines.append("    }")
    lines.append("")
    lines.append("    val materialIcons: Map<String, String> = mapOf(")
    for icon_id, mapping in icons["icons"].items():
        lines.append(f'        "{icon_id}" to "{mapping["material"]}",')
    lines.append("    )")
    lines.append("}")
    lines.append("")
    return "\n".join(lines)


def generate_arkts(palette: dict, surfaces: dict, layout: dict, icons: dict, typography: dict) -> str:
    """生成鸿蒙 harmony/commons/design_system GeneratedTokens.ets。"""
    lines = [
        "// 自动生成自 shared/design-tokens/*.json，请勿手工修改；请运行 python3 tools/sync-all.py。",
        "",
        "/** 预设背景渐变色板定义（深色与浅色 4 段色点）。 */",
        "export interface BackgroundPresetToken {",
        "  id: string;",
        "  titleZh: string;",
        "  titleEn: string;",
        "  darkStops: string[];",
        "  lightStops: string[];",
        "}",
        "",
        "/** 预设主题强调色定义（深浅色自适应）。 */",
        "export interface AccentPresetToken {",
        "  id: string;",
        "  titleZh: string;",
        "  titleEn: string;",
        "  hex: string;",
        "  lightHex: string;",
        "}",
        "",
        "/** 深浅色自适应语义色对。 */",
        "export interface AdaptiveHexToken {",
        "  light: string;",
        "  dark: string;",
        "}",
        "",
        "/** 鸿蒙端三端同源视觉 Token（由 shared/design-tokens 自动生成）。 */",
        "export class GeneratedDesignTokens {",
        f'  static readonly DEFAULT_MODE: string = \'{palette["defaults"]["mode"]}\';',
        f'  static readonly DEFAULT_BACKGROUND_PRESET: string = \'{palette["defaults"]["backgroundPreset"]}\';',
        f'  static readonly DEFAULT_ACCENT_PRESET: string = \'{palette["defaults"]["accentPreset"]}\';',
        f'  static readonly PANEL_CORNER_RADIUS_VP: number = {surfaces["panel"]["cornerRadius"]};',
        f'  static readonly PANEL_PADDING_VP: number = {surfaces["panel"]["defaultPadding"]};',
        f'  static readonly PANEL_BORDER_WIDTH_VP: number = {surfaces["panel"]["borderWidth"]};',
        f'  static readonly SHEET_CORNER_RADIUS_VP: number = {surfaces["sheet"]["cornerRadius"]};',
        f'  static readonly FLOATING_BAR_CORNER_RADIUS_VP: number = {surfaces["navigation"]["floatingBarCornerRadius"]};',
        f'  static readonly FLOATING_BAR_HEIGHT_VP: number = {surfaces["navigation"]["floatingBarHeight"]};',
        f'  static readonly PLUS_ONE_BUTTON_SIZE_VP: number = {surfaces["navigation"]["plusOneButtonSize"]};',
        f'  static readonly POSTER_CORNER_RADIUS_VP: number = {layout["cards"]["posterCornerRadius"]};',
        f'  static readonly BANNER_CORNER_RADIUS_VP: number = {layout["cards"]["bannerCornerRadius"]};',
        f'  static readonly NAV_BLUR_RADIUS: number = {surfaces["navigation"]["harmonyBackgroundEffectRadius"]};',
        f'  static readonly NAV_BLUR_SATURATION: number = {surfaces["navigation"]["harmonyBackgroundEffectSaturation"]};',
        f'  static readonly NAV_BLUR_BRIGHTNESS: number = {surfaces["navigation"]["harmonyBackgroundEffectBrightness"]};',
        f'  static readonly POINT_LIGHT_CARD_INTENSITY: number = {surfaces["harmonyPointLight"]["cardIntensity"]};',
        f'  static readonly POINT_LIGHT_CARD_RADIUS: number = {surfaces["harmonyPointLight"]["cardRadiusVp"]};',
        f'  static readonly POINT_LIGHT_NAV_INTENSITY: number = {surfaces["harmonyPointLight"]["navBarIntensity"]};',
        f'  static readonly POINT_LIGHT_NAV_RADIUS: number = {surfaces["harmonyPointLight"]["navBarRadiusVp"]};',
        f'  static readonly MARGIN_COMPACT_VP: number = {layout["margins"]["compact"]};',
        f'  static readonly MARGIN_WIDE_VP: number = {layout["margins"]["wide"]};',
        f'  static readonly MARGIN_EXPANDED_VP: number = {layout["margins"]["expanded"]};',
        f'  static readonly BREAKPOINT_COMPACT_MAX_VP: number = {layout["breakpoints"]["compactMax"]};',
        f'  static readonly BREAKPOINT_WIDE_VP: number = {layout["breakpoints"]["wideCanvas"]};',
        f'  static readonly BREAKPOINT_CARD_TWO_COLUMN_VP: number = {layout["breakpoints"]["cardTwoColumn"]};',
        f'  static readonly BREAKPOINT_TABLET_SPLIT_VP: number = {layout["breakpoints"]["tabletSplit"]};',
        f'  static readonly BREAKPOINT_EXPANDED_VP: number = {layout["breakpoints"]["expandedCanvas"]};',
        f'  static readonly POSTER_ASPECT_RATIO: number = {layout["grid"]["posterAspectRatio"]};',
        f'  static readonly BANNER_ASPECT_RATIO: number = {layout["grid"]["bannerAspectRatio"]};',
        f'  static readonly SQUARE_ASPECT_RATIO: number = {layout["grid"]["squareAspectRatio"]};',
        f'  static readonly COMPACT_COLLECTION_WIDTH_COMPACT_VP: number = {layout["cards"]["compactCollectionWidth"]["compact"]};',
        f'  static readonly COMPACT_COLLECTION_WIDTH_WIDE_VP: number = {layout["cards"]["compactCollectionWidth"]["wide"]};',
        f'  static readonly COMPACT_COLLECTION_WIDTH_EXPANDED_VP: number = {layout["cards"]["compactCollectionWidth"]["expanded"]};',
        f'  static readonly DISCOVER_POSTER_WIDTH_COMPACT_VP: number = {layout["cards"]["discoverPosterWidth"]["compact"]};',
        f'  static readonly DISCOVER_POSTER_WIDTH_WIDE_VP: number = {layout["cards"]["discoverPosterWidth"]["wide"]};',
        f'  static readonly DISCOVER_POSTER_WIDTH_EXPANDED_VP: number = {layout["cards"]["discoverPosterWidth"]["expanded"]};',
        f'  static readonly DISCOVER_POSTER_WIDTH_ACCESSIBILITY_COMPACT_VP: number = {layout["cards"]["discoverPosterWidth"]["accessibilityCompact"]};',
        f'  static readonly DISCOVER_POSTER_WIDTH_ACCESSIBILITY_WIDE_VP: number = {layout["cards"]["discoverPosterWidth"]["accessibilityWide"]};',
        f'  static readonly DISCOVER_CARD_WIDTH_COMPACT_VP: number = {layout["cards"]["discoverCardWidth"]["compact"]};',
        f'  static readonly DISCOVER_CARD_WIDTH_WIDE_VP: number = {layout["cards"]["discoverCardWidth"]["wide"]};',
        f'  static readonly DISCOVER_CARD_WIDTH_EXPANDED_VP: number = {layout["cards"]["discoverCardWidth"]["expanded"]};',
        f'  static readonly DISCOVER_CARD_WIDTH_ACCESSIBILITY_COMPACT_VP: number = {layout["cards"]["discoverCardWidth"]["accessibilityCompact"]};',
        f'  static readonly DISCOVER_CARD_WIDTH_ACCESSIBILITY_WIDE_VP: number = {layout["cards"]["discoverCardWidth"]["accessibilityWide"]};',
        f'  static readonly HERO_DISCOVER_PHONE_RATIO: number = {layout["hero"]["discover"]["phoneRatio"]};',
        f'  static readonly HERO_DISCOVER_PHONE_MIN_VP: number = {layout["hero"]["discover"]["phoneMin"]};',
        f'  static readonly HERO_DISCOVER_PHONE_MAX_VP: number = {layout["hero"]["discover"]["phoneMax"]};',
        f'  static readonly HERO_DISCOVER_TABLET_PORTRAIT_RATIO: number = {layout["hero"]["discover"]["tabletPortraitRatio"]};',
        f'  static readonly HERO_DISCOVER_TABLET_PORTRAIT_MIN_VP: number = {layout["hero"]["discover"]["tabletPortraitMin"]};',
        f'  static readonly HERO_DISCOVER_TABLET_PORTRAIT_MAX_VP: number = {layout["hero"]["discover"]["tabletPortraitMax"]};',
        f'  static readonly HERO_DISCOVER_TABLET_LANDSCAPE_RATIO: number = {layout["hero"]["discover"]["tabletLandscapeRatio"]};',
        f'  static readonly HERO_DISCOVER_TABLET_LANDSCAPE_MIN_VP: number = {layout["hero"]["discover"]["tabletLandscapeMin"]};',
        f'  static readonly HERO_DISCOVER_TABLET_LANDSCAPE_MAX_VP: number = {layout["hero"]["discover"]["tabletLandscapeMax"]};',
        f'  static readonly HERO_DETAIL_PHONE_RATIO: number = {layout["hero"]["detail"]["phoneRatio"]};',
        f'  static readonly HERO_DETAIL_PHONE_MIN_VP: number = {layout["hero"]["detail"]["phoneMin"]};',
        f'  static readonly HERO_DETAIL_PHONE_MAX_VP: number = {layout["hero"]["detail"]["phoneMax"]};',
        f'  static readonly HERO_DETAIL_TABLET_PORTRAIT_RATIO: number = {layout["hero"]["detail"]["tabletPortraitRatio"]};',
        f'  static readonly HERO_DETAIL_TABLET_PORTRAIT_MIN_VP: number = {layout["hero"]["detail"]["tabletPortraitMin"]};',
        f'  static readonly HERO_DETAIL_TABLET_PORTRAIT_MAX_VP: number = {layout["hero"]["detail"]["tabletPortraitMax"]};',
        f'  static readonly HERO_DETAIL_TABLET_LANDSCAPE_RATIO: number = {layout["hero"]["detail"]["tabletLandscapeRatio"]};',
        f'  static readonly HERO_DETAIL_TABLET_LANDSCAPE_MIN_VP: number = {layout["hero"]["detail"]["tabletLandscapeMin"]};',
        f'  static readonly HERO_DETAIL_TABLET_LANDSCAPE_MAX_VP: number = {layout["hero"]["detail"]["tabletLandscapeMax"]};',
        f'  static readonly AMBIENT_FPS: number = {surfaces["ambientGradient"]["fps"]};',
        "",
        "  /** 跨端统一字号阶梯（fp）。 */",
        f'  static readonly FONT_DISPLAY_FP: number = {typography["scale"]["display"]["size"]};',
        f'  static readonly FONT_PAGE_TITLE_FP: number = {typography["scale"]["pageTitle"]["size"]};',
        f'  static readonly FONT_PAGE_TITLE_COMPACT_FP: number = {typography["scale"]["pageTitle"]["compactSize"]};',
        f'  static readonly FONT_METRIC_TITLE_FP: number = {typography["scale"]["metricTitle"]["size"]};',
        f'  static readonly FONT_SUBPAGE_TITLE_FP: number = {typography["scale"]["subpageTitle"]["size"]};',
        f'  static readonly FONT_SUBPAGE_TITLE_COMPACT_FP: number = {typography["scale"]["subpageTitle"]["compactSize"]};',
        f'  static readonly FONT_SHEET_TITLE_FP: number = {typography["scale"]["sheetTitle"]["size"]};',
        f'  static readonly FONT_SECTION_TITLE_FP: number = {typography["scale"]["sectionTitle"]["size"]};',
        f'  static readonly FONT_CARD_TITLE_FP: number = {typography["scale"]["cardTitle"]["size"]};',
        f'  static readonly FONT_BODY_FP: number = {typography["scale"]["body"]["size"]};',
        f'  static readonly FONT_SUBHEAD_FP: number = {typography["scale"]["subhead"]["size"]};',
        f'  static readonly FONT_CAPTION_FP: number = {typography["scale"]["caption"]["size"]};',
        f'  static readonly FONT_BADGE_FP: number = {typography["scale"]["badge"]["size"]};',
        f'  static readonly FONT_MICRO_FP: number = {typography["scale"]["micro"]["size"]};',
        "",
        "  /** 跨端统一核心控件尺寸与内边距（vp/fp）。 */",
        f'  static readonly BADGE_FONT_FP: number = {typography["controls"]["badge"]["fontSize"]};',
        f'  static readonly BADGE_LINE_HEIGHT_FP: number = {typography["controls"]["badge"]["lineHeight"]};',
        f'  static readonly BADGE_PAD_H_VP: number = {typography["controls"]["badge"]["paddingHorizontal"]};',
        f'  static readonly BADGE_PAD_V_VP: number = {typography["controls"]["badge"]["paddingVertical"]};',
        f'  static readonly BADGE_RADIUS_VP: number = {typography["controls"]["badge"]["cornerRadius"]};',
        f'  static readonly BADGE_ICON_VP: number = {typography["controls"]["badge"]["iconSize"]};',
        f'  static readonly FILTER_CHIP_FONT_FP: number = {typography["controls"]["filterChip"]["fontSize"]};',
        f'  static readonly FILTER_CHIP_LINE_HEIGHT_FP: number = {typography["controls"]["filterChip"]["lineHeight"]};',
        f'  static readonly FILTER_CHIP_MIN_HEIGHT_VP: number = {typography["controls"]["filterChip"]["minHeight"]};',
        f'  static readonly FILTER_CHIP_PAD_H_VP: number = {typography["controls"]["filterChip"]["paddingHorizontal"]};',
        f'  static readonly FILTER_CHIP_PAD_V_VP: number = {typography["controls"]["filterChip"]["paddingVertical"]};',
        f'  static readonly FILTER_CHIP_RADIUS_VP: number = {typography["controls"]["filterChip"]["cornerRadius"]};',
        f'  static readonly FILTER_CHIP_ICON_VP: number = {typography["controls"]["filterChip"]["iconSize"]};',
        f'  static readonly PILL_TAB_FONT_FP: number = {typography["controls"]["pillTab"]["fontSize"]};',
        f'  static readonly PILL_TAB_MIN_HEIGHT_VP: number = {typography["controls"]["pillTab"]["minHeight"]};',
        f'  static readonly PILL_TAB_COMPACT_HEIGHT_VP: number = {typography["controls"]["pillTab"]["compactMinHeight"]};',
        f'  static readonly PILL_TAB_PAD_H_VP: number = {typography["controls"]["pillTab"]["paddingHorizontal"]};',
        f'  static readonly PILL_TAB_PAD_V_VP: number = {typography["controls"]["pillTab"]["paddingVertical"]};',
        f'  static readonly PILL_TAB_RADIUS_VP: number = {typography["controls"]["pillTab"]["cornerRadius"]};',
        f'  static readonly SEGMENTED_FONT_FP: number = {typography["controls"]["segmentedControl"]["fontSize"]};',
        f'  static readonly SEGMENTED_MIN_HEIGHT_VP: number = {typography["controls"]["segmentedControl"]["minHeight"]};',
        f'  static readonly SEARCH_INPUT_FONT_FP: number = {typography["controls"]["searchBar"]["inputFontSize"]};',
        f'  static readonly SEARCH_ACTION_FONT_FP: number = {typography["controls"]["searchBar"]["actionFontSize"]};',
        f'  static readonly SEARCH_SCOPE_FONT_FP: number = {typography["controls"]["searchBar"]["scopeFontSize"]};',
        f'  static readonly SEARCH_ACTION_HEIGHT_VP: number = {typography["controls"]["searchBar"]["actionMinHeight"]};',
        f'  static readonly SEARCH_ICON_VP: number = {typography["controls"]["searchBar"]["iconSize"]};',
        f'  static readonly NAV_LABEL_FONT_FP: number = {typography["controls"]["navBar"]["labelFontSize"]};',
        f'  static readonly NAV_COMPACT_LABEL_FONT_FP: number = {typography["controls"]["navBar"]["compactLabelFontSize"]};',
        f'  static readonly HEADER_BTN_SIZE_VP: number = {typography["controls"]["header"]["actionButtonSize"]};',
        f'  static readonly HEADER_BTN_COMPACT_SIZE_VP: number = {typography["controls"]["header"]["compactActionButtonSize"]};',
        f'  static readonly HEADER_ICON_SIZE_VP: number = {typography["controls"]["header"]["actionIconSize"]};',
        f'  static readonly HEADER_ICON_COMPACT_SIZE_VP: number = {typography["controls"]["header"]["compactActionIconSize"]};',
        f'  static readonly FORM_SECTION_TITLE_FP: number = {typography["controls"]["form"]["sectionTitleFontSize"]};',
        f'  static readonly FORM_LABEL_FP: number = {typography["controls"]["form"]["labelFontSize"]};',
        f'  static readonly FORM_VALUE_FP: number = {typography["controls"]["form"]["valueFontSize"]};',
        f'  static readonly FORM_SUBTITLE_FP: number = {typography["controls"]["form"]["subtitleFontSize"]};',
        f'  static readonly FORM_FOOTER_FP: number = {typography["controls"]["form"]["footerFontSize"]};',
        "",
        "  static readonly BACKGROUND_PRESETS: BackgroundPresetToken[] = [",
    ]
    for preset in palette["backgroundPresets"]:
        darks = ", ".join(f"'{c}'" for c in preset["darkStops"])
        lights = ", ".join(f"'{c}'" for c in preset["lightStops"])
        lines.append(
            f"    {{ id: '{preset['id']}', titleZh: '{preset['titleZh']}', titleEn: '{preset['titleEn']}', darkStops: [{darks}], lightStops: [{lights}] }},"
        )
    lines.append("  ];")
    lines.append("")
    lines.append("  static readonly ACCENT_PRESETS: AccentPresetToken[] = [")
    for acc in palette["accentPresets"]:
        light_hex = acc.get("lightHex", acc["hex"])
        lines.append(
            f"    {{ id: '{acc['id']}', titleZh: '{acc['titleZh']}', titleEn: '{acc['titleEn']}', hex: '{acc['hex']}', lightHex: '{light_hex}' }},"
        )
    lines.append("  ];")
    lines.append("")
    lines.append("  static readonly SEMANTIC: Record<string, AdaptiveHexToken> = {")
    for key, pair in palette["semantic"].items():
        lines.append(f"    '{key}': {{ light: '{pair['light']}', dark: '{pair['dark']}' }},")
    lines.append("  };")
    lines.append("")
    lines.append("  static readonly OHOS_SYMBOLS: Record<string, string> = {")
    for icon_id, mapping in icons["icons"].items():
        lines.append(f"    '{icon_id}': '{mapping['ohos_symbol']}',")
    lines.append("  };")
    lines.append("")
    lines.append("  /** 解析当前深浅色下的语义色值。 */")
    lines.append("  static semanticColor(key: string, isDark: boolean): string {")
    lines.append("    const pair = GeneratedDesignTokens.SEMANTIC[key];")
    lines.append("    if (!pair) { return isDark ? '#FFFFFF' : '#1C1A24'; }")
    lines.append("    return isDark ? pair.dark : pair.light;")
    lines.append("  }")
    lines.append("}")
    lines.append("")
    return "\n".join(lines)


def write_or_check(path: Path, content: str, check: bool, drifted: list[str], root: Path) -> None:
    old = path.read_text(encoding="utf-8") if path.exists() else None
    if old == content:
        return
    if check:
        drifted.append(str(path.relative_to(root)))
    else:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")


def sync_tokens(root: Path = ROOT, check: bool = False) -> list[str]:
    """同步三端视觉 Token 代码并返回漂移路径列表。"""
    tok_dir = root / "shared/design-tokens"
    palette = json.loads((tok_dir / "palette.json").read_text(encoding="utf-8"))
    surfaces = json.loads((tok_dir / "surfaces.json").read_text(encoding="utf-8"))
    layout = json.loads((tok_dir / "layout.json").read_text(encoding="utf-8"))
    icons = json.loads((tok_dir / "icons.json").read_text(encoding="utf-8"))
    typography = json.loads((tok_dir / "typography.json").read_text(encoding="utf-8"))

    drifted: list[str] = []
    write_or_check(
        root / "apple/NativeDesignSystem/GeneratedTokens.swift",
        generate_swift(palette, surfaces, layout, icons, typography),
        check,
        drifted,
        root,
    )
    write_or_check(
        root / "android/design-system/src/main/java/com/moviepilot/designsystem/GeneratedTokens.kt",
        generate_kotlin(palette, surfaces, layout, icons, typography),
        check,
        drifted,
        root,
    )
    write_or_check(
        root / "harmony/commons/design_system/src/main/ets/tokens/GeneratedTokens.ets",
        generate_arkts(palette, surfaces, layout, icons, typography),
        check,
        drifted,
        root,
    )
    return drifted


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="仅检查生成物是否最新")
    args = parser.parse_args(argv)
    drifted = sync_tokens(ROOT, check=args.check)
    if drifted:
        print("Design Tokens 生成物过期：", ", ".join(drifted), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
