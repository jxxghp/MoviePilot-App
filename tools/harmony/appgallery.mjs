#!/usr/bin/env node
/** 使用 Service Account 调用鸿蒙发布 API；日志仅包含状态，不输出凭据或审核账号。 */
import { constants, createHash, sign } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { basename } from 'node:path';
import { pathToFileURL } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';

const API = 'https://connect-api.cloud.huawei.com/api';

/** 仅承载可安全进入 CI 日志的操作状态，不附带响应正文或凭据。 */
class PublishError extends Error {
  /** 保留可公开的错误说明，用于区分未经清洗的底层异常。 */
  constructor(message) { super(message); }
}

/** 按华为服务账号规范创建一小时有效的 PS256 JWT。 */
export function createJwt(credentials, now = Math.floor(Date.now() / 1000)) {
  if (!credentials.key_id || !credentials.sub_account || !credentials.private_key) {
    throw new PublishError('服务账号凭证缺少必需字段');
  }
  const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');
  const input = `${encode({ alg: 'PS256', typ: 'JWT', kid: credentials.key_id })}.${encode({
    aud: 'https://oauth-login.cloud.huawei.com/oauth2/v3/token',
    iss: credentials.sub_account, iat: now, exp: now + 3600,
  })}`;
  const signature = sign('sha256', Buffer.from(input), {
    key: credentials.private_key, padding: constants.RSA_PKCS1_PSS_PADDING, saltLength: 32,
  });
  return `${input}.${signature.toString('base64url')}`;
}

/** 仅接受官方约定的成功码，避免 HTTP 200 被误判为发布成功。 */
export function checkResult(result, operation) {
  if (!result.ret || Number(result.ret.code) !== 0) {
    const code = /^\d+$/.test(String(result.ret?.code)) ? result.ret.code : 'missing';
    throw new PublishError(`${operation}失败，华为返回码 ${code}`);
  }
  return result;
}

/** 封装 API 授权与受限日志；禁止将华为 JWT 传给文件存储服务器。 */
export class AppGallery {
  /** 注入 HTTP 与等待方法，便于在无凭据环境验证完整发布顺序。 */
  constructor(credentials, appId, { request = fetch, sleep = delay } = {}) {
    if (!/^\d+$/.test(appId ?? '')) throw new PublishError('缺少有效 HUAWEI_APP_ID');
    this.credentials = credentials;
    this.appId = appId;
    this.request = request;
    this.sleep = sleep;
  }

  /** 向固定的官方 API 域名发送请求，不跟随重定向以免泄露授权头。 */
  async api(path, { method = 'GET', query = {}, body } = {}) {
    const url = new URL(`${API}${path}`);
    url.search = new URLSearchParams({ appId: this.appId, ...query }).toString();
    const response = await this.request(url, {
      method, redirect: 'error', signal: AbortSignal.timeout(60000),
      headers: { Authorization: `Bearer ${createJwt(this.credentials)}`,
        'Content-Type': 'application/json', appId: this.appId },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    if (!response.ok) throw new PublishError(`华为 API HTTP ${response.status}`);
    return checkResult(await response.json(), path);
  }

  /** 只读取版本状态，既不打印完整应用信息，也不更改上架资料。 */
  async check() {
    const result = await this.api('/publish/v3/app-info', { query: { lang: 'zh-CN' } });
    return { authenticated: true, releaseState: result.appInfo?.releaseState,
      version: result.appInfo?.versionNumber };
  }

  /** 上传并关联商店 APP；仅使用华为返回的 OBS 请求头，不转发 API JWT。 */
  async upload(file, { submit = false } = {}) {
    if (!file.endsWith('.app')) throw new PublishError('仅允许上传商店 .app 软件包');
    const bytes = await readFile(file);
    if (bytes.length === 0 || bytes.length > 4 * 1024 ** 3) throw new PublishError('APP 大小超出范围');
    const fileName = basename(file);
    const sha256 = createHash('sha256').update(bytes).digest('hex');
    const { urlInfo } = await this.api('/publish/v2/upload-url/for-obs', {
      query: { fileName, contentLength: String(bytes.length), sha256 },
    });
    if (urlInfo?.method !== 'PUT' || !urlInfo.objectId || new URL(urlInfo.url).protocol !== 'https:') {
      throw new PublishError('华为返回的上传信息不完整');
    }
    const uploaded = await this.request(urlInfo.url, {
      method: 'PUT', headers: urlInfo.headers, body: bytes,
      redirect: 'error', signal: AbortSignal.timeout(240000),
    });
    if (uploaded.status !== 200) throw new PublishError(`软件包上传 HTTP ${uploaded.status}`);
    const { packageId } = await this.api('/publish/v3/app-package-info', {
      method: 'PUT', body: { fileName, objectId: urlInfo.objectId },
    });
    if (!packageId) throw new PublishError('关联软件包未返回 packageId');
    console.log('软件包已上传，等待华为解析');
    await this.waitForPackage(packageId);
    if (submit) {
      // 官方要求传包后至少等待两分钟；资料缺失时接口报错，不能伪报已上架。
      await this.sleep(120000);
      await this.api('/publish/v3/app-submit', { method: 'POST', body: {} });
    }
    return { fileName, sha256, packageId, uploaded: true, parsed: true,
      reviewSubmitted: submit, storeApproved: false };
  }

  /** 有界轮询解析状态；失败或超时会停止，不重复上传或撤销其他版本。 */
  async waitForPackage(packageId) {
    for (let attempt = 0; attempt < 60; attempt++) {
      const result = await this.api('/publish/v3/package/compile/status', {
        query: { pkgIds: packageId },
      });
      const state = result.pkgStateList?.find(item => item.pkgId === packageId)?.successStatus;
      if (state === 0) return;
      if (state === 2) throw new PublishError(`软件包解析失败：${packageId}`);
      await this.sleep(15000);
    }
    throw new PublishError(`软件包解析超时，请在控制台检查：${packageId}`);
  }
}

/** 从环境读取 GitHub Secrets，命令行参数只接收操作和非敏感文件路径。 */
async function main() {
  const [mode, file] = process.argv.slice(2);
  if (!['check', 'upload', 'submit'].includes(mode)) throw new PublishError('用法：appgallery.mjs check|upload|submit [file.app]');
  const credentials = JSON.parse(process.env.HUAWEI_SERVICE_ACCOUNT_JSON ?? '{}');
  const client = new AppGallery(credentials, process.env.HUAWEI_APP_ID);
  const result = mode === 'check' ? await client.check() : await client.upload(file ?? '', { submit: mode === 'submit' });
  console.log(JSON.stringify(result));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch(error => {
    console.error(error instanceof PublishError ? error.message : '鸿蒙发布操作失败；底层异常正文已抑制，请检查凭证、软件包及网络。');
    process.exitCode = 1;
  });
}
