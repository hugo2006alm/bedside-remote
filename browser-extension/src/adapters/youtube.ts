import { canonicalYoutube } from '../protocol';
import { confirmed, DomAdapter, readyVideo, visible } from './player';

export class YoutubeAdapter extends DomAdapter {
  platform = 'youtube' as const;
  constructor(doc: Document) {
    super(doc, {
      title: 'h1.ytd-watch-metadata, h1.title, .ytmusic-player-bar .title',
      player: '#movie_player, ytmusic-player, ytd-reel-video-renderer[is-active]',
      controls: { subtitles: '.ytp-subtitles-button' }
    });
  }
  override video(): HTMLVideoElement | null {
    if (this.doc.location.hostname === 'music.youtube.com') {
      return Array.from(this.doc.querySelectorAll<HTMLVideoElement>('ytmusic-player video, video.html5-main-video'))
        .find(video => video.readyState > 0 && !video.error) ?? null;
    }
    const route = this.doc.location.pathname;
    if (!(route === '/watch' || /^\/(shorts|live|embed)\//.test(route))) return null;
    const candidates = Array.from(this.doc.querySelectorAll(this.selectors.player)).filter(node =>
      visible(node as HTMLElement) && !node.closest('ytd-miniplayer[active], #inline-player') &&
      !node.matches('.ad-showing, .ad-interrupting'));
    const videos = [...new Set(candidates.flatMap(node => Array.from(node.querySelectorAll('video'))))];
    return readyVideo(videos.filter(video => !video.closest('.ad-showing, .ad-interrupting') &&
      !video.closest('ytd-reel-video-renderer:not([is-active])')));
  }
  protected override button(command: Parameters<DomAdapter['execute']>[0]): HTMLElement | null {
    const button = super.button(command);
    if (command === 'subtitles' && !['true', 'false'].includes(button?.getAttribute('aria-pressed') ?? '')) return null;
    return button;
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
  async ensurePlaying(expectedId: string): Promise<void> {
    const video = this.video();
    const matches = () => this.video() === video && this.metadata().videoId === expectedId;
    if (!video || !matches() || video.readyState === 0 || video.error) throw new Error('The requested YouTube player is not available.');
    if (video.paused) {
      try { await video.play(); }
      catch { throw new Error('Playback was blocked. Allow autoplay or press Play in the browser first.'); }
    }
    if (!matches() || video.paused || video.error) throw new Error('The requested YouTube video did not start playback.');
  }
  override async execute(command: Parameters<DomAdapter['execute']>[0], position?: number) {
    if (command === 'subtitles') {
      const button = this.video() ? this.button(command) : null;
      if (!button) throw new Error('Subtitles are unavailable for this video.');
      const before = button.getAttribute('aria-pressed');
      if (before !== 'true' && before !== 'false') throw new Error('The player did not expose a subtitle state.');
      button.click();
      if (!await confirmed(() => this.button(command)?.getAttribute('aria-pressed') === (before === 'true' ? 'false' : 'true')))
        throw new Error('The player did not confirm subtitle changes.');
      return;
    }
    await super.execute(command, position);
  }
}
