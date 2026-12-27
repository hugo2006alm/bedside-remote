export const HOST_NAME = 'com.bedside.remote';
export const COMMANDS = ['playPause', 'seek', 'skipIntro', 'skipRecap', 'nextEpisode', 'fullscreen', 'subtitles', 'audio'] as const;
export type Command = typeof COMMANDS[number];
export const STEPS = ['seekBack10', 'seekForward10'] as const;
export type StepCommand = typeof STEPS[number];
export function isStep(command: string): command is StepCommand { return (STEPS as readonly string[]).includes(command); }
export const NAVIGATION = ['navigateUp', 'navigateDown', 'navigateLeft', 'navigateRight', 'navigateEnter', 'navigateBack'] as const;
export type NavigationCommand = typeof NAVIGATION[number];
export function isNavigation(command: string): command is NavigationCommand { return (NAVIGATION as readonly string[]).includes(command); }
export interface Playback {
  platform: 'youtube' | 'netflix';
  tabId: number;
  videoId?: string;
  title: string;
  channel?: string;
  thumbnail?: string;
  paused: boolean;
  position: number;
  duration: number;
  ended: boolean;
  capabilities: Command[];
  error?: string;
}
export type PlayerState = Omit<Playback, 'tabId'>;
export interface NativeCommand {
  version: 1;
  type: 'browser.command' | 'browser.routedCommand';
  expectedRouteId?: string;
  id: string;
  tabId?: number;
  command: Command | NavigationCommand | StepCommand | 'openYoutube' | 'selectTab';
  position?: number;
  url?: string;
}
export interface Result { ok: boolean; error?: string }
export function object(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
export function onlyKeys(value: Record<string, unknown>, keys: readonly string[]): boolean {
  return Object.keys(value).every(key => keys.includes(key));
}
export function isRouteId(value: unknown): value is string {
  return typeof value === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(value) && value !== '00000000-0000-0000-0000-000000000000';
}
export function parseNativeCommand(value: unknown): NativeCommand {
  if (!object(value) || !onlyKeys(value, value.type === 'browser.routedCommand'
      ? ['version', 'type', 'id', 'tabId', 'command', 'position', 'expectedRouteId']
      : ['version', 'type', 'id', 'tabId', 'command', 'position', 'url']) ||
      value.version !== 1 || !['browser.command', 'browser.routedCommand'].includes(value.type as string) || typeof value.id !== 'string' || !value.id || value.id.length > 128 ||
      (value.tabId !== undefined && (!Number.isSafeInteger(value.tabId) || (value.tabId as number) < 0)) ||
      typeof value.command !== 'string' || ![...COMMANDS, ...NAVIGATION, ...STEPS, 'openYoutube', 'selectTab'].includes(value.command)) throw new Error('Invalid browser command.');
  if (value.type === 'browser.routedCommand' &&
      (!isRouteId(value.expectedRouteId) || value.tabId === undefined || value.command === 'selectTab' || value.command === 'openYoutube')) throw new Error('Invalid guarded route.');
  if (isStep(value.command) && value.type !== 'browser.routedCommand') throw new Error('Relative seek requires a guarded route.');
  if (value.command === 'selectTab' && value.tabId === undefined) throw new Error('Tab selection requires a tab ID.');
  if (isNavigation(value.command) && value.tabId === undefined) throw new Error('Navigation requires an explicit tab ID.');
  if (value.command === 'seek') {
    if (typeof value.position !== 'number' || !Number.isFinite(value.position) || value.position < 0 || value.url !== undefined) throw new Error('Invalid seek position.');
  } else if (value.position !== undefined) throw new Error('Unexpected position.');
  if (value.command === 'openYoutube') {
    if (typeof value.url !== 'string' || canonicalYoutube(value.url) !== value.url) throw new Error('Expected canonical YouTube video URL.');
  } else if (value.url !== undefined) throw new Error('Unexpected URL.');
  return value as unknown as NativeCommand;
}
export function canonicalYoutube(input: string): string {
  if (input.length > 4096 || /[\u0000-\u0020\u007f\\]/.test(input)) throw new Error('Invalid YouTube URL.');
  const url = new URL(input);
  const hosts = ['youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com', 'youtu.be'];
  if (url.protocol !== 'https:' || !hosts.includes(url.hostname) || url.username || url.password || url.port) throw new Error('Invalid YouTube host.');
  let id: string | null = null;
  if (url.hostname === 'youtu.be') id = /^\/([A-Za-z0-9_-]{11})\/?$/.exec(url.pathname)?.[1] ?? null;
  else if (url.pathname === '/watch' && url.searchParams.getAll('v').length === 1) id = url.searchParams.get('v');
  else id = /^\/(?:shorts|live|embed)\/([A-Za-z0-9_-]{11})\/?$/.exec(url.pathname)?.[1] ?? null;
  if (!id || !/^[A-Za-z0-9_-]{11}$/.test(id)) throw new Error('Expected YouTube video ID.');
  return `https://www.youtube.com/watch?v=${id}`;
}
export function platformForUrl(input: string): Playback['platform'] | undefined {
  try {
    const url = new URL(input);
    if (url.protocol !== 'https:' || url.username || url.password || url.port) return undefined;
    if (['youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com'].includes(url.hostname)) return 'youtube';
    if (['netflix.com', 'www.netflix.com'].includes(url.hostname)) return 'netflix';
  } catch { /* An invalid URL is not a compatible tab. */ }
  return undefined;
}
export function isPlayerState(value: unknown): value is PlayerState {
  if (!object(value) || !onlyKeys(value, ['platform', 'videoId', 'title', 'channel', 'thumbnail', 'paused', 'position', 'duration', 'ended', 'capabilities', 'error'])) return false;
  return ['youtube', 'netflix'].includes(value.platform as string) && typeof value.title === 'string' && value.title.length <= 512 &&
    ['channel', 'thumbnail', 'error'].every(key => value[key] === undefined || (typeof value[key] === 'string' && (value[key] as string).length <= 1024)) &&
    (value.videoId === undefined || (typeof value.videoId === 'string' && /^[A-Za-z0-9_-]{11}$/.test(value.videoId))) &&
    typeof value.paused === 'boolean' && typeof value.ended === 'boolean' &&
    typeof value.position === 'number' && Number.isFinite(value.position) && value.position >= 0 &&
    typeof value.duration === 'number' && Number.isFinite(value.duration) && value.duration >= 0 &&
    Array.isArray(value.capabilities) && value.capabilities.every(item => COMMANDS.includes(item)) && value.capabilities.length <= COMMANDS.length;
}
