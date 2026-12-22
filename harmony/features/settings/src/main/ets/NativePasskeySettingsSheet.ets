import { common } from '@kit.AbilityKit';
import { MoviePilotRepository, NativePasskeyAuthenticator, NativePasskeyInfo } from '@moviepilot/core_rust_bridge';
import {
  HarmonySheetHeader,
  NativeAdaptivePill,
  CinematicPanel,
  HarmonyFormDivider,
  HarmonyFormInputRow,
  HarmonyFormSectionHeader,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';

/** 当前实例账号的系统通行密钥管理；关闭弹窗后不提交迟到的系统注册结果。 */
@Component
export struct NativePasskeySettingsSheet {
  isDark: boolean = true;
  onClose: () => void = () => {};
  @State private keys: NativePasskeyInfo[] = [];
  @State private name: string = '';
  @State private password: string = '';
  @State private deletingID: number = 0;
  @State private available: boolean = false;
  @State private unavailableReason: string | null = null;
  @State private loading: boolean = true;
  @State private busy: boolean = false;
  @State private message: string = '';
  private active: boolean = false;
  private sessionGeneration: number = -1;

  /** 仅在弹窗存活时更新当前账号的数据。 */
  aboutToAppear(): void {
    this.active = true;
    this.sessionGeneration = MoviePilotRepository.shared().nativePasskeySession();
    this.reload();
  }

  /** 密码与挂起操作不跨弹窗保存；FIDO2 暂无取消 API，迟到结果直接丢弃。 */
  aboutToDisappear(): void {
    this.active = false;
    this.password = '';
    this.deletingID = 0;
    this.keys = [];
  }

  /** 会话变化时关闭旧账号的管理弹窗，不把旧列表或确认框绑定到新实例。 */
  private isCurrentSession(): boolean {
    if (!this.active) { return false; }
    if (this.sessionGeneration >= 0
      && MoviePilotRepository.shared().nativePasskeySession() === this.sessionGeneration) { return true; }
    this.active = false;
    this.password = '';
    this.keys = [];
    this.onClose();
    return false;
  }

  /** 根据设备能力与服务端探测原因给出可直接操作的提示。 */
  private unavailableHint(): string {
    switch (this.unavailableReason) {
      case 'unsupported_device':
        return '当前设备系统暂不支持原生通行密钥（需 HarmonyOS 6.0 及以上）。';
      case 'instance_url_not_configured':
        return '请管理员在此确认当前地址，启用本实例的原生通行密钥。';
      case 'instance_url_mismatch':
        return '当前地址尚未启用，请管理员确认，或切换到已启用的实例地址。';
      case 'platform_not_configured':
        return '当前服务端暂未开启此平台的原生通行密钥支持。';
      case 'backend_outdated':
        return '当前服务端版本暂不支持原生通行密钥，请先将 MoviePilot 升级到最新版本。';
      default:
        return '当前实例尚未启用原生通行密钥。';
    }
  }

  /** 读取可注册状态与当前用户凭据，旧后端缺少能力时仍保留旧记录。 */
  private async reload(): Promise<void> {
    if (!this.isCurrentSession()) { return; }
    this.loading = true;
    try {
      const repository = MoviePilotRepository.shared();
      const status = await repository.nativePasskeyRegistrationStatus(this.sessionGeneration);
      const keys = await repository.fetchPasskeys(this.sessionGeneration);
      if (!this.isCurrentSession()) { return; }
      if (!NativePasskeyAuthenticator.isSupported()) {
        this.available = false;
        this.unavailableReason = 'unsupported_device';
      } else {
        this.available = status.available;
        this.unavailableReason = status.reason;
      }
      this.keys = keys;
    } catch {
      if (this.isCurrentSession()) { this.message = '读取通行密钥失败，请稍后重试。'; }
    } finally {
      if (this.isCurrentSession()) { this.loading = false; }
    }
  }

  /** 缺失入口时只向当前已认证管理员提供显式确认操作。 */
  private canConfirmInstance(): boolean {
    return MoviePilotRepository.shared().isSuperuser
      && (this.unavailableReason === 'instance_url_not_configured' || this.unavailableReason === 'instance_url_mismatch');
  }

  /** 系统确认框中展示真实地址，用户确认前不向后台写入允许列表。 */
  private confirmInstance(): void {
    if (!this.isCurrentSession() || this.busy || !this.canConfirmInstance()) { return; }
    this.getUIContext().showAlertDialog({
      title: '启用当前地址',
      message: '确认允许通过以下地址使用通行密钥登录当前实例：\n' + MoviePilotRepository.shared().baseUrl,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '启用', action: () => { this.enableInstance(); } }
    });
  }

  /** 异步设置不跨实例，确认返回后重新探测第一把密钥的注册条件。 */
  private async enableInstance(): Promise<void> {
    if (!this.isCurrentSession() || this.busy || !this.canConfirmInstance()) { return; }
    this.busy = true;
    this.message = '';
    try {
      await MoviePilotRepository.shared().confirmNativePasskeyInstance(this.sessionGeneration);
      if (this.isCurrentSession()) { await this.reload(); }
    } catch {
      if (this.isCurrentSession()) { this.message = '启用失败，请确认管理员权限并更新服务端后重试。'; }
    } finally {
      if (this.isCurrentSession()) { this.busy = false; }
    }
  }

  /** 用户点击后只创建一次系统注册，失败或取消不回退浏览器。 */
  private async register(): Promise<void> {
    if (!this.isCurrentSession() || this.busy || !this.available) { return; }
    this.busy = true;
    this.message = '';
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      await MoviePilotRepository.shared().registerNativePasskey(this.name,
        (options: string) => NativePasskeyAuthenticator.register(context, options), () => this.isCurrentSession(), this.sessionGeneration);
      if (this.isCurrentSession()) { this.message = '通行密钥已添加。'; await this.reload(); }
    } catch (error) {
      if (this.isCurrentSession() && (error as Error).message !== 'canceled') {
        this.message = NativePasskeyAuthenticator.errorMessage((error as Error).message);
      }
    } finally {
      if (this.isCurrentSession()) { this.busy = false; }
    }
  }

  /** 密码仅用于服务端单次确认；操作发出后立即从输入状态清空。 */
  private async deleteSelected(): Promise<void> {
    if (!this.isCurrentSession() || this.deletingID <= 0 || this.busy) { return; }
    const id = this.deletingID;
    const password = this.password;
    this.deletingID = 0;
    this.password = '';
    this.busy = true;
    try {
      await MoviePilotRepository.shared().deletePasskey(id, password, this.sessionGeneration);
      if (this.isCurrentSession()) { await this.reload(); }
    } catch {
      if (this.isCurrentSession()) { this.message = '删除失败，请检查登录密码后重试。'; }
    } finally {
      if (this.isCurrentSession()) { this.busy = false; }
    }
  }

  /** 删除经系统确认框二次确认，密码输入卡片只负责收集本次确认密码。 */
  private confirmDelete(): void {
    if (!this.isCurrentSession() || this.deletingID <= 0 || this.busy || !this.password) { return; }
    this.getUIContext().showAlertDialog({
      title: '删除通行密钥',
      message: '确认后仅删除当前实例中的记录，系统密码管理器中的密钥可另行移除。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', action: () => { this.deleteSelected(); } }
    });
  }

  /** 沿用原生设置页的半模态和分组卡片，不引入业务网页。 */
  build() {
    Column({ space: 16 }) {
      HarmonySheetHeader({ title: '通行密钥', cancelText: '完成', onCancel: this.onClose })
      Scroll() {
        Column({ space: 16 }) {
          Text('网页密钥继续保留。添加原生密钥后，即可在 App 内直接登录当前实例。')
            .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          if (this.message) { Text(this.message).fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%') }
          if (this.loading) { LoadingProgress().width(28).height(28) }
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              HarmonyFormInputRow({
                label: '密钥名称',
                value: this.name,
                placeholder: '如：HarmonyOS 设备',
                enabledInput: !this.busy,
                onChange: (value: string) => { this.name = value.slice(0, 100); }
              })
              HarmonyFormDivider()
              Column({ space: 10 }) {
                NativeAdaptivePill({ title: this.busy ? '处理中' : '添加通行密钥',
                  onTap: () => { if (!this.loading) { this.register(); } } })
                  .opacity(this.available && !this.busy ? 1 : 0.5)
                if (!this.loading && !this.available) {
                  Text(this.unavailableHint()).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                  if (this.canConfirmInstance()) {
                    NativeAdaptivePill({ title: '启用当前地址', onTap: () => { this.confirmInstance(); } }).opacity(this.busy ? 0.5 : 1)
                  }
                }
              }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 14 }).alignItems(HorizontalAlign.Start)
            }.width('100%')
          }
          ForEach(this.keys, (key: NativePasskeyInfo) => {
            CinematicPanel({ panelPadding: 16 }) {
              Row({ space: 12 }) {
                Text(key.name).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                Text(key.native ? 'App' : '网页').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                NativeAdaptivePill({ title: '删除', onTap: () => {
                  if (this.isCurrentSession() && !this.busy) { this.deletingID = key.id; this.password = ''; }
                } })
              }
            }
          }, (key: NativePasskeyInfo) => key.id.toString())
          if (this.deletingID > 0) {
            Column({ space: 8 }) {
              HarmonyFormSectionHeader({ title: '确认删除通行密钥' })
              CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
                Column() {
                  Text('确认后仅删除当前实例中的记录，系统密码管理器中的密钥可另行移除。')
                    .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                    .padding({ left: 16, right: 16, top: 12, bottom: 6 }).width('100%')
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: '登录密码',
                    value: this.password,
                    placeholder: '请输入当前账号密码',
                    isPassword: true,
                    onChange: (value: string) => { this.password = value; }
                  })
                  HarmonyFormDivider()
                  Row({ space: 12 }) {
                    NativeAdaptivePill({ title: '取消', onTap: () => { this.deletingID = 0; this.password = ''; } })
                    NativeAdaptivePill({ title: '删除', onTap: () => { this.confirmDelete(); } })
                  }.width('100%').padding({ left: 16, right: 16, top: 10, bottom: 12 })
                }.width('100%')
              }
            }.width('100%')
          }
          if (!this.loading && this.keys.length === 0) {
            Text('尚未添加通行密钥').fontSize(13).fontColor(mpSecondaryText(this.isDark))
          }
        }.width('100%').padding(16)
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
    }.width('100%').height('100%')
  }
}
