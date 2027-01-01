# Roadmap

Practical reference for work outside the MVP. Listing an item is not evidence of implementation or validation.

## MVP — required for the first release

- **Universal remote:** media/volume, D-pad/navigation with browser focus selection and Windows keyboard fallback, trackpad gestures and Android keyboard with Unicode.
- **Connection/security:** discovery and manual connection, explicit pairing approval, encryption/authentication, reconnect, device management and revocation.
- **YouTube in Zen/Firefox:** Android sharing, remote playback, synchronized editable queue, automatic advance when permitted, metadata and contextual controls. Route-aware, unambiguous watch/live/embed/Shorts target admission, retained-media rejection across changed video IDs, idempotent queued playback, and truthful caption/fullscreen availability are in development (#58); physical Edge/Zen variants, reliable secondary controls and layout customization remain pending.
- **Netflix:** contextual player/progress, episode/intro/recap controls when available; stable audio/subtitle access if viable; universal fallback. Match iOS and Android local episode-action ordering preference (#59), without changing target admission or playback capabilities. The user approved an Edge companion for the Store PWA because Zen on Windows cannot provide its DRM playback. Real pause and ±10-second controls confirmed; absolute timeline, negotiated relative seek, confirmed skip actions and portaled menu corrections await live Store-app validation.
- **Quality/distribution:** accessible polished native UI and motion, reduced motion, Windows tray agent, optional extension, tests, CI, installers, automatic releases and concise documentation. Signing credentials and physical validation are release dependencies, not future features. Loopback Edge/Zen adapter acceptance is exercised separately from signed-browser consent and native messaging; it does not replace physical streaming validation.

Required sensitivity adjustments and basic interaction feedback do not depend on advanced customization.

## Post-MVP — planned features

| Feature | Priority | Dependencies | Acceptance criteria | Status |
| --- | --- | --- | --- | --- |
| Vertical touchpad scroll direction ([#53](https://github.com/hugo2006alm/bedside-remote/issues/53)). | P1 | Native touchpads. | Windows direction by default, persistent inversion on both phones, named accessibility actions unaffected. | In development; physical validation pending. |
| Guarded contextual browser target (#55). | P1 | Authenticated agent and opt-in extension, then native client integration. | Exact selected session and opaque current document/media route; no silent redirection, legacy compatible. | Agent/extension and explicit iOS/Android guarded controls implemented in source; native UI/CI and physical verification pending. Automatic foreground switching remains separate. |
| Listening desk and PC Key Studio. | P1 | Authenticated Windows agent, native mobile inputs. | Trackpad-first remote, draft acknowledgement, discoverable navigation, physical keys and single-use shortcuts on each mobile platform; update without re-pairing. | In development; [design](design.md). |
| Contact plate and inline writing on iPhone. | P1 | Authenticated input, selected computer, native keyboard. | Keep the gesture surface usable during editing; send only to the selected PC and clear only the acknowledged draft revision. Respect existing appearance, text-size and motion choices. | In development; simulator and physical verification pending. |
| Premium iPhone remote surface (#52, #54). | P1 | Native contact plate, guarded browser commands and iOS 26-compatible SDK. | Full-height touchpad and keyboard, single compact bottom dock, focused app controls, readable fallback and restrained motion. | Presentation-only source slice in development; simulator, accessibility, actual Glass and power measurement pending. Exact native app adapters and automatic foreground switching are separate. |
| Native iOS client and free sideloading. | P1 | Protocol v1, macOS CI, SideStore and a physical iPhone. | Touchpad-first remote, pinned LAN pairing, browser playback and queue control, free installation and upgrade validated on an iPhone. | In development |
| Unified Windows installation. | P1 | Current-user setup, Mozilla-signed XPI and certified Edge Add-ons listing, explicit browser consent. | One agent/bridge setup, first-time login opt-in, retained settings and pairings, multiple selected browsers, normal Store prompts; no developer mode. | In development; physical Edge/Netflix validation pending. |
| Independent Windows login and minimized startup preferences. | P1 | Per-user login registration and persistent agent settings. | Choose automatic launch and tray/window visibility independently; manual opens restore the window; remote server starts while hidden. | Completed; local Windows core/integration and actual WPF checkbox checks pass. Full sign-in/reboot acceptance remains manual. |
| Exact installed Netflix app selection ([#56](https://github.com/hugo2006alm/bedside-remote/issues/56)). | P1 | Windows AppsFolder. | Prefer current over legacy Netflix Store identity, otherwise use Edge; never launch a lookalike. | In development; iOS retains and labels the same reported browser/app kind as Android, with an exact current-catalogue row check before launch. Native CI and physical installed-app/fallback validation pending. |
| Approved media launcher from the remote's grid button. | P1 | Authenticated agent catalog; fixed app identities and official web destinations. | Open YouTube and Netflix; show installed Spotify, Stremio and VLC where detected; reject arbitrary paths/URLs and preserve per-PC targeting. | Completed in [PR #12](https://github.com/hugo2006alm/bedside-remote/pull/12); simulated launch, protocol/authentication and two-PC targeting checks pass; physical launch acceptance pending. |
| Wake-on-LAN from Android. | P1 | Saved network details; compatible hardware, firmware, Windows and network. | Send a magic packet; wake only from verified supported states; document configuration and limits. | Planned |
| Power management: lock, suspend, shut down and restart. | P2 | Authenticated connection, authorized agent actions and disconnect handling. | Execute allowed actions only; confirm destructive actions; reflect disconnection/recovery. | Planned |
| Advanced customization: favorites, quick actions and sensitivity/behavior/haptic preferences. | P2 | Stable core controls, persisted settings and an allowed-action policy. | Persist preferences across sessions; restore defaults; execute authorized shortcuts only. | Planned |
| Foreground-aware app controls (#55). | P1 | Authenticated on-demand focus observation and matching mobile session. | Confirmed foreground only; ambiguous focus returns universal, no automatic rerouting. | In development; Windows observation and read-only iOS/Android indicators implemented; native smoke and contextual controls pending. |
| VLC dedicated controls (#61). | P1 | Verified native process/window identity and truthful playback capability evidence. | Guarded exact-target playback, no arbitrary messages or global media dispatch; native client parity and physical acceptance. | In development; offline transport plan and single-use target continuity guard. No native route or capability exposed. [Research and gates](vlc-routing.md). |
| Stremio dedicated controls (#62). | P1 | Exact installed Stremio provider identity/capability or separately approved Web-only exact-origin companion. | Guarded, app-specific playback with actual supported seek/menu/episode capabilities, no stale targets, native client parity and physical validation. | In development; official v5 launcher path corrected in source. Separate Web feasibility research is not integrated. Native exact provider identity and actual playback acceptance remain open. [Research and gates](stremio-routing.md). |
| Touchpad-first Android home (#52, #54). | P1 | Existing trackpad gestures, paired PC and playback capabilities. | Native text composition and the live pad share a surface. An accepted command clears only its unchanged draft; changing PCs discards it. Keep advanced keys and frequent playback controls accessible. | Fullscreen Android dock/explicit browser aperture and gated ambient material implemented in source; draft and motion reducers tested. Native CI, IME sizing, TalkBack and power/device validation pending. |

### First-use practice (#57)

P1 · In development. Offer a local remote rehearsal before pairing, without blocking setup.
Finishing or skipping hides the invitation; Settings always offers replay. Optional connection
help explains the full fingerprint comparison, temporary loss vs revoked access, and universal
fallback without adding steps to the rehearsal. Native first-use persistence and help checks,
assistive technology, large text and packaged upgrades must be validated before release.
Teach automatic app following and manual app pinning when those controls are available.

## Ideas under evaluation — implementation not yet approved

For these items, “planned” refers to investigation, not a delivery commitment. Define open acceptance criteria after assessing feasibility.

| Possibility | Priority | Dependencies / investigation | Acceptance criteria | Status |
| --- | --- | --- | --- | --- |
| Native YouTube search using an official solution. | P1 | Evaluate YouTube Data API credentials, quotas, policies and maintenance. Must not delay required sharing/queue flows. | If approved: search and play now/next/add to queue; handle errors and quota limits. | Planned |
| QR-assisted pairing to avoid manually entering the full certificate fingerprint. | P2 | Evaluate a native scanning flow, camera permissions and trusted transfer of the endpoint/fingerprint. Temporary-code pairing remains the MVP flow. | If approved: fill connection details from a Windows-displayed QR code; retain identity verification, expiry and explicit local approval. | Planned |
| Chrome distribution of the browser companion. | P2 | Reuse the Edge-compatible package; decide store identity/distribution and validate in real Chrome. Edge support for the Netflix Store PWA is now approved MVP work. | Define after distribution and compatibility investigation. | Planned |
| Silent automatic installation. | P3 | Trusted Windows signing and verified upgrade/rollback; SideStore and Android remain responsible for their own packages. | Automatic discovery and official update handoff are separate from installation. Do not execute or silently download alpha installers. | Planned (installation only) |
| Portable Windows distribution. | P3 | Concrete benefit over installer; Native Messaging registration and persisted data without installation. | Define after evaluating setup, updates and removal. | Planned |
| Optional clipboard-assisted insertion for long text. | P3 | Investigate explicit opt-in, clipboard formats/history, restoration races and target-app compatibility; retain current keyboard input. | Define after feasibility/privacy review; no clipboard contents may be transmitted back to Android. | Planned |

## Maintenance

- **P1 — open development dependency advisory:** update the pinned web-ext dependency when upstream supplies a compatible node-forge fix; dependencies: upstream patched release; acceptance: advisory absent and lint/package/signing checks pass; status: planned. [Current assessment](security.md#open-development-dependency-advisory).

- **P1 Android UI reliability (#57):** in development. Use the API 35 AOSP emulator with a bounded Home-focus readiness gate before instrumentation, avoiding the premature startup key event; retain command, focus and distribution checks without dismissing system error dialogs. Hosted validation pending.

- **Relative future-work priorities:** P1 high, P2 medium, P3 low. None blocks the first release.
- **Allowed statuses:** planned, in development, completed, discarded.
- Record newly identified work outside the MVP immediately. Keep unresolved dependencies explicit and acceptance criteria only as detailed as currently justified.
- Update in the same change that changes scope or status. Mark completed items with a delivery reference when available or remove them when no longer useful.
- Promote an idea to post-MVP only after a scope decision. Changing mandatory MVP requirements requires an explicit user decision.
- Keep entries short; detailed technical decisions belong in their own documentation.
