import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';

const root = new URL('../../', import.meta.url);
const page = fs.readFileSync(new URL('harmony/features/agent/src/main/ets/AgentChatPage.ets', root), 'utf8');
const repository = fs.readFileSync(new URL('harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets', root), 'utf8');
const transport = fs.readFileSync(new URL('harmony/commons/core_rust_bridge/src/main/ets/network/NativeRcpTransport.ets', root), 'utf8');

test('Harmony AI attachment uses the shared 32 MiB contract and rejects truncation', () => {
  assert.match(repository, /AGENT_ATTACHMENT_MAX_BYTES:\s*number\s*=\s*32 \* 1024 \* 1024/);
  assert.match(page, /stat\.size\s*>\s*AGENT_ATTACHMENT_MAX_BYTES/);
  assert.match(page, /while \(offset < stat\.size\)/);
  assert.match(page, /offset !== stat\.size/);
  assert.doesNotMatch(page, /Math\.min\(stat\.size,\s*20 \* 1024 \* 1024\)/);
});

test('Harmony AI upload binds the active session and validates server size', () => {
  assert.match(repository, /formFields\['session_id'\]\s*=\s*sessionId/);
  assert.match(repository, /serverSize !== bytes\.length/);
  assert.match(transport, /formFields: Record<string, string> = \{\}/);
  assert.match(page, /uploadAgentAttachment\(bytes, fileName, mimeType, this\.activeSessionId\)/);
});

test('Harmony AI attachment references resolve through the protected API path', () => {
  assert.match(repository, /clean\.startsWith\('message\/agent\/file\/'\)/);
  assert.match(repository, /\$\{this\.baseUrl\}\/api\/v1\/\$\{clean\}/);
  assert.match(repository, /fetchAgentAttachmentBytes/);
  assert.match(repository, /data\.byteLength !== attachment\.sizeBytes/);
});
