package com.moviepilot.rustbridge

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.net.URI
import java.util.concurrent.TimeUnit

/**
 * Apple TV 局域网免密扫码配对目标解析器。
 * 严格限制目标必须位于私有局域网 IPv4、回环地址或 `.local` 域名且携带一次性配对令牌，
 * 防止公网恶意二维码套取当前会话访问令牌。
 */
data class TVPairingTarget(
    val host: String,
    val port: Int,
    val token: String,
    val pairingCode: String?,
    val submitUrl: String,
) {
    val displayEndpoint: String get() = "$host:$port"

    val displayCode: String?
        get() {
            val raw = pairingCode?.trim().orEmpty()
            if (raw.isEmpty()) return null
            val digits = raw.filter { it.isDigit() }
            return if (digits.length == 6) "${digits.substring(0, 3)} - ${digits.substring(3)}" else raw
        }

    companion object {
        private val TOKEN_REGEX = Regex("^[A-Za-z0-9_-]{16,128}$")
        private val LOCAL_HOST_REGEX = Regex("^[a-z0-9.-]+\\.local$")

        fun parse(raw: String): TVPairingTarget? {
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) return null
            val uri = runCatching { URI(trimmed) }.getOrNull() ?: return null
            if (!uri.scheme.equals("http", ignoreCase = true)) return null
            if (!uri.rawUserInfo.isNullOrEmpty()) return null
            val host = uri.host?.trim()?.lowercase()?.takeIf { it.isNotEmpty() } ?: return null
            if (!isLocalNetworkHost(host)) return null
            val port = uri.port
            if (port !in 1024..65535) return null
            val path = (uri.path ?: "").trim('/')
            if (path != "pair") return null

            val params = parseQuery(uri.rawQuery)
            val token = params["t"]?.trim().orEmpty()
            if (!TOKEN_REGEX.matches(token)) return null
            val code = params["code"]?.trim()?.takeIf { it.isNotEmpty() }

            return TVPairingTarget(
                host = host,
                port = port,
                token = token,
                pairingCode = code,
                submitUrl = "http://$host:$port/pair/submit",
            )
        }

        fun isLocalNetworkHost(host: String): Boolean {
            val lower = host.lowercase()
            if (lower == "localhost") return true
            if (LOCAL_HOST_REGEX.matches(lower)) return true
            val parts = lower.split('.')
            if (parts.size != 4) return false
            val nums = parts.map { part ->
                if (part.isEmpty() || !part.all { it.isDigit() }) return false
                val v = part.toIntOrNull() ?: return false
                if (v !in 0..255) return false
                v
            }
            val a = nums[0]
            val b = nums[1]
            return a == 10 ||
                a == 127 ||
                (a == 169 && b == 254) ||
                (a == 172 && b in 16..31) ||
                (a == 192 && b == 168)
        }

        private fun parseQuery(rawQuery: String?): Map<String, String> {
            if (rawQuery.isNullOrBlank()) return emptyMap()
            val out = LinkedHashMap<String, String>()
            for (pair in rawQuery.split('&')) {
                val eq = pair.indexOf('=')
                if (eq <= 0) continue
                val key = java.net.URLDecoder.decode(pair.substring(0, eq), "UTF-8")
                val value = java.net.URLDecoder.decode(pair.substring(eq + 1), "UTF-8")
                out[key] = value
            }
            return out
        }
    }
}

/** Apple TV 局域网免密授权请求执行器（独立无重定向、10 秒超时）。 */
internal object TVPairingSubmitter {
    private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()

    private val client: OkHttpClient by lazy {
        DirectHttp.newBuilder()
            .followRedirects(false)
            .followSslRedirects(false)
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(10, TimeUnit.SECONDS)
            .writeTimeout(10, TimeUnit.SECONDS)
            .build()
    }

    /** 仅向局域网配对目标直接提交本次授权。 */
    suspend fun submit(
        target: TVPairingTarget,
        serverUrl: String,
        accessToken: String,
        httpClient: OkHttpClient = client,
    ): Result<Unit> = withContext(Dispatchers.IO) {
        if (!TVPairingTarget.isLocalNetworkHost(target.host)) {
            return@withContext Result.failure(IllegalArgumentException("仅允许向同一局域网内的 Apple TV 发起免密配对"))
        }
        val cleanServer = serverUrl.trim().trimEnd('/')
        if (cleanServer.isEmpty() || accessToken.isBlank()) {
            return@withContext Result.failure(IllegalStateException("当前登录会话无效，请重新登录后重试"))
        }
        val bodyJson = buildJsonObject {
            put("token", target.token)
            put("server", cleanServer)
            put("access_token", accessToken)
        }.toString()
        val request = Request.Builder()
            .url(target.submitUrl)
            .post(bodyJson.toRequestBody(JSON_MEDIA_TYPE))
            .header("Content-Type", "application/json")
            .build()

        runCatching {
            httpClient.newCall(request).execute().use { response ->
                val raw = response.body?.string().orEmpty()
                val obj = runCatching { Json.parseToJsonElement(raw).jsonObject }.getOrNull()
                if (response.isSuccessful && obj?.get("ok")?.jsonPrimitive?.booleanOrNull == true) {
                    return@runCatching Unit
                }
                if (response.code == 403) {
                    throw IllegalStateException("配对二维码已过期，请在 Apple TV 上刷新二维码后重新扫描")
                }
                val msg = obj?.get("message")?.jsonPrimitive?.contentOrNull.orEmpty().trim()
                throw IllegalStateException(msg.ifEmpty { "Apple TV 验证失败，请刷新电视二维码后重试" })
            }
        }.recoverCatching { err ->
            if (err is IllegalStateException || err is IllegalArgumentException) throw err
            throw IllegalStateException("无法连接到 Apple TV，请确认手机与电视位于同一局域网")
        }
    }
}
