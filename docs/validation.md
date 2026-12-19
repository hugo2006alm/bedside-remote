# Validation

## Windows browser controls and Edge Add-ons — December 2026

On Windows, seven focused adapter and background regressions failed against
`v0.6.0-alpha.1` and passed on this branch. They include queued YouTube autoplay
turning into a pause, targeting a retained Short, advertising a caption control
that cannot confirm its state, accepting a Netflix skip when the video merely
played on, an ignored seek and an audio/language menu outside the player.

The [real-browser harness](../browser-extension/tests/browser-acceptance/README.md)
uses disposable profiles and real HTML video. Both YouTube and Netflix **fixtures**
passed in Microsoft Edge 159.0.4402.55 and Zen 1.19.3b. On the public YouTube
watch page in Edge, the adapter also paused, resumed, sought and toggled captions
on and off. On Zen, the public watch and embed probes could not start playback
in the disposable browser: live YouTube control in Zen remains unverified.
The source adapter is the code exercised there; neither this test
nor the fixture is an installation test for a signed Edge Add-ons release.

The installer routing smoke compiles and runs the same Inno Setup handoff
functions against local executable recorders. With Zen still the HTTPS default,
the registered-browser paths received separate requests: the Edge store address
went only to `msedge.exe`, with `--profile-directory=Default` when testing the
Netflix Store PWA profile, and the Mozilla-signed XPI address went only to
`zen.exe`. No browser was started by that smoke test. The additional Windows
launcher checks prefer Netflix's current official `Netflix.App` Store identity,
preserve its older identity and reject lookalikes. Local inspection identified
Netflix 7.0.8.0 as an Edge Stable PWA and located its app resources in the Default
Edge profile without opening account data.

Anonymous Netflix opened the title information page rather than an episode in
both browsers. Actual Netflix control from a paired phone still needs an active
episode in a supported signed-in browser; Zen documents a Windows playback
limitation in its [FAQ](https://docs.zen-browser.app/faq#why-cant-zen-browser-play-drm-protected-content).
No customer browser profile or credentials were used for this matrix. See the
[certification and installation checklist](edge-addons.md) for what must pass
before distributing the Windows update.

## Windows startup preferences — 2026-10-29

Local .NET 10.0.402 Release build and formatting checks pass, with 99 core
checks, 93 Windows integration checks, and 20 release-tooling tests. New checks
exercise all saved startup/minimized combinations, legacy JSON defaults,
startup-only visibility, strict invocation arguments, a real isolated HKCU
registration (including paths with spaces, disabling, and failed-save rollback),
and the actual WPF minimized checkbox with persisted port/startup preservation.
No test changes the user's real login registration or sends desktop input.
The server now starts from application startup independently of window loading,
so a hidden launch still starts TLS, discovery and browser integration.
Full Windows sign-out/reboot acceptance remains a manual check.

Automated checks, integration checks and physical validation are separate evidence. Passing a fixture test or build does not establish streaming compatibility.

## Automated checks

The approved audit corrections and Windows redesign pass 89 Windows core checks, 67 isolated integration checks, 16 Android unit/TLS/WSS tests and 20 release-script tests locally. WPF preview rendering, small/high-DPI work-area checks, formatting, Android lint/build and actionlint pass. Five Compose tests compile; no device/emulator is attached for local execution. Historical CI/device evidence below predates these changes. See [audit remediation](audit-remediation.md) for each finding and its remaining physical or upstream limits.

| Scope | Command / evidence | Result |
| --- | --- | --- |
| Release versioning, artifact safety and APK certificate verification | `node --test scripts/*.test.mjs` | 20 tests passed locally, including signing-provider selection, separate Edge distribution gating, current/legacy apksigner output and rejection of unexpected signing identities. |
| GitHub Actions syntax/expressions | `actionlint` 1.7.12, verified official release checksum | Passed locally. |
| Extension protocol, URL and HTML/media fixtures | `npm run check`, `npm test` | 17 tests passed locally, including Edge identity and asynchronous responses, target synchronization, bounded snapshots, reconnect diagnostics and duplicated YouTube channel labels. |
| Mozilla manifest/package validation and signing | `npm run build`, `npm run lint:extension`, `npm run package`, `npm run sign` | Passed without validator notices/warnings. Mozilla automated screening approved version 0.1.1; CI also returned signed 0.1.2 and 0.1.3 XPIs. Downloaded package identity/version and signature metadata verified. Live Zen evidence is recorded below; this does not establish final human approval by Mozilla. |
| Windows protocol, input validation, queue, pairing and framing | Windows core test executable | 89 checks passed locally, including a long-lived session exceeding 110,000 commands. |
| Windows real transport and native integration | Windows integration executable; `--isolate-native` while the installed agent runs | 67 checks passed locally, including exact browser-origin admission, discovery hints, paced Unicode/layout packets, Caps Lock handling, partial native-delivery cleanup, cancellation, input-busy rejection and responsive browser/queue dispatch during text delivery. The Windows job in run 39132218893 passed 61 checks with the published native executable and offscreen preview, including both browser invocation formats, plus install/upgrade/uninstall and data-preservation smoke tests. |
| Android protocol, shared URLs, discovery selection, local endpoint restrictions and pinned transport | Gradle unit tests | All 16 unit/TLS/WSS/storage loopback tests passed locally. Wrong pin prevents the pairing secret from reaching HTTP. |
| Android build, static checks and signing | `spotlessCheck lint assembleDebug assembleDebugAndroidTest assembleRelease`, `apksigner verify --print-certs` | Passed; lint has no errors. The minified release APK is signed with the persistent RSA-4096 identity and verified against `android/signing-certificate.sha256` in CI and after download. |
| Android native UI | Compose instrumentation tests, Actions API 35 Pixel 6 emulator and initial-screen capture | Both Compose tests passed. The exact signed distribution APK passed a clean install and launch smoke test; its process remained alive, its initial screen was captured and AndroidRuntime reported no crash. Captured APK hash matches the published artifact. |

The three components consume a shared corpus of official YouTube URLs and spoofed/malformed URLs in `contracts/youtube-url-cases.json`. Tests never inject real desktop input into the user's applications.

## Local audit-fix installation

Windows `0.2.1-alpha.1.local` is installed and renders correctly on the current 144-DPI workstation. Its 960 × 1050-pixel window fits the work area, a second launch restores minimized/tray-hidden states, and the pairing dialog opens/closes. Settings, queue, identity and device-file hashes were preserved. A reproduced blank client was resolved with process-local software rendering; no specific GPU-driver cause is claimed. The signed local Android candidate verifies against the pinned distribution certificate but is not installed because no Android device is attached. These local candidates have not been published. See [remediation evidence](audit-remediation.md#installed-local-build).

## Published signing and runtime evidence

[v0.1.1-alpha.1](https://github.com/hugo2006alm/bedside-remote/releases/tag/v0.1.1-alpha.1) was published by [a fully successful pipeline](https://github.com/hugo2006alm/bedside-remote/actions/runs/39112985683). Its manifest records Android and Mozilla signing as complete, Windows Authenticode as missing, and physical acceptance as incomplete. All eight published asset digests match the release checksum file; downloaded APK, XPI, source and metadata hashes were also checked. This remains a development prerelease.

[v0.1.2-alpha.1](https://github.com/hugo2006alm/bedside-remote/releases/tag/v0.1.2-alpha.1) subsequently passed [all pipeline jobs](https://github.com/hugo2006alm/bedside-remote/actions/runs/39116512169), including the Android distribution smoke test and publication. It adds native disconnect diagnostics and channel metadata normalization; the text-delivery changes described below were developed after that release.

[v0.1.3-alpha.1](https://github.com/hugo2006alm/bedside-remote/releases/tag/v0.1.3-alpha.1), source commit `893eb28b4ed41d371c2ac88b3ad525f8507e6d25`, passed [all pipeline jobs](https://github.com/hugo2006alm/bedside-remote/actions/runs/39118164625). All nine published assets match GitHub's SHA-256 digests; the eight entries in `SHA256SUMS.txt` match their downloaded files. The APK matches the pinned persistent signing certificate, and the signed XPI identifies version 0.1.3 with the expected add-on ID. Windows Authenticode and full physical acceptance remain incomplete.

The exact published 0.1.3 Windows setup and Android APK were installed over the earlier versions on the development PC and physical phone. Android reports version code 10 and version name `0.1.3-alpha.1`; Windows reports the same release and source commit. Android reconnected securely without pairing again, and the normal Zen instance launched the updated installed Native Messaging executable. The user then updated the signed extension in Zen; Android displayed the current YouTube title and the channel `Ben Morris` once, without the previously observed duplication.

[v0.1.4-alpha.1](https://github.com/hugo2006alm/bedside-remote/releases/tag/v0.1.4-alpha.1), source commit `537f1c0170543021e256d7eb8592b2913538daf0`, passed [all pipeline jobs](https://github.com/hugo2006alm/bedside-remote/actions/runs/39129805874), including Compose tests and the exact signed distribution APK smoke test. All nine published asset digests and all eight checksum entries were verified after publication. The downloaded APK matches the pinned persistent certificate, and the 0.1.4 XPI has the expected identity and verified signature. The installed Windows setup and APK are byte-for-byte the corresponding published assets; their physical discovery and preserved-pairing results are recorded below. The user's working Zen extension remains 0.1.3. Windows Authenticode and full physical acceptance remain incomplete, so the release stays alpha.

[v0.2.0-alpha.1](https://github.com/hugo2006alm/bedside-remote/releases/tag/v0.2.0-alpha.1), source commit `0b9eae18e185b3b5220612748694030ba3993484`, passed [all pipeline jobs](https://github.com/hugo2006alm/bedside-remote/actions/runs/39132218893), including Compose tests and the exact signed distribution APK launch smoke test. All eleven published asset digests and ten checksum entries were verified after download. The APK matches the pinned persistent certificate; the Mozilla-signed XPI reports version 0.2.0 and the expected add-on ID. The Windows installer and Android APK were installed over the existing versions; Android reports version code 13, and the running Windows agent reports the corresponding source version. No desktop input was sent. Pairing reconnection after this latest upgrade still requires an observation; earlier preserved-pairing evidence remains as recorded above. The exact published Edge package was extracted to a persistent per-user directory for manual loading in the Netflix Default profile. Its real toolbar/native connection and Store-app playback remain untested. Windows signing is not active; SignPath application preparation is not approval or a production signature.

The released Windows installer was also installed on the development PC. The running installed agent served protocol v1 over TLS pinned to its stored certificate and rejected a valid unauthenticated WebSocket handshake with HTTP 401. This test sent no desktop input.

Physical testing on 2026-10-18 used a Nothing A059P running Android 17 (API 37) and the exact signed v0.1.1-alpha.1 APK. Installation, manual LAN pairing with the agent certificate fingerprint and temporary code, explicit approval on Windows, secure connection, and automatic reconnection after force-stop/relaunch passed. Reinstalling the same signed APK preserved pairing and reconnected; version-to-version upgrade was subsequently checked with 0.1.3 above. Light/dark appearance was checked and restored to dark.

Automatic LAN discovery initially showed no nearby PC. Android's NSD diagnostics later confirmed successful discovery/resolution with the Tailscale CGNAT address before the usable Wi-Fi address. The old single-host selection rejected the first address and discarded the service. The correction selects an allowed address on the phone's subnet from all modern NSD results or bounded Windows TXT hints for legacy NSD. Three Android regression tests cover mixed adapters, address rejection, IPv6 and subnet prefixes; two Windows checks cover safe, bounded TXT hints. After installing the CI-built 0.1.4 Windows setup and signed APK (version code 11), the physical phone displayed the PC and its correct Wi-Fi endpoint under Nearby computers. Its existing pairing reconnected securely and YouTube metadata continued through the user's 0.1.3 Zen extension. No desktop input was sent during this discovery test. Legacy Android discovery selection is covered by regression tests, not a physical pre-Android-14 device.

Zen 1.23.3b (Gecko 158.0) initially reported `No such native application com.bedside.remote`. Registry and native-host probes passed from the agent's tooling context, including a temporary headless Zen profile, but did not establish the user's normal browser connection. Running `./scripts/repair-browser-integration.ps1` in the user's ordinary PowerShell reported `Registration matched before repair: False`; after repair, the user confirmed the extension popup showed connected. Process inspection then confirmed the normal Zen instance launched the registered host with the expected manifest path and add-on ID. The precise reason the two execution contexts observed different registration states has not been established.

On the same physical Android device, the signed 0.1.1 extension relayed the open YouTube video's title, thumbnail, duration and changing progress. A contextual pause changed the control to Play and held progress at 1:05 across separate observations; resuming restored Pause and progress subsequently advanced to 1:37. This validates that live Android/Windows/Zen control path, not the remaining streaming checklist. Duplicated channel labels observed in that version were corrected and physically checked after the 0.1.3 extension update described above. Windows UI automation was unavailable because its runtime failed to initialize.

The physical queue test started empty: appending a pasted official YouTube link created one entry in Android and the Windows `queue.json`, without selecting it for playback. After force-stop/relaunch and secure reconnection, Android displayed the saved entry again. Removing that entry restored both Android and the persisted queue to empty. Reordering, play-now/play-next navigation, natural-end advancement, and sharing from the official YouTube app remain pending. No AndroidRuntime error was present for the running application process after this test.

Physical text input initially corrupted `Bedside Remote - café, ç 😀` in Windows Notepad 11.2607.14.0: rapid Unicode packets repeated isolated low-surrogate units, and a first pacing-only candidate still failed. The final local Windows candidate uses layout keystrokes plus paced UTF-16 fallback; the user confirmed the exact phrase, including both accents and the emoji, in a fresh Notepad document. Tests used the signed Android 0.1.1 APK and preserved pairing across agent restarts. This correction and the longer Android text acknowledgement timeout are included in the installed 0.1.3 release; the short Notepad test preceded that packaged upgrade. Other editors, keyboard layouts and maximum-length physical text remain unverified.

## Shared identity and connection confirmation

The shared brass/charcoal mark now supplies Android adaptive/themed icons, the Android header, Windows executable/window/tray/installer, and Firefox/Edge toolbar/popup assets. The canonical SVG, generation prompt and regeneration command are in [the identity sources](../assets/brand/README.md). Android lint, 16 unit tests, debug APK and instrumentation APK compilation passed locally; instrumentation execution remains a CI check. Browser checks and all 17 tests passed, including pending native startup, invalid/valid readiness messages, manual retry and legacy-command confirmation. Native executable integration asserts readiness only after the interactive pipe connects.

Windows `0.2.2-alpha.1.local` was then installed on the 144-DPI workstation: the 960 × 1050-pixel window fit the work area, showed the new mark, reopened from minimized/tray states and remained alive. All existing settings, queue, identity and device-file hashes were preserved. An initial silent installation collided with browser native-host reconnect attempts; temporarily pausing the two installed host manifests during installation resolved the file lock, and both manifests were restored. The published native executable separately emitted the exact framed readiness notice and exited successfully without desktop input.

The user confirmed a lasting Edge native connection after running the repair script from ordinary PowerShell on 2026-10-19; the installed Edge-origin native process was observed separately. Earlier tooling-context checks alone were insufficient. Real Netflix Store-app playback and contextual remote control remain pending.

## Physical acceptance checklist

### Remote usability update, 2026-10-19

Windows navigation now ranks accessible foreground controls spatially and focuses/selects them; it does not translate failed selection into scrolling. Android's grid button opens the authenticated fixed media-app catalog. Trackpad gestures cover double-tap-hold dragging/selection, two-finger right-click and the requested Windows scroll direction. Drag ownership, connection cancellation and inactivity expiry have simulated-input regression coverage. A two-server Android test verifies that switching PCs sends an app-launch command only to the currently connected socket. The fingerprint probe reads a certificate without sending an HTTP request, pairing code or token; full pin comparison and Windows approval remain mandatory.

These new paths have automated coverage, not physical acceptance on the second PC. Netflix title spacing was confirmed by the user; menu confirmation/closing still fails live and further Edge/Netflix testing was explicitly deferred by the user. Invalidated extension contexts now stop polling, detach media handlers and catch synchronous pagehide failures; three regression cases cover those paths.

Local checks pass 99 Windows core checks, 77 isolated transport/input/launcher integration checks, 24 Android unit/TLS/WSS/gesture tests and 29 browser tests. Android lint and debug/instrumentation APK compilation pass. Eight Compose cases compile; execution remains a CI requirement. Launcher tests replace process creation, and input tests replace native injection. No new physical gesture, UI Automation or app-launch success is inferred.

On 2026-10-19 the user confirmed that updating the actual Edge extension directory in Documents restored the Netflix episode player and title in both extension and Android. Earlier local copies in another directory were not the loaded extension. Home preview pause control was also observed. The user reported that episode audio/subtitle actions opened the shared menu but returned a false failure, did not close it and appeared as duplicate Android buttons. Nested title spacing, shared-menu open/close confirmation and a single Android control now have regression coverage; their real follow-up remains pending. Local validation passed 26 browser tests and Mozilla lint with no warnings, Android lint/16 unit tests/APK and instrumentation APK compilation, and 92 Windows core/68 isolated integration checks for the navigation changes. The new Compose cases still require execution in CI. No real episode seek, episode transition, full D-pad browse or menu-selection success is inferred from these observations.

The observations above are partial physical evidence. The following checklist remains open until all relevant cases are executed and recorded with device/browser versions:

- Extend the recorded matching-key APK/Windows upgrade and signed-extension checks to a separate clean Windows installation; verify other persisted settings and queue data.
- Pair across the LAN with the displayed fingerprint, code and explicit Windows approval; reject incorrect fingerprint/code; verify reconnect, manual connection, discovery, revocation of an active client and firewall private-network behavior.
- Test D-pad, Unicode including Portuguese accents, gestures/scroll, native keyboard/IME behavior, media/volume and normal desktop applications. Confirm behavior at Windows integrity boundaries.
- Share official YouTube links from Android; play now/next/append; reorder/remove/clear; observe natural-end advancement once, manual video changes, multiple tabs, refresh/close, autoplay denial and network loss.
- Extend the recorded live Zen YouTube checks to the remaining playback/control cases. Zen's Windows DRM limitation prevents Netflix playback; the user approved an Edge companion for the Store PWA. Validate that profile's real extension/native connection, Netflix playback and episode/intro/recap/audio/subtitle actions when available, recording unsupported capabilities explicitly. Do not require Firefox or bypass protections.
- Review Android dark/light, contrast, TalkBack labels, touch targets, font scaling, reduced motion, one-hand reach and performance/battery on typical hardware.

Do not set `PHYSICAL_VALIDATION_APPROVED=true` or promote to stable solely from CI. See [release configuration](releasing.md).

## iPhone acceptance

Use the [iPhone physical checklist](../ios/README.md#physical-acceptance) before claiming working SideStore installation, Keychain retention, Bonjour, pinned WebSocket pairing, physical inputs or live streaming. The macOS runner tests the simulator UI and shared wire fixtures, then separately checks the device IPA.
