// 由 shared/forms/site.json 生成，请通过 tools/sync-all.py 同步。
package com.moviepilot.rustbridge

/** 站点系统设置的字段、单位和可选项。 */
object SiteFormOptions {
    val fields = listOf(
        Triple("SITEDATA_REFRESH_INTERVAL", "数据刷新间隔", "hours"),
        Triple("SEARCH_RESOURCE_PAGES", "搜索资源页数", "pages"),
        Triple("BROWSER_EMULATION", "浏览器仿真", "browser"),
        Triple("FLARESOLVERR_URL", "FlareSolverr 地址", "text"),
        Triple("OCR_HOST", "OCR 服务地址", "text"),
        Triple("SITE_USER_AGENT", "默认 User-Agent", "text"),
        Triple("SITE_MESSAGE", "读取并发送站点消息", "toggle"),
        Triple("COOKIECLOUD_ENABLE_LOCAL", "启用本地服务", "toggle"),
        Triple("COOKIECLOUD_HOST", "服务地址", "text"),
        Triple("COOKIECLOUD_KEY", "用户 Key", "secret"),
        Triple("COOKIECLOUD_PASSWORD", "加密密码", "secret"),
        Triple("COOKIECLOUD_AUTH_HEADER", "本地上传验证值", "secret"),
        Triple("COOKIECLOUD_INTERVAL", "自动同步间隔", "minutes"),
        Triple("COOKIECLOUD_BLACKLIST", "同步黑名单", "text"),
    )
    val hours = listOf(
        Pair("1", "每小时"),
        Pair("6", "每 6 小时"),
        Pair("12", "每 12 小时"),
        Pair("24", "每天"),
        Pair("168", "每周"),
        Pair("0", "关闭"),
    )
    val minutes = listOf(
        Pair("60", "每小时"),
        Pair("360", "每 6 小时"),
        Pair("720", "每 12 小时"),
        Pair("1440", "每天"),
        Pair("10080", "每周"),
        Pair("43200", "每月"),
        Pair("0", "关闭"),
    )
    val browser = listOf(
        Pair("cloakbrowser", "CloakBrowser"),
        Pair("flaresolverr", "FlareSolverr"),
    )
}
