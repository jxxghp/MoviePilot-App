import {
  CinematicPanel, HarmonyAppearanceStore, HarmonySheetHeader, HarmonySegmentedSwitch,
  mpPrimaryText, mpSecondaryText, PlaybackPreferencesStore, PlaybackInfoChoice,
  PLAYBACK_INFO_CHOICES, PlaybackInfoOptions, PlaybackInformation, PlaybackInfoView
} from '@moviepilot/design_system';

/** 播放偏好的二级面板，设置即时生效并使用相同的播放器组件预览。 */
@Component
export struct PlaybackInfoSheet {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(PlaybackPreferencesStore.KEY_INFO) raw: string = '';
  @State private splash: boolean = false;
  private preview: PlaybackInformation = PlaybackInformation.preview();
  onClose: () => void = () => {};

  /** 只更新当前控件，保留其它分组和暂时禁用项。 */
  private write(key: string, value: string): void {
    const options = new PlaybackInfoOptions(this.raw);
    options.update(key, value);
    PlaybackPreferencesStore.setPlaybackInfo(options);
  }

  /** 依赖选项不可用时收起其子项。 */
  private choices(start: number, end: number): PlaybackInfoChoice[] {
    const options = new PlaybackInfoOptions(this.raw);
    return PLAYBACK_INFO_CHOICES.slice(start, end).filter((item: PlaybackInfoChoice) => {
      if (item.key === 'highlightMs') { return options.enabled('highlight'); }
      if (['position', 'color', 'seconds'].includes(item.key)) { return options.splashEnabled(); }
      return true;
    });
  }

  /** 禁用的开关保留存储值，重新打开上级选项即可恢复。 */
  private available(key: string): boolean {
    const options = new PlaybackInfoOptions(this.raw);
    if (key === 'hdr') { return options.enabled('video'); }
    if (key === 'splash') { return options.value('badge') !== 'off'; }
    return true;
  }

  /** 面板外观、分区、开播与交互采用一致的分组布局。 */
  @Builder
  private group(title: string, start: number, end: number) {
    Text(title).fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
    CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
      Column({ space: 10 }) {
        ForEach(this.choices(start, end), (item: PlaybackInfoChoice) => {
          if (item.values.length === 0) {
            Row() {
              Text(item.title).fontSize(14.5).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: new PlaybackInfoOptions(this.raw).value(item.key) === 'on' })
                .selectedColor(this.accentHex).accessibilityText(item.title)
                .onChange((value: boolean) => this.write(item.key, value ? 'on' : 'off'))
            }.width('100%').height(44).enabled(this.available(item.key)).opacity(this.available(item.key) ? 1 : 0.5)
          } else {
            Text(item.title).fontSize(14.5).fontColor(mpPrimaryText(this.isDark)).width('100%')
            HarmonySegmentedSwitch({ options: item.labels,
              selectedIndex: item.values.indexOf(new PlaybackInfoOptions(this.raw).value(item.key)),
              onSelect: (index: number) => this.write(item.key, item.values[index]) })
          }
        }, (item: PlaybackInfoChoice) => item.key)
      }.width('100%')
    }
  }

  /** 预览区限宽，窄屏通过纵向滚动访问全部控制项。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({ title: '播放信息面板', cancelText: '完成', onCancel: () => this.onClose() })
      Scroll() {
        Column({ space: 14 }) {
          HarmonySegmentedSwitch({ options: ['播放信息', '开播徽章'], selectedIndex: this.splash ? 1 : 0,
            onSelect: (index: number) => { this.splash = index === 1; } })
          Stack() {
            PlaybackInfoView({ sample: this.preview, splash: this.splash, preview: true })
          }.width('100%').aspectRatio(16 / 9).backgroundColor(Color.Black).borderRadius(16).clip(true)
          this.group('面板外观', 0, 5)
          this.group('显示内容', 5, 12)
          this.group('开播徽章', 12, 16)
          this.group('交互', 16, PLAYBACK_INFO_CHOICES.length)
          Button('恢复默认').fontColor(this.accentHex).backgroundColor(Color.Transparent)
            .onClick(() => PlaybackPreferencesStore.setPlaybackInfo(new PlaybackInfoOptions()))
        }.width('100%').constraintSize({ maxWidth: 740 }).padding({ left: 16, right: 16, bottom: 36 })
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
}
