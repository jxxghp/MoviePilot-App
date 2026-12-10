package com.moviepilot.app

/** 当前通知轮询的唯一生命周期所有者；Worker 仍作为低频兜底且共用单飞门控。 */
internal enum class NotificationPollOwner { None, Foreground, KeepAlive }

/** 未认证或通知禁用时不轮询，前台优先；后台仅在用户开启保活后交给服务。 */
internal fun notificationPollOwner(authenticated: Boolean, enabled: Boolean, foreground: Boolean): NotificationPollOwner = when {
    !authenticated || !enabled -> NotificationPollOwner.None
    foreground -> NotificationPollOwner.Foreground
    else -> NotificationPollOwner.KeepAlive
}
