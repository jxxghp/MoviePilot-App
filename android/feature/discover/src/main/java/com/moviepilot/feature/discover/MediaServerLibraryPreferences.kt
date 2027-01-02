package com.moviepilot.feature.discover

import android.content.Context
import java.util.Base64

/** 计算指定排序字段的默认方向（名称默认升序，其余字段默认降序）。 */
internal fun defaultMediaLibrarySortOrder(sortBy: String): String =
    if (sortBy == "name") "asc" else "desc"

/** 当前媒体库持久化的本机排序、排序方向、风格、年份和观看状态。 */
internal data class MediaServerLibraryPreferences(
    val sortBy: String = "date_created",
    val sortOrder: String = defaultMediaLibrarySortOrder(sortBy),
    val genre: String = "",
    val year: Int? = null,
    val played: String = "all",
) {
    /** 当前是否完全处于默认排序与无筛选状态。 */
    val isDefault: Boolean
        get() = sortBy == "date_created" &&
            sortOrder == "desc" &&
            genre.isEmpty() &&
            year == null &&
            played == "all"
}

/** 按实例、账号和媒体库保存用户选择，搜索词由页面单独管理。 */
internal class MediaServerLibraryPreferenceStore(context: Context) {
    private val storage = context.getSharedPreferences("mp_media_library_preferences_v1", Context.MODE_PRIVATE)

    /** 用无歧义的编码区分不同服务器及分库标识。 */
    fun key(account: String?, server: String, libraryId: String): String? {
        if (account == null) return null
        val encoder = Base64.getUrlEncoder().withoutPadding()
        return listOf(account, server, libraryId).joinToString(".") {
            encoder.encodeToString(it.toByteArray(Charsets.UTF_8))
        }
    }

    /** 读取当前账号在指定页面或服务器的上次选择。 */
    fun selection(key: String?): String = key?.let { storage.getString("$it.selection", "") }.orEmpty()

    /** 按独立键保存服务器或分库选择。 */
    fun saveSelection(key: String?, value: String) {
        if (key != null) storage.edit().putString("$key.selection", value).apply()
    }

    /** 恢复最新选项，遇到不支持的旧值或损坏记录时回退默认。 */
    fun restore(key: String?): MediaServerLibraryPreferences {
        if (key == null) return MediaServerLibraryPreferences()
        return runCatching {
            val restoredSortBy = storage.getString("$key.sort", null)
                ?.takeIf { it in setOf("date_created", "premiere_date", "rating", "name") } ?: "date_created"
            val restoredSortOrder = storage.getString("$key.sort_order", null)
                ?.takeIf { it == "asc" || it == "desc" } ?: defaultMediaLibrarySortOrder(restoredSortBy)
            MediaServerLibraryPreferences(
                sortBy = restoredSortBy,
                sortOrder = restoredSortOrder,
                genre = storage.getString("$key.genre", "").orEmpty(),
                year = storage.getInt("$key.year", 0).takeIf { it > 0 },
                played = storage.getString("$key.played", null)
                    ?.takeIf { it == "played" || it == "unplayed" } ?: "all",
            )
        }.getOrDefault(MediaServerLibraryPreferences())
    }

    /** 在一次本机事务中保存当前分库的所有选择。 */
    fun save(key: String?, value: MediaServerLibraryPreferences) {
        if (key == null) return
        storage.edit()
            .putString("$key.sort", value.sortBy)
            .putString("$key.sort_order", value.sortOrder)
            .putString("$key.genre", value.genre)
            .putInt("$key.year", value.year ?: 0)
            .putString("$key.played", value.played)
            .apply()
    }
}

/** 本地库仅替换展示名称，网络请求仍使用原服务器名称。 */
internal fun mediaLibraryServerLabel(server: String, local: String): String =
    if (server == "MoviePilot Local") local else server
