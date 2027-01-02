import {
  MoviePilotRepository,
  MpOperationOutcome,
  MpUserItem,
  MpUserSavePayload,
  MpRemoteImage,
  userChannels,
  userCategories,
  userFeatures
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyCardGridSkeleton,
  HarmonyDynamicLight,
  HarmonyEntityLogo,
  HarmonyFormDivider,
  HarmonyFormInputRow,
  HarmonyFormSearchBar,
  HarmonyFormSectionHeader,
  HarmonyFormToggleRow,
  HarmonyPageHeader,
  HarmonyPillTabBar,
  HarmonySheetHeader,
  HarmonyThemeColors,
  NativeAdaptiveBadge,
  harmonyText,
  mpOnAccentText,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';
import {
  USER_PERMISSION_PRESETS,
  UserPermissionPresetOption,
  computeUserPermissionCounts,
  formatBoundChannelSummary,
  matchingUserPermissionPreset,
  presetUserCategories,
  tintHexWithAlpha,
  userPermissionCategoryMeta,
  userPermissionFeatureSummary,
  visibleUserPermissionFeatures
} from './UserPermissionHelpers';
import { ChannelAuthorizationSheet } from './ChannelAuthorizationSheet';

/**
 * 鸿蒙统一「成员与授权」页面（对齐 iOS `NativeMembersAndAuthPage` 与 Android `MembersAndAuthScreen`）：
 * 顶部分段胶囊切换「成员管理」与「渠道授权」，复用真实用户列表与渠道授权审批面板。
 */
@Component
export struct HarmonyMembersAndAuthPage {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) musicEnabled: boolean = true;
  @Prop isSuperuser: boolean = false;
  @Prop initialTab: number = 0; // 0: 成员管理, 1: 渠道授权
  onBack: () => void = () => {};
  onOpenUserManagerSheet: () => void = () => {};

  @State private selectedTab: number = 0;
  @State private authBatchMode: boolean = false;
  @State private authAddTrigger: number = 0;
  @State private authBatchTrigger: number = 0;
  @State private loadingUsers: boolean = true;
  @State private usersFailed: boolean = false;
  @State private users: MpUserItem[] = [];
  @State private query: string = '';

  // 内联新增/编辑成员与 RBAC 权限弹层状态
  @State private showUserEditorSheet: boolean = false;
  @State private userEditorCreate: boolean = false;
  @State private userEditorId: number = 0;
  @State private userEditorRawJson: string = '';
  @State private userEditorSelf: boolean = false;
  @State private userEditorOwner: number = -1;
  @State private userEditorName: string = '';
  @State private userEditorEmail: string = '';
  @State private userEditorPassword: string = '';
  @State private userEditorConfirmation: string = '';
  @State private userEditorActive: boolean = true;
  @State private userEditorSuperuser: boolean = false;
  @State private userEditorPermDiscovery: boolean = true;
  @State private userEditorPermSearch: boolean = true;
  @State private userEditorPermSubscribe: boolean = true;
  @State private userEditorPermLibrary: boolean = false;
  @State private userEditorPermAgent: boolean = false;
  @State private userEditorPermManage: boolean = false;
  @State private userEditorProfile: Record<string, string> = {};
  @State private userEditorFeatures: Record<string, boolean> = {};
  @State private showUserChannelsSection: boolean = false;
  @State private userEditorSaving: boolean = false;
  @State private userEditorError: string = '';
  @State private memberNotice: string = '';
  @State private memberNoticeErr: boolean = false;
  private userEditorRevision: number = 0;

  private t(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  aboutToAppear(): void {
    this.selectedTab = this.initialTab === 1 ? 1 : 0;
    this.loadUsers();
  }

  private async loadUsers(): Promise<void> {
    if (!this.isSuperuser) {
      this.loadingUsers = false;
      return;
    }
    this.loadingUsers = true;
    this.usersFailed = false;
    try {
      this.users = await MoviePilotRepository.shared().fetchUsers();
    } catch {
      this.usersFailed = true;
    } finally {
      this.loadingUsers = false;
    }
  }

  private filteredUsers(): MpUserItem[] {
    const q = this.query.trim().toLowerCase();
    if (q.length === 0) { return this.users; }
    return this.users.filter((u: MpUserItem) =>
      u.name.toLowerCase().includes(q) || (u.email || '').toLowerCase().includes(q)
    );
  }

  private filteredAdmins(): MpUserItem[] {
    return this.filteredUsers().filter((u: MpUserItem) => u.isSuperuser);
  }

  private filteredMembers(): MpUserItem[] {
    return this.filteredUsers().filter((u: MpUserItem) => !u.isSuperuser);
  }

  private userEditorProfileFields(): string[][] {
    return [['nickname', '昵称'], ...userChannels];
  }

  private userEditorOriginalSettings(): Record<string, Object> {
    if (!this.userEditorRawJson) { return {}; }
    try {
      const parsed = JSON.parse(this.userEditorRawJson) as Record<string, Object>;
      const raw = parsed ? parsed['settings'] : undefined;
      if (raw && typeof raw === 'object' && !Array.isArray(raw)) {
        return raw as Record<string, Object>;
      }
    } catch {
      // ignore
    }
    return {};
  }

  private userEditorOriginalFeature(key: string): boolean {
    if (!this.userEditorRawJson) { return true; }
    try {
      const parsed = JSON.parse(this.userEditorRawJson) as Record<string, Object>;
      const perms = parsed ? (parsed['permissions'] as Record<string, Object> | undefined) : undefined;
      const feats = perms ? (perms['features'] as Record<string, Object> | undefined) : undefined;
      if (feats && typeof feats === 'object' && feats[key] !== undefined) {
        return feats[key] !== false;
      }
    } catch {
      // ignore
    }
    return true;
  }

  private visibleUserFeatures(categoryKey: string): string[][] {
    return visibleUserPermissionFeatures(categoryKey, this.musicEnabled, this.resourceSearchEnable);
  }

  private selectUserCategory(categoryKey: string, enabled: boolean): void {
    const keys = this.visibleUserFeatures(categoryKey).map((item: string[]) => item[0]);
    this.setUserFeatures(keys, enabled);
  }

  private applyUserPermissionPreset(presetId: string): void {
    const categories = presetUserCategories(presetId, this.resourceSearchEnable);
    const catKeys = Object.keys(categories);
    const featureKeys: string[] = [];
    for (let i = 0; i < catKeys.length; i++) {
      const catKey = catKeys[i];
      const on = categories[catKey];
      this.setUserCategory(catKey, on);
      if (on) {
        const feats = this.visibleUserFeatures(catKey);
        for (let j = 0; j < feats.length; j++) {
          featureKeys.push(feats[j][0]);
        }
      }
    }
    if (featureKeys.length > 0) {
      this.setUserFeatures(featureKeys, true);
    }
  }

  private categorySymbolResource(categoryKey: string): Resource {
    if (categoryKey === 'discovery') { return $r('sys.symbol.square_grid_2x2'); }
    if (categoryKey === 'search') { return $r('sys.symbol.magnifyingglass'); }
    if (categoryKey === 'subscribe') { return $r('sys.symbol.bell'); }
    if (categoryKey === 'manage') { return $r('sys.symbol.slider_horizontal_2'); }
    if (categoryKey === 'library') { return $r('sys.symbol.play_round_rectangle'); }
    if (categoryKey === 'agent') { return $r('sys.symbol.star_fill'); }
    return $r('sys.symbol.checkmark_shield');
  }

  private boundChannelCount(): number {
    let count = 0;
    for (let i = 0; i < userChannels.length; i++) {
      const value = (this.userEditorProfile[userChannels[i][0]] ?? '').trim();
      if (value.length > 0) { count++; }
    }
    return count;
  }

  private userGrantedCategoryKeys(u: MpUserItem): string[] {
    if (u.isSuperuser) { return []; }
    const keys: string[] = [];
    if (u.permDiscovery !== false) { keys.push('discovery'); }
    if (this.resourceSearchEnable && u.permSearch !== false) { keys.push('search'); }
    if (u.permSubscribe !== false) { keys.push('subscribe'); }
    if (u.permLibrary === true) { keys.push('library'); }
    if (u.permAgent === true) { keys.push('agent'); }
    if (u.permManage === true) { keys.push('manage'); }
    return keys;
  }

  private updateProfileField(fieldKey: string, value: string): void {
    const next: Record<string, string> = {};
    const keys = Object.keys(this.userEditorProfile);
    for (let i = 0; i < keys.length; i++) {
      next[keys[i]] = this.userEditorProfile[keys[i]];
    }
    next[fieldKey] = value;
    this.userEditorProfile = next;
  }

  private userCategoryEnabled(categoryKey: string): boolean {
    if (categoryKey === 'discovery') { return this.userEditorPermDiscovery; }
    if (categoryKey === 'search') { return this.userEditorPermSearch; }
    if (categoryKey === 'subscribe') { return this.userEditorPermSubscribe; }
    if (categoryKey === 'library') { return this.userEditorPermLibrary; }
    if (categoryKey === 'agent') { return this.userEditorPermAgent; }
    if (categoryKey === 'manage') { return this.userEditorPermManage; }
    return false;
  }

  private setUserCategory(categoryKey: string, value: boolean): void {
    if (categoryKey === 'discovery') { this.userEditorPermDiscovery = value; }
    else if (categoryKey === 'search') { this.userEditorPermSearch = value; }
    else if (categoryKey === 'subscribe') { this.userEditorPermSubscribe = value; }
    else if (categoryKey === 'library') { this.userEditorPermLibrary = value; }
    else if (categoryKey === 'agent') { this.userEditorPermAgent = value; }
    else if (categoryKey === 'manage') { this.userEditorPermManage = value; }
  }

  private setUserFeatures(keys: string[], value: boolean): void {
    const next: Record<string, boolean> = {};
    const existingKeys = Object.keys(this.userEditorFeatures);
    for (let i = 0; i < existingKeys.length; i++) {
      next[existingKeys[i]] = this.userEditorFeatures[existingKeys[i]];
    }
    for (let i = 0; i < keys.length; i++) {
      next[keys[i]] = value;
    }
    this.userEditorFeatures = next;
  }

  private openInlineUserEditor(existing: MpUserItem | null): void {
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    this.userEditorOwner = owner;
    this.userEditorRevision++;
    const currentName = repo.currentUserName().toLowerCase();
    this.userEditorSelf = existing !== null && currentName.length > 0 && existing.name.toLowerCase() === currentName;
    this.userEditorCreate = existing === null;
    this.userEditorId = existing ? existing.id : 0;
    this.userEditorRawJson = existing?.rawJson ?? '';
    const originalSettings: Record<string, Object> = existing ? this.userEditorOriginalSettings() : {};
    const profile: Record<string, string> = {};
    const fields = this.userEditorProfileFields();
    for (let i = 0; i < fields.length; i++) {
      const key = fields[i][0];
      const val = originalSettings[key];
      profile[key] = val === null || val === undefined ? '' : String(val);
    }
    this.userEditorProfile = profile;
    const features: Record<string, boolean> = {};
    for (let i = 0; i < userFeatures.length; i++) {
      const key = userFeatures[i][0];
      features[key] = existing ? this.userEditorOriginalFeature(key) : true;
    }
    this.userEditorFeatures = features;
    this.userEditorName = existing ? existing.name : '';
    this.userEditorEmail = existing ? existing.email : '';
    this.userEditorPassword = '';
    this.userEditorConfirmation = '';
    this.userEditorActive = existing ? existing.isActive : true;
    this.userEditorSuperuser = existing ? existing.isSuperuser : false;
    this.userEditorPermDiscovery = existing ? (existing.permDiscovery !== false) : true;
    this.userEditorPermSearch = existing ? (existing.permSearch !== false) : true;
    this.userEditorPermSubscribe = existing ? (existing.permSubscribe !== false) : true;
    this.userEditorPermLibrary = existing ? (existing.permLibrary === true) : false;
    this.userEditorPermAgent = existing ? (existing.permAgent === true) : false;
    this.userEditorPermManage = existing ? (existing.permManage === true) : false;
    this.userEditorError = '';
    this.userEditorSaving = false;
    this.showUserChannelsSection = false;
    this.showUserEditorSheet = true;
  }

  private canSubmitUserForm(): boolean {
    if (this.userEditorSaving) { return false; }
    if (this.userEditorName.trim().length === 0) { return false; }
    if (this.userEditorCreate && this.userEditorPassword.trim().length === 0) { return false; }
    if (this.userEditorPassword !== this.userEditorConfirmation) { return false; }
    return true;
  }

  private async saveInlineUserForm(): Promise<void> {
    if (!this.canSubmitUserForm()) { return; }
    this.userEditorSaving = true;
    this.userEditorError = '';
    const revision = this.userEditorRevision;
    const repo = MoviePilotRepository.shared();
    const payload: MpUserSavePayload = {
      owner: this.userEditorOwner,
      id: this.userEditorCreate ? undefined : this.userEditorId,
      name: this.userEditorName.trim(),
      email: this.userEditorEmail.trim(),
      password: this.userEditorPassword,
      isActive: this.userEditorActive,
      isSuperuser: this.userEditorSuperuser,
      permDiscovery: this.userEditorPermDiscovery,
      permSearch: this.userEditorPermSearch,
      permSubscribe: this.userEditorPermSubscribe,
      permLibrary: this.userEditorPermLibrary,
      permAgent: this.userEditorPermAgent,
      permManage: this.userEditorPermManage,
      profile: this.userEditorProfile,
      featurePermissions: this.userEditorFeatures
    };
    const res = await repo.saveUser(payload, this.userEditorRawJson);
    if (revision !== this.userEditorRevision) { return; }
    this.userEditorSaving = false;
    this.userEditorPassword = '';
    this.userEditorConfirmation = '';
    if (!res.ok) {
      this.userEditorError = res.message;
      return;
    }
    this.showUserEditorSheet = false;
    this.memberNotice = res.message;
    this.memberNoticeErr = false;
    await this.loadUsers();
  }

  private currentEditingUser(): MpUserItem | null {
    if (this.userEditorCreate) { return null; }
    return this.users.find((u: MpUserItem) => u.id === this.userEditorId) ?? null;
  }

  private canDeleteEditingUser(u: MpUserItem): boolean {
    if (u.isSuperuser) { return false; }
    const currentName = MoviePilotRepository.shared().currentUserName().toLowerCase();
    return u.name.toLowerCase() !== currentName;
  }

  private confirmDeleteInlineUser(u: MpUserItem): void {
    if (!this.canDeleteEditingUser(u)) { return; }
    this.getUIContext().showAlertDialog({
      title: this.t('删除用户'),
      message: `确认删除普通用户「${u.name}」吗？删除后该账号将立即失效。`,
      autoCancel: true,
      primaryButton: { value: this.t('取消'), action: () => {} },
      secondaryButton: {
        value: this.t('删除用户'),
        fontColor: '#E84855',
        action: () => {
          const revision = this.userEditorRevision;
          MoviePilotRepository.shared().deleteUser(u).then((res: MpOperationOutcome) => {
            if (revision !== this.userEditorRevision) { return; }
            if (res.ok) {
              this.showUserEditorSheet = false;
              this.memberNotice = res.message;
              this.memberNoticeErr = false;
              this.loadUsers();
            } else {
              this.userEditorError = res.message;
            }
          });
        }
      }
    });
  }

  @Builder
  private inlineUserEditorSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.userEditorCreate ? this.t('新增用户') : this.t('编辑用户'),
        cancelText: this.t('取消'),
        actionText: this.userEditorSaving ? this.t('保存中') : this.t('保存'),
        actionEnabled: this.canSubmitUserForm(),
        onCancel: () => {
          if (!this.userEditorSaving) { this.showUserEditorSheet = false; }
        },
        onAction: () => { this.saveInlineUserForm(); }
      })

      Scroll() {
        Column({ space: 14 }) {
          if (this.userEditorError.length > 0) {
            CinematicPanel({ panelPadding: 11, cornerRadius: 12 }) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.xmark')).fontSize(15).fontColor(['#E84855'])
                Text(this.userEditorError).fontSize(12).fontColor('#E84855').layoutWeight(1)
              }.width('100%')
            }
          }

          if (!this.userEditorCreate || this.userEditorName.trim().length > 0) {
            CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
              Row({ space: 12 }) {
                if (this.currentEditingUser()?.avatar && (this.currentEditingUser()?.avatar ?? '').length > 0) {
                  MpRemoteImage({
                    src: MoviePilotRepository.shared().resolveImageUrl(this.currentEditingUser()!.avatar),
                    imgWidth: 44,
                    imgHeight: 44,
                    imgRadius: 22,
                    placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                  })
                } else {
                  HarmonyEntityLogo({
                    kind: 'avatar',
                    value: this.userEditorName.trim().length > 0 ? this.userEditorName.trim() : '新用户',
                    logoSize: 44,
                    cornerRadius: 22
                  })
                }
                Column({ space: 4 }) {
                  Row({ space: 6 }) {
                    Text(this.userEditorName.trim().length > 0 ? this.userEditorName.trim() : this.t('新用户'))
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    NativeAdaptiveBadge({
                      text: this.userEditorSuperuser ? this.t('超级管理员') : this.t('普通成员'),
                      tintHex: this.userEditorSuperuser ? '#7B61FF' : this.accentHex
                    })
                    if (!this.userEditorSelf) {
                      NativeAdaptiveBadge({
                        text: this.userEditorActive ? this.t('正常') : this.t('已停用'),
                        tintHex: this.userEditorActive ? '#34C759' : '#F29B38'
                      })
                    }
                  }
                  Text(
                    this.userEditorSuperuser
                      ? this.t('拥有全部系统配置与管理权限')
                      : `已开放 ${computeUserPermissionCounts(
                        (k: string) => this.userCategoryEnabled(k),
                        (k: string) => this.userEditorFeatures[k] !== false,
                        this.musicEnabled,
                        this.resourceSearchEnable
                      ).enabledCategories}/${computeUserPermissionCounts(
                        (k: string) => this.userCategoryEnabled(k),
                        (k: string) => this.userEditorFeatures[k] !== false,
                        this.musicEnabled,
                        this.resourceSearchEnable
                      ).totalCategories} 个模块 · ${computeUserPermissionCounts(
                        (k: string) => this.userCategoryEnabled(k),
                        (k: string) => this.userEditorFeatures[k] !== false,
                        this.musicEnabled,
                        this.resourceSearchEnable
                      ).enabledFeatures}/${computeUserPermissionCounts(
                        (k: string) => this.userCategoryEnabled(k),
                        (k: string) => this.userEditorFeatures[k] !== false,
                        this.musicEnabled,
                        this.resourceSearchEnable
                      ).totalFeatures} 项细分功能`
                  )
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }.width('100%')
            }
          }

          HarmonyFormSectionHeader({ title: this.t('账号资料') })
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              HarmonyFormInputRow({
                label: this.t('用户名'),
                value: this.userEditorName,
                placeholder: this.t('必填'),
                onChange: (v: string) => { this.userEditorName = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: this.t('昵称'),
                value: this.userEditorProfile['nickname'] ?? '',
                placeholder: this.t('可选'),
                onChange: (v: string) => { this.updateProfileField('nickname', v); }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: this.t('邮箱'),
                value: this.userEditorEmail,
                placeholder: this.t('可选'),
                inputType: InputType.Email,
                onChange: (v: string) => { this.userEditorEmail = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: this.userEditorCreate ? this.t('密码') : this.t('重置密码'),
                value: this.userEditorPassword,
                placeholder: this.userEditorCreate ? this.t('输入初始密码') : this.t('留空不修改'),
                isPassword: true,
                onChange: (v: string) => { this.userEditorPassword = v; }
              })
              if (this.userEditorCreate || this.userEditorPassword.length > 0 || this.userEditorConfirmation.length > 0) {
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: this.t('确认密码'),
                  value: this.userEditorConfirmation,
                  placeholder: this.t('再次输入密码'),
                  isPassword: true,
                  onChange: (v: string) => { this.userEditorConfirmation = v; }
                })
                if (this.userEditorConfirmation.length > 0 && this.userEditorPassword !== this.userEditorConfirmation) {
                  Text(this.t('两次密码不一致')).fontSize(12).fontColor('#E84855').padding({ left: 16, bottom: 10 })
                }
              }
            }.width('100%')
          }

          if (!this.userEditorSelf) {
            HarmonyFormSectionHeader({ title: this.t('状态与角色') })
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormToggleRow({
                  label: this.t('启用账号'),
                  subtitle: this.t('停用后该账号将无法登录与访问接口'),
                  checked: this.userEditorActive,
                  onChange: (v: boolean) => { this.userEditorActive = v; }
                })
                HarmonyFormDivider()
                HarmonyFormToggleRow({
                  label: this.t('超级管理员'),
                  subtitle: this.t('拥有全部后台管理权限，覆盖下方分项配置'),
                  checked: this.userEditorSuperuser,
                  onChange: (v: boolean) => { this.userEditorSuperuser = v; }
                })
              }.width('100%')
            }

            if (this.userEditorSuperuser) {
              CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
                Row({ space: 10 }) {
                  SymbolGlyph($r('sys.symbol.checkmark_shield'))
                    .fontSize(20)
                    .fontColor(['#7B61FF'])
                  Column({ space: 3 }) {
                    Text(this.t('已拥有全部权限'))
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(mpPrimaryText(this.isDark))
                    Text(this.t('超级管理员默认可访问所有功能模块、接口与系统设置，无需逐项勾选。'))
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }.width('100%').alignItems(VerticalAlign.Top)
              }
            } else {
              Row() {
                Text(this.t('功能权限'))
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpSecondaryText(this.isDark))
                Blank()
                NativeAdaptiveBadge({
                  text: `已启用 ${computeUserPermissionCounts(
                    (k: string) => this.userCategoryEnabled(k),
                    (k: string) => this.userEditorFeatures[k] !== false,
                    this.musicEnabled,
                    this.resourceSearchEnable
                  ).enabledCategories}/${computeUserPermissionCounts(
                    (k: string) => this.userCategoryEnabled(k),
                    (k: string) => this.userEditorFeatures[k] !== false,
                    this.musicEnabled,
                    this.resourceSearchEnable
                  ).totalCategories} 类 · ${computeUserPermissionCounts(
                    (k: string) => this.userCategoryEnabled(k),
                    (k: string) => this.userEditorFeatures[k] !== false,
                    this.musicEnabled,
                    this.resourceSearchEnable
                  ).enabledFeatures} 项`,
                  tintHex: this.accentHex
                })
              }
              .width('100%')
              .padding({ left: 6, right: 4 })

              Scroll() {
                Row({ space: 8 }) {
                  ForEach(USER_PERMISSION_PRESETS, (preset: UserPermissionPresetOption) => {
                    Button(preset.title)
                      .type(ButtonType.Capsule)
                      .height(34)
                      .padding({ left: 14, right: 14 })
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .backgroundColor(
                        matchingUserPermissionPreset(
                          (k: string) => this.userCategoryEnabled(k),
                          (k: string) => this.userEditorFeatures[k] !== false,
                          this.musicEnabled,
                          this.resourceSearchEnable
                        ) === preset.id ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark)
                      )
                      .fontColor(
                        matchingUserPermissionPreset(
                          (k: string) => this.userCategoryEnabled(k),
                          (k: string) => this.userEditorFeatures[k] !== false,
                          this.musicEnabled,
                          this.resourceSearchEnable
                        ) === preset.id ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark)
                      )
                      .onClick(() => { this.applyUserPermissionPreset(preset.id); })
                  }, (preset: UserPermissionPresetOption) => `ma_preset_${preset.id}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')

              ForEach(
                userCategories.filter((c: string[]) => c[0] !== 'search' || this.resourceSearchEnable),
                (category: string[]) => {
                  CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
                    Column() {
                      Row({ space: 11 }) {
                        Stack() {
                          SymbolGlyph(this.categorySymbolResource(category[0]))
                            .fontSize(17)
                            .fontColor([
                              this.userCategoryEnabled(category[0])
                                ? userPermissionCategoryMeta(category[0], category[1]).tintHex
                                : mpSecondaryText(this.isDark)
                            ])
                        }
                        .width(34)
                        .height(34)
                        .borderRadius(10)
                        .backgroundColor(
                          this.userCategoryEnabled(category[0])
                            ? tintHexWithAlpha(userPermissionCategoryMeta(category[0], category[1]).tintHex, '24')
                            : HarmonyThemeColors.chipFill(this.isDark)
                        )

                        Column({ space: 3 }) {
                          Row({ space: 6 }) {
                            Text(category[1])
                              .fontSize(15)
                              .fontWeight(FontWeight.Bold)
                              .fontColor(mpPrimaryText(this.isDark))
                            if (this.userCategoryEnabled(category[0]) && this.visibleUserFeatures(category[0]).length > 0) {
                              NativeAdaptiveBadge({
                                text: `${this.visibleUserFeatures(category[0]).filter((f: string[]) => this.userEditorFeatures[f[0]] !== false).length}/${this.visibleUserFeatures(category[0]).length}`,
                                tintHex: this.visibleUserFeatures(category[0]).filter((f: string[]) => this.userEditorFeatures[f[0]] !== false).length === 0
                                  ? '#E84855'
                                  : (this.visibleUserFeatures(category[0]).filter((f: string[]) => this.userEditorFeatures[f[0]] !== false).length < this.visibleUserFeatures(category[0]).length
                                    ? '#F29B38'
                                    : userPermissionCategoryMeta(category[0], category[1]).tintHex)
                              })
                            } else {
                              NativeAdaptiveBadge({
                                text: this.userCategoryEnabled(category[0]) ? this.t('已启用') : this.t('未启用'),
                                tintHex: this.userCategoryEnabled(category[0])
                                  ? userPermissionCategoryMeta(category[0], category[1]).tintHex
                                  : '#8E8E93'
                              })
                            }
                          }
                          Text(userPermissionCategoryMeta(category[0], category[1]).summary)
                            .fontSize(12)
                            .fontColor(mpSecondaryText(this.isDark))
                        }
                        .alignItems(HorizontalAlign.Start)
                        .layoutWeight(1)

                        Toggle({ type: ToggleType.Switch, isOn: this.userCategoryEnabled(category[0]) })
                          .selectedColor(userPermissionCategoryMeta(category[0], category[1]).tintHex)
                          .onChange((v: boolean) => { this.setUserCategory(category[0], v); })
                      }
                      .width('100%')
                      .constraintSize({ minHeight: 60 })
                      .padding({ left: 14, right: 14, top: 11, bottom: 11 })

                      if (this.userCategoryEnabled(category[0]) && this.visibleUserFeatures(category[0]).length > 0) {
                        Column() {
                          if (this.visibleUserFeatures(category[0]).length > 1) {
                            Row({ space: 10 }) {
                              Text(this.t('细分功能'))
                                .fontSize(11)
                                .fontWeight(FontWeight.Medium)
                                .fontColor(mpSecondaryText(this.isDark))
                              Blank()
                              Button(this.t('全选'))
                                .type(ButtonType.Normal)
                                .height(28)
                                .backgroundColor(Color.Transparent)
                                .fontSize(12)
                                .fontColor(userPermissionCategoryMeta(category[0], category[1]).tintHex)
                                .onClick(() => { this.selectUserCategory(category[0], true); })
                              Button(this.t('清空'))
                                .type(ButtonType.Normal)
                                .height(28)
                                .backgroundColor(Color.Transparent)
                                .fontSize(12)
                                .fontColor(mpSecondaryText(this.isDark))
                                .onClick(() => { this.selectUserCategory(category[0], false); })
                            }
                            .width('100%')
                            .padding({ left: 12, right: 8, top: 6, bottom: 2 })
                          }

                          ForEach(this.visibleUserFeatures(category[0]), (feat: string[], idx: number) => {
                            if (idx > 0 || this.visibleUserFeatures(category[0]).length > 1) {
                              HarmonyFormDivider()
                            }
                            HarmonyFormToggleRow({
                              label: feat[1],
                              subtitle: userPermissionFeatureSummary(feat[0]),
                              checked: this.userEditorFeatures[feat[0]] !== false,
                              onChange: (v: boolean) => { this.setUserFeatures([feat[0]], v); }
                            })
                          }, (feat: string[]) => `ma_feat_${feat[0]}`)

                          if (this.visibleUserFeatures(category[0]).filter((f: string[]) => this.userEditorFeatures[f[0]] !== false).length === 0) {
                            Text(this.t('已开启大类但未勾选任何细分项，该模块入口将不可见。'))
                              .fontSize(11)
                              .fontColor('#F29B38')
                              .width('100%')
                              .padding({ left: 14, right: 14, top: 4, bottom: 10 })
                          }
                        }
                        .width('100%')
                        .borderRadius(12)
                        .backgroundColor(this.isDark ? '#0DFFFFFF' : '#08000000')
                        .margin({ left: 10, right: 10, bottom: 10 })
                      }
                    }.width('100%')
                  }
                },
                (category: string[]) => `ma_cat_${category[0]}`
              )
            }
          }

          HarmonyFormSectionHeader({ title: this.t('消息渠道绑定') })
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              Row({ space: 11 }) {
                Stack() {
                  SymbolGlyph($r('sys.symbol.message'))
                    .fontSize(17)
                    .fontColor([this.boundChannelCount() > 0 ? this.accentHex : mpSecondaryText(this.isDark)])
                }
                .width(34)
                .height(34)
                .borderRadius(10)
                .backgroundColor(
                  this.boundChannelCount() > 0
                    ? tintHexWithAlpha(this.accentHex, '24')
                    : HarmonyThemeColors.chipFill(this.isDark)
                )
                Column({ space: 2 }) {
                  Text(this.t('渠道用户标识'))
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
                  Text(formatBoundChannelSummary(this.userEditorProfile))
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                if (this.boundChannelCount() > 0) {
                  NativeAdaptiveBadge({ text: `${this.boundChannelCount()}`, tintHex: this.accentHex })
                }
                SymbolGlyph(this.showUserChannelsSection ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
                  .fontSize(14)
                  .fontColor([mpSecondaryText(this.isDark)])
              }
              .width('100%')
              .constraintSize({ minHeight: 56 })
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .onClick(() => { this.showUserChannelsSection = !this.showUserChannelsSection; })

              if (this.showUserChannelsSection) {
                ForEach(userChannels, (field: string[]) => {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: field[1],
                    value: this.userEditorProfile[field[0]] ?? '',
                    placeholder: this.t('可选'),
                    onChange: (v: string) => { this.updateProfileField(field[0], v); }
                  })
                }, (field: string[]) => `ma_pf_${field[0]}`)
              }
            }.width('100%')
          }

          if (!this.userEditorCreate && this.currentEditingUser() !== null && this.canDeleteEditingUser(this.currentEditingUser()!)) {
            Button(this.t('删除此用户'))
              .width('100%')
              .height(44)
              .borderRadius(22)
              .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
              .fontColor('#E84855')
              .fontWeight(FontWeight.Bold)
              .onClick(() => {
                const target = this.currentEditingUser();
                if (target) { this.confirmDeleteInlineUser(target); }
              })
          }
        }.padding({ bottom: 24 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .enabled(!this.userEditorSaving)
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  @Builder
  private userGroupCard(title: string, list: MpUserItem[]) {
    if (list.length > 0) {
      Column({ space: 8 }) {
        Text(title)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpSecondaryText(this.isDark))
          .padding({ left: 6 })
          .width('100%')

        CinematicPanel({ panelPadding: 0, cornerRadius: 20 }) {
          Column() {
            ForEach(list, (u: MpUserItem, idx: number) => {
              if (idx > 0) {
                HarmonyFormDivider({ indent: 60 })
              }
              Row({ space: 12 }) {
                if (u.avatar && u.avatar.length > 0) {
                  MpRemoteImage({
                    src: MoviePilotRepository.shared().resolveImageUrl(u.avatar),
                    imgWidth: 40,
                    imgHeight: 40,
                    imgRadius: 20,
                    placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                  })
                } else {
                  HarmonyEntityLogo({ kind: 'avatar', value: u.name, logoSize: 40, cornerRadius: 20 })
                }
                Column({ space: 3 }) {
                  Row({ space: 6 }) {
                    Text(u.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                    if (u.isOtp) {
                      NativeAdaptiveBadge({ text: '2FA', tintHex: '#AF52DE' })
                    }
                  }
                  if (u.email && u.email.length > 0) {
                    Text(u.email)
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  if (u.isSuperuser) {
                    Row({ space: 4 }) {
                      SymbolGlyph($r('sys.symbol.checkmark_shield')).fontSize(12).fontColor(['#7B61FF'])
                      Text(this.t('全部管理权限')).fontSize(11).fontColor(mpSecondaryText(this.isDark))
                    }
                  } else if (this.userGrantedCategoryKeys(u).length === 0) {
                    Text(this.t('未开放功能权限')).fontSize(11).fontColor('#F29B38')
                  } else {
                    Flex({ wrap: FlexWrap.Wrap }) {
                      ForEach(this.userGrantedCategoryKeys(u), (catKey: string) => {
                        Text(userPermissionCategoryMeta(catKey).title)
                          .fontSize(10)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(userPermissionCategoryMeta(catKey).tintHex)
                          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                          .borderRadius(999)
                          .backgroundColor(tintHexWithAlpha(userPermissionCategoryMeta(catKey).tintHex, '22'))
                          .margin({ right: 5, top: 3 })
                      }, (catKey: string) => `ma_u_perm_${u.id}_${catKey}`)
                    }
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                NativeAdaptiveBadge({
                  text: u.isActive ? this.t('正常') : this.t('停用'),
                  tintHex: u.isActive ? '#34C759' : '#FF453A'
                })
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 12, bottom: 12 })
              .onClick(() => this.openInlineUserEditor(u))
            }, (u: MpUserItem) => `ma_u_${u.id}_${u.name}_${u.isActive}`)
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  build() {
    Column({ space: 10 }) {
      HarmonyPageHeader({
        contentMaxWidth: HarmonyAdaptiveLayout.DASHBOARD_MAX_WIDTH_VP,
        title: this.isSuperuser ? this.t('成员与授权') : this.t('渠道授权'),
        leadingPrimarySymbol: 'sys.symbol.chevron_backward',
        leadingPrimaryAccessibility: this.t('返回'),
        onLeadingPrimaryClick: () => this.onBack(),
        secondarySymbol: (this.selectedTab === 1 && this.isSuperuser)
          ? (this.authBatchMode ? 'sys.symbol.checkmark' : 'sys.symbol.list_bullet')
          : '',
        secondaryAccessibility: this.authBatchMode ? this.t('退出批量管理') : this.t('批量管理'),
        onSecondaryClick: () => { this.authBatchTrigger += 1; },
        primarySymbol: this.isSuperuser ? 'sys.symbol.plus' : '',
        primaryAccessibility: this.selectedTab === 1 ? this.t('新增渠道授权') : this.t('新增用户'),
        onPrimaryClick: () => {
          if (this.selectedTab === 1) {
            this.authAddTrigger += 1;
          } else {
            this.openInlineUserEditor(null);
          }
        }
      })

      if (this.isSuperuser) {
        HarmonyPillTabBar({
          tabs: [this.t('成员管理'), this.t('渠道授权')],
          selectedIndex: this.selectedTab,
          scrollable: false,
          onSelect: (idx: number) => {
            this.selectedTab = idx;
          }
        })
      }

      if (this.isSuperuser && this.selectedTab === 0) {
        Scroll() {
          Column() {
            Column({ space: 14 }) {
              HarmonyFormSearchBar({
                value: this.query,
                placeholder: this.t('按用户名或邮箱筛选'),
                onChange: (v: string) => { this.query = v; }
              })

              if (this.memberNotice.length > 0) {
                Text(this.memberNotice)
                  .fontSize(12)
                  .fontColor(this.memberNoticeErr ? '#FF453A' : '#34C759')
                  .width('100%')
              }

              if (this.loadingUsers && this.users.length === 0) {
                HarmonyCardGridSkeleton({ variant: 'service', singleColumn: true, count: 3, horizontalPadding: 0, bottomPadding: 12 })
              } else if (this.usersFailed) {
                Button(this.t('重新加载'))
                  .height(38)
                  .borderRadius(19)
                  .backgroundColor(this.accentHex)
                  .fontColor(mpOnAccentText(this.accentHex))
                  .fontSize(13)
                  .onClick(() => this.loadUsers())
              } else if (this.filteredUsers().length === 0) {
                CinematicPanel({ panelPadding: 24, cornerRadius: 18 }) {
                  Column({ space: 8 }) {
                    SymbolGlyph($r('sys.symbol.person_2')).fontSize(32).fontColor([mpSecondaryText(this.isDark)])
                    Text(this.t('暂无匹配的用户')).fontSize(14).fontColor(mpSecondaryText(this.isDark))
                  }.width('100%').alignItems(HorizontalAlign.Center)
                }
              } else {
                this.userGroupCard(`${this.t('管理员')} (${this.filteredAdmins().length})`, this.filteredAdmins())
                this.userGroupCard(`${this.t('普通成员')} (${this.filteredMembers().length})`, this.filteredMembers())
              }
            }
            .width('100%')
            .constraintSize({ maxWidth: HarmonyAdaptiveLayout.DASHBOARD_MAX_WIDTH_VP })
            .padding({ left: 16, right: 16, top: 4, bottom: 112 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
        }
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
      } else {
        Column() {
          ChannelAuthorizationSheet({
            isSuperuser: this.isSuperuser,
            embeddedInMembersPage: true,
            externalAddTrigger: this.authAddTrigger,
            externalBatchTrigger: this.authBatchTrigger,
            onBatchModeChange: (active: boolean) => { this.authBatchMode = active; },
            onClose: () => this.onBack()
          })
        }
        .width('100%')
        .layoutWeight(1)
      }

      Blank().width(0).height(0).bindSheet($$this.showUserEditorSheet, this.inlineUserEditorSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        onDisappear: () => {
          this.userEditorPassword = '';
          this.userEditorConfirmation = '';
          this.userEditorRevision++;
        },
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
    .width('100%')
    .height('100%')
  }
}
