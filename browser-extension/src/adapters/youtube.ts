import { canonicalYoutube, type Command } from '../protocol';
import { confirmed, DomAdapter, visible } from './player';

const excluded = 'ytd-miniplayer[active], #inline-player, .ad-showing, .ad-interrupting';

export class YoutubeAdapter extends DomAdapter {
  platform = 'youtube' as const;
  // Private to this document; never publish media URLs or use playback state to rank targets.
  private readonly observedVideoIds = new WeakMap<HTMLVideoElement, { id?: string; source: string; sourceTransitionPending?: true }>();
  constructor(doc: Document) {
    super(doc, {
      title: 'h1.ytd-watch-metadata, h1.title, .ytmusic-player-bar .title',
      player: '#movie_player, ytmusic-player, ytd-reel-video-renderer[is-active]',
      controls: { subtitles: '.ytp-subtitles-button' }
    });
  }
  override video(): HTMLVideoElement | null {
    if (this.doc.location.hostname === 'music.youtube.com') {
      // Audio-only Music playback need not be visible, but two ready nodes are ambiguous.
      const available = Array.from(this.doc.querySelectorAll<HTMLVideoElement>('ytmusic-player video, video.html5-main-video'))
        .filter(video => video.readyState > 0 && !video.error && !video.closest(excluded));
      return available.length === 1 ? available[0]! : null;
    }
    // Reject malformed or ambiguous watch/video IDs rather than assuming a retained player is the target.
    let videoId: string | null;
    try { videoId = new URL(canonicalYoutube(this.doc.location.href)).searchParams.get('v'); } catch { return null; }
    if (!videoId) return null;
    const shorts = this.doc.location.pathname.startsWith('/shorts/');
    const ownerSelector = shorts ? 'ytd-reel-video-renderer[is-active]' : '#movie_player';
    const owners = Array.from(this.doc.querySelectorAll<HTMLElement>(ownerSelector)).filter(node =>
      visible(node) && !node.closest(excluded) && (shorts || !node.closest('ytd-reel-video-renderer')));
    if (owners.length !== 1) return null;
    const owner = owners[0]!;
    // Never rank simultaneous visible media by play state or readiness. A loading
    // replacement can coexist with the retained playing element during SPA navigation.
    const videos = Array.from(owner.querySelectorAll('video')).filter(video =>
      visible(video) && !video.closest(excluded) &&
      (shorts ? video.closest('ytd-reel-video-renderer') === owner :
        video.closest('#movie_player') === owner && !video.closest('ytd-reel-video-renderer')));
    const video = videos.length === 1 ? videos[0] : undefined;
    if (!video || !this.matchesVideoId(video, owner, videoId)) return null;
    return video.readyState > 0 && !video.error ? video : null;
  }
  private matchesVideoId(video: HTMLVideoElement, owner: HTMLElement, id: string): boolean {
    // Public owner markers may be absent, or temporarily disagree during SPA navigation.
    // If any explicit declaration exists, it must agree with the canonical route.
    const hints = [video.getAttribute('video-id'), owner.getAttribute('video-id'),
      owner.closest('ytd-watch-flexy[video-id]')?.getAttribute('video-id'),
      owner.closest('ytd-reel-video-renderer[video-id]')?.getAttribute('video-id')];
    const prior = this.observedVideoIds.get(video);
    const source = video.currentSrc;
    const matchingHints = hints.every(hint => hint == null || hint === id);
    const ready = video.readyState > 0 && !video.error;
    if (!matchingHints || !ready) {
      // Remember the first route observation, even if the element is loading or
      // explicitly belongs to another route. A provisional source is NOT a ready
      // media observation: never overwrite the prior source or identity with it.
      if (!prior) this.observedVideoIds.set(video, { ...(matchingHints ? { id } : {}), source: ready ? source : '' });
      return false;
    }
    // A changed URL or video-id marker alone is not evidence that the old DOM/media
    // was replaced. Rebind only while a different source is usable, and keep the
    // last ready observation across loading, errors, ambiguity and non-player routes.
    if (prior && prior.id === id && prior.source && source && prior.source !== source) {
      // A replacement may become ready before the URL changes. Quarantine it
      // rather than overwrite the accepted source with the old route identity.
      this.observedVideoIds.set(video, { ...prior, sourceTransitionPending: true });
      return false;
    }
    if (prior && prior.id !== id && (!(prior.source && source && prior.source !== source) ||
        prior.sourceTransitionPending && !hints.some(hint => hint === id))) return false;
    this.observedVideoIds.set(video, {
      id, source: source || prior?.source || '',
      ...(prior?.id === id && prior.sourceTransitionPending ? { sourceTransitionPending: true } : {})
    });
    return true;
  }
  protected override button(command: Command): HTMLElement | null {
    const selector = this.selectors.controls[command];
    const owner = this.video()?.closest(this.selectors.player);
    if (!selector || !owner) return null;
    const buttons = Array.from(owner.querySelectorAll<HTMLElement>(selector)).filter(button =>
      visible(button) && !button.closest(excluded) && button.closest(this.selectors.player) === owner);
    if (buttons.length !== 1) return null;
    const button = buttons[0]!;
    const pressed = button.getAttribute('aria-pressed');
    return pressed === 'true' || pressed === 'false' ? button : null;
  }
  private ownsFullscreen(): boolean {
    const video = this.video();
    const fullscreen = this.doc.fullscreenElement;
    return !!video && !!fullscreen && fullscreen !== this.doc.body && fullscreen !== this.doc.documentElement &&
      fullscreen.contains(video);
  }
  override state(ended: boolean, error?: string) {
    const state = super.state(ended, error);
    if (!this.ownsFullscreen()) state.capabilities = state.capabilities.filter(cap => cap !== 'fullscreen');
    return state;
  }
  metadata() {
    let videoId: string | undefined;
    try { videoId = new URL(canonicalYoutube(this.doc.location.href)).searchParams.get('v') ?? undefined; } catch { /* Home and search pages have no video ID. */ }
    const title = (this.doc.querySelector(this.selectors.title)?.textContent?.trim() || this.doc.title.replace(/ - YouTube$/, '')).slice(0, 512);
    const channelNode = this.doc.querySelector('#owner #channel-name, ytd-channel-name, .ytmusic-player-bar .byline');
    // YouTube's channel container can include hidden duplicate labels.
    const channel = (channelNode?.querySelector('a')?.textContent ?? channelNode?.textContent)?.replace(/\s+/g, ' ').trim().slice(0, 512);
    // Canonical public thumbnail; never forward arbitrary image URLs or page tokens.
    return { title, ...(videoId ? { videoId, thumbnail: `https://i.ytimg.com/vi/${videoId}/hqdefault.jpg` } : {}), ...(channel ? { channel } : {}) };
  }
  async ensurePlaying(expectedId: string, guard: () => void = () => {}): Promise<void> {
    guard();
    const video = this.video();
    const source = video?.currentSrc;
    const url = this.doc.location.href;
    const matches = () => this.doc.location.href === url && this.video() === video &&
      video?.currentSrc === source && this.metadata().videoId === expectedId;
    if (!video || !matches() || video.readyState === 0 || video.error)
      throw new Error('The requested YouTube player is not available.');
    if (video.paused) {
      guard();
      try { await video.play(); }
      catch { throw new Error('Playback was blocked. Allow autoplay or press Play in the browser first.'); }
    }
    guard();
    if (!matches() || video.paused || video.error)
      throw new Error('The requested YouTube video did not start playback.');
  }
  override async execute(command: Parameters<DomAdapter['execute']>[0], position?: number, guard: () => void = () => {}) {
    guard();
    if (command === 'fullscreen' && this.doc.fullscreenElement && !this.ownsFullscreen())
      throw new Error('Fullscreen is unavailable for the selected player.');
    if (command === 'subtitles') {
      const button = this.video() ? this.button(command) : null;
      if (!button) throw new Error('Subtitles are unavailable for this video.');
      const before = button.getAttribute('aria-pressed');
      if (before !== 'true' && before !== 'false') throw new Error('The player did not expose a subtitle state.');
      guard(); button.click();
      if (!await confirmed(() => { guard(); return this.button(command)?.getAttribute('aria-pressed') === (before === 'true' ? 'false' : 'true'); }))
        throw new Error('The player did not confirm subtitle changes.');
      return;
    }
    await super.execute(command, position, guard);
  }
}
