# Real-browser player adapter acceptance (Windows)

This harness runs the production adapter source in desktop Edge and Zen, not jsdom. It serves only synthetic HTML fixtures and a five-second black WebM on loopback. It verifies actual play, pause and seek, YouTube idempotent queued playback, captions, ad exclusion and retained-media route admission, and Netflix intro/next/title/watch-route behavior, ordinary-playback skip rejection and portaled menu confirmation. The production adapters receive the appropriate synthetic canonical route through a fixture-only document proxy; the actual document, media and requests stay on loopback. It does not install an extension, test Native Messaging, or exercise subscription/DRM playback.

After `npm ci`, set these PowerShell variables for a machine with Edge and Zen. Use official Edge WebDriver matching Edge's version and official Mozilla geckodriver. These are development tests, not installation instructions for end users.

```powershell
$env:BEDSIDE_EDGE_DRIVER = 'C:/path/to/msedgedriver.exe'
$env:BEDSIDE_GECKO_DRIVER = 'C:/path/to/geckodriver.exe'
$env:BEDSIDE_ZEN_BIN = 'C:/Program Files/Zen Browser/zen.exe'
node tests/browser-acceptance/run.mjs
```

Append `edge` or `zen` to run a single engine. The harness has no public-page mode. It uses only isolated WebDriver profiles and does not change installed add-ons, browser defaults or browser settings outside those profiles. On Windows, Zen starts a disposable headless profile and its launcher can exit while the browser child remains. The harness therefore starts and verifies that profile’s unique loopback-only Marionette listener, connects GeckoDriver using the documented existing-session option, checks the returned profile, and confirms that owned processes and the listener close on completion. It never attaches to an existing user browser or allows system-access WebDriver commands. A passing fixture is not a passing live test.

For the full installed-product check: approve the signed browser add-on in the target profile, confirm **Windows agent connected**, start a known title yourself, then verify the phone shows title/progress and can play/pause, seek and open/close only the contextual menus that the title actually exposes. Repeat in Edge (including the Store PWA if used) and Zen on supported media. Record browser/profile type and per-control outcomes, not account details or viewing history.

To reproduce the tiny test clip from scratch (optional; not a runtime dependency):

```powershell
ffmpeg -f lavfi -i 'color=c=black:s=64x64:r=10:d=5' -c:v libvpx-vp9 -pix_fmt yuv420p -map_metadata -1 -fflags +bitexact -flags:v +bitexact tests/browser-acceptance/fixture.webm
```
