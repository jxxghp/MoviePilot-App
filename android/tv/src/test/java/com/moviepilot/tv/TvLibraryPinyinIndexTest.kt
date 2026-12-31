package com.moviepilot.tv

import com.moviepilot.rustbridge.MediaCardItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TvLibraryPinyinIndexTest {

    private val testPinyin = mapOf(
        "阿" to "a", "凡" to "fan", "达" to "da", "火" to "huo", "与" to "yu", "烬" to "jin",
        "超" to "chao", "人" to "ren", "钢" to "gang", "铁" to "tie", "之" to "zhi", "躯" to "qu",
        "哈" to "ha", "利" to "li", "波" to "bo", "特" to "te", "死" to "si", "亡" to "wang", "圣" to "sheng", "器" to "qi",
        "赛" to "sai", "博" to "bo", "朋" to "peng", "克" to "ke", "边" to "bian", "缘" to "yuan", "行" to "xing", "者" to "zhe",
        "方" to "fang", "世" to "shi", "玉" to "yu", "续" to "xu", "集" to "ji",
    )

    private fun fakePinyin(s: String): String = testPinyin[s] ?: ""

    private fun sampleIndex(): TvLibraryPinyinIndex {
        val index = TvLibraryPinyinIndex(::fakePinyin)
        index.seedForTest(
            listOf(
                MediaCardItem(
                    title = "阿凡达：火与烬", year = "2025", type = "电影",
                    posterPath = "http://img/avatar.jpg", serverName = "emby", serverItemId = "101",
                ),
                MediaCardItem(
                    title = "超人：钢铁之躯", year = "2013", type = "电影",
                    posterPath = "http://img/superman.jpg", serverName = "emby", serverItemId = "102",
                ),
                MediaCardItem(
                    title = "哈利·波特与死亡圣器", year = "2010", type = "电影",
                    posterPath = "http://img/hp.jpg", serverName = "emby", serverItemId = "103",
                ),
                MediaCardItem(
                    title = "赛博朋克：边缘行者", year = "2022", type = "电视剧",
                    posterPath = "http://img/cp.jpg", serverName = "emby", serverItemId = "104",
                ),
                MediaCardItem(
                    title = "方世玉续集", year = "1993", type = "电影",
                    posterPath = "http://img/fsy.jpg", serverName = "emby", serverItemId = "105",
                ),
            ),
            originalTitles = mapOf("101" to "Avatar: Fire and Ash", "102" to "Man of Steel"),
        )
        return index
    }

    @Test
    fun initialsAndSpacedInitialsMatchEmbyTitles() {
        val index = sampleIndex()
        assertEquals("阿凡达：火与烬", index.searchLoaded("afd").firstOrNull()?.title)
        assertEquals("阿凡达：火与烬", index.searchLoaded("a f d").firstOrNull()?.title)
        assertEquals("哈利·波特与死亡圣器", index.searchLoaded("hlbt").firstOrNull()?.title)
        assertEquals("方世玉续集", index.searchLoaded("fsy").firstOrNull()?.title)
    }

    @Test
    fun segmentInitialsFullPinyinAndPolyphonesMatch() {
        val index = sampleIndex()
        assertEquals("超人：钢铁之躯", index.searchLoaded("gtzq").firstOrNull()?.title)
        assertEquals("阿凡达：火与烬", index.searchLoaded("afanda").firstOrNull()?.title)
        assertEquals("赛博朋克：边缘行者", index.searchLoaded("byxz").firstOrNull()?.title)
        assertEquals("赛博朋克：边缘行者", index.searchLoaded("byhz").firstOrNull()?.title)
    }

    @Test
    fun mergeLibraryResultsDeduplicatesAndKeepsBothServers() {
        val fnosAvatar = MediaCardItem(
            title = "阿凡达：火与烬", year = "2025", type = "电影",
            posterPath = null, serverName = "飞牛", serverItemId = "fn-1",
        )
        val embyAvatar = MediaCardItem(
            title = "阿凡达：火与烬", year = "2025", type = "电影",
            posterPath = "http://img/avatar.jpg", serverName = "emby", serverItemId = "101",
        )
        val merged = TvLibraryPinyinIndex.mergeLibraryResults(
            serverHits = listOf(fnosAvatar),
            pinyinHits = listOf(embyAvatar),
            query = "afd",
        )
        assertEquals(2, merged.size)
        assertEquals("emby", merged[0].serverName)
        assertEquals("飞牛", merged[1].serverName)
        // 同一服务器相同 itemId 不重复
        val deduped = TvLibraryPinyinIndex.mergeLibraryResults(
            serverHits = listOf(embyAvatar),
            pinyinHits = listOf(embyAvatar),
            query = "avatar",
        )
        assertEquals(1, deduped.size)
        assertTrue(deduped.first().serverItemId == "101")
    }
}
