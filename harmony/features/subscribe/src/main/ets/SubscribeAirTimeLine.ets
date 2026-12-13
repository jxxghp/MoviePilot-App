import { MoviePilotRepository, MpSubscribeItem, SubscribeAirSchedule, SubscribeAirSnapshot, SubscribeAirProjection } from '@moviepilot/core_rust_bridge';
import { HarmonyAppearanceStore, HarmonySkeletonBlock, mpPrimaryText, mpSecondaryText, mpMutedText } from '@moviepilot/design_system';
import { SubscribeCardBackdropSpec } from './SubscribePosterTone';

/** 仅可见卡片懒加载排期，失败隐藏并在手动下拉刷新时允许重试；进度变化直接从整季缓存重算目标集。 */
@Component
export struct SubscribeAirTimeLine {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop @Watch('onSubChanged') sub: MpSubscribeItem | null = null;
  @Prop @Watch('onRefreshTokenChanged') refreshToken: number = 0;
  /** 是否绘制在影院暗卡剧照之上；开启后使用深色高遮蔽胶囊与固定浅色字。 */
  @Prop onDarkMedia: boolean = false;
  @State private snapshot: SubscribeAirSnapshot | null = null;
  @State private loading: boolean = true;
  private visible: boolean = false;
  /** 首次请求失败后组件高度塌缩为 0 会触发可见性变 false，记录该状态确保下拉刷新能重试。 */
  private failedWhileVisible: boolean = false;
  private generation: number = 0;

  /** 音乐、无身份、无季号剧集及已收齐剧集不显示排期或加载占位。 */
  private shouldDisplay(): boolean {
    const sub = this.sub;
    if (sub === null || !sub.mediaSource || !sub.mediaId) { return false; }
    if (sub.type === '电影') { return true; }
    return sub.type === '电视剧' && sub.hasSeason !== false && sub.season >= 0 &&
      SubscribeAirSchedule.targetEpisode(sub) !== null;
  }

  /** 订阅属性变化时仅重载可见条目，避免长列表一次请求全部卡片。 */
  private onSubChanged(): void {
    if (this.visible) { this.load(); }
  }

  /** 手动下拉刷新时重载可见条目以及此前因失败塌缩隐藏的当前屏条目。 */
  private onRefreshTokenChanged(): void {
    if (this.visible || this.failedWhileVisible) {
      this.failedWhileVisible = false;
      this.load();
    }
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
    this.failedWhileVisible = result === null && this.visible;
  }

  /** 离开卡片后不再写入本地状态，仓库缓存仍可供其它卡片复用。 */
  aboutToDisappear(): void {
    this.generation++;
    this.visible = false;
    this.failedWhileVisible = false;
  }

  /** 选择电影上映日期或当前首个缺集播出日期。 */
  private projection(): SubscribeAirProjection {
    const episode = this.sub?.type === '电视剧' && this.sub ? SubscribeAirSchedule.targetEpisode(this.sub) : null;
    const date = episode === null ? this.snapshot?.releaseDate : this.snapshot?.episodeAirDates[String(episode)];
    return SubscribeAirSchedule.project(episode, date);
  }

  /** 暂停的强调阶段使用中性色，已过与待定统一使用次要文字色；画上模式自动提亮强调色。 */
  private tint(): string {
    if (this.onDarkMedia) {
      return this.sub?.state === 'S' ? '#ADF8FAFC' : SubscribeCardBackdropSpec.luminousAccentHex(this.accentHex);
    }
    return this.sub?.state === 'S' ? mpMutedText(this.isDark) : this.accentHex;
  }

  /** 时间阶段通过原生图标辨识；已过使用时钟而非勾选，避免与「已入库」混淆。 */
  private symbolFor(phase: string): Resource {
    if (phase === 'today') { return $r('sys.symbol.star_fill'); }
    if (phase === 'passed') { return $r('sys.symbol.clock'); }
    return $r('sys.symbol.calendar');
  }

  /** 分阶段底色：画上模式使用深色高遮蔽托底防止亮部剧照吞字。 */
  private fillFor(phase: string, tint: string): string {
    if (this.onDarkMedia) {
      if (phase === 'today') { return '#B80E1B2A'; }
      if (phase === 'upcoming') { return '#940A0F18'; }
      if (phase === 'passed') { return '#7A0A0F18'; }
      return '#5C0A0F18';
    }
    if (phase === 'today') { return HarmonyAppearanceStore.withAlpha(tint, this.isDark ? '3D' : '2E'); }
    if (phase === 'upcoming') { return HarmonyAppearanceStore.withAlpha(tint, this.isDark ? '24' : '1A'); }
    if (phase === 'passed') { return this.isDark ? '#0EFFFFFF' : '#0A000000'; }
    return '#00000000';
  }

  /** 分阶段描边色：今天强化边界，待定采用虚线中性描边。 */
  private borderColorFor(phase: string, tint: string): string {
    if (this.onDarkMedia) {
      if (phase === 'today') { return SubscribeCardBackdropSpec.hexWithAlpha(tint, 0.68); }
      if (phase === 'upcoming') { return '#38FFFFFF'; }
      if (phase === 'passed') { return '#1FFFFFFF'; }
      return '#57FFFFFF';
    }
    if (phase === 'today') { return HarmonyAppearanceStore.withAlpha(tint, '80'); }
    if (phase === 'upcoming') { return HarmonyAppearanceStore.withAlpha(tint, '4D'); }
    return HarmonyAppearanceStore.withAlpha(mpMutedText(this.isDark), '66');
  }

  /** 单次计算投影后渲染紧贴内容宽度的胶囊，兼容大字号纵向自适应与窄屏截断。 */
  @Builder
  private renderProjection(p: SubscribeAirProjection, tint: string) {
    Row({ space: 5 }) {
      SymbolGlyph(this.symbolFor(p.phase))
        .fontSize(12)
        .fontColor([
          p.phase === 'upcoming' || p.phase === 'today'
            ? tint
            : (this.onDarkMedia ? '#C4F8FAFC' : mpSecondaryText(this.isDark))
        ])
      Text(p.title)
        .fontSize(12)
        .fontWeight(p.phase === 'today' ? FontWeight.Bold : (p.phase === 'upcoming' ? FontWeight.Medium : FontWeight.Normal))
        .fontColor(
          p.phase === 'today'
            ? tint
            : (p.phase === 'upcoming'
              ? (this.onDarkMedia ? '#F0F8FAFC' : mpPrimaryText(this.isDark))
              : (this.onDarkMedia ? '#C7F8FAFC' : mpSecondaryText(this.isDark)))
        )
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .flexShrink(1)
      if (p.relativeText.length > 0) {
        if (p.phase === 'upcoming') {
          Text(p.relativeText)
            .fontSize(11)
            .maxLines(1)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.onDarkMedia && this.sub?.state !== 'S' ? '#F8FAFC' : tint)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(999)
            .backgroundColor(
              this.onDarkMedia
                ? (this.sub?.state === 'S' ? '#24FFFFFF' : SubscribeCardBackdropSpec.hexWithAlpha(tint, 0.28))
                : HarmonyAppearanceStore.withAlpha(tint, this.isDark ? '3D' : '29')
            )
            .flexShrink(0)
        } else {
          Text(`· ${p.relativeText}`)
            .fontSize(11)
            .maxLines(1)
            .fontWeight(FontWeight.Normal)
            .fontColor(this.onDarkMedia ? '#A3F8FAFC' : mpMutedText(this.isDark))
            .flexShrink(0)
        }
      }
    }
    .constraintSize({ minHeight: 24, maxWidth: '100%' })
    .padding({
      left: 8,
      right: (p.phase === 'upcoming' && p.relativeText.length > 0) ? 4 : 9,
      top: 3,
      bottom: 3
    })
    .backgroundColor(this.fillFor(p.phase, tint))
    .borderRadius(999)
    .border({
      width: (!this.onDarkMedia && p.phase === 'passed') ? 0 : (p.phase === 'today' ? 0.85 : 0.7),
      color: this.borderColorFor(p.phase, tint),
      style: p.phase === 'pending' ? BorderStyle.Dashed : BorderStyle.Solid
    })
    .accessibilityGroup(true)
    .accessibilityText(p.accessibilityText)
  }

  /** 一行胶囊与倒计时；已过日期为极淡无边框中性标签，待定改用虚线。 */
  build() {
    Column() {
      if (this.shouldDisplay()) {
        if (this.loading) {
          HarmonySkeletonBlock({ blockWidth: 120, blockHeight: 24, cornerRadius: 12 })
        } else if (this.snapshot !== null) {
          this.renderProjection(this.projection(), this.tint())
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .onVisibleAreaChange([0], (visible: boolean) => {
      this.visible = visible;
      if (visible) {
        this.failedWhileVisible = false;
        this.load();
      }
    })
  }
}
