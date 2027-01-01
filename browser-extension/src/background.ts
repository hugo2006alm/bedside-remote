import { NativeLink } from './native';
import { listen } from './messages';
import { isNavigation, isPlayerState, isRouteId, isStep, object, onlyKeys, parseNativeCommand, platformForUrl, type NativeCommand, type Playback, type Result } from './protocol';

interface TabState { instance: string; state: Playback; routeId?: string; epoch?: string; revision?: number; stepRouteId?: string }
const tabs = new Map<number, TabState>();
let activeTabId: number | undefined;
let pendingActiveTabId: number | undefined;
let commands = Promise.resolve();
let progressTimer: ReturnType<typeof setTimeout> | undefined;
let lastPublish = 0;
let linkEpoch: string | undefined;
let linkStep = false;
const resets = new Map<number, string>();
const invalidatedRoutes = new Map<number, string>();
const invalidationRequests = new Map<number, string>();
// A removed selected tab must await an explicit browser activation/selection;
// it cannot lend its route to any arbitrary remaining compatible tab.
const awaitActivation = -1;
const stepProbeTimeoutMs = 1000;
const native = new NativeLink(message => {
  const epoch = native.guardedEpoch;
  const peer = native.connectionGeneration;
  if (peer !== undefined)
    commands = commands.then(() => receiveNative(message, epoch, peer)).catch(() => {});
}, linkChanged);

function requestRoute(tabId: number, instance: string) {
  const epoch = native.guardedEpoch;
  if (!epoch || resets.get(tabId) === epoch + instance) return;
  const marker = epoch + instance;
  resets.set(tabId, marker);
  const retryLater = () => { if (resets.get(tabId) === marker) resets.delete(tabId); };
  void browser.tabs.sendMessage(tabId, { type: 'player.routeReset', epoch }, { frameId: 0 })
    .then(result => { if (object(result) && result.ok === false) retryLater(); }, retryLater);
}
function linkChanged() {
  const epoch = native.guardedEpoch;
  if (linkEpoch !== epoch) {
    linkEpoch = epoch;
    resets.clear();
    invalidatedRoutes.clear();
    invalidationRequests.clear();
    for (const [tabId, tab] of tabs) {
      tab.routeId = undefined;
      tab.epoch = undefined;
      tab.stepRouteId = undefined;
      requestRoute(tabId, tab.instance);
    }
  }
  if (linkStep !== native.stepOffered) {
    linkStep = native.stepOffered;
    for (const [tabId, tab] of tabs) {
      tab.stepRouteId = undefined;
      if (linkStep) void browser.tabs.sendMessage(tabId, { type: 'player.snapshot' }, { frameId: 0 }).catch(() => {});
    }
  }
  publish();
}

function snapshot() {
  const epoch = native.guardedEpoch;
  const step = !!epoch && native.stepOffered;
  const ordered = [...tabs.values()].map(item => epoch ? { ...item.state, routeId: item.epoch === epoch ? (item.routeId ?? null) : null,
    ...(step ? {
      stepReady: item.epoch === epoch && !!item.routeId && !!item.stepRouteId,
      stepRouteId: item.epoch === epoch && item.routeId ? (item.stepRouteId ?? null) : null
    } : {}) } : item.state)
    .sort((a, b) => Number(b.tabId === activeTabId) - Number(a.tabId === activeTabId)).slice(0, 32);
  const message: { version: 1; type: 'browser.state' | 'browser.routedState' | 'browser.stepState'; activeTabId?: number; tabs: Playback[] } = {
    version: 1, type: step ? 'browser.stepState' : epoch ? 'browser.routedState' : 'browser.state', ...(activeTabId !== undefined && tabs.has(activeTabId) && (!epoch || pendingActiveTabId === undefined) ? { activeTabId } : {}), tabs: []
  };
  for (const state of ordered) {
    message.tabs.push(state);
    if (new TextEncoder().encode(JSON.stringify(message)).length > 65_536) { message.tabs.pop(); break; }
  }
  return message;
}
function publish() {
  if (progressTimer) { clearTimeout(progressTimer); progressTimer = undefined; }
  lastPublish = Date.now();
  native.send(snapshot());
}
function publishProgress() {
  if (Date.now() - lastPublish >= 1000) publish();
  else if (!progressTimer) progressTimer = setTimeout(publish, 1000 - (Date.now() - lastPublish));
}
function requestInvalidation(tabId: number, routeId: string) {
  const epoch = native.guardedEpoch;
  if (!epoch || invalidationRequests.get(tabId) === epoch + routeId) return;
  const marker = epoch + routeId;
  invalidationRequests.set(tabId, marker);
  const retryLater = () => { if (invalidationRequests.get(tabId) === marker) invalidationRequests.delete(tabId); };
  void browser.tabs.sendMessage(tabId, { type: 'player.routeInvalidate', epoch }, { frameId: 0 })
    .then(result => { if (object(result) && result.ok === false) retryLater(); }, retryLater);
}
function invalidateSelection(tabId: number) {
  const tab = tabs.get(tabId);
  if (!native.guardedEpoch || !tab?.routeId) return;
  const previous = tab.routeId;
  invalidatedRoutes.set(tabId, previous);
  tab.routeId = undefined;
  tab.stepRouteId = undefined;
  requestInvalidation(tabId, previous);
}
function selectTab(tabId: number, known: boolean) {
  // Retire the outgoing content lease even when the selection loops A→B→A
  // before the agent sees either snapshot. A fresh route is required on A.
  if (native.guardedEpoch && activeTabId !== undefined && activeTabId !== tabId)
    invalidateSelection(activeTabId);
  if (known) { activeTabId = tabId; pendingActiveTabId = undefined; }
  else pendingActiveTabId = tabId;
  if (known || native.guardedEpoch) publish();
}
function forget(tabId: number) {
  resets.delete(tabId);
  if (!tabs.delete(tabId)) return;
  if (activeTabId === tabId) {
    if (native.guardedEpoch) {
      activeTabId = undefined;
      pendingActiveTabId ??= tabId;
    } else activeTabId = tabs.keys().next().value;
  }
  publish();
}
async function probeStep(tabId: number, instance: string, epoch: string, routeId: string, url?: string): Promise<string | undefined> {
  let timeout: ReturnType<typeof setTimeout> | undefined;
  try {
    const currentUrl = url ?? (await browser.tabs.get(tabId)).url;
    const request = browser.tabs.sendMessage(tabId, { type: 'player.stepIdentity', epoch, routeId }, { frameId: 0 });
    const proof: unknown = await Promise.race([request, new Promise(resolve => {
      timeout = setTimeout(() => resolve(undefined), stepProbeTimeoutMs);
    })]);
    if (object(proof) && onlyKeys(proof, ['instance', 'url', 'epoch', 'routeId', 'ready', 'stepRouteId']) &&
        proof.ready === true && proof.instance === instance && proof.url === currentUrl &&
        proof.epoch === epoch && proof.routeId === routeId && isRouteId(proof.stepRouteId) && proof.stepRouteId !== routeId &&
        (await browser.tabs.get(tabId)).url === currentUrl)
      return proof.stepRouteId;
  } catch { /* Older content does not implement relative seeking. */ }
  finally { if (timeout) clearTimeout(timeout); }
  return undefined;
}

function requirePeer(peer: symbol) {
  if (native.connectionGeneration !== peer) throw new Error('The original native connection closed.');
}
async function execute(command: NativeCommand, epoch: string | undefined, peer: symbol): Promise<Result> {
  requirePeer(peer);
  if (command.type === 'browser.routedCommand') {
    const target = command.tabId === undefined ? undefined : tabs.get(command.tabId);
    const relative = isStep(command.command);
    if (!epoch || epoch !== native.guardedEpoch || command.tabId === undefined || activeTabId !== command.tabId || pendingActiveTabId !== undefined ||
        !target || target.epoch !== epoch || !target.routeId || (relative ? target.stepRouteId : target.routeId) !== command.expectedRouteId)
      throw new Error('The selected browser target changed. Refresh its controls and try again.');
    if (relative && (!native.stepOffered || !target.stepRouteId || target.state.platform !== 'netflix'))
      throw new Error('Relative seek is unavailable for the selected player.');
    if (!isNavigation(command.command) && !target.state.capabilities.some(cap => cap === (isStep(command.command) ? 'seek' : command.command)))
      throw new Error('This action is unavailable for the selected player.');
    const result = await sendPlayer(command.tabId, command);
    if (relative && result.ok) {
      // A late success is not a success for a newer readiness generation.
      // Independently confirm the same live document after an asynchronous ACK.
      const current = tabs.get(command.tabId);
      if (!native.stepOffered || epoch !== native.guardedEpoch || activeTabId !== command.tabId ||
          pendingActiveTabId !== undefined || !current || current.instance !== target.instance ||
          current.routeId !== target.routeId || current.stepRouteId !== command.expectedRouteId ||
          await probeStep(command.tabId, current.instance, current.epoch!, current.routeId!) !== command.expectedRouteId ||
          !native.stepOffered || epoch !== native.guardedEpoch || activeTabId !== command.tabId ||
          pendingActiveTabId !== undefined || tabs.get(command.tabId)?.stepRouteId !== command.expectedRouteId)
        throw new Error('The selected relative target changed before acknowledgement.');
    }
    return result;
  }
  if (command.command === 'selectTab') {
    if (command.tabId === undefined || !tabs.has(command.tabId)) throw new Error('The selected compatible tab is no longer available.');
    selectTab(command.tabId, true);
    return { ok: true };
  }
  if (command.command === 'openYoutube') {
    const url = command.url!;
    const videoId = new URL(url).searchParams.get('v');
    let targetId = command.tabId;
    if (targetId !== undefined && tabs.get(targetId)?.state.platform !== 'youtube') throw new Error('The selected YouTube tab is no longer available.');
    targetId ??= (activeTabId !== undefined && tabs.get(activeTabId)?.state.platform === 'youtube' ? activeTabId : undefined)
      ?? [...tabs.values()].find(item => item.state.platform === 'youtube')?.state.tabId;
    if (targetId !== undefined) {
      // Clear the old natural-ended latch before navigation; never advance for reload.
      forget(targetId);
      requirePeer(peer);
      await browser.tabs.update(targetId, { url, active: true });
    } else {
      targetId = (await browser.tabs.create({ url, active: true })).id;
    }
    requirePeer(peer);
    if (targetId === undefined) throw new Error('The browser did not create a YouTube tab.');
    if (native.guardedEpoch) selectTab(targetId, tabs.has(targetId));
    else activeTabId = targetId;
    const deadline = Date.now() + 12_000;
    while (Date.now() < deadline) {
      requirePeer(peer);
      const state = tabs.get(targetId)?.state;
      if (state?.videoId === videoId && state.capabilities.includes('playPause')) {
        // The snapshot may be stale; autoplay in the current document can win
        // the race. Send the original explicit intent, not a toggle. Content
        // independently confirms the requested video before and after Play.
        requirePeer(peer);
        return sendPlayer(targetId, command);
      }
      await new Promise(resolve => setTimeout(resolve, 200));
    }
    throw new Error('YouTube opened, but the player is not ready. Check the tab, consent prompts and autoplay settings.');
  }
  const targetId = command.tabId ?? activeTabId;
  if (targetId === undefined || !tabs.has(targetId)) throw new Error('No compatible player tab is available.');
  selectTab(targetId, true);
  requirePeer(peer);
  return sendPlayer(targetId, command);
}
async function sendPlayer(tabId: number, command: NativeCommand): Promise<Result> {
  let timeout: ReturnType<typeof setTimeout> | undefined;
  try {
    const result: unknown = await Promise.race([
      browser.tabs.sendMessage(tabId, { type: 'player.command', command }, { frameId: 0 }),
      new Promise<never>((_, reject) => { timeout = setTimeout(() => reject(new Error('The player did not respond.')),
        (command.command === 'seek' || isStep(command.command)) && tabs.get(tabId)?.state.platform === 'netflix' ? 12000 : 5000); })
    ]);
    if (!object(result) || typeof result.ok !== 'boolean' || !onlyKeys(result, ['ok', 'error']) ||
        (result.error !== undefined && typeof result.error !== 'string')) throw new Error('Invalid player response.');
    return result as unknown as Result;
  } finally { if (timeout) clearTimeout(timeout); }
}
async function receiveNative(value: unknown, epoch: string | undefined, peer: symbol) {
  // Even the old unguarded envelope belongs to exactly one physical port.
  if (native.connectionGeneration !== peer) return;
  let command: NativeCommand;
  try { command = parseNativeCommand(value); }
  catch {
    if (object(value) && typeof value.id === 'string' && value.id.length <= 128) {
      if (value.type === 'browser.routedCommand') {
        if (epoch && epoch === native.guardedEpoch && isRouteId(value.expectedRouteId))
          native.send({ version: 1, type: 'browser.guardedResult', id: value.id, routeId: value.expectedRouteId, ok: false, error: 'Invalid browser command.' });
      } else native.send({ version: 1, type: 'browser.result', id: value.id, ok: false, error: 'Invalid browser command.' });
    }
    return;
  }
  let result: Result;
  try { result = await execute(command, epoch, peer); }
  catch (cause) { result = { ok: false, error: cause instanceof Error ? cause.message : 'Browser action failed.' }; }
  if (native.connectionGeneration !== peer) return;
  if (command.type === 'browser.routedCommand') {
    if (epoch && epoch === native.guardedEpoch)
      native.send({ version: 1, type: 'browser.guardedResult', id: command.id, routeId: command.expectedRouteId, ...result });
  } else native.send({ version: 1, type: 'browser.result', id: command.id, ...result });
}

listen((message: unknown, sender) => {
  if (!object(message)) return undefined;
  if (sender.id !== browser.runtime.id) return undefined;
  if (message.type === 'player.state' && sender.tab?.id !== undefined && sender.frameId === 0) {
    const tabId = sender.tab.id;
    if (!onlyKeys(message, ['type', 'instance', 'state', 'routeId', 'epoch', 'revision']) || typeof message.instance !== 'string' || message.instance.length > 64 || !isPlayerState(message.state) || platformForUrl(sender.url ?? '') !== message.state.platform) return undefined;
    const routed = message.routeId !== undefined || message.epoch !== undefined || message.revision !== undefined;
    if (routed && (!isRouteId(message.routeId) || !isRouteId(message.epoch) || !Number.isSafeInteger(message.revision) || (message.revision as number) < 1)) return undefined;
    const state = message.state;
    const instance = message.instance;
    const epoch = routed ? message.epoch as string : undefined;
    const routeId = routed ? message.routeId as string : undefined;
    const revision = routed ? message.revision as number : undefined;
    return browser.tabs.get(tabId).then(async tab => {
      if (platformForUrl(tab.url ?? '') !== state.platform) return { ok: false };
      // SPA routes can change while sender.url still names the original document.
      // Ask the current top document to prove its instance before admitting a new
      // instance or a URL mismatch; late messages from replaced documents fail.
      if (routed || tabs.get(tabId)?.instance !== instance || tab.url !== sender.url) {
        const current: unknown = await browser.tabs.sendMessage(tabId, { type: 'player.identity' }, { frameId: 0 });
        if (!object(current) || current.instance !== instance || current.url !== tab.url ||
            routed && (current.routeId !== routeId || current.epoch !== epoch)) return { ok: false };
      }
      let stepRouteId: string | undefined;
      if (native.stepOffered && routed && epoch === native.guardedEpoch && state.platform === 'netflix' && state.duration > 0 && state.capabilities.includes('seek')) {
        // Old content remains ordinary-only. Probe the current document for
        // the distinct readiness generation, never infer from playback.
        // Bound the optional probe so stalled content cannot withhold ordinary controls.
        stepRouteId = await probeStep(tabId, instance, epoch!, routeId!, tab.url);
        if ((await browser.tabs.get(tabId)).url !== tab.url) return { ok: false };
      }
      const prior = tabs.get(tabId);
      if (routed && prior?.instance === instance && prior.revision !== undefined && revision! <= prior.revision) return { ok: false };
      // A late pre-negotiation state cannot replace a current routed state.
      if (!routed && prior?.instance === instance && prior.epoch && prior.epoch === native.guardedEpoch) return { ok: false };
      const usable = !!epoch && epoch === native.guardedEpoch;
      if (usable && invalidatedRoutes.get(tabId) === routeId) {
        requestInvalidation(tabId, routeId!);
        return { ok: false };
      }
      if (usable) {
        invalidatedRoutes.delete(tabId);
        invalidationRequests.delete(tabId);
      }
      if (routed && native.guardedEpoch && !usable) { resets.delete(tabId); requestRoute(tabId, instance); return { ok: false }; }
      const previous = prior?.state;
      tabs.set(tabId, { instance, state: { ...state, tabId }, routeId: usable ? routeId : undefined, epoch: usable ? epoch : undefined, revision, stepRouteId: usable && native.stepOffered ? stepRouteId : undefined });
      if (!usable) requestRoute(tabId, instance);
      if (pendingActiveTabId === tabId ||
          activeTabId === undefined && (!native.guardedEpoch || pendingActiveTabId === undefined)) {
        if (native.guardedEpoch && activeTabId !== undefined && activeTabId !== tabId)
          invalidateSelection(activeTabId);
        activeTabId = tabId;
        if (pendingActiveTabId === tabId) pendingActiveTabId = undefined;
      }
      const stable = (value: typeof state | undefined) => value ? JSON.stringify({ ...value, tabId: undefined, position: 0 }) : '';
      if (prior?.routeId === (usable ? routeId : undefined) && prior?.stepRouteId === (usable && native.stepOffered ? stepRouteId : undefined) && stable(previous) === stable(state)) publishProgress();
      else publish();
      return { ok: true };
    }).catch(() => ({ ok: false }));
  }
  if (message.type === 'player.gone' && sender.tab?.id !== undefined && sender.frameId === 0) {
    if (tabs.get(sender.tab.id)?.instance === message.instance) forget(sender.tab.id);
    return undefined;
  }
  // Popup messages are accepted only from extension pages, never player frames.
  if (sender.tab || !sender.url?.startsWith(browser.runtime.getURL(''))) return undefined;
  if (message.type === 'popup.status' && onlyKeys(message, ['type'])) {
    return Promise.resolve({ connected: native.connected, connecting: native.connecting, error: native.lastError, activeTabId, tabs: [...tabs.values()].map(item => item.state) });
  }
  if (message.type === 'popup.select' && onlyKeys(message, ['type', 'tabId']) && typeof message.tabId === 'number' && tabs.has(message.tabId)) {
    selectTab(message.tabId, true);
    return Promise.resolve({ ok: true });
  }
  if (message.type === 'popup.reconnect' && onlyKeys(message, ['type'])) {
    native.reconnect();
    return Promise.resolve({ ok: true });
  }
  return undefined;
});
browser.tabs.onRemoved.addListener(tabId => {
  invalidatedRoutes.delete(tabId);
  invalidationRequests.delete(tabId);
  if (native.guardedEpoch && (activeTabId === tabId || pendingActiveTabId === tabId))
    pendingActiveTabId = awaitActivation;
  forget(tabId);
});
browser.tabs.onUpdated.addListener((tabId, change) => {
  if (change.status === 'loading' || change.url) {
    const selected = activeTabId === tabId || pendingActiveTabId === tabId;
    const previousRoute = tabs.get(tabId)?.routeId;
    const epoch = native.guardedEpoch;
    if (epoch && previousRoute) { invalidatedRoutes.set(tabId, previousRoute); invalidationRequests.delete(tabId); }
    // Do not publish a transient different actionable target while the selected tab navigates.
    if (epoch && selected) pendingActiveTabId = tabId;
    forget(tabId);
    if (selected) pendingActiveTabId = tabId;
    // A History API route does not reload its content script. Request a fresh
    // snapshot even when the media values happen to equal the previous snapshot.
    if (epoch && previousRoute) requestInvalidation(tabId, previousRoute);
    else void browser.tabs.sendMessage(tabId, epoch ? { type: 'player.routeInvalidate', epoch } : { type: 'player.snapshot' }, { frameId: 0 }).catch(() => {});
  }
});
browser.tabs.onActivated.addListener(({ tabId }) => selectTab(tabId, tabs.has(tabId)));
// Alarms survive event-page suspension, unlike retry timers. A live native port
// keeps the page alive; the alarm restores it after browser/host restart.
browser.alarms.onAlarm.addListener(alarm => { if (alarm.name === 'native-reconnect' && !native.connected) native.connect(); });
void browser.alarms.create('native-reconnect', { periodInMinutes: 0.5 });
native.connect();
void browser.tabs.query({ url: browser.runtime.getManifest().host_permissions }).then(async existing => {
  const foreground = await browser.tabs.query({ active: true, currentWindow: true });
  if (activeTabId === undefined) pendingActiveTabId = foreground[0]?.id;
  for (const tab of existing) {
    if (tab.id !== undefined) void browser.tabs.sendMessage(tab.id, { type: 'player.snapshot' }, { frameId: 0 }).catch(() => {});
  }
}).catch(() => {});
