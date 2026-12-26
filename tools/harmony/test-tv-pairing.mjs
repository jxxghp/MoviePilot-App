/** Apple TV 局域网免密扫码配对解析与提交边界单元测试。 */
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import vm from 'node:vm';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const sdk = process.env.DEVECO_SDK_HOME || '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk';
const require = createRequire(import.meta.url);
const ts = require(path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'));

function loadHelper(mockHttp) {
  const source = fs.readFileSync(
    path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/api/TVPairingHelper.ets'),
    'utf8'
  );
  const result = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true
  });
  assert.equal(result.diagnostics?.length || 0, 0);
  const exports = {};
  vm.runInNewContext(result.outputText, {
    exports,
    require(name) {
      if (name === '@kit.NetworkKit') {
        return { http: mockHttp };
      }
      throw new Error(`Unexpected import: ${name}`);
    }
  });
  return exports;
}

test('解析合法的局域网 Apple TV 配对二维码链接', () => {
  const helper = loadHelper({});
  const target = helper.parseTvPairingTarget(
    'http://192.168.1.50:54321/pair?t=0123456789abcdef0123456789abcdef&code=483-735'
  );
  assert.ok(target);
  assert.equal(target.host, '192.168.1.50');
  assert.equal(target.port, 54321);
  assert.equal(target.token, '0123456789abcdef0123456789abcdef');
  assert.equal(target.displayEndpoint, '192.168.1.50:54321');
  assert.equal(target.displayCode, '483 - 735');
  assert.equal(target.submitUrl, 'http://192.168.1.50:54321/pair/submit');

  assert.ok(helper.parseTvPairingTarget('http://10.0.0.8:49152/pair?t=abcdef0123456789'));
  assert.ok(helper.parseTvPairingTarget('http://172.20.10.4:8080/pair?t=token_1234567890_ok'));
  assert.ok(helper.parseTvPairingTarget('http://living-room.local:51000/pair?t=0123456789abcdef'));
});

test('拒绝公网域名、公网 IP、HTTPS、非法端口与短令牌', () => {
  const helper = loadHelper({});
  const invalid = [
    'http://evil.example.com:8080/pair?t=0123456789abcdef0123456789abcdef',
    'http://8.8.8.8:8080/pair?t=0123456789abcdef0123456789abcdef',
    'http://172.32.0.1:8080/pair?t=0123456789abcdef0123456789abcdef',
    'https://192.168.1.50:8080/pair?t=0123456789abcdef0123456789abcdef',
    'http://192.168.1.50:80/pair?t=0123456789abcdef0123456789abcdef',
    'http://192.168.1.50:54321/other?t=0123456789abcdef0123456789abcdef',
    'http://192.168.1.50:54321/pair?t=short',
    'http://user:pass@192.168.1.50:54321/pair?t=0123456789abcdef0123456789abcdef'
  ];
  for (const raw of invalid) {
    assert.equal(helper.parseTvPairingTarget(raw), null, `Should reject ${raw}`);
  }
});

test('向局域网 Apple TV 提交 JSON 凭据并正确释放 http client', async () => {
  const calls = [];
  let destroyed = false;
  const helper = loadHelper({
    RequestMethod: { POST: 'POST' },
    HttpDataType: { STRING: 'STRING' },
    createHttp() {
      return {
        async request(url, opts) {
          calls.push({ url, opts });
          return { responseCode: 200, result: JSON.stringify({ ok: true }) };
        },
        destroy() {
          destroyed = true;
        }
      };
    }
  });

  const target = helper.parseTvPairingTarget(
    'http://192.168.1.50:54321/pair?t=0123456789abcdef0123456789abcdef&code=999111'
  );
  const outcome = await helper.submitTvPairingAuthorization(
    target,
    'https://mp.local.example/',
    'jwt-sample-token'
  );
  assert.equal(outcome.ok, true);
  assert.equal(destroyed, true);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'http://192.168.1.50:54321/pair/submit');
  assert.deepEqual(JSON.parse(calls[0].opts.extraData), {
    token: '0123456789abcdef0123456789abcdef',
    server: 'https://mp.local.example',
    access_token: 'jwt-sample-token'
  });
});

test('403 令牌过期返回明确中文提示并释放 http client', async () => {
  let destroyed = false;
  const helper = loadHelper({
    RequestMethod: { POST: 'POST' },
    HttpDataType: { STRING: 'STRING' },
    createHttp() {
      return {
        async request() {
          return { responseCode: 403, result: JSON.stringify({ ok: false, message: 'expired' }) };
        },
        destroy() {
          destroyed = true;
        }
      };
    }
  });
  const target = helper.parseTvPairingTarget('http://192.168.1.50:54321/pair?t=0123456789abcdef0123456789abcdef');
  const outcome = await helper.submitTvPairingAuthorization(target, 'http://192.168.1.2:3000', 'jwt-token');
  assert.equal(outcome.ok, false);
  assert.match(outcome.message, /过期/);
  assert.equal(destroyed, true);
});
