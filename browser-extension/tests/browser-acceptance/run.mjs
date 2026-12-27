// Real-browser adapter acceptance. Test driver + isolated browser profiles only.
import { build } from 'esbuild';
import assert from 'node:assert/strict';
import { spawn, execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { createServer } from 'node:http';
import { mkdir, mkdtemp, readFile, writeFile, realpath, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve, relative, sep } from 'node:path';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';

const base = dirname(fileURLToPath(import.meta.url));
const root = resolve(base, '../..');
const engines = {
  edge: {
    driver: process.env.BEDSIDE_EDGE_DRIVER,
    caps: {
      browserName: 'MicrosoftEdge',
      'ms:edgeOptions': {
        ...(process.env.BEDSIDE_EDGE_BIN ? {binary: process.env.BEDSIDE_EDGE_BIN} : {}),
        args: ['--headless=new', '--window-size=1280,900', '--no-first-run', '--disable-background-networking']
      }
    }
  },
  zen: {
    driver: process.env.BEDSIDE_GECKO_DRIVER,
    caps: { browserName: 'firefox' }
  }
};
const chosen = process.argv[2] ? [process.argv[2]] : ['edge', 'zen'];
assert.ok(process.argv.length <= 3 && chosen.every(browser => browser === 'edge' || browser === 'zen'), 'Expected edge or zen');
const read = (file) => readFile(join(root, file), 'utf8');
const fixture = {youtube: await read('tests/fixtures/youtube.html'), netflix: await read('tests/fixtures/netflix.html')};
const bundle = await build({ absWorkingDir: root, write: false, bundle: true, globalName: 'BedsideUnderTest',
  format: 'iife', stdin: { resolveDir: root, contents: "export {YoutubeAdapter} from './src/adapters/youtube'; export {NetflixAdapter} from './src/adapters/netflix';" } });
const browserCode = bundle.outputFiles[0].text;
const scratchRoot = resolve(tmpdir());
const profiles = await mkdtemp(join(scratchRoot, 'bedside-browser-acceptance-'));
let zenCleanupConfirmed = true;
engines.edge.caps['ms:edgeOptions'].args.push('--user-data-dir=' + join(profiles, 'edge'));
const delay = (ms) => new Promise(resolve => setTimeout(resolve, ms));
const execFileAsync = promisify(execFile);
const bind = (server) => new Promise((ok, reject) => {
  server.once('error', reject);
  server.listen(0, '127.0.0.1', () => ok(server.address().port));
});
const reservePort = async () => {
  const reserve = createServer();
  const port = await bind(reserve);
  await new Promise(ok => reserve.close(ok));
  return port;
};
const media = await readFile(join(base,'fixture.webm'));
const bootstrap = [
  "const video = document.querySelector('video'); video.muted = true; video.src = '/fixture.webm'; video.preload = 'auto';",
  "document.querySelector('.ytp-subtitles-button')?.addEventListener('click', e => e.target.setAttribute('aria-pressed', e.target.getAttribute('aria-pressed') === 'true' ? 'false' : 'true'));",
  "document.querySelector('[data-uia=player-skip-intro]')?.addEventListener('click', () => {if(!document.querySelector('[data-uia=player-skip-intro]').hasAttribute('data-fixture-noop'))video.currentTime = 3;});",
  "document.querySelector('[data-uia=control-next]')?.addEventListener('click', () => history.pushState({}, '', '/watch/2'));",
  "const audio = document.querySelector('[data-uia=control-audio-subtitle]'); if(audio){ audio.removeAttribute('aria-expanded'); audio.setAttribute('aria-controls','unused audio-menu'); audio.addEventListener('click', () => {const existing = document.getElementById('audio-menu'); if(existing){ if(audio.hasAttribute('data-fixture-ambiguous')){const extra=document.createElement('div'); extra.id='second-menu'; extra.setAttribute('role','listbox'); extra.textContent='Other menu'; document.body.append(extra); return;} existing.remove(); return; } const menu=document.createElement('div'); menu.id='audio-menu'; menu.setAttribute('role','listbox'); menu.textContent='Audio options'; document.body.append(menu); }); }"
].join('\n');

async function eventually(fn, description, ms=8000) {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    const value = await fn();
    if (value) return value;
    await delay(100);
  }
  throw new Error(description + ' timed out');
}

// Zen's Windows launcher may exit successfully while its new profile's
// child processes continue running. Start an explicitly owned headless
// profile, then use GeckoDriver's documented --connect-existing. Do not
// attach to a user browser or relax the driver's origin/system access.
async function ownedZen(profile, marionettePort, cleanup = false) {
  const script = [
    "$ErrorActionPreference='Stop'",
    "$profile=$env:BEDSIDE_MATRIX_OWNED_PROFILE",
    "$binary=$env:BEDSIDE_MATRIX_OWNED_BINARY",
    "$port=[int]$env:BEDSIDE_MATRIX_OWNED_PORT",
    "function Get-OwnedZen { Get-CimInstance Win32_Process -Filter \"Name='zen.exe'\" | Where-Object { $_.ExecutablePath -and $_.ExecutablePath.Equals($binary,[StringComparison]::OrdinalIgnoreCase) -and $_.CommandLine -and $_.CommandLine.IndexOf($profile,[StringComparison]::OrdinalIgnoreCase) -ge 0 } }",
    "$owners=@(Get-OwnedZen)",
    "if($env:BEDSIDE_MATRIX_CLEANUP -eq '1'){ foreach($owner in $owners){ $fresh=Get-CimInstance Win32_Process -Filter \"ProcessId=$($owner.ProcessId)\" -ErrorAction SilentlyContinue; if($fresh -and $fresh.CreationDate -eq $owner.CreationDate -and $fresh.ExecutablePath -and $fresh.ExecutablePath.Equals($binary,[StringComparison]::OrdinalIgnoreCase) -and $fresh.CommandLine -and $fresh.CommandLine.IndexOf($profile,[StringComparison]::OrdinalIgnoreCase) -ge 0){ Stop-Process -Id $fresh.ProcessId -ErrorAction SilentlyContinue } }; $until=[DateTime]::UtcNow.AddSeconds(5); do { $remaining=@(Get-OwnedZen); if(!$remaining.Count){ break }; Start-Sleep -Milliseconds 250 } while([DateTime]::UtcNow -lt $until); if($remaining.Count){ throw 'Owned Zen processes did not exit.' }; $listeners=@(Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object { $_.LocalPort -eq $port }); if($listeners.Count){ throw 'Reserved Marionette endpoint did not close.' }; Write-Output 'clean'; exit 0 }",
    "$listeners=@(Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object { $_.LocalPort -eq $port })",
    "if(!$listeners.Count){ Write-Output 'waiting'; exit 0 }",
    "$ids=@($owners | ForEach-Object { $_.ProcessId })",
    "if(@($listeners | Where-Object { $_.LocalAddress -notin @('127.0.0.1','::1') -or $_.OwningProcess -notin $ids }).Count){ throw 'Marionette listener is not owned and loopback-only.' }",
    "Write-Output 'ready'"
  ].join('; ');
  const { stdout } = await execFileAsync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script], {
    windowsHide: true, timeout: cleanup ? 15000 : 5000,
    env: { ...process.env, BEDSIDE_MATRIX_OWNED_PROFILE: profile,
      BEDSIDE_MATRIX_OWNED_BINARY: resolve(process.env.BEDSIDE_ZEN_BIN),
      BEDSIDE_MATRIX_OWNED_PORT: String(marionettePort), BEDSIDE_MATRIX_CLEANUP: cleanup ? '1' : '0' }
  });
  if (cleanup) {
    assert.equal(stdout.trim(), 'clean', 'Owned Zen process and endpoint cleanup not confirmed');
    return true;
  }
  return stdout.trim() === 'ready';
}

async function wd(browser, port, origin) {
  const engine = engines[browser];
  assert.ok(engine?.driver && (browser !== 'zen' || process.env.BEDSIDE_ZEN_BIN), 'Missing WebDriver or Zen executable path');
  const log = [];
  let child, launcher, zenProfile, marionettePort, id;
  const capture = process => {
    process.stderr.on('data', chunk => log.push(String(chunk)));
    process.stdout.on('data', chunk => log.push(String(chunk)));
    process.on('error', err => log.push(err.message));
  };
  async function request(path, data, method) {
    const response = await fetch('http://127.0.0.1:' + port + path, {
      method: method ?? (data ? 'POST' : 'GET'),
      ...(data ? {headers: {'Content-Type': 'application/json'}, body: JSON.stringify(data)} : {}),
      signal: AbortSignal.timeout(35000)
    });
    const result = await response.json();
    if (!response.ok) throw new Error(result.value?.message ?? String(response.status));
    return result.value;
  }
  try {
    if (browser === 'zen') {
      zenProfile = join(profiles, 'zen');
      zenCleanupConfirmed = false;
      await mkdir(zenProfile);
      // The fixture HTTP server is a known loopback listener that is not
      // owned by Zen. Prove the ownership check rejects it before starting
      // or connecting any browser session.
      await assert.rejects(ownedZen(zenProfile, Number(new URL(origin).port)), /Marionette listener is not owned and loopback-only/);
      console.log(JSON.stringify({browser:'zen', test:'reject-unowned-loopback-listener', status:'pass'}));
      marionettePort = await reservePort();
      // Same isolated new-instance/profile model as signed-consent smoke,
      // with the supported headless Marionette testing protocol, local-only.
      await writeFile(join(zenProfile, 'user.js'), [
        'user_pref("browser.aboutwelcome.enabled", false);',
        'user_pref("browser.shell.checkDefaultBrowser", false);',
        'user_pref("browser.startup.homepage_override.mstone", "ignore");',
        'user_pref("browser.startup.firstrunSkipsHomepage", true);',
        'user_pref("browser.startup.page", 0);',
        'user_pref("browser.startup.homepage", "about:blank");',
        'user_pref("remote.force-local", true);',
        'user_pref("marionette.port", ' + marionettePort + ');'
      ].join('\n') + '\n');
      launcher = spawn(process.env.BEDSIDE_ZEN_BIN,
        ['-new-instance', '-no-remote', '-profile', zenProfile, '--marionette', '-headless', '-wait-for-browser', '-width', '1280', '-height', '900', 'about:blank'],
        {windowsHide: true});
      capture(launcher);
      await eventually(() => ownedZen(zenProfile, marionettePort), 'owned loopback Zen Marionette listener', 20000);
      child = spawn(engine.driver, ['--host', '127.0.0.1', '--port', String(port), '--connect-existing',
        '--marionette-host', '127.0.0.1', '--marionette-port', String(marionettePort)], {windowsHide: true});
    } else {
      child = spawn(engine.driver, ['--port=' + port], {windowsHide: true});
    }
    capture(child);
    await eventually(() => request('/status').then(() => true).catch(() => false), 'WebDriver startup');
    const session = await request('/session', {capabilities: {alwaysMatch: engine.caps}});
    if (browser === 'zen') {
      assert.equal(typeof session.capabilities['moz:profile'], 'string', 'WebDriver did not identify its Zen profile');
      assert.equal((await realpath(session.capabilities['moz:profile'])).toLowerCase(), (await realpath(zenProfile)).toLowerCase(), 'WebDriver must own the disposable Zen profile');
      assert.ok(await ownedZen(zenProfile, marionettePort), 'Zen listener changed before synthetic navigation');
      console.log(JSON.stringify({browser:'zen', test:'owned-loopback-marionette', status:'pass'}));
    }
    // Never direct subsequent commands, including DELETE, to an
    // unverified Zen session. Its driver and owned process cleanup still run.
    id = session.sessionId;
    const run = (path, data) => request('/session/' + id + path, data);
    await run('/timeouts', {pageLoad:20000, script:10000});
    const js = (script, args=[]) => run('/execute/sync', {script,args});
    const call = (method, args=[]) => run('/execute/async', {
      script: "const callback=arguments[arguments.length-1]; Promise.resolve().then(()=>window.adapter[arguments[0]](...arguments[1])).then(value=>callback({value:value??null}), error=>callback({error:error.message}));",
      args: [method,args]
    }).then(reply => {
      if (reply.error) throw new Error(reply.error);
      return reply.value;
    });
    // Production route admission is exercised against an explicit synthetic
    // canonical URL. The actual document and all media/network requests stay
    // on loopback; no public host mapping, extension install or user profile.
    const installAdapter = (name, site) => js(browserCode + "\n" + [
      "const fixtureOrigin = arguments[1] === 'youtube' ? 'https://www.youtube.com' : 'https://www.netflix.com';",
      "const fixtureDocument = new Proxy(document, {get(target,key){",
      " if(key === 'location') return new URL(location.pathname + location.search + location.hash, fixtureOrigin);",
      " const value=Reflect.get(target,key,target); return typeof value === 'function' ? value.bind(target) : value;",
      "}});",
      "window.adapter = new BedsideUnderTest[arguments[0]](fixtureDocument);"
    ].join("\n"), [name,site]);
    for (const [site, adapter, route] of [['youtube','YoutubeAdapter','/watch?v=jNQXAC9IVRw'],['netflix','NetflixAdapter','/watch/1']]) {
      await run('/url', {url: origin + '/' + site});
      // Fixture paths emulate the real site's route, without mapping any public domain to localhost.
      await js('history.replaceState({}, "", arguments[0]);', [route]);
      await installAdapter(adapter, site);
      const state = () => call('state', [false]);
      const execute = (command, position) => call('execute', position === undefined ? [command] : [command,position]);
      const initial = await eventually(async() => {
        const value = await state();
        return value.capabilities.includes('seek') && value;
      }, site + ' fixture seekable media');
      assert.equal(initial.title, site === 'youtube' ? 'A quiet room' : 'Evening episode');
      assert.equal(initial.paused, true);
      await execute('playPause');
      assert.equal((await state()).paused, false);
      await execute('playPause');
      assert.equal((await state()).paused, true);
      await execute('seek', 1);
      assert.ok(Math.abs((await state()).position - 1) < 0.1);
      if (site === 'youtube') {
        await call('ensurePlaying', ['jNQXAC9IVRw']);
        assert.equal((await state()).paused, false);
        await call('ensurePlaying', ['jNQXAC9IVRw']);
        assert.equal((await state()).paused, false, 'already-playing queue intent never pauses');
        await execute('playPause');
        await execute('subtitles');
        assert.equal(await js("return document.querySelector('.ytp-subtitles-button').getAttribute('aria-pressed');"),'true');
        await execute('subtitles');
        assert.equal(await js("return document.querySelector('.ytp-subtitles-button').getAttribute('aria-pressed');"),'false');
        await js("document.querySelector('.ytp-subtitles-button').removeAttribute('aria-pressed');");
        assert.ok(!(await state()).capabilities.includes('subtitles'));
        await js("document.querySelector('#movie_player').classList.add('ad-showing');");
        assert.ok(!(await state()).capabilities.includes('playPause'));
        await js("const owner=document.querySelector('#movie_player'); owner.classList.remove('ad-showing'); owner.setAttribute('video-id','jNQXAC9IVRw');");
        assert.ok((await state()).capabilities.includes('playPause'));
        await js("const video=document.querySelector('video'); video.src='/fixture.webm?replacement=1'; video.load();");
        await eventually(() => js("const video=document.querySelector('video'); return video.readyState>0 && video.currentSrc.includes('?replacement=1');"), 'replacement media ready');
        assert.ok(!(await state()).capabilities.includes('playPause'), 'early ready source is quarantined');
        await js("history.replaceState({}, '', '/watch?v=abcdefghijk'); document.querySelector('#movie_player').removeAttribute('video-id');");
        assert.ok(!(await state()).capabilities.includes('playPause'), 'no rebind without matching public evidence');
        await js("document.querySelector('#movie_player').setAttribute('video-id','abcdefghijk');");
        assert.ok((await state()).capabilities.includes('playPause'), 'matching route can reacquire ready replacement');
        await assert.rejects(call('ensurePlaying', ['jNQXAC9IVRw']), /not available/);
      } else {
        // A no-op click during real HTML5 progress is not a successful skip.
        await execute('seek', 0);
        await execute('playPause');
        await js("document.querySelector('[data-uia=player-skip-intro]').setAttribute('data-fixture-noop','');");
        await assert.rejects(execute('skipIntro'), /did not confirm/);
        assert.equal((await state()).paused, false);
        await execute('playPause');
        await execute('seek', 0);
        await js("document.querySelector('[data-uia=player-skip-intro]').removeAttribute('data-fixture-noop');");
        await execute('skipIntro');
        assert.ok((await state()).position >= 2.9);
        assert.ok(!(await state()).capabilities.includes('skipRecap'));
        await execute('audio');
        assert.equal(await js("return !!document.getElementById('audio-menu');"),true);
        await execute('subtitles');
        assert.equal(await js("return !!document.getElementById('audio-menu');"),false);
        await execute('audio');
        await js("const button=document.querySelector('[data-uia=control-audio-subtitle]'); button.setAttribute('aria-controls','unused audio-menu second-menu'); button.setAttribute('data-fixture-ambiguous','');");
        await assert.rejects(execute('subtitles'), /ambiguous/);
        assert.equal(await js("return !!document.getElementById('audio-menu') && !!document.getElementById('second-menu');"), true, 'ambiguity is not confirmed closure');
        await js("document.getElementById('audio-menu').remove(); document.getElementById('second-menu').remove();");
        await execute('nextEpisode');
        assert.equal(await js('return location.pathname;'),'/watch/2');
        await js("history.replaceState({}, '', '/browse');");
        assert.ok(!(await state()).capabilities.includes('playPause'));
      }
      console.log(JSON.stringify({browser, version:session.capabilities.browserVersion, site, test:'fixture-real-browser-adapter', status:'pass'}));
    }

  } catch (error) {
    console.error(log.join('').slice(-2000));
    throw error;
  } finally {
    if (id) await request('/session/' + id, undefined, 'DELETE').catch(() => {});
    if (child && child.exitCode === null && child.signalCode === null) {
      const exited = once(child, 'exit');
      child.kill();
      await Promise.race([exited, delay(5000)]).catch(() => {});
    }
    if (zenProfile && marionettePort) {
      await ownedZen(zenProfile, marionettePort, true);
      zenCleanupConfirmed = true;
      console.log(JSON.stringify({browser:'zen', test:'owned-process-and-endpoint-cleanup', status:'pass'}));
    }
    if (launcher && launcher.exitCode === null && launcher.signalCode === null) {
      const exited = once(launcher, 'exit');
      launcher.kill();
      await Promise.race([exited, delay(5000)]).catch(() => {});
    }
  }
}

const server = createServer((req,res) => {
  const path = new URL(req.url ?? '/', 'http://127.0.0.1').pathname;
  if (path === '/fixture.webm') {
    const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range ?? '');
    const start = Number(range?.[1] ?? 0), end = Math.min(Number(range?.[2] || media.length-1), media.length-1);
    if (start > end) { res.writeHead(416, {'Content-Range': 'bytes */' + media.length}); res.end(); return; }
    res.writeHead(range ? 206 : 200, {'Content-Type':'video/webm','Accept-Ranges':'bytes','Content-Length': end-start+1, ...(range?{'Content-Range': 'bytes '+start+'-'+end+'/'+media.length}:{})});
    res.end(media.subarray(start,end+1));
  } else {
    const site = path.slice(1);
    const html = Object.hasOwn(fixture,site) ? fixture[site] : null;
    if (!html) { res.writeHead(404); res.end(); return; }
    res.writeHead(200, {'Content-Type':'text/html; charset=utf-8', 'Content-Security-Policy':"default-src 'self'; script-src 'self' 'unsafe-inline'; media-src 'self'; connect-src 'self'; style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'none'; form-action 'none'"});
    res.end(html.replace('</body>','<script>'+bootstrap+'</script></body>'));
  }
});
try {
  const http = await bind(server);
  for (const browser of chosen) {
    const port = await reservePort();
    await wd(browser,port,'http://127.0.0.1:'+http);
  }
} finally {
  server.close();
  const scratch = relative(scratchRoot, resolve(profiles));
  assert.ok(scratch.startsWith('bedside-browser-acceptance-') && !scratch.includes(sep), 'Unexpected scratch profile path');
  if (zenCleanupConfirmed) await rm(profiles,{recursive:true,force:true,maxRetries:3});
  else console.error('Owned Zen cleanup was not confirmed; retaining disposable scratch profile.');
}
