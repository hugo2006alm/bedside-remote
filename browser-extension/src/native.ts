import { HOST_NAME, object, onlyKeys, parseNativeCommand } from './protocol';

export const reconnectDelay = (attempt: number): number => Math.min(30_000, 1000 * 2 ** Math.min(5, Math.max(0, attempt)));
function failureMessage(cause: unknown, fallback: string): string {
  const detail = typeof cause === 'object' && cause !== null && 'message' in cause ? cause.message : undefined;
  return typeof detail === 'string' && detail.trim()
    ? `${fallback} ${detail.replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, 300)}`
    : fallback;
}
export class NativeLink {
  private port: browser.runtime.Port | null = null;
  private generation: symbol | undefined;
  get connectionGeneration() { return this.generation; }
  private retry: ReturnType<typeof setTimeout> | undefined;
  private retryToken: symbol | undefined;
  private attempts = 0;
  private confirmed = false;
  private epoch: string | undefined;
  get guardedEpoch() { return this.epoch; }
  private stepOffer = false;
  get stepOffered() { return this.stepOffer && this.epoch !== undefined; }
  private awaiting = false;
  private handshake: ReturnType<typeof setTimeout> | undefined;
  lastError = '';
  constructor(private receive: (message: unknown) => void, private changed: () => void) {}
  get connected() { return this.port !== null && this.confirmed; }
  get connecting() { return this.port !== null && this.awaiting; }
  private clearHandshake() {
    if (this.handshake !== undefined) { clearTimeout(this.handshake); this.handshake = undefined; }
  }
  private clearRetry() {
    this.retryToken = undefined;
    if (this.retry !== undefined) { clearTimeout(this.retry); this.retry = undefined; }
  }
  private clearConnection() {
    this.port = null;
    this.generation = undefined;
    this.confirmed = false;
    this.epoch = undefined;
    this.stepOffer = false;
    this.awaiting = false;
    this.clearHandshake();
  }
  private closePort(port: browser.runtime.Port | null) {
    try { port?.disconnect(); } catch { /* Already closed or invalidated. */ }
  }
  private scheduleRetry() {
    if (this.retry !== undefined) return;
    const token = Symbol();
    this.retryToken = token;
    this.retry = setTimeout(() => {
      if (this.retryToken !== token) return; // A manual reconnect may have cancelled this callback.
      this.retry = undefined;
      this.retryToken = undefined;
      this.connect();
    }, reconnectDelay(this.attempts++));
  }
  private failedPort(port: browser.runtime.Port, reason: string, close: boolean) {
    if (this.port !== port) return;
    // Fence all old callbacks before disconnecting a potentially reentrant port.
    this.clearConnection();
    if (close) this.closePort(port);
    this.lastError = reason;
    this.scheduleRetry();
    this.changed();
  }
  reconnect() {
    const previous = this.port;
    this.clearRetry();
    this.clearConnection();
    this.closePort(previous);
    this.connect();
  }
  connect() {
    // Background alarms are a recovery mechanism, not a way around backoff.
    if (this.port || this.retry !== undefined) return;
    try {
      const port = browser.runtime.connectNative(HOST_NAME);
      this.port = port;
      this.generation = Symbol();
      this.confirmed = false;
      this.epoch = undefined;
      this.stepOffer = false;
      this.awaiting = true;
      port.onMessage.addListener(message => {
        if (this.port !== port) return;
        const ready = object(message) && onlyKeys(message, ['version', 'type']) && message.version === 1 && message.type === 'native.ready';
        const features = object(message) && onlyKeys(message, ['version', 'type', 'features']) && message.version === 1 &&
          message.type === 'native.features' && Array.isArray(message.features) && message.features.length === 1 && message.features[0] === 'guardedBrowserV1';
        const changedFeatures = features && this.epoch === undefined;
        if (changedFeatures) this.epoch = crypto.randomUUID();
        // Keep the existing singleton feature offer exact for old peers.
        const stepOffer = object(message) && onlyKeys(message, ['version', 'type']) && message.version === 1 &&
          message.type === 'native.stepOffer' && this.epoch !== undefined;
        if (stepOffer && !this.stepOffer) { this.stepOffer = true; this.changed(); }
        if (stepOffer) return;
        // A valid command also confirms older hosts that predate the optional ready notice.
        const legacyCommand = !ready && (() => { try { parseNativeCommand(message); return true; } catch { return false; } })();
        if ((ready || features || legacyCommand) && !this.confirmed) {
          this.clearHandshake(); this.confirmed = true; this.awaiting = false; this.attempts = 0; this.lastError = '';
          this.changed();
        }
        else if (changedFeatures) this.changed();
        if (this.port === port && !ready && !features) this.receive(message);
      });
      port.onDisconnect.addListener(() => {
        if (this.port !== port) return;
        this.failedPort(port, failureMessage(port.error ?? browser.runtime.lastError,
          'Windows agent disconnected or Native Messaging host is not registered.'), false);
      });
      this.handshake = setTimeout(() => {
        if (this.port !== port || this.confirmed) return;
        this.failedPort(port, 'Windows has not confirmed the connection. Start or update Bedside Remote; retrying automatically.', true);
      }, 5000);
      this.changed();
    } catch (cause) {
      const reason = failureMessage(cause, 'Cannot connect to the Windows Native Messaging host.');
      if (this.port) this.failedPort(this.port, reason, true);
      else {
        this.clearConnection();
        this.lastError = reason;
        this.scheduleRetry();
        this.changed();
      }
    }
  }
  send(message: unknown) {
    const port = this.port;
    if (!port) return;
    // Browser owns framing. Keep UTF-8 payload within the agent's stricter 64 KiB cap.
    if (new TextEncoder().encode(JSON.stringify(message)).length > 65_536) throw new Error('Native message exceeds 64 KiB.');
    try { port.postMessage(message); }
    catch (cause) { this.failedPort(port, failureMessage(cause, 'Could not send to the Windows Native Messaging host.'), true); }
  }
}
