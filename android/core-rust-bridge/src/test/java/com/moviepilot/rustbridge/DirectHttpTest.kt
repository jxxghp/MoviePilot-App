package com.moviepilot.rustbridge

import java.io.IOException
import java.net.Proxy
import java.net.ProxySelector
import java.net.SocketAddress
import java.net.URI
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

/** 即使系统代理拦截本机请求，业务网络仍直连，更新客户端使用的系统选择器保持原样。 */
class DirectHttpTest {
    /** 使用会拒绝所有请求的代理验证图片、分段读取和原生 URL 连接。 */
    @Test
    fun businessRequestsIgnoreSystemProxyWithoutReplacingIt() {
        MockWebServer().use { proxy ->
            MockWebServer().use { server ->
                repeat(2) { proxy.enqueue(MockResponse().setResponseCode(502)) }
                server.enqueue(MockResponse().setBody("image"))
                server.enqueue(MockResponse().setResponseCode(206).setBody("clip"))
                val url = server.url("/media")
                val route = proxy.toProxyAddress()
                val original = ProxySelector.getDefault()
                val selector = object : ProxySelector() {
                    /** 模拟不排除本机地址的系统代理。 */
                    override fun select(uri: URI): List<Proxy> = listOf(route)

                    /** 测试代理不根据失败情况调整线路。 */
                    override fun connectFailed(uri: URI, sa: SocketAddress, ioe: IOException) = Unit
                }
                try {
                    ProxySelector.setDefault(selector)
                    val client = NativeHttpTransport().buildImageClient({ null }, { null })
                    assertSame(Proxy.NO_PROXY, client.proxy)
                    client.newCall(Request.Builder().url(url).build()).execute().use {
                        assertEquals("image", it.body!!.string())
                    }
                    val conn = DirectHttp.openConnection(url.toString())
                    try {
                        conn.setRequestProperty("Range", "bytes=0-3")
                        assertEquals("clip", conn.inputStream.bufferedReader().use { it.readText() })
                    } finally {
                        conn.disconnect()
                    }
                    assertEquals(0, proxy.requestCount)
                    assertEquals(2, server.requestCount)
                    assertSame(selector, ProxySelector.getDefault())
                } finally {
                    ProxySelector.setDefault(original)
                }
            }
        }
    }
}
