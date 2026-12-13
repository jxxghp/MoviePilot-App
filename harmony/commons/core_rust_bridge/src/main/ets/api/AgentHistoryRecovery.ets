import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { AgentConversationCodec, AgentConversationMessage } from './AgentConversationModel';
import { AgentHistoryMetadata, AgentHistoryProtocol, AgentHistoryReceipt } from './AgentHistoryProtocol';

/** 成功合并后一次替换展示和待确认身份，失败时原状态完全不变。 */
export interface AgentHistoryProjection {
  messages: AgentConversationMessage[];
  pending: Set<string>;
}

/** 每个会话持有独立的实例、版本下界、快照摘要及尚待确认的输入。 */
export class AgentHistoryRecovery {
  readonly epoch: string;
  revision: string;
  private digest: string = '';
  private pending: Map<string, string> = new Map<string, string>();
  private cursor: number = 0;

  /** 首次完整读取或准备后才能创建会话实例。 */
  constructor(meta: AgentHistoryMetadata) {
    this.epoch = meta.epoch;
    this.revision = meta.revision;
  }

  /** 回调和续流即使没有用户气泡，仍应保留恢复入口。 */
  get hasPending(): boolean { return this.pending.size > 0; }

  /** 只有本地已登记且从未收到服务端映射的轮次，才能在显式复查后沿用原身份。 */
  isUnbound(id: string): boolean { return this.pending.get(id) === ''; }

  /** 登记尚无服务端映射的新输入。 */
  begin(id: string): void {
    AgentHistoryProtocol.uuid(id);
    if (this.pending.has(id)) throw new Error('输入身份重复');
    this.pending.set(id, '');
  }

  /** 已明确结束的反馈或保护控制请求不等待普通展示。 */
  finish(id: string): void { this.pending.delete(id); }

  /** 分批轮转，避免前一百个未知输入阻塞后续确认。 */
  query(): string[] {
    const ids: string[] = [];
    this.pending.forEach((_server: string, key: string): void => { ids.push(key); });
    if (!ids.length) return [];
    const start = this.cursor % ids.length;
    const result = ids.slice(start).concat(ids.slice(0, start)).slice(0, 100);
    this.cursor = (start + result.length) % ids.length;
    return result;
  }

  /** 主流或选择反馈只能抬高下界，不能作为同版本完整快照。 */
  observe(revision: string): void {
    if (AgentHistoryProtocol.older(this.revision, revision)) {
      this.revision = revision;
      this.digest = '';
    }
  }

  /** 同一输入不能改绑，两个输入不能共用同一服务端回执。 */
  private matches(bindings: Map<string, string>, item: AgentHistoryReceipt): boolean {
    const previous = bindings.get(item.clientID);
    if (!item.serverID) return previous === '';
    if (previous === undefined && !item.commitRevision) return false;
    if (previous && previous !== item.serverID) return false;
    let unique = true;
    bindings.forEach((server: string, key: string): void => {
      if (key !== item.clientID && server === item.serverID) unique = false;
    });
    return unique;
  }

  /** 只有当前已登记的输入才能接受临时映射。 */
  bind(item: AgentHistoryReceipt, revision: string): boolean {
    if (!item.serverID || !this.pending.has(item.clientID) || !this.matches(this.pending, item)) return false;
    this.pending.set(item.clientID, item.serverID);
    this.observe(revision);
    return true;
  }

  /** 对规范编码后的公开字段计算摘要，不保留第二份可写正文。 */
  fingerprint(rows: AgentConversationMessage[]): string {
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(AgentConversationCodec.encodeMessages(rows)));
    if (!canIUse('SystemCapability.Security.CryptoFramework.MessageDigest')) throw new Error('当前设备无法校验历史摘要');
    try {
      const md = cryptoFramework.createMd('SHA256');
      md.updateSync({ data: bytes });
      return md.digestSync().data.join('.');
    } catch {
      throw new Error('会话摘要校验失败');
    }
  }

  /** 仅同一水位的不同完整展示构成冲突。 */
  conflicts(revision: string, digest: string): boolean {
    return this.revision === revision && this.digest !== '' && this.digest !== digest;
  }

  /** 先在局部索引校验全部映射，较新版本可明确删除已提交消息。 */
  merge(meta: AgentHistoryMetadata, incoming: AgentConversationMessage[], previous: AgentConversationMessage[],
    local: AgentConversationMessage[], serverOnly: boolean, digest: string): AgentHistoryProjection | undefined {
    const old = new Map<string, AgentConversationMessage>();
    const visible = new Map<string, AgentConversationMessage>();
    previous.forEach((row: AgentConversationMessage): void => { old.set(row.id, row); });
    incoming.forEach((row: AgentConversationMessage): void => { visible.set(row.id, row); });
    if (old.size !== previous.length || visible.size !== incoming.length ||
      new Set<string>(previous.map((row: AgentConversationMessage): string => row.uiId)).size !== previous.length) return undefined;
    const users = local.filter((row: AgentConversationMessage): boolean => !!row.localTurnID && row.role === 'user');
    if (new Set<string>(users.map((row: AgentConversationMessage): string => row.localTurnID ?? '')).size !== users.length) return undefined;
    const bindings = new Map<string, string>();
    const mapped = new Map<string, AgentConversationMessage>();
    const retired = new Set<string>();
    if (!serverOnly) {
      this.pending.forEach((server: string, id: string): void => { bindings.set(id, server); });
      for (let i = 0; i < meta.receipts.length; i++) {
        const item = meta.receipts[i];
        if (!this.matches(bindings, item)) return undefined;
        if (item.serverID) bindings.set(item.clientID, item.serverID);
        if (!item.commitRevision) continue;
        const owned = local.filter((row: AgentConversationMessage): boolean => row.localTurnID === item.clientID);
        const current = incoming.filter((row: AgentConversationMessage): boolean => item.messageIDs.includes(row.id));
        if (item.commitRevision === meta.revision && current.length !== item.messageIDs.length) return undefined;
        for (let j = 0; j < item.messageIDs.length; j++) {
          const id = item.messageIDs[j];
          const row = visible.get(id);
          if (!row) continue;
          const exact = old.get(id);
          if (exact?.localTurnID && exact.localTurnID !== item.clientID) return undefined;
          if (owned.length === item.messageIDs.length) {
            if (exact && exact !== owned[j]) return undefined;
            mapped.set(id, owned[j]);
          } else if (!exact && current.filter((other: AgentConversationMessage): boolean => other.role === row.role).length === 1) {
            const match = owned.filter((other: AgentConversationMessage): boolean => other.role === row.role);
            if (match.length === 1) mapped.set(id, match[0]);
          }
        }
        retired.add(item.clientID);
      }
    }
    const retained = local.filter((row: AgentConversationMessage): boolean => !serverOnly && !retired.has(row.localTurnID ?? ''));
    const retainedIDs = new Set<string>(retained.map((row: AgentConversationMessage): string => row.id));
    const restored: AgentConversationMessage[] = [];
    for (let i = 0; i < incoming.length; i++) {
      const row = AgentConversationCodec.cloneMessage(incoming[i]);
      const existing = mapped.get(row.id) ?? old.get(row.id);
      if (existing && existing.role !== row.role) return undefined;
      if (retainedIDs.has(row.id)) {
        if (!existing?.localTurnID) return undefined;
        continue;
      }
      row.localTurnID = undefined;
      if (existing) row.uiId = existing.uiId;
      restored.push(row);
    }
    const messages = restored.concat(retained);
    if (new Set<string>(messages.map((row: AgentConversationMessage): string => row.uiId)).size !== messages.length) return undefined;
    retired.forEach((id: string): void => { bindings.delete(id); });
    this.pending = bindings;
    this.revision = meta.revision;
    this.digest = digest;
    return { messages: messages, pending: new Set<string>(retained.map((row: AgentConversationMessage): string => row.uiId)) };
  }
}
