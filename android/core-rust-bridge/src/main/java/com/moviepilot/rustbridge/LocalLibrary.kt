package com.moviepilot.rustbridge

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** 本地库的管理员快照，成员使用 MoviePilot 用户编号。 */
@Serializable
data class LibrarySnapshot(
    val revision: String,
    val members: Map<String, String>,
    val folders: List<LibraryFolder>,
    val storages: Map<String, String> = emptyMap(),
    @SerialName("storage_types") val storageTypes: Map<String, String> = emptyMap(),
)

/** 目录编辑草稿，分级键缺省表示无限制，空列表表示不显示任何影片。 */
@Serializable
data class LibraryFolder(
    val id: String = "",
    val name: String = "",
    val root: String = "",
    val users: List<Int> = emptyList(),
    @SerialName("merge_group") val group: String = "",
    val convert: Boolean = false,
    @SerialName("allowed_ratings") val ratings: Map<String, List<String>> = emptyMap(),
    val revision: String = "",
    val action: String = "",
    val storage: String? = null,
) {
    /** 旧版配置不携带实例编号，仍然使用服务端的本地目录。 */
    val storageKey: String get() = storage ?: "local"

    /** 切换存储后要求重新填写该账号内的目录，不丢弃已配置的成员权限。 */
    fun withStorage(key: String): LibraryFolder =
        if (key == storageKey) this else copy(storage = key, root = "", convert = false)
}
