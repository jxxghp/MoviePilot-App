// 由 shared/forms/site.json 生成，请通过 tools/sync-all.py 同步。
/// 站点系统设置的字段、单位和可选项。
public enum SiteFormOptions {
  public static let fields: [(key: String, title: String, kind: String)] = [
    ("SITEDATA_REFRESH_INTERVAL", "数据刷新间隔", "hours"),
    ("SEARCH_RESOURCE_PAGES", "搜索资源页数", "pages"),
    ("BROWSER_EMULATION", "浏览器仿真", "browser"),
    ("FLARESOLVERR_URL", "FlareSolverr 地址", "text"),
    ("OCR_HOST", "OCR 服务地址", "text"),
    ("SITE_USER_AGENT", "默认 User-Agent", "text"),
    ("SITE_MESSAGE", "读取并发送站点消息", "toggle"),
    ("COOKIECLOUD_ENABLE_LOCAL", "启用本地服务", "toggle"),
    ("COOKIECLOUD_HOST", "服务地址", "text"),
    ("COOKIECLOUD_KEY", "用户 Key", "secret"),
    ("COOKIECLOUD_PASSWORD", "加密密码", "secret"),
    ("COOKIECLOUD_AUTH_HEADER", "本地上传验证值", "secret"),
    ("COOKIECLOUD_INTERVAL", "自动同步间隔", "minutes"),
    ("COOKIECLOUD_BLACKLIST", "同步黑名单", "text"),
  ]
  public static let hours: [(key: String, title: String)] = [
    ("1", "每小时"),
    ("6", "每 6 小时"),
    ("12", "每 12 小时"),
    ("24", "每天"),
    ("168", "每周"),
    ("0", "关闭"),
  ]
  public static let minutes: [(key: String, title: String)] = [
    ("60", "每小时"),
    ("360", "每 6 小时"),
    ("720", "每 12 小时"),
    ("1440", "每天"),
    ("10080", "每周"),
    ("43200", "每月"),
    ("0", "关闭"),
  ]
  public static let browser: [(key: String, title: String)] = [
    ("cloakbrowser", "CloakBrowser"),
    ("flaresolverr", "FlareSolverr"),
  ]
}
