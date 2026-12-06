package com.moviepilot.feature.settings

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** 真实本地 TCP 协议测试：不连接外部代理，验证 HTTP 路由及 SOCKS5 域名远端解析。 */
class AppUpdateProxyTransportTest {
    @Test fun httpRequestsAreActuallyRoutedThroughConfiguredProxy() = runBlocking {
        MockWebServer().use { proxy ->
            proxy.enqueue(MockResponse().setBody("proxied metadata"))
            val proxyUrl = "http://localhost:${proxy.port}"
            AppUpdateNetwork(proxyUrl, sourceUrl = { it.toHttpUrl() }).use { network ->
                withTimeout(3_000) {
                    assertEquals("proxied metadata", network.readText("http://update-target.invalid:8081/release", 100))
                }
            }
            val request = proxy.takeRequest(1, TimeUnit.SECONDS)!!
            assertEquals("GET http://update-target.invalid:8081/release HTTP/1.1", request.requestLine)
            assertEquals(null, request.getHeader("Proxy-Authorization"))
        }
    }

    @Test fun socks5NegotiatesNoAuthenticationAndSendsUnresolvedTargetDomain() = runBlocking {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { proxy ->
            proxy.soTimeout = 3_000
            val executor = Executors.newSingleThreadExecutor()
            try {
                val handshake = executor.submit<String> {
                    proxy.accept().use { socket ->
                        socket.soTimeout = 3_000
                        val input = socket.getInputStream()
                        val output = socket.getOutputStream()
                        check(input.read() == 5)
                        val methods = ByteArray(input.read())
                        java.io.DataInputStream(input).readFully(methods)
                        check(0.toByte() in methods)
                        output.write(byteArrayOf(5, 0)); output.flush()
                        check(input.read() == 5 && input.read() == 1 && input.read() == 0)
                        check(input.read() == 3) { "目标必须通过 SOCKS5 域名类型远端解析，不能先在本机解析" }
                        val host = ByteArray(input.read())
                        java.io.DataInputStream(input).readFully(host)
                        val port = (input.read() shl 8) or input.read()
                        check(port == 8081)
                        output.write(byteArrayOf(5, 0, 0, 1, 127, 0, 0, 1, 0, 0)); output.flush()
                        val reader = input.bufferedReader()
                        check(reader.readLine() == "GET /release HTTP/1.1")
                        while (!reader.readLine().isNullOrEmpty()) { /* 消费 HTTP 请求头。 */ }
                        output.write("HTTP/1.1 200 OK\r\nContent-Length: 6\r\nConnection: close\r\n\r\nsocks5".toByteArray())
                        output.flush()
                        host.toString(Charsets.US_ASCII)
                    }
                }
                AppUpdateNetwork("socks5://localhost:${proxy.localPort}", sourceUrl = { it.toHttpUrl() }).use { network ->
                    withTimeout(3_000) {
                        assertEquals("socks5", network.readText("http://update-target.invalid:8081/release", 100))
                    }
                }
                assertEquals("update-target.invalid", handshake.get(3, TimeUnit.SECONDS))
            } finally {
                executor.shutdownNow()
                assertTrue(executor.awaitTermination(4, TimeUnit.SECONDS))
            }
        }
    }
}
