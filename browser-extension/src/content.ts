import { NetflixAdapter } from './adapters/netflix';
import { listen } from './messages';
import { YoutubeAdapter } from './adapters/youtube';
import { navigate } from './navigation';
import { RouteLease } from './route';
import { isNavigation, isRouteId, isStep, object, onlyKeys, parseNativeCommand, platformForUrl } from './protocol';

const platform = platformForUrl(location.href);
const adapter = platform === 'youtube' ? new YoutubeAdapter(document) : platform === 'netflix' ? new NetflixAdapter(document) : null;
if (adapter) {
  let observedVideo: HTMLVideoElement | null = null;
  let identity = location.href;
  let ended = false;
  let error: string | undefined;
  let lastState = '';
  let lastSent = 0;
  let busy = false;
  let stopped = false;
  let invalidated = false;
  let timer: ReturnType<typeof setInterval> | undefined;
  const instance = crypto.randomUUID();
  const route = new RouteLease();
  let epoch: string | undefined;
  let stepEpoch: string | undefined;
  let stepLease: string | undefined;
  let stepContentRoute: string | undefined;
  let lastStepSent: string | null | undefined;
  // Only a negotiated background probe enables the independent step lease.
  // Never reuse a generation after an observed loss, including during a delay.
  const observeStep = (routeId: string | undefined): string | undefined => {
    if (stopped || !epoch || stepEpoch !== epoch || !routeId || !(adapter instanceof NetflixAdapter) || !adapter.stepAvailable()) {
      stepLease = stepContentRoute = undefined;
    } else if (!stepLease || stepContentRoute !== routeId) {
      stepContentRoute = routeId;
      stepLease = crypto.randomUUID();
    }
    return stepLease;
  };
  const stepIds = new Set<string>();
  let revision = 0;
  const currentRoute = () => route.observe(location.href, adapter!.video());
  const naturalEnd = (event: Event) => {
    if (!event.isTrusted || !observedVideo?.ended || identity !== location.href || observedVideo !== adapter.video() ||
        document.querySelector('#movie_player.ad-showing, #movie_player.ad-interrupting')) return;
    ended = true;
    void publish(true);
  };
  const resumed = () => { ended = false; error = undefined; void publish(true); };
  const reset = () => { ended = false; void publish(true); };
  const replacedMedia = () => { route.reset(); ended = false; void publish(true); };
  function stop() {
    stopped = true;
    route.reset();
    stepLease = stepContentRoute = undefined;
    clearInterval(timer);
    observedVideo?.removeEventListener('ended', naturalEnd);
    observedVideo?.removeEventListener('playing', resumed);
    observedVideo?.removeEventListener('seeking', reset);
    observedVideo?.removeEventListener('emptied', replacedMedia);
    observedVideo?.removeEventListener('loadstart', replacedMedia);
    observedVideo = null;
  }
  function messagingFailed(cause: unknown) {
    lastState = '';
    lastStepSent = undefined;
    if (cause instanceof Error && /extension context invalidated/i.test(cause.message)) {
      invalidated = true;
      stop();
    }
  }
  async function publish(force = false) {
    if (stopped) return;
    if (identity !== location.href) { identity = location.href; ended = false; error = undefined; }
    const video = adapter!.video();
    if (observedVideo !== video) {
      observedVideo?.removeEventListener('ended', naturalEnd);
      observedVideo?.removeEventListener('playing', resumed);
      observedVideo?.removeEventListener('seeking', reset);
      observedVideo?.removeEventListener('emptied', replacedMedia);
      observedVideo?.removeEventListener('loadstart', replacedMedia);
      observedVideo = video;
      ended = false;
      video?.addEventListener('ended', naturalEnd);
      video?.addEventListener('playing', resumed);
      video?.addEventListener('seeking', reset);
      video?.addEventListener('emptied', replacedMedia);
      video?.addEventListener('loadstart', replacedMedia);
    }
    const state = adapter!.state(ended, error);
    const routeId = epoch ? currentRoute() : undefined;
    // The local dedup key includes readiness only after opt-in. The legacy
    // player.state payload is exact, even when a readiness-only change relays it.
    const step = stepEpoch && stepEpoch === epoch ? (observeStep(routeId) ?? null) : undefined;
    const stepChanged = lastStepSent !== step;
    lastStepSent = step;
    const routeFields = epoch ? { routeId, epoch } : {};
    const serialized = JSON.stringify({ state, ...routeFields });
    if (!force && !stepChanged && (serialized === lastState || Date.now() - lastSent < 1000)) return;
    lastState = serialized;
    lastSent = Date.now();
    try {
      const result: unknown = await browser.runtime.sendMessage({ type: 'player.state', instance, state, ...routeFields, ...(epoch ? { revision: ++revision } : {}) });
      if (object(result) && result.ok === false) { lastState = ''; lastStepSent = undefined; }
    }
    catch (cause) { messagingFailed(cause); }
  }
  listen((message: unknown) => {
    if (object(message) && message.type === 'player.identity' && onlyKeys(message, ['type'])) {
      return Promise.resolve({ instance, url: location.href, ...(epoch && !stopped ? { epoch, routeId: currentRoute() } : {}) });
    }
    if (object(message) && message.type === 'player.stepIdentity' && onlyKeys(message, ['type', 'epoch', 'routeId']) &&
        isRouteId(message.epoch) && isRouteId(message.routeId)) {
      if (stopped || epoch !== message.epoch || currentRoute() !== message.routeId) return Promise.resolve({ ok: false });
      stepEpoch = epoch;
      const stepRouteId = observeStep(message.routeId);
      if (!stepRouteId) return Promise.resolve({ ok: false });
      return Promise.resolve({ instance, url: location.href, epoch, routeId: message.routeId, ready: true, stepRouteId });
    }
    if (object(message) && (message.type === 'player.routeReset' || message.type === 'player.routeInvalidate') && onlyKeys(message, ['type', 'epoch']) && isRouteId(message.epoch)) {
      if (stopped) return Promise.resolve({ ok: false });
      if (epoch !== message.epoch) { stepIds.clear(); stepEpoch = undefined; }
      if (epoch !== message.epoch || message.type === 'player.routeInvalidate') { epoch = message.epoch; stepLease = stepContentRoute = undefined; route.reset(); }
      void publish(true);
      return Promise.resolve({ ok: true });
    }
    if (object(message) && message.type === 'player.snapshot' && onlyKeys(message, ['type'])) {
      return publish(true).then(() => ({ ok: true }));
    }
    if (!object(message) || message.type !== 'player.command') return undefined;
    if (!onlyKeys(message, ['type', 'command'])) return Promise.resolve({ ok: false, error: 'Invalid player message.' });
    return (async () => {
      if (busy) return { ok: false, error: 'The player is processing another action.' };
      busy = true;
      let netflixSeek = false, guarded = false;
      try {
        const command = parseNativeCommand(message.command);
        netflixSeek = platform === 'netflix' && (command.command === 'seek' || isStep(command.command));
        if (command.command === 'selectTab') throw new Error('Tab selection must be handled by the background.');
        if (command.command === 'openYoutube') {
          // Navigation has already been performed by the background. Do not
          // navigate again, toggle playback, or play a different video.
          if (!(adapter instanceof YoutubeAdapter) || stopped)
            throw new Error('The requested YouTube player is not available.');
          const expectedId = new URL(command.url!).searchParams.get('v')!;
          await adapter.ensurePlaying(expectedId, () => {
            if (stopped) throw new Error('The requested YouTube player is not available.');
          });
          error = undefined;
          return { ok: true };
        }
        let guard: (() => void) | undefined;
        if (command.type === 'browser.routedCommand') {
          guarded = true;
          const expectedEpoch = epoch;
          const relative = isStep(command.command);
          const expectedContent = currentRoute();
          guard = () => {
            const live = currentRoute();
            if (stopped || !expectedEpoch || epoch !== expectedEpoch ||
                (relative ? live !== expectedContent || observeStep(live) !== command.expectedRouteId : live !== command.expectedRouteId))
              throw new Error('The selected browser target changed. Refresh its controls and try again.');
          };
          guard();
          if (!isNavigation(command.command) && !adapter!.state(false).capabilities.some(cap => cap === (isStep(command.command) ? 'seek' : command.command)))
            throw new Error('This action is unavailable for the selected player.');
        }
        if (isStep(command.command)) {
          if (!guard || !(adapter instanceof NetflixAdapter) || !adapter.stepAvailable() ||
              stepLease !== command.expectedRouteId) throw new Error('Relative seek is unavailable for the selected player.');
          guard();
          if (stepIds.has(command.id)) throw new Error('Relative seek command was already dispatched.');
          stepIds.add(command.id);
          if (stepIds.size > 8192) stepIds.delete(stepIds.values().next().value!);
          await adapter.step(command.command, guard);
          guard();
        } else if (isNavigation(command.command)) navigate(document, command.command, guard);
        else await adapter!.execute(command.command, command.position, guard);
        error = undefined;
        return { ok: true };
      } catch (cause) {
        error = cause instanceof Error ? cause.message : 'Player action failed.';
        return { ok: false, error };
      } finally {
        busy = false;
        // A state relay can stall while the player is buffering. It must not
        // hold a confirmed Netflix seek or guarded acknowledgement open.
        if (netflixSeek || guarded) void publish(true);
        else await publish(true);
      }
    })();
  });
  timer = setInterval(() => { void publish(); }, 1000);
  // No DOM-wide mutation observer: streaming pages change constantly. The one-second
  // sampler discovers SPA navigation, replacement video elements and contextual controls.
  window.addEventListener('pagehide', () => {
    stop();
    if (invalidated) return;
    try {
      void Promise.resolve(browser.runtime.sendMessage({ type: 'player.gone', instance })).catch(messagingFailed);
    } catch (cause) { messagingFailed(cause); }
  });
  window.addEventListener('pageshow', event => {
    if (event.persisted && !invalidated) {
      stopped = false; route.reset();
      timer = setInterval(() => { void publish(); }, 1000);
      void publish(true);
    }
  });
  void publish(true);
}
