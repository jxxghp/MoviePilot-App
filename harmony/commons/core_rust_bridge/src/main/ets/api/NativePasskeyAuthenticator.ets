import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fido2 } from '@kit.OnlineAuthenticationKit';
import { BusinessError } from '@kit.BasicServicesKit';

/** 后端发送的无填充 Base64URL 凭据描述。 */
interface NativeCredentialDescriptorJson {
  type: string;
  id: string;
}

/** 固定 RP 的原生登录公开选项；事务令牌不进入系统认证器。 */
interface NativeAssertionOptionsJson {
  challenge: string;
  rpId: string;
  timeout?: number;
  allowCredentials?: NativeCredentialDescriptorJson[];
}

/** 固定 RP 的原生注册用户，ID 为实例内不透明随机标识。 */
interface NativeRegistrationUser { id: string; name: string; displayName: string; }
/** 固定 RP 的原生注册依赖方。 */
interface NativeRegistrationRP { id: string; name: string; }
/** 后端允许的公钥算法。 */
interface NativeRegistrationAlgorithm { type: string; alg: number; }
/** 原生注册公开选项，不接受客户端覆盖 RP 或验证策略。 */
interface NativeRegistrationOptionsJson {
  challenge: string;
  rp: NativeRegistrationRP;
  user: NativeRegistrationUser;
  timeout?: number;
  excludeCredentials?: NativeCredentialDescriptorJson[];
  pubKeyCredParams: NativeRegistrationAlgorithm[];
}

/** 通过 HarmonyOS 6.0+ FIDO2 系统能力认证，不创建 ArkWeb 或浏览器窗口。 */
export class NativePasskeyAuthenticator {
  /** 低版本系统和缺少 FIDO2 能力的设备保持密码登录可用。 */
  static isSupported(): boolean {
    return canIUse('SystemCapability.Security.FIDO2');
  }

  /** 将系统适配层稳定错误码映射为操作指引，不透出原始系统响应或凭据。 */
  static errorMessage(code: string): string {
    if (code === 'unsupported') { return '当前设备不支持原生通行密钥，请使用 HarmonyOS 6.0 及以上系统。'; }
    if (code === 'expired') { return '通行密钥验证已过期，请重新尝试。'; }
    if (code === 'invalid') { return '实例认证选项无效，请检查实例入口配置。'; }
    return '系统通行密钥验证失败，请检查 App 域名关联和系统密码管理器后重试。';
  }

  /** 把当前实例的一次性选项交给系统认证器，并返回标准 WebAuthn JSON。 */
  static async authenticate(context: common.UIAbilityContext, requestOptionsJson: string): Promise<string> {
    if (!NativePasskeyAuthenticator.isSupported()) { throw new Error('unsupported'); }
    const json = JSON.parse(requestOptionsJson) as NativeAssertionOptionsJson;
    if (json.rpId !== 'movie-pilot.org') { throw new Error('invalid'); }
    const allowed: fido2.PublicKeyCredentialDescriptor[] = [];
    for (const descriptor of json.allowCredentials ?? []) {
      if (descriptor.type !== 'public-key') { throw new Error('invalid'); }
      allowed.push({
        type: fido2.PublicKeyCredentialType.PUBLIC_KEY,
        id: NativePasskeyAuthenticator.decodeBase64URL(descriptor.id)
      });
    }
    const options: fido2.CredentialRequestOptions = {
      mediation: fido2.CredentialMediationRequirement.REQUIRED,
      publicKey: {
        challenge: NativePasskeyAuthenticator.decodeBase64URL(json.challenge),
        rpId: json.rpId,
        timeout: Math.min(json.timeout ?? 120000, 120000),
        allowCredentials: allowed,
        userVerification: fido2.UserVerificationRequirement.REQUIRED
      }
    };
    try {
      const credential = await fido2.authenticate(context, options);
      return NativePasskeyAuthenticator.serializeAssertionResponse(credential.authenticationResponseJson);
    } catch (error) {
      const code = (error as BusinessError).code;
      if (code === 1021300004 || code === 1021300010) { throw new Error('canceled'); }
      if (code === 1021300005) { throw new Error('expired'); }
      throw new Error('failed');
    }
  }

  /** 已登录用户通过系统创建可同步通行密钥，不使用 ArkWeb 注册页面。 */
  static async register(context: common.UIAbilityContext, requestOptionsJson: string): Promise<string> {
    if (!NativePasskeyAuthenticator.isSupported()) { throw new Error('unsupported'); }
    const json = JSON.parse(requestOptionsJson) as NativeRegistrationOptionsJson;
    if (json.rp.id !== 'movie-pilot.org') { throw new Error('invalid'); }
    const excluded: fido2.PublicKeyCredentialDescriptor[] = [];
    for (const descriptor of json.excludeCredentials ?? []) {
      if (descriptor.type !== 'public-key') { throw new Error('invalid'); }
      excluded.push({ type: fido2.PublicKeyCredentialType.PUBLIC_KEY,
        id: NativePasskeyAuthenticator.decodeBase64URL(descriptor.id) });
    }
    const algorithms: fido2.PublicKeyCredentialParameters[] = [];
    for (const parameter of json.pubKeyCredParams) {
      if (parameter.type !== 'public-key') { throw new Error('invalid'); }
      if (parameter.alg === -7) {
        algorithms.push({ type: fido2.PublicKeyCredentialType.PUBLIC_KEY, alg: fido2.Algorithm.ES256 });
      }
    }
    if (algorithms.length === 0) { throw new Error('invalid'); }
    const options: fido2.CredentialCreationOptions = {
      publicKey: {
        rp: { id: json.rp.id, name: json.rp.name },
        user: { id: NativePasskeyAuthenticator.decodeBase64URL(json.user.id),
          name: json.user.name, displayName: json.user.displayName },
        challenge: NativePasskeyAuthenticator.decodeBase64URL(json.challenge),
        pubKeyCredParams: algorithms,
        timeout: Math.min(json.timeout ?? 120000, 120000),
        excludeCredentials: excluded,
        authenticatorSelection: { residentKey: 'required', requireResidentKey: true,
          userVerification: fido2.UserVerificationRequirement.REQUIRED }
      }
    };
    try {
      const credential = await fido2.register(context, options);
      return NativePasskeyAuthenticator.serializeRegistrationResponse(credential.registrationResponseJson);
    } catch (error) {
      const code = (error as BusinessError).code;
      if (code === 1021300004 || code === 1021300010) { throw new Error('canceled'); }
      if (code === 1021300005) { throw new Error('expired'); }
      throw new Error('failed');
    }
  }

  /** 将 HarmonyOS SDK 返回的 clientDataJson 规范化为标准 WebAuthn clientDataJSON。 */
  private static serializeRegistrationResponse(raw: fido2.RegistrationResponseJson): string {
    const responsePayload: Record<string, Object> = {
      'clientDataJSON': raw.response.clientDataJson,
      'attestationObject': raw.response.attestationObject,
      'transports': raw.response.transports ?? ['internal']
    };
    const payload: Record<string, Object> = {
      'id': raw.id,
      'rawId': raw.rawId || raw.id,
      'type': raw.type || 'public-key',
      'response': responsePayload
    };
    return JSON.stringify(payload);
  }

  /** 将 HarmonyOS SDK 断言响应中的 clientDataJson 规范化为标准 WebAuthn clientDataJSON。 */
  private static serializeAssertionResponse(raw: fido2.AuthenticationResponseJson): string {
    const responsePayload: Record<string, Object> = {
      'clientDataJSON': raw.response.clientDataJson,
      'authenticatorData': raw.response.authenticatorData,
      'signature': raw.response.signature
    };
    if (raw.response.userHandle !== undefined && raw.response.userHandle !== null && raw.response.userHandle !== '') {
      responsePayload['userHandle'] = raw.response.userHandle;
    }
    const payload: Record<string, Object> = {
      'id': raw.id,
      'rawId': raw.rawId || raw.id,
      'type': raw.type || 'public-key',
      'response': responsePayload
    };
    return JSON.stringify(payload);
  }

  /** 将 WebAuthn Base64URL 字段严格解码为系统 FIDO2 使用的字节数组。 */
  private static decodeBase64URL(value: string): Uint8Array {
    if (!value || value.length > 4096 || !/^[A-Za-z0-9_-]+$/.test(value)) { throw new Error('invalid'); }
    let base64 = value.replace(/-/g, '+').replace(/_/g, '/');
    while (base64.length % 4 !== 0) { base64 += '='; }
    return new util.Base64Helper().decodeSync(base64);
  }
}
