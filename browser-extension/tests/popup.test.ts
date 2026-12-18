import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { JSDOM } from 'jsdom';
import { build } from 'esbuild';

test('popup displays current player, drops stale target on failure and reconnects via its real button', async () => {
  const dom = new JSDOM(await readFile('static/popup.html', 'utf8'), { runScripts: 'outside-only' });
  let available = true;
  let polling = () => {};
  const actions: string[] = [];
  Object.assign(dom.window, {
    browser: { runtime: { sendMessage: async (message: { type: string }) => {
      actions.push(message.type);
      if (message.type === 'popup.reconnect') available = true;
      if (!available) throw new dom.window.Error('Disconnected');
      return { connected: true, activeTabId: 7, tabs: [{ tabId: 7, platform: 'youtube', position: 2, paused: true, title: 'Evening' }] };
    } } },
    setInterval: (fn: () => void) => { polling = fn; }
  });
  const result = await build({ entryPoints: ['src/popup.ts'], bundle: true, write: false, format: 'iife' });
  dom.window.eval(result.outputFiles[0]!.text);
  const settle = () => new Promise(resolve => setImmediate(resolve));
  await settle();
  const doc = dom.window.document;
  const target = doc.querySelector<HTMLSelectElement>('#target')!;
  assert.equal(target.value, '7');
  assert.equal(doc.querySelector<HTMLButtonElement>('#reconnect')!.hidden, true);
  assert.match(doc.querySelector('#player')!.textContent!, /Paused/);
  available = false; polling(); await settle();
  assert.equal(target.disabled, true);
  assert.equal(doc.querySelector<HTMLButtonElement>('#reconnect')!.hidden, false);
  assert.equal(doc.querySelector('#player')!.textContent, '');
  assert.equal(doc.querySelector<HTMLElement>('#connection')!.dataset.state, 'unavailable');
  doc.querySelector<HTMLButtonElement>('#reconnect')!.click(); await settle();
  assert.equal(target.disabled, false);
  assert.equal(target.value, '7');
  assert.ok(actions.includes('popup.reconnect'));
  dom.window.close();
});
