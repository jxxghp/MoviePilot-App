package com.moviepilot.feature.auth

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.browser.auth.AuthTabIntent
import androidx.browser.customtabs.CustomTabsClient
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import com.moviepilot.rustbridge.PasskeyAuthManager
import com.moviepilot.rustbridge.PasskeyBrowserUnavailableException

/** 使用系统认证标签页承载 WebAuthn，兼容浏览器的应用内 Custom Tab 回退。 */
@Composable
internal fun rememberPasskeyBrowserLauncher(): (String) -> Unit {
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        handlePasskeyBrowserResult(result.resultCode, result.data?.data)
    }
    return remember(context, launcher) {
        { authorizeUrl: String ->
            val provider = CustomTabsClient.getPackageName(context, null)
                ?: throw PasskeyBrowserUnavailableException()
            buildPasskeyAuthTab(provider).launch(launcher, Uri.parse(authorizeUrl), "moviepilot")
        }
    }
}

/** 指定支持 Custom Tabs 的提供者，保留临时会话及同一任务栈，禁止普通浏览器回退。 */
internal fun buildPasskeyAuthTab(provider: String): AuthTabIntent =
    AuthTabIntent.Builder().setEphemeralBrowsingEnabled(true).build().also {
        it.intent.setPackage(provider)
    }

/** 将认证窗口的结果交给现有一次性事务；来源、状态与挑战仍由共享内核验证。 */
internal fun handlePasskeyBrowserResult(resultCode: Int, callback: Uri?) {
    when (resultCode) {
        AuthTabIntent.RESULT_OK -> {
            if (callback == null) PasskeyAuthManager.failPending()
            else PasskeyAuthManager.handleCallbackUri(callback.toString())
        }
        AuthTabIntent.RESULT_CANCELED -> PasskeyAuthManager.notifyBrowserClosed()
        else -> PasskeyAuthManager.failPending()
    }
}
