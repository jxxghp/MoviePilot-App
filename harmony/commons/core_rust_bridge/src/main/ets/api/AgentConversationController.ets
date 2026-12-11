import { AgentConversationAdapter, AgentConversationApplyResult, AgentConversationRunContext,
  AgentConversationProtectedDelivery } from './AgentConversationAdapter';
import { AgentConversationAttachment, AgentConversationCodec, AgentConversationHistory,
  AgentConversationMessage } from './AgentConversationModel';
import { AgentConversationCallbacks, AgentConversationCallbackTransaction } from './AgentConversationCallbacks';
import { NativeSsePostRequest, SseEventChunk } from '../network/NativeRcpTransport';

/** Repository 提供既有认证网络边界；控制器不持有 Token，也不复制 HTTP 实现。 */
export interface AgentConversationService {
  /** 返回仅包含认证代次的归属标识。 */
  agentConversationScopeID(): string;
  /** 返回严格解码后的完整详情，业务失败必须拒绝。 */
  fetchAgentSessionDetail(sessionID: string): Promise<AgentConversationHistory>;
  /** 保留完整回执供选择事务原子消费。 */
  triggerAgentCallback(payloadJSON: string): Promise<Object>;
  /** 明确区分确实停止与当前没有活动任务。 */
  stopAgentSession(sessionID: string): Promise<boolean>;
  /** 复用既有 POST SSE 传输及每请求取消句柄。 */
  startAgentChatPayload(payloadJSON: string, onEvent: (event: SseEventChunk) => void): NativeSsePostRequest;
}

/** 单个网络效果的归属，先登记再启动，兼容同步到达的首帧。 */
class AgentConversationLiveRequest {
  readonly context: AgentConversationRunContext;
  readonly conversation: number;
  handle: NativeSsePostRequest | undefined = undefined;
  channel: string = 'main';
  failure: boolean = false;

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
  private disposed: boolean = false;
  private conversation: number = 0;
  private presentation: number = 0;
  private revision: number = 0;
  private sequence: number = 0;
  private reading: boolean = false;
  private latestHistorySequence: number = 0;
  private pendingStops: Map<string, number> = new Map<string, number>();
  private feedback: string = '';
  private originalChatID: string | null | undefined = undefined;
  private live: Map<string, AgentConversationLiveRequest> = new Map<string, AgentConversationLiveRequest>();
  private pendingChoices: Map<string, AgentConversationCallbackTransaction> =
    new Map<string, AgentConversationCallbackTransaction>();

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
  get busy(): boolean { return this.isStopping() || this.adapter.hasOpenRequests || this.adapter.isProcessing; }
  /** 历史读取与 SSE 忙碌相互独立。 */
  get loading(): boolean { return this.reading; }
  /** 网络和业务失败的明确用户反馈，不包含原始秘密或坏帧。 */
  get notice(): string { return this.feedback; }

  /** 只比较认证代次，旧对象不能在账号切换后发送或消费结果。 */
  isCurrentScope(): boolean {
    return !this.disposed && this.authScope === this.service.agentConversationScopeID();
  }

  /** 重新展示时订阅既有普通消息，不恢复旧请求的秘密展示资格。 */
  attach(listener: () => void): void {
    if (!this.checkScope()) { return; }
    this.listener = listener;
    this.attached = true;
    this.adapter.setProtectedPresentationActive(true);
    this.changed();
  }

  /** 离页清秘密与未领取回调，普通网络流继续在同一规范状态归约。 */
  detach(): void {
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
    this.cancelLocal();
    this.adapter.invalidate();
    this.adapter.messages = [];
    this.pendingStops.clear();
    this.reading = false;
    this.feedback = '';
    const previous = this.listener;
    this.detach();
    if (previous) { previous(); }
  }

  /** 同会话读取不撤销 callback；切会话先撤销所有旧归属，详情失败显示错误。 */
  async openSession(sessionID: string): Promise<void> {
    if (!this.checkScope() || sessionID.length === 0) { return; }
    if (sessionID === this.sessionID && this.rejectDuringStop()) { return; }
    if (sessionID !== this.sessionID) {
      this.resetConversation(sessionID);
    }
    const conversation = this.conversation;
    const revision = this.revision;
    const read = this.adapter.beginHistoryRead();
    this.latestHistorySequence = read.sequence;
    this.reading = true;
    this.feedback = '';
    this.changed();
    try {
      const history = await this.service.fetchAgentSessionDetail(sessionID);
      if (!this.accepts(conversation) || read.sequence !== this.latestHistorySequence) { return; }
      // 当前没有合并非空旧历史的可靠合同，保留本地轮次而不静默覆盖。
      if (this.adapter.hasOpenRequests) {
        this.feedback = '会话仍在更新，已保留当前消息。';
        return;
      }
      if (revision !== this.revision) {
        if (this.feedback.length === 0) { this.feedback = '已保留当前会话的新消息。'; }
        return;
      }
      const result = this.adapter.restoreHistory(history, read);
      if (result.kind === 'recoveryRequired') {
        this.feedback = '会话记录身份不匹配，请重新选择会话。';
      } else if (result.kind !== 'ignored') {
        this.originalChatID = history.original_chat_id;
        this.revision++;
      }
    } catch {
      if (this.accepts(conversation) && read.sequence === this.latestHistorySequence) {
        this.feedback = '会话记录加载失败，请重试。';
      }
    } finally {
      if (this.accepts(conversation) && read.sequence === this.latestHistorySequence) {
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

  /** 输入可在忙碌时作为独立请求发送，由服务端真实控制头决定是否为 ACK。 */
  async send(text: string, attachments: AgentConversationAttachment[]): Promise<boolean> {
    if (!this.checkScope() || this.reading) { return false; }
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
    message.uiId = userID;
    this.adapter.messages.push(message);
    this.revision++;
    this.feedback = '';
    this.launch(payload, userID);
    return true;
  }

  /** 页面读取在途态以禁用同一选择按钮，不能用显示标题当选择身份。 */
  isCallbackPending(choiceID: string): boolean { return this.pendingChoices.has(choiceID); }

  /** HTTP 与业务回执分别验证，只有原始事务第一次领取的效果可以续发。 */
  async choose(messageUIID: string, choiceID: string, callbackData: string): Promise<void> {
    if (!this.checkScope() || !this.attached || this.reading) { return; }
    if (this.rejectDuringStop()) { return; }
    const transaction = this.callbacks.begin(choiceID, messageUIID, callbackData, undefined, this.originalChatID);
    if (!transaction) { return; }
    const payload = this.callbacks.requestPayload(transaction);
    if (!payload) { return; }
    this.pendingChoices.set(choiceID, transaction);
    const conversation = this.conversation;
    const presentation = this.presentation;
    this.feedback = '';
    this.changed();
    try {
      const receipt = await this.service.triggerAgentCallback(JSON.stringify(payload));
      if (!this.accepts(conversation) || !this.attached || presentation !== this.presentation ||
        this.pendingChoices.get(choiceID) !== transaction) { return; }
      const outcome = this.callbacks.applyEnvelope(receipt, transaction);
      if (outcome.kind === 'followUp' && outcome.payload) {
        this.revision++;
        this.launch(outcome.payload, '');
      } else if (outcome.kind === 'feedbackOnly') {
        this.revision++;
        this.feedback = '该选择已经处理。';
      } else if (outcome.kind === 'businessFailure') {
        this.feedback = outcome.message || '选择未被接受，请重试。';
      }
    } catch {
      if (this.accepts(conversation) && this.pendingChoices.get(choiceID) === transaction) {
        this.callbacks.cancel(transaction);
        this.feedback = '选择提交失败，请重试。';
      }
    } finally {
      if (this.pendingChoices.get(choiceID) === transaction) {
        this.pendingChoices.delete(choiceID);
        this.callbacks.cancel(transaction);
        this.changed();
      }
    }
  }

  /** 先撤销本地接收，再请求后台停止；失败时不声称后台任务已结束。 */
  async stop(): Promise<void> {
    if (!this.checkScope()) { return; }
    if (this.isStopping()) { return; }
    const session = this.sessionID;
    this.conversation++;
    const conversation = this.conversation;
    this.pendingStops.set(session, conversation);
    this.cancelLocal();
    this.reading = false;
    this.feedback = '本地接收已取消，正在请求停止后台任务。';
    this.changed();
    try {
      const stopped = await this.service.stopAgentSession(session);
      if (!this.isCurrentScope() || this.sessionID !== session) { return; }
      this.revision++;
      this.adapter.isProcessing = false;
      this.feedback = stopped ? '已停止后台任务。' : '当前没有可停止的后台任务。';
    } catch {
      if (!this.isCurrentScope() || this.sessionID !== session) { return; }
      this.feedback = '停止请求失败，本地接收已取消，后台任务可能仍在运行。';
    } finally {
      if (this.pendingStops.get(session) === conversation) {
        this.pendingStops.delete(session);
        if (this.isCurrentScope() && this.sessionID === session) { this.changed(); }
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
  private launch(payload: Record<string, Object>, userUIID: string): void {
    const context = this.adapter.registerRequest(this.newIdentity('run'), this.newIdentity('assistant'), userUIID);
    const request = new AgentConversationLiveRequest(context, this.conversation);
    this.live.set(context.runID, request);
    try {
      const handle = this.service.startAgentChatPayload(JSON.stringify(payload), (frame: SseEventChunk) => {
        this.receive(frame, request);
      });
      request.handle = handle;
      handle.completion.then((status: number): void => {
        if (!this.acceptsRequest(request)) { return; }
        if (status === 0) {
          this.feedback = '认证状态已变化，请重新打开会话。';
          this.adapter.failRequest(this.feedback, context);
        } else {
          this.showResult(this.adapter.finishRequest(context));
        }
        this.revision++;
        this.changed();
      }).catch((): void => {
        if (!this.acceptsRequest(request)) { return; }
        if (!request.failure) {
          this.feedback = '智能助手请求中断，请检查网络或服务端状态。';
          this.adapter.failRequest(this.feedback, context);
        }
        this.revision++;
        this.changed();
      }).finally((): void => {
        if (this.live.get(context.runID) === request) { this.live.delete(context.runID); }
      });
    } catch {
      this.showResult(this.adapter.failRequest('智能助手请求未能启动，请重试。', context));
      this.live.delete(context.runID);
    }
    this.changed();
  }

  /** 帧完整校验失败时让实际 Transport 终止本请求，不公开原始坏帧。 */
  private receive(frame: SseEventChunk, request: AgentConversationLiveRequest): void {
    if (!this.acceptsRequest(request)) { return; }
    request.channel = frame.controlHeader?.toLowerCase() === 'steering' ? 'steering' : request.channel;
    try {
      const result = this.adapter.apply(frame.event, frame.data, frame.controlHeader, request.context);
      if (result.kind === 'recoveryRequired') {
        request.failure = true;
        this.showResult(this.adapter.failRequest('会话内容身份发生变化，请重新打开会话记录。', request.context));
        throw new Error('AGENT_RECOVERY_REQUIRED');
      }
      this.showResult(result);
      if (result.isError) { request.failure = true; }
      if (!this.adapter.isRequestOpen(request.context) && request.channel !== 'steering') {
        this.adapter.isProcessing = false;
      }
      this.revision++;
      this.changed();
    } catch {
      if (!request.failure) {
        request.failure = true;
        this.showResult(this.adapter.failRequest('智能助手响应格式无效，已停止接收本次回复。', request.context));
      }
      this.revision++;
      this.changed();
      throw new Error('AGENT_EVENT_INVALID');
    }
  }

  /** 切会话撤销所有请求与回调，同时保持控制器对象和页面订阅稳定。 */
  private resetConversation(sessionID: string): void {
    this.conversation++;
    this.cancelLocal();
    this.adapter.invalidate(sessionID);
    this.adapter.messages = [];
    this.originalChatID = undefined;
    this.reading = false;
    this.feedback = '';
    this.revision++;
  }

  /** 先撤销归约归属再取消传输，避免取消 Promise 反向写入新会话。 */
  private cancelLocal(): void {
    this.adapter.cancelRequests();
    this.pendingChoices.forEach((transaction: AgentConversationCallbackTransaction) => this.callbacks.cancel(transaction));
    this.pendingChoices.clear();
    this.live.forEach((request: AgentConversationLiveRequest) => { request.handle?.cancel(); });
    this.live.clear();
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
