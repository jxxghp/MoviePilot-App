package com.moviepilot.media

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

/** 校验反代路径、版本选择和 HLS 会话关联。 */
class EmbyQualityTest {
    /** 新档位必须使用新会话，拒绝跨源、跨影片和跨版本的替换。 */
    @Test fun rotateSessionForNextQuality() {
        val next = url.replace("=session", "=next")
        assertTrue(freshEmbyRoute(url, next))
        assertFalse(freshEmbyRoute(url, url))
        assertFalse(freshEmbyRoute(url, next.substringBefore("&PlaySessionId")))
        assertFalse(freshEmbyRoute(url, next.replace("https://", "http://")))
        assertFalse(freshEmbyRoute(url, next.replace("example.org", "other.example.org")))
        assertFalse(freshEmbyRoute(url, next.replace("8443", "8444")))
        assertFalse(freshEmbyRoute(url, next.replace("/23/", "/24/")))
        assertFalse(freshEmbyRoute(url, next.replace("a%2Bb", "other")))
        val old = embyQualityUrl(url, EmbyQuality.FULL_HD, "device")!!
        val hd = embyQualityUrl(next, EmbyQuality.HD, "device")!!.toHttpUrl()
        assertEquals("session", stopEmbyEncodingRequest(old)!!.url.queryParameter("PlaySessionId"))
        assertEquals("next", hd.queryParameter("PlaySessionId"))
        assertEquals("4000000", hd.queryParameter("VideoBitrate"))
    }
    private val url = "https://example.org:8443/media/emby/Videos/23/stream?static=true&MediaSourceId=a%2Bb&PlaySessionId=session"

    /** 切换档位沿用直连会话，并关闭自动复制视频流。 */
    @Test fun switchesQuality() {
        val hd = embyQualityUrl(url, EmbyQuality.HD, "device")!!.toHttpUrl()
        val sd = embyQualityUrl(url, EmbyQuality.SD, "device")!!.toHttpUrl()
        assertEquals("https://example.org:8443/media/emby/Videos/23/master.m3u8", hd.newBuilder().query(null).build().toString())
        assertEquals("a+b", hd.queryParameter("MediaSourceId"))
        assertNull(hd.queryParameter("static"))
        assertEquals("720", hd.queryParameter("MaxHeight"))
        assertEquals("4000000", hd.queryParameter("VideoBitrate"))
        assertEquals("session", hd.queryParameter("PlaySessionId"))
        assertEquals("session", sd.queryParameter("PlaySessionId"))
        assertEquals("device", hd.queryParameter("DeviceId"))
        assertEquals("false", hd.queryParameter("EnableAutoStreamCopy"))
        assertNotEquals(hd.queryParameter("MaxHeight"), sd.queryParameter("MaxHeight"))
        assertEquals(url, embyQualityUrl(url, EmbyQuality.ORIGINAL, "device"))
    }

    /** 后台代理和缺少媒体版本的地址不能用于请求转码。 */
    @Test fun rejectsOtherRoutes() {
        assertNull(embyQualityUrl(url.replace("Videos", "proxy"), EmbyQuality.HD, "device"))
        assertNull(embyQualityUrl(url.substringBefore('?'), EmbyQuality.HD, "device"))
    }

    /** 多次切档只清理正在播放的设备会话，拒绝缺少标识的请求。 */
    @Test fun stopOnlyCurrentEncoding() {
        val full = embyQualityUrl(url, EmbyQuality.FULL_HD, "android+A")!!
        val stop = stopEmbyEncodingRequest(full)!!
        assertEquals("DELETE", stop.method)
        assertEquals("https://example.org:8443/media/emby/Videos/ActiveEncodings?DeviceId=android%2BA&PlaySessionId=session", stop.url.toString())
        assertNull(stopEmbyEncodingRequest(url))
        assertNull(stopEmbyEncodingRequest(full.replace("DeviceId=", "missing=")))
        assertNull(stopEmbyEncodingRequest(full.replace("PlaySessionId=", "missing=")))
    }
}
