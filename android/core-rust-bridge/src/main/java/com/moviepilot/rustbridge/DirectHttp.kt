package com.moviepilot.rustbridge

import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import okhttp3.OkHttpClient

/** 业务请求直连，保留系统 VPN 路由。版本更新使用独立客户端，不修改进程的代理选择器。 */
object DirectHttp {
    /** 每个业务客户端独立配置鉴权、连接池和超时，派生客户端继承直连策略。 */
    fun newBuilder(): OkHttpClient.Builder = OkHttpClient.Builder().proxy(Proxy.NO_PROXY)

    /** 媒体探测和存储分段读取也跳过系统代理，避免与实际播放走不同线路。 */
    fun openConnection(url: String): HttpURLConnection =
        URL(url).openConnection(Proxy.NO_PROXY) as HttpURLConnection
}
