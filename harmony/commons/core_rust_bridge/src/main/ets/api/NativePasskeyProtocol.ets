import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

/** 服务端 start 响应中的凭据描述，只包含公开 ID。 */
interface NativePasskeyDescriptor {
  type: string;
  id: string;
}

/** 同时支持注册和登录选项的固定 RP 结构。 */
interface NativePasskeyOptions {
  challenge: string;
  rpId?: string;
  rp?: NativePasskeyRP;
  allowCredentials?: NativePasskeyDescriptor[];
  excludeCredentials?: NativePasskeyDescriptor[];
}

/** 注册选项内的固定依赖方。 */
interface NativePasskeyRP { id: string; }
/** 服务端一次性挑战包装。 */
interface NativePasskeyStartData { options: NativePasskeyOptions; transaction_token: string; }
/** HTTP 200 仍需检查业务成功状态。 */
interface NativePasskeyStartEnvelope { success: boolean; data: NativePasskeyStartData; }
/** 只在当前操作内存中保留的公开选项和一次性事务令牌。 */
export interface NativePasskeyRequest { optionsJson: string; transactionToken: string; }
/** 当前用户的可管理凭据摘要，不包含公钥或系统凭据。 */
export interface NativePasskeyInfo { id: number; name: string; native: boolean; }
/** 服务端返回的原生通行密钥可用状态与不可用原因。 */
export interface NativePasskeyAvailability { available: boolean; reason: string | null; }

/** 在 FIDO2 系统 UI 前校验当前实例绑定，拒绝固定 RP 下的跨实例挑战中继。 */
export class NativePasskeyProtocol {
  /** 解析 start 响应并严格验证 MPN1 地址摘要，旧协议不能静默降级。 */
  static async parse(body: string, serverUrl: string, registration: boolean = false): Promise<NativePasskeyRequest> {
    if (body.length > 262144) { throw new Error('invalid'); }
    const root = JSON.parse(body) as NativePasskeyStartEnvelope;
    if (!root.success || !root.data || !root.data.options) { throw new Error('invalid'); }
    const data = root.data;
    const options = data.options;
    if (data.transaction_token.length < 32 || data.transaction_token.length > 256) { throw new Error('invalid'); }
    NativePasskeyProtocol.decode(data.transaction_token);
    const rp = registration ? options.rp?.id : options.rpId;
    if (rp !== 'movie-pilot.org') { throw new Error('invalid'); }
    const challenge = NativePasskeyProtocol.decode(options.challenge);
    if (challenge.length !== 69) { throw new Error('invalid'); }
    const marker: number[] = [77, 80, 78, 49, 0];
    for (let i = 0; i < marker.length; i++) {
      if (challenge[i] !== marker[i]) { throw new Error('invalid'); }
    }
    const md = cryptoFramework.createMd('SHA256');
    const bytes = new util.TextEncoder().encodeInto(serverUrl.replace(/\/+$/, ''));
    await md.update({ data: bytes });
    const digest = await md.digest();
    for (let i = 0; i < digest.data.length; i++) {
      if (challenge[i + 5] !== digest.data[i]) { throw new Error('invalid'); }
    }
    const entries = registration ? options.excludeCredentials : options.allowCredentials;
    if ((!registration && (!entries || entries.length === 0)) || (entries && entries.length > 1024)) {
      throw new Error('invalid');
    }
    for (const entry of entries ?? []) {
      if (entry.type !== 'public-key') { throw new Error('invalid'); }
      NativePasskeyProtocol.decode(entry.id);
    }
    return { optionsJson: JSON.stringify(options), transactionToken: data.transaction_token };
  }

  /** 拒绝填充、非 URL 字符与非规范编码，避免扩大系统认证器输入范围。 */
  private static decode(value: string): Uint8Array {
    if (!value || value.length > 4096 || !/^[A-Za-z0-9_-]+$/.test(value)) { throw new Error('invalid'); }
    let base64 = value.replace(/-/g, '+').replace(/_/g, '/');
    while (base64.length % 4 !== 0) { base64 += '='; }
    const helper = new util.Base64Helper();
    const decoded = helper.decodeSync(base64);
    const encoded = helper.encodeToStringSync(decoded).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    if (encoded !== value) { throw new Error('invalid'); }
    return decoded;
  }
}
