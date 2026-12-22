package com.moviepilot.rustbridge

/**
 * 已加载原生插件表单所属的仓库与认证代次，不保存地址、令牌或个人资料。
 * 同一认证会话的头像/权限水合不改变快照；切实例、登出或重新登录必定使其失效。
 */
data class PluginFormSessionSnapshot internal constructor(
    internal val owner: Any,
    internal val generation: Long,
)
