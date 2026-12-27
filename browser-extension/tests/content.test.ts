import assert from 'node:assert/strict';
import { test } from 'node:test';
import { JSDOM } from 'jsdom';
import { build } from 'esbuild';

for (const failure of ['sync', 'async', 'pagehide'] as const) {
  test(`invalidated extension stops safely after ${failure} messaging failure`, async () => {
    const dom = new JSDOM('<title>Netflix</title><video></video>', { url: 'https://www.netflix.com/watch/12345', runScripts: 'outside-only' });
    const timers = new Map<number, () => void>();
    const errors: unknown[] = [];
    let sent = 0;
    dom.window.addEventListener('error', event => { errors.push(event.error); });
    Object.assign(dom.window, {
      browser: { runtime: {
        sendMessage: (message: { type: string }) => {
          sent++;
          if (failure === 'pagehide' && message.type !== 'player.gone') return Promise.resolve({ ok: true });
          const error = new dom.window.Error('Extension context invalidated.');
          if (failure === 'async') return Promise.reject(error);
          throw error;
        },
        onMessage: { addListener: () => {} }
      } },
      setInterval: (callback: () => void) => { timers.set(1, callback); return 1; },
      clearInterval: (id: number) => { timers.delete(id); }
    });
    const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
    dom.window.eval(bundle.outputFiles[0]!.text);
    await new Promise(resolve => setImmediate(resolve));
    dom.window.dispatchEvent(new dom.window.PageTransitionEvent('pagehide'));
    const before = sent;
    dom.window.dispatchEvent(new dom.window.PageTransitionEvent('pageshow', { persisted: true }));
    dom.window.document.querySelector('video')!.dispatchEvent(new dom.window.Event('playing'));
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(timers.size, 0, 'dead extension contexts cannot restart polling on bfcache restoration');
    assert.equal(sent, before, 'detached media listeners cannot message the invalidated extension');
    assert.deepEqual(errors, [], 'synchronous pagehide messaging errors are caught');
    dom.window.close();
  });
}

test('rejected snapshots retry unchanged media and current-document identity follows SPA routes', async () => {
  const dom = new JSDOM('<title>Netflix</title><video></video>', { url: 'https://www.netflix.com/browse', runScripts: 'outside-only' });
  const listeners: ((value: unknown) => unknown)[] = [];
  const timers: (() => void)[] = [];
  let reports = 0;
  let now = 1000;
  dom.window.Date.now = () => now;
  Object.assign(dom.window, {
    browser: { runtime: {
      sendMessage: async (value: { type: string }) => value.type === 'player.state' ? { ok: ++reports > 1 } : undefined,
      onMessage: { addListener: (listener: (value: unknown) => unknown) => listeners.push(listener) }
    } },
    setInterval: (callback: () => void) => { timers.push(callback); return 1; }, clearInterval: () => {}
  });
  const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
  dom.window.eval(bundle.outputFiles[0]!.text);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(reports, 1);
  now += 1000; timers[0]!();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(reports, 2, 'a rejected initial snapshot retries even without a new media state');
  now += 1000; timers[0]!();
  assert.equal(reports, 2, 'an accepted unchanged snapshot is deduplicated');
  dom.reconfigure({ url: 'https://www.netflix.com/watch/12345' });
  const identity = await listeners[0]!({ type: 'player.identity' }) as { instance: string; url: string };
  assert.equal(identity.url, 'https://www.netflix.com/watch/12345');
  assert.equal(typeof identity.instance, 'string');
  dom.window.close();
});

test('content never manufactures natural completion for load, SPA navigation or untrusted events', async () => {
  const dom = new JSDOM('<!doctype html><title>Fixture</title><div id="movie_player"><video></video></div>', {
    url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ', runScripts: 'outside-only'
  });
  const out: { type: string; state?: { ended: boolean; videoId?: string } }[] = [];
  const timers = new Map<number, () => void>();
  let counter = 0;
  Object.assign(dom.window, {
    browser: { runtime: { sendMessage: async (value: { type: string }) => { out.push(value); }, onMessage: { addListener: () => {} } } },
    setInterval: (callback: () => void) => { const id = ++counter; timers.set(id, callback); return id; },
    clearInterval: (id: number) => { timers.delete(id); }
  });
  const video = dom.window.document.querySelector('video')!;
  Object.defineProperty(video, 'ended', { value: true });
  const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
  dom.window.eval(bundle.outputFiles[0]!.text);
  assert.equal(out.at(-1)?.state?.ended, false, 'an already ended element on load is not a natural transition');
  video.dispatchEvent(new dom.window.Event('ended'));
  assert.equal(out.at(-1)?.state?.ended, false, 'untrusted synthetic ended events are rejected');
  dom.reconfigure({ url: 'https://www.youtube.com/watch?v=aaaaaaaaaaa' });
  for (const callback of timers.values()) callback();
  // Force the periodic sampler beyond its rate limit without a real wait.
  dom.window.dispatchEvent(new dom.window.PageTransitionEvent('pagehide'));
  assert.equal(out.at(-1)?.type, 'player.gone');
  assert.equal(timers.size, 0);
  dom.window.dispatchEvent(new dom.window.PageTransitionEvent('pageshow', { persisted: true }));
  assert.equal(out.at(-1)?.state?.videoId, 'aaaaaaaaaaa');
  assert.equal(out.at(-1)?.state?.ended, false, 'navigation and bfcache restoration clear completion');
  assert.equal(timers.size, 1);
  dom.window.dispatchEvent(new dom.window.PageTransitionEvent('pagehide'));
  assert.equal(timers.size, 0, 'restored pages clean up timers again');
  dom.window.close();
});

test('player command acknowledgement is independent of a stalled state snapshot', async () => {
  const dom = new JSDOM('<div data-uia="watch-video"><video></video></div>', {
    url: 'https://www.netflix.com/watch/12345', runScripts: 'outside-only'
  });
  try {
    const video = dom.window.document.querySelector('video')!;
    Object.defineProperties(video, {
      getClientRects: { value: () => [{ width: 10, height: 10 }] },
      readyState: { value: 4 },
      duration: { value: 120 },
      paused: { value: false },
      seekable: { value: { length: 1, start: () => 0, end: () => 120 } }
    });
    let listen!: (message: unknown) => Promise<unknown>;
    let reports = 0;
    Object.assign(dom.window, {
      browser: { runtime: {
        sendMessage: () => { reports++; return new Promise(() => {}); },
        onMessage: { addListener: (handler: typeof listen) => { listen = handler; } }
      } },
      setInterval: () => 1, clearInterval: () => {}
    });
    const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
    dom.window.eval(bundle.outputFiles[0]!.text);
    const result = await Promise.race([
      listen({ type: 'player.command', command: { version: 1, type: 'browser.command', id: 'seek', command: 'seek', position: 10 } }),
      new Promise(resolve => setTimeout(() => resolve('timed out'), 250))
    ]) as { ok?: boolean };
    assert.equal(result.ok, true);
    assert.equal(video.currentTime, 10);
    assert.equal(reports, 2);
  } finally { dom.window.close(); }
});

test('guarded content rejects stale media, source, SPA route and BFCache targets and stops multi-step mutations', async () => {
  const dom = new JSDOM('<div data-uia="watch-video"><video></video><div data-uia="timeline-bar"></div></div>', {
    url: 'https://www.netflix.com/watch/12345', runScripts: 'outside-only'
  });
  const out: Record<string, unknown>[] = [];
  let listen!: (message: unknown) => Promise<{ ok: boolean; routeId?: string }>;
  let plays = 0, pauses = 0, privateSource = 'blob:private-source-A';
  function ready(video: HTMLVideoElement) {
    let paused = true;
    Object.defineProperties(video, {
      getClientRects: { value: () => [{ width: 10, height: 10 }] }, readyState: { value: 4 },
      duration: { value: 120 }, paused: { get: () => paused }, currentSrc: { get: () => privateSource },
      seekable: { value: { length: 1, start: () => 0, end: () => 120 } },
      play: { value: async () => { plays++; paused = false; } }, pause: { value: () => { pauses++; paused = true; } }
    });
  }
  let video = dom.window.document.querySelector('video')!;
  ready(video);
  const bar = dom.window.document.querySelector<HTMLElement>('[data-uia="timeline-bar"]')!;
  Object.defineProperties(bar, {
    getClientRects: { value: () => [{ width: 120, height: 10 }] },
    getBoundingClientRect: { value: () => ({ left: 20, top: 50, width: 120, height: 10 }) }
  });
  Object.assign(dom.window, {
    browser: { runtime: {
      sendMessage: async (message: Record<string, unknown>) => { out.push(message); return { ok: true }; },
      onMessage: { addListener: (handler: typeof listen) => { listen = handler; } }
    } },
    setInterval: () => 1, clearInterval: () => {}
  });
  const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
  const epoch = '11111111-2222-4333-8444-555555555555';
  const reset = () => listen({ type: 'player.routeReset', epoch });
  const identity = () => listen({ type: 'player.identity' });
  const route = async () => (await identity()).routeId!;
  const command = (expectedRouteId: string, name = 'playPause', position?: number) =>
    listen({ type: 'player.command', command: { version: 1, type: 'browser.routedCommand', id: 'fixture', tabId: 1, expectedRouteId, command: name, ...(position === undefined ? {} : { position }) } });
  try {
    dom.window.eval(bundle.outputFiles[0]!.text);
    assert.equal(out[0]!.routeId, undefined, 'legacy state until opt-in');
    await reset();
    const old = await route();
    assert.ok(old); assert.equal((await command(old)).ok, true); assert.equal(plays, 1);
    assert.equal((await route()), old, 'ordinary playback must not rotate');
    privateSource = 'blob:private-source-B';
    assert.equal((await command(old)).ok, false); assert.equal(pauses, 0);
    const sourceChanged = await route(); assert.notEqual(sourceChanged, old);
    const replacement = dom.window.document.createElement('video'); ready(replacement); video.replaceWith(replacement); video = replacement;
    assert.equal((await command(sourceChanged)).ok, false); assert.equal(plays, 1);
    const replaced = await route();
    dom.window.history.pushState({}, '', '/watch/67890');
    assert.equal((await command(replaced)).ok, false);
    const spa = await route();
    let downs = 0, ups = 0, clicks = 0;
    bar.onmousedown = () => { downs++; privateSource = 'blob:private-source-C'; };
    bar.onmouseup = () => { ups++; };
    bar.onclick = () => { clicks++; };
    assert.equal((await command(spa, 'seek', 80)).ok, false);
    assert.equal(downs, 1); assert.equal(ups, 0); assert.equal(clicks, 0, 'replacement during multi-step seek must not receive later mutation');
    const beforeHide = await route();
    dom.window.dispatchEvent(new dom.window.PageTransitionEvent('pagehide'));
    assert.equal((await command(beforeHide)).ok, false);
    dom.window.dispatchEvent(new dom.window.PageTransitionEvent('pageshow', { persisted: true }));
    assert.notEqual(await route(), beforeHide);
    assert.equal((await command(beforeHide)).ok, false);
    await listen({ type: 'player.routeReset', epoch: 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee' });
    const newRoute = await route();
    assert.notEqual(newRoute, beforeHide);
    assert.equal(JSON.stringify(out).includes('blob:private-source'), false, 'never emit private source');
  } finally { dom.window.close(); }
});
