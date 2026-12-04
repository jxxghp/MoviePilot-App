package com.moviepilot.rustbridge

import java.security.MessageDigest
import java.util.Base64
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonPrimitive

/** 经固定 RP 和当前实例地址绑定校验的一次性选项，不能跨登录或注册用途复用。 */
data class NativePasskeyRequest(val optionsJson: String, val transactionToken: String)

/** 调起 Credential Manager 前的协议校验，拒绝跨实例中继和空允许列表。 */
object NativePasskeyProtocol {
    /** 解析标准 start 包装，并验证 MPN1 挑战内嵌的完整实例入口摘要。 */
    fun parse(body: String, serverUrl: String, registration: Boolean = false): NativePasskeyRequest {
        require(body.length <= 262_144)
        val root = Json.parseToJsonElement(body) as? JsonObject ?: error("invalid")
        require(root["success"]?.jsonPrimitive?.booleanOrNull == true)
        val data = root["data"] as? JsonObject ?: error("invalid")
        val token = data["transaction_token"]?.jsonPrimitive?.content ?: error("invalid")
        require(token.length in 32..256)
        decode(token)
        val options = data["options"] as? JsonObject ?: error("invalid")
        val rpId = if (registration) (options["rp"] as? JsonObject)?.get("id")?.jsonPrimitive?.content
            else options["rpId"]?.jsonPrimitive?.content
        require(rpId == "movie-pilot.org")
        val challenge = decode(options["challenge"]?.jsonPrimitive?.content ?: error("invalid"))
        val instance = serverUrl.trimEnd('/')
        val prefix = "MPN1\u0000".toByteArray() + MessageDigest.getInstance("SHA-256").digest(instance.toByteArray(Charsets.UTF_8))
        require(challenge.size == 69 && MessageDigest.isEqual(challenge.copyOfRange(0, 37), prefix))
        credentials(options, if (registration) "excludeCredentials" else "allowCredentials", !registration)
        if (registration) {
            val user = options["user"] as? JsonObject ?: error("invalid")
            require(decode(user["id"]?.jsonPrimitive?.content ?: error("invalid")).size == 32)
            require((user["name"]?.jsonPrimitive?.content?.length ?: 0) in 1..512)
            val selection = options["authenticatorSelection"] as? JsonObject ?: error("invalid")
            require(selection["userVerification"]?.jsonPrimitive?.content == "required")
        } else {
            require(options["userVerification"]?.jsonPrimitive?.content == "required")
        }
        return NativePasskeyRequest(options.toString(), token)
    }

    /** 只接受规范 Base64URL 编码，避免容错解码扩大系统认证器的输入范围。 */
    private fun decode(value: String): ByteArray {
        require(value.length in 1..4096 && value.all { it in 'A'..'Z' || it in 'a'..'z' || it in '0'..'9' || it == '_' || it == '-' })
        val bytes = Base64.getUrlDecoder().decode(value)
        require(Base64.getUrlEncoder().withoutPadding().encodeToString(bytes) == value)
        return bytes
    }

    /** 登录必须有当前实例凭据允许列表，系统不能任意选择同 RP 下其它实例的密钥。 */
    private fun credentials(options: JsonObject, field: String, required: Boolean) {
        val value = options[field]
        if (value == null) { require(!required); return }
        val entries = value as? JsonArray ?: error("invalid")
        require(entries.size <= 1024 && (!required || entries.isNotEmpty()))
        entries.forEach {
            val item = it as? JsonObject ?: error("invalid")
            require(item["type"]?.jsonPrimitive?.content == "public-key")
            decode(item["id"]?.jsonPrimitive?.content ?: error("invalid"))
        }
    }
}
