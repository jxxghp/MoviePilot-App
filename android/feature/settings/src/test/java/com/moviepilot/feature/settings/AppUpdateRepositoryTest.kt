package com.moviepilot.feature.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 覆盖版本比较、架构选择和发布校验清单的边界。 */
class AppUpdateRepositoryTest {
    /** Android 独立版本从精确的 APK 文件名提取，适用架构和稳定版格式均须匹配。 */
    @Test
    fun readsAndroidVersionFromPublishedApk() {
        val universal = "MoviePilot-2.1.9-android-universal.apk"
        val arm64 = "MoviePilot-2.1.9-android-arm64-v8a.apk"
        val names = listOf("MoviePilot-2.2.0-ios-unsigned.ipa", "MoviePilot-9.0.0-beta-android-arm64-v8a.apk", universal, arm64)
        assertEquals(AndroidReleaseApk(arm64, "2.1.9"), AppUpdateRepository.selectAndroidApk(names, isArm64 = true))
        assertEquals(AndroidReleaseApk(universal, "2.1.9"), AppUpdateRepository.selectAndroidApk(names, isArm64 = false))
        assertEquals(null, AppUpdateRepository.selectAndroidApk(listOf(arm64), isArm64 = false))
    }

    /** 同版本重建、旧版和无效版本均不触发普通升级。 */
    @Test
    fun comparesStableVersionsNumerically() {
        assertTrue(AppUpdateRepository.isNewerVersion("2.0.10", "2.0.9"))
        assertTrue(AppUpdateRepository.isNewerVersion("v2.1.0", "2.0.99"))
        assertFalse(AppUpdateRepository.isNewerVersion("2.0.15", "2.0.15"))
        assertFalse(AppUpdateRepository.isNewerVersion("2.0.14", "2.0.15"))
        assertFalse(AppUpdateRepository.isNewerVersion("nightly", "2.0.15"))
    }

    /** 校验清单必须按发布内容中的确切 APK 名匹配。 */
    @Test
    fun findsExactApkDigestInReleaseChecksumManifest() {
        val checksum = "a".repeat(64)
        val manifest = "$checksum  MoviePilot-2.0.15-android-arm64-v8a.apk\n${"b".repeat(64)}  MoviePilot-2.0.15-android-universal.apk"
        assertEquals(checksum, AppUpdateRepository.parseSha256(manifest, "MoviePilot-2.0.15-android-arm64-v8a.apk"))
    }

    /** 缺少当前选中的 APK 校验值时不能交给安装器。 */
    @Test(expected = IllegalStateException::class)
    fun rejectsMissingApkDigest() {
        AppUpdateRepository.parseSha256("${"a".repeat(64)}  unrelated.apk", "expected.apk")
    }

    /** 文件名不能指向其他目录。 */
    @Test(expected = IllegalArgumentException::class)
    fun rejectsPathTraversalInApkName() {
        AppUpdateRepository.parseSha256("", "../unexpected.apk")
    }
}
