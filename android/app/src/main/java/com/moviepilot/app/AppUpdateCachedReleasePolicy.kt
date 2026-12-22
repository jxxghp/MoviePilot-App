package com.moviepilot.app

import com.moviepilot.feature.settings.AppReleaseInfo
import java.net.URI
import java.util.Locale

/** 持久缓存只是应用私有的可信查询快照；恢复时仍复核版本、安装包名和 GitHub HTTPS 源地址。 */
internal object AppUpdateCachedReleasePolicy {
    private val versionPattern = Regex("\\d+(?:\\.\\d+){1,3}")
    private val sourceHosts = setOf("github.com", "api.github.com")

    /** 不接受外部通知提供的缓存；损坏、旧格式或非官方源数据必须重新查询。 */
    fun isTrusted(release: AppReleaseInfo): Boolean {
        if (!versionPattern.matches(release.version) || release.notes.length > 12_000) return false
        val prefix = "MoviePilot-${release.version}-android-"
        if (release.apkName != "${prefix}arm64-v8a.apk" && release.apkName != "${prefix}universal.apk") return false
        return listOf(release.releaseUrl, release.apkUrl, release.checksumsUrl).all(::isOfficialSource)
    }

    private fun isOfficialSource(raw: String): Boolean = runCatching {
        if (raw.length > 8_192) return false
        val uri = URI(raw)
        uri.scheme == "https" && uri.host?.lowercase(Locale.ROOT) in sourceHosts &&
            (uri.port == -1 || uri.port == 443) && uri.rawUserInfo == null &&
            '@' !in uri.rawAuthority.orEmpty() && uri.fragment == null
    }.getOrDefault(false)
}
