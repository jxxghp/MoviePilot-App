import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';

/** 过期的读标记和已撤销标记都拒绝显示私有数据，卡片提示需区分两者。 */
export type NativeWidgetReadStatus = 'allowed' | 'expired' | 'logged_out';

/** 独立于 Preferences 清理结果的卡片读撤销标记；缺失、损坏和存储错误都拒绝私有投影。 */
export class NativeWidgetReadGuard {
  private static blocked: boolean = false;

  /** 同步撤销当前私有读取，并写入独立耐久标记；不会等待异步删除完成。 */
  static revoke(context: common.Context): void {
    NativeWidgetReadGuard.blocked = true;
    if (context.filesDir) {
      const target = `${context.filesDir}/moviepilot_widget_session_v1.json`;
      try {
        if (fileIo.accessSync(target)) { fileIo.unlinkSync(target); }
      } catch {
        // 已有授权标记无法先撤销时拒绝继续；调用方会提示持久化失败。
        throw new Error('卡片旧授权标记无法撤销');
      }
    }
    NativeWidgetReadGuard.write(context, 'logged_out');
  }

  /** 当前会话快照提交成功后开放该作用域与认证代次，旧标记不得授权其他账号。 */
  static activate(context: common.Context, scope: string, generation: number,
    expiresAt: number = Date.now() + NATIVE_WIDGET_SNAPSHOT_TTL_MS): void {
    if (!Number.isFinite(expiresAt) || expiresAt <= Date.now()) { throw new Error('卡片认证状态已过期'); }
    NativeWidgetReadGuard.write(context, JSON.stringify({ scope: scope, generation: generation, expiresAt: expiresAt }));
    NativeWidgetReadGuard.blocked = false;
  }

  /** 验证独立读标记；注销后即使 Preferences 删除或 flush 失败也不读取旧快照。 */
  static allows(context: common.Context, scope: string, generation: number): boolean {
    return NativeWidgetReadGuard.status(context, scope, generation) === 'allowed';
  }

  /** 只把当前作用域的已知期限判为过期，撤销、损坏与账号不匹配都保持闭锁。 */
  static status(context: common.Context, scope: string, generation: number): NativeWidgetReadStatus {
    if (NativeWidgetReadGuard.blocked || !context.filesDir || scope.length === 0 || generation < 0) {
      return 'logged_out';
    }
    try {
      const target = `${context.filesDir}/moviepilot_widget_session_v1.json`;
      if (fileIo.accessSync(`${target}.pending`)) { return 'logged_out'; }
      const raw = fileIo.readTextSync(target);
      if (raw === 'logged_out') { return 'logged_out'; }
      const parsed = JSON.parse(raw) as Record<string, Object>;
      const expiry = parsed['expiresAt'];
      if (String(parsed['scope'] ?? '') !== scope || Number(parsed['generation']) !== generation ||
        typeof expiry !== 'number' || !Number.isFinite(expiry) || expiry <= 0) {
        return 'logged_out';
      }
      return expiry > Date.now() ? 'allowed' : 'expired';
    } catch {
      return 'logged_out';
    }
  }

  /** 通过原子替换提交不含秘密的读标记，短写和持久化失败保持闭锁。 */
  private static write(context: common.Context, value: string): void {
    if (!context.filesDir) { throw new Error('卡片安全状态存储不可用'); }
    const target = `${context.filesDir}/moviepilot_widget_session_v1.json`;
    const pending = `${target}.pending`;
    const file = fileIo.openSync(pending, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      const bytes = new util.TextEncoder().encodeInto(value);
      if (fileIo.writeSync(file.fd, bytes.buffer) !== bytes.length) { throw new Error('卡片安全状态写入不完整'); }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(pending, target);
    const dir = fileIo.openSync(context.filesDir, fileIo.OpenMode.READ_ONLY);
    try { fileIo.fsyncSync(dir.fd); } finally { fileIo.closeSync(dir); }
  }
}

/** 使用保存的采样时间显示本地日期与时刻，前一日的快照不冒充当天。 */
export function nativeWidgetSampleTime(sampledAt: number, now: number = Date.now()): string {
  if (!Number.isFinite(sampledAt) || sampledAt <= 0) { return ''; }
  const date = new Date(sampledAt);
  const current = new Date(now);
  if (!Number.isFinite(date.getTime())) { return ''; }
  const time = `${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}`;
  return current.toDateString() === date.toDateString() ? time : `${date.getMonth() + 1}/${date.getDate()} ${time}`;
}

/**
 * 桌面卡片私有快照统一会话元数据。
 * 作用域只由规范化实例地址和已验证账号派生，不包含令牌或其他秘密。
 */
export interface NativeWidgetSessionEnvelope {
  scope: string;
  generation: number;
  state: string;
  generatedAt: number;
  expiresAt: number;
}

/** 桌面卡片快照的默认有效期，过期后只显示安全状态，不继续投影私有内容。 */
export const NATIVE_WIDGET_SNAPSHOT_TTL_MS: number = 30 * 60 * 1000;

/** 以实例地址和已验证账号派生不含令牌的桌面卡片作用域。 */
export async function nativeWidgetScopeForIdentity(serverUrl: string, userName: string): Promise<string> {
  const input = `${serverUrl.trim().replace(/\/+$/, '')}|${userName.trim()}`;
  const md = cryptoFramework.createMd('SHA256');
  await md.update({ data: new util.TextEncoder().encodeInto(input) });
  const digest = await md.digest();
  let hex = '';
  for (let i = 0; i < digest.data.length; i++) {
    hex += digest.data[i].toString(16).padStart(2, '0');
  }
  return `wscope-${hex}`;
}

/** 提取已经由后端认证令牌的过期上界，仅缩短缓存期限，不将解码结果作为认证证明。 */
function credentialExpiry(token: string): number | null {
  const parts = token.split('.');
  if (parts.length !== 3) { return null; }
  try {
    let payload = parts[1].replace(/-/g, '+').replace(/_/g, '/');
    payload += '='.repeat((4 - payload.length % 4) % 4);
    const bytes = new util.Base64Helper().decodeSync(payload);
    const decoded = util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
    const claims = JSON.parse(decoded) as Record<string, Object>;
    const seconds = claims['exp'];
    if (typeof seconds !== 'number' || !Number.isFinite(seconds)) { return null; }
    const millis = seconds * 1000;
    return Number.isFinite(millis) ? millis : null;
  } catch { return null; }
}

/** 创建卡片快照元数据，已知 JWT 到期时间只缩短有效期，非 JWT 继续采用默认 TTL。 */
export function nativeWidgetSessionEnvelope(scope: string, generation: number, now: number = Date.now(),
  token: string = ''): NativeWidgetSessionEnvelope {
  const expiresAt = credentialExpiry(token);
  return {
    scope: scope,
    generation: generation,
    state: 'ready',
    generatedAt: now,
    expiresAt: Math.min(now + NATIVE_WIDGET_SNAPSHOT_TTL_MS, expiresAt ?? Number.POSITIVE_INFINITY)
  };
}
