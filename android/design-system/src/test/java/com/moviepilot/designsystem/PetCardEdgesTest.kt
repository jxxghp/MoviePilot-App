package com.moviepilot.designsystem

import org.junit.Assert.assertEquals
import org.junit.Test

/** 验证舞台收到前台卡片的可见范围，且页面保活和转场时不会混入后台卡片。 */
class PetCardEdgesTest {
    @Test fun exportVisibleCardBoundsInStageCoordinates() {
        val window = Any()
        try {
            PetCardEdges.update(1L, PetCardEdges.Edge(window, "mine", 40f, 1260f, 716f, 240f))
            val rows = PetCardEdges.snapshot(window, "mine", intArrayOf(8, 40), 2f)
            assertEquals(listOf<Number>(1L, 16f, 610f, 358f, 120f), rows.single())
        } finally {
            PetCardEdges.update(1L, null)
        }
    }

    @Test fun switchPagesWithoutNewLayout() {
        val window = Any()
        fun ids(page: String) = PetCardEdges.snapshot(window, page, intArrayOf(0, 0), 2f).map { it.first() }
        try {
            PetCardEdges.update(1L, PetCardEdges.Edge(window, "mine", 0f, 200f, 400f, 240f))
            PetCardEdges.update(2L, PetCardEdges.Edge(window, "more", 0f, 200f, 400f, 240f))
            PetCardEdges.update(3L, PetCardEdges.Edge(Any(), "more", 0f, 200f, 400f, 240f))
            assertEquals(listOf(1L), ids("mine"))
            assertEquals(listOf(2L), ids("more"))
            assertEquals(emptyList<Number>(), ids("settings"))
            PetCardEdges.update(4L, PetCardEdges.Edge(window, "settings", 0f, 200f, 400f, 240f))
            assertEquals(listOf(4L), ids("settings"))
            assertEquals(listOf(2L), ids("more"))
        } finally {
            for (id in 1L..4L) PetCardEdges.update(id, null)
        }
    }
}
