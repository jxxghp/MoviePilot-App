/** 会话读取只向控制器传递不可重试的状态，不传递响应正文。 */
export class AgentHistoryRejected extends Error {
  /** 网络超时和限流使用有界轮询，其他客户端错误等待用户明确重读。 */
  static check(status: number): void {
    if (status >= 400 && status < 500 && status !== 408 && status !== 429) {
      throw new AgentHistoryRejected('会话已发生变化或不可访问');
    }
  }
}

/** 单条输入的公开回执，只有 committed 可以确认本地展示已落库。 */
export interface AgentHistoryReceipt {
  clientID: string;
  serverID?: string;
  messageIDs: string[];
  commitRevision?: string;
}

/** 同行读取的会话实例、展示版本和按请求顺序排列的回执。 */
export interface AgentHistoryMetadata {
  epoch: string;
  revision: string;
  receipts: AgentHistoryReceipt[];
}

/** 流式事件只能临时绑定身份，重放事件也不能代替完整历史。 */
export interface AgentHistoryTurn {
  epoch: string;
  revision: string;
  receipt: AgentHistoryReceipt;
  inputID?: string;
}

/** 版本 2 的字段校验独立于网络和页面生命周期。 */
export class AgentHistoryProtocol {
  /** 以原始 JSON 数字检查协议版本，避免反序列化将小数或指数形式折叠为整数。 */
  static checkVersionTokens(text: string): void {
    const strings = /"(?:[^"\\]|\\.)*"/g;
    let token = strings.exec(text);
    while (token !== null) {
      const end = strings.lastIndex;
      let cursor = end;
      while (cursor < text.length && /\s/.test(text[cursor])) cursor++;
      if (token[0].length <= 98 && text[cursor] === ':') {
        const key = JSON.parse(token[0]) as string;
        if (key === 'version' && !/^\s*:\s*2\s*[,}]/.test(text.slice(end))) throw new Error('历史版本必须是整数 2');
        if (key === 'history_versions' && !/^\s*:\s*\[\s*(2\s*)?\]/.test(text.slice(end))) throw new Error('历史能力版本无效');
      }
      token = strings.exec(text);
    }
  }

  /** 只接受明确的空能力或单个版本 2，其他响应不能触发旧版重发。 */
  static supports(value: Object): boolean {
    const row = AgentHistoryProtocol.row(value, ['history_versions']);
    const versions = row['history_versions'];
    if (!Array.isArray(versions) || versions.length > 1 || (versions.length === 1 && versions[0] !== 2)) {
      throw new Error('不支持的历史能力');
    }
    return versions.length === 1;
  }

  /** 限定公开字段，不接受未知字段或集合替代对象。 */
  private static row(value: Object, keys: string[]): Record<string, Object> {
    if (!value || typeof value !== 'object' || Array.isArray(value) ||
      Object.keys(value).some((key: string): boolean => !keys.includes(key))) throw new Error('历史对象字段无效');
    return value as Record<string, Object>;
  }

  /** 输入与实例身份只接受带连字符的小写 UUID。 */
  static uuid(value: Object): string {
    if (typeof value !== 'string' || value.length !== 36 ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(value)) throw new Error('轮次身份无效');
    return value;
  }

  /** 任意长度的十进制水位在读取时保持为文本。 */
  static revision(value: Object): string {
    if (typeof value !== 'string' || !value.length || /[^0-9]/.test(value) ||
      (value.length > 1 && value[0] === '0')) throw new Error('展示版本无效');
    return value;
  }

  /** 长度相同时按 ASCII 字典序比较，避免大整数精度损失。 */
  static older(left: string, right: string): boolean {
    return left.length === right.length ? left < right : left.length < right.length;
  }

  /** 每次 GET 最多请求一百个不同的输入。 */
  static checkQuery(ids: string[]): void {
    if (!Array.isArray(ids) || ids.length > 100 || new Set<string>(ids).size !== ids.length) throw new Error('历史查询无效');
    ids.forEach((id: string): void => { AgentHistoryProtocol.uuid(id); });
  }

  /** 未知身份不带映射，准入回执没有消息，提交回执须有唯一消息并且不能领先于快照。 */
  static receipt(value: Object, revision: string): AgentHistoryReceipt {
    const row = AgentHistoryProtocol.row(value, ['client_turn_id', 'display_state', 'server_turn_id', 'message_ids', 'commit_revision']);
    const result: AgentHistoryReceipt = { clientID: AgentHistoryProtocol.uuid(row['client_turn_id']), messageIDs: [] };
    if (row['display_state'] === 'unknown' && Object.keys(row).length === 2) return result;
    result.serverID = AgentHistoryProtocol.uuid(row['server_turn_id']);
    const ids = row['message_ids'] as string[];
    if (!Array.isArray(ids) || ids.some((id: string): boolean => typeof id !== 'string' || !id.length) ||
      new Set<string>(ids).size !== ids.length) throw new Error('消息映射无效');
    if (row['display_state'] === 'accepted' && ids.length === 0 && row['commit_revision'] === null) return result;
    const commit = AgentHistoryProtocol.revision(row['commit_revision']);
    if (row['display_state'] !== 'committed' || !ids.length || AgentHistoryProtocol.older(revision, commit)) {
      throw new Error('提交回执无效');
    }
    result.messageIDs = ids;
    result.commitRevision = commit;
    return result;
  }

  /** 校验回执覆盖范围、顺序、服务端身份及消息映射唯一性。 */
  static metadata(value: Object, requested: string[]): AgentHistoryMetadata {
    AgentHistoryProtocol.checkQuery(requested);
    const row = AgentHistoryProtocol.row(value, ['version', 'display_epoch', 'display_revision', 'turn_receipts']);
    const revision = AgentHistoryProtocol.revision(row['display_revision']);
    const raw = row['turn_receipts'] as Object[];
    if (row['version'] !== 2 || !Array.isArray(raw) || raw.length !== requested.length) throw new Error('版本或回执数量不符');
    const receipts: AgentHistoryReceipt[] = [];
    const servers = new Set<string>();
    // 选择反馈和续流可以在不同提交中引用同一条回显。
    const seen = new Set<string>();
    for (let i = 0; i < raw.length; i++) {
      const item = AgentHistoryProtocol.receipt(raw[i], revision);
      if (item.clientID !== requested[i] || (item.serverID && servers.has(item.serverID))) throw new Error('回执归属冲突');
      if (item.serverID) servers.add(item.serverID);
      for (const id of item.messageIDs) {
        const key = item.commitRevision + ':' + id;
        if (seen.has(key)) throw new Error('回执归属冲突');
        seen.add(key);
      }
      receipts.push(item);
    }
    return { epoch: AgentHistoryProtocol.uuid(row['display_epoch']), revision: revision, receipts: receipts };
  }

  /** 从副本排除已单独验证的扩展字段，保留原始响应。 */
  static without(row: Record<string, Object>, excluded: string[]): Record<string, Object> {
    const result: Record<string, Object> = {};
    Object.keys(row).forEach((key: string): void => { if (!excluded.includes(key)) result[key] = row[key]; });
    return result;
  }

  /** 补充消息只接受初次准入，主流已提交提示必须显式声明重放。 */
  static turn(value: Object, steering: boolean): AgentHistoryTurn {
    const extensions = ['display_epoch', 'display_revision', 'replayed', 'input_message_id'];
    const row = AgentHistoryProtocol.row(value, extensions.concat(['client_turn_id', 'server_turn_id', 'display_state', 'message_ids', 'commit_revision']));
    const revision = AgentHistoryProtocol.revision(row['display_revision']);
    const receipt = AgentHistoryProtocol.receipt(AgentHistoryProtocol.without(row, extensions), revision);
    const input = row['input_message_id'] as string | undefined;
    if (!receipt.serverID || typeof row['replayed'] !== 'boolean' || (steering && row['replayed'] === true) ||
      (input !== undefined && (typeof input !== 'string' || !input.length)) ||
      (receipt.commitRevision && (!row['replayed'] || (input && !receipt.messageIDs.includes(input))))) {
      throw new Error('流式轮次无效');
    }
    return { epoch: AgentHistoryProtocol.uuid(row['display_epoch']), revision: revision, receipt: receipt, inputID: input };
  }
}
