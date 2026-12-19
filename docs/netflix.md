# Netflix Store app and Edge companion

Zen shares Firefox source but does not inherit its Widevine license. [Zen documents its Windows/macOS DRM limitation](https://docs.zen-browser.app/faq#why-cant-zen-browser-play-drm-protected-content); Bedside Remote cannot grant that license.

The installed Netflix package `4DF9E0F8.Netflix` version 7.0.8.0 declares `Microsoft.MicrosoftEdge.Stable` as its host and a PWA application in its package manifest. [Netflix confirms its Windows app requires Edge](https://help.netflix.com/en/node/23931). [Microsoft documents extensions in PWA windows](https://learn.microsoft.com/microsoft-edge/progressive-web-apps/ux). Integration uses Edge; it does not modify a Netflix executable.

## Setup

1. Start Bedside Remote Setup and select **Microsoft Edge** for the Windows Netflix app and **Zen** if you use it for YouTube. If Edge is not offered because approval is pending, there is no supported Edge add-on for that build. The PC remote still works independently.
2. Finish Setup. It opens the certified listing in **Microsoft Edge itself**, not the Windows default browser. If Setup finds the Netflix Store PWA under Edge's Default profile, it opens the listing there. Choose **Get** and **Add extension** in the profile that hosts Netflix (Edge 148+). No Developer mode or extension ZIP is needed. A link clicked outside Setup can open your default browser; if needed, paste the address into Edge itself.
3. The toolbar popup should say **Windows agent connected**. If registration is missing, run the browser integration repair script with **-Browser Edge** in your normal PowerShell after installing the store-enabled agent.
4. Close/reopen the Netflix Store app to load the extension in a fresh document. Sign in yourself if required and start a title. Select Netflix on the phone if several players exist. Bedside Remote never requests Netflix credentials.


The Edge MV3 service worker shares the public-DOM/HTML-media adapter and uses callback responses for asynchronous messages. The host accepts only the fixed Edge origin and an optional numeric parent handle. See the [maintainer submission checklist](edge-addons.md) for availability and release gates.

## Confirmed connection repair

On 2026-10-19 the user initially saw a brief connected indication followed by `Specified native messaging host not found`. Registration checks and rewrites in the tooling context did not establish a lasting browser connection. Running `scripts/repair-browser-integration.ps1 -Browser Edge` from the user's ordinary, non-administrator PowerShell restored the connection, as confirmed by the user. Process inspection also found the installed native executable launched with the exact allowed Edge origin. The reason the execution contexts observed different behavior remains unisolated. This confirms the browser-to-Windows connection, not Netflix playback or remote controls.

## Validation limits

The user subsequently confirmed Home preview metadata and pause control, but entering an episode removed the player from both extension and Android while the actual Edge player continued. Route recovery now requests a new snapshot, verifies the current document instance and retains the selected tab; the Netflix adapter prefers the watch player's video over a retained preview. Initial local tests still used an older extension loaded from Documents while updates had been copied elsewhere. After updating that actual loaded directory, the user confirmed that the episode player and metadata appeared in both extension and Android. This validates that partial path, not every control.

The same observation identified concatenated series/episode text and an audio/subtitle menu that opened but returned a false failure and would not close. The user confirmed the title spacing correction. Shared-menu fixtures and a hover-controller exit fallback pass, but the real menu still reports failure; its identifiers have not been confirmed. Failed commands now include only bounded public control identifiers for future diagnosis. Android exposes one combined button in the updated APK. The user deferred further Edge/Netflix physical testing on 2026-10-19; this remaining menu issue does not block the separately requested remote/trackpad/pairing/launcher release.

The Android D-pad offers browser focus navigation and Windows keyboard mode when a browser session is selected. Browser arrows select visible controls/cards by position; OK activates the focused item. The focus outline identifies the selection. This uses public DOM focus/click behavior; unavailable targets and gesture restrictions remain explicit errors.

Fixtures cover available controls and observable state changes. Packaging checks verify identity/permissions; native integration tests cover exact-origin admission and framed stdio. Real Store-app playback, profile/extension loading, metadata, play/pause/seek, intro/recap/episode controls and audio/subtitle access still require the user's session. Builds do not establish DRM, account or autoplay compatibility. Universal controls remain available. Never bypass protections or enable debugging in the user's authenticated profile.

## Persistent controls after remote playback

Browser directional navigation keeps DOM focus on the selected control. When a Netflix contextual Play command resumes the same video, or a contextual fullscreen exit completes while that video is playing, the adapter now releases focus owned by Bedside navigation inside the player. It leaves user focus, paused playback and the audio/subtitle menu alone. This lets Netflix decide when to dismiss its controls through normal player behavior.

The fixture reproduces retained extension focus and verifies its release. The cause of the persistent overlay in the live Edge/PWA session is still unconfirmed. Validate windowed and fullscreen playback with the physical pointer both over the controls and away from them, and compare Windows media keys with contextual commands. Check that intentional overlays remain usable. No styles or player internals are modified.
