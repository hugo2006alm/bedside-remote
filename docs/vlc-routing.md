# VLC #61 — local transport feasibility

This slice is deliberately offline: a typed, source-backed six-action command vocabulary and deterministic fixtures. It does not expose a new remote action, allow a remote request to select a native window, enable a VLC interface, dispatch a message, infer playback state or grant a native capability. Universal controls and existing catalogue behavior are unchanged.

## Pinned upstream evidence

The official VideoLAN [VLC 3.0.23 source](https://github.com/videolan/vlc/tree/578d28f6c9f2379164516e689418f92ac74a3445) contains a Windows Qt handler in [main_interface_win32.cpp](https://github.com/videolan/vlc/blob/578d28f6c9f2379164516e689418f92ac74a3445/modules/gui/qt/main_interface_win32.cpp). Its native application-command handler has separate play, pause, toggle, previous, next and stop branches. These six operation identifiers are candidates for controlled evaluation, not proof that the installed player accepts the command, performed the requested action or can report its state. Fast-forward/rewind in this handler change playback speed rather than position. Do not treat either as seek. Exclude volume, record, menu, open, help and raw command integers.

The handler is specific to the Qt main window, not every VLC interface or window. The [Microsoft native message contract](https://learn.microsoft.com/en-us/windows/win32/inputdev/wm-appcommand) allows unhandled commands to propagate to a parent window or shell hook, so an unverified window must never receive a candidate command. A global media key likewise does not identify a VLC instance.

The [NSIS installer](https://github.com/videolan/vlc/blob/578d28f6c9f2379164516e689418f92ac74a3445/extras/package/win32/NSIS/vlc.win32.nsi.in) writes the machine App Paths entry for vlc.exe to its installed location. That registration can help investigate a non-default installation; it cannot establish a trusted executable or playback session. Neither a filename nor a registered path authorizes execution. No new registry probe or launch fallback is included.

## Offline continuity fixture

VlcTargetGuard captures one known intent for a single verified foreground Qt main window. The next check consumes it even on failure. A strictly newer local observation must match every identity and evidence field; use a common monotonic clock and a provisional 250 ms budget from selection. Local observers must rotate the window lifetime on handle reuse and the focus epoch on any interruption, observer reset or ambiguity, and must invalidate playback identity on a media change. Unknown identity means no selection. No observer exists yet: synthetic evidence checks continuity only, not executable trust, playback capability, delivery or the race between observation and dispatch. Never serialize the evidence or use this result alone to send input.

## Required admission before enabling any native route

- Verify an official installed binary and supported version/interface. Independently validate a trusted publisher and exact process image, not just the executable name or window title.
- Bind any candidate to the exact process lifetime and current window, reject ambiguous/missing/stale identities (including PID/HWND reuse, a changed active app, multiple instances and unexpected child windows). Preserve the selected computer and authenticated remote session; no remote paths, arbitrary keys or message numbers.
- Establish local, trustworthy playback state and per-action capability evidence. A native message delivery result cannot prove an effect, and a source handler alone is not a capability signal. Unsupported seek and streams without known duration must not display a functional seek control.
- On a separately authorized test console with synthetic audio/video, observe play/pause, previous/next and stop effects, then test changing foreground, closing/reopening, and competing VLC instances. If a candidate can escape to other media sessions or its effect is ambiguous, keep the dedicated route disabled. Never enable HTTP/RC interfaces, public/local listeners, arbitrary IPC, clipboard access, or global synthetic keys as a workaround.
- Retain the universal trackpad/keyboard and require validated native iOS/Android UI parity, accessible controls and reduced-motion behavior before release.

No installed VLC session or physical action was exercised by this change.
