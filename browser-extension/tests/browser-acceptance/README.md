# Real-browser player adapter acceptance (Windows)

This harness runs the production adapter source in desktop Edge and Zen, not jsdom. It serves only synthetic HTML fixtures and a five-second black WebM on loopback. It verifies actual play, pause and seek, YouTube captions and ad exclusion, and Netflix intro/next/title/menu/watch-route behavior. It does not install an extension, test Native Messaging, or exercise subscription/DRM playback.

After `npm ci`, set these PowerShell variables for a machine with Edge and Zen. Use official Edge WebDriver matching Edge's version and official Mozilla geckodriver. These are development tests, not installation instructions for end users.

```powershell
$env:BEDSIDE_EDGE_DRIVER = 'C:/path/to/msedgedriver.exe'
$env:BEDSIDE_GECKO_DRIVER = 'C:/path/to/geckodriver.exe'
$env:BEDSIDE_ZEN_BIN = 'C:/Program Files/Zen Browser/zen.exe'
node tests/browser-acceptance/run.mjs
```

Append `edge` or `zen` to run a single engine. Optionally set `BEDSIDE_PUBLIC_SMOKE=1` to also try basic playback toggling on the public watch URLs in fresh, anonymous browser sessions. On YouTube the harness may reject optional cookies in its own profile and press the visible Play button normally. Authentication requirements, autoplay restrictions, and other barriers are reported as not verified; the harness does not reuse anyone's browser profile or bypass prompts. A passing fixture is not a passing live test.

For the full installed-product check: approve the signed browser add-on in the target profile, confirm **Windows agent connected**, start a known title yourself, then verify the phone shows title/progress and can play/pause, seek and open/close only the contextual menus that the title actually exposes. Repeat in Edge (including the Store PWA if used) and Zen on supported media. Record browser/profile type and per-control outcomes, not account details or viewing history.

To reproduce the tiny test clip from scratch (optional; not a runtime dependency):

```powershell
ffmpeg -f lavfi -i 'color=c=black:s=64x64:r=10:d=5' -c:v libvpx-vp9 -pix_fmt yuv420p -map_metadata -1 -fflags +bitexact -flags:v +bitexact tests/browser-acceptance/fixture.webm
```
