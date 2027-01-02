import {
  MoviePilotRepository,
  MpUserItem,
  MpRemoteImage
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyCardGridSkeleton,
  HarmonyEntityLogo,
  HarmonyFormDivider,
  HarmonyFormSearchBar,
  HarmonyPageHeader,
  HarmonyPillTabBar,
  HarmonyThemeColors,
  NativeAdaptiveBadge,
  harmonyText,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';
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
              .onClick(() => this.onOpenUserManagerSheet())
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
        title: this.t('成员与授权'),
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
            this.onOpenUserManagerSheet();
          }
        }
      })

      HarmonyPillTabBar({
        tabs: [this.t('成员管理'), this.t('渠道授权')],
        selectedIndex: this.selectedTab,
        scrollable: false,
        onSelect: (idx: number) => {
          this.selectedTab = idx;
        }
      })

      if (this.selectedTab === 0) {
        Scroll() {
          Column() {
            Column({ space: 14 }) {
              Row({ space: 8 }) {
                Column() {
                  HarmonyFormSearchBar({
                    value: this.query,
                    placeholder: this.t('按用户名或邮箱筛选'),
                    onChange: (v: string) => { this.query = v; }
                  })
                }.layoutWeight(1)

                if (this.isSuperuser) {
                  Button(this.t('管理'))
                    .height(40)
                    .borderRadius(20)
                    .backgroundColor(this.accentHex)
                    .fontColor(Color.White)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .onClick(() => this.onOpenUserManagerSheet())
                }
              }.width('100%')

              if (this.loadingUsers && this.users.length === 0) {
                HarmonyCardGridSkeleton({ variant: 'service', singleColumn: true, count: 3, horizontalPadding: 0, bottomPadding: 12 })
              } else if (this.usersFailed) {
                Button(this.t('重新加载'))
                  .height(38)
                  .borderRadius(19)
                  .backgroundColor(this.accentHex)
                  .fontColor(Color.White)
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
    }
    .width('100%')
    .height('100%')
  }
}
