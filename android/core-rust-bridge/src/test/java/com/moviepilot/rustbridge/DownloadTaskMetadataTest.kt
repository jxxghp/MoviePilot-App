package com.moviepilot.rustbridge

import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/** 下载卡片元数据和安全 Tracker 投影的离线 JVM 合同；所有地址均为合成夹具。 */
class DownloadTaskMetadataTest {
    /** 仅从嵌套 media 读取已识别信息，不能被旧扁平字段覆盖。 */
    @Test fun recognizedFieldsComeFromNestedMedia() {
        val task = json("""{"title":"种子名","name":"旧名称","site_name":"旧站点",
            "media":{"title":"识别标题","type":"tv","season":"S02","episode":"E03",
            "site_name":"识别站点","poster":"/poster.jpg","backdrop":"/backdrop.jpg"}}""")
        assertEquals(
            DownloadTaskMediaDto("识别标题", "tv", "S02", "E03", "识别站点", "resolved:/poster.jpg"),
            downloadTaskMedia(task) { "resolved:$it" },
        )
    }

    /** 海报必须实际经过注入解析器；解析器拒绝时不能偷偷返回原始地址。 */
    @Test fun posterUsesResolverIncludingItsNullResult() {
        val task = json("""{"media":{"poster":"/poster.jpg?size=64"}}""")
        val calls = mutableListOf<String>()
        assertEquals("offline-poster", downloadTaskMedia(task) { calls += it; "offline-poster" }?.poster)
        assertEquals(listOf("/poster.jpg?size=64"), calls)
        calls.clear()
        assertNull(downloadTaskMedia(task) { calls += it; null }?.poster)
        assertEquals(listOf("/poster.jpg?size=64"), calls)
    }

    /** 缺失、空值和非对象 media 不能崩溃，也不能启动海报解析。 */
    @Test fun missingOrMalformedMediaIsIgnored() {
        val tasks = listOf("{}") + listOf("null", "[]", "42", "true", "\"text\"")
            .map { """{"media":$it}""" }
        tasks.forEach { body ->
            assertNull(body, downloadTaskMedia(json(body)) { error("非对象 media 不应解析图片") })
        }
    }

    /** 字段级 JsonNull、字面 null 和错误容器只清空对应字段，不污染其他字段。 */
    @Test fun nullAndContainerFieldsBecomeEmpty() {
        listOf("null", "\"null\"", "[]", "{}").forEach { bad ->
            val task = json("""{"media":{"title":$bad,"type":$bad,"season":$bad,
                "episode":$bad,"site_name":$bad,"poster":$bad}}""")
            val expected = DownloadTaskMediaDto(
                seasonIsEmptyArray = bad == "[]", episodeIsEmptyArray = bad == "[]",
            )
            assertEquals(bad, expected, downloadTaskMedia(task) { error("无有效海报") })
        }
        assertEquals("有效标题", downloadTaskMedia(json(
            """{"media":{"title":"有效标题","season":[],"episode":null,"site_name":{}}}""",
        )) { error("缺失海报") }?.title)
    }

    /** 网页只认 media.poster；剧照及旧扁平海报都不能冒充识别海报。 */
    @Test fun backdropAndFlattenedPosterAreNotMediaPoster() {
        val task = json("""{"poster":"/legacy.jpg","media":{"title":"标题","backdrop":"/wide.jpg"}}""")
        assertEquals(DownloadTaskMediaDto(title = "标题"),
            downloadTaskMedia(task) { error("不得解析 backdrop 或扁平 poster") })
        assertNull(downloadTaskMedia(json("""{"poster":"/legacy.jpg"}""")) { error("缺少 media") })
    }

    /** 空白或无值海报不调用解析器，避免产生无效图片请求。 */
    @Test fun missingOrBlankPosterDoesNotInvokeResolver() {
        listOf("{}", """{"poster":""}""", """{"poster":"  "}""", """{"poster":null}""")
            .forEach { media ->
                assertNull(downloadTaskMedia(json("""{"media":$media}""")) { error("空海报") }?.poster)
            }
    }

    /** HTTP、HTTPS、UDP 均提取安全主机名，并统一小写和去除 www 前缀。 */
    @Test fun trackerSupportsHttpHttpsUdpAndNormalizesHostname() {
        listOf("http", "https", "udp").forEach { scheme ->
            val task = json("""{"trackers":["  $scheme://WWW.Tracker.Example:8080/announce  "]}""")
            assertEquals(scheme, "tracker.example", downloadTaskTrackerHost(task))
        }
    }

    /** 忽略前面的无效地址，只保留首个有效主机名，不拼接后续站点。 */
    @Test fun firstValidTrackerWins() {
        val task = json("""{"trackers":["/relative","opaque:value","https://First.Example/a",
            "https://second.example/b"]}""")
        assertEquals("first.example", downloadTaskTrackerHost(task))
    }

    /** 合成认证、端口、路径、查询、片段和 passkey 均不能泄露到展示字段。 */
    @Test fun trackerNeverLeaksAnythingOtherThanHostname() {
        val task = json("""{"trackers":[
            "https://fixture:fixture@WWW.Tracker.Example:8443/announce/fixture?passkey=fixture#fixture"]}""")
        val host = downloadTaskTrackerHost(task)
        assertEquals("tracker.example", host)
        listOf("fixture", "passkey", ":", "@", "/", "?", "#").forEach { assertFalse(it, host.contains(it)) }
    }

    /** 相对、opaque、无主机和语法错误地址都不能成为站点标签。 */
    @Test fun relativeOpaqueAndInvalidTrackersAreRejected() {
        listOf("", " ", "/announce", "//tracker.example/announce", "tracker.example/announce",
            "mailto:tracker@example.com", "udp:tracker.example:80", "https://", "https:///announce",
            "https://bad host/announce", "http://[broken").forEach { raw ->
            val task = JsonObject(mapOf("trackers" to JsonArray(listOf(JsonPrimitive(raw)))))
            assertEquals(raw, "", downloadTaskTrackerHost(task))
        }
    }

    /** trackers 缺失、JsonNull 或不是数组时都返回空站点，不读取错误容器内容。 */
    @Test fun wrongTrackerContainersAreIgnored() {
        val tasks = listOf("{}") + listOf("null", "{}", "42", "true", "\"https://tracker.example\"")
            .map { """{"trackers":$it}""" }
        tasks.forEach { assertEquals(it, "", downloadTaskTrackerHost(json(it))) }
    }

    /** 坏数组内的空值、数值、布尔值、对象和嵌套数组不能遮挡后续有效字符串。 */
    @Test fun mixedTrackerArrayMembersAreIgnored() {
        val bad = """null,12,true,{},["https://hidden.example"],{"url":"https://hidden.example"}"""
        assertEquals("", downloadTaskTrackerHost(json("""{"trackers":[$bad]}""")))
        assertEquals("valid.example", downloadTaskTrackerHost(json(
            """{"trackers":[$bad,"https://valid.example/announce"]}""",
        )))
    }

    /** 旧调用方无需填写新增参数，原来的标题与海报字段保持不变。 */
    @Test fun legacyDtoConstructorRemainsCompatible() {
        val task = DownloadTaskDto(title = "旧种子", poster = "/legacy.jpg")
        assertNull(task.media)
        assertEquals("", task.trackerHost)
        assertEquals("旧种子", task.title)
        assertEquals("/legacy.jpg", task.poster)
    }

    /** 旧序列化负载省略新字段仍可解码，并继续兼容原有下划线字段名。 */
    @Test fun legacyJsonPayloadDefaultsNewFields() {
        val task = Json.decodeFromString<DownloadTaskDto>(
            """{"hash":"offline-task","title":"旧种子","poster":"/legacy.jpg","season_episode":"S01E02"}""",
        )
        assertEquals(DownloadTaskDto(hash = "offline-task", title = "旧种子",
            poster = "/legacy.jpg", seasonEpisode = "S01E02"), task)
        assertNull(task.media)
        assertEquals("", task.trackerHost)
    }

    /** 仅解析内联 JSON 夹具，不创建仓库或访问网络。 */
    private fun json(body: String): JsonObject = Json.parseToJsonElement(body).jsonObject
}
