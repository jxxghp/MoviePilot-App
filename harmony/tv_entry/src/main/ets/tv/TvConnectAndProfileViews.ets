import { MoviePilotRepository } from '@moviepilot/core_rust_bridge';
import { TvColors, TvPillButton } from './TvComponents';
import { TvLanPairingInfo, TvLanPairingResult, TvLanPairingServer } from './TvLanPairingServer';

/**
 * 鸿蒙智慧屏扫码配对连接页（对标 Apple TV TVConnectView & Android TV TvConnectScreen）：
 * 左侧：鸿蒙原生 QRCode 矢量配对二维码 + 6 位屏幕配对码；
 * 右侧：局域网快速连接与账号密码手动登录。
 */
@Component
export struct TvConnectView {
  onConnected: () => void = () => {};

  @State private pairingInfo: TvLanPairingInfo | null = null;
  @State private statusText: string = '打开手机 MoviePilot App 扫一扫或系统相机扫码';
  @State private showManualModal: boolean = false;
  @State private serverInput: string = 'http://192.168.1.10:3000';
  @State private userInput: string = 'admin';
  @State private passInput: string = '';
  @State private busy: boolean = false;
  @State private errorText: string = '';

  private pairingServer: TvLanPairingServer | null = null;

  aboutToAppear(): void {
    const repo = MoviePilotRepository.shared();
    const existing: string = repo.currentServerUrl();
    if (existing.length > 0) {
      this.serverInput = existing;
    }
    this.startPairing().catch(() => {});
  }

  aboutToDisappear(): void {
    if (this.pairingServer) {
      this.pairingServer.stop().catch(() => {});
      this.pairingServer = null;
    }
  }

  private async startPairing(): Promise<void> {
    if (!this.pairingServer) {
      this.pairingServer = new TvLanPairingServer(
        async (serverUrl: string, accessToken: string): Promise<TvLanPairingResult> => {
          this.statusText = '正在验证手机授权凭据…';
          const res = await MoviePilotRepository.shared().loginWithPairedToken(serverUrl, accessToken);
          if (res.success) {
            this.statusText = '配对成功，正在进入智慧屏首页…';
            this.onConnected();
            return { ok: true, message: '' };
          }
          this.statusText = res.message || '配对验证失败';
          return { ok: false, message: res.message || '配对验证失败' };
        }
      );
    }
    this.pairingInfo = await this.pairingServer.start('127.0.0.1');
  }

  private async submitManualLogin(): Promise<void> {
    if (this.busy) { return; }
    this.busy = true;
    this.errorText = '';
    try {
      const repo = MoviePilotRepository.shared();
      const res = await repo.login(this.serverInput.trim(), this.userInput.trim(), this.passInput);
      if (res.success) {
        const committed = await repo.commitLogin(res, true, true, null, false, (): boolean => true);
        if (committed) {
          this.showManualModal = false;
          this.onConnected();
        } else {
          this.errorText = '保存登录态失败，请重试';
        }
      } else {
        this.errorText = res.message || '登录失败，请检查地址与账号密码';
      }
    } catch {
      this.errorText = '无法连接到 MoviePilot 服务，请检查局域网地址';
    } finally {
      this.busy = false;
    }
  }

  build() {
    Stack() {
      Column({ space: 24 }) {
        Row({ space: 14 }) {
          Image($r('app.media.brandmark'))
            .width(42).height(42).borderRadius(10)
          Column({ space: 2 }) {
            Text('MoviePilot TV')
              .fontSize(24).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
            Text('客厅影院 · HarmonyOS 智慧屏')
              .fontSize(13).fontColor(TvColors.TEXT_SECONDARY)
          }.alignItems(HorizontalAlign.Start)
        }.width('100%')

        Row({ space: 22 }) {
          // 左侧扫码卡片
          Row({ space: 18 }) {
            Stack({ alignContent: Alignment.Center }) {
              if (this.pairingInfo && this.pairingInfo.pairingUrl.length > 0) {
                QRCode(this.pairingInfo.pairingUrl)
                  .width(136).height(136)
                  .color('#000000')
                  .backgroundColor('#FFFFFF')
              } else {
                LoadingProgress().width(36).height(36).color(TvColors.ACCENT)
              }
            }
            .width(154).height(154).borderRadius(16).backgroundColor('#FFFFFF')

            Column({ space: 8 }) {
              Text('手机扫码免密登录')
                .fontSize(18).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(1)
              Text(this.statusText)
                .fontSize(12).lineHeight(17).fontColor(TvColors.TEXT_SECONDARY).maxLines(2)
              if (this.pairingInfo) {
                Column({ space: 2 }) {
                  Text('屏幕配对码').fontSize(10.5).fontColor(TvColors.TEXT_MUTED)
                  Text(this.pairingInfo.displayCode)
                    .fontSize(19).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(1)
                  Text(this.pairingInfo.endpoint)
                    .fontSize(10.5).fontColor(TvColors.TEXT_MUTED).maxLines(1)
                }
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(12)
                .backgroundColor('#22FFFFFF')
                .border({ width: 1, color: TvColors.SPECULAR_RIM })
                .alignItems(HorizontalAlign.Start)
              }
              TvPillButton({
                label: '刷新二维码',
                onTap: () => {
                  this.startPairing().catch(() => {});
                  this.statusText = '二维码已刷新，请使用手机扫码';
                }
              })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .layoutWeight(1.2)
          .padding(22)
          .borderRadius(22)
          .backgroundColor(TvColors.GLASS_FILL)
          .border({ width: 1, color: TvColors.SPECULAR_RIM })

          // 右侧手动连接卡片
          Column({ space: 14 }) {
            Text('手动连接 MoviePilot 实例')
              .fontSize(18).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
            Text('在同一局域网内输入 MoviePilot 后端地址与账号即可直接登录，支持 HTTPS 自签名证书与家庭多成员切换。')
              .fontSize(12.5).lineHeight(19).fontColor(TvColors.TEXT_SECONDARY)
            Blank().height(2)
            TvPillButton({
              label: '输入地址与账号登录',
              primary: true,
              fullWidth: true,
              onTap: () => {
                this.errorText = '';
                this.showManualModal = true;
              }
            })
          }
          .layoutWeight(0.85)
          .padding(22)
          .borderRadius(22)
          .backgroundColor(TvColors.GLASS_FILL)
          .border({ width: 1, color: TvColors.SPECULAR_RIM })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%').height('100%')
      .padding({ left: 48, right: 48, top: 24, bottom: 24 })

      if (this.showManualModal) {
        Stack({ alignContent: Alignment.Center }) {
          Column().width('100%').height('100%').backgroundColor('#B804060C')
            .onClick(() => { if (!this.busy) { this.showManualModal = false; } })

          Column({ space: 14 }) {
            Text('连接 MoviePilot 服务')
              .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
            TextInput({ placeholder: 'http://192.168.1.10:3000', text: this.serverInput })
              .height(44).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
              .backgroundColor('#22FFFFFF').borderRadius(12)
              .onChange((v: string) => { this.serverInput = v; })
            TextInput({ placeholder: '用户名', text: this.userInput })
              .height(44).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
              .backgroundColor('#22FFFFFF').borderRadius(12)
              .onChange((v: string) => { this.userInput = v; })
            TextInput({ placeholder: '密码', text: this.passInput })
              .type(InputType.Password)
              .height(44).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
              .backgroundColor('#22FFFFFF').borderRadius(12)
              .onChange((v: string) => { this.passInput = v; })
            if (this.errorText.length > 0) {
              Text(this.errorText).fontSize(13).fontColor(TvColors.DANGER)
            }
            Row({ space: 12 }) {
              TvPillButton({ label: '取消', onTap: () => { if (!this.busy) { this.showManualModal = false; } } })
              TvPillButton({
                label: this.busy ? '正在连接…' : '登录',
                primary: true,
                onTap: () => { this.submitManualLogin().catch(() => {}); }
              })
            }.width('100%').justifyContent(FlexAlign.End)
          }
          .width(460).padding(26).borderRadius(24)
          .backgroundColor('#F0151B29')
          .border({ width: 1, color: TvColors.SPECULAR_RIM })
        }.width('100%').height('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** 鸿蒙智慧屏账号与精简设置页（不含复杂后端管理）。 */
@Component
export struct TvProfileView {
  @Prop userName: string = 'admin';
  @Prop serverUrl: string = '';
  onBack: () => void = () => {};
  onSwitchAccount: () => void = () => {};
  onSignOut: () => void = () => {};

  @Builder
  private infoLine(label: string, val: string) {
    Row({ space: 14 }) {
      Text(label).fontSize(13.5).fontColor(TvColors.TEXT_SECONDARY)
      Blank()
      Text(val).fontSize(13.5).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_PRIMARY).maxLines(1)
    }.width('100%')
  }

  build() {
    Column({ space: 22 }) {
      Row({ space: 14 }) {
        TvPillButton({ label: '返回', onTap: () => { this.onBack(); } })
        Text('成员与智慧屏设置')
          .fontSize(26).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
      }.width('100%')

      Row({ space: 26 }) {
        Column({ space: 14 }) {
          Row({ space: 14 }) {
            Image($r('app.media.brandmark')).width(50).height(50).borderRadius(12)
            Column({ space: 3 }) {
              Text(this.userName || 'MoviePilot').fontSize(21).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
              Text(this.serverUrl || '已连接实例').fontSize(13).fontColor(TvColors.TEXT_SECONDARY)
            }.alignItems(HorizontalAlign.Start)
          }
          Blank().height(6)
          TvPillButton({
            label: '切换成员 / 扫码绑定新账号',
            primary: true,
            fullWidth: true,
            onTap: () => { this.onSwitchAccount(); }
          })
          TvPillButton({
            label: '退出当前账号',
            destructive: true,
            fullWidth: true,
            onTap: () => { this.onSignOut(); }
          })
        }
        .layoutWeight(1)
        .padding(26).borderRadius(24)
        .backgroundColor(TvColors.GLASS_FILL)
        .border({ width: 1, color: TvColors.SPECULAR_RIM })
        .alignItems(HorizontalAlign.Start)

        Column({ space: 12 }) {
          Text('关于 MoviePilot 智慧屏').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          this.infoLine('客户端版本', 'v2.2.0 (HarmonyOS TV)')
          this.infoLine('音视频内核', 'AVPlayer 4K 硬件解码')
          this.infoLine('遥控交互', '方向键焦点 + 快捷键')
          this.infoLine('免密配对', '三端手机 App 扫一扫')
        }
        .layoutWeight(1)
        .padding(26).borderRadius(24)
        .backgroundColor(TvColors.GLASS_FILL)
        .border({ width: 1, color: TvColors.SPECULAR_RIM })
        .alignItems(HorizontalAlign.Start)
      }.width('100%')
    }
    .width('100%').height('100%')
    .padding({ left: 52, right: 52, top: 26, bottom: 26 })
  }
}
