import assert from 'node:assert/strict';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';
import { build } from 'esbuild';
import { webcrypto } from 'node:crypto';
import { fileURLToPath } from 'node:url';

async function fixture() {
  let now = 0, nextTimer = 0, activePorts = 0, peakPorts = 0, failConnections = 0;
  const timers = new Map<number, { at: number; cb: () => void }>();
  const received: unknown[] = [];
  class Bus {
    handlers: ((message?: unknown) => void)[] = [];
    addListener = (fn: (value?: unknown) => void) => this.handlers.push(fn);
    emit(value?: unknown) { this.handlers.forEach(fn => fn(value)); }
  }
  class Port {
    onMessage = new Bus(); onDisconnect = new Bus();
    closed = false; failSend = false; disconnects = 0;
    messages: unknown[] = [];
    disconnect() {
      if (this.closed) return;
      this.closed = true; activePorts--; this.disconnects++;
      // A caller-initiated disconnect need not notify its own listener.
    }
    remoteDisconnect() { this.disconnect(); this.onDisconnect.emit(); }
    postMessage(value: unknown) {
      if (this.failSend) throw new Error('Synthetic native send failure');
      this.messages.push(value);
    }
  }
  const ports: Port[] = [];
  const browser = { runtime: { connectNative: () => {
    if (failConnections > 0) { failConnections--; throw new Error('Synthetic native connect failure'); }
    const port = new Port(); ports.push(port); activePorts++; peakPorts = Math.max(peakPorts, activePorts); return port;
  } } };
  const globals = {
    browser, crypto: webcrypto, TextEncoder, console,
    setTimeout(cb: () => void, delay: number) { const id = ++nextTimer; timers.set(id, { at: now + delay, cb }); return id; },
    clearTimeout(id: number) { timers.delete(id); }
  };
  const bundle = await build({ stdin: { contents: "import { NativeLink } from './native'; globalThis.NativeLink=NativeLink;",
    resolveDir: fileURLToPath(new URL('../src/', import.meta.url)), loader: 'ts' }, bundle: true, write: false, format: 'iife', target: 'es2022' });
  runInNewContext(bundle.outputFiles[0]!.text, globals);
  const NativeLink = (globals as unknown as {NativeLink: new (receive: (value: unknown) => void, changed: () => void) => {
    connect(): void; reconnect(): void; send(value: unknown): void; connected: boolean; connecting: boolean; lastError: string;
    guardedEpoch?: string; stepOffered: boolean;
  }}).NativeLink;
  const link = new NativeLink(value => received.push(value), () => {});
  function advance(ms: number) {
    const end = now + ms;
    while (true) {
      const first = [...timers.entries()].sort((a,b) => a[1].at-b[1].at)[0];
      if (!first || first[1].at > end) break;
      timers.delete(first[0]); now = first[1].at; first[1].cb();
    }
    now = end;
  }
  return { link, advance, ports, timers, received, active: () => activePorts, peak: () => peakPorts,
    failNext: (count: number) => { failConnections = count; },
    alarm: () => { if (!link.connected) link.connect(); }, next: () => [...timers.values()].sort((a,b) => a.at-b.at)[0] };
}

const ready = { version: 1, type: 'native.ready' };
const features = { version: 1, type: 'native.features', features: ['guardedBrowserV1'] };
const step = { version: 1, type: 'native.stepOffer' };
const legacy = { version: 1, type: 'browser.command', id: 'legacy', command: 'selectTab', tabId: 1 };

test('silent open native port retires automatically with bounded backoff and no parallel ports', async () => {
  const f = await fixture();
  f.link.connect(); assert.equal(f.ports.length, 1); assert.equal(f.link.connecting, true);
  const delays = [1000, 2000, 4000, 8000, 16000, 30000, 30000];
  for (const delay of delays) {
    const old = f.ports.at(-1)!;
    f.advance(5000);
    assert.equal(old.closed, true, 'handshake timeout must explicitly retire silent port');
    assert.equal(f.active(), 0); assert.equal(f.link.connected, false); assert.equal(f.link.connecting, false);
    assert.match(f.link.lastError, /not confirmed/i);
    assert.equal(f.timers.size, 1, 'exactly one retry');
    const before: number = f.ports.length;
    old.onMessage.emit(ready); old.onMessage.emit(features); old.onMessage.emit(step); old.onMessage.emit(legacy); old.onDisconnect.emit();
    assert.equal(f.link.connected, false); assert.equal(f.link.guardedEpoch, undefined); assert.equal(f.link.stepOffered, false);
    f.alarm(); f.alarm(); f.advance(delay - 1); f.alarm();
    assert.equal(f.ports.length, before, 'alarms do not bypass the scheduled retry');
    f.advance(1);
    assert.equal(f.ports.length, before + 1); assert.equal(f.active(), 1);
    assert.equal(f.link.connecting, true);
  }
  assert.equal(f.peak(), 1); assert.deepEqual(f.received, []);
  // Old hosts can confirm through their existing command; normal retry starts at 1s after confirmation.
  f.ports.at(-1)!.onMessage.emit(legacy);
  assert.equal(f.link.connected, true); assert.equal(f.received.length, 1); assert.equal(f.timers.size, 0);
  f.ports.at(-1)!.remoteDisconnect(); f.advance(999); assert.equal(f.active(), 0); f.advance(1); assert.equal(f.active(), 1);
  f.ports.at(-1)!.onMessage.emit(features); f.ports.at(-1)!.onMessage.emit(step);
  assert.equal(f.link.connected, true); assert.equal(f.link.stepOffered, true); assert.equal(typeof f.link.guardedEpoch, 'string');
});

test('manual reconnect cancels pending automatic retry and late timer/old port events', async () => {
  const f = await fixture(); f.link.connect();
  const old = f.ports[0]!; f.advance(5000);
  const staleTimer = f.next(); assert.ok(staleTimer);
  f.link.reconnect();
  assert.equal(f.ports.length, 2); assert.equal(f.active(), 1);
  staleTimer.cb(); old.onDisconnect.emit(); old.onMessage.emit(features);
  assert.equal(f.ports.length, 2); assert.equal(f.timers.size, 1); assert.equal(f.link.connected, false);
  f.ports[1]!.onMessage.emit(ready); assert.equal(f.link.connected, true); assert.equal(f.timers.size, 0);
  assert.equal(f.peak(), 1);
});

test('synchronous send failure retires current port even without local disconnect callback', async () => {
  const f = await fixture(); f.link.connect(); const old = f.ports[0]!;
  old.onMessage.emit(ready); old.onMessage.emit(features); old.onMessage.emit(step);
  assert.equal(f.link.connected, true); const oldEpoch=f.link.guardedEpoch;
  old.failSend = true; f.link.send({ version: 1, type: 'browser.routedState', tabs: [] });
  assert.equal(old.closed, true);
  assert.equal(f.link.connected, false, 'local close must not leave a confirmed dead port');
  assert.equal(f.link.guardedEpoch, undefined); assert.equal(f.link.stepOffered, false); assert.equal(f.timers.size, 1);
  old.onDisconnect.emit(); assert.equal(f.timers.size, 1);
  f.advance(1000);
  assert.equal(f.ports.length, 2); assert.deepEqual(f.ports[1]!.messages, []);
  old.onMessage.emit(step); assert.equal(f.link.stepOffered, false);
  f.ports[1]!.onMessage.emit(features); assert.notEqual(f.link.guardedEpoch, oldEpoch);
  assert.equal(f.peak(), 1);
});

test('native connect failures share the bounded retry lane and valid confirmations reset it', async () => {
  const f = await fixture(); f.failNext(2); f.link.connect();
  assert.equal(f.ports.length, 0); assert.match(f.link.lastError, /Synthetic native connect failure/);
  f.alarm(); f.advance(999); assert.equal(f.ports.length, 0); assert.equal(f.timers.size, 1);
  f.advance(1); f.alarm(); f.advance(1999); assert.equal(f.ports.length, 0);
  f.advance(1); assert.equal(f.ports.length, 1); assert.equal(f.link.connecting, true);
  f.ports[0]!.onMessage.emit(ready); assert.equal(f.timers.size, 0); assert.equal(f.link.lastError, '');
  f.ports[0]!.remoteDisconnect(); f.advance(1000); assert.equal(f.ports.length, 2);
  assert.equal(f.active(), 1); assert.equal(f.peak(), 1);
});
