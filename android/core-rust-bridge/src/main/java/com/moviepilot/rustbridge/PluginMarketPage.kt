package com.moviepilot.rustbridge

/** 普通读取复用快照，列表刷新重建快照，只有用户点刷新按钮时才重新读取上游索引。 */
enum class PluginMarketRefresh { NONE, SNAPSHOT, UPSTREAM }

/** 市场查询条件，保留同名多选参数与完整来源键。 */
data class PluginMarketQuery(
    val keyword: String, val sort: String, val authors: Set<String>, val labels: Set<String>, val repos: Set<String>,
) {
    /** 按照服务端字段名生成分页请求，默认顺序保留来源优先级。 */
    fun parameters(page: Int, refresh: PluginMarketRefresh): List<Pair<String, String>> = buildList {
        add("page" to page.toString())
        add("count" to "20")
        add("view" to "all")
        add("keyword" to keyword.trim())
        add("sort_by" to when (sort) {
            "installs" -> "count"
            "rating" -> "average_rating"
            "name" -> "plugin_name"
            "latest" -> "latest"
            else -> "default"
        })
        if (page == 1) {
            when (refresh) {
                PluginMarketRefresh.UPSTREAM -> add("force" to "true")
                PluginMarketRefresh.SNAPSHOT -> add("refresh" to "true")
                PluginMarketRefresh.NONE -> Unit
            }
        }
        authors.sorted().forEach { add("author" to it) }
        labels.sorted().forEach { add("label" to it) }
        repos.sorted().forEach { add("repo" to it) }
    }
}

/** 同一快照下的插件卡片与首屏全局数据。 */
data class PluginMarketPage(
    val items: List<PluginItemDto>, val total: Int, val revision: String, val updates: List<PluginItemDto>,
    val authors: List<String>, val labels: List<String>, val repos: List<String>, val stale: Boolean,
)
