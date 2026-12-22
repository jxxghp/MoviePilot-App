package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** 配置写入必须同时获得 HTTP 成功与后端明确 success=true；HTML、空回执或业务失败均不冒充成功。 */
internal fun isPluginFormSaveSuccessful(status: Int, body: String): Boolean {
    if (status !in 200..299) return false
    val receipt = runCatching { Json.parseToJsonElement(body) as? JsonObject }.getOrNull() ?: return false
    val success = receipt["success"] as? JsonPrimitive ?: return false
    return !success.isString && success.booleanOrNull == true
}
