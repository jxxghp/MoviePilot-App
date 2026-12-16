package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** 读取完整文本，拒绝将损坏的数据当成空目录或空选项。 */
internal fun JsonObject.optionalText(key: String): String = when (val field = get(key)) {
    null, JsonNull -> ""
    else -> field.jsonPrimitive.also { require(it.isString) }.content
}

/** 严格读取非空身份。 */
internal fun JsonObject.text(key: String) = optionalText(key).also { require(it.isNotBlank()) }

/** 只接受 JSON 整数。 */
internal fun JsonObject.integer(key: String) = getValue(key).jsonPrimitive.also { require(!it.isString) }.int

/** 只接受 JSON 布尔。 */
internal fun JsonObject.flag(key: String) = getValue(key).jsonPrimitive.also { require(!it.isString) }.boolean

/** 每个条目都必须是完整对象。 */
internal fun JsonObject.rows(key: String) = getValue(key).jsonArray.map { it.jsonObject }

/** 每个选项都保留原始文本。 */
internal fun JsonObject.strings(key: String) = getValue(key).jsonArray.map { it.jsonPrimitive.also { v -> require(v.isString) }.content }
