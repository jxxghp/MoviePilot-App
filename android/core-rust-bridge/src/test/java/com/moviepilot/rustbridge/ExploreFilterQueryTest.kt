package com.moviepilot.rustbridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/** 分类探索查询参数契约回归，锁定 TMDB 电影/剧集类型隔离、高分票数下限与 Bangumi 合法排序。 */
class ExploreFilterQueryTest {
    /** TMDB 剧集必须使用官方剧集类型 ID，不能复用电影专属类型 ID（28/878/14）。 */
    @Test fun tmdbTvUsesTvGenreIdsAndMovieKeepsMovieIds() {
        assertEquals("10759", MoviePilotRepository.tmdbGenreIdFor("tmdb_tvs", "动作冒险"))
        assertEquals("10765", MoviePilotRepository.tmdbGenreIdFor("tmdb_tvs", "科幻奇幻"))
        assertEquals("10759", MoviePilotRepository.tmdbGenreIdFor("tmdb_tvs", "动作"))
        assertEquals("10765", MoviePilotRepository.tmdbGenreIdFor("tmdb_tvs", "科幻"))
        assertEquals("10765", MoviePilotRepository.tmdbGenreIdFor("tmdb_tvs", "奇幻"))
        assertEquals("16", MoviePilotRepository.tmdbGenreIdFor("tmdb_tvs", "动画"))
        assertNull(MoviePilotRepository.tmdbGenreIdFor("tmdb_tvs", "全部类型"))

        assertEquals("28", MoviePilotRepository.tmdbGenreIdFor("tmdb_movies", "动作"))
        assertEquals("878", MoviePilotRepository.tmdbGenreIdFor("tmdb_movies", "科幻"))
        assertEquals("14", MoviePilotRepository.tmdbGenreIdFor("tmdb_movies", "奇幻"))
        assertNull(MoviePilotRepository.tmdbGenreIdFor("tmdb_movies", "全部类型"))

        val tvQuery = MoviePilotRepository.buildExploreQuery(
            source = "tmdb_tvs",
            page = 2,
            genre = "动作冒险",
            sort = "最新",
            language = "日语",
        ).toMap()
        assertEquals("2", tvQuery["page"])
        assertEquals("first_air_date.desc", tvQuery["sort_by"])
        assertEquals("10759", tvQuery["with_genres"])
        assertEquals("ja", tvQuery["with_original_language"])
        assertFalse("vote_count" in tvQuery)
    }

    /** TMDB 高分排序必须附带评分人数下限，热门与最新排序不附加该限制。 */
    @Test fun tmdbHighRatingSortIncludesVoteCountFloor() {
        val movieTop = MoviePilotRepository.buildExploreQuery(
            source = "tmdb_movies",
            sort = "高分",
            genre = "科幻",
        ).toMap()
        assertEquals("vote_average.desc", movieTop["sort_by"])
        assertEquals(MoviePilotRepository.TMDB_HIGH_RATING_MIN_VOTE_COUNT.toString(), movieTop["vote_count"])
        assertEquals("878", movieTop["with_genres"])

        val tvTop = MoviePilotRepository.buildExploreQuery(
            source = "tmdb_tvs",
            sort = "高分",
            genre = "科幻奇幻",
        ).toMap()
        assertEquals("vote_average.desc", tvTop["sort_by"])
        assertEquals(MoviePilotRepository.TMDB_HIGH_RATING_MIN_VOTE_COUNT.toString(), tvTop["vote_count"])
        assertEquals("10765", tvTop["with_genres"])

        val movieHot = MoviePilotRepository.buildExploreQuery(
            source = "tmdb_movies",
            sort = "热门",
        ).toMap()
        assertEquals("popularity.desc", movieHot["sort_by"])
        assertFalse("vote_count" in movieHot)
    }

    /** Bangumi 排序只能发出 v0/subjects 支持的 rank 或 date，严禁发出未支持的 heat。 */
    @Test fun bangumiSortNeverEmitsUnsupportedHeat() {
        for (input in listOf(null, "", "热门", "heat", "高分", "rank", "评分排行")) {
            val query = MoviePilotRepository.buildExploreQuery(source = "bangumi", sort = input).toMap()
            assertEquals("input=$input", "rank", query["sort"])
            assertEquals("2", query["type"])
            assertEquals("30", query["count"])
        }
        for (input in listOf("最新", "date", "放送日期")) {
            val query = MoviePilotRepository.buildExploreQuery(
                source = "bangumi",
                sort = input,
                bangumiCat = "1",
            ).toMap()
            assertEquals("input=$input", "date", query["sort"])
            assertEquals("1", query["cat"])
        }
    }
}
