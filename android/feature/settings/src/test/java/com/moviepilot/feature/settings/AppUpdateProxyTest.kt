package com.moviepilot.feature.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.Proxy
import java.net.ProxySelector

/** 更新代理输入与系统默认路由边界的纯 JVM 测试。 */
class AppUpdateProxyTest {
    @Test fun normalizesSystemHttpSocksAndIpv6() {
        assertEquals("", AppUpdateProxy.normalize("  "))
        assertEquals("http://localhost:7890", AppUpdateProxy.normalize(" HTTP://LOCALHOST:7890/ "))
        assertEquals("socks5://127.0.0.1:1080", AppUpdateProxy.normalize("socks5://127.0.0.1:1080"))
        assertEquals("http://[::1]:8080", AppUpdateProxy.normalize("http://[::1]:8080/"))
        assertEquals("socks5://[::1]:1080", AppUpdateProxy.normalize("socks5://[::1]:1080"))
    }

    @Test fun rejectsAuthenticationWithoutEchoingCredentials() {
        listOf("http://user:secret@localhost:8080", "socks5://user@localhost:1080", "http://@localhost:8080").forEach { raw ->
            val error = runCatching { AppUpdateProxy.normalize(raw) }.exceptionOrNull()
            assertTrue(error is IllegalArgumentException)
            assertFalse(error!!.message.orEmpty().contains("secret"))
            assertFalse(error.message.orEmpty().contains("user"))
            assertNull(error.cause)
        }
    }

    @Test fun rejectsInvalidSchemesPortsPathsAndAmbiguousUris() {
        listOf(
            "localhost:8080", "https://localhost:8080", "ftp://localhost:21", "socks://localhost:1080",
            "http://localhost", "http://localhost:0", "http://localhost:65536", "http://localhost:-1",
            "http://localhost:8080/path", "http://localhost:8080?token=x", "http://localhost:8080#fragment",
            "http://local host:8080", "http://localhost:8080\\path", "http:///localhost:8080",
        ).forEach { raw -> assertTrue(raw, runCatching { AppUpdateProxy.normalize(raw) }.isFailure) }
    }

    @Test fun systemDefaultRetainsProxySelectorAndDoesNotForceDirect() {
        val client = AppUpdateNetwork.newClient("")
        assertNull(client.proxy)
        assertSame(ProxySelector.getDefault(), client.proxySelector)
        assertFalse(client.followRedirects)
        assertFalse(client.followSslRedirects)
    }

    @Test fun explicitProxyTypesOnlyAffectDedicatedClient() {
        val selector = ProxySelector.getDefault()
        val http = AppUpdateNetwork.newClient("http://localhost:8080")
        val socks = AppUpdateNetwork.newClient("socks5://localhost:1080")
        assertEquals(Proxy.Type.HTTP, http.proxy!!.type())
        assertEquals(Proxy.Type.SOCKS, socks.proxy!!.type())
        assertSame(selector, ProxySelector.getDefault())
    }
}
