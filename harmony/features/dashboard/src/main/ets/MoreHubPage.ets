import {
  MoviePilotRepository,
  MpSiteItem
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyPageHeader,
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
  { id: 'authorizations', title: '渠道授权', symbolName: 'sys.symbol.key' },
  { id: 'diag_check', title: '系统检查', symbolName: 'sys.symbol.checkmark_shield' },
  { id: 'diag_logs', title: '实时日志', symbolName: 'sys.symbol.doc_text' },
  { id: 'diag_words', title: '词表管理', symbolName: 'sys.symbol.bookmark' },
  { id: 'diag_recognize', title: '识别规则', symbolName: 'sys.symbol.magnifyingglass' },
  { id: 'diag_network', title: '网络测试', symbolName: 'sys.symbol.worldclock' }
];

/**
 * 鸿蒙「更多」工作台一级主页面：统一采用与「设置」一致的毛玻璃卡片与单色线性图标语言。
 * 顶部承载 3×2 常用功能磁贴（管理员含渠道授权，样式一致且无额外备注）；
 * 下方合并为均衡的两组菜单（资源与整理 / 系统与扩展，用户管理置末），无重复入口。
 */
@Component
export struct HarmonyMoreHubPage {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PURE_BLACK) pureBlack: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_BREAKPOINT) breakpoint: string = 'sm';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP) safeLeftVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP) safeRightVp: number = 0;
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;
  /** 当前连接的实例地址，用于在存储卡片展示域名。 */
  @Prop serverUrl: string = '';
  /** 由根会话传入的已验证权限；未验证时入口保持隐藏。 */
  @Prop showLibrary: boolean = false;
  @Prop canSearch: boolean = false;
  @Prop canManage: boolean = false;
  @Prop canAdmin: boolean = false;
  private mainScroller: Scroller = new Scroller();
  onSelectRoute: (routeId: string) => void = () => {};
  onNavScrollOffset: (offsetY: number) => void = () => {};

  @State private siteCount: number = 0;
  @State private userCount: number = 0;
  private overviewSeq: number = 0;

  /** 进入更多页时读取本实例的可用概览。 */
  aboutToAppear(): void {
    this.loadOverview();
  }

  /** 读取当前实例用户与站点启用数；失败时保留默认占位不阻塞入口渲染。 */
  private async loadOverview(): Promise<void> {
    if (!this.canAdmin) {
      return;
    }
    const seq = ++this.overviewSeq;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    try {
      const usersTask = repo.fetchUsers().catch(() => null);
      const sitesTask = this.resourceSearchEnable
        ? repo.fetchSites(false, undefined, false, false).catch(() => null)
        : Promise.resolve(null);
      const users = await usersTask;
      const sites = await sitesTask;
      if (seq !== this.overviewSeq || owner !== repo.settingsSessionGeneration()) {
        return;
      }
      if (users) {
        this.userCount = users.length;
      }
      if (sites) {
        this.siteCount = sites.filter((s: MpSiteItem) => s.isActive).length;
      }
    } catch { /* ignore */ }
  }

  /** 依据当前语言展示菜单标题与副标题。 */
  private t(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  /** 按当前账号的管理和发现权限生成快捷工具。 */
  private quickTools(): HarmonyQuickToolItem[] {
    if (this.canAdmin) {
      return HARMONY_ADMIN_QUICK_TOOLS;
    }
    return [];
  }

  /** 计算主内容区域可用宽度（扣除宽屏侧边栏与两侧安全区）。 */
  private contentWidth(): number {
    return HarmonyAdaptiveLayout.contentWidthVp(
      this.windowWidthVp,
      this.safeLeftVp,
      this.safeRightVp,
      HarmonyAdaptiveLayout.shouldUseSideNavRail(this.windowWidthVp, this.windowHeightVp)
    );
  }

  /** 按真实可用宽度设置每行工具数（宽屏 6 列，窄屏/方屏 3 列）。 */
  private toolColumnsTemplate(): string {
    return this.contentWidth() >= 720 ? '1fr 1fr 1fr 1fr 1fr 1fr' : '1fr 1fr 1fr';
  }

  /** 平板/大折叠宽屏下将两组菜单并排双栏展示。 */
  private useTwoColumnGroups(): boolean {
    return HarmonyAdaptiveLayout.isWideTwoPane(this.contentWidth(), this.windowHeightVp) &&
      this.mediaEntries().length > 0 &&
      this.systemExtensionEntries().length > 0;
  }

  /** 仅展示当前实例和账号开放的媒体管理入口。 */
  private mediaEntries(): HarmonyMenuRowItem[] {
    const items: HarmonyMenuRowItem[] = [];
    if (this.showLibrary) {
      items.push({ routeId: 'media_library', title: this.t('媒体库'), subtitle: '', symbolName: 'sys.symbol.play_fill' });
    }
    if (this.resourceSearchEnable && this.canSearch) {
      items.push({ routeId: 'resources', title: this.t('站点资源'), subtitle: this.t('多站检索'), symbolName: 'sys.symbol.magnifyingglass' });
    }
    if (this.canManage) {
      if (this.resourceSearchEnable) {
        items.push({ routeId: 'downloads', title: this.t('下载管理'), subtitle: this.t('任务与传输'), symbolName: 'sys.symbol.arrow_down_circle' });
      }
      items.push({ routeId: 'history', title: this.t('整理历史'), subtitle: this.t('入库与重整理'), symbolName: 'sys.symbol.clock' });
      items.push({ routeId: 'files', title: this.t('文件管理'), subtitle: this.t('目录与文件'), symbolName: 'sys.symbol.folder' });
    }
    return items;
  }

  /** 依据管理权限组合系统和扩展入口。 */
  private systemExtensionEntries(): HarmonyMenuRowItem[] {
    const items: HarmonyMenuRowItem[] = [];
    if (this.canAdmin) {
      items.push({ routeId: 'plugins', title: this.t('插件中心'), subtitle: this.t('已安装 · 市场'), symbolName: 'sys.symbol.puzzle' });
    }
    if (this.canManage) {
      items.push({ routeId: 'workflows', title: this.t('工作流'), subtitle: this.t('节点自动化'), symbolName: 'sys.symbol.share' });
    }
    const canSites = this.resourceSearchEnable &&
      (this.canAdmin || MoviePilotRepository.shared().canManageSites(MoviePilotRepository.shared().settingsSessionGeneration()));
    if (canSites) {
      const sub = this.siteCount > 0 ? this.t('%d 启用', this.siteCount) : this.t('索引与流量');
      items.push({ routeId: 'sites', title: this.t('站点管理'), subtitle: sub, symbolName: 'sys.symbol.worldclock' });
    }
    if (this.canAdmin) {
      const sub = this.userCount > 0 ? this.t('%d 位成员', this.userCount) : this.t('权限角色');
      items.push({ routeId: 'users', title: this.t('用户管理'), subtitle: sub, symbolName: 'sys.symbol.person_2' });
    }
    return items;
  }

  /** 绘制带有标题和图标的菜单分组。 */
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
                .fontSize(16)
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
        contentMaxWidth: HarmonyAdaptiveLayout.HUB_MAX_WIDTH_VP,
        primarySymbol: 'sys.symbol.gearshape',
        primaryAccessibility: this.t('设置'),
        onPrimaryClick: () => this.onSelectRoute('settings')
      })

      Scroll(this.mainScroller) {
        Column() {
          Column({ space: 18 }) {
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
                              .fontSize(12)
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

            if (this.useTwoColumnGroups()) {
              Row({ space: 16 }) {
                Column() {
                  this.menuGroup(this.t(this.resourceSearchEnable ? '资源与整理' : '整理与目录'), this.mediaEntries())
                }
                .layoutWeight(1)
                Column() {
                  this.menuGroup(this.t('系统与扩展'), this.systemExtensionEntries())
                }
                .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
            } else {
              if (this.mediaEntries().length > 0) {
                this.menuGroup(this.t(this.resourceSearchEnable ? '资源与整理' : '整理与目录'), this.mediaEntries())
              }
              if (this.systemExtensionEntries().length > 0) {
                this.menuGroup(this.t('系统与扩展'), this.systemExtensionEntries())
              }
            }
          }
          .width('100%')
          .constraintSize({ maxWidth: HarmonyAdaptiveLayout.HUB_MAX_WIDTH_VP })
          .padding({ left: 16, right: 16, top: 8, bottom: 128 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .onDidScroll(() => {
        const off = this.mainScroller.currentOffset();
        this.onNavScrollOffset(off ? off.yOffset : 0);
      })
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }
}
