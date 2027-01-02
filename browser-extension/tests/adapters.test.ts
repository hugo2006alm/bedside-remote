import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { JSDOM } from 'jsdom';
import { YoutubeAdapter } from '../src/adapters/youtube';
import { NetflixAdapter } from '../src/adapters/netflix';

async function fixture(name: 'youtube' | 'netflix') {
  const html = await readFile(new URL(`fixtures/${name}.html`, import.meta.url), 'utf8');
  const dom = new JSDOM(html, { url: name === 'youtube' ? 'https://www.youtube.com/watch?v=dQw4w9WgXcQ' : 'https://www.netflix.com/watch/12345' });
  // JSDOM has no layout/media engine: provide only the explicitly tested fixture state.
  for (const element of dom.window.document.querySelectorAll('*')) Object.defineProperty(element, 'getClientRects', { value: () => [{ width: 10, height: 10 }] });
  const video = dom.window.document.querySelector('video')!;
  let paused = true;
  Object.defineProperties(video, {
    duration: { value: 120, configurable: true },
    readyState: { value: 4, configurable: true },
    paused: { get: () => paused },
    seekable: { value: { length: 1, start: () => 0, end: () => 120 } },
    play: { value: async () => { paused = false; }, configurable: true },
    pause: { value: () => { paused = true; } }
  });
  const adapter = name === 'youtube' ? new YoutubeAdapter(dom.window.document) : new NetflixAdapter(dom.window.document);
  return { dom, video, adapter };
}
test('Netflix selects the episode video instead of a retained Home preview', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  const preview = dom.window.document.createElement('video');
  preview.hidden = true; dom.window.document.body.prepend(preview);
  assert.equal(adapter.video(), video);
  assert.equal(adapter.state(false).title, 'Evening episode');
  assert.equal(adapter.state(false).duration, 120);
  dom.window.close();
});

test('Netflix releases remote navigation focus when playback resumes or fullscreen exits', async () => {
  const { dom, adapter } = await fixture('netflix');
  const doc = dom.window.document;
  const button = doc.querySelector<HTMLButtonElement>('[data-uia="control-next"]')!;
  button.dataset.bedsideRemoteFocus = 'true';
  button.focus();
  await adapter.execute('playPause');
  assert.notEqual(doc.activeElement, button);

  button.focus();
  Object.defineProperty(doc, 'fullscreenElement', { value: button.parentElement });
  doc.exitFullscreen = async () => {};
  await adapter.execute('fullscreen');
  assert.notEqual(doc.activeElement, button);

  button.focus();
  await adapter.execute('playPause');
  assert.equal(doc.activeElement, button);
  delete button.dataset.bedsideRemoteFocus;
  await adapter.execute('playPause');
  assert.equal(doc.activeElement, button);
  dom.window.close();
});

test('YouTube reports public metadata, finite progress and actual available controls', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  video.currentTime = 24;
  const state = adapter.state(false);
  assert.equal(state.videoId, 'dQw4w9WgXcQ');
  assert.equal(state.title, 'A quiet room');
  assert.equal(state.channel, 'Bedside channel');
  assert.equal(state.position, 24);
  assert.deepEqual(state.capabilities, ['playPause', 'seek', 'subtitles']);
  assert.equal(state.ended, false);
  assert.equal(adapter.state(true).ended, true);
  dom.window.close();
});
test('play/pause and seek verify media state; unavailable and gesture-only actions fail', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  await adapter.execute('playPause');
  assert.equal(video.paused, false);
  await adapter.execute('playPause');
  assert.equal(video.paused, true);
  await adapter.execute('seek', 75);
  assert.equal(video.currentTime, 75);
  await assert.rejects(adapter.execute('seek', 121), /exceeds/);
  await assert.rejects(adapter.execute('seek', -1));
  await assert.rejects(adapter.execute('skipIntro'), /unavailable/);
  await assert.rejects(adapter.execute('fullscreen'), /requires a click/);
  dom.window.close();
});

test('YouTube channel metadata excludes hidden duplicate labels and collapses layout whitespace', async () => {
  const { dom, adapter } = await fixture('youtube');
  dom.window.document.querySelector('#channel-name')!.innerHTML = '<a>Bedside\n  channel</a><span hidden>Bedside channel</span>';
  assert.equal(adapter.state(false).channel, 'Bedside channel');
  dom.window.close();
});
test('autoplay denial is explicit and never reported as successful playback', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  Object.defineProperty(video, 'play', { value: async () => { throw new Error('NotAllowedError'); } });
  await assert.rejects(adapter.execute('playPause'), /blocked.*autoplay/);
  assert.equal(adapter.state(false).paused, true);
  dom.window.close();
});
test('live/unknown duration never emits nonfinite values or advertises seeking', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  Object.defineProperty(video, 'duration', { value: Infinity });
  assert.equal(adapter.state(false).duration, 0);
  assert.equal(adapter.state(false).capabilities.includes('seek'), false);
  dom.window.close();
});
test('YouTube subtitles require observable confirmation', async () => {
  const { dom, adapter } = await fixture('youtube');
  const button = dom.window.document.querySelector('button')!;
  await assert.rejects(adapter.execute('subtitles'), /did not confirm/);
  button.addEventListener('click', () => button.setAttribute('aria-pressed', 'true'));
  await adapter.execute('subtitles');
  dom.window.close();
});
test('Netflix contextual actions are isolated, visible and confirm actual effect', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  assert.equal(adapter.state(false).title, 'Evening episode');
  assert.deepEqual(adapter.state(false).capabilities, ['playPause', 'seek', 'skipIntro', 'nextEpisode', 'subtitles', 'audio']);
  await assert.rejects(adapter.execute('skipRecap'), /unavailable/);
  await assert.rejects(adapter.execute('skipIntro'), /did not confirm/);
  dom.window.document.querySelector('[data-uia="player-skip-intro"]')!.addEventListener('click', () => { video.currentTime = 45; });
  await adapter.execute('skipIntro');
  const menu = dom.window.document.querySelector('[data-uia="control-audio-subtitle"]')!;
  menu.addEventListener('click', () => menu.setAttribute('aria-expanded', 'true'));
  await adapter.execute('audio');
  dom.window.close();
});
test('missing/failed player exposes no playback controls and reports media errors', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  Object.defineProperty(video, 'error', { value: { code: 3 } });
  assert.equal(adapter.state(false).capabilities.includes('playPause'), false);
  assert.match(adapter.state(false).error!, /Media playback error/);
  video.remove();
  assert.equal(adapter.state(true).ended, false);
  assert.equal(adapter.state(false).duration, 0);
  dom.window.close();
});

test('Netflix separates series, episode number and episode title text nodes', async () => {
  const { dom, adapter } = await fixture('netflix');
  const title = dom.window.document.querySelector('[data-uia="video-title"]')!;
  const spans = ['Evening series', 'E03', 'A quiet episode'].map(text => {
    const span = dom.window.document.createElement('span'); span.textContent = text; return span;
  });
  title.replaceChildren(...spans);
  assert.equal(adapter.metadata().title, 'Evening series E03 A quiet episode');
  dom.window.close();
});

test('Netflix audio and subtitles share a menu that confirms both opening and closing without aria-expanded', async () => {
  const { dom, adapter } = await fixture('netflix');
  const button = dom.window.document.querySelector<HTMLElement>('[data-uia="control-audio-subtitle"]')!;
  button.removeAttribute('aria-expanded');
  const menu = dom.window.document.createElement('div');
  menu.dataset.uia = 'selector-audio-subtitle'; menu.hidden = true;
  Object.defineProperty(menu, 'getClientRects', { value: () => [{ width: 200, height: 200 }] });
  dom.window.document.body.append(menu);
  button.addEventListener('click', () => { menu.hidden = !menu.hidden; });
  await adapter.execute('audio'); assert.equal(menu.hidden, false);
  await adapter.execute('subtitles'); assert.equal(menu.hidden, true);
  dom.window.close();
});

test('Netflix closes a hover-only audio menu through controller leave events', async () => {
  const { dom, adapter } = await fixture('netflix');
  const button = dom.window.document.querySelector<HTMLElement>('[data-uia="control-audio-subtitle"]')!;
  button.removeAttribute('aria-expanded');
  const menu = dom.window.document.createElement('div'); menu.className = 'track-list-container'; menu.hidden = true;
  Object.defineProperty(menu, 'getClientRects', { value: () => [{ width: 200, height: 200 }] });
  dom.window.document.body.append(menu);
  button.addEventListener('click', () => { menu.hidden = false; });
  button.addEventListener('mouseout', () => { menu.hidden = true; });
  await adapter.execute('audio'); assert.equal(menu.hidden, false);
  await adapter.execute('audio'); assert.equal(menu.hidden, true);
  dom.window.close();
});

test('an unrelated open dialog cannot falsely confirm the Netflix audio menu', async () => {
  const { dom, adapter } = await fixture('netflix');
  const dialog = dom.window.document.createElement('div'); dialog.setAttribute('role', 'dialog');
  Object.defineProperty(dialog, 'getClientRects', { value: () => [{ width: 200, height: 200 }] });
  dom.window.document.body.append(dialog);
  await assert.rejects(adapter.execute('audio'), /not confirmed.*control-audio-subtitle/);
  dom.window.document.querySelector('[data-uia="control-audio-subtitle"]')!.setAttribute('aria-expanded', 'true');
  await assert.rejects(adapter.execute('audio'), /not confirmed/, 'an unchanged expanded flag cannot falsely confirm closing');
  dom.window.close();
});

test('YouTube controls stay on the visible watch video, not a miniplayer or advert', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  const doc = dom.window.document;
  const preview = doc.createElement('video');
  doc.body.prepend(preview);
  assert.equal(adapter.video(), video);
  const player = doc.querySelector('#movie_player')!;
  player.classList.add('ad-showing');
  assert.equal(adapter.video(), null);
  assert.deepEqual(adapter.state(false).capabilities, []);
  player.classList.remove('ad-showing');
  dom.window.history.pushState({}, '', '/results?search_query=demo');
  assert.equal(adapter.video(), null);
  dom.window.history.pushState({}, '', '/watch?v=dQw4w9WgXcQ');
  assert.equal(adapter.video(), video);
  dom.window.close();
});

function visibleLayout(element: Element) {
  Object.defineProperty(element, 'getClientRects', { value: () => [{ width: 10, height: 10 }] });
}

function addedVideo(doc: Document, owner: Element, readyState = 4) {
  const video = doc.createElement('video');
  owner.append(video); visibleLayout(video);
  let paused = true;
  Object.defineProperties(video, {
    readyState: { value: readyState }, duration: { value: 120 }, paused: { get: () => paused },
    seekable: { value: { length: 1, start: () => 0, end: () => 120 } },
    play: { value: async () => { paused = false; } }, pause: { value: () => { paused = true; } }
  });
  return video;
}

test('YouTube route-specific owner ignores a retained playing watch video when active Shorts take over', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  const doc = dom.window.document;
  const shortOwner = doc.createElement('ytd-reel-video-renderer');
  shortOwner.setAttribute('is-active', ''); doc.body.append(shortOwner); visibleLayout(shortOwner);
  const short = addedVideo(doc, shortOwner);
  try {
    await adapter.execute('playPause'); assert.equal(video.paused, false);
    assert.equal(adapter.video(), video, 'watch route admits only its watch player');
    dom.window.history.pushState({}, '', '/shorts/abcdefghijk');
    assert.equal(adapter.video(), short, 'retained playing watch player must not win Shorts selection');
    await adapter.execute('playPause'); assert.equal(short.paused, false);
    const duplicate = doc.createElement('ytd-reel-video-renderer');
    duplicate.setAttribute('is-active', ''); doc.body.append(duplicate); visibleLayout(duplicate);
    const otherShort = addedVideo(doc, duplicate, 0);
    assert.equal(adapter.video(), null, 'two visible active owners are ambiguous even while one is loading');
    assert.deepEqual(adapter.state(false).capabilities, []);
    await assert.rejects(adapter.execute('playPause'), /unavailable/);
    assert.equal(short.paused, false); assert.equal(otherShort.paused, true);
    duplicate.remove(); shortOwner.removeAttribute('is-active');
    assert.equal(adapter.video(), null, 'no verified active Shorts owner: do not fall back to watch');
  } finally { dom.window.close(); }
});

test('YouTube route-specific owner rejects ambiguous watch targets, invalid routes and nonready videos', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  const doc = dom.window.document;
  const duplicate = doc.createElement('div'); duplicate.id = 'movie_player'; doc.body.append(duplicate); visibleLayout(duplicate);
  addedVideo(doc, duplicate);
  try {
    assert.equal(adapter.video(), null);
    duplicate.hidden = true;
    assert.equal(adapter.video(), video, 'known hidden owner does not create ambiguity');
    const loading = addedVideo(doc, video.parentElement!, 0);
    assert.equal(adapter.video(), null, 'one visible media element must be established, not ranked');
    loading.remove(); assert.equal(adapter.video(), video);
    for (const route of ['/watch', '/watch?v=abcdefghijk&v=dQw4w9WgXcQ', '/shorts/not-an-id', '/live/not-an-id']) {
      dom.window.history.pushState({}, '', route); assert.equal(adapter.video(), null, route);
    }
    dom.window.history.pushState({}, '', '/live/dQw4w9WgXcQ');
    Object.defineProperty(video, 'duration', { value: Infinity });
    assert.equal(adapter.video(), video); assert.equal(adapter.state(false).capabilities.includes('seek'), false);
    dom.window.history.pushState({}, '', '/embed/dQw4w9WgXcQ');
    assert.equal(adapter.video(), video);
    Object.defineProperty(video, 'readyState', { value: 0 });
    assert.equal(adapter.video(), null); assert.deepEqual(adapter.state(false).capabilities, []);
  } finally { dom.window.close(); }
});

test('YouTube route-specific owner requires one verifiable captions control in the same player', async () => {
  const { dom, adapter } = await fixture('youtube');
  const doc = dom.window.document;
  const button = doc.querySelector<HTMLButtonElement>('.ytp-subtitles-button')!;
  try {
    button.removeAttribute('aria-pressed');
    assert.equal(adapter.state(false).capabilities.includes('subtitles'), false);
    await assert.rejects(adapter.execute('subtitles'), /unavailable/);
    button.setAttribute('aria-pressed', 'false');
    const other = button.cloneNode() as HTMLButtonElement; visibleLayout(other); button.after(other);
    assert.equal(adapter.state(false).capabilities.includes('subtitles'), false);
    await assert.rejects(adapter.execute('subtitles'), /unavailable/);
    other.hidden = true;
    button.addEventListener('click', () => button.setAttribute('aria-pressed', 'true'));
    assert.equal(adapter.state(false).capabilities.includes('subtitles'), true);
    await adapter.execute('subtitles'); assert.equal(button.getAttribute('aria-pressed'), 'true');
  } finally { dom.window.close(); }
});

test('YouTube route-specific owner must own fullscreen before remote exit can be offered or executed', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  const doc = dom.window.document;
  const unrelated = doc.createElement('div'); doc.body.append(unrelated);
  let fullscreen: Element | null = unrelated; let exits = 0;
  Object.defineProperty(doc, 'fullscreenElement', { get: () => fullscreen });
  doc.exitFullscreen = async () => { exits++; fullscreen = null; };
  try {
    assert.equal(adapter.state(false).capabilities.includes('fullscreen'), false);
    await assert.rejects(adapter.execute('fullscreen'), /selected player/); assert.equal(exits, 0);
    fullscreen = video.parentElement; assert.equal(adapter.state(false).capabilities.includes('fullscreen'), true);
    await adapter.execute('fullscreen'); assert.equal(exits, 1);
    fullscreen = video; await adapter.execute('fullscreen'); assert.equal(exits, 2);
    fullscreen = doc.body; assert.equal(adapter.state(false).capabilities.includes('fullscreen'), false);
  } finally { dom.window.close(); }
});

test('YouTube retained media mismatching an explicit initial route marker stays unavailable after a marker-only update', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  const doc = dom.window.document;
  const owner = doc.querySelector('#movie_player')!;
  let source = 'blob:old-fixture';
  Object.defineProperty(video, 'currentSrc', { get: () => source });
  try {
    owner.setAttribute('video-id', 'abcdefghijk');
    assert.equal(adapter.video(), null, 'the first observed DOM explicitly disagrees with the selected URL');
    owner.setAttribute('video-id', 'dQw4w9WgXcQ');
    assert.equal(adapter.video(), null, 'relabeling the same retained media cannot admit it');
    source = 'blob:new-fixture'; assert.equal(adapter.video(), video);
  } finally { dom.window.close(); }
});

for (const failed of [false, true]) {
  test(`YouTube ${failed ? 'failed' : 'loading'} same-route source does not replace the last ready source observation`, async () => {
    const { dom, video, adapter } = await fixture('youtube');
    const doc = dom.window.document;
    const owner = doc.querySelector('#movie_player')!;
    let source = 'blob:old-fixture', readiness = 4, mediaError: object | null = null;
    Object.defineProperties(video, {
      currentSrc: { get: () => source }, readyState: { get: () => readiness }, error: { get: () => mediaError }
    });
    try {
      owner.setAttribute('video-id', 'dQw4w9WgXcQ');
      assert.equal(adapter.video(), video);
      source = 'blob:provisional-fixture'; readiness = failed ? 4 : 0; mediaError = failed ? { code: 3 } : null;
      assert.equal(adapter.video(), null, 'a provisional source is observed before the URL changes');
      dom.window.history.pushState({}, '', '/watch?v=abcdefghijk');
      owner.setAttribute('video-id', 'abcdefghijk');
      source = 'blob:old-fixture'; readiness = 4; mediaError = null;
      assert.equal(adapter.video(), null, 'last known ready source belongs to the previous route');
      source = 'blob:confirmed-fixture'; assert.equal(adapter.video(), video);
    } finally { dom.window.close(); }
  });
}

test('YouTube retained media can exit fullscreen on a same-player inner wrapper containing the video', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  const doc = dom.window.document;
  const wrapper = doc.createElement('div'); wrapper.className = 'html5-video-container'; visibleLayout(wrapper);
  video.parentElement!.append(wrapper); wrapper.append(video);
  let fullscreen: Element | null = wrapper; let exits = 0;
  Object.defineProperty(doc, 'fullscreenElement', { get: () => fullscreen });
  doc.exitFullscreen = async () => { exits++; fullscreen = null; };
  try {
    assert.equal(adapter.video(), video);
    assert.equal(adapter.state(false).capabilities.includes('fullscreen'), true);
    await adapter.execute('fullscreen'); assert.equal(exits, 1);
  } finally { dom.window.close(); }
});

test('YouTube route-specific owner does not rank two ready Music media nodes', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  dom.reconfigure({ url: 'https://music.youtube.com/watch?v=abcdefghijk' });
  video.classList.add('html5-main-video');
  try {
    assert.equal(adapter.video(), video);
    const other = addedVideo(dom.window.document, dom.window.document.body); other.classList.add('html5-main-video');
    assert.equal(adapter.video(), null);
    await assert.rejects(adapter.execute('playPause'), /unavailable/);
    assert.equal(video.paused, true); assert.equal(other.paused, true);
  } finally { dom.window.close(); }
});

test('YouTube confirms subtitles even when the SPA replaces the control', async () => {
  const { dom, adapter } = await fixture('youtube');
  const button = dom.window.document.querySelector('.ytp-subtitles-button')!;
  button.addEventListener('click', () => setTimeout(() => {
    const next = button.cloneNode() as HTMLElement;
    next.setAttribute('aria-pressed', 'true');
    Object.defineProperty(next, 'getClientRects', { value: () => [{ width: 10, height: 10 }] });
    button.replaceWith(next);
  }, 250), { once: true });
  await adapter.execute('subtitles');
  assert.equal(dom.window.document.querySelector('.ytp-subtitles-button')?.getAttribute('aria-pressed'), 'true');
  dom.window.close();
});

test('Netflix ignores a retained spinner or browse preview and waits for contextual navigation', async () => {
  const { dom, adapter, video } = await fixture('netflix');
  const doc = dom.window.document;
  const remnant = doc.createElement('div');
  remnant.className = 'watch-video';
  remnant.innerHTML = '<video></video><button data-uia="control-next">Retained next</button>';
  doc.body.prepend(remnant);
  for (const element of remnant.querySelectorAll('*')) Object.defineProperty(element, 'getClientRects', { value: () => [{ width: 10, height: 10 }] });
  assert.equal(adapter.video(), video);
  doc.querySelector('[data-uia="watch-video"] [data-uia="control-next"]')!.addEventListener('click', () =>
    setTimeout(() => dom.window.history.pushState({}, '', '/watch/12346'), 500), { once: true });
  await adapter.execute('nextEpisode');
  assert.equal(doc.location.pathname, '/watch/12346');
  dom.window.history.pushState({}, '', '/browse');
  assert.equal(adapter.video(), null);
  assert.deepEqual(adapter.state(false).capabilities, []);
  dom.window.close();
});

function timeline(dom: JSDOM, video: HTMLVideoElement, width = 120) {
  const bar = dom.window.document.createElement('div');
  bar.dataset.uia = 'timeline-bar';
  bar.setAttribute('role', 'slider');
  Object.defineProperties(bar, {
    getClientRects: { value: () => [{ width, height: 10 }] },
    getBoundingClientRect: { value: () => ({ left: 20, top: 50, width, height: 10 }) }
  });
  video.parentElement!.append(bar);
  return bar;
}

for (const paused of [true, false]) {
  test(`Netflix long seek uses the public timeline and preserves paused=${paused}`, async () => {
    const { dom, video, adapter } = await fixture('netflix');
    try {
      if (!paused) await video.play();
      let position = 10;
      let seeking = false;
      Object.defineProperties(video, {
        currentTime: { get: () => position, set: () => { throw new Error('Unsafe raw long seek'); } },
        seeking: { get: () => seeking }
      });
      const bar = timeline(dom, video);
      const volume = dom.window.document.createElement('div');
      volume.setAttribute('role', 'slider');
      video.parentElement!.prepend(volume);
      volume.onclick = () => assert.fail('Volume slider must not receive seek events');
      let clicks = 0;
      bar.onclick = event => {
        clicks++;
        assert.equal(event.clientX, 110);
        seeking = true;
        setTimeout(() => { position = 90; seeking = false; }, 120);
      };
      await adapter.execute('seek', 90);
      assert.equal(clicks, 1);
      assert.equal(video.currentTime, 90);
      assert.equal(video.paused, paused);
      assert.equal(video.seeking, false);
    } finally { dom.window.close(); }
  });
}

for (const paused of [true, false]) {
  test('Netflix uses the closest visible time on a pixel-quantized timeline (paused=' + paused + ')', async () => {
    const { dom, video, adapter } = await fixture('netflix');
    try {
      if (!paused) await video.play();
      let position = 1800;
      const duration = 7200;
      const width = 640;
      Object.defineProperties(video, {
        duration: { value: duration },
        currentTime: { get: () => position, set: () => { throw new Error('Unsafe raw long seek'); } }
      });
      // Chromium exposes integer coordinates on constructed MouseEvents, while
      // JSDOM retains fractions. Model the coordinates dispatched to the slider.
      const Mouse = dom.window.MouseEvent;
      Object.defineProperty(dom.window, 'MouseEvent', {
        value: class extends Mouse {
          override get clientX() { return Math.floor(super.clientX); }
        }
      });
      const bar = timeline(dom, video, width);
      const clicks: number[] = [];
      bar.onclick = event => {
        clicks.push(event.clientX);
        position = (event.clientX - 20) / width * duration;
      };
      await adapter.execute('seek', 5399);
      assert.deepEqual(clicks, [500]);
      assert.equal(video.currentTime, 5400);
      assert.equal(video.paused, paused);
    } finally { dom.window.close(); }
  });
}

test('Netflix retains the existing short seek path while playing', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    await video.play();
    video.currentTime = 20;
    const bar = timeline(dom, video);
    bar.onclick = () => assert.fail('Short playing seek must not depend on controls');
    await adapter.execute('seek', 30);
    assert.equal(video.currentTime, 30);
    assert.equal(video.paused, false);
  } finally { dom.window.close(); }
});

test('Netflix reveals a timeline when paused without toggling playback', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    const bar = timeline(dom, video);
    bar.hidden = true;
    video.addEventListener('mousemove', () => { bar.hidden = false; });
    bar.onclick = () => { video.currentTime = 75; };
    await adapter.execute('seek', 75);
    assert.equal(video.paused, true);
    assert.equal(video.currentTime, 75);
  } finally { dom.window.close(); }
});

test('Netflix refuses an unobserved far seek rather than assigning raw currentTime', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    video.currentTime = 10;
    await assert.rejects(adapter.execute('seek', 90), /timeline is unavailable/);
    assert.equal(video.currentTime, 10);
    await assert.rejects(adapter.execute('seek', 121), /exceeds/);
    assert.equal(video.paused, true);
  } finally { dom.window.close(); }
});

test('Netflix does not issue a seek to a replaced watch player or retry a failed seek', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    let count = 0;
    const bar = timeline(dom, video);
    bar.onclick = () => {
      count++;
      dom.window.history.pushState({}, '', '/watch/56789');
    };
    await assert.rejects(adapter.execute('seek', 90), /changed or stopped/);
    assert.equal(count, 1);
    assert.equal(video.currentTime, 0);
  } finally { dom.window.close(); }
});

test('Netflix uses an accessible range timeline and leaves paused playback paused', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    const input = dom.window.document.createElement('input');
    input.type = 'range';
    input.dataset.uia = 'timeline';
    input.min = '0'; input.max = '120000';
    Object.defineProperties(input, {
      getClientRects: { value: () => [{ width: 120, height: 10 }] },
      getBoundingClientRect: { value: () => ({ left: 20, top: 50, width: 120, height: 10 }) }
    });
    input.addEventListener('change', () => { video.currentTime = Number(input.value) / 1000; });
    video.parentElement!.append(input);
    await adapter.execute('seek', 80);
    assert.equal(input.value, '80000');
    assert.equal(video.currentTime, 80);
    assert.equal(video.paused, true);
  } finally { dom.window.close(); }
});

test('Netflix stops unexpected playback after a paused timeline seek', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    const bar = timeline(dom, video);
    bar.onclick = () => { video.currentTime = 80; void video.play(); };
    await adapter.execute('seek', 80);
    assert.equal(video.currentTime, 80);
    assert.equal(video.paused, true);
  } finally { dom.window.close(); }
});

test('Netflix rejects a paused one-second jump when the public timeline does nothing', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    video.currentTime = 10;
    const bar = timeline(dom, video);
    let clicks = 0;
    bar.onclick = () => { clicks++; };
    await assert.rejects(adapter.execute('seek', 11), /did not confirm/);
    assert.equal(clicks, 1);
    assert.equal(video.currentTime, 10);
    assert.equal(video.paused, true);
  } finally { dom.window.close(); }
});

test('Netflix does not mistake ordinary playing progress for a nearby seek', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    await video.play();
    const started = performance.now();
    let attempts = 0;
    Object.defineProperty(video, 'currentTime', {
      get: () => 10 + (performance.now() - started) / 1000,
      set: () => { attempts++; }
    });
    await assert.rejects(adapter.execute('seek', 11), /did not confirm/);
    assert.equal(attempts, 1);
    assert.equal(video.paused, false);
  } finally { dom.window.close(); }
});

for (const [requested, landed] of [[11, 11], [9, 9], [10.6, 11]] as const) {
  test(`Netflix confirms a paused small or quantized seek to ${requested} landing at ${landed}`, async () => {
    const { dom, video, adapter } = await fixture('netflix');
    try {
      video.currentTime = 10;
      const bar = timeline(dom, video);
      let clicks = 0;
      bar.onclick = () => { clicks++; video.currentTime = landed; };
      await adapter.execute('seek', requested);
      assert.equal(clicks, 1);
      assert.equal(video.currentTime, landed);
      assert.equal(video.paused, true);
    } finally { dom.window.close(); }
  });
}

test('Netflix accepts a genuine nearby backward seek while playing', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    await video.play();
    video.currentTime = 20;
    await adapter.execute('seek', 19);
    assert.equal(video.currentTime, 19);
    assert.equal(video.paused, false);
  } finally { dom.window.close(); }
});

test('Netflix rejects a different source on the same watch video after dispatch', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    let source = 'https://www.netflix.com/media/old';
    Object.defineProperty(video, 'currentSrc', { get: () => source });
    const bar = timeline(dom, video);
    bar.onclick = () => {
      source = 'https://www.netflix.com/media/new';
      video.currentTime = 90;
    };
    await assert.rejects(adapter.execute('seek', 90), /changed or stopped/);
  } finally { dom.window.close(); }
});

test('Netflix rejects a playing far no-op timeline even when fast playback naturally passes the target', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    await video.play();
    video.playbackRate = 2;
    const started = performance.now();
    Object.defineProperty(video, 'currentTime', {
      get: () => 10 + (performance.now() - started) * video.playbackRate / 1000,
      set: () => { throw new Error('Unsafe raw far seek'); }
    });
    const bar = timeline(dom, video);
    let clicks = 0;
    bar.onclick = () => { clicks++; };
    await assert.rejects(adapter.execute('seek', 23), /did not confirm/);
    assert.equal(clicks, 1);
    assert.equal(video.paused, false);
    assert.ok(video.currentTime > 23, 'the ordinary playhead actually passed the target');
  } finally { dom.window.close(); }
});

test('Netflix confirms a genuinely moved paused position reported in incremental media samples', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    video.currentTime = 10;
    const bar = timeline(dom, video);
    let seeking = false;
    Object.defineProperty(video, 'seeking', { get: () => seeking });
    bar.onclick = () => {
      // The playhead can be reported over more than one observation.
      seeking = true;
      video.currentTime = 10.1;
      setTimeout(() => { video.currentTime = 10.2; video.dispatchEvent(new dom.window.Event('seeking')); }, 10);
      setTimeout(() => {
        video.currentTime = 10.3;
        seeking = false;
        video.dispatchEvent(new dom.window.Event('seeked'));
      }, 30);
    };
    await adapter.execute('seek', 10.3);
    assert.equal(video.currentTime, 10.3);
    assert.equal(video.seeking, false);
    assert.equal(video.paused, true);
  } finally { dom.window.close(); }
});

test('review: failed paused seek must not leave the same player unexpectedly playing', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    video.currentTime = 10;
    const bar = timeline(dom, video);
    bar.onclick = () => { void video.play(); };
    await assert.rejects(adapter.execute('seek', 90), /did not confirm/);
    assert.equal(video.paused, true);
  } finally { dom.window.close(); }
});

test('review: coarse ordinary playback cannot acknowledge a nearby no-op setter', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    await video.play();
    const started = performance.now();
    let attempts = 0;
    Object.defineProperty(video, 'currentTime', {
      get: () => 10 + Math.floor((performance.now() - started) / 400) * 0.4,
      set: () => { attempts++; }
    });
    await assert.rejects(adapter.execute('seek', 11), /did not confirm/);
    assert.equal(attempts, 1);
  } finally { dom.window.close(); }
});

test('review: seek to exact end can naturally stop a previously playing video', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    await video.play();
    video.currentTime = 10;
    const bar = timeline(dom, video);
    Object.defineProperty(video, 'ended', { get: () => video.currentTime === video.duration });
    bar.onclick = () => { video.currentTime = video.duration; video.pause(); };
    await adapter.execute('seek', 120);
    assert.equal(video.ended, true);
  } finally { dom.window.close(); }
});

test('review: failure after source replacement does not pause the replacement', async () => {
  const { dom, video, adapter } = await fixture('netflix');
  try {
    let source = 'https://www.netflix.com/media/old';
    Object.defineProperty(video, 'currentSrc', { get: () => source });
    const bar = timeline(dom, video);
    bar.onclick = () => {
      source = 'https://www.netflix.com/media/new';
      void video.play();
    };
    await assert.rejects(adapter.execute('seek', 90), /changed or stopped/);
    assert.equal(video.paused, false);
  } finally { dom.window.close(); }
});


test('queued YouTube ensurePlaying does not toggle autoplay or a newer navigation', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  assert.ok(adapter instanceof YoutubeAdapter);
  try {
    await adapter.ensurePlaying('dQw4w9WgXcQ');
    assert.equal(video.paused, false);
    await adapter.ensurePlaying('dQw4w9WgXcQ');
    assert.equal(video.paused, false, 'already playing remains playing');
    video.pause();
    dom.window.history.pushState({}, '', '/watch?v=aaaaaaaaaaa');
    await assert.rejects(adapter.ensurePlaying('dQw4w9WgXcQ'), /not available/);
    assert.equal(video.paused, true);
  } finally { dom.window.close(); }
});

test('YouTube early ready source transition is quarantined until matching route evidence', async () => {
  const { dom, video, adapter } = await fixture('youtube');
  const owner = dom.window.document.querySelector('#movie_player')!;
  let source = 'blob:accepted-a';
  Object.defineProperty(video, 'currentSrc', { get: () => source });
  try {
    owner.setAttribute('video-id', 'dQw4w9WgXcQ');
    assert.equal(adapter.video(), video);
    source = 'blob:early-b';
    assert.equal(adapter.video(), null, 'a new ready source must not inherit the previous route identity');
    source = 'blob:early-c';
    assert.equal(adapter.video(), null, 'repeated premature replacement remains unavailable');
    source = 'blob:early-b';
    dom.window.history.pushState({}, '', '/watch?v=abcdefghijk');
    owner.removeAttribute('video-id');
    assert.equal(adapter.video(), null, 'an early source transition needs positive public evidence for the new route');
    owner.setAttribute('video-id', 'abcdefghijk');
    assert.equal(adapter.video(), video, 'the same new ready source can be acquired on the matching route');
    source = 'blob:accepted-a';
    assert.equal(adapter.video(), null, 'a subsequent source change remains conservative');
  } finally { dom.window.close(); }
});

test('Netflix skip must not acknowledge ordinary playback as a successful jump', async () => {
  const { dom, adapter, video } = await fixture('netflix');
  try {
    await adapter.execute('playPause');
    const start = Date.now();
    Object.defineProperty(video, 'currentTime', { get: () => 10 + (Date.now() - start) / 1000 });
    await assert.rejects(adapter.execute('skipIntro'), /did not confirm/);
  } finally { dom.window.close(); }
});

for (const relationship of ['aria-controls', 'aria-owns', 'aria-labelledby'] as const) {
  test('Netflix audio menu recognizes the unique portaled ' + relationship + ' relationship', async () => {
    const { dom, adapter } = await fixture('netflix');
    const doc = dom.window.document;
    try {
      const button = doc.querySelector<HTMLElement>('[data-uia="control-audio-subtitle"]')!;
      button.id = 'language-toggle'; button.removeAttribute('aria-expanded');
      const menu = doc.createElement('div');
      menu.id = 'audio-menu'; menu.setAttribute('role', 'dialog'); menu.hidden = true;
      if (relationship === 'aria-labelledby') menu.setAttribute(relationship, 'lang-heading language-toggle');
      else button.setAttribute(relationship, 'unused audio-menu');
      Object.defineProperty(menu, 'getClientRects', { value: () => [{ width: 200, height: 100 }] });
      doc.body.append(menu);
      button.addEventListener('click', () => { menu.hidden = !menu.hidden; });
      await adapter.execute('audio'); assert.equal(menu.hidden, false);
      await adapter.execute('subtitles'); assert.equal(menu.hidden, true);
    } finally { dom.window.close(); }
  });
}


for (const initiallyAmbiguous of [false, true]) {
  test('Netflix ambiguous portaled audio menus fail closed ' + (initiallyAmbiguous ? 'before click' : 'during closure'), async () => {
    const { dom, adapter } = await fixture('netflix');
    const doc = dom.window.document;
    try {
      const button = doc.querySelector<HTMLElement>('[data-uia="control-audio-subtitle"]')!;
      button.removeAttribute('aria-expanded');
      button.setAttribute('aria-controls', 'first-menu second-menu');
      const first = doc.createElement('div'), second = doc.createElement('div');
      first.id = 'first-menu'; second.id = 'second-menu'; second.hidden = !initiallyAmbiguous;
      for (const menu of [first, second]) {
        menu.setAttribute('role', 'dialog');
        Object.defineProperty(menu, 'getClientRects', { value: () => [{ width: 200, height: 100 }] });
        doc.body.append(menu);
      }
      let clicks = 0, leaves = 0;
      button.addEventListener('click', () => { clicks++; second.hidden = false; });
      button.addEventListener('mouseout', () => { leaves++; });
      await assert.rejects(adapter.execute('audio'), /ambiguous|not confirmed/);
      assert.equal(first.hidden, false, 'the original menu never closed');
      assert.equal(clicks, initiallyAmbiguous ? 0 : 1, 'ambiguity prevents any retry or initial click');
      assert.equal(leaves, 0, 'ambiguous evidence cannot trigger hover fallback');
    } finally { dom.window.close(); }
  });
}

test('Netflix playback does not blur focus when portaled menu evidence is ambiguous', async () => {
  const { dom, adapter } = await fixture('netflix');
  const doc = dom.window.document;
  try {
    const button = doc.querySelector<HTMLElement>('[data-uia="control-audio-subtitle"]')!;
    button.removeAttribute('aria-expanded');
    button.setAttribute('data-bedside-remote-focus', 'true');
    button.setAttribute('aria-controls', 'first-menu second-menu');
    for (const id of ['first-menu', 'second-menu']) {
      const menu = doc.createElement('div');
      menu.id = id; menu.setAttribute('role', 'dialog');
      Object.defineProperty(menu, 'getClientRects', { value: () => [{ width: 200, height: 100 }] });
      doc.body.append(menu);
    }
    button.focus();
    assert.equal(doc.activeElement, button);
    await adapter.execute('playPause');
    assert.equal(doc.activeElement, button, 'ambiguity is not absence of a menu');
  } finally { dom.window.close(); }
});
