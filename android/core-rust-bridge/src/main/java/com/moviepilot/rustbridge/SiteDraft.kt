package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull

/** 站点编辑仅从完整详情构造，列表、订阅候选和图标缓存不参与整行回写。 */
data class SiteDraft(
    val name: String = "", val url: String = "", val priority: String = "0", val timeout: String = "15",
    val rss: String = "", val downloader: String = "", val cookie: String = "", val ua: String = "",
    val apiKey: String = "", val token: String = "", val filter: String = "",
    val active: Boolean = true, val proxy: Boolean = false, val render: Boolean = false,
    val limited: Boolean = false, val interval: String = "", val count: String = "", val seconds: String = "",
) {
    /** 保留零值，拒绝负数、小数及溢出，清空可选数字时交给服务端处理。 */
    private fun invalid(value: String): Boolean = value.isNotBlank() &&
        (value.trim().any { it !in '0'..'9' } || value.trim().toIntOrNull() == null)

    /** 在提交前标明需要修正的输入，新增时名称和域名由后端识别。 */
    fun validationError(creating: Boolean): String? = when {
        url.isBlank() -> "请填写站点地址"
        !creating && name.isBlank() -> "请填写站点名称"
        priority.isBlank() || invalid(priority) -> "优先级应为非负整数"
        invalid(timeout) -> "超时时间应为非负整数"
        limited && listOf(interval, count, seconds).any(::invalid) -> "访问限制应为非负整数"
        else -> null
    }

    /** 不把表单中的认证内容写进调试日志。 */
    override fun toString(): String = "SiteDraft"
}

/** 保存原始详情及其登录代次，对照原草稿只覆盖有意修改的字段。 */
class SiteEditor internal constructor(internal val owner: Any, val id: Int, internal val source: JsonObject?, val initial: SiteDraft) {
    /** 使用全量 PUT 保留 null、公开状态、备注、未知扩展和未改动的认证方式。 */
    internal fun payload(draft: SiteDraft, isLite: Boolean = false): JsonObject {
        require(draft.validationError(source == null) == null)
        val fields = source.orEmpty().toMutableMap()
        /** 文本由非空改为空时仍显式传递空串。 */
        fun text(key: String, value: String, old: String) {
            if (source == null || value != old) fields[key] = JsonPrimitive(value.trim())
        }
        /** 数值为空时保留未设置语义，关闭已有流控则显式清零。 */
        fun number(key: String, value: String, old: String) {
            if (source == null || value != old) fields[key] = JsonPrimitive(value.trim().toIntOrNull())
        }
        if (source != null) text("name", draft.name, initial.name)
        text("url", draft.url, initial.url)
        text("rss", draft.rss, initial.rss)
        text("cookie", draft.cookie, initial.cookie)
        text("ua", draft.ua, initial.ua)
        text("apikey", draft.apiKey, initial.apiKey)
        text("token", draft.token, initial.token)
        text("filter", draft.filter, initial.filter)
        text("downloader", draft.downloader, initial.downloader)
        number("pri", draft.priority, initial.priority)
        number("timeout", draft.timeout, initial.timeout)
        if (source == null || draft.active != initial.active) fields["is_active"] = JsonPrimitive(draft.active)
        if (source == null || draft.proxy != initial.proxy) fields["proxy"] = JsonPrimitive(if (draft.proxy) 1 else 0)
        if (isLite) fields.remove("render")
        else if (source == null || draft.render != initial.render) fields["render"] = JsonPrimitive(if (draft.render) 1 else 0)
        if (draft.limited) {
            number("limit_interval", draft.interval, initial.interval)
            number("limit_count", draft.count, initial.count)
            number("limit_seconds", draft.seconds, initial.seconds)
        } else if (initial.limited || source == null) {
            for (key in limits) fields[key] = JsonPrimitive(0)
        }
        return JsonObject(fields)
    }

    /** 三个流控字段分别代表周期、次数与相邻请求间隔。 */
    companion object {
        private val limits = listOf("limit_interval", "limit_count", "limit_seconds")

        /** 拒绝错误身份、被裁剪的详情以及无法可靠回显的值。 */
        internal fun read(owner: Any, id: Int, row: JsonObject): SiteEditor {
            require(id > 0 && row["id"] == JsonPrimitive(id) && row.keys.containsAll(listOf("note", "public", "domain")))
            /** 缺字段与显式 null 分开处理。 */
            fun text(key: String): String = when (val value = row.getValue(key)) {
                JsonNull -> ""
                else -> (value as JsonPrimitive).also { require(it.isString) }.content
            }
            /** 非整数与负数均不能回落到默认流控。 */
            fun number(key: String, fallback: String = ""): String {
                val value = row.getValue(key) as JsonPrimitive
                if (value == JsonNull) return fallback
                require(!value.isString && (value.intOrNull ?: -1) >= 0)
                return value.content
            }
            /** 后端的代理和渲染标记为整数，兼容早期布尔表示。 */
            fun flag(key: String, fallback: Boolean = false): Boolean = when (row.getValue(key)) {
                JsonPrimitive(true), JsonPrimitive(1) -> true
                JsonPrimitive(false), JsonPrimitive(0) -> false
                JsonNull -> fallback
                else -> error("站点标记格式错误")
            }
            val draft = SiteDraft(name = text("name"), url = text("url"), priority = number("pri", "0"), timeout = number("timeout"),
                rss = text("rss"), downloader = text("downloader"), cookie = text("cookie"), ua = text("ua"),
                apiKey = text("apikey"), token = text("token"), filter = text("filter"), active = flag("is_active", true),
                proxy = flag("proxy"), render = flag("render"), limited = limits.any { (number(it).toIntOrNull() ?: 0) > 0 },
                interval = number("limit_interval"), count = number("limit_count"), seconds = number("limit_seconds"))
            require(draft.validationError(false) == null)
            return SiteEditor(owner, id, row, draft)
        }
    }
}
