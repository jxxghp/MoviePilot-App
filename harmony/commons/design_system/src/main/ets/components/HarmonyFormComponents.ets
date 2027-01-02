import { GeneratedDesignTokens } from '../tokens/GeneratedTokens';
import { HarmonyAppearanceStore } from '../store/AppearanceStore';
import { HarmonyDynamicLight, HarmonyThemeColors } from './HarmonyDynamicLight';
import { mpMutedText, mpPrimaryText, mpSecondaryText } from './CinematicSurfaces';

/** 表单卡片内细分隔线（对齐 iOS 设置分组样式，左右各缩进 16vp）。 */
@Component
export struct HarmonyFormDivider {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @Prop indent: number = 16;

  build() {
    Divider()
      .strokeWidth(0.5)
      .color(HarmonyThemeColors.divider(this.isDark))
      .margin({ left: this.indent, right: this.indent })
  }
}

/** 分组表单外部小号标题（对齐 iOS 设置页分组标题）。 */
@Component
export struct HarmonyFormSectionHeader {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @Prop title: string = '';

  build() {
    if (this.title.length > 0) {
      Text(this.title)
        .fontSize(GeneratedDesignTokens.FORM_SECTION_TITLE_FP)
        .fontWeight(FontWeight.Medium)
        .fontColor(mpSecondaryText(this.isDark))
        .width('100%')
        .padding({ left: 6, right: 6 })
    }
  }
}

/** 分组表单底部辅助说明文案。 */
@Component
export struct HarmonyFormSectionFooter {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @Prop text: string = '';

  build() {
    if (this.text.length > 0) {
      Text(this.text)
        .fontSize(GeneratedDesignTokens.FORM_FOOTER_FP)
        .lineHeight(17)
        .fontColor(mpMutedText(this.isDark))
        .width('100%')
        .padding({ left: 6, right: 6 })
    }
  }
}

/**
 * iOS 设置风格单行表单录入行：
 * 左侧固定标签（Label），右侧透明背景右对齐 `TextInput`，支持密码显隐、一键清空与错误提示，
 * 放置在 `CinematicPanel({ panelPadding: 0 })` 内并以 `HarmonyFormDivider` 分隔，彻底替代传统文本输入框。
 */
@Component
export struct HarmonyFormInputRow {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @Prop label: string = '';
  @Prop subtitle: string = '';
  @Prop value: string = '';
  @Prop placeholder: string = '';
  @Prop inputType: InputType = InputType.Normal;
  @Prop isPassword: boolean = false;
  @Prop enabledInput: boolean = true;
  @Prop showClearButton: boolean = true;
  @Prop errorText: string = '';
  @State private passwordVisible: boolean = false;
  onChange: (val: string) => void = () => {};
  onSubmit: () => void = () => {};

  build() {
    Column({ space: 4 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.label)
            .fontSize(GeneratedDesignTokens.FORM_LABEL_FP)
            .fontColor(this.errorText.length > 0 ? '#FF453A' : mpPrimaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(GeneratedDesignTokens.FORM_SUBTITLE_FP)
              .fontColor(mpMutedText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .flexShrink(0)

        TextInput({ text: this.value, placeholder: this.placeholder })
          .type(this.isPassword ? (this.passwordVisible ? InputType.Normal : InputType.Password) : this.inputType)
          .showPasswordIcon(false)
          .enabled(this.enabledInput)
          .textAlign(TextAlign.End)
          .fontSize(GeneratedDesignTokens.FORM_VALUE_FP)
          .fontColor(this.enabledInput ? mpPrimaryText(this.isDark) : mpMutedText(this.isDark))
          .placeholderColor(mpMutedText(this.isDark))
          .caretColor(this.accentHex)
          .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark, this.dynamicLight))
          .backgroundColor(Color.Transparent)
          .borderRadius(0)
          .padding({ left: 4, right: 0, top: 8, bottom: 8 })
          .layoutWeight(1)
          .onChange((val: string) => this.onChange(val))
          .onSubmit(() => this.onSubmit())

        if (this.isPassword && this.enabledInput) {
          Stack() {
            SymbolGlyph(this.passwordVisible ? $r('sys.symbol.eye_slash') : $r('sys.symbol.eye'))
              .fontSize(16)
              .fontColor([mpMutedText(this.isDark)])
          }
          .width(26)
          .height(26)
          .responseRegion({ x: -11, y: -11, width: 48, height: 48 })
          .accessibilityText(this.passwordVisible ? '隐藏密码' : '显示密码')
          .onClick(() => {
            this.passwordVisible = !this.passwordVisible;
          })
        }

        if (this.showClearButton && this.enabledInput && this.value.length > 0) {
          Stack() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([mpSecondaryText(this.isDark)])
          }
          .width(20)
          .height(20)
          .borderRadius(10)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .responseRegion({ x: -14, y: -14, width: 48, height: 48 })
          .accessibilityText('清除输入')
          .onClick(() => this.onChange(''))
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(12)
          .fontColor('#FF453A')
          .width('100%')
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 50 })
    .justifyContent(FlexAlign.Center)
    .padding({ left: 16, right: 16, top: 6, bottom: 6 })
  }
}

/**
 * iOS 设置风格多行表单录入行（适用于 Cookie、描述、识别词、脚本等长文本）：
 * 顶部左侧标签 + 右侧快捷清空，下方透明无边框 `TextArea`。
 */
@Component
export struct HarmonyFormMultilineRow {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @Prop label: string = '';
  @Prop subtitle: string = '';
  @Prop value: string = '';
  @Prop placeholder: string = '';
  @Prop minAreaHeight: number = 72;
  @Prop enabledInput: boolean = true;
  @Prop showClearButton: boolean = true;
  onChange: (val: string) => void = () => {};

  build() {
    Column({ space: 6 }) {
      Row() {
        Column({ space: 2 }) {
          Text(this.label)
            .fontSize(GeneratedDesignTokens.FORM_LABEL_FP)
            .fontColor(mpPrimaryText(this.isDark))
          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(GeneratedDesignTokens.FORM_SUBTITLE_FP)
              .fontColor(mpMutedText(this.isDark))
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.showClearButton && this.enabledInput && this.value.length > 0) {
          Stack() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([mpSecondaryText(this.isDark)])
          }
          .width(20)
          .height(20)
          .borderRadius(10)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .responseRegion({ x: -14, y: -14, width: 48, height: 48 })
          .accessibilityText('清除输入')
          .onClick(() => this.onChange(''))
        }
      }
      .width('100%')

      TextArea({ text: this.value, placeholder: this.placeholder })
        .enabled(this.enabledInput)
        .fontSize(GeneratedDesignTokens.FORM_VALUE_FP)
        .fontColor(this.enabledInput ? mpPrimaryText(this.isDark) : mpMutedText(this.isDark))
        .placeholderColor(mpMutedText(this.isDark))
        .caretColor(this.accentHex)
        .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark, this.dynamicLight))
        .backgroundColor(Color.Transparent)
        .borderRadius(0)
        .padding({ left: 0, right: 0, top: 4, bottom: 4 })
        .width('100%')
        .constraintSize({ minHeight: this.minAreaHeight })
        .onChange((val: string) => this.onChange(val))
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 10 })
  }
}

/** iOS 设置风格开关行（适用于分组表单卡片内）。 */
@Component
export struct HarmonyFormToggleRow {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop label: string = '';
  @Prop subtitle: string = '';
  @Prop checked: boolean = false;
  @Prop enabledToggle: boolean = true;
  onChange: (isOn: boolean) => void = () => {};

  build() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(GeneratedDesignTokens.FORM_LABEL_FP)
          .fontColor(mpPrimaryText(this.isDark))
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(GeneratedDesignTokens.FORM_SUBTITLE_FP)
            .fontColor(mpSecondaryText(this.isDark))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.checked })
        .enabled(this.enabledToggle)
        .selectedColor(this.accentHex)
        .onChange((isOn: boolean) => this.onChange(isOn))
    }
    .width('100%')
    .constraintSize({ minHeight: 50 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
  }
}

/** iOS 设置风格单行值/选择器行（左 Label，右 Value + 下拉/前进箭头，可选清除按钮）。 */
@Component
export struct HarmonyFormValueRow {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop placeholder: string = '未设置';
  @Prop valueColor: string = '';
  @Prop showChevron: boolean = true;
  @Prop isPicker: boolean = false;
  @Prop showClear: boolean = false;
  onTap: () => void = () => {};
  onClear: () => void = () => {};

  build() {
    Row({ space: 10 }) {
      Text(this.label)
        .fontSize(GeneratedDesignTokens.FORM_LABEL_FP)
        .fontColor(mpPrimaryText(this.isDark))
        .maxLines(1)
        .flexShrink(0)

      Text(this.value.length > 0 ? this.value : this.placeholder)
        .fontSize(GeneratedDesignTokens.FORM_VALUE_FP)
        .fontColor(this.valueColor.length > 0 ? this.valueColor : (this.value.length > 0 ? mpSecondaryText(this.isDark) : mpMutedText(this.isDark)))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.End)
        .layoutWeight(1)

      if (this.showClear && this.value.length > 0) {
        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(12)
            .fontColor([mpSecondaryText(this.isDark)])
        }
        .width(20)
        .height(20)
        .borderRadius(10)
        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
        .responseRegion({ x: -14, y: -14, width: 48, height: 48 })
        .accessibilityText('清除选择')
        .onClick(() => this.onClear())
      }

      if (this.showChevron) {
        SymbolGlyph(this.isPicker ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_forward'))
          .fontSize(13)
          .fontColor([mpMutedText(this.isDark)])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 50 })
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .onClick(() => this.onTap())
  }
}

/** 统一无边框圆角搜索栏（用于列表页与弹窗内的搜索过滤）。 */
@Component
export struct HarmonyFormSearchBar {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @Prop value: string = '';
  @Prop placeholder: string = '搜索…';
  onChange: (val: string) => void = () => {};
  onSubmit: () => void = () => {};

  build() {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(16)
        .fontColor([mpMutedText(this.isDark)])

      TextInput({ text: this.value, placeholder: this.placeholder })
        .fontSize(14)
        .fontColor(mpPrimaryText(this.isDark))
        .placeholderColor(mpMutedText(this.isDark))
        .caretColor(this.accentHex)
        .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark, this.dynamicLight))
        .backgroundColor(Color.Transparent)
        .borderRadius(0)
        .padding({ left: 0, right: 0, top: 6, bottom: 6 })
        .layoutWeight(1)
        .onChange((val: string) => this.onChange(val))
        .onSubmit(() => this.onSubmit())

      if (this.value.length > 0) {
        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(12)
            .fontColor([mpSecondaryText(this.isDark)])
        }
        .width(20)
        .height(20)
        .borderRadius(10)
        .backgroundColor(HarmonyThemeColors.cardElevated(this.isDark))
        .responseRegion({ x: -14, y: -14, width: 48, height: 48 })
        .accessibilityText('清除搜索')
        .onClick(() => this.onChange(''))
      }
    }
    .width('100%')
    .height(42)
    .padding({ left: 14, right: 12 })
    .borderRadius(14)
    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
  }
}
