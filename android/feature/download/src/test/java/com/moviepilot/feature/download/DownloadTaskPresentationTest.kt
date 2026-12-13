package com.moviepilot.feature.download

import com.moviepilot.rustbridge.DownloadTaskDto
import com.moviepilot.rustbridge.DownloadTaskMediaDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 固定 Web v3 下载卡片展示合同；期望值独立列出，不启动 Android 或任何网络。 */
class DownloadTaskPresentationTest {
    /** 主标题依次取识别标题、任务名称、种子标题，全部缺失时显示未知。 */
    @Test fun titleUsesRecognizedNameTorrentThenUnknown() {
        val base = DownloadTaskDto(title = "原始种子", name = "任务名称")
        val cases = listOf(
            base.copy(media = DownloadTaskMediaDto(title = "识别标题")) to "识别标题",
            base.copy(media = DownloadTaskMediaDto()) to "任务名称",
            base.copy(name = "") to "原始种子",
            DownloadTaskDto() to "未知",
        )
        cases.forEach { (task, expected) -> assertEquals(expected, task.cardPresentation().title) }
    }

    /** 种子名与主标题相同时不重复，只有独立非空种子名才保留第二行。 */
    @Test fun torrentTitleAppearsOnlyWhenDistinct() {
        val base = DownloadTaskDto(title = "同名种子")
        assertNull(base.cardPresentation().torrentTitle)
        assertNull(base.copy(name = "同名种子").cardPresentation().torrentTitle)
        assertNull(base.copy(media = DownloadTaskMediaDto(title = "同名种子")).cardPresentation().torrentTitle)
        assertEquals("  ", base.copy(title = "  ", name = "识别名").cardPresentation().torrentTitle)
        assertEquals("同名种子", base.copy(name = "识别名").cardPresentation().torrentTitle)
    }

    /** 年份去首尾空格；识别季集优先且中间有空格，缺失时再回退扁平季集。 */
    @Test fun yearAndEpisodePreferRecognizedFields() {
        val base = DownloadTaskDto(year = " 2026 ", seasonEpisode = "S09E09")
        val cases = listOf(
            base.copy(media = DownloadTaskMediaDto(season = "S01", episode = "E02")) to "2026 · S01 E02",
            base.copy(media = DownloadTaskMediaDto(season = "S01")) to "2026 · S01",
            base.copy(media = DownloadTaskMediaDto(episode = "E02")) to "2026 · E02",
            base.copy(media = DownloadTaskMediaDto()) to "2026 · S09E09",
            base.copy(seasonEpisode = "") to "2026",
            base.copy(year = " ") to "S09E09",
            DownloadTaskDto() to "",
        )
        cases.forEach { (task, expected) -> assertEquals(expected, task.cardPresentation().titleMeta) }
    }

    /** 已知中英文类型统一为中文，忽略大小写和两端空格，未知类型原样保留。 */
    @Test fun mediaTypesNormalizeKnownLabels() {
        listOf("movie" to "电影", " MOVIE " to "电影", "电影" to "电影",
            "tv" to "电视剧", " TV " to "电视剧", "电视剧" to "电视剧",
            "music" to "音乐", " Music " to "音乐", "音乐" to "音乐", " 纪录片 " to "纪录片")
            .forEach { (type, expected) ->
                assertEquals(type, expected, DownloadTaskDto(media = DownloadTaskMediaDto(type = type))
                    .cardPresentation().mediaType)
            }
    }

    /** 仅缺失类型时推断；季集优先推断电视剧，单纯旧名称不能推断电影。 */
    @Test fun inferredTypeRequiresRecognizedTitleOrEpisode() {
        val cases = listOf(
            DownloadTaskDto(media = DownloadTaskMediaDto(title = "识别电影")) to "电影",
            DownloadTaskDto(media = DownloadTaskMediaDto(title = "剧集", season = "S01")) to "电视剧",
            DownloadTaskDto(media = DownloadTaskMediaDto(episode = "E01")) to "电视剧",
            DownloadTaskDto(seasonEpisode = "S01E01") to "电视剧",
            DownloadTaskDto(name = "旧名称", title = "种子名") to "",
            DownloadTaskDto(media = DownloadTaskMediaDto(type = "music", season = "S01")) to "音乐",
        )
        cases.forEach { (task, expected) -> assertEquals(expected, task.cardPresentation().mediaType) }
    }

    /** 站点先按 Web 真值选择再 trim；顶层纯空白会阻断识别站点并回退 Tracker。 */
    @Test fun sourceSiteUsesExplicitThenMediaThenSafeTracker() {
        val base = DownloadTaskDto(siteName = " 顶层站点 ", trackerHost = "tracker.example",
            media = DownloadTaskMediaDto(siteName = " 识别站点 "))
        assertEquals("顶层站点", base.cardPresentation().sourceSite)
        assertEquals("识别站点", base.copy(siteName = "").cardPresentation().sourceSite)
        assertEquals("tracker.example", base.copy(siteName = " ").cardPresentation().sourceSite)
        assertEquals("tracker.example", base.copy(siteName = "", media = DownloadTaskMediaDto()).cardPresentation().sourceSite)
        assertEquals("", DownloadTaskDto().cardPresentation().sourceSite)
    }

    /** 旧扁平 poster 不得冒充识别海报，空识别海报也不允许回退旧字段。 */
    @Test fun legacyPosterIsNeverPromotedToRecognizedPoster() {
        val task = DownloadTaskDto(poster = "https://images.example/legacy.jpg")
        assertNull(task.cardPresentation().poster)
        assertNull(task.copy(media = DownloadTaskMediaDto(poster = " ")).cardPresentation().poster)
        assertEquals("https://images.example/recognized.jpg", task.copy(
            media = DownloadTaskMediaDto(poster = "https://images.example/recognized.jpg"),
        ).cardPresentation().poster)
    }
}
