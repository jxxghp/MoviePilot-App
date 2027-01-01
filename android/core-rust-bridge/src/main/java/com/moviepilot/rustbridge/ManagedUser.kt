package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull

/** 管理页专用用户快照，登录身份不携带渠道标识和个性化设置。 */
class ManagedUser internal constructor(
    val identity: UserIdentity,
    internal val owner: Any,
    internal val original: JsonObject,
) {
    /** 缺省功能独立勾选，关闭分类不清空已勾选的子项。 */
    fun permission(key: String): Boolean {
        val permissions = original["permissions"] as? JsonObject
        val source = if ('.' in key) permissions?.get("features") as? JsonObject else permissions
        return (source?.get(key) as? JsonPrimitive)?.booleanOrNull ?: (key !in setOf("manage", "agent", "library"))
    }

    /** 旧渠道可能使用整数，编辑时只转换显示值，不改变原始 JSON。 */
    fun profile(key: String): String = ((original["settings"] as? JsonObject)?.get(key) as? JsonPrimitive)?.contentOrNull.orEmpty()

    /** 优先按身份编号标明当前用户，旧服务缺少编号时回退用户名。 */
    fun isCurrent(id: Int, name: String): Boolean = if (id > 0) identity.id == id else identity.name.equals(name, true)
}

/** 新增和编辑共用草稿，只合并用户显式编辑的资料和权限。 */
class UserForm(
    val original: ManagedUser?,
    val name: String,
    val email: String,
    val active: Boolean,
    val superuser: Boolean,
    val profile: Map<String, String> = emptyMap(),
    val permissions: Map<String, Boolean> = emptyMap(),
) {
    /** 完整更新只回传允许的字段，保留原头像引用、二次验证、未知设置和插件权限。 */
    internal fun payload(password: String, music: Boolean, search: Boolean): JsonObject {
        val raw = original?.original.orEmpty()
        val result = raw.filterKeys { it in setOf("id", "avatar", "is_otp", "settings", "permissions") }.toMutableMap()
        result["name"] = JsonPrimitive(name.trim())
        result["email"] = if (email.isBlank()) JsonNull else JsonPrimitive(email.trim())
        result["is_active"] = JsonPrimitive(active)
        result["is_superuser"] = JsonPrimitive(superuser)
        if (password.isNotEmpty()) result["password"] = JsonPrimitive(password)
        val settings = (raw["settings"] as? JsonObject).orEmpty().toMutableMap()
        for ((key, value) in profile) {
            if (key != "nickname" && key !in UserFormOptions.channels) continue
            if (value == original?.profile(key).orEmpty()) continue
            settings[key] = if (value.isBlank() && key != "nickname") JsonNull else JsonPrimitive(value.trim())
            result["settings"] = JsonObject(settings)
        }
        if (superuser) return JsonObject(result)
        val categories = (raw["permissions"] as? JsonObject).orEmpty().toMutableMap()
        val features = (categories["features"] as? JsonObject).orEmpty().toMutableMap()
        for (key in UserFormOptions.categories.keys + UserFormOptions.features.keys) {
            if (!search && key.substringBefore('.') == "search" || !music && key == "subscribe.music") continue
            val value = permissions[key] ?: if (original == null) (key !in setOf("manage", "agent", "library")) else continue
            if (original != null && value == original.permission(key)) continue
            if ('.' in key) {
                features[key] = JsonPrimitive(value)
                categories["features"] = JsonObject(features)
            } else categories[key] = JsonPrimitive(value)
            result["permissions"] = JsonObject(categories)
        }
        return JsonObject(result)
    }
}
