package com.moviepilot.feature.dashboard

import com.moviepilot.rustbridge.PluginDashboardMetaDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 插件仪表盘多选、稳定身份和实例账号隔离的本地 JVM 回归测试。 */
class PluginDashboardSelectionTest {
    /** 默认按后端顺序选中前四项。 */
    @Test
    fun defaultSelectionUsesFirstFourInBackendOrder() {
        val metas = (1..6).map { meta("plugin-$it") }

        assertEquals(keys(metas.take(4)).toList(), defaultPluginDashboardSelection(metas).toList())
    }

    /** 默认上限在稳定键去重之后计算。 */
    @Test
    fun defaultSelectionDeduplicatesBeforeTakingFour() {
        val first = meta("a")
        val metas = listOf(first, first.copy(name = "改名"), meta("b"), meta("c"), meta("d"), meta("e"))

        assertEquals(keys(listOf(first, meta("b"), meta("c"), meta("d"))), defaultPluginDashboardSelection(metas))
    }

    /** 不足四项及空元数据均可生成默认值。 */
    @Test
    fun defaultSelectionHandlesFewerThanFourAndEmptyMetadata() {
        val metas = listOf(meta("a"), meta("b"))

        assertEquals(keys(metas), defaultPluginDashboardSelection(metas))
        assertEquals(emptySet<String>(), defaultPluginDashboardSelection(emptyList()))
    }

    /** 未保存过偏好时才启用默认选择。 */
    @Test
    fun missingStoredSelectionUsesDefaults() {
        val metas = (1..6).map { meta("plugin-$it") }

        assertEquals(defaultPluginDashboardSelection(metas), resolvePluginDashboardSelection(metas, null))
        assertEquals(emptySet<String>(), resolvePluginDashboardSelection(emptyList(), null))
    }

    /** 显式全不选不能退回默认前四项。 */
    @Test
    fun explicitlyEmptySelectionDoesNotRestoreDefaults() {
        val metas = listOf(meta("a"), meta("b"))
        val resolved = resolvePluginDashboardSelection(metas, emptySet())

        assertTrue(resolved.isEmpty())
        assertTrue(selectedPluginDashboardMetas(metas, resolved).isEmpty())
    }

    /** 手动加入第五项不会挤掉既有选择。 */
    @Test
    fun fifthPanelCanBeAddedWithoutRemovingEarlierSelections() {
        val metas = (1..6).map { meta("plugin-$it") }
        val initial = defaultPluginDashboardSelection(metas)
        val updated = updatePluginDashboardSelection(initial, metas[4], checked = true)

        assertEquals(keys(metas.take(5)), updated)
        assertEquals(metas.take(5), selectedPluginDashboardMetas(metas, updated))
        assertEquals(4, initial.size)
    }

    /** 保存及渲染阶段不限制选择数量。 */
    @Test
    fun storedSelectionAndRenderingAreNotLimitedToFour() {
        val metas = (1..7).map { meta("plugin-$it") }
        val stored = keys(metas)
        val resolved = resolvePluginDashboardSelection(metas, stored)

        assertEquals(stored, resolved)
        assertEquals(metas, selectedPluginDashboardMetas(metas, resolved))
    }

    /** 同一插件的不同面板 key 分别控制。 */
    @Test
    fun samePluginCanSelectMultiplePanelKeysIndependently() {
        val first = meta("plugin", "summary")
        val second = meta("plugin", "history")
        val selected = keys(listOf(first, second))

        assertNotEquals(pluginDashboardSelectionKey(first), pluginDashboardSelectionKey(second))
        assertEquals(listOf(first, second), selectedPluginDashboardMetas(listOf(first, second), selected))
        assertEquals(setOf(pluginDashboardSelectionKey(second)), updatePluginDashboardSelection(selected, first, false))
    }

    /** 旧冒号拼接发生碰撞时新键仍保持唯一。 */
    @Test
    fun selectionKeyAvoidsLegacyColonConcatenationCollisions() {
        val first = meta("a:b", "c")
        val second = meta("a", "b:c")

        assertEquals("${first.id}:${first.key}", "${second.id}:${second.key}")
        assertNotEquals(pluginDashboardSelectionKey(first), pluginDashboardSelectionKey(second))
        assertEquals(2, defaultPluginDashboardSelection(listOf(first, second)).size)
    }

    /** 空字符串、中文、换行及分隔符组合均不碰撞。 */
    @Test
    fun selectionKeyPreservesEmptyUnicodeAndDelimiterFields() {
        val values = listOf("", ":", "0:", "插件", "a:b", "\n", "😀")
        val metas = values.flatMap { id -> values.map { key -> meta(id, key) } }

        assertEquals(metas.size, metas.map(::pluginDashboardSelectionKey).distinct().size)
    }

    @Test
    fun displayNameDoesNotChangeSelectionIdentity() {
        val original = meta("plugin", "summary")
        val renamed = original.copy(name = "新的面板名称")

        assertEquals(pluginDashboardSelectionKey(original), pluginDashboardSelectionKey(renamed))
        assertEquals(listOf(renamed), selectedPluginDashboardMetas(listOf(renamed), keys(listOf(original))))
    }

    @Test
    fun storedUnknownKeysArePreservedWithoutAutomaticallySelectingNewPanels() {
        val metas = listOf(meta("visible"), meta("new"))
        val stored = linkedSetOf(pluginDashboardSelectionKey(metas[0]), "unknown:stored:key")

        assertEquals(stored, resolvePluginDashboardSelection(metas, stored))
        assertEquals(listOf(metas[0]), selectedPluginDashboardMetas(metas, stored))
    }

    @Test
    fun temporaryEmptyMetadataDoesNotEraseStoredPreferences() {
        val stored = keys(listOf(meta("disabled"))) + "unknown-key"

        assertEquals(stored, resolvePluginDashboardSelection(emptyList(), stored))
        assertTrue(selectedPluginDashboardMetas(emptyList(), stored).isEmpty())
    }

    @Test
    fun hiddenPanelIsSelectedAgainWhenItReappears() {
        val hidden = meta("temporarily-disabled", "panel")
        val stored = keys(listOf(hidden))
        val hiddenSelection = resolvePluginDashboardSelection(listOf(meta("other")), stored)
        val restoredSelection = resolvePluginDashboardSelection(listOf(hidden), hiddenSelection)

        assertEquals(stored, hiddenSelection)
        assertEquals(listOf(hidden), selectedPluginDashboardMetas(listOf(hidden), restoredSelection))
    }

    @Test
    fun selectedMetadataFollowsBackendOrderRatherThanSelectionOrder() {
        val metas = listOf(meta("c"), meta("a"), meta("b"))
        val selected = keys(metas.reversed())

        assertEquals(metas, selectedPluginDashboardMetas(metas, selected))
        assertEquals(metas.reversed(), selectedPluginDashboardMetas(metas.reversed(), selected))
    }

    @Test
    fun duplicateSelectedMetadataKeepsFirstBackendOccurrence() {
        val first = meta("plugin", "panel").copy(name = "首项")
        val duplicate = first.copy(name = "后续重复项")
        val second = meta("plugin", "another")

        assertEquals(
            listOf(first, second),
            selectedPluginDashboardMetas(listOf(first, duplicate, second, duplicate), keys(listOf(first, second))),
        )
    }

    @Test
    fun unknownKeysDoNotProduceMetadataOrFallbackSelection() {
        val metas = listOf(meta("a"), meta("b"))

        assertTrue(selectedPluginDashboardMetas(metas, setOf("not-present")).isEmpty())
        assertTrue(selectedPluginDashboardMetas(metas, emptySet()).isEmpty())
    }

    @Test
    fun updatingSelectionDoesNotMutateInputAndPreservesUnknownKeys() {
        val panel = meta("a")
        val original = linkedSetOf("unknown-key")
        val added = updatePluginDashboardSelection(original, panel, true)
        val removed = updatePluginDashboardSelection(added, panel, false)

        assertEquals(setOf("unknown-key"), original)
        assertEquals(setOf("unknown-key", pluginDashboardSelectionKey(panel)), added)
        assertEquals(setOf("unknown-key"), removed)
        original.add("later-change")
        assertFalse("later-change" in added)
        assertFalse("later-change" in removed)
    }

    @Test
    fun selectionUpdatesAreIdempotentAndCanExplicitlyUnselectEverything() {
        val panel = meta("a")
        val selected = updatePluginDashboardSelection(emptySet(), panel, true)

        assertEquals(selected, updatePluginDashboardSelection(selected, panel, true))
        assertEquals(emptySet<String>(), updatePluginDashboardSelection(selected, panel, false))
        assertEquals(emptySet<String>(), updatePluginDashboardSelection(emptySet(), panel, false))
    }

    @Test
    fun resolvedSelectionIsASnapshotOfMutableStoredPreferences() {
        val original = linkedSetOf("saved-a", "saved-b")
        val resolved = resolvePluginDashboardSelection(emptyList(), original)
        original.clear()

        assertEquals(setOf("saved-a", "saved-b"), resolved)
    }

    @Test
    fun scopeNormalizesSchemeHostWhitespaceAndTrailingSlashes() {
        assertEquals(scope("https://example.test"), scope("  HTTPS://EXAMPLE.TEST///  "))
        assertEquals(scope("https://example.test/Base/Path"), scope("https://EXAMPLE.TEST/Base/Path///"))
    }

    @Test
    fun scopeKeepsSchemePortBasePathAndPathCaseIsolated() {
        val urls = listOf(
            "https://example.test/Base",
            "http://example.test/Base",
            "https://other.test/Base",
            "https://example.test:443/Base",
            "https://example.test:8443/Base",
            "https://example.test/base",
            "https://example.test/Other",
        )

        assertEquals(urls.size, urls.map { scope(it) }.distinct().size)
    }

    @Test
    fun scopeKeepsBothUserIdAndExactUsernameIsolated() {
        val url = "https://example.test/Base"
        val scopes = listOf(
            pluginDashboardSelectionScope(url, 1, "Alice"),
            pluginDashboardSelectionScope(url, 2, "Alice"),
            pluginDashboardSelectionScope(url, 1, "alice"),
            pluginDashboardSelectionScope(url, 1, "Alice "),
            pluginDashboardSelectionScope(url, 0, ""),
        )

        assertEquals(scopes.size, scopes.distinct().size)
    }

    @Test
    fun scopeAvoidsLegacyUrlAndAccountConcatenationCollision() {
        val firstUrl = "https://example.test/base:7:other"
        val firstUsername = "user"
        val secondUrl = "https://example.test/base"
        val secondUsername = "other:7:user"

        assertEquals("$firstUrl:7:$firstUsername", "$secondUrl:7:$secondUsername")
        assertNotEquals(
            pluginDashboardSelectionScope(firstUrl, 7, firstUsername),
            pluginDashboardSelectionScope(secondUrl, 7, secondUsername),
        )
    }

    @Test
    fun scopeIsStableAsciiPreferenceKeyWithUnicodeAndDelimiters() {
        val first = pluginDashboardSelectionScope("https://example.test/插件", 7, "用户:\n😀")
        val repeated = pluginDashboardSelectionScope("https://example.test/插件/", 7, "用户:\n😀")
        val other = pluginDashboardSelectionScope("https://example.test/插件", 7, "用户:\n😀:")

        assertEquals(first, repeated)
        assertNotEquals(first, other)
        assertTrue(first.matches(Regex("[A-Za-z0-9_-]+")))
    }

    @Test
    fun scopeNormalizesIpv6HostWithoutLosingPortOrPathIdentity() {
        assertEquals(scope("https://[2001:db8::a]:8443/Base"), scope("HTTPS://[2001:DB8::A]:8443/Base/"))
        assertNotEquals(scope("https://[2001:db8::a]:8443/Base"), scope("https://[2001:db8::a]:9443/Base"))
    }

    @Test
    fun scopeDoesNotDecodePathsOrDiscardQueryAndFragment() {
        val urls = listOf(
            "https://example.test/a%2Fb",
            "https://example.test/a/b",
            "https://example.test/Base?variant=one",
            "https://example.test/Base?variant=two",
            "https://example.test/Base#one",
            "https://example.test/Base#two",
        )

        assertEquals(urls.size, urls.map { scope(it) }.distinct().size)
        assertEquals(scope("https://example.test/Base?variant=one"), scope("HTTPS://EXAMPLE.TEST/Base/?variant=one"))
    }

    @Test
    fun scopeHandlesInvalidOrRelativeConfigurationWithoutCrashing() {
        assertEquals(scope("invalid url"), scope(" invalid url/// "))
        assertNotEquals(scope("invalid url"), scope("other invalid url"))
        assertEquals(scope("relative/Base"), scope("relative/Base/"))
        assertNotEquals(scope("relative/Base"), scope("relative/base"))
        assertEquals(scope(""), scope(""))
    }

    /** 确认第五项后立刻离开，返回时必须补拉尚未缓存的已选面板。 */
    @Test
    fun missingSelectedWidgetRequiresRefreshAfterReturningToPage() {
        val metas = (1..5).map { meta("plugin-$it") }
        val selection = keys(metas)
        val cached = metas.take(4).associate { pluginDashboardSelectionKey(it) to "{}" }
        assertTrue(pluginDashboardWidgetsNeedRefresh(metas, selection, cached))
        assertFalse(pluginDashboardWidgetsNeedRefresh(metas, null, cached))
        assertFalse(pluginDashboardWidgetsNeedRefresh(metas, selection, cached + (pluginDashboardSelectionKey(metas.last()) to "{}")))
    }

    /** 全不选、暂时消失和未知旧选择不会触发无意义补拉。 */
    @Test
    fun unavailableOrUnselectedWidgetsDoNotRequireRefresh() {
        val metas = listOf(meta("available"))
        assertFalse(pluginDashboardWidgetsNeedRefresh(metas, emptySet(), emptyMap()))
        assertFalse(pluginDashboardWidgetsNeedRefresh(metas, setOf("unavailable"), emptyMap()))
        assertFalse(pluginDashboardWidgetsNeedRefresh(emptyList(), null, emptyMap()))
        assertTrue(pluginDashboardWidgetsNeedRefresh(metas, null, emptyMap()))
    }

    /** 构造无外部依赖的面板元数据。 */
    private fun meta(id: String, key: String = "main"): PluginDashboardMetaDto =
        PluginDashboardMetaDto(id = id, key = key, name = "$id/$key")

    /** 提取稳定键并保留输入迭代顺序。 */
    private fun keys(metas: List<PluginDashboardMetaDto>): Set<String> =
        metas.map(::pluginDashboardSelectionKey).toSet()

    /** 使用固定的虚构账号比较实例隔离键。 */
    private fun scope(url: String): String = pluginDashboardSelectionScope(url, 7, "sample-user")
}
