package com.moviepilot.rustbridge

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** 脱敏授权状态，令牌只留在 MoviePilot 服务端。 */
@Serializable
data class GitHubTokenStatus(
    val configured: Boolean,
    val valid: Boolean? = null,
    val login: String? = null,
    @SerialName("needs_reauthorization") val needsReauthorization: Boolean = false,
)

/** MoviePilot 返回的设备授权码与轮询时限。 */
@Serializable
data class GitHubDeviceCode(
    @SerialName("session_id") val sessionId: String,
    @SerialName("verification_uri") val verificationUri: String,
    @SerialName("user_code") val userCode: String,
    @SerialName("expires_in") val expiresIn: Int,
    @SerialName("interval_seconds") val intervalSeconds: Int,
) {
    companion object {
        const val VERIFICATION_PAGE = "https://github.com/login/device"
    }
}

/** 设备授权轮询回执，成功时附带服务端已保存的脱敏状态。 */
@Serializable
data class GitHubDevicePoll(
    val state: GitHubDevicePollState,
    val message: String = "",
    @SerialName("retry_after") val retryAfter: Int? = null,
    val status: GitHubTokenStatus? = null,
)

/** 设备授权六种后端状态。 */
@Serializable
enum class GitHubDevicePollState {
    @SerialName("pending") Pending,
    @SerialName("slow_down") SlowDown,
    @SerialName("authorized") Authorized,
    @SerialName("denied") Denied,
    @SerialName("expired") Expired,
    @SerialName("failed") Failed,
}
