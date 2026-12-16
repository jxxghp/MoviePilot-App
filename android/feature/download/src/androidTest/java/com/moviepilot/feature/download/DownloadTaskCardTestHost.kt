package com.moviepilot.feature.download

import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import coil.Coil
import coil.ImageLoader
import coil.decode.DataSource
import coil.fetch.DrawableResult
import coil.fetch.FetchResult
import coil.fetch.Fetcher
import coil.request.ErrorResult
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.moviepilot.designsystem.LocalNativeAppLanguage
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppLanguage
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.rustbridge.DownloadTaskDto
import com.moviepilot.rustbridge.DownloadTaskMediaDto
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Before
import org.junit.Rule

/** 生产下载卡片仪器测试宿主；统一拦截所有 String/URI 图片，绝不访问外网或用户实例。 */
abstract class DownloadTaskCardTestHost {
    /** 使用真实 Activity 和 Compose 测试调度器，不替换生产卡片。 */
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    protected val posterUrl = "https://images.example.test/poster.png"
    protected val missingPosterUrl = "https://images.example.test/missing.png"
    protected val attempts = CopyOnWriteArrayList<String>()
    protected val successes = CopyOnWriteArrayList<String>()
    protected val errors = CopyOnWriteArrayList<String>()
    private lateinit var loader: ImageLoader

    /** 关闭缓存及淡入；图片成功、失败均由本机 Fetcher 和真实 Coil 事件确认。 */
    @Before fun installOfflineImages() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        loader = ImageLoader.Builder(context).memoryCache(null).diskCache(null).crossfade(false)
            .components {
                add(Fetcher.Factory<Uri> { data, _, _ -> offlineFetcher(data.toString()) })
                add(Fetcher.Factory<String> { data, _, _ -> offlineFetcher(data) })
            }.eventListenerFactory {
                object : coil.EventListener {
                    /** 仅记录实际成功，不把请求开始误当成成功。 */
                    override fun onSuccess(request: ImageRequest, result: SuccessResult) {
                        successes += request.data.toString()
                    }

                    /** 记录真实错误终态，供测试等待占位重组。 */
                    override fun onError(request: ImageRequest, result: ErrorResult) {
                        errors += request.data.toString()
                    }
                }
            }.build()
        Coil.setImageLoader(loader)
    }

    /** 释放进程级合成图片加载器，避免后续测试继承夹具。 */
    @After fun resetOfflineImages() {
        Coil.reset()
        if (::loader.isInitialized) loader.shutdown()
    }

    /** 未注册来源也立即失败，禁止回退到 Coil 的网络 Fetcher。 */
    private fun offlineFetcher(url: String): Fetcher = object : Fetcher {
        /** 仅为精确匹配的本机夹具生成绿色海报，其他地址受控报错。 */
        override suspend fun fetch(): FetchResult {
            attempts += url
            if (url != posterUrl) throw IOException("离线合成图片缺失；禁止网络回退")
            return DrawableResult(ColorDrawable(Color.GREEN), false, DataSource.MEMORY)
        }
    }

    /** 固定匿名合成任务，不实例化仓库、下载器连接或真实服务器配置。 */
    protected fun task(): DownloadTaskDto = DownloadTaskDto(
        hash = "offline-task", downloader = "离线下载器", title = "Offline.Show.S01E02.1080p",
        name = "旧任务名称", year = "2026", seasonEpisode = "S09E09", siteName = "演示站点",
        size = 1610612736.0, progress = 40.5, dlspeed = "2 MiB", upspeed = "0 B/s",
        leftTime = "1小时20分", media = DownloadTaskMediaDto(
            title = "离线剧集", type = "tv", season = "S01", episode = "E02", poster = posterUrl,
        ),
    )

    /** 在真实主题中 setContent；限制宽度并可覆盖字号，支持模拟轮询替换 DTO。 */
    protected fun show(
        item: DownloadTaskDto = task(),
        width: Dp = 320.dp,
        fontScale: Float = 1f,
        onSettings: () -> Unit = {},
        onDelete: () -> Unit = {},
        actionPending: Boolean = false,
        language: NativeAppLanguage = NativeAppLanguage.SimplifiedChinese,
        onToggle: () -> Unit = {},
    ): MutableState<DownloadTaskDto> {
        val current = mutableStateOf(item)
        val appearance = NativeAppearanceStore(null)
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(
                LocalDensity provides Density(density.density, fontScale),
                LocalNativeAppLanguage provides language,
            ) {
                MoviePilotTheme(appearance) {
                    Box(Modifier.widthIn(max = width).fillMaxWidth()) {
                        DownloadTaskCard(task = current.value, onToggle = onToggle,
                            onSettings = onSettings, onDelete = onDelete, actionPending = actionPending,
                            modifier = Modifier.testTag("download-card"))
                    }
                }
            }
        }
        return current
    }

    /** 等待真实错误送达后再验收生产组件占位，不依赖固定线程休眠。 */
    protected fun awaitError(url: String) {
        compose.waitUntil(5_000) { errors.contains(url) }
        compose.waitForIdle()
    }

    /** 等待图片真实加载完成并结束重组，避免误检占位节点。 */
    protected fun awaitPoster() {
        compose.waitUntil(5_000) { successes.contains(posterUrl) }
        compose.waitForIdle()
    }
}
