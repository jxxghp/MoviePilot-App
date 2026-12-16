import { common } from '@kit.AbilityKit';
import { MoviePilotRepository, NativeWidgetBackground, WidgetBackgroundRegistration, WidgetBackgroundStatus }
  from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel, HarmonyAppearanceStore, HarmonyFormDivider, HarmonyFormToggleRow, HarmonyFormValueRow,
  HarmonySheetHeader, harmonyText, mpSecondaryText
} from '@moviepilot/design_system';

/** 用系统材质管理当前账号的桌面卡片后台刷新授权。 */
@Component
export struct WidgetBackgroundSheet {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @State private status: WidgetBackgroundStatus = 'off';
  @State private busy: boolean = true;
  @State private error: boolean = false;
  private generation: number = 0;
  onClose: () => void = () => {};
  onChange: (context: common.Context) => void = () => {};

  /** 面板每次打开时读取当前账号授权。 */
  aboutToAppear(): void {
    this.update();
  }

  /** 登录或设置导航离页后不应用迟到结果。 */
  aboutToDisappear(): void {
    this.generation++;
  }

  /** 忽略开关同步已提交状态时的回调，避免加载中撤销正在创建的授权。 */
  private changeToggle(enabled: boolean): void {
    if (enabled !== (this.status !== 'off')) {
      this.update(enabled).catch(() => {});
    }
  }

  /** 切换开关完成后复读持久状态，失败保留实际开关值。 */
  private async update(enabled?: boolean): Promise<void> {
    if (enabled !== undefined && this.busy) { return; }
    const context = this.getUIContext().getHostContext();
    if (!context) { return; }
    const generation = ++this.generation;
    this.busy = true;
    this.error = false;
    const repo = MoviePilotRepository.shared();
    try {
      if (enabled !== undefined) {
        const current: WidgetBackgroundRegistration = {
          baseUrl: (): string => repo.baseUrl,
          accountStorageScope: (): string => repo.accountStorageScope(),
          settingsSessionGeneration: (): number => repo.settingsSessionGeneration(),
          get: (segments: string[]) => repo.get(segments, {}, false, undefined, 7000),
          postJson: (segments: string[], payload: string) => repo.postJson(segments, payload)
        };
        await NativeWidgetBackground.setEnabled(context, enabled, current);
        this.onChange(context);
      }
    } catch {
      if (generation === this.generation) { this.error = true; }
    } finally {
      try {
        const status = await NativeWidgetBackground.status(context, repo.baseUrl, repo.accountStorageScope());
        if (generation === this.generation) { this.status = status; }
      } catch {
        if (generation === this.generation) { this.error = true; }
      }
      if (generation === this.generation) { this.busy = false; }
    }
  }

  /** 右侧开关和续期动作沿用已有设置行。 */
  build() {
    Column({ space: 14 }) {
      HarmonySheetHeader({
        title: harmonyText(this.locale, this.getUIContext(), '小组件'),
        cancelText: harmonyText(this.locale, this.getUIContext(), '完成'),
        onCancel: () => this.onClose()
      })
      CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
        Column() {
          HarmonyFormToggleRow({
            label: harmonyText(this.locale, this.getUIContext(), '后台刷新'),
            checked: this.status !== 'off',
            enabledToggle: !this.busy,
            onChange: (enabled: boolean) => { this.changeToggle(enabled); }
          })
          if (this.status === 'expired') {
            HarmonyFormDivider()
            HarmonyFormValueRow({
              label: harmonyText(this.locale, this.getUIContext(), '请在 App 中重新启用'),
              onTap: () => { this.update(true).catch(() => {}); }
            })
          }
        }.width('100%')
      }
      Text(harmonyText(this.locale, this.getUIContext(), '允许 MoviePilot 主卡片在应用关闭时刷新当前账号的数据。'))
        .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
      if (this.error) {
        Text(harmonyText(this.locale, this.getUIContext(), '小组件后台刷新暂不可用'))
          .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
      }
    }.padding(20).width('100%')
  }
}
