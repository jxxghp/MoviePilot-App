import { connection } from '@kit.NetworkKit';
import { MoviePilotRepository } from '@moviepilot/core_rust_bridge';
import { HarmonyDynamicLight, PlaybackPreferencesStore } from '@moviepilot/design_system';
import { TvColors, TvPillButton, isRemoteConfirmKey } from './TvComponents';
import { TvLanPairingInfo, TvLanPairingResult, TvLanPairingServer } from './TvLanPairingServer';

/**
 * 鸿蒙智慧屏扫码配对连接页（严格对标 Apple TV 01-connect）：
 * 左侧：竖向光学玻璃二维码卡片 + 居中 6 位配对码 + 莹白刷新按钮；
 * 右侧：无外框沉浸留白排版（官方 Logo + 「连接你的家庭影院」+ 局域网实例行 + 莹白手动登录按钮）。
 */
@Component
export struct TvConnectView {
  onConnected: () => void = () => {};

  @State private pairingInfo: TvLanPairingInfo | null = null;
  @State private statusText: string = '打开手机扫一扫即可快速配对';
  @State private showManualModal: boolean = false;
  @State private serverInput: string = 'http://192.168.1.10:3000';
  @State private userInput: string = 'admin';
  @State private passInput: string = '';
  @State private busy: boolean = false;
  @State private recentFocused: boolean = false;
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

  /** 从当前网络获取手机可达的地址，无地址时保留手动登录。 */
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
    try {
      const net = connection.getDefaultNetSync();
      const links = connection.getConnectionPropertiesSync(net).linkAddresses;
      for (let i = 0; i < links.length; i++) {
        const host = links[i].address.address;
        if (host && host.includes('.') && !host.includes(':') && !host.startsWith('127.') && host !== '0.0.0.0') {
          this.pairingInfo = await this.pairingServer.start(host);
          return;
        }
      }
    } catch {
      this.pairingInfo = null;
    }
    this.statusText = '局域网配对不可用，请检查网络或手动登录';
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
      Row({ space: 52 }) {
        // 左侧：竖向光学玻璃二维码卡片（对标 Apple TV）
        Column({ space: 8 }) {
          Text('手机扫码快速配对')
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_PRIMARY)

          Stack({ alignContent: Alignment.Center }) {
            if (this.pairingInfo && this.pairingInfo.pairingUrl.length > 0) {
              QRCode(this.pairingInfo.pairingUrl)
                .width(114).height(114)
                .color('#000000')
                .backgroundColor('#FFFFFF')
            } else {
              LoadingProgress().width(30).height(30).color(TvColors.ACCENT)
            }
          }
          .width(130).height(130).borderRadius(15).backgroundColor('#FFFFFF')

          if (this.pairingInfo) {
            Text(this.pairingInfo.displayCode)
              .fontSize(19).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').letterSpacing(2).maxLines(1)
            Text(this.statusText)
              .fontSize(10.5).fontColor(TvColors.TEXT_SECONDARY).maxLines(1)
            Text(this.pairingInfo.endpoint)
              .fontSize(10).fontColor(TvColors.TEXT_MUTED).maxLines(1)
          }

          TvPillButton({
            label: '刷新二维码',
            primary: true,
            onTap: () => {
              this.startPairing().catch(() => {});
              this.statusText = '二维码已刷新，请使用手机扫码';
            }
          })
        }
        .width(232)
        .padding({ left: 18, right: 18, top: 16, bottom: 16 })
        .borderRadius(26)
        .backgroundColor(TvColors.GLASS_SURFACE)
        .border({ width: 0.8, color: TvColors.HAIRLINE })
        .alignItems(HorizontalAlign.Center)

        // 右侧：无外框通透排版（官方 Logo + 标题 + 实例行 + 莹白手动登录按钮）
        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Image($r('app.media.brandmark'))
              .width(28).height(28).borderRadius(7)
            Text('MoviePilot')
              .fontSize(17).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
          }

          Column({ space: 6 }) {
            Text('连接你的家庭影院')
              .fontSize(32).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
            Text('使用手机扫描左侧二维码快速配对，或选择已保存的 MoviePilot 服务实例。')
              .fontSize(13).lineHeight(19).fontColor(TvColors.TEXT_SECONDARY)
          }.alignItems(HorizontalAlign.Start)

          // 已保存/最近实例行
          Row() {
            Column({ space: 3 }) {
              Row({ space: 7 }) {
                Column().width(7).height(7).borderRadius(4).backgroundColor(TvColors.SUCCESS)
                Text('最近连接实例').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
                Text('HarmonyOS 智慧屏').fontSize(11).fontColor(TvColors.TEXT_MUTED)
              }
              Text(this.serverInput).fontSize(12).fontColor(TvColors.TEXT_SECONDARY)
            }.alignItems(HorizontalAlign.Start)
            Blank()
            Text('›').fontSize(18).fontColor(TvColors.TEXT_MUTED)
          }
          .width('100%')
          .padding({ left: 18, right: 18, top: 13, bottom: 13 })
          .borderRadius(15)
          .backgroundColor('#18FFFFFF')
          .border({ width: 2, color: this.recentFocused ? '#FFFFFF' : TvColors.HAIRLINE })
          .focusable(true)
          .onFocus(() => { this.recentFocused = true; })
          .onBlur(() => { this.recentFocused = false; })
          .onKeyEvent((e: KeyEvent) => {
            if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.errorText = ''; this.showManualModal = true; }
          })
          .onClick(() => {
            this.errorText = '';
            this.showManualModal = true;
          })

          TvPillButton({
            label: '手动输入地址与账号',
            primary: true,
            onTap: () => {
              this.errorText = '';
              this.showManualModal = true;
            }
          })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%').height('100%')
      .padding({ left: 68, right: 68, top: 28, bottom: 28 })
      .alignItems(VerticalAlign.Center)

      if (this.showManualModal) {
        Stack({ alignContent: Alignment.Center }) {
          Column().width('100%').height('100%').backgroundColor('#B804060C')
            .onClick(() => { if (!this.busy) { this.showManualModal = false; } })

          Column({ space: 14 }) {
            Text('连接 MoviePilot 服务')
              .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
            TextInput({ placeholder: 'http://192.168.1.10:3000', text: this.serverInput })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(true))
              .height(44).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
              .backgroundColor('#22FFFFFF').borderRadius(12)
              .onChange((v: string) => { this.serverInput = v; })
            TextInput({ placeholder: '用户名', text: this.userInput })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(true))
              .height(44).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
              .backgroundColor('#22FFFFFF').borderRadius(12)
              .onChange((v: string) => { this.userInput = v; })
            TextInput({ placeholder: '密码', text: this.passInput })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(true))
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
          .backgroundColor('#F0181A24')
          .border({ width: 0.9, color: TvColors.HAIRLINE })
        }.width('100%').height('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** 鸿蒙智慧屏账号与精简设置页（对标 Apple TV 极简光学玻璃分栏，不含复杂后端管理）。 */
@Component
export struct TvProfileView {
  @StorageLink(PlaybackPreferencesStore.KEY_DECODE_MODE) decodeMode: string = 'hw_auto';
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
        TvPillButton({ label: '‹ 返回', onTap: () => { this.onBack(); } })
        Text('成员与智慧屏设置')
          .fontSize(24).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
      }.width('100%')

      Row({ space: 24 }) {
        Column({ space: 14 }) {
          Row({ space: 14 }) {
            Image($r('app.media.brandmark')).width(48).height(48).borderRadius(12)
            Column({ space: 3 }) {
              Text(this.userName || 'MoviePilot').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
              Text(this.serverUrl || '已连接实例').fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY)
            }.alignItems(HorizontalAlign.Start)
          }
          Blank().height(4)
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
        .padding(24).borderRadius(24)
        .backgroundColor(TvColors.GLASS_SURFACE)
        .border({ width: 0.8, color: TvColors.HAIRLINE })
        .alignItems(HorizontalAlign.Start)

        Column({ space: 12 }) {
          Text('关于 MoviePilot 智慧屏').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          this.infoLine('客户端版本', 'v2.2.0 (HarmonyOS TV)')
          TvPillButton({
            label: this.decodeMode === 'sw_force' ? '视频解码 · 强制软解' : '视频解码 · 自动',
            onTap: () => { PlaybackPreferencesStore.setDecodeMode(this.decodeMode === 'sw_force' ? 'hw_auto' : 'sw_force'); }
          })
          this.infoLine('遥控交互', '方向键焦点 + 快捷键')
          this.infoLine('免密配对', '三端手机 App 扫一扫')
        }
        .layoutWeight(1)
        .padding(24).borderRadius(24)
        .backgroundColor(TvColors.GLASS_SURFACE)
        .border({ width: 0.8, color: TvColors.HAIRLINE })
        .alignItems(HorizontalAlign.Start)
      }.width('100%')
    }
    .width('100%').height('100%')
    .padding({ left: 48, right: 48, top: 24, bottom: 24 })
  }
}
