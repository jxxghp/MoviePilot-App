package com.moviepilot.feature.discover

import com.moviepilot.rustbridge.MusicAlbumDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** 重复榜单、发行版身份及筛选稳定性的离线回归。 */
class MusicAlbumLazyKeysTest {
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

    @Test
    fun emptyListProducesNoItems() {
        assertTrue(buildMusicAlbumLazyItems(emptyList()).isEmpty())
    }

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

    @Test
    fun nonAdjacentDuplicatesGetPerIdentityOccurrenceNumbers() {
        val albums = listOf(album(), album(id = "other"), album(), album())
        val items = buildMusicAlbumLazyItems(albums)

        assertEquals(albums, items.map { it.album })
        assertEquals(4, items.map { it.key }.toSet().size)
        assertEquals(listOf("0", "0", "1", "2"), items.map { it.key.substringAfterLast(':') })
    }

    @Test
    fun sameSnapshotAndCopiesOfItProduceTheSameKeys() {
        val albums = listOf(album(), album(id = "other"), album())
        assertEquals(
            buildMusicAlbumLazyItems(albums).map { it.key },
            buildMusicAlbumLazyItems(albums.map { it.copy() }).map { it.key },
        )
    }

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

    @Test
    fun blankFallbackIdentitiesAndMissingReleasesStillGetUniqueKeys() {
        val blank = album(source = "", id = "", albumId = "", title = "")
        val albums = listOf(blank, blank.copy(releaseId = ""), blank.copy())
        val items = buildMusicAlbumLazyItems(albums)

        assertEquals(albums, items.map { it.album })
        assertEquals(3, items.map { it.key }.toSet().size)
        assertEquals(listOf("0", "1", "2"), items.map { it.key.substringAfterLast(':') })
    }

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
