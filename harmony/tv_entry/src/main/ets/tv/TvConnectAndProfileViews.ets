import { bundleManager, common } from '@kit.AbilityKit';
import { connection, mdns } from '@kit.NetworkKit';
import {
  MoviePilotRepository,
  MpImageLoader,
  NativeHuksStore,
  RustCoreBridge,
  SavedServerEntry
} from '@moviepilot/core_rust_bridge';
import {
  HarmonyAppearanceStore,
  HarmonyDynamicLight,
  PlaybackPreferencesStore,
  harmonyText
} from '@moviepilot/design_system';
import { TvColors, TvPillButton, isRemoteConfirmKey } from './TvComponents';
import { TvLanPairingInfo, TvLanPairingResult, TvLanPairingServer } from './TvLanPairingServer';

/** 局域网 mDNS 自动发现的 MoviePilot 实例模型。 */
interface TvDiscoveredServer {
  name: string;
  url: string;
}

/**
 * 鸿蒙智慧屏扫码配对连接页（严格对标 Apple TV 01-connect）：
 * 左侧：竖向光学玻璃二维码卡片 + 居中 6 位配对码 + 300s 自动刷新倒计时 + 莹白刷新按钮；
 * 右侧：无外框沉浸留白排版（官方 Logo + 局域网 mDNS 发现实例 + 已保存实例 + 手动登录弹窗）。
 */
@Component
export struct TvConnectView {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  onConnected: () => void = () => {};

  @State private pairingInfo: TvLanPairingInfo | null = null;
  @State private pairingCountdownSec: number = 300;
  @State private statusText: string = '打开手机扫一扫即可快速配对';
  @State private showManualModal: boolean = false;
  @State private lastServer: string = '';
  @State private serverInput: string = '';
  @State private userInput: string = 'admin';
  @State private passInput: string = '';
  @State private allowSelfSigned: boolean = false;
  @State private busy: boolean = false;
  @State private focusedCardId: string = '';
  @State private errorText: string = '';
  @State private savedServers: SavedServerEntry[] = [];
  @State private discoveredServers: TvDiscoveredServer[] = [];
  @State private scanningLan: boolean = false;

  private pairingServer: TvLanPairingServer | null = null;
  private countdownTimer: number = -1;
  private discovery?: mdns.DiscoveryService;
  private foundServices: Map<string, mdns.LocalServiceInfo> = new Map<string, mdns.LocalServiceInfo>();
  private resolvedUrls: Map<string, string> = new Map<string, string>();

  aboutToAppear(): void {
    const repo = MoviePilotRepository.shared();
    const existing: string = repo.currentServerUrl().trim();
    if (existing.length > 0) {
      this.lastServer = existing;
      this.serverInput = existing;
    }
    this.loadSavedServers().catch(() => {});
    this.startPairing().catch(() => {});
    this.startMdnsDiscovery();
  }

  aboutToDisappear(): void {
    this.clearCountdownTimer();
    this.stopMdnsDiscovery();
    if (this.pairingServer) {
      this.pairingServer.stop().catch(() => {});
      this.pairingServer = null;
    }
  }

  private t(key: string): string {
    return harmonyText(this.locale, this.getUIContext(), key);
  }

  private clearCountdownTimer(): void {
    if (this.countdownTimer !== -1) {
      clearInterval(this.countdownTimer);
      this.countdownTimer = -1;
    }
  }

  private startCountdownTimer(): void {
    this.clearCountdownTimer();
    this.pairingCountdownSec = 300;
    this.countdownTimer = setInterval(() => {
      if (this.pairingCountdownSec <= 1) {
        this.pairingCountdownSec = 300;
        this.startPairing().catch(() => {});
      } else {
        this.pairingCountdownSec -= 1;
      }
    }, 1000);
  }

  private async loadSavedServers(): Promise<void> {
    try {
      const list = await NativeHuksStore.shared().loadServersList();
      this.savedServers = list;
      if (this.lastServer.length === 0 && list.length > 0) {
        this.lastServer = list[0].url;
        if (this.serverInput.length === 0) {
          this.serverInput = list[0].url;
          this.userInput = list[0].username || 'admin';
          this.allowSelfSigned = Boolean(list[0].allowSelfSigned);
        }
      }
    } catch {
      // 忽略存储读取异常
    }
  }

  private async persistServerEntry(rawUrl: string, username: string, allowSelfSigned: boolean): Promise<void> {
    const normalized = RustCoreBridge.normalizeServerAddress(rawUrl);
    if (!normalized) { return; }
    try {
      const store = NativeHuksStore.shared();
      const current = await store.loadServersList();
      const hostName = normalized.replace(/^https?:\/\//i, '').split('/')[0] || normalized;
      const entry: SavedServerEntry = {
        id: normalized,
        name: hostName,
        url: normalized,
        username: username.trim() || 'admin',
        lastUsedMs: Date.now(),
        allowSelfSigned: allowSelfSigned
      };
      const next = [entry, ...current.filter((item: SavedServerEntry) => item.url !== normalized)].slice(0, 8);
      await store.saveServersList(next);
      this.savedServers = next;
      this.lastServer = normalized;
    } catch {
      // 不阻断登录流程
    }
  }

  /** 启动局域网 mDNS 广播发现，在模拟器或受限环境自动静默降级。 */
  private startMdnsDiscovery(): void {
    this.stopMdnsDiscovery();
    this.scanningLan = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
      if (!context) {
        this.scanningLan = false;
        return;
      }
      const browser = mdns.createDiscoveryService(context, '_moviepilot._tcp');
      this.discovery = browser;
      browser.on('serviceFound', (item: mdns.LocalServiceInfo) => {
        this.foundServices.set(item.serviceName, item);
        this.resolveDiscoveredService(context, item).catch(() => {});
      });
      browser.on('serviceLost', (item: mdns.LocalServiceInfo) => {
        this.foundServices.delete(item.serviceName);
        this.resolvedUrls.delete(item.serviceName);
        this.syncDiscoveredList();
      });
      browser.startSearchingMDNS();
    } catch {
      this.stopMdnsDiscovery();
    }
  }

  private async resolveDiscoveredService(context: common.UIAbilityContext, item: mdns.LocalServiceInfo): Promise<void> {
    try {
      const info = await mdns.resolveLocalService(context, item);
      const ip: string = info.host?.address ?? '';
      const port: number = info.port ?? 0;
      if (this.foundServices.get(item.serviceName) !== item || port < 1 || port > 65535 ||
        !/^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|169\.254\.)/.test(ip) ||
        !/^([0-9]{1,3}\.){3}[0-9]{1,3}$/.test(ip)) {
        return;
      }
      this.resolvedUrls.set(item.serviceName, `http://${ip}:${port}`);
      this.syncDiscoveredList();
    } catch {
      // 无法解析的广播忽略
    }
  }

  private syncDiscoveredList(): void {
    const names = Array.from(this.resolvedUrls.keys()).sort();
    const out: TvDiscoveredServer[] = [];
    for (let i = 0; i < names.length; i++) {
      const name = names[i];
      const url = this.resolvedUrls.get(name) ?? '';
      if (url.length > 0) {
        out.push({ name: name, url: url });
      }
    }
    this.discoveredServers = out;
  }

  private stopMdnsDiscovery(): void {
    const browser = this.discovery;
    this.discovery = undefined;
    this.scanningLan = false;
    this.foundServices.clear();
    this.resolvedUrls.clear();
    this.discoveredServers = [];
    try {
      browser?.off('serviceFound');
      browser?.off('serviceLost');
      browser?.stopSearchingMDNS();
    } catch {
      // 忽略已停止的发现句柄
    }
  }

  /** 应用 `http://` 或 `https://` 快捷协议前缀，不重复拼接。 */
  private applySchemePrefix(scheme: string): void {
    const trimmed = this.serverInput.trim();
    if (trimmed.length === 0) {
      this.serverInput = scheme;
      return;
    }
    const stripped = trimmed.replace(/^https?:\/\//i, '');
    this.serverInput = `${scheme}${stripped}`;
  }

  /** 从当前网络获取手机可达的地址，无地址时保留手动登录。 */
  private async startPairing(): Promise<void> {
    if (!this.pairingServer) {
      this.pairingServer = new TvLanPairingServer(
        async (serverUrl: string, accessToken: string): Promise<TvLanPairingResult> => {
          this.statusText = '正在验证手机授权凭据…';
          const repo = MoviePilotRepository.shared();
          const res = await repo.loginWithPairedToken(serverUrl, accessToken);
          if (res.success) {
            await this.persistServerEntry(serverUrl, res.userName || 'admin', this.allowSelfSigned);
            this.statusText = '配对成功，正在进入智慧屏首页…';
            this.onConnected();
            return { ok: true, message: '' };
          }
          this.statusText = res.message || '配对验证失败';
          return { ok: false, message: res.message || '配对验证失败' };
        },
        async (serverUrl: string, username: string, password: string): Promise<TvLanPairingResult> => {
          this.statusText = '正在验证手机提交的账号密码…';
          const repo = MoviePilotRepository.shared();
          repo.configureServer(serverUrl, true);
          const res = await repo.login(serverUrl, username, password);
          if (!res.success) {
            this.statusText = res.message || '账号或密码错误';
            return { ok: false, message: res.message || '账号或密码错误' };
          }
          const committed = await repo.commitLogin(res, true, true, null, false, (): boolean => true);
          if (!committed) {
            this.statusText = '保存登录态失败，请重试';
            return { ok: false, message: '保存登录态失败，请重试' };
          }
          await NativeHuksStore.shared().saveCredentials(RustCoreBridge.normalizeServerAddress(serverUrl), username, password).catch(() => {});
          await this.persistServerEntry(serverUrl, res.userName || username, true);
          this.statusText = '配对成功，正在进入智慧屏首页…';
          this.onConnected();
          return { ok: true, message: '' };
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
          this.statusText = '打开手机扫一扫即可快速配对';
          this.startCountdownTimer();
          return;
        }
      }
    } catch {
      this.pairingInfo = null;
    }
    this.clearCountdownTimer();
    this.statusText = '局域网配对不可用，请检查网络或手动登录';
  }

  private async submitManualLogin(): Promise<void> {
    if (this.busy) { return; }
    const cleanUrl = this.serverInput.trim();
    if (cleanUrl.length === 0) {
      this.errorText = '请先输入 MoviePilot 服务器地址';
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      const repo = MoviePilotRepository.shared();
      repo.configureServer(cleanUrl, this.allowSelfSigned);
      const res = await repo.login(cleanUrl, this.userInput.trim(), this.passInput);
      if (res.success) {
        const committed = await repo.commitLogin(res, true, this.allowSelfSigned, null, false, (): boolean => true);
        if (committed) {
          const normalized = RustCoreBridge.normalizeServerAddress(cleanUrl);
          await NativeHuksStore.shared().saveCredentials(normalized, this.userInput.trim(), this.passInput).catch(() => {});
          await this.persistServerEntry(normalized, res.userName || this.userInput.trim(), this.allowSelfSigned);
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

  private openManualForServer(url: string, username: string = 'admin', allowSelfSigned: boolean = false): void {
    this.serverInput = url;
    if (username.length > 0) { this.userInput = username; }
    this.allowSelfSigned = allowSelfSigned;
    this.errorText = '';
    this.showManualModal = true;
  }

  build() {
    Stack() {
      Row({ space: 48 }) {
        // 左侧：竖向光学玻璃二维码卡片（对标 Apple TV）
        Column({ space: 8 }) {
          Text('手机扫码快速配对')
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_PRIMARY)

          Stack({ alignContent: Alignment.Center }) {
            if (this.pairingInfo && this.pairingInfo.pairingUrl.length > 0) {
              QRCode(this.pairingInfo.pairingUrl)
                .width(120).height(120)
                .color('#000000')
                .backgroundColor('#FFFFFF')
            } else {
              LoadingProgress().width(30).height(30).color(TvColors.ACCENT)
            }
          }
          .width(136).height(136).borderRadius(15).backgroundColor('#FFFFFF')

          if (this.pairingInfo) {
            Text(this.pairingInfo.displayCode)
              .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').letterSpacing(2).maxLines(1)
            Text(this.statusText)
              .fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY).maxLines(2).textAlign(TextAlign.Center)
            Text(`${this.pairingInfo.endpoint} · ${this.pairingCountdownSec}s 后自动刷新`)
              .fontSize(12.5).fontColor(TvColors.TEXT_MUTED).maxLines(1)
          } else {
            Text(this.statusText)
              .fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY).maxLines(2).textAlign(TextAlign.Center)
          }

          TvPillButton({
            label: '刷新二维码',
            leadingSymbol: $r('sys.symbol.arrow_clockwise'),
            primary: true,
            onTap: () => {
              this.startPairing().catch(() => {});
              this.statusText = '二维码已刷新，请使用手机扫码';
            }
          })
        }
        .width(256)
        .padding({ left: 18, right: 18, top: 18, bottom: 18 })
        .borderRadius(26)
        .backgroundColor(TvColors.GLASS_SURFACE)
        .border({ width: 0.8, color: TvColors.HAIRLINE })
        .alignItems(HorizontalAlign.Center)

        // 右侧：无外框通透排版（官方 Logo + 标题 + mDNS 发现实例 + 最近实例 + 莹白手动登录按钮）
        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Image($r('app.media.brandmark'))
              .width(28).height(28).borderRadius(7)
            Text('MoviePilot')
              .fontSize(18).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
          }

          Column({ space: 6 }) {
            Text('连接你的家庭影院')
              .fontSize(32).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
            Text('使用手机扫描左侧二维码快速配对，或选择局域网发现的 MoviePilot 实例。')
              .fontSize(14).lineHeight(20).fontColor(TvColors.TEXT_SECONDARY)
          }.alignItems(HorizontalAlign.Start)

          // 局域网 mDNS 自动发现区
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.wifi')).fontSize(15).fontColor([TvColors.ACCENT])
            Text(this.discoveredServers.length > 0
              ? `局域网已发现 ${this.discoveredServers.length} 个实例`
              : (this.scanningLan ? '正在扫描局域网 MoviePilot 实例…' : '局域网自动发现'))
              .fontSize(13).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_SECONDARY)
            Blank()
            TvPillButton({
              label: '重新扫描',
              leadingSymbol: $r('sys.symbol.arrow_clockwise'),
              ghost: true,
              onTap: () => { this.startMdnsDiscovery(); }
            })
          }.width('100%').alignItems(VerticalAlign.Center)

          if (this.discoveredServers.length > 0) {
            Column({ space: 8 }) {
              ForEach(this.discoveredServers.slice(0, 3), (item: TvDiscoveredServer) => {
                Row() {
                  Column({ space: 3 }) {
                    Row({ space: 7 }) {
                      Column().width(7).height(7).borderRadius(4).backgroundColor(TvColors.ACCENT)
                      Text(item.name).fontSize(14).fontWeight(FontWeight.Medium)
                        .fontColor(this.focusedCardId === `mdns_${item.url}` ? TvColors.PRIMARY_INK : '#FFFFFF')
                      Text('局域网发现').fontSize(12.5)
                        .fontColor(this.focusedCardId === `mdns_${item.url}` ? '#B80A0C12' : TvColors.TEXT_MUTED)
                    }
                    Text(item.url).fontSize(13)
                      .fontColor(this.focusedCardId === `mdns_${item.url}` ? '#CC0A0C12' : TvColors.TEXT_SECONDARY)
                  }.alignItems(HorizontalAlign.Start)
                  Blank()
                  SymbolGlyph($r('sys.symbol.chevron_forward'))
                    .fontSize(15)
                    .fontColor([this.focusedCardId === `mdns_${item.url}` ? TvColors.PRIMARY_INK : TvColors.TEXT_MUTED])
                }
                .width('100%')
                .padding({ left: 18, right: 18, top: 12, bottom: 12 })
                .borderRadius(15)
                .backgroundColor(this.focusedCardId === `mdns_${item.url}` ? '#FFFFFFFF' : '#18FFFFFF')
                .border({ width: 2, color: this.focusedCardId === `mdns_${item.url}` ? '#FFFFFF' : TvColors.HAIRLINE })
                .scale({ x: this.focusedCardId === `mdns_${item.url}` ? 1.02 : 1.0, y: this.focusedCardId === `mdns_${item.url}` ? 1.02 : 1.0 })
                .animation({ duration: 160, curve: Curve.EaseOut })
                .accessibilityText(`选择局域网发现的实例 ${item.name} ${item.url}`)
                .focusable(true)
                .onFocus(() => { this.focusedCardId = `mdns_${item.url}`; })
                .onBlur(() => { if (this.focusedCardId === `mdns_${item.url}`) { this.focusedCardId = ''; } })
                .onKeyEvent((e: KeyEvent) => {
                  if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.openManualForServer(item.url); }
                })
                .onClick(() => { this.openManualForServer(item.url); })
              }, (item: TvDiscoveredServer) => `mdns_${item.name}_${item.url}`)
            }.width('100%')
          }

          // 仅存在真实历史服务器时展示「最近连接实例」，严禁伪造假 IP
          if (this.lastServer.length > 0) {
            Row() {
              Column({ space: 3 }) {
                Row({ space: 7 }) {
                  Column().width(7).height(7).borderRadius(4).backgroundColor(TvColors.SUCCESS)
                  Text('最近连接实例').fontSize(14).fontWeight(FontWeight.Medium)
                    .fontColor(this.focusedCardId === 'recent_server' ? TvColors.PRIMARY_INK : '#FFFFFF')
                  Text('HarmonyOS 智慧屏').fontSize(12.5)
                    .fontColor(this.focusedCardId === 'recent_server' ? '#B80A0C12' : TvColors.TEXT_MUTED)
                }
                Text(this.lastServer).fontSize(13)
                  .fontColor(this.focusedCardId === 'recent_server' ? '#CC0A0C12' : TvColors.TEXT_SECONDARY)
              }.alignItems(HorizontalAlign.Start)
              Blank()
              SymbolGlyph($r('sys.symbol.chevron_forward'))
                .fontSize(15)
                .fontColor([this.focusedCardId === 'recent_server' ? TvColors.PRIMARY_INK : TvColors.TEXT_MUTED])
            }
            .width('100%')
            .padding({ left: 18, right: 18, top: 13, bottom: 13 })
            .borderRadius(15)
            .backgroundColor(this.focusedCardId === 'recent_server' ? '#FFFFFFFF' : '#18FFFFFF')
            .border({ width: 2, color: this.focusedCardId === 'recent_server' ? '#FFFFFF' : TvColors.HAIRLINE })
            .scale({ x: this.focusedCardId === 'recent_server' ? 1.02 : 1.0, y: this.focusedCardId === 'recent_server' ? 1.02 : 1.0 })
            .animation({ duration: 160, curve: Curve.EaseOut })
            .accessibilityText(`连接最近使用的实例 ${this.lastServer}`)
            .focusable(true)
            .onFocus(() => { this.focusedCardId = 'recent_server'; })
            .onBlur(() => { if (this.focusedCardId === 'recent_server') { this.focusedCardId = ''; } })
            .onKeyEvent((e: KeyEvent) => {
              if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.openManualForServer(this.lastServer, this.userInput, this.allowSelfSigned); }
            })
            .onClick(() => {
              this.openManualForServer(this.lastServer, this.userInput, this.allowSelfSigned);
            })
          }

          TvPillButton({
            label: '手动输入地址与账号',
            leadingSymbol: $r('sys.symbol.link'),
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
      .padding({ left: 60, right: 60, top: 28, bottom: 28 })
      .alignItems(VerticalAlign.Center)
      .enabled(!this.showManualModal)

      if (this.showManualModal) {
        Stack({ alignContent: Alignment.Center }) {
          Column().width('100%').height('100%').backgroundColor('#B804060C')
            .onClick(() => { if (!this.busy) { this.showManualModal = false; } })

          Column({ space: 12 }) {
            Text('连接 MoviePilot 服务')
              .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')

            Row({ space: 8 }) {
              Text('协议前缀').fontSize(13).fontColor(TvColors.TEXT_SECONDARY)
              TvPillButton({
                label: 'http://',
                selected: this.serverInput.toLowerCase().startsWith('http://'),
                selectedWhite: true,
                ghost: true,
                onTap: () => { this.applySchemePrefix('http://'); }
              })
              TvPillButton({
                label: 'https://',
                selected: this.serverInput.toLowerCase().startsWith('https://'),
                selectedWhite: true,
                ghost: true,
                onTap: () => { this.applySchemePrefix('https://'); }
              })
            }.width('100%').alignItems(VerticalAlign.Center)

            TextInput({ placeholder: '例如 http://nas.local:3000', text: this.serverInput })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(true))
              .height(44).fontSize(14).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
              .backgroundColor('#22FFFFFF').borderRadius(12)
              .onChange((v: string) => { this.serverInput = v; })
            TextInput({ placeholder: this.t('用户名'), text: this.userInput })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(true))
              .height(44).fontSize(14).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
              .backgroundColor('#22FFFFFF').borderRadius(12)
              .onChange((v: string) => { this.userInput = v; })
            TextInput({ placeholder: this.t('密码'), text: this.passInput })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(true))
              .type(InputType.Password)
              .height(44).fontSize(14).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
              .backgroundColor('#22FFFFFF').borderRadius(12)
              .onChange((v: string) => { this.passInput = v; })

            Row({ space: 10 }) {
              TvPillButton({
                label: this.allowSelfSigned ? '允许自签名 HTTPS · 已开启' : '允许自签名 HTTPS · 已关闭',
                leadingSymbol: $r(this.allowSelfSigned ? 'sys.symbol.checkmark_shield' : 'sys.symbol.lock_shield'),
                selected: this.allowSelfSigned,
                selectedWhite: true,
                onTap: () => { this.allowSelfSigned = !this.allowSelfSigned; }
              })
            }.width('100%')

            if (this.errorText.length > 0) {
              Text(this.errorText).fontSize(13).fontColor(TvColors.DANGER)
            }
            Row({ space: 12 }) {
              TvPillButton({ label: this.t('取消'), onTap: () => { if (!this.busy) { this.showManualModal = false; } } })
              TvPillButton({
                label: this.busy ? '正在连接…' : this.t('登录'),
                primary: true,
                onTap: () => { this.submitManualLogin().catch(() => {}); }
              })
            }.width('100%').justifyContent(FlexAlign.End)
          }
          .width(480).padding(26).borderRadius(24)
          .backgroundColor('#F0181A24')
          .border({ width: 0.9, color: TvColors.HAIRLINE })
        }.width('100%').height('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** 鸿蒙智慧屏账号与精简设置页（支持动态版本号、已保存成员快速切换、解码策略与图片缓存清理）。 */
@Component
export struct TvProfileView {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(PlaybackPreferencesStore.KEY_DECODE_MODE) decodeMode: string = 'hw_auto';
  @Prop userName: string = 'admin';
  @Prop serverUrl: string = '';
  onBack: () => void = () => {};
  onSwitchAccount: () => void = () => {};
  onAccountSwitched: () => void = () => {};
  onSignOut: () => void = () => {};

  @State private appVersionLabel: string = 'HarmonyOS TV';
  @State private savedServers: SavedServerEntry[] = [];
  @State private switchingUrl: string = '';
  @State private focusedServerId: string = '';
  @State private statusTip: string = '';

  aboutToAppear(): void {
    this.resolveAppVersion();
    this.loadSavedMembers().catch(() => {});
  }

  private t(key: string): string {
    return harmonyText(this.locale, this.getUIContext(), key);
  }

  private resolveAppVersion(): void {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info && info.versionName && info.versionName.length > 0) {
        this.appVersionLabel = `v${info.versionName} (HarmonyOS TV)`;
      }
    } catch {
      this.appVersionLabel = 'HarmonyOS TV';
    }
  }

  private async loadSavedMembers(): Promise<void> {
    try {
      this.savedServers = await NativeHuksStore.shared().loadServersList();
    } catch {
      this.savedServers = [];
    }
  }

  private async quickSwitchServer(entry: SavedServerEntry): Promise<void> {
    if (this.switchingUrl.length > 0) { return; }
    if (entry.url === this.serverUrl && entry.username === this.userName) {
      this.statusTip = '当前已在使用该实例账号';
      return;
    }
    this.switchingUrl = entry.url;
    this.statusTip = `正在切换至 ${entry.name}…`;
    try {
      const store = NativeHuksStore.shared();
      const cred = await store.loadCredentials(entry.url);
      if (!cred || !cred.username || !cred.password) {
        this.switchingUrl = '';
        this.statusTip = '该实例未保存密码，请重新登录';
        this.onSwitchAccount();
        return;
      }
      const repo = MoviePilotRepository.shared();
      repo.configureServer(entry.url, Boolean(entry.allowSelfSigned));
      const res = await repo.login(entry.url, cred.username, cred.password);
      if (!res.success) {
        this.switchingUrl = '';
        this.statusTip = res.message || '切换失败，请重新登录';
        return;
      }
      const ok = await repo.commitLogin(res, true, Boolean(entry.allowSelfSigned), null, false, (): boolean => true);
      if (ok) {
        MpImageLoader.clearCache();
        this.switchingUrl = '';
        this.statusTip = `已切换至 ${res.userName || cred.username}`;
        this.onAccountSwitched();
      } else {
        this.switchingUrl = '';
        this.statusTip = '保存切换后的会话失败';
      }
    } catch {
      this.switchingUrl = '';
      this.statusTip = '切换账号失败，请检查网络连接';
    }
  }

  @Builder
  private infoLine(label: string, val: string) {
    Row({ space: 14 }) {
      Text(label).fontSize(14).fontColor(TvColors.TEXT_SECONDARY)
      Blank()
      Text(val).fontSize(14).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_PRIMARY).maxLines(1)
    }.width('100%')
  }

  build() {
    Column({ space: 20 }) {
      Row({ space: 14 }) {
        TvPillButton({
          label: this.t('返回'),
          leadingSymbol: $r('sys.symbol.chevron_backward'),
          onTap: () => { this.onBack(); }
        })
        Text('成员与智慧屏设置')
          .fontSize(24).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
        Blank()
        if (this.statusTip.length > 0) {
          Text(this.statusTip)
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor(TvColors.GOLD)
            .padding({ left: 12, right: 12, top: 5, bottom: 5 })
            .borderRadius(999).backgroundColor('#30F6C358')
        }
      }.width('100%')

      Row({ space: 24 }) {
        Column({ space: 14 }) {
          Row({ space: 14 }) {
            Image($r('app.media.brandmark')).width(48).height(48).borderRadius(12)
            Column({ space: 3 }) {
              Text(this.userName || 'MoviePilot').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
              Text(this.serverUrl || '已连接实例').fontSize(13).fontColor(TvColors.TEXT_SECONDARY)
            }.alignItems(HorizontalAlign.Start)
          }

          if (this.savedServers.length > 0) {
            Text('快速切换已保存成员 / 实例')
              .fontSize(13.5).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_SECONDARY)
            Column({ space: 8 }) {
              ForEach(this.savedServers.slice(0, 4), (srv: SavedServerEntry) => {
                Row({ space: 10 }) {
                  Column().width(8).height(8).borderRadius(4)
                    .backgroundColor(srv.url === this.serverUrl ? TvColors.SUCCESS : TvColors.TEXT_MUTED)
                  Column({ space: 2 }) {
                    Text(`${srv.username || 'admin'} · ${srv.name}`)
                      .fontSize(13.5).fontWeight(FontWeight.Medium)
                      .fontColor(this.focusedServerId === srv.id ? TvColors.PRIMARY_INK : '#FFFFFF')
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(srv.url)
                      .fontSize(12.5)
                      .fontColor(this.focusedServerId === srv.id ? '#B80A0C12' : TvColors.TEXT_MUTED)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  if (this.switchingUrl === srv.url) {
                    LoadingProgress().width(18).height(18).color(TvColors.ACCENT)
                  } else if (srv.url === this.serverUrl) {
                    Text('当前')
                      .fontSize(12.5).fontWeight(FontWeight.Medium)
                      .fontColor(this.focusedServerId === srv.id ? TvColors.PRIMARY_INK : TvColors.SUCCESS)
                  }
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .borderRadius(14)
                .backgroundColor(this.focusedServerId === srv.id ? '#FFFFFFFF' : '#18FFFFFF')
                .border({ width: 2, color: this.focusedServerId === srv.id ? '#FFFFFF' : TvColors.HAIRLINE })
                .scale({ x: this.focusedServerId === srv.id ? 1.02 : 1.0, y: this.focusedServerId === srv.id ? 1.02 : 1.0 })
                .animation({ duration: 160, curve: Curve.EaseOut })
                .accessibilityText(`切换至 ${srv.username || 'admin'} ${srv.name}`)
                .focusable(true)
                .onFocus(() => { this.focusedServerId = srv.id; })
                .onBlur(() => { if (this.focusedServerId === srv.id) { this.focusedServerId = ''; } })
                .onKeyEvent((e: KeyEvent) => {
                  if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.quickSwitchServer(srv).catch(() => {}); }
                })
                .onClick(() => { this.quickSwitchServer(srv).catch(() => {}); })
              }, (srv: SavedServerEntry) => `saved_srv_${srv.id}_${srv.username}`)
            }.width('100%')
          }

          Blank().height(2)
          TvPillButton({
            label: '扫码 / 添加新账号',
            leadingSymbol: $r('sys.symbol.qrcode'),
            primary: true,
            fullWidth: true,
            onTap: () => { this.onSwitchAccount(); }
          })
          TvPillButton({
            label: '退出当前账号',
            leadingSymbol: $r('sys.symbol.power'),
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

        Column({ space: 14 }) {
          Text('播放与系统设置').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          this.infoLine('客户端版本', this.appVersionLabel)
          TvPillButton({
            label: this.decodeMode === 'sw_force' ? '视频解码 · 强制软解' : '视频解码 · 自动',
            leadingSymbol: $r('sys.symbol.gearshape'),
            fullWidth: true,
            onTap: () => { PlaybackPreferencesStore.setDecodeMode(this.decodeMode === 'sw_force' ? 'hw_auto' : 'sw_force'); }
          })
          TvPillButton({
            label: '清理图片缓存',
            leadingSymbol: $r('sys.symbol.trash'),
            fullWidth: true,
            onTap: () => {
              MpImageLoader.clearCache();
              this.statusTip = '已清理本地海报与封面缓存';
              try {
                this.getUIContext().getPromptAction().showToast({ message: '已清理图片缓存' });
              } catch {
                // ignore
              }
            }
          })
          this.infoLine('遥控交互', '方向键焦点 + 快捷键')
          this.infoLine('免密配对', '三端手机 App 扫一扫')
        }
        .layoutWeight(1)
        .padding(24).borderRadius(24)
        .backgroundColor(TvColors.GLASS_SURFACE)
        .border({ width: 0.8, color: TvColors.HAIRLINE })
        .alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(VerticalAlign.Top)
    }
    .width('100%').height('100%')
    .padding({ left: 48, right: 48, top: 24, bottom: 24 })
  }
}
