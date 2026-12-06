package com.moviepilot.feature.settings

/** 插件中心一次读取的本地票据；权威已安装列表另由仓库票据保护。 */
internal data class PluginCenterReadTicket(val sequence: Long, val readsInstalled: Boolean, val readsMarket: Boolean)

/** 仅最新市场请求可以投影到界面，任意请求结束都不能提前结束其他在途请求的刷新反馈。 */
internal data class PluginCenterReadState(
    val sequence: Long = 0L,
    val latestMarketSequence: Long = 0L,
    val active: Set<PluginCenterReadTicket> = emptySet(),
) {
    /** 为单页或双页刷新登记票据。 */
    fun begin(installed: Boolean, market: Boolean): Pair<PluginCenterReadState, PluginCenterReadTicket> {
        val ticket = PluginCenterReadTicket(sequence + 1L, installed, market)
        return copy(
            sequence = ticket.sequence,
            latestMarketSequence = if (market) ticket.sequence else latestMarketSequence,
            active = active + ticket,
        ) to ticket
    }

    /** 旧请求的市场结果不能覆盖较新市场快照；失败也不能回放旧的已安装投影。 */
    fun acceptsMarket(ticket: PluginCenterReadTicket): Boolean =
        ticket.readsMarket && ticket.sequence == latestMarketSequence && ticket in active

    /** finally 释放自己的刷新反馈，不触碰其他请求。 */
    fun finish(ticket: PluginCenterReadTicket): PluginCenterReadState = copy(active = active - ticket)

    val isRefreshing: Boolean get() = active.isNotEmpty()
    val isLoadingInstalled: Boolean get() = active.any { it.readsInstalled }
    val isLoadingMarket: Boolean get() = active.any { it.readsMarket }
}
