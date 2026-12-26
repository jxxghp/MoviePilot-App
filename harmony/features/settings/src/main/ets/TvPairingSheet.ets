import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import {
  MoviePilotRepository,
  TvPairingOutcome,
  TvPairingTarget,
  parseTvPairingTarget,
  submitTvPairingAuthorization
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyAppearanceStore,
  HarmonyFormDivider,
  HarmonySheetHeader,
  HarmonyThemeColors,
  mpPrimaryText,
  mpSecondaryText,
  HarmonyDynamicLight
} from '@moviepilot/design_system';

/**
 * 鸿蒙端「扫一扫配对 Apple TV」免密授权半模态：
 * 调用系统 Scan Kit 扫描电视端局域网配对二维码，核对地址与 6 位配对码后，
 * 经用户明确确认向 Apple TV 提交当前实例地址与访问令牌。
 */
@Component
export struct TvPairingSheet {
  isDark: boolean = true;
  serverUrl: string = '';
  userName: string = 'admin';
  onClose: () => void = () => {};

  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @State private stage: string = 'ready'; // 'ready' | 'confirm' | 'succeeded'
  @State private target: TvPairingTarget | null = null;
  @State private busy: boolean = false;
  @State private errorMessage: string = '';
  @State private showManualInput: boolean = false;
  @State private manualInput: string = '';

  private serverHostLabel(): string {
    const clean = this.serverUrl.replace(/^https?:\/\//, '').split('/')[0];
    return clean || this.serverUrl || '当前实例';
  }

  private parseAndConfirm(raw: string): void {
    const parsed = parseTvPairingTarget(raw);
    if (!parsed) {
      this.errorMessage = '未识别为有效的局域网 Apple TV 配对二维码，请对准电视端二维码重试。';
      return;
    }
    this.errorMessage = '';
    this.target = parsed;
    this.stage = 'confirm';
  }

  private async launchSystemScanner(): Promise<void> {
    if (this.busy) { return; }
    this.errorMessage = '';
    if (!canIUse('SystemCapability.Multimedia.Scan.ScanBarcode') ||
      !canIUse('SystemCapability.Multimedia.Scan.Core')) {
      this.errorMessage = '当前设备暂不支持系统扫码，可点击下方手动粘贴电视配对链接。';
      this.showManualInput = true;
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (!context) {
      this.errorMessage = '无法获取扫码上下文，请重试。';
      return;
    }
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableMultiMode: false,
        enableAlbum: false
      };
      const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(context, options);
      const value = (result?.originalValue ?? '').trim();
      if (value.length > 0) {
        this.parseAndConfirm(value);
      }
    } catch (error) {
      const err = error as BusinessError;
      if (err && err.code === 1000500002) {
        // 用户主动取消扫码，不弹错误提示
        return;
      }
      this.errorMessage = '未能完成扫码，请确认已开启相机权限或使用下方粘贴配对链接。';
    }
  }

  private async confirmAuthorize(): Promise<void> {
    if (this.busy || !this.target) { return; }
    this.busy = true;
    this.errorMessage = '';
    try {
      const currentTarget = this.target;
      let outcome: TvPairingOutcome = { ok: false, message: '授权失败，请刷新电视二维码后重试。' };
      await MoviePilotRepository.shared().runWithTvPairingCredentials(
        async (serverUrl: string, accessToken: string): Promise<void> => {
          outcome = await submitTvPairingAuthorization(currentTarget, serverUrl, accessToken);
        }
      );
      if (outcome.ok) {
        this.stage = 'succeeded';
      } else {
        this.errorMessage = outcome.message || '授权失败，请刷新电视二维码后重试。';
      }
    } catch {
      this.errorMessage = '无法连接到 Apple TV，请确认手机与电视位于同一局域网。';
    } finally {
      this.busy = false;
    }
  }

  @Builder
  private infoRow(title: string, value: string, highlight: boolean = false) {
    Row({ space: 12 }) {
      Text(title)
        .fontSize(14)
        .fontColor(mpSecondaryText(this.isDark))
      Blank()
      Text(value)
        .fontSize(highlight ? 16 : 14)
        .fontWeight(FontWeight.Medium)
        .fontColor(highlight ? this.accentHex : mpPrimaryText(this.isDark))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
  }

  build() {
    Column({ space: 0 }) {
      HarmonySheetHeader({
        title: '连接电视端',
        cancelText: '关闭',
        onCancel: () => { this.onClose(); }
      })

      Scroll() {
        Column({ space: 18 }) {
          if (this.stage === 'ready') {
            Column({ space: 12 }) {
              Stack({ alignContent: Alignment.Center }) {
                SymbolGlyph($r('sys.symbol.qrcode'))
                  .fontSize(32)
                  .fontColor([this.accentHex])
              }
              .width(72)
              .height(72)
              .borderRadius(36)
              .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '29' : '1A'))

              Text('扫描电视端配对二维码')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(mpPrimaryText(this.isDark))

              Text('打开 Apple TV / Android TV / 鸿蒙智慧屏连接页，扫描屏幕二维码并确认后，即可将当前账号免密同步至电视端。')
                .fontSize(13.5)
                .fontColor(mpSecondaryText(this.isDark))
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: 12, left: 12, right: 12 })

            if (this.errorMessage.length > 0) {
              Text(this.errorMessage)
                .fontSize(13)
                .fontColor('#FF7A85')
                .width('100%')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .borderRadius(14)
                .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
            }

            Button('打开扫一扫')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(48)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(this.accentHex)
              .onClick(() => { this.launchSystemScanner(); })

            Button(this.showManualInput ? '收起手动粘贴链接' : '无法扫码？手动粘贴配对链接')
              .type(ButtonType.Normal)
              .backgroundColor(Color.Transparent)
              .fontColor(this.accentHex)
              .fontSize(13.5)
              .onClick(() => { this.showManualInput = !this.showManualInput; })

            if (this.showManualInput) {
              Column({ space: 12 }) {
                TextInput({
                  placeholder: 'http://192.168.1.x:端口/pair?t=...',
                  text: this.manualInput
                })
                  .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
                  .width('100%')
                  .height(46)
                  .fontSize(14)
                  .fontColor(mpPrimaryText(this.isDark))
                  .placeholderColor(mpSecondaryText(this.isDark))
                  .onChange((val: string) => { this.manualInput = val; })

                Button('识别配对链接')
                  .type(ButtonType.Capsule)
                  .width('100%')
                  .height(44)
                  .fontSize(15)
                  .enabled(this.manualInput.trim().length > 0)
                  .onClick(() => { this.parseAndConfirm(this.manualInput); })
              }
              .width('100%')
            }
          } else if (this.stage === 'confirm' && this.target) {
            Column({ space: 10 }) {
              Text('确认授权登录 Apple TV')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(mpPrimaryText(this.isDark))
              Text('请核对以下信息与电视屏幕一致，确认后将使用当前登录凭据为 Apple TV 免密登录。')
                .fontSize(13)
                .fontColor(mpSecondaryText(this.isDark))
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: 8, left: 8, right: 8 })

            CinematicPanel({ panelPadding: 0, cornerRadius: 20 }) {
              Column() {
                this.infoRow('Apple TV 地址', this.target.displayEndpoint, false)
                if (this.target.displayCode.length > 0) {
                  HarmonyFormDivider()
                  this.infoRow('屏幕配对码', this.target.displayCode, true)
                }
                HarmonyFormDivider()
                this.infoRow('授权服务', this.serverHostLabel(), false)
                HarmonyFormDivider()
                this.infoRow('登录账号', this.userName || '当前账号', false)
              }
            }

            if (this.errorMessage.length > 0) {
              Text(this.errorMessage)
                .fontSize(13)
                .fontColor('#FF7A85')
                .width('100%')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .borderRadius(14)
                .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
            }

            Button(this.busy ? '正在授权 Apple TV…' : '确认免密授权')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(48)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(this.accentHex)
              .enabled(!this.busy)
              .onClick(() => { this.confirmAuthorize(); })

            Button('重新扫描')
              .type(ButtonType.Normal)
              .backgroundColor(Color.Transparent)
              .fontColor(mpSecondaryText(this.isDark))
              .fontSize(14)
              .enabled(!this.busy)
              .onClick(() => {
                this.errorMessage = '';
                this.stage = 'ready';
                this.launchSystemScanner();
              })
          } else if (this.stage === 'succeeded' && this.target) {
            Column({ space: 14 }) {
              Stack({ alignContent: Alignment.Center }) {
                SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                  .fontSize(44)
                  .fontColor(['#34C759'])
              }
              .width(80)
              .height(80)
              .borderRadius(40)
              .backgroundColor('#2434C759')

              Text('已授权 Apple TV 登录')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(mpPrimaryText(this.isDark))

              Text(`Apple TV（${this.target.displayEndpoint}）将在数秒内自动进入影院首页。`)
                .fontSize(13.5)
                .fontColor(mpSecondaryText(this.isDark))
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: 18, bottom: 8 })

            Button('完成')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(48)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(this.accentHex)
              .onClick(() => { this.onClose(); })
          }
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 8, bottom: 32 })
      }
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }
}
