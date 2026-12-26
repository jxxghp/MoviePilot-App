package com.moviepilot.rustbridge

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TVPairingClientTest {
    @Test
    fun acceptsValidLocalNetworkTargets() {
        val target = TVPairingTarget.parse(
            "http://192.168.1.50:54321/pair?t=0123456789abcdef0123456789abcdef&code=483-735"
        )
        assertNotNull(target)
        assertEquals("192.168.1.50", target!!.host)
        assertEquals(54321, target.port)
        assertEquals("0123456789abcdef0123456789abcdef", target.token)
        assertEquals("483 - 735", target.displayCode)
        assertEquals("http://192.168.1.50:54321/pair/submit", target.submitUrl)

        assertNotNull(TVPairingTarget.parse("http://10.0.0.8:49152/pair?t=abcdef0123456789"))
        assertNotNull(TVPairingTarget.parse("http://172.20.10.4:8080/pair?t=token_1234567890_ok"))
        assertNotNull(TVPairingTarget.parse("http://living-room.local:51000/pair?t=0123456789abcdef"))
    }

    @Test
    fun rejectsPublicHostsAndMalformedUrls() {
        val invalid = listOf(
            "http://evil.example.com:8080/pair?t=0123456789abcdef0123456789abcdef",
            "http://8.8.8.8:8080/pair?t=0123456789abcdef0123456789abcdef",
            "http://172.32.0.1:8080/pair?t=0123456789abcdef0123456789abcdef",
            "https://192.168.1.50:8080/pair?t=0123456789abcdef0123456789abcdef",
            "http://192.168.1.50:80/pair?t=0123456789abcdef0123456789abcdef",
            "http://192.168.1.50:54321/other?t=0123456789abcdef0123456789abcdef",
            "http://192.168.1.50:54321/pair?t=short",
            "http://user:pass@192.168.1.50:54321/pair?t=0123456789abcdef0123456789abcdef",
        )
        for (raw in invalid) {
            assertNull("Should reject $raw", TVPairingTarget.parse(raw))
        }
    }

    @Test
    fun submitsPayloadToLoopbackTvServer() = runBlocking {
        val server = MockWebServer()
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"ok":true}"""))
        server.start()
        try {
            val url = "http://127.0.0.1:${server.port}/pair?t=0123456789abcdef0123456789abcdef&code=999-111"
            val target = TVPairingTarget.parse(url)!!
            val result = TVPairingSubmitter.submit(
                target = target,
                serverUrl = "https://mp.local.example/",
                accessToken = "jwt-sample-token",
            )
            assertTrue(result.isSuccess)
            val recorded = server.takeRequest()
            assertEquals("POST", recorded.method)
            assertEquals("/pair/submit", recorded.path)
            val body = Json.parseToJsonElement(recorded.body.readUtf8()).jsonObject
            assertEquals("0123456789abcdef0123456789abcdef", body["token"]?.jsonPrimitive?.contentOrNull)
            assertEquals("https://mp.local.example", body["server"]?.jsonPrimitive?.contentOrNull)
            assertEquals("jwt-sample-token", body["access_token"]?.jsonPrimitive?.contentOrNull)
        } finally {
            server.shutdown()
        }
    }
}
