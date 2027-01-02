package com.moviepilot.rustbridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证用户权限快捷方案、实例开关过滤、统计汇总与渠道摘要逻辑。 */
class UserPermissionCatalogTest {
    @Test
    fun libraryOnlyPresetEnablesOnlyLibrary() {
        val categories = UserPermissionCatalog.presetCategories(UserPermissionPreset.LIBRARY_ONLY, searchEnabled = true)
        assertEquals(true, categories["library"])
        assertEquals(false, categories["discovery"])
        assertEquals(false, categories["search"])
        assertEquals(false, categories["subscribe"])
        assertEquals(false, categories["manage"])
        assertEquals(false, categories["agent"])
        assertTrue(UserPermissionCatalog.presetFeatureValues(UserPermissionPreset.LIBRARY_ONLY, musicEnabled = true, searchEnabled = true).isEmpty())
        assertEquals(
            UserPermissionPreset.LIBRARY_ONLY,
            UserPermissionCatalog.matchingPreset(
                categoryEnabled = { categories[it] == true },
                featureEnabled = { true },
                musicEnabled = true,
                searchEnabled = true,
            ),
        )
    }

    @Test
    fun standardPresetFiltersHiddenSearchAndMusic() {
        val categories = UserPermissionCatalog.presetCategories(UserPermissionPreset.STANDARD, searchEnabled = false)
        assertNull(categories["search"])
        assertEquals(true, categories["discovery"])
        assertEquals(true, categories["subscribe"])
        assertEquals(true, categories["library"])
        assertEquals(false, categories["manage"])
        assertEquals(false, categories["agent"])

        val features = UserPermissionCatalog.presetFeatureValues(
            UserPermissionPreset.STANDARD,
            musicEnabled = false,
            searchEnabled = false,
        )
        assertEquals(true, features["discovery.recommend"])
        assertEquals(true, features["subscribe.movie"])
        assertNull(features["subscribe.music"])
        assertNull(features["search.resource"])
        assertNull(features["manage.site"])

        assertNull(
            UserPermissionCatalog.matchingPreset(
                categoryEnabled = { categories[it] == true },
                featureEnabled = { it != "subscribe.tv" },
                musicEnabled = false,
                searchEnabled = false,
            ),
        )
    }

    @Test
    fun summaryCountsAndBoundChannelSummaryWork() {
        val enabled = setOf("discovery", "subscribe", "library")
        val summary = UserPermissionCatalog.summaryCounts(
            categoryEnabled = { it in enabled },
            featureEnabled = { it != "subscribe.share" },
            musicEnabled = false,
            searchEnabled = true,
        )
        assertEquals(3, summary.enabledCategories)
        assertEquals(6, summary.totalCategories)
        assertEquals(5, summary.enabledFeatures)
        assertEquals(12, summary.totalFeatures)

        assertEquals("可选 · 关联消息渠道账号", UserPermissionCatalog.boundChannelSummary { "" })
        assertEquals(
            "已绑定 1 项 · Telegram",
            UserPermissionCatalog.boundChannelSummary { if (it == "telegram_userid") "98765" else "" },
        )
        assertEquals(
            "已绑定 3 项 · 企业微信、Telegram 等",
            UserPermissionCatalog.boundChannelSummary {
                if (it in setOf("wechat_userid", "telegram_userid", "douban_userid")) "ok" else ""
            },
        )
    }
}
