package com.moviepilot.feature.subscribe

import com.moviepilot.rustbridge.SubscribeItemDto
import com.moviepilot.rustbridge.UserIdentity

/** 已归类的订阅来源头像；未知名字继续使用原有默认用户头像，不靠名字猜测插件。 */
internal data class SubscriptionAvatarSource(
    val imageUrl: String? = null,
    val isPlugin: Boolean = false,
)

/** 本认证代次的精确名称目录；空头像仍保留账号键，避免被同名插件替代。 */
internal data class SubscriptionAvatarDirectory(
    val users: Map<String, String?> = emptyMap(),
    val plugins: Map<String, String?> = emptyMap(),
)

/** 网页横图只取 backdrop || poster；加载失败不再请求备用图片。 */
internal fun subscriptionArtworkCandidates(sub: SubscribeItemDto): List<String> =
    listOfNotNull(subscriptionImageUrl(sub.backdrop) ?: subscriptionImageUrl(sub.poster))

/** 宽屏底板主色取自竖版 poster；字段缺失时才回退 backdrop，与网页的横图来源独立。 */
internal fun subscriptionToneImageUrl(sub: SubscribeItemDto): String? =
    subscriptionImageUrl(sub.poster) ?: subscriptionImageUrl(sub.backdrop)

/**
 * 判断右侧画窗是否缺少独立横版 backdrop 而回退到了竖版 poster（或两者为同一图片地址）。
 * 返回 true 时对背景做轻度氛围化模糊与加深融合，避免卡片左右出现同图套娃。
 */
internal fun subscriptionUsesPosterFallbackAsBackdrop(sub: SubscribeItemDto): Boolean {
    val poster = subscriptionImageUrl(sub.poster) ?: return false
    val backdrop = subscriptionImageUrl(sub.backdrop) ?: return true
    return backdrop == poster
}

private fun subscriptionImageUrl(value: String?): String? = value?.trim().takeUnless {
    it.isNullOrBlank() || it.equals("null", true) || it.equals("none", true)
}

/** 当前列表实际出现的订阅创建者；按网页合同使用去除首尾空格的精确名称。 */
internal fun subscriptionOwnerNames(subscriptions: List<SubscribeItemDto>): Set<String> =
    subscriptions.map { it.username.trim() }.filter(String::isNotBlank).toSet()

/**
 * 按固定 Web 合同先匹配当前账号/精确账号目录，再匹配已安装插件的 plugin_name。
 * username 不包含通用插件前缀或编码协议，不能根据 id、大小写相似、子串或外部名字猜测插件。
 * 插件 icon 已由仓库解析，必须原样使用，避免二次代理或把编码 URL 当作裸文件名。
 */
internal fun subscriptionAvatarSources(
    currentUser: UserIdentity?,
    ownerNames: Set<String>,
    directory: SubscriptionAvatarDirectory,
    resolveImage: (String?) -> String?,
): Map<String, SubscriptionAvatarSource> {
    if (currentUser == null || ownerNames.isEmpty()) return emptyMap()
    return buildMap {
        ownerNames.filter(String::isNotBlank).forEach { name ->
            when {
                name == currentUser.name -> put(name, SubscriptionAvatarSource(subscriptionAvatarImage(resolveImage(currentUser.avatar))))
                currentUser.isSuperuser && name in directory.users ->
                    put(name, SubscriptionAvatarSource(subscriptionAvatarImage(directory.users[name])))
                currentUser.isSuperuser && name in directory.plugins ->
                    put(name, SubscriptionAvatarSource(subscriptionAvatarImage(directory.plugins[name]), isPlugin = true))
            }
        }
    }
}

/** 仅过滤空图片标记，不解码、不重写仓库已经规范化的 URL。 */
private fun subscriptionAvatarImage(value: String?): String? = value?.takeUnless {
    it.isBlank() || it.trim().equals("null", true) || it.trim().equals("none", true)
}

/** 兼容仅消费用户 URL 的调用者；新页面应使用带来源类别的 subscriptionAvatarSources。 */
internal fun subscriptionUserAvatars(
    currentUser: UserIdentity?,
    ownerNames: Set<String>,
    directoryAvatars: Map<String, String>,
    resolveImage: (String?) -> String?,
): Map<String, String> = subscriptionAvatarSources(
    currentUser, ownerNames, SubscriptionAvatarDirectory(users = directoryAvatars), resolveImage,
).mapNotNull { (name, source) -> source.imageUrl?.let { name to it } }.toMap()
