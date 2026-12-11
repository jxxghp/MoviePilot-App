package com.moviepilot.feature.discover

import com.moviepilot.rustbridge.MusicAlbumDto

/** 音乐展示项：仅附加可保存的 Compose key，不修改专辑数据或榜单顺序。 */
internal data class MusicAlbumLazyItem(val key: String, val album: MusicAlbumDto)

/**
 * 为音乐列表生成唯一且可保存的 Compose key，不丢弃重复条目。
 * 同一身份使用出现序号区分；筛选应在本函数之后进行，避免重复条目重新编号。
 */
internal fun buildMusicAlbumLazyItems(albums: List<MusicAlbumDto>): List<MusicAlbumLazyItem> {
    val occurrences = mutableMapOf<MusicAlbumLazyIdentity, Int>()
    return albums.map { album ->
        val identity = MusicAlbumLazyIdentity(
            source = album.source,
            id = album.id,
            albumId = album.albumId,
            releaseId = album.releaseId.orEmpty(),
            title = album.title,
        )
        val occurrence = occurrences.getOrDefault(identity, 0)
        occurrences[identity] = occurrence + 1
        MusicAlbumLazyItem(key = "music_album:${identity.encode()}:$occurrence", album = album)
    }
}

/** 专辑展示身份；来源、查询身份与发行版字段均保留，避免误合并不同版本。 */
private data class MusicAlbumLazyIdentity(
    val source: String,
    val id: String,
    val albumId: String,
    val releaseId: String,
    val title: String,
) {
    /** 对各字段使用长度前缀，元数据内的分隔符不会造成编码碰撞。 */
    fun encode(): String = listOf(source, id, albumId, releaseId, title)
        .joinToString(separator = "") { "${it.length}:$it" }
}
