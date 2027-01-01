// 由 shared/forms/user.json 生成，请通过 tools/sync-all.py 同步。
/// 三端用户资料和功能权限选项。
public enum UserFormOptions {
  public static let channels: [(key: String, title: String)] = [
    ("wechat_userid", "企业微信"),
    ("wechatclawbot_userid", "微信 ClawBot"),
    ("telegram_userid", "Telegram"),
    ("slack_userid", "Slack"),
    ("discord_userid", "Discord"),
    ("vocechat_userid", "VoceChat"),
    ("synologychat_userid", "Synology Chat"),
    ("douban_userid", "豆瓣用户"),
  ]
  public static let categories: [(key: String, title: String)] = [
    ("discovery", "发现"),
    ("search", "搜索"),
    ("subscribe", "订阅"),
    ("manage", "管理"),
    ("library", "媒体库"),
    ("agent", "智能助手"),
  ]
  public static let features: [(key: String, title: String)] = [
    ("discovery.recommend", "推荐"),
    ("discovery.explore", "探索"),
    ("search.resource", "资源搜索"),
    ("subscribe.movie", "电影订阅"),
    ("subscribe.tv", "电视剧订阅"),
    ("subscribe.music", "音乐订阅"),
    ("subscribe.calendar", "订阅日历"),
    ("subscribe.share", "订阅分享"),
    ("manage.workflow", "工作流"),
    ("manage.downloading", "正在下载"),
    ("manage.history", "历史记录"),
    ("manage.filemanager", "文件管理"),
    ("manage.site", "站点管理"),
  ]
}
