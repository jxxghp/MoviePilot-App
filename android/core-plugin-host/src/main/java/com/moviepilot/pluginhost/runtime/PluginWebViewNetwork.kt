package com.moviepilot.pluginhost.runtime

import android.webkit.WebView
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import java.util.concurrent.CompletableFuture

/** 插件 WebView 共用独立于 OkHttp 的网络栈，首个页面加载前一次性设置进程内 WebView 直连。 */
private val directWebViewReady by lazy {
    val ready = CompletableFuture<Unit>()
    if (WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
        ProxyController.getInstance().setProxyOverride(
            ProxyConfig.Builder().addDirect().build(),
            { it.run() },
        ) { ready.complete(Unit) }
    } else {
        // 旧版 WebView 不支持覆盖代理，保留系统默认行为和原生请求拦截。
        ready.complete(Unit)
    }
    ready
}

/** 等待代理设置生效后在主线程加载页面，避免在异步等待期间已释放的容器上发起请求。 */
internal fun WebView.loadPluginUrl(url: String, isActive: () -> Boolean) {
    directWebViewReady.thenRunAsync({ if (isActive()) loadUrl(url) }, context.mainExecutor)
}
