# Netflix Store app and Edge companion

Zen shares Firefox source but does not inherit its Widevine license. [Zen documents its Windows/macOS DRM limitation](https://docs.zen-browser.app/faq#why-cant-zen-browser-play-drm-protected-content); Bedside Remote cannot grant that license.

The installed Netflix package `4DF9E0F8.Netflix` version 7.0.8.0 declares `Microsoft.MicrosoftEdge.Stable` as its host and a PWA application in its package manifest. [Netflix confirms its Windows app requires Edge](https://help.netflix.com/en/node/23931). [Microsoft documents extensions in PWA windows](https://learn.microsoft.com/microsoft-edge/progressive-web-apps/ux). Integration uses Edge; it does not modify a Netflix executable.

## Setup

1. Run the new Windows Setup and select **Edge** alongside Zen or Firefox if needed. The installer upgrades the native executable and both per-user registration manifests; older installers only recognize the development ID.
2. On the final page choose **Open selected browser add-ons**. Edge opens the [official unlisted Edge Add-ons listing](https://microsoftedge.microsoft.com/addons/detail/njonmppkkahpicnhbalebjbfngjfbcli) in the Default profile hosting the inspected Netflix PWA. Choose **Get** and approve Edge's installation prompt. If Netflix uses another Edge profile, install the same official listing in that profile. Setup does not change the default browser or any browser policy.
3. Verify Store extension ID `njonmppkkahpicnhbalebjbfngjfbcli` (published version 0.6.1). Remove a previous unpacked copy with ID `lggdbmfkngfahhnmmibhmefgfgkgngkf` after the Store copy works, to avoid duplicate player sessions. Developer mode is not needed. Edge 148+ is required. Permissions remain limited to the existing official player hosts, Native Messaging and reconnect alarms.
4. The toolbar popup should say **Windows agent connected**. If registration is missing, run the new matching `./scripts/repair-browser-integration.ps1 -Browser Edge` in your normal PowerShell after updating the agent.
5. Close/reopen the Netflix Store app to load the extension in a fresh document. Sign in yourself if required and start a title. Select Netflix on the phone if several players exist. Bedside Remote never requests Netflix credentials.

The Edge MV3 service worker shares the public-DOM/HTML-media adapter and uses callback responses for asynchronous messages. The host allows the exact Store origin and the previous fixed development origin for migration/contributor compatibility, with an optional numeric parent-window argument. Store builds are signed by Microsoft; the release ZIP remains a separate unpacked contributor artifact, not the normal installation path.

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

## Absolute timeline seeking

On December 23, 2026 the user confirmed real iPhone pause and 10-second
seeking in the Edge Store app, but dragging to an arbitrary time could
fail during playback or return a nonresponsive-player error while paused.
The shared media adapter directly assigned `HTMLMediaElement.currentTime`
for every seek and acknowledged without verifying the result. The content
listener also awaited a state relay before acknowledging the command.

Netflix now keeps the working nearby playing seek path and routes
larger or paused seeks through the watch player's visible timeline
(public DOM controls only). It waits for the selected video to reach the
requested time, preserves pause state, and rejects unavailable controls,
media errors, and replaced players or media sources without retrying a
submitted jump. Except for an already-satisfied sub-quarter-second target,
position confirmation also requires observed movement towards the target
beyond ordinary playback. This prevents a nearby no-op from passing the
position tolerance, without requiring an exact unquantized timeline value. Coarse playing-clock
samples alone are not jumps, and a failed submitted seek restores pause
only on the unchanged source. A requested end-of-video landing may
legitimately stop playing without being treated as an action failure.
The Netflix seek response has a bounded 12-second transport budget,
including up to eight seconds to confirm a long seek; ordinary commands
keep their existing timeout. State publication cannot block the confirmed
seek acknowledgement.

Custom timelines use the nearest mouse coordinate the browser can deliver
inside the selected bar rather than always rounding down on Chromium.
The normal confirmation tolerance, pause preservation, and one-attempt
policy still apply; a timeline unable to reach the requested position
does not report success.

Regression fixtures cover far jumps in both playback states, the native
range and custom timeline, controls initially hidden, an unrelated volume
slider, short seeks, playback state preservation, unavailable timelines,
route or source changes, small forward/backward jumps and quantized
positions, incremental media samples, no-op timelines and ordinary playback
drift at different playback rates and clock sampling granularities, pause
restoration on failure, source replacement without accidental pause, an
explicit end-of-video target, and a stalled
state relay. These are synthetic browser
tests, not confirmation of the live Netflix timeline implementation.
Re-test an arbitrary forward and backward jump while playing and paused
in the real Edge Store app after the updated companion is installed.

## Relative ten-second commands

The phone previously turned its last progress snapshot into an absolute
request. The existing nearby-playing branch admitted only targets within
12 seconds of the actual media time. For example, a snapshot at 100 s
when the player has reached 103.5 s requests 90 s for Back and 110 s for
Forward: the former is unexpectedly routed to the far-seek timeline;
the latter only moves 6.5 s. A three-second guarded sample deadline does
not eliminate the gap.

The optional compatible relative intent uses explicit fixed +/-10 s
commands, a content-proved current route, and the live position at
dispatch. Paused stepping waits for the selected visible public timeline
(or reports it unavailable without a raw fallback). Absolute position
requests are still absolute. No extra browser permissions, private
player API, media-source transmission, or automatic fallback/retry is
introduced. Synthetic checks exercise the clock, hidden controls,
endpoint limits, changed routes, mixed peers and duplicate requests.
Physical iPhone/Android and certified Edge Netflix PWA acceptance is
still required; the source fix does not establish the cause of D7375
or connection loss.

An exact step has its own negotiated readiness generation. A second visible
video, loss of eligibility, replacement or disconnect retires it; the ordinary
absolute controls and legacy v1 ticket do not change merely because step
readiness changes. A delayed reveal or acknowledgement for a retired generation
fails without replay. On a coarse paused timeline, if the nearest legal
pointer/range position cannot represent the intended step within the existing
landing tolerance, the operation reports unavailable **before** dispatching.
