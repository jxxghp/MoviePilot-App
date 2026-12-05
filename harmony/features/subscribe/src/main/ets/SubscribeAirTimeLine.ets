import { MoviePilotRepository, MpSubscribeItem, SubscribeAirSchedule, SubscribeAirSnapshot, SubscribeAirProjection } from '@moviepilot/core_rust_bridge';
import { HarmonyAppearanceStore, HarmonyThemeColors, HarmonySkeletonBlock, mpPrimaryText, mpSecondaryText, mpMutedText } from '@moviepilot/design_system';

/** 仅可见卡片懒加载排期，失败隐藏；进度变化直接从整季缓存重算目标集。 */
@Component
export struct SubscribeAirTimeLine {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop @Watch('reloadIfVisible') sub: MpSubscribeItem | null = null;
  @Prop @Watch('reloadIfVisible') refreshToken: number = 0;
  @State private snapshot: SubscribeAirSnapshot | null = null;
  @State private loading: boolean = true;
  private visible: boolean = false;
  private generation: number = 0;

  /** 音乐、无身份及已收齐剧集不显示排期或加载占位。 */
  private shouldDisplay(): boolean {
    const sub = this.sub;
    return sub !== null && !!sub.mediaSource && !!sub.mediaId &&
      (sub.type === '电影' || (sub.type === '电视剧' && SubscribeAirSchedule.targetEpisode(sub) !== null));
  }

  /** 属性更新仅重载可见条目，避免长列表一次请求全部卡片。 */
  private reloadIfVisible(): void {
    if (this.visible) { this.load(); }
  }

  /** 从会话缓存首帧直出，并忽略属性变化后晚到的旧回执。 */
  private async load(): Promise<void> {
    const sub = this.sub;
    if (!sub || !this.shouldDisplay()) { return; }
    const generation = ++this.generation;
    const repo = MoviePilotRepository.shared();
    this.snapshot = repo.cachedSubscribeAirSchedule(sub);
    this.loading = this.snapshot === null;
    const result = await repo.fetchSubscribeAirSchedule(sub);
    if (generation !== this.generation) { return; }
    this.snapshot = result;
    this.loading = false;
  }

  /** 离开卡片后不再写入本地状态，仓库缓存仍可供其它卡片复用。 */
  aboutToDisappear(): void { this.generation++; this.visible = false; }

  /** 选择电影上映日期或当前首个缺集播出日期。 */
  private projection(): SubscribeAirProjection {
    const episode = this.sub?.type === '电视剧' && this.sub ? SubscribeAirSchedule.targetEpisode(this.sub) : null;
    const date = episode === null ? this.snapshot?.releaseDate : this.snapshot?.episodeAirDates[String(episode)];
    return SubscribeAirSchedule.project(episode, date);
  }

  /** 暂停的强调阶段使用中性色，已过与待定统一使用次要文字色。 */
  private tint(): string { return this.sub?.state === 'S' ? mpMutedText(this.isDark) : this.accentHex; }

  /** 时间阶段通过原生图标辨识，避免只依靠颜色。 */
  private symbol(): Resource {
    const phase = this.projection().phase;
    if (phase === 'today') { return $r('sys.symbol.star_fill'); }
    if (phase === 'passed') { return $r('sys.symbol.checkmark_circle'); }
    if (phase === 'pending') { return $r('sys.symbol.clock'); }
    return $r('sys.symbol.calendar');
  }

  /** 分阶段底色：已过和待定透明，今天增加强调色填充。 */
  private fill(): string {
    const phase = this.projection().phase;
    return HarmonyAppearanceStore.withAlpha(this.tint(), phase === 'today' ? '33' : (phase === 'upcoming' ? '1F' : '00'));
  }

  /** 一行胶囊与倒计时；已过日期去除底色和边框，待定改用虚线。 */
  build() {
    Column() {
      if (this.shouldDisplay()) {
        if (this.loading) {
          HarmonySkeletonBlock({ blockWidth: 120, blockHeight: 24, cornerRadius: 12 })
        } else if (this.snapshot !== null) {
          Row({ space: 5 }) {
            SymbolGlyph(this.symbol()).fontSize(12)
              .fontColor([this.projection().phase === 'upcoming' || this.projection().phase === 'today' ? this.tint() : mpSecondaryText(this.isDark)])
            Text(this.projection().title).fontSize(12)
              .fontWeight(this.projection().phase === 'today' ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.projection().phase === 'today' ? this.tint() :
                (this.projection().phase === 'upcoming' ? mpPrimaryText(this.isDark) : mpSecondaryText(this.isDark)))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            if (this.projection().relativeText.length > 0) {
              Text(this.projection().relativeText).fontSize(10).maxLines(1)
                .fontWeight(this.projection().phase === 'upcoming' ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.projection().phase === 'upcoming' ? this.tint() : mpMutedText(this.isDark))
            }
          }
          .height(26).width('100%')
          .padding({ left: this.projection().phase === 'passed' ? 0 : 8, right: this.projection().phase === 'passed' ? 0 : 8 })
          .backgroundColor(this.fill()).borderRadius(13)
          .border({ width: this.projection().phase === 'passed' ? 0 : 0.7,
            color: HarmonyAppearanceStore.withAlpha(this.projection().phase === 'pending' ? mpMutedText(this.isDark) : this.tint(), '4D'),
            style: this.projection().phase === 'pending' ? BorderStyle.Dashed : BorderStyle.Solid })
          .accessibilityGroup(true).accessibilityText(this.projection().accessibilityText)
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .onVisibleAreaChange([0], (visible: boolean) => {
      this.visible = visible;
      if (visible) { this.load(); }
    })
  }
}
