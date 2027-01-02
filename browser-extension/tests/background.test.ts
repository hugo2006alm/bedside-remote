import assert from 'node:assert/strict';
import { test } from 'node:test';
import { setTimeout as deadlineTimer, clearTimeout as clearDeadlineTimer } from 'node:timers';
import { runInNewContext } from 'node:vm';
import { build } from 'esbuild';

class EventBus {
  listeners: ((...args: unknown[]) => unknown)[] = [];
  addListener = (listener: (...args: unknown[]) => unknown) => { this.listeners.push(listener); };
  emit(...args: unknown[]) { return this.listeners.map(listener => listener(...args)); }
}
test('background tracks multiple tabs, explicit selection, reload and native command results', async () => {
  const runtimeMessage = new EventBus();
  const nativeMessage = new EventBus();
  const nativeDisconnect = new EventBus();
  const activated = new EventBus();
  const updated = new EventBus();
  const removed = new EventBus();
  const nativeOut: Record<string, unknown>[] = [];
  const playerCommands: { tabId: number; message: unknown }[] = [];
  const identities = new Map<number, string>();
  let snapshotRequests = 0;
  let connections = 0;
  let nativeError: { message: string } | undefined;
  let delayLegacy = false;
  let releaseLegacy: (() => void) | undefined;
  const url = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
  const live = new Map([[1, { id: 1, url, active: true }], [2, { id: 2, url: 'https://www.netflix.com/watch/123', active: false }]]);
  const timers = new Set<ReturnType<typeof setTimeout>>();
  const bundle = await build({ entryPoints: ['src/background.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
  const source = bundle.outputFiles[0]!.text;
  const api = {
    runtime: {
      id: 'bedside-remote@hugo2006alm', onMessage: runtimeMessage,
      getURL: (path: string) => `moz-extension://fixture/${path}`,
      getManifest: () => ({ host_permissions: ['https://www.youtube.com/*'] }),
      connectNative: () => { connections++; return { get error() { return nativeError; }, onMessage: nativeMessage, onDisconnect: nativeDisconnect, postMessage: (message: Record<string, unknown>) => nativeOut.push(message), disconnect: () => {} }; }
    },
    tabs: {
      get: async (id: number) => live.get(id), query: async () => [],
      onActivated: activated, onUpdated: updated, onRemoved: removed,
      sendMessage: async (tabId: number, message: { type: string }) => {
        if (message.type === 'player.identity') return { instance: identities.get(tabId), url: live.get(tabId)?.url };
        if (message.type === 'player.snapshot') { snapshotRequests++; return { ok: true }; }
        playerCommands.push({ tabId, message });
        if (delayLegacy) await new Promise<void>(resolve => { releaseLegacy = resolve; });
        return { ok: true };
      }
    },
    alarms: { onAlarm: new EventBus(), create: async () => {} }
  };
  runInNewContext(source, {
    browser: api, TextEncoder, URL, console,
    setTimeout: (callback: () => void, delay: number) => {
      const timer = setTimeout(() => { timers.delete(timer); callback(); }, delay);
      timers.add(timer); return timer;
    },
    clearTimeout: (timer: ReturnType<typeof setTimeout>) => { timers.delete(timer); clearTimeout(timer); }
  });
  const state = (platform: string) => ({ platform, title: 'Video', paused: false, position: 5, duration: 100, ended: false, capabilities: ['playPause', 'seek'], ...(platform === 'youtube' ? { videoId: 'dQw4w9WgXcQ' } : {}) });
  async function report(tabId: number, instance: string, value: unknown) {
    identities.set(tabId, instance);
    await Promise.all(runtimeMessage.emit({ type: 'player.state', instance, state: value }, { id: api.runtime.id, tab: live.get(tabId), frameId: 0, url: live.get(tabId)!.url }));
  }
  try {
    const status = async () => await runtimeMessage.emit({ type: 'popup.status' }, { id: api.runtime.id, url: api.runtime.getURL('popup.html') })[0] as { connected: boolean; connecting: boolean; error: string };
    assert.equal((await status()).connected, false, 'a native Port object does not establish a working host connection');
    assert.equal((await status()).connecting, true);
    nativeMessage.emit({ version: 2, type: 'native.ready' });
    assert.equal((await status()).connected, false, 'an invalid ready notice must not report success');
    nativeMessage.emit({ version: 1, type: 'native.ready' });
    assert.equal((await status()).connected, true, 'only the host confirmation establishes initial connectivity');
    assert.equal((await status()).connecting, false);
    await report(1, 'first', state('youtube'));
    activated.emit({ tabId: 2 });
    await report(2, 'second', state('netflix'));
    assert.equal(nativeOut.at(-1)!.activeTabId, 2, 'newly activated compatible tab becomes target after its first player snapshot');
    assert.equal((nativeOut.at(-1)!.tabs as unknown[]).length, 2);
    const browseUrl = live.get(2)!.url;
    live.get(2)!.url = 'https://www.netflix.com/watch/456';
    updated.emit(2, { url: live.get(2)!.url });
    assert.equal(snapshotRequests, 1, 'route changes request a fresh state even without new media values');
    const episode = { type: 'player.state', instance: 'second', state: { ...state('netflix'), title: 'Episode' } };
    const spaResult = await runtimeMessage.emit(episode, { id: api.runtime.id, tab: live.get(2), frameId: 0, url: browseUrl })[0];
    assert.equal((spaResult as { ok: boolean }).ok, true, 'the current document may report after a same-document route change');
    assert.equal(nativeOut.at(-1)!.activeTabId, 2, 'the selected Netflix tab remains selected after entering its episode');
    assert.equal((nativeOut.at(-1)!.tabs as { title: string }[]).find(tab => tab.title === 'Episode')?.title, 'Episode');
    const staleResult = await runtimeMessage.emit({ ...episode, instance: 'old-document' }, { id: api.runtime.id, tab: live.get(2), frameId: 0, url: browseUrl })[0];
    assert.equal((staleResult as { ok: boolean }).ok, false, 'a replaced document cannot resurrect its old player');
    nativeMessage.emit({ version: 1, type: 'browser.command', id: 'select', command: 'selectTab', tabId: 1 });
    await new Promise(resolve => setTimeout(resolve, 5));
    assert.equal(nativeOut.at(-2)!.activeTabId, 1, 'native selection synchronizes popup target without player actions');
    assert.equal(nativeOut.at(-1)!.ok, true);
    assert.equal(playerCommands.length, 0);
    nativeMessage.emit({ version: 1, type: 'browser.command', id: 'select-missing', command: 'selectTab', tabId: 999 });
    await new Promise(resolve => setTimeout(resolve, 5));
    assert.equal(nativeOut.at(-1)!.ok, false, 'selection rejects a tab absent from compatible player state');
    await Promise.all(runtimeMessage.emit({ type: 'popup.select', tabId: 2 }, { id: api.runtime.id, url: api.runtime.getURL('popup.html') }));
    await report(1, 'first', { ...state('youtube'), position: 10 });
    const popup = await runtimeMessage.emit({ type: 'popup.status' }, { id: api.runtime.id, url: api.runtime.getURL('popup.html') })[0] as { activeTabId: number };
    assert.equal(popup.activeTabId, 2, 'active background tab progress must not override explicit selection');
    nativeMessage.emit({ version: 1, type: 'browser.command', id: 'seek', command: 'seek', position: 30 });
    await new Promise(resolve => setTimeout(resolve, 5));
    assert.equal(playerCommands.at(-1)?.tabId, 2);
    assert.equal(nativeOut.at(-1)!.type, 'browser.result');
    assert.equal(nativeOut.at(-1)!.ok, true);
    updated.emit(1, { status: 'loading' });
    assert.equal((nativeOut.at(-1)!.tabs as { tabId: number }[]).some(tab => tab.tabId === 1), false);
    await Promise.all(runtimeMessage.emit({ type: 'player.gone', instance: 'stale' }, { id: api.runtime.id, tab: live.get(2), frameId: 0 }));
    assert.equal((nativeOut.at(-1)!.tabs as unknown[]).length, 1, 'stale document removal cannot remove current state');
    removed.emit(2);
    assert.equal((nativeOut.at(-1)!.tabs as unknown[]).length, 0);
    nativeMessage.emit({ version: 2, type: 'browser.command', id: 'bad', command: 'playPause' });
    await new Promise(resolve => setTimeout(resolve, 5));
    assert.equal(nativeOut.at(-1)!.ok, false);
    assert.equal(playerCommands.length, 1, 'invalid command must never reach a player');
    nativeError = { message: 'No such native application com.bedside.remote' };
    nativeDisconnect.emit();
    const disconnected = await runtimeMessage.emit({ type: 'popup.status' }, { id: api.runtime.id, url: api.runtime.getURL('popup.html') })[0] as { connected: boolean; error: string };
    assert.equal(disconnected.connected, false);
    assert.match(disconnected.error, /No such native application com\.bedside\.remote/, 'the popup must expose the actual browser disconnect reason');
    nativeError = undefined;
    await new Promise(resolve => setTimeout(resolve, 1100));
    assert.equal(connections, 2, 'native host disconnect retries with bounded backoff');
    assert.equal((await status()).connected, false, 'a retry must not flash a false connected state before host confirmation');
    nativeMessage.emit({ version: 1, type: 'native.ready' });
    assert.equal((await status()).connected, true);
    assert.equal((await status()).error, '');
    assert.equal(nativeOut.at(-1)!.type, 'browser.state', 'reconnection sends a fresh snapshot, never replays player commands');
    assert.equal(playerCommands.length, 1);
    for (let index = 100; index < 133; index++) {
      live.set(index, { id: index, url, active: false });
      await report(index, `tab-${index}`, state('youtube'));
    }
    await Promise.all(runtimeMessage.emit({ type: 'popup.select', tabId: 132 }, { id: api.runtime.id, url: api.runtime.getURL('popup.html') }));
    const bounded = nativeOut.at(-1)!;
    assert.equal((bounded.tabs as unknown[]).length, 32, '33 compatible tabs obey the native parser limit');
    assert.equal((bounded.tabs as { tabId: number }[])[0]!.tabId, 132, 'selected tab survives truncation even when added last');
    assert.equal(bounded.activeTabId, 132);
    await Promise.all(runtimeMessage.emit({ type: 'popup.reconnect' }, { id: api.runtime.id, url: api.runtime.getURL('popup.html') }));
    assert.equal(connections, 3, 'explicit retry replaces an existing port');
    assert.equal((await status()).connected, false);
    nativeMessage.emit({ version: 1, type: 'browser.command', id: 'legacy-confirm', command: 'selectTab', tabId: 132 });
    await new Promise(resolve => setTimeout(resolve, 5));
    assert.equal((await status()).connected, true, 'a valid legacy command confirms an older host without a ready notice');
    const count = playerCommands.length;
    delayLegacy = true;
    nativeMessage.emit({ version: 1, type: 'browser.command', id: 'old-inflight', command: 'playPause', tabId: 132 });
    await new Promise(resolve => setTimeout(resolve, 5));
    assert.ok(releaseLegacy);
    nativeMessage.emit({ version: 1, type: 'browser.command', id: 'old-queued', command: 'playPause', tabId: 132 });
    await Promise.all(runtimeMessage.emit({ type: 'popup.reconnect' }, { id: api.runtime.id, url: api.runtime.getURL('popup.html') }));
    nativeMessage.emit({ version: 1, type: 'native.ready' });
    delayLegacy = false; releaseLegacy(); releaseLegacy = undefined;
    await new Promise(resolve => setTimeout(resolve, 10));
    assert.equal(playerCommands.length, count + 1, 'queued legacy command cannot cross native reconnection');
    assert.equal(nativeOut.some(message => message.id === 'old-inflight' || message.id === 'old-queued'), false, 'retired results cannot go to new port');
    nativeMessage.emit({ version: 1, type: 'browser.command', id: 'new-after-reconnect', command: 'playPause', tabId: 132 });
    await new Promise(resolve => setTimeout(resolve, 5));
    assert.equal(playerCommands.length, count + 2);
    assert.equal(nativeOut.find(message => message.id === 'new-after-reconnect')?.ok, true);
  } finally { releaseLegacy?.(); for (const timer of timers) clearTimeout(timer); }
});

test('guarded route is offered only after feature negotiation and rejects active, document, capability and reconnect races', async () => {
  const { webcrypto } = await import('node:crypto');
  const runtimeMessage = new EventBus(), nativeMessage = new EventBus(), nativeDisconnect = new EventBus();
  const activated = new EventBus(), updated = new EventBus(), removed = new EventBus();
  const nativeOut: Record<string, unknown>[] = [];
  const playerCommands: { tabId: number; message: Record<string, unknown> }[] = [];
  const resets: { tabId: number; epoch: string; type: string }[] = [];
  const live = new Map([[1, { id: 1, url: 'https://www.netflix.com/watch/1', active: true }],
    [2, { id: 2, url: 'https://www.netflix.com/watch/2', active: false }]]);
  const identity = new Map<number, { instance: string; routeId?: string; epoch?: string }>();
  const stepCapable = new Map<number, string>();
  const timers = new Set<ReturnType<typeof setTimeout>>();
  let hold: (() => void) | undefined;
  let delayCommand = false;
  let stallStepProbe = false;
  const api = {
    runtime: {
      id: 'fixture', onMessage: runtimeMessage, getURL: (path: string) => 'moz-extension://fixture/' + path,
      getManifest: () => ({ host_permissions: ['https://www.netflix.com/*'] }),
      connectNative: () => ({ onMessage: nativeMessage, onDisconnect: nativeDisconnect, postMessage: (value: Record<string, unknown>) => nativeOut.push(value), disconnect: () => {} })
    },
    tabs: {
      get: async (id: number) => live.get(id), query: async () => [],
      onActivated: activated, onUpdated: updated, onRemoved: removed,
      sendMessage: async (tabId: number, message: Record<string, unknown>) => {
        if (message.type === 'player.identity') return { ...identity.get(tabId), url: live.get(tabId)?.url };
        if (message.type === 'player.stepIdentity' && stallStepProbe) return new Promise(() => {});
        if (message.type === 'player.stepIdentity') return stepCapable.has(tabId)
          ? { ...identity.get(tabId), url: live.get(tabId)?.url, ready: true, stepRouteId: stepCapable.get(tabId) } : undefined;
        if (message.type === 'player.snapshot') return { ok: true };
        if (message.type === 'player.routeReset' || message.type === 'player.routeInvalidate') {
          resets.push({ tabId, epoch: message.epoch as string, type: message.type }); return { ok: true };
        }
        playerCommands.push({ tabId, message });
        if (delayCommand) await new Promise<void>(resolve => { hold = resolve; });
        return { ok: true };
      }
    },
    alarms: { onAlarm: new EventBus(), create: async () => {} }
  };
  const module = await build({ entryPoints: ['src/background.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
  runInNewContext(module.outputFiles[0]!.text, {
    browser: api, crypto: webcrypto, TextEncoder, URL, console,
    setTimeout: (callback: () => void, delay: number) => {
      const timer = setTimeout(() => { timers.delete(timer); callback(); }, delay); timers.add(timer); return timer;
    },
    clearTimeout: (timer: ReturnType<typeof setTimeout>) => { timers.delete(timer); clearTimeout(timer); }
  });
  const a = webcrypto.randomUUID(), b = webcrypto.randomUUID(), changed = webcrypto.randomUUID();
  const state = (caps: string[] = ['playPause', 'seek']) => ({ platform: 'netflix', title: 'Video', paused: true, position: 10, duration: 120, ended: false, capabilities: caps });
  function sendState(tabId: number, instance: string, routeId?: string, epoch?: string, revision = 1, caps?: string[]) {
    const message = { type: 'player.state', instance, state: state(caps), ...(routeId && epoch ? { routeId, epoch, revision } : {}) };
    return runtimeMessage.emit(message, { id: api.runtime.id, tab: live.get(tabId), frameId: 0, url: live.get(tabId)!.url })[0] as Promise<{ ok: boolean }>;
  }
  async function report(tabId: number, instance: string, routeId?: string, epoch?: string, revision = 1, caps?: string[]) {
    identity.set(tabId, { instance, routeId, epoch });
    return sendState(tabId, instance, routeId, epoch, revision, caps);
  }
  const offer = () => nativeMessage.emit({ version: 1, type: 'native.features', features: ['guardedBrowserV1'] });
  const wait = () => new Promise(resolve => setTimeout(resolve, 10));
  async function command(id: string, tabId: number, routeId: string, name = 'playPause') {
    nativeMessage.emit({ version: 1, type: 'browser.routedCommand', id, tabId, expectedRouteId: routeId, command: name });
    await wait();
    return nativeOut.filter(message => message.id === id).at(-1);
  }
  try {
    nativeMessage.emit({ version: 1, type: 'native.ready' });
    await report(1, 'one'); await report(2, 'two');
    assert.equal(nativeOut.at(-1)?.type, 'browser.state');
    assert.ok(!(nativeOut.at(-1)?.tabs as Record<string, unknown>[])[0]!.routeId);
    offer(); await wait();
    const epoch = resets.find(item => item.tabId === 1)!.epoch;
    assert.equal(nativeOut.at(-1)?.type, 'browser.routedState');
    assert.ok((nativeOut.at(-1)?.tabs as Record<string, unknown>[]).every(item => item.routeId === null));
    assert.equal((await report(1, 'one', a, epoch)).ok, true);
    assert.equal((await report(2, 'two', b, epoch)).ok, true);
    activated.emit({ tabId: 2 });
    assert.equal((await command('stale-active', 1, a))?.ok, false);
    assert.equal(playerCommands.length, 0);
    activated.emit({ tabId: 99 });
    assert.equal(nativeOut.at(-1)?.activeTabId, undefined, 'unknown activated target must invalidate guarded selection');
    assert.equal((await command('unknown-active', 2, b))?.ok, false);
    activated.emit({ tabId: 1 });
    assert.equal((await command('stale-aba', 1, a))?.ok, false, 'A→B→A selection must invalidate the old A route');
    assert.equal((await sendState(1, 'one', a, epoch, 2)).ok, false, 'a stale selected-tab report cannot restore the retired lease');
    assert.equal((await command('wrong-route', 1, b))?.ok, false);
    const reselected = webcrypto.randomUUID();
    assert.equal((await report(1, 'one', reselected, epoch, 3)).ok, true);
    const valid = await command('valid', 1, reselected);
    assert.equal(valid?.type, 'browser.guardedResult'); assert.equal(valid?.ok, true); assert.equal(valid?.routeId, reselected);
    assert.equal(playerCommands.at(-1)?.tabId, 1);
    assert.equal((await report(1, 'one', changed, epoch, 4, ['seek'])).ok, true);
    assert.equal((await sendState(1, 'one', reselected, epoch, 3)).ok, false, 'late old route cannot overwrite source replacement');
    assert.equal((await command('old-source', 1, a))?.ok, false);
    assert.equal((await command('missing-capability', 1, changed))?.ok, false);
    assert.equal(playerCommands.length, 1);
    live.get(1)!.url = 'https://www.netflix.com/watch/3';
    updated.emit(1, { url: live.get(1)!.url });
    assert.equal(nativeOut.at(-1)?.activeTabId, undefined, 'selected tab navigation cannot transiently select another guarded target');
    assert.ok(resets.some(item => item.tabId === 1 && item.type === 'player.routeInvalidate'));
    assert.equal((await sendState(1, 'one', changed, epoch, 5)).ok, false, 'invalidated URL route cannot resurrect even before new content response');
    const fresh = webcrypto.randomUUID();
    await report(1, 'new-document', fresh, epoch);
    assert.equal((await command('old-doc', 1, changed))?.ok, false);
    delayCommand = true;
    await command('in-flight', 1, fresh);
    assert.ok(hold);
    await runtimeMessage.emit({ type: 'popup.reconnect' }, { id: api.runtime.id, url: api.runtime.getURL('popup.html') })[0];
    nativeMessage.emit({ version: 1, type: 'native.ready' });
    assert.equal(nativeOut.at(-1)?.type, 'browser.state', 'new extension reconnecting to an old agent stays legacy until offer');
    offer(); await wait();
    const newEpoch = resets.filter(item => item.tabId === 1).at(-1)!.epoch;
    assert.notEqual(newEpoch, epoch);
    hold?.(); delayCommand = false; await wait();
    assert.equal(nativeOut.filter(message => message.id === "in-flight").at(-1), undefined, 'old delayed ACK cannot leak into a new port');
    assert.equal((await command('pre-reset', 1, fresh))?.ok, false);
    const renewedA = webcrypto.randomUUID(), renewedB = webcrypto.randomUUID();
    await report(1, 'new-document', renewedA, newEpoch, 2);
    await report(2, 'two', renewedB, newEpoch, 2);
    removed.emit(1);
    assert.equal(nativeOut.at(-1)?.activeTabId, undefined, 'selected tab removal must await real browser activation');
    await report(2, 'two', renewedB, newEpoch, 3);
    assert.equal(nativeOut.at(-1)?.activeTabId, undefined, 'background playback report must not implicitly select an arbitrary tab');
    assert.equal((await command('auto-fallback', 2, renewedB))?.ok, false);
    assert.equal(playerCommands.length, 2);
    activated.emit({ tabId: 2 });
    assert.equal((await command('selected-after-removal', 2, renewedB))?.ok, true);
    assert.equal(playerCommands.length, 3);
    const stepState = () => (nativeOut.filter(message => message.type === 'browser.stepState').at(-1)?.tabs as Record<string, unknown>[])
      ?.find(tab => tab.tabId === 2);
    nativeMessage.emit({ version: 1, type: 'native.stepOffer', extra: true }); await wait();
    assert.equal(stepState(), undefined, 'malformed offer does not negotiate');
    assert.equal((await command('pre-offer-step', 2, renewedB, 'seekBack10'))?.ok, false);
    nativeMessage.emit({ version: 1, type: 'native.stepOffer' }); await wait();
    assert.equal(stepState()?.stepReady, false, 'new agent and old content remain guarded but without new capability');
    assert.equal((await command('old-content', 2, renewedB, 'seekBack10'))?.ok, false);
    const stepA = webcrypto.randomUUID();
    stepCapable.set(2, stepA);
    await report(2, 'two', renewedB, newEpoch, 4);
    assert.equal(stepState()?.stepReady, true);
    assert.equal(stepState()?.stepRouteId, stepA);
    assert.equal((await command('not-v2-step', 2, renewedB, 'seekBack10'))?.ok, false);
    assert.equal((await command('admit-step', 2, stepA, 'seekBack10'))?.ok, true);
    const dispatched = playerCommands.at(-1)!;
    assert.equal(dispatched.tabId, 2);
    assert.equal((dispatched.message.command as Record<string,unknown>).command, 'seekBack10');
    assert.equal((dispatched.message.command as Record<string,unknown>).position, undefined);
    const count = playerCommands.length;
    await report(2, 'two', renewedB, newEpoch, 5, ['playPause']);
    assert.equal(stepState()?.stepReady, false);
    assert.equal((await command('cap-lost-step', 2, stepA, 'seekForward10'))?.ok, false);
    assert.equal(playerCommands.length, count);
    const stepB = webcrypto.randomUUID();
    stepCapable.set(2, stepB);
    await report(2, 'two', renewedB, newEpoch, 6);
    assert.equal(stepState()?.stepRouteId, stepB);
    assert.equal((await command('stale-gen', 2, stepA, 'seekForward10'))?.ok, false);
    assert.equal(playerCommands.length, count);
    // Keep an acknowledgement pending across loss/reacquisition.
    delayCommand = true;
    nativeMessage.emit({ version: 1, type: 'browser.routedCommand', id: 'late-step-ack', tabId: 2, expectedRouteId: stepB, command: 'seekForward10' });
    await wait();
    assert.ok(hold);
    stepCapable.delete(2);
    await report(2, 'two', renewedB, newEpoch, 7);
    const stepC = webcrypto.randomUUID();
    stepCapable.set(2, stepC);
    await report(2, 'two', renewedB, newEpoch, 8);
    delayCommand = false;
    hold(); hold = undefined;
    await wait();
    assert.equal(nativeOut.find(message => message.id === 'late-step-ack')?.ok, false);
    assert.equal(stepState()?.stepRouteId, stepC);
    assert.equal(playerCommands.length, count + 1);
    activated.emit({ tabId: 99 }); activated.emit({ tabId: 2 });
    assert.equal((await command('step-aba', 2, stepC, 'seekForward10'))?.ok, false, 'route retirement applies to relative steps too');
    assert.equal(playerCommands.length, count + 1);

    // A non-responding optional probe must not block ordinary controls after a new route.
    const healthyRoute = webcrypto.randomUUID();
    stallStepProbe = true;
    let cancelDeadline = () => {};
    try {
      const result = await Promise.race([
        report(2, 'two', healthyRoute, newEpoch, 9),
        new Promise<undefined>(resolve => {
          const timer = deadlineTimer(() => resolve(undefined), 2000);
          cancelDeadline = () => clearDeadlineTimer(timer);
        })
      ]);
      assert.equal(result?.ok, true, 'ordinary state must publish despite a stalled relative-seek probe');
    } finally { cancelDeadline(); }
    assert.equal(stepState()?.routeId, healthyRoute);
    assert.equal(stepState()?.stepReady, false);
    assert.equal((await command('ordinary-after-stalled-probe', 2, healthyRoute))?.ok, true);
    assert.equal((await command('step-after-stalled-probe', 2, stepC, 'seekForward10'))?.ok, false);
    assert.equal(playerCommands.length, count + 2);

    await runtimeMessage.emit({ type: 'popup.reconnect' }, { id: api.runtime.id, url: api.runtime.getURL('popup.html') })[0];
    nativeMessage.emit({ version: 1, type: 'native.ready' });
    assert.equal(nativeOut.at(-1)?.type, 'browser.state');
    offer(); await wait();
    assert.equal(nativeOut.at(-1)?.type, 'browser.routedState', 'old guarded agent after reconnect never receives step frames');
  } finally { hold?.(); for (const timer of timers) clearTimeout(timer); }
});


test('queued YouTube navigation dispatches the canonical explicit Play intent instead of a stale toggle', async () => {
  const runtimeMessage = new EventBus(), nativeMessage = new EventBus();
  const nativeOut: Record<string, unknown>[] = [];
  const commands: unknown[] = [];
  const timers = new Set<ReturnType<typeof setTimeout>>();
  const url = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
  const live = { id: 1, url, active: true };
  const id = 'bedside-remote@hugo2006alm';
  let instance = 'old';
  const state = { platform: 'youtube', title: 'Queue fixture', paused: true, position: 0, duration: 100,
    ended: false, capabilities: ['playPause', 'seek'], videoId: 'dQw4w9WgXcQ' };
  const report = async () => await Promise.all(runtimeMessage.emit({ type: 'player.state', instance, state },
    { id, tab: live, frameId: 0, url: live.url }));
  const api = {
    runtime: {
      id, onMessage: runtimeMessage, getURL: (path: string) => 'moz-extension://fixture/' + path,
      getManifest: () => ({ host_permissions: ['https://www.youtube.com/*'] }),
      connectNative: () => ({ onMessage: nativeMessage, onDisconnect: new EventBus(), disconnect: () => {},
        postMessage: (message: Record<string, unknown>) => nativeOut.push(message) })
    },
    tabs: {
      get: async () => live, query: async () => [], onActivated: new EventBus(), onUpdated: new EventBus(), onRemoved: new EventBus(),
      update: async () => { instance = 'new'; await report(); return live; },
      sendMessage: async (tabId: number, message: { type: string; command?: unknown }) => {
        assert.equal(tabId, 1);
        if (message.type === 'player.identity') return { instance, url: live.url };
        if (message.type === 'player.snapshot') return { ok: true };
        commands.push(message.command);
        return { ok: true };
      }
    },
    alarms: { onAlarm: new EventBus(), create: async () => {} }
  };
  const bundle = await build({ entryPoints: ['src/background.ts'], bundle: true, write: false, format: 'iife', target: 'es2022' });
  runInNewContext(bundle.outputFiles[0]!.text, {
    browser: api, URL, TextEncoder, console,
    setTimeout: (callback: () => void, delay: number) => {
      const timer = setTimeout(() => { timers.delete(timer); callback(); }, delay);
      timers.add(timer); return timer;
    },
    clearTimeout: (timer: ReturnType<typeof setTimeout>) => { timers.delete(timer); clearTimeout(timer); }
  });
  try {
    nativeMessage.emit({ version: 1, type: 'native.ready' });
    await report();
    const command = { version: 1, type: 'browser.command', id: 'queued', command: 'openYoutube', url, tabId: 1 };
    nativeMessage.emit(command);
    for (let n = 0; n < 20 && !nativeOut.some(x => x.type === 'browser.result' && x.id === 'queued'); n++)
      await new Promise(resolve => setTimeout(resolve, 10));
    assert.equal(nativeOut.find(x => x.type === 'browser.result' && x.id === 'queued')?.ok, true);
    assert.deepEqual(JSON.parse(JSON.stringify(commands)), [command], 'an already-autoplaying document must get an idempotent intent, never playPause');
  } finally { for (const timer of timers) clearTimeout(timer); }
});
