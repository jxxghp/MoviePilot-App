package com.moviepilot.rustbridge

import org.junit.Assert.*
import org.junit.Test

/** 公开下载器字节计量合同的纯 JVM 回归；缺失/错误不合成零读数。 */
class DashboardDownloaderUsageTest {
    @Test fun rawAndWrappedFieldsPreserveZerosAndLargeFiniteByteCounts() {
        val body = """{"download_speed":0,"upload_speed":2.5e6,"download_size":9007199254740992,"upload_size":33,"free_space":44}"""
        val expected = DashboardDownloaderUsageResult(0.0, 2.5e6, 9007199254740992.0)
        assertEquals(expected, DashboardResourceUsageParser.downloader(body))
        assertEquals(expected, DashboardResourceUsageParser.downloader("""{"success":true,"data":$body}"""))
        assertEquals(expected, DashboardResourceUsageParser.downloader("""{"data":{"data":$body}}"""))
        assertEquals(DashboardDownloaderUsageResult(1e308, 0.0, 0.0),
            DashboardResourceUsageParser.downloader("""{"download_speed":1e308,"upload_speed":0,"download_size":0}"""))
    }

    @Test fun missingFieldsRemainIndependentlyUnknown() {
        assertEquals(DashboardDownloaderUsageResult(1024.0, null, null),
            DashboardResourceUsageParser.downloader("""{"download_speed":1024}"""))
        assertEquals(DashboardDownloaderUsageResult(null, 0.0, null),
            DashboardResourceUsageParser.downloader("""{"upload_speed":0,"download_size":null}"""))
        assertEquals(DashboardDownloaderUsageResult(), DashboardResourceUsageParser.downloader("{}"))
        assertEquals(DashboardDownloaderUsageResult(), DashboardResourceUsageParser.downloader("""{"unknown":12}"""))
    }

    @Test fun invalidFieldDoesNotDiscardOtherSuccessfulMetrics() {
        listOf("-1", "1e309", "NaN", "Infinity", "null", "true", "false", "[]", "{}", "\"12\"", "\"NaN\"").forEach { bad ->
            assertEquals(bad, DashboardDownloaderUsageResult(null, 2.0, 3.0),
                DashboardResourceUsageParser.downloader("""{"download_speed":$bad,"upload_speed":2,"download_size":3}"""))
            assertEquals(bad, DashboardDownloaderUsageResult(1.0, null, 3.0),
                DashboardResourceUsageParser.downloader("""{"download_speed":1,"upload_speed":$bad,"download_size":3}"""))
            assertEquals(bad, DashboardDownloaderUsageResult(1.0, 2.0, null),
                DashboardResourceUsageParser.downloader("""{"download_speed":1,"upload_speed":2,"download_size":$bad}"""))
        }
    }

    @Test fun transportOrBusinessFailureIsNotAZeroSnapshot() {
        listOf(null, "", " ", "null", "true", "[]", "10", "{broken}", "\"0\"",
            """{"success":false,"download_speed":0,"upload_speed":0,"download_size":0}""",
            """{"success":false,"data":{"download_speed":0}}""",
            """{"data":{"success":false,"download_speed":0}}""",
            """{"success":"true","data":{"download_speed":0}}""",
            """{"success":1,"download_speed":0}""", """{"data":null,"download_speed":0}""",
            """{"data":0}""",
        ).forEach { assertNull(it, DashboardResourceUsageParser.downloader(it)) }
    }

    @Test fun excessiveWrappingIsRejected() {
        val body = (1..10).fold("""{"download_speed":0}""") { value, _ -> """{"data":$value}""" }
        assertNull(DashboardResourceUsageParser.downloader(body))
    }

    @Test fun defaultApiStillDoesNotOptIntoDownloader() {
        assertEquals(DashboardResourceUsageResult(null, null, null), DashboardResourceUsageResult())
        assertNull(DashboardResourceUsageResult(1.0, 2.0).downloader)
    }
}
