package com.bedside.remote

import org.junit.Assert.*
import org.junit.Test

class PresentationMotionTest {
    private val eligible =
        PresentationMotion(
            visible = true,
            connected = true,
            ambientEnabled = true,
            systemAnimations = true,
            powerSaving = false,
            reducedMotion = false,
            modalOrTyping = false,
            interacting = false,
        )

    @Test
    fun reflectionOnlyExistsOnVisibleConnectedIdleRemote() {
        assertTrue(eligible.ambient)
        assertTrue(eligible.contextCue)
        for (blocked in
            listOf(
                eligible.copy(visible = false),
                eligible.copy(connected = false),
                eligible.copy(systemAnimations = false),
                eligible.copy(powerSaving = true),
                eligible.copy(reducedMotion = true),
                eligible.copy(modalOrTyping = true),
                eligible.copy(interacting = true),
            )) {
            assertFalse(blocked.ambient)
            assertFalse(blocked.contextCue)
        }
    }

    @Test
    fun localAmbientPreferenceDoesNotDisableOneShotContextCue() {
        val optedOut = eligible.copy(ambientEnabled = false)
        assertFalse(optedOut.ambient)
        assertTrue(optedOut.contextCue)
    }

    @Test
    fun onlyFocusedExplicitPlaybackOrItsScopedDialogHoldsBrowserSurface() {
        val visible =
            BrowserSurfacePresentation(true, false, false, false, false, false, true, false)
        assertTrue(visible.requestsBrowser)
        for (blocked in
            listOf(
                visible.copy(playback = false),
                visible.copy(editing = true),
                visible.copy(apps = true),
                visible.copy(options = true),
                visible.copy(remoteFocused = false),
                visible.copy(secondary = true),
                visible.copy(secondary = true, scopedBrowser = true),
            )) {
            assertFalse(blocked.requestsBrowser)
        }
        val focusedScoped =
            visible.copy(
                secondary = true,
                scopedBrowser = true,
                remoteFocused = false,
                scopedDialogFocused = true,
            )
        assertTrue(focusedScoped.requestsBrowser)
        assertFalse(focusedScoped.copy(scopedDialogFocused = false).requestsBrowser)
        assertFalse(focusedScoped.copy(scopedBrowser = false).requestsBrowser)
    }

    @Test
    fun asynchronousWindowFocusHandoffDoesNotKeepBrowserSurfaceRequested() {
        val home = BrowserSurfacePresentation(false, false, false, false, false, false, true, false)
        val selector = home.copy(apps = true, remoteFocused = false)
        val closingSelector = selector.copy(apps = false, playback = true)
        assertFalse(home.requestsBrowser)
        assertFalse(selector.requestsBrowser)
        // Closing the modal and selecting a playback surface is not focus.
        assertFalse(closingSelector.requestsBrowser)
        val focusedPlayback = closingSelector.copy(remoteFocused = true)
        assertTrue(focusedPlayback.requestsBrowser)
        val openingNavigation =
            focusedPlayback.copy(secondary = true, scopedBrowser = true, remoteFocused = false)
        assertFalse(openingNavigation.requestsBrowser)
        val focusedNavigation = openingNavigation.copy(scopedDialogFocused = true)
        assertTrue(focusedNavigation.requestsBrowser)
        assertFalse(focusedNavigation.copy(scopedBrowser = false).requestsBrowser)
        assertFalse(focusedNavigation.copy(scopedDialogFocused = false).requestsBrowser)
        assertFalse(
            focusedNavigation.copy(secondary = false, scopedDialogFocused = false).requestsBrowser
        )
        assertTrue(focusedPlayback.requestsBrowser)
    }

    @Test
    fun seekRequiresAdvertisedCapabilityAndPositiveFiniteDuration() {
        assertTrue(browserSeekAvailable(listOf("seek"), 120.0))
        assertFalse(browserSeekAvailable(listOf("playPause"), 120.0))
        for (invalid in listOf(0.0, -1.0, Double.NaN, Double.POSITIVE_INFINITY, Double.MAX_VALUE)) {
            assertFalse(browserSeekAvailable(listOf("seek"), invalid))
        }
    }
}
