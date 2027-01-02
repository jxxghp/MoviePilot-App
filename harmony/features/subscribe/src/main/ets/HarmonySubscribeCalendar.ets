import { MoviePilotRepository, MpCalendarEpisodeItem, MpRemoteImage, MpSubscribeItem } from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyPosterRowCardGridSkeleton,
  HarmonySheetHeader,
  HarmonyThemeColors,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  mpPrimaryText,
  mpSecondaryText,
  HarmonyDynamicLight,
  HarmonyBottomNavScrollBridge
} from '@moviepilot/design_system';

import { calendarDateAfter, calendarDateKey, SubscribeCalendarDay, subscribeCalendarWeek } from './SubscribeCalendarDates';

/** 追剧日历按可见周读取排期，选中某天后只展示该日的电影与分集。 */
@Component
export struct HarmonySubscribeCalendar {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @Prop @Watch('onRefreshRequested') refreshRevision: number = 0;
  @Prop bottomPadding: number = 44;
  @State private selectedDate: Date = calendarDateAfter(new Date());
  @State private pickerDate: Date = calendarDateAfter(new Date());
  @State private showingDatePicker: boolean = false;
  @State private items: MpCalendarEpisodeItem[] = [];
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private failure: string = '';
  private loadGeneration: number = 0;
  onOpenSubscription: (subscription: MpSubscribeItem) => void = () => {};

  /** 初次打开及返回此页时，请求当前选中周。 */
  aboutToAppear(): void {
    this.loadWeek();
  }

  /** 退出页面时让在途排期失效。 */
  aboutToDisappear(): void {
    this.loadGeneration += 1;
  }

  /** 导航栏刷新与订阅变更均重读当前周。 */
  private onRefreshRequested(): void {
    this.loadWeek();
  }

  /** 按本地日历选中日期，只有跨周时才清空旧窗口并重新查询。 */
  private chooseDate(date: Date): void {
    const previousWeek = subscribeCalendarWeek(this.selectedDate).start;
    this.selectedDate = calendarDateAfter(date);
    if (subscribeCalendarWeek(this.selectedDate).start !== previousWeek) {
      this.items = [];
      this.loadWeek();
    }
  }

  /** 翻周后定位新周的第一天。 */
  private shiftWeek(offset: number): void {
    this.chooseDate(calendarDateAfter(this.selectedDate, offset * 7 - this.selectedDate.getDay()));
  }

  /** 请求结果只属于发起时的周、页面与账号。 */
  private isCurrentLoad(repo: MoviePilotRepository, generation: number, owner: number): boolean {
    return generation === this.loadGeneration && owner === repo.authLifecycleGeneration();
  }

  /** 刷新失败保留当前周已有排期，新窗口不会展示旧周数据。 */
  private async loadWeek(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const generation = ++this.loadGeneration;
    const owner = repo.authLifecycleGeneration();
    const week = subscribeCalendarWeek(this.selectedDate);
    this.loading = true;
    this.failure = '';
    try {
      const items = await repo.fetchSubscribeCalendar(week.start, week.end);
      if (this.isCurrentLoad(repo, generation, owner)) { this.items = items; }
    } catch (error) {
      if (this.isCurrentLoad(repo, generation, owner)) {
        this.failure = (error as Error).message || '加载日历失败，请重试';
      }
    } finally {
      if (this.isCurrentLoad(repo, generation, owner)) { this.loading = false; }
    }
  }

  /** 返回选中日期的排期，无排期时由页面显示该日空态。 */
  private selectedItems(): MpCalendarEpisodeItem[] {
    const key = calendarDateKey(this.selectedDate);
    return this.items.filter((item: MpCalendarEpisodeItem) => item.airDate === key);
  }

  /** 有剧集或电影排期的日期显示圆点。 */
  private hasEntries(key: string): boolean {
    return this.items.some((item: MpCalendarEpisodeItem) => item.airDate === key);
  }

  /** 保留特别篇的零季号，电影使用媒体类型标签。 */
  private episodeTag(item: MpCalendarEpisodeItem): string {
    if (item.subscription.type === '电影') { return '电影'; }
    const season = item.subscription.hasSeason ? `S${String(item.subscription.season).padStart(2, '0')}` : '';
    const episode = item.episodeNumber > 0 ? `E${String(item.episodeNumber).padStart(2, '0')}` : '';
    return season + episode || '电视剧';
  }

  /** 用原生日期选择器直接跳到另一个月份或年份。 */
  @Builder
  private datePickerSheet() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '选择日期',
        actionText: '查看',
        onCancel: () => { this.showingDatePicker = false; },
        onAction: () => {
          this.showingDatePicker = false;
          this.chooseDate(this.pickerDate);
        }
      })
      DatePicker({ selected: this.pickerDate })
        .width('100%')
        .onDateChange((date: Date) => { this.pickerDate = date; })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: 24 })
  }

  /** 周选择条复用鸿蒙控件的主题色和焦点反馈。 */
  @Builder
  private weekStrip() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(`${this.selectedDate.getFullYear()}年${this.selectedDate.getMonth() + 1}月`)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .layoutWeight(1)
        NativeAdaptivePill({
          title: '选择日期',
          onTap: () => {
            this.pickerDate = this.selectedDate;
            this.showingDatePicker = true;
          }
        })
        NativeAdaptivePill({
          title: '今天',
          selected: calendarDateKey(this.selectedDate) === calendarDateKey(new Date()),
          onTap: () => { this.chooseDate(new Date()); }
        })
      }.width('100%')

      Row({ space: 3 }) {
        this.weekArrow('sys.symbol.chevron_backward', '上一周', -1)
        ForEach(subscribeCalendarWeek(this.selectedDate).days, (day: SubscribeCalendarDay) => {
          this.dayButton(day)
        }, (day: SubscribeCalendarDay) => day.key)
        this.weekArrow('sys.symbol.chevron_forward', '下一周', 1)
      }.width('100%')
    }
    .padding({ left: 16, right: 16, top: 4 })
    .width('100%')
  }

  /** 日期条两侧的翻周按钮保留无障碍名称。 */
  @Builder
  private weekArrow(symbol: string, title: string, offset: number) {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph($r(symbol)).fontSize(16).fontColor([mpSecondaryText(this.isDark)])
    }
    .width(28)
    .height(48)
    .padding(0)
    .backgroundColor(Color.Transparent)
    .accessibilityText(title)
    .onClick(() => { this.shiftWeek(offset); })
  }

  /** 判断指定日期键是否为今天。 */
  private isTodayKey(key: string): boolean {
    return key === calendarDateKey(new Date());
  }

  /** 判断指定日期键是否为当前选中日期。 */
  private isSelectedKey(key: string): boolean {
    return key === calendarDateKey(this.selectedDate);
  }

  /** 展示日期、星期、选中态、今日轮廓与真实有排期的圆点。 */
  @Builder
  private dayButton(day: SubscribeCalendarDay) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 3 }) {
        Text(String(day.date.getDate()))
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.isTodayKey(day.key) ? this.accentHex : mpPrimaryText(this.isDark))
        Text(day.weekday)
          .fontSize(11)
          .fontColor(this.isTodayKey(day.key) ? this.accentHex : mpSecondaryText(this.isDark))
        Circle()
          .width(8)
          .height(8)
          .fill(this.hasEntries(day.key) ? this.accentHex : Color.Transparent)
      }
      .width('100%')
    }
    .layoutWeight(1)
    .height(56)
    .padding(0)
    .borderRadius(11)
    .backgroundColor(this.isSelectedKey(day.key)
      ? HarmonyThemeColors.chipFill(this.isDark)
      : (this.isTodayKey(day.key)
        ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '14' : '10')
        : Color.Transparent))
    .border(this.isSelectedKey(day.key)
      ? { width: 1.5, color: this.accentHex }
      : (this.isTodayKey(day.key)
        ? { width: 1, color: HarmonyAppearanceStore.withAlpha(this.accentHex, 'CC') }
        : { width: 0, color: Color.Transparent }))
    .accessibilityText(`${day.key}，星期${day.weekday}${this.isTodayKey(day.key) ? '，今天' : ''}${this.hasEntries(day.key) ? '，有排期' : ''}${this.isSelectedKey(day.key) ? '，已选中' : ''}`)
    .onClick(() => { this.chooseDate(day.date); })
  }

  /** 沿用订阅卡片的海报、剧集标签与原生详情跳转。 */
  @Builder
  private episodeCard(item: MpCalendarEpisodeItem) {
    CinematicPanel({ panelPadding: 13, cornerRadius: 18, interactive: true }) {
      Row({ space: 12 }) {
        if (item.subscription.posterUrl.length > 0) {
          MpRemoteImage({
            src: item.subscription.posterUrl,
            imgWidth: 64,
            imgHeight: 94,
            imgRadius: 10,
            placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
          })
        } else {
          Column()
            .width(64)
            .height(94)
            .borderRadius(10)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
        }

        Column({ space: 6 }) {
          NativeAdaptiveBadge({ text: this.episodeTag(item), tintHex: '#34C759' })
          Text(item.subscription.name)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (item.episodeTitle.length > 0) {
            Text(item.episodeTitle)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpSecondaryText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (item.subscription.description.length > 0) {
            Text(item.subscription.description)
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
    }
  }

  /** 显示选中日的真实排期，区分加载、失败与没有排期。 */
  build() {
    Column({ space: 10 }) {
      this.weekStrip()
      if (this.failure.length > 0) {
        Row({ space: 8 }) {
          Text(this.failure).fontSize(13).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
          NativeAdaptivePill({ title: '重试', onTap: () => { this.loadWeek(); } })
        }.padding({ left: 16, right: 16 }).width('100%')
      }

      if (this.loading && this.items.length === 0) {
        HarmonyPosterRowCardGridSkeleton({
          variant: 'calendar',
          fillViewport: true,
          bottomPadding: this.bottomPadding
        })
      } else if (this.selectedItems().length > 0) {
        Refresh({ refreshing: $$this.refreshing }) {
          Grid() {
            ForEach(this.selectedItems(), (item: MpCalendarEpisodeItem) => {
              GridItem() {
                this.episodeCard(item)
              }
              .onClick(() => this.onOpenSubscription(item.subscription))
            }, (item: MpCalendarEpisodeItem) => item.id)
          }
          .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
          .columnsGap(12)
          .rowsGap(12)
          .padding({ left: 16, right: 16, top: 4, bottom: this.bottomPadding })
          .scrollBar(BarState.Off)
          .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
            HarmonyBottomNavScrollBridge.reportScrollDelta(
              'calendar',
              scrollOffset,
              scrollState === ScrollState.Scroll,
              scrollState === ScrollState.Fling
            );
          })
          .onReachStart(() => {
            HarmonyBottomNavScrollBridge.reportReachBoundary('calendar', 'start');
          })
          .onReachEnd(() => {
            HarmonyBottomNavScrollBridge.reportReachBoundary('calendar', 'end');
          })
          .width('100%')
          .height('100%')
        }
        .onRefreshing(() => {
          this.loadWeek().finally(() => { this.refreshing = false; });
        })
        .layoutWeight(1)
      } else {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.calendar')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
              if (this.failure.length === 0) {
                Text('当天暂无订阅排期').fontSize(14).fontColor(mpSecondaryText(this.isDark))
              }
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        }
        .onRefreshing(() => {
          this.loadWeek().finally(() => { this.refreshing = false; });
        })
        .layoutWeight(1)
      }
      Blank().width(0).height(0).bindSheet($$this.showingDatePicker, this.datePickerSheet(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: (this.windowHeightVp > 0 && this.windowHeightVp < 500)
          ? [SheetSize.LARGE]
          : [SheetSize.FIT_CONTENT, SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
    .width('100%')
  }
}
