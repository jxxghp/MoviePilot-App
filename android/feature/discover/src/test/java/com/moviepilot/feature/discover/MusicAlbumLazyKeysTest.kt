package com.moviepilot.feature.discover

import com.moviepilot.rustbridge.MusicAlbumDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** 重复榜单、发行版身份及筛选稳定性的离线回归。 */
class MusicAlbumLazyKeysTest {
    /** 构造可逐字段变化的合成专辑，固定默认身份用于复现反馈中的重复条目。 */
    private fun album(
        source: String = "musicbrainz",
        id: String = "21159e3f-172e-43f6-aa7d-8e06a81fea49",
        albumId: String = id,
        releaseId: String? = null,
        title: String = "ARIRANG",
    ) = MusicAlbumDto(
        source = source,
        id = id,
        albumId = albumId,
        releaseId = releaseId,
        title = title,
    )

    /** 空输入不产生占位项或多余的列表 key。 */
    @Test
    fun emptyListProducesNoItems() {
        assertTrue(buildMusicAlbumLazyItems(emptyList()).isEmpty())
    }

    /** 相同专辑重复出现时保留原对象与顺序，仅为各次出现分配不同 key。 */
    @Test
    fun reportedDuplicateKeepsBothOriginalEntriesWithDifferentKeys() {
        val first = album()
        val second = first.copy()
        assertEquals(
            "21159e3f-172e-43f6-aa7d-8e06a81fea49ARIRANG",
            first.id + first.title,
        )
        val items = buildMusicAlbumLazyItems(listOf(first, second))

        assertEquals(2, items.size)
        assertSame(first, items[0].album)
        assertSame(second, items[1].album)
        assertNotEquals(items[0].key, items[1].key)
        assertTrue(items[0].key.endsWith(":0"))
        assertTrue(items[1].key.endsWith(":1"))
    }

    /** 非相邻重复也按各自身份累计序号，不借整表下标区分条目。 */
    @Test
    fun nonAdjacentDuplicatesGetPerIdentityOccurrenceNumbers() {
        val albums = listOf(album(), album(id = "other"), album(), album())
        val items = buildMusicAlbumLazyItems(albums)

        assertEquals(albums, items.map { it.album })
        assertEquals(4, items.map { it.key }.toSet().size)
        assertEquals(listOf("0", "0", "1", "2"), items.map { it.key.substringAfterLast(':') })
    }

    /** 相同快照及其对象副本生成相同 key，避免重载数据后重置界面状态。 */
    @Test
    fun sameSnapshotAndCopiesOfItProduceTheSameKeys() {
        val albums = listOf(album(), album(id = "other"), album())
        assertEquals(
            buildMusicAlbumLazyItems(albums).map { it.key },
            buildMusicAlbumLazyItems(albums.map { it.copy() }).map { it.key },
        )
    }

    /** 来源、查询身份、发行版或标题不同的记录都保留且拥有独立 key。 */
    @Test
    fun eachIdentityFieldDistinguishesAlbumsWithoutDeletingThem() {
        val albums = listOf(
            album(),
            album(source = "douban"),
            album(id = "other-id", albumId = album().albumId),
            album(albumId = "other-album"),
            album(releaseId = "release-a"),
            album(releaseId = "release-b"),
            album(title = "Other title"),
        )
        val items = buildMusicAlbumLazyItems(albums)

        assertEquals(albums, items.map { it.album })
        assertEquals(albums.size, items.map { it.key }.toSet().size)
        assertTrue(items.all { it.key.endsWith(":0") })
    }

    /** 旧版 ID 与标题直接拼接碰撞时，字段边界编码仍能区分两个条目。 */
    @Test
    fun oldIdAndTitleConcatenationCollisionIsSeparated() {
        val albums = listOf(
            album(id = "ab", albumId = "shared", title = "c"),
            album(id = "a", albumId = "shared", title = "bc"),
        )
        assertEquals(albums[0].id + albums[0].title, albums[1].id + albums[1].title)
        val items = buildMusicAlbumLazyItems(albums)

        assertNotEquals(items[0].key, items[1].key)
        assertTrue(items.all { it.key.endsWith(":0") })
    }

    /** 来源或 ID 自带下划线时，不得因旧分隔符拼接产生相同身份。 */
    @Test
    fun underscoreDelimitedIdentityCollisionIsSeparated() {
        val albums = listOf(
            album(source = "a_b", id = "c", albumId = "shared"),
            album(source = "a", id = "b_c", albumId = "shared"),
        )
        assertEquals("${albums[0].source}_${albums[0].id}", "${albums[1].source}_${albums[1].id}")
        val items = buildMusicAlbumLazyItems(albums)

        assertNotEquals(items[0].key, items[1].key)
        assertTrue(items.all { it.key.endsWith(":0") })
    }

    /** 后备身份全空且发行版缺省或为空时，各次出现仍获得唯一 key。 */
    @Test
    fun blankFallbackIdentitiesAndMissingReleasesStillGetUniqueKeys() {
        val blank = album(source = "", id = "", albumId = "", title = "")
        val albums = listOf(blank, blank.copy(releaseId = ""), blank.copy())
        val items = buildMusicAlbumLazyItems(albums)

        assertEquals(albums, items.map { it.album })
        assertEquals(3, items.map { it.key }.toSet().size)
        assertEquals(listOf("0", "1", "2"), items.map { it.key.substringAfterLast(':') })
    }

    /** 仅更新艺人、年份、评分和封面时 key 稳定，并保留输入专辑对象。 */
    @Test
    fun metadataUpdatesDoNotChangeIdentityOrMutateAlbum() {
        val original = album()
        val updated = original.copy(artist = "artist", year = "2026", voteAverage = 9.2, coverUrl = "https://example.org/cover.jpg")
        assertEquals(
            buildMusicAlbumLazyItems(listOf(original)).single().key,
            buildMusicAlbumLazyItems(listOf(updated)).single().key,
        )
        assertSame(updated, buildMusicAlbumLazyItems(listOf(updated)).single().album)
    }

    /** 插入或调整无关身份的顺序，不改变已有专辑各次出现的 key。 */
    @Test
    fun unrelatedInsertionAndReorderDoNotRekeyExistingIdentities() {
        val first = album()
        val second = album(id = "other")
        val before = buildMusicAlbumLazyItems(listOf(first, second, first))
        val after = buildMusicAlbumLazyItems(listOf(album(id = "inserted"), second, first, first))

        assertEquals(before[0].key, after[2].key)
        assertEquals(before[1].key, after[1].key)
        assertEquals(before[2].key, after[3].key)
    }

    /** 先生成 key 再筛选，隐藏较早重复项时后续条目不重新编号。 */
    @Test
    fun filteringAnEarlierDuplicateKeepsTheLaterOccurrenceKey() {
        val first = album().copy(artist = "first")
        val second = first.copy(artist = "second")
        val items = buildMusicAlbumLazyItems(listOf(first, second))
        val filtered = items.filter { it.album.artist.contains("second") }

        assertEquals(items[1].key, filtered.single().key)
        assertTrue(filtered.single().key.endsWith(":1"))
        assertSame(second, filtered.single().album)
    }

    /** 空值、分隔符和 Unicode 的字段组合均使用无歧义的身份编码。 */
    @Test
    fun delimiterAndUnicodeFieldCombinationsHaveUnambiguousIdentities() {
        val values = listOf("", "1:", "_0", "中文🎵")
        val albums = values.flatMap { source -> values.flatMap { id ->
            values.flatMap { albumId -> values.flatMap { release -> values.map { title ->
                album(source, id, albumId, release, title)
            } } }
        } }
        val items = buildMusicAlbumLazyItems(albums)

        assertEquals(1024, items.size)
        assertEquals(items.size, items.map { it.key }.toSet().size)
        assertTrue(items.all { it.key.endsWith(":0") })
    }
}
