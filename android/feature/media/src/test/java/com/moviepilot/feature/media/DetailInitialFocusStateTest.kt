package com.moviepilot.feature.media

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 纯策略回归不冒充 Compose 焦点树或 TV 设备验收。 */
class DetailInitialFocusStateTest {
    private val entered = DetailInitialFocusState().onPageFocus(true)

    @Test fun initialUnfocusedCallbackKeepsRequestPending() {
        assertTrue(DetailInitialFocusState().onPageFocus(false).pending)
    }

    @Test fun firstPageEntryKeepsRequestPending() {
        assertTrue(entered.pending)
        assertTrue(entered.entered)
    }

    @Test fun readyFocusedActivePageCanSelectPrimary() {
        assertTrue(entered.shouldFocus(true, false, true, true))
    }

    @Test fun delayedDataMustWait() {
        assertFalse(entered.shouldFocus(true, false, false, true))
    }

    @Test fun inactiveRouteCannotRequestFocus() {
        assertFalse(entered.shouldFocus(false, false, true, true))
    }

    @Test fun popupPreventsRequest() {
        assertFalse(entered.shouldFocus(true, true, true, true))
    }

    @Test fun outsideFocusCannotBeStolen() {
        assertFalse(entered.shouldFocus(true, false, true, false))
    }

    @Test fun userNavigationCancelsLateAutomaticSelection() {
        val moved = entered.finish()
        assertFalse(moved.pending)
        assertFalse(moved.shouldFocus(true, false, true, true))
    }

    @Test fun leavingAndReturningDoesNotResetInitialSelection() {
        val returned = entered.onPageFocus(false).onPageFocus(true)
        assertTrue(returned.entered)
        assertFalse(returned.shouldFocus(true, false, true, true))
    }

    @Test fun refreshCannotRestartFinishedSelection() {
        val completed = entered.finish()
        assertFalse(completed.shouldFocus(true, false, false, true))
        assertFalse(completed.shouldFocus(true, false, true, true))
    }

    @Test fun leavingInitialPageCancelsBeforeDataArrives() {
        assertFalse(entered.onPageFocus(false).pending)
    }

    @Test fun restoredCompletedStateStaysCompleted() {
        val restored = DetailInitialFocusState(pending = false, entered = true).onPageFocus(true)
        assertFalse(restored.shouldFocus(true, false, true, true))
    }
}
