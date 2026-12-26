import { AgentHistoryProtocol, AgentHistoryMetadata, AgentHistoryTurn } from './AgentHistoryProtocol';

/** 会话工具条目；structured 只用于本地渲染，不属于服务端展示合同。 */
export interface AgentConversationTool {
  id: string;
  message: string;
  status: string;
  tool_name?: string | null;
  structured?: boolean;
}

/** 保留正文与工具下标顺序的规范消息片段。 */
export interface AgentConversationSegment {
  type: string;
  content?: string;
  toolIndex?: number | null;
}

/** 公共展示附件；工具生成文件不受客户端上传的 32 MiB 上限限制。 */
export interface AgentConversationAttachment {
  kind: string;
  url: string;
  download_url?: string | null;
  name?: string | null;
  mime_type?: string | null;
  size?: number | null;
  sha256?: string | null;
  ref?: string | null;
  local_path?: string | null;
  status?: string | null;
}

/** 带稳定回调值的选择按钮，描述中的合法 null 原样保留。 */
export interface AgentConversationChoiceButton {
  label: string;
  callback_data: string;
  description?: string | null;
}

/** 可渲染的选择卡片，空按钮集合也表示真实的空状态。 */
export interface AgentConversationChoice {
  id: string;
  title?: string | null;
  prompt: string;
  buttons: AgentConversationChoiceButton[];
  button_rows: AgentConversationChoiceButton[][];
  status?: string;
  selected_label?: string | null;
  selected_value?: string | null;
  selected_description?: string | null;
}

/** 选择反馈快照，使用 choice_id 与选择卡片的 id 明确区分。 */
export interface AgentConversationSelection {
  choice_id: string;
  title?: string | null;
  prompt?: string;
  buttons?: AgentConversationChoiceButton[];
  button_rows?: AgentConversationChoiceButton[][];
  selected_label?: string | null;
  selected_value?: string | null;
  selected_description?: string | null;
}

/** 归约器唯一消息模型；uiId 是本地稳定身份，编码时剔除。 */
export interface AgentConversationMessage {
  id: string;
  uiId: string;
  localTurnID?: string;
  role: string;
  createdAt: number;
  content: string;
  status: string;
  tools: AgentConversationTool[];
  segments: AgentConversationSegment[];
  attachments: AgentConversationAttachment[];
  choices: AgentConversationChoice[];
  choice_selection?: AgentConversationSelection | null;
  steering_message_id?: string | null;
  thinking?: boolean;
  thinking_started_at?: number | null;
  thinking_elapsed_ms?: number;
}

/** 已解码的裸会话详情，HTTP 与业务响应外层由仓库层处理。 */
export interface AgentConversationHistory {
  allowsChannelContinuation?: boolean;
  historyMeta?: AgentHistoryMetadata;
  session_id: string;
  messages: AgentConversationMessage[];
  is_processing: boolean;
  id?: number | null;
  client_session_id?: string | null;
  title?: string | null;
  preview?: string | null;
  channel?: string | null;
  source?: string | null;
  user_id?: string | null;
  username?: string | null;
  original_chat_id?: string | null;
  message_count?: number;
  created_at?: string | null;
  updated_at?: string | null;
}

/** 在任何路由与状态修改之前预解码的事件嵌套字段。 */
export interface AgentConversationValidatedEvent {
  type: string;
  attachment?: AgentConversationAttachment;
  choice?: AgentConversationChoice;
  steeringMessage?: AgentConversationMessage;
  turn?: AgentHistoryTurn;
}

/** 无网络与界面依赖的会话合同边界，坏类型不会被缺省值静默吞掉。 */
export class AgentConversationCodec {
  /** 验证普通对象，数组、null 与基本类型不能冒充对象。 */
  static object(value: Object): Record<string, Object> {
    if (value === null || typeof value !== 'object' || Array.isArray(value)) {
      throw new Error('Agent 会话合同：需要对象');
    }
    return value as Record<string, Object>;
  }

  /** 严格读取服务端消息，缺省集合规范化，显式空集合保持为空。 */
  static message(value: Object): AgentConversationMessage {
    return AgentConversationCodec.readMessage(AgentConversationCodec.object(value), false);
  }

  /** 严格读取裸详情，缺少 processing 标记不能被当成空闲会话。 */
  static history(value: Object, requested?: string[]): AgentConversationHistory {
    const source = AgentConversationCodec.object(value);
    const row = requested === undefined ? source : AgentHistoryProtocol.without(source, ['history_meta']);
    AgentConversationCodec.onlyKeys(row, ['id', 'session_id', 'client_session_id', 'title', 'preview',
      'channel', 'source', 'user_id', 'username', 'original_chat_id', 'message_count', 'created_at',
      'updated_at', 'messages', 'is_processing']);
    AgentConversationCodec.identity(row, 'session_id', true);
    AgentConversationCodec.boolean(row, 'is_processing', true);
    const messages = AgentConversationCodec.array(row, 'messages', true)
      .map((item: Object): AgentConversationMessage => AgentConversationCodec.message(item));
    AgentConversationCodec.number(row, 'id', false, false, true, true);
    AgentConversationCodec.number(row, 'message_count', false, true, true);
    const stringFields: string[] = ['client_session_id', 'title', 'preview', 'channel', 'source',
      'user_id', 'username', 'original_chat_id', 'created_at', 'updated_at'];
    stringFields.forEach((key: string): void => AgentConversationCodec.string(row, key, false, false, true));
    const result: AgentConversationHistory = {
      session_id: row['session_id'] as string, messages: messages, is_processing: row['is_processing'] as boolean
    };
    if (requested !== undefined) {
      if (new Set<string>(messages.map((m: AgentConversationMessage): string => m.id)).size !== messages.length) {
        throw new Error('历史消息身份无效');
      }
      result.historyMeta = AgentHistoryProtocol.metadata(source['history_meta'], requested);
    }
    if (row['id'] !== undefined) result.id = row['id'] as number | null;
    if (row['client_session_id'] !== undefined) result.client_session_id = row['client_session_id'] as string | null;
    if (row['title'] !== undefined) result.title = row['title'] as string | null;
    if (row['preview'] !== undefined) result.preview = row['preview'] as string | null;
    if (row['channel'] !== undefined) result.channel = row['channel'] as string | null;
    if (row['source'] !== undefined) result.source = row['source'] as string | null;
    if (row['user_id'] !== undefined) result.user_id = row['user_id'] as string | null;
    if (row['username'] !== undefined) result.username = row['username'] as string | null;
    if (row['original_chat_id'] !== undefined) result.original_chat_id = row['original_chat_id'] as string | null;
    if (row['message_count'] !== undefined) result.message_count = row['message_count'] as number;
    if (row['created_at'] !== undefined) result.created_at = row['created_at'] as string | null;
    if (row['updated_at'] !== undefined) result.updated_at = row['updated_at'] as string | null;
    return result;
  }

  /** 读取选择卡片，按钮和按钮行在状态修改之前全部完成校验。 */
  static choice(value: Object): AgentConversationChoice {
    const row = AgentConversationCodec.object(value);
    AgentConversationCodec.onlyKeys(row, ['id', 'title', 'prompt', 'buttons', 'button_rows', 'status',
      'selected_label', 'selected_value', 'selected_description']);
    AgentConversationCodec.identity(row, 'id', true);
    AgentConversationCodec.choiceFields(row);
    AgentConversationCodec.string(row, 'status');
    const result: AgentConversationChoice = {
      id: row['id'] as string, prompt: row['prompt'] === undefined ? '' : row['prompt'] as string,
      buttons: AgentConversationCodec.buttons(row, 'buttons'),
      button_rows: AgentConversationCodec.buttonRows(row)
    };
    if (row['title'] !== undefined) result.title = row['title'] as string | null;
    if (row['status'] !== undefined) result.status = row['status'] as string;
    if (row['selected_label'] !== undefined) result.selected_label = row['selected_label'] as string | null;
    if (row['selected_value'] !== undefined) result.selected_value = row['selected_value'] as string | null;
    if (row['selected_description'] !== undefined) result.selected_description = row['selected_description'] as string | null;
    return result;
  }

  /** 读取选择快照，不将未提供的快照字段伪造成服务端已提供的值。 */
  static selection(value: Object): AgentConversationSelection {
    const row = AgentConversationCodec.object(value);
    AgentConversationCodec.onlyKeys(row, ['choice_id', 'title', 'prompt', 'buttons', 'button_rows',
      'selected_label', 'selected_value', 'selected_description']);
    AgentConversationCodec.identity(row, 'choice_id', true);
    AgentConversationCodec.choiceFields(row);
    const result: AgentConversationSelection = { choice_id: row['choice_id'] as string };
    if (row['title'] !== undefined) result.title = row['title'] as string | null;
    if (row['prompt'] !== undefined) result.prompt = row['prompt'] as string;
    if (row['buttons'] !== undefined) result.buttons = AgentConversationCodec.buttons(row, 'buttons');
    if (row['button_rows'] !== undefined) result.button_rows = AgentConversationCodec.buttonRows(row);
    if (row['selected_label'] !== undefined) result.selected_label = row['selected_label'] as string | null;
    if (row['selected_value'] !== undefined) result.selected_value = row['selected_value'] as string | null;
    if (row['selected_description'] !== undefined) result.selected_description = row['selected_description'] as string | null;
    return result;
  }

  /** 仅输出服务端接收的字段，不持久化行身份或工具本地渲染标记。 */
  static encodeMessage(message: AgentConversationMessage): Record<string, Object> {
    const result: Record<string, Object> = {};
    result['id'] = message.id;
    result['role'] = message.role;
    result['createdAt'] = message.createdAt;
    result['content'] = message.content;
    result['status'] = message.status;
    result['tools'] = message.tools.map((tool: AgentConversationTool): Record<string, Object> => {
      const row: Record<string, Object> = {};
      row['id'] = tool.id;
      row['message'] = tool.message;
      row['status'] = tool.status;
      if (tool.tool_name !== undefined) row['tool_name'] = tool.tool_name as Object;
      return row;
    });
    result['segments'] = message.segments.map((segment: AgentConversationSegment): Record<string, Object> => {
      const row: Record<string, Object> = {};
      row['type'] = segment.type;
      if (segment.content !== undefined) row['content'] = segment.content;
      if (segment.toolIndex !== undefined) row['toolIndex'] = segment.toolIndex as Object;
      return row;
    });
    result['attachments'] = message.attachments.map((item: AgentConversationAttachment): Record<string, Object> =>
      AgentConversationCodec.encodeAttachment(item));
    result['choices'] = message.choices.map((item: AgentConversationChoice): Record<string, Object> =>
      AgentConversationCodec.encodeChoice(item));
    if (message.choice_selection !== undefined) result['choice_selection'] = message.choice_selection === null ?
      AgentConversationCodec.wireValue(message.choice_selection) : AgentConversationCodec.encodeSelection(message.choice_selection);
    if (message.steering_message_id !== undefined) result['steering_message_id'] = message.steering_message_id as Object;
    if (message.thinking !== undefined) result['thinking'] = message.thinking;
    if (message.thinking_started_at !== undefined) result['thinking_started_at'] = message.thinking_started_at as Object;
    if (message.thinking_elapsed_ms !== undefined) result['thinking_elapsed_ms'] = message.thinking_elapsed_ms;
    return result;
  }

  /** 将消息集合编码为独立的服务端展示快照。 */
  static encodeMessages(messages: AgentConversationMessage[]): Record<string, Object>[] {
    return messages.map((message: AgentConversationMessage): Record<string, Object> => AgentConversationCodec.encodeMessage(message));
  }

  /** 深拷贝规范消息，并保留仅存在于本地的行身份和工具渲染标记。 */
  static cloneMessage(message: AgentConversationMessage): AgentConversationMessage {
    const result = AgentConversationCodec.message(AgentConversationCodec.encodeMessage(message));
    result.uiId = message.uiId;
    if (message.localTurnID !== undefined) result.localTurnID = message.localTurnID;
    message.tools.forEach((tool: AgentConversationTool, index: number): void => {
      if (tool.structured !== undefined) result.tools[index].structured = tool.structured;
    });
    return result;
  }

  /** 原子替换合同规定的六个字段，保留旧消息身份、时间和所有交互元数据。 */
  static replacement(target: Object, current: AgentConversationMessage): AgentConversationMessage {
    const decoded = AgentConversationCodec.readMessage(AgentConversationCodec.object(target), true);
    const result = AgentConversationCodec.cloneMessage(current);
    result.content = decoded.content;
    result.status = decoded.status;
    result.tools = decoded.tools;
    result.segments = decoded.segments;
    result.attachments = decoded.attachments;
    result.choices = decoded.choices;
    return result;
  }

  /** 为未提供片段的旧历史按工具在前、正文在后重建，显式空数组不调用此兼容路径。 */
  static legacySegments(content: string, tools: AgentConversationTool[]): AgentConversationSegment[] {
    const segments: AgentConversationSegment[] = tools.map((_tool: AgentConversationTool, index: number): AgentConversationSegment =>
      { return { type: 'tool', toolIndex: index }; });
    if (content.length > 0) segments.push({ type: 'text', content: content });
    return segments;
  }

  /** 严格校验已知事件并预解码附件、选择和插入消息，未知事件由归约器忽略。 */
  static validateEvent(type: string, source: Record<string, Object>, versioned: boolean = false): AgentConversationValidatedEvent {
    const result: AgentConversationValidatedEvent = { type: type };
    let object = source;
    if (versioned && (type === 'start' || type === 'steering')) {
      result.turn = AgentHistoryProtocol.turn(source['turn'], type === 'steering');
      object = AgentHistoryProtocol.without(source, ['turn']);
    }
    const known: string[] = ['start', 'delta', 'tool', 'thinking', 'attachment', 'choice',
      'message_update', 'steering', 'done', 'error', 'interaction-protected'];
    if (!known.includes(type)) return result;
    AgentConversationCodec.string(object, 'type');
    if (object['type'] !== undefined && object['type'] !== type) throw new Error('Agent 会话合同：事件类型不一致');
    AgentConversationCodec.identity(object, 'assistant_message_id');
    switch (type) {
      case 'start':
        AgentConversationCodec.eventKeys(object, ['session_id']);
        AgentConversationCodec.identity(object, 'session_id', true);
        break;
      case 'delta':
        AgentConversationCodec.eventKeys(object, ['content', 'delta', 'text']);
        ['content', 'delta', 'text'].forEach((key: string): void => AgentConversationCodec.string(object, key));
        AgentConversationCodec.requireOne(object, ['content', 'delta', 'text']);
        break;
      case 'tool':
        AgentConversationCodec.eventKeys(object, ['tool_id', 'tool_call_id', 'id', 'tool_name', 'message', 'status']);
        ['tool_id', 'tool_call_id', 'id'].forEach((key: string): void => AgentConversationCodec.identity(object, key));
        AgentConversationCodec.string(object, 'tool_name', false, false, true);
        AgentConversationCodec.string(object, 'message');
        AgentConversationCodec.oneOf(object, 'status', ['running', 'done', 'error']);
        break;
      case 'thinking':
        AgentConversationCodec.eventKeys(object, ['status', 'started_at', 'elapsed_ms']);
        AgentConversationCodec.oneOf(object, 'status', ['running', 'done'], true);
        AgentConversationCodec.number(object, 'started_at');
        AgentConversationCodec.number(object, 'elapsed_ms', false, true);
        break;
      case 'attachment':
        if (object['attachment'] !== undefined) {
          AgentConversationCodec.eventKeys(object, ['attachment']);
          result.attachment = AgentConversationCodec.attachment(object['attachment']);
        } else result.attachment = AgentConversationCodec.attachment(AgentConversationCodec.withoutEventKeys(object));
        break;
      case 'choice':
        if (object['choice'] !== undefined) {
          AgentConversationCodec.eventKeys(object, ['choice']);
          result.choice = AgentConversationCodec.choice(object['choice']);
        } else result.choice = AgentConversationCodec.choice(AgentConversationCodec.withoutEventKeys(object));
        break;
      case 'message_update':
        AgentConversationCodec.eventKeys(object, ['target_message']);
        AgentConversationCodec.readMessage(AgentConversationCodec.object(object['target_message']), true);
        break;
      case 'steering':
        AgentConversationCodec.eventKeys(object, ['status', 'message_id', 'content', 'display_message', 'continuation_message_id', 'createdAt']);
        AgentConversationCodec.oneOf(object, 'status', ['queued', 'applied'], true);
        AgentConversationCodec.identity(object, 'message_id', true);
        AgentConversationCodec.string(object, 'content');
        AgentConversationCodec.identity(object, 'continuation_message_id');
        AgentConversationCodec.number(object, 'createdAt');
        if (object['display_message'] !== undefined) result.steeringMessage = AgentConversationCodec.message(object['display_message']);
        if (result.turn?.inputID && result.steeringMessage && result.turn.inputID !== result.steeringMessage.id) {
          throw new Error('补充指令身份不匹配');
        }
        if (object['status'] === 'applied' && (result.steeringMessage?.role !== 'user' || object['continuation_message_id'] === undefined)) {
          throw new Error('Agent 会话合同：缺少已应用补充消息或续答身份');
        }
        break;
      case 'done':
        AgentConversationCodec.eventKeys(object, ['message', 'content']);
        AgentConversationCodec.string(object, 'message');
        AgentConversationCodec.string(object, 'content');
        break;
      case 'error':
        AgentConversationCodec.eventKeys(object, ['message', 'error', 'message_i18n', 'code']);
        ['message', 'error', 'message_i18n', 'code'].forEach((key: string): void => AgentConversationCodec.string(object, key));
        AgentConversationCodec.requireOne(object, ['message', 'error']);
        break;
      case 'interaction-protected':
        AgentConversationCodec.eventKeys(object, ['content', 'message']);
        AgentConversationCodec.string(object, 'content');
        AgentConversationCodec.string(object, 'message');
        AgentConversationCodec.requireOne(object, ['content', 'message']);
        break;
    }
    return result;
  }

  /** 校验消息所有字段；只有替换快照允许旧版非数组 segments 重建。 */
  private static readMessage(row: Record<string, Object>, replacing: boolean): AgentConversationMessage {
    AgentConversationCodec.onlyKeys(row, ['id', 'role', 'content', 'createdAt', 'status', 'tools', 'segments',
      'attachments', 'choices', 'choice_selection', 'steering_message_id', 'thinking', 'thinking_started_at', 'thinking_elapsed_ms']);
    AgentConversationCodec.identity(row, 'id', true);
    AgentConversationCodec.oneOf(row, 'role', ['user', 'assistant', 'system'], !replacing);
    AgentConversationCodec.number(row, 'createdAt', !replacing);
    AgentConversationCodec.string(row, 'content', replacing);
    AgentConversationCodec.string(row, 'status', replacing);
    AgentConversationCodec.identity(row, 'steering_message_id', false, true);
    AgentConversationCodec.boolean(row, 'thinking');
    AgentConversationCodec.number(row, 'thinking_started_at', false, false, false, true);
    AgentConversationCodec.number(row, 'thinking_elapsed_ms');
    const tools = AgentConversationCodec.array(row, 'tools', replacing)
      .map((item: Object): AgentConversationTool => AgentConversationCodec.tool(item));
    const content = row['content'] === undefined ? '' : row['content'] as string;
    let segments: AgentConversationSegment[];
    if (row['segments'] === undefined || (replacing && !Array.isArray(row['segments']))) {
      segments = AgentConversationCodec.legacySegments(content, tools);
    } else segments = AgentConversationCodec.array(row, 'segments')
      .map((item: Object): AgentConversationSegment => AgentConversationCodec.segment(item));
    const result: AgentConversationMessage = {
      id: row['id'] as string, uiId: row['id'] as string, role: row['role'] === undefined ? 'assistant' : row['role'] as string,
      createdAt: row['createdAt'] === undefined ? 0 : row['createdAt'] as number,
      content: content, status: row['status'] === undefined ? 'done' : row['status'] as string,
      tools: tools, segments: segments,
      attachments: AgentConversationCodec.array(row, 'attachments', replacing)
        .map((item: Object): AgentConversationAttachment => AgentConversationCodec.attachment(item)),
      choices: AgentConversationCodec.array(row, 'choices', replacing)
        .map((item: Object): AgentConversationChoice => AgentConversationCodec.choice(item))
    };
    if (row['choice_selection'] !== undefined) result.choice_selection = row['choice_selection'] === null ?
      null : AgentConversationCodec.selection(row['choice_selection']);
    if (row['steering_message_id'] !== undefined) result.steering_message_id = row['steering_message_id'] as string | null;
    if (row['thinking'] !== undefined) result.thinking = row['thinking'] as boolean;
    if (row['thinking_started_at'] !== undefined) result.thinking_started_at = row['thinking_started_at'] as number | null;
    if (row['thinking_elapsed_ms'] !== undefined) result.thinking_elapsed_ms = row['thinking_elapsed_ms'] as number;
    return result;
  }

  /** 读取旧工具身份和文本别名，但不会把错误类型默认为空值。 */
  private static tool(value: Object): AgentConversationTool {
    const row = AgentConversationCodec.object(value);
    AgentConversationCodec.onlyKeys(row, ['id', 'tool_id', 'tool_call_id', 'tool_name', 'message', 'text', 'status', 'structured']);
    ['id', 'tool_id', 'tool_call_id'].forEach((key: string): void => AgentConversationCodec.identity(row, key));
    ['message', 'text', 'status'].forEach((key: string): void => AgentConversationCodec.string(row, key));
    AgentConversationCodec.requireOne(row, ['id', 'tool_id', 'tool_call_id']);
    AgentConversationCodec.requireOne(row, ['message', 'text']);
    AgentConversationCodec.string(row, 'tool_name', false, false, true);
    AgentConversationCodec.boolean(row, 'structured');
    const result: AgentConversationTool = {
      id: (row['id'] ?? row['tool_id'] ?? row['tool_call_id']) as string,
      message: (row['message'] ?? row['text']) as string,
      status: row['status'] === undefined ? 'done' : row['status'] as string,
      structured: row['structured'] === undefined ? row['tool_name'] !== undefined && row['tool_name'] !== null : row['structured'] as boolean
    };
    if (row['tool_name'] !== undefined) result.tool_name = row['tool_name'] as string | null;
    return result;
  }

  /** 按片段分支校验正文和工具下标，不裁剪合法空正文。 */
  private static segment(value: Object): AgentConversationSegment {
    const row = AgentConversationCodec.object(value);
    AgentConversationCodec.onlyKeys(row, ['type', 'content', 'toolIndex']);
    AgentConversationCodec.oneOf(row, 'type', ['text', 'tool'], true);
    AgentConversationCodec.string(row, 'content', row['type'] === 'text');
    if (row['type'] === 'tool') AgentConversationCodec.number(row, 'toolIndex', true, true, true);
    else if (row['toolIndex'] !== undefined && row['toolIndex'] !== null) throw new Error('Agent 会话合同：文本段工具下标必须为 null');
    const result: AgentConversationSegment = { type: row['type'] as string };
    if (row['content'] !== undefined) result.content = row['content'] as string;
    if (row['toolIndex'] !== undefined) result.toolIndex = row['toolIndex'] as number | null;
    return result;
  }

  /** 严格读取公共附件和摘要，保留可选字段中的合法 null。 */
  private static attachment(value: Object): AgentConversationAttachment {
    const row = AgentConversationCodec.object(value);
    AgentConversationCodec.onlyKeys(row, ['kind', 'url', 'download_url', 'name', 'mime_type', 'size', 'sha256', 'ref', 'local_path', 'status']);
    ['kind', 'url'].forEach((key: string): void => AgentConversationCodec.string(row, key, true, true));
    ['download_url', 'mime_type', 'ref'].forEach((key: string): void => AgentConversationCodec.string(row, key, false, true, true));
    ['name', 'local_path', 'status', 'sha256'].forEach((key: string): void => AgentConversationCodec.string(row, key, false, false, true));
    AgentConversationCodec.number(row, 'size', false, true, true, true);
    if (typeof row['sha256'] === 'string' && !/^[a-fA-F0-9]{64}$/.test(row['sha256'] as string)) throw new Error('Agent 会话合同：附件摘要格式错误');
    const result: AgentConversationAttachment = { kind: row['kind'] as string, url: row['url'] as string };
    if (row['download_url'] !== undefined) result.download_url = row['download_url'] as string | null;
    if (row['name'] !== undefined) result.name = row['name'] as string | null;
    if (row['mime_type'] !== undefined) result.mime_type = row['mime_type'] as string | null;
    if (row['size'] !== undefined) result.size = row['size'] as number | null;
    if (row['sha256'] !== undefined) result.sha256 = row['sha256'] as string | null;
    if (row['ref'] !== undefined) result.ref = row['ref'] as string | null;
    if (row['local_path'] !== undefined) result.local_path = row['local_path'] as string | null;
    if (row['status'] !== undefined) result.status = row['status'] as string | null;
    return result;
  }

  /** 校验卡片与快照共有的可选文本字段。 */
  private static choiceFields(row: Record<string, Object>): void {
    ['title', 'selected_label', 'selected_value', 'selected_description']
      .forEach((key: string): void => AgentConversationCodec.string(row, key, false, false, true));
    AgentConversationCodec.string(row, 'prompt');
  }

  /** 将按钮集合完整解码，不过滤错误或空标签按钮。 */
  private static buttons(row: Record<string, Object>, key: string): AgentConversationChoiceButton[] {
    return AgentConversationCodec.array(row, key).map((item: Object): AgentConversationChoiceButton => AgentConversationCodec.button(item));
  }

  /** 保留二维按钮行及空行，拒绝非数组的伪按钮行。 */
  private static buttonRows(row: Record<string, Object>): AgentConversationChoiceButton[][] {
    return AgentConversationCodec.array(row, 'button_rows').map((item: Object): AgentConversationChoiceButton[] => {
      if (!Array.isArray(item)) throw new Error('Agent 会话合同：按钮行需要数组');
      return (item as Object[]).map((button: Object): AgentConversationChoiceButton => AgentConversationCodec.button(button));
    });
  }

  /** 按钮标签和回调必须非空，描述的 null 与缺省保持不同。 */
  private static button(value: Object): AgentConversationChoiceButton {
    const row = AgentConversationCodec.object(value);
    AgentConversationCodec.onlyKeys(row, ['label', 'callback_data', 'description']);
    AgentConversationCodec.string(row, 'label', true, true);
    AgentConversationCodec.string(row, 'callback_data', true, true);
    AgentConversationCodec.string(row, 'description', false, false, true);
    const result: AgentConversationChoiceButton = { label: row['label'] as string, callback_data: row['callback_data'] as string };
    if (row['description'] !== undefined) result.description = row['description'] as string | null;
    return result;
  }

  /** 为附件创建独立编码对象，不泄漏界面附加状态。 */
  private static encodeAttachment(item: AgentConversationAttachment): Record<string, Object> {
    const row: Record<string, Object> = {};
    row['kind'] = item.kind;
    row['url'] = item.url;
    if (item.download_url !== undefined) row['download_url'] = item.download_url as Object;
    if (item.name !== undefined) row['name'] = item.name as Object;
    if (item.mime_type !== undefined) row['mime_type'] = item.mime_type as Object;
    if (item.size !== undefined) row['size'] = item.size as Object;
    if (item.sha256 !== undefined) row['sha256'] = item.sha256 as Object;
    if (item.ref !== undefined) row['ref'] = item.ref as Object;
    if (item.local_path !== undefined) row['local_path'] = item.local_path as Object;
    if (item.status !== undefined) row['status'] = item.status as Object;
    return row;
  }

  /** 编码按钮并保留描述中的合法 null。 */
  private static encodeButton(item: AgentConversationChoiceButton): Record<string, Object> {
    const row: Record<string, Object> = {};
    row['label'] = item.label;
    row['callback_data'] = item.callback_data;
    if (item.description !== undefined) row['description'] = item.description as Object;
    return row;
  }

  /** 编码选择卡片的按钮与选择结果。 */
  private static encodeChoice(item: AgentConversationChoice): Record<string, Object> {
    const row: Record<string, Object> = {};
    row['id'] = item.id;
    row['prompt'] = item.prompt;
    row['buttons'] = item.buttons.map((button: AgentConversationChoiceButton): Record<string, Object> => AgentConversationCodec.encodeButton(button));
    row['button_rows'] = item.button_rows.map((buttons: AgentConversationChoiceButton[]): Record<string, Object>[] =>
      buttons.map((button: AgentConversationChoiceButton): Record<string, Object> => AgentConversationCodec.encodeButton(button)));
    if (item.title !== undefined) row['title'] = item.title as Object;
    if (item.status !== undefined) row['status'] = item.status;
    if (item.selected_label !== undefined) row['selected_label'] = item.selected_label as Object;
    if (item.selected_value !== undefined) row['selected_value'] = item.selected_value as Object;
    if (item.selected_description !== undefined) row['selected_description'] = item.selected_description as Object;
    return row;
  }

  /** 编码完整选择快照，不将缺省字段写成 undefined。 */
  private static encodeSelection(item: AgentConversationSelection): Record<string, Object> {
    const row: Record<string, Object> = {};
    row['choice_id'] = item.choice_id;
    if (item.title !== undefined) row['title'] = item.title as Object;
    if (item.prompt !== undefined) row['prompt'] = item.prompt;
    if (item.buttons !== undefined) row['buttons'] = item.buttons.map((button: AgentConversationChoiceButton): Record<string, Object> => AgentConversationCodec.encodeButton(button));
    if (item.button_rows !== undefined) row['button_rows'] = item.button_rows.map((buttons: AgentConversationChoiceButton[]): Record<string, Object>[] =>
      buttons.map((button: AgentConversationChoiceButton): Record<string, Object> => AgentConversationCodec.encodeButton(button)));
    if (item.selected_label !== undefined) row['selected_label'] = item.selected_label as Object;
    if (item.selected_value !== undefined) row['selected_value'] = item.selected_value as Object;
    if (item.selected_description !== undefined) row['selected_description'] = item.selected_description as Object;
    return row;
  }

  /** Record 的 Object 边界保留 JSON null，避免把合法空快照变成缺省字段。 */
  private static wireValue(value: Object | null): Object {
    return value as Object;
  }

  /** 公共事件字段与对象白名单共同校验，旧别名仅在对应事件显式列出。 */
  private static eventKeys(row: Record<string, Object>, allowed: string[]): void {
    AgentConversationCodec.onlyKeys(row, allowed.concat(['type', 'assistant_message_id']));
  }

  /** 除去事件信封字段，用于明确保留的旧版平铺附件或选择事件。 */
  private static withoutEventKeys(row: Record<string, Object>): Record<string, Object> {
    const result: Record<string, Object> = {};
    Object.keys(row).forEach((key: string): void => {
      if (key !== 'type' && key !== 'assistant_message_id') result[key] = row[key];
    });
    return result;
  }

  /** 不允许已知对象的额外字段被静默丢弃。 */
  private static onlyKeys(row: Record<string, Object>, allowed: string[]): void {
    Object.keys(row).forEach((key: string): void => {
      if (!allowed.includes(key)) throw new Error('Agent 会话合同：未知字段 ' + key);
    });
  }

  /** 必需字符串、合法 null 和缺省值分别处理，保留正文空白。 */
  private static string(row: Record<string, Object>, key: string, required: boolean = false,
    nonempty: boolean = false, nullable: boolean = false): void {
    const value = row[key];
    if (value === undefined && !required) return;
    if (value === null && nullable) return;
    if (typeof value !== 'string' || (nonempty && (value as string).length === 0)) throw new Error('Agent 会话合同：字符串字段错误 ' + key);
  }

  /** 身份必须含非空白字符，但保持可用原串，避免擅自归一化关联键。 */
  private static identity(row: Record<string, Object>, key: string, required: boolean = false,
    nullable: boolean = false): void {
    AgentConversationCodec.string(row, key, required, true, nullable);
    const value = row[key];
    if (typeof value === 'string' && (value as string).trim().length === 0) {
      throw new Error('Agent 会话合同：身份字段错误 ' + key);
    }
  }

  /** 数字必须有限，整数与非负约束按字段声明执行，布尔值不能冒充数字。 */
  private static number(row: Record<string, Object>, key: string, required: boolean = false,
    nonnegative: boolean = false, integer: boolean = false, nullable: boolean = false): void {
    const value = row[key];
    if (value === undefined && !required) return;
    if (value === null && nullable) return;
    if (typeof value !== 'number' || !Number.isFinite(value as number) ||
      (nonnegative && (value as number) < 0) || (integer && !Number.isInteger(value as number))) {
      throw new Error('Agent 会话合同：数字字段错误 ' + key);
    }
  }

  /** 状态值必须属于合同声明的有限集合。 */
  private static oneOf(row: Record<string, Object>, key: string, values: string[], required: boolean = false): void {
    AgentConversationCodec.string(row, key, required);
    if (row[key] !== undefined && !values.includes(row[key] as string)) throw new Error('Agent 会话合同：状态字段错误 ' + key);
  }

  /** 严格读取布尔字段，不做字符串或数字转换。 */
  private static boolean(row: Record<string, Object>, key: string, required: boolean = false): void {
    if (row[key] === undefined && !required) return;
    if (typeof row[key] !== 'boolean') throw new Error('Agent 会话合同：布尔字段错误 ' + key);
  }

  /** 非数组不能冒充空集合，segments 的旧版例外由消息解码显式处理。 */
  private static array(row: Record<string, Object>, key: string, required: boolean = false): Object[] {
    const value = row[key];
    if (value === undefined && !required) return [];
    if (!Array.isArray(value)) throw new Error('Agent 会话合同：数组字段错误 ' + key);
    return value as Object[];
  }

  /** 至少需要一个明确提供的旧版或规范字段，坏类型仍由各字段校验拒绝。 */
  private static requireOne(row: Record<string, Object>, keys: string[]): void {
    if (!keys.some((key: string): boolean => row[key] !== undefined)) throw new Error('Agent 会话合同：缺少必需字段');
  }
}
