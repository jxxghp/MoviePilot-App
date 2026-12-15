package com.moviepilot.designsystem

import org.junit.Assert.assertEquals
import org.junit.Test

/** 验证页面保活和转场期间不会把后台卡片交给舞台。 */
class PetCardEdgesTest {
    @Test fun switchPagesWithoutNewLayout() {
        val window = Any()
        fun ids(page: String) = PetCardEdges.snapshot(window, page, intArrayOf(0, 0), 2f).map { it.first() }
        try {
            PetCardEdges.update(1L, PetCardEdges.Edge(window, "mine", 0f, 200f, 400f))
            PetCardEdges.update(2L, PetCardEdges.Edge(window, "more", 0f, 200f, 400f))
            PetCardEdges.update(3L, PetCardEdges.Edge(Any(), "more", 0f, 200f, 400f))
            assertEquals(listOf(1L), ids("mine"))
            assertEquals(listOf(2L), ids("more"))
            assertEquals(emptyList<Number>(), ids("settings"))
            PetCardEdges.update(4L, PetCardEdges.Edge(window, "settings", 0f, 200f, 400f))
            assertEquals(listOf(4L), ids("settings"))
            assertEquals(listOf(2L), ids("more"))
        } finally {
            for (id in 1L..4L) PetCardEdges.update(id, null)
        }
    }
}
