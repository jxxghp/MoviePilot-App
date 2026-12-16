import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  GITHUB_DEVICE_VERIFICATION_PAGE, MoviePilotRepository, MpGitHubDeviceCode, MpGitHubTokenStatus
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel, HarmonyAppearanceStore, HarmonyFormDivider, HarmonyFormInputRow, HarmonyFormValueRow,
  HarmonySheetHeader, harmonyText
} from '@moviepilot/design_system';

/** 高级设置的授权弹窗使用当前登录代次，离开时停止轮询及清空输入。 */
@Component
export struct GitHubAuthorizationSheet {
  @Prop isDark: boolean = true;
  @Prop owner: number = -1;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageProp(MoviePilotRepository.KEY_DASHBOARD_SESSION) @Watch('onSessionChanged') currentSession: number = -1;
  onClose: () => void = () => {};
  @State private status: MpGitHubTokenStatus | null = null;
  @State private code: MpGitHubDeviceCode | null = null;
  @State private feedback: string = '';
  @State private busy: boolean = false;
  @State private showToken: boolean = false;
  @State private token: string = '';
  private active: boolean = false;
  private pollingTimer: number = -1;

  /** 打开时独立读取状态。 */
  aboutToAppear(): void {
    this.active = true;
    this.reload();
  }

  /** 弹窗移除后丢弃迟到回执和本地敏感数据。 */
  aboutToDisappear(): void {
    this.active = false;
    this.stopPolling();
    this.token = '';
  }

  /** 换账号时同步关闭旧授权界面。 */
  private onSessionChanged(): void {
    if (this.currentSession !== this.owner) {
      this.aboutToDisappear();
      this.onClose();
    }
  }

  /** 当前设置会话必须仍有对应超级管理员权限。 */
  private owned(): boolean {
    return this.active && MoviePilotRepository.shared().canConfigureSystem(this.owner);
  }

  /** 读取当前实例的翻译。 */
  private t(key: string): string { return harmonyText(this.locale, this.getUIContext(), key); }

  /** 状态异常时优先提示重新授权，否则显示对应用户。 */
  private statusText(status: MpGitHubTokenStatus): string {
    if (status.needsReauthorization || (status.configured && status.valid === false)) {
      return this.t('需要重新授权');
    }
    return !status.configured ? this.t('未授权') : (status.login || this.t('已授权'));
  }

  /** 同一界面串行发起保存、刷新和撤销动作。 */
  private async run(action: () => Promise<void>): Promise<void> {
    if (this.busy || !this.owned()) { return; }
    this.busy = true;
    this.feedback = '';
    try {
      await action();
    } catch {
      if (this.owned()) { this.feedback = this.t('GitHub 授权请求失败，请重试'); }
    } finally {
      if (this.owned()) { this.busy = false; }
    }
  }

  /** 从服务端读取原始脱敏快照。 */
  private async readStatus(): Promise<void> {
    const value = await MoviePilotRepository.shared().gitHubTokenStatus(this.owner);
    if (this.owned()) { this.status = value; }
  }

  /** 状态读取失败后也能在当前弹窗重试。 */
  private reload(): void { this.run(async () => { await this.readStatus(); }); }

  /** 申请新授权码并从服务端要求的间隔开始轮询。 */
  private start(): void {
    this.run(async () => {
      const code = await MoviePilotRepository.shared().startGitHubDeviceAuthorization(this.owner);
      if (!this.owned()) { return; }
      this.showToken = false;
      this.token = '';
      this.code = code;
      const deadline = Date.now() + code.expiresIn * 1000;
      this.schedulePolling(code, deadline, code.intervalSeconds);
    });
  }

  /** 保留相对时限和后端建议间隔，仅安排一个定时请求。 */
  private schedulePolling(code: MpGitHubDeviceCode, deadline: number, interval: number): void {
    const remaining = Math.max(0, deadline - Date.now());
    const delay = Math.min(remaining, interval * 1000, 2147483647);
    this.pollingTimer = setTimeout(() => { this.poll(code, deadline, interval); }, delay);
  }

  /** 等待、限频及完成回执全部归属发起时的设备码。 */
  private async poll(code: MpGitHubDeviceCode, deadline: number, interval: number): Promise<void> {
    this.pollingTimer = -1;
    if (!this.ownsCode(code)) { return; }
    if (Date.now() >= deadline) {
      this.feedback = this.t('设备授权码已过期');
      this.stopPolling();
      return;
    }
    try {
      const result = await MoviePilotRepository.shared().pollGitHubDeviceAuthorization(this.owner, code.sessionId);
      if (!this.ownsCode(code)) { return; }
      if (result.state === 'pending' || result.state === 'slow_down') {
        const next = Math.max(code.intervalSeconds, result.retryAfter ?? interval);
        this.schedulePolling(code, deadline, next);
        return;
      }
      if (result.state === 'authorized') {
        const status = result.status ?? await MoviePilotRepository.shared().gitHubTokenStatus(this.owner);
        if (this.ownsCode(code)) { this.status = status; }
      } else {
        const key = result.state === 'expired' ? '设备授权码已过期' :
          (result.state === 'denied' ? 'GitHub 授权被拒绝' : 'GitHub 授权请求失败，请重试');
        this.feedback = result.message || this.t(key);
      }
    } catch {
      if (this.ownsCode(code)) { this.feedback = this.t('GitHub 授权请求失败，请重试'); }
    }
    if (this.ownsCode(code)) { this.stopPolling(); }
  }

  /** 同一实例的取消和重开也会使旧设备码失效。 */
  private ownsCode(code: MpGitHubDeviceCode): boolean {
    return this.owned() && this.code?.sessionId === code.sessionId;
  }

  /** 撤销当前设备码的定时器，迟到结果按会话编号丢弃。 */
  private stopPolling(): void {
    if (this.pollingTimer >= 0) { clearTimeout(this.pollingTimer); }
    this.pollingTimer = -1;
    this.code = null;
  }

  /** 按用户操作复制短授权码。 */
  private async copyCode(code: MpGitHubDeviceCode): Promise<void> {
    if (!this.ownsCode(code)) { return; }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code.userCode);
      await pasteboard.getSystemPasteboard().setData(data);
    } catch {
      if (this.ownsCode(code)) { this.feedback = this.t('复制授权码失败'); }
    }
  }

  /** 唤起浏览器访问固定的 GitHub 官方验证入口。 */
  private async openBrowser(code: MpGitHubDeviceCode): Promise<void> {
    if (!this.ownsCode(code)) { return; }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const want: Want = {
        action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: GITHUB_DEVICE_VERIFICATION_PAGE
      };
      await context.startAbility(want);
    } catch {
      if (this.ownsCode(code)) { this.feedback = this.t('无法打开 GitHub'); }
    }
  }

  /** 保存到服务端成功后清除表单输入。 */
  private save(): void {
    this.run(async () => {
      const value = await MoviePilotRepository.shared().saveGitHubToken(this.owner, this.token);
      if (!this.owned()) { return; }
      this.status = value;
      this.token = '';
      this.showToken = false;
    });
  }

  /** 防止记录误撤销，确认后回读服务端状态。 */
  private confirmDisconnect(): void {
    this.getUIContext().showAlertDialog({
      message: this.t('断开当前 GitHub 授权？'),
      autoCancel: true,
      primaryButton: { value: this.t('取消'), action: () => {} },
      secondaryButton: { value: this.t('断开授权'), fontColor: '#E84855', action: () => {
        this.run(async () => {
          await MoviePilotRepository.shared().disconnectGitHubAuthorization(this.owner);
          if (!this.owned()) { return; }
          this.status = null;
          this.showToken = false;
          this.token = '';
          await this.readStatus();
        });
      } }
    });
  }

  /** 使用既有的右侧值与动作行承载授权操作。 */
  @Builder
  private action(label: string, onTap: () => void) {
    HarmonyFormValueRow({ label: label, placeholder: '', onTap: onTap })
  }

  /** 与其它设置使用相同的半模态布局。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({ title: this.t('GitHub 授权'), cancelText: this.t('关闭'), onCancel: this.onClose })
      Scroll() {
        Column({ space: 12 }) {
          if (this.feedback.length > 0) {
            Text(this.feedback).fontSize(13).fontColor('#E84855').width('100%')
          }
          if (this.busy) { LoadingProgress().width(24).height(24) }
          if (this.status !== null) {
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormValueRow({ label: this.t('授权状态'), value: this.statusText(this.status), showChevron: false })
                HarmonyFormDivider()
                if (this.code !== null) {
                  HarmonyFormValueRow({ label: this.t('设备授权码'), value: this.code.userCode, showChevron: false })
                  HarmonyFormDivider()
                  this.action(this.t('复制授权码'), () => { if (this.code) { this.copyCode(this.code); } })
                  HarmonyFormDivider()
                  this.action(this.t('打开 GitHub'), () => { if (this.code) { this.openBrowser(this.code); } })
                  HarmonyFormDivider()
                  this.action(this.t('取消授权'), () => { this.stopPolling(); this.feedback = ''; })
                } else {
                  this.action(this.t('开始 GitHub 授权'), () => { this.start(); })
                  HarmonyFormDivider()
                  this.action(this.t('手动输入令牌'), () => { this.showToken = !this.showToken; this.token = ''; })
                  if (this.showToken) {
                    HarmonyFormDivider()
                    HarmonyFormInputRow({
                      label: this.t('GitHub 令牌'), value: this.token, placeholder: this.t('输入令牌'),
                      isPassword: true, onChange: (value: string) => { this.token = value; }
                    })
                    HarmonyFormDivider()
                    Row() {
                      this.action(this.t('保存令牌'), () => { this.save(); })
                    }.enabled(this.token.trim().length > 0 && this.token.trim().length <= 512)
                  }
                  if (this.status.configured) {
                    HarmonyFormDivider()
                    this.action(this.t('断开授权'), () => { this.confirmDisconnect(); })
                  }
                }
              }.width('100%').enabled(!this.busy)
            }
          } else if (!this.busy) {
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              this.action(this.t('重试'), () => { this.reload(); })
            }
          }
        }.width('100%').padding({ bottom: 20 })
      }.layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off).width('100%')
    }.padding(20).width('100%').height('100%')
  }
}
