package com.moviepilot.rustbridge

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.junit.Assert.*
import org.junit.Test

/** 真正的本机 TCP 取消/总超时测试；不返回 HTTP 响应，因此不依赖 Rust 认证分类。 */
class DashboardResourceTransportTest {
    @Test fun cancellingOptInCallReturnsBeforeServerReplies() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
            server.start()
            val pending = async(Dispatchers.IO) {
                NativeHttpTransport().execute(
                    url = server.url("/dashboard/cpu").toString(),
                    cancellable = true, callTimeoutSeconds = 6, readTimeoutSeconds = 5,
                )
            }
            assertNotNull(server.takeRequest(3, TimeUnit.SECONDS))
            withTimeout(1_500) { pending.cancelAndJoin() }
            assertTrue(pending.isCancelled)
            try { pending.await(); fail("cancelled request cannot return a response") }
            catch (_: CancellationException) { }
        }
    }

    @Test fun totalCallTimeoutBoundsNonRespondingServer() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
            server.start()
            val started = System.nanoTime()
            try {
                withTimeout(4_000) {
                    NativeHttpTransport().execute(
                        url = server.url("/dashboard/memory").toString(),
                        cancellable = true, callTimeoutSeconds = 1, readTimeoutSeconds = 5,
                    )
                }
                fail("call timeout must terminate stalled request")
            } catch (_: IOException) { }
            val elapsedMs = (System.nanoTime() - started) / 1_000_000
            assertTrue("total timeout took $elapsedMs ms", elapsedMs < 3_500)
            assertNotNull(server.takeRequest(1, TimeUnit.SECONDS))
        }
    }

    /** 下载器也复用资源请求的 opt-in TCP 取消，服务端不回应时仍能结束。 */
    @Test fun cancellingDownloaderCallReturnsBeforeServerReplies() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
            server.start()
            val pending = async(Dispatchers.IO) {
                NativeHttpTransport().execute(
                    url = server.url("/dashboard/downloader").toString(),
                    cancellable = true, callTimeoutSeconds = 6, readTimeoutSeconds = 5,
                )
            }
            val request = server.takeRequest(3, TimeUnit.SECONDS)
            assertNotNull(request)
            assertEquals("/dashboard/downloader", request!!.path)
            withTimeout(1_500) { pending.cancelAndJoin() }
            assertTrue(pending.isCancelled)
            try { pending.await(); fail("cancelled downloader cannot return a response") }
            catch (_: CancellationException) { }
        }
    }

    /** 下载器实际 TCP 总超时不能被仍未结束的读请求拖住。 */
    @Test fun downloaderCallTimeoutBoundsNonRespondingServer() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
            server.start()
            val started = System.nanoTime()
            try {
                withTimeout(4_000) {
                    NativeHttpTransport().execute(
                        url = server.url("/dashboard/downloader").toString(),
                        cancellable = true, callTimeoutSeconds = 1, readTimeoutSeconds = 5,
                    )
                }
                fail("downloader call timeout must terminate stalled request")
            } catch (_: IOException) { }
            val elapsedMs = (System.nanoTime() - started) / 1_000_000
            assertTrue("downloader timeout took $elapsedMs ms", elapsedMs < 3_500)
            assertEquals("/dashboard/downloader", server.takeRequest(1, TimeUnit.SECONDS)!!.path)
        }
    }

    @Test fun presetCancellationNeverNeedsServerResponse() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
            server.start()
            val pending = async(Dispatchers.IO) {
                NativeHttpTransport().execute(
                    url = server.url("/dashboard/cpu").toString(), cancellable = true,
                    callTimeoutSeconds = 6, readTimeoutSeconds = 5,
                )
            }
            pending.cancel()
            withTimeout(1_500) { pending.join() }
            assertTrue(pending.isCancelled)
        }
    }
}
