package com.moviepilot.tv

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.Socket
import java.net.URI

/** 通过回环连接验证电视端配对会话的有效期和连接隔离。 */
class TvPairingServerTest {
    /** 半截请求在服务端超时后应关闭该连接，原端口和配对会话仍能授权。 */
    @Test
    fun partialRequestTimeoutKeepsPairingSessionAlive() {
        val server = TvPairingServer { _, _ -> Result.success(Unit) }
        try {
            val uri = URI(server.start().pairingUrl)
            Socket("127.0.0.1", uri.port).use { client ->
                client.soTimeout = 15_000
                client.getOutputStream().write("GET /pair HTTP/1.1\r\n".toByteArray())
                assertEquals(-1, client.getInputStream().read())
            }

            val token = uri.rawQuery.substringAfter("t=").substringBefore('&')
            val request = Request.Builder()
                .url("http://127.0.0.1:${uri.port}/pair/submit")
                .post(
                    """{"token":"$token","server":"https://example.invalid","access_token":"fixture"}"""
                        .toRequestBody("application/json".toMediaType()),
                )
                .build()
            OkHttpClient().newCall(request).execute().use { assertEquals(200, it.code) }
        } finally {
            server.close()
        }
    }

    /** 网页回退入口可用，错误令牌及成功授权后的重放均被拒绝。 */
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

    /** 手机系统相机打开的网页兜底页支持使用服务地址 + 用户名 + 密码完成配对登录，并暴露 300 秒有效期。 */
    @Test
    fun pairingServerSupportsPasswordLoginFallback() {
        var receivedServer = ""
        var receivedUser = ""
        var receivedPass = ""
        val server = TvPairingServer(
            onAuthorized = { _, _ -> Result.failure(IllegalStateException("不应走令牌分支")) },
            onPasswordLogin = { srv, user, pass ->
                receivedServer = srv
                receivedUser = user
                receivedPass = pass
                Result.success(Unit)
            },
        )
        val info = server.start()
        try {
            assertEquals(300, info.expiresInSeconds)
            val uri = URI(info.pairingUrl)
            val token = uri.rawQuery.substringAfter("t=").substringBefore('&')
            val base = "http://127.0.0.1:${uri.port}"
            val http = OkHttpClient()

            http.newCall(Request.Builder().url("$base/pair?t=$token").get().build()).execute().use { resp ->
                val html = resp.body?.string().orEmpty()
                assertEquals(200, resp.code)
                assertTrue(html.contains("id=\"user\""))
                assertTrue(html.contains("id=\"pass\""))
            }

            val body = """{"token":"$token","server":"http://192.168.1.9:3000","username":"alice","password":"secret"}"""
            val req = Request.Builder()
                .url("$base/pair/submit")
                .post(body.toRequestBody("application/json".toMediaType()))
                .build()
            http.newCall(req).execute().use { resp ->
                assertEquals(200, resp.code)
                assertTrue(resp.body?.string().orEmpty().contains("\"ok\":true"))
            }
            assertEquals("http://192.168.1.9:3000", receivedServer)
            assertEquals("alice", receivedUser)
            assertEquals("secret", receivedPass)
        } finally {
            server.close()
        }
    }
}
