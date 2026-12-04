/** 验证签名、分离上传授权以及解析失败时绝不提交审核的发布边界。 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { constants, generateKeyPairSync, verify } from 'node:crypto';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { AppGallery, checkResult, createJwt } from './appgallery.mjs';

const pair = generateKeyPairSync('rsa', { modulusLength: 2048 });
const credentials = { key_id: 'fixture-key', sub_account: 'fixture-service',
  private_key: pair.privateKey.export({ type: 'pkcs8', format: 'pem' }) };

test('Service Account JWT uses PS256 with a one-hour validity', () => {
  const [header, payload, signature] = createJwt(credentials, 1000).split('.');
  assert.equal(JSON.parse(Buffer.from(header, 'base64url')).alg, 'PS256');
  const body = JSON.parse(Buffer.from(payload, 'base64url'));
  assert.equal(body.exp - body.iat, 3600);
  assert.equal(body.iss, 'fixture-service');
  assert.equal(body.aud, 'https://oauth-login.cloud.huawei.com/oauth2/v3/token');
  assert.ok(verify('sha256', Buffer.from(`${header}.${payload}`), {
    key: pair.publicKey, padding: constants.RSA_PKCS1_PSS_PADDING, saltLength: 32,
  }, Buffer.from(signature, 'base64url')));
});

test('HTTP 200 with Huawei failure code is not success', () => {
  assert.throws(() => checkResult({ ret: { code: 403 } }, 'fixture'), /403/);
  assert.throws(() => checkResult({}, 'fixture'), /missing/);
});

for (const scenario of ['draft', 'submit', 'parse-failure']) {
  test(`upload authorization and review boundary: ${scenario}`, async () => {
    const directory = await mkdtemp(join(tmpdir(), 'appgallery-test-'));
    const file = join(directory, 'fixture.app');
    await writeFile(file, 'fixture-bytes');
    const calls = [];
    const waits = [];
    let polls = 0;
    /** 模拟官方协议，记录请求以检查跨域授权和外部写入顺序。 */
    const request = async (url, options) => {
      const address = new URL(url);
      calls.push({ path: address.pathname, options });
      if (address.hostname === 'storage.example') {
        assert.equal(options.headers.Authorization, 'OBS-SIGNATURE');
        assert.equal(options.body.toString(), 'fixture-bytes');
        return { status: 200 };
      }
      assert.ok(options.headers.Authorization.startsWith('Bearer '));
      let result = {};
      if (address.pathname.endsWith('for-obs')) result.urlInfo = {
        method: 'PUT', url: 'https://storage.example/object.app', objectId: 'fixture-object',
        headers: { Authorization: 'OBS-SIGNATURE' },
      };
      if (address.pathname.endsWith('app-package-info')) result.packageId = 'fixture-package';
      if (address.pathname.endsWith('compile/status')) result.pkgStateList = [{
        pkgId: 'fixture-package', successStatus: scenario === 'parse-failure' ? 2 : polls++ === 0 ? 1 : 0,
      }];
      return { ok: true, json: async () => ({ ret: { code: 0 }, ...result }) };
    };
    const client = new AppGallery(credentials, '123', { request,
      sleep: async duration => { waits.push(duration); } });
    try {
      if (scenario === 'parse-failure') {
        await assert.rejects(client.upload(file, { submit: true }), /解析失败/);
      } else {
        const result = await client.upload(file, { submit: scenario === 'submit' });
        assert.equal(result.parsed, true);
        assert.equal(result.reviewSubmitted, scenario === 'submit');
        assert.equal(result.storeApproved, false);
      }
      assert.equal(calls.filter(call => call.path.endsWith('app-submit')).length, scenario === 'submit' ? 1 : 0);
      if (scenario === 'submit') assert.ok(waits.includes(120000));
    } finally {
      await rm(directory, { recursive: true, force: true });
    }
  });
}
