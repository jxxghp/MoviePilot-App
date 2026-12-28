import { common, Want } from '@kit.AbilityKit';
import {
  RustCoreBridge,
  MoviePilotRepository,
  MpLoginResult,
  NativeHuksStore,
  SavedServerEntry,
  CloudflareAccessOAuthManager
} from '@moviepilot/core_rust_bridge';
import { NativePasskeyAuthenticator } from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  NativeAdaptivePill,
  HarmonySheetHeader,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonySurfaceModifier,
  HarmonyThemeColors,
  GeneratedDesignTokens,
  HarmonyLanguageSelection,
  harmonyLocaleOption,
  harmonyText,
  mpPrimaryText,
  mpSecondaryText,
  HarmonyDynamicLight
} from '@moviepilot/design_system';

/**
 * 鸿蒙连接服务页面（参考登录页做紧凑重设计，短宽横屏自动切换双栏）：
 * 横排品牌页眉、单张服务地址卡片（含快捷前缀与自签名 TLS 开关）、主连接按钮、暖琥珀色 Cloudflare 入口、紧凑已保存服务列表与底部中性设备 SMB 入口。
 */
@Component
export struct HarmonyServerConnectionPage {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PENDING_LOCALE) pendingLocale: string = '';
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_ALLOW_SELF_SIGNED) allowSelfSigned: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) safeTopVp: number = 38;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP) safeBottomVp: number = 16;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP) safeLeftVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP) safeRightVp: number = 0;
  @Prop savedServers: SavedServerEntry[] = [];
  @Prop canGoBack: boolean = false;
  @State private address: string = '';
  @State private errorText: string = '';
  @State private showLangSheet: boolean = false;
  @State private cfBusy: boolean = false;
  @State private cfAuthorized: boolean = false;
  @State private cfStatusText: string = '';
  onBack: () => void = () => {};
  onConnectSuccess: (normalizedUrl: string, allowSelfSigned: boolean) => void = () => {};
  onSelectSaved: (entry: SavedServerEntry) => void = () => {};
  onDeleteSaved: (entry: SavedServerEntry) => void = () => {};
  onOpenDeviceSmb: () => void = () => {};

  /** 在短横屏中压缩表单留白。 */
  private isShortLandscape(): boolean {
    return HarmonyAdaptiveLayout.isShortLandscape(this.windowWidthVp, this.windowHeightVp);
  }

  /** 沿用原生弹窗，选择后更新地址页的语言。 */
  @Builder
  connectionLanguageSheetBuilder() {
    HarmonyLanguageSelection({
      locale: this.pendingLocale || this.locale,
      onCancel: () => { this.showLangSheet = false; },
      onSelect: (code: string) => {
        HarmonyAppearanceStore.selectLanguage(code);
        NativeHuksStore.shared().saveAppearanceJson(HarmonyAppearanceStore.exportSnapshot()).catch(() => {});
        this.showLangSheet = false;
      }
    })
  }

  /** 底部中性设备 SMB 入口胶囊，与登录页保持一致且不附加语义彩底。 */
  @Builder
  private connectionDeviceSmbPillBuilder() {
    Button() {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.folder'))
          .fontSize(15)
          .fontColor([mpSecondaryText(this.isDark)])
        Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '设备 SMB'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpPrimaryText(this.isDark))
        SymbolGlyph($r('sys.symbol.chevron_forward'))
          .fontSize(12)
          .fontColor([HarmonyThemeColors.mutedText(this.isDark)])
      }
      .justifyContent(FlexAlign.Center)
      .padding({ left: 16, right: 14 })
    }
    .height(44)
    .borderRadius(22)
    .backgroundColor(GeneratedDesignTokens.semanticColor('chipFill', this.isDark))
    .border({
      width: 0.7,
      color: GeneratedDesignTokens.semanticColor('chipBorder', this.isDark),
      radius: 22
    })
    .onClick(() => { this.onOpenDeviceSmb(); })
  }

  /** 连接页暖琥珀色 Cloudflare Access 次级认证按钮。 */
  @Builder
  private connectionCloudflareButtonBuilder() {
    Button() {
      Row({ space: 6 }) {
        if (this.cfBusy) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color(GeneratedDesignTokens.semanticColor('warning', this.isDark))
        } else {
          SymbolGlyph($r('sys.symbol.lock_shield'))
            .fontSize(15)
            .fontColor([
              !this.cfBusy
                ? GeneratedDesignTokens.semanticColor('warning', this.isDark)
                : mpSecondaryText(this.isDark)
            ])
        }
        Text('Cloudflare')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(!this.cfBusy ? mpPrimaryText(this.isDark) : mpSecondaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .justifyContent(FlexAlign.Center)
      .padding({ left: 12, right: 12 })
    }
    .width('100%')
    .height(46)
    .borderRadius(23)
    .backgroundColor(
      HarmonyAppearanceStore.withAlpha(
        GeneratedDesignTokens.semanticColor('warning', this.isDark),
        this.isDark ? '2E' : '20'
      )
    )
    .border({
      width: 0.85,
      color: HarmonyAppearanceStore.withAlpha(
        GeneratedDesignTokens.semanticColor('warning', this.isDark),
        !this.cfBusy ? (this.isDark ? '70' : '5C') : '33'
      ),
      radius: 23
    })
    .enabled(!this.cfBusy && this.address.trim().length > 0)
    .onClick(() => {
      if (!this.cfBusy) {
        this.authenticateCloudflareAccess();
      }
    })
  }

  @Builder
  connectFormBodyBuilder() {
    Column({ space: 0 }) {
      if (this.errorText || this.cfStatusText) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.lock_shield'))
            .fontSize(15)
            .fontColor([
              this.errorText
                ? GeneratedDesignTokens.semanticColor('danger', this.isDark)
                : GeneratedDesignTokens.semanticColor('success', this.isDark)
            ])
          Text(harmonyText(
            this.pendingLocale || this.locale,
            this.getUIContext(),
            this.errorText || this.cfStatusText
          ))
            .fontSize(12)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .margin({ bottom: 16 })
        .borderRadius(14)
        .backgroundColor(
          HarmonyAppearanceStore.withAlpha(
            this.errorText
              ? GeneratedDesignTokens.semanticColor('danger', this.isDark)
              : GeneratedDesignTokens.semanticColor('success', this.isDark),
            this.isDark ? '24' : '18'
          )
        )
        .border({
          width: 0.7,
          color: HarmonyAppearanceStore.withAlpha(
            this.errorText
              ? GeneratedDesignTokens.semanticColor('danger', this.isDark)
              : GeneratedDesignTokens.semanticColor('success', this.isDark),
            this.isDark ? '5A' : '42'
          ),
          radius: 14
        })
      }

      CinematicPanel({ panelPadding: 0, cornerRadius: 22 }) {
        Column({ space: 0 }) {
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.link'))
              .fontSize(18)
              .fontColor([mpSecondaryText(this.isDark)])
            TextInput({ placeholder: harmonyText(this.pendingLocale || this.locale, this.getUIContext(), 'MoviePilot 服务地址'), text: this.address })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
              .fontSize(16)
              .fontColor(mpPrimaryText(this.isDark))
              .placeholderColor(mpSecondaryText(this.isDark))
              .backgroundColor(Color.Transparent)
              .padding({ left: 0, right: 0 })
              .layoutWeight(1)
              .onChange((val: string) => {
                this.address = val;
                this.errorText = '';
                this.cfStatusText = '';
              })
              .onSubmit(() => this.tryConnect())

            if (this.address.length > 0) {
              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(14)
                  .fontColor([mpSecondaryText(this.isDark)])
              }
              .width(34)
              .height(34)
              .backgroundColor(Color.Transparent)
              .accessibilityText(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '清除地址'))
              .onClick(() => {
                this.address = '';
                this.errorText = '';
                this.cfStatusText = '';
              })
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 56 })
          .padding({ left: 18, right: 14, top: 4, bottom: 4 })

          Divider().color(HarmonyThemeColors.divider(this.isDark)).margin({ left: 18, right: 18 })

          Row({ space: 8 }) {
            Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '快捷前缀')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
            NativeAdaptivePill({
              title: 'https://',
              selected: this.address.startsWith('https://'),
              onTap: () => { this.address = 'https://' + this.address.replace(/^https?:\/\//, ''); }
            })
            NativeAdaptivePill({
              title: 'http://',
              selected: this.address.startsWith('http://'),
              onTap: () => { this.address = 'http://' + this.address.replace(/^https?:\/\//, ''); }
            })
          }
          .width('100%')
          .padding({ left: 18, right: 18, top: 10, bottom: 10 })

          Divider().color(HarmonyThemeColors.divider(this.isDark)).margin({ left: 18, right: 18 })

          Row() {
            Column({ space: 2 }) {
              Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '信任自签名 HTTPS 证书'))
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(mpPrimaryText(this.isDark))
              Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '局域网 NAS 自签证书无法通过系统校验时开启'))
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .padding({ right: 8 })

            Toggle({ type: ToggleType.Switch, isOn: this.allowSelfSigned })
              .selectedColor(this.accentHex)
              .onChange((v: boolean) => {
                this.allowSelfSigned = v;
                MoviePilotRepository.shared().transport.setAllowSelfSigned(v);
              })
          }
          .width('100%')
          .padding({ left: 18, right: 16, top: 10, bottom: 10 })
        }
      }

      Button(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '连接'))
        .width('100%')
        .height(this.isShortLandscape() ? 46 : 52)
        .borderRadius(this.isShortLandscape() ? 23 : 26)
        .margin({ top: this.isShortLandscape() ? 16 : 22 })
        .backgroundColor(this.address.trim().length > 0 ? this.accentHex : (this.isDark ? '#1FFFFFFF' : '#14000000'))
        .fontColor(this.address.trim().length > 0 ? Color.White : (this.isDark ? '#6E7789' : '#9AA1AE'))
        .enabled(this.address.trim().length > 0)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .onClick(() => this.tryConnect())

      if (this.address.trim().length > 0) {
        Column({ space: 10 }) {
          this.connectionCloudflareButtonBuilder()

          if (this.cfAuthorized && !this.cfBusy) {
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.checkmark_shield'))
                .fontSize(16)
                .fontColor([GeneratedDesignTokens.semanticColor('success', this.isDark)])
              Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), 'Cloudflare Access 已授权'))
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(GeneratedDesignTokens.semanticColor('success', this.isDark))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '清除'))
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(GeneratedDesignTokens.semanticColor('danger', this.isDark))
                .padding({ left: 8, right: 4, top: 4, bottom: 4 })
                .onClick(() => this.clearCloudflareAccess())
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 9, bottom: 9 })
            .borderRadius(14)
            .backgroundColor(GeneratedDesignTokens.semanticColor('chipFill', this.isDark))
            .border({ width: 0.7, color: GeneratedDesignTokens.semanticColor('chipBorder', this.isDark), radius: 14 })
          }
        }
        .width('100%')
        .margin({ top: 12 })
      }

      Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '支持 HTTPS、局域网地址和部署子路径。'))
        .fontSize(12)
        .fontColor(HarmonyThemeColors.mutedText(this.isDark))
        .textAlign(TextAlign.Center)
        .width('100%')
        .margin({ top: 14 })

      if (this.savedServers.length > 0) {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '已保存的服务'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpSecondaryText(this.isDark))
            Text(`${this.savedServers.length}`)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpSecondaryText(this.isDark))
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .borderRadius(10)
              .backgroundColor(GeneratedDesignTokens.semanticColor('chipFill', this.isDark))
          }
          .width('100%')
          .padding({ left: 4, bottom: 2 })

          ForEach(this.savedServers, (entry: SavedServerEntry) => {
            CinematicPanel({ panelPadding: 13, cornerRadius: 18, interactive: true }) {
              Row({ space: 12 }) {
                Stack({ alignContent: Alignment.Center }) {
                  SymbolGlyph($r('sys.symbol.link'))
                    .fontSize(16)
                    .fontColor([this.accentHex])
                }
                .width(36)
                .height(36)
                .borderRadius(10)
                .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2E' : '1E'))

                Column({ space: 2 }) {
                  Text(entry.name)
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(entry.url)
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                .onClick(() => {
                  const selfSigned = Boolean(entry.allowSelfSigned);
                  this.allowSelfSigned = selfSigned;
                  MoviePilotRepository.shared().transport.setAllowSelfSigned(selfSigned);
                  this.onSelectSaved(entry);
                })

                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.trash'))
                    .fontSize(15)
                    .fontColor(['#E84855'])
                }
                .width(34)
                .height(34)
                .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                .accessibilityText(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '删除服务 %@', entry.name))
                .onClick(() => this.onDeleteSaved(entry))

                SymbolGlyph($r('sys.symbol.chevron_forward'))
                  .fontSize(14)
                  .fontColor([mpSecondaryText(this.isDark)])
                  .onClick(() => {
                    const selfSigned = Boolean(entry.allowSelfSigned);
                    this.allowSelfSigned = selfSigned;
                    MoviePilotRepository.shared().transport.setAllowSelfSigned(selfSigned);
                    this.onSelectSaved(entry);
                  })
              }
              .width('100%')
            }
          }, (entry: SavedServerEntry) => `${entry.url}_${entry.lastUsedMs}`)
        }
        .width('100%')
        .margin({ top: this.isShortLandscape() ? 18 : 26 })
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: 440 })
  }

  build() {
    Column() {
      // 固定贴顶导航栏（动态适配状态栏与左右挖孔安全区，支持切换服务态返回）
      Row() {
        if (this.canGoBack) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.chevron_backward'))
              .fontSize(14)
              .fontColor([mpPrimaryText(this.isDark)])
            Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '返回'))
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
          }
          .width(64)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .borderRadius(17)
          .attributeModifier(new HarmonySurfaceModifier(this.isDark, 'pill', 17, this.accentHex, true, this.dynamicLight))
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '返回上一页'))
          .onClick(() => this.onBack())
        } else {
          Blank().width(64)
        }

        if (this.isShortLandscape()) {
          Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '连接服务'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
        } else {
          Blank().layoutWeight(1)
        }

        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.worldclock'))
            .fontSize(13)
            .fontColor([mpPrimaryText(this.isDark)])
          Text(harmonyLocaleOption(this.pendingLocale || this.locale).shortLabel)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(mpPrimaryText(this.isDark))
        }
        .width(64)
        .height(34)
        .justifyContent(FlexAlign.Center)
        .borderRadius(17)
        .attributeModifier(new HarmonySurfaceModifier(this.isDark, 'pill', 17, this.accentHex, true, this.dynamicLight))
        .onClick(() => { this.showLangSheet = true; })
      }
      .width('100%')
      .padding({
        left: 16 + this.safeLeftVp,
        right: 16 + this.safeRightVp,
        top: Math.max(10, this.safeTopVp + 4),
        bottom: this.isShortLandscape() ? 4 : 8
      })

      if (this.isShortLandscape()) {
        Row({ space: 24 }) {
          Column({ space: 8 }) {
            Image($r('app.media.launchmark'))
              .width(66)
              .height(66)
            Text('MoviePilot')
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
            Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '你的媒体世界，随时连接。'))
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
              .textAlign(TextAlign.Center)
          }
          .width(228)
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)

          Scroll() {
            Column({ space: 18 }) {
              this.connectFormBodyBuilder()
              this.connectionDeviceSmbPillBuilder()
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({ top: 6, bottom: Math.max(20, this.safeBottomVp + 12) })
          }
          .scrollBar(BarState.Off)
          .layoutWeight(1)
          .height('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 20 + this.safeLeftVp, right: 20 + this.safeRightVp })
      } else {
        Scroll() {
          Column({ space: 0 }) {
            Column({ space: 10 }) {
              Row({ space: 13 }) {
                Image($r('app.media.launchmark'))
                  .width(44)
                  .height(44)

                Column({ space: 2 }) {
                  Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '连接服务'))
                    .fontSize(26)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpPrimaryText(this.isDark))
                  Text('MoviePilot')
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpSecondaryText(this.isDark))
                }
                .alignItems(HorizontalAlign.Start)
              }

              Text(harmonyText(this.pendingLocale || this.locale, this.getUIContext(), '你的媒体世界，随时连接。'))
                .fontSize(14)
                .fontColor(mpSecondaryText(this.isDark))
            }
            .width('100%')
            .constraintSize({ maxWidth: 440 })
            .alignItems(HorizontalAlign.Start)
            .margin({
              top: this.savedServers.length === 0 ? Math.max(28, Math.round(this.windowHeightVp * 0.05)) : 10,
              bottom: 24
            })

            this.connectFormBodyBuilder()

            Column() {
              this.connectionDeviceSmbPillBuilder()
            }
            .margin({ top: this.savedServers.length === 0 ? Math.max(40, Math.round(this.windowHeightVp * 0.08)) : 24 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .padding({
            left: 22 + this.safeLeftVp,
            right: 22 + this.safeRightVp,
            bottom: Math.max(28, this.safeBottomVp + 18)
          })
        }
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .width('100%')
      }

      Blank().width(0).height(0).bindSheet($$this.showLangSheet, this.connectionLanguageSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: (this.windowHeightVp > 0 && this.windowHeightVp < 500)
          ? [SheetSize.LARGE]
          : [SheetSize.FIT_CONTENT, SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_THIN,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
    .width('100%')
    .height('100%')
  }

  private tryConnect(): void {
    try {
      const normalized = RustCoreBridge.normalizeServerAddress(this.address);
      MoviePilotRepository.shared().transport.setAllowSelfSigned(this.allowSelfSigned);
      CloudflareAccessOAuthManager.shared().hydrateOrigin(normalized).catch(() => {});
      this.onConnectSuccess(normalized, this.allowSelfSigned);
    } catch (e) {
      this.errorText = (e as Error).message;
    }
  }

  private async authenticateCloudflareAccess(): Promise<void> {
    this.cfBusy = true;
    this.errorText = '';
    this.cfStatusText = '';
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      await CloudflareAccessOAuthManager.shared().authenticate(
        this.address,
        this.allowSelfSigned,
        (authorizeUrl: string) => {
          const want: Want = {
            action: 'ohos.want.action.viewData',
            entities: ['entity.system.browsable'],
            uri: authorizeUrl
          };
          ctx.startAbility(want).catch(() => {});
        }
      );
      this.cfAuthorized = true;
      this.cfStatusText = 'Cloudflare Access 认证成功';
      this.tryConnect();
    } catch (e) {
      this.errorText = (e as Error).message || 'Cloudflare Access 认证失败';
    }
    this.cfBusy = false;
  }

  private async clearCloudflareAccess(): Promise<void> {
    await CloudflareAccessOAuthManager.shared().clearSession(this.address);
    this.cfAuthorized = false;
    this.cfStatusText = '已清除 Cloudflare Access 授权';
  }
}

/**
 * 鸿蒙账号密码 / OTP 登录页面（固定贴顶导航栏对齐 iOS `native-v2-02-login.jpg` + 浅色高对比服务器胶囊 + 密码显隐切换 + HUKS 安全记住密码）。
 */
@Component
export struct HarmonyLoginPage {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_ALLOW_SELF_SIGNED) allowSelfSigned: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) safeTopVp: number = 38;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP) safeBottomVp: number = 16;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP) safeLeftVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP) safeRightVp: number = 0;
  @Prop @Watch('onServerUrlChanged') serverUrl: string = '';
  @State private username: string = '';
  @State private password: string = '';
  @State private showPassword: boolean = false;
  @State private otpCode: string = '';
  @State private showOtp: boolean = false;
  @State private keepLogin: boolean = true;
  @State private rememberCreds: boolean = false;
  @State private showLangSheet: boolean = false;
  @State private notice: string = '';
  @State private isError: boolean = false;
  @State private loading: boolean = false;
  @State private passkeySupported: boolean = false;
  @State private passkeyLoading: boolean = false;
  private passkeyAttempt: number = 0;
  @State private cfBusy: boolean = false;
  @State private cfAuthorized: boolean = false;
  @State private cfChallengeDetected: boolean = false;
  onSwitchServer: () => void = () => {};
  onOpenDeviceSmb: () => void = () => {};
  onLoginSuccess: (result: MpLoginResult) => void = () => {};

  /** 页面进入时恢复当前实例凭据与可用的登录方式。 */
  aboutToAppear(): void {
    this.hydrateSavedCredentials();
  }

  /** 离开登录页时销毁认证页并作废尚未完成的事务。 */
  aboutToDisappear(): void {
    this.cancelPasskeyAuthentication();
  }

  /** 切换实例后取消旧认证，防止迟到响应再次打开窗口或串用会话。 */
  onServerUrlChanged(): void {
    this.cancelPasskeyAuthentication();
    this.passkeySupported = false;
    this.username = ''; this.password = ''; this.otpCode = ''; this.showOtp = false;
    this.rememberCreds = false; this.notice = ''; this.isError = false;
    this.cfChallengeDetected = false;
    this.hydrateSavedCredentials();
  }

  /** 凭据补读绑定页面代次；输入、离页或换实例后旧结果不得预填。 */
  private async hydrateSavedCredentials(): Promise<void> {
    if (!this.serverUrl) { return; }
    const targetUrl = this.serverUrl;
    const attempt = this.passkeyAttempt;
    const valid = (): boolean => this.passkeyAttempt === attempt && this.serverUrl === targetUrl;
    MoviePilotRepository.shared().transport.setAllowSelfSigned(this.allowSelfSigned);
    MoviePilotRepository.shared().probeNativePasskeyEnabled(targetUrl).then((enabled: boolean) => {
      if (valid()) { this.passkeySupported = NativePasskeyAuthenticator.isSupported() && enabled; }
    }).catch(() => {});
    try {
      await CloudflareAccessOAuthManager.shared().hydrateOrigin(targetUrl);
      if (!valid()) { return; }
      this.cfAuthorized = CloudflareAccessOAuthManager.shared().hasSession(targetUrl);
      const cred = await NativeHuksStore.shared().loadCredentials(targetUrl);
      if (!valid()) { return; }
      if (cred) {
        this.username = cred.username; this.password = cred.password; this.rememberCreds = true;
      }
    } catch { /* 恢复失败保留用户当前输入，不显示旧实例凭据。 */ }
  }

  /** 密码与 OTP 使用同一可撤销尝试及不可变表单，成功落盘后才交给根页面。 */
  private async submitLogin(): Promise<void> {
    if (this.loading || this.passkeyLoading) { return; }
    if (!this.username.trim() || !this.password) {
      this.notice = '请输入用户名和密码'; this.isError = true; return;
    }
    this.cancelPasskeyAuthentication();
    const attempt = this.passkeyAttempt;
    const serverUrl = this.serverUrl;
    const username = this.username.trim(); const password = this.password; const otp = this.otpCode;
    const remember = this.rememberCreds; const keepLogin = this.keepLogin; const selfSigned = this.allowSelfSigned;
    const valid = (): boolean => this.passkeyAttempt === attempt && this.serverUrl === serverUrl;
    this.loading = true; this.isError = false;
    try {
      const repo = MoviePilotRepository.shared();
      repo.transport.setAllowSelfSigned(selfSigned);
      const result = await repo.login(serverUrl, username, password, otp, valid);
      if (!valid() || result.canceled) { return; }
      if (result.success) {
        await repo.commitLogin(result, keepLogin, selfSigned,
          { username: username, password: password }, remember, valid, (): void => {
            if (valid() && repo.isCommittedLogin(result)) { this.onLoginSuccess(result); }
          });
      } else {
        this.showOtp = result.requiresOtp || this.showOtp;
        this.cfChallengeDetected = result.message.includes('Cloudflare Access');
        this.notice = result.message || '登录失败'; this.isError = true;
      }
    } catch (error) {
      if (!valid()) { return; }
      const message = (error as Error).message || '';
      this.notice = message.includes('保存') || message.includes('存储') ? message : '网络请求失败，请检查服务地址或局域网连通性';
      this.isError = true;
    } finally { if (valid()) { this.loading = false; } }
  }

  /** 系统通行密钥与密码共用页面和持久化归属，系统结果本身不会提前激活会话。 */
  private async submitPasskeyLogin(): Promise<void> {
    if (!this.serverUrl || this.loading || this.passkeyLoading || this.cfBusy) { return; }
    this.cancelPasskeyAuthentication();
    const attempt = this.passkeyAttempt; const serverUrl = this.serverUrl; const username = this.username;
    const keepLogin = this.keepLogin; const selfSigned = this.allowSelfSigned;
    const valid = (): boolean => this.passkeyAttempt === attempt && this.serverUrl === serverUrl;
    this.passkeyLoading = true; this.isError = false;
    try {
      const repo = MoviePilotRepository.shared();
      repo.transport.setAllowSelfSigned(selfSigned);
      const context = getContext(this) as common.UIAbilityContext;
      const result = await repo.loginWithNativePasskey(serverUrl, username,
        (optionsJson: string) => NativePasskeyAuthenticator.authenticate(context, optionsJson), valid);
      if (!valid() || result.canceled) { return; }
      if (result.success) {
        await repo.commitLogin(result, keepLogin, selfSigned, null, null, valid, (): void => {
          if (valid() && repo.isCommittedLogin(result)) { this.onLoginSuccess(result); }
        });
      } else {
        this.cfChallengeDetected = result.message.includes('Cloudflare Access');
        this.notice = result.message || '未能完成通行密钥验证，请重新尝试。'; this.isError = true;
      }
    } catch (error) {
      if (!valid()) { return; }
      const message = (error as Error).message || '';
      this.notice = message.includes('保存') || message.includes('存储') ? message : '未能完成通行密钥验证，请重新尝试。';
      this.isError = true;
    } finally { if (valid()) { this.passkeyLoading = false; } }
  }

  /** 关闭记忆立即清除当前实例密码，迟到失败只反馈给原页面与原选择。 */
  private updateRememberCredentials(value: boolean): void {
    this.cancelPasskeyAuthentication();
    this.rememberCreds = value;
    if (value) { return; }
    const serverUrl = this.serverUrl; const attempt = this.passkeyAttempt;
    NativeHuksStore.shared().clearCredentials(serverUrl).catch(() => {
      if (serverUrl !== this.serverUrl || attempt !== this.passkeyAttempt) { return; }
      this.notice = '无法清除已记住的密码，请重试'; this.isError = true;
    });
  }

  /** 任何身份输入变化、离页或切换都同步撤销网络结果及挂起的安全存储提交。 */
  private cancelPasskeyAuthentication(): void {
    this.passkeyAttempt++;
    MoviePilotRepository.shared().cancelLoginAttempt();
    this.passkeyLoading = false; this.loading = false; this.cfBusy = false;
  }

  /** 在短横屏中压缩表单留白。 */
  private isShortLandscape(): boolean {
    return HarmonyAdaptiveLayout.isShortLandscape(this.windowWidthVp, this.windowHeightVp);
  }

  /** 沿用原生弹窗，选择后更新当前服务的语言。 */
  @Builder
  languageSheetBuilder() {
    HarmonyLanguageSelection({
      locale: this.locale,
      onCancel: () => { this.showLangSheet = false; },
      onSelect: (code: string) => {
        HarmonyAppearanceStore.selectLanguage(code, RustCoreBridge.normalizeServerAddress(this.serverUrl));
        NativeHuksStore.shared().saveAppearanceJson(HarmonyAppearanceStore.exportSnapshot()).catch(() => {});
        this.showLangSheet = false;
      }
    })
  }

  /** 判断当前窗口是否为紧凑高度竖屏。 */
  private isCompactHeight(): boolean {
    return this.windowHeightVp > 0 && this.windowHeightVp < 720;
  }

  /** 解析实例地址中的主机与显式端口，便于快速辨认多套本地或内网服务。 */
  private serverHostDisplay(): string {
    const raw = this.serverUrl.trim();
    if (!raw) {
      return '';
    }
    const stripped = raw.replace(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, '');
    const slashIndex = stripped.indexOf('/');
    const authority = slashIndex >= 0 ? stripped.slice(0, slashIndex) : stripped;
    return authority || raw;
  }

  /** 判断当前实例地址是否使用 HTTPS 协议。 */
  private isHttpsServer(): boolean {
    return this.serverUrl.trim().toLowerCase().startsWith('https://');
  }

  /** 返回当前实例的协议徽标文案。 */
  private serverSchemeBadge(): string {
    return this.isHttpsServer() ? 'HTTPS' : 'HTTP';
  }

  /** 根据认证与网关状态返回实例状态色。 */
  private serverStatusTint(): string {
    if (this.cfChallengeDetected) {
      return GeneratedDesignTokens.semanticColor('warning', this.isDark);
    }
    if (this.loading || this.passkeyLoading || this.cfBusy) {
      return this.accentHex;
    }
    return GeneratedDesignTokens.semanticColor('success', this.isDark);
  }

  /** 登录页顶部全出血影院微光穹顶：自然延伸至状态栏与悬浮导航栏后方并平滑融底。 */
  @Builder
  private loginHeroAmbientBackdropBuilder(compact: boolean) {
    Stack({ alignContent: Alignment.Top }) {
      Column()
        .width('100%')
        .height(compact ? 236 : 300)
        .radialGradient({
          center: ['50%', '22%'],
          radius: compact ? 200 : 260,
          colors: [
            [HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '3D' : '29'), 0.0],
            [HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '17' : '10'), 0.48],
            ['#00000000', 1.0]
          ]
        })

      Column()
        .width('100%')
        .height(compact ? 150 : 196)
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [
            [
              this.isDark
                ? HarmonyAppearanceStore.withAlpha(this.accentHex, '10')
                : '#3DFFFFFF',
              0.0
            ],
            ['#00000000', 1.0]
          ]
        })
    }
    .width('100%')
    .hitTestBehavior(HitTestMode.None)
  }

  /** 登录页上半区影院光圈品牌舞台：以 2.39:1 取景器角标、同心光学细环与磨砂徽章承托品牌重心。 */
  @Builder
  private loginHeroStageBuilder(compact: boolean) {
    Stack({ alignContent: Alignment.Center }) {
      // 横向渐隐光学地平线
      Row()
        .width('84%')
        .height(0.75)
        .offset({ y: compact ? -14 : -18 })
        .linearGradient({
          direction: GradientDirection.Right,
          colors: [
            ['#00000000', 0.0],
            [this.isDark ? '#17FFFFFF' : '#12000000', 0.25],
            [HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '38' : '29'), 0.5],
            [this.isDark ? '#17FFFFFF' : '#12000000', 0.75],
            ['#00000000', 1.0]
          ]
        })

      // 外同心光圈细环
      Column()
        .width(compact ? 132 : 160)
        .height(compact ? 132 : 160)
        .borderRadius(compact ? 66 : 80)
        .backgroundColor(Color.Transparent)
        .border({
          width: 0.65,
          color: this.isDark ? '#14FFFFFF' : '#0F000000',
          radius: compact ? 66 : 80
        })
        .offset({ y: compact ? -14 : -18 })

      // 内同心光圈细环
      Column()
        .width(compact ? 96 : 116)
        .height(compact ? 96 : 116)
        .borderRadius(compact ? 48 : 58)
        .backgroundColor(Color.Transparent)
        .border({
          width: 0.75,
          color: HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '38' : '29'),
          radius: compact ? 48 : 58
        })
        .offset({ y: compact ? -14 : -18 })

      // 2.39:1 影院取景器四角括号
      Stack() {
        Row()
          .width(compact ? 12 : 14)
          .height(compact ? 12 : 14)
          .border({
            width: { top: 1.2, left: 1.2 },
            color: this.isDark ? '#26FFFFFF' : '#1C000000'
          })
          .position({ x: 6, y: 6 })
        Row()
          .width(compact ? 12 : 14)
          .height(compact ? 12 : 14)
          .border({
            width: { top: 1.2, right: 1.2 },
            color: this.isDark ? '#26FFFFFF' : '#1C000000'
          })
          .position({ x: '100%', y: 6 })
          .markAnchor({ x: compact ? 18 : 20, y: 0 })
        Row()
          .width(compact ? 12 : 14)
          .height(compact ? 12 : 14)
          .border({
            width: { bottom: 1.2, left: 1.2 },
            color: this.isDark ? '#26FFFFFF' : '#1C000000'
          })
          .position({ x: 6, y: '100%' })
          .markAnchor({ x: 0, y: compact ? 18 : 20 })
        Row()
          .width(compact ? 12 : 14)
          .height(compact ? 12 : 14)
          .border({
            width: { bottom: 1.2, right: 1.2 },
            color: this.isDark ? '#26FFFFFF' : '#1C000000'
          })
          .position({ x: '100%', y: '100%' })
          .markAnchor({ x: compact ? 18 : 20, y: compact ? 18 : 20 })
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)

      Column({ space: compact ? 10 : 13 }) {
        Stack({ alignContent: Alignment.Center }) {
          Image($r('app.media.launchmark'))
            .width(compact ? 38 : 46)
            .height(compact ? 38 : 46)
            .objectFit(ImageFit.Contain)
        }
        .width(compact ? 64 : 76)
        .height(compact ? 64 : 76)
        .borderRadius(compact ? 18 : 22)
        .linearGradient({
          direction: GradientDirection.RightBottom,
          colors: this.isDark
            ? [
                [HarmonyAppearanceStore.withAlpha(this.accentHex, '38'), 0.0],
                ['#52000000', 1.0]
              ]
            : [
                ['#F0FFFFFF', 0.0],
                ['#C7FFFFFF', 1.0]
              ]
        })
        .border({
          width: 0.9,
          color: this.isDark
            ? '#42FFFFFF'
            : HarmonyAppearanceStore.withAlpha(this.accentHex, '3D'),
          radius: compact ? 18 : 22
        })
        .shadow({
          radius: compact ? 14 : 20,
          color: this.isDark
            ? '#52000000'
            : HarmonyAppearanceStore.withAlpha(this.accentHex, '29'),
          offsetX: 0,
          offsetY: 8
        })

        Column({ space: 4 }) {
          Text('MoviePilot')
            .fontSize(compact ? 22 : 26)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))

          Text(harmonyText(this.locale, this.getUIContext(), '你的媒体世界，随时连接。'))
            .fontSize(13)
            .fontColor(mpSecondaryText(this.isDark))
            .textAlign(TextAlign.Center)
        }
        .alignItems(HorizontalAlign.Center)
      }
      .alignItems(HorizontalAlign.Center)
      .padding({ left: 18, right: 18, top: compact ? 12 : 16, bottom: compact ? 12 : 16 })
    }
    .width('100%')
    .constraintSize({ maxWidth: 440, minHeight: compact ? 164 : 204 })
  }

  /** 全宽实例身份切换栏：展示目标主机、协议徽标与完整地址，点击直接返回连接页切换实例。 */
  @Builder
  serverInstanceCardBuilder() {
    CinematicPanel({ panelPadding: 0, cornerRadius: 18, interactive: true }) {
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          Stack({ alignContent: Alignment.Center }) {
            if (this.loading || this.passkeyLoading || this.cfBusy) {
              LoadingProgress()
                .width(16)
                .height(16)
                .color(this.serverStatusTint())
            } else {
              SymbolGlyph($r('sys.symbol.link'))
                .fontSize(16)
                .fontColor([this.serverStatusTint()])
            }
          }
          .width(36)
          .height(36)
          .borderRadius(10)
          .backgroundColor(HarmonyAppearanceStore.withAlpha(this.serverStatusTint(), this.isDark ? '2E' : '1E'))

          Column()
            .width(9)
            .height(9)
            .borderRadius(4.5)
            .backgroundColor(this.serverStatusTint())
            .border({
              width: 1.5,
              color: this.isDark ? '#B8000000' : '#FFFFFFFF',
              radius: 4.5
            })
            .offset({ x: 1, y: 1 })
        }
        .width(36)
        .height(36)

        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(this.serverHostDisplay())
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 190 })

            Text(this.serverSchemeBadge())
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(
                this.isHttpsServer()
                  ? GeneratedDesignTokens.semanticColor('success', this.isDark)
                  : mpSecondaryText(this.isDark)
              )
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .backgroundColor(
                this.isHttpsServer()
                  ? HarmonyAppearanceStore.withAlpha(
                      GeneratedDesignTokens.semanticColor('success', this.isDark),
                      this.isDark ? '2E' : '1E'
                    )
                  : GeneratedDesignTokens.semanticColor('chipFill', this.isDark)
              )
          }
          .alignItems(VerticalAlign.Center)

          Text(this.serverUrl)
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(12)
            .fontColor([mpSecondaryText(this.isDark)])
          Text(harmonyText(this.locale, this.getUIContext(), '切换'))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(mpSecondaryText(this.isDark))
        }
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(14)
        .backgroundColor(GeneratedDesignTokens.semanticColor('chipFill', this.isDark))
        .border({ width: 0.6, color: GeneratedDesignTokens.semanticColor('chipBorder', this.isDark), radius: 14 })
      }
      .width('100%')
      .constraintSize({ minHeight: 56 })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)
      .accessibilityText(harmonyText(this.locale, this.getUIContext(), '切换服务地址'))
      .onClick(() => { this.cancelPasskeyAuthentication(); this.onSwitchServer(); })
    }
  }

  /** 登录页单屏状态提示条，仅在报错、成功回执或需要输入 OTP 时出现。 */
  private activeNoticeText(): string {
    if (this.notice.trim().length > 0) {
      return harmonyText(this.locale, this.getUIContext(), this.notice);
    }
    if (this.showOtp) {
      return harmonyText(this.locale, this.getUIContext(), '请输入验证器当前显示的 6 位验证码，即将过期时请等待刷新。');
    }
    return '';
  }

  /** 返回当前状态提示条对应的语义强调色。 */
  private activeNoticeTint(): string {
    if (this.isError) {
      return GeneratedDesignTokens.semanticColor('danger', this.isDark);
    }
    if (this.notice.includes('成功')) {
      return GeneratedDesignTokens.semanticColor('success', this.isDark);
    }
    return this.accentHex;
  }

  /** 登录页行内紧凑偏好复选区，替代占整张卡片的两行独立开关。 */
  @Builder
  private loginPreferenceStripBuilder() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      Row({ space: 8 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.keepLogin) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(12)
              .fontColor([Color.White])
          }
        }
        .width(20)
        .height(20)
        .borderRadius(6)
        .backgroundColor(this.keepLogin ? this.accentHex : Color.Transparent)
        .border({
          width: this.keepLogin ? 0 : 1.4,
          color: this.keepLogin ? this.accentHex : HarmonyThemeColors.mutedText(this.isDark),
          radius: 6
        })

        Text(harmonyText(this.locale, this.getUIContext(), '保持登录'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpPrimaryText(this.isDark))
      }
      .height(44)
      .padding({ left: 6, right: 22 })
      .onClick(() => {
        this.cancelPasskeyAuthentication();
        this.keepLogin = !this.keepLogin;
      })

      Row({ space: 8 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.rememberCreds) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(12)
              .fontColor([Color.White])
          }
        }
        .width(20)
        .height(20)
        .borderRadius(6)
        .backgroundColor(this.rememberCreds ? this.accentHex : Color.Transparent)
        .border({
          width: this.rememberCreds ? 0 : 1.4,
          color: this.rememberCreds ? this.accentHex : HarmonyThemeColors.mutedText(this.isDark),
          radius: 6
        })

        Text(harmonyText(this.locale, this.getUIContext(), '记住账号密码'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpPrimaryText(this.isDark))
      }
      .height(44)
      .padding({ left: 4, right: 8 })
      .onClick(() => {
        this.updateRememberCredentials(!this.rememberCreds);
      })
    }
    .width('100%')
  }

  /** 登录页单行 Cloudflare Access 状态条，仅在已授权、认证中或收到网关质询时展示。 */
  @Builder
  private compactCloudflareStripBuilder() {
    Row({ space: 8 }) {
      if (this.cfBusy) {
        LoadingProgress()
          .width(15)
          .height(15)
          .color(GeneratedDesignTokens.semanticColor('warning', this.isDark))
      } else {
        SymbolGlyph($r(this.cfAuthorized ? 'sys.symbol.checkmark_shield' : 'sys.symbol.lock_shield'))
          .fontSize(16)
          .fontColor([
            this.cfAuthorized
              ? GeneratedDesignTokens.semanticColor('success', this.isDark)
              : GeneratedDesignTokens.semanticColor('warning', this.isDark)
          ])
      }

      Text(harmonyText(
        this.locale,
        this.getUIContext(),
        this.cfBusy
          ? '正在进行 Cloudflare Access 认证…'
          : (this.cfAuthorized ? 'Cloudflare Access 已授权' : '当前服务要求 Cloudflare Access 授权')
      ))
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(
          this.cfAuthorized
            ? GeneratedDesignTokens.semanticColor('success', this.isDark)
            : mpSecondaryText(this.isDark)
        )
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      if (this.cfAuthorized && !this.cfBusy) {
        Text(harmonyText(this.locale, this.getUIContext(), '清除'))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(GeneratedDesignTokens.semanticColor('danger', this.isDark))
          .padding({ left: 8, right: 4, top: 4, bottom: 4 })
          .onClick(() => this.clearCloudflareAccess())
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .borderRadius(14)
    .backgroundColor(GeneratedDesignTokens.semanticColor('chipFill', this.isDark))
    .border({ width: 0.7, color: GeneratedDesignTokens.semanticColor('chipBorder', this.isDark), radius: 14 })
  }

  /** 底部中性设备 SMB 入口胶囊，不附加语义彩底以弱化于主登录操作。 */
  @Builder
  private deviceSmbPillBuilder() {
    Button() {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.folder'))
          .fontSize(15)
          .fontColor([mpSecondaryText(this.isDark)])
        Text(harmonyText(this.locale, this.getUIContext(), '设备 SMB'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpPrimaryText(this.isDark))
        SymbolGlyph($r('sys.symbol.chevron_forward'))
          .fontSize(12)
          .fontColor([HarmonyThemeColors.mutedText(this.isDark)])
      }
      .justifyContent(FlexAlign.Center)
      .padding({ left: 16, right: 14 })
    }
    .height(44)
    .borderRadius(22)
    .backgroundColor(GeneratedDesignTokens.semanticColor('chipFill', this.isDark))
    .border({
      width: 0.7,
      color: GeneratedDesignTokens.semanticColor('chipBorder', this.isDark),
      radius: 22
    })
    .onClick(() => { this.onOpenDeviceSmb(); })
  }

  @Builder
  loginFormBodyBuilder() {
    Column({ space: 0 }) {
      if (this.activeNoticeText().length > 0) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.lock_shield'))
            .fontSize(15)
            .fontColor([this.activeNoticeTint()])
          Text(this.activeNoticeText())
            .fontSize(12)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .margin({ bottom: 16 })
        .borderRadius(14)
        .backgroundColor(HarmonyAppearanceStore.withAlpha(this.activeNoticeTint(), this.isDark ? '24' : '18'))
        .border({
          width: 0.7,
          color: HarmonyAppearanceStore.withAlpha(this.activeNoticeTint(), this.isDark ? '5A' : '42'),
          radius: 14
        })
      }

      CinematicPanel({ panelPadding: 0, cornerRadius: 22 }) {
        Column({ space: 0 }) {
          Row({ space: 12 }) {
            SymbolGlyph($r('sys.symbol.person_fill'))
              .fontSize(19)
              .fontColor([mpSecondaryText(this.isDark)])
            TextInput({ placeholder: harmonyText(this.locale, this.getUIContext(), '用户名'), text: this.username })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
              .fontSize(16)
              .fontColor(mpPrimaryText(this.isDark))
              .placeholderColor(mpSecondaryText(this.isDark))
              .backgroundColor(Color.Transparent)
              .padding({ left: 0, right: 0 })
              .layoutWeight(1)
              .onChange((v: string) => {
                this.cancelPasskeyAuthentication();
                if (v !== this.username) {
                  this.notice = '';
                  this.isError = false;
                }
                this.username = v;
              })
          }
          .width('100%')
          .constraintSize({ minHeight: 56 })
          .padding({ left: 18, right: 18, top: 4, bottom: 4 })

          Divider().color(HarmonyThemeColors.divider(this.isDark)).margin({ left: 18, right: 18 })

          Row({ space: 12 }) {
            SymbolGlyph($r('sys.symbol.lock_fill'))
              .fontSize(19)
              .fontColor([mpSecondaryText(this.isDark)])
            TextInput({ placeholder: harmonyText(this.locale, this.getUIContext(), '密码'), text: this.password })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
              .type(this.showPassword ? InputType.Normal : InputType.Password)
              .showPasswordIcon(false)
              .fontSize(16)
              .fontColor(mpPrimaryText(this.isDark))
              .placeholderColor(mpSecondaryText(this.isDark))
              .backgroundColor(Color.Transparent)
              .padding({ left: 0, right: 0 })
              .layoutWeight(1)
              .onChange((v: string) => {
                this.cancelPasskeyAuthentication();
                if (v !== this.password) {
                  this.notice = '';
                  this.isError = false;
                }
                this.password = v;
              })
              .onSubmit(() => this.submitLogin())

            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r(this.showPassword ? 'sys.symbol.eye_slash' : 'sys.symbol.eye'))
                .fontSize(19)
                .fontColor([mpSecondaryText(this.isDark)])
            }
            .width(40)
            .height(40)
            .backgroundColor(Color.Transparent)
            .accessibilityText(harmonyText(this.locale, this.getUIContext(), this.showPassword ? '隐藏密码' : '显示密码'))
            .onClick(() => { this.showPassword = !this.showPassword; })
          }
          .width('100%')
          .constraintSize({ minHeight: 56 })
          .padding({ left: 18, right: 12, top: 4, bottom: 4 })

          if (this.showOtp) {
            Divider().color(HarmonyThemeColors.divider(this.isDark)).margin({ left: 18, right: 18 })
            Row({ space: 12 }) {
              SymbolGlyph($r('sys.symbol.lock_shield'))
                .fontSize(19)
                .fontColor([this.accentHex])
              TextInput({ placeholder: harmonyText(this.locale, this.getUIContext(), '6 位动态验证码 (OTP)'), text: this.otpCode })
                .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
                .type(InputType.Number)
                .fontSize(16)
                .fontColor(mpPrimaryText(this.isDark))
                .placeholderColor(mpSecondaryText(this.isDark))
                .backgroundColor(Color.Transparent)
                .padding({ left: 0, right: 0 })
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.cancelPasskeyAuthentication();
                  this.otpCode = v;
                })
                .onSubmit(() => this.submitLogin())
            }
            .width('100%')
            .constraintSize({ minHeight: 56 })
            .padding({ left: 18, right: 18, top: 4, bottom: 4 })
          }
        }
      }

      Column() {
        this.loginPreferenceStripBuilder()
      }
      .width('100%')
      .margin({ top: 12 })

      Column() {
        this.primaryLoginButtonBuilder()
      }
      .width('100%')
      .margin({ top: this.isShortLandscape() ? 12 : 18 })

      if (this.passkeySupported || this.serverUrl.trim().length > 0) {
        Row({ space: 12 }) {
          if (this.passkeySupported) {
            this.passkeyButtonBuilder()
          }
          if (this.serverUrl.trim().length > 0) {
            this.cloudflareButtonBuilder()
          }
        }
        .width('100%')
        .margin({ top: 14 })
      }

      if (this.cfAuthorized || this.cfChallengeDetected || this.cfBusy) {
        Column() {
          this.compactCloudflareStripBuilder()
        }
        .width('100%')
        .margin({ top: 14 })
      }

      Text(harmonyText(this.locale, this.getUIContext(), '密码仅在本机加密安全保存，验证码不会保存。'))
        .fontSize(12)
        .fontColor(HarmonyThemeColors.mutedText(this.isDark))
        .textAlign(TextAlign.Center)
        .width('100%')
        .padding({ left: 8, right: 8 })
        .margin({ top: 16 })
    }
    .width('100%')
    .constraintSize({ maxWidth: 440 })
  }

  /** 登录主按钮在所有屏幕方向下保持独立完整宽度。 */
  @Builder
  private primaryLoginButtonBuilder() {
    Button() {
      Row({ space: 8 }) {
        if (this.loading) {
          LoadingProgress().width(18).height(18).color(Color.White)
        }
        Text(harmonyText(this.locale, this.getUIContext(), this.loading ? '正在登录...' : '登录'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(
            (this.username.trim().length > 0 && this.password.length > 0 && !this.loading && !this.passkeyLoading)
              ? Color.White
              : mpSecondaryText(this.isDark)
          )
      }
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height(this.isShortLandscape() ? 46 : 52)
    .borderRadius(this.isShortLandscape() ? 23 : 26)
    .backgroundColor(
      (this.username.trim().length > 0 && this.password.length > 0 && !this.loading && !this.passkeyLoading)
        ? this.accentHex
        : (this.isDark ? '#24FFFFFF' : '#16000000')
    )
    .enabled(!this.loading && !this.passkeyLoading && this.username.trim().length > 0 && this.password.length > 0)
    .onClick(() => this.submitLogin())
  }

  /** 通行密钥图标按钮按次级认证行的可用宽度自适应，使用主题强调色着色。 */
  @Builder
  private passkeyButtonBuilder() {
    Button() {
      Row({ space: 6 }) {
        if (this.passkeyLoading) {
          LoadingProgress().width(16).height(16).color(this.accentHex)
        } else {
          SymbolGlyph($r('sys.symbol.key'))
            .fontSize(15)
            .fontColor([(!this.loading && !this.cfBusy) ? this.accentHex : mpSecondaryText(this.isDark)])
        }
        Text(harmonyText(this.locale, this.getUIContext(), '通行密钥'))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor((!this.loading && !this.cfBusy) ? mpPrimaryText(this.isDark) : mpSecondaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .justifyContent(FlexAlign.Center)
      .padding({ left: 12, right: 12 })
    }
    .layoutWeight(1)
    .height(46)
    .borderRadius(23)
    .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2E' : '20'))
    .border({
      width: 0.85,
      color: HarmonyAppearanceStore.withAlpha(this.accentHex, (!this.loading && !this.cfBusy) ? (this.isDark ? '75' : '5C') : '33'),
      radius: 23
    })
    .enabled(!this.loading && !this.passkeyLoading && !this.cfBusy)
    .onClick(() => this.submitPasskeyLogin())
  }

  /** Cloudflare Access 图标按钮与通行密钥按钮按当前可用数量等宽排列，使用暖琥珀语义色区分。 */
  @Builder
  private cloudflareButtonBuilder() {
    Button() {
      Row({ space: 6 }) {
        if (this.cfBusy) {
          LoadingProgress().width(16).height(16).color(GeneratedDesignTokens.semanticColor('warning', this.isDark))
        } else {
          SymbolGlyph($r('sys.symbol.lock_shield'))
            .fontSize(15)
            .fontColor([
              (!this.loading && !this.passkeyLoading)
                ? GeneratedDesignTokens.semanticColor('warning', this.isDark)
                : mpSecondaryText(this.isDark)
            ])
        }
        Text('Cloudflare')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor((!this.loading && !this.passkeyLoading && !this.cfBusy) ? mpPrimaryText(this.isDark) : mpSecondaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .justifyContent(FlexAlign.Center)
      .padding({ left: 8, right: 8 })
    }
    .layoutWeight(1)
    .height(46)
    .borderRadius(23)
    .backgroundColor(
      HarmonyAppearanceStore.withAlpha(
        GeneratedDesignTokens.semanticColor('warning', this.isDark),
        this.isDark ? '2E' : '20'
      )
    )
    .border({
      width: 0.85,
      color: HarmonyAppearanceStore.withAlpha(
        GeneratedDesignTokens.semanticColor('warning', this.isDark),
        (!this.loading && !this.passkeyLoading && !this.cfBusy) ? (this.isDark ? '70' : '5C') : '33'
      ),
      radius: 23
    })
    .enabled(!this.loading && !this.passkeyLoading && !this.cfBusy && this.serverUrl.trim().length > 0)
    .onClick(() => this.authenticateCloudflareAccess())
  }

  /** 网关认证回调同样绑定原实例，离页后不再改写表单。 */
  private async authenticateCloudflareAccess(): Promise<void> {
    if (!this.serverUrl) { return; }
    const serverUrl = this.serverUrl; const attempt = this.passkeyAttempt;
    const valid = (): boolean => attempt === this.passkeyAttempt && serverUrl === this.serverUrl;
    this.cfBusy = true;
    this.isError = false;
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      await CloudflareAccessOAuthManager.shared().authenticate(
        serverUrl,
        this.allowSelfSigned,
        (authorizeUrl: string) => {
          const want: Want = {
            action: 'ohos.want.action.viewData',
            entities: ['entity.system.browsable'],
            uri: authorizeUrl
          };
          if (valid()) { ctx.startAbility(want).catch(() => {}); }
        }
      );
      if (!valid()) { return; }
      this.cfAuthorized = true;
      this.cfChallengeDetected = false;
      this.notice = 'Cloudflare Access 认证成功，请继续登录';
      this.isError = false;
      MoviePilotRepository.shared().probeNativePasskeyEnabled(this.serverUrl).then((enabled: boolean) => {
        if (valid()) { this.passkeySupported = NativePasskeyAuthenticator.isSupported() && enabled; }
      }).catch(() => {});
    } catch (e) {
      if (!valid()) { return; }
      this.notice = (e as Error).message || 'Cloudflare Access 认证失败';
      this.isError = true;
    }
    if (valid()) { this.cfBusy = false; }
  }

  /** 清理网关时只更新发起页面，避免串到后来的实例。 */
  private async clearCloudflareAccess(): Promise<void> {
    if (!this.serverUrl) { return; }
    const serverUrl = this.serverUrl; const attempt = this.passkeyAttempt;
    await CloudflareAccessOAuthManager.shared().clearSession(serverUrl);
    if (attempt !== this.passkeyAttempt || serverUrl !== this.serverUrl) { return; }
    this.cfAuthorized = false;
    this.notice = '已清除当前服务的 Cloudflare Access 授权';
    this.isError = false;
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      this.loginHeroAmbientBackdropBuilder(this.isShortLandscape() || this.isCompactHeight())

      Column() {
        // 固定贴顶导航栏（动态避让顶部状态栏与左右摄像头挖孔）
        Row() {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.chevron_backward'))
              .fontSize(14)
              .fontColor([mpPrimaryText(this.isDark)])
            Text(harmonyText(this.locale, this.getUIContext(), '切换'))
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
          }
          .width(66)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .borderRadius(18)
          .attributeModifier(new HarmonySurfaceModifier(this.isDark, 'pill', 18, this.accentHex, true, this.dynamicLight))
          .accessibilityText(harmonyText(this.locale, this.getUIContext(), '切换服务地址'))
          .onClick(() => { this.cancelPasskeyAuthentication(); this.onSwitchServer(); })

          if (this.isShortLandscape()) {
            Text(harmonyText(this.locale, this.getUIContext(), '登录'))
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
          } else {
            Blank().layoutWeight(1)
          }

          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.worldclock'))
              .fontSize(13)
              .fontColor([mpPrimaryText(this.isDark)])
            Text(harmonyLocaleOption(this.locale).shortLabel)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
          }
          .width(66)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .borderRadius(18)
          .attributeModifier(new HarmonySurfaceModifier(this.isDark, 'pill', 18, this.accentHex, true, this.dynamicLight))
          .accessibilityText(harmonyText(this.locale, this.getUIContext(), '切换界面语言'))
          .onClick(() => { this.showLangSheet = true; })
        }
        .width('100%')
        .padding({
          left: 16 + this.safeLeftVp,
          right: 16 + this.safeRightVp,
          top: Math.max(10, this.safeTopVp + 4),
          bottom: this.isShortLandscape() ? 4 : 6
        })

        if (this.isShortLandscape()) {
          Row({ space: 24 }) {
            Column({ space: 12 }) {
              this.loginHeroStageBuilder(true)
              this.serverInstanceCardBuilder()
            }
            .width(268)
            .height('100%')
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)

            Scroll() {
              Column({ space: 12 }) {
                this.loginFormBodyBuilder()
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
              .padding({ top: 6, bottom: Math.max(20, this.safeBottomVp + 12) })
            }
            .scrollBar(BarState.Off)
            .layoutWeight(1)
            .height('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 20 + this.safeLeftVp, right: 20 + this.safeRightVp })
        } else {
          Scroll() {
            Column({ space: 0 }) {
              Column() {
                this.loginHeroStageBuilder(this.isCompactHeight())
              }
              .width('100%')
              .constraintSize({ maxWidth: 440 })
              .margin({ top: this.isCompactHeight() ? 4 : 10 })

              Column() {
                this.serverInstanceCardBuilder()
              }
              .width('100%')
              .constraintSize({ maxWidth: 440 })
              .margin({ top: this.isCompactHeight() ? 14 : 20, bottom: 14 })

              this.loginFormBodyBuilder()
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({
              left: 22 + this.safeLeftVp,
              right: 22 + this.safeRightVp,
              bottom: Math.max(28, this.safeBottomVp + 18)
            })
          }
          .scrollBar(BarState.Off)
          .layoutWeight(1)
          .width('100%')
        }

        Blank().width(0).height(0).bindSheet($$this.showLangSheet, this.languageSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: (this.windowHeightVp > 0 && this.windowHeightVp < 500)
            ? [SheetSize.LARGE]
            : [SheetSize.FIT_CONTENT, SheetSize.MEDIUM],
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          blurStyle: BlurStyle.COMPONENT_THIN,
          dragBar: true,
          showClose: false,
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))

      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
  }
}
