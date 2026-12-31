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
