import { getHarmonyIntlLocale, t } from '../../i18n/harmony-i18n';

export type MarkdownThemeMode = 'light' | 'dark';

export interface MarkdownBridgeEvent {
  type: string;
  height?: number;
  renderId?: number;
  code?: string;
  language?: string;
  url?: string;
  message?: string;
  text?: string;
}

export interface CodeBlockInfo {
  language: string;
  code: string;
}

export class MarkdownDocumentBridge {
  receive: (message: string) => void = () => {};

  postMessage(message: string): void {
    this.receive(message);
  }
}

export function parseMarkdownBridgeEvent(raw: string): MarkdownBridgeEvent | null {
  let parsed: Record<string, Object>;
  try {
    parsed = JSON.parse(raw) as Record<string, Object>;
  } catch {
    return null;
  }
  const eventType = parsed['type'];
  if (typeof eventType !== 'string' || !eventType) {
    return null;
  }
  const event: MarkdownBridgeEvent = { type: eventType };
  if (typeof parsed['height'] === 'number') {
    event.height = parsed['height'] as number;
  }
  if (typeof parsed['renderId'] === 'number') {
    event.renderId = parsed['renderId'] as number;
  }
  if (typeof parsed['code'] === 'string') {
    event.code = parsed['code'] as string;
  }
  if (typeof parsed['language'] === 'string') {
    event.language = parsed['language'] as string;
  }
  if (typeof parsed['url'] === 'string') {
    event.url = parsed['url'] as string;
  }
  if (typeof parsed['message'] === 'string') {
    event.message = parsed['message'] as string;
  }
  if (typeof parsed['text'] === 'string') {
    event.text = parsed['text'] as string;
  }
  return event;
}

/**
 * Fast-path detector: returns false for plain text messages so chat lists can
 * render them as lightweight native ArkUI Text without spinning up an ArkWeb instance.
 */
export function needsRichMarkdown(text: string): boolean {
  if (!text) {
    return false;
  }
  if (text.includes('```')) {
    return true;
  }
  if (text.includes('$$') || /\$[^\$\n]+\$/.test(text)) {
    return true;
  }
  if (/(^|\n)#{1,6}\s/.test(text)) {
    return true;
  }
  if (/(^|\n)\s*[-*+]\s+/.test(text) || /(^|\n)\s*\d+\.\s+/.test(text)) {
    return true;
  }
  if (/(^|\n)>\s/.test(text)) {
    return true;
  }
  if (text.includes('|') && /(^|\n)\s*\|?[\s:-]+\|/.test(text)) {
    return true;
  }
  if (/`[^`\n]+`/.test(text) || /\*\*[^*\n]+\*\*/.test(text) || /\[[^\]]+\]\([^)\s]+\)/.test(text)) {
    return true;
  }
  return false;
}

export function extractCodeBlocks(text: string): CodeBlockInfo[] {
  const blocks: CodeBlockInfo[] = [];
  const lines = text.replace(/\r\n/g, '\n').split('\n');
  let inFence = false;
  let lang = '';
  let buf: string[] = [];
  for (const line of lines) {
    if (!inFence) {
      if (line.startsWith('```')) {
        inFence = true;
        lang = line.slice(3).trim();
        buf = [];
      }
    } else if (line.trim() === '```') {
      blocks.push({ language: lang, code: buf.join('\n') });
      inFence = false;
      lang = '';
      buf = [];
    } else {
      buf.push(line);
    }
  }
  return blocks;
}

export function estimateMarkdownInitialHeight(content: string, fontSize: number): number {
  const lines = content.split('\n');
  const approxLines = Math.max(2, Math.min(40, lines.length + Math.ceil(content.length / 44)));
  const linePx = Math.round(fontSize * 1.55);
  return Math.max(48, Math.min(480, approxLines * linePx + 16));
}

export function buildMarkdownRenderScript(
  content: string,
  isDark: boolean,
  fontSize: number,
  renderId: number
): string {
  const payload: Record<string, Object> = {
    'content': content,
    'theme': isDark ? 'dark' : 'light',
    'fontSize': fontSize,
    'renderId': renderId,
    'copyLabel': t('session.markdown.copy'),
    'shareLabel': t('session.markdown.share'),
    'quoteLabel': t('session.markdown.quoteReply'),
    'lang': getHarmonyIntlLocale()
  };
  return `window.__orcaRenderMarkdown && window.__orcaRenderMarkdown(${JSON.stringify(payload)});void 0`;
}
