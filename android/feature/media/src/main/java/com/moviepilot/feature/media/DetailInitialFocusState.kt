package com.moviepilot.feature.media

/** 详情页首次焦点策略：用户已操作或离开页面后，异步结果不得重新抢焦点。 */
internal data class DetailInitialFocusState(
    val pending: Boolean = true,
    val entered: Boolean = false,
) {
    /** 初次获得页面焦点不算用户操作；获得过焦点后离开则取消自动选择。 */
    fun onPageFocus(hasFocus: Boolean): DetailInitialFocusState = copy(
        entered = entered || hasFocus,
        pending = pending && (!entered || hasFocus),
    )

    /** 用户导航、确认或操作区已获得焦点后，不再执行首次自动选择。 */
    fun finish(): DetailInitialFocusState = copy(pending = false)

    /** 必须同时满足前台、无覆盖层、数据就绪和页面仍持有焦点。 */
    fun shouldFocus(active: Boolean, blocked: Boolean, ready: Boolean, hasFocus: Boolean): Boolean =
        pending && active && !blocked && ready && hasFocus
}
