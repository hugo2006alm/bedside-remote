# Security

## Trust model

The Android device can control the logged-in Windows desktop after explicit pairing. Treat it as a trusted input device. The agent runs without administrator privileges, does not expose a remote shell and accepts only typed allowlisted commands. Elevated windows, the lock screen and secure desktop are outside normal input control.

The local network and DNS-SD announcements are untrusted. A persistent self-signed server certificate is pinned by its SHA-256 DER fingerprint, verified from the Windows display before the pairing code is sent. Pairing is limited to a short local window, rate-limited and subject to local Windows approval. A discovered address or code alone never establishes server identity.

## Transport and credentials

The iOS client also pins the full leaf certificate for pairing, catalog and WebSocket requests. It disables redirects and uses a device-only Keychain item for paired computers. Bonjour supplies candidate addresses only. YouTube shortcuts and deep links prepare a validated draft and require an in-app action before sending a command.
- Use TLS for pairing and all control traffic. No cleartext fallback and no token in URL/query strings.
- Authenticate WSS with a random per-device bearer token. Protect Windows persistent secrets with current-user DPAPI and Android secrets with Keystore-backed authenticated encryption. Do not log codes, tokens or private keys.
- Enforce message size, schema, numeric ranges, known protocol version and per-connection increasing sequence numbers. TLS protects recorded transport traffic; commands are not automatically replayed after reconnect.
- Exit cancels active input/browser work and aborts authenticated sockets before disposing the server. WebSocket pings every 20 seconds require a pong within 15 seconds.
- Revocation rejects future access and terminates existing authenticated sockets. Changing/resetting the server certificate requires explicitly verifying its new fingerprint.
- Restrict remote control to private/link-local/loopback addresses. Do not forward the port, enable UPnP or open a public firewall profile. Only allow the Windows executable on trusted private networks when Windows prompts.

Native Messaging allows only the fixed Mozilla extension ID and the two exact Edge origins (published Store and retained development identity). No wildcard or additional browser permissions are used. The bridge validates its invocation and uses a current-user-only named pipe; it is not an unauthenticated network bridge. This boundary does not defend against arbitrary malware already running as the same Windows user. Framed JSON has a bounded size; stdout carries protocol bytes only.

Updating a saved Android endpoint checks its existing certificate pin using an unauthenticated `/health` request before saving. It never sends a bearer token to an unverified replacement address. Scoped IPv6 literals use a direct numeric DNS mapping; the synthetic URL host never reaches system DNS or a proxy. Credential-list reads, writes and UI publication are serialized so overlapping pairing/removal cannot restore forgotten credentials.

## Browser and input boundaries

Android and iOS fingerprint autofill use an isolated TLS handshake to the numeric LAN endpoint. It sends no HTTP request, code or bearer token; the result is explicitly untrusted until compared with Windows. All subsequent pairing and control requests still require the complete verified DER pin. Changing the endpoint clears confirmation.

Drag holds belong to one authenticated socket, expire after two seconds without renewal and release on cancellation or foreground change. Another connection cannot move or release that hold. The optional app catalog is authenticated; launch commands contain only fixed app IDs, never remote-supplied executable paths, arguments or URLs. Installed paths are resolved locally. Global media keys are delivered on the connected PC; an application such as Spotify may relay them through its own Connect session to another device, independently of Bedside pairing.

Extension permissions are restricted to supported YouTube/Netflix domains plus required extension APIs. Streaming adapter logic reads necessary playback state and semantic controls only, never cookies, Google/Netflix credentials, private catalogs or DRM material. Site DOM changes can make controls unavailable; fall back to universal input and report the limitation.

YouTube URLs require HTTPS, exact official hosts, an accepted path and a valid video ID. Reject embedded credentials, spoofed hosts and unexpected ports. The agent independently validates incoming links and commands rather than trusting Android or extension validation alone.

## Distribution

Secrets belong in GitHub Actions secrets, never source control, artifacts or logs. Third-party Actions are pinned to verified commit SHAs; Dependabot tracks updates. PR jobs use read-only repository permissions. Publishing gets write permission only after all component checks pass.

See [releasing.md](releasing.md) for Android, Authenticode and Mozilla signing setup. Unsigned/development artifacts are explicitly labelled; stable publication requires configured signatures and recorded physical validation. Preserve signing identities and credentials across upgrades.

### Open development dependency advisory

As of 2026-10-19, [GHSA-86w9-cpqp-85rv](https://github.com/advisories/GHSA-86w9-cpqp-85rv) affects `node-forge` 1.4.0 through `web-ext` → `@devicefarmer/adbkit`; no patched version is listed. The affected signature-verification call is in adbkit's TCP/USB authentication path. This project's web-ext usage is limited to lint/build/Mozilla signing, not its Android remote-debugging features; node-forge is not bundled into the shipped browser scripts. Leave the Dependabot alert open, review upstream fixes before the next release and avoid adding web-ext Android debugging while this remains unresolved. This assessment does not declare the dependency fixed.

## Verification boundaries

Automated validation covers protocol, queue, URL, adapter and release behavior; it cannot establish physical input reliability, Windows firewall behavior, OEM keyboard behavior or Netflix DRM compatibility. Real device/browser tests remain mandatory before claiming those properties or promoting a stable release. No analytics or cloud relay is required by the control protocol.

### Release checks

Desktop and mobile update checks read public metadata from fixed project-owned GitHub HTTPS endpoints. They do not transmit phone names, pairing details or PC activity. A release must have a newer version and matching artifact metadata, and the apps offer only official destinations. An update notice is not install authorization: SideStore or Android handles mobile signing, and Windows never downloads or runs an unsigned installer automatically.
