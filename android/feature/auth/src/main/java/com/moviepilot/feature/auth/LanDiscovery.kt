package com.moviepilot.feature.auth

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import java.net.Inet4Address
import kotlinx.coroutines.flow.MutableStateFlow

/** 连接页的 DNS-SD 浏览器。串行解析以兼容旧版 NSD，同名服务消失后丢弃其迟到响应。 */
@Suppress("DEPRECATION")
internal class LanDiscovery(context: Context) : NsdManager.DiscoveryListener {
    private val manager = context.applicationContext.getSystemService(NsdManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val pending = ArrayDeque<NsdServiceInfo>()
    private val found = mutableMapOf<String, NsdServiceInfo>()
    private var resolving = false
    private var active = false
    val servers = MutableStateFlow<Map<String, String>>(emptyMap())

    /** 没有系统服务或权限时保留手动输入。 */
    fun start() {
        active = true
        runCatching { manager?.discoverServices("_moviepilot._tcp.", NsdManager.PROTOCOL_DNS_SD, this) }
    }

    /** 离开连接页时清空实例列表并释放发现监听。 */
    fun stop() {
        if (!active) return
        active = false
        runCatching { manager?.stopServiceDiscovery(this) }
        pending.clear()
        found.clear()
        servers.value = emptyMap()
    }

    /** 依次解析多个实例，只展示后端发布的局域网 IPv4 和实际端口。 */
    private fun resolveNext() {
        if (!active || resolving) return
        val next = pending.removeFirstOrNull() ?: return
        resolving = true
        val callback = object : NsdManager.ResolveListener {
            /** 失败不影响其余服务。 */
            override fun onResolveFailed(info: NsdServiceInfo?, code: Int) = finish(null)
            /** 所有发现状态都在主线程更新。 */
            override fun onServiceResolved(info: NsdServiceInfo) = finish(info)
            /** 已撤销或替换的服务不再写回。 */
            private fun finish(info: NsdServiceInfo?) {
                main.post {
                    val host = info?.host as? Inet4Address
                    if (active && found[next.serviceName] === next && info != null && host != null &&
                        (host.isSiteLocalAddress || host.isLinkLocalAddress) && info.port in 1..65535
                    ) {
                        servers.value += next.serviceName to "http://${host.hostAddress}:${info.port}"
                    }
                    resolving = false
                    resolveNext()
                }
            }
        }
        runCatching { manager?.resolveService(next, callback) }.onFailure { callback.onResolveFailed(next, 0) }
    }

    /** 去重后排入解析队列。 */
    override fun onServiceFound(info: NsdServiceInfo) {
        main.post {
            if (active) {
                found[info.serviceName] = info
                pending.addLast(info)
                resolveNext()
            }
        }
    }

    /** 设备离线时移除候选。 */
    override fun onServiceLost(info: NsdServiceInfo) {
        main.post {
            found.remove(info.serviceName)
            servers.value -= info.serviceName
        }
    }

    /** 发现失败后释放本次监听。 */
    override fun onStartDiscoveryFailed(type: String?, code: Int) { main.post { stop() } }
    /** 列表只展示成功解析的服务。 */
    override fun onDiscoveryStarted(type: String?) = Unit
    /** 页面退出时已主动释放本地状态。 */
    override fun onDiscoveryStopped(type: String?) = Unit
    /** 系统已清理监听时无需重试。 */
    override fun onStopDiscoveryFailed(type: String?, code: Int) = Unit
}
