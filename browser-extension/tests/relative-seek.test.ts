import assert from 'node:assert/strict';
import { test } from 'node:test';
import { JSDOM } from 'jsdom';
import { NetflixAdapter } from '../src/adapters/netflix';
import { parseNativeCommand } from '../src/protocol';

function fixture(paused: boolean, hidden = false, current = 103.5, duration = 240, width = 240) {
  const dom = new JSDOM('<div data-uia="watch-video"><video></video><div data-uia="timeline-bar"></div></div>', {
    url: 'https://www.netflix.com/watch/1'
  });
  const doc = dom.window.document;
  const video = doc.querySelector('video')!;
  const bar = doc.querySelector<HTMLElement>('[data-uia="timeline-bar"]')!;
  bar.hidden = hidden;
  let time = current, stopped = paused;
  const direct: number[] = [], clicks: number[] = [];
  Object.defineProperties(video, {
    duration: { value: duration }, readyState: { value: 4 }, paused: { get: () => stopped },
    currentTime: { get: () => time, set: value => { direct.push(value); time = value; } },
    seekable: { value: { length: 1, start: () => 0, end: () => duration } },
    pause: { value: () => { stopped = true; } },
    getClientRects: { value: () => [{ width, height: 20 }] },
    getBoundingClientRect: { value: () => ({ left: 0, top: 0, width, height: 20 }) }
  });
  Object.defineProperties(bar, {
    getClientRects: { value: () => [{ width, height: 10 }] },
    getBoundingClientRect: { value: () => ({ left: 0, top: 10, width, height: 10 }) }
  });
  bar.onclick = e => { clicks.push(e.clientX); time = e.clientX * duration / width; };
  return { dom, video, bar, direct, clicks, adapter: new NetflixAdapter(doc), setTime(v: number) { time = v; } };
}

const route = '11111111-2222-4333-8444-555555555555';
const routed = { version: 1, type: 'browser.routedCommand', id: 'step-fixture', tabId: 1, expectedRouteId: route };
test('two fixed steps are guarded-only and never numeric or arbitrary', () => {
  for (const command of ['seekBack10', 'seekForward10']) {
    assert.equal(parseNativeCommand({ ...routed, command }).command, command);
    assert.throws(() => parseNativeCommand({ ...routed, command, position: 10 }));
    assert.throws(() => parseNativeCommand({ ...routed, command, delta: 10 }));
    const { expectedRouteId: _, ...plain } = routed;
    assert.throws(() => parseNativeCommand({ ...plain, command, type: 'browser.command' }));
  }
  assert.equal(parseNativeCommand({ ...routed, command: 'seek', position: 90 }).position, 90);
});

for (const [command, expected] of [['seekBack10', 93.5], ['seekForward10', 113.5]] as const) {
  test('playing ' + command + ' starts from live 103.5, not a stale absolute 100 s snapshot', async () => {
    const f = fixture(false, true);
    try {
      await f.adapter.step(command, () => {});
      assert.deepEqual(f.direct, [expected]); assert.equal(f.video.currentTime, expected);
      assert.equal(f.video.paused, false); assert.deepEqual(f.clicks, []);
    } finally { f.dom.window.close(); }
  });
}

test('paused step waits for visible public timeline, then uses live time after reveal exactly once', async () => {
  const f = fixture(true, true, 100);
  try {
    f.video.addEventListener('mousemove', () => {
      setTimeout(() => { f.setTime(110); f.bar.hidden = false; }, 25);
    }, { once: true });
    await f.adapter.step('seekBack10', () => {});
    assert.deepEqual(f.clicks, [100]); assert.deepEqual(f.direct, []);
    assert.equal(f.video.currentTime, 100); assert.equal(f.video.paused, true);
  } finally { f.dom.window.close(); }
});

test('hidden paused timeline without reveal fails without any raw seek or retry', async () => {
  const f = fixture(true, true, 100);
  let hover = 0;
  try {
    f.video.addEventListener('mousemove', () => { hover++; });
    await assert.rejects(f.adapter.step('seekForward10', () => {}), /timeline is unavailable/);
    assert.deepEqual(f.clicks, []); assert.deepEqual(f.direct, []); assert.equal(hover, 1);
  } finally { f.dom.window.close(); }
});

test('watch route changes during paused reveal: no click or raw mutation', async () => {
  const f = fixture(true, true, 100);
  try {
    f.video.addEventListener('mousemove', () => {
      setTimeout(() => { f.dom.window.history.pushState({}, '', '/watch/2'); f.bar.hidden = false; }, 25);
    });
    await assert.rejects(f.adapter.step('seekBack10', () => {}), /changed|unavailable/);
    assert.deepEqual(f.clicks, []); assert.deepEqual(f.direct, []);
  } finally { f.dom.window.close(); }
});

test('playing step clamps at finite endpoints while absolute target remains absolute', async () => {
  const f = fixture(false, true, 4);
  try {
    await f.adapter.step('seekBack10', () => {});
    assert.deepEqual(f.direct, [0]);
    f.setTime(236);
    await f.adapter.step('seekForward10', () => {});
    assert.deepEqual(f.direct, [0, 240]);
    f.setTime(103.5);
    await f.adapter.execute('seek', 110);
    assert.deepEqual(f.direct, [0, 240, 110]);
  } finally { f.dom.window.close(); }
});

test('ambiguous visible Netflix media never receives relative operations', async () => {
  const f = fixture(false, true, 100);
  try {
    const extra = f.dom.window.document.createElement('video');
    Object.defineProperty(extra, 'getClientRects', { value: () => [{ width: 10, height: 10 }] });
    f.video.parentElement!.append(extra);
    assert.equal(f.adapter.stepAvailable(), false);
    await assert.rejects(f.adapter.step('seekForward10', () => {}), /unavailable/);
    assert.deepEqual(f.direct, []); assert.deepEqual(f.clicks, []);
  } finally { f.dom.window.close(); }
});

test('paused relative step rejects known coarse floor-quantized timeline without dispatch', async () => {
  const f = fixture(true, false, 5405, 7200, 640);
  try {
    const OriginalMouseEvent = f.dom.window.MouseEvent;
    f.dom.window.MouseEvent = class extends OriginalMouseEvent {
      constructor(type: string, init?: MouseEventInit) {
        super(type, { ...init, clientX: Math.floor(init?.clientX ?? 0) });
      }
    };
    await assert.rejects(f.adapter.step('seekForward10', () => {}));
    assert.deepEqual(f.clicks, [], 'an unrepresentable relative target must not click');
    assert.deepEqual(f.direct, []); assert.equal(f.video.currentTime, 5405);
  } finally { f.dom.window.close(); }
});

test('paused relative step rejects a coarse accessible range before changing its value or firing events', async () => {
  const f = fixture(true, false, 5405, 7200, 640);
  try {
    const input = f.dom.window.document.createElement('input');
    input.type = 'range'; input.min = '0'; input.max = '640'; input.step = '1';
    input.value = '480'; input.setAttribute('data-uia', 'timeline');
    Object.defineProperties(input, {
      getClientRects: { value: () => [{ width: 640, height: 10 }] },
      getBoundingClientRect: { value: () => ({ left: 0, top: 10, width: 640, height: 10 }) }
    });
    let changes = 0;
    input.addEventListener('input', () => { changes++; f.setTime(Math.round(input.valueAsNumber) * 7200 / 640); });
    f.bar.replaceWith(input);
    await assert.rejects(f.adapter.step('seekForward10', () => {}));
    assert.equal(changes, 0, 'unrepresentable input must not emit a change');
    assert.equal(input.value, '480'); assert.equal(f.video.currentTime, 5405); assert.deepEqual(f.direct, []);
  } finally { f.dom.window.close(); }
});

test('representable paused pointer endpoints and accessible range remain usable', async () => {
  const f = fixture(true, false, 4);
  try {
    await f.adapter.step('seekBack10', () => {});
    assert.equal(f.clicks.length, 1);
    assert.ok(f.video.currentTime <= 2);
    f.setTime(236);
    await f.adapter.step('seekForward10', () => {});
    assert.equal(f.clicks.length, 2);
    assert.ok(f.video.currentTime >= 238);
    f.setTime(100);
    const input = f.dom.window.document.createElement('input');
    input.type = 'range'; input.min = '0'; input.max = '240'; input.step = '1';
    input.value = '100'; input.setAttribute('data-uia', 'timeline');
    Object.defineProperties(input, {
      getClientRects: { value: () => [{ width: 240, height: 10 }] },
      getBoundingClientRect: { value: () => ({ left: 0, top: 10, width: 240, height: 10 }) }
    });
    let changes = 0;
    input.addEventListener('input', () => { changes++; f.setTime(input.valueAsNumber); });
    f.bar.replaceWith(input);
    await f.adapter.step('seekForward10', () => {});
    assert.equal(changes, 1); assert.equal(f.video.currentTime, 110); assert.deepEqual(f.direct, []);
  } finally { f.dom.window.close(); }
});
