# Bedside Remote

Control a Windows desktop from an iPhone or Android phone: a native universal remote, touchpad and keyboard, with a contextual YouTube/Netflix companion for Zen, Firefox and Edge. Local control uses authenticated, certificate-pinned TLS; no cloud relay or streaming credentials are needed.

The project is in **alpha**. Automated checks and fixture tests do not establish physical-device or live streaming compatibility. See [validation](docs/validation.md) for executed checks and outstanding real-device tests.

## The listening desk

On iPhone or Android, start on **Remote**: the large dark surface moves the Windows pointer. **Keyboard → Write text** opens a private draft; first focus a field on the computer, then send. **PC keys** groups editing, navigation and special keys separately from ordinary text. No draft or shortcut is replayed after reconnecting. **Queue** and **Devices** stay one tab away. See the [design notes](docs/design.md) and [iPhone setup](ios/README.md).

## Features

- D-pad, Windows Start, Escape, Unicode text, grouped PC keys and one-shot shortcuts, touchpad movement/clicks/scroll, media and volume controls.
- LAN discovery, manual connection, explicitly approved pairing, encrypted credentials, reconnect and device revocation.
- Native Android YouTube sharing: play now, play next or append to the Windows-owned queue; reorder, remove, clear, previous/next and synchronized playback state.
- Optional extension with isolated YouTube/Netflix adapters, multiple player tabs, metadata, seek and currently available episode/intro/recap actions. Universal controls remain usable without the extension.
- Native dark/light Compose interface, one-hand controls, motion/accessibility support and restrained interaction feedback.
- Component CI and automatic SemVer releases with honest signing/physical-validation metadata and SHA-256 checksums.

Complementary work belongs in [the roadmap](docs/roadmap.md). See [the implementation plan](docs/implementation-plan.md), [architecture](docs/architecture.md), [security](docs/security.md) and [protocol](contracts/protocol.md).

## Requirements

- An iPhone running iOS 17 or later (SideStore), or an Android phone running Android 8.0/API 26 or later, and a Windows 10/11 x64 desktop on the same trusted private network.
- Firefox 142 or later, or a compatible Zen release, for the optional extension. Streaming sites still require their own valid access/subscription.
- Zen on Windows lacks the Widevine license needed for Netflix. The installed Netflix Store app is an Edge PWA; use the new Edge companion for this route. See [Netflix setup and validation limits](docs/netflix.md). No protection bypass is implemented.

## Install

1. **On your computer:** run the one [official Windows Setup](https://github.com/hugo2006alm/bedside-remote/releases). It installs the self-contained agent and both local native bridges, repairs existing registrations on upgrades and offers tray startup on a first install. In the same Setup, select any combination of installed **Zen**, **Firefox** (when a signed XPI is included) and **Edge**, or leave them unchecked. On Setup's final page, choose **Open selected browser add-ons**. In Zen, choose **Add**; in Firefox, use the signed link on the guided page and confirm; in Edge, choose **Get** on the official Microsoft Edge Add-ons page and approve the prompt. If a browser shows its first-run screen, complete that and retry from the same Setup window. No separate bridge installer, browser policy edits or manual add-on downloads are needed. Allow Windows Firewall access only on trusted private networks if prompted.
2. **On your phone:** separately install [the iPhone app via SideStore](ios/README.md) or the signed Android APK. Open **Devices**, verify the PC's fingerprint and approve pairing on Windows. The touchpad, keyboard and volume work without any browser extension.

For contextual controls, reload already open video tabs after approving the add-on. The Netflix Microsoft Store app uses Edge. Setup opens the [official, unlisted Edge Add-ons listing](https://microsoftedge.microsoft.com/addons/detail/njonmppkkahpicnhbalebjbfngjfbcli) in the Edge Default profile; if your Netflix PWA uses another profile, install the same listing there. No developer-mode loading is required. If you previously used the unpacked companion, remove that legacy copy after confirming the Store copy works to avoid duplicate players. See [browser setup](browser-extension/README.md) for what each browser supports.

The release also contains source bundles, signing reports and checksum files. These are not extra installs. Verify your downloads with `SHA256SUMS.txt`. Windows alpha installers are unsigned; integrated updating does not download or run them. Configure auto-start and whether the window is minimized separately in Windows **Preferences**.

For updates, the apps can check their official release sources without pairing. The iPhone opens SideStore for installation; Android opens the official release for the signed APK and uses the system installer; Windows links to the official release (manual installation). Existing [signing and physical validation limits](docs/releasing.md) still apply.

Do not expose the agent's port to the Internet or enable router forwarding. If multicast discovery is blocked, use the computer's private IP and port manually.

## Pair and use

1. Open the Windows agent and start its temporary pairing window. Note its LAN address, port, TLS fingerprint and six-digit code.
2. On Android, choose the discovered computer or enter its address/port. The full SHA-256 fingerprint fills automatically; compare its grouped digits with Windows and confirm the checkbox before sending the code. No copying of the fingerprint is needed. Name the phone and request pairing.
3. Approve the named phone in the Windows prompt. Android saves the computer with its own encrypted credentials and reconnects automatically when selected.
4. Arrows select controls and **OK** activates the selection: browser mode uses the selected player document; Windows mode uses accessible controls/icons in the foreground app. Apps without suitable accessibility support require the touchpad. The four-square button opens media shortcuts on the connected PC: YouTube, Netflix (installed app or browser), and detected Spotify, Stremio and VLC installations. Update both Windows and Android for these optional controls. Media shortcuts still use Windows media keys; applications such as Spotify can relay those through their own device connections.
   The touchpad uses one finger to move, a tap to click, double-tap with the second touch held to drag/select, two-finger tap for right click and two-finger slide for Windows-style scrolling. Drag release also occurs on disconnection or inactivity. Android's keyboard remains available for typing.
5. In the official YouTube Android app, choose **Share → Bedside Remote**, then play now/next/add to queue. Choose a paired computer when necessary. The Windows agent owns queue order and persists it between sessions. A natural end advances only when supported; manual navigation and disconnects do not manufacture completion.
6. Select the active player/tab when multiple sessions exist. Netflix buttons appear only when the relevant controls are actually available. Its combined **Audio & subtitles** button opens/closes the shared website menu; use browser focus navigation to select its controls.

Revoke a phone in the Windows device list to terminate access. Removing a saved computer on Android removes local credentials; revoke it on Windows as well. A reset server certificate requires verifying the new fingerprint before pairing again.

## Build and test

**Testing a pull request?** Download only the `qa-<component>-pr-<number>-<head SHA>` packages from successful checks for the same PR revision. The SHA identifies the submitted changes; CI builds the test merge with the base branch. These are not upgrades: filenames may contain older placeholder versions and builds may be unsigned. Use an isolated test device or profile, not your daily installation. For normal installations, use [Releases](https://github.com/hugo2006alm/bedside-remote/releases).

Use JDK 17 + Android SDK 36, .NET SDK 10.0.402 (pinned in `global.json`) and Node.js 24. Gradle's wrapper verifies its distribution checksum. Installers use Inno Setup 6.7 or later. Component READMEs provide details.

```powershell
# Android (from android/)
./gradlew spotlessCheck lint testDebugUnitTest assembleDebug

# Windows (from repository root)
dotnet restore windows/BedsideRemote.slnx
dotnet build windows/BedsideRemote.slnx -c Release
dotnet run --project windows/BedsideRemote.Tests -c Release
dotnet run --project windows/BedsideRemote.IntegrationTests -c Release

# Extension (from browser-extension/)
npm ci
npm run check
npm test
npm run build
npm run lint:extension
npm run package

# Release automation checks (from repository root)
node --test scripts/*.test.mjs
```

See [release configuration](docs/releasing.md) for signing secrets, automatic version calculation, prerelease policy and installation artifacts. Changes to `main` run the full pipeline; eligible Conventional Commits trigger publication only after all checks succeed.

## License and code signing policy

Copyright (c) 2026 **hugo2006alm**. Project source is licensed under [MIT](LICENSE); third-party components retain their own notices. See the [Code signing policy](docs/code-signing.md) for maintainer roles and the pending application for free SignPath Foundation signing. Windows signing remains inactive until the provider approves and CI verifies production signatures.

## Known limitations

- Windows input cannot control elevated applications, the secure desktop or lock screen without additional privileges; the agent deliberately runs as the ordinary interactive user.
- Browser autoplay and fullscreen require browser/user permission. Remote commands cannot manufacture a trusted user gesture; errors and unavailable capabilities are exposed. Enter fullscreen using local interaction or universal keyboard navigation when needed.
- Streaming websites can change their DOM. Fixture tests protect known adapter behavior, while real Netflix/YouTube playback, localization and DRM require testing on the target browser.
- DNS-SD depends on local network multicast. Manual connection remains available; public addresses are rejected.
- Missing Android, Windows or Mozilla signing credentials produces an explicitly incomplete development prerelease. An unsigned extension ZIP cannot be installed as a permanent signed add-on.

## iPhone development build

The native SwiftUI client uses the same Windows agent and browser companions. See the [iPhone build and SideStore guide](ios/README.md) for CI artifacts, installation, pairing and physical acceptance.
