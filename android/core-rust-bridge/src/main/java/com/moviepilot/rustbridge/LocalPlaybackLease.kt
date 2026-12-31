package com.moviepilot.rustbridge

/** 控制回执不包含令牌及媒体地址。 */
data class PlaybackReceipt(val state: String, val remainingMs: Long, val reason: String?)

/** 绑定签发清单时的认证快照，不序列化、不出队重放。 */
class LocalPlaybackLease(
    val deadlineMs: Long,
    val reason: String?,
    val exchange: suspend (String?, Long, Long) -> PlaybackReceipt?,
)
