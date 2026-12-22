package com.moviepilot.feature.settings

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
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

/** GitHub Release 中与本设备匹配的官方 APK 文件名与 Android 版本。 */
internal data class AndroidReleaseApk(val name: String, val version: String)

/** 客户端自更新的偏好和 GitHub Release 查询、校验、系统安装交接逻辑。 */
class AppUpdateRepository(context: Context) {
    private val appContext = context.applicationContext
    private val preferences = appContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
    private val rateLimit = AppUpdateRateLimit(
        blockedUntilMs = { preferences.getLong(KEY_RATE_LIMIT_UNTIL, 0L) },
        recordBlockedUntilMs = { preferences.edit().putLong(KEY_RATE_LIMIT_UNTIL, it).apply() },
    )

    /** 是否允许自动检查；手动与自动检查继续共用本机 GitHub 限流窗口。 */
    var automaticChecksEnabled: Boolean
        get() = preferences.getBoolean(KEY_AUTOMATIC_CHECKS, false)
        set(value) { preferences.edit().putBoolean(KEY_AUTOMATIC_CHECKS, value).apply() }

    /** 仅作用于版本、SHA 和 APK 请求的本机代理；空值保留系统代理和 VPN，不同步到实例。 */
    var updateProxyUrl: String
        get() = preferences.getString(KEY_UPDATE_PROXY_URL, "").orEmpty()
        set(value) { preferences.edit().putString(KEY_UPDATE_PROXY_URL, normalizeProxyUrl(value)).apply() }

    /** 宿主启动时回收进程中断遗留的过期安装包；在途下载和安装器仍持有的文件不受影响。 */
    suspend fun pruneAbandonedApks() = withContext(Dispatchers.IO) {
        AppUpdateApkCache.prune(File(appContext.cacheDir, "app_updates"))
    }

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
    suspend fun fetchLatestRelease(): AppReleaseInfo {
        // 在每次调用入口重新读取；已长期持有的自动检查 Repository 也能获取新偏好。
        val proxySnapshot = updateProxyUrl
        return appUpdateWithinDeadline(CHECK_TIMEOUT_MS) {
            withContext(Dispatchers.IO) { fetchLatestRelease(proxySnapshot) }
        }
    }

    /** 在同一限流互斥区内查询官方元数据，并使用调用入口的代理快照。 */
    private suspend fun fetchLatestRelease(proxySnapshot: String): AppReleaseInfo {
        val json = releaseRequestMutex.withLock {
            rateLimit.requireAllowed()
            AppUpdateNetwork(proxySnapshot).use { network ->
                network.readText(RELEASE_API_URL, MAX_METADATA_BYTES, rateLimit)
            }
        }
        val release = JSONObject(json)
        require(parseVersion(release.optString("tag_name")) != null &&
            !release.optBoolean("draft") && !release.optBoolean("prerelease")) {
            "GitHub 未返回有效的稳定版信息"
        }
        val assets = release.optJSONArray("assets") ?: error("Release 未提供安装包")
        val isArm64 = android.os.Build.SUPPORTED_ABIS.any { it.equals("arm64-v8a", ignoreCase = true) }
        val byName = buildMap<String, JSONObject> {
            for (index in 0 until assets.length()) {
                val asset = assets.optJSONObject(index) ?: continue
                put(asset.optString("name"), asset)
            }
        }
        val selectedApk = selectAndroidApk(byName.keys, isArm64)
            ?: error("Release 中没有适用于此设备架构的 APK")
        val checksumAsset = byName["SHA256SUMS"] ?: error("Release 未提供 SHA256SUMS，已停止安装以保护设备")
        return AppReleaseInfo(
            version = selectedApk.version,
            notes = release.optString("body").trim().take(MAX_RELEASE_NOTES_CHARS),
            releaseUrl = requireGithubUrl(release.optString("html_url")),
            apkName = selectedApk.name,
            apkUrl = requireGithubUrl(byName.getValue(selectedApk.name).optString("browser_download_url")),
            checksumsUrl = requireGithubUrl(checksumAsset.optString("browser_download_url")),
        )
    }

    /** 完成下载和校验后由前台宿主启动安装器；宿主须通过结果回调释放交接的缓存文件。 */
    @Suppress("DEPRECATION")
    suspend fun downloadAndInstall(
        release: AppReleaseInfo,
        currentVersion: String,
        launchInstaller: suspend (Intent, File) -> Unit,
        onProgress: (AppUpdateProgress) -> Unit = {},
        beforeInstall: suspend () -> Unit = {},
    ) {
        val proxySnapshot = updateProxyUrl
        appUpdateWithinDeadline(INSTALL_TIMEOUT_MS) {
            downloadMutex.withLock {
                withContext(Dispatchers.IO) {
                    require(isNewerVersion(release.version, currentVersion)) { "当前已是最新版本" }
                    require(AppUpdateUrls.source(release.checksumsUrl).host == "github.com") { "SHA256SUMS 链接必须来自 GitHub HTTPS" }
                    AppUpdateUrls.source(release.apkUrl)
                    AppUpdateNetwork(proxySnapshot).use { network ->
                        onProgress(AppUpdateProgress(AppUpdateStage.CHECKSUM))
                        val checksums = network.readText(release.checksumsUrl, MAX_METADATA_BYTES)
                        val expectedHash = parseSha256(checksums, release.apkName)
                        withAppUpdateTemporaryApk(File(appContext.cacheDir, "app_updates")) { apkFile ->
                            network.download(release.apkUrl, apkFile, MAX_APK_BYTES, onProgress)
                            currentCoroutineContext().ensureActive()
                            onProgress(AppUpdateProgress(AppUpdateStage.VERIFYING))
                            if (!sha256(apkFile).equals(expectedHash, ignoreCase = true)) {
                                throw AppUpdateVerificationException(AppUpdateVerificationFailure.CHECKSUM)
                            }
                            verifyPackage(apkFile, release.version)
                            currentCoroutineContext().ensureActive()
                            withContext(Dispatchers.Main) {
                                currentCoroutineContext().ensureActive()
                                onProgress(AppUpdateProgress(AppUpdateStage.INSTALLER))
                                // 下载可在后台继续，但系统安装器只能在前台宿主恢复后交接。
                                beforeInstall()
                                currentCoroutineContext().ensureActive()
                                val apkUri: Uri = FileProvider.getUriForFile(
                                    appContext,
                                    "${appContext.packageName}.fileprovider",
                                    apkFile,
                                )
                                // 显式请求安装结果；不使用 NEW_TASK，以免系统提前返回取消而仍在读取 APK。
                                val intent = Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
                                    setDataAndType(apkUri, APK_MIME_TYPE)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    putExtra(Intent.EXTRA_RETURN_RESULT, true)
                                }
                                // 必须紧邻安装交接再次检查，防止取消后排队的主线程回调启动安装器。
                                currentCoroutineContext().ensureActive()
                                launchInstaller(intent, apkFile)
                            }
                        }
                    }
                }
            }
        }
    }

    /** 对 APK 包名、发布版本和当前安装签名逐项校验，阻塞平台调用前后检查取消。 */
    private suspend fun verifyPackage(apkFile: File, version: String) {
        // PackageManager 解析和 Binder 调用无法保证平台即时中断；前后均检查取消，
        // 即便底层晚返回也绝不会继续安装，随后 finally 删除该次独占 APK。
        val packageInfo = try {
            runInterruptible(Dispatchers.IO) {
                appContext.packageManager.getPackageArchiveInfo(
                    apkFile.absolutePath,
                    android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES,
                )
            }
        } catch (error: Exception) {
            currentCoroutineContext().ensureActive()
            throw AppUpdateVerificationException(AppUpdateVerificationFailure.INVALID_APK)
        } ?: throw AppUpdateVerificationException(AppUpdateVerificationFailure.INVALID_APK)
        currentCoroutineContext().ensureActive()
        if (packageInfo.packageName != appContext.packageName) throw AppUpdateVerificationException(AppUpdateVerificationFailure.PACKAGE_NAME)
        if (packageInfo.versionName?.removePrefix("v") != version) throw AppUpdateVerificationException(AppUpdateVerificationFailure.VERSION)
        val installedSigners = runInterruptible(Dispatchers.IO) {
            appContext.packageManager.getPackageInfo(
                appContext.packageName,
                android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES,
            )
        }.signingInfo?.apkContentsSigners.orEmpty().map { signer -> sha256(signer.toByteArray()) }.toSet()
        currentCoroutineContext().ensureActive()
        val downloadedSigners = packageInfo.signingInfo?.apkContentsSigners.orEmpty().map { signer -> sha256(signer.toByteArray()) }.toSet()
        if (installedSigners.isEmpty() || installedSigners != downloadedSigners) {
            throw AppUpdateVerificationException(AppUpdateVerificationFailure.SIGNATURE)
        }
        currentCoroutineContext().ensureActive()
    }

    companion object {
        internal const val RELEASES_PAGE = "https://github.com/jxxghp/MoviePilot-App/releases"
        private const val PREFERENCES = "moviepilot_app_update_v1"
        private const val KEY_AUTOMATIC_CHECKS = "automatic_checks_enabled"
        private const val KEY_RATE_LIMIT_UNTIL = "github_rate_limit_until_ms"
        private const val KEY_UPDATE_PROXY_URL = "update_proxy_url"
        private val releaseRequestMutex = Mutex()
        private val downloadMutex = Mutex()
        private const val CHECK_TIMEOUT_MS = 90_000L
        private const val INSTALL_TIMEOUT_MS = 15 * 60_000L
        private const val RELEASE_API_URL = "https://api.github.com/repos/jxxghp/MoviePilot-App/releases/latest"
        private const val MAX_METADATA_BYTES = 2L * 1024L * 1024L
        private const val MAX_APK_BYTES = 250L * 1024L * 1024L
        private const val MAX_RELEASE_NOTES_CHARS = 12_000
        private const val APK_MIME_TYPE = "application/vnd.android.package-archive"
        private val ANDROID_APK = Regex("""MoviePilot-(\d+\.\d+\.\d+)-android-(arm64-v8a|universal)\.apk""")

        /** 从产物名读取 Android 独立版本，ARM64 设备优先使用精简包。 */
        internal fun selectAndroidApk(names: Iterable<String>, isArm64: Boolean): AndroidReleaseApk? {
            var selected: AndroidReleaseApk? = null
            for (name in names) {
                val match = ANDROID_APK.matchEntire(name) ?: continue
                val version = match.groupValues[1]
                val arm64 = match.groupValues[2] == "arm64-v8a"
                if (arm64 && !isArm64 || parseVersion(version) == null) continue
                val previous = selected
                if (previous == null || isNewerVersion(version, previous.version) || version == previous.version && arm64) {
                    selected = AndroidReleaseApk(name, version)
                }
            }
            return selected
        }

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
            }.singleOrNull() ?: throw AppUpdateVerificationException(AppUpdateVerificationFailure.CHECKSUM_MANIFEST)
        }

        private val SHA256_LINE = Regex("^([a-fA-F0-9]{64})\\s+(.+)$")

        /** 仅解析稳定版数字版本，拒绝预发布、异常段数和数值溢出。 */
        private fun parseVersion(value: String): List<Long>? {
            val normalized = value.trim().removePrefix("v")
            if (!normalized.matches(Regex("\\d+(?:\\.\\d+){1,3}"))) return null
            return normalized.split('.').map { it.toLongOrNull() ?: return null }
        }

        /** 校验并规范化更新专用代理，空字符串表示系统默认；错误信息不包含原始输入。 */
        fun normalizeProxyUrl(raw: String): String = AppUpdateProxy.normalize(raw)

        /** 保留官方 GitHub HTTPS 源地址，禁止把镜像或未校验重定向持久化。 */
        private fun requireGithubUrl(raw: String): String = AppUpdateUrls.source(raw).toString()

        /** 对签名证书等内存字节计算固定长度 SHA256 摘要。 */
        private fun sha256(bytes: ByteArray): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
            return digest.joinToString("") { "%02x".format(it.toInt() and 0xff) }
        }

        /** 分块计算安装包摘要，避免大文件占用内存并及时响应取消。 */
        private suspend fun sha256(file: File): String {
            val context = currentCoroutineContext()
            return runInterruptible(Dispatchers.IO) {
                val digest = MessageDigest.getInstance("SHA-256")
                file.inputStream().use { input ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        context.ensureActive()
                        val count = input.read(buffer)
                        if (count < 0) break
                        digest.update(buffer, 0, count)
                    }
                }
                context.ensureActive()
                digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xff) }
            }
        }
    }
}
