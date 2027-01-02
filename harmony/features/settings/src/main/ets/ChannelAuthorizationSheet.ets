import { pasteboard } from '@kit.BasicServicesKit';
import {
  MoviePilotRepository,
  MpAuthorizationBatchTarget,
  MpAuthorizationChannel,
  MpAuthorizationItem,
  isMpConflictError
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyCardGridSkeleton,
  HarmonyEntityLogo,
  HarmonyEntityLogoPill,
  HarmonyFormDivider,
  HarmonyFormInputRow,
  HarmonyFormSectionHeader,
  HarmonySegmentedSwitch,
  HarmonySheetHeader,
  HarmonyThemeColors,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';
import {
  CHANNEL_SCOPE_OPTIONS,
  visibleChannelScopes,
  ChannelLabeledOption,
  formatBindingCommand,
  scopeDisplayLabel
} from './ChannelSettingsHelper';

/**
 * 渠道授权管理与账号绑定半模态（对标 V3 `ChannelAuthorizationDialog.vue` 与 `ChannelBindingDialog.vue`）：
 * - 全员支持生成 5 分钟一次性绑定码并展示/复制 `绑定账号 <code>`；
 * - 管理员支持状态分栏筛选（待审批/已授权/已停用/全部）、直接添加成员、编辑角色与权限范围、物理删除（携带版本时间戳与已授权二次确认）以及批量审批/拒绝/停用/删除。
 */
@Component
export struct ChannelAuthorizationSheet {
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop isSuperuser: boolean = false;
  @Prop embeddedInMembersPage: boolean = false;
  @Prop @Watch('onExternalAddTrigger') externalAddTrigger: number = 0;
  @Prop @Watch('onExternalBatchTrigger') externalBatchTrigger: number = 0;
  onBatchModeChange: (active: boolean) => void = () => {};
  onClose: () => void = () => {};
  onUpdated: (items: MpAuthorizationItem[]) => void = () => {};

  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private feedback: string = '';
  @State private feedbackErr: boolean = false;

  // 一次性绑定码
  @State private bindingCode: string = '';
  @State private bindingGenerating: boolean = false;

  // 成员与通道数据
  @State private refreshing: boolean = false;
  @State private members: MpAuthorizationItem[] = [];
  @State private channels: MpAuthorizationChannel[] = [];
  // 0: 待审批, 1: 已授权, 2: 已停用
  @State private filterTab: number = 0;
  private hasAutoSelectedFilterTab: boolean = false;

  // 批量选择模式
  @State private batchMode: boolean = false;
  @State private selectedIds: string[] = [];

  // 子表单模式：'' | 'create' | 'edit'
  @State private formMode: string = '';
  @State private editMemberId: string = '';
  @State private draftChannelId: string = '';
  @State private draftSenderId: string = '';
  @State private draftDisplayName: string = '';
  @State private draftStatus: string = 'approved';
  @State private draftRole: string = 'member';
  @State private draftScopes: string[] = [];

  private disposed: boolean = false;

  /** 进入授权页后读取成员及连接列表。 */
  aboutToAppear(): void {
    this.disposed = false;
    if (this.isSuperuser) {
      this.reloadSnapshot();
    }
  }

  /** 响应外部顶栏加号图标打开新增授权表单。 */
  private onExternalAddTrigger(): void {
    if (this.externalAddTrigger > 0 && this.isSuperuser) {
      this.openCreateMember();
    }
  }

  /** 响应外部顶栏图标切换批量审批选择态。 */
  private onExternalBatchTrigger(): void {
    if (this.externalBatchTrigger > 0 && this.isSuperuser) {
      this.batchMode = !this.batchMode;
      this.selectedIds = [];
      this.onBatchModeChange(this.batchMode);
    }
  }

  /** 离开授权页时作废旧请求。 */
  aboutToDisappear(): void {
    this.disposed = true;
  }

  /** 读取当前渠道的授权快照和连接选项。 */
  private async reloadSnapshot(): Promise<void> {
    if (!this.isSuperuser) { return; }
    this.loading = true;
    try {
      const snapshot = await MoviePilotRepository.shared().fetchAuthorizationSnapshot();
      if (this.disposed) { return; }
      this.members = snapshot.members;
      this.channels = snapshot.channels;
      if (!this.hasAutoSelectedFilterTab) {
        this.hasAutoSelectedFilterTab = true;
        const pendingCnt = snapshot.members.filter((m: MpAuthorizationItem) => m.status === 'pending').length;
        const approvedCnt = snapshot.members.filter((m: MpAuthorizationItem) => m.status === 'approved').length;
        if (pendingCnt === 0 && approvedCnt > 0) {
          this.filterTab = 1;
        }
      }
      this.onUpdated(snapshot.members);
      // 保留仍存在的选中项
      const validIds = new Set<string>(snapshot.members.map((m: MpAuthorizationItem) => m.id));
      this.selectedIds = this.selectedIds.filter((id: string) => validIds.has(id));
    } catch (error) {
      if (!this.disposed) {
        this.feedbackErr = true;
        this.feedback = (error as Error).message || '加载渠道授权失败';
      }
    } finally {
      if (!this.disposed) {
        this.loading = false;
        this.refreshing = false;
      }
    }
  }

  /** 为选定的渠道生成绑定指令。 */
  private async generateBindingCode(): Promise<void> {
    if (this.bindingGenerating) { return; }
    this.bindingGenerating = true;
    this.feedback = '';
    this.feedbackErr = false;
    try {
      const res = await MoviePilotRepository.shared().generateAuthorizationCode();
      if (this.disposed) { return; }
      this.bindingCode = res.code;
      this.feedbackErr = false;
      this.feedback = res.message;
      if (this.isSuperuser) {
        await this.reloadSnapshot();
      }
    } catch (error) {
      this.feedbackErr = true;
      this.feedback = (error as Error).message || '生成绑定码失败';
    } finally {
      this.bindingGenerating = false;
    }
  }

  /** 将当前绑定指令写入系统剪贴板。 */
  private copyBindingCommand(): void {
    const cmd = formatBindingCommand(this.bindingCode);
    if (cmd.length === 0) { return; }
    try {
      const pbData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, cmd);
      pasteboard.getSystemPasteboard().setData(pbData);
      this.feedbackErr = false;
      this.feedback = `已复制命令「${cmd}」到剪贴板`;
    } catch {
      this.feedbackErr = true;
      this.feedback = '复制失败，请手动输入绑定命令';
    }
  }

  private statusCount(tab: number): number {
    if (tab === 0) {
      return this.members.filter((m: MpAuthorizationItem) => m.status === 'pending').length;
    }
    if (tab === 1) {
      return this.members.filter((m: MpAuthorizationItem) => m.status === 'approved').length;
    }
    return this.members.filter((m: MpAuthorizationItem) => m.status === 'disabled' || m.status === 'rejected').length;
  }

  private filterTabOptions(): string[] {
    const p = this.statusCount(0);
    const a = this.statusCount(1);
    const d = this.statusCount(2);
    return [
      p > 0 ? `待审批 ${p}` : '待审批',
      a > 0 ? `已授权 ${a}` : '已授权',
      d > 0 ? `已停用 ${d}` : '已停用'
    ];
  }

  /** 按当前筛选条件返回授权成员。 */
  private filteredMembers(): MpAuthorizationItem[] {
    if (this.filterTab === 0) {
      return this.members.filter((m: MpAuthorizationItem) => m.status === 'pending');
    }
    if (this.filterTab === 1) {
      return this.members.filter((m: MpAuthorizationItem) => m.status === 'approved');
    }
    return this.members.filter((m: MpAuthorizationItem) => m.status === 'disabled' || m.status === 'rejected');
  }

  /** 按照实例能力初始化新成员草稿。 */
  private openCreateMember(): void {
    const firstEnabled = this.channels.find((c: MpAuthorizationChannel) => c.enabled) ?? (this.channels.length > 0 ? this.channels[0] : null);
    this.formMode = 'create';
    this.editMemberId = '';
    this.draftChannelId = firstEnabled ? firstEnabled.id : '';
    this.draftSenderId = '';
    this.draftDisplayName = '';
    this.draftStatus = 'approved';
    this.draftRole = 'member';
    this.draftScopes = visibleChannelScopes(['search', 'subscribe', 'download'], this.resourceSearchEnable);
    this.feedback = '';
  }

  /** 保留既有成员的原始权限，以便无损修改其他字段。 */
  private openEditMember(item: MpAuthorizationItem): void {
    this.formMode = 'edit';
    this.editMemberId = item.id;
    this.draftChannelId = item.notificationId ?? '';
    this.draftSenderId = item.senderId ?? '';
    this.draftDisplayName = item.displayName || item.name;
    this.draftStatus = item.status === 'pending' ? 'approved' : item.status;
    this.draftRole = item.role === 'admin' ? 'admin' : 'member';
    this.draftScopes = item.scopes && item.scopes.length > 0 ? item.scopes.slice() : visibleChannelScopes(['search', 'subscribe', 'download'], this.resourceSearchEnable);
    this.feedback = '';
  }

  /** 切换成员草稿中的单项权限。 */
  private toggleDraftScope(scope: string): void {
    if (this.draftScopes.includes(scope)) {
      this.draftScopes = this.draftScopes.filter((s: string) => s !== scope);
    } else {
      const next = this.draftScopes.slice();
      next.push(scope);
      this.draftScopes = next;
    }
  }

  /** 仅为新审批成员授予当前可用的权限，保留已授权成员的既有设置。 */
  private async submitMemberForm(): Promise<void> {
    if (this.busy) { return; }
    const member = this.members.find((row: MpAuthorizationItem) => row.id === this.editMemberId);
    const scopes = this.formMode === 'edit' && member?.status === 'approved' ? this.draftScopes :
      visibleChannelScopes(this.draftScopes, this.resourceSearchEnable);
    if (scopes.length === 0) {
      this.feedbackErr = true;
      this.feedback = '请至少选择一项成员能力范围';
      return;
    }
    if (this.formMode === 'create' && (this.draftChannelId.length === 0 || this.draftSenderId.trim().length === 0)) {
      this.feedbackErr = true;
      this.feedback = '请选择通知实例并填写平台发送者 ID';
      return;
    }
    this.busy = true;
    this.feedback = '';
    this.feedbackErr = false;
    try {
      if (this.formMode === 'create') {
        await MoviePilotRepository.shared().createAuthorization(
          this.draftChannelId,
          this.draftSenderId.trim(),
          this.draftDisplayName.trim(),
          this.draftStatus,
          this.draftRole,
          scopes
        );
        this.feedback = '已添加并授权该渠道成员';
      } else {
        await MoviePilotRepository.shared().updateAuthorization(
          this.editMemberId,
          this.draftStatus,
          this.draftRole,
          scopes
        );
        this.feedback = '已更新渠道成员授权';
      }
      this.formMode = '';
      this.feedbackErr = false;
      await this.reloadSnapshot();
    } catch (error) {
      this.feedbackErr = true;
      this.feedback = (error as Error).message || '保存渠道授权失败';
    } finally {
      this.busy = false;
    }
  }

  /** 物理删除单条授权记录，已授权成员须明确二次确认。 */
  private confirmHardDelete(item: MpAuthorizationItem): void {
    const isApproved = item.status === 'approved';
    this.getUIContext().showAlertDialog({
      title: isApproved ? '确认删除已授权成员' : '删除授权记录',
      message: isApproved
        ? `「${item.name}」当前处于已授权状态，删除后将立即撤销访问权限且不可恢复，确定继续吗？`
        : `确定永久删除「${item.name}」的渠道申请/记录吗？`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认删除',
        fontColor: '#E84855',
        action: () => {
          this.busy = true;
          MoviePilotRepository.shared().hardDeleteAuthorization(
            item.id,
            item.updatedAt ?? 0,
            isApproved
          ).then(async () => {
            this.feedbackErr = false;
            this.feedback = `已删除「${item.name}」`;
            await this.reloadSnapshot();
          }).catch(async (error: Error) => {
            this.feedbackErr = true;
            this.feedback = error.message || '删除失败';
            if (isMpConflictError(error)) {
              await this.reloadSnapshot();
            }
          }).finally(() => {
            this.busy = false;
          });
        }
      }
    });
  }

  /** 将成员加入或移出批量操作范围。 */
  private toggleBatchSelection(id: string): void {
    if (this.selectedIds.includes(id)) {
      this.selectedIds = this.selectedIds.filter((x: string) => x !== id);
    } else {
      const next = this.selectedIds.slice();
      next.push(id);
      this.selectedIds = next;
    }
  }

  /** 执行批量审批、拒绝、停用或删除（`POST /api/v1/authorization/batch`）。 */
  private triggerBatchAction(action: string): void {
    if (this.busy || this.selectedIds.length === 0) { return; }
    const targets: MpAuthorizationBatchTarget[] = [];
    let hasApproved = false;
    for (let i = 0; i < this.members.length; i++) {
      const m = this.members[i];
      if (this.selectedIds.includes(m.id)) {
        targets.push({ id: m.id, expectedUpdatedAt: m.updatedAt ?? 0 });
        if (m.status === 'approved') { hasApproved = true; }
      }
    }
    if (targets.length === 0) { return; }
    const actionLabel = action === 'approve' ? '批量批准' : (action === 'reject' ? '批量拒绝' : (action === 'disable' ? '批量停用' : '批量删除'));
    this.getUIContext().showAlertDialog({
      title: actionLabel,
      message: action === 'delete' && hasApproved
        ? `所选 ${targets.length} 条记录中包含已授权成员，确认永久删除吗？`
        : `确定对所选 ${targets.length} 条记录执行「${actionLabel}」吗？`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认执行',
        fontColor: action === 'approve' ? '#34C759' : '#E84855',
        action: () => {
          this.busy = true;
          MoviePilotRepository.shared().batchAuthorizations(
            action,
            targets,
            action === 'approve' ? visibleChannelScopes(['search', 'subscribe', 'download'], this.resourceSearchEnable) : undefined,
            action === 'delete' && hasApproved
          ).then(async () => {
            this.selectedIds = [];
            this.batchMode = false;
            this.onBatchModeChange(false);
            this.feedbackErr = false;
            this.feedback = `${actionLabel}完成`;
            await this.reloadSnapshot();
          }).catch(async (error: Error) => {
            this.feedbackErr = true;
            this.feedback = error.message || `${actionLabel}失败`;
            if (isMpConflictError(error)) {
              await this.reloadSnapshot();
            }
          }).finally(() => {
            this.busy = false;
          });
        }
      }
    });
  }

  /** 把成员审批状态转换为显示文字。 */
  private statusBadgeText(status: string): string {
    if (status === 'pending') { return '待审批'; }
    if (status === 'approved') { return '已授权'; }
    if (status === 'disabled') { return '已停用'; }
    return '已拒绝';
  }

  /** 根据成员审批状态选择徽标颜色。 */
  private statusBadgeColor(status: string): string {
    if (status === 'approved') { return '#34C759'; }
    if (status === 'pending') { return '#F29B38'; }
    return '#E84855';
  }

  /** 展示渠道绑定、授权成员与编辑表单。 */
  build() {
    Column({ space: 12 }) {
      if (!this.embeddedInMembersPage || this.formMode.length > 0) {
        HarmonySheetHeader({
          title: this.formMode === 'create'
            ? '直接添加渠道授权'
            : (this.formMode === 'edit'
              ? '编辑成员授权'
              : (!this.isSuperuser ? '渠道授权与绑定' : `渠道授权 (${this.members.length})`)),
          cancelText: this.formMode.length > 0 ? '返回' : '关闭',
          actionText: this.formMode.length > 0
            ? (this.busy ? '保存中' : '保存')
            : '',
          actionEnabled: this.formMode.length > 0 ? !this.busy : false,
          onCancel: () => {
            if (this.formMode.length > 0) {
              this.formMode = '';
              this.feedback = '';
            } else {
              this.onClose();
            }
          },
          onAction: () => {
            if (this.formMode.length > 0) {
              this.submitMemberForm();
            }
          }
        })
      }

      if (this.feedback.length > 0) {
        Text(this.feedback)
          .fontSize(12)
          .fontColor(this.feedbackErr ? '#E84855' : '#34C759')
          .width('100%')
      }

      if (this.formMode.length > 0) {
        Scroll() {
          Column({ space: 12 }) {
            this.buildMemberForm()
          }
          .width('100%')
          .padding({ bottom: 24 })
        }
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .width('100%')
      } else {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Column() {
              Column({ space: 12 }) {
                this.buildBindingCard()
                if (this.isSuperuser) {
                  this.buildMembersSection()
                }
              }
              .width('100%')
              .constraintSize(this.embeddedInMembersPage ? { maxWidth: HarmonyAdaptiveLayout.DASHBOARD_MAX_WIDTH_VP } : {})
              .padding({ bottom: this.embeddedInMembersPage ? 112 : 24 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
          }
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .width('100%')
          .height('100%')
        }
        .onRefreshing(() => {
          if (this.isSuperuser) {
            this.reloadSnapshot();
          } else {
            this.refreshing = false;
          }
        })
        .layoutWeight(1)
      }
    }
    .padding(this.embeddedInMembersPage ? { left: 16, right: 16, top: 4, bottom: 0 } : 20)
    .width('100%')
    .height('100%')
  }

  /** 展示绑定指令和复制操作。 */
  @Builder
  private buildBindingCard() {
    CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
      Column({ space: 10 }) {
        Text('外部机器人 / 渠道会话绑定')
          .fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
        Text('生成 5 分钟一次性关联码后，在本人渠道私聊中发送「绑定账号 关联码」即可完成身份关联。')
          .fontSize(12).fontColor(mpSecondaryText(this.isDark)).lineHeight(18).width('100%')

        if (this.bindingCode.length > 0) {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text('发送命令').fontSize(11).fontColor(mpSecondaryText(this.isDark))
              Text(formatBindingCommand(this.bindingCode))
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.accentHex)
                .maxLines(1)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Button('复制命令')
              .height(34).padding({ left: 14, right: 14 }).borderRadius(17)
              .fontSize(12).fontWeight(FontWeight.Bold)
              .backgroundColor(this.accentHex).fontColor(Color.White)
              .onClick(() => { this.copyBindingCommand(); })
          }
          .width('100%')
          .padding(12)
          .borderRadius(14)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
        }

        Button(this.bindingGenerating ? '正在生成绑定码…' : '生成 5 分钟绑定码')
          .width('100%').height(42).borderRadius(21)
          .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2C' : '18'))
          .fontColor(this.accentHex).fontWeight(FontWeight.Bold)
          .enabled(!this.bindingGenerating)
          .onClick(() => { this.generateBindingCode(); })
      }
    }
  }

  /** 展示成员状态、可操作权限与审批按钮。 */
  @Builder
  private buildMembersSection() {
    if (!this.embeddedInMembersPage) {
      Row({ space: 8 }) {
        Button('+ 直接授权')
          .layoutWeight(1).height(36).borderRadius(18).fontSize(12).fontWeight(FontWeight.Medium)
          .backgroundColor(this.accentHex).fontColor(Color.White)
          .onClick(() => { this.openCreateMember(); })
        Button(this.batchMode ? `退出批量 (${this.selectedIds.length})` : '批量管理')
          .layoutWeight(1).height(36).borderRadius(18).fontSize(12).fontWeight(FontWeight.Medium)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).fontColor(mpPrimaryText(this.isDark))
          .onClick(() => {
            this.batchMode = !this.batchMode;
            this.selectedIds = [];
            this.onBatchModeChange(this.batchMode);
          })
      }.width('100%')
    }

    HarmonySegmentedSwitch({
      options: this.filterTabOptions(),
      selectedIndex: this.filterTab,
      onSelect: (idx: number) => { this.filterTab = idx; }
    })

    if (this.batchMode && this.selectedIds.length > 0) {
      CinematicPanel({ panelPadding: 10, cornerRadius: 14 }) {
        Row({ space: 6 }) {
          Button('批准').layoutWeight(1).height(32).borderRadius(16).fontSize(12).backgroundColor('#34C759').fontColor(Color.White)
            .onClick(() => { this.triggerBatchAction('approve'); })
          Button('拒绝').layoutWeight(1).height(32).borderRadius(16).fontSize(12).backgroundColor('#F29B38').fontColor(Color.White)
            .onClick(() => { this.triggerBatchAction('reject'); })
          Button('停用').layoutWeight(1).height(32).borderRadius(16).fontSize(12).backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).fontColor(mpPrimaryText(this.isDark))
            .onClick(() => { this.triggerBatchAction('disable'); })
          Button('删除').layoutWeight(1).height(32).borderRadius(16).fontSize(12).backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark)).fontColor('#E84855')
            .onClick(() => { this.triggerBatchAction('delete'); })
        }.width('100%')
      }
    }

    if (this.loading && this.members.length === 0) {
      HarmonyCardGridSkeleton({
        variant: 'service',
        singleColumn: true,
        count: 3,
        horizontalPadding: 0,
        bottomPadding: 8
      })
    } else if (this.filteredMembers().length === 0) {
      CinematicPanel({ panelPadding: 20, cornerRadius: 16 }) {
        Text('当前分类下没有渠道授权记录')
          .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%').textAlign(TextAlign.Center)
      }
    } else {
      ForEach(this.filteredMembers(), (auth: MpAuthorizationItem) => {
        CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
          Column({ space: 8 }) {
            Row({ space: 10 }) {
              if (this.batchMode) {
                Checkbox({ name: auth.id })
                  .select(this.selectedIds.includes(auth.id))
                  .selectedColor(this.accentHex)
                  .onChange(() => { this.toggleBatchSelection(auth.id); })
              }
              HarmonyEntityLogo({
                kind: 'notification',
                value: auth.channel,
                logoSize: 32,
                cornerRadius: 8
              })
              Column({ space: 3 }) {
                Row({ space: 6 }) {
                  Text(auth.name).fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).maxLines(1)
                  NativeAdaptiveBadge({ text: this.statusBadgeText(auth.status), tintHex: this.statusBadgeColor(auth.status) })
                  if (auth.role === 'admin') {
                    NativeAdaptiveBadge({ text: '管理员', tintHex: '#AF52DE' })
                  }
                }
                Text(`${auth.source || auth.channel}${auth.senderId ? ' · ' + auth.senderId : ''}`)
                  .fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(1)
                if (auth.linkedUsername && auth.linkedUsername.length > 0) {
                  Text(`已关联账号：${auth.linkedUsername}`).fontSize(12).fontColor('#34C759')
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .onClick(() => {
                if (this.batchMode) {
                  this.toggleBatchSelection(auth.id);
                } else {
                  this.openEditMember(auth);
                }
              })
            }.width('100%')

            if (!this.batchMode) {
              Row({ space: 8 }) {
                if (auth.scopes && auth.scopes.length > 0) {
                  Text(visibleChannelScopes(auth.scopes, this.resourceSearchEnable).map((s: string) => scopeDisplayLabel(s)).join(' · '))
                    .fontSize(12).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1).maxLines(1)
                } else {
                  Blank()
                }
                if (auth.status !== 'approved') {
                  Button('批准')
                    .height(28).padding({ left: 10, right: 10 }).borderRadius(14).fontSize(12).fontWeight(FontWeight.Bold)
                    .backgroundColor('#34C759').fontColor(Color.White)
                    .onClick(async () => {
                      try {
                        const requested = auth.scopes && auth.scopes.length > 0 ? auth.scopes : ['search', 'subscribe', 'download'];
                        const allowed = visibleChannelScopes(requested, this.resourceSearchEnable);
                        if (allowed.length === 0) { this.openEditMember(auth); return; }
                        await MoviePilotRepository.shared().updateAuthorization(
                          auth.id,
                          'approved',
                          auth.role || 'member',
                          allowed
                        );
                        this.feedbackErr = false;
                        this.feedback = `已批准「${auth.name}」`;
                        await this.reloadSnapshot();
                      } catch (error) {
                        this.feedbackErr = true;
                        this.feedback = (error as Error).message || '审批失败';
                      }
                    })
                }
                Button('编辑')
                  .height(28).padding({ left: 10, right: 10 }).borderRadius(14).fontSize(12)
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).fontColor(mpPrimaryText(this.isDark))
                  .onClick(() => { this.openEditMember(auth); })
                Button('删除')
                  .height(28).padding({ left: 10, right: 10 }).borderRadius(14).fontSize(12)
                  .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark)).fontColor('#E84855')
                  .onClick(() => { this.confirmHardDelete(auth); })
              }.width('100%')
            }
          }
        }
      }, (auth: MpAuthorizationItem) => `auth_item_${auth.id}_${auth.status}_${auth.updatedAt ?? 0}_${this.batchMode}`)
    }
  }

  /** 仅展示本实例可配置的成员权限。 */
  @Builder
  private buildMemberForm() {
    if (this.formMode === 'create') {
      HarmonyFormSectionHeader({ title: '选择目标通知实例' })
      if (this.channels.length === 0) {
        CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
          Text('当前没有可用的交互通知实例，请先在通知渠道中启用交互功能。')
            .fontSize(12).fontColor(mpSecondaryText(this.isDark))
        }
      } else {
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
          ForEach(this.channels, (ch: MpAuthorizationChannel) => {
            HarmonyEntityLogoPill({
              kind: 'notification',
              value: ch.channel,
              title: `${ch.name}${ch.enabled ? '' : ' (未启用)'}`,
              selected: this.draftChannelId === ch.id,
              onTap: () => { this.draftChannelId = ch.id; }
            })
          }, (ch: MpAuthorizationChannel) => `auth_ch_${ch.id}`)
        }.width('100%')
      }

      CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
        Column() {
          HarmonyFormInputRow({
            label: '发送者 ID',
            value: this.draftSenderId,
            placeholder: '完整平台用户 ID（非群 ID）',
            onChange: (v: string) => { this.draftSenderId = v; }
          })
          HarmonyFormDivider()
          HarmonyFormInputRow({
            label: '显示备注',
            value: this.draftDisplayName,
            placeholder: '选填，便于核对的昵称',
            onChange: (v: string) => { this.draftDisplayName = v; }
          })
        }.width('100%')
      }
    }

    HarmonyFormSectionHeader({ title: '授权状态' })
    Row({ space: 8 }) {
      NativeAdaptivePill({ title: '已授权', selected: this.draftStatus === 'approved', onTap: () => { this.draftStatus = 'approved'; } })
      NativeAdaptivePill({ title: '已停用', selected: this.draftStatus === 'disabled', onTap: () => { this.draftStatus = 'disabled'; } })
      NativeAdaptivePill({ title: '已拒绝', selected: this.draftStatus === 'rejected', onTap: () => { this.draftStatus = 'rejected'; } })
    }.width('100%')

    HarmonyFormSectionHeader({ title: '成员角色' })
    Row({ space: 8 }) {
      NativeAdaptivePill({ title: '普通成员', selected: this.draftRole === 'member', onTap: () => { this.draftRole = 'member'; } })
      NativeAdaptivePill({ title: '管理员', selected: this.draftRole === 'admin', onTap: () => { this.draftRole = 'admin'; } })
    }.width('100%')

    HarmonyFormSectionHeader({ title: '授权能力范围' })
    CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
      Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
        ForEach(CHANNEL_SCOPE_OPTIONS.filter((opt: ChannelLabeledOption) => visibleChannelScopes([opt.value], this.resourceSearchEnable).length > 0), (sc: ChannelLabeledOption) => {
          NativeAdaptivePill({
            title: sc.label,
            selected: this.draftScopes.includes(sc.value),
            onTap: () => { this.toggleDraftScope(sc.value); }
          })
        }, (sc: ChannelLabeledOption) => `auth_sc_${sc.value}`)
      }.width('100%')
    }
  }
}
