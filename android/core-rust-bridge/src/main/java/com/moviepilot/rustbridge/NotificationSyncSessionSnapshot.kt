package com.moviepilot.rustbridge

/** 通知同步所属的仓库与认证代次；不保存地址或令牌，资料水合不换代，登出/重登/切服后不可复用。 */
class NotificationSyncSessionSnapshot internal constructor(
    internal val owner: Any,
    internal val generation: Long,
)
