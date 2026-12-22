import { AgentHistoryRecovery } from './AgentHistoryRecovery';
import { AgentHistoryProtocol, AgentHistoryTurn } from './AgentHistoryProtocol';
import {
  AgentConversationCodec,
  AgentConversationAttachment,
  AgentConversationChoice,
  AgentConversationHistory,
  AgentConversationMessage,
  AgentConversationTool,
  AgentConversationValidatedEvent
} from './AgentConversationModel';

/** 单次 HTTP 请求的不可变归属；请求序号独立于回调事务的撤销代次。 */
export interface AgentConversationRunContext {
  scopeID: string;
  runID: string;
  sessionID: string;
  assistantUIID: string;
  channel: string;
  generation: number;
}

/** 归约结果只描述页面应处理的反馈，不将网络或界面副作用带入模型。 */
export interface AgentConversationApplyResult {
  kind: string;
  message?: string;
  isError?: boolean;
  historyFeedback?: string;
}

/** 只在当前展示周期中保留的秘密正文；不属于普通消息或历史快照。 */
export interface AgentConversationProtectedDelivery {
  id: string;
  content: string;
}

/** 历史读取独立于 SSE 请求，读取序号与撤销代次共同阻止旧详情覆盖新状态。 */
export interface AgentConversationHistoryContext {
  scopeID: string;
  sessionID: string;
  generation: number;
  sequence: number;
}

/** 请求私有状态只保存消息归属，不创建第二份消息投影。 */
class AgentConversationRequestState {
  context: AgentConversationRunContext;
  userUIID: string;
  protectedGeneration: number;
  channel: string = 'pending';
  clientID: string = '';
  selectionID: string = '';
  controlCandidate: boolean = false;
  started: boolean = false;
  open: boolean = true;
  cancelled: boolean = false;
  currentAssistantID: string;
  ownedAssistantIDs: Set<string> = new Set<string>();
  toolOwners: Map<string, string> = new Map<string, string>();

  /** 复制外部上下文，防止调用方改写已登记的请求身份。 */
  constructor(context: AgentConversationRunContext, userUIID: string, protectedGeneration: number) {
    this.context = {
      scopeID: context.scopeID, runID: context.runID, sessionID: context.sessionID,
      assistantUIID: context.assistantUIID, channel: context.channel, generation: context.generation
    };
    this.userUIID = userUIID;
    this.protectedGeneration = protectedGeneration;
    this.currentAssistantID = context.assistantUIID;
  }
}

/** 无网络与界面依赖的会话归约器；全部普通内容只存在 messages 数组中。 */
export class AgentConversationAdapter {
  messages: AgentConversationMessage[];
  protectedDeliveries: AgentConversationProtectedDelivery[] = [];
  isProcessing: boolean = false;
  activeRun: AgentConversationRunContext | undefined = undefined;
  private scopeID: string;
  private sessionID: string;
  private generation: number = 0;
  private nextRequestOrder: number = 0;
  private nextLocalIdentity: number = 0;
  private historySequence: number = 0;
  private histories: Map<string, AgentHistoryRecovery> = new Map<string, AgentHistoryRecovery>();
  private protectedGeneration: number = 0;
  private protectedPresentationActive: boolean = false;
  private requests: Map<string, AgentConversationRequestState> = new Map<string, AgentConversationRequestState>();
  private steeringUsers: Map<string, string> = new Map<string, string>();
  private unconfirmed: Set<string> = new Set<string>();
  private clock: () => number;

  /** 绑定认证作用域、会话及唯一规范消息数组，时钟可注入以复现事件顺序。 */
  constructor(
    scopeID: string, sessionID: string, messages: AgentConversationMessage[] = [],
    clock: () => number = Date.now
  ) {
    this.scopeID = scopeID;
    this.sessionID = sessionID;
    this.messages = messages;
    this.clock = clock;
  }

  /** 返回当前认证作用域，供独立回调模块核对来源。 */
  getScopeID(): string { return this.scopeID; }

  /** 返回后端 start 可能规范化后的会话身份。 */
  getSessionID(): string { return this.sessionID; }

  /** 返回回调事务撤销代次；普通发送与同会话历史刷新不改变它。 */
  getGeneration(): number { return this.generation; }

  /** 明确替换全部运行前先验证助手身份，再退役旧展示；独立回调及保护展示资格保持不变。 */
  beginRun(runID: string, assistantUIID: string, userUIID: string = ''): AgentConversationRunContext {
    this.requireAvailableAssistant(assistantUIID);
    this.requests.forEach((state: AgentConversationRequestState) => { this.retireRequest(state); });
    this.requests.clear();
    return this.registerRequest(runID, assistantUIID, userUIID);
  }

  /** 登记独立请求；同名替换只退役原请求展示，开放请求的助手身份仍不能复用。 */
  registerRequest(runID: string, assistantUIID: string, userUIID: string = ''): AgentConversationRunContext {
    this.requireAvailableAssistant(assistantUIID);
    const previous = this.requests.get(runID);
    if (previous) { this.retireRequest(previous); }
    const context: AgentConversationRunContext = {
      scopeID: this.scopeID, runID: runID, sessionID: this.sessionID,
      assistantUIID: assistantUIID, channel: 'main', generation: this.nextRequestOrder++
    };
    if (userUIID.length > 0) { this.unconfirmed.add(userUIID); }
    this.requests.set(runID, new AgentConversationRequestState(context, userUIID, this.protectedGeneration));
    this.activeRun = context;
    return context;
  }

  /** 身份预检必须先于退役或清空登记，不能通过替换运行抢占另一个开放助手。 */
  private requireAvailableAssistant(assistantUIID: string): void {
    let identityInUse = false;
    this.requests.forEach((state: AgentConversationRequestState) => {
      if (state.open && (state.context.assistantUIID === assistantUIID ||
        state.currentAssistantID === assistantUIID || state.ownedAssistantIDs.has(assistantUIID))) {
        identityInUse = true;
      }
    });
    if (identityInUse) { throw new Error('AGENT_ASSISTANT_IDENTITY_IN_USE'); }
  }

  /** 核对全部发起时身份；服务端规范化会话名不会撤销已经登记的请求。 */
  isCurrent(context: AgentConversationRunContext): boolean {
    const state = this.requests.get(context.runID);
    if (!state || state.cancelled || context.scopeID !== this.scopeID || context.channel !== 'main') { return false; }
    const saved = state.context;
    return saved.scopeID === context.scopeID && saved.runID === context.runID &&
      saved.sessionID === context.sessionID && saved.assistantUIID === context.assistantUIID &&
      saved.channel === context.channel && saved.generation === context.generation;
  }

  /** 已登记的请求只在明确终态、失败或取消前接收事件。 */
  isRequestOpen(context: AgentConversationRunContext): boolean {
    if (!this.isCurrent(context)) { return false; }
    return this.requests.get(context.runID)?.open === true;
  }

  /** 忙碌状态来自所有请求，某一 ACK 结束不能结束另一条主流。 */
  get hasOpenRequests(): boolean {
    let open = false;
    this.requests.forEach((state: AgentConversationRequestState) => { if (state.open) { open = true; } });
    return open;
  }

  /** 返回本请求当前助手，供页面与测试读取，不猜测最后一条消息。 */
  currentMessage(context: AgentConversationRunContext): AgentConversationMessage | undefined {
    if (!this.isCurrent(context)) { return undefined; }
    const state = this.requests.get(context.runID);
    if (!state) { return undefined; }
    return this.messages.find((message: AgentConversationMessage) => message.uiId === state.currentAssistantID);
  }

  /** 关闭开放请求并明确取消尚在运行的本地条目，保留正文及已有工具终态。 */
  cancelRequests(): void {
    this.requests.forEach((state: AgentConversationRequestState) => { this.retireRequest(state); });
    this.generation++;
    this.isProcessing = false;
    this.protectedDeliveries = [];
    this.protectedGeneration++;
  }

  /** 仅退役指定请求拥有的活动消息与工具，不重写正文、历史或已经完成的结果。 */
  private retireRequest(state: AgentConversationRequestState): void {
    state.cancelled = true;
    if (!state.open) { return; }
    state.open = false;
    for (let i = 0; i < this.messages.length; i++) {
      const message = this.messages[i];
      if (!state.ownedAssistantIDs.has(message.uiId)) { continue; }
      if (message.status === 'streaming') { message.status = 'cancelled'; }
      if (message.thinking !== undefined && message.thinking !== null) { message.thinking = false; }
      for (let j = 0; j < message.tools.length; j++) {
        if (message.tools[j].status === 'running') { message.tools[j].status = 'cancelled'; }
      }
    }
  }

  /** 撤销所有登记和回调代次；迟到事件、历史及快照不能借新会话身份生效。 */
  invalidate(sessionID?: string): void {
    this.requests.clear();
    this.steeringUsers.clear();
    this.unconfirmed.clear();
    this.activeRun = undefined;
    this.generation++;
    this.isProcessing = false;
    this.protectedDeliveries = [];
    this.protectedGeneration++;
    if (sessionID !== undefined) { this.sessionID = sessionID; } else { this.histories.clear(); }
  }

  /** 展示资格改变时换代；离页或后台清秘密，隐藏期登记的请求也不能借重新开放取得资格。 */
  setProtectedPresentationActive(active: boolean): void {
    if (active !== this.protectedPresentationActive) { this.protectedGeneration++; }
    if (!active) {
      this.protectedDeliveries = [];
    }
    this.protectedPresentationActive = active;
  }

  /** 先验证完整业务事件，再进行路由或修改；坏事件不会留下半次状态变化。 */
  apply(
    eventName: string, data: string, controlHeader: string | undefined,
    context: AgentConversationRunContext
  ): AgentConversationApplyResult {
    if (!this.isRequestOpen(context)) { return this.result('ignored'); }
    const state = this.requests.get(context.runID);
    if (!state) { return this.result('ignored'); }
    const channel = controlHeader?.toLowerCase() === 'steering' ? 'steering' :
      (state.channel === 'pending' ? 'main' : state.channel);
    const raw = data.trim();
    if (raw === '[DONE]') {
      if (state.clientID && !state.started) return this.result('recoveryRequired');
      state.channel = channel;
      this.close(state, false);
      return this.result('ignored');
    }
    if (raw.length === 0) { return this.result('ignored'); }
    const parsed = JSON.parse(data) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      throw new Error('AGENT_INVALID_EVENT');
    }
    const object = parsed as Record<string, Object>;
    const suppliedType = object['type'];
    if (suppliedType !== undefined && typeof suppliedType !== 'string') {
      throw new Error('AGENT_INVALID_EVENT');
    }
    const named = eventName.toLowerCase();
    const type = named === 'interaction-protected' ? named :
      (typeof suppliedType === 'string' ? suppliedType : named).toLowerCase();
    if (!['start', 'delta', 'tool', 'thinking', 'attachment', 'choice', 'message_update',
      'steering', 'done', 'error', 'interaction-protected'].includes(type)) {
      return this.result('ignored');
    }
    const control = state.controlCandidate && type === 'start' && object['turn'] === undefined &&
      (channel === 'steering' || controlHeader?.toLowerCase() === 'secret-confirmation');
    if (state.clientID && ((!state.started && !['start', 'error', 'interaction-protected'].includes(type)) ||
      (type === 'start' && (state.started || object['session_id'] !== this.sessionID)))) return this.result('recoveryRequired');
    const validated = AgentConversationCodec.validateEvent(type, object, state.clientID.length > 0 && !control);
    if (validated.turn && !this.bindEvent(validated.turn, state, channel, object, validated.steeringMessage)) {
      return this.result('recoveryRequired');
    }
    if (control && state.clientID) {
      this.history?.finish(state.clientID);
      const index = this.messages.findIndex(row => row.uiId === state.userUIID);
      if (index >= 0) this.messages.splice(index, 1);
      this.unconfirmed.delete(state.userUIID);
      state.clientID = '';
    }
    if (type === 'start') state.started = true;
    // 只有尚未成为主流、从未拥有或预存普通助手的控制请求，才能按 ACK 协议消费显式终态。
    const acknowledgement = channel === 'steering' && state.channel !== 'main' &&
      state.ownedAssistantIDs.size === 0 && !this.messages.some((message: AgentConversationMessage) =>
      message.role === 'assistant' && message.uiId === state.currentAssistantID);
    if ((type === 'done' || type === 'error') && object['assistant_message_id'] !== undefined &&
      !acknowledgement) {
      const wireID = this.identity(object['assistant_message_id']);
      const target = this.messages.find((message: AgentConversationMessage) => message.id === wireID);
      if (wireID === undefined || !target || target.role !== 'assistant' || (target.uiId !== state.currentAssistantID &&
        !state.ownedAssistantIDs.has(target.uiId))) { return this.result('recoveryRequired'); }
    }
    if (type === 'start' && channel !== 'steering') {
      const wireID = this.identity(object['assistant_message_id']);
      if (wireID !== undefined && !this.bindAssistant(wireID, state)) {
        return this.result('recoveryRequired');
      }
    }
    state.channel = channel;
    if (type === 'interaction-protected') {
      const content = this.text(object['content']) ?? this.text(object['message']);
      if (this.protectedPresentationActive && state.protectedGeneration === this.protectedGeneration &&
        content !== undefined && content.length > 0) {
        this.protectedDeliveries.push({ id: this.localIdentity('protected'), content: content });
        return this.result('applied');
      }
      return this.result('ignored');
    }
    if (state.channel === 'steering') { return this.applyAcknowledgement(type, object, state); }
    switch (type) {
      case 'start': {
        const session = this.identity(object['session_id']);
        if (session !== undefined) { this.sessionID = session; }
        return this.result('applied');
      }
      case 'message_update': {
        const target = object['target_message'] as Record<string, Object>;
        const index = this.messages.findIndex((message: AgentConversationMessage) => message.id === target['id']);
        if (index < 0) { return this.result('recoveryRequired'); }
        this.messages[index] = AgentConversationCodec.replacement(target, this.messages[index]);
        return this.result('applied');
      }
      case 'steering':
        if (object['status'] !== 'applied') { return this.result('ignored'); }
        if (!validated.steeringMessage) { throw new Error('AGENT_INVALID_EVENT'); }
        return this.applySteering(object, validated.steeringMessage, state);
      case 'done': {
        const content = this.identity(object['message']) ?? this.identity(object['content']);
        // 显式空终态也要登记预存助手归属；旧协议无身份且无正文时仍不创建占位。
        if (object['assistant_message_id'] !== undefined || content !== undefined) {
          const index = this.currentIndex(object, state);
          if (content !== undefined && index >= 0 && this.messages[index].content.length === 0) {
            this.appendText(content, this.messages[index]);
          }
        }
        this.close(state, false);
        return this.result('applied');
      }
      case 'error': {
        const message = this.errorText(object);
        const index = this.currentIndex(object, state);
        if (index >= 0 && this.messages[index].content.length === 0) {
          this.appendText(message, this.messages[index]);
        }
        this.close(state, true);
        return this.feedback(message, true);
      }
      default: return this.applyDisplay(type, object, validated, state);
    }
  }

  /** HTTP EOF 不等于业务完成；没有明确终态时保留部分正文并报告连接中断。 */
  finishRequest(context: AgentConversationRunContext): AgentConversationApplyResult {
    return this.failRequest('智能助手连接中断，请重新打开会话记录。', context);
  }

  /** 网络或解码失败只结束本请求拥有的助手，不影响其他并行请求。 */
  failRequest(message: string, context: AgentConversationRunContext): AgentConversationApplyResult {
    if (!this.isRequestOpen(context)) { return this.result('ignored'); }
    const state = this.requests.get(context.runID);
    if (!state) { return this.result('ignored'); }
    this.close(state, true);
    return this.feedback(message, true);
  }

  /** 同会话历史恢复保持本地行身份；后台尚未落盘的空历史不能清除当前消息。 */
  replaceHistory(history: AgentConversationHistory, context: AgentConversationRunContext): AgentConversationApplyResult {
    if (!this.isCurrent(context)) { return this.result('ignored'); }
    return this.applyHistory(history);
  }

  /** 读取历史不创建开放流，也不改变 callback 的撤销代次。 */
  beginHistoryRead(): AgentConversationHistoryContext {
    return { scopeID: this.scopeID, sessionID: this.sessionID,
      generation: this.generation, sequence: ++this.historySequence };
  }

  /** 仅最后一次、原会话原代次的读取可恢复状态，停止和切换后迟到结果无效。 */
  restoreHistory(history: AgentConversationHistory, context: AgentConversationHistoryContext,
    serverOnly: boolean = false): AgentConversationApplyResult {
    if (context.scopeID !== this.scopeID || context.sessionID !== this.sessionID ||
      context.generation !== this.generation || context.sequence !== this.historySequence) {
      return this.result('ignored');
    }
    return this.applyHistory(history, serverOnly);
  }

  /** 当前认证下只暴露已校验实例的回执状态。 */
  get history(): AgentHistoryRecovery | undefined { return this.histories.get(this.sessionID); }

  /** 即使尚无气泡，未确认的选择反馈也需要保留可切回的会话。 */
  pendingSessions(): string[] {
    const sessions: string[] = [];
    this.histories.forEach((state: AgentHistoryRecovery, id: string): void => {
      if (state.hasPending && id !== this.sessionID) sessions.push(id);
    });
    return sessions;
  }

  /** 删除会话时移除版本与待查身份。 */
  forgetHistory(id: string): void { this.histories.delete(id); }

  /** 只在完整校验后采用服务端证明的别名，保留已登记首发归属。 */
  prepareHistory(history: AgentConversationHistory): boolean {
    if (this.history || !history.historyMeta || history.historyMeta.receipts.length !== 0) return false;
    return this.applyHistory(history).kind === 'applied';
  }

  /** 同一个请求只绑定一次，选择续流不另造用户气泡。 */
  beginTurn(context: AgentConversationRunContext, id: string, control: boolean, selection: string = '',
    resumeChoice: boolean = false): void {
    const state = this.requests.get(context.runID);
    const history = this.history;
    if (!history || !state || !this.isRequestOpen(context) || state.clientID) throw new Error('轮次归属无效');
    const user = this.messages.find((row: AgentConversationMessage): boolean => row.uiId === state.userUIID && row.role === 'user');
    if (state.userUIID && (!user || selection)) throw new Error('用户输入归属无效');
    if (resumeChoice) {
      if (control || state.userUIID || !history.isUnbound(id)) throw new Error('无法恢复该按钮操作');
    } else history.begin(id);
    if (user) user.localTurnID = id;
    state.clientID = id;
    state.controlCandidate = control;
    state.selectionID = selection;
  }

  /** 完整快照原子替换，未知、已准入或版本冲突时保留原分支。 */
  private restoreVersioned(history: AgentConversationHistory, serverOnly: boolean): AgentConversationApplyResult {
    const meta = history.historyMeta;
    const session = history.session_id;
    if (!meta || (session !== this.sessionID && (history.client_session_id !== this.sessionID || this.history ||
      this.histories.has(session)))) return this.result('recoveryRequired');
    let state = this.histories.get(session) ?? new AgentHistoryRecovery(meta);
    const same = meta.epoch === state.epoch;
    if (!same) {
      if (!serverOnly) return { kind: 'recoveryRequired', historyFeedback: 'epoch_conflict' };
      state = new AgentHistoryRecovery(meta);
    }
    if (AgentHistoryProtocol.older(meta.revision, state.revision)) return this.result('ignored');
    const digest = state.fingerprint(history.messages);
    if (state.conflicts(meta.revision, digest)) return { kind: 'recoveryRequired', historyFeedback: 'revision_conflict' };
    const projection = state.merge(meta, history.messages, same ? this.messages : [], this.pendingRows(), serverOnly, digest);
    if (!projection) return this.result('recoveryRequired');
    this.messages = projection.messages;
    this.unconfirmed = projection.pending;
    this.isProcessing = history.is_processing;
    this.sessionID = session;
    this.histories.set(session, state);
    if (!serverOnly && meta.receipts.some(item => !item.serverID)) return { kind: 'applied', historyFeedback: 'receipt_unknown' };
    return this.result('applied');
  }

  /** 返回本地独有的行引用，用于会话切换时转移归属，绝不复制消息正文。 */
  pendingRows(): AgentConversationMessage[] {
    return this.messages.filter((row: AgentConversationMessage) => this.unconfirmed.has(row.uiId));
  }

  /** 重新打开同一认证作用域内的会话时取回未确认行。 */
  resumePending(rows: AgentConversationMessage[]): void {
    this.messages = rows;
    rows.forEach((row: AgentConversationMessage) => { this.unconfirmed.add(row.uiId); });
  }

  /** 旧服务没有轮次回执。仅相同消息 ID 接受完整替换，缺席的本地行单独保留。 */
  private applyHistory(history: AgentConversationHistory, serverOnly: boolean = false): AgentConversationApplyResult {
    if (history.historyMeta) return this.restoreVersioned(history, serverOnly);
    if (this.history || history.session_id !== this.sessionID) { return this.result('recoveryRequired'); }
    if (!serverOnly && (history.is_processing || this.unconfirmed.size > 0) && history.messages.length === 0) {
      this.isProcessing = history.is_processing;
      return this.result('applied');
    }
    const previous = new Map<string, AgentConversationMessage>();
    for (let i = 0; i < this.messages.length; i++) {
      const row = this.messages[i];
      if (previous.has(row.id)) { return this.result('recoveryRequired'); }
      previous.set(row.id, row);
    }
    const restored: AgentConversationMessage[] = [];
    const seen = new Set<string>();
    const uiIDs = new Set<string>();
    for (let i = 0; i < history.messages.length; i++) {
      const message = AgentConversationCodec.cloneMessage(history.messages[i]);
      const existing = previous.get(message.id);
      if (existing) {
        if (existing.role !== message.role) { return this.result('recoveryRequired'); }
        message.uiId = existing.uiId;
      }
      if (seen.has(message.id) || uiIDs.has(message.uiId)) { return this.result('recoveryRequired'); }
      seen.add(message.id);
      uiIDs.add(message.uiId);
      restored.push(message);
    }
    const pending = new Set<string>();
    if (!serverOnly) {
      for (let i = 0; i < this.messages.length; i++) {
        const local = this.messages[i];
        if (!this.unconfirmed.has(local.uiId) || seen.has(local.id)) { continue; }
        if (uiIDs.has(local.uiId)) { return this.result('recoveryRequired'); }
        uiIDs.add(local.uiId);
        pending.add(local.uiId);
        restored.push(local);
      }
    }
    this.messages = restored;
    this.unconfirmed = pending;
    this.isProcessing = history.is_processing;
    if (pending.size > 0) return { kind: 'applied', historyFeedback: 'legacy_confirmation_unavailable' };
    return this.result('applied');
  }

  /** 只保存普通规范消息，UI 身份和独立秘密交付区从不进入持久化内容。 */
  snapshot(context: AgentConversationRunContext): string | undefined {
    if (!this.isCurrent(context) || this.sessionID.length === 0) { return undefined; }
    const firstUser = this.messages.find((message: AgentConversationMessage) =>
      message.role === 'user' && message.content.length > 0);
    const title = firstUser ? firstUser.content.substring(0, 40) : '新会话';
    const payload: Record<string, Object> = {};
    payload['title'] = title;
    payload['messages'] = AgentConversationCodec.encodeMessages(this.messages);
    return JSON.stringify(payload);
  }

  /** ACK 严格按真实响应控制头消费，不生成助手，也不关闭仍在运行的主流。 */
  private applyAcknowledgement(
    type: string, object: Record<string, Object>, state: AgentConversationRequestState
  ): AgentConversationApplyResult {
    switch (type) {
      case 'start': return this.result('applied');
      case 'steering': {
        const id = this.identity(object['message_id']);
        if (object['status'] === 'queued' && id !== undefined && state.userUIID.length > 0) {
          this.mergeQueuedUser(id, state.userUIID);
          return this.feedback('已将追问补充传达给正在执行的智能助手。', false);
        }
        return this.result('ignored');
      }
      case 'done':
        state.open = false;
        return this.result('applied');
      case 'error':
        state.open = false;
        return this.feedback(this.errorText(object), true);
      default: return this.result('ignored');
    }
  }

  /** 首帧按请求绑定，主流中的补充消息另按输入身份绑定，允许应用点先于 ACK。 */
  private bindEvent(turn: AgentHistoryTurn, state: AgentConversationRequestState, channel: string,
    value: Record<string, Object>, steering?: AgentConversationMessage): boolean {
    const id = turn.receipt.clientID;
    const history = this.history;
    const applied = value['status'] === 'applied';
    if (!history || history.epoch !== turn.epoch || (applied ? state.clientID === id : state.clientID !== id)) return false;
    const user = this.messages.find(row => row.localTurnID === id && row.role === 'user');
    const key = this.identity(value['message_id']);
    if (key && (!user || applied === (channel === 'steering') ||
      (this.steeringUsers.has(key) && this.steeringUsers.get(key) !== user.uiId) ||
      (user.steering_message_id && user.steering_message_id !== key))) return false;
    const input = turn.inputID;
    const assistant = this.identity(value['assistant_message_id']);
    if (input) {
      if (assistant === input) return false;
      if (user) {
        if (this.messages.some(row => row.id === input && row !== user)) return false;
      } else if (applied || input !== state.selectionID || this.messages.some(row => row.id === input && row.role !== 'user')) return false;
    }
    if (applied) {
      const next = this.identity(value['continuation_message_id']);
      if (!user || !steering || !next || next === steering.id || this.messages.some(row => row.id === next || row.uiId === next ||
        (row.id === steering.id && row !== user)) || (assistant && !this.messages.some(row =>
        row.id === assistant && row.uiId === state.currentAssistantID && row.role === 'assistant'))) return false;
    } else if (assistant && this.messages.some(row => row.id === assistant && row.uiId !== state.currentAssistantID)) return false;
    if (!history.bind(turn.receipt, turn.revision)) return false;
    if (steering && applied) steering.localTurnID = id;
    if (!applied && input && user) user.id = input;
    return true;
  }

  /** start 只绑定本请求助手，不能抢占历史或另一条主流已经拥有的气泡。 */
  private bindAssistant(wireID: string, state: AgentConversationRequestState): boolean {
    const existing = this.messages.findIndex((message: AgentConversationMessage) => message.id === wireID);
    if (existing >= 0) {
      const uiID = this.messages[existing].uiId;
      if (uiID !== state.currentAssistantID && !state.ownedAssistantIDs.has(uiID)) { return false; }
      state.ownedAssistantIDs.add(uiID);
      return true;
    }
    const current = this.messages.findIndex((message: AgentConversationMessage) => message.uiId === state.currentAssistantID);
    if (current >= 0) {
      this.messages[current].id = wireID;
      if (state.clientID) this.messages[current].localTurnID = state.clientID;
    } else {
      const message = this.assistant(state.currentAssistantID, this.clock());
      message.id = wireID;
      if (state.clientID) message.localTurnID = state.clientID;
      this.messages.push(message);
      this.unconfirmed.add(message.uiId);
    }
    state.ownedAssistantIDs.add(state.currentAssistantID);
    return true;
  }

  /** 显式助手身份必须属于本请求；只有旧协议省略身份时才能使用当前助手。 */
  private currentIndex(object: Record<string, Object>, state: AgentConversationRequestState): number {
    const wireID = this.identity(object['assistant_message_id']);
    if (wireID !== undefined) {
      const index = this.messages.findIndex((message: AgentConversationMessage) => message.id === wireID);
      if (index < 0 || (this.messages[index].uiId !== state.currentAssistantID &&
        !state.ownedAssistantIDs.has(this.messages[index].uiId))) { return -1; }
      state.ownedAssistantIDs.add(this.messages[index].uiId);
      return index;
    }
    const index = this.messages.findIndex((message: AgentConversationMessage) => message.uiId === state.currentAssistantID);
    if (index >= 0) {
      state.ownedAssistantIDs.add(this.messages[index].uiId);
      return index;
    }
    const message = this.assistant(state.currentAssistantID, this.clock());
    if (state.clientID) message.localTurnID = state.clientID;
    this.messages.push(message);
    this.unconfirmed.add(state.currentAssistantID);
    state.ownedAssistantIDs.add(state.currentAssistantID);
    return this.messages.length - 1;
  }

  /** 正文、工具、思考、附件及选择均在唯一消息模型上按抵达顺序归约。 */
  private applyDisplay(
    type: string, object: Record<string, Object>, validated: AgentConversationValidatedEvent,
    state: AgentConversationRequestState
  ): AgentConversationApplyResult {
    const toolID = this.identity(object['tool_id']) ?? this.identity(object['tool_call_id']) ?? this.identity(object['id']);
    let index = -1;
    if (type === 'tool' && object['assistant_message_id'] === undefined && toolID !== undefined) {
      const owner = state.toolOwners.get(toolID);
      if (owner !== undefined) {
        index = this.messages.findIndex((message: AgentConversationMessage) => message.uiId === owner);
      }
    }
    if (index < 0) { index = this.currentIndex(object, state); }
    if (index < 0) { return this.result('recoveryRequired'); }
    const message = this.messages[index];
    switch (type) {
      case 'thinking':
        message.thinking = object['status'] === 'running';
        if (message.thinking) {
          const startedAt = this.number(object['started_at']);
          message.thinking_started_at = startedAt;
          message.thinking_elapsed_ms = 0;
        } else {
          message.thinking_elapsed_ms = this.number(object['elapsed_ms']) ?? message.thinking_elapsed_ms ?? 0;
        }
        break;
      case 'delta':
        this.finishLegacyTools(message);
        this.appendText(this.text(object['content']) ?? this.text(object['delta']) ?? this.text(object['text']) ?? '', message);
        break;
      case 'tool':
        this.applyTool(object, toolID, message, state);
        break;
      case 'attachment': {
        const attachment = validated.attachment;
        if (!attachment) { return this.result('recoveryRequired'); }
        const old = message.attachments.findIndex((item: AgentConversationAttachment) => item.url === attachment.url);
        if (old >= 0) { message.attachments[old] = attachment; }
        else { message.attachments.push(attachment); }
        break;
      }
      case 'choice': {
        const choice = validated.choice;
        if (!choice) { return this.result('recoveryRequired'); }
        if (choice.status === undefined) { choice.status = 'pending'; }
        const old = message.choices.findIndex((item: AgentConversationChoice) => item.id === choice.id);
        if (old >= 0) { message.choices[old] = choice; }
        else { message.choices.push(choice); }
        break;
      }
      default: break;
    }
    return this.result('applied');
  }

  /** 结构化工具按请求内身份更新，重复 running 不能复活 done/error。 */
  private applyTool(
    object: Record<string, Object>, toolID: string | undefined,
    message: AgentConversationMessage, state: AgentConversationRequestState
  ): void {
    const status = this.text(object['status']) ?? 'running';
    const name = this.identity(object['tool_name']);
    const text = (this.text(object['message']) ?? name ?? '调用工具').replace(/^=>\s*/, '').trim();
    if (toolID !== undefined) {
      const normalized = status === 'done' || status === 'error' ? status : 'running';
      const old = message.tools.findIndex((tool: AgentConversationTool) => tool.id === toolID);
      if (old >= 0) {
        if (message.tools[old].status === 'running') { message.tools[old].status = normalized; }
        if (message.tools[old].message.length === 0) { message.tools[old].message = text; }
      } else {
        const tool: AgentConversationTool = { id: toolID, message: text, structured: true, status: normalized };
        if (name !== undefined) { tool.tool_name = name; }
        message.tools.push(tool);
        message.segments.push({ type: 'tool', toolIndex: message.tools.length - 1 });
      }
      state.toolOwners.set(toolID, message.uiId);
    } else if (status !== 'done' && status !== 'error' && text.length > 0) {
      this.finishLegacyTools(message);
      const tool: AgentConversationTool = {
        id: this.localIdentity('tool'), message: text, structured: false, status: 'running'
      };
      if (name !== undefined) { tool.tool_name = name; }
      message.tools.push(tool);
      message.segments.push({ type: 'tool', toolIndex: message.tools.length - 1 });
    }
  }

  /** 主流 applied 将用户回显放到应用点，continuation 后的迟到工具仍归旧助手。 */
  private applySteering(
    object: Record<string, Object>, user: AgentConversationMessage, state: AgentConversationRequestState
  ): AgentConversationApplyResult {
    const steeringID = this.identity(object['message_id']);
    const continuation = this.identity(object['continuation_message_id']);
    if (steeringID === undefined || continuation === undefined) { return this.result('recoveryRequired'); }
    if (this.messages.some((message: AgentConversationMessage) => message.id === continuation)) {
      return this.result('ignored');
    }
    const old = this.currentIndex(object, state);
    if (old < 0) { return this.result('recoveryRequired'); }
    const oldID = this.messages[old].uiId;
    if (this.messages[old].status !== 'error') { this.messages[old].status = 'done'; }
    user.steering_message_id = steeringID;
    const pendingID = user.localTurnID ? this.messages.find(row => row.localTurnID === user.localTurnID && row.role === 'user')?.uiId :
      this.steeringUsers.get(steeringID);
    if (pendingID !== undefined) {
      const local = this.messages.findIndex((message: AgentConversationMessage) => message.uiId === pendingID);
      if (local >= 0) {
        user.uiId = this.messages[local].uiId;
        this.messages.splice(local, 1);
      }
    }
    this.steeringUsers.set(steeringID, user.uiId);
    const relocated = this.messages.findIndex((message: AgentConversationMessage) => message.uiId === oldID);
    if (relocated < 0) { return this.result('recoveryRequired'); }
    const timestamp = this.number(object['createdAt']) ?? this.clock();
    const next = this.assistant(continuation, timestamp);
    if (user.localTurnID) next.localTurnID = user.localTurnID;
    this.messages.splice(relocated + 1, 0, user, next);
    this.unconfirmed.add(user.uiId);
    this.unconfirmed.add(continuation);
    state.currentAssistantID = continuation;
    state.ownedAssistantIDs.add(continuation);
    return this.feedback('智能助手已接收你的实时补充指令。', false);
  }

  /** queued 与 applied 任意先后均只按稳定消息身份合并，不猜测相同正文。 */
  private mergeQueuedUser(id: string, userID: string): void {
    const existing = this.messages.findIndex((message: AgentConversationMessage) => message.steering_message_id === id);
    if (existing >= 0) {
      if (this.messages[existing].uiId !== userID) {
        const pending = this.messages.findIndex((message: AgentConversationMessage) => message.uiId === userID);
        if (pending >= 0) {
          this.unconfirmed.delete(this.messages[existing].uiId);
          this.messages[existing].uiId = userID;
          this.messages.splice(pending, 1);
        }
      }
    } else {
      const pending = this.messages.findIndex((message: AgentConversationMessage) => message.uiId === userID);
      if (pending >= 0) { this.messages[pending].steering_message_id = id; }
    }
    this.steeringUsers.set(id, userID);
  }

  /** 终态只收口本请求拥有的助手，未收到结束的结构化工具明确标记失败。 */
  private close(state: AgentConversationRequestState, failed: boolean): void {
    state.open = false;
    for (let i = 0; i < this.messages.length; i++) {
      const message = this.messages[i];
      if (!state.ownedAssistantIDs.has(message.uiId)) { continue; }
      if (message.thinking !== undefined && message.thinking !== null) { message.thinking = false; }
      if (message.status === 'streaming') { message.status = failed ? 'error' : 'done'; }
      for (let j = 0; j < message.tools.length; j++) {
        const tool = message.tools[j];
        if (tool.status === 'running') { tool.status = failed || tool.structured === true ? 'error' : 'done'; }
      }
    }
  }

  /** 旧无身份工具在下一条正文或工具抵达时结束，避免无限展示执行中。 */
  private finishLegacyTools(message: AgentConversationMessage): void {
    for (let i = 0; i < message.tools.length; i++) {
      const tool = message.tools[i];
      if (tool.structured !== true && tool.status === 'running') { tool.status = 'done'; }
    }
  }

  /** 创建仅在已确认主流中使用的稳定助手占位。 */
  private assistant(id: string, createdAt: number): AgentConversationMessage {
    return {
      id: id, uiId: id, role: 'assistant', createdAt: createdAt, content: '', status: 'streaming',
      tools: [], segments: [], attachments: [], choices: []
    };
  }

  /** 正文与有序片段同步追加，工具两侧的文本不会被合并重排。 */
  private appendText(text: string, message: AgentConversationMessage): void {
    if (text.length === 0) { return; }
    message.content += text;
    const last = message.segments[message.segments.length - 1];
    if (last && last.type === 'text') { last.content = (last.content ?? '') + text; }
    else { message.segments.push({ type: 'text', content: text }); }
  }

  /** 提取正文时保留空白，避免将合法空串替换为后续别名。 */
  private text(value: Object | undefined): string | undefined {
    return typeof value === 'string' ? value : undefined;
  }

  /** 标识只拒绝空白值，正文的读取不使用此规则。 */
  private identity(value: Object | undefined): string | undefined {
    const text = this.text(value);
    return text !== undefined && text.trim().length > 0 ? text : undefined;
  }

  /** 数字字段已经由 codec 验证，此处只读取不进行宽松强制转换。 */
  private number(value: Object | undefined): number | undefined {
    return typeof value === 'number' ? value : undefined;
  }

  /** 业务错误只接纳规范字符串，不将任意对象展示为消息。 */
  private errorText(object: Record<string, Object>): string {
    return this.text(object['message']) ?? this.text(object['error']) ?? '智能助手执行出错。';
  }

  /** 生成只用于当前适配器的本地条目身份，避免时钟相同导致碰撞。 */
  private localIdentity(kind: string): string {
    return `agent-local-${kind}-${this.nextLocalIdentity++}`;
  }

  /** 统一创建无额外字段的归约结果。 */
  private result(kind: string): AgentConversationApplyResult { return { kind: kind }; }

  /** 返回页面可展示的明确反馈，不直接触发 UI 或网络动作。 */
  private feedback(message: string, isError: boolean): AgentConversationApplyResult {
    return { kind: 'feedback', message: message, isError: isError };
  }
}
