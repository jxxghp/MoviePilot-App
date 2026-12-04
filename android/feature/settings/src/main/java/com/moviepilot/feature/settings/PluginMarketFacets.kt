package com.moviepilot.feature.settings

import com.moviepilot.rustbridge.PluginItemDto
import java.net.URI

/** 插件市场仓库筛选项；key 保留 API 原始仓库 URL，避免展示标签丢失来源身份。 */
data class PluginMarketRepositoryOption(
    val key: String,
    val label: String,
)

/** 解析插件市场标签（与市场卡片的标签格式兼容）。 */
fun pluginMarketLabelValues(raw: String): List<String> =
    raw.split(',', '，', ' ', '\t', '\n', '\r')
        .map(String::trim)
        .filter(String::isNotEmpty)
        .distinct()

/** 按中英文逗号拆分联合署名，保留作者姓名内部空格。 */
fun pluginMarketAuthorValues(raw: String): List<String> =
    raw.split(',', '，').map(String::trim).filter(String::isNotEmpty).distinct()

/** 从当前完整市场快照生成作者筛选选项。 */
fun pluginMarketAuthorOptions(items: List<PluginItemDto>): List<String> =
    items.asSequence()
        .flatMap { pluginMarketAuthorValues(it.author).asSequence() }
        .distinct()
        .sortedWith(String.CASE_INSENSITIVE_ORDER)
        .toList()

/** 从当前完整市场快照生成标签筛选选项。 */
fun pluginMarketLabelOptions(items: List<PluginItemDto>): List<String> =
    items.asSequence()
        .flatMap { it.labels.asSequence().flatMap(::pluginMarketLabelValues) }
        .distinct()
        .sortedWith(String.CASE_INSENSITIVE_ORDER)
        .toList()

/** 规范化仓库 URL 的比较键，保留仓库真实 URL，不把显示名作为过滤身份。 */
fun pluginMarketRepositoryKey(raw: String): String = raw.trim().trimEnd('/')

/** 为仓库 URL 生成紧凑且可读的筛选菜单标签。 */
fun pluginMarketRepositoryLabel(raw: String): String {
    val value = raw.trim()
    if (value.startsWith("local://", ignoreCase = true)) return "本地插件"
    val uri = runCatching { URI(value) }.getOrNull() ?: return value
    val segments = uri.path.orEmpty().split('/').filter(String::isNotBlank)
    val host = uri.host.orEmpty().lowercase()
    if ((host == "github.com" || host == "www.github.com" || host == "raw.githubusercontent.com") && segments.size >= 2) {
        val repository = "${segments[0]}/${segments[1].removeSuffix(".git")}"
        val source = segments.drop(2).joinToString("/")
        return if (source.isEmpty()) repository else "$repository · $source"
    }
    val path = segments.joinToString("/")
    return when {
        host.isNotBlank() && path.isNotBlank() -> "$host/$path"
        host.isNotBlank() -> host
        else -> value
    }
}

/** 从当前完整市场快照生成仓库选项。 */
fun pluginMarketRepositoryOptions(items: List<PluginItemDto>): List<PluginMarketRepositoryOption> {
    val distinct = items.asSequence()
        .map { pluginMarketRepositoryKey(it.repoUrl) }
        .filter(String::isNotEmpty)
        .distinct()
        .map { key -> PluginMarketRepositoryOption(key, pluginMarketRepositoryLabel(key)) }
        .toList()
    val duplicateLabels = distinct.groupingBy { it.label }.eachCount()
    return distinct
        .map { option ->
            if (duplicateLabels[option.label] == 1) option
            else option.copy(label = "${option.label} · ${option.key}")
        }
        .sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.label })
}

/** 按网页规则在客户端过滤：筛选维度之间 AND，同一维度多选 OR。 */
fun filterPluginMarketItems(
    items: List<PluginItemDto>,
    authors: Set<String> = emptySet(),
    labels: Set<String> = emptySet(),
    repositories: Set<String> = emptySet(),
): List<PluginItemDto> = items.filter { item ->
    (authors.isEmpty() || pluginMarketAuthorValues(item.author).any(authors::contains)) &&
        (labels.isEmpty() || pluginMarketLabelValues(item.labels.joinToString(",")).any(labels::contains)) &&
        (repositories.isEmpty() || pluginMarketRepositoryKey(item.repoUrl) in repositories)
}
