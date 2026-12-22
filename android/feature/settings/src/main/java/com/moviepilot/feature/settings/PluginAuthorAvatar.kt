package com.moviepilot.feature.settings

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AccountCircle
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import coil.request.ImageRequest
import coil.size.Precision
import com.moviepilot.designsystem.LocalMoviePilotColors
import java.net.URI

private val githubAuthorName = Regex("[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}")

/**
 * 从作者主页提取 GitHub 主作者头像，不把主页 HTML 当图片加载。
 * 联合署名只取第一位；缺少主页时仅允许完整的合法 GitHub 用户名回退，避免拆分姓名后误认他人。
 * 输出固定为公开 HTTPS GitHub 图片地址，调用方继续经 Repository 的图片代理与缓存策略解析。
 */
internal fun resolvePluginAuthorAvatarUrl(authorUrl: String?, authorName: String): String? {
    val firstUrl = authorUrl.orEmpty().split(',', '，', ';', '；').first().trim()
    val uri = runCatching { URI(firstUrl) }.getOrNull()
    val owner = if (
        uri != null && uri.scheme?.lowercase() in setOf("http", "https") &&
        uri.host?.lowercase() in setOf("github.com", "www.github.com") && uri.rawUserInfo == null
    ) {
        uri.rawPath.orEmpty().split('/').firstOrNull(String::isNotEmpty)?.removeSuffix(".png")
    } else {
        null
    }
    val candidate = owner?.takeIf(githubAuthorName::matches)
        ?: authorName.split(',', '，', ';', '；').first().trim().takeIf(githubAuthorName::matches)
        ?: return null
    return "https://github.com/$candidate.png?size=64"
}

/** 插件作者圆形头像；加载中、地址缺失或请求失败时保留原人物占位，URL 改变后清除旧图状态。 */
@Composable
internal fun PluginAuthorAvatar(imageUrl: String?, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val colors = LocalMoviePilotColors.current
    val targetPx = with(LocalDensity.current) { 18.dp.roundToPx().coerceAtLeast(48) }
    var loaded by remember(imageUrl) { mutableStateOf(false) }
    var failed by remember(imageUrl) { mutableStateOf(false) }
    val request = remember(context, imageUrl, targetPx) {
        imageUrl?.takeIf(String::isNotBlank)?.let {
            ImageRequest.Builder(context)
                .data(it)
                .size(targetPx, targetPx)
                .precision(Precision.INEXACT)
                .build()
        }
    }
    Box(
        modifier = modifier.size(18.dp).clip(CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        if (!loaded || failed) {
            Icon(
                Icons.Rounded.AccountCircle,
                contentDescription = null,
                tint = colors.textMuted,
                modifier = Modifier.fillMaxSize(),
            )
        }
        if (request != null && !failed) {
            key(imageUrl) {
                AsyncImage(
                    model = request,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    onSuccess = { loaded = true },
                    onError = { failed = true },
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
    }
}
