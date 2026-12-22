package com.moviepilot.app

import com.moviepilot.feature.settings.AppReleaseInfo
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证后台发现的持久缓存恢复时仍受 GitHub 源地址与安装包文件名边界约束。 */
class AppUpdateCachedReleasePolicyTest {
    private val valid = AppReleaseInfo(
        version = "2.0.19",
        notes = "notes",
        releaseUrl = "https://github.com/jxxghp/MoviePilot-App/releases/tag/v2.0.19",
        apkName = "MoviePilot-2.0.19-android-arm64-v8a.apk",
        apkUrl = "https://github.com/jxxghp/MoviePilot-App/releases/download/v2.0.19/MoviePilot-2.0.19-android-arm64-v8a.apk",
        checksumsUrl = "https://api.github.com/repos/jxxghp/MoviePilot-App/releases/assets/123",
    )

    @Test
    fun officialArm64AndUniversalMetadataCanBeRestored() {
        assertTrue(AppUpdateCachedReleasePolicy.isTrusted(valid))
        assertTrue(AppUpdateCachedReleasePolicy.isTrusted(valid.copy(apkName = "MoviePilot-2.0.19-android-universal.apk")))
    }

    @Test
    fun rejectsInvalidVersionOrCrossVersionOrPathlikeFileNames() {
        listOf("", "latest", "2.0.19-rc1", "v2.0.19", "../2.0.19").forEach {
            assertFalse(AppUpdateCachedReleasePolicy.isTrusted(valid.copy(version = it)))
        }
        listOf("", "MoviePilot-2.0.18-android-arm64-v8a.apk", "../MoviePilot-2.0.19-android-arm64-v8a.apk", "payload.apk").forEach {
            assertFalse(AppUpdateCachedReleasePolicy.isTrusted(valid.copy(apkName = it)))
        }
        assertFalse(AppUpdateCachedReleasePolicy.isTrusted(valid.copy(notes = "a".repeat(12_001))))
    }

    @Test
    fun rejectsUntrustedSourceInEveryCachedUrlField() {
        listOf(
            "http://github.com/path",
            "https://github.com.evil.invalid/path",
            "https://evil.invalid/path",
            "https://user:pass@github.com/path",
            "https://@github.com/path",
            "https://github.com:444/path",
            "https://github.com/path#fragment",
            "https://release-assets.githubusercontent.com/path",
            "https://objects.githubusercontent.com/path",
            "file:///payload.apk",
            "not a url",
        ).forEach { url ->
            assertFalse(AppUpdateCachedReleasePolicy.isTrusted(valid.copy(releaseUrl = url)))
            assertFalse(AppUpdateCachedReleasePolicy.isTrusted(valid.copy(apkUrl = url)))
            assertFalse(AppUpdateCachedReleasePolicy.isTrusted(valid.copy(checksumsUrl = url)))
        }
    }
}
