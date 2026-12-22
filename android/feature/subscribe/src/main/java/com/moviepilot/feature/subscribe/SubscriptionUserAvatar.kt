package com.moviepilot.feature.subscribe

import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import com.moviepilot.designsystem.NativeNetworkEntityLogo

/** 账号或插件图片缺失/加载失败时回退对应原生图标；不改变原海报叠层与卡片布局。 */
@Composable
internal fun SubscriptionUserAvatar(
    username: String,
    imageUrl: String?,
    modifier: Modifier = Modifier,
    isPlugin: Boolean = false,
) {
    key(username, imageUrl, isPlugin) {
        NativeNetworkEntityLogo(
            imageUrl = imageUrl,
            kind = if (isPlugin) "plugin" else "avatar",
            value = username,
            size = 20.dp,
            cornerRadius = 10.dp,
            frameless = true,
            modifier = modifier.clearAndSetSemantics {
                contentDescription = if (isPlugin) "订阅来自插件：$username" else "订阅用户：$username"
            },
        )
    }
}
