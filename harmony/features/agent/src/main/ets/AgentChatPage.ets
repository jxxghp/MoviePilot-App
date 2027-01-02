import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { AgentReplyAudio, AgentReplySource, agentExportName, decodeAgentReplyImage, spokenAgentReply } from './AgentReplyMedia';
import { picker, fileIo } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  MoviePilotRepository,
  AGENT_ATTACHMENT_MAX_BYTES,
  MpAgentCommand,
  MpAgentSessionSummary,
  MpAgentAttachment,
  MpRemoteImage,
  AgentConversationController,
  AgentConversationMessage,
  AgentConversationSegment,
  AgentConversationTool,
  AgentConversationAttachment,
  AgentConversationChoice,
  AgentConversationChoiceButton,
  AgentConversationProtectedDelivery,
  formatByteSize
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  NativeBackHeader,
  HarmonySheetHeader,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  harmonyText,
  HarmonySurfaceModifier,
  HarmonyThemeColors,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyCardGridSkeleton,
  HarmonyAgentChatSkeleton,
  mpOnAccentText,
  mpPrimaryText,
  mpSecondaryText,
  HarmonyDynamicLight
} from '@moviepilot/design_system';

/** 普通正文的只读 Markdown 展示片段，不用于保护通道。 */
interface MdBlock {
  kind: string; // 'h1' | 'h2' | 'h3' | 'code' | 'quote' | 'bullet' | 'table' | 'para'
  text: string;
  lang?: string;
  rows?: string[][];
}

/** 将普通正文转换为原生展示块，原始规范消息仍由 Controller 唯一保存。 */
function parseMarkdownBlocks(raw: string): MdBlock[] {
  const lines = raw.replace(/\r\n/g, '\n').split('\n');
  const out: MdBlock[] = [];
  let i = 0;
  while (i < lines.length) {
    const line = lines[i];
    const trimmed = line.trim();
    if (trimmed.length === 0) {
      i++;
      continue;
    }
    if (trimmed.startsWith('```')) {
      const lang = trimmed.substring(3).trim();
      const buf: string[] = [];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        buf.push(lines[i]);
        i++;
      }
      if (i < lines.length) { i++; }
      out.push({ kind: 'code', lang: lang || 'code', text: buf.join('\n') });
      continue;
    }
    if (trimmed.startsWith('### ')) {
      out.push({ kind: 'h3', text: trimmed.substring(4).replace(/\*\*/g, '') });
      i++;
      continue;
    }
    if (trimmed.startsWith('## ')) {
      out.push({ kind: 'h2', text: trimmed.substring(3).replace(/\*\*/g, '') });
      i++;
      continue;
    }
    if (trimmed.startsWith('# ')) {
      out.push({ kind: 'h1', text: trimmed.substring(2).replace(/\*\*/g, '') });
      i++;
      continue;
    }
    if (trimmed.startsWith('>')) {
      out.push({ kind: 'quote', text: trimmed.replace(/^>\s*/, '').replace(/\*\*/g, '') });
      i++;
      continue;
    }
    if (trimmed.startsWith('|') && trimmed.endsWith('|') && i + 1 < lines.length && lines[i + 1].trim().includes('---')) {
      const rows: string[][] = [];
      while (i < lines.length && lines[i].trim().startsWith('|')) {
        const cur = lines[i].trim();
        if (!cur.replace(/[|\-\s:]/g, '').length) { i++; continue; }
        const cells = cur.split('|').slice(1, -1).map((c: string) => c.trim().replace(/\*\*/g, ''));
        if (cells.length > 0) { rows.push(cells); }
        i++;
      }
      if (rows.length > 0) { out.push({ kind: 'table', text: '', rows: rows }); }
      continue;
    }
    if (trimmed.startsWith('- ') || trimmed.startsWith('* ') || /^\d+\.\s+/.test(trimmed)) {
      const clean = trimmed.replace(/^([-*]|\d+\.)\s+/, '').replace(/\*\*/g, '');
      out.push({ kind: 'bullet', text: clean });
      i++;
      continue;
    }
    const pLines: string[] = [trimmed];
    i++;
    while (i < lines.length) {
      const nxt = lines[i].trim();
      if (nxt.length === 0 || nxt.startsWith('#') || nxt.startsWith('```') || nxt.startsWith('>') ||
        nxt.startsWith('- ') || nxt.startsWith('* ') || nxt.startsWith('|') || /^\d+\.\s+/.test(nxt)) {
        break;
      }
      pLines.push(nxt);
      i++;
    }
    out.push({ kind: 'para', text: pLines.join('\n').replace(/\*\*/g, '').replace(/`/g, '') });
  }
  return out;
}

/** 普通展示子树按完整值生成键，避免 ForEach 同键闭包保留等长旧正文；不用于消息行身份。 */
function agentRenderKey(kind: string, index: number, value: Object, pending: boolean = false): string {
  return `${kind}-${index}-${pending}-${JSON.stringify(value)}`;
}

/** 工具片段同时追踪规范工具状态，稳定外层消息行不因流式内容变化重建。 */
function agentSegmentRenderKey(message: AgentConversationMessage, segment: AgentConversationSegment, index: number): string {
  const key = agentRenderKey('segment', index, segment);
  if (segment.type !== 'tool' || segment.toolIndex === undefined || segment.toolIndex === null) { return key; }
  const tool = message.tools[segment.toolIndex];
  return tool ? `${key}-${agentRenderKey('tool', segment.toolIndex, tool)}` : key;
}

/** 业务 selected_value 与回调编码独立；只有标签对应唯一按钮时才呈现按钮高亮。 */
function isAgentButtonSelected(card: AgentConversationChoice, button: AgentConversationChoiceButton): boolean {
  if (card.status !== 'selected') { return false; }
  if (!card.selected_label || card.selected_label !== button.label) { return false; }
  const identities: Set<string> = new Set<string>();
  for (let i = 0; i < card.buttons.length; i++) {
    if (card.buttons[i].label === card.selected_label) { identities.add(card.buttons[i].callback_data); }
  }
  for (let row = 0; row < card.button_rows.length; row++) {
    for (let i = 0; i < card.button_rows[row].length; i++) {
      const candidate = card.button_rows[row][i];
      if (candidate.label === card.selected_label) { identities.add(candidate.callback_data); }
    }
  }
  return identities.size === 1 && identities.has(button.callback_data);
}

/** 可观察行只保存规范消息的引用与刷新序号，绝不复制正文或工具状态。 */
@Observed
class ObservableAgentMessage {
  uiId: string;
  message: AgentConversationMessage;
  revision: number = 0;

  /** 为规范消息创建稳定行身份。 */
  constructor(message: AgentConversationMessage) {
    this.uiId = message.uiId;
    this.message = message;
  }

  /** 替换或历史恢复后重新绑定同一规范条目，不在视图保留旧正文副本。 */
  bind(message: AgentConversationMessage): void {
    this.message = message;
    this.revision++;
  }
}

/** 文件选择、上传与录音的页面归属，异步完成后必须完整匹配。 */
interface AgentPageTicket {
  controller: AgentConversationController;
  scopeID: string;
  sessionID: string;
  epoch: number;
}

/** 普通消息行按规范片段渲染，仅向父页面发出动作。 */
@Component
struct AgentMessageItemView {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @ObjectLink msg: ObservableAgentMessage;
  @Prop revision: number = 0;
  @Prop activeReplyKey: string = '';
  isChoicePending: (choiceID: string) => boolean = () => false;
  choiceRecovery: (messageUIID: string, choiceID: string) => string = () => '';
  onRecoverChoice: (messageUIID: string, choiceID: string) => void = () => {};
  onChoice: (messageUIID: string, choiceID: string, callbackData: string) => void = () => {};
  onDownloadAttachment: (attachment: AgentConversationAttachment, key: string) => void = () => {};
  onReadReply: () => void = () => {};
  onNotice: (text: string) => void = () => {};

  /** 仅普通 Markdown 代码块提供复制，保护结果不经过此组件。 */
  private copyCodeToClipboard(code: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.onNotice('代码已复制到剪贴板');
    } catch {
      this.onNotice('复制失败');
    }
  }

  /** 缺少名称时提供用户可读标签，规范引用不改写。 */
  private attachmentName(attachment: AgentConversationAttachment): string {
    return attachment.name || (attachment.kind === 'image' ? '图片' : (attachment.kind === 'audio' ? '语音消息' : '附件'));
  }

  /** 为输入和回复提供同一组附件动作，图片附件附带内联缩略图预览。 */
  @Builder
  private attachmentAction(attachment: AgentConversationAttachment, index: number) {
    if (attachment.kind === 'image' && ((attachment.url && attachment.url.length > 0) || (attachment.download_url && attachment.download_url.length > 0))) {
      Column({ space: 6 }) {
        MpRemoteImage({
          src: MoviePilotRepository.shared().resolveImageUrl(attachment.url || attachment.download_url || ''),
          imgWidth: 132,
          imgHeight: 96,
          imgRadius: 12,
          placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
        })
        Text(this.attachmentName(attachment))
          .fontSize(11)
          .fontColor(mpSecondaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 132 })
      }
      .padding(6)
      .borderRadius(14)
      .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
      .onClick(() => this.onDownloadAttachment(attachment, this.msg.uiId + agentRenderKey('attachment', index, attachment)))
    } else {
      NativeAdaptivePill({
        title: (this.activeReplyKey === this.msg.uiId + agentRenderKey('attachment', index, attachment)
          ? (attachment.kind === 'audio' ? '停止播放' : '正在处理…')
          : (attachment.kind === 'audio' ? '播放' : (attachment.kind === 'image' ? '预览' : '保存'))) +
          ' ' + this.attachmentName(attachment) + (attachment.size ? ' · ' + formatByteSize(attachment.size) : ''),
        onTap: () => this.onDownloadAttachment(attachment, this.msg.uiId + agentRenderKey('attachment', index, attachment))
      })
    }
  }

  /** 绑定表达式显式读取 revision 以追踪原位变化；返回值仍是同一规范消息引用。 */
  private currentMessage(_revision: number): AgentConversationMessage { return this.msg.message; }

  /** 渲染普通文本片段，保持工具前后的正文次序。 */
  @Builder
  markdownContentBuilder(rawText: string) {
    Column({ space: 6 }) {
      ForEach(parseMarkdownBlocks(rawText), (blk: MdBlock, idx: number) => {
        if (blk.kind === 'h1' || blk.kind === 'h2' || blk.kind === 'h3') {
          Text(blk.text)
            .fontSize(blk.kind === 'h1' ? 18 : (blk.kind === 'h2' ? 16 : 14.5))
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .width('100%')
            .margin({ top: 4 })
            .copyOption(CopyOptions.LocalDevice)
        } else if (blk.kind === 'code') {
          Column({ space: 6 }) {
            Row() {
              Text(blk.lang || 'code').fontSize(11).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.doc')).fontSize(12).fontColor([this.accentHex])
                Text('复制').fontSize(12).fontColor(this.accentHex).fontWeight(FontWeight.Medium)
              }.onClick(() => this.copyCodeToClipboard(blk.text))
            }.width('100%')
            Scroll() {
              Text(blk.text)
                .fontSize(12)
                .fontColor(mpPrimaryText(this.isDark))
                .lineHeight(18)
                .copyOption(CopyOptions.LocalDevice)
            }.scrollable(ScrollDirection.Horizontal).align(Alignment.Start).scrollBar(BarState.Off).width('100%')
          }
          .width('100%')
          .padding(10)
          .borderRadius(12)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
        } else if (blk.kind === 'quote') {
          Row({ space: 8 }) {
            Column().width(3).height(20).borderRadius(1.5).backgroundColor(this.accentHex)
            Text(blk.text).fontSize(13).fontColor(mpSecondaryText(this.isDark)).lineHeight(20).layoutWeight(1)
              .copyOption(CopyOptions.LocalDevice)
          }.width('100%').padding({ top: 2, bottom: 2 })
        } else if (blk.kind === 'bullet') {
          Row({ space: 6 }) {
            Text('•').fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.accentHex)
            Text(blk.text).fontSize(14).fontColor(mpPrimaryText(this.isDark)).lineHeight(21).layoutWeight(1)
              .copyOption(CopyOptions.LocalDevice)
          }.width('100%').alignItems(VerticalAlign.Top)
        } else if (blk.kind === 'table' && blk.rows) {
          Column({ space: 4 }) {
            ForEach(blk.rows, (row: string[], rIdx: number) => {
              Row({ space: 6 }) {
                ForEach(row, (cell: string, cIdx: number) => {
                  Text(cell)
                    .fontSize(12)
                    .fontWeight(rIdx === 0 ? FontWeight.Bold : FontWeight.Regular)
                    .fontColor(mpPrimaryText(this.isDark))
                    .layoutWeight(1)
                    .maxLines(2)
                    .copyOption(CopyOptions.LocalDevice)
                }, (cell: string, cIdx: number) => agentRenderKey(`cell-${rIdx}`, cIdx, cell))
              }
              .width('100%')
              .padding({ top: 5, bottom: 5, left: 8, right: 8 })
              .backgroundColor(rIdx === 0 ? HarmonyThemeColors.chipFill(this.isDark) : Color.Transparent)
              .borderRadius(6)
            }, (row: string[], rIdx: number) => agentRenderKey('table-row', rIdx, row))
          }
          .width('100%')
          .padding(4)
          .borderRadius(10)
          .border({ width: 0.6, color: HarmonyThemeColors.borderSubtle(this.isDark), radius: 10 })
        } else {
          Text(blk.text)
            .fontSize(14)
            .fontColor(mpPrimaryText(this.isDark))
            .lineHeight(22)
            .width('100%')
            .copyOption(CopyOptions.LocalDevice)
        }
      }, (blk: MdBlock, idx: number) => agentRenderKey('markdown', idx, blk))
    }.width('100%')
  }

  /** 在工具所在片段位置展示真实状态，取消不冒充成功。 */
  @Builder
  toolBuilder(tool: AgentConversationTool) {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(tool.status === 'error' ? '✕' : (tool.status === 'cancelled' ? '−' : (tool.status === 'running' ? '◌' : '✓')))
          .fontSize(12).fontWeight(FontWeight.Bold)
          .fontColor(tool.status === 'error' ? '#E84855' : (tool.status === 'running' ? this.accentHex : mpSecondaryText(this.isDark)))
        Text(tool.tool_name || '工具调用').fontSize(12).fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
        Text(tool.status === 'running' ? '执行中' : (tool.status === 'cancelled' ? '已取消' : (tool.status === 'error' ? '失败' : '完成')))
          .fontSize(11).fontColor(mpSecondaryText(this.isDark))
      }.width('100%')
      if (tool.message.length > 0) {
        Text(tool.message).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
      }
    }
    .width('100%').padding(10).borderRadius(12)
    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
    .id(`native-agent-tool-${this.msg.uiId}-${tool.id}-${tool.status}`)
  }

  /** 历史中的旧卡片可能仍显示待选，恢复期间只允许核对原操作。 */
  private canChoose(card: AgentConversationChoice): boolean {
    return card.status !== 'selected' && !this.isChoicePending(card.id) && !this.choiceRecovery(this.msg.uiId, card.id);
  }

  /** 展示按钮及描述；只有待选且未提交的按钮可产生选择命令。 */
  @Builder
  choiceButtonBuilder(card: AgentConversationChoice, button: AgentConversationChoiceButton) {
    Column({ space: 3 }) {
      NativeAdaptivePill({
        title: button.label,
        selected: isAgentButtonSelected(card, button),
        onTap: () => {
          if (this.canChoose(card)) {
            this.onChoice(this.msg.uiId, card.id, button.callback_data);
          }
        }
      })
      if (button.description) {
        Text(button.description).fontSize(11).fontColor(mpSecondaryText(this.isDark))
      }
    }
    .enabled(this.canChoose(card))
    .id(`native-agent-choice-${card.id}-${button.callback_data}`)
  }

  /** 保留按钮行布局和完整选择反馈；平铺按钮只在没有按钮行时使用。 */
  @Builder
  choiceBuilder(card: AgentConversationChoice) {
    Column({ space: 8 }) {
      if (card.title) {
        Text(card.title).fontSize(13).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
      }
      if (card.prompt.length > 0) {
        Text(card.prompt).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
      }
      if (card.button_rows.length > 0) {
        ForEach(card.button_rows, (buttons: AgentConversationChoiceButton[], row: number) => {
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
            ForEach(buttons, (button: AgentConversationChoiceButton) => {
              this.choiceButtonBuilder(card, button)
            }, (button: AgentConversationChoiceButton) => button.callback_data)
          }.width('100%')
        }, (_buttons: AgentConversationChoiceButton[], row: number) => `${card.id}-row-${row}`)
      } else {
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
          ForEach(card.buttons, (button: AgentConversationChoiceButton) => {
            this.choiceButtonBuilder(card, button)
          }, (button: AgentConversationChoiceButton) => button.callback_data)
        }.width('100%')
      }
      if (this.isChoicePending(card.id)) {
        Text('正在提交选择…').fontSize(11).fontColor(mpSecondaryText(this.isDark))
      } else if (this.choiceRecovery(this.msg.uiId, card.id)) {
        NativeAdaptivePill({
          title: this.choiceRecovery(this.msg.uiId, card.id) === 'readOnly' ? '查看最新记录' : '核对并继续',
          onTap: () => { this.onRecoverChoice(this.msg.uiId, card.id); }
        }).id('native-agent-recover-choice-' + card.id)
      }
      if (card.status === 'selected') {
        Text(`已选择：${card.selected_label ?? card.selected_value ?? ''}`).fontSize(12).fontColor(this.accentHex).width('100%')
        if (card.selected_value && card.selected_value !== card.selected_label) {
          Text(card.selected_value).fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')
        }
        if (card.selected_description) {
          Text(card.selected_description).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
        }
      }
    }
    .width('100%').padding(10).borderRadius(12).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
  }

  /** 规范消息片段保持显式空集合语义，不再将全部工具挪到正文之前。 */
  build() {
    if (this.currentMessage(this.revision).role === 'user') {
      Column({ space: 6 }) {
        if (this.currentMessage(this.revision).attachments.length > 0) {
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
            ForEach(this.currentMessage(this.revision).attachments, (attachment: AgentConversationAttachment, index: number) => {
              this.attachmentAction(attachment, index)
            }, (attachment: AgentConversationAttachment, index: number) => agentRenderKey('attachment', index, attachment))
          }.width('100%')
        }
        Row() {
          Blank()
          Text(this.currentMessage(this.revision).content).fontSize(15).fontColor(mpOnAccentText(this.accentHex))
            .padding({ left: 15, right: 15, top: 10, bottom: 10 })
            .borderRadius(20).backgroundColor(this.accentHex).constraintSize({ maxWidth: '84%' })
            .copyOption(CopyOptions.LocalDevice)
        }.width('100%')
      }.width('100%')
    } else {
      CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
        Column({ space: 10 }) {
          if (this.currentMessage(this.revision).thinking === true) {
            Text('正在思考…').fontSize(12).fontColor(mpSecondaryText(this.isDark))
              .id(`native-agent-thinking-${this.msg.uiId}`)
          }
          ForEach(this.currentMessage(this.revision).segments, (segment: AgentConversationSegment, index: number) => {
            if (segment.type === 'text') {
              this.markdownContentBuilder(segment.content ?? '')
            } else if (segment.type === 'tool' && segment.toolIndex !== undefined && segment.toolIndex !== null &&
              segment.toolIndex >= 0 && segment.toolIndex < this.currentMessage(this.revision).tools.length) {
              this.toolBuilder(this.currentMessage(this.revision).tools[segment.toolIndex])
            }
          }, (segment: AgentConversationSegment, index: number) => agentSegmentRenderKey(this.currentMessage(this.revision), segment, index))
          if (this.currentMessage(this.revision).status === 'streaming' && this.currentMessage(this.revision).segments.length === 0 &&
            this.currentMessage(this.revision).attachments.length === 0 && this.currentMessage(this.revision).choices.length === 0) {
            HarmonySkeletonHost({ loadingLabel: '智能助手正在生成回复' }) {
              Column({ space: 8 }) {
                HarmonySkeletonBlock({ blockWidth: '76%', blockHeight: 13, cornerRadius: 5, shimmerSweep: true })
                HarmonySkeletonBlock({ blockWidth: '52%', blockHeight: 13, cornerRadius: 5, tone: 'subtle' })
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
          }
          if (this.currentMessage(this.revision).status === 'error' || this.currentMessage(this.revision).status === 'cancelled') {
            Text(this.currentMessage(this.revision).status === 'cancelled' ? '已停止' : '本轮未完成')
              .fontSize(11).fontColor(mpSecondaryText(this.isDark))
          }
          if (this.currentMessage(this.revision).attachments.length > 0) {
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
              ForEach(this.currentMessage(this.revision).attachments, (attachment: AgentConversationAttachment, index: number) => {
                this.attachmentAction(attachment, index)
              }, (attachment: AgentConversationAttachment, index: number) => agentRenderKey('attachment', index, attachment))
            }.width('100%')
          }
          if (spokenAgentReply(this.currentMessage(this.revision)).length > 0) {
            NativeAdaptivePill({
              title: this.activeReplyKey === this.msg.uiId + '-speech' ? '停止朗读' : '朗读',
              onTap: () => this.onReadReply()
            })
          }
          ForEach(this.currentMessage(this.revision).choices, (card: AgentConversationChoice) => {
            this.choiceBuilder(card)
          }, (card: AgentConversationChoice, index: number) => agentRenderKey('choice', index, card, this.isChoicePending(card.id)) +
            '-' + this.choiceRecovery(this.msg.uiId, card.id))
        }
      }
    }
  }
}

/** 鸿蒙智能助手页只订阅会话 Controller；系统文件选择、录音和原生渲染留在页面。 */
@Component
export struct HarmonyAgentChatPage {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP) safeBottomVp: number = 16;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageProp('mp_agent_pet_name') activePetName: string = '';
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;
  @StorageProp(MoviePilotRepository.KEY_DASHBOARD_FOREGROUND) @Watch('replyForegroundChanged') appForeground: boolean = false;
  @State private activeSessionId: string = `harmony-${Date.now()}`;
  @State private activeSessionTitle: string = '新对话';
  @State private sessions: MpAgentSessionSummary[] = [];
  @State private commands: MpAgentCommand[] = [];
  @State private messages: ObservableAgentMessage[] = [];
  @State private controllerRevision: number = 0;
  @State private protectedDeliveries: AgentConversationProtectedDelivery[] = [];
  @State private controllerNotice: string = '';
  @State private processingNotice: string = '';
  @State private historyRetryAvailable: boolean = false;
  @State private pendingSessionIDs: string[] = [];
  @State private pendingAttachments: MpAgentAttachment[] = [];
  @State private prompt: string = '';
  @State private readOnly: boolean = false;
  @State private canContinueChannel: boolean = false;
  @State private loadingMessages: boolean = true;
  @State private loadingSessions: boolean = true;
  @State private hasOlderSessions: boolean = false;
  @State private failedSessionPage: number = 0;
  private nextSessionPage: number = 2;
  private static readonly SESSION_PAGE_SIZE: number = 30;
  @State private loadingCommands: boolean = true;
  @State private sessionsError: string = '';
  @State private commandsError: string = '';
  @State private sending: boolean = false;
  @State private uploading: boolean = false;
  @State private recording: boolean = false;
  @State private recordSeconds: number = 0;
  @State private notice: string = '';
  @State private showHistorySheet: boolean = false;
  @State private showAttachSheet: boolean = false;
  @State private showReplyImage: boolean = false;
  @State private replyImage: image.PixelMap | undefined = undefined;
  @State private replyImageName: string = '';
  @State private activeReplyKey: string = '';
  private readonly replyAudio: AgentReplyAudio = new AgentReplyAudio();
  private replyOwner: AgentReplySource | undefined = undefined;
  private replyGeneration: number = 0;
  private exportingReply: boolean = false;
  private deletePending: boolean = false;
  private controller: AgentConversationController | undefined = undefined;
  private pageEpoch: number = 0;
  private pageVisible: boolean = false;
  private listRequestSequence: number = 0;
  private commandRequestSequence: number = 0;
  private uploadRequestSequence: number = 0;
  private recorderGeneration: number = 0;
  private recordTicket: AgentPageTicket | undefined = undefined;
  private avRecorder: media.AVRecorder | null = null;
  private recordFilePath: string = '';
  private recordFileFd: number = -1;
  private recordTimer: number = -1;
  private msgScroller: Scroller = new Scroller();
  private userScrolledUp: boolean = false;
  @Prop isSuperuser: boolean = true;
  @Prop canOpenPetPicker: boolean = false;
  onBack: () => void = () => {};
  onOpenPetPicker: () => void = () => {};

  /** 按服务端资源搜索策略提供可用快捷指令。 */
  private currentQuickSkills(): string[] {
    if (this.resourceSearchEnable) {
      return [
        '查看最近入库了哪些电影和剧集',
        '检查站点连通性与今日整理记录',
        '看看我当前有哪些正在下载的任务'
      ];
    }
    return [
      '查看最近入库了哪些电影和剧集',
      '查看今日整理记录与媒体库状态',
      '看看我当前有哪些正在追更的订阅'
    ];
  }

  /** 挂载当前认证作用域的常驻 Controller，普通后台消息从同一规范状态恢复。 */
  aboutToAppear(): void {
    this.pageVisible = true;
    this.pageEpoch++;
    const controller = MoviePilotRepository.shared().getAgentConversationController();
    if (this.controller && this.controller !== controller) {
      this.resetPageOperations();
      this.sessions = [];
      this.hasOlderSessions = false;
      this.nextSessionPage = 2;
      this.commands = [];
      this.notice = '';
      this.activeSessionTitle = '新对话';
    }
    this.controller = controller;
    controller.attach(() => this.publishController(controller));
    this.publishController(controller);
    this.bootstrapAgent();
  }

  /** 离页撤销系统操作及秘密展示；普通 SSE 由常驻 Controller 继续消费。 */
  aboutToDisappear(): void {
    this.pageVisible = false;
    this.pageEpoch++;
    this.listRequestSequence++;
    this.commandRequestSequence++;
    this.uploadRequestSequence++;
    this.loadingSessions = false;
    this.loadingCommands = false;
    this.sessionsError = '';
    this.failedSessionPage = 0;
    this.commandsError = '';
    this.uploading = false;
    this.controller?.detach();
    this.protectedDeliveries = [];
    this.cleanupRecorder();
    this.stopReplyAction();
  }

  /** 读取操作发起时的页面、实例账号和会话身份。 */
  private pageTicket(): AgentPageTicket | undefined {
    const controller = this.controller;
    if (!this.pageVisible || !controller || !controller.isCurrentScope()) { return undefined; }
    return { controller: controller, scopeID: controller.scopeID, sessionID: controller.sessionID, epoch: this.pageEpoch };
  }

  /** 异步 UI 结果不能写回离开的页面、切换后的会话或重新认证的实例。 */
  private isTicketCurrent(ticket: AgentPageTicket, checkSession: boolean = true): boolean {
    return this.pageVisible && this.controller === ticket.controller && this.pageEpoch === ticket.epoch &&
      ticket.controller.isCurrentScope() && ticket.controller.scopeID === ticket.scopeID &&
      (!checkSession || ticket.controller.sessionID === ticket.sessionID);
  }

  /** 稳定行仅重新绑定规范对象；所有正文、工具与交互状态仍直接来自 Controller。 */
  private publishController(controller: AgentConversationController): void {
    if (!this.pageVisible || this.controller !== controller) { return; }
    if (!controller.isCurrentScope()) {
      this.messages = [];
      this.protectedDeliveries = [];
      this.sending = false;
      this.loadingMessages = false;
      this.controllerNotice = '';
      this.processingNotice = '';
      this.historyRetryAvailable = false;
      this.pendingSessionIDs = [];
      this.sessions = [];
      this.commands = [];
      this.notice = '';
      this.activeSessionTitle = '新对话';
      this.activeSessionId = '';
      this.canContinueChannel = false;
      this.resetPageOperations();
      return;
    }
    const rows: ObservableAgentMessage[] = [];
    for (let i = 0; i < controller.messages.length; i++) {
      const message = controller.messages[i];
      const existing = this.messages.find((row: ObservableAgentMessage) => row.uiId === message.uiId);
      if (existing) {
        existing.bind(message);
        rows.push(existing);
      } else {
        rows.push(new ObservableAgentMessage(message));
      }
    }
    this.messages = rows;
    this.controllerRevision++;
    this.protectedDeliveries = controller.protectedDeliveries;
    if (this.replyOwner && (this.activeSessionId !== controller.sessionID || !this.replyOwner.matches(controller.messages))) {
      this.stopReplyAction();
    }
    this.activeSessionId = controller.sessionID;
    this.readOnly = controller.readOnly;
    this.canContinueChannel = controller.canContinueChannel;
    this.sending = controller.busy;
    this.loadingMessages = controller.loading;
    this.controllerNotice = controller.notice;
    this.processingNotice = controller.processingNotice;
    this.historyRetryAvailable = controller.historyRetryAvailable;
    this.pendingSessionIDs = controller.pendingSessions;
    const summary = this.sessions.find((item: MpAgentSessionSummary) => item.sessionId === controller.sessionID);
    if (summary) { this.activeSessionTitle = summary.title; }
    if (rows.length > 0 && !this.userScrolledUp) {
      this.scrollMessagesToBottom();
    }
  }

  /** 新消息到达或流式增量到达时自动滚动到底部；用户主动上翻时不打断阅读。 */
  private scrollMessagesToBottom(): void {
    try {
      this.msgScroller.scrollEdge(Edge.Bottom);
    } catch {
      // ignore in non-ArkUI unit test VM
    }
  }

  /** 判定顶部提示是否属于失败/错误消息以区分警告红与成功绿。 */
  private isErrorNotice(text: string): boolean {
    const s = text.trim();
    return s.includes('失败') || s.includes('无法') || s.includes('错误') || s.includes('超过') ||
      s.includes('不能') || s.includes('未选择') || s.includes('不完整') || s.includes('断开') || s.includes('超时');
  }

  /** 匹配输入框 `/` 前缀的斜杠快捷命令列表。 */
  private matchingSlashCommands(): MpAgentCommand[] {
    const trimmed = this.prompt.trimStart();
    if (!trimmed.startsWith('/') || trimmed.includes(' ')) { return []; }
    const q = trimmed.toLowerCase();
    return this.commands.filter((cmd: MpAgentCommand) => cmd.command.toLowerCase().startsWith(q));
  }

  /** 主动取消当前录音并丢弃临时音频文件，不触发上传。 */
  private cancelVoiceRecord(): void {
    if (!this.recording) { return; }
    this.cleanupRecorder();
    this.notice = '已取消录音';
  }

  /** 两类目录并发独立提交；单个接口失败不阻止另一目录或选择用户会话。 */
  private async bootstrapAgent(): Promise<void> {
    await Promise.all([this.refreshSessions(), this.refreshCommands()]);
  }

  /** 刷新或续读同一认证的目录，失败保留旧列表和失败页，显式切换撤销旧请求。 */
  private async refreshSessions(older: boolean = false): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket) { return; }
    if (older && (!this.hasOlderSessions || this.loadingSessions || this.failedSessionPage === 1)) { return; }
    const page = older ? this.nextSessionPage : 1;
    const sequence = ++this.listRequestSequence;
    this.loadingSessions = true;
    this.sessionsError = '';
    this.failedSessionPage = 0;
    try {
      const sessions = await MoviePilotRepository.shared().fetchAgentSessions(page, HarmonyAgentChatPage.SESSION_PAGE_SIZE);
      if (this.isTicketCurrent(ticket, false) && sequence === this.listRequestSequence) {
        const existing: MpAgentSessionSummary[] = older ? this.sessions : [];
        const known = new Set<string>(existing.map((item: MpAgentSessionSummary): string => item.sessionId));
        const combined = existing.slice();
        for (const item of sessions) {
          if (!known.has(item.sessionId)) {
            known.add(item.sessionId);
            combined.push(item);
          }
        }
        this.sessions = combined;
        this.nextSessionPage = page + 1;
        this.hasOlderSessions = sessions.length >= HarmonyAgentChatPage.SESSION_PAGE_SIZE;
      }
    } catch {
      if (this.isTicketCurrent(ticket, false) && sequence === this.listRequestSequence) {
        this.sessionsError = '读取会话目录失败，请重试。';
        this.failedSessionPage = page;
      }
    } finally {
      if (this.isTicketCurrent(ticket, false) && sequence === this.listRequestSequence) { this.loadingSessions = false; }
    }
  }

  /** 命令目录绑定页面与认证而非会话别名，非管理员跳过拉取以避免 403，失败保留旧命令且不清除其他业务提示。 */
  private async refreshCommands(): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket) { return; }
    const repo = MoviePilotRepository.shared();
    let allowCommands = this.isSuperuser;
    try {
      if (repo.currentIsSuperuser() === false) { allowCommands = false; }
    } catch {
      // 兼容单元测试精简仓库桩对象
    }
    if (!allowCommands) {
      this.commands = [];
      this.commandsError = '';
      this.loadingCommands = false;
      return;
    }
    const sequence = ++this.commandRequestSequence;
    this.loadingCommands = true;
    try {
      const commands = await repo.fetchAgentCommands();
      if (this.isTicketCurrent(ticket, false) && sequence === this.commandRequestSequence) {
        this.commands = commands;
        this.commandsError = '';
      }
    } catch {
      if (this.isTicketCurrent(ticket, false) && sequence === this.commandRequestSequence) {
        this.commandsError = '读取快捷命令失败，请重试。';
      }
    } finally {
      if (this.isTicketCurrent(ticket, false) && sequence === this.commandRequestSequence) { this.loadingCommands = false; }
    }
  }

  /** 切换由 Controller 撤销旧网络归属；页面同步撤销待选文件和录音。 */
  private async switchSession(session: MpAgentSessionSummary): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket) { return; }
    this.resetPageOperations();
    const epoch = this.pageEpoch;
    this.activeSessionTitle = session.title;
    this.showHistorySheet = false;
    this.notice = '';
    try {
      await ticket.controller.openSession(session.sessionId);
    } catch {
      if (this.pageVisible && this.controller === ticket.controller && this.pageEpoch === epoch &&
        ticket.controller.isCurrentScope()) { this.notice = '读取会话记录失败。'; }
    }
    this.publishController(ticket.controller);
  }

  /** 仅在新会话被采用后重置页面附件、录音与标题。 */
  private async continueChannel(): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket || !await ticket.controller.continueChannel() || !this.isTicketCurrent(ticket, false)) return;
    this.resetPageOperations();
    this.activeSessionTitle = '新对话';
    this.notice = '';
    this.publishController(ticket.controller);
    this.refreshSessions();
  }

  /** 实际加载失败时只重新读取当前会话，不提交输入也不清除本地行。 */
  private async reloadHistory(): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket || ticket.controller.loading || ticket.controller.busy || !ticket.controller.historyRetryAvailable) { return; }
    this.notice = '';
    await ticket.controller.openSession(ticket.sessionID);
  }

  /** 切回尚未出现在服务端列表的本地会话，复用正式切换流程。 */
  private async reopenPending(sessionID: string): Promise<void> {
    if (!this.pendingSessionIDs.includes(sessionID)) { return; }
    const session: MpAgentSessionSummary = { sessionId: sessionID, title: '对话', messageCount: 0, updatedAt: '' };
    await this.switchSession(session);
  }

  /** 新建会话不再由页面创建助手或用户气泡。 */
  private createNewSession(): void {
    const ticket = this.pageTicket();
    if (!ticket) { return; }
    this.resetPageOperations();
    ticket.controller.newSession();
    this.activeSessionTitle = '新对话';
    this.showHistorySheet = false;
    this.notice = '';
    this.publishController(ticket.controller);
  }

  /** 撤销页面异步操作的回写资格，不直接处理普通请求生命周期。 */
  private resetPageOperations(): void {
    this.pageEpoch++;
    this.listRequestSequence++;
    this.commandRequestSequence++;
    this.uploadRequestSequence++;
    this.pendingAttachments = [];
    this.prompt = '';
    this.uploading = false;
    this.loadingSessions = false;
    this.loadingCommands = false;
    this.sessionsError = '';
    this.failedSessionPage = 0;
    this.commandsError = '';
    this.cleanupRecorder();
    this.stopReplyAction();
  }

  /** 选择器返回后重新检查归属，旧页面选中的文件不能上传到新会话。 */
  private async pickImageAttachment(): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket || ticket.controller.loading) { return; }
    this.showAttachSheet = false;
    try {
      const photoPicker = new photoAccessHelper.PhotoViewPicker();
      const result = await photoPicker.select({ MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1 });
      if (!this.isTicketCurrent(ticket)) { return; }
      if (result.photoUris.length > 0) { await this.uploadUri(result.photoUris[0], `image_${Date.now()}.jpg`, 'image/jpeg'); }
    } catch {
      if (this.isTicketCurrent(ticket)) { this.notice = '未选择图片或无读取权限'; }
    }
  }

  /** 文档选择与图片选择使用同一页面归属守卫。 */
  private async pickFileAttachment(): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket || ticket.controller.loading) { return; }
    this.showAttachSheet = false;
    try {
      const pickerInstance = new picker.DocumentViewPicker();
      const uris = await pickerInstance.select({ maxSelectNumber: 1 });
      if (!this.isTicketCurrent(ticket)) { return; }
      if (uris.length > 0) {
        const uri = uris[0];
        const name = decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1)) || `file_${Date.now()}.bin`;
        await this.uploadUri(uri, name, 'application/octet-stream');
      }
    } catch {
      if (this.isTicketCurrent(ticket)) { this.notice = '未选择文件'; }
    }
  }

  /** 上传前检查大小、完整读取并关闭文件；回执仅进入发起时的页面与会话。 */
  private async uploadUri(uri: string, fileName: string, mimeType: string): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket || ticket.controller.loading || this.uploading) { return; }
    const sequence = ++this.uploadRequestSequence;
    this.uploading = true;
    let descriptor: number = -1;
    try {
      const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      descriptor = file.fd;
      const stat = fileIo.statSync(file.fd);
      if (stat.size <= 0 || stat.size > AGENT_ATTACHMENT_MAX_BYTES) {
        this.notice = stat.size > AGENT_ATTACHMENT_MAX_BYTES ? '附件超过 32 MiB，无法上传' : '不能上传空附件';
        return;
      }
      const buffer = new ArrayBuffer(stat.size);
      let offset = 0;
      while (offset < stat.size) {
        const count = fileIo.readSync(file.fd, buffer, { offset: offset, length: stat.size - offset });
        if (count <= 0) { break; }
        offset += count;
      }
      fileIo.closeSync(descriptor);
      descriptor = -1;
      if (offset !== stat.size) { this.notice = '附件读取不完整，未上传'; return; }
      if (!this.isTicketCurrent(ticket)) { return; }
      const bytes = new Uint8Array(buffer);
      const uploaded = await MoviePilotRepository.shared().uploadAgentAttachment(bytes, fileName, mimeType, this.activeSessionId);
      if (!this.isTicketCurrent(ticket) || sequence !== this.uploadRequestSequence) { return; }
      if (uploaded) {
        this.pendingAttachments = [...this.pendingAttachments, uploaded];
        this.notice = `已上传附件「${uploaded.name}」`;
      } else { this.notice = '附件上传失败'; }
    } catch {
      if (this.isTicketCurrent(ticket) && sequence === this.uploadRequestSequence) { this.notice = '读取或上传文件失败'; }
    } finally {
      if (descriptor >= 0) { try { fileIo.closeSync(descriptor); } catch { /* 关闭仍须尝试，不覆盖业务反馈。 */ } }
      if (this.isTicketCurrent(ticket, false) && sequence === this.uploadRequestSequence) { this.uploading = false; }
    }
  }

  /** 录音按钮只切换当前页面拥有的录音。 */
  private async toggleVoiceRecord(): Promise<void> {
    if (this.recording) { await this.stopVoiceRecordAndUpload(); }
    else { await this.startVoiceRecord(); }
  }

  /** 启动中每个系统 await 后检查页面，迟到录音对象只能释放不能重新激活 UI。 */
  private async startVoiceRecord(): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket || ticket.controller.loading || this.recording || this.uploading) { return; }
    this.stopReplyAction();
    const generation = ++this.recorderGeneration;
    let recorder: media.AVRecorder | null = null;
    let descriptor: number = -1;
    let path = '';
    let installed = false;
    try {
      const host = this.getUIContext().getHostContext();
      if (!host) { this.notice = '无法获取录音缓存上下文'; return; }
      path = `${host.cacheDir}/agent_voice_${Date.now()}_${generation}.m4a`;
      descriptor = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE).fd;
      recorder = await media.createAVRecorder();
      if (!this.isTicketCurrent(ticket) || generation !== this.recorderGeneration) { return; }
      await recorder.prepare({
        audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: { audioBitrate: 96000, audioChannels: 1, audioCodec: media.CodecMimeType.AUDIO_AAC,
          audioSampleRate: 44100, fileFormat: media.ContainerFormatType.CFT_MPEG_4A },
        url: `fd://${descriptor}`
      });
      if (!this.isTicketCurrent(ticket) || generation !== this.recorderGeneration) { return; }
      await recorder.start();
      if (!this.isTicketCurrent(ticket) || generation !== this.recorderGeneration) { return; }
      this.avRecorder = recorder;
      this.recordFileFd = descriptor;
      this.recordFilePath = path;
      this.recordTicket = ticket;
      this.recording = true;
      this.recordSeconds = 0;
      this.recordTimer = setInterval(() => {
        if (this.isTicketCurrent(ticket) && generation === this.recorderGeneration) { this.recordSeconds++; }
      }, 1000);
      installed = true;
    } catch {
      if (this.isTicketCurrent(ticket) && generation === this.recorderGeneration) {
        this.notice = '无法启动录音，请确认已授予麦克风权限';
      }
    } finally {
      if (!installed) { await this.releaseRecorder(recorder, descriptor, path); }
    }
  }

  /** 停止后只上传原页面拥有的完整录音，退出或切换后的结果仅清理。 */
  private async stopVoiceRecordAndUpload(): Promise<void> {
    const ticket = this.recordTicket;
    const recorder = this.avRecorder;
    const descriptor = this.recordFileFd;
    const path = this.recordFilePath;
    const duration = this.recordSeconds;
    this.clearRecorderState();
    try {
      if (recorder) { await recorder.stop(); }
      await this.releaseRecorder(recorder, descriptor, '');
      if (ticket && this.isTicketCurrent(ticket) && path.length > 0 && duration >= 1) {
        await this.uploadUri(path, `voice_${duration}s.m4a`, 'audio/mp4');
      }
    } catch {
      await this.releaseRecorder(recorder, descriptor, '');
      if (ticket && this.isTicketCurrent(ticket)) { this.notice = '录音处理失败'; }
    } finally {
      if (path.length > 0) { try { fileIo.unlinkSync(path); } catch { /* 一次性录音已不存在。 */ } }
    }
  }

  /** 同步撤销录音回写身份，并移走所有句柄以避免双重清理。 */
  private clearRecorderState(): void {
    this.recorderGeneration++;
    if (this.recordTimer >= 0) { clearInterval(this.recordTimer); }
    this.recordTimer = -1;
    this.avRecorder = null;
    this.recordFileFd = -1;
    this.recordFilePath = '';
    this.recordTicket = undefined;
    this.recording = false;
    this.recordSeconds = 0;
  }

  /** 先等待系统释放录音再关闭文件，任何失败均继续完成剩余资源清理。 */
  private async releaseRecorder(recorder: media.AVRecorder | null, descriptor: number, path: string): Promise<void> {
    if (recorder) { try { await recorder.release(); } catch { /* 仍须关闭文件。 */ } }
    if (descriptor >= 0) { try { fileIo.closeSync(descriptor); } catch { /* 系统可能已关闭描述符。 */ } }
    if (path.length > 0) { try { fileIo.unlinkSync(path); } catch { /* 清理一次性录音。 */ } }
  }

  /** 离页和切会话撤销录音，清理 Promise 不产生未观察的拒绝。 */
  private cleanupRecorder(): void {
    const recorder = this.avRecorder;
    const descriptor = this.recordFileFd;
    const path = this.recordFilePath;
    this.clearRecorderState();
    this.releaseRecorder(recorder, descriptor, path).catch(() => {});
  }

  /** 将上传回执映射为规范附件，保留原始 ref 和全部已有完整性字段。 */
  private canonicalAttachment(attachment: MpAgentAttachment): AgentConversationAttachment {
    return {
      kind: attachment.kind, url: attachment.url, ref: attachment.ref, name: attachment.name,
      download_url: attachment.downloadUrl, mime_type: attachment.mimeType, size: attachment.sizeBytes,
      sha256: attachment.sha256.length > 0 ? attachment.sha256 : undefined
    };
  }

  /** 有输入时可在运行中发送追问，读取历史、上传和录音期间不能提交。 */
  private canSubmit(): boolean {
    return this.pageVisible && !!this.controller && this.controller.isCurrentScope() && !this.loadingMessages &&
      !this.uploading && !this.recording && this.hasDraft();
  }

  /** 空输入且无待发附件时，运行中的主按钮用于停止。 */
  private hasDraft(): boolean { return this.prompt.trim().length > 0 || this.pendingAttachments.length > 0; }

  /** 只有 Controller 添加用户行和发起请求，页面不累加正文或建立助手副本。 */
  private async send(overrideText?: string): Promise<void> {
    const ticket = this.pageTicket();
    const text = (overrideText ?? this.prompt).trim();
    if (!ticket || ticket.controller.loading || this.uploading || this.recording ||
      (text.length === 0 && this.pendingAttachments.length === 0)) { return; }
    const attachments = this.pendingAttachments;
    const draft = this.prompt;
    this.prompt = '';
    this.pendingAttachments = [];
    this.notice = '';
    this.userScrolledUp = false;
    if (ticket.controller.messages.length === 0 && text.length > 0) { this.activeSessionTitle = text.substring(0, 24); }
    let accepted = false;
    try {
      accepted = await ticket.controller.send(text, attachments.map((attachment: MpAgentAttachment) => this.canonicalAttachment(attachment)));
    } catch {
      if (this.isTicketCurrent(ticket)) { this.notice = '发送消息失败，请重试。'; }
    }
    if (!accepted && this.isTicketCurrent(ticket) && this.prompt.length === 0 && this.pendingAttachments.length === 0) {
      this.prompt = draft;
      this.pendingAttachments = attachments;
    }
  }

  /** 卡片按钮仅提交稳定身份，完整事务与最多一次续发由 Controller 处理。 */
  private async choose(messageUIID: string, choiceID: string, callbackData: string): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket || ticket.controller.loading) { return; }
    this.notice = '';
    try { await ticket.controller.choose(messageUIID, choiceID, callbackData); }
    catch { if (this.isTicketCurrent(ticket)) { this.notice = '提交选择失败，请重试。'; } }
  }

  /** 由用户明确触发原卡片复查，离页后忽略迟到提示。 */
  private async recoverChoice(messageUIID: string, choiceID: string): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket || ticket.controller.loading || ticket.controller.busy) return;
    this.notice = '';
    try { await ticket.controller.recoverChoice(messageUIID, choiceID); }
    catch { if (this.isTicketCurrent(ticket)) this.notice = '核对失败，请稍后再试。'; }
  }

  /** 退到后台时释放播放和预览，系统保存窗口仍按原会话核对返回值。 */
  private replyForegroundChanged(): void {
    if (!this.appForeground && !this.exportingReply) { this.stopReplyAction(); }
  }

  /** 撤销操作归属并释放原生播放器和位图。 */
  private stopReplyAction(): void {
    this.replyGeneration++;
    this.replyOwner = undefined;
    this.activeReplyKey = '';
    this.showReplyImage = false;
    const pixel = this.replyImage;
    this.replyImage = undefined;
    if (pixel) { pixel.release().catch(() => {}); }
    this.replyAudio.stop();
  }

  /** 每次操作绑定到原会话以及点击时的公开内容。 */
  private beginReplyAction(ticket: AgentPageTicket, source: AgentReplySource, key: string): number | undefined {
    if (this.exportingReply || !this.appForeground || this.recording || this.avRecorder ||
      !source.matches(ticket.controller.messages)) { return undefined; }
    const same = this.activeReplyKey === key;
    this.stopReplyAction();
    if (same) { return undefined; }
    this.replyOwner = source;
    this.activeReplyKey = key;
    this.notice = '';
    return this.replyGeneration;
  }

  /** 同一条回复以本机语音朗读，再点击即可停止。 */
  private readReply(messageUIID: string): void {
    const ticket = this.pageTicket();
    if (!ticket) { return; }
    const row = ticket.controller.messages.find((message: AgentConversationMessage) => message.uiId === messageUIID);
    if (!row) { return; }
    const text = spokenAgentReply(row);
    if (!text) { return; }
    const source = new AgentReplySource(messageUIID, undefined, text);
    const generation = this.beginReplyAction(ticket, source, messageUIID + '-speech');
    if (generation === undefined) { return; }
    const current = (): boolean => this.isReplyCurrent(ticket, source, generation) && this.appForeground;
    this.replyAudio.speak(text, util.generateRandomUUID().replace(/-/g, '') + 'x', current,
      () => this.stopReplyAction(), () => {
        this.stopReplyAction();
        this.notice = '本机语音不可用或朗读失败。';
      });
  }

  /** 即使系统窗口覆盖了 Ability，返回后也只接受原账号、原会话和原内容。 */
  private isReplyCurrent(ticket: AgentPageTicket, source: AgentReplySource, generation: number): boolean {
    return generation === this.replyGeneration && this.isTicketCurrent(ticket) && source.matches(ticket.controller.messages);
  }

  /** 附件先校验完整字节，再交付给预览、播放或系统保存窗口。 */
  private async downloadAttachment(attachment: AgentConversationAttachment, messageUIID: string, key: string): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket) { return; }
    const source = new AgentReplySource(messageUIID, attachment);
    const generation = this.beginReplyAction(ticket, source, key);
    if (generation === undefined) { return; }
    const current = (): boolean => this.isReplyCurrent(ticket, source, generation);
    const temporary: MpAgentAttachment = {
      id: attachment.url, kind: attachment.kind, url: attachment.url, ref: attachment.ref ?? '',
      name: attachment.name ?? '附件', downloadUrl: attachment.download_url ?? '',
      mimeType: attachment.mime_type ?? '', sizeBytes: attachment.size ?? 0, sha256: attachment.sha256 ?? ''
    };
    try {
      const bytes = await MoviePilotRepository.shared().fetchAgentAttachmentBytes(temporary, attachment.size ?? null);
      if (!current() || !this.appForeground) { return; }
      if (!bytes) { throw new Error('附件不可用'); }
      if (attachment.kind === 'audio') {
        const host = this.getUIContext().getHostContext();
        if (!host) { throw new Error('音频缓存目录不可用'); }
        const path = host.cacheDir + '/agent_reply_' + util.generateRandomUUID() + '.audio';
        await this.replyAudio.play(bytes, path, () => current() && this.appForeground,
          () => this.stopReplyAction(), () => {
            this.stopReplyAction();
            this.notice = '播放附件失败，请重试。';
          });
      } else if (attachment.kind === 'image') {
        const pixel = await decodeAgentReplyImage(bytes);
        if (!current() || !this.appForeground) { await pixel.release(); return; }
        this.replyImageName = temporary.name;
        this.replyImage = pixel;
        this.showReplyImage = true;
      } else {
        await this.saveReplyFile(bytes, temporary.name, current);
      }
    } catch {
      if (current()) {
        this.stopReplyAction();
        this.notice = '附件读取失败，请重试。';
      }
    }
  }

  /** 系统选择取消时结束当前操作，写入前再核对来自哪条消息。 */
  private async saveReplyFile(bytes: ArrayBuffer, name: string, current: () => boolean): Promise<void> {
    this.exportingReply = true;
    try {
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [agentExportName(name)];
      const selected = await new picker.DocumentViewPicker().save(options);
      if (!current() || selected.length === 0) { return; }
      const fd = fileIo.openSync(selected[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC).fd;
      try {
        if (await fileIo.write(fd, bytes) !== bytes.byteLength) { throw new Error('写入不完整'); }
      } finally { fileIo.closeSync(fd); }
      if (current()) { this.notice = '附件已保存'; }
    } catch {
      if (current()) { this.notice = '保存失败，请重试。'; }
    } finally {
      this.exportingReply = false;
      if (current()) { this.stopReplyAction(); }
    }
  }

  /** 本地停止先撤销页面异步操作，Controller 负责立即取消请求和准确业务反馈。 */
  private async stopCurrentRun(): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket) { return; }
    this.resetPageOperations();
    this.notice = '';
    try { await ticket.controller.stop(); }
    catch { /* Controller 已保留准确停止反馈，不覆盖它。 */ }
  }

  /** 系统确认框只允许从仍在当前目录的原会话发起删除。 */
  private confirmDeleteSession(session: MpAgentSessionSummary): void {
    const ticket = this.pageTicket();
    if (!ticket || this.deletePending) { return; }
    this.getUIContext().showAlertDialog({
      title: '删除会话',
      message: '确定删除「' + session.title + '」？',
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '删除', fontColor: '#E84855',
        action: () => {
          if (this.isTicketCurrent(ticket) && !this.deletePending &&
            this.sessions.some((row: MpAgentSessionSummary) => row.sessionId === session.sessionId)) {
            this.deleteSession(session);
          }
        }
      }
    });
  }

  /** 会话删除只在原页面仍有效时更新目录与当前选择。 */
  private async deleteSession(session: MpAgentSessionSummary): Promise<void> {
    const ticket = this.pageTicket();
    if (!ticket || this.deletePending) { return; }
    this.deletePending = true;
    try {
      const removed = await MoviePilotRepository.shared().deleteAgentSession(session.sessionId);
      if (!this.isTicketCurrent(ticket)) { return; }
      if (!removed) { this.notice = '删除会话失败'; return; }
      const needsRefresh = this.hasOlderSessions || this.loadingSessions;
      this.listRequestSequence++;
      this.loadingSessions = false;
      this.sessionsError = '';
      this.failedSessionPage = 0;
      this.sessions = this.sessions.filter((item: MpAgentSessionSummary) => item.sessionId !== session.sessionId);
      if (ticket.controller.sessionID === session.sessionId) {
        this.resetPageOperations();
        this.activeSessionTitle = '新对话';
        this.showHistorySheet = false;
      }
      ticket.controller.forgetDeletedSession(session.sessionId);
      if (needsRefresh) { await this.refreshSessions(); }
    } catch {
      if (this.isTicketCurrent(ticket)) { this.notice = '删除会话失败'; }
    } finally { this.deletePending = false; }
  }

  /** 使用系统半模态呈现历史目录。 */
  @Builder
  historySheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '历史会话',
        cancelText: '关闭',
        actionText: '+ 新对话',
        onCancel: () => { this.showHistorySheet = false; },
        onAction: () => this.createNewSession()
      })
      Scroll() {
        Column({ space: 10 }) {
          ForEach(this.pendingSessionIDs, (sessionID: string, index: number) => {
            if (!this.sessions.some((item: MpAgentSessionSummary) => item.sessionId === sessionID)) {
              NativeAdaptivePill({ title: `对话 ${index + 1}`, onTap: () => this.reopenPending(sessionID) })
            }
          }, (sessionID: string) => sessionID)
          if (this.failedSessionPage === 1) {
            Row({ space: 10 }) {
              Text(this.sessionsError).fontSize(13).fontColor('#E84855').layoutWeight(1)
              if (this.loadingSessions) {
                Text('正在重试…').fontSize(12).fontColor(mpSecondaryText(this.isDark))
              } else {
                NativeAdaptivePill({ title: '重试', onTap: () => this.refreshSessions() })
              }
            }.width('100%')
          }
          if (this.loadingSessions && this.sessions.length === 0) {
            HarmonyCardGridSkeleton({
              variant: 'scheduler',
              singleColumn: true,
              count: 4,
              horizontalPadding: 0,
              bottomPadding: 12
            })
          } else if (this.sessions.length === 0 && this.sessionsError.length === 0 && this.pendingSessionIDs.length === 0) {
            Text('暂无历史会话记录').fontSize(13).fontColor(mpSecondaryText(this.isDark)).margin({ top: 24 })
          } else if (this.sessions.length > 0) {
            ForEach(this.sessions, (s: MpAgentSessionSummary) => {
              Column() {
                CinematicPanel({ panelPadding: 14, cornerRadius: 16, interactive: true }) {
                  Row({ space: 10 }) {
                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        Text(s.title).fontSize(15).fontWeight(FontWeight.Bold)
                          .fontColor(mpPrimaryText(this.isDark)).maxLines(1).layoutWeight(1)
                        if (s.sessionId === this.activeSessionId) {
                          NativeAdaptiveBadge({ text: '当前', tintHex: this.accentHex })
                        }
                      }.width('100%')
                      Text(`${s.messageCount} 条消息${s.updatedAt ? ' · ' + s.updatedAt : ''}`)
                        .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                    }
                    .alignItems(HorizontalAlign.Start).layoutWeight(1)
                    .onClick(() => this.switchSession(s))

                    Button({ type: ButtonType.Circle }) {
                      SymbolGlyph($r('sys.symbol.trash')).fontSize(15).fontColor(['#E84855'])
                    }
                    .width(40).height(40)
                    .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                    .accessibilityText('删除会话')
                    .onClick(() => this.confirmDeleteSession(s))
                  }.width('100%')
                }
              }
              .width('100%')
            }, (s: MpAgentSessionSummary) => s.sessionId)
          }
          if (this.loadingSessions && this.sessions.length > 0) {
            LoadingProgress().width(24).height(24).color(this.accentHex)
          } else if (this.hasOlderSessions && this.failedSessionPage !== 1) {
            NativeAdaptivePill({
              title: this.failedSessionPage > 1 ? '目录读取失败，重试' : '查看更早会话',
              onTap: () => this.refreshSessions(true)
            })
          }
        }.padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  /** 图片预览复用本端原生半模态与标题栏。 */
  @Builder
  private replyImageSheet() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.replyImageName,
        cancelText: '关闭',
        onCancel: () => this.stopReplyAction()
      })
      if (this.replyImage) {
        Image(this.replyImage).width('100%').layoutWeight(1).objectFit(ImageFit.Contain)
          .accessibilityText(this.replyImageName)
      }
    }.width('100%').height('100%').padding(16)
  }

  /** 系统附件选择和快捷指令半模态。 */
  @Builder
  attachSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '添加附件与命令',
        cancelText: '关闭',
        onCancel: () => { this.showAttachSheet = false; }
      })
      Scroll() {
        Column({ space: 14 }) {
          Row({ space: 12 }) {
            Column({ space: 8 }) {
              Stack() {
                SymbolGlyph($r('sys.symbol.picture')).fontSize(24).fontColor([this.accentHex])
              }.width(52).height(52).borderRadius(16)
                .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '28' : '18'))
              Text('选择图片').fontSize(13).fontColor(mpPrimaryText(this.isDark))
            }
            .layoutWeight(1).padding(12).borderRadius(16).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .onClick(() => this.pickImageAttachment())

            Column({ space: 8 }) {
              Stack() {
                SymbolGlyph($r('sys.symbol.doc_text')).fontSize(24).fontColor(['#26B8A8'])
              }.width(52).height(52).borderRadius(16)
                .backgroundColor(HarmonyAppearanceStore.withAlpha('#26B8A8', this.isDark ? '28' : '18'))
              Text('选择文件').fontSize(13).fontColor(mpPrimaryText(this.isDark))
            }
            .layoutWeight(1).padding(12).borderRadius(16).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .onClick(() => this.pickFileAttachment())
          }.width('100%')

          if (this.commandsError.length > 0) {
            Row({ space: 10 }) {
              Text(this.commandsError).fontSize(13).fontColor('#E84855').layoutWeight(1)
              if (this.loadingCommands) {
                Text('正在重试…').fontSize(12).fontColor(mpSecondaryText(this.isDark))
              } else {
                NativeAdaptivePill({ title: '重试', onTap: () => this.refreshCommands() })
              }
            }.width('100%')
          } else if (this.loadingCommands && this.commands.length === 0) {
            Text('正在读取快捷命令…').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          } else if (this.commands.length === 0) {
            Text('暂无快捷命令').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          }

          if (this.commands.length > 0) {
            Text('斜杠快捷命令').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            Column({ space: 8 }) {
              ForEach(this.commands, (cmd: MpAgentCommand) => {
                Row({ space: 10 }) {
                  NativeAdaptiveBadge({ text: cmd.command, tintHex: this.accentHex })
                  Text(cmd.description).fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(1).layoutWeight(1)
                }
                .width('100%').padding(12).borderRadius(14).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .onClick(() => {
                  this.showAttachSheet = false;
                  this.prompt = `${cmd.command} `;
                })
              }, (cmd: MpAgentCommand) => cmd.command)
            }.width('100%')
          }
        }
        .width('100%')
        .padding({ bottom: 20 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  /** 展示 Controller 的规范行与独立秘密区，输入栏按草稿与忙碌状态选择发送或停止。 */
  build() {
    Column() {
      NativeBackHeader({
        title: this.activePetName.length > 0 ? this.activePetName : '智能助手',
        subtitle: this.activeSessionTitle,
        secondarySymbol: 'sys.symbol.square_and_pencil',
        secondaryAccessibility: '新建对话',
        trailingSymbol: 'sys.symbol.clock',
        trailingAccessibility: '历史会话',
        onBack: () => this.onBack(),
        onSecondaryClick: () => this.createNewSession(),
        onTrailingClick: () => {
          this.refreshSessions();
          this.showHistorySheet = true;
        }
      })

      if (this.canOpenPetPicker) {
        Row({ space: 8 }) {
          NativeAdaptivePill({
            title: this.activePetName.length > 0 ? `更换形象 · ${this.activePetName}` : '更换助手形象',
            selected: false,
            onTap: () => this.onOpenPetPicker()
          })
        }
        .width('100%')
        .constraintSize({ maxWidth: 780 })
        .padding({ left: 16, right: 16, bottom: 4 })
      }

      if (this.notice.length > 0 || this.controllerNotice.length > 0) {
        Text(harmonyText(this.locale, this.getUIContext(), this.notice || this.controllerNotice))
          .fontSize(12)
          .fontColor(this.isErrorNotice(this.notice || this.controllerNotice) ? '#FF453A' : '#34C759')
          .padding({ left: 16, right: 16, bottom: 4 })
          .width('100%')
          .constraintSize({ maxWidth: 780 })
      }

      if (this.processingNotice.length > 0) {
        Text(this.processingNotice)
          .fontSize(12)
          .fontColor(this.accentHex)
          .padding({ left: 16, right: 16, bottom: 4 })
          .width('100%')
          .constraintSize({ maxWidth: 780 })
      }

      if (this.historyRetryAvailable && !this.loadingMessages && !this.sending) {
        NativeAdaptivePill({ title: '重新读取', onTap: () => this.reloadHistory() })
      }

      Scroll(this.msgScroller) {
        Column() {
          Column({ space: 14 }) {
            if (this.loadingMessages) {
              HarmonyAgentChatSkeleton()
            } else if (this.messages.length === 0 && !this.readOnly) {
              Column({ space: 12 }) {
                Stack({ alignContent: Alignment.Center }) {
                  Column()
                    .width(64).height(64).borderRadius(32)
                    .linearGradient({ angle: 135, colors: [[this.accentHex, 0], ['#FF5B8DFF', 0.55], ['#FF26B8A8', 1]] })
                    .shadow({ radius: 18, color: HarmonyAppearanceStore.withAlpha(this.accentHex, '66'), offsetY: 6 })
                  SymbolGlyph($r('sys.symbol.ai_edit')).fontSize(28).fontColor([Color.White])
                }
                Text('MoviePilot 智能助手')
                  .fontSize(20).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                Text(
                  this.resourceSearchEnable
                    ? '检索资源、创建订阅、管理站点、识别文件与排查下载任务'
                    : '创建订阅、识别文件、查询媒体库与排查整理任务'
                )
                  .fontSize(13).fontColor(mpSecondaryText(this.isDark)).textAlign(TextAlign.Center)

                Column({ space: 10 }) {
                  ForEach(this.currentQuickSkills(), (skill: string) => {
                    Column() {
                      CinematicPanel({ panelPadding: 14, cornerRadius: 18, interactive: true }) {
                        Row({ space: 10 }) {
                          SymbolGlyph($r('sys.symbol.ai_edit')).fontSize(16).fontColor([this.accentHex])
                          Text(skill).fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                          Text('›').fontSize(18).fontColor(mpSecondaryText(this.isDark))
                        }.width('100%')
                      }
                    }
                    .width('100%')
                    .onClick(() => this.send(skill))
                  }, (skill: string) => skill)
                }.width('100%').margin({ top: 10 })
              }
              .width('100%')
              .padding({ top: HarmonyAdaptiveLayout.isShortLandscape(this.windowWidthVp, this.windowHeightVp) ? 10 : 32 })
              .alignItems(HorizontalAlign.Center)
            } else {
              ForEach(this.messages, (msg: ObservableAgentMessage) => {
                AgentMessageItemView({
                  msg: msg,
                  revision: this.controllerRevision,
                  activeReplyKey: this.activeReplyKey,
                  isChoicePending: (choiceID: string) => this.readOnly || (this.controller?.isCallbackPending(choiceID) ?? false),
                  choiceRecovery: (messageUIID: string, choiceID: string) =>
                    this.readOnly ? '' : (this.controller?.choiceRecovery(messageUIID, choiceID) ?? ''),
                  onRecoverChoice: (messageUIID: string, choiceID: string) => { this.recoverChoice(messageUIID, choiceID); },
                  onChoice: (messageUIID: string, choiceID: string, callbackData: string) => {
                    this.choose(messageUIID, choiceID, callbackData);
                  },
                  onDownloadAttachment: (attachment: AgentConversationAttachment, key: string) => {
                    this.downloadAttachment(attachment, msg.uiId, key);
                  },
                  onReadReply: () => this.readReply(msg.uiId),
                  onNotice: (txt: string) => { this.notice = txt; }
                })
              }, (msg: ObservableAgentMessage) => msg.uiId)
            }
            ForEach(this.protectedDeliveries, (delivery: AgentConversationProtectedDelivery) => {
              CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
                Text(delivery.content)
                  .fontSize(14).fontColor(mpPrimaryText(this.isDark)).width('100%')
                  .copyOption(CopyOptions.None)
                  .id(`native-agent-protected-${delivery.id}`)
              }
            }, (delivery: AgentConversationProtectedDelivery) => delivery.id)
          }
          .width('100%')
          .constraintSize({ maxWidth: 780 })
          .padding({ left: 16, right: 16, bottom: 16 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
        .onDidScroll((_xOff: number, yOff: number) => {
          if (yOff < -12) {
            this.userScrolledUp = true;
          }
        })
        .onScrollEdge((side: Edge) => {
          if (side === Edge.Bottom) {
            this.userScrolledUp = false;
          }
        })

      if (this.canContinueChannel) {
        NativeAdaptivePill({ title: harmonyText(this.locale, this.getUIContext(), '在此继续'),
          onTap: () => this.continueChannel() })
          .enabled(!this.loadingMessages).margin({ top: 8, bottom: this.safeBottomVp + 8 })
      } else if (this.readOnly) {
        Text(harmonyText(this.locale, this.getUIContext(), '此会话仅供查看，请新建对话后发送消息。'))
          .fontSize(14).fontColor(mpPrimaryText(this.isDark)).padding(12)
          .margin({ bottom: this.safeBottomVp })
      } else {
        if (this.matchingSlashCommands().length > 0) {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.matchingSlashCommands(), (cmd: MpAgentCommand) => {
                Row({ space: 6 }) {
                  Text(cmd.command)
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.accentHex)
                  if (cmd.description.length > 0) {
                    Text(cmd.description)
                      .fontSize(11)
                      .fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1)
                  }
                }
                .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                .borderRadius(14)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .border({ width: 0.6, color: HarmonyThemeColors.borderSubtle(this.isDark), radius: 14 })
                .onClick(() => {
                  this.prompt = `${cmd.command} `;
                })
              }, (cmd: MpAgentCommand) => `slash_${cmd.command}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('92%')
          .constraintSize({ maxWidth: 748 })
          .margin({ bottom: 6 })
        }

        if (this.pendingAttachments.length > 0 || this.uploading || this.recording) {
          Row({ space: 8 }) {
            if (this.recording) {
              NativeAdaptiveBadge({ text: `🎙 正在录音 ${this.recordSeconds}s`, tintHex: '#E84855', filled: true })
              Button('取消录音')
                .height(30)
                .padding({ left: 10, right: 10 })
                .borderRadius(15)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FF453A')
                .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                .accessibilityText('取消当前录音')
                .onClick(() => { this.cancelVoiceRecord(); })
            }
            if (this.uploading) {
              NativeAdaptiveBadge({ text: '正在上传附件…', tintHex: this.accentHex })
            }
            ForEach(this.pendingAttachments, (att: MpAgentAttachment) => {
              Row({ space: 4 }) {
                Text(`${att.kind === 'image' ? '🖼' : (att.kind === 'audio' ? '🎙' : '📎')} ${att.name} (${formatByteSize(att.sizeBytes)})`)
                  .fontSize(12).fontColor(mpPrimaryText(this.isDark)).maxLines(1)
                Text('×').fontSize(13).fontColor('#E84855').fontWeight(FontWeight.Bold)
                  .onClick(() => {
                    this.pendingAttachments = this.pendingAttachments.filter((a: MpAgentAttachment) => a.id !== att.id);
                  })
              }
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(12)
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            }, (att: MpAgentAttachment) => att.id)
          }
          .width('92%')
          .constraintSize({ maxWidth: 748 })
          .margin({ bottom: 6 })
        }

        Row({ space: 6 }) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.plus')).fontSize(18).fontColor([mpPrimaryText(this.isDark)])
          }
          .width(44).height(44)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .accessibilityText('添加附件或命令')
          .onClick(() => {
            this.refreshCommands();
            this.showAttachSheet = true;
          })

          TextInput({ placeholder: '输入消息、/ 命令或添加附件…', text: this.prompt })
            .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
            .layoutWeight(1)
            .fontSize(14)
            .fontColor(mpPrimaryText(this.isDark))
            .placeholderColor(mpSecondaryText(this.isDark))
            .backgroundColor(Color.Transparent)
            .onChange((v: string) => { this.prompt = v; })
            .onSubmit(() => this.send())

          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r(this.recording ? 'sys.symbol.square_fill' : 'sys.symbol.mic'))
              .fontSize(17)
              .fontColor([this.recording ? Color.White : mpPrimaryText(this.isDark)])
          }
          .width(44).height(44)
          .backgroundColor(this.recording ? '#E84855' : HarmonyThemeColors.chipFill(this.isDark))
          .accessibilityText(this.recording ? '停止录音' : '语音输入')
          .onClick(() => this.toggleVoiceRecord())

          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r(this.sending && !this.hasDraft() ? 'sys.symbol.square_fill' : 'sys.symbol.arrow_up'))
              .fontSize(18)
              .fontColor([
                this.sending && !this.hasDraft()
                  ? Color.White
                  : (this.canSubmit() ? mpOnAccentText(this.accentHex) : (this.isDark ? '#6E7789' : '#9AA1AE'))
              ])
          }
          .width(44).height(44)
          .backgroundColor(
            this.sending && !this.hasDraft()
              ? '#E84855'
              : (this.canSubmit() ? this.accentHex : (this.isDark ? '#1FFFFFFF' : '#14000000'))
          )
          .enabled(this.canSubmit() || (this.sending && !this.hasDraft() && !this.loadingMessages))
          .accessibilityText(this.sending && !this.hasDraft() ? '停止生成' : '发送消息')
          .id('native-agent-send-or-stop')
          .onClick(() => {
            if (this.sending && !this.hasDraft()) { this.stopCurrentRun(); } else { this.send(); }
          })
        }
        .width('92%')
        .constraintSize({ maxWidth: 748 })
        .padding({ left: 8, right: 8, top: 6, bottom: 6 })
        .margin({ bottom: Math.max(12, this.safeBottomVp + 4) })
        .borderRadius(26)
        .attributeModifier(new HarmonySurfaceModifier(this.isDark, 'bar', 26, this.accentHex, true, this.dynamicLight))
      }

      Blank().width(0).height(0).bindSheet($$this.showHistorySheet, this.historySheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showReplyImage, this.replyImageSheet(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        height: SheetSize.LARGE,
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        onDisappear: () => this.stopReplyAction(),
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showAttachSheet, this.attachSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Center)
  }
}
