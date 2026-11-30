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

/** 已登录账号的通行密钥管理；所有系统交互前后均核对原会话对象。 */
object NativePasskeyManagement {
    /** 老后端与未配置平台保持可登录，只禁用原生注册。 */
    suspend fun available(repository: MoviePilotRepository): Boolean = try {
        val auth = current(repository)
        val response = repository.authedRequest(
            listOf("mfa", "passkey", "native", "status"), query = listOf("platform" to "android"), expectedSession = auth,
        ).getOrThrow()
        verify(repository, auth)
        val root = Json.parseToJsonElement(response.body) as JsonObject
        val data = root["data"] as? JsonObject
        response.status == 200 && root["success"]?.jsonPrimitive?.booleanOrNull == true &&
            data?.get("available")?.jsonPrimitive?.booleanOrNull == true
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        false
    }

    /** 展示当前实例当前用户的全部密钥，旧网页凭据可以独立删除。 */
    suspend fun list(repository: MoviePilotRepository): List<NativePasskeyInfo> {
        val auth = current(repository)
        val response = repository.authedRequest(listOf("mfa", "passkey", "list"), expectedSession = auth).getOrThrow()
        verify(repository, auth)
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
    suspend fun register(repository: MoviePilotRepository, name: String, authenticate: suspend (String) -> String) {
        val auth = current(repository)
        val body = buildJsonObject {
            put("platform", "android"); put("instance_url", auth.serverUrl); put("name", name.trim().take(100))
        }.toString()
        val start = repository.authedRequest(
            listOf("mfa", "passkey", "native", "register", "start"), "POST", body = body, expectedSession = auth,
        ).getOrThrow()
        verify(repository, auth)
        check(start.status == 200)
        val request = NativePasskeyProtocol.parse(start.body, auth.serverUrl, registration = true)
        val credential = authenticate(request.optionsJson)
        verify(repository, auth)
        require(credential.length <= 65536)
        val finishBody = buildJsonObject {
            put("credential", Json.parseToJsonElement(credential) as JsonObject)
            put("transaction_token", request.transactionToken)
        }.toString()
        val finish = repository.authedRequest(
            listOf("mfa", "passkey", "native", "register", "finish"), "POST", body = finishBody, expectedSession = auth,
        ).getOrThrow()
        verify(repository, auth)
        checked(finish)
    }

    /** 删除沿用服务端密码确认与用户归属检查，不放宽旧安全规则。 */
    suspend fun delete(repository: MoviePilotRepository, id: Int, password: String) {
        val auth = current(repository)
        val body = buildJsonObject { put("passkey_id", id); put("password", password) }.toString()
        val response = repository.authedRequest(
            listOf("mfa", "passkey", "delete"), "POST", body = body, expectedSession = auth,
        ).getOrThrow()
        verify(repository, auth)
        checked(response)
    }

    /** 不缓存账号句柄，当前每次操作都重新确认已登录。 */
    private fun current(repository: MoviePilotRepository): SessionState.Authenticated =
        repository.session.value as? SessionState.Authenticated ?: error("session_invalid")

    /** 同实例重新登录也属于新会话，旧系统 UI 结果不得写入。 */
    private suspend fun verify(repository: MoviePilotRepository, auth: SessionState.Authenticated) {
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
