package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull

/** 只持有管理员可见的站点设置，禁止把整个系统配置或凭据写入日志。 */
class SitePolicy internal constructor(internal val owner: Any, env: JsonObject) {
    val initial: Map<String, String> = SiteFormOptions.fields.associate { (key, _, kind) ->
        val item = env.getValue(key) as JsonPrimitive
        val value = when (kind) {
            "toggle" -> if (item == JsonNull && key == "COOKIECLOUD_ENABLE_LOCAL") "false"
                else requireNotNull(item.booleanOrNull).also { require(!item.isString) }.toString()
            "hours", "minutes", "pages" -> if (item == JsonNull && kind == "minutes") "0" else {
                val number = requireNotNull(item.intOrNull)
                require(!item.isString && number >= if (kind == "pages") 1 else 0)
                number.toString()
            }
            else -> if (item == JsonNull) "" else item.also { require(it.isString) }.content
        }
        key to value
    }

    /** 对每个改动做三方比对，跳过部分失败中已经写入的字段。 */
    internal fun patch(draft: Map<String, String>, latest: SitePolicy): JsonObject {
        require(owner === latest.owner && draft.keys == initial.keys)
        val patch = mutableMapOf<String, JsonPrimitive>()
        for ((key, _, kind) in SiteFormOptions.fields) {
            val value = draft.getValue(key)
            if (value == initial[key] || value == latest.initial[key] || !visible(key, draft)) continue
            check(initial[key] == latest.initial[key])
            val options = choices(kind)
            require(options.isEmpty() || options.any { it.first == value })
            patch[key] = when (kind) {
                "toggle" -> JsonPrimitive(value.toBooleanStrict())
                "pages", "hours", "minutes" -> JsonPrimitive(value.toInt().also {
                    require(value.all { ch -> ch in '0'..'9' } && it >= if (kind == "pages") 1 else 0)
                })
                else -> JsonPrimitive(value)
            }
        }
        return JsonObject(patch)
    }

    /** 控件联动与回写使用同一规则，隐藏值保留在原配置中。 */
    companion object {
        /** 本地服务不覆盖远端地址，其他仿真模式不写外部服务地址。 */
        fun visible(key: String, draft: Map<String, String>): Boolean = when (key) {
            "FLARESOLVERR_URL" -> draft["BROWSER_EMULATION"] == "flaresolverr"
            "COOKIECLOUD_HOST" -> draft["COOKIECLOUD_ENABLE_LOCAL"] != "true"
            else -> true
        }

        /** 返回与 Web 相同的可选值，保留旧配置的自定义显示。 */
        fun choices(kind: String): List<Pair<String, String>> = when (kind) {
            "hours" -> SiteFormOptions.hours
            "minutes" -> SiteFormOptions.minutes
            "browser" -> SiteFormOptions.browser
            else -> emptyList()
        }
    }
}
