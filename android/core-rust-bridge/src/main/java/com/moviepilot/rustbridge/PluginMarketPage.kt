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

/** 旧版服务端没有分页市场接口，使用返回的完整市场列表补齐首屏筛选、排序与更新选项。 */
internal fun legacyPluginMarketPage(query: PluginMarketQuery, all: List<PluginItemDto>): PluginMarketPage {
    val keyword = query.keyword.trim().lowercase()
    fun authorValues(raw: String) = raw.split(',', '，').map { it.trim() }.filter { it.isNotEmpty() }.distinct()
    fun repoKey(raw: String): String {
        val trimmed = raw.trim()
        return if (trimmed.startsWith("local://", ignoreCase = true)) "local://" else trimmed.trimEnd('/')
    }
    val selectedRepos = query.repos.map(::repoKey).toSet()
    val filtered = all.filter { item ->
        (keyword.isEmpty() || listOf(item.id, item.name, item.desc, item.author).any { it.lowercase().contains(keyword) } ||
            item.labels.any { it.lowercase().contains(keyword) }) &&
            (query.authors.isEmpty() || authorValues(item.author).any(query.authors::contains)) &&
            (query.labels.isEmpty() || item.labels.any(query.labels::contains)) &&
            (selectedRepos.isEmpty() || repoKey(item.repoUrl) in selectedRepos)
    }.let { items ->
        when (query.sort) {
            "latest" -> items.sortedWith(
                compareBy<PluginItemDto>({ if (it.addTime > 0) it.addTime else Int.MAX_VALUE }, { it.name.lowercase() }),
            )
            "installs" -> items.sortedByDescending { it.installCount }
            "rating" -> items.sortedByDescending { it.averageRating }
            "name" -> items.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })
            else -> items
        }
    }
    val revisionSource = all.joinToString("|") { "${it.id}@${it.version}@${it.installed}@${it.hasUpdate}" }
    return PluginMarketPage(
        items = filtered,
        total = filtered.size,
        revision = "legacy:${all.size}:${revisionSource.hashCode()}",
        updates = all.filter { it.hasUpdate },
        authors = all.flatMap { authorValues(it.author) }.distinct().sortedWith(String.CASE_INSENSITIVE_ORDER),
        labels = all.flatMap { it.labels }.filter { it.isNotEmpty() }.distinct().sortedWith(String.CASE_INSENSITIVE_ORDER),
        repos = all.map { repoKey(it.repoUrl) }
            .filter { it.isNotEmpty() }
            .distinct()
            .sortedWith(compareBy<String>({ it != "local://" }).then(String.CASE_INSENSITIVE_ORDER)),
        stale = false,
    )
}
