import { MoviePilotRepository } from '@moviepilot/core_rust_bridge';
import { CinematicPanel, HarmonyAppearanceStore, HarmonyFormInputRow, HarmonyFormMultilineRow, HarmonyFormSectionHeader,
  HarmonyFormToggleRow, HarmonySheetHeader, NativeAdaptivePill, mpPrimaryText, mpSecondaryText } from '@moviepilot/design_system';
import { NoticeService, NoticeConflict } from './NoticeService';
import { NOTICE_FIELDS, NOTICE_SCENES, NoticeContext, NoticeFields, NoticeOptions, NoticePreview, NoticeRecord,
  noticeFields, noticeInput, noticeLength, sameFields, validNotice } from './NoticeTemplates';

/** 复用渠道弹层，在场景列表与单个编辑会话之间切换。 */
@Component
export struct NoticeTemplatesSheet {
  @Prop owner: number = -1;
  @Prop music: boolean = false;
  @Link busy: boolean;
  @Link changed: boolean;
  onBack: () => void = () => {};
  @State private scene: string = '';

  /** 离开场景前由子页面确认草稿。 */
  build() {
    if (this.scene.length > 0) {
      NoticeEditor({ owner: this.owner, scene: this.scene, music: this.music, busy: $busy, changed: $changed,
        onBack: () => { this.changed = false; this.scene = ''; } })
    } else {
      Column({ space: 12 }) {
        HarmonySheetHeader({ title: '通知模板', cancelText: '返回', onCancel: this.onBack })
        Scroll() {
          Column({ space: 12 }) {
            ForEach(Object.keys(NOTICE_SCENES), (key: string) => {
              CinematicPanel({ panelPadding: 14 }) {
                Text(NOTICE_SCENES[key]).width('100%').onClick(() => { this.scene = key; })
              }
            }, (key: string) => key)
          }.width('100%')
        }.layoutWeight(1).align(Alignment.Top)
      }.padding(20).width('100%').height('100%')
    }
  }
}

/** 单场景原生表单，配置、临时记录和预览互相独立。 */
@Component
struct NoticeEditor {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @Prop owner: number = -1;
  @Prop scene: string = '';
  @Prop music: boolean = false;
  @Link busy: boolean;
  @Link changed: boolean;
  onBack: () => void = () => {};
  @State private base: NoticeContext | null = null;
  @State private remote: NoticeContext | null = null;
  @State private stale: boolean = false;
  @State private fields: NoticeFields = {};
  @State private cached: NoticeFields = {};
  @State private record: NoticeRecord | null = null;
  @State private query: string = '';
  @State private media: string = '';
  @State private page: NoticeOptions | null = null;
  @State private overrides: string = '';
  @State private rich: boolean = false;
  @State private preview: NoticePreview | null = null;
  @State private approved: string = '';
  @State private feedback: string = '';
  @State private expanded: string = '';
  private service: NoticeService | null = null;

  /** 打开时读取场景，配置失败不允许编辑。 */
  aboutToAppear(): void {
    this.service = new NoticeService(MoviePilotRepository.shared(), this.owner);
    this.perform('load');
  }

  /** 弹层销毁后使迟到的请求无效。 */
  aboutToDisappear(): void {
    this.service?.close();
    this.service = null;
  }

  /** 试发、替换和丢弃草稿均要求原生确认。 */
  private ask(message: string, accept: () => void): void {
    this.getUIContext().showAlertDialog({ title: NOTICE_SCENES[this.scene], message: message,
      primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '确认', action: () => {
        if (this.service && !this.busy) { accept(); }
      } } });
  }

  /** 变化立即取消试发许可，保存冲突独立保留。 */
  private invalidate(): void {
    this.service?.invalidate();
    this.approved = '';
    this.preview = null;
    this.expanded = '';
    if (!this.stale) { this.feedback = ''; }
    this.changed = !!this.base && !sameFields(this.base.current, this.fields);
  }

  /** 采用新基线时只按明确选择保留本地草稿。 */
  private adopt(context: NoticeContext, keep: boolean): void {
    this.base = context;
    this.stale = false;
    this.remote = null;
    if (!keep) {
      this.fields = noticeFields(context.current);
      this.cached = noticeFields(context.current);
    }
    this.invalidate();
  }

  /** 关闭开关只移除当前字段，重新打开可恢复刚才的输入。 */
  private edit(key: string, value: string | null): void {
    const fields = noticeFields(this.fields, key);
    if (value !== null) {
      fields[key] = value;
      this.cached[key] = value;
    }
    this.fields = fields;
    this.invalidate();
  }

  /** 临时变量无效时仍允许保存合法模板。 */
  private input(): string {
    try { return noticeInput(this.scene, this.fields, this.record, this.rich, this.overrides); }
    catch { return ''; }
  }

  /** 同时只请求一个操作，保存出错后必须先核对远端。 */
  private async perform(action: string, page: number = 1): Promise<void> {
    const service = this.service;
    if (!service || this.busy) { return; }
    this.busy = true;
    this.feedback = '';
    try {
      if (action === 'load' || action === 'reload') {
        this.invalidate();
        const context = await service.load(this.scene);
        if (service !== this.service) { return; }
        if (action === 'reload') { this.remote = context; }
        else { this.adopt(context, false); this.record = context.record; }
      } else if (action === 'save' && this.base && !this.stale && this.changed) {
        this.invalidate();
        const saved = await service.save(this.base, this.fields);
        if (service !== this.service) { return; }
        this.adopt(saved, true);
        this.feedback = '通知模板已保存';
      } else if (action === 'search') {
        const options = await service.options(this.scene, this.query, this.media, page);
        if (service === this.service) { this.page = options; }
      } else if (action === 'preview') {
        this.invalidate();
        const body = this.input();
        const result = await service.preview(body);
        if (service !== this.service || body !== this.input()) { return; }
        this.preview = result;
        if (result.valid) { this.approved = body; }
      } else if (action === 'send' && this.approved.length > 0 && this.approved === this.input()) {
        const body = this.approved;
        this.approved = '';
        const receipt = await service.send(body);
        if (service !== this.service) { return; }
        this.preview = receipt.preview;
        this.feedback = receipt.accepted ? '试发已受理' : '试发未受理';
      }
    } catch (error) {
      if (service !== this.service) { return; }
      if (action === 'save') {
        this.stale = true;
        this.feedback = error instanceof NoticeConflict ? '远端模板已更改，草稿已保留' : '保存未确认，请核对远端模板';
      } else if (action === 'send') { this.feedback = '试发结果未知，请先核对渠道'; }
      else { this.feedback = action === 'preview' ? '预览失败，请检查模板和变量' : '读取失败，请重试'; }
    } finally { if (service === this.service) { this.busy = false; } }
  }

  /** 默认源码与预览详情按需展开，保留原文。 */
  @Builder
  private source(label: string, value: string) {
    NativeAdaptivePill({ title: label, selected: this.expanded === label,
      onTap: () => { this.expanded = this.expanded === label ? '' : label; } })
    if (this.expanded === label) {
      Text(value).fontSize(14).fontColor(mpPrimaryText(this.isDark)).copyOption(CopyOptions.InApp).width('100%')
    }
  }

  /** 远端草稿比较和替换只能由管理员明确选择。 */
  @Builder
  private conflict() {
    HarmonyFormSectionHeader({ title: '核对远端修改' })
    if (!this.remote) {
      Button('读取最新版本').onClick(() => { this.perform('reload'); })
    } else {
      ForEach(Object.keys(NOTICE_FIELDS), (key: string) => {
        this.source('远端' + NOTICE_FIELDS[key], this.remote?.current[key] === undefined ? '继承默认' : this.remote?.current[key] || '已清空')
      }, (key: string) => key)
      Button('保留本地草稿').onClick(() => { this.ask('下次保存会覆盖这个场景的远端修改，继续？', () => {
        if (this.remote) { this.adopt(this.remote, true); }
      }); })
      Button('采用远端模板').onClick(() => { this.ask('用远端模板替换当前草稿？', () => {
        if (this.remote) { this.adopt(this.remote, false); }
      }); })
    }
  }

  /** 独立开关保留显式空字符串，按码位提示长度。 */
  @Builder
  private editor(key: string) {
    CinematicPanel({ panelPadding: 12 }) {
      Column({ space: 8 }) {
        HarmonyFormToggleRow({ label: '自定义' + NOTICE_FIELDS[key], checked: this.fields[key] !== undefined,
          onChange: (checked: boolean) => { this.edit(key, checked ? this.cached[key] ?? this.base?.defaults[key] ?? '' : null); } })
        if (this.fields[key] !== undefined) {
          HarmonyFormMultilineRow({ label: NOTICE_FIELDS[key], value: this.fields[key], minAreaHeight: key === 'title' ? 48 : 100,
            subtitle: noticeLength(this.fields[key] ?? '') > 32768 ? '最多 32768 个字符' : this.fields[key] ? '' : '保存后清空此项',
            onChange: (value: string) => { this.edit(key, value); } })
        }
        if (this.base?.defaults[key] !== undefined) { this.source('系统默认' + NOTICE_FIELDS[key], this.base?.defaults[key] ?? '') }
      }.width('100%')
    }
  }

  /** 记录选择与分页，修改检索条件不影响已选记录。 */
  @Builder
  private records() {
    HarmonyFormSectionHeader({ title: this.base?.source ?? '' })
    CinematicPanel({ panelPadding: 12 }) {
      Column({ space: 8 }) {
        Text(this.record?.label ?? '未选择记录').fontColor(mpPrimaryText(this.isDark))
        if (this.record) {
          NativeAdaptivePill({ title: '清除选择', onTap: () => { this.record = null; this.invalidate(); } })
        }
        HarmonyFormInputRow({ label: '查询', value: this.query, placeholder: '标题或种子名',
          onChange: (value: string) => { this.query = value; this.page = null; } })
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
          ForEach(this.music ? ['', '电影', '电视剧', '音乐'] : ['', '电影', '电视剧'], (type: string) => {
            NativeAdaptivePill({ title: type || '全部', selected: this.media === type,
              onTap: () => { this.media = type; this.page = null; } })
          }, (type: string) => 'media' + type)
        }
        Button('查询').enabled(noticeLength(this.query) <= 100).onClick(() => { this.perform('search'); })
        if (this.page) {
          if (this.page.items.length === 0) { Text('没有匹配的记录').fontColor(mpSecondaryText(this.isDark)) }
          ForEach(this.page.items, (item: NoticeRecord) => {
            Text(item.label).fontColor(mpPrimaryText(this.isDark)).width('100%').padding(8)
              .onClick(() => { this.record = item; this.page = null; this.invalidate(); })
          }, (item: NoticeRecord) => item.id + ':' + item.label)
          Row({ space: 10 }) {
            if (this.page.page > 1) { Button('上一页').onClick(() => { this.perform('search', (this.page?.page ?? 1) - 1); }) }
            if (this.page.hasNext) { Button('下一页').onClick(() => { this.perform('search', (this.page?.page ?? 1) + 1); }) }
          }
        }
        HarmonyFormMultilineRow({ label: '临时变量（JSON）', value: this.overrides,
          onChange: (value: string) => { this.overrides = value; this.invalidate(); } })
      }.width('100%')
    }
  }

  /** 展示服务端实际格式、错误和分段，只有明确确认后才试发。 */
  @Builder
  private rendering() {
    HarmonyFormSectionHeader({ title: 'Telegram 预览' })
    HarmonyFormToggleRow({ label: '富文本', checked: this.rich, onChange: (value: boolean) => { this.rich = value; this.invalidate(); } })
    if (!this.input().length) {
      Text(!this.record && !this.overrides.trim() ? '选择记录或填写临时变量即可预览' : '请检查变量格式及字段长度')
        .fontColor(mpSecondaryText(this.isDark)).fontSize(13)
    }
    Button('预览').enabled(this.input().length > 0).onClick(() => { this.perform('preview'); })
    if (this.preview) {
      if (!this.preview.valid && !this.preview.errors.length) { Text('没有可发送的内容') }
      if (this.preview.errors.length) { Text(this.preview.errors.join('\n')).fontColor('#E84855') }
      if (this.preview.lines.length) { Text(this.preview.lines.join('\n')).fontColor(mpPrimaryText(this.isDark)).width('100%') }
      if (this.preview.html.length) { this.source('HTML 源码', this.preview.html) }
      if (this.preview.image.length) { this.source('图片地址', this.preview.image) }
      if (this.preview.chunks.length) { this.source('消息分段', this.preview.chunks) }
      if (this.preview.variables.length) { this.source('变量值', this.preview.variables) }
    }
    Button('试发').enabled(this.approved.length > 0 && this.approved === this.input()).onClick(() => {
      this.ask('向所有符合规则的已配置渠道试发当前草稿？', () => { this.perform('send'); });
    })
  }

  /** 固定保存和反馈，所有输入随软键盘滚动。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({ title: NOTICE_SCENES[this.scene], actionText: '保存', cancelText: '返回',
        actionEnabled: !this.busy && !this.stale && this.changed && validNotice(this.fields),
        onAction: () => { this.perform('save'); }, onCancel: () => {
          if (this.busy) { return; }
          if (this.changed) { this.ask('放弃当前修改？', this.onBack); } else { this.onBack(); }
        } })
      if (this.busy) { LoadingProgress().width(24).height(24) }
      if (this.feedback) { Text(this.feedback).fontColor(mpSecondaryText(this.isDark)).fontSize(13) }
      Scroll() {
        Column({ space: 12 }) {
          if (this.base) {
            if (this.stale) { this.conflict() }
            this.editor('title')
            this.editor('text')
            this.editor('rich_message')
            NativeAdaptivePill({ title: '恢复默认', onTap: () => {
              this.ask('恢复这个场景的默认模板？保存后生效。', () => { this.fields = {}; this.invalidate(); });
            } })
            this.source('可用变量', this.base.variables.join('\n'))
            this.records()
            this.rendering()
          } else if (!this.busy) { Button('重试').onClick(() => { this.perform('load'); }) }
        }.width('100%').enabled(!this.busy).padding({ bottom: 24 })
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.padding(20).width('100%').height('100%')
  }
}
