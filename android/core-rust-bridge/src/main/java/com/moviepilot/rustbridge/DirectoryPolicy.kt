package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** 管理员整理选项，只持有来源、模板和清理开关，禁止跨实例复用。 */
class DirectoryPolicy internal constructor(
    internal val owner: Any, env: JsonObject, cleanup: JsonElement, val sources: Map<String, String>,
) {
    /** 与后端环境变量及挂载盘设置保持一致的键。 */
    companion object {
        const val CLEANUP = "MountedLocalDiskDeleteEmptyDirs"
        const val SOURCE = "SCRAP_SOURCE"
        const val MUSIC = "MUSIC_RENAME_FORMAT"
        val templates = mapOf("MOVIE_RENAME_FORMAT" to "电影", "TV_RENAME_FORMAT" to "电视剧", MUSIC to "音乐")
    }

    val initial = buildMap {
        require(cleanup is JsonPrimitive && !cleanup.isString)
        put(CLEANUP, if (cleanup == JsonNull) "true" else requireNotNull(cleanup.booleanOrNull).toString())
        for (key in templates.keys + SOURCE) {
            val raw = env[key] ?: continue
            require(raw is JsonPrimitive && raw.isString)
            put(key, raw.content)
        }
        require(size > 1)
    }

    /** 只为明确清空的模板请求当前实例的默认值。 */
    internal fun resets(draft: Map<String, String>, music: Boolean): List<String> = templates.keys.filter {
        (music || it != MUSIC) && it in initial && draft[it] != initial[it] && draft[it]?.isBlank() == true
    }

    /** 比较已提交项和最新快照，冲突停止，隐藏音乐以及旧实例缺失的模板不写。 */
    internal fun changes(draft: Map<String, String>, latest: DirectoryPolicy, defaults: Map<String, String>, music: Boolean): Map<String, JsonElement> {
        require(owner === latest.owner && initial.keys == draft.keys)
        val changes = mutableMapOf<String, JsonElement>()
        for ((key, text) in draft) {
            if (initial[key] == text || (!music && key == MUSIC)) continue
            var value = text.trim()
            val encoded = when {
                key == CLEANUP -> JsonPrimitive(text.toBooleanStrict())
                key == SOURCE -> JsonPrimitive(value.also { require(it in latest.sources) })
                value.isBlank() -> {
                    value = defaults.getValue(key).also { require(it.isNotBlank()) }
                    JsonNull
                }
                else -> JsonPrimitive(value)
            }
            if (latest.initial[key] == value) continue
            require(latest.initial[key] == initial[key])
            changes[key] = encoded
        }
        return changes
    }
}
