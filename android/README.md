# Android app

Native Kotlin / Jetpack Compose / Material 3. Requires Android 8.0 (API 26) or newer. Build with JDK 17 and Android SDK 36.

```sh
./gradlew spotlessCheck lint testDebugUnitTest assembleDebug
./gradlew connectedDebugAndroidTest # a running emulator or connected device is required
```

Use `gradlew.bat` on Windows. Run `spotlessApply` to format Kotlin. Debug APK: `app/build/outputs/apk/debug/app-debug.apk`. Unit and TLS loopback test reports: `app/build/reports/tests/testDebugUnitTest/`. Compose previews cover midnight and daylight with large text; instrumentation tests exercise accessible D-pad/fingerprint controls, retained keyboard drafts and session recovery.

Release builds accept `-PversionName=X.Y.Z -PversionCode=N`. Set `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD` to sign `assembleRelease`. Without these variables, the release APK is unsigned. Do not commit a keystore or `local.properties`.

## Use

Open the Windows pairing window, then choose a discovered computer or enter its numeric private IP address and port. Android reads the complete SHA-256 fingerprint through an isolated TLS-only probe and displays grouped digits automatically. Compare them with Windows, confirm the checkbox, enter the six-digit code and approve the phone on Windows. Discovery and the initial certificate probe do not establish trust; subsequent requests pin that full certificate. Tokens and computer details are encrypted with an Android Keystore AES-GCM key; backups are disabled.

Discovery considers all resolved addresses on Android 14 and later, with optional bounded Windows TXT hints for earlier Android versions. It rejects public, CGNAT and loopback discovery addresses and prefers an address on one of the phone's local subnets. A discovered address still requires the complete certificate fingerprint and Windows approval.

Remote works independently of the browser extension. Remote opens on the touchpad. Slide to move, tap to click, tap with two fingers for a right click, slide with two fingers to scroll, or double-tap and hold to drag. Accessible click and scroll actions are available on the touchpad. Two fingers down scrolls toward the top by default; enable **Invert vertical scroll** in Settings for the opposite direction. Named accessibility actions always keep their stated direction. Windows controls opens volume, media, Start and directional navigation. Apps opens explicit browser playback in a separate full-height control surface. Only the explicitly opted-in Debug validation agent can report an exact candidate foreground Spotify Store player (normal builds keep dedicated Spotify unavailable): its capability-gated surface follows automatically except while interacting, or choose another surface to pin it and More to resume following. No stale or ambiguous Spotify player commands are available; global Windows media and volume remain separately labeled. Actual Windows and Android device acceptance of this adapter remains pending. Keyboard sends Unicode text to the focused Windows field. Share an official HTTPS YouTube link to Bedside Remote or paste one in Queue, then choose Play now, Play next or Add to queue. Queue changes are acknowledged by Windows; playback may still require a browser gesture because of autoplay restrictions.

**Keyboard:** choose **Write text** to send Unicode (including accents and emoji) to the Windows field that already has focus. Choose **PC keys** for navigation, function keys F1–F24, letters, digits, symbols and a number pad. Tap Ctrl, Alt, Shift or Win, then one key; the modifiers release automatically. **Edit shortcuts** offers Copy, Paste, Cut, Undo and Select all on the PC itself, without transferring its clipboard. Update the Windows agent to unlock the full layout. Fn and secure-desktop actions are not available.

With several pairings, Remote checks saved addresses in parallel on return to the app. It connects automatically if exactly one computer responds with the expected certificate. If several respond or none responds, use Devices to pick a computer or check availability again. If the selected computer disconnects, Devices lets you switch while it retries. Remote input stays bound to the selected computer.

If the PC’s IP changes, use **Devices → Edit address**. Android checks the saved certificate before saving the new numeric address/port, preserving pairing. Text and pasted video drafts remain until Windows acknowledges success; rejection/disconnect preserves them for review, without automatic replay.

App connections close while backgrounded and reconnect on return. Commands are never replayed after reconnect. Revoke phones in Windows; Forget removes credentials from this phone only.

## Typing on the contact plate

Tap the keyboard glyph on the trackpad to type without leaving pointer control. The system keyboard supports native selection and dictation. Nothing goes to the PC until you tap the send arrow. Only a successful acknowledgement for that exact command clears its unchanged draft. Editing while a command is in flight keeps your new text. A rejected or disconnected send is never retried automatically. Changing computers discards the local draft; drafts are not saved to disk. The keypad control below the plate still opens Key Studio for PC keys and chords.

## Visual direction

Midnight minimal luxury: charcoal surfaces, warm ivory text, restrained brass accent, Manrope display type and DM Sans body type. The touchpad fills the available space above frequently used actions and contextual playback controls. Design feasibility score: 14 (impact 4, fit 5, feasibility 4, performance 4, consistency risk 3). Touch feedback uses a short native spring; system animation scale and explicit Reduce motion are respected. Light appearance, optional haptics and pointer sensitivity are available in Settings. Fonts are bundled offline with their OFL notices under app assets; the notices apply to the fonts, not the application source.

Physical validation remains necessary for LAN discovery, device installation, pairing with Windows, TalkBack, large display/font scales, keyboard/Unicode in target apps, touch ergonomics and performance. Browser playback requires real Zen/Firefox YouTube and Edge Netflix Store-app testing. Compilation or loopback tests do not establish those results.
