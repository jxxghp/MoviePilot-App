import { util } from '@kit.ArkTS';
import { AgentHistoryRejected } from './AgentHistoryProtocol';
import { AgentConversationAdapter, AgentConversationApplyResult, AgentConversationRunContext,
  AgentConversationProtectedDelivery, AgentConversationHistoryContext } from './AgentConversationAdapter';
import { AgentConversationAttachment, AgentConversationCodec, AgentConversationHistory,
  AgentConversationMessage } from './AgentConversationModel';
import { AgentChoiceDelivery, AgentConversationCallbacks, AgentConversationCallbackTransaction } from './AgentConversationCallbacks';
import { NativeSsePostRequest, SseEventChunk } from '../network/NativeRcpTransport';

/** Repository 提供既有认证网络边界；控制器不持有 Token，也不复制 HTTP 实现。 */
export interface AgentConversationService {
  /** 返回仅包含认证代次的归属标识。 */
  agentConversationScopeID(): string;
  /** 返回当前认证账号的稳定编号，未知返回空字符串。 */
  agentAccountID(): string;
  /** 只在当前登录实例协商生产支持的协议。 */
  supportsAgentHistory(): Promise<boolean>;
  /** 已有会话只读，新会话在首发前准备一次。 */
  readAgentHistory(id: string, ids: string[], prepare?: boolean, source?: Record<string, string>): Promise<AgentConversationHistory>;
  /** 返回严格解码后的完整详情，业务失败必须拒绝。 */
  fetchAgentSessionDetail(sessionID: string): Promise<AgentConversationHistory>;
  /** 保留完整回执供选择事务原子消费。 */
  triggerAgentCallback(payloadJSON: string, versioned?: boolean): Promise<Object>;
  /** 明确区分确实停止与当前没有活动任务。 */
  stopAgentSession(sessionID: string): Promise<boolean>;
  /** 复用既有 POST SSE 传输及每请求取消句柄。 */
  startAgentChatPayload(payloadJSON: string, onEvent: (event: SseEventChunk) => void, versioned?: boolean): NativeSsePostRequest;
}

/** 单个网络效果的归属，先登记再启动，兼容同步到达的首帧。 */
class AgentConversationLiveRequest {
  readonly context: AgentConversationRunContext;
  readonly conversation: number;
  handle: NativeSsePostRequest | undefined = undefined;
  channel: string = 'main';
  failure: boolean = false;
  delivery?: AgentChoiceDelivery;

  /** 请求对象只引用规范归约上下文，不保存第二份正文或工具。 */
  constructor(context: AgentConversationRunContext, conversation: number) {
    this.context = context;
    this.conversation = conversation;
  }
}

/**
 * Repository 复用的会话生命周期与网络效果控制器。
 * 普通消息唯一来源为 adapter.messages；离页只撤销保护展示，普通流可继续完成。
 */
export class AgentConversationController {
  private readonly service: AgentConversationService;
  private readonly adapter: AgentConversationAdapter;
  private readonly callbacks: AgentConversationCallbacks;
  private readonly authScope: string;
  private listener: (() => void) | undefined = undefined;
  private attached: boolean = false;
  private applicationForeground: boolean = false;
  private disposed: boolean = false;
  private conversation: number = 0;
  private presentation: number = 0;
  private revision: number = 0;
  private sequence: number = 0;
  private reading: boolean = false;
  private preparing: boolean = false;
  private negotiation?: Promise<boolean>;
  private versioned?: boolean;
  private newConversation: boolean = true;
  private receiptAttempts: number = 0;
  private aliases: Map<string, string> = new Map<string, string>();
  private latestHistorySequence: number = 0;
  private processingRecoveryNeeded: boolean = false;
  private processingCheckFailed: boolean = false;
  private needsHistoryRetry: boolean = false;
  private processingCheckEpoch: number = 0;
  private processingTimer: number = -1;
  private processingFlight: number = -1;
  private parked: Map<string, AgentConversationMessage[]> = new Map<string, AgentConversationMessage[]>();
  private recoveryStart: string = '';
  private pendingStops: Map<string, number> = new Map<string, number>();
  private feedback: string = '';
  private viewingOnly: boolean = false;
  private continuationAllowed: boolean = false;

  /** 只展示当前服务端明确允许的渠道接续入口。 */
  get canContinueChannel(): boolean { return this.continuationAllowed; }

  /** 页面与所有写入动作共用会话归属判断。 */
  get readOnly(): boolean { return this.viewingOnly; }

  /** 旧服务省略归属时由服务器校验，明确无主或其他用户的记录仅供查看。 */
  private updateAccess(history: AgentConversationHistory): void {
    const external = !!history.channel && history.channel !== 'WebAgent';
    this.viewingOnly = external || (history.user_id !== undefined &&
      (!history.user_id || history.user_id !== this.service.agentAccountID()));
    this.continuationAllowed = external && history.allowsChannelContinuation === true &&
      !!history.historyMeta && !history.is_processing && history.messages.length > 0;
  }

  private originalChatID: string | null | undefined = undefined;
  private live: Map<string, AgentConversationLiveRequest> = new Map<string, AgentConversationLiveRequest>();
  private pendingChoices: Map<string, AgentConversationCallbackTransaction> =
    new Map<string, AgentConversationCallbackTransaction>();
  private deliveries: Map<string, Map<string, AgentChoiceDelivery>> = new Map<string, Map<string, AgentChoiceDelivery>>();

  /** 只读取当前认证代次，不在构造期间启动网络或获取 Repository 缓存。 */
  constructor(service: AgentConversationService) {
    this.service = service;
    this.authScope = service.agentConversationScopeID();
    this.adapter = new AgentConversationAdapter(this.authScope, this.newIdentity('session'));
    this.callbacks = new AgentConversationCallbacks(this.adapter);
  }

  /** 页面只能读取同一份规范消息数组。 */
  get messages(): AgentConversationMessage[] { return this.adapter.messages; }
  /** 保护内容独立于消息，不参与 Markdown、复制或历史。 */
  get protectedDeliveries(): AgentConversationProtectedDelivery[] { return this.adapter.protectedDeliveries; }
  /** 服务端 start 规范化会话身份后也立即反映到页面。 */
  get sessionID(): string { return this.adapter.getSessionID(); }
  /** 不含凭据的认证归属用于拒绝旧上传和页面操作。 */
  get scopeID(): string { return this.authScope; }
  /** ACK 结束不影响另一主流；后台 processing 也保持忙碌提示。 */
  get busy(): boolean {
    if (this.readOnly) { return false; }
    return this.isStopping() || this.adapter.hasOpenRequests || this.adapter.isProcessing || this.processingRecoveryNeeded;
  }
  /** 未知后台状态独立于服务端上次 processing 快照，不把断流误报为任务仍在执行。 */
  get processingNotice(): string {
    if (!this.processingRecoveryNeeded || this.pendingReceipts) { return ''; }
    return this.processingCheckFailed ? '后台任务状态确认失败，将自动重试。' : '后台任务状态待确认。';
  }
  /** 历史读取与 SSE 忙碌相互独立。 */
  get loading(): boolean { return this.reading; }
  /** 网络和业务失败的明确用户反馈，不包含原始秘密或坏帧。 */
  get notice(): string { return this.feedback; }

  /** 没有本地待确认行时，历史失败也应单独提供重读入口。 */
  get historyRetryAvailable(): boolean { return this.needsHistoryRetry; }

  /** 返回需要与服务器记录分开展示的首条本地消息，正常流式输入不显示提示。 */
  get unconfirmedStart(): string { return this.recoveryStart; }

  /** 回调或续流等待回执时可能尚未产生任何普通气泡。 */
  get pendingReceipts(): boolean { return this.adapter.history?.hasPending === true; }

  /** 尚未进入服务器目录的本地会话也必须可再次打开。 */
  get pendingSessions(): string[] {
    const result = this.adapter.pendingSessions();
    this.parked.forEach((_rows: AgentConversationMessage[], session: string) => {
      if (!result.includes(session)) result.push(session);
    });
    this.deliveries.forEach((items: Map<string, AgentChoiceDelivery>, session: string): void => {
      if (items.size > 0 && session !== this.sessionID && !result.includes(session)) result.push(session);
    });
    return result;
  }

  /** 仅在用户成功删除指定会话后移除对应本地分支。 */
  forgetDeletedSession(session: string): void {
    if (!this.checkScope()) { return; }
    session = this.aliases.get(session) ?? session;
    this.parked.delete(session);
    this.deliveries.delete(session);
    this.adapter.forgetHistory(session);
    this.aliases.forEach((canonical: string, alias: string): void => {
      if (canonical === session) this.aliases.delete(alias);
    });
    if (this.sessionID === session) {
      this.resetConversation(this.newIdentity('session'), false);
    }
    this.changed();
  }

  /** 只比较认证代次，旧对象不能在账号切换后发送或消费结果。 */
  isCurrentScope(): boolean {
    return !this.disposed && this.authScope === this.service.agentConversationScopeID();
  }

  /** 重新展示时订阅既有普通消息；只有应用前台且页面挂载才开放新的秘密展示周期。 */
  attach(listener: () => void): void {
    if (!this.checkScope()) { return; }
    this.listener = listener;
    this.attached = true;
    if (this.pendingReceipts) {
      this.processingRecoveryNeeded = true;
      this.receiptAttempts = 0;
    }
    this.adapter.setProtectedPresentationActive(this.applicationForeground);
    this.changed();
    this.scheduleProcessingCheck();
  }

  /** 应用可见资格只撤销独立秘密区，不离页、取消普通流或撤销选择与上传的页面归属。 */
  setApplicationForeground(active: boolean): void {
    if (this.disposed || this.applicationForeground === active) { return; }
    this.applicationForeground = active;
    this.adapter.setProtectedPresentationActive(this.attached && active);
    this.changed();
  }

  /** 离页清秘密与未领取回调，普通网络流继续在同一规范状态归约。 */
  detach(): void {
    this.revokeProcessingCheck();
    this.attached = false;
    this.presentation++;
    this.adapter.setProtectedPresentationActive(false);
    this.pendingChoices.forEach((transaction: AgentConversationCallbackTransaction) => this.callbacks.cancel(transaction));
    this.pendingChoices.clear();
    this.listener = undefined;
  }

  /** 认证撤销时取消所有请求并清除私有普通消息，旧页面不再持有可用状态。 */
  dispose(): void {
    if (this.disposed) { return; }
    this.disposed = true;
    this.conversation++;
    this.cancelLocal(false);
    this.adapter.invalidate();
    this.adapter.messages = [];
    this.processingRecoveryNeeded = false;
    this.processingCheckFailed = false;
    this.pendingStops.clear();
    this.parked.clear();
    this.deliveries.clear();
    this.aliases.clear();
    this.recoveryStart = '';
    this.reading = false;
    this.feedback = '';
    const previous = this.listener;
    this.detach();
    if (previous) { previous(); }
  }

  /** 同会话读取不撤销 callback；切会话先撤销所有旧归属，详情失败显示错误。 */
  async openSession(sessionID: string, serverOnly: boolean = false): Promise<void> {
    sessionID = this.aliases.get(sessionID) ?? sessionID;
    if (serverOnly && (!this.attached || sessionID !== this.sessionID || (!this.recoveryStart && !this.pendingReceipts) ||
      this.reading || this.pendingChoices.size > 0 || this.live.size > 0)) { return; }
    if (!this.checkScope() || sessionID.length === 0 || (this.preparing && sessionID === this.sessionID)) { return; }
    if (sessionID === this.sessionID && this.rejectDuringStop()) { return; }
    if (sessionID !== this.sessionID) {
      this.resetConversation(sessionID);
    }
    this.revokeProcessingCheck();
    const conversation = this.conversation;
    const presentation = this.presentation;
    const revision = this.revision;
    this.newConversation = false;
    this.receiptAttempts = 0;
    const read = this.adapter.beginHistoryRead();
    this.latestHistorySequence = read.sequence;
    this.reading = true;
    this.feedback = '';
    this.changed();
    try {
      if (this.versioned === undefined) await this.negotiate();
      if (!this.accepts(conversation) || read.sequence !== this.latestHistorySequence) return;
      const history = await this.loadHistory(sessionID);
      if (!this.accepts(conversation) || read.sequence !== this.latestHistorySequence) { return; }
      if (serverOnly && (!this.attached || this.presentation !== presentation)) { return; }
      // 已有更新的流、选择或正文时静默忽略旧快照。
      if (this.adapter.hasOpenRequests || (this.versioned && this.pendingChoices.size > 0) ||
        revision !== this.revision) { return; }
      const result = this.restoreHistory(history, read, serverOnly);
      if (result.kind === 'recoveryRequired' && !history.historyMeta) {
        this.feedback = '会话记录身份不匹配，请重新选择会话。';
      }
    } catch {
      if (this.accepts(conversation) && read.sequence === this.latestHistorySequence) {
        this.feedback = '会话记录加载失败，请重试。';
        this.needsHistoryRetry = true;
        this.updateRecoveryStart();
      }
    } finally {
      if (this.accepts(conversation) && read.sequence === this.latestHistorySequence) {
        this.reading = false;
        this.changed();
        this.scheduleProcessingCheck();
      }
    }
  }

  /** 复制当前渠道版本的可见正文。新账号、页面或会话均不会采用迟到的准备结果。 */
  async continueChannel(): Promise<boolean> {
    const source = this.adapter.history;
    const account = this.service.agentAccountID();
    if (!this.checkScope() || !this.attached || !this.canContinueChannel || this.reading || !source || !account) return false;
    const origin = this.sessionID;
    const conversation = this.conversation;
    const presentation = this.presentation;
    const seed = 'harmony-' + util.generateRandomUUID().toLowerCase();
    const reference: Record<string, string> = {
      'session_id': origin, 'display_epoch': source.epoch, 'display_revision': source.revision
    };
    this.reading = true;
    this.preparing = true;
    this.feedback = '';
    this.changed();
    try {
      const history = await this.service.readAgentHistory(seed, [], true, reference);
      if (!this.accepts(conversation) || presentation !== this.presentation || source !== this.adapter.history) return false;
      const target = history.session_id;
      if (!target.startsWith('web-agent:' + account + ':') || target === origin || history.client_session_id !== seed ||
        history.channel !== 'WebAgent' || history.user_id !== account || history.original_chat_id != null ||
        history.is_processing || !history.messages.length || !history.historyMeta || history.historyMeta.epoch === source.epoch ||
        history.historyMeta.receipts.length > 0 || this.aliases.has(target) || this.parked.has(target) ||
        this.adapter.pendingSessions().includes(target)) throw new Error('接续会话身份不匹配');
      this.resetConversation(target);
      this.newConversation = false;
      const result = this.restoreHistory(history, this.adapter.beginHistoryRead());
      this.changed();
      return result.kind === 'applied';
    } catch {
      if (this.accepts(conversation) && presentation === this.presentation) {
        this.needsHistoryRetry = true;
        this.feedback = '暂时无法接续此对话，请重新读取后重试。';
      }
      return false;
    } finally {
      if (this.accepts(conversation)) {
        this.preparing = false;
        this.reading = false;
        this.changed();
      }
    }
  }

  /** 新建会话不借历史列表推断用户意图，也不发送展示历史 PUT。 */
  newSession(): void {
    if (!this.checkScope()) { return; }
    this.resetConversation(this.newIdentity('session'));
    this.changed();
  }

  /** 同一认证代次只缓存明确的能力结果，网络错误后允许重新协商。 */
  private async negotiate(): Promise<void> {
    const current = this.negotiation ?? this.service.supportsAgentHistory();
    this.negotiation = current;
    try {
      const enabled = await current;
      if (this.isCurrentScope()) this.versioned = enabled;
    } finally {
      if (this.negotiation === current) this.negotiation = undefined;
    }
  }

  /** 恢复只执行 GET，不会因会话已删除而创建新会话。 */
  private loadHistory(session: string): Promise<AgentConversationHistory> {
    return this.versioned ? this.service.readAgentHistory(session, this.adapter.history?.query() ?? []) :
      this.service.fetchAgentSessionDetail(session);
  }

  /** 保留由有效快照证明的别名，不能挪用另一待确认会话的本地输入。 */
  private rememberAlias(history: AgentConversationHistory): void {
    const alias = history.client_session_id;
    if (alias && alias.trim().length > 0 && alias !== this.sessionID && !this.parked.has(alias) && !this.aliases.has(alias) &&
      !this.adapter.pendingSessions().includes(alias)) this.aliases.set(alias, this.sessionID);
  }

  /** 首发前完成只读协商及显式准备。用户切换会话、离页或停止后，迟到结果不得触发发送。 */
  private async prepareSend(): Promise<boolean> {
    const conversation = this.conversation;
    const presentation = this.presentation;
    const seed = this.sessionID;
    this.preparing = true;
    this.reading = true;
    this.revokeProcessingCheck();
    this.changed();
    try {
      if (this.versioned === undefined) await this.negotiate();
      if (!this.accepts(conversation) || presentation !== this.presentation || seed !== this.sessionID) return false;
      if (!this.versioned || this.adapter.history) return true;
      const history = await this.service.readAgentHistory(seed, [], this.newConversation);
      if (!this.accepts(conversation) || presentation !== this.presentation || seed !== this.sessionID) return false;
      if (this.aliases.has(history.session_id) || this.parked.has(history.session_id) || !this.adapter.prepareHistory(history)) {
        throw new Error('准备会话身份不匹配');
      }
      this.rememberAlias(history);
      this.newConversation = false;
      this.updateAccess(history);
      this.originalChatID = history.original_chat_id;
      return !this.readOnly;
    } catch {
      if (this.accepts(conversation)) this.feedback = '会话准备失败，消息尚未发送。';
      return false;
    } finally {
      if (this.accepts(conversation)) {
        this.preparing = false;
        this.reading = false;
        this.changed();
      }
    }
  }

  /** 版本化的回调、续流和普通输入各自使用一个独立身份。 */
  private identify(payload: Record<string, Object>): string {
    const history = this.adapter.history;
    if (!history) throw new Error('缺少会话实例');
    const id = util.generateRandomUUID().toLowerCase();
    payload['session_id'] = this.sessionID;
    payload['client_turn_id'] = id;
    payload['expected_display_epoch'] = history.epoch;
    return id;
  }

  /** 输入可在忙碌时作为独立请求发送，由服务端真实控制头决定是否为 ACK。 */
  async send(text: string, attachments: AgentConversationAttachment[]): Promise<boolean> {
    if (!this.checkScope() || this.readOnly || this.reading) { return false; }
    if (this.rejectDuringStop()) { return false; }
    const clean = text.trim();
    if (clean.length === 0 && attachments.length === 0) { return false; }
    let payload: Record<string, Object>;
    let message: AgentConversationMessage;
    const userID = this.newIdentity('user');
    try {
      payload = this.sendPayload(clean, attachments);
      const raw: Record<string, Object> = {};
      raw['id'] = userID;
      raw['role'] = 'user';
      raw['createdAt'] = Date.now();
      raw['content'] = clean;
      raw['status'] = 'done';
      raw['attachments'] = attachments;
      message = AgentConversationCodec.message(raw);
    } catch {
      this.feedback = '附件引用无效，请重新上传后发送。';
      this.changed();
      return false;
    }
    if (this.versioned === undefined || (this.versioned && !this.adapter.history)) {
      const conversation = this.conversation;
      const presentation = this.presentation;
      if (!await this.prepareSend() || !this.accepts(conversation) || presentation !== this.presentation) return false;
    }
    this.receiptAttempts = 0;
    message.uiId = userID;
    this.revokeProcessingCheck();
    this.adapter.messages.push(message);
    this.revision++;
    this.feedback = '';
    this.launch(payload, userID);
    return true;
  }

  /** 页面读取在途态以禁用同一选择按钮，不能用显示标题当选择身份。 */
  isCallbackPending(choiceID: string): boolean { return this.pendingChoices.has(choiceID); }

  /** 恢复入口只属于当前实例、原助手消息与原卡片，旧服务的传统回调只能读取历史。 */
  choiceRecovery(messageUIID: string, choiceID: string): string {
    const delivery = this.deliveries.get(this.sessionID)?.get(choiceID);
    if (!delivery || !this.isCurrentScope() || delivery.epoch !== this.adapter.history?.epoch ||
      !this.adapter.messages.some(row => row.uiId === messageUIID && row.id === delivery.messageID &&
        row.role === 'assistant' && row.choices.some(card => card.id === choiceID))) return '';
    if (!this.callbacks.matches(delivery, messageUIID)) return 'readOnly';
    if (!delivery.traditional) {
      return delivery.turnID && !this.adapter.history?.isUnbound(delivery.turnID) ? 'readOnly' : 'modern';
    }
    return delivery.turnID && delivery.streamBody ? 'traditional' : 'readOnly';
  }

  /** 只登记启动失败、错误帧或无业务终态的选择。网络失败不能直接授权再次执行。 */
  private rememberInterruptedChoice(request: AgentConversationLiveRequest): void {
    const delivery = request.delivery;
    if (!delivery || delivery.transaction.sessionID !== this.sessionID || delivery.epoch !== this.adapter.history?.epoch) return;
    const items = this.deliveries.get(this.sessionID) ?? new Map<string, AgentChoiceDelivery>();
    items.set(delivery.transaction.choiceID, delivery);
    this.deliveries.set(this.sessionID, items);
    this.feedback = delivery.traditional ? '操作结果待确认，请核对会话记录。' : '选择已保存，执行状态待确认。';
  }

  /** 用户主动复查，现代按钮使用新反馈轮次读取首次选择的执行领取状态。 */
  async recoverChoice(messageUIID: string, choiceID: string): Promise<void> {
    if (!this.checkScope() || this.readOnly || !this.attached || this.reading || this.busy || this.live.size || this.pendingChoices.size) return;
    const kind = this.choiceRecovery(messageUIID, choiceID);
    const delivery = this.deliveries.get(this.sessionID)?.get(choiceID);
    if (!kind || !delivery) return;
    if (kind === 'readOnly') {
      await this.openSession(this.sessionID);
      return;
    }
    if (kind === 'traditional') {
      await this.recoverTraditional(delivery);
      return;
    }
    const transaction = this.callbacks.beginRecovery(delivery);
    if (transaction) await this.submitChoice(transaction);
    else {
      this.feedback = '原选择已变化，请重新读取会话记录。';
      this.changed();
    }
  }

  /** 版本 2 传统命令仅在同一实例的原轮次仍未知时按原文恢复，服务端以轮次和内容摘要去重。 */
  private async recoverTraditional(delivery: AgentChoiceDelivery): Promise<void> {
    const session = this.sessionID;
    const choice = delivery.transaction.choiceID;
    const conversation = this.conversation;
    const presentation = this.presentation;
    const revision = this.revision;
    this.revokeProcessingCheck();
    const read = this.adapter.beginHistoryRead();
    this.latestHistorySequence = read.sequence;
    this.reading = true;
    this.feedback = '';
    this.changed();
    try {
      const history = await this.service.readAgentHistory(session, [delivery.turnID]);
      if (!this.accepts(conversation) || this.latestHistorySequence !== read.sequence || !this.attached ||
        presentation !== this.presentation || revision !== this.revision || this.busy ||
        this.deliveries.get(session)?.get(choice) !== delivery) return;
      const meta = history.historyMeta;
      if (!meta || session !== history.session_id || meta.epoch !== delivery.epoch || meta.receipts.length !== 1 ||
        meta.receipts[0].clientID !== delivery.turnID || this.restoreHistory(history, read).kind !== 'applied') {
        throw new Error('原操作回执不匹配');
      }
      if (meta.receipts[0].serverID) {
        this.feedback = meta.receipts[0].commitRevision ? '已同步操作记录。' : '服务器已接收，正在确认结果。';
        return;
      }
      const row = this.messages.find(item => item.id === delivery.messageID && item.role === 'assistant');
      if (history.is_processing || !row || !this.adapter.history?.isUnbound(delivery.turnID) ||
        !this.callbacks.matches(delivery, row.uiId)) {
        this.feedback = '暂时无法恢复，请核对会话记录。';
        return;
      }
      const payload = JSON.parse(delivery.streamBody) as Record<string, Object>;
      if (payload['client_turn_id'] !== delivery.turnID || payload['expected_display_epoch'] !== meta.epoch ||
        payload['session_id'] !== session || payload['text'] !== delivery.text) throw new Error('原操作身份无效');
      this.feedback = '';
      this.receiptAttempts = 0;
      this.deliveries.get(session)?.delete(choice);
      this.launch(payload, '', delivery);
    } catch {
      if (this.accepts(conversation) && this.latestHistorySequence === read.sequence && presentation === this.presentation) {
        this.feedback = '无法确认执行状态，未再次发送。';
      }
    } finally {
      if (this.accepts(conversation) && this.latestHistorySequence === read.sequence) {
        this.reading = false;
        this.changed();
        this.scheduleProcessingCheck();
      }
    }
  }

  /** HTTP 与业务回执分别验证，只有原始事务第一次领取的效果可以续发。 */
  async choose(messageUIID: string, choiceID: string, callbackData: string): Promise<void> {
    if (!this.checkScope() || this.readOnly || !this.attached || this.reading) { return; }
    if (this.rejectDuringStop() || this.deliveries.get(this.sessionID)?.has(choiceID)) { return; }
    const transaction = this.callbacks.begin(choiceID, messageUIID, callbackData, undefined, this.originalChatID);
    if (transaction) await this.submitChoice(transaction);
  }

  /** 首次选择与显式复查共用归属和回执校验，迟到的回调绝不发起新流。 */
  private async submitChoice(transaction: AgentConversationCallbackTransaction): Promise<void> {
    if (this.readOnly) { return; }
    const choiceID = transaction.choiceID;
    const payload = this.callbacks.requestPayload(transaction);
    if (!payload) { return; }
    this.revokeProcessingCheck();
    this.pendingChoices.set(choiceID, transaction);
    const conversation = this.conversation;
    const presentation = this.presentation;
    this.feedback = '';
    this.changed();
    try {
      const id = this.versioned ? this.identify(payload) : '';
      if (id) {
        this.receiptAttempts = 0;
        this.adapter.history?.begin(id);
      }
      const receipt = await this.service.triggerAgentCallback(JSON.stringify(payload), this.versioned);
      if (!this.accepts(conversation) || !this.attached || presentation !== this.presentation ||
        this.pendingChoices.get(choiceID) !== transaction) { return; }
      const outcome = this.callbacks.applyEnvelope(receipt, transaction, id);
      if (id && outcome.kind !== 'rejected') this.adapter.history?.finish(id);
      if (outcome.kind === 'followUp' && outcome.payload) {
        this.revision++;
        this.deliveries.get(this.sessionID)?.delete(choiceID);
        this.launch(outcome.payload, '', outcome.delivery);
      } else if (outcome.kind === 'feedbackOnly') {
        this.revision++;
        this.deliveries.get(this.sessionID)?.delete(choiceID);
        if (transaction.recovery) this.processingRecoveryNeeded = true;
        this.feedback = '该选择已经处理。';
      } else if (outcome.kind === 'businessFailure') {
        this.feedback = outcome.message || '选择未被接受，请重试。';
      }
    } catch {
      if (this.accepts(conversation) && this.pendingChoices.get(choiceID) === transaction) {
        this.callbacks.cancel(transaction);
        if (this.pendingReceipts) this.processingRecoveryNeeded = true;
        this.feedback = transaction.recovery ? '暂时无法确认执行状态，请稍后再检查。' :
          (this.pendingReceipts ? '选择结果尚未确认，请重新读取会话记录。' : '选择提交失败，请重试。');
      }
    } finally {
      if (this.pendingChoices.get(choiceID) === transaction) {
        this.pendingChoices.delete(choiceID);
        this.callbacks.cancel(transaction);
        this.changed();
        this.scheduleProcessingCheck();
      }
    }
  }

  /** 先撤销本地接收，再请求后台停止；失败时不声称后台任务已结束。 */
  async stop(): Promise<void> {
    if (!this.checkScope() || this.readOnly) { return; }
    if (this.isStopping()) { return; }
    const session = this.sessionID;
    this.revokeProcessingCheck();
    this.conversation++;
    const conversation = this.conversation;
    this.pendingStops.set(session, conversation);
    const lastProcessing = this.adapter.isProcessing;
    this.cancelLocal(true);
    // 本地接收的撤销不证明服务端后台已经结束；失败时仍保留最近的权威值。
    this.adapter.isProcessing = lastProcessing;
    this.reading = false;
    this.feedback = '本地接收已取消，正在请求停止后台任务。';
    this.changed();
    try {
      const stopped = await this.service.stopAgentSession(session);
      if (!this.accepts(conversation) || this.sessionID !== session || this.pendingStops.get(session) !== conversation) { return; }
      this.revokeProcessingCheck();
      this.revision++;
      this.processingCheckFailed = false;
      if (stopped) {
        this.adapter.isProcessing = false;
        this.processingRecoveryNeeded = this.pendingReceipts;
        this.feedback = '已停止后台任务。';
      } else {
        // false 只说明当前没有可取消 worker，最终消息仍须由新的会话详情确认。
        this.processingRecoveryNeeded = true;
        this.feedback = '当前没有可停止的后台任务，正在确认最新记录。';
      }
    } catch {
      if (!this.accepts(conversation) || this.sessionID !== session || this.pendingStops.get(session) !== conversation) { return; }
      this.revokeProcessingCheck();
      this.revision++;
      this.processingRecoveryNeeded = true;
      this.feedback = '停止请求失败，本地接收已取消，后台任务可能仍在运行。';
    } finally {
      if (this.pendingStops.get(session) === conversation) {
        this.pendingStops.delete(session);
        if (this.isCurrentScope() && this.sessionID === session) {
          if (this.conversation !== conversation) {
            // 同名会话重新打开后不应用旧 stop 效果；旧读取也不能跨过回执完成时刻成为新权威。
            this.revokeProcessingCheck();
            this.revision++;
            this.processingRecoveryNeeded = true;
            this.processingCheckFailed = false;
          }
          this.changed();
          this.scheduleProcessingCheck();
        }
      }
    }
  }

  /** 附件请求只发送后端合同字段；图片、音频引用保持原值，不派生绝对地址。 */
  private sendPayload(text: string, attachments: AgentConversationAttachment[]): Record<string, Object> {
    const images: string[] = [];
    const audio: string[] = [];
    const files: Record<string, Object>[] = [];
    for (let i = 0; i < attachments.length; i++) {
      const item = attachments[i];
      if (typeof item.ref !== 'string' || item.ref.length === 0) { throw new Error('AGENT_ATTACHMENT_REFERENCE_INVALID'); }
      if (item.kind === 'image') { images.push(item.ref); }
      else if (item.kind === 'audio') { audio.push(item.ref); }
      else if (item.kind === 'file') {
        const file: Record<string, Object> = {};
        file['ref'] = item.ref;
        if (item.name !== undefined && item.name !== null) { file['name'] = item.name; }
        if (item.mime_type !== undefined && item.mime_type !== null) { file['mime_type'] = item.mime_type; }
        if (item.size !== undefined && item.size !== null) { file['size'] = item.size; }
        if (item.local_path !== undefined && item.local_path !== null) { file['local_path'] = item.local_path; }
        file['status'] = item.status ?? 'ready';
        files.push(file);
      } else { throw new Error('AGENT_ATTACHMENT_KIND_INVALID'); }
    }
    const payload: Record<string, Object> = {};
    payload['session_id'] = this.sessionID;
    payload['text'] = text;
    payload['images'] = images;
    payload['audio_refs'] = audio;
    payload['files'] = files;
    return payload;
  }

  /** 每个请求独立登记，ACK 无主流内容时不会预建助手气泡。 */
  private launch(payload: Record<string, Object>, userUIID: string, delivery?: AgentChoiceDelivery): void {
    this.revokeProcessingCheck();
    const context = this.adapter.registerRequest(this.newIdentity('run'), this.newIdentity('assistant'), userUIID);
    const request = new AgentConversationLiveRequest(context, this.conversation);
    request.delivery = delivery;
    this.live.set(context.runID, request);
    try {
      if (this.versioned) {
        const control = (payload['text'] === '确认' || payload['text'] === '取消') && userUIID.length > 0 &&
          ['images', 'audio_refs', 'files'].every((key: string): boolean => (payload[key] as Object[]).length === 0);
        const retryID = delivery?.turnID ?? '';
        const id = retryID || this.identify(payload);
        this.adapter.beginTurn(context, id, control, delivery?.selectionID, !!retryID);
        if (delivery) delivery.turnID = id;
      }
      const body = JSON.stringify(payload);
      if (delivery?.turnID) delivery.streamBody = body;
      const handle = this.service.startAgentChatPayload(body, (frame: SseEventChunk) => {
        this.receive(frame, request);
      }, this.versioned);
      request.handle = handle;
      handle.completion.then((status: number): void => {
        if (!this.acceptsRequest(request)) { return; }
        const unfinished = this.adapter.isRequestOpen(context);
        if (unfinished && request.channel !== 'steering') { this.processingRecoveryNeeded = true; }
        if (status === 0) {
          this.feedback = '认证状态已变化，请重新打开会话。';
          this.adapter.failRequest(this.feedback, context);
        } else {
          this.showResult(this.adapter.finishRequest(context));
        }
        if (unfinished) this.rememberInterruptedChoice(request);
        this.revision++;
        this.changed();
      }).catch((): void => {
        if (!this.acceptsRequest(request)) { return; }
        if (this.adapter.isRequestOpen(context) && request.channel !== 'steering') {
          this.processingRecoveryNeeded = true;
        }
        const unfinished = this.adapter.isRequestOpen(context);
        if (!request.failure) {
          this.feedback = '智能助手请求中断，请检查网络或服务端状态。';
          this.adapter.failRequest(this.feedback, context);
        }
        if (unfinished) this.rememberInterruptedChoice(request);
        this.revision++;
        this.changed();
      }).finally((): void => {
        if (this.live.get(context.runID) === request) {
          this.live.delete(context.runID);
          if (this.pendingReceipts) {
            this.processingRecoveryNeeded = true;
            this.changed();
          }
        }
        this.scheduleProcessingCheck();
      });
    } catch {
      this.processingRecoveryNeeded = true;
      this.showResult(this.adapter.failRequest('智能助手请求未能启动，请重试。', context));
      this.rememberInterruptedChoice(request);
      this.live.delete(context.runID);
      this.scheduleProcessingCheck();
    }
    this.changed();
  }

  /** 合法身份冲突只提示恢复并保留当前流；结构错误仍让 Transport 终止所属请求。 */
  private receive(frame: SseEventChunk, request: AgentConversationLiveRequest): void {
    if (!this.acceptsRequest(request)) { return; }
    try {
      const result = this.adapter.apply(frame.event, frame.data, frame.controlHeader, request.context);
      if (result.kind === 'recoveryRequired') {
        if (this.versioned) throw new Error('历史归属无效');
        this.feedback = '会话内容身份发生变化，请重新打开会话记录。';
        this.changed();
        return;
      }
      request.channel = frame.controlHeader?.toLowerCase() === 'steering' ? 'steering' : request.channel;
      this.showResult(result);
      if (result.isError) {
        request.failure = true;
        this.rememberInterruptedChoice(request);
      }
      if (!this.adapter.isRequestOpen(request.context) && request.channel !== 'steering') {
        this.adapter.isProcessing = false;
      }
      this.revision++;
      this.changed();
    } catch {
      const acknowledgement = request.channel === 'steering' || frame.controlHeader?.toLowerCase() === 'steering';
      if (!acknowledgement && this.adapter.isRequestOpen(request.context)) {
        this.processingRecoveryNeeded = true;
      }
      if (!request.failure) {
        request.failure = true;
        this.showResult(this.adapter.failRequest('智能助手响应格式无效，已停止接收本次回复。', request.context));
        this.rememberInterruptedChoice(request);
      }
      this.revision++;
      this.changed();
      throw new Error('AGENT_EVENT_INVALID');
    }
  }

  /** 切会话撤销所有请求与回调，同时保持控制器对象和页面订阅稳定。 */
  private resetConversation(sessionID: string, keepPending: boolean = true): void {
    this.revokeProcessingCheck();
    this.processingRecoveryNeeded = false;
    this.processingCheckFailed = false;
    this.needsHistoryRetry = false;
    this.conversation++;
    this.cancelLocal(keepPending);
    const pending = this.adapter.pendingRows();
    if (keepPending && pending.length > 0) { this.parked.set(this.sessionID, pending); }
    this.adapter.invalidate(sessionID);
    this.receiptAttempts = 0;
    this.newConversation = true;
    this.adapter.resumePending(this.parked.get(sessionID) ?? []);
    this.parked.delete(sessionID);
    this.updateRecoveryStart();
    this.viewingOnly = false;
    this.continuationAllowed = false;
    this.originalChatID = undefined;
    this.reading = false;
    this.feedback = '';
    this.revision++;
  }

  /** 切会话与停止时保留未终结的选择，删除或退出不保留。先撤销归属再取消传输。 */
  private cancelLocal(keepPending: boolean): void {
    this.preparing = false;
    this.revokeProcessingCheck();
    if (keepPending) {
      this.live.forEach((request: AgentConversationLiveRequest): void => {
        if (this.adapter.isRequestOpen(request.context)) this.rememberInterruptedChoice(request);
      });
    }
    this.adapter.cancelRequests();
    this.pendingChoices.forEach((transaction: AgentConversationCallbackTransaction) => this.callbacks.cancel(transaction));
    this.pendingChoices.clear();
    this.live.forEach((request: AgentConversationLiveRequest) => { request.handle?.cancel(); });
    this.live.clear();
  }

  /** 记录尚未合并的首行，供再次读取时核对本地分支。 */
  private updateRecoveryStart(): void {
    const rows = this.adapter.pendingRows();
    this.recoveryStart = rows.length > 0 ? rows[0].uiId : '';
  }

  /** 手动和静默读取共用规范恢复，只在身份及内容版本门禁通过后更新后台快照。 */
  private restoreHistory(history: AgentConversationHistory, read: AgentConversationHistoryContext,
    serverOnly: boolean = false): AgentConversationApplyResult {
    if (history.historyMeta && history.session_id !== this.sessionID &&
      (this.parked.has(history.session_id) || this.aliases.has(history.session_id))) {
      this.needsHistoryRetry = false;
      this.processingRecoveryNeeded = false;
      this.adapter.isProcessing = false;
      return { kind: 'recoveryRequired' };
    }
    const result = this.adapter.restoreHistory(history, read, serverOnly);
    this.updateRecoveryStart();
    if (history.historyMeta && (result.kind === 'recoveryRequired' || (result.kind === 'ignored' && ++this.receiptAttempts >= 4))) {
      this.needsHistoryRetry = false;
      this.processingRecoveryNeeded = false;
      this.adapter.isProcessing = false;
    }
    if (result.kind !== 'ignored' && result.kind !== 'recoveryRequired') {
      if (serverOnly) this.deliveries.delete(this.sessionID);
      const deliveries = this.deliveries.get(this.sessionID);
      if (deliveries && history.historyMeta) {
        history.historyMeta.receipts.forEach(receipt => {
          if (!receipt.commitRevision) return;
          deliveries.forEach((item: AgentChoiceDelivery, id: string): void => {
            if (item.turnID === receipt.clientID) deliveries.delete(id);
          });
        });
      }
      if (history.historyMeta) this.rememberAlias(history);
      this.originalChatID = history.original_chat_id;
      this.updateAccess(history);
      this.processingRecoveryNeeded = !this.readOnly && history.is_processing;
      this.needsHistoryRetry = false;
      // 有效的运行中快照会打断连续失败，但空闲且仍缺回执时必须保留重试上限。
      if (history.is_processing || !this.pendingReceipts) this.receiptAttempts = 0;
      if (this.pendingReceipts && !history.is_processing && !this.readOnly) {
        this.processingRecoveryNeeded = result.historyFeedback !== 'receipt_unknown' && ++this.receiptAttempts < 4;
      }
      this.processingCheckFailed = false;
      this.revision++;
    }
    return result;
  }

  /** 撤销查询资格与等待；不能假装取消没有取消接口的 REST，在途 owner 留到实际 finally。 */
  private revokeProcessingCheck(): void {
    this.processingCheckEpoch++;
    if (this.processingTimer >= 0) { clearTimeout(this.processingTimer); this.processingTimer = -1; }
  }

  /** 活跃流、回调、手动读取及停止优先，静默恢复不能覆盖这些效果产生的新消息。 */
  private canCheckProcessing(): boolean {
    return this.attached && this.isCurrentScope() && !this.readOnly && this.processingRecoveryNeeded &&
      !this.isStopping() && !this.reading && this.pendingChoices.size === 0 &&
      !this.adapter.hasOpenRequests && this.live.size === 0;
  }

  /** 初次立即确认；已确认仍忙或读取失败只安排一枚两秒单次计时器，避免重叠轮询。 */
  private scheduleProcessingCheck(delayed: boolean = false): void {
    if (!this.checkScope() || !this.canCheckProcessing() || this.processingFlight >= 0 || this.processingTimer >= 0) { return; }
    if (!delayed) { this.checkProcessing(); return; }
    const epoch = this.processingCheckEpoch;
    this.processingTimer = setTimeout((): void => {
      this.processingTimer = -1;
      if (epoch === this.processingCheckEpoch) { this.checkProcessing(); }
    }, 2000);
  }

  /** 单任务详情确认绑定认证、会话、内容版本和读取序号；异常永远不是后台 false 证据。 */
  private async checkProcessing(): Promise<void> {
    if (!this.canCheckProcessing() || this.processingFlight >= 0) { return; }
    const epoch = this.processingCheckEpoch;
    const conversation = this.conversation;
    const session = this.sessionID;
    const revision = this.revision;
    const read = this.adapter.beginHistoryRead();
    this.latestHistorySequence = read.sequence;
    this.processingFlight = epoch;
    this.processingCheckFailed = false;
    let delayed = false;
    try {
      const history = await this.loadHistory(session);
      if (!this.acceptsProcessingCheck(epoch, conversation, session, revision, read.sequence)) { return; }
      const result = this.restoreHistory(history, read);
      if (result.kind === 'ignored' || result.kind === 'recoveryRequired') { this.processingCheckFailed = true; }
      else if (!history.is_processing && !this.pendingReceipts && this.feedback === '当前没有可停止的后台任务，正在确认最新记录。') {
        // 只有详情已安全提交后才把 stop=false 的过渡反馈改成完成状态。
        this.feedback = '当前没有可停止的后台任务，已同步最新记录。';
      }
      delayed = true;
      this.changed();
    } catch (error) {
      if (!this.acceptsProcessingCheck(epoch, conversation, session, revision, read.sequence)) { return; }
      this.processingCheckFailed = true;
      if (error instanceof AgentHistoryRejected || ++this.receiptAttempts >= 4) {
        this.needsHistoryRetry = !this.pendingReceipts;
        this.processingRecoveryNeeded = false;
        this.adapter.isProcessing = false;
        if (this.needsHistoryRetry) this.feedback = '会话记录加载失败，请重试。';
        this.updateRecoveryStart();
      }
      delayed = true;
      this.changed();
    } finally {
      if (this.processingFlight === epoch) { this.processingFlight = -1; }
      this.scheduleProcessingCheck(delayed);
    }
  }

  /** 迟到 true、false、失败和 finally 都不能跨过任何新效果或展示/认证代次。 */
  private acceptsProcessingCheck(epoch: number, conversation: number, session: string, revision: number, read: number): boolean {
    return this.accepts(conversation) && epoch === this.processingCheckEpoch && session === this.sessionID &&
      revision === this.revision && read === this.latestHistorySequence && this.canCheckProcessing();
  }

  /** 只有当前会话与认证代次的结果可见，迟到 completion 不能清除新请求 busy。 */
  private accepts(conversation: number): boolean {
    return this.isCurrentScope() && conversation === this.conversation;
  }

  /** 请求保留到 HTTP 终态，业务 done 后的 HTTP 错误仍须明确报告。 */
  private acceptsRequest(request: AgentConversationLiveRequest): boolean {
    return this.accepts(request.conversation) && this.live.get(request.context.runID) === request;
  }

  /** 若依赖方已变更认证但尚未回收缓存，也立即清除本控制器状态。 */
  private checkScope(): boolean {
    if (this.isCurrentScope()) { return true; }
    this.dispose();
    return false;
  }

  /** 停止按服务端会话登记；切走再返回也不能绕过尚在途的停止请求。 */
  private isStopping(): boolean { return this.pendingStops.has(this.sessionID); }

  /** 保留用户草稿，明确提示稍后重发；切到其他会话不受旧停止请求限制。 */
  private rejectDuringStop(): boolean {
    if (!this.isStopping()) { return false; }
    this.feedback = '正在停止后台任务，请稍后再发送。';
    this.changed();
    return true;
  }

  /** 只呈现归约反馈；未知事件不会自动覆盖已有业务错误。 */
  private showResult(result: AgentConversationApplyResult): void {
    if (result.message) { this.feedback = result.message; }
  }

  /** 更新单一页面订阅，后台归约仍继续，保护区域无需持久化。 */
  private changed(): void { if (this.listener) { this.listener(); } }

  /** 单调序号保证同一毫秒内独立请求和会话拥有不同 UI 身份。 */
  private newIdentity(kind: string): string { return `harmony-agent-${kind}-${Date.now()}-${this.sequence++}`; }
}
