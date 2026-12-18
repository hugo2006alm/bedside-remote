import type { Playback } from './protocol';
const connection = document.querySelector<HTMLElement>('#connection')!;
const detail = document.querySelector<HTMLElement>('#detail')!;
const target = document.querySelector<HTMLSelectElement>('#target')!;
const player = document.querySelector<HTMLElement>('#player')!;
const reconnect = document.querySelector<HTMLButtonElement>('#reconnect')!;
interface Status { connected: boolean; connecting: boolean; error: string; activeTabId?: number; tabs: Playback[] }
async function refresh() {
  try {
    const status: Status = await browser.runtime.sendMessage({ type: 'popup.status' });
    connection.dataset.state = status.connected ? 'connected' : status.connecting ? 'connecting' : 'unavailable';
    connection.textContent = status.connected ? 'Windows agent connected' : status.connecting ? 'Connecting to Windows agent…' : 'Windows agent unavailable';
    reconnect.hidden = status.connected;
    detail.textContent = status.connected ? 'Control is available from your paired phone.'
      : status.connecting ? 'Waiting for Windows to confirm the connection.'
      : status.error || 'Start Bedside Remote on Windows, then retry.';
    const selection = String(status.activeTabId ?? '');
    const options = status.tabs.map(tab => {
      const option = document.createElement('option');
      option.value = String(tab.tabId);
      option.textContent = `${tab.platform === 'youtube' ? 'YouTube' : 'Netflix'} · ${tab.title || 'Untitled player'}`;
      return option;
    });
    if (!options.some(option => option.value === selection)) {
      options.unshift(new Option(options.length ? 'Choose a tab' : 'No compatible tabs', ''));
    }
    target.replaceChildren(...options);
    target.disabled = !status.tabs.length;
    target.value = selection;
    const state = status.tabs.find(tab => tab.tabId === status.activeTabId);
    player.textContent = state?.error ?? (state ? `${state.paused ? 'Paused' : 'Playing'} · ${Math.floor(state.position)} seconds` : 'Waiting for a player.');
  } catch (cause) {
    unavailable(cause);
  }
}
function unavailable(cause: unknown) {
  reconnect.hidden = false;
  connection.dataset.state = 'unavailable';
  connection.textContent = 'Extension background unavailable. Reopen this popup.';
  detail.textContent = cause instanceof Error ? cause.message.slice(0, 300) : 'The browser did not return a background response.';
  player.textContent = '';
  target.replaceChildren(new Option('No compatible tabs', ''));
  target.disabled = true;
}

async function act(msg: { type: 'popup.reconnect' } | { type: 'popup.select'; tabId: number }) {
  try {
    await browser.runtime.sendMessage(msg);
    await refresh();
  } catch (cause) { unavailable(cause); }
}
target.addEventListener('change', () => { if (!target.disabled && target.value) void act({ type: 'popup.select', tabId: Number(target.value) }); });
reconnect.addEventListener('click', () => { void act({ type: 'popup.reconnect' }); });
void refresh();
setInterval(() => { if (document.activeElement !== target) void refresh(); }, 1000);
