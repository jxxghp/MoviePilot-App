package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Test

/** 季集采用网页已声明的 string / number / number[]，不能用种子名回退掩盖合法数组。 */
class DownloadTaskEpisodeMetadataTest {
    /** 合法数字数组逐项用逗号连接，保留非连续集号和原顺序。 */
    @Test fun numericArraysAreNotDiscardedOrCollapsedIntoRanges() {
        val media = parse("""{"season":[1,2],"episode":[3,5,4]}""")
        assertEquals("1,2", media.season)
        assertEquals("3,5,4", media.episode)
        assertEquals("1,2 3,5,4", listOf(media.season, media.episode).joinToString(" "))
    }

    /** 数字零在 Web filter(Boolean) 中被移除，但非空字符串零必须保留。 */
    @Test fun numericZeroAndStringZeroHaveDifferentTruthValues() {
        assertEquals("", parse("""{"season":0,"episode":2}""").season)
        assertEquals("2", parse("""{"season":0,"episode":2}""").episode)
        assertEquals("0", parse("""{"season":"0","episode":"S01"}""").season)
        assertEquals("", parse("""{"season":-0.0}""").season)
    }

    /** 空数组与错误容器保持空字段，不能输出 JSON 结构或非数字混合值。 */
    @Test fun malformedEpisodeContainersDoNotLeakJson() {
        listOf("[]", "{}", "null", "true", "[1,null]", "[1,{}]", "[1,\"2\"]").forEach { value ->
            assertEquals(value, "", parse("""{"season":$value,"episode":$value}""").season)
            assertEquals(value, "", parse("""{"season":$value,"episode":$value}""").episode)
        }
    }

    /** 空数字数组的文本为空，但 JS 真值与缺失字段不同，必须独立保留。 */
    @Test fun emptyArrayPresenceSurvivesTextProjection() {
        val seasonOnly = parse("""{"season":[],"episode":0}""")
        assertEquals("", seasonOnly.season)
        assertEquals(true, seasonOnly.seasonIsEmptyArray)
        assertEquals(false, seasonOnly.episodeIsEmptyArray)
        val both = parse("""{"season":[],"episode":[]}""")
        assertEquals(true, both.seasonIsEmptyArray)
        assertEquals(true, both.episodeIsEmptyArray)
        listOf("{}", "null", "true", "[1,{}]", "0", "\"\"").forEach { value ->
            val media = parse("""{"season":$value,"episode":$value}""")
            assertEquals(value, false, media.seasonIsEmptyArray)
            assertEquals(value, false, media.episodeIsEmptyArray)
        }
    }

    /** 新数组标记可随 DTO 缓存往返；旧负载省略标记仍使用安全默认值。 */
    @Test fun emptyArrayFlagsRoundTripWithoutChangingLegacyPayloads() {
        val original = parse("""{"season":[],"episode":[]}""")
        val encoded = Json.encodeToString(DownloadTaskMediaDto.serializer(), original)
        assertEquals(original, Json.decodeFromString(DownloadTaskMediaDto.serializer(), encoded))
        val legacy = Json.decodeFromString(DownloadTaskMediaDto.serializer(), """{"season":"S01"}""")
        assertEquals(false, legacy.seasonIsEmptyArray)
        assertEquals(false, legacy.episodeIsEmptyArray)
    }

    /** 只给新元数据纯函数传本机 JSON，不创建 Android 仓库或网络请求。 */
    private fun parse(media: String): DownloadTaskMediaDto = downloadTaskMedia(
        Json.parseToJsonElement("""{"media":$media}""").jsonObject,
    ) { error("此夹具没有图片") }!!
}
