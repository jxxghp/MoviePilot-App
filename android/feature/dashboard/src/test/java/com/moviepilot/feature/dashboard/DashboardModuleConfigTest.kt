package com.moviepilot.feature.dashboard

import com.moviepilot.rustbridge.PluginDashboardMetaDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 「我的」自定义模块（含单个插件仪表盘合并、迁移、排序与隔离）单元测试。 */
class DashboardModuleConfigTest {

    /** 同插件的其他分区可继续编排，刷新后按已保存的开关重新尝试渲染。 */
    @Test
    fun unavailableVueWidgetIsHiddenOnlyUntilRefresh() {
        val metas = listOf(meta("demo", "a"), meta("demo", "b"), meta("demo", "c"))
        val modules = defaultDashboardModules(metas)
        val hidden = setOf(pluginDashboardModuleId(metas[1]))
        val visible = visibleDashboardModules(modules, false, hidden)
        assertEquals(listOf(metas[0], metas[2]), enabledPluginDashboardMetas(visible))
        assertFalse(visible.any { it.id == DOWNLOADER_DASHBOARD_MODULE_ID })
        val moved = moveVisibleDashboardModule(modules, pluginDashboardModuleId(metas[2]), true, false, hidden)
        assertEquals(listOf(metas[2], metas[0]), enabledPluginDashboardMetas(visibleDashboardModules(moved, false, hidden)))
        assertEquals(metas.toSet(), enabledPluginDashboardMetas(visibleDashboardModules(moved, true)).toSet())
        assertEquals(metas, enabledPluginDashboardMetas(visibleDashboardModules(modules, true)))
    }

    /** 默认合并包含全部插件仪表盘，不再受旧的 4 项上限截断。 */
    @Test
    fun mergeIncludesMoreThanFourPluginDashboardsByDefault() {
        val metas = (1..7).map { meta("plugin-$it") }

        val merged = mergeDashboardModules(saved = emptyList(), pluginMetas = metas)
        val enabledPlugins = enabledPluginDashboardMetas(merged)

        assertEquals("community", merged.first().id)
        assertEquals(metas, enabledPlugins)
        assertEquals(defaultBuiltinDashboardModules().size + metas.size, merged.size)
    }

    /** 单个插件仪表盘可独立开关并与内置模块自由混排。 */
    @Test
    fun individualPluginDashboardsCanToggleAndReorderWithBuiltins() {
        val metas = (1..6).map { meta("plugin-$it") }
        val fifthId = pluginDashboardModuleId(metas[4])
        val secondId = pluginDashboardModuleId(metas[1])
        val saved = listOf(
            PersistedDashboardModule("community", true),
            PersistedDashboardModule(fifthId, true),
            PersistedDashboardModule("media_stats", true),
            PersistedDashboardModule(secondId, false),
        )

        val merged = mergeDashboardModules(saved, metas)

        assertEquals("community", merged[0].id)
        assertEquals(fifthId, merged[1].id)
        assertEquals("media_stats", merged[2].id)
        assertEquals(secondId, merged[3].id)
        assertFalse(merged[3].enabled)

        val enabledPlugins = enabledPluginDashboardMetas(merged)
        assertEquals(metas[4], enabledPlugins.first())
        assertFalse(metas[1] in enabledPlugins)
        assertEquals(5, enabledPlugins.size)
    }

    /** 同一插件的多个仪表盘 key 互不干扰，且含冒号/中文/空串时稳定键不碰撞。 */
    @Test
    fun pluginModuleIdAvoidsCollisionsAndIgnoresDisplayNameChanges() {
        val first = meta("a:b", "c")
        val second = meta("a", "b:c")
        val renamed = first.copy(name = "改名后的面板")

        assertNotEquals(pluginDashboardModuleId(first), pluginDashboardModuleId(second))
        assertEquals(pluginDashboardModuleId(first), pluginDashboardModuleId(renamed))

        val values = listOf("", ":", "0:", "插件", "a:b", "\n", "😀")
        val all = values.flatMap { id -> values.map { key -> meta(id, key) } }
        assertEquals(all.size, all.map(::pluginDashboardModuleId).distinct().size)
    }

    /** 兼容旧版 v4 配置：关闭 `plugin_widgets` 迁移后，各插件项继承关闭状态并保留原位置。 */
    @Test
    fun legacyDisabledPluginWidgetsToggleMigratesToIndividualDisabledPlugins() {
        val legacy = decodeLegacyDashboardModulesSpec(
            "community:1,media_stats:1,plugin_widgets:0,storage:1,downloader:1,cpu:1,memory:1,trend:1,bg_services:1",
        )
        val metas = (1..5).map { meta("plugin-$it") }

        val merged = mergeDashboardModules(legacy, metas)
        val pluginItems = merged.filter { it.pluginMeta != null }

        assertEquals(5, pluginItems.size)
        assertTrue(pluginItems.none { it.enabled })
        assertTrue(enabledPluginDashboardMetas(merged).isEmpty())
        assertEquals("media_stats", merged[1].id)
        assertEquals(pluginDashboardModuleId(metas[0]), merged[2].id)
        assertEquals("diagnostics", merged[7].id)
        assertEquals("storage", merged[8].id)
    }

    /** 接口暂时返回空元数据并保存编辑时，不应丢失旧版 `plugin_widgets:0` 或暂不可见插件的偏好。 */
    @Test
    fun temporaryEmptyOrMissingPluginsPreserveSavedPreferences() {
        val hiddenMeta = meta("temporarily-offline", "panel")
        val visibleMeta = meta("visible", "panel")
        val savedWithHidden = listOf(
            PersistedDashboardModule("community", true),
            PersistedDashboardModule(pluginDashboardModuleId(hiddenMeta), false),
            PersistedDashboardModule(pluginDashboardModuleId(visibleMeta), true),
        )

        val visibleWhileOffline = mergeDashboardModules(savedWithHidden, listOf(visibleMeta))
        assertFalse(visibleWhileOffline.any { it.id == pluginDashboardModuleId(hiddenMeta) })

        val persistedWhileOffline = reconcilePersistedDashboardModules(savedWithHidden, visibleWhileOffline)
        val restoredWhenOnline = mergeDashboardModules(persistedWhileOffline, listOf(visibleMeta, hiddenMeta))
        val restoredHidden = restoredWhenOnline.first { it.id == pluginDashboardModuleId(hiddenMeta) }
        assertFalse(restoredHidden.enabled)

        // 旧版 plugin_widgets:0 在接口暂时为空时编辑内置模块后依然保留占位，后续拉到插件仍继承关闭状态。
        val legacyDisabled = decodeLegacyDashboardModulesSpec("community:1,plugin_widgets:0")
        val visibleWhenEmpty = mergeDashboardModules(legacyDisabled, emptyList())
        val persistedWhenEmpty = reconcilePersistedDashboardModules(legacyDisabled, visibleWhenEmpty)
        val expandedLater = mergeDashboardModules(persistedWhenEmpty, listOf(visibleMeta))
        assertFalse(expandedLater.first { it.id == pluginDashboardModuleId(visibleMeta) }.enabled)
    }

    /** 重复元数据保留后端首项。 */
    @Test
    fun duplicatePluginMetasKeepFirstBackendOccurrence() {
        val first = meta("plugin", "panel").copy(name = "首项")
        val dup = first.copy(name = "重复项")
        val merged = mergeDashboardModules(emptyList(), listOf(first, dup))
        val pluginItems = merged.filter { it.pluginMeta != null }

        assertEquals(1, pluginItems.size)
        assertEquals("首项", pluginItems.first().title)
    }

    /** 仅对已开启且尚未缓存的插件仪表盘触发按需补拉，并兼容旧 `id:key` 缓存键。 */
    @Test
    fun missingEnabledPluginDashboardMetasDetectsUncachedEnabledPanels() {
        val metas = (1..5).map { meta("plugin-$it") }
        val merged = mergeDashboardModules(
            saved = listOf(PersistedDashboardModule(pluginDashboardModuleId(metas[3]), false)),
            pluginMetas = metas,
        )
        val cached = mapOf(
            pluginDashboardModuleId(metas[0]) to "{}",
            "${metas[1].id}:${metas[1].key}" to "{}",
        )

        assertEquals("{}", lookupCachedPluginWidget(cached, metas[0]))
        assertEquals("{}", lookupCachedPluginWidget(cached, metas[1]))
        assertNull(lookupCachedPluginWidget(cached, metas[2]))

        val missing = missingEnabledPluginDashboardMetas(merged, cached)
        assertEquals(listOf(metas[2], metas[4]), missing)
    }

    /** JSON 序列化/反序列化往返正确，且畸形内容安全降级。 */
    @Test
    fun persistedModulesJsonRoundTripAndMalformedFallback() {
        val input = listOf(
            PersistedDashboardModule("community", true),
            PersistedDashboardModule(pluginDashboardModuleId(meta("AliyunBalance", "quota")), false),
        )
        val encoded = encodePersistedDashboardModules(input)

        assertEquals(input, decodePersistedDashboardModules(encoded))
        assertTrue(decodePersistedDashboardModules("not-json").isEmpty())
    }

    /** 实例与账号隔离键规范协议/主机大小写和尾斜杠，同时区分端口、路径大小写与账号身份。 */
    @Test
    fun dashboardModulesScopeKeyNormalizesAndIsolatesCorrectly() {
        assertEquals(
            dashboardModulesScopeKey("https://example.test/Base/", 1, "Admin"),
            dashboardModulesScopeKey("HTTPS://EXAMPLE.TEST/Base///", 1, "Admin"),
        )
        assertEquals(
            dashboardModulesScopeKey("https://[2001:db8::a]:8443/Base", 1, "Admin"),
            dashboardModulesScopeKey("HTTPS://[2001:DB8::A]:8443/Base/", 1, "Admin"),
        )
        val distinctScopes = listOf(
            dashboardModulesScopeKey("https://example.test/Base", 1, "Admin"),
            dashboardModulesScopeKey("http://example.test/Base", 1, "Admin"),
            dashboardModulesScopeKey("https://example.test:8443/Base", 1, "Admin"),
            dashboardModulesScopeKey("https://example.test/base", 1, "Admin"),
            dashboardModulesScopeKey("https://example.test/Base", 2, "Admin"),
            dashboardModulesScopeKey("https://example.test/Base", 1, "admin"),
            dashboardModulesScopeKey("https://example.test/base:1:other", 1, "user"),
            dashboardModulesScopeKey("https://example.test/base", 1, "other:1:user"),
        )
        assertEquals(distinctScopes.size, distinctScopes.distinct().size)
        assertTrue(distinctScopes.all { it.matches(Regex("[A-Za-z0-9_-]+")) })
    }

    /** 关闭 `APP_RESOURCE_SEARCH_ENABLE` 时隐藏 `downloader` 模块，编辑排序/重置后重新开启仍恢复原有偏好。 */
    @Test
    fun resourceSearchDisabledHidesDownloaderModuleWhilePreservingStoredPreference() {
        val saved = listOf(
            PersistedDashboardModule("community", true),
            PersistedDashboardModule("media_stats", true),
            PersistedDashboardModule("storage", true),
            PersistedDashboardModule(DOWNLOADER_DASHBOARD_MODULE_ID, false),
            PersistedDashboardModule("cpu", true),
            PersistedDashboardModule("memory", true),
        )
        val merged = mergeDashboardModules(saved, emptyList())

        val visibleWhenEnabled = visibleDashboardModules(merged, resourceSearchEnabled = true)
        assertTrue(visibleWhenEnabled.any { it.id == DOWNLOADER_DASHBOARD_MODULE_ID })

        val visibleWhenDisabled = visibleDashboardModules(merged, resourceSearchEnabled = false)
        assertFalse(visibleWhenDisabled.any { it.id == DOWNLOADER_DASHBOARD_MODULE_ID })

        // 在隐藏状态下将位于 downloader 下方的 cpu 上移一位，应跨过隐藏的 downloader 到 storage 上方，并保留 downloader 条目。
        val movedUp = moveVisibleDashboardModule(
            modules = merged,
            moduleId = "cpu",
            moveUp = true,
            resourceSearchEnabled = false,
        )
        assertEquals(
            listOf("community", "media_stats", "diagnostics", "cpu", "storage", "memory", "trend", "bg_services"),
            visibleDashboardModules(movedUp, resourceSearchEnabled = false).map { it.id },
        )
        assertFalse(movedUp.first { it.id == DOWNLOADER_DASHBOARD_MODULE_ID }.enabled)

        // 再将 cpu 下移一位，应回到 storage 下方，且持久化往返后开启开关时恢复 downloader=false。
        val movedDown = moveVisibleDashboardModule(
            modules = movedUp,
            moduleId = "cpu",
            moveUp = false,
            resourceSearchEnabled = false,
        )
        assertEquals(
            listOf("community", "media_stats", "diagnostics", "storage", "cpu", "memory", "trend", "bg_services"),
            visibleDashboardModules(movedDown, resourceSearchEnabled = false).map { it.id },
        )
        val persisted = reconcilePersistedDashboardModules(saved, movedDown)
        val restored = mergeDashboardModules(persisted, emptyList())
        assertFalse(restored.first { it.id == DOWNLOADER_DASHBOARD_MODULE_ID }.enabled)

        // 即使传入不含 downloader 的过滤列表，reconcilePersistedDashboardModules 也应保留原偏好。
        val persistedFromVisibleOnly = reconcilePersistedDashboardModules(saved, visibleWhenDisabled)
        assertFalse(persistedFromVisibleOnly.first { it.id == DOWNLOADER_DASHBOARD_MODULE_ID }.enabled)

        // 策略关闭时点击“恢复默认”应保留隐藏的 downloader 偏好；策略开启时恢复为默认启用。
        val resetWhileDisabled = resetDashboardModulesPreservingGated(
            previousModules = movedDown,
            previousSaved = saved,
            pluginMetas = emptyList(),
            resourceSearchEnabled = false,
        )
        assertFalse(resetWhileDisabled.first { it.id == DOWNLOADER_DASHBOARD_MODULE_ID }.enabled)
        val resetWhileEnabled = resetDashboardModulesPreservingGated(
            previousModules = movedDown,
            previousSaved = saved,
            pluginMetas = emptyList(),
            resourceSearchEnabled = true,
        )
        assertTrue(resetWhileEnabled.first { it.id == DOWNLOADER_DASHBOARD_MODULE_ID }.enabled)
    }

    /** 「系统诊断」模块默认启用且位于存储空间之前，支持开关显隐与自由排序。 */
    @Test
    fun diagnosticsModuleCanBeToggledAndReorderedInSystemMonitor() {
        val defaults = defaultBuiltinDashboardModules()
        val diagIdx = defaults.indexOfFirst { it.id == "diagnostics" }
        val storageIdx = defaults.indexOfFirst { it.id == "storage" }
        assertTrue(diagIdx >= 0 && diagIdx < storageIdx)
        assertTrue(defaults[diagIdx].enabled)

        val movedDown = moveVisibleDashboardModule(defaults, "diagnostics", moveUp = false, resourceSearchEnabled = true)
        assertEquals("storage", movedDown[diagIdx].id)
        assertEquals("diagnostics", movedDown[diagIdx + 1].id)
    }

    private fun meta(id: String, key: String = "main"): PluginDashboardMetaDto =
        PluginDashboardMetaDto(id = id, key = key, name = "$id/$key")
}
