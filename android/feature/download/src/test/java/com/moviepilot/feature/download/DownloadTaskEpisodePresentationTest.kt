package com.moviepilot.feature.download

import com.moviepilot.rustbridge.DownloadTaskDto
import com.moviepilot.rustbridge.DownloadTaskMediaDto
import org.junit.Assert.assertEquals
import org.junit.Test

/** 新增季集投影与网页边界合同，和桥接层原始 JSON 数组用例共同保护完整链路。 */
class DownloadTaskEpisodePresentationTest {
    /** 数字数组投影的逗号文本必须优先于顶层 SxxExx，且保留数组项目顺序。 */
    @Test fun recognizedArrayProjectionWinsOverTorrentEpisode() {
        val task = DownloadTaskDto(
            year = "2026", seasonEpisode = "S09E09",
            media = DownloadTaskMediaDto(season = "1,2", episode = "3,5,4"),
        )
        assertEquals("2026 · 1,2 3,5,4", task.cardPresentation().titleMeta)
        assertEquals("电视剧", task.cardPresentation().mediaType)
    }

    /** 数字零被解析为空后只显示有效季集，字符串零仍保持非空原值。 */
    @Test fun filteredNumericZeroDoesNotLeaveExtraSpaces() {
        val base = DownloadTaskDto(media = DownloadTaskMediaDto(season = "", episode = "2"))
        assertEquals("2", base.cardPresentation().titleMeta)
        assertEquals("0 2", base.copy(media = base.media?.copy(season = "0")).cardPresentation().titleMeta)
    }

    /** 单个空数组字符串化为空却仍触发电视剧推断；零与空字段不触发。 */
    @Test fun emptyArrayStillInfersTvInsteadOfMovieOrUnknown() {
        listOf(
            DownloadTaskMediaDto(title = "剧名", seasonIsEmptyArray = true),
            DownloadTaskMediaDto(title = "剧名", episodeIsEmptyArray = true),
            DownloadTaskMediaDto(seasonIsEmptyArray = true),
        ).forEach { media ->
            val info = DownloadTaskDto(media = media).cardPresentation()
            assertEquals("", info.titleMeta)
            assertEquals("电视剧", info.mediaType)
        }
        assertEquals("电影", DownloadTaskDto(media = DownloadTaskMediaDto(title = "片名"))
            .cardPresentation().mediaType)
        assertEquals("音乐", DownloadTaskDto(media = DownloadTaskMediaDto(type = "music", seasonIsEmptyArray = true))
            .cardPresentation().mediaType)
    }

    /** filter(Boolean) 先保留空数组，join 后的空位影响回退：两个空数组产生一个空格。 */
    @Test fun emptyArrayJoinPreservesSpacesBeforeEpisodeFallback() {
        val cases = listOf(
            DownloadTaskMediaDto(seasonIsEmptyArray = true) to "S09E09",
            DownloadTaskMediaDto(episode = "E02", seasonIsEmptyArray = true) to " E02",
            DownloadTaskMediaDto(season = "S01", episodeIsEmptyArray = true) to "S01 ",
            DownloadTaskMediaDto(seasonIsEmptyArray = true, episodeIsEmptyArray = true) to " ",
        )
        cases.forEach { (media, expected) ->
            val task = DownloadTaskDto(seasonEpisode = "S09E09", media = media)
            assertEquals(expected, task.cardPresentation().titleMeta)
            assertEquals("2026 · $expected", task.copy(year = " 2026 ").cardPresentation().titleMeta)
            assertEquals("电视剧", task.cardPresentation().mediaType)
        }
    }

    /** 网页标题的逻辑或仅判断非空，不对空白片名和种子名偷偷执行 trim。 */
    @Test fun nonEmptyWhitespaceTitleRetainsWebPriority() {
        val task = DownloadTaskDto(title = "种子", name = "任务", media = DownloadTaskMediaDto(title = " "))
        assertEquals(" ", task.cardPresentation().title)
        assertEquals("种子", task.cardPresentation().torrentTitle)
        assertEquals("电影", task.cardPresentation().mediaType)
    }
}
