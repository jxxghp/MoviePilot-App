package com.moviepilot.rustbridge

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

/** 音乐卡片身份区分详情目标与可变展示字段，保障 Compose 状态和榜单顺序稳定。 */
class MusicAlbumIdentityTest {
    /** 有 ID 的专辑更新标题、评分或封面不能重置同一行，重复项保留首次榜单记录。 */
    @Test fun catalogIdentitySurvivesMetadataChangesAndRankingReorder() {
        val first = MusicAlbumDto(id = "album", title = "ARIRANG", source = "musicbrainz")
        val updated = first.copy(title = "renamed", voteAverage = 9.0, coverUrl = "synthetic-image")
        val second = MusicAlbumDto(id = "second", title = "another")
        assertEquals(first.listIdentity, updated.listIdentity)
        assertEquals(listOf(first, second), listOf(first, updated, second, first).distinctMusicAlbums())
        assertEquals(listOf(second.listIdentity, first.listIdentity),
            listOf(second, first).distinctMusicAlbums().map { it.listIdentity })
    }

    /** 专辑详情查询 ID 优先于榜单别名，来源及具体发行版各有独立身份。 */
    @Test fun catalogIdentityMatchesSourceAlbumAndReleaseRequest() {
        val first = MusicAlbumDto(id = "alias", albumId = "catalog", source = "musicbrainz")
        assertEquals(first.listIdentity, first.copy(id = "other alias").listIdentity)
        val variants = listOf(first, first.copy(source = "douban"),
            first.copy(releaseId = "one"), first.copy(releaseId = "two"))
        assertEquals(4, variants.map { it.listIdentity }.distinct().size)
    }

    /** 老版 id+title 和带分隔符拼接都会碰撞，长度前缀编码保持不同目标可区分。 */
    @Test fun identityEncodingCannotCollideAcrossComponentBoundaries() {
        val first = MusicAlbumDto(id = "ab", title = "c", source = "a_b")
        val second = MusicAlbumDto(id = "a", title = "bc", source = "a")
        assertEquals(first.id + first.title, second.id + second.title)
        assertNotEquals(first.listIdentity, second.listIdentity)
        assertNotEquals(first.copy(id = "c").listIdentity,
            first.copy(source = "a", id = "b_c").listIdentity)
    }

    /** 无服务端 ID 时不把同名不同艺人、年份或类型合并为一张卡。 */
    @Test fun metadataFallbackPreservesDistinctNamesakesAndCatalogSeparation() {
        val first = MusicAlbumDto(id = "same title", title = "same title", artist = "A",
            year = "2025", hasServerIdentity = false)
        val variants = listOf(first, first.copy(artist = "B"), first.copy(year = "2024"),
            first.copy(albumType = "EP"), first.copy(hasServerIdentity = true))
        assertEquals(5, (variants + first).distinctMusicAlbums().size)
        assertEquals(first, (variants + first).distinctMusicAlbums().first())
    }

    /** 后备身份经过会话缓存编解码仍明确，不会因为兼容标题 ID 变成真实目录身份。 */
    @Test fun serializedFallbackKeepsIdentityProvenance() {
        val album = MusicAlbumDto(id = "fallback", title = "fallback", artist = "artist",
            hasServerIdentity = false)
        val restored = Json.decodeFromString<MusicAlbumDto>(Json.encodeToString(album))
        assertFalse(restored.hasServerIdentity)
        assertEquals(album.listIdentity, restored.listIdentity)
    }
}
