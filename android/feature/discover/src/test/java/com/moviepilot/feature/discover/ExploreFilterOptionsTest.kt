package com.moviepilot.feature.discover

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 探索页筛选项配置回归，避免 TMDB 剧集与 Bangumi 再次出现无效筛选档位。 */
class ExploreFilterOptionsTest {
    /** TMDB 剧集筛选必须使用动作冒险/科幻奇幻，不展示电影专属的动作/科幻/奇幻。 */
    @Test fun tmdbTvGenresExcludeMovieOnlyLabelsAndNormalizeOnSwitch() {
        val tvGenres = exploreTmdbGenres("tmdb_tvs")
        assertTrue("动作冒险" in tvGenres)
        assertTrue("科幻奇幻" in tvGenres)
        assertFalse("动作" in tvGenres)
        assertFalse("科幻" in tvGenres)
        assertFalse("奇幻" in tvGenres)

        val movieGenres = exploreTmdbGenres("tmdb_movies")
        assertTrue("动作" in movieGenres)
        assertTrue("科幻" in movieGenres)
        assertTrue("奇幻" in movieGenres)

        assertEquals("全部类型", normalizeExploreTmdbGenre("tmdb_tvs", "动作"))
        assertEquals("全部类型", normalizeExploreTmdbGenre("tmdb_tvs", "奇幻"))
        assertEquals("动作冒险", normalizeExploreTmdbGenre("tmdb_tvs", "动作冒险"))
        assertEquals("动画", normalizeExploreTmdbGenre("tmdb_tvs", "动画"))
        assertEquals("全部类型", normalizeExploreTmdbGenre("tmdb_movies", "动作冒险"))
        assertEquals("动作", normalizeExploreTmdbGenre("tmdb_movies", "动作"))
    }

    /** Bangumi 仅暴露后端支持的 rank 与 date 两档排序，默认首档为 rank。 */
    @Test fun bangumiSortsMatchSupportedBackendValues() {
        assertEquals(listOf("rank", "date"), EXPLORE_BANGUMI_SORTS.map { it.first })
        assertFalse(EXPLORE_BANGUMI_SORTS.any { it.first == "heat" || it.second == "热门" })
    }
}
