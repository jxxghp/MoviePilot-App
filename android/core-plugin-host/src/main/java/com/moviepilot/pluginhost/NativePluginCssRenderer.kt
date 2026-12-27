package com.moviepilot.pluginhost

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.BrokenImage
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.SubcomposeAsyncImage
import com.moviepilot.designsystem.LocalMoviePilotColors
import java.util.Locale
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull

private val INLINE_TAGS = setOf("time", "span", "strong", "b", "em", "i", "small", "code", "u")
private val IGNORED_TAGS = setOf("style", "script", "link", "meta", "vdialogclosebtn")

/** 样式表驱动的原生 Vuetify JSON 渲染入口（支持响应式 `@container` 网格、语义边框、`details/summary` 折叠与按钮变体）。 */
@Composable
internal fun RenderStyledVuetifyTree(
    nodes: List<JsonObject>,
    styleSheet: NativePluginCssStyleSheet,
    resolveImageUrl: (String?) -> String?,
    onInvokeApi: (api: String, method: String, paramsJson: String?) -> Unit,
    fallbackNode: @Composable (JsonObject) -> Unit,
) {
    BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
        val widthDp = maxWidth.value.coerceAtLeast(200f)
        val visible = nodes.filter { it.compLower() !in IGNORED_TAGS }
        Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            visible.forEachIndexed { index, obj ->
                val prev = if (index > 0) visible[index - 1].toCssContext(emptyList(), null).asAncestor() else null
                RenderStyledNode(
                    obj = obj,
                    sheet = styleSheet,
                    containerWidthDp = widthDp,
                    ancestors = emptyList(),
                    previousSibling = prev,
                    inheritedAlign = null,
                    inheritedColor = null,
                    resolveImageUrl = resolveImageUrl,
                    onInvokeApi = onInvokeApi,
                    fallbackNode = fallbackNode,
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun RenderStyledNode(
    obj: JsonObject,
    sheet: NativePluginCssStyleSheet,
    containerWidthDp: Float,
    ancestors: List<CssAncestor>,
    previousSibling: CssAncestor?,
    inheritedAlign: String?,
    inheritedColor: Color?,
    resolveImageUrl: (String?) -> String?,
    onInvokeApi: (api: String, method: String, paramsJson: String?) -> Unit,
    fallbackNode: @Composable (JsonObject) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val comp = obj.compLower()
    if (comp in IGNORED_TAGS) return
    val props = obj["props"].safeObj() ?: JsonObject(emptyMap())
    val ctx = obj.toCssContext(ancestors, previousSibling)
    val style = remember(ctx, containerWidthDp) { sheet.resolve(ctx, containerWidthDp) }
    if (style.display == "none") return

    val effectiveAlign = style.textAlign ?: inheritedAlign
    val ownColor = style.color?.let { resolveComposeCssColor(it, colors.accent, colors.isDark) }
    val effectiveColor = ownColor ?: inheritedColor
    val visibleChildren = obj.vuetifyChildren().mapNotNull { it.safeObj() }.filter { it.compLower() !in IGNORED_TAGS }
    val ownText = obj.safeStr("text").orEmpty()
    val nextAncestors = ancestors + ctx.asAncestor()

    val boxModifier = Modifier.applyCssBox(
        style = style,
        primary = colors.accent,
        isDark = colors.isDark,
        classTokens = ctx.classes,
        inlineStyle = ctx.inlineStyle,
    )

    when {
        comp == "details" -> {
            Box(modifier = boxModifier) {
                StyledDetailsDisclosure(
                    obj = obj,
                    sheet = sheet,
                    containerWidthDp = containerWidthDp,
                    ancestors = nextAncestors,
                )
            }
        }

        comp == "vbtn" -> {
            val plan = planVuetifyButtonNode(obj)
            val variant = props.safeStr("variant")?.lowercase(Locale.ROOT) ?: "tonal"
            val prependIcon = props.safeStr("prepend-icon") ?: props.safeStr("prependIcon")
            val isEnabled = !plan.api.isNullOrBlank()
            val label = plan.text.orEmpty()
            val tint = if (isEnabled) colors.accent else colors.textSecondary
            Box(modifier = boxModifier) {
                if (variant == "text") {
                    TextButton(
                        onClick = { if (isEnabled) onInvokeApi(plan.api!!, plan.method, plan.paramsJson) },
                        enabled = isEnabled,
                        contentPadding = PaddingValues(horizontal = 6.dp, vertical = 4.dp),
                    ) {
                        Text(label, color = tint, fontSize = 12.5.sp, fontWeight = FontWeight.Medium)
                    }
                } else {
                    Button(
                        onClick = { if (isEnabled) onInvokeApi(plan.api!!, plan.method, plan.paramsJson) },
                        enabled = isEnabled,
                        shape = CircleShape,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = tint.copy(alpha = if (colors.isDark) 0.20f else 0.14f),
                            contentColor = tint,
                        ),
                        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 7.dp),
                        modifier = Modifier.heightIn(min = 32.dp),
                    ) {
                        if (!prependIcon.isNullOrBlank() && "refresh" in prependIcon.lowercase(Locale.ROOT)) {
                            Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(14.dp))
                            Spacer(Modifier.width(5.dp))
                        }
                        Text(label, fontSize = 12.5.sp, fontWeight = FontWeight.Medium, maxLines = 1)
                    }
                }
            }
        }

        comp == "vimg" || comp == "img" -> {
            val rawSrc = props.safeStr("src")?.takeIf(String::isNotBlank)
            val ratio = parseAspectRatioProp(props) ?: style.aspectRatio
            val widthStr = props.safeStr("width")?.trim()
            if (rawSrc != null && (widthStr == "100%" || ratio != null)) {
                val resolved = remember(rawSrc, resolveImageUrl) { resolveVuetifyImageSource(rawSrc, resolveImageUrl) }
                val cover = props["cover"]?.safePrim()?.booleanOrNull != false
                Box(
                    modifier = boxModifier
                        .fillMaxWidth()
                        .aspectRatio(ratio ?: (2f / 3f))
                        .background(colors.chipFill),
                    contentAlignment = Alignment.Center,
                ) {
                    if (resolved != null) {
                        SubcomposeAsyncImage(
                            model = resolved,
                            contentDescription = props.safeStr("alt"),
                            contentScale = if (cover) ContentScale.Crop else ContentScale.Fit,
                            loading = {
                                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                    CircularProgressIndicator(
                                        color = colors.textMuted,
                                        strokeWidth = 2.dp,
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                            },
                            error = {
                                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                    Icon(
                                        Icons.Rounded.BrokenImage,
                                        contentDescription = "图片加载失败",
                                        tint = colors.textMuted,
                                        modifier = Modifier.size(22.dp),
                                    )
                                }
                            },
                            modifier = Modifier.fillMaxSize(),
                        )
                    } else {
                        Icon(Icons.Rounded.Warning, contentDescription = null, tint = colors.textMuted)
                    }
                }
            } else {
                fallbackNode(obj)
            }
        }

        comp in setOf("vtable", "vdatatable", "vdatatablevirtual", "vapexchart", "valert", "vchip", "vprogresslinear", "vcarousel", "vlist", "vcard", "vdivider", "vavatar") -> {
            Box(modifier = boxModifier) { fallbackNode(obj) }
        }

        visibleChildren.isNotEmpty() && style.display !in setOf("grid", "flex", "inline-flex") && obj.isPureInlineContainer() -> {
            val annotated = buildAnnotatedString {
                fun appendInline(node: JsonObject, curAnc: List<CssAncestor>, parentColor: Color?) {
                    val c = node.toCssContext(curAnc, null)
                    val s = sheet.resolve(c, containerWidthDp)
                    val fg = s.color?.let { resolveComposeCssColor(it, colors.accent, colors.isDark) } ?: parentColor ?: colors.textPrimary
                    val txt = node.safeStr("text").orEmpty()
                    if (txt.isNotEmpty()) {
                        withStyle(
                            SpanStyle(
                                color = fg,
                                fontSize = (s.fontSizeSp ?: 12f).sp,
                                fontWeight = FontWeight(s.fontWeight ?: 400),
                            ),
                        ) { append(txt) }
                    }
                    node.vuetifyChildren().mapNotNull { it.safeObj() }.forEach { child ->
                        if (child.compLower() !in IGNORED_TAGS) appendInline(child, curAnc + c.asAncestor(), fg)
                    }
                }
                appendInline(obj, ancestors, effectiveColor)
            }
            Text(
                text = annotated,
                modifier = boxModifier.fillMaxWidth(),
                textAlign = composeTextAlign(effectiveAlign),
                maxLines = style.lineClamp ?: if (style.isNoWrap) 1 else Int.MAX_VALUE,
                overflow = TextOverflow.Ellipsis,
            )
        }

        visibleChildren.isEmpty() && ownText.isNotEmpty() -> {
            val fontSize = style.fontSizeSp ?: when (comp) {
                "h1" -> 22f; "h2" -> 19f; "h3", "h4" -> 17f; "small" -> 11f; else -> 14f
            }
            val weight = FontWeight((style.fontWeight ?: if (comp.startsWith("h")) 600 else 400).coerceIn(100, 900))
            val fg = effectiveColor ?: colors.textPrimary
            val lineHeight = style.lineHeightSp?.sp
            val textComposable: @Composable () -> Unit = {
                val isInlineBox = style.display == "inline-block" || style.display == "inline-flex"
                Box(
                    modifier = boxModifier.then(
                        if (style.minWidthDp != null || style.minHeightDp != null || isInlineBox) {
                            Modifier.defaultMinSize(
                                minWidth = (style.minWidthDp ?: 0f).dp,
                                minHeight = maxOf(style.minHeightDp ?: 0f, if (isInlineBox) style.lineHeightSp ?: 0f else 0f).dp,
                            )
                        } else Modifier
                    ),
                    contentAlignment = if (effectiveAlign == "center" || isInlineBox) Alignment.Center else Alignment.CenterStart,
                ) {
                    Text(
                        text = ownText,
                        color = fg,
                        fontSize = fontSize.sp,
                        fontWeight = weight,
                        lineHeight = lineHeight ?: (fontSize * 1.32f).sp,
                        letterSpacing = (style.letterSpacingSp ?: 0f).sp,
                        textAlign = composeTextAlign(effectiveAlign),
                        maxLines = style.lineClamp ?: if (style.isNoWrap) 1 else Int.MAX_VALUE,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            val pseudo = style.beforePseudo
            if (pseudo != null) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(bottom = style.margin.bottom.dp, top = style.margin.top.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy((style.gap?.columnDp ?: 9f).dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(width = pseudo.widthDp.dp, height = pseudo.heightDp.dp)
                            .clip(RoundedCornerShape(pseudo.cornerRadiusDp.dp))
                            .background(pseudo.background?.let { resolveComposeCssColor(it, colors.accent, colors.isDark) } ?: colors.accent),
                    )
                    Text(
                        text = ownText,
                        color = fg,
                        fontSize = fontSize.sp,
                        fontWeight = weight,
                    )
                }
            } else {
                textComposable()
            }
        }

        style.display == "grid" && (style.gridColumnCount ?: 0) >= 1 -> {
            val cols = style.gridColumnCount!!
            val colGap = (style.gap?.columnDp ?: 12f).dp
            val rowGap = (style.gap?.rowDp ?: 12f).dp
            val cellWidthDp = ((containerWidthDp - colGap.value * (cols - 1)) / cols).coerceAtLeast(80f)
            val rows = visibleChildren.chunked(cols)
            Column(
                modifier = boxModifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(rowGap),
            ) {
                rows.forEachIndexed { rIdx, rowItems ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(colGap),
                        verticalAlignment = Alignment.Top,
                    ) {
                        rowItems.forEachIndexed { cIdx, child ->
                            val globalIdx = rIdx * cols + cIdx
                            val prev = if (globalIdx > 0) visibleChildren[globalIdx - 1].toCssContext(nextAncestors, null).asAncestor() else null
                            Box(modifier = Modifier.weight(1f)) {
                                RenderStyledNode(
                                    obj = child,
                                    sheet = sheet,
                                    containerWidthDp = cellWidthDp,
                                    ancestors = nextAncestors,
                                    previousSibling = prev,
                                    inheritedAlign = effectiveAlign,
                                    inheritedColor = effectiveColor,
                                    resolveImageUrl = resolveImageUrl,
                                    onInvokeApi = onInvokeApi,
                                    fallbackNode = fallbackNode,
                                )
                            }
                        }
                        repeat(cols - rowItems.size) { Spacer(Modifier.weight(1f)) }
                    }
                }
            }
        }

        style.display == "flex" || style.display == "inline-flex" -> {
            val colGap = (style.gap?.columnDp ?: 6f).dp
            val rowGap = (style.gap?.rowDp ?: 4f).dp
            val justify = style.justifyContent
            if (style.flexDirection == "column" || style.flexDirection == "column-reverse") {
                val ordered = if (style.flexDirection == "column-reverse") visibleChildren.reversed() else visibleChildren
                val align = if (effectiveAlign == "center") Alignment.CenterHorizontally else Alignment.Start
                Column(
                    modifier = boxModifier.fillMaxWidth(),
                    horizontalAlignment = align,
                    verticalArrangement = Arrangement.spacedBy(rowGap),
                ) {
                    ordered.forEachIndexed { idx, child ->
                        val prev = if (idx > 0) ordered[idx - 1].toCssContext(nextAncestors, null).asAncestor() else null
                        RenderStyledNode(child, sheet, containerWidthDp, nextAncestors, prev, effectiveAlign, effectiveColor, resolveImageUrl, onInvokeApi, fallbackNode)
                    }
                }
            } else if (justify == "space-between" && visibleChildren.size == 2) {
                Row(
                    modifier = boxModifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    RenderStyledNode(visibleChildren[0], sheet, containerWidthDp, nextAncestors, null, effectiveAlign, effectiveColor, resolveImageUrl, onInvokeApi, fallbackNode)
                    RenderStyledNode(visibleChildren[1], sheet, containerWidthDp, nextAncestors, visibleChildren[0].toCssContext(nextAncestors, null).asAncestor(), effectiveAlign, effectiveColor, resolveImageUrl, onInvokeApi, fallbackNode)
                }
            } else if (style.flexWrap == "wrap") {
                val horiz = when (justify) {
                    "center" -> Arrangement.spacedBy(colGap, Alignment.CenterHorizontally)
                    "flex-end", "end" -> Arrangement.spacedBy(colGap, Alignment.End)
                    else -> Arrangement.spacedBy(colGap, Alignment.Start)
                }
                FlowRow(
                    modifier = boxModifier.fillMaxWidth(),
                    horizontalArrangement = horiz,
                    verticalArrangement = Arrangement.spacedBy(rowGap, Alignment.CenterVertically),
                ) {
                    visibleChildren.forEachIndexed { idx, child ->
                        val prev = if (idx > 0) visibleChildren[idx - 1].toCssContext(nextAncestors, null).asAncestor() else null
                        RenderStyledNode(child, sheet, containerWidthDp, nextAncestors, prev, effectiveAlign, effectiveColor, resolveImageUrl, onInvokeApi, fallbackNode)
                    }
                }
            } else {
                Row(
                    modifier = boxModifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(colGap),
                ) {
                    visibleChildren.forEachIndexed { idx, child ->
                        val prev = if (idx > 0) visibleChildren[idx - 1].toCssContext(nextAncestors, null).asAncestor() else null
                        RenderStyledNode(child, sheet, containerWidthDp, nextAncestors, prev, effectiveAlign, effectiveColor, resolveImageUrl, onInvokeApi, fallbackNode)
                    }
                }
            }
        }

        else -> {
            val align = if (effectiveAlign == "center") Alignment.CenterHorizontally else Alignment.Start
            Column(
                modifier = boxModifier.fillMaxWidth(),
                horizontalAlignment = align,
                verticalArrangement = Arrangement.spacedBy((style.gap?.rowDp ?: 0f).dp),
            ) {
                visibleChildren.forEachIndexed { idx, child ->
                    val prev = if (idx > 0) visibleChildren[idx - 1].toCssContext(nextAncestors, null).asAncestor() else null
                    RenderStyledNode(child, sheet, containerWidthDp, nextAncestors, prev, effectiveAlign, effectiveColor, resolveImageUrl, onInvokeApi, fallbackNode)
                }
            }
        }
    }
}

@Composable
private fun StyledDetailsDisclosure(
    obj: JsonObject,
    sheet: NativePluginCssStyleSheet,
    containerWidthDp: Float,
    ancestors: List<CssAncestor>,
) {
    val colors = LocalMoviePilotColors.current
    val props = obj["props"].safeObj() ?: JsonObject(emptyMap())
    var expanded by remember(obj) {
        mutableStateOf(props["open"]?.let { it !is JsonPrimitive || it.content != "false" } == true)
    }
    val children = obj.vuetifyChildren().mapNotNull { it.safeObj() }
    val summaryNode = children.firstOrNull { it.compLower() == "summary" }
    val bodyNodes = children.filter { it.compLower() != "summary" && it.compLower() !in IGNORED_TAGS }
    val rotation by animateFloatAsState(if (expanded) 180f else 0f, label = "smcDetailsChevron")
    val summaryText = summaryNode?.safeStr("text") ?: "展开详情"
    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 36.dp)
                .clickable { expanded = !expanded },
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(summaryText, color = colors.accent, fontSize = 11.5.sp, fontWeight = FontWeight.Medium)
            Spacer(Modifier.width(3.dp))
            Icon(
                imageVector = Icons.Rounded.KeyboardArrowDown,
                contentDescription = null,
                tint = colors.accent,
                modifier = Modifier.size(15.dp).rotate(rotation),
            )
        }
        AnimatedVisibility(visible = expanded) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 6.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                HorizontalDivider(color = colors.textPrimary.copy(alpha = 0.12f))
                bodyNodes.forEach { child ->
                    val ctx = child.toCssContext(ancestors, null)
                    val s = sheet.resolve(ctx, containerWidthDp)
                    val leaves = child.vuetifyChildren().mapNotNull { it.safeObj() }
                    leaves.forEach { leaf ->
                        Text(
                            text = leaf.safeStr("text").orEmpty(),
                            color = colors.textPrimary.copy(alpha = 0.72f),
                            fontSize = (s.fontSizeSp ?: 11.5f).sp,
                            lineHeight = 18.sp,
                        )
                    }
                }
            }
        }
    }
}

private fun Modifier.applyCssBox(
    style: CssComputedStyle,
    primary: Color,
    isDark: Boolean,
    classTokens: Set<String> = emptySet(),
    inlineStyle: String? = null,
): Modifier {
    val isAppCardShell = "app-card-shell" in classTokens
    val isColorfulCard = "app-card-colorful" in classTokens
    val cardAccentColor = if (isAppCardShell || isColorfulCard) {
        extractAppCardAccentColor(inlineStyle, primary)
    } else null
    val mar = style.margin
    val pad = style.padding
    val radius = (style.cornerRadiusDp ?: if (isAppCardShell || isColorfulCard) 12f else 0f).dp
    val shape = RoundedCornerShape(radius)
    val bg = style.backgroundColor?.let { resolveComposeCssColor(it, primary, isDark) }
    val border = style.border
    val borderTop = style.borderTop
    val borderBottom = style.borderBottom
    var mod = this.padding(start = mar.start.dp, top = mar.top.dp, end = mar.end.dp, bottom = mar.bottom.dp)
    if (bg != null) {
        mod = mod.clip(shape).background(bg, shape)
    } else if (isAppCardShell || isColorfulCard) {
        val base = (if (isDark) Color(0xFF17181C) else Color.White).copy(alpha = if (isDark) 0.56f else 0.72f)
        mod = mod.clip(shape).background(base, shape)
        if (cardAccentColor != null) {
            mod = mod.background(
                androidx.compose.ui.graphics.Brush.radialGradient(
                    colors = listOf(cardAccentColor.copy(alpha = if (isDark) 0.16f else 0.10f), Color.Transparent),
                    center = Offset.Zero,
                    radius = 260f,
                ),
                shape,
            )
        }
    } else if (radius.value > 0f) {
        mod = mod.clip(shape)
    }
    if (border != null && border.widthDp > 0f) {
        val bc = border.color?.let { resolveComposeCssColor(it, primary, isDark) } ?: Color.White.copy(alpha = 0.12f)
        mod = mod.border(border.widthDp.dp, bc, shape)
    } else if (isAppCardShell || isColorfulCard) {
        val sc = cardAccentColor?.copy(alpha = if (isDark) 0.28f else 0.20f)
            ?: (if (isDark) Color.White else Color.Black).copy(alpha = if (isDark) 0.11f else 0.08f)
        mod = mod.border(0.75.dp, sc, shape)
    }
    if (borderTop != null && borderTop.widthDp > 0f) {
        val tc = borderTop.color?.let { resolveComposeCssColor(it, primary, isDark) } ?: Color.White.copy(alpha = 0.12f)
        mod = mod.drawBehind {
            drawLine(tc, Offset.Zero, Offset(size.width, 0f), strokeWidth = borderTop.widthDp.dp.toPx())
        }
    }
    if (borderBottom != null && borderBottom.widthDp > 0f) {
        val bc = borderBottom.color?.let { resolveComposeCssColor(it, primary, isDark) } ?: Color.White.copy(alpha = 0.12f)
        mod = mod.drawBehind {
            drawLine(bc, Offset(0f, size.height), Offset(size.width, size.height), strokeWidth = borderBottom.widthDp.dp.toPx())
        }
    }
    val finalOpacity = style.opacity
    if (finalOpacity != null && finalOpacity < 1f) {
        mod = mod.alpha(finalOpacity)
    }
    return mod.padding(start = pad.start.dp, top = pad.top.dp, end = pad.end.dp, bottom = pad.bottom.dp)
}

private fun extractAppCardAccentColor(inlineStyle: String?, primary: Color): Color? {
    val raw = inlineStyle ?: return null
    val match = Regex("""--app-card-accent-rgb\s*:\s*([^;]+)""", RegexOption.IGNORE_CASE).find(raw) ?: return null
    val value = match.groupValues[1].trim().lowercase(Locale.ROOT)
    return when {
        "--v-theme-warning" in value -> Color(0xFFFFB74D)
        "--v-theme-success" in value -> Color(0xFF2DC98A)
        "--v-theme-error" in value -> Color(0xFFEF5350)
        "--v-theme-info" in value -> Color(0xFF42A5F5)
        "--v-theme-primary" in value -> primary
        else -> CssComputedStyle.parseColor(value)?.let { resolveComposeCssColor(it, primary, true) }
    }
}

private fun resolveComposeCssColor(value: CssColorValue, primary: Color, isDark: Boolean): Color = when (value) {
    is CssColorValue.Srgb -> Color(value.r, value.g, value.b, value.a)
    is CssColorValue.ThemePrimary -> primary.copy(alpha = value.alpha)
    is CssColorValue.ThemeSuccess -> Color(0xFF2DC98A).copy(alpha = value.alpha)
    is CssColorValue.ThemeWarning -> Color(0xFFFFB74D).copy(alpha = value.alpha)
    is CssColorValue.ThemeError -> Color(0xFFEF5350).copy(alpha = value.alpha)
    is CssColorValue.ThemeInfo -> Color(0xFF42A5F5).copy(alpha = value.alpha)
    is CssColorValue.ThemeSurface -> (if (isDark) Color(0xFF17181C) else Color.White).copy(alpha = value.alpha)
    is CssColorValue.ThemeOnSurface -> (if (isDark) Color(0xFFF4F4F6) else Color(0xFF18181B)).copy(alpha = value.alpha)
    CssColorValue.Clear -> Color.Transparent
    is CssColorValue.Mix -> lerp(
        resolveComposeCssColor(value.second, primary, isDark),
        resolveComposeCssColor(value.first, primary, isDark),
        value.firstWeight,
    )
}

private fun composeTextAlign(align: String?): TextAlign = when (align) {
    "center" -> TextAlign.Center
    "end", "right" -> TextAlign.End
    else -> TextAlign.Start
}

private fun JsonObject.compLower(): String =
    safeStr("component")?.lowercase(Locale.ROOT)?.replace("-", "").orEmpty()

private fun JsonObject.toCssContext(ancestors: List<CssAncestor>, previousSibling: CssAncestor?): CssNodeContext {
    val props = this["props"].safeObj() ?: JsonObject(emptyMap())
    val classes = nativePluginClassTokens(props)
    val attrs = buildSet {
        if (props["open"] != null && (props["open"] as? JsonPrimitive)?.content != "false") add("open")
    }
    return CssNodeContext(
        tag = compLower(),
        classes = classes,
        inlineStyle = props.safeStr("style"),
        attributes = attrs,
        ancestors = ancestors,
        previousSibling = previousSibling,
    )
}

private fun JsonObject.isPureInlineContainer(): Boolean {
    val children = vuetifyChildren().mapNotNull { it.safeObj() }.filter { it.compLower() !in IGNORED_TAGS }
    if (children.isEmpty()) return false
    return children.all { it.compLower() in INLINE_TAGS && (it.vuetifyChildren().isEmpty() || it.isPureInlineContainer()) }
}

private fun parseAspectRatioProp(props: JsonObject): Float? {
    val prim = (props["aspect-ratio"] ?: props["aspectRatio"]) as? JsonPrimitive ?: return null
    prim.doubleOrNull?.takeIf { it.isFinite() && it > 0 }?.let { return it.toFloat() }
    val parts = prim.content.split("/").mapNotNull { it.trim().toFloatOrNull() }
    return if (parts.size == 2 && parts[0] > 0f && parts[1] > 0f) parts[0] / parts[1] else prim.content.toFloatOrNull()?.takeIf { it.isFinite() && it > 0f }
}
