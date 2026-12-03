package com.moviepilot.feature.settings

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/** GitHub Release 中可安装的 Android 客户端版本信息。 */
data class AppReleaseInfo(
    val version: String,
    val notes: String,
    val releaseUrl: String,
    val apkName: String,
    val apkUrl: String,
    val checksumsUrl: String,
)

/** 客户端自更新的偏好和 GitHub Release 查询、校验、系统安装交接逻辑。 */
class AppUpdateRepository(context: Context) {
    private val appContext = context.applicationContext
    private val preferences = appContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
    private val rateLimit = AppUpdateRateLimit(
        blockedUntilMs = { preferences.getLong(KEY_RATE_LIMIT_UNTIL, 0L) },
        recordBlockedUntilMs = { preferences.edit().putLong(KEY_RATE_LIMIT_UNTIL, it).apply() },
    )

    var automaticChecksEnabled: Boolean
        get() = preferences.getBoolean(KEY_AUTOMATIC_CHECKS, false)
        set(value) { preferences.edit().putBoolean(KEY_AUTOMATIC_CHECKS, value).apply() }

    /** 判断当前应用是否获准启动 Android 系统 APK 安装确认页。 */
    fun canRequestPackageInstalls(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || appContext.packageManager.canRequestPackageInstalls()

    /** 引导用户在系统设置中明确允许本应用安装来自 GitHub 的更新包。 */
    fun openInstallPermissionSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val intent = Intent(
            android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:${appContext.packageName}"),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        appContext.startActivity(intent)
    }

    /** 查询最新稳定版；仅接受 GitHub 官方 API 发布的 HTTPS 资源。 */
    suspend fun fetchLatestRelease(): AppReleaseInfo = withContext(Dispatchers.IO) {
        val json = releaseRequestMutex.withLock {
            rateLimit.requireAllowed()
            readHttpsText(RELEASE_API_URL, MAX_METADATA_BYTES, rateLimit)
        }
        val release = JSONObject(json)
        val tag = release.optString("tag_name").trim().removePrefix("v")
        require(tag.isNotBlank() && !release.optBoolean("draft") && !release.optBoolean("prerelease")) {
            "GitHub 未返回有效的稳定版信息"
        }
        val assets = release.optJSONArray("assets") ?: error("Release 未提供安装包")
        val isArm64 = android.os.Build.SUPPORTED_ABIS.any { it.equals("arm64-v8a", ignoreCase = true) }
        val preferredName = if (isArm64) "MoviePilot-$tag-android-arm64-v8a.apk" else "MoviePilot-$tag-android-universal.apk"
        val universalName = "MoviePilot-$tag-android-universal.apk"
        var apk: JSONObject? = null
        var checksum: JSONObject? = null
        for (index in 0 until assets.length()) {
            val asset = assets.optJSONObject(index) ?: continue
            when (asset.optString("name")) {
                preferredName -> apk = asset
                universalName -> if (apk == null) apk = asset
                "SHA256SUMS" -> checksum = asset
            }
        }
        val selectedApk = apk ?: error("Release 中没有适用于此设备架构的 APK")
        val checksumAsset = checksum ?: error("Release 未提供 SHA256SUMS，已停止安装以保护设备")
        AppReleaseInfo(
            version = tag,
            notes = release.optString("body").trim().take(MAX_RELEASE_NOTES_CHARS),
            releaseUrl = requireGithubUrl(release.optString("html_url")),
            apkName = selectedApk.optString("name"),
            apkUrl = requireGithubUrl(selectedApk.optString("browser_download_url")),
            checksumsUrl = requireGithubUrl(checksumAsset.optString("browser_download_url")),
        )
    }

    /** 将已校验的 APK 下载到应用私有缓存，并显式交给 Android 安装确认界面。 */
    suspend fun downloadAndInstall(release: AppReleaseInfo, currentVersion: String) = withContext(Dispatchers.IO) {
        require(isNewerVersion(release.version, currentVersion)) { "当前已是最新版本" }
        val parsedChecksumsUrl = URL(release.checksumsUrl)
        require(parsedChecksumsUrl.protocol == "https" && parsedChecksumsUrl.host.equals("github.com", true)) {
            "SHA256SUMS 链接必须来自 GitHub HTTPS"
        }
        val checksums = readGithubReleaseAsset(release.checksumsUrl, MAX_METADATA_BYTES)
        val expectedHash = parseSha256(checksums, release.apkName)
        val directory = File(appContext.cacheDir, "app_updates").apply { mkdirs() }
        val apkFile = File(directory, release.apkName)
        require(apkFile.canonicalFile.parentFile == directory.canonicalFile) { "无效的安装包名称" }
        downloadHttpsFile(release.apkUrl, apkFile)
        val actualHash = sha256(apkFile)
        if (!actualHash.equals(expectedHash, ignoreCase = true)) {
            apkFile.delete()
            error("安装包校验失败，已删除下载文件")
        }
        val packageInfo = appContext.packageManager.getPackageArchiveInfo(
            apkFile.absolutePath,
            android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES,
        ) ?: error("下载文件不是有效 APK")
        require(packageInfo.packageName == appContext.packageName) { "APK 包名与当前客户端不一致" }
        require(packageInfo.versionName?.removePrefix("v") == release.version) { "APK 版本与 Release 标签不一致" }
        val installedSigners = appContext.packageManager.getPackageInfo(
            appContext.packageName,
            android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES,
        ).signingInfo?.apkContentsSigners.orEmpty().map { signer -> sha256(signer.toByteArray()) }.toSet()
        val downloadedSigners = packageInfo.signingInfo?.apkContentsSigners.orEmpty().map { signer -> sha256(signer.toByteArray()) }.toSet()
        require(installedSigners.isNotEmpty() && installedSigners == downloadedSigners) {
            "APK 签名与当前安装版本不一致，已停止安装"
        }
        withContext(Dispatchers.Main) {
            val apkUri: Uri = FileProvider.getUriForFile(
                appContext,
                "${appContext.packageName}.fileprovider",
                apkFile,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(apkUri, APK_MIME_TYPE)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            appContext.startActivity(intent)
        }
    }

    companion object {
        private const val PREFERENCES = "moviepilot_app_update_v1"
        private const val KEY_AUTOMATIC_CHECKS = "automatic_checks_enabled"
        private const val KEY_RATE_LIMIT_UNTIL = "github_rate_limit_until_ms"
        private val releaseRequestMutex = Mutex()
        private const val RELEASE_API_URL = "https://api.github.com/repos/jxxghp/MoviePilot-App/releases/latest"
        private const val MAX_METADATA_BYTES = 2 * 1024 * 1024
        private const val MAX_APK_BYTES = 250L * 1024L * 1024L
        private const val MAX_RELEASE_NOTES_CHARS = 12_000
        private const val APK_MIME_TYPE = "application/vnd.android.package-archive"

        /** 比较稳定版语义版本号，拒绝用低版本降级覆盖安装。 */
        fun isNewerVersion(candidate: String, current: String): Boolean {
            val left = parseVersion(candidate) ?: return false
            val right = parseVersion(current) ?: return false
            for (index in 0 until maxOf(left.size, right.size)) {
                val a = left.getOrElse(index) { 0L }
                val b = right.getOrElse(index) { 0L }
                if (a != b) return a > b
            }
            return false
        }

        /** 从 SHA256SUMS 精确匹配目标文件名，不接受路径或前缀匹配。 */
        fun parseSha256(contents: String, fileName: String): String {
            require(fileName.isNotBlank() && '/' !in fileName && '\\' !in fileName) { "无效的安装包名称" }
            return contents.lineSequence().mapNotNull { line ->
                val match = SHA256_LINE.matchEntire(line.trim()) ?: return@mapNotNull null
                val name = match.groupValues[2].removePrefix("*")
                match.groupValues[1].takeIf { name == fileName }
            }.singleOrNull() ?: error("SHA256SUMS 中没有唯一的安装包校验值")
        }

        private val SHA256_LINE = Regex("^([a-fA-F0-9]{64})\\s+(.+)$")

        private fun parseVersion(value: String): List<Long>? {
            val normalized = value.trim().removePrefix("v")
            if (!normalized.matches(Regex("\\d+(?:\\.\\d+){1,3}"))) return null
            return normalized.split('.').map { it.toLongOrNull() ?: return null }
        }

        private fun requireGithubUrl(raw: String): String {
            val url = URL(raw)
            require(url.protocol == "https" && url.host.equals("github.com", true) ||
                url.protocol == "https" && url.host.equals("api.github.com", true)) {
                "GitHub Release 返回了非可信链接"
            }
            return url.toString()
        }

        private fun readGithubReleaseAsset(rawUrl: String, maxBytes: Int): String {
            val connection = openTrustedGithubConnection(rawUrl, mapOf("User-Agent" to "MoviePilot-Android-App"))
            try {
                check(connection.responseCode in 200..299) { "GitHub 请求失败（HTTP ${connection.responseCode}）" }
                check(connection.contentLengthLong <= maxBytes || connection.contentLengthLong < 0) { "GitHub 响应超出大小限制" }
                val bytes = connection.inputStream.use { input ->
                    val output = java.io.ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    var total = 0
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        total += count
                        check(total <= maxBytes) { "GitHub 响应超出大小限制" }
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                }
                return bytes.toString(Charsets.UTF_8)
            } finally {
                connection.disconnect()
            }
        }

        private fun openTrustedGithubConnection(rawUrl: String, headers: Map<String, String>): HttpURLConnection {
            val allowedHosts = setOf("github.com", "api.github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com")
            var current = URL(rawUrl)
            repeat(6) { redirectCount ->
                require(current.protocol == "https" && current.host.lowercase() in allowedHosts) {
                    "GitHub Release 请求包含非可信地址"
                }
                val connection = (current.openConnection() as HttpURLConnection).apply {
                    connectTimeout = 20_000
                    readTimeout = 60_000
                    instanceFollowRedirects = false
                    headers.forEach { (name, value) -> setRequestProperty(name, value) }
                }
                val status = connection.responseCode
                if (status in 300..399) {
                    val location = connection.getHeaderField("Location")
                    connection.disconnect()
                    check(redirectCount < 5 && !location.isNullOrBlank()) { "GitHub Release 重定向异常" }
                    current = URL(current, location)
                } else {
                    return connection
                }
            }
            error("GitHub Release 重定向次数超限")
        }

        private fun readHttpsText(rawUrl: String, maxBytes: Int, rateLimit: AppUpdateRateLimit): String {
            val connection = openTrustedGithubConnection(
                rawUrl,
                mapOf("Accept" to "application/vnd.github+json", "User-Agent" to "MoviePilot-Android-App"),
            )
            try {
                val status = connection.responseCode
                rateLimit.recordResponse(
                    status = status,
                    retryAfter = connection.getHeaderField("Retry-After"),
                    remaining = connection.getHeaderField("X-RateLimit-Remaining"),
                    reset = connection.getHeaderField("X-RateLimit-Reset"),
                )
                if (status == 403 || status == 429) rateLimit.requireAllowed()
                check(status in 200..299) { "GitHub 请求失败（HTTP $status）" }
                check(connection.contentLengthLong <= maxBytes || connection.contentLengthLong < 0) { "GitHub 响应超出大小限制" }
                val bytes = connection.inputStream.use { input ->
                    val output = java.io.ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    var total = 0
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        total += count
                        check(total <= maxBytes) { "GitHub 响应超出大小限制" }
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                }
                return bytes.toString(Charsets.UTF_8)
            } finally {
                connection.disconnect()
            }
        }

        private fun downloadHttpsFile(rawUrl: String, destination: File) {
            val connection = openTrustedGithubConnection(rawUrl, mapOf("User-Agent" to "MoviePilot-Android-App"))
            try {
                check(connection.responseCode in 200..299) { "APK 下载失败（HTTP ${connection.responseCode}）" }
                check(connection.contentLengthLong in 1..MAX_APK_BYTES) { "APK 文件大小无效或超过限制" }
                connection.inputStream.use { input -> destination.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        total += count
                        check(total <= MAX_APK_BYTES) { "APK 超出大小限制" }
                        output.write(buffer, 0, count)
                    }
                    check(total == connection.contentLengthLong) { "APK 下载不完整" }
                } }
            } catch (error: Throwable) {
                destination.delete()
                throw error
            } finally {
                connection.disconnect()
            }
        }

        private fun sha256(bytes: ByteArray): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
            return digest.joinToString("") { "%02x".format(it.toInt() and 0xff) }
        }

        private fun sha256(file: File): String {
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xff) }
        }
    }
}
