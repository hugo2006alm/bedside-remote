// Real-browser adapter acceptance. Test driver + isolated browser profiles only.
import { build } from 'esbuild';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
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
        args: ['--headless=new', '--window-size=1280,900', '--no-first-run']
      }
    }
  },
  zen: {
    driver: process.env.BEDSIDE_GECKO_DRIVER,
    caps: {
      browserName: 'firefox',
      'moz:firefoxOptions': {binary: process.env.BEDSIDE_ZEN_BIN, args: ['-headless', '-wait-for-browser', '-width', '1280', '-height', '900']}
    }
  }
};
const chosen = process.argv[2] ? [process.argv[2]] : ['edge', 'zen'];
const live = process.env.BEDSIDE_PUBLIC_SMOKE === '1';
const read = (file) => readFile(join(root, file), 'utf8');
const fixture = {youtube: await read('tests/fixtures/youtube.html'), netflix: await read('tests/fixtures/netflix.html')};
const bundle = await build({ absWorkingDir: root, write: false, bundle: true, globalName: 'BedsideUnderTest',
  format: 'iife', stdin: { resolveDir: root, contents: "export {YoutubeAdapter} from './src/adapters/youtube'; export {NetflixAdapter} from './src/adapters/netflix';" } });
const browserCode = bundle.outputFiles[0].text;
const profiles = await mkdtemp(join(tmpdir(), 'bedside-browser-acceptance-'));
engines.edge.caps['ms:edgeOptions'].args.push('--user-data-dir=' + join(profiles, 'edge'));
const delay = (ms) => new Promise(resolve => setTimeout(resolve, ms));
const bind = (server) => new Promise((ok, reject) => {
  server.once('error', reject);
  server.listen(0, '127.0.0.1', () => ok(server.address().port));
});
const media = await readFile(join(base,'fixture.webm'));
const bootstrap = [
  "const video = document.querySelector('video'); video.muted = true; video.src = '/fixture.webm'; video.preload = 'auto';",
  "document.querySelector('.ytp-subtitles-button')?.addEventListener('click', e => e.target.setAttribute('aria-pressed', e.target.getAttribute('aria-pressed') === 'true' ? 'false' : 'true'));",
  "document.querySelector('[data-uia=player-skip-intro]')?.addEventListener('click', () => {video.currentTime = 3;});",
  "document.querySelector('[data-uia=control-next]')?.addEventListener('click', () => history.pushState({}, '', '/watch/2'));",
  "const audio = document.querySelector('[data-uia=control-audio-subtitle]'); if(audio){ audio.removeAttribute('aria-expanded'); audio.setAttribute('aria-controls','unused audio-menu'); audio.addEventListener('click', () => {const existing = document.getElementById('audio-menu'); if(existing){ existing.remove(); return; } const menu=document.createElement('div'); menu.id='audio-menu'; menu.setAttribute('role','listbox'); menu.textContent='Audio options'; document.body.append(menu); }); }"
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

async function wd(browser, port, origin) {
  const engine = engines[browser];
  assert.ok(engine?.driver && (browser !== 'zen' || process.env.BEDSIDE_ZEN_BIN), 'Missing WebDriver or Zen executable path');
  const log = [];
  const child = spawn(engine.driver, browser === 'edge' ? ['--port=' + port] : ['--port', String(port)], {windowsHide: true});
  child.stderr.on('data', chunk => log.push(String(chunk))); child.stdout.on('data', chunk => log.push(String(chunk)));
  child.on('error', err => log.push(err.message));
  let id;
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
    await eventually(() => request('/status').then(() => true).catch(() => false), 'WebDriver startup');
    const session = await request('/session', {capabilities: {alwaysMatch: engine.caps}});
    id = session.sessionId;
    const run = (path, data) => request('/session/' + id + path, data);
    await run('/timeouts', {pageLoad:20000, script:10000});
    const js = (script, args=[]) => run('/execute/sync', {script,args});
    const click = async (target) => {
      const key = target['element-6066-11e4-a52e-4f735466cecf'];
      await run('/element/' + key + '/click', {});
    };
    const call = (method, args=[]) => run('/execute/async', {
      script: "const callback=arguments[arguments.length-1]; Promise.resolve().then(()=>window.adapter[arguments[0]](...arguments[1])).then(value=>callback({value:value??null}), error=>callback({error:error.message}));",
      args: [method,args]
    }).then(reply => {
      if (reply.error) throw new Error(reply.error);
      return reply.value;
    });
    const installAdapter = (name) => js(browserCode + "\nwindow.adapter = new BedsideUnderTest[arguments[0]](document);", [name]);
    for (const [site, adapter, route] of [['youtube','YoutubeAdapter','/watch?v=jNQXAC9IVRw'],['netflix','NetflixAdapter','/watch/1']]) {
      await run('/url', {url: origin + '/' + site});
      // Fixture paths emulate the real site's route, without mapping any public domain to localhost.
      await js('history.replaceState({}, "", arguments[0]);', [route]);
      await installAdapter(adapter);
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
        await execute('subtitles');
        assert.equal(await js("return document.querySelector('.ytp-subtitles-button').getAttribute('aria-pressed');"),'true');
        await execute('subtitles');
        assert.equal(await js("return document.querySelector('.ytp-subtitles-button').getAttribute('aria-pressed');"),'false');
        await js("document.querySelector('.ytp-subtitles-button').removeAttribute('aria-pressed');");
        assert.ok(!(await state()).capabilities.includes('subtitles'));
        await js("document.querySelector('#movie_player').classList.add('ad-showing');");
        assert.ok(!(await state()).capabilities.includes('playPause'));
      } else {
        await execute('skipIntro');
        assert.ok((await state()).position >= 2.9);
        assert.ok(!(await state()).capabilities.includes('skipRecap'));
        await execute('audio');
        assert.equal(await js("return !!document.getElementById('audio-menu');"),true);
        await execute('subtitles');
        assert.equal(await js("return !!document.getElementById('audio-menu');"),false);
        await execute('nextEpisode');
        assert.equal(await js('return location.pathname;'),'/watch/2');
        await js("history.replaceState({}, '', '/browse');");
        assert.ok(!(await state()).capabilities.includes('playPause'));
      }
      console.log(JSON.stringify({browser, version:session.capabilities.browserVersion, site, test:'fixture-real-browser-adapter', status:'pass'}));
    }
    if (live) {
      // Only public pages in a blank WebDriver profile. Never authenticate or interact with DRM.
      for (const [site,url,adapter] of [
        ['youtube',browser === 'zen' ? 'https://www.youtube.com/embed/aqz-KE-bpKQ' : 'https://www.youtube.com/watch?v=jNQXAC9IVRw','YoutubeAdapter'],
        ['netflix','https://www.netflix.com/watch/80057281','NetflixAdapter']
      ]) {
        try {
          await run('/url', {url});
          await eventually(() => js('return [arguments[0], arguments[1]].includes(location.hostname);', [new URL(url).hostname, site === 'youtube' ? 'consent.youtube.com' : 'www.netflix.com']), 'Expected public host');
          if (site === 'youtube') {
            // Only click the documented rejection UI in this blank profile if offered.
            const matches = await eventually(async () => {
              const choices = await run('/elements', {using:'xpath',value:"//button[translate(normalize-space(.), 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', 'abcdefghijklmnopqrstuvwxyz')='reject all' or translate(normalize-space(.), 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', 'abcdefghijklmnopqrstuvwxyz')='rejeitar tudo' or translate(normalize-space(.), 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', 'abcdefghijklmnopqrstuvwxyz')='rejeitar todos']"});
              return choices.length > 0 && choices;
            }, 'Optional-cookie rejection button', 3500).catch(() => []);
            if (matches.length) {
              await click(matches[0]);
              await eventually(() => js("return !document.querySelector('tp-yt-iron-overlay-backdrop[opened]');"), 'YouTube consent modal closing');
            }
            await eventually(() => js("return location.hostname === 'www.youtube.com' && location.pathname === arguments[0];", [new URL(url).pathname]), 'YouTube public player after consent');
          }
          await installAdapter(adapter);
          let initial = await eventually(async () => {
            const value=await call('state',[false]);
            return value.capabilities.includes('playPause') && value;
          }, 'Public playable media', 7000);
          if (site === 'youtube' && initial.paused) {
            // A tester starts this public title normally. Do not override autoplay rules.
            let started = false, clickError;
            for (const selector of ['#movie_player .ytp-large-play-button','#movie_player .ytp-play-button','#movie_player video']) {
              const elements = await run('/elements', {using:'css selector',value:selector});
              if (!elements.length) continue;
              try { await click(elements[0]); started = true; break; }
              catch (error) { clickError = error; }
            }
            if (!started) {
              const blocked = await js("return !!document.querySelector('[aria-modal=true],tp-yt-iron-overlay-backdrop[opened]');");
              if (blocked) throw clickError ?? new Error('YouTube has a blocking dialog.');
              // YouTube's ordinary K shortcut, with a real WebDriver key action
              // when the headless layout won't expose its Play button to hit testing.
              await run('/actions', {actions:[{type:'key',id:'local-play',actions:[{type:'keyDown',value:'k'},{type:'keyUp',value:'k'}]}]});
            }
            initial = await eventually(async () => {
              const value=await call('state',[false]);
              return value.capabilities.includes('playPause') && !value.paused && value;
            }, 'Playback after normal YouTube Play button click', 7000);
          }
          await call('execute',['playPause']);
          assert.notEqual((await call('state',[false])).paused,initial.paused);
          const verified = ['playPause'];
          if (site === 'youtube' && initial.capabilities.includes('seek') && initial.duration > 10) {
            const target = 5;
            await call('execute',['seek',target]);
            await eventually(async()=>Math.abs((await call('state',[false])).position-target)<1, 'Public YouTube seek');
            verified.push('seek');
          }
          await call('execute',['playPause']);
          assert.equal((await call('state',[false])).paused,initial.paused);
          if (site === 'youtube' && initial.capabilities.includes('subtitles')) {
            await call('execute',['subtitles']);
            await call('execute',['subtitles']);
            verified.push('subtitles');
          }
          console.log(JSON.stringify({browser,site,test:'live-public-adapter',status:'pass',verified}));
        } catch (error) {
          const page = await js("return { host: location.hostname, path: location.pathname, videoCount: document.querySelectorAll('video').length, hasLoginForm: !!document.querySelector('input[type=password]'), ...(location.hostname.endsWith('youtube.com') ? { consentButtons:[...document.querySelectorAll('[aria-modal=true] button')].map(button=>button.getAttribute('aria-label')||button.innerText).filter(Boolean).slice(0,8) } : {}) };").catch(()=>null);
          console.log(JSON.stringify({browser,site,test:'live-public-adapter',status:'not-verified',reason:error.message,page}));
        }
      }
    }
  } catch (error) {
    console.error(log.join('').slice(-2000));
    throw error;
  } finally {
    if (id) await request('/session/' + id, undefined, 'DELETE').catch(() => {});
    child.kill();
  }
}

const server = createServer((req,res) => {
  if (req.url === '/fixture.webm') {
    const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range ?? '');
    const start = Number(range?.[1] ?? 0), end = Math.min(Number(range?.[2] || media.length-1), media.length-1);
    if (start > end) { res.writeHead(416, {'Content-Range': 'bytes */' + media.length}); res.end(); return; }
    res.writeHead(range ? 206 : 200, {'Content-Type':'video/webm','Accept-Ranges':'bytes','Content-Length': end-start+1, ...(range?{'Content-Range': 'bytes '+start+'-'+end+'/'+media.length}:{})});
    res.end(media.subarray(start,end+1));
  } else {
    const site = req.url.slice(1);
    const html = Object.hasOwn(fixture,site) ? fixture[site] : null;
    if (!html) { res.writeHead(404); res.end(); return; }
    res.writeHead(200, {'Content-Type':'text/html; charset=utf-8'});
    res.end(html.replace('</body>','<script>'+bootstrap+'</script></body>'));
  }
});
try {
  const http = await bind(server);
  for (const browser of chosen) {
    const reserve = createServer();
    const port = await bind(reserve);
    await new Promise(ok => reserve.close(ok));
    await wd(browser,port,'http://127.0.0.1:'+http);
  }
} finally {
  server.close();
  await rm(profiles,{recursive:true,force:true,maxRetries:3}).catch(() => {});
}
