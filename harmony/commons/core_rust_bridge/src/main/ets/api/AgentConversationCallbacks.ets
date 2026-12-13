import { AgentHistoryProtocol } from './AgentHistoryProtocol';
import { AgentConversationAdapter } from './AgentConversationAdapter';
import {
  AgentConversationCodec, AgentConversationChoice, AgentConversationSelection
} from './AgentConversationModel';

/** 传统消息来源可为字符串或整数，不将数字身份改写为字符串。 */
export type AgentConversationOriginID = string | number | null;

/** 单次选择提交的不可变归属；实例、会话和取消代次共同拒绝迟到回执。 */
export interface AgentConversationCallbackTransaction {
  readonly id: string;
  readonly recovery?: AgentChoiceDelivery;
  readonly choiceID: string;
  readonly messageUIID: string;
  readonly callbackData: string;
  readonly scopeID: string;
  readonly sessionID: string;
  readonly generation: number;
  readonly originalMessageID: AgentConversationOriginID;
  readonly originalChatID?: AgentConversationOriginID;
}

/** 仅保留续流核对需要的首次选择和原始来源，不另存卡片或会话正文。 */
export interface AgentChoiceDelivery {
  readonly transaction: AgentConversationCallbackTransaction;
  readonly messageID: string;
  readonly epoch?: string;
  readonly selectionID?: string;
  readonly value?: string | null;
  readonly label?: string | null;
  readonly text: string;
  readonly traditional: boolean;
  turnID: string;
  streamBody: string;
}

/** 已严格预检的回调数据；feedback 原字段仅用于构造受校验的选择投影。 */
export interface AgentConversationCallbackData {
  message: string;
  already_selected: boolean;
  display_message: string;
  traditional: boolean;
  session_id?: string | null;
  original_message_id?: AgentConversationOriginID;
  original_chat_id?: AgentConversationOriginID;
  choice_selection?: AgentConversationSelection | null;
  feedback?: Record<string, Object> | null;
}

/** HTTP 成功与业务成功分别表达，失败不得伪装成已选卡片。 */
export interface AgentConversationCallbackReceipt {
  success: boolean;
  message: string;
  data?: AgentConversationCallbackData;
  revision?: string;
  confirmedSelectionID?: string;
}

/** 仅首次成功领取产生续发效果；调用方不能把重放或拒收当成再次执行指令。 */
export interface AgentConversationCallbackOutcome {
  kind: string;
  effectID?: string;
  delivery?: AgentChoiceDelivery;
  confirmedSelectionID?: string;
  payload?: Record<string, Object>;
  message?: string;
}

/**
 * 规范会话上的选择事务，只在 adapter.messages 修改卡片，不保存另一份消息状态。
 * 明确网络失败可由调用方 cancel 后重试；已领取效果的网络丢失不自动重放。
 */
export class AgentConversationCallbacks {
  private readonly adapter: AgentConversationAdapter;
  private transactions: Map<string, AgentConversationCallbackTransaction> =
    new Map<string, AgentConversationCallbackTransaction>();
  private consumed: Set<string> = new Set<string>();
  private nextID: number = 0;
  private generation: number;
  private scopeID: string;
  private sessionID: string;

  /** 绑定唯一规范状态；生命周期撤销由 adapter 的代次统一决定。 */
  constructor(adapter: AgentConversationAdapter) {
    this.adapter = adapter;
    this.generation = adapter.getGeneration();
    this.scopeID = adapter.getScopeID();
    this.sessionID = adapter.getSessionID();
  }

  /** 仅允许真实卡片按钮进入在途态，双击和已经消费的选择不会再次登记。 */
  begin(choiceID: string, messageUIID: string, callbackData: string,
    originalMessageID?: AgentConversationOriginID,
    originalChatID?: AgentConversationOriginID): AgentConversationCallbackTransaction | undefined {
    this.synchronize();
    if (choiceID.length === 0 || callbackData.length === 0 || this.transactions.has(choiceID) ||
      this.consumed.has(choiceID)) { return undefined; }
    const message = this.adapter.messages.find(item => item.uiId === messageUIID);
    const choice = message?.choices.find(item => item.id === choiceID);
    if (!message || !choice || choice.status === 'selected' || !AgentConversationCallbacks.hasButton(choice, callbackData)) {
      return undefined;
    }
    AgentConversationCallbacks.origin(originalMessageID);
    AgentConversationCallbacks.origin(originalChatID);
    const transaction: AgentConversationCallbackTransaction = {
      id: `callback_${this.nextID++}`, choiceID: choiceID, messageUIID: messageUIID,
      callbackData: callbackData, scopeID: this.scopeID, sessionID: this.sessionID,
      generation: this.generation, originalMessageID: originalMessageID !== undefined ? originalMessageID : message.id,
      originalChatID: originalChatID
    };
    this.transactions.set(choiceID, transaction);
    return transaction;
  }

  /** 复查前后都核对原卡片。服务端清空按钮后，必须用明确的已选状态、选值与文字共同确认。 */
  matches(delivery: AgentChoiceDelivery, messageUIID: string): boolean {
    const original = delivery.transaction;
    if (original.scopeID !== this.adapter.getScopeID() || original.sessionID !== this.adapter.getSessionID() ||
      delivery.epoch !== this.adapter.history?.epoch) return false;
    const message = this.adapter.messages.find(item => item.uiId === messageUIID &&
      item.id === delivery.messageID && item.role === 'assistant');
    const cards = message?.choices.filter(item => item.id === original.choiceID);
    if (!cards || cards.length !== 1) return false;
    const card = cards[0];
    const hasOriginal = AgentConversationCallbacks.hasButton(card, original.callbackData);
    if (delivery.traditional) return hasOriginal;
    if ((card.selected_value != null && card.selected_value !== delivery.value) ||
      (card.selected_label != null && card.selected_label !== delivery.label)) return false;
    return hasOriginal || (card.buttons.length === 0 && card.button_rows.every(row => row.length === 0) &&
      card.status === 'selected' && !!card.selected_value && !!card.selected_label);
  }

  /** 只允许原会话原消息的首次按钮复查。已消费标志始终保留，普通点击不能改选。 */
  beginRecovery(delivery: AgentChoiceDelivery): AgentConversationCallbackTransaction | undefined {
    this.synchronize();
    const original = delivery.transaction;
    if (delivery.traditional || this.transactions.has(original.choiceID)) return undefined;
    const message = this.adapter.messages.find(item => item.id === delivery.messageID && item.role === 'assistant');
    if (!message || !this.matches(delivery, message.uiId)) return undefined;
    const transaction: AgentConversationCallbackTransaction = {
      id: 'callback_' + this.nextID++, choiceID: original.choiceID, messageUIID: message.uiId,
      callbackData: original.callbackData, scopeID: this.scopeID, sessionID: this.sessionID,
      generation: this.generation, originalMessageID: original.originalMessageID, originalChatID: original.originalChatID,
      recovery: delivery
    };
    this.transactions.set(transaction.choiceID, transaction);
    return transaction;
  }

  /** 取消尚未领取的原事务，不能释放另一个提交或已经消费的执行效果。 */
  cancel(transaction: AgentConversationCallbackTransaction): void {
    this.synchronize();
    if (this.transactions.get(transaction.choiceID) === transaction) {
      this.transactions.delete(transaction.choiceID);
    }
  }

  /** 真实回调请求保留会话和原来源，过期事务不能继续产生网络负载。 */
  requestPayload(transaction: AgentConversationCallbackTransaction): Record<string, Object> | undefined {
    if (!this.isCurrent(transaction)) { return undefined; }
    const payload: Record<string, Object> = {};
    payload['session_id'] = transaction.sessionID;
    payload['callback_data'] = transaction.callbackData;
    payload['original_message_id'] = AgentConversationCallbacks.wireValue(transaction.originalMessageID);
    if (transaction.originalChatID !== undefined) {
      payload['original_chat_id'] = AgentConversationCallbacks.wireValue(transaction.originalChatID);
    }
    return payload;
  }

  /** 先验证完整回执和归属，再原子推进卡片及最多一次续流效果。 */
  applyEnvelope(raw: Object, transaction: AgentConversationCallbackTransaction, clientID: string = ''): AgentConversationCallbackOutcome {
    if (!this.isCurrent(transaction)) { return { kind: 'rejected' }; }
    const state = this.adapter.history;
    if (clientID && !state) throw new Error('选择会话实例缺失');
    const receipt = clientID && state ? AgentConversationCallbacks.decodeVersioned(raw, clientID, state.epoch, state.revision) :
      AgentConversationCallbacks.decodeEnvelope(raw);
    if (!receipt.success) {
      this.cancel(transaction);
      return { kind: 'businessFailure', message: receipt.message };
    }
    const data = receipt.data;
    if (!data) { throw new Error('AGENT_CALLBACK_INVALID'); }
    const index = this.adapter.messages.findIndex(item => item.uiId === transaction.messageUIID);
    if (index < 0) { throw new Error('AGENT_CALLBACK_INVALID'); }
    const message = this.adapter.messages[index];
    const cardIndex = message.choices.findIndex(item => item.id === transaction.choiceID);
    const prior = transaction.recovery;
    if (cardIndex < 0 || (prior ? !this.matches(prior, transaction.messageUIID) :
      !AgentConversationCallbacks.hasButton(message.choices[cardIndex], transaction.callbackData))) {
      throw new Error('AGENT_CALLBACK_INVALID');
    }
    const feedback = data.feedback;
    const selection = data.choice_selection;
    if ((data.session_id !== undefined && data.session_id !== null && data.session_id !== this.sessionID) ||
      (feedback && feedback['request_id'] !== transaction.choiceID) ||
      (selection && selection.choice_id !== transaction.choiceID) ||
      (!data.traditional && (data.session_id !== this.sessionID || !feedback || !selection)) ||
      (!data.already_selected && data.message.trim().length === 0)) {
      throw new Error('AGENT_CALLBACK_INVALID');
    }
    if (feedback && selection) {
      const selected = selection as Object as Record<string, Object>;
      const keys: string[] = ['selected_label', 'selected_value', 'selected_description'];
      for (let i = 0; i < keys.length; i++) {
        if ((feedback[keys[i]] ?? null) !== (selected[keys[i]] ?? null)) {
          throw new Error('AGENT_CALLBACK_INVALID');
        }
      }
    }
    if (prior && (data.traditional || prior.messageID !== message.id || prior.epoch !== state?.epoch ||
      prior.selectionID !== receipt.confirmedSelectionID || prior.value !== selection?.selected_value ||
      prior.label !== selection?.selected_label || (!data.already_selected && prior.text !== data.message))) {
      throw new Error('复查回执与首次选择不符');
    }
    const old = message.choices[cardIndex];
    const updated = AgentConversationCallbacks.object(JSON.parse(JSON.stringify(old)) as Object);
    const selected = selection ? selection as Object as Record<string, Object> : undefined;
    const fields: string[] = ['title', 'prompt', 'buttons', 'button_rows', 'selected_label',
      'selected_value', 'selected_description'];
    for (let i = 0; i < fields.length; i++) {
      const key = fields[i];
      // 仅缺省字段回退；显式 null 清旧值，空文本和空布局也是真实替换。
      const feedbackValue = feedback?.[key];
      const value = feedbackValue !== undefined ? feedbackValue : selected?.[key];
      if (value !== undefined) { updated[key] = value; }
    }
    if (updated['selected_label'] === undefined || updated['selected_label'] === null) {
      let button = old.buttons.find(item => item.callback_data === transaction.callbackData);
      for (let row = 0; !button && row < old.button_rows.length; row++) {
        button = old.button_rows[row].find(item => item.callback_data === transaction.callbackData);
      }
      if (button) { updated['selected_label'] = button.label; }
    }
    updated['status'] = 'selected';
    const choice = AgentConversationCodec.choice(updated);
    let payload: Record<string, Object> | undefined = undefined;
    if (!data.already_selected) {
      const followUp: Record<string, Object> = {};
      followUp['text'] = data.message;
      followUp['display_text'] = data.display_message;
      followUp['session_id'] = this.sessionID;
      followUp['echo_user'] = false;
      followUp['original_message_id'] = AgentConversationCallbacks.wireValue(data.original_message_id !== undefined
        ? data.original_message_id : transaction.originalMessageID);
      const originalChatID = data.original_chat_id !== undefined ? data.original_chat_id : transaction.originalChatID;
      if (originalChatID !== undefined) { followUp['original_chat_id'] = AgentConversationCallbacks.wireValue(originalChatID); }
      if (selection) { followUp['choice_selection'] = selection; }
      if (prior?.turnID) {
        // 复查使用新回调轮次。只有原续流尚未准入且完整执行参数不变时，才能沿用原请求。
        if (!state?.isUnbound(prior.turnID)) throw new Error('原续流已接收，请重新读取会话记录');
        followUp['client_turn_id'] = prior.turnID;
        followUp['expected_display_epoch'] = state.epoch;
        if (JSON.stringify(followUp) !== prior.streamBody) throw new Error('原续流参数已变化');
      }
      payload = followUp;
    }
    if (receipt.revision) state?.observe(receipt.revision);
    message.choices[cardIndex] = choice;
    this.consumed.add(transaction.choiceID);
    this.transactions.delete(transaction.choiceID);
    if (!payload) return { kind: 'feedbackOnly' };
    const outcome: AgentConversationCallbackOutcome = { kind: 'followUp', effectID: transaction.id, payload: payload };
    if (receipt.confirmedSelectionID) outcome.confirmedSelectionID = receipt.confirmedSelectionID;
    outcome.delivery = {
      transaction: prior?.transaction ?? transaction, messageID: message.id, epoch: state?.epoch,
      selectionID: receipt.confirmedSelectionID, value: selection?.selected_value, label: selection?.selected_label,
      text: data.message, traditional: data.traditional, turnID: prior?.turnID ?? '', streamBody: prior?.streamBody ?? ''
    };
    return outcome;
  }

  /** 只有同会话已提交的选择才可授权对应续流，传统按钮只转换文本。 */
  static decodeVersioned(raw: Object, clientID: string, epoch: string, revision: string): AgentConversationCallbackReceipt {
    const envelope = AgentConversationCallbacks.object(raw);
    if (envelope['success'] === false) {
      if (envelope['data'] !== null || !envelope['message']) throw new Error('选择失败回执无效');
      return AgentConversationCallbacks.decodeEnvelope(raw);
    }
    const data = AgentConversationCallbacks.object(envelope['data']);
    const normalized = AgentHistoryProtocol.without(envelope, ['data']);
    const fields = AgentHistoryProtocol.without(data, ['history_meta', 'selection_message_id']);
    normalized['data'] = fields;
    if (data['traditional'] === true) {
      AgentConversationCallbacks.keys(data, ['traditional', 'message', 'display_message', 'original_message_id', 'original_chat_id']);
      fields['already_selected'] = false;
      fields['display_message'] = data['display_message'] ?? '';
      return AgentConversationCallbacks.decodeEnvelope(normalized);
    }
    const meta = AgentHistoryProtocol.metadata(data['history_meta'], [clientID]);
    const receipt = meta.receipts[0];
    const id = data['selection_message_id'] as string;
    if (meta.epoch !== epoch || AgentHistoryProtocol.older(meta.revision, revision) || !receipt.commitRevision ||
      !receipt.messageIDs.includes(id) || !fields['choice_selection'] || !fields['feedback'] ||
      typeof fields['session_id'] !== 'string' || !(fields['session_id'] as string).trim()) {
      throw new Error('选择回执归属不符');
    }
    const result = AgentConversationCallbacks.decodeEnvelope(normalized);
    result.revision = meta.revision;
    result.confirmedSelectionID = id;
    return result;
  }

  /** 严格区分业务失败、畸形信封和有效回执，不以 HTTP 2xx 推进选择。 */
  static decodeEnvelope(raw: Object): AgentConversationCallbackReceipt {
    const envelope = AgentConversationCallbacks.object(raw);
    AgentConversationCallbacks.keys(envelope, ['success', 'message', 'data']);
    if (typeof envelope['success'] !== 'boolean' || typeof envelope['message'] !== 'string') {
      throw new Error('AGENT_CALLBACK_INVALID');
    }
    if (envelope['success'] === false) {
      if (envelope['data'] !== undefined && envelope['data'] !== null) { throw new Error('AGENT_CALLBACK_INVALID'); }
      return { success: false, message: envelope['message'] as string };
    }
    return { success: true, message: envelope['message'] as string,
      data: AgentConversationCallbacks.decodeData(envelope['data']) };
  }

  /** 完整反馈先通过规范选择 codec，来源 ID 仍保持原类型。 */
  static decodeData(raw: Object): AgentConversationCallbackData {
    const value = AgentConversationCallbacks.object(raw);
    AgentConversationCallbacks.keys(value, ['message', 'already_selected', 'display_message', 'traditional', 'session_id',
      'original_message_id', 'original_chat_id', 'choice_selection', 'feedback']);
    if (typeof value['message'] !== 'string' || typeof value['display_message'] !== 'string' ||
      typeof value['already_selected'] !== 'boolean' || typeof value['traditional'] !== 'boolean') {
      throw new Error('AGENT_CALLBACK_INVALID');
    }
    if (value['session_id'] !== undefined && value['session_id'] !== null && typeof value['session_id'] !== 'string') {
      throw new Error('AGENT_CALLBACK_INVALID');
    }
    AgentConversationCallbacks.origin(value['original_message_id']);
    AgentConversationCallbacks.origin(value['original_chat_id']);
    let selection: AgentConversationSelection | null | undefined = undefined;
    if (value['choice_selection'] !== undefined) {
      selection = value['choice_selection'] === null ? null : AgentConversationCodec.selection(value['choice_selection']);
    }
    let feedback: Record<string, Object> | null | undefined = undefined;
    if (value['feedback'] !== undefined && value['feedback'] !== null) {
      feedback = AgentConversationCallbacks.object(value['feedback']);
      AgentConversationCallbacks.keys(feedback, ['request_id', 'title', 'prompt', 'selected_label', 'selected_value',
        'selected_description', 'buttons', 'button_rows']);
      if (typeof feedback['request_id'] !== 'string' || (feedback['request_id'] as string).length === 0 ||
        typeof feedback['selected_label'] !== 'string' || typeof feedback['selected_value'] !== 'string') {
        throw new Error('AGENT_CALLBACK_INVALID');
      }
      const projected: Record<string, Object> = {};
      projected['choice_id'] = feedback['request_id'];
      Object.keys(feedback).forEach(key => { if (key !== 'request_id') { projected[key] = feedback![key]; } });
      AgentConversationCodec.selection(projected);
    } else if (value['feedback'] === null) { feedback = null; }
    return {
      message: value['message'] as string, already_selected: value['already_selected'] as boolean,
      display_message: value['display_message'] as string, traditional: value['traditional'] as boolean,
      session_id: value['session_id'] as string | null | undefined,
      original_message_id: value['original_message_id'] as AgentConversationOriginID | undefined,
      original_chat_id: value['original_chat_id'] as AgentConversationOriginID | undefined,
      choice_selection: selection, feedback: feedback
    };
  }

  /** 撤销时丢弃旧的在途与消费集合，同会话历史刷新不改变事务资格。 */
  private synchronize(): void {
    if (this.generation !== this.adapter.getGeneration() || this.scopeID !== this.adapter.getScopeID() ||
      this.sessionID !== this.adapter.getSessionID()) {
      this.transactions.clear();
      this.consumed.clear();
      this.generation = this.adapter.getGeneration();
      this.scopeID = this.adapter.getScopeID();
      this.sessionID = this.adapter.getSessionID();
    }
  }

  /** 同一个事务对象只能在原始会话和代次内消费。 */
  private isCurrent(transaction: AgentConversationCallbackTransaction): boolean {
    this.synchronize();
    return transaction.scopeID === this.scopeID && transaction.sessionID === this.sessionID &&
      transaction.generation === this.generation && this.transactions.get(transaction.choiceID) === transaction &&
      (transaction.recovery !== undefined || !this.consumed.has(transaction.choiceID));
  }

  /** 按钮可来自平铺列表或原始行布局，不能依赖标题或显示文本猜测身份。 */
  static hasButton(choice: AgentConversationChoice, data: string): boolean {
    return choice.buttons.some(button => button.callback_data === data) ||
      choice.button_rows.some(row => row.some(button => button.callback_data === data));
  }

  /** 非对象输入明确拒绝，数组不能冒充回执。 */
  private static object(raw: Object): Record<string, Object> {
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) { throw new Error('AGENT_CALLBACK_INVALID'); }
    return raw as Record<string, Object>;
  }

  /** 已知合同不静默吞掉拼写错误或未知字段。 */
  private static keys(value: Record<string, Object>, allowed: string[]): void {
    if (Object.keys(value).some(key => !allowed.includes(key))) { throw new Error('AGENT_CALLBACK_INVALID'); }
  }

  /** 只接受字符串和有限整数，显式 null 与省略同样保留。 */
  private static origin(value: Object | undefined | null): void {
    if (value === undefined || value === null || typeof value === 'string' ||
      (typeof value === 'number' && Number.isFinite(value) && Number.isInteger(value))) { return; }
    throw new Error('AGENT_CALLBACK_INVALID');
  }

  /** Record 的静态 Object 类型不含 null，断言只调整类型，线上合法 null 原值不变。 */
  private static wireValue(value: Object | null): Object {
    return value as Object;
  }
}
