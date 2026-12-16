import { HomeRow } from '../mobile/orca-mobile';

export const ACTIVITY_PRIORITY_NEEDS_YOU = 0;
export const ACTIVITY_PRIORITY_UNREAD = 1;
export const ACTIVITY_PRIORITY_WORKING = 2;
export const ACTIVITY_PRIORITY_IDLE = 3;
export const ACTIVITY_PRIORITY_OFFLINE = 4;

// The compact card must surface actionable rows before completed unread rows.
export function widgetPriority(tone: string): number {
  return tone === 'attention' ? 0 : (tone === 'running' ? 1 : 2);
}

const BARE_WORKING_LABELS: ReadonlySet<string> = new Set([
  'working',
  'running',
  '运行中',
  '工作中',
  '处理中',
  '执行中'
]);

function normalizedStatusWord(raw: string | undefined): string {
  return (raw ?? '').trim().toLowerCase();
}

function stripTrailingEllipsis(text: string): string {
  return text.trim().replace(/(?:\.{3}|…)+$/g, '').trim();
}

export function isNeedsYouActivityRow(row: HomeRow): boolean {
  if (row.offline || row.stale) {
    return false;
  }
  if ((row.needsYou ?? 0) > 0 || row.asking === true) {
    return true;
  }
  const st = normalizedStatusWord(row.state);
  const dot = normalizedStatusWord(row.dot);
  return st === 'waiting' ||
    st === 'blocked' ||
    st === 'permission' ||
    st === 'needs-you' ||
    st === 'needs_you' ||
    dot === 'waiting' ||
    dot === 'blocked' ||
    dot === 'permission';
}

export function isWorkingActivityRow(row: HomeRow, isBot: boolean): boolean {
  if (row.offline || row.stale || (isBot && row.paused)) {
    return false;
  }
  const st = normalizedStatusWord(row.state);
  const dot = normalizedStatusWord(row.dot);
  if (st === 'done' || st === 'completed' || st === 'idle' || st === 'failed' || st === 'cancelled') {
    return false;
  }
  return st === 'working' ||
    st === 'monitoring' ||
    st === 'running' ||
    st === 'streaming' ||
    dot === 'working' ||
    dot === 'monitoring' ||
    dot === 'running';
}

/**
 * Ranks Activity/Feed rows in the same tier order as upstream Agent Activity (#58994):
 * needs-you (0) > unread (1) > working (2) > idle (3) > offline/stale (4).
 */
export function activityRowPriority(row: HomeRow, isBot: boolean): number {
  if (row.offline || row.stale) {
    return ACTIVITY_PRIORITY_OFFLINE;
  }
  if (isNeedsYouActivityRow(row)) {
    return ACTIVITY_PRIORITY_NEEDS_YOU;
  }
  if (row.unread === true) {
    return ACTIVITY_PRIORITY_UNREAD;
  }
  if (isWorkingActivityRow(row, isBot)) {
    return ACTIVITY_PRIORITY_WORKING;
  }
  return ACTIVITY_PRIORITY_IDLE;
}

export function compareActivityRows(a: HomeRow, b: HomeRow, isBot: boolean): number {
  const priorityDiff = activityRowPriority(a, isBot) - activityRowPriority(b, isBot);
  if (priorityDiff !== 0) {
    return priorityDiff;
  }
  const activityDiff = (b.activityAt ?? 0) - (a.activityAt ?? 0);
  if (activityDiff !== 0) {
    return activityDiff;
  }
  return a.title.localeCompare(b.title);
}

/** True when a status line only says bare "Working..." / "运行中..." without a concrete step or duration. */
export function isRedundantWorkingCopy(text: string): boolean {
  const stripped = stripTrailingEllipsis(text).toLowerCase();
  if (!stripped) {
    return false;
  }
  return BARE_WORKING_LABELS.has(stripped);
}

const TOOL_PREVIEW_TEXT_KEYS: ReadonlyArray<string> = [
  'toolsummary',
  'summary',
  'prompt',
  'message',
  'description',
  'commandline',
  'command',
  'cmd',
  'query',
  'pattern',
  'path',
  'filepath',
  'url',
  'role',
  'task',
  'action',
  'reason',
  'content'
];

function unescapeJsonPreviewString(raw: string): string {
  return raw
    .replace(/\\n/g, ' ')
    .replace(/\\r/g, ' ')
    .replace(/\\t/g, ' ')
    .replace(/\\"/g, '"')
    .replace(/\\\\/g, '\\')
    .replace(/\s+/g, ' ')
    .trim();
}

function formatDurationSecondsShort(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds <= 0) {
    return '';
  }
  const total = Math.round(seconds);
  if (total < 60) {
    return `${total}s`;
  }
  const mins = Math.floor(total / 60);
  if (mins < 60) {
    const remSec = total % 60;
    return remSec > 0 ? `${mins}m ${remSec}s` : `${mins}m`;
  }
  const hours = Math.floor(mins / 60);
  const remMin = mins % 60;
  if (hours < 24) {
    return remMin > 0 ? `${hours}h ${remMin}m` : `${hours}h`;
  }
  const days = Math.floor(hours / 24);
  const remHours = hours % 24;
  return remHours > 0 ? `${days}d ${remHours}h` : `${days}d`;
}

const MAX_TOOL_DETAIL_SCAN_LEN = 2048;
const MAX_TOOL_DETAIL_FALLBACK_LEN = 160;
const MAX_TOOL_DETAIL_CACHE_ENTRIES = 256;
const toolDetailPreviewCache: Map<string, string> = new Map();

function compactFallbackToolDetail(text: string): string {
  const collapsed = text.replace(/\s+/g, ' ').trim();
  if (collapsed.length <= MAX_TOOL_DETAIL_FALLBACK_LEN) {
    return collapsed;
  }
  return `${collapsed.slice(0, MAX_TOOL_DETAIL_FALLBACK_LEN - 1)}…`;
}

function extractJsonFieldsForPreview(jsonText: string): Map<string, string> {
  const fields: Map<string, string> = new Map();
  const bounded = jsonText.length > MAX_TOOL_DETAIL_SCAN_LEN
    ? jsonText.slice(0, MAX_TOOL_DETAIL_SCAN_LEN)
    : jsonText;
  if (jsonText.length <= MAX_TOOL_DETAIL_SCAN_LEN) {
    try {
      const parsed: Object = JSON.parse(bounded) as Object;
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        const rec = parsed as Record<string, Object>;
        const keys = Object.keys(rec);
        for (let i = 0; i < keys.length; i++) {
          const k = keys[i];
          const v = rec[k];
          if (typeof v === 'string') {
            const clean = v.replace(/\s+/g, ' ').trim();
            if (clean) {
              fields.set(k.toLowerCase(), clean);
            }
          } else if (typeof v === 'number' || typeof v === 'boolean') {
            fields.set(k.toLowerCase(), String(v));
          }
        }
        return fields;
      }
    } catch {
      // Truncated JSON preview from host: extract key/value pairs best-effort.
    }
  }

  const stringPairRe = /"([A-Za-z0-9_.-]+)"\s*:\s*"((?:\\.|[^"\\])*)(?:"|$)/g;
  let strMatch: RegExpExecArray | null = stringPairRe.exec(bounded);
  while (strMatch !== null) {
    const key = strMatch[1].toLowerCase();
    const val = unescapeJsonPreviewString(strMatch[2]);
    if (val && !fields.has(key)) {
      fields.set(key, val);
    }
    strMatch = stringPairRe.exec(bounded);
  }

  const scalarPairRe = /"([A-Za-z0-9_.-]+)"\s*:\s*(-?\d+(?:\.\d+)?|true|false)\b/g;
  let numMatch: RegExpExecArray | null = scalarPairRe.exec(bounded);
  while (numMatch !== null) {
    const key = numMatch[1].toLowerCase();
    if (!fields.has(key)) {
      fields.set(key, numMatch[2]);
    }
    numMatch = scalarPairRe.exec(bounded);
  }

  return fields;
}

function compactPathPreview(pathVal: string): string {
  const normalized = pathVal.replace(/\\/g, '/').replace(/\/+$/, '');
  const idx = normalized.lastIndexOf('/');
  return idx >= 0 && idx < normalized.length - 1 ? normalized.slice(idx + 1) : pathVal;
}

function computeReadableToolDetail(text: string): string {
  let toolPrefix = '';
  let jsonBody = text;
  const prefixMatch = /^([A-Za-z0-9_.-]{1,48}):\s*([{\[][\s\S]*)$/.exec(text);
  if (prefixMatch) {
    toolPrefix = prefixMatch[1];
    jsonBody = prefixMatch[2].trim();
  } else if (!text.startsWith('{')) {
    return text;
  }

  const fields = extractJsonFieldsForPreview(jsonBody);
  if (fields.size === 0) {
    return compactFallbackToolDetail(text);
  }

  const parts: string[] = [];
  const durationRaw = fields.get('durationseconds');
  if (durationRaw) {
    const formattedDuration = formatDurationSecondsShort(Number(durationRaw));
    if (formattedDuration) {
      parts.push(formattedDuration);
    }
  }
  const cronRaw = fields.get('cronexpression');
  if (cronRaw) {
    parts.push(cronRaw);
  }

  let primary = '';
  for (let i = 0; i < TOOL_PREVIEW_TEXT_KEYS.length; i++) {
    const key = TOOL_PREVIEW_TEXT_KEYS[i];
    const val = fields.get(key);
    if (val) {
      primary = (key === 'path' || key === 'filepath') ? compactPathPreview(val) : val;
      break;
    }
  }
  if (primary) {
    parts.push(primary);
  }

  if (parts.length === 0) {
    let count = 0;
    fields.forEach((val: string, key: string) => {
      if (count < 2) {
        parts.push(`${key}=${val}`);
        count++;
      }
    });
  }

  const summary = parts.join(' · ');
  if (!summary) {
    return compactFallbackToolDetail(text);
  }
  if (!toolPrefix) {
    return summary;
  }
  return parts.length > 1 ? `${toolPrefix} · ${summary}` : `${toolPrefix}: ${summary}`;
}

export function formatReadableToolDetail(text: string): string {
  if (!text) {
    return text;
  }
  const cached = toolDetailPreviewCache.get(text);
  if (cached !== undefined) {
    return cached;
  }
  const formatted = computeReadableToolDetail(text);
  if (text.length <= MAX_TOOL_DETAIL_SCAN_LEN * 2) {
    if (toolDetailPreviewCache.size >= MAX_TOOL_DETAIL_CACHE_ENTRIES) {
      const oldest = toolDetailPreviewCache.keys().next().value as string | undefined;
      if (oldest !== undefined) {
        toolDetailPreviewCache.delete(oldest);
      }
    }
    toolDetailPreviewCache.set(text, formatted);
  }
  return formatted;
}

/**
 * Drops duplicate status copy under a status pill, section header, or "Working for ..." indicator
 * while preserving concrete steps, messages, and elapsed-time labels.
 */
export function sanitizeActivityDetail(
  detail: string | undefined,
  existingLabel: string | undefined,
  suppressBareWorking: boolean
): string {
  const trimmed = formatReadableToolDetail((detail ?? '').trim());
  if (!trimmed) {
    return '';
  }
  const normalizedDetail = stripTrailingEllipsis(trimmed).toLowerCase();
  const normalizedExisting = stripTrailingEllipsis(existingLabel ?? '').toLowerCase();
  if (normalizedExisting && normalizedDetail === normalizedExisting) {
    return '';
  }
  if (suppressBareWorking && isRedundantWorkingCopy(trimmed)) {
    return '';
  }
  return trimmed;
}
