package com.moviepilot.rustbridge

import kotlinx.serialization.json.*

/** 只根据当前服务端缺失清单判断完整性；历史记录和媒体服务器条目数均不足以证明整季完整。 */
object MediaSubscriptionCoverage {
    /** 缺失清单为空或仅包含其他季时当前目标完整；失败、畸形响应与未知季保持保守判断。 */
    fun isComplete(body: String, season: Int?): Boolean? = runCatching {
        val parsed = Json.parseToJsonElement(body)
        val root = parsed as? JsonObject
        if ((root?.get("success") as? JsonPrimitive)?.booleanOrNull == false) return null
        val rows = (root?.get("data") ?: parsed) as? JsonArray ?: return null
        if (rows.any { it !is JsonObject }) return null
        if (season == null) rows.isEmpty() else rows.none {
            val missingSeason = ((it as JsonObject)["season"] as? JsonPrimitive)?.intOrNull
            missingSeason == null || missingSeason == season
        }
    }.getOrNull()
}
