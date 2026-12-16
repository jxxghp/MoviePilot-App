import { huks } from '@kit.UniversalKeystoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';

/** 已保存服务条目。 */
export interface SavedServerEntry {
  id: string;
  name: string;
  url: string;
  username: string;
  lastUsedMs: number;
  allowSelfSigned?: boolean;
}

/** 跨重启持久化的活动登录会话快照。 */
export interface PersistedAuthSession {
  serverUrl: string;
  token: string;
  userName: string;
  isSuperuser: boolean;
  userAvatar: string;
  keepLogin: boolean;
  allowSelfSigned: boolean;
  userLevel?: number;
}

/** 加密保存的账号密码对。 */
export interface SavedCredentialPair {
  username: string;
  password: string;
}

/** 将密文字节转为可持久化的十六进制。 */
function bytesToHex(bytes: Uint8Array): string {
  const hexChars = '0123456789abcdef';
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    const b = bytes[i] & 0xff;
    out += hexChars.charAt((b >> 4) & 0x0f) + hexChars.charAt(b & 0x0f);
  }
  return out;
}

/** 恢复十六进制字节供解密使用。 */
function hexToBytes(hex: string): Uint8Array {
  const clean = hex.trim();
  const len = Math.floor(clean.length / 2);
  const out = new Uint8Array(len);
  for (let i = 0; i < len; i++) {
    const byteVal = parseInt(clean.substring(i * 2, i * 2 + 2), 16);
    out[i] = Number.isFinite(byteVal) ? byteVal : 0;
  }
  return out;
}

/** 使用系统 UTF-8 编码敏感载荷。 */
function utf8Encode(text: string): Uint8Array {
  const enc = new util.TextEncoder();
  return enc.encodeInto(text);
}

/** 解码已解密的 UTF-8 载荷。 */
function utf8Decode(bytes: Uint8Array): string {
  const dec = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  return dec.decodeToString(bytes);
}

/** 为 HUKS 会话准备十二字节随机向量，严格模式要求系统加密随机源。 */
function randomIv12(allowFallback: boolean): Uint8Array {
  try {
    const rand = cryptoFramework.createRandom();
    const blob = rand.generateRandomSync(12);
    if (blob && blob.data && blob.data.length === 12) {
      return blob.data;
    }
  } catch {
    // fallback if crypto random unavailable
  }
  if (!allowFallback) { throw new Error('系统加密随机源不可用'); }
  const fallback = new Uint8Array(12);
  let seed = Date.now() & 0x7fffffff;
  for (let i = 0; i < 12; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    fallback[i] = (seed >> 16) & 0xff;
  }
  return fallback;
}

/**
 * ADR-02 鸿蒙原生安全凭据存储（`@kit.UniversalKeystoreKit` HUKS AES-256-GCM + Preferences）：
 * - 在硬件信任根内通过 HUKS AES-GCM 12-byte Nonce + 128-bit AE Tag 加解密敏感 Token 与账号密码；
 * - 模拟器无硬件 TEE 会话能力时平滑降级至沙盒 Preferences 编码存储，绝不丢失登录状态；
 * - 统一持久化活动登录态、已保存服务器列表、记住的凭据与主题外观配置。
 * - 桌面卡片快照由卡片同步服务统一管理，本存储不再读写或异步删除其共享键。
 */
export class NativeHuksStore {
  private static readonly KEY_ALIAS: string = 'moviepilot_huks_aes256_v1';
  private static readonly PREF_NAME: string = 'mp_harmony_secure_store';
  private static readonly KEY_AUTH_PENDING: string = 'mp_auth_pending_v1';
  private static readonly KEY_ACTIVE_SESSION: string = 'mp_active_session_v2';
  private static readonly KEY_SAVED_SERVERS: string = 'mp_saved_servers_v2';
  private static readonly KEY_APPEARANCE_JSON: string = 'mp_appearance_snapshot_v2';
  private static readonly KEY_DEVICE_SMB: string = 'mp_device_smb_v1';
  private static readonly AAD_BYTES: Uint8Array = utf8Encode('MoviePilotHarmonyV3');

  private static instance: NativeHuksStore | null = null;
  private pref: preferences.Preferences | null = null;
  private huksAvailable: boolean = false;
  private huksInitialization: Promise<void> | null = null;
  private memoryFallback: Map<string, string> = new Map<string, string>();
  private authJournalDirectory: string = '';
  private authJournalPath: string = '';
  private authGeneration: number = 0;
  private authSaveChain: Promise<void> = Promise.resolve();
  private authStorageFailed: boolean = false;
  private appearanceSaveChain: Promise<void> = Promise.resolve();
  private deviceSmbSaveChain: Promise<void> = Promise.resolve();

  /** 获取全局共享安全存储单例。 */
  static shared(): NativeHuksStore {
    if (!NativeHuksStore.instance) {
      NativeHuksStore.instance = new NativeHuksStore();
    }
    return NativeHuksStore.instance;
  }

  /** 初始化 Preferences 句柄与 HUKS AES-256-GCM 密钥。 */
  async init(context: common.Context): Promise<void> {
    if (context.filesDir) {
      this.authJournalDirectory = context.filesDir;
      this.authJournalPath = `${context.filesDir}/moviepilot_auth_pending_v1.json`;
    }
    if (!this.pref) {
      try {
        this.pref = await preferences.getPreferences(context, NativeHuksStore.PREF_NAME);
      } catch {
        // memory fallback remains active
      }
    }
    await this.ensureHuksKey();
  }

  /** 复用既有 HUKS AES-GCM 密钥参数。 */
  private baseAesGcmParams(purpose: huks.HuksKeyPurpose): huks.HuksParam[] {
    return [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: purpose },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE }
    ];
  }

  /** 合并本进程同时发起的密钥初始化，避免同名密钥被重复生成。 */
  private ensureHuksKey(): Promise<void> {
    if (!this.huksInitialization) {
      this.huksInitialization = this.initializeHuksKey().finally(() => { this.huksInitialization = null; });
    }
    return this.huksInitialization;
  }

  /** 系统确认别名不存在时才生成密钥，已有密钥继续读取存量密文。 */
  private async initializeHuksKey(): Promise<void> {
    const props = this.baseAesGcmParams(
      huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT
    );
    try {
      const exists = await huks.hasKeyItem(NativeHuksStore.KEY_ALIAS, { properties: [] });
      if (!exists) {
        await huks.generateKeyItem(NativeHuksStore.KEY_ALIAS, { properties: props });
      }
      this.huksAvailable = true;
    } catch {
      this.huksAvailable = false;
    }
  }

  /** 按既有 HUKS 记录格式封装秘密。 */
  private async encryptSecret(plaintext: string, allowPlainFallback: boolean = true): Promise<string> {
    if (!plaintext) { return ''; }
    const plainBytes = utf8Encode(plaintext);
    if (this.huksAvailable) {
      let handle: number = -1;
      try {
        const iv = randomIv12(allowPlainFallback);
        const props: huks.HuksParam[] = [
          ...this.baseAesGcmParams(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT),
          { tag: huks.HuksTag.HUKS_TAG_NONCE, value: iv },
          { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: NativeHuksStore.AAD_BYTES }
        ];
        const initRes = await huks.initSession(NativeHuksStore.KEY_ALIAS, { properties: props });
        handle = initRes.handle;
        const finishOpts: huks.HuksOptions = {
          properties: props,
          inData: plainBytes
        };
        const finRes = await huks.finishSession(handle, finishOpts);
        handle = -1;
        if (finRes && finRes.outData && finRes.outData.length === plainBytes.length + 16) {
          return `huks1:${bytesToHex(iv)}:${bytesToHex(finRes.outData)}`;
        }
      } catch {
        if (handle !== -1) {
          try { await huks.abortSession(handle, { properties: [] }); } catch { /* ignore */ }
        }
        // 模拟器无完整 HUKS 会话支持时平滑降级
      }
    }
    return allowPlainFallback ? `plain1:${bytesToHex(plainBytes)}` : '';
  }

  /** 仅在存储读取完成后解密秘密记录。 */
  private async decryptSecret(stored: string): Promise<string> {
    if (!stored) { return ''; }
    if (stored.startsWith('plain1:')) {
      try {
        return utf8Decode(hexToBytes(stored.substring(7)));
      } catch {
        return '';
      }
    }
    if (stored.startsWith('huks1:')) {
      const parts = stored.split(':');
      if (parts.length === 3) {
        const iv = hexToBytes(parts[1]);
        const cipherAndTag = hexToBytes(parts[2]);
        if (iv.length === 12 && cipherAndTag.length > 16) {
          const cipher = cipherAndTag.slice(0, cipherAndTag.length - 16);
          const aeTag = cipherAndTag.slice(cipherAndTag.length - 16);
          let handle: number = -1;
          try {
            const props: huks.HuksParam[] = [
              ...this.baseAesGcmParams(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT),
              { tag: huks.HuksTag.HUKS_TAG_NONCE, value: iv },
              { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: NativeHuksStore.AAD_BYTES },
              { tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: aeTag }
            ];
            const initRes = await huks.initSession(NativeHuksStore.KEY_ALIAS, { properties: props });
            handle = initRes.handle;
            const finRes = await huks.finishSession(handle, {
              properties: props,
              inData: cipher
            });
            handle = -1;
            if (finRes && finRes.outData) {
              return utf8Decode(finRes.outData);
            }
          } catch {
            if (handle !== -1) {
              try { await huks.abortSession(handle, { properties: [] }); } catch { /* ignore */ }
            }
            return '';
          }
        }
      }
      return '';
    }
    return stored;
  }

  /** 保存普通字符串键值至沙盒 Preferences。 */
  async saveString(key: string, value: string): Promise<void> {
    this.memoryFallback.set(key, value);
    if (this.pref) {
      try {
        await this.pref.put(key, value);
        await this.pref.flush();
      } catch {
        // ignore preference flush error
      }
    }
  }

  /** 读取沙盒 Preferences 字符串键值。 */
  async loadString(key: string): Promise<string> {
    if (this.pref) {
      try {
        const v = await this.pref.get(key, '');
        if (typeof v === 'string' && v.length > 0) {
          return v;
        }
      } catch {
        // fallback to memory
      }
    }
    return this.memoryFallback.get(key) ?? '';
  }

  /** 删除指定键值。 */
  async remove(key: string): Promise<void> {
    this.memoryFallback.delete(key);
    if (this.pref) {
      try {
        await this.pref.delete(key);
        await this.pref.flush();
      } catch {
        // ignore
      }
    }
  }

  /** 同步撤销尚在加密或落盘的认证；实际清理排在旧事务回滚之后。 */
  invalidateAuthWrites(): void {
    this.authGeneration++;
  }

  /** 串行化全部认证读取与变更，读者不会看到旧事务的临时写入。 */
  private runAuthTask<T>(task: () => Promise<T>): Promise<T> {
    const result = this.authSaveChain.catch((): void => {}).then(async (): Promise<T> => {
      if (this.authStorageFailed) { throw new Error('认证存储恢复失败，已停止自动恢复；请重试清理，持续失败请清除应用数据'); }
      try { await this.recoverInterruptedAuth(); } catch {
        this.authStorageFailed = true;
        throw new Error('认证存储恢复失败，已停止自动恢复；请重试清理，持续失败请清除应用数据');
      }
      return task();
    });
    this.authSaveChain = result.then((): void => {}, (): void => {});
    return result;
  }

  /** API 9 起可用的目录同步，用于确认标记文件的创建、替换和删除。 */
  private syncAuthJournalDirectory(): void {
    const directory = fileIo.openSync(this.authJournalDirectory, fileIo.OpenMode.READ_ONLY);
    try { fileIo.fsyncSync(directory.fd); } finally { fileIo.closeSync(directory); }
  }

  /** 同步持久化非敏感键列表；秘密仍仅写原 HUKS/Preferences，支持最低 API 12。 */
  private beginAuthJournal(keys: string[]): void {
    const raw = JSON.stringify(keys);
    if (!this.pref) {
      this.memoryFallback.set(NativeHuksStore.KEY_AUTH_PENDING, raw);
      return;
    }
    if (!this.authJournalPath) { throw new Error('认证存储未初始化'); }
    const pendingPath = `${this.authJournalPath}.next`;
    const file = fileIo.openSync(pendingPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      const bytes = utf8Encode(raw);
      if (fileIo.writeSync(file.fd, bytes.buffer) !== bytes.length) { throw new Error('认证事务标记写入不完整'); }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(pendingPath, this.authJournalPath);
    this.syncAuthJournalDirectory();
  }

  /** 读取非敏感文件标记；找不到是无待恢复事务，其他 I/O 错误必须阻止自动恢复。 */
  private readAuthJournal(): string {
    if (!this.pref) { return this.memoryFallback.get(NativeHuksStore.KEY_AUTH_PENDING) ?? ''; }
    if (!this.authJournalPath) { throw new Error('认证存储未初始化'); }
    try {
      if (!fileIo.accessSync(this.authJournalPath)) { return ''; }
    } catch (error) {
      if ((error as BusinessError).code === 13900002) { return ''; }
      throw new Error('无法读取认证事务标记，请重试清理');
    }
    const raw = fileIo.readTextSync(this.authJournalPath);
    if (!raw) { throw new Error('认证存储标记无效'); }
    return raw;
  }

  /** 最后同步删除及同步目录后立即激活，避免依赖 API 14 的 Preferences.flushSync。 */
  private finishAuthJournal(): void {
    if (this.pref) {
      if (!this.authJournalPath) { throw new Error('认证存储未初始化'); }
      if (fileIo.accessSync(this.authJournalPath)) { fileIo.unlinkSync(this.authJournalPath); }
      this.syncAuthJournalDirectory();
    }
    this.memoryFallback.delete(NativeHuksStore.KEY_AUTH_PENDING);
  }

  /** 上次进程中断或清理失败留下标记时保守丢弃关联认证，不恢复未确认身份。 */
  private async recoverInterruptedAuth(): Promise<void> {
    const fileRaw = this.readAuthJournal();
    // 清理未发布的旧实现标记时仍只使用 API 9 的异步 Preferences.flush。
    const legacyRaw = await this.readAuthRaw(NativeHuksStore.KEY_AUTH_PENDING);
    const raw = fileRaw || legacyRaw;
    if (!raw) { return; }
    const keys = JSON.parse(raw) as string[];
    if (!Array.isArray(keys)) { throw new Error('认证存储标记无效，请清除应用数据'); }
    for (let i = 0; i < keys.length; i++) {
      const key = keys[i];
      if (key === NativeHuksStore.KEY_ACTIVE_SESSION || key.startsWith('tok_') || key.startsWith('cred_')) {
        await this.writeAuthRaw(key, '');
      }
    }
    if (legacyRaw) { await this.writeAuthRaw(NativeHuksStore.KEY_AUTH_PENDING, ''); }
    this.finishAuthJournal();
  }

  /** 让用户明确重试安全清理；失败期间持续禁止读取和自动登录。 */
  async retryAuthCleanup(): Promise<void> {
    this.invalidateAuthWrites();
    const task = this.authSaveChain.then(async (): Promise<void> => {
      await this.recoverInterruptedAuth();
      const active = await this.loadActiveSessionRaw();
      if (active) {
        this.beginAuthJournal([NativeHuksStore.KEY_ACTIVE_SESSION, `tok_${active.serverUrl}`]);
        await this.writeAuthRaw(`tok_${active.serverUrl}`, '');
        await this.writeAuthRaw(NativeHuksStore.KEY_ACTIVE_SESSION, '');
        this.finishAuthJournal();
      }
      this.authStorageFailed = false;
    });
    this.authSaveChain = task.then((): void => {}, (): void => {});
    await task;
  }

  /** 认证读取不吞掉磁盘错误，也不从旧内存值复活已删除的秘密。 */
  private async readAuthRaw(key: string): Promise<string> {
    if (this.pref) {
      const value = await this.pref.get(key, '');
      return typeof value === 'string' ? value : '';
    }
    return this.memoryFallback.get(key) ?? '';
  }

  /** 认证专用严格写入；失败不能被普通偏好存储的容错逻辑吞掉。 */
  private async writeAuthRaw(key: string, value: string): Promise<void> {
    if (this.pref) {
      if (value) { await this.pref.put(key, value); } else { await this.pref.delete(key); }
      await this.pref.flush();
    }
    if (value) { this.memoryFallback.set(key, value); } else { this.memoryFallback.delete(key); }
  }

  /** 挂起写入期间失效时先回滚原值再释放队列；失败则封锁认证读写。 */
  private async writeAuthTransaction(values: Map<string, string>, isCurrent: () => boolean, onCommitted: () => void = () => {}): Promise<boolean> {
    const before: Map<string, string> = new Map<string, string>();
    const keys = Array.from(values.keys());
    for (let i = 0; i < keys.length; i++) { before.set(keys[i], await this.readAuthRaw(keys[i])); }
    if (!isCurrent()) { return false; }
    try { this.beginAuthJournal(keys); }
    catch { throw new Error('无法保存登录状态，请重试'); }
    let committed = false;
    try {
      for (let i = 0; i < keys.length; i++) {
        if (!isCurrent()) { break; }
        await this.writeAuthRaw(keys[i], values.get(keys[i]) ?? '');
      }
      if (isCurrent()) {
        this.finishAuthJournal();
        committed = true;
      }
    } catch (error) {
      try {
        // 文件标记的最终目录同步若失败，先重新确认标记落盘再回滚。
        this.beginAuthJournal(keys);
        for (let i = 0; i < keys.length; i++) { await this.writeAuthRaw(keys[i], before.get(keys[i]) ?? ''); }
        this.finishAuthJournal();
      } catch { this.authStorageFailed = true; }
      throw new Error(this.authStorageFailed ? '认证存储恢复失败，已停止自动恢复；请重试清理，持续失败请清除应用数据' : '无法保存登录状态，请重试');
    }
    if (committed) {
      // 身份已持久化，界面回调失败必须显式反馈，但不能再回滚已激活身份。
      try { onCommitted(); } catch { throw new Error('登录已保存，但无法切换界面，请重试'); }
      return true;
    }
    try {
      for (let i = 0; i < keys.length; i++) { await this.writeAuthRaw(keys[i], before.get(keys[i]) ?? ''); }
      this.finishAuthJournal();
    } catch {
      this.authStorageFailed = true;
      throw new Error('认证存储恢复失败，已停止自动恢复；请重试清理，持续失败请清除应用数据');
    }
    return false;
  }

  /** 生成不含令牌的活动会话元数据，敏感值继续使用原 HUKS 加密键。 */
  private sessionMetadata(session: PersistedAuthSession): string {
    const meta: Record<string, Object> = {};
    meta['serverUrl'] = session.serverUrl;
    meta['userName'] = session.userName;
    meta['isSuperuser'] = session.isSuperuser;
    meta['userAvatar'] = session.userAvatar;
    meta['keepLogin'] = session.keepLogin;
    meta['allowSelfSigned'] = session.allowSelfSigned;
    if (session.userLevel !== undefined && Number.isFinite(session.userLevel)) { meta['userLevel'] = Math.trunc(session.userLevel); }
    return JSON.stringify(meta);
  }

  /** 登录状态和密码选择在一个可撤销事务内提交；调用方仅在 true 后激活内存会话。 */
  async commitAuthSession(session: PersistedAuthSession, credentials: SavedCredentialPair | null,
    remember: boolean | null, isCurrent: () => boolean, onCommitted: () => void = () => {}): Promise<boolean> {
    const generation = this.authGeneration;
    return this.runAuthTask(async (): Promise<boolean> => {
      const valid = (): boolean => generation === this.authGeneration && isCurrent();
      if (!valid()) { return false; }
      const values: Map<string, string> = new Map<string, string>();
      values.set(`tok_${session.serverUrl}`, session.keepLogin ? await this.encryptSecret(session.token) : '');
      values.set(NativeHuksStore.KEY_ACTIVE_SESSION, this.sessionMetadata(session));
      if (remember !== null) {
        const plain = credentials ? JSON.stringify({ u: credentials.username, p: credentials.password }) : '';
        values.set(`cred_${session.serverUrl}`, remember && plain ? await this.encryptSecret(plain) : '');
      }
      return this.writeAuthTransaction(values, valid, onCommitted);
    });
  }

  /** 使用原 HUKS 格式保存令牌，并防止注销后迟到的加密结果恢复令牌。 */
  async saveToken(serverUrl: string, token: string): Promise<void> {
    const generation = this.authGeneration;
    await this.runAuthTask(async (): Promise<void> => {
      const values = new Map<string, string>();
      values.set(`tok_${serverUrl}`, await this.encryptSecret(token));
      await this.writeAuthTransaction(values, (): boolean => generation === this.authGeneration);
    });
  }

  /** 解密读取令牌，等待之前的认证提交或回滚完成。 */
  async loadToken(serverUrl: string): Promise<string> {
    return this.runAuthTask(async (): Promise<string> => this.decryptSecret(await this.readAuthRaw(`tok_${serverUrl}`)));
  }

  /** 撤销并串行清除指定实例令牌。 */
  async clearToken(serverUrl: string): Promise<void> {
    this.invalidateAuthWrites();
    await this.runAuthTask(async (): Promise<void> => this.writeAuthRaw(`tok_${serverUrl}`, ''));
  }

  /** 兼容调用方的活动会话保存，同样遵循严格认证提交边界。 */
  async saveActiveSession(session: PersistedAuthSession): Promise<void> {
    await this.commitAuthSession(session, null, null, (): boolean => true);
  }

  /** 恢复活动会话时等待认证队列，避免看到已失效但尚未回滚的令牌。 */
  async loadActiveSession(): Promise<PersistedAuthSession | null> {
    return this.runAuthTask(async (): Promise<PersistedAuthSession | null> => this.loadActiveSessionRaw());
  }

  /** 恢复上次活动登录会话（含自动解密的访问令牌）。 */
  private async loadActiveSessionRaw(): Promise<PersistedAuthSession | null> {
    const raw = await this.readAuthRaw(NativeHuksStore.KEY_ACTIVE_SESSION);
    if (!raw) { return null; }
    try {
      const rec = JSON.parse(raw) as Record<string, Object>;
      const serverUrl = String(rec['serverUrl'] ?? '').trim();
      if (!serverUrl) { return null; }
      const keepLogin = Boolean(rec['keepLogin']);
      const token = keepLogin ? await this.decryptSecret(await this.readAuthRaw(`tok_${serverUrl}`)) : '';
      const rawLevel = rec['userLevel'];
      const parsedLevel = rawLevel !== undefined ? Number(rawLevel) : NaN;
      return {
        serverUrl: serverUrl,
        token: token,
        userName: String(rec['userName'] ?? 'admin'),
        isSuperuser: rec['isSuperuser'] !== undefined ? Boolean(rec['isSuperuser']) : true,
        userAvatar: String(rec['userAvatar'] ?? ''),
        keepLogin: keepLogin,
        allowSelfSigned: Boolean(rec['allowSelfSigned']),
        userLevel: Number.isFinite(parsedLevel) && parsedLevel >= 0 ? Math.trunc(parsedLevel) : undefined
      };
    } catch {
      return null;
    }
  }

  /** 登出同步作废旧写，再串行删除令牌并保留地址；新登录只能排在清理之后。 */
  async clearActiveSession(): Promise<void> {
    this.invalidateAuthWrites();
    await this.runAuthTask(async (): Promise<void> => {
      const cur = await this.loadActiveSessionRaw();
      const keys = cur ? [NativeHuksStore.KEY_ACTIVE_SESSION, `tok_${cur.serverUrl}`] : [NativeHuksStore.KEY_ACTIVE_SESSION];
      try {
        this.beginAuthJournal(keys);
        if (cur) {
          await this.writeAuthRaw(`tok_${cur.serverUrl}`, '');
          cur.token = ''; cur.keepLogin = false; cur.isSuperuser = false; cur.userAvatar = '';
          await this.writeAuthRaw(NativeHuksStore.KEY_ACTIVE_SESSION, this.sessionMetadata(cur));
        } else { await this.writeAuthRaw(NativeHuksStore.KEY_ACTIVE_SESSION, ''); }
        this.finishAuthJournal();
      } catch {
        this.authStorageFailed = true;
        throw new Error('登录信息清理失败，已停止自动恢复；请重试清理，持续失败请清除应用数据');
      }
    });
  }

  /** 保存账号密码也绑定撤销代次，不允许旧加密结果覆盖新的记忆选择。 */
  async saveCredentials(serverUrl: string, username: string, password: string): Promise<void> {
    const generation = this.authGeneration;
    await this.runAuthTask(async (): Promise<void> => {
      const values = new Map<string, string>();
      values.set(`cred_${serverUrl}`, await this.encryptSecret(JSON.stringify({ u: username, p: password })));
      await this.writeAuthTransaction(values, (): boolean => generation === this.authGeneration);
    });
  }

  /** 凭据恢复与提交共用队列，实例归属由页面快照再次核对。 */
  async loadCredentials(serverUrl: string): Promise<SavedCredentialPair | null> {
    return this.runAuthTask(async (): Promise<SavedCredentialPair | null> => this.loadCredentialsRaw(serverUrl));
  }

  /** 解密读取指定服务保存的账号密码。 */
  private async loadCredentialsRaw(serverUrl: string): Promise<SavedCredentialPair | null> {
    if (!serverUrl) { return null; }
    const raw = await this.readAuthRaw(`cred_${serverUrl}`);
    if (!raw) { return null; }
    const plain = await this.decryptSecret(raw);
    if (!plain) { return null; }
    try {
      const rec = JSON.parse(plain) as Record<string, Object>;
      const u = String(rec['u'] ?? '');
      const p = String(rec['p'] ?? '');
      if (!u) { return null; }
      return { username: u, password: p };
    } catch {
      return null;
    }
  }

  /** 关闭记忆或忘记服务时同步撤销旧密码写，并排队删除。 */
  async clearCredentials(serverUrl: string): Promise<void> {
    this.invalidateAuthWrites();
    await this.runAuthTask(async (): Promise<void> => this.writeAuthRaw(`cred_${serverUrl}`, ''));
  }

  /** 使用 HUKS AES-GCM 加密保存指定规范化源的 Cloudflare Access OAuth 会话 JSON。 */
  async saveCloudflareSessionJson(originKey: string, payloadJson: string): Promise<void> {
    const encrypted = await this.encryptSecret(payloadJson);
    await this.saveString(`cf_oauth_${originKey}`, encrypted);
  }

  /** 解密读取指定规范化源的 Cloudflare Access OAuth 会话 JSON。 */
  async loadCloudflareSessionJson(originKey: string): Promise<string> {
    const raw = await this.loadString(`cf_oauth_${originKey}`);
    if (!raw) { return ''; }
    return this.decryptSecret(raw);
  }

  /** 清除指定规范化源的 Cloudflare Access OAuth 会话。 */
  async clearCloudflareSession(originKey: string): Promise<void> {
    await this.remove(`cf_oauth_${originKey}`);
  }

  /** 独立的桌面卡片进程只使用 HUKS，禁止为后台授权生成明文记录。 */
  async sealWidgetGrant(value: string): Promise<string> {
    await this.ensureHuksKey();
    const sealed = await this.encryptSecret(value, false);
    if (!sealed) { throw new Error('小组件安全存储不可用'); }
    return sealed;
  }

  /** 后台卡片只用现有密钥解密自己的授权，密钥读取失败时保留原记录。 */
  async openWidgetGrant(value: string): Promise<string> {
    if (!value.startsWith('huks1:')) { return ''; }
    return this.decryptSecret(value);
  }

  /** 在同一队列内读取 HUKS 记录及提交修改，避免半模态切换时覆盖其他来源。 */
  updateDeviceSmbSources(update?: (current: string) => string): Promise<string> {
    const result = this.deviceSmbSaveChain.then(async (): Promise<string> => {
      const pref = this.pref;
      if (!pref) { throw new Error('设备共享安全存储不可用'); }
      const key = NativeHuksStore.KEY_DEVICE_SMB;
      const saved = await pref.get(key, '');
      if (typeof saved !== 'string' || (saved.length > 0 && !saved.startsWith('huks1:'))) {
        throw new Error('设备共享记录无效');
      }
      const current = saved ? await this.decryptSecret(saved) : '[]';
      if (!current) { throw new Error('无法读取设备共享'); }
      if (!update) { return current; }
      const next = update(current);
      if (next === current) { return current; }
      await this.ensureHuksKey();
      const sealed = await this.encryptSecret(next, false);
      if (!sealed) { throw new Error('设备共享安全存储不可用'); }
      try {
        await pref.put(key, sealed);
        await pref.flush();
      } catch {
        try {
          await pref.put(key, saved);
          await pref.flush();
        } catch { /* 下一次读取仍需通过 HUKS 解密。 */ }
        throw new Error('无法保存设备共享');
      }
      return next;
    });
    this.deviceSmbSaveChain = result.then((): void => {}, (): void => {});
    return result;
  }

  /** 保存历史连接服务列表。 */
  async saveServersList(servers: SavedServerEntry[]): Promise<void> {
    await this.saveString(NativeHuksStore.KEY_SAVED_SERVERS, JSON.stringify(servers));
  }

  /** 加载历史连接服务列表。 */
  async loadServersList(): Promise<SavedServerEntry[]> {
    const raw = await this.loadString(NativeHuksStore.KEY_SAVED_SERVERS);
    if (!raw) { return []; }
    try {
      const arr = JSON.parse(raw) as Object[];
      if (!Array.isArray(arr)) { return []; }
      const out: SavedServerEntry[] = [];
      for (let i = 0; i < arr.length; i++) {
        const r = arr[i] as Record<string, Object>;
        const url = String(r['url'] ?? '').trim();
        if (!url) { continue; }
        out.push({
          id: String(r['id'] ?? url),
          name: String(r['name'] ?? url.replace(/^https?:\/\//, '').split('/')[0]),
          url: url,
          username: String(r['username'] ?? ''),
          lastUsedMs: Number(r['lastUsedMs']) || Date.now(),
          allowSelfSigned: Boolean(r['allowSelfSigned'])
        });
      }
      return out;
    } catch {
      return [];
    }
  }

  /** 删除一条已保存服务记录并清理其本地加密凭据。 */
  async removeSavedServer(url: string): Promise<SavedServerEntry[]> {
    this.invalidateAuthWrites();
    return this.runAuthTask(async (): Promise<SavedServerEntry[]> => {
      const current = await this.loadServersList();
      const filtered = current.filter((s: SavedServerEntry) => s.url !== url);
      await this.saveServersList(filtered);
      await this.writeAuthRaw(`tok_${url}`, '');
      await this.writeAuthRaw(`cred_${url}`, '');
      const originMatch = /^(https?:\/\/[^\/\?#]+)/i.exec(url.trim());
      if (originMatch && originMatch[1]) {
        await this.clearCloudflareSession(originMatch[1].toLowerCase());
      }
      return filtered;
    });
  }

  /** 保存主题外观与模块配置 JSON（串行化落盘，防止连续切换开关时旧快照乱序覆盖新快照）。 */
  async saveAppearanceJson(json: string): Promise<void> {
    const task = this.appearanceSaveChain
      .catch((): void => {})
      .then(async (): Promise<void> => {
        await this.saveString(NativeHuksStore.KEY_APPEARANCE_JSON, json);
      });
    this.appearanceSaveChain = task;
    await task;
  }

  /** 读取主题外观与模块配置 JSON。 */
  async loadAppearanceJson(): Promise<string> {
    return this.loadString(NativeHuksStore.KEY_APPEARANCE_JSON);
  }

  /** 保存匿名版本统计所需的本机偏好键值（随机 installation_id 或 24 小时节流时间戳）。 */
  async saveUsagePreference(key: string, value: string): Promise<void> {
    await this.saveString(key, value);
  }

  /** 读取匿名版本统计所需的本机偏好键值。 */
  async loadUsagePreference(key: string): Promise<string> {
    return this.loadString(key);
  }
}
