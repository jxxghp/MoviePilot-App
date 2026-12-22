package com.moviepilot.feature.settings

import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 在 Android 原生窗口中验收真实更新组件；版本和进度为受控数据，不连接用户实例或安装 APK。 */
@RunWith(AndroidJUnit4::class)
class AppUpdateDialogHostTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private lateinit var repository: AppUpdateRepository
    private var controlledModel: AppUpdateDialogViewModel? = null
    private val release = AppReleaseInfo(
        version = "2.1.3",
        notes = "更新专用代理与统一更新窗口\n\n" +
            "支持 HTTP / SOCKS5 代理，仅用于客户端版本检查和安装包下载。\n\n" +
            "下载进度、校验状态和取消操作集中展示；更新说明可以独立滚动。\n\n" +
            (1..20).joinToString("\n\n") { "更新说明第 $it 项：优化网络连接与更新体验，保留系统安装确认。" },
        releaseUrl = "https://github.com/jxxghp/MoviePilot-App/releases/tag/v2.1.3",
        apkName = "MoviePilot-2.1.3-android-arm64-v8a.apk",
        apkUrl = "https://github.com/jxxghp/MoviePilot-App/releases/download/v2.1.3/MoviePilot-2.1.3-android-arm64-v8a.apk",
        checksumsUrl = "https://github.com/jxxghp/MoviePilot-App/releases/download/v2.1.3/SHA256SUMS",
    )

    /** 每例使用专属测试 APK 的偏好，避免自动检查或上一个窗口影响结果。 */
    @Before fun setUp() {
        instrumentation.targetContext.getSharedPreferences("moviepilot_app_update_v1", 0).edit().clear().commit()
        clearPrompts()
        repository = AppUpdateRepository(instrumentation.targetContext)
    }

    /** 取消受控任务并清空全局窗口，不将测试配置留给下一例。 */
    @After fun tearDown() {
        instrumentation.runOnMainSync { controlledModel?.cancel() }
        clearPrompts()
        repository.updateProxyUrl = ""
    }

    /** 长说明时进度、百分比和取消按钮仍可见；主动取消后能在原窗口展示结果。 */
    @Test fun longNotesKeepProgressAndCancellationVisible() {
        renderSettings()
        compose.runOnIdle { AppUpdatePromptCoordinator.requestManual(release) }
        compose.onNodeWithText("发现新版本 v2.1.3").assertIsDisplayed()
        compose.onNodeWithText("下载并安装").assertIsDisplayed()
        capture("update-confirmation")
        val gate = CompletableDeferred<Unit>()
        compose.runOnIdle {
            val model = ViewModelProvider(compose.activity)[AppUpdateDialogViewModel::class.java]
            controlledModel = model
            model.start(AppUpdatePromptCoordinator.pending.value!!) { progress ->
                progress(AppUpdateProgress(AppUpdateStage.DOWNLOADING, 25L * 1024 * 1024, 100L * 1024 * 1024))
                gate.await()
            }
        }
        compose.onNodeWithText("25.0 MiB / 100.0 MiB（25%）").assertIsDisplayed()
        compose.onNodeWithText("取消下载").assertIsDisplayed()
        capture("update-progress")
        compose.onNodeWithText("取消下载").performClick()
        compose.onNodeWithText("下载已取消，可重试或稍后更新").assertIsDisplayed()
        compose.onAllNodes(isDialog()).assertCountEquals(1)
        capture("update-cancelled")
    }

    /** 真实手动请求在自动更新窗口打开后失败，错误应排队而不是再叠一个本地 AlertDialog。 */
    @Test fun manualFailureWaitsBehindExistingUpdateDialog() {
        val received = CountDownLatch(1)
        val respond = CountDownLatch(1)
        MockWebServer().use { proxy ->
            proxy.dispatcher = object : Dispatcher() {
                /** 只处理本机 HTTPS CONNECT，并返回失败；绝不转发至 GitHub 或用户服务。 */
                override fun dispatch(request: RecordedRequest): MockResponse {
                    received.countDown()
                    check(respond.await(10, TimeUnit.SECONDS))
                    return MockResponse().setResponseCode(502)
                }
            }
            proxy.start()
            repository.updateProxyUrl = "http://127.0.0.1:${proxy.port}"
            try {
                renderSettings()
                compose.onNodeWithText("检查更新").performClick()
                assertTrue(received.await(5, TimeUnit.SECONDS))
                compose.runOnIdle { AppUpdatePromptCoordinator.requestManual(release) }
                compose.onNodeWithText("发现新版本 v2.1.3").assertIsDisplayed()
                respond.countDown()
                compose.waitUntil(5_000) {
                    compose.onAllNodesWithText("检查中").fetchSemanticsNodes().isEmpty()
                }
                compose.onAllNodes(isDialog()).assertCountEquals(1)
                compose.onAllNodesWithText("检查更新失败，请检查更新代理或网络后重试").assertCountEquals(0)
                compose.onNodeWithText("稍后").performClick()
                compose.onNodeWithText("检查更新失败，请检查更新代理或网络后重试").assertIsDisplayed()
                compose.onAllNodes(isDialog()).assertCountEquals(1)
                capture("queued-check-failure")
            } finally {
                respond.countDown()
            }
        }
    }

    /** 手动检查行紧接版本分组标题，并排在自动检查与代理配置之前。 */
    @Test fun manualCheckAppearsBeforeAutomaticChecksAndProxy() {
        renderSettings()
        compose.onAllNodesWithText("当前版本").assertCountEquals(1)
        compose.onAllNodesWithText("检查更新").assertCountEquals(1)
        compose.onNodeWithText("检查更新").assertIsDisplayed()
        val versionTitleTop = compose.onNodeWithText("客户端版本").fetchSemanticsNode().boundsInRoot.top
        val manualTop = compose.onNodeWithText("当前版本").fetchSemanticsNode().boundsInRoot.top
        val automaticTop = compose.onNodeWithText("自动检查更新").fetchSemanticsNode().boundsInRoot.top
        val proxyTop = compose.onNodeWithText("更新专用代理").fetchSemanticsNode().boundsInRoot.top
        assertTrue("手动检查应紧接客户端版本标题之后", versionTitleTop < manualTop)
        assertTrue("手动检查应位于自动检查之前", manualTop < automaticTop)
        assertTrue("自动检查应位于更新代理之前", automaticTop < proxyTop)
        capture("update-settings-order")
    }

    /** 代理设置复用正式输入组件，截图核对说明、输入框与保存操作在手机上可见。 */
    @Test fun updateProxyConfigurationRemainsUsable() {
        renderSettings()
        compose.onNodeWithText("更新专用代理").performClick()
        compose.onNodeWithText("HTTP / SOCKS5 代理地址").assertIsDisplayed()
        compose.onNodeWithText("保存").assertIsDisplayed()
        capture("update-proxy")
    }

    /** 以正式主题渲染真实设置面板和全局宿主，无需登录或注入业务凭据。 */
    private fun renderSettings() {
        compose.setContent {
            MoviePilotTheme(NativeAppearanceStore(null)) {
                Surface(Modifier.fillMaxSize()) {
                    Box(Modifier.fillMaxSize()) {
                        Column(Modifier.padding(horizontal = 20.dp, vertical = 36.dp)) {
                            Text("客户端版本", style = MaterialTheme.typography.labelMedium, modifier = Modifier.padding(start = 6.dp, bottom = 8.dp))
                            AppUpdateSettingsPanel(repository, onAutomaticChecksChanged = {})
                        }
                        AppUpdateDialogHost(repository)
                    }
                }
            }
        }
    }

    /** 保存模拟器原始屏幕像素，供主机拉取与逐张视觉检查。 */
    private fun capture(name: String) {
        compose.waitForIdle()
        val prefix = InstrumentationRegistry.getArguments().getString("capture_prefix", "portrait")
        val directory = requireNotNull(instrumentation.targetContext.getExternalFilesDir("screenshots")).apply { mkdirs() }
        val screenshot = requireNotNull(instrumentation.uiAutomation.takeScreenshot())
        File(directory, "$prefix-$name.png").outputStream().use {
            check(screenshot.compress(Bitmap.CompressFormat.PNG, 100, it))
        }
        screenshot.recycle()
    }

    /** 清空活动窗口及有界等待队列，防止用例之间共享展示水位。 */
    private fun clearPrompts() {
        while (true) {
            val pending = AppUpdatePromptCoordinator.pending.value ?: return
            AppUpdatePromptCoordinator.dismiss(pending.id)
        }
    }
}
