package com.bedside.remote

/** Pure presentation policy. It never observes or commands a remote target. */
internal data class PresentationMotion(
    val visible: Boolean,
    val connected: Boolean,
    val ambientEnabled: Boolean,
    val systemAnimations: Boolean,
    val powerSaving: Boolean,
    val reducedMotion: Boolean,
    val modalOrTyping: Boolean,
    val interacting: Boolean,
) {
    val contextCue: Boolean
        get() =
            visible &&
                connected &&
                systemAnimations &&
                !powerSaving &&
                !reducedMotion &&
                !modalOrTyping &&
                !interacting

    val ambient: Boolean
        get() = contextCue && ambientEnabled
}

/** UI visibility gate, not permission to send; the transport validates the actual lease. */
internal data class BrowserSurfacePresentation(
    val playback: Boolean,
    val editing: Boolean,
    val apps: Boolean,
    val options: Boolean,
    val secondary: Boolean,
    val scopedBrowser: Boolean,
    val remoteFocused: Boolean,
    val scopedDialogFocused: Boolean,
) {
    val requestsBrowser: Boolean
        get() =
            playback &&
                !editing &&
                !apps &&
                !options &&
                if (secondary) scopedBrowser && scopedDialogFocused else remoteFocused
}

/** No slider or relative action for a missing capability or invalid usable range. */
internal fun browserSeekAvailable(capabilities: List<String>, duration: Double): Boolean =
    "seek" in capabilities && duration.isFinite() && duration > 0 && duration <= Float.MAX_VALUE
