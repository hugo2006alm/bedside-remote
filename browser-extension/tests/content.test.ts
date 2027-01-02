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


test('YouTube route-specific owner revokes guarded leases through a watch-to-Shorts transition and ambiguity', async () => {
  const dom = new JSDOM('<div id="movie_player"><video></video></div><ytd-reel-video-renderer is-active><video></video></ytd-reel-video-renderer>', {
    url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ', runScripts: 'outside-only'
  });
  const doc = dom.window.document;
  const out: Record<string, unknown>[] = [];
  let listen!: (message: unknown) => Promise<{ ok: boolean; routeId?: string }>;
  const counts = { watch: 0, short: 0, duplicate: 0 };
  function ready(video: HTMLVideoElement, owner: keyof typeof counts) {
    let paused = true;
    Object.defineProperties(video, {
      getClientRects: { value: () => [{ width: 10, height: 10 }] }, readyState: { value: 4 }, duration: { value: 120 }, paused: { get: () => paused },
      seekable: { value: { length: 1, start: () => 0, end: () => 120 } },
      play: { value: async () => { counts[owner]++; paused = false; } }, pause: { value: () => { counts[owner]++; paused = true; } }
    });
    Object.defineProperty(video.parentElement!, 'getClientRects', { value: () => [{ width: 10, height: 10 }] });
  }
  ready(doc.querySelector<HTMLVideoElement>('#movie_player video')!, 'watch');
  ready(doc.querySelector<HTMLVideoElement>('ytd-reel-video-renderer video')!, 'short');
  Object.assign(dom.window, {
    browser: { runtime: {
      sendMessage: async (message: Record<string, unknown>) => { out.push(message); return { ok: true }; },
      onMessage: { addListener: (handler: typeof listen) => { listen = handler; } }
    } },
    setInterval: () => 1, clearInterval: () => {}
  });
  const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
  const route = async () => (await listen({ type: 'player.identity' })).routeId!;
  const command = (expectedRouteId: string) => listen({ type: 'player.command', command: { version: 1, type: 'browser.routedCommand', id: 'fixture', tabId: 1, expectedRouteId, command: 'playPause' } });
  try {
    dom.window.eval(bundle.outputFiles[0]!.text);
    await listen({ type: 'player.routeReset', epoch: '11111111-2222-4333-8444-555555555555' });
    const watch = await route(); assert.equal((await command(watch)).ok, true); assert.deepEqual(counts, { watch: 1, short: 0, duplicate: 0 });
    dom.window.history.pushState({}, '', '/shorts/abcdefghijk');
    assert.equal((await command(watch)).ok, false);
    const short = await route(); assert.notEqual(short, watch);
    assert.equal((await command(short)).ok, true); assert.deepEqual(counts, { watch: 1, short: 1, duplicate: 0 });
    const duplicate = doc.createElement('ytd-reel-video-renderer'); duplicate.setAttribute('is-active', ''); doc.body.append(duplicate);
    const video = doc.createElement('video'); duplicate.append(video); ready(video, 'duplicate');
    assert.equal((await command(short)).ok, false);
    const unknown = await route(); assert.notEqual(unknown, short);
    assert.equal((await command(unknown)).ok, false);
    assert.deepEqual(counts, { watch: 1, short: 1, duplicate: 0 });
    const state = out.filter(message => message.type === 'player.state').at(-1)?.state as { capabilities: unknown[] };
    assert.equal(state.capabilities.length, 0);
    duplicate.remove(); const recovered = await route(); assert.notEqual(recovered, unknown);
    assert.equal((await command(recovered)).ok, true); assert.deepEqual(counts, { watch: 1, short: 2, duplicate: 0 });
  } finally { dom.window.close(); }
});


for (const variant of ['watch', 'shorts'] as const) {
  for (const marked of [true, false]) {
    test(`YouTube retained media cannot take a fresh ${variant} lease after URL-only navigation (marker ${marked})`, async () => {
      const previous = 'dQw4w9WgXcQ';
      const next = 'abcdefghijk';
      const short = variant === 'shorts';
      const path = (id: string) => short ? '/shorts/' + id : '/watch?v=' + id;
      const marker = marked ? ` video-id="${previous}"` : '';
      const markup = short ? `<ytd-reel-video-renderer is-active${marker}><video></video></ytd-reel-video-renderer>` :
        `<ytd-watch-flexy${marker}><div id="movie_player"><video></video></div></ytd-watch-flexy>`;
      const dom = new JSDOM(markup, { url: 'https://www.youtube.com' + path(previous), runScripts: 'outside-only' });
      const doc = dom.window.document;
      const video = doc.querySelector('video')!;
      const owner = short ? doc.querySelector('ytd-reel-video-renderer')! : doc.querySelector('ytd-watch-flexy')!;
      let hits = 0, paused = true, source = 'blob:local-fixture-a';
      Object.defineProperties(video, {
        getClientRects: { value: () => [{ width: 10, height: 10 }] }, readyState: { value: 4 }, duration: { value: 120 }, paused: { get: () => paused }, currentSrc: { get: () => source },
        seekable: { value: { length: 1, start: () => 0, end: () => 120 } },
        play: { value: async () => { hits++; paused = false; } }, pause: { value: () => { hits++; paused = true; } }
      });
      Object.defineProperty(video.parentElement!, 'getClientRects', { value: () => [{ width: 10, height: 10 }] });
      let listen!: (message: unknown) => Promise<{ ok?: boolean; routeId?: string }>;
      Object.assign(dom.window, {
        browser: { runtime: {
          sendMessage: async () => ({ ok: true }),
          onMessage: { addListener: (handler: typeof listen) => { listen = handler; } }
        } },
        setInterval: () => 1, clearInterval: () => {}
      });
      try {
        const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
        dom.window.eval(bundle.outputFiles[0]!.text);
        const route = async () => (await listen({ type: 'player.identity' })).routeId!;
        const command = (expectedRouteId: string) => listen({ type: 'player.command', command: { version: 1, type: 'browser.routedCommand', id: 'fixture', tabId: 1, expectedRouteId, command: 'playPause' } });
        await listen({ type: 'player.routeReset', epoch: '11111111-2222-4333-8444-555555555555' });
        const original = await route(); assert.equal((await command(original)).ok, true); assert.equal(hits, 1);
        dom.window.history.pushState({}, '', path(next));
        assert.equal((await command(original)).ok, false);
        const unknown = await route(); assert.notEqual(unknown, original);
        assert.deepEqual({ ok: (await command(unknown)).ok, hits }, { ok: false, hits: 1 });
        if (marked) owner.setAttribute('video-id', next);
        assert.deepEqual({ ok: (await command(await route())).ok, hits }, { ok: false, hits: 1 }, 'a DOM marker update alone is not new media');
        source = 'blob:local-fixture-b';
        assert.equal((await command(unknown)).ok, false);
        const recovered = await route(); assert.notEqual(recovered, unknown);
        assert.deepEqual({ ok: (await command(recovered)).ok, hits }, { ok: true, hits: 2 });
      } finally { dom.window.close(); }
    });
  }
}

// Regression: a provisional source change is not a completed identity transition.
for (const variant of ['watch', 'shorts'] as const) {
  for (const failed of [false, true]) {
    test(`YouTube ${variant}: ${failed ? 'failed' : 'loading'} replacement cannot rebind the old source`, async () => {
      const previous = 'dQw4w9WgXcQ';
      const next = 'abcdefghijk';
      const short = variant === 'shorts';
      const path = (id: string) => short ? '/shorts/' + id : '/watch?v=' + id;
      const markup = short ? `<ytd-reel-video-renderer is-active video-id="${previous}"><video></video></ytd-reel-video-renderer>` :
        `<ytd-watch-flexy video-id="${previous}"><div id="movie_player"><video></video></div></ytd-watch-flexy>`;
      const dom = new JSDOM(markup, { url: 'https://www.youtube.com' + path(previous), runScripts: 'outside-only' });
      const doc = dom.window.document;
      const video = doc.querySelector('video')!;
      const owner = doc.querySelector('[video-id]')!;
      let hits = 0, paused = true, source = 'blob:local-ready-a', readiness = 4, mediaError: object | null = null;
      Object.defineProperties(video, {
        getClientRects: { value: () => [{ width: 10, height: 10 }] }, readyState: { get: () => readiness }, duration: { value: 120 }, paused: { get: () => paused }, currentSrc: { get: () => source }, error: { get: () => mediaError },
        seekable: { value: { length: 1, start: () => 0, end: () => 120 } },
        play: { value: async () => { hits++; paused = false; } }, pause: { value: () => { hits++; paused = true; } }
      });
      Object.defineProperty(video.parentElement!, 'getClientRects', { value: () => [{ width: 10, height: 10 }] });
      let listen!: (message: unknown) => Promise<{ ok?: boolean; routeId?: string }>;
      Object.assign(dom.window, {
        browser: { runtime: {
          sendMessage: async () => ({ ok: true }),
          onMessage: { addListener: (handler: typeof listen) => { listen = handler; } }
        } },
        setInterval: () => 1, clearInterval: () => {}
      });
      try {
        const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
        dom.window.eval(bundle.outputFiles[0]!.text);
        const route = async () => (await listen({ type: 'player.identity' })).routeId!;
        const command = (expectedRouteId: string) => listen({ type: 'player.command', command: { version: 1, type: 'browser.routedCommand', id: 'fixture', tabId: 1, expectedRouteId, command: 'playPause' } });
        await listen({ type: 'player.routeReset', epoch: '11111111-2222-4333-8444-555555555555' });
        const original = await route(); assert.equal((await command(original)).ok, true); assert.equal(hits, 1);
        dom.window.history.pushState({}, '', path(next));
        readiness = failed ? 4 : 0; mediaError = failed ? { code: 3 } : null; source = 'blob:local-replacement-b';
        const provisional = await route();
        assert.equal((await command(provisional)).ok, false);
        owner.setAttribute('video-id', next);
        assert.deepEqual({ ok: (await command(await route())).ok, hits }, { ok: false, hits: 1 });
        // B never became usable; source A returns even though the route/marker already claim B.
        source = 'blob:local-ready-a'; readiness = 4; mediaError = null;
        assert.equal((await command(original)).ok, false);
        assert.deepEqual({ ok: (await command(await route())).ok, hits }, { ok: false, hits: 1 });
        // A genuine ready B source may recover on a new lease; a provisional lease may not.
        source = 'blob:local-replacement-b';
        assert.equal((await command(provisional)).ok, false);
        const recovered = await route(); assert.notEqual(recovered, provisional);
        assert.deepEqual({ ok: (await command(recovered)).ok, hits }, { ok: true, hits: 2 });
      } finally { dom.window.close(); }
    });
  }
}

test('relative content intent needs the exact opted-in content lease and is never replayed', async () => {
  const dom = new JSDOM('<div data-uia="watch-video"><video></video></div>', {
    url: 'https://www.netflix.com/watch/1', runScripts: 'outside-only'
  });
  const doc = dom.window.document;
  const video = doc.querySelector('video')!;
  let time = 103.5, source = 'blob:fixture-a';
  const writes: number[] = [];
  Object.defineProperties(video, {
    getClientRects: { value: () => [{ width: 10, height: 10 }] }, readyState: { value: 4 },
    duration: { value: 240 }, paused: { value: false }, currentSrc: { get: () => source },
    seekable: { value: { length: 1, start: () => 0, end: () => 240 } },
    currentTime: { get: () => time, set: value => { writes.push(value); time = value; } }
  });
  const reports: Record<string, unknown>[] = [];
  let listen!: (message: unknown) => Promise<Record<string, unknown>>;
  Object.assign(dom.window, {
    browser: { runtime: {
      sendMessage: async (message: Record<string, unknown>) => { reports.push(message); return { ok: true }; },
      onMessage: { addListener: (handler: typeof listen) => { listen = handler; } }
    } },
    setInterval: () => 1, clearInterval: () => {}
  });
  const bundled = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
  const epoch = '11111111-2222-4333-8444-555555555555';
  const call = (id: string, routeId: unknown, command: string, position?: number) =>
    listen({ type: 'player.command', command: { version: 1, type: 'browser.routedCommand', id,
      tabId: 1, expectedRouteId: routeId, command, ...(position === undefined ? {} : { position }) } });
  try {
    dom.window.eval(bundled.outputFiles[0]!.text);
    await listen({ type: 'player.routeReset', epoch });
    const identity = await listen({ type: 'player.identity' });
    assert.equal(identity.ready, undefined, 'legacy identity shape unchanged');
    const routeId = identity.routeId;
    assert.equal((await call('before-opt-in', routeId, 'seekBack10')).ok, false);
    assert.deepEqual(writes, []);
    assert.equal((await listen({ type: 'player.stepIdentity', epoch: '00000000-0000-0000-0000-000000000001', routeId })).ok, false);
    const proof = await listen({ type: 'player.stepIdentity', epoch, routeId });
    assert.equal(proof.ready, true);
    assert.notEqual(proof.stepRouteId, routeId);
    assert.equal((await call('legacy-route-is-not-step', routeId, 'seekBack10')).ok, false);
    assert.equal((await call('step-a', proof.stepRouteId, 'seekBack10')).ok, true);
    assert.equal((await call('step-a', proof.stepRouteId, 'seekBack10')).ok, false);
    assert.deepEqual(writes, [93.5]);
    assert.equal((await call('absolute-a', routeId, 'seek', 100)).ok, true);
    assert.deepEqual(writes, [93.5, 100], 'absolute target is not rewritten');
    source = 'blob:fixture-b';
    assert.equal((await call('stale-a', proof.stepRouteId, 'seekForward10')).ok, false);
    const newRoute = (await listen({ type: 'player.identity' })).routeId;
    assert.notEqual(newRoute, routeId);
    assert.equal((await call('new-too-early', newRoute, 'seekForward10')).ok, false);
    const newProof = await listen({ type: 'player.stepIdentity', epoch, routeId: newRoute });
    assert.equal(newProof.ready, true);
    assert.notEqual(newProof.stepRouteId, proof.stepRouteId);
    assert.equal((await call('new-step', newProof.stepRouteId, 'seekForward10')).ok, true);
    assert.deepEqual(writes, [93.5, 100, 110]);
    assert.equal(JSON.stringify(reports).includes('stepReady'), false, 'legacy content reports unchanged');
    assert.equal(JSON.stringify(reports).includes('blob:fixture'), false, 'no private media source emitted');
  } finally { dom.window.close(); }
});

for (const initiallyReady of [true, false]) {
  test(`relative readiness transitions publish unchanged paused state (initiallyReady=${initiallyReady})`, async () => {
    const dom = new JSDOM('<div data-uia="watch-video"><video></video><div data-uia="timeline-bar"></div></div>', {
      url: 'https://www.netflix.com/watch/1', runScripts: 'outside-only'
    });
    try {
      const doc = dom.window.document, video = doc.querySelector('video')!, extra = doc.createElement('video');
      let time = 20, now = 1000, writes = 0;
      const rect = { x: 0, y: 0, top: 0, left: 0, right: 120, bottom: 10, width: 120, height: 10 };
      Object.defineProperties(video, {
        getClientRects: { value: () => [rect] }, readyState: { value: 4 }, duration: { value: 120 },
        paused: { value: true }, seekable: { value: { length: 1, start: () => 0, end: () => 120 } },
        currentTime: { get: () => time, set: value => { writes++; time = value; } }
      });
      Object.defineProperty(extra, 'getClientRects', { value: () => [rect] });
      const parent = video.parentElement!;
      if (!initiallyReady) parent.append(extra);
      let listener!: (value: unknown) => Promise<Record<string, unknown>>, tick!: () => void;
      const reports: Record<string, unknown>[] = [];
      dom.window.Date.now = () => now;
      Object.assign(dom.window, {
        browser: { runtime: {
          sendMessage: async (value: Record<string, unknown>) => { reports.push(value); return { ok: true }; },
          onMessage: { addListener: (handler: typeof listener) => { listener = handler; } }
        } },
        setInterval: (callback: () => void) => { tick = callback; return 1; }, clearInterval: () => {}
      });
      const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
      dom.window.eval(bundle.outputFiles[0]!.text);
      const epoch = '11111111-2222-4333-8444-555555555555';
      await listener({ type: 'player.routeReset', epoch });
      const routeId = (await listener({ type: 'player.identity' })).routeId;
      const probe = () => listener({ type: 'player.stepIdentity', epoch, routeId });
      const sample = async () => { now += 1000; tick(); await new Promise(resolve => setImmediate(resolve)); };
      const first = await probe();
      assert.equal(first.ready === true, initiallyReady);
      await sample(); // Settle opt-in; state remains byte-equivalent apart from the revision.
      const before = reports.length;
      if (initiallyReady) parent.append(extra); else extra.remove();
      await sample();
      assert.equal(reports.length, before + 1, 'readiness-only transition must relay even for paused unchanged media');
      assert.equal((await listener({ type: 'player.identity' })).routeId, routeId, 'ordinary legacy route remains stable');
      const changed = await probe();
      assert.equal(changed.ready === true, !initiallyReady);
      if (initiallyReady) {
        const loss = reports.length;
        extra.remove();
        await sample();
        assert.equal(reports.length, loss + 1, 'readiness reacquisition must relay');
        const restored = await probe();
        assert.equal(restored.ready, true);
        assert.equal(typeof first.stepRouteId, 'string');
        assert.notEqual(restored.stepRouteId, first.stepRouteId);
        assert.equal((await listener({ type: 'player.command', command: { version: 1, type: 'browser.routedCommand',
          id: 'expired-step', tabId: 1, expectedRouteId: first.stepRouteId, command: 'seekBack10' } })).ok, false);
        assert.equal(writes, 0);
      } else {
        assert.equal(typeof changed.stepRouteId, 'string');
      }
    } finally { dom.window.close(); }
  });
}

test('observed ambiguity loss and restoration during a paused reveal revokes the dispatched step', async () => {
  const dom = new JSDOM('<div data-uia="watch-video"><video></video><div data-uia="timeline-bar" hidden></div></div>', {
    url: 'https://www.netflix.com/watch/1', runScripts: 'outside-only'
  });
  const doc = dom.window.document, video = doc.querySelector('video')!, extra = doc.createElement('video');
  const bar = doc.querySelector<HTMLElement>('[data-uia="timeline-bar"]')!;
  try {
    let time = 30, clicks = 0, direct = 0;
    const rect = { x: 0, y: 0, top: 0, left: 0, right: 120, bottom: 10, width: 120, height: 10 };
    Object.defineProperties(video, {
      getClientRects: { value: () => [rect] }, getBoundingClientRect: { value: () => rect },
      readyState: { value: 4 }, duration: { value: 120 }, paused: { value: true },
      seekable: { value: { length: 1, start: () => 0, end: () => 120 } },
      currentTime: { get: () => time, set: value => { direct++; time = value; } }
    });
    Object.defineProperties(bar, { getClientRects: { value: () => [rect] }, getBoundingClientRect: { value: () => rect } });
    Object.defineProperty(extra, 'getClientRects', { value: () => [rect] });
    bar.onclick = e => { clicks++; time = e.clientX; };
    let listener!: (value: unknown) => Promise<Record<string, unknown>>, tick!: () => void;
    Object.assign(dom.window, {
      browser: { runtime: {
        sendMessage: async () => ({ ok: true }),
        onMessage: { addListener: (handler: typeof listener) => { listener = handler; } }
      } }, setInterval: (callback: () => void) => { tick = callback; return 1; }, clearInterval: () => {}
    });
    const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
    dom.window.eval(bundle.outputFiles[0]!.text);
    const epoch = '11111111-2222-4333-8444-555555555555';
    await listener({ type: 'player.routeReset', epoch });
    const routeId = (await listener({ type: 'player.identity' })).routeId;
    const probe = () => listener({ type: 'player.stepIdentity', epoch, routeId });
    const first = await probe();
    let hover = 0;
    video.addEventListener('mousemove', () => {
      hover++;
      video.parentElement!.append(extra);
      tick(); // Loss is observed, then the original legacy route resumes.
      extra.remove();
      tick();
      bar.hidden = false;
    }, { once: true });
    const call = (id: string, generation: unknown) => listener({ type: 'player.command', command: {
      version: 1, type: 'browser.routedCommand', id, tabId: 1, expectedRouteId: generation, command: 'seekForward10'
    } });
    assert.equal((await call('during-reveal', first.stepRouteId)).ok, false);
    assert.equal(hover, 1, 'dispatch reached the paused reveal, not a shallow rejection');
    assert.equal(direct, 0); assert.equal(clicks, 0); assert.equal(time, 30);
    assert.equal((await listener({ type: 'player.identity' })).routeId, routeId);
    const next = await probe();
    assert.equal(next.ready, true); assert.notEqual(next.stepRouteId, first.stepRouteId);
    assert.equal((await call('new-step', next.stepRouteId)).ok, true);
    assert.equal(clicks, 1); assert.equal(time, 40);
  } finally { dom.window.close(); }
});


test('queued YouTube content command is idempotent and fenced to the requested media', async () => {
  const url = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
  const dom = new JSDOM('<div id="movie_player" video-id="dQw4w9WgXcQ"><video></video></div>', {
    url, runScripts: 'outside-only'
  });
  const listeners: ((value: unknown) => unknown)[] = [];
  let paused = false, plays = 0, pauses = 0;
  try {
    for (const element of dom.window.document.querySelectorAll('*'))
      Object.defineProperty(element, 'getClientRects', { value: () => [{ width: 10, height: 10 }] });
    const video = dom.window.document.querySelector('video')!;
    Object.defineProperties(video, {
      readyState: { value: 4 }, duration: { value: 100 }, currentSrc: { value: 'blob:queue-fixture' },
      paused: { get: () => paused }, play: { value: async () => { plays++; paused = false; } },
      pause: { value: () => { pauses++; paused = true; } }
    });
    Object.assign(dom.window, {
      browser: { runtime: {
        sendMessage: async () => ({ ok: true }),
        onMessage: { addListener: (listener: (value: unknown) => unknown) => listeners.push(listener) }
      } },
      setInterval: () => 1, clearInterval: () => {}
    });
    const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
    dom.window.eval(bundle.outputFiles[0]!.text);
    const command = { version: 1, type: 'browser.command', id: 'queued', command: 'openYoutube', url };
    const call = async () => await listeners[0]!({ type: 'player.command', command }) as { ok: boolean };
    assert.equal((await call()).ok, true);
    assert.deepEqual({ plays, pauses, paused }, { plays: 0, pauses: 0, paused: false });
    paused = true;
    assert.equal((await call()).ok, true);
    assert.deepEqual({ plays, pauses, paused }, { plays: 1, pauses: 0, paused: false });
    paused = true;
    dom.window.history.pushState({}, '', '/watch?v=aaaaaaaaaaa');
    assert.equal((await call()).ok, false);
    assert.deepEqual({ plays, pauses, paused }, { plays: 1, pauses: 0, paused: true });
    dom.window.dispatchEvent(new dom.window.PageTransitionEvent('pagehide'));
    assert.equal((await call()).ok, false, 'a retired document cannot replay the queued command');
  } finally { dom.window.close(); }
});

test('Netflix navigation refuses competing audio menus and recovers when one unique menu remains', async () => {
  const dom = new JSDOM(
    '<button id="outside">Outside</button><div data-uia="selector-audio-subtitle"><div class="track-list-container"><button id="language">English</button></div></div><div class="track-list-container" id="duplicate"><button id="other">French</button></div>',
    { url: 'https://www.netflix.com/watch/12345', runScripts: 'outside-only' }
  );
  try {
    const doc = dom.window.document;
    for (const element of doc.querySelectorAll<HTMLElement>('*')) {
      const rect = { left: 10, top: 10, right: 90, bottom: 50, width: 80, height: 40 };
      Object.defineProperties(element, { getClientRects: { value: () => [rect] }, getBoundingClientRect: { value: () => rect } });
    }
    let listener!: (message: unknown) => Promise<{ ok: boolean; routeId?: string; error?: string }>;
    Object.assign(dom.window, {
      browser: { runtime: {
        sendMessage: async () => ({ ok: true }),
        onMessage: { addListener: (handler: typeof listener) => { listener = handler; } }
      } },
      setInterval: () => 1, clearInterval: () => {}
    });
    const bundle = await build({ entryPoints: ['src/content.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
    dom.window.eval(bundle.outputFiles[0]!.text);
    await listener({ type: 'player.routeReset', epoch: '11111111-2222-4333-8444-555555555555' });
    const identity = await listener({ type: 'player.identity' });
    const command = (name: string) => listener({ type: 'player.command', command: {
      version: 1, type: 'browser.routedCommand', id: name, command: name,
      tabId: 1, expectedRouteId: identity.routeId
    } });
    let clicks = 0;
    doc.querySelectorAll('button').forEach(button => button.addEventListener('click', () => clicks++));
    doc.getElementById('other')!.focus();
    assert.equal((await command('navigateEnter')).ok, false);
    assert.equal((await command('navigateDown')).ok, false);
    assert.equal(clicks, 0);
    assert.equal(doc.activeElement?.id, 'other', 'ambiguous menu does not change focus');
    doc.getElementById('duplicate')!.remove();
    assert.equal((await command('navigateDown')).ok, true);
    assert.equal(doc.activeElement?.id, 'language');
    assert.equal((await command('navigateEnter')).ok, true);
    assert.equal(clicks, 1, 'nested public markers of one remaining menu still work');
  } finally { dom.window.close(); }
});
