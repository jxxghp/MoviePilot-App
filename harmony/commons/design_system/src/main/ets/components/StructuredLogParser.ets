/**
 * 鸿蒙结构化实时日志解析器（严格对齐 Web `LoggingView.vue` 与 iOS `NativeLogParser` 4 类日志格式）：
 * 1) Python 风格：`INFO:     [MoviePilot] 2026-11-21 17:30:12,123 system.py - 消息`
 * 2) 中文方括号风格：`【INFO】2026-11-21 17:30:12,123 system.py - 消息`
 * 3) 时间戳开头：`2026-11-21 17:30:12,123 [INFO] [-] - system.py - 消息`
 * 4) 内联级别开头：`[INFO] 2026-11-21 17:30:12 [-] - system.py - 消息`
 * 并支持 ANSI 转义序列剥离、多行堆栈续行归并、`[-]` 占位关联 ID 清理。
 */
export interface HarmonyStructuredLogEntry {
  id: number;
  level: string;
  timestamp: string;
  source: string;
  message: string;
  searchableText: string;
}

const SUPPORTED_LEVELS: Set<string> = new Set([
  'TRACE', 'DEBUG', 'INFO', 'WARNING', 'ERROR', 'CRITICAL'
]);

const ANSI_REGEX: RegExp = /\u001b\[[0-9;]*[a-zA-Z]/g;
const TIMESTAMP_REGEX: RegExp = /\d{4}-\d{2}-\d{2}(?:[ T]\d{2}:\d{2}(?::\d{2})?(?:[.,]\d{3})?)?/;
const PYTHON_PREFIX_REGEX: RegExp = /^([A-Za-z]+):\s+(.*)$/;
const CN_BRACKET_PREFIX_REGEX: RegExp = /^【([^】]+)】\s*(.*)$/;
const STRUCTURED_BODY_REGEX: RegExp = /^(?:\[([^\]]+)\]\s+)?(\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(?:[.,]\d{3})?)\s+(?:\[[^\]]+\]\s+)?(?:-\s+)?([^\s\[\]]+)\s+-\s+(.*)$/;
const TIMESTAMP_FIRST_REGEX: RegExp = /^(\d{4}-\d{2}-\d{2}(?:[ T]\d{2}:\d{2}(?::\d{2})?(?:[.,]\d{3})?)?)\s+\[?([A-Za-z]+)\]?\s*(.*)$/;
const INLINE_LEVEL_REGEX: RegExp = /^\[?([A-Za-z]+)\]?:?\s+(.*)$/;
const SOURCE_DASH_BODY_REGEX: RegExp = /^(?:\[([^\]]+)\]\s+)?(?:-\s+)?([^\s\[\]]+)\s+-\s+(.*)$/;
const LEADING_CID_PREFIX_REGEX: RegExp = /^(?:\[[^\]]+\]\s+)?(?:-\s+)?/;
const DASH_SEPARATOR_REGEX: RegExp = /\s+-\s+/;

function stripAnsi(s: string): string {
  return s.replace(ANSI_REGEX, '');
}

function normalizeLevel(raw: string): string {
  const upper = raw.trim().replace(/:/g, '').toUpperCase();
  if (upper === 'WARN' || upper === 'WARNING') { return 'WARNING'; }
  if (upper === 'FATAL' || upper === 'CRITICAL') { return 'CRITICAL'; }
  if (upper === 'ERR' || upper === 'ERROR') { return 'ERROR'; }
  if (upper === 'DEBUG') { return 'DEBUG'; }
  if (upper === 'INFO') { return 'INFO'; }
  if (upper === 'TRACE') { return 'TRACE'; }
  return upper;
}

function shortTimestamp(raw: string): string {
  let trimmed = raw.trim().replace('T', ' ');
  const commaIdx = trimmed.indexOf(',');
  if (commaIdx >= 0) {
    trimmed = trimmed.slice(0, commaIdx);
  } else {
    const dotIdx = trimmed.indexOf('.');
    if (dotIdx >= 0) {
      trimmed = trimmed.slice(0, dotIdx);
    }
  }
  return trimmed;
}

function extractTimestamp(text: string): string {
  const m = TIMESTAMP_REGEX.exec(text);
  return m ? shortTimestamp(m[0]) : '';
}

function stripLeadingCidPrefix(text: string): string {
  return text.replace(LEADING_CID_PREFIX_REGEX, '').trim();
}

function extractFallbackMessage(text: string): string {
  const m = DASH_SEPARATOR_REGEX.exec(text);
  if (!m) { return text; }
  const after = m.index + m[0].length;
  const rest = text.slice(after).trim();
  return rest.length > 0 ? rest : text;
}

function formatSource(appName: string, source: string): string {
  const cleanApp = appName.trim();
  const cleanSource = source.trim();
  if (cleanApp.length === 0 || cleanApp === '-') {
    return cleanSource;
  }
  return cleanSource.length === 0 ? `[${cleanApp}]` : `[${cleanApp}] ${cleanSource}`;
}

function makeEntry(id: number, level: string, timestamp: string, source: string, message: string): HarmonyStructuredLogEntry {
  return {
    id: id,
    level: level,
    timestamp: timestamp,
    source: source,
    message: message,
    searchableText: `${level} ${timestamp} ${source} ${message}`.toLowerCase()
  };
}

function buildFromStructuredRemainder(level: string, remainder: string, id: number): HarmonyStructuredLogEntry {
  const body = remainder.trim();
  const bg = STRUCTURED_BODY_REGEX.exec(body);
  if (bg) {
    const ts = shortTimestamp(bg[2] ?? '');
    const source = formatSource(bg[1] ?? '', bg[3] ?? '');
    return makeEntry(id, level, ts, source, (bg[4] ?? '').trim());
  }
  const ts = extractTimestamp(body);
  const withoutTS = ts.length === 0 ? body : body.replace(TIMESTAMP_REGEX, '').trim();
  const sg = SOURCE_DASH_BODY_REGEX.exec(withoutTS);
  if (sg) {
    const source = formatSource(sg[1] ?? '', sg[2] ?? '');
    return makeEntry(id, level, ts, source, (sg[3] ?? '').trim());
  }
  const cleanedFallback = stripLeadingCidPrefix(withoutTS.length > 0 ? withoutTS : body);
  return makeEntry(id, level, ts, '', extractFallbackMessage(cleanedFallback.length > 0 ? cleanedFallback : body));
}

function parseSingleLine(line: string, id: number): HarmonyStructuredLogEntry | null {
  const py = PYTHON_PREFIX_REGEX.exec(line);
  if (py) {
    const level = normalizeLevel(py[1] ?? '');
    if (SUPPORTED_LEVELS.has(level)) {
      return buildFromStructuredRemainder(level, py[2] ?? '', id);
    }
  }
  const cn = CN_BRACKET_PREFIX_REGEX.exec(line);
  if (cn) {
    const level = normalizeLevel(cn[1] ?? '');
    return buildFromStructuredRemainder(level, cn[2] ?? '', id);
  }
  const tf = TIMESTAMP_FIRST_REGEX.exec(line);
  if (tf) {
    const level = normalizeLevel(tf[2] ?? '');
    if (SUPPORTED_LEVELS.has(level)) {
      const ts = shortTimestamp(tf[1] ?? '');
      const body = (tf[3] ?? '').trim();
      const sg = SOURCE_DASH_BODY_REGEX.exec(body);
      if (sg) {
        const source = formatSource(sg[1] ?? '', sg[2] ?? '');
        return makeEntry(id, level, ts, source, (sg[3] ?? '').trim());
      }
      const cleaned = stripLeadingCidPrefix(body);
      return makeEntry(id, level, ts, '', extractFallbackMessage(cleaned.length > 0 ? cleaned : body));
    }
  }
  const il = INLINE_LEVEL_REGEX.exec(line);
  if (il) {
    const level = normalizeLevel(il[1] ?? '');
    if (SUPPORTED_LEVELS.has(level)) {
      return buildFromStructuredRemainder(level, il[2] ?? '', id);
    }
  }
  return null;
}

/** 按时间顺序解析原始日志行并归并多行堆栈/续行。 */
export function parseHarmonyStructuredLogs(rawLines: string[]): HarmonyStructuredLogEntry[] {
  const entries: HarmonyStructuredLogEntry[] = [];
  let nextId = 0;
  for (let i = 0; i < rawLines.length; i++) {
    const cleaned = stripAnsi(rawLines[i]).replace(/\r/g, '');
    const trimmedEnd = cleaned.replace(/\s+$/, '');
    if (trimmedEnd.trim().length === 0) { continue; }
    const parsed = parseSingleLine(trimmedEnd, nextId);
    if (parsed) {
      entries.push(parsed);
      nextId++;
    } else if (entries.length > 0) {
      const last = entries[entries.length - 1];
      last.message = `${last.message}\n${trimmedEnd}`;
      last.searchableText = `${last.level} ${last.timestamp} ${last.source} ${last.message}`.toLowerCase();
    } else {
      entries.push(makeEntry(nextId, 'INFO', extractTimestamp(trimmedEnd), '', trimmedEnd));
      nextId++;
    }
  }
  return entries;
}

/** 根据标准化日志级别返回对应语义强调色。 */
export function harmonyLogLevelColor(level: string): string {
  const upper = level.toUpperCase();
  if (upper === 'ERROR' || upper === 'CRITICAL') { return '#E84855'; }
  if (upper === 'WARNING') { return '#F29B38'; }
  if (upper === 'DEBUG' || upper === 'TRACE') { return '#8E7BFF'; }
  return '#317AF7';
}
