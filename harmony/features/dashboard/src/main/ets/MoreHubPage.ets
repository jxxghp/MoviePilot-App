import {
  MoviePilotRepository,
  MpAuthorizationItem,
  MpSiteItem,
  formatByteSize
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyAppearanceStore,
  HarmonyPageHeader,
  HarmonySkeletonBlock,
  HarmonySkeletonHost,
  HarmonyThemeColors,
  harmonyText,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';

interface HarmonyQuickToolItem {
  id: string;
  title: string;
  symbolName: string;
}

interface HarmonyMenuRowItem {
  routeId: string;
  title: string;
  subtitle: string;
  symbolName: string;
}

const HARMONY_ADMIN_QUICK_TOOLS: HarmonyQuickToolItem[] = [
  { id: 'diag_check', title: '系统检查', symbolName: 'sys.symbol.checkmark_shield' },
  { id: 'diag_schedulers', title: '定时服务', symbolName: 'sys.symbol.clock' },
  { id: 'diag_logs', title: '实时日志', symbolName: 'sys.symbol.doc_text' },
  { id: 'diag_words', title: '词表管理', symbolName: 'sys.symbol.bookmark' },
  { id: 'diag_recognize', title: '识别规则', symbolName: 'sys.symbol.magnifyingglass' },
  { id: 'diag_network', title: '网络测试', symbolName: 'sys.symbol.worldclock' }
];

/**
 * 鸿蒙「更多」工作台一级主页面：统一采用与「设置」一致的毛玻璃卡片与单色线性图标语言。
 * 顶部承载实时存储空间概览、双列管理状态卡（用户管理 / 渠道授权）与 3×2 常用功能（系统工具）；
 * 下方严格对齐 Web 端菜单分类（开始 / 订阅 / 整理 / 系统）收纳全部功能与管理入口，无重复入口。
 */
@Component
export struct HarmonyMoreHubPage {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PURE_BLACK) pureBlack: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_BREAKPOINT) breakpoint: string = 'sm';
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;
  /** 当前连接的实例地址，用于在存储卡片展示域名。 */
  @Prop serverUrl: string = '';
  /** 由根会话传入的已验证权限；未验证时入口保持隐藏。 */
  @Prop canDiscover: boolean = false;
  @Prop canSearch: boolean = false;
  @Prop canManage: boolean = false;
  @Prop canAdmin: boolean = false;
  onSelectRoute: (routeId: string) => void = () => {};

  @State private storageUsedBytes: number = 0;
  @State private storageTotalBytes: number = 0;
  @State private siteCount: number = 0;
  @State private userCount: number = 0;
  @State private pendingAuthCount: number = 0;
  @State private approvedAuthCount: number = 0;
  @State private loadingOverview: boolean = false;
  private overviewSeq: number = 0;

  aboutToAppear(): void {
    this.loadOverview();
  }

  /** 读取当前实例存储、用户、渠道授权与站点启用数；失败时保留默认占位不阻塞入口渲染。 */
  private async loadOverview(): Promise<void> {
    if (!this.canAdmin) {
      this.loadingOverview = false;
      return;
    }
    const seq = ++this.overviewSeq;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    this.loadingOverview = this.storageTotalBytes <= 0;
    try {
      const statsTask = repo.fetchDashboardStats(false).catch(() => null);
      const usersTask = repo.fetchUsers().catch(() => null);
      const authTask = repo.fetchAuthorizations().catch(() => null);
      const sitesTask = this.resourceSearchEnable
        ? repo.fetchSites(false).catch(() => null)
        : Promise.resolve(null);
      const stats = await statsTask;
      const users = await usersTask;
      const auths = await authTask;
      const sites = await sitesTask;
      if (seq !== this.overviewSeq || owner !== repo.settingsSessionGeneration()) {
        return;
      }
      if (stats && stats.storageTotalBytes > 0) {
        this.storageUsedBytes = stats.storageUsedBytes;
        this.storageTotalBytes = stats.storageTotalBytes;
      }
      if (users) {
        this.userCount = users.length;
      }
      if (auths) {
        this.pendingAuthCount = auths.filter((a: MpAuthorizationItem) => a.status === 'pending').length;
        this.approvedAuthCount = auths.filter((a: MpAuthorizationItem) => a.approved).length;
      }
      if (sites) {
        this.siteCount = sites.filter((s: MpSiteItem) => s.isActive).length;
      }
    } finally {
      if (seq === this.overviewSeq) {
        this.loadingOverview = false;
      }
    }
  }

  private t(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  private hostLabel(): string {
    const clean = this.serverUrl.replace(/^https?:\/\//, '').split('/')[0];
    return clean.length > 0 ? clean : 'MoviePilot';
  }

  private storagePct(): number {
    if (this.storageTotalBytes <= 0) {
      return 0;
    }
    return Math.min(100, Math.max(0, Math.round((this.storageUsedBytes / this.storageTotalBytes) * 100)));
  }

  private quickTools(): HarmonyQuickToolItem[] {
    if (this.canAdmin) {
      return HARMONY_ADMIN_QUICK_TOOLS;
    }
    if (this.canDiscover) {
      return [{ id: 'diag_recognize', title: '识别规则', symbolName: 'sys.symbol.magnifyingglass' }];
    }
    return [];
  }

  private toolColumnsTemplate(): string {
    return this.breakpoint === 'lg' ? '1fr 1fr 1fr 1fr 1fr 1fr' : '1fr 1fr 1fr';
  }

  private startEntries(): HarmonyMenuRowItem[] {
    if (!this.resourceSearchEnable || !this.canSearch) {
      return [];
    }
    return [
      { routeId: 'resources', title: this.t('站点资源'), subtitle: this.t('多站检索'), symbolName: 'sys.symbol.magnifyingglass' }
    ];
  }

  private subscribeEntries(): HarmonyMenuRowItem[] {
    if (!this.canManage) {
      return [];
    }
    return [
      { routeId: 'workflows', title: this.t('工作流'), subtitle: this.t('节点自动化'), symbolName: 'sys.symbol.share' }
    ];
  }

  private organizeEntries(): HarmonyMenuRowItem[] {
    if (!this.canManage) {
      return [];
    }
    const items: HarmonyMenuRowItem[] = [];
    if (this.resourceSearchEnable) {
      items.push({ routeId: 'downloads', title: this.t('下载管理'), subtitle: this.t('任务与传输'), symbolName: 'sys.symbol.arrow_down_circle' });
    }
    items.push({ routeId: 'history', title: this.t('整理历史'), subtitle: this.t('入库与重整理'), symbolName: 'sys.symbol.clock' });
    items.push({ routeId: 'files', title: this.t('文件管理'), subtitle: this.t('目录与文件'), symbolName: 'sys.symbol.folder' });
    return items;
  }

  private systemEntries(): HarmonyMenuRowItem[] {
    const items: HarmonyMenuRowItem[] = [];
    if (this.canAdmin) {
      items.push({ routeId: 'plugins', title: this.t('插件中心'), subtitle: this.t('已安装 · 市场'), symbolName: 'sys.symbol.puzzle' });
    }
    const canSites = this.resourceSearchEnable &&
      (this.canAdmin || MoviePilotRepository.shared().canManageSites(MoviePilotRepository.shared().settingsSessionGeneration()));
    if (canSites) {
      const sub = this.siteCount > 0 ? this.t('%d 启用', this.siteCount) : this.t('索引与流量');
      items.push({ routeId: 'sites', title: this.t('站点管理'), subtitle: sub, symbolName: 'sys.symbol.worldclock' });
    }
    return items;
  }

  @Builder
  private storageCard() {
    HarmonySkeletonHost({ loadingLabel: this.t('存储空间') }) {
      CinematicPanel({ panelPadding: 16, cornerRadius: 22 }) {
        if (this.loadingOverview && this.storageTotalBytes <= 0) {
          Column({ space: 10 }) {
            Row() {
              Text(`● ${this.hostLabel()}`)
                .fontSize(13).fontColor('#34C759').layoutWeight(1).maxLines(1)
              HarmonySkeletonBlock({ blockWidth: 108, blockHeight: 13, cornerRadius: 4 })
            }.width('100%')
            HarmonySkeletonBlock({ blockWidth: '100%', blockHeight: 7, cornerRadius: 4, tone: 'subtle' })
            Row() {
              HarmonySkeletonBlock({ blockWidth: 64, blockHeight: 12, cornerRadius: 4, tone: 'subtle' })
              Blank()
              HarmonySkeletonBlock({ blockWidth: 76, blockHeight: 12, cornerRadius: 4, tone: 'subtle' })
            }.width('100%')
          }
        } else {
          Column({ space: 9 }) {
            Row() {
              Text(`● ${this.hostLabel()}`)
                .fontSize(13).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1).maxLines(1)
              Text(`${formatByteSize(this.storageUsedBytes)} / ${formatByteSize(this.storageTotalBytes)}`)
                .fontSize(13).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
            }.width('100%')
            Progress({ value: this.storagePct(), total: 100, type: ProgressType.Linear })
              .color(this.accentHex)
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            Row() {
              Text(`● ${this.t('已用 %@', String(this.storagePct()) + '%')}`)
                .fontSize(12).fontColor(mpSecondaryText(this.isDark))
              Blank()
              Text(this.t('可用 %@', formatByteSize(Math.max(0, this.storageTotalBytes - this.storageUsedBytes))))
                .fontSize(12).fontColor(mpSecondaryText(this.isDark))
            }.width('100%')
          }
        }
      }
    }
  }

  @Builder
  private statusCard(routeId: string, title: string, subtitle: string, symbolName: string, iconTint: string, dotColor: string) {
    Column() {
      CinematicPanel({ panelPadding: 15, cornerRadius: 22, interactive: true }) {
        Column({ space: 14 }) {
          SymbolGlyph($r(symbolName))
            .fontSize(22)
            .fontColor([iconTint])
          Column({ space: 4 }) {
            Text(title)
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 6 }) {
              Circle({ width: 6, height: 6 }).fill(dotColor)
              Text(subtitle)
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .constraintSize({ minHeight: 72 })
        .alignItems(HorizontalAlign.Start)
      }
    }
    .layoutWeight(1)
    .accessibilityText(`${title}，${subtitle}`)
    .onClick(() => this.onSelectRoute(routeId))
  }

  @Builder
  private menuGroup(title: string, items: HarmonyMenuRowItem[]) {
    Column({ space: 8 }) {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(mpSecondaryText(this.isDark))
        .padding({ left: 6 })
        .width('100%')

      CinematicPanel({ panelPadding: 0, cornerRadius: 22 }) {
        Column() {
          ForEach(items, (item: HarmonyMenuRowItem, index: number) => {
            if (index > 0) {
              Divider()
                .color(HarmonyThemeColors.divider(this.isDark))
                .margin({ left: 52 })
            }
            Row({ space: 14 }) {
              SymbolGlyph($r(item.symbolName))
                .fontSize(19)
                .fontColor([mpPrimaryText(this.isDark)])
                .width(22)
              Text(item.title)
                .fontSize(15.5)
                .fontColor(mpPrimaryText(this.isDark))
                .maxLines(1)
                .layoutWeight(1)
              if (item.subtitle.length > 0) {
                Text(item.subtitle)
                  .fontSize(13)
                  .fontColor(mpSecondaryText(this.isDark))
                  .maxLines(1)
              }
              SymbolGlyph($r('sys.symbol.chevron_forward'))
                .fontSize(14)
                .fontColor([this.isDark ? '#80FFFFFF' : '#73000000'])
            }
            .width('100%')
            .constraintSize({ minHeight: 54 })
            .padding({ left: 16, right: 16, top: 12, bottom: 12 })
            .hoverEffect(HoverEffect.Highlight)
            .accessibilityText(item.subtitle.length > 0 ? `${item.title}，${item.subtitle}` : item.title)
            .onClick(() => this.onSelectRoute(item.routeId))
          }, (item: HarmonyMenuRowItem) => item.routeId)
        }
      }
    }
    .width('100%')
  }

  /** 以统一毛玻璃设置风格展示全部功能、管理与系统工具入口。 */
  build() {
    Column() {
      HarmonyPageHeader({
        title: this.t('更多'),
        primarySymbol: 'sys.symbol.gearshape',
        primaryAccessibility: this.t('设置'),
        onPrimaryClick: () => this.onSelectRoute('settings')
      })

      Scroll() {
        Column({ space: 18 }) {
          if (this.canAdmin && (this.storageTotalBytes > 0 || this.loadingOverview)) {
            this.storageCard()
          }

          if (this.canAdmin) {
            Row({ space: 12 }) {
              this.statusCard(
                'users',
                this.t('用户管理'),
                this.userCount > 0 ? this.t('%d 位成员', this.userCount) : this.t('权限角色'),
                'sys.symbol.person_2',
                '#5B8DF9',
                '#34C759'
              )
              this.statusCard(
                'authorizations',
                this.t('渠道授权'),
                this.pendingAuthCount > 0
                  ? this.t('%d 待审批', this.pendingAuthCount)
                  : this.t('已授 %d', this.approvedAuthCount),
                'sys.symbol.checkmark_shield',
                this.accentHex,
                this.pendingAuthCount > 0 ? '#F29B38' : '#34C759'
              )
            }.width('100%')
          } else {
            Row() {
              this.statusCard(
                'authorizations',
                this.t('渠道授权与绑定'),
                this.t('生成 5 分钟渠道关联绑定码'),
                'sys.symbol.checkmark_shield',
                this.accentHex,
                '#34C759'
              )
            }.width('100%')
          }

          if (this.quickTools().length > 0) {
            Column({ space: 8 }) {
              Text(this.t('常用功能'))
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(mpSecondaryText(this.isDark))
                .padding({ left: 6 })
                .width('100%')

              Grid() {
                ForEach(this.quickTools(), (item: HarmonyQuickToolItem) => {
                  GridItem() {
                    Column() {
                      CinematicPanel({ panelPadding: 12, cornerRadius: 18, interactive: true }) {
                        Column({ space: 8 }) {
                          SymbolGlyph($r(item.symbolName))
                            .fontSize(21)
                            .fontColor([mpPrimaryText(this.isDark)])
                          Text(this.t(item.title))
                            .fontSize(12.5)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(mpPrimaryText(this.isDark))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                        }
                        .width('100%')
                        .constraintSize({ minHeight: 52 })
                        .justifyContent(FlexAlign.Center)
                        .alignItems(HorizontalAlign.Center)
                      }
                    }
                    .width('100%')
                    .accessibilityText(this.t(item.title))
                    .onClick(() => this.onSelectRoute(item.id))
                  }
                }, (item: HarmonyQuickToolItem) => item.id)
              }
              .columnsTemplate(this.toolColumnsTemplate())
              .columnsGap(10)
              .rowsGap(10)
              .width('100%')
            }.width('100%')
          }

          if (this.startEntries().length > 0) {
            this.menuGroup(this.t('开始'), this.startEntries())
          }
          if (this.subscribeEntries().length > 0) {
            this.menuGroup(this.t('订阅'), this.subscribeEntries())
          }
          if (this.organizeEntries().length > 0) {
            this.menuGroup(this.t('整理'), this.organizeEntries())
          }
          if (this.systemEntries().length > 0) {
            this.menuGroup(this.t('系统'), this.systemEntries())
          }
        }
        .padding({ left: 16, right: 16, top: 8, bottom: 128 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }
}
