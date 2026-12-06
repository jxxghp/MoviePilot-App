package com.moviepilot.app

/** 通知只携带显式的客户端更新动作，不携带或信任任何 Release、APK 或校验文件地址。 */
internal object AppUpdateNotificationRoute {
    const val ACTION_CHECK_UPDATE = "com.moviepilot.app.action.CHECK_APP_UPDATE"

    /** 仅识别本应用约定的更新动作，不复用外部 URL 或业务页面深链。 */
    fun isUpdateRequest(action: String?): Boolean = action == ACTION_CHECK_UPDATE
}
