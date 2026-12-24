# Stremio #62 — official v5 launcher discovery

**Scope:** this change corrects the supported current-user default executable lookup. It does not implement a dedicated Stremio player, advertise any new native capability, change either phone's remote, open debugging/IPC access, or add browser origins or permissions. A discovered executable is a launcher candidate, not an authenticated playback identity; the universal remote remains available independently.

## Pinned primary-source evidence

Stremio v5 shell-ng **5.0.31** at [c03b69bcd9a1b6d8684a8cf3aee8861da93b4675](https://github.com/Stremio/stremio-shell-ng/tree/c03b69bcd9a1b6d8684a8cf3aee8861da93b4675) uses the same executable name in the [x64 installer](https://github.com/Stremio/stremio-shell-ng/blob/c03b69bcd9a1b6d8684a8cf3aee8861da93b4675/setup/Stremio.iss#L4-L52) and [ARM64 installer](https://github.com/Stremio/stremio-shell-ng/blob/c03b69bcd9a1b6d8684a8cf3aee8861da93b4675/setup/Stremio-arm64.iss#L4-L52): `stremio-shell-ng.exe`, lowest privileges and default `{autopf}\Stremio`. [Inno non-administrative mode](https://jrsoftware.org/inno-setup/documentation/topic_admininstallmode.htm) resolves the auto program folder to its current-user location. Bedside previously only looked for legacy `stremio.exe`. Prefer the exact `LocalApplicationData/Programs/Stremio/stremio-shell-ng.exe` path if present, with all existing legacy candidates preserved. Do not search recursively, guess executable names or accept remote paths/arguments. Non-default modern installs are not detected by this new probe.

## Remaining dedicated playback gate

The pinned [native shell source](https://github.com/Stremio/stremio-shell-ng/blob/c03b69bcd9a1b6d8684a8cf3aee8861da93b4675/src/stremio_app/stremio_wevbiew/wevbiew.rs#L346-L373) forwards Windows media commands internally; the official [media-key update](https://blog.stremio.com/stremio-tech-update-90-stremio-desktop-and-stremio-web-update/) does not prove a uniquely targetable native system-media session. A background app, a generic WebView, executable filename, or global media keys do not authorize a dedicated player. Require independently measured exact native process/session identity, capabilities and per-action observed effect; reject missing/ambiguous/stale targets. Do not expose private mpv IPC, debug ports, addon activity or guessed IDs.

The separate offline Web feasibility research is **not part of this change**. It did not establish the Windows native route and must not be enabled without explicit origin permission approval and its own exact browser route and physical validation.

## Acceptance

- Portable tests confirm the input root is absolute/nonempty, only one exact official path is probed, lookalikes fail and absence is unavailable.
- Windows integration fixture creates zero-byte synthetic modern and legacy candidates and captures the fixed launch request through an injected delegate; no executable is run. Native CI must build/run the fixture.
- Real installed-app smoke: separately authorized non-sensitive demo on a supported Windows console, verifying official signed installer version/architecture/default path and explicit no-argument launch. Preserve only redacted pass/fail evidence. No claim of actual launch or playback from the synthetic tests. Physical native app controls and iOS/Android acceptance remain separate issue #62 gates.
