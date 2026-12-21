import {
  MoviePilotRepository,
  MpPluginItem,
  PluginSourceCandidate,
  PluginSourceConfirmation,
  PluginSourceIdentity,
  PluginSourceInstallOutcome,
  PluginSourceOptions,
  buildPluginSourceConfirmation,
  hasTrustedOnlinePluginSource,
  hasUnsupportedPluginSourceType,
  hasValidPluginSourceRevision,
  localPluginSourceDisplayPath,
  pluginSourceActionCandidates,
  pluginSourceKeyLabel,
  pluginSourceLocalCandidate,
  pluginSourceTypeLabel,
  resolvePluginManagementSourceId,
  shouldShowPluginPayloadSource
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyAppearanceStore,
  HarmonySheetHeader,
  HarmonyThemeColors,
  NativeAdaptiveBadge,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';

/** 已安装插件「关于与来源绑定」原生半模态面板（对齐 Android 与 iOS 契约与视觉层次）。 */
@Component
export struct PluginAboutSheet {
  @Prop isDark: boolean = true;
  @Prop accentHex: string = '#3B82F6';
  @Prop owner: number = -1;
  @Prop isSuperuser: boolean = false;
  @Prop plugin: MpPluginItem = {
    id: '',
    pluginName: '',
    pluginDesc: '',
    pluginVersion: '',
    pluginAuthor: '',
    installed: false,
    state: false,
    hasPage: false,
    iconUrl: '',
    renderMode: 'vuetify'
  };
  @StorageProp(MoviePilotRepository.KEY_DASHBOARD_SESSION) @Watch('onSessionChanged') currentSession: number = -1;
  onClose: () => void = () => {};
  onChanged: () => void = () => {};

  @State private options: PluginSourceOptions | null = null;
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private outcome: PluginSourceInstallOutcome | null = null;
  @State private choicesOpen: boolean = false;
  @State private selectedKey: string = '';
  private active: boolean = false;

  /** 获取物理源插件 ID（分身操作始终落到源插件）。 */
  private sourceId(): string {
    return resolvePluginManagementSourceId(this.plugin.id, this.plugin.sourcePluginId);
  }

  /** 安全读取当前来源身份，便于 ArkTS 严格空安全检查。 */
  private currentIdentity(): PluginSourceIdentity | null {
    return this.options ? this.options.identity : null;
  }

  private isBound(): boolean {
    return hasTrustedOnlinePluginSource(this.currentIdentity()) && !this.isUnsupported();
  }

  private isUnsupported(): boolean {
    return hasUnsupportedPluginSourceType(this.currentIdentity());
  }

  private trustedSourceType(): string {
    const id = this.currentIdentity();
    return id ? id.trustedSourceType : 'unknown';
  }

  private trustedSourceKey(): string {
    const id = this.currentIdentity();
    return id ? id.trustedSourceKey : '';
  }

  private payloadSourceType(): string {
    const id = this.currentIdentity();
    return id ? id.payloadSourceType : 'unknown';
  }

  private payloadSourceKey(): string {
    const id = this.currentIdentity();
    return id ? id.payloadSourceKey : '';
  }

  private localDisplayPath(): string {
    const candidate = pluginSourceLocalCandidate(this.options);
    return candidate ? localPluginSourceDisplayPath(candidate) : '';
  }

  private hasLocalCandidate(): boolean {
    return pluginSourceLocalCandidate(this.options) !== null;
  }

  private selectionReason(): string {
    return this.options ? this.options.selectionReason : '';
  }

  private selectionIsAlert(): boolean {
    if (!this.options) { return false; }
    const s = this.options.selectionStatus;
    return s === 'unavailable' || s === 'incomplete' || s === 'conflict';
  }

  private actionCandidates(): PluginSourceCandidate[] {
    return pluginSourceActionCandidates(this.options);
  }

  private missingValidRevision(): boolean {
    return this.isBound() && !hasValidPluginSourceRevision(this.currentIdentity());
  }

  private canSubmitSelection(): boolean {
    return !this.loading && !this.busy
      && buildPluginSourceConfirmation(this.options, this.selectedKey, this.plugin.pluginName || this.plugin.id) !== null;
  }

  private outcomeIsRestart(): boolean {
    return this.outcome !== null && this.outcome.restartRequired;
  }

  private outcomeDescription(): string {
    if (!this.outcome) { return ''; }
    if (this.outcome.message.length > 0) { return this.outcome.message; }
    return this.outcome.restartRequired ? '请重启 MoviePilot 后完成依赖更新。' : '插件来源与当前版本已更新。';
  }

  /** 判断当前面板仍属于打开时的会话且具有管理员权限。 */
  private ownedAdmin(): boolean {
    return this.active && this.isSuperuser && MoviePilotRepository.shared().canConfigureSystem(this.owner);
  }

  /** 切换账号或服务器时立即关闭旧工作域。 */
  private onSessionChanged(): void {
    if (this.currentSession !== this.owner) {
      this.active = false;
      this.onClose();
    }
  }

  /** 打开时自动读取来源信息；非管理员不发起受保护请求。 */
  aboutToAppear(): void {
    this.active = true;
    if (this.plugin.installed && this.ownedAdmin()) {
      this.loadOptions(false, true);
    }
  }

  /** 关闭时丢弃迟到回执。 */
  aboutToDisappear(): void {
    this.active = false;
  }

  /** 查询插件权威来源身份与在线候选，格式损坏时不伪装为未绑定。 */
  private async loadOptions(force: boolean, clearOutcome: boolean): Promise<void> {
    if (!this.ownedAdmin()) {
      this.loading = false;
      this.options = null;
      return;
    }
    this.loading = true;
    this.error = '';
    if (clearOutcome) { this.outcome = null; }
    this.options = null;
    this.selectedKey = '';
    try {
      const result = await MoviePilotRepository.shared().fetchPluginSourceOptions(this.sourceId(), this.owner, force);
      if (this.ownedAdmin()) {
        this.options = result;
      }
    } catch (err) {
      if (this.ownedAdmin()) {
        const msg = err instanceof Error ? err.message : '';
        this.error = msg.length > 0 ? msg : '来源信息暂时无法读取，请稍后重试';
      }
    } finally {
      if (this.active) {
        this.loading = false;
      }
    }
  }

  /** 弹出系统原生确认框，冻结目标仓库与 CAS revision 后再提交。 */
  private requestConfirmation(): void {
    if (this.busy || !this.ownedAdmin()) { return; }
    const pending = buildPluginSourceConfirmation(this.options, this.selectedKey, this.plugin.pluginName || this.plugin.id);
    if (!pending) { return; }
    this.getUIContext().showAlertDialog({
      title: pending.title,
      message: pending.description,
      autoCancel: false,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: pending.actionLabel,
        fontColor: pending.isThirdParty ? '#F29B38' : this.accentHex,
        action: () => {
          this.submitConfirmation(pending);
        }
      }
    });
  }

  /** 执行绑定或换源事务；失败不自动重试，提示重新读取确认结果。 */
  private async submitConfirmation(pending: PluginSourceConfirmation): Promise<void> {
    if (this.busy || !this.ownedAdmin()) { return; }
    this.busy = true;
    this.error = '';
    this.outcome = null;
    try {
      const srcId = this.sourceId();
      const repo = MoviePilotRepository.shared();
      const res = pending.expectedRevision === null
        ? await repo.bindPluginSource(srcId, pending.target.repoUrl, this.owner)
        : await repo.changePluginSource(srcId, pending.target.repoUrl, pending.expectedRevision, this.owner);
      if (!this.ownedAdmin()) { return; }
      this.choicesOpen = false;
      this.selectedKey = '';
      this.options = null;
      if (res.ok) {
        this.outcome = res;
        this.onChanged();
        await this.loadOptions(true, false);
      } else {
        this.error = `${res.message}。请重新读取来源信息确认结果，不要重复提交。`;
      }
    } catch (err) {
      if (this.ownedAdmin()) {
        const msg = err instanceof Error ? err.message : '';
        this.choicesOpen = false;
        this.selectedKey = '';
        this.options = null;
        this.error = `${msg.length > 0 ? msg : '仓库操作未能确认'}。请重新读取来源信息确认结果，不要重复提交。`;
      }
    } finally {
      if (this.active) {
        this.busy = false;
      }
    }
  }

  /** 语义提示条（错误/警告/信息/成功）。 */
  @Builder
  private calloutBanner(tintHex: string, iconChar: string, useCheckIcon: boolean, message: string, title: string = '',
    actionLabel: string = '', onAction: () => void = () => {}) {
    Row({ space: 8 }) {
      if (useCheckIcon) {
        SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
          .fontSize(16)
          .fontColor([tintHex])
          .margin({ top: 1 })
      } else {
        Text(iconChar)
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(tintHex)
          .width(16)
          .height(16)
          .textAlign(TextAlign.Center)
          .borderRadius(8)
          .backgroundColor(HarmonyAppearanceStore.withAlpha(tintHex, '22'))
          .margin({ top: 2 })
      }
      Column({ space: 2 }) {
        if (title.length > 0) {
          Text(title)
            .fontSize(12.5)
            .fontWeight(FontWeight.Bold)
            .fontColor(tintHex)
        }
        Text(message)
          .fontSize(12.5)
          .lineHeight(18)
          .fontColor(title.length > 0 ? mpSecondaryText(this.isDark) : mpPrimaryText(this.isDark))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (actionLabel.length > 0) {
        Text(actionLabel)
          .fontSize(12.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(tintHex)
          .padding({ left: 8, right: 4, top: 4, bottom: 4 })
          .onClick(() => onAction())
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(12)
    .backgroundColor(HarmonyAppearanceStore.withAlpha(tintHex, '1C'))
    .border({ width: 0.6, color: HarmonyAppearanceStore.withAlpha(tintHex, '4D') })
  }

  /** 键值信息行，保持标签与内容对齐。 */
  @Builder
  private metadataRow(label: string, badgeText: string, badgeTint: string, valueText: string, mono: boolean = false) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(12.5)
        .fontColor(mpSecondaryText(this.isDark))
      Blank().layoutWeight(1)
      if (badgeText.length > 0) {
        NativeAdaptiveBadge({ text: badgeText, tintHex: badgeTint })
      }
      if (valueText.length > 0) {
        Text(valueText)
          .fontSize(mono ? 12 : 13)
          .fontWeight(mono ? FontWeight.Normal : FontWeight.Medium)
          .fontColor(mono ? mpSecondaryText(this.isDark) : mpPrimaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  /** 在线候选单选卡片。 */
  @Builder
  private candidateCard(candidate: PluginSourceCandidate, enabled: boolean) {
    Row({ space: 10 }) {
      SymbolGlyph(this.selectedKey === candidate.sourceKey ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
        .fontSize(20)
        .fontColor([this.selectedKey === candidate.sourceKey ? this.accentHex : mpSecondaryText(this.isDark)])
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(pluginSourceKeyLabel(candidate.sourceKey))
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(mpPrimaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          NativeAdaptiveBadge({
            text: pluginSourceTypeLabel(candidate.sourceType),
            tintHex: candidate.sourceType === 'official' ? '#148A47' : '#F29B38'
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        Text(`v${candidate.pluginVersion || '-'} · ${(candidate.packageGeneration || '').toUpperCase()}`)
          .fontSize(12)
          .fontColor(mpSecondaryText(this.isDark))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(14)
    .backgroundColor(
      this.selectedKey === candidate.sourceKey
        ? HarmonyAppearanceStore.withAlpha(this.accentHex, '1F')
        : HarmonyThemeColors.chipFill(this.isDark)
    )
    .border({
      width: this.selectedKey === candidate.sourceKey ? 1 : 0.6,
      color: this.selectedKey === candidate.sourceKey ? HarmonyAppearanceStore.withAlpha(this.accentHex, '8C') : HarmonyThemeColors.divider(this.isDark)
    })
    .enabled(enabled)
    .accessibilitySelected(this.selectedKey === candidate.sourceKey)
    .onClick(() => {
      if (enabled) {
        this.selectedKey = candidate.sourceKey;
      }
    })
  }

  /** 插件来源绑定主区块。 */
  @Builder
  private sourceBindingSection() {
    CinematicPanel({ panelPadding: 15, cornerRadius: 18 }) {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          SymbolGlyph(this.isBound() ? $r('sys.symbol.checkmark_shield') : $r('sys.symbol.lock_shield'))
            .fontSize(18)
            .fontColor([this.isUnsupported() ? '#F29B38' : (this.isBound() ? '#148A47' : this.accentHex)])
          Text('来源绑定')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
          if (this.isSuperuser) {
            if (this.isUnsupported()) {
              NativeAdaptiveBadge({ text: '需更新客户端', tintHex: '#F29B38' })
            } else if (this.options !== null) {
              NativeAdaptiveBadge({
                text: this.isBound() ? '已绑定' : '未绑定',
                tintHex: this.isBound() ? '#148A47' : '#F29B38'
              })
            } else if (this.error.length > 0) {
              NativeAdaptiveBadge({ text: '读取失败', tintHex: '#E84855' })
            }
          }
          Blank().layoutWeight(1)
          if (this.isSuperuser) {
            if (this.loading || this.busy) {
              LoadingProgress().width(18).height(18).color(this.accentHex)
            } else {
              SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                .fontSize(18)
                .fontColor([mpSecondaryText(this.isDark)])
                .padding(6)
                .accessibilityText('重新读取来源')
                .onClick(() => { this.loadOptions(true, true); })
            }
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (!this.isSuperuser) {
          this.calloutBanner(this.isDark ? '#9CA3AF' : '#64748B', 'i', false, '仅管理员可查看和修改插件仓库绑定。')
        } else {
          if (this.loading && this.options === null) {
            Row({ space: 10 }) {
              LoadingProgress().width(16).height(16).color(this.accentHex)
              Text('正在读取插件来源信息…').fontSize(13).fontColor(mpSecondaryText(this.isDark))
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 12, bottom: 12 })
            .borderRadius(12)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          }

          if (this.error.length > 0) {
            this.calloutBanner(
              '#E84855',
              '!',
              false,
              this.error,
              '',
              (!this.loading && !this.busy) ? '重试' : '',
              () => { this.loadOptions(true, true); }
            )
          }

          if (this.options !== null) {
            Column({ space: 8 }) {
              if (this.isBound()) {
                this.metadataRow(
                  '绑定仓库',
                  pluginSourceTypeLabel(this.trustedSourceType()),
                  this.trustedSourceType() === 'official' ? '#148A47' : '#F29B38',
                  pluginSourceKeyLabel(this.trustedSourceKey())
                )
              } else if (this.isUnsupported()) {
                this.metadataRow('绑定仓库', '', '#F29B38', this.trustedSourceType())
              } else {
                this.metadataRow('绑定仓库', '', '', '未绑定')
              }

              if (shouldShowPluginPayloadSource(this.currentIdentity())) {
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                if (this.payloadSourceType() === 'local') {
                  this.metadataRow('运行来源', '本地', '#148A47', '')
                } else {
                  this.metadataRow('运行来源', '', '', pluginSourceKeyLabel(this.payloadSourceKey()))
                }
              }

              if (this.hasLocalCandidate()) {
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                this.metadataRow('本地路径', '', '', this.localDisplayPath() || '已配置本地来源', true)
              }
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .borderRadius(12)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))

            Text(
              this.isUnsupported()
                ? '检测到新的来源类型，请升级客户端后再修改绑定。'
                : (this.isBound()
                  ? '插件只会从已绑定仓库接收更新。'
                  : '当前插件尚未绑定在线仓库，请从下方选择后确认绑定。')
            )
              .fontSize(12.5)
              .lineHeight(18)
              .fontColor(mpSecondaryText(this.isDark))
              .width('100%')

            if (this.hasLocalCandidate()) {
              Text('本地载荷与在线仓库绑定分别管理，本地来源不可作为在线绑定目标。')
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
                .width('100%')
            }

            if (this.isUnsupported()) {
              this.calloutBanner(
                '#F29B38',
                '!',
                false,
                `当前来源类型（${this.trustedSourceType()}）暂不受此版本支持，已禁用修改以避免误操作。`
              )
            }

            if (this.selectionReason().length > 0) {
              if (this.selectionIsAlert()) {
                this.calloutBanner('#F29B38', '!', false, this.selectionReason())
              } else {
                Text(this.selectionReason())
                  .fontSize(12)
                  .fontColor(mpSecondaryText(this.isDark))
                  .width('100%')
              }
            }

            if (!this.isUnsupported()) {
              if (this.missingValidRevision()) {
                this.calloutBanner(
                  '#F29B38',
                  '!',
                  false,
                  '来源版本缺失或无效，请重新读取后再更换仓库。',
                  '',
                  (!this.loading && !this.busy) ? '重新读取' : '',
                  () => { this.loadOptions(true, true); }
                )
              } else if (this.actionCandidates().length === 0) {
                Text(this.isBound() ? '暂无其他可用在线仓库' : '当前没有可用于绑定的在线仓库')
                  .fontSize(12.5)
                  .fontColor(mpSecondaryText(this.isDark))
                  .width('100%')
              } else if (!this.choicesOpen) {
                Button(this.isBound() ? '更换仓库' : '绑定仓库')
                  .width('100%')
                  .height(44)
                  .borderRadius(22)
                  .fontSize(14.5)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.accentHex)
                  .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, '1F'))
                  .enabled(!this.loading && !this.busy)
                  .onClick(() => {
                    this.selectedKey = '';
                    this.choicesOpen = true;
                  })
              } else {
                Column({ space: 8 }) {
                  Text('选择目标在线仓库')
                    .fontSize(12.5)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpSecondaryText(this.isDark))
                    .width('100%')
                  ForEach(
                    this.actionCandidates(),
                    (candidate: PluginSourceCandidate) => {
                      this.candidateCard(candidate, !this.loading && !this.busy)
                    },
                    (candidate: PluginSourceCandidate) => candidate.sourceKey
                  )
                  Row({ space: 10 }) {
                    Button('取消')
                      .layoutWeight(1)
                      .height(44)
                      .borderRadius(22)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(mpPrimaryText(this.isDark))
                      .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                      .enabled(!this.busy)
                      .onClick(() => {
                        this.choicesOpen = false;
                        this.selectedKey = '';
                      })
                    Button(this.isBound() ? '更换仓库' : '绑定仓库')
                      .layoutWeight(1)
                      .height(44)
                      .borderRadius(22)
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(Color.White)
                      .backgroundColor(this.accentHex)
                      .enabled(this.canSubmitSelection())
                      .onClick(() => { this.requestConfirmation(); })
                  }
                  .width('100%')
                }
                .width('100%')
              }
            }
          }

          if (this.sourceId() !== this.plugin.id) {
            this.calloutBanner(
              '#F29B38',
              '!',
              false,
              `此绑定属于源插件 ${this.sourceId()}，更改将影响同源插件的所有实例。`
            )
          }

          if (this.outcome !== null) {
            this.calloutBanner(
              this.outcomeIsRestart() ? '#F29B38' : '#148A47',
              '!',
              !this.outcomeIsRestart(),
              this.outcomeDescription(),
              this.outcomeIsRestart() ? '已完成，需重启生效' : '仓库操作已完成'
            )
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    Column({ space: 14 }) {
      HarmonySheetHeader({
        title: `关于 · ${this.plugin.pluginName || this.plugin.id}`,
        cancelText: '关闭',
        onCancel: () => {
          if (!this.busy) { this.onClose(); }
        }
      })

      Scroll() {
        Column({ space: 12 }) {
          CinematicPanel({ panelPadding: 15, cornerRadius: 18 }) {
            Column({ space: 8 }) {
              Text(this.plugin.pluginName || this.plugin.id)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(mpPrimaryText(this.isDark))
              Text(`版本：v${this.plugin.pluginVersion || '-'}`)
                .fontSize(13)
                .fontColor(mpSecondaryText(this.isDark))
              Text(`作者：${this.plugin.pluginAuthor || 'MoviePilot'}`)
                .fontSize(13)
                .fontColor(mpSecondaryText(this.isDark))
              if (this.plugin.pluginDesc.length > 0) {
                Text(this.plugin.pluginDesc)
                  .fontSize(13)
                  .lineHeight(19)
                  .fontColor(mpSecondaryText(this.isDark))
              }
              Text(`插件 ID：${this.plugin.id}`)
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
              if (this.sourceId() !== this.plugin.id) {
                Text(`源插件：${this.sourceId()}`)
                  .fontSize(12)
                  .fontColor(mpSecondaryText(this.isDark))
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.plugin.installed) {
            this.sourceBindingSection()
          }
        }
        .width('100%')
        .padding({ bottom: 24 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')
    }
    .padding({ left: 20, right: 20, top: 14, bottom: 24 })
    .width('100%')
    .height('100%')
  }
}
