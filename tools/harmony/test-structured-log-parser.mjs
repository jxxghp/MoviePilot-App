import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const etsPath = path.resolve(
  __dirname,
  '../../harmony/commons/design_system/src/main/ets/components/StructuredLogParser.ets'
);

function loadParserModule() {
  let src = fs.readFileSync(etsPath, 'utf8');
  src = src
    .replace(/export interface[\s\S]*?\n\}\n/g, '')
    .replace(/export function /g, 'function ')
    .replace(/:\s*Set<string>/g, '')
    .replace(/:\s*RegExp/g, '')
    .replace(/:\s*HarmonyStructuredLogEntry\[\]/g, '')
    .replace(/:\s*HarmonyStructuredLogEntry\s*\|\s*null/g, '')
    .replace(/:\s*HarmonyStructuredLogEntry/g, '')
    .replace(/:\s*string\[\]/g, '')
    .replace(/:\s*string/g, '')
    .replace(/:\s*number/g, '');
  const sandbox = {};
  vm.runInNewContext(`${src}\nthis.parseHarmonyStructuredLogs = parseHarmonyStructuredLogs;\nthis.harmonyLogLevelColor = harmonyLogLevelColor;`, sandbox);
  return sandbox;
}

const { parseHarmonyStructuredLogs, harmonyLogLevelColor } = loadParserModule();

test('parses Python, Chinese bracket, timestamp-first, and inline log formats', () => {
  const lines = [
    '\u001b[32mINFO:     [MoviePilot] 2026-11-21 17:30:12,123 system.py - 服务启动成功\u001b[0m',
    '【WARNING】2026-11-21 17:31:05,456 transfer.py - 检测到重复文件',
    '2026-11-21 17:32:00,789 [ERROR] [-] - plugin.py - 插件执行异常',
    '  Traceback (most recent call last):',
    '    ValueError: bad payload',
    '[DEBUG] 2026-11-21 17:33:10 [-] - scheduler.py - 调度心跳正常'
  ];
  const entries = parseHarmonyStructuredLogs(lines);
  assert.equal(entries.length, 4);

  assert.equal(entries[0].level, 'INFO');
  assert.equal(entries[0].timestamp, '2026-11-21 17:30:12');
  assert.equal(entries[0].source, '[MoviePilot] system.py');
  assert.equal(entries[0].message, '服务启动成功');

  assert.equal(entries[1].level, 'WARNING');
  assert.equal(entries[1].timestamp, '2026-11-21 17:31:05');
  assert.equal(entries[1].source, 'transfer.py');
  assert.equal(entries[1].message, '检测到重复文件');

  assert.equal(entries[2].level, 'ERROR');
  assert.equal(entries[2].timestamp, '2026-11-21 17:32:00');
  assert.equal(entries[2].source, 'plugin.py');
  assert.match(entries[2].message, /插件执行异常\n\s+Traceback/);
  assert.match(entries[2].message, /ValueError: bad payload/);

  assert.equal(entries[3].level, 'DEBUG');
  assert.equal(entries[3].timestamp, '2026-11-21 17:33:10');
  assert.equal(entries[3].source, 'scheduler.py');
  assert.equal(entries[3].message, '调度心跳正常');
});

test('maps semantic colors for log levels', () => {
  assert.equal(harmonyLogLevelColor('ERROR'), '#E84855');
  assert.equal(harmonyLogLevelColor('CRITICAL'), '#E84855');
  assert.equal(harmonyLogLevelColor('WARNING'), '#F29B38');
  assert.equal(harmonyLogLevelColor('DEBUG'), '#8E7BFF');
  assert.equal(harmonyLogLevelColor('INFO'), '#317AF7');
});
