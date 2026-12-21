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
import {
  HarmonyVisualReadResult,
  HarmonyVisualReadyResult,
  stripVisualDirectiveLines
} from '../../mobile/orca-mobile';
import { createQuoteEditMenuOptions } from '../composer/quote-reply';
import { CodeBlockCard } from './CodeBlockCard';
import { InlineVisualCard } from './InlineVisualCard';
import {
  computeListBulletMarkerWidth,
  computeListItemStartPadding,
  computeListOrderedMarkerWidth,
  computeTableLayoutMetrics,
  hasMarkdownVisualDirective,
  MarkdownVisualSegment,
  MdBlock,
  MdInlineSpan,
  MdListItem,
  MdTableAlignment,
  MdTableData,
  MdTableMetrics,
  markdownNeedsFullBubbleWidth,
  parseInlineMarkdown,
  parseMarkdownBlocks,
  splitMarkdownVisualSegments
} from './markdown-parser';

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

function getCachedMarkdownBlocks(raw: string, enableVisuals: boolean): MdBlock[] {
  const key = `${enableVisuals ? '1' : '0'}:${raw}`;
  const cached = markdownBlockCache.get(key);
  if (cached !== undefined) {
    markdownBlockCache.delete(key);
    markdownBlockCache.set(key, cached);
    return cached;
  }
  const parsed = parseMarkdownBlocks(raw, enableVisuals);
  if (markdownBlockCache.size >= MARKDOWN_BLOCK_CACHE_LIMIT) {
    for (const oldestKey of markdownBlockCache.keys()) {
      markdownBlockCache.delete(oldestKey);
      break;
    }
  }
  markdownBlockCache.set(key, parsed);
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
  @Param enableVisuals: boolean = false;
  @Param visualScopeKey: string = '';
  @Param loadVisual: ((file: string, forceRefresh?: boolean) => Promise<HarmonyVisualReadResult>) | null = null;
  @Param peekVisual: ((file: string) => HarmonyVisualReadyResult | null) | null = null;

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

  private visualsActive(): boolean {
    return this.enableVisuals && this.role === 'assistant' && this.loadVisual !== null;
  }

  private hasActiveVisuals(): boolean {
    return this.visualsActive() && hasMarkdownVisualDirective(this.content);
  }

  private plainContentForActions(): string {
    return this.visualsActive() ? stripVisualDirectiveLines(this.content) : this.content;
  }

  private shouldUseRichWeb(): boolean {
    if (this.useFallbackNative) {
      return false;
    }
    return this.forceRich || needsWebMarkdown(this.content);
  }

  @Monitor('content', 'isDark', 'fontSize')
  onRenderPropsChanged(): void {
    if (!this.live || !this.webReady || !this.shouldUseRichWeb() || this.hasActiveVisuals()) {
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

  private shouldFillBubbleWidth(): boolean {
    if (this.role !== 'user') {
      return true;
    }
    return markdownNeedsFullBubbleWidth(this.content, this.visualsActive());
  }

  private inlinePlainText(raw: string): string {
    return getCachedInlineMarkdown(raw).plainText;
  }

  private tableCellHorizontalAlign(alignments: MdTableAlignment[], colIdx: number): HorizontalAlign {
    const alignment = colIdx < alignments.length ? alignments[colIdx] : 'left';
    if (alignment === 'center') {
      return HorizontalAlign.Center;
    }
    if (alignment === 'right') {
      return HorizontalAlign.End;
    }
    return HorizontalAlign.Start;
  }

  private tableCellTextAlign(alignments: MdTableAlignment[], colIdx: number): TextAlign {
    const alignment = colIdx < alignments.length ? alignments[colIdx] : 'left';
    if (alignment === 'center') {
      return TextAlign.Center;
    }
    if (alignment === 'right') {
      return TextAlign.End;
    }
    return TextAlign.Start;
  }

  @Builder
  private inlineTextView(
    raw: string,
    customSize?: number,
    customWeight?: FontWeight,
    customColor?: Resource,
    fillWidth: boolean = false,
    breakLongRuns: boolean = false,
    textAlign: TextAlign = TextAlign.Start,
    expandInRow: boolean = false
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
            .fontColor($r('app.color.orca_muted'))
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
      }, (span: MdInlineSpan, idx: number) => `${idx}:${span.kind}:${span.bold ? 1 : 0}:${span.text}:${span.url}`)
    }
    .width(expandInRow ? undefined : (fillWidth ? '100%' : undefined))
    .layoutWeight(expandInRow ? 1 : 0)
    .constraintSize(expandInRow ? { minWidth: 0, maxWidth: '100%' } : { maxWidth: '100%' })
    .textAlign(textAlign)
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
  private listItemView(item: MdListItem, orderedMarkerWidth: number, startPadding: number) {
    Row({ space: 8 }) {
      if (item.taskState !== '') {
        Row() {
          SymbolGlyph(
            $r(
              item.taskState === 'done'
                ? 'sys.symbol.checkmark_square_fill'
                : 'sys.symbol.checkmark_square'
            )
          )
            .fontSize(15)
            .fontColor([
              item.taskState === 'done'
                ? $r('app.color.orca_blue')
                : $r('app.color.orca_muted')
            ])
        }
        .width(computeListBulletMarkerWidth(this.fontSize))
        .justifyContent(FlexAlign.Center)
        .flexShrink(0)
        .margin({ top: Math.max(1, Math.round((Math.round(this.fontSize * 1.48) - 15) / 2)) })
        this.inlineTextView(item.text, undefined, undefined, undefined, false, false, TextAlign.Start, true)
      } else {
        Text(item.marker)
          .fontSize(this.fontSize)
          .lineHeight(Math.round(this.fontSize * 1.48))
          .fontWeight(item.ordered ? FontWeight.Medium : FontWeight.Bold)
          .fontColor($r('app.color.orca_muted'))
          .constraintSize({
            minWidth: item.ordered ? orderedMarkerWidth : computeListBulletMarkerWidth(this.fontSize)
          })
          .maxLines(1)
          .textAlign(item.ordered ? TextAlign.End : TextAlign.Center)
          .flexShrink(0)
        this.inlineTextView(item.text, undefined, undefined, undefined, false, false, TextAlign.Start, true)
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: startPadding })
  }

  @Builder
  private listBlockView(listItems: MdListItem[], orderedMarkerWidth: number) {
    Column({ space: 5 }) {
      ForEach(listItems, (item: MdListItem, itemIdx: number) => {
        this.listItemView(
          item,
          orderedMarkerWidth,
          computeListItemStartPadding(listItems, itemIdx, this.fontSize, orderedMarkerWidth)
        )
      }, (item: MdListItem, itemIdx: number) => `li:${itemIdx}:${orderedMarkerWidth}:${item.indent}:${item.marker}:${item.taskState}:${item.text}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private tableBlockView(tableData: MdTableData, metrics: MdTableMetrics) {
    Scroll() {
      Column() {
        Flex({ direction: FlexDirection.Row, wrap: FlexWrap.NoWrap, alignItems: ItemAlign.Stretch }) {
          ForEach(tableData.headers, (header: string, colIdx: number) => {
            Column() {
              this.inlineTextView(
                header,
                Math.max(12, this.fontSize - 1),
                FontWeight.Bold,
                undefined,
                true,
                false,
                this.tableCellTextAlign(tableData.alignments, colIdx)
              )
            }
            .width(metrics.colWidths[colIdx])
            .flexShrink(0)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .border({
              width: { right: colIdx < tableData.headers.length - 1 ? 0.5 : 0 },
              color: $r('app.color.orca_separator')
            })
            .alignItems(this.tableCellHorizontalAlign(tableData.alignments, colIdx))
            .justifyContent(FlexAlign.Start)
          }, (header: string, colIdx: number) =>
            `th:${colIdx}:${metrics.colWidths[colIdx]}:${tableData.alignments[colIdx] ?? 'left'}:${header}`)
        }
        .width(metrics.totalWidth)
        .backgroundColor($r('app.color.orca_chat_panel'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_separator') })

        ForEach(tableData.rows, (rowCells: string[], rowIdx: number) => {
          Flex({ direction: FlexDirection.Row, wrap: FlexWrap.NoWrap, alignItems: ItemAlign.Stretch }) {
            ForEach(tableData.headers, (_h: string, colIdx: number) => {
              Column() {
                this.inlineTextView(
                  rowCells[colIdx] ?? '',
                  Math.max(12, this.fontSize - 1),
                  undefined,
                  undefined,
                  true,
                  false,
                  this.tableCellTextAlign(tableData.alignments, colIdx)
                )
              }
              .width(metrics.colWidths[colIdx])
              .flexShrink(0)
              .padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .border({
                width: { right: colIdx < tableData.headers.length - 1 ? 0.5 : 0 },
                color: $r('app.color.orca_separator')
              })
              .alignItems(this.tableCellHorizontalAlign(tableData.alignments, colIdx))
              .justifyContent(FlexAlign.Start)
            }, (_h: string, colIdx: number) =>
              `td:${rowIdx}:${colIdx}:${metrics.colWidths[colIdx]}:${tableData.alignments[colIdx] ?? 'left'}:${rowCells[colIdx] ?? ''}`)
          }
          .width(metrics.totalWidth)
          .backgroundColor(rowIdx % 2 === 1 ? $r('app.color.orca_chat_panel') : Color.Transparent)
          .border({
            width: { bottom: rowIdx < tableData.rows.length - 1 ? 0.5 : 0 },
            color: $r('app.color.orca_separator')
          })
        }, (rowCells: string[], rowIdx: number) => `tr:${rowIdx}:${metrics.totalWidth}:${rowCells.join('\u0001')}`)
      }
      .alignItems(HorizontalAlign.Start)
      .borderRadius(OrcaRadius.SURFACE)
      .clip(true)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Auto)
    .align(Alignment.TopStart)
    .width('100%')
  }

  @Builder
  private messageContextMenu() {
    Menu() {
      if (this.quoteEnabled && this.plainContentForActions().trim().length > 0) {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.arrowshape_turn_up_left')),
          content: t('session.markdown.quoteReply')
        })
          .onClick(() => {
            systemKits.haptics.impact('selection');
            this.onQuoteText(this.plainContentForActions().trim());
          })
      }
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.doc_text_on_doc_text')),
        content: t('session.markdown.copyMessage')
      })
        .onClick(() => {
          systemKits.haptics.impact('selection');
          const plain = this.plainContentForActions();
          pasteboard.getSystemPasteboard()
            .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, plain))
            .then(() => {
              this.onCopyCode(plain, '');
            })
            .catch(() => {
              this.onCopyCode(plain, '');
            });
        })
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.share')),
        content: t('session.markdown.shareMessage')
      })
        .onClick(() => {
          systemKits.haptics.impact('selection');
          this.onShareCode(this.plainContentForActions(), '');
        })
    }
  }

  @Builder
  private nativeMarkdownBody() {
    Column({ space: OrcaSpacing.SM }) {
      ForEach(getCachedMarkdownBlocks(this.content, this.visualsActive()), (block: MdBlock, idx: number) => {
        if (block.kind === 'visual' && block.visual && this.loadVisual !== null) {
          InlineVisualCard({
            file: block.visual.file,
            title: block.visual.title,
            scopeKey: this.visualScopeKey,
            isDark: this.isDark,
            loadVisual: this.loadVisual,
            peekVisual: this.peekVisual ?? (() => null),
            onOpenLink: (url: string) => this.onOpenLink(url)
          })
        } else if (block.kind === 'code') {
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
              false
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
          Flex({ direction: FlexDirection.Row, wrap: FlexWrap.NoWrap, alignItems: ItemAlign.Stretch }) {
            Column()
              .width(3)
              .flexShrink(0)
              .margin({ right: 10 })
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
                this.inlineTextView(qLine, Math.max(13, this.fontSize - 1), FontWeight.Normal, $r('app.color.orca_muted'), false, true)
              }, (qLine: string, qIdx: number) => `q:${qIdx}:${qLine}`)
            }
            .layoutWeight(1)
            .constraintSize({ minWidth: 0 })
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
          .clip(true)
          .borderRadius(OrcaRadius.SURFACE)
          .backgroundColor($r('app.color.orca_chat_panel'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
        } else if (block.kind === 'table' && block.table) {
          this.tableBlockView(block.table, computeTableLayoutMetrics(block.table, this.fontSize))
        } else if (block.kind === 'list') {
          this.listBlockView(block.listItems, computeListOrderedMarkerWidth(block.listItems, this.fontSize))
        } else {
          this.inlineTextView(block.text)
        }
      }, (block: MdBlock, idx: number) => `${idx}:${block.kind}:${block.signature}`)
    }
    .width(this.shouldFillBubbleWidth() ? '100%' : undefined)
    .constraintSize({ maxWidth: '100%' })
    .alignItems(HorizontalAlign.Start)
    .padding(this.bubblePadding())
    .backgroundColor(this.bubbleBackground())
    .borderRadius(this.isBubbleActive() ? OrcaRadius.CARD : 0)
    .clip(this.isBubbleActive())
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

  @Builder
  private mixedRichVisualBody() {
    Column({ space: OrcaSpacing.SM }) {
      ForEach(splitMarkdownVisualSegments(this.content), (seg: MarkdownVisualSegment) => {
        if (seg.kind === 'visual' && seg.visual && this.loadVisual !== null) {
          InlineVisualCard({
            file: seg.visual.file,
            title: seg.visual.title,
            scopeKey: this.visualScopeKey,
            isDark: this.isDark,
            loadVisual: this.loadVisual,
            peekVisual: this.peekVisual ?? (() => null),
            onOpenLink: (url: string) => this.onOpenLink(url)
          })
        } else if (seg.kind === 'markdown' && seg.text.trim().length > 0) {
          MarkdownMessageView({
            content: seg.text,
            isDark: this.isDark,
            fontSize: this.fontSize,
            role: this.role,
            forceRich: this.forceRich,
            showBubble: false,
            isBot: this.isBot,
            quoteEnabled: this.quoteEnabled,
            enableVisuals: false,
            onCopyCode: (code: string, lang: string) => this.onCopyCode(code, lang),
            onShareCode: (code: string, lang: string) => this.onShareCode(code, lang),
            onOpenLink: (url: string) => this.onOpenLink(url),
            onQuoteText: (text: string) => this.onQuoteText(text)
          })
        }
      }, (seg: MarkdownVisualSegment, idx: number) => `seg:${idx}:${seg.kind}:${seg.signature}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(this.bubblePadding())
    .backgroundColor(this.bubbleBackground())
    .borderRadius(this.isBubbleActive() ? OrcaRadius.CARD : 0)
    .clip(this.isBubbleActive())
    .border(
      this.isBubbleActive()
        ? { width: 0.5, color: this.bubbleBorderColor() }
        : { width: 0 }
    )
    .bindContextMenu(this.messageContextMenu(), ResponseType.LongPress, orcaContextMenuOptions())
  }

  build() {
    if (!this.shouldUseRichWeb()) {
      this.nativeMarkdownBody()
    } else if (this.hasActiveVisuals()) {
      this.mixedRichVisualBody()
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
