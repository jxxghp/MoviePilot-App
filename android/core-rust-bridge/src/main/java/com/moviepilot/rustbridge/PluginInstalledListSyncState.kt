package com.moviepilot.rustbridge

/** 已安装插件列表的一次强制读取票据。 */
data class PluginInstalledListReadTicket internal constructor(
    internal val session: PluginFormSessionSnapshot,
    val revision: Long,
    val requestSequence: Long,
)

/**
 * 已安装插件列表按认证代次隔离的同步水位。
 *
 * 写操作推进 revision；列表响应只有同时匹配会话、当前 revision 和最新 requestSequence 才能提交。
 * 网络读取失败不会推进 syncedRevision，因此仍可由下一次进入或显式刷新重试。
 */
data class PluginInstalledListSyncState internal constructor(
    val session: PluginFormSessionSnapshot,
    val revision: Long = 0L,
    val syncedRevision: Long = 0L,
    val requestSequence: Long = 0L,
    /** 最近一次接纳的权威列表；待同步或读取失败时保留，不由 UI 投影回写。 */
    val snapshot: List<PluginItemDto>? = null,
) {
    /** 成功的插件变更使已安装列表待同步。 */
    fun invalidate(): PluginInstalledListSyncState = copy(revision = revision + 1L)

    /** 开始一次列表读取；新读取会使同 revision 下较早的读取失效。 */
    fun beginRead(): Pair<PluginInstalledListSyncState, PluginInstalledListReadTicket> {
        val next = copy(requestSequence = requestSequence + 1L)
        return next to PluginInstalledListReadTicket(session, revision, next.requestSequence)
    }

    /** 只接受当前认证代次、失效水位及最新读取的响应。 */
    fun accepts(ticket: PluginInstalledListReadTicket): Boolean =
        ticket.session == session && ticket.revision == revision && ticket.requestSequence == requestSequence

    /** 接纳最新的成功读取，清除本次及此前的待同步状态。 */
    fun complete(
        ticket: PluginInstalledListReadTicket,
        snapshot: List<PluginItemDto>,
    ): PluginInstalledListSyncState =
        if (accepts(ticket)) copy(syncedRevision = revision, snapshot = snapshot) else this

    val isPending: Boolean get() = syncedRevision < revision
}
