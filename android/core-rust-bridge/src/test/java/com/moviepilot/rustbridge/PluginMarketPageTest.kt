package com.moviepilot.rustbridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** 验证插件列表请求和服务端支持的排序及多选参数保持一致。 */
class PluginMarketPageTest {
    /** 手动刷新直接读取上游索引，保留当前查询；安装后重建快照不再拉一次仓库。 */
    @Test
    fun firstPageDistinguishesUpstreamSyncFromSnapshotRefresh() {
        val query = PluginMarketQuery("  整理 ", "latest", setOf("B", "A"), emptySet(), setOf("local://"))
        val normal = query.parameters(1, PluginMarketRefresh.NONE)
        assertFalse(normal.any { it.first == "refresh" || it.first == "force" })
        val upstream = query.parameters(1, PluginMarketRefresh.UPSTREAM)
        assertEquals(listOf("true"), upstream.filter { it.first == "force" }.map { it.second })
        assertEquals(normal, upstream.filterNot { it.first == "force" })
        val snapshot = query.parameters(1, PluginMarketRefresh.SNAPSHOT)
        assertEquals("true", snapshot.toMap()["refresh"])
        assertEquals(normal, snapshot.filterNot { it.first == "refresh" })
    }

    /** 旧版服务端完整清单在本地按首屏筛选、排序并生成完整选项，保持最新排序与本地仓库语义与服务端一致。 */
    @Test
    fun legacyMarketPageAppliesFiltersSortingAndOptions() {
        val all = listOf(
            PluginItemDto(id = "a", name = "Bravo", author = "Alice，Bob", labels = listOf("电影"), repoUrl = "https://github.com/acme/one/", hasUpdate = false),
            PluginItemDto(id = "b", name = "Alpha", author = "Bob", labels = listOf("剧集"), repoUrl = "https://github.com/acme/two", hasUpdate = true, addTime = 5),
            PluginItemDto(id = "c", name = "Charlie", author = "Alice", labels = listOf("电影", "工具"), repoUrl = "local://", addTime = 20),
            PluginItemDto(id = "d", name = "Delta", author = "Alice", labels = listOf("工具"), repoUrl = "local://custom/dir", addTime = 0),
        )
        val query = PluginMarketQuery("alpha", "name", setOf("Bob"), setOf("剧集"), setOf("https://github.com/acme/two"))
        val page = legacyPluginMarketPage(query, all)
        assertEquals(listOf("b"), page.items.map { it.id })
        assertEquals(1, page.total)
        assertEquals(listOf("b"), page.updates.map { it.id })
        assertEquals(listOf("Alice", "Bob"), page.authors)
        assertEquals(listOf("剧集", "工具", "电影"), page.labels)
        // 本地仓库保留 local:// 且置顶，不被去尾斜杠截成 local:。
        assertEquals(listOf("local://", "https://github.com/acme/one", "https://github.com/acme/two"), page.repos)
        // latest 排序将正数 addTime（值越小越新）排在 0/缺失之前。
        val latest = legacyPluginMarketPage(PluginMarketQuery("", "latest", emptySet(), emptySet(), emptySet()), all)
        assertEquals(listOf("b", "c", "a", "d"), latest.items.map { it.id })
        // 按 local:// 筛选同时命中 local:// 与 local://子路径。
        val localOnly = legacyPluginMarketPage(PluginMarketQuery("", "default", emptySet(), emptySet(), setOf("local://")), all)
        assertEquals(listOf("c", "d"), localOnly.items.map { it.id })
        assertEquals(4, legacyPluginMarketPage(PluginMarketQuery("", "installs", emptySet(), emptySet(), emptySet()), all).total)
    }

    /** 续页保留全部筛选值，不再次触发刷新。 */
    @Test
    fun continuationKeepsSelections() {
        val query = PluginMarketQuery("  整理 ", "rating", setOf("B", "A"), setOf("电影"), setOf("local://"))
        val params = query.parameters(2, PluginMarketRefresh.NONE)
        assertEquals(params, query.parameters(2, PluginMarketRefresh.UPSTREAM))
        assertEquals(params, query.parameters(2, PluginMarketRefresh.SNAPSHOT))
        assertEquals(listOf("A", "B"), params.filter { it.first == "author" }.map { it.second })
        assertEquals("整理", params.toMap()["keyword"])
        assertEquals("local://", params.toMap()["repo"])
        assertEquals("电影", params.toMap()["label"])
        assertEquals("2", params.toMap()["page"])
        assertEquals("20", params.toMap()["count"])
        assertEquals("average_rating", params.toMap()["sort_by"])
        assertFalse(params.toMap().containsKey("refresh"))
    }
}
