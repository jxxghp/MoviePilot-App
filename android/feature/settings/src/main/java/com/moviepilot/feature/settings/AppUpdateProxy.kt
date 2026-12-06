package com.moviepilot.feature.settings

import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URI
import java.util.Locale

/** 仅供客户端更新使用的代理配置；空字符串表示保留系统代理选择器及 VPN 路由。 */
internal object AppUpdateProxy {
    /** 校验并规范化无认证 HTTP / SOCKS5 代理，错误信息不会回显原始输入或凭据。 */
    fun normalize(raw: String): String {
        val value = raw.trim()
        if (value.isEmpty()) return ""
        val uri = try {
            URI(value)
        } catch (_: Exception) {
            throw IllegalArgumentException("代理地址格式无效，请使用 http://host:port 或 socks5://host:port")
        }
        require(uri.rawUserInfo == null && '@' !in (uri.rawAuthority ?: "")) {
            "更新代理不支持用户名或密码，请移除认证信息"
        }
        val scheme = uri.scheme?.lowercase(Locale.ROOT)
        require(scheme == "http" || scheme == "socks5") { "更新代理仅支持 HTTP 或 SOCKS5" }
        require(!uri.host.isNullOrBlank() && uri.port in 1..65535) { "代理地址必须包含有效主机和端口（1–65535）" }
        require((uri.rawPath.isNullOrEmpty() || uri.rawPath == "/") && uri.rawQuery == null && uri.rawFragment == null) {
            "代理地址不能包含路径、查询参数或片段"
        }
        return URI(scheme, null, uri.host.lowercase(Locale.ROOT), uri.port, null, null, null).toASCIIString()
    }

    /** 返回独立更新客户端使用的代理；null 保留 OkHttp 的系统 ProxySelector，而非强制直连。 */
    fun toProxy(normalized: String): Proxy? {
        if (normalized.isEmpty()) return null
        val uri = URI(normalized)
        val host = uri.host.removePrefix("[").removeSuffix("]")
        // 只在本机解析代理服务器端点；SOCKS 的目标域名仍由 OkHttp 保持 unresolved 并远端解析。
        val address = InetSocketAddress(host, uri.port)
        return Proxy(if (uri.scheme == "socks5") Proxy.Type.SOCKS else Proxy.Type.HTTP, address)
    }
}
