import { unifiedDataChannel } from '@kit.ArkData';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { pasteboard } from '@kit.BasicServicesKit';
import { t } from '../../i18n/harmony-i18n';
import { systemKits } from '../../platform/system-kits-facade';
import { orcaContextMenuOptions } from '../../ui/OrcaMotion';
import { OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTypography } from '../../ui/OrcaTheme';
import {
  buildMarkdownRenderScript,
  estimateMarkdownInitialHeight,
  MarkdownDocumentBridge,
  parseMarkdownBridgeEvent
} from './markdown-bridge';
import { createQuoteEditMenuOptions } from '../composer/quote-reply';
import { CodeBlockCard } from './CodeBlockCard';

interface MdInlineSpan {
  kind: 'text' | 'bold' | 'italic' | 'code' | 'strike' | 'link';
  text: string;
  url: string;
  bold?: boolean;
}

interface MdTableData {
  headers: string[];
  rows: string[][];
}

interface MdBlock {
  kind: 'heading' | 'paragraph' | 'code' | 'quote' | 'list' | 'table' | 'hr';
  level: number;
  text: string;
  language: string;
  ordered: boolean;
  items: string[];
  table?: MdTableData;
}

function stripCodeForMathCheck(text: string): string {
  // Remove fenced code blocks and inline code so shell/python $VAR never spawns ArkWeb.
  return text.replace(/```[\s\S]*?```/g, '').replace(/`[^`\n]+`/g, '');
}

function needsWebMarkdown(text: string): boolean {
  if (!text) {
    return false;
  }
  if (text.includes('```mermaid') || text.includes('```MERMAID')) {
    return true;
  }
  if (/!\[[^\]]*\]\([^)]+\)/.test(text)) {
    return true;
  }
  if (text.includes('$')) {
    const proseOnly = stripCodeForMathCheck(text);
    if (proseOnly.includes('$$')) {
      return true;
    }
    // Inline LaTeX: $...$ with non-whitespace inner boundaries and not plain currency ($10 ... $20).
    if (/(?:^|[^\\$])\$(?!\s)(?!\d+(?:[.,]\d+)?(?:\s|$))[^\s$\n](?:[^$\n]*[^\s$\n])?\$(?!\d)/.test(proseOnly)) {
      return true;
    }
  }
  return false;
}

function parseInlineMarkdown(raw: string): MdInlineSpan[] {
  const spans: MdInlineSpan[] = [];
  if (!raw) {
    return spans;
  }
  const tokenRegex = /(`[^`\n]+`|\[[^\]\n]+\]\([^)\s]+\)|\*\*[^*\n]+\*\*|__[^_\n]+__|~~[^~\n]+~~|\*[^*\n]+\*|(?:^|\s)_[^_\n]+_(?=\s|$|[.,!?;:])|https?:\/\/[^\s<>)"]+)/g;
  let lastIdx = 0;
  let match: RegExpExecArray | null = tokenRegex.exec(raw);
  while (match !== null) {
    let tokenStart = match.index;
    let token = match[0];
    // Preserve leading whitespace if matched by the underscore italic prefix
    if (token.length > 1 && (token.startsWith(' _') || token.startsWith('\t_'))) {
      tokenStart += 1;
      token = token.slice(1);
    }
    if (tokenStart > lastIdx) {
      spans.push({ kind: 'text', text: raw.slice(lastIdx, tokenStart), url: '' });
    }
    if (token.startsWith('`') && token.endsWith('`') && token.length >= 2) {
      spans.push({ kind: 'code', text: token.slice(1, -1), url: '' });
    } else if (token.startsWith('[') && token.includes('](') && token.endsWith(')')) {
      const splitIdx = token.indexOf('](');
      const label = token.slice(1, splitIdx);
      const url = token.slice(splitIdx + 2, -1);
      spans.push({ kind: 'link', text: label, url: url });
    } else if (
      (token.startsWith('**') && token.endsWith('**') && token.length > 4) ||
      (token.startsWith('__') && token.endsWith('__') && token.length > 4)
    ) {
      const inner = token.slice(2, -2);
      if (inner.includes('`') || inner.includes('](')) {
        const nested = parseInlineMarkdown(inner);
        for (let nIdx = 0; nIdx < nested.length; nIdx++) {
          const item = nested[nIdx];
          if (item.kind === 'text') {
            spans.push({ kind: 'bold', text: item.text, url: '' });
          } else {
            spans.push({ kind: item.kind, text: item.text, url: item.url, bold: true });
          }
        }
      } else {
        spans.push({ kind: 'bold', text: inner, url: '' });
      }
    } else if (token.startsWith('~~') && token.endsWith('~~') && token.length > 4) {
      spans.push({ kind: 'strike', text: token.slice(2, -2), url: '' });
    } else if (
      (token.startsWith('*') && token.endsWith('*') && token.length > 2) ||
      (token.startsWith('_') && token.endsWith('_') && token.length > 2)
    ) {
      spans.push({ kind: 'italic', text: token.slice(1, -1), url: '' });
    } else if (token.startsWith('http://') || token.startsWith('https://')) {
      spans.push({ kind: 'link', text: token, url: token });
    } else {
      spans.push({ kind: 'text', text: token, url: '' });
    }
    lastIdx = tokenRegex.lastIndex;
    match = tokenRegex.exec(raw);
  }
  if (lastIdx < raw.length) {
    spans.push({ kind: 'text', text: raw.slice(lastIdx), url: '' });
  }
  return spans;
}

function splitTableRow(line: string): string[] {
  let trimmed = line.trim();
  if (trimmed.startsWith('|')) {
    trimmed = trimmed.slice(1);
  }
  if (trimmed.endsWith('|')) {
    trimmed = trimmed.slice(0, -1);
  }
  return trimmed.split('|').map((cell: string) => cell.trim());
}

function parseMarkdownBlocks(raw: string): MdBlock[] {
  const blocks: MdBlock[] = [];
  const lines = raw.replace(/\r\n/g, '\n').split('\n');
  let i = 0;
  while (i < lines.length) {
    const line = lines[i];
    if (/^\s*$/.test(line)) {
      i++;
      continue;
    }

    // Fenced code block ```
    const fenceMatch = line.match(/^```([A-Za-z0-9_+.-]*)\s*$/);
    if (fenceMatch) {
      const lang = fenceMatch[1] ?? '';
      const codeLines: string[] = [];
      i++;
      while (i < lines.length && !/^```\s*$/.test(lines[i])) {
        codeLines.push(lines[i]);
        i++;
      }
      if (i < lines.length) {
        i++;
      }
      blocks.push({
        kind: 'code',
        level: 0,
        text: codeLines.join('\n'),
        language: lang,
        ordered: false,
        items: []
      });
      continue;
    }

    // Heading # .. ######
    const headingMatch = line.match(/^(#{1,6})\s+(.+)$/);
    if (headingMatch) {
      blocks.push({
        kind: 'heading',
        level: headingMatch[1].length,
        text: headingMatch[2].trim(),
        language: '',
        ordered: false,
        items: []
      });
      i++;
      continue;
    }

    // Horizontal rule
    if (/^(\*{3,}|-{3,}|_{3,})\s*$/.test(line)) {
      blocks.push({
        kind: 'hr',
        level: 0,
        text: '',
        language: '',
        ordered: false,
        items: []
      });
      i++;
      continue;
    }

    // Blockquote >
    if (/^>\s?/.test(line)) {
      const qLines: string[] = [];
      while (i < lines.length && /^>\s?/.test(lines[i])) {
        qLines.push(lines[i].replace(/^>\s?/, ''));
        i++;
      }
      blocks.push({
        kind: 'quote',
        level: 0,
        text: qLines.join('\n'),
        language: '',
        ordered: false,
        items: qLines
      });
      continue;
    }

    // GFM Table
    if (
      line.includes('|') &&
      i + 1 < lines.length &&
      /^\s*\|?[\s:-]+\|[\s|:-]*$/.test(lines[i + 1])
    ) {
      const headers = splitTableRow(line);
      i += 2;
      const rows: string[][] = [];
      while (i < lines.length && lines[i].includes('|') && !/^\s*$/.test(lines[i])) {
        rows.push(splitTableRow(lines[i]));
        i++;
      }
      blocks.push({
        kind: 'table',
        level: 0,
        text: '',
        language: '',
        ordered: false,
        items: [],
        table: { headers: headers, rows: rows }
      });
      continue;
    }

    // Unordered list / task list
    if (/^\s*[-*+]\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*[-*+]\s+/.test(lines[i])) {
        items.push(lines[i].replace(/^\s*[-*+]\s+/, ''));
        i++;
      }
      blocks.push({
        kind: 'list',
        level: 0,
        text: '',
        language: '',
        ordered: false,
        items: items
      });
      continue;
    }

    // Ordered list
    if (/^\s*\d+\.\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
        items.push(lines[i].replace(/^\s*\d+\.\s+/, ''));
        i++;
      }
      blocks.push({
        kind: 'list',
        level: 0,
        text: '',
        language: '',
        ordered: true,
        items: items
      });
      continue;
    }

    // Paragraph
    const pLines: string[] = [line];
    i++;
    while (
      i < lines.length &&
      !/^\s*$/.test(lines[i]) &&
      !/^(```|#{1,6}\s|>\s?|\s*[-*+]\s+|\s*\d+\.\s+|(\*{3,}|-{3,}|_{3,})\s*$)/.test(lines[i])
    ) {
      if (
        lines[i].includes('|') &&
        i + 1 < lines.length &&
        /^\s*\|?[\s:-]+\|[\s|:-]*$/.test(lines[i + 1])
      ) {
        break;
      }
      pLines.push(lines[i]);
      i++;
    }
    blocks.push({
      kind: 'paragraph',
      level: 0,
      text: pLines.join('\n'),
      language: '',
      ordered: false,
      items: []
    });
  }
  return blocks;
}

interface CachedInlineMarkdown {
  spans: MdInlineSpan[];
  plainText: string;
}

const INLINE_MARKDOWN_CACHE_LIMIT = 256;
const inlineMarkdownCache: Map<string, CachedInlineMarkdown> = new Map<string, CachedInlineMarkdown>();

function getCachedInlineMarkdown(raw: string): CachedInlineMarkdown {
  const cached = inlineMarkdownCache.get(raw);
  if (cached !== undefined) {
    inlineMarkdownCache.delete(raw);
    inlineMarkdownCache.set(raw, cached);
    return cached;
  }
  const spans = parseInlineMarkdown(raw);
  let plainText = '';
  for (let i = 0; i < spans.length; i++) {
    plainText += spans[i].text;
  }
  const entry: CachedInlineMarkdown = { spans, plainText };
  if (inlineMarkdownCache.size >= INLINE_MARKDOWN_CACHE_LIMIT) {
    for (const oldestKey of inlineMarkdownCache.keys()) {
      inlineMarkdownCache.delete(oldestKey);
      break;
    }
  }
  inlineMarkdownCache.set(raw, entry);
  return entry;
}

const MARKDOWN_BLOCK_CACHE_LIMIT = 64;
const markdownBlockCache: Map<string, MdBlock[]> = new Map<string, MdBlock[]>();

function getCachedMarkdownBlocks(raw: string): MdBlock[] {
  const cached = markdownBlockCache.get(raw);
  if (cached !== undefined) {
    markdownBlockCache.delete(raw);
    markdownBlockCache.set(raw, cached);
    return cached;
  }
  const parsed = parseMarkdownBlocks(raw);
  if (markdownBlockCache.size >= MARKDOWN_BLOCK_CACHE_LIMIT) {
    for (const oldestKey of markdownBlockCache.keys()) {
      markdownBlockCache.delete(oldestKey);
      break;
    }
  }
  markdownBlockCache.set(raw, parsed);
  return parsed;
}

@ComponentV2
export struct MarkdownMessageView {
  @Param content: string = '';
  @Param isDark: boolean = false;
  @Param fontSize: number = 15;
  @Param role: string = 'assistant';
  @Param forceRich: boolean = false;
  @Param showBubble: boolean = true;
  @Param isBot: boolean = false;
  @Param quoteEnabled: boolean = false;

  @Event onCopyCode: (code: string, language: string) => void = () => {};
  @Event onShareCode: (code: string, language: string) => void = () => {};
  @Event onOpenLink: (url: string) => void = () => {};
  @Event onHeightChange: (height: number) => void = () => {};
  @Event onQuoteText: (text: string) => void = () => {};

  // Lazy-init ArkWeb controller so plain/native markdown rows never hit Chromium NDK on UI thread.
  private controller: webview.WebviewController | null = null;
  private bridge: MarkdownDocumentBridge | null = null;
  private live: boolean = false;
  private webReady: boolean = false;
  private renderSeq: number = 0;

  @Local private webHeight: number = 64;
  @Local private useFallbackNative: boolean = false;

  private ensureWebController(): webview.WebviewController {
    if (this.controller === null) {
      this.controller = new webview.WebviewController();
    }
    return this.controller;
  }

  private ensureBridge(): MarkdownDocumentBridge {
    if (this.bridge === null) {
      this.bridge = new MarkdownDocumentBridge();
      this.bridge.receive = (message: string) => this.handleBridgeMessage(message);
    }
    return this.bridge;
  }

  aboutToAppear(): void {
    this.live = true;
    if (this.shouldUseRichWeb()) {
      this.webHeight = estimateMarkdownInitialHeight(this.content, this.fontSize);
      this.ensureBridge();
    }
  }

  aboutToDisappear(): void {
    this.live = false;
    this.webReady = false;
    if (this.bridge !== null) {
      this.bridge.receive = () => {};
    }
  }

  private shouldUseRichWeb(): boolean {
    if (this.useFallbackNative) {
      return false;
    }
    return this.forceRich || needsWebMarkdown(this.content);
  }

  @Monitor('content', 'isDark', 'fontSize')
  onRenderPropsChanged(): void {
    if (!this.live || !this.webReady || !this.shouldUseRichWeb()) {
      return;
    }
    this.pushRenderPayload();
  }

  private pushRenderPayload(): void {
    if (this.controller === null) {
      return;
    }
    this.renderSeq++;
    const script = buildMarkdownRenderScript(this.content, this.isDark, this.fontSize, this.renderSeq);
    this.controller.runJavaScript(script).catch(() => {});
  }

  private handleBridgeMessage(raw: string): void {
    if (!this.live) {
      return;
    }
    const event = parseMarkdownBridgeEvent(raw);
    if (!event) {
      return;
    }
    if (event.type === 'ready') {
      this.webReady = true;
      this.pushRenderPayload();
    } else if (event.type === 'height' && typeof event.height === 'number' && event.height > 0) {
      const clamped = Math.max(28, Math.min(4800, Math.ceil(event.height)));
      if (Math.abs(clamped - this.webHeight) >= 2) {
        this.webHeight = clamped;
        this.onHeightChange(clamped);
      }
    } else if (event.type === 'copy-code' && typeof event.code === 'string') {
      const code = event.code;
      const lang = event.language ?? '';
      pasteboard.getSystemPasteboard()
        .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code))
        .then(() => {
          if (this.live) {
            this.onCopyCode(code, lang);
          }
        })
        .catch(() => {
          if (this.live) {
            this.onCopyCode(code, lang);
          }
        });
    } else if (event.type === 'share-code' && typeof event.code === 'string') {
      this.onShareCode(event.code, event.language ?? '');
    } else if (event.type === 'open-link' && typeof event.url === 'string') {
      this.onOpenLink(event.url);
    } else if (event.type === 'quote-text' && typeof event.text === 'string' && this.quoteEnabled) {
      const quoted = event.text.trim();
      if (quoted.length > 0) {
        this.onQuoteText(quoted);
      }
    }
  }

  private headingFontSize(level: number): number {
    if (level <= 1) {
      return this.fontSize + 5;
    }
    if (level === 2) {
      return this.fontSize + 3;
    }
    if (level === 3) {
      return this.fontSize + 1;
    }
    return this.fontSize;
  }

  private baseTextColor(): Resource {
    if (this.role === 'reasoning') {
      return $r('app.color.orca_muted');
    }
    if (this.role === 'error') {
      return $r('app.color.orca_destructive');
    }
    return $r('app.color.orca_foreground');
  }

  private isBubbleActive(): boolean {
    if (this.role === 'user') {
      return true;
    }
    return this.showBubble && this.role !== 'reasoning' && this.role !== 'system';
  }

  private bubbleBackground(): ResourceColor {
    if (this.role === 'user') {
      return $r('app.color.orca_chat_user_surface');
    }
    if (this.isBubbleActive()) {
      return $r('app.color.orca_chat_panel');
    }
    return Color.Transparent;
  }

  private bubbleBorderColor(): Resource {
    if (this.role === 'user') {
      return $r('app.color.orca_chat_user_border');
    }
    if (this.role === 'error') {
      return $r('app.color.orca_destructive');
    }
    if (this.role === 'warning') {
      return $r('app.color.orca_question');
    }
    if (this.role === 'plan') {
      return $r('app.color.orca_blue');
    }
    return $r('app.color.orca_border');
  }

  private bubblePadding(): Padding {
    if (this.role === 'user') {
      return { left: 14, right: 14, top: 10, bottom: 10 };
    }
    if (this.isBubbleActive()) {
      return { left: 14, right: 14, top: 12, bottom: 12 };
    }
    return { left: 0, right: 0, top: 0, bottom: 0 };
  }

  private inlinePlainText(raw: string): string {
    return getCachedInlineMarkdown(raw).plainText;
  }

  @Builder
  private inlineTextView(
    raw: string,
    customSize?: number,
    customWeight?: FontWeight,
    customColor?: Resource,
    fillWidth: boolean = false,
    breakLongRuns: boolean = false
  ) {
    Text() {
      ForEach(getCachedInlineMarkdown(raw).spans, (span: MdInlineSpan) => {
        if (span.kind === 'code') {
          Span(span.text)
            .fontFamily(OrcaTypography.MONO_FAMILY)
            .fontSize(Math.max(12, (customSize ?? this.fontSize) - 1))
            .fontWeight(span.bold ? FontWeight.Bold : (customWeight ?? FontWeight.Normal))
            .fontColor($r('app.color.orca_blue'))
        } else if (span.kind === 'bold') {
          Span(span.text)
            .fontWeight(FontWeight.Bold)
        } else if (span.kind === 'italic') {
          Span(span.text)
            .fontStyle(FontStyle.Italic)
            .fontWeight(span.bold ? FontWeight.Bold : (customWeight ?? FontWeight.Normal))
        } else if (span.kind === 'strike') {
          Span(span.text)
            .fontWeight(span.bold ? FontWeight.Bold : (customWeight ?? FontWeight.Normal))
            .decoration({ type: TextDecorationType.LineThrough, color: $r('app.color.orca_muted') })
        } else if (span.kind === 'link') {
          Span(span.text)
            .fontWeight(span.bold ? FontWeight.Bold : (customWeight ?? FontWeight.Normal))
            .fontColor($r('app.color.orca_blue'))
            .decoration({ type: TextDecorationType.Underline, color: $r('app.color.orca_blue') })
            .onClick(() => {
              if (span.url) {
                this.onOpenLink(span.url);
              }
            })
        } else {
          Span(span.text)
        }
      }, (span: MdInlineSpan, idx: number) => `${idx}:${span.kind}:${span.bold ? 1 : 0}:${span.text.length}`)
    }
    .width(fillWidth ? '100%' : undefined)
    .constraintSize({ maxWidth: '100%' })
    .wordBreak(breakLongRuns ? WordBreak.BREAK_ALL : WordBreak.BREAK_WORD)
    .fontSize(customSize ?? this.fontSize)
    .lineHeight(Math.round((customSize ?? this.fontSize) * 1.48))
    .fontWeight(customWeight ?? FontWeight.Normal)
    .fontColor(customColor ?? this.baseTextColor())
    .copyOption(CopyOptions.LocalDevice)
    .editMenuOptions(
      createQuoteEditMenuOptions(
        this.inlinePlainText(raw),
        this.quoteEnabled,
        (selected: string) => this.onQuoteText(selected)
      )
    )
  }

  @Builder
  private listItemView(itemText: string, ordered: boolean, itemIndex: number) {
    Row({ space: 8 }) {
      if (!ordered && /^\[([ xX])\]\s+/.test(itemText)) {
        SymbolGlyph(
          $r(
            /^\[[xX]\]\s+/.test(itemText)
              ? 'sys.symbol.checkmark_square_fill'
              : 'sys.symbol.checkmark_square'
          )
        )
          .fontSize(15)
          .fontColor([
            /^\[[xX]\]\s+/.test(itemText)
              ? $r('app.color.orca_blue')
              : $r('app.color.orca_muted')
          ])
          .margin({ top: 3 })
        Column() {
          this.inlineTextView(itemText.replace(/^\[([ xX])\]\s+/, ''), undefined, undefined, undefined, true)
        }
        .layoutWeight(1)
        .constraintSize({ minWidth: 0 })
        .alignItems(HorizontalAlign.Start)
      } else {
        Text(ordered ? `${itemIndex + 1}.` : '•')
          .fontSize(this.fontSize)
          .lineHeight(Math.round(this.fontSize * 1.48))
          .fontWeight(ordered ? FontWeight.Medium : FontWeight.Bold)
          .fontColor($r('app.color.orca_muted'))
          .constraintSize({ minWidth: ordered ? 18 : 10 })
        Column() {
          this.inlineTextView(itemText, undefined, undefined, undefined, true)
        }
        .layoutWeight(1)
        .constraintSize({ minWidth: 0 })
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: '100%' })
    .alignItems(VerticalAlign.Top)
    .padding({ left: 2 })
  }

  @Builder
  private tableBlockView(tableData: MdTableData) {
    Scroll() {
      Column() {
        Row() {
          ForEach(tableData.headers, (header: string, colIdx: number) => {
            Column() {
              this.inlineTextView(header, Math.max(12, this.fontSize - 1), FontWeight.Bold)
            }
            .constraintSize({ minWidth: 96, maxWidth: 220 })
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .border({
              width: { right: colIdx < tableData.headers.length - 1 ? 0.5 : 0 },
              color: $r('app.color.orca_separator')
            })
            .alignItems(HorizontalAlign.Start)
          }, (header: string, colIdx: number) => `th:${colIdx}:${header}`)
        }
        .backgroundColor($r('app.color.orca_chat_panel'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_separator') })

        ForEach(tableData.rows, (rowCells: string[], rowIdx: number) => {
          Row() {
            ForEach(tableData.headers, (_h: string, colIdx: number) => {
              Column() {
                this.inlineTextView(rowCells[colIdx] ?? '', Math.max(12, this.fontSize - 1))
              }
              .constraintSize({ minWidth: 96, maxWidth: 220 })
              .padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .border({
                width: { right: colIdx < tableData.headers.length - 1 ? 0.5 : 0 },
                color: $r('app.color.orca_separator')
              })
              .alignItems(HorizontalAlign.Start)
            }, (_h: string, colIdx: number) => `td:${rowIdx}:${colIdx}`)
          }
          .backgroundColor(rowIdx % 2 === 1 ? $r('app.color.orca_chat_panel') : Color.Transparent)
          .border({
            width: { bottom: rowIdx < tableData.rows.length - 1 ? 0.5 : 0 },
            color: $r('app.color.orca_separator')
          })
        }, (rowCells: string[], rowIdx: number) => `tr:${rowIdx}:${rowCells.length}`)
      }
      .borderRadius(OrcaRadius.SURFACE)
      .clip(true)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Auto)
    .width('100%')
  }

  @Builder
  private messageContextMenu() {
    Menu() {
      if (this.quoteEnabled && this.content.trim().length > 0) {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.arrowshape_turn_up_left')),
          content: t('session.markdown.quoteReply')
        })
          .onClick(() => {
            systemKits.haptics.impact('selection');
            this.onQuoteText(this.content.trim());
          })
      }
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.doc_text_on_doc_text')),
        content: t('session.markdown.copyMessage')
      })
        .onClick(() => {
          systemKits.haptics.impact('selection');
          pasteboard.getSystemPasteboard()
            .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.content))
            .then(() => {
              this.onCopyCode(this.content, '');
            })
            .catch(() => {
              this.onCopyCode(this.content, '');
            });
        })
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.share')),
        content: t('session.markdown.shareMessage')
      })
        .onClick(() => {
          systemKits.haptics.impact('selection');
          this.onShareCode(this.content, '');
        })
    }
  }

  @Builder
  private nativeMarkdownBody() {
    Column({ space: OrcaSpacing.SM }) {
      ForEach(getCachedMarkdownBlocks(this.content), (block: MdBlock, idx: number) => {
        if (block.kind === 'code') {
          CodeBlockCard({
            code: block.text,
            language: block.language,
            showShare: true,
            onCopy: (code: string, lang: string) => this.onCopyCode(code, lang),
            onShare: (code: string, lang: string) => this.onShareCode(code, lang)
          })
        } else if (block.kind === 'heading') {
          Column() {
            this.inlineTextView(
              block.text,
              this.headingFontSize(block.level),
              FontWeight.Bold,
              $r('app.color.orca_foreground'),
              true
            )
          }
          .width('100%')
          .padding({ top: block.level <= 2 ? 4 : 2 })
          .alignItems(HorizontalAlign.Start)
        } else if (block.kind === 'hr') {
          Divider()
            .color($r('app.color.orca_border'))
            .strokeWidth(0.5)
            .margin({ top: 2, bottom: 2 })
        } else if (block.kind === 'quote') {
          Row({ space: 10 }) {
            Column()
              .width(3)
              .constraintSize({ minHeight: 20 })
              .borderRadius(2)
              .backgroundColor($r('app.color.orca_blue'))
            Column({ space: 4 }) {
              if (this.role === 'user' && idx === 0) {
                Row({ space: 4 }) {
                  SymbolGlyph($r('sys.symbol.arrowshape_turn_up_left'))
                    .fontSize(11)
                    .fontColor([$r('app.color.orca_blue')])
                  Text(t('session.markdown.replyingTo'))
                    .fontSize($r('app.float.orca_badge_size'))
                    .layoutWeight(1)
                    .constraintSize({ minWidth: 0 })
                    .wordBreak(WordBreak.BREAK_WORD)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_blue'))
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }
              ForEach(block.items, (qLine: string) => {
                this.inlineTextView(qLine, Math.max(13, this.fontSize - 1), FontWeight.Normal, $r('app.color.orca_muted'), true, true)
              }, (qLine: string, qIdx: number) => `q:${qIdx}:${qLine.length}`)
            }
            .layoutWeight(1)
            .constraintSize({ minWidth: 0, maxWidth: '100%' })
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .constraintSize({ maxWidth: '100%' })
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
          .clip(true)
          .borderRadius(OrcaRadius.SURFACE)
          .backgroundColor($r('app.color.orca_chat_panel'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .alignItems(VerticalAlign.Top)
        } else if (block.kind === 'table' && block.table) {
          this.tableBlockView(block.table)
        } else if (block.kind === 'list') {
          Column({ space: 5 }) {
            ForEach(block.items, (itemText: string, itemIdx: number) => {
              this.listItemView(itemText, block.ordered, itemIdx)
            }, (itemText: string, itemIdx: number) => `li:${itemIdx}:${itemText.length}`)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        } else {
          this.inlineTextView(block.text)
        }
      }, (block: MdBlock, idx: number) => `${idx}:${block.kind}:${block.text.length}:${block.items.length}`)
    }
    .width(this.role === 'user' && !this.content.trimStart().startsWith('>') ? undefined : '100%')
    .constraintSize({ maxWidth: '100%' })
    .alignItems(HorizontalAlign.Start)
    .padding(this.bubblePadding())
    .backgroundColor(this.bubbleBackground())
    .borderRadius(this.isBubbleActive() ? OrcaRadius.CARD : 0)
    .border(
      this.isBubbleActive()
        ? { width: 0.5, color: this.bubbleBorderColor() }
        : { width: 0 }
    )
    .draggable(this.content.trim().length > 0)
    .onDragStart((event: DragEvent) => {
      try {
        const data = new unifiedDataChannel.UnifiedData();
        const rec = new unifiedDataChannel.PlainText();
        rec.textContent = this.content;
        data.addRecord(rec);
        event.setData(data);
        systemKits.haptics.impact('light');
      } catch {}
      return {};
    })
    .bindContextMenu(this.messageContextMenu(), ResponseType.LongPress, orcaContextMenuOptions())
  }

  build() {
    if (!this.shouldUseRichWeb()) {
      this.nativeMarkdownBody()
    } else {
      Column() {
        Web({ src: $rawfile('markdown.html'), controller: this.ensureWebController() })
          .javaScriptAccess(true)
          .domStorageAccess(false)
          .blockNetwork(true)
          .backgroundColor(Color.Transparent)
          .javaScriptProxy({
            object: this.ensureBridge(),
            name: 'OrcaMarkdownBridge',
            methodList: ['postMessage'],
            controller: this.ensureWebController()
          })
          .onLoadIntercept((event) => {
            const url = event?.data.getRequestUrl() ?? '';
            return !url.startsWith('resource://rawfile/markdown.html');
          })
          .onRenderExited(() => {
            if (!this.live) {
              return;
            }
            this.webReady = false;
            try {
              this.ensureWebController().loadUrl($rawfile('markdown.html'));
            } catch {
              this.useFallbackNative = true;
            }
          })
          .width('100%')
          .height(this.webHeight)
      }
      .width('100%')
      .padding(this.bubblePadding())
      .backgroundColor(this.bubbleBackground())
      .borderRadius(this.isBubbleActive() ? OrcaRadius.CARD : 0)
      .border(
        this.isBubbleActive()
          ? { width: 0.5, color: this.bubbleBorderColor() }
          : { width: 0 }
      )
    }
  }
}
