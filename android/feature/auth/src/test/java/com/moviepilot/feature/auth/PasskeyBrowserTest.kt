package com.moviepilot.feature.auth

import android.content.Intent
import android.net.Uri
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.browser.auth.AuthTabIntent
import androidx.browser.customtabs.CustomTabsIntent
import androidx.core.app.ActivityOptionsCompat
import com.moviepilot.rustbridge.PasskeyAuthManager
import com.moviepilot.rustbridge.PasskeyBrowserUnavailableException
import com.moviepilot.rustbridge.PasskeyCanceledException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.After
import org.junit.Before
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 通过真实 Android Intent/Bundle 验证认证标签页与一次性登录事务的成功、取消和过期边界。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [29], manifest = Config.NONE)
@OptIn(ExperimentalCoroutinesApi::class)
class PasskeyBrowserTest {
    /** 只替换系统主线程时钟，以确定性验证关闭事件与深链回调的竞争。 */
    @Before
    fun setMainDispatcher() { Dispatchers.setMain(StandardTestDispatcher()) }

    /** 每个用例结束后释放单例事务，防止认证结果串入其他用例。 */
    @After
    fun clearPending() {
        PasskeyAuthManager.cancelPending()
        Dispatchers.resetMain()
    }

    /** 认证使用可回调的应用内窗口，并为旧浏览器保留 Custom Tab 标记和原任务栈。 */
    @Test
    fun launchesAuthTabWithCustomTabFallbackAndNoNewTask() {
        val launcher = RecordingLauncher()
        val tab = buildPasskeyAuthTab("com.synthetic.browser")
        val url = Uri.parse("https://mp.example/native-passkey.html#request=synthetic")
        tab.launch(launcher, url, "moviepilot")
        val intent = requireNotNull(launcher.launched)
        assertEquals("com.synthetic.browser", intent.`package`)
        assertEquals(url, intent.data)
        assertTrue(intent.getBooleanExtra(AuthTabIntent.EXTRA_LAUNCH_AUTH_TAB, false))
        assertTrue(intent.hasExtra(CustomTabsIntent.EXTRA_SESSION))
        assertEquals("moviepilot", intent.getStringExtra(AuthTabIntent.EXTRA_REDIRECT_SCHEME))
        assertEquals(0, intent.flags and Intent.FLAG_ACTIVITY_NEW_TASK)
        assertTrue(tab.isEphemeralBrowsingEnabled)
    }

    /** 成功回调只交付一次，结果继续由仓库的共享内核校验后才能激活登录。 */
    @Test
    fun successfulResultCompletesOnlyTheCurrentWait() = runBlocking {
        val callback = "moviepilot://passkey/callback#result=synthetic"
        val result = PasskeyAuthManager.awaitBrowserCallback("https://mp.example/auth", 5) {
            handlePasskeyBrowserResult(AuthTabIntent.RESULT_OK, Uri.parse(callback))
        }
        assertEquals(callback, result.getOrThrow())
        assertFalse(PasskeyAuthManager.handleCallbackUri(callback))
    }

    /** 关闭认证窗口会解除加载态，并允许随后重新认证成功。 */
    @Test
    fun closingCanBeFollowedByANewSuccessfulAttempt() = runTest {
        val waiting = async(start = CoroutineStart.UNDISPATCHED) {
            PasskeyAuthManager.awaitBrowserCallback("https://mp.example/auth", 5) {
                handlePasskeyBrowserResult(AuthTabIntent.RESULT_CANCELED, null)
            }
        }
        runCurrent()
        advanceTimeBy(901)
        val canceled = waiting.await()
        assertTrue(canceled.exceptionOrNull() is PasskeyCanceledException)
        val next = PasskeyAuthManager.awaitBrowserCallback("https://mp.example/auth", 5) {
            handlePasskeyBrowserResult(AuthTabIntent.RESULT_OK, Uri.parse("moviepilot://passkey/callback#result=next"))
        }
        assertTrue(next.isSuccess)
    }

    /** 兼容浏览器先关闭窗口再投递深链时，宽限期保留这次成功回调。 */
    @Test
    fun callbackDuringCloseGracePeriodWins() = runTest {
        val waiting = async(start = CoroutineStart.UNDISPATCHED) {
            PasskeyAuthManager.awaitBrowserCallback("https://mp.example/auth", 5) {
                handlePasskeyBrowserResult(AuthTabIntent.RESULT_CANCELED, null)
            }
        }
        runCurrent()
        advanceTimeBy(500)
        val callback = "moviepilot://passkey/callback#result=grace"
        assertTrue(PasskeyAuthManager.handleCallbackUri(callback))
        assertEquals(callback, waiting.await().getOrThrow())
        advanceTimeBy(500)
        assertFalse(PasskeyAuthManager.handleCallbackUri(callback))
    }

    /** 空成功结果与窗口验证失败均结束事务，不继续请求登录完成接口。 */
    @Test
    fun invalidResultsReleasePendingAuthentication() = runBlocking {
        for (code in listOf(AuthTabIntent.RESULT_OK, AuthTabIntent.RESULT_VERIFICATION_FAILED)) {
            val result = PasskeyAuthManager.awaitBrowserCallback("https://mp.example/auth", 5) {
                handlePasskeyBrowserResult(code, null)
            }
            assertEquals("failed", result.exceptionOrNull()?.message)
            assertFalse(PasskeyAuthManager.handleCallbackUri("moviepilot://passkey/callback#result=late"))
        }
    }

    /** 无浏览器与登录页任务取消都不会留下可消费迟到回调的单例状态。 */
    @Test
    fun launchFailureAndCoroutineCancellationCleanPendingState() = runBlocking {
        val failure = PasskeyAuthManager.awaitBrowserCallback("https://mp.example/auth", 5) {
            throw PasskeyBrowserUnavailableException()
        }
        assertTrue(failure.exceptionOrNull() is PasskeyBrowserUnavailableException)
        withTimeoutOrNull(30) {
            PasskeyAuthManager.awaitBrowserCallback("https://mp.example/auth", 5) {}
        }
        assertFalse(PasskeyAuthManager.handleCallbackUri("moviepilot://passkey/callback#result=late"))
    }

    /** 实际计时过期后立即释放等待，拒绝随后到达的认证回调。 */
    @Test
    fun expirationReleasesPendingAuthentication() = runBlocking {
        val result = PasskeyAuthManager.awaitBrowserCallback("https://mp.example/auth", 0) {}
        assertEquals("expired", result.exceptionOrNull()?.message)
        assertFalse(PasskeyAuthManager.handleCallbackUri("moviepilot://passkey/callback#result=late"))
    }

    /** 捕获 Activity Result API 实际收到的启动 Intent，不执行外部浏览器。 */
    private class RecordingLauncher : ActivityResultLauncher<Intent>() {
        var launched: Intent? = null

        /** 记录传给 Android 活动结果系统的 Intent。 */
        override fun launch(input: Intent, options: ActivityOptionsCompat?) { launched = input }

        /** 测试没有注册系统回调，无需额外释放。 */
        override fun unregister() = Unit

        /** 与 Compose 启动器使用相同的系统 Activity Result 契约。 */
        override val contract: ActivityResultContract<Intent, *> = ActivityResultContracts.StartActivityForResult()
    }
}
