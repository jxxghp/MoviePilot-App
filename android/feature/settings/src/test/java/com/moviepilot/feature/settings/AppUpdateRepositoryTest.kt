package com.moviepilot.feature.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppUpdateRepositoryTest {
    @Test
    fun comparesStableVersionsNumerically() {
        assertTrue(AppUpdateRepository.isNewerVersion("2.0.10", "2.0.9"))
        assertTrue(AppUpdateRepository.isNewerVersion("v2.1.0", "2.0.99"))
        assertFalse(AppUpdateRepository.isNewerVersion("2.0.15", "2.0.15"))
        assertFalse(AppUpdateRepository.isNewerVersion("2.0.14", "2.0.15"))
        assertFalse(AppUpdateRepository.isNewerVersion("nightly", "2.0.15"))
    }

    @Test
    fun findsExactApkDigestInReleaseChecksumManifest() {
        val checksum = "a".repeat(64)
        val manifest = "$checksum  MoviePilot-2.0.15-android-arm64-v8a.apk\n${"b".repeat(64)}  MoviePilot-2.0.15-android-universal.apk"
        assertEquals(checksum, AppUpdateRepository.parseSha256(manifest, "MoviePilot-2.0.15-android-arm64-v8a.apk"))
    }

    @Test(expected = IllegalStateException::class)
    fun rejectsMissingApkDigest() {
        AppUpdateRepository.parseSha256("${"a".repeat(64)}  unrelated.apk", "expected.apk")
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsPathTraversalInApkName() {
        AppUpdateRepository.parseSha256("", "../unexpected.apk")
    }
}
