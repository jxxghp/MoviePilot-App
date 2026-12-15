package com.moviepilot.rustbridge

import okhttp3.Cookie
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** 单次原生请求的不可变凭据归属；旧认证撤销后不能读取、导出或续签新代次 Cookie。 */
class NativeCookieRequest internal constructor(
    private val session: NativeCookieSession?,
    val serverUrl: String?,
    val token: String?,
    internal val cloudflareToken: String?,
    internal val language: String? = null,
) {
    /** 在实际网络跳转时复核原代次与完整实例路径，不能以同名账号或相同 Token 重新绑定。 */
    fun permits(url: String): Boolean = serverUrl != null && RustCoreBridge.containsUrl(serverUrl, url) &&
        url.toHttpUrlOrNull()?.let { session?.permits(it) } == true

    /** 独立图片传输也保留调用方实例子路径，不能把已知 /a 实例放宽至整个源。 */
    internal fun restrictedTo(serverUrl: String?): NativeCookieRequest {
        val normalized = serverUrl?.let { RustCoreBridge.normalizeAddress(it).getOrNull() } ?: return this
        if (!permits(normalized)) return NONE
        return NativeCookieRequest(session, normalized, token, cloudflareToken, language)
    }

    /** 资源端点沿用原 Cookie 归属，仅去掉网络层自动补回的主令牌。 */
    internal fun withoutBearer(): NativeCookieRequest =
        NativeCookieRequest(session, serverUrl, null, cloudflareToken, language)

    /** 仅补充原请求的网关令牌与界面语言，保留原 Cookie 代次。 */
    internal fun withRequestMetadata(cloudflareToken: String?, language: String): NativeCookieRequest =
        NativeCookieRequest(session, serverUrl, token, cloudflareToken?.trim()?.takeIf(String::isNotEmpty), language)

    /** 读取仍属于本次代次且匹配目标 URL 的资源 Cookie。 */
    internal fun cookies(url: HttpUrl): List<Cookie> =
        if (permits(url.toString())) session?.load(url).orEmpty() else emptyList()

    /** 容器导出允许实例子树内的合法资源路径，不把根地址未匹配误认为没有 API Cookie。 */
    internal fun exportCookies(url: HttpUrl): List<Cookie> =
        if (permits(url.toString())) session?.export(url, serverUrl!!).orEmpty() else emptyList()

    /** 头部与正文尾部 Cookie 均写回原代次；撤销后的回执直接丢弃。 */
    internal fun save(url: HttpUrl, cookies: List<Cookie>) {
        if (permits(url.toString())) session?.save(url, cookies)
    }

    /** 仅同一完整实例的专用候选认证事务可移交 Cookie，普通旧登录快照不能充当候选。 */
    internal fun isLoginCandidateFor(serverUrl: String): Boolean = session?.loginCandidate == true &&
        this.serverUrl == serverUrl && permits(serverUrl)

    /** 认证取消、失败或成功移交均退役候选对象，迟到头部和 trailers 不得再次写入。 */
    internal fun revoke() {
        session?.revoke()
    }

    /** 显式公开请求持有此哨兵，禁止后续拦截器按当前登录补回凭据。 */
    companion object {
        val NONE = NativeCookieRequest(null, null, null, null)
    }
}

/** 单一认证代次的短效资源 Cookie；锁只保护本对象，不回调仓库认证锁。 */
internal class NativeCookieSession(
    val serverUrl: String,
    val token: String?,
    val loginCandidate: Boolean = false,
) {
    private val lock = Any()
    private var revoked = false
    private val cookies = mutableListOf<Cookie>()

    /** 完整实例源和部署子路径共同决定 Cookie 资格，包含 HTTP Cookie 自身不区分的端口。 */
    private fun contains(url: HttpUrl): Boolean = RustCoreBridge.containsUrl(serverUrl, url.toString())

    /** 网络发送与导出前只确认本代次仍有效，不读取任何全局新会话。 */
    fun permits(url: HttpUrl): Boolean = synchronized(lock) { !revoked && contains(url) }

    /** 删除过期项后保留 Cookie 域、路径与 Secure 的标准匹配语义。 */
    fun load(url: HttpUrl): List<Cookie> = synchronized(lock) {
        if (revoked || !contains(url)) return@synchronized emptyList()
        cookies.removeAll { it.expiresAt <= System.currentTimeMillis() }
        cookies.filter { it.matches(url) }.sortedByDescending { it.path.length }
    }

    /** 仅导出路径与本实例子树相交且域、安全属性仍可用的 Cookie，保留 API 专用路径。 */
    fun export(url: HttpUrl, scopeRoot: String): List<Cookie> = synchronized(lock) {
        if (revoked || !contains(url)) return@synchronized emptyList()
        cookies.removeAll { it.expiresAt <= System.currentTimeMillis() }
        val base = scopeRoot.toHttpUrlOrNull()?.encodedPath?.trimEnd('/').orEmpty()
        cookies.filter { cookie ->
            val path = cookie.path
            val intersects = base.isEmpty() || path == "/" || path == base ||
                path.startsWith("$base/") || base.startsWith(path.trimEnd('/') + "/")
            intersects && cookie.matches(url.newBuilder().encodedPath(if (path.length > base.length) path else base.ifEmpty { "/" }).build())
        }
    }

    /** 同名同域同路径回执覆盖原值；过期删除指令只能作用于当前有效代次。 */
    fun save(url: HttpUrl, incoming: List<Cookie>) = synchronized(lock) {
        if (revoked || !contains(url)) return@synchronized
        for (cookie in incoming) {
            cookies.removeAll { it.name == cookie.name && it.domain == cookie.domain && it.path == cookie.path }
            if (cookie.expiresAt > System.currentTimeMillis()) cookies.add(cookie)
        }
    }

    /** 撤销同时释放旧 Cookie；在途响应即使随后读完头部或 trailers 也不能恢复它们。 */
    fun revoke() = synchronized(lock) {
        revoked = true
        cookies.clear()
    }
}

/** 管理仓库认证代次，独立传输实例则按精确源保留兼容的回环 HTTP 行为。 */
internal class NativeCookieSessions {
    private val lock = Any()
    private var managed = false
    private var active: NativeCookieSession? = null
    private val standalone = mutableMapOf<String, NativeCookieSession>()

    /** 候选认证空起步并拥有独立生命周期，不读取原活动账号 Cookie 或被新 active 误撤销。 */
    fun beginLogin(serverUrl: String): NativeCookieRequest {
        val normalized = RustCoreBridge.normalizeAddress(serverUrl).getOrNull() ?: return NativeCookieRequest.NONE
        return NativeCookieRequest(NativeCookieSession(normalized, null, loginCandidate = true), normalized, null, null)
    }

    /** 只在成功激活的同实例、同 Token 新代次接收本认证事务的最终合法 Cookie，随后退役候选。 */
    fun promoteLogin(original: NativeCookieRequest, serverUrl: String, token: String) = synchronized(lock) {
        val originalBase = original.serverUrl ?: return@synchronized
        if (!original.isLoginCandidateFor(originalBase)) return@synchronized
        try {
            val normalized = RustCoreBridge.normalizeAddress(serverUrl).getOrNull() ?: return@synchronized
            val parsed = normalized.toHttpUrlOrNull() ?: return@synchronized
            val destination = active?.takeIf { managed && it.serverUrl == normalized && it.token == token && it.permits(parsed) }
                ?: return@synchronized
            if (!original.isLoginCandidateFor(normalized)) return@synchronized
            destination.save(parsed, original.exportCookies(parsed))
        } finally {
            original.revoke()
        }
    }

    /** 仓库每次认证状态切换都撤销旧对象，再创建完整实例绑定的新代次。 */
    fun replace(serverUrl: String?, token: String?) = synchronized(lock) {
        active?.revoke()
        standalone.values.forEach { it.revoke() }
        standalone.clear()
        managed = true
        val normalized = serverUrl?.let { RustCoreBridge.normalizeAddress(it).getOrNull() }
        active = normalized?.let { NativeCookieSession(it, token?.takeIf(String::isNotBlank)) }
    }

    /** 清空也是代次撤销，旧请求不能在清空后重新放入 Cookie。 */
    fun clear() = synchronized(lock) {
        val previous = active
        previous?.revoke()
        active = previous?.let { NativeCookieSession(it.serverUrl, it.token) }
        standalone.values.forEach { it.revoke() }
        standalone.clear()
    }

    /** 在异步调度前捕获；未登录探测允许空 Token，已认证请求必须匹配当前 Token 和实例。 */
    fun capture(url: String, token: String?): NativeCookieRequest = synchronized(lock) {
        val parsed = url.toHttpUrlOrNull() ?: return@synchronized NativeCookieRequest.NONE
        val normalizedToken = token?.takeIf(String::isNotBlank)
        val session = if (managed) {
            active?.takeIf { it.permits(parsed) && (normalizedToken == null || it.token == normalizedToken) }
        } else {
            val origin = parsed.newBuilder().encodedPath("/").query(null).fragment(null).build().toString().trimEnd('/')
            standalone.getOrPut(origin) { NativeCookieSession(origin, null) }
        } ?: return@synchronized NativeCookieRequest.NONE
        NativeCookieRequest(session, session.serverUrl, normalizedToken, null)
    }
}
