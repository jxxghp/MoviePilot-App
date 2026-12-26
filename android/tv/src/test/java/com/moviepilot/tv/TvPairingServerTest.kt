package com.moviepilot.tv

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.URI

class TvPairingServerTest {
    @Test
    fun pairingServerAcceptsOnceAndRejectsReplay() {
        var receivedServer = ""
        var receivedToken = ""
        val server = TvPairingServer { srv, tok ->
            receivedServer = srv
            receivedToken = tok
            Result.success(Unit)
        }
        val info = server.start()
        try {
            val uri = URI(info.pairingUrl)
            val query = uri.rawQuery.split("&").associate {
                val idx = it.indexOf('=')
                it.substring(0, idx) to it.substring(idx + 1)
            }
            val token = query["t"]!!
            val base = "http://127.0.0.1:${uri.port}"
            val http = OkHttpClient()

            // 1. HTML fallback works
            http.newCall(Request.Builder().url("$base/pair?t=$token").get().build()).execute().use { resp ->
                assertEquals(200, resp.code)
                assertTrue(resp.body?.string().orEmpty().contains("MoviePilot TV"))
            }

            // 2. Wrong token rejected with 403
            val badReq = Request.Builder()
                .url("$base/pair/submit")
                .post("""{"token":"wrong-token-123456","server":"http://192.168.1.2:3000","access_token":"jwt"}""".toRequestBody("application/json".toMediaType()))
                .build()
            http.newCall(badReq).execute().use { resp ->
                assertEquals(403, resp.code)
            }

            // 3. Valid token succeeds
            val goodBody = """{"token":"$token","server":"http://192.168.1.2:3000","access_token":"jwt-abc"}"""
            val goodReq = Request.Builder()
                .url("$base/pair/submit")
                .post(goodBody.toRequestBody("application/json".toMediaType()))
                .build()
            http.newCall(goodReq).execute().use { resp ->
                assertEquals(200, resp.code)
                assertTrue(resp.body?.string().orEmpty().contains("\"ok\":true"))
            }
            assertEquals("http://192.168.1.2:3000", receivedServer)
            assertEquals("jwt-abc", receivedToken)

            // 4. Replay of same token immediately rejected with 403 (single-use)
            http.newCall(goodReq).execute().use { resp ->
                assertEquals(403, resp.code)
            }
        } finally {
            server.close()
        }
    }
}
