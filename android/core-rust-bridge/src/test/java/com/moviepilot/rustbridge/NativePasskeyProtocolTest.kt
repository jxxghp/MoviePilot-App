package com.moviepilot.rustbridge

import java.security.MessageDigest
import java.util.Base64
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/** 真实原生协议解析的隔离回归，不启动系统 UI 或依赖登录账号。 */
class NativePasskeyProtocolTest {
    private val instance = "https://instance.example/moviepilot"

    /** 生成固定 RP 的 MPN1 合成挑战，覆盖反代子路径绑定。 */
    private fun fixture(address: String = instance, registration: Boolean = false, emptyAllowed: Boolean = false, rp: String = "movie-pilot.org"): String {
        val challenge = "MPN1\u0000".toByteArray() + MessageDigest.getInstance("SHA-256").digest(address.toByteArray()) + ByteArray(32) { 7 }
        val options = buildJsonObject {
            put("challenge", encode(challenge)); put("rpId", rp); put("userVerification", "required")
            put("rp", buildJsonObject { put("id", rp); put("name", "MoviePilot") })
            put("user", buildJsonObject { put("id", encode(ByteArray(32) { 1 })); put("name", "member") })
            put("authenticatorSelection", buildJsonObject { put("userVerification", "required") })
            if (!registration) put("allowCredentials", buildJsonArray {
                if (!emptyAllowed) add(buildJsonObject { put("type", "public-key"); put("id", encode("local".toByteArray())) })
            })
        }
        return buildJsonObject {
            put("success", true); put("data", buildJsonObject { put("options", options); put("transaction_token", encode(ByteArray(32) { 9 })) })
        }.toString()
    }

    /** 编码一次性合成字段，保持与服务端完全一致的 Base64URL 格式。 */
    private fun encode(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

    /** 同一实例的有效挑战保留事务与系统选项。 */
    @Test fun acceptsCurrentInstance() {
        val result = NativePasskeyProtocol.parse(fixture(), instance)
        assertEquals(encode(ByteArray(32) { 9 }), result.transactionToken)
    }

    /** 相同 RP 下另一实例、路径或协议的合法挑战不能被中继。 */
    @Test fun rejectsOtherInstanceAndRP() {
        listOf("https://evil.example", "https://instance.example/other", "http://instance.example/moviepilot").forEach {
            assertThrows(IllegalArgumentException::class.java) { NativePasskeyProtocol.parse(fixture(address = it), instance) }
        }
        assertThrows(IllegalArgumentException::class.java) { NativePasskeyProtocol.parse(fixture(rp = "other.example"), instance) }
    }

    /** 空允许列表不能扩大成同 RP 的任意可发现凭据查询。 */
    @Test fun rejectsEmptyAllowedCredentials() {
        assertThrows(IllegalArgumentException::class.java) { NativePasskeyProtocol.parse(fixture(emptyAllowed = true), instance) }
    }

    /** 注册和登录是不同用途，不能互换公开选项。 */
    @Test fun registrationHasDistinctRequirements() {
        NativePasskeyProtocol.parse(fixture(registration = true), instance, registration = true)
        assertThrows(IllegalArgumentException::class.java) { NativePasskeyProtocol.parse(fixture(registration = true), instance) }
    }
    /** 缺少系统提供方和缺少账号密钥分别给出操作指引，不显示外部异常原文。 */
    @org.junit.Test
    fun systemProviderFailuresHaveActionableMessages() {
        org.junit.Assert.assertTrue(NativePasskeyAuthenticator.systemFailureMessage(
            androidx.credentials.exceptions.NoCredentialException()
        ).contains("密码登录"))
        org.junit.Assert.assertTrue(NativePasskeyAuthenticator.systemFailureMessage(
            androidx.credentials.exceptions.GetCredentialProviderConfigurationException()
        ).contains("密码管理器"))
        org.junit.Assert.assertFalse(NativePasskeyAuthenticator.systemFailureMessage(
            Exception("private response must not escape")
        ).contains("private response"))
    }
}
