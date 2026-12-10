package com.moviepilot.app

import android.content.Intent
import android.content.res.Configuration
import android.graphics.drawable.ColorDrawable
import android.os.Bundle
import android.util.Base64
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import androidx.lifecycle.lifecycleScope
import coil.Coil
import coil.ImageLoader
import coil.decode.DataSource
import coil.decode.ImageSource
import coil.decode.ImageDecoderDecoder
import coil.disk.DiskCache
import coil.fetch.FetchResult
import coil.fetch.Fetcher
import coil.fetch.SourceResult
import coil.memory.MemoryCache
import coil.request.Options
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceMode
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.feature.settings.AppUpdateDialogHost
import com.moviepilot.feature.settings.AppUpdatePromptCoordinator
import com.moviepilot.feature.settings.AppUpdateRepository
import com.moviepilot.media.LocalMediaMetadataExtractor
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.PlaybackPipBridge
import com.moviepilot.pluginhost.runtime.AndroidPluginCapsuleManager
import com.moviepilot.rustbridge.CloudflareAccessOAuthManager
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okio.Buffer

/**
 * MoviePilot Android 主入口 Activity：
 * 启用全屏 Edge-to-Edge 透明状态栏/导航栏，处理 `moviepilot://` 深度链接与系统音视频文件打开方式。
 */
class MainActivity : ComponentActivity() {
    private lateinit var repository: MoviePilotRepository
    private lateinit var appearanceStore: NativeAppearanceStore
    private val notificationUpdateChecker by lazy {
        NotificationAppUpdateChecker(
            currentVersion = {
                packageManager.getPackageInfo(packageName, 0).versionName.orEmpty().removePrefix("v")
            },
            fetchLatestRelease = { AppUpdateRepository(applicationContext).fetchLatestRelease() },
            requestManualPrompt = AppUpdatePromptCoordinator::requestManual,
            reportMessage = AppUpdatePromptCoordinator::reportMessage,
        )
    }

    private var pendingDeepLink by mutableStateOf<String?>(null)
    private var pendingDeepLinkOrigin by mutableStateOf<String?>(null)
    private var pendingExternalMedia by mutableStateOf<MediaPlaybackRequest?>(null)

    /** 初始化共享图片管线、原生主题与业务导航。 */
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)

        AndroidPushProvider.ensureChannels(this)
        AndroidAppUpdateSyncManager.observeForeground(applicationContext)
        repository = (application as MoviePilotApplication).repository
        // 为 Coil 注入同源鉴权、Cookie 复用 OkHttpClient 与 data:image Base64 解码器，秒开全部海报、用户头像与站点图标
        Coil.setImageLoader(
            ImageLoader.Builder(applicationContext)
                .okHttpClient {
                    repository.transport.buildImageClient(
                        serverUrlProvider = { (repository.session.value as? SessionState.Authenticated)?.serverUrl },
                        tokenProvider = { (repository.session.value as? SessionState.Authenticated)?.token },
                        externalFallbackUrlProvider = { externalUrl -> repository.buildExternalImageFallbackUrl(externalUrl) },
                    )
                }
                .components {
                    // API 29+ 使用平台逐帧解码 GIF / 动态 WebP，复用现有鉴权与缓存。
                    add(ImageDecoderDecoder.Factory())
                    add(
                        Fetcher.Factory<android.net.Uri> { data, options, _ ->
                            val raw = data.toString()
                            if (raw.startsWith("data:image/")) Base64DataUriFetcher(raw, options) else null
                        },
                    )
                    add(
                        Fetcher.Factory<String> { data, options, _ ->
                            if (data.startsWith("data:image/")) Base64DataUriFetcher(data, options) else null
                        },
                    )
                }
                .memoryCache {
                    MemoryCache.Builder(applicationContext)
                        .maxSizePercent(0.25)
                        .build()
                }
                .diskCache {
                    DiskCache.Builder()
                        .directory(applicationContext.cacheDir.resolve("image_cache"))
                        .maxSizeBytes(256L * 1024L * 1024L)
                        .build()
                }
                .respectCacheHeaders(false)
                .allowRgb565(true)
                .crossfade(120)
                .build(),
        )
        appearanceStore = NativeAppearanceStore(applicationContext)
        if (savedInstanceState == null || AppUpdateNotificationRoute.isUpdateRequest(intent?.action)) {
            handleIntent(intent)
        }
        val systemDark = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val initialDark = appearanceStore.resolveIsDark(systemDark)
        window.setBackgroundDrawable(
            ColorDrawable(if (initialDark) android.graphics.Color.BLACK else 0xFFF4F6FA.toInt()),
        )

        setContent {
            MoviePilotTheme(appearanceStore = appearanceStore) {
                val isDark = LocalMoviePilotColors.current.isDark
                val view = LocalView.current
                LaunchedEffect(isDark, appearanceStore.mode, appearanceStore.pureBlackDark) {
                    window.setBackgroundDrawable(
                        ColorDrawable(if (isDark) android.graphics.Color.BLACK else 0xFFF4F6FA.toInt()),
                    )
                    appearanceStore.syncPlatformNightMode()
                }
                SideEffect {
                    val controller = WindowCompat.getInsetsController(window, view)
                    controller.isAppearanceLightStatusBars = !isDark
                    controller.isAppearanceLightNavigationBars = !isDark
                }
                val updateRepository = remember(applicationContext) { AppUpdateRepository(applicationContext) }
                MoviePilotRootShell(
                    repository = repository,
                    incomingDeepLink = pendingDeepLink,
                    incomingDeepLinkOrigin = pendingDeepLinkOrigin,
                    incomingExternalMedia = pendingExternalMedia,
                    onConsumeDeepLink = {
                        pendingDeepLink = null
                        pendingDeepLinkOrigin = null
                    },
                    onConsumeExternalMedia = { pendingExternalMedia = null },
                )
                AppUpdateDialogHost(updateRepository = updateRepository)
            }
        }
    }

    /** 前台恢复插件胶囊。 */
    override fun onStart() {
        super.onStart()
        AndroidPluginCapsuleManager.onHostAppForegrounded(applicationContext)
    }

    /** 恢复系统通行密钥回调。 */
    override fun onResume() {
        super.onResume()
        com.moviepilot.rustbridge.PasskeyAuthManager.notifyActivityResumed()
    }

    /** 后台暂停宿主插件交互。 */
    override fun onStop() {
        super.onStop()
        if (!isChangingConfigurations) {
            AndroidPluginCapsuleManager.onHostAppBackgrounded(applicationContext)
        }
    }

    /** 处理已存在 Activity 收到的新入口。 */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    /** 将离开应用的动作交给播放器画中画桥。 */
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        PlaybackPipBridge.notifyUserLeaveHint()
    }

    /** 分发通知、深链和用户授权的本地媒体。 */
    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        if (AppUpdateNotificationRoute.isUpdateRequest(intent.action)) {
            // 不读取任何通知 Release/URL Extra；显式手动查询绕过自动关闭和普通冷却。
            lifecycleScope.launch {
                val accepted = notificationUpdateChecker.check()
                // 仅成功完成（含已向 Host 交付错误提示）后消费；旋转取消仍可重新查询。
                if (accepted && this@MainActivity.intent === intent) intent.action = null
            }
            return
        }
        // 支持验收测试通过显式 Extra 切换外观深浅色（不引入任何硬编码业务数据）
        intent.getStringExtra("appearance_mode")?.let { modeId ->
            appearanceStore.updateMode(NativeAppearanceMode.fromId(modeId))
        }
        val extraRoute = (
            intent.getStringExtra(AndroidPushProvider.EXTRA_NOTIFICATION_ROUTE)
                ?: intent.getStringExtra("route")
            )?.trim()
        if (!extraRoute.isNullOrEmpty() && extraRoute.startsWith("/")) {
            pendingDeepLinkOrigin = intent.getStringExtra(AndroidPushProvider.EXTRA_NOTIFICATION_ORIGIN)
                ?: intent.getStringExtra("origin")
            pendingDeepLink = extraRoute
            return
        }
        val uri = intent.data ?: return
        when (uri.scheme?.lowercase()) {
            "moviepilot" -> {
                if (uri.host?.equals("oauth", ignoreCase = true) == true) {
                    CloudflareAccessOAuthManager.handleCallbackUri(uri.toString())
                    return
                }
                if (uri.host?.equals("passkey", ignoreCase = true) == true) {
                    com.moviepilot.rustbridge.PasskeyAuthManager.handleCallbackUri(uri.toString())
                    return
                }
                pendingDeepLinkOrigin = null
                pendingDeepLink = uri.toString()
            }
            "moviepilot-app" -> {
                pendingDeepLinkOrigin = AndroidPushProvider.extractNotificationOrigin(uri.toString())
                pendingDeepLink = uri.toString()
            }
            "content", "file" -> {
                val mimeHint = intent.type
                if (uri.scheme.equals("content", ignoreCase = true) &&
                    (intent.flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION) != 0
                ) {
                    runCatching {
                        contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                }
                lifecycleScope.launch {
                    val extracted = withContext(Dispatchers.IO) {
                        runCatching {
                            LocalMediaMetadataExtractor.buildLocalPlaybackRequest(
                                context = applicationContext,
                                uri = uri,
                                mimeHint = mimeHint,
                            )
                        }.getOrNull()
                    }
                    if (extracted != null) {
                        pendingExternalMedia = extracted
                    }
                }
            }
        }
    }
}

/** 支持 `data:image/...;base64,...` 内联头像与 PT 站点 Favicon 直接由 Coil 渲染。 */
private class Base64DataUriFetcher(
    private val dataUri: String,
    private val options: Options,
) : Fetcher {
    /** 保留内联图片字节与 MIME，由同一个 Coil 解码器处理静态和动画。 */
    override suspend fun fetch(): FetchResult {
        val commaIdx = dataUri.indexOf(',')
        val header = if (commaIdx > 0) dataUri.substring(5, commaIdx) else "image/png"
        val mime = header.substringBefore(';').ifBlank { "image/png" }
        val payload = if (commaIdx > 0) dataUri.substring(commaIdx + 1) else ""
        require(payload.length <= 8 * 1024 * 1024 * 4 / 3 + 4) { "Image response exceeds limit" }
        val bytes = Base64.decode(payload, Base64.DEFAULT)
        require(bytes.size <= 8 * 1024 * 1024) { "Image response exceeds limit" }
        return SourceResult(
            source = ImageSource(Buffer().write(bytes), options.context),
            mimeType = mime,
            dataSource = DataSource.MEMORY,
        )
    }
}
