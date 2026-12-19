package com.moviepilot.feature.discover

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证顶部推荐轮播模块默认开启，并在旧配置合并后固定排在首位。 */
class DiscoverModuleHeroTest {
    @Test
    fun defaultsStartWithEnabledHeroModule() {
        val hero = defaultDiscoverModules().first()
        assertEquals(HERO_MODULE_ID, hero.id)
        assertTrue(hero.enabled)
    }

    @Test
    fun heroIsPinnedFirstWithoutReorderingOtherModules() {
        val modules = listOf(
            DiscoverModuleToggle("movies", "热门电影", true),
            DiscoverModuleToggle("latest", "最新入库", true),
            DiscoverModuleToggle(HERO_MODULE_ID, "顶部推荐", false),
        )
        val pinned = pinHeroModuleFirst(modules)
        assertEquals(listOf(HERO_MODULE_ID, "movies", "latest"), pinned.map { it.id })
        assertFalse(pinned.first().enabled)
    }

    @Test
    fun missingHeroLeavesOrderUntouched() {
        val modules = listOf(DiscoverModuleToggle("movies", "热门电影", true))
        assertEquals(modules, pinHeroModuleFirst(modules))
    }
}
