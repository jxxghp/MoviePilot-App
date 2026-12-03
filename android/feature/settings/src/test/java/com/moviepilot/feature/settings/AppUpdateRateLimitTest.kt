package com.moviepilot.feature.settings

import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证手动与自动共享的限流响应头、持久窗口和无效头兜底，不依赖 Android 或真实网络。 */
class AppUpdateRateLimitTest {
    @Test
    fun ordinarySuccessAndErrorsDoNotAddServerCooldown() {
        val fixture = Fixture()
        fixture.limit.recordResponse(200, null, "15", "2000")
        fixture.limit.requireAllowed()
        fixture.limit.recordResponse(500, null, null, null)
        fixture.limit.requireAllowed()
        assertEquals(0L, fixture.until)
    }

    @Test
    fun successfulLastQuotaResponseBlocksNextRequestUntilReset() {
        val fixture = Fixture()
        fixture.limit.recordResponse(200, null, "0", "1120")
        assertEquals(1_120_000L, fixture.until)
        fixture.assertBlocked()
        fixture.now = 1_119_999L
        fixture.assertBlocked()
        fixture.now = 1_120_000L
        fixture.limit.requireAllowed()
    }

    @Test
    fun retryAfterSecondsIsRespectedByManualAndAutomaticInstances() {
        val fixture = Fixture()
        fixture.limit.recordResponse(429, "120", "10", null)
        assertEquals(1_120_000L, fixture.until)
        val recreated = AppUpdateRateLimit({ fixture.until }, { fixture.until = it }, { fixture.now })
        try {
            recreated.requireAllowed()
            throw AssertionError("Expected persisted server limit")
        } catch (error: IllegalStateException) {
            assertTrue(error.message.orEmpty().contains("120"))
        }
        fixture.now = 1_120_000L
        recreated.requireAllowed()
    }

    @Test
    fun retryAfterHttpDateIsAccepted() {
        val fixture = Fixture()
        val date = DateTimeFormatter.RFC_1123_DATE_TIME.format(
            Instant.ofEpochMilli(1_180_000L).atZone(ZoneOffset.UTC),
        )
        fixture.limit.recordResponse(429, date, null, null)
        assertEquals(1_180_000L, fixture.until)
    }

    @Test
    fun laterDeadlineWinsWhenBothRateLimitHeadersArePresent() {
        val fixture = Fixture()
        fixture.limit.recordResponse(403, "60", "0", "1240")
        assertEquals(1_240_000L, fixture.until)
        fixture.until = 0L
        fixture.limit.recordResponse(403, "300", "0", "1240")
        assertEquals(1_300_000L, fixture.until)
    }

    @Test
    fun staleOrInvalidHeadersOn403And429FallBackToOneMinute() {
        listOf(403, 429).forEach { status ->
            listOf(null, "not-a-date", "-1", "9223372036854775807", "0").forEach { retry ->
                val fixture = Fixture()
                fixture.limit.recordResponse(status, retry, "0", "900")
                assertEquals(1_060_000L, fixture.until)
                fixture.assertBlocked()
                fixture.now = 1_060_000L
                fixture.limit.requireAllowed()
            }
        }
    }

    @Test
    fun validResetStillAppliesWhenRetryAfterIsMalformed() {
        val fixture = Fixture()
        fixture.limit.recordResponse(403, "invalid", "0", "1300")
        assertEquals(1_300_000L, fixture.until)
    }

    @Test
    fun resetDoesNotBlockUnlessQuotaIsExhausted() {
        val fixture = Fixture()
        fixture.limit.recordResponse(200, null, "1", "1300")
        fixture.limit.requireAllowed()
        assertEquals(0L, fixture.until)
    }

    @Test
    fun aShorterResponseCannotShortenExistingServerDeadline() {
        val fixture = Fixture().apply { until = 1_500_000L }
        fixture.limit.recordResponse(429, "60", null, null)
        assertEquals(1_500_000L, fixture.until)
        fixture.limit.recordResponse(200, null, "59", "1300")
        assertEquals(1_500_000L, fixture.until)
    }

    @Test
    fun requestCountdownRoundsUpToAvoidMisleadingZeroSeconds() {
        val fixture = Fixture().apply { until = now + 1 }
        try {
            fixture.limit.requireAllowed()
            throw AssertionError("Expected rate limit")
        } catch (error: IllegalStateException) {
            assertTrue(error.message.orEmpty().contains("1 秒"))
        }
    }

    private class Fixture {
        var now = 1_000_000L
        var until = 0L
        val limit = AppUpdateRateLimit({ until }, { until = it }, { now })

        fun assertBlocked() {
            try {
                limit.requireAllowed()
                throw AssertionError("Expected rate limit")
            } catch (error: IllegalStateException) {
                assertTrue(error.message.orEmpty().contains("GitHub"))
            }
        }
    }
}
