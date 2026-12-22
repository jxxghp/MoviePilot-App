package com.moviepilot.feature.settings

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.EventListener
import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.TimeUnit
import kotlin.system.measureTimeMillis

/** 本地 MockWebServer 验证传输边界，不访问 GitHub、真实代理或 Android 安装器。 */
class AppUpdateNetworkTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun restrictsOriginalSourcesAndEveryRedirectToOfficialHttpsHosts() {
        assertEquals("github.com", AppUpdateUrls.source("https://github.com/jxxghp/MoviePilot-App").host)
        assertEquals("api.github.com", AppUpdateUrls.source("https://api.github.com/repos/jxxghp/MoviePilot-App").host)
        listOf("release-assets.githubusercontent.com", "objects.githubusercontent.com").forEach { host ->
            assertEquals(host, AppUpdateUrls.redirect("https://$host/path".toHttpUrl()).host)
            assertTrue(runCatching { AppUpdateUrls.source("https://$host/path") }.isFailure)
        }
        listOf(
            "http://github.com/path", "https://github.com.evil.invalid/path", "https://evil.invalid/github.com",
            "https://github.com:8443/path", "https://name:password@github.com/path", "https://@github.com/path",
            "https://github.com./path", "https://raw.githubusercontent.com/path", "https://127.0.0.1/path",
        ).forEach { raw ->
            assertTrue(raw, runCatching { AppUpdateUrls.source(raw) }.isFailure)
            if ("@github.com" !in raw) assertTrue(raw, runCatching { AppUpdateUrls.redirect(raw.toHttpUrl()) }.isFailure)
            else assertTrue(runCatching { AppUpdateUrls.requireNoCredentials(raw) }.isFailure)
        }
    }

    @Test fun followsRelativeRedirectsAndNeverSendsCredentialsOrCookies() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(302).setHeader("Location", "/asset").setHeader("Set-Cookie", "instance=not-for-updates"))
            server.enqueue(MockResponse().setBody("manifest"))
            localNetwork(server).use { network -> assertEquals("manifest", network.readText(server.url("/start").toString(), 50)) }
            repeat(2) {
                val request = server.takeRequest(1, TimeUnit.SECONDS)!!
                assertEquals(null, request.getHeader("Authorization"))
                assertEquals(null, request.getHeader("Cookie"))
                assertEquals(null, request.getHeader("Proxy-Authorization"))
                assertEquals("identity", request.getHeader("Accept-Encoding"))
            }
        }
    }

    @Test fun rejectsUntrustedRedirectBeforeIssuingNextRequest() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(302).setHeader("Location", "https://evil.invalid/steal"))
            localNetwork(server).use { network ->
                assertTrue(runCatching { network.readText(server.url("/").toString(), 50) }.isFailure)
            }
            assertEquals(1, server.requestCount)
        }
    }

    @Test fun rejectsRedirectLoopsAndMissingLocation() = runBlocking {
        MockWebServer().use { server ->
            repeat(6) { server.enqueue(MockResponse().setResponseCode(307).setHeader("Location", "/again")) }
            localNetwork(server).use { network -> assertTrue(runCatching { network.readText(server.url("/").toString(), 50) }.isFailure) }
            assertEquals(6, server.requestCount)
            server.enqueue(MockResponse().setResponseCode(302))
            localNetwork(server).use { network -> assertTrue(runCatching { network.readText(server.url("/").toString(), 50) }.isFailure) }
        }
    }

    @Test fun appliesDeclaredAndStreamingByteLimitsToMetadataAndApk() = runBlocking {
        MockWebServer().use { server ->
            listOf(MockResponse().setBody("12345"), MockResponse().setChunkedBody("12345", 2)).forEach { response ->
                server.enqueue(response)
                localNetwork(server).use { network -> assertTrue(runCatching { network.readText(server.url("/").toString(), 4) }.isFailure) }
            }
            listOf(MockResponse().setBody("12345"), MockResponse().setChunkedBody("12345", 2)).forEach { response ->
                server.enqueue(response)
                val target = temporary.newFile()
                localNetwork(server).use { network -> assertTrue(runCatching { network.download(server.url("/").toString(), target, 4) }.isFailure) }
                assertFalse(target.exists())
            }
        }
    }

    @Test fun reportsMonotonicKnownAndUnknownLengthProgress() = runBlocking {
        MockWebServer().use { server ->
            listOf(MockResponse().setBody("1234567890"), MockResponse().setChunkedBody("1234567890", 3)).forEachIndexed { index, response ->
                server.enqueue(response)
                val target = temporary.newFile()
                val progress = mutableListOf<AppUpdateProgress>()
                localNetwork(server).use { network -> network.download(server.url("/").toString(), target, 10, progress::add) }
                assertEquals("1234567890", target.readText())
                assertEquals(0L, progress.first().downloadedBytes)
                assertEquals(10L, progress.last().downloadedBytes)
                assertTrue(progress.all { it.stage == AppUpdateStage.DOWNLOADING })
                assertTrue(progress.zipWithNext().all { (a, b) -> a.downloadedBytes <= b.downloadedBytes })
                assertTrue(progress.all { it.totalBytes == if (index == 0) 10L else null })
            }
        }
    }

    @Test fun rejectsEmptyPartialAndUnsuccessfulApksAndDeletesTargets() = runBlocking {
        MockWebServer().use { server ->
            listOf(
                MockResponse().setBody(""),
                MockResponse().setBody("12345").setHeader("Content-Length", 20).setSocketPolicy(SocketPolicy.DISCONNECT_AT_END),
                MockResponse().setResponseCode(404).setBody("not an apk"),
                MockResponse().setResponseCode(206).setBody("partial"),
            ).forEach { response ->
                server.enqueue(response)
                val target = temporary.newFile()
                localNetwork(server).use { network -> assertTrue(runCatching { network.download(server.url("/").toString(), target, 50) }.isFailure) }
                assertFalse(target.exists())
            }
        }
    }

    @Test fun recordsRateLimitBeforeReadingPotentiallyStalledErrorBody() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(429).setHeader("Retry-After", 30).setBody("limited").setBodyDelay(1, TimeUnit.SECONDS))
            var blockedUntil = 0L
            val limit = AppUpdateRateLimit({ blockedUntil }, { blockedUntil = it }, { 1_000L })
            localNetwork(server).use { network ->
                withTimeout(2_000) { assertTrue(runCatching { network.readText(server.url("/").toString(), 50, limit) }.isFailure) }
            }
            assertEquals(31_000L, blockedUntil)
            assertTrue(runCatching { limit.requireAllowed() }.isFailure)
        }
    }

    @Test fun cancellationClosesBlockedHeadersPromptlyAndDeletesTemporaryApk() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
            val cancelled = CompletableDeferred<Unit>()
            val listener = object : EventListener() { override fun canceled(call: Call) { cancelled.complete(Unit) } }
            localNetwork(server, listener).use { network ->
                val target = temporary.newFile()
                val operation = async(Dispatchers.IO) { network.download(server.url("/").toString(), target, 50) }
                assertTrue(server.takeRequest(2, TimeUnit.SECONDS) != null)
                val elapsed = measureTimeMillis { withTimeout(2_000) { operation.cancelAndJoin(); cancelled.await() } }
                assertTrue("取消不能等待 60 秒读取超时", elapsed < 2_000)
                assertFalse(target.exists())
            }
        }
    }

    @Test fun cancellationClosesBlockedBodyAndPreventsSubsequentInstallation() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setBody("1234567890").throttleBody(1, 1, TimeUnit.SECONDS))
            val received = CompletableDeferred<Unit>()
            val cancelled = CompletableDeferred<Unit>()
            val listener = object : EventListener() { override fun canceled(call: Call) { cancelled.complete(Unit) } }
            localNetwork(server, listener).use { network ->
                var installed = false
                var path: File? = null
                val operation = async(Dispatchers.IO) {
                    withAppUpdateTemporaryApk(temporary.newFolder()) { apk ->
                        path = apk
                        network.download(server.url("/").toString(), apk, 50) { if (it.downloadedBytes > 0) received.complete(Unit) }
                        installed = true
                    }
                }
                withTimeout(2_000) { received.await() }
                withTimeout(2_000) { operation.cancelAndJoin(); cancelled.await() }
                assertFalse(installed)
                assertFalse(path!!.exists())
            }
        }
    }

    @Test fun wholeOperationDeadlineIsNotResetBetweenStagesOrRedirects() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setBody("checksums").setBodyDelay(250, TimeUnit.MILLISECONDS))
            server.enqueue(MockResponse().setResponseCode(302).setHeader("Location", "/apk").setHeadersDelay(250, TimeUnit.MILLISECONDS))
            server.enqueue(MockResponse().setBody("apk").setBodyDelay(500, TimeUnit.MILLISECONDS))
            val target = temporary.newFile()
            var installed = false
            localNetwork(server).use { network ->
                val error = runCatching {
                    appUpdateWithinDeadline(700) {
                        network.readText(server.url("/checksums").toString(), 50)
                        network.download(server.url("/redirect").toString(), target, 50)
                        installed = true
                    }
                }.exceptionOrNull()
                assertTrue(error is AppUpdateTimeoutException)
            }
            assertFalse(installed)
            assertFalse(target.exists())
            assertEquals(3, server.requestCount)
        }
    }

    @Test fun everyVerificationFailureAndCancelledHandoffDeletesIndependentFile() = runBlocking {
        val directory = temporary.newFolder()
        val files = mutableListOf<File>()
        listOf("SHA256", "包名", "版本", "签名", "安装器").forEach { stage ->
            assertTrue(runCatching {
                withAppUpdateTemporaryApk(directory) { file ->
                    files += file
                    file.writeText("untrusted apk")
                    error(stage)
                }
            }.isFailure)
        }
        assertEquals(files.size, files.map { it.name }.distinct().size)
        assertTrue(files.none { it.exists() })
        val entered = CompletableDeferred<Unit>()
        val operation = async {
            withAppUpdateTemporaryApk(directory) { file ->
                files += file
                entered.complete(Unit)
                delay(60_000)
            }
        }
        entered.await()
        operation.cancelAndJoin()
        assertTrue(files.none { it.exists() })
    }

    @Test fun successfulHandoffRetainsApkAndNeverReusesReleaseName() = runBlocking {
        val directory = temporary.newFolder()
        val first = withAppUpdateTemporaryApk(directory) { it.apply { writeText("verified one") } }
        val second = withAppUpdateTemporaryApk(directory) { it.apply { writeText("verified two") } }
        assertNotEquals(first, second)
        assertEquals("verified one", first.readText())
        assertEquals("verified two", second.readText())
        assertTrue(first.name.endsWith(".apk"))
    }

    @Test fun timeoutMessageIsSafeAndUserCancellationIsNeverConverted() = runBlocking {
        val error = runCatching { appUpdateWithinDeadline(30) { delay(10_000) } }.exceptionOrNull()
        assertTrue(error is AppUpdateTimeoutException)
        assertEquals("更新操作超时，请检查网络或更新代理后重试", error!!.message)
        assertEquals(null, error.cause)
        val entered = CompletableDeferred<Unit>()
        var observed: Throwable? = null
        val operation = async {
            try {
                appUpdateWithinDeadline(10_000) { entered.complete(Unit); delay(10_000) }
            } catch (failure: Throwable) {
                observed = failure
                throw failure
            }
        }
        entered.await()
        operation.cancelAndJoin()
        assertTrue(observed is CancellationException)
        assertFalse(observed is AppUpdateTimeoutException)
        assertEquals(null, appUpdateWithinDeadline<String?>(1_000) { null })
    }

    @Test fun networkIoFailuresNeverExposeRawUrlOrCause() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.DISCONNECT_AT_START))
            localNetwork(server).use { network ->
                val error = runCatching { network.readText(server.url("/signed?token=not-for-logs").toString(), 50) }.exceptionOrNull()
                assertTrue(error is AppUpdateNetworkException)
                // kotlinx.coroutines 的调试栈恢复可复制异常并链接同类型安全 cause；不得包含原始 I/O 原因。
                val chain = generateSequence(error) { it.cause }.take(8).toList()
                assertTrue(chain.all { it is AppUpdateNetworkException })
                assertTrue(chain.all { !it.message.orEmpty().contains("not-for-logs") })
            }
        }
    }

    private fun localNetwork(server: MockWebServer, listener: EventListener = EventListener.NONE): AppUpdateNetwork {
        val origin = server.url("/")
        val validate: (HttpUrl) -> HttpUrl = { url ->
            require(url.scheme == origin.scheme && url.host == origin.host && url.port == origin.port)
            url
        }
        return AppUpdateNetwork(
            proxyUrl = "",
            client = AppUpdateNetwork.newClient("").newBuilder().eventListener(listener).build(),
            sourceUrl = { validate(it.toHttpUrl()) },
            redirectUrl = validate,
        )
    }
}
