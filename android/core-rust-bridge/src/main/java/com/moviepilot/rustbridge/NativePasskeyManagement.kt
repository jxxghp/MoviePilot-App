package com.moviepilot.rustbridge

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/** 当前用户的凭据摘要，网页旧记录保留原类别，不包含凭据公钥或系统私钥。 */
data class NativePasskeyInfo(val id: Int, val name: String, val native: Boolean)

/** 原生通行密钥注册不可用时的诊断原因，用于向用户展示明确指引。 */
enum class NativePasskeyUnavailableReason {
    PLATFORM_NOT_CONFIGURED,
    INSTANCE_URL_NOT_CONFIGURED,
    INSTANCE_URL_MISMATCH,
    BACKEND_OUTDATED,
    UNKNOWN,
}

/** 服务端返回的原生通行密钥可用状态与不可用原因。 */
data class NativePasskeyAvailability(
    val available: Boolean,
    val reason: NativePasskeyUnavailableReason? = null,
)

/** 已登录账号的通行密钥管理；所有系统交互前后均核对原会话对象。 */
class NativePasskeyManagement(private val repository: MoviePilotRepository) {
    private val originalSession = repository.session.value as? SessionState.Authenticated

    /** 弹窗从打开到关闭只归属一个会话，不能把旧列表的操作发送给新账号。 */
    val isCurrent: Boolean
        get() = originalSession != null && repository.session.value === originalSession

    /** 入口设置只对打开弹窗时已认证的当前管理员开放。 */
    val canConfigureInstance: Boolean
        get() = isCurrent && originalSession?.identity?.isSuperuser == true

    /** 管理员确认后原子追加当前入口，异步返回后仍核对原会话。 */
    suspend fun confirmInstance() {
        val auth = current()
        check(canConfigureInstance)
        val body = buildJsonObject {
            put("platform", "android"); put("instance_url", auth.serverUrl)
        }.toString()
        val response = repository.authedRequest(
            listOf("mfa", "passkey", "native", "instance"), "POST", body = body, expectedSession = auth,
        ).getOrThrow()
        verify(auth)
        checked(response)
    }

    /** 查询当前实例和连接地址是否具备原生注册条件，并返回不可用原因。 */
    suspend fun availability(): NativePasskeyAvailability = try {
        val auth = current()
        val response = repository.authedRequest(
            listOf("mfa", "passkey", "native", "status"),
            query = listOf("platform" to "android", "instance_url" to auth.serverUrl),
            expectedSession = auth,
        ).getOrThrow()
        verify(auth)
        when {
            response.status == 404 -> NativePasskeyAvailability(false, NativePasskeyUnavailableReason.BACKEND_OUTDATED)
            response.status == 200 -> {
                val root = Json.parseToJsonElement(response.body) as JsonObject
                val data = root["data"] as? JsonObject
                if (root["success"]?.jsonPrimitive?.booleanOrNull == true &&
                    data?.get("available")?.jsonPrimitive?.booleanOrNull == true
                ) {
                    NativePasskeyAvailability(true, null)
                } else {
                    val reason = when (data?.get("reason")?.jsonPrimitive?.contentOrNull) {
                        "platform_not_configured" -> NativePasskeyUnavailableReason.PLATFORM_NOT_CONFIGURED
                        "instance_url_not_configured" -> NativePasskeyUnavailableReason.INSTANCE_URL_NOT_CONFIGURED
                        "instance_url_mismatch" -> NativePasskeyUnavailableReason.INSTANCE_URL_MISMATCH
                        else -> NativePasskeyUnavailableReason.UNKNOWN
                    }
                    NativePasskeyAvailability(false, reason)
                }
            }
            else -> NativePasskeyAvailability(false, NativePasskeyUnavailableReason.UNKNOWN)
        }
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        NativePasskeyAvailability(false, NativePasskeyUnavailableReason.UNKNOWN)
    }

    /** 老后端与未配置平台保持可登录，只禁用原生注册。 */
    suspend fun available(): Boolean = availability().available

    /** 展示当前实例当前用户的全部密钥，旧网页凭据可以独立删除。 */
    suspend fun list(): List<NativePasskeyInfo> {
        val auth = current()
        val response = repository.authedRequest(listOf("mfa", "passkey", "list"), expectedSession = auth).getOrThrow()
        verify(auth)
        val root = checked(response)
        val entries = root["data"] as? JsonArray ?: error("invalid")
        return entries.map {
            val item = it as JsonObject
            NativePasskeyInfo(
                item["id"]?.jsonPrimitive?.intOrNull ?: error("invalid"),
                item["name"]?.jsonPrimitive?.contentOrNull ?: "通行密钥",
                item["client"]?.jsonPrimitive?.content == "native",
            )
        }
    }

    /** 先验证实例绑定再注册，取消或切换账号后绝不向新会话提交旧结果。 */
    suspend fun register(name: String, authenticate: suspend (String) -> String) {
        val auth = current()
        val body = buildJsonObject {
            put("platform", "android"); put("instance_url", auth.serverUrl); put("name", name.trim().take(100))
        }.toString()
        val start = repository.authedRequest(
            listOf("mfa", "passkey", "native", "register", "start"), "POST", body = body, expectedSession = auth,
        ).getOrThrow()
        verify(auth)
        check(start.status == 200)
        val request = NativePasskeyProtocol.parse(start.body, auth.serverUrl, registration = true)
        val credential = authenticate(request.optionsJson)
        verify(auth)
        require(credential.length <= 65536)
        val finishBody = buildJsonObject {
            put("credential", Json.parseToJsonElement(credential) as JsonObject)
            put("transaction_token", request.transactionToken)
        }.toString()
        val finish = repository.authedRequest(
            listOf("mfa", "passkey", "native", "register", "finish"), "POST", body = finishBody, expectedSession = auth,
        ).getOrThrow()
        verify(auth)
        checked(finish)
    }

    /** 删除沿用服务端密码确认与用户归属检查，不放宽旧安全规则。 */
    suspend fun delete(id: Int, password: String) {
        val auth = current()
        val body = buildJsonObject { put("passkey_id", id); put("password", password) }.toString()
        val response = repository.authedRequest(
            listOf("mfa", "passkey", "delete"), "POST", body = body, expectedSession = auth,
        ).getOrThrow()
        verify(auth)
        checked(response)
    }

    /** 每次操作均验证弹窗最初会话，不从新登录状态重新选择账号。 */
    private fun current(): SessionState.Authenticated {
        check(isCurrent) { "session_changed" }
        return originalSession ?: error("session_invalid")
    }

    /** 同实例重新登录也属于新会话，旧系统 UI 结果不得写入。 */
    private suspend fun verify(auth: SessionState.Authenticated) {
        currentCoroutineContext().ensureActive()
        check(repository.session.value === auth) { "session_changed" }
    }

    /** 严格检查响应包装，防止 HTTP 200 的业务失败被显示为注册或删除成功。 */
    private fun checked(response: NativeHttpResponse): JsonObject {
        check(response.status == 200)
        val root = Json.parseToJsonElement(response.body) as JsonObject
        check(root["success"]?.jsonPrimitive?.booleanOrNull == true)
        return root
    }
}
