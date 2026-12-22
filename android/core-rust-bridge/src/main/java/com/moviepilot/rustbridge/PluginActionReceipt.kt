package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** 自定义插件动作兼容普通 2xx 响应，但明确声明的业务失败绝不能触发成功刷新。 */
internal fun pluginActionReceipt(status: Int, body: String): Pair<Boolean, String> {
    val root = runCatching { Json.parseToJsonElement(body) as? JsonObject }.getOrNull()
    val data = root?.get("data") as? JsonObject
    val receipt = root?.takeIf { it.containsKey("success") } ?: data?.takeIf { it.containsKey("success") }
    val successValue = receipt?.get("success") as? JsonPrimitive
    val success = status in 200..299 && (receipt == null ||
        (successValue != null && !successValue.isString && successValue.booleanOrNull == true))
    val message = ((root?.get("message") as? JsonPrimitive)?.content
        ?: (data?.get("message") as? JsonPrimitive)?.content)?.takeIf { it.isNotBlank() }
        ?: if (success) "操作已执行" else "操作失败 (HTTP $status)"
    return success to message
}
