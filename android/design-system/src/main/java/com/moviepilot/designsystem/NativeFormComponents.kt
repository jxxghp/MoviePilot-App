package com.moviepilot.designsystem

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * 分组设置与表单容器：
 * 统一采用外部小号分组标题 + 无阴影圆角 `CinematicPanel(padding = 0.dp)` + 可选底部说明文案，
 * 与 iOS 原生设置与表单分组样式保持视觉一致。
 */
@Composable
fun NativeFormSection(
    modifier: Modifier = Modifier,
    title: String? = null,
    footer: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    Column(modifier = modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (!title.isNullOrBlank()) {
            Text(
                text = title,
                color = colors.textSecondary,
                fontSize = GeneratedDesignTokens.Controls.FORM_SECTION_TITLE_SP.sp,
                fontWeight = FontWeight.Medium,
                modifier = Modifier.padding(start = 6.dp),
            )
        }
        val insideSheet = LocalInsideSheet.current
        CinematicPanel(
            padding = 0.dp,
            elevatedBlur = insideSheet,
            showsShadow = false,
            borderColor = if (insideSheet) colors.divider.copy(alpha = 0.7f) else null,
        ) {
            Column(modifier = Modifier.fillMaxWidth(), content = content)
        }
        if (!footer.isNullOrBlank()) {
            Text(
                text = footer,
                color = colors.textMuted,
                fontSize = GeneratedDesignTokens.Controls.FORM_FOOTER_SP.sp,
                lineHeight = 17.sp,
                modifier = Modifier.padding(start = 6.dp, end = 6.dp),
            )
        }
    }
}

/** 表单行内细分隔线（左右缩进 16dp，对齐行内边距）。 */
@Composable
fun NativeFormDivider(
    modifier: Modifier = Modifier,
    startIndent: Dp = 16.dp,
    endIndent: Dp = 16.dp,
) {
    val colors = LocalMoviePilotColors.current
    HorizontalDivider(
        color = colors.divider,
        modifier = modifier.padding(start = startIndent, end = endIndent),
    )
}

/** 设置页图标列表行内细分隔线（左侧 68dp 缩进，严格对齐文字起点）。 */
@Composable
fun NativeSettingsDivider(modifier: Modifier = Modifier) {
    val colors = LocalMoviePilotColors.current
    HorizontalDivider(
        color = colors.divider,
        modifier = modifier.padding(start = 68.dp),
    )
}

/**
 * 规范化设置列表行（带统一 38dp 圆形图标底托、14dp 间距、15sp 标题与次级副标题）。
 * 支持自定义尾部控件（如开关、状态胶囊、加载指示器或默认右箭头），确保设置页所有行文字起止线完全对齐。
 */
@Composable
fun NativeSettingsItemRow(
    icon: ImageVector,
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    inlineValue: String? = null,
    inlineValueBadgeTint: Color? = null,
    iconTint: Color? = null,
    iconContainerColor: Color? = null,
    titleColor: Color? = null,
    subtitleMaxLines: Int = 1,
    isLoadingSubtitle: Boolean = false,
    onClick: (() -> Unit)? = null,
    headerModifier: Modifier = Modifier,
    trailing: (@Composable RowScope.() -> Unit)? = null,
    bottomContent: (@Composable ColumnScope.() -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    val resolvedIconBg = iconContainerColor
        ?: MaterialTheme.colorScheme.secondaryContainer.copy(alpha = 0.72f)
    val resolvedIconTint = iconTint ?: MaterialTheme.colorScheme.onSecondaryContainer
    val resolvedTitleColor = titleColor ?: colors.textPrimary
    val isFramelessIcon = resolvedIconBg == Color.Transparent

    Column(
        modifier = modifier
            .fillMaxWidth()
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(headerModifier),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = if (isFramelessIcon) {
                    Modifier.size(24.dp)
                } else {
                    Modifier
                        .size(38.dp)
                        .clip(CircleShape)
                        .background(resolvedIconBg)
                },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = resolvedIconTint,
                    modifier = Modifier.size(if (isFramelessIcon) 21.dp else 20.dp),
                )
            }
            Spacer(Modifier.width(14.dp))
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = title,
                    color = resolvedTitleColor,
                    style = MaterialTheme.typography.titleSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (isLoadingSubtitle && inlineValue == null) {
                    NativeSkeletonBlock(
                        cornerRadius = 4.dp,
                        role = SkeletonSurfaceRole.Bar,
                        modifier = Modifier
                            .padding(top = 2.dp)
                            .size(width = 62.dp, height = 12.dp),
                    )
                } else if (!subtitle.isNullOrBlank()) {
                    Text(
                        text = subtitle,
                        color = colors.textSecondary,
                        style = MaterialTheme.typography.bodySmall,
                        maxLines = subtitleMaxLines,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Spacer(Modifier.width(8.dp))
            if (trailing != null) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    content = trailing,
                )
            } else {
                if (isLoadingSubtitle && inlineValue != null) {
                    NativeSkeletonBlock(
                        cornerRadius = 4.dp,
                        role = SkeletonSurfaceRole.Bar,
                        modifier = Modifier.size(width = 52.dp, height = 12.dp),
                    )
                    if (onClick != null) Spacer(Modifier.width(6.dp))
                } else if (!inlineValue.isNullOrBlank()) {
                    if (inlineValueBadgeTint != null) {
                        NativeAdaptiveBadge(text = inlineValue, tint = inlineValueBadgeTint)
                    } else {
                        Text(
                            text = inlineValue,
                            color = colors.textSecondary,
                            style = MaterialTheme.typography.bodySmall,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.widthIn(max = 160.dp),
                        )
                    }
                    if (onClick != null) Spacer(Modifier.width(4.dp))
                }
                if (onClick != null) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                        contentDescription = null,
                        tint = colors.textMuted,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
        }
        if (bottomContent != null) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 52.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                content = bottomContent,
            )
        }
    }
}

/**
 * 规范化设置开关行：复用 `NativeSettingsItemRow` 的圆形图标容器与 68dp 文本基线。
 */
@Composable
fun NativeSettingsToggleRow(
    icon: ImageVector,
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    subtitleMaxLines: Int = 2,
    iconTint: Color? = null,
    iconContainerColor: Color? = null,
    enabled: Boolean = true,
    bottomContent: (@Composable ColumnScope.() -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    val toggleModifier = Modifier.toggleable(
        value = checked,
        enabled = enabled,
        role = Role.Switch,
        onValueChange = onCheckedChange,
    )
    NativeSettingsItemRow(
        icon = icon,
        title = title,
        subtitle = subtitle,
        subtitleMaxLines = subtitleMaxLines,
        iconTint = iconTint,
        iconContainerColor = iconContainerColor,
        modifier = if (bottomContent == null) modifier.then(toggleModifier) else modifier,
        headerModifier = if (bottomContent != null) toggleModifier else Modifier,
        trailing = {
            Switch(
                checked = checked,
                onCheckedChange = null,
                enabled = enabled,
                colors = SwitchDefaults.colors(
                    checkedThumbColor = colors.primaryButtonFg,
                    checkedTrackColor = colors.accent,
                ),
            )
        },
        bottomContent = bottomContent,
    )
}

/**
 * iOS 设置风格单行表单录入行：
 * 左侧固定清晰标签（Label），右侧无边框右对齐文本输入框（`BasicTextField`），
 * 支持密码显隐、快速清空、错误提示与等宽数字输入，彻底取代传统矩形边框输入框。
 */
@Composable
fun NativeFormInputRow(
    label: String,
    value: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    placeholder: String = "",
    subtitle: String? = null,
    errorText: String? = null,
    enabled: Boolean = true,
    isPassword: Boolean = false,
    monospace: Boolean = false,
    showClearButton: Boolean = true,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    var passwordVisible by remember { mutableStateOf(false) }
    val visualTransformation = if (isPassword && !passwordVisible) {
        PasswordVisualTransformation()
    } else {
        VisualTransformation.None
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 52.dp)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(
                modifier = Modifier.widthIn(max = 148.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = label,
                    color = if (!errorText.isNullOrBlank()) colors.danger else colors.textPrimary,
                    fontSize = GeneratedDesignTokens.Controls.FORM_LABEL_SP.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (!subtitle.isNullOrBlank()) {
                    Text(
                        text = subtitle,
                        color = colors.textMuted,
                        fontSize = GeneratedDesignTokens.Controls.FORM_SUBTITLE_SP.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Box(
                modifier = Modifier
                    .weight(1f)
                    .defaultMinSize(minHeight = 44.dp),
                contentAlignment = Alignment.CenterEnd,
            ) {
                if (value.isEmpty() && placeholder.isNotEmpty()) {
                    Text(
                        text = placeholder,
                        color = colors.textMuted,
                        fontSize = GeneratedDesignTokens.Controls.FORM_VALUE_SP.sp,
                        textAlign = TextAlign.End,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                BasicTextField(
                    value = value,
                    onValueChange = onValueChange,
                    enabled = enabled,
                    singleLine = true,
                    visualTransformation = visualTransformation,
                    keyboardOptions = keyboardOptions,
                    keyboardActions = keyboardActions,
                    textStyle = TextStyle(
                        color = if (enabled) colors.textPrimary else colors.textMuted,
                        fontSize = GeneratedDesignTokens.Controls.FORM_VALUE_SP.sp,
                        fontFamily = if (monospace) FontFamily.Monospace else FontFamily.Default,
                        textAlign = TextAlign.End,
                    ),
                    cursorBrush = SolidColor(colors.accent),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (isPassword && enabled) {
                IconButton(
                    onClick = { passwordVisible = !passwordVisible },
                    modifier = Modifier.minimumInteractiveComponentSize(),
                ) {
                    Icon(
                        imageVector = if (passwordVisible) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility,
                        contentDescription = moviePilotText(if (passwordVisible) "隐藏密码" else "显示密码"),
                        tint = colors.textMuted,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
            if (showClearButton && enabled && value.isNotEmpty()) {
                IconButton(
                    onClick = { onValueChange("") },
                    modifier = Modifier.minimumInteractiveComponentSize(),
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Cancel,
                        contentDescription = moviePilotText("清空"),
                        tint = colors.textMuted.copy(alpha = 0.72f),
                        modifier = Modifier.size(18.dp),
                    )
                }
            }
            if (trailing != null) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    content = trailing,
                )
            }
        }
        if (!errorText.isNullOrBlank()) {
            Text(
                text = errorText,
                color = colors.danger,
                fontSize = 12.sp,
                lineHeight = 16.sp,
            )
        }
    }
}

/**
 * iOS 设置风格多行表单录入行（用于 Cookie、描述、自定义识别词、脚本等长文本）：
 * 顶部为左标签 + 右侧快捷清空按钮，下方为无边框自适应多行输入区。
 */
@Composable
fun NativeFormMultilineRow(
    label: String,
    value: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    placeholder: String = "",
    subtitle: String? = null,
    enabled: Boolean = true,
    monospace: Boolean = false,
    minLines: Int = 2,
    maxLines: Int = 6,
    showClearButton: Boolean = true,
) {
    val colors = LocalMoviePilotColors.current
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(text = label, color = colors.textPrimary, fontSize = GeneratedDesignTokens.Controls.FORM_LABEL_SP.sp)
                if (!subtitle.isNullOrBlank()) {
                    Text(text = subtitle, color = colors.textMuted, fontSize = GeneratedDesignTokens.Controls.FORM_SUBTITLE_SP.sp)
                }
            }
            if (showClearButton && enabled && value.isNotEmpty()) {
                IconButton(
                    onClick = { onValueChange("") },
                    modifier = Modifier.minimumInteractiveComponentSize(),
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Cancel,
                        contentDescription = moviePilotText("清空"),
                        tint = colors.textMuted.copy(alpha = 0.72f),
                        modifier = Modifier.size(18.dp),
                    )
                }
            }
        }
        Box(modifier = Modifier.fillMaxWidth()) {
            if (value.isEmpty() && placeholder.isNotEmpty()) {
                Text(
                    text = placeholder,
                    color = colors.textMuted,
                    fontSize = GeneratedDesignTokens.Controls.FORM_VALUE_SP.sp,
                    lineHeight = 20.sp,
                    fontFamily = if (monospace) FontFamily.Monospace else FontFamily.Default,
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                enabled = enabled,
                singleLine = false,
                minLines = minLines,
                maxLines = maxLines,
                textStyle = TextStyle(
                    color = if (enabled) colors.textPrimary else colors.textMuted,
                    fontSize = GeneratedDesignTokens.Controls.FORM_VALUE_SP.sp,
                    lineHeight = 20.sp,
                    fontFamily = if (monospace) FontFamily.Monospace else FontFamily.Default,
                ),
                cursorBrush = SolidColor(colors.accent),
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

/**
 * iOS 设置风格表单开关行（无前置图标，适用于弹窗与二级表单卡片内）。
 */
@Composable
fun NativeFormToggleRow(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    enabled: Boolean = true,
) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 52.dp)
            .toggleable(
                value = checked,
                enabled = enabled,
                role = Role.Switch,
                onValueChange = onCheckedChange,
            )
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(text = label, color = colors.textPrimary, fontSize = GeneratedDesignTokens.Controls.FORM_LABEL_SP.sp)
            if (!subtitle.isNullOrBlank()) {
                Text(text = subtitle, color = colors.textSecondary, fontSize = GeneratedDesignTokens.Controls.FORM_SUBTITLE_SP.sp)
            }
        }
        Switch(
            checked = checked,
            onCheckedChange = null,
            enabled = enabled,
            colors = SwitchDefaults.colors(
                checkedThumbColor = colors.primaryButtonFg,
                checkedTrackColor = colors.accent,
            ),
        )
    }
}

/**
 * 统一无边框胶囊搜索栏（替代散落的 `OutlinedTextField` 搜索/过滤框）。
 */
@Composable
fun NativeFormSearchBar(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(
        modifier = modifier.fillMaxWidth(),
        padding = 0.dp,
        cornerRadius = 16.dp,
        showsShadow = false,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .padding(horizontal = 14.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(
                imageVector = Icons.Rounded.Search,
                contentDescription = null,
                tint = colors.textMuted,
                modifier = Modifier.size(18.dp),
            )
            Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                if (value.isEmpty()) {
                    Text(
                        text = placeholder,
                        color = colors.textMuted,
                        fontSize = 14.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                BasicTextField(
                    value = value,
                    onValueChange = onValueChange,
                    singleLine = true,
                    keyboardOptions = keyboardOptions,
                    keyboardActions = keyboardActions,
                    textStyle = TextStyle(color = colors.textPrimary, fontSize = 14.sp),
                    cursorBrush = SolidColor(colors.accent),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (value.isNotEmpty()) {
                Box(
                    modifier = Modifier
                        .size(44.dp)
                        .minimumInteractiveComponentSize()
                        .clip(CircleShape)
                        .clickable { onValueChange("") },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Close,
                        contentDescription = moviePilotText("清空"),
                        tint = colors.textMuted,
                        modifier = Modifier.size(16.dp),
                    )
                }
            }
            if (trailing != null) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    content = trailing,
                )
            }
        }
    }
}
