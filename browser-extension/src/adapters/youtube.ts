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
    return readyVideo([...new Set(candidates.flatMap(node => Array.from(node.querySelectorAll('video'))))]);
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
  override async execute(command: Parameters<DomAdapter['execute']>[0], position?: number, guard: () => void = () => {}) {
    guard();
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
