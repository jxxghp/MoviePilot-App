package com.moviepilot.feature.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证更新提示只有实际前台展示才推进水位，且手动、后台与旧回调不互相覆盖。 */
class AppUpdatePromptQueueTest {
    private val release = AppReleaseInfo("2.1.3", "notes", "", "", "", "")

    @Test fun automaticEnqueueDoesNotRecordPresentation() {
        val queue = AppUpdatePromptQueue()
        var shown = 0
        assertTrue(queue.request(release = release, onShown = { shown++ }))
        assertEquals(0, shown)
        assertEquals(release, queue.pending.value?.release)
    }

    @Test fun watermarkIsAcknowledgedOnlyOncePerVisiblePrompt() {
        val queue = AppUpdatePromptQueue()
        var shown = 0
        queue.request(release = release, onShown = { shown++ })
        val id = queue.pending.value!!.id
        assertTrue(queue.markShown(id))
        assertTrue(queue.markShown(id))
        assertEquals(1, shown)
    }

    @Test fun disablingBeforeShowPreventsLatePromptAndAcknowledgment() {
        val queue = AppUpdatePromptQueue()
        var enabled = true
        var shown = false
        queue.request(release = release, isAllowed = { enabled }, onShown = { shown = true })
        val id = queue.pending.value!!.id
        enabled = false
        assertFalse(queue.isAllowed(id))
        assertFalse(queue.markShown(id))
        assertFalse(shown)
        queue.dismiss(id)
        assertNull(queue.pending.value)
    }

    @Test fun disabledAutomaticRequestDoesNotOccupySlot() {
        val queue = AppUpdatePromptQueue()
        assertFalse(queue.request(release = release, isAllowed = { false }))
        assertNull(queue.pending.value)
    }

    @Test fun duplicateVersionKeepsIdentityAndAcknowledgesBothValidRequests() {
        val queue = AppUpdatePromptQueue()
        var first = 0
        var second = 0
        queue.request(release = release, onShown = { first++ })
        val id = queue.pending.value!!.id
        assertTrue(queue.request(release = release, onShown = { second++ }))
        assertEquals(id, queue.pending.value?.id)
        queue.markShown(id)
        assertEquals(1, first)
        assertEquals(1, second)
    }

    @Test fun automaticMergingIntoShownManualAcknowledgesWithoutAnotherDialog() {
        val queue = AppUpdatePromptQueue()
        var shown = 0
        queue.request(release = release, manual = true)
        val id = queue.pending.value!!.id
        queue.markShown(id)
        queue.request(release = release, onShown = { shown++ })
        assertEquals(id, queue.pending.value!!.id)
        assertEquals(1, shown)
        queue.markShown(id)
        assertEquals(1, shown)
        queue.dismiss(id)
        assertNull(queue.pending.value)
    }

    @Test fun newGenerationRevivesUnshownSameVersionWithoutAcknowledgingStaleRequest() {
        val queue = AppUpdatePromptQueue()
        var enabled = true
        var staleShown = 0
        var newShown = 0
        queue.request(release = release, isAllowed = { enabled }, onShown = { staleShown++ })
        val id = queue.pending.value!!.id
        enabled = false
        queue.request(release = release, onShown = { newShown++ })
        assertEquals(id, queue.pending.value!!.id)
        assertTrue(queue.isAllowed(id))
        assertTrue(queue.markShown(id))
        assertEquals(0, staleShown)
        assertEquals(1, newShown)
    }

    @Test fun queuedSameVersionKeepsNewGenerationGuardAndAcknowledgment() {
        val queue = AppUpdatePromptQueue()
        var enabled = true
        var staleShown = 0
        var newShown = 0
        queue.request(message = "checking")
        val current = queue.pending.value!!.id
        queue.request(release = release, isAllowed = { enabled }, onShown = { staleShown++ })
        val newer = release.copy(version = "2.1.4")
        queue.request(release = newer, isAllowed = { enabled }, onShown = { staleShown++ })
        enabled = false
        queue.request(release = newer, onShown = { newShown++ })
        queue.dismiss(current)
        assertEquals(newer, queue.pending.value!!.release)
        assertTrue(queue.markShown(queue.pending.value!!.id))
        assertEquals(0, staleShown)
        assertEquals(1, newShown)
    }

    @Test fun newerManualResultWaitsWithoutReplacingInFlightWindow() {
        val queue = AppUpdatePromptQueue()
        queue.request(release = release)
        val activeId = queue.pending.value!!.id
        assertTrue(queue.request(release = release.copy(version = "2.1.4"), manual = true))
        assertEquals(release.version, queue.pending.value?.release?.version)
        queue.dismiss(activeId)
        assertEquals("2.1.4", queue.pending.value?.release?.version)
        assertNotEquals(activeId, queue.pending.value!!.id)
    }

    @Test fun staleDismissAndShowCannotAffectNewRequest() {
        val queue = AppUpdatePromptQueue()
        queue.request(release = release)
        val stale = queue.pending.value!!.id
        queue.dismiss(stale)
        queue.request(release = release)
        val current = queue.pending.value!!.id
        assertNotEquals(stale, current)
        queue.dismiss(stale)
        assertEquals(current, queue.pending.value?.id)
        assertFalse(queue.markShown(stale))
        assertTrue(queue.markShown(current))
    }

    @Test fun manualCanReopenVersionAfterLaterWithoutAutomaticWatermark() {
        val queue = AppUpdatePromptQueue()
        queue.request(release = release)
        queue.dismiss(queue.pending.value!!.id)
        assertTrue(queue.request(release = release, manual = true))
        assertEquals(release, queue.pending.value?.release)
    }

    @Test fun explicitManualUpgradesPendingAutomaticWithoutChangingDownloadIdentity() {
        val queue = AppUpdatePromptQueue()
        var enabled = true
        queue.request(release = release, isAllowed = { enabled })
        val id = queue.pending.value!!.id
        enabled = false
        assertTrue(queue.request(release = release, manual = true))
        assertEquals(id, queue.pending.value?.id)
        assertTrue(queue.isAllowed(id))
    }

    @Test fun messageAndUpdateWaitRatherThanReplaceOrDropEachOther() {
        val queue = AppUpdatePromptQueue()
        queue.request(release = release)
        val activeId = queue.pending.value!!.id
        assertTrue(queue.request(message = "offline"))
        assertEquals(activeId, queue.pending.value!!.id)
        queue.dismiss(activeId)
        assertEquals("offline", queue.pending.value?.message)
        assertTrue(queue.request(release = release, manual = true))
        queue.dismiss(queue.pending.value!!.id)
        assertEquals(release, queue.pending.value?.release)
    }

    @Test fun queuedAutomaticIsRevalidatedBeforePromotion() {
        val queue = AppUpdatePromptQueue()
        var enabled = true
        var shown = 0
        queue.request(message = "checking")
        queue.request(release = release, isAllowed = { enabled }, onShown = { shown++ })
        enabled = false
        queue.dismiss(queue.pending.value!!.id)
        assertNull(queue.pending.value)
        assertEquals(0, shown)
    }

    @Test fun waitingVersionsCoalesceToNewestWithoutRepeatedWindows() {
        val queue = AppUpdatePromptQueue()
        queue.request(message = "checking")
        queue.request(release = release.copy(version = "2.1.4"), manual = true)
        queue.request(release = release.copy(version = "2.1.5"), manual = true)
        queue.request(release = release.copy(version = "2.1.4"), manual = true)
        queue.dismiss(queue.pending.value!!.id)
        assertEquals("2.1.5", queue.pending.value?.release?.version)
        queue.dismiss(queue.pending.value!!.id)
        assertNull(queue.pending.value)
    }

    @Test fun shownWindowRemainsAcknowledgedWhenAutomaticQueryNoLongerAllowed() {
        val queue = AppUpdatePromptQueue()
        var enabled = true
        queue.request(release = release, isAllowed = { enabled })
        val id = queue.pending.value!!.id
        assertTrue(queue.markShown(id))
        enabled = false
        assertTrue(queue.markShown(id))
    }

    @Test fun markingEmptyQueueHasNoEffect() {
        val queue = AppUpdatePromptQueue()
        assertFalse(queue.markShown(1))
        assertFalse(queue.isAllowed(1))
    }
}
