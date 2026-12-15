import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import {
  CinematicPanel, HarmonyAppearanceStore, HarmonyFormDivider, HarmonyFormToggleRow, HarmonyFormValueRow,
  HarmonySheetHeader, HarmonySubtitleFont, HarmonySubtitleFontState, HarmonySubtitleFonts,
  harmonyText, mpPrimaryText, mpSecondaryText
} from '@moviepilot/design_system';

/** 播放偏好的二级面板，沿用原生半模态、分组和值行。 */
@Component
export struct SubtitleFontsSheet {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @State private state: HarmonySubtitleFontState = { enabled: false, fonts: [] };
  @State private error: string = '';
  @State private busy: boolean = false;
  @State private loaded: boolean = false;
  private generation: number = 0;
  onClose: () => void = () => {};

  /** 进面板时从设备已提交字库读取，不使用上次关闭时的状态。 */
  aboutToAppear(): void {
    this.loaded = false;
    this.busy = false;
    this.error = '';
    const context = this.getUIContext().getHostContext();
    if (!context) { return; }
    try {
      this.state = HarmonySubtitleFonts.state(context);
      this.loaded = true;
    } catch {
      this.error = '字体设置暂不可用，请重试。';
    }
  }

  /** 已经关闭的面板不消费文件选择或磁盘写入的迟到结果。 */
  aboutToDisappear(): void {
    this.generation++;
  }

  /** 统一显示字库提交结果，防止多次点击交错更新当前页面。 */
  private async change(operation: (context: common.Context) => Promise<HarmonySubtitleFontState>): Promise<void> {
    if (this.busy || !this.loaded) { return; }
    const context = this.getUIContext().getHostContext();
    if (!context) { return; }
    const generation = ++this.generation;
    this.busy = true;
    this.error = '';
    try {
      const result = await operation(context);
      if (generation === this.generation) { this.state = result; }
    } catch (error) {
      if (generation === this.generation) {
        try { this.state = HarmonySubtitleFonts.state(context); } catch {}
        const message = (error as Error).message;
        this.error = message === '字体文件或字库超过容量上限。' || message === '无法读取所选字体。'
          ? message : '字体设置暂不可用，请重试。';
      }
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
  }

  /** 通过系统文档选择器读取一份字体，取消保持当前字库。 */
  private chooseFont(): void {
    const generation = this.generation + 1;
    this.change(async (context: common.Context): Promise<HarmonySubtitleFontState> => {
      const label = harmonyText(this.locale, this.getUIContext(), '字幕字体');
      const types = HarmonySubtitleFonts.allowsCollection() ? '.ttf,.otf,.ttc' : '.ttf,.otf';
      const options: picker.DocumentSelectOptions = { maxSelectNumber: 1,
        fileSuffixFilters: [label + '|' + types] };
      const files = await new picker.DocumentViewPicker().select(options);
      if (files.length === 0 || generation !== this.generation) { return this.state; }
      return HarmonySubtitleFonts.importFont(context, files[0]);
    });
  }

  /** 删除确认使用已有系统弹窗，其余字体的顺序随提交保留。 */
  private confirmDelete(font: HarmonySubtitleFont): void {
    const context = this.getUIContext();
    context.showAlertDialog({
      title: harmonyText(this.locale, context, '删除字幕字体？'),
      message: font.name,
      primaryButton: { value: harmonyText(this.locale, context, '取消'), action: () => {} },
      secondaryButton: {
        value: harmonyText(this.locale, context, '删除'),
        action: () => { this.change((host: common.Context) => HarmonySubtitleFonts.remove(host, font.id)); }
      }
    });
  }

  /** 每行左侧显示字体名称，右侧提供排序和删除。 */
  @Builder
  private fontRow(font: HarmonySubtitleFont, index: number) {
    Row({ space: 4 }) {
      Text(font.name)
        .layoutWeight(1)
        .fontSize(15)
        .fontColor(mpPrimaryText(this.isDark))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      this.actionButton($r('sys.symbol.chevron_up'), '上移', index > 0, () => {
        this.change((host: common.Context) => HarmonySubtitleFonts.move(host, font.id, -1));
      })
      this.actionButton($r('sys.symbol.chevron_down'), '下移', index + 1 < this.state.fonts.length, () => {
        this.change((host: common.Context) => HarmonySubtitleFonts.move(host, font.id, 1));
      })
      this.actionButton($r('sys.symbol.trash'), '删除', true, () => { this.confirmDelete(font); })
    }.width('100%').padding({ left: 16, right: 12 })
  }

  /** 行操作保留 44 vp 点击区域及对应的无障碍名称。 */
  @Builder
  private actionButton(symbol: Resource, label: string, available: boolean, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      SymbolGlyph(symbol).fontSize(16).fontColor([mpSecondaryText(this.isDark)])
    }
    .width(44).height(44)
    .backgroundColor(Color.Transparent)
    .enabled(available && !this.busy)
    .opacity(available ? 1 : 0.35)
    .accessibilityText(harmonyText(this.locale, this.getUIContext(), label))
    .onClick(action)
  }

  /** 字库按优先顺序显示，窄屏也可完整访问列表。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: harmonyText(this.locale, this.getUIContext(), '字幕字体'),
        cancelText: harmonyText(this.locale, this.getUIContext(), '完成'),
        onCancel: () => this.onClose()
      })
      Scroll() {
        Column({ space: 14 }) {
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            Column() {
              HarmonyFormToggleRow({
                label: harmonyText(this.locale, this.getUIContext(), '使用自定义字体'),
                checked: this.state.enabled,
                enabledToggle: this.loaded && !this.busy && this.state.fonts.length > 0,
                onChange: (enabled: boolean) => {
                  this.change((host: common.Context) => HarmonySubtitleFonts.setEnabled(host, enabled));
                }
              })
              HarmonyFormDivider()
              HarmonyFormValueRow({
                label: harmonyText(this.locale, this.getUIContext(), '默认字体'),
                value: this.state.enabled && this.state.fonts.length > 0 ? this.state.fonts[0].name :
                  harmonyText(this.locale, this.getUIContext(), '内置字体'),
                showChevron: false
              })
              HarmonyFormDivider()
              HarmonyFormValueRow({
                label: harmonyText(this.locale, this.getUIContext(), '导入字体'),
                value: HarmonySubtitleFonts.allowsCollection() ? 'TTF / OTF / TTC' : 'TTF / OTF',
                onTap: () => { this.chooseFont(); }
              })
            }.width('100%')
          }
          if (this.state.fonts.length > 0) {
            Text(harmonyText(this.locale, this.getUIContext(), '已导入字体'))
              .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
              Column() {
                ForEach(this.state.fonts, (font: HarmonySubtitleFont, index: number) => {
                  if (index > 0) { HarmonyFormDivider() }
                  this.fontRow(font, index)
                }, (font: HarmonySubtitleFont) => font.id)
              }.width('100%')
            }
          }
          Text(harmonyText(this.locale, this.getUIContext(), '文本字幕按列表顺序使用字体，缺字时回退到系统字体。'))
            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
          if (this.error.length > 0) {
            Text(harmonyText(this.locale, this.getUIContext(), this.error))
              .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          }
        }.width('100%').constraintSize({ maxWidth: 740 }).padding({ left: 16, right: 16, bottom: 36 })
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
}
