package com.moviepilot.rustbridge

/** 不含地址、账号或凭据的会话资格；同身份重新登录也创建新的认证代次。 */
class AgentConversationSessionSnapshot internal constructor(
    internal val owner: Any,
    internal val generation: Long,
    val scopeId: String,
)
