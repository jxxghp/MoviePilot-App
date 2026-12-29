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
    val enabled: Boolean? = null,
) {
    /** 旧后端没有开关字段，仍沿用配置目录后可刷新的行为。 */
    val active: Boolean get() = enabled != false && folders.isNotEmpty()

    /** 单独提交期望的开关值，不带入编辑器中的任何路径或成员授权。 */
    fun switchCommand(value: Boolean): LibraryFolder =
        LibraryFolder(action = "set_enabled", revision = revision, enabled = value)
}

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
    @SerialName("cover_url") val coverUrl: String? = null,
    @SerialName("cover_data") val coverData: String? = null,
    val enabled: Boolean? = null,
) {
    /** 查询地址只用于预览，非保存操作不提交尚未确认的图片。 */
    fun forSubmission(): LibraryFolder = copy(coverUrl = null, coverData = coverData.takeIf { action == "save" })

    /** 旧版配置不携带实例编号，仍然使用服务端的本地目录。 */
    val storageKey: String get() = storage ?: "local"

    /** 切换存储后要求重新填写该账号内的目录，不丢弃已配置的成员权限。 */
    fun withStorage(key: String): LibraryFolder =
        if (key == storageKey) this else copy(storage = key, root = "", convert = false)
}
