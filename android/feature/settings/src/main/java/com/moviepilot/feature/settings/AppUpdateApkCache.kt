package com.moviepilot.feature.settings

import java.io.File
import java.io.IOException

/** 管理更新缓存的读写归属：下载和安装器持有期间不回收，结果返回后立即释放。 */
internal object AppUpdateApkCache {
    private const val PREFIX = "MoviePilot-update-"
    private const val SUFFIX = ".apk"
    internal const val ABANDONED_RETENTION_MS = 24 * 60 * 60_000L
    private val activePaths = mutableSetOf<String>()
    private val installerPaths = mutableSetOf<String>()

    /** 创建独占文件前回收异常退出遗留的过期包；保留新近文件供外部安装器继续读取。 */
    @Synchronized
    fun create(directory: File, nowMs: Long = System.currentTimeMillis()): File {
        check(directory.isDirectory || directory.mkdirs()) { "无法创建更新缓存目录" }
        prune(directory, nowMs)
        return File.createTempFile(PREFIX, SUFFIX, directory).also { activePaths += it.canonicalPath }
    }

    /** 安装成功、取消或交接失败后释放本次拥有的文件；重复回调不会误删其他缓存。 */
    @Synchronized
    fun release(file: File) {
        val path = file.canonicalPath
        installerPaths.remove(path)
        if (activePaths.remove(path)) file.delete()
    }

    /** 交接前登记外部读取，防止启动安装器后发生的协程取消误删文件。 */
    @Synchronized
    fun retainForInstaller(file: File) {
        val path = file.canonicalPath
        check(path in activePaths) { "更新缓存不属于当前操作" }
        installerPaths += path
    }

    /** 失败下载可以立即清理，已交给安装器的文件只能等待系统结果或过期回收。 */
    @Synchronized
    fun releaseDownload(file: File) {
        if (file.canonicalPath !in installerPaths) release(file)
    }

    /** 宿主销毁时只撤销进程内占用，不立即删除仍可能被系统安装器读取的文件。 */
    @Synchronized
    fun abandon(file: File) {
        activePaths.remove(file.canonicalPath)
        installerPaths.remove(file.canonicalPath)
    }

    /** 仅清理本目录中过期且无人持有的更新 APK，不追随目录外符号链接或触碰其他缓存。 */
    @Synchronized
    fun prune(directory: File, nowMs: Long = System.currentTimeMillis()) {
        val parent = try { directory.canonicalFile } catch (_: IOException) { return } catch (_: SecurityException) { return }
        val files = try { directory.listFiles() } catch (_: SecurityException) { return }
        files?.forEach { file ->
            if (!file.name.startsWith(PREFIX) || !file.name.endsWith(SUFFIX)) return@forEach
            runCatching {
                val canonical = file.canonicalFile
                if (file.isFile && canonical.parentFile == parent && canonical.path !in activePaths &&
                    nowMs - file.lastModified() >= ABANDONED_RETENTION_MS
                ) file.delete()
            }
        }
    }
}
