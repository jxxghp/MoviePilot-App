package com.moviepilot.feature.media

import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MoviePilotRepository
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 覆盖跨季续播、未看集回退及并发查询顺序，避免详情页固定回到第一季。 */
class MediaServerSeasonSelectionTest {
    private fun season(number: Int) = MediaServerBrowseItemDto(
        itemId = "season-$number",
        type = "Season",
        seasonNumber = number,
    )

    private fun episode(season: Int, number: Int, played: Boolean = false, resumeMs: Long = 0L) =
        MediaServerBrowseItemDto(
            itemId = "s${season}e$number",
            type = "Episode",
            seasonId = "season-$season",
            seasonNumber = season,
            episodeNumber = number,
            played = played,
            playedKnown = true,
            resumePositionMs = resumeMs,
        )

    private fun selectedEpisode(selection: MediaServerSeasonSelection?): String? = selection?.let {
        MoviePilotRepository.smartNextPlayableEpisodeIndex(it.episodes)?.let { index -> it.episodes[index].itemId }
    }

    @Test
    fun resumesLaterSeasonBeforeEarlierUnplayedEpisodes() = runBlocking {
        val selection = loadMediaServerSeasonSelection(listOf(season(1), season(2))) {
            if (it.seasonNumber == 1) listOf(episode(1, 1))
            else listOf(episode(2, 1, played = true), episode(2, 2, resumeMs = 120_000L))
        }
        assertEquals("season-2", selection?.season?.itemId)
        assertEquals("s2e2", selectedEpisode(selection))
    }

    @Test
    fun completedSeasonsAdvanceToFirstUnplayedEpisode() = runBlocking {
        val selection = loadMediaServerSeasonSelection(listOf(season(1), season(2), season(3))) {
            val number = it.seasonNumber!!
            listOf(episode(number, 1, played = true), episode(number, 2, played = number < 3))
        }
        assertEquals("season-3", selection?.season?.itemId)
        assertEquals("s3e2", selectedEpisode(selection))
    }

    @Test
    fun seasonOrderDoesNotDependOnResponseCompletion() = runBlocking {
        val selection = loadMediaServerSeasonSelection(listOf(season(3), season(1), season(2))) {
            if (it.seasonNumber == 1) delay(25)
            listOf(episode(it.seasonNumber!!, 1))
        }
        assertEquals("season-1", selection?.season?.itemId)
        assertEquals("s1e1", selectedEpisode(selection))
    }

    @Test
    fun allPlayedReturnsFirstEpisodeOfFirstSeason() = runBlocking {
        val selection = loadMediaServerSeasonSelection(listOf(season(2), season(1))) {
            listOf(episode(it.seasonNumber!!, 1, played = true, resumeMs = 90_000L))
        }
        assertEquals("season-1", selection?.season?.itemId)
        assertEquals("s1e1", selectedEpisode(selection))
    }

    @Test
    fun singleSeasonKeepsSmartEpisodeSelection() = runBlocking {
        val selection = loadMediaServerSeasonSelection(listOf(season(2))) {
            listOf(episode(2, 1, played = true), episode(2, 2), episode(2, 3, resumeMs = 60_000L))
        }
        assertEquals("season-2", selection?.season?.itemId)
        assertEquals("s2e3", selectedEpisode(selection))
    }

    @Test
    fun shortResumeKeepsExistingThirtySecondThreshold() = runBlocking {
        val selection = loadMediaServerSeasonSelection(listOf(season(1), season(2))) {
            listOf(episode(it.seasonNumber!!, 1, resumeMs = if (it.seasonNumber == 2) 30_000L else 0L))
        }
        assertEquals("s1e1", selectedEpisode(selection))
    }

    @Test
    fun specialsDoNotDisplaceRegularSeasons() = runBlocking {
        val queried = mutableListOf<Int?>()
        val selection = loadMediaServerSeasonSelection(listOf(season(0), season(1), season(2))) {
            queried += it.seasonNumber
            listOf(episode(it.seasonNumber!!, 1, played = it.seasonNumber == 1))
        }
        assertEquals(listOf(1, 2), queried.sortedBy { it })
        assertEquals("season-2", selection?.season?.itemId)
    }

    @Test
    fun explicitSpecialsSeasonCanStillResume() = runBlocking {
        val selection = loadMediaServerSeasonSelection(listOf(season(0))) {
            listOf(episode(0, 1, played = true), episode(0, 2, resumeMs = 60_000L))
        }
        assertEquals("season-0", selection?.season?.itemId)
        assertEquals("s0e2", selectedEpisode(selection))
    }

    @Test
    fun emptySeasonDoesNotHideLaterEpisodes() = runBlocking {
        val selection = loadMediaServerSeasonSelection(listOf(season(1), season(2))) {
            if (it.seasonNumber == 1) emptyList() else listOf(episode(2, 1))
        }
        assertEquals("s2e1", selectedEpisode(selection))
    }

    @Test
    fun emptyEpisodesKeepFirstSeasonWithoutPlaybackTarget() = runBlocking {
        val selection = loadMediaServerSeasonSelection(listOf(season(1), season(2))) { emptyList() }
        assertEquals("season-1", selection?.season?.itemId)
        assertNull(selectedEpisode(selection))
    }

    @Test
    fun emptySeasonsDoNotQueryEpisodes() = runBlocking {
        assertNull(loadMediaServerSeasonSelection(emptyList()) { error("没有季时不应发起查询") })
    }

    @Test
    fun episodeQueriesUseBoundedConcurrency() = runBlocking {
        val active = AtomicInteger()
        val maxActive = AtomicInteger()
        val selection = loadMediaServerSeasonSelection((1..12).map { season(it) }) {
            val count = active.incrementAndGet()
            maxActive.updateAndGet { previous -> maxOf(previous, count) }
            try {
                delay(10)
                listOf(episode(it.seasonNumber!!, 1))
            } finally {
                active.decrementAndGet()
            }
        }
        assertTrue(maxActive.get() in 2..4)
        assertEquals(0, active.get())
        assertEquals("season-1", selection?.season?.itemId)
    }

    @Test
    fun leavingPageCancelsEpisodeQueries() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val active = AtomicInteger()
        val job = launch {
            loadMediaServerSeasonSelection((1..8).map { season(it) }) {
                active.incrementAndGet()
                started.complete(Unit)
                try {
                    awaitCancellation()
                } finally {
                    active.decrementAndGet()
                }
            }
        }
        started.await()
        job.cancelAndJoin()
        assertEquals(0, active.get())
    }
}
