import { confirmed, DomAdapter, readyVideo, visible } from './player';
import type { Command, StepCommand } from '../protocol';

const ambiguousAudioMenu = Symbol('ambiguousAudioMenu');

function titleText(element: Element | null): string {
  if (!element) return '';
  const walker = element.ownerDocument.createTreeWalker(element, 4 /* SHOW_TEXT */);
  const fragments: string[] = [];
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const text = node.textContent?.replace(/\s+/g, ' ').trim();
    if (text) fragments.push(text);
  }
  return fragments.join(' ');
}

export class NetflixAdapter extends DomAdapter {
  platform = 'netflix' as const;
  constructor(doc: Document) {
    super(doc, {
      title: '[data-uia="video-title"], [data-uia="player-title"], .video-title',
      player: '[data-uia="watch-video"], .watch-video',
      controls: {
        skipIntro: '[data-uia="player-skip-intro"], [data-uia="skip-intro"]',
        skipRecap: '[data-uia="player-skip-recap"], [data-uia="skip-recap"]',
        nextEpisode: '[data-uia="next-episode-seamless-button"], [data-uia="control-next"]',
        subtitles: '[data-uia="control-audio-subtitle"]',
        audio: '[data-uia="control-audio-subtitle"]'
      }
    });
  }
  override video(): HTMLVideoElement | null {
    // Browse-page trailers and retained episode nodes must not take commands.
    if (!/^\/watch\//.test(this.doc.location.pathname)) return null;
    const episode = Array.from(this.doc.querySelectorAll<HTMLVideoElement>('[data-uia="watch-video"] video, .watch-video video'));
    return readyVideo(episode);
  }
  metadata() {
    const player = this.video()?.closest(this.selectors.player);
    const episodeTitle = titleText(player?.querySelector(this.selectors.title) ?? null);
    return { title: (episodeTitle || titleText(this.doc.querySelector(this.selectors.title)) || this.doc.title.replace(/\s*[-|]\s*Netflix$/, '').replace(/\s+/g, ' ').trim()).slice(0, 512) };
  }
  private timeline(video: HTMLVideoElement): HTMLElement | undefined {
    const player = video.closest(this.selectors.player);
    if (!player) return undefined;
    // Use only the watch player's visible, public timeline, not arbitrary
    // sliders (e.g. volume), preview controls or Netflix player internals.
    for (const selector of [
      '[data-uia="timeline"] input[type="range"], input[type="range"][data-uia="timeline"]',
      '[data-uia="timeline-bar"], [data-uia="timeline"] [role="slider"], [data-uia="timeline"][role="slider"]',
      '[data-uia="timeline"]'
    ]) {
      const match = Array.from(player.querySelectorAll<HTMLElement>(selector)).find(element => {
        if (!visible(element)) return false;
        const bounds = element.getBoundingClientRect();
        return bounds.width > 0 && bounds.height > 0;
      });
      if (match) return match;
    }
    return undefined;
  }

  private stepVideo(): HTMLVideoElement | null {
    if (!/^\/watch\//.test(this.doc.location.pathname)) return null;
    const visibleVideos = Array.from(this.doc.querySelectorAll<HTMLVideoElement>(
      '[data-uia="watch-video"] video, .watch-video video')).filter(visible);
    // Do not rank ambiguous media for a new relative operation.
    return visibleVideos.length === 1 && this.video() === visibleVideos[0] ? visibleVideos[0]! : null;
  }

  stepAvailable(): boolean {
    const video = this.stepVideo();
    return !!video && Number.isFinite(video.currentTime) && video.currentTime >= 0 &&
      this.state(false).capabilities.includes('seek');
  }

  // Resolve a fixed relative intent from the selected media at dispatch, not
  // from the phone's progress sample. Paused playback may need a public
  // timeline reveal first. Never perform a second or unguarded operation.
  async step(command: StepCommand, guard: () => void): Promise<void> {
    guard();
    if (command !== 'seekBack10' && command !== 'seekForward10') throw new Error('Unsupported relative seek.');
    const video = this.stepVideo();
    if (!video || !this.stepAvailable() || video.seeking) throw new Error('Relative seek is unavailable or the player is still seeking.');
    const source = video.currentSrc, path = this.doc.location.pathname, paused = video.paused;
    const sameMedia = () => video.isConnected && this.stepVideo() === video && video.currentSrc === source &&
      this.doc.location.pathname === path;
    const same = () => sameMedia() && video.paused === paused;
    let bar: HTMLElement | undefined;
    if (paused) {
      bar = this.timeline(video);
      if (!bar) {
        const rect = video.getBoundingClientRect();
        guard(); video.dispatchEvent(new this.doc.defaultView!.MouseEvent('mousemove', {
          bubbles: true, clientX: rect.left + rect.width / 2, clientY: rect.top + rect.height * 0.8
        }));
        await confirmed(() => { guard(); return !same() || !!this.timeline(video); }, 600);
        bar = this.timeline(video);
      }
    }
    guard();
    if (!same() || !this.stepAvailable() || video.seeking) throw new Error('Netflix changed the selected player before relative seeking.');
    if (paused && !bar) throw new Error('Netflix timeline is unavailable. Open the playback controls and try again.');
    const position = Math.min(video.duration, Math.max(0, video.currentTime + (command === 'seekForward10' ? 10 : -10)));
    await this.seek(position, () => {
      guard();
      if (!sameMedia()) throw new Error('Netflix changed the selected player while relative seeking.');
    }, { video, bar });
  }

  private async seek(position: number | undefined, guard: () => void,
    prepared?: { video: HTMLVideoElement; bar?: HTMLElement }): Promise<void> {
    guard();
    const video = this.video();
    if (!video || !this.state(false).capabilities.includes('seek') ||
        typeof position !== 'number' || !Number.isFinite(position) || position < 0) {
      throw new Error('Seek is unavailable or the position is invalid.');
    }
    if (prepared && (prepared.video !== video || video.seeking)) throw new Error('Netflix changed the selected player before relative seeking.');
    if (position > video.duration) throw new Error('Seek position exceeds video duration.');
    const path = this.doc.location.pathname;
    const duration = video.duration;
    const wasPaused = video.paused;
    const before = video.currentTime;
    const source = video.currentSrc;
    const delta = Math.abs(position - before);
    const samePlayer = () => this.doc.location.pathname === path && video.isConnected &&
      this.video() === video && video.currentSrc === source && Number.isFinite(video.duration) && position <= video.duration;
    if (delta < 0.25 && !video.seeking) return;

    // A tolerance around the target alone can falsely acknowledge small
    // unexecuted jumps, or an ordinary playing video passing the target.
    // Observe displacement towards the target beyond normal playback,
    // allowing the timeline to quantize the final position.
    const direction = Math.sign(position - before);
    const movement = Math.min(0.25, delta / 2);
    const started = performance.now();
    let lastAt = started;
    let lastTime = before;
    let lastPaused = wasPaused;
    let lastRate = Math.abs(video.playbackRate);
    let ordinaryTravel = 0;
    let observedJump = delta < 0.25;
    let submitted = false;
    const observeJump = (event?: Event) => {
      const now = performance.now();
      const elapsed = Math.max(0, now - lastAt) / 1000;
      const rate = Math.abs(video.playbackRate);
      const current = video.currentTime;
      const ordinary = lastPaused && video.paused ? 0 : elapsed * Math.max(1, lastRate, rate);
      ordinaryTravel += ordinary;
      // A periodic sample can jump when the media engine reports its clock
      // coarsely. Require cumulative movement above ordinary travel, or a
      // local jump at an actual seek event, not at an ordinary playing poll.
      if ((current - before) * direction >= ordinaryTravel + movement ||
          (event !== undefined || lastPaused && video.paused) &&
          (current - lastTime) * direction >= ordinary + movement) observedJump = true;
      lastAt = now;
      lastTime = current;
      lastPaused = video.paused;
      lastRate = rate;
    };
    video.addEventListener('seeking', observeJump);
    video.addEventListener('seeked', observeJump);
    try {
      // Keep the already working nearby seek path for playing video. Far jumps
      // must use the visible timeline so Netflix can manage its own buffering
      // and resume state instead of receiving a raw currentTime assignment.
      if (!wasPaused && delta <= 12) {
        submitted = true;
        await super.execute('seek', position, guard);
      } else {
        let bar = this.timeline(video);
        if (prepared && (!bar || bar !== prepared.bar)) throw new Error('Netflix timeline changed before relative seeking.');
        if (!bar) {
          const rect = video.getBoundingClientRect();
          guard(); video.dispatchEvent(new this.doc.defaultView!.MouseEvent('mousemove', {
            bubbles: true, clientX: rect.left + rect.width / 2, clientY: rect.top + rect.height * 0.8
          }));
          await confirmed(() => !samePlayer() || !!this.timeline(video), 600);
          bar = this.timeline(video);
        }
        guard();
        if (!samePlayer()) throw new Error('Netflix changed the selected video before seeking.');
        if (!bar) {
          if (delta <= 12) {
            submitted = true;
            await super.execute('seek', position, guard);
          } else throw new Error('Netflix timeline is unavailable. Open the playback controls and try again.');
        } else {
          const fraction = position / duration;
          const view = this.doc.defaultView!;
          if (bar instanceof view.HTMLInputElement && bar.type === 'range') {
            const min = bar.min === '' ? 0 : Number(bar.min);
            const max = bar.max === '' ? 100 : Number(bar.max);
            if (!Number.isFinite(min) || !Number.isFinite(max) || max <= min) {
              throw new Error('Netflix timeline has an invalid range.');
            }
            let value = String(min + fraction * (max - min));
            const setter = Object.getOwnPropertyDescriptor(view.HTMLInputElement.prototype, 'value')?.set;
            if (prepared) {
              // A range can snap to a coarse step. Quantize using the HTML
              // range's step base, then sanitize on a detached identical input.
              // Never mutate the real element merely to discover its granularity.
              let candidate = Number(value);
              if (bar.step !== 'any') {
                const parsed = Number(bar.step);
                const step = Number.isFinite(parsed) && parsed > 0 ? parsed : 1;
                const fromValue = bar.getAttribute('value');
                const base = bar.min !== '' ? min : fromValue !== null && Number.isFinite(Number(fromValue)) ? Number(fromValue) : 0;
                const low = Math.ceil((min - base) / step), high = Math.floor((max - base) / step);
                if (low > high) throw new Error('Netflix timeline cannot represent this relative target.');
                candidate = base + Math.min(high, Math.max(low, Math.round((candidate - base) / step))) * step;
              }
              const detached = bar.cloneNode() as HTMLInputElement;
              if (setter) setter.call(detached, String(candidate)); else detached.value = String(candidate);
              value = detached.value;
              const represented = (Number(value) - min) / (max - min) * duration;
              if (!Number.isFinite(represented) || Math.abs(represented - position) > 2 || (represented - before) * direction < movement)
                throw new Error('Netflix timeline cannot represent this relative target.');
            }
            submitted = true;
            guard();
            if (setter) setter.call(bar, value);
            else bar.value = value;
            guard(); bar.dispatchEvent(new view.Event('input', { bubbles: true }));
            guard(); bar.dispatchEvent(new view.Event('change', { bubbles: true }));
          } else {
            const rect = bar.getBoundingClientRect();
            const desired = rect.left + rect.width * fraction;
            const inset = Math.min(0.5, rect.width / 2);
            const right = rect.left + rect.width;
            const inside = Math.min(right - inset, Math.max(rect.left + inset, desired));
            // Chromium can floor MouseEvent coordinates. Use the closest
            // coordinate the browser reports inside the visible timeline,
            // not a fractional point that the player will never receive.
            let x: number | undefined;
            for (const candidate of [inside, Math.floor(inside), Math.ceil(inside)]) {
              const actual = new view.MouseEvent('click', { clientX: candidate }).clientX;
              if (actual >= rect.left && actual < right &&
                  (x === undefined || Math.abs(actual - desired) < Math.abs(x - desired))) x = actual;
            }
            if (x === undefined) throw new Error('Netflix timeline has no usable pointer position. Use the player controls.');
            if (prepared) {
              const represented = (x - rect.left) / rect.width * duration;
              if (!Number.isFinite(represented) || Math.abs(represented - position) > 2 || (represented - before) * direction < movement)
                throw new Error('Netflix timeline cannot represent this relative target.');
            }
            const y = rect.top + rect.height / 2;
            const hit = this.doc.elementFromPoint?.(x, y);
            const target = hit && bar.contains(hit) ? hit : bar;
            const point = { bubbles: true, cancelable: true, clientX: x, clientY: y, button: 0 };
            submitted = true;
            guard(); target.dispatchEvent(new view.MouseEvent('mousedown', { ...point, buttons: 1 }));
            guard(); target.dispatchEvent(new view.MouseEvent('mouseup', { ...point, buttons: 0 }));
            guard(); target.dispatchEvent(new view.MouseEvent('click', { ...point, buttons: 0 }));
          }
        }
      }

      // Do not retry a submitted seek or force playback. Wait for the selected
      // video to reach the requested time, allowing ordinary long-seek buffering.
      const reached = await confirmed(() => {
        guard();
        if (!samePlayer() || video.error) throw new Error('Netflix changed or stopped the selected video while seeking.');
        observeJump();
        const elapsed = (performance.now() - started) / 1000;
        const atTarget = video.currentTime >= position - 2 &&
          video.currentTime <= position + 2 + (wasPaused ? 0 : elapsed * Math.max(1, video.playbackRate));
        if (!observedJump || !atTarget || video.seeking) return false;
        if (wasPaused && !video.paused) { guard(); video.pause(); }
        // Seeking exactly to the end can legitimately stop playback. Do not
        // restart it or falsely time out after the requested jump succeeded.
        return video.paused === wasPaused ||
          !wasPaused && video.ended && position >= video.duration - 0.25;
      }, delta <= 12 && !wasPaused ? 2500 : 8000);
      if (!reached) throw new Error('Netflix did not confirm the requested position. Check the timeline in the player.');
    } catch (cause) {
      // A submitted timeline action can unexpectedly start paused playback
      // even when the seek fails. Restore it only on the same watch source.
      if (submitted && wasPaused && !video.paused && samePlayer()) { guard(); video.pause(); }
      throw cause;
    } finally {
      video.removeEventListener('seeking', observeJump);
      video.removeEventListener('seeked', observeJump);
    }
  }

  private audioMenu(button: HTMLElement): HTMLElement | undefined | typeof ambiguousAudioMenu {
    // Public ARIA IDREF lists can name a menu outside the player, and
    // a portaled menu may name the toggle instead of exposing aria-controls.
    const explicit = new Set<HTMLElement>();
    for (const id of [button.getAttribute('aria-controls'), button.getAttribute('aria-owns')]
      .filter(Boolean).join(' ').split(/\s+/)) {
      if (!id) continue;
      const menu = this.doc.getElementById(id);
      if (visible(menu)) explicit.add(menu);
    }
    if (button.id) {
      for (const menu of this.doc.querySelectorAll<HTMLElement>('[role="menu"][aria-labelledby], [role="listbox"][aria-labelledby], [role="dialog"][aria-labelledby]')) {
        if (menu.getAttribute('aria-labelledby')!.split(/\s+/).includes(button.id) && visible(menu)) explicit.add(menu);
      }
    }
    if (explicit.size) return explicit.size === 1 ? [...explicit][0] : ambiguousAudioMenu;
    return Array.from(this.doc.querySelectorAll<HTMLElement>('[data-uia="selector-audio-subtitle"], .track-list-container, [data-uia="audio-subtitle-controller"] [role="menu"], .audio-subtitle-controller [role="menu"]')).find(visible);
  }
  private knownAudioMenu(button: HTMLElement): HTMLElement | undefined {
    const menu = this.audioMenu(button);
    if (menu === ambiguousAudioMenu) throw new Error('Audio/subtitles menu relationship is ambiguous.');
    return menu;
  }
  private async waitForMenu(button: HTMLElement, wasOpen: boolean, hadMenu: boolean, expanded: string | null, timeout: number, guard: () => void): Promise<boolean> {
    const deadline = Date.now() + timeout;
    do {
      guard();
      const current = this.button('audio') ?? button;
      const value = current.getAttribute('aria-expanded');
      const menu = this.knownAudioMenu(current);
      if ((wasOpen ? hadMenu && !menu : !!menu) || expanded !== null && value === String(!wasOpen) && value !== expanded) return true;
      await new Promise(resolve => setTimeout(resolve, 50));
    } while (Date.now() < deadline);
    return false;
  }
  override async execute(command: Command, position?: number, guard: () => void = () => {}): Promise<void> {
    guard();
    if (command === 'seek') return this.seek(position, guard);
    if (command === 'playPause' || command === 'fullscreen') {
      const video = this.video();
      const player = video?.closest(this.selectors.player);
      await super.execute(command, position, guard);
      const focused = this.doc.activeElement;
      if (video && video === this.video() && !video.paused &&
          focused instanceof this.doc.defaultView!.HTMLElement && player?.contains(focused) &&
          focused.matches('[data-bedside-remote-focus="true"]') &&
          !focused.closest('[role="dialog"], [aria-modal="true"], [role="menu"], [data-uia="selector-audio-subtitle"], .track-list-container') &&
          !this.doc.querySelector('[data-uia="control-audio-subtitle"][aria-expanded="true"]') &&
          this.audioMenu(focused) === undefined) {
        guard(); focused.blur();
      }
      return;
    }
    if (command !== 'audio' && command !== 'subtitles') return super.execute(command, position, guard);
    const button = this.video() ? this.button('audio') : null;
    if (!button) throw new Error('Audio and subtitles are unavailable for this player.');
    const menu = this.knownAudioMenu(button);
    const expanded = button.getAttribute('aria-expanded');
    const wasOpen = !!menu || expanded === 'true';
    guard(); button.click();
    if (await this.waitForMenu(button, wasOpen, !!menu, expanded, wasOpen ? 450 : 1200, guard)) return;
    if (wasOpen) {
      // Netflix also uses hover controllers whose button only opens the menu.
      // Leave that controller through normal DOM events; never hide it ourselves.
      const current = this.button('audio') ?? button;
      const Mouse = this.doc.defaultView!.MouseEvent;
      const destination = this.video() ?? this.doc.body;
      guard(); this.knownAudioMenu(current); current.blur();
      guard(); this.knownAudioMenu(current); current.dispatchEvent(new Mouse('mouseout', { bubbles: true, relatedTarget: destination }));
      guard(); this.knownAudioMenu(current); menu?.dispatchEvent(new Mouse('mouseout', { bubbles: true, relatedTarget: destination }));
      guard(); this.knownAudioMenu(current); current.closest('.audio-subtitle-controller, [data-uia="audio-subtitle-controller"]')?.dispatchEvent(new Mouse('mouseleave', { relatedTarget: destination }));
      if (await this.waitForMenu(current, wasOpen, !!menu, expanded, 1000, guard)) return;
    }
    const markers = Array.from(this.doc.querySelectorAll<HTMLElement>('[data-uia*="audio"], [data-uia*="subtitle"], [role="menu"], [role="listbox"]'))
      .filter(visible)
      .map(element => element.getAttribute('data-uia') || element.getAttribute('role') || '')
      .filter(marker => /^[a-zA-Z0-9_-]{1,64}$/.test(marker));
    const diagnostic = [...new Set(markers)].slice(0, 6).join(', ').slice(0, 155);
    // Only public control identifiers: never titles, chosen languages or page content.
    throw new Error(`Audio/subtitles menu change was not confirmed. Visible controls: ${diagnostic || 'none'}.`);
  }
}
