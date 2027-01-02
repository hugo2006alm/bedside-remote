export class RouteLease {
  private id: string;
  private href: string | undefined;
  private video: HTMLVideoElement | null | undefined;
  private source: string | undefined;
  constructor(private readonly fresh: () => string = () => crypto.randomUUID()) { this.id = fresh(); }
  reset() { this.id = this.fresh(); this.href = undefined; this.video = undefined; this.source = undefined; }
  observe(href: string, video: HTMLVideoElement | null): string {
    const source = video?.currentSrc;
    if (this.href !== href || this.video !== video || this.source !== source) {
      this.id = this.fresh(); this.href = href; this.video = video; this.source = source;
    }
    return this.id;
  }
}
