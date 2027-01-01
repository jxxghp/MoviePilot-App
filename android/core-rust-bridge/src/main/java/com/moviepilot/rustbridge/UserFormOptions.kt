// 由 shared/forms/user.json 生成，请通过 tools/sync-all.py 同步。
package com.moviepilot.rustbridge

/** 三端用户资料和功能权限选项。 */
object UserFormOptions {
    val channels: Map<String, String> = mapOf(
        "wechat_userid" to "企业微信",
        "wechatclawbot_userid" to "微信 ClawBot",
        "telegram_userid" to "Telegram",
        "slack_userid" to "Slack",
        "discord_userid" to "Discord",
        "vocechat_userid" to "VoceChat",
        "synologychat_userid" to "Synology Chat",
        "douban_userid" to "豆瓣用户",
    )
    val categories: Map<String, String> = mapOf(
        "discovery" to "发现",
        "search" to "搜索",
        "subscribe" to "订阅",
        "manage" to "管理",
        "library" to "媒体库",
        "agent" to "智能助手",
    )
    val features: Map<String, String> = mapOf(
        "discovery.recommend" to "推荐",
        "discovery.explore" to "探索",
        "search.resource" to "资源搜索",
        "subscribe.movie" to "电影订阅",
        "subscribe.tv" to "电视剧订阅",
        "subscribe.music" to "音乐订阅",
        "subscribe.calendar" to "订阅日历",
        "subscribe.share" to "订阅分享",
        "manage.workflow" to "工作流",
        "manage.downloading" to "正在下载",
        "manage.history" to "历史记录",
        "manage.filemanager" to "文件管理",
        "manage.site" to "站点管理",
    )
}
