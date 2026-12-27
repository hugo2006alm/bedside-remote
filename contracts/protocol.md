# Bedside Remote protocol v1

This file is the shared implementation contract. All components must follow these names and shapes. JSON uses camelCase. Unknown versions, types, actions, keys and invalid payloads must be rejected.

## Network and pairing

- Windows advertises `_bedside-remote._tcp` using DNS-SD/mDNS. Default HTTPS port: 8765. TXT `version=1`. Discovery supplies an address, never trust.
- Windows owns a persistent self-signed TLS certificate. Its SHA-256 DER fingerprint (64 hex digits) is shown on the Windows pairing screen. Android may read an untrusted candidate through a TLS-only probe to the numeric LAN address; that probe sends no HTTP request or secret and is isolated from authenticated clients. The user must compare the displayed full fingerprint with Windows before sending the pairing code. Pin matching is mandatory for both HTTPS and WSS; no trust-all authenticated fallback is permitted.
- Windows opens a five-minute pairing window showing a cryptographically random six-digit code. `POST /pair` accepts `{version:1,deviceName:string,code:string}` only during this window. Rate-limit attempts. Windows must explicitly approve each new device in its local UI.
- Response: `{version:1,deviceId:string,token:string,deviceName:string}`. Token is random 256-bit, stored with Windows DPAPI and Android Keystore encryption. Fingerprint/address are retained per computer.
- `GET /ws` upgrades to WSS with `Authorization: Bearer <token>`. Reject browser Origin headers, public remote addresses, invalid/revoked tokens and oversized messages (64 KiB). No credentials in URLs or logs. Close active connections on revocation and agent exit. Ping every 20 seconds, with a 15-second pong deadline. A rate-limit close uses 1013 (retry later), not a revocation signal. Only HTTP 401 during authentication establishes revoked/invalid credentials; a legacy 1008 close is retryable.
- `GET /health` returns only `{version:1,name:string}`. No control is possible without authentication. LAN includes RFC1918 IPv4, loopback, IPv6 link-local and ULA only.
- Optional `GET /apps` requires the same bearer authentication and pinned TLS as WSS. It returns `{version:1,controls:["drag","desktopNavigation","keyStudio"],apps:[{appId,name,kind:"app"|"browser"}]}`. The fixed IDs are `youtube`, `netflix`, `spotify`, `stremio`, `vlc`; the catalog contains no executable paths. Older agents may return 404. This separate endpoint preserves the strict v1 state shape; Android sends new input/launch actions only when advertised.

### Foreground presentation hint (optional)

A paired client can read `GET /context/v1` over the same pinned HTTPS connection with the WSS bearer credential. A successful response is non-cacheable and has exactly two fields: `{"version":1,"foregroundAppId":"spotify"}` or `{"version":1,"foregroundAppId":null}`. The identifier is a presentation hint, not a command target. On unknown IDs, a missing endpoint (404), invalid data, an error, a new device/session or backgrounding, show the universal surface; never replay commands or assume the last app is still focused. An authorization failure is not legacy support. No field or capability is added to the existing WebSocket state.

The first observer deliberately recognizes only the exact Spotify Store package family **and** application ID attached to the foreground window's owning process. Check local console and input desktop both before and after the HWND/thread/process sample. Locked/remote sessions, switching windows, Win32 Spotify, browsers, arbitrary executables, music playing in the background and unresolved app hosts yield unknown. No window enumeration, titles, URLs, paths, process IDs, clipboard, focus history, command redirection or new browser permissions. See the [foreground API](https://learn.microsoft.com/windows/win32/api/winuser/nf-winuser-getforegroundwindow), [input desktop](https://learn.microsoft.com/windows/win32/api/winuser/nf-winuser-openinputdesktop) and [package application ID](https://learn.microsoft.com/windows/win32/api/appmodel/nf-appmodel-getapplicationusermodelid).

iOS and Android read only while a paired socket has delivered state and the remote surface is visible/active. Both pin the selected PC, bound responses to 4 KiB and three seconds, discard late results, pause on authorization/legacy errors, and back off after temporary failures. The optional Spotify indicator never selects a player or emits a command.

### PC Key Studio

An agent advertising `keyStudio` accepts one physical PC key plus zero to four **distinct** modifiers (`ctrl`, `alt`, `shift`, `win`). A complete down/up sequence is delivered in one Windows input batch, with modifiers released in reverse order. No persistent key latch, macro, numeric keycode, arbitrary command string or key repeat is accepted. A phone clears its local modifier selection after one action and never resends a stroke across sessions. A partial batch releases only presses that were actually inserted. A physically held modifier or primary key rejects the stroke; secure-attention and workstation-lock shortcuts are not supported. The agent continues to run unelevated.

Key names are case-sensitive:
- `a`–`z`, `0`–`9`, `f1`–`f24`;
- `escape`, `tab`, `space`, `enter`, `backspace`, `delete`, `insert`, `lineHome`, `end`, `pageUp`, `pageDown`, `up`, `down`, `left`, `right`, `start`, `menu`, `capsLock`, `printScreen`, `scrollLock`, `pause`;
- `num0`–`num9`, `numEnter`, `numLock`, `numAdd`, `numSubtract`, `numMultiply`, `numDivide`, `numDecimal`;
- OEM positions `semicolon`, `equals`, `comma`, `minus`, `period`, `slash`, `grave`, `bracketLeft`, `backslash`, `bracketRight`, `quote`, `intlBackslash`. Printed characters depend on the Windows layout; use `input.text` for exact characters.

On an older agent, apps hide the extended banks and keep all ten legacy keys. The old `input.key` value `home` still means the Windows Start key; Key Studio's `lineHome` is the actual Home/editing key. Fn/firmware, secure-desktop and elevated windows are not controllable through this API.

## Android to Windows

Every command: `{version:1,type:"command",id:<UUID>,sequence:<positive integer>,action:string,payload:object}`. Sequence strictly increases within each authenticated connection. No command replay after reconnect. Server replies `{version:1,type:"ack",id:string,ok:boolean,error?:string}`. Acknowledgement means command accepted/executed, not proof of browser autoplay success.

Universal input remains responsive while browser work is pending. Admit only one slow browser operation at a time; reject additional work promptly with a busy error instead of executing stale queued commands. Native result timeout is 20 seconds; Android waits 25 seconds for browser/queue acknowledgements and 10 seconds for ordinary input. Text delivery is paced and runs separately from socket reads, with a 300-second server deadline and a 315-second Android acknowledgement deadline for the maximum 4096 UTF-16 units. While text is being delivered, reject competing desktop input promptly instead of queueing it; browser/queue operations remain available. Stop text on foreground-window changes, disconnect or expiry. Some text may already have been entered when an error occurs; never automatically replay it.

Android retains text/link drafts until a successful acknowledgement, clears pending state on rejection/disconnect and never resends automatically. Browser-session selection remains available even when the previous target disappears and playback is null. Persist the queue only when queue contents/current entry change; progress-only snapshots do not rewrite storage.

| Action | Payload |
| --- | --- |
| `input.key` | `{key:"up"|"down"|"left"|"right"|"enter"|"escape"|"home"|"backspace"|"tab"|"space"}`; Home means Windows Start menu. |
| `input.keystroke` | `{key:string,modifiers:string[]}`; only when the authenticated catalog advertises `keyStudio`. See PC Key Studio below. |
| `input.text` | `{text:string}`; 1–4096 UTF-16 code units; use Unicode input. |
| `input.pointer` | `{dx:number,dy:number}`; finite, each between -1000 and 1000. |
| `input.click` | `{button:"left"|"right"}` |
| `input.scroll` | `{delta:integer}`; -1200..1200, Windows wheel units. |
| `input.navigate` | `{key:"up"|"down"|"left"|"right"|"enter"|"escape"}`; spatially select visible accessible controls in the foreground Windows application, then activate with Enter. No scroll fallback; unsupported apps require touchpad. |
| `input.drag` | `{phase:"start"|"move"|"end",dx:number,dy:number}`; finite deltas -1000..1000. Hold left button for this authenticated connection only. Renew at least every 500 ms while held; release on end, disconnect, foreground change or 2-second inactivity. |
| `app.launch` | `{appId:"youtube"|"netflix"|"spotify"|"stremio"|"vlc"}`; agent resolves only its own fixed destinations and detected installations. Reject unavailable apps, arbitrary paths, arguments and URLs. |
| `media.command` | `{command:"playPause"|"next"|"previous"|"volumeUp"|"volumeDown"|"mute"|"seekForward"|"seekBackward"}` |
| `browser.command` | `{command:"playPause"|"seek"|"skipIntro"|"skipRecap"|"nextEpisode"|"fullscreen"|"subtitles"|"audio",position?:number}`; `seek` requires finite nonnegative seconds. |
| `browser.select` | `{sessionId:string}`; must exist in current state. |
| `browser.navigate` | `{key:"up"|"down"|"left"|"right"|"enter"|"escape"}`; move DOM focus or activate a control in the selected session. Requires matching updated agent/extension components; older agents reject this optional action. Rejected navigation never falls back to desktop input. |
| `youtube.enqueue` | `{url:string,mode:"now"|"next"|"last"}`; HTTPS official YouTube links only; canonical video ID matches `[A-Za-z0-9_-]{11}`. |
| `queue.remove` | `{entryId:string}` |
| `queue.move` | `{entryId:string,index:integer}`; zero-based within current queue. |
| `queue.clear` / `queue.next` / `queue.previous` | `{}` |

Allow official hosts `youtube.com`, `www.youtube.com`, `m.youtube.com`, `music.youtube.com` and `youtu.be` only; paths `/watch?v=`, `/shorts/`, `/live/`, `/embed/`, or `youtu.be/<id>`. Reject credentials, nondefault ports, spoofed hosts, playlists without a video and malformed IDs. Canonical URL is `https://www.youtube.com/watch?v=<id>`.

## Windows to Android

Send a full snapshot immediately after connection and after changes:

```json
{"version":1,"type":"state","deviceName":"Bedroom PC","extensionConnected":false,"activeSessionId":null,"sessions":[],"playback":null,"queue":[],"currentEntryId":null}
```

- Queue item: `{entryId:string,videoId:string,url:string,title:string}`. Windows is the persistent source of truth. Keep the currently playing entry in the queue and point to it with `currentEntryId`.
- Session: `{sessionId:string,tabId:number,platform:"youtube"|"netflix",title:string}`. `sessionId` is agent-assigned `<native connection ID>:<tab ID>`.
- Playback: `{platform:"youtube"|"netflix",tabId:number,videoId?:string,title:string,channel?:string,thumbnail?:string,paused:boolean,position:number,duration:number,ended:boolean,capabilities:string[],error?:string}`. Finite position/duration; duration 0 means unavailable/live. Capability strings use browser command names.
- Only a natural `ended` transition for the active YouTube video matching `currentEntryId` can automatically advance once. Manual navigation detaches the current queue entry; closing/reloading a tab or losing the extension must not advance. Preserve queue across disconnects and restarts. Surface autoplay restrictions in playback error/state.

## Native Messaging

Host name: `com.bedside.remote`; extension ID: `bedside-remote@hugo2006alm`. Windows registry host manifest under HKCU Mozilla NativeMessagingHosts. The agent executable supports `--native` and validates Firefox's extension ID argument before bridging framed JSON to a current-user-only named pipe. Browser frames use 4-byte little-endian UTF-8 byte length; limit 64 KiB. Never write diagnostics to stdout. Support multiple browser connections.

The Edge companion uses a separate manifest registered under HKCU `Software\Microsoft\Edge\NativeMessagingHosts\com.bedside.remote`. Its allowed origins are exactly `chrome-extension://njonmppkkahpicnhbalebjbfngjfbcli/` (Microsoft Edge Add-ons) and `chrome-extension://lggdbmfkngfahhnmmibhmefgfgkgngkf/` (fixed development public key in `browser-extension/config/edge-identity.json`, retained for migration/contributor compatibility). Edge supplies one of these exact origins and optionally `--parent-window=<unsigned decimal handle>`; reject other origins or extra arguments. The bridge and wire format remain protocol v1. Store-assigned identity changes require an explicit allowlist/registration migration, never a wildcard.

Extension to host: `{version:1,type:"browser.state",activeTabId?:number,tabs:[<playback objects>]}`. At most 32 tabs per snapshot, with the selected tab first, also respecting the 64 KiB frame bound. Send when tabs/player state changes and at most once per second for progress. Also send `{version:1,type:"browser.result",id:string,ok:boolean,error?:string}` for results.

Host to extension: `{version:1,type:"browser.command",id:string,tabId?:number,command:string,position?:number,url?:string}`. Commands are the browser command names above plus `openYoutube` (validated canonical YouTube URL; select suitable tab or create one) and `selectTab` (required compatible tabId, no URL/position; synchronize the remote target without invoking a player action). Android `browser.select` must synchronize this extension target before acknowledging success; actual browser/popup selection changes also update the agent target. If tabId is absent for a player command, select the active compatible tab. Avoid fixed mouse coordinates and private streaming APIs. A disconnected native host must reconnect with bounded backoff.

After connecting to the interactive agent's pipe, the native executable sends the optional host-to-extension notice `{version:1,type:"native.ready"}` with no additional keys. Creating a browser Port does not establish connectivity: the popup remains connecting until this notice or a valid command arrives, and reports an unconfirmed connection after five seconds. A valid command also confirms older v1 hosts; state publishing remains enabled while confirmation is pending. Older extensions ignore the unknown notice. Manual retry replaces the old port; callbacks from superseded ports cannot change current status.

Native focus commands are `navigateUp`, `navigateDown`, `navigateLeft`, `navigateRight`, `navigateEnter` and `navigateBack`. They require an explicit tab ID, forbid URL/position payloads and operate only on public, visible, enabled DOM controls. They are not playback capabilities and do not change the v1 state shape. Browser arrows select by spatial position, scroll the selected element into view and draw a focus outline; Enter activates the selection. Modal focus stays inside the visible dialog. Windows mode retains ordinary universal keys.

Content snapshots carry a per-document instance ID. On route changes the background requests a fresh snapshot and preserves the selected tab. A new instance or sender/current URL mismatch requires proof from the current top document, preventing old documents from restoring stale state while allowing History API navigation. Rejected snapshots are retried even if media values have not changed.

Incompatible protocol changes require a new major protocol version. Application releases share one SemVer; protocol v1 components remain compatible across application patch/minor releases.

### Optional guarded browser route (v1)

This is opt-in. The agent advertises `guardedBrowserV1` in authenticated
`GET /apps` controls; an older agent has no marker. An authenticated
`GET /browser/target/v1` (same pinned TLS and bearer device token, no-store,
4 KiB maximum) returns exactly `{version:1,target:null}` or
`{version:1,target:{sessionId,routeId,playback}}`. Playback is a bounded
legacy playback snapshot without route metadata or thumbnail destinations.
A target is published only when the selected native session and its selected
tab agree and that specific top document has supplied a route. The mobile
routeId is an independently issued selection lease: switching away and back
(including across native peers) always retires the captured token even if the
underlying document route is unchanged. Ordinary
legacy socket states and commands retain their existing strict shape.

New websocket actions are `browser.commandFor {sessionId,routeId,command,position?}`
and `browser.navigateFor {sessionId,routeId,key}`. Allowed commands, seek
position and navigation keys follow the existing allowlists. Route IDs are
opaque canonical nonzero UUIDs, not URLs or player identifiers; they cannot
be inferred from title, app name or tab ID. Capture the route at interaction
start; never replace it with a fresh target at dispatch. Missing/stale targets
or capabilities fail closed; never fall back to the legacy action, auto-retry,
or select a different tab automatically.

Native mobile clients negotiate from a successful authenticated and validated
catalog (or the explicit older-agent catalog 404). Once the guard is advertised,
a null target, malformed/oversized response, request failure or absent extension
route never downgrades that connection to legacy browser commands. Older agents
without the marker retain explicit manual browser controls only. Universal
Windows navigation is a separate route; a foreground hint never changes it
into browser navigation.

While browser controls are visible on the connected PC, clients read the
bounded pinned endpoint sequentially, bind each rendered control to the
current local connection/selection revision and opaque lease, and expire the
sample at most three seconds after the request began. A gesture keeps its
original ticket; route changes remove old controls and reject stale releases,
including a local A→B→A transition. The final transport dispatch rechecks that
ticket and matching capabilities; queued commands also recheck before sending.
A delayed acknowledgement or timeout from a revoked ticket must not alter
the current browser UI. Neither client automatically follows foreground
applications or translates a failed guarded action into an unguarded one.

The new agent offers an optional framed native message
`{version:1,type:"native.features",features:["guardedBrowserV1"]}`.
The extension sends `browser.routedState` only after that explicit offer,
with the existing complete tab state and each tab's `routeId` (UUID or null
for unknown/legacy content). Old extensions ignore the offer, old agents
never send it, and either combination remains legacy. The agent strips
route metadata from existing socket snapshots. On a new connection, the
extension invalidates prior routes and asks each current top document for a
fresh route. Document replacement, SPA navigation, selected media object/source
replacement and pagehide/BFCache restoration invalidate the content lease.
Switching browser selection retires the outgoing document route, including an
A→B→A roundtrip; closing the selected tab waits for explicit activation or
selection rather than publishing an arbitrary remaining player. Normal
playback progress does not rotate either lease. No private page URL or media source is added to
the native or socket protocol.

Guarded dispatch uses a distinct framed
`browser.routedCommand {version:1,type,id,tabId,expectedRouteId,command,position?}`;
the engine translates the mobile lease to the exact content route and rechecks
active session, mobile lease and capability after acquiring the native send lock
before initiating the frame write. Once the frame write starts it is dispatched,
not a distributed cancellation guarantee. The extension
checks active tab and route before sending to frame 0, and the content
recomputes route/capability before acting and route again before multi-step
mutations. No open/select action is permitted on this envelope. Only
`browser.guardedResult {version:1,type,id,routeId,ok,error?}` with the original
request ID, original route and native peer can complete it. A legitimate
navigation may change the route as its own effect; the acknowledgement is
still for the original request, never for a replacement target. A delayed
result from a disconnected native port is discarded. This route is explicit
browser selection only, not Windows foreground detection. The mobile UI must
negotiate and bind gestures before enabling contextual auto-follow; legacy
clients have no new protection.

### Optional Netflix relative ten-second seek (v1)

Relative intent is separate from the existing absolute `seek`. The two
fixed commands `seekBack10` and `seekForward10` are permitted only on
`browser.commandFor {sessionId,routeId,command}` and
`browser.routedCommand {version:1,type,id,tabId,expectedRouteId,command}`.
Neither accepts `position`, a duration, or any extra field. They are never
valid on the legacy `browser.command` or generic desktop media route.
The complete legacy command, capability and state allowlists are unchanged.

The agent advertises `relativeSeekV1` as an additional authenticated
`GET /apps` control. Clients that recognize this marker use the separate
`GET /browser/target/v2` endpoint (same pinned TLS and bearer, no-store,
4 KiB maximum). It returns exactly `{version:2,target:null}` or
`{version:2,target:{sessionId,routeId,playback,relativeSeek:boolean}}`.
The v1 endpoint and WebSocket state are unchanged. Only a selected Netflix
route with ordinary seek capability and current companion/content support
can report `relativeSeek:true`. A distinct v2 selection lease, never the existing v1 ordinary-selection
lease, retires when the negotiated readiness generation changes; even a
ready-to-ready generation change retires the old v2 ticket. Only that current
v2 ticket admits a fixed step. The existing three-second client freshness and
queued-command admission apply. A failed/malformed v2 response never
downgrades a connection that advertised the marker.

After the unchanged singleton `native.features` message, an updated
agent sends a separate no-ID `{version:1,type:"native.stepOffer"}`.
An old companion ignores this message and emits the same legacy or routed
state. Only after receiving the offer on the current negotiated connection
does an updated companion emit `browser.stepState`, with exactly the
routed-state fields plus required Boolean `stepReady` and `stepRouteId` per
tab (canonical distinct UUID when ready, null otherwise). Old agents
never receive this new state. A true value requires an exact non-null route,
Netflix playback, positive finite duration and the existing seek capability.
The companion verifies the current top document, connection epoch and
ordinary route with a relative-capability probe. The generation is separate
from the ordinary route and changes after any observed readiness loss or route
invalidation; readiness-only transitions trigger reports even if the ordinary
paused playback sample is identical. Updated background with old or unconfirmed
content does not advertise readiness. A relative routed command and its result
use the exact `stepRouteId` in the existing route fields; ordinary commands
and results continue using the original content route. Connection changes and
route invalidation discard support. Native step metadata is stripped from
legacy state and v1 targets. All frames retain the 64 KiB limit.

Mobile admission, agent admission under the native send lock, background
dispatch and content execution all recheck the selected route and capability.
The live generation also fences delayed timeline reveal, dispatch and ACK;
late successes for a retired generation are rejected. The content operation rejects ambiguous media, recomputes the target from
the same live media clock immediately before dispatch (after revealing a
paused public timeline if necessary), clamps to its finite duration and
uses one supported seek with the existing landing confirmation. For paused
fixed steps, the native range or pointer-quantized timeline position is
preflighted against the existing landing tolerance before dispatch; an
unrepresentable target fails without a write. It does not
retry, retarget, fall back to desktop input or reissue a relative operation
as absolute. Duplicate command IDs are rejected; there is no replay across
connections. A failed or unsupported action is reported without fabricating
a playback change.

Earlier combinations keep the existing absolute controls and protocol.
An opted-in Netflix target that lacks relative readiness retains the
absolute timeline and universal input but cannot send an exact step.
Other providers keep their existing controls. The new intent is not
inferred from a numerical difference in cached position. Upgrade of one
component alone is safe; successful real Netflix playback and every
mixed-version/native/upgrade check remain release gates.
