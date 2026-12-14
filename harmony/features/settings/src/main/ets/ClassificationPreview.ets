import { LengthMetrics } from '@kit.ArkUI';
import { CinematicPanel, HarmonyAppearanceStore, HarmonyEntityLogoPill, HarmonyFormInputRow, HarmonyFormValueRow,
  HarmonySheetHeader, NativeAdaptivePill, mpPrimaryText, mpSecondaryText } from '@moviepilot/design_system';
import { ClassificationPolicy, PolicyRow, policyRow, policyRows, policyStrings } from './ClassificationPolicy';
import { conditionLabels } from './ClassificationConditions';
import { ClassificationService, PolicySnapshot } from './ClassificationService';

/** 选取真实搜索结果进行只读预览，切换草稿或已发布模式时重新求值。 */
@Component
export struct ClassificationPreview {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  service!: ClassificationService;
  snapshot!: PolicySnapshot;
  draft!: ClassificationPolicy;
  mediaType: string = '电影';
  types: string[] = [];
  onClose: () => void = () => {};
  @State private media: string = '';
  @State private keyword: string = '';
  @State private selected: string[] = [];
  @State private draftMode: boolean = true;
  @State private items: PolicyRow[] = [];
  @State private choice: number = -1;
  @State private result: PolicyRow | null = null;
  @State private message: string = '';
  @State private busy: boolean = false;
  @State private expanded: string = '';
  private sequence: number = 0;

  /** 沿用进入预览前的媒体类型。 */
  aboutToAppear(): void { this.media = this.mediaType; }

  /** 离开预览时忽略所有在途响应。 */
  aboutToDisappear(): void { this.sequence++; }

  /** 按来源声明过滤，未声明类型的扩展保留可用。 */
  private sources(): PolicyRow[] {
    const supported = this.media === '音乐' ? ['音乐', 'music'] : (this.media === '电影' ? ['电影', 'movie', 'media'] : ['电视剧', 'tv', 'media']);
    return this.snapshot.sources.filter((row: PolicyRow) => {
      const types = policyStrings(row['media_types'] ?? []);
      return !types.length || types.some((type: string) => supported.includes(type.toLowerCase()));
    });
  }

  /** 更改输入时立即撤下旧媒体和命中解释。 */
  private reset(): void {
    this.sequence++;
    this.busy = false;
    this.choice = -1;
    this.items = [];
    this.result = null;
    this.message = '';
    this.expanded = '';
  }

  /** 重复来源参数由服务层独立编码。 */
  private toggle(source: string): void {
    this.selected = this.selected.includes(source) ? this.selected.filter((name: string) => name !== source) : this.selected.concat([source]);
    this.reset();
  }

  /** 输入或模式改变时仅接纳最后一次查询或预览。 */
  private async run(index: number): Promise<void> {
    if (index < 0) {
      if (!this.keyword.trim()) { return; }
      this.reset();
      this.getUIContext().getFocusController().clearFocus();
    }
    const seq = ++this.sequence;
    this.choice = index;
    this.result = null;
    this.message = '';
    this.expanded = '';
    this.busy = true;
    try {
      if (index < 0) {
        const sources = this.selected.length ? this.selected : this.sources().map((row: PolicyRow) => String(row['media_source']));
        const items = await this.service.search(this.keyword, this.media, sources);
        if (seq !== this.sequence) { return; }
        this.items = items;
        if (!items.length) { this.message = '未找到匹配媒体'; }
      } else {
        const value = await this.service.preview(this.items[index], this.media, this.draftMode ? this.draft : null);
        if (seq === this.sequence) { this.result = value; }
      }
    } catch { if (seq === this.sequence) { this.message = '读取失败，请重试'; } }
    finally { if (seq === this.sequence) { this.busy = false; } }
  }

  /** 保留已选媒体，仅替换求值策略。 */
  private selectMode(draft: boolean): void {
    if (draft === this.draftMode) { return; }
    this.draftMode = draft;
    if (this.choice >= 0) { this.run(this.choice); }
  }

  /** 推荐或生效分类缺失时明确展示未分类。 */
  private path(result: PolicyRow, key: string): string {
    const target = policyRow(result[key] ?? ({} as PolicyRow));
    return policyStrings(target['category_path'] ?? []).join('/') || '未分类';
  }

  /** 匹配结果关联当前模式中的规则名称。 */
  private ruleName(id: string): string {
    const rules = this.draftMode ? this.draft.rules : this.snapshot.active.rules;
    const found = rules.find((rule: PolicyRow) => rule['id'] === id);
    return found ? String(found['name']) : id;
  }

  /** 明确区分未求值、不完整和异常结果。 */
  private status(result: PolicyRow): string {
    const names: Record<string, string> = { 'complete': '已完成', 'partial': '部分事实缺失', 'not_evaluated': '未求值', 'invalid_policy': '策略无效' };
    return names[String(result['state'])] ?? String(result['state']);
  }

  /** 展示分类、标签和叶子条件实际值。 */
  @Builder
  evaluation(result: PolicyRow, response: PolicyRow) {
    CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
      Column({ space: 8 }) {
        Text(this.status(result)).fontColor(mpPrimaryText(this.isDark)).width('100%')
        Text('推荐 · ' + this.path(result, 'recommended')).fontColor(mpPrimaryText(this.isDark)).width('100%')
        Text('生效 · ' + this.path(result, 'effective')).fontColor(mpPrimaryText(this.isDark)).width('100%')
        if (policyStrings(result['labels']).length) {
          Text(policyStrings(result['labels']).join('、')).fontColor(mpSecondaryText(this.isDark)).width('100%')
        }
        ForEach(policyRows(response['warnings']), (row: PolicyRow) => {
          Text(String(row['message'])).fontColor(mpSecondaryText(this.isDark)).width('100%')
        })
        ForEach(policyRows(response['trace']), (trace: PolicyRow) => {
          HarmonyFormValueRow({ label: trace['matched'] ? '命中' : '未命中', value: this.ruleName(String(trace['rule_id'])),
            onTap: () => { this.expanded = this.expanded === trace['rule_id'] ? '' : String(trace['rule_id']); } })
          if (this.expanded === trace['rule_id']) {
            ForEach(policyRows(trace['conditions']), (row: PolicyRow) => {
              Text((row['matched'] ? '✓ ' : '× ') + String(row['field']) + ' ' + (conditionLabels[String(row['operator'])] ?? String(row['operator'])) +
                ' ' + String(row['expected'] ?? '') + ' · 实际 ' + String(row['actual'] ?? '无') + ' ' + String(row['source'] ?? ''))
                .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            })
          }
        }, (trace: PolicyRow) => String(trace['rule_id']))
      }.width('100%')
    }
  }

  /** 沿用设置页来源标识和原生表单，搜索与预览共用一个选择状态。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({ title: '媒体预览', cancelText: '返回', onCancel: this.onClose,
        actionText: '搜索', actionEnabled: this.keyword.trim().length > 0 && !this.busy, onAction: () => { this.run(-1); } })
      Scroll() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            NativeAdaptivePill({ title: '当前草稿', selected: this.draftMode, onTap: () => { this.selectMode(true); } })
            NativeAdaptivePill({ title: '已发布', selected: !this.draftMode, onTap: () => { this.selectMode(false); } })
          }
          Row({ space: 8 }) {
            ForEach(this.types, (type: string) => {
              NativeAdaptivePill({ title: type, selected: this.media === type, onTap: () => {
                if (this.media !== type) { this.media = type; this.selected = []; this.reset(); }
              } })
            }, (type: string) => type)
          }
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
            ForEach(this.sources(), (row: PolicyRow) => {
              HarmonyEntityLogoPill({ kind: 'media_source', value: String(row['media_source']), title: String(row['name'] ?? row['media_source']),
                selected: !this.selected.length || this.selected.includes(String(row['media_source'])), onTap: () => { this.toggle(String(row['media_source'])); } })
            }, (row: PolicyRow) => String(row['media_source']))
          }.width('100%')
          HarmonyFormInputRow({ label: '搜索媒体', value: this.keyword, onChange: (value: string) => { this.keyword = value; this.reset(); },
            onSubmit: () => { if (!this.busy) { this.run(-1); } } })
          if (this.busy) { LoadingProgress().width(24).height(24) }
          if (this.message) { Text(this.message).fontColor(mpSecondaryText(this.isDark)) }
          if (this.result) { this.evaluation(policyRow(this.result['result']), this.result) }
          ForEach(this.items, (item: PolicyRow, index: number) => {
            HarmonyFormValueRow({ label: String(item['title'] ?? item['name'] ?? item['media_id']),
              value: String(item['media_source']) + (index === this.choice ? ' ✓' : ''), onTap: () => { this.run(index); } })
          }, (item: PolicyRow, index: number) => String(item['media_source']) + '/' + String(item['media_id']) + '/' + index)
        }.width('100%').padding({ bottom: 24 })
      }.align(Alignment.Top).layoutWeight(1).width('100%')
    }.width('100%').height('100%')
  }
}
