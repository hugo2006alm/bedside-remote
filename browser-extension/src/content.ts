import { NetflixAdapter } from './adapters/netflix';
import { listen } from './messages';
import { YoutubeAdapter } from './adapters/youtube';
import { navigate } from './navigation';
import { isNavigation, object, onlyKeys, parseNativeCommand, platformForUrl } from './protocol';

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
  const naturalEnd = (event: Event) => {
    if (!event.isTrusted || !observedVideo?.ended || identity !== location.href || observedVideo !== adapter.video() ||
        document.querySelector('#movie_player.ad-showing, #movie_player.ad-interrupting')) return;
    ended = true;
    void publish(true);
  };
  const resumed = () => { ended = false; error = undefined; void publish(true); };
  const reset = () => { ended = false; void publish(true); };
  function stop() {
    stopped = true;
    clearInterval(timer);
    observedVideo?.removeEventListener('ended', naturalEnd);
    observedVideo?.removeEventListener('playing', resumed);
    observedVideo?.removeEventListener('seeking', reset);
    observedVideo = null;
  }
  function messagingFailed(cause: unknown) {
    lastState = '';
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
      observedVideo = video;
      ended = false;
      video?.addEventListener('ended', naturalEnd);
      video?.addEventListener('playing', resumed);
      video?.addEventListener('seeking', reset);
    }
    const state = adapter!.state(ended, error);
    const serialized = JSON.stringify(state);
    if (!force && (serialized === lastState || Date.now() - lastSent < 1000)) return;
    lastState = serialized;
    lastSent = Date.now();
    try {
      const result: unknown = await browser.runtime.sendMessage({ type: 'player.state', instance, state });
      if (object(result) && result.ok === false) lastState = '';
    }
    catch (cause) { messagingFailed(cause); }
  }
  listen((message: unknown) => {
    if (object(message) && message.type === 'player.identity' && onlyKeys(message, ['type'])) {
      return Promise.resolve({ instance, url: location.href });
    }
    if (object(message) && message.type === 'player.snapshot' && onlyKeys(message, ['type'])) {
      return publish(true).then(() => ({ ok: true }));
    }
    if (!object(message) || message.type !== 'player.command') return undefined;
    if (!onlyKeys(message, ['type', 'command'])) return Promise.resolve({ ok: false, error: 'Invalid player message.' });
    return (async () => {
      if (busy) return { ok: false, error: 'The player is processing another action.' };
      busy = true;
      let netflixSeek = false;
      try {
        const command = parseNativeCommand(message.command);
        netflixSeek = platform === 'netflix' && command.command === 'seek';
        if (command.command === 'openYoutube' || command.command === 'selectTab') throw new Error('Tab operations must be handled by the background.');
        if (isNavigation(command.command)) navigate(document, command.command);
        else await adapter!.execute(command.command, command.position);
        error = undefined;
        return { ok: true };
      } catch (cause) {
        error = cause instanceof Error ? cause.message : 'Player action failed.';
        return { ok: false, error };
      } finally {
        busy = false;
        // A state relay can stall while the player is buffering. It must not
        // hold a confirmed Netflix seek acknowledgement open.
        if (netflixSeek) void publish(true);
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
      stopped = false;
      timer = setInterval(() => { void publish(); }, 1000);
      void publish(true);
    }
  });
  void publish(true);
}
