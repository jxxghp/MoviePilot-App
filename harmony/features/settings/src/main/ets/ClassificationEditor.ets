import { util, JSON as StorageJSON } from '@kit.ArkTS';
import { LengthMetrics } from '@kit.ArkUI';
import { CinematicPanel, HarmonyAppearanceStore, HarmonyEntityLogoPill, HarmonyFormDivider, HarmonyFormInputRow, HarmonyFormMultilineRow,
  HarmonyFormToggleRow, HarmonyFormValueRow, HarmonySheetHeader, NativeAdaptivePill, mpPrimaryText, mpSecondaryText } from '@moviepilot/design_system';
import { ClassificationPolicy, PolicyRow, copyPolicy, ensurePolicy, policyRow, policyStrings } from './ClassificationPolicy';
import { ConditionDraft, PolicyField, conditionLabels, listOperators, unaryOperators } from './ClassificationConditions';
import { PolicySnapshot } from './ClassificationService';

/** 选择一项时保留未显示的来源和其他媒体类型。 */
function toggleChoice(values: string[], key: string): string[] {
  return values.includes(key) ? values.filter((item: string) => item !== key) : values.concat([key]);
}

/** 分类与规则的本地编辑副本，确认后才合并到策略草稿。 */
@Component
export struct ClassificationEditor {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  snapshot!: PolicySnapshot;
  draft!: ClassificationPolicy;
  item: PolicyRow = {};
  types: string[] = [];
  mediaType: string = '电影';
  rule: boolean = false;
  onCancel: () => void = () => {};
  onApply: (value: ClassificationPolicy) => void = () => {};
  @State private name: string = '';
  @State private path: string = '';
  @State private tags: string = '';
  @State private entryEnabled: boolean = true;
  @State private kind: string = 'category';
  @State private media: string[] = [];
  @State private sources: string[] = [];
  @State private target: string = '';
  @State private node: PolicyRow = {};
  @State private current: ConditionDraft | null = null;
  @State private error: string = '';
  @State private refs: string[] = [];
  private parents: ConditionDraft[] = [];
  private originalTags: string[] = [];
  private entryId: string = '';

  /** 新条目仅生成一次身份，原有标签和路径只在明确修改时覆盖。 */
  aboutToAppear(): void {
    this.entryId = String(this.item['id'] ?? ((this.rule ? 'rule.' : 'category.') + util.generateRandomUUID()));
    this.name = String(this.item['name'] ?? '');
    this.entryEnabled = this.item['enabled'] !== false;
    if (this.rule) {
      const output = policyRow(this.item['target'] ?? ({} as PolicyRow));
      this.kind = String(this.item['kind'] ?? 'category');
      this.media = policyStrings(this.item['media_types'] ?? [this.mediaType]);
      this.sources = policyStrings(this.item['sources'] ?? []);
      this.node = policyRow(this.item['when'] ?? ({} as PolicyRow));
      this.target = String(output['category_id'] ?? '');
      this.originalTags = policyStrings(output['labels'] ?? []);
    } else {
      this.path = this.item['path'] ? policyStrings(this.item['path']).join('/') : String(this.item['parent'] ?? '');
      this.originalTags = policyStrings(this.item['labels'] ?? []);
      if (this.item['id']) { this.refs = this.draft.references(this.item, this.snapshot.directories); }
    }
    this.tags = this.originalTags.join('\n');
  }

  /** 展示与当前规则类型一致且已启用的分类。 */
  private targets(): PolicyRow[] {
    return this.draft.categories.filter((row: PolicyRow) => row['enabled'] === true && this.media.length === 1 && row['media_type'] === this.media[0]);
  }

  /** 生成规则目标，保留未展开的条件和扩展字段。 */
  private updated(): PolicyRow {
    ensurePolicy(this.name.trim().length > 0, '请填写名称');
    const row = copyPolicy(this.item, 'parent');
    row['id'] = this.entryId;
    row['name'] = this.name.trim();
    row['enabled'] = this.entryEnabled;
    const labels = this.tags === this.originalTags.join('\n') ? this.originalTags :
      this.tags.split('\n').map((value: string) => value.trim()).filter((value: string) => value.length > 0);
    if (!this.rule) {
      const full = !this.item['id'] && (!this.path.trim() || this.path.endsWith('/')) ? this.path + this.name.trim() : this.path;
      row['path'] = full.split('/').map((value: string) => value.trim());
      row['media_type'] = this.mediaType;
      row['labels'] = labels;
      return row;
    }
    ensurePolicy(this.media.length > 0, '请选择媒体类型');
    ensurePolicy(Object.keys(this.node).length > 0, '请设置匹配条件');
    if (this.kind === 'category') { ensurePolicy(this.targets().some((item: PolicyRow) => item['id'] === this.target), '请选择目标分类'); }
    else { ensurePolicy(labels.length > 0, '请填写输出标签'); }
    const output: Record<string, Object | null> = copyPolicy(policyRow(this.item['target'] ?? ({} as PolicyRow)));
    output['labels'] = labels;
    output['category_id'] = this.kind === 'category' ? this.target : null;
    row['kind'] = this.kind;
    row['media_types'] = this.media;
    row['sources'] = this.sources;
    row['when'] = this.node;
    row['target'] = output;
    return row;
  }

  /** 应用前检查引用和服务端限制，失败保留当前编辑。 */
  private save(remove: boolean): void {
    try {
      ensurePolicy(!this.refs.length || (!remove && this.entryEnabled), '请先调整引用');
      const result = this.draft.replace(this.rule ? 'rules' : 'categories', this.entryId, remove ? null : this.updated());
      this.snapshot.catalog.check(result);
      if (!this.rule) { result.checkReferences(this.snapshot.active, this.snapshot.directories); }
      this.onApply(result);
    } catch (error) { this.error = error instanceof Error ? error.message : '请检查输入'; }
  }

  /** 删除只更新草稿，仍需检查和发布才会生效。 */
  private confirmDelete(): void {
    this.getUIContext().showAlertDialog({ title: this.rule ? '删除规则？' : '删除分类？', message: this.name,
      primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '删除', action: () => { this.save(true); } } });
  }

  /** 每层条件单独保存未确认的输入。 */
  private enter(value: PolicyRow, index: number): void {
    if (this.current) { this.parents.push(this.current); }
    this.current = new ConditionDraft(value, index, this.snapshot.catalog.available(this.media));
    this.error = '';
  }

  /** 应用时才改写上层对应索引，取消直接回到上层。 */
  private finishCondition(apply: boolean): void {
    const current = this.current;
    if (!current) { return; }
    try {
      const parent = this.parents[this.parents.length - 1];
      if (apply) {
        const result = current.result(this.snapshot.catalog.available(this.media), this.sources);
        if (parent) { parent.merge(current.index, result); } else { this.node = result; }
      }
      this.current = this.parents.pop() ?? null;
      this.error = '';
    } catch (error) { this.error = error instanceof Error ? error.message : '请检查条件'; }
  }

  /** 只修改指定位置的条件值，更新数组以触发界面重绘。 */
  private entry(index: number, value: string, remove: boolean = false): void {
    if (!this.current) { return; }
    const entries = this.current.entries.slice();
    if (remove) { entries.splice(index, 1); } else { entries[index] = value; }
    this.current.entries = entries;
  }

  /** 切换分组时不静默丢弃多个子项。 */
  private selectKind(kind: string): void {
    if (!this.current) { return; }
    if (kind === 'not' && this.current.children.length > 1) { this.error = '取反只能包含一个条件'; return; }
    this.current.kind = kind;
    this.error = '';
  }

  /** 依据服务端字段目录展示选项，自定义值和区间端点分别编辑。 */
  @Builder
  values(field: PolicyField, condition: ConditionDraft) {
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
      ForEach(field.operators, (op: string) => {
        NativeAdaptivePill({ title: conditionLabels[op] ?? op, selected: condition.operator === op,
          onTap: () => { condition.select(field.id, op); } })
      }, (op: string) => field.id + ':' + op)
    }.width('100%')
    if (!unaryOperators.includes(condition.operator)) {
      ForEach(condition.entries, (value: string, index: number) => {
        if (field.choices(this.sources).length > 0) {
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
            ForEach(field.choices(this.sources), (item: PolicyRow) => {
              NativeAdaptivePill({ title: String(item['label']), selected: String(item['value']) === condition.entries[index],
                onTap: () => { this.entry(index, String(item['value'])); } })
            }, (item: PolicyRow) => String(item['value']))
          }.width('100%')
        }
        if (!field.choices(this.sources).length || field.custom) {
          HarmonyFormInputRow({ label: condition.operator === 'between' ? (index === 0 ? '起点' : '终点') : '值 ' + (index + 1),
            value: condition.entries[index], onChange: (text: string) => { this.entry(index, text); } })
        }
        if (listOperators.includes(condition.operator) && condition.operator !== 'between' && condition.entries.length > 1) {
          NativeAdaptivePill({ title: '移除值', onTap: () => { this.entry(index, '', true); } })
        }
      }, (value: string, index: number) => field.id + ':' + condition.operator + ':' + index)
      if (listOperators.includes(condition.operator) && condition.operator !== 'between') {
        NativeAdaptivePill({ title: '添加值', onTap: () => { this.entry(condition.entries.length, ''); } })
      }
    }
  }

  /** 同一弹层逐层进入条件，限制深度并保留退役字段的原始内容。 */
  @Builder
  conditionForm(condition: ConditionDraft) {
    Row({ space: 6 }) {
      ForEach(this.parents.length < this.snapshot.catalog.depth ? ['field', 'all', 'any', 'not'] : ['field'], (kind: string) => {
        NativeAdaptivePill({ title: conditionLabels[kind], selected: condition.kind === kind, onTap: () => { this.selectKind(kind); } })
      }, (kind: string) => kind)
    }
    if (condition.kind === 'field') {
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
        ForEach(this.snapshot.catalog.available(this.media), (field: PolicyField) => {
          NativeAdaptivePill({ title: field.title, selected: condition.field === field.id,
            onTap: () => { if (field.id !== condition.field) { condition.select(field.id, field.operators[0]); } } })
        }, (field: PolicyField) => field.id)
      }.width('100%')
      ForEach(this.snapshot.catalog.available(this.media), (field: PolicyField) => {
        if (field.id === condition.field) { this.values(field, condition) }
      }, (field: PolicyField) => field.id)
    } else {
      ForEach(condition.children, (child: PolicyRow, index: number) => {
        Row({ space: 8 }) {
          Text(this.snapshot.catalog.summary(child)).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
            .onClick(() => { this.enter(child, index); })
          NativeAdaptivePill({ title: '移除', onTap: () => {
            condition.children = condition.children.filter((item: PolicyRow, i: number) => i !== index);
          } })
        }.width('100%').padding(10)
      }, (child: PolicyRow, index: number) => String(index) + StorageJSON.stringify(child))
      if (condition.kind !== 'not' || !condition.children.length) {
        NativeAdaptivePill({ title: '添加条件', onTap: () => { this.enter({}, condition.children.length); } })
      }
    }
  }

  /** 分类规则只选择一种媒体，标签规则允许多个类型共用条件。 */
  @Builder
  ruleForm() {
    Row({ space: 8 }) {
      NativeAdaptivePill({ title: '分类', selected: this.kind === 'category', onTap: () => {
        this.kind = 'category';
        if (this.media.length !== 1) { this.media = [this.mediaType]; }
      } })
      NativeAdaptivePill({ title: '标签', selected: this.kind === 'label', onTap: () => { this.kind = 'label'; } })
    }
    Row({ space: 8 }) {
      ForEach(this.types, (name: string) => {
        NativeAdaptivePill({ title: name, selected: this.media.includes(name), onTap: () => {
          if (this.kind === 'label') { this.media = toggleChoice(this.media, name); }
          else if (this.media[0] !== name) { this.media = [name]; this.target = ''; }
        } })
      }, (name: string) => name)
    }
    if (this.kind === 'category') {
      Text('目标分类').width('100%').fontColor(mpSecondaryText(this.isDark))
      if (!this.targets().length) { Text('请先添加并启用分类').fontColor(mpSecondaryText(this.isDark)) }
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        ForEach(this.targets(), (item: PolicyRow) => {
          NativeAdaptivePill({ title: policyStrings(item['path']).join('/'), selected: item['id'] === this.target,
            onTap: () => { this.target = String(item['id']); } })
        }, (item: PolicyRow) => String(item['id']))
      }.width('100%')
    }
    Text('来源 · 不选时匹配全部').fontColor(mpSecondaryText(this.isDark)).width('100%')
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      ForEach(this.snapshot.sources, (item: PolicyRow) => {
        HarmonyEntityLogoPill({ kind: 'media_source', value: String(item['media_source']), title: String(item['name'] ?? item['media_source']),
          selected: this.sources.includes(String(item['media_source'])), onTap: () => { this.sources = toggleChoice(this.sources, String(item['media_source'])); } })
      }, (item: PolicyRow) => String(item['media_source']))
    }.width('100%')
    HarmonyFormValueRow({ label: '匹配条件', value: this.snapshot.catalog.summary(this.node), onTap: () => { this.enter(this.node, -1); } })
  }

  /** 按当前编辑层级提供标题。 */
  private heading(): string {
    if (this.current) { return '匹配条件'; }
    return (this.item['id'] ? '编辑' : '新增') + (this.rule ? '规则' : '分类');
  }

  /** 使用原生标题栏与表单，显示分类引用及删除限制。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({ title: this.heading(), actionText: this.current ? '应用' : '完成',
        onCancel: () => { if (this.current) { this.finishCondition(false); } else { this.onCancel(); } },
        onAction: () => { if (this.current) { this.finishCondition(true); } else { this.save(false); } } })
      if (this.error) { Text(this.error).fontColor(mpSecondaryText(this.isDark)).width('100%') }
      Scroll() {
        Column({ space: 12 }) {
          if (this.current) {
            this.conditionForm(this.current)
          } else {
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormInputRow({ label: this.rule ? '规则名称' : '分类名称', value: this.name, onChange: (text: string) => { this.name = text; } })
                if (!this.rule) {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({ label: '相对路径', placeholder: '以 / 分层', value: this.path, onChange: (text: string) => { this.path = text; } })
                }
                HarmonyFormDivider()
                HarmonyFormMultilineRow({ label: this.rule ? '输出标签' : '标签', placeholder: '每行一个', value: this.tags,
                  onChange: (text: string) => { this.tags = text; } })
                HarmonyFormDivider()
                HarmonyFormToggleRow({ label: '启用', checked: this.entryEnabled, onChange: (value: boolean) => { this.entryEnabled = value; } })
                  .enabled(!this.refs.length || !this.entryEnabled)
              }.width('100%')
            }
            if (this.rule) { this.ruleForm() }
            ForEach(this.refs, (title: string) => { Text(title).width('100%').fontColor(mpSecondaryText(this.isDark)) })
            if (this.item['id']) {
              NativeAdaptivePill({ title: this.rule ? '删除规则' : '删除分类', onTap: () => { this.confirmDelete(); } }).enabled(!this.refs.length)
            }
          }
        }.width('100%').padding({ bottom: 24 })
      }.align(Alignment.Top).layoutWeight(1).width('100%')
    }.width('100%').height('100%')
  }
}
