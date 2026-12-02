package com.moviepilot.feature.settings

import com.moviepilot.rustbridge.PluginItemDto
import org.junit.Assert.assertEquals
import org.junit.Test

class PluginMarketFacetsTest {
    @Test
    fun selectedValuesUseOrWithinFacetAndAndAcrossFacets() {
        val items = listOf(
            PluginItemDto(id = "a", author = "Alice", labels = listOf("video", "movie"), repoUrl = "https://github.com/example/one"),
            PluginItemDto(id = "b", author = "Bob", labels = listOf("audio"), repoUrl = "https://github.com/example/one"),
            PluginItemDto(id = "c", author = "Alice", labels = listOf("audio"), repoUrl = "https://github.com/example/two"),
            PluginItemDto(id = "d", author = "Alice", labels = listOf("video"), repoUrl = "https://github.com/example/one"),
        )

        val result = filterPluginMarketItems(
            items = items,
            authors = setOf("Alice", "Bob"),
            labels = setOf("video", "audio"),
            repositories = setOf("https://github.com/example/one"),
        )

        assertEquals(listOf("a", "b", "d"), result.map { it.id })
    }

    @Test
    fun authorsSplitJointCreditsWithoutSplittingNames() {
        val items = listOf(
            PluginItemDto(id = "joint", author = " Alice Smith，Bob, Alice Smith "),
            PluginItemDto(id = "blank", author = "  "),
        )
        assertEquals(listOf("Alice Smith", "Bob"), pluginMarketAuthorOptions(items))
        assertEquals(listOf("joint"), filterPluginMarketItems(items, authors = setOf("Bob")).map { it.id })
        assertEquals(emptyList<String>(), filterPluginMarketItems(items, authors = setOf("Alice")).map { it.id })
    }

    @Test
    fun emptySelectionPreservesSourceOrderAndMissingMetadata() {
        val items = listOf(PluginItemDto(id = "b"), PluginItemDto(id = "a", author = "Alice"))
        assertEquals(items, filterPluginMarketItems(items))
        assertEquals(emptyList<String>(), pluginMarketLabelOptions(items))
        assertEquals(emptyList<PluginMarketRepositoryOption>(), pluginMarketRepositoryOptions(items))
    }

    @Test
    fun completeSnapshotOptionsDoNotShrinkWithOtherSelectedFacets() {
        val items = listOf(
            PluginItemDto(id = "a", author = "Alice", labels = listOf("video, tools")),
            PluginItemDto(id = "b", author = "Bob", labels = listOf("audio")),
        )
        assertEquals(listOf("Alice", "Bob"), pluginMarketAuthorOptions(items))
        assertEquals(listOf("audio", "tools", "video"), pluginMarketLabelOptions(items))
        assertEquals(listOf("a"), filterPluginMarketItems(items, labels = setOf("tools")).map { it.id })
        assertEquals(listOf("Alice", "Bob"), pluginMarketAuthorOptions(items))
    }

    @Test
    fun repositoryBranchesRemainDistinctAndTrailingSlashesMatch() {
        val items = listOf(
            PluginItemDto(id = "main", repoUrl = "https://raw.githubusercontent.com/acme/plugins/main/"),
            PluginItemDto(id = "dev", repoUrl = "https://raw.githubusercontent.com/acme/plugins/dev/"),
        )
        val options = pluginMarketRepositoryOptions(items)
        assertEquals(2, options.map { it.label }.distinct().size)
        assertEquals(listOf("main"), filterPluginMarketItems(items, repositories = setOf("https://raw.githubusercontent.com/acme/plugins/main")).map { it.id })
    }

    @Test
    fun labelParserSupportsChineseCommaAndRepeatedSeparators() {
        assertEquals(listOf("媒体库", "订阅", "工具"), pluginMarketLabelValues(" 媒体库，订阅, 工具  "))
    }

    @Test
    fun repositoryOptionsKeepRepositoryIdentityAndDisambiguateLabels() {
        val items = listOf(
            PluginItemDto(id = "a", repoUrl = "https://github.com/acme/plugins.git"),
            PluginItemDto(id = "b", repoUrl = "https://raw.githubusercontent.com/acme/plugins/main"),
            PluginItemDto(id = "c", repoUrl = "local://plugin/demo"),
        )

        val options = pluginMarketRepositoryOptions(items)

        assertEquals(setOf("https://github.com/acme/plugins.git", "https://raw.githubusercontent.com/acme/plugins/main", "local://plugin/demo"), options.map { it.key }.toSet())
        assertEquals(2, options.map { it.label }.filter { it.startsWith("acme/plugins") }.distinct().size)
        assertEquals("本地插件", options.single { it.key.startsWith("local://") }.label)
    }
}
