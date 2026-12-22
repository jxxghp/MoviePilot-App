package com.moviepilot.feature.settings

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** 验证 APK 缓存仅在所有者释放后删除，并安全回收异常退出遗留的过期文件。 */
class AppUpdateApkCacheTest {
    @get:Rule val temporary = TemporaryFolder()

    /** 系统安装器读取期间，即使文件已经很旧也不能被下一次缓存清理删除。 */
    @Test fun activeInstallerFileSurvivesPruningUntilResultReleasesIt() {
        val directory = temporary.newFolder()
        val apk = AppUpdateApkCache.create(directory)
        apk.writeText("verified")
        val now = System.currentTimeMillis()
        assertTrue(apk.setLastModified(now - AppUpdateApkCache.ABANDONED_RETENTION_MS - 1))
        AppUpdateApkCache.prune(directory, now)
        assertTrue(apk.exists())
        AppUpdateApkCache.release(apk)
        AppUpdateApkCache.release(apk)
        assertFalse(apk.exists())
    }

    /** 只回收过期更新文件，保留近期安装器文件以及其他种类的缓存。 */
    @Test fun newDownloadPrunesExpiredOrphansButPreservesRecentAndUnrelatedFiles() {
        val directory = temporary.newFolder()
        val now = System.currentTimeMillis()
        val expired = File(directory, "MoviePilot-update-orphan.apk").apply {
            writeText("old")
            setLastModified(now - AppUpdateApkCache.ABANDONED_RETENTION_MS - 1)
        }
        val recent = File(directory, "MoviePilot-update-recent.apk").apply { writeText("recent") }
        val unrelated = File(directory, "other.apk").apply {
            writeText("unrelated")
            setLastModified(1)
        }
        val current = AppUpdateApkCache.create(directory, now)
        assertFalse(expired.exists())
        assertTrue(recent.exists())
        assertTrue(unrelated.exists())
        assertTrue(current.exists())
        AppUpdateApkCache.release(current)
    }

    /** 宿主销毁不能立刻删除外部读取文件，过期后才允许后续下载回收。 */
    @Test fun abandonedHandoffRemainsReadableUntilRetentionExpires() {
        val directory = temporary.newFolder()
        val now = System.currentTimeMillis()
        val apk = AppUpdateApkCache.create(directory, now)
        assertTrue(apk.setLastModified(now))
        AppUpdateApkCache.abandon(apk)
        AppUpdateApkCache.prune(directory, now + 1)
        assertTrue(apk.exists())
        AppUpdateApkCache.prune(directory, now + AppUpdateApkCache.ABANDONED_RETENTION_MS)
        assertFalse(apk.exists())
    }

    /** 多次取消系统安装后重试，不会持续留下成功交接的整包副本。 */
    @Test fun repeatedInstallerReturnsLeaveNoCompletedApks() {
        val directory = temporary.newFolder()
        repeat(4) {
            val apk = AppUpdateApkCache.create(directory)
            apk.writeText("verified apk")
            AppUpdateApkCache.release(apk)
        }
        assertTrue(directory.listFiles().orEmpty().isEmpty())
    }

    /** 交接后的取消清理不能抢先删除安装器持有的文件。 */
    @Test fun cancelledDownloadCleanupPreservesFileAlreadyHandedToInstaller() {
        val apk = AppUpdateApkCache.create(temporary.newFolder())
        AppUpdateApkCache.retainForInstaller(apk)
        AppUpdateApkCache.releaseDownload(apk)
        assertTrue(apk.exists())
        AppUpdateApkCache.release(apk)
        assertFalse(apk.exists())
    }

    /** 回收目录中的符号链接不能影响目录外的任何文件。 */
    @Test fun pruningDoesNotFollowExternalSymlinks() {
        val directory = temporary.newFolder()
        val outside = temporary.newFile().apply { writeText("keep") }
        val link = File(directory, "MoviePilot-update-link.apk")
        java.nio.file.Files.createSymbolicLink(link.toPath(), outside.toPath())
        AppUpdateApkCache.prune(directory, System.currentTimeMillis() + AppUpdateApkCache.ABANDONED_RETENTION_MS)
        assertTrue(outside.exists())
        assertTrue(java.nio.file.Files.isSymbolicLink(link.toPath()))
    }
}
