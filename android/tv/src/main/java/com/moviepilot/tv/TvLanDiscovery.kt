package com.moviepilot.tv

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class TvDiscoveredServer(
    val name: String,
    val url: String,
    val detail: String,
)

/** Android TV 局域网 mDNS / NSD 自动发现 MoviePilot 服务实例（`_moviepilot._tcp.`）。 */
class TvLanDiscovery(context: Context) {
    private val nsdManager = runCatching {
        context.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
    }.getOrNull()

    private val _servers = MutableStateFlow<List<TvDiscoveredServer>>(emptyList())
    val servers: StateFlow<List<TvDiscoveredServer>> = _servers.asStateFlow()

    private var listener: NsdManager.DiscoveryListener? = null

    fun start() {
        stop()
        val mgr = nsdManager ?: return
        val dl = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String?) {}
            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                @Suppress("DEPRECATION")
                runCatching {
                    mgr.resolveService(serviceInfo, object : NsdManager.ResolveListener {
                        override fun onResolveFailed(info: NsdServiceInfo?, errorCode: Int) {}
                        override fun onServiceResolved(resolved: NsdServiceInfo) {
                            @Suppress("DEPRECATION")
                            val host = resolved.host?.hostAddress ?: return
                            val port = resolved.port.takeIf { it > 0 } ?: 3000
                            val url = "http://$host:$port"
                            val entry = TvDiscoveredServer(
                                name = resolved.serviceName.ifBlank { "MoviePilot" },
                                url = url,
                                detail = "$host:$port · 局域网发现",
                            )
                            val list = _servers.value.filterNot { it.url == url } + entry
                            _servers.value = list
                        }
                    })
                }
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {}
            override fun onDiscoveryStopped(serviceType: String?) {}
            override fun onStartDiscoveryFailed(serviceType: String?, errorCode: Int) {
                runCatching { mgr.stopServiceDiscovery(this) }
            }

            override fun onStopDiscoveryFailed(serviceType: String?, errorCode: Int) {
                runCatching { mgr.stopServiceDiscovery(this) }
            }
        }
        listener = dl
        runCatching { mgr.discoverServices("_moviepilot._tcp.", NsdManager.PROTOCOL_DNS_SD, dl) }
    }

    fun stop() {
        val dl = listener ?: return
        listener = null
        runCatching { nsdManager?.stopServiceDiscovery(dl) }
    }
}
