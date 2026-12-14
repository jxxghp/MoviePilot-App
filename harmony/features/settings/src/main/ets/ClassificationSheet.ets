import { JSON as StorageJSON } from "@kit.ArkTS";
import { MoviePilotRepository } from '@moviepilot/core_rust_bridge';
import { CinematicPanel, HarmonyAppearanceStore, HarmonyFormDivider, HarmonyFormToggleRow, HarmonyFormValueRow,
  HarmonySheetHeader, NativeAdaptivePill, mpPrimaryText, mpSecondaryText } from '@moviepilot/design_system';
import { ClassificationPolicy, PolicyConflict, PolicyRow, copyPolicy, policyRow, policyRows, policyStrings, samePolicy } from './ClassificationPolicy';
import { ClassificationService, PolicyReview, PolicySnapshot } from './ClassificationService';
import { ClassificationEditor } from './ClassificationEditor';
import { ClassificationPreview } from './ClassificationPreview';

/** 目录页进入的分类管理，所有次级编辑均在同一原生弹层中完成。 */
@Component
export struct ClassificationSheet {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @Prop owner: number = -1;
  @Prop music: boolean = false;
  @Link busy: boolean;
  @Link changed: boolean;
  onClose: () => void = () => {};
  @State private snapshot: PolicySnapshot | null = null;
  @State private draft: ClassificationPolicy | null = null;
  @State private remote: ClassificationPolicy | null = null;
  @State private review: PolicyReview | null = null;
  @State private restoring: ClassificationPolicy | null = null;
  @State private history: ClassificationPolicy[] = [];
  @State private notice: string = '';
  @State private type: string = '电影';
  @State private rules: boolean = false;
  @State private page: string = 'main';
  @State private selection: PolicyRow = {};
  @State private expanded: boolean = false;
  private service: ClassificationService | null = null;

  /** 每次打开均重新读取完整基线。 */
  aboutToAppear(): void {
    this.service = new ClassificationService(MoviePilotRepository.shared(), this.owner);
    this.perform('load');
  }

  /** 弹层消失后停止后续请求并忽略迟到结果。 */
  aboutToDisappear(): void {
    this.service?.close();
    this.service = null;
  }

  /** 编辑范围跟随实例的音乐开关。 */
  private types(): string[] { return this.music ? ['电影', '电视剧', '音乐'] : ['电影', '电视剧']; }

  /** 所有替换整份策略的动作均由管理员确认。 */
  private ask(title: string, message: string, accept: () => void): void {
    this.getUIContext().showAlertDialog({ title: title, message: message,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '确认', action: () => { if (this.service && !this.busy) { accept(); } } }
    });
  }

  /** 修改草稿立即撤销复核和旧的回滚意图。 */
  private edit(value: ClassificationPolicy): void {
    this.review = null;
    this.restoring = null;
    this.notice = '';
    this.expanded = false;
    this.draft = value;
    this.changed = !!this.snapshot && !samePolicy(value.raw, this.snapshot.active.raw);
    this.page = 'main';
  }

  /** 整体切换快照时仍保留原始版本作为并发检查基线。 */
  private restore(value: ClassificationPolicy): void {
    const base = this.snapshot?.active;
    if (!base || (!this.music && !value.preservesMusic(base))) { return; }
    this.ask('载入历史版本 ' + value.revision + '？', '将替换当前草稿，确认发布后才会回滚。', () => {
      this.edit(value.basedOn(base));
      this.restoring = value;
    });
  }

  /** 串行检查、读取或发布。写入失败只读取远端供核对，绝不自动重发。 */
  private async perform(action: string): Promise<void> {
    const service = this.service;
    if (!service || this.busy) { return; }
    this.busy = true;
    this.notice = '';
    try {
      if (action === 'load') {
        const loaded = await service.load();
        if (this.service !== service) { return; }
        this.snapshot = loaded;
        this.remote = null;
        this.edit(loaded.active);
        return;
      }
      const snapshot = this.snapshot;
      const draft = this.draft;
      if (!snapshot || !draft) { return; }
      if (action === 'history') {
        const items = await service.history(snapshot.active);
        if (this.service !== service) { return; }
        this.history = items;
        this.page = 'history';
      } else if (action === 'template') {
        const template = await service.policy(true);
        if (this.service !== service) { return; }
        if (!this.music && !template.preservesMusic(snapshot.active)) {
          this.notice = '模板会改变已隐藏的音乐配置';
          return;
        }
        this.edit(template.basedOn(snapshot.active));
      } else if (action === 'check' || action === 'rebase') {
        this.review = null;
        if (action === 'rebase' && this.remote) {
          const latest = await service.load();
          if (this.service !== service) { return; }
          if (!samePolicy(this.remote.raw, latest.active.raw)) { throw new PolicyConflict(); }
          if (!this.music && !draft.preservesMusic(latest.active)) {
            this.notice = '音乐配置已变化，请载入最新策略';
            return;
          }
          this.snapshot = latest;
          this.remote = null;
          this.edit(draft.basedOn(latest.active));
        }
        if (!this.changed || this.remote || !this.draft || !this.snapshot) { return; }
        const checked = await service.review(this.snapshot.active, this.draft, this.snapshot.catalog);
        if (this.service !== service) { return; }
        this.review = checked;
        if (!checked.impact) { this.notice = '请先修复校验问题'; }
      } else if (action === 'publish' && this.review && !this.remote && this.changed) {
        const checked = this.review;
        this.review = null;
        const latest = await service.publish(checked, snapshot.active, draft, this.restoring);
        if (this.service !== service) { return; }
        this.snapshot = { active: latest, catalog: snapshot.catalog, directories: snapshot.directories, sources: snapshot.sources };
        this.edit(latest);
        this.notice = '已发布版本 ' + latest.revision;
      }
    } catch (error) {
      if (this.service !== service) { return; }
      if (action === 'publish' || error instanceof PolicyConflict) {
        this.review = null;
        this.notice = '未确认操作结果，请重新读取核对';
        try {
          const latest = await service.policy();
          if (this.service === service && this.snapshot && !samePolicy(latest.raw, this.snapshot.active.raw)) {
            this.remote = latest;
            this.notice = '版本已变化，草稿已保留';
          }
        } catch { /* 保留本地草稿，由管理员重新读取。 */ }
      } else {
        this.notice = error instanceof Error && error.message.startsWith('请') ? error.message : '操作未完成，请重试';
      }
    } finally { if (this.service === service) { this.busy = false; } }
  }

  /** 分类按路径展示，规则保持全局优先级的相对顺序。 */
  private rows(): PolicyRow[] {
    if (!this.draft) { return []; }
    if (this.rules) {
      return this.draft.rules.filter((row: PolicyRow) => {
        const media = policyStrings(row['media_types']);
        return media.includes(this.type) && (this.music || !media.includes('音乐'));
      });
    }
    return this.draft.categories.filter((row: PolicyRow) => row['media_type'] === this.type)
      .sort((a: PolicyRow, b: PolicyRow) => policyStrings(a['path']).join('/').localeCompare(policyStrings(b['path']).join('/')));
  }

  /** 目标显示完整目录，失效的引用依然保留其标识。 */
  private categoryName(id: Object): string {
    const item = this.draft?.categories.find((row: PolicyRow) => row['id'] === id);
    return item ? policyStrings(item['path']).join('/') : String(id ?? '无');
  }

  /** 标签规则展示附加标签，分类规则展示目标路径。 */
  private subtitle(item: PolicyRow): string {
    if (!this.rules) { return policyStrings(item['path']).join('/'); }
    const target = policyRow(item['target']);
    return item['kind'] === 'category' ? this.categoryName(target['category_id']) : policyStrings(target['labels']).join('、');
  }

  /** 选择或清空当前媒体的兜底分类，不触碰其他类型。 */
  private fallback(id: string): void {
    if (!this.draft) { return; }
    const values = copyPolicy(this.draft.fallbacks, this.type);
    if (id.length > 0) { values[this.type] = id; }
    this.edit(this.draft.withValue('fallbacks', values));
  }

  /** 以稳定身份交换相邻可见规则。 */
  private move(index: number, delta: number): void {
    const rows = this.rows();
    if (this.draft && rows[index] && rows[index + delta]) { this.edit(this.draft.swap(rows[index], rows[index + delta])); }
  }

  /** 打开独立编辑副本，取消时不更新草稿。 */
  private editor(item: PolicyRow): void { this.selection = item; this.page = 'edit'; }

  /** 版本管理与预览入口。 */
  @Builder
  versionPanel() {
    CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
      Column() {
        HarmonyFormValueRow({ label: '版本 ' + this.snapshot?.active.revision,
          value: this.restoring ? '待回滚至 ' + this.restoring.revision : (this.changed ? '未发布' : '版本管理'),
          onTap: () => { this.page = 'versions'; } })
        HarmonyFormDivider()
        HarmonyFormToggleRow({ label: '跨来源补充缺失字段', checked: this.draft?.raw['enrichment_mode'] === 'enrich_missing',
          onChange: (value: boolean) => { if (this.draft) { this.edit(this.draft.withValue('enrichment_mode', value ? 'enrich_missing' : 'primary_only')); } } })
        HarmonyFormDivider()
        HarmonyFormValueRow({ label: '媒体预览', value: '草稿与已发布', onTap: () => { this.page = 'preview'; } })
      }.width('100%')
    }
  }

  /** 读取模板及回滚历史前提示未提交的草稿。 */
  @Builder
  versions() {
    CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
      Column() {
        HarmonyFormValueRow({ label: '历史版本', value: '查看与回滚', onTap: () => { this.perform('history'); } })
        HarmonyFormDivider()
        HarmonyFormValueRow({ label: '载入默认模板', value: '替换草稿', onTap: () => {
          this.ask('载入默认模板？', '将替换整份草稿。', () => { this.perform('template'); });
        } })
        HarmonyFormDivider()
        HarmonyFormValueRow({ label: '重新读取', value: '服务端策略', onTap: () => {
          if (this.changed) { this.ask('丢弃未发布的草稿？', '将重新读取服务端策略。', () => { this.perform('load'); }); }
          else { this.perform('load'); }
        } })
      }.width('100%')
    }
  }

  /** 版本不一致时不允许直接覆盖最新策略。 */
  @Builder
  conflictPanel(latest: ClassificationPolicy) {
    CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
      Column({ space: 10 }) {
        Text('服务端版本 ' + latest.revision + ' · ' + latest.categories.length + ' 个分类、' + latest.rules.length + ' 条规则')
          .fontColor(mpPrimaryText(this.isDark))
        Text('本地草稿 · ' + this.draft?.categories.length + ' 个分类、' + this.draft?.rules.length + ' 条规则')
          .fontColor(mpSecondaryText(this.isDark))
        NativeAdaptivePill({ title: '载入最新策略', onTap: () => {
          this.ask('载入最新策略？', '将丢弃本地草稿。', () => { this.perform('load'); });
        } })
        if (!this.music && !this.draft?.preservesMusic(latest)) {
          Text('音乐配置已变化，请载入最新策略').fontColor(mpSecondaryText(this.isDark))
        }
        NativeAdaptivePill({ title: '保留草稿并重新检查', onTap: () => {
          this.ask('保留本地草稿？', '继续发布会覆盖服务端修改。', () => { this.perform('rebase'); });
        } }).enabled(this.music || this.draft?.preservesMusic(latest) === true)
      }.width('100%')
    }
  }

  /** 展示样本与跳过、降级情况，明确确认才写入。 */
  @Builder
  impactPanel(data: PolicyRow) {
    CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
      Column({ space: 10 }) {
        Text(data['sample_count'] === 0 ? '没有可分析的历史样本' : '近期 ' + data['sample_count'] + ' 条样本，预计变化 ' + data['changed_count'] + ' 条')
          .fontColor(mpPrimaryText(this.isDark)).width('100%')
        Text('跳过 ' + data['skipped_count'] + ' · 无法解析 ' + data['unresolved_count'] + ' · 降级 ' + data['degraded_count'])
          .fontColor(mpSecondaryText(this.isDark)).fontSize(13).width('100%')
        ForEach(policyStrings(data['warnings']), (warning: string) => { Text(warning).fontColor(mpSecondaryText(this.isDark)) })
        if (policyRows(data['changes']).length > 0) {
          NativeAdaptivePill({ title: '变化明细', selected: this.expanded, onTap: () => { this.expanded = !this.expanded; } })
          if (this.expanded) {
            ForEach(policyRows(data['changes']), (row: PolicyRow) => {
              Text(String(row['title'] ?? row['media_type']) + ' · ' + policyStrings(row['changed_fields']).join('、'))
                .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            })
          }
        }
        NativeAdaptivePill({ title: this.restoring ? '确认回滚' : '发布策略', selected: true, onTap: () => {
          this.ask(this.restoring ? '确认回滚？' : '确认发布策略？', '将生成新的策略版本。', () => { this.perform('publish'); });
        } })
      }.width('100%')
    }
  }

  /** 规则采用全局顺序，移动时只交换当前媒体类型的可见项。 */
  @Builder
  itemList() {
    Row({ space: 8 }) {
      ForEach(this.types(), (name: string) => {
        NativeAdaptivePill({ title: name, selected: name === this.type, onTap: () => { this.type = name; } })
      }, (name: string) => name)
    }.width('100%').justifyContent(FlexAlign.Center)
    Row({ space: 8 }) {
      NativeAdaptivePill({ title: '分类', selected: !this.rules, onTap: () => { this.rules = false; } })
      NativeAdaptivePill({ title: '规则', selected: this.rules, onTap: () => { this.rules = true; } })
      Blank()
      NativeAdaptivePill({ title: this.rules ? '新增规则' : '新增分类', onTap: () => { this.editor({}); } })
        .enabled(!this.rules || (this.draft?.rules.length ?? 0) < (this.snapshot?.catalog.maxRules ?? 0))
    }.width('100%')
    CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
      Column() {
        if (!this.rules && this.draft) {
          HarmonyFormValueRow({ label: '默认分类', value: this.categoryName(this.draft.fallbacks[this.type]),
            onTap: () => { this.page = 'fallback'; } })
        }
        ForEach(this.rows(), (item: PolicyRow, index: number) => {
          if (!this.rules || index > 0) { HarmonyFormDivider() }
          Row({ space: 4 }) {
            Column({ space: 4 }) {
              Text(String(item['name']) + (item['enabled'] ? '' : ' · 已停用')).fontColor(mpPrimaryText(this.isDark)).width('100%')
              Text(this.subtitle(item)).fontColor(mpSecondaryText(this.isDark)).fontSize(13).width('100%')
            }.layoutWeight(1).onClick(() => { this.editor(item); })
            if (this.rules) {
              if (index > 0) { NativeAdaptivePill({ title: '上移', onTap: () => { this.move(index, -1); } }) }
              if (index + 1 < this.rows().length) { NativeAdaptivePill({ title: '下移', onTap: () => { this.move(index, 1); } }) }
            } else if (policyStrings(item['path']).length < (this.snapshot?.catalog.pathDepth ?? 0)) {
              NativeAdaptivePill({ title: '加子分类', onTap: () => { this.editor({ 'parent': this.subtitle(item) + '/' }); } })
            }
          }.width('100%').padding({ left: this.rules ? 14 : 14 + 10 * Math.min(5, policyStrings(item['path']).length - 1),
            top: 12, bottom: 12, right: 12 })
        }, (item: PolicyRow, index: number) => this.type + String(index) + StorageJSON.stringify(item))
        if (!this.rows().length) {
          Text(this.rules ? '暂无规则' : '暂无分类').fontColor(mpSecondaryText(this.isDark)).padding(16)
        }
      }.width('100%')
    }
  }

  /** 切换历史、兜底和版本页面时保留同一份草稿。 */
  @Builder
  content() {
    if (!this.snapshot || !this.draft) {
      if (!this.busy) { NativeAdaptivePill({ title: '重新读取', onTap: () => { this.perform('load'); } }) }
    } else if (this.page === 'versions') {
      this.versions()
    } else if (this.page === 'history') {
      if (!this.history.length) { Text('暂无历史版本').fontColor(mpSecondaryText(this.isDark)) }
      ForEach(this.history, (item: ClassificationPolicy) => {
        CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
          HarmonyFormValueRow({ label: '版本 ' + item.revision, value: item.categories.length + ' 个分类、' + item.rules.length + ' 条规则\n' + String(item.raw['updated_at'] ?? ''),
            onTap: () => { this.restore(item); } }).enabled(this.music || (this.snapshot !== null && item.preservesMusic(this.snapshot.active)))
        }
      }, (item: ClassificationPolicy) => String(item.revision))
    } else if (this.page === 'fallback') {
      NativeAdaptivePill({ title: '无', selected: !this.draft.fallbacks[this.type], onTap: () => { this.fallback(''); } })
      ForEach(this.rows(), (item: PolicyRow) => {
        if (item['enabled'] === true) {
          NativeAdaptivePill({ title: this.subtitle(item), selected: this.draft?.fallbacks[this.type] === item['id'],
            onTap: () => { this.fallback(String(item['id'])); } })
        }
      }, (item: PolicyRow) => String(item['id']))
    } else {
      if (this.remote) { this.conflictPanel(this.remote) }
      this.versionPanel()
      if (this.review) {
        ForEach(this.review.issues, (issue: string) => { Text(issue).fontColor(mpSecondaryText(this.isDark)).width('100%') })
        if (this.review.impact) { this.impactPanel(this.review.impact) }
      }
      this.itemList()
    }
  }

  /** 按子页提供明确标题。 */
  private heading(): string {
    if (this.page === 'fallback') { return '默认分类'; }
    if (this.page === 'versions') { return '版本管理'; }
    return this.page === 'history' ? '历史版本' : '分类策略';
  }

  /** 复用系统半模态和固定标题栏，编辑与预览各自持有独立临时状态。 */
  build() {
    Column({ space: 12 }) {
      if (this.page === 'edit' && this.snapshot && this.draft) {
        ClassificationEditor({ snapshot: this.snapshot, draft: this.draft, item: this.selection, types: this.types(),
          mediaType: this.type, rule: this.rules, onCancel: () => { this.page = 'main'; },
          onApply: (value: ClassificationPolicy) => { this.edit(value); } })
      } else if (this.page === 'preview' && this.snapshot && this.draft && this.service) {
        ClassificationPreview({ service: this.service, snapshot: this.snapshot, draft: this.draft,
          mediaType: this.type, types: this.types(), onClose: () => { this.page = 'main'; } })
      } else {
        HarmonySheetHeader({ title: this.heading(), cancelText: this.page === 'main' ? '关闭' : '返回',
          actionText: this.page === 'main' ? '检查' : '', actionEnabled: this.changed && !this.remote && !this.busy,
          onCancel: () => { if (!this.busy) { if (this.page === 'main') { this.onClose(); } else { this.page = 'main'; } } },
          onAction: () => { this.perform('check'); } })
        if (this.busy) { LoadingProgress().width(24).height(24) }
        if (this.notice) { Text(this.notice).fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%') }
        Scroll() {
          Column({ space: 12 }) { this.content() }.enabled(!this.busy).width('100%').padding({ bottom: 24 })
        }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
      }
    }.padding(20).width('100%').height('100%')
  }
}
