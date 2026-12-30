package com.moviepilot.media.bluray

import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.PlaybackHttpDataSource
import com.moviepilot.media.engine.LoopbackAuthProxy
import com.moviepilot.media.engine.mpvHttpStreamUrl
import java.net.Proxy
import java.net.URL
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证嵌套 STRM 保留真实文件类型，探测只取必要的区间。 */
class RemoteBlurayTest {
    /** 已有标题服务直接接收播放器的分段请求，避免重复转发。 */
    @Test
    fun discStreamUsesItsOwnLoopbackServer() {
        MockWebServer().use { site ->
            site.enqueue(MockResponse().setResponseCode(206).setHeader("Content-Range", "bytes 4-7/12").setBody("clip"))
            LoopbackAuthProxy(OkHttpClient(), site.url("/disc").toString()).use { disc ->
                val url = mpvHttpStreamUrl(disc.streamUrl, disc.streamUrl, emptyMap()) {
                    error("当前光盘不应二次转发")
                }
                assertEquals(disc.streamUrl, url)
                val connection = URL(url).openConnection(Proxy.NO_PROXY).apply { setRequestProperty("Range", "bytes=4-7") }
                assertEquals("clip", connection.getInputStream().bufferedReader().use { it.readText() })
                assertEquals("bytes=4-7", site.takeRequest().getHeader("Range"))
            }
        }
    }

    /** 换线、普通本机地址和其他会话的地址都要经过原有转发，保留本次线路的请求头。 */
    @Test
    fun onlyExactCurrentDiscUrlSkipsForwarding() {
        val discUrl = "http://127.0.0.1:3456/current/stream"
        val route = AtomicReference(discUrl to emptyMap<String, String>())
        val headers = mapOf("X-Test" to "route")
        LoopbackAuthProxy(OkHttpClient(), discUrl, route).use { proxy ->
            for ((target, disc) in listOf(
                discUrl to null,
                "http://127.0.0.1:3456/other/stream" to discUrl,
                "https://media.test/video" to discUrl,
            )) {
                val url = mpvHttpStreamUrl(target, disc, headers) { proxy }
                assertEquals(proxy.streamUrl, url)
                assertEquals(target to headers, route.get())
            }
        }
    }

    /** 真实菜单背景独立于正片，不承接进度、字幕和分集队列。 */
    @Test
    fun menuBackgroundDoesNotReportOrAdvanceMovie() {
        val movie = MediaPlaybackRequest(url = "http://127.0.0.1/disc", title = "合成盘",
            server = "MoviePilot Local", itemId = "movie", mediaSourceId = "cut", playSessionId = "session",
            isBlurayDisc = true, blurayMainFeature = true, resumePositionMs = 7000L)
        val menu = movie.copy(queue = listOf(movie)).asMenuBackground()
        assertTrue(menu.blurayMenuMode)
        assertTrue(menu.isSupplementalDiscTitle)
        assertFalse(menu.canAdvanceEpisodes)
        assertTrue(menu.itemId.isEmpty())
        assertTrue(menu.queue.isEmpty())
        assertNull(menu.playSessionId)
        assertEquals(0L, menu.initialPositionMsOverride)
    }

    /** 总时限已过的菜单初始化不应再启动网络请求。 */
    @Test
    fun expiredMenuReaderSkipsNetwork() {
        MockWebServer().use { site ->
            val reader = HttpIsoReader(OkHttpClient(), site.url("/disc.iso").toString())
            reader.openingDeadlineNs = System.nanoTime() - 1
            assertFalse(reader.probe())
            assertEquals(0, site.requestCount)
            reader.close()
        }
    }

    /** 文件名大小写、转义路径和签名参数分别处理。 */
    @Test
    fun discPathExcludesQuery() {
        assertTrue(isIsoTarget("https://media.test/a%2EISO?sign=abc"))
        assertFalse(isIsoTarget("https://media.test/film.strm?hint=a.iso"))
        assertFalse(isIsoTarget("https://media.test/a.iso/film.mkv"))
    }

    /** 按扇区识别 UDF，跨越缓存边界后读取原盘尾部，尺寸不截断至 32 位。 */
    @Test
    fun rangeReadsUseLongOffsets() {
        MockWebServer().use { site ->
            val size = 90_470_000_000L
            val header = ByteArray(65536)
            "NSR03".toByteArray().copyInto(header, 18 * 2048 + 1)
            site.enqueue(MockResponse().setResponseCode(206).setHeader("Content-Range", "bytes 0-65535/$size")
                .setBody(Buffer().write(header)))
            site.enqueue(MockResponse().setResponseCode(206).setHeader("Content-Range", "bytes ${size - 2}-${size - 1}/$size")
                .setBody("OK"))
            val url = site.url("/stream?sig=xyz").toString()
            val client = PlaybackHttpDataSource.createOkHttpClient(url, emptyMap(), false)
            assertSame(Proxy.NO_PROXY, client.proxy)
            val reader = HttpIsoReader(client, url)
            assertTrue(reader.probe())
            assertEquals(size, reader.sizeBytes)
            val out = ByteArray(2)
            assertEquals(2, reader.readAt(size - 2, out, out.size))
            assertEquals("OK", out.decodeToString())
            // 光盘目录和正片交替读取时，应直接复用相同区间。
            assertEquals(2, reader.readAt(18 * 2048L + 1, out, out.size))
            assertEquals("NS", out.decodeToString())
            assertEquals(2, reader.readAt(size - 2, out, out.size))
            assertEquals("OK", out.decodeToString())
            assertEquals(2, site.requestCount)
            assertEquals("bytes=0-65535", site.takeRequest().getHeader("Range"))
            assertEquals("bytes=${size - 2}-${size - 1}", site.takeRequest().getHeader("Range"))
            reader.close()
        }
    }

    /** 已标明镜像的源不允许退回裸流误播片头，普通指针仍能直接播放。 */
    @Test
    fun anInvalidDiscCannotPlayAsRawVideo() = runBlocking {
        MockWebServer().use { site ->
            val source = MediaPlaybackRequest(url = site.url("/stream").toString(), title = "Film", fileName = "Film.strm")
            site.enqueue(MockResponse().setResponseCode(200).setBody("ordinary video"))
            assertSame(source, source.resolveRemoteDisc())
            site.enqueue(MockResponse().setResponseCode(206).setHeader("Content-Range", "bytes 1-5/6").setBody("short"))
            assertNull(source.copy(isoHint = true).resolveRemoteDisc())
        }
    }

    /** 连续刷新增长的清单，历史分片沿用同一路由，签名变更时仍分配新路由。 */
    @Test
    fun growingHlsPlaylistReusesRoutes() {
        MockWebServer().use { site ->
            LoopbackAuthProxy(OkHttpClient(), site.url("/master.m3u8").toString()).use { proxy ->
                val manifest = StringBuilder("#EXTM3U\n#EXT-X-PLAYLIST-TYPE:EVENT\n")
                var first: String? = null
                repeat(260) { index ->
                    manifest.append("segment.ts?part=$index\n")
                    site.enqueue(MockResponse().setBody(manifest.toString()))
                    val parts = URL(proxy.streamUrl).readText().lines().filter { it.startsWith("http") }
                    if (first == null) first = parts.first()
                    assertEquals(first, parts.first())
                    assertEquals(index + 1, parts.toSet().size)
                }
            }
        }
    }

    /** 转码清单、嵌套清单和相对分片均走本机路由，并向同源服务器传递流凭据。 */
    @Test
    fun hlsRoutesPreserveSegmentRequests() {
        MockWebServer().use { site ->
            val url = site.url("/video/master.m3u8?session=test").toString()
            site.enqueue(MockResponse().setBody("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nchild/index.m3u8?token=abc\n"))
            site.enqueue(MockResponse().setBody("#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:6.0,\npart.ts?ticket=x\n"))
            site.enqueue(MockResponse().setBody("segment"))
            val client = PlaybackHttpDataSource.createOkHttpClient("", emptyMap(), false, url, mapOf("X-Test" to "disc"))
            LoopbackAuthProxy(client, url).use { proxy ->
                assertTrue(proxy.streamUrl.endsWith(".m3u8"))
                val child = URL(proxy.streamUrl).readText().trim().substringAfterLast('\n')
                assertTrue(child.endsWith(".m3u8"))
                val playlist = URL(child).readText()
                assertTrue(playlist.contains("URI=\"http://127.0.0.1:"))
                assertFalse(playlist.contains("ticket"))
                assertEquals("segment", URL(playlist.trim().substringAfterLast('\n')).readText())
                assertEquals("/video/master.m3u8?session=test", site.takeRequest().path)
                assertEquals("/video/child/index.m3u8?token=abc", site.takeRequest().path)
                val request = site.takeRequest()
                assertEquals("/video/child/part.ts?ticket=x", request.path)
                assertEquals("disc", request.getHeader("X-Test"))
            }
        }
    }

    /** 本地库转换清单地址没有扩展名，分段必须继续携带同源认证且不能被当作主清单。 */
    @Test
    fun localConversionWithoutExtension() {
        MockWebServer().use { site ->
            val path = "/stream?itemid=film&media_source_id=one_720"
            val url = site.url(path).toString()
            site.enqueue(MockResponse().setBody("#EXTM3U\n#EXTINF:6.0,\n$path&segment=0.ts\n"))
            site.enqueue(MockResponse().setBody("payload"))
            val client = PlaybackHttpDataSource.createOkHttpClient(url, mapOf("Authorization" to "test"), false)
            LoopbackAuthProxy(client, url, mainPlaylist = true).use { proxy ->
                assertTrue(proxy.streamUrl.endsWith(".m3u8"))
                val segment = URL(proxy.streamUrl).readText().trim().substringAfterLast('\n')
                assertTrue(segment.endsWith(".ts"))
                assertEquals("payload", URL(segment).readText())
                assertEquals("test", site.takeRequest().getHeader("Authorization"))
                val part = site.takeRequest()
                assertEquals("$path&segment=0.ts", part.path)
                assertEquals("test", part.getHeader("Authorization"))
            }
        }
    }

    /** 本地自适应码率的两层无后缀清单必须完整改写；只有具体分片转发 Range。 */
    @Test fun localAdaptivePlaylistsAndSegments() {
        MockWebServer().use { site ->
            val id = "abcdef0123456789".repeat(2)
            val path = "/proxy/api/v1/mediaserver/stream?itemid=film&server=MoviePilot+Local&media_source_id=" + id + "_auto"
            val relative = "stream?" + path.substringAfter('?')
            val url = site.url(path).toString()
            val master = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n$relative&quality=720.m3u8\n" +
                "#EXT-X-STREAM-INF:BANDWIDTH=500\n$relative&quality=480.m3u8\n"
            site.enqueue(MockResponse().setBody(master))
            val client = PlaybackHttpDataSource.createOkHttpClient(url, mapOf("Authorization" to "test"), false)
            LoopbackAuthProxy(client, url).use { proxy ->
                assertTrue(proxy.streamUrl.endsWith(".m3u8"))
                val children = URL(proxy.streamUrl).readText().lines().filter { it.startsWith("http") }
                assertEquals(2, children.size)
                assertEquals("test", site.takeRequest().getHeader("Authorization"))
                listOf("720", "480").forEachIndexed { index, quality ->
                    val child = children[index]
                    assertTrue(child.startsWith("http://127.0.0.1:") && child.endsWith(".m3u8"))
                    assertFalse(child.contains("media_source_id"))
                    site.enqueue(MockResponse().setBody("#EXTM3U\n#EXTINF:6,\n$relative&quality=$quality.m3u8&segment=0.ts\n"))
                    val part = URL(child).openConnection().apply { setRequestProperty("Range", "bytes=0-1") }
                        .getInputStream().bufferedReader().use { it.readText().trim().substringAfterLast('\n') }
                    assertTrue(part.startsWith("http://127.0.0.1:") && part.endsWith(".ts"))
                    val manifest = site.takeRequest()
                    assertEquals("$path&quality=$quality.m3u8", manifest.path)
                    assertEquals("test", manifest.getHeader("Authorization"))
                    assertNull(manifest.getHeader("Range"))
                    site.enqueue(MockResponse().setBody("segment"))
                    assertEquals("segment", URL(part).openConnection().apply { setRequestProperty("Range", "bytes=0-6") }
                        .getInputStream().bufferedReader().use { it.readText() })
                    val request = site.takeRequest()
                    assertEquals("$path&quality=$quality.m3u8&segment=0.ts", request.path)
                    assertEquals("test", request.getHeader("Authorization"))
                    assertEquals("bytes=0-6", request.getHeader("Range"))
                }
            }
        }
    }

    /** 清单不得将同源凭据或子清单代理转交到另一端口。 */
    @Test fun refusesForeignAdaptiveChild() {
        MockWebServer().use { origin ->
            MockWebServer().use { foreign ->
                val child = foreign.url("/api/v1/mediaserver/stream?quality=720.m3u8")
                origin.enqueue(MockResponse().setBody("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2000\n$child\n"))
                val url = origin.url("/api/v1/mediaserver/stream").toString()
                val client = PlaybackHttpDataSource.createOkHttpClient(url, mapOf("Authorization" to "test"), false)
                LoopbackAuthProxy(client, url, mainPlaylist = true).use { proxy ->
                    assertTrue(runCatching { URL(proxy.streamUrl).readText() }.isFailure)
                    assertEquals(0, foreign.requestCount)
                }
            }
        }
    }
}
