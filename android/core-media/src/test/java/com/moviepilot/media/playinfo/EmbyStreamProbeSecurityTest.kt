package com.moviepilot.media.playinfo

import com.moviepilot.media.MediaPlaybackRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * 探测请求的凭据隔离回归：
 * MoviePilot 服务凭据只能发往 originUrl，Emby 令牌只能发往流地址 origin，
 * 外部站点不得收到任何敏感头；日志不得带 userinfo / query。
 */
class EmbyStreamProbeSecurityTest {

    private fun request(
        url: String = "https://emby.example.com/emby/Videos/1/stream",
        originUrl: String = "https://mp.example.com:8443/api/v1/mediaserver/stream",
        headers: Map<String, String> = mapOf("User-Agent" to "MoviePilot"),
        sameOriginHeaders: Map<String, String> = mapOf(
            "User-Agent" to "MoviePilot",
            "Authorization" to "Bearer mp-token",
            "Cookie" to "session=mp-cookie",
        ),
        streamHeaders: Map<String, String> = mapOf("X-Emby-Token" to "emby-token"),
    ) = MediaPlaybackRequest(
        url = url,
        title = "Movie",
        headers = headers,
        sameOriginHeaders = sameOriginHeaders,
        streamHeaders = streamHeaders,
        originUrl = originUrl,
    )

    @Test
    fun streamOriginOnlyReceivesStreamHeaders() {
        val headers = probeHeadersFor(
            request(),
            "https://emby.example.com/emby/Items/1/PlaybackInfo",
        )
        assertEquals("emby-token", headers["X-Emby-Token"])
        assertNull(headers["Authorization"])
        assertNull(headers["Cookie"])
    }

    @Test
    fun moviePilotOriginOnlyReceivesSameOriginCredentials() {
        val headers = probeHeadersFor(
            request(),
            "https://mp.example.com:8443/api/v1/mediaserver/stream/Items/1/PlaybackInfo",
        )
        assertEquals("Bearer mp-token", headers["Authorization"])
        assertEquals("session=mp-cookie", headers["Cookie"])
        assertNull(headers["X-Emby-Token"])
    }

    @Test
    fun externalTargetNeverReceivesCredentials() {
        val headers = probeHeadersFor(
            request(),
            "https://cdn.third-party.example/Items/1/PlaybackInfo",
        )
        assertNull(headers["Authorization"])
        assertNull(headers["Cookie"])
        assertNull(headers["X-Emby-Token"])
        assertEquals("MoviePilot", headers["User-Agent"])
    }

    @Test
    fun missingOriginUrlStripsRouteCredentials() {
        val headers = probeHeadersFor(
            request(originUrl = ""),
            "https://emby.example.com/emby/Items/1/PlaybackInfo",
        )
        assertNull(headers["Authorization"])
        assertNull(headers["Cookie"])
        assertEquals("emby-token", headers["X-Emby-Token"])
        assertEquals("MoviePilot", headers["User-Agent"])
    }

    @Test
    fun logUrlDropsUserInfoQueryAndFragment() {
        val redacted = redactUrlForLog(
            "http://user:pass@evil.example:8096/emby/Items/1/PlaybackInfo?api_key=secret#frag",
        )
        assertEquals("http://evil.example:8096/emby/Items/1/PlaybackInfo", redacted)
        assertFalse(redacted.contains("user"))
        assertFalse(redacted.contains("pass"))
        assertFalse(redacted.contains("api_key"))
        assertFalse(redacted.contains("secret"))
    }

    @Test
    fun invalidUrlIsNotEchoedToLog() {
        assertEquals("<invalid-url>", redactUrlForLog("http://user:pass@"))
        assertEquals("<invalid-url>", redactUrlForLog("not a url"))
    }
}
