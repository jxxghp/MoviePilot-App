import { MoviePilotRepository } from '@moviepilot/core_rust_bridge';
import {
  HarmonyAppearanceStore,
  HarmonyPageHeader,
  harmonyText,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';

interface HarmonyToolDockItem {
  id: string;
  title: string;
  symbolName: string;
  tintHex: string;
}

const HARMONY_SYSTEM_TOOL_ITEMS: HarmonyToolDockItem[] = [
  { id: 'diag_check', title: '系统检查', symbolName: 'sys.symbol.checkmark_shield', tintHex: '#34C759' },
  { id: 'diag_schedulers', title: '定时服务', symbolName: 'sys.symbol.clock', tintHex: '#5B8DF9' },
  { id: 'diag_logs', title: '实时日志', symbolName: 'sys.symbol.doc_text', tintHex: '#4DD0E1' },
  { id: 'diag_words', title: '词表管理', symbolName: 'sys.symbol.bookmark', tintHex: '#9478FF' },
  { id: 'diag_recognize', title: '识别规则', symbolName: 'sys.symbol.magnifyingglass', tintHex: '#5B8DF9' },
  { id: 'diag_network', title: '网络测试', symbolName: 'sys.symbol.worldclock', tintHex: '#38B2AC' }
];

/**
 * 鸿蒙「更多」工作台一级主页面（方案 B：非对称 Bento 拼图 + 品牌紫扩展双卡 + 3×2 极简图标坞）。
 * 与「我的」仪表盘职责解耦，首帧无阻塞直出，专注高频工作台入口与清透扁平质感。
 */
@Component
export struct HarmonyMoreHubPage {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PURE_BLACK) pureBlack: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_BREAKPOINT) breakpoint: string = 'sm';
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;
  /** 由根会话传入的已验证权限；未验证时入口保持隐藏。 */
  @Prop canSearch: boolean = false;
  @Prop canManage: boolean = false;
  @Prop canAdmin: boolean = false;
  onSelectRoute: (routeId: string) => void = () => {};

  private baseCardBg(): string {
    if (this.isDark) {
      return this.pureBlack ? '#12FFFFFF' : '#18FFFFFF';
    }
    return '#C8FFFFFF';
  }

  private neutralBorderColor(): string {
    return this.isDark ? '#1CFFFFFF' : '#10000000';
  }

  private dockColumnsTemplate(): string {
    return this.breakpoint === 'lg' ? '1fr 1fr 1fr 1fr 1fr 1fr' : '1fr 1fr 1fr';
  }

  /** 左侧双高 Bento 主卡：站点资源（严格跟随当前主题强调色） */
  @Builder
  private resourcesHeroBentoCard() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(58)
        .fontColor([HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '26' : '1C')])
        .margin({ right: 8, bottom: 6 })

      Column() {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(20)
            .fontColor([this.isDark ? Color.White : this.accentHex])
        }
        .width(42)
        .height(42)
        .borderRadius(21)
        .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? 'E0' : '26'))

        Blank()

        Column({ space: 3 }) {
          Text('站点资源')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .maxLines(1)
          Text('多站检索')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(HarmonyAppearanceStore.withAlpha(this.accentHex, 'EB'))
            .maxLines(1)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .padding(16)
      .alignItems(HorizontalAlign.Start)
    }
    .layoutWeight(1)
    .height(148)
    .borderRadius(22)
    .clip(true)
    .backgroundColor(this.baseCardBg())
    .linearGradient({
      angle: 135,
      colors: [
        [HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '3C' : '20'), 0.0],
        [HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '0F' : '08'), 1.0]
      ]
    })
    .border({
      width: 0.75,
      color: HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '4D' : '38'),
      radius: 22
    })
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText('站点资源，多站检索')
    .onClick(() => this.onSelectRoute('resources'))
  }

  /** 右侧双叠紧凑横卡（站点资源 / 文件管理） */
  @Builder
  private compactHorizontalBentoCard(routeId: string, title: string, symbolName: string, tintHex: string) {
    Row({ space: 10 }) {
      SymbolGlyph($r(symbolName))
        .fontSize(21)
        .fontColor([tintHex])
      Text(title)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(mpPrimaryText(this.isDark))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_forward'))
        .fontSize(14)
        .fontColor([this.isDark ? '#80FFFFFF' : '#73000000'])
    }
    .width('100%')
    .height(68)
    .padding({ left: 14, right: 12 })
    .borderRadius(20)
    .backgroundColor(this.baseCardBg())
    .border({ width: 0.75, color: this.neutralBorderColor(), radius: 20 })
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(title)
    .onClick(() => this.onSelectRoute(routeId))
  }

  /** 全宽整理历史横条 */
  @Builder
  private historyStripBentoCard() {
    Row({ space: 12 }) {
      SymbolGlyph($r('sys.symbol.clock'))
        .fontSize(20)
        .fontColor(['#5B8DF9'])
      Text(harmonyText(this.locale, this.getUIContext(), '整理历史'))
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(mpPrimaryText(this.isDark))
        .maxLines(1)
        .layoutWeight(1)
      Text(harmonyText(this.locale, this.getUIContext(), '入库与重整理'))
        .fontSize(12)
        .fontColor(mpSecondaryText(this.isDark))
        .maxLines(1)
      SymbolGlyph($r('sys.symbol.chevron_forward'))
        .fontSize(14)
        .fontColor([this.isDark ? '#80FFFFFF' : '#73000000'])
    }
    .width('100%')
    .height(56)
    .padding({ left: 16, right: 14 })
    .borderRadius(20)
    .clip(true)
    .backgroundColor(this.baseCardBg())
    .linearGradient({
      angle: 135,
      colors: [
        [HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '12' : '0B'), 0.0],
        [HarmonyAppearanceStore.withAlpha(this.accentHex, '00'), 1.0]
      ]
    })
    .border({ width: 0.75, color: this.neutralBorderColor(), radius: 20 })
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(harmonyText(this.locale, this.getUIContext(), '%@，%@',
      harmonyText(this.locale, this.getUIContext(), '整理历史'),
      harmonyText(this.locale, this.getUIContext(), '入库与重整理')))
    .onClick(() => this.onSelectRoute('history'))
  }

  /** 中段品牌紫扩展双卡（插件中心 / 工作流） */
  @Builder
  private featureAccentBentoCard(routeId: string, title: string, subtitle: string, symbolName: string, tintHex: string) {
    Row({ space: 11 }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r(symbolName))
          .fontSize(18)
          .fontColor([this.isDark ? '#F0FFFFFF' : tintHex])
      }
      .width(38)
      .height(38)
      .borderRadius(11)
      .backgroundColor(HarmonyAppearanceStore.withAlpha(tintHex, this.isDark ? '4D' : '24'))
      .border({
        width: 0.6,
        color: HarmonyAppearanceStore.withAlpha(tintHex, this.isDark ? '6B' : '38'),
        radius: 11
      })

      Column({ space: 2 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(subtitle)
          .fontSize(11.5)
          .fontColor(mpSecondaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .layoutWeight(1)
    .height(72)
    .padding({ left: 13, right: 12 })
    .borderRadius(20)
    .clip(true)
    .backgroundColor(this.baseCardBg())
    .linearGradient({
      angle: 135,
      colors: [
        [HarmonyAppearanceStore.withAlpha(tintHex, this.isDark ? '38' : '1A'), 0.0],
        [HarmonyAppearanceStore.withAlpha(tintHex, this.isDark ? '0E' : '06'), 1.0]
      ]
    })
    .border({
      width: 0.75,
      color: HarmonyAppearanceStore.withAlpha(tintHex, this.isDark ? '47' : '33'),
      radius: 20
    })
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(`${title}，${subtitle}`)
    .onClick(() => this.onSelectRoute(routeId))
  }

  /** 以当前会话权限与界面语言展示可用的工作台入口。 */
  build() {
    Column() {
      HarmonyPageHeader({
        title: '更多',
        primarySymbol: 'sys.symbol.gearshape',
        primaryAccessibility: '系统设置',
        onPrimaryClick: () => this.onSelectRoute('settings')
      })

      Scroll() {
        Column({ space: 14 }) {
          // 1. 顶部非对称 Bento 拼图（站点资源双高主卡 + 下载管理/文件管理双叠 + 整理历史横条）
          Column({ space: 12 }) {
            if (this.resourceSearchEnable && this.canSearch) {
              Row({ space: 12 }) {
                this.resourcesHeroBentoCard()

                Column({ space: 12 }) {
                  if (this.canManage) {
                    this.compactHorizontalBentoCard('downloads', harmonyText(this.locale, this.getUIContext(), '下载管理'),
                      'sys.symbol.arrow_down_circle', '#5B8DF9')
                  }
                  if (this.canManage) {
                    this.compactHorizontalBentoCard('files', harmonyText(this.locale, this.getUIContext(), '文件管理'),
                      'sys.symbol.folder', '#5AC8FA')
                  }
                }
                .layoutWeight(1)
              }
              .width('100%')

              if (this.canManage) { this.historyStripBentoCard() }
            } else if (this.canManage) {
              this.compactHorizontalBentoCard('files', harmonyText(this.locale, this.getUIContext(), '文件管理'),
                'sys.symbol.folder', '#5AC8FA')
              this.historyStripBentoCard()
            }
          }
          .width('100%')

          // 2. 中段主题强调色扩展双卡（插件中心 + 工作流）
          if (this.canAdmin || this.canManage) {
            Row({ space: 12 }) {
              if (this.canAdmin) {
                this.featureAccentBentoCard('plugins', '插件中心', '已安装 · 市场', 'sys.symbol.puzzle', this.accentHex)
              }
              if (this.canManage) {
                this.featureAccentBentoCard('workflows', '工作流', '节点自动化', 'sys.symbol.share', '#6E75F5')
              }
            }
            .width('100%')
          }

          // 3. 底部 3×2 系统工具极简图标坞
          if (this.canAdmin) {
            Column({ space: 10 }) {
            Text('系统工具')
              .fontSize(13.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpSecondaryText(this.isDark))
              .padding({ left: 4 })
              .width('100%')

            Column() {
              Grid() {
                ForEach(HARMONY_SYSTEM_TOOL_ITEMS, (item: HarmonyToolDockItem) => {
                  GridItem() {
                    Column({ space: 8 }) {
                      Stack({ alignContent: Alignment.Center }) {
                        SymbolGlyph($r(item.symbolName))
                          .fontSize(20)
                          .fontColor([item.tintHex])
                      }
                      .width(44)
                      .height(44)
                      .borderRadius(13)
                      .backgroundColor(HarmonyAppearanceStore.withAlpha(item.tintHex, this.isDark ? '38' : '22'))
                      .border({
                        width: 0.75,
                        color: HarmonyAppearanceStore.withAlpha(item.tintHex, this.isDark ? '5C' : '38'),
                        radius: 13
                      })

                      Text(item.title)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(mpPrimaryText(this.isDark))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .width('100%')
                    .padding({ top: 4, bottom: 4 })
                    .borderRadius(14)
                    .hoverEffect(HoverEffect.Highlight)
                    .accessibilityText(item.title)
                    .onClick(() => this.onSelectRoute(item.id))
                  }
                }, (item: HarmonyToolDockItem) => item.id)
              }
              .columnsTemplate(this.dockColumnsTemplate())
              .columnsGap(8)
              .rowsGap(16)
              .width('100%')
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 18, bottom: 18 })
            .borderRadius(22)
            .backgroundColor(this.baseCardBg())
            .border({ width: 0.75, color: this.neutralBorderColor(), radius: 22 })
            }
            .width('100%')
            .padding({ top: 4 })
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
