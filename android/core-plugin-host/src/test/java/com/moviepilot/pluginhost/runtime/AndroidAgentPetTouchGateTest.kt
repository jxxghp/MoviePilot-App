package com.moviepilot.pluginhost.runtime

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidAgentPetTouchGateTest {
    @Test
    fun hiddenPluginDetailNeverAcceptsAssistantTouches() {
        assertFalse(
            isAgentPetTouchInteractive(
                isVisible = false,
                panelOpen = false,
                isMounted = true,
            ),
        )
    }

    @Test
    fun visibleMountedAssistantAcceptsTouchesOnlyWhenPanelIsClosed() {
        assertTrue(
            isAgentPetTouchInteractive(
                isVisible = true,
                panelOpen = false,
                isMounted = true,
            ),
        )
        assertFalse(
            isAgentPetTouchInteractive(
                isVisible = true,
                panelOpen = true,
                isMounted = true,
            ),
        )
        assertFalse(
            isAgentPetTouchInteractive(
                isVisible = true,
                panelOpen = false,
                isMounted = false,
            ),
        )
    }

    @Test
    fun everyHiddenPanelAndMountCombinationUsesHostTouchPolicy() {
        for (visible in listOf(false, true)) {
            for (panelOpen in listOf(false, true)) {
                for (mounted in listOf(false, true)) {
                    val interactive = isAgentPetTouchInteractive(visible, panelOpen, mounted)
                    val expected = visible && !panelOpen && mounted
                    org.junit.Assert.assertEquals(
                        "visible=$visible, panelOpen=$panelOpen, mounted=$mounted",
                        expected,
                        interactive,
                    )
                    org.junit.Assert.assertEquals(
                        expected,
                        shouldForceCaptureAgentPetTouches(interactive, isInteracting = true),
                    )
                }
            }
        }
    }

    @Test
    fun firstAnchorMayBeCachedBeforeMountButCannotEnableTouch() {
        assertTrue(shouldAcceptAgentPetAnchor(isVisible = true, panelOpen = false))
        assertFalse(isAgentPetTouchInteractive(isVisible = true, panelOpen = false, isMounted = false))
        assertTrue(isAgentPetTouchInteractive(isVisible = true, panelOpen = false, isMounted = true))
    }

    @Test
    fun hiddenOrPanelOpenAssistantRejectsLateAnchorUpdates() {
        assertFalse(shouldAcceptAgentPetAnchor(isVisible = false, panelOpen = false))
        assertFalse(shouldAcceptAgentPetAnchor(isVisible = false, panelOpen = true))
        assertFalse(shouldAcceptAgentPetAnchor(isVisible = true, panelOpen = true))
    }

    @Test
    fun forceCaptureIsDisabledWheneverAssistantIsNotInteractive() {
        assertFalse(shouldForceCaptureAgentPetTouches(isInteractive = false, isInteracting = true))
        assertFalse(shouldForceCaptureAgentPetTouches(isInteractive = true, isInteracting = false))
        assertTrue(shouldForceCaptureAgentPetTouches(isInteractive = true, isInteracting = true))
    }

    @Test
    fun floatingAssistantAndPetSwitchRequireBackendAgentEnable() {
        assertFalse(shouldAllowFloatingAgentAssistant(agentEnabled = false, agentEntryHidden = false))
        assertFalse(shouldAllowFloatingAgentAssistant(agentEnabled = false, agentEntryHidden = true))
        assertFalse(shouldAllowFloatingAgentAssistant(agentEnabled = true, agentEntryHidden = true))
        assertTrue(shouldAllowFloatingAgentAssistant(agentEnabled = true, agentEntryHidden = false))
    }

    @Test
    fun localMascotToggleCannotRenderOverlayWhenBackendAgentDisabled() {
        assertFalse(
            shouldRenderFloatingAgentAssistant(
                agentEnabled = false,
                agentEntryHidden = false,
                userToggleEnabled = true,
            ),
        )
        assertFalse(
            shouldRenderFloatingAgentAssistant(
                agentEnabled = true,
                agentEntryHidden = true,
                userToggleEnabled = true,
            ),
        )
        assertFalse(
            shouldRenderFloatingAgentAssistant(
                agentEnabled = true,
                agentEntryHidden = false,
                userToggleEnabled = false,
            ),
        )
        assertTrue(
            shouldRenderFloatingAgentAssistant(
                agentEnabled = true,
                agentEntryHidden = false,
                userToggleEnabled = true,
            ),
        )
    }
}
